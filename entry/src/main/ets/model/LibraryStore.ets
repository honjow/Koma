import { util } from '@kit.ArkTS'
import {
  Chapter,
  ChapterId,
  findObservedChapter,
  Comic,
  ComicId,
  ComicSourceKind,
  CustomLibraryCategory,
  LibraryItem,
  ReadingProgress,
  LIBRARY_CATEGORY_NAME_MAX_LENGTH,
  isManualLibraryCategoryId,
  libraryCategoryNameKey,
  normalizeLibraryCategoryName,
  comicToLibraryItem,
  currentComicReadingProgress,
  needsStoredProgressLookup,
  readingProgressInPageOrder,
  normalizeCategoryIds,
  LIBRARY_UNCATEGORIZED_ID,
  withComicCategoryIds,
} from './ComicModels'
import { AppStrings } from '../i18n/AppStrings'
import { ReaderSessionStore, ResumeShelfScope } from './ReaderSessionStore'
import type { LibraryChapterUpdate, LibraryChapterUpdateRow } from './LibraryChapterUpdates'
import type { HistoryLocalPositions } from './HistoryLocalPositions'
import { LibrarySmartCategory, copyLibrarySmartCategory, validateLibrarySmartCategories } from './LibrarySmartCategory'
import { LibraryTitleOrder } from './LibraryTitleSort'
import { SyncLocalShelfMove } from '../deviceSync/DeviceSyncSignals'
import { MihonImportRecord, MihonImportWork } from './MihonBackupReader'

export type LibrarySortBy = 'lastRead' | 'added' | 'title' | 'source' | 'lastUpdate' | 'latestChapter' | 'unreadCount' | 'chapterCount'

/** Unknown times stay after known times in either direction. */
export function compareShelfTime(a: number | undefined, b: number | undefined, direction: LibrarySortDirection): number {
  if (a === undefined) return b === undefined ? 0 : 1
  if (b === undefined) return -1
  return (direction === 'asc' ? 1 : -1) * (a - b)
}
export type LibrarySortDirection = 'asc' | 'desc'

export function isLibrarySortBy(value: string | undefined): boolean {
  return value === 'lastRead' || value === 'added' || value === 'title' || value === 'source' ||
    value === 'lastUpdate' || value === 'latestChapter' || value === 'unreadCount' || value === 'chapterCount'
}

export function librarySortDirection(sortBy: LibrarySortBy, value?: string): LibrarySortDirection {
  if (value === 'asc' || value === 'desc') return value
  // Older preferences and category strategies had implicit directions.
  return sortBy === 'title' || sortBy === 'source' ? 'asc' : 'desc'
}
export type LibraryReadStateFilter = 'all' | 'unread' | 'reading' | 'completed'
export type LibraryCategoryFilter = 'all' | 'uncategorized' | string
export type LibraryCategoryDisplayCategoryId = 'all' | 'uncategorized' | string

export interface LibraryCategoryDisplayStrategy {
  categoryId: LibraryCategoryDisplayCategoryId
  sortBy: LibrarySortBy
  sortDirection?: LibrarySortDirection
  followsDefaultSort?: boolean
  readState: LibraryReadStateFilter
  updatedAt: number
}

export interface LibraryListOptions {
  sortBy?: LibrarySortBy
  sortDirection?: LibrarySortDirection
  chapterUpdateTimes?: Map<ComicId, number>
  sourceSortName?: (comic: Comic) => string
  filterSource?: ComicSourceKind[]
  filterReadState?: LibraryReadStateFilter
  filterCategoryId?: LibraryCategoryFilter
  readerSessionStore?: ReaderSessionStore
}

export interface LibraryShelfSourceFacet {
  sourceKind: ComicSourceKind
  remoteServerId?: string
  sourceRuntimeId?: string
  contentRating?: string
}

export interface LibraryWorkReference {
  id: ComicId
  sourceKind: ComicSourceKind
  remoteServerId?: string
  loaded?: Comic
}

export type PrepareShelfPositions = (ids: ComicId[]) => Promise<void>
export type LibraryCategorySnapshotReader = (id: LibraryCategoryFilter, known: Comic[],
  preparePositions?: PrepareShelfPositions) => Promise<Comic[]>

export interface LibraryWorkSummaryReader {
  work: (id: ComicId) => Comic | undefined
  works?: (ids: ComicId[]) => Comic[]
  workOrder?: (ids: ComicId[]) => ComicId[]
  workIds?: (ids: ComicId[], visible?: (categories: string[] | undefined) => boolean) => Set<ComicId>
  category: (id: LibraryCategoryFilter) => Comic[]
  categoryAsync?: LibraryCategorySnapshotReader
  kinds: (kinds: ComicSourceKind[]) => Comic[]
  source?: (sourceId: string) => Comic[]
  identity: (owner: string, work: string, remote: boolean) => Comic[]
  hasWorks: () => boolean
  categoryCounts?: () => Map<string, number>
  sourceFacets?: () => LibraryShelfSourceFacet[]
  chapterIdsBatch?: (comicIds: ComicId[]) => Map<ComicId, ChapterId[]>
}

export interface ChapterOrdinal {
  index: number
  chapterNumber?: number
}

export interface ResumeChapterPages {
  pageCount: number | undefined
  hasPages: boolean
  pageIds?: string[]
}

export interface LibraryCatalogReader {
  read: (comic: Comic, chapterId?: ChapterId) => Chapter[]
  ordinal: (comicId: ComicId, chapterId: ChapterId) => ChapterOrdinal | undefined
  title: (comicId: ComicId, chapterId?: ChapterId) => string | undefined
  updateTitles: (records: LibraryChapterUpdate[], local: Set<ComicId>) => Array<string | undefined>
  ids: (comicId: ComicId) => ChapterId[]
  summaries: (comic: Comic) => Chapter[]
  warm: (comic: Comic) => void
  resumePages: (comicId: ComicId, chapterId: ChapterId, needsIds: boolean) => ResumeChapterPages | undefined
  progress: (comic: Comic, position: ReadingProgress) => ReadingProgress | undefined
  presentChapters: (positions: ReadingProgress[]) => Set<ComicId>
}

export interface LibraryStore {
  listMihonImportWorks(): MihonImportWork[]
  prepareMihonImportWorks(readAsync: () => Promise<MihonImportWork[] | undefined>): Promise<boolean>
  getMihonImportWork(id: string): MihonImportWork | undefined
  readMihonImport(id: string): MihonImportRecord | undefined
  listMihonImports(): MihonImportRecord[]
  restoreMihonImportWorks(readWorks: (id?: string) => MihonImportWork[], readOriginals: (id?: string) => MihonImportRecord[]): void
  replaceMihonImports(records: MihonImportRecord[]): void
  updateMihonImports(records: MihonImportRecord[]): void
  updateMihonSourceMatches(records: MihonImportWork[]): void
  listSyncShelfMoves(): SyncLocalShelfMove[]
  replaceSyncShelfMoves(moves: SyncLocalShelfMove[]): void
  listSmartCategories(): LibrarySmartCategory[]
  replaceSmartCategories(categories: LibrarySmartCategory[], allowSavedNameCollisions?: boolean): void
  getComicSummary(comicId: ComicId, missingBooks?: Set<ComicId>): Comic | undefined
  loadWorkSummaries(ids: ComicId[], missingBooks?: Set<ComicId>): void
  matchingMembershipIds(ids: ComicId[], matches: (categories: string[] | undefined) => boolean): Set<ComicId>
  chapterUpdateRows(records: LibraryChapterUpdate[], visible: (comic: Comic) => boolean,
    live?: Map<Comic, Map<ChapterId, string>>, missingBooks?: Set<ComicId>): LibraryChapterUpdateRow[]
  resumeShelfScope(visible?: (categories: string[] | undefined) => boolean): ResumeShelfScope
  listComicSummaries(sortByTitle?: boolean): Comic[]
  listShelfSummaries(category: LibraryCategoryFilter): Comic[]
  isLocalFolderWorkMissing(comicId: ComicId): boolean
  setLocalFolderWorksMissing(comicIds: ComicId[], missing: boolean): void
  prepareShelfSummaries(category: LibraryCategoryFilter, isCurrent: () => boolean,
    preparePositions?: PrepareShelfPositions): Promise<void>
  listComicSummariesByKind(kinds: ComicSourceKind[]): Comic[]
  listWorkReferencesByKind(kinds: ComicSourceKind[],
    read: () => Promise<LibraryWorkReference[]>): Promise<LibraryWorkReference[]>
  listSourceComicSummaries(sourceId: string): Comic[]
  listCategoryUsageCounts(): Map<string, number>
  listSourceFacets(): LibraryShelfSourceFacet[]
  shelfProgress(comic: Comic, progress?: ReadingProgress): ReadingProgress | undefined
  deferWorkSummaries(category: LibraryCategoryFilter, source: LibraryWorkSummaryReader): void
  readComicChapter(comicId: ComicId, chapterId: ChapterId): Chapter | undefined
  trackerChapterNumber(comicId: ComicId, chapterId: ChapterId): number | undefined
  readResumeChapterPages(comic: Comic, chapterId: ChapterId, needsIds: boolean): ResumeChapterPages | undefined
  listComicChapterSummaries(comic: Comic): Chapter[]
  warmComicChapterSummaries(comicId: ComicId): void
  readComicChapterTitle(comicId: ComicId, chapterId?: ChapterId): string | undefined
  listComicChapterIds(comicId: ComicId): ChapterId[]
  listComicsChapterIds(comicIds: ComicId[]): Map<ComicId, ChapterId[]>
  deferCatalogs(reader: LibraryCatalogReader): void
  getComic(comicId: ComicId): Comic | undefined
  findByRemote(serverId: string, resourceId: string): Comic | undefined
  findSourceMangaSummary(sourceId: string, mangaId: string, sortByTitle?: boolean): Comic | undefined
  findBySourceManga(sourceId: string, mangaId: string, sortByTitle?: boolean): Comic | undefined
  hasComics(): boolean
  listComics(sortByTitle?: boolean): Comic[]
  listOrderedShelfSummaries(positions: Map<ComicId, ReadingProgress>, options: LibraryListOptions): Comic[]
  listLibraryItems(progressByComicId?: Map<ComicId, ReadingProgress>, options?: LibraryListOptions): LibraryItem[]
  listReadLibraryItems(progressByComicId: Map<ComicId, ReadingProgress>, missingBooks?: Set<ComicId>,
    local?: HistoryLocalPositions): LibraryItem[]
  prepareHistorySummaries(session: ReaderSessionStore, missingBooks: Set<ComicId>,
    readAsync: (ids: ComicId[]) => Promise<Comic[]>, isCurrent: () => boolean,
    local?: HistoryLocalPositions): Promise<void> | undefined
  addComic(comic: Comic): void
  upsertComic(comic: Comic): void
  removeComic(comicId: ComicId): void
  orderComics(comicIds: ComicId[]): void
  listCustomCategories(): CustomLibraryCategory[]
  replaceCustomCategories(categories: CustomLibraryCategory[]): void
  createCustomCategory(name: string, now?: number): CustomLibraryCategory
  prepareCustomCategory(name: string, now?: number): CustomLibraryCategory
  renameCustomCategory(categoryId: string, name: string, now?: number): CustomLibraryCategory
  setCustomCategoryPrivacy(categoryId: string, isPrivate: boolean, now?: number): boolean
  moveCustomCategory(categoryId: string, destinationId: string, now?: number): boolean
  moveSmartCategory(categoryId: string, destinationId: string, now?: number): boolean
  deleteCustomCategory(categoryId: string, memberIds?: string[]): boolean
  listCategoryDisplayStrategies(): LibraryCategoryDisplayStrategy[]
  getCategoryDisplayStrategy(categoryId: LibraryCategoryDisplayCategoryId): LibraryCategoryDisplayStrategy | undefined
  replaceCategoryDisplayStrategies(strategies: LibraryCategoryDisplayStrategy[]): void
  setCategoryDisplayStrategy(strategy: LibraryCategoryDisplayStrategy): LibraryCategoryDisplayStrategy
  clear(): void
  restoreJson(payload: string): void
}

export interface LibraryContents {
  comics: Comic[]
  customCategories: CustomLibraryCategory[]
  smartCategories: LibrarySmartCategory[]
  displayStrategies: LibraryCategoryDisplayStrategy[]
  shelfMoves: SyncLocalShelfMove[]
  mihonImports: MihonImportRecord[]
}

export function libraryContents(source: LibraryStore): LibraryContents {
  return { comics: source.listComics(false), customCategories: source.listCustomCategories(),
    smartCategories: source.listSmartCategories(), displayStrategies: source.listCategoryDisplayStrategies(),
    shelfMoves: source.listSyncShelfMoves(), mihonImports: source.listMihonImports() }
}

/** Publish the collections prepared by the library transaction. */
export function replaceLibraryContents(target: LibraryStore, source: LibraryContents): void {
  target.clear()
  target.replaceCustomCategories(source.customCategories)
  target.replaceSmartCategories(source.smartCategories, true)
  target.replaceCategoryDisplayStrategies(source.displayStrategies)
  source.comics.forEach((comic: Comic): void => { target.upsertComic(comic) })
  target.replaceSyncShelfMoves(source.shelfMoves)
  target.replaceMihonImports(source.mihonImports)
}

interface RestoredMihonImports {
  works?: MihonImportWork[]
  loadingWorks?: Promise<void>
  readWorks: (id?: string) => MihonImportWork[]
  readOriginals: (id?: string) => MihonImportRecord[]
}

export class InMemoryLibraryStore implements LibraryStore {
  private mihonImports: MihonImportRecord[] = []
  private changedMihonImports: Map<string, MihonImportRecord> = new Map<string, MihonImportRecord>()
  private restoredMihonImports?: RestoredMihonImports
  private smartCategories: LibrarySmartCategory[] = []
  private syncShelfMoves: SyncLocalShelfMove[] = []

  listMihonImportWorks(): MihonImportWork[] {
    const restored = this.restoredMihonImports
    return restored === undefined ? this.mihonImports.slice() : this.restoredImportWorks(restored).slice()
  }

  async prepareMihonImportWorks(readAsync: () => Promise<MihonImportWork[] | undefined>): Promise<boolean> {
    let restored = this.restoredMihonImports
    while (restored !== undefined && restored.works === undefined) {
      const snapshot = restored
      // Background matching must not hydrate the whole work index in a frame
      // callback. A foreground read or import may have populated it meanwhile.
      const ownsRead = snapshot.loadingWorks === undefined
      if (ownsRead) {
        snapshot.loadingWorks = readAsync().then((works: MihonImportWork[] | undefined): void => {
          if (works !== undefined && this.restoredMihonImports === snapshot && snapshot.works === undefined) {
            snapshot.works = works
          }
        }).finally((): void => { snapshot.loadingWorks = undefined })
      }
      await snapshot.loadingWorks
      restored = this.restoredMihonImports
      // A no-change direct match may omit the index. Only its own caller
      // can use that result. Other waiters must still get their required data.
      if (ownsRead && restored === snapshot && restored.works === undefined) return false
    }
    return true
  }

  getMihonImportWork(id: string): MihonImportWork | undefined {
    const restored = this.restoredMihonImports
    if (restored === undefined) return this.mihonImports.find(row => row.id === id)
    // A book opened before automatic matching has loaded the index needs
    // only its own metadata.
    return restored.works === undefined ? restored.readWorks(id)[0] : restored.works.find(row => row.id === id)
  }

  readMihonImport(id: string): MihonImportRecord | undefined {
    return this.changedMihonImports.get(id) ?? (this.restoredMihonImports === undefined ? this.mihonImports.find(row => row.id === id) :
      this.restoredMihonImports.readOriginals(id)[0])
  }

  listMihonImports(): MihonImportRecord[] {
    const records = new Map<string, MihonImportRecord>((this.restoredMihonImports?.readOriginals() ?? this.mihonImports)
      .map((record: MihonImportRecord): [string, MihonImportRecord] => [record.id, record]))
    this.changedMihonImports.forEach((record: MihonImportRecord, id: string): void => { records.set(id, record) })
    return Array.from(records.values())
  }

  restoreMihonImportWorks(readWorks: (id?: string) => MihonImportWork[], readOriginals: (id?: string) => MihonImportRecord[]): void {
    this.mihonImports = []
    this.changedMihonImports.clear()
    this.restoredMihonImports = { readWorks, readOriginals }
  }

  private restoredImportWorks(restored: RestoredMihonImports): MihonImportWork[] {
    if (restored.works === undefined) restored.works = restored.readWorks()
    return restored.works
  }

  replaceMihonImports(records: MihonImportRecord[]): void {
    this.restoredMihonImports = undefined
    this.changedMihonImports.clear()
    this.mihonImports = records.slice()
  }

  updateMihonImports(records: MihonImportRecord[]): void {
    if (records.length === 0) return
    if (this.restoredMihonImports !== undefined) {
      const restored = this.restoredMihonImports
      const works = new Map<string, MihonImportWork>(this.restoredImportWorks(restored)
        .map((record: MihonImportWork): [string, MihonImportWork] => [record.id, record]))
      for (const record of records) {
        this.changedMihonImports.set(record.id, record)
        works.set(record.id, record)
      }
      restored.works = Array.from(works.values())
      return
    }
    const updates = new Map<string, MihonImportRecord>(this.mihonImports.map((record): [string, MihonImportRecord] =>
      [record.id, record]))
    for (const record of records) updates.set(record.id, record)
    this.mihonImports = Array.from(updates.values())
  }

  updateMihonSourceMatches(records: MihonImportWork[]): void {
    const updates = new Map<string, MihonImportWork>(records.map((record): [string, MihonImportWork] =>
      [record.id, record]))
    if (this.restoredMihonImports !== undefined) {
      const restored = this.restoredMihonImports
      restored.works = this.restoredImportWorks(restored).map(row => updates.get(row.id) ?? row)
      return
    }
    this.mihonImports = this.mihonImports.map((record: MihonImportRecord): MihonImportRecord => {
      const update = updates.get(record.id)
      return update === undefined ? record : { id: record.id, sourceName: record.sourceName, work: record.work,
        categoryIds: record.categoryIds, matchedSourceId: update.matchedSourceId, targetComicId: update.targetComicId,
        linkedWork: update.linkedWork }
    })
  }

  listSyncShelfMoves(): SyncLocalShelfMove[] { return this.syncShelfMoves.slice() }

  replaceSyncShelfMoves(moves: SyncLocalShelfMove[]): void { this.syncShelfMoves = moves.slice() }

  listSmartCategories(): LibrarySmartCategory[] {
    return this.smartCategories.map(copyLibrarySmartCategory).sort((a: LibrarySmartCategory, b: LibrarySmartCategory): number =>
      a.sortOrder - b.sortOrder || a.createdAt - b.createdAt)
  }

  replaceSmartCategories(categories: LibrarySmartCategory[], allowSavedNameCollisions: boolean = false): void {
    const next = validateLibrarySmartCategories(categories,
      this.listCustomCategories().map((category: CustomLibraryCategory): string => category.name), allowSavedNameCollisions)
    const retainedIds = new Set<string>(next.map((category: LibrarySmartCategory): string => category.id))
    this.smartCategories.forEach((category: LibrarySmartCategory): void => {
      if (!retainedIds.has(category.id)) this.categoryDisplayStrategies.delete(category.id)
    })
    this.smartCategories = next
  }
  private comics: Map<ComicId, Comic> = new Map<ComicId, Comic>()
  private workSummaries?: LibraryWorkSummaryReader
  private readonly loadedShelfCategories = new Set<LibraryCategoryFilter>()
  private readonly removedSummaries = new Set<ComicId>()
  private additionsSinceRestore?: Set<ComicId>
  private verifiedPositionCounts?: WeakMap<Set<ComicId>, number>
  private readonly missingLocalFolderWorks = new Set<ComicId>()
  private catalog?: LibraryCatalogReader
  private readonly trackerChapterSlots = new WeakMap<Chapter[], number>()
  private customCategories: Map<string, CustomLibraryCategory> = new Map<string, CustomLibraryCategory>()
  private categoryDisplayStrategies: Map<string, LibraryCategoryDisplayStrategy> = new Map<string, LibraryCategoryDisplayStrategy>()

  getComic(comicId: ComicId): Comic | undefined {
    const comic = this.getComicSummary(comicId)
    if (comic?.chapterCatalogDeferred === true && this.catalog !== undefined) {
      comic.chapters = this.catalog.read(comic)
      comic.chapterCatalogDeferred = undefined
    }
    return comic
  }

  getComicSummary(comicId: ComicId, missingBooks?: Set<ComicId>): Comic | undefined {
    const current = this.comics.get(comicId)
    // Only the requesting list may remember a complete lookup's misses.
    // A newly added or edited comic still wins before its next publication.
    if (current !== undefined || this.removedSummaries.has(comicId) || missingBooks?.has(comicId)) return current
    const stored = this.workSummaries?.work(comicId)
    if (stored !== undefined) this.comics.set(comicId, stored)
    return stored
  }

  /** A report may reference the whole shelf even when only one category
   * has been loaded. Check live memberships first and fetch only missing IDs.
   * @throws 未查到分类时不能把身份未知的作品当作公开作品。 */
  matchingMembershipIds(ids: ComicId[], matches: (categories: string[] | undefined) => boolean): Set<ComicId> {
    const selected = new Set<ComicId>()
    const missing: ComicId[] = []
    const read = this.workSummaries?.workIds
    for (const id of new Set(ids)) {
      if (this.removedSummaries.has(id)) continue
      const comic = read === undefined ? this.getComicSummary(id) : this.comics.get(id)
      if (comic === undefined) missing.push(id)
      else if (matches(comic.categoryIds)) selected.add(id)
    }
    if (read !== undefined) {
      for (let start = 0; start < missing.length; start += 200) {
        for (const id of read(missing.slice(start, start + 200), matches)) selected.add(id)
      }
    }
    return selected
  }

  private acceptSummaries(ids: ComicId[], works: Comic[], missingBooks?: Set<ComicId>): void {
    const fetched = new Map<ComicId, Comic>()
    for (const comic of works) fetched.set(comic.id, comic)
    // Keep the original lookup order. An in-flight read cannot resurrect a
    // removed comic or overwrite changes made since the snapshot started.
    for (const id of ids) {
      if (this.comics.has(id) || this.removedSummaries.has(id)) continue
      const comic = fetched.get(id)
      if (comic !== undefined) this.comics.set(id, comic)
      else missingBooks?.add(id)
    }
  }

  /** @throws 后台读取失败时不记住未完成的查询结果。 */
  prepareHistorySummaries(session: ReaderSessionStore, missingBooks: Set<ComicId>,
    readAsync: (ids: ComicId[]) => Promise<Comic[]>, isCurrent: () => boolean,
    local?: HistoryLocalPositions): Promise<void> | undefined {
    const source = this.workSummaries
    if (source?.works === undefined && (local === undefined || this.catalog === undefined)) return undefined
    const positions = session.listProgress()
    const prepareLocal = (): Promise<void> | undefined => this.catalog === undefined ? undefined :
      local?.prepare(positions, this.comics)
    if (source?.works === undefined) return prepareLocal()
    const ids: ComicId[] = []
    for (const row of positions) {
      if (!this.comics.has(row.comicId) && !this.removedSummaries.has(row.comicId) &&
        !missingBooks.has(row.comicId)) ids.push(row.comicId)
    }
    if (ids.length === 0) return prepareLocal()
    return readAsync(ids).then((works: Comic[]): Promise<void> | undefined => {
      if (this.workSummaries !== source || !isCurrent()) return undefined
      this.acceptSummaries(ids, works, missingBooks)
      return prepareLocal()
    })
  }

  /** @throws 查询失败时不得把未知作品当作已移出书架。 */
  loadWorkSummaries(ids: ComicId[], missingBooks?: Set<ComicId>): void {
    const reader = this.workSummaries?.works
    if (reader === undefined) return
    const missing = ids.filter((id: ComicId): boolean =>
      !this.comics.has(id) && !this.removedSummaries.has(id) && !missingBooks?.has(id))
    if (missing.length > 0) this.acceptSummaries(missing, reader(missing), missingBooks)
  }

  /** @throws 书目查询失败时不返回部分结果。 */
  private summariesById(ids: ComicId[], visible?: (comic: Comic) => boolean,
    missingBooks?: Set<ComicId>): Map<ComicId, Comic> {
    this.loadWorkSummaries(ids, missingBooks)
    const reader = this.workSummaries?.works
    const summaries = new Map<ComicId, Comic>()
    for (const id of ids) {
      const comic = reader === undefined ? this.getComicSummary(id) : this.comics.get(id)
      if (comic !== undefined && (visible === undefined || visible(comic))) summaries.set(id, comic)
    }
    return summaries
  }

  /** A discovery is a reference to the current title. Keep live catalogs
   * authoritative and leave page loading to opening or downloading the book.
   * @throws 书目或章节读取失败时不缓存残缺列表。 */
  chapterUpdateRows(records: LibraryChapterUpdate[], visible: (comic: Comic) => boolean,
    live: Map<Comic, Map<ChapterId, string>> = new Map<Comic, Map<ChapterId, string>>(),
    missingBooks?: Set<ComicId>): LibraryChapterUpdateRow[] {
    const ids = Array.from(new Set(records.map((record: LibraryChapterUpdate): ComicId => record.comicId)))
    const comics = this.summariesById(ids, visible, missingBooks)
    const local = new Set<ComicId>()
    const deferred: LibraryChapterUpdate[] = []
    const catalog = this.catalog
    for (const record of records) {
      const comic = comics.get(record.comicId)
      if (comic === undefined) continue
      if (comic.chapterCatalogDeferred && catalog !== undefined) {
        deferred.push(record)
        if (comic.sourceKind === ComicSourceKind.LOCAL_ARCHIVE || comic.sourceKind === ComicSourceKind.LOCAL_FOLDER) {
          local.add(comic.id)
        }
      } else if (!live.has(comic)) {
        const titles = new Map<ChapterId, string>()
        for (const chapter of comic.chapters) titles.set(chapter.id, chapter.title)
        live.set(comic, titles)
      }
    }
    const titles = deferred.length > 0 ? catalog?.updateTitles(deferred, local) : undefined
    let next = 0
    const rows: LibraryChapterUpdateRow[] = []
    for (const record of records) {
      const comic = comics.get(record.comicId)
      if (comic === undefined) continue
      const map = comic.chapterCatalogDeferred && catalog !== undefined ? undefined : live.get(comic)
      const title = map === undefined ? titles?.[next++] : map.get(record.chapterId)
      if (title !== undefined) rows.push({ comic, comicId: record.comicId, chapterId: record.chapterId,
        chapterTitle: title, discoveredAt: record.discoveredAt })
    }
    return rows
  }

  deferWorkSummaries(category: LibraryCategoryFilter, source: LibraryWorkSummaryReader): void {
    // Even 'all' is backed by the restored shelf. Later additions can already
    // have a saved reading position before the new shelf row has been written.
    this.additionsSinceRestore = source.workIds === undefined ? undefined : new Set<ComicId>()
    if (category === 'all') return
    this.workSummaries = source
    this.loadedShelfCategories.add(category)
  }

  // A detached in-memory shelf cannot use the persisted membership filter.
  resumeShelfScope(visible?: (categories: string[] | undefined) => boolean): ResumeShelfScope {
    const additions = this.additionsSinceRestore
    const read = this.workSummaries?.workIds
    return {
      additions: additions === undefined ? undefined : Array.from(additions),
      isLoaded: (id: ComicId): boolean => this.comics.has(id),
      allPositionsKnown: (queried: Set<ComicId>, growing: boolean = false): boolean => {
        if (this.workSummaries !== undefined || this.comics.size > queried.size) return false
        // Reuse a full membership check only while both sets can only grow.
        // Removals invalidate it even if a subsequent insert restores the count.
        if (growing && this.verifiedPositionCounts?.get(queried) === this.comics.size) return true
        for (const id of this.comics.keys()) {
          if (!queried.has(id)) return false
        }
        if (growing) {
          if (this.verifiedPositionCounts === undefined) this.verifiedPositionCounts = new WeakMap<Set<ComicId>, number>()
          this.verifiedPositionCounts.set(queried, this.comics.size)
        }
        return true
      },
      filterStored: visible !== undefined,
      select: read === undefined && visible === undefined ? undefined : (ids: ComicId[]): Set<ComicId> => {
        const unknown: ComicId[] = []
        const selected = new Set<ComicId>()
        for (const id of ids) {
          if (this.removedSummaries.has(id) || this.missingLocalFolderWorks.has(id)) continue
          const live = this.comics.get(id)
          if (live === undefined) unknown.push(id)
          else if (visible === undefined || visible(live.categoryIds)) selected.add(id)
        }
        if (unknown.length > 0) {
          const stored = read?.(unknown, visible) ?? unknown
          for (const id of stored) selected.add(id)
        }
        return selected
      },
    }
  }

  private loadShelfWorks(category: LibraryCategoryFilter): void {
    const reader = this.workSummaries
    if (reader === undefined || this.loadedShelfCategories.has(category)) return
    this.acceptShelfWorks(category, reader.category(category))
  }

  async prepareShelfSummaries(category: LibraryCategoryFilter, isCurrent: () => boolean,
    preparePositions?: PrepareShelfPositions): Promise<void> {
    const reader = this.workSummaries
    if (reader === undefined || this.loadedShelfCategories.has(category)) return
    if (reader.categoryAsync === undefined) {
      this.loadShelfWorks(category)
      return
    }
    // All must preserve database order, but acceptShelfWorks always prefers
    // a live object. Reuse those objects instead of importing them a second time.
    const rows = await reader.categoryAsync(category, category === 'all' ? this.listKnownComicSummaries() : [],
      preparePositions)
    if (isCurrent() && this.workSummaries === reader && !this.loadedShelfCategories.has(category)) {
      this.acceptShelfWorks(category, rows)
    }
  }

  private acceptShelfWorks(category: LibraryCategoryFilter, rows: Comic[]): void {
    if (category === 'all') {
      const ordered = new Map<ComicId, Comic>()
      for (const row of rows) {
        if (!this.removedSummaries.has(row.id)) ordered.set(row.id, this.comics.get(row.id) ?? row)
      }
      this.comics.forEach((comic: Comic, id: ComicId): void => {
        if (!ordered.has(id)) ordered.set(id, comic)
      })
      this.comics = ordered
      this.workSummaries = undefined
      this.loadedShelfCategories.clear()
      this.removedSummaries.clear()
      return
    }
    for (const row of rows) {
      if (!this.comics.has(row.id) && !this.removedSummaries.has(row.id)) this.comics.set(row.id, row)
    }
    this.loadedShelfCategories.add(category)
  }

  private listKnownComicSummaries(): Comic[] {
    return Array.from(this.comics.values())
  }

  listShelfSummaries(category: LibraryCategoryFilter): Comic[] {
    this.loadShelfWorks(category)
    const rows = this.listKnownComicSummaries().filter((comic: Comic): boolean => !this.isLocalFolderWorkMissing(comic.id))
    if (category === 'all') return rows
    return rows.filter((comic: Comic): boolean => category === LIBRARY_UNCATEGORIZED_ID ?
      normalizeCategoryIds(comic.categoryIds).length === 0 : normalizeCategoryIds(comic.categoryIds).includes(category))
  }

  isLocalFolderWorkMissing(comicId: ComicId): boolean {
    return this.missingLocalFolderWorks.has(comicId)
  }

  setLocalFolderWorksMissing(comicIds: ComicId[], missing: boolean): void {
    for (const id of comicIds) {
      if (missing) this.missingLocalFolderWorks.add(id)
      else this.missingLocalFolderWorks.delete(id)
    }
  }

  listComicSummariesByKind(kinds: ComicSourceKind[]): Comic[] {
    const rows = this.workSummaries?.kinds(kinds) ?? []
    for (const row of rows) {
      if (!this.comics.has(row.id) && !this.removedSummaries.has(row.id)) this.comics.set(row.id, row)
    }
    return this.listKnownComicSummaries().filter((comic: Comic): boolean => kinds.includes(comic.sourceKind))
  }

  /** Preserve the live shelf's order and edits without materializing missing
   * categories or their catalogs for a foreground progress check.
   * @throws 储存层无法提供完整作品列表时不发布部分结果。 */
  async listWorkReferencesByKind(kinds: ComicSourceKind[],
    read: () => Promise<LibraryWorkReference[]>): Promise<LibraryWorkReference[]> {
    const source = this.workSummaries
    const stored = source === undefined ? [] : await read()
    if (this.workSummaries !== source && this.workSummaries !== undefined) throw new Error('shelf_replaced')
    const result: LibraryWorkReference[] = []
    this.comics.forEach((comic: Comic): void => {
      if (!kinds.includes(comic.sourceKind)) return
      result.push({ id: comic.id, sourceKind: comic.sourceKind, remoteServerId: comic.remoteServerId,
        loaded: comic.chapterCatalogDeferred === true ? undefined : comic })
    })
    if (this.workSummaries !== undefined) {
      for (const row of stored) {
        if (!this.comics.has(row.id) && !this.removedSummaries.has(row.id) && kinds.includes(row.sourceKind)) {
          result.push(row)
        }
      }
    }
    return result
  }

  listSourceComicSummaries(sourceId: string): Comic[] {
    if (this.workSummaries !== undefined) {
      if (this.workSummaries.source !== undefined) {
        const rows = this.workSummaries.source(sourceId)
        for (const row of rows) {
          if (!this.comics.has(row.id) && !this.removedSummaries.has(row.id)) this.comics.set(row.id, row)
        }
      } else {
        this.loadShelfWorks('all')
      }
    }
    return this.listKnownComicSummaries().filter((comic: Comic): boolean => comic.sourceRuntimeId === sourceId)
  }

  listCategoryUsageCounts(): Map<string, number> {
    const rdbCounts = this.workSummaries?.categoryCounts?.()
    if (rdbCounts !== undefined) return rdbCounts
    const counts = new Map<string, number>()
    this.listComicSummaries(false).forEach((comic: Comic): void => {
      if (comic.categoryIds === undefined || this.isLocalFolderWorkMissing(comic.id)) return
      new Set<string>(comic.categoryIds).forEach((categoryId: string): void => {
        counts.set(categoryId, (counts.get(categoryId) ?? 0) + 1)
      })
    })
    return counts
  }

  listSourceFacets(): LibraryShelfSourceFacet[] {
    const rdbFacets = this.workSummaries?.sourceFacets?.()
    if (rdbFacets !== undefined) return rdbFacets
    const facets: LibraryShelfSourceFacet[] = []
    this.listComicSummaries(false).forEach((comic: Comic): void => {
      facets.push({
        sourceKind: comic.sourceKind,
        remoteServerId: comic.remoteServerId,
        sourceRuntimeId: comic.sourceRuntimeId,
        contentRating: comic.sourceMetadata?.contentRating,
      })
    })
    return facets
  }

  readComicChapter(comicId: ComicId, chapterId: ChapterId): Chapter | undefined {
    const comic = this.getComicSummary(comicId)
    if (comic === undefined) return undefined
    if (comic.chapterCatalogDeferred === true) return this.catalog?.read(comic, chapterId)[0]
    return comic.chapters.find((chapter: Chapter): boolean => chapter.id === chapterId)
  }

  // A reading observation needs only the first matching chapter's ordinal.
  // Only local files can use the original index when the publisher gave no number.
  trackerChapterNumber(comicId: ComicId, chapterId: ChapterId): number | undefined {
    const comic = this.getComicSummary(comicId)
    if (comic === undefined) return undefined
    const chapter = comic.chapterCatalogDeferred === true && this.catalog !== undefined
      ? this.catalog.ordinal(comicId, chapterId)
      : findObservedChapter(comic.chapters, chapterId, this.trackerChapterSlots, (row: Chapter): ChapterId => row.id)
    if (chapter === undefined || chapter.chapterNumber !== undefined) return chapter?.chapterNumber
    const local = comic.sourceKind === ComicSourceKind.LOCAL_FOLDER || comic.sourceKind === ComicSourceKind.LOCAL_ARCHIVE
    return local ? chapter.index + 1 : undefined
  }

  readResumeChapterPages(comic: Comic, chapterId: ChapterId, needsIds: boolean): ResumeChapterPages | undefined {
    if (comic.chapterCatalogDeferred === true && this.catalog !== undefined) {
      return this.catalog.resumePages(comic.id, chapterId, needsIds)
    }
    const chapter = this.readComicChapter(comic.id, chapterId)
    if (chapter === undefined) return undefined
    return {
      pageCount: chapter.pageCount,
      hasPages: chapter.pages.length > 0,
      pageIds: needsIds ? chapter.pages.map(page => page.id) : undefined,
    }
  }

  /** Detail only needs chapter attributes. Leave page hydration to readers
   * and operations that actually consume or persist the full catalog. */
  listComicChapterSummaries(comic: Comic): Chapter[] {
    if (comic.chapterCatalogDeferred !== true) return comic.chapters
    return this.catalog?.summaries(comic) ?? this.getComic(comic.id)?.chapters ?? []
  }

  warmComicChapterSummaries(comicId: ComicId): void {
    if (this.catalog === undefined) return
    const comic = this.getComicSummary(comicId)
    if (comic?.chapterCatalogDeferred === true) this.catalog.warm(comic)
  }

  readComicChapterTitle(comicId: ComicId, chapterId?: ChapterId): string | undefined {
    const comic = this.getComicSummary(comicId)
    if (comic === undefined) return undefined
    if (comic.chapterCatalogDeferred === true) return this.catalog?.title(comicId, chapterId)
    return chapterId === undefined ? comic.chapters[0]?.title : this.readComicChapter(comicId, chapterId)?.title
  }

  listComicChapterIds(comicId: ComicId): ChapterId[] {
    const comic = this.getComicSummary(comicId)
    if (comic === undefined) return []
    if (comic.chapterCatalogDeferred === true && this.catalog !== undefined) return this.catalog.ids(comicId)
    return comic.chapters.map((chapter: Chapter): ChapterId => chapter.id)
  }

  listComicsChapterIds(comicIds: ComicId[]): Map<ComicId, ChapterId[]> {
    const result = new Map<ComicId, ChapterId[]>()
    if (comicIds.length === 0) return result
    const deferredIds: ComicId[] = []
    for (const id of new Set<ComicId>(comicIds)) {
      const comic = this.getComicSummary(id)
      if (comic === undefined) continue
      if (comic.chapterCatalogDeferred === true) {
        deferredIds.push(id)
      } else {
        result.set(id, comic.chapters.map((chapter: Chapter): ChapterId => chapter.id))
      }
    }
    if (deferredIds.length === 0) return result
    const batchReader = this.workSummaries?.chapterIdsBatch
    if (batchReader !== undefined) {
      const fetched = batchReader(deferredIds)
      for (const id of deferredIds) result.set(id, fetched.get(id) ?? [])
      return result
    }
    for (const id of deferredIds) result.set(id, this.catalog?.ids(id) ?? [])
    return result
  }

  shelfProgress(comic: Comic, progress?: ReadingProgress): ReadingProgress | undefined {
    if (progress === undefined || !needsStoredProgressLookup(comic)) {
      return currentComicReadingProgress(comic, progress)
    }
    if (this.catalog !== undefined) return this.catalog.progress(comic, progress)
    return currentComicReadingProgress(comic, progress, [])
  }

  /** A summary never replaces a stored catalog. Existing detail and full
   * snapshot consumers use getComic/listComics, which resolve the rows. */
  deferCatalogs(reader: LibraryCatalogReader): void {
    this.catalog = reader
    for (const comic of this.comics.values()) comic.chapterCatalogDeferred = true
  }

  findByRemote(serverId: string, resourceId: string): Comic | undefined {
    const found = this.identityCandidates(serverId, resourceId, true).find((comic: Comic): boolean => {
      return comic.remoteServerId === serverId && comic.remoteResourceId === resourceId
    })
    return found === undefined ? undefined : this.getComic(found.id)
  }

  findBySourceManga(sourceId: string, mangaId: string, sortByTitle: boolean = true): Comic | undefined {
    const found = this.findSourceMangaSummary(sourceId, mangaId, sortByTitle)
    return found === undefined ? undefined : this.getComic(found.id)
  }

  // Title, visibility and route identity need the same legacy duplicate
  // choice as the reader, without expanding every page of the chosen work.
  findSourceMangaSummary(sourceId: string, mangaId: string, sortByTitle: boolean = true): Comic | undefined {
    let found: Comic | undefined
    for (const comic of this.identityCandidates(sourceId, mangaId, false)) {
      if (comic.sourceRuntimeId !== sourceId || comic.remoteResourceId !== mangaId) continue
      if (!sortByTitle) return comic
      // Preserve the old title-sorted choice for duplicate legacy records.
      // New editions do not need to sort the entire shelf to detect a miss.
      if (found === undefined || this.compareTitles(comic, found) < 0) found = comic
    }
    return found
  }

  private identityCandidates(owner: string, work: string, remote: boolean): Comic[] {
    const reader = this.workSummaries
    if (reader === undefined) return this.listKnownComicSummaries()
    const persisted = reader.identity(owner, work, remote)
    const candidates = new Map<ComicId, Comic>()
    for (const row of persisted) {
      if (this.removedSummaries.has(row.id)) continue
      const current = this.comics.get(row.id) ?? row
      this.comics.set(row.id, current)
      candidates.set(row.id, current)
    }
    for (const row of this.comics.values()) {
      const identity = remote ? row.remoteServerId : row.sourceRuntimeId
      if (identity === owner && row.remoteResourceId === work && !candidates.has(row.id)) candidates.set(row.id, row)
    }
    return Array.from(candidates.values())
  }

  private compareTitles(a: Comic, b: Comic): number {
    return a.sortTitle.localeCompare(b.sortTitle) || a.createdAt - b.createdAt
  }

  hasComics(): boolean {
    return this.comics.size > 0 || this.workSummaries?.hasWorks() === true
  }

  listComics(sortByTitle: boolean = true): Comic[] {
    return this.listComicSummaries(sortByTitle).map((comic: Comic): Comic => this.getComic(comic.id) as Comic)
  }

  listComicSummaries(sortByTitle: boolean = true): Comic[] {
    this.loadShelfWorks('all')
    const comics = this.listKnownComicSummaries()
    // Search takes a shallow snapshot and orders matches in its worker.
    // Backup and maintenance keep their established traversal order.
    if (!sortByTitle) return comics
    return comics.sort((a: Comic, b: Comic): number => this.compareTitles(a, b))
  }

  // A shelf already owns the Comic summaries. Sorting through LibraryItem would
  // resolve covers, copy progress and look up every work again just to recover its ID.
  listOrderedShelfSummaries(positions: Map<ComicId, ReadingProgress>, options: LibraryListOptions): Comic[] {
    return this.orderedShelfWorks(positions, options)
  }

  listLibraryItems(progressByComicId?: Map<ComicId, ReadingProgress>, options?: LibraryListOptions): LibraryItem[] {
    const resolved = new Map<ComicId, ReadingProgress>()
    return this.orderedShelfWorks(progressByComicId, options, resolved)
      .map((comic: Comic): LibraryItem => comicToLibraryItem(comic, resolved.get(comic.id)))
  }

  private orderedShelfWorks(positions?: Map<ComicId, ReadingProgress>, options?: LibraryListOptions,
    resolved?: Map<ComicId, ReadingProgress>): Comic[] {
    const sourceFilters = options?.filterSource
    const readState = options?.filterReadState ?? 'all'
    const sortBy = options?.sortBy ?? 'lastRead'
    const direction = librarySortDirection(sortBy, options?.sortDirection)
    const sourceNames = new Map<ComicId, string>()
    const values = new Map<ComicId, number | undefined>()
    const rows: Comic[] = []
    const checkChapters: ReadingProgress[] = []
    const needsExactProgress = resolved !== undefined || (readState !== 'all' && options?.readerSessionStore === undefined)
    for (const comic of this.listShelfSummaries(options?.filterCategoryId ?? 'all')) {
      if (sourceFilters !== undefined && !sourceFilters.includes(comic.sourceKind)) continue
      const saved = positions?.get(comic.id)
      // A rescan can remove a local chapter. Only its existence affects
      // last-read ordering. Page reordering never changes updatedAt.
      let progress = saved
      if (saved !== undefined && (needsExactProgress || (sortBy === 'lastRead' && comic.localImportOrigin !== undefined))) {
        if (!needsExactProgress && this.catalog !== undefined && comic.chapterCatalogDeferred && saved.comicId === comic.id) {
          checkChapters.push(saved)
        } else {
          progress = this.shelfProgress(comic, saved)
        }
      }
      if (readState !== 'all') {
        const state = options?.readerSessionStore?.comicReadingState(comic) ??
          (progress === undefined ? 'unread' : progress.completed ? 'completed' : 'reading')
        if (state !== readState) continue
      }
      if (progress !== undefined) resolved?.set(comic.id, progress)
      rows.push(comic)
      if (sortBy === 'title') continue
      if (sortBy === 'source') {
        sourceNames.set(comic.id, options?.sourceSortName?.(comic) ?? comic.sourceKind)
        continue
      }
      let value: number | undefined
      if (sortBy === 'added') value = comic.createdAt
      else if (sortBy === 'lastRead') value = progress?.updatedAt
      else if (sortBy === 'lastUpdate') value = options?.chapterUpdateTimes?.get(comic.id)
      else if (sortBy === 'chapterCount') value = comic.chapterCount
      else if (sortBy === 'unreadCount') value = options?.readerSessionStore?.unreadChapterCount(comic)
      else if (sortBy === 'latestChapter') {
        if (options?.readerSessionStore !== undefined) value = options.readerSessionStore.latestCatalogDate(comic)
        else {
          for (const chapter of comic.chapters) {
            const date = chapter.dateUpload
            if (date !== undefined && Number.isFinite(date) && date > (value ?? 0)) value = date
          }
        }
      }
      values.set(comic.id, value)
    }
    if (checkChapters.length > 0 && this.catalog !== undefined) {
      try {
        const present = this.catalog.presentChapters(checkChapters)
        for (const saved of checkChapters) {
          if (!present.has(saved.comicId)) values.delete(saved.comicId)
        }
      } catch (_error) {
        // An incomplete batch cannot turn a valid position into an unread book.
        for (const saved of checkChapters) {
          const comic = this.comics.get(saved.comicId)
          if (comic !== undefined) values.set(saved.comicId, this.shelfProgress(comic, saved)?.updatedAt)
        }
      }
    }
    if (sortBy === 'title') {
      const titles = new LibraryTitleOrder()
      return rows.sort((a: Comic, b: Comic): number => titles.compare(a, b, direction === 'desc'))
    }
    if (sortBy === 'source') {
      const multiplier = direction === 'asc' ? 1 : -1
      return rows.sort((a: Comic, b: Comic): number => {
        const comparison = (sourceNames.get(a.id) ?? a.sourceKind).localeCompare(sourceNames.get(b.id) ?? b.sourceKind)
        return multiplier * comparison || this.compareTitles(a, b)
      })
    }
    return rows.sort((a: Comic, b: Comic): number =>
      compareShelfTime(values.get(a.id), values.get(b.id), direction) || b.createdAt - a.createdAt || this.compareTitles(a, b))
  }

  /** @throws 书架摘要或排序查询失败时不发布部分历史。 */
  listReadLibraryItems(progressByComicId: Map<ComicId, ReadingProgress>, missingBooks?: Set<ComicId>,
    local?: HistoryLocalPositions): LibraryItem[] {
    if (progressByComicId.size === 0) return []
    // Opening history from a category must not hydrate the whole shelf.
    // Live additions, removals and edits take priority over the stored rows.
    if (this.workSummaries?.works === undefined) this.loadShelfWorks('all')
    const comics = this.workSummaries === undefined ? this.comics :
      this.summariesById(Array.from(progressByComicId.keys()), undefined, missingBooks)
    const rows: LibraryItem[] = []
    for (const comic of comics.values()) {
      const progress = progressByComicId.get(comic.id)
      if (progress !== undefined) {
        const item = comicToLibraryItem(comic, progress)
        if (needsStoredProgressLookup(comic)) {
          const match = local?.match(comic, progress)
          if (match === undefined) item.progress = this.shelfProgress(comic, progress)
          else if (!match.found && comic.localImportOrigin !== undefined) item.progress = undefined
          else if (match.total !== undefined) {
            item.progress = readingProgressInPageOrder(progress, match.total, match.index ?? -1)
          }
        }
        rows.push(item)
      }
    }
    const tied = new Set<ComicId>()
    rows.sort((a: LibraryItem, b: LibraryItem): number => {
      const order = (b.lastReadAt ?? 0) - (a.lastReadAt ?? 0) || this.compareByAddedDesc(a, b)
      if (order === 0 && a.comicId !== b.comicId) {
        tied.add(a.comicId)
        tied.add(b.comicId)
      }
      return order
    })
    if (tied.size > 0 && this.workSummaries !== undefined) {
      // Neither progress order nor IN batches prove the original shelf order.
      // Newly added works follow stored ones, as in acceptShelfWorks('all').
      const read = this.workSummaries.workOrder
      if (read === undefined) this.loadShelfWorks('all')
      const ranks = new Map<ComicId, number>()
      if (read !== undefined) {
        for (const id of read(Array.from(tied))) {
          if (tied.has(id)) ranks.set(id, ranks.size)
        }
      }
      if (read === undefined || ranks.size < tied.size) {
        for (const id of this.comics.keys()) {
          if (tied.has(id) && !ranks.has(id)) ranks.set(id, ranks.size)
        }
      }
      rows.sort((a: LibraryItem, b: LibraryItem): number =>
        (b.lastReadAt ?? 0) - (a.lastReadAt ?? 0) || this.compareByAddedDesc(a, b) ||
          (ranks.get(a.comicId) ?? 0) - (ranks.get(b.comicId) ?? 0))
    }
    return rows
  }

  private compareByAddedDesc(a: LibraryItem, b: LibraryItem): number {
    const addedCompare = b.addedAt - a.addedAt
    if (addedCompare !== 0) {
      return addedCompare
    }
    return this.compareByTitleAsc(a, b)
  }

  private compareByTitleAsc(a: LibraryItem, b: LibraryItem): number {
    const titleCompare = this.sortTitleForItem(a).localeCompare(this.sortTitleForItem(b))
    if (titleCompare !== 0) {
      return titleCompare
    }
    return a.addedAt - b.addedAt
  }

  private sortTitleForItem(item: LibraryItem): string {
    const comic = this.comics.get(item.comicId)
    return comic === undefined ? item.title : comic.sortTitle
  }

  addComic(comic: Comic): void {
    this.upsertComic(comic)
  }

  upsertComic(comic: Comic): void {
    if (this.additionsSinceRestore !== undefined && !this.comics.has(comic.id)) {
      this.additionsSinceRestore.add(comic.id)
      // A bulk import must not create an unbounded bind list or exclude
      // newly imported works. Resume normal history matching in that case.
      if (this.additionsSinceRestore.size > 200) this.additionsSinceRestore = undefined
    }
    this.removedSummaries.delete(comic.id)
    this.comics.set(comic.id, comic)
  }

  removeComic(comicId: ComicId): void {
    this.additionsSinceRestore?.delete(comicId)
    this.missingLocalFolderWorks.delete(comicId)
    if (this.workSummaries !== undefined) this.removedSummaries.add(comicId)
    if (this.comics.delete(comicId)) this.verifiedPositionCounts = undefined
  }

  orderComics(comicIds: ComicId[]): void {
    this.loadShelfWorks('all')
    const ordered = new Map<ComicId, Comic>()
    for (const id of comicIds) {
      const comic = this.comics.get(id)
      if (comic !== undefined) ordered.set(id, comic)
    }
    this.comics.forEach((comic: Comic, id: ComicId): void => {
      if (!ordered.has(id)) ordered.set(id, comic)
    })
    this.comics = ordered
  }

  listCustomCategories(): CustomLibraryCategory[] {
    return Array.from(this.customCategories.values()).sort((a: CustomLibraryCategory, b: CustomLibraryCategory): number => {
      const sortCompare = a.sortOrder - b.sortOrder
      if (sortCompare !== 0) {
        return sortCompare
      }
      return a.createdAt - b.createdAt
    }).map((category: CustomLibraryCategory): CustomLibraryCategory => {
      return this.cloneCustomCategory(category)
    })
  }

  replaceCustomCategories(categories: CustomLibraryCategory[]): void {
    // Independently synchronized IDs can share a saved name. Loading them must
    // keep their memberships and privacy flags. Creation and renaming still validate names.
    const nextCategories: Map<string, CustomLibraryCategory> = new Map<string, CustomLibraryCategory>()
    categories.forEach((category: CustomLibraryCategory) => {
      const restoredCategory = this.validateRestoredCustomCategory(category, nextCategories)
      nextCategories.set(restoredCategory.id, restoredCategory)
    })
    this.customCategories.clear()
    nextCategories.forEach((category: CustomLibraryCategory, categoryId: string) => {
      this.customCategories.set(categoryId, this.cloneCustomCategory(category))
    })
  }

  createCustomCategory(name: string, now: number = Date.now()): CustomLibraryCategory {
    const category = this.prepareCustomCategory(name, now)
    this.customCategories.set(category.id, this.cloneCustomCategory(category))
    return this.cloneCustomCategory(category)
  }

  prepareCustomCategory(name: string, now: number = Date.now()): CustomLibraryCategory {
    const normalizedName = this.validateCustomCategoryName(name)
    return {
      id: util.generateRandomUUID(),
      name: normalizedName,
      sortOrder: this.nextCustomCategorySortOrder(),
      createdAt: now,
      updatedAt: now,
    }
  }

  renameCustomCategory(categoryId: string, name: string, now: number = Date.now()): CustomLibraryCategory {
    const previous = this.customCategories.get(categoryId)
    if (previous === undefined) {
      throw new Error(AppStrings.get('library_category_error_missing'))
    }
    const normalizedName = this.validateCustomCategoryName(name, categoryId)
    const next: CustomLibraryCategory = {
      id: previous.id,
      name: normalizedName,
      sortOrder: previous.sortOrder,
      createdAt: previous.createdAt,
      updatedAt: now,
      isPrivate: previous.isPrivate,
    }
    this.customCategories.set(categoryId, next)
    return this.cloneCustomCategory(next)
  }

  setCustomCategoryPrivacy(categoryId: string, isPrivate: boolean, now: number = Date.now()): boolean {
    const category = this.customCategories.get(categoryId)
    if (category === undefined || (category.isPrivate === true) === isPrivate) return false
    category.isPrivate = isPrivate
    category.updatedAt = now
    return true
  }

  moveCustomCategory(categoryId: string, destinationId: string, now: number = Date.now()): boolean {
    const categories = this.listCustomCategories()
    const index = categories.findIndex((category: CustomLibraryCategory): boolean => category.id === categoryId)
    const targetIndex = categories.findIndex((category: CustomLibraryCategory): boolean => category.id === destinationId)
    if (index < 0 || targetIndex < 0 || index === targetIndex) return false
    const moved = categories.splice(index, 1)[0]
    categories.splice(targetIndex, 0, moved)
    categories.forEach((category: CustomLibraryCategory, position: number): void => {
      if (category.sortOrder === position) return
      category.sortOrder = position
      category.updatedAt = now
      this.customCategories.set(category.id, category)
    })
    return true
  }

  moveSmartCategory(categoryId: string, destinationId: string, now: number = Date.now()): boolean {
    const categories = this.listSmartCategories()
    const index = categories.findIndex((category: LibrarySmartCategory): boolean => category.id === categoryId)
    const targetIndex = categories.findIndex((category: LibrarySmartCategory): boolean => category.id === destinationId)
    if (index < 0 || targetIndex < 0 || index === targetIndex) return false
    const moved = categories.splice(index, 1)[0]
    categories.splice(targetIndex, 0, moved)
    categories.forEach((category: LibrarySmartCategory, position: number): void => {
      if (category.sortOrder === position) return
      category.sortOrder = position
      category.updatedAt = now
    })
    this.smartCategories = categories
    return true
  }

  deleteCustomCategory(categoryId: string, memberIds?: string[]): boolean {
    if (!this.customCategories.has(categoryId)) {
      return false
    }
    this.customCategories.delete(categoryId)
    this.categoryDisplayStrategies.delete(categoryId)
    const removeMembership = (comic: Comic, comicId: ComicId): void => {
      const owned = normalizeCategoryIds(comic.categoryIds)
      if (owned.includes(categoryId)) {
        const nextCategoryIds = owned.filter((item: string): boolean => item !== categoryId)
        this.comics.set(comicId, withComicCategoryIds(comic, nextCategoryIds))
      }
    }
    if (memberIds === undefined) this.comics.forEach(removeMembership)
    else for (const id of memberIds) {
      const comic = this.comics.get(id)
      if (comic !== undefined) removeMembership(comic, id)
    }
    return true
  }

  listCategoryDisplayStrategies(): LibraryCategoryDisplayStrategy[] {
    return Array.from(this.categoryDisplayStrategies.values()).map((strategy: LibraryCategoryDisplayStrategy): LibraryCategoryDisplayStrategy => {
      return this.cloneCategoryDisplayStrategy(strategy)
    })
  }

  getCategoryDisplayStrategy(categoryId: LibraryCategoryDisplayCategoryId): LibraryCategoryDisplayStrategy | undefined {
    const strategy = this.categoryDisplayStrategies.get(categoryId.trim())
    return strategy === undefined ? undefined : this.cloneCategoryDisplayStrategy(strategy)
  }

  replaceCategoryDisplayStrategies(strategies: LibraryCategoryDisplayStrategy[]): void {
    const nextStrategies: Map<string, LibraryCategoryDisplayStrategy> = new Map<string, LibraryCategoryDisplayStrategy>()
    strategies.forEach((strategy: LibraryCategoryDisplayStrategy) => {
      const restoredStrategy = this.validateCategoryDisplayStrategy(strategy)
      nextStrategies.set(restoredStrategy.categoryId, restoredStrategy)
    })
    this.categoryDisplayStrategies.clear()
    nextStrategies.forEach((strategy: LibraryCategoryDisplayStrategy, categoryId: string) => {
      this.categoryDisplayStrategies.set(categoryId, this.cloneCategoryDisplayStrategy(strategy))
    })
  }

  setCategoryDisplayStrategy(strategy: LibraryCategoryDisplayStrategy): LibraryCategoryDisplayStrategy {
    const nextStrategy = this.validateCategoryDisplayStrategy(strategy)
    this.categoryDisplayStrategies.set(nextStrategy.categoryId, this.cloneCategoryDisplayStrategy(nextStrategy))
    return this.cloneCategoryDisplayStrategy(nextStrategy)
  }

  clear(): void {
    this.additionsSinceRestore = undefined
    this.missingLocalFolderWorks.clear()
    this.workSummaries = undefined
    this.loadedShelfCategories.clear()
    this.removedSummaries.clear()
    this.catalog = undefined
    this.replaceMihonImports([])
    this.smartCategories = []
    this.syncShelfMoves = []
    this.verifiedPositionCounts = undefined
    this.comics.clear()
    this.customCategories.clear()
    this.categoryDisplayStrategies.clear()
  }

  restoreJson(payload: string): void {
    this.clear()
    const parsed = JSON.parse(payload) as Record<string, Object>
    if (!Array.isArray(parsed) && Array.isArray(parsed['mihonImports'])) {
      this.replaceMihonImports(parsed['mihonImports'] as MihonImportRecord[])
    }
    const rows = Array.isArray(parsed) ? parsed as Comic[] : parsed['comics'] as Comic[]
    rows.forEach((comic: Comic) => {
      this.comics.set(comic.id, comic)
    })
    if (!Array.isArray(parsed) && Array.isArray(parsed['customCategories'])) {
      this.replaceCustomCategories(parsed['customCategories'] as CustomLibraryCategory[])
    }
    if (!Array.isArray(parsed) && Array.isArray(parsed['smartCategories'])) {
      this.replaceSmartCategories(parsed['smartCategories'] as LibrarySmartCategory[], true)
    }
    if (!Array.isArray(parsed) && Array.isArray(parsed['categoryDisplayStrategies'])) {
      this.replaceCategoryDisplayStrategies(parsed['categoryDisplayStrategies'] as LibraryCategoryDisplayStrategy[])
    }
  }

  private cloneCustomCategory(category: CustomLibraryCategory): CustomLibraryCategory {
    const clone: CustomLibraryCategory = {
      id: category.id,
      name: category.name,
      sortOrder: category.sortOrder,
      createdAt: category.createdAt,
      updatedAt: category.updatedAt,
    }
    if (category.isPrivate !== undefined) clone.isPrivate = category.isPrivate
    return clone
  }

  private nextCustomCategorySortOrder(): number {
    const categories = this.listCustomCategories()
    if (categories.length === 0) {
      return 0
    }
    return categories[categories.length - 1].sortOrder + 1
  }

  private cloneCategoryDisplayStrategy(strategy: LibraryCategoryDisplayStrategy): LibraryCategoryDisplayStrategy {
    return {
      categoryId: strategy.categoryId,
      sortBy: strategy.sortBy,
      sortDirection: strategy.sortDirection,
      followsDefaultSort: strategy.followsDefaultSort,
      readState: strategy.readState,
      updatedAt: strategy.updatedAt,
    }
  }

  private validateCategoryDisplayStrategy(strategy: LibraryCategoryDisplayStrategy): LibraryCategoryDisplayStrategy {
    const categoryId = strategy.categoryId.trim()
    if (categoryId.length === 0) {
      throw new Error('Invalid category display strategy categoryId')
    }
    if (!isLibrarySortBy(strategy.sortBy)) {
      throw new Error('Invalid category display strategy sortBy')
    }
    if (strategy.sortDirection !== undefined && strategy.sortDirection !== 'asc' && strategy.sortDirection !== 'desc') {
      throw new Error('Invalid category display strategy sortDirection')
    }
    if (strategy.followsDefaultSort !== undefined && typeof strategy.followsDefaultSort !== 'boolean') {
      throw new Error('Invalid category display strategy followsDefaultSort')
    }
    if (
      strategy.readState !== 'all' &&
      strategy.readState !== 'unread' &&
      strategy.readState !== 'reading' &&
      strategy.readState !== 'completed'
    ) {
      throw new Error('Invalid category display strategy readState')
    }
    if (!Number.isFinite(strategy.updatedAt)) {
      throw new Error('Invalid category display strategy updatedAt')
    }
    return {
      categoryId,
      sortBy: strategy.sortBy,
      sortDirection: strategy.sortDirection,
      followsDefaultSort: strategy.followsDefaultSort,
      readState: strategy.readState,
      updatedAt: strategy.updatedAt,
    }
  }

  private validateRestoredCustomCategory(
    category: CustomLibraryCategory,
    nextCategories: Map<string, CustomLibraryCategory>
  ): CustomLibraryCategory {
    if (!isManualLibraryCategoryId(category.id)) {
      throw new Error('Invalid custom category id')
    }
    if (nextCategories.has(category.id)) {
      throw new Error('Duplicate custom category id')
    }
    const normalizedName = normalizeLibraryCategoryName(category.name)
    if (normalizedName.length === 0) {
      throw new Error(AppStrings.get('library_category_error_name_empty'))
    }
    if (normalizedName.length > LIBRARY_CATEGORY_NAME_MAX_LENGTH) {
      throw new Error(AppStrings.format('library_category_error_name_too_long', LIBRARY_CATEGORY_NAME_MAX_LENGTH))
    }
    return {
      id: category.id,
      name: normalizedName,
      sortOrder: category.sortOrder,
      createdAt: category.createdAt,
      updatedAt: category.updatedAt,
      isPrivate: category.isPrivate,
    }
  }

  private validateCustomCategoryName(name: string, currentCategoryId?: string): string {
    const normalizedName = normalizeLibraryCategoryName(name)
    if (normalizedName.length === 0) {
      throw new Error(AppStrings.get('library_category_error_name_empty'))
    }
    if (normalizedName.length > LIBRARY_CATEGORY_NAME_MAX_LENGTH) {
      throw new Error(AppStrings.format('library_category_error_name_too_long', LIBRARY_CATEGORY_NAME_MAX_LENGTH))
    }
    const key = libraryCategoryNameKey(normalizedName)
    const duplicate = Array.from(this.customCategories.values()).some((category: CustomLibraryCategory): boolean => {
      return category.id !== currentCategoryId && libraryCategoryNameKey(category.name) === key
    }) || this.smartCategories.some((category: LibrarySmartCategory): boolean => libraryCategoryNameKey(category.name) === key)
    if (duplicate) {
      throw new Error(AppStrings.get('library_category_error_name_duplicate'))
    }
    return normalizedName
  }
}
