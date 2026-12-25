import { taskpool } from '@kit.ArkTS'
import { SourcePrivateSessionHost } from './SourcePrivateSessionHost'
import { SourceBodyHost } from './SourceBodyHost'
import { executeSourceRuntimeRequest, runBrowseSourceOperationTask, runLocalCoverOperationTask } from './SourceRuntimeWorker'
import { sourceRuntimeExecutionHasDnsBootstrap, sourceRuntimeExecutionSourceId } from './SourceRuntimeExecutionIdentity'
import { sourceRequestWithEnvironment } from './SourceRuntimeEnvironment'

export enum SourceWorkerPriority {
  FOREGROUND = 'foreground',
  BACKGROUND = 'background',
}

interface PendingSourceWorkerOperation {
  sourceId: string
  requestJson: string
  wasmBytes: Uint8Array
  httpContextJson: string
  browse: boolean
  priority: SourceWorkerPriority
  maxPerSource: number
  isActive?: () => boolean
  resolve: (value: string) => void
  reject: (reason: Object) => void
}

// Reserve two foreground slots out of twelve total source workers. Keep the native limit in sync.
const SOURCE_OPERATION_CONCURRENCY: number = 12
const SOURCE_BACKGROUND_CONCURRENCY: number = 10
const SOURCE_MAX_PER_SOURCE_CONCURRENCY: number = 10
export const SOURCE_NON_NETWORK_MAX_PER_SOURCE: number = SOURCE_OPERATION_CONCURRENCY
const activeSourceCounts: Map<string, number> = new Map<string, number>()
const pendingOperations: PendingSourceWorkerOperation[] = []
let activeOperations: number = 0
let activeBackgroundOperations: number = 0
let unidentifiedActive: boolean = false
const LOCAL_COVER_CONCURRENCY: number = 2
const pendingLocalCovers: (() => Promise<void>)[] = []
const localCoverFallbackTails: Map<string, Promise<void>> = new Map<string, Promise<void>>()
let activeLocalCovers: number = 0

function contextWithBodySupport(contextJson: string): string {
  try {
    const original = JSON.parse(contextJson) as Record<string, Object>
    const context: Record<string, Object> = {}
    for (const key of Object.keys(original)) {
      if (key !== 'sourceBodyAvailable') context[key] = original[key]
    }
    if (SourceBodyHost.available()) context['sourceBodyAvailable'] = true
    return JSON.stringify(context)
  } catch (_error) { return contextJson }
}

function startWaitingLocalCovers(): void {
  while (activeLocalCovers < LOCAL_COVER_CONCURRENCY && pendingLocalCovers.length > 0) {
    const run = pendingLocalCovers.shift()
    if (run === undefined) return
    activeLocalCovers += 1
    run().finally((): void => {
      activeLocalCovers -= 1
      startWaitingLocalCovers()
    })
  }
}

function normalizeWorkerMaxPerSource(value: number | undefined,
  priority: SourceWorkerPriority = SourceWorkerPriority.FOREGROUND): number {
  if (value === undefined || !Number.isFinite(value)) return 1
  const cap = priority === SourceWorkerPriority.BACKGROUND
    ? SOURCE_MAX_PER_SOURCE_CONCURRENCY
    : SOURCE_OPERATION_CONCURRENCY
  return Math.min(cap, Math.max(1, Math.round(value)))
}

function hasPendingForegroundForSource(sourceId: string): boolean {
  return pendingOperations.some((operation: PendingSourceWorkerOperation): boolean =>
    operation.sourceId === sourceId && operation.priority === SourceWorkerPriority.FOREGROUND)
}

function canAdmit(operation: PendingSourceWorkerOperation): boolean {
  if (unidentifiedActive) return false
  if (operation.sourceId.length === 0) return activeOperations === 0
  if (operation.priority === SourceWorkerPriority.BACKGROUND &&
    activeBackgroundOperations >= SOURCE_BACKGROUND_CONCURRENCY) {
    return false
  }
  const activeForSource = activeSourceCounts.get(operation.sourceId) ?? 0
  if (activeForSource >= operation.maxPerSource) return false
  if (operation.priority === SourceWorkerPriority.BACKGROUND &&
    hasPendingForegroundForSource(operation.sourceId)) {
    return false
  }
  return true
}

function startWaitingSourceOperations(): void {
  while (activeOperations < SOURCE_OPERATION_CONCURRENCY && pendingOperations.length > 0) {
    const first = pendingOperations.findIndex(canAdmit)
    if (first < 0) return
    const sourceId = pendingOperations[first].sourceId
    // Preserve FIFO between different sources. Within one source, an interactive
    // request may pass background work that has not started. Reader page images
    // retain foreground priority; native per-source caps stay enforced.
    const foreground = pendingOperations.findIndex((operation: PendingSourceWorkerOperation): boolean =>
      operation.sourceId === sourceId && operation.priority === SourceWorkerPriority.FOREGROUND && canAdmit(operation))
    const next = pendingOperations.splice(foreground < 0 ? first : foreground, 1)[0]
    try {
      if (next.isActive !== undefined && !next.isActive()) {
        next.reject(new Error('search_cancelled'))
        continue
      }
    } catch (error) {
      next.reject(error as Object)
      continue
    }
    const isBackground = next.priority === SourceWorkerPriority.BACKGROUND
    activeOperations += 1
    if (isBackground) activeBackgroundOperations += 1
    if (sourceId.length === 0) unidentifiedActive = true
    else activeSourceCounts.set(sourceId, (activeSourceCounts.get(sourceId) ?? 0) + 1)
    Promise.resolve().then((): Promise<string> => {
      if (next.isActive !== undefined && !next.isActive()) return Promise.reject(new Error('search_cancelled'))
      return runSourceWorker(next.requestJson, next.wasmBytes, next.httpContextJson, next.browse,
        next.browse || isBackground, next.maxPerSource)
    }).then(next.resolve, next.reject).finally((): void => {
      activeOperations -= 1
      if (isBackground) activeBackgroundOperations -= 1
      if (sourceId.length === 0) unidentifiedActive = false
      else {
        const remaining = (activeSourceCounts.get(sourceId) ?? 1) - 1
        if (remaining <= 0) activeSourceCounts.delete(sourceId)
        else activeSourceCounts.set(sourceId, remaining)
      }
      startWaitingSourceOperations()
    })
  }
}

function enqueueSourceWorker(requestJson: string, wasmBytes: Uint8Array, httpContextJson: string,
  browse: boolean, priority: SourceWorkerPriority, isActive?: () => boolean, maxPerSource: number = 1): Promise<string> {
  requestJson = sourceRequestWithEnvironment(requestJson)
  const scopeCurrent = SourcePrivateSessionHost.callAdmission(httpContextJson)
  const current = (): boolean => scopeCurrent() && (isActive === undefined || isActive())
  return new Promise<string>((resolve, reject) => {
    pendingOperations.push({ sourceId: sourceRuntimeExecutionSourceId(httpContextJson), requestJson, wasmBytes,
      httpContextJson: contextWithBodySupport(httpContextJson), browse, priority,
      maxPerSource: normalizeWorkerMaxPerSource(maxPerSource, priority), isActive: current, resolve, reject })
    startWaitingSourceOperations()
  })
}

// UI-side lifecycle only. The worker must retain its Native-only import graph.
// A trapped/cancelled module cannot leave its private-session initializer owned.
/** @throws 书源任务或结果交接失败时向请求调用方传播。 */
async function runSourceWorker(requestJson: string, wasmBytes: Uint8Array,
  httpContextJson: string, browse: boolean, copyOnAdmission: boolean, maxPerSource: number = 1): Promise<string> {
  let publicInitializationAllowed = false
  if (sourceRuntimeExecutionHasDnsBootstrap(httpContextJson)) {
    try {
      const request = JSON.parse(requestJson) as Record<string, Object>
      const hints = request['hostHints'] as Record<string, Object> | undefined
      // Comments are user-initiated network reads too. They need the same declared
      // public channel preparation; this does not grant credentials or new origins.
      publicInitializationAllowed = hints?.['network'] === true && ['search', 'get_manga', 'get_chapters', 'get_pages',
        'get_manga_list', 'get_home', 'get_listings', 'get_filters', 'get_image_request', 'get_comments', 'authenticate'].includes(request['operation'] as string)
    } catch (_error) {}
  }
  const call = SourcePrivateSessionHost.beginCall(httpContextJson, publicInitializationAllowed)
  try {
    // Browse and queued cover requests keep the immutable installed bytes by
    // reference until admission. Foreground image/detail callers pass a snapshot.
    const workerBytes = copyOnAdmission ? new Uint8Array(wasmBytes.byteLength) : wasmBytes
    if (copyOnAdmission) workerBytes.set(wasmBytes)
    const response = browse
      ? await taskpool.execute(runBrowseSourceOperationTask, requestJson, workerBytes, call.httpContextJson) as string
      : (maxPerSource > 1
        ? await taskpool.execute(executeSourceRuntimeRequest, requestJson, workerBytes, call.httpContextJson, maxPerSource) as string
        : await taskpool.execute(executeSourceRuntimeRequest, requestJson, workerBytes, call.httpContextJson) as string)
    if (!SourcePrivateSessionHost.webTokenResultIsCurrent(call.id)) {
      const parsed = JSON.parse(response) as Record<string, Object>
      // Preserve the 401 result that invalidated its own session. A late success must not reach the caller.
      if (parsed?.['ok'] === true) throw new Error('source_request_cancelled')
    }
    return call.id.length === 0 ? response : SourceBodyHost.handoff(response, requestJson,
      { sourceId: sourceRuntimeExecutionSourceId(call.httpContextJson),
        packageIdentity: (JSON.parse(call.httpContextJson) as Record<string, string>)['packageIdentity'], callId: call.id })
  } finally {
    if (call.id.length > 0) {
      SourceBodyHost.finishCall(call.id)
      SourcePrivateSessionHost.finishCall(call.id)
    }
  }
}

export function executeSourceRequestInWorker(requestJson: string, wasmBytes: Uint8Array,
  httpContextJson: string, priority: SourceWorkerPriority = SourceWorkerPriority.FOREGROUND,
  isActive?: () => boolean, maxPerSource: number = 1): Promise<string> {
  return enqueueSourceWorker(requestJson, wasmBytes, httpContextJson, false, priority, isActive, maxPerSource)
}

// Only host cover callers can opt in. A restricted run never owns a private
// session or opens HTTP. If it needs either, queue the original request once.
export function executeSourceCoverRequestInWorker(requestJson: string, wasmBytes: Uint8Array,
  httpContextJson: string): Promise<string> {
  requestJson = sourceRequestWithEnvironment(requestJson)
  const sourceId = sourceRuntimeExecutionSourceId(httpContextJson)
  if (sourceId.length === 0) return enqueueSourceWorker(requestJson, wasmBytes, httpContextJson, false,
    SourceWorkerPriority.BACKGROUND)
  const current = SourcePrivateSessionHost.callAdmission(httpContextJson)
  const probe = new Promise<string>((resolve, reject) => {
    pendingLocalCovers.push(async (): Promise<void> => {
      if (!current()) {
        reject(new Error('search_cancelled'))
        return
      }
      try {
        resolve(await taskpool.execute(runLocalCoverOperationTask, requestJson, new Uint8Array(wasmBytes),
          contextWithBodySupport(httpContextJson)) as string)
      } catch (_error) {
        resolve('')
      }
    })
    startWaitingLocalCovers()
  })
  return new Promise<string>((resolve, reject) => {
    // A fast local answer can return immediately. The fallbacks enter the
    // ordinary lane in their original same-source order even if probes finish
    // out of order. No probe slot waits for an ordinary call to complete.
    const previous = localCoverFallbackTails.get(sourceId) ?? Promise.resolve()
    const classified = probe.then(async (response: string): Promise<void> => {
      if (response.length === 0) {
        await previous
        if (!current()) throw new Error('search_cancelled')
        resolve(enqueueSourceWorker(requestJson, wasmBytes, httpContextJson, false,
          SourceWorkerPriority.BACKGROUND, current))
      } else {
        if (!current()) throw new Error('search_cancelled')
        resolve(response)
      }
    }).catch(reject)
    const tail = previous.then((): Promise<void> => classified)
    localCoverFallbackTails.set(sourceId, tail)
    tail.finally((): void => {
      if (localCoverFallbackTails.get(sourceId) === tail) localCoverFallbackTails.delete(sourceId)
    })
  })
}

export function runBrowseSourceRequestInWorker(requestJson: string, wasmBytes: Uint8Array,
  httpContextJson: string, isActive?: () => boolean): Promise<string> {
  return enqueueSourceWorker(requestJson, wasmBytes, httpContextJson, true, SourceWorkerPriority.FOREGROUND, isActive)
}
