import { util } from '@kit.ArkTS'
import { fileIo as fs } from '@kit.CoreFileKit'
import { getBaseName, isComicZip, isSafeArchiveEntryPath } from './ImageSortUtils'
import { nativeComicArchive } from './NativeArchiveExtraction'

export { isComicZip } from './ImageSortUtils'

const PAGE_PREFIX = 'koma-zip-page://'
const COMIC_ZIP_PAGE_LIMIT = 128 * 1024 * 1024
const FOLDER_ZIP_SESSION_PREFIX = 'folder-session:'

interface FolderComicZipSession {
  sourceUri: string
  version: string
}

const folderZipSessions: Map<string, FolderComicZipSession> = new Map()

/** @throws 文件状态读取失败时向压缩包阅读或索引流程传播。 */
export async function comicZipSourceVersion(fd: number): Promise<string> {
  const stat = await fs.stat(fd)
  return `${stat.ino}:${stat.size}:${stat.mtimeNs ?? stat.mtime}:${stat.ctimeNs ?? stat.ctime}`
}

export function registerFolderComicZip(sessionId: string, sourceUri: string, version: string): string {
  const key = FOLDER_ZIP_SESSION_PREFIX + sessionId
  folderZipSessions.set(key, { sourceUri, version })
  return key
}

export function closeFolderComicZip(sessionId: string): void {
  folderZipSessions.delete(FOLDER_ZIP_SESSION_PREFIX + sessionId)
}

export interface ComicZipPage {
  archive: string
  entry: string
}

export function comicZipPageUri(archive: string, entry: string, revision?: string): string {
  const base = PAGE_PREFIX + encodeURIComponent(archive) + '/' + encodeURIComponent(entry)
  return revision === undefined ? base : base + '/' + encodeURIComponent(revision)
}

export function parseComicZipPage(uri: string): ComicZipPage | undefined {
  if (!uri.startsWith(PAGE_PREFIX)) return undefined
  const parts = uri.substring(PAGE_PREFIX.length).split('/')
  if (parts.length !== 2 && parts.length !== 3) return undefined
  try {
    const archive = decodeURIComponent(parts[0])
    const entry = decodeURIComponent(parts[1])
    const folderSession = /^folder-session:[0-9a-f-]{36}$/i.test(archive)
    if ((!folderSession && (!archive.startsWith('/') || !isComicZip(archive) || archive.includes('\\') ||
      archive.split('/').includes('..') || archive.includes('\u0000'))) || !isSafeArchiveEntryPath(entry)) return undefined
    return { archive, entry }
  } catch (_error) {
    return undefined
  }
}

/** @throws 文件打开、版本检查、页面读取或关闭失败时向页面请求传播。 */
async function withComicZipPageSource<T>(page: ComicZipPage, read: (source: string | number) => Promise<T>): Promise<T> {
  if (!page.archive.startsWith(FOLDER_ZIP_SESSION_PREFIX)) return read(page.archive)
  const session = folderZipSessions.get(page.archive)
  if (session === undefined) throw new Error('Folder ZIP reader session is closed')
  // Each in-flight page owns an independent offset and closes its descriptor.
  const file = await fs.open(session.sourceUri, fs.OpenMode.READ_ONLY)
  try {
    if (await comicZipSourceVersion(file.fd) !== session.version) throw new Error('Folder ZIP changed during reading')
    return await read(file.fd)
  } finally {
    await fs.close(file)
  }
}

/** @throws 压缩包页面读取失败时向调用方传播。 */
export function readComicZipPage(page: ComicZipPage): Promise<ArrayBuffer> {
  return withComicZipPageSource(page, (source: string | number): Promise<ArrayBuffer> => readComicZipImage(source, page.entry))
}

/** @throws 压缩包页面复制失败时向调用方传播。 */
export function copyComicZipPage(page: ComicZipPage, destination: string): Promise<void> {
  return withComicZipPageSource(page, (source: string | number): Promise<void> => copyComicZipImage(source, page.entry, destination))
}

export function readComicZipImage(archive: string | number, entry: string): Promise<ArrayBuffer> {
  return nativeComicArchive.readZipEntry(archive, entry, COMIC_ZIP_PAGE_LIMIT)
}

export function copyComicZipImage(archive: string | number, entry: string, destination: string): Promise<void> {
  return nativeComicArchive.copyZipEntry(archive, entry, COMIC_ZIP_PAGE_LIMIT, destination)
}

/** @throws 缺少 ComicInfo 或会话失效时由书签、元数据读取入口回退。 */
export async function readComicZipInfo(archive: string | number): Promise<string> {
  if (typeof archive === 'string' && archive.startsWith(FOLDER_ZIP_SESSION_PREFIX)) {
    return withComicZipPageSource({ archive, entry: 'ComicInfo.xml' }, (source: string | number) => readComicZipInfo(source))
  }
  const bytes = await nativeComicArchive.readZipEntry(archive, 'ComicInfo.xml', 4 * 1024 * 1024)
  return util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(bytes))
}

export function comicZipPageFilename(page: ComicZipPage): string {
  return getBaseName(page.entry)
}
