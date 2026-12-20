import { withLocalNameFallback } from '../remote/LocalNameRequest'
import { requestSourceRcpHop } from '../sourceRuntime/SourceRcpTransport'
import { comicZipPageFilename, copyComicZipPage, parseComicZipPage, readComicZipPage } from '../import/ComicZipPage'
import { sourceDnsTarget, sourceImageFallbackUrl } from '../sourceRuntime/SourceWebsitePolicy'
import { image } from '@kit.ImageKit'
import { SourceRequiredImageDecode, sourceRequiredImageDecode, SourceRequiredImageDecodeService,
  readSourceImageBytes } from './SourceRequiredImageDecode'
import { SourceTextOverlay } from './SourceTextOverlay'
import { SourceTextOverlayService } from './SourceTextOverlayService'
import { ReaderAvifDisplayService } from './ReaderAvifDisplayService'
import { configureSourceRequestPolicy, waitForSourceRequestSlot } from '../sourceRuntime/SourceRequestPolicy'
import { renderSourceTextPage } from './SourceTextPageRenderer'
import { SourceTextPage, sourceTextPage, SourceTextPageRequest } from './SourceTextPageDescriptor'
import { sourceRequestWithHostFeatures, sourceWorkRoute } from '../sourceRuntime/SourceHostFeatures'
import { sourceSettingsFingerprint } from '../sourceRuntime/SourceSettingsIdentity'
import { sourcePublicCoverHeaders } from './SourceModels'
import { ImageBannerService } from './ImageBannerService'
import { ImagePluginService, imagePluginPlans } from './ImagePluginService'
import { ImageRuleStore } from './ImageRuleStore'
import { ReaderPreferencesStore } from './ReaderPreferencesStore'
import { ImageProcessingHint, ImageRuleSnapshot, BannerFilterMode, imageBannerPlans, effectiveBannerFilter, canDiscoverSourceImageProcessing } from './ImageBannerRules'

import { url, util } from '@kit.ArkTS'
import { SourceRuntimeRegistryEntry } from '../sourceRuntime/SourceRuntimeRegistry'
import { SourceRuntimeCallResponse } from '../sourceRuntime/NativeSourceRuntime'
import { hasSourceChallengeHeader, newSourceRuntimeOperationGuardId,
  registerSourceRuntimeOperationGuard } from '../sourceRuntime/SourceRuntimeOperationGuard'
import { clearSourceRejectedRequest } from '../sourceRuntime/SourceRuntimeHttpTransport'
import { SourceRuntimeError } from './SourceRuntimeError'
import { loadSourceWebTokenRevision, sourceHttpIdentityJson, sourceWebTokenRevision } from '../sourceRuntime/SourceWebSessionStore'
import { sourceDnsOverride, sourceDnsBootstrapIp, requestSourceDnsHop, SourceDnsOverride,
  SourceDnsBootstrapScope } from '../sourceRuntime/SourceDnsBootstrapTransport'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { SourceBodyHost } from '../sourceRuntime/SourceBodyHost'
import { sourceWebPackageIdentity } from '../sourceRuntime/SourceWebSessionStore'
import { BackupRestoreActivity } from './BackupRestoreActivity'
import { common } from '@kit.AbilityKit'
import { http } from '@kit.NetworkKit'
import { preferences } from '@kit.ArkData'
import { BusinessError } from '@kit.BasicServicesKit'
import { fileIo as fs, fileUri } from '@kit.CoreFileKit'
import { ComicId, ComicSourceKind } from './ComicModels'
import type { Page } from './ComicModels'
import { ReaderSessionConfig } from './ReaderSessionStore'
import { sourceLibraryComicId } from './SourceLibraryComic'
import { ReaderCancellation, ReaderImageHeaderProbe, ReaderImagePixelSize, readerImagePixelSize } from '@reader-kit/core'
import {
  DEFAULT_REMOTE_IMAGE_CACHE_MAX_BYTES,
  RemoteImageCacheHeaders,
  RemoteImageCacheStats,
  RemoteImageCacheStore,
  RemoteImageDownloadProgress,
  ReaderCachedPageFiles,
  ReaderImageCacheSidecar,
  formatRemoteImageCacheSize,
} from './RemoteImageCacheStore'
import {
  OfflineDownloadedChapterStatus,
  OfflineDownloadStore,
  downloadedPageReference,
} from './OfflineDownloadStore'
import {
  KavitaServerRecord,
  KomgaServerRecord,
  OpdsServerRecord,
  RemoteServerStore,
  WebDavServerRecord,
} from './RemoteServerStore'
import { fetchSuwayomiImage, privateServerHeadersForRequest } from './CoverImageCacheService'
import { KomgaHeaders } from '../remote/KomgaClient'
import { privateLibraryHttpUrl } from '../remote/PrivateLibraryRequest'
import type { SuwayomiClient } from '../remote/SuwayomiClient'
import { normalizeKavitaBaseUrl } from '../remote/KavitaClient'
import { appSourceRuntimeRegistry } from '../sourceRuntime/SourceRuntimeAppRegistry'
import { SOURCE_IMAGE_PROCESSOR_KIND } from '../sourceRuntime/SourceRequiredImageDecodeDeclaration'
import { appSourceSettingsStore, SourceSettingsRecord } from '../sourceRuntime/SourceSettingsStore'
import { diagnoseSourceOperation } from '../sourceRuntime/SourceRuntimeRunner'
import { executeSourceRequestInWorker as executeReaderSourceImageRequestOperation, executeSourceCoverRequestInWorker,
  SourceWorkerPriority } from '../sourceRuntime/SourceRuntimeWorkerClient'
import { runSourceOperationFromValidatedBytesAsync } from '../sourceRuntime/SourceRuntimeService'
import { parsePdfPageUri, renderPdfPage } from '../import/PdfPageService'

export interface ReaderRemoteImageCachePreferences {
  maxBytes: number
  autoCleanEnabled: boolean
}

export interface ReaderRemoteImageCacheStats extends RemoteImageCacheStats {
}

function emptyReaderImageCacheStats(): ReaderRemoteImageCacheStats {
  return {
    totalBytes: 0,
    entryCount: 0,
  }
}

export const DEFAULT_READER_REMOTE_IMAGE_CACHE_PREFERENCES: ReaderRemoteImageCachePreferences = {
  maxBytes: DEFAULT_REMOTE_IMAGE_CACHE_MAX_BYTES,
  autoCleanEnabled: true,
}

export const READER_REMOTE_IMAGE_CACHE_MAX_BYTES_OPTIONS: number[] = [
  100 * 1024 * 1024,
  250 * 1024 * 1024,
  500 * 1024 * 1024,
  1024 * 1024 * 1024,
  2048 * 1024 * 1024,
]

const READER_REMOTE_IMAGE_CACHE_PREFERENCES_STORE_NAME: string = 'koma_reader_remote_image_cache_v1'
const READER_REMOTE_IMAGE_CACHE_MAX_BYTES_KEY: string = 'readerRemoteImageCache.maxBytes'
const READER_REMOTE_IMAGE_CACHE_AUTO_CLEAN_KEY: string = 'readerRemoteImageCache.autoCleanEnabled'

const cachePreferenceMutations: Map<string, Promise<void>> = new Map<string, Promise<void>>()

function mutateCachePreferences(
  key: string,
  operation: () => Promise<ReaderRemoteImageCachePreferences>,
): Promise<ReaderRemoteImageCachePreferences> {
  const previous = cachePreferenceMutations.get(key) ?? Promise.resolve()
  const next = previous.then(operation, operation)
  cachePreferenceMutations.set(key, next.then((): void => {}, (): void => {}))
  return next
}

export class ReaderRemoteImageCachePreferencesStore {
  private context: common.UIAbilityContext

  constructor(context: common.UIAbilityContext) {
    this.context = context
  }

  load(): Promise<ReaderRemoteImageCachePreferences> {
    return mutateCachePreferences(this.context.filesDir, () => this.loadCurrent())
  }

  /** @throws 缓存偏好读取失败时向设置加载或保存调用方传播。 */
  private async loadCurrent(): Promise<ReaderRemoteImageCachePreferences> {
    const store = await this.preferences()
    const maxBytes = await store.get(
      READER_REMOTE_IMAGE_CACHE_MAX_BYTES_KEY,
      DEFAULT_READER_REMOTE_IMAGE_CACHE_PREFERENCES.maxBytes,
    ) as number
    const autoCleanEnabled = await store.get(
      READER_REMOTE_IMAGE_CACHE_AUTO_CLEAN_KEY,
      DEFAULT_READER_REMOTE_IMAGE_CACHE_PREFERENCES.autoCleanEnabled,
    ) as boolean
    return {
      maxBytes: Number.isFinite(maxBytes) && maxBytes > 0 ? maxBytes : DEFAULT_READER_REMOTE_IMAGE_CACHE_PREFERENCES.maxBytes,
      autoCleanEnabled: typeof autoCleanEnabled === 'boolean' ? autoCleanEnabled : DEFAULT_READER_REMOTE_IMAGE_CACHE_PREFERENCES.autoCleanEnabled,
    }
  }

  saveMaxBytes(maxBytes: number): Promise<ReaderRemoteImageCachePreferences> {
    return this.saveField(READER_REMOTE_IMAGE_CACHE_MAX_BYTES_KEY,
      Number.isFinite(maxBytes) && maxBytes > 0 ? maxBytes : DEFAULT_READER_REMOTE_IMAGE_CACHE_PREFERENCES.maxBytes)
  }

  saveAutoCleanEnabled(enabled: boolean): Promise<ReaderRemoteImageCachePreferences> {
    return this.saveField(READER_REMOTE_IMAGE_CACHE_AUTO_CLEAN_KEY, enabled)
  }

  private saveField(key: string, value: number | boolean): Promise<ReaderRemoteImageCachePreferences> {
    return BackupRestoreActivity.runWrite(() => mutateCachePreferences(this.context.filesDir, async (): Promise<ReaderRemoteImageCachePreferences> => {
      const current = await this.loadCurrent()
      const store = await this.preferences()
      const previous = key === READER_REMOTE_IMAGE_CACHE_MAX_BYTES_KEY ? current.maxBytes : current.autoCleanEnabled
      try {
        await store.put(key, value)
        await store.flush()
      } catch (_error) {
        // A failed disk flush must not leave the Preferences instance ahead of disk.
        await store.put(key, previous)
        throw new Error('reader_remote_image_cache_preferences_save_failed')
      }
      const next: ReaderRemoteImageCachePreferences = {
        maxBytes: key === READER_REMOTE_IMAGE_CACHE_MAX_BYTES_KEY ? value as number : current.maxBytes,
        autoCleanEnabled: key === READER_REMOTE_IMAGE_CACHE_AUTO_CLEAN_KEY ? value as boolean : current.autoCleanEnabled,
      }
      configureReaderRemoteImageCache(this.context.cacheDir, next.maxBytes, next.autoCleanEnabled)
      return next
    }))
  }

  /** @throws 缓存偏好存储打开失败时向读取或保存流程传播。 */
  private async preferences(): Promise<preferences.Preferences> {
    return preferences.getPreferences(this.context, READER_REMOTE_IMAGE_CACHE_PREFERENCES_STORE_NAME)
  }
}

let readerImageCacheStore: RemoteImageCacheStore | null = null
let readerImageCacheMaxBytes: number = DEFAULT_READER_REMOTE_IMAGE_CACHE_PREFERENCES.maxBytes
let readerImageCacheAutoCleanEnabled: boolean = DEFAULT_READER_REMOTE_IMAGE_CACHE_PREFERENCES.autoCleanEnabled

/** Restore cache policy before consumers. Cache operations wait for the worker index as needed. */
export async function restoreReaderRemoteImageCache(context: common.UIAbilityContext): Promise<void> {
  let saved: ReaderRemoteImageCachePreferences = {
    maxBytes: DEFAULT_READER_REMOTE_IMAGE_CACHE_PREFERENCES.maxBytes,
    autoCleanEnabled: false,
  }
  try {
    saved = await new ReaderRemoteImageCachePreferencesStore(context).load()
  } catch (_error) {
    // Do not authorize cleanup under a guessed preference or block the App.
    DiagnosticLogger.warn('reader_page_source_adapter', 'preferences_restore_failed', '[ReaderCache] step=preferences_restore_failed cleanup=false')
  }
  try {
    configureReaderRemoteImageCache(context.cacheDir, saved.maxBytes, saved.autoCleanEnabled)
    console.info(`[ReaderCache] step=startup_policy_ready maxBytes=${saved.maxBytes} autoClean=${saved.autoCleanEnabled}`)
  } catch (_error) {
    DiagnosticLogger.warn('reader_page_source_adapter', 'cache_unavailable', '[ReaderCache] step=cache_unavailable')
  }
}

export function configureReaderRemoteImageCache(
  cacheDir: string,
  maxBytes?: number,
  autoCleanEnabled?: boolean,
): void {
  if (maxBytes !== undefined && maxBytes > 0) {
    readerImageCacheMaxBytes = maxBytes
  }
  if (autoCleanEnabled !== undefined) {
    readerImageCacheAutoCleanEnabled = autoCleanEnabled
  }
  if (cacheDir.trim().length === 0) {
    return
  }
  if (readerImageCacheStore === null) {
    // Source-backed shelf covers share this cache with the reader. Start the
    // restore here so a large page index cannot take over the UI thread at launch.
    const cache = new RemoteImageCacheStore(cacheDir, undefined, false, true)
    readerImageCacheStore = cache
    void cache.waitForManifest().then((): void => {
      // Preferences can change while the worker is running. Only the current
      // policy may schedule cleanup once the restored byte count is available.
      if (readerImageCacheAutoCleanEnabled) cache.maintainIfOver(readerImageCacheMaxBytes)
    }, (): void => {
      DiagnosticLogger.warn('reader_page_source_adapter', 'cache_unavailable', '[ReaderCache] step=cache_unavailable')
    })
    return
  }
  if (readerImageCacheAutoCleanEnabled) {
    readerImageCacheStore.maintainIfOver(readerImageCacheMaxBytes)
  }
}

/** Bound cache directory maintenance and manifest writes to reader
 * interaction idle periods. The cache gate resumes on its own longer settle;
 * callers resuming only the GPU path pass skipCacheGate. */
export function setReaderImageCacheEvictionPaused(paused: boolean, skipCacheGate: boolean = false): void {
  readerImageCacheStore?.setEvictionPaused(paused)
  if (!skipCacheGate) readerImageCacheStore?.setManifestWritePaused(paused)
}

async function maintainReaderImageCacheAfterWrite(path: string, original?: string): Promise<void> {
  if (readerImageCacheStore === null || !readerImageCacheAutoCleanEnabled) return
  // Keep the just-returned image available even when one image alone exceeds the limit.
  readerImageCacheStore.maintainIfOver(readerImageCacheMaxBytes, original === undefined ? path : [path, original])
}

/** Display compatibility is separate from the source, export and offline paths. */
export async function prepareReaderDisplayImage(path: string, forceReload: boolean): Promise<string> {
  if (readerImageCacheStore === null) return path
  return ReaderAvifDisplayService.prepare(path, readerImageCacheStore,
    (displayPath: string): Promise<void> => maintainReaderImageCacheAfterWrite(displayPath, path), forceReload)
}

export function getReaderRemoteImageCacheStats(): Promise<ReaderRemoteImageCacheStats> {
  if (readerImageCacheStore === null) {
    return Promise.resolve(emptyReaderImageCacheStats())
  }
  return readerImageCacheStore.stats()
}

export function clearReaderRemoteImageCache(): Promise<ReaderRemoteImageCacheStats> {
  if (readerImageCacheStore === null) {
    return Promise.resolve(emptyReaderImageCacheStats())
  }
  return readerImageCacheStore.clear().then(() => {
    return readerImageCacheStore?.stats() ?? emptyReaderImageCacheStats()
  })
}

export async function invalidateReaderRemoteImageCachePath(path: string): Promise<boolean> {
  if (readerImageCacheStore === null) return false
  return readerImageCacheStore.invalidatePath(path)
}

export function formatReaderRemoteImageCacheSize(totalBytes: number): string {
  return formatRemoteImageCacheSize(totalBytes)
}


class ResolvedReaderImageHeaders {
  urlPrefix: string
  headers: KomgaHeaders | null
  kavitaImageApiKey?: string

  constructor(urlPrefix: string, headers: KomgaHeaders | null, kavitaImageApiKey?: string) {
    this.urlPrefix = urlPrefix
    this.headers = headers
    this.kavitaImageApiKey = kavitaImageApiKey
  }
}

function httpHeadersForReaderRequest(headers?: RemoteImageCacheHeaders): Object {
  return headers === undefined ? new EmptyHttpHeader() : headers as Object
}

class EmptyHttpHeader {
}

export interface ReaderBannerPresentation { snapshot: ImageRuleSnapshot; policy: BannerFilterMode }

interface ReaderRemoteIdentity {
  pageId?: string
  sourceKind?: ComicSourceKind
  remoteServerId?: string
  sourceRuntimeId?: string
}

class ReaderRemoteRequest {
  readonly url: string
  readonly requestUrl: string
  readonly headers?: RemoteImageCacheHeaders
  readonly suwayomi?: SuwayomiClient

  constructor(url: string, requestUrl: string, headers?: RemoteImageCacheHeaders, suwayomi?: SuwayomiClient) {
    this.url = url
    this.requestUrl = requestUrl
    this.headers = headers
    this.suwayomi = suwayomi
  }

  /** @throws 远程会话或图片请求失败时交由阅读或下载入口处理。 */
  fetch(load: (headers?: RemoteImageCacheHeaders) => Promise<ArrayBuffer>): Promise<ArrayBuffer> {
    return this.suwayomi ? fetchSuwayomiImage(this.suwayomi, this.requestUrl, load) : load(this.headers)
  }
}

/** @throws 地址或身份校验失败时由阅读器提供重试，下载任务不得写入错误页。 */
async function resolveReaderRemoteRequest(
  uri: string,
  identity?: ReaderRemoteIdentity,
  context?: common.UIAbilityContext,
): Promise<ReaderRemoteRequest> {
  const kind = identity?.sourceKind
  const privateSource = kind === ComicSourceKind.KOMGA_REMOTE || kind === ComicSourceKind.KAVITA_REMOTE ||
    kind === ComicSourceKind.SUWAYOMI_REMOTE ||
    kind === ComicSourceKind.OPDS_REMOTE || kind === ComicSourceKind.WEBDAV_REMOTE
  if (!privateSource) return new ReaderRemoteRequest(uri, uri)
  if (context === undefined || identity === undefined || !identity.remoteServerId?.trim()) {
    throw new Error('reader_remote_server_identity_missing')
  }
  const suwayomi = kind === ComicSourceKind.SUWAYOMI_REMOTE ?
    await new RemoteServerStore(context).suwayomiClient(identity.remoteServerId) : undefined
  const resolved = suwayomi ? new ResolvedReaderImageHeaders(suwayomi.baseUrl, await suwayomi.imageHeaders()) :
    await resolveServerImageHeaders(context, identity)
  if (resolved.headers === null) throw new Error('reader_remote_server_unavailable')
  const prefix = resolved.urlPrefix.endsWith('/') ? resolved.urlPrefix : `${resolved.urlPrefix}/`
  const url = isRemoteHttpUrl(uri) ? uri : `${prefix}${uri.replace(/^\/+/, '')}`
  const headers = privateServerHeadersForRequest(uri, resolved.urlPrefix, resolved.headers)
  if (suwayomi) {
    // A chapter's positional URL can be reused when the source adds a release.
    // Include its immutable page key in the cache, never in the HTTP request.
    if (!url.startsWith(prefix) || !/^api\/v1\/manga\/[1-9]\d*\/chapter\/\d+\/page\/\d+$/.test(url.slice(prefix.length))) {
      throw new Error('reader_remote_server_unavailable')
    }
    return new ReaderRemoteRequest(url + '#' + (identity.pageId ?? identity.remoteServerId), url, headers, suwayomi)
  }
  const imagePrefix = `${normalizeKavitaBaseUrl(resolved.urlPrefix)}/api/Reader/image?`
  const requestUrl = resolved.kavitaImageApiKey !== undefined && url.startsWith(imagePrefix)
    ? `${url}&apiKey=${encodeURIComponent(resolved.kavitaImageApiKey)}` : url
  return new ReaderRemoteRequest(url, requestUrl, headers)
}

/** @throws 服务器身份或凭据失效时阻止图片请求并交由阅读、下载入口处理。 */
function resolveServerImageHeaders(
  context: common.UIAbilityContext,
  comic: ReaderRemoteIdentity,
): Promise<ResolvedReaderImageHeaders> {
  const store = new RemoteServerStore(context)
  if (comic.sourceKind === ComicSourceKind.KOMGA_REMOTE) {
    return store.loadKomga().then((record: KomgaServerRecord | undefined): ResolvedReaderImageHeaders => {
      if (record === undefined || comic.remoteServerId !== record.server.id) {
        return new ResolvedReaderImageHeaders('', null)
      }
      return new ResolvedReaderImageHeaders(privateLibraryHttpUrl(record.server.baseUrl), store.getKomgaImageHeaders(record))
    })
  }
  if (comic.sourceKind === ComicSourceKind.KAVITA_REMOTE) {
    return store.loadKavita().then((record: KavitaServerRecord | undefined): ResolvedReaderImageHeaders => {
      if (record === undefined || comic.remoteServerId !== record.server.id) {
        return new ResolvedReaderImageHeaders('', null)
      }
      return new ResolvedReaderImageHeaders(privateLibraryHttpUrl(record.server.baseUrl), store.getKavitaImageHeaders(record), record.credential.apiKey)
    })
  }
  if (comic.sourceKind === ComicSourceKind.WEBDAV_REMOTE) {
    return store.loadWebDav().then((record: WebDavServerRecord | undefined): ResolvedReaderImageHeaders => {
      if (record === undefined || comic.remoteServerId !== record.server.id) {
        return new ResolvedReaderImageHeaders('', null)
      }
      return new ResolvedReaderImageHeaders(privateLibraryHttpUrl(record.server.baseUrl), store.getWebDavImageHeaders(record))
    })
  }
  if (comic.sourceKind === ComicSourceKind.OPDS_REMOTE) {
    return store.loadOpds().then((record: OpdsServerRecord | undefined): ResolvedReaderImageHeaders => {
      if (record === undefined || comic.remoteServerId !== record.server.id) {
        return new ResolvedReaderImageHeaders('', null)
      }
      return new ResolvedReaderImageHeaders(privateLibraryHttpUrl(record.server.rootUrl), store.getOpdsImageHeaders(record))
    })
  }
  return Promise.resolve(new ResolvedReaderImageHeaders('', null))
}

function isRemoteHttpUrl(uri: string): boolean {
  const normalized = uri.toLocaleLowerCase()
  return normalized.startsWith('http://') || normalized.startsWith('https://')
}

function isLocalFileUri(uri: string): boolean {
  const normalized = uri.toLocaleLowerCase()
  return normalized.startsWith('file://') || normalized.startsWith('mock://')
}

function readerImageDiagnosticTarget(value: string): string {
  try {
    const parsed = new url.URL(value)
    const path = parsed.pathname.length > 160 ? parsed.pathname.slice(0, 160) + '...' : parsed.pathname
    return 'host=' + parsed.hostname + ' path=' + (path.length > 0 ? path : '/')
  } catch (_error) {
    return 'host=invalid'
  }
}

function readerImageHeaderNames(headers?: RemoteImageCacheHeaders): string {
  if (headers === undefined) return 'none'
  const names = Object.keys(headers).map((name: string): string => name.toLocaleLowerCase()).sort()
  return names.length > 0 ? names.join(',') : 'none'
}

function readerImageTicketBytes(headers?: RemoteImageCacheHeaders): number {
  if (headers === undefined) return 0
  const key = Object.keys(headers).find((name: string): boolean => name.toLocaleLowerCase() === 'x-image-ticket')
  return key === undefined ? 0 : headers[key].length
}

/** @throws DNS 解析或图片下载失败时向阅读图片请求传播。 */
async function downloadDnsOverrideImage(fullUrl: string, extraHeaders: RemoteImageCacheHeaders | undefined,
  sourceId: string, hint: SourceDnsOverride, responseErrors?: SourceImageResponseErrors,
  progress?: ReaderImageProgressObserver, isCurrent?: () => boolean,
  cancellation?: ReaderCancellation): Promise<ArrayBuffer> {
  const entry = appSourceRuntimeRegistry.lookup(sourceId).entry
  const policy = entry?.websitePolicy?.dnsBootstrap
  if (entry === undefined || policy === undefined || !entry.enabled) throw new Error('reader_source_image_request_rejected')
  const identity = JSON.parse(sourceHttpIdentityJson(entry)) as Record<string, string>
  const revision = appSourceSettingsStore.revisionForSource(sourceId)
  const scope: SourceDnsBootstrapScope = { policy, packageIdentity: identity['packageIdentity'], current: (): boolean =>
    !cancellation?.isCancelled() && (isCurrent?.() ?? true) && appSourceRuntimeRegistry.lookup(sourceId).entry === entry && entry.enabled &&
    appSourceSettingsStore.revisionForSource(sourceId) === revision }
  let target = fullUrl
  const started = Date.now()
  for (let redirects = 0; ; redirects += 1) {
    await waitForSourceRequestSlot(entry.requestLimits, target, scope.current, extraHeaders)
    if (!scope.current()) throw new Error('reader_source_image_request_rejected')
    const matching = sourceDnsTarget(policy, target)
    if (redirects === 0 && !matching) throw new Error('reader_source_image_request_invalid')
    const dnsRemaining = 60000 - (Date.now() - started)
    if (dnsRemaining <= 0) throw new Error('reader_remote_image_fetch_failed_2300028')
    const ip = matching ? await sourceDnsBootstrapIp(target, hint, scope, dnsRemaining) : undefined
    const headers: Record<string, string> = {}
    const sourceHeaderValues: RemoteImageCacheHeaders = extraHeaders ?? {}
    Object.keys(sourceHeaderValues).forEach((name: string): void => {
      if (new url.URL(target).origin === new url.URL(fullUrl).origin || name.toLowerCase() !== 'authorization') {
        headers[name] = sourceHeaderValues[name]
      }
    })
    const remaining = 60000 - (Date.now() - started)
    if (remaining <= 0) throw new Error('reader_remote_image_fetch_failed_2300028')
    const response = await requestSourceDnsHop(target, 'GET', headers, '', remaining, scope.current, ip,
      128 * 1024 * 1024, progress?.report)
    if ([301, 302, 303, 307, 308].includes(response.status)) {
      const fields = response.headers as Record<string, Object>
      const key = Object.keys(fields).find((name: string): boolean => name.toLowerCase() === 'location')
      const location = key === undefined ? undefined : fields[key]
      if (typeof location !== 'string' || redirects >= 20) throw new Error('reader_remote_image_redirect_failed')
      progress?.reset()
      target = new url.URL(location, target).toString()
      continue
    }
    if (response.status !== 200) {
      throw sourceImageResponseError(response.status, responseErrors,
        isCurrent !== undefined && hasSourceChallengeHeader(response.headers))
    }
    return response.bytes
  }
}

const READER_IMAGE_READ_TIMEOUT_MS: number = 60000
const READER_IMAGE_CONNECT_TIMEOUT_MS: number = 10000
const LARGE_READER_IMAGE_READ_TIMEOUT_MS: number = 90000
const DOWNLOAD_IMAGE_RETRY_DELAY_MS: number[] = [300, 800, 1500]
const COVER_IMAGE_READ_TIMEOUT_MS: number = 15000
const COVER_IMAGE_CONNECT_TIMEOUT_MS: number = 10000
const NETWORKKIT_DEFAULT_BUFFER_BYTES: number = 50 * 1024 * 1024
const READER_PAGE_IMAGE_BUFFER_BYTES: number = 64 * 1024 * 1024
const READER_IMAGE_PROGRESS_INTERVAL_MS: number = 50

interface ReaderImageResponse { status: number; bytes: ArrayBuffer }

interface ReaderImageProgressObserver {
  report: RemoteImageDownloadProgress
  reset: () => void
  complete: () => void
  close: () => void
}

function observeReaderImageProgress(receive: RemoteImageDownloadProgress): ReaderImageProgressObserver {
  let lastPercent = -1
  let lastTotal = 0
  let lastUpdate = 0
  let pendingLoaded = 0
  let timer = -1
  let closed = false
  const cancelPending = (): void => {
    if (timer >= 0) clearTimeout(timer)
    timer = -1
  }
  const publish = (loaded: number, total: number, percent: number): void => {
    lastPercent = percent
    lastTotal = total
    lastUpdate = Date.now()
    receive(loaded, total)
  }
  const report = (loaded: number, total: number): void => {
    if (closed || !Number.isSafeInteger(loaded) || !Number.isSafeInteger(total) || loaded < 0 || loaded >= total) return
    const percent = Math.round(100 * loaded / total)
    if (percent >= 100 || (total === lastTotal && percent <= lastPercent)) return
    if (total === lastTotal && lastPercent > 0 && percent > 0) {
      const remaining = READER_IMAGE_PROGRESS_INTERVAL_MS - (Date.now() - lastUpdate)
      if (remaining > 0) {
        // A pause in the receive callbacks must still publish the latest bytes.
        pendingLoaded = timer < 0 ? loaded : Math.max(pendingLoaded, loaded)
        if (timer < 0) {
          timer = setTimeout((): void => {
            timer = -1
            publish(pendingLoaded, total, Math.round(100 * pendingLoaded / total))
          }, Math.min(remaining, READER_IMAGE_PROGRESS_INTERVAL_MS))
        }
        return
      }
    }
    cancelPending()
    publish(loaded, total, percent)
  }
  return {
    report,
    reset: (): void => {
      cancelPending()
      if (lastPercent > 0) receive(0, lastTotal)
      lastPercent = -1
      lastTotal = 0
    },
    complete: (): void => {
      cancelPending()
      // Let the shared placeholder switch from byte progress to image preparation
      // as soon as the transfer completes.
      if (!closed && lastTotal > 0 && lastPercent < 100) publish(lastTotal, lastTotal, 100)
    },
    close: (): void => { closed = true; cancelPending() },
  }
}

interface ReaderImageResponseLength { declared: number; stream: number }

function readerImageResponseLength(headers: Object): ReaderImageResponseLength {
  const fields = headers as Record<string, string>
  let declared = -1
  let identity = true
  for (const key of Object.keys(fields)) {
    const name = key.toLowerCase()
    const value = String(fields[key]).trim()
    if (name === 'content-length' && /^\d+$/.test(value)) {
      const length = Number(value)
      if (Number.isSafeInteger(length)) declared = length
    } else if ((name === 'content-encoding' || name === 'transfer-encoding') && value.toLowerCase() !== 'identity') {
      identity = false
    }
  }
  // Encoded or chunked responses may expose a different byte unit in the
  // body callback. Their progress stays with NetworkKit's paired counters.
  return { declared, stream: identity && declared > 0 ? declared : 0 }
}

/** @throws 流请求失败或超过响应上限时向图片请求流程传播。 */
async function requestReaderImageStream(request: http.HttpRequest, target: string, options: http.HttpRequestOptions,
  onChunk: (chunk: ArrayBuffer) => void, progress: RemoteImageDownloadProgress,
  streamTotal: () => number): Promise<ReaderImageResponse> {
  const chunks: ArrayBuffer[] = []
  let length = 0
  let exceededLimit = false
  let resolveEnd: () => void = (): void => {}
  let rejectLimit: (error: Error) => void = (_error: Error): void => {}
  const ended = new Promise<void>((resolve) => { resolveEnd = resolve })
  const limit = new Promise<ReaderImageResponse>((_resolve, reject) => { rejectLimit = reject })
  request.on('dataReceive', (chunk: ArrayBuffer): void => {
    if (exceededLimit) return
    // NetStack's streaming limit applies to one chunk. Keep the reader's
    // whole-response memory bound before retaining any part of an oversized body.
    if (length + chunk.byteLength > READER_PAGE_IMAGE_BUFFER_BYTES) {
      exceededLimit = true
      rejectLimit(new Error('reader_remote_image_response_too_large'))
      return
    }
    chunks.push(chunk)
    length += chunk.byteLength
    const total = streamTotal()
    if (total > 0) progress(length, total)
    onChunk(chunk)
  })
  request.on('dataEnd', resolveEnd)
  request.on('dataReceiveProgress', (value: http.DataReceiveProgressInfo): void => {
    if (!exceededLimit && value !== undefined && streamTotal() <= 0) progress(value.receiveSize, value.totalSize)
  })
  const result = request.requestInStream(target, options).then(async (status: number): Promise<ReaderImageResponse> => {
    if (status !== 200) return { status, bytes: new ArrayBuffer(0) }
    await ended
    if (chunks.length === 1) return { status, bytes: chunks[0] }
    const body = new Uint8Array(length)
    let offset = 0
    for (const chunk of chunks) {
      body.set(new Uint8Array(chunk), offset)
      offset += chunk.byteLength
    }
    return { status, bytes: body.buffer as ArrayBuffer }
  })
  return Promise.race([result, limit])
}

type SourceImageResponseErrors = Record<string, string>

function parseSourceImageResponseErrors(value: Object | undefined): SourceImageResponseErrors | undefined {
  if (value === undefined || value === null || typeof value !== 'object' || Array.isArray(value)) return undefined
  const record = value as Record<string, Object>
  const result: SourceImageResponseErrors = {}
  for (const status of ['401', '402', '403', '429']) {
    const code = record[status]
    if ((status === '401' && code === 'auth_required') ||
      (status === '403' && code === 'permission_denied') ||
      (status === '429' && code === 'rate_limited') ||
      (status !== '401' && code === 'image_quota_exhausted')) {
      result[status] = code as string
    }
  }
  return Object.keys(result).length > 0 ? result : undefined
}

function sourceImageResponseError(status: number, rules?: SourceImageResponseErrors, challenge: boolean = false): Error {
  const code = challenge ? 'challenge_required' : rules?.[String(status)]
  if (code !== undefined) {
    const details: Record<string, Object | string | number | boolean | null> = {}
    details['code'] = code
    details['status'] = status
    const response: SourceRuntimeCallResponse = { ok: false, error: details }
    return new SourceRuntimeError(response)
  }
  return new Error(`reader_remote_image_http_${status}`)
}

function recoverableDownloadImageFailure(error: Error): boolean {
  // Keep this policy aligned with the foreground reader's automatic page retry:
  // transport/HTTP congestion retries, while auth, TLS, decode and 4xx stay final.
  return [2300006, 2300007, 2300018, 2300028, 2300052, 2300055, 2300056, 2300999]
    .some((code: number): boolean => error.message === `reader_remote_image_fetch_failed_${code}`) ||
    [408, 429, 500, 502, 503, 504]
      .some((status: number): boolean => error.message === `reader_remote_image_http_${status}`)
}

/** Only wrap reads. The chapter owner still waits for any file writes it started. */
async function waitForCancellableImageRead<T>(pending: Promise<T>, cancellation?: ReaderCancellation): Promise<T> {
  if (cancellation === undefined) return await pending
  let detach: (() => void) | undefined
  try {
    return await new Promise<T>((resolve, reject) => {
      detach = cancellation.onCancel((): void => { reject(new Error('reader_request_cancelled')) })
      pending.then(resolve, reject)
    })
  } finally {
    detach?.()
  }
}

async function downloadReaderRemoteBytesWithRetry(url: string, headers?: RemoteImageCacheHeaders, sourceId: string = '',
  dnsOverride?: SourceDnsOverride, responseErrors?: SourceImageResponseErrors,
  cancellation?: ReaderCancellation, sameServerOnly: boolean = false): Promise<ArrayBuffer> {
  let attempt = 0
  while (true) {
    try {
      return await downloadReaderRemoteBytes(url, headers, sourceId, dnsOverride, true, responseErrors,
        false, undefined, true, undefined, undefined, undefined, cancellation, sameServerOnly)
    } catch (error) {
      cancellation?.check()
      if (attempt >= DOWNLOAD_IMAGE_RETRY_DELAY_MS.length || !recoverableDownloadImageFailure(error as Error)) {
        throw error as Error
      }
      const delayMs = DOWNLOAD_IMAGE_RETRY_DELAY_MS[attempt]
      attempt += 1
      DiagnosticLogger.info('reader_image', 'download_retry',
        `attempt=${attempt}/${DOWNLOAD_IMAGE_RETRY_DELAY_MS.length} delay=${delayMs} reason=${(error as Error).message}`)
      await new Promise<void>((resolve: () => void): void => { setTimeout((): void => { resolve() }, delayMs) })
    }
  }
}

/** @throws 网络请求或图片读取失败时向缓存或下载流程传播。 */
async function downloadReaderRemoteBytes(url: string, extraHeaders?: RemoteImageCacheHeaders, sourceId: string = '',
  dnsOverride?: SourceDnsOverride, chapterImage: boolean = false, responseErrors?: SourceImageResponseErrors,
  coverImage: boolean = false, onSize?: (width: number, height: number) => void,
  allowHostFallback: boolean = true, onProgress?: RemoteImageDownloadProgress,
  onHeaderMeasured?: () => void, isCurrent?: () => boolean, cancellation?: ReaderCancellation,
  sameServerOnly: boolean = false): Promise<ArrayBuffer> {
  cancellation?.check()
  if (isCurrent?.() === false) throw new Error('source_request_cancelled')
  const installedSource = appSourceRuntimeRegistry.lookup(sourceId).entry
  if (installedSource?.packageManifestUnavailable === true) {
    throw new SourceRuntimeError({ ok: false, reasonCode: 'source_manifest_unavailable' })
  }
  const queryFallbackDeclared = chapterImage && (installedSource?.websitePolicy?.imageQueryFallbacks?.length ?? 0) > 0
  const progress = onProgress === undefined ? undefined : observeReaderImageProgress(onProgress)
  if (dnsOverride !== undefined) {
    try {
      const bytes = await downloadDnsOverrideImage(url, extraHeaders, sourceId, dnsOverride,
        chapterImage ? responseErrors : undefined, progress, isCurrent, cancellation)
      progress?.complete()
      return bytes
    } finally {
      progress?.close()
    }
  }
  const requestCurrent = cancellation === undefined ? isCurrent :
    (): boolean => !cancellation.isCancelled() && (isCurrent?.() ?? true)
  await waitForSourceRequestSlot(installedSource?.requestLimits, url, requestCurrent, extraHeaders)
  cancellation?.check()
  if (isCurrent?.() === false) throw new Error('source_request_cancelled')
  const readTimeout = chapterImage ? LARGE_READER_IMAGE_READ_TIMEOUT_MS :
    (coverImage ? COVER_IMAGE_READ_TIMEOUT_MS : READER_IMAGE_READ_TIMEOUT_MS)
  const connectTimeout = coverImage ? COVER_IMAGE_CONNECT_TIMEOUT_MS : READER_IMAGE_CONNECT_TIMEOUT_MS
  const trace = DiagnosticLogger.begin('reader_image', 'request', 'connectTimeoutMs=' + connectTimeout + ' readTimeoutMs=' + readTimeout)
  const diagnosticStartedAt = Date.now()
  // Private hosts, paths, credential metadata and network exception text
  // are not suitable for public device logs or exported diagnostics.
  const diagnosticTarget = sameServerOnly ? 'library=suwayomi' : readerImageDiagnosticTarget(url)
  trace.info('request_target', sameServerOnly ? diagnosticTarget : diagnosticTarget + ' source=' + sourceId + ' chapterImage=' + chapterImage +
    ' headerNames=' + readerImageHeaderNames(extraHeaders) + ' ticketBytes=' + readerImageTicketBytes(extraHeaders))
  const httpRequest = http.createHttp()
  const headerProbe = onSize === undefined ? undefined : new ReaderImageHeaderProbe()
  const probeSize = (data: ArrayBuffer): void => {
    if (headerProbe === undefined || onSize === undefined || headerProbe.done()) return
    const size = headerProbe.push(data)
    if (size === undefined) return
    const notify = onSize
    setTimeout((): void => { notify(size.width, size.height) }, 0)
    DiagnosticLogger.info('reader_image_size', 'resolved',
      'width=' + size.width + ' height=' + size.height + ' chunkBytes=' + data.byteLength)
  }
  try {
    if (progress === undefined && headerProbe !== undefined) httpRequest.on('dataReceive', probeSize)
  } catch (_error) {}
  let responseStarted: boolean = false
  let declaredBytes: number = -1
  let streamBytes: number = 0
  let normalDeadline: number = -1
  let challengeResponse: boolean = false
  let challengeHeader: boolean = false
  let retryAfterHeader: boolean = false
  try {
    httpRequest.on('headersReceive', (headers: Object) => {
      challengeHeader = (isCurrent !== undefined || queryFallbackDeclared) && hasSourceChallengeHeader(headers)
      challengeResponse = isCurrent !== undefined && challengeHeader
      if (responseStarted) progress?.reset()
      responseStarted = true
      declaredBytes = -1
      streamBytes = 0
      try {
        retryAfterHeader = queryFallbackDeclared &&
          Object.keys(headers).some((name: string): boolean => name.toLowerCase() === 'retry-after')
        const length = readerImageResponseLength(headers)
        declaredBytes = length.declared
        streamBytes = length.stream
      } catch (_error) {
        // A malformed diagnostic header must not affect the image request.
      }
      if (streamBytes > 0) progress?.report(0, streamBytes)
      trace.info('response', 'declaredBytes=' + declaredBytes)
    })
  } catch (error) {
    // Diagnostics registration must never prevent the original request.
    trace.warn('response_observer_unavailable', DiagnosticLogger.errorSummary(error as Error))
  }
  try {
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.GET,
      expectDataType: http.HttpDataType.ARRAY_BUFFER,
      usingCache: false,
      // The API provides same-server paths. Do not forward a login cookie
      // or bearer token if a proxy redirects one to a different host.
      usingProtocol: sameServerOnly ? http.HttpProtocol.HTTP1_1 : undefined,
      maxRedirects: sameServerOnly ? 0 : undefined,
      header: httpHeadersForReaderRequest(extraHeaders),
      readTimeout,
      connectTimeout,
    }
    if (chapterImage) options.maxLimit = READER_PAGE_IMAGE_BUFFER_BYTES
    // NetworkKit only emits byte counts for streaming requests. Limit the
    // switch to reader image requests that publish progress (including preloads).
    const ordinary = (): Promise<ReaderImageResponse> => progress === undefined
      ? httpRequest.request(url, options).then((response: http.HttpResponse): ReaderImageResponse => {
        return { status: response.responseCode, bytes: response.result as ArrayBuffer }
      })
      : requestReaderImageStream(httpRequest, url, options, probeSize, progress.report, () => streamBytes)
    const pending = sameServerOnly ? withLocalNameFallback<ReaderImageResponse>(url, ordinary,
      async (ip: string): Promise<ReaderImageResponse> => {
        const response = await requestSourceRcpHop(url, 'GET', extraHeaders ?? {}, '', readTimeout,
          requestCurrent ?? ((): boolean => true), {
            ip, preferHttp11: true, maxBytes: chapterImage ? READER_PAGE_IMAGE_BUFFER_BYTES : NETWORKKIT_DEFAULT_BUFFER_BYTES,
            onProgress: (loaded: number, total: number): void => {
              if (total > 0) {
                declaredBytes = total
                progress?.report(loaded, total)
              }
            },
          })
        if (response.status === 200) probeSize(response.bytes)
        return { status: response.status, bytes: response.bytes }
      }) : ordinary()
    // Give a site-declared large chapter image extra time on the same GET.
    // Covers, ordinary responses and missing/malformed lengths retain the
    // existing deadline. A timeout leaves no partial file in the image cache.
    const bounded = chapterImage ? new Promise<ReaderImageResponse>((resolve, reject) => {
      normalDeadline = setTimeout((): void => {
        if (declaredBytes <= NETWORKKIT_DEFAULT_BUFFER_BYTES) {
          reject(new Error('reader_remote_image_deadline'))
        } else if (progress !== undefined) {
          // A streaming status may arrive before dataEnd. Bound the entire body.
          normalDeadline = setTimeout((): void => { reject(new Error('reader_remote_image_deadline')) },
            LARGE_READER_IMAGE_READ_TIMEOUT_MS - READER_IMAGE_READ_TIMEOUT_MS)
        }
      }, READER_IMAGE_READ_TIMEOUT_MS)
      pending.then(resolve, reject)
    }) : pending
    // Reject first so the request's finally releases the native handle even
    // when no data or native completion callback arrives.
    const response = cancellation === undefined ? await bounded : await waitForCancellableImageRead(bounded, cancellation)
    cancellation?.check()
    if (response.status !== 200) {
      // This is another representation of the same page chosen by the source.
      // A permission/quota result or an explicit cooldown still owns the failure.
      const allowQueryFallback = queryFallbackDeclared && !challengeHeader && !retryAfterHeader &&
        responseErrors?.[String(response.status)] === undefined
      const fallbackUrl = allowHostFallback
        ? sourceImageFallbackUrl(installedSource?.websitePolicy, url, response.status, allowQueryFallback) : undefined
      if (fallbackUrl !== undefined) {
        const detail = 'status=' + response.status + ' retry=alternate-url'
        DiagnosticLogger.info('reader_image', 'fallback', detail)
        trace.finish('fallback', detail)
        progress?.reset()
        progress?.close()
        return await downloadReaderRemoteBytes(fallbackUrl, extraHeaders, sourceId, dnsOverride, chapterImage,
          responseErrors, coverImage, onSize, false, onProgress, onHeaderMeasured, isCurrent, cancellation, sameServerOnly)
      }
      DiagnosticLogger.warn('reader_page_source_adapter', 'http_status_failed', `[ReaderImage] step=http_status_failed status=${response.status}`)
      trace.finish('failed', 'status=' + response.status + ' ' + diagnosticTarget + ' elapsedMs=' + (Date.now() - diagnosticStartedAt) +
        ' responseStarted=' + responseStarted +
        ' declaredBytes=' + declaredBytes + ' receivedBytes=' + response.bytes.byteLength)
      // The source defines the meaning of its endpoint's response. Apply the
      // declaration only to the actual GET, without fetching the image twice.
      throw sourceImageResponseError(response.status, chapterImage ? responseErrors : undefined, challengeResponse)
    }
    trace.finish('completed', 'status=' + response.status + ' ' + diagnosticTarget + ' elapsedMs=' + (Date.now() - diagnosticStartedAt) +
      ' bytes=' + response.bytes.byteLength +
      ' responseStarted=' + responseStarted + ' declaredBytes=' + declaredBytes)
    if (streamBytes === 0 || streamBytes === response.bytes.byteLength) progress?.complete()
    if (headerProbe?.size() !== undefined) onHeaderMeasured?.()
    return response.bytes
  } catch (error) {
    if (cancellation?.isCancelled()) {
      trace.finish('cancelled', sameServerOnly ? diagnosticTarget : 'source=' + sourceId)
      cancellation.check()
    }
    // Keep an observed HTTP status intact instead of rewrapping it as transport "unknown".
    if (error instanceof SourceRuntimeError || /^reader_remote_image_http_\d+$/.test((error as Error).message)) {
      throw error as Error
    }
    const e = error as BusinessError
    const code = e.message === 'reader_remote_image_deadline' ? 2300028 : e.code
    trace.finish('failed', 'responseStarted=' + responseStarted + ' declaredBytes=' + declaredBytes + ' ' + diagnosticTarget +
      ' elapsedMs=' + (Date.now() - diagnosticStartedAt) +
      ' receivedBytes=unknown ' + (sameServerOnly ? 'code=' + code : DiagnosticLogger.errorSummary(e)))
    DiagnosticLogger.warn('reader_page_source_adapter', 'http_request_failed', `[ReaderImage] step=http_request_failed code=${code === undefined ? 'unknown' : code}`)
    throw new Error(`reader_remote_image_fetch_failed_${code === undefined ? 'unknown' : code}`)
  } finally {
    progress?.close()
    if (normalDeadline >= 0) clearTimeout(normalDeadline)
    httpRequest.destroy()
  }
}

async function fetchReaderRemoteFile(
  store: RemoteImageCacheStore,
  url: string,
  headers: RemoteImageCacheHeaders | undefined,
  fetch: (progress: RemoteImageDownloadProgress, headerMeasured: () => void) => Promise<ArrayBuffer>,
  cacheKeySeed: string | undefined,
  forceReload: boolean,
  onSize?: (width: number, height: number) => void,
  onProgress?: RemoteImageDownloadProgress,
  sidecar?: ReaderImageCacheSidecar,
  onFetch?: () => void,
): Promise<string> {
  let sizeMeasured = false
  const headerMeasured = (): void => { sizeMeasured = true }
  const path = await store.getOrFetch(url, headers, (progress: RemoteImageDownloadProgress): Promise<ArrayBuffer> => {
    onFetch?.()
    return fetch(progress, headerMeasured)
  }, cacheKeySeed, forceReload, onProgress, sidecar)
  await maintainReaderImageCacheAfterWrite(path)
  // The owning download may already have measured these exact bytes. A cache
  // hit, a joined request or an unrecognized header still needs the file probe.
  if (onSize !== undefined && !sizeMeasured) void probeReaderImageFileSize(path, onSize)
  return path
}

/** @throws 远程图片请求或缓存失败时向调用方传播。 */
export async function fetchAndCacheReaderRemoteImage(
  uri: string,
  identity?: ReaderRemoteIdentity,
  context?: common.UIAbilityContext,
  forceReload: boolean = false,
  chapterImage: boolean = true,
  coverImage: boolean = false,
  onSize?: (width: number, height: number) => void,
  onProgress?: RemoteImageDownloadProgress,
  onFetch?: () => void,
): Promise<string> {
  if (readerImageCacheStore === null) throw new Error('reader_remote_image_cache_unconfigured')
  const request = await resolveReaderRemoteRequest(uri, identity, context)
  return fetchReaderRemoteFile(readerImageCacheStore, request.url, request.headers,
    (report, headerMeasured) => request.fetch((headers?: RemoteImageCacheHeaders) => downloadReaderRemoteBytes(request.requestUrl, headers,
      identity?.sourceRuntimeId ?? '', undefined, chapterImage, undefined, coverImage, onSize, true,
      onProgress === undefined ? undefined : report, headerMeasured, undefined, undefined,
      request.suwayomi !== undefined)),
    undefined, forceReload, onSize, onProgress, undefined, onFetch)
}

export async function cacheSourceTextPageImage(spec: SourceTextPage, forceReload: boolean = false): Promise<string> {
  if (readerImageCacheStore === null) throw new Error('reader_remote_image_cache_unconfigured')
  // Internal cache label only: getOrFetch receives the local renderer, never HTTP.
  // Cache identity includes the rendering contract and exact plain text, not a fake URL.
  const seed: string = `source-text-page-v1:${JSON.stringify(spec)}`
  const path = await readerImageCacheStore.getOrFetch('source-text-page.png', undefined,
    () => renderSourceTextPage(spec), seed, forceReload)
  await maintainReaderImageCacheAfterWrite(path)
  return path
}

function readerImageRequestForPage(sourceId: string, pageId: string, url: string, mangaUrl?: string,
  settings?: SourceSettingsRecord, textTemplate?: string): string {
  const request: ReaderImageRuntimeRequest = {
    type: 'request',
    version: 1,
    requestId: `reader-image-${Date.now()}`,
    operation: 'get_image_request',
    sourceId,
    args: new ReaderImageRuntimeArgs(pageId, url, mangaUrl),
    settings: settings ?? appSourceSettingsStore.loadForSource(sourceId),
    hostHints: new ReaderImageRuntimeHostHints(),
  }
  if (textTemplate === 'layout_v1') request.args.textTemplate = textTemplate
  configureSourceRequestPolicy(appSourceRuntimeRegistry.lookup(sourceId).entry?.requestLimits, request.settings)
  return JSON.stringify(request)
}

function sourceImageMangaRoute(mangaUrl?: string): string | undefined {
  const route = mangaUrl?.trim()
  // source:// locates a Koma Library record; it is not the provider's optional
  // manga URL. Keep the stored locator, but omit it from image request identity.
  if (route === undefined || route.length === 0 || route.toLocaleLowerCase().startsWith('source://')) {
    return undefined
  }
  return route
}

class ReaderImageRuntimeArgs {
  textTemplate?: string
  pageId: string
  url: string
  mangaUrl?: string

  constructor(pageId: string, url: string, mangaUrl?: string) {
    this.pageId = pageId
    this.url = url
    const route = sourceImageMangaRoute(mangaUrl)
    if (route !== undefined) {
      this.mangaUrl = route
    }
  }
}

class ReaderImageRuntimeHostHints {
  network: boolean
  imageStrategy: string

  constructor() {
    this.network = true
    this.imageStrategy = 'descriptor-or-url'
  }
}

interface ReaderImageRuntimeRequest {
  type: string
  version: number
  requestId: string
  operation: string
  sourceId: string
  args: ReaderImageRuntimeArgs
  settings: SourceSettingsRecord
  hostHints: ReaderImageRuntimeHostHints
}

interface SourceImageProcessingCache { hint: ImageProcessingHint | null; requiredImageDecode?: SourceRequiredImageDecode | null }

class SourceImageRequestDescriptor {
  url: string
  headers: RemoteImageCacheHeaders | undefined
  imageProcessing?: ImageProcessingHint
  requiredImageDecode?: SourceRequiredImageDecode
  dnsOverride?: SourceDnsOverride
  responseErrors?: SourceImageResponseErrors
  body?: ArrayBuffer

  constructor(url: string, headers?: RemoteImageCacheHeaders, processing?: Object, requiredDecode?: Object, dns?: Object,
    responseErrors?: SourceImageResponseErrors) {
    this.url = url
    this.headers = headers
    const hint = processing as ImageProcessingHint | undefined
    if (typeof hint?.kind === 'string' && typeof hint?.mode === 'string') this.imageProcessing = { kind: hint.kind, mode: hint.mode }
    if (requiredDecode !== undefined) this.requiredImageDecode = sourceRequiredImageDecode(requiredDecode)
    if (dns !== undefined) this.dnsOverride = sourceDnsOverride(dns)
    this.responseErrors = responseErrors
  }
}

function parseSourceImageRequestHeaders(value: Object | undefined): RemoteImageCacheHeaders | undefined {
  if (value === undefined || value === null || Array.isArray(value) || typeof value !== 'object') {
    return undefined
  }
  const raw = value as Record<string, Object>
  const headers: RemoteImageCacheHeaders = {}
  Object.keys(raw).forEach((name: string) => {
    const headerValue = raw[name]
    if (name.trim().length > 0 && typeof headerValue === 'string' && headerValue.length > 0) {
      headers[name] = headerValue
    }
  })
  return Object.keys(headers).length > 0 ? headers : undefined
}

function parseSourceImageRequestDescriptor(payload: string): SourceImageRequestDescriptor | undefined {
  try {
    const document = JSON.parse(payload) as Record<string, Object>
    const data = document['data']
    if (data === undefined || data === null || typeof data !== 'object') {
      return undefined
    }
    const record = data as Record<string, Object>
    const responseErrors = parseSourceImageResponseErrors(record['responseErrors'])
    const imageRequest = record['imageRequest']
    if (imageRequest !== undefined && imageRequest !== null && typeof imageRequest === 'object') {
      const imageRecord = imageRequest as Record<string, Object>
      const url = imageRecord['url']
      if (typeof url === 'string' && url.length > 0) {
        return new SourceImageRequestDescriptor(url, parseSourceImageRequestHeaders(imageRecord['headers']),
          record['imageProcessing'], record['requiredImageDecode'], record['dnsOverride'], responseErrors)
      }
    }
    const directUrl = record['url']
    if (typeof directUrl === 'string' && directUrl.length > 0) {
      const descriptor = new SourceImageRequestDescriptor(directUrl, parseSourceImageRequestHeaders(record['headers']),
        undefined, record['requiredImageDecode'], record['dnsOverride'], responseErrors)
      const processing = record['imageProcessing'] as Record<string, Object> | undefined
      if (typeof processing?.['kind'] === 'string' && typeof processing?.['mode'] === 'string') {
        descriptor.imageProcessing = { kind: processing['kind'] as string, mode: processing['mode'] as string }
      }
      return descriptor
    }
    // The source operation also emits an explicit GET request envelope.
    // The image transport is GET-only; never reinterpret another method as GET.
    const request = record['request']
    if (request !== undefined && request !== null && typeof request === 'object') {
      const requestRecord = request as Record<string, Object>
      const url = requestRecord['url']
      if (requestRecord['method'] === 'GET' && typeof url === 'string' && url.length > 0) {
        return new SourceImageRequestDescriptor(url, parseSourceImageRequestHeaders(requestRecord['headers']),
          record['imageProcessing'], record['requiredImageDecode'], record['dnsOverride'], responseErrors)
      }
    }
    return undefined
  } catch (_err) {
    return undefined
  }
}

interface ReaderImageCapabilityArgs {}

interface ReaderImageCapabilityHostHints {
  network: boolean
}

interface ReaderImageCapabilityRequest {
  type: string
  version: number
  requestId: string
  operation: string
  sourceId: string
  args: ReaderImageCapabilityArgs
  settings: ReaderImageCapabilityArgs
  hostHints: ReaderImageCapabilityHostHints
}

const sourceImageDescriptorAbsence: WeakMap<Uint8Array, Promise<boolean>> = new WeakMap<Uint8Array, Promise<boolean>>()

function sourceExplicitlyLacksImageRequest(sourceId: string, wasmBytes: Uint8Array): Promise<boolean> {
  const pending = sourceImageDescriptorAbsence.get(wasmBytes)
  if (pending !== undefined) return pending
  // 0067b4b5/980cc8a4: a legacy capability list can be incomplete. Only an
  // explicit source_info false permits bypass; unknown/failed probes keep the
  // old descriptor attempt. Package replacement changes the weak key, and
  // concurrent covers share this one network-disabled worker query.
  const request: ReaderImageCapabilityRequest = {
    type: 'request', version: 1, requestId: 'reader-image-capability',
    operation: 'source_info', sourceId, args: {}, settings: {}, hostHints: { network: false },
  }
  const query = runSourceOperationFromValidatedBytesAsync(JSON.stringify(request), wasmBytes).then((response): boolean => {
    if (response.ok !== true || response.operation !== 'source_info') return false
    const capabilities = (response.data as Record<string, Object> | undefined)?.['capabilities'] as Record<string, Object> | undefined
    return capabilities !== undefined && capabilities !== null && !Array.isArray(capabilities) &&
      typeof capabilities === 'object' && capabilities['imageRequest'] === false
  }).catch((): boolean => false)
  sourceImageDescriptorAbsence.set(wasmBytes, query)
  return query
}

function unavailableSourceImageDescriptor(sourceId: string): undefined {
  DiagnosticLogger.warn('reader_page_source_adapter', 'image_request_unavailable',
    `[ReaderImage] step=image_request_unavailable source=${sourceId} kind=image_descriptor`)
  return undefined
}

async function runReaderSourceImageOperation(entry: SourceRuntimeRegistryEntry, requestJson: string,
  priority: SourceWorkerPriority = SourceWorkerPriority.FOREGROUND, operationGuardId?: string,
  reportChallenge: boolean = true): Promise<string> {
  const wasmBytes = priority === SourceWorkerPriority.BACKGROUND ? entry.wasmBytes : new Uint8Array(entry.wasmBytes)
  const httpContextJson = sourceHttpIdentityJson(entry, operationGuardId, false, 'get_image_request')
  // Keep normal images and deferred text on the same worker/host HTTP bridge.
  const hostRequest = sourceRequestWithHostFeatures(requestJson, operationGuardId !== undefined && reportChallenge)
  return diagnoseSourceOperation(hostRequest, (): Promise<string> => priority === SourceWorkerPriority.BACKGROUND
    ? executeSourceCoverRequestInWorker(hostRequest, wasmBytes, httpContextJson)
    : executeReaderSourceImageRequestOperation(hostRequest, wasmBytes, httpContextJson, priority))
}

/** @throws 必需图片请求或正文数据提取失败时向图片流程传播。 */
async function resolveSourceRuntimeImageRequest(
  sourceRuntimeId: string,
  uri: string,
  sourceImageId: string,
  mangaUrl?: string,
  priority: SourceWorkerPriority = SourceWorkerPriority.FOREGROUND,
  operationGuardId?: string,
  reportChallenge: boolean = true,
): Promise<SourceImageRequestDescriptor | undefined> {
  const sourceId = sourceRuntimeId.trim()
  if (sourceId.length === 0) {
    return undefined
  }
  const lookup = appSourceRuntimeRegistry.lookup(sourceId)
  if (!lookup.ok || lookup.entry === undefined || !lookup.entry.enabled) {
    return unavailableSourceImageDescriptor(sourceId)
  }
  const processorDeclared = lookup.entry.requiredImageDecodes?.includes(SOURCE_IMAGE_PROCESSOR_KIND) === true
  const descriptorRequired = processorDeclared || lookup.entry.capabilities.includes('imageRequest')
  if (!descriptorRequired && await sourceExplicitlyLacksImageRequest(sourceId, lookup.entry.wasmBytes)) {
    return undefined
  }
  const requestJson = readerImageRequestForPage(sourceId, sourceImageId, uri, mangaUrl)
  let responseJson: string
  try {
    // Match the source detail/chapter path: WAMR stays on a TaskPool worker,
    // while the configured host HTTP bridge dispatches NetworkKit on the UI
    // runtime. Loading the NAPI module dynamically inside the worker bypassed
    // that established execution path and crashed on a ticketed image request.
    responseJson = await runReaderSourceImageOperation(lookup.entry, requestJson, priority, operationGuardId, reportChallenge)
  } catch (_error) {
    if (descriptorRequired) throw new Error('reader_source_image_request_failed')
    return unavailableSourceImageDescriptor(sourceId)
  }
  let response: SourceRuntimeCallResponse
  try {
    const parsed = JSON.parse(responseJson) as SourceRuntimeCallResponse
    if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) throw new Error('invalid_response')
    response = parsed
  } catch (_error) {
    if (descriptorRequired) throw new Error('reader_source_image_request_rejected')
    return unavailableSourceImageDescriptor(sourceId)
  }
  if (response.ok !== true) {
    // Required image descriptors retain safe provider diagnostics, as text pages
    // already do. Keep the optional-descriptor fallback for older sources.
    const sourceMessage = response.error !== undefined && typeof response.error['message'] === 'string'
      ? (response.error['message'] as string).slice(0, 120) : ''
    DiagnosticLogger.warn('reader_image_request', 'failed', 'source=' + sourceId +
      ' sourceVersion=' + lookup.entry.manifestVersion +
      ' reason=' + (response.reasonCode ?? response.error?.['code'] ?? 'unknown') +
      ' sourceError=' + (sourceMessage.length > 0 ? sourceMessage : 'none'))
    if (descriptorRequired) throw new SourceRuntimeError(response, operationGuardId)
    return unavailableSourceImageDescriptor(sourceId)
  }
  const data = response.data as Record<string, Object> | undefined
  if (data?.['requiredImageDecode'] !== undefined) sourceRequiredImageDecode(data['requiredImageDecode'])
  if (data?.['dnsOverride'] !== undefined) sourceDnsOverride(data['dnsOverride'])
  let descriptor = parseSourceImageRequestDescriptor(responseJson)
  if (typeof data?.['hostImageBody'] === 'string' && (data['hostImageBody'] as string).length > 0) {
    const latest = appSourceRuntimeRegistry.lookup(sourceId).entry
    if (latest !== lookup.entry || data['requiredImageDecode'] !== undefined) throw new Error('body_image_request_invalid')
    const bytes = SourceBodyHost.takeImage(data['hostImageBody'] as string, sourceId, sourceWebPackageIdentity(lookup.entry))
    descriptor = new SourceImageRequestDescriptor(uri)
    descriptor.body = bytes
    DiagnosticLogger.info('reader_image_request', 'body_claimed', 'source=' + sourceId + ' bytes=' + bytes.byteLength)
  }
  if (descriptor === undefined && descriptorRequired) throw new Error('reader_source_image_request_invalid')
  if (descriptor?.requiredImageDecode?.kind === 'wasm_image_v1' && !processorDeclared) {
    throw new Error('source_required_decode_module_undeclared')
  }
  if (descriptor !== undefined) {
    DiagnosticLogger.info('reader_image_request', 'resolved', 'source=' + sourceId +
      ' sourceVersion=' + lookup.entry.manifestVersion + ' ' + readerImageDiagnosticTarget(descriptor.url) +
      ' headerNames=' + readerImageHeaderNames(descriptor.headers) +
      ' ticketBytes=' + readerImageTicketBytes(descriptor.headers))
  }
  return descriptor ?? unavailableSourceImageDescriptor(sourceId)
}

function sourceTextRequestCurrent(entry: SourceRuntimeRegistryEntry, fingerprint: string): boolean {
  const latest = appSourceRuntimeRegistry.lookup(entry.sourceId)
  return latest.ok && latest.entry !== undefined && latest.entry === entry && latest.entry.enabled &&
    sourceSettingsFingerprint(appSourceSettingsStore.loadForSource(entry.sourceId)) === fingerprint
}

async function fetchAndCacheSourceRuntimeTextPage(source: ReaderPageRenderSource, forceReload: boolean): Promise<string> {
  if (readerImageCacheStore === null) throw new Error('reader_remote_image_cache_unconfigured')
  const sourceId = source.sourceRuntimeId?.trim() ?? ''
  const pageId = source.pageId ?? ''
  const request = source.sourceTextRequest
  const lookup = appSourceRuntimeRegistry.lookup(sourceId)
  if (!lookup.ok || lookup.entry === undefined || !lookup.entry.enabled ||
    !lookup.entry.capabilities.includes('imageRequest') || request === undefined || pageId.length === 0) {
    throw new Error('reader_source_text_request_unavailable')
  }
  const entry = lookup.entry
  const settings = appSourceSettingsStore.loadForSource(sourceId)
  const fingerprint = sourceSettingsFingerprint(settings)
  const route = sourceImageMangaRoute(source.sourceMangaUrl)
  // The installed package path changes on replacement. Settings and template are
  // part of this public PNG cache identity; no credential snapshot is persisted.
  const seed = `source-text-request-v1:${JSON.stringify([
    sourceId, entry.manifestVersion, entry.wasmPath ?? '', pageId, route ?? '', request.template, fingerprint,
  ])}`
  const path = await readerImageCacheStore.getOrFetch('source-text-request.png', undefined, async (): Promise<ArrayBuffer> => {
    if (!sourceTextRequestCurrent(entry, fingerprint)) throw new Error('reader_source_text_request_stale')
    const requestJson = readerImageRequestForPage(sourceId, pageId, '', route, settings, request.template)
    const responseJson = await runReaderSourceImageOperation(entry, requestJson)
    if (!sourceTextRequestCurrent(entry, fingerprint)) throw new Error('reader_source_text_request_stale')
    const response = JSON.parse(responseJson) as SourceRuntimeCallResponse
    if (response.ok !== true) throw new SourceRuntimeError(response)
    const data = response.data as Record<string, Object> | undefined
    const image = data?.['image'] as Record<string, Object> | undefined
    if (image === undefined || image['kind'] !== 'text') throw new Error('reader_source_text_request_invalid')
    const spec = sourceTextPage(image['text'])
    if (spec.template !== request.template) throw new Error('reader_source_text_request_invalid')
    const bytes = await renderSourceTextPage(spec)
    if (!sourceTextRequestCurrent(entry, fingerprint)) throw new Error('reader_source_text_request_stale')
    return bytes
  }, seed, forceReload)
  await maintainReaderImageCacheAfterWrite(path)
  if (!sourceTextRequestCurrent(entry, fingerprint)) throw new Error('reader_source_text_request_stale')
  return path
}

function sourceImageProcessingFingerprint(sourceId: string): string {
  const entry = appSourceRuntimeRegistry.lookup(sourceId).entry
  return JSON.stringify([sourceSettingsFingerprint(appSourceSettingsStore.loadForSource(sourceId)),
    entry?.manifestVersion ?? '', entry?.wasmPath ?? ''])
}

function sourceRemoteImageCacheKey(sourceId: string, uri: string, sourceImageId: string, route?: string): string {
  const identity = route === undefined ? [sourceId, sourceImageId, uri] : [sourceId, sourceImageId, uri, route]
  return `source-page-v2:${JSON.stringify(identity)}`
}

function sourceBodyImageCacheKey(originalKey: string, entry: SourceRuntimeRegistryEntry | undefined,
  fingerprint: string): string {
  return originalKey + ':body:' + (entry === undefined ? '' : sourceWebPackageIdentity(entry)) + ':' + fingerprint
}

async function cachedSourceImage(store: RemoteImageCacheStore, originalKey: string, bodyKey: string,
  metadataKey?: string): Promise<ReaderCachedPageFiles> {
  const body = await store.getReaderPage(bodyKey, metadataKey)
  // An empty cache record still needs the ordinary file lookup.
  return body.imagePath !== undefined ? body : store.getReaderPage(originalKey, metadataKey)
}

function processedSourceImageCacheKey(entry: SourceRuntimeRegistryEntry, uri: string, pageId: string,
  route: string | undefined, settings: string, tokenRevision: string): string {
  const identity = ['source-processed-image-v1', entry.manifestVersion, entry.wasmPath ?? '', settings,
    sourceRemoteImageCacheKey(entry.sourceId, uri, pageId, route)]
  if (tokenRevision.length > 0) identity.push(tokenRevision)
  return JSON.stringify(identity)
}

function sourceImageProcessingBytes(descriptor: SourceImageRequestDescriptor | undefined): ArrayBuffer {
  const processing: SourceImageProcessingCache = { hint: descriptor?.imageProcessing ?? null,
    requiredImageDecode: descriptor?.requiredImageDecode ?? null }
  return new util.TextEncoder().encodeInto(JSON.stringify(processing)).buffer as ArrayBuffer
}

function publicSourceCoverCacheKey(entry: SourceRuntimeRegistryEntry, uri: string, imageId: string,
  request: SourceImageRequestDescriptor): string | undefined {
  if (request.url !== uri || request.body !== undefined || request.requiredImageDecode !== undefined ||
    request.imageProcessing !== undefined || request.dnsOverride !== undefined ||
    sourceImageFallbackUrl(entry.websitePolicy, request.url) !== undefined) return undefined
  const requestHeaders: RemoteImageCacheHeaders = request.headers ?? {}
  const headers = sourcePublicCoverHeaders(uri, requestHeaders)
  if (headers === undefined) return undefined
  const headerValues = Object.keys(headers).sort().map((name: string): string[] => [name, headers[name]])
  return sourceRemoteImageCacheKey(entry.sourceId, uri, imageId) + ':public-cover:' + JSON.stringify(headerValues)
}

/** Opted-in sources resolve and apply a descriptor to the same response before publishing a cache entry.
 * @throws 令牌、图片请求或处理失败时向调用方传播。 */
async function fetchAndCacheSourceProcessedImage(entry: SourceRuntimeRegistryEntry, uri: string, sourceImageId: string,
  route: string | undefined, store: RemoteImageCacheStore, forceReload: boolean, priority: SourceWorkerPriority,
  coverImage: boolean, onProcessing?: (hint: ImageProcessingHint | undefined) => void,
  onSize?: (width: number, height: number) => void, onProgress?: RemoteImageDownloadProgress,
  onFetch?: () => void): Promise<string> {
  const settings = sourceSettingsFingerprint(appSourceSettingsStore.loadForSource(entry.sourceId))
  const tokenRevision = entry.authentication?.webToken === undefined ? '' : await loadSourceWebTokenRevision(entry)
  const current = (): boolean => sourceTextRequestCurrent(entry, settings) &&
    (tokenRevision.length === 0 || sourceWebTokenRevision(entry) === tokenRevision)
  const processedKey = processedSourceImageCacheKey(entry, uri, sourceImageId, coverImage ? undefined : route, settings, tokenRevision)
  const coverReferenceKey = processedKey + ':public-cover-reference'
  let publicCoverKey: string | undefined
  let cachedCover: string | undefined
  let coverRequest: SourceImageRequestDescriptor | undefined
  if (coverImage) {
    if (!forceReload) {
      cachedCover = await store.get('source-processed.img', undefined, processedKey)
      if (cachedCover === undefined) {
        const reference = await store.getText(coverReferenceKey).catch((): undefined => undefined)
        if (reference !== undefined) cachedCover = await store.get('', undefined, reference)
      }
    }
    if (cachedCover === undefined) {
      if (!current()) throw new Error('source_required_decode_request_stale')
      coverRequest = await resolveSourceRuntimeImageRequest(entry.sourceId, uri, sourceImageId, route, priority)
      if (coverRequest === undefined || !current()) throw new Error('source_required_decode_request_stale')
      // The installed processor can change how a particular image is served.
      // Verify this cover with the current source before reusing public bytes.
      publicCoverKey = publicSourceCoverCacheKey(entry, uri, sourceImageId, coverRequest)
    }
  }
  let metadata: ArrayBuffer | undefined
  let fetched = false
  const path = cachedCover ?? await store.getOrFetch('source-processed.img', undefined, async (report: RemoteImageDownloadProgress) => {
    fetched = true
    onFetch?.()
    if (!current()) throw new Error('source_required_decode_request_stale')
    const descriptor = coverRequest ?? await resolveSourceRuntimeImageRequest(entry.sourceId, uri, sourceImageId, route, priority)
    if (descriptor === undefined || !current()) throw new Error('source_required_decode_request_stale')
    const bytes = descriptor.body ?? await downloadReaderRemoteBytes(descriptor.url, descriptor.headers, entry.sourceId,
      descriptor.dnsOverride, !coverImage, descriptor.responseErrors, coverImage, undefined, true,
      onProgress === undefined ? undefined : report)
    const restored = await restoreSourceProcessorResponse(bytes, descriptor, entry)
    if (!current()) throw new Error('source_required_decode_request_stale')
    if (!coverImage) metadata = sourceImageProcessingBytes(descriptor)
    onProcessing?.(descriptor.imageProcessing)
    return restored
  }, publicCoverKey ?? processedKey, forceReload, onProgress, coverImage ? undefined : { seed: processedKey + ':processing',
    bytes: (): ArrayBuffer | undefined => metadata })
  if (!current()) throw new Error('source_required_decode_request_stale')
  if (publicCoverKey !== undefined) {
    DiagnosticLogger.info('source_cover', 'public_cache_revalidated',
      `source=${entry.sourceId} version=${entry.manifestVersion} hit=${!fetched}`)
  }
  const referencePath = publicCoverKey === undefined ? undefined : await store.put('source-cover-reference.json', undefined,
    new util.TextEncoder().encodeInto(publicCoverKey).buffer as ArrayBuffer, coverReferenceKey)
    .catch((): undefined => undefined)
  if (!current()) throw new Error('source_required_decode_request_stale')
  await maintainReaderImageCacheAfterWrite(path, referencePath)
  if (onSize !== undefined) void probeReaderImageFileSize(path, onSize)
  return path
}

async function restoreSourceProcessorResponse(bytes: ArrayBuffer, descriptor: SourceImageRequestDescriptor,
  entry: SourceRuntimeRegistryEntry): Promise<ArrayBuffer> {
  const hint = descriptor.requiredImageDecode
  if (hint === undefined) return bytes
  if (hint.kind !== 'wasm_image_v1') throw new Error('source_required_decode_conflict')
  return (await SourceRequiredImageDecodeService.decodeBytes(bytes, hint, entry)).bytes
}

/** A deliberate health sample must use the live reader request, even when this page is cached.
 * @throws 图片请求或解码失败时向健康检查传播。 */
export async function checkSourceReaderImage(entry: SourceRuntimeRegistryEntry, page: Page,
  mangaUrl: string | undefined, current: () => boolean, guardId: string): Promise<void> {
  const descriptor = await resolveSourceRuntimeImageRequest(entry.sourceId, page.uri, page.id,
    sourceImageMangaRoute(mangaUrl), SourceWorkerPriority.FOREGROUND, guardId)
  if (!current()) return
  const url = descriptor?.url ?? page.uri
  const bytes = descriptor?.body ?? await downloadReaderRemoteBytes(url, descriptor?.headers, entry.sourceId,
    descriptor?.dnsOverride, true, descriptor?.responseErrors, false, undefined, true, undefined, undefined, current)
  if (!current()) return
  const required = descriptor?.requiredImageDecode ?? page.requiredImageDecode
  if (required !== undefined) {
    await SourceRequiredImageDecodeService.decodeBytes(bytes, required, entry)
    return
  }
  const imageSource = image.createImageSource(bytes)
  try {
    const size = (await imageSource.getImageInfo()).size
    if (size.width <= 0 || size.height <= 0) throw new Error('source_health_image_invalid')
    const scale = Math.min(1, 512 / Math.max(size.width, size.height))
    const pixels = await imageSource.createPixelMap({ desiredSize: {
      width: Math.max(1, Math.round(size.width * scale)), height: Math.max(1, Math.round(size.height * scale)),
    } })
    await pixels.release()
  } finally {
    await imageSource.release()
  }
}

/** @throws 书源图片请求或缓存失败时向阅读和封面流程传播。 */
export async function fetchAndCacheSourceRuntimeRemoteImage(
  sourceRuntimeId: string,
  uri: string,
  sourceImageId: string,
  mangaUrl?: string,
  forceReload: boolean = false,
  priority: SourceWorkerPriority = SourceWorkerPriority.FOREGROUND,
  onProcessing?: (hint: ImageProcessingHint | undefined) => void,
  discoverCachedProcessing: boolean = false,
  onRequiredDecode?: (hint: SourceRequiredImageDecode | undefined, resolved?: boolean) => void,
  discoverCachedRequired: boolean = false,
  coverImage: boolean = false,
  onSize?: (width: number, height: number) => void,
  onProgress?: RemoteImageDownloadProgress,
  onFetch?: () => void,
): Promise<string> {
  if (readerImageCacheStore === null) {
    throw new Error('reader_remote_image_cache_unconfigured')
  }
  const sourceId = sourceRuntimeId.trim()
  const chapterImage = priority === SourceWorkerPriority.FOREGROUND
  if (sourceId.length === 0) {
    return fetchAndCacheReaderRemoteImage(uri, undefined, undefined, forceReload, chapterImage, coverImage, onSize, onProgress)
  }
  // Source page IDs can be chapter-local, so the original image URI belongs in the cache identity.
  const route = sourceImageMangaRoute(mangaUrl)
  const entry = appSourceRuntimeRegistry.lookup(sourceId).entry
  if (entry?.requiredImageDecodes?.includes(SOURCE_IMAGE_PROCESSOR_KIND)) {
    const path = await fetchAndCacheSourceProcessedImage(entry, uri, sourceImageId, route, readerImageCacheStore, forceReload,
      priority, coverImage, onProcessing, onSize, onProgress, onFetch)
    // A saved page may still describe an earlier package's decoder. These bytes are already canonical.
    onRequiredDecode?.(undefined, true)
    return path
  }
  // #362: a cover already has a source/work ID and original URI. The shelf's
  // stored locator and the detail's canonical URL must read the same cached
  // artwork. Keep the actual route for source validation on a miss; chapter
  // pages still include it because their page IDs may be work-local.
  const cacheKeySeed = sourceRemoteImageCacheKey(sourceId, uri, sourceImageId, coverImage ? undefined : route)
  // Source-produced pixels may change with its algorithm/settings while the
  // original URL stays stable. Never reuse that result across package changes.
  const fingerprint = sourceImageProcessingFingerprint(sourceId)
  const bodyCacheKey = sourceBodyImageCacheKey(cacheKeySeed, entry, fingerprint)
  const hintKey = cacheKeySeed + ':processing:' + fingerprint
  const needsHints = onProcessing !== undefined || onRequiredDecode !== undefined
  const lookupStartedAt = Date.now()
  const cached = forceReload ? undefined : await cachedSourceImage(readerImageCacheStore, cacheKeySeed, bodyCacheKey,
    needsHints ? hintKey : undefined)
  const cachedFast = cached?.imagePath
  DiagnosticLogger.info('reader_asset', 'cache_lookup', `source=${sourceId} hit=${cachedFast !== undefined} ` +
    `force=${forceReload} elapsedMs=${Date.now() - lookupStartedAt}`)
  if (cachedFast !== undefined && cachedFast.length > 0) {
    if (onSize !== undefined) void probeReaderImageFileSize(cachedFast, onSize)
    if (!needsHints) return cachedFast
    const hintText = cached?.metadataText
    if (hintText !== undefined) {
      const value = JSON.parse(hintText) as SourceImageProcessingCache
      onProcessing?.(value.hint ?? undefined)
      if (value.requiredImageDecode !== undefined) {
        onRequiredDecode?.(value.requiredImageDecode === null ? undefined : sourceRequiredImageDecode(value.requiredImageDecode))
        return cachedFast
      }
      if (!discoverCachedRequired) return cachedFast
    }
    // Existing ordinary cache hits do not acquire a new webpage/descriptor dependency.
    // New required sources declare page hints and fail closed on older Hosts.
    if (!discoverCachedProcessing && !discoverCachedRequired) return cachedFast
  }
  let imageRequest: SourceImageRequestDescriptor | undefined
  try {
    imageRequest = await resolveSourceRuntimeImageRequest(sourceId, uri, sourceImageId, route, priority)
  } catch (error) {
    if (discoverCachedRequired || cachedFast === undefined || cachedFast.length === 0 || (error instanceof Error &&
      error.message.startsWith('source_required_decode_'))) throw error as Error
    // Legacy metadata discovery must not break a usable original. Resolve only
    // this attempt in memory, without persisting a failed request as absence.
    onProcessing?.(undefined)
    return cachedFast
  }
  onRequiredDecode?.(imageRequest?.requiredImageDecode)
  if (needsHints) {
    onProcessing?.(imageRequest?.imageProcessing)
    if (cachedFast !== undefined && cachedFast.length > 0) {
      await readerImageCacheStore.put('source-image-processing.json', undefined, sourceImageProcessingBytes(imageRequest), hintKey)
    }
  }
  if (cachedFast !== undefined && cachedFast.length > 0) return cachedFast
  if (imageRequest === undefined) {
    return fetchAndCacheReaderRemoteImage(uri, { sourceRuntimeId: sourceId }, undefined, forceReload, chapterImage,
      coverImage, onSize, onProgress, onFetch)
  }
  const resolvedRequest = imageRequest
  const cacheHeaders = resolvedRequest.headers
  return fetchReaderRemoteFile(readerImageCacheStore, resolvedRequest.url, cacheHeaders,
    (report, headerMeasured) => resolvedRequest.body !== undefined ? Promise.resolve(resolvedRequest.body) : downloadReaderRemoteBytes(resolvedRequest.url, cacheHeaders,
      sourceId, resolvedRequest.dnsOverride, chapterImage, resolvedRequest.responseErrors, coverImage, onSize,
      true, onProgress === undefined ? undefined : report, headerMeasured),
    resolvedRequest.body === undefined ? cacheKeySeed : bodyCacheKey, forceReload, onSize, onProgress,
    needsHints && resolvedRequest.body === undefined ? { seed: hintKey,
      bytes: (): ArrayBuffer => sourceImageProcessingBytes(resolvedRequest) } : undefined, onFetch)
}

/** Complete public cover requests can start without a separate WASM call for each card.
 * @throws 封面请求或缓存失败时向调用方传播。 */
export async function fetchAndCacheSourceRuntimeCoverImage(sourceRuntimeId: string, uri: string,
  sourceImageId: string, mangaUrl?: string, publicHeaders?: RemoteImageCacheHeaders): Promise<string> {
  const sourceId = sourceRuntimeId.trim()
  const entry = appSourceRuntimeRegistry.lookup(sourceId).entry
  if (publicHeaders !== undefined && sourceId.length > 0 && readerImageCacheStore !== null &&
    entry?.enabled === true && !entry.requiredImageDecodes?.includes(SOURCE_IMAGE_PROCESSOR_KIND)) {
    const key = sourceRemoteImageCacheKey(sourceId, uri, sourceImageId)
    let fetched = false
    const path = await readerImageCacheStore.getOrFetch(uri, publicHeaders, (): Promise<ArrayBuffer> => {
      fetched = true
      return downloadReaderRemoteBytes(uri, publicHeaders, sourceId, undefined, false, undefined, true)
    }, key)
    if (fetched) await maintainReaderImageCacheAfterWrite(path)
    return path
  }
  return fetchAndCacheSourceRuntimeRemoteImage(sourceRuntimeId, uri, sourceImageId, mangaUrl,
    false, SourceWorkerPriority.BACKGROUND, undefined, false, undefined, false, true)
}

export function createReaderOfflineMissingUri(
  comicId: ComicId,
  chapterId: string,
  index: number,
): string {
  return `reader-offline-missing://${encodeURIComponent(comicId)}/${encodeURIComponent(chapterId)}/${index}`
}

export enum ReaderPageRenderKind {
  REMOTE_URL_IMAGE = 'remote_url_image',
  LOCAL_FILE_IMAGE = 'local_file_image',
  URI_PLACEHOLDER = 'uri_placeholder',
  SOURCE_TEXT_REQUEST = 'source_text_request',
}

export interface ReaderPageRenderSource extends ReaderRemoteIdentity {
  /** Prior route's locator, used only as a cache key until the page plan refreshes. */
  cacheOnly?: boolean
  comicId?: string
  requiredImageDecode?: SourceRequiredImageDecode
  /** True only when this local file already contains canonical pixels, never for a remote raw cache. */
  requiredImageDecodeResolved?: boolean
  imageProcessing?: ImageProcessingHint
  imageProcessingResolved?: boolean
  imageProcessingFingerprint?: string
  imageRuleSnapshot?: ImageRuleSnapshot
  skipBannerFilter?: boolean
  completeOfflineDownload?: boolean
  kind: ReaderPageRenderKind
  uri: string
  imageUri: string
  sourceRuntimeId?: string
  sourceMangaUrl?: string
  sourceKind?: ComicSourceKind
  remoteServerId?: string
  pageId?: string
  sourceOriginalImageUri?: string
  sourceText?: SourceTextPage
  sourceTextRequest?: SourceTextPageRequest
  sourceTextOverlay?: SourceTextOverlay
}

export interface ReaderPageRenderSourceOptions {
  preferOffline?: boolean
  offlineOnly?: boolean
}

let readerOfflineDownloadsDir: string = ''
let readerOfflineAppFilesDir: string = ''
export type ReaderImageSize = ReaderImagePixelSize

/**
 * Read dimensions from an already cached original without another request.
 * Used when a page is served from the image cache, where no download callback
 * exists. Probing only reads the header bytes and never delays presentation.
 */
export async function probeReaderImageFileSize(path: string,
  onSize: (width: number, height: number) => void): Promise<void> {
  try {
    const file = await fs.open(path, fs.OpenMode.READ_ONLY)
    try {
      const capacity = 64 * 1024
      const buffer = new ArrayBuffer(capacity)
      const read = await fs.read(file.fd, buffer)
      if (read <= 0) return
      const size = readerImagePixelSize(new Uint8Array(buffer, 0, Math.min(read, capacity)))
      if (size !== undefined) {
        DiagnosticLogger.info('reader_image_size', 'cached',
          'width=' + size.width + ' height=' + size.height + ' readBytes=' + read)
        onSize(size.width, size.height)
      } else {
        DiagnosticLogger.info('reader_image_size', 'cached_unparsed', 'readBytes=' + read)
      }
    } finally {
      await fs.close(file)
    }
  } catch (_error) {
    // Cached-file probing is additive; the visible image path stays unchanged.
    DiagnosticLogger.info('reader_image_size', 'cached_failed', '')
  }
}

export function configureReaderOfflineDownloads(filesDir: string, appFilesDir: string = filesDir): void {
  readerOfflineDownloadsDir = filesDir
  readerOfflineAppFilesDir = appFilesDir
}

function resolveOfflineReaderPage(
  config: ReaderSessionConfig,
  index: number,
): string {
  if (readerOfflineDownloadsDir.trim().length === 0) {
    return ''
  }
  try {
    const store = new OfflineDownloadStore(readerOfflineDownloadsDir, readerOfflineAppFilesDir)
    const pageId = config.pageIds !== undefined && index < config.pageIds.length
      ? config.pageIds[index]
      : `page-${index + 1}`
    return store.resolveDownloadedPage(config.comicId, config.chapterId, pageId, index) ?? ''
  } catch (_err) {
    return ''
  }
}

/**
 * Resolve a chapter's local pages once at the reader-session boundary.
 *
 * `resolveDownloadedPage` deliberately performs a full manifest validation,
 * including the page-file checks, because it is also used by one-shot actions
 * such as download verification.  Calling that method for every LazyForEach
 * slot makes normal Reader rendering and page turns repeatedly parse the same
 * manifest and walk every downloaded image.  Keep that integrity boundary,
 * but execute it once here and hand the Reader an immutable source list.
 */
interface OfflineReaderPage { path: string; hint?: ImageProcessingHint; processingResolved?: boolean; processingFingerprint?: string; requiredImageDecodeResolved?: boolean }

function resolveOfflineReaderPages(config: ReaderSessionConfig): OfflineReaderPage[] {
  if (config.offlinePages !== undefined) {
    return config.offlinePages.map((page): OfflineReaderPage => ({
      path: page === undefined ? '' : downloadedPageReference(page), hint: page?.imageProcessing,
      processingResolved: page?.imageProcessingResolved, processingFingerprint: page?.imageProcessingFingerprint,
      requiredImageDecodeResolved: page?.requiredImageDecodeResolved,
    }))
  }
  const count = Math.max(0, Math.floor(config.totalPages))
  const paths: OfflineReaderPage[] = []
  for (let index = 0; index < count; index += 1) {
    paths.push({ path: '' })
  }
  if (count === 0 || readerOfflineDownloadsDir.trim().length === 0) {
    return paths
  }
  try {
    const store = new OfflineDownloadStore(readerOfflineDownloadsDir, readerOfflineAppFilesDir)
    // The reader does not need to hash all image bytes again before every
    // page is shown.  The manifest, identity, root, page-index, existence and
    // byte-size checks remain enforced for this session snapshot.
    const validation = store.validateDownloadedChapter(config.comicId, config.chapterId, {
      validateContentHash: false,
    })
    if (validation.manifest === undefined ||
      (validation.status !== OfflineDownloadedChapterStatus.DOWNLOADED &&
        validation.status !== OfflineDownloadedChapterStatus.PARTIAL)) {
      return paths
    }
    for (let index = 0; index < validation.manifest.pages.length; index += 1) {
      const page = validation.manifest.pages[index]
      if (page.pageIndex >= 0 && page.pageIndex < count && fs.accessSync(page.localPath)) {
        paths[page.pageIndex] = { path: downloadedPageReference(page), hint: page.imageProcessing, processingResolved: page.imageProcessingResolved, processingFingerprint: page.imageProcessingFingerprint, requiredImageDecodeResolved: page.requiredImageDecodeResolved }
      }
    }
  } catch (_err) {
    // A broken download must not prevent an online source from opening.  The
    // normal source fallback below will surface the page-level error/retry UI.
  }
  return paths
}

function readerPageIdAt(config: ReaderSessionConfig, index: number): string | undefined {
  return config.pageIds !== undefined && index < config.pageIds.length
    ? config.pageIds[index]
    : undefined
}

function createReaderPageRenderSourceWithOfflinePath(
  config: ReaderSessionConfig,
  index: number,
  offlinePath: string,
  offlineOnly: boolean,
): ReaderPageRenderSource {
  const storedUri = index >= 0 && index < config.pageUris.length ? config.pageUris[index] : ''
  // Older shelf entries may still contain an IPv4 address without http://.
  const pageUri = config.remoteServerId !== undefined && (config.sourceKind === ComicSourceKind.KOMGA_REMOTE ||
    config.sourceKind === ComicSourceKind.KAVITA_REMOTE || config.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE || config.sourceKind === ComicSourceKind.WEBDAV_REMOTE ||
    config.sourceKind === ComicSourceKind.OPDS_REMOTE)
    ? privateLibraryHttpUrl(storedUri) : storedUri
  const pageId = readerPageIdAt(config, index)
  if (offlinePath.length > 0) {
    return {
      kind: ReaderPageRenderKind.LOCAL_FILE_IMAGE,
      uri: parseComicZipPage(offlinePath) === undefined ? `file://${offlinePath}` : offlinePath,
      imageUri: offlinePath,
      pageId,
      // Downloaded pages retain their source identity for source-owned derived
      // presentation; the downloaded file itself remains the original.
      sourceRuntimeId: config.sourceRuntimeId,
      sourceMangaUrl: config.sourceMangaUrl,
      sourceOriginalImageUri: config.sourceOriginalImageUris?.[index] ?? pageUri,
      completeOfflineDownload: config.offlinePages !== undefined,
      sourceTextOverlay: config.pageTextOverlays?.[index] ?? undefined,
    }
  }
  const textRequest = config.pageTextRequests?.[index]
  if (!offlineOnly && textRequest !== undefined && textRequest !== null) {
    return {
      kind: ReaderPageRenderKind.SOURCE_TEXT_REQUEST,
      uri: pageId ?? '', imageUri: '', pageId,
      sourceRuntimeId: config.sourceRuntimeId,
      sourceMangaUrl: config.sourceMangaUrl,
      sourceOriginalImageUri: pageUri,
      sourceTextRequest: { template: textRequest.template },
    }
  }
  if (offlineOnly || pageUri.length === 0) {
    return {
      kind: ReaderPageRenderKind.URI_PLACEHOLDER,
      uri: createReaderOfflineMissingUri(config.comicId, config.chapterId, index),
      imageUri: '',
    }
  }
  if (isLocalFileUri(pageUri) || !isRemoteHttpUrl(pageUri)) {
    let localPath = pageUri.startsWith('file://') ? pageUri.substring('file://'.length) : pageUri
    if (pageUri.startsWith('file://docs/')) {
      try {
        localPath = new fileUri.FileUri(pageUri).path
      } catch (_error) {
        // Keep an invalid page local to its existing load failure, not a whole-catalog failure.
      }
    }
    return {
      kind: ReaderPageRenderKind.LOCAL_FILE_IMAGE,
      uri: pageUri,
      imageUri: localPath,
      pageId,
      sourceText: config.pageTextPages?.[index] ?? undefined,
      sourceTextOverlay: config.pageTextOverlays?.[index] ?? undefined,
      sourceRuntimeId: config.sourceRuntimeId,
      sourceMangaUrl: config.sourceMangaUrl,
      sourceOriginalImageUri: config.sourceOriginalImageUris?.[index],
    }
  }
  // LibraryRdbStorage can restore a missing shelf URL as the opaque work ID.
  // Keep that locator in storage, but don't send it as a second, conflicting
  // identity on page requests. Preserve real URLs and source-relative routes.
  const route = config.sourceMangaUrl
  const matchesWork = config.sourceRuntimeId !== undefined && route !== undefined &&
    config.comicId === sourceLibraryComicId(config.sourceRuntimeId, route)
  const imageRoute = matchesWork ? sourceWorkRoute(route, route) : route
  if (index === 0 && matchesWork && imageRoute === undefined) {
    DiagnosticLogger.info('reader', 'shelf_locator_omitted', 'reason=work_id')
  }
  return {
    kind: ReaderPageRenderKind.REMOTE_URL_IMAGE,
    uri: pageUri,
    imageUri: pageUri,
    sourceRuntimeId: config.sourceRuntimeId,
    sourceMangaUrl: imageRoute,
    sourceTextOverlay: config.pageTextOverlays?.[index] ?? undefined,
    sourceKind: config.sourceKind,
    remoteServerId: config.remoteServerId,
    pageId,
  }
}

export function createReaderPageRenderSource(
  config: ReaderSessionConfig,
  index: number,
  options?: ReaderPageRenderSourceOptions,
): ReaderPageRenderSource {
  const preferOffline = options?.preferOffline === true
  const offlineOnly = options?.offlineOnly === true
  let offlinePath = ''
  if (preferOffline || offlineOnly) {
    offlinePath = config.offlinePages === undefined ? resolveOfflineReaderPage(config, index)
      : (config.offlinePages[index] === undefined ? '' : downloadedPageReference(config.offlinePages[index]!))
  }
  const source = createReaderPageRenderSourceWithOfflinePath(config, index, offlinePath, offlineOnly)
  source.comicId = config.comicId
  const required = config.pageRequiredImageDecodes?.[index]
  if (required !== undefined && required !== null) source.requiredImageDecode = sourceRequiredImageDecode(required)
  if (offlinePath) {
    const offline = resolveOfflineReaderPages(config)[index]
    source.imageProcessing = offline?.hint; source.imageProcessingResolved = offline?.processingResolved; source.imageProcessingFingerprint = offline?.processingFingerprint
    source.requiredImageDecodeResolved = offline?.requiredImageDecodeResolved
  }
  return source
}

/**
 * Construct all sources for one reader session from one validated offline
 * snapshot.  ReaderPage uses this instead of resolving a manifest from every
 * render, thumbnail, page-turn and preload callback.
 */
export function createReaderPageRenderSources(
  config: ReaderSessionConfig,
  options?: ReaderPageRenderSourceOptions,
): ReaderPageRenderSource[] {
  const count = Math.max(0, Math.floor(config.totalPages))
  const preferOffline = options?.preferOffline === true
  const offlineOnly = options?.offlineOnly === true
  const offlinePaths = preferOffline || offlineOnly ? resolveOfflineReaderPages(config) : []
  const sources: ReaderPageRenderSource[] = []
  for (let index = 0; index < count; index += 1) {
    sources.push(createReaderPageRenderSourceWithOfflinePath(
      config,
      index,
      offlinePaths[index]?.path ?? '',
      offlineOnly,
    ))
  }
  sources.forEach((source: ReaderPageRenderSource, index: number): void => {
    source.comicId = config.comicId; source.imageProcessing = offlinePaths[index]?.hint
    const required = config.pageRequiredImageDecodes?.[index]
    if (required !== undefined && required !== null) source.requiredImageDecode = sourceRequiredImageDecode(required)
    source.requiredImageDecodeResolved = offlinePaths[index]?.requiredImageDecodeResolved
    source.imageProcessingResolved = offlinePaths[index]?.processingResolved
    source.imageProcessingFingerprint = offlinePaths[index]?.processingFingerprint
  })
  return sources
}

/** @throws 阅读偏好或图片规则读取失败时向页面加载流程传播。 */
async function readerBannerPresentation(source: ReaderPageRenderSource, context: common.UIAbilityContext): Promise<ReaderBannerPresentation> {
  const preferences = source.comicId ? await new ReaderPreferencesStore(context).loadForComic(source.comicId) :
    await new ReaderPreferencesStore(context).load()
  if (source.imageRuleSnapshot === undefined) source.imageRuleSnapshot = await ImageRuleStore.forContext(context).pinned()
  return { snapshot: source.imageRuleSnapshot, policy: effectiveBannerFilter(preferences.bannerFilter, preferences.bannerFilterOverride) }
}

function retainRequiredDecode(source: ReaderPageRenderSource, hint: SourceRequiredImageDecode | undefined): void {
  if (hint === undefined) return
  const next = sourceRequiredImageDecode(hint)
  if (source.requiredImageDecode !== undefined && JSON.stringify(source.requiredImageDecode) !== JSON.stringify(next)) {
    throw new Error('source_required_decode_conflict')
  }
  source.requiredImageDecode = next
}

/** @throws 必需图片处理或缓存失败时向页面加载流程传播。 */
async function prepareSourcePagePresentation(source: ReaderPageRenderSource, originalPath: string,
  context?: common.UIAbilityContext, presentation?: ReaderBannerPresentation, forceReload: boolean = false,
  checkDemand?: () => void): Promise<string> {
  const sourceId = source.sourceRuntimeId?.trim() ?? ''
  let path = originalPath
  if (source.requiredImageDecode !== undefined && source.requiredImageDecodeResolved !== true) {
    if (readerImageCacheStore === null) throw new Error('source_required_decode_cache_unavailable')
    const entry = sourceId.length === 0 ? undefined : appSourceRuntimeRegistry.lookup(sourceId).entry
    const identity = JSON.stringify([sourceId, entry?.manifestVersion ?? '', entry?.wasmPath ?? '', source.pageId, source.sourceOriginalImageUri ?? source.imageUri])
    path = await SourceRequiredImageDecodeService.prepare(path, sourceRequiredImageDecode(source.requiredImageDecode), readerImageCacheStore, identity)
    await maintainReaderImageCacheAfterWrite(path)
  }
  if (source.sourceTextOverlay !== undefined) {
    if (readerImageCacheStore === null) throw new Error('source_overlay_cache_unavailable')
    const offline = source.kind === ReaderPageRenderKind.LOCAL_FILE_IMAGE
    const entry = offline || sourceId.length === 0 ? undefined : appSourceRuntimeRegistry.lookup(sourceId).entry
    const fingerprint = entry === undefined ? '' : sourceSettingsFingerprint(appSourceSettingsStore.loadForSource(sourceId))
    const identity = JSON.stringify([sourceId, entry?.manifestVersion ?? '', entry?.wasmPath ?? '', fingerprint, source.pageId])
    path = await SourceTextOverlayService.prepare(path, source.sourceTextOverlay, readerImageCacheStore, identity)
    await maintainReaderImageCacheAfterWrite(path)
    if (entry !== undefined && !sourceTextRequestCurrent(entry, fingerprint)) throw new Error('reader_source_page_processing_stale')
  }
  if (source.skipBannerFilter || context === undefined || readerImageCacheStore === null) return path
  if (presentation === undefined) presentation = await readerBannerPresentation(source, context)
  if (presentation.policy === 'off') return path
  checkDemand?.()
  let hint = source.imageProcessing
  const entry = appSourceRuntimeRegistry.lookup(sourceId).entry
  const fingerprint = entry === undefined ? '' : sourceSettingsFingerprint(appSourceSettingsStore.loadForSource(sourceId))
  // Old downloaded manifests can still ask their installed source for the legacy hint;
  // new manifests carry it and remain processable after uninstall, entirely offline.
  const processingFingerprint = sourceImageProcessingFingerprint(sourceId)
  const needsSourceHint = entry?.enabled && canDiscoverSourceImageProcessing(presentation.snapshot, sourceId)
  if (needsSourceHint && entry !== undefined && source.pageId &&
    (!source.imageProcessingResolved || source.imageProcessingFingerprint !== processingFingerprint)) {
    try {
      hint = (await resolveSourceRuntimeImageRequest(sourceId, source.sourceOriginalImageUri ?? source.imageUri,
        source.pageId, source.sourceMangaUrl))?.imageProcessing
      source.imageProcessing = hint; source.imageProcessingResolved = true; source.imageProcessingFingerprint = processingFingerprint
    } catch (_error) {
      // Do not apply an old declaration after a failed refresh. Independent
      // plugins can still process this image without a source hint.
      hint = undefined
    }
    if (!sourceTextRequestCurrent(entry, fingerprint)) throw new Error('reader_source_page_processing_stale')
  }
  const plans = imageBannerPlans(presentation.snapshot, presentation.policy, hint)
  checkDemand?.()
  const compatible = await ImageBannerService.prepare(path, plans, readerImageCacheStore)
  const plugins = imagePluginPlans(presentation.snapshot, presentation.policy, hint)
  checkDemand?.()
  const prepared = await ImagePluginService.prepare(compatible, plugins, readerImageCacheStore,
    source.completeOfflineDownload === true && !forceReload)
  if (plans.length > 0 || plugins.length > 0) await maintainReaderImageCacheAfterWrite(prepared)
  if (needsSourceHint && entry !== undefined && !sourceTextRequestCurrent(entry, fingerprint))
    throw new Error('reader_source_page_processing_stale')
  return prepared
}

/** @throws 页面获取、必需处理或缓存失败时向阅读或导出流程传播。 */
export async function fetchAndCacheReaderRemoteSource(source: ReaderPageRenderSource, context?: common.UIAbilityContext,
  forceReload: boolean = false, presentation?: ReaderBannerPresentation,
  onSize?: (width: number, height: number) => void, onProgress?: RemoteImageDownloadProgress,
  onFetch?: () => void, checkDemand?: () => void): Promise<string> {
  if (source.cacheOnly) throw new Error('reader_source_page_processing_stale')
  if (source.kind === ReaderPageRenderKind.SOURCE_TEXT_REQUEST) {
    return fetchAndCacheSourceRuntimeTextPage(source, forceReload)
  }
  if (source.kind === ReaderPageRenderKind.LOCAL_FILE_IMAGE) {
    const pdf = parsePdfPageUri(source.uri)
    if (pdf !== undefined) {
      if (readerImageCacheStore === null) throw new Error('reader_remote_image_cache_unconfigured')
      const key = `pdf-page-v2:${source.uri}`
      const rendered = await readerImageCacheStore.getOrFetch('pdf-page.jpg', undefined,
        () => renderPdfPage(pdf.path, pdf.index), key, forceReload)
      await maintainReaderImageCacheAfterWrite(rendered)
      if (onSize !== undefined) void probeReaderImageFileSize(rendered, onSize)
      return rendered
    }
    if (source.sourceText !== undefined) return cacheSourceTextPageImage(source.sourceText, forceReload)
    const zipPage = parseComicZipPage(source.uri)
    let original = source.imageUri
    if (zipPage !== undefined) {
      if (readerImageCacheStore === null) throw new Error('reader_remote_image_cache_unconfigured')
      original = await readerImageCacheStore.getOrExtractFile(comicZipPageFilename(zipPage), source.uri,
        (path: string): Promise<void> => copyComicZipPage(zipPage, path), forceReload)
      await maintainReaderImageCacheAfterWrite(original)
    }
    const prepared = await prepareSourcePagePresentation(source, original, context, presentation, forceReload, checkDemand)
    // Local originals have the same size-publication contract as downloaded
    // HTTP cache entries. A manifest need not already contain dimensions.
    if (onSize !== undefined) void probeReaderImageFileSize(prepared, onSize)
    return prepared
  }
  if (source.kind === ReaderPageRenderKind.REMOTE_URL_IMAGE) {
    if (source.sourceRuntimeId !== undefined && source.sourceRuntimeId.trim().length > 0 && source.pageId !== undefined) {
      if (presentation === undefined && context !== undefined && !source.skipBannerFilter)
        presentation = await readerBannerPresentation(source, context)
      const discoverCachedProcessing = presentation !== undefined && presentation.policy !== 'off' &&
        canDiscoverSourceImageProcessing(presentation.snapshot, source.sourceRuntimeId)
      const processingFingerprint = sourceImageProcessingFingerprint(source.sourceRuntimeId)
      const original = await fetchAndCacheSourceRuntimeRemoteImage(source.sourceRuntimeId, source.imageUri, source.pageId, source.sourceMangaUrl, forceReload,
        SourceWorkerPriority.FOREGROUND, (hint: ImageProcessingHint | undefined): void => {
          source.imageProcessing = hint; source.imageProcessingResolved = true; source.imageProcessingFingerprint = processingFingerprint
        }, discoverCachedProcessing, (hint: SourceRequiredImageDecode | undefined, resolved?: boolean): void => {
          if (resolved) source.requiredImageDecodeResolved = true
          else retainRequiredDecode(source, hint)
        },
        source.requiredImageDecode !== undefined ||
          (appSourceRuntimeRegistry.lookup(source.sourceRuntimeId).entry?.requiredImageDecodes ?? []).includes('jm_stripes_v1'),
        false, onSize, onProgress, onFetch)
      return prepareSourcePagePresentation(source, original, context, presentation, false, checkDemand)
    }
    return prepareSourcePagePresentation(source,
      await fetchAndCacheReaderRemoteImage(source.imageUri, source, context, forceReload, true, false, onSize, onProgress),
      context, presentation, false, checkDemand)
  }
  return source.uri
}

async function readOfflineDownloadCache(path?: string): Promise<ArrayBuffer | undefined> {
  if (path === undefined) return undefined
  try {
    const bytes = await readSourceImageBytes(path)
    DiagnosticLogger.info('reader_offline', 'page_cache_hit', 'bytes=' + bytes.byteLength)
    return bytes
  } catch (_error) {
    // The cache can be evicted between lookup and read. The download still owns the network fallback.
    return undefined
  }
}

function cachedImageProcessing(cached?: ReaderCachedPageFiles): SourceImageProcessingCache | undefined {
  if (cached?.metadataText === undefined) return undefined
  try {
    const value = JSON.parse(cached.metadataText) as SourceImageProcessingCache
    if (value.hint === undefined || value.requiredImageDecode === undefined) return undefined
    if (value.requiredImageDecode !== null) sourceRequiredImageDecode(value.requiredImageDecode)
    return value
  } catch (_error) {
    return undefined
  }
}

function retainCachedProcessing(source: ReaderPageRenderSource, hint: ImageProcessingHint | undefined,
  fingerprint: string): void {
  source.imageProcessing = hint
  source.imageProcessingResolved = true
  source.imageProcessingFingerprint = fingerprint
}

/** Read a prior session's cache identity without resolving any old request.
 * Only a fresh page plan may supply network addresses or missing decode hints. */
export async function cachedReaderPage(source: ReaderPageRenderSource, context: common.UIAbilityContext | undefined,
  presentation: ReaderBannerPresentation, checkDemand: () => void,
  onSize: (width: number, height: number) => void): Promise<string | undefined> {
  const store = readerImageCacheStore
  const id = source.sourceRuntimeId
  const page = source.pageId
  if (!store || !id || !page || source.kind !== ReaderPageRenderKind.REMOTE_URL_IMAGE) return undefined
  const entry = appSourceRuntimeRegistry.lookup(id).entry
  if (!entry?.enabled) return undefined
  const fingerprint = sourceImageProcessingFingerprint(id)
  const route = sourceImageMangaRoute(source.sourceMangaUrl)
  let cached: ReaderCachedPageFiles
  const processed = entry.requiredImageDecodes?.includes(SOURCE_IMAGE_PROCESSOR_KIND) === true
  if (processed) {
    const settings = sourceSettingsFingerprint(appSourceSettingsStore.loadForSource(id))
    const token = entry.authentication?.webToken === undefined ? '' : await loadSourceWebTokenRevision(entry)
    const key = processedSourceImageCacheKey(entry, source.imageUri, page, route, settings, token)
    cached = await store.getReaderPage(key, key + ':processing')
    if (!sourceTextRequestCurrent(entry, settings) || (token && sourceWebTokenRevision(entry) !== token)) return undefined
  } else {
    const key = sourceRemoteImageCacheKey(id, source.imageUri, page, route)
    cached = await cachedSourceImage(store, key, sourceBodyImageCacheKey(key, entry, fingerprint),
      key + ':processing:' + fingerprint)
  }
  checkDemand()
  if (!cached.imagePath || fingerprint !== sourceImageProcessingFingerprint(id)) return undefined
  const metadata = cachedImageProcessing(cached)
  if (metadata === undefined && (processed || source.requiredImageDecode !== undefined ||
    entry.requiredImageDecodes?.length || canDiscoverSourceImageProcessing(presentation.snapshot, id))) return undefined
  if (processed) source.requiredImageDecodeResolved = true
  else if (metadata) retainRequiredDecode(source, metadata.requiredImageDecode ?? undefined)
  retainCachedProcessing(source, metadata?.hint ?? undefined, fingerprint)
  void probeReaderImageFileSize(cached.imagePath, onSize)
  return prepareSourcePagePresentation(source, cached.imagePath, context, presentation, false, checkDemand)
}

/** @throws 令牌、原图请求或必需还原失败时向下载流程传播。 */
async function fetchOfflineDownloadProcessedSource(source: ReaderPageRenderSource, entry: SourceRuntimeRegistryEntry,
  pageId: string, cancellation?: ReaderCancellation, guardId?: string): Promise<ArrayBuffer> {
  const settings = sourceSettingsFingerprint(appSourceSettingsStore.loadForSource(entry.sourceId))
  const tokenRevision = entry.authentication?.webToken === undefined ? '' : await loadSourceWebTokenRevision(entry)
  const current = (): boolean => !cancellation?.isCancelled() && sourceTextRequestCurrent(entry, settings) &&
    (tokenRevision.length === 0 || sourceWebTokenRevision(entry) === tokenRevision)
  if (!current()) throw new Error('source_required_decode_request_stale')
  const key = processedSourceImageCacheKey(entry, source.imageUri, pageId,
    sourceImageMangaRoute(source.sourceMangaUrl), settings, tokenRevision)
  const cached = await readerImageCacheStore?.getReaderPage(key, key + ':processing')
  const processing = cachedImageProcessing(cached)
  const bytes = await readOfflineDownloadCache(cached?.imagePath)
  if (!current()) throw new Error('source_required_decode_request_stale')
  if (bytes !== undefined && processing !== undefined) {
    retainCachedProcessing(source, processing.hint ?? undefined, sourceImageProcessingFingerprint(entry.sourceId))
    if (source.requiredImageDecode !== undefined || processing.requiredImageDecode !== null) source.requiredImageDecodeResolved = true
    return bytes
  }
  const request = await resolveSourceRuntimeImageRequest(entry.sourceId, source.imageUri, pageId, source.sourceMangaUrl,
    undefined, guardId, false)
  if (request === undefined || !current()) throw new Error('source_required_decode_request_stale')
  let restored = bytes
  if (restored === undefined) {
    const wire = request.body ?? await downloadReaderRemoteBytesWithRetry(request.url, request.headers, entry.sourceId,
      request.dnsOverride, request.responseErrors, cancellation)
    cancellation?.check()
    restored = await restoreSourceProcessorResponse(wire, request, entry)
  }
  if (!current()) throw new Error('source_required_decode_request_stale')
  retainCachedProcessing(source, request.imageProcessing, sourceImageProcessingFingerprint(entry.sourceId))
  if (source.requiredImageDecode !== undefined || request.requiredImageDecode !== undefined) source.requiredImageDecodeResolved = true
  return restored
}

/** @throws 书源原图请求或必需还原失败时向下载流程传播。 */
async function fetchOfflineDownloadSource(source: ReaderPageRenderSource, sourceId: string,
  pageId: string, cancellation?: ReaderCancellation, guardId?: string): Promise<ArrayBuffer | undefined> {
  const entry = appSourceRuntimeRegistry.lookup(sourceId).entry
  if (entry?.requiredImageDecodes?.includes(SOURCE_IMAGE_PROCESSOR_KIND)) {
    return fetchOfflineDownloadProcessedSource(source, entry, pageId, cancellation, guardId)
  }
  const fingerprint = sourceImageProcessingFingerprint(sourceId)
  const key = sourceRemoteImageCacheKey(sourceId, source.imageUri, pageId, sourceImageMangaRoute(source.sourceMangaUrl))
  const bodyKey = sourceBodyImageCacheKey(key, entry, fingerprint)
  const cached = await readerImageCacheStore?.getReaderPage(bodyKey)
  const body = source.requiredImageDecode === undefined ? await readOfflineDownloadCache(cached?.imagePath) : undefined
  if (body !== undefined && fingerprint === sourceImageProcessingFingerprint(sourceId)) {
    // Source body responses cannot declare required decoding or optional processing hints.
    retainCachedProcessing(source, undefined, fingerprint)
    return body
  }
  const original = await readerImageCacheStore?.getReaderPage(key, key + ':processing:' + fingerprint)
  const processing = cachedImageProcessing(original)
  if (processing !== undefined) {
    const bytes = await readOfflineDownloadCache(original?.imagePath)
    if (bytes !== undefined && fingerprint === sourceImageProcessingFingerprint(sourceId)) {
      retainRequiredDecode(source, processing.requiredImageDecode ?? undefined)
      retainCachedProcessing(source, processing.hint ?? undefined, fingerprint)
      return bytes
    }
  }

  // Older cached originals may still need the descriptor for the offline manifest.
  cancellation?.check()
  const request = await resolveSourceRuntimeImageRequest(sourceId, source.imageUri, pageId, source.sourceMangaUrl,
    undefined, guardId, false)
  cancellation?.check()
  if (request === undefined) return undefined
  retainRequiredDecode(source, request.requiredImageDecode)
  retainCachedProcessing(source, request.imageProcessing, sourceImageProcessingFingerprint(sourceId))
  if (request.body !== undefined) return request.body
  const bytes = processing === undefined && fingerprint === sourceImageProcessingFingerprint(sourceId)
    ? await readOfflineDownloadCache(original?.imagePath) : undefined
  return bytes ?? downloadReaderRemoteBytesWithRetry(request.url, request.headers, sourceId,
    request.dnsOverride, request.responseErrors, cancellation)
}

/** @throws 原图读取、下载失败或取消时向下载流程传播。 */
export async function fetchReaderRemoteSourceBytes(source: ReaderPageRenderSource, context?: common.UIAbilityContext,
  cancellation?: ReaderCancellation): Promise<ArrayBuffer> {
  if (cancellation === undefined) return readOfflineDownloadSourceBytes(source, context)
  cancellation.check()
  const guardId = newSourceRuntimeOperationGuardId()
  const release = registerSourceRuntimeOperationGuard(guardId, (): boolean => !cancellation.isCancelled())
  try {
    return await waitForCancellableImageRead(readOfflineDownloadSourceBytes(source, context, cancellation, guardId), cancellation)
  } finally {
    release()
    const sourceId = source.sourceRuntimeId?.trim()
    if (sourceId !== undefined) clearSourceRejectedRequest(sourceId, guardId)
  }
}

/** @throws 原图读取或请求失败时向下载流程传播，不能保存不完整的图片。 */
async function readOfflineDownloadSourceBytes(source: ReaderPageRenderSource, context?: common.UIAbilityContext,
  cancellation?: ReaderCancellation, guardId?: string): Promise<ArrayBuffer> {
  if (source.kind === ReaderPageRenderKind.LOCAL_FILE_IMAGE || source.kind === ReaderPageRenderKind.SOURCE_TEXT_REQUEST) {
    const zipPage = parseComicZipPage(source.uri)
    if (zipPage !== undefined) return readComicZipPage(zipPage)
    // Downloads own the original bytes even when normal presentation has a
    // source-specific derivative. Text pages still use their existing renderer.
    const path = source.kind === ReaderPageRenderKind.LOCAL_FILE_IMAGE
      ? (source.sourceText === undefined ? source.imageUri : await cacheSourceTextPageImage(source.sourceText))
      : await fetchAndCacheReaderRemoteSource(source, context)
    if (source.requiredImageDecode !== undefined) return readSourceImageBytes(path)
    const file = fs.openSync(path, fs.OpenMode.READ_ONLY)
    try {
      const stat = fs.statSync(file.fd)
      const buffer = new ArrayBuffer(stat.size)
      let read = fs.readSync(file.fd, buffer)
      // Regular files may return a partial read. Continue without copying the common full-read path.
      if (read < 0 || read > stat.size || (read === 0 && stat.size > 0)) {
        throw new Error('offline_source_image_read_incomplete')
      }
      while (read < stat.size) {
        const chunk = new ArrayBuffer(Math.min(128 * 1024, stat.size - read))
        const count = fs.readSync(file.fd, chunk)
        if (count <= 0 || count > chunk.byteLength) throw new Error('offline_source_image_read_incomplete')
        new Uint8Array(buffer, read, count).set(new Uint8Array(chunk, 0, count))
        read += count
      }
      return buffer
    } finally {
      fs.closeSync(file)
    }
  }
  if (source.kind === ReaderPageRenderKind.REMOTE_URL_IMAGE) {
    const sourceId = source.sourceRuntimeId?.trim() ?? ''
    if (sourceId.length > 0 && source.pageId !== undefined) {
      const bytes = await fetchOfflineDownloadSource(source, sourceId, source.pageId, cancellation, guardId)
      if (bytes !== undefined) return bytes
    }
    cancellation?.check()
    const request = await resolveReaderRemoteRequest(source.imageUri, source, context)
    const cached = await readerImageCacheStore?.get(request.url, request.headers)
    const bytes = await readOfflineDownloadCache(cached)
    return bytes ?? request.fetch((headers?: RemoteImageCacheHeaders) =>
      downloadReaderRemoteBytesWithRetry(request.requestUrl, headers, sourceId,
        undefined, undefined, cancellation, request.suwayomi !== undefined))
  }
  throw new Error('reader_page_source_unavailable')
}
