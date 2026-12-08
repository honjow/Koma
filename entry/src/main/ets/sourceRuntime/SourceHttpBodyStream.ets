import { http } from '@kit.NetworkKit'
import { SourceBodyHost, SourceBodyRef } from './SourceBodyHost'
import { SourcePrivateSessionScope } from './SourcePrivateSessionHost'

export interface SourceBodyHop { status: number; headers: Object; bodyRef: SourceBodyRef }

/** Spool each received chunk, rather than accumulate a complete Base64 envelope.
 * The synchronous source import returns a readable reference after the transfer;
 * it does not promise concurrent reads while the import is still blocked.
 * @throws 创建引用、传输、写入或监听清理失败时交由请求流程处理。
 */
export async function requestSourceBodyStream(request: http.HttpRequest, target: string,
  options: http.HttpRequestOptions, scope: SourcePrivateSessionScope, current: () => boolean,
  onHeaders?: () => void): Promise<SourceBodyHop> {
  const body = SourceBodyHost.create(scope)
  let headers: Object = {} as Record<string, Object>
  let resolveEnd: () => void = (): void => {}
  const ended = new Promise<void>((resolve) => { resolveEnd = resolve })
  let rejectFailure: (reason: Error) => void = (_reason: Error): void => {}
  const failed = new Promise<SourceBodyHop>((_resolve, reject) => { rejectFailure = reject })
  const timer = setInterval((): void => {
    if (!current()) rejectFailure(new Error('source_request_cancelled'))
  }, 100)
  const deadline = setTimeout((): void => rejectFailure(new Error('timeout')),
    Math.max(1, options.readTimeout ?? 20000) + 1000)
  let accepted = false
  let listeningEnd = false
  let listeningData = false
  try {
    request.on('headersReceive', (value: Object): void => { headers = value; onHeaders?.() })
    request.on('dataEnd', resolveEnd)
    listeningEnd = true
    request.on('dataReceive', (chunk: ArrayBuffer): void => {
      try {
        if (!current()) throw new Error('source_request_cancelled')
        SourceBodyHost.append(scope, body.id, chunk)
        body.length += chunk.byteLength
      } catch (error) { rejectFailure(error as Error) }
    })
    listeningData = true
    const pending = request.requestInStream(target, options).then(async (status: number): Promise<SourceBodyHop> => {
      await ended
      if (!current()) throw new Error('source_request_cancelled')
      return { status, headers, bodyRef: body }
    })
    const result = await Promise.race([pending, failed])
    accepted = true
    return result
  } finally {
    clearInterval(timer)
    clearTimeout(deadline)
    resolveEnd()
    let cleanupFailed = false
    let cleanupError: Error = new Error('source_body_listener_cleanup_failed')
    if (listeningData) {
      try { request.off('dataReceive') } catch (error) { cleanupFailed = true; cleanupError = error as Error }
    }
    if (listeningEnd) {
      try { request.off('dataEnd') } catch (error) {
        if (!cleanupFailed) cleanupError = error as Error
        cleanupFailed = true
      }
    }
    // A reference can be returned only if both listener detach operations succeeded.
    if (!accepted || cleanupFailed) SourceBodyHost.close(scope, body.id)
    if (accepted && cleanupFailed) throw cleanupError
  }
}
