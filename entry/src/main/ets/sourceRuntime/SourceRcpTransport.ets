import { rcp } from '@kit.RemoteCommunicationKit'
import { deviceInfo } from '@kit.BasicServicesKit'
import { url, util } from '@kit.ArkTS'
import { inflateSourceGzip } from '../model/SourceRequiredImageDecodePrimitives'

export interface SourceRcpHopResponse { status: number; bytes: ArrayBuffer; headers: Object }
export interface SourceRcpHopOptions {
  ip?: string
  maxBytes?: number
  freshHttp11?: boolean
  preferHttp11?: boolean
  onProgress?: (loaded: number, total: number) => void
}

export class SourceRcpTransportFailure extends Error {
  code: number = 0
  fixedCode: string
  networkPerformed: boolean
  constructor(reason: string, performed: boolean = false) {
    super('source HTTP transport failed')
    this.fixedCode = reason; this.networkPerformed = performed
    if (reason === 'timeout') this.code = 2300028
  }
}

const SOURCE_RCP_POOL_MAX_SESSIONS: number = 8
const SOURCE_RCP_POOL_IDLE_MS: number = 30000
const SOURCE_RCP_POOL_SWEEP_MS: number = 10000

interface PooledRcpSession {
  key: string
  session: rcp.Session
  inFlight: number
  lastUsedAt: number
  closing: boolean
}

const pooledRcpSessions: PooledRcpSession[] = []
let pooledRcpSweepTimer: number | undefined = undefined

function closeRcpSessionSafely(session: rcp.Session): void {
  try { session.close() } catch (_error) {}
}

function stopRcpSweepTimerIfEmpty(): void {
  if (pooledRcpSessions.length === 0 && pooledRcpSweepTimer !== undefined) {
    clearInterval(pooledRcpSweepTimer)
    pooledRcpSweepTimer = undefined
  }
}

function sweepIdleRcpSessions(): void {
  const now = Date.now()
  for (let index = pooledRcpSessions.length - 1; index >= 0; index -= 1) {
    const entry = pooledRcpSessions[index]
    if (entry.inFlight === 0 && (entry.closing || now - entry.lastUsedAt >= SOURCE_RCP_POOL_IDLE_MS)) {
      pooledRcpSessions.splice(index, 1)
      closeRcpSessionSafely(entry.session)
    }
  }
  stopRcpSweepTimerIfEmpty()
}

function ensureRcpSweepTimer(): void {
  if (pooledRcpSweepTimer !== undefined) return
  pooledRcpSweepTimer = setInterval((): void => { sweepIdleRcpSessions() }, SOURCE_RCP_POOL_SWEEP_MS)
}

function acquirePooledRcpSession(key: string): PooledRcpSession | undefined {
  const now = Date.now()
  for (let index = 0; index < pooledRcpSessions.length; index += 1) {
    const entry = pooledRcpSessions[index]
    if (entry.key === key && !entry.closing) {
      entry.inFlight += 1
      entry.lastUsedAt = now
      return entry
    }
  }
  if (pooledRcpSessions.length >= SOURCE_RCP_POOL_MAX_SESSIONS) {
    let evictIndex = -1
    let oldestUsed = Number.MAX_SAFE_INTEGER
    for (let index = 0; index < pooledRcpSessions.length; index += 1) {
      const candidate = pooledRcpSessions[index]
      if (candidate.inFlight === 0 && candidate.lastUsedAt < oldestUsed) {
        oldestUsed = candidate.lastUsedAt
        evictIndex = index
      }
    }
    if (evictIndex < 0) return undefined
    const evicted = pooledRcpSessions.splice(evictIndex, 1)[0]
    closeRcpSessionSafely(evicted.session)
  }
  const session = rcp.createSession({
    connectionConfiguration: { maxConnectionsPerHost: 10, maxTotalConnections: 32 },
  })
  const created: PooledRcpSession = { key, session, inFlight: 1, lastUsedAt: now, closing: false }
  pooledRcpSessions.push(created)
  ensureRcpSweepTimer()
  return created
}

function releasePooledRcpSession(entry: PooledRcpSession): void {
  entry.inFlight = Math.max(0, entry.inFlight - 1)
  entry.lastUsedAt = Date.now()
  if (entry.closing && entry.inFlight === 0) {
    const index = pooledRcpSessions.indexOf(entry)
    if (index >= 0) pooledRcpSessions.splice(index, 1)
    closeRcpSessionSafely(entry.session)
    stopRcpSweepTimerIfEmpty()
  }
}

export function closePooledSourceRcpSessions(): void {
  for (let index = pooledRcpSessions.length - 1; index >= 0; index -= 1) {
    const entry = pooledRcpSessions[index]
    entry.closing = true
    if (entry.inFlight === 0) {
      pooledRcpSessions.splice(index, 1)
      closeRcpSessionSafely(entry.session)
    }
  }
  stopRcpSweepTimerIfEmpty()
}

export function sourceRcpPublicUrl(value: string): url.URL {
  let parsed: url.URL
  try { parsed = new url.URL(value) } catch (_error) { throw new SourceRcpTransportFailure('invalid_request') }
  if (!['http:', 'https:'].includes(parsed.protocol) || parsed.username.length > 0 || parsed.password.length > 0 ||
    /[\u0000-\u0020\u007f]/.test(value)) throw new SourceRcpTransportFailure('invalid_request')
  return parsed
}

/** A single RCP hop only. The original URL retains TLS SNI/hostname checking;
 * no CookieRepository, cache, custom certificate verifier, global DNS or proxy override is created.
 * @throws 会话创建、请求或响应处理失败时向调用方传播。 */
export async function requestSourceRcpHop(fullUrl: string, method: string, headers: Record<string, string>,
  body: string, timeoutMs: number, current: () => boolean, options: SourceRcpHopOptions = {},
): Promise<SourceRcpHopResponse> {
  if (!current()) throw new SourceRcpTransportFailure('source_request_cancelled')
  const parsed = sourceRcpPublicUrl(fullUrl)
  const maxBytes = options.maxBytes ?? 4 * 1024 * 1024
  const ip = options.ip
  const transfer: rcp.TransferConfiguration = {
    autoRedirect: false, timeout: { connectMs: timeoutMs, transferMs: timeoutMs, inactivityMs: timeoutMs },
  }
  if (options.freshHttp11 === true) transfer.connectionReusePolicy = 'forbidden'
  if (options.freshHttp11 === true || options.preferHttp11 === true) {
    // A source requesting a fresh HTTP/1.1 connection requires API 26.
    // Suwayomi's .local DNS fallback must remain usable on API 23–25.
    if (deviceInfo.apiAvailable('26.0.0')) {
      transfer.httpVersionSelectCallback = (_target: rcp.URL): rcp.HttpVersion => '1.1'
    } else if (options.freshHttp11 === true) {
      throw new SourceRcpTransportFailure('unsupported')
    }
  }
  const configuration: rcp.Configuration = { proxy: 'system', transfer }
  if (options.onProgress !== undefined) {
    const notify = options.onProgress
    configuration.tracing = { httpEventsHandler: { onDownloadProgress: (total: number, loaded: number): void => {
      if (current()) notify(loaded, total)
    } } }
  }
  if (ip !== undefined) configuration.dns = { dnsRules: [{ host: parsed.hostname,
    port: parsed.port.length > 0 ? Number(parsed.port) : parsed.protocol === 'https:' ? 443 : 80, ipAddresses: [ip] }] }
  const request = new rcp.Request(fullUrl, method, headers, body.length > 0 ? body : undefined)
  request.configuration = configuration
  if (options.freshHttp11 === true) request.cacheControl = { noCache: true, noStore: true }
  const usePool = options.freshHttp11 !== true
  const poolKey = `${options.preferHttp11 === true ? 'h11' : 'default'}|${ip ?? ''}`
  const pooled = usePool ? acquirePooledRcpSession(poolKey) : undefined
  const session = pooled !== undefined ? pooled.session : rcp.createSession()
  const chunks: Uint8Array[] = []
  let size = 0
  let failure = ''
  const cancel = (): void => { try { session.cancel(request) } catch (_error) {} }
  request.destination = (incoming: ArrayBuffer): void => {
    if (failure.length > 0) return
    size += incoming.byteLength
    if (size > maxBytes || !current()) {
      failure = size > maxBytes ? 'response_too_large' : 'source_request_cancelled'
      cancel()
      return
    }
    chunks.push(new Uint8Array(incoming).slice())
  }
  const started = Date.now()
  const timer = setInterval((): void => {
    if (failure.length > 0) return
    if (!current() || Date.now() - started >= timeoutMs) {
      failure = current() ? 'timeout' : 'source_request_cancelled'
      cancel()
    }
  }, 50)
  try {
    const response = await session.fetch(request)
    if (failure.length > 0) throw new SourceRcpTransportFailure(failure, true)
    if (!current()) throw new SourceRcpTransportFailure('source_request_cancelled', true)
    // Some platform implementations expose a body for a zero-callback response.
    if (chunks.length === 0 && response.body !== undefined) { size = response.body.byteLength; chunks.push(new Uint8Array(response.body)) }
    if (size > maxBytes) throw new SourceRcpTransportFailure('response_too_large', true)
    const bytes = new Uint8Array(size)
    let offset = 0
    chunks.forEach((chunk: Uint8Array): void => { bytes.set(chunk, offset); offset += chunk.length })
    let result = bytes.buffer as ArrayBuffer
    if (bytes.length >= 2 && bytes[0] === 0x1f && bytes[1] === 0x8b) {
      const end = bytes.length
      const decodedSize = end < 18 ? 0 : (bytes[end - 4] | bytes[end - 3] << 8 | bytes[end - 2] << 16 | bytes[end - 1] << 24) >>> 0
      if (decodedSize < 1 || decodedSize > maxBytes) throw new SourceRcpTransportFailure('response_too_large', true)
      result = await inflateSourceGzip(result)
      if (result.byteLength > maxBytes) throw new SourceRcpTransportFailure('response_too_large', true)
    }
    if (!current()) throw new SourceRcpTransportFailure('source_request_cancelled', true)
    return { status: response.statusCode, bytes: result, headers: response.headers }
  } catch (error) {
    if (error instanceof SourceRcpTransportFailure) throw error
    const code = (error as SourceRcpTransportFailure).code
    if (!failure && options.preferHttp11 && code === 1007900016) {
      const framing = new SourceRcpTransportFailure('network_error', true)
      framing.code = code
      throw framing
    }
    throw new SourceRcpTransportFailure(failure.length > 0 ? failure : code === 1007900028 ? 'timeout' : 'network_error', true)
  } finally {
    clearInterval(timer)
    if (pooled !== undefined) releasePooledRcpSession(pooled)
    else session.close()
  }
}

export function sourceRcpResponseText(bytes: ArrayBuffer): string {
  return util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(new Uint8Array(bytes))
}
