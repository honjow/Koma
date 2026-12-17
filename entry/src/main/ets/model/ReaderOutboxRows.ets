import type { relationalStore } from '@kit.ArkData'
import type { SyncRecentValue } from '../deviceSync/DeviceSyncData'
import type { SyncEditKind, SyncVersion } from '../deviceSync/DeviceSyncFacts'
import type { SyncCaptureId, SyncCapturedReadingEdit, SyncReadingActionCapture, SyncReadingCapture,
  SyncReadingPositionId, SyncReadingSource } from '../deviceSync/DeviceSyncSignals'
import type { ReaderSessionDocumentSnapshot } from './ReaderSessionStore'
import { booleanValue, collectLocalRows, integerColumn, LocalColumnValue, LocalDataReader, LocalDataRows, LocalRowBlocks,
  textColumn } from './LocalDataRows'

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
class OutboxTable<T> extends LocalDataRows<T> {
  readonly image: LocalRowBlocks

  constructor(table: string, keys: string[], fields: string[], order: string,
    encode: (record: T) => LocalColumnValue[], decode: (row: relationalStore.ResultSet) => T) {
    super(table, keys, fields, order, encode, decode)
    this.image = new LocalRowBlocks(table, keys.concat(fields), {
      integers: ['list_order', 'page_index', 'total_pages', 'completed', 'saved_at', 'recent_saved_at',
        'recent_page_index', 'vector_order', 'sequence', 'action_order', 'edit_order'],
      nullable: fields.filter((name: string): boolean => name.startsWith('recent_')),
    })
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

const OUTBOX_TABLES: LocalRowBlocks[] = [positionCaptures.image, positionVersions.image, positionActions.image,
  actionCaptures.image, actionEdits.image, actionVersions.image]

/** An image exists only for one large commit. Nothing is cached on disk or
 * added to the recovery journal. NULL in place of a row requires the ordinary
 * comparison, including when just one operation is too large for a block.
 * @throws 查询结果不完整时不得据此确认待发队列。 */
export function readOutboxImage(store: LocalDataReader, draft: ReaderSessionDocumentSnapshot): string[] | undefined {
  // The six range cursors cost more on small queues. Use the draft's size
  // only to choose a query. Both variants still read the entire live queue.
  const large = (draft.syncPositions?.length ?? 0) + (draft.syncActions?.length ?? 0) >= 3072
  const blocks: string[] = []
  for (const table of OUTBOX_TABLES) {
    if (!table.appendTable(store, blocks, large)) return undefined
  }
  return blocks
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

/** @throws 任一关联行删除失败时由外层事务回滚。 */
function deleteCaptures<T extends SyncCaptureId, E, V>(store: relationalStore.RdbStore, removed: Map<string, string[]>,
  captures: LocalDataRows<OrderedCapture<T>>, edits: LocalDataRows<E>, versions: LocalDataRows<V>): void {
  removed.forEach((ids: string[], space: string): void => {
    for (let at = 0; at < ids.length; at += 200) {
      const batch = ids.slice(at, at + 200)
      const filter = 'capture_id IN (' + batch.map((): string => '?').join(', ') + ')'
      versions.removeByColumn(store, 'space', space, filter, batch)
      edits.removeByColumn(store, 'space', space, filter, batch)
      captures.removeByColumn(store, 'space', space, filter, batch)
    }
  })
}

// A decoded legacy row can change on write (a nonzero boolean, a partial
// recent value or a number outside the range of an exact ArkTS integer).
// Such rows still go through the original capture encoder.
const SAFE_INTEGER = ' BETWEEN -9007199254740991 AND 9007199254740991'
const POSITION_SHAPE = 'completed IN (0, 1) AND page_index' + SAFE_INTEGER + ' AND total_pages' + SAFE_INTEGER +
  ' AND saved_at' + SAFE_INTEGER + ' AND ((recent_chapter_id IS NULL AND coalesce(recent_chapter_title, ' +
  'recent_title, recent_source_name, recent_source_version, recent_saved_at, recent_page_index, recent_work_url) ' +
  'IS NULL) OR (recent_chapter_id IS NOT NULL AND recent_chapter_title IS NOT NULL AND recent_title IS NOT NULL ' +
  'AND recent_source_name IS NOT NULL AND recent_saved_at' + SAFE_INTEGER +
  ' AND (recent_page_index IS NULL OR recent_page_index' + SAFE_INTEGER + ')))'

const ORDER_BATCH = 128

/** @throws 重排失败时与删除一起回滚。 */
function shiftOrders(store: relationalStore.RdbStore, table: string, count: number, orders: number[]): void {
  // Shift retained ranges left once, from low to high orders. Consecutive
  // receipts share one range. Batch scattered gaps to bound the number
  // of statements and parameters without rebuilding unrelated children.
  let i = 0
  while (i < orders.length) {
    const start = orders[i]
    const cases: string[] = []
    const args: number[] = []
    let offset = 0
    let end = start
    while (i < orders.length && cases.length < ORDER_BATCH) {
      const removed = orders[i++]
      const next = orders[i] ?? count
      if (removed + 1 === next) continue
      if (offset > 0) {
        cases.push('WHEN list_order < ? THEN ?')
        args.push(end, offset)
      }
      offset = i
      end = next
    }
    if (offset === 0) continue
    const shift = cases.length === 0 ? '?' : 'CASE ' + cases.join(' ') + ' ELSE ? END'
    args.push(offset, start, end)
    store.executeSync('UPDATE ' + table + ' SET list_order = list_order - ' + shift +
      ' WHERE list_order > ? AND list_order < ?', args)
  }
}

/** A sparse or duplicate order must be rewritten from the verified snapshot.
 * @throws 不完整结果不能作为调整队列顺序的依据。 */
function orderedCount(store: relationalStore.RdbStore, table: string, valid: string): number {
  const counts = collectLocalRows(store.querySqlSync(
    'SELECT CASE WHEN count(*) = 0 THEN 0 WHEN min(list_order) = 0 AND max(list_order) = count(*) - 1 ' +
    'AND count(DISTINCT CASE WHEN ' + valid + ' THEN list_order END) = count(*) ' +
    'THEN count(*) ELSE -1 END FROM ' + table),
    (row: relationalStore.ResultSet): number => row.getLong(0), true)
  if (counts.length !== 1) throw new Error('incomplete_local_rows')
  return counts[0]
}

/** @throws 读取顺序失败时不得发布当次修改。 */
export function orderedCaptureCount(store: relationalStore.RdbStore, queue: 'positions' | 'actions'): number {
  return orderedCount(store, queue === 'positions' ? POSITION_TABLE : ACTION_TABLE, "typeof(list_order) = 'integer'")
}

/** Only a filter of the exact immutable input may reuse the child rows.
 * If an item was edited, inserted or reordered, replace the snapshot instead.
 * @throws 删除或重排失败时由调用方回滚同步事务。 */
function pruneVerified<T extends SyncCaptureId, E, V>(store: relationalStore.RdbStore, before: T[], after: T[],
  table: string, captures: OutboxTable<OrderedCapture<T>>, edits: LocalDataRows<E>, versions: LocalDataRows<V>): boolean {
  if (before === after) return true
  if (after.length === 0) {
    versions.replace(store, [])
    edits.replace(store, [])
    captures.replace(store, [])
    return true
  }
  // Do not collect a second copy of a long list of deleted captures.
  // Once the gaps would need more than eight scans, upsert the survivors.
  const removed = new Map<string, string[]>()
  const orders: number[] = []
  let gaps = 0
  let retained = 0
  let canShift = after.length >= 2 * (before.length - after.length)
  for (let i = 0; i < before.length; i++) {
    const row = before[i]
    if (row === after[retained]) {
      retained++
      continue
    }
    const ids = removed.get(row.space)
    if (ids === undefined) removed.set(row.space, [row.id])
    else ids.push(row.id)
    if (canShift) {
      if (orders[orders.length - 1] !== i - 1) gaps++
      if (gaps > 8 * ORDER_BATCH) canShift = false
      else orders.push(i)
    }
  }
  if (retained !== after.length) return false
  if (removed.size === 0) return true
  const valid = table === POSITION_TABLE ? captures.image.validTypes + ' AND ' + POSITION_SHAPE :
    captures.image.validTypes
  const shift = canShift && orderedCount(store, table, valid) === before.length
  deleteCaptures(store, removed, captures, edits, versions)
  if (shift) {
    shiftOrders(store, table, before.length, orders)
    return true
  }
  captures.putMany(store, after.map((capture: T, order: number): OrderedCapture<T> => ({ order, capture })))
  return true
}

export interface ReaderTurnEdits {
  positions?: ReaderCaptureEdits
  actions?: ReaderCaptureEdits
}

interface RemovedCapture extends SyncCaptureId {
  order: number
}

/** A scoped turn only supersedes its own chapter in the same space and
 * consumes receipts by capture ID. No position payload or action vector is
 * needed to decide which older captures survive. Full saves still replace. */
export class ReaderCaptureEdits {
  readonly removed: RemovedCapture[] = []
  retained: number = 0

  /** Reflect a queue that may have finished loading while this turn was staged.
   * Never publish the suffix alone as a complete in-memory queue. */
  merge<T extends SyncCaptureId>(previous: T[], appended: T[]): T[] | undefined {
    if (this.retained === 0) return appended
    if (previous.length !== this.retained + this.removed.length) return undefined
    let next = 0
    const result: T[] = []
    for (let i = 0; i < previous.length; i++) {
      const row = this.removed[next]
      if (row !== undefined && i === row.order) {
        if (row.space !== previous[i].space || row.id !== previous[i].id) return undefined
        next++
      } else {
        result.push(previous[i])
      }
    }
    return result.concat(appended)
  }

  /** @throws 任何一列或一条关联数据写入失败时一起回滚。 */
  remove<T extends SyncCaptureId, E, V>(store: relationalStore.RdbStore, table: string,
    captures: LocalDataRows<OrderedCapture<T>>, edits: LocalDataRows<E>, versions: LocalDataRows<V>): void {
    const ids = new Map<string, string[]>()
    const orders: number[] = []
    for (const row of this.removed) {
      orders.push(row.order)
      const group = ids.get(row.space)
      if (group === undefined) ids.set(row.space, [row.id])
      else group.push(row.id)
    }
    deleteCaptures(store, ids, captures, edits, versions)
    shiftOrders(store, table, this.retained + orders.length, orders)
  }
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
    return pruneVerified(store, before.syncPositions, after.syncPositions, POSITION_TABLE,
      positionCaptures, positionActions, positionVersions) &&
      pruneVerified(store, before.syncActions, after.syncActions, ACTION_TABLE,
        actionCaptures, actionEdits, actionVersions)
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
  replace(store: relationalStore.RdbStore, change?: ReaderTurnEdits): void {
    const turn = change?.positions
    if (turn === undefined || turn.retained === 0) {
      positionCaptures.replace(store, this.positions)
      positionVersions.replace(store, this.positionVersions)
      positionActions.replace(store, this.positionActions)
    } else {
      turn.remove(store, POSITION_TABLE, positionCaptures, positionActions, positionVersions)
      positionCaptures.putMany(store, this.positions.map((row: OrderedCapture<SyncReadingCapture>):
        OrderedCapture<SyncReadingCapture> => ({ order: row.order + turn.retained, capture: row.capture })))
      positionVersions.putMany(store, this.positionVersions)
      positionActions.putMany(store, this.positionActions)
    }
    if (this.keepActions) return
    const actions = change?.actions
    if (actions !== undefined && actions.retained > 0) {
      actions.remove(store, ACTION_TABLE, actionCaptures, actionEdits, actionVersions)
      return
    }
    if (actions !== undefined) {
      actionVersions.replace(store, [])
      actionEdits.replace(store, [])
      actionCaptures.replace(store, [])
      return
    }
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
