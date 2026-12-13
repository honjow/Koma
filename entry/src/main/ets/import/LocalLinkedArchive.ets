import { taskpool } from '@kit.ArkTS'
import { fileIo as fs, fileShare } from '@kit.CoreFileKit'
import { createSha256, digestHex } from '../Sha256'
import { Chapter, Comic, Page, isLinkedArchive } from '../model/ComicModels'
import { activateLocalLibraryFolderAccess, persistLocalLibraryFolderAccess } from '../model/LocalLibraryFolderAccessService'
import { comicZipSourceVersion } from './ComicZipPage'
import { isEpubArchivePath, isPdfArchivePath, isSupportedArchivePath } from './ImageSortUtils'
import { saveFolderArchiveCover, saveOpenedArchiveCover } from './LocalFolderArchiveCover'
import { OpenLocalArchive, openLocalArchiveDocument, removeLocalFolderArchive } from './LocalFolderArchiveReader'

interface FileIdentity {
  digest: string
  version: string
}

/** Only import and reassociation need to read every byte. An unchanged file
 * is opened by descriptor on subsequent reads, including after a restart.
 * @throws 不完整读取及摘要错误由调用方拒绝导入或拒绝使用变更的文件。 */
@Concurrent
function digestArchive(fd: number): string {
  const hash = createSha256()
  const buffer = new ArrayBuffer(512 * 1024)
  let total = 0
  while (true) {
    const count = fs.readSync(fd, buffer)
    if (count === 0) break
    hash.updateSync({ data: new Uint8Array(buffer, 0, count) })
    total += count
  }
  if (total === 0 || total !== fs.statSync(fd).size) throw new Error('linked_archive_unavailable')
  return digestHex(hash.digestSync().data)
}

/** @throws 获取原件身份失败时由单项导入或关联核验处理。 */
async function identity(uri: string, expected?: FileIdentity): Promise<FileIdentity> {
  const file = await fs.open(uri, fs.OpenMode.READ_ONLY)
  try {
    const version = await comicZipSourceVersion(file.fd)
    if (expected !== undefined && expected.version === version) return expected
    const digest = await taskpool.execute(new taskpool.Task(digestArchive, file.fd)) as string
    if (version !== await comicZipSourceVersion(file.fd)) throw new Error('linked_archive_changed')
    return { digest, version }
  } finally {
    await fs.close(file)
  }
}

/** @throws 索引过程中原件改变或消失时中止当前操作。 */
async function checkUnchanged(uri: string, version: string): Promise<void> {
  const file = await fs.open(uri, fs.OpenMode.READ_ONLY)
  try {
    if (await comicZipSourceVersion(file.fd) !== version) throw new Error('linked_archive_changed')
  } finally {
    await fs.close(file)
  }
}

/** Never revoke a containing folder or a permission that preceded an unsuccessful selection. */
export async function releaseLinkedArchive(uri: string): Promise<void> {
  if (!isSupportedArchivePath(uri)) return
  try {
    await fileShare.revokePermission([{ uri, operationMode: fileShare.OperationMode.READ_MODE }])
  } catch (_error) {
    // Removed or renamed files can already have lost their grant.
    console.warn('[LocalArchive] file_grant_release_failed')
  }
}

/** @throws 无法持久授权、核验或入库时由批量入口单独计入失败，重新关联保持旧记录。 */
export async function importLinkedArchive(cacheDir: string, uri: string, commit: (comic: Comic) => Promise<void>,
  replacing?: Comic): Promise<void> {
  if (!isSupportedArchivePath(uri)) throw new Error('linked_archive_unsupported')
  const access = await persistLocalLibraryFolderAccess(uri)
  if (access.status !== 'activated' && access.status !== 'persisted') throw new Error('linked_archive_permission')
  let accepted = false
  let opened: OpenLocalArchive | undefined
  try {
    const file = await identity(uri)
    if (replacing !== undefined && replacing.localImportOrigin?.linkedArchiveHash !== file.digest) {
      throw new Error('linked_archive_mismatch')
    }
    opened = await openLocalArchiveDocument(cacheDir, uri)
    await checkUnchanged(uri, file.version)
    const comic = opened.comic
    comic.localImportOrigin = { kind: 'archive', sourceUris: [uri], linkedArchiveHash: file.digest,
      linkedArchiveVersion: file.version }
    if (isEpubArchivePath(uri)) comic.localImportOrigin.epubOrderRevision = 1
    // No transient URI may escape the session. Keep the ordered page slots
    // for progress, marks and crops, and resolve the bytes only on demand.
    comic.coverUri = undefined
    comic.sourceCoverUri = undefined
    comic.chapters.forEach((chapter: Chapter, index: number): void => {
      chapter.pages.forEach((page: Page, slot: number): void => {
        page.uri = `koma-linked-page://${file.digest}/${index}/${slot}`
      })
    })
    await commit(comic)
    accepted = true
  } finally {
    if (opened !== undefined) await removeLocalFolderArchive(opened.rootDir)
    if (!accepted && access.status === 'persisted' && replacing?.sourcePath !== uri) await releaseLinkedArchive(uri)
  }
}

export async function verifiedLinkedArchive(comic: Comic): Promise<string> {
  const origin = comic.localImportOrigin
  if (!isLinkedArchive(comic) || origin?.linkedArchiveHash === undefined ||
    origin.sourceUris.length !== 1 || origin.sourceUris[0] !== comic.sourcePath || !isSupportedArchivePath(comic.sourcePath)) {
    throw new Error('linked_archive_unavailable')
  }
  const uri = origin.sourceUris[0]
  const access = await activateLocalLibraryFolderAccess(uri)
  if (access.status !== 'activated') throw new Error('linked_archive_unavailable')
  const expected: FileIdentity = { digest: origin.linkedArchiveHash, version: origin.linkedArchiveVersion ?? '' }
  const current = await identity(uri, expected).catch((): FileIdentity => { throw new Error('linked_archive_unavailable') })
  if (current.digest !== expected.digest) throw new Error('linked_archive_changed')
  return current.version
}

/** @throws 关联失效或目录不匹配时由阅读器、导出或封面队列分别处理。 */
export async function openLinkedArchive(cacheDir: string, comic: Comic): Promise<OpenLocalArchive> {
  const version = await verifiedLinkedArchive(comic)
  const uri = comic.localImportOrigin?.sourceUris[0] ?? ''
  const opened = await openLocalArchiveDocument(cacheDir, uri)
  try {
    await checkUnchanged(uri, version)
    if (comic.chapterCount !== opened.comic.chapters.length) throw new Error('linked_archive_changed')
    return opened
  } catch (error) {
    await removeLocalFolderArchive(opened.rootDir)
    throw error as Error
  }
}

export function linkedChapterPages(document: OpenLocalArchive, chapter: Chapter): Page[] {
  const current = document.comic.chapters[chapter.index]
  if (current === undefined || current.pages.length !== chapter.pageCount || current.pages.length === 0) {
    throw new Error('linked_archive_changed')
  }
  return current.pages
}

/** @throws 封面失败只由后台队列和详情修复入口记录，不回滚书架。 */
export async function repairLinkedCover(comic: Comic, filesDir: string, cacheDir: string): Promise<string | undefined> {
  const cover = comic.customCoverUri ? comic.sourceCoverUri : comic.coverUri
  if (cover && (!cover.startsWith('file:///') ||
    await fs.access(decodeURIComponent(cover.substring(7))).catch((): boolean => false))) return undefined
  if (isPdfArchivePath(comic.sourcePath) || isEpubArchivePath(comic.sourcePath)) {
    const version = await verifiedLinkedArchive(comic)
    const saved = await saveFolderArchiveCover(comic.sourcePath, filesDir, cacheDir)
    await checkUnchanged(comic.sourcePath, version)
    return saved
  }
  const opened = await openLinkedArchive(cacheDir, comic)
  try { return await saveOpenedArchiveCover(opened.comic, filesDir) }
  finally { await removeLocalFolderArchive(opened.rootDir) }
}
