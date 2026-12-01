import { util } from '@kit.ArkTS'
import { fileIo as fs } from '@kit.CoreFileKit'
import { cryptoFramework } from '@kit.CryptoArchitectureKit'
import { Chapter, Comic, isDeferredFolderArchiveChapter } from '../model/ComicModels'
import { FOLDER_EPUB_COVER_DIRECTORY, FOLDER_PDF_COVER_DIRECTORY, FOLDER_ZIP_COVER_DIRECTORY,
  folderArchiveCoverIndex, folderArchiveCoverUri, localLibraryFolderRootUriFromComic } from '../model/LocalLibraryFolderContract'
import { activateLocalLibraryFolderAccess } from '../model/LocalLibraryFolderAccessService'
import { readComicZipImage } from './ComicZipPage'
import { readFolderEpubCover } from './EpubArchiveReader'
import { getExtension, isComicZip, isPdfArchivePath, sortImageEntryPaths } from './ImageSortUtils'
import { ComicZipEntry, nativeComicArchive } from './NativeArchiveExtraction'
import { renderPdfPage } from './PdfPageService'

interface FolderCoverImage {
  path: string
  bytes: ArrayBuffer
}

/** Use the same image ordering as direct ZIP import without unpacking the chapter. */
async function readFolderZipCover(sourceUri: string): Promise<FolderCoverImage | undefined> {
  const source = await fs.open(sourceUri, fs.OpenMode.READ_ONLY)
  try {
    const entries = await nativeComicArchive.listZip(source.fd)
    const firstPage = sortImageEntryPaths(entries.map((entry: ComicZipEntry): string => entry.path))[0]
    if (firstPage === undefined) return undefined
    return { path: firstPage, bytes: await readComicZipImage(source.fd, firstPage) }
  } finally {
    await fs.close(source)
  }
}

/** PDFKit reads a document by path. Stage the granted PDF only for rendering;
 * the selected folder remains the source for reading and rescanning. */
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
 * rescans idempotent and invalidate thumbnails only when the image changes. */
export async function saveFolderArchiveCover(sourceUri: string, filesDir: string, cacheDir: string): Promise<string | undefined> {
  const pdf = isPdfArchivePath(sourceUri)
  const zip = isComicZip(sourceUri)
  const image = pdf ? undefined : zip ? await readFolderZipCover(sourceUri) : await readFolderEpubCover(sourceUri)
  const bytes = pdf ? await readFolderPdfCover(sourceUri, cacheDir) : image?.bytes
  if (bytes === undefined || bytes.byteLength === 0) return undefined
  const digest = cryptoFramework.createMd('SHA256')
  await digest.update({ data: new Uint8Array(bytes) })
  const hash = Array.from((await digest.digest()).data)
    .map((value: number): string => value.toString(16).padStart(2, '0')).join('')
  const directory = `${filesDir}/${pdf ? FOLDER_PDF_COVER_DIRECTORY : zip ? FOLDER_ZIP_COVER_DIRECTORY : FOLDER_EPUB_COVER_DIRECTORY}`
  const extension = pdf ? '.jpg' : getExtension(image?.path ?? '')
  const path = `${directory}/${hash}${/^\.[a-z0-9]+$/i.test(extension) ? extension : '.img'}`
  const uri = 'file://' + path.split('/').map((segment: string): string => encodeURIComponent(segment)).join('/')
  if (await fs.access(path)) return uri
  try {
    await fs.mkdir(directory, true)
  } catch (error) {
    if (!(await fs.stat(directory)).isDirectory()) throw error as Error
  }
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
 * rescanning the folder or changing its chosen cover and reading records. */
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
