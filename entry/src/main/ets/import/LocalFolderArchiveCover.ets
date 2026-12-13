import { util } from '@kit.ArkTS'
import { fileIo as fs, hash as fileHash } from '@kit.CoreFileKit'
import { sha256HexAsync } from '../Sha256'
import { Chapter, Comic, isDeferredFolderArchiveChapter } from '../model/ComicModels'
import { FOLDER_EPUB_COVER_DIRECTORY, FOLDER_PDF_COVER_DIRECTORY, FOLDER_ZIP_COVER_DIRECTORY,
  folderArchiveCoverIndex, folderArchiveCoverUri, localLibraryFolderRootUriFromComic } from '../model/LocalLibraryFolderContract'
import { activateLocalLibraryFolderAccess } from '../model/LocalLibraryFolderAccessService'
import { copyComicZipImage, copyComicZipPage, parseComicZipPage } from './ComicZipPage'
import { readFolderEpubCover } from './EpubArchiveReader'
import { getExtension, isComicZip, isPdfArchivePath, sortImageEntryPaths } from './ImageSortUtils'
import { ComicZipEntry, nativeComicArchive } from './NativeArchiveExtraction'
import { parsePdfPageUri, renderPdfPage } from './PdfPageService'

/** @throws 封面目录创建失败且目录不可用时向调用者传播。 */
async function ensureCoverDirectory(directory: string): Promise<void> {
  try {
    await fs.mkdir(directory, true)
  } catch (error) {
    if (!(await fs.stat(directory)).isDirectory()) throw error as Error
  }
}

function coverPath(directory: string, hash: string, extension: string): string {
  return `${directory}/${hash}${/^\.[a-z0-9]+$/i.test(extension) ? extension : '.img'}`
}

function coverFileUri(path: string): string {
  return 'file://' + path.split('/').map((segment: string): string => encodeURIComponent(segment)).join('/')
}

/** The PDF catalog is already readable. A failed cover render leaves it intact.
 * @throws 封面渲染或写入失败时向调用者传播。 */
export async function repairLocalPdfCover(comic: Comic): Promise<string | undefined> {
  const firstPage = parsePdfPageUri(comic.chapters[0]?.pages[0]?.uri ?? '')
  if (firstPage === undefined) return undefined
  const directory = `${firstPage.path.substring(0, firstPage.path.lastIndexOf('/'))}/extract`
  const target = `${directory}/cover.jpg`
  const storedCover = comic.customCoverUri ? comic.sourceCoverUri : comic.coverUri
  if (storedCover !== undefined && (storedCover !== `file://${target}` || await fs.access(target))) return undefined
  const bytes = await renderPdfPage(firstPage.path, firstPage.index)
  const temporary = `${target}.${util.generateRandomUUID()}.tmp`
  try {
    await ensureCoverDirectory(directory)
    const file = await fs.open(temporary, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC)
    try {
      if (await fs.write(file.fd, bytes) !== bytes.byteLength) throw new Error('Incomplete PDF cover write')
    } finally {
      await fs.close(file)
    }
    await fs.rename(temporary, target)
    return `file://${target}`
  } finally {
    await fs.unlink(temporary).catch((): void => {})
  }
}

/** Keep the original image ordering, bytes and content address. Stream the
 * selected entry to disk so each ZIP cover releases its native read buffers
 * before the next archive and never delivers the image bytes to ArkTS.
 * @throws 压缩包读取、封面写入或摘要计算失败时向调用者传播。 */
async function saveFolderZipCover(sourceUri: string, directory: string): Promise<string | undefined> {
  const temporary = `${directory}/.${util.generateRandomUUID()}.tmp`
  try {
    const source = await fs.open(sourceUri, fs.OpenMode.READ_ONLY)
    let extension: string
    try {
      const entries = await nativeComicArchive.listZip(source.fd)
      const firstPage = sortImageEntryPaths(entries.map((entry: ComicZipEntry): string => entry.path))[0]
      if (firstPage === undefined) return undefined
      extension = getExtension(firstPage)
      await ensureCoverDirectory(directory)
      await copyComicZipImage(source.fd, firstPage, temporary)
    } finally {
      await fs.close(source)
    }
    if ((await fs.stat(temporary)).size === 0) return undefined
    const sha256 = (await fileHash.hash(temporary, 'sha256')).toLowerCase()
    const path = coverPath(directory, sha256, extension)
    if (!(await fs.access(path))) await fs.rename(temporary, path)
    return coverFileUri(path)
  } finally {
    await fs.unlink(temporary).catch((): void => {})
  }
}

/** Capture only the selected cover from a nested or extracted document.
 * Temporary paths and ZIP session references expire when the document closes.
 * @throws 读取或保存失败时由封面队列或详情拦截，保留原有封面。 */
export async function saveOpenedArchiveCover(comic: Comic, filesDir: string): Promise<string | undefined> {
  const uri = comic.coverUri ?? comic.chapters[0]?.pages[0]?.uri
  if (!uri) return undefined
  const directory = `${filesDir}/${FOLDER_ZIP_COVER_DIRECTORY}`
  await ensureCoverDirectory(directory)
  const temporary = `${directory}/.${util.generateRandomUUID()}.tmp`
  try {
    const zip = parseComicZipPage(uri)
    if (zip !== undefined) await copyComicZipPage(zip, temporary)
    else if (uri.startsWith('file:///')) await fs.copyFile(decodeURIComponent(uri.substring(7)), temporary)
    else return undefined
    if ((await fs.stat(temporary)).size === 0) return undefined
    const digest = (await fileHash.hash(temporary, 'sha256')).toLowerCase()
    const path = coverPath(directory, digest, getExtension(zip?.entry ?? uri))
    if (!(await fs.access(path))) await fs.rename(temporary, path)
    return coverFileUri(path)
  } finally {
    await fs.unlink(temporary).catch((): void => {})
  }
}

/** PDFKit reads a document by path. Stage the granted PDF only for rendering;
 * the selected folder remains the source for reading and rescanning.
 * @throws 源文件暂存或渲染失败时向调用者传播。 */
async function readFolderPdfCover(sourceUri: string, cacheDir: string): Promise<ArrayBuffer> {
  const temporary = `${cacheDir}/folder-cover-${util.generateRandomUUID()}.pdf`
  const source = await fs.open(sourceUri, fs.OpenMode.READ_ONLY)
  try {
    await fs.copyFile(source.fd, temporary)
    return await renderPdfPage(temporary, 0)
  } finally {
    try { await fs.close(source) } finally { await fs.unlink(temporary).catch((): void => {}) }
  }
}

/** Keep the cover independent of reader cache. Content-addressed paths keep
 * rescans idempotent and invalidate thumbnails only when the image changes.
 * @throws 封面读取、摘要或写入失败时向调用者传播。 */
export async function saveFolderArchiveCover(sourceUri: string, filesDir: string, cacheDir: string): Promise<string | undefined> {
  if (isComicZip(sourceUri)) return saveFolderZipCover(sourceUri, `${filesDir}/${FOLDER_ZIP_COVER_DIRECTORY}`)
  const pdf = isPdfArchivePath(sourceUri)
  const image = pdf ? undefined : await readFolderEpubCover(sourceUri)
  const bytes = pdf ? await readFolderPdfCover(sourceUri, cacheDir) : image?.bytes
  if (bytes === undefined || bytes.byteLength === 0) return undefined
  const hash = await sha256HexAsync(new Uint8Array(bytes))
  const directory = `${filesDir}/${pdf ? FOLDER_PDF_COVER_DIRECTORY : FOLDER_EPUB_COVER_DIRECTORY}`
  const extension = pdf ? '.jpg' : getExtension(image?.path ?? '')
  const path = coverPath(directory, hash, extension)
  const uri = coverFileUri(path)
  if (await fs.access(path)) return uri
  await ensureCoverDirectory(directory)
  const temporary = `${path}.${util.generateRandomUUID()}.tmp`
  try {
    const file = await fs.open(temporary, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC)
    try {
      if (await fs.write(file.fd, bytes) !== bytes.byteLength) throw new Error('Incomplete folder archive cover write')
    } finally {
      await fs.close(file)
    }
    await fs.rename(temporary, path)
  } finally {
    await fs.unlink(temporary).catch((): void => {})
  }
  return uri
}

export function localFolderArchiveCoverChapter(comic: Comic): Chapter | undefined {
  if (comic.localMetadata?.coverOverridePath || comic.chapters.some((chapter: Chapter): boolean => chapter.pages.length > 0)) {
    return undefined
  }
  const paths = comic.chapters.map((chapter: Chapter): string => isDeferredFolderArchiveChapter(chapter) ? chapter.sourcePath : '')
  return comic.chapters[folderArchiveCoverIndex(paths)]
}

/** Opening one existing work can repair its missing automatic cover without
 * rescanning the folder or changing its chosen cover and reading records.
 * @throws 封面提取或保存失败时向详情页修复流程传播。 */
export async function repairLocalFolderArchiveCover(comic: Comic, chapter: Chapter,
  filesDir: string, cacheDir: string): Promise<string | undefined> {
  const storedCover = comic.customCoverUri ? comic.sourceCoverUri : comic.coverUri
  if (storedCover !== undefined && (folderArchiveCoverUri(storedCover) === undefined ||
    await fs.access(decodeURIComponent(storedCover.substring(7))).catch((): boolean => false))) return undefined
  const rootUri = localLibraryFolderRootUriFromComic(comic)
  if (rootUri === undefined) return undefined
  const access = await activateLocalLibraryFolderAccess(rootUri)
  if (access.status !== 'activated' && access.status !== 'persisted') return undefined
  return saveFolderArchiveCover(chapter.sourcePath, filesDir, cacheDir)
}
