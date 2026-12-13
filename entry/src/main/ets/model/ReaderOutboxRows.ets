import type { relationalStore } from '@kit.ArkData'
import type { SyncRecentValue } from '../deviceSync/DeviceSyncData'
import type { SyncEditKind, SyncVersion } from '../deviceSync/DeviceSyncFacts'
import type { SyncCaptureId, SyncCapturedReadingEdit, SyncReadingActionCapture, SyncReadingCapture,
  SyncReadingSource } from '../deviceSync/DeviceSyncSignals'
import type { ReaderSessionDocumentSnapshot } from './ReaderSessionStore'
import { booleanValue, integerColumn, LocalColumnValue, LocalDataReader, LocalDataRows, textColumn } from './LocalDataRows'

export function outboxChunks<T>(rows: T[]): string[] {
  const chunks: string[] = []
  for (let start = 0; start < rows.length; start += 64) {
    chunks.push(JSON.stringify(rows.slice(start, start + 64)))
  }
  return chunks
}

interface OrderedCapture<T> {
  order: number
  capture: T
}

interface PositionVersionRow extends SyncVersion {
  space: string
  id: string
  field: string
  order: number
}

interface RelatedActionRow {
  space: string
  id: string
  order: number
  actionId: string
}

interface ActionEditRow {
  space: string
  id: string
  order: number
  edit: SyncCapturedReadingEdit
}

interface ActionVersionRow extends SyncVersion {
  space: string
  id: string
  editOrder: number
  order: number
}

// These six device-local tables store only text, integers and NULL. Compare
// full rows including order and parent keys from the draft's read transaction.
// Rebuilding identical rows may change rowids, so a mismatch still needs
// the original logical comparison.
interface OutboxTableImage {
  appendBlocks(store: LocalDataReader, blocks: string[]): boolean
}

class OutboxTable<T> extends LocalDataRows<T> implements OutboxTableImage {
  private readonly blockSelect: string

  constructor(table: string, keys: string[], fields: string[], order: string,
    encode: (record: T) => LocalColumnValue[], decode: (row: relationalStore.ResultSet) => T) {
    super(table, keys, fields, order, encode, decode)
    const names = keys.concat(fields)
    // Don't use SQLite's decimal conversion as proof for REAL values. Bound
    // the aggregate before returning it through the ArkData result window.
    const valid = names.map((name: string): string =>
      "typeof(" + name + ") NOT IN ('real','blob')").join(' AND ')
    const row = 'json_array(rowid, ' + names.join(', ') + ')'
    this.blockSelect = 'SELECT json_group_array(CASE WHEN ' + valid + ' AND length(CAST(' +
      row + ' AS BLOB)) <= 8192 THEN ' + row + ' END) FROM ' + table + ' GROUP BY rowid / 64 ORDER BY rowid / 64'
  }

  /** @throws 短读、读取或关闭失败时中止复核，不用部分结果继续提交。 */
  appendBlocks(store: LocalDataReader, blocks: string[]): boolean {
    let rows: relationalStore.ResultSet
    try {
      rows = store.querySqlSync(this.blockSelect)
    } catch (_error) {
      // A store without JSON aggregation still has the ordinary row reader.
      return false
    }
    const start = blocks.length
    try {
      while (rows.goToNextRow()) {
        const block = rows.getString(0)
        if (block.length === 0) throw new Error('incomplete_local_rows')
        blocks.push(block)
      }
      if (blocks.length - start !== rows.rowCount) throw new Error('incomplete_local_rows')
    } finally {
      rows.close()
    }
    blocks.push('') // Separate tables, including empty ones.
    return true
  }
}

const POSITION_TABLE = 'reader_outbox_positions'
const ACTION_TABLE = 'reader_outbox_actions'

const positionCaptures = new OutboxTable<OrderedCapture<SyncReadingCapture>>(POSITION_TABLE, ['space', 'capture_id'],
  ['list_order', 'source_id', 'source_work_id', 'comic_id', 'chapter_id', 'page_index', 'total_pages', 'completed',
    'saved_at', 'recent_chapter_id', 'recent_chapter_title', 'recent_title', 'recent_source_name', 'recent_source_version',
    'recent_saved_at', 'recent_page_index', 'recent_work_url'], 'list_order',
  (record: OrderedCapture<SyncReadingCapture>): LocalColumnValue[] => {
    const capture = record.capture
    const recent = capture.recent
    return [capture.space, capture.id, record.order, capture.source, capture.work,
      capture.comicId, capture.chapterId, capture.page, capture.total, booleanValue(capture.complete),
      capture.date, recent?.chapter ?? null, recent?.chapterTitle ?? null, recent?.title ?? null,
      recent?.sourceName ?? null, recent?.sourceVersion ?? null, recent?.date ?? null, recent?.savedPage ?? null,
      recent?.workUrl ?? null]
  },
  (row: relationalStore.ResultSet): OrderedCapture<SyncReadingCapture> => {
    const recent: SyncRecentValue | undefined = row.isColumnNull(11) ? undefined : {
      chapter: row.getString(11), chapterTitle: row.getString(12), title: row.getString(13), sourceName: row.getString(14),
      sourceVersion: textColumn(row, 15), date: row.getLong(16), savedPage: integerColumn(row, 17), workUrl: textColumn(row, 18),
    }
    return { order: row.getLong(2), capture: {
      space: row.getString(0), id: row.getString(1), source: row.getString(3), work: row.getString(4),
      comicId: row.getString(5), chapterId: row.getString(6), page: row.getLong(7), total: row.getLong(8),
      complete: row.getLong(9) !== 0, date: row.getLong(10), recent, observedActions: [], positionSeen: [],
      recentSeen: [], recentCleared: [], readSeen: [],
    } }
  })

const positionVersions = new OutboxTable<PositionVersionRow>('reader_outbox_position_versions',
  ['space', 'capture_id', 'field_kind', 'vector_order'], ['replica', 'sequence'], 'space, capture_id, field_kind, vector_order',
  (row: PositionVersionRow): LocalColumnValue[] => [row.space, row.id, row.field, row.order, row.replica, row.sequence],
  (row: relationalStore.ResultSet): PositionVersionRow => ({
    space: row.getString(0), id: row.getString(1), field: row.getString(2), order: row.getLong(3),
    replica: row.getString(4), sequence: row.getLong(5),
  }))

const positionActions = new OutboxTable<RelatedActionRow>('reader_outbox_position_observed_actions',
  ['space', 'capture_id', 'action_order'], ['action_id'], 'space, capture_id, action_order',
  (row: RelatedActionRow): LocalColumnValue[] => [row.space, row.id, row.order, row.actionId],
  (row: relationalStore.ResultSet): RelatedActionRow => ({
    space: row.getString(0), id: row.getString(1), order: row.getLong(2), actionId: row.getString(3),
  }))

const actionCaptures = new OutboxTable<OrderedCapture<SyncReadingActionCapture>>(ACTION_TABLE, ['space', 'capture_id'],
  ['list_order', 'source_id', 'source_work_id', 'chapter_id'], 'list_order',
  (record: OrderedCapture<SyncReadingActionCapture>): LocalColumnValue[] => [
    record.capture.space, record.capture.id, record.order, record.capture.source,
    record.capture.work, record.capture.chapterId,
  ],
  (row: relationalStore.ResultSet): OrderedCapture<SyncReadingActionCapture> => ({
    order: row.getLong(2),
    capture: { space: row.getString(0), id: row.getString(1), source: row.getString(3),
      work: row.getString(4), chapterId: row.getString(5), edits: [] },
  }))

// edit_key/value are WebDAV operation fields. Business reading state lives in
// its own tables. Reconstructing an operation from state would lose its intent.
const actionEdits = new OutboxTable<ActionEditRow>('reader_outbox_action_edits',
  ['space', 'capture_id', 'edit_order'], ['edit_key', 'edit_kind', 'edit_value'], 'space, capture_id, edit_order',
  (row: ActionEditRow): LocalColumnValue[] => [row.space, row.id, row.order, row.edit.key, row.edit.kind, row.edit.value],
  (row: relationalStore.ResultSet): ActionEditRow => ({
    space: row.getString(0), id: row.getString(1), order: row.getLong(2),
    edit: { key: row.getString(3), kind: row.getString(4) as SyncEditKind, value: row.getString(5), observed: [] },
  }))

const actionVersions = new OutboxTable<ActionVersionRow>('reader_outbox_action_versions',
  ['space', 'capture_id', 'edit_order', 'vector_order'], ['replica', 'sequence'], 'space, capture_id, edit_order, vector_order',
  (row: ActionVersionRow): LocalColumnValue[] => [row.space, row.id, row.editOrder, row.order, row.replica, row.sequence],
  (row: relationalStore.ResultSet): ActionVersionRow => ({
    space: row.getString(0), id: row.getString(1), editOrder: row.getLong(2), order: row.getLong(3),
    replica: row.getString(4), sequence: row.getLong(5),
  }))

const OUTBOX_TABLES: OutboxTableImage[] = [positionCaptures, positionVersions, positionActions,
  actionCaptures, actionEdits, actionVersions]

/** An image exists only for one large commit. Nothing is cached on disk or
 * added to the recovery journal. NULL in place of a row requires the ordinary
 * comparison, including when just one operation is too large for a block.
 * @throws 查询结果不完整时不得据此确认待发队列。 */
export function readOutboxImage(store: LocalDataReader): string[] | undefined {
  const blocks: string[] = []
  for (const table of OUTBOX_TABLES) {
    if (!table.appendBlocks(store, blocks)) return undefined
  }
  return blocks
}

/** @throws 后台快照块损坏时拒绝本轮草稿。 */
export function usableOutboxImage(blocks: string[]): boolean {
  for (const block of blocks) {
    if (block.length === 0) continue
    const rows = JSON.parse(block) as (LocalColumnValue[] | null)[]
    if (!Array.isArray(rows) || rows.length === 0 ||
      rows.some((row: LocalColumnValue[] | null): boolean => !Array.isArray(row))) return false
  }
  return true
}

function positionVector(row: SyncReadingCapture, field: string): SyncVersion[] {
  if (field === 'position') return row.positionSeen
  if (field === 'recent') return row.recentSeen
  if (field === 'cleared') return row.recentCleared
  return row.readSeen
}

function captureKey(space: string, id: string): string {
  return JSON.stringify([space, id])
}

/** Only a filter of the exact immutable input may reuse the child rows.
 * If an item was edited, inserted or reordered, replace the snapshot instead.
 * @throws 删除或重排失败时由调用方回滚同步事务。 */
function pruneVerified<T extends SyncCaptureId, E, V>(store: relationalStore.RdbStore, before: T[], after: T[],
  captures: LocalDataRows<OrderedCapture<T>>, edits: LocalDataRows<E>, versions: LocalDataRows<V>): boolean {
  if (before === after) return true
  if (after.length === 0) {
    versions.replace(store, [])
    edits.replace(store, [])
    captures.replace(store, [])
    return true
  }
  const removed = new Map<string, string[]>()
  let retained = 0
  for (const row of before) {
    if (row === after[retained]) {
      retained++
      continue
    }
    const ids = removed.get(row.space)
    if (ids === undefined) removed.set(row.space, [row.id])
    else ids.push(row.id)
  }
  if (retained !== after.length) return false
  if (removed.size === 0) return true
  removed.forEach((ids: string[], space: string): void => {
    for (let at = 0; at < ids.length; at += 200) {
      const batch = ids.slice(at, at + 200)
      const filter = 'capture_id IN (' + batch.map((): string => '?').join(', ') + ')'
      versions.removeByColumn(store, 'space', space, filter, batch)
      edits.removeByColumn(store, 'space', space, filter, batch)
      captures.removeByColumn(store, 'space', space, filter, batch)
    }
  })
  captures.putMany(store, after.map((capture: T, order: number): OrderedCapture<T> => ({ order, capture })))
  return true
}

export class ReaderOutboxRows {
  private readonly positions: OrderedCapture<SyncReadingCapture>[]
  private readonly actions: OrderedCapture<SyncReadingActionCapture>[]
  private readonly positionVersions: PositionVersionRow[] = []
  private readonly positionActions: RelatedActionRow[] = []
  private readonly actionEdits: ActionEditRow[] = []
  private readonly actionVersions: ActionVersionRow[] = []

  private readonly keepActions: boolean

  /** Called in the same synchronous commit that rechecked the full before image.
   * @throws 任一侧失败时不得单独发布另一侧或回执。 */
  static pruneAfterCheck(store: relationalStore.RdbStore, before: ReaderSessionDocumentSnapshot,
    after: ReaderSessionDocumentSnapshot): boolean {
    if (before.syncPositions === undefined || before.syncActions === undefined ||
      after.syncPositions === undefined || after.syncActions === undefined) return false
    return pruneVerified(store, before.syncPositions, after.syncPositions, positionCaptures, positionActions, positionVersions) &&
      pruneVerified(store, before.syncActions, after.syncActions, actionCaptures, actionEdits, actionVersions)
  }

  constructor(positions: SyncReadingCapture[], actions: SyncReadingActionCapture[], keepActions: boolean = false) {
    this.keepActions = keepActions
    this.positions = positions.map((capture: SyncReadingCapture, order: number): OrderedCapture<SyncReadingCapture> => {
      for (const field of ['position', 'recent', 'cleared', 'read']) {
        positionVector(capture, field)?.forEach((version: SyncVersion, index: number): void => {
          this.positionVersions.push({ space: capture.space, id: capture.id, field, order: index,
            replica: version.replica, sequence: version.sequence })
        })
      }
      capture.observedActions?.forEach((actionId: string, index: number): void => {
        this.positionActions.push({ space: capture.space, id: capture.id, order: index, actionId })
      })
      return { order, capture }
    })
    this.actions = keepActions ? [] : actions.map((capture: SyncReadingActionCapture, order: number): OrderedCapture<SyncReadingActionCapture> => {
      capture.edits?.forEach((edit: SyncCapturedReadingEdit, editOrder: number): void => {
        this.actionEdits.push({ space: capture.space, id: capture.id, order: editOrder, edit })
        edit.observed.forEach((version: SyncVersion, index: number): void => {
          this.actionVersions.push({ space: capture.space, id: capture.id, editOrder, order: index,
            replica: version.replica, sequence: version.sequence })
        })
      })
      return { order, capture }
    })
  }

  /** @throws 待同步阅读数据写入失败时向迁移事务所有者传播。 */
  async importRows(transaction: relationalStore.Transaction): Promise<void> {
    await positionCaptures.importRows(transaction, this.positions)
    await positionVersions.importRows(transaction, this.positionVersions)
    await positionActions.importRows(transaction, this.positionActions)
    await actionCaptures.importRows(transaction, this.actions)
    await actionEdits.importRows(transaction, this.actionEdits)
    await actionVersions.importRows(transaction, this.actionVersions)
  }

  /** @throws 待同步阅读数据替换失败时向调用者传播。 */
  replace(store: relationalStore.RdbStore): void {
    positionCaptures.replace(store, this.positions)
    positionVersions.replace(store, this.positionVersions)
    positionActions.replace(store, this.positionActions)
    if (this.keepActions) return
    actionCaptures.replace(store, this.actions)
    actionEdits.replace(store, this.actionEdits)
    actionVersions.replace(store, this.actionVersions)
  }
}

// A resume request includes whole-work actions as well as every chapter.
// Child rows share the full primary key; capture IDs alone can repeat across spaces.
/** @throws 读取不完整时中止本次同步检查。 */
function captureRows<T>(store: LocalDataReader, rows: LocalDataRows<T>, focus?: SyncReadingSource, parent?: string): T[] {
  if (focus === undefined) return rows.readComplete(store)
  const work = 'source_id = ? AND source_work_id = ?'
  const filter = parent === undefined ? work :
    '(space, capture_id) IN (SELECT space, capture_id FROM ' + parent + ' WHERE ' + work + ')'
  return rows.readComplete(store, filter, [focus.source, focus.work])
}

/** @throws 查询失败或记录关联不完整时向调用者传播，不把失败视为空队列。 */
export function readPositionOutbox(store: LocalDataReader, focus?: SyncReadingSource): SyncReadingCapture[] {
  const captures = captureRows(store, positionCaptures, focus)
    .map((record: OrderedCapture<SyncReadingCapture>): SyncReadingCapture => record.capture)
  const byId = new Map<string, SyncReadingCapture>()
  for (const capture of captures) byId.set(captureKey(capture.space, capture.id), capture)
  for (const row of captureRows(store, positionVersions, focus, POSITION_TABLE)) {
    const capture = byId.get(captureKey(row.space, row.id))
    if (capture === undefined) throw new Error('reader_outbox_orphan_position_version')
    positionVector(capture, row.field).push({ replica: row.replica, sequence: row.sequence })
  }
  for (const row of captureRows(store, positionActions, focus, POSITION_TABLE)) {
    const capture = byId.get(captureKey(row.space, row.id))
    if (capture === undefined) throw new Error('reader_outbox_orphan_position_action')
    capture.observedActions.push(row.actionId)
  }
  return captures
}

/** @throws 查询失败或记录关联不完整时向调用者传播，不把失败视为空队列。 */
export function readActionOutbox(store: LocalDataReader, focus?: SyncReadingSource): SyncReadingActionCapture[] {
  const captures = captureRows(store, actionCaptures, focus)
    .map((record: OrderedCapture<SyncReadingActionCapture>): SyncReadingActionCapture => record.capture)
  const byId = new Map<string, SyncReadingActionCapture>()
  for (const capture of captures) byId.set(captureKey(capture.space, capture.id), capture)
  for (const row of captureRows(store, actionEdits, focus, ACTION_TABLE)) {
    const capture = byId.get(captureKey(row.space, row.id))
    if (capture === undefined) throw new Error('reader_outbox_orphan_action_edit')
    capture.edits.push(row.edit)
  }
  for (const row of captureRows(store, actionVersions, focus, ACTION_TABLE)) {
    const capture = byId.get(captureKey(row.space, row.id))
    const edit = capture?.edits[row.editOrder]
    if (edit === undefined) throw new Error('reader_outbox_orphan_action_version')
    edit.observed.push({ replica: row.replica, sequence: row.sequence })
  }
  return captures
}
