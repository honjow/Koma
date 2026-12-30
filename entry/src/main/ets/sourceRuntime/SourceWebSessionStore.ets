import { sourceRequiredImageDecodes } from './SourceRequiredImageDecodeDeclaration'
import { SourceWebTokenDescriptor, sourceAuthenticationIdentity } from './SourceAuthenticationDescriptor'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { common } from '@kit.AbilityKit'
import { fileIo as fs } from '@kit.CoreFileKit'
import { writeAppTextFile } from '../model/AppFileTextPersistence'
import { url, util } from '@kit.ArkTS'
import { webview } from '@kit.ArkWeb'
import { deviceInfo } from '@kit.BasicServicesKit'
import { hiTraceMeter } from '@kit.PerformanceAnalysisKit'
import { SourceRuntimeRegistry, SourceRuntimeRegistryEntry } from './SourceRuntimeRegistry'
import type { BackupUndo } from '../model/BackupUndo'
import { SourcePrivateSessionHost } from './SourcePrivateSessionHost'

let sourceWebCookieModeConfigured: boolean = false
let firstSourceWebCookieRead: boolean = true

/** Ask the engine for this URL's first-party partition; never enumerate the global jar.
 * @throws 读取失败时交由调用方处理，不能将备份读取失败当作空会话。 */
export function readSourceWebCookies(fullUrl: string): string {
  const started = firstSourceWebCookieRead ? Date.now() : 0
  firstSourceWebCookieRead = false
  try {
    // apiAvailable itself starts at 26. Keep the older overload on earlier
    // devices and only request this URL's first-party partition when supported.
    if (deviceInfo.sdkApiVersion >= 26 && deviceInfo.apiAvailable('26.0.0')) {
      return webview.WebCookieManager.fetchCookieSync(fullUrl, false, true)
    }
    return webview.WebCookieManager.fetchCookieSync(fullUrl, false)
  } finally {
    if (started !== 0) hiTraceMeter.traceByValue('KomaFirstSourceWebCookieReadMs', Date.now() - started)
  }
}

export interface SourceWebSessionStatus {
  sourceId: string
  sessionId: string
  initialUrl: string
  origin: string
  state: string
}

export interface SourceHttpIdentity {
  webToken?: SourceWebTokenDescriptor
  sourceId: string
  sourceVersion: string
  packageIdentity: string
  webSessionOrigins: string[]
  privateCallId?: string
  privateSessionIdentity?: string
  credentialGrantId?: string
  operationGuardId?: string
  detailChapterContext?: boolean
  requestLimitsDeclared?: boolean
  packageManifestUnavailable?: boolean
  dnsBootstrapDeclared?: boolean
  // Host-owned trace label only; never part of a grant, package identity or persisted session.
  diagnosticOperation?: string
}

export interface SourceWebRequestSession {
  userAgent: string
  cookie: string
}

export interface SourceWebRequestContext {
  userAgent: string
  authorizationRevision: number
}

/** Ephemeral proof from the current visible verification document, never a WASM field. */
export interface SourcePendingWebSessionRequest {
  sessionId: string
  initialUrl: string
  documentUrl: string
  userAgent: string
}

interface SourceWebSession {
  status: SourceWebSessionStatus
  registry: SourceRuntimeRegistry
  entry: SourceRuntimeRegistryEntry
  packageIdentity: string
  userAgent: string
}

export function sourceWebOrigin(fullUrl: string): string {
  try {
    const parsed = new url.URL(fullUrl)
    if (parsed.protocol !== 'https:' || parsed.username.length > 0 || parsed.password.length > 0 ||
      parsed.hostname.length === 0) return ''
    return parsed.origin
  } catch (_error) { return '' }
}

interface PersistedWebSession {
  sourceId: string
  sourceVersion: string
  packageIdentity: string
  origin: string
  userAgent: string
}

interface PersistedWebSessions {
  schemaVersion: number
  sessions: PersistedWebSession[]
}

export function sourceWebPackageIdentity(entry: SourceRuntimeRegistryEntry): string {
  const parts: string[] = [entry.sourceId, entry.manifestVersion, entry.wasmPath ?? entry.archivePath ?? '',
    JSON.stringify((entry.webSessionOrigins ?? []).slice().sort())]
  // Keep every old no-descriptor identity byte-for-byte, including persisted Web grants/Asset keys.
  if (entry.authentication !== undefined) parts.push(sourceAuthenticationIdentity(entry.authentication))
  const required = sourceRequiredImageDecodes(entry.requiredImageDecodes) ?? []
  if (required.length > 0) parts.push('requiredImageDecodes:' + JSON.stringify(required))
  return JSON.stringify(parts)
}

// The installer's verified update chain owns this pointer. Keeping the legacy
// identity as its initial value lets existing sessions survive without copying secrets.
export function sourceSessionStorageIdentity(entry: SourceRuntimeRegistryEntry): string {
  return entry.sessionStorageIdentity ?? sourceWebPackageIdentity(entry)
}

export function sourceWebTokenRevision(entry: SourceRuntimeRegistryEntry): string {
  return entry.authentication?.webToken === undefined ? '' :
    SourcePrivateSessionHost.webTokenRevision(entry.sourceId, sourceSessionStorageIdentity(entry))
}

/** @throws 令牌状态读取失败时不能复用旧请求身份。 */
export async function loadSourceWebTokenRevision(entry: SourceRuntimeRegistryEntry): Promise<string> {
  return entry.authentication?.webToken === undefined ? '' :
    SourcePrivateSessionHost.loadWebTokenRevision(entry.sourceId, sourceSessionStorageIdentity(entry))
}

export function sourceHttpIdentityJson(entry: SourceRuntimeRegistryEntry, operationGuardId?: string,
  detailChapterContext: boolean = false, diagnosticOperation?: string): string {
  const identity: SourceHttpIdentity = { sourceId: entry.sourceId, sourceVersion: entry.manifestVersion,
    packageIdentity: sourceWebPackageIdentity(entry), webSessionOrigins: entry.webSessionOrigins ?? [] }
  if (entry.sessionStorageIdentity !== undefined) identity.privateSessionIdentity = entry.sessionStorageIdentity
  if (entry.authentication?.webToken !== undefined) identity.webToken = entry.authentication.webToken
  if (operationGuardId !== undefined) identity.operationGuardId = operationGuardId
  if (detailChapterContext) identity.detailChapterContext = true
  if ((entry.requestLimits?.length ?? 0) > 0) identity.requestLimitsDeclared = true
  if (entry.packageManifestUnavailable === true) identity.packageManifestUnavailable = true
  if (entry.websitePolicy?.dnsBootstrap !== undefined) identity.dnsBootstrapDeclared = true
  if (diagnosticOperation !== undefined && ['search', 'get_manga', 'get_chapters', 'get_pages',
    'get_manga_list', 'get_home', 'get_listings', 'get_filters', 'get_settings', 'get_image_request', 'get_comments'].includes(diagnosticOperation)) {
    identity.diagnosticOperation = diagnosticOperation
  }
  return JSON.stringify(identity)
}

function emptyStatus(sourceId: string): SourceWebSessionStatus {
  return { sourceId, sessionId: '', initialUrl: '', origin: '', state: 'none' }
}

// Keep grants per exact origin; legacy persisted records already carry the origin.
function sourceSessionKey(sourceId: string, origin: string): string { return JSON.stringify([sourceId, origin]) }

export interface SourceWebBackupSession {
  storageIdentity?: string
  sourceId: string
  origin: string
  url: string
  userAgent: string
  cookie: string
}

function cookiePairs(header: string): string[] {
  return header.split(';').map((pair: string): string => pair.trim()).filter((pair: string): boolean => pair.length > 0)
}

function cookiesNamed(target: string, name: string): string[] {
  return cookiePairs(readSourceWebCookies(target)).filter((item: string): boolean => item.startsWith(name + '='))
}

// Header order can change between reads. Preserve duplicate counts.
function sameCookieValues(a: string[], b: string[]): boolean {
  return JSON.stringify(a.slice().sort()) === JSON.stringify(b.slice().sort())
}

// ArkWeb returns request order, without Domain or Path. Only one host-only
// slot per name can be reconstructed here. Never infer a wider scope from
// a duplicate, or promote a login-only __Host- value to the site root.
function restoreCookieHeader(row: SourceWebBackupSession, path: string, undo: BackupUndo): void {
  const pairs = cookiePairs(row.cookie)
  if (!pairs.length) throw new Error('backup_content_invalid')
  const names = new Set<string>()
  const suffix = '; Secure; HttpOnly; Path=' + path
  for (const pair of pairs) {
    const equals = pair.indexOf('=')
    const name = pair.slice(0, equals)
    if (equals < 1 || !/^[a-zA-Z0-9!#$%&'*+.^_\x60|~-]+$/.test(name)) throw new Error('backup_content_invalid')
    if (names.has(name)) continue
    names.add(name)
    const before = cookiesNamed(row.url, name)
    if (before[0] === pair) continue
    if (path !== '/' && name.toLowerCase().startsWith('__host-')) throw new Error('backup_content_invalid')
    undo.add(async (): Promise<void> => {
      // A rejected configCookieSync (e.g. 17100005) may leave the jar
      // untouched. Do not turn it into a second failure by writing again.
      const now = cookiesNamed(row.url, name)
      if (sameCookieValues(now, before)) return
      // A new host/path overlay leaves inherited cookies visible. Deleting
      // it first reveals the original parent even on engines that hide it.
      webview.WebCookieManager.configCookieSync(row.url, name + '=; Max-Age=0' + suffix, false, true)
      const remaining = cookiesNamed(row.url, name)
      const missing = before.slice()
      for (const item of remaining) {
        const index = missing.indexOf(item)
        if (index >= 0) missing.splice(index, 1)
      }
      if (missing.length === 1) {
        webview.WebCookieManager.configCookieSync(row.url, missing[0] + suffix, false, true)
      }
      webview.WebCookieManager.saveCookieSync()
      if (!sameCookieValues(cookiesNamed(row.url, name), before)) {
        throw new Error('backup_cookie_rollback_failed')
      }
    })
    webview.WebCookieManager.configCookieSync(row.url, pair + suffix, false, true)
    const after = cookiesNamed(row.url, name)
    // An existing inherited value alone cannot prove that a write succeeded.
    const copies = (values: string[]): number => values.filter((item: string): boolean => item === pair).length
    if (after[0] !== pair && copies(after) <= copies(before)) {
      // A parent-domain cookie may sort ahead of our already-restored
      // host-only slot. Verify that exact slot by removing and republishing
      // it. A no-op or an inherited match alone cannot pass either check.
      if (!before.includes(pair) || !sameCookieValues(before, after)) {
        throw new Error('backup_cookie_write_failed')
      }
      webview.WebCookieManager.configCookieSync(row.url, name + '=; Max-Age=0' + suffix, false, true)
      const remaining = cookiesNamed(row.url, name)
      if (copies(remaining) + 1 !== copies(before)) throw new Error('backup_cookie_write_failed')
      webview.WebCookieManager.configCookieSync(row.url, pair + suffix, false, true)
      if (!sameCookieValues(cookiesNamed(row.url, name), before)) throw new Error('backup_cookie_write_failed')
    }
  }
  webview.WebCookieManager.saveCookieSync()
}

export class SourceWebSessionStore {
  private sessions: Map<string, SourceWebSession> = new Map<string, SourceWebSession>()
  private pending: Map<string, SourceWebSession> = new Map<string, SourceWebSession>()
  private persisted: Map<string, PersistedWebSession> = new Map<string, PersistedWebSession>()
  private rejectedUrls: Map<string, string> = new Map<string, string>()
  private authorizationRevisions: Map<string, number> = new Map<string, number>()
  private nextAuthorizationRevision: number = 0
  private registry?: SourceRuntimeRegistry
  private storagePath: string = ''

  /** The browser jar stays private. Snapshot only first-party cookies for a
   * saved grant whose installed source still owns that exact origin.
   * @throws 读取失败时中止敏感数据备份，不输出不完整快照。 */
  exportBackupSessions(): SourceWebBackupSession[] {
    const sessions: SourceWebBackupSession[] = []
    this.persisted.forEach((record: PersistedWebSession): void => {
      const entry = this.registry?.lookup(record.sourceId).entry
      if (entry === undefined || sourceSessionStorageIdentity(entry) !== record.packageIdentity ||
        !(entry.webSessionOrigins ?? []).includes(record.origin)) return
      const urls = new Set<string>([record.origin + '/'])
      const auth = entry.authentication
      if (auth !== undefined) {
        for (const target of auth.loginUrls ?? [auth.loginUrl]) {
          if (sourceWebOrigin(target) === record.origin) urls.add(target)
        }
      }
      for (const target of urls) {
        const cookie = readSourceWebCookies(target)
        if (cookie.length === 0 || /[\r\n]/.test(cookie)) continue
        sessions.push({ sourceId: record.sourceId, storageIdentity: record.packageIdentity, origin: record.origin, url: target,
          userAgent: record.userAgent, cookie })
      }
    })
    return sessions
  }

  // Browser exports expose first-party Cookie headers only, not arbitrary
  // Set-Cookie directives. Never infer Domain or broaden a login-only cookie
  // to the whole origin. Use HttpOnly so a restore cannot expose it to JS.
  /** @throws 读取、校验或写入失败时向恢复事务传播，统一回滚。 */
  restoreBackupSessions(rows: SourceWebBackupSession[], undo: BackupUndo, relocated?: Map<string, string>): void {
    if (!Array.isArray(rows)) throw new Error('backup_content_invalid')
    const seen = new Set<string>()
    // A root cookie is also returned for a login URL. Install it once first.
    const ordered = rows.slice().sort((a: SourceWebBackupSession, b: SourceWebBackupSession): number =>
      Number(b.url === b.origin + '/') - Number(a.url === a.origin + '/'))
    for (const row of ordered) {
      if (!row || typeof row.sourceId !== 'string' || !row.sourceId || typeof row.origin !== 'string' ||
        typeof row.url !== 'string' || !row.origin || sourceWebOrigin(row.url) !== row.origin ||
        typeof row.userAgent !== 'string' || !row.userAgent.trim() || typeof row.cookie !== 'string' ||
        !row.cookie || /[\r\n\0]/.test(row.userAgent + row.cookie)) throw new Error('backup_content_invalid')
      const entry = this.registry?.lookup(row.sourceId).entry
      if (!entry || entry.importStatus !== 'imported' || !(entry.webSessionOrigins ?? []).includes(row.origin)) continue
      const identity = sourceSessionStorageIdentity(entry)
      if (row.storageIdentity !== undefined && row.storageIdentity !== identity &&
        relocated?.get(row.sourceId) !== row.storageIdentity) continue
      const auth = entry.authentication
      if (row.url !== row.origin + '/' && !(auth?.loginUrls ?? [auth?.loginUrl]).includes(row.url)) continue
      const key = sourceSessionKey(row.sourceId, row.origin)
      const target = JSON.stringify([key, row.url])
      if (seen.has(target)) throw new Error('backup_content_invalid')
      seen.add(target)
      const old = this.persisted.get(key)
      const session = this.sessions.get(key)
      undo.add(async (): Promise<void> => {
        if (old) this.persisted.set(key, old)
        else this.persisted.delete(key)
        if (session) this.sessions.set(key, session)
        else this.sessions.delete(key)
        this.authorizationRevisions.set(key, ++this.nextAuthorizationRevision)
        this.persist()
      })
      const path = new url.URL(row.url).pathname || '/'
      if (/[;\r\n]/.test(path)) throw new Error('backup_content_invalid')
      restoreCookieHeader(row, path, undo)
      this.sessions.delete(key)
      this.persisted.set(key, { sourceId: row.sourceId, sourceVersion: entry.manifestVersion,
        packageIdentity: identity, origin: row.origin, userAgent: row.userAgent })
      this.authorizationRevisions.set(key, ++this.nextAuthorizationRevision)
      this.persist()
    }
  }

  configure(context: common.Context, registry: SourceRuntimeRegistry): void {
    if (!sourceWebCookieModeConfigured) {
      sourceWebCookieModeConfigured = true
      try {
        // Native source HTTP can read the system Cookie jar before any Web view.
        // Keep the same URL-scoped jar without cold-starting the renderer on that request.
        webview.WebCookieManager.setLazyInitializeWebEngine(true)
      } catch (_error) {
        DiagnosticLogger.warn('source_web_session', 'cookie_mode_configure_failed', 'mode=lazy_web_engine')
      }
    }
    this.registry = registry
    this.authorizationRevisions.clear()
    const directory = context.filesDir + '/source-runtime'
    try {
      if (!fs.accessSync(directory)) fs.mkdirSync(directory, true)
      this.storagePath = directory + '/web-sessions.json'
      if (!fs.accessSync(this.storagePath)) return
    } catch (error) {
      console.error('[SourceStorage] step=web_sessions_access_failed')
      throw error as Error
    }
    try {
      const document = JSON.parse(fs.readTextSync(this.storagePath)) as PersistedWebSessions
      if (document.schemaVersion !== 1 || !Array.isArray(document.sessions)) return
      document.sessions.forEach((record: PersistedWebSession) => {
        if (typeof record.sourceId === 'string' && typeof record.sourceVersion === 'string' &&
          typeof record.packageIdentity === 'string' && typeof record.origin === 'string' && sourceWebOrigin(record.origin) === record.origin &&
          typeof record.userAgent === 'string' && record.userAgent.trim().length > 0 && !/[\r\n]/.test(record.userAgent)) {
          this.persisted.set(sourceSessionKey(record.sourceId, record.origin), record)
        }
      })
    } catch (_error) {}
  }

  launchUrl(registry: SourceRuntimeRegistry, sourceId: string, exactRequestUrl?: string): string {
    const entry = registry.lookup(sourceId).entry
    if (entry === undefined || !entry.enabled) throw new Error('source_web_session_not_allowed')
    // A supplied empty string means this specific operation had no uniquely
    // identified GET; never borrow a different operation's last rejection.
    const previous = exactRequestUrl === undefined ? this.rejectedUrls.get(sourceId) : exactRequestUrl
    if (previous !== undefined && (entry.webSessionOrigins ?? []).includes(sourceWebOrigin(previous))) return previous
    const origin = (entry.webSessionOrigins ?? [])[0]
    if (origin === undefined) throw new Error('source_web_session_not_allowed')
    return origin + '/'
  }

  observeRejectedRequest(identity: SourceHttpIdentity, fullUrl: string): void {
    const origin = sourceWebOrigin(fullUrl)
    if (origin.length > 0 && identity.webSessionOrigins.includes(origin)) this.rejectedUrls.set(identity.sourceId, fullUrl)
  }

  begin(registry: SourceRuntimeRegistry, sourceId: string, fullUrl: string, loginUserAgent?: string): SourceWebSessionStatus {
    const entry = registry.lookup(sourceId).entry
    const origin = sourceWebOrigin(fullUrl)
    if (entry === undefined || !entry.enabled || origin.length === 0 ||
      !(entry.webSessionOrigins ?? []).includes(origin) || (loginUserAgent !== undefined &&
        (entry.authentication?.kind !== 'web' || entry.authentication.userAgent !== loginUserAgent))) {
      throw new Error('source_web_session_not_allowed')
    }
    const status: SourceWebSessionStatus = {
      sourceId, sessionId: util.generateRandomUUID(true), initialUrl: fullUrl, origin, state: 'pending',
    }
    this.pending.set(sourceId, { status, registry, entry, packageIdentity: sourceWebPackageIdentity(entry), userAgent: loginUserAgent ?? '' })
    return { sourceId, sessionId: status.sessionId, initialUrl: fullUrl, origin, state: 'pending' }
  }

  pendingLoginUserAgent(sourceId: string, sessionId: string): string | undefined {
    const pending = this.pending.get(sourceId)
    if (pending === undefined || pending.status.sessionId !== sessionId || pending.userAgent.length === 0 ||
      pending.registry.lookup(sourceId).entry !== pending.entry || !pending.entry.enabled) return undefined
    return pending.userAgent
  }

  /** A declared landing may trigger a probe of the original GET, but cannot grant its own origin. */
  canProbeRedirectedDocument(sourceId: string, sessionId: string, documentUrl: string): boolean {
    const session = this.pending.get(sourceId)
    const entry = session?.registry.lookup(sourceId).entry
    const origin = sourceWebOrigin(documentUrl)
    return session !== undefined && session.status.sessionId === sessionId && session.userAgent.length === 0 &&
      origin.length > 0 && origin !== session.status.origin && entry?.enabled === true &&
      sourceWebPackageIdentity(entry) === session.packageIdentity && (entry.webSessionOrigins ?? []).includes(origin)
  }

  complete(sourceId: string, sessionId: string, currentFullUrl: string, actualUserAgent: string): SourceWebSessionStatus {
    const session = this.pending.get(sourceId)
    if (session === undefined || session.status.sessionId !== sessionId ||
      sourceWebPackageIdentity(session.registry.lookup(sourceId).entry ?? session.entry) !== session.packageIdentity ||
      session.registry.lookup(sourceId).entry?.enabled !== true ||
      sourceWebOrigin(currentFullUrl) !== session.status.origin || actualUserAgent.trim().length === 0 ||
      /[\r\n]/.test(actualUserAgent) || (session.userAgent.length > 0 && session.userAgent !== actualUserAgent)) {
      throw new Error('source_web_session_not_allowed')
    }
    const key = sourceSessionKey(sourceId, session.status.origin)
    const previous = this.sessions.get(key)
    const previousRecord = this.persisted.get(key)
    session.userAgent = actualUserAgent
    session.status.state = 'available'
    this.sessions.set(key, session)
    this.persisted.set(key, { sourceId, sourceVersion: session.entry.manifestVersion,
      packageIdentity: sourceSessionStorageIdentity(session.entry), origin: session.status.origin, userAgent: actualUserAgent })
    try { this.persist() } catch (error) {
      this.sessions.delete(key)
      this.persisted.delete(key)
      if (previous !== undefined) this.sessions.set(key, previous)
      if (previousRecord !== undefined) this.persisted.set(key, previousRecord)
      session.status.state = 'pending'
      throw error as Error
    }
    this.authorizationRevisions.set(key, ++this.nextAuthorizationRevision)
    this.pending.delete(sourceId)
    return this.status(sourceId, session.status.origin)
  }

  cancel(sourceId: string, sessionId: string): void {
    if (this.pending.get(sourceId)?.status.sessionId === sessionId) this.pending.delete(sourceId)
  }

  isPendingLogin(entry: SourceRuntimeRegistryEntry, sessionId: string, documentUrl: string): boolean {
    const pending = this.pending.get(entry.sourceId)
    return pending !== undefined && pending.status.sessionId === sessionId && pending.entry === entry &&
      pending.registry.lookup(entry.sourceId).entry === entry && entry.enabled &&
      sourceWebOrigin(documentUrl) === pending.status.origin
  }

  revoke(sourceId: string): void {
    this.pending.delete(sourceId)
    const keys: string[] = []
    this.persisted.forEach((record: PersistedWebSession, key: string) => { if (record.sourceId === sourceId) keys.push(key) })
    keys.forEach((key: string) => {
      this.sessions.delete(key)
      this.persisted.delete(key)
      this.authorizationRevisions.delete(key)
    })
    this.persist()
  }

  status(sourceId: string, origin?: string): SourceWebSessionStatus {
    const session = this.current(sourceId, origin)
    if (session === undefined) return emptyStatus(sourceId)
    return { sourceId, sessionId: session.status.sessionId, initialUrl: session.status.initialUrl,
      origin: session.status.origin, state: session.status.state }
  }

  /** The exact verification attempt currently open; a persisted grant is not this attempt. */
  pendingStatus(sourceId: string): SourceWebSessionStatus {
    const session = this.pending.get(sourceId)
    if (session === undefined) return emptyStatus(sourceId)
    return { sourceId, sessionId: session.status.sessionId, initialUrl: session.status.initialUrl,
      origin: session.status.origin, state: session.status.state }
  }

  /** Reauthorization retires old work even when its agent and origin are unchanged.
   * Registry-object reloads retain this process-local revision; no cookie or
   * persisted schema change is needed. The hidden host receives no Cookie values. */
  requestContext(identity: SourceHttpIdentity, fullUrl: string): SourceWebRequestContext | undefined {
    const session = this.authorizedRequestSession(identity, fullUrl)
    if (session === undefined) return undefined
    const key = sourceSessionKey(identity.sourceId, session.status.origin)
    let revision = this.authorizationRevisions.get(key)
    if (revision === undefined) {
      revision = ++this.nextAuthorizationRevision
      this.authorizationRevisions.set(key, revision)
    }
    return { userAgent: session.userAgent, authorizationRevision: revision }
  }

  private authorizedRequestSession(identity: SourceHttpIdentity, fullUrl: string): SourceWebSession | undefined {
    const origin = sourceWebOrigin(fullUrl)
    const session = this.current(identity.sourceId, origin)
    if (session === undefined || session.status.state !== 'available' ||
      identity.sourceVersion !== session.entry.manifestVersion || identity.packageIdentity !== session.packageIdentity || origin !== session.status.origin ||
      !identity.webSessionOrigins.includes(origin)) return undefined
    return session
  }

  requestSession(identity: SourceHttpIdentity, fullUrl: string): SourceWebRequestSession | undefined {
    const session = this.authorizedRequestSession(identity, fullUrl)
    if (session === undefined) return undefined
    // UI-runtime callback only. The Web engine enforces URL/path/secure/expiry.
    // Cookie is never persisted by this store, logged, or included in WASM results.
    let cookie = ''
    try { cookie = readSourceWebCookies(fullUrl) } catch (_error) {}
    return { userAgent: session.userAgent, cookie }
  }

  pendingRequestSession(identity: SourceHttpIdentity, fullUrl: string,
    proof: SourcePendingWebSessionRequest): SourceWebRequestSession | undefined {
    const session = this.pending.get(identity.sourceId)
    if (session === undefined || session.status.sessionId !== proof.sessionId ||
      session.status.initialUrl !== proof.initialUrl ||
      sourceWebOrigin(fullUrl) !== session.status.origin ||
      (sourceWebOrigin(proof.documentUrl) !== session.status.origin &&
        !this.canProbeRedirectedDocument(identity.sourceId, proof.sessionId, proof.documentUrl)) ||
      identity.sourceVersion !== session.entry.manifestVersion || identity.packageIdentity !== session.packageIdentity ||
      !identity.webSessionOrigins.includes(session.status.origin) ||
      sourceWebPackageIdentity(session.registry.lookup(identity.sourceId).entry ?? session.entry) !== session.packageIdentity ||
      session.registry.lookup(identity.sourceId).entry?.enabled !== true ||
      proof.userAgent.trim().length === 0 || /[\r\n]/.test(proof.userAgent) ||
      (session.userAgent.length > 0 && session.userAgent !== proof.userAgent)) return undefined
    // This does not publish or persist a grant. Ordinary requests still use requestSession.
    try { return { userAgent: proof.userAgent, cookie: readSourceWebCookies(fullUrl) } }
    catch (_error) { return undefined }
  }

  acceptPendingResponseCookies(identity: SourceHttpIdentity, fullUrl: string,
    proof: SourcePendingWebSessionRequest, values: string[]): void {
    if (this.pendingRequestSession(identity, fullUrl, proof) === undefined) return
    this.writeResponseCookies(fullUrl, values)
  }

  acceptResponseCookies(identity: SourceHttpIdentity, fullUrl: string, values: string[]): void {
    // Only a currently granted exact source/origin may update the system jar.
    if (this.requestSession(identity, fullUrl) === undefined) return
    this.writeResponseCookies(fullUrl, values)
  }

  private writeResponseCookies(fullUrl: string, values: string[]): void {
    let updated = false
    values.forEach((value: string) => {
      if (value.length === 0 || value.length > 40960 || /[\r\n]/.test(value)) return
      try {
        webview.WebCookieManager.configCookieSync(fullUrl, value, false, true)
        updated = true
      } catch (_error) { /* Invalid server cookies do not expose values or change the response. */ }
    })
    if (updated) {
      try { webview.WebCookieManager.saveCookieSync() } catch (_error) {}
    }
  }

  private current(sourceId: string, origin?: string): SourceWebSession | undefined {
    let key: string | undefined = origin === undefined ? undefined : sourceSessionKey(sourceId, origin)
    if (key === undefined) {
      this.persisted.forEach((record: PersistedWebSession, candidate: string) => {
        if (record.sourceId === sourceId) key = candidate
      })
    }
    if (key === undefined) return undefined
    const session = this.sessions.get(key)
    const record = this.persisted.get(key)
    const registry = session?.registry ?? this.registry
    if (record === undefined || registry === undefined) return undefined
    const entry = registry.lookup(sourceId).entry
    if (entry === undefined || !entry.enabled ||
      (entry.sessionStorageIdentity === undefined && entry.manifestVersion !== record.sourceVersion) ||
      sourceSessionStorageIdentity(entry) !== record.packageIdentity ||
      !(entry.webSessionOrigins ?? []).includes(record.origin)) {
      this.revokeInvalid(sourceId)
      return undefined
    }
    if (session?.entry === entry) return session
    const status: SourceWebSessionStatus = { sourceId, sessionId: util.generateRandomUUID(true),
      initialUrl: record.origin + '/', origin: record.origin, state: 'available' }
    const rebound: SourceWebSession = { status, registry, entry, packageIdentity: sourceWebPackageIdentity(entry),
      userAgent: record.userAgent }
    this.sessions.set(key, rebound)
    return rebound
  }

  private revokeInvalid(sourceId: string): void {
    try { this.revoke(sourceId) } catch (_error) {
      DiagnosticLogger.warn('source_web_session', 'revoke_persist_failed', 'reason=storage_write_failed')
    }
  }

  private persist(): void {
    if (this.storagePath.length === 0) return
    const records: PersistedWebSession[] = []
    this.persisted.forEach((record: PersistedWebSession) => { records.push(record) })
    const document: PersistedWebSessions = { schemaVersion: 1, sessions: records }
    writeAppTextFile(this.storagePath, JSON.stringify(document))
  }
}

export const appSourceWebSessionStore: SourceWebSessionStore = new SourceWebSessionStore()
