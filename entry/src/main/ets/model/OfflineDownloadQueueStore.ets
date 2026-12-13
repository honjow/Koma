import { BackupRestoreActivity } from './BackupRestoreActivity'
import { writeAppTextFile } from './AppFileTextPersistence'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { fileIo as fs } from '@kit.CoreFileKit'
import { common } from '@kit.AbilityKit'
import { OfflineDownloadRuntime } from './OfflineDownloadRuntime'
import { Chapter, Comic, ComicId } from './ComicModels'
import { selectedChapterIdsInReadingOrder } from './ReaderChapterSequence'
import { sourceLibraryComicId } from './SourceLibraryComic'
import { hasUserDataMigration, markUserDataMigration, openUserDataDatabase } from './UserDataDatabase'
import { UserKeyedRecords, writeUserRecords } from './UserKeyedRecords'
import { booleanColumn, booleanValue, LocalColumnValue, LocalDataReader, LocalDataRows, textColumn } from './LocalDataRows'
import type { relationalStore } from '@kit.ArkData'
import { rememberScannedDownloadDirectories } from './DownloadDirectoryIndex'
import { scanDownloadManifestsAsync } from './OfflineDownloadManifestWorker'
import {
  OFFLINE_DOWNLOAD_ROOT_DIR_NAME,
  OfflineChapterDownloadManifest,
  OfflineDownloadedChapterStatus,
  OfflineDownloadManifestObservation,
  OfflineDownloadManifestValidation,
  OfflineDownloadStatus,
  OfflineDownloadStore,
  OfflineDownloadValidationOptions,
  assertSafeOfflineDownloadRoot,
  offlineDownloadIndexDirectory,
} from './OfflineDownloadStore'

export const OFFLINE_DOWNLOAD_QUEUE_SCHEMA_VERSION: number = 1
const OFFLINE_DOWNLOAD_QUEUE_FILE_NAME: string = 'queue.v1.json'
export const PUBLIC_CONTENT_QUEUE_PRIVATE_PATH: string = 'download-queue/queue.v1.json'
export const SANDBOX_CONTENT_QUEUE_PATH: string = 'downloads/queue.v1.json'
export const OFFLINE_DOWNLOAD_SOURCE_CONCURRENCY_MIN: number = 1
export const OFFLINE_DOWNLOAD_SOURCE_CONCURRENCY_MAX: number = 10
export const DEFAULT_OFFLINE_DOWNLOAD_QUEUE_PREFERENCES: OfflineDownloadQueuePreferences = {
  foregroundConcurrencyLimit: OFFLINE_DOWNLOAD_SOURCE_CONCURRENCY_MIN,
  isPaused: false,
  wifiOnly: false,
}
export const OFFLINE_DOWNLOAD_FAILURE_REASON_CODES: string[] = [
  'paused',
  'wifi_only',
  'offline',
  'download_interrupted',
  'manifest_missing',
  'manifest_malformed',
  'manifest_unavailable',
  'manifest_validation_failed',
  'identity_mismatch',
  'status_invalid',
  'status_not_reader_ready',
  'integrity_missing',
  'integrity_mismatch',
  'downloaded_count_mismatch',
  'page_count_empty',
  'pages_missing',
  'source_not_installed',
  'source_lookup_failed',
  'source_disabled',
  'source_login_required',
  'source_pages_failed',
  'unsafe_page_path',
  'outside_chapter_dir',
  'page_index_invalid',
  'page_size_mismatch',
  'page_hash_mismatch',
  'page_file_missing',
  'comic_missing',
  'chapter_missing',
  'page_fetch_failed',
  'archive_unreadable',
  'download_pending_publish',
  'download_publish_failed',
  'download_directory_denied',
  'download_directory_unavailable',
  'download_cbz_insufficient_space',
  'cancel_cleanup_failed',
]

export interface OfflineDownloadTaskId {
  comicId: ComicId
  chapterId: string
}

export interface OfflineDownloadQueueEntry extends OfflineDownloadTaskId {
  /** Resume on an eligible network. Older manually staged entries lack this flag. */
  automatic?: boolean
  pausedByUser?: boolean
  canceling?: boolean
  requestId?: string
  sourceName?: string
  sourceId?: string
  sourceMangaId?: string
  sourceMangaUrl?: string
  comicTitle?: string
  chapterTitle?: string
  status: OfflineDownloadStatus
  pageCount: number
  downloadedPageCount: number
  updatedAt: number
  failureReasonCode?: string
}

export interface OfflineDownloadChapterBatch {
  comic: Comic
  chapterIds: string[]
  standalone?: boolean
  sourceMangaUrl?: string
}

export function hasOfflineDownloadSourceIdentity(entry: OfflineDownloadQueueEntry): boolean {
  return typeof entry.sourceId === 'string' && entry.sourceId.length > 0 &&
    typeof entry.sourceMangaId === 'string' && entry.sourceMangaId.length > 0 &&
    sourceLibraryComicId(entry.sourceId, entry.sourceMangaId) === entry.comicId
}

export function offlineDownloadTaskKey(task: OfflineDownloadTaskId): string {
  return JSON.stringify([task.comicId, task.chapterId])
}

export function isOfflineDownloadDeferred(reason?: string): boolean {
  return reason === 'paused' || reason === 'wifi_only' || reason === 'offline' || reason === 'download_interrupted'
}

export function isOfflineDownloadTaskPending(entry: OfflineDownloadQueueEntry): boolean {
  return !entry.canceling && entry.status !== OfflineDownloadStatus.DOWNLOADED &&
    (entry.status === OfflineDownloadStatus.QUEUED || entry.status === OfflineDownloadStatus.DOWNLOADING ||
      isOfflineDownloadDeferred(entry.failureReasonCode))
}

export function isOfflineDownloadTaskRetryable(entry: OfflineDownloadQueueEntry): boolean {
  // Book and chapter availability is checked against the current library by
  // the caller; old missing-record errors can outlive the repair.
  return !entry.canceling && !entry.pausedByUser && entry.status !== OfflineDownloadStatus.DOWNLOADED &&
    !isOfflineDownloadTaskPending(entry) && entry.failureReasonCode !== 'cancel_cleanup_failed'
}

let requestSerial: number = 0

function newOfflineDownloadRequestId(): string {
  requestSerial += 1
  return `${Date.now()}:${requestSerial}`
}

export interface OfflineDownloadQueuePreferences {
  /** Maximum active sources. The original field name is retained for queues and backups. */
  foregroundConcurrencyLimit: number
  isPaused: boolean
  wifiOnly: boolean
}

export interface OfflineDownloadQueueSnapshot {
  entries: OfflineDownloadQueueEntry[]
  preferences: OfflineDownloadQueuePreferences
}

export interface OfflineDownloadQueueSummary {
  totalCount: number
  queuedCount: number
  downloadingCount: number
  downloadedCount: number
  partialCount: number
  failedCount: number
  blockedCount: number
  pageCount: number
  downloadedPageCount: number
}

export interface OfflineDownloadQueueRecoverySummary {
  scannedCount: number
  restoredCount: number
  updatedCount: number
  downloadedCount: number
  partialCount: number
  failedCount: number
  skippedCount: number
}

interface OfflineDownloadQueueDocument {
  schemaVersion: number
  preferences?: OfflineDownloadQueuePreferences
  entries: OfflineDownloadQueueEntry[]
}

interface OfflineQueueRow {
  order: number
  entry: OfflineDownloadQueueEntry
}

const QUEUE_PREFERENCES_ROW = 'settings'
const QUEUE_NEXT_ORDER = 'next-order'
const QUEUE_TASK_PREFIX = 'chapter/'
const sqliteQueues = new Map<string, OfflineQueueRdbStorage>()

interface OfflineTaskRow {
  queueId: string
  occurrence: number
  order: number
  entry: OfflineDownloadQueueEntry
}

const INCOMPLETE_DOWNLOAD_SQL: string = 'queue_id = ? AND status <> ? AND (is_canceling IS NULL OR is_canceling = 0)'
const UNPAUSED_DOWNLOAD_SQL: string = ' AND (paused_by_user IS NULL OR paused_by_user = 0)'
const PENDING_DOWNLOAD_SQL: string = " AND (status IN ('queued','downloading') OR " +
  "failure_reason_code IN ('paused','wifi_only','offline','download_interrupted'))"

const offlineTasks = new LocalDataRows<OfflineTaskRow>('offline_download_tasks',
  ['queue_id', 'comic_id', 'chapter_id', 'task_occurrence'], [
    'list_order', 'is_automatic', 'paused_by_user', 'is_canceling', 'request_id', 'source_name', 'source_id',
    'source_manga_id', 'source_manga_url', 'comic_title', 'chapter_title', 'status', 'page_count', 'downloaded_page_count',
    'updated_at', 'failure_reason_code',
  ], 'list_order',
  (row: OfflineTaskRow): LocalColumnValue[] => {
    const entry = row.entry
    return [row.queueId, entry.comicId, entry.chapterId, row.occurrence, row.order, booleanValue(entry.automatic),
      booleanValue(entry.pausedByUser), booleanValue(entry.canceling), entry.requestId ?? null, entry.sourceName ?? null,
      entry.sourceId ?? null, entry.sourceMangaId ?? null, entry.sourceMangaUrl ?? null, entry.comicTitle ?? null,
      entry.chapterTitle ?? null, entry.status, entry.pageCount, entry.downloadedPageCount, entry.updatedAt,
      entry.failureReasonCode ?? null]
  },
  (row: relationalStore.ResultSet): OfflineTaskRow => ({
    queueId: row.getString(0), occurrence: row.getLong(3), order: row.getLong(4),
    entry: { comicId: row.getString(1), chapterId: row.getString(2), automatic: booleanColumn(row, 5),
      pausedByUser: booleanColumn(row, 6), canceling: booleanColumn(row, 7), requestId: textColumn(row, 8),
      sourceName: textColumn(row, 9), sourceId: textColumn(row, 10), sourceMangaId: textColumn(row, 11),
      sourceMangaUrl: textColumn(row, 12), comicTitle: textColumn(row, 13), chapterTitle: textColumn(row, 14),
      status: row.getString(15) as OfflineDownloadStatus, pageCount: row.getLong(16), downloadedPageCount: row.getLong(17),
      updatedAt: row.getLong(18), failureReasonCode: textColumn(row, 19) },
  }))

interface QueueStateRow {
  queueId: string
  nextOrder: number
  preferences: OfflineDownloadQueuePreferences
}

const offlineQueueState = new LocalDataRows<QueueStateRow>('offline_download_queues', ['queue_id'],
  ['next_order', 'concurrency_limit', 'is_paused', 'wifi_only'], 'queue_id',
  (row: QueueStateRow): LocalColumnValue[] => [row.queueId, row.nextOrder, row.preferences.foregroundConcurrencyLimit,
    booleanValue(row.preferences.isPaused), booleanValue(row.preferences.wifiOnly)],
  (row: relationalStore.ResultSet): QueueStateRow => ({
    queueId: row.getString(0), nextOrder: row.getLong(1),
    preferences: { foregroundConcurrencyLimit: row.getLong(2), isPaused: row.getLong(3) !== 0, wifiOnly: row.getLong(4) !== 0 },
  }))

class OfflineQueueRdbStorage {
  private readonly database: relationalStore.RdbStore
  private readonly queueId: string
  private readonly marker: string
  private readonly previous: UserKeyedRecords
  private migrated: boolean = false

  constructor(database: relationalStore.RdbStore, relativePath: string) {
    this.database = database
    this.queueId = relativePath
    this.marker = 'offline-download-relational/' + relativePath
    this.previous = new UserKeyedRecords(database, 'offline-queue/' + relativePath)
  }

  queueIdValue(): string {
    return this.queueId
  }

  /** @throws 迁移标记查询失败时向调用者传播。 */
  isMigrated(reader: LocalDataReader = this.database): boolean {
    if (!this.migrated) this.migrated = hasUserDataMigration(reader, this.marker)
    return this.migrated
  }

  /** @throws 旧队列迁移标记读取失败时传播，不能将其视为不存在。 */
  usesPreviousDatabase(): boolean {
    return this.previous.isMigrated()
  }

  /** @throws 旧队列读取或迁移事务失败时传播，不标记迁移完成。 */
  migrate(document: OfflineDownloadQueueDocument | undefined): void {
    writeUserRecords(this.database, (): void => {
      if (hasUserDataMigration(this.database, this.marker)) return
      if (this.previous.isMigrated()) {
        const values = this.previous.entries()
        if (values !== undefined) {
          const rows: OfflineQueueRow[] = []
          values.forEach((value: string, key: string): void => {
            if (key.startsWith(QUEUE_TASK_PREFIX)) rows.push(JSON.parse(value) as OfflineQueueRow)
          })
          rows.sort((left: OfflineQueueRow, right: OfflineQueueRow): number => left.order - right.order)
          const prefs = values.get(QUEUE_PREFERENCES_ROW)
          this.replaceRows(rows, normalizePreferences(prefs === undefined ? undefined :
            JSON.parse(prefs) as OfflineDownloadQueuePreferences), Number(values.get(QUEUE_NEXT_ORDER) ?? '0'))
        }
      } else {
        this.replaceDocument(document)
      }
      markUserDataMigration(this.database, this.marker)
    })
    this.migrated = true
  }

  /** @throws 队列状态查询失败时向调用者传播。 */
  private state(reader: LocalDataReader = this.database): QueueStateRow | undefined {
    return offlineQueueState.read(reader, 'queue_id = ?', [this.queueId])[0]
  }

  /** @throws 队列查询失败时向调用者传播，不把失败视为空队列。 */
  read(reader: LocalDataReader = this.database): OfflineDownloadQueueDocument | undefined {
    const state = this.state(reader)
    if (state === undefined) return undefined
    return { schemaVersion: OFFLINE_DOWNLOAD_QUEUE_SCHEMA_VERSION, preferences: state.preferences,
      entries: offlineTasks.read(reader, 'queue_id = ?', [this.queueId]).map((row: OfflineTaskRow) => row.entry) }
  }

  /** @throws 未完成任务查询失败时向调用者传播。 */
  incompleteEntries(automaticOnly: boolean, includePaused: boolean): OfflineDownloadQueueEntry[] {
    let filter = INCOMPLETE_DOWNLOAD_SQL
    if (automaticOnly) filter += ' AND is_automatic = 1' + PENDING_DOWNLOAD_SQL
    if (!includePaused) filter += UNPAUSED_DOWNLOAD_SQL
    return offlineTasks.read(this.database, filter, [this.queueId, OfflineDownloadStatus.DOWNLOADED])
      .map((row: OfflineTaskRow): OfflineDownloadQueueEntry => row.entry)
  }

  /** @throws 待执行任务查询失败时向调用者传播。 */
  findRunnableEntry(matches: (entry: OfflineDownloadQueueEntry) => boolean): OfflineDownloadQueueEntry | undefined {
    return offlineTasks.find(this.database, INCOMPLETE_DOWNLOAD_SQL + UNPAUSED_DOWNLOAD_SQL,
      [this.queueId, OfflineDownloadStatus.DOWNLOADED], (row: OfflineTaskRow): boolean => matches(row.entry))?.entry
  }

  /** @throws 下载任务查询失败时向调用者传播。 */
  private taskRow(task: OfflineDownloadTaskId): OfflineTaskRow | undefined {
    return offlineTasks.read(this.database, 'queue_id = ? AND comic_id = ? AND chapter_id = ? AND task_occurrence = 0',
      [this.queueId, task.comicId, task.chapterId])[0]
  }

  /** @throws 下载任务查询失败时向调用者传播。 */
  entry(task: OfflineDownloadTaskId): OfflineDownloadQueueEntry | undefined {
    return this.taskRow(task)?.entry
  }

  private taskRows(tasks: OfflineDownloadTaskId[]): OfflineTaskRow[] {
    const byComic = new Map<string, Set<string>>()
    tasks.forEach((task: OfflineDownloadTaskId): void => {
      const chapters = byComic.get(task.comicId) ?? new Set<string>()
      chapters.add(task.chapterId)
      byComic.set(task.comicId, chapters)
    })
    const rows: OfflineTaskRow[] = []
    byComic.forEach((chapters: Set<string>, comicId: string): void => {
      const ids = Array.from(chapters)
      for (let start = 0; start < ids.length; start += 200) {
        const batch = ids.slice(start, start + 200)
        const slots = batch.map((): string => '?').join(', ')
        rows.push(...offlineTasks.read(this.database,
          'queue_id = ? AND comic_id = ? AND task_occurrence = 0 AND chapter_id IN (' + slots + ')',
          [this.queueId, comicId, ...batch]))
      }
    })
    return rows
  }

  entriesForTasks(tasks: OfflineDownloadTaskId[]): OfflineDownloadQueueEntry[] {
    return this.taskRows(tasks).map((row: OfflineTaskRow): OfflineDownloadQueueEntry => row.entry)
  }

  /** @throws 已完成任务查询失败时向调用者传播。 */
  completedEntries(): OfflineDownloadQueueEntry[] {
    return offlineTasks.read(this.database, 'queue_id = ? AND task_occurrence = 0 AND status = ?',
      [this.queueId, OfflineDownloadStatus.DOWNLOADED]).map((row: OfflineTaskRow): OfflineDownloadQueueEntry => row.entry)
  }

  /** Interrupted writers after a cold start: the only status whose meaning
   * depends on the previous process having finished its own work.
   * @throws 中断任务查询失败时向调用者传播。 */
  interruptedEntries(): OfflineDownloadQueueEntry[] {
    return offlineTasks.read(this.database, INCOMPLETE_DOWNLOAD_SQL + ' AND status = ?',
      [this.queueId, OfflineDownloadStatus.DOWNLOADED, OfflineDownloadStatus.DOWNLOADING])
      .map((row: OfflineTaskRow): OfflineDownloadQueueEntry => row.entry)
      .filter((entry: OfflineDownloadQueueEntry): boolean => !entry.canceling)
  }

  /** @throws 作品下载任务查询失败时向调用者传播。 */
  entriesForComic(comicId: ComicId): OfflineDownloadQueueEntry[] {
    return offlineTasks.read(this.database, 'queue_id = ? AND comic_id = ?', [this.queueId, comicId])
      .map((row: OfflineTaskRow): OfflineDownloadQueueEntry => row.entry)
  }

  /** @throws 作品下载任务查询失败时向调用者传播。 */
  entriesForComics(comicIds: ComicId[]): OfflineDownloadQueueEntry[] {
    const entries: OfflineDownloadQueueEntry[] = []
    const ids = Array.from(new Set(comicIds))
    for (let start = 0; start < ids.length; start += 200) {
      const batch = ids.slice(start, start + 200)
      const slots = batch.map((): string => '?').join(', ')
      for (const row of offlineTasks.read(this.database, 'queue_id = ? AND comic_id IN (' + slots + ')',
        [this.queueId, ...batch])) entries.push(row.entry)
    }
    return entries
  }

  /** Staged rows keep the same eligibility as the document fallback.
   * @throws 暂存任务查询失败时向调用者传播。 */
  stagedEntries(): OfflineDownloadQueueEntry[] {
    return offlineTasks.read(this.database, INCOMPLETE_DOWNLOAD_SQL +
      UNPAUSED_DOWNLOAD_SQL + PENDING_DOWNLOAD_SQL + ' AND (is_automatic IS NULL OR is_automatic = 0) AND status <> ?',
      [this.queueId, OfflineDownloadStatus.DOWNLOADED, OfflineDownloadStatus.DOWNLOADING])
      .map((row: OfflineTaskRow): OfflineDownloadQueueEntry => row.entry)
  }

  /** @throws 取消中任务查询失败时向调用者传播。 */
  cancelingEntries(): OfflineDownloadQueueEntry[] {
    return offlineTasks.read(this.database, 'queue_id = ? AND is_canceling = 1', [this.queueId])
      .map((row: OfflineTaskRow): OfflineDownloadQueueEntry => row.entry)
  }

  /** @throws 队列偏好读取失败时向调用者传播。 */
  preferences(): OfflineDownloadQueuePreferences {
    return normalizePreferences(this.state()?.preferences)
  }

  /** @throws 队列偏好事务失败时向调用者传播。 */
  savePreferences(value: OfflineDownloadQueuePreferences): void {
    writeUserRecords(this.database, (): void => {
      offlineQueueState.put(this.database, { queueId: this.queueId, nextOrder: this.state()?.nextOrder ?? 0, preferences: value })
    })
  }

  /** @throws 下载任务写入事务失败时向调用者传播。 */
  saveEntry(entry: OfflineDownloadQueueEntry): void {
    writeUserRecords(this.database, (): void => {
      const previous = this.taskRow(entry)
      const state = this.state()
      const order = previous?.order ?? state?.nextOrder ?? 0
      if (previous === undefined) {
        offlineQueueState.put(this.database, { queueId: this.queueId, nextOrder: order + 1,
          preferences: normalizePreferences(state?.preferences) })
      }
      offlineTasks.put(this.database, { queueId: this.queueId, occurrence: 0, order, entry })
    })
  }

  /** Commit only the supplied rows. Structural queue edits must not rewrite every
   * historical chapter just to change one selection.
   * @throws 下载任务批量写入事务失败时向调用者传播。 */
  saveEntries(entries: OfflineDownloadQueueEntry[], prependNew: boolean = false): void {
    if (entries.length === 0) return
    writeUserRecords(this.database, (): void => {
      const state = this.state()
      const ranks = new Map<string, number>()
      for (const row of this.taskRows(entries)) ranks.set(offlineDownloadTaskKey(row.entry), row.order)
      const rows: OfflineTaskRow[] = []
      let order = prependNew ? this.firstOrder() - (entries.length - ranks.size) : state?.nextOrder ?? 0
      entries.forEach((entry: OfflineDownloadQueueEntry): void => {
        const key = offlineDownloadTaskKey(entry)
        const previousOrder = ranks.get(key)
        rows.push({ queueId: this.queueId, occurrence: 0, order: previousOrder ?? order, entry: normalizeEntry(entry) })
        if (previousOrder === undefined) ranks.set(key, order++)
      })
      if (state === undefined || (!prependNew && order !== state.nextOrder)) {
        offlineQueueState.put(this.database, { queueId: this.queueId, nextOrder: prependNew ? 0 : order,
          preferences: normalizePreferences(state?.preferences) })
      }
      offlineTasks.putMany(this.database, rows)
    })
  }

  /** @throws 排序查询或关闭游标失败时向调用者传播。 */
  private firstOrder(): number {
    const rows = this.database.querySqlSync('SELECT list_order FROM offline_download_tasks ' +
      'WHERE queue_id = ? ORDER BY list_order LIMIT 1', [this.queueId])
    try { return rows.goToNextRow() ? rows.getLong(0) : 0 } finally { rows.close() }
  }

  /** @throws 下载任务批量删除事务失败时向调用者传播。 */
  removeEntries(entries: OfflineDownloadTaskId[]): void {
    if (entries.length === 0) return
    writeUserRecords(this.database, (): void => {
      entries.forEach((entry: OfflineDownloadTaskId): void => {
        this.removeEntryRow(entry)
      })
    })
  }

  /** @throws 删除下载任务失败时向调用者传播。 */
  removeEntryRow(entry: OfflineDownloadTaskId): void {
    offlineTasks.remove(this.database, [this.queueId, entry.comicId, entry.chapterId, 0])
  }

  /** @throws 查询或删除作品任务失败时向调用者传播。 */
  removeComicEntries(comicId: ComicId): number {
    const previous = offlineTasks.read(this.database, 'queue_id = ? AND comic_id = ?', [this.queueId, comicId])
    if (previous.length === 0) return 0
    writeUserRecords(this.database, (): void => {
      offlineTasks.removeByColumn(this.database, 'queue_id', this.queueId, 'comic_id = ?', [comicId])
    })
    return previous.length
  }

  /** Move the selected rows outside the existing rank range, keeping every other rank.
   * @throws 队列排序事务失败时向调用者传播。 */
  moveEntries(entries: OfflineDownloadQueueEntry[], toTop: boolean): void {
    writeUserRecords(this.database, (): void => {
      const current = this.state()
      if (current === undefined) return
      let first = toTop ? this.firstOrder() - entries.length : current.nextOrder
      for (const entry of entries) {
        this.database.executeSync('UPDATE offline_download_tasks SET list_order = ? ' +
          'WHERE queue_id = ? AND comic_id = ? AND chapter_id = ? AND task_occurrence = 0',
          [first++, this.queueId, entry.comicId, entry.chapterId])
      }
      if (!toTop) offlineQueueState.put(this.database, { queueId: this.queueId, nextOrder: first,
        preferences: current.preferences })
    })
  }

  /** @throws 队列快照替换事务失败时向调用者传播。 */
  save(document: OfflineDownloadQueueDocument | undefined): void {
    writeUserRecords(this.database, (): void => this.replaceDocument(document))
  }

  /** @throws 替换队列失败时向调用方事务传播。 */
  private replaceDocument(document: OfflineDownloadQueueDocument | undefined): void {
    if (document === undefined) {
      offlineTasks.replace(this.database, [], 'queue_id', this.queueId)
      offlineQueueState.replace(this.database, [], 'queue_id', this.queueId)
      return
    }
    const rows = document.entries.map((entry: OfflineDownloadQueueEntry, order: number): OfflineQueueRow =>
      ({ order, entry: normalizeEntry(entry) }))
    this.replaceRows(rows, normalizePreferences(document.preferences), rows.length)
  }

  /** @throws 队列状态或任务写入失败时向调用方事务传播。 */
  private replaceRows(rows: OfflineQueueRow[], preferences: OfflineDownloadQueuePreferences, nextOrder: number): void {
    offlineQueueState.put(this.database, { queueId: this.queueId, nextOrder, preferences })
    const occurrences = new Map<string, number>()
    const tasks = rows.map((row: OfflineQueueRow): OfflineTaskRow => {
      const key = offlineDownloadTaskKey(row.entry)
      const occurrence = occurrences.get(key) ?? 0
      occurrences.set(key, occurrence + 1)
      return { queueId: this.queueId, occurrence, order: row.order, entry: row.entry }
    })
    offlineTasks.replace(this.database, tasks, 'queue_id', this.queueId)
  }
}

/** @throws 打开或迁移下载队列失败时向调用者传播。 */
export async function prepareOfflineQueueDatabase(context: common.Context): Promise<void> {
  const database = await openUserDataDatabase(context)
  for (const path of [SANDBOX_CONTENT_QUEUE_PATH, PUBLIC_CONTENT_QUEUE_PRIVATE_PATH]) {
    const absolute = context.filesDir + '/' + path
    const queue = sqliteQueues.get(absolute) ?? new OfflineQueueRdbStorage(database, path)
    if (!queue.isMigrated() && queue.usesPreviousDatabase()) queue.migrate(undefined)
    sqliteQueues.set(absolute, queue)
  }
}

/** @throws 检查迁移标记失败时向调用者传播。 */
export function usesOfflineQueueDatabase(filesDir: string, path: string): boolean {
  return sqliteQueues.get(filesDir + '/' + path)?.isMigrated() === true
}

/** @throws 读取队列快照失败时向调用者传播。 */
export function readOfflineQueueDatabaseSnapshot(filesDir: string, path: string): string | undefined {
  const value = sqliteQueues.get(filesDir + '/' + path)?.read()
  return value === undefined ? undefined : JSON.stringify(value)
}

/** Backup readers use a read-only connection without initializing or migrating the queue. */
/** @throws 导出队列查询失败时向调用者传播，不把失败视为空快照。 */
export function exportOfflineQueueSnapshot(database: relationalStore.RdbStore, reader: LocalDataReader,
  filesDir: string, contentBase: string): string | undefined {
  const relativePath = offlineDownloadQueuePath(contentBase, filesDir).substring(filesDir.length + 1)
  const queue = new OfflineQueueRdbStorage(database, relativePath)
  if (queue.isMigrated(reader)) {
    const document = queue.read(reader)
    return document === undefined ? undefined : JSON.stringify(document)
  }
  const path = readableOfflineDownloadQueuePath(contentBase, filesDir)
  return fs.accessSync(path) ? fs.readTextSync(path, { encoding: 'utf-8' }) : undefined
}

/** @throws 队列快照解析或恢复失败时向调用者传播。 */
export function restoreOfflineQueueDatabaseSnapshot(filesDir: string, path: string, content: string | undefined): void {
  const storage = sqliteQueues.get(filesDir + '/' + path)
  if (storage === undefined || !storage.isMigrated()) throw new Error('offline_download_queue_not_migrated')
  storage.save(content === undefined ? undefined : parseQueueDocument(content))
}

interface OfflineDownloadQueueReconcileResult {
  entries: OfflineDownloadQueueEntry[]
  changed: boolean
}

function normalizePath(value: string): string {
  return value.replace(/\\/g, '/').trim()
}

function trimTrailingSlash(value: string): string {
  let normalized = normalizePath(value)
  while (normalized.length > 1 && normalized.endsWith('/')) {
    normalized = normalized.substring(0, normalized.length - 1)
  }
  return normalized
}

function joinPath(parent: string, child: string): string {
  const left = trimTrailingSlash(parent)
  const right = normalizePath(child).replace(/^\/+/, '').replace(/\/+$/, '')
  return right.length === 0 ? left : `${left}/${right}`
}

function legacyDownloadQueuePath(contentBase: string): string {
  return joinPath(joinPath(contentBase, OFFLINE_DOWNLOAD_ROOT_DIR_NAME), OFFLINE_DOWNLOAD_QUEUE_FILE_NAME)
}

// There is one system-provided public content directory. Its queue is durable
// app data, separate from the sandbox download fallback and the chapter index.
export function offlineDownloadQueuePath(contentBase: string, appFilesDir: string): string {
  return trimTrailingSlash(contentBase) === trimTrailingSlash(appFilesDir) ? legacyDownloadQueuePath(appFilesDir) :
    joinPath(appFilesDir, PUBLIC_CONTENT_QUEUE_PRIVATE_PATH)
}

/** @throws 队列路径检查失败时向备份或迁移流程传播，不按缺失处理。 */
export function readableOfflineDownloadQueuePath(contentBase: string, appFilesDir: string): string {
  const privatePath = offlineDownloadQueuePath(contentBase, appFilesDir)
  return fs.accessSync(privatePath) ? privatePath : legacyDownloadQueuePath(contentBase)
}


/** @throws 队列目录检查或创建失败时向调用者传播。 */
function ensureDirSync(path: string): void {
  if (!fs.accessSync(path)) {
    fs.mkdirSync(path, true)
  }
}

function parseQueueDocument(payload: string): OfflineDownloadQueueDocument {
  const document = JSON.parse(payload) as OfflineDownloadQueueDocument
  if (document.schemaVersion !== OFFLINE_DOWNLOAD_QUEUE_SCHEMA_VERSION || !Array.isArray(document.entries)) {
    throw new Error('offline_download_queue_invalid')
  }
  return { schemaVersion: OFFLINE_DOWNLOAD_QUEUE_SCHEMA_VERSION, preferences: normalizePreferences(document.preferences),
    entries: document.entries.map((entry: OfflineDownloadQueueEntry): OfflineDownloadQueueEntry => normalizeEntry(entry)) }
}


function normalizeCount(value: number): number {
  return Math.max(0, Math.floor(value))
}

export function normalizeOfflineDownloadFailureReasonCode(value: string | undefined): string | undefined {
  if (value === undefined) {
    return undefined
  }
  return OFFLINE_DOWNLOAD_FAILURE_REASON_CODES.indexOf(value) >= 0 ? value : undefined
}

function normalizeEntry(entry: OfflineDownloadQueueEntry): OfflineDownloadQueueEntry {
  const next: OfflineDownloadQueueEntry = {
    automatic: entry.automatic === true ? true : undefined,
    pausedByUser: entry.pausedByUser === true && entry.status !== OfflineDownloadStatus.DOWNLOADED ? true : undefined,
    canceling: entry.canceling === true ? true : undefined,
    requestId: typeof entry.requestId === 'string' ? entry.requestId : undefined,
    sourceName: typeof entry.sourceName === 'string' && entry.sourceName.length > 0 ? entry.sourceName : undefined,
    comicId: entry.comicId,
    chapterId: entry.chapterId,
    status: entry.status,
    pageCount: normalizeCount(entry.pageCount),
    downloadedPageCount: normalizeCount(entry.downloadedPageCount),
    updatedAt: entry.updatedAt,
  }
  if (entry.comicTitle !== undefined && entry.comicTitle.length > 0) {
    next.comicTitle = entry.comicTitle
  }
  if (entry.chapterTitle !== undefined && entry.chapterTitle.length > 0) {
    next.chapterTitle = entry.chapterTitle
  }
  if (hasOfflineDownloadSourceIdentity(entry)) {
    next.sourceId = entry.sourceId
    next.sourceMangaId = entry.sourceMangaId
    next.sourceMangaUrl = typeof entry.sourceMangaUrl === 'string' && /^https?:\/\/[^\s/@?#]+(?:\/[^\s?#]*)?$/i
      .test(entry.sourceMangaUrl) ? entry.sourceMangaUrl : undefined
  }
  const failureReasonCode = normalizeOfflineDownloadFailureReasonCode(entry.failureReasonCode)
  if (failureReasonCode !== undefined) {
    next.failureReasonCode = failureReasonCode
  }
  return next
}

export function normalizeDownloadSourceConcurrency(value: number): number {
  const normalized = Math.floor(value)
  return normalized >= OFFLINE_DOWNLOAD_SOURCE_CONCURRENCY_MIN && normalized <= OFFLINE_DOWNLOAD_SOURCE_CONCURRENCY_MAX ?
    normalized :
    DEFAULT_OFFLINE_DOWNLOAD_QUEUE_PREFERENCES.foregroundConcurrencyLimit
}

function normalizePreferences(preferences?: OfflineDownloadQueuePreferences): OfflineDownloadQueuePreferences {
  if (preferences === undefined) {
    return {
      foregroundConcurrencyLimit: DEFAULT_OFFLINE_DOWNLOAD_QUEUE_PREFERENCES.foregroundConcurrencyLimit,
      isPaused: DEFAULT_OFFLINE_DOWNLOAD_QUEUE_PREFERENCES.isPaused,
      wifiOnly: DEFAULT_OFFLINE_DOWNLOAD_QUEUE_PREFERENCES.wifiOnly,
    }
  }
  return {
    foregroundConcurrencyLimit: normalizeDownloadSourceConcurrency(preferences.foregroundConcurrencyLimit),
    isPaused: preferences.isPaused === true,
    wifiOnly: preferences.wifiOnly === true,
  }
}

export function summarizeOfflineDownloadQueue(entries: OfflineDownloadQueueEntry[]): OfflineDownloadQueueSummary {
  const summary: OfflineDownloadQueueSummary = {
    totalCount: 0,
    queuedCount: 0,
    downloadingCount: 0,
    downloadedCount: 0,
    partialCount: 0,
    failedCount: 0,
    blockedCount: 0,
    pageCount: 0,
    downloadedPageCount: 0,
  }
  entries.forEach((entry: OfflineDownloadQueueEntry) => {
    const normalized = normalizeEntry(entry)
    summary.totalCount += 1
    summary.pageCount += normalized.pageCount
    summary.downloadedPageCount += Math.min(normalized.downloadedPageCount, normalized.pageCount)
    if (normalized.status === OfflineDownloadStatus.QUEUED) {
      summary.queuedCount += 1
    } else if (normalized.status === OfflineDownloadStatus.DOWNLOADING) {
      summary.downloadingCount += 1
    } else if (normalized.status === OfflineDownloadStatus.DOWNLOADED) {
      summary.downloadedCount += 1
    } else if (normalized.status === OfflineDownloadStatus.PARTIAL) {
      summary.partialCount += 1
    } else if (normalized.status === OfflineDownloadStatus.BLOCKED) {
      summary.blockedCount += 1
    } else {
      summary.failedCount += 1
    }
  })
  return summary
}

function shouldReconcileEntry(entry: OfflineDownloadQueueEntry): boolean {
  return entry.status === OfflineDownloadStatus.DOWNLOADING ||
    entry.status === OfflineDownloadStatus.DOWNLOADED ||
    entry.status === OfflineDownloadStatus.PARTIAL
}

/** Queue status follows one manifest validation result. Shared by the startup
 * owner and the explicit rescan so both agree on interrupted downloads. */
function reconciledEntry(entry: OfflineDownloadQueueEntry,
  validation: OfflineDownloadManifestObservation): OfflineDownloadQueueEntry {
  const next: OfflineDownloadQueueEntry = normalizeEntry({
    automatic: entry.automatic,
    pausedByUser: entry.pausedByUser,
    requestId: entry.requestId,
    sourceName: entry.sourceName,
    sourceId: entry.sourceId,
    sourceMangaId: entry.sourceMangaId,
    sourceMangaUrl: entry.sourceMangaUrl,
    comicId: entry.comicId,
    chapterId: entry.chapterId,
    comicTitle: entry.comicTitle,
    chapterTitle: entry.chapterTitle,
    status: entry.status,
    pageCount: validation.pageCount,
    downloadedPageCount: validation.availablePageCount,
    updatedAt: Date.now(),
    failureReasonCode: entry.failureReasonCode,
  })
  if (validation.status === OfflineDownloadedChapterStatus.DOWNLOADED) {
    next.status = OfflineDownloadStatus.DOWNLOADED
    next.failureReasonCode = undefined
  } else if (validation.status === OfflineDownloadedChapterStatus.PARTIAL) {
    next.status = OfflineDownloadStatus.PARTIAL
    next.failureReasonCode = validation.manifest?.failureReasonCode ?? validation.reasonCode ?? 'page_file_missing'
  } else if (entry.status === OfflineDownloadStatus.DOWNLOADING &&
    validation.reasonCode === 'status_not_reader_ready') {
    next.status = OfflineDownloadStatus.FAILED
    next.failureReasonCode = 'download_interrupted'
  } else {
    next.status = OfflineDownloadStatus.FAILED
    next.failureReasonCode = validation.reasonCode === 'status_not_reader_ready' ?
      validation.manifest?.failureReasonCode ?? 'manifest_unavailable' :
      validation.reasonCode ?? 'manifest_unavailable'
  }
  return next
}

function isSameEntry(left: OfflineDownloadQueueEntry, right: OfflineDownloadQueueEntry): boolean {
  return left.status === right.status &&
    left.automatic === right.automatic &&
    left.sourceName === right.sourceName &&
    left.pageCount === right.pageCount &&
    left.downloadedPageCount === right.downloadedPageCount &&
    left.failureReasonCode === right.failureReasonCode
}

function entryFromManifestValidation(validation: OfflineDownloadManifestObservation): OfflineDownloadQueueEntry | undefined {
  const manifest = validation.manifest
  if (manifest === undefined) {
    return undefined
  }
  let status = OfflineDownloadStatus.FAILED
  let failureReasonCode = validation.reasonCode
  let pageCount = validation.pageCount
  let downloadedPageCount = validation.availablePageCount
  if (validation.status === OfflineDownloadedChapterStatus.DOWNLOADED) {
    status = OfflineDownloadStatus.DOWNLOADED
    failureReasonCode = undefined
  } else if (validation.status === OfflineDownloadedChapterStatus.PARTIAL) {
    status = OfflineDownloadStatus.PARTIAL
    failureReasonCode = validation.reasonCode ?? 'page_file_missing'
  } else if (validation.status === OfflineDownloadedChapterStatus.MISSING &&
    validation.reasonCode === 'status_not_reader_ready') {
    if (manifest.status === OfflineDownloadStatus.DOWNLOADING) {
      status = OfflineDownloadStatus.FAILED
      failureReasonCode = 'download_interrupted'
    } else {
      status = manifest.status
      failureReasonCode = manifest.failureReasonCode ?? validation.reasonCode
    }
    pageCount = manifest.pageCount
    downloadedPageCount = manifest.downloadedPageCount
  }
  return normalizeEntry({
    comicId: manifest.comicId,
    chapterId: manifest.chapterId,
    comicTitle: manifest.comicTitle,
    chapterTitle: manifest.chapterTitle,
    sourceName: manifest.sourceName,
    status,
    pageCount,
    downloadedPageCount,
    updatedAt: manifest.updatedAt,
    failureReasonCode,
  })
}

interface CachedOfflineDownloadQueue {
  inode: bigint
  modifiedAt: bigint | number
  document: OfflineDownloadQueueDocument
}

export class OfflineDownloadQueueStore {
  private static readonly cachedDocuments = new Map<string, CachedOfflineDownloadQueue>()
  private readonly filesDir: string
  private readonly runtimeKeyValue: string
  private readonly legacyQueuePath: string
  private readonly queuePath: string

  constructor(filesDir: string, runtimeKey?: string) {
    this.filesDir = trimTrailingSlash(filesDir)
    this.runtimeKeyValue = trimTrailingSlash(runtimeKey ?? filesDir)
    this.legacyQueuePath = legacyDownloadQueuePath(this.filesDir)
    this.queuePath = offlineDownloadQueuePath(this.filesDir, this.runtimeKeyValue)
    assertSafeOfflineDownloadRoot(this.filesDir, this.legacyQueuePath)
  }

  runtimeKey(): string {
    return this.runtimeKeyValue
  }

  /** @throws 队列数据库检查失败时向调用者传播。 */
  rdbQueueId(): string | undefined {
    const storage = this.database()
    return storage !== undefined && storage.isMigrated() ? storage.queueIdValue() : undefined
  }

  fromManifest(
    manifest: OfflineChapterDownloadManifest,
    comicTitle?: string,
    chapterTitle?: string
  ): OfflineDownloadQueueEntry {
    const entry: OfflineDownloadQueueEntry = {
      comicId: manifest.comicId,
      chapterId: manifest.chapterId,
      comicTitle: comicTitle ?? manifest.comicTitle,
      sourceName: manifest.sourceName,
      chapterTitle: chapterTitle ?? manifest.chapterTitle,
      status: manifest.status,
      pageCount: manifest.pageCount,
      downloadedPageCount: manifest.downloadedPageCount,
      updatedAt: manifest.updatedAt,
      failureReasonCode: manifest.failureReasonCode,
    }
    return normalizeEntry(entry)
  }

  /** @throws 队列读取失败时向调用者传播，不能当作空队列。 */
  load(): OfflineDownloadQueueEntry[] {
    return this.loadDocument().entries
  }

  /** @throws 自动下载队列读取失败时向调用者传播。 */
  loadAutomaticPendingEntries(includePaused: boolean = false): OfflineDownloadQueueEntry[] {
    const database = this.database()
    if (database !== undefined) return database.incompleteEntries(true, includePaused).filter(isOfflineDownloadTaskPending)
    return this.loadDocument(false).entries.filter((entry: OfflineDownloadQueueEntry): boolean =>
      entry.automatic === true && (includePaused || !entry.pausedByUser) && isOfflineDownloadTaskPending(entry))
  }

  /** @throws 待执行队列读取失败时向调用者传播。 */
  loadRunnableEntries(): OfflineDownloadQueueEntry[] {
    const database = this.database()
    if (database !== undefined) return database.incompleteEntries(false, false)
    return this.loadDocument(false).entries.filter((entry: OfflineDownloadQueueEntry): boolean =>
      !entry.pausedByUser && !entry.canceling && entry.status !== OfflineDownloadStatus.DOWNLOADED)
  }

  /** @throws 待执行任务查询失败时向调用者传播。 */
  findRunnableEntry(matches: (entry: OfflineDownloadQueueEntry) => boolean): OfflineDownloadQueueEntry | undefined {
    const database = this.database()
    if (database !== undefined) return database.findRunnableEntry(matches)
    return this.loadDocument(false).entries.find((entry: OfflineDownloadQueueEntry): boolean =>
      !entry.pausedByUser && !entry.canceling && entry.status !== OfflineDownloadStatus.DOWNLOADED && matches(entry))
  }

  /** @throws 队列查询失败时向调用者传播，不能当作任务不存在。 */
  loadTask(task: OfflineDownloadTaskId): OfflineDownloadQueueEntry | undefined {
    const database = this.database()
    if (database !== undefined) return database.entry(task)
    return this.loadDocument(false).entries.find((entry: OfflineDownloadQueueEntry): boolean =>
      entry.comicId === task.comicId && entry.chapterId === task.chapterId)
  }

  /** @throws 队列数据库准备失败时向调用者传播。 */
  prepareDatabase(): void {
    this.database()
  }

  /** @throws 队列查询失败时向调用者传播，不能当作未找到任务。 */
  loadTasks(tasks: OfflineDownloadTaskId[]): OfflineDownloadQueueEntry[] {
    if (tasks.length === 0) return []
    const database = this.database()
    if (database !== undefined) return database.entriesForTasks(tasks)
    const keys = new Set<string>(tasks.map(offlineDownloadTaskKey))
    return this.loadDocument(false).entries.filter((entry: OfflineDownloadQueueEntry): boolean =>
      keys.has(offlineDownloadTaskKey(entry)))
  }

  /** @throws 作品任务查询失败时向调用者传播。 */
  loadTasksForComics(comicIds: ComicId[]): OfflineDownloadQueueEntry[] {
    if (comicIds.length === 0) return []
    const database = this.database()
    if (database !== undefined) return database.entriesForComics(comicIds)
    const ids = new Set<ComicId>(comicIds)
    return this.loadDocument(false).entries.filter((entry: OfflineDownloadQueueEntry): boolean => ids.has(entry.comicId))
  }

  /** @throws 队列快照读取失败时向调用者传播。 */
  loadSnapshot(): OfflineDownloadQueueSnapshot {
    const document = this.loadDocument(false)
    return { entries: document.entries.slice(), preferences: normalizePreferences(document.preferences) }
  }

  /** One work's rows plus the queue preferences. Works with thousands of
   * chapters must not read every other work's queue history to paint state.
   * @throws 作品任务或偏好读取失败时向调用者传播。 */
  loadComicSnapshot(comicId: ComicId): OfflineDownloadQueueSnapshot {
    const storage = this.database()
    if (storage === undefined) {
      const document = this.loadDocument(false)
      return {
        entries: document.entries.filter((entry: OfflineDownloadQueueEntry): boolean => entry.comicId === comicId),
        preferences: normalizePreferences(document.preferences),
      }
    }
    return { entries: storage.entriesForComic(comicId), preferences: storage.preferences() }
  }

  /** @throws 队列数据库或旧快照读取失败时向调用者传播。 */
  exportSnapshotText(): string | undefined {
    const storage = this.database()
    if (storage !== undefined) {
      const document = storage.read()
      return document === undefined ? undefined : JSON.stringify(document)
    }
    const path = readableOfflineDownloadQueuePath(this.filesDir, this.runtimeKeyValue)
    return fs.accessSync(path) ? fs.readTextSync(path, { encoding: 'utf-8' }) : undefined
  }

  /** @throws 备份队列解析或持久化失败时向恢复流程传播。 */
  restoreSnapshotText(payload: string): void {
    this.persistDocument(parseQueueDocument(payload))
  }

  /** A portable backup contains task metadata. Verify local files before
   * publishing offline availability, and leave the chapter files untouched.
   * @throws 队列解析或下载目录核对失败时向恢复流程传播。 */
  reconcileSnapshotText(payload: string): string | undefined {
    const document = parseQueueDocument(payload)
    if (!document.entries.some((entry: OfflineDownloadQueueEntry): boolean =>
      shouldReconcileEntry(entry) || entry.downloadedPageCount > 0)) return undefined
    const store = new OfflineDownloadStore(this.filesDir, this.runtimeKeyValue)
    store.refreshDirectoryIndex()
    let changed = false
    document.entries = document.entries.map((entry: OfflineDownloadQueueEntry): OfflineDownloadQueueEntry => {
      if (entry.canceling || (!shouldReconcileEntry(entry) && entry.downloadedPageCount === 0)) return entry
      const validation = store.validateDownloadedChapter(entry.comicId, entry.chapterId,
        { validateContentHash: false, includeInterrupted: true })
      const next = reconciledEntry(entry, validation)
      if (next.pageCount === 0) next.pageCount = entry.pageCount
      if (next.status !== OfflineDownloadStatus.DOWNLOADED &&
        (!shouldReconcileEntry(entry) || isOfflineDownloadTaskPending(entry))) {
        next.status = entry.status === OfflineDownloadStatus.PARTIAL && next.downloadedPageCount === 0 ?
          OfflineDownloadStatus.QUEUED : entry.status
        next.failureReasonCode = entry.failureReasonCode
      }
      if (isSameEntry(entry, next)) return entry
      changed = true
      return next
    })
    return changed ? JSON.stringify(document) : undefined
  }

  /** Merge the old sandbox queue without allowing an older legacy row to replace current progress.
   * @throws 队列读取或写入失败时向调用者传播。 */
  mergeFromLegacy(legacy: OfflineDownloadQueueStore): void {
    const current = this.loadDocument()
    const storage = this.database()
    const currentExists = storage !== undefined ? storage.read() !== undefined : fs.accessSync(this.queuePath)
    const previous = legacy.loadDocument()
    const entries = current.entries.slice()
    previous.entries.forEach((entry: OfflineDownloadQueueEntry): void => {
      const index = entries.findIndex((item: OfflineDownloadQueueEntry): boolean =>
        item.comicId === entry.comicId && item.chapterId === entry.chapterId)
      if (index < 0) {
        entries.push(entry)
      } else if (entry.updatedAt > entries[index].updatedAt) {
        entries[index] = entry
      }
    })
    this.saveDocument({
      schemaVersion: OFFLINE_DOWNLOAD_QUEUE_SCHEMA_VERSION,
      preferences: currentExists ? current.preferences : previous.preferences,
      entries,
    })
  }

  /** @throws 队列读取或已下载文件检查失败时向调用者传播。 */
  loadReconciledSnapshot(): OfflineDownloadQueueEntry[] {
    // Library filtering only needs file availability; do not scan every image on the UI thread.
    return this.reconciledEntries(this.loadDocument(), false, { validateContentHash: false }).entries
  }

  /** Startup only restores interrupted work. Finished chapters are validated
   * again when they are opened and by the explicit rescan, so reconciling the
   * whole history on every launch would add IO without changing the result.
   * @throws 中断任务读取失败时向调用者传播。 */
  entriesNeedingReconcile(): OfflineDownloadQueueEntry[] {
    const database = this.database()
    if (database !== undefined) {
      return database.interruptedEntries()
    }
    return this.loadDocument(false).entries.filter((entry: OfflineDownloadQueueEntry): boolean =>
      !entry.canceling && entry.status === OfflineDownloadStatus.DOWNLOADING &&
      !OfflineDownloadRuntime.isActive(this.runtimeKeyValue, entry.comicId, entry.chapterId))
  }

  /** Apply file observations to the same request only. Keep live pause and order;
   * a canceled, deleted or restarted task must never be revived by the worker.
   * @throws 当前队列读取或校对结果写入失败时向调用者传播。 */
  applyReconciledEntries(original: OfflineDownloadQueueEntry[], entries: OfflineDownloadQueueEntry[]): number {
    if (entries.length === 0 || BackupRestoreActivity.isRestoring()) return 0
    const originalByKey = new Map<string, OfflineDownloadQueueEntry>()
    const observedByKey = new Map<string, OfflineDownloadQueueEntry>()
    for (const entry of original) originalByKey.set(offlineDownloadTaskKey(entry), entry)
    for (const entry of entries) observedByKey.set(offlineDownloadTaskKey(entry), entry)
    const database = this.database()
    const document = database === undefined ? this.loadDocument() : undefined
    const current = database?.entriesForTasks(entries) ?? document!.entries
    const changed: OfflineDownloadQueueEntry[] = []
    for (const row of current) {
      const key = offlineDownloadTaskKey(row)
      const before = originalByKey.get(key)
      const observed = observedByKey.get(key)
      if (before === undefined || observed === undefined || row.canceling || row.requestId !== before.requestId ||
        row.status !== before.status || row.pageCount !== before.pageCount ||
        row.downloadedPageCount !== before.downloadedPageCount || row.failureReasonCode !== before.failureReasonCode ||
        OfflineDownloadRuntime.isActive(this.runtimeKeyValue, row.comicId, row.chapterId) ||
        OfflineDownloadRuntime.isRemovingChapter(this.runtimeKeyValue, row.comicId, row.chapterId)) continue
      row.status = observed.status
      row.pageCount = observed.pageCount
      row.downloadedPageCount = observed.downloadedPageCount
      row.failureReasonCode = observed.failureReasonCode
      row.updatedAt = Date.now()
      changed.push(row)
    }
    if (changed.length === 0) return 0
    if (database !== undefined) {
      database.saveEntries(changed)
      const only = changed.length === 1 ? changed[0] : undefined
      OfflineDownloadRuntime.publish(this.runtimeKeyValue, only?.comicId, only?.chapterId)
    } else {
      this.saveDocument(document!, changed.length === 1 ? changed[0].comicId : undefined)
    }
    return changed.length
  }

  /** A reader's validation updates its task without scheduling a whole rescan.
   * @throws 队列状态更新失败时向验证入口传播。 */
  recordChapterAvailability(before: OfflineDownloadQueueEntry, validation: OfflineDownloadManifestValidation): void {
    if (before.status !== OfflineDownloadStatus.DOWNLOADED ||
      validation.status === OfflineDownloadedChapterStatus.DOWNLOADED ||
      validation.comicId !== before.comicId || validation.chapterId !== before.chapterId) return
    this.applyReconciledEntries([before], [reconciledEntry(before, validation)])
  }

  /** Worker-side startup reconciliation. The caller passes only interrupted
   * chapters, never the whole queue history.
   * @throws 队列解析或下载检查失败时向恢复流程传播。 */
  reconcileInterruptedText(payload: string): string | undefined {
    const entries = JSON.parse(payload) as OfflineDownloadQueueEntry[]
    if (!Array.isArray(entries) || entries.length === 0) return undefined
    const store = new OfflineDownloadStore(this.filesDir, this.runtimeKeyValue)
    const changed: OfflineDownloadQueueEntry[] = []
    entries.forEach((entry: OfflineDownloadQueueEntry): void => {
      if (entry.canceling || !shouldReconcileEntry(entry) ||
        OfflineDownloadRuntime.isActive(this.runtimeKeyValue, entry.comicId, entry.chapterId)) return
      const validation = store.validateDownloadedChapter(entry.comicId, entry.chapterId,
        { validateContentHash: false, includeInterrupted: true })
      const next = reconciledEntry(entry, validation)
      if (validation.manifest?.status === OfflineDownloadStatus.DOWNLOADING && next.status !== OfflineDownloadStatus.DOWNLOADED) {
        next.failureReasonCode = 'download_interrupted'
      }
      if (!isSameEntry(entry, next)) changed.push(next)
    })
    return changed.length === 0 ? undefined : JSON.stringify(changed)
  }

  /** @throws 队列、清单读取或校对结果写入失败时向调用者传播。 */
  reconcileWithManifests(options?: OfflineDownloadValidationOptions): OfflineDownloadQueueEntry[] {
    const document = this.loadDocument()
    const result = this.reconciledEntries(document, true, options)
    if (result.changed) {
      this.saveDocument({
        schemaVersion: OFFLINE_DOWNLOAD_QUEUE_SCHEMA_VERSION,
        preferences: document.preferences,
        entries: result.entries,
      })
    }
    return result.changed ? result.entries : document.entries
  }

  /** @throws 下载检查或清单恢复失败时向队列调用方传播。 */
  private reconciledEntries(document: OfflineDownloadQueueDocument, persistManifestState: boolean,
    options?: OfflineDownloadValidationOptions): OfflineDownloadQueueReconcileResult {
    const store = new OfflineDownloadStore(this.filesDir, this.runtimeKeyValue)
    let changed = false
    const entries = document.entries.map((entry: OfflineDownloadQueueEntry): OfflineDownloadQueueEntry => {
      if (entry.canceling || !shouldReconcileEntry(entry) ||
        OfflineDownloadRuntime.isActive(this.runtimeKeyValue, entry.comicId, entry.chapterId)) {
        return entry
      }
      const validation = persistManifestState ?
        store.reconcileDownloadedChapter(entry.comicId, entry.chapterId, options) :
        store.validateDownloadedChapter(entry.comicId, entry.chapterId, options)
      const next = reconciledEntry(entry, validation)
      if (!isSameEntry(entry, next)) {
        changed = true
      }
      return next
    })
    return { entries, changed }
  }

  /** @throws 恢复期间状态变化、扫描或队列读写失败时向恢复流程传播。 */
  async recoverFromManifests(): Promise<OfflineDownloadQueueRecoverySummary> {
    if (BackupRestoreActivity.isRestoring()) throw new Error('backup_restore_busy')
    const restoreRevision = BackupRestoreActivity.revision()
    const startedAt = Date.now()
    const database = this.database()
    const completed = database?.completedEntries() ?? this.loadDocument(false).entries.filter(
      (entry: OfflineDownloadQueueEntry): boolean => entry.status === OfflineDownloadStatus.DOWNLOADED)
    const completedTasks = completed.map((entry: OfflineDownloadQueueEntry): OfflineDownloadTaskId =>
      ({ comicId: entry.comicId, chapterId: entry.chapterId }))
    const scan = await scanDownloadManifestsAsync(this.filesDir, this.runtimeKeyValue, completedTasks)
    if (BackupRestoreActivity.isRestoring() || BackupRestoreActivity.revision() !== restoreRevision) {
      throw new Error('backup_restore_busy')
    }
    const document = database === undefined ? this.loadDocument() : undefined
    const entries = document?.entries ?? database!.entriesForTasks(scan.observations)
    const existingByKey = new Map<string, OfflineDownloadQueueEntry>()
    for (const entry of entries) existingByKey.set(offlineDownloadTaskKey(entry), entry)
    const summary: OfflineDownloadQueueRecoverySummary = {
      scannedCount: scan.scannedCount,
      restoredCount: 0,
      updatedCount: 0,
      downloadedCount: 0,
      partialCount: 0,
      failedCount: 0,
      skippedCount: scan.skippedCount,
    }
    const updated = new Map<string, OfflineDownloadQueueEntry>()
    const restored: OfflineDownloadQueueEntry[] = []
    const previouslyCompleted = new Set<string>(completedTasks.map(offlineDownloadTaskKey))
    scan.observations.forEach((observation: OfflineDownloadManifestObservation) => {
      const key = offlineDownloadTaskKey({ comicId: observation.comicId, chapterId: observation.chapterId })
      if (OfflineDownloadRuntime.isActive(this.runtimeKeyValue, observation.comicId, observation.chapterId) ||
        OfflineDownloadRuntime.isRemovingChapter(this.runtimeKeyValue, observation.comicId, observation.chapterId)) {
        summary.skippedCount += 1
        return
      }
      const existing = existingByKey.get(key)
      const recovered = entryFromManifestValidation(observation) ??
        (existing?.status === OfflineDownloadStatus.DOWNLOADED ? reconciledEntry(existing, observation) : undefined)
      if (recovered === undefined || (existing === undefined && previouslyCompleted.has(key))) {
        summary.skippedCount += 1
        return
      }
      if (recovered.status === OfflineDownloadStatus.DOWNLOADED) {
        summary.downloadedCount += 1
      } else if (recovered.status === OfflineDownloadStatus.PARTIAL) {
        summary.partialCount += 1
      } else if (recovered.status === OfflineDownloadStatus.FAILED) {
        summary.failedCount += 1
      }
      if (existing === undefined) {
        restored.push(recovered)
        summary.restoredCount += 1
        return
      }
      // An observation of missing bytes is current even if the manifest is old.
      // A new request or another edit during the scan keeps its live state.
      const checkedFiles = existing.status === OfflineDownloadStatus.DOWNLOADED ||
        ((existing.status === OfflineDownloadStatus.PARTIAL || recovered.status === OfflineDownloadStatus.DOWNLOADED) &&
          !isOfflineDownloadTaskPending(existing))
      if (existing.canceling || existing.updatedAt >= startedAt ||
        (!checkedFiles && existing.updatedAt > recovered.updatedAt) ||
        (checkedFiles && observation.reasonCode === 'status_not_reader_ready')) {
        summary.skippedCount += 1
        return
      }
      const next = normalizeEntry({
        automatic: existing.automatic,
        pausedByUser: existing.pausedByUser,
        requestId: existing.requestId,
        sourceName: existing.sourceName ?? recovered.sourceName,
        sourceId: existing.sourceId,
        sourceMangaId: existing.sourceMangaId,
        sourceMangaUrl: existing.sourceMangaUrl,
        comicId: existing.comicId,
        chapterId: existing.chapterId,
        comicTitle: existing.comicTitle,
        chapterTitle: existing.chapterTitle,
        status: recovered.status,
        pageCount: recovered.pageCount > 0 ? recovered.pageCount : existing.pageCount,
        downloadedPageCount: recovered.downloadedPageCount,
        updatedAt: recovered.updatedAt,
        failureReasonCode: recovered.failureReasonCode,
      })
      if (!isSameEntry(existing, next)) {
        updated.set(key, next)
        summary.updatedCount += 1
      }
    })
    rememberScannedDownloadDirectories(joinPath(this.filesDir, OFFLINE_DOWNLOAD_ROOT_DIR_NAME),
      offlineDownloadIndexDirectory(this.filesDir, this.runtimeKeyValue), scan.index)
    if (updated.size > 0 || restored.length > 0) {
      restored.reverse()
      if (database !== undefined) {
        database.saveEntries(restored.concat(Array.from(updated.values())), true)
        OfflineDownloadRuntime.publish(this.runtimeKeyValue)
      } else {
        this.saveDocument({ schemaVersion: OFFLINE_DOWNLOAD_QUEUE_SCHEMA_VERSION,
          preferences: document!.preferences, entries: restored.concat(entries.map((entry: OfflineDownloadQueueEntry) =>
            updated.get(offlineDownloadTaskKey(entry)) ?? entry)) })
      }
    }
    return summary
  }

  /** @throws 队列读取失败时向调用方传播，不能将失败当作空队列。 */
  loadSummary(): OfflineDownloadQueueSummary {
    return summarizeOfflineDownloadQueue(this.load())
  }

  /** @throws 队列偏好读取失败时向调用者传播，不能用默认值掩盖失败。 */
  loadPreferences(): OfflineDownloadQueuePreferences {
    const storage = this.database()
    if (storage !== undefined) return storage.preferences()
    return normalizePreferences(this.loadDocument(false).preferences)
  }

  /** @throws 恢复期间或队列偏好持久化失败时向调用者传播。 */
  savePreferences(preferences: OfflineDownloadQueuePreferences): OfflineDownloadQueuePreferences {
    if (BackupRestoreActivity.isRestoring()) throw new Error('backup_restore_busy')
    return this.persistPreferences(preferences)
  }

  /** @throws 恢复未开始或队列偏好写入失败时向恢复流程传播。 */
  savePreferencesForBackupRestore(preferences: OfflineDownloadQueuePreferences): OfflineDownloadQueuePreferences {
    if (!BackupRestoreActivity.isRestoring()) throw new Error('backup_restore_not_active')
    return this.persistPreferences(preferences)
  }

  /** @throws 队列偏好读取或写入失败时向调用者传播。 */
  private persistPreferences(preferences: OfflineDownloadQueuePreferences): OfflineDownloadQueuePreferences {
    const normalized = normalizePreferences(preferences)
    const storage = this.database()
    if (storage !== undefined) {
      storage.savePreferences(normalized)
      OfflineDownloadRuntime.publish(this.runtimeKeyValue)
      return normalized
    }
    const document = this.loadDocument()
    this.saveDocument({
      schemaVersion: OFFLINE_DOWNLOAD_QUEUE_SCHEMA_VERSION,
      preferences: normalized,
      entries: document.entries,
    })
    return normalized
  }

  /** @throws 队列偏好读取或保存失败时向设置入口传播。 */
  setSourceConcurrencyLimit(limit: number): OfflineDownloadQueuePreferences {
    const preferences = this.loadPreferences()
    preferences.foregroundConcurrencyLimit = normalizeDownloadSourceConcurrency(limit)
    return this.savePreferences(preferences)
  }

  /** @throws 队列偏好保存失败时不发出暂停请求。 */
  pauseAllQueuedWork(): OfflineDownloadQueuePreferences {
    const preferences = this.loadPreferences()
    preferences.isPaused = true
    const committed = this.savePreferences(preferences)
    OfflineDownloadRuntime.requestPause(this.runtimeKeyValue)
    return committed
  }

  /** @throws 队列偏好读取或保存失败时向下载管理入口传播。 */
  resumeAllQueuedWork(): OfflineDownloadQueuePreferences {
    const preferences = this.loadPreferences()
    preferences.isPaused = false
    return this.savePreferences(preferences)
  }

  /** @throws 队列偏好读取或保存失败时向设置入口传播。 */
  setWifiOnly(wifiOnly: boolean): OfflineDownloadQueuePreferences {
    const preferences = this.loadPreferences()
    preferences.wifiOnly = wifiOnly
    return this.savePreferences(preferences)
  }

  /** @throws 旧队列检查、读取或迁移失败时向调用者传播；旧文件清理失败单独记录。 */
  migratePublicQueue(): void {
    if (this.queuePath === this.legacyQueuePath || !fs.accessSync(this.legacyQueuePath)) return
    const storage = this.database()
    if (storage !== undefined) {
      // Selection and commit are complete before deleting the old public copy.
      storage.read()
    } else if (fs.accessSync(this.queuePath)) {
      this.readDocument(this.queuePath)
    } else {
      const document = this.readDocument(this.legacyQueuePath)
      this.persistDocument(document)
    }
    try {
      const tempPath = `${this.legacyQueuePath}.tmp`
      if (fs.accessSync(tempPath)) fs.unlinkSync(tempPath)
      fs.unlinkSync(this.legacyQueuePath)
      DiagnosticLogger.info('storage', 'public_download_queue_migrated', '')
    } catch (error) {
      DiagnosticLogger.exception('storage', 'public_download_queue_cleanup_failed', error as Error)
    }
  }

  /** @throws 队列读取或迁移失败时向调用者传播，不把失败视为空队列。 */
  private loadDocument(mutable: boolean = true): OfflineDownloadQueueDocument {
    const rows = this.database()
    if (rows !== undefined) return rows.read() ?? this.emptyQueue()
    if (!fs.accessSync(this.queuePath)) {
      this.migratePublicQueue()
      if (!fs.accessSync(this.queuePath)) return this.emptyQueue()
    }
    // Every queue writer replaces the document atomically, including restore
    // and TaskPool startup reconciliation. The inode follows those writes
    // without re-parsing the entire queue for each downloaded image.
    const stat = fs.statSync(this.queuePath)
    const modifiedAt = stat.mtimeNs ?? stat.mtime
    let snapshot = OfflineDownloadQueueStore.cachedDocuments.get(this.queuePath)
    if (snapshot === undefined || snapshot.inode !== stat.ino || snapshot.modifiedAt !== modifiedAt) {
      snapshot = { inode: stat.ino, modifiedAt, document: this.readDocument(this.queuePath) }
      OfflineDownloadQueueStore.cachedDocuments.set(this.queuePath, snapshot)
    }
    if (!mutable) return snapshot.document
    return {
      schemaVersion: OFFLINE_DOWNLOAD_QUEUE_SCHEMA_VERSION,
      preferences: snapshot.document.preferences,
      entries: snapshot.document.entries.map((entry: OfflineDownloadQueueEntry): OfflineDownloadQueueEntry =>
        normalizeEntry(entry)),
    }
  }

  private readDocument(path: string): OfflineDownloadQueueDocument {
    try {
      return parseQueueDocument(fs.readTextSync(path, { encoding: 'utf-8' }))
    } catch (_err) {
      throw new Error('offline_download_queue_read_failed')
    }
  }

  private emptyQueue(): OfflineDownloadQueueDocument {
    return { schemaVersion: OFFLINE_DOWNLOAD_QUEUE_SCHEMA_VERSION, preferences: normalizePreferences(), entries: [] }
  }

  /** @throws 数据库迁移或旧队列检查失败时向调用者传播。 */
  private database(): OfflineQueueRdbStorage | undefined {
    const storage = sqliteQueues.get(this.queuePath)
    if (storage !== undefined && !storage.isMigrated()) {
      const source = readableOfflineDownloadQueuePath(this.filesDir, this.runtimeKeyValue)
      storage.migrate(fs.accessSync(source) ? this.readDocument(source) : undefined)
    }
    return storage
  }

  /** @throws 队列任务读取或写入失败时向下载流程传播。 */
  upsert(entry: OfflineDownloadQueueEntry): OfflineDownloadQueueEntry {
    return this.writeEntry(entry)
  }

  /** @throws 队列读取或任务写入失败时向调用者传播。 */
  private writeEntry(entry: OfflineDownloadQueueEntry): OfflineDownloadQueueEntry {
    const storage = this.database()
    const document = storage === undefined ? this.loadDocument() : undefined
    const previous = storage?.entry(entry) ?? document?.entries.find((item: OfflineDownloadQueueEntry): boolean =>
      item.comicId === entry.comicId && item.chapterId === entry.chapterId)
    const normalized = normalizeEntry({
      automatic: entry.automatic ?? previous?.automatic,
      pausedByUser: previous?.pausedByUser,
      canceling: previous?.canceling,
      requestId: previous?.requestId ?? entry.requestId,
      sourceName: entry.sourceName ?? previous?.sourceName,
      sourceId: entry.sourceId ?? previous?.sourceId,
      sourceMangaId: entry.sourceMangaId ?? previous?.sourceMangaId,
      sourceMangaUrl: entry.sourceMangaUrl ?? previous?.sourceMangaUrl,
      comicId: entry.comicId,
      chapterId: entry.chapterId,
      comicTitle: entry.comicTitle,
      chapterTitle: entry.chapterTitle,
      status: entry.status,
      pageCount: entry.pageCount,
      downloadedPageCount: entry.downloadedPageCount,
      updatedAt: Date.now(),
      failureReasonCode: entry.failureReasonCode,
    })
    if (storage !== undefined) {
      storage.saveEntry(normalized)
      // Existing task updates preserve its position. A new task needs a fresh queue order.
      OfflineDownloadRuntime.publish(this.runtimeKeyValue, entry.comicId, previous === undefined ? undefined : entry.chapterId)
      return normalized
    }
    if (document === undefined) throw new Error('offline_download_queue_missing')
    // The persisted array is the queue order. Progress writes replace the row in
    // place, otherwise each page completion would undo a user's reordering.
    const entries = document.entries.slice()
    const index = entries.findIndex((item: OfflineDownloadQueueEntry): boolean =>
      item.comicId === normalized.comicId && item.chapterId === normalized.chapterId)
    if (index < 0) entries.push(normalized)
    else entries[index] = normalized
    this.saveDocument({
      schemaVersion: OFFLINE_DOWNLOAD_QUEUE_SCHEMA_VERSION,
      preferences: document.preferences,
      entries,
    }, entry.comicId)
    return normalized
  }

  /** @throws 恢复期间或队列读取、排序写入失败时向调用者传播。 */
  move(comicId: ComicId, chapterId: string, toTop: boolean, wholeComic: boolean = false): void {
    if (BackupRestoreActivity.isRestoring()) throw new Error('backup_restore_busy')
    const database = this.database()
    const eligible = (entry: OfflineDownloadQueueEntry): boolean =>
      entry.comicId === comicId && (wholeComic || entry.chapterId === chapterId) &&
      isOfflineDownloadTaskPending(entry) && entry.status !== OfflineDownloadStatus.DOWNLOADING &&
      !OfflineDownloadRuntime.isActive(this.runtimeKeyValue, entry.comicId, entry.chapterId)
    if (database !== undefined) {
      const targets = wholeComic ? database.entriesForComic(comicId) : database.entriesForTasks([{ comicId, chapterId }])
      const selected = targets.filter(eligible)
      if (selected.length === 0) return
      database.moveEntries(selected, toTop)
      OfflineDownloadRuntime.publish(this.runtimeKeyValue)
      return
    }
    const document = this.loadDocument()
    const selected = document.entries.filter(eligible)
    if (selected.length === 0) return
    const others = document.entries.filter((entry: OfflineDownloadQueueEntry): boolean => !eligible(entry))
    const ordered = toTop ? selected.concat(others) : others.concat(selected)
    this.saveDocument({ schemaVersion: OFFLINE_DOWNLOAD_QUEUE_SCHEMA_VERSION, preferences: document.preferences,
      entries: ordered })
  }

  /** @throws 队列读取或新增任务写入失败时向调用者传播。 */
  addNewEntries(entries: OfflineDownloadQueueEntry[]): number {
    const database = this.database()
    if (database !== undefined) {
      const added: OfflineDownloadQueueEntry[] = []
      const keys = new Set<string>(database.entriesForTasks(entries).map(offlineDownloadTaskKey))
      entries.forEach((entry: OfflineDownloadQueueEntry) => {
        const normalized = normalizeEntry(entry)
        const key = offlineDownloadTaskKey(normalized)
        if (keys.has(key)) return
        keys.add(key)
        normalized.requestId = newOfflineDownloadRequestId()
        added.push(normalized)
      })
      if (added.length > 0) {
        database.saveEntries(added)
        OfflineDownloadRuntime.publish(this.runtimeKeyValue)
      }
      return added.length
    }
    const document = this.loadDocument()
    const keys = new Set<string>(document.entries.map((entry: OfflineDownloadQueueEntry): string =>
      JSON.stringify([entry.comicId, entry.chapterId])))
    const added: OfflineDownloadQueueEntry[] = []
    entries.forEach((entry: OfflineDownloadQueueEntry) => {
      const normalized = normalizeEntry(entry)
      const key = JSON.stringify([normalized.comicId, normalized.chapterId])
      if (!keys.has(key)) {
        keys.add(key)
        normalized.requestId = newOfflineDownloadRequestId()
        added.push(normalized)
      }
    })
    if (added.length > 0) {
      this.saveDocument({
        schemaVersion: OFFLINE_DOWNLOAD_QUEUE_SCHEMA_VERSION,
        preferences: document.preferences,
        entries: document.entries.concat(added),
      })
    }
    return added.length
  }

  /** Explicit chapter requests also start previously staged or failed entries.
   * @throws 队列读取或写入失败时向下载入口传播，不报告已入队。 */
  requestChapters(comic: Comic, chapterIds: string[], standalone: boolean = false, sourceMangaUrl?: string): number {
    return this.requestChapterBatches([{ comic, chapterIds, standalone, sourceMangaUrl }])
  }

  /** A selection across multiple works is published as one queue change.
   * @throws 恢复期间或队列读取、批量写入失败时向调用者传播。 */
  requestChapterBatches(batches: OfflineDownloadChapterBatch[]): number {
    if (BackupRestoreActivity.isRestoring()) throw new Error('backup_restore_busy')
    // Queue rows and the storage backend are chosen separately: the RDB owner
    // commits only requested chapters, while the JSON fallback still replaces
    // its single document.
    const database = this.database()
    const document = database === undefined ? this.loadDocument() : undefined
    const requested: OfflineDownloadTaskId[] = []
    batches.forEach((batch: OfflineDownloadChapterBatch): void => {
      batch.chapterIds.forEach((id: string): void => {
        requested.push({ comicId: batch.comic.id, chapterId: id })
      })
    })
    const stored = new Map<string, OfflineDownloadQueueEntry>()
    for (const entry of document?.entries ?? database!.entriesForTasks(requested)) {
      stored.set(offlineDownloadTaskKey(entry), entry)
    }
    const added: OfflineDownloadQueueEntry[] = []
    const changed = new Map<string, OfflineDownloadQueueEntry>()
    let count = 0
    batches.forEach((batch: OfflineDownloadChapterBatch): void => {
      const comic = batch.comic
      const chapters = new Map(comic.chapters.map((chapter: Chapter): [string, Chapter] => [chapter.id, chapter]))
      const chapterIds = selectedChapterIdsInReadingOrder(comic.chapters, batch.chapterIds)
      chapterIds.forEach((id: string): void => {
        const chapter = chapters.get(id)
        const key = offlineDownloadTaskKey({ comicId: comic.id, chapterId: id })
        const entry = changed.get(key) ?? stored.get(key)
        if (chapter === undefined || entry?.canceling || entry?.pausedByUser ||
          entry?.status === OfflineDownloadStatus.DOWNLOADED ||
          entry?.status === OfflineDownloadStatus.DOWNLOADING ||
          OfflineDownloadRuntime.isActive(this.runtimeKeyValue, comic.id, id) ||
          OfflineDownloadRuntime.isRemovingChapter(this.runtimeKeyValue, comic.id, id)) return
        if (entry?.status === OfflineDownloadStatus.QUEUED && entry.automatic === true) return
        if (entry !== undefined) {
          if (batch.standalone) {
            entry.sourceId = comic.sourceRuntimeId
            entry.sourceMangaId = comic.remoteResourceId
            entry.sourceName = comic.sourceMetadata?.sourceName ?? entry.sourceName
            entry.sourceMangaUrl = batch.sourceMangaUrl ?? entry.sourceMangaUrl
          }
          entry.requestId = newOfflineDownloadRequestId()
          entry.automatic = true
          entry.status = OfflineDownloadStatus.QUEUED
          entry.failureReasonCode = undefined
          entry.updatedAt = Date.now()
          changed.set(key, entry)
        } else {
          const task: OfflineDownloadQueueEntry = { automatic: true, requestId: newOfflineDownloadRequestId(),
            comicId: comic.id, chapterId: id, comicTitle: comic.title,
            sourceId: batch.standalone ? comic.sourceRuntimeId : undefined,
            sourceMangaId: batch.standalone ? comic.remoteResourceId : undefined,
            sourceName: batch.standalone ? comic.sourceMetadata?.sourceName : undefined,
            sourceMangaUrl: batch.sourceMangaUrl,
            chapterTitle: chapter.title, status: OfflineDownloadStatus.QUEUED,
            pageCount: Math.max(chapter.pageCount, chapter.pages.length), downloadedPageCount: 0, updatedAt: Date.now() }
          added.push(task)
          changed.set(key, task)
        }
        count++
      })
    })
    if (count > 0) {
      if (database !== undefined) {
        database.saveEntries(Array.from(changed.values()))
        OfflineDownloadRuntime.publish(this.runtimeKeyValue)
      } else {
        this.saveDocument({
          schemaVersion: OFFLINE_DOWNLOAD_QUEUE_SCHEMA_VERSION, preferences: document!.preferences,
          entries: document!.entries.concat(added),
        })
      }
    }
    return count
  }

  /** @throws 暂存任务读取或启动状态写入失败时向调用者传播。 */
  startStagedWork(): void {
    const database = this.database()
    if (database !== undefined) {
      const staged = database.stagedEntries()
      if (staged.length === 0) return
      staged.forEach((entry: OfflineDownloadQueueEntry): void => { entry.automatic = true })
      database.saveEntries(staged)
      OfflineDownloadRuntime.publish(this.runtimeKeyValue)
      return
    }
    const document = this.loadDocument()
    let changed = false
    for (const entry of document.entries) {
      if (!entry.pausedByUser && entry.automatic !== true && isOfflineDownloadTaskPending(entry) &&
        entry.status !== OfflineDownloadStatus.DOWNLOADING) {
        entry.automatic = true
        changed = true
      }
    }
    if (changed) this.saveDocument(document)
  }

  /** @throws 恢复期间或队列读取、暂停状态写入失败时向调用者传播。 */
  setTasksPaused(targets: OfflineDownloadTaskId[], paused: boolean): number {
    if (BackupRestoreActivity.isRestoring()) throw new Error('backup_restore_busy')
    const keys = new Set<string>(targets.map(offlineDownloadTaskKey))
    const database = this.database()
    if (database !== undefined) {
      const changed: OfflineDownloadQueueEntry[] = []
      database.entriesForTasks(targets).forEach((entry: OfflineDownloadQueueEntry): void => {
        if (!isOfflineDownloadTaskPending(entry) ||
          (entry.pausedByUser === true) === paused) return
        entry.pausedByUser = paused ? true : undefined
        if (!paused) entry.automatic = true
        entry.updatedAt = Date.now()
        changed.push(entry)
      })
      if (changed.length > 0) {
        database.saveEntries(changed)
        OfflineDownloadRuntime.publish(this.runtimeKeyValue)
        if (paused) {
          for (const entry of changed) {
            OfflineDownloadRuntime.requestChapterPause(this.runtimeKeyValue, entry.comicId, entry.chapterId)
          }
        }
      }
      return changed.length
    }
    const document = this.loadDocument()
    const changed: OfflineDownloadQueueEntry[] = []
    for (const entry of document.entries) {
      if (!keys.has(offlineDownloadTaskKey(entry)) || !isOfflineDownloadTaskPending(entry) ||
        (entry.pausedByUser === true) === paused) continue
      entry.pausedByUser = paused ? true : undefined
      if (!paused) entry.automatic = true
      changed.push(entry)
    }
    if (changed.length > 0) {
      this.saveDocument(document)
      if (paused) {
        for (const entry of changed) {
          OfflineDownloadRuntime.requestChapterPause(this.runtimeKeyValue, entry.comicId, entry.chapterId)
        }
      }
    }
    return changed.length
  }

  /** @throws 恢复期间或队列读取、重试状态写入失败时向调用者传播。 */
  retryTasks(targets: OfflineDownloadTaskId[]): number {
    if (BackupRestoreActivity.isRestoring()) throw new Error('backup_restore_busy')
    const keys = new Set<string>(targets.map(offlineDownloadTaskKey))
    const database = this.database()
    if (database !== undefined) {
      const changed: OfflineDownloadQueueEntry[] = []
      database.entriesForTasks(targets).forEach((entry: OfflineDownloadQueueEntry): void => {
        if (!isOfflineDownloadTaskRetryable(entry) ||
          OfflineDownloadRuntime.isActive(this.runtimeKeyValue, entry.comicId, entry.chapterId)) return
        entry.requestId = newOfflineDownloadRequestId()
        entry.automatic = true
        entry.status = OfflineDownloadStatus.QUEUED
        entry.failureReasonCode = undefined
        entry.updatedAt = Date.now()
        changed.push(entry)
      })
      if (changed.length > 0) {
        database.saveEntries(changed)
        OfflineDownloadRuntime.publish(this.runtimeKeyValue)
      }
      return changed.length
    }
    const document = this.loadDocument()
    let count = 0
    for (const entry of document.entries) {
      if (!keys.has(offlineDownloadTaskKey(entry)) || !isOfflineDownloadTaskRetryable(entry) ||
        OfflineDownloadRuntime.isActive(this.runtimeKeyValue, entry.comicId, entry.chapterId)) continue
      entry.requestId = newOfflineDownloadRequestId()
      entry.automatic = true
      entry.status = OfflineDownloadStatus.QUEUED
      entry.failureReasonCode = undefined
      count += 1
    }
    if (count > 0) this.saveDocument(document)
    return count
  }

  /** @throws 恢复期间或队列取消状态持久化失败时向调用者传播。 */
  async cancelTasks(targets: OfflineDownloadTaskId[]): Promise<number> {
    if (BackupRestoreActivity.isRestoring()) throw new Error('backup_restore_busy')
    const keys = new Set<string>(targets.map(offlineDownloadTaskKey))
    const database = this.database()
    if (database !== undefined) {
      const entries: OfflineDownloadQueueEntry[] = []
      database.entriesForTasks(targets).forEach((entry: OfflineDownloadQueueEntry): void => {
        if (!entry.canceling && entry.status !== OfflineDownloadStatus.DOWNLOADED) entries.push(entry)
      })
      if (entries.length === 0) return 0
      // Commit the whole scope before awaiting any transfer or touching any files.
      for (const entry of entries) entry.canceling = true
      database.saveEntries(entries)
      OfflineDownloadRuntime.publish(this.runtimeKeyValue)
      for (const entry of entries) {
        OfflineDownloadRuntime.requestChapterCancel(this.runtimeKeyValue, entry.comicId, entry.chapterId)
      }
      return await this.finishCanceledTasks(entries)
    }
    const document = this.loadDocument()
    const entries = document.entries.filter((entry: OfflineDownloadQueueEntry): boolean =>
      keys.has(offlineDownloadTaskKey(entry)) && !entry.canceling && entry.status !== OfflineDownloadStatus.DOWNLOADED)
    if (entries.length === 0) return 0
    // Commit the whole scope before awaiting any transfer or touching any files.
    for (const entry of entries) entry.canceling = true
    this.saveDocument(document)
    for (const entry of entries) {
      OfflineDownloadRuntime.requestChapterCancel(this.runtimeKeyValue, entry.comicId, entry.chapterId)
    }
    return await this.finishCanceledTasks(entries)
  }

  /** @throws 取消任务读取或结果写入失败时向调用者传播。 */
  async finishCanceledTasks(entries?: OfflineDownloadQueueEntry[]): Promise<number> {
    const database = this.database()
    if (database !== undefined) {
      const targets = entries ?? database.cancelingEntries()
      if (targets.length === 0) return 0
      return this.finishCanceledEntries(targets)
    }
    const targets = entries ?? this.load().filter((entry: OfflineDownloadQueueEntry): boolean => entry.canceling === true)
    if (targets.length === 0) return 0
    return this.finishCanceledEntries(targets)
  }

  /** 单章文件清理失败会标记为失败；队列读写失败须向调用者传播。
   * @throws 取消结果读取或持久化失败。 */
  private async finishCanceledEntries(entries: OfflineDownloadQueueEntry[]): Promise<number> {
    if (entries.length === 0) return 0
    const removed = new Set<string>()
    const failed = new Set<string>()
    for (const entry of entries) {
      const key = offlineDownloadTaskKey(entry)
      try {
        await OfflineDownloadRuntime.removeChapterDownload(this.runtimeKeyValue, entry.comicId, entry.chapterId,
          async (): Promise<void> => {
            const store = new OfflineDownloadStore(this.filesDir, this.runtimeKeyValue)
            await store.deleteChapterDownload(entry.comicId, entry.chapterId)
          })
        removed.add(key)
      } catch (_error) {
        failed.add(key)
      }
    }
    const database = this.database()
    if (database !== undefined) {
      const failedRows: OfflineDownloadQueueEntry[] = []
      entries.forEach((entry: OfflineDownloadQueueEntry): void => {
        const key = offlineDownloadTaskKey(entry)
        if (removed.has(key)) {
          database.removeEntries([entry])
        } else if (failed.has(key)) {
          const row = database.entry(entry)
          if (row === undefined) return
          row.canceling = undefined
          row.pausedByUser = undefined
          row.status = OfflineDownloadStatus.FAILED
          row.failureReasonCode = 'cancel_cleanup_failed'
          failedRows.push(row)
        }
      })
      if (failedRows.length > 0) database.saveEntries(failedRows)
      OfflineDownloadRuntime.publish(this.runtimeKeyValue)
      return removed.size
    }
    const document = this.loadDocument()
    document.entries = document.entries.filter((entry: OfflineDownloadQueueEntry): boolean => {
      if (!entry.canceling) return true
      const key = offlineDownloadTaskKey(entry)
      if (failed.has(key)) {
        entry.canceling = undefined
        entry.pausedByUser = undefined
        entry.status = OfflineDownloadStatus.FAILED
        entry.failureReasonCode = 'cancel_cleanup_failed'
      }
      return !removed.has(key)
    })
    this.saveDocument(document)
    return removed.size
  }

  /** @throws 队列读取或任务删除失败时向调用者传播。 */
  remove(comicId: ComicId, chapterId: string): void {
    const database = this.database()
    if (database !== undefined) {
      database.removeEntries([{ comicId, chapterId }])
      OfflineDownloadRuntime.publish(this.runtimeKeyValue)
      return
    }
    const document = this.loadDocument()
    const entries = document.entries.filter((item: OfflineDownloadQueueEntry): boolean => {
      return item.comicId !== comicId || item.chapterId !== chapterId
    })
    this.saveDocument({
      schemaVersion: OFFLINE_DOWNLOAD_QUEUE_SCHEMA_VERSION,
      preferences: document.preferences,
      entries,
    })
  }

  /** @throws 队列读取或作品任务删除失败时向调用者传播。 */
  removeComic(comicId: ComicId): number {
    const database = this.database()
    if (database !== undefined) {
      const removedCount = database.removeComicEntries(comicId)
      if (removedCount > 0) OfflineDownloadRuntime.publish(this.runtimeKeyValue)
      return removedCount
    }
    const document = this.loadDocument()
    const entries = document.entries.filter((item: OfflineDownloadQueueEntry): boolean => item.comicId !== comicId)
    const removedCount = document.entries.length - entries.length
    if (removedCount <= 0) {
      return 0
    }
    this.saveDocument({
      schemaVersion: OFFLINE_DOWNLOAD_QUEUE_SCHEMA_VERSION,
      preferences: document.preferences,
      entries,
    })
    return removedCount
  }

  async deleteChapterDownload(comicId: ComicId, chapterId: string): Promise<void> {
    await OfflineDownloadRuntime.removeChapterDownload(this.runtimeKeyValue, comicId, chapterId, async (): Promise<void> => {
      const store = new OfflineDownloadStore(this.filesDir, this.runtimeKeyValue)
      await store.deleteChapterDownload(comicId, chapterId)
      this.remove(comicId, chapterId)
    })
  }

  async deleteComicDownloads(comicId: ComicId): Promise<number> {
    return OfflineDownloadRuntime.removeComicDownloads(this.runtimeKeyValue, comicId, async (): Promise<number> => {
      const store = new OfflineDownloadStore(this.filesDir, this.runtimeKeyValue)
      await store.deleteComicDownloads(comicId)
      return this.removeComic(comicId)
    })
  }

  /** @throws 队列存储失败时向调用方传播，不发布未保存的队列变更。 */
  private persistDocument(document: OfflineDownloadQueueDocument): void {
    const storage = this.database()
    if (storage !== undefined) {
      storage.save(document)
      return
    }
    ensureDirSync(this.queuePath.substring(0, this.queuePath.lastIndexOf('/')))
    writeAppTextFile(this.queuePath, JSON.stringify({
      schemaVersion: OFFLINE_DOWNLOAD_QUEUE_SCHEMA_VERSION,
      preferences: document.preferences === undefined ? normalizePreferences() : normalizePreferences(document.preferences),
      entries: document.entries.map((entry: OfflineDownloadQueueEntry): OfflineDownloadQueueEntry => normalizeEntry(entry)),
    }))
  }

  /** @throws 队列保存失败时向调用方传播，不发布未保存的变更。 */
  private saveDocument(document: OfflineDownloadQueueDocument, comicId?: string): void {
    this.persistDocument(document)
    OfflineDownloadRuntime.publish(this.runtimeKeyValue, comicId)
  }

}
