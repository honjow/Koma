import { OfflineDownloadQueueEntry, OfflineDownloadQueueStore, offlineDownloadTaskKey } from './OfflineDownloadQueueStore'

interface OfflineDownloadQueueRunOptions {
  canRun: () => boolean
  canSelect: (entry: OfflineDownloadQueueEntry) => boolean
  sourceKey: (entry: OfflineDownloadQueueEntry) => string
  subscribe?: (wake: () => void) => () => void
}

interface OfflineDownloadSourceWork {
  activeChapters: number
  readyForNextChapter: boolean
}

/** Admit distinct sources in queue order. Each source takes its earliest eligible chapter.
 * @throws 队列读取或章节执行失败时向调用者传播；清理流程等待活动任务。 */
export async function runOrderedDownloadQueueBatch(queue: OfflineDownloadQueueStore,
  execute: (entry: OfflineDownloadQueueEntry, pagesStarted: () => void) => Promise<void>,
  options: OfflineDownloadQueueRunOptions): Promise<void> {
  const claimed = new Map<string, string | undefined>()
  const sources = new Map<string, OfflineDownloadSourceWork>()
  const active = new Map<string, Promise<void>>()
  let firstError: Error | undefined
  let wake: (() => void) | undefined
  const unsubscribe = options.subscribe?.(() => { wake?.() })
  try {
    while (true) {
      if (options.canRun()) {
        const limit = queue.loadPreferences().foregroundConcurrencyLimit
        while (sources.size <= limit) {
          let source = ''
          const entry = queue.findRunnableEntry((item: OfflineDownloadQueueEntry): boolean => {
            const key = offlineDownloadTaskKey(item)
            if (active.has(key) || (claimed.has(key) && claimed.get(key) === item.requestId) || !options.canSelect(item)) {
              return false
            }
            source = options.sourceKey(item)
            return sources.get(source)?.readyForNextChapter ?? (sources.size < limit)
          })
          if (entry === undefined) break
          const key = offlineDownloadTaskKey(entry)
          claimed.set(key, entry.requestId)
          const admittedSource = source
          const work: OfflineDownloadSourceWork = sources.get(admittedSource) ?? {
            activeChapters: 0, readyForNextChapter: true,
          }
          sources.set(admittedSource, work)
          work.activeChapters += 1
          work.readyForNextChapter = false
          let pagesStarted = false
          const allowNextChapter = (): void => {
            if (pagesStarted) return
            pagesStarted = true
            work.readyForNextChapter = true
            wake?.()
          }
          const pending = execute(entry, allowNextChapter).catch((error: Error): void => {
            firstError = firstError ?? error
          }).finally(() => {
            active.delete(key)
            work.activeChapters -= 1
            if (work.activeChapters === 0) sources.delete(admittedSource)
            // A chapter that fails before starting its pages must also unblock the source.
            allowNextChapter()
            wake?.()
          })
          active.set(key, pending)
        }
      }
      if (active.size === 0) break
      await new Promise<void>((resolve: () => void) => { wake = resolve })
      wake = undefined
    }
  } finally {
    unsubscribe?.()
    await Promise.allSettled(Array.from(active.values()))
  }
  if (firstError !== undefined) throw firstError
}
