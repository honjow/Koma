import { common } from '@kit.AbilityKit'
import { taskpool } from '@kit.ArkTS'
import { hiTraceMeter } from '@kit.PerformanceAnalysisKit'
import { relationalStore } from '@kit.ArkData'
import type { PersistedCategoryDisplayStrategy, PersistedChapter, PersistedComic, PersistedLibraryCategory,
  PersistedLibraryStoreDocument, PersistedPage } from './LibraryPersistence'
import type { ChapterOrdinal, LibraryShelfSourceFacet, ResumeChapterPages } from './LibraryStore'
import type { HistoryPositionMatch, HistoryPositionRequest } from './HistoryLocalPositions'
import type { LibraryChapterUpdate } from './LibraryChapterUpdates'
import type { Comic, ComicSourceKind, ReadingProgress } from './ComicModels'
import { clampPageIndex, isDeferredFolderArchive, LIBRARY_UNCATEGORIZED_ID, localImportTitle, needsCurrentPageOrder,
  readingProgressInPageOrder } from './ComicModels'
import type { LibrarySmartCategory } from './LibrarySmartCategory'
import type { SyncLocalShelfMove } from '../deviceSync/DeviceSyncSignals'
import type { MihonImportIdentity, MihonImportRecord, MihonImportWork } from './MihonBackupReader'
import { plainPageNulls, shelfChapters, shelfPages, shelfWorks, shelfWorkDetails, ShelfChapterRow, ShelfPageRow, ShelfWorkRow } from './LibraryCoreRows'
import { appendMetadataItem, appendPageContent, metadataItems, metadataRow, shelfMemberships, shelfMetadataLists,
  ShelfSharedChapter, shelfSharedChapters, shelfSharedChaptersAll, shelfSharedChaptersLocal, shelfMembershipsAll, shelfMembershipsLocal,
  shelfPageBalloons, shelfPageKey, shelfPageLines, ShelfMembershipRow, ShelfPageBalloon, ShelfPageLine, ShelfWorkListValue, ShelfWorkMetadata } from './LibraryRelations'
import { orderShelfRows, readShelfMoves, readSmartCategories, shelfCategories, shelfCollectionRow, shelfCollections,
  shelfDisplayStrategies, shelfMoveCategories, shelfMoveCategoryRows, shelfMoves, shelfSmartCategories, shelfSmartFilters,
  smartFilterRows } from './LibraryListRows'
import { readMihonImports, readMihonImportWorks, ShelfMihonImports, someUnresolvedMihonWork, stageMihonCatalogLink } from './LibraryMihonRows'
import { collectLocalRows, integerColumn, LocalDataReader, realColumn, textColumn } from './LocalDataRows'
import { hasUserDataMigration, openUserDataDatabase, openUserDataSnapshotDatabase } from './UserDataDatabase'
import { writeUserRecords } from './UserKeyedRecords'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { sharedShelfIdentity, sharedShelfWork, ShelfSharedWork, shelfSharedWorks } from './ShelfSharedRows'
import { migrateShelfCategoryIds, readShelfCategoryAliases, reconcileShelfCategoryIds, reconcileSmartCategoryIds } from './LibraryCategoryIdentity'

const OLD_MIGRATION = 'library-from-json-v1'
const MIGRATION = 'library-relational-v1'
const LIST_MASK_CATEGORIES = 1
const LIST_MASK_DISPLAY = 2
const LIST_MASK_SMART = 4
const LIST_MASK_MIHON = 8
const LIST_MASK_MOVES = 16

// Match the composite chapter key first. An unqualified list-order sort lets
// SQLite walk the entire book up to a late chapter. Sort only its matching
// occurrences, keeping the first stored row when their orders tie.
const FIRST_MATCHING_CHAPTER = ' WHERE comic_id = ? AND chapter_id = ? ORDER BY +list_order, rowid LIMIT 1'

// Tie rows with the same page ID to the saved slot when possible. Otherwise
// pick the first match. Single-book reads and the history worker share this query.
const SAME_PAGE_CHAPTER = 'p.comic_id = target.comic_id AND p.chapter_id = target.chapter_id ' +
  'AND p.chapter_occurrence = target.chapter_occurrence'
const STORED_PAGE_INDEX = 'SELECT CASE WHEN (SELECT p.page_id FROM shelf_pages p WHERE ' + SAME_PAGE_CHAPTER +
  ' ORDER BY p.list_order LIMIT 1 OFFSET ?) = target.page_id THEN ? ELSE ' +
  '(SELECT COUNT(*) FROM shelf_pages p WHERE ' + SAME_PAGE_CHAPTER + ' AND p.list_order < target.list_order) END ' +
  'FROM shelf_pages target WHERE target.comic_id = ? AND target.chapter_id = ? AND target.chapter_occurrence = ? ' +
  'AND target.page_id = ? ORDER BY target.list_order LIMIT 1'

interface AmbiguousPage {
  index: number
  occurrence: number
}

export interface LibraryReadingMetadata {
  comicId: string
  source: string
  work: string
  title?: string
  sourceName?: string
  path?: string
  cover?: string
  chapterId?: string
  chapterTitle?: string
}

export interface LibraryMembershipEdit {
  comicId: string
  categoryIds?: string[]
  updatedAt: number
}

export interface LocalFolderCategoryLink {
  rootUri: string
  categoryId: string
}

export interface LocalFolderCategoryWrite extends LocalFolderCategoryLink {
  // A new link either creates a category or attaches to the exact one shown
  // at confirmation. A normal rescan has neither field and keeps user edits.
  category?: PersistedLibraryCategory
  existingCategoryName?: string
  existingMembers?: LibraryMembershipEdit[]
  clearExclusions?: string[]
  keepExclusions?: string[]
}

export interface LocalFolderExcludedWork {
  rootUri: string
  sourcePath: string
}

export interface LocalFolderAvailabilityChanges {
  missing: string[]
  returned: string[]
}

const REMEMBER_LOCAL_FOLDER_EXCLUSION = 'INSERT OR IGNORE INTO shelf_local_folder_exclusions (root_uri, source_path) ' +
  'SELECT l.root_uri, ? FROM shelf_local_folder_categories l INNER JOIN shelf_categories c ON c.category_id = l.category_id ' +
  'WHERE l.root_uri = ?'

interface ShelfWorkQuery {
  where: string
  args: string[]
}

function workCategoryQuery(category: string): ShelfWorkQuery | undefined {
  if (category === 'all') return undefined
  if (category === LIBRARY_UNCATEGORIZED_ID) {
    return { where: 'comic_id NOT IN (SELECT comic_id FROM shelf_memberships_all)', args: [] }
  }
  return { where: 'comic_id IN (SELECT comic_id FROM shelf_memberships_all WHERE category_id = ?)', args: [category] }
}

// Undefined leaves an existing collection alone. Null is an absent collection,
// which must remain distinct from an explicitly empty collection on recovery.
export interface LibraryShelfSyncImage {
  present: boolean
  works: PersistedComic[]
  order?: string[]
  categories?: PersistedLibraryCategory[] | null
  displayStrategies?: PersistedCategoryDisplayStrategy[] | null
  smartCategories?: LibrarySmartCategory[] | null
  moves?: SyncLocalShelfMove[] | null
}

export interface LibraryShelfSyncEdits {
  comicIds: string[]
  unchangedCatalogs: string[]
  before: LibraryShelfSyncImage
  after: LibraryShelfSyncImage
}

export interface LibraryShelfSyncDocument extends PersistedLibraryStoreDocument {
  incompleteSmartCategoryIds?: string[]
}

function addToGroup<T>(groups: Map<string, T[]>, key: string, record: T): void {
  const rows = groups.get(key)
  if (rows === undefined) groups.set(key, [record])
  else rows.push(record)
}

/** @throws 读取或关闭旧库游标失败时向迁移事务传播。 */
function legacyGroup(rows: relationalStore.ResultSet): Map<string, string[]> {
  const groups = new Map<string, string[]>()
  try {
    while (rows.goToNextRow()) addToGroup(groups, rows.getString(0), rows.getString(1))
  } finally {
    rows.close()
  }
  return groups
}

function decodeLegacyList<T>(values: string[] | undefined): T[] {
  return (values ?? []).map((value: string): T => JSON.parse(value) as T)
}

/** @throws 旧书架读取或解码失败时向迁移事务传播。 */
async function oldShelf(transaction: relationalStore.Transaction): Promise<PersistedLibraryStoreDocument | undefined> {
  const header = await transaction.querySql('SELECT list_mask FROM library_document WHERE id = 1')
  let mask = -1
  try {
    if (header.goToNextRow()) mask = header.getLong(0)
  } finally {
    header.close()
  }
  if (mask < 0) return undefined
  const chapters = legacyGroup(await transaction.querySql(
    'SELECT comic_id, payload FROM library_chapters ORDER BY comic_id, list_order'))
  const memberships = legacyGroup(await transaction.querySql(
    'SELECT comic_id, category_id FROM library_memberships ORDER BY comic_id, list_order'))
  const lists = legacyGroup(await transaction.querySql('SELECT kind, payload FROM library_lists ORDER BY kind, list_order'))
  const works = collectLocalRows(await transaction.querySql(
    'SELECT id, payload, has_categories FROM library_works ORDER BY list_order'), (row: relationalStore.ResultSet): PersistedComic => {
    const id = row.getString(0)
    const work = JSON.parse(row.getString(1)) as PersistedComic
    work.chapters = decodeLegacyList<PersistedChapter>(chapters.get(id))
    work.categoryIds = row.getLong(2) === 0 ? undefined : memberships.get(id) ?? []
    return work
  })
  return { schemaVersion: 1, comics: works,
    customCategories: (mask & LIST_MASK_CATEGORIES) === 0 ? undefined :
      decodeLegacyList<PersistedLibraryCategory>(lists.get('categories')),
    categoryDisplayStrategies: (mask & LIST_MASK_DISPLAY) === 0 ? undefined :
      decodeLegacyList<PersistedCategoryDisplayStrategy>(lists.get('display')),
    smartCategories: (mask & LIST_MASK_SMART) === 0 ? undefined : decodeLegacyList<LibrarySmartCategory>(lists.get('smart')),
    mihonImports: (mask & LIST_MASK_MIHON) === 0 ? undefined : decodeLegacyList<MihonImportRecord>(lists.get('mihon')),
    syncShelfMoves: (mask & LIST_MASK_MOVES) === 0 ? undefined : decodeLegacyList<SyncLocalShelfMove>(lists.get('moves')),
  }
}

function allocateOccurrence(occurrences: Map<string, number>, id: string): number {
  const count = occurrences.get(id) ?? 0
  occurrences.set(id, count + 1)
  return count
}

function membershipRows(comicId: string, categoryIds?: string[]): ShelfMembershipRow[] {
  const occurrences = new Map<string, number>()
  return (categoryIds ?? []).map((categoryId: string, order: number): ShelfMembershipRow =>
    ({ comicId, categoryId, order, occurrence: allocateOccurrence(occurrences, categoryId) }))
}

function chapterKey(comicId: string, chapterId: string, occurrence: number): string {
  return JSON.stringify([comicId, chapterId, occurrence])
}

class ShelfWorkRows {
  private readonly works: ShelfWorkRow[] = []
  private readonly sharedWorks: ShelfSharedWork[] = []
  private readonly chapters: ShelfChapterRow[] = []
  private readonly pages: ShelfPageRow[] = []
  private readonly members: ShelfMembershipRow[] = []
  private readonly localMembers: ShelfMembershipRow[] = []
  private readonly metadataList: ShelfWorkListValue[] = []
  private readonly sharedChapters: ShelfSharedChapter[] = []
  private readonly localSharedChapters: ShelfSharedChapter[] = []
  private readonly lines: ShelfPageLine[] = []
  private readonly balloons: ShelfPageBalloon[] = []

  constructor(works: PersistedComic[], firstOrder: number = 0, includeCatalog: boolean = true) {
    const ids = new Set<string>()
    works.forEach((work: PersistedComic, order: number): void => {
      if (ids.has(work.id)) throw new Error('library_duplicate_work')
      ids.add(work.id)
      this.works.push({ work, order: firstOrder + order, hasCategories: work.categoryIds !== undefined })
      const shared = sharedShelfWork(work)
      if (shared !== undefined) this.sharedWorks.push(shared)
      const metadata = metadataRow(work)
      metadataItems(metadata, this.metadataList)
      const catalog = shared?.hasSharedChapters === 1 ? this.sharedChapters : this.localSharedChapters
      metadata.sourceMetadata?.sharedChapterIds?.forEach((chapterId: string, chapterOrder: number): void => {
        catalog.push({ comicId: work.id, order: chapterOrder, chapterId })
      })
      const members = shared === undefined ? this.localMembers : this.members
      members.push(...membershipRows(work.id, work.categoryIds))
      if (!includeCatalog) return
      const chapters = new Map<string, number>()
      work.chapters.forEach((chapter: PersistedChapter, index: number): void => {
        // Older snapshots may repeat a chapter ID. The occurrence within
        // that ID preserves those rows without using catalog position as identity.
        const occurrence = allocateOccurrence(chapters, chapter.id)
        this.chapters.push({ ownerId: work.id, chapter, occurrence, order: index })
        const pages = new Map<string, number>()
        chapter.pages.forEach((page: PersistedPage, position: number): void => {
          const row: ShelfPageRow = { ownerId: work.id, ownerChapterId: chapter.id, chapterOccurrence: occurrence,
            page, occurrence: allocateOccurrence(pages, page.id), order: position }
          this.pages.push(row)
          appendPageContent(row, this.lines, this.balloons)
        })
      })
    })
  }

  /** @throws 书架行写入失败时向迁移事务所有者传播。 */
  async importRows(transaction: relationalStore.Transaction): Promise<void> {
    await shelfWorkDetails.importRows(transaction, this.works)
    await shelfSharedWorks.importRows(transaction, this.sharedWorks)
    await shelfMetadataLists.importRows(transaction, this.metadataList)
    await shelfSharedChapters.importRows(transaction, this.sharedChapters)
    await shelfSharedChaptersLocal.importRows(transaction, this.localSharedChapters)
    await shelfMemberships.importRows(transaction, this.members)
    await shelfMembershipsLocal.importRows(transaction, this.localMembers)
    await shelfChapters.importRows(transaction, this.chapters)
    await shelfPages.importRows(transaction, this.pages)
    await shelfPageLines.importRows(transaction, this.lines)
    await shelfPageBalloons.importRows(transaction, this.balloons)
  }

  /** @throws 作品行替换失败时向事务所有者传播。 */
  async replaceWork(transaction: relationalStore.Transaction, id: string): Promise<void> {
    if (this.works.length !== 0) await shelfWorkDetails.importRows(transaction, this.works)
    await shelfSharedWorks.replaceWorkRows(transaction, this.sharedWorks, id)
    await shelfMetadataLists.replaceWorkRows(transaction, this.metadataList, id)
    await shelfSharedChapters.replaceWorkRows(transaction, this.sharedChapters, id)
    await shelfSharedChaptersLocal.replaceWorkRows(transaction, this.localSharedChapters, id)
    await shelfMemberships.replaceWorkRows(transaction, this.members, id)
    await shelfMembershipsLocal.replaceWorkRows(transaction, this.localMembers, id)
    await shelfChapters.replaceWorkRows(transaction, this.chapters, id)
    await shelfPages.replaceWorkRows(transaction, this.pages, id)
    await shelfPageLines.replaceWorkRows(transaction, this.lines, id)
    await shelfPageBalloons.replaceWorkRows(transaction, this.balloons, id)
    if (this.works.length === 0) await shelfWorkDetails.replaceWorkRows(transaction, [], id)
  }

  /** @throws 书架行替换失败时向调用者传播。 */
  replace(store: relationalStore.RdbStore, comicId?: string, replaceCatalog: boolean = true): void {
    const scope = comicId === undefined ? undefined : 'comic_id'
    shelfWorkDetails.replace(store, this.works, scope, comicId)
    shelfSharedWorks.replace(store, this.sharedWorks, scope, comicId)
    shelfMetadataLists.replace(store, this.metadataList, scope, comicId)
    shelfSharedChapters.replace(store, this.sharedChapters, scope, comicId)
    shelfSharedChaptersLocal.replace(store, this.localSharedChapters, scope, comicId)
    shelfMemberships.replace(store, this.members, scope, comicId)
    shelfMembershipsLocal.replace(store, this.localMembers, scope, comicId)
    if (!replaceCatalog) return
    shelfChapters.replace(store, this.chapters, scope, comicId)
    const nulls = this.works.length === 1 && this.works[0].work.localImportOrigin !== undefined ?
      plainPageNulls(this.pages) : 0
    shelfPages.replace(store, this.pages, scope, comicId, nulls)
    shelfPageLines.replace(store, this.lines, scope, comicId)
    shelfPageBalloons.replace(store, this.balloons, scope, comicId)
  }
}

/** @throws 章节目录查询失败时向调用者传播。 */
function readWorkCatalogs(store: LocalDataReader, where?: string, args?: string[]): Map<string, PersistedChapter[]> {
  const pages = new Map<string, PersistedPage[]>()
  const byPage = new Map<string, PersistedPage>()
  for (const row of shelfPages.read(store, where, args)) {
    const key = shelfPageKey(row.ownerId, row.ownerChapterId, row.chapterOccurrence, row.page.id, row.occurrence)
    byPage.set(key, row.page)
    addToGroup(pages, chapterKey(row.ownerId, row.ownerChapterId, row.chapterOccurrence), row.page)
  }
  for (const row of shelfPageLines.read(store, where, args)) {
    byPage.get(shelfPageKey(row.comicId, row.chapterId, row.chapterOccurrence, row.pageId, row.pageOccurrence))
      ?.sourceText?.paragraphs.push(row.text)
  }
  for (const row of shelfPageBalloons.read(store, where, args)) {
    byPage.get(shelfPageKey(row.comicId, row.chapterId, row.chapterOccurrence, row.pageId, row.pageOccurrence))
      ?.sourceTextOverlay?.balloons.push(row.balloon)
  }
  const chapters = new Map<string, PersistedChapter[]>()
  for (const row of shelfChapters.read(store, where, args)) {
    row.chapter.pages = pages.get(chapterKey(row.ownerId, row.chapter.id, row.occurrence)) ?? []
    addToGroup(chapters, row.ownerId, row.chapter)
  }
  return chapters
}

// shelf_shared_chapters_all is a UNION ALL. Grouping that view sorts every
// chapter together. Limit each physical table by the same shelf snapshot,
// then merge only its 64-entry blocks. Keep the bound arguments in one CTE.
function sharedChapterBlocks(where: string, values: string): string {
  const blocks = (table: string): string => "SELECT comic_id, '', " + values +
    ', chapter_order / 64 AS block_index FROM ' + table +
    ' WHERE comic_id IN (SELECT comic_id FROM requested) GROUP BY comic_id, block_index'
  return 'WITH requested AS (SELECT comic_id FROM shelf_works_all' + where + ') ' +
    blocks('shelf_shared_chapters') + ' UNION ALL ' + blocks('shelf_shared_chapters_local') + ' ORDER BY 1, 4'
}

/** Snapshot workers fetch dense lists in small blocks. The two table keys end
 * with the per-list order. Never aggregate a whole work into a single string.
 * Long or non-text values use the original cursor conversion.
 * @throws 游标关闭失败时放弃整个后台快照。 */
function readShelfListBlocks<T>(store: LocalDataReader, query: ShelfWorkQuery | undefined, shared: boolean,
  entry: (id: string, kind: string, order: number, value: string) => T): T[] | undefined {
  const order = shared ? 'chapter_order' : 'item_order'
  const value = shared ? 'chapter_id' : 'item_value'
  const where = query === undefined ? '' : ' WHERE ' + query.where
  const values = 'json_group_array(json_array(' + order + ', CASE WHEN typeof(' +
    value + ") = 'text' AND length(CAST(" + value + ' AS BLOB)) <= 1024 THEN ' + value + ' END))'
  const group = 'comic_id, list_kind, item_order / 64'
  const sql = shared ? sharedChapterBlocks(where, values) :
    'SELECT comic_id, list_kind, ' + values + ' FROM shelf_work_metadata_items' + where +
      ' GROUP BY ' + group + ' ORDER BY ' + group
  const result: T[] = []
  let rows: relationalStore.ResultSet
  try {
    rows = store.querySqlSync(sql, query?.args ?? [])
  } catch (_error) {
    // Some database engines have no JSON aggregation support.
    return undefined
  }
  try {
    let groups = 0
    let previousId: string | undefined = undefined
    let previous = -1
    while (rows.goToNextRow()) {
      groups++
      const id = rows.getString(0)
      const key = rows.getString(1)
      const list = JSON.parse(rows.getString(2)) as (string | number)[][]
      if (list.length === 0 || list.length > 64) return undefined
      // SQLite grouping alone gives no ordering guarantee within a block.
      list.sort((a: (string | number)[], b: (string | number)[]): number => (a[0] as number) - (b[0] as number))
      // A work can occur in both tables during recovery. If its blocks
      // overlap or interleave, use the original ordered view for the batch.
      if (!shared || previousId !== id) previous = -1
      previousId = id
      for (const pair of list) {
        const position = pair[0]
        const text = pair[1]
        if (typeof position !== 'number' || position <= previous || typeof text !== 'string') return undefined
        result.push(entry(id, key, position, text))
        previous = position
      }
    }
    return groups === rows.rowCount ? result : undefined
  } catch (_error) {
    return undefined
  } finally {
    rows.close()
  }
}

/** @throws 摘要读取失败时保留原来的重试路径。 */
function shelfReadStage<T>(name: string, count: number, read: () => T): T {
  hiTraceMeter.startTrace(name, count)
  try {
    return read()
  } finally {
    hiTraceMeter.finishTrace(name, count)
  }
}

/** @throws 关联表读取失败或重试仍不完整时放弃快照。 */
function readSnapshotSummaries(store: LocalDataReader, query?: ShelfWorkQuery): PersistedComic[] {
  const where = query?.where
  const args = query?.args
  const works = shelfReadStage('KomaShelfWorkRows', 0, (): ShelfWorkRow[] =>
    shelfWorks.readComplete(store, where, args))
  if (works.length === 0) return []
  const memberships = shelfReadStage('KomaShelfMemberships', works.length, (): ShelfMembershipRow[] =>
    shelfMembershipsAll.readComplete(store, where, args))
  const grouped = works.length >= 160
  const metadata = shelfReadStage('KomaShelfMetadata', works.length, (): ShelfWorkListValue[] => {
    const blocks = grouped ? readShelfListBlocks<ShelfWorkListValue>(store, query, false,
      (id: string, kind: string, order: number, value: string): ShelfWorkListValue =>
        ({ comicId: id, kind, order, value })) : undefined
    return blocks ?? shelfMetadataLists.readComplete(store, where, args)
  })
  // assembleShelfWorks only appends to a declared shared catalog.
  const shared = shelfReadStage('KomaShelfSharedIds', works.length, (): ShelfSharedChapter[] => {
    if (!works.some((row: ShelfWorkRow): boolean => row.work.sourceMetadata?.sharedChapterIds !== undefined)) return []
    const blocks = grouped ? readShelfListBlocks<ShelfSharedChapter>(store, query, true,
      (id: string, _kind: string, order: number, value: string): ShelfSharedChapter =>
        ({ comicId: id, chapterId: value, order })) : undefined
    return blocks ?? shelfSharedChaptersAll.readComplete(store, where, args)
  })
  return assembleShelfWorks(works, memberships, metadata, shared)
}

/** @throws 作品或关联数据查询失败时向调用者传播。 */
function readWorks(store: LocalDataReader, comicId?: string, catalog: boolean = true,
  query?: ShelfWorkQuery, snapshot: boolean = false): PersistedComic[] {
  if (snapshot && !catalog && comicId === undefined) return readSnapshotSummaries(store, query)
  const where = comicId === undefined ? query?.where : 'comic_id = ?'
  const args = comicId === undefined ? query?.args : [comicId]
  const chapters = catalog ? readWorkCatalogs(store, where, args) : undefined
  return assembleShelfWorks(shelfWorks.read(store, where, args), shelfMembershipsAll.read(store, where, args),
    shelfMetadataLists.read(store, where, args), shelfSharedChaptersAll.read(store, where, args), chapters)
}

function assembleShelfWorks(workRows: ShelfWorkRow[], membershipRows: ShelfMembershipRow[],
  metadataRows: ShelfWorkListValue[], sharedChapters: ShelfSharedChapter[],
  chapters?: Map<string, PersistedChapter[]>): PersistedComic[] {
  const memberships = new Map<string, string[]>()
  for (const row of membershipRows) addToGroup(memberships, row.comicId, row.categoryId)
  const details = new Map<string, ShelfWorkMetadata>()
  for (const row of workRows) details.set(row.work.id, metadataRow(row.work))
  for (const item of metadataRows) {
    const owner = details.get(item.comicId)
    if (owner !== undefined) appendMetadataItem(owner, item)
  }
  for (const item of sharedChapters) {
    details.get(item.comicId)?.sourceMetadata?.sharedChapterIds?.push(item.chapterId)
  }
  return workRows.map((row: ShelfWorkRow): PersistedComic => {
    const work = row.work
    // The shared row may omit the public work URL. Cold restore and cloud
    // publication must resolve the same source path from the source work ID.
    if (!work.sourcePath && work.sourceKind === 'private_library' && work.remoteServerId === undefined &&
      work.sourceRuntimeId !== undefined && work.remoteResourceId !== undefined &&
      sharedShelfIdentity(work.id, work.sourceRuntimeId, work.remoteResourceId)) {
      work.sourcePath = work.remoteResourceId
    }
    work.chapters = chapters?.get(work.id) ?? []
    work.categoryIds = memberships.get(work.id) ?? (row.hasCategories ? [] : undefined)
    return work
  })
}

/** @throws 标记查询或关闭游标失败时向迁移事务传播。 */
async function hasMarker(transaction: relationalStore.Transaction, marker: string): Promise<boolean> {
  const rows = await transaction.querySql('SELECT name FROM local_data_migrations WHERE name = ?', [marker])
  try {
    return rows.goToNextRow()
  } finally {
    rows.close()
  }
}

// A deferred query may fail long after launch. Do not let the caller cache an
// empty result or expose paths, search terms and private shelf IDs in diagnostics.
function readShelfRecords<T>(operation: string, read: () => T): T {
  try {
    return read()
  } catch (error) {
    DiagnosticLogger.warn('library_rdb', 'read_failed', '[Library] step=' + operation)
    throw error as Error
  }
}

/** @throws 数据库打开或分类迁移失败时交还启动存储所有者处理。 */
@Concurrent
async function migrateStartupCategories(context: common.Context): Promise<boolean> {
  hiTraceMeter.startTrace('KomaStartupCategories', 0)
  try {
    return migrateShelfCategoryIds(await openUserDataDatabase(context))
  } finally {
    hiTraceMeter.finishTrace('KomaStartupCategories', 0)
  }
}

/** @throws 读库或关闭失败时由实时书架重试原查询。 */
export async function withShelfSnapshot<T>(context: common.UIAbilityContext,
  read: (database: LibraryRdbStorage, snapshot: relationalStore.Transaction) => T): Promise<T> {
  const store = await openUserDataSnapshotDatabase(context)
  try {
    const snapshot = await store.createTransaction({ transactionType: relationalStore.TransactionType.DEFERRED })
    try {
      return read(new LibraryRdbStorage(store), snapshot)
    } finally {
      await snapshot.rollback()
    }
  } finally {
    await store.close()
  }
}

export interface LocalImportVersion {
  id: string
  sourcePath: string
  createdAt: number
  updatedAt: number
}

/** Durable shelf columns back normal mutations; compatibility snapshots remain at existing callers. */
export class LibraryRdbStorage {
  private readonly store: relationalStore.RdbStore
  private writeRevision: number = 0

  private readonly removeImages: (ids: string[]) => void

  constructor(store: relationalStore.RdbStore, removeImages: (ids: string[]) => void = () => {}) {
    this.removeImages = removeImages
    this.store = store
  }

  currentWriteRevision(): number {
    return this.writeRevision
  }

  /** @throws 书架迁移标记读取失败时向初始化或恢复流程传播。 */
  migrated(reader: LocalDataReader = this.store): boolean {
    return hasUserDataMigration(reader, MIGRATION)
  }

  /** @throws 旧数据库迁移标记读取失败时向初始化流程传播。 */
  usesPreviousDatabase(): boolean {
    return hasUserDataMigration(this.store, OLD_MIGRATION)
  }

  /** @throws 创建、迁移、提交或回滚事务失败时向调用者传播。 */
  async migrate(legacy?: PersistedLibraryStoreDocument): Promise<void> {
    const transaction = await this.store.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      if (!await hasMarker(transaction, MIGRATION)) {
        const document = await hasMarker(transaction, OLD_MIGRATION) ? await oldShelf(transaction) : legacy
        if (document !== undefined) {
          await new ShelfWorkRows(document.comics).importRows(transaction)
          await shelfCategories.importRows(transaction, orderShelfRows(document.customCategories))
          await shelfDisplayStrategies.importRows(transaction, orderShelfRows(document.categoryDisplayStrategies))
          await shelfSmartCategories.importRows(transaction, orderShelfRows(document.smartCategories))
          await shelfSmartFilters.importRows(transaction, smartFilterRows(document.smartCategories))
          await shelfMoves.importRows(transaction, orderShelfRows(document.syncShelfMoves))
          await shelfMoveCategories.importRows(transaction, shelfMoveCategoryRows(document.syncShelfMoves))
          await new ShelfMihonImports(document.mihonImports ?? []).importRows(transaction)
          await shelfCollections.importRows(transaction, [shelfCollectionRow(document)])
        }
        await transaction.execute('INSERT INTO local_data_migrations (name) VALUES (?)', [MIGRATION])
      }
      await transaction.commit()
    } catch (error) {
      await transaction.rollback()
      throw error as Error
    }
  }

  /** @throws 书架及关联数据查询失败时向备份读取方传播。 */
  read(reader: LocalDataReader = this.store): PersistedLibraryStoreDocument | undefined {
    return this.readDocument(true, true, undefined, undefined, reader)
  }

  /** @throws 查询或关闭游标失败时向调用者传播。 */
  workIds(): string[] {
    return collectLocalRows(this.store.querySqlSync('SELECT comic_id FROM shelf_works_all'),
      (row: relationalStore.ResultSet): string => row.getString(0))
  }

  /** Only needed if reading time, addition time and title collation all tie.
   * @throws 查询不完整时不能推断同序作品的位置。 */
  readWorkOrder(ids: string[]): string[] {
    const filter = ids.length <= 200
    const where = filter ? ' WHERE comic_id IN (' + ids.map((): string => '?').join(', ') + ')' : ''
    return collectLocalRows(this.store.querySqlSync('SELECT comic_id FROM shelf_works_all' + where +
      ' ORDER BY list_order', filter ? ids : []), (row: relationalStore.ResultSet): string => row.getString(0), true)
  }

  /** The live archive cleanup calls this on a read-only worker. Consuming the
   * async cursor can still execute the scan synchronously on its owner thread.
   * @throws 查询导入目录引用失败时向调用者传播，不能把失败视为空引用。 */
  async referencedImportDirectoryNames(): Promise<Set<string>> {
    // ZIP/PDF references encode the backing path. Reduce the catalog to distinct
    // directory names in SQLite, without hydrating any chapter or page models.
    const rows = await this.store.querySql('WITH paths(value) AS (' +
      'SELECT source_path FROM shelf_work_details UNION ALL SELECT cover_uri FROM shelf_work_details ' +
      'UNION ALL SELECT source_cover_uri FROM shelf_work_details UNION ALL SELECT custom_cover_uri FROM shelf_work_details ' +
      'UNION ALL SELECT enhanced_cover_uri FROM shelf_work_details UNION ALL SELECT override_cover_path FROM shelf_work_details ' +
      'UNION ALL SELECT source_path FROM shelf_chapters UNION ALL SELECT uri FROM shelf_pages ' +
      "UNION ALL SELECT item_value FROM shelf_work_metadata_items WHERE list_kind = 'import_uri'" +
      "), normalized(path) AS (SELECT replace(lower(value), '%2f', '/') FROM paths WHERE value IS NOT NULL), " +
      "tails(tail) AS (SELECT substr(path, instr(path, '/import/') + 8) FROM normalized WHERE instr(path, '/import/') > 0) " +
      "SELECT DISTINCT substr(tail, 1, instr(tail || '/', '/') - 1) FROM tails")
    return new Set<string>(collectLocalRows(rows, (row: relationalStore.ResultSet): string => row.getString(0)))
  }

  /** @throws 分类查询失败时中止恢复，不能按已删除分类处理 */
  launchShelfCategory(savedCategory: string, reader: LocalDataReader = this.store): string {
    if (savedCategory === 'all' || savedCategory === LIBRARY_UNCATEGORIZED_ID) return savedCategory
    const category = shelfCategories.read(reader, 'category_id = ?', [savedCategory])[0]?.entry
    // A deleted, smart or locked category follows its existing UI projection.
    return category !== undefined && category.isPrivate !== true ? category.id : 'all'
  }

  /** @throws 书架读取失败时保留当前内存书库 */
  readForLaunch(category: string = 'all', reader: LocalDataReader = this.store): PersistedLibraryStoreDocument | undefined {
    return this.readDocument(false, false, undefined, workCategoryQuery(category), reader)
  }

  readWorkSummaries(category: string, reader: LocalDataReader = this.store): PersistedComic[] {
    return readShelfRecords('category', () =>
      readWorks(reader, undefined, false, workCategoryQuery(category), reader !== this.store))
  }

  /** @throws 作品或关联表读取失败时不发布部分作品。 */
  private completeSummaries(reader: LocalDataReader, where?: string, args?: string[]): PersistedComic[] {
    const found = shelfWorks.readComplete(reader, where, args)
    if (found.length === 0) return []
    return assembleShelfWorks(found, shelfMembershipsAll.readComplete(reader, where, args),
      shelfMetadataLists.readComplete(reader, where, args), shelfSharedChaptersAll.readComplete(reader, where, args))
  }

  /** A history snapshot can cover nearly every work. Only on the worker,
   * bound the membership scan by the request size. Dense histories avoid
   * hundreds of repeated IN queries. Never send unrelated works back.
   * @throws 列表会记住未收藏的作品，查询不完整时不能发布或记住缺项。 */
  readWorkSummariesByIds(ids: string[], snapshot?: relationalStore.Transaction): PersistedComic[] {
    return readShelfRecords('work', () => {
      const reader = snapshot ?? this.store
      let requested = ids
      if (snapshot !== undefined && ids.length > 400) {
        const limit = ids.length * 2 + 1
        const stored = collectLocalRows(snapshot.querySqlSync('SELECT comic_id FROM shelf_works_all LIMIT ?', [limit]),
          (row: relationalStore.ResultSet): string => row.getString(0), true)
        if (stored.length < limit) {
          const wanted = new Set(ids)
          requested = stored.filter((id: string): boolean => wanted.has(id))
          if (requested.length === 0) return []
          if (requested.length * 3 >= stored.length * 2) {
            // Reuse the shelf worker's bounded batches for metadata and shared chapter IDs.
            return readSnapshotSummaries(snapshot).filter((row: PersistedComic): boolean => wanted.has(row.id))
          }
        }
      }
      const works: PersistedComic[] = []
      for (let start = 0; start < requested.length; start += 200) {
        const batch = requested.slice(start, start + 200)
        const where = 'comic_id IN (' + batch.map((): string => '?').join(', ') + ')'
        const rows = snapshot === undefined ? this.completeSummaries(reader, where, batch) :
          readSnapshotSummaries(snapshot, { where, args: batch })
        works.push(...rows)
      }
      return works
    })
  }

  /** @throws 续读候选查询未完成时不把未知作品当作已经移除。 */
  readShelfWorkIds(ids: string[], visible?: (categories: string[] | undefined) => boolean): Set<string> {
    if (ids.length === 0) return new Set<string>()
    const slots = ids.map((): string => '?').join(', ')
    const rows = this.store.querySqlSync('SELECT comic_id FROM shelf_works_all WHERE comic_id IN (' + slots + ')', ids)
    const found = new Set<string>()
    try {
      while (rows.goToNextRow()) found.add(rows.getString(0))
      if (found.size !== rows.rowCount) return new Set<string>(ids)
    } finally {
      rows.close()
    }
    if (visible === undefined || found.size === 0) return found
    const memberships = new Map<string, string[]>()
    const links = this.store.querySqlSync(
      'SELECT comic_id, category_id FROM shelf_memberships_all WHERE comic_id IN (' + slots + ')', ids)
    try {
      let count = 0
      while (links.goToNextRow()) {
        addToGroup(memberships, links.getString(0), links.getString(1))
        count++
      }
      if (count !== links.rowCount) return found
    } finally {
      links.close()
    }
    for (const id of found) {
      if (!visible(memberships.get(id))) found.delete(id)
    }
    return found
  }

  /** Use the same ordering as shelfWorks. Keep the ID scan and all missing
   * rows in one read transaction so concurrent changes cannot split a result.
   * @throws 标识或关联数据读取失败时放弃这一批，沿用原分类查询。 */
  readRemainingShelfWorks(reader: relationalStore.Transaction, known: string[], order: string[],
    idsReady?: (ids: string[]) => void): PersistedComic[] {
    const present = new Set<string>(known)
    const missing: string[] = []
    const rows = reader.querySqlSync('SELECT comic_id FROM shelf_works_all ORDER BY list_order')
    try {
      while (rows.goToNextRow()) {
        const id = rows.getString(0)
        order.push(id)
        if (!present.has(id)) missing.push(id)
      }
      // A short cursor must not promote a partial result to the complete
      // shelf. Throw so the caller can retry through the regular query.
      if (order.length !== rows.rowCount) throw new Error('incomplete_shelf_snapshot')
    } finally {
      rows.close()
    }
    // Only a large, confirmed remainder benefits from overlapping position
    // reads. Keep all four shelf tables in this same transaction.
    if (missing.length >= 160 && idsReady !== undefined) idsReady(missing)
    // Exclude a short list once instead of repeating all four queries for
    // every block of a much larger remainder. Keep all values parameterized.
    if (present.size > 0 && present.size < missing.length && present.size <= 500) {
      const args = Array.from(present)
      const slots = args.map((): string => '?').join(', ')
      return readWorks(reader, undefined, false, { where: 'comic_id NOT IN (' + slots + ')', args }, true)
    }
    const works: PersistedComic[] = []
    for (let start = 0; start < missing.length; start += 200) {
      const batch = missing.slice(start, start + 200)
      const slots = batch.map((): string => '?').join(', ')
      works.push(...readWorks(reader, undefined, false, { where: 'comic_id IN (' + slots + ')', args: batch }, true))
    }
    return works
  }

  /** @throws 查询作品或关联数据失败时向调用者传播。 */
  async readWorkSummariesAsync(category: string): Promise<PersistedComic[]> {
    const query = workCategoryQuery(category)
    const works = await shelfWorks.readAsync(this.store, query?.where, query?.args)
    const memberships = await shelfMembershipsAll.readAsync(this.store, query?.where, query?.args)
    const metadata = await shelfMetadataLists.readAsync(this.store, query?.where, query?.args)
    const sharedChapters = await shelfSharedChaptersAll.readAsync(this.store, query?.where, query?.args)
    return assembleShelfWorks(works, memberships, metadata, sharedChapters)
  }

  readWorkSummariesByKind(kinds: string[]): PersistedComic[] {
    const placeholders = kinds.map((): string => '?').join(', ')
    return readShelfRecords('kinds', () =>
      readWorks(this.store, undefined, false, { where: 'comic_id IN (SELECT comic_id FROM shelf_works_all ' +
        'WHERE source_kind IN (' + placeholders + '))', args: kinds }))
  }

  readWorkSummariesBySource(sourceId: string): PersistedComic[] {
    return readShelfRecords('source', () =>
      readWorks(this.store, undefined, false, { where: 'comic_id IN (SELECT comic_id FROM shelf_works_all ' +
        'WHERE source_runtime_id = ?)', args: [sourceId] }))
  }

  /** @throws 分类计数查询或关闭游标失败时向调用者传播。 */
  readCategoryUsageCounts(): Map<string, number> {
    const counts = new Map<string, number>()
    const result = this.store.querySqlSync(
      'SELECT category_id, COUNT(DISTINCT comic_id) FROM shelf_memberships_all WHERE comic_id NOT IN ' +
      '(SELECT comic_id FROM shelf_local_missing_works) GROUP BY category_id')
    try {
      while (result.goToNextRow()) counts.set(result.getString(0), result.getLong(1))
    } finally {
      result.close()
    }
    return counts
  }

  /** @throws 书源筛选查询失败时向调用者传播。 */
  readSourceFacets(): LibraryShelfSourceFacet[] {
    return collectLocalRows(this.store.querySqlSync(
      'SELECT DISTINCT source_kind, remote_server_id, source_runtime_id, content_rating FROM shelf_works_all'),
      (row: relationalStore.ResultSet): LibraryShelfSourceFacet => ({
        sourceKind: (textColumn(row, 0) ?? 'private_library') as ComicSourceKind,
        remoteServerId: textColumn(row, 1),
        sourceRuntimeId: textColumn(row, 2),
        contentRating: textColumn(row, 3),
      }))
  }

  /** @throws 章节查询或关闭游标失败时向调用者传播。 */
  readChapterIdsByComics(comicIds: string[]): Map<string, string[]> {
    const result = new Map<string, string[]>()
    const ids = Array.from(new Set(comicIds))
    for (let start = 0; start < ids.length; start += 200) {
      const batch = ids.slice(start, start + 200)
      const slots = batch.map((): string => '?').join(', ')
      const rows = this.store.querySqlSync(
        'SELECT comic_id, chapter_id FROM shelf_chapters WHERE comic_id IN (' + slots + ') ORDER BY list_order', batch)
      try {
        while (rows.goToNextRow()) {
          const comicId = rows.getString(0)
          const chapterId = rows.getString(1)
          const list = result.get(comicId)
          if (list === undefined) result.set(comicId, [chapterId])
          else list.push(chapterId)
        }
      } finally {
        rows.close()
      }
    }
    return result
  }

  readWorkSummariesByIdentity(owner: string, work: string, remote: boolean): PersistedComic[] {
    const ownerColumn = remote ? 'remote_server_id' : 'source_runtime_id'
    return readShelfRecords('identity', () =>
      readWorks(this.store, undefined, false, { where: 'comic_id IN (SELECT comic_id FROM shelf_works_all ' +
        'WHERE ' + ownerColumn + ' = ? AND remote_resource_id = ?)', args: [owner, work] }))
  }

  /** @throws 查询或关闭游标失败时向调用者传播，不将失败视为无作品。 */
  hasWorks(reader: LocalDataReader = this.store): boolean {
    const result = reader.querySqlSync('SELECT 1 FROM shelf_works_all LIMIT 1')
    try { return result.goToNextRow() } finally { result.close() }
  }

  readCatalog(comicId: string, chapterId?: string): PersistedChapter[] {
    const where = chapterId === undefined ? 'comic_id = ?' : 'comic_id = ? AND chapter_id = ?'
    const args = chapterId === undefined ? [comicId] : [comicId, chapterId]
    return readShelfRecords('catalog', () =>
      readWorkCatalogs(this.store, where, args).get(comicId) ?? [])
  }

  /** The Updates list used a map populated in catalog order. The last
   * occurrence wins here, unlike the first occurrence used by the reader.
   * @throws 游标截断时不能把剩余新章当作已删除。 */
  readUpdateTitles(records: LibraryChapterUpdate[], local: Set<string>): Array<string | undefined> {
    const titles: Array<string | undefined> = []
    for (let start = 0; start < records.length; start += 200) {
      const batch = records.slice(start, start + 200)
      const args: string[] = []
      for (const record of batch) args.push(record.comicId, record.chapterId)
      const values = batch.map((_: LibraryChapterUpdate, i: number): string => '(' + i + ', ?, ?)').join(', ')
      // Sort just the matching occurrences. A plain ORDER BY list_order LIMIT 1
      // makes SQLite walk the work's order index backwards for each discovery.
      const rows = this.store.querySqlSync('WITH wanted(seq, work, chapter) AS (VALUES ' + values + ') ' +
        'SELECT c.rowid, c.title, c.source_path FROM wanted LEFT JOIN shelf_chapters c ON c.rowid = ' +
        '(SELECT rowid FROM shelf_chapters WHERE comic_id = wanted.work AND chapter_id = wanted.chapter ' +
        'ORDER BY +list_order DESC, rowid DESC LIMIT 1) ORDER BY wanted.seq', args)
      try {
        while (rows.goToNextRow()) {
          if (rows.isColumnNull(0)) {
            titles.push(undefined)
            continue
          }
          const title = textColumn(rows, 1) ?? ''
          titles.push(local.has(records[titles.length].comicId) ? localImportTitle(title, textColumn(rows, 2) ?? '') : title)
        }
        if (titles.length !== start + batch.length) throw new Error('incomplete_update_chapters')
      } finally {
        rows.close()
      }
    }
    return titles
  }

  /** Sorting by last read only needs to exclude chapters removed by reimport.
   * @throws 排序时未读全候选章节的存在状态，交由调用方沿原路径查询。 */
  presentShelfChapters(positions: ReadingProgress[]): Set<string> {
    const present = new Set<string>()
    for (let start = 0; start < positions.length; start += 200) {
      const batch = positions.slice(start, start + 200)
      const args: string[] = []
      for (const position of batch) args.push(position.comicId, position.chapterId)
      const values = batch.map((): string => '(?, ?)').join(', ')
      const rows = this.store.querySqlSync('WITH wanted(work, chapter) AS (VALUES ' + values + ') ' +
        'SELECT work, EXISTS(SELECT 1 FROM shelf_chapters WHERE comic_id = wanted.work AND chapter_id = wanted.chapter) ' +
        'FROM wanted', args)
      try {
        let count = 0
        while (rows.goToNextRow()) {
          if (rows.getLong(1) !== 0) present.add(rows.getString(0))
          count++
        }
        if (count !== batch.length) throw new Error('incomplete_shelf_chapter_lookup')
      } finally {
        rows.close()
      }
    }
    return present
  }

  /** Match the first chapter as in readShelfProgress. Only duplicate page
   * IDs or tied list slots need the full preferred-slot lookup. Never
   * transfer page URIs, artwork or a complete chapter to the history page.
   * @throws An incomplete batch must not be interpreted as missing chapters. */
  readHistoryPositions(requests: HistoryPositionRequest[], reader: LocalDataReader): HistoryPositionMatch[] {
    const result: HistoryPositionMatch[] = []
    const ambiguous: AmbiguousPage[] = []
    const chapter = 'p.comic_id = c.comic_id AND p.chapter_id = c.chapter_id AND ' +
      'p.chapter_occurrence = c.chapter_occurrence'
    for (let start = 0; start < requests.length; start += 200) {
      const batch = requests.slice(start, start + 200)
      const args: relationalStore.ValueType[] = []
      const values = batch.map((request: HistoryPositionRequest, index: number): string => {
        args.push(request.comicId, request.chapterId, request.reconcile ? 1 : 0,
          request.reconcile ? request.pageId ?? null : null)
        return '(' + index + ', ?, ?, ?, ?)'
      }).join(', ')
      const rows = reader.querySqlSync('WITH wanted(seq, work, chapter, reconcile, page) AS (VALUES ' + values + ') ' +
        'SELECT c.chapter_occurrence, c.page_count, c.source_path, ' +
        'CASE WHEN w.reconcile THEN (SELECT COUNT(*) FROM shelf_pages p WHERE ' + chapter + ') END, ' +
        'CASE WHEN t.rowid IS NULL THEN -1 ' +
        'WHEN EXISTS(SELECT 1 FROM shelf_pages p WHERE ' + chapter + ' AND p.page_id=t.page_id AND p.rowid!=t.rowid) ' +
        'OR EXISTS(SELECT 1 FROM shelf_pages p WHERE ' + chapter + ' AND p.list_order=t.list_order AND p.rowid!=t.rowid) ' +
        'THEN NULL ELSE (SELECT COUNT(*) FROM shelf_pages p WHERE ' + chapter + ' AND p.list_order<t.list_order) END ' +
        'FROM wanted w LEFT JOIN shelf_chapters c ON c.rowid = (SELECT rowid FROM shelf_chapters ' +
        'WHERE comic_id=w.work AND chapter_id=w.chapter ORDER BY +list_order, rowid LIMIT 1) ' +
        'LEFT JOIN shelf_pages t ON t.rowid = (SELECT p.rowid FROM shelf_pages p WHERE ' + chapter +
        ' AND p.page_id=w.page LIMIT 1) ORDER BY w.seq', args)
      try {
        while (rows.goToNextRow()) {
          const request = requests[result.length]
          const found = !rows.isColumnNull(0)
          const item: HistoryPositionMatch = { found }
          if (found && request.reconcile) {
            const total = rows.getLong(3)
            if (total !== 0 || !isDeferredFolderArchive(rows.getLong(1), rows.getString(2))) {
              item.total = total
              if (rows.isColumnNull(4)) {
                ambiguous.push({ index: result.length, occurrence: rows.getLong(0) })
              } else {
                item.index = rows.getLong(4)
              }
            }
          }
          result.push(item)
        }
        if (result.length !== start + batch.length) throw new Error('incomplete_history_positions')
      } finally {
        rows.close()
      }
    }
    this.resolveAmbiguousPages(reader, requests, result, ambiguous)
    return result
  }

  // OFFSET needs a bound value rather than the outer row's preferred slot.
  // Batch only the exceptional matches. Ranking all pages of a long chapter
  // would make a duplicate ID much more expensive than a single-book lookup.
  /** @throws Any missing slot invalidates the whole snapshot. */
  private resolveAmbiguousPages(reader: LocalDataReader, requests: HistoryPositionRequest[],
    result: HistoryPositionMatch[], ambiguous: AmbiguousPage[]): void {
    for (let start = 0; start < ambiguous.length; start += 64) {
      const batch = ambiguous.slice(start, start + 64)
      const args: relationalStore.ValueType[] = []
      const query = batch.map((page: AmbiguousPage, slot: number): string => {
        const request = requests[page.index]
        const preferred = clampPageIndex(request.pageIndex, result[page.index].total ?? 0)
        args.push(preferred, preferred, request.comicId, request.chapterId, page.occurrence, request.pageId ?? null)
        return 'SELECT ' + slot + ', (' + STORED_PAGE_INDEX + ')'
      }).join(' UNION ALL ')
      const rows = reader.querySqlSync(query, args)
      try {
        let count = 0
        while (rows.goToNextRow()) {
          const page = batch[rows.getLong(0)]
          if (rows.isColumnNull(1)) throw new Error('missing_history_slot')
          result[page.index].index = rows.getLong(1)
          count++
        }
        if (count !== batch.length) throw new Error('incomplete_history_slots')
      } finally {
        rows.close()
      }
    }
  }

  /** Read just the first matching chapter, as the full catalog would.
   * @throws 查询失败时不把读不到的目录当作空章节。 */
  readShelfProgress(comic: Comic, progress: ReadingProgress): ReadingProgress | undefined {
    const reconcile = needsCurrentPageOrder(comic)
    const fields = reconcile ? 'c.chapter_occurrence, c.source_path, c.page_count, ' +
      '(SELECT COUNT(*) FROM shelf_pages p WHERE p.comic_id = c.comic_id AND p.chapter_id = c.chapter_id ' +
      'AND p.chapter_occurrence = c.chapter_occurrence)' : '1'
    const rows = this.store.querySqlSync('SELECT ' + fields + ' FROM shelf_chapters c ' +
      'WHERE c.comic_id = ? AND c.chapter_id = ? ORDER BY +c.list_order, c.rowid LIMIT 1', [comic.id, progress.chapterId])
    let occurrence = 0
    let total = 0
    try {
      if (!rows.goToNextRow()) return comic.localImportOrigin === undefined ? progress : undefined
      if (!reconcile) return progress
      occurrence = rows.getLong(0)
      total = rows.getLong(3)
      if (total === 0 && isDeferredFolderArchive(rows.getLong(2), rows.getString(1))) return progress
    } finally {
      rows.close()
    }
    const match = progress.pageId === undefined || total === 0 ? -1 :
      this.storedPageIndex(comic.id, progress.chapterId, occurrence, progress.pageId, clampPageIndex(progress.pageIndex, total))
    return readingProgressInPageOrder(progress, total, match)
  }

  /** Stored order can be sparse. Count preceding rows rather than trusting
   * list_order or page_index as an array index.
   * @throws 定位失败时保留原读取错误。 */
  private storedPageIndex(comicId: string, chapterId: string, occurrence: number, id: string, preferred: number): number {
    const rows = this.store.querySqlSync(STORED_PAGE_INDEX, [preferred, preferred, comicId, chapterId, occurrence, id])
    try {
      return rows.goToNextRow() ? rows.getLong(0) : -1
    } finally {
      rows.close()
    }
  }

  /** @throws 续读页位查询或关闭游标失败时向调用方传播。 */
  readResumeChapterPages(comicId: string, chapterId: string, needsIds: boolean): ResumeChapterPages | undefined {
    // Match readCatalog's first occurrence and stored page order, without decoding page assets or overlays.
    const rows = this.store.querySqlSync(
      'SELECT c.page_count, p.page_id FROM (' +
      'SELECT comic_id, chapter_id, chapter_occurrence, page_count FROM shelf_chapters' + FIRST_MATCHING_CHAPTER +
      ') c LEFT JOIN shelf_pages p ON p.comic_id = c.comic_id AND p.chapter_id = c.chapter_id ' +
      'AND p.chapter_occurrence = c.chapter_occurrence ORDER BY p.list_order' + (needsIds ? '' : ' LIMIT 1'),
      [comicId, chapterId])
    try {
      if (!rows.goToNextRow()) return undefined
      const pageCount = integerColumn(rows, 0)
      const firstPage = textColumn(rows, 1)
      const pageIds = needsIds ? new Array<string>() : undefined
      if (pageIds !== undefined && firstPage !== undefined) {
        pageIds.push(firstPage)
        while (rows.goToNextRow()) pageIds.push(rows.getString(1))
      }
      return { pageCount, hasPages: firstPage !== undefined, pageIds }
    } finally {
      rows.close()
    }
  }

  /** @throws 章节查询失败时向调用者传播。 */
  readChapterSummaries(comicId: string): PersistedChapter[] {
    return shelfChapters.read(this.store, 'comic_id = ?', [comicId]).map((row: ShelfChapterRow): PersistedChapter =>
      row.chapter)
  }

  /** @throws 章节查询失败时向调用者传播。 */
  async readChapterSummariesAsync(comicId: string): Promise<PersistedChapter[]> {
    const rows = await shelfChapters.readAsync(this.store, 'comic_id = ?', [comicId])
    return rows.map((row: ShelfChapterRow): PersistedChapter => row.chapter)
  }

  /** @throws 章节序号查询、数据校验或关闭游标失败时向调用者传播。 */
  readChapterOrdinal(comicId: string, chapterId: string): ChapterOrdinal | undefined {
    return readShelfRecords('chapter_ordinal', (): ChapterOrdinal | undefined => {
      const rows = this.store.querySqlSync('SELECT chapter_index, chapter_number FROM shelf_chapters' +
        FIRST_MATCHING_CHAPTER, [comicId, chapterId])
      try {
        if (!rows.goToNextRow()) return undefined
        const index = integerColumn(rows, 0)
        const chapterNumber = realColumn(rows, 1)
        if (index === undefined || !Number.isFinite(index) ||
          (chapterNumber !== undefined && !Number.isFinite(chapterNumber))) throw new Error('invalid_chapter_ordinal')
        return { index, chapterNumber }
      } finally {
        rows.close()
      }
    })
  }

  /** @throws 章节标题查询或关闭游标失败时向调用者传播。 */
  readChapterTitle(comicId: string, chapterId?: string): string | undefined {
    const selector = chapterId === undefined ? ' WHERE comic_id = ? ORDER BY list_order LIMIT 1' : FIRST_MATCHING_CHAPTER
    const args = chapterId === undefined ? [comicId] : [comicId, chapterId]
    const result = this.store.querySqlSync('SELECT title FROM shelf_chapters' + selector, args)
    try {
      return result.goToNextRow() ? textColumn(result, 0) : undefined
    } finally {
      result.close()
    }
  }

  /** @throws 章节查询或关闭游标失败时向调用者传播。 */
  readChapterIds(comicId: string): string[] {
    return collectLocalRows(this.store.querySqlSync(
      'SELECT chapter_id FROM shelf_chapters WHERE comic_id = ? ORDER BY list_order', [comicId]),
      (row: relationalStore.ResultSet): string => row.getString(0))
  }

  someUnresolvedMihonWork(test: (work: MihonImportIdentity) => boolean): boolean {
    return readShelfRecords('mihon_identity', () => someUnresolvedMihonWork(this.store, test))
  }

  readMihonImportWorks(id?: string): MihonImportWork[] {
    return readShelfRecords('mihon_works', () =>
      readMihonImportWorks(this.store, id))
  }

  readMihonImports(id?: string): MihonImportRecord[] {
    return readShelfRecords('mihon_imports', () =>
      readMihonImports(this.store, id))
  }

  /** WebDAV shares chapter identities from work metadata. Local chapter and
   * page rows and Mihon originals belong to the device and backup.
   * @throws 读取失败时中断后台或实时书架快照，不能发布空书架 */
  readShelfSync(): LibraryShelfSyncDocument | undefined {
    const incomplete: string[] = []
    const document: LibraryShelfSyncDocument | undefined = this.readDocument(false, false, incomplete)
    if (document !== undefined && incomplete.length > 0) document.incompleteSmartCategoryIds = incomplete
    return document
  }

  /** @throws 书架及关联数据查询失败时向调用者传播。 */
  private readDocument(catalog: boolean, includeMihonOriginals: boolean,
    incompleteSmartCategoryIds?: string[], query?: ShelfWorkQuery,
    reader: LocalDataReader = this.store): LibraryShelfSyncDocument | undefined {
    // Older first folder imports committed works without this row. The flags
    // describe optional collections and do not determine whether works exist.
    const header = shelfCollections.read(reader)[0] ??
      (this.hasWorks(reader) ? shelfCollectionRow({ schemaVersion: 1, comics: [] }) : undefined)
    if (header === undefined) return undefined
    const smart = header.smart || incompleteSmartCategoryIds !== undefined ?
      readSmartCategories(reader, incompleteSmartCategoryIds) : undefined
    return { schemaVersion: 1, comics: readWorks(reader, undefined, catalog, query, !catalog && reader !== this.store),
      customCategories: header.categories ? shelfCategories.read(reader).map(row => row.entry) : undefined,
      categoryDisplayStrategies: header.display ? shelfDisplayStrategies.read(reader).map(row => row.entry) : undefined,
      smartCategories: header.smart || (smart?.length ?? 0) > 0 ? smart : undefined,
      mihonImports: includeMihonOriginals && header.mihon ? readMihonImports(reader) : undefined,
      syncShelfMoves: header.moves ? readShelfMoves(reader) : undefined,
    }
  }

  readWork(comicId: string, catalog: boolean = true): PersistedComic | undefined {
    return readShelfRecords('work', () =>
      readWorks(this.store, comicId, catalog)[0])
  }

  /** A first online catalog replaces only the imported/linked works. Keep the
   * library and reading positions atomic without export or restore checkpoints.
   * @throws 目录关联、阅读状态或事务提交与回滚失败时向调用者传播。 */
  async commitCatalogLink(record: MihonImportRecord, work: PersistedComic | undefined,
    stageReading: (transaction: relationalStore.Transaction) => Promise<void>): Promise<void> {
    const transaction = await this.store.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      if (record.id !== work?.id) await new ShelfWorkRows([]).replaceWork(transaction, record.id)
      if (work !== undefined) {
        const rows = await transaction.querySql('SELECT COALESCE((SELECT list_order FROM shelf_work_details WHERE comic_id = ?), ' +
          '(SELECT COALESCE(MAX(list_order), -1) + 1 FROM shelf_work_details))', [work.id])
        let order = 0
        try {
          if (rows.goToNextRow()) order = rows.getLong(0)
        } finally {
          rows.close()
        }
        await new ShelfWorkRows([work], order).replaceWork(transaction, work.id)
      }
      await stageMihonCatalogLink(transaction, record)
      await stageReading(transaction)
      await transaction.commit()
      this.writeRevision += 1
    } catch (error) {
      await transaction.rollback()
      throw error as Error
    }
  }

  /** @throws 图源匹配事务创建、写入、提交或回滚失败时向调用者传播。 */
  async saveMihonSourceMatches(records: MihonImportWork[]): Promise<void> {
    const transaction = await this.store.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      for (const record of records) await stageMihonCatalogLink(transaction, record)
      await transaction.commit()
      this.writeRevision += 1
    } catch (error) {
      await transaction.rollback()
      throw error as Error
    }
  }

  /** An additive backup import commits its affected works, original facts and
   * reading links together. Unrelated catalogs are never exported or rewritten.
   * @throws 导入事务创建、写入、提交或回滚失败时向调用者传播。 */
  async commitMihonImport(records: MihonImportRecord[], works: PersistedComic[], removed: string[],
    categories: PersistedLibraryCategory[], stageReading: (transaction: relationalStore.Transaction) => Promise<void>): Promise<void> {
    const transaction = await this.store.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      for (const id of removed) await new ShelfWorkRows([]).replaceWork(transaction, id)
      for (const work of works) {
        const rows = await transaction.querySql('SELECT COALESCE((SELECT list_order FROM shelf_work_details WHERE comic_id = ?), ' +
          '(SELECT COALESCE(MAX(list_order), -1) + 1 FROM shelf_work_details))', [work.id])
        let order = 0
        try { if (rows.goToNextRow()) order = rows.getLong(0) } finally { rows.close() }
        await new ShelfWorkRows([work], order).replaceWork(transaction, work.id)
      }
      for (const record of records) {
        const rows = await transaction.querySql('SELECT COALESCE((SELECT list_order FROM shelf_mihon_imports WHERE import_id = ?), ' +
          '(SELECT COALESCE(MAX(list_order), -1) + 1 FROM shelf_mihon_imports))', [record.id])
        let order = 0
        try { if (rows.goToNextRow()) order = rows.getLong(0) } finally { rows.close() }
        await new ShelfMihonImports([record], order).replaceImport(transaction, record.id)
      }
      await shelfCategories.importRows(transaction, orderShelfRows(categories))
      await transaction.execute('INSERT INTO shelf_collections ' +
        '(id, has_categories, has_display_strategies, has_smart_categories, has_mihon_imports, has_sync_moves) ' +
        'VALUES (1, ?, 0, 0, 1, 0) ON CONFLICT(id) DO UPDATE SET ' +
        'has_categories = MAX(has_categories, excluded.has_categories), has_mihon_imports = 1', [categories.length > 0 ? 1 : 0])
      await stageReading(transaction)
      await transaction.commit()
      this.writeRevision += 1
    } catch (error) {
      await transaction.rollback()
      throw error as Error
    }
  }

  /** @throws 查询失败时中止同步分类映射，不能将失败当作没有别名 */
  categoryAliases(): Map<string, string> {
    return readShelfCategoryAliases(this.store)
  }

  /** @throws 分类身份迁移事务失败时向启动流程报告，保留旧数据。 */
  migrateCategoryIds(): void {
    if (migrateShelfCategoryIds(this.store)) this.writeRevision += 1
  }

  /** Keep the transaction after journal recovery and before any shelf consumer.
   * Only a committed edit advances the live owner's revision.
   * @throws 后台和本地重试均失败时由启动入口记录并保留原书架。 */
  async prepareCategoryIds(context: common.Context): Promise<void> {
    try {
      const changed = await taskpool.execute(migrateStartupCategories, context) as boolean
      if (changed) this.writeRevision += 1
    } catch (error) {
      DiagnosticLogger.exception('persistence', 'shelf_category_worker_failed', error as Error)
      this.migrateCategoryIds()
    }
  }

  /** @throws 云变更写入或读取失败时向同步发布流程传播，由其保留变更并重试。 */
  cloudShelfEdits(comicIds: string[], categories: boolean, smart: boolean,
    removedCategoryIds: string[] = []): LibraryShelfSyncEdits {
    const affected = new Set(comicIds)
    let categoryIdsChanged = false
    let smartIdsChanged = false
    writeUserRecords(this.store, (): void => {
      const identities = reconcileShelfCategoryIds(this.store, false)
      categoryIdsChanged = identities.categoryIdsChanged
      if (smart) smartIdsChanged = reconcileSmartCategoryIds(this.store)
      identities.comicIds.forEach((id: string): void => { affected.add(id) })
      // A download can populate an empty library. Keep its collection flags
      // with the affected rows so the same data is found on cold startup.
      const header = shelfCollections.read(this.store)[0]
      if (header === undefined || (categories && !header.categories) || (smart && !header.smart)) {
        const updated = header ?? shelfCollectionRow({ schemaVersion: 1, comics: [] })
        updated.categories ||= categories
        updated.smart ||= smart
        shelfCollections.put(this.store, updated)
      }
      // Match the ordinary category deletion. ArkData can deliver the
      // category before its memberships, including device-only memberships.
      for (const id of removedCategoryIds) {
        const category = shelfCategories.read(this.store, 'category_id = ?', [id])
        if (category.length !== 0) continue
        for (const table of ['shelf_memberships', 'shelf_memberships_local']) {
          const rows = this.store.querySqlSync('SELECT DISTINCT comic_id FROM ' + table + ' WHERE category_id = ?', [id])
          try {
            while (rows.goToNextRow()) affected.add(rows.getString(0))
          } finally { rows.close() }
          this.store.executeSync('DELETE FROM ' + table + ' WHERE category_id = ?', [id])
        }
        this.store.executeSync('DELETE FROM shelf_category_display_strategies WHERE category_id = ?', [id])
      }
      for (const comicId of affected) {
        // An incoming favorite only has shared business fields. Device
        // metadata and local chapter caches stay under their existing owner.
        this.store.executeSync('INSERT OR IGNORE INTO shelf_work_details ' +
          '(comic_id, list_order, has_categories, source_kind, sort_title, preferred_direction, chapter_count, page_count, ' +
          'created_at, updated_at, last_imported_at, has_local_metadata, has_local_authors, has_source_metadata, has_source_tags, ' +
          'has_excluded_chapters, has_shared_chapters, shared_scope) SELECT comic_id, ' +
          '(SELECT COALESCE(MAX(list_order), -1) + 1 FROM shelf_work_details), 1, \'private_library\', COALESCE(title, \'\'), \'left_to_right\', ' +
          '0, 0, ?, ?, ?, 0, 0, 1, 0, 0, 0, 1 FROM shelf_works WHERE comic_id = ?',
          [Date.now(), Date.now(), Date.now(), comicId])
      }
    })
    // A new shared work and its local details must both be visible to the
    // read connection before the live shelf treats it as a favorite.
    const works: PersistedComic[] = []
    for (const comicId of affected) {
      const work = this.readWork(comicId, false)
      if (work === undefined) continue
      if (!work.sortTitle) work.sortTitle = work.title
      works.push(work)
    }
    comicIds = Array.from(affected)
    const after: LibraryShelfSyncImage = { present: true, works,
      categories: categories || categoryIdsChanged ? shelfCategories.read(this.store).map(row => row.entry) : undefined,
      displayStrategies: removedCategoryIds.length > 0 || categoryIdsChanged || smartIdsChanged ?
        shelfDisplayStrategies.read(this.store).map(row => row.entry) : undefined,
      smartCategories: smart || categoryIdsChanged ? readSmartCategories(this.store) : undefined,
      moves: categoryIdsChanged ? readShelfMoves(this.store) : undefined }
    this.writeRevision += 1
    return { comicIds, unchangedCatalogs: comicIds, before: { present: true, works: [] }, after }
  }

  /** @throws 待发操作只需书源和作品标识。未读完整时不能继续用旧章节推断来源。 */
  readReadingSources(comicIds: string[]): LibraryReadingMetadata[] {
    const sources: LibraryReadingMetadata[] = []
    for (let index = 0; index < comicIds.length; index += 200) {
      const ids = comicIds.slice(index, index + 200)
      const slots = ids.map((): string => '?').join(', ')
      const rows = this.store.querySqlSync('SELECT comic_id, source_runtime_id, remote_resource_id FROM shelf_works_all ' +
        'WHERE comic_id IN (' + slots + ') AND source_runtime_id IS NOT NULL AND remote_resource_id IS NOT NULL ' +
        'ORDER BY comic_id', ids)
      sources.push(...collectLocalRows(rows, (row: relationalStore.ResultSet): LibraryReadingMetadata => ({
        comicId: row.getString(0), source: row.getString(1), work: row.getString(2),
      }), true))
    }
    return sources
  }

  /** Reading sync joins only its work identifiers and the saved chapter's label.
   * Opening the reader or recording progress must never reconstruct the shelf. */
  /** @throws 阅读元数据查询或关闭游标失败时向调用者传播。 */
  readReadingMetadata(comicId?: string, chapterId?: string): LibraryReadingMetadata[] {
    const scope = comicId === undefined
      ? '(SELECT comic_id FROM reader_current_positions_all UNION SELECT comic_id FROM reader_chapter_states_all)'
      : '(SELECT ? AS comic_id)'
    const chapter = chapterId === undefined ? 'COALESCE(p.chapter_id, local.chapter_id)' : '?'
    const args: string[] = []
    if (chapterId !== undefined) args.push(chapterId)
    if (comicId !== undefined) args.push(comicId)
    // Occurrence zero is the first title in older catalogs with duplicate IDs.
    const rows = this.store.querySqlSync('SELECT work.*, (SELECT c.title FROM shelf_chapters c ' +
      'WHERE c.comic_id = work.comic_id AND c.chapter_id = work.saved_chapter AND c.chapter_occurrence = 0) ' +
      'FROM (SELECT w.comic_id, w.source_runtime_id, w.remote_resource_id, w.title, ' +
      'CASE WHEN w.has_source_metadata != 0 THEN w.source_name END, w.source_path, ' +
      'COALESCE(w.source_cover_uri, CASE WHEN w.custom_cover_uri IS NULL THEN w.cover_uri END), ' +
      chapter + ' AS saved_chapter ' +
      'FROM ' + scope + ' r CROSS JOIN shelf_works_all w ON w.comic_id = r.comic_id ' +
      'LEFT JOIN reader_current_positions p ON p.comic_id = w.comic_id ' +
      'LEFT JOIN reader_current_positions_local local ON local.comic_id = w.comic_id ' +
      'WHERE w.source_runtime_id IS NOT NULL AND w.remote_resource_id IS NOT NULL) work ORDER BY work.comic_id', args)
    return collectLocalRows(rows, (row: relationalStore.ResultSet): LibraryReadingMetadata => ({
      comicId: row.getString(0), source: row.getString(1), work: row.getString(2), title: textColumn(row, 3),
      sourceName: textColumn(row, 4), path: textColumn(row, 5), cover: textColumn(row, 6),
      chapterId: textColumn(row, 7), chapterTitle: textColumn(row, 8),
    }))
  }

  /** @throws 书架快照事务失败时向恢复或同步流程传播。 */
  save(document: PersistedLibraryStoreDocument | undefined): void {
    writeUserRecords(this.store, (): void => {
      new ShelfWorkRows(document?.comics ?? []).replace(this.store)
      shelfCategories.replace(this.store, orderShelfRows(document?.customCategories))
      shelfDisplayStrategies.replace(this.store, orderShelfRows(document?.categoryDisplayStrategies))
      shelfSmartCategories.replace(this.store, orderShelfRows(document?.smartCategories))
      shelfSmartFilters.replace(this.store, smartFilterRows(document?.smartCategories))
      shelfMoves.replace(this.store, orderShelfRows(document?.syncShelfMoves))
      shelfMoveCategories.replace(this.store, shelfMoveCategoryRows(document?.syncShelfMoves))
      new ShelfMihonImports(document?.mihonImports ?? []).replace(this.store)
      shelfCollections.replace(this.store, document === undefined ? [] : [shelfCollectionRow(document)])
    })
    this.writeRevision += 1
  }

  /** @throws 作品缺失、查询或关闭游标失败时向调用者传播。 */
  private existingWorkOrder(comicId: string): number {
    const result = this.store.querySqlSync('SELECT list_order FROM shelf_work_details WHERE comic_id = ?', [comicId])
    try {
      if (!result.goToNextRow()) throw new Error('library_work_missing')
      return result.getLong(0)
    } finally {
      result.close()
    }
  }

  /** @throws 作品查询或保存事务失败时向调用方传播。 */
  saveExistingWorks(comics: PersistedComic[], replaceCatalog: boolean = true): void {
    writeUserRecords(this.store, (): void => {
      for (const comic of comics) {
        new ShelfWorkRows([comic], this.existingWorkOrder(comic.id), replaceCatalog).replace(this.store, comic.id, replaceCatalog)
      }
    })
    this.writeRevision += 1
  }

  /** @throws 查询或写入页数据失败时向调用者传播。 */
  saveChapterPages(comicId: string, chapter: PersistedChapter, comicPageCount: number, updatedAt: number): boolean {
    const result = this.store.querySqlSync(
      'SELECT chapter_occurrence FROM shelf_chapters' + FIRST_MATCHING_CHAPTER,
      [comicId, chapter.id])
    let occurrence: number | undefined
    try {
      if (result.goToNextRow()) occurrence = result.getLong(0)
    } finally {
      result.close()
    }
    if (occurrence === undefined) return false
    const chapterOccurrence = occurrence
    const pageRows: ShelfPageRow[] = []
    const lines: ShelfPageLine[] = []
    const balloons: ShelfPageBalloon[] = []
    const pageOccurrences = new Map<string, number>()
    chapter.pages.forEach((page: PersistedPage, position: number): void => {
      const row: ShelfPageRow = { ownerId: comicId, ownerChapterId: chapter.id, chapterOccurrence,
        page, occurrence: allocateOccurrence(pageOccurrences, page.id), order: position }
      pageRows.push(row)
      appendPageContent(row, lines, balloons)
    })
    writeUserRecords(this.store, (): void => {
      this.store.executeSync(
        'UPDATE shelf_chapters SET settings_fingerprint = ?, page_count = ?, updated_at = ? ' +
        'WHERE comic_id = ? AND chapter_id = ? AND chapter_occurrence = ?',
        [chapter.sourceSettingsFingerprint ?? null, chapter.pageCount, chapter.updatedAt, comicId, chapter.id, chapterOccurrence])
      const filter = 'comic_id = ? AND chapter_id = ? AND chapter_occurrence = ?'
      const filterArgs: (string | number)[] = [comicId, chapter.id, chapterOccurrence]
      this.store.executeSync('DELETE FROM shelf_page_text_lines WHERE ' + filter, filterArgs)
      this.store.executeSync('DELETE FROM shelf_page_text_balloons WHERE ' + filter, filterArgs)
      this.store.executeSync('DELETE FROM shelf_pages WHERE ' + filter, filterArgs)
      shelfPages.putMany(this.store, pageRows)
      shelfPageLines.putMany(this.store, lines)
      shelfPageBalloons.putMany(this.store, balloons)
      this.store.executeSync('UPDATE shelf_work_details SET page_count = ?, updated_at = ? WHERE comic_id = ?',
        [comicPageCount, updatedAt, comicId])
    })
    this.writeRevision += 1
    return true
  }

  /** @throws 文件夹分类查询失败时向调用者传播。 */
  localFolderCategoryLinks(): LocalFolderCategoryLink[] {
    // The picker grant and the URI identify a folder on this device. Keep this
    // link out of the synchronized category rows and ignore missing categories.
    return collectLocalRows(this.store.querySqlSync('SELECT l.root_uri, l.category_id FROM shelf_local_folder_categories l ' +
      'INNER JOIN shelf_categories c ON c.category_id = l.category_id'), (row: relationalStore.ResultSet): LocalFolderCategoryLink =>
      ({ rootUri: row.getString(0), categoryId: row.getString(1) }))
  }

  /** @throws 文件夹排除项查询失败时向调用者传播。 */
  async excludedLocalFolderPaths(rootUri: string): Promise<Set<string>> {
    return new Set(collectLocalRows(await this.store.querySql('SELECT source_path FROM shelf_local_folder_exclusions WHERE root_uri = ?',
      [rootUri]), (row: relationalStore.ResultSet): string => row.getString(0)))
  }

  /** 旧记录按规范化 URI 排除，可能与仍在书架的同名作品共用路径。只查该目录命中的作品键。
   * @throws 查询失败时向导入入口传播。 */
  async legacyExcludedFolderMembers(rootUri: string): Promise<string[]> {
    return collectLocalRows(await this.store.querySql("SELECT remote_resource_id FROM shelf_work_details WHERE " +
      "source_kind = 'local_folder' AND remote_resource_id IS NOT NULL AND source_path IN " +
      '(SELECT source_path FROM shelf_local_folder_exclusions WHERE root_uri = ?)', [rootUri]),
      (row: relationalStore.ResultSet): string => row.getString(0))
  }

  /** @throws 缺失作品查询失败时向调用者传播。 */
  readLocalFolderMissingWorkIds(reader: LocalDataReader = this.store): string[] {
    return collectLocalRows(reader.querySqlSync('SELECT comic_id FROM shelf_local_missing_works'),
      (row: relationalStore.ResultSet): string => row.getString(0))
  }

  /** @throws 文件夹状态写入失败时向事务所有者传播。 */
  private async stageLocalFolderAvailability(transaction: relationalStore.Transaction,
    changes: LocalFolderAvailabilityChanges): Promise<void> {
    for (let start = 0; start < changes.missing.length; start += 200) {
      const ids = changes.missing.slice(start, start + 200)
      await transaction.execute('INSERT OR IGNORE INTO shelf_local_missing_works (comic_id) SELECT comic_id ' +
        'FROM shelf_work_details WHERE comic_id IN (' + ids.map((): string => '?').join(', ') + ')', ids)
    }
    for (let start = 0; start < changes.returned.length; start += 200) {
      const ids = changes.returned.slice(start, start + 200)
      await transaction.execute('DELETE FROM shelf_local_missing_works WHERE comic_id IN (' +
        ids.map((): string => '?').join(', ') + ')', ids)
    }
  }

  /** @throws 分类状态已变或数据库操作失败时向事务所有者传播。 */
  private async stageLocalFolderCategory(transaction: relationalStore.Transaction, link: LocalFolderCategoryWrite): Promise<void> {
    if (link.category === undefined && link.existingCategoryName === undefined) {
      const rows = await transaction.querySql('SELECT l.category_id FROM shelf_local_folder_categories l ' +
        'INNER JOIN shelf_categories c ON c.category_id = l.category_id WHERE l.root_uri = ? AND l.category_id = ?',
        [link.rootUri, link.categoryId])
      try {
        if (!rows.goToNextRow()) throw new Error('local_folder_category_changed')
      } finally { rows.close() }
      return
    }
    const existing = await transaction.querySql('SELECT l.category_id FROM shelf_local_folder_categories l ' +
      'INNER JOIN shelf_categories c ON c.category_id = l.category_id WHERE l.root_uri = ?', [link.rootUri])
    try {
      if (existing.goToNextRow()) throw new Error('local_folder_category_changed')
    } finally { existing.close() }
    if (link.category !== undefined) {
      const order = await transaction.querySql('SELECT COALESCE(MAX(list_order), -1) + 1 FROM shelf_categories')
      try {
        const position = order.goToNextRow() ? order.getLong(0) : 0
        await shelfCategories.importRows(transaction, [{ order: position, entry: link.category }])
      } finally { order.close() }
      await transaction.execute('UPDATE shelf_collections SET has_categories = 1 WHERE id = 1')
    } else {
      const target = await transaction.querySql('SELECT category_id FROM shelf_categories ' +
        'WHERE category_id = ? AND name = ? AND COALESCE(is_private, 0) = 0', [link.categoryId, link.existingCategoryName])
      try {
        if (!target.goToNextRow()) throw new Error('local_folder_category_changed')
      } finally { target.close() }
    }
    // Only replace an orphan on this root. A conflict on category_id belongs to
    // another directory and must roll back the whole import.
    await transaction.execute('INSERT INTO shelf_local_folder_categories (root_uri, category_id) VALUES (?, ?) ' +
      'ON CONFLICT(root_uri) DO UPDATE SET category_id = excluded.category_id',
      [link.rootUri, link.categoryId])
    for (const member of link.existingMembers ?? []) {
      await transaction.execute('UPDATE shelf_work_details SET has_categories = 1, updated_at = ? WHERE comic_id = ?',
        [member.updatedAt, member.comicId])
      await transaction.execute('INSERT OR IGNORE INTO shelf_memberships_local (comic_id, category_id, category_occurrence, list_order) ' +
        'SELECT d.comic_id, ?, 0, COALESCE((SELECT MAX(list_order) FROM shelf_memberships_local WHERE comic_id = d.comic_id), -1) + 1 ' +
        'FROM shelf_work_details d WHERE d.comic_id = ?', [link.categoryId, member.comicId])
    }
  }

  // A committed worker transaction also invalidates live, in-flight catalog reads.
  localImportCommitted(): void {
    this.writeRevision += 1
  }

  /** @throws 读取排序位置失败时回滚所属写事务。 */
  private nextWorkOrder(): number {
    const rows = this.store.querySqlSync('SELECT COALESCE(MAX(list_order), -1) + 1 FROM shelf_work_details')
    try {
      return rows.goToNextRow() ? rows.getLong(0) : 0
    } finally {
      rows.close()
    }
  }

  /** Only on the picker worker. Keep the batched statements on that thread:
   * dispatching each batch separately prolongs the write lock on large books.
   * @throws 排队期间作品被移除、修改或身份被占用时撤销整个事务。 */
  commitLocalImport(work: PersistedComic, previous: LocalImportVersion | null): void {
    writeUserRecords(this.store, (): void => {
      const row = this.store.querySqlSync('SELECT list_order, source_path, created_at, updated_at ' +
        'FROM shelf_work_details WHERE comic_id = ?', [work.id])
      let order: number | undefined = undefined
      try {
        if (row.goToNextRow()) {
          if (previous === null || previous.id !== work.id || row.getString(1) !== previous.sourcePath ||
            row.getLong(2) !== previous.createdAt || row.getLong(3) !== previous.updatedAt) {
            throw new Error('local_import_changed')
          }
          order = row.getLong(0)
        } else if (previous !== null) {
          throw new Error('local_import_changed')
        }
      } finally {
        row.close()
      }
      new ShelfWorkRows([work], order ?? this.nextWorkOrder()).replace(this.store, work.id)
      if (previous === null) this.saveSyncCollections({ present: true, works: [work] })
    })
    this.writeRevision += 1
  }

  /** Folder imports can add and refresh works in one atomic batch. Existing
   * order and all unrelated rows remain owned by their original records.
   * @throws 创建、写入、提交或回滚事务失败时向调用者传播。 */
  async saveImportedWorks(comics: PersistedComic[], newWorks: boolean, folderCategory?: LocalFolderCategoryWrite,
    availability?: LocalFolderAvailabilityChanges): Promise<void> {
    if (comics.length === 0 && folderCategory?.category === undefined &&
      folderCategory?.existingCategoryName === undefined && availability === undefined) return
    const transaction = await this.store.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      await transaction.execute('INSERT OR IGNORE INTO shelf_collections ' +
        '(id, has_categories, has_display_strategies, has_smart_categories, has_mihon_imports, has_sync_moves) ' +
        'VALUES (1, 0, 0, 0, 0, 0)')
      if (folderCategory !== undefined) await this.stageLocalFolderCategory(transaction, folderCategory)
      const nextOrder = await transaction.querySql('SELECT COALESCE(MAX(list_order), -1) + 1 FROM shelf_work_details')
      let order = 0
      try {
        if (nextOrder.goToNextRow()) order = nextOrder.getLong(0)
      } finally {
        nextOrder.close()
      }
      if (newWorks) {
        // Fresh folder identities have no prior rows. Use the same bounded
        // batch insert as backup import instead of deleting each empty catalog.
        for (let offset = 0; offset < comics.length; offset += 64) {
          await new ShelfWorkRows(comics.slice(offset, offset + 64), order + offset).importRows(transaction)
        }
      } else {
        for (const comic of comics) {
          const saved = await transaction.querySql('SELECT list_order FROM shelf_work_details WHERE comic_id = ?', [comic.id])
          let workOrder: number
          try {
            if (saved.goToNextRow()) workOrder = saved.getLong(0)
            else { workOrder = order; order += 1 }
          } finally {
            saved.close()
          }
          await new ShelfWorkRows([comic], workOrder).replaceWork(transaction, comic.id)
        }
      }
      // Only a selected work actually written in this transaction can stop being excluded.
      // A cancelled picker, a rejected entry or a failed commit must leave the exclusion intact.
      if (folderCategory?.clearExclusions !== undefined) {
        const cleared = folderCategory.clearExclusions
        for (let start = 0; start < cleared.length; start += 200) {
          const paths = cleared.slice(start, start + 200)
          await transaction.execute('DELETE FROM shelf_local_folder_exclusions WHERE root_uri = ? AND source_path IN (' +
            paths.map((): string => '?').join(', ') + ')', [folderCategory.rootUri, ...paths])
        }
        for (const path of folderCategory.keepExclusions ?? []) {
          await transaction.execute(REMEMBER_LOCAL_FOLDER_EXCLUSION, [path, folderCategory.rootUri])
        }
      }
      if (availability !== undefined) await this.stageLocalFolderAvailability(transaction, availability)
      await transaction.commit()
      this.writeRevision += 1
    } catch (error) {
      await transaction.rollback()
      throw error as Error
    }
  }

  /** Only the automatic cover belongs to this background operation. Keep any
   * concurrent manual cover, catalog, or category edit on the existing row.
   * @throws 封面更新失败时向调用者传播。 */
  async saveImportedCover(previous: Comic, next: Comic): Promise<boolean> {
    const match = new relationalStore.RdbPredicates('shelf_work_details')
      .equalTo('comic_id', previous.id).equalTo('shared_scope', 0).equalTo('source_path', previous.sourcePath)
    const expected: relationalStore.ValuesBucket = {
      cover_uri: previous.coverUri ?? null, source_cover_uri: previous.sourceCoverUri ?? null,
      custom_cover_uri: previous.customCoverUri ?? null, enhanced_cover_uri: previous.enhancedCoverUri ?? null,
    }
    for (const column of Object.keys(expected)) {
      const value = expected[column]
      if (value === null) match.isNull(column)
      else match.equalTo(column, value)
    }
    const changed = await this.store.update({ cover_uri: next.coverUri ?? null, source_cover_uri: next.sourceCoverUri ?? null,
      enhanced_cover_uri: next.enhancedCoverUri ?? null, enhanced_cover_model: next.enhancedCoverModel ?? null }, match)
    if (changed > 0) this.writeRevision += 1
    return changed > 0
  }

  /** @throws 分类成员写入失败时向事务调用方传播。 */
  saveMemberships(edits: LibraryMembershipEdit[]): void {
    writeUserRecords(this.store, (): void => { this.writeMemberships(edits) })
    this.writeRevision += 1
  }

  /** @throws 作品缺失或分类写入失败时向调用方事务传播。 */
  private writeMemberships(edits: LibraryMembershipEdit[]): void {
    for (const edit of edits) {
      const result = this.store.querySqlSync('SELECT s.comic_id FROM shelf_work_details d LEFT JOIN shelf_works s ' +
        'ON s.comic_id = d.comic_id WHERE d.comic_id = ?', [edit.comicId])
      let shared: boolean
      try {
        if (!result.goToNextRow()) throw new Error('library_work_missing')
        shared = !result.isColumnNull(0)
      } finally {
        result.close()
      }
      // The category editor owns these columns and the selected works' memberships.
      this.store.executeSync('UPDATE shelf_work_details SET has_categories = ?, updated_at = ? WHERE comic_id = ?',
        [edit.categoryIds === undefined ? 0 : 1, edit.updatedAt, edit.comicId])
      const table = shared ? shelfMemberships : shelfMembershipsLocal
      table.replace(this.store, membershipRows(edit.comicId, edit.categoryIds), 'comic_id', edit.comicId)
    }
  }

  /** @throws 分类成员查询失败时向调用者传播。 */
  categoryMemberIds(categoryId: string): string[] {
    return Array.from(new Set(shelfMembershipsAll.read(this.store, 'category_id = ?', [categoryId])
      .map((row: ShelfMembershipRow): string => row.comicId)))
  }

  /** @throws 创建、删除、提交或回滚事务失败时向调用者传播。 */
  async removeLocalWorks(ids: string[], excludedFolders: LocalFolderExcludedWork[] = []): Promise<void> {
    const thumbnails: string[] = []
    const transaction = await this.store.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      // Delete only the selected works and their owned rows without hydrating
      // imported pages or blocking the UI while SQLite commits the deletion.
      const empty = new ShelfWorkRows([])
      for (const id of ids) {
        const rows = await transaction.querySql('SELECT id FROM reader_page_bookmarks WHERE comic_id = ?', [id])
        try {
          while (rows.goToNextRow()) thumbnails.push(rows.getString(0))
        } finally {
          rows.close()
        }
        await transaction.execute('DELETE FROM reader_page_bookmarks WHERE comic_id = ?', [id])
        await empty.replaceWork(transaction, id)
      }
      for (const work of excludedFolders) {
        await transaction.execute(REMEMBER_LOCAL_FOLDER_EXCLUSION, [work.sourcePath, work.rootUri])
      }
      await transaction.commit()
      this.writeRevision += 1
    } catch (error) {
      await transaction.rollback()
      throw error as Error
    }
    this.removeImages(thumbnails)
  }

  /** Local edits keep the existing work order and update only their own
   * collections. Collection presence stays compatible with the backup format.
   * @throws 事务提交失败时上层不发布作品变化，分类编辑恢复原状态 */
  saveLocalEdits(image: LibraryShelfSyncImage, removed: string[] = [], memberships: LibraryMembershipEdit[] = [],
    removedCategory?: string, excludedFolders: LocalFolderExcludedWork[] = []): void {
    const thumbnails: string[] = []
    writeUserRecords(this.store, (): void => {
      for (const id of removed) {
        const rows = this.store.querySqlSync('SELECT id FROM reader_page_bookmarks WHERE comic_id = ?', [id])
        try {
          while (rows.goToNextRow()) thumbnails.push(rows.getString(0))
        } finally {
          rows.close()
        }
        this.store.executeSync('DELETE FROM reader_page_bookmarks WHERE comic_id = ?', [id])
        new ShelfWorkRows([]).replace(this.store, id)
      }
      for (const work of excludedFolders) {
        this.store.executeSync(REMEMBER_LOCAL_FOLDER_EXCLUSION, [work.sourcePath, work.rootUri])
      }
      if (image.works.length > 0) {
        let order = this.nextWorkOrder()
        for (const work of image.works) {
          new ShelfWorkRows([work], order).replace(this.store, work.id)
          order += 1
        }
      }
      this.writeMemberships(memberships)
      this.saveSyncCollections(image)
      if (removedCategory !== undefined) {
        this.store.executeSync('DELETE FROM shelf_local_folder_exclusions WHERE root_uri IN ' +
          '(SELECT root_uri FROM shelf_local_folder_categories WHERE category_id = ?)', [removedCategory])
        this.store.executeSync('DELETE FROM shelf_local_folder_categories WHERE category_id = ?', [removedCategory])
      }
    })
    this.writeRevision += 1
    this.removeImages(thumbnails)
  }

  /** @throws 书架同步事务失败时向提交或恢复流程传播。 */
  saveSyncEdits(edits: LibraryShelfSyncEdits, image: LibraryShelfSyncImage): void {
    const unchanged = new Set(edits.unchangedCatalogs)
    writeUserRecords(this.store, (): void => {
      const works = new Map<string, PersistedComic>(image.works.map((work: PersistedComic): [string, PersistedComic] =>
        [work.id, work]))
      const order = new Map<string, number>()
      image.order?.forEach((id: string, position: number): void => { order.set(id, position) })
      for (const id of edits.comicIds) {
        const work = works.get(id)
        if (work === undefined) new ShelfWorkRows([]).replace(this.store, id)
        else new ShelfWorkRows([work], order.get(id) ?? this.existingWorkOrder(id)).replace(this.store, id, !unchanged.has(id))
      }
      if (image.order !== undefined) this.saveSyncWorkOrder(image.order)
      this.saveSyncCollections(image)
    })
    this.writeRevision += 1
  }

  /** @throws 同步排序写入失败时向调用方事务传播。 */
  private saveSyncWorkOrder(order: string[]): void {
    // Only ordinal columns are involved when an insert or delete shifts ranks.
    for (let start = 0; start < order.length; start += 180) {
      const ids = order.slice(start, start + 180)
      const cases = ids.map((): string => 'WHEN ? THEN ?').join(' ')
      const when: (string | number)[] = []
      ids.forEach((id: string, offset: number): void => { when.push(id, start + offset) })
      this.store.executeSync('UPDATE shelf_work_details SET list_order = CASE comic_id ' + cases +
        ' END WHERE comic_id IN (' + ids.map((): string => '?').join(',') +
        ') AND list_order IS NOT CASE comic_id ' + cases + ' END', [...when, ...ids, ...when])
    }
  }

  /** @throws 同步分类查询或写入失败时向调用方事务传播。 */
  private saveSyncCollections(image: LibraryShelfSyncImage): void {
    const current = shelfCollections.read(this.store)[0] ?? shelfCollectionRow({ schemaVersion: 1, comics: [] })
    if (image.categories !== undefined) {
      current.categories = image.categories !== null
      shelfCategories.replace(this.store, orderShelfRows(image.categories ?? undefined))
    }
    if (image.displayStrategies !== undefined) {
      current.display = image.displayStrategies !== null
      shelfDisplayStrategies.replace(this.store, orderShelfRows(image.displayStrategies ?? undefined))
    }
    if (image.smartCategories !== undefined) {
      current.smart = image.smartCategories !== null
      shelfSmartCategories.replace(this.store, orderShelfRows(image.smartCategories ?? undefined))
      shelfSmartFilters.replace(this.store, smartFilterRows(image.smartCategories ?? undefined))
    }
    if (image.moves !== undefined) {
      current.moves = image.moves !== null
      shelfMoves.replace(this.store, orderShelfRows(image.moves ?? undefined))
      shelfMoveCategories.replace(this.store, shelfMoveCategoryRows(image.moves ?? undefined))
    }
    if (image.present) shelfCollections.put(this.store, current)
    else shelfCollections.remove(this.store, [1])
  }
}
