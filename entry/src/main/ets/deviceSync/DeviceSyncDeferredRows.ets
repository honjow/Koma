import { DeviceSyncSliceBudget, syncMetricUptime } from './DeviceSyncMetrics'

interface DeferredRows {
  load: () => Object[]
  loadBatches: (budget: DeviceSyncSliceBudget) => Promise<Object[]>
  encoded?: () => Promise<string>
  result?: Object[]
}

// The placeholder belongs to the snapshot that created it. Older snapshots
// remain valid while an intent or a journal record still references them.
const deferredRows: WeakMap<Object[], DeferredRows> = new WeakMap<Object[], DeferredRows>()

export function deferSyncRows(load: () => Object[], loadBatches: (budget: DeviceSyncSliceBudget) => Promise<Object[]>,
  encoded?: () => Promise<string>): Object[] {
  const placeholder: Object[] = []
  deferredRows.set(placeholder, { load, loadBatches, encoded })
  return placeholder
}

export function isDeferredSyncRows(rows: Object[]): boolean {
  return deferredRows.has(rows)
}

export function encodedSyncRows(rows: Object[]): Promise<string> | undefined {
  return deferredRows.get(rows)?.encoded?.()
}

export function readSyncRows(rows: Object[]): Object[] {
  const deferred = deferredRows.get(rows)
  if (deferred === undefined) return rows
  if (deferred.result === undefined) deferred.result = deferred.load()
  return deferred.result
}

export async function readSyncRowBatches(rows: Object[], budget: DeviceSyncSliceBudget): Promise<Object[]> {
  const deferred = deferredRows.get(rows)
  if (deferred === undefined) return rows
  if (deferred.result !== undefined) return deferred.result
  const result = await deferred.loadBatches(budget)
  if (deferred.result === undefined) deferred.result = result
  return deferred.result
}

export interface SyncCheckpointPayload {
  read: (start: number, end: number) => string
  readAsync: (start: number, end: number) => Promise<string>
}

export function deferCheckpointRows(payload: SyncCheckpointPayload, offsets: number[]): Object[] {
  const encoded = (): Promise<string> => payload.readAsync(offsets[1], offsets[2])
  return deferSyncRows((): Object[] => JSON.parse(payload.read(offsets[1], offsets[2])) as Object[],
    async (budget: DeviceSyncSliceBudget): Promise<Object[]> => {
      const result: Object[] = []
      for (let index = 3; index < offsets.length; index += 2) {
        const beforeRead = budget.beforePayload()
        if (beforeRead !== undefined) await beforeRead
        const body = await payload.readAsync(offsets[index], offsets[index + 1])
        const pause = budget.yieldIfNeeded()
        if (pause !== undefined) await pause
        // A new touch may have arrived while the file read was in flight.
        const beforeDecode = budget.beforePayload()
        if (beforeDecode !== undefined) await beforeDecode
        const started = syncMetricUptime()
        const batch = JSON.parse('[' + body + ']') as Object[]
        for (const row of batch) result.push(row)
        budget.measurePayload(started)
      }
      return result
    }, encoded)
}
