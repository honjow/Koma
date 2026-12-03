import { OfflineChapterDownloadManifest } from './OfflineDownloadStore'
import { BackupRestoreActivity } from './BackupRestoreActivity'
import { ReaderCancellation } from '@reader-kit/core'

export type OfflineDownloadRuntimeSignal = 'change' | 'progress'
export interface OfflineDownloadPageProgress {
  comicId: string
  chapterId: string
  downloadedPageCount: number
  pageCount: number
}

type OfflineDownloadListener = (signal: OfflineDownloadRuntimeSignal, progress?: OfflineDownloadPageProgress,
  comicId?: string, chapterId?: string) => void


interface OfflineDownloadExecution {
  filesDir: string
  comicId: string
  promise: Promise<OfflineChapterDownloadManifest>
  pauseRequested: boolean
  cancellation: ReaderCancellation
  downloadedPageCount?: number
}

interface OfflineDownloadAdmission {
  limit: () => number
  resolve: () => void
}

interface OfflineDownloadSlots {
  active: number
  waiting: OfflineDownloadAdmission[]
}

// App-process chapter ownership and page slots shared by requests to the same source.
// Worker reconciliation must finish before an execution starts.
export class OfflineDownloadRuntime {
  private static initializations: Map<string, Promise<void>> = new Map<string, Promise<void>>()
  private static initialized: Set<string> = new Set<string>()
  private static executions: Map<string, OfflineDownloadExecution> = new Map<string, OfflineDownloadExecution>()
  private static chapterRemovals: Map<string, Promise<void>> = new Map<string, Promise<void>>()
  private static comicRemovals: Map<string, Promise<number>> = new Map<string, Promise<number>>()
  private static slots: Map<string, OfflineDownloadSlots> = new Map<string, OfflineDownloadSlots>()
  private static listeners: Map<string, Set<OfflineDownloadListener>> =
    new Map<string, Set<OfflineDownloadListener>>()

  static initialize(filesDir: string, initialize: () => Promise<void>): Promise<void> {
    const existing = OfflineDownloadRuntime.initializations.get(filesDir)
    if (existing !== undefined) {
      return existing
    }
    const pending = BackupRestoreActivity.runWrite(() => Promise.resolve().then(initialize)).then(() => {
      OfflineDownloadRuntime.initialized.add(filesDir)
    }).catch((error: Error) => {
      OfflineDownloadRuntime.initializations.delete(filesDir)
      throw error
    })
    OfflineDownloadRuntime.initializations.set(filesDir, pending)
    return pending
  }

  static key(filesDir: string, comicId: string, chapterId: string): string {
    return JSON.stringify([filesDir, comicId, chapterId])
  }

  static sourceKey(kind: string | undefined, sourceId: string | undefined): string {
    return JSON.stringify([kind, sourceId ?? kind])
  }

  static isInitialized(filesDir: string): boolean {
    return OfflineDownloadRuntime.initialized.has(filesDir)
  }

  static isActive(filesDir: string, comicId: string, chapterId: string): boolean {
    return OfflineDownloadRuntime.executions.has(OfflineDownloadRuntime.key(filesDir, comicId, chapterId))
  }

  static isRemovingChapter(filesDir: string, comicId: string, chapterId: string): boolean {
    return OfflineDownloadRuntime.chapterRemovals.has(OfflineDownloadRuntime.key(filesDir, comicId, chapterId))
  }

  static async run(
    filesDir: string,
    comicId: string,
    chapterId: string,
    start: (cancellation: ReaderCancellation) => Promise<OfflineChapterDownloadManifest>,
    isCbzConversion: boolean = false,
  ): Promise<OfflineChapterDownloadManifest> {
    const key = OfflineDownloadRuntime.key(filesDir, comicId, chapterId)
    if (OfflineDownloadRuntime.chapterRemovals.has(key) ||
      OfflineDownloadRuntime.comicRemovals.has(JSON.stringify([filesDir, comicId]))) {
      throw new Error('download_remove_busy')
    }
    const existing = OfflineDownloadRuntime.executions.get(key)
    if (existing !== undefined) {
      return existing.promise
    }
    const cancellation = new ReaderCancellation()
    const write = (): Promise<OfflineChapterDownloadManifest> => Promise.resolve().then(() => {
      cancellation.check()
      return start(cancellation)
    })
    const execution: OfflineDownloadExecution = {
      filesDir,
      comicId,
      promise: isCbzConversion ? BackupRestoreActivity.runConversionWrite(write) : BackupRestoreActivity.runWrite(write),
      pauseRequested: false,
      cancellation,
    }
    OfflineDownloadRuntime.executions.set(key, execution)
    try {
      return await execution.promise
    } finally {
      OfflineDownloadRuntime.executions.delete(key)
      OfflineDownloadRuntime.publish(filesDir, comicId, chapterId)
    }
  }

  /** All page transfers for a source use its own shared budget. */
  static async runSourcePage<T>(filesDir: string, sourceId: string, limit: number, start: () => Promise<T>,
    cancellation?: ReaderCancellation): Promise<T> {
    const sourceKey = JSON.stringify([filesDir, sourceId])
    await OfflineDownloadRuntime.acquireSlot(sourceKey, (): number => limit, cancellation)
    try {
      cancellation?.check()
      return await start()
    } finally {
      OfflineDownloadRuntime.releaseSlot(sourceKey)
    }
  }

  static removeChapterDownload(filesDir: string, comicId: string, chapterId: string, remove: () => Promise<void>): Promise<void> {
    const key = OfflineDownloadRuntime.key(filesDir, comicId, chapterId)
    const existing = OfflineDownloadRuntime.chapterRemovals.get(key)
    if (existing !== undefined) return existing
    const execution = OfflineDownloadRuntime.executions.get(key)
    OfflineDownloadRuntime.requestChapterCancel(filesDir, comicId, chapterId)
    const pending = BackupRestoreActivity.runWrite(async (): Promise<void> => {
      if (execution !== undefined) await Promise.allSettled([execution.promise])
      await remove()
    }).finally(() => {
      OfflineDownloadRuntime.chapterRemovals.delete(key)
      OfflineDownloadRuntime.publish(filesDir)
    })
    OfflineDownloadRuntime.chapterRemovals.set(key, pending)
    return pending
  }

  static removeComicDownloads(filesDir: string, comicId: string, remove: () => Promise<number>): Promise<number> {
    const key = JSON.stringify([filesDir, comicId])
    const existing = OfflineDownloadRuntime.comicRemovals.get(key)
    if (existing !== undefined) return existing
    const pending = BackupRestoreActivity.runWrite(async (): Promise<number> => {
      const executions: Promise<OfflineChapterDownloadManifest>[] = []
      OfflineDownloadRuntime.executions.forEach((execution: OfflineDownloadExecution) => {
        if (execution.filesDir === filesDir && execution.comicId === comicId) {
          execution.pauseRequested = true
          execution.cancellation.cancel()
          executions.push(execution.promise)
        }
      })
      await Promise.allSettled(executions)
      return await remove()
    }).finally(() => {
      OfflineDownloadRuntime.comicRemovals.delete(key)
    })
    OfflineDownloadRuntime.comicRemovals.set(key, pending)
    return pending
  }

  private static acquireSlot(filesDir: string, limit: () => number, cancellation?: ReaderCancellation): Promise<void> {
    cancellation?.check()
    return new Promise<void>((resolve, reject) => {
      let slots = OfflineDownloadRuntime.slots.get(filesDir)
      if (slots === undefined) {
        slots = { active: 0, waiting: [] }
        OfflineDownloadRuntime.slots.set(filesDir, slots)
      }
      const waiting = slots.waiting
      let detach: (() => void) | undefined
      const admission: OfflineDownloadAdmission = { limit, resolve: (): void => {
        detach?.()
        resolve()
      } }
      waiting.push(admission)
      detach = cancellation?.onCancel((): void => {
        waiting.splice(waiting.indexOf(admission), 1)
        reject(new Error('reader_request_cancelled'))
        OfflineDownloadRuntime.admitWaiting(filesDir)
      })
      OfflineDownloadRuntime.admitWaiting(filesDir)
    })
  }

  private static admitWaiting(filesDir: string): void {
    const slots = OfflineDownloadRuntime.slots.get(filesDir)
    if (slots === undefined) return
    while (slots.waiting.length > 0) {
      const next = slots.waiting[0]
      const limit = Math.max(1, Math.floor(next.limit()))
      if (slots.active >= limit) break
      slots.waiting.shift()
      slots.active += 1
      next.resolve()
    }
  }

  private static releaseSlot(filesDir: string): void {
    const slots = OfflineDownloadRuntime.slots.get(filesDir)
    if (slots === undefined) return
    slots.active -= 1
    OfflineDownloadRuntime.admitWaiting(filesDir)
    if (slots.active === 0 && slots.waiting.length === 0) OfflineDownloadRuntime.slots.delete(filesDir)
  }

  static requestPause(filesDir: string): void {
    OfflineDownloadRuntime.executions.forEach((execution: OfflineDownloadExecution) => {
      if (execution.filesDir === filesDir) {
        execution.pauseRequested = true
      }
    })
  }

  static requestChapterPause(filesDir: string, comicId: string, chapterId: string): void {
    const execution = OfflineDownloadRuntime.executions.get(OfflineDownloadRuntime.key(filesDir, comicId, chapterId))
    if (execution !== undefined) execution.pauseRequested = true
  }

  static requestChapterCancel(filesDir: string, comicId: string, chapterId: string): void {
    const execution = OfflineDownloadRuntime.executions.get(OfflineDownloadRuntime.key(filesDir, comicId, chapterId))
    if (execution === undefined) return
    // Pausing keeps completed pages for resume. Cancel additionally interrupts
    // read work, then removal still waits for all started writes to drain.
    execution.pauseRequested = true
    execution.cancellation.cancel()
  }

  static isPauseRequested(key: string): boolean {
    return OfflineDownloadRuntime.executions.get(key)?.pauseRequested ?? false
  }

  static async waitForPausedExecutions(filesDir: string): Promise<void> {
    const pending: Promise<OfflineChapterDownloadManifest>[] = []
    OfflineDownloadRuntime.executions.forEach((execution: OfflineDownloadExecution) => {
      if (execution.filesDir === filesDir && execution.pauseRequested) {
        pending.push(execution.promise)
      }
    })
    await Promise.allSettled(pending)
  }

  static subscribe(filesDir: string, listener: OfflineDownloadListener): () => void {
    let listeners = OfflineDownloadRuntime.listeners.get(filesDir)
    if (listeners === undefined) {
      listeners = new Set<OfflineDownloadListener>()
      OfflineDownloadRuntime.listeners.set(filesDir, listeners)
    }
    listeners.add(listener)
    return () => {
      OfflineDownloadRuntime.listeners.get(filesDir)?.delete(listener)
    }
  }

  static publish(filesDir: string, comicId?: string, chapterId?: string): void {
    OfflineDownloadRuntime.listeners.get(filesDir)?.forEach(
      (listener: OfflineDownloadListener) => listener('change', undefined, comicId, chapterId))
  }

  static pageProgress(filesDir: string, comicId: string, chapterId: string): number | undefined {
    return OfflineDownloadRuntime.executions.get(OfflineDownloadRuntime.key(filesDir, comicId, chapterId))
      ?.downloadedPageCount
  }

  /** Page progress never admits new work or wakes structural queue owners. */
  static publishProgress(filesDir: string, executionKey: string, progress: OfflineDownloadPageProgress): void {
    const execution = OfflineDownloadRuntime.executions.get(executionKey)
    if (execution === undefined) return
    execution.downloadedPageCount = progress.downloadedPageCount
    OfflineDownloadRuntime.listeners.get(filesDir)?.forEach(
      (listener: OfflineDownloadListener) => listener('progress', progress))
  }
}
