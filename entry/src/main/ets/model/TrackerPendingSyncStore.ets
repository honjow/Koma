import { TRACKER_REMOTE_PROVIDER_IDS } from './TrackerModels'
import { common } from '@kit.AbilityKit'
import { BackupRestoreActivity } from './BackupRestoreActivity'
import { ChapterId, ComicId, ReadingProgress } from './ComicModels'
import { TrackerProviderId, TrackerUpdateStrategy } from './TrackerModels'
import { MigratedPreferenceRecords, orderedPreferenceRecords } from './MigratedPreferenceRecords'

export const TRACKER_PENDING_SYNC_STORE_NAME: string = 'koma_tracker_pending_sync_v1'
export const TRACKER_PENDING_PROGRESS_QUEUE_KEY: string = 'tracker.pendingProgressQueue'
interface OrderedTrackerPendingRecord {
  order?: number
  value?: TrackerPendingProgressSyncEntry
}

const pendingRecords = new MigratedPreferenceRecords(TRACKER_PENDING_SYNC_STORE_NAME, TRACKER_PENDING_PROGRESS_QUEUE_KEY,
  [], orderedPreferenceRecords(['providerId', 'comicId', 'chapterId']))

export type TrackerPendingProgressReason =
  'account_missing' |
  'credential_missing' |
  'client_unavailable' |
  'provider_failed'

export interface TrackerPendingProgressSyncEntry {
  providerId: TrackerProviderId
  comicId: ComicId
  chapterId: ChapterId
  chapterIds: string[]
  trigger?: TrackerUpdateStrategy
  pageIndex: number
  totalPages: number
  progressRatio: number
  completed: boolean
  providerProgress: number
  attempts: number
  firstQueuedAt: number
  updatedAt: number
  lastReason: TrackerPendingProgressReason
}

interface TrackerPendingBatch {
  // Current rows carry an explicit provider count. Chapter lists stay in the
  // database for these retries and are never replaced with an empty list.
  storedChapters?: boolean
  scannedCount: number
  entries: TrackerPendingProgressSyncEntry[]
}

export interface TrackerPendingProgressSummary {
  totalCount: number
  anilistCount: number
  myAnimeListCount: number
  completedCount: number
  failedAttemptCount: number
}

function normalizeFiniteNumber(value: number, fallback: number = 0): number {
  if (!Number.isFinite(value) || value !== value) {
    return fallback
  }
  return value
}

function normalizeCount(value: number): number {
  return Math.max(0, Math.floor(normalizeFiniteNumber(value)))
}

function normalizeRatio(value: number): number {
  return Math.max(0, Math.min(1, normalizeFiniteNumber(value)))
}

function normalizeProviderProgress(value: number): number {
  return Math.max(0, Math.floor(normalizeFiniteNumber(value)))
}

function normalizeTextId(value: string | undefined): string {
  // These are opaque local/source identities, not display text.
  return typeof value === 'string' && value.trim().length > 0 ? value : ''
}

function normalizeChapterIds(chapterIds: string[] | undefined): string[] {
  const seen = new Set<string>()
  const result: string[] = []
  const source = Array.isArray(chapterIds) ? chapterIds : []
  source.forEach((chapterId: string) => {
    const normalized = normalizeTextId(chapterId)
    if (normalized.length > 0 && !seen.has(normalized)) {
      seen.add(normalized)
      result.push(normalized)
    }
  })
  return result
}

function normalizeReason(reason: TrackerPendingProgressReason): TrackerPendingProgressReason {
  if (reason === 'account_missing' ||
    reason === 'credential_missing' ||
    reason === 'client_unavailable' ||
    reason === 'provider_failed') {
    return reason
  }
  return 'provider_failed'
}

function normalizeEntry(entry: TrackerPendingProgressSyncEntry): TrackerPendingProgressSyncEntry | undefined {
  const comicId = normalizeTextId(entry.comicId)
  const chapterId = normalizeTextId(entry.chapterId)
  if (!TRACKER_REMOTE_PROVIDER_IDS.includes(entry.providerId) || comicId.length === 0 || chapterId.length === 0) {
    return undefined
  }
  const totalPages = normalizeCount(entry.totalPages)
  const pageIndex = Math.min(normalizeCount(entry.pageIndex), Math.max(0, totalPages - 1))
  const chapterIds = normalizeChapterIds(entry.chapterIds)
  const firstQueuedAt = normalizeFiniteNumber(entry.firstQueuedAt, Date.now())
  const updatedAt = normalizeFiniteNumber(entry.updatedAt, firstQueuedAt)
  return {
    providerId: entry.providerId,
    comicId,
    chapterId,
    chapterIds,
    pageIndex,
    totalPages,
    progressRatio: normalizeRatio(entry.progressRatio),
    completed: entry.completed === true,
    providerProgress: normalizeProviderProgress(entry.providerProgress),
    attempts: Math.max(1, normalizeCount(entry.attempts)),
    firstQueuedAt,
    updatedAt,
    lastReason: normalizeReason(entry.lastReason),
    trigger: entry.trigger === 'on_chapter_complete' || entry.trigger === 'on_reader_close' ||
      entry.trigger === 'manual' ? entry.trigger : undefined,
  }
}

function normalizeEntries(entries: TrackerPendingProgressSyncEntry[]): TrackerPendingProgressSyncEntry[] {
  // Keep the first position when replacing a duplicate. For equal timestamps
  // the last value wins, and the stable time sort keeps first-seen key order.
  const positions = new Map<string, number>()
  const normalizedEntries: TrackerPendingProgressSyncEntry[] = []
  entries.forEach((entry: TrackerPendingProgressSyncEntry) => {
    const normalized = normalizeEntry(entry)
    if (normalized === undefined) {
      throw new Error('tracker_pending_invalid_entry')
    }
    const key = JSON.stringify([normalized.providerId, normalized.comicId, normalized.chapterId])
    const existingIndex = positions.get(key)
    if (existingIndex === undefined) {
      positions.set(key, normalizedEntries.length)
      normalizedEntries.push(normalized)
    } else if (normalized.updatedAt >= normalizedEntries[existingIndex].updatedAt) {
      normalizedEntries[existingIndex] = normalized
    }
  })
  return normalizedEntries
    .sort((left: TrackerPendingProgressSyncEntry, right: TrackerPendingProgressSyncEntry): number => {
      return right.updatedAt - left.updatedAt
    })
}

export function summarizeTrackerPendingProgress(entries: TrackerPendingProgressSyncEntry[]): TrackerPendingProgressSummary {
  const summary: TrackerPendingProgressSummary = {
    totalCount: 0,
    anilistCount: 0,
    myAnimeListCount: 0,
    completedCount: 0,
    failedAttemptCount: 0,
  }
  normalizeEntries(entries).forEach((entry: TrackerPendingProgressSyncEntry) => {
    summary.totalCount += 1
    if (entry.providerId === 'anilist') {
      summary.anilistCount += 1
    } else if (entry.providerId === 'myanimelist') {
      summary.myAnimeListCount += 1
    }
    if (entry.completed) {
      summary.completedCount += 1
    }
    summary.failedAttemptCount += entry.attempts
  })
  return summary
}

export function readingProgressFromPendingEntry(entry: TrackerPendingProgressSyncEntry, now: number = Date.now()): ReadingProgress {
  const normalized = normalizeEntry(entry)
  if (normalized === undefined) {
    return {
      comicId: '',
      chapterId: '',
      pageIndex: 0,
      totalPages: 0,
      progressRatio: 0,
      completed: false,
      updatedAt: now,
    }
  }
  return {
    comicId: normalized.comicId,
    chapterId: normalized.chapterId,
    pageIndex: normalized.pageIndex,
    totalPages: normalized.totalPages,
    progressRatio: normalized.progressRatio,
    completed: normalized.completed,
    updatedAt: now,
  }
}

// Every Store instance writing this app resource shares one read-modify-flush owner.
const pendingProgressOperations: Map<string, Promise<void>> = new Map()

export class TrackerPendingSyncStore {
  private context: common.UIAbilityContext

  constructor(context: common.UIAbilityContext) {
    this.context = context
  }

  private ordered<T>(operation: () => Promise<T>): Promise<T> {
    const key = this.context.filesDir
    const previous = pendingProgressOperations.get(key) ?? Promise.resolve()
    const result = previous.then(operation)
    const settled = result.then((): void => {}, (): void => {})
    pendingProgressOperations.set(key, settled)
    void settled.then((): void => {
      if (pendingProgressOperations.get(key) === settled) pendingProgressOperations.delete(key)
    })
    return result
  }

  private mutate<T>(operation: () => Promise<T>): Promise<T> {
    return BackupRestoreActivity.runWrite(() => this.ordered(operation))
  }

  loadPendingProgress(): Promise<TrackerPendingProgressSyncEntry[]> {
    return this.ordered(() => this.readPendingProgress())
  }

  loadPendingSummary(): Promise<TrackerPendingProgressSummary> {
    return this.ordered(async (): Promise<TrackerPendingProgressSummary> => {
      const records = await pendingRecords.prepare(this.context)
      return await records.trackerPendingSummary(TRACKER_REMOTE_PROVIDER_IDS) ??
        summarizeTrackerPendingProgress(await this.readPendingProgress())
    })
  }

  // Keep policy lookup in this queue's ordered read. An empty queue must not
  // open accounts, and a disabled retry must not materialize chapter catalogs.
  loadPendingBatch(limit: number, shouldSend: () => Promise<boolean>): Promise<TrackerPendingBatch> {
    return this.ordered(async (): Promise<TrackerPendingBatch> => {
      const records = await pendingRecords.prepare(this.context)
      const summary = await records.trackerPendingSummary(TRACKER_REMOTE_PROVIDER_IDS)
      const legacy = summary === undefined ? await this.readPendingProgress() : undefined
      const scannedCount = Math.min(limit, summary?.totalCount ?? legacy?.length ?? 0)
      if (scannedCount === 0 || !await shouldSend()) return { scannedCount, entries: [] }
      if (legacy !== undefined) return { scannedCount, entries: legacy.slice(0, scannedCount) }
      const entries: TrackerPendingProgressSyncEntry[] = []
      const headers = records.trackerRetryHeaders(scannedCount)
      if (headers.length !== scannedCount) throw new Error('tracker_pending_batch_changed')
      for (const header of headers) {
        const record = JSON.parse(header.value) as OrderedTrackerPendingRecord
        const row = record.value
        if (row === undefined) throw new Error('tracker_pending_invalid_entry')
        const entry = normalizeEntry(row)
        if (entry === undefined) throw new Error('tracker_pending_invalid_entry')
        if (header.key !== JSON.stringify([entry.providerId, entry.comicId, entry.chapterId]) ||
          row.chapterIds === undefined || entry.firstQueuedAt !== row.firstQueuedAt ||
          entry.providerProgress !== row.providerProgress || entry.trigger !== row.trigger ||
          entry.pageIndex !== row.pageIndex || entry.totalPages !== row.totalPages ||
          entry.progressRatio !== row.progressRatio) {
          // A legacy row may need to be re-keyed or repaired on its next failure.
          return { scannedCount, entries: (await this.readPendingProgress()).slice(0, scannedCount) }
        }
        entries.push(entry)
      }
      return { scannedCount, entries, storedChapters: true }
    })
  }

  /** @throws 更新失败时保留旧记录，向同步流程传播。 */
  recordRetryFailure(entry: TrackerPendingProgressSyncEntry, reason: TrackerPendingProgressReason,
    now: number): Promise<boolean> {
    const key = JSON.stringify([entry.providerId, entry.comicId, entry.chapterId])
    return this.mutate(async (): Promise<boolean> => {
      const records = await pendingRecords.prepare(this.context)
      return records.recordTrackerRetryFailure(key, entry, reason, now)
    })
  }

  async prepareStorage(): Promise<void> {
    await this.ordered(() => pendingRecords.prepare(this.context))
  }

  private async readPendingProgress(): Promise<TrackerPendingProgressSyncEntry[]> {
    const payload = await pendingRecords.readBackupValue(this.context) ?? '[]'
    // A corrupt queue is a load failure, never an empty queue that a later write replaces.
    const parsed = JSON.parse(payload) as TrackerPendingProgressSyncEntry[]
    if (!Array.isArray(parsed)) throw new Error('tracker_pending_invalid_payload')
    return normalizeEntries(parsed)
  }

  /** @throws 队列保存失败时向调用方传播。 */
  savePendingProgress(entries: TrackerPendingProgressSyncEntry[]): Promise<TrackerPendingProgressSyncEntry[]> {
    const requested = normalizeEntries(entries)
    return this.mutate(() => this.persistPendingProgress(requested))
  }

  /** @throws 队列持久化失败时向同步流程传播。 */
  private async persistPendingProgress(entries: TrackerPendingProgressSyncEntry[]): Promise<TrackerPendingProgressSyncEntry[]> {
    const normalized = normalizeEntries(entries)
    await pendingRecords.restoreBackupValue(this.context, JSON.stringify(normalized))
    return normalized
  }

  /** @throws 待重试进度保存失败时向同步流程传播。 */
  enqueueFailedProgress(
    providerId: TrackerProviderId,
    progress: ReadingProgress,
    chapterIds: string[],
    providerProgress: number,
    reason: TrackerPendingProgressReason,
    now: number = Date.now(),
    trigger?: TrackerUpdateStrategy,
  ): Promise<TrackerPendingProgressSyncEntry> {
    // Capture the reading fact before waiting behind another writer.
    const requested = normalizeEntry({
      providerId, comicId: progress.comicId, chapterId: progress.chapterId, chapterIds,
      pageIndex: progress.pageIndex, totalPages: progress.totalPages,
      progressRatio: progress.progressRatio, completed: progress.completed,
      providerProgress, attempts: 1, firstQueuedAt: now, updatedAt: now, lastReason: reason, trigger,
    })
    if (requested === undefined) return Promise.reject(new Error('tracker_pending_invalid_entry'))
    return this.mutate(async (): Promise<TrackerPendingProgressSyncEntry> => {
      const records = await pendingRecords.prepare(this.context)
      if (typeof records?.get === 'function' && typeof records?.put === 'function' &&
        typeof records?.minOrderedRank === 'function') {
        const key = JSON.stringify([requested.providerId, requested.comicId, requested.chapterId])
        const existingRaw = records.get(key)
        if (existingRaw !== undefined) {
          const existing = JSON.parse(existingRaw) as OrderedTrackerPendingRecord
          if (existing?.value !== undefined) {
            requested.attempts = (existing.value.attempts ?? 0) + 1
            requested.firstQueuedAt = existing.value.firstQueuedAt ?? now
          }
        }
        const rank = records.minOrderedRank(0) - 1
        const nextRow: OrderedTrackerPendingRecord = { order: rank, value: requested }
        records.put(key, JSON.stringify(nextRow))
        return requested
      }
      const current = await this.readPendingProgress()
      const existing = current.find((entry: TrackerPendingProgressSyncEntry): boolean =>
        entry.providerId === requested.providerId && entry.comicId === requested.comicId &&
          entry.chapterId === requested.chapterId)
      requested.attempts = existing === undefined ? 1 : existing.attempts + 1
      requested.firstQueuedAt = existing === undefined ? now : existing.firstQueuedAt
      const next = current.filter((entry: TrackerPendingProgressSyncEntry): boolean =>
        entry.providerId !== requested.providerId || entry.comicId !== requested.comicId ||
          entry.chapterId !== requested.chapterId)
      next.unshift(requested)
      await this.persistPendingProgress(next)
      return requested
    })
  }

  /** @throws 队列删除或保存失败时向调用方传播。 */
  private removeMatching(matches: (entry: TrackerPendingProgressSyncEntry) => boolean): Promise<number> {
    return this.mutate(async (): Promise<number> => {
      const current = await this.readPendingProgress()
      const next = current.filter((entry: TrackerPendingProgressSyncEntry): boolean => !matches(entry))
      if (next.length !== current.length) await this.persistPendingProgress(next)
      return current.length - next.length
    })
  }

  /** @throws 队列查询或删除失败时向同步流程传播。 */
  private removeOrderedSql(predicate: string, args: Array<string | number | null>,
    fallbackMatch: (entry: TrackerPendingProgressSyncEntry) => boolean): Promise<number> {
    return this.mutate(async (): Promise<number> => {
      const records = await pendingRecords.prepare(this.context)
      if (typeof records?.removeOrderedWhere === 'function') {
        return records.removeOrderedWhere(predicate, args)
      }
      const current = await this.readPendingProgress()
      const next = current.filter((entry: TrackerPendingProgressSyncEntry): boolean => !fallbackMatch(entry))
      if (next.length !== current.length) await this.persistPendingProgress(next)
      return current.length - next.length
    })
  }

  /** @throws 队列删除失败时向同步流程传播。 */
  removeProgress(providerId: TrackerProviderId, comicId: ComicId, chapterId: ChapterId): Promise<number> {
    return this.removeOrderedSql('provider_id = ? AND comic_id = ? AND chapter_id = ?',
      [providerId, comicId, chapterId],
      (entry: TrackerPendingProgressSyncEntry): boolean =>
        entry.providerId === providerId && entry.comicId === comicId && entry.chapterId === chapterId)
  }

  /** @throws 队列删除失败时向同步流程传播。 */
  removeProgressThrough(providerId: TrackerProviderId, comicId: ComicId, count: number): Promise<number> {
    return this.removeOrderedSql('provider_id = ? AND comic_id = ? AND provider_progress <= ?',
      [providerId, comicId, count],
      (entry: TrackerPendingProgressSyncEntry): boolean =>
        entry.providerId === providerId && entry.comicId === comicId && entry.providerProgress <= count)
  }

  /** @throws 队列删除失败时向解绑或同步流程传播。 */
  removeProgressForComic(providerId: TrackerProviderId, comicId: ComicId): Promise<number> {
    return this.removeOrderedSql('provider_id = ? AND comic_id = ?',
      [providerId, comicId],
      (entry: TrackerPendingProgressSyncEntry): boolean =>
        entry.providerId === providerId && entry.comicId === comicId)
  }

  /** @throws 队列删除失败时向账户操作传播。 */
  removeProgressForProvider(providerId: TrackerProviderId): Promise<number> {
    return this.removeOrderedSql('provider_id = ?', [providerId],
      (entry: TrackerPendingProgressSyncEntry): boolean => entry.providerId === providerId)
  }

  /** @throws 队列清空失败时向设置入口传播。 */
  clear(): Promise<void> {
    return this.mutate(async (): Promise<void> => {
      const records = await pendingRecords.prepare(this.context)
      if (typeof records?.removeOrderedWhere === 'function') {
        records.removeOrderedWhere('1 = 1', [])
        return
      }
      await this.persistPendingProgress([])
    })
  }

}
