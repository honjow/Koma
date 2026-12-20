import { BusinessError } from '@kit.BasicServicesKit'
import { common } from '@kit.AbilityKit'
import { fileIo as fs, fileUri } from '@kit.CoreFileKit'
import { Chapter, Comic, ComicSourceKind, Page, isDeferredFolderArchiveChapter, isLinkedArchive } from '../model/ComicModels'
import { LibraryStore } from '../model/LibraryStore'
import { CHAPTER_ARCHIVE_CANCELED, ChapterArchiveFile, createExportDirectory } from '../model/ChapterArchiveExport'
import { activateLocalLibraryFolderAccess } from '../model/LocalLibraryFolderAccessService'
import { localLibraryFolderRootUriFromComic } from '../model/LocalLibraryFolderContract'
import { comicZipSourceVersion, copyComicZipPage, parseComicZipPage } from './ComicZipPage'
import { parsePdfPageUri, renderPdfPage } from './PdfPageService'
import { archiveImageSuffix, getBaseName, isSupportedArchivePath } from './ImageSortUtils'
import { openLocalFolderArchive, removeLocalFolderArchive } from './LocalFolderArchiveReader'
import { linkedChapterPages, openLinkedArchive, verifiedLinkedArchive } from './LocalLinkedArchive'
import { isPersistedLocalZip, prepareLocalZipRepairs } from './LocalZipPageOrder'
import { managedLocalArchivePath } from './ManagedLocalArchive'

/** A folder may represent several documents, or just loose images. There
 * is no whole-work original in either case, even if one item is an archive. */
export function singleArchiveUri(library: LibraryStore, comic: Comic): string | undefined {
  if (comic.sourceKind === ComicSourceKind.LOCAL_ARCHIVE) {
    const uri = comic.localImportOrigin?.sourceUris[0] ?? comic.sourcePath
    return isSupportedArchivePath(uri) ? uri : undefined
  }
  if (comic.sourceKind !== ComicSourceKind.LOCAL_FOLDER || comic.chapterCount !== 1 ||
    localLibraryFolderRootUriFromComic(comic) === undefined) return undefined
  const chapter = library.listComicChapterSummaries(comic)[0]
  return chapter !== undefined && isDeferredFolderArchiveChapter(chapter) ? chapter.sourcePath : undefined
}

async function activateFolder(comic: Comic): Promise<void> {
  const root = localLibraryFolderRootUriFromComic(comic)
  if (root === undefined) return
  const access = await activateLocalLibraryFolderAccess(root)
  if (access.status !== 'activated') throw new Error('local_folder_unavailable')
}

/** @throws 文件改变、复制失败或写入不完整时由上层清除临时文件，禁止传给分享面板。 */
async function copyDocument(source: string, destination: string, expectedVersion?: string): Promise<void> {
  const input = await fs.open(source, fs.OpenMode.READ_ONLY)
  try {
    const version = await comicZipSourceVersion(input.fd)
    if (expectedVersion !== undefined && expectedVersion !== version) throw new Error('linked_archive_changed')
    const output = await fs.open(destination, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC)
    try {
      await fs.copyFile(input.fd, output.fd, 0)
      if ((await fs.stat(output.fd)).size !== (await fs.stat(input.fd)).size ||
        await comicZipSourceVersion(input.fd) !== version) throw new Error('archive_original_failed')
    } finally { await fs.close(output) }
  } finally { await fs.close(input) }
}

function fileNameForOriginal(uri: string): string {
  let name = getBaseName(uri)
  try { name = decodeURIComponent(name) } catch (_error) { /* The picker may return literal percent characters. */ }
  name = name.replace(/[\\/:*?"<>|\u0000-\u001f]/g, '_')
  if (!isSupportedArchivePath(name)) throw new Error('archive_original_failed')
  return name
}

/** Saving streams directly to the picker destination. Only sharing needs
 * a stable, correctly named sandbox URI that outlives the system panel.
 * @throws 原文件或临时目录不可用时由详情页显示失败原因。 */
export async function prepareOriginalArchive(context: common.UIAbilityContext, library: LibraryStore,
  comic: Comic, share: boolean): Promise<ChapterArchiveFile> {
  const uri = singleArchiveUri(library, comic)
  if (!uri) throw new Error('archive_original_failed')
  const fileName = fileNameForOriginal(uri)
  const folder = comic.sourceKind === ComicSourceKind.LOCAL_FOLDER
  let path = uri
  let version: string | undefined
  if (folder) {
    await activateFolder(comic)
  } else if (isLinkedArchive(comic)) {
    version = await verifiedLinkedArchive(comic)
  } else {
    const first = library.listComicChapterSummaries(comic)[0]
    const page = first === undefined ? undefined : library.readComicChapter(comic.id, first.id)?.pages[0]
    path = managedLocalArchivePath(context, comic, page?.uri ?? '')
    if (!await fs.access(path).catch((): boolean => false)) throw new Error('local_copy_missing')
  }
  if (!share) return { path, uri: path, sourceUri: uri, fileName, borrowed: true, original: true, version }
  const directory = await createExportDirectory(context.cacheDir).catch((): string => { throw new Error('archive_original_failed') })
  const target = `${directory}/${fileName}`
  try {
    await copyDocument(path, target, version)
    return { path: target, uri: fileUri.getUriFromPath(target), fileName, original: true }
  } catch (error) {
    await fs.rmdir(directory).catch((): void => {})
    if ((error as Error).message === 'linked_archive_changed') throw error as Error
    throw new Error('archive_original_failed')
  }
}

/** @throws 任何一页读取、渲染或写入失败均中止打包，由章节任务清理暂存目录。 */
async function writePage(uri: string, target: string): Promise<void> {
  const zip = parseComicZipPage(uri)
  const pdf = parsePdfPageUri(uri)
  if (zip !== undefined) {
    await copyComicZipPage(zip, target)
  } else if (pdf !== undefined) {
    const bytes = await renderPdfPage(pdf.path, pdf.index)
    const file = await fs.open(target, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC)
    try {
      if (await fs.write(file.fd, bytes) !== bytes.byteLength) throw new Error('chapter_archive_temp_failed')
    } finally { await fs.close(file) }
  } else if (uri.startsWith('file:///')) {
    await fs.copyFile(decodeURIComponent(uri.substring(7)), target)
  } else if (uri.startsWith('file://')) {
    await copyDocument(uri, target)
  } else {
    throw new Error('chapter_archive_read_failed')
  }

  const header = new ArrayBuffer(32)
  const file = await fs.open(target, fs.OpenMode.READ_ONLY)
  let count: number
  try { count = await fs.read(file.fd, header) } finally { await fs.close(file) }
  let suffix: string
  try { suffix = archiveImageSuffix(new Uint8Array(header, 0, count)) }
  catch (_error) { throw new Error('chapter_archive_unsupported_image') }
  await fs.rename(target, target + '.' + suffix)
}

/** Use exactly the reader's chapter boundaries and page order. In particular
 * never pass through the outer ZIP, attachments or another chapter's pages. */
export async function writeLocalChapter(cacheDir: string, comic: Comic, chapter: Chapter, staging: string,
  isActive: () => boolean): Promise<number> {
  let root = ''
  let pages: Page[] = chapter.pages
  const folder = localLibraryFolderRootUriFromComic(comic) !== undefined
  try {
    if (isLinkedArchive(comic)) {
      const document = await openLinkedArchive(cacheDir, comic)
      root = document.rootDir
      pages = linkedChapterPages(document, chapter)
    } else if (folder) {
      await activateFolder(comic)
      if (isDeferredFolderArchiveChapter(chapter)) {
        const opened = await openLocalFolderArchive(cacheDir, chapter.sourcePath)
        root = opened.rootDir
        pages = opened.pages
      }
    } else if (isPersistedLocalZip(comic)) {
      const repairs = await prepareLocalZipRepairs([chapter], isActive)
      if (!isActive()) throw new Error(CHAPTER_ARCHIVE_CANCELED)
      pages = repairs[0]?.ordered ?? pages
    }
    if (pages.length === 0 || (chapter.pageCount > 0 && pages.length !== chapter.pageCount)) {
      throw new Error('chapter_archive_read_failed')
    }
    for (let index = 0; index < pages.length; index++) {
      if (!isActive()) throw new Error(CHAPTER_ARCHIVE_CANCELED)
      await writePage(pages[index].uri, `${staging}/${String(index + 1).padStart(5, '0')}`)
    }
    return pages.length
  } catch (error) {
    const code = (error as Error).message ?? ''
    if (code.startsWith('linked_archive_') || code.startsWith('chapter_archive_')) throw error as Error
    if (Number((error as BusinessError).code) === 13900025) throw new Error('chapter_archive_temp_failed')
    if (folder) throw new Error('local_folder_unavailable')
    if (isLinkedArchive(comic)) throw new Error('linked_archive_unavailable')
    throw new Error('local_copy_missing')
  } finally {
    if (root) await removeLocalFolderArchive(root)
  }
}
