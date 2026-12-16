import type { BusinessError } from '@kit.BasicServicesKit'
import { fileIo as fs } from '@kit.CoreFileKit'
import { writeAppTextFile } from './AppFileTextPersistence'

export const DOWNLOAD_INDEX_FILE_NAME: string = '.koma-download-index.v1.json'
export const DOWNLOAD_METADATA_DIR_NAME: string = '.koma'
export const DOWNLOAD_MANIFEST_FILE_NAME: string = 'manifest.json'
export const DOWNLOAD_PREVIOUS_MANIFEST_FILE_NAME: string = 'manifest.v1.json'
export const DOWNLOAD_LEGACY_MANIFEST_FILE_NAME: string = 'manifest.v1.json'

const DOWNLOAD_INDEX_SCHEMA_VERSION: number = 1
const MAX_SEGMENT_LENGTH: number = 80

export interface DownloadComicIndexEntry {
  directory: string
  title: string
  sourceId?: string
  sourceName?: string
  chapters: Record<string, DownloadChapterIndexEntry>
}

export interface DownloadChapterIndexEntry {
  directory: string
  title: string
}

export interface DownloadDirectoryIndexFile {
  schemaVersion: number
  comics: Record<string, DownloadComicIndexEntry>
}

export interface PreparedDownloadDirectoryIndex {
  index: DownloadDirectoryIndexFile
  revision: string
  payload?: string
}

export interface EnsuredDownloadDirectory {
  chapterDir: string
  indexChanged: boolean
}

export interface DownloadDirectoryIdentity {
  comicId: string
  chapterId: string
  comicTitle: string
  chapterTitle: string
  sourceId?: string
  sourceName?: string
}

function normalize(value: string): string {
  return value.replace(/\\/g, '/').trim()
}

function joinPath(parent: string, child: string): string {
  const left = normalize(parent).replace(/\/+$/, '')
  const right = normalize(child).replace(/^\/+/, '').replace(/\/+$/, '')
  return right.length === 0 ? left : left + '/' + right
}

function isDirectory(path: string): boolean {
  try {
    return fs.accessSync(path) && fs.statSync(path).isDirectory()
  } catch (_error) {
    return false
  }
}

// Classify errors only at a known local write. The same code from a source or
// network operation says nothing about DOWNLOAD. Keep the native code for
// callers such as CBZ publication that distinguish insufficient space.
export function downloadWriteError(error: Error, creatingDirectory: boolean): Error {
  const code = (error as BusinessError)?.code
  const reason = code === 13900001 || code === 13900012 ? 'download_directory_denied' :
    creatingDirectory ? 'download_directory_unavailable' : 'download_publish_failed'
  const failure = new Error(reason) as BusinessError
  if (typeof code === 'number') failure.code = code
  return failure
}

// Do not persist arbitrary platform messages, which can contain user paths.
export function downloadWriteFailureReason(error: Error): string | undefined {
  const reason = error?.message
  return reason === 'download_directory_denied' || reason === 'download_directory_unavailable' ||
    reason === 'download_publish_failed' ? reason : undefined
}

/** @throws 创建目录失败且路径不可访问时向调用者传播。 */
function ensureDirectory(path: string): void {
  try {
    fs.mkdirSync(path, true)
  } catch (error) {
    if (isDirectory(path)) return
    throw downloadWriteError(error as Error, true)
  }
}

export function sanitizeDownloadSegment(value: string, fallback: string): string {
  let result = value.trim()
    .replace(/[\/\\:*?"<>|]/g, ' ')
    .replace(/[\u0000-\u001f]/g, ' ')
    .replace(/\s+/g, ' ')
    .trim()
    .replace(/[. ]+$/g, '')
  if (result.length === 0 || result === '.' || result === '..') result = fallback
  if (result.length > MAX_SEGMENT_LENGTH) result = result.substring(0, MAX_SEGMENT_LENGTH).trim()
  return result.length === 0 ? fallback : result
}

export function downloadComicDirectoryName(comicTitle: string, sourceName: string = ''): string {
  const title = sanitizeDownloadSegment(comicTitle, '作品')
  const source = sanitizeDownloadSegment(sourceName, '')
  if (source.length === 0) return title
  const boundedSource = source.substring(0, 32).trim()
  const suffix = ' [' + boundedSource + ']'
  const titleBudget = Math.max(1, MAX_SEGMENT_LENGTH - suffix.length)
  const boundedTitle = title.substring(0, titleBudget).trimEnd()
  return sanitizeDownloadSegment((boundedTitle.length > 0 ? boundedTitle : '作品') + suffix, '作品')
}

/** @throws 目标目录检查失败时向调用者传播。 */
export function uniqueDownloadDirectory(parent: string, requested: string): string {
  let candidate = requested
  let suffix = 2
  while (isDirectory(joinPath(parent, candidate)) ||
    fs.accessSync(joinPath(parent, candidate))) {
    candidate = requested + ' (' + suffix + ')'
    suffix += 1
  }
  return candidate
}

export function downloadPageFileName(pageIndex: number, extension: string): string {
  const normalizedExtension = extension.trim().replace(/^\./, '').toLowerCase() || 'jpg'
  return String(Math.max(0, Math.floor(pageIndex)) + 1).padStart(3, '0') + '.' + normalizedExtension
}

export function downloadIndexPath(indexDir: string): string {
  return joinPath(indexDir, DOWNLOAD_INDEX_FILE_NAME)
}

export function downloadManifestPath(chapterDir: string): string {
  return joinPath(joinPath(chapterDir, DOWNLOAD_METADATA_DIR_NAME), DOWNLOAD_MANIFEST_FILE_NAME)
}

export function previousDownloadManifestPath(chapterDir: string): string {
  return joinPath(joinPath(chapterDir, DOWNLOAD_METADATA_DIR_NAME), DOWNLOAD_PREVIOUS_MANIFEST_FILE_NAME)
}

export function legacyDownloadManifestPath(chapterDir: string): string {
  return joinPath(chapterDir, DOWNLOAD_LEGACY_MANIFEST_FILE_NAME)
}

function flatDownloadMetadataRoot(comicDir: string): string {
  return joinPath(comicDir, DOWNLOAD_METADATA_DIR_NAME + '/chapters')
}

/** The chapter token remains stable even when its public folder is removed. */
export function flatDownloadMetadataDirectory(chapterDir: string): string {
  const slash = chapterDir.lastIndexOf('/')
  return joinPath(flatDownloadMetadataRoot(chapterDir.substring(0, slash)), chapterDir.substring(slash + 1))
}

export function flatDownloadManifestPath(chapterDir: string): string {
  return joinPath(flatDownloadMetadataDirectory(chapterDir), DOWNLOAD_MANIFEST_FILE_NAME)
}

/** @throws 目标章节路径检查失败时向调用者传播。 */
export function uniqueDownloadChapterDirectory(comicDir: string, requested: string): string {
  let directory = requested
  let suffix = 2
  while (fs.accessSync(joinPath(comicDir, directory)) ||
    fs.accessSync(flatDownloadMetadataDirectory(joinPath(comicDir, directory)))) {
    directory = requested + ' (' + suffix + ')'
    suffix += 1
  }
  return directory
}

/** @throws 章节目录列举或清单路径检查失败时向调用者传播。 */
export function indexedDownloadChapterNames(comicDir: string): string[] {
  const entries = fs.listFileSync(comicDir).filter((name: string): boolean =>
    !name.startsWith('.') && isDirectory(joinPath(comicDir, name)))
  const metadata = flatDownloadMetadataRoot(comicDir)
  if (isDirectory(metadata)) {
    for (const name of fs.listFileSync(metadata)) {
      if (!entries.includes(name) && fs.accessSync(flatDownloadManifestPath(joinPath(comicDir, name)))) entries.push(name)
    }
  }
  return entries
}

/** @throws 章节清单路径检查失败时向调用者传播。 */
function hasIndexedDownloadChapter(chapterDir: string): boolean {
  return isDirectory(chapterDir) || fs.accessSync(flatDownloadManifestPath(chapterDir))
}

export function emptyDownloadDirectoryIndex(): DownloadDirectoryIndexFile {
  return { schemaVersion: DOWNLOAD_INDEX_SCHEMA_VERSION, comics: {} }
}

function normalizeComicEntry(value: DownloadComicIndexEntry | undefined): DownloadComicIndexEntry | undefined {
  if (value === undefined || typeof value.directory !== 'string' || value.directory.length === 0) return undefined
  const chapters: Record<string, DownloadChapterIndexEntry> = {}
  const source = value.chapters ?? {}
  Object.keys(source).forEach((chapterId: string) => {
    const chapter = source[chapterId]
    if (chapter !== undefined && typeof chapter.directory === 'string' && chapter.directory.length > 0) {
      chapters[chapterId] = {
        directory: chapter.directory,
        title: typeof chapter.title === 'string' ? chapter.title : '',
      }
    }
  })
  return {
    directory: value.directory,
    title: typeof value.title === 'string' ? value.title : '',
    sourceId: typeof value.sourceId === 'string' ? value.sourceId : undefined,
    sourceName: typeof value.sourceName === 'string' ? value.sourceName : undefined,
    chapters,
  }
}

function normalizeIndex(value: DownloadDirectoryIndexFile | undefined): DownloadDirectoryIndexFile {
  const result = emptyDownloadDirectoryIndex()
  if (value === undefined || value.schemaVersion !== DOWNLOAD_INDEX_SCHEMA_VERSION || value.comics === undefined) {
    return result
  }
  Object.keys(value.comics).forEach((comicId: string) => {
    const comic = normalizeComicEntry(value.comics[comicId])
    if (comic !== undefined) result.comics[comicId] = comic
  })
  return result
}

interface CachedDownloadDirectoryIndex {
  indexIno: number | bigint
  indexModifiedAt: number | bigint
  rootExists: boolean
  rootModifiedAt?: number | bigint
  index: DownloadDirectoryIndexFile
}

const cachedDirectoryIndices: Map<string, CachedDownloadDirectoryIndex> = new Map<string, CachedDownloadDirectoryIndex>()

function cloneDownloadDirectoryIndex(source: DownloadDirectoryIndexFile): DownloadDirectoryIndexFile {
  const comics: Record<string, DownloadComicIndexEntry> = {}
  Object.keys(source.comics).forEach((comicId: string): void => {
    const comic = source.comics[comicId]
    const chapters: Record<string, DownloadChapterIndexEntry> = {}
    Object.keys(comic.chapters).forEach((chapterId: string): void => {
      const chapter = comic.chapters[chapterId]
      chapters[chapterId] = { directory: chapter.directory, title: chapter.title }
    })
    comics[comicId] = {
      directory: comic.directory,
      title: comic.title,
      sourceId: comic.sourceId,
      sourceName: comic.sourceName,
      chapters,
    }
  })
  return { schemaVersion: source.schemaVersion, comics }
}

function cachedIndexKey(rootDir: string, indexDir: string): string {
  return `${normalize(rootDir)}\u0000${normalize(indexDir)}`
}

/** @throws 索引路径检查失败时向调用者传播；缓存不匹配返回空值。 */
function readCachedDirectoryIndex(rootDir: string, indexDir: string): DownloadDirectoryIndexFile | undefined {
  const path = downloadIndexPath(indexDir)
  if (!fs.accessSync(path)) return undefined
  let indexStat: fs.Stat
  let rootExists = false
  let rootStat: fs.Stat | undefined
  try {
    indexStat = fs.statSync(path)
    if (indexStat.mtimeNs === undefined) return undefined
    rootExists = isDirectory(rootDir)
    if (rootExists) {
      rootStat = fs.statSync(rootDir)
      if (rootStat.mtimeNs === undefined) return undefined
    }
  } catch (_error) {
    return undefined
  }
  const cached = cachedDirectoryIndices.get(cachedIndexKey(rootDir, indexDir))
  if (cached === undefined || cached.indexIno !== indexStat.ino ||
    cached.indexModifiedAt !== indexStat.mtimeNs || cached.rootExists !== rootExists ||
    cached.rootModifiedAt !== rootStat?.mtimeNs) {
    return undefined
  }
  return cloneDownloadDirectoryIndex(cached.index)
}

function updateCachedDirectoryIndex(rootDir: string, indexDir: string, index: DownloadDirectoryIndexFile): void {
  const path = downloadIndexPath(indexDir)
  try {
    if (!fs.accessSync(path)) return
    const indexStat = fs.statSync(path)
    if (indexStat.mtimeNs === undefined) return
    const rootExists = isDirectory(rootDir)
    const rootStat = rootExists ? fs.statSync(rootDir) : undefined
    if (rootStat !== undefined && rootStat.mtimeNs === undefined) return
    cachedDirectoryIndices.set(cachedIndexKey(rootDir, indexDir), {
      indexIno: indexStat.ino,
      indexModifiedAt: indexStat.mtimeNs,
      rootExists,
      rootModifiedAt: rootStat?.mtimeNs,
      index: cloneDownloadDirectoryIndex(index),
    })
  } catch (_error) {
  }
}

/** @throws 索引路径检查失败时向调用者传播；读取或解析失败返回空值。 */
export function loadDownloadDirectoryIndex(indexDir: string): DownloadDirectoryIndexFile | undefined {
  const path = downloadIndexPath(indexDir)
  if (!fs.accessSync(path)) return undefined
  try {
    return normalizeIndex(JSON.parse(fs.readTextSync(path, { encoding: 'utf-8' })) as DownloadDirectoryIndexFile)
  } catch (_error) {
    return undefined
  }
}

/** @throws 下载索引目录检查或写入失败时向调用方传播。 */
export function saveDownloadDirectoryIndex(indexDir: string, index: DownloadDirectoryIndexFile,
  rootDir?: string): void {
  ensureDirectory(indexDir)
  writeAppTextFile(downloadIndexPath(indexDir), JSON.stringify(index))
  if (rootDir !== undefined) updateCachedDirectoryIndex(rootDir, indexDir, index)
}

function readManifestIdentity(path: string): DownloadDirectoryIdentity | undefined {
  try {
    const parsed = JSON.parse(fs.readTextSync(path, { encoding: 'utf-8' })) as Record<string, Object>
    const comicId = parsed.comicId
    const chapterId = parsed.chapterId
    if (typeof comicId !== 'string' || comicId.length === 0 ||
      typeof chapterId !== 'string' || chapterId.length === 0) return undefined
    const comicTitle = parsed.comicTitle
    const chapterTitle = parsed.chapterTitle
    const sourceId = parsed.sourceId
    const sourceName = parsed.sourceName
    return {
      comicId,
      chapterId,
      comicTitle: typeof comicTitle === 'string' ? comicTitle : '',
      chapterTitle: typeof chapterTitle === 'string' ? chapterTitle : '',
      sourceId: typeof sourceId === 'string' ? sourceId : undefined,
      sourceName: typeof sourceName === 'string' ? sourceName : undefined,
    }
  } catch (_error) {
    return undefined
  }
}

/** Build a path index from the manifests already on disk. */
export function scanDownloadDirectoryIndex(rootDir: string): DownloadDirectoryIndexFile {
  const index = emptyDownloadDirectoryIndex()
  if (!isDirectory(rootDir)) return index
  let comics: string[] = []
  try { comics = fs.listFileSync(rootDir) } catch (_error) { return index }
  for (const comicName of comics) {
    if (comicName.startsWith('.') || comicName === 'Koma-Backups') continue
    const comicDir = joinPath(rootDir, comicName)
    if (!isDirectory(comicDir)) continue
    let chapters: string[] = []
    try { chapters = indexedDownloadChapterNames(comicDir) } catch (_error) { continue }
    for (const chapterName of chapters) {
      const chapterDir = joinPath(comicDir, chapterName)
      const manifest = readManifestIdentity(flatDownloadManifestPath(chapterDir)) ??
        readManifestIdentity(downloadManifestPath(chapterDir)) ??
        readManifestIdentity(previousDownloadManifestPath(chapterDir)) ??
        readManifestIdentity(legacyDownloadManifestPath(chapterDir))
      if (manifest === undefined) continue
      const comic = index.comics[manifest.comicId] ?? {
        directory: comicName, title: manifest.comicTitle,
        sourceId: manifest.sourceId, sourceName: manifest.sourceName,
        chapters: {},
      }
      comic.title = comic.title.length > 0 ? comic.title : manifest.comicTitle
      if ((comic.sourceId ?? '').length === 0 && (manifest.sourceId ?? '').length > 0) comic.sourceId = manifest.sourceId
      if ((comic.sourceName ?? '').length === 0 && (manifest.sourceName ?? '').length > 0) comic.sourceName = manifest.sourceName
      comic.chapters[manifest.chapterId] = {
        directory: chapterName,
        title: manifest.chapterTitle,
      }
      index.comics[manifest.comicId] = comic
    }
  }
  return index
}

function rootNeedsDirectoryScan(rootDir: string, index: DownloadDirectoryIndexFile): boolean {
  if (!isDirectory(rootDir)) return false
  let entries: string[] = []
  try {
    entries = fs.listFileSync(rootDir)
  } catch (_error) {
    return false
  }
  const indexedDirectories = new Set<string>()
  Object.keys(index.comics).forEach((comicId: string) => {
    const directory = index.comics[comicId].directory
    if (directory.length > 0) indexedDirectories.add(directory)
  })
  return entries.some((name: string): boolean => {
    return !name.startsWith('.') && name !== 'Koma-Backups' &&
      isDirectory(joinPath(rootDir, name)) && !indexedDirectories.has(name)
  })
}

/** @throws 目录检查或扫描失败时向调用者传播。 */
export function loadOrScanDownloadDirectoryIndex(rootDir: string, indexDir: string,
  forceScan: boolean = false, persistRefresh: boolean = true): DownloadDirectoryIndexFile {
  const legacyPath = downloadIndexPath(rootDir)
  const legacyExists = fs.accessSync(legacyPath)
  const legacyTempExists = fs.accessSync(legacyPath + '.tmp')
  if (!forceScan && !legacyExists && !legacyTempExists) {
    const fastCached = readCachedDirectoryIndex(rootDir, indexDir)
    if (fastCached !== undefined) return fastCached
  }
  const cached = loadDownloadDirectoryIndex(indexDir)
  if (!forceScan && cached !== undefined && !legacyExists && !legacyTempExists && !rootNeedsDirectoryScan(rootDir, cached)) {
    updateCachedDirectoryIndex(rootDir, indexDir, cached)
    return cached
  }
  const loaded = cached ?? (legacyExists ? loadDownloadDirectoryIndex(rootDir) : undefined)
  const scanned = scanDownloadDirectoryIndex(rootDir)
  const merged = emptyDownloadDirectoryIndex()
  const previous: Record<string, DownloadComicIndexEntry> = loaded?.comics ?? {}
  Object.keys(previous).forEach((comicId: string) => {
    const comic = previous[comicId]
    const comicDir = joinPath(rootDir, comic.directory)
    if (!isDirectory(comicDir)) return
    const chapters: Record<string, DownloadChapterIndexEntry> = {}
    Object.keys(comic.chapters).forEach((chapterId: string) => {
      const chapter = comic.chapters[chapterId]
      if (hasIndexedDownloadChapter(joinPath(comicDir, chapter.directory))) chapters[chapterId] = chapter
    })
    merged.comics[comicId] = {
      directory: comic.directory,
      title: comic.title,
      sourceId: comic.sourceId,
      sourceName: comic.sourceName,
      chapters,
    }
  })
  Object.keys(scanned.comics).forEach((comicId: string) => {
    const diskComic = scanned.comics[comicId]
    const existing = merged.comics[comicId]
    if (existing === undefined) {
      merged.comics[comicId] = diskComic
      return
    }
    if (existing.title.length === 0 && diskComic.title.length > 0) existing.title = diskComic.title
    if ((existing.sourceId ?? '').length === 0 && (diskComic.sourceId ?? '').length > 0) {
      existing.sourceId = diskComic.sourceId
    }
    if ((existing.sourceName ?? '').length === 0 && (diskComic.sourceName ?? '').length > 0) {
      existing.sourceName = diskComic.sourceName
    }
    const comicDir = joinPath(rootDir, existing.directory)
    Object.keys(diskComic.chapters).forEach((chapterId: string) => {
      const diskChapter = diskComic.chapters[chapterId]
      if (existing.chapters[chapterId] === undefined && hasIndexedDownloadChapter(joinPath(comicDir, diskChapter.directory))) {
        existing.chapters[chapterId] = diskChapter
      }
    })
  })
  // A background observer only reports what it found. It must not overwrite
  // directory assignments that a download or conversion may be committing.
  if (!persistRefresh) return merged
  // The public file was a cache. Keep it until the replacement in app storage
  // has been committed, so interruption during upgrade can retry safely.
  if (cached === undefined || JSON.stringify(cached) !== JSON.stringify(merged)) {
    saveDownloadDirectoryIndex(indexDir, merged, rootDir)
  } else {
    updateCachedDirectoryIndex(rootDir, indexDir, merged)
  }
  removeLegacyDirectoryIndex(legacyPath)
  return merged
}

function removeLegacyDirectoryIndex(legacyPath: string): void {
  for (const path of [legacyPath, legacyPath + '.tmp']) {
    try {
      if (fs.accessSync(path)) fs.unlinkSync(path)
    } catch (_error) {
      // File manager access may change while the app is running. Retry on reopen.
    }
  }
}

function directoryIndexRevision(rootDir: string, indexDir: string): string {
  const legacy = downloadIndexPath(rootDir)
  return [rootDir, downloadIndexPath(indexDir), legacy, legacy + '.tmp'].map((path: string): string => {
    if (!fs.accessSync(path)) return ''
    const stat = fs.statSync(path)
    return `${stat.ino}:${stat.mtimeNs ?? stat.mtime}:${stat.size}`
  }).join('|')
}

/** Traversal and JSON serialization are safe to repeat off-thread. Only the
 * owner that still sees the same on-disk index can publish a scanned snapshot.
 * @throws 索引读取或扫描失败时中止准备，不提供空快照。 */
export function prepareDownloadDirectoryIndex(rootDir: string, indexDir: string): PreparedDownloadDirectoryIndex {
  const revision = directoryIndexRevision(rootDir, indexDir)
  const existing = loadDownloadDirectoryIndex(indexDir)
  const index = loadOrScanDownloadDirectoryIndex(rootDir, indexDir, false, false)
  const json = JSON.stringify(index)
  const payload = existing === undefined || JSON.stringify(existing) !== json ? json : undefined
  return { index, revision, payload }
}

/** @throws 目录创建或索引发布失败时中止下载。只有版本冲突返回 false 供重试。 */
export function adoptDownloadDirectoryIndex(rootDir: string, indexDir: string,
  prepared: PreparedDownloadDirectoryIndex): boolean {
  if (prepared.revision !== directoryIndexRevision(rootDir, indexDir)) return false
  ensureDirectory(rootDir)
  if (prepared.payload !== undefined) {
    ensureDirectory(indexDir)
    writeAppTextFile(downloadIndexPath(indexDir), prepared.payload)
  }
  removeLegacyDirectoryIndex(downloadIndexPath(rootDir))
  updateCachedDirectoryIndex(rootDir, indexDir, prepared.index)
  return true
}

/** Apply the worker's discoveries to the latest index, without replacing
 * mappings that a download or conversion wrote while the worker was reading.
 * @throws 索引读取或写入失败时向队列恢复流程传播。 */
export function rememberScannedDownloadDirectories(rootDir: string, indexDir: string,
  scanned: DownloadDirectoryIndexFile): void {
  const current = loadDownloadDirectoryIndex(indexDir) ?? emptyDownloadDirectoryIndex()
  let changed = false
  Object.keys(scanned.comics).forEach((comicId: string): void => {
    const discovered = scanned.comics[comicId]
    const known = current.comics[comicId]
    if (known !== undefined && known.directory !== discovered.directory) return
    const comic = known ?? {
      directory: discovered.directory, title: discovered.title, sourceId: discovered.sourceId,
      sourceName: discovered.sourceName, chapters: {},
    } as DownloadComicIndexEntry
    const comicDir = joinPath(rootDir, comic.directory)
    Object.keys(discovered.chapters).forEach((chapterId: string): void => {
      const chapter = discovered.chapters[chapterId]
      if (comic.chapters[chapterId] !== undefined || !hasIndexedDownloadChapter(joinPath(comicDir, chapter.directory))) return
      comic.chapters[chapterId] = chapter
      current.comics[comicId] = comic
      changed = true
    })
  })
  if (changed) saveDownloadDirectoryIndex(indexDir, current, rootDir)
}

function comicNeedsLabels(comic: DownloadComicIndexEntry, identity: DownloadDirectoryIdentity): boolean {
  return (comic.title.length === 0 && identity.comicTitle.length > 0) ||
    ((comic.sourceId ?? '').length === 0 && (identity.sourceId ?? '').length > 0) ||
    ((comic.sourceName ?? '').length === 0 && (identity.sourceName ?? '').length > 0)
}

/** @throws 已有下载目录检查失败时向调用方传播。 */
export function existingDownloadDirectory(rootDir: string, index: DownloadDirectoryIndexFile,
  identity: DownloadDirectoryIdentity): string | undefined {
  const comic = index.comics[identity.comicId]
  const chapter = comic?.chapters[identity.chapterId]
  if (comic === undefined || chapter === undefined || comicNeedsLabels(comic, identity)) return undefined
  const path = joinPath(joinPath(rootDir, comic.directory), chapter.directory)
  return hasIndexedDownloadChapter(path) ? path : undefined
}

/** @throws 创建或检查目录失败时向下载流程传播，未创建的章节不能写入索引。 */
export function ensureDownloadDirectory(rootDir: string, index: DownloadDirectoryIndexFile,
  identity: DownloadDirectoryIdentity, indexDir: string): EnsuredDownloadDirectory {
  let indexChanged = false
  let createdComic = false
  let comic = index.comics[identity.comicId]
  if (comic === undefined || !isDirectory(joinPath(rootDir, comic.directory))) {
    const requested = downloadComicDirectoryName(identity.comicTitle, identity.sourceName)
    const directory = uniqueDownloadDirectory(rootDir, requested)
    ensureDirectory(joinPath(rootDir, directory))
    comic = { directory, title: identity.comicTitle, sourceId: identity.sourceId, sourceName: identity.sourceName,
      chapters: {} }
    index.comics[identity.comicId] = comic
    createdComic = true
    indexChanged = true
  } else if (comicNeedsLabels(comic, identity)) {
    comic.title = comic.title || identity.comicTitle
    comic.sourceId = comic.sourceId || identity.sourceId
    comic.sourceName = comic.sourceName || identity.sourceName
    indexChanged = true
  }
  const comicDir = joinPath(rootDir, comic.directory)
  let chapter = comic.chapters[identity.chapterId]
  if (chapter === undefined || !hasIndexedDownloadChapter(joinPath(comicDir, chapter.directory))) {
    const requested = sanitizeDownloadSegment(identity.chapterTitle, '章节')
    try {
      chapter = { directory: uniqueDownloadChapterDirectory(comicDir, requested), title: identity.chapterTitle }
      ensureDirectory(joinPath(comicDir, chapter.directory))
    } catch (error) {
      // A retry can reuse the work directory we just created. Do not delete
      // an empty directory or claim an unrelated folder with the same name.
      if (createdComic) saveDownloadDirectoryIndex(indexDir, index, rootDir)
      throw error as Error
    }
    comic.chapters[identity.chapterId] = chapter
    indexChanged = true
  }
  return { chapterDir: joinPath(comicDir, chapter.directory), indexChanged }
}
