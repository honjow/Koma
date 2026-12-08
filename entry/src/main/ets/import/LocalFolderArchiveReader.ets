import { util } from '@kit.ArkTS'
import { BusinessError } from '@kit.BasicServicesKit'
import { fileIo as fs } from '@kit.CoreFileKit'
import { ArchiveExtractionRequest, ArchiveExtractionService } from './ArchiveExtractionService'
import { copyPickedArchiveUriToSandbox } from './LocalImportCoordinator'
import { Chapter, Page } from '../model/ComicModels'
import { ComicArchiveBookmark } from './ComicArchiveBookmarkParser'
import { closeFolderComicZip, comicZipSourceVersion, isComicZip, registerFolderComicZip } from './ComicZipPage'
import { getBaseName } from './ImageSortUtils'

export interface LocalFolderArchivePages {
  rootDir: string
  pages: Page[]
  bookmarks: ComicArchiveBookmark[]
}

/** The selected folder owns the outer chapter identity. An archive may hold
 * several inner chapters; keep their pages in order and expose their offsets
 * as reader contents without persisting temporary extraction paths. */
export function flattenFolderArchiveChapters(chapters: Chapter[]): LocalFolderArchivePages {
  const pages: Page[] = []
  const bookmarks: ComicArchiveBookmark[] = []
  chapters.forEach((chapter: Chapter): void => {
    if (chapter.pages.length === 0) return
    if (chapters.length > 1) bookmarks.push({ title: chapter.title, pageIndex: pages.length })
    chapter.pages.forEach((page: Page): void => { pages.push(page) })
  })
  return { rootDir: '', pages, bookmarks }
}

/** The folder remains the authority. Seekable ZIPs use the original grant.
 * Path-only formats and nonseekable providers keep the temporary-copy path.
 * @throws 打开、解码或清理失败时向阅读流程传播，不返回未完成的章节。 */
export async function openLocalFolderArchive(cacheDir: string, sourceUri: string): Promise<LocalFolderArchivePages> {
  const parent = `${cacheDir}/local-folder-archives`
  try {
    await fs.mkdir(parent, true)
  } catch (error) {
    if ((error as BusinessError).code !== 13900015 || !(await fs.stat(parent)).isDirectory()) throw error as Error
  }
  const rootDir = `${parent}/${util.generateRandomUUID()}`
  await fs.mkdir(rootDir, false)
  try {
    const request: ArchiveExtractionRequest = {
      archivePath: sourceUri,
      sandboxZipPath: `${rootDir}/archive.zip`,
      extractionDir: `${rootDir}/extract`,
      cleanOutputDir: false,
      skipEpubCover: true,
      skipPdfCover: true,
    }
    const service = new ArchiveExtractionService()
    if (isComicZip(sourceUri)) {
      const sessionId = getBaseName(rootDir)
      const source = await fs.open(sourceUri, fs.OpenMode.READ_ONLY)
      try {
        const version = await comicZipSourceVersion(source.fd).catch((): undefined => undefined)
        if (version !== undefined) {
          request.folderZip = { fd: source.fd, pageArchive: registerFolderComicZip(sessionId, sourceUri, version) }
          const direct = await service.extractArchive(request)
          if (await comicZipSourceVersion(source.fd) !== version) throw new Error('Folder ZIP changed while indexing')
          const opened = flattenFolderArchiveChapters(direct.importResult.comic.chapters)
          opened.rootDir = rootDir
          return opened
        }
      } catch (error) {
        if (!(error as Error).message?.includes('Cannot seek ZIP descriptor')) throw error as Error
        closeFolderComicZip(sessionId)
        request.folderZip = undefined
      } finally {
        await fs.close(source)
      }
    }
    await copyPickedArchiveUriToSandbox(sourceUri, request.sandboxZipPath)
    const result = await service.extractArchive(request)
    const opened = flattenFolderArchiveChapters(result.importResult.comic.chapters)
    opened.rootDir = rootDir
    return opened
  } catch (error) {
    await removeLocalFolderArchive(rootDir)
    throw error as Error
  }
}

export async function removeLocalFolderArchive(rootDir: string): Promise<void> {
  closeFolderComicZip(getBaseName(rootDir))
  try { await fs.rmdir(rootDir) } catch (_error) { /* Cache may already be gone. */ }
}
