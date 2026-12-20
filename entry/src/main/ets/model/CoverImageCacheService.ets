import { withLocalNameFallback } from '../remote/LocalNameRequest'
import { requestSourceRcpHop } from '../sourceRuntime/SourceRcpTransport'
import { comicZipPageFilename, parseComicZipPage, readComicZipPage } from '../import/ComicZipPage'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { common } from '@kit.AbilityKit'
import { BusinessError } from '@kit.BasicServicesKit'
import { http } from '@kit.NetworkKit'
import { ComicSourceKind } from './ComicModels'
import {
  RemoteImageCacheHeaders,
  RemoteImageCacheStats,
  RemoteImageCacheStore,
} from './RemoteImageCacheStore'
import {
  KavitaServerRecord,
  KomgaServerRecord,
  OpdsServerRecord,
  RemoteServerStore,
  WebDavServerRecord,
} from './RemoteServerStore'
import { KomgaHeaders } from '../remote/KomgaClient'
import type { SuwayomiClient } from '../remote/SuwayomiClient'
import { privateLibraryHttpUrl, privateLibraryOrigin } from '../remote/PrivateLibraryRequest'

const COVER_IMAGE_CACHE_DIRECTORY_NAME: string = 'cover-image-cache'
const COVER_IMAGE_CACHE_MAX_BYTES: number = 96 * 1024 * 1024

export interface CoverImageRequest {
  uri: string
  identity: string
  sourceKind?: ComicSourceKind
  remoteServerId?: string
}

class EmptyCoverHttpHeader {
}

class ResolvedCoverImageRequest {
  url: string
  cacheNamespace: string
  headers: RemoteImageCacheHeaders | undefined
  suwayomi?: SuwayomiClient

  constructor(url: string, cacheNamespace: string, headers?: RemoteImageCacheHeaders) {
    this.url = url
    this.cacheNamespace = cacheNamespace
    this.headers = headers
  }
}

let coverImageCacheStore: RemoteImageCacheStore | null = null
const coverImageInFlight: Map<string, Promise<string>> = new Map<string, Promise<string>>()

function isRemoteHttpUri(uri: string): boolean {
  const normalized = uri.toLocaleLowerCase()
  return normalized.startsWith('http://') || normalized.startsWith('https://')
}

function isDirectLocalUri(uri: string): boolean {
  const normalized = uri.toLocaleLowerCase()
  return normalized.startsWith('file://') || normalized.startsWith('mock://')
}

function isRemoteServerSourceKind(sourceKind: ComicSourceKind | undefined): boolean {
  return sourceKind === ComicSourceKind.KOMGA_REMOTE ||
    sourceKind === ComicSourceKind.KAVITA_REMOTE ||
    sourceKind === ComicSourceKind.SUWAYOMI_REMOTE ||
    sourceKind === ComicSourceKind.WEBDAV_REMOTE ||
    sourceKind === ComicSourceKind.OPDS_REMOTE
}

function resolveServerUri(uri: string, prefix: string): string {
  if (isRemoteHttpUri(uri)) {
    return uri
  }
  const normalizedPrefix = prefix.trim()
  if (normalizedPrefix.length === 0) {
    return uri
  }
  return `${normalizedPrefix.endsWith('/') ? normalizedPrefix : `${normalizedPrefix}/`}${uri.replace(/^\/+/, '')}`
}

export function privateServerHeadersForRequest(
  requestUri: string,
  serverBaseUrl: string,
  headers: KomgaHeaders,
): RemoteImageCacheHeaders | undefined {
  // Relative metadata is resolved against its configured server. An absolute
  // URL may instead be a CDN or another host, which must never receive that
  // private server's credentials.
  if (!isRemoteHttpUri(requestUri)) {
    return imageHeaders(headers)
  }
  const requestOrigin = privateLibraryOrigin(requestUri)
  const serverOrigin = privateLibraryOrigin(serverBaseUrl)
  if (requestOrigin.length === 0 || requestOrigin !== serverOrigin) {
    return undefined
  }
  return imageHeaders(headers)
}

// Only retry a rejected Bearer GET, once, on the original session. An old
// response must never load credentials for a newly selected account.
/** @throws 图片获取失败，或原会话已关闭时向封面、阅读与下载入口传播。 */
export async function fetchSuwayomiImage(client: SuwayomiClient, url: string,
  load: (headers?: RemoteImageCacheHeaders) => Promise<ArrayBuffer>): Promise<ArrayBuffer> {
  // The cache lookup can outlive a session. Bind the actual request to the
  // original client again, even if a cache key already included its headers.
  if (!url.startsWith(client.baseUrl.replace(/\/$/, '') + '/api/v1/')) throw new Error('cover_image_suwayomi_invalid')
  const headers = privateServerHeadersForRequest(url, client.baseUrl, await client.imageHeaders())
  try {
    return await load(headers)
  } catch (error) {
    const rejected = headers?.['Authorization']
    const message = (error as Error).message
    if (!rejected?.startsWith('Bearer ') ||
      (message !== 'cover_image_http_401' && message !== 'reader_remote_image_http_401')) throw error as Error
    return load(privateServerHeadersForRequest(url, client.baseUrl, await client.imageHeaders(rejected)))
  }
}

function matchingServerId(configuredServerId: string, requestedServerId?: string): boolean {
  const requested = requestedServerId?.trim() ?? ''
  // A typed remote comic must identify its own server. Applying the current
  // server's credentials to an older record with no ID can both fail and leak
  // credentials to an unrelated absolute cover URL.
  return requested.length > 0 && configuredServerId === requested
}

function imageHeaders(headers: KomgaHeaders): RemoteImageCacheHeaders | undefined {
  const out: RemoteImageCacheHeaders = {}
  if (headers.cookie) out['Cookie'] = headers.cookie
  if (headers.authorization !== undefined && headers.authorization.length > 0) {
    out['Authorization'] = headers.authorization
  }
  if (headers.accept !== undefined && headers.accept.length > 0) {
    out['Accept'] = headers.accept
  }
  if (headers.contentType !== undefined && headers.contentType.length > 0) {
    out['Content-Type'] = headers.contentType
  }
  if (headers.xApiKey !== undefined && headers.xApiKey.length > 0) {
    out['X-API-Key'] = headers.xApiKey
  }
  if (headers.xAuthToken !== undefined && headers.xAuthToken.length > 0) {
    out['X-Auth-Token'] = headers.xAuthToken
  }
  return Object.keys(out).length > 0 ? out : undefined
}

function cacheNamespaceFor(request: CoverImageRequest, url: string): string {
  const sourceKind = request.sourceKind ?? ComicSourceKind.PRIVATE_LIBRARY
  const serverId = request.remoteServerId?.trim() ?? ''
  const identity = request.identity.trim().length > 0 ? request.identity.trim() : request.uri
  return `cover:${sourceKind}:${serverId}:${identity}:${url}`
}

// OPDS and WebDAV can expose expiring image URLs. History only reuses
// artwork seen in the browser. It must not walk a directory, load a manifest
// or keep a signed URL just to paint a row.
export const PRIVATE_HISTORY_COVER = 'koma-history-cover:cached'

function historyCoverKey(kind: ComicSourceKind, server: string, workId: string): string {
  return `private-history:${kind}:${server}:${workId}`
}

export function rememberPrivateHistoryCover(context: common.UIAbilityContext, workId: string,
  request: CoverImageRequest, baseUrl: string = ''): void {
  const kind = request.sourceKind
  const server = request.remoteServerId
  if (!server || !request.uri) return
  if (kind === ComicSourceKind.KAVITA_REMOTE) {
    if (!baseUrl) return
  } else if ((kind !== ComicSourceKind.OPDS_REMOTE && kind !== ComicSourceKind.WEBDAV_REMOTE) ||
    !isRemoteHttpUri(request.uri)) return
  const alias = historyCoverKey(kind, server, workId)
  // Cache initialization and writes are best effort. Neither may gate opening the reader.
  void Promise.resolve().then((): Promise<void> => {
    const seed = kind === ComicSourceKind.KAVITA_REMOTE
      ? kavitaCoverTarget(request, server, baseUrl).cacheNamespace : cacheNamespaceFor(request, request.uri)
    return cacheStoreFor(context).rememberReference(alias, seed)
  }).catch((): void => {
    DiagnosticLogger.warn('cover_image_cache', 'history_reference_failed', 'Unable to cache history cover reference')
  })
}

function configuredCoverRequest(
  request: CoverImageRequest,
  url: string,
  headers?: RemoteImageCacheHeaders,
): ResolvedCoverImageRequest {
  return new ResolvedCoverImageRequest(url, cacheNamespaceFor(request, url), headers)
}

async function resolveKomgaCoverRequest(
  store: RemoteServerStore,
  request: CoverImageRequest,
): Promise<ResolvedCoverImageRequest> {
  const record: KomgaServerRecord | undefined = await store.loadKomga()
  if (record === undefined || !matchingServerId(record.server.id, request.remoteServerId)) {
    throw new Error('cover_image_komga_server_unavailable')
  }
  const baseUrl = privateLibraryHttpUrl(record.server.baseUrl)
  const url = resolveServerUri(privateLibraryHttpUrl(request.uri), baseUrl)
  return configuredCoverRequest(
    request,
    url,
    privateServerHeadersForRequest(url, baseUrl, store.getKomgaImageHeaders(record)),
  )
}

async function resolveKavitaCoverRequest(
  store: RemoteServerStore,
  request: CoverImageRequest,
): Promise<ResolvedCoverImageRequest> {
  const record: KavitaServerRecord | undefined = await store.loadKavita()
  if (record === undefined || !matchingServerId(record.server.id, request.remoteServerId)) {
    throw new Error('cover_image_kavita_server_unavailable')
  }
  const target = kavitaCoverTarget(request, record.server.id, record.server.baseUrl)
  target.headers = privateServerHeadersForRequest(target.url, record.server.baseUrl, store.getKavitaImageHeaders(record))
  return target
}

// A versioned filename and an unversioned API URL are different cache keys.
// Remember the exact revision shown when reading, even if the network later fails.
function kavitaCoverTarget(request: CoverImageRequest, serverId: string, baseUrl: string): ResolvedCoverImageRequest {
  let url = resolveServerUri(privateLibraryHttpUrl(request.uri), privateLibraryHttpUrl(baseUrl))
  const internalCoverName = !isRemoteHttpUri(request.uri) && !request.uri.includes('/')
  if (internalCoverName) {
    // Kavita's coverImage is a cache filename, not a relative HTTP endpoint.
    // Existing callers supply either the series ID or its server-qualified comic ID.
    const prefix = `kavita:${serverId}:series:`
    const seriesId = request.identity.startsWith(prefix)
      ? request.identity.substring(prefix.length)
      : request.identity
    if (!/^[1-9][0-9]*$/.test(seriesId)) {
      throw new Error('cover_image_kavita_series_unavailable')
    }
    url = resolveServerUri(`api/Image/series-cover?seriesId=${seriesId}`, privateLibraryHttpUrl(baseUrl))
  }
  // Retain the server's cover revision in the cache identity when the endpoint is stable.
  const namespace = cacheNamespaceFor(request, url) + (internalCoverName ? `:${request.uri}` : '')
  return new ResolvedCoverImageRequest(url, namespace)
}

async function resolveWebDavCoverRequest(
  store: RemoteServerStore,
  request: CoverImageRequest,
): Promise<ResolvedCoverImageRequest> {
  const record: WebDavServerRecord | undefined = await store.loadWebDav()
  if (record === undefined || !matchingServerId(record.server.id, request.remoteServerId)) {
    throw new Error('cover_image_webdav_server_unavailable')
  }
  const url = resolveServerUri(privateLibraryHttpUrl(request.uri), privateLibraryHttpUrl(record.server.baseUrl))
  return configuredCoverRequest(
    request,
    url,
    privateServerHeadersForRequest(url, record.server.baseUrl, store.getWebDavImageHeaders(record)),
  )
}

async function resolveOpdsCoverRequest(
  store: RemoteServerStore,
  request: CoverImageRequest,
): Promise<ResolvedCoverImageRequest> {
  const record: OpdsServerRecord | undefined = await store.loadOpds()
  if (record === undefined || !matchingServerId(record.server.id, request.remoteServerId)) {
    throw new Error('cover_image_opds_server_unavailable')
  }
  const url = resolveServerUri(privateLibraryHttpUrl(request.uri), privateLibraryHttpUrl(record.server.rootUrl))
  return configuredCoverRequest(
    request,
    url,
    privateServerHeadersForRequest(url, record.server.rootUrl, store.getOpdsImageHeaders(record)),
  )
}

/** @throws 无法取得对应服务器的封面时，由封面组件处理占位和重试。 */
async function resolveCoverRequest(
  context: common.UIAbilityContext,
  request: CoverImageRequest,
): Promise<ResolvedCoverImageRequest> {
  // Local and mock covers are already concrete image sources. Never append a
  // private-server base URL to them merely because their comic came from one.
  // Relative remote cover paths intentionally continue below so the matching
  // server's base URL and credentials can resolve them.
  if (isDirectLocalUri(request.uri)) {
    return configuredCoverRequest(request, request.uri)
  }
  // Legacy generic private-library records may contain a non-runtime image
  // URL but no typed server identity. Treat them as ordinary URLs instead of
  // guessing which configured server owns their credentials.
  if (!isRemoteServerSourceKind(request.sourceKind)) {
    return configuredCoverRequest(request, request.uri)
  }
  const store = new RemoteServerStore(context)
  if (request.sourceKind === ComicSourceKind.KOMGA_REMOTE) {
    return resolveKomgaCoverRequest(store, request)
  }
  if (request.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE) {
    if (!/^api\/v1\/manga\/[1-9]\d*\/thumbnail$/.test(request.uri) &&
      !/^api\/v1\/extension\/icon\/[A-Za-z0-9_]+(?:\.[A-Za-z0-9_]+)+$/.test(request.uri)) {
      throw new Error('cover_image_suwayomi_invalid')
    }
    const client = await store.suwayomiClient(request.remoteServerId ?? '')
    const url = resolveServerUri(request.uri, client.baseUrl)
    // The cache key includes the server/account, work identity and exact URL.
    // Opening a downloaded book after a cold start must not need a new login
    // to display a thumbnail already in this account's cache.
    const target = configuredCoverRequest(request, url)
    target.suwayomi = client
    return target
  }
  if (request.sourceKind === ComicSourceKind.KAVITA_REMOTE) {
    return resolveKavitaCoverRequest(store, request)
  }
  if (request.sourceKind === ComicSourceKind.WEBDAV_REMOTE) {
    return resolveWebDavCoverRequest(store, request)
  }
  if (request.sourceKind === ComicSourceKind.OPDS_REMOTE) {
    return resolveOpdsCoverRequest(store, request)
  }
  return configuredCoverRequest(request, request.uri)
}

function httpHeaders(headers?: RemoteImageCacheHeaders): Object {
  if (headers === undefined || Object.keys(headers).length === 0) {
    return new EmptyCoverHttpHeader()
  }
  return headers as Object
}

async function downloadCoverBytes(url: string, headers?: RemoteImageCacheHeaders, sameServerOnly: boolean = false): Promise<ArrayBuffer> {
  const request = http.createHttp()
  try {
    const ordinary = async (): Promise<ArrayBuffer> => {
      const response = await request.request(url, {
        method: http.RequestMethod.GET,
        expectDataType: http.HttpDataType.ARRAY_BUFFER,
        usingCache: false,
        usingProtocol: sameServerOnly ? http.HttpProtocol.HTTP1_1 : undefined,
        maxRedirects: sameServerOnly ? 0 : undefined,
        header: httpHeaders(headers),
        readTimeout: 15000,
        connectTimeout: 10000,
      })
      if (response.responseCode !== 200) {
        DiagnosticLogger.warn('cover_image_cache_service', 'http_status_failed', `[CoverCache] step=http_status_failed status=${response.responseCode}`)
        throw new Error(`cover_image_http_${response.responseCode}`)
      }
      return response.result as ArrayBuffer
    }
    if (!sameServerOnly) return await ordinary()
    return await withLocalNameFallback<ArrayBuffer>(url, ordinary, async (ip: string): Promise<ArrayBuffer> => {
      const response = await requestSourceRcpHop(url, 'GET', headers ?? {}, '', 15000,
        (): boolean => true, { ip, preferHttp11: true, maxBytes: 50 * 1024 * 1024 })
      if (response.status !== 200) throw new Error(`cover_image_http_${response.status}`)
      return response.bytes
    })
  } catch (error) {
    if (/^cover_image_http_\d+$/.test((error as Error).message)) throw error as Error
    const businessError = error as BusinessError
    DiagnosticLogger.warn('cover_image_cache_service', 'http_request_failed', `[CoverCache] step=http_request_failed code=${businessError.code === undefined ? 'unknown' : businessError.code}`)
    throw new Error(`cover_image_fetch_failed_${businessError.code === undefined ? 'unknown' : businessError.code}`)
  } finally {
    request.destroy()
  }
}

function cacheStoreFor(context: common.UIAbilityContext): RemoteImageCacheStore {
  if (coverImageCacheStore === null) {
    // A reused shelf card can be the first caller. Load the manifest on a
    // worker while lookups wait on the cache queue, including the first hit.
    coverImageCacheStore = new RemoteImageCacheStore(context.cacheDir, COVER_IMAGE_CACHE_DIRECTORY_NAME, true, true)
  }
  return coverImageCacheStore
}

export function getCoverImageCacheStats(context: common.UIAbilityContext): Promise<RemoteImageCacheStats> {
  return cacheStoreFor(context).stats()
}

export async function clearCoverImageCache(context: common.UIAbilityContext): Promise<RemoteImageCacheStats> {
  const store = cacheStoreFor(context)
  await store.clear()
  return store.stats()
}

export async function invalidateCachedCoverImagePath(context: common.UIAbilityContext, path: string): Promise<boolean> {
  return cacheStoreFor(context).invalidatePath(path)
}

/**
 * Resolves an image through an explicit cover request rather than Reader's mutable
 * session headers. Local and mock URIs remain direct image sources.
 * @throws 缓存和原图均不可用时由封面、离线下载或增强入口处理。
 */
export async function resolveCachedCoverImage(
  context: common.UIAbilityContext,
  request: CoverImageRequest,
): Promise<string> {
  if (request.uri === PRIVATE_HISTORY_COVER) {
    if (!request.remoteServerId || (request.sourceKind !== ComicSourceKind.OPDS_REMOTE &&
      request.sourceKind !== ComicSourceKind.WEBDAV_REMOTE && request.sourceKind !== ComicSourceKind.KAVITA_REMOTE)) {
      throw new Error('history_cover_unavailable')
    }
    const alias = historyCoverKey(request.sourceKind, request.remoteServerId, request.identity)
    const path = await cacheStoreFor(context).getReferencedImage(alias)
    if (path) return path
    // A previous installation may have no reference. Only Kavita exposes a
    // stable series endpoint here. Never probe a WebDAV directory or OPDS feed.
    if (request.sourceKind !== ComicSourceKind.KAVITA_REMOTE || !/^[1-9][0-9]*$/.test(request.identity)) {
      throw new Error('history_cover_unavailable')
    }
    request = { uri: 'api/Image/series-cover?seriesId=' + request.identity, identity: request.identity,
      sourceKind: request.sourceKind, remoteServerId: request.remoteServerId }
  }
  const page = parseComicZipPage(request.uri)
  if (page !== undefined) {
    const cache = cacheStoreFor(context)
    const path = await cache.getOrFetch(comicZipPageFilename(page), undefined, () => readComicZipPage(page), request.uri)
    void cache.evictIfOver(COVER_IMAGE_CACHE_MAX_BYTES)
    return path
  }
  const resolved = await resolveCoverRequest(context, request)
  if (!isRemoteHttpUri(resolved.url)) {
    return resolved.url
  }
  const cache = cacheStoreFor(context)
  const cached = await cache.get(resolved.url, resolved.headers, resolved.cacheNamespace)
  if (cached !== undefined && cached.length > 0) {
    return cached
  }
  const existing = coverImageInFlight.get(resolved.cacheNamespace)
  if (existing !== undefined) {
    return existing
  }
  const response = resolved.suwayomi ? fetchSuwayomiImage(resolved.suwayomi, resolved.url,
    (headers?: RemoteImageCacheHeaders): Promise<ArrayBuffer> => downloadCoverBytes(resolved.url, headers, true)) :
    downloadCoverBytes(resolved.url, resolved.headers)
  const loading = response
    .then((bytes: ArrayBuffer): Promise<string> => {
      return cache.put(resolved.url, resolved.headers, bytes, resolved.cacheNamespace)
    })
    .then((path: string): string => {
      void cache.evictIfOver(COVER_IMAGE_CACHE_MAX_BYTES)
      return path
    })
  coverImageInFlight.set(resolved.cacheNamespace, loading)
  try {
    return await loading
  } finally {
    if (coverImageInFlight.get(resolved.cacheNamespace) === loading) {
      coverImageInFlight.delete(resolved.cacheNamespace)
    }
  }
}
