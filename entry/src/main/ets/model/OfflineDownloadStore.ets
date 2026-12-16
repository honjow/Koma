import { comicZipPageUri } from '../import/ComicZipPage'
import { ComicZipEntry, nativeComicArchive } from '../import/NativeArchiveExtraction'
import { ImageProcessingHint } from './ImageBannerRules'
import { SourceTextOverlay, sourceTextOverlay } from './SourceTextOverlay'
import { writeAppTextFile } from './AppFileTextPersistence'
import { fileIo as fs, ListFileOptions } from '@kit.CoreFileKit'
import {
  ComicId,
  ComicSourceKind,
  PageId,
} from './ComicModels'
import {
  DownloadChapterIndexEntry,
  DownloadComicIndexEntry,
  DownloadDirectoryIdentity,
  DownloadDirectoryIndexFile,
  DOWNLOAD_METADATA_DIR_NAME,
  downloadManifestPath,
  downloadPageFileName,
  downloadWriteError,
  emptyDownloadDirectoryIndex,
  ensureDownloadDirectory,
  existingDownloadDirectory,
  flatDownloadManifestPath,
  flatDownloadMetadataDirectory,
  indexedDownloadChapterNames,
  legacyDownloadManifestPath,
  loadDownloadDirectoryIndex,
  loadOrScanDownloadDirectoryIndex,
  previousDownloadManifestPath,
  saveDownloadDirectoryIndex,
  scanDownloadDirectoryIndex,
} from './DownloadDirectoryIndex'

export const OFFLINE_DOWNLOAD_SCHEMA_VERSION: number = 1
export const OFFLINE_DOWNLOAD_ROOT_DIR_NAME: string = 'downloads'
export const OFFLINE_DOWNLOAD_MANIFEST_NAME: string = 'manifest.json'

export enum OfflineDownloadStatus {
  QUEUED = 'queued',
  DOWNLOADING = 'downloading',
  DOWNLOADED = 'downloaded',
  PARTIAL = 'partial',
  FAILED = 'failed',
  BLOCKED = 'blocked',
}

export enum OfflineDownloadedChapterStatus {
  DOWNLOADED = 'downloaded',
  PARTIAL = 'partial',
  CORRUPT = 'corrupt',
  MISSING = 'missing',
}

function parseOfflineDownloadStatus(value: string): OfflineDownloadStatus | undefined {
  if (value === OfflineDownloadStatus.QUEUED ||
    value === OfflineDownloadStatus.DOWNLOADING ||
    value === OfflineDownloadStatus.DOWNLOADED ||
    value === OfflineDownloadStatus.PARTIAL ||
    value === OfflineDownloadStatus.FAILED ||
    value === OfflineDownloadStatus.BLOCKED) {
    return value
  }
  return undefined
}

function isReaderReadyOfflineDownloadStatus(status: OfflineDownloadStatus): boolean {
  return status === OfflineDownloadStatus.DOWNLOADED || status === OfflineDownloadStatus.PARTIAL
}

export interface OfflineDownloadedPage {
  pageId: PageId
  pageIndex: number
  fileName?: string
  width?: number
  height?: number
  localPath: string
  archiveEntry?: string
  size: number
  contentHash?: string
  /** Public processing hint plus source settings/install identity; never request headers or credentials. */
  imageProcessingFingerprint?: string
  imageProcessingResolved?: boolean
  imageProcessing?: ImageProcessingHint
  /** Optional public source URL for source-owned presentation; never an access token. */
  sourceOriginalUri?: string
  sourceTextOverlay?: SourceTextOverlay
  /** The persisted file is canonical already; do not apply the source decode again. */
  requiredImageDecodeResolved?: boolean
  updatedAt: number
}

export function copyOfflineDownloadedPage(page: OfflineDownloadedPage): OfflineDownloadedPage {
  return {
    pageId: page.pageId, pageIndex: page.pageIndex, fileName: page.fileName,
    width: page.width, height: page.height, localPath: page.localPath, archiveEntry: page.archiveEntry,
    size: page.size, contentHash: page.contentHash, imageProcessing: page.imageProcessing,
    imageProcessingResolved: page.imageProcessingResolved, imageProcessingFingerprint: page.imageProcessingFingerprint,
    sourceOriginalUri: page.sourceOriginalUri, sourceTextOverlay: page.sourceTextOverlay,
    requiredImageDecodeResolved: page.requiredImageDecodeResolved, updatedAt: page.updatedAt,
  }
}

export interface OfflineChapterDownloadManifest {
  schemaVersion: number
  sourceKind?: ComicSourceKind
  sourceId?: string
  sourceName?: string
  sourceMangaUrl?: string
  comicId: ComicId
  comicTitle?: string
  seriesId: ComicId
  chapterId: string
  chapterTitle?: string
  pageCount: number
  downloadedPageCount: number
  status: OfflineDownloadStatus
  updatedAt: number
  pages: OfflineDownloadedPage[]
  integrityHash: string
  failureReasonCode?: string
}

export interface OfflineDownloadSummary {
  comicId: ComicId
  chapterId: string
  pageCount: number
  downloadedPageCount: number
  status: OfflineDownloadStatus
  updatedAt: number
  failureReasonCode?: string
}

export interface OfflineChapterManifestIdentity {
  sourceKind?: ComicSourceKind
  sourceId?: string
  sourceMangaUrl?: string
  seriesId?: ComicId
}

export interface OfflineChapterManifestLabels {
  comicTitle?: string
  chapterTitle?: string
  sourceName?: string
}

export function isCompletedLooseDownload(manifest: OfflineChapterDownloadManifest): boolean {
  return manifest.status === OfflineDownloadStatus.DOWNLOADED && manifest.pageCount > 0 &&
    manifest.pages.length === manifest.pageCount &&
    manifest.pages.every((page: OfflineDownloadedPage): boolean => page.archiveEntry === undefined)
}

interface OfflineDownloadObservedManifest {
  comicId: ComicId
  chapterId: string
  comicTitle?: string
  chapterTitle?: string
  sourceName?: string
  status: OfflineDownloadStatus
  pageCount: number
  downloadedPageCount: number
  updatedAt: number
  failureReasonCode?: string
}

export interface OfflineDownloadManifestObservation {
  comicId: ComicId
  chapterId: string
  status: OfflineDownloadedChapterStatus
  manifest?: OfflineDownloadObservedManifest
  pageCount: number
  availablePageCount: number
  missingPageCount: number
  reasonCode?: string
}

export interface OfflineDownloadManifestValidation extends OfflineDownloadManifestObservation {
  manifest?: OfflineChapterDownloadManifest
}

export interface OfflineDownloadManifestScanTarget {
  comicId: ComicId
  chapterId: string
}

export interface OfflineDownloadManifestScan {
  index: DownloadDirectoryIndexFile
  observations: OfflineDownloadManifestObservation[]
  scannedCount: number
  skippedCount: number
}

export interface OfflineDownloadValidationOptions {
  validateContentHash?: boolean
  /** A stopped writer's checkpoint can be checked without changing its manifest. */
  includeInterrupted?: boolean
  /** Startup reconciliation checks manifest structure only. Opening a chapter
   * and the explicit rescan keep the per-page file and hash checks. */
  skipPageFiles?: boolean
}

export interface DownloadCbzMigrationWork {
  comicId: string
  title: string
  chapterIds: string[]
}

function compareDeepestPathFirst(left: string, right: string): number {
  const leftDepth = left.split('/').length
  const rightDepth = right.split('/').length
  if (leftDepth !== rightDepth) {
    return rightDepth - leftDepth
  }
  return right.localeCompare(left)
}

function normalizeDownloadPath(value: string): string {
  return value.replace(/\\/g, '/').trim()
}

function normalizeOptionalManifestLabel(value: string | undefined): string | undefined {
  const normalized = value?.trim() ?? ''
  return normalized.length > 0 ? normalized : undefined
}

function normalizeOptionalPageDimension(value: number | undefined): number | undefined {
  if (value === undefined || !Number.isFinite(value) || value <= 0) {
    return undefined
  }
  return value
}

function trimTrailingSlash(value: string): string {
  let normalized = normalizeDownloadPath(value)
  while (normalized.length > 1 && normalized.endsWith('/')) {
    normalized = normalized.substring(0, normalized.length - 1)
  }
  return normalized
}

function hasTraversalSegment(path: string): boolean {
  return path.split('/').some((segment: string): boolean => segment === '..')
}

export function assertSafeOfflineDownloadRoot(filesDir: string, candidatePath: string): void {
  const normalizedFilesDir = trimTrailingSlash(filesDir)
  const normalizedCandidate = trimTrailingSlash(candidatePath)
  if (normalizedFilesDir.length === 0 || !normalizedFilesDir.startsWith('/') || hasTraversalSegment(normalizedFilesDir)) {
    throw new Error('unsafe offline download filesDir')
  }
  const expectedPrefix = `${normalizedFilesDir}/${OFFLINE_DOWNLOAD_ROOT_DIR_NAME}/`
  if (!normalizedCandidate.startsWith(expectedPrefix) || hasTraversalSegment(normalizedCandidate)) {
    throw new Error('unsafe offline download path')
  }
}

export function createOfflineDownloadStableHash(value: string): string {
  let hashA = 2166136261
  let hashB = 2166136261 ^ 0x9e3779b9
  for (let index = 0; index < value.length; index += 1) {
    const code = value.charCodeAt(index)
    hashA = Math.imul((hashA ^ code) >>> 0, 16777619) >>> 0
    hashB = Math.imul((hashB ^ (code + index)) >>> 0, 16777619) >>> 0
  }
  return `${hashA.toString(16).padStart(8, '0')}${hashB.toString(16).padStart(8, '0')}`
}

/** Cache paths are scoped to the content root inside the app's files directory. */
export function offlineDownloadIndexDirectory(filesDir: string, appFilesDir: string): string {
  return joinOfflineDownloadPath(appFilesDir, '.koma-download-index/' +
    createOfflineDownloadStableHash(trimTrailingSlash(filesDir)))
}

function downloadStagingComicDirectory(appFilesDir: string, comicId: ComicId): string {
  return joinOfflineDownloadPath(appFilesDir, '.koma-download-parts/' +
    createOfflineDownloadStableHash(comicId))
}

export function downloadStagingDirectory(appFilesDir: string, comicId: ComicId, chapterId: string): string {
  return joinOfflineDownloadPath(downloadStagingComicDirectory(appFilesDir, comicId),
    createOfflineDownloadStableHash(chapterId))
}

function isStagedPage(path: string, staging: string): boolean {
  return path.startsWith(staging + '/') && path === staging + '/' + pathBaseName(path) &&
    /^\d+\.[a-z0-9]+$/.test(pathBaseName(path))
}

export function isFlatDownloadPackagePath(chapterDir: string, path: string): boolean {
  const work = chapterDir.substring(0, chapterDir.lastIndexOf('/'))
  return path === work + '/' + pathBaseName(path) && /\.cbz$/i.test(path)
}

function isChapterPagePath(filesDir: string, chapterDir: string, staging: string, page: OfflineDownloadedPage): boolean {
  if (page.archiveEntry === undefined && isStagedPage(page.localPath, staging)) return true
  assertSafeOfflineDownloadRoot(filesDir, page.localPath)
  if (page.archiveEntry === undefined) return page.localPath.startsWith(chapterDir + '/')
  return (isFlatDownloadPackagePath(chapterDir, page.localPath) ||
    page.localPath === chapterDir + '/' + pathBaseName(page.localPath)) &&
    /\.cbz$/i.test(page.localPath) && /^\d+\.[a-z0-9]+$/.test(page.archiveEntry)
}

/** Keep one chapter's pages in the worker at a time. The caller receives
 * only the directory mapping, identity and file availability.
 * @throws 扫描或索引读取失败时向恢复任务传播，不作为空结果。 */
export function scanDownloadManifestObservations(filesDir: string, runtimeKey: string,
  completed: OfflineDownloadManifestScanTarget[]): OfflineDownloadManifestScan {
  const root = joinOfflineDownloadPath(filesDir, OFFLINE_DOWNLOAD_ROOT_DIR_NAME)
  const index = scanDownloadDirectoryIndex(root)
  const store = new OfflineDownloadStore(filesDir, runtimeKey, index)
  const scan: OfflineDownloadManifestScan = { index, observations: [], scannedCount: 0, skippedCount: 0 }
  for (const comicId of Object.keys(index.comics)) {
    for (const chapterId of Object.keys(index.comics[comicId].chapters)) {
      scan.scannedCount += 1
      const observation = observeDownloadManifest(store.validateDownloadedChapter(comicId, chapterId))
      if (observation.manifest === undefined) {
        scan.skippedCount += 1
        continue
      }
      scan.observations.push(observation)
    }
  }
  if (completed.length === 0) return scan
  const observed = new Set<string>(scan.observations.map((entry: OfflineDownloadManifestObservation): string =>
    JSON.stringify([entry.comicId, entry.chapterId])))
  const cached = loadDownloadDirectoryIndex(offlineDownloadIndexDirectory(filesDir, runtimeKey))
  const known = new OfflineDownloadStore(filesDir, runtimeKey, cached ?? emptyDownloadDirectoryIndex())
  for (const existing of completed) {
    if (observed.has(JSON.stringify([existing.comicId, existing.chapterId]))) continue
    scan.observations.push(observeDownloadManifest(
      known.validateDownloadedChapter(existing.comicId, existing.chapterId, { validateContentHash: false })))
  }
  return scan
}

function observeDownloadManifest(validation: OfflineDownloadManifestValidation): OfflineDownloadManifestObservation {
  const manifest = validation.manifest
  return {
    comicId: validation.comicId, chapterId: validation.chapterId, status: validation.status,
    pageCount: validation.pageCount, availablePageCount: validation.availablePageCount,
    missingPageCount: validation.missingPageCount, reasonCode: validation.reasonCode,
    manifest: manifest === undefined ? undefined : {
      comicId: manifest.comicId, chapterId: manifest.chapterId, comicTitle: manifest.comicTitle,
      chapterTitle: manifest.chapterTitle, sourceName: manifest.sourceName, status: manifest.status,
      pageCount: manifest.pageCount, downloadedPageCount: manifest.downloadedPageCount,
      updatedAt: manifest.updatedAt, failureReasonCode: manifest.failureReasonCode,
    },
  }
}

export function downloadedPageReference(page: OfflineDownloadedPage): string {
  return page.archiveEntry === undefined ? page.localPath : comicZipPageUri(page.localPath, page.archiveEntry, page.contentHash)
}

export function createOfflineDownloadStableByteHash(bytes: Uint8Array): string {
  let hashA = 2166136261
  let hashB = 2166136261 ^ 0x9e3779b9
  for (let index = 0; index < bytes.length; index += 1) {
    const value = bytes[index]
    hashA = Math.imul((hashA ^ value) >>> 0, 16777619) >>> 0
    hashB = Math.imul((hashB ^ (value + index)) >>> 0, 16777619) >>> 0
  }
  return `${hashA.toString(16).padStart(8, '0')}${hashB.toString(16).padStart(8, '0')}`
}

function joinOfflineDownloadPath(parent: string, child: string): string {
  const left = trimTrailingSlash(parent)
  const right = normalizeDownloadPath(child).replace(/^\/+/, '').replace(/\/+$/, '')
  return right.length === 0 ? left : `${left}/${right}`
}

function pathBaseName(path: string): string {
  return normalizeDownloadPath(path).split('/').pop() ?? ''
}

function closeFileQuietly(file: fs.File | undefined): void {
  if (file === undefined) {
    return
  }
  try {
    fs.closeSync(file)
  } catch (_err) {
  }
}

/** @throws 下载文件读取失败时向调用者传播。 */
function readBytesSync(path: string): Uint8Array {
  let file: fs.File | undefined = undefined
  try {
    file = fs.openSync(path, fs.OpenMode.READ_ONLY)
    const stat = fs.statSync(file.fd)
    const buffer = new ArrayBuffer(stat.size)
    let read = fs.readSync(file.fd, buffer)
    // Hash the complete file, including when a regular-file read is short.
    if (read < 0 || read > stat.size || (read === 0 && stat.size > 0)) {
      throw new Error('offline_download_file_read_incomplete')
    }
    while (read < stat.size) {
      const chunk = new ArrayBuffer(Math.min(128 * 1024, stat.size - read))
      const count = fs.readSync(file.fd, chunk)
      if (count <= 0 || count > chunk.byteLength) throw new Error('offline_download_file_read_incomplete')
      new Uint8Array(buffer, read, count).set(new Uint8Array(chunk, 0, count))
      read += count
    }
    return new Uint8Array(buffer)
  } finally {
    closeFileQuietly(file)
  }
}

/** @throws 文件读取或摘要计算失败时向下载验证或打包流程传播。 */
export function createOfflineDownloadFileContentHash(path: string): string {
  return createOfflineDownloadStableByteHash(readBytesSync(path))
}

/** @throws 下载目录检查或创建失败时向调用者传播。 */
function ensureDirSync(path: string): void {
  if (!fs.accessSync(path)) {
    fs.mkdirSync(path, true)
  }
}

async function pathExists(path: string): Promise<boolean> {
  try {
    return await fs.access(path)
  } catch (_err) {
    return false
  }
}

function safeParseManifest(payload: string): OfflineChapterDownloadManifest {
  const parsed = JSON.parse(payload) as OfflineChapterDownloadManifest
  if (parsed.schemaVersion !== OFFLINE_DOWNLOAD_SCHEMA_VERSION ||
    (parsed.sourceKind !== undefined && parsed.sourceKind !== ComicSourceKind.LOCAL_ARCHIVE &&
      parsed.sourceKind !== ComicSourceKind.LOCAL_FOLDER &&
      parsed.sourceKind !== ComicSourceKind.PRIVATE_LIBRARY &&
      parsed.sourceKind !== ComicSourceKind.KOMGA_REMOTE &&
      parsed.sourceKind !== ComicSourceKind.KAVITA_REMOTE &&
      parsed.sourceKind !== ComicSourceKind.SUWAYOMI_REMOTE &&
      parsed.sourceKind !== ComicSourceKind.OPDS_REMOTE &&
      parsed.sourceKind !== ComicSourceKind.WEBDAV_REMOTE) ||
    (parsed.sourceId !== undefined && typeof parsed.sourceId !== 'string') ||
    (parsed.sourceName !== undefined && typeof parsed.sourceName !== 'string') ||
    (parsed.sourceMangaUrl !== undefined && typeof parsed.sourceMangaUrl !== 'string') ||
    typeof parsed.comicId !== 'string' ||
    (parsed.comicTitle !== undefined && typeof parsed.comicTitle !== 'string') ||
    typeof parsed.seriesId !== 'string' ||
    typeof parsed.chapterId !== 'string' ||
    (parsed.chapterTitle !== undefined && typeof parsed.chapterTitle !== 'string') ||
    typeof parsed.pageCount !== 'number' ||
    typeof parsed.downloadedPageCount !== 'number' ||
    typeof parsed.status !== 'string' ||
    typeof parsed.updatedAt !== 'number' ||
    !Array.isArray(parsed.pages) ||
    typeof parsed.integrityHash !== 'string') {
    throw new Error('Unsupported offline download manifest')
  }
  for (let index = 0; index < parsed.pages.length; index += 1) {
    const page = parsed.pages[index]
    if (typeof page.pageId !== 'string' ||
      typeof page.pageIndex !== 'number' ||
      (page.width !== undefined && typeof page.width !== 'number') ||
      (page.height !== undefined && typeof page.height !== 'number') ||
      typeof page.localPath !== 'string' ||
      (page.archiveEntry !== undefined && typeof page.archiveEntry !== 'string') ||
      typeof page.size !== 'number' ||
      (page.contentHash !== undefined && typeof page.contentHash !== 'string') ||
      (page.imageProcessing !== undefined && (typeof page.imageProcessing.kind !== 'string' || typeof page.imageProcessing.mode !== 'string')) ||
      (page.sourceOriginalUri !== undefined && typeof page.sourceOriginalUri !== 'string') ||
      (page.requiredImageDecodeResolved !== undefined && page.requiredImageDecodeResolved !== true) ||
      typeof page.updatedAt !== 'number') {
      throw new Error('Unsupported offline download page manifest')
    }
    if (page.sourceTextOverlay !== undefined) sourceTextOverlay(page.sourceTextOverlay)
  }
  return parsed
}

function normalizeExtension(extension: string): string {
  const normalized = extension.toLocaleLowerCase().replace(/[^a-z0-9]/g, '')
  return normalized.length === 0 ? 'img' : normalized
}

function manifestIntegrityPayload(manifest: OfflineChapterDownloadManifest): string {
  // The integrity hash excludes absolute sandbox prefixes; path safety is validated against the chapter dir.
  const pages = manifest.pages.slice().sort((left: OfflineDownloadedPage, right: OfflineDownloadedPage): number => {
    return left.pageIndex - right.pageIndex
  }).map((page: OfflineDownloadedPage): string => {
    const fields: (string | number)[] = [
      page.pageIndex,
      page.pageId,
      page.fileName ?? pathBaseName(page.localPath),
      Math.max(0, Math.floor(page.size)),
      page.contentHash ?? '',
    ]
    // Old manifests retain their exact hash. New canonical pages protect the
    // marker so removing it cannot cause an offline second decode.
    if (page.requiredImageDecodeResolved === true) fields.push('required-decode-resolved-v1')
    if (page.archiveEntry !== undefined) fields.push('cbz', pathBaseName(page.localPath), page.archiveEntry)
    return fields.join(':')
  })
  return [
    OFFLINE_DOWNLOAD_SCHEMA_VERSION,
    manifest.sourceKind ?? '',
    manifest.sourceId ?? '',
    manifest.comicId,
    manifest.seriesId,
    manifest.chapterId,
    Math.max(0, Math.floor(manifest.pageCount)),
    pages.join('|'),
  ].join('\n')
}

function createManifestIntegrityHash(manifest: OfflineChapterDownloadManifest): string {
  return createOfflineDownloadStableHash(manifestIntegrityPayload(manifest))
}

/** Used before on-disk migrations so a damaged record is never silently rewritten. */
export function hasValidOfflineManifestIntegrity(manifest: OfflineChapterDownloadManifest): boolean {
  return manifest.integrityHash.trim().length > 0 &&
    manifest.downloadedPageCount === manifest.pages.length &&
    createManifestIntegrityHash(manifest) === manifest.integrityHash
}

function matchesDownloadedPage(page: OfflineDownloadedPage, pageId: string, pageIndex: number): boolean {
  if (pageId.trim().length > 0) {
    return page.pageId === pageId
  }
  return page.pageIndex === pageIndex
}

function findLegacyManifestPath(chapterDir: string): string | undefined {
  const candidates: string[] = [downloadManifestPath(chapterDir), previousDownloadManifestPath(chapterDir),
    legacyDownloadManifestPath(chapterDir)]
  return candidates.find((path: string): boolean => fs.accessSync(path))
}

/** @throws 清单路径检查失败时向调用方传播，不把读取失败当作清单不存在。 */
function findDownloadManifestPath(chapterDir: string): string | undefined {
  const flat = flatDownloadManifestPath(chapterDir)
  return fs.accessSync(flat) ? flat : findLegacyManifestPath(chapterDir)
}

/** @throws 清单路径校验或写入失败时向下载流程传播。 */
export function persistDownloadManifest(filesDir: string, chapterDir: string,
  manifest: OfflineChapterDownloadManifest, appFilesDir: string = filesDir): OfflineChapterDownloadManifest {
  assertSafeOfflineDownloadRoot(filesDir, chapterDir)
  const staging = downloadStagingDirectory(appFilesDir, manifest.comicId, manifest.chapterId)
  const pages = manifest.pages.slice().sort((left: OfflineDownloadedPage, right: OfflineDownloadedPage): number => {
    return left.pageIndex - right.pageIndex
  }).map((page: OfflineDownloadedPage): OfflineDownloadedPage => {
    if (!isChapterPagePath(filesDir, chapterDir, staging, page)) {
      throw new Error('offline download page path is outside chapter dir')
    }
    const normalized = copyOfflineDownloadedPage(page)
    normalized.pageIndex = Math.max(0, Math.floor(page.pageIndex))
    normalized.fileName = page.fileName ?? page.archiveEntry ?? pathBaseName(page.localPath)
    normalized.width = normalizeOptionalPageDimension(page.width)
    normalized.height = normalizeOptionalPageDimension(page.height)
    normalized.size = Math.max(0, Math.floor(page.size))
    normalized.contentHash = page.contentHash?.trim()
    normalized.sourceTextOverlay = page.sourceTextOverlay === undefined ? undefined : sourceTextOverlay(page.sourceTextOverlay)
    return normalized
  })
  const normalized: OfflineChapterDownloadManifest = {
    schemaVersion: OFFLINE_DOWNLOAD_SCHEMA_VERSION,
    sourceKind: manifest.sourceKind,
    sourceId: manifest.sourceId,
    sourceName: manifest.sourceName,
    sourceMangaUrl: manifest.sourceMangaUrl,
    comicId: manifest.comicId,
    comicTitle: normalizeOptionalManifestLabel(manifest.comicTitle),
    seriesId: manifest.seriesId,
    chapterId: manifest.chapterId,
    chapterTitle: normalizeOptionalManifestLabel(manifest.chapterTitle),
    pageCount: Math.max(0, Math.floor(manifest.pageCount)),
    downloadedPageCount: pages.length,
    status: manifest.status,
    updatedAt: Date.now(),
    pages,
    integrityHash: '',
    failureReasonCode: manifest.failureReasonCode,
  }
  normalized.integrityHash = createManifestIntegrityHash(normalized)
  const flat = pages.length > 0 && manifest.status === OfflineDownloadStatus.DOWNLOADED && pages.every(
    (page: OfflineDownloadedPage): boolean => page.archiveEntry !== undefined && isFlatDownloadPackagePath(chapterDir, page.localPath))
  const destination = flat ? flatDownloadManifestPath(chapterDir) : downloadManifestPath(chapterDir)
  try {
    ensureDirSync(destination.substring(0, destination.lastIndexOf('/')))
  } catch (error) {
    throw downloadWriteError(error as Error, true)
  }
  try {
    writeAppTextFile(destination, JSON.stringify(normalized))
  } catch (error) {
    throw downloadWriteError(error as Error, false)
  }
  if (!flat) {
    const legacyPath = legacyDownloadManifestPath(chapterDir)
    try { if (fs.accessSync(legacyPath)) fs.unlinkSync(legacyPath) } catch (_error) {}
  }
  return normalized
}

export class OfflineDownloadStore {
  private readonly filesDir: string
  private readonly rootDir: string
  private readonly runtimeKeyValue: string
  private readonly indexDir: string
  private directoryIndex: DownloadDirectoryIndexFile

  constructor(filesDir: string, runtimeKey?: string, observedIndex?: DownloadDirectoryIndexFile) {
    this.filesDir = trimTrailingSlash(filesDir)
    this.rootDir = joinOfflineDownloadPath(this.filesDir, OFFLINE_DOWNLOAD_ROOT_DIR_NAME)
    this.runtimeKeyValue = trimTrailingSlash(runtimeKey ?? filesDir)
    this.indexDir = offlineDownloadIndexDirectory(this.filesDir, this.runtimeKeyValue)
    if (observedIndex === undefined) this.ensureRoot()
    this.directoryIndex = observedIndex ?? loadOrScanDownloadDirectoryIndex(this.rootDir, this.indexDir)
  }

  /** Read a directory snapshot for a worker. Only live download
   * operations persist paths or consume the public legacy index.
   * @throws 目录索引读取或扫描失败时中止整批检查。 */
  static openForInspection(filesDir: string, runtimeKey: string): OfflineDownloadStore {
    const root = joinOfflineDownloadPath(filesDir, OFFLINE_DOWNLOAD_ROOT_DIR_NAME)
    const indexDir = offlineDownloadIndexDirectory(filesDir, runtimeKey)
    const observedIndex = loadOrScanDownloadDirectoryIndex(root, indexDir, false, false)
    return new OfflineDownloadStore(filesDir, runtimeKey, observedIndex)
  }

  filesRootDir(): string {
    return this.filesDir
  }

  runtimeKey(): string {
    return this.runtimeKeyValue
  }

  /** @throws 下载目录索引扫描失败时向调用方传播。 */
  refreshDirectoryIndex(): void {
    // Manually copied chapters may change only an existing work directory.
    this.directoryIndex = loadOrScanDownloadDirectoryIndex(this.rootDir, this.indexDir, true)
  }

  legacyCbzMigrationPlan(convertLoose: boolean): DownloadCbzMigrationWork[] {
    const jobs: DownloadCbzMigrationWork[] = []
    for (const comicId of Object.keys(this.directoryIndex.comics)) {
      const comic = this.directoryIndex.comics[comicId]
      const chapterIds = Object.keys(comic.chapters).filter((chapterId: string): boolean => {
        const legacy = this.loadLegacyManifest(comicId, chapterId)
        if (legacy !== undefined && fs.accessSync(flatDownloadManifestPath(this.chapterDir(comicId, chapterId)))) return true
        if (legacy === undefined || legacy.status !== OfflineDownloadStatus.DOWNLOADED || legacy.pageCount === 0 ||
          legacy.pages.length !== legacy.pageCount) return false
        return legacy.pages.every((page: OfflineDownloadedPage): boolean => page.archiveEntry !== undefined) ||
          (convertLoose && isCompletedLooseDownload(legacy))
      })
      if (chapterIds.length > 0) jobs.push({ comicId, title: comic.title, chapterIds })
    }
    return jobs
  }

  chapterDir(comicId: ComicId, chapterId: string): string {
    const indexed = this.directoryIndex.comics[comicId]?.chapters[chapterId]?.directory
    const path = joinOfflineDownloadPath(
      this.comicDir(comicId),
      indexed ?? createOfflineDownloadStableHash(chapterId)
    )
    assertSafeOfflineDownloadRoot(this.filesDir, path)
    return path
  }

  comicDir(comicId: ComicId): string {
    const indexed = this.directoryIndex.comics[comicId]
    const path = joinOfflineDownloadPath(this.rootDir,
      indexed?.directory ?? createOfflineDownloadStableHash(comicId))
    assertSafeOfflineDownloadRoot(this.filesDir, path)
    return path
  }

  /** @throws 下载路径或清单检查失败时向封面流程传播。 */
  findFirstDownloadedImage(comicId: ComicId): string {
    const comic = this.directoryIndex.comics[comicId]
    if (comic === undefined) return ''
    for (const chapterId of Object.keys(comic.chapters)) {
      const chapterDir = this.chapterDir(comicId, chapterId)
      const manifest = this.loadManifest(comicId, chapterId)
      if (manifest?.comicId !== comicId || manifest.chapterId !== chapterId) continue
      const page = manifest.pages.find((candidate: OfflineDownloadedPage): boolean =>
        (candidate.localPath.startsWith(chapterDir + '/') ||
          (candidate.archiveEntry !== undefined && isFlatDownloadPackagePath(chapterDir, candidate.localPath))) &&
        !hasTraversalSegment(candidate.localPath) && fs.accessSync(candidate.localPath))
      if (page !== undefined) return downloadedPageReference(page)
    }
    return ''
  }

  /** @throws 清单路径检查失败时向调用方传播。 */
  manifestPath(comicId: ComicId, chapterId: string): string {
    const dir = this.chapterDir(comicId, chapterId)
    return findDownloadManifestPath(dir) ?? downloadManifestPath(dir)
  }

  /** Statuses for every chapter this work already has on disk, resolved from the
   * directory index so batch planning does not probe one manifest path per
   * chapter of a long catalogue. Read-only: no page or integrity checks.
   * @throws 清单路径检查失败时向批量下载流程传播。 */
  indexedChapterStatuses(comicId: ComicId, needsStatus: (chapterId: string) => boolean): Map<string, OfflineDownloadStatus> {
    const statuses = new Map<string, OfflineDownloadStatus>()
    const comic = this.directoryIndex.comics[comicId]
    if (comic === undefined) return statuses
    Object.keys(comic.chapters).forEach((chapterId: string): void => {
      if (!needsStatus(chapterId)) return
      const manifest = this.loadManifest(comicId, chapterId)
      if (manifest === undefined || manifest.comicId !== comicId || manifest.chapterId !== chapterId) return
      const status = parseOfflineDownloadStatus(manifest.status)
      if (status !== undefined) statuses.set(chapterId, status)
    })
    return statuses
  }

  pageFilePath(comicId: ComicId, chapterId: string, pageId: string, pageIndex: number, extension: string): string {
    const fileName = downloadPageFileName(pageIndex, normalizeExtension(extension))
    const path = joinOfflineDownloadPath(this.chapterDir(comicId, chapterId), fileName)
    assertSafeOfflineDownloadRoot(this.filesDir, path)
    return path
  }

  stagingDirectory(comicId: ComicId, chapterId: string): string {
    return downloadStagingDirectory(this.runtimeKeyValue, comicId, chapterId)
  }

  /** @throws 暂存目录创建失败时向章节下载流程传播。 */
  stagingPagePath(comicId: ComicId, chapterId: string, pageIndex: number, extension: string): string {
    const directory = this.stagingDirectory(comicId, chapterId)
    ensureDirSync(directory)
    return joinOfflineDownloadPath(directory, downloadPageFileName(pageIndex, normalizeExtension(extension)))
  }

  /** @throws 清单路径检查失败时向调用方传播；清单读取或解析失败返回空值。 */
  loadManifest(comicId: ComicId, chapterId: string): OfflineChapterDownloadManifest | undefined {
    const directory = this.chapterDir(comicId, chapterId)
    const flat = flatDownloadManifestPath(directory)
    return (fs.accessSync(flat) ? this.readManifest(flat) : undefined) ??
      this.readManifest(findLegacyManifestPath(directory))
  }

  loadLegacyManifest(comicId: ComicId, chapterId: string): OfflineChapterDownloadManifest | undefined {
    return this.readManifest(findLegacyManifestPath(this.chapterDir(comicId, chapterId)))
  }

  private readManifest(path?: string): OfflineChapterDownloadManifest | undefined {
    if (path === undefined) return undefined
    try {
      return safeParseManifest(fs.readTextSync(path, { encoding: 'utf-8' }))
    } catch (_err) {
      return undefined
    }
  }

  /** @throws 下载路径或文件检查失败时向调用方传播。 */
  validateDownloadedChapter(
    comicId: ComicId,
    chapterId: string,
    options?: OfflineDownloadValidationOptions
  ): OfflineDownloadManifestValidation {
    return OfflineDownloadStore.validateChapterDirectory(this.filesDir, this.chapterDir(comicId, chapterId),
      comicId, chapterId, options, this.runtimeKeyValue)
  }

  /** A validation worker uses the already resolved chapter, without opening
   * the entire content root and reading its directory index again.
   * @throws 下载路径或文件检查失败时向调用方传播。 */
  static validateChapterDirectory(filesDir: string, chapterDir: string, comicId: ComicId, chapterId: string,
    options?: OfflineDownloadValidationOptions, appFilesDir: string = filesDir): OfflineDownloadManifestValidation {
    assertSafeOfflineDownloadRoot(filesDir, chapterDir)
    const flat = flatDownloadManifestPath(chapterDir)
    const legacy = findLegacyManifestPath(chapterDir)
    if (!fs.accessSync(flat)) {
      return OfflineDownloadStore.validateChapterManifest(filesDir, chapterDir, comicId, chapterId, legacy, options, appFilesDir)
    }
    const committed = OfflineDownloadStore.validateChapterManifest(filesDir, chapterDir, comicId, chapterId, flat, options, appFilesDir)
    if (committed.status === OfflineDownloadedChapterStatus.DOWNLOADED || legacy === undefined) return committed
    const fallback = OfflineDownloadStore.validateChapterManifest(filesDir, chapterDir, comicId, chapterId, legacy, options, appFilesDir)
    return fallback.status === OfflineDownloadedChapterStatus.DOWNLOADED ? fallback : committed
  }

  /** @throws 下载文件检查失败时向验证流程传播。 */
  private static validateChapterManifest(filesDir: string, chapterDir: string, comicId: ComicId, chapterId: string,
    path: string | undefined, options: OfflineDownloadValidationOptions | undefined,
    appFilesDir: string): OfflineDownloadManifestValidation {
    if (path === undefined) {
      return {
        comicId,
        chapterId,
        status: OfflineDownloadedChapterStatus.MISSING,
        pageCount: 0,
        availablePageCount: 0,
        missingPageCount: 0,
        reasonCode: 'manifest_missing',
      }
    }
    let manifest: OfflineChapterDownloadManifest
    try {
      manifest = safeParseManifest(fs.readTextSync(path, { encoding: 'utf-8' }))
    } catch (_err) {
      return {
        comicId,
        chapterId,
        status: OfflineDownloadedChapterStatus.CORRUPT,
        pageCount: 0,
        availablePageCount: 0,
        missingPageCount: 0,
        reasonCode: 'manifest_malformed',
      }
    }
    if (manifest.comicId !== comicId || manifest.chapterId !== chapterId || manifest.seriesId !== comicId) {
      return {
        comicId,
        chapterId,
        status: OfflineDownloadedChapterStatus.CORRUPT,
        manifest,
        pageCount: Math.max(0, Math.floor(manifest.pageCount)),
        availablePageCount: 0,
        missingPageCount: Math.max(0, Math.floor(manifest.pageCount)),
        reasonCode: 'identity_mismatch',
      }
    }
    const pageCount = Math.max(0, Math.floor(manifest.pageCount))
    const manifestStatus = parseOfflineDownloadStatus(manifest.status)
    if (manifestStatus === undefined) {
      return {
        comicId,
        chapterId,
        status: OfflineDownloadedChapterStatus.CORRUPT,
        manifest,
        pageCount,
        availablePageCount: 0,
        missingPageCount: pageCount,
        reasonCode: 'status_invalid',
      }
    }
    if (!isReaderReadyOfflineDownloadStatus(manifestStatus) &&
      !(options?.includeInterrupted === true && manifestStatus === OfflineDownloadStatus.DOWNLOADING)) {
      return {
        comicId,
        chapterId,
        status: OfflineDownloadedChapterStatus.MISSING,
        manifest,
        pageCount,
        availablePageCount: 0,
        missingPageCount: pageCount,
        reasonCode: 'status_not_reader_ready',
      }
    }
    if (Math.max(0, Math.floor(manifest.downloadedPageCount)) !== manifest.pages.length) {
      return {
        comicId,
        chapterId,
        status: OfflineDownloadedChapterStatus.CORRUPT,
        manifest,
        pageCount,
        availablePageCount: 0,
        missingPageCount: pageCount,
        reasonCode: 'downloaded_count_mismatch',
      }
    }
    if (manifest.integrityHash.trim().length === 0) {
      return {
        comicId,
        chapterId,
        status: OfflineDownloadedChapterStatus.CORRUPT,
        manifest,
        pageCount,
        availablePageCount: 0,
        missingPageCount: pageCount,
        reasonCode: 'integrity_missing',
      }
    }
    if (createManifestIntegrityHash(manifest) !== manifest.integrityHash) {
      return {
        comicId,
        chapterId,
        status: OfflineDownloadedChapterStatus.CORRUPT,
        manifest,
        pageCount,
        availablePageCount: 0,
        missingPageCount: pageCount,
        reasonCode: 'integrity_mismatch',
      }
    }
    if (pageCount <= 0 || manifest.pages.length === 0) {
      return {
        comicId,
        chapterId,
        status: OfflineDownloadedChapterStatus.MISSING,
        manifest,
        pageCount,
        availablePageCount: 0,
        missingPageCount: pageCount,
        reasonCode: pageCount <= 0 ? 'page_count_empty' : 'pages_missing',
      }
    }
    let availablePageCount = 0
    let hasStagedPages = false
    const staging = downloadStagingDirectory(appFilesDir, comicId, chapterId)
    const seenIndexes = new Set<number>()
    const archives = new Map<string, Map<string, ComicZipEntry>>()
    const invalidPage = (reasonCode: string): OfflineDownloadManifestValidation => ({
      comicId, chapterId, status: OfflineDownloadedChapterStatus.CORRUPT, manifest, pageCount, availablePageCount,
      missingPageCount: Math.max(0, pageCount - availablePageCount), reasonCode,
    })
    for (const page of manifest.pages) {
      try {
        if (!isChapterPagePath(filesDir, chapterDir, staging, page)) return invalidPage('outside_chapter_dir')
      } catch (_err) {
        return invalidPage('unsafe_page_path')
      }
      if (isStagedPage(page.localPath, staging)) hasStagedPages = true
      if (page.pageIndex < 0 || page.pageIndex >= manifest.pageCount || seenIndexes.has(page.pageIndex)) {
        return {
          comicId,
          chapterId,
          status: OfflineDownloadedChapterStatus.CORRUPT,
          manifest,
          pageCount: manifest.pageCount,
          availablePageCount,
          missingPageCount: Math.max(0, manifest.pageCount - availablePageCount),
          reasonCode: 'page_index_invalid',
        }
      }
      seenIndexes.add(page.pageIndex)
      if (options?.skipPageFiles === true) {
        availablePageCount += 1
        continue
      }
      if (page.archiveEntry !== undefined) {
        if (!fs.accessSync(page.localPath)) continue
        try {
          let entries = archives.get(page.localPath)
          if (entries === undefined) {
            entries = new Map<string, ComicZipEntry>()
            for (const entry of nativeComicArchive.listZipSync(page.localPath, options?.validateContentHash !== false)) {
              entries.set(entry.path, entry)
            }
            archives.set(page.localPath, entries)
          }
          const entry = entries.get(page.archiveEntry)
          if (entry === undefined) return invalidPage('page_file_missing')
          if (entry.size !== page.size) return invalidPage('page_size_mismatch')
          if (options?.validateContentHash !== false && (page.contentHash ?? '').length > 0 &&
            page.contentHash !== entry.hash) return invalidPage('page_hash_mismatch')
          availablePageCount += 1
        } catch (_error) {
          return invalidPage('archive_unreadable')
        }
        continue
      }
      if (fs.accessSync(page.localPath)) {
        const stat = fs.statSync(page.localPath)
        if (stat.size !== Math.max(0, Math.floor(page.size))) {
          return {
            comicId,
            chapterId,
            status: OfflineDownloadedChapterStatus.CORRUPT,
            manifest,
            pageCount: manifest.pageCount,
            availablePageCount,
            missingPageCount: Math.max(0, manifest.pageCount - availablePageCount),
            reasonCode: 'page_size_mismatch',
          }
        }
        if (options?.validateContentHash !== false &&
          (page.contentHash ?? '').trim().length > 0 &&
          createOfflineDownloadFileContentHash(page.localPath) !== page.contentHash) {
          return {
            comicId,
            chapterId,
            status: OfflineDownloadedChapterStatus.CORRUPT,
            manifest,
            pageCount: manifest.pageCount,
            availablePageCount,
            missingPageCount: Math.max(0, manifest.pageCount - availablePageCount),
            reasonCode: 'page_hash_mismatch',
          }
        }
        availablePageCount += 1
      }
    }
    const missingPageCount = Math.max(0, manifest.pageCount - availablePageCount)
    if (manifest.pageCount > 0 && availablePageCount === 0) {
      return {
        comicId,
        chapterId,
        status: OfflineDownloadedChapterStatus.MISSING,
        manifest,
        pageCount: manifest.pageCount,
        availablePageCount,
        missingPageCount,
        reasonCode: 'pages_missing',
      }
    }
    return {
      comicId,
      chapterId,
      status: missingPageCount === 0 && !hasStagedPages ? OfflineDownloadedChapterStatus.DOWNLOADED : OfflineDownloadedChapterStatus.PARTIAL,
      manifest,
      pageCount: manifest.pageCount,
      availablePageCount,
      missingPageCount,
      reasonCode: missingPageCount > 0 ? 'page_file_missing' : (hasStagedPages ? 'download_pending_publish' : undefined),
    }
  }

  /** @throws 下载清单或文件检查失败时向调用方传播。 */
  loadSummary(comicId: ComicId, chapterId: string): OfflineDownloadSummary | undefined {
    // UI summaries validate manifest, paths and file sizes without rehashing every image.
    // Explicit integrity checks retain validateDownloadedChapter's default content validation.
    const validation = this.validateDownloadedChapter(comicId, chapterId, { validateContentHash: false })
    if (validation.status === OfflineDownloadedChapterStatus.MISSING &&
      validation.reasonCode === 'manifest_missing') {
      return undefined
    }
    const manifest = validation.manifest
    if (validation.status === OfflineDownloadedChapterStatus.CORRUPT) {
      return {
        comicId,
        chapterId,
        pageCount: validation.pageCount,
        downloadedPageCount: validation.availablePageCount,
        status: OfflineDownloadStatus.FAILED,
        updatedAt: manifest?.updatedAt ?? 0,
        failureReasonCode: validation.reasonCode,
      }
    }
    if (manifest === undefined) {
      return undefined
    }
    if (validation.status === OfflineDownloadedChapterStatus.DOWNLOADED ||
      validation.status === OfflineDownloadedChapterStatus.PARTIAL) {
      return {
        comicId: manifest.comicId,
        chapterId: manifest.chapterId,
        pageCount: validation.pageCount,
        downloadedPageCount: validation.availablePageCount,
        status: validation.status === OfflineDownloadedChapterStatus.DOWNLOADED ?
          OfflineDownloadStatus.DOWNLOADED : OfflineDownloadStatus.PARTIAL,
        updatedAt: manifest.updatedAt,
        failureReasonCode: validation.reasonCode,
      }
    }
    return {
      comicId: manifest.comicId,
      chapterId: manifest.chapterId,
      pageCount: manifest.pageCount,
      downloadedPageCount: manifest.downloadedPageCount,
      status: manifest.status,
      updatedAt: manifest.updatedAt,
      failureReasonCode: manifest.failureReasonCode ?? validation.reasonCode,
    }
  }

  /** @throws 下载检查或清单更新失败时向队列恢复流程传播。 */
  reconcileDownloadedChapter(comicId: ComicId, chapterId: string,
    options?: OfflineDownloadValidationOptions): OfflineDownloadManifestValidation {
    const validation = this.validateDownloadedChapter(comicId, chapterId, options)
    const manifest = validation.manifest
    if (manifest === undefined || validation.status === OfflineDownloadedChapterStatus.DOWNLOADED ||
      validation.status === OfflineDownloadedChapterStatus.CORRUPT) {
      return validation
    }
    if (validation.reasonCode === 'status_not_reader_ready' && manifest.status === OfflineDownloadStatus.DOWNLOADING) {
      // A cold runtime has no active writer. Keep the recorded pages for a retry.
      manifest.status = manifest.pages.length > 0 ? OfflineDownloadStatus.PARTIAL : OfflineDownloadStatus.FAILED
      manifest.failureReasonCode = 'download_interrupted'
      this.saveManifest(manifest)
      return this.validateDownloadedChapter(comicId, chapterId, options)
    }
    if (validation.status === OfflineDownloadedChapterStatus.PARTIAL) {
      this.saveManifest({
        schemaVersion: manifest.schemaVersion,
        sourceKind: manifest.sourceKind,
        sourceId: manifest.sourceId,
        sourceName: manifest.sourceName,
        comicId: manifest.comicId,
        comicTitle: manifest.comicTitle,
        seriesId: manifest.seriesId,
        chapterId: manifest.chapterId,
        chapterTitle: manifest.chapterTitle,
        pageCount: manifest.pageCount,
        downloadedPageCount: manifest.downloadedPageCount,
        status: OfflineDownloadStatus.PARTIAL,
        updatedAt: manifest.updatedAt,
        pages: manifest.pages.filter((page: OfflineDownloadedPage): boolean => fs.accessSync(page.localPath)),
        integrityHash: manifest.integrityHash,
        failureReasonCode: manifest.failureReasonCode ?? validation.reasonCode ?? 'page_file_missing',
      })
      return this.validateDownloadedChapter(comicId, chapterId, options)
    }
    if (validation.reasonCode === 'pages_missing') {
      this.saveManifest({
        schemaVersion: manifest.schemaVersion,
        sourceKind: manifest.sourceKind,
        sourceId: manifest.sourceId,
        sourceName: manifest.sourceName,
        comicId: manifest.comicId,
        comicTitle: manifest.comicTitle,
        seriesId: manifest.seriesId,
        chapterId: manifest.chapterId,
        chapterTitle: manifest.chapterTitle,
        pageCount: manifest.pageCount,
        downloadedPageCount: manifest.downloadedPageCount,
        status: OfflineDownloadStatus.FAILED,
        updatedAt: manifest.updatedAt,
        pages: [],
        integrityHash: manifest.integrityHash,
        failureReasonCode: 'pages_missing',
      })
      return this.validateDownloadedChapter(comicId, chapterId, options)
    }
    return validation
  }

  /** @throws 下载清单或文件检查失败时向调用方传播。 */
  isChapterFullyDownloaded(comicId: ComicId, chapterId: string): boolean {
    const validation = this.validateDownloadedChapter(comicId, chapterId)
    return validation.status === OfflineDownloadedChapterStatus.DOWNLOADED &&
      validation.pageCount > 0 &&
      validation.availablePageCount === validation.pageCount &&
      validation.missingPageCount === 0
  }

  /** Protect migration references, including manifests absent from the queue.
   * Reads directory/manifest metadata only for the target work; no page reads or full-root scan. */
  storedChapterIds(comicId: ComicId): string[] | undefined {
    try {
      const ids: string[] = []
      const seen = new Set<string>()
      const candidateDirs: string[] = []
      const addCandidate = (dirName: string | undefined): void => {
        if (dirName === undefined || dirName.length === 0 || candidateDirs.includes(dirName)) return
        candidateDirs.push(dirName)
      }
      addCandidate(this.directoryIndex.comics[comicId]?.directory)
      if (candidateDirs.length === 0) {
        addCandidate(loadDownloadDirectoryIndex(this.indexDir)?.comics[comicId]?.directory)
      }
      addCandidate(createOfflineDownloadStableHash(comicId))
      for (const owner of candidateDirs) {
        const ownerPath = joinOfflineDownloadPath(this.rootDir, owner)
        assertSafeOfflineDownloadRoot(this.filesDir, ownerPath)
        if (!fs.accessSync(ownerPath) || !fs.statSync(ownerPath).isDirectory()) continue
        const chapters = indexedDownloadChapterNames(ownerPath)
        for (const chapter of chapters) {
          const chapterPath = joinOfflineDownloadPath(ownerPath, chapter)
          assertSafeOfflineDownloadRoot(this.filesDir, chapterPath)
          const path = findDownloadManifestPath(chapterPath)
          if (path === undefined) continue
          const manifest = safeParseManifest(fs.readTextSync(path, { encoding: 'utf-8' }))
          if (manifest.comicId === comicId && !seen.has(manifest.chapterId)) {
            seen.add(manifest.chapterId)
            ids.push(manifest.chapterId)
          }
        }
      }
      return ids
    } catch (_error) {
      return undefined
    }
  }

  /** @throws 下载目录检查、创建或索引保存失败时向清单写入流程传播。 */
  private writableChapterDirectory(manifest: OfflineChapterDownloadManifest): string {
    const identity: DownloadDirectoryIdentity = {
      comicId: manifest.comicId, chapterId: manifest.chapterId,
      comicTitle: manifest.comicTitle ?? '', chapterTitle: manifest.chapterTitle ?? '',
      sourceId: manifest.sourceId || undefined, sourceName: manifest.sourceName || undefined,
    }
    // The per-chapter manifest owns progress. Only a path or index metadata
    // change needs to merge the latest directory index across store instances.
    const existing = existingDownloadDirectory(this.rootDir, this.directoryIndex, identity)
    if (existing !== undefined) return existing
    const index = loadOrScanDownloadDirectoryIndex(this.rootDir, this.indexDir)
    const ensured = ensureDownloadDirectory(this.rootDir, index, identity, this.indexDir)
    if (ensured.indexChanged) saveDownloadDirectoryIndex(this.indexDir, index, this.rootDir)
    this.directoryIndex = index
    return ensured.chapterDir
  }

  /** @throws 下载目录或清单保存失败时向调用方传播。 */
  saveManifest(manifest: OfflineChapterDownloadManifest): OfflineChapterDownloadManifest {
    return persistDownloadManifest(this.filesDir, this.writableChapterDirectory(manifest), manifest, this.runtimeKeyValue)
  }

  /** @throws 下载目录或清单保存失败时向调用方传播。 */
  persistManifestWith(manifest: OfflineChapterDownloadManifest,
    writer: (filesDir: string, chapterDir: string, manifest: OfflineChapterDownloadManifest, appFilesDir: string) =>
      Promise<OfflineChapterDownloadManifest>): Promise<OfflineChapterDownloadManifest> {
    return writer(this.filesDir, this.writableChapterDirectory(manifest), manifest, this.runtimeKeyValue)
  }

  /** @throws 下载目录或清单保存失败时向调用方传播。 */
  createManifest(
    comicId: ComicId,
    chapterId: string,
    pageCount: number,
    status: OfflineDownloadStatus,
    identity?: OfflineChapterManifestIdentity,
    labels?: OfflineChapterManifestLabels,
    pages: OfflineDownloadedPage[] = []
  ): OfflineChapterDownloadManifest {
    return this.saveManifest({
      schemaVersion: OFFLINE_DOWNLOAD_SCHEMA_VERSION,
      sourceKind: identity?.sourceKind,
      sourceId: identity?.sourceId,
      sourceName: labels?.sourceName,
      sourceMangaUrl: identity?.sourceMangaUrl,
      comicId,
      comicTitle: labels?.comicTitle,
      seriesId: identity?.seriesId ?? comicId,
      chapterId,
      chapterTitle: labels?.chapterTitle,
      pageCount,
      downloadedPageCount: pages.length,
      status,
      updatedAt: Date.now(),
      pages,
      integrityHash: '',
    })
  }

  /** @throws 页面记录或清单保存失败时向调用方传播。 */
  recordPage(manifest: OfflineChapterDownloadManifest, page: OfflineDownloadedPage,
    persist: boolean = true): OfflineChapterDownloadManifest {
    const pages = manifest.pages.filter((item: OfflineDownloadedPage): boolean => {
      return item.pageId !== page.pageId && item.pageIndex !== page.pageIndex
    })
    pages.push(page)
    const next: OfflineChapterDownloadManifest = {
      schemaVersion: OFFLINE_DOWNLOAD_SCHEMA_VERSION,
      comicId: manifest.comicId,
      chapterId: manifest.chapterId,
      pageCount: manifest.pageCount,
      downloadedPageCount: pages.length,
      status: manifest.status,
      updatedAt: Date.now(),
      pages,
      sourceKind: manifest.sourceKind,
      sourceId: manifest.sourceId,
      sourceName: manifest.sourceName,
      sourceMangaUrl: manifest.sourceMangaUrl,
      comicTitle: manifest.comicTitle,
      seriesId: manifest.seriesId,
      chapterTitle: manifest.chapterTitle,
      integrityHash: manifest.integrityHash,
      failureReasonCode: manifest.failureReasonCode,
    }
    return persist ? this.saveManifest(next) : next
  }

  /** @throws 离线页面或清单检查失败时交由阅读器决定回退路径。 */
  resolveDownloadedPage(
    comicId: ComicId,
    chapterId: string,
    pageId: string,
    pageIndex: number,
    options?: OfflineDownloadValidationOptions
  ): string | undefined {
    const validation = this.validateDownloadedChapter(comicId, chapterId, options)
    if (validation.manifest === undefined ||
      (validation.status !== OfflineDownloadedChapterStatus.DOWNLOADED && validation.status !== OfflineDownloadedChapterStatus.PARTIAL)) {
      return undefined
    }
    const page = validation.manifest.pages.find((item: OfflineDownloadedPage): boolean =>
      matchesDownloadedPage(item, pageId, pageIndex))
    if (page === undefined) {
      return undefined
    }
    return fs.accessSync(page.localPath) ? downloadedPageReference(page) : undefined
  }

  /** @throws 路径不安全或章节文件、索引删除失败时向调用者传播。 */
  async deleteChapterDownload(comicId: ComicId, chapterId: string): Promise<void> {
    this.directoryIndex = this.latestDirectoryIndex()
    const chapterDir = this.chapterDir(comicId, chapterId)
    assertSafeOfflineDownloadRoot(this.filesDir, chapterDir)
    const flat = this.readManifest(flatDownloadManifestPath(chapterDir))
    const archive = flat?.pages[0]?.localPath ?? ''
    if (flat !== undefined && flat.comicId === comicId && flat.chapterId === chapterId &&
      hasValidOfflineManifestIntegrity(flat) && isFlatDownloadPackagePath(chapterDir, archive) &&
      flat.pages.every((page: OfflineDownloadedPage): boolean => page.archiveEntry !== undefined && page.localPath === archive)) {
      assertSafeOfflineDownloadRoot(this.filesDir, archive)
      if (await pathExists(archive)) await fs.unlink(archive)
    }
    await this.deleteDownloadDir(flatDownloadMetadataDirectory(chapterDir))
    await this.deleteDownloadDir(chapterDir)
    const staging = this.stagingDirectory(comicId, chapterId)
    if (await pathExists(staging)) await fs.rmdir(staging)
    this.directoryIndex = this.latestDirectoryIndex()
    const comic = this.directoryIndex.comics[comicId]
    if (comic !== undefined && comic.chapters[chapterId] !== undefined && this.chapterDir(comicId, chapterId) === chapterDir) {
      const chapters: Record<string, DownloadChapterIndexEntry> = {}
      Object.keys(comic.chapters).forEach((key: string) => {
        if (key !== chapterId) chapters[key] = comic.chapters[key]
      })
      comic.chapters = chapters
      if (Object.keys(chapters).length === 0) {
        const cover = joinOfflineDownloadPath(this.comicDir(comicId), DOWNLOAD_METADATA_DIR_NAME + '/cover')
        if (await pathExists(cover)) await fs.unlink(cover).catch(() => {})
      }
      saveDownloadDirectoryIndex(this.indexDir, this.directoryIndex, this.rootDir)
    }
  }

  /** @throws 路径不安全或作品下载、索引删除失败时向调用者传播。 */
  async deleteComicDownloads(comicId: ComicId): Promise<void> {
    this.directoryIndex = this.latestDirectoryIndex()
    const comicDir = this.comicDir(comicId)
    assertSafeOfflineDownloadRoot(this.filesDir, comicDir)
    await this.deleteDownloadDir(comicDir)
    const staging = downloadStagingComicDirectory(this.runtimeKeyValue, comicId)
    if (await pathExists(staging)) await fs.rmdir(staging)
    this.directoryIndex = this.latestDirectoryIndex()
    if (this.directoryIndex.comics[comicId] === undefined || this.comicDir(comicId) !== comicDir) return
    const comics: Record<string, DownloadComicIndexEntry> = {}
    Object.keys(this.directoryIndex.comics).forEach((key: string) => {
      if (key !== comicId) comics[key] = this.directoryIndex.comics[key]
    })
    this.directoryIndex.comics = comics
    saveDownloadDirectoryIndex(this.indexDir, this.directoryIndex, this.rootDir)
  }

  /** @throws 索引读取或扫描失败时向删除流程传播，避免用不完整索引删除数据。 */
  private latestDirectoryIndex(): DownloadDirectoryIndexFile {
    return loadDownloadDirectoryIndex(this.indexDir) ?? loadOrScanDownloadDirectoryIndex(this.rootDir, this.indexDir)
  }

  /** @throws 路径不安全或目录清理失败时向调用者传播。 */
  private async deleteDownloadDir(targetDir: string): Promise<void> {
    assertSafeOfflineDownloadRoot(this.filesDir, targetDir)
    if (!(await pathExists(targetDir))) {
      return
    }
    const options: ListFileOptions = {
      recursion: true,
      listNum: 0,
    }
    const entries = (await fs.listFile(targetDir, options))
      .map((entry: string): string => entry.replace(/\\/g, '/').replace(/^\/+/, '').replace(/\/+$/, ''))
      .filter((entry: string): boolean => entry.length > 0 && entry.indexOf('..') < 0)
      .sort(compareDeepestPathFirst)
    for (let index = 0; index < entries.length; index += 1) {
      const entryPath = joinOfflineDownloadPath(targetDir, entries[index])
      assertSafeOfflineDownloadRoot(this.filesDir, entryPath)
      const stat = await fs.stat(entryPath)
      if (stat.isDirectory()) {
        await fs.rmdir(entryPath)
      } else {
        await fs.unlink(entryPath)
      }
    }
    await fs.rmdir(targetDir)
  }

  /** @throws 下载根路径不安全或目录创建失败时向调用者传播。 */
  private ensureRoot(): void {
    const root = this.rootDir
    if (this.filesDir.length === 0 || !this.filesDir.startsWith('/') || hasTraversalSegment(this.filesDir)) {
      throw new Error('unsafe offline download filesDir')
    }
    if (!fs.accessSync(root)) {
      fs.mkdirSync(root, true)
    }
  }
}
