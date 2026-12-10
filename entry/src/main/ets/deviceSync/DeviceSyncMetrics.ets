import { systemDateTime } from '@kit.BasicServicesKit'

// One in-memory round, with only fixed protocol labels; no remote paths or data.
export function syncMetricUptime(): number {
  try { return systemDateTime.getUptime(systemDateTime.TimeType.STARTUP) } catch (_error) { return 0 }
}

const SYNC_SLICE_MS: number = 4
const SYNC_IDLE_YIELD_MS: number = 1
const INTERACTIVE_SYNC_SLICE_MS: number = 2
const INTERACTIVE_SYNC_YIELD_MS: number = 9
const ROOT_SCROLL_SETTLE_MS: number = 120
let readerMoving = false
let rootScrollUntil = 0

export function setDeviceSyncReaderMoving(moving: boolean): void {
  readerMoving = moving
}

export function noteDeviceSyncRootScroll(): void {
  rootScrollUntil = syncMetricUptime() + ROOT_SCROLL_SETTLE_MS
}

export class DeviceSyncSliceBudget {
  readonly started = syncMetricUptime()
  yields = 0
  motionYields = 0
  private sliceStarted = this.started
  private longestSlice = 0
  private readonly guard: () => void

  constructor(guard: () => void) {
    this.guard = guard
  }

  yieldIfNeeded(): Promise<void> | undefined {
    const now = syncMetricUptime()
    const moving = readerMoving || now < rootScrollUntil
    const elapsed = now - this.sliceStarted
    if (elapsed < (moving ? INTERACTIVE_SYNC_SLICE_MS : SYNC_SLICE_MS)) return undefined
    this.longestSlice = Math.max(this.longestSlice, elapsed)
    this.yields++
    if (moving) this.motionYields++
    // Several zero-delay continuations can keep the same native event loop
    // busy. Leave it time to deliver the first touch, and leave a full 120 Hz
    // frame during Reader or root-list motion.
    return new Promise<void>((resume: () => void): void => {
      setTimeout(resume, moving ? INTERACTIVE_SYNC_YIELD_MS : SYNC_IDLE_YIELD_MS)
    }).then((): void => {
      this.guard()
      this.sliceStarted = syncMetricUptime()
    })
  }

  peak(): number {
    return Math.max(this.longestSlice, syncMetricUptime() - this.sliceStarted)
  }
}

export interface SyncRequestMetrics {
  method: string
  namespace: string
  attempts: number
  successful: number
  retries: number
  elapsedMs: number
  maxMs: number
}

export interface SyncRoundMetrics {
  wallMs: number
  requests: SyncRequestMetrics[]
}

function duration(value: number): number {
  return Number.isFinite(value) && value > 0 ? Math.round(value) : 0
}

/** Elapsed request times overlap under concurrency; wallMs is measured separately. */
export class DeviceSyncMetrics {
  private readonly startMs: number
  private readonly requests: SyncRequestMetrics[] = []

  constructor(startMs: number) { this.startMs = startMs }

  record(method: string, namespace: string, status: number, elapsedMs: number, retry: boolean): void {
    if (!['GET', 'PROPFIND', 'PUT', 'MKCOL', 'DELETE'].includes(method) ||
      !['v1', 'v2', 'v3', 'v4', 'v5', 'directory'].includes(namespace)) return
    let row = this.requests.find((entry: SyncRequestMetrics): boolean =>
      entry.method === method && entry.namespace === namespace)
    if (row === undefined) {
      row = { method, namespace, attempts: 0, successful: 0, retries: 0, elapsedMs: 0, maxMs: 0 }
      this.requests.push(row)
    }
    const ms = duration(elapsedMs)
    row.attempts++
    if (status >= 200 && status < 300) row.successful++
    if (retry) row.retries++
    row.elapsedMs += ms
    row.maxMs = Math.max(row.maxMs, ms)
  }

  snapshot(nowMs: number): SyncRoundMetrics {
    return { wallMs: duration(nowMs - this.startMs), requests: this.requests.map((row: SyncRequestMetrics): SyncRequestMetrics =>
      ({ method: row.method, namespace: row.namespace, attempts: row.attempts, successful: row.successful,
        retries: row.retries, elapsedMs: row.elapsedMs, maxMs: row.maxMs })) }
  }
}
