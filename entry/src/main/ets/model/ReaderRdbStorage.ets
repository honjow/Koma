import { relationalStore } from '@kit.ArkData'
import { taskpool } from '@kit.ArkTS'
import { common } from '@kit.AbilityKit'
import { hiTraceMeter } from '@kit.PerformanceAnalysisKit'
import { chapterStateKey, ReadingProgress } from './ComicModels'
import type { ChapterReadingFlags, ChapterReadingState, ChapterStateLookup, ReaderChapterKey,
  ReaderSessionDocumentSnapshot } from './ReaderSessionStore'
import type { SourceReadHistoryEntry } from './SourceReaderSession'
import type { RemoteReadHistoryEntry } from './RemoteReaderSession'
import type { ReadingSessionRecord } from './ReadingStatistics'
import type { SyncCaptureId, SyncReadingActionCapture, SyncReadingCapture, SyncReadingPositionId,
  SyncReadingSource } from '../deviceSync/DeviceSyncSignals'
import { syncReadingChapterId, syncReadingIdentity } from '../deviceSync/DeviceSyncData'
import { booleanColumn, booleanValue, integerColumn, collectLocalRows, LocalDataReader, usableLocalImage } from './LocalDataRows'
import { appendReaderSessions, orderedReaderSessions, readerChapterStates, readerPositions, readerRemoteHistory, readerRemotePaths,
  RecentPositionKey, readReaderPositions, readRecentReaderPositions,
  readerSessions, readerSourceHistory, readRemoteHistory, remoteHistoryRows, remotePathRows } from './ReaderDataRows'
import { orderedCaptureCount, outboxChunks, ReaderOutboxRows, ReaderCaptureEdits, ReaderTurnEdits, readActionOutbox,
  readOutboxImage, readPositionOutbox } from './ReaderOutboxRows'
import { hasUserDataMigration, openUserDataSnapshotDatabase } from './UserDataDatabase'
import { writeUserRecords } from './UserKeyedRecords'

const OLD_READER_MIGRATION = 'reading-from-json-v1'
const READER_MIGRATION = 'reader-relational-v1'

// Live and startup cursors must agree on the offset of the second page.
export const RECENT_SHELF_PAGE_SIZE: number = 32

interface ReaderSyncOutbox {
  syncPositions?: SyncReadingCapture[]
  syncActions?: SyncReadingActionCapture[]
}

export interface ReaderOutboxRequest {
  positions: boolean
  actions: boolean
  focus?: SyncReadingSource
}

export interface ReaderOutboxChunks {
  positions: string[]
  actions: string[]
}

export interface ReaderSyncImages {
  outbox?: string[]
  chapters?: string[]
  wholeWork?: boolean
}

export interface ReaderSyncInputChunks extends ReaderOutboxChunks {
  images: ReaderSyncImages
  progress: string[]
  chapters: string[]
  history: string[]
}

interface ReaderStorageWorkers {
  readShelfFacts: (ids: string[]) => Promise<ShelfChapterFacts[]>
  readShelfPositions: (ids: string[]) => Promise<ReadingProgress[]>
  readOutbox: (request: ReaderOutboxRequest) => Promise<ReaderOutboxChunks>
  writeChapters: (reading: ReaderSessionDocumentSnapshot, keepActions: boolean, chunks: string[]) => Promise<void>
}

/** Join captures, operations and version records in the same read snapshot.
 * Transfer strings instead of cloning the whole object graph into one UI task.
 * @throws 读取、校验或关闭失败时拒绝这次快照，保留待发记录供重试。 */
@Concurrent
export async function queryReaderOutbox(context: common.Context, request: ReaderOutboxRequest): Promise<ReaderOutboxChunks> {
  const store = await openUserDataSnapshotDatabase(context)
  hiTraceMeter.startTrace('KomaReaderOutboxQuery', 0)
  try {
    const snapshot = await store.createTransaction({ transactionType: relationalStore.TransactionType.DEFERRED })
    try {
      return { positions: request.positions ? outboxChunks(readPositionOutbox(snapshot, request.focus)) : [],
        actions: request.actions ? outboxChunks(readActionOutbox(snapshot, request.focus)) : [] }
    } finally {
      await snapshot.rollback()
    }
  } finally {
    hiTraceMeter.finishTrace('KomaReaderOutboxQuery', 0)
    await store.close()
  }
}

export interface ReaderHistorySnapshot {
  progress: ReadingProgress[]
  sourceHistory: SourceReadHistoryEntry[]
  remoteHistory: RemoteReadHistoryEntry[]
}

/** @throws 快照打开、查询或关闭失败时向历史记录加载流程传播。 */
@Concurrent
async function queryReaderHistory(context: common.UIAbilityContext, positions: boolean,
  sources: boolean, remotes: boolean): Promise<ReaderHistorySnapshot> {
  const store = await openUserDataSnapshotDatabase(context)
  try {
    return {
      progress: positions ? readerPositions.readComplete(store) : [],
      sourceHistory: sources ? readerSourceHistory.readComplete(store) : [],
      remoteHistory: remotes ? readRemoteHistory(store, undefined, true) : [],
    }
  } finally {
    await store.close()
  }
}

/** @throws 历史快照任务失败时向页面加载流程传播。 */
export async function loadReaderHistorySnapshot(context: common.UIAbilityContext, positions: boolean,
  sources: boolean, remotes: boolean): Promise<ReaderHistorySnapshot> {
  return await taskpool.execute(queryReaderHistory, context, positions, sources, remotes) as ReaderHistorySnapshot
}

interface CloudReadingSnapshot {
  progress: ReadingProgress[]
  sourceHistory: SourceReadHistoryEntry[]
  chapters: ChapterReadingState[]
}

/** @throws 读取云同步前置快照失败时中止同步准备。 */
@Concurrent
async function queryCloudReading(context: common.UIAbilityContext, positions: boolean,
  sourceHistory: boolean, chapters: boolean): Promise<CloudReadingSnapshot> {
  // An ArkData cursor can execute SQLite when stepped. The worker owns the
  // read-only connection, cursor iteration, and row conversion.
  const store = await openUserDataSnapshotDatabase(context)
  hiTraceMeter.startTrace('KomaCloudReadReadingSnapshot', 0)
  try {
    return {
      progress: positions ? readerPositions.read(store) : [],
      sourceHistory: sourceHistory ? readerSourceHistory.read(store) : [],
      chapters: chapters ? readerChapterStates.readShared(store) : [],
    }
  } finally {
    hiTraceMeter.finishTrace('KomaCloudReadReadingSnapshot', 0)
    await store.close()
  }
}

/** @throws 云同步快照任务失败时向同步流程传播。 */
export async function loadCloudReadingSnapshot(context: common.UIAbilityContext, positions: boolean,
  sourceHistory: boolean, chapters: boolean): Promise<CloudReadingSnapshot> {
  return await taskpool.execute(queryCloudReading, context, positions, sourceHistory, chapters) as CloudReadingSnapshot
}

function sameSourceWork(comicId: string, source: string, work: string, chapterId?: string): boolean {
  if (!syncReadingIdentity(source, work, chapterId)) return false
  const prefix = source + ':'
  return comicId === (work.startsWith(prefix) ? work : prefix + work)
}

function sharedHistory(row: SourceReadHistoryEntry): boolean {
  return sameSourceWork(row.comicId, row.sourceId, row.mangaId, row.chapterId)
}

function cloudMovedReadingPosition(received: ReadingProgress, before: ReadingProgress | undefined): boolean {
  return received.pageId !== undefined && (before === undefined || received.chapterId !== before.chapterId ||
    received.pageIndex !== before.pageIndex || received.totalPages !== before.totalPages)
}

/** Identity comes from the same staged reading snapshot as the pages. It
 * needs neither catalog hydration nor a cross-library scan during a turn. */
class ReadingScope {
  private readonly validatedWorks = new Set<string>()

  constructor(snapshot: ReaderSessionDocumentSnapshot, turns: ChapterReadingState[] = snapshot.chapters) {
    for (const row of snapshot.sourceHistory) {
      if (sharedHistory(row)) this.validatedWorks.add(row.comicId)
    }
    for (const row of turns) {
      const identity = row.sourceIdentity
      if (identity === undefined || this.validatedWorks.has(row.comicId) ||
        !sameSourceWork(row.comicId, identity.source, identity.work)) continue
      this.validatedWorks.add(row.comicId)
    }
  }

  shares(comicId: string, chapterId: string): boolean {
    // The source/work pair was checked when this snapshot was staged.
    // A different chapter can still be local-only.
    return this.validatedWorks.has(comicId) && syncReadingChapterId(chapterId)
  }
}

export interface ReaderSyncWorkScope {
  comicId: string
  chapterIds: string[]
}

function sameLocalImage(expected: string[], current?: string[]): boolean {
  return current !== undefined && current.length === expected.length &&
    current.every((block: string, i: number): boolean => block === expected[i])
}

/** @throws 任一批次读取失败时拒绝整个输入或复核结果。 */
function visitSyncChapters(scope: ReaderSyncWorkScope[], visit: (batch: ReaderChapterKey[]) => boolean): boolean {
  const batch: ReaderChapterKey[] = []
  for (const work of scope) {
    for (const chapterId of work.chapterIds) {
      batch.push({ comicId: work.comicId, chapterId })
      if (batch.length === 200) {
        if (!visit(batch)) return false
        batch.length = 0
      }
    }
  }
  return batch.length === 0 || visit(batch)
}

/** @throws 不完整的快照不得用作提交凭据。 */
function syncChapterImage(reader: LocalDataReader, scope: ReaderSyncWorkScope[], wholeWork: boolean = false):
  string[] | undefined {
  const blocks: string[] = []
  if (wholeWork && scope.length === 1) {
    const work = scope[0]
    return readerChapterStates.appendWorkImage(reader, work.comicId, work.chapterIds.length, blocks) ? blocks : undefined
  }
  const available = visitSyncChapters(scope, (batch: ReaderChapterKey[]): boolean =>
    readerChapterStates.appendImage(reader, batch, blocks))
  return available ? blocks : undefined
}

// Preserve Array.find on the prior snapshot and the first storage-order
// match in the combined shared/local view, including older duplicate rows.
function firstReadingRows<T>(rows: T[], identity: (row: T) => string): Map<string, T> {
  const result = new Map<string, T>()
  for (const row of rows) {
    const key = identity(row)
    if (!result.has(key)) result.set(key, row)
  }
  return result
}

function chapterIdentity(row: ReaderChapterKey): string {
  return chapterStateKey(row.comicId, row.chapterId)
}

// Sync compares the journal image in request order. A batched query returns
// storage order and each matching row only once, even for repeated keys.
function inSyncOrder<T>(keys: string[], rows: T[], identity: (row: T) => string): T[] {
  if (keys.length < 2 || rows.length === 0) return rows
  const grouped = new Map<string, T[]>()
  for (const row of rows) {
    const key = identity(row)
    const matches = grouped.get(key)
    if (matches === undefined) grouped.set(key, [row])
    else matches.push(row)
  }
  const ordered: T[] = []
  for (const key of keys) {
    const matches = grouped.get(key)
    if (matches !== undefined) {
      for (const row of matches) ordered.push(row)
    }
  }
  return ordered
}

export interface ShelfChapterFacts {
  comicId: string
  storedRows: number
  chapterCount: number
  readCount: number
  reading: boolean
  started: boolean
  latestDate?: number
  resumeChapterId?: string
  resumeChapterTitle?: string
}

/** @throws 旧阅读记录查询或解析失败时向迁移事务传播。 */
async function legacyRows<T>(transaction: relationalStore.Transaction, sql: string, args?: string[]): Promise<T[]> {
  return collectLocalRows(await transaction.querySql(sql, args),
    (row: relationalStore.ResultSet): T => JSON.parse(row.getString(0)) as T)
}

/** @throws 旧阅读记录任一部分读取失败时向迁移事务传播，不能生成不完整快照。 */
async function readPreviousDatabase(transaction: relationalStore.Transaction): Promise<ReaderSessionDocumentSnapshot> {
  const work = 'SELECT payload FROM reading_works WHERE kind = ? ORDER BY rowid'
  const local = 'SELECT payload FROM reading_local_records WHERE kind = ? ORDER BY list_order'
  return {
    progress: await legacyRows<ReadingProgress>(transaction, work, ['progress']),
    sourceHistory: await legacyRows<SourceReadHistoryEntry>(transaction, work, ['source']),
    remoteHistory: await legacyRows<RemoteReadHistoryEntry>(transaction, work, ['remote']),
    chapters: await legacyRows<ChapterReadingState>(transaction, 'SELECT payload FROM reading_chapter_states ORDER BY rowid'),
    readingSessions: await legacyRows<ReadingSessionRecord>(transaction, local, ['session']),
    syncPositions: await legacyRows<SyncReadingCapture>(transaction, local, ['position']),
    syncActions: await legacyRows<SyncReadingActionCapture>(transaction, local, ['action']),
  }
}

/** @throws 迁移标记查询或游标关闭失败时向事务所有者传播。 */
async function hasMarker(transaction: relationalStore.Transaction, name: string): Promise<boolean> {
  const result = await transaction.querySql('SELECT name FROM local_data_migrations WHERE name = ?', [name])
  try {
    return result.goToNextRow()
  } finally {
    result.close()
  }
}

/** @throws 没有发现待发项但游标未读完时，不能推断队列为空。 */
function hasPendingCapture(rows: relationalStore.ResultSet, acknowledged: (row: relationalStore.ResultSet) => boolean): boolean {
  let count = 0
  try {
    while (rows.goToNextRow()) {
      if (!acknowledged(rows)) return true
      count++
    }
    if (count !== rows.rowCount) throw new Error('incomplete_local_rows')
    return false
  } finally {
    rows.close()
  }
}

interface SuwayomiTurn {
  key: string
  page: number
  stamp: number
  turn: number
}

export interface SuwayomiPending {
  comicId: string
  chapterId: string
  revision: string
  page?: number
  pageTime?: number
  // With no pending page, the same nullable clock may fence a posting
  // racing an erase. It never contains a page index or a reading time.
  erasedThrough?: number
  // Only an exact echo of an earlier local turn can bypass the server clock.
  acknowledgedPage?: number
  acknowledgedTime?: number
  // Transient receipt scope. A short page list can still confirm the flags.
  deferPage?: boolean
  read?: boolean
  bookmarked?: boolean
}

// A single row can contain independent edits made during a request. Store
// one 128-bit revision per field in the existing TEXT key. Existing journals
// have one 32-character revision, shared until each field is edited again.
// A bookmark that survived an erase or a progress-only restore can
// still be waiting for its own ACK. Keep only a late-response cutoff,
// never a page or its reading time.
const CLEAR_PENDING_READING = 'UPDATE suwayomi_pending SET page_time = ' +
  'CASE WHEN page_index IS NULL AND bookmarked IS NOT NULL THEN page_time ELSE NULL END, ' +
  'page_index = NULL, is_read = NULL'
const PAGE_REVISION = 'substr(revision,1,32)'
const READ_REVISION = 'substr(revision || revision,33,32)'
const BOOKMARK_REVISION = 'substr(revision || revision || revision,65,32)'

function pendingFieldRevision(revision: string, start: number): string {
  return revision.length === 32 ? revision : revision.slice(start, start + 32)
}

// A bookmark or a page movement does not replace a read command.
// Keep this comparison in the same place as the legacy revision decoder.
export function suwayomiReadRevision(item?: SuwayomiPending): string | undefined {
  return item?.read === undefined ? undefined : pendingFieldRevision(item.revision, 32)
}

let onSuwayomiChange: (() => void) | undefined

export function bindSuwayomiChanges(callback?: () => void): void {
  onSuwayomiChange = callback
}

export function notifySuwayomiChanges(): void {
  onSuwayomiChange?.()
}

export class ReaderRdbStorage {
  private readonly store: relationalStore.RdbStore
  readonly workers?: ReaderStorageWorkers

  constructor(store: relationalStore.RdbStore, workers?: ReaderStorageWorkers) {
    this.store = store
    this.workers = workers
  }

  /** @throws 查询迁移标记失败时向调用者传播。 */
  migrated(reader: LocalDataReader = this.store): boolean {
    return hasUserDataMigration(reader, READER_MIGRATION)
  }

  /** @throws 查询迁移标记失败时向调用者传播。 */
  usesPreviousDatabase(): boolean {
    return hasUserDataMigration(this.store, OLD_READER_MIGRATION)
  }

  /** @throws 创建、迁移、提交或回滚事务失败时向调用者传播。 */
  async migrate(legacy?: ReaderSessionDocumentSnapshot): Promise<void> {
    const transaction = await this.store.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      if (!await hasMarker(transaction, READER_MIGRATION)) {
        // The persisted domain marker has priority even when the old rows are
        // empty. Retained files can contain records the user already removed.
        const snapshot = await hasMarker(transaction, OLD_READER_MIGRATION) ?
          await readPreviousDatabase(transaction) : legacy
        if (snapshot === undefined) throw new Error('reader_migration_source_missing')
        const remote = snapshot.remoteHistory ?? []
        const scope = new ReadingScope(snapshot)
        await readerPositions.importRows(transaction, snapshot.progress,
          (row: ReadingProgress): boolean => scope.shares(row.comicId, row.chapterId))
        await readerSourceHistory.importRows(transaction, snapshot.sourceHistory, sharedHistory)
        await readerRemoteHistory.importRows(transaction, remoteHistoryRows(remote))
        await readerRemotePaths.importRows(transaction, remotePathRows(remote))
        await readerChapterStates.importRows(transaction, snapshot.chapters,
          (row: ChapterReadingState): boolean => scope.shares(row.comicId, row.chapterId))
        await readerSessions.importRows(transaction, orderedReaderSessions(snapshot.readingSessions ?? []))
        await new ReaderOutboxRows(snapshot.syncPositions ?? [], snapshot.syncActions ?? []).importRows(transaction)
        await transaction.execute('INSERT INTO local_data_migrations (name) VALUES (?)', [READER_MIGRATION])
      }
      await transaction.commit()
    } catch (error) {
      await transaction.rollback()
      throw error as Error
    }
  }

  /** @throws 读取同步数据失败时向调用者传播。 */
  readForSync(includeChapters: boolean = true): ReaderSessionDocumentSnapshot {
    const outbox = this.readOutbox()
    return {
      progress: this.readPositions(),
      sourceHistory: this.readSourceHistory(),
      chapters: includeChapters ? readerChapterStates.read(this.store) : [],
      syncPositions: outbox.syncPositions,
      syncActions: outbox.syncActions,
    }
  }

  /** @throws 阅读进度、远程历史或会话读取失败时向调用者传播。 */
  read(includeChapters: boolean = true): ReaderSessionDocumentSnapshot {
    const reading = this.readForSync(includeChapters)
    reading.remoteHistory = this.readRemoteHistory()
    reading.readingSessions = this.readReadingSessions()
    return reading
  }

  /** @throws 读取备份数据失败时向调用者传播，不把失败视为空记录。 */
  readForBackup(reader?: LocalDataReader): ReaderSessionDocumentSnapshot {
    const snapshot: ReaderSessionDocumentSnapshot = reader === undefined ? this.read() : {
      progress: readerPositions.read(reader), sourceHistory: readerSourceHistory.read(reader),
      chapters: readerChapterStates.read(reader), remoteHistory: readRemoteHistory(reader),
      readingSessions: readerSessions.read(reader).map(row => row.session) }
    const db = reader ?? this.store
    if (!snapshot.chapters.some((item): boolean => item.comicId.startsWith('suwayomi:')) ||
      !this.hasUploadTimes(db)) return snapshot
    // Keep both clocks across a restore. Replacing the conflict timestamp
    // with the actual turn would make our own next readback appear newer.
    const turns = new Map<string, SuwayomiTurn>()
    const rows = collectLocalRows(db.querySqlSync(
      'SELECT comic_id, chapter_id, page_index, server_time, turn_time FROM suwayomi_upload_times'),
      (row: relationalStore.ResultSet): SuwayomiTurn => ({
        key: chapterStateKey(row.getString(0), row.getString(1)), page: row.getLong(2),
        stamp: row.getLong(3), turn: row.getLong(4),
      }))
    for (const row of rows) turns.set(row.key, row)
    for (const item of snapshot.chapters) {
      if (!item.position || !item.comicId.startsWith('suwayomi:')) continue
      const turn = turns.get(chapterStateKey(item.comicId, item.chapterId))
      if (!turn || turn.page !== item.position.pageIndex ||
        (turn.stamp !== item.position.updatedAt && turn.turn !== item.position.updatedAt)) continue
      item.position.updatedAt = turn.stamp
      item.suwayomiTurnAt = turn.turn
    }
    return snapshot
  }

  /** @throws 查表失败时中止读取，不能误判为旧库。 */
  private hasUploadTimes(reader: LocalDataReader): boolean {
    return collectLocalRows(reader.querySqlSync(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'suwayomi_upload_times'"),
      (row: relationalStore.ResultSet): string => row.getString(0)).length > 0
  }

  /** @throws 读取阅读进度失败时向调用者传播。 */
  readPositions(comicIds?: string[]): ReadingProgress[] {
    if (comicIds === undefined) return readerPositions.read(this.store)
    return readReaderPositions(this.store, comicIds)
  }

  /** @throws 查询书架进度失败时向调用者传播。 */
  async readShelfPositionsAsync(comicIds: string[], isCurrent: () => boolean): Promise<ReadingProgress[]> {
    const positions: ReadingProgress[] = []
    let worker = this.workers?.readShelfPositions
    for (let index = 0; index < comicIds.length && isCurrent();) {
      // A single small lookup can keep the existing async cursor. For a
      // large shelf, group several 200-ID SQL reads under one worker open.
      if (worker !== undefined && comicIds.length - index > 200) {
        const batch = comicIds.slice(index, index + 1000)
        try {
          positions.push(...await worker(batch))
          index += batch.length
          continue
        } catch (_error) {
          console.warn('[Reader] step=shelf_positions_worker_failed')
          worker = undefined
          continue
        }
      }
      const ids = comicIds.slice(index, index + 200)
      const slots = ids.map((): string => '?').join(', ')
      positions.push(...await readerPositions.readAsync(this.store, 'comic_id IN (' + slots + ')', ids))
      index += ids.length
    }
    return positions
  }

  /** @throws 查询最近进度失败时向调用者传播。 */
  readRecentPositions(limit: number, offset: number, shelfAdditions?: string[]): RecentPositionKey[] {
    return readRecentReaderPositions(this.store, limit, offset, shelfAdditions)
  }

  /** @throws 查询书源历史失败时向调用者传播。 */
  readSourceHistory(comicId?: string | string[]): SourceReadHistoryEntry[] {
    if (Array.isArray(comicId)) return readerSourceHistory.readWorks(this.store, comicId)
    return comicId === undefined ? readerSourceHistory.read(this.store) :
      readerSourceHistory.readComplete(this.store, 'comic_id = ?', [comicId])
  }

  /** @throws 查询远程历史失败时向调用者传播。 */
  readRemoteHistory(comicId?: string | string[]): RemoteReadHistoryEntry[] {
    return readRemoteHistory(this.store, comicId)
  }

  /** @throws 查询不完整时不能把仅有阅读时长的作品当成没有历史。 */
  readSessionWorkIds(ids: string[]): string[] {
    if (ids.length === 0) return []
    const slots = ids.map((): string => '?').join(', ')
    return collectLocalRows(this.store.querySqlSync(
      'SELECT DISTINCT comic_id FROM reader_sessions WHERE comic_id IN (' + slots + ')', ids),
      (row: relationalStore.ResultSet): string => row.getString(0), true)
  }

  /** @throws 查询阅读会话失败时向调用者传播。 */
  readReadingSessions(comicId?: string): ReadingSessionRecord[] {
    const rows = comicId === undefined ? readerSessions.read(this.store) :
      readerSessions.read(this.store, 'comic_id = ?', [comicId])
    return rows.map(record => record.session)
  }

  /** @throws 阅读同步待发送记录读取失败时向调用者传播，不能误判为空。 */
  readOutbox(): ReaderSyncOutbox {
    const syncPositions = this.readPendingPositions()
    const syncActions = this.readPendingActions()
    return {
      syncPositions: syncPositions.length === 0 ? undefined : syncPositions,
      syncActions: syncActions.length === 0 ? undefined : syncActions,
    }
  }

  /** @throws 查询待同步阅读进度失败时向调用者传播。 */
  readPendingPositions(): SyncReadingCapture[] {
    return readPositionOutbox(this.store)
  }

  /** @throws 查询待同步阅读操作失败时向调用者传播。 */
  readPendingActions(): SyncReadingActionCapture[] {
    return readActionOutbox(this.store)
  }

  /** A hint for preparing large receipt indexes only. Never used to drop rows.
   * @throws 查询失败时由调用方保留正常回执核对。 */
  hasOutboxCaptures(offset: number = 0): boolean {
    return collectLocalRows(this.store.querySqlSync('SELECT 1 FROM reader_outbox_positions UNION ALL ' +
      'SELECT 1 FROM reader_outbox_actions LIMIT 1 OFFSET ?', [offset]), (): boolean => true, true).length > 0
  }

  /** @throws 查询或核对回执失败时向调用方传播。 */
  hasPendingPosition(space: string, acknowledged: (capture: SyncReadingPositionId) => boolean): boolean {
    return hasPendingCapture(this.store.querySqlSync(
      'SELECT capture_id, comic_id, chapter_id FROM reader_outbox_positions WHERE space = ?', [space]),
      (row: relationalStore.ResultSet): boolean => acknowledged({
        space, id: row.getString(0), comicId: row.getString(1), chapterId: row.getString(2)
      }))
  }

  /** @throws 查询或核对回执失败时向调用方传播。 */
  hasPendingAction(space: string, acknowledged: (capture: SyncCaptureId) => boolean): boolean {
    return hasPendingCapture(this.store.querySqlSync('SELECT capture_id FROM reader_outbox_actions WHERE space = ?', [space]),
      (row: relationalStore.ResultSet): boolean => acknowledged({ space, id: row.getString(0) }))
  }

  /** Include whole-work removals, across spaces in original capture order.
   * @throws 查询或读取不完整时中止本次捕获，避免遗漏操作间的先后关系。 */
  observedActionIds(source: string, work: string, chapter: string): string[] {
    return collectLocalRows(this.store.querySqlSync(
      'SELECT capture_id FROM reader_outbox_actions WHERE source_id = ? AND source_work_id = ? ' +
      "AND (chapter_id = '' OR chapter_id = ?) ORDER BY list_order",
      [source, work, chapter]), (row: relationalStore.ResultSet): string => row.getString(0), true)
  }

  /** @throws 查询章节阅读状态失败时向调用者传播。 */
  readChapters(comicId?: string, chapterId?: string): ChapterReadingState[] {
    if (comicId === undefined) return readerChapterStates.read(this.store)
    if (chapterId === undefined) return readerChapterStates.read(this.store, 'comic_id = ?', [comicId])
    return readerChapterStates.read(this.store, 'comic_id = ? AND chapter_id = ?', [comicId, chapterId])
  }

  /** Only detail asks for a resume point outside history. Changing a bookmark
   * or read flag must not make an older chapter the last one read.
   * @throws 读取失败时不以第一章覆盖已保存的位置。 */
  lastPositionChapter(comicId: string): string | undefined {
    if (comicId.startsWith('suwayomi:') && this.hasUploadTimes(this.store)) {
      // An offline upload can acquire a later server clock than the actual
      // next chapter. Acknowledge that clock for conflicts, but rank the
      // original turn after removing history. A different page or stamp
      // automatically supersedes the receipt.
      return collectLocalRows(this.store.querySqlSync(
        'SELECT c.chapter_id FROM reader_chapter_states_all c LEFT JOIN suwayomi_upload_times t ' +
        'ON t.comic_id = c.comic_id AND t.chapter_id = c.chapter_id AND t.page_index = c.page_index ' +
        'AND t.server_time = c.saved_at WHERE c.comic_id = ? AND c.has_position = 1 ' +
        'ORDER BY coalesce(t.turn_time,c.saved_at) DESC, c.storage_order DESC LIMIT 1', [comicId]),
        (row: relationalStore.ResultSet): string => row.getString(0), true)[0]
    }
    return collectLocalRows(this.store.querySqlSync(
      'SELECT chapter_id FROM reader_chapter_states_all WHERE comic_id = ? AND has_position = 1 ' +
      'ORDER BY saved_at DESC, storage_order DESC LIMIT 1', [comicId]),
      (row: relationalStore.ResultSet): string => row.getString(0), true)[0]
  }

  /** @throws 阅读状态查询失败时不把尚未核对的章节记为未读。 */
  readUpdateChapterStates(keys: ChapterStateLookup[]): ChapterReadingState[] {
    return readerChapterStates.readSelected(this.store, keys)
  }

  /** @throws 查询或关闭游标失败时向调用者传播。 */
  readChapterDisplayFlags(comicId: string, positions: Map<string, boolean>): Map<string, ChapterReadingFlags> {
    // Match the ordered merge in readChapters, without materializing saved positions.
    // NULL means no saved position. The first page and a later page count
    // differently for the shelf's started and reading filters.
    const rows = this.store.querySqlSync('SELECT chapter_id, is_read, bookmarked, ' +
      'CASE WHEN has_position = 1 THEN CASE WHEN total_pages > 0 AND page_index > 0 THEN 1 ELSE 0 END END ' +
      'FROM reader_chapter_states_all ' +
      'WHERE comic_id = ? ORDER BY storage_order, comic_id', [comicId])
    const flags = new Map<string, ChapterReadingFlags>()
    try {
      while (rows.goToNextRow()) {
        const id = rows.getString(0)
        flags.set(id, { isRead: booleanColumn(rows, 1) === true, bookmarked: booleanColumn(rows, 2) })
        const advanced = booleanColumn(rows, 3)
        if (advanced !== undefined) positions.set(id, advanced)
        else if (positions.size > 0) positions.delete(id)
      }
    } finally {
      rows.close()
    }
    return flags
  }

  /** Return one display record per work in the selected shelf. Use the merged
   * work flag so a cloud catalog counts even before local chapter rows arrive. */
  /** @throws 查询书架章节状态失败时向调用者传播。 */
  readShelfChapterFacts(comicIds: string[]): ShelfChapterFacts[] {
    const facts: ShelfChapterFacts[] = []
    for (let index = 0; index < comicIds.length; index += 200) {
      const ids = comicIds.slice(index, index + 200)
      const rows = this.store.querySqlSync(this.shelfFactsQuery(ids.length), ids)
      facts.push(...this.collectShelfFacts(rows))
    }
    return facts
  }

  /** @throws 查询书架章节状态失败时向调用者传播。 */
  async readShelfChapterFactsAsync(comicIds: string[], isCurrent: () => boolean): Promise<ShelfChapterFacts[]> {
    const facts: ShelfChapterFacts[] = []
    for (let index = 0; index < comicIds.length && isCurrent(); index += 200) {
      const ids = comicIds.slice(index, index + 200)
      // ArkData's async query returns a cursor. Its first read can still run
      // SQLite on the caller, so consume it entirely on the live store's worker.
      const batch = this.workers === undefined ?
        this.collectShelfFacts(await this.store.querySql(this.shelfFactsQuery(ids.length), ids)) :
        await this.workers.readShelfFacts(ids)
      facts.push(...batch)
    }
    return facts
  }

  private shelfFactsQuery(count: number): string {
    const wanted = new Array<string>(count).fill('(?)').join(', ')
    // Resolve shared scope once per work. Keep local occurrences for the
    // stored row count/date, but merge chapter IDs before looking up states.
    // An empty shared catalog is authoritative even with local chapters.
    return 'WITH wanted(comic_id) AS (VALUES ' + wanted + '), ' +
      'scope AS (SELECT w.comic_id, COUNT(*) AS copies, COALESCE((SELECT has_shared_chapters FROM shelf_works_all ' +
      'WHERE comic_id = w.comic_id), 0) AS shared FROM wanted w GROUP BY w.comic_id), ' +
      'entries AS (SELECT c.comic_id, c.chapter_id, c.date_upload, w.copies AS stored, w.shared = 0 AS counted ' +
      'FROM scope w JOIN shelf_chapters c ON c.comic_id = w.comic_id UNION ALL ' +
      'SELECT comic_id, chapter_id, NULL, 0, 1 FROM shelf_shared_chapters_all ' +
      'WHERE comic_id IN (SELECT comic_id FROM scope WHERE shared = 1)), ' +
      'chapters AS (SELECT comic_id, chapter_id, MAX(date_upload) AS latest, SUM(stored) AS records, ' +
      'MAX(counted) AS counted FROM entries GROUP BY comic_id, chapter_id), ' +
      'states AS (SELECT k.comic_id, k.latest, k.records, k.counted, ' +
      'CASE WHEN COALESCE(l.rowid, -1) >= COALESCE(r.rowid, -1) THEN l.is_read ELSE r.is_read END AS is_read, ' +
      'CASE WHEN COALESCE(l.rowid, -1) >= COALESCE(r.rowid, -1) THEN l.has_position ELSE r.has_position END AS has_position, ' +
      'CASE WHEN COALESCE(l.rowid, -1) >= COALESCE(r.rowid, -1) THEN l.total_pages ELSE r.total_pages END AS total_pages, ' +
      'CASE WHEN COALESCE(l.rowid, -1) >= COALESCE(r.rowid, -1) THEN l.page_index ELSE r.page_index END AS page_index ' +
      'FROM chapters k LEFT JOIN reader_chapter_states r ON r.comic_id = k.comic_id AND r.chapter_id = k.chapter_id ' +
      'LEFT JOIN reader_chapter_states_local l ON l.comic_id = k.comic_id AND l.chapter_id = k.chapter_id), ' +
      'counts AS (SELECT comic_id, SUM(records) AS records, MAX(latest) AS latest, SUM(counted) AS chapters, ' +
      'SUM(CASE WHEN counted AND is_read = 1 THEN 1 ELSE 0 END) AS read_count, ' +
      'MAX(CASE WHEN counted AND (is_read = 1 OR (has_position = 1 AND total_pages > 0 AND page_index > 0)) ' +
      'THEN 1 ELSE 0 END) AS reading, ' +
      'MAX(CASE WHEN records > 0 AND (is_read = 1 OR has_position = 1) THEN 1 ELSE 0 END) AS started ' +
      'FROM states GROUP BY comic_id), ' +
      'resume AS (SELECT w.comic_id, CASE WHEN COALESCE(l.rowid, -1) >= COALESCE(p.rowid, -1) ' +
      'THEN l.chapter_id ELSE p.chapter_id END AS chapter_id FROM wanted w ' +
      'LEFT JOIN reader_current_positions p ON p.comic_id = w.comic_id ' +
      'LEFT JOIN reader_current_positions_local l ON l.comic_id = w.comic_id) ' +
      'SELECT w.comic_id, COALESCE(c.records, 0), COALESCE(c.chapters, 0), COALESCE(c.read_count, 0), ' +
      'COALESCE(c.reading, 0), COALESCE(c.started, 0), c.latest, p.chapter_id, ' +
      '(SELECT title FROM shelf_chapters ch WHERE ch.comic_id = w.comic_id AND ch.chapter_id = p.chapter_id ' +
      'ORDER BY +ch.list_order, ch.rowid LIMIT 1) FROM wanted w ' +
      'LEFT JOIN counts c ON c.comic_id = w.comic_id ' +
      'LEFT JOIN resume p ON p.comic_id = w.comic_id'
  }

  /** @throws 读取或关闭游标失败时向调用者传播。 */
  private collectShelfFacts(rows: relationalStore.ResultSet): ShelfChapterFacts[] {
    return collectLocalRows(rows, (r: relationalStore.ResultSet): ShelfChapterFacts => ({
      comicId: r.getString(0), storedRows: r.getLong(1), chapterCount: r.getLong(2), readCount: r.getLong(3),
      reading: r.getLong(4) === 1, started: r.getLong(5) === 1, latestDate: r.isColumnNull(6) ? undefined : r.getLong(6),
      resumeChapterId: r.isColumnNull(7) ? undefined : r.getString(7),
      resumeChapterTitle: r.isColumnNull(8) ? undefined : r.getString(8),
    }))
  }

  /** At most 200 IDs per batch. An old chapter can lack either source
   * field, so NULL must be handled separately from the tuple comparison.
   * @throws 任一批结果不完整时不得移除用于恢复章节来源的历史。 */
  readHistoryChapters(ids: string[], stable: Map<string, SourceReadHistoryEntry>): ChapterReadingState[] {
    const args = ids.slice()
    let filter = 'comic_id IN (' + ids.map((): string => '?').join(', ') + ')'
    const checked = ids.filter((id: string): boolean => stable.has(id))
    if (checked.length > 0) {
      filter += ' AND (source_id IS NULL OR source_work_id IS NULL OR ' +
        '(comic_id, source_id, source_work_id) NOT IN (VALUES ' + checked.map((): string => '(?, ?, ?)').join(', ') + '))'
      for (const id of checked) {
        const source = stable.get(id) as SourceReadHistoryEntry
        args.push(id, source.sourceId, source.mangaId)
      }
    }
    return inSyncOrder(ids, readerChapterStates.readComplete(this.store, filter, args),
      (row: ChapterReadingState): string => row.comicId)
  }

  // 旧记录可仅在部分章节保留来源。同一作品按原存储顺序取首个通过校验的来源，
  // 不为一次书签、删除历史或设置修改还原每章的进度和标记。
  /** @throws 章节来源读取不完整时不能将缺失当成本地作品。 */
  readChapterSources(comicIds: string[]): Map<string, SyncReadingSource> {
    const result = new Map<string, SyncReadingSource>()
    for (let index = 0; index < comicIds.length; index += 200) {
      const ids = comicIds.slice(index, index + 200)
      const slots = ids.map((): string => '?').join(', ')
      const rows = this.store.querySqlSync('SELECT comic_id, source_id, source_work_id FROM reader_chapter_states_all ' +
        'WHERE comic_id IN (' + slots + ') AND source_id IS NOT NULL ORDER BY storage_order, comic_id', ids)
      let scanned = 0
      let missing = ids.length
      try {
        while (rows.goToNextRow()) {
          scanned++
          const id = rows.getString(0)
          if (result.has(id)) continue
          const source = rows.getString(1)
          const work = rows.getString(2)
          if (!sameSourceWork(id, source, work)) continue
          result.set(id, { source, work })
          missing--
          if (missing === 0) break
        }
        if (missing > 0 && scanned !== rows.rowCount) throw new Error('incomplete_local_rows')
      } finally {
        rows.close()
      }
    }
    return result
  }

  /** @throws 读取目录关联的阅读数据失败时向调用者传播。 */
  readCatalogLinkReading(comicIds: string[]): ReaderSessionDocumentSnapshot {
    const reading: ReaderSessionDocumentSnapshot = { progress: [], chapters: [], sourceHistory: [] }
    for (const id of comicIds) {
      reading.progress.push(...readerPositions.read(this.store, 'comic_id = ?', [id]))
      reading.sourceHistory.push(...readerSourceHistory.read(this.store, 'comic_id = ?', [id]))
      for (const row of readerChapterStates.read(this.store, 'comic_id = ?', [id])) reading.chapters.push(row)
    }
    return reading
  }

  /** @throws 迁移目录关联的阅读数据失败时向事务所有者传播。 */
  async stageCatalogLink(transaction: relationalStore.Transaction, comicIds: string[],
    reading: ReaderSessionDocumentSnapshot): Promise<void> {
    const scope = new ReadingScope(reading)
    for (const id of comicIds) {
      const sharedPosition = await readerPositions.sharedChapterIds(transaction, id)
      const sharedChapters = await readerChapterStates.sharedChapterIds(transaction, id)
      await readerPositions.replaceWork(transaction, id,
        reading.progress.filter((row: ReadingProgress): boolean => row.comicId === id),
        (row: ReadingProgress): boolean => scope.shares(id, row.chapterId) || sharedPosition.has(row.chapterId))
      await readerSourceHistory.replaceWork(transaction, id,
        reading.sourceHistory.filter((row: SourceReadHistoryEntry): boolean => row.comicId === id), sharedHistory)
      await readerChapterStates.replaceWork(transaction, id,
        reading.chapters.filter((row: ChapterReadingState): boolean => row.comicId === id),
        (row: ChapterReadingState): boolean => scope.shares(id, row.chapterId) || sharedChapters.has(row.chapterId))
    }
  }

  /** A single incoming chapter may still have thousands of local captures.
   * Only probe the first window. A full count defeats the small edit path.
   * @throws 检查失败时不开始本轮同步提交。 */
  largeSyncInput(scope: ReaderSyncWorkScope[]): boolean {
    let size = scope.length
    for (const work of scope) {
      size += work.chapterIds.length
      if (size > 128) return true
    }
    return this.hasOutboxCaptures(128)
  }

  /** @throws 查询、校验或结束读事务失败时不允许使用本次草稿。 */
  async syncInputChunks(scope: ReaderSyncWorkScope[]): Promise<ReaderSyncInputChunks> {
    const snapshot = await this.store.createTransaction({ transactionType: relationalStore.TransactionType.DEFERRED })
    try {
      const input = this.readSyncEdits(scope, snapshot)
      const largeQueue = (input.syncPositions?.length ?? 0) + (input.syncActions?.length ?? 0) > 128
      const outbox = largeQueue ? readOutboxImage(snapshot, input) : undefined
      const images: ReaderSyncImages = { outbox: usableLocalImage(outbox) ? outbox : undefined }
      // A dense single-work import can avoid thousands of bound IDs on the
      // committing thread. Prove the entire work fits in this same snapshot
      // first. Extra rows, including local/shared duplicates, use the normal
      // scoped comparison. A later insertion cannot match a capped prefix.
      const count = input.chapters.length
      if (count >= 800 && scope.length === 1 && scope[0].chapterIds.length === count &&
        new Set(scope[0].chapterIds).size === count) {
        const work = syncChapterImage(snapshot, scope, true)
        if (usableLocalImage(work, count)) {
          images.wholeWork = true
          images.chapters = work
        }
      }
      if (count > 128 && images.chapters === undefined) {
        const chapters = syncChapterImage(snapshot, scope)
        if (usableLocalImage(chapters)) images.chapters = chapters
      }
      return { images,
        progress: outboxChunks(input.progress), chapters: outboxChunks(input.chapters),
        history: outboxChunks(input.sourceHistory), positions: outboxChunks(input.syncPositions ?? []),
        actions: outboxChunks(input.syncActions ?? []) }
    } finally {
      await snapshot.rollback()
    }
  }

  /** WebDAV receipts only touch the works and chapters mentioned by remote edits.
   * Remote server history and local reading statistics have separate owners.
   * @throws 读取同步变更失败时向调用者传播。 */
  readSyncEdits(scope: ReaderSyncWorkScope[], reader: LocalDataReader = this.store): ReaderSessionDocumentSnapshot {
    const reading = this.readSyncWorks(scope, reader)
    reading.syncPositions = readPositionOutbox(reader)
    reading.syncActions = readActionOutbox(reader)
    return reading
  }

  /** The same logical comparison still decides any physical mismatch. Replaced
   * rows with identical content must not cause a spurious sync conflict.
   * @throws 复核时读取失败不得发布回执。 */
  syncInputCurrent(scope: ReaderSyncWorkScope[], before: ReaderSessionDocumentSnapshot, images?: ReaderSyncImages): boolean {
    if (images === undefined) return JSON.stringify(this.readSyncEdits(scope)) === JSON.stringify(before)
    const skipChapters = images.chapters !== undefined &&
      sameLocalImage(images.chapters, syncChapterImage(this.store, scope, images.wholeWork))
    const current = this.readSyncWorks(scope, this.store, skipChapters)
    if (JSON.stringify(current.progress) !== JSON.stringify(before.progress) ||
      JSON.stringify(current.sourceHistory) !== JSON.stringify(before.sourceHistory) ||
      (!skipChapters && JSON.stringify(current.chapters) !== JSON.stringify(before.chapters))) return false
    if (images.outbox !== undefined && sameLocalImage(images.outbox, readOutboxImage(this.store, before))) return true
    return JSON.stringify(readPositionOutbox(this.store)) === JSON.stringify(before.syncPositions) &&
      JSON.stringify(readActionOutbox(this.store)) === JSON.stringify(before.syncActions)
  }

  /** @throws 查询指定阅读范围失败时中止提交。 */
  private readSyncWorks(scope: ReaderSyncWorkScope[], reader: LocalDataReader,
    checkedChapters: boolean = false): ReaderSessionDocumentSnapshot {
    const ids = scope.map((work: ReaderSyncWorkScope): string => work.comicId)
    const unique = Array.from(new Set(ids))
    const reading: ReaderSessionDocumentSnapshot = {
      progress: inSyncOrder(ids, readerPositions.readWorks(reader, unique), (row: ReadingProgress): string => row.comicId),
      chapters: [],
      sourceHistory: inSyncOrder(ids, readerSourceHistory.readWorks(reader, unique),
        (row: SourceReadHistoryEntry): string => row.comicId),
    }
    if (checkedChapters) return reading
    visitSyncChapters(scope, (batch: ReaderChapterKey[]): boolean => {
      const rows = readerChapterStates.readSelected(reader, batch)
      reading.chapters.push(...inSyncOrder<ChapterReadingState>(batch.map(chapterIdentity), rows, chapterIdentity))
      return true
    })
    return reading
  }

  /** @throws 云端阅读记录合并事务失败时向同步流程传播。 */
  applyCloudReading(scope: ReaderSyncWorkScope[], before: ReaderSessionDocumentSnapshot): ReaderSessionDocumentSnapshot {
    const reading: ReaderSessionDocumentSnapshot = { progress: [], chapters: [], sourceHistory: [] }
    const local = new ReadingScope(before)
    const progress = firstReadingRows(before.progress, (row: ReadingProgress): string => row.comicId)
    const histories = firstReadingRows(before.sourceHistory, (row: SourceReadHistoryEntry): string => row.comicId)
    const priorChapters = firstReadingRows<ChapterReadingState>(before.chapters, chapterIdentity)
    writeUserRecords(this.store, (): void => {
      // ArkData emits one set per work. End a batch at any repeated work
      // so a subsequent occurrence still sees writes from the first.
      for (let start = 0; start < scope.length;) {
        const ids = new Set<string>()
        let end = start
        while (end < scope.length && ids.size < 200 && !ids.has(scope[end].comicId)) {
          ids.add(scope[end++].comicId)
        }
        const works = Array.from(ids)
        const positions = firstReadingRows(readerPositions.readWorks(this.store, works),
          (row: ReadingProgress): string => row.comicId)
        const historyRows = firstReadingRows(readerSourceHistory.readWorks(this.store, works),
          (row: SourceReadHistoryEntry): string => row.comicId)
        const selected: ReaderSyncWorkScope[] = []
        for (let index = start; index < end; index++) {
          const work = scope[index]
          const id = work.comicId
          const recent = positions.get(id)
          const old = progress.get(id)
          let history = historyRows.get(id)
          const retained = recent !== undefined && old !== undefined && old.updatedAt >= recent.updatedAt &&
            (old.chapterId !== recent.chapterId || old.pageIndex !== recent.pageIndex)
          if (retained) {
            this.putPosition(old, local)
            const priorHistory = histories.get(id)
            // The page conflict only decides the position. An absent history
            // row is already deleted, so retaining the page cannot restore it.
            if (history !== undefined && priorHistory !== undefined) {
              readerSourceHistory.put(this.store, priorHistory, sharedHistory(priorHistory))
              history = priorHistory
            }
            reading.progress.push(old)
          } else {
            if (recent !== undefined) {
              // ArkData updates the portable position and leaves the local page ID
              // in the row. It belongs to the previous position on this device.
              if (cloudMovedReadingPosition(recent, old)) {
                this.store.executeSync('UPDATE reader_current_positions SET page_id = NULL WHERE comic_id = ?', [id])
                recent.pageId = undefined
              }
              reading.progress.push(recent)
            }
          }
          if (history !== undefined) reading.sourceHistory.push(history)
          const chapters = new Set(work.chapterIds)
          if (recent !== undefined) chapters.add(recent.chapterId)
          if (old !== undefined && retained) chapters.add(old.chapterId)
          selected.push({ comicId: id, chapterIds: Array.from(chapters) })
        }
        visitSyncChapters(selected, (keys: ReaderChapterKey[]): boolean => {
          this.mergeCloudChapters(keys, priorChapters, local, reading.chapters)
          return true
        })
        start = end
      }
    })
    return reading
  }

  /** @throws 读取或修正任一章节失败时回滚本轮全部变更。 */
  private mergeCloudChapters(keys: ReaderChapterKey[], priorChapters: Map<string, ChapterReadingState>,
    local: ReadingScope, received: ChapterReadingState[]): void {
    const states = firstReadingRows<ChapterReadingState>(readerChapterStates.readSelected(this.store, keys), chapterIdentity)
    for (const key of keys) {
      const identity = chapterIdentity(key)
      const row = states.get(identity)
      if (row === undefined) continue
      const prior = priorChapters.get(identity)
      if (row.position !== undefined && prior?.position !== undefined &&
        prior.position.updatedAt >= row.position.updatedAt && prior.position.pageIndex !== row.position.pageIndex) {
        row.position = prior.position
        this.putChapter(row, local)
      } else if (row.position !== undefined && cloudMovedReadingPosition(row.position, prior?.position)) {
        this.store.executeSync('UPDATE reader_chapter_states SET page_id = NULL WHERE comic_id = ? AND chapter_id = ?',
          [key.comicId, key.chapterId])
        row.position.pageId = undefined
      }
      received.push(row)
    }
  }

  /** @throws 阅读记录同步事务失败时向提交或恢复流程传播。 */
  writeSyncEdits(scope: ReaderSyncWorkScope[], reading: ReaderSessionDocumentSnapshot,
    verifiedBefore?: ReaderSessionDocumentSnapshot): void {
    writeUserRecords(this.store, (): void => {
      const share = new ReadingScope(reading)
      const progress = new Map<string, ReadingProgress>()
      const history = new Map<string, SourceReadHistoryEntry>()
      const chapters = new Map<string, Map<string, ChapterReadingState>>()
      for (const row of reading.progress) progress.set(row.comicId, row)
      for (const row of reading.sourceHistory) history.set(row.comicId, row)
      for (const row of reading.chapters) {
        let work = chapters.get(row.comicId)
        if (work === undefined) {
          work = new Map<string, ChapterReadingState>()
          chapters.set(row.comicId, work)
        }
        work.set(row.chapterId, row)
      }
      // Positions and history have independent row orders. Chapters below
      // still alternate inserts and removals in the order of the journal.
      const works = scope.map((work: ReaderSyncWorkScope): string => work.comicId)
      readerPositions.writeWorks(this.store, works, progress,
        (row: ReadingProgress): boolean => this.sharesPosition(row, share))
      readerSourceHistory.writeWorks(this.store, works, history, sharedHistory)
      const pending: ChapterReadingState[] = []
      for (const work of scope) {
        // Preserve the order between deletes and inserts. Reusing a freed
        // rowid affects the merged journal order during crash recovery.
        const selected = chapters.get(work.comicId)
        const ids = work.chapterIds
        for (let i = 0; i < ids.length;) {
          const chapter = selected?.get(ids[i])
          if (chapter !== undefined) {
            pending.push(chapter)
            i++
            continue
          }
          this.putSelectedChapters(pending, share)
          pending.length = 0
          const start = i
          if (selected === undefined) {
            i = ids.length
          } else {
            i++
            while (i < ids.length && !selected.has(ids[i])) i++
          }
          readerChapterStates.removeSelected(this.store, work.comicId, ids, start, i)
        }
      }
      this.putSelectedChapters(pending, share)
      // Only a live commit rechecked the exact input in this turn. Recovery
      // still replaces both sides from the journal, including an empty queue.
      if (verifiedBefore !== undefined && ReaderOutboxRows.pruneAfterCheck(this.store, verifiedBefore, reading)) return
      new ReaderOutboxRows(reading.syncPositions ?? [], reading.syncActions ?? []).replace(this.store)
    })
  }

  /** @throws 路径和历史记录一起提交，失败时调用者保留原内存记录 */
  saveRemoteHistoryEntry(comicId: string, entry?: RemoteReadHistoryEntry): void {
    writeUserRecords(this.store, (): void => {
      this.putRemoteHistory(comicId, entry)
    })
  }

  /** @throws 定位或路径写入失败须由调用方回滚整个阅读事务。 */
  private putRemoteHistory(comicId: string, entry?: RemoteReadHistoryEntry): void {
    if (entry === undefined) readerRemoteHistory.remove(this.store, [comicId])
    else readerRemoteHistory.put(this.store, remoteHistoryRows([entry])[0])
    readerRemotePaths.replace(this.store, remotePathRows(entry === undefined ? [] : [entry]), 'comic_id', comicId)
  }

  /** @throws 删除事务失败时调用者不得标记记录已移除 */
  removeSourceHistoryEntry(comicId: string): void {
    writeUserRecords(this.store, (): void => { readerSourceHistory.remove(this.store, [comicId]) })
  }

  /** @throws 阅读位置删除事务失败时向调用方传播。 */
  removeCurrentPosition(comicId: string): void {
    writeUserRecords(this.store, (): void => { readerPositions.remove(this.store, [comicId]) })
  }

  // Local delivery journal only. Like the category alias table it is created on
  // first use, so an unused provider never migrates a library or joins cloud sync.
  /** @throws 未能准备待发记录时中止本次读取或写入事务。 */
  private ensureSuwayomiJournal(): void {
    this.store.executeSync('CREATE TABLE IF NOT EXISTS suwayomi_pending (server_id TEXT NOT NULL, ' +
      'comic_id TEXT NOT NULL, chapter_id TEXT NOT NULL, revision TEXT NOT NULL, page_index INTEGER, ' +
      'page_time INTEGER, is_read INTEGER, bookmarked INTEGER, PRIMARY KEY (server_id, comic_id, chapter_id))')
    // This small companion to the outbox only holds overlapping turns. It
    // needs to survive process death, without upgrading an existing outbox.
    this.store.executeSync('CREATE TABLE IF NOT EXISTS suwayomi_page_receipts (comic_id TEXT NOT NULL, ' +
      'chapter_id TEXT NOT NULL, page_index INTEGER NOT NULL, page_time INTEGER NOT NULL, PRIMARY KEY (comic_id, chapter_id))')
    this.store.executeSync('CREATE TABLE IF NOT EXISTS suwayomi_upload_times (comic_id TEXT NOT NULL, ' +
      'chapter_id TEXT NOT NULL, page_index INTEGER NOT NULL, server_time INTEGER NOT NULL, turn_time INTEGER NOT NULL, ' +
      'PRIMARY KEY (comic_id, chapter_id))')
  }

  // A server-shelf or update-list command is also an explicit local edit.
  // It supersedes a queued read flag, but never a page turn or a bookmark.
  // Write it before the POST so a lost reply cannot resurrect the old flag.
  /** @throws 无法暂存时中止本批，不对远端做部分写入。 */
  queueSuwayomiRead(server: string, comicId: string, keys: string[], read: boolean): void {
    this.ensureSuwayomiJournal()
    writeUserRecords(this.store, (): void => {
      for (const chapterId of keys) {
        this.store.executeSync('INSERT INTO suwayomi_pending (server_id, comic_id, chapter_id, revision, is_read) ' +
          'VALUES (?, ?, ?, hex(randomblob(48)), ?) ON CONFLICT(server_id, comic_id, chapter_id) DO UPDATE SET ' +
          'revision = ' + PAGE_REVISION + ' || substr(excluded.revision,33,32) || ' + BOOKMARK_REVISION +
          ', is_read = excluded.is_read', [server, comicId, chapterId, read ? 1 : 0])
      }
    })
  }

  // Save only changes made here. In particular a bookmark must not resend a
  // stale position or read flag from another client. NULL means unchanged.
  /** @throws 无法比较或暂存改动时与本机阅读事务一起回滚。 */
  private stageSuwayomi(rows: ChapterReadingState[]): boolean {
    const affected = rows.filter((row: ChapterReadingState): boolean => row.comicId.startsWith('suwayomi:'))
    if (!affected.length) return false
    const before = firstReadingRows<ChapterReadingState>(readerChapterStates.readSelected(this.store, affected), chapterIdentity)
    let changed = false
    for (const row of affected) {
      const match = /^suwayomi:(suwayomi-[^:]+):manga:[1-9]\d*$/.exec(row.comicId)
      if (!match || !row.chapterId.startsWith('suwayomi:' + match[1] + ':chapter:')) continue
      const previous = before.get(chapterStateKey(row.comicId, row.chapterId))
      const position = row.position
      const moved = position !== undefined && previous?.position?.pageIndex !== position.pageIndex
      const read = (previous?.isRead === true) === row.isRead ? undefined : row.isRead
      const bookmark = (previous?.bookmarked === true) === (row.bookmarked === true) ? undefined : row.bookmarked === true
      if (!moved && read === undefined && bookmark === undefined) continue
      if (!changed) this.ensureSuwayomiJournal()
      changed = true
      // editedChapterState deliberately keeps the original reading time
      // when marking unread. Move its existing receipt along with that reset.
      const reset = moved && !row.isRead && position?.pageIndex === 0 && position.pageId === undefined &&
        position.updatedAt === previous?.position?.updatedAt
      if (reset) {
        this.store.executeSync('UPDATE suwayomi_upload_times SET page_index = 0 WHERE comic_id = ? AND chapter_id = ? ' +
          'AND server_time = ? AND page_index = ?',
          [row.comicId, row.chapterId, position!.updatedAt, previous!.position!.pageIndex])
      } else if (moved) {
        this.store.executeSync('DELETE FROM suwayomi_upload_times WHERE comic_id = ? AND chapter_id = ?',
          [row.comicId, row.chapterId])
      }
      this.store.executeSync('INSERT INTO suwayomi_pending (server_id, comic_id, chapter_id, revision, ' +
        'page_index, page_time, is_read, bookmarked) VALUES (?, ?, ?, hex(randomblob(48)), ?, ?, ?, ?) ' +
        'ON CONFLICT(server_id, comic_id, chapter_id) DO UPDATE SET revision = ' +
        'CASE WHEN excluded.page_index IS NULL THEN ' + PAGE_REVISION + ' ELSE substr(excluded.revision,1,32) END || ' +
        'CASE WHEN excluded.is_read IS NULL THEN ' + READ_REVISION + ' ELSE substr(excluded.revision,33,32) END || ' +
        'CASE WHEN excluded.bookmarked IS NULL THEN ' + BOOKMARK_REVISION + ' ELSE substr(excluded.revision,65,32) END, ' +
        'page_index = coalesce(excluded.page_index, page_index), page_time = coalesce(excluded.page_time, page_time), ' +
        'is_read = coalesce(excluded.is_read, is_read), bookmarked = coalesce(excluded.bookmarked, bookmarked)',
        [match[1], row.comicId, row.chapterId, moved ? position!.pageIndex : null,
          // Explicitly resetting a partly read chapter moves to page zero
          // even if it was already marked unread. Keep the history time
          // unchanged, but compare the reset at the time it was requested.
          moved ? (reset || read === false ? row.updatedAt : position!.updatedAt) : null,
          booleanValue(read), booleanValue(bookmark)])
    }
    return changed
  }

  /** @throws 待发记录不可读时阻止服务端状态覆盖本机改动。 */
  pendingSuwayomi(server: string, comicId?: string): SuwayomiPending[] {
    this.ensureSuwayomiJournal()
    return collectLocalRows(this.store.querySqlSync(
      'SELECT p.comic_id, p.chapter_id, p.revision, p.page_index, p.page_time, p.is_read, p.bookmarked, ' +
      'r.page_index, r.page_time FROM suwayomi_pending p LEFT JOIN suwayomi_page_receipts r ' +
      'ON r.comic_id = p.comic_id AND r.chapter_id = p.chapter_id ' +
      'WHERE p.server_id = ?' + (comicId === undefined ? '' : ' AND p.comic_id = ?'),
      comicId === undefined ? [server] : [server, comicId]),
      (row: relationalStore.ResultSet): SuwayomiPending => ({
        comicId: row.getString(0), chapterId: row.getString(1), revision: row.getString(2),
        page: integerColumn(row, 3), pageTime: row.isColumnNull(3) ? undefined : integerColumn(row, 4),
        erasedThrough: row.isColumnNull(3) ? integerColumn(row, 4) : undefined, read: booleanColumn(row, 5),
        bookmarked: booleanColumn(row, 6), acknowledgedPage: integerColumn(row, 7), acknowledgedTime: integerColumn(row, 8),
      }))
  }

  // Only a retained bookmark can trigger an unsolicited read after an
  // erase. Until that bookmark is settled, remember the *end* of a stale
  // upload, including reply loss. Never retain the erased page or flag.
  // A new page replaces both fields, and a bookmark ACK drops the row.
  /** @throws 写入失败时中断过期的同步。 */
  fenceErasedSuwayomiUploads(rows: SuwayomiPending[], keepOverlap: boolean): void {
    const now = Date.now()
    writeUserRecords(this.store, (): void => {
      for (const row of rows) {
        if (row.page === undefined && row.read === undefined) continue
        this.store.executeSync('UPDATE suwayomi_pending SET page_time = MAX(IFNULL(page_time, 0), ?) ' +
          'WHERE comic_id = ? AND chapter_id = ? AND page_index IS NULL AND is_read IS NULL ' +
          'AND bookmarked IS NOT NULL AND ' + PAGE_REVISION + ' = ?',
          [row.acknowledgedTime ?? now, row.comicId, row.chapterId, pendingFieldRevision(row.revision, 0)])
        // A real turn after the erase owns a different revision. Only a
        // matching reply to the old upload can explain its late timestamp.
        if (keepOverlap && row.page !== undefined && row.acknowledgedPage === row.page) this.retainOverlappingReceipt(row)
      }
    })
  }

  // ACK and state application are separate commits. If the latter failed,
  // the next process can still distinguish our upload from a remote turn.
  /** @throws 无法核对回执时不推进最近阅读。 */
  suwayomiUploadMatches(comicId: string, chapterId: string, page: number, time: number): boolean {
    return collectLocalRows(this.store.querySqlSync(
      'SELECT page_index FROM suwayomi_upload_times WHERE comic_id = ? AND chapter_id = ? ' +
      'AND page_index = ? AND server_time = ?', [comicId, chapterId, page, time]),
      (row: relationalStore.ResultSet): number => row.getLong(0)).length > 0
  }

  // A late response can only acknowledge the exact change sent in that request.
  /** @throws 删除回执失败时保留记录，下一轮重新核对远端。 */
  acknowledgeSuwayomi(row: SuwayomiPending): void {
    if (row.page !== undefined && row.acknowledgedPage === row.page && row.acknowledgedTime !== undefined) {
      // Keep only exact receipts from the still-current local turn. Never
      // recreate timing metadata after an erase or supersede a later turn.
      this.store.executeSync('INSERT OR REPLACE INTO suwayomi_upload_times ' +
        '(comic_id, chapter_id, page_index, server_time, turn_time) ' +
        'SELECT p.comic_id, p.chapter_id, p.page_index, ?, coalesce(t.turn_time,c.saved_at) FROM suwayomi_pending p ' +
        'JOIN reader_chapter_states_all c ON c.comic_id = p.comic_id AND c.chapter_id = p.chapter_id ' +
        'LEFT JOIN suwayomi_upload_times t ON t.comic_id = c.comic_id AND t.chapter_id = c.chapter_id ' +
        'AND t.page_index = c.page_index AND t.server_time = c.saved_at ' +
        'WHERE p.comic_id = ? AND p.chapter_id = ? AND substr(p.revision,1,32) = ? ' +
        'AND c.has_position = 1 AND c.page_index = p.page_index AND c.saved_at < ?',
        [row.acknowledgedTime, row.comicId, row.chapterId, pendingFieldRevision(row.revision, 0), row.acknowledgedTime])
    }
    // The whole-row fast path also supports journals written before field
    // revisions. A concurrent edit to a different field must not re-send the
    // acknowledged read flag or bookmark to another device.
    const cleared = row.deferPage ? 0 : this.store.executeSync('DELETE FROM suwayomi_pending WHERE comic_id = ? AND chapter_id = ? AND revision = ?',
      [row.comicId, row.chapterId, row.revision])
    if (cleared !== 1) {
      if (row.read !== undefined) this.store.executeSync(
        'UPDATE suwayomi_pending SET is_read = NULL WHERE comic_id = ? AND chapter_id = ? AND ' + READ_REVISION + ' = ?',
        [row.comicId, row.chapterId, pendingFieldRevision(row.revision, 32)])
      if (row.bookmarked !== undefined) this.store.executeSync(
        'UPDATE suwayomi_pending SET bookmarked = NULL WHERE comic_id = ? AND chapter_id = ? AND ' + BOOKMARK_REVISION + ' = ?',
        [row.comicId, row.chapterId, pendingFieldRevision(row.revision, 64)])
      if (row.deferPage) return
      if (row.acknowledgedPage !== undefined) this.store.executeSync(
        'UPDATE suwayomi_pending SET page_index = NULL, page_time = NULL WHERE comic_id = ? AND chapter_id = ? AND ' +
        PAGE_REVISION + ' = ?', [row.comicId, row.chapterId, pendingFieldRevision(row.revision, 0)])
      this.store.executeSync('DELETE FROM suwayomi_pending WHERE comic_id = ? AND chapter_id = ? ' +
        'AND page_index IS NULL AND is_read IS NULL AND bookmarked IS NULL', [row.comicId, row.chapterId])
    }
    this.store.executeSync('DELETE FROM suwayomi_page_receipts WHERE comic_id = ? AND chapter_id = ?',
      [row.comicId, row.chapterId])
    if (cleared !== 1) this.retainOverlappingReceipt(row)
  }

  /** @throws 重叠上传的回执无法保留时回滚同步事务。 */
  private retainOverlappingReceipt(row: SuwayomiPending): void {
    if (row.acknowledgedPage === undefined || row.acknowledgedTime === undefined) return
    this.store.executeSync('INSERT OR REPLACE INTO suwayomi_page_receipts (comic_id, chapter_id, page_index, page_time) ' +
      'SELECT comic_id, chapter_id, ?, ? FROM suwayomi_pending WHERE comic_id = ? AND chapter_id = ? ' +
      'AND page_index IS NOT NULL AND page_time < ?',
      [row.acknowledgedPage, row.acknowledgedTime, row.comicId, row.chapterId, row.acknowledgedTime])
  }

  /** @throws 部分回执写入失败时整批回滚。 */
  acknowledgeSuwayomiBatch(rows: SuwayomiPending[]): void {
    writeUserRecords(this.store, (): void => {
      for (const row of rows) this.acknowledgeSuwayomi(row)
    })
  }

  /** @throws 章节状态或续读页位写入失败时回滚，不发布内存状态。 */
  applySuwayomi(reading: ReaderSessionDocumentSnapshot): void {
    writeUserRecords(this.store, (): void => {
      const scope = new ReadingScope(reading)
      for (const chapter of reading.chapters) this.putChapter(chapter, scope)
      for (const position of reading.progress) this.putPosition(position, scope)
      for (const entry of reading.remoteHistory ?? []) this.putRemoteHistory(entry.comicId, entry)
      // Once a different page or newer remote turn was observed, an older
      // receipt must never match again, even on a same-second round trip.
      if (reading.chapters.length && this.hasUploadTimes(this.store)) {
        const ids = new Set<string>(reading.chapters.map((row: ChapterReadingState): string => row.comicId))
        for (const id of Array.from(ids)) {
          this.store.executeSync('DELETE FROM suwayomi_upload_times WHERE comic_id = ? AND EXISTS (' +
            'SELECT 1 FROM reader_chapter_states_all c WHERE c.comic_id = suwayomi_upload_times.comic_id ' +
            'AND c.chapter_id = suwayomi_upload_times.chapter_id AND (c.has_position = 0 OR ' +
            'c.page_index <> suwayomi_upload_times.page_index OR c.saved_at > suwayomi_upload_times.server_time))', [id])
        }
      }
    })
  }

  /** @throws 阅读活动事务失败时向用户操作提交路径传播。 */
  saveActivityEdits(reading: ReaderSessionDocumentSnapshot, removedHistory: string[] = [], keepActions: boolean = false,
    eraseSessions: boolean = false): void {
    let changed = false
    writeUserRecords(this.store, (): void => {
      const scope = new ReadingScope(reading)
      if (!removedHistory.length) changed = this.stageSuwayomi(reading.chapters)
      else if (eraseSessions) {
        for (const comicId of removedHistory) {
          if (!comicId.startsWith('suwayomi:')) continue
          this.ensureSuwayomiJournal()
          // History erase explicitly preserves bookmarks. A pending removal
          // (bookmarked = 0) matters just as much as an offline addition.
          this.store.executeSync('DELETE FROM suwayomi_pending WHERE comic_id = ? AND bookmarked IS NULL', [comicId])
          this.store.executeSync(CLEAR_PENDING_READING + ' WHERE comic_id = ?', [comicId])
          this.store.executeSync('DELETE FROM suwayomi_page_receipts WHERE comic_id = ?', [comicId])
          this.store.executeSync('DELETE FROM suwayomi_upload_times WHERE comic_id = ?', [comicId])
        }
      }
      this.putSelectedChapters(reading.chapters, scope)
      for (const position of reading.progress) this.putPosition(position, scope)
      // Both actions remove the recent entry. Only an explicit erase can
      // remove time, in the same transaction as chapter resets and the outbox.
      for (let start = 0; start < removedHistory.length; start += 200) {
        const ids = removedHistory.slice(start, start + 200)
        const filter = ids.length === 1 ? ' WHERE comic_id = ?' :
          ' WHERE comic_id IN (' + ids.map((): string => '?').join(', ') + ')'
        for (const table of ['reader_current_positions', 'reader_current_positions_local',
          'reader_source_history', 'reader_source_history_local', 'reader_remote_history',
          'reader_remote_history_paths']) {
          this.store.executeSync('DELETE FROM ' + table + filter, ids)
        }
        if (eraseSessions) {
          this.store.executeSync('DELETE FROM reader_sessions' + filter, ids)
          this.store.executeSync('DELETE FROM work_footprints' + filter, ids)
          this.store.executeSync('DELETE FROM work_footprints_local' + filter, ids)
        }
      }
      new ReaderOutboxRows(reading.syncPositions ?? [], reading.syncActions ?? [], keepActions).replace(this.store)
    })
    if (changed) notifySuwayomiChanges()
  }

  /** No pending position references these actions. The decision depends
   * only on space and action id, not the payload, edits or version vectors.
   * @throws 标识或顺序读不完整时停止提交。 */
  planActionEdits(candidates: SyncCaptureId[] | undefined, acknowledged: (row: SyncCaptureId) => boolean):
    ReaderCaptureEdits | undefined {
    const edits = new ReaderCaptureEdits()
    const args: string[] = []
    let filter = ''
    if (candidates !== undefined && candidates.length <= 256) {
      if (candidates.length === 0) return edits
      const clauses: string[] = []
      for (const row of candidates) {
        clauses.push('(space = ? AND capture_id = ?)')
        args.push(row.space, row.id)
      }
      filter = ' WHERE ' + clauses.join(' OR ')
    }
    const rows = this.store.querySqlSync('SELECT space, capture_id, list_order FROM reader_outbox_actions' +
      filter + ' ORDER BY list_order', args)
    try {
      let count = 0
      while (rows.goToNextRow()) {
        const order = rows.getDouble(2)
        if (filter === '' && order !== count) return undefined
        const row: SyncCaptureId = { space: rows.getString(0), id: rows.getString(1) }
        if (acknowledged(row)) edits.removed.push({ space: row.space, id: row.id, order })
        else edits.retained++
        count++
      }
      if (count !== rows.rowCount) throw new Error('incomplete_local_rows')
    } finally {
      rows.close()
    }
    if (edits.removed.length === 0) return edits
    if (filter !== '') {
      // Indexed matches do not establish continuity of the retained rows.
      const count = orderedCaptureCount(this.store, 'actions')
      if (count < edits.removed.length) return undefined
      edits.retained = count - edits.removed.length
    }
    return edits
  }

  /** Only the scoped turn adapter appends to a live queue. A non-canonical
   * legacy order or a reused capture ID still uses full reconciliation.
   * @throws 读取或关闭失败时不允许按不完整的标识列表提交。 */
  planPositionEdits(staged: SyncReadingCapture[], acknowledged: (row: SyncReadingPositionId) => boolean,
    candidates?: SyncCaptureId[]): ReaderCaptureEdits | undefined {
    const edits = new ReaderCaptureEdits()
    const args: string[] = []
    let filter = ''
    // A single turn can only touch a receipt, a reused id or the previous
    // position in the same space and chapter. Keep unrelated rows in SQLite.
    // An unknown or oversized predicate still takes the complete check.
    if (candidates !== undefined && candidates.length <= 256 && staged.length <= 64) {
      const count = orderedCaptureCount(this.store, 'positions')
      if (count < 0) return undefined
      edits.retained = count
      if (count === 0 || (staged.length === 0 && candidates.length === 0)) return edits
      const ids: string[] = []
      const chapters: string[] = []
      for (const row of candidates) {
        ids.push('(?, ?)')
        args.push(row.space, row.id)
      }
      for (const row of staged) {
        ids.push('(?, ?)')
        args.push(row.space, row.id)
      }
      filter = ' WHERE (space, capture_id) IN (VALUES ' + ids.join(', ') + ')'
      for (const row of staged) {
        chapters.push('(?, ?, ?)')
        args.push(row.space, row.comicId, row.chapterId)
      }
      if (chapters.length > 0) {
        filter += ' OR (space, comic_id, chapter_id) IN (VALUES ' + chapters.join(', ') + ')'
      }
    }
    const rows = this.store.querySqlSync('SELECT space, capture_id, comic_id, chapter_id, list_order ' +
      'FROM reader_outbox_positions' + filter + ' ORDER BY list_order', args)
    try {
      let read = 0
      while (rows.goToNextRow()) {
        const order = rows.getDouble(4)
        if (filter === '' && order !== read) return undefined
        const row: SyncReadingPositionId = {
          space: rows.getString(0), id: rows.getString(1), comicId: rows.getString(2), chapterId: rows.getString(3),
        }
        let remove = acknowledged(row)
        for (const capture of staged) {
          if (row.space !== capture.space) continue
          if (row.id === capture.id) return undefined
          if (row.comicId === capture.comicId && row.chapterId === capture.chapterId) remove = true
        }
        if (remove) {
          edits.removed.push({ space: row.space, id: row.id, order })
        }
        read++
      }
      if (read !== rows.rowCount) throw new Error('incomplete_local_rows')
      edits.retained = (filter === '' ? read : edits.retained) - edits.removed.length
    } finally {
      rows.close()
    }
    return edits
  }

  // A backup snapshot replaces progress, including read flags. A bookmark-
  // only restore is additive (BackupSelection.mergeReading) and must keep
  // pending edits for other chapters. Ordinary saves and peer sync are not
  // backup restores and never invalidate the local Suwayomi journal here.
  /** @throws 待发与回执变更必须跟阅读快照一起回滚。 */
  private reconcileRestoredJournal(parts: string[], chapters: ChapterReadingState[]): void {
    const progress = parts.includes('progress')
    const bookmarks = parts.includes('bookmarks')
    if (!progress && !bookmarks) return
    const tables = collectLocalRows(this.store.querySqlSync(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'suwayomi_pending'"),
      (row: relationalStore.ResultSet): string => row.getString(0))
    if (!tables.length && !(progress && chapters.some((row): boolean => row.suwayomiTurnAt !== undefined))) return
    this.ensureSuwayomiJournal()
    if (progress) {
      this.store.executeSync('DELETE FROM suwayomi_page_receipts')
      this.store.executeSync('DELETE FROM suwayomi_upload_times')
      for (const chapter of chapters) {
        const turn = chapter.suwayomiTurnAt
        const at = chapter.position
        if (turn === undefined || !at || !Number.isSafeInteger(turn) || turn <= 0 || turn >= at.updatedAt ||
          !Number.isSafeInteger(at.updatedAt) || !Number.isSafeInteger(at.pageIndex) || at.pageIndex < 0 ||
          at.comicId !== chapter.comicId || at.chapterId !== chapter.chapterId) continue
        const match = /^suwayomi:(suwayomi-[^:]+):manga:[1-9]\d*$/.exec(chapter.comicId)
        if (!match || !chapter.chapterId.startsWith('suwayomi:' + match[1] + ':chapter:')) continue
        this.store.executeSync('INSERT OR REPLACE INTO suwayomi_upload_times ' +
          '(comic_id, chapter_id, page_index, server_time, turn_time) VALUES (?, ?, ?, ?, ?)',
          [chapter.comicId, chapter.chapterId, at.pageIndex, at.updatedAt, turn])
      }
    }
    if (progress && bookmarks) {
      this.store.executeSync('DELETE FROM suwayomi_pending')
      return
    }
    if (progress) {
      this.store.executeSync(CLEAR_PENDING_READING)
    } else {
      this.store.executeSync('UPDATE suwayomi_pending SET bookmarked = NULL WHERE bookmarked = 0 AND EXISTS (' +
        'SELECT 1 FROM reader_chapter_states_all c WHERE c.comic_id = suwayomi_pending.comic_id ' +
        'AND c.chapter_id = suwayomi_pending.chapter_id AND c.bookmarked = 1)')
    }
    this.store.executeSync('DELETE FROM suwayomi_pending WHERE page_index IS NULL AND is_read IS NULL AND bookmarked IS NULL')
  }

  /** @throws 阅读快照事务失败时向保存或恢复流程传播。 */
  save(snapshot: ReaderSessionDocumentSnapshot, pageTurns?: ChapterReadingState[], keepActions: boolean = false,
    turn?: ReaderTurnEdits, restoredParts?: string[]): void {
    let changed = false
    writeUserRecords(this.store, (): void => {
      const scope = new ReadingScope(snapshot, pageTurns)
      if (pageTurns === undefined) {
        const remote = snapshot.remoteHistory ?? []
        readerPositions.replace(this.store, snapshot.progress, (row: ReadingProgress): boolean => this.sharesPosition(row, scope))
        readerSourceHistory.replace(this.store, snapshot.sourceHistory, sharedHistory)
        readerRemoteHistory.replace(this.store, remoteHistoryRows(remote))
        readerRemotePaths.replace(this.store, remotePathRows(remote))
        readerChapterStates.replace(this.store, snapshot.chapters, (row: ChapterReadingState): boolean => this.sharesChapter(row, scope))
        readerSessions.replace(this.store, orderedReaderSessions(snapshot.readingSessions ?? []))
        if (restoredParts) this.reconcileRestoredJournal(restoredParts, snapshot.chapters)
      } else {
        // The chapter position, current position and outbox advance together.
        changed = this.stageSuwayomi(pageTurns)
        for (const chapter of pageTurns) {
          this.putChapter(chapter, scope)
        }
        for (const position of snapshot.progress) {
          this.putPosition(position, scope)
        }
        for (const history of snapshot.sourceHistory) readerSourceHistory.put(this.store, history, sharedHistory(history))
        for (const entry of snapshot.remoteHistory ?? []) this.putRemoteHistory(entry.comicId, entry)
        appendReaderSessions(this.store, snapshot.readingSessions ?? [])
      }
      new ReaderOutboxRows(snapshot.syncPositions ?? [], snapshot.syncActions ?? [],
        pageTurns !== undefined && keepActions).replace(this.store, pageTurns === undefined ? undefined : turn)
    })
    if (changed) notifySuwayomiChanges()
  }

  /** @throws 共享章节查询失败时向调用者传播。 */
  private sharesPosition(row: ReadingProgress, scope: ReadingScope): boolean {
    return scope.shares(row.comicId, row.chapterId) ||
      readerPositions.hasSharedChapter(this.store, row.comicId, row.chapterId)
  }

  /** @throws 共享章节查询失败时向调用者传播。 */
  private sharesChapter(row: ChapterReadingState, scope: ReadingScope): boolean {
    return scope.shares(row.comicId, row.chapterId) ||
      readerChapterStates.hasSharedChapter(this.store, row.comicId, row.chapterId)
  }

  /** @throws 写入进度失败时向调用者传播。 */
  private putPosition(position: ReadingProgress, scope: ReadingScope): void {
    readerPositions.put(this.store, position, this.sharesPosition(position, scope))
  }

  /** @throws 写入章节状态失败时向调用者传播。 */
  private putChapter(chapter: ChapterReadingState, scope: ReadingScope): void {
    readerChapterStates.put(this.store, chapter, this.sharesChapter(chapter, scope))
  }

  /** @throws 批量写入失败时由调用方回滚整个事务。 */
  private putSelectedChapters(rows: ChapterReadingState[], scope: ReadingScope): void {
    if (rows.length === 1) this.putChapter(rows[0], scope)
    else if (rows.length > 1) {
      readerChapterStates.putSelected(this.store, rows,
        (row: ChapterReadingState): boolean => scope.shares(row.comicId, row.chapterId))
    }
  }

  /** @throws 查询进度标识失败时向调用者传播。 */
  progressIds(): string[] {
    return collectLocalRows(this.store.querySqlSync('SELECT comic_id FROM reader_current_positions_all'),
      (row: relationalStore.ResultSet): string => row.getString(0))
  }

  /** @throws 查询历史作品标识失败时向调用者传播。 */
  allHistoryComicIds(): string[] {
    return collectLocalRows(this.store.querySqlSync(
      'SELECT comic_id FROM reader_current_positions_all UNION ' +
      'SELECT comic_id FROM reader_source_history_all UNION ' +
      'SELECT comic_id FROM reader_remote_history'),
      (row: relationalStore.ResultSet): string => row.getString(0), true)
  }
}
