import { chapterOrderLocalStore } from './ChapterOrderLocalStore'
import type { PrivateLibraryRequestError } from '../remote/PrivateLibraryRequest'
import type { relationalStore } from '@kit.ArkData'
import { allowDeviceSyncReaderProgress, deviceSyncReadingAcknowledged, deviceSyncReadingActionAcknowledged,
  deviceSyncReadingActionScope, prepareDeviceSyncReadingReceipts, signalDeviceSyncChange, stageDeviceSyncReading,
  stageDeviceSyncReadingActions, SyncCaptureId, SyncReadingActionScope, SyncReadingCapture,
  SyncReadingActionCapture, SyncReadingPositionId, SyncReadingSignal, SyncReadingSource } from '../deviceSync/DeviceSyncSignals'
import { BackupRestoreActivity } from './BackupRestoreActivity'
import { SourceTextOverlay, sourceTextOverlay } from './SourceTextOverlay'
import { SourceRequiredImageDecode, sourceRequiredImageDecode } from './SourceRequiredImageDecode'
import { sourceChapterOrderFor } from '../sourceRuntime/SourceRuntimeRegistry'
import { SourceTextPage, sourceTextPage, SourceTextPageRequest, sourceTextPageRequest } from './SourceTextPageDescriptor'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { writeAppTextFile } from './AppFileTextPersistence'
import { fileIo as fs } from '@kit.CoreFileKit'
import { common } from '@kit.AbilityKit'
import { taskpool } from '@kit.ArkTS'
import { firstReaderChapter, needsSourceCatalogChronology, readerChapterNavigation, ReaderChapterOpenIntent,
  ReaderChapterOrder } from './ReaderChapterSequence'
import { chapterReadingChaptersFor, chapterReadingMetadataPendingFor, chapterReadingSortFor } from './ChapterListPreferencesStore'
import {
  Chapter,
  ChapterId,
  chapterStateKey,
  Comic,
  ComicId,
  ComicSourceKind,
  isLinkedArchive,
  ReaderSeriesFormat,
  ReadingProgress,
  currentComicReadingProgress,
  readerFormatFromTags,
  readingProgressPageIndex,
  isDeferredFolderArchiveChapter,
  Page,
} from './ComicModels'
import { AppStrings } from '../i18n/AppStrings'
import { SourceFailureDetails } from './SourceRuntimeError'
import type { OfflineDownloadedPage } from './OfflineDownloadStore'
import { SourceReadHistoryEntry } from './SourceReaderSession'
import { MangaMigrationReadPlan, MangaMigrationReadState } from './SourceMangaMigration'
import { RemoteReadHistoryEntry, copyRemoteReadHistoryEntry } from './RemoteReaderSession'
import { ReadingSessionRecord } from './ReadingStatistics'
import { AppFilesChapterReadStatePersistenceAdapter, ChapterReadStateOverride } from './ChapterReadStateStore'
import type { RecentPositionKey } from './ReaderDataRows'
import type { LibraryChapterUpdate } from './LibraryChapterUpdates'
import { loadCloudReadingSnapshot, loadReaderHistorySnapshot, queryReaderOutbox, ReaderOutboxChunks, ReaderOutboxRequest,
  notifySuwayomiChanges, SuwayomiPending, ReaderHistorySnapshot, ReaderRdbStorage, ReaderSyncImages, ReaderSyncInputChunks, ReaderSyncWorkScope, RECENT_SHELF_PAGE_SIZE,
  ShelfChapterFacts } from './ReaderRdbStorage'
import type { ReaderTurnEdits } from './ReaderOutboxRows'
import { DeviceSyncSliceBudget } from '../deviceSync/DeviceSyncMetrics'
import { hiTraceMeter } from '@kit.PerformanceAnalysisKit'
import { openPreparedUserDataWriter, openUserDataDatabase, openUserDataSnapshotDatabase } from './UserDataDatabase'

export interface ChapterReadingFlags {
  isRead: boolean
  bookmarked?: boolean
}

interface RecentChapterDisplayFlags {
  comicId: ComicId
  flags: Map<ChapterId, ChapterReadingFlags>
  positions: Map<ChapterId, boolean>
}

type ChapterActivity = 'unread' | 'started' | 'reading' | 'read'

function chapterActivity(state?: ChapterReadingState): ChapterActivity {
  if (state?.isRead === true) return 'read'
  const position = state?.position
  if (position === undefined) return 'unread'
  return position.totalPages > 0 && position.pageIndex > 0 ? 'reading' : 'started'
}

export interface ChapterReadingState extends ChapterReadingFlags {
  comicId: ComicId
  chapterId: ChapterId
  sourceIdentity?: SyncReadingSource
  position?: ReadingProgress
  // Backup-only companion to the server timestamp on this exact position.
  // Pending uploads and their request revisions never travel with it.
  suwayomiTurnAt?: number
  updatedAt: number
}

export interface ReadingPresentationChange {
  revision: number
  comicIds: string[]
}

export interface ChapterReadMutation {
  comicId: ComicId
  chapterId: ChapterId
  isRead: boolean
}

export interface ReaderChapterKey {
  comicId: ComicId
  chapterId: ChapterId
}

export type ChapterStateLookup = LibraryChapterUpdate | SyncReadingSignal | ChapterReadMutation | ReaderChapterKey

export interface ChapterReadCommitResult {
  committed: boolean
  changedCount: number
}

export type ComicReadingState = 'unread' | 'reading' | 'completed'
export type HistoryRemoval = 'dismiss' | 'erase'

export function copyReadingProgress(progress: ReadingProgress): ReadingProgress {
  return {
    comicId: progress.comicId,
    chapterId: progress.chapterId,
    pageId: progress.pageId,
    pageIndex: progress.pageIndex,
    totalPages: progress.totalPages,
    progressRatio: progress.progressRatio,
    completed: progress.completed,
    updatedAt: progress.updatedAt,
    columnMode: progress.columnMode,
  }
}

function copySourceReadHistoryEntry(entry: SourceReadHistoryEntry): SourceReadHistoryEntry | undefined {
  const comicId = entry.comicId.trim()
  const sourceId = entry.sourceId.trim()
  const mangaId = entry.mangaId.trim()
  const title = entry.title.trim()
  const chapterId = entry.chapterId.trim()
  if (comicId.length === 0 || sourceId.length === 0 || mangaId.length === 0 || title.length === 0 || chapterId.length === 0) {
    return undefined
  }
  const next: SourceReadHistoryEntry = {
    comicId,
    sourceId,
    mangaId,
    title,
    chapterId,
  }
  if (entry.readingFormat === 'manga' || entry.readingFormat === 'webtoon') next.readingFormat = entry.readingFormat
  const mangaUrl = entry.mangaUrl?.trim()
  if (mangaUrl !== undefined && mangaUrl.length > 0) {
    next.mangaUrl = mangaUrl
  }
  const coverUri = entry.coverUri?.trim()
  if (coverUri !== undefined && coverUri.length > 0) {
    next.coverUri = coverUri
  }
  const sourceName = entry.sourceName?.trim()
  if (sourceName !== undefined && sourceName.length > 0) {
    next.sourceName = sourceName
  }
  const chapterTitle = entry.chapterTitle?.trim()
  if (chapterTitle !== undefined && chapterTitle.length > 0) {
    next.chapterTitle = chapterTitle
  }
  return next
}

export enum ReaderMode {
  SINGLE_PAGE = 'single_page',
  DUAL_PAGE = 'double_page',
  VERTICAL_PAGE = 'vertical_page',
  CONTINUOUS_SCROLL = 'continuous_scroll',
}

export function getReaderModeLabel(mode: ReaderMode): string {
  if (mode === ReaderMode.DUAL_PAGE) {
    return AppStrings.get('reader_page_mode_double')
  }
  if (mode === ReaderMode.CONTINUOUS_SCROLL) {
    return AppStrings.get('reader_page_mode_continuous')
  }
  if (mode === ReaderMode.VERTICAL_PAGE) {
    return AppStrings.get('reader_page_mode_vertical_page')
  }
  return AppStrings.get('reader_page_mode_single')
}

export function sortedReaderChapters(chapters: Chapter[]): Chapter[] {
  return chapters.slice().sort((left: Chapter, right: Chapter): number => {
    return left.index - right.index
  })
}

/**
 * Source transports frequently use an opaque chapter id (for example
 * `ch:<uuid>`) and leave `title` empty.  That id must never become reader
 * chrome copy: prefer the source title, otherwise render the persisted
 * chapter sort key through the normal localized chapter label.
 */
function readerChapterDisplayTitle(chapter: Chapter): string {
  const title = chapter.title.trim()
  if (title.length > 0 && title !== chapter.id) {
    return title
  }
  const parsedSortKey = Number(chapter.sortKey)
  const ordinal = Number.isFinite(parsedSortKey) ? `${parsedSortKey}` : `${chapter.index + 1}`
  return AppStrings.get('library_update_chapter_fallback_title').replace('%s', ordinal)
}

export interface ReaderSessionConfig {
  comicId: ComicId
  chapterId: ChapterId
  /** Complete manual picker in the selected basis's forward order; includes
   * other editions and locked entries. Never use it to infer automatic adjacency.
   * Replace the array on update. A pending tracker event retains its published order. */
  chapterIds: string[]
  /** Verified forward reading sequence for the current chapter's edition. */
  continuationChapterIds?: string[]
  sourceChapterChronologyPending?: boolean
  chapterTitles?: string[]
  title?: string
  chapterTitle?: string
  readingFormat?: ReaderSeriesFormat
  totalPages: number
  /** The folder archive's page list is resolved by the reader after opening. */
  deferredLocalArchive?: boolean
  pageUris: string[]
  /** Original public image URIs retained by newer offline manifests, when available. */
  sourceOriginalImageUris?: (string | undefined)[]
  /** A complete download structurally validated for this reader session. */
  offlinePages?: ReadonlyArray<OfflineDownloadedPage | undefined>
  pageIds?: string[]
  pageWidths?: (number | undefined)[]
  pageHeights?: (number | undefined)[]
  pageTextOverlays?: (SourceTextOverlay | null | undefined)[]
  pageRequiredImageDecodes?: (SourceRequiredImageDecode | null | undefined)[]
  pageTextPages?: (SourceTextPage | null | undefined)[]
  pageTextRequests?: (SourceTextPageRequest | null | undefined)[]
  sourceRuntimeId?: string
  // Initial landing only. Fetching a page plan (including a prefetch)
  // must not create a read, write history, or submit a sync change.
  suwayomiResume?: ReadingProgress
  // Only an observed page may promote this route's locator to history.
  // In particular, preparing a different chapter in incognito must leave
  // the previous durable chapter and its resume target paired.
  remoteHistory?: RemoteReadHistoryEntry
  // Keep the classified failure through deferred first entry and retries.
  // Never retain a raw response or a URL in a reader session.
  suwayomiFailure?: PrivateLibraryRequestError
  /** Route-local provider category; never persisted with history or progress. */
  sourceFailureReason?: string
  /** Sanitized route-local source failure; excluded from durable history/progress. */
  sourceFailure?: SourceFailureDetails
  sourceMangaUrl?: string
  sourceKind?: ComicSourceKind
  remoteServerId?: string
}

export const EMPTY_READER_SESSION_CONFIG: ReaderSessionConfig = {
  comicId: '',
  chapterId: '',
  chapterIds: [],
  totalPages: 0,
  pageUris: [],
  pageIds: [],
  pageWidths: [],
  pageHeights: [],
}

export function cloneReaderSessionConfig(config: ReaderSessionConfig): ReaderSessionConfig {
  return {
    comicId: config.comicId,
    chapterId: config.chapterId,
    chapterIds: config.chapterIds.slice(),
    continuationChapterIds: config.continuationChapterIds?.slice(),
    sourceChapterChronologyPending: config.sourceChapterChronologyPending,
    chapterTitles: config.chapterTitles?.slice(),
    title: config.title,
    chapterTitle: config.chapterTitle,
    readingFormat: config.readingFormat,
    totalPages: config.totalPages,
    deferredLocalArchive: config.deferredLocalArchive,
    pageUris: config.pageUris.slice(),
    sourceOriginalImageUris: config.sourceOriginalImageUris?.slice(),
    offlinePages: config.offlinePages,
    pageIds: config.pageIds?.slice(),
    pageWidths: config.pageWidths?.slice(),
    pageHeights: config.pageHeights?.slice(),
    pageTextOverlays: config.pageTextOverlays?.map((page: SourceTextOverlay | null | undefined): SourceTextOverlay | undefined =>
      page === undefined || page === null ? undefined : sourceTextOverlay(page)),
    pageRequiredImageDecodes: config.pageRequiredImageDecodes?.map((page: SourceRequiredImageDecode | null | undefined): SourceRequiredImageDecode | undefined =>
      page === undefined || page === null ? undefined : sourceRequiredImageDecode(page)),
    pageTextPages: config.pageTextPages?.map((page: SourceTextPage | null | undefined): SourceTextPage | undefined =>
      page === undefined || page === null ? undefined : sourceTextPage(page)),
    pageTextRequests: config.pageTextRequests?.map((page: SourceTextPageRequest | null | undefined): SourceTextPageRequest | undefined =>
      page === undefined || page === null ? undefined : sourceTextPageRequest(page)),
    sourceRuntimeId: config.sourceRuntimeId,
    suwayomiResume: config.suwayomiResume ? copyReadingProgress(config.suwayomiResume) : undefined,
    remoteHistory: config.remoteHistory ? copyRemoteReadHistoryEntry(config.remoteHistory) : undefined,
    suwayomiFailure: config.suwayomiFailure,
    sourceFailureReason: config.sourceFailureReason,
    sourceFailure: config.sourceFailure === undefined ? undefined : {
      reason: config.sourceFailure.reason, code: config.sourceFailure.code,
      status: config.sourceFailure.status, kind: config.sourceFailure.kind,
    },
    sourceMangaUrl: config.sourceMangaUrl,
    sourceKind: config.sourceKind,
    remoteServerId: config.remoteServerId,
  }
}

export interface ReaderSessionPersistenceAdapter {
  supportsPageTurnWrites?(): boolean
  activityDatabase?(): ReaderRdbStorage | undefined
  load(): ReadingProgress[]
  save(progress: ReadingProgress[]): void
  /** Optional same-document metadata channel for transient source history. */
  loadSourceHistory?(): SourceReadHistoryEntry[]
  saveSourceHistory?(history: SourceReadHistoryEntry[]): void
  loadRemoteHistory?(): RemoteReadHistoryEntry[]
  saveRemoteHistory?(history: RemoteReadHistoryEntry[]): void
  loadSnapshot?(): ReaderSessionDocumentSnapshot
  saveSnapshot?(snapshot: ReaderSessionDocumentSnapshot, pageTurns?: ChapterReadingState[], keepActions?: boolean,
    turn?: ReaderTurnEdits): void
  /** Serialize and stage a complete sibling off the UI thread; commit stays atomic. */
  saveSnapshotAsync?(snapshot: ReaderSessionDocumentSnapshot, token: number,
    pageTurns?: ChapterReadingState[], keepActions?: boolean,
    turn?: ReaderTurnEdits): Promise<string>
  commitSnapshotAsync?(token: string): void
  discardSnapshotAsync?(token: string): void
  /** Legacy data is readable while its normalized document still awaits commit. */
  requiresMigration?(): boolean
}

interface FocusedReadingOutbox {
  positions: () => SyncReadingCapture[]
  actions: () => SyncReadingActionCapture[]
}

interface ReaderSessionPersistPlan {
  snapshot: ReaderSessionDocumentSnapshot
  syncPositions: SyncReadingCapture[]
  syncActions: SyncReadingActionCapture[]
  keepActions: boolean
  turn?: ReaderTurnEdits
  actionScope?: SyncReadingActionScope
  capturedPageTurns: boolean
}

interface SelectedReadDraft {
  reading: ReaderSessionDocumentSnapshot
  actions: SyncReadingSignal[]
  chapters: Map<string, ChapterReadingState>
  chunks: string[]
}

interface ObservedChapterActions extends SyncReadingSource {
  chapter: string
  ids: string[]
}

export const READER_PROGRESS_PERSISTENCE_FILE_NAME: string = 'reader-sessions.v1.json'
const liveReaderStorage = new Map<string, ReaderRdbStorage>()

/** @throws 后台读取或关闭失败时放弃本轮同步。 */
@Concurrent
async function readSyncInputOnWorker(context: common.Context, scope: ReaderSyncWorkScope[]): Promise<ReaderSyncInputChunks> {
  const store = await openUserDataSnapshotDatabase(context)
  hiTraceMeter.startTrace('KomaReadingCommitInput', scope.length)
  try {
    return await new ReaderRdbStorage(store).syncInputChunks(scope)
  } finally {
    hiTraceMeter.finishTrace('KomaReadingCommitInput', scope.length)
    await store.close()
  }
}

/** @throws 查询或关闭快照失败时向书架加载流程传播。 */
@Concurrent
async function queryShelfChapterFacts(context: common.Context, ids: string[]): Promise<ShelfChapterFacts[]> {
  const store = await openUserDataSnapshotDatabase(context)
  try {
    return new ReaderRdbStorage(store).readShelfChapterFacts(ids)
  } finally {
    await store.close()
  }
}

/** @throws 读取或关闭失败时回到按批查询，不能把失败记为没有阅读进度。 */
@Concurrent
async function readShelfPositionsOnWorker(context: common.Context, ids: string[]): Promise<ReadingProgress[]> {
  hiTraceMeter.startTrace('KomaShelfPositionsQuery', ids.length)
  try {
    const store = await openUserDataSnapshotDatabase(context)
    try {
      return new ReaderRdbStorage(store).readPositions(ids)
    } finally {
      await store.close()
    }
  } finally {
    hiTraceMeter.finishTrace('KomaShelfPositionsQuery', ids.length)
  }
}

/** Keep the complete transaction on the worker. No UI callback or timer
 * should ever be needed for the worker to release a database write lock.
 * @throws 打开或写入失败时让主线程丢弃尚未发布的已读操作。 */
@Concurrent
async function writeChaptersOnWorker(context: common.Context, reading: ReaderSessionDocumentSnapshot,
  keepActions: boolean, chunks: string[]): Promise<void> {
  for (const group of chunks) reading.chapters.push(...JSON.parse(group) as ChapterReadingState[])
  const store = await openPreparedUserDataWriter(context)
  try {
    const storage = new ReaderRdbStorage(store)
    if (!storage.migrated()) throw new Error('reader_database_unavailable')
    storage.saveActivityEdits(reading, [], keepActions)
  } finally {
    try {
      await store.close()
    } catch (error) {
      // Closing a handle cannot roll back a successful commit.
      DiagnosticLogger.exception('persistence', 'reader_writer_close_failed', error as Error)
    }
  }
}

/** Keep parsing, validation and the original transaction together. In
 * particular an empty committed database must win over any retained file.
 * @throws 读取、转换或提交失败时不能发布空的阅读记录。 */
export async function importLegacyReading(context: common.Context, previousDatabase: boolean): Promise<void> {
  const storage = new ReaderRdbStorage(await openUserDataDatabase(context))
  if (storage.migrated()) return
  if (previousDatabase !== storage.usesPreviousDatabase()) throw new Error('reader_migration_source_changed')
  const snapshot = previousDatabase ? undefined : new AppFilesReaderSessionPersistenceAdapter(context.filesDir).loadSnapshot()
  await storage.migrate(snapshot)
}

/** Open current data before recovery, but import the old file only after replaying old recovery logs.
 * @throws 数据库打开、迁移检查或迁移失败时向启动恢复流程传播，不能当作空阅读记录。 */
export async function prepareLiveReaderStorage(context: common.Context, migrate: boolean,
  importRecords: (context: common.Context, previousDatabase: boolean) => Promise<void> = importLegacyReading): Promise<void> {
  if (liveReaderStorage.has(context.filesDir)) return
  const storage = new ReaderRdbStorage(await openUserDataDatabase(context), {
    readShelfFacts: async (ids: string[]): Promise<ShelfChapterFacts[]> =>
      await taskpool.execute(queryShelfChapterFacts, context, ids) as ShelfChapterFacts[],
    readShelfPositions: async (ids: string[]): Promise<ReadingProgress[]> =>
      await taskpool.execute(readShelfPositionsOnWorker, context, ids) as ReadingProgress[],
    readOutbox: async (request: ReaderOutboxRequest): Promise<ReaderOutboxChunks> =>
      await taskpool.execute(queryReaderOutbox, context, request) as ReaderOutboxChunks,
    writeChapters: async (reading: ReaderSessionDocumentSnapshot, keepActions: boolean, chunks: string[]): Promise<void> => {
      await taskpool.execute(writeChaptersOnWorker, context, reading, keepActions, chunks)
    }
  })
  if (!storage.migrated()) {
    const previousDatabase = storage.usesPreviousDatabase()
    if (!previousDatabase && !migrate) return
    try {
      // Migrate an authoritative database before checkpoint replay. Only a
      // file-backed domain waits for the legacy checkpoint to be restored.
      await importRecords(context, previousDatabase)
      if (!storage.migrated()) throw new Error('reader_migration_not_committed')
      DiagnosticLogger.info('persistence', 'reader_rdb_migrated',
        previousDatabase ? 'source=database' : 'source=legacy_file')
    } catch (error) {
      DiagnosticLogger.exception('persistence', 'reader_rdb_migration_failed', error as Error)
      throw error as Error
    }
  }
  liveReaderStorage.set(context.filesDir, storage)
}

export function usesReaderDatabase(filesDir: string): boolean {
  return liveReaderStorage.has(filesDir)
}

/** @throws 阅读记录数据库不可用或读取失败时向同步流程传播。 */
export function readLiveSourceHistory(filesDir: string, comicIds: string[]): SourceReadHistoryEntry[] {
  const storage = liveReaderStorage.get(filesDir)
  if (storage === undefined) throw new Error('reader_database_unavailable')
  return storage.readSourceHistory(comicIds)
}

/** @throws 章节来源读取失败时不得生成不完整的待发操作。 */
export function readLiveChapterSources(filesDir: string, comicIds: string[]): Map<string, SyncReadingSource> {
  const storage = liveReaderStorage.get(filesDir)
  if (storage === undefined) throw new Error('reader_database_unavailable')
  return storage.readChapterSources(comicIds)
}

export interface ReaderSyncDraft {
  before: ReaderSessionDocumentSnapshot
  current: () => boolean
}

async function decodeSyncInput<T>(chunks: string[], budget: DeviceSyncSliceBudget): Promise<T[]> {
  const result: T[] = []
  for (const chunk of chunks) {
    const pause = budget.yieldIfNeeded()
    if (pause !== undefined) await pause
    result.push(...JSON.parse(chunk) as T[])
  }
  return result
}

/** Only the initial draft may use a worker snapshot. Publication still
 * compares every original row with the live database in the committing turn.
 * @throws 读库、解码或复核失败时不得写入任何同步记录。 */
export async function prepareLiveReadingEdits(context: common.Context, scope: ReaderSyncWorkScope[],
  guard: () => void): Promise<ReaderSyncDraft> {
  const storage = liveReaderStorage.get(context.filesDir)
  if (storage === undefined) throw new Error('reader_database_unavailable')
  const draftFor = (before: ReaderSessionDocumentSnapshot, images?: ReaderSyncImages): ReaderSyncDraft => ({
    before,
    current: (): boolean => liveReaderStorage.get(context.filesDir) === storage && storage.syncInputCurrent(scope, before, images),
  })
  if (!storage.largeSyncInput(scope)) return draftFor(storage.readSyncEdits(scope))
  const check = (): void => {
    guard()
    if (storage !== liveReaderStorage.get(context.filesDir)) throw new Error('sync_local_changed')
  }
  const data = await taskpool.execute(readSyncInputOnWorker, context, scope) as ReaderSyncInputChunks
  check()
  const budget = new DeviceSyncSliceBudget(check)
  const draft: ReaderSessionDocumentSnapshot = {
    progress: await decodeSyncInput<ReadingProgress>(data.progress, budget),
    chapters: await decodeSyncInput<ChapterReadingState>(data.chapters, budget),
    sourceHistory: await decodeSyncInput<SourceReadHistoryEntry>(data.history, budget),
    syncPositions: await decodeSyncInput<SyncReadingCapture>(data.positions, budget),
    syncActions: await decodeSyncInput<SyncReadingActionCapture>(data.actions, budget),
  }
  check()
  return draftFor(draft, data.images)
}

/** @throws 阅读记录数据库不可用或查询失败时向调用者传播。 */
export function liveReadingProgressIds(filesDir: string): string[] {
  const storage = liveReaderStorage.get(filesDir)
  if (storage === undefined) throw new Error('reader_database_unavailable')
  return storage.progressIds()
}

/** @throws 阅读记录数据库不可用或查询失败时向导入流程传播。 */
export function readLiveMihonReading(filesDir: string, comicIds: string[]): ReaderSessionDocumentSnapshot {
  const storage = liveReaderStorage.get(filesDir)
  if (storage === undefined) throw new Error('reader_database_unavailable')
  return storage.readCatalogLinkReading(comicIds)
}

/** @throws 阅读记录数据库不可用或暂存失败时向调用方事务传播。 */
export function stageLiveMihonReading(filesDir: string, transaction: relationalStore.Transaction, comicIds: string[],
  reading: ReaderSessionDocumentSnapshot): Promise<void> {
  const storage = liveReaderStorage.get(filesDir)
  if (storage === undefined) throw new Error('reader_database_unavailable')
  return storage.stageCatalogLink(transaction, comicIds, reading)
}

/** @throws 阅读记录数据库不可用或同步事务失败时向提交或恢复流程传播。 */
export function writeLiveReadingEdits(filesDir: string, scope: ReaderSyncWorkScope[], reading: ReaderSessionDocumentSnapshot,
  verifiedBefore?: ReaderSessionDocumentSnapshot): void {
  const storage = liveReaderStorage.get(filesDir)
  if (storage === undefined) throw new Error('reader_database_unavailable')
  storage.writeSyncEdits(scope, reading, verifiedBefore)
}

/** @throws 阅读数据库不可用或云端合并失败时向同步流程传播。 */
export function publishLiveCloudReading(filesDir: string, scope: ReaderSyncWorkScope[]): void {
  const storage = liveReaderStorage.get(filesDir)
  if (storage === undefined) throw new Error('reader_database_unavailable')
  appReaderSessionStore(filesDir).applyCloudReading(storage, scope)
}

/** @throws 阅读记录或旧文件读取失败时向备份流程传播，不能当作没有记录。 */
export function readReaderBackupDocument(filesDir: string): ReaderSessionDocumentSnapshot | undefined {
  const storage = liveReaderStorage.get(filesDir)
  if (storage !== undefined) return storage.readForBackup()
  const path = normalizeReaderSessionFilePath(filesDir)
  return fs.accessSync(path) ? new AppFilesReaderSessionPersistenceAdapter(filesDir).loadSnapshot(fs.readTextSync(path)) : undefined
}

/** @throws 阅读记录写入或删除失败时向恢复流程传播。 */
export function writeLiveReaderSnapshot(filesDir: string, payload?: string | ReaderSessionDocumentSnapshot,
  restoredParts?: string[]): void {
  const storage = liveReaderStorage.get(filesDir)
  if (storage !== undefined) {
    const snapshot: ReaderSessionDocumentSnapshot = payload === undefined ? { progress: [], sourceHistory: [], chapters: [] }
      : typeof payload === 'string' ? new AppFilesReaderSessionPersistenceAdapter(filesDir).loadSnapshot(payload) : payload
    storage.save(snapshot, undefined, false, undefined, restoredParts)
    return
  }
  const path = normalizeReaderSessionFilePath(filesDir)
  if (payload !== undefined) writeAppTextFile(path, typeof payload === 'string' ? payload : encodeReaderBackupSnapshot(payload))
  else if (fs.accessSync(path)) fs.unlinkSync(path)
}
/**
 * v4 adds OPDS search intent to recent history without retaining signed URLs.
 * Optional readingSessions are additive facts; missing legacy records mean no measured duration.
 * Keep v1/v2 progress and v3 independent chapter positions/read facts readable.
 */
export const READER_PROGRESS_PERSISTENCE_SCHEMA_VERSION = 4
const READER_PROGRESS_LEGACY_SCHEMA_VERSION = 1
export const READER_PROGRESS_PERSIST_DEBOUNCE_MS: number = 3000

export interface ReaderSessionDocument {
  schemaVersion: number
  progress: ReadingProgress[]
  sourceHistory?: SourceReadHistoryEntry[]
  remoteHistory?: RemoteReadHistoryEntry[]
  chapters?: ChapterReadingState[]
  readingSessions?: ReadingSessionRecord[]
  syncPositions?: SyncReadingCapture[]
  syncActions?: SyncReadingActionCapture[]
}

interface LegacyChapterReadDocument {
  schemaVersion: number
  overrides: ChapterReadStateOverride[]
}

export interface ReaderSessionDocumentSnapshot {
  progress: ReadingProgress[]
  sourceHistory: SourceReadHistoryEntry[]
  remoteHistory?: RemoteReadHistoryEntry[]
  chapters: ChapterReadingState[]
  readingSessions?: ReadingSessionRecord[]
  syncPositions?: SyncReadingCapture[]
  syncActions?: SyncReadingActionCapture[]
}

function projectChapterCompletion(state: ChapterReadingState, progress: ReadingProgress | undefined): void {
  if (progress !== undefined && progress.comicId === state.comicId && progress.chapterId === state.chapterId) {
    progress.completed = state.isRead
  }
}

function editedChapterState(mutation: ChapterReadMutation, old: ChapterReadingState | undefined,
  recent: ReadingProgress | undefined, identity?: SyncReadingSource, detached: boolean = false): ChapterReadingState {
  const state: ChapterReadingState = { comicId: mutation.comicId, chapterId: mutation.chapterId,
    sourceIdentity: identity ?? old?.sourceIdentity,
    position: detached && old?.position !== undefined ? copyReadingProgress(old.position) : old?.position,
    isRead: mutation.isRead, bookmarked: old?.bookmarked, updatedAt: Date.now() }
  if (!mutation.isRead && state.position !== undefined) {
    const previous = state.position
    state.position = { comicId: previous.comicId, chapterId: previous.chapterId,
      pageIndex: 0, totalPages: previous.totalPages,
      progressRatio: previous.totalPages > 0 ? 1 / previous.totalPages : 0,
      completed: false, updatedAt: previous.updatedAt, columnMode: previous.columnMode }
  }
  if (!mutation.isRead && recent !== undefined && recent.chapterId === mutation.chapterId) {
    recent.pageId = undefined
    recent.pageIndex = 0
    recent.progressRatio = recent.totalPages > 0 ? 1 / recent.totalPages : 0
  }
  projectChapterCompletion(state, state.position)
  projectChapterCompletion(state, recent)
  return state
}

export function alignSnapshotChapterCompletion(snapshot: ReaderSessionDocumentSnapshot): ReaderSessionDocumentSnapshot {
  const states = new Map<string, ChapterReadingState>()
  snapshot.chapters.forEach((state: ChapterReadingState): void => {
    states.set(chapterStateKey(state.comicId, state.chapterId), state)
    projectChapterCompletion(state, state.position)
  })
  snapshot.progress.forEach((progress: ReadingProgress): void => {
    const state = states.get(chapterStateKey(progress.comicId, progress.chapterId))
    if (state !== undefined) projectChapterCompletion(state, progress)
  })
  return snapshot
}

function readerSessionSnapshot(document: ReaderSessionDocument): ReaderSessionDocumentSnapshot {
  const progress = Array.isArray(document.progress) ? document.progress : []
  const sourceHistory: SourceReadHistoryEntry[] = []
  if (Array.isArray(document.sourceHistory)) {
    document.sourceHistory.forEach((entry: SourceReadHistoryEntry): void => {
      const copied = copySourceReadHistoryEntry(entry)
      if (copied !== undefined) sourceHistory.push(copied)
    })
  }
  const chapters: ChapterReadingState[] = (document.schemaVersion === 3 || document.schemaVersion === READER_PROGRESS_PERSISTENCE_SCHEMA_VERSION) &&
    Array.isArray(document.chapters) ? document.chapters : progress.map((row: ReadingProgress): ChapterReadingState => ({
      comicId: row.comicId, chapterId: row.chapterId, position: row,
      isRead: row.completed === true, updatedAt: row.updatedAt,
    }))
  const remoteHistory: RemoteReadHistoryEntry[] = []
  if (Array.isArray(document.remoteHistory)) {
    document.remoteHistory.forEach((entry: RemoteReadHistoryEntry): void => {
      const copied = copyRemoteReadHistoryEntry(entry)
      if (copied !== undefined) remoteHistory.push(copied)
    })
  }
  return alignSnapshotChapterCompletion({ progress, sourceHistory, remoteHistory, chapters,
    readingSessions: document.readingSessions ?? [] })
}

/** Backup replacement never reads legacy overrides from the receiving device. */
export function normalizeReaderSessionBackupPayload(payload: string): string {
  return encodeReaderBackupSnapshot(parseReaderBackupSnapshot(payload))
}

export function parseReaderBackupSnapshot(payload: string): ReaderSessionDocumentSnapshot {
  const document = JSON.parse(payload) as ReaderSessionDocument
  if (document.schemaVersion !== 1 && document.schemaVersion !== 2 && document.schemaVersion !== 3 &&
    document.schemaVersion !== READER_PROGRESS_PERSISTENCE_SCHEMA_VERSION) {
    throw new Error('Unsupported reader progress backup schema')
  }
  if (!Array.isArray(document.progress)) throw new Error('Invalid reader progress backup')
  return readerSessionSnapshot(document)
}

function encodeReaderBackupSnapshot(snapshot: ReaderSessionDocumentSnapshot): string {
  const normalized: ReaderSessionDocument = {
    schemaVersion: READER_PROGRESS_PERSISTENCE_SCHEMA_VERSION,
    progress: snapshot.progress, sourceHistory: snapshot.sourceHistory, chapters: snapshot.chapters,
    remoteHistory: snapshot.remoteHistory,
    readingSessions: snapshot.readingSessions,
  }
  return JSON.stringify(normalized)
}

/** Local outbox belongs to the same atomic commit as the corresponding page turn.
 * Backup export and replacement use the normalizer above, which omits it. */

function normalizeReaderSessionFilePath(filesDir: string): string {
  let dir = filesDir.trim()
  while (dir.length > 1 && dir.endsWith('/')) {
    dir = dir.substring(0, dir.length - 1)
  }
  return dir.length === 0 ? READER_PROGRESS_PERSISTENCE_FILE_NAME : `${dir}/${READER_PROGRESS_PERSISTENCE_FILE_NAME}`
}

export class AppFilesReaderSessionPersistenceAdapter implements ReaderSessionPersistenceAdapter {
  private readonly filePath: string
  private readonly filesDir: string
  private migrationPending: boolean = false
  private hasSnapshotBase: boolean = false
  private stagedDatabaseWrite?: ReaderDatabaseWrite

  constructor(filesDir: string) {
    this.filesDir = filesDir
    this.filePath = normalizeReaderSessionFilePath(filesDir)
  }

  load(): ReadingProgress[] {
    return this.loadDocument().progress
  }

  loadSourceHistory(): SourceReadHistoryEntry[] {
    return this.loadDocument().sourceHistory
  }

  loadRemoteHistory(): RemoteReadHistoryEntry[] {
    return this.loadDocument().remoteHistory ?? []
  }

  /** @throws 阅读历史读取或保存失败时向调用方传播。 */
  saveRemoteHistory(history: RemoteReadHistoryEntry[]): void {
    const document = this.loadDocument()
    document.remoteHistory = history
    this.saveDocument(document)
  }

  /** @throws 阅读进度读取或保存失败时向调用方传播。 */
  save(progress: ReadingProgress[]): void {
    const document = this.loadDocument()
    document.progress = progress
    this.saveDocument(document)
  }

  /** @throws 阅读历史读取或保存失败时向调用方传播。 */
  saveSourceHistory(history: SourceReadHistoryEntry[]): void {
    const document = this.loadDocument()
    document.sourceHistory = history
    this.saveDocument(document)
  }

  loadSnapshot(persistedText?: string | null): ReaderSessionDocumentSnapshot {
    return this.loadDocument(persistedText)
  }

  /** @throws 阅读快照保存失败时向调用方传播。 */
  saveSnapshot(snapshot: ReaderSessionDocumentSnapshot, pageTurns?: ChapterReadingState[], keepActions: boolean = false,
    turn?: ReaderTurnEdits): void {
    this.saveDocument(snapshot, pageTurns, keepActions, turn)
  }

  supportsPageTurnWrites(): boolean {
    return usesReaderDatabase(this.filesDir)
  }

  activityDatabase(): ReaderRdbStorage | undefined {
    return liveReaderStorage.get(this.filesDir)
  }

  async saveSnapshotAsync(snapshot: ReaderSessionDocumentSnapshot, token: number,
    pageTurns?: ChapterReadingState[], keepActions: boolean = false,
    turn?: ReaderTurnEdits): Promise<string> {
    if (usesReaderDatabase(this.filesDir)) {
      const key = 'rdb:' + token
      this.stagedDatabaseWrite = { key, snapshot, pageTurns, keepActions, turn }
      return key
    }
    throw new Error('reader_database_unavailable')
  }

  commitSnapshotAsync(token: string): void {
    if (BackupRestoreActivity.hasPendingRecovery()) {
      this.discardSnapshotAsync(token)
      throw new Error('sync_local_busy')
    }
    try {
      const staged = this.stagedDatabaseWrite
      if (staged?.key === token) {
        const database = liveReaderStorage.get(this.filesDir)
        if (database === undefined) throw new Error('reader_database_unavailable')
        database.save(staged.snapshot, staged.pageTurns, staged.keepActions, staged.turn)
        this.stagedDatabaseWrite = undefined
        return
      }
      fs.renameSync(token, this.filePath)
      this.migrationPending = false
      this.hasSnapshotBase = true
    } catch (error) {
      this.discardSnapshotAsync(token)
      throw error as Error
    }
  }

  discardSnapshotAsync(token: string): void {
    if (token.startsWith('rdb:')) {
      if (this.stagedDatabaseWrite?.key === token) this.stagedDatabaseWrite = undefined
      return
    }
    try {
      if (fs.accessSync(token)) fs.unlinkSync(token)
    } catch (_error) {
    }
  }

  requiresMigration(): boolean {
    return this.migrationPending
  }

  private loadDocument(persistedText?: string | null): ReaderSessionDocumentSnapshot {
    this.hasSnapshotBase = false
    const database = liveReaderStorage.get(this.filesDir)
    if (persistedText === undefined && database !== undefined) throw new Error('reader_scoped_read_required')
    let document: ReaderSessionDocument
    try {
      const text = persistedText === undefined ?
        (fs.accessSync(this.filePath) ? fs.readTextSync(this.filePath, { encoding: 'utf-8' }) : null) : persistedText
      document = text !== null
        ? JSON.parse(text) as ReaderSessionDocument
        : { schemaVersion: READER_PROGRESS_LEGACY_SCHEMA_VERSION, progress: [] }
    } catch (_error) {
      throw new Error('reader_progress_load_failed')
    }
    if (document === null || typeof document !== 'object' || Array.isArray(document) ||
      !Array.isArray(document.progress)) {
      throw new Error('Invalid reader progress persistence document')
    }
    if (document.schemaVersion !== READER_PROGRESS_LEGACY_SCHEMA_VERSION && document.schemaVersion !== 2 && document.schemaVersion !== 3 &&
      document.schemaVersion !== READER_PROGRESS_PERSISTENCE_SCHEMA_VERSION) {
      throw new Error(`Unsupported reader progress schema version: ${document.schemaVersion}`)
    }
    const snapshot = readerSessionSnapshot(document)
    snapshot.syncPositions = document.syncPositions
    snapshot.syncActions = document.syncActions
    if (document.schemaVersion !== READER_PROGRESS_PERSISTENCE_SCHEMA_VERSION) {
      const legacyPayload = document.schemaVersion <= 2
        ? readReaderRecords('legacy_overrides', () => new AppFilesChapterReadStatePersistenceAdapter(this.filesDir).load()) : undefined
      if (legacyPayload !== undefined && legacyPayload.length > 0) {
        const legacy = JSON.parse(legacyPayload) as LegacyChapterReadDocument
        if (legacy.schemaVersion === 1 && Array.isArray(legacy.overrides)) {
          legacy.overrides.forEach((row: ChapterReadStateOverride): void => {
            const found = snapshot.chapters.find((state: ChapterReadingState): boolean =>
              state.comicId === row.comicId && state.chapterId === row.chapterId)
            if (found !== undefined) {
              found.isRead = row.isRead
              found.updatedAt = row.updatedAt
            } else {
              snapshot.chapters.push({ comicId: row.comicId, chapterId: row.chapterId,
                isRead: row.isRead, updatedAt: row.updatedAt })
            }
          })
        }
      }
      // The store owns migration admission and retry; keep both original files until commit.
      alignSnapshotChapterCompletion(snapshot)
      this.migrationPending = true
    }
    return snapshot
  }

  /** @throws 阅读快照数据库不可用或写入失败时向调用方传播。 */
  private saveDocument(snapshot: ReaderSessionDocumentSnapshot, pageTurns?: ChapterReadingState[], keepActions: boolean = false,
    turn?: ReaderTurnEdits): void {
    if (BackupRestoreActivity.hasPendingRecovery()) {
      throw new Error('sync_local_busy')
    }
    const database = liveReaderStorage.get(this.filesDir)
    if (database === undefined) throw new Error('reader_database_unavailable')
    database.save(snapshot, pageTurns, keepActions, turn)
    this.migrationPending = false
    this.hasSnapshotBase = true
  }
}

interface ReaderDatabaseWrite {
  key: string
  snapshot: ReaderSessionDocumentSnapshot
  pageTurns?: ChapterReadingState[]
  keepActions: boolean
  turn?: ReaderTurnEdits
}

/** Complete in-memory reading state, used to seed or restore a session store. */
export interface ReaderSessionReadingSnapshot {
  progress: ReadingProgress[]
  sourceHistory: SourceReadHistoryEntry[]
  remoteHistory: RemoteReadHistoryEntry[]
  chapterStates: ChapterReadingState[]
  readingSessions: ReadingSessionRecord[]
}

// Only the shelf supplies membership. Other history consumers keep all books.
export interface ResumeShelfScope {
  additions?: ComicId[]
  isLoaded: (comicId: ComicId) => boolean
  // Only an add-only query set is eligible for a reusable proof.
  allPositionsKnown?: (queried: Set<ComicId>, growing?: boolean) => boolean
  filterStored: boolean
  select?: (ids: ComicId[]) => Set<ComicId>
}

// Most resume rows ask for one or three candidates. Keep the first few
// stable and sort the full snapshot only if filtering or a cutoff tie
// actually reaches the rest. No hidden candidate is permanently discarded.
class ResumeProgressOrder {
  private readonly snapshot: ReadingProgress[]
  private head: ReadingProgress[]
  readonly length: number

  constructor(rows: ReadingProgress[]) {
    this.snapshot = rows
    this.length = rows.length
    const size = 16
    if (rows.length <= size * 2) {
      this.head = rows.sort(newestProgressFirst)
      return
    }
    const recent = rows.slice(0, size).sort(newestProgressFirst)
    // The old order is a stable sort. At a tie keep earlier rows in
    // front so expanding the window never changes a visited candidate.
    for (let i = size; i < rows.length; i++) {
      const row = rows[i]
      if (row.updatedAt <= recent[size - 1].updatedAt) continue
      let j = size - 1
      while (j > 0 && row.updatedAt > recent[j - 1].updatedAt) {
        recent[j] = recent[j - 1]
        j--
      }
      recent[j] = row
    }
    this.head = recent
  }

  through(count: number): ReadingProgress[] {
    if (count > this.head.length && this.head !== this.snapshot) this.head = this.snapshot.sort(newestProgressFirst)
    return this.head
  }
}

function newestProgressFirst(a: ReadingProgress, b: ReadingProgress): number {
  return b.updatedAt - a.updatedAt
}

export abstract class ReaderSessionStore {
  private readonly readingSessions = new Set<ReadingSessionRecord>()
  private readonly readingSessionsByComic = new Map<ComicId, Set<ReadingSessionRecord>>()
  private lastTurnClock: number = 0
  private lastTurnTime: number = 0

  // After dismissal the latest chapter position is the resume point. Multiple
  // turns can share a clock tick. Keep their order without borrowing a remote
  // timestamp or carrying a future time across a system clock correction.
  protected timedPageTurn(progress: ReadingProgress): ReadingProgress {
    const copy = copyReadingProgress(progress)
    const now = Date.now()
    this.lastTurnTime = now < this.lastTurnClock ? now : Math.max(now, this.lastTurnTime + 1)
    this.lastTurnClock = now
    copy.updatedAt = this.lastTurnTime
    return copy
  }

  listReadingSessions(): ReadingSessionRecord[] {
    this.prepareReadingSessions()
    return Array.from(this.readingSessions).map((record: ReadingSessionRecord): ReadingSessionRecord => ({
      comicId: record.comicId, chapterId: record.chapterId, startedAt: record.startedAt,
      endedAt: record.endedAt, pagesRead: record.pagesRead,
    }))
  }

  listAllHistoryComicIds(): ComicId[] {
    const ids = new Set<ComicId>()
    this.listProgress().forEach((row: ReadingProgress): void => { ids.add(row.comicId) })
    this.listSourceHistory().forEach((row: SourceReadHistoryEntry): void => { ids.add(row.comicId) })
    this.listRemoteHistory().forEach((row: RemoteReadHistoryEntry): void => { ids.add(row.comicId) })
    return Array.from(ids)
  }

  snapshotReadingState(): ReaderSessionReadingSnapshot {
    return {
      progress: this.listProgress(),
      sourceHistory: this.listSourceHistory(),
      remoteHistory: this.listRemoteHistory(),
      chapterStates: this.listChapterStates(),
      readingSessions: this.listReadingSessions(),
    }
  }

  /** Replace the shared chapter/remote/session state from a snapshot. */
  protected restoreBaseReadingState(snapshot: ReaderSessionReadingSnapshot): void {
    this.chapterStates.clear()
    snapshot.chapterStates.forEach((state: ChapterReadingState): void => {
      this.chapterStates.set(chapterStateKey(state.comicId, state.chapterId), {
        comicId: state.comicId, chapterId: state.chapterId, sourceIdentity: state.sourceIdentity,
        position: state.position === undefined ? undefined : copyReadingProgress(state.position),
        isRead: state.isRead, bookmarked: state.bookmarked, updatedAt: state.updatedAt,
      })
    })
    this.remoteHistoryByComicId.clear()
    snapshot.remoteHistory.forEach((row: RemoteReadHistoryEntry): void => {
      const copied = copyRemoteReadHistoryEntry(row)
      if (copied !== undefined) this.remoteHistoryByComicId.set(copied.comicId, copied)
    })
    this.replaceReadingSessions(snapshot.readingSessions)
  }

  /** Replace every in-memory row with the snapshot. Persistent stores flush. */
  abstract restoreReadingState(snapshot: ReaderSessionReadingSnapshot): void

  addReadingSession(record: ReadingSessionRecord): void {
    const row: ReadingSessionRecord = { comicId: record.comicId, chapterId: record.chapterId,
      startedAt: record.startedAt, endedAt: record.endedAt, pagesRead: record.pagesRead }
    this.indexReadingSession(row)
    this.readingSessionAdded(row)
  }
  protected readingSessionAdded(_record: ReadingSessionRecord): void { this.chapterStatesChanged() }

  protected prepareReadingSessions(): void {}

  private indexReadingSession(row: ReadingSessionRecord): void {
    let work = this.readingSessionsByComic.get(row.comicId)
    if (work === undefined) {
      work = new Set<ReadingSessionRecord>()
      this.readingSessionsByComic.set(row.comicId, work)
    }
    work.add(row)
    this.readingSessions.add(row)
  }

  protected replaceReadingSessions(rows: ReadingSessionRecord[]): void {
    this.readingSessions.clear()
    this.readingSessionsByComic.clear()
    for (const row of rows) {
      this.indexReadingSession({ comicId: row.comicId, chapterId: row.chapterId, startedAt: row.startedAt,
        endedAt: row.endedAt, pagesRead: row.pagesRead })
    }
  }

  protected hasReadingSessions(comicId: ComicId): boolean {
    return this.readingSessionsByComic.has(comicId)
  }

  protected removeReadingSessions(comicIds: ComicId[]): void {
    for (const id of comicIds) {
      const records = this.readingSessionsByComic.get(id)
      if (records === undefined) continue
      for (const row of records) this.readingSessions.delete(row)
      this.readingSessionsByComic.delete(id)
    }
  }
  protected readonly chapterStates: Map<string, ChapterReadingState> = new Map<string, ChapterReadingState>()
  protected storedChapterState(comicId: ComicId, chapterId: ChapterId): ChapterReadingState | undefined {
    return this.chapterStates.get(chapterStateKey(comicId, chapterId))
  }
  protected readonly remoteHistoryByComicId: Map<ComicId, RemoteReadHistoryEntry> = new Map<ComicId, RemoteReadHistoryEntry>()
  abstract getProgress(comicId: ComicId): ReadingProgress | undefined
  abstract saveProgress(progress: ReadingProgress, sourceChapterTitle?: string, remote?: RemoteReadHistoryEntry): void
  abstract removeProgress(comicId: ComicId): void
  abstract listProgress(): ReadingProgress[]

  shelfPositions(comicIds: ComicId[]): Map<ComicId, ReadingProgress> {
    const result = new Map<ComicId, ReadingProgress>()
    for (const id of comicIds) {
      const position = this.getProgress(id)
      if (position !== undefined) result.set(id, position)
    }
    return result
  }

  latestMatchingProgress(matches: (progress: ReadingProgress) => boolean, limit: number = 1,
    shelf?: ResumeShelfScope): ReadingProgress[] {
    return this.matchNewestProgress(new ResumeProgressOrder(this.listProgress()), matches, limit, shelf)
  }

  // Preserve ties at the cutoff so the shelf can use its existing title tie-breaker.
  protected matchNewestProgress(order: ResumeProgressOrder, matches: (progress: ReadingProgress) => boolean,
    limit: number, shelf?: ResumeShelfScope): ReadingProgress[] {
    const latest: ReadingProgress[] = []
    let end = 0
    let persisted: Set<ComicId> | undefined = undefined
    for (let i = 0; i < order.length; i++) {
      const row = order.through(i + 1)[i]
      if (latest.length >= limit && row.updatedAt < latest[limit - 1].updatedAt) break
      // Opening history may have already loaded thousands of non-shelf
      // positions. Only ask for a block of keys when the first one is missing.
      if (shelf?.select !== undefined && !shelf.isLoaded(row.comicId)) {
        if (i >= end || persisted === undefined) {
          end = Math.min(order.length, i + 200)
          persisted = shelf.select(order.through(end).slice(i, end).map((item: ReadingProgress): ComicId => item.comicId))
        }
        if (!persisted.has(row.comicId)) continue
      }
      if (matches(row)) latest.push(row)
    }
    return latest
  }
  /** Metadata for a source item that has been read without being shelved. */
  abstract getSourceHistory(comicId: ComicId): SourceReadHistoryEntry | undefined
  // Source history owns the work identity and display metadata. The latest
  // saved page owns the resume chapter, including older mismatched rows.
  getSourceHistoryForResume(comicId: ComicId): SourceReadHistoryEntry | undefined {
    const progress = this.getProgress(comicId)
    return (progress === undefined ? undefined : this.sourceHistoryForPage(progress)) ?? this.getSourceHistory(comicId)
  }

  protected sourceHistoryForPage(progress: ReadingProgress, chapterTitle?: string): SourceReadHistoryEntry | undefined {
    const history = this.getSourceHistory(progress.comicId)
    if (history === undefined || history.chapterId === progress.chapterId) return undefined
    history.chapterId = progress.chapterId
    history.chapterTitle = chapterTitle
    return history
  }
  abstract saveSourceHistory(entry: SourceReadHistoryEntry): void
  abstract removeSourceHistory(comicId: ComicId): void
  abstract listSourceHistory(): SourceReadHistoryEntry[]
  /** Writes any queued update before the Reader route releases its session. */
  abstract flush(): boolean
  /** Non-blocking durability boundary for work that can wait. */
  async flushAsync(): Promise<boolean> { return this.flush() }

  commitChapterReadStates(mutations: ChapterReadMutation[], identity?: SyncReadingSource): ChapterReadCommitResult {
    let changedCount = 0
    const committed = this.commitUserMutation((): void => {
      changedCount = this.markChapterReadStates(mutations, identity)
    }, mutations.map((mutation: ChapterReadMutation): SyncReadingSignal => ({
      comicId: mutation.comicId, chapterId: mutation.chapterId, kind: mutation.isRead ? 'read' : 'unread', identity,
    })))
    return { committed, changedCount: committed ? changedCount : 0 }
  }

  async commitSelectedRead(mutations: ChapterReadMutation[], isCurrent: () => boolean): Promise<ChapterReadCommitResult> {
    if (!isCurrent()) return { committed: false, changedCount: 0 }
    return this.commitChapterReadStates(mutations)
  }

  isChapterBookmarked(comicId: ComicId, chapterId: ChapterId): boolean {
    return this.storedChapterState(comicId, chapterId)?.bookmarked === true
  }

  chapterReadingState(comicId: ComicId, chapterId: ChapterId): Readonly<ChapterReadingState> | undefined {
    return this.storedChapterState(comicId, chapterId)
  }

  commitChapterBookmark(comicId: ComicId, chapterId: ChapterId, bookmarked: boolean, identity?: SyncReadingSource): boolean {
    const committed = this.commitUserMutation((): void => {
      const key = chapterStateKey(comicId, chapterId)
      const old = this.storedChapterState(comicId, chapterId)
      this.chapterStates.set(key, { comicId, chapterId, position: old?.position,
        sourceIdentity: identity ?? old?.sourceIdentity,
        isRead: old?.isRead === true, bookmarked, updatedAt: old?.updatedAt ?? Date.now() })
      this.chapterStatesChanged([this.chapterStates.get(key) as ChapterReadingState])
    }, [{ comicId, chapterId, kind: bookmarked ? 'bookmark' : 'unbookmark', identity }])
    return committed
  }

  /** Transfer only resolved chapter identities. Existing destination progress wins;
   * the original history remains available after a shelf-only migration. */
  commitMigrationReadPlan(plan: MangaMigrationReadPlan): boolean {
    return this.commitUserMutation((): void => {
      let changed = false
      plan.states.forEach((state: MangaMigrationReadState): void => {
        const key = chapterStateKey(state.comicId, state.chapterId)
        const previous = this.storedChapterState(state.comicId, state.chapterId)
        if (previous?.isRead === true && (state.bookmarked !== true || previous.bookmarked === true)) return
        const next: ChapterReadingState = { comicId: state.comicId, chapterId: state.chapterId,
          isRead: previous?.isRead === true || state.isRead, position: previous?.position,
          bookmarked: previous?.bookmarked === true || state.bookmarked === true, updatedAt: state.updatedAt }
        projectChapterCompletion(next, next.position)
        projectChapterCompletion(next, this.getProgress(state.comicId))
        this.chapterStates.set(key, next)
        changed = true
      })
      if (changed) this.chapterStatesChanged()
      if (plan.progress !== undefined && this.getProgress(plan.progress.comicId) === undefined) {
        this.saveTransferredProgress(plan.progress)
      }
    }, [], Array.from(new Set(plan.states.map((state: MangaMigrationReadState): string => state.comicId)
      .concat(plan.progress === undefined ? [] : [plan.progress.comicId]))))
  }

  protected saveTransferredProgress(progress: ReadingProgress): void {
    this.saveProgress(progress)
  }

  protected commitUserMutation(mutation: () => void, _actions: SyncReadingSignal[] = [], _comicIds?: ComicId[]): boolean {
    mutation()
    return this.flush()
  }

  // A history entry feeds recents and the mini bar. Dismissing one does
  // not change what was read. Only explicitly confirmed erasure resets that
  // separate state. Both paths keep bookmarks and reading preferences.
  removeHistoryEntries(comicIds: ComicId[], clear: boolean = false, mode: HistoryRemoval = 'dismiss'): boolean {
    const ids = new Set(comicIds)
    return this.commitUserMutation((): void => {
      const changes = this.historyChapterEdits(ids, mode, this.listChapterStates(), [])
      for (const row of changes) this.chapterStates.set(chapterStateKey(row.comicId, row.chapterId), row)
      comicIds.forEach((comicId: ComicId): void => {
        this.removeProgress(comicId)
        this.removeSourceHistory(comicId)
        this.removeRemoteHistory(comicId)
      })
      if (mode === 'erase') this.removeReadingSessions(comicIds)
      this.chapterStatesChanged()
    })
  }

  /** Detached edits. A failed transaction must not mutate cached flags or
   * positions. Keep the source identity when its history entry goes away. */
  protected historyChapterEdits(ids: Set<ComicId>, mode: HistoryRemoval, rows: ChapterReadingState[],
    actions: SyncReadingSignal[]): ChapterReadingState[] {
    const edits = new Map<string, ChapterReadingState>()
    const now = Date.now()
    for (const row of rows) {
      if (!ids.has(row.comicId)) continue
      const key = chapterStateKey(row.comicId, row.chapterId)
      const state = this.chapterStates.get(key) ?? row
      const entry = this.getSourceHistory(row.comicId)
      const reset = mode === 'erase' && (state.isRead || state.position !== undefined)
      if (!reset && (entry === undefined || (state.sourceIdentity?.source === entry.sourceId &&
        state.sourceIdentity.work === entry.mangaId))) continue
      const identity: SyncReadingSource | undefined = entry === undefined ? state.sourceIdentity :
        { source: entry.sourceId, work: entry.mangaId }
      if (reset) actions.push({ comicId: row.comicId, chapterId: row.chapterId, kind: 'erase-progress', identity })
      edits.set(key, { comicId: row.comicId, chapterId: row.chapterId, sourceIdentity: identity,
        bookmarked: state.bookmarked, isRead: reset ? false : state.isRead,
        position: reset ? undefined : state.position, updatedAt: reset ? now : state.updatedAt })
    }
    // Some older imports have only a work-level page. Save that one page
    // before removing the last reference to it. A sync stub has no page.
    if (mode === 'dismiss') {
      const positions: ReadingProgress[] = []
      for (const id of ids) {
        const position = this.getProgress(id)
        if (position !== undefined && position.totalPages > 0) positions.push(position)
      }
      this.prepareUpdateChapterStates(positions)
      for (const progress of positions) {
        const key = chapterStateKey(progress.comicId, progress.chapterId)
        const state = edits.get(key) ?? this.storedChapterState(progress.comicId, progress.chapterId)
        if (state?.position !== undefined) continue
        const entry = this.getSourceHistory(progress.comicId)
        edits.set(key, { comicId: progress.comicId, chapterId: progress.chapterId,
          isRead: state?.isRead ?? progress.completed, bookmarked: state?.bookmarked,
          sourceIdentity: entry === undefined ? state?.sourceIdentity : { source: entry.sourceId, work: entry.mangaId },
          position: copyReadingProgress(progress), updatedAt: state?.updatedAt ?? progress.updatedAt })
      }
    }
    return Array.from(edits.values())
  }

  getRemoteHistory(comicId: ComicId): RemoteReadHistoryEntry | undefined {
    this.prepareRemoteHistory()
    const entry = this.remoteHistoryByComicId.get(comicId)
    return entry === undefined ? undefined : copyRemoteReadHistoryEntry(entry)
  }

  saveRemoteHistory(entry: RemoteReadHistoryEntry): void {
    this.prepareRemoteHistory()
    const copied = copyRemoteReadHistoryEntry(entry)
    if (copied === undefined) return
    this.remoteHistoryByComicId.set(copied.comicId, copied)
    this.remoteHistoryChanged(false)
  }

  removeRemoteHistory(comicId: ComicId): void {
    this.prepareRemoteHistory()
    if (this.remoteHistoryByComicId.delete(comicId)) this.remoteHistoryChanged(true)
  }

  listRemoteHistory(): RemoteReadHistoryEntry[] {
    this.prepareRemoteHistory()
    const entries: RemoteReadHistoryEntry[] = []
    this.remoteHistoryByComicId.forEach((entry: RemoteReadHistoryEntry): void => {
      const copied = copyRemoteReadHistoryEntry(entry)
      if (copied !== undefined) entries.push(copied)
    })
    return entries
  }

  protected remoteHistoryChanged(_immediate: boolean): void {}

  protected prepareRemoteHistory(): void {}

  getComicProgress(comic: Comic): ReadingProgress | undefined {
    return currentComicReadingProgress(comic, this.getProgress(comic.id))
  }

  getChapterProgress(comicId: ComicId, chapterId: ChapterId): ReadingProgress | undefined {
    return this.storedChapterState(comicId, chapterId)?.position
  }

  lastChapterProgress(comicId: ComicId): ReadingProgress | undefined {
    let latest: ReadingProgress | undefined
    for (const row of this.chapterStates.values()) {
      if (row.comicId === comicId && row.position !== undefined &&
        (latest === undefined || row.position.updatedAt >= latest.updatedAt)) latest = row.position
    }
    return latest
  }

  /** Anchor both saved positions to existing page IDs before replacing a local archive
   * page list. After publication, normalize indexes without changing read time. */
  reconcileLocalArchivePositions(comicId: ComicId, chapterId: ChapterId, pageIds: string[],
    normalize: boolean): boolean {
    const rows: ReadingProgress[] = []
    const recent = this.getProgress(comicId)
    if (recent !== undefined && recent.chapterId === chapterId) rows.push(recent)
    const chapter = this.getChapterProgress(comicId, chapterId)
    if (chapter !== undefined) rows.push(chapter)
    if (normalize && rows.some((row: ReadingProgress): boolean => row.pageId === undefined || !pageIds.includes(row.pageId))) return false
    if (!normalize && rows.length !== pageIds.length) return false
    if (rows.length === 0) return true
    return this.commitUserMutation((): void => {
      rows.forEach((row: ReadingProgress, index: number): void => {
        if (!normalize) {
          row.pageId = pageIds[index]
        } else {
          const nextIndex = pageIds.indexOf(row.pageId as string)
          row.pageIndex = nextIndex
          row.totalPages = pageIds.length
          row.progressRatio = pageIds.length > 0 ? (nextIndex + 1) / pageIds.length : 0
        }
      })
      this.chapterStatesChanged()
    }, [], [comicId])
  }

  isChapterRead(comicId: ComicId, chapterId: ChapterId): boolean {
    return this.storedChapterState(comicId, chapterId)?.isRead === true
  }

  // These predicates live for one synchronous scan only. A saved first
  // page counts as started; the reading filter requires actual progress.
  protected chapterActivityLookup(comicId: ComicId, _scanSize: number = 0): (chapterId: ChapterId) => ChapterActivity {
    return (chapterId: ChapterId): ChapterActivity => chapterActivity(this.storedChapterState(comicId, chapterId))
  }

  chapterReadLookup(comicId: ComicId, scanSize: number = 0): (chapterId: ChapterId) => boolean {
    const lookup = this.chapterActivityLookup(comicId, scanSize)
    return (chapterId: ChapterId): boolean => lookup(chapterId) === 'read'
  }

  prepareShelfReadingFacts(_comics: Comic[]): boolean { return false }

  async prepareShelfReadingFactsAsync(_comics: Comic[], _isCurrent: () => boolean,
    _beforePublish?: () => Promise<void>): Promise<boolean> { return false }

  async prepareShelfPositions(_comicIds: ComicId[], _isCurrent: () => boolean): Promise<void> {}

  prepareHistory(_context: common.UIAbilityContext): Promise<void> | undefined { return undefined }

  protected shelfChapterFacts(_comicId: ComicId): ShelfChapterFacts | undefined { return undefined }

  /** Shelf rows consume the already prepared, scoped projection. Never hydrate
   * a catalog or query a chapter from a row builder just to display a title. */
  shelfResumeChapterTitle(comic: Comic, progress: ReadingProgress): string | undefined {
    if (comic.chapterCatalogDeferred !== true) {
      return comic.chapters.find((chapter: Chapter): boolean => chapter.id === progress.chapterId)?.title
    }
    const facts = this.shelfChapterFacts(comic.id)
    return facts?.resumeChapterId === progress.chapterId ? facts.resumeChapterTitle : undefined
  }

  latestCatalogDate(comic: Comic): number | undefined {
    if (comic.chapterCatalogDeferred === true) {
      const date = this.shelfChapterFacts(comic.id)?.latestDate
      return date !== undefined && date > 0 ? date : undefined
    }
    let latest: number | undefined
    for (const chapter of comic.chapters) {
      const date = chapter.dateUpload
      if (date !== undefined && Number.isFinite(date) && date > (latest ?? 0)) latest = date
    }
    return latest
  }

  hasStartedComic(comic: Comic): boolean {
    if (this.getProgress(comic.id) !== undefined) return true
    if (comic.chapterCatalogDeferred === true) return this.shelfChapterFacts(comic.id)?.started === true
    const lookup = this.chapterActivityLookup(comic.id)
    return comic.chapters.some((chapter: Chapter): boolean => lookup(chapter.id) !== 'unread')
  }

  /** Total and unread labels share the same distinct catalog and completeness
   * rules. An imported work's old chapterCount can differ from its synced IDs. */
  shelfChapterCount(comic: Comic): number | undefined {
    const shared = comic.sourceMetadata?.sharedChapterIds
    if (comic.chapterCatalogDeferred === true) {
      const facts = this.shelfChapterFacts(comic.id)
      if (facts === undefined || facts.chapterCount === 0 || (shared === undefined && comic.chapterCount > facts.storedRows)) {
        return undefined
      }
      return facts.chapterCount
    }
    return this.loadedChapterIds(comic)?.size
  }

  private loadedChapterIds(comic: Comic): Set<ChapterId> | undefined {
    const shared = comic.sourceMetadata?.sharedChapterIds
    if (shared === undefined && comic.chapterCount > comic.chapters.length) return undefined
    const ids = new Set<ChapterId>(shared)
    if (shared === undefined) {
      for (const chapter of comic.chapters) ids.add(chapter.id)
    }
    return ids.size > 0 ? ids : undefined
  }

  unreadChapterCount(comic: Comic): number | undefined {
    if (comic.chapterCatalogDeferred === true) {
      const count = this.shelfChapterCount(comic)
      return count === undefined ? undefined : count - (this.shelfChapterFacts(comic.id)?.readCount ?? 0)
    }
    const chapterIds = this.loadedChapterIds(comic)
    if (chapterIds === undefined) return undefined
    const isRead = this.chapterReadLookup(comic.id, chapterIds.size)
    let unread = 0
    chapterIds.forEach((chapterId: ChapterId): void => {
      if (!isRead(chapterId)) unread += 1
    })
    return unread
  }

  prepareWorkChapterStates(_comicId: ComicId): void {}

  prepareUpdateChapterStates(_updates: ChapterStateLookup[]): void {}

  chapterDisplayFlags(comicId: ComicId): (chapterId: ChapterId) => ChapterReadingFlags | undefined {
    return (chapterId: ChapterId): ChapterReadingFlags | undefined =>
      this.chapterStates.get(chapterStateKey(comicId, chapterId))
  }

  listChapterStates(comicId?: ComicId): ChapterReadingState[] {
    const states = Array.from(this.chapterStates.values())
    return comicId === undefined ? states : states.filter((state: ChapterReadingState): boolean => state.comicId === comicId)
  }

  comicReadingState(comic: Comic): ComicReadingState {
    const shared = comic.sourceMetadata?.sharedChapterIds
    if (comic.chapterCatalogDeferred === true) {
      const facts = this.shelfChapterFacts(comic.id)
      if (facts !== undefined && facts.chapterCount > 0 && facts.chapterCount === facts.readCount &&
        (shared !== undefined || comic.chapterCount <= facts.storedRows)) return 'completed'
      return facts?.reading === true ? 'reading' : 'unread'
    }
    const ids = shared ?? comic.chapters.map((chapter: Chapter): ChapterId => chapter.id)
    let completed = ids.length > 0 && (shared !== undefined || comic.chapterCount <= ids.length)
    let reading = false
    const lookup = this.chapterActivityLookup(comic.id)
    for (const id of ids) {
      const state = lookup(id)
      if (state !== 'read') completed = false
      if (state === 'reading' || state === 'read') reading = true
      if (reading && !completed) return 'reading'
    }
    return completed ? 'completed' : 'unread'
  }

  markChapterReadState(comicId: ComicId, chapterId: ChapterId, isRead: boolean): void {
    this.markChapterReadStates([{ comicId, chapterId, isRead }])
  }

  markChapterReadStates(mutations: ChapterReadMutation[], identity?: SyncReadingSource): number {
    let changed = 0
    mutations.forEach((mutation: ChapterReadMutation): void => {
      if (mutation.comicId.length === 0 || mutation.chapterId.length === 0) return
      const key = chapterStateKey(mutation.comicId, mutation.chapterId)
      const old = this.storedChapterState(mutation.comicId, mutation.chapterId)
      const state = editedChapterState(mutation, old, this.getProgress(mutation.comicId), identity)
      this.chapterStates.set(key, state)
      changed += 1
    })
    if (changed > 0) this.chapterStatesChanged(mutations.map((mutation: ChapterReadMutation): ChapterReadingState =>
      this.chapterStates.get(chapterStateKey(mutation.comicId, mutation.chapterId)) as ChapterReadingState)
      .filter((state: ChapterReadingState): boolean => state !== undefined))
    return changed
  }

  protected recordChapterProgress(progress: ReadingProgress): ChapterReadingState {
    const key = chapterStateKey(progress.comicId, progress.chapterId)
    const old = this.storedChapterState(progress.comicId, progress.chapterId)
    const history = this.getSourceHistory(progress.comicId)
    const identity: SyncReadingSource | undefined = history === undefined ? old?.sourceIdentity :
      { source: history.sourceId, work: history.mangaId }
    // A Suwayomi position competes with the other reader's last page turn.
    // Reopening that same page advances recency only. Keep the chapter clock
    // aligned with the page write staged by ReaderRdbStorage, even after ACK.
    let position = progress
    if (progress.comicId.startsWith('suwayomi:') && old?.position?.pageIndex === progress.pageIndex) {
      position = copyReadingProgress(progress)
      position.updatedAt = old.position.updatedAt
    }
    const state: ChapterReadingState = { comicId: progress.comicId, chapterId: progress.chapterId,
      sourceIdentity: identity, position, isRead: old?.isRead === true || progress.completed === true,
      bookmarked: old?.bookmarked,
      updatedAt: progress.updatedAt }
    this.chapterStates.set(key, state)
    return state
  }

  protected chapterStatesChanged(_chapters?: ChapterReadingState[]): void {}

  /**
   * RDR-004-B: resolve a one-shot chapter open intent into the initial page.
   * `start` is the chapter's first page, `end` its last (0 while a session has
   * no pages yet, so an unavailable placeholder is never consumed as a real
   * end landing), and `resume` keeps the existing stored position.
   */
  openPageIndex(config: ReaderSessionConfig, intent: ReaderChapterOpenIntent): number {
    if (intent === 'start') {
      return 0
    }
    if (intent === 'end') {
      return config.totalPages > 0 ? config.totalPages - 1 : 0
    }
    return this.restorePageIndex(config)
  }

  restorePageIndex(config: ReaderSessionConfig): number {
    const local = this.getChapterProgress(config.comicId, config.chapterId)
    const remote = config.suwayomiResume
    const progress = remote && remote.comicId === config.comicId && remote.chapterId === config.chapterId &&
      (!local || remote.updatedAt > local.updatedAt) ? remote : local
    if (progress === undefined) {
      return 0
    }
    if (config.deferredLocalArchive === true && config.totalPages === 0) {
      return Math.max(0, progress.pageIndex)
    }
    return readingProgressPageIndex(progress, config.totalPages, config.pageIds)
  }

  restoreColumnMode(
    config: ReaderSessionConfig,
    fallback: 'odd_left' | 'even_left',
  ): 'odd_left' | 'even_left' {
    const progress = this.getChapterProgress(config.comicId, config.chapterId)
    if (progress === undefined) {
      return fallback
    }
    return progress.columnMode === 'even_left' ? 'even_left' :
      (progress.columnMode === 'odd_left' ? 'odd_left' : fallback)
  }
}

export class InMemoryReaderSessionStore extends ReaderSessionStore {
  private readonly progressByComicId: Map<ComicId, ReadingProgress> = new Map<ComicId, ReadingProgress>()
  private readonly sourceHistoryByComicId: Map<ComicId, SourceReadHistoryEntry> = new Map<ComicId, SourceReadHistoryEntry>()

  getProgress(comicId: ComicId): ReadingProgress | undefined {
    return this.progressByComicId.get(comicId)
  }

  protected saveTransferredProgress(progress: ReadingProgress): void {
    const copied = JSON.parse(JSON.stringify(progress)) as ReadingProgress
    this.progressByComicId.set(copied.comicId, copied)
    this.recordChapterProgress(copied)
  }

  saveProgress(progress: ReadingProgress, sourceChapterTitle?: string, remote?: RemoteReadHistoryEntry): void {
    const copied = this.timedPageTurn(progress)
    copied.completed = this.isChapterRead(progress.comicId, progress.chapterId) || progress.completed
    this.progressByComicId.set(progress.comicId, copied)
    const history = this.sourceHistoryForPage(copied, sourceChapterTitle)
    if (history !== undefined) this.sourceHistoryByComicId.set(copied.comicId, history)
    this.recordChapterProgress(copied)
    if (remote?.comicId === progress.comicId && remote.chapterId === progress.chapterId) this.saveRemoteHistory(remote)
  }

  removeProgress(comicId: ComicId): void {
    this.progressByComicId.delete(comicId)
  }

  listProgress(): ReadingProgress[] {
    const out: ReadingProgress[] = []
    this.progressByComicId.forEach((progress: ReadingProgress) => {
      out.push(progress)
    })
    return out
  }

  getSourceHistory(comicId: ComicId): SourceReadHistoryEntry | undefined {
    const entry = this.sourceHistoryByComicId.get(comicId)
    return entry === undefined ? undefined : copySourceReadHistoryEntry(entry)
  }

  saveSourceHistory(entry: SourceReadHistoryEntry): void {
    const copied = copySourceReadHistoryEntry(entry)
    if (copied !== undefined) {
      this.sourceHistoryByComicId.set(copied.comicId, copied)
    }
  }

  removeSourceHistory(comicId: ComicId): void {
    this.sourceHistoryByComicId.delete(comicId)
  }

  listSourceHistory(): SourceReadHistoryEntry[] {
    const out: SourceReadHistoryEntry[] = []
    this.sourceHistoryByComicId.forEach((entry: SourceReadHistoryEntry): void => {
      const copied = copySourceReadHistoryEntry(entry)
      if (copied !== undefined) {
        out.push(copied)
      }
    })
    return out
  }

  restoreReadingState(snapshot: ReaderSessionReadingSnapshot): void {
    this.progressByComicId.clear()
    snapshot.progress.forEach((progress: ReadingProgress): void => {
      this.progressByComicId.set(progress.comicId, copyReadingProgress(progress))
    })
    this.sourceHistoryByComicId.clear()
    snapshot.sourceHistory.forEach((entry: SourceReadHistoryEntry): void => {
      const copied = copySourceReadHistoryEntry(entry)
      if (copied !== undefined) this.sourceHistoryByComicId.set(copied.comicId, copied)
    })
    this.restoreBaseReadingState(snapshot)
  }

  flush(): boolean {
    return true
  }
}

// Deferred reads happen after startup, often outside the migration and flush handlers.
// Record only the operation, never the title, remote path, SQL or record. Keep the
// original error so the caller can abort and a later read can retry without a cached miss.
function readReaderRecords<T>(operation: string, read: () => T): T {
  try {
    return read()
  } catch (error) {
    DiagnosticLogger.warn('reader_session_store', 'read_failed', '[ReaderProgress] step=' + operation)
    throw error as Error
  }
}

interface RecentShelfPage {
  keys: RecentPositionKey[]
  current?: () => boolean
}

export type StartupPositionReceiver = (works: Comic[], rows: ReadingProgress[], recent?: RecentShelfPage) => void

// A page save, transfer, delete, restore or incoming sync replaces the
// resident row. Keep insertion order for snapshots, and a separate newest
// view only for resume. Membership and chapter checks always run live.
class ResidentPositions {
  private rows = new Map<ComicId, ReadingProgress>()
  private newestRows?: ResumeProgressOrder

  // Storage order breaks timestamp ties. Keep each live edit in the old
  // slot, append new turns, and never restore a position removed mid-read.
  mergeStored(stored: ReadingProgress[], queried: Set<ComicId>): void {
    const ordered = new Map<ComicId, ReadingProgress>()
    for (const row of stored) {
      if (!queried.has(row.comicId) || this.rows.has(row.comicId)) ordered.set(row.comicId, row)
    }
    this.rows.forEach((row: ReadingProgress, id: ComicId): void => { ordered.set(id, row) })
    this.rows = ordered
    this.newestRows = undefined
  }

  get(id: ComicId): ReadingProgress | undefined {
    return this.rows.get(id)
  }

  has(id: ComicId): boolean {
    return this.rows.has(id)
  }

  set(id: ComicId, row: ReadingProgress): void {
    this.newestRows = undefined
    this.rows.set(id, row)
  }

  delete(id: ComicId): void {
    if (this.rows.delete(id)) this.newestRows = undefined
  }

  clear(): void {
    this.newestRows = undefined
    this.rows.clear()
  }

  forEach(visit: (row: ReadingProgress, id: ComicId) => void): void {
    this.rows.forEach(visit)
  }

  newest(): ResumeProgressOrder {
    if (this.newestRows === undefined) this.newestRows = new ResumeProgressOrder(Array.from(this.rows.values()))
    return this.newestRows
  }
}

export class PersistentReaderSessionStore extends ReaderSessionStore {
  private readonly adapter: ReaderSessionPersistenceAdapter
  private readonly progressByComicId = new ResidentPositions()
  // A reference is an add-only set of both hits and confirmed misses.
  // A shelf that verified every key may reuse that proof until a reset.
  private queriedPositions = new Set<ComicId>()
  private readonly queriedSourceHistory = new Set<ComicId>()
  private deferredReadingDatabase?: ReaderRdbStorage
  private recentShelfHead?: RecentShelfPage
  private positionsComplete: boolean = true
  private sourceHistoryComplete: boolean = true
  private remoteHistoryComplete: boolean = true
  // Track edits only for the lifetime of each background read. An empty
  // live slot can mean a committed deletion, not a gap to fill from disk.
  private readonly pendingRemoteReads = new Set<Set<ComicId>>()
  private readingSessionsComplete: boolean = true
  private syncPositionsComplete: boolean = true
  private syncActionsComplete: boolean = true
  // A published outbox and a published receipt set are both immutable.
  // Only a successful commit can prove that no matching actions remain.
  private checkedActions = new WeakMap<SyncReadingActionCapture[], SyncReadingActionScope>()
  private observedActions = new WeakMap<SyncReadingActionCapture[], ObservedChapterActions>()
  private readonly sourceHistoryByComicId: Map<ComicId, SourceReadHistoryEntry> = new Map<ComicId, SourceReadHistoryEntry>()
  private readonly pendingPageTurns: Map<string, ChapterReadingState> = new Map<string, ChapterReadingState>()
  private readonly pendingSourceHistory: Set<ComicId> = new Set<ComicId>()
  private readonly pendingRemoteHistory: Set<ComicId> = new Set<ComicId>()
  private readonly shelfFacts = new Map<ComicId, ShelfChapterFacts>()
  private deferredChapterDatabase?: ReaderRdbStorage
  private recentChapterDisplayFlags?: RecentChapterDisplayFlags
  private readonly loadedChapterWorks = new Set<ComicId>()
  private readonly missingChapters = new Set<string>()
  private cloudChaptersReady: boolean = false
  private committedReadingRevision: number = 0
  private needsFullSnapshot: boolean = false
  private pendingReadingSessions: ReadingSessionRecord[] = []
  private persistTimerId: number = -1
  private persistPending: boolean = false
  private persistRevision: number = 0
  private persistBarrier: number = 0
  private asyncPersistActive: boolean = false
  private chapterWrite?: Promise<void>
  private asyncPersistQueued: boolean = false
  private asyncPersistWaiters: Array<() => void> = []
  private activePersistPromise: Promise<void> | undefined = undefined
  private deviceSyncRevision: number = 0
  private syncPositions: SyncReadingCapture[] = []
  private syncActions: SyncReadingActionCapture[] = []
  // Action captures are immutable after publication. Only the exact array read
  // from RDB or accepted after commit can leave the three action tables intact.
  private persistedActions?: SyncReadingActionCapture[]

  constructor(adapter: ReaderSessionPersistenceAdapter) {
    super()
    this.adapter = adapter
    this.restoreSnapshot()
    this.flushPendingMigration()
  }

  currentDeviceSyncRevision(): number {
    return this.deviceSyncRevision
  }

  /** @throws 历史标识查询失败时中止清空，不以空列表替代。 */
  listAllHistoryComicIds(): ComicId[] {
    const database = this.adapter.activityDatabase?.()
    if (database !== undefined) return database.allHistoryComicIds()
    return super.listAllHistoryComicIds()
  }

  prepareShelfReadingFacts(comics: Comic[]): boolean {
    const database = this.adapter.activityDatabase?.()
    if (database === undefined) return false
    const ids = comics.filter((comic: Comic): boolean => comic.chapterCatalogDeferred === true)
      .map((comic: Comic): ComicId => comic.id)
    try {
      for (const row of database.readShelfChapterFacts(ids)) this.shelfFacts.set(row.comicId, row)
      return true
    } catch (error) {
      DiagnosticLogger.exception('reader_session_store', 'shelf_facts_failed', error as Error)
      return false
    }
  }

  /** @throws 阅读统计查询失败时交由书架加载流程处理。 */
  async prepareShelfReadingFactsAsync(comics: Comic[], isCurrent: () => boolean,
    beforePublish?: () => Promise<void>): Promise<boolean> {
    const database = this.adapter.activityDatabase?.()
    if (database === undefined) return false
    const ids = comics.filter((comic: Comic): boolean => comic.chapterCatalogDeferred === true)
      .map((comic: Comic): ComicId => comic.id)
    const facts = await database.readShelfChapterFactsAsync(ids, isCurrent)
    if (beforePublish !== undefined && isCurrent() && this.adapter.activityDatabase?.() === database) await beforePublish()
    if (isCurrent() && this.adapter.activityDatabase?.() === database) {
      for (const row of facts) this.shelfFacts.set(row.comicId, row)
    }
    return true
  }

  /** @throws 阅读位置查询失败时交由书架加载流程处理。 */
  async prepareShelfPositions(comicIds: ComicId[], isCurrent: () => boolean): Promise<void> {
    const database = this.deferredReadingDatabase
    if (database === undefined || this.positionsComplete) return
    const missing = comicIds.filter((id: ComicId): boolean => !this.queriedPositions.has(id) && !this.progressByComicId.has(id))
    const rows = await database.readShelfPositionsAsync(missing, isCurrent)
    if (!isCurrent() || this.positionsComplete || this.deferredReadingDatabase !== database) return
    this.mergeShelfPositions(missing, rows)
  }

  // The worker started before Index acquired the app's reader. Never seed a
  // replacement session, a pending turn or a committed sync with older rows.
  acceptStartupPositions(database: ReaderRdbStorage, works: Comic[], rows: ReadingProgress[], recent?: RecentShelfPage): void {
    if (this.deferredReadingDatabase !== database || this.positionsComplete || this.persistBarrier !== 0 ||
      this.persistRevision !== 0 || this.committedReadingRevision !== 0) return
    this.mergeShelfPositions(works.map((comic: Comic): ComicId => comic.id), rows)
    if (recent?.current !== undefined) this.recentShelfHead = recent
  }

  finishStartupPositions(): void {
    if (this.recentShelfHead?.current !== undefined) this.recentShelfHead = undefined
  }

  private mergeShelfPositions(missing: ComicId[], rows: ReadingProgress[]): void {
    for (const row of rows) {
      if (!this.queriedPositions.has(row.comicId) && !this.progressByComicId.has(row.comicId)) {
        this.progressByComicId.set(row.comicId, row)
      }
    }
    for (const id of missing) this.queriedPositions.add(id)
  }

  /** @throws 历史快照加载失败时交由页面记录。 */
  prepareHistory(context: common.UIAbilityContext): Promise<void> | undefined {
    const database = this.deferredReadingDatabase
    if (database === undefined || (this.positionsComplete && this.sourceHistoryComplete && this.remoteHistoryComplete)) {
      return undefined
    }
    return this.prepareMissingHistory(context, database)
  }

  /** A flush may invalidate an in-flight snapshot without hydrating the
   * other tables. Retry once off the UI thread, only for still missing data.
   * @throws 重读仍失败时沿用页面现有的读取失败处理。 */
  private async prepareMissingHistory(context: common.UIAbilityContext, database: ReaderRdbStorage): Promise<void> {
    for (let attempt = 0; attempt < 2; attempt++) {
      if (this.deferredReadingDatabase !== database) return
      const positions = !this.positionsComplete
      const sources = !this.sourceHistoryComplete
      const remotes = !this.remoteHistoryComplete
      if (!positions && !sources && !remotes) return
      const barrier = this.persistBarrier
      const changed = new Set<ComicId>()
      if (remotes) this.pendingRemoteReads.add(changed)
      let snapshot: ReaderHistorySnapshot
      try {
        snapshot = await loadReaderHistorySnapshot(context, positions, sources, remotes)
      } catch (error) {
        if (attempt > 0) throw error as Error
        DiagnosticLogger.warn('reader_session_store', 'read_failed', '[ReaderProgress] step=retry_history_snapshot')
        continue
      } finally {
        this.pendingRemoteReads.delete(changed)
      }
      if (this.deferredReadingDatabase !== database) return
      if (this.persistBarrier !== barrier) continue
      if (positions) this.prepareAllPositions(snapshot.progress)
      if (sources) this.prepareSourceHistory(snapshot.sourceHistory)
      if (remotes) this.prepareRemoteHistory(snapshot.remoteHistory, changed)
      return
    }
  }

  protected shelfChapterFacts(comicId: ComicId): ShelfChapterFacts | undefined {
    return this.shelfFacts.get(comicId)
  }

  protected storedChapterState(comicId: ComicId, chapterId: ChapterId): ChapterReadingState | undefined {
    const key = chapterStateKey(comicId, chapterId)
    const cached = this.chapterStates.get(key)
    const database = this.deferredChapterDatabase
    if (cached !== undefined || database === undefined || this.loadedChapterWorks.has(comicId) ||
      this.missingChapters.has(key)) return cached
    const rows = readReaderRecords('chapter', () => database.readChapters(comicId, chapterId))
    const row = rows[rows.length - 1]
    if (row === undefined) this.missingChapters.add(key)
    else this.chapterStates.set(key, row)
    return row
  }

  lastChapterProgress(comicId: ComicId): ReadingProgress | undefined {
    const database = this.deferredChapterDatabase
    if (database === undefined) return super.lastChapterProgress(comicId)
    const id = readReaderRecords('last_chapter', () => database.lastPositionChapter(comicId))
    return id === undefined ? undefined : this.getChapterProgress(comicId, id)
  }

  /** Only fill gaps. A pending page turn or a committed sync already present
   * in the reader takes priority over the persisted chapter.
   * @throws 批量读取失败时保留逐章重试能力。 */
  prepareUpdateChapterStates(updates: ChapterStateLookup[]): void {
    const database = this.deferredChapterDatabase
    if (database === undefined) return
    const missing = new Map<string, ChapterStateLookup>()
    for (const row of updates) {
      if (this.loadedChapterWorks.has(row.comicId)) continue
      const key = chapterStateKey(row.comicId, row.chapterId)
      if (!this.chapterStates.has(key) && !this.missingChapters.has(key)) missing.set(key, row)
    }
    if (missing.size === 0) return
    const states = readReaderRecords('chapter', () => database.readUpdateChapterStates(Array.from(missing.values())))
    for (const state of states) this.chapterStates.set(chapterStateKey(state.comicId, state.chapterId), state)
    for (const key of missing.keys()) {
      if (!this.chapterStates.has(key)) this.missingChapters.add(key)
    }
  }

  prepareWorkChapterStates(comicId: ComicId): void {
    const database = this.deferredChapterDatabase
    if (database === undefined || this.loadedChapterWorks.has(comicId)) return
    this.loadChapterRows(readReaderRecords('work_chapters', () => database.readChapters(comicId)))
    this.loadedChapterWorks.add(comicId)
  }

  private displayFlagsForWork(comicId: ComicId, database: ReaderRdbStorage): RecentChapterDisplayFlags {
    if (this.recentChapterDisplayFlags?.comicId !== comicId) {
      const positions = new Map<ChapterId, boolean>()
      const flags = readReaderRecords('chapter_flags', () => database.readChapterDisplayFlags(comicId, positions))
      this.recentChapterDisplayFlags = { comicId, flags, positions }
    }
    return this.recentChapterDisplayFlags
  }

  protected chapterActivityLookup(comicId: ComicId, scanSize: number = 0): (chapterId: ChapterId) => ChapterActivity {
    const direct = super.chapterActivityLookup(comicId)
    const database = this.deferredChapterDatabase
    if (database === undefined || this.loadedChapterWorks.has(comicId)) return direct
    let recent = this.recentChapterDisplayFlags?.comicId === comicId ? this.recentChapterDisplayFlags : undefined
    const directLimit = 4
    let probes = 0
    return (chapterId: ChapterId): ChapterActivity => {
      // Most starts only need one row. Only prepare the work if the scan continues.
      if (recent === undefined) {
        if (scanSize <= directLimit && ++probes <= directLimit) return direct(chapterId)
        recent = this.displayFlagsForWork(comicId, database)
      }
      if (this.chapterStates.size > 0) {
        const live = this.chapterStates.get(chapterStateKey(comicId, chapterId))
        if (live !== undefined) return chapterActivity(live)
      }
      if (recent.flags.get(chapterId)?.isRead === true) return 'read'
      const advanced = recent.positions.get(chapterId)
      return advanced === undefined ? 'unread' : advanced ? 'reading' : 'started'
    }
  }

  chapterDisplayFlags(comicId: ComicId): (chapterId: ChapterId) => ChapterReadingFlags | undefined {
    const live = super.chapterDisplayFlags(comicId)
    const database = this.deferredChapterDatabase
    if (database === undefined || this.loadedChapterWorks.has(comicId)) return live
    const persisted = this.displayFlagsForWork(comicId, database).flags
    return (chapterId: ChapterId): ChapterReadingFlags | undefined => live(chapterId) ?? persisted.get(chapterId)
  }

  listChapterStates(comicId?: ComicId): ChapterReadingState[] {
    const database = this.deferredChapterDatabase
    if (database !== undefined) {
      if (comicId !== undefined) this.prepareWorkChapterStates(comicId)
      else {
        this.loadChapterRows(readReaderRecords('all_chapters', () => database.readChapters()))
        this.deferredChapterDatabase = undefined
      }
    }
    return super.listChapterStates(comicId)
  }

  /** Capture portable positions before ArkData starts overwriting the shared
   * table. Chapter rows of unrelated, device-only works stay on demand.
   * @throws 章节或阅读状态读取失败时中止云同步准备，不以空快照替代。 */
  async prepareCloudChapterStates(context: common.UIAbilityContext, guard: () => void): Promise<void> {
    // The native transfer updates the shared rows in place. Take the local
    // comparison snapshot before that happens, including unread cached positions.
    const positions = this.deferredReadingDatabase !== undefined && !this.positionsComplete
    const sourceHistory = this.deferredReadingDatabase !== undefined && !this.sourceHistoryComplete
    const chapters = this.deferredChapterDatabase !== undefined && !this.cloudChaptersReady
    if (!positions && !sourceHistory && !chapters) return
    const barrier = this.persistBarrier
    const revision = this.persistRevision
    const committedRevision = this.committedReadingRevision
    const check = (): void => {
      guard()
      if (barrier !== this.persistBarrier || revision !== this.persistRevision ||
        committedRevision !== this.committedReadingRevision) throw new Error('sync_local_busy')
    }
    const budget = new DeviceSyncSliceBudget(check, true)
    await budget.beforePayload()
    check()
    const snapshot = await loadCloudReadingSnapshot(context, positions, sourceHistory, chapters)
    await budget.beforePayload()
    check()
    hiTraceMeter.startTrace('KomaCloudAdoptReadingSnapshot', snapshot.chapters.length)
    try {
      if (positions) this.prepareAllPositions(snapshot.progress)
      if (sourceHistory) this.prepareSourceHistory(snapshot.sourceHistory)
      if (chapters && this.deferredChapterDatabase !== undefined && !this.cloudChaptersReady) {
        // The shared table has a unique (comic_id, chapter_id) key. Merge with
        // any chapters the reader loaded while the worker was active.
        for (const row of snapshot.chapters) {
          const key = chapterStateKey(row.comicId, row.chapterId)
          if (!this.chapterStates.has(key) && !this.missingChapters.has(key)) this.chapterStates.set(key, row)
        }
        this.cloudChaptersReady = true
      }
    } finally {
      hiTraceMeter.finishTrace('KomaCloudAdoptReadingSnapshot', snapshot.chapters.length)
    }
  }

  private loadChapterRows(rows: ChapterReadingState[]): void {
    const loaded = new Map<string, ChapterReadingState>()
    for (const row of rows) loaded.set(chapterStateKey(row.comicId, row.chapterId), row)
    loaded.forEach((row: ChapterReadingState, key: string): void => {
      if (!this.chapterStates.has(key)) this.chapterStates.set(key, row)
    })
  }

  /** Fetch only the deferred sides of the queue. An ordinary turn, sync or
   * restore can publish a newer side while this snapshot is being decoded.
   * @throws 读取、解码或复核失败时不发布任何一侧的部分结果。 */
  async prepareDeviceSyncOutbox(guard: () => void, focus?: SyncReadingSource): Promise<FocusedReadingOutbox | undefined> {
    const database = this.deferredReadingDatabase
    const read = database?.workers?.readOutbox
    if (read === undefined || (this.syncPositionsComplete && this.syncActionsComplete)) return undefined
    const oldPositions = this.syncPositions
    const oldActions = this.syncActions
    const check = (): void => {
      guard()
      if (this.deferredReadingDatabase !== database ||
        (!this.syncPositionsComplete && oldPositions !== this.syncPositions) ||
        (!this.syncActionsComplete && oldActions !== this.syncActions)) throw new Error('sync_local_busy')
    }
    // A pending flush can own a full replacement. Never feed it a work subset.
    const work = this.persistPending || this.asyncPersistActive || this.chapterWrite !== undefined ? undefined : focus
    const chunks = await read({ positions: !this.syncPositionsComplete, actions: !this.syncActionsComplete, focus: work })
    check()
    const budget = new DeviceSyncSliceBudget(check)
    const positions: SyncReadingCapture[] = []
    const actions: SyncReadingActionCapture[] = []
    for (const page of chunks.positions) {
      if (this.syncPositionsComplete) break
      positions.push(...JSON.parse(page) as SyncReadingCapture[])
      const pause = budget.yieldIfNeeded()
      if (pause !== undefined) await pause
    }
    for (const page of chunks.actions) {
      if (this.syncActionsComplete) break
      actions.push(...JSON.parse(page) as SyncReadingActionCapture[])
      const pause = budget.yieldIfNeeded()
      if (pause !== undefined) await pause
    }
    check()
    if (work !== undefined) {
      // A focused result belongs to this request only. The action pass may
      // await commits before the position pass, so recheck on both accesses.
      return {
        positions: (): SyncReadingCapture[] => {
          check()
          return this.syncPositionsComplete ? this.pendingDeviceSyncPositions() : positions
        },
        actions: (): SyncReadingActionCapture[] => {
          check()
          return this.syncActionsComplete ? this.pendingDeviceSyncActions() : actions
        }
      }
    }
    if (!this.syncPositionsComplete) {
      this.syncPositions = positions
      this.syncPositionsComplete = true
    }
    if (!this.syncActionsComplete) {
      this.syncActions = actions
      this.persistedActions = actions
      this.syncActionsComplete = true
    }
    return undefined
  }

  /** The suspend decision needs only the first unacknowledged ID, never
   * the operation bodies. A partial read cannot populate the full queue.
   * @throws 读取回执标识失败时保留原队列，交由下一次同步重试。 */
  hasPendingDeviceSyncReading(space: string, positionAck: (row: SyncReadingPositionId) => boolean,
    actionAck: (row: SyncCaptureId) => boolean): boolean {
    const database = this.deferredReadingDatabase
    const pending = !this.syncPositionsComplete && database !== undefined ?
      database.hasPendingPosition(space, positionAck) :
      this.syncPositions.some((row: SyncReadingCapture): boolean => row.space === space && !positionAck(row))
    if (pending) return true
    return !this.syncActionsComplete && database !== undefined ?
      database.hasPendingAction(space, actionAck) :
      this.syncActions.some((row: SyncReadingActionCapture): boolean => row.space === space && !actionAck(row))
  }

  pendingDeviceSyncPositions(): SyncReadingCapture[] {
    this.prepareSyncPositions()
    return this.syncPositions.slice()
  }

  pendingDeviceSyncActions(): SyncReadingActionCapture[] {
    this.prepareSyncActions()
    return this.syncActions.slice()
  }

  /** Each page needs the same chapter and whole-work IDs until a different
   * outbox is published. Don't pull edit values or version vectors into UI.
   * @throws 查询失败时不缓存空结果。 */
  observedDeviceSyncActions(source: string, work: string, chapter: string): string[] {
    const previous = this.observedActions.get(this.syncActions)
    if (previous !== undefined && previous.source === source && previous.work === work &&
      previous.chapter === chapter) return previous.ids.slice()
    const database = this.deferredReadingDatabase
    let ids: string[] = []
    if (!this.syncActionsComplete && database !== undefined) {
      ids = readReaderRecords('sync_outbox', () => database.observedActionIds(source, work, chapter))
    } else {
      for (const action of this.syncActions) {
        if (action.source === source && action.work === work &&
          (action.chapterId === '' || action.chapterId === chapter)) ids.push(action.id)
      }
    }
    this.observedActions.set(this.syncActions, { source, work, chapter, ids })
    return ids.slice()
  }

  /** Reload a replaced backup without flushing the pre-restore pending snapshot. */
  reload(): void {
    this.restoreSnapshot(true)
    this.flushPendingMigration()
  }

  /** The restore worker already loaded and normalized the committed documents. */
  applyCommittedSnapshot(snapshot: ReaderSessionDocumentSnapshot): void {
    this.restoreSnapshot(true, snapshot)
  }

  /** @throws 确认页位读取失败时停止本次回读。 */
  suwayomiUploadMatches(comicId: string, chapterId: string, page: number, time: number): boolean {
    return this.adapter.activityDatabase?.()?.suwayomiUploadMatches(comicId, chapterId, page, time) === true
  }

  // An in-flight fetch or edit began before the user erased local history.
  // Only a later explicit pull may read that server's progress back.
  private readonly suwayomiErases: Map<string, number> = new Map()

  suwayomiEraseRevision(comicId: string): number {
    return this.suwayomiErases.get(comicId) ?? 0
  }

  /** @throws 读取失败时让同步任务退出，待下次连接重试。 */
  pendingSuwayomi(server: string, comicId?: string): SuwayomiPending[] {
    const database = this.adapter.activityDatabase?.()
    if (!database || BackupRestoreActivity.isRestoring() || !this.flush()) throw new Error('reader_database_unavailable')
    return database.pendingSuwayomi(server, comicId)
  }

  /** @throws 数据库不可用时不允许覆盖服务器上的已读状态。 */
  queueSuwayomiRead(server: string, comicId: string, keys: string[], read: boolean): void {
    const database = this.adapter.activityDatabase?.()
    if (!database || BackupRestoreActivity.isRestoring() || !this.flush()) throw new Error('reader_database_unavailable')
    database.queueSuwayomiRead(server, comicId, keys, read)
  }

  /** @throws 未能隔离迟到回执时终止当前请求。 */
  fenceErasedSuwayomiUploads(rows: SuwayomiPending[], keepOverlap: boolean): void {
    // A genuine new turn after erase can still be waiting in the debounce
    // window. Persist it before matching this older upload's receipt.
    if (!this.flush()) throw new Error('sync_local_busy')
    this.adapter.activityDatabase?.()?.fenceErasedSuwayomiUploads(rows, keepOverlap)
  }

  /** @throws 回执失败时保留待发记录，下次同步先对照服务端。 */
  acknowledgeSuwayomi(changes: SuwayomiPending[]): void {
    // A turn made during the network request may still be debounced. Commit it
    // before matching the receipt against the revision in the outbox.
    if (BackupRestoreActivity.isRestoring() || !this.flush()) throw new Error('sync_local_busy')
    this.adapter.activityDatabase?.()?.acknowledgeSuwayomiBatch(changes)
  }

  // Incoming rows carry no local user action. Publish only after the same
  // scoped RDB commit used to update the reader's chapter and resume records.
  /** @throws 本机事务失败时保留原有章节状态并中止合并。 */
  applySuwayomi(comicId: string, rows: ChapterReadingState[], recent?: ReadingProgress,
    history?: RemoteReadHistoryEntry): void {
    const database = this.adapter.activityDatabase?.()
    if (!database || BackupRestoreActivity.isRestoring() || !this.flush()) throw new Error('reader_database_unavailable')
    const changes: ReaderSessionDocumentSnapshot = { chapters: rows, progress: recent ? [recent] : [], sourceHistory: [] }
    const entry = history ? copyRemoteReadHistoryEntry(history) : undefined
    if (history && (entry?.kind !== 'suwayomi' || entry.comicId !== comicId ||
      entry.chapterId !== recent?.chapterId)) throw new Error('reader_remote_history_mismatch')
    if (entry) changes.remoteHistory = [entry]
    database.applySuwayomi(changes)
    if (entry) {
      this.remoteHistoryByComicId.set(comicId, entry)
      this.remoteEntryCommitted(comicId)
    }
    this.shelfFacts.delete(comicId)
    this.applyCommittedReadingRows([comicId], changes)
    this.deviceSyncRevision += 1
  }

  /** A committed Mihon link only replaces the affected works' recent records
   * and upserts their chapter states. The restore transaction flushed writes. */
  applyCommittedMihonLinks(comicIds: string[], snapshot: ReaderSessionDocumentSnapshot): void {
    this.applyCommittedReadingRows(comicIds, snapshot)
    this.deviceSyncRevision += 1
  }

  applyCommittedDeviceSyncEdits(scope: ReaderSyncWorkScope[], snapshot: ReaderSessionDocumentSnapshot): void {
    for (const work of scope) {
      for (const chapterId of work.chapterIds) {
        const key = chapterStateKey(work.comicId, chapterId)
        this.chapterStates.delete(key)
        this.missingChapters.delete(key)
      }
    }
    this.applyCommittedReadingRows(scope.map((work: ReaderSyncWorkScope): string => work.comicId), snapshot)
    this.syncPositions = snapshot.syncPositions ?? []
    this.syncActions = snapshot.syncActions ?? []
    this.persistedActions = this.syncActions
    this.syncPositionsComplete = true
    this.syncActionsComplete = true
  }

  /** @throws 云端阅读记录读取或合并失败时向同步流程传播。 */
  applyCloudReading(storage: ReaderRdbStorage, scope: ReaderSyncWorkScope[]): void {
    const before: ReaderSessionDocumentSnapshot = { progress: [], chapters: [], sourceHistory: [] }
    // A late native change may arrive without a complete pre-sync snapshot.
    // Fill only cache misses. A pending page turn or a known deletion wins.
    const comicIds = scope.map((item: ReaderSyncWorkScope): string => item.comicId)
    if (comicIds.length > 1) {
      this.preparePositions(comicIds)
      this.prepareSourceEntries(comicIds)
    }
    for (const item of scope) {
      const progress = this.getProgress(item.comicId)
      const history = this.getSourceHistory(item.comicId)
      if (progress !== undefined) before.progress.push(progress)
      if (history !== undefined) before.sourceHistory.push(history)
      const chapterIds = new Set(item.chapterIds)
      if (progress !== undefined) chapterIds.add(progress.chapterId)
      for (const chapterId of chapterIds) {
        const chapter = this.chapterStates.get(chapterStateKey(item.comicId, chapterId))
        if (chapter !== undefined) before.chapters.push(chapter)
      }
    }
    const received = storage.applyCloudReading(scope, before)
    for (const item of scope) {
      for (const chapterId of item.chapterIds) {
        const key = chapterStateKey(item.comicId, chapterId)
        this.chapterStates.delete(key)
        this.missingChapters.delete(key)
      }
    }
    this.applyCommittedReadingRows(comicIds, received)
    if (!this.persistPending) return
    // Retire a staged write made before the cloud commit. Preserve pending
    // turns in other chapters without making them the current position again.
    this.persistRevision += 1
    for (const item of scope) {
      for (const chapterId of item.chapterIds) {
        const key = chapterStateKey(item.comicId, chapterId)
        const pending = this.pendingPageTurns.get(key)
        if (pending === undefined) continue
        const applied = this.chapterStates.get(key)
        if (applied?.position !== undefined && applied.position === pending.position) this.pendingPageTurns.set(key, applied)
        else this.pendingPageTurns.delete(key)
      }
    }
  }

  private applyCommittedReadingRows(comicIds: string[], snapshot: ReaderSessionDocumentSnapshot): void {
    this.recentShelfHead = undefined
    this.committedReadingRevision += 1
    if (this.recentChapterDisplayFlags !== undefined && comicIds.includes(this.recentChapterDisplayFlags.comicId)) {
      this.recentChapterDisplayFlags = undefined
    }
    for (const id of comicIds) {
      this.queriedPositions.add(id)
      this.queriedSourceHistory.add(id)
      this.progressByComicId.delete(id)
      this.sourceHistoryByComicId.delete(id)
    }
    for (const progress of snapshot.progress) this.progressByComicId.set(progress.comicId, progress)
    for (const history of snapshot.sourceHistory) this.sourceHistoryByComicId.set(history.comicId, history)
    for (const chapter of snapshot.chapters) {
      this.chapterStates.set(chapterStateKey(chapter.comicId, chapter.chapterId), chapter)
    }
  }

  restoreReadingState(snapshot: ReaderSessionReadingSnapshot): void {
    this.prepareSyncPositions()
    this.prepareSyncActions()
    this.resetReadingCoverage()
    this.deferredChapterDatabase = undefined
    this.recentChapterDisplayFlags = undefined
    this.loadedChapterWorks.clear()
    this.missingChapters.clear()
    this.shelfFacts.clear()
    this.progressByComicId.clear()
    snapshot.progress.forEach((progress: ReadingProgress): void => {
      this.progressByComicId.set(progress.comicId, copyReadingProgress(progress))
    })
    this.sourceHistoryByComicId.clear()
    snapshot.sourceHistory.forEach((entry: SourceReadHistoryEntry): void => {
      const copied = copySourceReadHistoryEntry(entry)
      if (copied !== undefined) this.sourceHistoryByComicId.set(copied.comicId, copied)
    })
    this.restoreBaseReadingState(snapshot)
    this.schedulePersist()
    this.flush()
  }

  private flushPendingMigration(): void {
    if (this.adapter.requiresMigration !== undefined && this.adapter.requiresMigration()) {
      this.schedulePersist()
      this.flush()
    }
  }

  private restoreSnapshot(replace: boolean = false, prepared?: ReaderSessionDocumentSnapshot): void {
    const database = prepared === undefined ? this.adapter.activityDatabase?.() : undefined
    // RDB is already authoritative. Bind it here and read each domain at its
    // consumer, so opening the shelf never restores the whole reader snapshot.
    const snapshot = prepared ?? (database === undefined ? this.adapter.loadSnapshot?.() : undefined)
    const progressRows = snapshot?.progress ?? (database === undefined ? this.adapter.load() : [])
    const sourceHistory = snapshot !== undefined ? snapshot.sourceHistory :
      (database === undefined ? this.adapter.loadSourceHistory?.() ?? [] : [])
    const remoteHistory = snapshot !== undefined ? snapshot.remoteHistory ?? [] :
      (database === undefined ? this.adapter.loadRemoteHistory?.() ?? [] : [])
    // Finish loading before retiring the old snapshot or its pending write.
    if (replace) {
      this.shelfFacts.clear()
      this.recentChapterDisplayFlags = undefined
      if (this.persistTimerId >= 0) clearTimeout(this.persistTimerId)
      this.persistTimerId = -1
      this.persistPending = false
      this.pendingPageTurns.clear()
      this.pendingSourceHistory.clear()
      this.pendingRemoteHistory.clear()
      this.pendingReadingSessions = []
      this.needsFullSnapshot = false
      this.persistBarrier += 1
      this.progressByComicId.clear()
      this.sourceHistoryByComicId.clear()
      this.remoteHistoryByComicId.clear()
      this.chapterStates.clear()
      this.loadedChapterWorks.clear()
      this.missingChapters.clear()
      this.cloudChaptersReady = false
      this.replaceReadingSessions([])
    }
    this.resetReadingCoverage(database)
    this.deferredChapterDatabase = database
    this.syncPositions = snapshot?.syncPositions ?? []
    this.syncActions = snapshot?.syncActions ?? []
    this.persistedActions = undefined
    progressRows.forEach((progress: ReadingProgress): void => {
      this.progressByComicId.set(progress.comicId, progress)
      if (snapshot === undefined) this.recordChapterProgress(progress)
    })
    if (snapshot !== undefined) {
      this.replaceReadingSessions(snapshot.readingSessions ?? [])
      snapshot.chapters.forEach((state: ChapterReadingState): void => {
        this.chapterStates.set(chapterStateKey(state.comicId, state.chapterId), state)
      })
    }
    sourceHistory.forEach((entry: SourceReadHistoryEntry): void => {
        const copied = copySourceReadHistoryEntry(entry)
        if (copied !== undefined) {
          this.sourceHistoryByComicId.set(copied.comicId, copied)
        }
    })
    remoteHistory.forEach((entry: RemoteReadHistoryEntry): void => {
      const copied = copyRemoteReadHistoryEntry(entry)
      if (copied !== undefined) this.remoteHistoryByComicId.set(copied.comicId, copied)
    })
  }

  private resetReadingCoverage(database?: ReaderRdbStorage): void {
    this.deferredReadingDatabase = database
    this.recentShelfHead = undefined
    this.queriedPositions = new Set<ComicId>()
    this.queriedSourceHistory.clear()
    this.positionsComplete = database === undefined
    this.sourceHistoryComplete = database === undefined
    this.remoteHistoryComplete = database === undefined
    this.readingSessionsComplete = database === undefined
    this.syncPositionsComplete = database === undefined
    this.syncActionsComplete = database === undefined
  }

  private preparePositions(comicIds: ComicId[]): void {
    const database = this.deferredReadingDatabase
    if (database === undefined || this.positionsComplete) return
    const missing = comicIds.filter((id: ComicId): boolean => !this.queriedPositions.has(id) && !this.progressByComicId.has(id))
    if (missing.length === 0) return
    for (const row of readReaderRecords('positions', () => database.readPositions(missing))) this.progressByComicId.set(row.comicId, row)
    for (const id of missing) this.queriedPositions.add(id)
  }

  private prepareAllPositions(snapshot?: ReadingProgress[]): void {
    const database = this.deferredReadingDatabase
    if (database === undefined || this.positionsComplete) return
    const rows = snapshot ?? readReaderRecords('all_positions', () => database.readPositions())
    this.progressByComicId.mergeStored(rows, this.queriedPositions)
    this.queriedPositions = new Set<ComicId>()
    this.positionsComplete = true
  }

  private prepareSourceHistory(snapshot?: SourceReadHistoryEntry[]): void {
    const database = this.deferredReadingDatabase
    if (database === undefined || this.sourceHistoryComplete) return
    for (const entry of snapshot ?? readReaderRecords('source_history', () => database.readSourceHistory())) {
      if (this.queriedSourceHistory.has(entry.comicId)) continue
      const copied = copySourceReadHistoryEntry(entry)
      if (copied !== undefined) this.sourceHistoryByComicId.set(copied.comicId, copied)
    }
    this.queriedSourceHistory.clear()
    this.sourceHistoryComplete = true
  }

  private remoteEntryCommitted(id: ComicId): void {
    for (const changed of this.pendingRemoteReads) changed.add(id)
  }

  protected prepareRemoteHistory(snapshot?: RemoteReadHistoryEntry[], changed?: Set<ComicId>): void {
    const database = this.deferredReadingDatabase
    if (database === undefined || this.remoteHistoryComplete) return
    for (const entry of snapshot ?? readReaderRecords('remote_history', () => database.readRemoteHistory())) {
      if (changed?.has(entry.comicId) || this.pendingRemoteHistory.has(entry.comicId)) continue
      const copied = copyRemoteReadHistoryEntry(entry)
      if (copied !== undefined) this.remoteHistoryByComicId.set(copied.comicId, copied)
    }
    this.remoteHistoryComplete = true
  }

  getRemoteHistory(comicId: ComicId): RemoteReadHistoryEntry | undefined {
    const database = this.deferredReadingDatabase
    if (database === undefined || this.remoteHistoryComplete) return super.getRemoteHistory(comicId)
    const entry = this.remoteHistoryByComicId.get(comicId) ?? readReaderRecords('remote_entry', () => database.readRemoteHistory(comicId))[0]
    return entry === undefined ? undefined : copyRemoteReadHistoryEntry(entry)
  }

  protected prepareReadingSessions(): void {
    const database = this.deferredReadingDatabase
    if (database === undefined || this.readingSessionsComplete) return
    this.replaceReadingSessions(readReaderRecords('sessions', () => database.readReadingSessions()).concat(this.pendingReadingSessions))
    this.readingSessionsComplete = true
  }

  protected hasReadingSessions(comicId: ComicId): boolean {
    const database = this.deferredReadingDatabase
    return super.hasReadingSessions(comicId) || (database !== undefined && !this.readingSessionsComplete &&
      readReaderRecords('work_sessions', () => database.readReadingSessions(comicId)).length > 0)
  }

  private prepareSyncPositions(): void {
    const database = this.deferredReadingDatabase
    if (database === undefined || this.syncPositionsComplete) return
    this.syncPositions = readReaderRecords('sync_outbox', () => database.readPendingPositions())
    this.syncPositionsComplete = true
  }

  private prepareSyncActions(): void {
    const database = this.deferredReadingDatabase
    if (database === undefined || this.syncActionsComplete) return
    this.syncActions = readReaderRecords('sync_outbox', () => database.readPendingActions())
    this.persistedActions = this.syncActions
    this.syncActionsComplete = true
  }

  getProgress(comicId: ComicId): ReadingProgress | undefined {
    if (!this.positionsComplete && !this.queriedPositions.has(comicId) && !this.progressByComicId.has(comicId)) {
      this.preparePositions([comicId])
    }
    return this.progressByComicId.get(comicId)
  }

  shelfPositions(comicIds: ComicId[]): Map<ComicId, ReadingProgress> {
    this.preparePositions(comicIds)
    return super.shelfPositions(comicIds)
  }

  // In a live render, share only keys until JS yields. The first two frames
  // can also use the startup transaction's keys while the shelf is unchanged.
  // Every progress edit must invalidate both paths: deleting one record moves
  // the first key of the next page. Visibility and positions stay live.
  private recentPositionKeys(database: ReaderRdbStorage, pageSize: number, offset: number,
    shelfAdditions?: ComicId[]): RecentPositionKey[] {
    const share = offset === 0 && shelfAdditions?.length === 0
    const page = this.recentShelfHead
    if (share && page !== undefined) {
      if (page.current === undefined || page.current()) return page.keys
      this.recentShelfHead = undefined
    }
    const rows = readReaderRecords('recent_positions', () => database.readRecentPositions(pageSize, offset, shelfAdditions))
    if (share) {
      this.recentShelfHead = { keys: rows }
      Promise.resolve().then((): void => {
        if (this.recentShelfHead?.keys === rows) this.recentShelfHead = undefined
      })
    }
    return rows
  }

  latestMatchingProgress(matches: (progress: ReadingProgress) => boolean, limit: number = 1,
    shelf?: ResumeShelfScope): ReadingProgress[] {
    const database = this.deferredReadingDatabase
    const latest = this.matchNewestProgress(this.progressByComicId.newest(), matches, limit, shelf)
    if (database === undefined || this.positionsComplete) return latest
    // Known includes both found and confirmed absent positions. Reading more
    // history cannot add a candidate when every shelf key is accounted for.
    if (shelf?.allPositionsKnown?.(this.queriedPositions, true)) return latest
    const pageSize = RECENT_SHELF_PAGE_SIZE
    for (let offset = 0; ; offset += pageSize) {
      const batch = this.recentPositionKeys(database, pageSize, offset, shelf?.additions)
      let eligible: Set<ComicId> | undefined = undefined
      for (const row of batch) {
        if (latest.length >= limit && row.updatedAt < latest[limit - 1].updatedAt) return latest
        if (this.queriedPositions.has(row.comicId) || this.progressByComicId.has(row.comicId)) continue
        if (eligible === undefined && shelf?.filterStored && shelf.select !== undefined) {
          eligible = shelf.select(batch.map((key: RecentPositionKey): ComicId => key.comicId))
        }
        if (eligible !== undefined && !eligible.has(row.comicId)) continue
        const position = this.getProgress(row.comicId)
        if (position === undefined || (latest.length >= limit && position.updatedAt < latest[limit - 1].updatedAt) ||
          !matches(position)) continue
        latest.push(position)
        latest.sort((a: ReadingProgress, b: ReadingProgress): number => b.updatedAt - a.updatedAt)
        while (latest.length > limit && latest[latest.length - 1].updatedAt < latest[limit - 1].updatedAt) latest.pop()
      }
      if (batch.length < pageSize) return latest
    }
  }

  protected saveTransferredProgress(progress: ReadingProgress): void {
    const copied = JSON.parse(JSON.stringify(progress)) as ReadingProgress
    this.progressByComicId.set(copied.comicId, copied)
    this.recordChapterProgress(copied)
    this.schedulePersist()
  }

  saveProgress(progress: ReadingProgress, sourceChapterTitle?: string, remote?: RemoteReadHistoryEntry): void {
    if (!allowDeviceSyncReaderProgress(progress)) return
    const copied = this.timedPageTurn(progress)
    copied.completed = this.isChapterRead(progress.comicId, progress.chapterId) || progress.completed
    this.progressByComicId.set(progress.comicId, copied)
    const history = this.sourceHistoryForPage(copied, sourceChapterTitle)
    if (history !== undefined) this.sourceHistoryByComicId.set(copied.comicId, history)
    const state = this.recordChapterProgress(copied)
    const key = chapterStateKey(state.comicId, state.chapterId)
    // Keep the latest turn for each changed chapter. The current book position
    // is read independently when the batch is built.
    this.pendingPageTurns.delete(key)
    this.pendingPageTurns.set(key, state)
    // The reader may report a page just once. Stage its private locator in
    // the same transaction so a failed commit can retry the complete pair.
    const location = remote && remote.comicId === progress.comicId && remote.chapterId === progress.chapterId ?
      copyRemoteReadHistoryEntry(remote) : undefined
    if (location) {
      this.remoteHistoryByComicId.set(location.comicId, location)
      this.pendingRemoteHistory.add(location.comicId)
      this.remoteEntryCommitted(location.comicId)
    }
    // RDB can write the changed history row with the new position. Old files
    // still need a complete snapshot when the chapter changes.
    this.schedulePersist((history === undefined && !location) || this.adapter.supportsPageTurnWrites?.() === true)
  }

  protected chapterStatesChanged(chapters?: ChapterReadingState[]): void {
    const scoped = chapters !== undefined && this.adapter.supportsPageTurnWrites?.() === true
    if (scoped) {
      for (const state of chapters) this.pendingPageTurns.set(chapterStateKey(state.comicId, state.chapterId), state)
    }
    this.schedulePersist(scoped)
  }

  protected readingSessionAdded(record: ReadingSessionRecord): void {
    if (this.adapter.supportsPageTurnWrites?.() === true) {
      this.pendingReadingSessions.push(record)
      this.schedulePersist(true)
    } else {
      this.schedulePersist()
    }
  }

  protected remoteHistoryChanged(immediate: boolean): void {
    this.schedulePersist()
    if (immediate) this.flush()
  }

  /** @throws 持久化删除失败时向调用方传播，不清除内存位置。 */
  removeProgress(comicId: ComicId): void {
    const database = this.adapter.activityDatabase?.()
    if (database !== undefined) {
      if (BackupRestoreActivity.hasPendingRecovery() || !this.flush()) throw new Error('sync_local_busy')
      database.removeCurrentPosition(comicId)
      this.recentShelfHead = undefined
      this.queriedPositions.add(comicId)
      this.progressByComicId.delete(comicId)
      signalDeviceSyncChange('reading')
      return
    }
    this.queriedPositions.add(comicId)
    this.progressByComicId.delete(comicId)
    // Destructive progress changes must be visible to a new store immediately;
    // queued page turns can remain coalesced.
    this.schedulePersist()
    this.flush()
  }

  removeHistoryEntries(comicIds: ComicId[], clear: boolean = false, mode: HistoryRemoval = 'dismiss'): boolean {
    const ids = new Set<ComicId>(comicIds)
    const database = this.adapter.activityDatabase?.()
    if (database !== undefined) {
      const removed = this.removeDatabaseHistory(database, ids, clear, mode)
      if (removed && mode === 'erase') {
        for (const id of Array.from(ids)) {
          if (id.startsWith('suwayomi:')) this.suwayomiErases.set(id, this.suwayomiEraseRevision(id) + 1)
        }
      }
      return removed
    }
    const hasHistory = this.listProgress().some((row: ReadingProgress): boolean => ids.has(row.comicId)) ||
      this.listSourceHistory().some((row: SourceReadHistoryEntry): boolean => ids.has(row.comicId)) ||
      this.listRemoteHistory().some((row: RemoteReadHistoryEntry): boolean => ids.has(row.comicId)) ||
      (mode === 'erase' && (Array.from(ids).some((id: ComicId): boolean => this.hasReadingSessions(id)) ||
        this.listChapterStates().some((row: ChapterReadingState): boolean => ids.has(row.comicId))))
    if (!hasHistory) return true
    const actions = Array.from(ids).map((comicId: string): SyncReadingSignal => ({
      comicId, chapterId: '', kind: clear ? 'clear-history' : 'remove-history',
    }))
    return this.commitUserMutation((): void => {
      const changes = this.historyChapterEdits(ids, mode, this.listChapterStates(), actions)
      for (const row of changes) this.chapterStates.set(chapterStateKey(row.comicId, row.chapterId), row)
      ids.forEach((comicId: ComicId): void => {
        this.progressByComicId.delete(comicId)
        this.sourceHistoryByComicId.delete(comicId)
        this.remoteHistoryByComicId.delete(comicId)
      })
      if (mode === 'erase') this.removeReadingSessions(Array.from(ids))
      this.schedulePersist()
    }, actions)
  }

  protected commitUserMutation(mutation: () => void, actions: SyncReadingSignal[] = [], comicIds?: ComicId[]): boolean {
    const database = this.adapter.activityDatabase?.()
    if (database !== undefined && comicIds !== undefined) return this.commitWorkMutation(database, mutation, comicIds)
    if (database !== undefined && actions.length > 0 &&
      actions.every((action: SyncReadingSignal): boolean => action.chapterId.length > 0)) {
      return this.commitChapterActions(database, mutation, actions)
    }
    // A full-snapshot rollback must retain the real queue, even on a cold store.
    this.prepareSyncActions()
    const current: ReaderSessionDocumentSnapshot = { progress: this.listProgress(),
      sourceHistory: this.listSourceHistory(), remoteHistory: this.listRemoteHistory(), chapters: this.listChapterStates(),
      readingSessions: this.listReadingSessions() }
    // Read-state changes also mutate recent/position objects, so retain a detached snapshot.
    const previous: ReaderSessionDocumentSnapshot = {
      progress: current.progress.map(copyReadingProgress),
      sourceHistory: current.sourceHistory.map((entry: SourceReadHistoryEntry): SourceReadHistoryEntry =>
        copySourceReadHistoryEntry(entry) as SourceReadHistoryEntry),
      remoteHistory: current.remoteHistory?.map((entry: RemoteReadHistoryEntry): RemoteReadHistoryEntry =>
        copyRemoteReadHistoryEntry(entry) as RemoteReadHistoryEntry),
      chapters: current.chapters.map((row: ChapterReadingState): ChapterReadingState => ({
        comicId: row.comicId,
        chapterId: row.chapterId,
        isRead: row.isRead,
        bookmarked: row.bookmarked,
        updatedAt: row.updatedAt,
        position: row.position === undefined ? undefined : copyReadingProgress(row.position),
        sourceIdentity: row.sourceIdentity === undefined ? undefined :
          { source: row.sourceIdentity.source, work: row.sourceIdentity.work },
      })),
      readingSessions: current.readingSessions?.map((row: ReadingSessionRecord): ReadingSessionRecord => ({
        comicId: row.comicId, chapterId: row.chapterId, startedAt: row.startedAt, endedAt: row.endedAt, pagesRead: row.pagesRead })),
    }
    const pendingBefore = this.persistPending
    const fullSnapshotBefore = this.needsFullSnapshot
    const actionsBefore = this.syncActions
    try {
      mutation()
      if (actions.length > 0 && this.persistPending) this.syncActions = this.syncActions.concat(stageDeviceSyncReadingActions(actions))
      if (this.flush()) return true
    } catch (_error) {
      DiagnosticLogger.warn('reader_session_store', 'user_mutation_failed', '[ReaderProgress] user_mutation_failed')
    }
    if (this.persistTimerId >= 0) clearTimeout(this.persistTimerId)
    this.persistTimerId = -1
    this.progressByComicId.clear()
    this.sourceHistoryByComicId.clear()
    this.remoteHistoryByComicId.clear()
    this.chapterStates.clear()
    this.replaceReadingSessions(previous.readingSessions ?? [])
    previous.progress.forEach((row: ReadingProgress): void => { this.progressByComicId.set(row.comicId, row) })
    previous.sourceHistory.forEach((row: SourceReadHistoryEntry): void => { this.sourceHistoryByComicId.set(row.comicId, row) })
    previous.remoteHistory?.forEach((row: RemoteReadHistoryEntry): void => { this.remoteHistoryByComicId.set(row.comicId, row) })
    previous.chapters.forEach((row: ChapterReadingState): void => {
      this.chapterStates.set(chapterStateKey(row.comicId, row.chapterId), row)
    })
    // Preserve an earlier page-turn write, but never retry a rejected user operation silently.
    this.persistPending = pendingBefore
    this.needsFullSnapshot = fullSnapshotBefore
    this.syncActions = actionsBefore
    if (pendingBefore) this.schedulePersist()
    return false
  }

  /** Entries without a position or source can still have a valid private-library
   * path or just reading time. Do not fetch every timed session to test existence.
   * @throws 路径或阅读时长查询失败时不允许发布部分删除。 */
  private additionalHistory(ids: ComicId[]): Set<ComicId> {
    const database = this.deferredReadingDatabase
    const found = new Set<ComicId>()
    const pending: ComicId[] = []
    for (const id of ids) {
      const remote = this.remoteHistoryByComicId.get(id)
      if ((remote !== undefined && copyRemoteReadHistoryEntry(remote) !== undefined) || super.hasReadingSessions(id)) {
        found.add(id)
      } else if (database !== undefined) pending.push(id)
    }
    if (database === undefined) return found
    for (let start = 0; start < pending.length; start += 200) {
      const batch = pending.slice(start, start + 200)
      if (!this.remoteHistoryComplete) {
        const entries = readReaderRecords('remote_entry', () => database.readRemoteHistory(batch))
        for (const entry of entries) {
          if (copyRemoteReadHistoryEntry(entry) !== undefined) found.add(entry.comicId)
        }
      }
      if (!this.readingSessionsComplete) {
        const missing = batch.filter((id: ComicId): boolean => !found.has(id))
        for (const id of readReaderRecords('work_sessions', () => database.readSessionWorkIds(missing))) found.add(id)
      }
    }
    return found
  }

  // A cached chapter may supersede even a matching DB row. Bound this
  // check by the selected works, never walk a long unrelated catalog.
  private stableHistorySources(sources: Map<ComicId, SourceReadHistoryEntry>): Map<ComicId, SourceReadHistoryEntry> {
    if (this.chapterStates.size === 0) return sources
    if (this.chapterStates.size > sources.size) return new Map<ComicId, SourceReadHistoryEntry>()
    const stable = new Map<ComicId, SourceReadHistoryEntry>(sources)
    this.chapterStates.forEach((state: ChapterReadingState): void => {
      const source = stable.get(state.comicId)
      if (source !== undefined && (state.sourceIdentity?.source !== source.sourceId ||
        state.sourceIdentity.work !== source.mangaId)) stable.delete(state.comicId)
    })
    return stable
  }

  private removeDatabaseHistory(database: ReaderRdbStorage, ids: Set<ComicId>, clear: boolean, mode: HistoryRemoval): boolean {
    if (BackupRestoreActivity.hasPendingRecovery() || !this.flush()) return false
    let affected: ComicId[]
    const chapters: ChapterReadingState[] = []
    const requested = Array.from(ids)
    const actions = requested.map((comicId: ComicId): SyncReadingSignal => ({
      comicId, chapterId: '', kind: clear ? 'clear-history' : 'remove-history',
    }))
    try {
      this.preparePositions(requested)
      this.prepareSourceEntries(requested)
      const sources = new Map<ComicId, SourceReadHistoryEntry>()
      const remaining: ComicId[] = []
      for (const id of requested) {
        const source = this.getSourceHistory(id)
        if (source !== undefined) sources.set(id, source)
        else if (!this.progressByComicId.has(id)) remaining.push(id)
      }
      const additional = this.additionalHistory(remaining)
      affected = requested.filter((id: ComicId): boolean => sources.has(id) ||
        this.progressByComicId.has(id) || additional.has(id))
      if (affected.length === 0) return true
      // Dismiss needs only chapters missing their source. Erase must check
      // every chapter of the confirmed works, including local archives.
      const stable = mode === 'erase' ? new Map<ComicId, SourceReadHistoryEntry>() : this.stableHistorySources(sources)
      for (let start = 0; start < affected.length; start += 200) {
        const batch = affected.slice(start, start + 200)
        const works = mode === 'erase' ? batch : batch.filter((id: ComicId): boolean => sources.has(id))
        const rows = works.length === 0 ? [] : database.readHistoryChapters(works, stable)
        for (const state of this.historyChapterEdits(new Set(batch), mode, rows, actions)) chapters.push(state)
      }
      this.saveDatabaseActivity(database, { progress: [], chapters, sourceHistory: [] }, actions, affected, mode === 'erase')
    } catch (_error) {
      DiagnosticLogger.warn('reader_session_store', 'user_mutation_failed', '[ReaderProgress] user_mutation_failed')
      return false
    }
    this.recentShelfHead = undefined
    for (const id of affected) {
      this.queriedPositions.add(id)
      this.queriedSourceHistory.add(id)
      this.progressByComicId.delete(id)
      this.sourceHistoryByComicId.delete(id)
      this.remoteHistoryByComicId.delete(id)
      this.remoteEntryCommitted(id)
    }
    for (const chapter of chapters) this.chapterStates.set(chapterStateKey(chapter.comicId, chapter.chapterId), chapter)
    if (mode === 'erase') {
      this.removeReadingSessions(affected)
      signalDeviceSyncChange('footprints')
      this.recentChapterDisplayFlags = undefined
      for (const id of affected) this.shelfFacts.delete(id)
    }
    this.deviceSyncRevision += 1
    signalDeviceSyncChange('reading')
    return true
  }

  /** Single-work compatibility changes must not fall back to a complete reader snapshot. */
  private commitWorkMutation(database: ReaderRdbStorage, mutation: () => void, comicIds: ComicId[]): boolean {
    if (BackupRestoreActivity.hasPendingRecovery() || !this.flush()) return false
    const ids = new Set<ComicId>(comicIds)
    for (const id of ids) {
      this.prepareWorkChapterStates(id)
      this.getProgress(id)
      this.getSourceHistory(id)
    }
    const before: ReaderSessionDocumentSnapshot = { progress: [], chapters: [], sourceHistory: [] }
    for (const id of ids) {
      const position = this.progressByComicId.get(id)
      const history = this.sourceHistoryByComicId.get(id)
      if (position !== undefined) before.progress.push(copyReadingProgress(position))
      if (history !== undefined) before.sourceHistory.push(copySourceReadHistoryEntry(history) as SourceReadHistoryEntry)
    }
    for (const chapter of this.chapterStates.values()) {
      if (ids.has(chapter.comicId)) before.chapters.push(JSON.parse(JSON.stringify(chapter)) as ChapterReadingState)
    }
    try {
      mutation()
      if (!this.persistPending) return true
      const chapters = Array.from(this.chapterStates.values()).filter((row: ChapterReadingState): boolean => ids.has(row.comicId))
      const plan = this.buildPersistPlan(chapters)
      if (plan === undefined) throw new Error('reader_scoped_persistence_unavailable')
      database.save(plan.snapshot, chapters, plan.keepActions)
      this.acceptPersistPlan(plan)
      signalDeviceSyncChange('reading')
      return true
    } catch (_error) {
      this.chapterStates.forEach((state: ChapterReadingState, key: string): void => {
        if (ids.has(state.comicId)) this.chapterStates.delete(key)
      })
      this.applyCommittedReadingRows(Array.from(ids), before)
      return false
    } finally {
      if (this.persistTimerId >= 0) clearTimeout(this.persistTimerId)
      this.persistTimerId = -1
      this.persistPending = false
      this.needsFullSnapshot = false
      this.pendingPageTurns.clear()
      this.pendingSourceHistory.clear()
      this.pendingRemoteHistory.clear()
    }
  }

  saveRemoteHistory(entry: RemoteReadHistoryEntry): void {
    const database = this.adapter.activityDatabase?.()
    if (database === undefined) { super.saveRemoteHistory(entry); return }
    if (BackupRestoreActivity.hasPendingRecovery()) throw new Error('sync_local_busy')
    const copied = copyRemoteReadHistoryEntry(entry)
    if (copied === undefined) return
    try {
      database.saveRemoteHistoryEntry(copied.comicId, copied)
    } catch (error) {
      DiagnosticLogger.warn('reader_session_store', 'write_failed', '[ReaderProgress] step=save_remote_history')
      throw error as Error
    }
    this.remoteHistoryByComicId.set(copied.comicId, copied)
    this.pendingRemoteHistory.delete(copied.comicId)
    this.remoteEntryCommitted(copied.comicId)
    signalDeviceSyncChange('reading')
  }

  removeRemoteHistory(comicId: ComicId): void {
    const database = this.adapter.activityDatabase?.()
    if (database === undefined) { super.removeRemoteHistory(comicId); return }
    if (BackupRestoreActivity.hasPendingRecovery()) throw new Error('sync_local_busy')
    try {
      database.saveRemoteHistoryEntry(comicId)
    } catch (error) {
      DiagnosticLogger.warn('reader_session_store', 'write_failed', '[ReaderProgress] step=remove_remote_history')
      throw error as Error
    }
    this.remoteHistoryByComicId.delete(comicId)
    this.pendingRemoteHistory.delete(comicId)
    this.remoteEntryCommitted(comicId)
    signalDeviceSyncChange('reading')
  }

  /** Confirmed update-page batches may span many books. Revalidate before
   * dispatch, keep the draft private and publish only after the one commit. */
  async commitSelectedRead(mutations: ChapterReadMutation[], isCurrent: () => boolean): Promise<ChapterReadCommitResult> {
    const write = this.adapter.activityDatabase?.()?.workers?.writeChapters
    if (write === undefined || mutations.length <= 100 || mutations.some((row: ChapterReadMutation): boolean =>
      !row.isRead || !row.comicId || !row.chapterId)) return super.commitSelectedRead(mutations, isCurrent)
    const revision = this.deviceSyncRevision
    const committed = this.committedReadingRevision
    const check = (): void => {
      if (revision !== this.deviceSyncRevision || committed !== this.committedReadingRevision ||
        this.chapterWrite !== undefined || BackupRestoreActivity.hasPendingRecovery() || !isCurrent()) {
        throw new Error('reader_batch_stale')
      }
    }
    try {
      await BackupRestoreActivity.runWrite(async (): Promise<void> => {
        if (!(await this.flushAsync())) throw new Error('reader_batch_flush_failed')
        check()
        const barrier = this.persistBarrier
        await this.prepareDeviceSyncOutbox(check)
        const draft = await this.prepareSelectedRead(mutations, check)
        check()
        if (barrier !== this.persistBarrier) throw new Error('reader_batch_stale')
        const reading = draft.reading
        const keepActions = this.prepareActivityOutbox(reading, draft.actions)
        let release = (): void => {}
        this.chapterWrite = new Promise<void>((resolve: () => void): void => { release = resolve })
        try {
          // Avoid cloning the already durable action queue across the worker boundary.
          const payload: ReaderSessionDocumentSnapshot = { chapters: reading.chapters, progress: reading.progress,
            sourceHistory: reading.sourceHistory, syncPositions: reading.syncPositions,
            syncActions: keepActions ? undefined : reading.syncActions }
          await write(payload, keepActions, draft.chunks)
          this.acceptSelectedRead(draft)
          if (reading.chapters.some((row: ChapterReadingState): boolean => row.comicId.startsWith('suwayomi:'))) {
            notifySuwayomiChanges()
          }
        } finally {
          this.chapterWrite = undefined
          release()
        }
      })
    } catch (error) {
      DiagnosticLogger.exception('reader_session_store', 'chapter_batch_failed', error as Error)
      return { committed: false, changedCount: 0 }
    }
    signalDeviceSyncChange('reading')
    return { committed: true, changedCount: mutations.length }
  }

  /** @throws 读取、分批编码或版本校验失败时拒绝整批操作。 */
  private async prepareSelectedRead(mutations: ChapterReadMutation[], check: () => void): Promise<SelectedReadDraft> {
    const reading: ReaderSessionDocumentSnapshot = { progress: [], chapters: [], sourceHistory: [] }
    const actions: SyncReadingSignal[] = []
    const chapters = new Map<string, ChapterReadingState>()
    const chunks: string[] = []
    const works = new Set<ComicId>()
    let deadline = Date.now() + 3
    const pause = async (): Promise<void> => {
      await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, 1) })
      check()
      deadline = Date.now() + 3
    }
    for (let index = 0; index < mutations.length; index++) {
      const row = mutations[index]
      works.add(row.comicId)
      actions.push({ comicId: row.comicId, chapterId: row.chapterId, kind: 'read' })
      if (index % 256 === 255 && Date.now() >= deadline) await pause()
    }
    // Chunk by book here. Chapter chunks can each contain just one work.
    const ids = Array.from(works)
    for (let offset = 0; offset < ids.length; offset += 100) {
      const batch = ids.slice(offset, offset + 100)
      this.preparePositions(batch)
      this.prepareSourceEntries(batch)
      for (const id of batch) {
        const history = this.getSourceHistory(id)
        if (history !== undefined) reading.sourceHistory.push(history)
      }
      if (Date.now() >= deadline) await pause()
    }
    for (let offset = 0; offset < mutations.length; offset += 100) {
      const batch = mutations.slice(offset, offset + 100)
      this.prepareUpdateChapterStates(batch)
      for (const row of batch) {
        const key = chapterStateKey(row.comicId, row.chapterId)
        if (chapters.has(key)) continue
        const position = this.progressByComicId.get(row.comicId)
        const recent = position?.chapterId === row.chapterId ? copyReadingProgress(position) : undefined
        if (recent !== undefined) reading.progress.push(recent)
        const state = editedChapterState(row, this.chapterStates.get(key), recent, undefined, true)
        chapters.set(key, state)
        reading.chapters.push(state)
      }
      // Structured cloning thousands of objects stalls dispatch itself.
      // Encode only the small group just prepared, never the full snapshot.
      if (mutations.length > 1000 && reading.chapters.length > 0) {
        chunks.push(JSON.stringify(reading.chapters))
        reading.chapters = []
      }
      if (Date.now() >= deadline) await pause()
    }
    return { reading, actions, chapters, chunks }
  }

  private acceptSelectedRead(draft: SelectedReadDraft): void {
    this.acceptActivityOutbox(draft.reading)
    draft.chapters.forEach((state: ChapterReadingState, key: string): void => {
      // A newer turn is still queued and must retain its page, timestamp
      // and bookmark. Only project completion onto that live position.
      const turn = this.pendingPageTurns.get(key)
      if (turn === undefined) this.chapterStates.set(key, state)
      else {
        turn.isRead = true
        projectChapterCompletion(turn, turn.position)
        projectChapterCompletion(turn, this.progressByComicId.get(turn.comicId))
      }
    })
    for (const position of draft.reading.progress) {
      const current = this.progressByComicId.get(position.comicId)
      if (current !== undefined && current.chapterId === position.chapterId) current.completed = true
    }
    this.recentShelfHead = undefined
    this.deviceSyncRevision++
    this.persistRevision++
    this.committedReadingRevision++
  }

  private commitChapterActions(database: ReaderRdbStorage, mutation: () => void, actions: SyncReadingSignal[]): boolean {
    if (BackupRestoreActivity.hasPendingRecovery() || !this.flush()) return false
    const chapters = new Map<string, ChapterReadingState | undefined>()
    const recent = new Map<ComicId, ReadingProgress>()
    const ids = Array.from(new Set(actions.map((action: SyncReadingSignal): ComicId => action.comicId)))
    try {
      // A filtered batch can target one chapter in each of hundreds of
      // books. Reuse the confirmation reads, never hydrate whole catalogs.
      if (actions.length > 1) this.prepareUpdateChapterStates(actions)
      if (ids.length > 1) {
        this.preparePositions(ids)
        this.prepareSourceEntries(ids)
      }
      for (const action of actions) {
        const key = chapterStateKey(action.comicId, action.chapterId)
        if (chapters.has(key)) continue
        const state = this.storedChapterState(action.comicId, action.chapterId)
        // Edits replace the chapter, but can mutate its nested position.
        chapters.set(key, state?.position === undefined ? state : {
          comicId: state.comicId, chapterId: state.chapterId, sourceIdentity: state.sourceIdentity,
          isRead: state.isRead, bookmarked: state.bookmarked, updatedAt: state.updatedAt,
          position: copyReadingProgress(state.position),
        })
        const position = this.getProgress(action.comicId)
        if (position?.chapterId === action.chapterId) recent.set(action.comicId, copyReadingProgress(position))
      }
      mutation()
      if (!this.persistPending) return true
      const reading: ReaderSessionDocumentSnapshot = { progress: [], chapters: [], sourceHistory: [] }
      for (const key of chapters.keys()) {
        const state = this.chapterStates.get(key)
        if (state !== undefined) reading.chapters.push(state)
      }
      for (const id of recent.keys()) {
        const position = this.progressByComicId.get(id)
        if (position !== undefined) reading.progress.push(position)
      }
      for (const id of ids) {
        const source = this.getSourceHistory(id)
        if (source !== undefined) reading.sourceHistory.push(source)
      }
      this.saveDatabaseActivity(database, reading, actions)
    } catch (_error) {
      chapters.forEach((state: ChapterReadingState | undefined, key: string): void => {
        if (state === undefined) this.chapterStates.delete(key)
        else this.chapterStates.set(key, state)
      })
      recent.forEach((position: ReadingProgress, id: ComicId): void => { this.progressByComicId.set(id, position) })
      DiagnosticLogger.warn('reader_session_store', 'user_mutation_failed', '[ReaderProgress] user_mutation_failed')
      return false
    } finally {
      if (this.persistTimerId >= 0) clearTimeout(this.persistTimerId)
      this.persistTimerId = -1
      this.persistPending = false
      this.needsFullSnapshot = false
      // flush() settled earlier page turns before this synchronous edit.
      // Never replay this transaction (including a rollback) on the next turn.
      this.pendingPageTurns.clear()
    }
    signalDeviceSyncChange('reading')
    return true
  }

  private retainedActions(hasPositions: boolean, additions: SyncReadingActionCapture[] = []): SyncReadingActionCapture[] {
    const pending = additions.length === 0 ? this.syncActions : this.syncActions.concat(additions)
    // Pending positions can still refer to acknowledged actions. Keep their causal order.
    if (hasPositions) return pending
    const retained = pending.filter((row: SyncReadingActionCapture): boolean => !deviceSyncReadingActionAcknowledged(row))
    return retained.length === pending.length ? pending : retained
  }

  private prepareActivityOutbox(reading: ReaderSessionDocumentSnapshot, actions: SyncReadingSignal[]): boolean {
    this.prepareSyncPositions()
    this.prepareSyncActions()
    const staged = stageDeviceSyncReadingActions(actions)
    const positions = this.syncPositions.filter((row: SyncReadingCapture): boolean => !deviceSyncReadingAcknowledged(row))
    const retained = this.retainedActions(positions.length > 0, staged)
    reading.syncActions = retained
    reading.syncPositions = positions
    return retained.length > 0 && retained === this.persistedActions
  }

  private acceptActivityOutbox(reading: ReaderSessionDocumentSnapshot): void {
    this.syncActions = reading.syncActions ?? []
    this.persistedActions = this.syncActions
    this.syncPositions = reading.syncPositions ?? []
  }

  /** @throws 阅读活动读取或事务失败时交由用户操作路径回滚并报告。 */
  private saveDatabaseActivity(database: ReaderRdbStorage, reading: ReaderSessionDocumentSnapshot,
    actions: SyncReadingSignal[], removedHistory?: ComicId[], eraseSessions: boolean = false): void {
    const keepActions = this.prepareActivityOutbox(reading, actions)
    database.saveActivityEdits(reading, removedHistory, keepActions, eraseSessions)
    this.acceptActivityOutbox(reading)
  }

  updatePageIndex(
    config: ReaderSessionConfig,
    pageIndex: number,
    pageId?: string,
    columnMode?: 'odd_left' | 'even_left',
  ): void {
    const total = Math.max(config.totalPages, 1)
    const target = Math.max(0, Math.min(pageIndex, total - 1))
    this.saveProgress({
      comicId: config.comicId,
      chapterId: config.chapterId,
      pageId,
      pageIndex: target,
      totalPages: total,
      progressRatio: total > 0 ? (target + 1) / total : 0,
      completed: target >= total - 1,
      updatedAt: Date.now(),
      columnMode,
    })
  }

  listProgress(): ReadingProgress[] {
    this.prepareAllPositions()
    const out: ReadingProgress[] = []
    this.progressByComicId.forEach((progress: ReadingProgress) => {
      out.push(progress)
    })
    return out
  }

  private prepareSourceEntries(comicIds: ComicId[]): void {
    const database = this.deferredReadingDatabase
    if (database === undefined || this.sourceHistoryComplete) return
    const missing = comicIds.filter((id: ComicId): boolean =>
      !this.queriedSourceHistory.has(id) && !this.sourceHistoryByComicId.has(id))
    if (missing.length === 0) return
    const rows = readReaderRecords('source_entry', () => database.readSourceHistory(missing.length === 1 ? missing[0] : missing))
    for (const row of rows) {
      const copied = copySourceReadHistoryEntry(row)
      if (copied !== undefined) this.sourceHistoryByComicId.set(copied.comicId, copied)
    }
    for (const id of missing) this.queriedSourceHistory.add(id)
  }

  getSourceHistory(comicId: ComicId): SourceReadHistoryEntry | undefined {
    if (!this.sourceHistoryComplete && !this.queriedSourceHistory.has(comicId) && !this.sourceHistoryByComicId.has(comicId)) {
      this.prepareSourceEntries([comicId])
    }
    const entry = this.sourceHistoryByComicId.get(comicId)
    return entry === undefined ? undefined : copySourceReadHistoryEntry(entry)
  }

  saveSourceHistory(entry: SourceReadHistoryEntry): void {
    const copied = copySourceReadHistoryEntry(entry)
    if (copied === undefined) {
      return
    }
    this.queriedSourceHistory.add(copied.comicId)
    this.sourceHistoryByComicId.set(copied.comicId, copied)
    const scoped = this.adapter.supportsPageTurnWrites?.() === true
    if (scoped) this.pendingSourceHistory.add(copied.comicId)
    this.schedulePersist(scoped)
  }

  removeSourceHistory(comicId: ComicId): void {
    const database = this.adapter.activityDatabase?.()
    if (BackupRestoreActivity.hasPendingRecovery()) throw new Error('sync_local_busy')
    if (database !== undefined) {
      try {
        database.removeSourceHistoryEntry(comicId)
      } catch (error) {
        DiagnosticLogger.warn('reader_session_store', 'write_failed', '[ReaderProgress] step=remove_source_history')
        throw error as Error
      }
    }
    this.queriedSourceHistory.add(comicId)
    this.sourceHistoryByComicId.delete(comicId)
    if (database === undefined) { this.schedulePersist(); this.flush() }
    else signalDeviceSyncChange('reading')
  }

  listSourceHistory(): SourceReadHistoryEntry[] {
    this.prepareSourceHistory()
    const out: SourceReadHistoryEntry[] = []
    this.sourceHistoryByComicId.forEach((entry: SourceReadHistoryEntry): void => {
      const copied = copySourceReadHistoryEntry(entry)
      if (copied !== undefined) {
        out.push(copied)
      }
    })
    return out
  }

  flush(): boolean {
    if (this.chapterWrite !== undefined) return false
    if (this.persistTimerId >= 0) {
      clearTimeout(this.persistTimerId)
      this.persistTimerId = -1
    }
    if (!this.persistPending) return true
    this.persistBarrier += 1
    try {
      this.persist()
      // Only a completed commit discharges pending work. A later normal boundary can retry a failure.
      this.persistPending = false
      this.pendingPageTurns.clear()
      this.pendingSourceHistory.clear()
      this.pendingRemoteHistory.clear()
      this.pendingReadingSessions = []
      this.needsFullSnapshot = false
      return true
    } catch (_error) {
      DiagnosticLogger.warn('reader_session_store', 'persist_failed', '[ReaderProgress] persist_failed pending=true')
      return false
    }
  }

  async flushAsync(): Promise<boolean> {
    while (this.chapterWrite !== undefined) await this.chapterWrite
    if (this.persistTimerId >= 0) {
      clearTimeout(this.persistTimerId)
      this.persistTimerId = -1
    }
    for (let attempt = 0; attempt < 2; attempt += 1) {
      if (!this.persistPending) return true
      if (this.asyncPersistActive) {
        await new Promise<void>((resolve: () => void): void => {
          this.asyncPersistWaiters.push(resolve)
        })
        continue
      }
      await this.persistLatest()
    }
    return !this.persistPending
  }

  private schedulePersist(pageTurn: boolean = false): void {
    this.recentShelfHead = undefined
    this.deviceSyncRevision++
    this.persistRevision += 1
    this.persistPending = true
    if (!pageTurn) this.needsFullSnapshot = true
    if (this.persistTimerId >= 0) {
      return
    }
    this.persistTimerId = setTimeout(() => {
      this.persistTimerId = -1
      void this.persistLatest()
    }, READER_PROGRESS_PERSIST_DEBOUNCE_MS)
  }

  /** A flush sets a durability boundary. The mutation determines which rows to write. */
  private pendingTurns(): ChapterReadingState[] | undefined {
    return this.needsFullSnapshot ? undefined : Array.from(this.pendingPageTurns.values())
  }

  private prepareTurnReceipts(): Promise<void> | undefined {
    const database = this.deferredReadingDatabase
    if (database === undefined || this.needsFullSnapshot) return undefined
    try {
      return prepareDeviceSyncReadingReceipts((): boolean => {
        if (this.syncPositions.length > 0 || this.syncActions.length > 0) return true
        return (!this.syncPositionsComplete || !this.syncActionsComplete) && database.hasOutboxCaptures()
      })?.catch((): void => {
        DiagnosticLogger.warn('reader_session_store', 'receipt_prepare_failed', '[ReaderProgress] receipt_prepare_failed')
      })
    } catch (_error) {
      // This hint cannot decide which edits to retain. The ordinary plan
      // still reads the live queue and checks every required receipt.
      return undefined
    }
  }

  private async persistLatest(): Promise<void> {
    while (this.chapterWrite !== undefined) await this.chapterWrite
    if (!this.persistPending) return
    if (this.persistTimerId >= 0) {
      clearTimeout(this.persistTimerId)
      this.persistTimerId = -1
    }
    if (this.asyncPersistActive) {
      this.asyncPersistQueued = true
      return
    }
    if (this.adapter.saveSnapshot === undefined || this.adapter.saveSnapshotAsync === undefined ||
      this.adapter.commitSnapshotAsync === undefined || this.adapter.discardSnapshotAsync === undefined) {
      this.flush()
      return
    }
    this.asyncPersistActive = true
    const revision = this.persistRevision
    const barrier = ++this.persistBarrier
    try {
      const prepare = this.prepareTurnReceipts()
      if (prepare !== undefined) {
        await prepare
        // No capture has been staged yet. A synchronous exit or restore
        // wins. A newer turn must be saved from its own live snapshot.
        if (barrier !== this.persistBarrier) return
        if (revision !== this.persistRevision) {
          this.asyncPersistQueued = true
          return
        }
      }
      const pageTurns = this.pendingTurns()
      const plan = this.buildPersistPlan(this.adapter.supportsPageTurnWrites?.() === true ? pageTurns : undefined)
      if (plan === undefined) {
        this.flush()
        return
      }
      // The regular page-turn path gives the worker only the changed rows.
      // User edits and imports commit through their scoped RDB owners.
      const staged = await this.adapter.saveSnapshotAsync(plan.snapshot, barrier, pageTurns, plan.keepActions, plan.turn)
      if (barrier !== this.persistBarrier) {
        this.adapter.discardSnapshotAsync(staged)
        return
      }
      if (revision !== this.persistRevision) {
        this.adapter.discardSnapshotAsync(staged)
        this.asyncPersistQueued = true
        return
      }
      try {
        this.adapter.commitSnapshotAsync(staged)
      } catch (error) {
        this.adapter.discardSnapshotAsync(staged)
        throw error as Error
      }
      this.acceptPersistPlan(plan)
      this.persistPending = false
      this.pendingPageTurns.clear()
      this.pendingSourceHistory.clear()
      this.pendingRemoteHistory.clear()
      this.pendingReadingSessions = []
      this.needsFullSnapshot = false
      signalDeviceSyncChange('reading', plan.capturedPageTurns)
    } catch (_error) {
      DiagnosticLogger.warn('reader_session_store', 'persist_failed',
        '[ReaderProgress] persist_failed pending=true async=true')
    } finally {
      this.asyncPersistActive = false
      const waiters = this.asyncPersistWaiters
      this.asyncPersistWaiters = []
      waiters.forEach((resolve: () => void): void => { resolve() })
      if (this.persistPending && this.asyncPersistQueued && this.persistTimerId < 0) {
        this.asyncPersistQueued = false
        this.persistTimerId = setTimeout(() => {
          this.persistTimerId = -1
          void this.persistLatest()
        }, 0)
      }
    }
  }

  private buildPersistPlan(pageTurns?: ChapterReadingState[]): ReaderSessionPersistPlan | undefined {
    if (this.adapter.saveSnapshot === undefined) return undefined
    const rows: ReadingProgress[] = pageTurns === undefined ? this.listProgress() : []
    const chapters = pageTurns ?? this.listChapterStates()
    const history: SourceReadHistoryEntry[] = pageTurns === undefined ? this.listSourceHistory() : []
    const remote: RemoteReadHistoryEntry[] = pageTurns === undefined ? this.listRemoteHistory() : []
    if (pageTurns !== undefined) {
      const works = new Set<ComicId>(this.pendingSourceHistory)
      for (const turn of pageTurns) {
        works.add(turn.comicId)
        const current = this.progressByComicId.get(turn.comicId)
        if (current !== undefined && current.chapterId === turn.chapterId &&
          (current.updatedAt === turn.position?.updatedAt || (turn.comicId.startsWith('suwayomi:') &&
          current.updatedAt === turn.updatedAt && current.pageIndex === turn.position?.pageIndex))) {
          rows.push(current)
          if (this.pendingRemoteHistory.has(current.comicId)) {
            const entry = this.remoteHistoryByComicId.get(current.comicId)
            if (entry?.chapterId === current.chapterId) remote.push(entry)
          }
        }
      }
      for (const id of works) {
        const entry = this.sourceHistoryByComicId.get(id)
        if (entry !== undefined) history.push(entry)
      }
    }
    // The most recent progress per book omits earlier chapters read before
    // this flush. Match captures against the positions being saved per chapter.
    const staged = stageDeviceSyncReading(chapters.flatMap((chapter: ChapterReadingState): ReadingProgress[] =>
      chapter.position === undefined ? [] : [chapter.position]))
    // Only this adapter commits scoped rows and their outbox together. A
    // full snapshot, restore or other adapter still owns the entire queue.
    const database = pageTurns !== undefined && this.adapter instanceof AppFilesReaderSessionPersistenceAdapter ?
      this.deferredReadingDatabase : undefined
    const receipts = database !== undefined ? deviceSyncReadingActionScope() : undefined
    const turn = database !== undefined && (!this.syncPositionsComplete || this.syncPositions.length > 16) ?
      readReaderRecords('sync_outbox', () => database.planPositionEdits(staged, deviceSyncReadingAcknowledged,
        receipts?.positionKeys)) : undefined
    if (turn === undefined) this.prepareSyncPositions()
    const syncPositions: SyncReadingCapture[] = turn !== undefined ? [] :
      this.syncPositions.filter((item: SyncReadingCapture): boolean =>
        !deviceSyncReadingAcknowledged(item) && !staged.some((capture: SyncReadingCapture): boolean =>
          item.comicId === capture.comicId && item.chapterId === capture.chapterId && item.space === capture.space))
    syncPositions.push(...staged)
    // With pending positions the entire action table must survive. Only the
    // scoped RDB adapter can preserve it without a materialized snapshot.
    const hasPositions = syncPositions.length > 0 || (turn?.retained ?? 0) > 0
    const actionScope = !hasPositions ? receipts : undefined
    const checked = actionScope !== undefined && this.checkedActions.get(this.syncActions) === actionScope
    // Speculative edits own their payload until committed. Only use the
    // database for a not-yet-loaded queue or the exact published snapshot.
    const stored = !this.syncActionsComplete || this.syncActions === this.persistedActions
    const actionEdits = stored && !hasPositions && !checked && database !== undefined &&
      (!this.syncActionsComplete || this.syncActions.length > 16) ?
      readReaderRecords('sync_outbox', () => database.planActionEdits(actionScope?.keys,
        deviceSyncReadingActionAcknowledged)) : undefined
    const deferActions = !this.syncActionsComplete && database !== undefined && (hasPositions || checked)
    if (!deferActions && actionEdits === undefined) this.prepareSyncActions()
    const syncActions: SyncReadingActionCapture[] = actionEdits !== undefined ? [] :
      checked || deferActions ? this.syncActions : this.retainedActions(hasPositions)
    const keepActions = actionEdits !== undefined ? actionEdits.removed.length === 0 :
      deferActions || (pageTurns !== undefined && syncActions.length > 0 && syncActions === this.persistedActions)
    // A scoped RDB write can also contain an explicit chapter edit or an
    // uncaptured history update. Only advertise page turns when the outbox
    // covers every changed chapter and history row in this commit.
    const capturedPageTurns = pageTurns !== undefined && pageTurns.length > 0 &&
      pageTurns.every((turn: ChapterReadingState): boolean => staged.some((capture: SyncReadingCapture): boolean =>
        capture.comicId === turn.comicId && capture.chapterId === turn.chapterId && capture.date === turn.position?.updatedAt)) &&
      history.every((entry: SourceReadHistoryEntry): boolean => staged.some((capture: SyncReadingCapture): boolean =>
        capture.comicId === entry.comicId))
    return {
      snapshot: { progress: rows, sourceHistory: history,
        remoteHistory: pageTurns === undefined || remote.length ? remote : undefined, chapters,
        readingSessions: pageTurns === undefined ? this.listReadingSessions() : this.pendingReadingSessions.slice(),
        syncPositions: syncPositions.length > 0 ? syncPositions : undefined,
        syncActions: syncActions.length > 0 ? syncActions : undefined },
      syncPositions: syncPositions,
      syncActions: syncActions,
      actionScope,
      turn: turn === undefined && actionEdits === undefined ? undefined : { positions: turn, actions: actionEdits },
      keepActions,
      capturedPageTurns,
    }
  }

  private acceptPersistPlan(plan: ReaderSessionPersistPlan): void {
    for (const id of this.pendingRemoteHistory) this.remoteEntryCommitted(id)
    const turn = plan.turn?.positions
    const positions = turn === undefined ? plan.syncPositions : turn.merge(this.syncPositions, plan.syncPositions)
    this.syncPositions = positions ?? []
    this.syncPositionsComplete = positions !== undefined
    // A turn that kept the action table never owns it. In particular it
    // cannot replace a just-loaded queue with its deferred empty placeholder.
    if (!plan.keepActions) {
      const removals = plan.turn?.actions
      const actions = removals === undefined ? plan.syncActions : removals.merge(this.syncActions, plan.syncActions)
      this.syncActions = actions ?? []
      this.syncActionsComplete = actions !== undefined
      this.persistedActions = actions
    }
    if (plan.actionScope !== undefined) this.checkedActions.set(this.syncActions, plan.actionScope)
  }

  private persist(): void {
    const pageTurns = this.adapter.supportsPageTurnWrites?.() === true ? this.pendingTurns() : undefined
    const plan = this.buildPersistPlan(pageTurns)
    if (plan !== undefined) {
      this.adapter.saveSnapshot!(plan.snapshot, pageTurns, plan.keepActions, plan.turn)
      this.acceptPersistPlan(plan)
      signalDeviceSyncChange('reading', plan.capturedPageTurns)
      return
    }
    const rows: ReadingProgress[] = []
    this.progressByComicId.forEach((progress: ReadingProgress) => {
      rows.push(progress)
    })
    this.adapter.save(rows)
    if (this.adapter.saveSourceHistory !== undefined) {
      this.adapter.saveSourceHistory(this.listSourceHistory())
    }
    if (this.adapter.saveRemoteHistory !== undefined) this.adapter.saveRemoteHistory(this.listRemoteHistory())
  }
}

const appReaderSessionStores: Map<string, PersistentReaderSessionStore> = new Map<string, PersistentReaderSessionStore>()

// Reusing a WindowStage can leave a reader with live edits. Only the first
// launch may hand off positions, without creating a reader before recovery.
export function startupPositionReceiver(filesDir: string): StartupPositionReceiver | undefined {
  const key = normalizeReaderSessionFilePath(filesDir)
  const database = liveReaderStorage.get(filesDir)
  if (database === undefined || appReaderSessionStores.has(key)) return undefined
  return (works: Comic[], rows: ReadingProgress[], recent?: RecentShelfPage): void => {
    appReaderSessionStores.get(key)?.acceptStartupPositions(database, works, rows, recent)
  }
}

/** EntryAbility bootstrap, Index and backups share one writer for this app file. */
export function appReaderSessionStore(filesDir: string): PersistentReaderSessionStore {
  const key = normalizeReaderSessionFilePath(filesDir)
  const existing = appReaderSessionStores.get(key)
  if (existing !== undefined) return existing
  const store = new PersistentReaderSessionStore(new AppFilesReaderSessionPersistenceAdapter(filesDir))
  appReaderSessionStores.set(key, store)
  return store
}

export function createReaderSessionConfigFromComic(
  comic: Comic,
  chapterId?: ChapterId,
  preparedPages?: Page[],
  includeChapterNavigation: boolean = true,
  confirmedOrder?: ReaderChapterOrder,
): ReaderSessionConfig {
  const needsChapterOrder = includeChapterNavigation || !chapterId
  const sort = needsChapterOrder ? chapterReadingSortFor(comic.id) : undefined
  const readingChapters = includeChapterNavigation
    ? chapterReadingChaptersFor(comic.id, comic.chapters, chapterId) : comic.chapters
  const sourceOrder = needsChapterOrder ? sourceChapterOrderFor(comic.sourceRuntimeId) : undefined
  const candidate = includeChapterNavigation && sort === undefined
    ? (confirmedOrder ?? chapterOrderLocalStore.resolveComic(comic, sourceOrder)) : undefined
  const order = candidate?.sourceId === comic.sourceRuntimeId && candidate?.workId === comic.id ? candidate : undefined
  const targetChapterId = chapterId !== undefined && chapterId.length > 0
    ? chapterId
    : (firstReaderChapter(readingChapters, sourceOrder, undefined, sort, order)?.id ?? '')
  const chapter = comic.chapters.find((item) => item.id === targetChapterId)
  const pages = preparedPages ?? chapter?.pages ?? []
  // Downloads resolve images for one chapter and do not open the reader's
  // chapter picker or cross-chapter navigation.
  const navigation = includeChapterNavigation ? readerChapterNavigation(readingChapters, targetChapterId,
    sourceOrder, sort, order) : undefined
  return {
    comicId: comic.id,
    chapterId: targetChapterId,
    chapterIds: navigation?.chapterIds ?? [],
    continuationChapterIds: navigation?.continuationChapterIds,
    sourceChapterChronologyPending: comic.sourceRuntimeId !== undefined &&
      (needsSourceCatalogChronology(chapter, true) || chapterReadingMetadataPendingFor(comic.id, chapter)),
    chapterTitles: navigation?.picker.map((item: Chapter): string => readerChapterDisplayTitle(item)) ?? [],
    title: comic.title,
    chapterTitle: chapter === undefined ? undefined : readerChapterDisplayTitle(chapter),
    readingFormat: readerFormatFromTags(comic.sourceMetadata?.tags),
    totalPages: comic.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE ? pages.length : (preparedPages?.length ?? chapter?.pageCount ?? 0),
    deferredLocalArchive: isLinkedArchive(comic) || (comic.sourceKind === ComicSourceKind.LOCAL_FOLDER && chapter !== undefined &&
      isDeferredFolderArchiveChapter(chapter)),
    pageUris: isLinkedArchive(comic) && preparedPages === undefined ? [] : pages.map((page) => page.uri),
    pageIds: pages.map((page) => page.id),
    pageWidths: pages.map((page) => page.width),
    pageHeights: pages.map((page) => page.height),
    pageTextOverlays: pages.map((page) => page.sourceTextOverlay),
    pageRequiredImageDecodes: pages.map((page) => page.requiredImageDecode),
    pageTextPages: pages.map((page) => page.sourceText),
    pageTextRequests: pages.map((page) => page.sourceTextRequest),
    sourceRuntimeId: comic.sourceRuntimeId,
    sourceMangaUrl: comic.sourceRuntimeId === undefined ? undefined : comic.sourcePath,
    sourceKind: comic.sourceKind,
    remoteServerId: comic.remoteServerId,
  }
}

export function readerSessionFormat(config?: ReaderSessionConfig): ReaderSeriesFormat | undefined {
  if (config?.readingFormat !== undefined) return config.readingFormat
  // A chapter of split strip tiles can look like ordinary pages. Only
  // several unmistakably long original images establish a format by shape.
  let known = 0
  let long = 0
  const widths = config?.pageWidths ?? []
  const heights = config?.pageHeights ?? []
  for (let i = 0; i < widths.length && known < 6; i++) {
    const width = widths[i] ?? 0
    const height = heights[i] ?? 0
    if (!Number.isFinite(width) || !Number.isFinite(height) || width <= 0 || height <= 0) continue
    known++
    if (height >= width * 3) long++
  }
  return known >= 3 && long * 3 >= known * 2 ? 'webtoon' : undefined
}

export function getReaderSessionPageUri(config: ReaderSessionConfig, pageIndex: number): string {
  if (pageIndex < 0 || pageIndex >= config.pageUris.length) {
    return ''
  }
  return config.pageUris[pageIndex]
}

export function getReaderSessionPageId(config: ReaderSessionConfig, pageIndex: number): string | undefined {
  if (config.pageIds === undefined || pageIndex < 0 || pageIndex >= config.pageIds.length) {
    return undefined
  }
  return config.pageIds[pageIndex]
}

export function getReaderSessionPageWidth(config: ReaderSessionConfig, pageIndex: number): number | undefined {
  if (config.pageWidths === undefined || pageIndex < 0 || pageIndex >= config.pageWidths.length) {
    return undefined
  }
  return config.pageWidths[pageIndex]
}

export function getReaderSessionPageHeight(config: ReaderSessionConfig, pageIndex: number): number | undefined {
  if (config.pageHeights === undefined || pageIndex < 0 || pageIndex >= config.pageHeights.length) {
    return undefined
  }
  return config.pageHeights[pageIndex]
}

export function readerSessionConfigFor(
  context: common.UIAbilityContext,
  config: ReaderSessionConfig,
): ReaderSessionConfig {
  return config
}
