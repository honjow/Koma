import { common } from '@kit.AbilityKit'
import { fileIo as fs } from '@kit.CoreFileKit'
import { taskpool, util } from '@kit.ArkTS'
import { hiTraceMeter } from '@kit.PerformanceAnalysisKit'
import { writeAppTextFile } from '../model/AppFileTextPersistence'
import { BackupRestoreActivity } from '../model/BackupRestoreActivity'
import { readReadingSyncDatabaseInput, readShelfSyncDatabaseInput, ReadingSyncDatabaseInput, ShelfSyncDatabaseInput, readShelfWorksForRecovery } from '../model/UserDataSnapshot'
import {
  LIBRARY_STORE_PERSISTENCE_FILE_NAME, PersistedComic, PersistedLibraryCategory, PersistedLibraryStoreDocument,
  PersistedChapter, liveLibraryWriteRevision, liveReadingMetadata, liveReadingSources, readLibraryStoreDocument,
  liveShelfCategoryAliases, readLiveShelfSync, readLiveShelfSyncWork, usesLibraryDatabase,
  writeLiveLibrarySnapshot, writeLiveLibrarySyncEdits,
} from '../model/LibraryPersistence'
import type { LibraryShelfSyncDocument, LibraryShelfSyncEdits } from '../model/LibraryRdbStorage'
import {
  AppFilesReaderSessionPersistenceAdapter, ChapterReadingState, ReaderSessionDocumentSnapshot,
  READER_PROGRESS_PERSISTENCE_FILE_NAME, appReaderSessionStore,
  prepareLiveReadingEdits, readLiveSourceHistory, readLiveChapterSources, usesReaderDatabase,
  writeLiveReaderSnapshot, writeLiveReadingEdits,
} from '../model/ReaderSessionStore'
import type { ReaderSyncWorkScope } from '../model/ReaderRdbStorage'
import {
  DEFAULT_READER_PREFERENCES, ReaderDeviceSyncPreferences, ReaderJournalPreferences, ReaderImageFitMode, ReaderPageMode, ReaderPreferencesStore,
  ReaderSeriesModeOverride,
} from '../model/ReaderPreferencesStore'
import { ReadingDirection, ReadingProgress } from '../model/ComicModels'
import { SourceReadHistoryEntry } from '../model/SourceReaderSession'
import { SearchHistoryEntry, SearchHistoryStore, SearchHistorySyncRevision } from '../model/SearchHistoryStore'
import { sourceLibraryComicId } from '../model/SourceLibraryComic'
import type { LibrarySmartCategory, LibrarySmartFilter } from '../model/LibrarySmartCategory'
import { SourceIndexDeviceSyncSnapshot, SourceIndexService } from '../sourceRuntime/SourceIndexService'
import { isValidHttpUrl, normalizeIndexUrl, SourceIndexRepository, subscriptionIdentity } from '../sourceRuntime/SourceIndexMetadata'
import { DeviceSyncOwner, SyncApplyGroup } from './DeviceSyncOwner'
import { isSyncReplica, SyncEdit, SyncFact, SyncGroup } from './DeviceSyncFacts'
import {
  CATEGORY_SYNC_PREFIX, syncCatalogAddress, syncCatalogRecordKey, syncCoverAddress, SyncChapterCatalog, SyncPositionValue, SyncReaderMode, SyncRecentValue, SyncSubscription,
  SyncWorkLabel, syncKey, syncKeyParts, syncPublicLabel, syncReadingIdentity, syncReadingPosition,
  syncShelfLabel, syncShelfMove, syncShelfMoveDestination,
  syncGroupVisibleValue, SyncShelfMove, SyncSmartCategory,
} from './DeviceSyncData'
import { DATABASE_READING_REVISION_PREFIX, DeviceSyncStorage, SyncGroupState, SyncLocalDocument, SyncLocalSnapshot, SyncLocalValue, SyncOwnerRevision, SyncPreparedReceipt, SyncReadingReceipt, SyncSavedConnection,
  SyncReadingRestoreCandidate, SyncRestoreEdit, prepareSyncGroup, prepareSyncOwnerJournal, syncArchiveGroups, syncGroupFacts,
  writeSyncParts } from './DeviceSyncStorage'
import { deviceSyncActionCaptureKey, deviceSyncCaptureKey, SyncCaptureId, SyncReadingActionCapture,
  SyncReadingCapture, SyncReadingPositionId, SyncReadingActionScope, SyncReadingSource, SyncLocalShelfMove } from './DeviceSyncSignals'
import { syncDigest } from './DeviceSyncWire'
import { packInputRows } from './DeviceSyncPlanner'
import { DeviceSyncSliceBudget } from './DeviceSyncMetrics'
import { applyFootprintChanges, FootprintChanges, footprintSyncChanges, footprintSyncSnapshot } from './DeviceSyncFootprints'
import { prepareDatabaseSearchEdit, projectDatabaseSearchSnapshot, verifyDatabaseSearchRevision } from './DeviceSyncSearchSnapshot'
import {
  appendReadingChapter, appendReadingProgress, buildSyncReadingSnapshot, recentFromLocal, readingLibrarySnapshot,
  databaseReadingRevision, databaseReadingShelfRevision, readingRowsRevision,
  projectDatabaseReading, protectReadingPosition, rememberReadingMetadata, SyncReadingProtection,
  rememberLibraryIdentity, rememberChapterIdentity, rememberHistoryIdentity, rememberFactIdentity,
  SyncLocalReadingWork, SyncProjectedReadingSnapshot, validDate,
} from './DeviceSyncReadingSnapshot'
import {
  applyProjectionAliases, CommitProjection, prepareProjection, projectionLookup, ProjectionRequest,
  readSyncProjection, ReceivedReadingEdit, SyncProjectionLookup,
} from './DeviceSyncProjection'
import { FAVORITE, READ_LATER, categoryAliases, categoryMembershipAliases,
  emptySyncLibrary, matchesShelfWork, originalCategoryName, PreparedSyncShelf,
  prepareSyncShelfDocument, prepareSyncShelfRows, sharedCategoryRecord, shelfSourceCover, shelfWork, smartCategoryKey,
  SyncLocalCategory, SyncProjection, SyncResumeProof, SyncSourceIdentity, toLocalCategory,
  toSharedCategory } from './DeviceSyncShelfApply'

const SYNC_PROJECTION = 'device-sync-projection.v1.json'
const SYNC_JOURNAL = 'device-sync-local-commit.v1.json'
const SHELF_ROW_REVISION_PREFIX = 'shelf-rdb:'

export interface SyncShelfRemoval {
  id: string
  title: string
  source: string
  work: string
}

interface SyncFileImage {
  name: string
  before?: string
  after: string
}

interface LocalJournal {
  id: string
  files: SyncFileImage[]
  filesStarted?: boolean
  readingEdits?: SyncReadingEdits
  shelfEdits?: LibraryShelfSyncEdits
  previousPreferences?: ReaderJournalPreferences
  nextPreferences?: ReaderJournalPreferences
  footprints?: FootprintChanges
  previousSearch?: SearchHistoryEntry[]
  nextSearch?: SearchHistoryEntry[]
  previousSubscriptions?: SourceIndexDeviceSyncSnapshot
  nextSubscriptions?: SourceIndexDeviceSyncSnapshot
}

interface SyncReadingEdits {
  scope: ReaderSyncWorkScope[]
  before: ReaderSessionDocumentSnapshot
  after: ReaderSessionDocumentSnapshot
}

interface ReadingOutboxDraft {
  positions?: SyncReadingCapture[]
  actions?: SyncReadingActionCapture[]
}

interface PreparedSyncReadingEdits {
  edits: SyncReadingEdits
  current: () => boolean
}

interface ParsedReadingChange {
  key: string[]
  comicId: string
  value: string
}

function largeOwnerJournal(journal: LocalJournal): boolean {
  const reading = journal.readingEdits
  if (reading !== undefined && (reading.before.chapters.length + reading.after.chapters.length +
    (reading.before.syncPositions?.length ?? 0) + (reading.before.syncActions?.length ?? 0) + reading.scope.length > 128)) {
    return true
  }
  if ((journal.footprints?.ids.length ?? 0) > 64) return true
  if ((journal.previousSearch?.length ?? 0) + (journal.nextSearch?.length ?? 0) > 128) return true
  if (journal.previousPreferences !== undefined && journal.nextPreferences !== undefined &&
    Object.keys(journal.previousPreferences.books).length + Object.keys(journal.nextPreferences.books).length > 128) return true
  return (journal.shelfEdits?.comicIds.length ?? 0) > 128 ||
    journal.files.some((file: SyncFileImage): boolean => file.after.length + (file.before?.length ?? 0) > 131072)
}

interface SyncParsedLibrary {
  library: PersistedLibraryStoreDocument
  catalogs?: Record<string, SyncLocalValue[]>
}

/** @throws 同步文件检查或读取失败时向调用者传播。 */
function readFile(path: string): string | undefined {
  return fs.accessSync(path) ? fs.readTextSync(path, { encoding: 'utf-8' }) : undefined
}

/** @throws 快照文件检查或读取失败时向调用者传播。 */
async function readSnapshotFile(path: string): Promise<string | undefined> {
  return await fs.access(path) ? await fs.readText(path, { encoding: 'utf-8' }) : undefined
}

@Concurrent
function hashSyncSnapshot(parts: string[]): string {
  return syncDigest(parts.join(''))
}

/** @throws 快照读取或摘要计算失败时向同步流程传播。 */
@Concurrent
function hashReadingSyncSnapshot(directory: string, rawLibrary: string | null, rawReading: string | null,
  side: string, archive: string): string {
  const library = rawLibrary === null ? emptySyncLibrary() : readLibraryStoreDocument(rawLibrary)
  const reading = new AppFilesReaderSessionPersistenceAdapter(directory).loadSnapshot(rawReading)
  return syncDigest([readingLibrarySnapshot(library, reading), rawReading ?? '', side, archive].join(''))
}

@Concurrent
function parseReadingSnapshot(directory: string, persistedText: string | null): ReaderSessionDocumentSnapshot {
  return new AppFilesReaderSessionPersistenceAdapter(directory).loadSnapshot(persistedText)
}

/** @throws 快照读取或投影失败时向同步流程传播。 */
@Concurrent
function projectReadingSnapshot(directory: string, projectionName: string, archive: string,
  facts: string[], space?: string, shelf?: string | null, reading?: string | null): SyncProjectedReadingSnapshot {
  const input = [projectionName, LIBRARY_STORE_PERSISTENCE_FILE_NAME, READER_PROGRESS_PERSISTENCE_FILE_NAME]
    .map((name: string): string | null => {
      if (name === LIBRARY_STORE_PERSISTENCE_FILE_NAME && shelf !== undefined) return shelf
      if (name === READER_PROGRESS_PERSISTENCE_FILE_NAME && reading !== undefined) return reading
      const path = directory + '/' + name
      return fs.accessSync(path) ? fs.readTextSync(path, { encoding: 'utf-8' }) : null
    })
  return buildSyncReadingSnapshot(directory, input[1], input[2], input[0] ?? '', archive, facts, space)
}

/** @throws 数据库快照或投影文件读取失败时向任务调用者传播。 */
@Concurrent
async function projectDatabaseReadingSnapshot(context: common.UIAbilityContext, projectionName: string, archive: string,
  facts: string[], space?: string): Promise<SyncProjectedReadingSnapshot> {
  const input = await readReadingSyncDatabaseInput(context)
  const path = context.filesDir + '/' + projectionName
  const side = fs.accessSync(path) ? fs.readTextSync(path, { encoding: 'utf-8' }) : ''
  return projectDatabaseReading(input.works, input.reading, side, archive, facts, space)
}

/** @throws 阅读数据库快照读取失败时向同步提交校验流程传播。 */
@Concurrent
async function hashDatabaseReadingSnapshot(context: common.UIAbilityContext, side: string,
  archive: string): Promise<string> {
  const input = await readReadingSyncDatabaseInput(context)
  return databaseReadingRevision(input.works, input.reading, side, archive)
}

@Concurrent
function prepareSyncShelf(raw: string | null, changes: SyncLocalValue[], projectionText: string,
  acceptedRemoval: string, replica: string, relational: boolean): PreparedSyncShelf {
  return prepareSyncShelfDocument(raw, changes, projectionText, acceptedRemoval, replica, relational)
}

@Concurrent
function prepareDatabaseSyncShelf(library: PersistedLibraryStoreDocument | undefined, changes: SyncLocalValue[], projectionText: string,
  acceptedRemoval: string, replica: string): PreparedSyncShelf {
  return prepareSyncShelfRows(library, changes, projectionText, acceptedRemoval, replica)
}

@Concurrent
function parseSyncLibrary(raw: string): PersistedLibraryStoreDocument {
  return readLibraryStoreDocument(raw)
}

function row(values: SyncLocalValue[], key: string[], value: string | boolean | Object): void {
  values.push({ key: syncKey(key), value: JSON.stringify(value) })
}

interface ReaderSettingsSnapshotInput {
  // undefined selects RDB. null denotes a missing legacy owner file.
  shelfFile?: string | null
  readingFile?: string | null
  side?: string
  aliases?: Map<string, string>
  revisionOnly: boolean
}

/** Both planning and verification cover the exact same shelf and reading
 * revisions as older pending intents. Neither transfers those databases to
 * the caller. Verification also skips building labels and per-book values.
 * @throws 任一所有者或投影读取、解析失败时中止，不以空书架或部分历史继续。 */
@Concurrent
async function projectReaderSettings(context: common.UIAbilityContext, input: ReaderSettingsSnapshotInput,
  preferences: ReaderDeviceSyncPreferences, values: SyncLocalValue[], defaultKeys: string[]): Promise<SyncLocalSnapshot> {
  if (input.side !== undefined) readSyncProjection(input.side, input.aliases)
  const shelf = input.shelfFile === undefined ? await readShelfSyncDatabaseInput(context) : undefined
  const library = shelf?.library ?? (input.shelfFile === null || input.shelfFile === undefined ?
    emptySyncLibrary() : readLibraryStoreDocument(input.shelfFile))
  const reading = input.readingFile === undefined ? (await readReadingSyncDatabaseInput(context)).reading :
    new AppFilesReaderSessionPersistenceAdapter(context.filesDir).loadSnapshot(input.readingFile)
  const readingRevision = input.readingFile === undefined ? readingRowsRevision(reading) : input.readingFile ?? ''
  const revision = syncDigest([JSON.stringify(preferences), shelf?.revision ?? input.shelfFile ?? '', readingRevision].join(''))
  if (input.revisionOnly) return { values: [], revision, skipped: 0 }

  const ids = Object.keys(preferences.books)
  const labels: Record<string, string> = {}
  const retainedDeletionKeys = values.map((item: SyncLocalValue): string => item.key)
  let skipped = 0
  if (ids.length > 0) {
    const identities = new Map<string, SyncLocalReadingWork>()
    const titles = new Map<string, string>()
    for (const comic of library.comics) {
      rememberLibraryIdentity(identities, comic)
      if (!titles.has(comic.id)) titles.set(comic.id, comic.title)
    }
    for (const chapter of reading.chapters) rememberChapterIdentity(identities, chapter)
    for (const entry of reading.sourceHistory) rememberHistoryIdentity(identities, entry)
    for (const id of ids) {
      const identity = identities.get(id)
      if (identity === undefined) {
        skipped++
        continue
      }
      const book = preferences.books[id]
      const key = syncKey(['book-mode', identity.source, identity.work])
      const label = titles.get(id)
      if (label !== undefined) labels[key] = label
      const value: SyncReaderMode = { mode: book.pageMode, direction: book.readingDirection }
      values.push({ key, value: JSON.stringify(value) })
    }
  }
  return { values, revision, skipped, labels, defaultKeys,
    unsetKeys: preferences.unsetFields?.map((name: string): string => syncKey(['global', name])), retainedDeletionKeys }
}

// Sample the clock in small batches for cheap lookups. A shelf deletion
// check can itself walk the catalog, so check the budget before each one.
async function scanSyncSnapshotRows<T>(rows: T[], work: DeviceSyncSliceBudget,
  visit: (row: T, index: number) => void, stride: number = 16): Promise<void> {
  for (let index = 0; index < rows.length; index++) {
    if (index % stride === 0) {
      const pause = work.yieldIfNeeded()
      if (pause !== undefined) await pause
    }
    visit(rows[index], index)
  }
}

function makeProgress(comicId: string, chapterId: string, position: SyncPositionValue, isRead: boolean,
  updatedAt: number, previous?: ReadingProgress): ReadingProgress {
  return { comicId, chapterId, pageIndex: position.page, totalPages: position.total,
    progressRatio: (position.page + 1) / position.total, completed: isRead, updatedAt,
    columnMode: previous?.columnMode }
}

function datedProgress(source: ReadingProgress, updatedAt: number): ReadingProgress {
  return { comicId: source.comicId, chapterId: source.chapterId, pageId: source.pageId,
    pageIndex: source.pageIndex, totalPages: source.totalPages, progressRatio: source.progressRatio,
    completed: source.completed, updatedAt, columnMode: source.columnMode }
}

function knownWork(source: string | undefined, work: string | undefined): SyncSourceIdentity | undefined {
  return source !== undefined && work !== undefined && syncReadingIdentity(source, work) ? { source, work } : undefined
}

@Concurrent
function syncChapterCatalogRows(source: string, work: string, ids: string[], date: number): SyncLocalValue[] {
  const blocks: string[][] = []
  let current: string[] = []
  let length = 2
  for (const id of ids) {
    if (!syncReadingIdentity(source, work, id)) return []
    const size = JSON.stringify(id).length + 1
    if (length + size > 4096 && current.length > 0) { blocks.push(current); current = []; length = 2 }
    current.push(id)
    length += size
  }
  if (current.length > 0) blocks.push(current)
  const digest = syncDigest(JSON.stringify(ids))
  const header: SyncChapterCatalog = { digest, count: ids.length, blocks: blocks.length, date }
  const values: SyncLocalValue[] = []
  values.push({ key: syncKey(['chapter-catalog', source, work]), value: JSON.stringify(header) })
  blocks.forEach((ids: string[], index: number): void => {
    values.push({ key: syncKey(['chapter-catalog-block', source, work, digest, index.toString()]), value: JSON.stringify(ids) })
  })
  return values
}

function shelfLabel(comic: PersistedComic, source: string): SyncWorkLabel {
  return syncShelfLabel(source, comic.title, comic.sourceMetadata?.sourceName ?? '', comic.sourcePath)
}

// Legacy snapshots may contain the same key more than once. The first
// receipt wins for actions. Positions and history also have to match the
// capture ID, so keep the first receipt for each additional ID as well.
class ReadingReceiptLookup {
  private readonly first = new Map<string, SyncReadingReceipt>()
  private readonly more = new Map<string, Map<string, SyncReadingReceipt>>()

  add(row: SyncReadingReceipt): void {
    const first = this.first.get(row.key)
    if (first === undefined) {
      this.first.set(row.key, row)
      return
    }
    if (first.id === row.id) return
    let other = this.more.get(row.key)
    if (other === undefined) {
      other = new Map<string, SyncReadingReceipt>()
      this.more.set(row.key, other)
    }
    if (!other.has(row.id)) other.set(row.id, row)
  }

  get(key: string, id?: string): SyncReadingReceipt | undefined {
    const first = this.first.get(key)
    if (first === undefined || id === undefined || first.id === id) return first
    return this.more.get(key)?.get(id)
  }
}

interface ReadingReceiptIndex {
  length: number
  lookups: number
  lookup?: ReadingReceiptLookup
  actionScope?: SyncReadingActionScope
}

const RECEIPT_INDEX_SIZE = 64
const RECEIPT_INDEX_LOOKUPS = 4
const RECEIPT_SCOPE_LIMIT = 256

const BACKGROUND_PROJECTION_CHARS = 65536

// A shelf snapshot needs category membership and ordering, never an entire
// history of received page positions. The revision still covers the raw file.
@Concurrent
function snapshotShelfProjection(raw: string, aliases?: Map<string, string>): SyncProjection {
  const full = readSyncProjection(raw, aliases)
  return { categories: full.categories, projectedOrder: full.projectedOrder, categoryOrder: full.categoryOrder,
    blockedShelf: full.blockedShelf, readingProofs: [], acceptedQueries: [], receivedQueries: [], subscriptions: [] }
}

/** @throws 透传准备投影的错误，禁止发布不完整的回执。 */
@Concurrent
function prepareCommitProjection(request: ProjectionRequest): CommitProjection {
  return prepareProjection(request)
}

/** @throws 投影损坏或读取失败时不发布局部结果。 */
@Concurrent
function indexSyncProjection(path: string, body?: string): SyncProjectionLookup {
  const raw = body ?? fs.readTextSync(path, { encoding: 'utf-8' })
  return projectionLookup(JSON.parse(raw) as SyncProjection)
}

export class KomaDeviceSyncOwners implements DeviceSyncOwner {
  private readonly context: common.UIAbilityContext
  private readonly storage: DeviceSyncStorage
  private readonly projectionName: string
  private readonly journalName: string
  private companion?: KomaDeviceSyncOwners
  private publisher?: (groups: SyncGroup[], readingComicIds?: string[], shelfEdits?: LibraryShelfSyncEdits) => void
  private snapshotLibraryRaw: string | undefined
  private snapshotLibrary: SyncParsedLibrary | undefined
  private searchHistoryRevision?: SearchHistorySyncRevision
  private readonly receiptIndexes: WeakMap<SyncReadingReceipt[], ReadingReceiptIndex> = new WeakMap()
  private projectionIndex?: SyncProjectionLookup
  private projectionIdentity?: string

  constructor(context: common.UIAbilityContext, storage: DeviceSyncStorage, cloud: boolean = false) {
    this.context = context
    this.storage = storage
    this.projectionName = cloud ? 'huawei-sync-projection.v1.json' : SYNC_PROJECTION
    this.journalName = cloud ? 'huawei-sync-local-commit.v1.json' : SYNC_JOURNAL
  }

  recoverAlongside(other: KomaDeviceSyncOwners): void {
    this.companion = other
  }

  publishWith(publisher: (groups: SyncGroup[], readingComicIds?: string[], shelfEdits?: LibraryShelfSyncEdits) => void): void {
    this.publisher = publisher
  }

  readingLabels(keys: string[], snapshot?: PersistedLibraryStoreDocument,
    sourceHistory?: SourceReadHistoryEntry[]): Record<string, string> {
    const labels: Record<string, string> = {}
    if (keys.length === 0) return labels
    const library = snapshot ?? this.library()
    const history = sourceHistory ?? appReaderSessionStore(this.context.filesDir).listSourceHistory()
    for (const key of keys) {
      const parts = syncKeyParts(key)
      if (parts.length < 3) continue
      const comic = library.comics.find((item: PersistedComic): boolean =>
        item.sourceRuntimeId === parts[1] && item.remoteResourceId === parts[2])
      const entry = history.find((item: SourceReadHistoryEntry): boolean => item.sourceId === parts[1] && item.mangaId === parts[2])
      const title = comic?.title ?? entry?.title
      if (title === undefined) continue
      const chapter = parts.length > 3 ? comic?.chapters.find((item: PersistedChapter): boolean => item.id === parts[3])?.title ??
        (comic === undefined || !usesLibraryDatabase(this.context.filesDir) ? undefined :
          liveReadingMetadata(this.context.filesDir, comic.id, parts[3])[0]?.chapterTitle) ??
        (entry?.chapterId === parts[3] ? entry.chapterTitle : undefined) ?? parts[3] : ''
      labels[key] = title + (chapter ? ' · ' + chapter : '')
    }
    return labels
  }

  private path(name: string): string {
    return this.context.filesDir + '/' + name
  }

  private readOwnerFile(name: string): string | undefined {
    if (name === LIBRARY_STORE_PERSISTENCE_FILE_NAME && usesLibraryDatabase(this.context.filesDir)) throw new Error('shelf_file_snapshot_disabled')
    if (name === READER_PROGRESS_PERSISTENCE_FILE_NAME && usesReaderDatabase(this.context.filesDir)) throw new Error('reading_file_snapshot_disabled')
    try {
      return readFile(this.path(name))
    } catch (_error) {
      console.error('[Sync] step=owner_file_read_failed')
      throw new Error('sync_local_state_invalid')
    }
  }

  private usesShelfRows(): boolean {
    return usesLibraryDatabase(this.context.filesDir)
  }

  /** @throws 非法快照路径或读取失败时向同步快照与提交流程传播。 */
  private async readOwnerSnapshot(name: string, shelfRows: boolean = false): Promise<string | undefined> {
    if ((name === LIBRARY_STORE_PERSISTENCE_FILE_NAME && usesLibraryDatabase(this.context.filesDir)) ||
      (name === READER_PROGRESS_PERSISTENCE_FILE_NAME && usesReaderDatabase(this.context.filesDir))) {
      throw new Error('sync_file_snapshot_disabled')
    }
    return readSnapshotFile(this.path(name))
  }

  /** @throws 写入或删除失败时向同步提交或日志恢复流程传播。 */
  private writeOwnerFile(name: string, body?: string, stagedProjection?: string): void {
    if (name === this.projectionName) {
      this.projectionIndex = undefined
      if (stagedProjection !== undefined) {
        fs.renameSync(stagedProjection, this.path(name))
        return
      }
    }
    if (name === LIBRARY_STORE_PERSISTENCE_FILE_NAME) {
      writeLiveLibrarySnapshot(this.context.filesDir, body)
    } else if (name === READER_PROGRESS_PERSISTENCE_FILE_NAME) {
      writeLiveReaderSnapshot(this.context.filesDir, body)
    } else if (body !== undefined) {
      writeAppTextFile(this.path(name), body)
    } else if (fs.accessSync(this.path(name))) {
      fs.unlinkSync(this.path(name))
    }
  }

  // The owner replaces files atomically, including on rollback. Check the
  // pathname as well so a different owner or a restore cannot reuse old data.
  // A failed stat disables reuse. The normal read still distinguishes an
  // absent file from one that could not be read.
  private projectionFileId(): string | undefined {
    const path = this.path(this.projectionName)
    try {
      if (!fs.accessSync(path)) return ''
      const stat = fs.statSync(path)
      return [stat.ino, stat.size, stat.mtime, stat.ctime].join('/')
    } catch (_error) {
      return undefined
    }
  }

  private currentProjection(): SyncProjectionLookup | undefined {
    const identity = this.projectionFileId()
    if (identity !== undefined && identity === this.projectionIdentity && this.projectionIndex !== undefined) {
      return this.projectionIndex
    }
    this.projectionIndex = undefined
    if (identity === '') return undefined
    const raw = this.readOwnerFile(this.projectionName)
    if (raw === undefined) return undefined
    if (identity !== undefined && identity !== this.projectionFileId()) throw new Error('sync_local_changed')
    try {
      this.projectionIndex = indexSyncProjection(this.path(this.projectionName), raw)
      this.projectionIdentity = identity
      return this.projectionIndex
    } catch (_error) {
      console.error('[Sync] step=projection_index_failed')
      throw new Error('sync_local_state_invalid')
    }
  }

  /** @throws 投影读取失败时交给同步入口处理。 */
  async prepareProjectionLookup(): Promise<void> {
    const identity = this.projectionFileId()
    if (!identity || (identity === this.projectionIdentity && this.projectionIndex !== undefined)) return
    const index = await taskpool.execute(indexSyncProjection, this.path(this.projectionName)) as SyncProjectionLookup
    if (identity === this.projectionFileId()) {
      this.projectionIndex = index
      this.projectionIdentity = identity
    }
  }

  // Category aliases can change independently of WebDAV. Apply them to a
  // fresh mapping each time and keep the exact on-disk IDs in the index.
  private categoryProjection(): SyncProjection {
    const projection = readSyncProjection(null)
    const index = this.currentProjection()
    if (index === undefined) return projection
    projection.categories = index.categories.map((row: SyncLocalCategory): SyncLocalCategory => ({
      local: row.local, shared: row.shared, localOnly: row.localOnly, originalName: row.originalName,
      displayedName: row.displayedName, mergedInto: row.mergedInto, members: row.members,
    }))
    return applyProjectionAliases(projection, liveShelfCategoryAliases(this.context.filesDir))
  }

  /** @throws 解析、合并或提交前复核失败时不发布新投影。 */
  private async commitProjection(request: ProjectionRequest): Promise<CommitProjection> {
    if ((request.raw?.length ?? 0) <= BACKGROUND_PROJECTION_CHARS && request.receipts.length <= 1) {
      return prepareProjection(request)
    }
    return await taskpool.execute(prepareCommitProjection, request) as CommitProjection
  }

  private library(shelfRows: boolean = false): PersistedLibraryStoreDocument {
    if (usesLibraryDatabase(this.context.filesDir)) return readLiveShelfSync(this.context.filesDir) ?? emptySyncLibrary()
    const raw = this.readOwnerFile(LIBRARY_STORE_PERSISTENCE_FILE_NAME)
    if (raw === undefined) {
      return emptySyncLibrary()
    }
    return readLibraryStoreDocument(raw)
  }

  /** @throws 书架快照解析或章节目录投影失败时向同步流程传播。 */
  private async libraryForSnapshot(raw: string | undefined, includeCatalogs: boolean, input?: ShelfSyncDatabaseInput): Promise<SyncParsedLibrary> {
    const key = input?.revision ?? raw
    if (this.snapshotLibrary !== undefined && this.snapshotLibraryRaw === key &&
      (!includeCatalogs || this.snapshotLibrary.catalogs !== undefined)) return this.snapshotLibrary
    const library = this.snapshotLibraryRaw === key && this.snapshotLibrary !== undefined
      ? this.snapshotLibrary.library
      : (input !== undefined ? input.library ?? emptySyncLibrary() :
        raw === undefined ? emptySyncLibrary() : await taskpool.execute(parseSyncLibrary, raw) as PersistedLibraryStoreDocument)
    const document: SyncParsedLibrary = { library }
    if (includeCatalogs) {
      const catalogs: Record<string, SyncLocalValue[]> = {}
      for (const comic of library.comics) {
        const identity = shelfWork(comic)
        const ids = comic.sourceMetadata?.sharedChapterIds
        if (identity === undefined || ids === undefined) continue
        catalogs[comic.id] = await taskpool.execute(syncChapterCatalogRows, identity.source, identity.work, ids,
          comic.sourceMetadata?.chapterCatalogUpdatedAt ?? 0) as SyncLocalValue[]
      }
      document.catalogs = catalogs
    }
    this.snapshotLibraryRaw = key
    this.snapshotLibrary = document
    return document
  }

  private reading(): ReaderSessionDocumentSnapshot {
    return new AppFilesReaderSessionPersistenceAdapter(this.context.filesDir).loadSnapshot()
  }

  private sharedSmartRule(rule: LibrarySmartFilter, projection: SyncProjection): LibrarySmartFilter {
    const value = rule.value
    if (rule.method !== 'category' || value === undefined || value === 'uncategorized') return rule
    const mapping = projection.categories.find((row: SyncLocalCategory): boolean => row.local === value)
    const shared = value.startsWith(CATEGORY_SYNC_PREFIX) ? value.slice(CATEGORY_SYNC_PREFIX.length) : ''
    // Keep a deleted category's identity so the rule continues to match
    // nothing until that category reappears. Never map by the displayed name.
    const category = mapping?.shared ?? (isSyncReplica(shared) ? shared : toSharedCategory(value, projection, this.storage.load().replica))
    return { method: rule.method, value: category, exclude: rule.exclude }
  }

  private readingFacts(): SyncFact[] {
    return syncGroupFacts(this.storage.load().active?.groups.find((item: SyncGroupState): boolean => item.id === 'reading'))
  }

  localReadingRecent(capture: SyncReadingCapture): SyncRecentValue {
    return capture.recent ?? recentFromLocal(capture.source, capture.chapterId, capture.date, capture.page,
      this.readingIdentity(capture.comicId, capture.chapterId))
  }

  readingIdentity(comicId: string, chapterId?: string): SyncLocalReadingWork | undefined {
    return this.readingWorks([comicId], comicId, chapterId).get(comicId)
  }

  // 待发动作只认本次操作开始时的来源。第一条历史优先于书架，再取首个有效的章节来源，
  // 最后才查同步记录。只有补写旧页位的标题时，即使已有历史也需要书架的元数据。
  private readingWorks(ids: string[], labelId?: string, chapterId?: string): Map<string, SyncLocalReadingWork> {
    const result = new Map<string, SyncLocalReadingWork>()
    const missing = new Set<string>(ids)
    try {
      this.localReadingWorks(result, missing, labelId, chapterId)
    } catch (error) {
      console.warn('[DeviceSync] reading_identity_read_failed')
      throw error as Error
    }
    if (missing.size > 0) {
      for (const fact of this.readingFacts()) {
        const parts = syncKeyParts(fact.key)
        const id = sourceLibraryComicId(parts[1], parts[2])
        if (missing.delete(id)) result.set(id, { source: parts[1], work: parts[2] })
        if (missing.size === 0) break
      }
    }
    return result
  }

  /** @throws 本机来源查询失败时终止本次待发操作，不能当成无来源跳过。 */
  private localReadingWorks(result: Map<string, SyncLocalReadingWork>, missing: Set<string>,
    labelId?: string, chapterId?: string): void {
    const dir = this.context.filesDir
    const reading = usesReaderDatabase(dir) ? undefined : this.reading()
    const history = reading?.sourceHistory ?? readLiveSourceHistory(dir, Array.from(missing))
    const shelfDatabase = usesLibraryDatabase(dir)
    if (labelId !== undefined && shelfDatabase) {
      const shelf = liveReadingMetadata(dir, labelId, chapterId)[0]
      if (shelf !== undefined) rememberReadingMetadata(result, shelf)
    }
    if (!shelfDatabase) {
      const seen = new Set<string>()
      for (const comic of this.library().comics) {
        if (!missing.has(comic.id) || seen.has(comic.id)) continue
        seen.add(comic.id)
        rememberLibraryIdentity(result, comic)
        if (seen.size === missing.size) break
      }
    }
    for (const entry of history) {
      if (missing.delete(entry.comicId)) rememberHistoryIdentity(result, entry)
    }
    for (const id of result.keys()) missing.delete(id)
    if (missing.size > 0 && shelfDatabase && labelId === undefined) {
      for (const shelf of liveReadingSources(dir, Array.from(missing))) {
        if (missing.delete(shelf.comicId)) rememberReadingMetadata(result, shelf)
      }
    }
    if (missing.size > 0 && reading === undefined) {
      readLiveChapterSources(dir, Array.from(missing)).forEach((source: SyncReadingSource, id: string): void => {
        result.set(id, { source: source.source, work: source.work })
        missing.delete(id)
      })
    } else if (missing.size > 0 && reading !== undefined) {
      for (const chapter of reading.chapters) {
        if (!missing.has(chapter.comicId)) continue
        rememberChapterIdentity(result, chapter)
        if (result.has(chapter.comicId)) missing.delete(chapter.comicId)
        if (missing.size === 0) break
      }
    }
  }

  /** @throws 尚未落库或快照发生变化时不继续生成或确认设置计划。 */
  private async readerSettingsSnapshot(verify: boolean, revisionOnly: boolean, guard?: () => void): Promise<SyncLocalSnapshot> {
    const dir = this.context.filesDir
    if (verify && !BackupRestoreActivity.deviceSyncIsCommitting() &&
      !await appReaderSessionStore(dir).flushAsync()) throw new Error('sync_local_busy')
    guard?.()
    const side = await readSnapshotFile(this.path(this.projectionName))
    const input: ReaderSettingsSnapshotInput = {
      side, aliases: side === undefined ? undefined : liveShelfCategoryAliases(dir), revisionOnly,
      shelfFile: usesLibraryDatabase(dir) ? undefined : await this.readOwnerSnapshot(LIBRARY_STORE_PERSISTENCE_FILE_NAME) ?? null,
      readingFile: usesReaderDatabase(dir) ? undefined : await this.readOwnerSnapshot(READER_PROGRESS_PERSISTENCE_FILE_NAME) ?? null,
    }
    const preferences = await new ReaderPreferencesStore(this.context).captureDeviceSyncPreferences()
    guard?.()
    const values: SyncLocalValue[] = []
    const defaultKeys: string[] = []
    if (!revisionOnly) {
      const mode: SyncReaderMode = { mode: preferences.mode.pageMode, direction: preferences.mode.readingDirection }
      row(values, ['global', 'mode'], mode)
      row(values, ['global', 'animation'], preferences.pageTurnAnimation)
      row(values, ['global', 'page-number'], preferences.showPageNumber)
      row(values, ['global', 'image-fit'], preferences.imageFitMode)
      // Global controls always have a real local value. A shared tombstone
      // cannot remove that setting. Optional per-book overrides can be removed.
      const defaults = DEFAULT_READER_PREFERENCES
      if (mode.mode === defaults.pageMode && mode.direction === defaults.readingDirection) {
        defaultKeys.push(syncKey(['global', 'mode']))
      }
      if (preferences.pageTurnAnimation === defaults.pageTurnAnimation) defaultKeys.push(syncKey(['global', 'animation']))
      if (preferences.showPageNumber === defaults.showPageNumber) defaultKeys.push(syncKey(['global', 'page-number']))
      if (preferences.imageFitMode === defaults.imageFitMode) defaultKeys.push(syncKey(['global', 'image-fit']))
    }
    const result = await taskpool.execute(projectReaderSettings, this.context, input, preferences, values, defaultKeys) as SyncLocalSnapshot
    guard?.()
    return result
  }

  /** @throws 本地快照读取或校验失败、操作被取消时向同步流程传播，不能以不完整快照生成同步计划。 */
  async snapshot(group: SyncGroup, verify: boolean, guard?: () => void, shelfSpace?: string,
    includeReadingLabels: boolean = true, expectedRevision?: string, priorShelfKeys?: string[]): Promise<SyncLocalSnapshot> {
    await this.recoverPendingLocalRollback()
    guard?.()
    // An explicit first-merge read has a per-review cancellation guard. It does
    // not turn the service on or grant unrelated owner requests permission.
    const values: SyncLocalValue[] = []
    const labels: Record<string, string> = {}
    let skipped = 0
    if (group === 'reader-settings') return this.readerSettingsSnapshot(verify, false, guard)
    if (group === 'footprints') {
      const result = await footprintSyncSnapshot(this.context)
      guard?.()
      return result
    }
    if (group === 'search-history') {
      const result = await new SearchHistoryStore(this.context).captureDeviceSyncSnapshot(projectDatabaseSearchSnapshot)
      guard?.()
      this.searchHistoryRevision = result.hint
      hiTraceMeter.traceByValue('KomaDeviceSyncSearchSnapshotRows', result.snapshot.values.length)
      return result.snapshot
    }
    if (group === 'source-subscriptions') {
      const snapshot = await new SourceIndexService(this.context).captureDeviceSyncSnapshot()
      const seen = new Set<string>()
      snapshot.repositories.forEach((repo: SourceIndexRepository): void => {
        const identity = subscriptionIdentity(repo.url)
        const address = identity
        if (!syncCatalogAddress(address) || !syncCatalogAddress(identity) || seen.has(identity)) return
        seen.add(identity)
        const value: SyncSubscription = { address, label: syncPublicLabel(repo.customName ?? '', 120) }
        const key = syncCatalogRecordKey(identity)
        values.push({ key, value: JSON.stringify(value) })
        labels[key] = value.label || value.address
      })
      return { values, labels, revision: syncDigest(JSON.stringify(snapshot)), skipped }
    }
    if (group === 'reading' && !includeReadingLabels && !this.readingRestoreArchive()) {
      if (verify && !BackupRestoreActivity.deviceSyncIsCommitting() &&
        !await appReaderSessionStore(this.context.filesDir).flushAsync()) throw new Error('sync_local_busy')
      guard?.()
      const snapshot = await this.automaticReadingSnapshot(guard)
      if (!this.readingRestoreArchive()) return snapshot
      // A restore can appear while the worker runs. Keep the explicit proof
      // path, including its comparison to the archived reading identities.
    }
    const side = await readSnapshotFile(this.path(this.projectionName))
    const shelfRows = group === 'shelf' && this.usesShelfRows()
    const shelfInput = usesLibraryDatabase(this.context.filesDir)
      ? await taskpool.execute(readShelfSyncDatabaseInput, this.context) as ShelfSyncDatabaseInput : undefined
    const rawLibrary = shelfInput === undefined ? await this.readOwnerSnapshot(LIBRARY_STORE_PERSISTENCE_FILE_NAME) : undefined
    const aliases = side === undefined ? undefined : liveShelfCategoryAliases(this.context.filesDir)
    const projection = side !== undefined && side.length > BACKGROUND_PROJECTION_CHARS ?
      await taskpool.execute(snapshotShelfProjection, side, aliases) as SyncProjection : readSyncProjection(side ?? null, aliases)
    const parsed = await this.libraryForSnapshot(rawLibrary, group === 'shelf', shelfInput)
    const library = parsed.library
    guard?.()
    const work = new DeviceSyncSliceBudget((): void => { guard?.() })
    if (group === 'shelf') {
      const categories = (library.customCategories ?? []).slice().sort((a: PersistedLibraryCategory,
        b: PersistedLibraryCategory): number => a.sortOrder - b.sortOrder || a.createdAt - b.createdAt)
      const order = new Set<string>()
      const protectedKeys: string[] = []
      const replica = this.storage.load().replica
      categories.forEach((category: PersistedLibraryCategory): void => {
        if (sharedCategoryRecord(category.id, projection, replica) === undefined) return
        for (const alias of categoryAliases(category.id, projection, replica)) {
          order.add(alias.shared)
          const name = originalCategoryName(category.name, alias)
          row(values, ['category', alias.shared], name)
          labels[syncKey(['category', alias.shared])] = name
          if (category.isPrivate !== undefined) {
            row(values, ['category-privacy', alias.shared], category.isPrivate)
            labels[syncKey(['category-privacy', alias.shared])] = name
          }
        }
      })
      if (order.size > 0) {
        // A cloud download can reintroduce a category whose WebDAV ID is
        // already represented by an alias. Send each shared ID once.
        const localOrder = Array.from(order)
        const projectedOrder = Array.from(new Set(projection.projectedOrder ?? []))
        const sharedOrder = JSON.stringify(localOrder) === JSON.stringify(projectedOrder) ?
          projection.categoryOrder ?? localOrder : localOrder
        row(values, ['order'], Array.from(new Set(sharedOrder)))
      }
      const smart = library.smartCategories ?? []
      if (shelfRows) {
        // The cloud writes category and rule tables separately. An existing
        // definition with rules in flight is neither an edit nor a deletion.
        const complete = new Set<string>(smart.map((category: LibrarySmartCategory): string => smartCategoryKey(category.id)))
        for (const id of (library as LibraryShelfSyncDocument).incompleteSmartCategoryIds ?? []) {
          const key = smartCategoryKey(id)
          if (!complete.has(key)) protectedKeys.push(key)
        }
      }
      for (const category of smart) {
        const key = smartCategoryKey(category.id)
        const mapping = projection.categories.find((item: SyncLocalCategory): boolean => item.local === category.id)
        const name = mapping?.displayedName === category.name ? mapping.originalName ?? category.name : category.name
        const definition: SyncSmartCategory = { name, order: category.sortOrder, createdAt: category.createdAt,
          filters: category.filters.map((rule: LibrarySmartFilter): LibrarySmartFilter => this.sharedSmartRule(rule, projection)) }
        const value = JSON.stringify(definition)
        if (value.length > 8192) {
          protectedKeys.push(key)
          skipped++
        } else {
          values.push({ key, value })
          labels[key] = name
        }
      }
      for (const comic of library.comics) {
        const pause = work.yieldIfNeeded()
        if (pause !== undefined) await pause
        const identity = shelfWork(comic)
        if (identity === undefined || projection.blockedShelf.includes(comic.id)) {
          skipped++
          continue
        }
        const label = shelfLabel(comic, identity.source)
        row(values, ['book', identity.source, identity.work], label)
        const cover = shelfSourceCover(comic)
        if (cover !== undefined) row(values, ['cover', identity.source, identity.work], cover)
        labels[syncKey(['book', identity.source, identity.work])] = label.title
        for (const catalog of parsed.catalogs?.[comic.id] ?? []) values.push(catalog)
        comic.categoryIds?.forEach((category: string): void => {
          for (const key of categoryMembershipAliases(category, comic.id, projection, replica)) {
            row(values, ['member', identity.source, identity.work, key], true)
            labels[syncKey(['member', identity.source, identity.work, key])] = label.title + ' · ' +
              (categories.find((item: PersistedLibraryCategory): boolean => item.id === category)?.name ?? category)
          }
        })
      }
      const state = this.storage.load()
      const space = shelfSpace ?? state.active?.space
      const groups = state.active !== undefined && state.active.space === space ? state.active.groups :
        await syncArchiveGroups(state.archives?.find((item: SyncSavedConnection): boolean => item.space === space))
      const staged = groups.find((item: SyncGroupState): boolean => item.id === 'shelf')
      await prepareSyncGroup(staged, new DeviceSyncSliceBudget((): void => { guard?.() }))
      guard?.()
      const previouslyStaged = new Map<string, SyncFact>((staged?.facts ?? []).map((fact: SyncFact): [string, SyncFact] => [fact.key, fact]))
      library.syncShelfMoves?.forEach((move: SyncLocalShelfMove): void => {
        if (move.space !== space) return
        const key = syncKey(['book', move.source, move.work])
        if (values.some((value: SyncLocalValue): boolean => value.key === key)) return
        const target = move.target
        if (target === undefined) {
          protectedKeys.push(key)
          return
        }
        const sent = previouslyStaged.get(key)?.barriers.find((edit: SyncEdit): boolean => {
          const old = syncShelfMove(edit.value)
          return edit.version.replica === state.replica && old?.toSource === target.toSource && old?.toWork === target.toWork
        })
        if (sent !== undefined) {
          // An unrelated category edit must not generate a new migration.
          values.push({ key, value: sent.value })
          return
        }
        const book = library.comics.find((comic: PersistedComic): boolean => matchesShelfWork(comic, target.toSource, target.toWork))
        const memberships: string[] = []
        if (book !== undefined) {
          for (const id of book.categoryIds ?? []) {
            memberships.push(...categoryMembershipAliases(id, book.id, projection, replica))
          }
        }
        const value = JSON.stringify({ toSource: target.toSource, toWork: target.toWork,
          categories: Array.from(new Set<string>(memberships)).sort() } as SyncShelfMove)
        if (value.length > 8192) protectedKeys.push(key)
        else values.push({ key, value })
      })
      const revision = await taskpool.execute(hashSyncSnapshot, [shelfInput?.revision ?? rawLibrary ?? '', side ?? '']) as string
      const removedShelfKeys = priorShelfKeys === undefined ? undefined :
        await this.removedShelfKeys(priorShelfKeys, values, library, projection, state.replica, state.active?.space, work)
      return { values, labels, protectedKeys, removedShelfKeys,
        revision: shelfRows ? SHELF_ROW_REVISION_PREFIX + revision : revision, skipped }
    }
    if (verify && !BackupRestoreActivity.deviceSyncIsCommitting() &&
      !appReaderSessionStore(this.context.filesDir).flush()) throw new Error('sync_local_busy')
    const readingInput = usesReaderDatabase(this.context.filesDir)
      ? await taskpool.execute(readReadingSyncDatabaseInput, this.context) as ReadingSyncDatabaseInput : undefined
    const rawReading = readingInput === undefined ? await this.readOwnerSnapshot(READER_PROGRESS_PERSISTENCE_FILE_NAME) : undefined
    const reading = readingInput?.reading ?? await taskpool.execute(parseReadingSnapshot, this.context.filesDir, rawReading ?? null) as ReaderSessionDocumentSnapshot
    guard?.()
    const knownFacts = group === 'reading' ? this.readingFacts() : []
    const identities = new Map<string, SyncLocalReadingWork>()
    await scanSyncSnapshotRows(library.comics, work, (comic: PersistedComic): void =>
      rememberLibraryIdentity(identities, comic))
    await scanSyncSnapshotRows(reading.chapters, work, (chapter: ChapterReadingState): void =>
      rememberChapterIdentity(identities, chapter))
    await scanSyncSnapshotRows(reading.sourceHistory, work, (entry: SourceReadHistoryEntry): void =>
      rememberHistoryIdentity(identities, entry))
    const factsByKey = new Map<string, SyncFact>()
    await scanSyncSnapshotRows(knownFacts, work, (fact: SyncFact): void => {
      rememberFactIdentity(identities, fact)
      factsByKey.set(fact.key, fact)
    })
    guard?.()
    let readingOutsideScope = 0
    hiTraceMeter.traceByValue('KomaDeviceSyncReadingSnapshotFacts', factsByKey.size)
    for (const progress of reading.progress) {
      const pause = work.yieldIfNeeded()
      if (pause !== undefined) await pause
      readingOutsideScope += appendReadingProgress(values, progress, identities, factsByKey)
    }
    await scanSyncSnapshotRows(reading.chapters, work, (chapter: ChapterReadingState): void =>
      appendReadingChapter(values, chapter, identities, factsByKey))
    const space = this.storage.load().active?.space
    const protectedKeys = await this.protectedReadingKeys(work, [], reading, space)
    guard?.()
    const archive = this.storage.load().readingRestoreCandidates?.find((candidate: SyncReadingRestoreCandidate): boolean =>
      candidate.space === space)
    if (includeReadingLabels) {
      const knownLabels = this.readingLabels(knownFacts.map((item: SyncFact): string => item.key), library, reading.sourceHistory)
      for (const key of Object.keys(knownLabels)) if (labels[key] === undefined) labels[key] = knownLabels[key]
    }
    const revision = readingInput !== undefined ? databaseReadingRevision(readingInput.works, reading,
      side ?? '', JSON.stringify(archive ?? null)) : await taskpool.execute(hashReadingSyncSnapshot,
      this.context.filesDir, rawLibrary ?? null, rawReading ?? null, side ?? '', JSON.stringify(archive ?? null)) as string
    return { values, labels, revision,
      skipped: readingOutsideScope, readingOutsideScope,
      readingHistoryKeys: reading.sourceHistory.map((entry: SourceReadHistoryEntry): string =>
        syncKey(['recent', entry.sourceId, entry.mangaId])),
      protectedKeys,
      restoreEdits: verify && archive !== undefined ? this.restoreReadingEdits(archive, identities) : undefined }
  }

  // On a large snapshot the UI may publish a different set of receipts
  // between slices. Retry just this projection, never mix two generations.
  private async withReadingReceipts<T>(work: DeviceSyncSliceBudget, many: boolean,
    project: (rows: SyncReadingReceipt[] | undefined) => Promise<T>): Promise<T> {
    for (let attempt = 0; attempt < 6; attempt++) {
      const rows = this.storage.load().readingReceipts
      const length = rows?.length ?? 0
      if (many && rows !== undefined && rows.length >= RECEIPT_INDEX_SIZE) {
        const index = this.receiptIndex(rows)
        if (index.lookup === undefined) await this.buildReceiptLookup(rows, index, work)
      }
      const result = await project(rows)
      const current = this.storage.load().readingReceipts
      if ((length === 0 && !current?.length) || (current === rows && current?.length === length)) return result
    }
    throw new Error('sync_local_changed')
  }

  private async protectedReadingKeys(work: DeviceSyncSliceBudget, chunks: string[],
    reading?: ReaderSessionDocumentSnapshot, space?: string): Promise<string[]> {
    const count = chunks.length + (reading?.syncPositions?.length ?? 0) + (reading?.syncActions?.length ?? 0)
    if (count === 0) return []
    // One or two lookups should not build an index over a large receipt archive.
    const single = chunks.length === 1 ? JSON.parse(chunks[0]) as SyncReadingProtection[] : undefined
    const many = chunks.length > 1 || (single?.length ?? 0) * 2 >= RECEIPT_INDEX_LOOKUPS ||
      (reading?.syncPositions?.length ?? 0) * 2 + (reading?.syncActions?.length ?? 0) >= RECEIPT_INDEX_LOOKUPS
    return this.withReadingReceipts(work, many, async (rows: SyncReadingReceipt[] | undefined): Promise<string[]> => {
      const keys: string[] = []
      const seen = new Set<string>()
      const include = (key: string): void => {
        if (seen.has(key)) return
        seen.add(key)
        keys.push(key)
      }
      const hasReceipts = rows !== undefined && rows.length > 0
      const collect = (item: SyncReadingProtection): void => {
        if (hasReceipts && this.receiptIn(rows, item.receipt, item.id) !== undefined) return
        include(item.key)
        if (item.history !== undefined && (!hasReceipts ||
          this.receiptIn(rows, 'history:' + item.receipt, item.id) === undefined)) include(item.history)
        if (item.read !== undefined) include(item.read)
      }
      for (const chunk of chunks) {
        const pause = work.yieldIfNeeded()
        if (pause !== undefined) await pause
        const block = single ?? JSON.parse(chunk) as SyncReadingProtection[]
        for (const item of block) collect(item)
      }
      // Explicit review already needs the live document for labels and restore.
      if (reading !== undefined) {
        await scanSyncSnapshotRows(reading.syncPositions ?? [], work, (capture: SyncReadingCapture): void => {
          if (capture.space === space) collect(protectReadingPosition(capture))
        })
        for (const action of reading.syncActions ?? []) {
          const pause = work.yieldIfNeeded()
          if (pause !== undefined) await pause
          if (action.space !== space) continue
          const receipt = deviceSyncActionCaptureKey(action)
          if (hasReceipts && this.receiptIn(rows, receipt) !== undefined) continue
          for (let i = 0; i < action.edits.length; i++) {
            if (i > 0 && i % 64 === 0) {
              const more = work.yieldIfNeeded()
              if (more !== undefined) await more
            }
            include(action.edits[i].key)
          }
        }
      }
      return keys
    })
  }

  /** @throws 阅读快照任务或取消检查失败时向同步流程传播。 */
  private async automaticReadingSnapshot(guard?: () => void): Promise<SyncLocalSnapshot> {
    const work = new DeviceSyncSliceBudget((): void => { guard?.() })
    const facts = this.readingFacts()
    const factChunks = await packInputRows(facts, (): Promise<void> | undefined => work.yieldIfNeeded())
    guard?.()
    const space = this.storage.load().active?.space
    const archive = this.storage.load().readingRestoreCandidates?.find((candidate: SyncReadingRestoreCandidate): boolean =>
      candidate.space === space)
    const archiveText = JSON.stringify(archive ?? null)
    const dir = this.context.filesDir
    let prepared: SyncProjectedReadingSnapshot
    if (usesLibraryDatabase(dir) && usesReaderDatabase(dir)) {
      prepared = await taskpool.execute(projectDatabaseReadingSnapshot, this.context, this.projectionName,
        archiveText, factChunks, space) as SyncProjectedReadingSnapshot
    } else {
      if (usesLibraryDatabase(dir) || usesReaderDatabase(dir)) throw new Error('sync_databases_unavailable')
      const shelf: string | undefined = undefined
      const reading: string | undefined = undefined
      prepared = await taskpool.execute(projectReadingSnapshot, dir, this.projectionName,
        archiveText, factChunks, space, shelf, reading) as SyncProjectedReadingSnapshot
    }
    guard?.()
    const values: SyncLocalValue[] = []
    let returnChars = 0
    for (let index = 0; index < prepared.valueChunks.length; index += 1) {
      const pause = work.yieldIfNeeded()
      if (pause !== undefined) await pause
      const chunk = prepared.valueChunks[index]
      returnChars += chunk.length
      const rows = JSON.parse(chunk) as SyncLocalValue[]
      prepared.valueChunks[index] = ''
      for (const row of rows) values.push(row)
    }
    hiTraceMeter.traceByValue('KomaDeviceSyncReadingSnapshotFacts', facts.length)
    hiTraceMeter.traceByValue('KomaDeviceSyncReadingSnapshotReturnChars', returnChars)
    const protectedKeys = await this.protectedReadingKeys(work, prepared.protectionChunks)
    guard?.()
    return { values, labels: {}, revision: prepared.revision, skipped: prepared.skipped,
      readingOutsideScope: prepared.skipped, readingHistoryKeys: prepared.historyKeys, protectedKeys }
  }

  private readingRestoreArchive(): SyncReadingRestoreCandidate | undefined {
    const state = this.storage.load()
    return state.readingRestoreCandidates?.find((candidate: SyncReadingRestoreCandidate): boolean =>
      candidate.space === state.active?.space)
  }

  private restoreReadingEdits(archive: SyncReadingRestoreCandidate,
    identities: Map<string, SyncLocalReadingWork>): SyncRestoreEdit[] {
    const result = new Map<string, SyncRestoreEdit>()
    const lastAction = new Map<string, string>()
    for (const action of archive.actions) {
      if (!syncReadingIdentity(action.source, action.work, action.chapterId || undefined)) continue
      for (const edit of action.edits) {
        const kind = edit.kind === 'reset' && edit.value === '' ? 'delete' : edit.kind
        const value = edit.value
        const previous = result.get(edit.key)
        if (previous?.bundle !== undefined && kind === 'set') previous.followUp = value
        else result.set(edit.key, { key: edit.key, value, kind, observed: edit.observed,
          bundle: action.edits.length > 1 ? action.id : undefined })
        lastAction.set(edit.key, action.id)
      }
    }
    for (const capture of archive.positions) {
      if (!syncReadingIdentity(capture.source, capture.work, capture.chapterId)) continue
      const position = syncReadingPosition(capture.page, capture.total, capture.date)
      if (position === undefined) continue
      const recent = capture.recent ?? recentFromLocal(capture.source, capture.chapterId, capture.date, capture.page,
        identities.get(capture.comicId))
      const save = (key: string, value: string): void => {
        const priorAction = lastAction.get(key)
        if (priorAction !== undefined && !capture.observedActions.includes(priorAction)) return
        const previous = result.get(key)
        if (previous?.bundle !== undefined) previous.followUp = value
        else result.set(key, { key, value, kind: 'set', label: recent.title + ' · ' + recent.chapterTitle })
      }
      save(syncKey(['position', capture.source, capture.work, capture.chapterId]), JSON.stringify(position))
      save(syncKey(['recent', capture.source, capture.work]), JSON.stringify(recent))
      if (capture.complete) save(syncKey(['read', capture.source, capture.work, capture.chapterId]), 'true')
    }
    return Array.from(result.values())
  }

  private receiptIndex(rows: SyncReadingReceipt[]): ReadingReceiptIndex {
    let index = this.receiptIndexes.get(rows)
    if (index === undefined || index.length !== rows.length) {
      index = { length: rows.length, lookups: 0 }
      this.receiptIndexes.set(rows, index)
    }
    return index
  }

  private async buildReceiptLookup(rows: SyncReadingReceipt[], index: ReadingReceiptIndex,
    work: DeviceSyncSliceBudget): Promise<void> {
    const lookup = new ReadingReceiptLookup()
    await scanSyncSnapshotRows(rows, work, (row: SyncReadingReceipt): void => lookup.add(row))
    // An immediate flush can finish the same index during a yield. Never
    // expose a partial result, or attach one to a different receipt list.
    if (index.lookup === undefined && index.length === rows.length) index.lookup = lookup
  }

  // Even one pending position used to build the entire receipt index on
  // the fourth save. Share the snapshot reader's budget for large lists.
  // Do not touch the database for small lists or an already prepared index.
  prepareReadingReceipts(hasCaptures: () => boolean): Promise<void> | undefined {
    const rows = this.storage.load().readingReceipts
    if (rows === undefined || rows.length <= RECEIPT_SCOPE_LIMIT) return undefined
    const index = this.receiptIndex(rows)
    if (index.lookup !== undefined || !hasCaptures()) return undefined
    return this.buildReceiptLookup(rows, index, new DeviceSyncSliceBudget((): void => {}))
  }

  // Writers publish a new receipt array. Index only repeated queries on the
  // same snapshot, never retain a retired connection or rebuild per append.
  private readingReceipt(key: string, id?: string): SyncReadingReceipt | undefined {
    return this.receiptIn(this.storage.load().readingReceipts, key, id)
  }

  private receiptIn(rows: SyncReadingReceipt[] | undefined, key: string, id?: string): SyncReadingReceipt | undefined {
    if (rows === undefined) return undefined
    if (rows.length >= RECEIPT_INDEX_SIZE) {
      const index = this.receiptIndex(rows)
      if (index.lookup === undefined && ++index.lookups >= RECEIPT_INDEX_LOOKUPS) {
        const lookup = new ReadingReceiptLookup()
        for (const row of rows) lookup.add(row)
        index.lookup = lookup
      }
      if (index.lookup !== undefined) return index.lookup.get(key, id)
    }
    return rows.find((item: SyncReadingReceipt): boolean => item.key === key && (id === undefined || item.id === id))
  }

  readingAcknowledged(capture: SyncReadingPositionId): boolean {
    return this.readingReceipt(deviceSyncCaptureKey(capture), capture.id) !== undefined
  }

  readingHistoryAcknowledged(capture: SyncReadingCapture): boolean {
    return this.readingReceipt('history:' + deviceSyncCaptureKey(capture), capture.id) !== undefined
  }

  // Reuse the same lifetime as readingReceipt. Do not keep old receipts,
  // edits or connection data alive in a reader that outlives this snapshot.
  readingActionScope(): SyncReadingActionScope | undefined {
    try {
      const receipts = this.storage.load().readingReceipts
      if (receipts === undefined || receipts.length === 0) return { keys: [], positionKeys: [] }
      const index = this.receiptIndex(receipts)
      if (index.actionScope !== undefined) return index.actionScope
      const scope: SyncReadingActionScope = {}
      if (receipts.length <= RECEIPT_SCOPE_LIMIT) {
        const keys: SyncCaptureId[] = []
        const positions: SyncCaptureId[] = []
        for (const row of receipts) {
          if (row.key.startsWith('history:')) continue
          const parts = syncKeyParts(row.key)
          // Old action receipts match the two-part key, not the payload id.
          if (parts.length === 2) keys.push({ space: parts[0], id: parts[1] })
          if (parts.length === 3) positions.push({ space: parts[0], id: row.id })
        }
        scope.keys = keys
        scope.positionKeys = positions
      }
      index.actionScope = scope
      return scope
    } catch (_error) {
      return undefined
    }
  }

  readingActionAcknowledged(capture: SyncCaptureId): boolean {
    return this.readingActionReceipt(capture) !== undefined
  }

  readingActionReceipt(capture: SyncCaptureId): SyncReadingReceipt | undefined {
    return this.readingReceipt(deviceSyncActionCaptureKey(capture))
  }

  private async removedShelfKeys(keys: string[], values: SyncLocalValue[], library: PersistedLibraryStoreDocument,
    projection: SyncProjection, replica: string, space: string | undefined, work: DeviceSyncSliceBudget): Promise<string[]> {
    if (keys.length === 0) return []
    const absent = new Set<string>(keys)
    await scanSyncSnapshotRows(values, work, (value: SyncLocalValue): void => { absent.delete(value.key) })
    if (absent.size === 0) return []
    const comics = new Map<string, PersistedComic>()
    await scanSyncSnapshotRows(library.comics, work, (comic: PersistedComic): void => {
      if (!comics.has(comic.id)) comics.set(comic.id, comic)
    })
    const provenRemoved = (key: string): boolean => {
      const parts = syncKeyParts(key)
      if (parts[0] === 'smart-category') {
        return !(library.smartCategories ?? []).some((category: LibrarySmartCategory): boolean =>
          smartCategoryKey(category.id) === key)
      }
      if (parts[0] === 'category' || parts[0] === 'category-privacy') {
        return !(library.customCategories ?? []).some((category: PersistedLibraryCategory): boolean =>
          categoryAliases(category.id, projection, replica).some(row => row.shared === parts[1])) &&
          !projection.categories.some((category: SyncLocalCategory): boolean => category.shared === parts[1] && category.localOnly)
      }
      if (parts[0] !== 'book' && parts[0] !== 'member') return false
      const id = sourceLibraryComicId(parts[1], parts[2])
      if (projection.blockedShelf.includes(id)) return false
      if (library.syncShelfMoves?.some((move: SyncLocalShelfMove): boolean =>
        move.space === space && move.source === parts[1] && move.work === parts[2])) return false
      const comic = comics.get(id)
      if (comic === undefined) return true
      if (!matchesShelfWork(comic, parts[1], parts[2])) return false
      if (parts[0] === 'book') return false
      const local = toLocalCategory(parts[3], library, projection, replica)
      return !(comic.categoryIds ?? []).includes(local)
    }
    const removed: string[] = []
    await scanSyncSnapshotRows(Array.from(absent), work, (key: string): void => {
      if (provenRemoved(key)) removed.push(key)
    }, 1)
    return removed
  }

  private async applyReading(changes: ParsedReadingChange[], snapshot: ReaderSessionDocumentSnapshot,
    receipts: ReceivedReadingEdit[], work: DeviceSyncSliceBudget): Promise<void> {
    // Preserve the first matching row in old snapshots. Incoming positions
    // replace every proof for that chapter and move it to the end in wire order.
    const chapters = new Map<string, ChapterReadingState>()
    await scanSyncSnapshotRows(snapshot.chapters, work, (row: ChapterReadingState): void => {
      const identity = syncKey([row.comicId, row.chapterId])
      if (!chapters.has(identity)) chapters.set(identity, row)
    })
    const progressIndex = new Map<string, number>()
    await scanSyncSnapshotRows(snapshot.progress, work, (row: ReadingProgress, index: number): void => {
      const identity = syncKey([row.comicId, row.chapterId])
      if (!progressIndex.has(identity)) progressIndex.set(identity, index)
    })
    const proofs = new Map<string, ReceivedReadingEdit>()
    const recents: ParsedReadingChange[] = []
    const covers: ParsedReadingChange[] = []
    await scanSyncSnapshotRows(changes, work, (change: ParsedReadingChange): void => {
      const key = change.key
      if (key[0] === 'recent') {
        recents.push(change)
        return
      }
      if (key[0] === 'cover') {
        if (change.value !== '') covers.push(change)
        return
      }
      const id = change.comicId
      const identity = syncKey([id, key[3]])
      let chapter = chapters.get(identity)
      if (chapter === undefined) {
        chapter = { comicId: id, chapterId: key[3], isRead: false, updatedAt: 0 }
        snapshot.chapters.push(chapter)
        chapters.set(identity, chapter)
      }
      chapter.sourceIdentity = { source: key[1], work: key[2] }
      if (key[0] === 'position') {
        proofs.delete(identity)
        if (change.value === '') {
          chapter.position = undefined
          proofs.set(identity, { comicId: id, chapterId: key[3], received: false })
        } else {
          const position = JSON.parse(change.value) as SyncPositionValue
          chapter.position = makeProgress(id, key[3], position, chapter.isRead,
            position.date ?? chapter.position?.updatedAt ?? 0, chapter.position)
          proofs.set(identity, { comicId: id, chapterId: key[3], received: true })
        }
      } else if (key[0] === 'read') {
        chapter.isRead = change.value === 'true'
      } else if (key[0] === 'bookmark') {
        chapter.bookmarked = change.value === 'true'
      }
      if (chapter.position !== undefined) chapter.position.completed = chapter.isRead
      const recent = progressIndex.get(identity)
      if (recent !== undefined) {
        const old = snapshot.progress[recent]
        if (chapter.position !== undefined) snapshot.progress[recent] = datedProgress(chapter.position, old.updatedAt)
        else {
          old.completed = chapter.isRead
          if (key[0] === 'position' && change.value === '') {
            old.pageIndex = 0
            old.totalPages = 0
            old.pageId = undefined
            old.progressRatio = 0
          }
        }
      }
    })
    proofs.forEach((proof: ReceivedReadingEdit): void => { receipts.push(proof) })
    if (recents.length > 0) {
      await this.applyRecent(recents, chapters, snapshot, receipts, work)
    }
    if (covers.length > 0) {
      const history = new Map<string, SourceReadHistoryEntry>()
      await scanSyncSnapshotRows(snapshot.sourceHistory, work, (row: SourceReadHistoryEntry): void => {
        const identity = syncKey([row.comicId, row.sourceId, row.mangaId])
        if (!history.has(identity)) history.set(identity, row)
      })
      await scanSyncSnapshotRows(covers, work, (change: ParsedReadingChange): void => {
        const key = change.key
        const row = history.get(syncKey([change.comicId, key[1], key[2]]))
        if (row !== undefined && !row.coverUri) row.coverUri = JSON.parse(change.value) as string
      })
    }
  }

  private async applyRecent(changes: ParsedReadingChange[], chapters: Map<string, ChapterReadingState>,
    snapshot: ReaderSessionDocumentSnapshot, receipts: ReceivedReadingEdit[], work: DeviceSyncSliceBudget): Promise<void> {
    const byWork = new Map<string, ReadingProgress>()
    const history = new Map<string, SourceReadHistoryEntry>()
    await scanSyncSnapshotRows(snapshot.progress, work, (row: ReadingProgress): void => {
      if (!byWork.has(row.comicId)) byWork.set(row.comicId, row)
    })
    await scanSyncSnapshotRows(snapshot.sourceHistory, work, (row: SourceReadHistoryEntry): void => {
      if (!history.has(row.comicId)) history.set(row.comicId, row)
    })
    const touched = new Set<string>()
    await scanSyncSnapshotRows(changes, work, (change: ParsedReadingChange): void => {
      const key = change.key
      const id = change.comicId
      touched.delete(id)
      touched.add(id)
      if (change.value === '') {
        byWork.delete(id)
        history.delete(id)
        return
      }
      const previous = byWork.get(id)
      const oldSource = history.get(id)
      const value = JSON.parse(change.value) as SyncRecentValue
      const known = chapters.get(syncKey([id, value.chapter]))
      const date = validDate(value.date)
      const exact = known?.position !== undefined && (value.savedPage === undefined || value.savedPage === known.position.pageIndex)
      const progress: ReadingProgress = exact && known?.position !== undefined ? datedProgress(known.position, date) :
        { comicId: id, chapterId: value.chapter, pageIndex: 0, totalPages: 0, progressRatio: 0,
          completed: known?.isRead === true, updatedAt: date, columnMode: previous?.columnMode }
      byWork.set(id, progress)
      history.set(id, { comicId: id, sourceId: key[1], mangaId: key[2], title: value.title,
        sourceName: value.sourceName, chapterId: value.chapter, chapterTitle: value.chapterTitle,
        readingFormat: oldSource?.readingFormat,
        mangaUrl: oldSource?.mangaUrl ?? value.workUrl, coverUri: oldSource?.coverUri })
    })
    snapshot.progress = snapshot.progress.filter((item: ReadingProgress): boolean => !touched.has(item.comicId))
    snapshot.sourceHistory = snapshot.sourceHistory.filter((item: SourceReadHistoryEntry): boolean => !touched.has(item.comicId))
    touched.forEach((id: string): void => {
      const progress = byWork.get(id)
      const source = history.get(id)
      receipts.push({ comicId: id, received: progress !== undefined && source !== undefined })
      if (progress === undefined || source === undefined) return
      snapshot.progress.push(progress)
      snapshot.sourceHistory.push(source)
    })
  }

  /** @throws 阅读记录读取或变更解析失败时向同步事务传播。 */
  private async prepareReadingEdits(changes: SyncLocalValue[], receipts: ReceivedReadingEdit[],
    guard: () => void): Promise<PreparedSyncReadingEdits> {
    const works = new Map<string, Set<string>>()
    const parsed: ParsedReadingChange[] = []
    const work = new DeviceSyncSliceBudget(guard)
    await scanSyncSnapshotRows(changes, work, (change: SyncLocalValue): void => {
      const key = syncKeyParts(change.key)
      const comicId = sourceLibraryComicId(key[1], key[2])
      parsed.push({ key, comicId, value: change.value })
      let chapters = works.get(comicId)
      if (chapters === undefined) {
        chapters = new Set<string>()
        works.set(comicId, chapters)
      }
      if (key[3] !== undefined) chapters.add(key[3])
      if (key[0] === 'recent' && change.value !== '') chapters.add((JSON.parse(change.value) as SyncRecentValue).chapter)
    })
    const scope: ReaderSyncWorkScope[] = []
    for (const pair of works.entries()) {
      const pause = work.yieldIfNeeded()
      if (pause !== undefined) await pause
      scope.push({ comicId: pair[0], chapterIds: Array.from(pair[1]) })
    }
    guard()
    const draft = await prepareLiveReadingEdits(this.context, scope, guard)
    const before = draft.before
    const after: ReaderSessionDocumentSnapshot = {
      progress: [], sourceHistory: [], chapters: [],
      syncPositions: before.syncPositions,
      syncActions: before.syncActions,
    }
    await scanSyncSnapshotRows(before.progress, work, (row: ReadingProgress): void => {
      after.progress.push(datedProgress(row, row.updatedAt))
    })
    await scanSyncSnapshotRows(before.sourceHistory, work, (row: SourceReadHistoryEntry): void => {
      after.sourceHistory.push({
        comicId: row.comicId, sourceId: row.sourceId, mangaId: row.mangaId, mangaUrl: row.mangaUrl, title: row.title,
        coverUri: row.coverUri, sourceName: row.sourceName, readingFormat: row.readingFormat,
        chapterId: row.chapterId, chapterTitle: row.chapterTitle,
      })
    })
    await scanSyncSnapshotRows(before.chapters, work, (row: ChapterReadingState): void => {
      after.chapters.push({
        comicId: row.comicId, chapterId: row.chapterId, sourceIdentity: row.sourceIdentity, isRead: row.isRead,
        bookmarked: row.bookmarked, updatedAt: row.updatedAt,
        position: row.position === undefined ? undefined : datedProgress(row.position, row.position.updatedAt),
      })
    })
    await this.applyReading(parsed, after, receipts, work)
    guard()
    await this.pruneReadingOutbox(after, work)
    guard()
    return { edits: { scope, before, after }, current: draft.current }
  }

  // Keep exact array identity for unchanged outbox data. A pending
  // position may reference any earlier action, including another chapter.
  private async pruneReadingOutbox(reading: ReaderSessionDocumentSnapshot, work: DeviceSyncSliceBudget): Promise<void> {
    const positions = reading.syncPositions
    const actions = reading.syncActions
    const count = (positions?.length ?? 0) + (actions?.length ?? 0)
    if (count === 0 || !this.storage.load().readingReceipts?.length) return
    const pending = await this.withReadingReceipts(work, count >= RECEIPT_INDEX_LOOKUPS,
      async (rows: SyncReadingReceipt[] | undefined): Promise<ReadingOutboxDraft> => {
        const result: ReadingOutboxDraft = { positions, actions }
        if (rows === undefined || rows.length === 0) return result
        if (positions !== undefined) {
          const kept: SyncReadingCapture[] = []
          await scanSyncSnapshotRows(positions, work, (row: SyncReadingCapture): void => {
            if (this.receiptIn(rows, deviceSyncCaptureKey(row), row.id) === undefined) kept.push(row)
          })
          if (kept.length !== positions.length) result.positions = kept
          if (kept.length > 0) return result
        }
        if (actions !== undefined) {
          const kept: SyncReadingActionCapture[] = []
          await scanSyncSnapshotRows(actions, work, (row: SyncReadingActionCapture): void => {
            if (this.receiptIn(rows, deviceSyncActionCaptureKey(row)) === undefined) kept.push(row)
          })
          if (kept.length !== actions.length) result.actions = kept
        }
        return result
      })
    reading.syncPositions = pending.positions
    reading.syncActions = pending.actions
  }

  /** @throws 用户取消或本机发生编辑时，中止准备并保留原始偏好。 */
  private async applyPreferences(changes: SyncLocalValue[], previous: ReaderJournalPreferences,
    guard: () => void): Promise<ReaderJournalPreferences> {
    const work = new DeviceSyncSliceBudget(guard)
    // Deleting and re-adding a book places it last. Rebuilding the record
    // once per removal copies the whole remaining library on the UI thread.
    const modes = new Map<string, ReaderSeriesModeOverride>()
    await scanSyncSnapshotRows(Object.keys(previous.books), work, (id: string): void => {
      modes.set(id, previous.books[id])
    })
    const preferences: ReaderJournalPreferences = {
      mode: { pageMode: previous.mode.pageMode, readingDirection: previous.mode.readingDirection },
      pageTurnAnimation: previous.pageTurnAnimation, showPageNumber: previous.showPageNumber,
      imageFitMode: previous.imageFitMode, books: {}, unsetFields: previous.unsetFields?.slice(),
    }
    const missing = new Set<string>(previous.missingKeys ?? [])
    await scanSyncSnapshotRows(changes, work, (change: SyncLocalValue): void => {
      const key = syncKeyParts(change.key)
      if (key[0] === 'book-mode' && syncReadingIdentity(key[1], key[2])) {
        const id = sourceLibraryComicId(key[1], key[2])
        if (change.value === '') {
          modes.delete(id)
        } else {
          const mode = JSON.parse(change.value) as SyncReaderMode
          modes.set(id, { pageMode: mode.mode as ReaderPageMode, readingDirection: mode.direction as ReadingDirection })
        }
      } else if (key[0] === 'global' && change.value !== '') {
        if (key[1] === 'mode') {
          const mode = JSON.parse(change.value) as SyncReaderMode
          preferences.mode = { pageMode: mode.mode as ReaderPageMode, readingDirection: mode.direction as ReadingDirection }
          missing.delete('reader.pageMode')
          missing.delete('reader.readingDirection')
        } else if (key[1] === 'animation') {
          preferences.pageTurnAnimation = change.value === 'true'
          missing.delete('reader.pageTurnAnimation')
        } else if (key[1] === 'page-number') {
          preferences.showPageNumber = change.value === 'true'
          missing.delete('reader.showPageNumber')
        } else if (key[1] === 'image-fit') {
          preferences.imageFitMode = JSON.parse(change.value) as ReaderImageFitMode
          missing.delete('reader.imageFitMode')
        }
      }
    })
    if (previous.missingKeys !== undefined) preferences.missingKeys = Array.from(missing)
    // Keep the rollback image independent, including unchanged books.
    await scanSyncSnapshotRows(Array.from(modes.keys()), work, (id: string): void => {
      const mode = modes.get(id)
      if (mode !== undefined) preferences.books[id] = { pageMode: mode.pageMode, readingDirection: mode.readingDirection }
    })
    guard()
    return preferences
  }

  private applySubscriptions(changes: SyncLocalValue[], snapshot: SourceIndexDeviceSyncSnapshot): SourceIndexDeviceSyncSnapshot {
    let repositories = snapshot.repositories.slice()
    changes.forEach((change: SyncLocalValue): void => {
      if (change.value === '') {
        repositories = repositories.filter((repo: SourceIndexRepository): boolean => syncCatalogRecordKey(subscriptionIdentity(repo.url)) !== change.key)
        return
      }
      const value = JSON.parse(change.value) as SyncSubscription
      if (!isValidHttpUrl(value.address) || syncCatalogRecordKey(subscriptionIdentity(value.address)) !== change.key) {
        throw new Error('sync_unsupported_value')
      }
      const current = repositories.find((repo: SourceIndexRepository): boolean => syncCatalogRecordKey(subscriptionIdentity(repo.url)) === change.key)
      const label = value.label || undefined
      if (current === undefined) repositories.push({ url: normalizeIndexUrl(value.address), lastUsedAt: 0, customName: label })
      else repositories[repositories.indexOf(current)] = { url: current.url, lastUsedAt: current.lastUsedAt,
        disabled: current.disabled, name: current.name, website: current.website, customName: label }
    })
    const activeUrl = snapshot.activeUrl
    return { repositories, activeUrl: activeUrl === '' || repositories.some((repo: SourceIndexRepository): boolean =>
      subscriptionIdentity(repo.url) === subscriptionIdentity(activeUrl)) ? activeUrl : repositories[0]?.url ?? '' }
  }

  private addImage(files: SyncFileImage[], name: string, before: string | undefined, after: string): void {
    if (before !== after) files.push({ name, before, after })
  }

  async validateChanges(group: SyncApplyGroup): Promise<void> {
    if (group.group !== 'source-subscriptions' || group.changes.length === 0) return
    const snapshot = await new SourceIndexService(this.context).captureDeviceSyncSnapshot()
    this.applySubscriptions(group.changes, snapshot)
  }

  /** @throws 同步校验、提交或回滚失败时向同步协调器传播。 */
  async commit(groups: SyncApplyGroup[], expected: SyncOwnerRevision[], prepareCursor: (id: string) => Promise<SyncPreparedReceipt>,
    acceptedRemoval: string = '', stillAllowed?: () => boolean): Promise<void> {
    await this.recoverPendingLocalRollback()
    await BackupRestoreActivity.waitForDeviceSyncIdle(stillAllowed)
    const reader = appReaderSessionStore(this.context.filesDir)
    if (!await reader.flushAsync()) throw new Error('sync_local_busy')
    const readerRevision = reader.currentDeviceSyncRevision()
    const checkReading = (): void => {
      if (stillAllowed?.() === false || reader.currentDeviceSyncRevision() !== readerRevision) {
        throw new Error('sync_local_changed')
      }
    }
    try {
    await BackupRestoreActivity.runDeviceSyncCommitWhenIdle(async (): Promise<void> => {
      const fileNames = [LIBRARY_STORE_PERSISTENCE_FILE_NAME, READER_PROGRESS_PERSISTENCE_FILE_NAME, this.projectionName]
      const readingRevision = expected.find((row: SyncOwnerRevision): boolean => row.group === 'reading')?.revision
      const expectedShelf = expected.find((row: SyncOwnerRevision): boolean => row.group === 'shelf')?.revision
      const databaseReading = readingRevision?.startsWith(DATABASE_READING_REVISION_PREFIX) === true
      const needsShelf = groups.some((row: SyncApplyGroup): boolean => row.group === 'shelf') ||
        expected.some((row: SyncOwnerRevision): boolean => row.group === 'shelf') ||
        (readingRevision !== undefined && !databaseReading)
      // Foreground is the sole shelf writer. Capture its revision before the
      // background read to detect edits without reopening the whole catalog.
      const shelfRevision = needsShelf && this.usesShelfRows() ? liveLibraryWriteRevision(this.context.filesDir) : undefined
      // An intent saved before the row-based fingerprint can still finish with
      // its original full-snapshot revision.
      const shelfRows = shelfRevision !== undefined
      const useReadingRows = usesReaderDatabase(this.context.filesDir)
      const needsReading = (readingRevision !== undefined && !databaseReading) || (!useReadingRows &&
        groups.some((row: SyncApplyGroup): boolean => row.group === 'reading' && row.changes.length > 0))
      const shelfInput = needsShelf && usesLibraryDatabase(this.context.filesDir)
        ? await taskpool.execute(readShelfSyncDatabaseInput, this.context) as ShelfSyncDatabaseInput : undefined
      const admitted = [needsShelf && shelfInput === undefined, needsReading, true]
      const admittedFiles = await Promise.all(fileNames.map((name: string, index: number): Promise<string | undefined> =>
        admitted[index] ? this.readOwnerSnapshot(name) : Promise.resolve(undefined)))
      const legacyReadingLibrary = admittedFiles[0]
      for (const target of expected) {
        // These revisions describe the exact persisted inputs. Rebuilding the
        // rows under the commit lock would revalidate an entire library.
        let current: string
        if (target.group === 'shelf') {
          const hash = await taskpool.execute(hashSyncSnapshot, [shelfInput?.revision ?? admittedFiles[0] ?? '', admittedFiles[2] ?? '']) as string
          current = shelfRows ? SHELF_ROW_REVISION_PREFIX + hash : hash
        } else if (target.group === 'reading') {
          const archive = JSON.stringify(this.readingRestoreArchive() ?? null)
          current = databaseReading
            ? await taskpool.execute(hashDatabaseReadingSnapshot, this.context, admittedFiles[2] ?? '', archive) as string
            : await taskpool.execute(hashReadingSyncSnapshot, this.context.filesDir, legacyReadingLibrary ?? null,
              admittedFiles[1] ?? null, admittedFiles[2] ?? '', archive) as string
        } else if (target.group === 'footprints') {
          current = (await footprintSyncSnapshot(this.context, true)).revision
        } else if (target.group === 'search-history') {
          const hint = this.searchHistoryRevision?.revision === target.revision ? this.searchHistoryRevision : undefined
          current = await new SearchHistoryStore(this.context).captureDeviceSyncSnapshot(verifyDatabaseSearchRevision, hint)
        } else if (target.group === 'reader-settings') {
          current = (await this.readerSettingsSnapshot(false, true, checkReading)).revision
        } else {
          current = (await this.snapshot(target.group, false)).revision
        }
        if (current !== target.revision) throw new Error('sync_local_changed')
      }
      // Delay the projection until reading edits have been decoded whenever
      // no intermediate group can consume or modify its text.
      const hasShelf = groups.some((group: SyncApplyGroup): boolean => group.group === 'shelf')
      const ordered = hasShelf || groups.filter((group: SyncApplyGroup): boolean => group.group === 'reading').length > 1
      const rawProjection = admittedFiles[2] ?? null
      const request: ProjectionRequest = {
        raw: rawProjection,
        aliases: rawProjection === null ? undefined : liveShelfCategoryAliases(this.context.filesDir),
        checkCategories: hasShelf && (shelfInput?.library !== undefined || admittedFiles[0] !== undefined),
        keepText: ordered && groups.some((group: SyncApplyGroup): boolean =>
          (group.group === 'shelf' || group.group === 'reading') && group.changes.length > 0),
        receipts: [],
        buildLookup: !ordered && this.projectionName === SYNC_PROJECTION,
      }
      let projection = ordered ? await this.commitProjection(request) : undefined
      const originalProjection = projection?.text
      const files: SyncFileImage[] = []
      let preparedReading: PreparedSyncReadingEdits | undefined
      let shelfEdits: LibraryShelfSyncEdits | undefined
      let previousPreferences: ReaderJournalPreferences | undefined
      let nextPreferences: ReaderJournalPreferences | undefined
      let footprints: FootprintChanges | undefined
      let previousSearch: SearchHistoryEntry[] | undefined
      let nextSearch: SearchHistoryEntry[] | undefined
      let previousSubscriptions: SourceIndexDeviceSyncSnapshot | undefined
      let nextSubscriptions: SourceIndexDeviceSyncSnapshot | undefined
      for (const group of groups) {
        const repairCategories = group.group === 'shelf' && projection?.repairCategories === true
        if (group.changes.length === 0 && !repairCategories) continue
        if (group.group === 'shelf') {
          if (projection === undefined) throw new Error('sync_local_state_invalid')
          const raw = admittedFiles[0]
          const prepared = shelfInput !== undefined ? await taskpool.execute(prepareDatabaseSyncShelf,
            shelfInput.library, group.changes, projection.text, acceptedRemoval, this.storage.load().replica) as PreparedSyncShelf :
            await taskpool.execute(prepareSyncShelf, raw ?? null, group.changes, projection.text,
              acceptedRemoval, this.storage.load().replica, false) as PreparedSyncShelf
          projection = await this.commitProjection({ raw: prepared.projectionText,
            aliases: liveShelfCategoryAliases(this.context.filesDir), checkCategories: request.checkCategories,
            keepText: true, receipts: [], buildLookup: false })
          shelfEdits = prepared.shelfEdits
          if (shelfRows && shelfEdits !== undefined) {
            const remaining = new Set(shelfEdits.after.works.map((comic: PersistedComic): string => comic.id))
            const removed = shelfEdits.before.works.filter((comic: PersistedComic): boolean => !remaining.has(comic.id))
              .map((comic: PersistedComic): string => comic.id)
            if (removed.length > 0) {
              const exact = await taskpool.execute(readShelfWorksForRecovery, this.context, removed) as PersistedComic[]
              const byId = new Map<string, PersistedComic>(exact.map((comic: PersistedComic): [string, PersistedComic] => [comic.id, comic]))
              shelfEdits.before.works = shelfEdits.before.works.map((comic: PersistedComic): PersistedComic => byId.get(comic.id) ?? comic)
            }
          }
          if (prepared.libraryText !== undefined) this.addImage(files, LIBRARY_STORE_PERSISTENCE_FILE_NAME, raw, prepared.libraryText)
        } else if (group.group === 'reading') {
          if (useReadingRows) {
            const receipts: ReceivedReadingEdit[] = []
            preparedReading = await this.prepareReadingEdits(group.changes, receipts, checkReading)
            if (receipts.length > 0) {
              const budget = new DeviceSyncSliceBudget(checkReading)
              const chunks = await packInputRows(receipts, (): Promise<void> | undefined => budget.yieldIfNeeded())
              if (projection === undefined) request.receipts = chunks
              else {
                projection = await this.commitProjection({ raw: projection.text, checkCategories: request.checkCategories,
                  keepText: true, receipts: chunks, buildLookup: false })
              }
            }
          } else {
            throw new Error('reader_database_unavailable')
          }
        } else if (group.group === 'reader-settings') {
          previousPreferences = await new ReaderPreferencesStore(this.context).captureLocalSyncPreferences()
          nextPreferences = await this.applyPreferences(group.changes, previousPreferences, checkReading)
        } else if (group.group === 'footprints') {
          footprints = await footprintSyncChanges(this.context, group.changes)
        } else if (group.group === 'search-history') {
          const edit = await new SearchHistoryStore(this.context).captureDeviceSyncSnapshot(prepareDatabaseSearchEdit,
            group.changes)
          previousSearch = edit.previous
          nextSearch = edit.next
        } else if (group.group === 'source-subscriptions') {
          previousSubscriptions = await new SourceIndexService(this.context).captureDeviceSyncSnapshot()
          nextSubscriptions = this.applySubscriptions(group.changes, previousSubscriptions)
        }
      }
      const resolved = projection ?? await this.commitProjection(request)
      const nextProjection = resolved.text
      let nextIndex = resolved.lookup
      const projectionChanged = originalProjection === undefined ? resolved.changed : originalProjection !== nextProjection
      if (projectionChanged) {
        this.addImage(files, this.projectionName, admittedFiles[2], nextProjection)
        if (nextIndex === undefined && this.projectionName === SYNC_PROJECTION) {
          nextIndex = nextProjection.length > BACKGROUND_PROJECTION_CHARS ?
            await taskpool.execute(indexSyncProjection, this.path(this.projectionName), nextProjection) as SyncProjectionLookup :
            indexSyncProjection(this.path(this.projectionName), nextProjection)
        }
      }
      const id = util.generateRandomUUID()
      const readingEdits = preparedReading?.edits
      // Recheck a complete owner image only when the journal is about to
      // replace that owner. Publishing a receipt cannot replace an untouched shelf.
      const replacedFiles = new Set<string>(files.map((image: SyncFileImage): string => image.name))
      const localChanged = (): boolean => stillAllowed?.() === false ||
        reader.currentDeviceSyncRevision() !== readerRevision ||
        (shelfRevision !== undefined && liveLibraryWriteRevision(this.context.filesDir) !== shelfRevision) ||
        fileNames.some((name: string, index: number): boolean => (name === this.projectionName || replacedFiles.has(name)) &&
          this.readOwnerFile(name) !== admittedFiles[index]) ||
        (databaseReading && readingRevision?.startsWith(databaseReadingShelfRevision(
          liveReadingMetadata(this.context.filesDir))) !== true) ||
        (preparedReading !== undefined && !preparedReading.current())
      if (files.length === 0 && readingEdits === undefined && shelfEdits === undefined && nextPreferences === undefined &&
        nextSearch === undefined && nextSubscriptions === undefined && footprints === undefined) {
        const receipt = await prepareCursor(id)
        try {
          if (localChanged()) throw new Error('sync_local_changed')
          receipt.publish()
        } finally {
          await receipt.dispose()
        }
        return
      }
      const journal: LocalJournal = { id, files, filesStarted: false, readingEdits, shelfEdits,
        previousPreferences, nextPreferences, previousSearch, nextSearch, footprints,
        previousSubscriptions, nextSubscriptions }
      const journalPath = this.path(this.journalName)
      const startedPath = journalPath + '.tmp'
      const stagedProjection = projectionChanged && nextProjection.length > BACKGROUND_PROJECTION_CHARS ?
        journalPath + '.projection' : undefined
      let startedParts: string[] | undefined
      if (stagedProjection !== undefined || largeOwnerJournal(journal)) {
        startedParts = await prepareSyncOwnerJournal(journalPath, journal, checkReading)
      } else {
        writeAppTextFile(journalPath, JSON.stringify(journal))
      }
      let receipt: SyncPreparedReceipt | undefined
      let committed = false
      try {
        if (nextPreferences !== undefined) await new ReaderPreferencesStore(this.context).applyDeviceSyncPreferences(nextPreferences)
        if (footprints !== undefined) await applyFootprintChanges(this.context, footprints, true)
        if (nextSearch !== undefined) await new SearchHistoryStore(this.context).applyDeviceSyncEntries(nextSearch)
        if (nextSubscriptions !== undefined) await new SourceIndexService(this.context).applyDeviceSyncSnapshot(nextSubscriptions)
        receipt = await prepareCursor(id)
        // Stage and verify large files while the durable journal still says
        // filesStarted=false. A local edit can cancel both staged writes.
        // Use the journal's namespace, separate from a live owner's own temp file.
        if (stagedProjection !== undefined) {
          await writeSyncParts(stagedProjection, [nextProjection])
          checkReading()
        }
        if (startedParts !== undefined) await writeSyncParts(startedPath, startedParts)
        if (localChanged()) throw new Error('sync_local_changed')
        receipt.check()
        // Keep the owner files and receipt publication in one synchronous turn.
        // A crash before the receipt replacement still rolls back via the journal.
        if (startedParts !== undefined) {
          fs.renameSync(startedPath, journalPath)
        } else {
          journal.filesStarted = true
          writeAppTextFile(journalPath, JSON.stringify(journal))
        }
        for (const image of files) this.writeOwnerFile(image.name, image.after, stagedProjection)
        if (readingEdits !== undefined) {
          writeLiveReadingEdits(this.context.filesDir, readingEdits.scope, readingEdits.after, readingEdits.before)
        }
        if (shelfEdits !== undefined) writeLiveLibrarySyncEdits(this.context.filesDir, shelfEdits, shelfEdits.after)
        receipt.publish()
        fs.unlinkSync(journalPath)
        if (nextIndex !== undefined) {
          this.projectionIndex = nextIndex
          this.projectionIdentity = this.projectionFileId()
        }
        committed = true
      } catch (error) {
        try {
          await this.recoverBeforeStartup()
        } catch (_recoveryError) {
          if (this.storage.load().localReceipt === id) {
            BackupRestoreActivity.blockUntilRestart()
            throw new Error('sync_local_recovery_required')
          }
          BackupRestoreActivity.deferDeviceSyncRollback()
          throw new Error('sync_local_rollback_pending')
        }
        throw error as Error
      } finally {
        try {
          // Publish in the same turn as the receipt, before an awaited disposal
          // gives a subsequent local edit access to the live library.
          if (committed && shelfEdits !== undefined) this.publisher?.(['shelf'], undefined, shelfEdits)
        } finally {
          await receipt?.dispose()
        }
      }
      // A received shelf action may only update the sync projection. Publish a
      // shelf change after its owner was written, so the UI only restores real edits.
      const shelfWritten = files.some((image: SyncFileImage): boolean => image.name === LIBRARY_STORE_PERSISTENCE_FILE_NAME)
      const changed = groups.filter((group: SyncApplyGroup): boolean =>
        group.group === 'shelf' ? shelfWritten : group.changes.length > 0)
        .map((group: SyncApplyGroup): SyncGroup => group.group)
      if (readingEdits !== undefined) reader.applyCommittedDeviceSyncEdits(readingEdits.scope, readingEdits.after)
      else if (changed.includes('reading')) reader.reload()
      if (nextPreferences !== undefined) await new ReaderPreferencesStore(this.context).load()
      if (changed.length > 0 || shelfEdits === undefined) {
        this.publisher?.(changed, readingEdits?.scope.map((work: ReaderSyncWorkScope): string => work.comicId))
      }
    })
    } finally {
      // A real Reader gesture during an awaited preference commit remains in
      // the original live owner. Flush only once the short write fence is gone.
      if (reader.currentDeviceSyncRevision() !== readerRevision) await reader.flushAsync()
    }
  }

  async recoverPendingLocalRollback(): Promise<void> {
    await BackupRestoreActivity.recoverDeviceSyncRollback(async (): Promise<void> => {
      await this.recoverBeforeStartup()
      await this.companion?.recoverBeforeStartup()
    })
    if (BackupRestoreActivity.hasPendingRecovery()) throw new Error('sync_local_recovery_required')
  }

  /** @throws 同步日志无效或恢复失败时向启动或回滚流程传播，不把恢复失败当作完成。 */
  async recoverBeforeStartup(): Promise<void> {
    const raw = readFile(this.path(this.journalName))
    if (raw === undefined) return
    // An unpublished sibling is never a recovery source, even if its flag is true.
    for (const suffix of ['.tmp', '.tmp.tmp', '.projection', '.projection.tmp']) {
      const sibling = this.path(this.journalName) + suffix
      try {
        if (fs.accessSync(sibling)) fs.unlinkSync(sibling)
      } catch (_error) {
        console.warn('[Sync] step=discard_staged_owner_journal_failed')
      }
    }
    const journal = JSON.parse(raw) as LocalJournal
    if (!Array.isArray(journal.files) || journal.files.some((image: SyncFileImage): boolean =>
      ![LIBRARY_STORE_PERSISTENCE_FILE_NAME, READER_PROGRESS_PERSISTENCE_FILE_NAME, this.projectionName].includes(image.name))) {
      throw new Error('sync_local_journal_invalid')
    }
    const committed = this.storage.load().localReceipt === journal.id
    if (journal.filesStarted !== false) {
      for (const image of journal.files) {
        this.writeOwnerFile(image.name, committed ? image.after : image.before)
      }
      const edits = journal.readingEdits
      if (edits !== undefined) writeLiveReadingEdits(this.context.filesDir, edits.scope, committed ? edits.after : edits.before)
      const shelf = journal.shelfEdits
      if (shelf !== undefined) writeLiveLibrarySyncEdits(this.context.filesDir, shelf, committed ? shelf.after : shelf.before)
      journal.filesStarted = false
      writeAppTextFile(this.path(this.journalName), JSON.stringify(journal))
    }
    const prefs = committed ? journal.nextPreferences : journal.previousPreferences
    if (prefs !== undefined) await new ReaderPreferencesStore(this.context).applyDeviceSyncPreferences(prefs)
    if (journal.footprints !== undefined) await applyFootprintChanges(this.context, journal.footprints, committed)
    const search = committed ? journal.nextSearch : journal.previousSearch
    if (search !== undefined) await new SearchHistoryStore(this.context).applyDeviceSyncEntries(search)
    const subscriptions = committed ? journal.nextSubscriptions : journal.previousSubscriptions
    if (subscriptions !== undefined) await new SourceIndexService(this.context).applyDeviceSyncSnapshot(subscriptions)
    fs.unlinkSync(this.path(this.journalName))
  }

  receivedReadingPosition(comicId: string, chapterId: string): boolean {
    return this.hasReceivedReading(comicId, chapterId, false)
  }

  private hasReceivedReading(comicId: string, chapterId: string, includeRecent: boolean): boolean {
    const received = this.currentProjection()?.received
    if (received === undefined) return false
    try {
      return (includeRecent && received.has(syncKey([comicId]))) || received.has(syncKey([comicId, chapterId]))
    } catch (_error) {
      // Never let a failed shared-set query bypass the received-page check.
      this.projectionIndex = undefined
      console.warn('[Sync] step=projection_lookup_retry')
      const raw = this.readOwnerFile(this.projectionName)
      const projection = readSyncProjection(raw ?? null, raw === undefined ? undefined : liveShelfCategoryAliases(this.context.filesDir))
      return (includeRecent && projection.receivedRecent?.includes(comicId) === true) ||
        projection.readingProofs.some((proof: SyncResumeProof): boolean =>
          proof.received === true && proof.comicId === comicId && proof.chapterId === chapterId)
    }
  }

  blockedShelfItems(): SyncShelfRemoval[] {
    const pending = this.currentProjection()?.blocked
    if (pending === undefined || pending.size === 0) return []
    const rows: SyncShelfRemoval[] = []
    const library = this.library(true)
    library.comics.forEach((comic: PersistedComic): void => {
      if (!pending.has(comic.id)) return
      const identity = shelfWork(comic)
      if (identity !== undefined && this.shelfRemovalValue(identity.source, identity.work, library) !== undefined) {
        rows.push({ id: comic.id, title: comic.title, source: identity.source, work: identity.work })
      }
    })
    return rows
  }

  receivedReading(comicId: string, chapterId: string): boolean {
    return this.hasReceivedReading(comicId, chapterId, true)
  }

  /** @throws 书架快照或删除提交失败时向冲突处理流程传播。 */
  async acceptShelfRemoval(item: SyncShelfRemoval): Promise<void> {
    const space = this.storage.load().active?.space
    const snapshot = await this.snapshot('shelf', false)
    if (!this.blockedShelfItems().some((row: SyncShelfRemoval): boolean => row.id === item.id)) return
    const value = this.shelfRemovalValue(item.source, item.work, this.library(true))
    if (value === undefined) return
    await this.commit([{ group: 'shelf', changes: [{ key: syncKey(['book', item.source, item.work]), value }] }],
      [{ group: 'shelf', revision: snapshot.revision }], (id: string): Promise<SyncPreparedReceipt> => {
        return this.storage.prepareReceipt((state: SyncLocalDocument): void => { state.localReceipt = id }, (): void => {})
      }, item.id, (): boolean => this.storage.load().active?.space === space &&
        this.shelfRemovalValue(item.source, item.work, this.library(true)) === value)
  }

  private shelfRemovalValue(source: string, work: string, library: PersistedLibraryStoreDocument): string | undefined {
    const active = this.storage.load().active
    if (!active?.selected.includes('shelf')) return undefined
    const shelf = active.groups.find((group: SyncGroupState): boolean => group.id === 'shelf')
    const facts = new Map<string, SyncFact>(syncGroupFacts(shelf).map((fact: SyncFact): [string, SyncFact] => [fact.key, fact]))
    const known = (key: string): boolean => facts.has(key) && shelf?.deferred?.includes(key) !== true
    const visible = (key: string): string | undefined => {
      const fact = facts.get(key)
      return fact === undefined || !known(key) ? undefined : syncGroupVisibleValue('shelf', fact)
    }
    const key = syncKey(['book', source, work])
    if (!known(key)) return undefined
    if (visible(key) === undefined) return ''
    const target = syncShelfMoveDestination(key, visible, known)
    return target !== undefined &&
      library.comics.some((comic: PersistedComic): boolean => matchesShelfWork(comic, target.toSource, target.toWork)) ?
      JSON.stringify(target) : undefined
  }

  /** @throws 保留作品的快照或恢复提交失败时向调用方传播。 */
  async restoreKeptShelfDetails(): Promise<void> {
    await this.prepareProjectionLookup()
    const kept = this.currentProjection()?.kept
    if (kept === undefined || kept.size === 0) return
    const changes: SyncLocalValue[] = []
    this.library(true).comics.forEach((comic: PersistedComic): void => {
      if (!kept.has(comic.id)) return
      const identity = shelfWork(comic)
      // Only an existing ordinary shelf entry can recover local personalization.
      // applyShelf's existing-record branch does not consume a remote label.
      if (identity !== undefined) changes.push({ key: syncKey(['book', identity.source, identity.work]),
        value: JSON.stringify(shelfLabel(comic, identity.source)) })
    })
    if (changes.length === 0) return
    const snapshot = await this.snapshot('shelf', false)
    await this.commit([{ group: 'shelf', changes }], [{ group: 'shelf', revision: snapshot.revision }], (id: string): Promise<SyncPreparedReceipt> => {
      return this.storage.prepareReceipt((state: SyncLocalDocument): void => { state.localReceipt = id }, (): void => {})
    })
  }

  sourceIdentity(comicId: string): SyncSourceIdentity | undefined {
    const identity = this.readingWorks([comicId]).get(comicId)
    return knownWork(identity?.source, identity?.work)
  }

  sourceIdentities(comicIds: string[]): Map<string, SyncSourceIdentity> {
    const result = new Map<string, SyncSourceIdentity>()
    this.readingWorks(comicIds).forEach((row: SyncLocalReadingWork, id: string): void => {
      const identity = knownWork(row.source, row.work)
      if (identity !== undefined) result.set(id, identity)
    })
    return result
  }

  sharedCategory(id: string): string | undefined {
    return toSharedCategory(id, this.categoryProjection(), this.storage.load().replica)
  }

  sharedCategories(id: string): string[] {
    return categoryAliases(id, this.categoryProjection(), this.storage.load().replica).map((row: SyncLocalCategory): string => row.shared)
  }

  shelfWorkLabel(source: string, work: string): SyncWorkLabel | undefined {
    const comic = this.shelfWorkByIdentity(source, work)
    return comic === undefined ? undefined : shelfLabel(comic, source)
  }

  shelfMemberships(source: string, work: string): string[] {
    const comic = this.shelfWorkByIdentity(source, work)
    const projection = this.categoryProjection()
    const categories: string[] = []
    if (comic !== undefined) {
      for (const id of comic.categoryIds ?? []) {
        categories.push(...categoryMembershipAliases(id, comic.id, projection, this.storage.load().replica))
      }
    }
    return categories
  }

  private shelfWorkByIdentity(source: string, work: string): PersistedComic | undefined {
    if (!this.usesShelfRows()) return this.library().comics.find((comic: PersistedComic): boolean => matchesShelfWork(comic, source, work))
    const comic = readLiveShelfSyncWork(this.context.filesDir, sourceLibraryComicId(source, work))
    return comic !== undefined && matchesShelfWork(comic, source, work) ? comic : undefined
  }

}
