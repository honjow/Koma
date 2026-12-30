/** Whole-database JSON belongs exclusively to explicit backup export.
 * Import, sync and recovery must use their RDB owners and record scopes. */
import { hasBookmarkImage, validPageBookmarkId } from './PageBookmarkFiles'
import { PageBookmark } from './PageBookmark'
import { BOOKMARK_FIELDS, putPageBookmark, readPageBookmark } from './PageBookmarkRows'
import { common } from '@kit.AbilityKit'
import { relationalStore } from '@kit.ArkData'
import { validFootprintForm } from '../deviceSync/DeviceSyncData'
import { isSyncReplica } from '../deviceSync/DeviceSyncFacts'
import { FOOTPRINT_FIELDS, PRIVATE_FOOTPRINT_WORK, readFootprintEvent, putFootprint } from './FootprintScope'
import { FootprintEvent, footprintParent } from './FootprintTimeline'
import { collectLocalRows, textColumn } from './LocalDataRows'
import { openUserDataDatabase } from './UserDataDatabase'
import { writeUserRecords } from './UserKeyedRecords'
import { Comic, CustomLibraryCategory } from './ComicModels'
import { LibraryCategoryDisplayStrategy, LibraryStore } from './LibraryStore'
import { LIBRARY_STORE_PERSISTENCE_SCHEMA_VERSION, PersistedComic, PersistedLibraryCategory,
  PersistedCategoryDisplayStrategy, PersistedLibraryStoreDocument, persistComic, persistLibraryCategory,
  persistCategoryDisplayStrategy, readLibraryBackupDocument } from './LibraryPersistence'
import { ReaderSessionDocument, ReaderSessionDocumentSnapshot, READER_PROGRESS_PERSISTENCE_SCHEMA_VERSION,
  readReaderBackupDocument } from './ReaderSessionStore'

/** @throws 书库读取失败时终止导出，不能把读取失败当作空书库。 */
export function exportLibraryBackup(filesDir: string): string | undefined {
  const document = readLibraryBackupDocument(filesDir)
  return document === undefined ? undefined : JSON.stringify(document)
}

/** @throws 阅读记录读取失败时终止导出，不能把读取失败当作无记录。 */
export function exportReaderBackup(filesDir: string): string | undefined {
  const document = readReaderBackupDocument(filesDir)
  return document === undefined ? undefined : serializeReaderSessionForBackup(document)
}

export function createLibraryStoreBackupDocument(libraryStore: LibraryStore): PersistedLibraryStoreDocument {
  const document: PersistedLibraryStoreDocument = {
    schemaVersion: LIBRARY_STORE_PERSISTENCE_SCHEMA_VERSION,
    comics: libraryStore.listComics().map((comic: Comic) => persistComic(comic)),
  }
  const customCategories = libraryStore.listCustomCategories().map((category: CustomLibraryCategory): PersistedLibraryCategory => {
    return persistLibraryCategory(category)
  })
  if (customCategories.length > 0) {
    document.customCategories = customCategories
  }
  const smartCategories = libraryStore.listSmartCategories()
  if (smartCategories.length > 0) document.smartCategories = smartCategories
  const categoryDisplayStrategies = libraryStore.listCategoryDisplayStrategies().map((strategy: LibraryCategoryDisplayStrategy): PersistedCategoryDisplayStrategy => {
    return persistCategoryDisplayStrategy(strategy)
  })
  if (categoryDisplayStrategies.length > 0) {
    document.categoryDisplayStrategies = categoryDisplayStrategies
  }
  const moves = libraryStore.listSyncShelfMoves()
  if (moves.length > 0) document.syncShelfMoves = moves
  const mihonImports = libraryStore.listMihonImports()
  if (mihonImports.length > 0) document.mihonImports = mihonImports
  return document
}

export function serializeLibraryStoreForBackup(libraryStore: LibraryStore): string {
  return JSON.stringify(createLibraryStoreBackupDocument(libraryStore))
}

export function serializeReaderSessionForBackup(snapshot: ReaderSessionDocumentSnapshot): string {
  const document: ReaderSessionDocument = {
    schemaVersion: READER_PROGRESS_PERSISTENCE_SCHEMA_VERSION,
    progress: snapshot.progress, sourceHistory: snapshot.sourceHistory, remoteHistory: snapshot.remoteHistory,
    chapters: snapshot.chapters, readingSessions: snapshot.readingSessions, syncPositions: snapshot.syncPositions,
    syncActions: snapshot.syncActions,
  }
  return JSON.stringify(document)
}

export interface BackupFootprint extends FootprintEvent {
  localOnly?: boolean
  shareableAfterPrivacy?: boolean
}

// Capture privacy in the same snapshot. A footprints-only export cannot
// assume that the recipient also restored the original category memberships.
/** @throws 校验或存储操作失败时中止备份事务。 */
export function exportFootprints(snapshot: relationalStore.Transaction): BackupFootprint[] {
  return collectLocalRows(snapshot.querySqlSync('SELECT ' + FOOTPRINT_FIELDS +
    ', EXISTS (' + PRIVATE_FOOTPRINT_WORK + 'f.comic_id) OR EXISTS (SELECT 1 FROM work_footprints_local l ' +
    'WHERE l.event_id = f.event_id), COALESCE((SELECT shareable FROM work_footprints_local l ' +
    'WHERE l.event_id = f.event_id), 1) FROM work_footprints_all f'), (row: relationalStore.ResultSet): BackupFootprint => {
    const event = readFootprintEvent(row) as BackupFootprint
    if (row.getLong(14)) {
      event.localOnly = true
      event.shareableAfterPrivacy = row.getLong(15) === 1
    }
    return event
  })
}

/** @throws 读取、校验或写入失败时向恢复事务传播，统一回滚。 */
export async function restoreFootprints(context: common.Context, rows: BackupFootprint[]): Promise<void> {
  if (!Array.isArray(rows)) throw new Error('backup_content_invalid')
  const seen = new Set<string>()
  for (const event of rows) {
    if (!event || !isSyncReplica(event.id) || seen.has(event.id) || !isSyncReplica(event.visitId) ||
      !isSyncReplica(event.origin) || !validFootprintForm(event.form) || !event.comicId ||
      // Local books have no source. Only accept that shape for a permanently local event.
      (event.sourceId === '' && (event.localOnly !== true || event.shareableAfterPrivacy === true)) ||
      [event.comicId, event.sourceId, event.mangaId, event.title, event.sourceName, event.coverUri, event.chapter]
        .some((value: string): boolean => typeof value !== 'string') ||
      (event.marketName !== undefined && typeof event.marketName !== 'string') ||
      (event.shareableAfterPrivacy !== undefined && (typeof event.shareableAfterPrivacy !== 'boolean' || !event.localOnly)) ||
      (event.localOnly !== undefined && typeof event.localOnly !== 'boolean') ||
      !Number.isSafeInteger(event.startedAt) || !Number.isSafeInteger(event.endedAt) ||
      event.startedAt <= 0 || event.endedAt < event.startedAt || event.endedAt > 4102444800000) {
      throw new Error('backup_content_invalid')
    }
    seen.add(event.id)
  }
  const store = await openUserDataDatabase(context)
  writeUserRecords(store, (): void => {
    const hidden = new Set<string>(collectLocalRows(store.querySqlSync('SELECT m.comic_id FROM shelf_memberships_all m ' +
      'JOIN shelf_categories c ON c.category_id = m.category_id WHERE c.is_private = 1'),
      (row: relationalStore.ResultSet): string => row.getString(0)))
    store.executeSync('DELETE FROM work_footprints')
    store.executeSync('DELETE FROM work_footprints_local')
    for (const event of rows) {
      // Without matching private membership a partial restore must not publish
      // formerly private history on the next sync. Only a later explicit removal
      // of a present category may re-enable sharing.
      const hiddenHere = hidden.has(event.comicId)
      putFootprint(store, event, event.localOnly === true || hiddenHere || hidden.has(footprintParent(event)),
        hiddenHere && (!event.localOnly || event.shareableAfterPrivacy === true))
    }
  })
}

export interface BackupPageBookmark extends PageBookmark {
  privateWork?: boolean
}

// The snapshot sees membership and pages together. A standalone restore must
// not publish previously private pages under a matching public work ID.
/** @throws 快照读取失败时中止导出，不能将失败视为空书签。 */
export function exportPageBookmarks(snapshot: relationalStore.Transaction): BackupPageBookmark[] {
  return collectLocalRows(snapshot.querySqlSync('SELECT ' + BOOKMARK_FIELDS +
    ', private_pending OR EXISTS (' + PRIVATE_FOOTPRINT_WORK + 'reader_page_bookmarks.comic_id) FROM reader_page_bookmarks'),
    (row: relationalStore.ResultSet): BackupPageBookmark => {
      const mark = readPageBookmark(row) as BackupPageBookmark
      if (row.getLong(14)) mark.privateWork = true
      return mark
    })
}

/** @throws 拒绝外部路径和非法索引，在恢复其他业务表之前完成校验。 */
export function validatePageBookmarks(rows: BackupPageBookmark[]): void {
  if (!Array.isArray(rows)) throw new Error('backup_content_invalid')
  const ids = new Set<string>()
  for (const row of rows) {
    if (!row || (row.privateWork !== undefined && typeof row.privateWork !== 'boolean') ||
      !validPageBookmarkId(row.id) || ids.has(row.id) ||
      typeof row.comicId !== 'string' || !row.comicId || typeof row.chapterId !== 'string' || !row.chapterId ||
      typeof row.chapterTitle !== 'string' || typeof row.note !== 'string' ||
      typeof row.pageKey !== 'string' || !row.pageKey || /[?\\]|:\/\/|^\//.test(row.pageKey) ||
      typeof row.pageUrlHash !== 'string' || !/^(?:[0-9a-f]{16})?$/.test(row.pageUrlHash) ||
      typeof row.entryPath !== 'string' || /^(?:\/|[a-z]+:)|\\|(?:^|\/)\.\.(?:\/|$)/i.test(row.entryPath) ||
      (row.dhash !== undefined && typeof row.dhash !== 'string') ||
      !Number.isSafeInteger(row.chapterIndex) || !Number.isSafeInteger(row.sourceIndex) ||
      !Number.isSafeInteger(row.pageCount) || row.sourceIndex < 0 || row.sourceIndex >= row.pageCount ||
      !Number.isSafeInteger(row.createdAt) || !Number.isSafeInteger(row.updatedAt)) {
      throw new Error('backup_content_invalid')
    }
    ids.add(row.id)
  }
}

// Capture membership before a full restore can replace the shelf. Never accept an image path from the package.
/** @throws 读取旧分类失败时停止恢复。 */
export async function privateBookmarkWorks(context: common.Context): Promise<Set<string>> {
  const store = await openUserDataDatabase(context)
  return new Set<string>(collectLocalRows(store.querySqlSync('SELECT DISTINCT comic_id FROM reader_page_bookmarks ' +
    'WHERE EXISTS (' + PRIVATE_FOOTPRINT_WORK + 'reader_page_bookmarks.comic_id)'),
    (row: relationalStore.ResultSet): string => row.getString(0)))
}

function sameBookmarkPage(old: PageBookmark, next: PageBookmark): boolean {
  return old.comicId === next.comicId && old.chapterId === next.chapterId && old.pageKey === next.pageKey &&
    old.pageUrlHash === next.pageUrlHash && old.entryPath === next.entryPath && old.sourceIndex === next.sourceIndex &&
    old.pageCount === next.pageCount && old.dhash === next.dhash
}

/** @throws 失败由业务事务及外层数据库检查点回滚。缩略图只在外层提交后回收。 */
export async function restorePageBookmarks(context: common.Context, rows: BackupPageBookmark[],
  privateBefore?: Set<string>): Promise<string[]> {
  validatePageBookmarks(rows)
  const store = await openUserDataDatabase(context)
  const oldPrivate = privateBefore ?? await privateBookmarkWorks(context)
  const obsolete = new Set<string>()
  writeUserRecords(store, (): void => {
    const images = new Map<string, PageBookmark>()
    const previous = store.querySqlSync('SELECT ' + BOOKMARK_FIELDS + ', thumb_path, private_pending FROM reader_page_bookmarks')
    try {
      while (previous.goToNextRow()) {
        const id = previous.getString(0)
        obsolete.add(id)
        const path = textColumn(previous, 14)
        if (!path || (previous.getLong(15) && !oldPrivate.has(previous.getString(1)))) continue
        const mark = readPageBookmark(previous)
        mark.thumbPath = path
        images.set(id, mark)
      }
    } finally {
      previous.close()
    }
    store.executeSync('DELETE FROM reader_page_bookmarks')
    for (const row of rows) {
      const hidden = store.querySqlSync(PRIVATE_FOOTPRINT_WORK + '?', [row.comicId])
      let isPrivate = false
      try {
        isPrivate = hidden.goToNextRow()
      } finally {
        hidden.close()
      }
      const old = images.get(row.id)
      let localThumb: string | undefined = undefined
      if (old && sameBookmarkPage(old, row) && isPrivate === (row.privateWork === true) &&
        oldPrivate.has(row.comicId) === isPrivate &&
        hasBookmarkImage(context.filesDir, row.id, old.thumbPath)) {
        localThumb = old.thumbPath
        obsolete.delete(row.id)
      }
      putPageBookmark(store, row, row.privateWork === true && !isPrivate, localThumb)
    }
  })
  return Array.from(obsolete)
}
