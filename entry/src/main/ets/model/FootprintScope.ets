import { relationalStore } from '@kit.ArkData'
import { footprintMarketName, syncCoverAddress, syncPublicLabel, validFootprintForm } from '../deviceSync/DeviceSyncData'
import { isSyncReplica } from '../deviceSync/DeviceSyncFacts'
import { FootprintEvent, PRIVATE_FOOTPRINT_PREFIX } from './FootprintTimeline'
import { LocalColumnValue, textColumn } from './LocalDataRows'
import { sharedShelfIdentity } from './ShelfSharedRows'

export const FOOTPRINT_FIELDS = 'event_id, visit_id, origin, form, comic_id, source_id, manga_id, title, source_name, ' +
  'cover_uri, chapter, started_at, ended_at, market_name'
export const PRIVATE_FOOTPRINT_WORK = 'SELECT 1 FROM shelf_memberships_all m INNER JOIN shelf_categories c ' +
  'ON c.category_id = m.category_id WHERE c.is_private = 1 AND m.comic_id = '
const STORAGE_FIELDS = FOOTPRINT_FIELDS + ', local_title, local_source_name, local_cover_uri, local_chapter'
const DISPLAY_FIELDS = 'event_id, visit_id, origin, form, comic_id, source_id, manga_id, ' +
  'COALESCE(local_title, title) AS title, COALESCE(local_source_name, source_name) AS source_name, ' +
  'COALESCE(local_cover_uri, cover_uri) AS cover_uri, COALESCE(local_chapter, chapter) AS chapter, started_at, ended_at, market_name'
const SLOTS = '?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?'

/** @throws 字段缺失时无法把这份快照当成完整数据。 */
export function readFootprintEvent(row: relationalStore.ResultSet): FootprintEvent {
  return { id: row.getString(0), visitId: row.getString(1), origin: row.getString(2), form: row.getString(3),
    comicId: row.getString(4), sourceId: row.getString(5), mangaId: row.getString(6), title: row.getString(7),
    sourceName: row.getString(8), coverUri: row.getString(9), chapter: row.getString(10),
    startedAt: row.getLong(11), endedAt: row.getLong(12), marketName: footprintMarketName(textColumn(row, 13)) }
}

// Both transports use the same business identity and public labels. The four
// local_* columns, like reader_source_history.cover_uri, are not in the AGC
// schema. They retain the original display values, including local artwork.
export function sharedFootprint(row: FootprintEvent): FootprintEvent | undefined {
  if (row.sourceId.startsWith(PRIVATE_FOOTPRINT_PREFIX) ||
    !sharedShelfIdentity(row.comicId, row.sourceId, row.mangaId) || !isSyncReplica(row.id) ||
    !isSyncReplica(row.visitId) || !isSyncReplica(row.origin) || !validFootprintForm(row.form) ||
    !Number.isSafeInteger(row.startedAt) || !Number.isSafeInteger(row.endedAt) || row.startedAt <= 0 ||
    row.endedAt < row.startedAt || row.endedAt > 4102444800000) return undefined
  return { id: row.id, visitId: row.visitId, origin: row.origin, form: row.form, comicId: row.comicId,
    sourceId: row.sourceId, mangaId: row.mangaId, title: syncPublicLabel(row.title.slice(0, 240), 240) || row.sourceId,
    sourceName: syncPublicLabel(row.sourceName.slice(0, 80), 80) || row.sourceId.slice(0, 80),
    coverUri: syncCoverAddress(row.coverUri) ?? '',
    chapter: row.startedAt === row.endedAt ? '' : syncPublicLabel(row.chapter.slice(0, 180), 180),
    startedAt: row.startedAt, endedAt: row.endedAt, marketName: footprintMarketName(row.marketName) }
}

function values(row: FootprintEvent, work: FootprintEvent): LocalColumnValue[] {
  return [row.id, row.visitId, row.origin, row.form, row.comicId, row.sourceId, row.mangaId, row.title,
    row.sourceName, row.coverUri, row.chapter, row.startedAt, row.endedAt, row.marketName ?? null,
    row.title === work.title ? null : work.title,
    row.sourceName === work.sourceName ? null : work.sourceName, row.coverUri === work.coverUri ? null : work.coverUri,
    row.chapter === work.chapter ? null : work.chapter]
}

const INSERT_PUBLIC = 'INSERT OR REPLACE INTO work_footprints (' + STORAGE_FIELDS + ') VALUES (' + SLOTS + ')'
const INSERT_HIDDEN = 'INSERT OR REPLACE INTO work_footprints_local (' + STORAGE_FIELDS + ', shareable) VALUES (' + SLOTS + ',1)'
const INSERT_LOCAL = 'INSERT OR REPLACE INTO work_footprints_local (' + STORAGE_FIELDS + ', shareable) VALUES (' + SLOTS + ',0)'

/** @throws 事务中任一行失败交由调用者回滚。 */
export function putFootprint(store: relationalStore.RdbStore, work: FootprintEvent, localOnly: boolean = false,
  shareableAfterPrivacy: boolean = false): boolean {
  const row = !localOnly || shareableAfterPrivacy ? sharedFootprint(work) : undefined
  if (row && localOnly) {
    store.executeSync(INSERT_HIDDEN, values(row, work))
    return false
  }
  store.executeSync(row ? INSERT_PUBLIC : INSERT_LOCAL, values(row ?? work, work))
  return row !== undefined
}

const PRIVATE_WORKS = 'SELECT m.comic_id FROM shelf_memberships_all m JOIN shelf_categories c ' +
  'ON m.category_id = c.category_id WHERE c.is_private = 1'
const HIDE = 'INSERT OR REPLACE INTO work_footprints_local (' + STORAGE_FIELDS + ', shareable) SELECT ' +
  STORAGE_FIELDS + ', 1 FROM work_footprints WHERE comic_id IN (' + PRIVATE_WORKS + ')'
const WITHDRAW = 'DELETE FROM work_footprints WHERE comic_id IN (' + PRIVATE_WORKS + ')'
const RESTORABLE = 'shareable = 1 AND NOT EXISTS (' + PRIVATE_FOOTPRINT_WORK + 'work_footprints_local.comic_id)'

/** Keep previously public events on this device when a category becomes
 * private. Check the committed membership again after shelf downloads, before
 * letting ArkData read the table. Local files never become eligible.
 * @throws 隐私范围不完整时停止本轮足迹同步。 */
export async function prepareCloudFootprints(store: relationalStore.RdbStore): Promise<void> {
  const transaction = await store.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
  try {
    const marker = await transaction.querySql("SELECT 1 FROM local_data_migrations WHERE name = 'library-relational-v1'")
    try {
      if (!marker.goToNextRow()) throw new Error('footprint_library_not_ready')
    } finally { marker.close() }
    await transaction.execute(HIDE)
    await transaction.execute(WITHDRAW)
    await transaction.execute('INSERT OR IGNORE INTO work_footprints (' + STORAGE_FIELDS + ') SELECT ' +
      STORAGE_FIELDS + ' FROM work_footprints_local WHERE ' + RESTORABLE)
    await transaction.execute('DELETE FROM work_footprints_local WHERE ' + RESTORABLE)
    await transaction.commit()
  } catch (error) {
    await transaction.rollback()
    throw error as Error
  }
}

/** @throws 分流或升级失败时整个建库事务回滚。 */
export async function splitFootprintScope(transaction: relationalStore.Transaction): Promise<void> {
  // v21 already split public and local events. Never stamp this phone's
  // model onto an old visit, which may have come from another installation.
  const columns = await transaction.querySql('PRAGMA table_info(work_footprints_local)')
  let split = false
  try {
    while (columns.goToNextRow()) {
      if (columns.getString(1) === 'market_name') return
      split = true
    }
  } finally { columns.close() }
  await transaction.execute('ALTER TABLE work_footprints ADD COLUMN market_name TEXT')
  if (split) {
    await transaction.execute('ALTER TABLE work_footprints_local ADD COLUMN market_name TEXT')
    await transaction.execute('DROP VIEW work_footprints_all')
  } else {
    await splitLegacyFootprints(transaction)
  }
  await transaction.execute('CREATE VIEW work_footprints_all AS SELECT ' + DISPLAY_FIELDS +
    ' FROM work_footprints UNION ALL SELECT ' + DISPLAY_FIELDS + ' FROM work_footprints_local l ' +
    'WHERE NOT EXISTS (SELECT 1 FROM work_footprints w WHERE w.event_id = l.event_id)')
}

/** @throws v20 的本机数据必须分流后才能注册华为云表。 */
async function splitLegacyFootprints(transaction: relationalStore.Transaction): Promise<void> {
  for (const column of ['local_title', 'local_source_name', 'local_cover_uri', 'local_chapter']) {
    await transaction.execute('ALTER TABLE work_footprints ADD COLUMN ' + column + ' TEXT')
  }
  await transaction.execute('CREATE TABLE work_footprints_local (' + FOOTPRINT_LAYOUT +
    ', market_name TEXT, local_title TEXT, local_source_name TEXT, local_cover_uri TEXT, local_chapter TEXT, shareable INTEGER NOT NULL)')
  await transaction.execute('CREATE INDEX footprint_local_time ON work_footprints_local (started_at DESC, event_id)')
  await transaction.execute('CREATE INDEX footprint_local_source ON work_footprints_local (source_id, started_at DESC, event_id)')
  await transaction.execute('CREATE INDEX footprint_local_work ON work_footprints_local (comic_id)')
  await transaction.execute('CREATE INDEX footprint_local_scope ON work_footprints_local (shareable, comic_id)')
  // Bound both the live cursor and the update batch. Never read through the
  // outer store while the schema transaction owns its write lock.
  let after = 0
  while (true) {
    const rows = await transaction.querySql('SELECT ' + FOOTPRINT_FIELDS +
      ', rowid FROM work_footprints WHERE rowid > ? ORDER BY rowid LIMIT 200', [after])
    const batch: FootprintEvent[] = []
    try {
      while (rows.goToNextRow()) {
        batch.push(readFootprintEvent(rows))
        after = rows.getLong(14)
      }
    } finally { rows.close() }
    for (const work of batch) {
      const row = sharedFootprint(work)
      if (!row) {
        await transaction.execute(INSERT_LOCAL, values(work, work))
        await transaction.execute('DELETE FROM work_footprints WHERE event_id = ?', [work.id])
      } else if (row.coverUri !== work.coverUri || row.title !== work.title ||
        row.sourceName !== work.sourceName || row.chapter !== work.chapter) {
        await transaction.execute('UPDATE work_footprints SET local_title = title, local_source_name = source_name, ' +
          'local_cover_uri = cover_uri, local_chapter = chapter, title = ?, source_name = ?, cover_uri = ?, chapter = ? ' +
          'WHERE event_id = ?', [row.title, row.sourceName, row.coverUri, row.chapter, row.id])
      }
    }
    if (batch.length < 200) break
  }
  await transaction.execute(HIDE)
  await transaction.execute(WITHDRAW)
}

export const FOOTPRINT_LAYOUT = 'event_id TEXT PRIMARY KEY NOT NULL, visit_id TEXT NOT NULL, origin TEXT NOT NULL, ' +
  'form TEXT NOT NULL, comic_id TEXT NOT NULL, source_id TEXT NOT NULL, manga_id TEXT NOT NULL, title TEXT NOT NULL, ' +
  'source_name TEXT NOT NULL, cover_uri TEXT NOT NULL, chapter TEXT NOT NULL, started_at INTEGER NOT NULL, ended_at INTEGER NOT NULL'
