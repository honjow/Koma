import { removeBookmarkImages } from './PageBookmarkFiles'
import type { relationalStore } from '@kit.ArkData'
import { deviceSyncShelfSpace, signalDeviceSyncChange, signalDeviceSyncLibrary, SyncLibrarySignal,
  SyncLocalShelfMove } from '../deviceSync/DeviceSyncSignals'
import { syncShelfIdentity } from '../deviceSync/DeviceSyncData'
import { isSyncReplica } from '../deviceSync/DeviceSyncFacts'
import { BackupRestoreActivity } from './BackupRestoreActivity'
import { SourceTextOverlay, sourceTextOverlay } from './SourceTextOverlay'
import { SourceRequiredImageDecode, sourceRequiredImageDecode } from './SourceRequiredImageDecode'
import { enrichSourceChapterMetadata } from './SourceChapterMetadata'
import { sourceCatalogChapter } from './SourceLibraryComic'
import { SourceTextPage, sourceTextPage, SourceTextPageRequest, sourceTextPageRequest } from './SourceTextPageDescriptor'
import { MangaChapterItem, MangaDetail } from './MangaDetailModels'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { ComicUpdateSchedule } from './ComicReleaseSchedule'
import { MihonImportRecord, MihonImportWork } from './MihonBackupReader'
import { LibrarySmartCategory, validateLibrarySmartCategories } from './LibrarySmartCategory'
import { writeAppTextFile } from './AppFileTextPersistence'
import { common } from '@kit.AbilityKit'
import { taskpool } from '@kit.ArkTS'
import type { LocalDataReader } from './LocalDataRows'
import { LibraryMembershipEdit, LibraryRdbStorage, LibraryReadingMetadata, LibraryShelfSyncEdits,
  LibraryShelfSyncImage, LocalFolderAvailabilityChanges, LocalFolderCategoryLink, LocalFolderCategoryWrite,
  LocalImportVersion, LocalFolderExcludedWork } from './LibraryRdbStorage'
import type { LibraryChapterUpdate } from './LibraryChapterUpdates'
import { openPreparedUserDataWriter, openUserDataDatabase } from './UserDataDatabase'
import {
  Chapter,
  ChapterId,
  Comic,
  ComicId,
  ReadingProgress,
  LocalImportOrigin,
  copyLocalImportOrigin,
  copyComicPersonalFields,
  assignComicSourceCover,
  copyChapter,
  copyComicShell,
  copyComicUpdateSchedule,
  SourceMangaMetadata,
  copySourceMangaMetadata,
  ComicSourceKind,
  CustomLibraryCategory,
  LegacyLibraryCategory,
  LEGACY_LIBRARY_CATEGORIES,
  LIBRARY_CATEGORY_NAME_MAX_LENGTH,
  Page,
  ReadingDirection,
  isManualLibraryCategoryId,
  libraryCategoryNameKey,
  localImportTitle,
  normalizeCategoryIds,
  normalizeLibraryCategoryName,
  normalizeSortKey,
  setCompleteSourceChapterCatalog,
  withComicCategoryIds,
} from './ComicModels'
import { AppStrings } from '../i18n/AppStrings'
import { fileIo as fs } from '@kit.CoreFileKit'
import {
  isLibrarySortBy,
  LibraryCategorySnapshotReader,
  PrepareShelfPositions,
  LibraryCategoryFilter,
  LibraryCategoryDisplayStrategy,
  LibrarySortBy,
  LibrarySortDirection,
  LibraryShelfSourceFacet,
  ChapterOrdinal,
  LibraryStore,
} from './LibraryStore'
import {
  LocalLibraryStoredMetadata,
  normalizeLocalLibraryStoredMetadata,
} from './LocalLibraryMetadataService'
import {
  LocalLibraryFolderScanResult,
  LocalLibraryFolderSeries,
  bindLocalLibraryFolderScanIdentity,
  buildComicsFromLocalLibraryFolderScan,
  folderArchiveCoverUri,
  localLibraryFolderRootKey,
  localLibraryFolderRootUriFromComic,
  localLibraryFolderUri,
  remoteResourceSeriesRelativePath,
} from './LocalLibraryFolderContract'
import {
  LocalLibraryRescanFailure,
  LocalLibraryRescanSummary,
  createLocalLibraryRescanSummary,
} from './LocalLibraryRescanService'

export const LIBRARY_STORE_PERSISTENCE_SCHEMA_VERSION = 1
export const LIBRARY_STORE_PERSISTENCE_FILE_NAME = 'library-store.v1.json'

const liveLibraryStorage = new Map<string, LibraryRdbStorage>()

/** Parse and import in the same runtime. Never send the entire legacy
 * shelf, its page catalogs or its Mihon records back to the ability.
 * @throws 旧库、旧文件或事务失败时保留原始数据，交由启动流程报告。 */
export async function importLegacyShelf(context: common.Context, previousDatabase: boolean): Promise<void> {
  const storage = new LibraryRdbStorage(await openUserDataDatabase(context))
  if (storage.migrated()) return
  if (previousDatabase !== storage.usesPreviousDatabase()) throw new Error('shelf_migration_source_changed')
  let document: PersistedLibraryStoreDocument | undefined
  if (!previousDatabase) {
    const legacyPath = context.filesDir + '/' + LIBRARY_STORE_PERSISTENCE_FILE_NAME
    if (await fs.access(legacyPath)) {
      document = parseValidatedLibraryStoreDocument(await fs.readText(legacyPath, { encoding: 'utf-8' }))
    }
  }
  await storage.migrate(document)
}

/** Open existing RDB before recovery. Import legacy data only after old journals have been recovered.
 * @throws 数据库打开、迁移标记读取或迁移失败时向启动或后台流程传播。 */
export async function prepareLiveLibraryStorage(context: common.Context, migrate: boolean,
  importRecords: (context: common.Context, previousDatabase: boolean) => Promise<void> = importLegacyShelf): Promise<void> {
  const prepared = liveLibraryStorage.get(context.filesDir)
  if (prepared !== undefined && !migrate) return
  const storage = prepared ?? new LibraryRdbStorage(await openUserDataDatabase(context),
    (ids: string[]): void => removeBookmarkImages(context.filesDir, ids))
  if (!storage.migrated()) {
    const previousDatabase = storage.usesPreviousDatabase()
    if (!previousDatabase && !migrate) return
    try {
      await importRecords(context, previousDatabase)
      if (!storage.migrated()) throw new Error('shelf_migration_not_committed')
      DiagnosticLogger.info('persistence', 'library_rdb_migrated',
        previousDatabase ? 'source=database' : 'source=legacy_file')
    } catch (error) {
      DiagnosticLogger.exception('persistence', 'library_rdb_migration_failed', error as Error)
      throw error as Error
    }
  }
  if (migrate) {
    try {
      await storage.prepareCategoryIds(context)
    } catch (error) {
      // The migration is atomic. Existing books remain readable if it cannot commit.
      DiagnosticLogger.exception('persistence', 'shelf_category_identity_migration_failed', error as Error)
    }
  }
  liveLibraryStorage.set(context.filesDir, storage)
}

export function usesLibraryDatabase(filesDir: string): boolean {
  return liveLibraryStorage.has(filesDir)
}

/** @throws 数据库不可用或读取失败时向备份恢复流程传播。 */
export function liveLibraryWorkIds(filesDir: string): string[] {
  const storage = liveLibraryStorage.get(filesDir)
  if (storage === undefined) throw new Error('library_database_unavailable')
  return storage.workIds()
}

export function liveLocalFolderRoots(filesDir: string): string[] {
  const storage = liveLibraryStorage.get(filesDir)
  if (storage === undefined) throw new Error('library_database_unavailable')
  const roots = new Set<string>()
  for (const row of storage.readWorkSummariesByKind([ComicSourceKind.LOCAL_FOLDER])) {
    const root = localLibraryFolderRootUriFromComic(hydrateComic(row))
    if (root !== undefined) roots.add(root)
  }
  return Array.from(roots).sort((a: string, b: string): number => a.localeCompare(b))
}

export function liveShelfCategoryAliases(filesDir: string): Map<string, string> | undefined {
  try {
    return liveLibraryStorage.get(filesDir)?.categoryAliases()
  } catch (error) {
    console.error('[Sync] step=category_aliases_read_failed')
    throw error as Error
  }
}

export function liveLibraryWriteRevision(filesDir: string): number | undefined {
  return liveLibraryStorage.get(filesDir)?.currentWriteRevision()
}

export function readLiveShelfSync(filesDir: string): PersistedLibraryStoreDocument | undefined {
  try {
    const document = liveLibraryStorage.get(filesDir)?.readShelfSync()
    return document === undefined ? undefined : withLegacyLibraryCategories(document)
  } catch (error) {
    console.error('[Sync] step=shelf_snapshot_read_failed')
    throw error as Error
  }
}

export function readLiveShelfSyncWork(filesDir: string, comicId: string): PersistedComic | undefined {
  return liveLibraryStorage.get(filesDir)?.readWork(comicId, false)
}

/** @throws 目录或阅读记录事务失败时交给 Mihon 导入流程处理。 */
export function commitLiveMihonCatalog(filesDir: string, record: MihonImportRecord, comic: Comic | undefined,
  stageReading: (transaction: relationalStore.Transaction) => Promise<void>): Promise<void> {
  const storage = liveLibraryStorage.get(filesDir)
  if (storage === undefined) throw new Error('shelf_database_unavailable')
  return storage.commitCatalogLink(record, comic === undefined ? undefined : persistComic(comic), stageReading)
}

/** @throws 作品、分类和阅读记录事务失败时交给 Mihon 导入流程处理。 */
export function commitLiveMihonImport(filesDir: string, records: MihonImportRecord[], comics: Comic[],
  removed: string[], categories: CustomLibraryCategory[],
  stageReading: (transaction: relationalStore.Transaction) => Promise<void>): Promise<void> {
  const storage = liveLibraryStorage.get(filesDir)
  if (storage === undefined) throw new Error('shelf_database_unavailable')
  return storage.commitMihonImport(records, comics.map((comic: Comic): PersistedComic => persistComic(comic)), removed,
    categories.map((category: CustomLibraryCategory): PersistedLibraryCategory => persistLibraryCategory(category)), stageReading)
}

/** @throws 数据库不可用或匹配结果写入失败时向导入流程传播。 */
export function saveLiveMihonSourceMatches(filesDir: string, records: MihonImportWork[]): Promise<void> {
  const storage = liveLibraryStorage.get(filesDir)
  if (storage === undefined) throw new Error('shelf_database_unavailable')
  return storage.saveMihonSourceMatches(records)
}

/** @throws 书架数据库不可用或同步事务失败时向提交或恢复流程传播。 */
export function writeLiveLibrarySyncEdits(filesDir: string, edits: LibraryShelfSyncEdits, image: LibraryShelfSyncImage): void {
  const storage = liveLibraryStorage.get(filesDir)
  if (storage === undefined) throw new Error('shelf_database_unavailable')
  storage.saveSyncEdits(edits, image)
}

/** Publish the rows already committed by WebDAV without reopening the library. */
export function applyLibraryShelfSyncEdits(filesDir: string, library: LibraryStore, edits: LibraryShelfSyncEdits): void {
  const image = edits.after
  if (image.categories !== undefined) library.replaceCustomCategories((image.categories ?? []).map(hydrateLibraryCategory))
  if (image.displayStrategies !== undefined) library.replaceCategoryDisplayStrategies(
    (image.displayStrategies ?? []).map(hydrateCategoryDisplayStrategy))
  if (image.smartCategories !== undefined) library.replaceSmartCategories(image.smartCategories ?? [], true)
  if (image.moves !== undefined) library.replaceSyncShelfMoves(image.moves ?? [])
  const changed = new Map<ComicId, PersistedComic>(image.works.map((work: PersistedComic): [ComicId, PersistedComic] => [work.id, work]))
  const unchangedCatalogs = new Set(edits.unchangedCatalogs)
  for (const id of edits.comicIds) {
    const work = changed.get(id)
    if (work === undefined) {
      library.removeComic(id)
    } else if (unchangedCatalogs.has(id)) {
      const old = library.getComic(id)
      if (old !== undefined) {
        const comic = hydrateComic(work)
        comic.chapters = old.chapters
        library.upsertComic(comic)
      } else {
        const stored = liveLibraryStorage.get(filesDir)?.readWork(id)
        if (stored !== undefined) library.upsertComic(hydrateComic(stored))
      }
    } else library.upsertComic(hydrateComic(work))
  }
  if (image.order !== undefined) library.orderComics(image.order)
}

/** The backup exporter is the sole whole-library reader. Normal owners use scoped rows.
 * @throws 数据库或旧文件读取失败时中止备份，不能当作空书库。 */
export function readLibraryBackupDocument(filesDir: string): PersistedLibraryStoreDocument | undefined {
  const storage = liveLibraryStorage.get(filesDir)
  if (storage !== undefined) return storage.read()
  const path = filesDir + '/' + LIBRARY_STORE_PERSISTENCE_FILE_NAME
  return fs.accessSync(path) ? parseValidatedLibraryStoreDocument(fs.readTextSync(path, { encoding: 'utf-8' })) : undefined
}

/** @throws 读取书架来源失败时不得用旧记录推断来源。 */
export function liveReadingSources(filesDir: string, comicIds: string[]): LibraryReadingMetadata[] {
  const storage = liveLibraryStorage.get(filesDir)
  if (storage === undefined) throw new Error('reading_shelf_database_unavailable')
  return storage.readReadingSources(comicIds)
}

export function liveReadingMetadata(filesDir: string, comicId?: string, chapterId?: string): LibraryReadingMetadata[] {
  const storage = liveLibraryStorage.get(filesDir)
  if (storage === undefined) throw new Error('reading_shelf_database_unavailable')
  try {
    return storage.readReadingMetadata(comicId, chapterId)
  } catch (error) {
    console.error('[Sync] step=reading_metadata_read_failed')
    throw error as Error
  }
}

/** @throws 书库快照写入或删除失败时向备份恢复或同步事务传播。 */
export function writeLiveLibrarySnapshot(filesDir: string, payload?: string | PersistedLibraryStoreDocument): void {
  const storage = liveLibraryStorage.get(filesDir)
  if (storage !== undefined) {
    storage.save(typeof payload === 'string' ? parseValidatedLibraryStoreDocument(payload) : payload)
    return
  }
  const path = filesDir + '/' + LIBRARY_STORE_PERSISTENCE_FILE_NAME
  if (payload !== undefined) writeAppTextFile(path, typeof payload === 'string' ? payload : JSON.stringify(payload))
  else if (fs.accessSync(path)) fs.unlinkSync(path)
}

export interface PersistedLibraryStoreDocument {
  mihonImports?: MihonImportRecord[]
  syncShelfMoves?: SyncLocalShelfMove[]
  smartCategories?: LibrarySmartCategory[]
  schemaVersion: number
  customCategories?: PersistedLibraryCategory[]
  categoryDisplayStrategies?: PersistedCategoryDisplayStrategy[]
  comics: PersistedComic[]
}

export interface PersistedLibraryCategory {
  id: string
  name: string
  sortOrder: number
  createdAt: number
  updatedAt: number
  isPrivate?: boolean
}

export interface PersistedCategoryDisplayStrategy {
  categoryId: string
  sortBy: string
  sortDirection?: string
  followsDefaultSort?: boolean
  readState: string
  updatedAt: number
}

export interface PersistedComic {
  id: string
  title: string
  subtitle?: string
  author?: string
  categoryIds?: string[]
  sourceKind: ComicSourceKind
  sourcePath: string
  sourceRuntimeId?: string
  remoteServerId?: string
  remoteResourceId?: string
  coverUri?: string
  personalNotes?: string
  customCoverUri?: string
  sourceCoverUri?: string
  enhancedCoverUri?: string
  enhancedCoverModel?: string
  updateSchedule?: ComicUpdateSchedule
  localMetadata?: LocalLibraryStoredMetadata
  localImportOrigin?: LocalImportOrigin
  sourceMetadata?: SourceMangaMetadata
  sortTitle: string
  preferredDirection: ReadingDirection
  chapters: PersistedChapter[]
  chapterCount: number
  pageCount: number
  createdAt: number
  updatedAt: number
  lastImportedAt: number
}

export interface PersistedChapter {
  id: string
  comicId: string
  title: string
  index: number
  chapterNumber?: number
  volumeNumber?: string
  readingOrder?: number
  readingGroup?: string
  readingVariantGroup?: string
  readingVariantSequence?: string
  continuationEligible?: boolean
  scanlator?: string
  language?: string
  dateUpload?: number
  sourcePath: string
  sortKey: string
  pages: PersistedPage[]
  sourceSettingsFingerprint?: string
  pageCount: number
  createdAt: number
  updatedAt: number
}

export interface PersistedPage {
  id: string
  comicId: string
  chapterId: string
  index: number
  fileName: string
  uri: string
  sortKey: string
  width?: number
  height?: number
  byteSize?: number
  sourceText?: SourceTextPage
  sourceTextRequest?: SourceTextPageRequest
  sourceTextOverlay?: SourceTextOverlay
  requiredImageDecode?: SourceRequiredImageDecode
}

function persistPage(page: Page): PersistedPage {
  const row: PersistedPage = {
    id: page.id,
    comicId: page.comicId,
    chapterId: page.chapterId,
    index: page.index,
    fileName: page.fileName,
    uri: page.uri,
    sortKey: page.sortKey,
  }
  if (page.width !== undefined) {
    row.width = page.width
  }
  if (page.height !== undefined) {
    row.height = page.height
  }
  if (page.byteSize !== undefined) {
    row.byteSize = page.byteSize
  }
  if (page.sourceText !== undefined) row.sourceText = sourceTextPage(page.sourceText)
  if (page.sourceTextRequest !== undefined) row.sourceTextRequest = sourceTextPageRequest(page.sourceTextRequest)
  if (page.sourceTextOverlay !== undefined) row.sourceTextOverlay = sourceTextOverlay(page.sourceTextOverlay)
  if (page.requiredImageDecode !== undefined) row.requiredImageDecode = sourceRequiredImageDecode(page.requiredImageDecode)
  return row
}

function hydratePage(row: PersistedPage): Page {
  assertValidPersistedPage(row)
  const page: Page = {
    id: row.id,
    comicId: row.comicId,
    chapterId: row.chapterId,
    index: row.index,
    fileName: row.fileName,
    uri: row.uri,
    sortKey: row.sortKey,
  }
  if (row.width !== undefined) {
    page.width = row.width
  }
  if (row.height !== undefined) {
    page.height = row.height
  }
  if (row.byteSize !== undefined) {
    page.byteSize = row.byteSize
  }
  if (row.sourceText !== undefined) page.sourceText = sourceTextPage(row.sourceText)
  if (row.sourceTextRequest !== undefined) page.sourceTextRequest = sourceTextPageRequest(row.sourceTextRequest)
  if (row.sourceTextOverlay !== undefined) page.sourceTextOverlay = sourceTextOverlay(row.sourceTextOverlay)
  if (row.requiredImageDecode !== undefined) page.requiredImageDecode = sourceRequiredImageDecode(row.requiredImageDecode)
  return page
}

export function persistChapter(chapter: Chapter): PersistedChapter {
  const row: PersistedChapter = {
    id: chapter.id,
    comicId: chapter.comicId,
    title: chapter.title,
    index: chapter.index,
    chapterNumber: chapter.chapterNumber,
    volumeNumber: chapter.volumeNumber,
    readingOrder: chapter.readingOrder,
    readingGroup: chapter.readingGroup,
    readingVariantGroup: chapter.readingVariantGroup,
    readingVariantSequence: chapter.readingVariantSequence,
    continuationEligible: chapter.continuationEligible,
    sourcePath: chapter.sourcePath,
    sortKey: chapter.sortKey,
    pages: chapter.pages.map((page: Page) => persistPage(page)),
    sourceSettingsFingerprint: chapter.sourceSettingsFingerprint,
    pageCount: chapter.pageCount,
    createdAt: chapter.createdAt,
    updatedAt: chapter.updatedAt,
  }
  if (chapter.scanlator !== undefined) {
    row.scanlator = chapter.scanlator
  }
  if (chapter.language !== undefined) {
    row.language = chapter.language
  }
  if (chapter.dateUpload !== undefined) {
    row.dateUpload = chapter.dateUpload
  }
  return row
}

function hydrateChapter(row: PersistedChapter, isMihonPlaceholder: boolean, local: boolean): Chapter {
  assertValidPersistedChapter(row, isMihonPlaceholder, local)
  const pages = row.pages.map((page: PersistedPage) => hydratePage(page))
  const title = local ? localImportTitle(row.title, row.sourcePath) : row.title
  const chapter: Chapter = {
    id: row.id,
    comicId: row.comicId,
    title,
    index: row.index,
    chapterNumber: row.chapterNumber,
    volumeNumber: row.volumeNumber,
    readingOrder: row.readingOrder,
    readingGroup: row.readingGroup,
    readingVariantGroup: row.readingVariantGroup,
    readingVariantSequence: row.readingVariantSequence,
    continuationEligible: row.continuationEligible,
    sourcePath: row.sourcePath,
    sortKey: local && row.sortKey.length === 0 ? normalizeSortKey(title) : row.sortKey,
    pages,
    sourceSettingsFingerprint: row.sourceSettingsFingerprint,
    pageCount: row.pageCount,
    createdAt: row.createdAt,
    updatedAt: row.updatedAt,
  }
  if (row.scanlator !== undefined) {
    chapter.scanlator = row.scanlator
  }
  if (row.language !== undefined) {
    chapter.language = row.language
  }
  if (row.dateUpload !== undefined) {
    chapter.dateUpload = row.dateUpload
  }
  return chapter
}

export function persistComic(comic: Comic, includeCatalog: boolean = true): PersistedComic {
  if (includeCatalog && comic.chapterCatalogDeferred === true) throw new Error('library_catalog_not_loaded')
  const row: PersistedComic = {
    personalNotes: comic.personalNotes, customCoverUri: comic.customCoverUri, sourceCoverUri: comic.sourceCoverUri,
    enhancedCoverUri: comic.enhancedCoverUri, enhancedCoverModel: comic.enhancedCoverModel,
    updateSchedule: comic.updateSchedule,
    id: comic.id,
    title: comic.title,
    sourceKind: comic.sourceKind,
    sourcePath: comic.sourcePath,
    sortTitle: comic.sortTitle,
    preferredDirection: comic.preferredDirection,
    chapters: includeCatalog ? comic.chapters.map((chapter: Chapter) => persistChapter(chapter)) : [],
    chapterCount: comic.chapterCount,
    pageCount: comic.pageCount,
    createdAt: comic.createdAt,
    updatedAt: comic.updatedAt,
    lastImportedAt: comic.lastImportedAt,
  }
  if (comic.subtitle !== undefined) {
    row.subtitle = comic.subtitle
  }
  if (comic.author !== undefined) {
    row.author = comic.author
  }
  const categoryIds = normalizeCategoryIds(comic.categoryIds)
  if (categoryIds.length > 0) {
    row.categoryIds = categoryIds
  }
  if (comic.sourceRuntimeId !== undefined) {
    row.sourceRuntimeId = comic.sourceRuntimeId
  }
  if (comic.remoteServerId !== undefined) {
    row.remoteServerId = comic.remoteServerId
  }
  if (comic.remoteResourceId !== undefined) {
    row.remoteResourceId = comic.remoteResourceId
  }
  if (comic.coverUri !== undefined) {
    row.coverUri = comic.coverUri
  }
  if (comic.localImportOrigin !== undefined) {
    row.localImportOrigin = copyLocalImportOrigin(comic.localImportOrigin)
  }
  if (comic.localMetadata !== undefined) {
    row.localMetadata = normalizeLocalLibraryStoredMetadata(comic.localMetadata as Object)
  }
  if (comic.sourceMetadata !== undefined) {
    row.sourceMetadata = copySourceMangaMetadata(comic.sourceMetadata)
  }
  return row
}

export function hydrateComic(row: PersistedComic): Comic {
  assertValidPersistedComic(row)
  const isMihonPlaceholder = row.sourceRuntimeId?.startsWith('mihon:') === true
  const local = row.sourceKind === ComicSourceKind.LOCAL_ARCHIVE || row.sourceKind === ComicSourceKind.LOCAL_FOLDER
  const title = local ? localImportTitle(row.title, row.localImportOrigin?.sourceUris[0] ?? row.sourcePath) : row.title
  const chapters = row.chapters.map((chapter: PersistedChapter) => hydrateChapter(chapter, isMihonPlaceholder, local))
  const comic: Comic = {
    personalNotes: row.personalNotes, customCoverUri: row.customCoverUri, sourceCoverUri: row.sourceCoverUri,
    enhancedCoverUri: row.enhancedCoverUri, enhancedCoverModel: row.enhancedCoverModel,
    updateSchedule: row.updateSchedule,
    id: row.id,
    title,
    sourceKind: row.sourceKind,
    sourcePath: row.sourcePath,
    sortTitle: local && row.sortTitle.length === 0 ? normalizeSortKey(title) : row.sortTitle,
    preferredDirection: row.preferredDirection,
    chapters,
    chapterCount: row.chapterCount,
    pageCount: row.pageCount,
    createdAt: row.createdAt,
    updatedAt: row.updatedAt,
    lastImportedAt: row.lastImportedAt,
  }
  if (row.subtitle !== undefined) {
    comic.subtitle = row.subtitle
  }
  if (row.author !== undefined) {
    comic.author = row.author
  }
  const categoryIds = normalizeCategoryIds(row.categoryIds)
  if (categoryIds.length > 0) {
    comic.categoryIds = categoryIds
  }
  if (row.sourceRuntimeId !== undefined) {
    comic.sourceRuntimeId = row.sourceRuntimeId
  }
  if (row.remoteServerId !== undefined) {
    comic.remoteServerId = row.remoteServerId
  }
  if (row.remoteResourceId !== undefined) {
    comic.remoteResourceId = row.remoteResourceId
  }
  if (row.coverUri !== undefined) {
    comic.coverUri = row.coverUri
  }
  if (row.localImportOrigin !== undefined) {
    comic.localImportOrigin = copyLocalImportOrigin(row.localImportOrigin)
  }
  if (row.localMetadata !== undefined) {
    comic.localMetadata = normalizeLocalLibraryStoredMetadata(row.localMetadata as Object)
  }
  if (row.sourceMetadata !== undefined) {
    comic.sourceMetadata = copySourceMangaMetadata(row.sourceMetadata)
  }
  return comic
}


function assertSupportedLibraryStoreDocument(document: PersistedLibraryStoreDocument): void {
  if (document.schemaVersion !== LIBRARY_STORE_PERSISTENCE_SCHEMA_VERSION) {
    throw new Error(`Unsupported library store persistence schema version: ${document.schemaVersion}`)
  }
}

function assertPersistedObject(value: Object | null, label: string): void {
  if (value === null || typeof value !== 'object' || Array.isArray(value)) {
    throw new Error(`Invalid library store persistence ${label}: expected object`)
  }
}

function assertStringField(value: string | undefined, label: string, allowEmpty: boolean = false): void {
  if (typeof value !== 'string' || (!allowEmpty && value.length === 0)) {
    throw new Error(`Invalid library store persistence ${label}: expected non-empty string`)
  }
}

function assertOptionalStringField(value: string | undefined, label: string): void {
  if (value !== undefined && typeof value !== 'string') {
    throw new Error(`Invalid library store persistence ${label}: expected string`)
  }
}

function assertOptionalStringArrayField(value: string[] | undefined, label: string): void {
  if (value === undefined) {
    return
  }
  if (!Array.isArray(value)) {
    throw new Error(`Invalid library store persistence ${label}: expected string array`)
  }
  value.forEach((item: string, index: number) => {
    assertStringField(item, `${label}.${index}`)
  })
}

function assertNumberField(value: number | undefined, label: string): void {
  if (typeof value !== 'number' || !Number.isFinite(value)) {
    throw new Error(`Invalid library store persistence ${label}: expected finite number`)
  }
}

function assertOptionalNumberField(value: number | undefined, label: string): void {
  if (value !== undefined && (typeof value !== 'number' || !Number.isFinite(value))) {
    throw new Error(`Invalid library store persistence ${label}: expected finite number`)
  }
}

function assertComicSourceKind(value: ComicSourceKind | undefined, label: string): void {
  if (
    value !== ComicSourceKind.LOCAL_ARCHIVE &&
    value !== ComicSourceKind.LOCAL_FOLDER &&
    value !== ComicSourceKind.PRIVATE_LIBRARY &&
    value !== ComicSourceKind.KOMGA_REMOTE &&
    value !== ComicSourceKind.KAVITA_REMOTE &&
    value !== ComicSourceKind.SUWAYOMI_REMOTE &&
    value !== ComicSourceKind.OPDS_REMOTE &&
    value !== ComicSourceKind.WEBDAV_REMOTE
  ) {
    throw new Error(`Invalid library store persistence ${label}: expected comic source kind`)
  }
}

function assertReadingDirection(value: ReadingDirection | undefined, label: string): void {
  if (
    value !== ReadingDirection.LEFT_TO_RIGHT &&
    value !== ReadingDirection.RIGHT_TO_LEFT &&
    value !== ReadingDirection.WEBTOON
  ) {
    throw new Error(`Invalid library store persistence ${label}: expected reading direction`)
  }
}

function assertLibrarySortBy(value: string | undefined, label: string): void {
  if (!isLibrarySortBy(value)) {
    throw new Error(`Invalid library store persistence ${label}: expected library sort`)
  }
}

function assertLibraryReadState(value: string | undefined, label: string): void {
  if (value !== 'all' && value !== 'unread' && value !== 'reading' && value !== 'completed') {
    throw new Error(`Invalid library store persistence ${label}: expected read-state filter`)
  }
}

function assertValidPersistedPage(row: PersistedPage): void {
  assertPersistedObject(row as Object, 'page')
  assertStringField(row.id, 'page.id')
  assertStringField(row.comicId, 'page.comicId')
  assertStringField(row.chapterId, 'page.chapterId')
  assertNumberField(row.index, 'page.index')
  assertStringField(row.fileName, 'page.fileName')
  assertStringField(row.uri, 'page.uri')
  assertStringField(row.sortKey, 'page.sortKey')
  assertOptionalNumberField(row.width, 'page.width')
  assertOptionalNumberField(row.height, 'page.height')
  assertOptionalNumberField(row.byteSize, 'page.byteSize')
}

function assertValidPersistedChapter(row: PersistedChapter, isMihonPlaceholder: boolean, local: boolean): void {
  assertPersistedObject(row as Object, 'chapter')
  assertStringField(row.id, 'chapter.id')
  assertStringField(row.comicId, 'chapter.comicId')
  // An unmatched Mihon chapter can have only its local ID and reading facts.
  // Keep blank metadata as exported, including in a library saved by 1.5.0.
  if (!isMihonPlaceholder || row.title !== '') {
    assertStringField(row.title, 'chapter.title', local)
  }
  assertNumberField(row.index, 'chapter.index')
  assertOptionalNumberField(row.chapterNumber, 'chapter.chapterNumber')
  assertOptionalStringField(row.volumeNumber, 'chapter.volumeNumber')
  assertOptionalNumberField(row.readingOrder, 'chapter.readingOrder')
  assertOptionalStringField(row.readingGroup, 'chapter.readingGroup')
  assertOptionalStringField(row.readingVariantGroup, 'chapter.readingVariantGroup')
  assertOptionalStringField(row.readingVariantSequence, 'chapter.readingVariantSequence')
  if (row.continuationEligible !== undefined && typeof row.continuationEligible !== 'boolean') {
    throw new Error('Invalid library store persistence chapter.continuationEligible: expected boolean')
  }
  assertOptionalStringField(row.scanlator, 'chapter.scanlator')
  assertOptionalStringField(row.language, 'chapter.language')
  assertOptionalNumberField(row.dateUpload, 'chapter.dateUpload')
  if (!isMihonPlaceholder || row.sourcePath !== '') {
    assertStringField(row.sourcePath, 'chapter.sourcePath')
  }
  assertStringField(row.sortKey, 'chapter.sortKey', local)
  assertOptionalStringField(row.sourceSettingsFingerprint, 'chapter.sourceSettingsFingerprint')
  if (!Array.isArray(row.pages)) {
    throw new Error('Invalid library store persistence chapter.pages: expected array')
  }
  assertNumberField(row.pageCount, 'chapter.pageCount')
  assertNumberField(row.createdAt, 'chapter.createdAt')
  assertNumberField(row.updatedAt, 'chapter.updatedAt')
}

function assertValidPersistedComic(row: PersistedComic): void {
  assertPersistedObject(row as Object, 'comic')
  // Older local imports could save a blank filename stem. Hydration supplies
  // the display title and sort key without changing work or chapter identity.
  const local = row.sourceKind === ComicSourceKind.LOCAL_ARCHIVE || row.sourceKind === ComicSourceKind.LOCAL_FOLDER
  assertStringField(row.id, 'comic.id')
  assertStringField(row.title, 'comic.title', local)
  assertOptionalStringField(row.subtitle, 'comic.subtitle')
  assertOptionalStringField(row.author, 'comic.author')
  assertOptionalStringArrayField(row.categoryIds, 'comic.categoryIds')
  assertComicSourceKind(row.sourceKind, 'comic.sourceKind')
  assertStringField(row.sourcePath, 'comic.sourcePath')
  assertOptionalStringField(row.sourceRuntimeId, 'comic.sourceRuntimeId')
  assertOptionalStringField(row.remoteServerId, 'comic.remoteServerId')
  assertOptionalStringField(row.remoteResourceId, 'comic.remoteResourceId')
  assertOptionalStringField(row.coverUri, 'comic.coverUri')
  assertOptionalStringField(row.personalNotes, 'comic.personalNotes')
  assertOptionalStringField(row.customCoverUri, 'comic.customCoverUri')
  assertOptionalStringField(row.sourceCoverUri, 'comic.sourceCoverUri')
  assertOptionalStringField(row.enhancedCoverUri, 'comic.enhancedCoverUri')
  assertOptionalStringField(row.enhancedCoverModel, 'comic.enhancedCoverModel')
  if (row.updateSchedule !== undefined) {
    assertPersistedObject(row.updateSchedule as Object, 'comic.updateSchedule')
    assertNumberField(row.updateSchedule.intervalDays, 'comic.updateSchedule.intervalDays')
    assertNumberField(row.updateSchedule.nextCheckAt, 'comic.updateSchedule.nextCheckAt')
  }
  if (row.sourceMetadata !== undefined) {
    const metadata = row.sourceMetadata
    assertOptionalStringField(metadata.sourceName, 'comic.sourceMetadata.sourceName')
    assertOptionalStringField(metadata.contentRating, 'comic.sourceMetadata.contentRating')
    assertPersistedObject(metadata as Object, 'comic.sourceMetadata')
    assertOptionalStringField(metadata.artist, 'comic.sourceMetadata.artist')
    assertOptionalStringField(metadata.status, 'comic.sourceMetadata.status')
    assertOptionalStringField(metadata.webUrl, 'comic.sourceMetadata.webUrl')
    assertOptionalStringField(metadata.settingsFingerprint, 'comic.sourceMetadata.settingsFingerprint')
    assertOptionalStringArrayField(metadata.tags, 'comic.sourceMetadata.tags')
    assertOptionalStringArrayField(metadata.excludedChapterIds, 'comic.sourceMetadata.excludedChapterIds')
    assertOptionalStringArrayField(metadata.sharedChapterIds, 'comic.sourceMetadata.sharedChapterIds')
    if (metadata.chapterCatalogUpdatedAt !== undefined) {
      assertNumberField(metadata.chapterCatalogUpdatedAt, 'comic.sourceMetadata.chapterCatalogUpdatedAt')
    }
  }
  if (row.localImportOrigin !== undefined) {
    copyLocalImportOrigin(row.localImportOrigin)
  }
  if (row.localMetadata !== undefined) {
    normalizeLocalLibraryStoredMetadata(row.localMetadata as Object)
  }
  assertStringField(row.sortTitle, 'comic.sortTitle', local)
  assertReadingDirection(row.preferredDirection, 'comic.preferredDirection')
  if (!Array.isArray(row.chapters)) {
    throw new Error('Invalid library store persistence comic.chapters: expected array')
  }
  assertNumberField(row.chapterCount, 'comic.chapterCount')
  assertNumberField(row.pageCount, 'comic.pageCount')
  assertNumberField(row.createdAt, 'comic.createdAt')
  assertNumberField(row.updatedAt, 'comic.updatedAt')
  assertNumberField(row.lastImportedAt, 'comic.lastImportedAt')
}

export function persistLibraryCategory(category: CustomLibraryCategory): PersistedLibraryCategory {
  return {
    id: category.id,
    name: category.name,
    sortOrder: category.sortOrder,
    createdAt: category.createdAt,
    updatedAt: category.updatedAt,
    isPrivate: category.isPrivate,
  }
}

function hydrateLibraryCategory(row: PersistedLibraryCategory): CustomLibraryCategory {
  assertValidPersistedLibraryCategory(row)
  return {
    id: row.id,
    name: row.name,
    sortOrder: row.sortOrder,
    createdAt: row.createdAt,
    updatedAt: row.updatedAt,
    isPrivate: row.isPrivate,
  }
}

function assertValidPersistedLibraryCategory(row: PersistedLibraryCategory): void {
  assertPersistedObject(row as Object, 'category')
  assertStringField(row.id, 'category.id')
  assertStringField(row.name, 'category.name')
  assertNumberField(row.sortOrder, 'category.sortOrder')
  assertNumberField(row.createdAt, 'category.createdAt')
  assertNumberField(row.updatedAt, 'category.updatedAt')
  if (row.isPrivate !== undefined && typeof row.isPrivate !== 'boolean') {
    throw new Error('Invalid library store persistence category.isPrivate: expected boolean')
  }
  if (!isManualLibraryCategoryId(row.id)) {
    throw new Error('Invalid library store persistence category.id: expected custom category id')
  }
  const normalizedName = normalizeLibraryCategoryName(row.name)
  if (normalizedName.length === 0) {
    throw new Error('Invalid library store persistence category.name: expected non-empty name')
  }
  if (normalizedName.length > LIBRARY_CATEGORY_NAME_MAX_LENGTH) {
    throw new Error(`Invalid library store persistence category.name: expected at most ${LIBRARY_CATEGORY_NAME_MAX_LENGTH} characters`)
  }
}

function assertUniquePersistedLibraryCategories(rows: PersistedLibraryCategory[]): void {
  // Memberships refer to the ID. A cloud or backup record with a colliding
  // label must remain loadable without dropping either category or its books.
  const ids = new Set<string>()
  rows.forEach((row: PersistedLibraryCategory) => {
    if (ids.has(row.id)) {
      throw new Error('Invalid library store persistence customCategories: duplicate category id')
    }
    ids.add(row.id)
  })
}

export function persistCategoryDisplayStrategy(strategy: LibraryCategoryDisplayStrategy): PersistedCategoryDisplayStrategy {
  return {
    categoryId: strategy.categoryId,
    sortBy: strategy.sortBy,
    sortDirection: strategy.sortDirection,
    followsDefaultSort: strategy.followsDefaultSort,
    readState: strategy.readState,
    updatedAt: strategy.updatedAt,
  }
}

function hydrateCategoryDisplayStrategy(row: PersistedCategoryDisplayStrategy): LibraryCategoryDisplayStrategy {
  assertValidPersistedCategoryDisplayStrategy(row)
  return {
    categoryId: row.categoryId,
    sortBy: row.sortBy as LibrarySortBy,
    sortDirection: row.sortDirection as LibrarySortDirection | undefined,
    followsDefaultSort: row.followsDefaultSort,
    readState: row.readState as 'all' | 'unread' | 'reading' | 'completed',
    updatedAt: row.updatedAt,
  }
}

function assertValidPersistedCategoryDisplayStrategy(row: PersistedCategoryDisplayStrategy): void {
  assertPersistedObject(row as Object, 'categoryDisplayStrategy')
  assertStringField(row.categoryId, 'categoryDisplayStrategy.categoryId')
  if (row.categoryId.trim().length === 0) {
    throw new Error('Invalid library store persistence categoryDisplayStrategy.categoryId: expected non-empty category id')
  }
  assertLibrarySortBy(row.sortBy, 'categoryDisplayStrategy.sortBy')
  if (row.sortDirection !== undefined && row.sortDirection !== 'asc' && row.sortDirection !== 'desc') {
    throw new Error('Invalid library store persistence categoryDisplayStrategy.sortDirection')
  }
  if (row.followsDefaultSort !== undefined && typeof row.followsDefaultSort !== 'boolean') {
    throw new Error('Invalid library store persistence categoryDisplayStrategy.followsDefaultSort')
  }
  assertLibraryReadState(row.readState, 'categoryDisplayStrategy.readState')
  assertNumberField(row.updatedAt, 'categoryDisplayStrategy.updatedAt')
}

function assertUniquePersistedCategoryDisplayStrategies(rows: PersistedCategoryDisplayStrategy[]): void {
  const categoryIds: string[] = []
  rows.forEach((row: PersistedCategoryDisplayStrategy) => {
    const categoryId = row.categoryId.trim()
    if (categoryIds.includes(categoryId)) {
      throw new Error('Invalid library store persistence categoryDisplayStrategies: duplicate category id')
    }
    categoryIds.push(categoryId)
  })
}

function parseValidatedLibraryStoreDocument(payload: string): PersistedLibraryStoreDocument {
  const document = JSON.parse(payload) as PersistedLibraryStoreDocument
  validateLibraryStoreDocument(document)
  return document
}

export function validateLibraryStoreDocument(document: PersistedLibraryStoreDocument): void {
  assertPersistedObject(document as Object, 'document')
  assertSupportedLibraryStoreDocument(document)
  if (document.customCategories !== undefined && !Array.isArray(document.customCategories)) {
    throw new Error('Invalid library store persistence customCategories: expected array')
  }
  if (document.categoryDisplayStrategies !== undefined && !Array.isArray(document.categoryDisplayStrategies)) {
    throw new Error('Invalid library store persistence categoryDisplayStrategies: expected array')
  }
  if (!Array.isArray(document.comics)) {
    throw new Error('Invalid library store persistence comics: expected array')
  }
  if (document.smartCategories !== undefined) {
    if (!Array.isArray(document.smartCategories)) throw new Error('Invalid library smart categories')
    validateLibrarySmartCategories(document.smartCategories,
      (document.customCategories ?? []).map((category: PersistedLibraryCategory): string => category.name), true)
  }
  if (document.customCategories !== undefined) {
    document.customCategories.forEach((row: PersistedLibraryCategory) => {
      assertValidPersistedLibraryCategory(row)
    })
    assertUniquePersistedLibraryCategories(document.customCategories)
  }
  if (document.categoryDisplayStrategies !== undefined) {
    document.categoryDisplayStrategies.forEach((row: PersistedCategoryDisplayStrategy) => {
      assertValidPersistedCategoryDisplayStrategy(row)
    })
    assertUniquePersistedCategoryDisplayStrategies(document.categoryDisplayStrategies)
  }
  document.comics.forEach((row: PersistedComic) => {
    assertValidPersistedComic(row)
  })
  if (document.syncShelfMoves !== undefined && (!Array.isArray(document.syncShelfMoves) ||
    document.syncShelfMoves.some((move: SyncLocalShelfMove): boolean => !move || !isSyncReplica(move.space) ||
      !syncShelfIdentity(move.source, move.work) || (move.target !== undefined && (!move.target ||
        !syncShelfIdentity(move.target.toSource, move.target.toWork) ||
        move.source === move.target.toSource && move.work === move.target.toWork))))) {
    throw new Error('Invalid library store persistence syncShelfMoves')
  }
  if (document.mihonImports !== undefined && (!Array.isArray(document.mihonImports) ||
    document.mihonImports.some((row: MihonImportRecord): boolean => !row || typeof row.id !== 'string' ||
      typeof row.sourceName !== 'string' || !row.work || typeof row.work.sourceId !== 'string' ||
      typeof row.work.url !== 'string' || !Array.isArray(row.categoryIds) ||
      (row.matchedSourceId !== undefined && typeof row.matchedSourceId !== 'string') ||
      (row.linkedWork !== undefined && (!row.linkedWork || typeof row.linkedWork.id !== 'string' ||
        typeof row.linkedWork.sourceId !== 'string' || typeof row.linkedWork.title !== 'string')) ||
      !Array.isArray(row.work.chapters) || !Array.isArray(row.work.history) ||
      !Array.isArray(row.work.tracking) || !Array.isArray(row.work.genres) || !Array.isArray(row.work.categoryIds)))) {
    throw new Error('Invalid library store persistence mihonImports')
  }
}

export function assertValidLibraryStoreJson(payload: string): void {
  parseValidatedLibraryStoreDocument(payload)
}

export function libraryStoreBackupPayload(payload: string): string {
  const document = parseValidatedLibraryStoreDocument(payload)
  // Pending replacements belong to this WebDAV space and this installation.
  if (document.syncShelfMoves === undefined) return payload
  document.syncShelfMoves = undefined
  return JSON.stringify(document)
}

export function readLibraryStoreDocument(payload: string): PersistedLibraryStoreDocument {
  return withLegacyLibraryCategories(parseValidatedLibraryStoreDocument(payload))
}

function withLegacyLibraryCategories(document: PersistedLibraryStoreDocument): PersistedLibraryStoreDocument {
  const categories = document.customCategories ?? []
  const names = new Set<string>(categories.map((category: PersistedLibraryCategory): string => libraryCategoryNameKey(category.name)))
  document.smartCategories?.forEach((category: LibrarySmartCategory): void => {
    names.add(libraryCategoryNameKey(category.name))
  })
  let nextOrder = categories.reduce((next: number, category: PersistedLibraryCategory): number =>
    Math.max(next, category.sortOrder + 1), 0)
  // Old shelves stored preset memberships without category records. Promote
  // used IDs to ordinary editable records, including when reading an old backup.
  LEGACY_LIBRARY_CATEGORIES.forEach((legacy: LegacyLibraryCategory): void => {
    if (categories.some((category: PersistedLibraryCategory): boolean => category.id === legacy.id)) return
    const strategy = document.categoryDisplayStrategies?.find((item: PersistedCategoryDisplayStrategy): boolean =>
      item.categoryId === legacy.id)
    if (strategy === undefined && !document.comics.some((comic: PersistedComic): boolean =>
      normalizeCategoryIds(comic.categoryIds).includes(legacy.id))) return
    const label = AppStrings.get(legacy.nameKey)
    let name = label
    let suffix = 2
    while (names.has(libraryCategoryNameKey(name))) {
      name = label + ' (' + suffix++ + ')'
    }
    names.add(libraryCategoryNameKey(name))
    categories.push({ id: legacy.id, name, sortOrder: nextOrder++, createdAt: 0, updatedAt: strategy?.updatedAt ?? 0 })
  })
  if (categories.length > 0) document.customCategories = categories
  return document
}

export function hydrateLibraryStoreFromJson(libraryStore: LibraryStore, payload: string): void {
  installLibrary(libraryStore, prepareLibrary(readLibraryStoreDocument(payload)))
}

interface PreparedLibrary {
  customCategories: CustomLibraryCategory[]
  categoryDisplayStrategies: LibraryCategoryDisplayStrategy[]
  smartCategories: LibrarySmartCategory[]
  comics: Comic[]
  syncShelfMoves: SyncLocalShelfMove[]
  mihonImports: MihonImportRecord[]
}

// Build all domain objects before clearing the live store. At cold launch
// the worker returns only the hydrated summaries, never both copies.
function prepareLibrary(document: PersistedLibraryStoreDocument): PreparedLibrary {
  return {
    customCategories: (document.customCategories ?? []).map(hydrateLibraryCategory),
    categoryDisplayStrategies: (document.categoryDisplayStrategies ?? []).map(hydrateCategoryDisplayStrategy),
    smartCategories: document.smartCategories ?? [],
    comics: document.comics.map(hydrateComic),
    syncShelfMoves: document.syncShelfMoves ?? [],
    mihonImports: document.mihonImports ?? [],
  }
}

function installLibrary(libraryStore: LibraryStore, prepared: PreparedLibrary): void {
  libraryStore.clear()
  libraryStore.replaceCustomCategories(prepared.customCategories)
  libraryStore.replaceSmartCategories(prepared.smartCategories, true)
  libraryStore.replaceCategoryDisplayStrategies(prepared.categoryDisplayStrategies)
  prepared.comics.forEach((comic: Comic) => libraryStore.upsertComic(comic))
  libraryStore.replaceSyncShelfMoves(prepared.syncShelfMoves)
  libraryStore.replaceMihonImports(prepared.mihonImports)
}

export interface LibraryStorePersistenceAdapter {
  databaseForEdits?(): LibraryRdbStorage | undefined
  load(): string | undefined
  save(payload: string): void
  loadForRestore?(): PersistedLibraryStoreDocument | string | undefined
  loadWorksForRestore?(comicIds: ComicId[]): PersistedComic[] | undefined
  saveExistingWorks?(comics: PersistedComic[], replaceCatalog?: boolean): boolean
  saveMemberships?(edits: LibraryMembershipEdit[]): boolean
}

function joinLibraryPersistencePath(parent: string, child: string): string {
  const left = parent.replace(/\\/g, '/').replace(/\/+$/, '')
  const right = child.replace(/\\/g, '/').replace(/^\/+/, '')
  if (left.length === 0) {
    return right
  }
  return `${left}/${right}`
}

export class ReadOnlyLibraryStorePersistenceAdapter implements LibraryStorePersistenceAdapter {
  private readonly database: LibraryRdbStorage
  constructor(database: LibraryRdbStorage) { this.database = database }
  databaseForEdits(): LibraryRdbStorage { return this.database }
  load(): string | undefined { return undefined }
  save(_payload: string): void { throw new Error('mihon_read_only_preparation') }
}

export class AppFilesLibraryStorePersistenceAdapter implements LibraryStorePersistenceAdapter {
  private readonly filePath: string
  private readonly libraryDirectory?: string

  constructor(filesDir: string, fileName: string = LIBRARY_STORE_PERSISTENCE_FILE_NAME) {
    this.filePath = joinLibraryPersistencePath(filesDir, fileName)
    if (fileName === LIBRARY_STORE_PERSISTENCE_FILE_NAME) this.libraryDirectory = filesDir
  }

  /** @throws 检查或读取文件失败时中止恢复。只有确认文件不存在才按无检查点处理。 */
  load(): string | undefined {
    if (this.libraryDirectory !== undefined && usesLibraryDatabase(this.libraryDirectory)) return undefined
    if (!fs.accessSync(this.filePath)) {
      return undefined
    }
    return fs.readTextSync(this.filePath, { encoding: 'utf-8' })
  }

  /** @throws 旧书库文件不可读时向恢复入口传播，保留现有书架。 */
  loadForRestore(): PersistedLibraryStoreDocument | string | undefined {
    return this.load()
  }

  loadWorksForRestore(comicIds: ComicId[]): PersistedComic[] | undefined {
    const database = this.libraryDirectory === undefined ? undefined : liveLibraryStorage.get(this.libraryDirectory)
    if (database === undefined) return undefined
    const works: PersistedComic[] = []
    comicIds.forEach((id: ComicId): void => {
      const work = database.readWork(id)
      if (work !== undefined) works.push(work)
    })
    return works
  }

  databaseForEdits(): LibraryRdbStorage | undefined {
    if (this.libraryDirectory === undefined) return undefined
    return liveLibraryStorage.get(this.libraryDirectory)
  }

  /** @throws 快照或恢复标记写入失败时中止当前事务，不发送书架变更信号。 */
  save(payload: string): void {
    if (BackupRestoreActivity.hasPendingRecovery()) {
      throw new Error('sync_local_busy')
    }
    if (this.libraryDirectory !== undefined) writeLiveLibrarySnapshot(this.libraryDirectory, payload)
    else writeAppTextFile(this.filePath, payload)
    signalDeviceSyncChange('shelf')
  }

  /** @throws 作品保存失败时向调用方传播。 */
  saveExistingWorks(comics: PersistedComic[], replaceCatalog: boolean = true): boolean {
    const database = this.libraryDirectory === undefined ? undefined : liveLibraryStorage.get(this.libraryDirectory)
    if (database === undefined) return false
    if (BackupRestoreActivity.hasPendingRecovery()) throw new Error('sync_local_busy')
    database.saveExistingWorks(comics, replaceCatalog)
    signalDeviceSyncChange('shelf')
    return true
  }

  /** @throws 分类成员写入失败时向保存流程传播。 */
  saveMemberships(edits: LibraryMembershipEdit[]): boolean {
    const database = this.libraryDirectory === undefined ? undefined : liveLibraryStorage.get(this.libraryDirectory)
    if (database === undefined) return false
    if (BackupRestoreActivity.hasPendingRecovery()) throw new Error('sync_local_busy')
    database.saveMemberships(edits)
    signalDeviceSyncChange('shelf')
    return true
  }
}

/** @throws 非法摘要使整次查询失败，不能把坏记录解释成空书架。 */
export function summarizeShelfComic(row: PersistedComic): Comic {
  const comic = hydrateComic(row)
  comic.chapterCatalogDeferred = true
  return comic
}

export interface LibraryLaunchSnapshot {
  category: string
  saved: PreparedLibrary
  missing: string[]
}

/** Finish validation and the linked-folder read before hydration clears the live shelf.
 * @throws 任何一项读取或校验失败都保留原书架。 */
export function readLibraryLaunchSnapshot(database: LibraryRdbStorage, savedCategory: string,
  reader?: LocalDataReader): LibraryLaunchSnapshot | undefined {
  const category = database.launchShelfCategory(savedCategory, reader)
  const saved = database.readForLaunch(category, reader)
  if (saved === undefined) return undefined
  validateLibraryStoreDocument(saved)
  const missing = database.readLocalFolderMissingWorkIds(reader)
  return { category, saved: prepareLibrary(withLegacyLibraryCategories(saved)), missing }
}

// A page save can take a synchronous write lock. The entire import transaction
// must be able to finish even when that save is waiting on the UI thread.
/** @throws 数据库未就绪、作品已变更或事务失败时不发布此次导入。 */
@Concurrent
async function commitPickedWork(context: common.Context, work: PersistedComic,
  previous: LocalImportVersion | null): Promise<void> {
  const store = await openPreparedUserDataWriter(context)
  try {
    const database = new LibraryRdbStorage(store)
    if (!database.migrated()) throw new Error('library_database_unavailable')
    database.commitLocalImport(work, previous)
  } finally {
    try {
      await store.close()
    } catch (error) {
      // A failed close must not make the picker discard a committed copy.
      DiagnosticLogger.exception('persistence', 'local_import_writer_close_failed', error as Error)
    }
  }
}

export class LibraryStorePersistenceService {
  private libraryStore: LibraryStore
  private adapter: LibraryStorePersistenceAdapter
  private readonly categorySnapshot?: LibraryCategorySnapshotReader

  constructor(libraryStore: LibraryStore, adapter: LibraryStorePersistenceAdapter,
    categorySnapshot?: LibraryCategorySnapshotReader) {
    this.libraryStore = libraryStore
    this.adapter = adapter
    this.categorySnapshot = categorySnapshot
  }

  restoreForLaunch(savedCategory: LibraryCategoryFilter = 'all', prepared?: LibraryLaunchSnapshot): void {
    const database = this.adapter.databaseForEdits?.()
    if (database === undefined) {
      this.restore()
      return
    }
    let snapshot: LibraryLaunchSnapshot | undefined
    try {
      snapshot = prepared ?? readLibraryLaunchSnapshot(database, savedCategory)
      if (snapshot === undefined) return
    } catch (error) {
      console.error('[Library] step=launch_snapshot_failed')
      throw error as Error
    }
    const category = snapshot.category
    installLibrary(this.libraryStore, snapshot.saved)
    this.libraryStore.setLocalFolderWorksMissing(snapshot.missing, true)
    let lastCatalogComic: Comic | undefined
    let lastCatalogRevision: number = -1
    let lastCatalog: Chapter[] = []
    let catalogRequest: number = 0
    const rememberCatalog = (comic: Comic, revision: number, rows: PersistedChapter[]): Chapter[] => {
      const local = comic.sourceKind === ComicSourceKind.LOCAL_ARCHIVE || comic.sourceKind === ComicSourceKind.LOCAL_FOLDER
      const mihon = comic.sourceRuntimeId?.startsWith('mihon:') === true
      lastCatalog = rows.map((row: PersistedChapter): Chapter => hydrateChapter(row, mihon, local))
      lastCatalogComic = comic
      lastCatalogRevision = revision
      return lastCatalog
    }
    this.libraryStore.deferCatalogs({
      read: (comic: Comic, chapterId?: ChapterId): Chapter[] =>
        database.readCatalog(comic.id, chapterId).map((row: PersistedChapter): Chapter =>
          hydrateChapter(row, comic.sourceRuntimeId?.startsWith('mihon:') === true,
            comic.sourceKind === ComicSourceKind.LOCAL_ARCHIVE || comic.sourceKind === ComicSourceKind.LOCAL_FOLDER)),
      title: (id: ComicId, chapterId?: ChapterId): string | undefined => database.readChapterTitle(id, chapterId),
      ordinal: (id: ComicId, chapterId: ChapterId): ChapterOrdinal | undefined => database.readChapterOrdinal(id, chapterId),
      ids: (id: ComicId): ChapterId[] => database.readChapterIds(id),
      summaries: (comic: Comic): Chapter[] => {
        const revision = database.currentWriteRevision()
        if (lastCatalogComic === comic && lastCatalogRevision === revision) return lastCatalog
        // Repeated detail visits reuse one projection. A write, a replaced
        // work object or a shelf reload takes the current stored catalog.
        catalogRequest += 1
        return rememberCatalog(comic, revision, database.readChapterSummaries(comic.id))
      },
      warm: (comic: Comic): void => {
        const revision = database.currentWriteRevision()
        if (lastCatalogComic === comic && lastCatalogRevision === revision) return
        const request = ++catalogRequest
        void database.readChapterSummariesAsync(comic.id).then((rows: PersistedChapter[]): void => {
          if (request === catalogRequest && revision === database.currentWriteRevision()) {
            rememberCatalog(comic, revision, rows)
          }
        }).catch((): void => {
          // The detail can still use the usual read if this prefetch fails.
        })
      },
      resumePages: (comicId: ComicId, chapterId: ChapterId, needsIds: boolean) =>
        database.readResumeChapterPages(comicId, chapterId, needsIds),
      progress: (comic: Comic, position: ReadingProgress): ReadingProgress | undefined =>
        database.readShelfProgress(comic, position),
      presentChapters: (positions: ReadingProgress[]): Set<ComicId> => database.presentShelfChapters(positions),
      updateTitles: (records: LibraryChapterUpdate[], local: Set<ComicId>): Array<string | undefined> =>
        database.readUpdateTitles(records, local),
    })
    const categorySnapshot = this.categorySnapshot
    this.libraryStore.deferWorkSummaries(category, {
      works: (ids: ComicId[]): Comic[] => database.readWorkSummariesByIds(ids).map(summarizeShelfComic),
      workOrder: (ids: ComicId[]): string[] => database.readWorkOrder(ids),
      workIds: (ids: ComicId[], visible?: (categories: string[] | undefined) => boolean): Set<ComicId> =>
        database.readShelfWorkIds(ids, visible),
      work: (id: ComicId): Comic | undefined => {
        const row = database.readWork(id, false)
        return row === undefined ? undefined : summarizeShelfComic(row)
      },
      category: (id: LibraryCategoryFilter): Comic[] => database.readWorkSummaries(id).map(summarizeShelfComic),
      categoryAsync: async (id: LibraryCategoryFilter, known: Comic[],
        preparePositions?: PrepareShelfPositions): Promise<Comic[]> => {
        if (categorySnapshot !== undefined) {
          try {
            return await categorySnapshot(id, known, preparePositions)
          } catch (error) {
            DiagnosticLogger.exception('persistence', 'shelf_category_snapshot_failed', error as Error)
          }
        }
        return (await database.readWorkSummariesAsync(id)).map(summarizeShelfComic)
      },
      kinds: (kinds: ComicSourceKind[]): Comic[] => database.readWorkSummariesByKind(kinds).map(summarizeShelfComic),
      source: (sourceId: string): Comic[] => database.readWorkSummariesBySource(sourceId).map(summarizeShelfComic),
      identity: (owner: string, work: string, remote: boolean): Comic[] =>
        database.readWorkSummariesByIdentity(owner, work, remote).map(summarizeShelfComic),
      hasWorks: (): boolean => database.hasWorks(),
      categoryCounts: (): Map<string, number> => database.readCategoryUsageCounts(),
      sourceFacets: (): LibraryShelfSourceFacet[] => database.readSourceFacets(),
      chapterIdsBatch: (comicIds: ComicId[]): Map<ComicId, ChapterId[]> => database.readChapterIdsByComics(comicIds),
    })
    this.libraryStore.restoreMihonImportWorks((id?: string): MihonImportWork[] => database.readMihonImportWorks(id),
      (id?: string): MihonImportRecord[] => database.readMihonImports(id))
  }

  restore(): void {
    if (this.adapter.databaseForEdits?.() !== undefined) { this.restoreForLaunch('all'); return }
    const saved = this.adapter.loadForRestore === undefined ? this.adapter.load() : this.adapter.loadForRestore()
    if (typeof saved === 'string') {
      if (saved.length > 0) hydrateLibraryStoreFromJson(this.libraryStore, saved)
    } else if (saved !== undefined) {
      // Normal RDB reads consume the decoded rows directly. The exchange
      // format stays at backup, legacy file, and sync boundaries.
      validateLibraryStoreDocument(saved)
      installLibrary(this.libraryStore, prepareLibrary(withLegacyLibraryCategories(saved)))
    }
  }

  /** Picker imports are local, without a remote shelf move to consume. Publish
   * the merged book only once its complete catalog is durable.
   * @throws 写入失败时保留原作品，交还导入入口处理临时副本。 */
  async persistLocalImport(context: common.Context, comic: Comic, previous?: Comic): Promise<void> {
    const database = this.databaseForEdits()
    if (database === undefined) throw new Error('library_database_unavailable')
    if (comic.localImportOrigin === undefined || comic.sourceRuntimeId !== undefined ||
      comic.remoteResourceId !== undefined) throw new Error('invalid_local_import')
    const version: LocalImportVersion | null = previous === undefined ? null :
      { id: previous.id, sourcePath: previous.sourcePath, createdAt: previous.createdAt, updatedAt: previous.updatedAt }
    await taskpool.execute(commitPickedWork, context, persistComic(comic), version)
    database.localImportCommitted()
    this.libraryStore.upsertComic(comic)
    signalDeviceSyncChange('shelf')
  }

  /** Ordinary edits require a scoped writer. Whole-library encoding belongs to backup export only.
   * @throws 作品保存失败时向调用方传播。 */
  persistExistingWorks(comics: Comic[], replaceCatalog: boolean = true): void {
    const rows = comics.map((comic: Comic): PersistedComic => persistComic(comic, replaceCatalog))
    const database = this.databaseForEdits()
    if (database !== undefined) {
      database.saveExistingWorks(rows, replaceCatalog)
      signalDeviceSyncChange('shelf')
      return
    }
    if (this.adapter.saveExistingWorks?.(rows, replaceCatalog) !== true) throw new Error('library_scoped_persistence_unavailable')
  }

  /** @throws 章节页持久化失败时向调用方传播，由调用方恢复内存作品。 */
  persistChapterPages(comicId: ComicId, chapter: Chapter, comicPageCount: number, updatedAt: number): boolean {
    const database = this.databaseForEdits()
    if (database === undefined) return false
    const committed = database.saveChapterPages(comicId, persistChapter(chapter), comicPageCount, updatedAt)
    if (committed) signalDeviceSyncChange('shelf')
    return committed
  }

  databaseForEdits(): LibraryRdbStorage | undefined {
    const database = this.adapter.databaseForEdits?.()
    if (database !== undefined && BackupRestoreActivity.hasPendingRecovery()) throw new Error('sync_local_busy')
    return database
  }

  restoreFailedWorkUpdates(previous: Comic[]): void {
    // Remote checks can span local edits. After a rolled-back transaction,
    // the still-committed rows include edits saved during the network requests.
    const saved = this.adapter.loadWorksForRestore?.(previous.map((comic: Comic): ComicId => comic.id))
    if (saved === undefined) {
      previous.forEach((comic: Comic): void => { this.libraryStore.upsertComic(comic) })
      return
    }
    const byId = new Map<ComicId, PersistedComic>(saved.map((comic: PersistedComic): [ComicId, PersistedComic] => [comic.id, comic]))
    previous.forEach((comic: Comic): void => {
      const restored = byId.get(comic.id)
      if (restored === undefined) this.libraryStore.removeComic(comic.id)
      else this.libraryStore.upsertComic(hydrateComic(restored))
    })
  }

  /** @throws 分类成员写入失败时向调用方传播，供其恢复内存状态。 */
  persistMemberships(comics: Comic[]): void {
    const edits = comics.map((comic: Comic): LibraryMembershipEdit => ({
      comicId: comic.id, categoryIds: comic.categoryIds, updatedAt: comic.updatedAt,
    }))
    if (this.adapter.saveMemberships?.(edits) !== true) {
      const database = this.databaseForEdits()
      if (database === undefined) throw new Error('library_database_unavailable')
      database.saveMemberships(edits)
      signalDeviceSyncChange('shelf')
    }
  }
}

/** @throws 智能分类保存失败时向调用入口传播。 */
export function replaceSmartCategoriesAndPersistLibraryStore(libraryStore: LibraryStore,
  persistence: LibraryStorePersistenceService, categories: LibrarySmartCategory[]): void {
  saveCategoryChange(libraryStore, persistence, 'smart', (): void => { libraryStore.replaceSmartCategories(categories) })
}

export function isRemovableLocalComic(comic: Comic | undefined): boolean {
  if (comic === undefined) {
    return false
  }
  if (comic.sourcePath.startsWith('mock://')) {
    return false
  }
  return comic.sourceKind === ComicSourceKind.LOCAL_ARCHIVE || comic.sourceKind === ComicSourceKind.LOCAL_FOLDER
}

export function isRemovableShelfComic(comic: Comic | undefined): boolean {
  if (comic === undefined) return false
  if (comic.sourceKind === ComicSourceKind.PRIVATE_LIBRARY) return (comic.sourceRuntimeId?.trim() ?? '').length > 0
  // Server favorites have no source plugin. Removing their shelf membership
  // needs neither an active connection nor ownership of the remote files.
  if (comic.sourcePath.startsWith('mock://')) return false
  return isRemovableLocalComic(comic) || comic.sourceKind === ComicSourceKind.KOMGA_REMOTE ||
    comic.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE ||
    comic.sourceKind === ComicSourceKind.KAVITA_REMOTE || comic.sourceKind === ComicSourceKind.OPDS_REMOTE ||
    comic.sourceKind === ComicSourceKind.WEBDAV_REMOTE
}

export function upsertComicAndPersistLibraryStore(
  libraryStore: LibraryStore,
  persistenceService: LibraryStorePersistenceService,
  comic: Comic,
  replaceCatalog: boolean = true
): void {
  const previousComic = libraryStore.getComic(comic.id)
  // The RDB keeps the existing row's storage order. A refreshed title or
  // creation date is re-sorted by the presentation without saving other works.
  if (previousComic !== undefined) {
    libraryStore.upsertComic(comic)
    try {
      persistenceService.persistExistingWorks([comic], replaceCatalog)
    } catch (error) {
      libraryStore.upsertComic(previousComic)
      throw error as Error
    }
    return
  }
  const previousMoves = libraryStore.listSyncShelfMoves()
  const moves = previousMoves.filter((move: SyncLocalShelfMove): boolean =>
    move.source !== comic.sourceRuntimeId || move.work !== comic.remoteResourceId)
  const database = persistenceService.databaseForEdits?.()
  if (database !== undefined) {
    try {
      database.saveLocalEdits({ present: true, works: [persistComic(comic)],
        moves: moves.length === previousMoves.length ? undefined : moves.length === 0 ? null : moves })
    } catch (error) {
      DiagnosticLogger.warn('library_rdb', 'write_failed', '[Library] step=add_work')
      throw error as Error
    }
    libraryStore.addComic(comic)
    libraryStore.replaceSyncShelfMoves(moves)
    signalDeviceSyncChange('shelf')
  } else {
    throw new Error('library_database_unavailable')
  }

  if (comic.sourceRuntimeId !== undefined && comic.remoteResourceId !== undefined) {
    const edits: SyncLibrarySignal[] = [{ kind: 'add-book', source: comic.sourceRuntimeId, work: comic.remoteResourceId }]
    edits.push(...syncLibraryMembershipChanges(comic, normalizeCategoryIds(comic.categoryIds), []))
    signalDeviceSyncLibrary(edits)
  }
}

export function upsertComicChapterPagesAndPersistLibraryStore(
  libraryStore: LibraryStore,
  persistenceService: LibraryStorePersistenceService,
  comic: Comic,
  chapter: Chapter
): void {
  const previousComic = libraryStore.getComic(comic.id)
  if (previousComic === undefined) {
    upsertComicAndPersistLibraryStore(libraryStore, persistenceService, comic, true)
    return
  }
  libraryStore.upsertComic(comic)
  try {
    if (!persistenceService.persistChapterPages(comic.id, chapter, comic.pageCount, comic.updatedAt)) {
      persistenceService.persistExistingWorks([comic], true)
    }
  } catch (error) {
    libraryStore.upsertComic(previousComic)
    throw error as Error
  }
}

function sameOptionalStringList(left: string[] | undefined, right: string[] | undefined): boolean {
  if (left === right) return true
  if (left === undefined || right === undefined || left.length !== right.length) return false
  for (let i = 0; i < left.length; i++) if (left[i] !== right[i]) return false
  return true
}

function sameChapterShellAndCount(left: Chapter, right: Chapter): boolean {
  if (left === right) return true
  return left.id === right.id && left.comicId === right.comicId && left.title === right.title &&
    left.index === right.index && left.chapterNumber === right.chapterNumber &&
    left.volumeNumber === right.volumeNumber && left.readingOrder === right.readingOrder &&
    left.readingGroup === right.readingGroup && left.readingVariantGroup === right.readingVariantGroup &&
    left.readingVariantSequence === right.readingVariantSequence &&
    left.continuationEligible === right.continuationEligible && left.scanlator === right.scanlator &&
    left.language === right.language && left.dateUpload === right.dateUpload &&
    left.sourcePath === right.sourcePath && left.sortKey === right.sortKey &&
    left.sourceSettingsFingerprint === right.sourceSettingsFingerprint &&
    left.pageCount === right.pageCount && left.createdAt === right.createdAt &&
    left.updatedAt === right.updatedAt && left.pages === right.pages
}

interface SourceCatalogDiff {
  same: boolean
  catalogChanged: boolean
}

function sameSourceCatalogAndMetadata(left: Comic, right: Comic): SourceCatalogDiff {
  let catalogChanged = left.chapters.length !== right.chapters.length
  if (!catalogChanged) {
    for (let i = 0; i < left.chapters.length; i++) {
      if (!sameChapterShellAndCount(left.chapters[i], right.chapters[i])) {
        catalogChanged = true
        break
      }
    }
  }
  if (catalogChanged) return { same: false, catalogChanged: true }
  const lm = left.sourceMetadata
  const rm = right.sourceMetadata
  const sameMeta = (lm === rm) || (lm !== undefined && rm !== undefined &&
    lm.sourceName === rm.sourceName && lm.contentRating === rm.contentRating && lm.artist === rm.artist &&
    lm.status === rm.status && lm.webUrl === rm.webUrl && lm.settingsFingerprint === rm.settingsFingerprint &&
    lm.chapterCatalogUpdatedAt === rm.chapterCatalogUpdatedAt &&
    sameOptionalStringList(lm.tags, rm.tags) &&
    sameOptionalStringList(lm.excludedChapterIds, rm.excludedChapterIds) &&
    sameOptionalStringList(lm.sharedChapterIds, rm.sharedChapterIds))
  const sameWork = left.title === right.title && left.sortTitle === right.sortTitle &&
    left.subtitle === right.subtitle && left.author === right.author &&
    left.coverUri === right.coverUri && left.customCoverUri === right.customCoverUri &&
    left.sourceCoverUri === right.sourceCoverUri && left.enhancedCoverUri === right.enhancedCoverUri &&
    left.enhancedCoverModel === right.enhancedCoverModel && left.chapterCount === right.chapterCount &&
    left.pageCount === right.pageCount && sameMeta
  return { same: sameWork, catalogChanged: false }
}

/** Save the last known public name before uninstalling a source. The library
 * remains the owner; one transaction preserves chapters, downloads and progress.
 * Old backups without this field still load without inventing a source name.
 * @throws 保存失败时向书源移除流程传播。 */
export function retainLibrarySourceNameAndPersist(
  libraryStore: LibraryStore, persistence: LibraryStorePersistenceService,
  sourceId: string, sourceName: string,
): boolean {
  return retainLibrarySourceNamesAndPersist(libraryStore, persistence, new Map<string, string>([[sourceId, sourceName]]))
}

/** @throws 保存失败时向书源移除流程传播。 */
export function retainLibrarySourceNamesAndPersist(libraryStore: LibraryStore, persistence: LibraryStorePersistenceService,
  sourceNames: Map<string, string>): boolean {
  const next: Comic[] = []
  for (const summary of libraryStore.listComicSummaries()) {
    if (summary.sourceKind !== ComicSourceKind.PRIVATE_LIBRARY || summary.sourceRuntimeId === undefined) continue
    const name = sourceNames.get(summary.sourceRuntimeId)?.trim() ?? ''
    if (name.length === 0 || summary.sourceMetadata?.sourceName === name) continue
    const comic = libraryStore.getComic(summary.id)
    if (comic === undefined) continue
    const changed = copyComicShell(comic)
    changed.sourceMetadata = changed.sourceMetadata ?? {}
    changed.sourceMetadata.sourceName = name
    next.push(changed)
  }
  if (next.length === 0) return false
  persistence.persistExistingWorks(next, false)
  next.forEach((comic: Comic): void => { libraryStore.upsertComic(comic) })
  return true
}

/** Refresh only the cover of an already-collected source work, keeping user state and ordering. */
export function refreshSourceComicCoverAndPersistLibraryStore(
  libraryStore: LibraryStore,
  persistenceService: LibraryStorePersistenceService,
  comicId: string,
  sourceId: string,
  mangaId: string,
  coverUri: string | undefined,
): boolean {
  const cover = coverUri?.trim() ?? ''
  const previous = libraryStore.getComic(comicId)
  if (previous === undefined || previous.sourceKind !== ComicSourceKind.PRIVATE_LIBRARY ||
    previous.sourceRuntimeId !== sourceId || previous.remoteResourceId !== mangaId ||
    !/^https?:\/\//i.test(cover) || (previous.customCoverUri ? previous.sourceCoverUri : previous.coverUri) === cover) {
    return false
  }
  // Clone the latest owner value, not the detail snapshot: chapter/progress/category fields stay intact.
  const next = copyComicShell(previous)
  assignComicSourceCover(next, cover)
  upsertComicAndPersistLibraryStore(libraryStore, persistenceService, next, false)
  return true
}

/** Refresh a collected detail in one library transaction. Work identity and all
 * user-owned fields come from the latest library value, never a route snapshot.
 * Repeated equal responses do not rewrite the library or publish shelf rows.
 */
export function refreshSourceMangaDetailAndPersistLibraryStore(
  libraryStore: LibraryStore,
  persistenceService: LibraryStorePersistenceService,
  comicId: string,
  sourceId: string,
  mangaId: string,
  detail: MangaDetail,
  chapters: MangaChapterItem[],
  chaptersResolved: boolean,
  excludedChapterIds: string[],
  settingsFingerprint: string,
): boolean {
  const previous = libraryStore.getComic(comicId)
  if (previous === undefined || previous.sourceKind !== ComicSourceKind.PRIVATE_LIBRARY ||
    previous.sourceRuntimeId !== sourceId || previous.remoteResourceId !== mangaId) return false
  const next = updatedSourceMangaDetail(previous, detail, chapters, chaptersResolved, excludedChapterIds,
    settingsFingerprint)
  const diff = sameSourceCatalogAndMetadata(next, previous)
  if (diff.same) return false
  upsertComicAndPersistLibraryStore(libraryStore, persistenceService, next, diff.catalogChanged)
  return true
}

/** Also used by the Mihon worker to write a freshly linked catalog in its existing transaction. */
export function updatedSourceMangaDetail(previous: Comic, detail: MangaDetail, chapters: MangaChapterItem[],
  chaptersResolved: boolean, excludedChapterIds: string[], settingsFingerprint: string): Comic {
  const next = copyComicShell(previous, chaptersResolved ? 'clone_chapters' : 'reuse')
  if (detail.title.trim().length > 0) {
    next.title = detail.title
    next.sortTitle = normalizeSortKey(detail.title)
  }
  next.subtitle = detail.description
  next.author = detail.author
  if (/^https?:\/\//i.test(detail.coverUrl?.trim() ?? '')) assignComicSourceCover(next, detail.coverUrl!)
  next.sourceMetadata = {
    sourceName: detail.sourceName?.trim() || previous.sourceMetadata?.sourceName,
    contentRating: detail.contentRating ?? previous.sourceMetadata?.contentRating,
    artist: detail.artist,
    status: detail.status !== undefined && detail.status !== 'unknown' ? detail.status : previous.sourceMetadata?.status,
    tags: detail.tags?.slice(),
    webUrl: detail.webUrl,
    excludedChapterIds: chaptersResolved ? excludedChapterIds.slice() : previous.sourceMetadata?.excludedChapterIds?.slice(),
    settingsFingerprint: chaptersResolved ? settingsFingerprint : previous.sourceMetadata?.settingsFingerprint,
    sharedChapterIds: previous.sourceMetadata?.sharedChapterIds?.slice(),
    chapterCatalogUpdatedAt: previous.sourceMetadata?.chapterCatalogUpdatedAt,
  }
  if (chaptersResolved) {
    // The shared IDs can arrive before this device has any chapter rows.
    // Persist missing rows in the same transaction so a cold open can show
    // the catalog. Existing rows keep their pages and locally owned fields.
    const now = Date.now()
    const storedIds = new Set<string>(next.chapters.map((chapter: Chapter): string => chapter.id))
    const excluded = new Set<string>(excludedChapterIds)
    chapters.forEach((chapter: MangaChapterItem): void => {
      if (storedIds.has(chapter.id) || excluded.has(chapter.id)) return
      const stored = sourceCatalogChapter(chapter, next.id, next.sourcePath, next.chapters.length, now)
      next.chapters.push(stored)
      next.pageCount += stored.pageCount
      storedIds.add(chapter.id)
    })
    enrichSourceChapterMetadata(next, chapters)
    setCompleteSourceChapterCatalog(next, chapters.map((chapter: MangaChapterItem): string => chapter.id), now)
  }
  return next
}

/** Persist metadata for matching stored chapters only, without adding/removing chapters or replacing reading state. */
export function refreshSourceChapterMetadataAndPersistLibraryStore(
  libraryStore: LibraryStore,
  persistenceService: LibraryStorePersistenceService,
  comicId: string,
  sourceId: string,
  mangaId: string,
  chapters: MangaChapterItem[],
): boolean {
  const previous = libraryStore.getComic(comicId)
  if (previous === undefined || previous.sourceKind !== ComicSourceKind.PRIVATE_LIBRARY ||
    previous.sourceRuntimeId !== sourceId || previous.remoteResourceId !== mangaId || chapters.length === 0) return false
  const next = copyComicShell(previous, 'clone_chapters')
  if (!enrichSourceChapterMetadata(next, chapters)) return false
  upsertComicAndPersistLibraryStore(libraryStore, persistenceService, next, true)
  return true
}

function localFolderSeriesRelativePath(comic: Comic): string | undefined {
  const remoteResourceId = comic.remoteResourceId
  if (remoteResourceId === undefined) {
    return undefined
  }
  const separatorIndex = remoteResourceId.indexOf(':')
  if (separatorIndex < 0 || separatorIndex >= remoteResourceId.length - 1) {
    return undefined
  }
  return remoteResourceId.substring(separatorIndex + 1)
}

function localFolderRootUri(comic: Comic): string | undefined {
  const seriesRelativePath = localFolderSeriesRelativePath(comic)
  if (seriesRelativePath === undefined) {
    return undefined
  }
  const encodedSeriesPath = seriesRelativePath.split('/').map((segment: string): string => encodeURIComponent(segment)).join('/')
  const suffix = `/${encodedSeriesPath}`
  if (!comic.sourcePath.endsWith(suffix)) {
    return undefined
  }
  const rootUri = comic.sourcePath.substring(0, comic.sourcePath.length - suffix.length)
  return rootUri.length === 0 ? undefined : rootUri
}

function localFolderCoverUri(comic: Comic, coverOverridePath: string | undefined): string | undefined {
  if (coverOverridePath === undefined || comic.sourceKind !== ComicSourceKind.LOCAL_FOLDER) {
    return undefined
  }
  const seriesRelativePath = localFolderSeriesRelativePath(comic)
  const rootUri = localFolderRootUri(comic)
  if (seriesRelativePath === undefined || rootUri === undefined) {
    return undefined
  }
  return localLibraryFolderUri(rootUri, `${seriesRelativePath}/${coverOverridePath}`)
}

/** @throws 作品保存失败时向元数据编辑流程传播。 */
export function updateLocalLibraryMetadataAndPersistLibraryStore(
  libraryStore: LibraryStore,
  persistenceService: LibraryStorePersistenceService,
  comicId: ComicId,
  metadataInput: LocalLibraryStoredMetadata
): Comic | undefined {
  const previous = libraryStore.getComic(comicId)
  if (previous === undefined ||
    (previous.sourceKind !== ComicSourceKind.LOCAL_ARCHIVE && previous.sourceKind !== ComicSourceKind.LOCAL_FOLDER)) {
    return undefined
  }
  const normalized = normalizeLocalLibraryStoredMetadata(metadataInput as Object) ?? {}
  const next: Comic = {
    id: previous.id,
    title: previous.title,
    sourceKind: previous.sourceKind,
    sourcePath: previous.sourcePath,
    sortTitle: previous.sortTitle,
    preferredDirection: previous.preferredDirection,
    chapters: previous.chapters,
    chapterCount: previous.chapterCount,
    pageCount: previous.pageCount,
    createdAt: previous.createdAt,
    updatedAt: Date.now(),
    lastImportedAt: previous.lastImportedAt,
  }
  if (previous.subtitle !== undefined) {
    next.subtitle = previous.subtitle
  }
  if (previous.author !== undefined) {
    next.author = previous.author
  }
  const categoryIds = normalizeCategoryIds(previous.categoryIds)
  if (categoryIds.length > 0) {
    next.categoryIds = categoryIds
  }
  if (previous.sourceRuntimeId !== undefined) {
    next.sourceRuntimeId = previous.sourceRuntimeId
  }
  if (previous.remoteServerId !== undefined) {
    next.remoteServerId = previous.remoteServerId
  }
  if (previous.remoteResourceId !== undefined) {
    next.remoteResourceId = previous.remoteResourceId
  }
  if (previous.coverUri !== undefined) {
    next.coverUri = previous.coverUri
  }
  if (previous.localImportOrigin !== undefined) {
    next.localImportOrigin = copyLocalImportOrigin(previous.localImportOrigin)
  }
  if (previous.localMetadata !== undefined) {
    next.localMetadata = previous.localMetadata
  }
  if (previous.sourceMetadata !== undefined) {
    next.sourceMetadata = copySourceMangaMetadata(previous.sourceMetadata)
  }
  copyComicPersonalFields(previous, next)
  copyComicUpdateSchedule(previous, next)
  next.localMetadata = normalized
  if (normalized.titleOverride !== undefined) {
    next.title = normalized.titleOverride
    next.sortTitle = normalizeSortKey(normalized.titleOverride)
  }
  if (normalized.authors !== undefined) {
    next.author = normalized.authors.join(', ')
  } else if (previous.localMetadata?.authors !== undefined) {
    next.author = undefined
  }
  const coverUri = localFolderCoverUri(previous, normalized.coverOverridePath)
  if (coverUri !== undefined) {
    next.coverUri = coverUri
  } else if (previous.localMetadata?.coverOverridePath !== undefined && normalized.coverOverridePath === undefined) {
    next.coverUri = undefined
  }

  persistenceService.persistExistingWorks([next], false)
  libraryStore.upsertComic(next)
  return next
}

export interface LocalFolderImportCatalog {
  rootUri: string
  comics: Comic[]
}

/** @throws 旧库有多个等价的目录记录时只接受精确匹配，不替用户选择。 */
function storedFolderRoot(roots: string[], rootUri: string): string {
  const selected = rootUri.replace(/\/+$/, '')
  if (roots.includes(selected)) return selected
  const key = localLibraryFolderRootKey(selected)
  const matches = roots.filter(root => localLibraryFolderRootKey(root) === key)
  if (matches.length > 1) throw new Error('local_folder_category_changed')
  return matches[0] ?? selected
}

/** A previous import may have saved works without a category. Pick their stored
 * root after confirmation using the same summary pass as normal discovery.
 * Never open unrelated catalogs or combine two already distinct records.
 * @throws 旧书架有多个等价来源且没有精确匹配时，停止写入。 */
export function localLibraryFolderImportCatalog(libraryStore: LibraryStore, rootUri: string,
  allowEquivalent: boolean): LocalFolderImportCatalog {
  const selected = rootUri.replace(/\/+$/, '')
  const byRoot = new Map<string, Comic[]>()
  for (const summary of libraryStore.listComicSummariesByKind([ComicSourceKind.LOCAL_FOLDER])) {
    const root = localLibraryFolderRootUriFromComic(summary)?.replace(/\/+$/, '')
    if (root === undefined || (!allowEquivalent && root !== selected)) continue
    const group = byRoot.get(root)
    if (group === undefined) byRoot.set(root, [summary])
    else group.push(summary)
  }
  const stored = allowEquivalent ? storedFolderRoot(Array.from(byRoot.keys()), selected) : selected
  const comics: Comic[] = []
  for (const summary of byRoot.get(stored) ?? []) {
    const comic = libraryStore.getComic(summary.id)
    if (comic !== undefined) comics.push(comic)
  }
  return { rootUri: stored, comics }
}

/** @throws 读取目录内作品失败时由导入、重扫或封面任务分别处理。 */
export function localLibraryFolderComicsForRoot(libraryStore: LibraryStore, rootUri: string): Comic[] {
  return localLibraryFolderImportCatalog(libraryStore, rootUri, false).comics
}

export interface LocalFolderImportTarget {
  rootUri: string
  categoryName: string
  linked?: CustomLibraryCategory
  existing?: CustomLibraryCategory
}

// A name creates a category, an existing record selects its ID, null explicitly
// opts out. Rescans omit the choice and use the saved link.
export type LocalFolderCategoryChoice = string | CustomLibraryCategory | null

/** @throws 同一目录有多个等价关联且没有精确匹配时，不能按返回顺序选分类。 */
function findFolderLink(links: LocalFolderCategoryLink[], rootUri: string): LocalFolderCategoryLink | undefined {
  const stored = storedFolderRoot(links.map(row => row.rootUri), rootUri)
  return links.find(row => row.rootUri === stored)
}

/** @throws 分类链接查询失败时向本地文件夹导入流程传播。 */
export function linkedLocalFolderCategory(library: LibraryStore, persistence: LibraryStorePersistenceService,
  rootUri: string): CustomLibraryCategory | undefined {
  const link = findFolderLink(persistence.databaseForEdits()?.localFolderCategoryLinks() ?? [], rootUri)
  return link === undefined ? undefined : library.listCustomCategories().find(category => category.id === link.categoryId)
}

// A saved directory wins even when its category was renamed. Only an unambiguous,
// public, unbound category may be offered by name. Never move another folder's link.
function reusableFolderCategory(library: LibraryStore, links: LocalFolderCategoryLink[],
  name: string): CustomLibraryCategory | undefined {
  const key = libraryCategoryNameKey(name)
  const matches = library.listCustomCategories().filter(category => libraryCategoryNameKey(category.name) === key)
  if (matches.length !== 1 || library.listSmartCategories().some(group => libraryCategoryNameKey(group.name) === key)) {
    return undefined
  }
  const match = matches[0]
  if (match.isPrivate === true || LEGACY_LIBRARY_CATEGORIES.some(row => row.id === match.id) ||
    links.some(row => row.categoryId === match.id)) return undefined
  return match
}

/** @throws 关联状态不可用时停止导入，不能猜测另一个分类。 */
export function resolveLocalFolderImport(library: LibraryStore, persistence: LibraryStorePersistenceService,
  rootUri: string, folderName: string): LocalFolderImportTarget {
  const database = persistence.databaseForEdits()
  if (database === undefined) throw new Error('library_database_unavailable')
  const links = database.localFolderCategoryLinks()
  const link = findFolderLink(links, rootUri)
  if (link !== undefined) {
    const linked = library.listCustomCategories().find(category => category.id === link.categoryId)
    if (linked === undefined) throw new Error('local_folder_category_changed')
    return { rootUri: link.rootUri, categoryName: linked.name, linked }
  }
  const existing = reusableFolderCategory(library, links, folderName)
  return { rootUri: rootUri.replace(/\/+$/, ''), categoryName: existing?.name ??
    suggestLocalFolderCategoryName(library, folderName), existing }
}

export function suggestLocalFolderCategoryName(library: LibraryStore, folderName: string): string {
  const name = normalizeLibraryCategoryName(folderName) || AppStrings.get('import_folder_title')
  const used = new Set(library.listCustomCategories().map(category => libraryCategoryNameKey(category.name)))
  library.listSmartCategories().forEach(group => { used.add(libraryCategoryNameKey(group.name)) })
  let candidate = name.substring(0, LIBRARY_CATEGORY_NAME_MAX_LENGTH).trimEnd()
  for (let index = 2; used.has(libraryCategoryNameKey(candidate)); index++) {
    const suffix = ` (${index})`
    candidate = name.substring(0, LIBRARY_CATEGORY_NAME_MAX_LENGTH - suffix.length).trimEnd() + suffix
  }
  return candidate
}

export interface LocalFolderRemovedWork {
  title: string
  relativePath: string
  legacyPath?: string
}

export interface LocalFolderRestoreSelection {
  categoryId: string
  relativePaths: string[]
}

/** 与原书架的作品身份一致，保留扩展名前的空格。兼容旧版按去空格后的 URI 记录的移出项。
 * @throws 读取移出记录失败时由导入入口反馈。 */
export async function removedLocalFolderWorks(persistence: LibraryStorePersistenceService,
  scan: LocalLibraryFolderScanResult, rootUri: string): Promise<LocalFolderRemovedWork[]> {
  const root = rootUri.replace(/\/+$/, '')
  const database = persistence.databaseForEdits()
  if (database === undefined) throw new Error('library_database_unavailable')
  const excluded = await database.excludedLocalFolderPaths(root)
  const works: LocalFolderRemovedWork[] = []
  if (excluded.size === 0) return works
  const hasLegacy = Array.from(excluded).some(path => path.startsWith(root + '/'))
  const present = new Set<string>()
  if (hasLegacy) {
    for (const id of await database.legacyExcludedFolderMembers(root)) {
      const path = remoteResourceSeriesRelativePath(id)
      if (path !== undefined) present.add(path)
    }
  }
  for (const series of scan.series) {
    const path = series.relativePath
    const uri = hasLegacy ? localLibraryFolderUri(root, path) : undefined
    const legacyPath = uri !== undefined && excluded.has(uri) ? uri : undefined
    if ((legacyPath === undefined && !excluded.has(path)) || present.has(path)) continue
    const title = series.sidecarMetadata?.title ?? series.title
    const label = path !== path.trimEnd() ? series.chapters[0]?.relativePath ?? path : path
    works.push({ relativePath: path, legacyPath, title: title === label ? title : `${title} (${label})` })
  }
  return works
}

/** @throws 分类链接查询失败或确认期间关联已改变时向导入或重扫流程传播。 */
function prepareFolderCategoryWrite(library: LibraryStore, persistence: LibraryStorePersistenceService,
  rootUri: string, choice: LocalFolderCategoryChoice | undefined, now: number,
  restore?: LocalFolderRestoreSelection): LocalFolderCategoryWrite | undefined {
  const links = persistence.databaseForEdits()?.localFolderCategoryLinks() ?? []
  const link = findFolderLink(links, rootUri)
  const key = rootUri.replace(/\/+$/, '')
  if (restore !== undefined && link?.categoryId !== restore.categoryId) throw new Error('local_folder_category_changed')
  if (link !== undefined) {
    if (choice !== undefined || !library.listCustomCategories().some(row => row.id === link.categoryId)) {
      throw new Error('local_folder_category_changed')
    }
    return link
  }
  if (choice === undefined || choice === null) return undefined
  if (typeof choice !== 'string') {
    const existing = reusableFolderCategory(library, links, choice.name)
    if (existing?.id !== choice.id || existing.name !== choice.name) throw new Error('local_folder_category_changed')
    return { rootUri: key, categoryId: existing.id, existingCategoryName: existing.name }
  }
  const category = library.prepareCustomCategory(choice, now)
  return { rootUri: key, categoryId: category.id, category: persistLibraryCategory(category) }
}

function includeInFolderCategory(comic: Comic, categoryId: string | undefined): Comic {
  if (categoryId === undefined || comic.categoryIds?.includes(categoryId) === true) return comic
  return withComicCategoryIds(comic, [...(comic.categoryIds ?? []), categoryId])
}

/** @throws 作品事务失败时向导入或重扫流程传播，未提交的作品不发布到书架。 */
async function persistLocalLibraryFolderComics(libraryStore: LibraryStore,
  persistenceService: LibraryStorePersistenceService, comics: Comic[], newWorks: boolean,
  folderCategory?: LocalFolderCategoryWrite, existingMembers: Comic[] = [],
  availability?: LocalFolderAvailabilityChanges): Promise<void> {
  const database = persistenceService.databaseForEdits?.()
  if (database !== undefined) {
    // Commit the selected works before publishing them. A failed transaction
    // keeps both owners intact without cloning/rewriting the entire shelf.
    if (folderCategory !== undefined && existingMembers.length > 0) {
      folderCategory.existingMembers = existingMembers.map((comic: Comic): LibraryMembershipEdit =>
        ({ comicId: comic.id, updatedAt: comic.updatedAt }))
    }
    await database.saveImportedWorks(comics.map((comic: Comic): PersistedComic => persistComic(comic)), newWorks,
      folderCategory, availability)
    if (availability !== undefined) {
      libraryStore.setLocalFolderWorksMissing(availability.missing, true)
      libraryStore.setLocalFolderWorksMissing(availability.returned, false)
    }
    if (folderCategory?.category !== undefined) {
      const category = hydrateLibraryCategory(folderCategory.category)
      const categories = libraryStore.listCustomCategories()
      if (!categories.some(row => row.id === category.id)) libraryStore.replaceCustomCategories([...categories, category])
    }
    comics.forEach((comic: Comic): void => { libraryStore.upsertComic(comic) })
    for (const member of existingMembers) {
      const latest = libraryStore.getComicSummary(member.id)
      if (latest !== undefined) libraryStore.upsertComic(includeInFolderCategory(latest, folderCategory?.categoryId))
    }
    if (comics.length > 0 || existingMembers.length > 0 || folderCategory?.category !== undefined) signalDeviceSyncChange('shelf')
    return
  }
  throw new Error('library_database_unavailable')
}

/** @throws 扫描结果读取或保存失败时向导入流程传播。 */
export async function upsertLocalLibraryFolderScanAndPersistLibraryStore(
  libraryStore: LibraryStore,
  persistenceService: LibraryStorePersistenceService,
  scanResult: LocalLibraryFolderScanResult,
  rootUri: string,
  now: number = Date.now(),
  categoryChoice?: LocalFolderCategoryChoice,
  restore?: LocalFolderRestoreSelection
): Promise<number> {
  const folder = prepareFolderCategoryWrite(libraryStore, persistenceService, rootUri, categoryChoice, now, restore)
  rootUri = folder?.rootUri ?? rootUri
  const removed = await removedLocalFolderWorks(persistenceService, scanResult, rootUri)
  const included = localFolderScanAfterExclusions(scanResult, removed, restore)
  const known = localLibraryFolderComicsForRoot(libraryStore, rootUri)
  const boundScan = bindLocalLibraryFolderScanIdentity(included, rootUri, known)
  const comics = buildComicsFromLocalLibraryFolderScan(boundScan, rootUri, now)
    .map(comic => includeInFolderCategory(comic, folder?.categoryId))
  if (comics.length === 0) return 0
  prepareRestoredFolderWorks(folder, removed, comics)
  await persistLocalLibraryFolderComics(libraryStore, persistenceService, comics, known.length === 0, folder)
  return comics.length
}

// 普通重扫始终跳过手动移出的作品。重选目录也只放行本次明确勾选的路径。
function localFolderScanAfterExclusions(scan: LocalLibraryFolderScanResult, removed: LocalFolderRemovedWork[],
  restore?: LocalFolderRestoreSelection): LocalLibraryFolderScanResult {
  if (removed.length === 0) return scan
  const exclusions = new Set(removed.map(work => work.relativePath))
  restore?.relativePaths.forEach((path: string): void => { exclusions.delete(path) })
  return { contract: scan.contract, rejectedEntries: scan.rejectedEntries, sourceEntryCount: scan.sourceEntryCount,
    series: scan.series.filter(series => !exclusions.has(series.relativePath)) }
}

function prepareRestoredFolderWorks(folder: LocalFolderCategoryWrite | undefined,
  removed: LocalFolderRemovedWork[], comics: Comic[]): void {
  if (folder === undefined || removed.length === 0 || comics.length === 0) return
  const written = new Set(comics.map(comic => remoteResourceSeriesRelativePath(comic.remoteResourceId)))
  const clear = new Set<string>()
  for (const work of removed) {
    if (!written.has(work.relativePath)) continue
    clear.add(work.relativePath)
    if (work.legacyPath !== undefined) clear.add(work.legacyPath)
  }
  if (clear.size === 0) return
  folder.clearExclusions = Array.from(clear)
  // Split a shared legacy URI only when one of its works is actually added back.
  folder.keepExclusions = removed.filter(work => work.legacyPath !== undefined && clear.has(work.legacyPath) &&
    !written.has(work.relativePath)).map(work => work.relativePath)
}

export interface LocalLibraryFolderRescanPersistResult {
  summary: LocalLibraryRescanSummary
  upsertedCount: number
}

function mergeLocalLibraryRescanComic(previous: Comic | undefined, fresh: Comic): Comic {
  if (previous === undefined) {
    return fresh
  }
  const merged: Comic = {
    id: fresh.id,
    title: fresh.title,
    sourceKind: fresh.sourceKind,
    sourcePath: fresh.sourcePath,
    sortTitle: fresh.sortTitle,
    preferredDirection: fresh.preferredDirection,
    chapters: fresh.chapters,
    chapterCount: fresh.chapterCount,
    pageCount: fresh.pageCount,
    createdAt: previous.createdAt,
    updatedAt: fresh.updatedAt,
    lastImportedAt: fresh.lastImportedAt,
  }
  if (fresh.subtitle !== undefined) {
    merged.subtitle = fresh.subtitle
  }
  if (fresh.author !== undefined) {
    merged.author = fresh.author
  }
  const shouldPreservePreviousLocalMetadata = fresh.localMetadata === undefined && previous.localMetadata !== undefined
  if (shouldPreservePreviousLocalMetadata) {
    merged.title = previous.title
    merged.sortTitle = previous.sortTitle
    if (previous.author !== undefined) {
      merged.author = previous.author
    }
    if (previous.coverUri !== undefined) {
      merged.coverUri = previous.coverUri
    }
    merged.localMetadata = previous.localMetadata
  }
  const categoryIds = normalizeCategoryIds(previous.categoryIds)
  if (categoryIds.length > 0) {
    merged.categoryIds = categoryIds
  }
  if (fresh.sourceRuntimeId !== undefined) {
    merged.sourceRuntimeId = fresh.sourceRuntimeId
  }
  if (fresh.remoteServerId !== undefined) {
    merged.remoteServerId = fresh.remoteServerId
  }
  if (fresh.remoteResourceId !== undefined) {
    merged.remoteResourceId = fresh.remoteResourceId
  }
  if (fresh.coverUri !== undefined && !shouldPreservePreviousLocalMetadata) {
    merged.coverUri = fresh.coverUri
  }
  if (fresh.localMetadata !== undefined) {
    merged.localMetadata = fresh.localMetadata
  }
  const sourceMetadata = fresh.sourceMetadata ?? previous.sourceMetadata
  if (sourceMetadata !== undefined) {
    merged.sourceMetadata = copySourceMangaMetadata(sourceMetadata)
  }
  copyComicPersonalFields(previous, merged)
  if (fresh.coverUri !== undefined && folderArchiveCoverUri(fresh.coverUri) !== undefined &&
    previous.localMetadata?.coverOverridePath === undefined) {
    assignComicSourceCover(merged, fresh.coverUri)
  }
  copyComicUpdateSchedule(previous, merged)
  return merged
}

/** @throws 排除路径读取或作品保存失败时向重扫流程传播。 */
export async function upsertLocalLibraryFolderRescanAndPersistLibraryStore(
  libraryStore: LibraryStore,
  persistenceService: LibraryStorePersistenceService,
  previousKnownSeries: LocalLibraryFolderSeries[],
  freshScan: LocalLibraryFolderScanResult,
  rootUri: string,
  failures: LocalLibraryRescanFailure[] = [],
  now: number = Date.now(),
  categoryChoice?: LocalFolderCategoryChoice,
  restore?: LocalFolderRestoreSelection
): Promise<LocalLibraryFolderRescanPersistResult> {
  const folder = prepareFolderCategoryWrite(libraryStore, persistenceService, rootUri, categoryChoice, now, restore)
  rootUri = folder?.rootUri ?? rootUri
  const linking = folder?.category !== undefined || folder?.existingCategoryName !== undefined
  const removed = await removedLocalFolderWorks(persistenceService, freshScan, rootUri)
  const included = localFolderScanAfterExclusions(freshScan, removed, restore)
  const knownWorks = localLibraryFolderComicsForRoot(libraryStore, rootUri)
  const knownIds = new Set(knownWorks.map((comic: Comic): ComicId => comic.id))
  const boundScan = bindLocalLibraryFolderScanIdentity(included, rootUri, knownWorks)
  const summary = createLocalLibraryRescanSummary(previousKnownSeries, boundScan, failures)
  // An accessible, complete scan can change this device's shelf visibility.
  // Keep the work, its catalog and all progress so the same ID can return.
  const availability: LocalFolderAvailabilityChanges = { missing: [], returned: [] }
  const scannedPaths = new Set(freshScan.series.map((series: LocalLibraryFolderSeries): string => series.relativePath))
  if (failures.length === 0) {
    for (const outcome of summary.outcomes) {
      if (!knownIds.has(outcome.id)) continue
      const wasMissing = libraryStore.isLocalFolderWorkMissing(outcome.id)
      if (outcome.status === 'missing') {
        if (!wasMissing && outcome.previousRelativePath !== undefined && !scannedPaths.has(outcome.previousRelativePath)) {
          availability.missing.push(outcome.id)
        }
      } else if (wasMissing) {
        availability.returned.push(outcome.id)
        if (outcome.status === 'unchanged') summary.changedCount += 1
      }
    }
  }
  const changedSeriesIds = new Set<string>()
  summary.outcomes.forEach((outcome) => {
    if (outcome.status === 'added' || outcome.status === 'changed') {
      changedSeriesIds.add(outcome.id)
    }
  })
  const changedScan: LocalLibraryFolderScanResult = {
    contract: boundScan.contract,
    series: boundScan.series.filter((series: LocalLibraryFolderSeries): boolean => changedSeriesIds.has(series.id)),
    rejectedEntries: boundScan.rejectedEntries,
    sourceEntryCount: boundScan.sourceEntryCount,
  }
  const comics = buildComicsFromLocalLibraryFolderScan(changedScan, rootUri, now)
    .map((comic: Comic): Comic => {
      const previous = libraryStore.getComic(comic.id)
      const merged = mergeLocalLibraryRescanComic(previous, comic)
      return previous === undefined || linking ? includeInFolderCategory(merged, folder?.categoryId) : merged
    })
  const existingMembers: Comic[] = []
  if (linking && folder !== undefined && boundScan.series.length > 0) {
    const writtenIds = new Set(comics.map(comic => comic.id))
    for (const series of boundScan.series) {
      if (writtenIds.has(series.id)) continue
      const comic = libraryStore.getComicSummary(series.id)
      if (comic !== undefined) existingMembers.push(includeInFolderCategory(comic, folder.categoryId))
    }
  }
  const visibilityChanges = availability.missing.length + availability.returned.length
  if (comics.length === 0 && existingMembers.length === 0 && visibilityChanges === 0) {
    return { summary, upsertedCount: 0 }
  }
  prepareRestoredFolderWorks(folder, removed, comics)
  await persistLocalLibraryFolderComics(libraryStore, persistenceService, comics, false, folder, existingMembers,
    visibilityChanges > 0 ? availability : undefined)
  return { summary, upsertedCount: comics.length + existingMembers.length + visibilityChanges }
}

function syncLibraryMembershipChanges(comic: Comic, next: string[], before: string[] = comic.categoryIds ?? []): SyncLibrarySignal[] {
  if (comic.sourceRuntimeId === undefined || comic.remoteResourceId === undefined) return []
  const removed = before.filter((key: string): boolean => !next.includes(key))
  const added = next.filter((key: string): boolean => !before.includes(key))
  const actions: SyncLibrarySignal[] = []
  removed.forEach((category: string): void => {
    actions.push({ kind: 'remove-member', source: comic.sourceRuntimeId, work: comic.remoteResourceId, category })
  })
  added.forEach((category: string): void => {
    actions.push({ kind: 'add-member', source: comic.sourceRuntimeId, work: comic.remoteResourceId, category })
  })
  return actions
}

export function editComicCategoriesAndPersistLibraryStore(
  libraryStore: LibraryStore,
  persistenceService: LibraryStorePersistenceService | undefined,
  comicIds: ComicId[],
  addedCategoryIds: string[],
  removedCategoryIds: string[],
): number {
  const known = new Set<string>(libraryStore.listCustomCategories().map((category: CustomLibraryCategory): string => category.id))
  const added = normalizeCategoryIds(addedCategoryIds).filter((id: string): boolean => known.has(id))
  const removed = new Set<string>(normalizeCategoryIds(removedCategoryIds))
  const previous: Comic[] = []
  const edits: Comic[] = []
  const syncEdits: SyncLibrarySignal[] = []
  // A mixed row left untouched keeps each book's own membership. Apply only
  // explicit changes against the latest records and persist them together.
  new Set<ComicId>(comicIds).forEach((comicId: ComicId): void => {
    const comic = libraryStore.getComicSummary(comicId)
    if (comic === undefined) return
    const before = normalizeCategoryIds(comic.categoryIds)
    const next = before.filter((id: string): boolean => !removed.has(id))
    added.forEach((id: string): void => { if (!next.includes(id)) next.push(id) })
    if (before.length === next.length && before.every((id: string): boolean => next.includes(id))) return
    syncEdits.push(...syncLibraryMembershipChanges(comic, next))
    previous.push(comic)
    edits.push(withComicCategoryIds(comic, next))
  })
  if (edits.length === 0) return 0
  edits.forEach((comic: Comic): void => { libraryStore.upsertComic(comic) })
  if (persistenceService === undefined) return edits.length
  try {
    persistenceService.persistMemberships(edits)
    signalDeviceSyncLibrary(syncEdits)
    return edits.length
  } catch (error) {
    previous.forEach((comic: Comic): void => { libraryStore.upsertComic(comic) })
    throw error as Error
  }
}

/** @throws 成员查询或分类保存失败时向调用入口传播；保存失败恢复内存状态。 */
function saveCategoryChange<T>(library: LibraryStore, persistence: LibraryStorePersistenceService,
  kind: 'custom' | 'smart' | 'display', change: (memberIds?: string[]) => T, removedId?: string): T {
  const database = persistence.databaseForEdits?.()
  if (database === undefined) throw new Error('library_database_unavailable')
  const categoriesBefore = kind === 'custom' ? library.listCustomCategories() : undefined
  const smartBefore = kind === 'smart' ? library.listSmartCategories() : undefined
  const strategiesBefore = kind !== 'custom' || removedId !== undefined ? library.listCategoryDisplayStrategies() : undefined
  const memberIds = removedId === undefined ? [] : database.categoryMemberIds(removedId)
  const membersBefore: Comic[] = []
  for (const id of memberIds) {
    const comic = library.getComicSummary(id)
    if (comic !== undefined) membersBefore.push(comic)
  }
  const result = change(memberIds)
  if (result === false) return result
  try {
    const image: LibraryShelfSyncImage = { present: true, works: [] }
    if (categoriesBefore !== undefined) {
      const categories = library.listCustomCategories().map(persistLibraryCategory)
      image.categories = categories.length === 0 ? null : categories
    }
    if (smartBefore !== undefined) {
      const smart = library.listSmartCategories()
      image.smartCategories = smart.length === 0 ? null : smart
    }
    if (strategiesBefore !== undefined) {
      const strategies = library.listCategoryDisplayStrategies().map(persistCategoryDisplayStrategy)
      image.displayStrategies = strategies.length === 0 ? null : strategies
    }
    const memberships: LibraryMembershipEdit[] = []
    for (const before of membersBefore) {
      const comic = library.getComicSummary(before.id)
      if (comic !== undefined && comic !== before) {
        memberships.push({ comicId: comic.id, categoryIds: comic.categoryIds, updatedAt: comic.updatedAt })
      }
    }
    database.saveLocalEdits(image, [], memberships, removedId)
  } catch (error) {
    if (categoriesBefore !== undefined) library.replaceCustomCategories(categoriesBefore)
    if (smartBefore !== undefined) library.replaceSmartCategories(smartBefore, true)
    if (strategiesBefore !== undefined) library.replaceCategoryDisplayStrategies(strategiesBefore)
    for (const comic of membersBefore) library.upsertComic(comic)
    throw error as Error
  }
  signalDeviceSyncChange('shelf')
  return result
}

/** @throws 分类创建或保存失败时向调用入口传播。 */
export function createCustomCategoryAndPersistLibraryStore(
  libraryStore: LibraryStore,
  persistenceService: LibraryStorePersistenceService,
  name: string
): CustomLibraryCategory {
  return saveCategoryChange(libraryStore, persistenceService, 'custom', () => libraryStore.createCustomCategory(name))
}

/** @throws 分类重命名或保存失败时向调用入口传播。 */
export function renameCustomCategoryAndPersistLibraryStore(
  libraryStore: LibraryStore,
  persistenceService: LibraryStorePersistenceService,
  categoryId: string,
  name: string
): CustomLibraryCategory {
  return saveCategoryChange(libraryStore, persistenceService, 'custom',
    () => libraryStore.renameCustomCategory(categoryId, name))
}

/** @throws 分类隐私设置保存失败时向调用入口传播。 */
export function setCustomCategoryPrivacyAndPersistLibraryStore(
  libraryStore: LibraryStore,
  persistence: LibraryStorePersistenceService,
  categoryId: string,
  isPrivate: boolean,
): boolean {
  if (!saveCategoryChange(libraryStore, persistence, 'custom',
    () => libraryStore.setCustomCategoryPrivacy(categoryId, isPrivate))) return false
  signalDeviceSyncLibrary([{ kind: 'category-privacy', category: categoryId, isPrivate }])
  return true
}

/** @throws 分类排序保存失败时向调用入口传播。 */
export function moveCustomCategoryAndPersistLibraryStore(
  libraryStore: LibraryStore,
  persistenceService: LibraryStorePersistenceService,
  categoryId: string,
  destinationId: string,
): boolean {
  return saveCategoryChange(libraryStore, persistenceService, 'custom',
    () => libraryStore.moveCustomCategory(categoryId, destinationId))
}

/** @throws 智能分类排序保存失败时向调用入口传播。 */
export function moveSmartCategoryAndPersistLibraryStore(
  libraryStore: LibraryStore,
  persistenceService: LibraryStorePersistenceService,
  categoryId: string,
  destinationId: string,
): boolean {
  return saveCategoryChange(libraryStore, persistenceService, 'smart',
    () => libraryStore.moveSmartCategory(categoryId, destinationId))
}

/** @throws 分类成员查询或删除保存失败时向调用入口传播。 */
export function deleteCustomCategoryAndPersistLibraryStore(
  libraryStore: LibraryStore,
  persistenceService: LibraryStorePersistenceService,
  categoryId: string
): boolean {
  if (!saveCategoryChange(libraryStore, persistenceService, 'custom',
    (members?: string[]): boolean => libraryStore.deleteCustomCategory(categoryId, members), categoryId)) return false
  signalDeviceSyncLibrary([{ kind: 'remove-category', category: categoryId }])
  return true
}

/** @throws 分类显示设置保存失败时向调用入口传播。 */
export function setCategoryDisplayStrategyAndPersistLibraryStore(
  libraryStore: LibraryStore,
  persistenceService: LibraryStorePersistenceService,
  strategy: LibraryCategoryDisplayStrategy
): LibraryCategoryDisplayStrategy {
  return saveCategoryChange(libraryStore, persistenceService, 'display', () => libraryStore.setCategoryDisplayStrategy(strategy))
}

function removedLocalFolderPaths(library: LibraryStore, ids: ComicId[]): LocalFolderExcludedWork[] {
  const paths: LocalFolderExcludedWork[] = []
  for (const id of ids) {
    const comic = library.getComicSummary(id)
    if (comic === undefined) continue
    const rootUri = localLibraryFolderRootUriFromComic(comic)
    if (rootUri === undefined) continue
    // The root is stored separately. The exact series key distinguishes A.zip from A .zip.
    const path = remoteResourceSeriesRelativePath(comic.remoteResourceId)
    if (path !== undefined) paths.push({ rootUri: rootUri.replace(/\/+$/, ''), sourcePath: path })
  }
  return paths
}

function removeShelfWorks(library: LibraryStore, persistence: LibraryStorePersistenceService,
  ids: ComicId[], moves?: SyncLocalShelfMove[]): void {
  const database = persistence.databaseForEdits?.()
  if (database === undefined) throw new Error('library_database_unavailable')
  if (database !== undefined) {
    try {
      database.saveLocalEdits({ present: true, works: [], moves: moves === undefined ? undefined : moves.length ? moves : null },
        ids, [], undefined, removedLocalFolderPaths(library, ids))
    } catch (error) {
      DiagnosticLogger.warn('library_rdb', 'write_failed', '[Library] step=remove_works')
      throw error as Error
    }
  }
  if (moves !== undefined) library.replaceSyncShelfMoves(moves)
  for (const id of ids) library.removeComic(id)
  signalDeviceSyncChange('shelf')
}

async function removeShelfWorksAsync(library: LibraryStore, persistence: LibraryStorePersistenceService,
  ids: ComicId[]): Promise<void> {
  await BackupRestoreActivity.runWrite(async (): Promise<void> => {
    const database = persistence.databaseForEdits?.()
    if (database === undefined) throw new Error('library_database_unavailable')
    await database.removeLocalWorks(ids, removedLocalFolderPaths(library, ids))
    for (const id of ids) library.removeComic(id)
    signalDeviceSyncChange('shelf')
  })
}

export async function removeComicAndPersistLibraryStore(
  libraryStore: LibraryStore,
  persistenceService: LibraryStorePersistenceService,
  comicId: ComicId
): Promise<boolean> {
  const comic = libraryStore.getComicSummary(comicId)
  if (!isRemovableLocalComic(comic)) {
    return false
  }
  await removeShelfWorksAsync(libraryStore, persistenceService, [comicId])
  return true
}

/**
 * Remove a shelf record without deleting its source files, downloaded pages,
 * or any external-library data. This is for an explicit membership toggle,
 * not the local-file removal flow above.
 */
export function removeComicRecordAndPersistLibraryStore(
  libraryStore: LibraryStore,
  persistenceService: LibraryStorePersistenceService,
  comicId: ComicId,
  migrationTarget?: Comic,
): boolean {
  const removedComic = libraryStore.getComic(comicId)
  if (removedComic === undefined) {
    return false
  }
  const space = migrationTarget === undefined ? undefined : deviceSyncShelfSpace()
  const fromSource = removedComic.sourceRuntimeId
  const fromWork = removedComic.remoteResourceId
  let moves: SyncLocalShelfMove[] | undefined
  if (space !== undefined && fromSource !== undefined && fromWork !== undefined && syncShelfIdentity(fromSource, fromWork)) {
    const toSource = migrationTarget?.sourceRuntimeId
    const toWork = migrationTarget?.remoteResourceId
    const move: SyncLocalShelfMove = { space, source: fromSource, work: fromWork,
      target: toSource !== undefined && toWork !== undefined && syncShelfIdentity(toSource, toWork) ?
        { toSource, toWork } : undefined }
    // Record the replacement in the same transaction that removes the original.
    // An unsyncable destination must never turn a migration into a bare delete.
    moves = libraryStore.listSyncShelfMoves().filter((item: SyncLocalShelfMove): boolean =>
      item.source !== fromSource || item.work !== fromWork).concat(move)
  }
  removeShelfWorks(libraryStore, persistenceService, [comicId], moves)
  if (migrationTarget === undefined && fromSource !== undefined && fromWork !== undefined) {
    signalDeviceSyncLibrary([{ kind: 'remove-book', source: fromSource, work: fromWork }])
  }
  return true
}

export async function removeComicsAndPersistLibraryStore(
  libraryStore: LibraryStore,
  persistenceService: LibraryStorePersistenceService,
  comicIds: ComicId[]
): Promise<ComicId[]> {
  const removedIds: ComicId[] = []
  const syncEdits: SyncLibrarySignal[] = []
  comicIds.forEach((comicId: ComicId) => {
    if (removedIds.includes(comicId)) {
      return
    }
    const comic = libraryStore.getComicSummary(comicId)
    if (comic === undefined || !isRemovableShelfComic(comic)) return
    removedIds.push(comicId)
    if (comic.sourceKind === ComicSourceKind.PRIVATE_LIBRARY && comic.sourceRuntimeId !== undefined &&
      comic.remoteResourceId !== undefined) {
      syncEdits.push({ kind: 'remove-book', source: comic.sourceRuntimeId, work: comic.remoteResourceId })
    }
  })
  if (removedIds.length === 0) {
    return []
  }
  await removeShelfWorksAsync(libraryStore, persistenceService, removedIds)
  if (syncEdits.length > 0) signalDeviceSyncLibrary(syncEdits)
  return removedIds
}
