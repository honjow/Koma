import { fileIo as fs, ListFileOptions } from '@kit.CoreFileKit'
import { buffer, collections, taskpool } from '@kit.ArkTS'
import { hiTraceMeter } from '@kit.PerformanceAnalysisKit'
import { isAvifFileType } from './ImageFileContent'

export type RemoteImageCacheHeaders = Record<string, string>
export type RemoteImageDownloadProgress = (loaded: number, total: number) => void

export interface ReaderImageCacheSidecar {
  seed: string
  bytes: () => ArrayBuffer | undefined
}

/** Share a file and its latest byte count with consumers joining an in-flight request. */
export class RemoteImageFileRequest {
  readonly file: Promise<string>
  private listeners: Set<RemoteImageDownloadProgress> = new Set<RemoteImageDownloadProgress>()
  private loaded: number = 0
  private total: number = 0

  constructor(start: (report: RemoteImageDownloadProgress) => Promise<string>) {
    this.file = start((loaded: number, total: number): void => {
      this.loaded = loaded
      this.total = total
      this.listeners.forEach((listener: RemoteImageDownloadProgress): void => { listener(loaded, total) })
    })
  }

  observe(listener: RemoteImageDownloadProgress): () => void {
    this.listeners.add(listener)
    if (this.total > 0) listener(this.loaded, this.total)
    return (): void => { this.listeners.delete(listener) }
  }

  wait(listener?: RemoteImageDownloadProgress): Promise<string> {
    if (listener === undefined) return this.file
    return this.file.finally(this.observe(listener))
  }
}

export const DEFAULT_REMOTE_IMAGE_CACHE_MAX_BYTES: number = 500 * 1024 * 1024
const REMOTE_IMAGE_CACHE_SCHEMA_VERSION: number = 1
const REMOTE_IMAGE_CACHE_DIR_NAME: string = 'reader-remote-image-cache'
const REMOTE_IMAGE_CACHE_MANIFEST_NAME: string = 'manifest.v1.json'
const READER_CACHE_WRITE_SETTLE_MS: number = 400
const MANIFEST_WRITE_CHARS: number = 32 * 1024
const CACHE_REMOVAL_BATCH: number = 64

export interface RemoteImageCacheManifestEntry {
  key: string
  url: string
  path: string
  size: number
  lastAccessAt: number
  avif?: boolean
}

export interface RemoteImageCacheStats {
  totalBytes: number
  entryCount: number
}

interface RemoteImageCacheManifestDocument {
  schemaVersion: number
  entries: RemoteImageCacheManifestEntry[]
}

/** @throws 短写或 I/O 错误时停止提交，保留磁盘上原有的索引。 */
@Concurrent
function writeRemoteImageManifest(fd: number, entries: collections.Map<string, string>,
  schemaVersion: number, writeChars: number): void {
  const write = (part: string): void => {
    if (fs.writeSync(fd, part, { encoding: 'utf-8' }) !== buffer.byteLength(part, 'utf-8')) {
      throw new Error('Incomplete image cache access write')
    }
  }
  let pending = `{"schemaVersion":${schemaVersion},"entries":[`
  let first = true
  for (const row of entries.values()) {
    const encoded = (first ? '' : ',') + row
    if (pending.length > 0 && pending.length + encoded.length > writeChars) {
      write(pending)
      pending = ''
    }
    pending += encoded
    first = false
  }
  write(pending + ']}')
}

export interface ReaderCachedPageFiles {
  imagePath?: string
  metadataPath?: string
  metadataText?: string
}

interface ReaderCacheFileAvailability {
  image: boolean
  metadata: boolean
  metadataText?: string
}

/** @throws 同步缓存检查失败时交由 readerCacheFileAvailability 尝试异步路径。 */
@Concurrent
function checkReaderCacheFiles(imagePath: string, metadataPath: string): ReaderCacheFileAvailability {
  const image = fs.accessSync(imagePath)
  const metadata = image && metadataPath.length > 0 && fs.accessSync(metadataPath)
  return { image, metadata, metadataText: metadata ? fs.readTextSync(metadataPath, { encoding: 'utf-8' }) : undefined }
}

/** @throws 同步和异步缓存检查均失败时向调用者传播。 */
async function readerCacheFileAvailability(imagePath: string, metadataPath: string): Promise<ReaderCacheFileAvailability> {
  try {
    return await taskpool.execute(checkReaderCacheFiles, imagePath, metadataPath) as ReaderCacheFileAvailability
  } catch (_error) {
    const image = await fs.access(imagePath)
    const metadata = image && metadataPath.length > 0 && await fs.access(metadataPath)
    return { image, metadata, metadataText: metadata ? await fs.readText(metadataPath) : undefined }
  }
}

function normalizeSeparator(value: string): string {
  return value.replace(/\\/g, '/')
}

function trimTrailingSlash(value: string): string {
  let normalized = normalizeSeparator(value).trim()
  while (normalized.length > 1 && normalized.endsWith('/')) {
    normalized = normalized.substring(0, normalized.length - 1)
  }
  return normalized
}

function joinSandboxPath(parent: string, child: string): string {
  const left = trimTrailingSlash(parent)
  const right = normalizeSeparator(child).replace(/^\/+/, '').replace(/\/+$/, '')
  return right.length === 0 ? left : `${left}/${right}`
}

interface ExtractedImageInfo {
  size: number
  avif: boolean
}

/** @throws 图片检查、关闭或发布失败时向任务调用者传播。 */
@Concurrent
async function publishExtractedImage(tempPath: string, path: string): Promise<ExtractedImageInfo> {
  const file = await fs.open(tempPath, fs.OpenMode.READ_ONLY)
  let info: ExtractedImageInfo
  try {
    const size = (await fs.stat(file.fd)).size
    if (size <= 0) throw new Error('Empty extracted cache image')
    const head = new ArrayBuffer(128)
    const read = await fs.read(file.fd, head)
    info = { size, avif: isAvifFileType(head, read) }
  } finally {
    await fs.close(file)
  }
  await fs.rename(tempPath, path)
  return info
}

@Concurrent
async function writeBytes(path: string, bytes: ArrayBuffer): Promise<void> {
  const tempPath = `${path}.tmp`
  let file: fs.File | undefined = undefined
  try {
    // Keep a previously published complete image until its replacement is complete.
    file = await fs.open(tempPath, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC)
    const written = await fs.write(file.fd, bytes)
    if (written !== bytes.byteLength) throw new Error('Incomplete image cache write')
    await fs.close(file)
    file = undefined
    if ((await fs.stat(tempPath)).size !== bytes.byteLength) {
      throw new Error('Incomplete image cache file')
    }
    await fs.rename(tempPath, path)
  } catch (_error) {
    try {
      if (await fs.access(tempPath)) await fs.unlink(tempPath)
    } catch (_cleanupError) {
    }
    throw _error as Error
  } finally {
    if (file !== undefined) {
      try {
        await fs.close(file)
      } catch (_closeError) {
      }
    }
  }
}

function stableHeaderValue(value: string | undefined): string {
  return value === undefined ? '' : value
}

function stableHeadersKey(headers: RemoteImageCacheHeaders | undefined): string {
  if (headers === undefined) {
    return ''
  }
  const names = Object.keys(headers).sort()
  if (names.length === 0) {
    return ''
  }
  return names.map((name: string) => `${name.toLocaleLowerCase()}=${stableHeaderValue(headers[name])}`).join('\n')
}

function readUrlSource(url: string): string {
  const schemeIndex = url.indexOf('://')
  if (schemeIndex < 0) {
    return 'remote'
  }
  const rest = url.slice(schemeIndex + 3)
  const slashIndex = rest.indexOf('/')
  return slashIndex < 0 ? rest : rest.slice(0, slashIndex)
}

function createStableCacheHash(value: string): string {
  let hashA = 2166136261
  let hashB = 2166136261 ^ 0x9e3779b9
  // The existing prime is 0x193 + 2^24. The smaller multiplication is
  // exact for int32 inputs, and the shift supplies its remaining low bits.
  // Keep the existing on-disk key and UTF-16 code-unit order.
  for (let index = 0; index < value.length; index += 1) {
    const code = value.charCodeAt(index)
    const mixedA = hashA ^ code
    const mixedB = hashB ^ (code + index)
    hashA = (mixedA * 0x193 + (mixedA << 24)) | 0
    hashB = (mixedB * 0x193 + (mixedB << 24)) | 0
  }
  return `${(hashA >>> 0).toString(16).padStart(8, '0')}${(hashB >>> 0).toString(16).padStart(8, '0')}`
}

function cacheKeyFor(url: string, headers: RemoteImageCacheHeaders | undefined, cacheKeySeed?: string): string {
  if (cacheKeySeed !== undefined && cacheKeySeed.trim().length > 0) {
    return createStableCacheHash(`seed\n${cacheKeySeed.trim()}`)
  }
  const source = readUrlSource(url)
  return createStableCacheHash(`${source}\n${url}\n${stableHeadersKey(headers)}`)
}

function extensionForUrl(url: string): string {
  const withoutRef = url.split('?')[0].split('#')[0].toLocaleLowerCase()
  const lastSegment = withoutRef.split('/').pop() ?? ''
  const dotIndex = lastSegment.lastIndexOf('.')
  if (dotIndex < 0 || dotIndex === lastSegment.length - 1) {
    return 'img'
  }
  const extension = lastSegment.slice(dotIndex + 1).replace(/[^a-z0-9]/g, '')
  return extension.length === 0 ? 'img' : extension
}

/** @throws 缓存路径检查失败时向初始化调用方传播。 */
@Concurrent
function restoreRemoteImageManifest(rootDir: string, manifestPath: string, schemaVersion: number,
  entries: collections.Map<string, string>, traceReaderManifest: boolean = false): number {
  if (!fs.accessSync(manifestPath)) return 0
  let totalBytes = 0
  if (traceReaderManifest) hiTraceMeter.startTrace('KomaReaderCacheManifestRestore', 0)
  try {
    const prefix = rootDir + '/'
    const document = JSON.parse(fs.readTextSync(manifestPath, { encoding: 'utf-8' })) as RemoteImageCacheManifestDocument
    if (document.schemaVersion !== schemaVersion || !Array.isArray(document.entries)) return 0
    for (const entry of document.entries) {
      const leaf = entry.path.startsWith(prefix) ? entry.path.slice(prefix.length) : ''
      // A cache manifest never grants ownership of downloads or external files.
      if (entry.key.length > 0 && entry.size > 0 && leaf.length > 0 &&
        !leaf.includes('/') && leaf !== '.' && leaf !== '..' && entry.path !== manifestPath) {
        const previous = entries.get(entry.key)
        const previousSize = previous === undefined ? 0 : (JSON.parse(previous) as RemoteImageCacheManifestEntry).size
        const row: RemoteImageCacheManifestEntry = {
          key: entry.key, url: entry.url, path: entry.path, size: entry.size, lastAccessAt: entry.lastAccessAt,
          avif: entry.avif,
        }
        entries.set(entry.key, JSON.stringify(row))
        totalBytes += entry.size - previousSize
      }
    }
  } catch (_error) {
    entries.clear()
    return 0
  } finally {
    if (traceReaderManifest) hiTraceMeter.finishTrace('KomaReaderCacheManifestRestore', 0)
  }
  return totalBytes
}

export function formatRemoteImageCacheSize(totalBytes: number): string {
  if (totalBytes < 1024) {
    return `${totalBytes} B`
  }
  const kib = totalBytes / 1024
  if (kib < 1024) {
    return `${kib.toFixed(kib < 10 ? 1 : 0)} KB`
  }
  const mib = kib / 1024
  if (mib < 1024) {
    return `${mib.toFixed(mib < 10 ? 1 : 0)} MB`
  }
  const gib = mib / 1024
  return `${gib.toFixed(gib < 10 ? 1 : 0)} GB`
}

// The operation queue holds writers until the scan and any removals finish.
// Keep the shared v1 rows read-only on workers. Only affected keys cross back,
// even when the OS has evicted the entire directory.
/** @throws 索引或文件不可读时丢弃本次统计，不清除部分条目。 */
@Concurrent
function scanCacheFiles(root: string, entries: collections.Map<string, string>,
  stale: collections.Map<string, string>, traceId: number): RemoteImageCacheStats {
  hiTraceMeter.startTrace('KomaCacheStatsScan', traceId)
  try {
    let totalBytes = 0
    let entryCount = 0
    // The manifest only owns direct children. A single directory read avoids
    // thousands of cold metadata probes. A failed or partial listing alone
    // cannot invalidate an entry: confirm each apparent miss individually.
    let files: Set<string> | undefined
    if (entries.size > 0) {
      try {
        files = new Set<string>(fs.listFileSync(root, { recursion: false, listNum: 0 }))
      } catch (_error) {
        files = undefined
      }
    }
    for (const row of entries.values()) {
      const entry = JSON.parse(row) as RemoteImageCacheManifestEntry
      if (files?.has(entry.path.slice(root.length + 1)) || fs.accessSync(entry.path)) {
        totalBytes += entry.size
        entryCount++
      } else {
        stale.set(entry.key, '')
      }
    }
    return { totalBytes, entryCount }
  } finally {
    hiTraceMeter.finishTrace('KomaCacheStatsScan', traceId)
  }
}

/** @throws 索引不可读时保留原文件和关联条目。 */
@Concurrent
function findCachePath(entries: collections.Map<string, string>, path: string,
  matching: collections.Map<string, string>): void {
  for (const row of entries.values()) {
    const entry = JSON.parse(row) as RemoteImageCacheManifestEntry
    if (entry.path === path) matching.set(entry.key, '')
  }
}

/** @throws 目录或文件状态不可读时中止淘汰，队列仍处理已移除项。 */
@Concurrent
async function evictCacheFiles(root: string, entries: collections.Map<string, string>,
  removed: collections.Map<string, string>, excess: number, preserved: string[]): Promise<void> {
  const files = new Set<string>(await fs.listFile(root, { recursion: false, listNum: 0 }))
  const keep = new Set<string>(preserved)
  const rows: RemoteImageCacheManifestEntry[] = []
  for (const row of entries.values()) {
    const entry = JSON.parse(row) as RemoteImageCacheManifestEntry
    // A partial listing must not orphan a still-readable file, including
    // the displayed page. Apply the same miss check as the statistics scan.
    if (!files.has(entry.path.slice(root.length + 1)) && !fs.accessSync(entry.path)) {
      removed.set(entry.key, '')
      excess -= entry.size
    } else if (!keep.has(entry.path)) {
      rows.push(entry)
    }
  }
  if (excess <= 0) return
  rows.sort((left: RemoteImageCacheManifestEntry, right: RemoteImageCacheManifestEntry) =>
    left.lastAccessAt - right.lastAccessAt)
  for (const entry of rows) {
    try {
      await fs.unlink(entry.path)
    } catch (_error) {
      if (await fs.access(entry.path)) continue
    }
    removed.set(entry.key, '')
    excess -= entry.size
    if (excess <= 0) break
  }
}

/** @throws 索引不可读时中止清理，文件删除失败时返回 false 以核对残留。 */
@Concurrent
async function clearCacheFiles(root: string, manifestName: string, entries: collections.Map<string, string>): Promise<boolean> {
  const paths = new Set<string>()
  for (const row of entries.values()) {
    paths.add((JSON.parse(row) as RemoteImageCacheManifestEntry).path)
  }
  let failed = false
  try {
    const options: ListFileOptions = { recursion: false, listNum: 0 }
    for (const name of await fs.listFile(root, options)) {
      const leaf = name.replace(/\\/g, '/')
      if (leaf.length > 0 && leaf !== manifestName && !leaf.includes('/') && leaf !== '.' && leaf !== '..') {
        paths.add(root + '/' + leaf)
      }
    }
  } catch (_error) {
    failed = true
  }
  for (const path of paths) {
    try {
      if (fs.accessSync(path)) await fs.unlink(path)
    } catch (_error) {
      failed = true
    }
  }
  return !failed
}

export class RemoteImageCacheStore {
  private readonly rootDir: string
  private readonly manifestPath: string
  private readonly trackAvif: boolean
  private readonly coalesceAccessWrites: boolean
  // Only strings cross the main/worker boundary. The 1.7.7 device failure
  // rejected the shared index insertion after the image was already on disk.
  // Keep the existing v1 row format and encode only the row being changed.
  private readonly entries: collections.Map<string, string> = new collections.Map<string, string>()
  private totalBytes: number = 0
  private accessWriteTimer: number = -1
  private accessDirty: boolean = false
  private manifestWritePaused: boolean = false

  private manifestReady: Promise<void>
  private restoreFailed: boolean = false
  private operationTail: Promise<void>
  private imageRequests: Map<string, RemoteImageFileRequest> = new Map<string, RemoteImageFileRequest>()
  private reloadRequests: Map<string, RemoteImageFileRequest> = new Map<string, RemoteImageFileRequest>()
  private evictionPaused: boolean = false
  private evictionPending: boolean = false
  private pendingEvictionMaxBytes: number = 0
  private pendingEvictionPreservedPaths: string[] = []
  private resumeEviction: (() => void) | null = null

  private enqueue<T>(operation: () => Promise<T>): Promise<T> {
    const next = this.operationTail.then((): Promise<T> => {
      if (!this.restoreFailed) return operation()
      // Retry inside the queue. A rejected restore must never authorize a write
      // against a partial index, even if the next operation was already queued.
      this.manifestReady = this.restoreOnWorker()
      return this.manifestReady.then(operation)
    })
    this.operationTail = next.then((): void => {}, (): void => {})
    return next
  }

  /** @throws 登记失败时拒绝写入请求，只有成功登记后才更新容量。 */
  private setEntry(entry: RemoteImageCacheManifestEntry): void {
    const previousSize = this.entryForKey(entry.key)?.size ?? 0
    this.entries.set(entry.key, JSON.stringify(entry))
    this.totalBytes += entry.size - previousSize
  }

  /** @throws 共享索引访问或记录解析失败时向当前操作传播，不能据此按缺失条目扣减容量。 */
  private entryForKey(key: string): RemoteImageCacheManifestEntry | undefined {
    const row = this.entries.get(key)
    return row === undefined ? undefined : JSON.parse(row) as RemoteImageCacheManifestEntry
  }

  /** @throws 删除失败时保留原容量，向清理或缓存请求传播。 */
  private removeEntry(key: string): void {
    const size = this.entryForKey(key)?.size ?? 0
    this.entries.delete(key)
    this.totalBytes -= size
  }

  constructor(cacheDir: string, directoryName: string = REMOTE_IMAGE_CACHE_DIR_NAME, coalesceAccessWrites: boolean = false,
    restoreInBackground: boolean = false) {
    this.rootDir = joinSandboxPath(cacheDir, directoryName)
    this.manifestPath = joinSandboxPath(this.rootDir, REMOTE_IMAGE_CACHE_MANIFEST_NAME)
    this.trackAvif = directoryName === REMOTE_IMAGE_CACHE_DIR_NAME
    this.coalesceAccessWrites = this.trackAvif || coalesceAccessWrites
    this.ensureRoot()
    if (restoreInBackground) {
      // Every cache hit, write and clear already serializes behind operationTail.
      // Share the restored index with the worker without cloning it back on UI.
      this.manifestReady = this.restoreOnWorker()
    } else {
      this.totalBytes = restoreRemoteImageManifest(this.rootDir, this.manifestPath,
        REMOTE_IMAGE_CACHE_SCHEMA_VERSION, this.entries)
      this.manifestReady = Promise.resolve()
    }
    this.operationTail = this.manifestReady.catch((): void => { this.restoreFailed = true })
  }

  /** Startup policy can inspect the restored quota before scheduling maintenance. */
  waitForManifest(): Promise<void> {
    return this.manifestReady
  }

  /** Only the cache can identify the format of bytes it published at this path.
   * @throws 索引不可读时由 AVIF 显示流程回退原图。 */
  avifAtPath(path: string): boolean | undefined {
    if (!path.startsWith(this.rootDir + '/')) return undefined
    const leaf = path.slice(this.rootDir.length + 1)
    const entry = this.entryForKey(leaf.split('.')[0])
    return entry?.path === path && typeof entry.avif === 'boolean' ? entry.avif : undefined
  }

  get(url: string, headers?: RemoteImageCacheHeaders, cacheKeySeed?: string): Promise<string | undefined> {
    return this.enqueue(() => this.getNow(cacheKeyFor(url, headers, cacheKeySeed)))
  }

  // A history thumbnail may only refer to an entry in this cache. Keep the
  // opaque key here so neither an authenticated URL nor an arbitrary path
  // ever becomes part of a reading history record. Both entries share eviction.
  rememberReference(alias: string, targetSeed: string): Promise<void> {
    const target = cacheKeyFor('', undefined, targetSeed)
    const buffer = new ArrayBuffer(target.length)
    const bytes = new Uint8Array(buffer)
    for (let i = 0; i < target.length; i++) bytes[i] = target.charCodeAt(i)
    return this.enqueue(async (): Promise<void> => {
      await this.putNow(cacheKeyFor('', undefined, alias), 'reference.txt', buffer)
    })
  }

  async getReferencedImage(alias: string): Promise<string | undefined> {
    const key = await this.getText(alias)
    if (!key || !/^[0-9a-f]{16}$/.test(key)) return undefined
    return this.enqueue(() => this.getNow(key))
  }

  getText(seed: string): Promise<string | undefined> {
    return this.enqueue(async (): Promise<string | undefined> => {
      const key = cacheKeyFor('', undefined, seed)
      const entry = this.entryForKey(key)
      if (entry === undefined) return undefined
      const availability = await readerCacheFileAvailability(entry.path, entry.path)
      await this.finishLookup(key, entry, availability.image)
      return availability.metadataText
    })
  }

  /** Keep existence checks authoritative after OS cache eviction. Return any
   * small processing descriptor with the body lookup to avoid a second UI callback. */
  getReaderPage(imageSeed: string, metadataSeed?: string): Promise<ReaderCachedPageFiles> {
    return this.enqueue(async (): Promise<ReaderCachedPageFiles> => {
      const imageKey = cacheKeyFor('', undefined, imageSeed)
      const image = this.entryForKey(imageKey)
      if (image === undefined) return {}
      const metadataKey = metadataSeed === undefined ? '' : cacheKeyFor('source-image-processing.json', undefined,
        metadataSeed)
      const metadata = this.entryForKey(metadataKey)
      const availability = await readerCacheFileAvailability(image.path, metadata?.path ?? '')
      const imagePath = await this.finishLookup(imageKey, image, availability.image)
      if (imagePath === undefined || metadata === undefined) return { imagePath }
      const metadataPath = await this.finishLookup(metadataKey, metadata, availability.metadata)
      return { imagePath, metadataPath, metadataText: metadataPath === undefined ? undefined : availability.metadataText }
    })
  }

  /** Remove one corrupt cached image while keeping the manifest and quota consistent. */
  invalidatePath(path: string): Promise<boolean> {
    return this.enqueue(() => this.invalidatePathNow(path))
  }

  /** @throws 文件状态或清单持久化失败时向缓存操作调用方传播。 */
  private async invalidatePathNow(path: string): Promise<boolean> {
    const normalized = normalizeSeparator(path)
    const prefix = `${this.rootDir}/`
    if (!normalized.startsWith(prefix)) return false
    const leaf = normalized.slice(prefix.length)
    if (leaf.length === 0 || leaf.includes('/') || leaf === '.' || leaf === '..' ||
      leaf === REMOTE_IMAGE_CACHE_MANIFEST_NAME) return false
    const matchingKeys = new collections.Map<string, string>()
    await taskpool.execute(findCachePath, this.entries, normalized, matchingKeys)
    await this.removeScannedKeys(matchingKeys)
    try {
      if (await fs.access(normalized)) await fs.unlink(normalized)
    } catch (_error) {
      if (await fs.access(normalized)) return false
    }
    if (matchingKeys.size > 0) await this.persist()
    return true
  }

  /** @throws 文件检查或清单更新失败时向缓存读取调用方传播。 */
  private async getNow(key: string): Promise<string | undefined> {
    const entry = this.entryForKey(key)
    if (entry !== undefined && this.trackAvif) {
      // Preload and processed readers also use single-file hits as a page
      // joins the visible window. Keep those checks on the same worker.
      const availability = await readerCacheFileAvailability(entry.path, '')
      return this.finishLookup(key, entry, availability.image)
    }
    return this.finishLookup(key, entry, entry !== undefined && await fs.access(entry.path))
  }

  /** @throws 访问时间登记或过期条目清理失败时拒绝当前查询，后续请求仍可重试。 */
  private async finishLookup(key: string, entry: RemoteImageCacheManifestEntry | undefined,
    exists: boolean): Promise<string | undefined> {
    if (entry === undefined) {
      console.info(`[ReaderCache] step=miss key=${key}`)
      return Promise.resolve(undefined)
    }
    if (!exists) {
      this.removeEntry(key)
      await this.persist()
      console.info(`[ReaderCache] step=miss key=${key}`)
      return Promise.resolve(undefined)
    }
    entry.lastAccessAt = Date.now()
    this.entries.set(key, JSON.stringify(entry))
    if (this.coalesceAccessWrites) this.scheduleManifestWrite()
    else await this.persist()
    console.info(`[ReaderCache] step=hit key=${key} size=${entry.size}`)
    return Promise.resolve(entry.path)
  }

  /** Body, thumbnail and preload share the same cache identity and complete file publication. */
  getOrFetch(
    url: string,
    headers: RemoteImageCacheHeaders | undefined,
    fetchBytes: (report: RemoteImageDownloadProgress) => Promise<ArrayBuffer>,
    cacheKeySeed?: string,
    forceReload: boolean = false,
    onProgress?: RemoteImageDownloadProgress,
    sidecar?: ReaderImageCacheSidecar,
  ): Promise<string> {
    const key = cacheKeyFor(url, headers, cacheKeySeed)
    // Reader requests carry the URL and headers resolved for this download.
    // Use that same identity for coalescing, lookup and publication, including
    // plain remote reader URLs that do not have a source-provided seed.
    const reuseKey = this.trackAvif || (cacheKeySeed !== undefined && cacheKeySeed.trim().length > 0)
    return this.requestFile(key, forceReload, onProgress,
      () => reuseKey ? this.enqueue(() => this.getNow(key)) : this.get(url, headers, cacheKeySeed),
      async (report: RemoteImageDownloadProgress): Promise<string> => {
        const bytes = await fetchBytes(report)
        if (sidecar !== undefined) {
          // Publish the image and its descriptor in one cache operation so readers
          // cannot pair an explicit reload with the previous descriptor.
          return this.enqueue(async (): Promise<string> => {
            const path = await this.putNow(key, url, bytes)
            const metadataUrl = 'source-image-processing.json'
            const metadataKey = cacheKeyFor(metadataUrl, undefined, sidecar.seed)
            this.removeEntry(metadataKey)
            const metadata = sidecar.bytes()
            if (metadata !== undefined) {
              try { await this.putNow(metadataKey, metadataUrl, metadata) } catch (_error) {}
            }
            return path
          })
        }
        return reuseKey ? this.enqueue(() => this.putNow(key, url, bytes)) :
          this.put(url, headers, bytes, cacheKeySeed)
      })
  }

  /** A local archive can stream the original bytes to disk without moving
   * the entire image through the UI thread and then cloning it for TaskPool. */
  getOrExtractFile(url: string, cacheKeySeed: string, extract: (destination: string) => Promise<void>,
    forceReload: boolean): Promise<string> {
    const key = cacheKeyFor(url, undefined, cacheKeySeed)
    return this.requestFile(key, forceReload, undefined, () => this.enqueue(() => this.getNow(key)),
      async (): Promise<string> => {
        const path = joinSandboxPath(this.rootDir, `${key}.${extensionForUrl(url)}`)
        const tempPath = `${path}.extract.tmp`
        try {
          await extract(tempPath)
          return await this.enqueue(async (): Promise<string> => {
            const info = await taskpool.execute(publishExtractedImage, tempPath, path) as ExtractedImageInfo
            this.setEntry({ key, url, path, size: info.size, avif: info.avif, lastAccessAt: Date.now() })
            this.scheduleManifestWrite()
            return path
          })
        } catch (error) {
          try { await fs.unlink(tempPath) } catch (_cleanupError) {}
          throw error as Error
        }
      })
  }

  private requestFile(key: string, forceReload: boolean, onProgress: RemoteImageDownloadProgress | undefined,
    lookup: () => Promise<string | undefined>, prepare: (report: RemoteImageDownloadProgress) => Promise<string>): Promise<string> {
    const refreshing = this.reloadRequests.get(key)
    if (refreshing !== undefined) return refreshing.wait(onProgress)
    const pending = this.imageRequests.get(key)
    if (pending !== undefined && !forceReload) return pending.wait(onProgress)
    const request = new RemoteImageFileRequest(async (report: RemoteImageDownloadProgress): Promise<string> => {
      if (forceReload && pending !== undefined) {
        // Retire the old publisher first; it must not overwrite the explicit replacement later.
        try { await pending.file } catch (_error) {}
      }
      if (!forceReload) {
        const cached = await lookup()
        if (cached !== undefined && cached.length > 0) return cached
      }
      return prepare(report)
    })
    this.imageRequests.set(key, request)
    if (forceReload) this.reloadRequests.set(key, request)
    const release = (): void => {
      if (this.imageRequests.get(key) === request) this.imageRequests.delete(key)
      if (this.reloadRequests.get(key) === request) this.reloadRequests.delete(key)
    }
    // Release both success and failure; a failed shared request must permit an ordinary retry.
    void request.file.then(release, release)
    return request.wait(onProgress)
  }

  put(url: string, headers: RemoteImageCacheHeaders | undefined, bytes: ArrayBuffer, cacheKeySeed?: string): Promise<string> {
    return this.enqueue(() => this.putNow(cacheKeyFor(url, headers, cacheKeySeed), url, bytes))
  }

  /** @throws 缓存文件提交失败时向请求调用方传播，不发布未提交的条目。 */
  private async putNow(key: string, url: string, bytes: ArrayBuffer): Promise<string> {
    const filePath = joinSandboxPath(this.rootDir, `${key}.${extensionForUrl(url)}`)
    if (this.trackAvif) {
      // The reader can finish several downloads during one fling. Keep their
      // file-open, write, stat and rename callbacks on the worker, and publish
      // the index only after the same atomic file commit succeeds. The caller
      // still owns its buffer (for example a source processor can reuse it).
      const task = new taskpool.Task(writeBytes, filePath, bytes)
      task.setCloneList([bytes])
      await taskpool.execute(task)
    } else {
      await writeBytes(filePath, bytes)
    }
    this.setEntry({
      key,
      url,
      path: filePath,
      size: bytes.byteLength,
      lastAccessAt: Date.now(),
      avif: this.trackAvif ? isAvifFileType(bytes, Math.min(bytes.byteLength, 128)) : undefined,
    })
    this.scheduleManifestWrite()
    return filePath
  }

  evictIfOver(maxBytes: number, preservedPath?: string | string[]): Promise<void> {
    return this.enqueue(() => this.evictIfOverNow(maxBytes, preservedPath))
  }

  /**
   * The live continuous reader publishes many image files while the List is
   * moving. Maintenance shares the reader cache queue even when file work
   * runs on a worker. Keep it outside the gesture and run the
   * latest quota once interaction settles. Explicit cache management still
   * calls evictIfOver directly.
   */
  maintainIfOver(maxBytes: number, preservedPath?: string | string[]): void {
    if (maxBytes <= 0 || this.totalBytes <= maxBytes) return
    this.pendingEvictionMaxBytes = maxBytes
    const protectedPaths = typeof preservedPath === 'string' ? [preservedPath] : preservedPath ?? []
    this.pendingEvictionPreservedPaths = Array.from(new Set(
      this.pendingEvictionPreservedPaths.concat(protectedPaths)))
    this.evictionPending = true
    if (!this.evictionPaused) this.startPendingEviction()
  }

  setEvictionPaused(paused: boolean): void {
    this.evictionPaused = paused
    if (paused) return
    const resume = this.resumeEviction
    this.resumeEviction = null
    if (resume !== null) resume()
    if (this.evictionPending) this.startPendingEviction()
  }

  private startPendingEviction(): void {
    // Background maintenance must not reject into the reader. A later cache
    // access can request it again; explicit eviction still reports its error.
    void this.runPendingEviction().catch((error: Error): void => {
      console.error(`[ReaderCache] step=eviction_failed error=${String(error)}`)
    })
  }

  private async runPendingEviction(): Promise<void> {
    if (this.evictionPaused) {
      await new Promise<void>((resume: () => void): void => { this.resumeEviction = resume })
    }
    if (!this.evictionPending) return
    this.evictionPending = false
    const maxBytes = this.pendingEvictionMaxBytes
    const preserved = this.pendingEvictionPreservedPaths
    this.pendingEvictionPreservedPaths = []
    await this.evictIfOver(maxBytes, preserved)
  }

  /** @throws 目录检查或清单持久化失败时向清理调用方传播。 */
  private async evictIfOverNow(maxBytes: number, preservedPath?: string | string[]): Promise<void> {
    if (maxBytes <= 0 || this.totalBytes <= maxBytes) {
      return
    }
    const removed = new collections.Map<string, string>()
    const preserved = typeof preservedPath === 'string' ? [preservedPath] : preservedPath ?? []
    try {
      await taskpool.execute(evictCacheFiles, this.rootDir, this.entries, removed, this.totalBytes - maxBytes, preserved)
    } finally {
      // Even a late access error must account for files already unlinked.
      await this.removeScannedKeys(removed)
    }
    if (removed.size > 0) await this.persist()
  }

  /** @throws 共享索引读取失败时停止扣减。队列在分批让出 UI 线程期间仍持有写入权。 */
  private async removeScannedKeys(keys: collections.Map<string, string>): Promise<void> {
    let count = 0
    let deadline = Date.now() + 3
    for (const key of keys.keys()) {
      this.removeEntry(key)
      if (++count % CACHE_REMOVAL_BATCH === 0 && count < keys.size && Date.now() >= deadline) {
        // Keep ownership across frames, but avoid a timer per 64 cheap removals.
        await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, 1) })
        deadline = Date.now() + 3
      }
    }
  }

  stats(): Promise<RemoteImageCacheStats> {
    return this.enqueue(() => this.statsNow())
  }

  /** @throws 索引遍历或修正失败时由设置页显示加载失败，不能返回部分统计。 */
  private async statsNow(): Promise<RemoteImageCacheStats> {
    const stale = new collections.Map<string, string>()
    const stats = await taskpool.execute(scanCacheFiles, this.rootDir, this.entries, stale,
      this.trackAvif ? 1 : 2) as RemoteImageCacheStats
    if (stale.size > 0) {
      await this.removeScannedKeys(stale)
      await this.persist()
    }
    return stats
  }

  clear(): Promise<void> {
    return this.enqueue(() => this.clearNow())
  }

  /** @throws 文件或索引清理失败时由设置页报告失败，不能以剩余容量推断清理成功。 */
  private async clearNow(): Promise<void> {
    this.cancelAccessWrite()
    this.accessDirty = false
    const cleared = await taskpool.execute(clearCacheFiles, this.rootDir, REMOTE_IMAGE_CACHE_MANIFEST_NAME,
      this.entries) as boolean
    if (!cleared) {
      const stale = new collections.Map<string, string>()
      await taskpool.execute(scanCacheFiles, this.rootDir, this.entries, stale, this.trackAvif ? 1 : 2)
      await this.removeScannedKeys(stale)
      await this.persist()
      throw new Error('remote_image_cache_clear_failed')
    }
    this.entries.clear()
    this.totalBytes = 0
    try {
      if (fs.accessSync(this.manifestPath)) {
        await fs.unlink(this.manifestPath)
      }
    } catch (_err) {
      throw new Error('remote_image_cache_clear_failed')
    }
  }

  private ensureRoot(): void {
    try {
      if (!fs.accessSync(this.rootDir)) fs.mkdirSync(this.rootDir, true)
    } catch (error) {
      console.error('[ReaderCache] step=cache_directory_failed')
      throw error as Error
    }
  }

  private async restoreOnWorker(): Promise<void> {
    try {
      if (this.restoreFailed) this.entries.clear()
      this.totalBytes = await taskpool.execute(restoreRemoteImageManifest,
        this.rootDir, this.manifestPath, REMOTE_IMAGE_CACHE_SCHEMA_VERSION, this.entries, this.trackAvif) as number
    } catch (_error) {
      console.error('[ReaderCache] step=manifest_restore_worker_failed')
      try {
        this.entries.clear()
        this.totalBytes = restoreRemoteImageManifest(this.rootDir, this.manifestPath,
          REMOTE_IMAGE_CACHE_SCHEMA_VERSION, this.entries, this.trackAvif)
      } catch (error) {
        this.restoreFailed = true
        throw error as Error
      }
    }
    this.restoreFailed = false
  }

  private cancelAccessWrite(): void {
    if (this.accessWriteTimer < 0) return
    clearTimeout(this.accessWriteTimer)
    this.accessWriteTimer = -1
  }

  setManifestWritePaused(paused: boolean): void {
    this.manifestWritePaused = paused
    // The reader pauses writes while gestures move the List; resuming starts
    // one settled write that commits every hit and publication since then.
    if (!paused && this.accessDirty && this.accessWriteTimer < 0) this.scheduleManifestWrite()
  }

  private scheduleManifestWrite(): void {
    this.accessDirty = true
    if (this.manifestWritePaused) return
    this.cancelAccessWrite()
    this.accessWriteTimer = setTimeout((): void => {
      this.accessWriteTimer = -1
      // Hits and new publications both update the in-memory manifest
      // immediately; only the manifest file can wait. One settled write
      // commits the full payload. An immediate persist from eviction,
      // invalidation or clear cancels this timer first, so those paths stay
      // fully synchronous.
      void this.enqueue(async (): Promise<void> => {
        if (!this.accessDirty || this.accessWriteTimer >= 0 || this.manifestWritePaused) return
        await this.persist()
      }).catch((error: Error): void => {
        // A metadata failure must not fail a hit or a publication. Retry on
        // the next access, publication or structural write.
        console.error(`[ReaderCache] step=manifest_checkpoint_failed error=${String(error)}`)
      })
    }, READER_CACHE_WRITE_SETTLE_MS)
  }

  private async persist(): Promise<void> {
    this.cancelAccessWrite()
    const temporary = this.manifestPath + '.tmp'
    try {
      const file = await fs.open(temporary, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC)
      try {
        // The serialized cache queue holds mutations until the worker finishes.
        // Share the existing rows by reference to avoid cloning the index on the UI thread.
        await taskpool.execute(writeRemoteImageManifest, file.fd, this.entries,
          REMOTE_IMAGE_CACHE_SCHEMA_VERSION, MANIFEST_WRITE_CHARS)
      } finally {
        await fs.close(file)
      }
      await fs.rename(temporary, this.manifestPath)
      this.accessDirty = false
    } catch (_error) {
      try { await fs.unlink(temporary) } catch (_error) {}
      throw _error as Error
    }
  }
}
