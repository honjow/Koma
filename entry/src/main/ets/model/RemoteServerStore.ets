import { withLocalNameFallback } from '../remote/LocalNameRequest'
import { requestSourceRcpHop, sourceRcpResponseText } from '../sourceRuntime/SourceRcpTransport'
import { SuwayomiClient } from '../remote/SuwayomiClient'
import { normalizeSuwayomiUrl, readableSuwayomiUrl, validSuwayomiUrl, SuwayomiAuth, SuwayomiCredential, SuwayomiRecord, SuwayomiServer } from '../remote/SuwayomiModels'
import { PrivateLibraryRequestError } from '../remote/PrivateLibraryRequest'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { WebDavLibraryClient } from './WebDavLibraryClient'
import type { BackupUndo } from './BackupUndo'
import type { SuwayomiBackupIds } from './BackupSelection'
import { BackupRestoreActivity } from './BackupRestoreActivity'
import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { buffer, util } from '@kit.ArkTS'
import { asset } from '@kit.AssetStoreKit'
import { sha256Hex } from '../Sha256'
import { BusinessError } from '@kit.BasicServicesKit'
import { http } from '@kit.NetworkKit'
import { AppStrings } from '../i18n/AppStrings'
import { appMembership } from '../membership/MembershipService'
import {
  KomgaAuthKind,
  KomgaResolvedCredential,
  KomgaServerConfig,
} from '../remote/KomgaModels'
import {
  buildKomgaAuthHeaders,
  KomgaClient,
  KomgaHeaders,
  KomgaHttpAdapter,
  KomgaHttpRequest,
  KomgaHttpResponse,
  komgaHeadersToHttpHeaderObject,
  normalizeKomgaBaseUrl,
} from '../remote/KomgaClient'
import {
  KavitaClient,
  KavitaHeaders,
  KavitaHttpAdapter,
  KavitaHttpRequest,
  KavitaHttpResponse,
  kavitaHeadersToHttpHeaderObject,
  normalizeKavitaBaseUrl,
} from '../remote/KavitaClient'
import {
  KavitaResolvedCredential,
  KavitaServerConfig,
} from '../remote/KavitaModels'
import {
  buildWebDavAuthHeaders,
  WebDavClient,
  WebDavHeaders,
  WebDavHttpAdapter,
  WebDavHttpRequest,
  WebDavHttpResponse,
  normalizeWebDavBaseUrl,
  webDavHeadersToHttpHeaderObject,
} from '../remote/WebDavClient'
import {
  WebDavAuthKind,
  WebDavResolvedCredential,
  WebDavServerConfig,
} from '../remote/WebDavModels'
import {
  OpdsClient,
  OpdsHeaders,
  OpdsHttpAdapter,
  OpdsHttpRequest,
  OpdsHttpResponse,
  normalizeOpdsRootUrl,
  opdsHeadersToHttpHeaderObject,
} from '../remote/OpdsParser'
import { OpdsVersion } from '../remote/OpdsModels'

export const REMOTE_SERVER_STORE_NAME: string = 'koma_remote_servers_v1'
export const REMOTE_SERVER_ENDPOINT_IDENTITIES_KEY: string = 'server.endpoint-identities'
export const KOMGA_SERVER_KEY: string = 'komga.server'
export const KOMGA_CREDENTIAL_KEY: string = 'komga.credential'
export const SUWAYOMI_SERVER_KEY: string = 'suwayomi.server'
const SUWAYOMI_CREDENTIAL_KEY: string = 'suwayomi.credential'
const SUWAYOMI_REF: string = 'suwayomi-default-credential'
export const KAVITA_SERVER_KEY: string = 'kavita.server'
export const KAVITA_CREDENTIAL_KEY: string = 'kavita.credential'
export const WEBDAV_SERVER_KEY: string = 'webdav.server'
export const WEBDAV_CREDENTIAL_KEY: string = 'webdav.credential'
export const OPDS_SERVER_KEY: string = 'opds.server'
export const OPDS_CREDENTIAL_KEY: string = 'opds.credential'
const DEFAULT_KOMGA_CREDENTIAL_REF: string = 'komga-default-credential'
const DEFAULT_KAVITA_CREDENTIAL_REF: string = 'kavita-default-credential'
const DEFAULT_WEBDAV_CREDENTIAL_REF: string = 'webdav-default-credential'
const DEFAULT_OPDS_CREDENTIAL_REF: string = 'opds-default-credential'
const REMOTE_SERVER_CREDENTIAL_ASSET_GROUP_ID: string = 'koma_remote_server_credentials'
const REMOTE_SERVER_CREDENTIAL_ASSET_ALIAS_PREFIX: string = 'koma.remote-server'

export interface KomgaServerDraft {
  baseUrl: string
  authKind: KomgaAuthKind
  apiKey?: string
  username?: string
  password?: string
  preserveSavedCredentials?: boolean
}

export interface KomgaServerRecord {
  server: KomgaServerConfig
  credential?: KomgaResolvedCredential
}

export interface KavitaServerDraft {
  baseUrl: string
  apiKey?: string
}

export interface KavitaServerRecord {
  server: KavitaServerConfig
  credential: KavitaResolvedCredential
}

// An unencrypted restore may have the endpoint without the secure Auth Key.
// Only the form and connection status may use this incomplete record.
export interface KavitaServerSettings {
  server: KavitaServerConfig
  credential?: KavitaResolvedCredential
}

export interface WebDavServerDraft {
  baseUrl: string
  username?: string
  password?: string
  rootPath?: string
  preserveSavedCredentials?: boolean
}

export interface WebDavServerRecord {
  server: WebDavServerConfig
  credential?: WebDavResolvedCredential
}

export interface OpdsServerDraft {
  rootUrl: string
  username?: string
  password?: string
  version?: OpdsVersion
  preserveSavedCredentials?: boolean
}

export interface OpdsServerConfig {
  id: string
  name: string
  rootUrl: string
  version?: OpdsVersion
  credentialRef?: string
}

export interface OpdsResolvedCredential {
  credentialRef: string
  basicToken?: string
}

export interface OpdsServerRecord {
  server: OpdsServerConfig
  credential?: OpdsResolvedCredential
}

interface StoredKomgaCredential {
  credentialRef: string
  basicToken?: string
  apiKey?: string
  sessionToken?: string
}

interface StoredKavitaCredential {
  credentialRef: string
  apiKey: string
}

interface StoredWebDavCredential {
  credentialRef: string
  basicToken?: string
}

interface StoredOpdsCredential {
  credentialRef: string
  basicToken?: string
}

export type RemoteServerAvailability = 'missing' | 'ready' | 'repair'
export type RemoteServerCredentialKind = 'komga' | 'kavita' | 'webdav' | 'opds' | 'suwayomi'

export interface RemoteServerBackupCredentials {
  komga?: KomgaServerRecord
  kavita?: KavitaServerRecord
  suwayomi?: SuwayomiRecord
  webdav?: WebDavServerRecord
  opds?: OpdsServerRecord
}

export interface RemoteServerEndpointIdentity {
  kind: RemoteServerCredentialKind
  endpointKey: string
  id: string
}

interface StoredRemoteServerIdentity {
  accountKey?: string
  authKind?: string
  id: string
  baseUrl?: string
  rootUrl?: string
}

interface CapturedLibraryLogin {
  previous?: string
}

type LibraryEndpoint = KomgaServerConfig | KavitaServerConfig | WebDavServerConfig | OpdsServerConfig
type LibraryLogin = KomgaResolvedCredential | KavitaResolvedCredential | WebDavResolvedCredential | OpdsResolvedCredential

// The secure-store alias is a fixed slot for each provider. A configuration
// may use its contents only when BOTH the endpoint and the login match. The
// public reference includes a random login ID, never a hash of a password or
// API key. Old constant references cannot establish ownership after restore.
/** @throws 服务器身份无效或摘要计算失败时中止凭据绑定。 */
function loginScope(kind: RemoteServerCredentialKind, server: LibraryEndpoint): string {
  const identity = server as StoredRemoteServerIdentity
  const url = kind === 'opds' ? identity.rootUrl : identity.baseUrl
  if (!identity.id || !url) throw new Error('Invalid remote login identity')
  const endpoint = normalizeRemoteServerEndpoint(kind, url)
  if (!endpoint) throw new Error('Invalid remote login address')
  const scope = JSON.stringify([kind, identity.id, endpoint, identity.authKind ?? ''])
  return sha256Hex(remoteCredentialUtf8Encode(scope)) + ':'
}

interface PreparedRemoteServerIdentity {
  id: string
  payload: string
}

export function parseRemoteServerEndpointIdentities(json: string): RemoteServerEndpointIdentity[] {
  if (json.length === 0) return []
  const identities = JSON.parse(json) as RemoteServerEndpointIdentity[]
  if (!Array.isArray(identities)) throw new Error('Invalid remote endpoint identities')
  identities.forEach((identity: RemoteServerEndpointIdentity, index: number): void => {
    if (identity === null || typeof identity !== 'object' ||
      !['komga', 'kavita', 'webdav', 'opds', 'suwayomi'].includes(identity.kind) ||
      typeof identity.endpointKey !== 'string' || !/^[0-9a-f]{64}$/.test(identity.endpointKey) ||
      typeof identity.id !== 'string' || identity.id.length === 0) {
      throw new Error('Invalid remote endpoint identity')
    }
    if (identities.some((other: RemoteServerEndpointIdentity, otherIndex: number): boolean =>
      otherIndex < index && (other.id === identity.id ||
        (other.kind === identity.kind && other.endpointKey === identity.endpointKey)))) {
      throw new Error('Conflicting remote endpoint identities')
    }
  })
  return identities
}

function normalizeRemoteServerEndpoint(kind: RemoteServerCredentialKind, endpoint: string): string {
  if (kind === 'suwayomi') return normalizeSuwayomiUrl(endpoint)
  if (kind === 'komga') return normalizeKomgaBaseUrl(endpoint)
  if (kind === 'kavita') return normalizeKavitaBaseUrl(endpoint)
  if (kind === 'webdav') return normalizeWebDavBaseUrl(endpoint)
  return normalizeOpdsRootUrl(endpoint)
}

/** @throws 服务地址身份摘要计算失败时向调用者传播。 */
function remoteServerEndpointKey(kind: RemoteServerCredentialKind, endpoint: string, accountKey: string = ''): string {
  const normalized = normalizeRemoteServerEndpoint(kind, endpoint)
  return sha256Hex(remoteCredentialUtf8Encode(kind === 'suwayomi' ? normalized + '\n' + accountKey : normalized))
}

/** @throws 地址校验或身份摘要失败时中止配置变更或备份恢复。 */
export function rememberRemoteServerEndpointIdentity(
  identities: RemoteServerEndpointIdentity[],
  kind: RemoteServerCredentialKind,
  payload: string,
): void {
  if (payload.length === 0) return
  const current = JSON.parse(payload) as StoredRemoteServerIdentity
  const rawEndpoint = kind === 'opds' ? current.rootUrl : current.baseUrl
  if (typeof current.id !== 'string' || current.id.length === 0 || typeof rawEndpoint !== 'string') {
    throw new Error('Invalid configured remote identity')
  }
  const endpoint = normalizeRemoteServerEndpoint(kind, rawEndpoint)
  if (endpoint.length === 0) throw new Error('Invalid configured remote endpoint')
  const endpointKey = remoteServerEndpointKey(kind, endpoint, current.accountKey)
  const remembered = identities.find((identity: RemoteServerEndpointIdentity): boolean => identity.kind === kind && identity.endpointKey === endpointKey)
  if (remembered !== undefined) {
    if (remembered.id !== current.id) throw new Error('Conflicting configured remote identity')
    return
  }
  if (identities.some((identity: RemoteServerEndpointIdentity): boolean => identity.id === current.id)) {
    throw new Error('Conflicting configured remote endpoint')
  }
  identities.push({ kind, endpointKey, id: current.id })
}

export interface RestoredSuwayomiIdentities {
  endpointIdentities: string
  suwayomiServer: string
  replacements: Map<string, string>
  conflicts: Set<string>
  // On a data-only restore keep the device's ledger, including other
  // providers. Only accounts actually referenced by imported rows may join it.
  unlinked?: RemoteServerEndpointIdentity[]
}

/**
 * A server-only restore does not replace local reading positions, queued
 * uploads or downloads. Reuse the local ID for the same endpoint AND account.
 * The importer attaches selected books and tasks to that same ID. Never
 * relabel a local row, outbox entry or file. Keep dormant accounts reachable.
 * @throws A reused ID cannot change owner, even for an inactive account.
 */
export function restoredSuwayomiIdentities(
  localIdentities: string, localServer: string, endpointIdentities: string, suwayomiServer: string,
  importingServers: boolean = true,
): RestoredSuwayomiIdentities {
  const replacements = new Map<string, string>()
  const conflicts = new Set<string>()
  if ((importingServers && !localIdentities && !localServer) ||
    (localIdentities === endpointIdentities && localServer === suwayomiServer)) {
    return { endpointIdentities, suwayomiServer, replacements, conflicts }
  }
  const local = parseRemoteServerEndpointIdentities(localIdentities)
  rememberRemoteServerEndpointIdentity(local, 'suwayomi', localServer)
  const incoming = parseRemoteServerEndpointIdentities(endpointIdentities)
  rememberRemoteServerEndpointIdentity(incoming, 'suwayomi', suwayomiServer)
  const server = suwayomiServer ? JSON.parse(suwayomiServer) as SuwayomiServer : undefined
  for (const entry of incoming) {
    const owner = local.find((row: RemoteServerEndpointIdentity): boolean => row.id === entry.id)
    if (owner && (owner.kind !== entry.kind || owner.endpointKey !== entry.endpointKey)) {
      if (importingServers) throw new Error('Conflicting restored remote identity')
      // Even an unselected configuration can establish that a selected
      // book belongs to a different account. Unrelated rows stay importable.
      if (entry.kind === 'suwayomi' || owner.kind === 'suwayomi') conflicts.add(entry.id)
    }
  }
  for (const previous of local) {
    if (previous.kind !== 'suwayomi') continue
    const next = incoming.find((row: RemoteServerEndpointIdentity): boolean =>
      row.kind === 'suwayomi' && row.endpointKey === previous.endpointKey)
    if (!next) {
      incoming.push(previous)
    } else if (next.id !== previous.id) {
      replacements.set(next.id, previous.id)
      if (server && server.id === next.id) {
        server.id = previous.id
        suwayomiServer = JSON.stringify(server)
      }
      next.id = previous.id
    }
  }
  if (!importingServers) {
    const known = new Set<string>(local.map((row: RemoteServerEndpointIdentity): string => row.id))
    const unlinked = incoming.filter((row: RemoteServerEndpointIdentity): boolean =>
      row.kind === 'suwayomi' && !known.has(row.id) && !conflicts.has(row.id))
    return { endpointIdentities: localIdentities, suwayomiServer: localServer, replacements, conflicts, unlinked }
  }
  return { endpointIdentities: incoming.length ? JSON.stringify(incoming) : endpointIdentities,
    suwayomiServer, replacements, conflicts }
}

export class RemoteServerDraftError extends Error {
  readonly resourceKey: string

  constructor(resourceKey: string) {
    super(AppStrings.get(resourceKey))
    this.resourceKey = resourceKey
  }
}

export function remoteServerDraftErrorKey(error: Object): string {
  return error instanceof RemoteServerDraftError ? error.resourceKey : ''
}

function remoteCredentialUtf8Encode(value: string): Uint8Array {
  return new Uint8Array(buffer.from(value, 'utf8').buffer)
}

/** @throws 凭据解码失败时交由安全存储读取流程报告。 */
function remoteCredentialUtf8Decode(bytes: Uint8Array): string {
  const exact = new Uint8Array(bytes.byteLength)
  exact.set(bytes)
  return buffer.from(exact.buffer).toString('utf8')
}

function remoteCredentialAssetAlias(kind: RemoteServerCredentialKind, credentialRef: string): string {
  return `${REMOTE_SERVER_CREDENTIAL_ASSET_ALIAS_PREFIX}.${kind}.${credentialRef}`
}

function remoteCredentialAssetIdentity(kind: RemoteServerCredentialKind, credentialRef: string): asset.AssetMap {
  const query: asset.AssetMap = new Map<asset.Tag, asset.Value>()
  query.set(asset.Tag.ALIAS, remoteCredentialUtf8Encode(remoteCredentialAssetAlias(kind, credentialRef)))
  query.set(asset.Tag.GROUP_ID, remoteCredentialUtf8Encode(REMOTE_SERVER_CREDENTIAL_ASSET_GROUP_ID))
  return query
}

function remoteCredentialAssetQuery(kind: RemoteServerCredentialKind, credentialRef: string): asset.AssetMap {
  const query = remoteCredentialAssetIdentity(kind, credentialRef)
  query.set(asset.Tag.DATA_LABEL_CRITICAL_1, remoteCredentialUtf8Encode(kind))
  query.set(asset.Tag.DATA_LABEL_CRITICAL_2, remoteCredentialUtf8Encode(credentialRef))
  return query
}

function remoteCredentialFailureCode(error: Object): string {
  const businessError = error as BusinessError
  const code = businessError?.code
  return Number.isSafeInteger(code) && code > 0 && code <= 2147483647 ? String(code) : 'unknown'
}

const REMOTE_SERVER_CONNECT_TIMEOUT_MS: number = 30000
const REMOTE_SERVER_READ_TIMEOUT_MS: number = 60000

// The login POST needs Jetty's first 303, including its replacement cookie.
// maxRedirects=0 loses that response (NetworkKit 2300047). As in the source
// transport, stop the redirect before the next hop, including same-host hops.
class SuwayomiLoginStop implements http.HttpInterceptor {
  interceptorType: http.InterceptorType = http.InterceptorType.REDIRECTION

  interceptorHandle(_request: http.HttpRequestContext, _response: http.HttpResponse): Promise<http.ChainContinue> {
    return Promise.resolve(false)
  }
}

function suwayomiHeader(header: Object, field: string): string {
  const fields = header as Record<string, Object>
  const key = Object.keys(fields).find((name: string): boolean => name.toLowerCase() === field)
  const raw = key === undefined ? undefined : fields[key]
  return typeof raw === 'string' ? raw : Array.isArray(raw) ? (raw as string[]).join('\n') : ''
}

// r2373 challenges a wrong Basic login with HTTP 404. A missing API route
// also returns 404, without a challenge. Only the former means bad credentials.
// Jetty rotates the session on the 303. Prefer this response's Set-Cookie
// (including an array from NetworkKit) over any pre-existing cookie jar.
function suwayomiResponseCookies(status: number, header: Object, cookies: string): string {
  if (status === 404 && /^\s*Basic(?:\s|$)/im.test(suwayomiHeader(header, 'www-authenticate'))) {
    throw new PrivateLibraryRequestError('credentials')
  }
  return suwayomiHeader(header, 'set-cookie') || cookies || ''
}

export class HarmonyHttpAdapter implements KomgaHttpAdapter {
  private provider: string
  constructor(provider: string = 'Komga') { this.provider = provider }

  async request(request: KomgaHttpRequest): Promise<KomgaHttpResponse> {
    const httpRequest = http.createHttp()
    const startedAt = Date.now()
    try {
      const formPost = this.provider === 'Suwayomi' && request.method === 'POST' &&
        request.url.endsWith('/login.html') && request.headers.contentType === 'application/x-www-form-urlencoded'
      if (formPost) {
        const chain = new http.HttpInterceptorChain()
        if (!chain.addChain([new SuwayomiLoginStop()]) || !chain.apply(httpRequest)) {
          throw new PrivateLibraryRequestError('network')
        }
      }
      const headers = komgaHeadersToHttpHeaderObject(request.headers)
      const ordinary = async (): Promise<KomgaHttpResponse> => {
        const response = await httpRequest.request(request.url, {
          method: request.method === 'POST' ? http.RequestMethod.POST : http.RequestMethod.GET,
          // A reverse proxy can negotiate h2 but fail framing (2300016) after
          // receiving a mutation. Choose HTTP/1.1 up front, never replay it.
          usingProtocol: this.provider === 'Suwayomi' ? http.HttpProtocol.HTTP1_1 : undefined,
          // A GraphQL login POST contains a password. Never replay it after a redirect.
          maxRedirects: this.provider === 'Suwayomi' && !formPost ? 0 : undefined,
          customMethod: request.method === 'PATCH' ? 'PATCH' : undefined,
          extraData: request.body,
          expectDataType: http.HttpDataType.STRING,
          usingCache: false,
          header: headers,
          readTimeout: REMOTE_SERVER_READ_TIMEOUT_MS,
          connectTimeout: REMOTE_SERVER_CONNECT_TIMEOUT_MS,
        })
        const body = typeof response.result === 'string' ? response.result : JSON.stringify(response.result)
        console.info(`[${this.provider}] step=http status=${response.responseCode} elapsed=${Date.now() - startedAt}`)
        return {
          status: response.responseCode,
          cookies: this.provider === 'Suwayomi' ?
            suwayomiResponseCookies(response.responseCode, response.header, response.cookies) : undefined,
          body,
        }
      }
      if (this.provider !== 'Suwayomi') return await ordinary()
      return await withLocalNameFallback<KomgaHttpResponse>(request.url, ordinary, async (ip: string): Promise<KomgaHttpResponse> => {
        const response = await requestSourceRcpHop(request.url, request.method, headers as Record<string, string>,
          request.body ?? '', REMOTE_SERVER_READ_TIMEOUT_MS, (): boolean => true,
          { ip, preferHttp11: true, maxBytes: 100 * 1024 * 1024 })
        const cookies = suwayomiResponseCookies(response.status, response.headers, '')
        try {
          return { status: response.status, cookies, body: sourceRcpResponseText(response.bytes) }
        } catch (_error) {
          throw new PrivateLibraryRequestError('response')
        }
      })
    } catch (error) {
      if (error instanceof PrivateLibraryRequestError) throw error
      const e = error as BusinessError
      DiagnosticLogger.error('remote_server_store', 'http_error', `[${this.provider}] step=http_error code=${e.code}`)
      throw new PrivateLibraryRequestError('network', e.code)
    } finally {
      httpRequest.destroy()
    }
  }
}

export class KavitaHarmonyHttpAdapter implements KavitaHttpAdapter {
  async request(request: KavitaHttpRequest): Promise<KavitaHttpResponse> {
    const httpRequest = http.createHttp()
    const startedAt = Date.now()
    try {
      const response = await httpRequest.request(request.url, {
        method: request.method === 'POST' ? http.RequestMethod.POST : http.RequestMethod.GET,
        extraData: request.body,
        expectDataType: http.HttpDataType.STRING,
        usingCache: false,
        header: kavitaHeadersToHttpHeaderObject(request.headers),
        readTimeout: REMOTE_SERVER_READ_TIMEOUT_MS,
        connectTimeout: REMOTE_SERVER_CONNECT_TIMEOUT_MS,
      })
      const body = typeof response.result === 'string' ? response.result : JSON.stringify(response.result)
      console.info(`[Kavita] step=http status=${response.responseCode} elapsed=${Date.now() - startedAt}`)
      return {
        status: response.responseCode,
        body,
      }
    } catch (error) {
      const e = error as BusinessError
      DiagnosticLogger.error('remote_server_store', 'http_error', `[Kavita] step=http_error code=${e.code}`)
      throw new PrivateLibraryRequestError('network', e.code)
    } finally {
      httpRequest.destroy()
    }
  }
}

export class WebDavHarmonyHttpAdapter implements WebDavHttpAdapter {
  async request(request: WebDavHttpRequest): Promise<WebDavHttpResponse> {
    const httpRequest = http.createHttp()
    const startedAt = Date.now()
    try {
      const options: http.HttpRequestOptions = {
        method: request.method === 'GET' ? http.RequestMethod.GET : http.RequestMethod.GET,
        customMethod: request.method === 'PROPFIND' ? 'PROPFIND' : undefined,
        extraData: request.body,
        expectDataType: http.HttpDataType.STRING,
        usingCache: false,
        header: webDavHeadersToHttpHeaderObject(request.headers),
        readTimeout: REMOTE_SERVER_READ_TIMEOUT_MS,
        connectTimeout: REMOTE_SERVER_CONNECT_TIMEOUT_MS,
      }
      const response = await httpRequest.request(request.url, options)
      const body = typeof response.result === 'string' ? response.result : JSON.stringify(response.result)
      console.info(`[WebDAV] step=http method=${request.method} status=${response.responseCode} elapsed=${Date.now() - startedAt}`)
      return {
        status: response.responseCode,
        body,
      }
    } catch (error) {
      const e = error as BusinessError
      DiagnosticLogger.error('remote_server_store', 'http_error', `[WebDAV] step=http_error method=${request.method} code=${e.code}`)
      throw new PrivateLibraryRequestError('network', e.code)
    } finally {
      httpRequest.destroy()
    }
  }
}

export class OpdsHarmonyHttpAdapter implements OpdsHttpAdapter {
  async request(request: OpdsHttpRequest): Promise<OpdsHttpResponse> {
    const httpRequest = http.createHttp()
    const startedAt = Date.now()
    try {
      const response = await httpRequest.request(request.url, {
        method: http.RequestMethod.GET,
        expectDataType: http.HttpDataType.STRING,
        usingCache: false,
        header: opdsHeadersToHttpHeaderObject(request.headers),
        readTimeout: REMOTE_SERVER_READ_TIMEOUT_MS,
        connectTimeout: REMOTE_SERVER_CONNECT_TIMEOUT_MS,
      })
      const body = typeof response.result === 'string' ? response.result : JSON.stringify(response.result)
      const headerObject = response.header as Record<string, Object>
      const contentTypeValue = headerObject['content-type'] ?? headerObject['Content-Type']
      const contentType = typeof contentTypeValue === 'string' ? contentTypeValue : undefined
      console.info(`[OPDS] step=http status=${response.responseCode} elapsed=${Date.now() - startedAt}`)
      return {
        status: response.responseCode,
        body,
        contentType,
      }
    } catch (error) {
      const e = error as BusinessError
      DiagnosticLogger.error('remote_server_store', 'http_error', `[OPDS] step=http_error code=${e.code}`)
      throw new PrivateLibraryRequestError('network', e.code)
    } finally {
      httpRequest.destroy()
    }
  }
}

export interface RemoteServerConfigurationSnapshot {
  endpointIdentities: string
  komgaServer: string
  kavitaServer: string
  suwayomiServer: string
  webDavServer: string
  opdsServer: string
}

interface RemoteServerPreferenceChange {
  key: string
  value?: string
}

interface RemoteServerPreferenceSnapshot {
  key: string
  exists: boolean
  value: preferences.ValueType
}

export class RemoteServerStore {
  private static operations: Map<string, Promise<void>> = new Map<string, Promise<void>>()
  private context: common.Context

  constructor(context: common.Context) {
    this.context = context
  }

  // Run inside ordered() so two protocol forms cannot reserve the same first connection.
  // Existing slots can be edited after expiry, and backup restoration retains its own restore contract.
  /** @throws 偏好读取失败或连接数量受限时向调用者传播。 */
  private async requireAvailableSlot(store: preferences.Preferences, key: string): Promise<void> {
    if (appMembership.hasProAccess() || (await store.get(key, '') as string).length > 0) return
    const hasConnection = (await store.get(KOMGA_SERVER_KEY, '') as string).length > 0 ||
      (await store.get(KAVITA_SERVER_KEY, '') as string).length > 0 ||
      (await store.get(SUWAYOMI_SERVER_KEY, '') as string).length > 0 ||
      (await store.get(WEBDAV_SERVER_KEY, '') as string).length > 0 ||
      (await store.get(OPDS_SERVER_KEY, '') as string).length > 0
    if (hasConnection && !appMembership.hasProAccess()) {
      throw new RemoteServerDraftError('membership_private_library_limit')
    }
  }

  exportConfiguration(): Promise<RemoteServerConfigurationSnapshot> {
    return this.ordered(async (): Promise<RemoteServerConfigurationSnapshot> => {
      const store = await this.preferences()
      return {
        endpointIdentities: await store.get(REMOTE_SERVER_ENDPOINT_IDENTITIES_KEY, '') as string,
        komgaServer: await store.get(KOMGA_SERVER_KEY, '') as string,
        suwayomiServer: await store.get(SUWAYOMI_SERVER_KEY, '') as string,
        kavitaServer: await store.get(KAVITA_SERVER_KEY, '') as string,
        webDavServer: await store.get(WEBDAV_SERVER_KEY, '') as string,
        opdsServer: await store.get(OPDS_SERVER_KEY, '') as string,
      }
    })
  }

  // Candidates stay outside the backup document until the snapshot has
  // been restricted to the user's selected rows. Never copy a credential.
  exportSuwayomiIdentities(): Promise<RemoteServerEndpointIdentity[]> {
    return this.ordered(async (): Promise<RemoteServerEndpointIdentity[]> => {
      const rows = await this.currentServerIdentities(await this.preferences(), SUWAYOMI_SERVER_KEY, 'suwayomi')
      return rows.filter((row: RemoteServerEndpointIdentity): boolean => row.kind === 'suwayomi')
        .map((row: RemoteServerEndpointIdentity): RemoteServerEndpointIdentity =>
          ({ kind: 'suwayomi', id: row.id, endpointKey: row.endpointKey }))
    })
  }

  // Fixed Asset aliases belong to a specific saved endpoint. Never bind the
  // backup's password to a different local URL or a replacement login.
  /** @throws 读取、校验或写入失败时向恢复事务传播，统一回滚。 */
  async importBackupCredentials(data: RemoteServerBackupCredentials, undo: BackupUndo,
    ids?: SuwayomiBackupIds): Promise<void> {
    if (!BackupRestoreActivity.isRestoring()) throw new Error('backup_restore_not_active')
    const store = await this.preferences()
    const replace = async (kind: RemoteServerCredentialKind, slot: string, payload: string): Promise<void> => {
      const previous = await this.readCredentialAssetPayload(kind, slot)
      undo.add(async (): Promise<void> => {
        if (previous === undefined) await this.deleteCredentialAsset(kind, slot)
        else await this.writeCredentialAsset(kind, slot, previous)
      })
      await this.writeCredentialAsset(kind, slot, payload, undo)
    }
    const library = async (kind: RemoteServerCredentialKind, key: string, slot: string, server: LibraryEndpoint,
      login?: LibraryLogin): Promise<void> => {
      if (!server || typeof server.id !== 'string') throw new Error('backup_content_invalid')
      if (login === undefined) return
      const scope = loginScope(kind, server)
      const saved = login as StoredKomgaCredential
      const fields = [saved.basicToken, saved.apiKey, saved.sessionToken]
      if (!saved || typeof saved.credentialRef !== 'string' || !saved.credentialRef.startsWith(scope) ||
        saved.credentialRef !== server.credentialRef || fields.some((field?: string): boolean =>
          field !== undefined && (typeof field !== 'string' || !field || /[\r\n\0]/.test(field))) ||
        (kind === 'kavita' ? !saved.apiKey : kind === 'komga' ? !fields.some((v?: string): boolean => !!v) : !saved.basicToken)) {
        throw new Error('backup_content_invalid')
      }
      const raw = await store.get(key, '') as string
      if (!raw) return
      const target = JSON.parse(raw) as LibraryEndpoint
      if (loginScope(kind, target) !== scope || target.credentialRef !== saved.credentialRef) return
      await replace(kind, slot, JSON.stringify(saved))
    }
    if (data.komga !== undefined) await library('komga', KOMGA_SERVER_KEY, DEFAULT_KOMGA_CREDENTIAL_REF,
      data.komga.server, data.komga.credential)
    if (data.kavita !== undefined) await library('kavita', KAVITA_SERVER_KEY, DEFAULT_KAVITA_CREDENTIAL_REF,
      data.kavita.server, data.kavita.credential)
    if (data.webdav !== undefined) await library('webdav', WEBDAV_SERVER_KEY, DEFAULT_WEBDAV_CREDENTIAL_REF,
      data.webdav.server, data.webdav.credential)
    if (data.opds !== undefined) await library('opds', OPDS_SERVER_KEY, DEFAULT_OPDS_CREDENTIAL_REF,
      data.opds.server, data.opds.credential)
    if (data.suwayomi !== undefined && data.suwayomi.credential !== undefined) {
      const server = data.suwayomi.server
      const credential = data.suwayomi.credential
      if (credential.credentialRef !== SUWAYOMI_REF || credential.serverId !== server.id ||
        credential.baseUrl !== server.baseUrl || !validSuwayomiUrl(server.baseUrl) ||
        credential.authKind !== server.authKind || !['basic', 'login', 'simple'].includes(server.authKind) ||
        typeof credential.username !== 'string' || !credential.username || typeof credential.password !== 'string' ||
        !credential.password || server.accountKey !== sha256Hex(remoteCredentialUtf8Encode(credential.username))) {
        throw new Error('backup_content_invalid')
      }
      const raw = await store.get(SUWAYOMI_SERVER_KEY, '') as string
      if (!raw) return
      const target = JSON.parse(raw) as SuwayomiServer
      if (target.id !== (ids?.server(server.id) ?? server.id) || target.accountKey !== server.accountKey ||
        target.authKind !== server.authKind || target.baseUrl !== server.baseUrl) return
      const restored = JSON.parse(JSON.stringify(credential)) as SuwayomiCredential
      restored.serverId = target.id
      await replace('suwayomi', SUWAYOMI_REF, JSON.stringify(restored))
      RemoteServerStore.closeSuwayomiSession()
    }
  }

  /** Read the configured endpoints and their matching credentials for an
   * encrypted backup. Legacy credentials are read without migrating storage. */
  exportBackupCredentials(): Promise<RemoteServerBackupCredentials> {
    return this.ordered(async (): Promise<RemoteServerBackupCredentials> => {
      return {
        komga: await this.readKomga(false),
        kavita: await this.readKavita(false),
        suwayomi: await this.readSuwayomi(),
        webdav: await this.readWebDav(false),
        opds: await this.readOpds(false),
      }
    })
  }

  // A bad credential in one private library must not hide the other servers.
  // Load with the same credential checks as the destination, separately for each kind.
  async availability(kind: RemoteServerCredentialKind): Promise<RemoteServerAvailability> {
    try {
      // Forms can still recover the URL after the secure asset was lost.
      // Only allow browsing if the normal request can build its credentials.
      if (kind === 'komga') {
        const record = await this.loadKomga()
        if (!record) return 'missing'
        buildKomgaAuthHeaders(record.server, record.credential)
      } else if (kind === 'suwayomi') {
        const record = await this.loadSuwayomi()
        if (!record) return 'missing'
        if (!validSuwayomiUrl(record.server.baseUrl)) return 'repair'
        if (record.server.authKind !== 'none' && !record.credential) return 'repair'
      } else if (kind === 'webdav') {
        const record = await this.loadWebDav()
        if (!record) return 'missing'
        buildWebDavAuthHeaders(record.server, record.credential)
      } else if (kind === 'opds') {
        const record = await this.loadOpds()
        if (!record) return 'missing'
        this.getOpdsAuthorization(record)
      } else {
        const settings = await this.loadKavitaSettings()
        if (!settings) return 'missing'
        if (!settings.credential) return 'repair'
      }
      return 'ready'
    } catch (_) {
      DiagnosticLogger.error('remote_server', 'availability_failed', `kind=${kind}`)
      return 'repair'
    }
  }

  async hasSavedConfiguration(kind: RemoteServerCredentialKind): Promise<boolean> {
    return this.ordered(async (): Promise<boolean> => {
      const store = await this.preferences()
      let key: string = KOMGA_SERVER_KEY
      if (kind === 'kavita') {
        key = KAVITA_SERVER_KEY
      } else if (kind === 'suwayomi') {
        key = SUWAYOMI_SERVER_KEY
      } else if (kind === 'webdav') {
        key = WEBDAV_SERVER_KEY
      } else if (kind === 'opds') {
        key = OPDS_SERVER_KEY
      }
      const payload = await store.get(key, '') as string
      return payload.length > 0
    })
  }

  async loadKomga(): Promise<KomgaServerRecord | undefined> {
    return this.ordered((): Promise<KomgaServerRecord | undefined> => this.readKomga())
  }

  /** @throws 配置或凭据读取失败不能视作未配置。 */
  private async readKomga(migrateLegacy: boolean = true): Promise<KomgaServerRecord | undefined> {
    const store = await this.preferences()
    const serverPayload = await store.get(KOMGA_SERVER_KEY, '') as string
    if (serverPayload.length === 0) {
      return undefined
    }
    const server = JSON.parse(serverPayload) as KomgaServerConfig
    if (server.credentialRef === undefined) {
      return { server }
    }
    const credentialPayload = await this.loadSecureCredentialPayload(
      store,
      KOMGA_CREDENTIAL_KEY,
      'komga',
      DEFAULT_KOMGA_CREDENTIAL_REF, server,
      migrateLegacy,
    )
    if (credentialPayload === undefined) {
      return { server }
    }
    const stored = JSON.parse(credentialPayload) as StoredKomgaCredential
    if (stored === undefined || stored.credentialRef !== server.credentialRef) {
      return { server }
    }
    return {
      server,
      credential: {
        credentialRef: stored.credentialRef,
        basicToken: stored.basicToken,
        apiKey: stored.apiKey,
        sessionToken: stored.sessionToken,
      },
    }
  }

  async saveKomga(draft: KomgaServerDraft): Promise<KomgaServerRecord> {
    return this.ordered(async (): Promise<KomgaServerRecord> => {
      const baseUrl = normalizeKomgaBaseUrl(draft.baseUrl)
      if (baseUrl.length === 0) {
        throw new RemoteServerDraftError('komga_error_missing_server_url')
      }
      const credential = await this.createCredential(draft, baseUrl)
      const store = await this.preferences()
      await this.requireAvailableSlot(store, KOMGA_SERVER_KEY)
      const identity = await this.prepareServerIdentity(store, KOMGA_SERVER_KEY, 'komga', baseUrl)
      const server: KomgaServerConfig = {
        id: identity.id,
        name: 'Komga',
        baseUrl,
        authKind: draft.authKind,
        credentialRef: draft.authKind === KomgaAuthKind.NONE ? undefined : DEFAULT_KOMGA_CREDENTIAL_REF,
      }
      await this.commitLibraryLogin(store, 'komga', KOMGA_CREDENTIAL_KEY, DEFAULT_KOMGA_CREDENTIAL_REF,
        KOMGA_SERVER_KEY, server, credential, identity.payload)
      console.info('[Komga] step=save_server')
      return {
        server,
        credential,
      }
    })
  }

  async clearKomga(): Promise<void> {
    return this.ordered(async (): Promise<void> => {
      const store = await this.preferences()
      const identities = await this.currentServerIdentities(store, KOMGA_SERVER_KEY, 'komga')
      await this.commitStoredState(store, 'komga', KOMGA_CREDENTIAL_KEY,
        DEFAULT_KOMGA_CREDENTIAL_REF, undefined, [
          { key: REMOTE_SERVER_ENDPOINT_IDENTITIES_KEY, value: JSON.stringify(identities) },
          { key: KOMGA_SERVER_KEY },
        ])
      console.info('[Komga] step=clear_server')
    })
  }

  private static suwayomiSession?: SuwayomiClient
  private static suwayomiSessionKey: string = ''

  static currentSuwayomiSession(expectedId?: string): SuwayomiClient | undefined {
    const client = RemoteServerStore.suwayomiSession
    return expectedId && client?.serverId !== expectedId ? undefined : client
  }

  static closeSuwayomiSession(): void {
    RemoteServerStore.suwayomiSession?.close()
    RemoteServerStore.suwayomiSession = undefined
    RemoteServerStore.suwayomiSessionKey = ''
  }

  async loadSuwayomi(): Promise<SuwayomiRecord | undefined> {
    return this.ordered((): Promise<SuwayomiRecord | undefined> => this.readSuwayomi())
  }

  /** @throws 服务器配置或凭据读取失败时保留原配置。 */
  private async readSuwayomi(): Promise<SuwayomiRecord | undefined> {
    const store = await this.preferences()
    const raw = await store.get(SUWAYOMI_SERVER_KEY, '') as string
    if (!raw) return undefined
    const server = JSON.parse(raw) as SuwayomiServer
    if (!readableSuwayomiUrl(server.baseUrl) || !server.id?.startsWith('suwayomi-') ||
      !['none', 'basic', 'login', 'simple'].includes(server.authKind)) throw new PrivateLibraryRequestError('response')
    if (server.authKind === 'none') return { server }
    const payload = await this.readCredentialAssetPayload('suwayomi', SUWAYOMI_REF)
    if (!payload) return { server }
    const credential = JSON.parse(payload) as SuwayomiCredential
    // A restored address must never inherit an unrelated device-local password.
    if (credential.credentialRef !== SUWAYOMI_REF || credential.serverId !== server.id ||
      credential.baseUrl !== server.baseUrl || credential.authKind !== server.authKind ||
      !credential.username || !credential.password ||
      server.accountKey !== sha256Hex(remoteCredentialUtf8Encode(credential.username))) return { server }
    return { server, credential }
  }

  async saveSuwayomi(base: string, authKind: SuwayomiAuth, user: string, password: string): Promise<SuwayomiRecord> {
    return this.ordered(async (): Promise<SuwayomiRecord> => {
      const baseUrl = normalizeSuwayomiUrl(base)
      if (!validSuwayomiUrl(baseUrl)) throw new RemoteServerDraftError('suwayomi_invalid_url')
      const username = user.trim()
      if (authKind === 'none') {
        const saved = await this.readSuwayomi()
        if (saved?.server.authKind === 'none' && saved.server.baseUrl === baseUrl) {
          RemoteServerStore.closeSuwayomiSession()
          return saved
        }
      } else if (!username && !password) {
        const saved = await this.readSuwayomi()
        if (!saved?.credential || saved.server.baseUrl !== baseUrl || saved.server.authKind !== authKind) {
          throw new RemoteServerDraftError('server_error_reenter_credentials')
        }
        // Re-test the stored login against the server without rewriting
        // secrets, reassigning identities or notifying configuration observers.
        RemoteServerStore.closeSuwayomiSession()
        return saved
      }
      if (authKind !== 'none' && (!username || !password || (authKind === 'basic' && username.includes(':')))) {
        throw new RemoteServerDraftError('server_error_missing_username_password')
      }
      const store = await this.preferences()
      await this.requireAvailableSlot(store, SUWAYOMI_SERVER_KEY)
      const accountKey = authKind === 'none' ? '' : sha256Hex(remoteCredentialUtf8Encode(username))
      const identity = await this.prepareServerIdentity(store, SUWAYOMI_SERVER_KEY, 'suwayomi', baseUrl, accountKey)
      const server: SuwayomiServer = { id: identity.id, baseUrl, authKind, accountKey,
        credentialRef: authKind === 'none' ? undefined : SUWAYOMI_REF }
      const credential: SuwayomiCredential | undefined = authKind === 'none' ? undefined :
        { credentialRef: SUWAYOMI_REF, serverId: server.id, baseUrl, authKind, username, password }
      await this.commitStoredState(store, 'suwayomi', SUWAYOMI_CREDENTIAL_KEY, SUWAYOMI_REF,
        credential === undefined ? undefined : JSON.stringify(credential), [
          { key: REMOTE_SERVER_ENDPOINT_IDENTITIES_KEY, value: identity.payload },
          { key: SUWAYOMI_SERVER_KEY, value: JSON.stringify(server) },
        ])
      RemoteServerStore.closeSuwayomiSession()
      return { server, credential }
    })
  }

  async clearSuwayomi(): Promise<void> {
    return this.ordered(async (): Promise<void> => {
      const store = await this.preferences()
      const identities = await this.currentServerIdentities(store, SUWAYOMI_SERVER_KEY, 'suwayomi')
      await this.commitStoredState(store, 'suwayomi', SUWAYOMI_CREDENTIAL_KEY, SUWAYOMI_REF, undefined, [
        { key: REMOTE_SERVER_ENDPOINT_IDENTITIES_KEY, value: JSON.stringify(identities) },
        { key: SUWAYOMI_SERVER_KEY },
      ])
      RemoteServerStore.closeSuwayomiSession()
    })
  }

  /** @throws 缺少凭据时由调用方提示重新配置。 */
  createSuwayomiClient(record: SuwayomiRecord): SuwayomiClient {
    const credential = record.credential
    if (record.server.authKind !== 'none' && !credential) throw new PrivateLibraryRequestError('credentials')
    // Only the authenticated session is shared. A password or account change
    // invalidates the in-flight login cache, including after a restore.
    const key = sha256Hex(remoteCredentialUtf8Encode(JSON.stringify(record)))
    if (RemoteServerStore.suwayomiSession && RemoteServerStore.suwayomiSessionKey === key) {
      return RemoteServerStore.suwayomiSession
    }
    const basic = record.server.authKind === 'basic' && credential ?
      buffer.from(credential.username + ':' + credential.password, 'utf8').toString('base64') : undefined
    const client = new SuwayomiClient(record, new HarmonyHttpAdapter('Suwayomi'), basic)
    RemoteServerStore.closeSuwayomiSession()
    RemoteServerStore.suwayomiSessionKey = key
    RemoteServerStore.suwayomiSession = client
    return client
  }

  /** @throws 配置缺失或身份变更时中断原服务器请求。 */
  async suwayomiClient(serverId: string): Promise<SuwayomiClient> {
    const record = await this.loadSuwayomi()
    if (!record || !serverId || record.server.id !== serverId) throw new PrivateLibraryRequestError('credentials')
    return this.createSuwayomiClient(record)
  }

  async loadKavita(): Promise<KavitaServerRecord | undefined> {
    return this.ordered((): Promise<KavitaServerRecord | undefined> => this.readKavita())
  }

  async loadKavitaSettings(): Promise<KavitaServerSettings | undefined> {
    return this.ordered((): Promise<KavitaServerSettings | undefined> => this.readKavitaSettings())
  }

  /** @throws 配置或凭据读取失败不能视作未配置。 */
  private async readKavita(migrateLegacy: boolean = true): Promise<KavitaServerRecord | undefined> {
    const settings = await this.readKavitaSettings(migrateLegacy)
    if (!settings?.credential) return undefined
    return { server: settings.server, credential: settings.credential }
  }

  /** @throws 读取或解析失败时保留错误，缺少密钥时仍提供可编辑的原地址。 */
  private async readKavitaSettings(migrateLegacy: boolean = true): Promise<KavitaServerSettings | undefined> {
    const store = await this.preferences()
    const serverPayload = await store.get(KAVITA_SERVER_KEY, '') as string
    if (serverPayload.length === 0) {
      return undefined
    }
    const server = JSON.parse(serverPayload) as KavitaServerConfig
    if (typeof server.baseUrl !== 'string' || !server.baseUrl.trim()) {
      throw new Error('kavita_invalid_saved_configuration')
    }
    const credentialPayload = await this.loadSecureCredentialPayload(
      store,
      KAVITA_CREDENTIAL_KEY,
      'kavita',
      DEFAULT_KAVITA_CREDENTIAL_REF, server,
      migrateLegacy,
    )
    if (credentialPayload === undefined) return { server }
    const stored = JSON.parse(credentialPayload) as StoredKavitaCredential
    if (!stored || stored.credentialRef !== server.credentialRef || typeof stored.apiKey !== 'string' || !stored.apiKey.trim()) {
      return { server }
    }
    return {
      server,
      credential: {
        credentialRef: stored.credentialRef,
        apiKey: stored.apiKey,
      },
    }
  }

  async saveKavita(draft: KavitaServerDraft): Promise<KavitaServerRecord> {
    return this.ordered(async (): Promise<KavitaServerRecord> => {
      const baseUrl = normalizeKavitaBaseUrl(draft.baseUrl)
      if (baseUrl.length === 0) {
        throw new RemoteServerDraftError('kavita_error_missing_server_url')
      }
      const credential = this.createKavitaCredential(draft)
      const store = await this.preferences()
      await this.requireAvailableSlot(store, KAVITA_SERVER_KEY)
      const identity = await this.prepareServerIdentity(store, KAVITA_SERVER_KEY, 'kavita', baseUrl)
      const server: KavitaServerConfig = {
        id: identity.id,
        name: 'Kavita',
        baseUrl,
        credentialRef: DEFAULT_KAVITA_CREDENTIAL_REF,
      }
      await this.commitLibraryLogin(store, 'kavita', KAVITA_CREDENTIAL_KEY, DEFAULT_KAVITA_CREDENTIAL_REF,
        KAVITA_SERVER_KEY, server, credential, identity.payload)
      console.info('[Kavita] step=save_server')
      return {
        server,
        credential,
      }
    })
  }

  async clearKavita(): Promise<void> {
    return this.ordered(async (): Promise<void> => {
      const store = await this.preferences()
      const identities = await this.currentServerIdentities(store, KAVITA_SERVER_KEY, 'kavita')
      await this.commitStoredState(store, 'kavita', KAVITA_CREDENTIAL_KEY,
        DEFAULT_KAVITA_CREDENTIAL_REF, undefined, [
          { key: REMOTE_SERVER_ENDPOINT_IDENTITIES_KEY, value: JSON.stringify(identities) },
          { key: KAVITA_SERVER_KEY },
        ])
      console.info('[Kavita] step=clear_server')
    })
  }

  async loadWebDav(): Promise<WebDavServerRecord | undefined> {
    return this.ordered((): Promise<WebDavServerRecord | undefined> => this.readWebDav())
  }

  /** @throws 配置或凭据读取失败不能视作未配置。 */
  private async readWebDav(migrateLegacy: boolean = true): Promise<WebDavServerRecord | undefined> {
    const store = await this.preferences()
    const serverPayload = await store.get(WEBDAV_SERVER_KEY, '') as string
    if (serverPayload.length === 0) {
      return undefined
    }
    const server = JSON.parse(serverPayload) as WebDavServerConfig
    if (server.credentialRef === undefined) {
      return { server }
    }
    const credentialPayload = await this.loadSecureCredentialPayload(
      store,
      WEBDAV_CREDENTIAL_KEY,
      'webdav',
      DEFAULT_WEBDAV_CREDENTIAL_REF, server,
      migrateLegacy,
    )
    if (credentialPayload === undefined) {
      return { server }
    }
    const stored = JSON.parse(credentialPayload) as StoredWebDavCredential
    if (stored === undefined || stored.credentialRef !== server.credentialRef) {
      return { server }
    }
    return {
      server,
      credential: {
        credentialRef: stored.credentialRef,
        basicToken: stored.basicToken,
      },
    }
  }

  async saveWebDav(draft: WebDavServerDraft): Promise<WebDavServerRecord> {
    return this.ordered(async (): Promise<WebDavServerRecord> => {
      const baseUrl = normalizeWebDavBaseUrl(draft.baseUrl)
      if (baseUrl.length === 0) {
        throw new RemoteServerDraftError('webdav_error_missing_server_url')
      }
      const credential = await this.createWebDavCredential(draft, baseUrl)
      const rootPath = draft.rootPath === undefined ? '' : draft.rootPath.trim()
      const store = await this.preferences()
      await this.requireAvailableSlot(store, WEBDAV_SERVER_KEY)
      const identity = await this.prepareServerIdentity(store, WEBDAV_SERVER_KEY, 'webdav', baseUrl)
      const server: WebDavServerConfig = {
        id: identity.id,
        name: 'WebDAV',
        baseUrl,
        rootPath: rootPath.length === 0 ? undefined : rootPath,
        authKind: credential === undefined ? WebDavAuthKind.NONE : WebDavAuthKind.BASIC,
        credentialRef: credential === undefined ? undefined : DEFAULT_WEBDAV_CREDENTIAL_REF,
      }
      await this.commitLibraryLogin(store, 'webdav', WEBDAV_CREDENTIAL_KEY, DEFAULT_WEBDAV_CREDENTIAL_REF,
        WEBDAV_SERVER_KEY, server, credential, identity.payload)
      console.info('[WebDAV] step=save_server')
      return {
        server,
        credential,
      }
    })
  }

  async clearWebDav(): Promise<void> {
    return this.ordered(async (): Promise<void> => {
      const store = await this.preferences()
      const identities = await this.currentServerIdentities(store, WEBDAV_SERVER_KEY, 'webdav')
      await this.commitStoredState(store, 'webdav', WEBDAV_CREDENTIAL_KEY,
        DEFAULT_WEBDAV_CREDENTIAL_REF, undefined, [
          { key: REMOTE_SERVER_ENDPOINT_IDENTITIES_KEY, value: JSON.stringify(identities) },
          { key: WEBDAV_SERVER_KEY },
        ])
      console.info('[WebDAV] step=clear_server')
    })
  }

  async loadOpds(): Promise<OpdsServerRecord | undefined> {
    return this.ordered((): Promise<OpdsServerRecord | undefined> => this.readOpds())
  }

  /** @throws 配置或凭据读取失败不能视作未配置。 */
  private async readOpds(migrateLegacy: boolean = true): Promise<OpdsServerRecord | undefined> {
    const store = await this.preferences()
    const serverPayload = await store.get(OPDS_SERVER_KEY, '') as string
    if (serverPayload.length === 0) {
      return undefined
    }
    const server = JSON.parse(serverPayload) as OpdsServerConfig
    if (server.credentialRef === undefined) {
      return { server }
    }
    const credentialPayload = await this.loadSecureCredentialPayload(
      store,
      OPDS_CREDENTIAL_KEY,
      'opds',
      DEFAULT_OPDS_CREDENTIAL_REF, server,
      migrateLegacy,
    )
    if (credentialPayload === undefined) {
      return { server }
    }
    const stored = JSON.parse(credentialPayload) as StoredOpdsCredential
    if (stored === undefined || stored.credentialRef !== server.credentialRef) {
      return { server }
    }
    return {
      server,
      credential: {
        credentialRef: stored.credentialRef,
        basicToken: stored.basicToken,
      },
    }
  }

  async saveOpds(draft: OpdsServerDraft): Promise<OpdsServerRecord> {
    return this.ordered(async (): Promise<OpdsServerRecord> => {
      const rootUrl = normalizeOpdsRootUrl(draft.rootUrl)
      if (rootUrl.length === 0) {
        throw new RemoteServerDraftError('opds_error_missing_catalog_url')
      }
      const credential = await this.createOpdsCredential(draft, rootUrl)
      const store = await this.preferences()
      await this.requireAvailableSlot(store, OPDS_SERVER_KEY)
      const identity = await this.prepareServerIdentity(store, OPDS_SERVER_KEY, 'opds', rootUrl)
      const server: OpdsServerConfig = {
        id: identity.id,
        name: 'OPDS',
        rootUrl,
        version: draft.version,
        credentialRef: credential === undefined ? undefined : DEFAULT_OPDS_CREDENTIAL_REF,
      }
      await this.commitLibraryLogin(store, 'opds', OPDS_CREDENTIAL_KEY, DEFAULT_OPDS_CREDENTIAL_REF,
        OPDS_SERVER_KEY, server, credential, identity.payload)
      console.info('[OPDS] step=save_server')
      return {
        server,
        credential,
      }
    })
  }

  async clearOpds(): Promise<void> {
    return this.ordered(async (): Promise<void> => {
      const store = await this.preferences()
      const identities = await this.currentServerIdentities(store, OPDS_SERVER_KEY, 'opds')
      await this.commitStoredState(store, 'opds', OPDS_CREDENTIAL_KEY,
        DEFAULT_OPDS_CREDENTIAL_REF, undefined, [
          { key: REMOTE_SERVER_ENDPOINT_IDENTITIES_KEY, value: JSON.stringify(identities) },
          { key: OPDS_SERVER_KEY },
        ])
      console.info('[OPDS] step=clear_server')
    })
  }

  createKomgaClient(record: KomgaServerRecord): KomgaClient {
    return new KomgaClient({
      server: record.server,
      credential: record.credential,
      http: new HarmonyHttpAdapter(),
    })
  }

  createKavitaClient(record: KavitaServerRecord): KavitaClient {
    return new KavitaClient({
      server: record.server,
      credential: record.credential,
      http: new KavitaHarmonyHttpAdapter(),
    })
  }

  createWebDavClient(record: WebDavServerRecord): WebDavLibraryClient {
    return new WebDavLibraryClient({
      server: record.server,
      credential: record.credential,
      http: new WebDavHarmonyHttpAdapter(),
    })
  }

  createOpdsClient(record: OpdsServerRecord): OpdsClient {
    return new OpdsClient({
      rootUrl: record.server.rootUrl,
      authorization: this.getOpdsAuthorization(record),
      http: new OpdsHarmonyHttpAdapter(),
    })
  }

  getKomgaImageHeaders(record: KomgaServerRecord): KomgaHeaders {
    return new KomgaClient({
      server: record.server,
      credential: record.credential,
    }).buildHeaders({ accept: 'image/*' } as KomgaHeaders)
  }

  getKavitaImageHeaders(record: KavitaServerRecord): KomgaHeaders {
    const kavitaHeaders: KavitaHeaders = new KavitaClient({
      server: record.server,
      credential: record.credential,
    }).buildHeaders({ accept: 'image/*' } as KavitaHeaders)
    return {
      xApiKey: kavitaHeaders.xApiKey,
      accept: kavitaHeaders.accept,
    } as KomgaHeaders
  }

  getWebDavImageHeaders(record: WebDavServerRecord): KomgaHeaders {
    const webDavHeaders: WebDavHeaders = new WebDavClient({
      server: record.server,
      credential: record.credential,
    }).buildHeaders({ accept: 'image/*' } as WebDavHeaders)
    return {
      authorization: webDavHeaders.authorization,
      accept: webDavHeaders.accept,
    } as KomgaHeaders
  }

  getOpdsImageHeaders(record: OpdsServerRecord): KomgaHeaders {
    const opdsHeaders: OpdsHeaders = new OpdsClient({
      rootUrl: record.server.rootUrl,
      authorization: this.getOpdsAuthorization(record),
    }).buildHeaders('image/*')
    return {
      authorization: opdsHeaders.authorization,
      accept: opdsHeaders.accept,
    } as KomgaHeaders
  }

  /** @throws 认证信息无效或原凭据读取失败时向服务器保存流程传播。 */
  private async createCredential(draft: KomgaServerDraft, baseUrl: string): Promise<KomgaResolvedCredential | undefined> {
    if (draft.authKind === KomgaAuthKind.NONE) {
      return undefined
    }
    if (draft.authKind === KomgaAuthKind.API_KEY) {
      const apiKey = draft.apiKey === undefined ? '' : draft.apiKey.trim()
      if (apiKey.length === 0) {
        throw new RemoteServerDraftError('server_error_missing_api_key')
      }
      return {
        credentialRef: DEFAULT_KOMGA_CREDENTIAL_REF,
        apiKey,
      }
    }
    const username = draft.username === undefined ? '' : draft.username.trim()
    const password = draft.password === undefined ? '' : draft.password
    if (username.length === 0 && password.length === 0 && draft.preserveSavedCredentials === true) {
      const savedToken = await this.preservedBasicToken('komga', baseUrl)
      if (savedToken !== undefined) {
        return { credentialRef: DEFAULT_KOMGA_CREDENTIAL_REF, basicToken: savedToken }
      }
    }
    if (username.length === 0 || password.length === 0) {
      throw new RemoteServerDraftError('server_error_missing_username_password')
    }
    return {
      credentialRef: DEFAULT_KOMGA_CREDENTIAL_REF,
      basicToken: buffer.from(`${username}:${password}`, 'utf8').toString('base64'),
    }
  }

  private createKavitaCredential(draft: KavitaServerDraft): KavitaResolvedCredential {
    const apiKey = draft.apiKey === undefined ? '' : draft.apiKey.trim()
    if (apiKey.length === 0) {
      throw new RemoteServerDraftError('server_error_missing_api_key')
    }
    return {
      credentialRef: DEFAULT_KAVITA_CREDENTIAL_REF,
      apiKey,
    }
  }

  /** @throws 认证信息无效或原凭据读取失败时向服务器保存流程传播。 */
  private async createWebDavCredential(draft: WebDavServerDraft, baseUrl: string): Promise<WebDavResolvedCredential | undefined> {
    const username = draft.username === undefined ? '' : draft.username.trim()
    const password = draft.password === undefined ? '' : draft.password
    if (username.length === 0 && password.length === 0) {
      if (draft.preserveSavedCredentials === true) {
        const savedToken = await this.preservedBasicToken('webdav', baseUrl)
        if (savedToken !== undefined) {
          return { credentialRef: DEFAULT_WEBDAV_CREDENTIAL_REF, basicToken: savedToken }
        }
      }
      return undefined
    }
    if (username.length === 0 || password.length === 0) {
      throw new RemoteServerDraftError('server_error_missing_username_password')
    }
    return {
      credentialRef: DEFAULT_WEBDAV_CREDENTIAL_REF,
      basicToken: buffer.from(`${username}:${password}`, 'utf8').toString('base64'),
    }
  }

  /** @throws 认证信息无效或原凭据读取失败时向服务器保存流程传播。 */
  private async createOpdsCredential(draft: OpdsServerDraft, rootUrl: string): Promise<OpdsResolvedCredential | undefined> {
    const username = draft.username === undefined ? '' : draft.username.trim()
    const password = draft.password === undefined ? '' : draft.password
    if (username.length === 0 && password.length === 0) {
      if (draft.preserveSavedCredentials === true) {
        const savedToken = await this.preservedBasicToken('opds', rootUrl)
        if (savedToken !== undefined) {
          return { credentialRef: DEFAULT_OPDS_CREDENTIAL_REF, basicToken: savedToken }
        }
      }
      return undefined
    }
    if (username.length === 0 || password.length === 0) {
      throw new RemoteServerDraftError('server_error_missing_username_password')
    }
    return {
      credentialRef: DEFAULT_OPDS_CREDENTIAL_REF,
      basicToken: buffer.from(`${username}:${password}`, 'utf8').toString('base64'),
    }
  }

  /** @throws 已保存配置或凭据读取失败、目标不匹配时向服务器保存流程传播。 */
  private async preservedBasicToken(kind: RemoteServerCredentialKind, normalizedUrl: string): Promise<string | undefined> {
    let savedUrl: string = ''
    let token: string | undefined = undefined
    if (kind === 'komga') {
      const saved = await this.readKomga()
      if (saved === undefined || saved.server.authKind !== KomgaAuthKind.BASIC) {
        return undefined
      }
      savedUrl = normalizeKomgaBaseUrl(saved.server.baseUrl)
      token = saved.credential?.basicToken
    } else if (kind === 'webdav') {
      const saved = await this.readWebDav()
      if (saved === undefined || saved.server.authKind !== WebDavAuthKind.BASIC) {
        return undefined
      }
      savedUrl = normalizeWebDavBaseUrl(saved.server.baseUrl)
      token = saved.credential?.basicToken
    } else if (kind === 'opds') {
      const saved = await this.readOpds()
      if (saved === undefined || saved.server.credentialRef === undefined) {
        return undefined
      }
      savedUrl = normalizeOpdsRootUrl(saved.server.rootUrl)
      token = saved.credential?.basicToken
    }
    if (savedUrl !== normalizedUrl || token === undefined || token.length === 0) {
      throw new RemoteServerDraftError('server_error_reenter_credentials')
    }
    return token
  }

  private getOpdsAuthorization(record: OpdsServerRecord): string | undefined {
    if (record.server.credentialRef === undefined) {
      return undefined
    }
    if (record.credential === undefined || record.credential.basicToken === undefined || record.credential.basicToken.length === 0) {
      throw new PrivateLibraryRequestError('credentials')
    }
    return `Basic ${record.credential.basicToken}`
  }

  /** @throws 凭据读取或写入失败时保留原配置。 */
  private async commitLibraryLogin(
    store: preferences.Preferences, kind: RemoteServerCredentialKind, legacyKey: string, slot: string,
    serverKey: string, server: LibraryEndpoint, login: LibraryLogin | undefined, identities: string,
  ): Promise<void> {
    const previous = await this.readCredentialAssetPayload(kind, slot)
    if (login) {
      const prefix = loginScope(kind, server)
      // Re-testing the existing login keeps backups of that configuration
      // usable. Changing accounts on the same URL must invalidate the old ref.
      let retained = false
      if (previous) {
        try {
          const saved = JSON.parse(previous) as StoredKomgaCredential
          if (saved.credentialRef.startsWith(prefix)) {
            login.credentialRef = saved.credentialRef
            retained = JSON.stringify(login) === previous
          }
        } catch (_) {
          // A successful explicit sign-in can replace an unreadable old login.
        }
      }
      if (!retained) login.credentialRef = prefix + util.generateRandomUUID()
      server.credentialRef = login.credentialRef
    }
    await this.commitStoredState(store, kind, legacyKey, slot, login ? JSON.stringify(login) : undefined, [
      { key: REMOTE_SERVER_ENDPOINT_IDENTITIES_KEY, value: identities },
      { key: serverKey, value: JSON.stringify(server) },
    ], { previous })
  }

  /** @throws 读取安全凭据或旧凭据失败时向配置读取方传播。 */
  private async loadSecureCredentialPayload(
    store: preferences.Preferences,
    legacyKey: string,
    kind: RemoteServerCredentialKind,
    slot: string,
    server: LibraryEndpoint,
    migrateLegacy: boolean,
  ): Promise<string | undefined> {
    const credentialRef = server.credentialRef
    if (!credentialRef || !credentialRef.startsWith(loginScope(kind, server))) return undefined
    const secure = await this.readCredentialAssetPayload(kind, slot)
    if (secure !== undefined) {
      return secure
    }
    const legacyPayload = await store.get(legacyKey, '') as string
    if (legacyPayload.length === 0) {
      return undefined
    }
    const legacyCredential = JSON.parse(legacyPayload) as StoredKomgaCredential
    if (legacyCredential.credentialRef !== credentialRef) {
      return undefined
    }
    if (!migrateLegacy) return legacyPayload
    try {
      await this.commitStoredState(store, kind, legacyKey, slot, legacyPayload, [])
      console.info(`[RemoteServerStore] step=credential_migrated provider=${kind}`)
    } catch (error) {
      DiagnosticLogger.warn('remote_server_store', 'credential_migration_failed', `[RemoteServerStore] step=credential_migration_failed provider=${kind} code=${remoteCredentialFailureCode(error as Object)}`)
    }
    return legacyPayload
  }

  // One owner for the shared endpoint ledger, configuration, legacy values and secure assets.
  private ordered<T>(operation: () => Promise<T>): Promise<T> {
    return BackupRestoreActivity.runWrite((): Promise<T> => {
      const key = this.context.filesDir
      const previous = RemoteServerStore.operations.get(key) ?? Promise.resolve()
      const result = previous.then(operation)
      const settled = result.then((): void => {}, (): void => {})
      RemoteServerStore.operations.set(key, settled)
      void settled.then((): void => {
        if (RemoteServerStore.operations.get(key) === settled) RemoteServerStore.operations.delete(key)
      })
      return result
    })
  }

  /** @throws 提交失败时尝试恢复原凭据和配置，恢复失败另行报告。 */
  private async commitStoredState(
    store: preferences.Preferences,
    kind: RemoteServerCredentialKind,
    legacyKey: string,
    credentialRef: string,
    credentialPayload: string | undefined,
    changes: RemoteServerPreferenceChange[],
    captured?: CapturedLibraryLogin,
  ): Promise<void> {
    const keys = changes.map((change: RemoteServerPreferenceChange): string => change.key).concat([legacyKey])
    const before: RemoteServerPreferenceSnapshot[] = []
    for (const key of keys) {
      before.push({ key, exists: await store.has(key), value: await store.get(key, '') })
    }
    const previousCredential = captured ? captured.previous : await this.readCredentialAssetPayload(kind, credentialRef)
    try {
      await this.saveSecureCredential(store, legacyKey, kind, credentialRef, credentialPayload)
      for (const change of changes) {
        if (change.value === undefined) await store.delete(change.key)
        else await store.put(change.key, change.value)
      }
      await store.flush()
    } catch (error) {
      let restoreFailed = false
      try {
        if (previousCredential === undefined) await this.deleteCredentialAsset(kind, credentialRef)
        else await this.writeCredentialAsset(kind, credentialRef, previousCredential)
      } catch (restoreError) {
        restoreFailed = true
      }
      for (const value of before) {
        try {
          if (value.exists) await store.put(value.key, value.value)
          else await store.delete(value.key)
        } catch (restoreError) {
          restoreFailed = true
        }
      }
      // Do not persist a mixture when either credentials or preferences could not be restored.
      if (!restoreFailed) {
        try {
          await store.flush()
        } catch (restoreError) {
          restoreFailed = true
        }
      }
      if (restoreFailed) {
        DiagnosticLogger.error('remote_server_store', 'state_restore_failed', `[RemoteServerStore] step=state_restore_failed provider=${kind}`)
        throw new Error('remote_server_state_restore_failed')
      }
      throw error as Error
    }
  }

  /** @throws 安全凭据写入、删除或旧数据删除失败时交由提交方回滚。 */
  private async saveSecureCredential(
    store: preferences.Preferences,
    legacyKey: string,
    kind: RemoteServerCredentialKind,
    credentialRef: string,
    credentialPayload: string | undefined,
  ): Promise<void> {
    if (credentialPayload === undefined) {
      await this.deleteCredentialAsset(kind, credentialRef)
      await store.delete(legacyKey)
      return
    }
    await this.writeCredentialAsset(kind, credentialRef, credentialPayload)
    await store.delete(legacyKey)
  }

  private async writeCredentialAsset(
    kind: RemoteServerCredentialKind,
    credentialRef: string,
    payload: string,
    undo?: BackupUndo,
  ): Promise<void> {
    const attributes = remoteCredentialAssetQuery(kind, credentialRef)
    attributes.set(asset.Tag.SECRET, remoteCredentialUtf8Encode(payload))
    attributes.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED)
    attributes.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE)
    try {
      await asset.add(attributes)
    } catch (error) {
      DiagnosticLogger.warn('remote_server_store', 'credential_write_failed', `[RemoteServerStore] step=credential_write_failed provider=${kind} code=${remoteCredentialFailureCode(error as Object)}`)
      if (undo) throw undo.assetFailure('remote_server_credential_write_failed', error as Error)
      throw new Error('remote_server_credential_write_failed')
    }
  }

  private async readCredentialAssetPayload(
    kind: RemoteServerCredentialKind,
    credentialRef: string,
  ): Promise<string | undefined> {
    const query = remoteCredentialAssetQuery(kind, credentialRef)
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL)
    query.set(asset.Tag.RETURN_LIMIT, 1)
    try {
      const rows = await asset.query(query)
      if (rows.length === 0) {
        return undefined
      }
      const secret = rows[0].get(asset.Tag.SECRET) as Uint8Array | undefined
      if (secret === undefined || secret.byteLength === 0) {
        throw new Error('remote_server_credential_read_failed')
      }
      return remoteCredentialUtf8Decode(secret)
    } catch (error) {
      if ((error as BusinessError).code === 24000002) return undefined
      DiagnosticLogger.warn('remote_server_store', 'credential_read_failed', `[RemoteServerStore] step=credential_read_failed provider=${kind} code=${remoteCredentialFailureCode(error as Object)}`)
      throw new Error('remote_server_credential_read_failed')
    }
  }

  private async deleteCredentialAsset(kind: RemoteServerCredentialKind, credentialRef: string): Promise<void> {
    try {
      await asset.remove(remoteCredentialAssetIdentity(kind, credentialRef))
    } catch (error) {
      if ((error as BusinessError).code === 24000002) return
      DiagnosticLogger.warn('remote_server_store', 'credential_delete_failed', `[RemoteServerStore] step=credential_delete_failed provider=${kind} code=${remoteCredentialFailureCode(error as Object)}`)
      throw new Error('remote_server_credential_delete_failed')
    }
  }

  /** @throws 身份表或当前配置读取、解析和校验失败时中止配置变更。 */
  private async currentServerIdentities(
    store: preferences.Preferences,
    serverKey: string,
    kind: RemoteServerCredentialKind,
  ): Promise<RemoteServerEndpointIdentity[]> {
    const identities = parseRemoteServerEndpointIdentities(await store.get(REMOTE_SERVER_ENDPOINT_IDENTITIES_KEY, '') as string)
    const payload = await store.get(serverKey, '') as string
    rememberRemoteServerEndpointIdentity(identities, kind, payload)
    return identities
  }

  /** @throws 身份读取或地址摘要失败时中止配置变更。 */
  private async prepareServerIdentity(
    store: preferences.Preferences,
    serverKey: string,
    kind: RemoteServerCredentialKind,
    endpoint: string,
    accountKey?: string,
  ): Promise<PreparedRemoteServerIdentity> {
    const identities = await this.currentServerIdentities(store, serverKey, kind)
    const endpointKey = remoteServerEndpointKey(kind, endpoint, accountKey)
    let selected = identities.find((identity: RemoteServerEndpointIdentity): boolean => identity.kind === kind && identity.endpointKey === endpointKey)
    if (selected === undefined) {
      selected = { kind, endpointKey, id: `${kind}-${util.generateRandomUUID()}` }
      identities.push(selected)
    }
    return { id: selected.id, payload: JSON.stringify(identities) }
  }

  /** @throws 打开远程服务配置失败时向调用者传播。 */
  private async preferences(): Promise<preferences.Preferences> {
    return preferences.getPreferences(this.context, REMOTE_SERVER_STORE_NAME)
  }
}
