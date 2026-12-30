/** Whole-database JSON belongs exclusively to explicit backup export.
 * Import, sync and recovery must use their RDB owners and record scopes. */
import { common } from '@kit.AbilityKit'
import { relationalStore } from '@kit.ArkData'
import { validFootprintForm } from '../deviceSync/DeviceSyncData'
import { isSyncReplica } from '../deviceSync/DeviceSyncFacts'
import { FOOTPRINT_FIELDS, PRIVATE_FOOTPRINT_WORK, readFootprintEvent, putFootprint } from './FootprintScope'
import { FootprintEvent, footprintParent } from './FootprintTimeline'
import { collectLocalRows } from './LocalDataRows'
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
