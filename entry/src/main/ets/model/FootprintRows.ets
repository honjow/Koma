import { relationalStore } from '@kit.ArkData'
import { collectLocalRows, LocalColumnValue, textColumn } from './LocalDataRows'
import { footprintMarketName } from '../deviceSync/DeviceSyncData'
import { hasUserDataMigration } from './UserDataDatabase'
import { FootprintEvent, FootprintPage, FootprintSource, footprintDayStart, footprintMinute, footprintTimeline,
  footprintWeekStart, PRIVATE_FOOTPRINT_PREFIX } from './FootprintTimeline'
import { FOOTPRINT_FIELDS as FIELDS, PRIVATE_FOOTPRINT_WORK as PRIVATE_WORK, readFootprintEvent as readEvent } from './FootprintScope'

// Recheck membership for every page, clear and publication. Even an unlocked
// private category must not populate the ordinary public timeline.
function visibleFootprint(table: string): string {
  const locator = table + '.manga_id'
  const parent = 'substr(' + locator + ', 1, instr(' + locator + ', char(10)) - 1)'
  return 'NOT EXISTS (' + PRIVATE_WORK + table + '.comic_id)' +
    " AND (" + table + ".source_id <> '" + PRIVATE_FOOTPRINT_PREFIX + "webdav' OR NOT EXISTS (" + PRIVATE_WORK + parent + '))'
}
const VISIBLE = visibleFootprint('f')
const FROM_VISIBLE = ' FROM work_footprints_all f WHERE ' + VISIBLE
const BATCH = 200

export interface FootprintDevice {
  origin: string
  paused: boolean
}

export interface FootprintModel {
  origin: string
  form: string
  marketName?: string
  number?: number
}

/** The latest named event identifies older visits from that installation
 * for display only. Never rewrite an old event or its sync receipt to add a
 * name. Use all visible sources so filtering or paging cannot renumber a phone.
 * @throws 隐私归属或设备来源无法核对时不发布本批数据。 */
export function footprintModels(store: relationalStore.RdbStore, local: string): FootprintModel[] {
  checkFootprintScope(store)
  const models = collectLocalRows(store.querySqlSync('SELECT origin, form, market_name, ' +
    'MAX(CASE WHEN market_name IS NULL THEN 0 ELSE started_at END)' + FROM_VISIBLE +
    ' AND origin <> ? GROUP BY origin ORDER BY origin', [local]), (r: relationalStore.ResultSet): FootprintModel =>
    ({ origin: r.getString(0), form: r.getString(1), marketName: footprintMarketName(textColumn(r, 2)) }), true)
  const previous = new Map<string, FootprintModel>()
  for (const model of models) {
    const key = model.form + ':' + (model.marketName ?? '').toLowerCase()
    const last = previous.get(key)
    if (last) {
      last.number = last.number ?? 1
      model.number = last.number + 1
    }
    previous.set(key, model)
  }
  return models
}

/** @throws 设置不可读时停止记录，不能按默认开启处理。 */
export function readFootprintDevice(store: relationalStore.RdbStore): FootprintDevice {
  return collectLocalRows(store.querySqlSync('SELECT origin, paused FROM footprint_device WHERE id = 1'),
    (r: relationalStore.ResultSet): FootprintDevice => ({ origin: r.getString(0), paused: r.getLong(1) !== 0 }),
    true)[0] ?? { origin: '', paused: false }
}

/** @throws 不得在分类尚未准备好时把隐私书当成公开作品。 */
export function checkFootprintScope(store: relationalStore.RdbStore): void {
  if (!hasUserDataMigration(store, 'library-relational-v1')) throw new Error('footprint_library_not_ready')
}

/** @throws 分类读取失败时不记录。 */
export function publicFootprintWork(store: relationalStore.RdbStore, comicId: string): boolean {
  checkFootprintScope(store)
  return collectLocalRows(store.querySqlSync(PRIVATE_WORK + '? LIMIT 1', [comicId]),
    (_row: relationalStore.ResultSet): boolean => true, true).length === 0
}

/** @throws 在同一写事务内判断，跨日或不同设备的浏览各自保留。 */
export function recentlyBrowsed(store: relationalStore.RdbStore, origin: string, comicId: string, at: number): boolean {
  const from = footprintMinute(at)
  const rows = store.querySqlSync('SELECT 1 FROM work_footprints_all WHERE comic_id = ? AND origin = ? ' +
    'AND started_at >= ? AND started_at < ? AND started_at = ended_at LIMIT 1', [comicId, origin, from, from + 60000])
  try { return rows.goToNextRow() } finally { rows.close() }
}

/** @throws 清理只作用于确认前读出的事件，后来新到和已转隐私的记录不在其中。 */
export function deleteFootprints(store: relationalStore.RdbStore, ids: string[], visibleOnly: boolean): void {
  if (visibleOnly) checkFootprintScope(store)
  for (let start = 0; start < ids.length; start += BATCH) {
    const part = ids.slice(start, start + BATCH)
    const clause = 'event_id IN (' + part.map((): string => '?').join(',') + ')'
    for (const table of ['work_footprints', 'work_footprints_local']) {
      store.executeSync('DELETE FROM ' + table + ' WHERE ' + clause + (visibleOnly ?
        ' AND ' + visibleFootprint(table) : ''), part)
    }
  }
}

/** @throws 同步日志只保留即将覆盖或移除的原行，读取失败则停止。 */
export function footprintsById(store: relationalStore.RdbStore, ids: string[]): FootprintEvent[] {
  const result: FootprintEvent[] = []
  for (let start = 0; start < ids.length; start += BATCH) {
    const part = ids.slice(start, start + BATCH)
    const entries = collectLocalRows(store.querySqlSync('SELECT ' + FIELDS + ' FROM work_footprints_all WHERE event_id IN (' +
      part.map((): string => '?').join(',') + ')', part), readEvent, true)
    for (const entry of entries) result.push(entry)
  }
  return result
}

/** @throws 同步只发送有书源身份的公开作品。 */
export function sharedFootprints(store: relationalStore.RdbStore): FootprintEvent[] {
  checkFootprintScope(store)
  return collectLocalRows(store.querySqlSync('SELECT ' + FIELDS + FROM_VISIBLE +
    " AND source_id <> '' AND manga_id <> '' AND source_id NOT LIKE ? ORDER BY event_id",
    [PRIVATE_FOOTPRINT_PREFIX + '%']), readEvent, true)
}

/** @throws 筛选范围内任何一条读取失败都不能继续清空。 */
export function footprintKeys(store: relationalStore.RdbStore, source?: string): string[] {
  checkFootprintScope(store)
  return collectLocalRows(store.querySqlSync('SELECT event_id' + FROM_VISIBLE +
    (source === undefined ? '' : ' AND source_id = ?'), source === undefined ? [] : [source]),
    (row: relationalStore.ResultSet): string => row.getString(0), true)
}

/** @throws 分类或书源名不可读时不替换已有选项。 */
export function footprintSources(store: relationalStore.RdbStore): FootprintSource[] {
  checkFootprintScope(store)
  return collectLocalRows(store.querySqlSync('SELECT source_id, source_name, MAX(started_at)' + FROM_VISIBLE +
    ' GROUP BY source_id ORDER BY MAX(started_at) DESC, source_id'),
    (row: relationalStore.ResultSet): FootprintSource => ({ id: row.getString(0), name: row.getString(1) }), true)
}

/** Use the same local calendar and visible works as the unfiltered chart.
 * @throws 读取失败时保留之前的概览。 */
export function footprintWeekPeak(store: relationalStore.RdbStore, now: number): number {
  const end = new Date(now)
  end.setHours(24, 0, 0, 0)
  const rows = store.querySqlSync('SELECT started_at, comic_id' + FROM_VISIBLE +
    ' AND started_at >= ? AND started_at < ? ORDER BY started_at DESC', [footprintWeekStart(now), end.getTime()])
  let peak = 0
  let day = end.getTime()
  const books = new Set<string>()
  try {
    while (rows.goToNextRow()) {
      const time = rows.getLong(0)
      if (time < day) {
        books.clear()
        day = footprintDayStart(time)
      }
      books.add(rows.getString(1))
      peak = Math.max(peak, books.size)
    }
  } finally { rows.close() }
  return peak
}

/** Page by time, not a mutable offset. Complete the oldest day of this page
 * before displaying its totals so an overlap cannot straddle two pages.
 * @throws 日期边界或正文读取失败时由页面提供重试。 */
export function readFootprintPage(store: relationalStore.RdbStore, before: number, source?: string,
  first: boolean = false): FootprintPage {
  checkFootprintScope(store)
  const filter = FROM_VISIBLE + (source === undefined ? '' : ' AND source_id = ?') + ' AND started_at < ?'
  const args: LocalColumnValue[] = source === undefined ? [before] : [source, before]
  const order = ' ORDER BY started_at DESC, event_id'
  const times = collectLocalRows(store.querySqlSync('SELECT started_at' + filter + order + ' LIMIT 60', args),
    (row: relationalStore.ResultSet): number => row.getLong(0), true)
  if (times.length === 0) return { days: [], more: false, before: 0 }
  // Never silently truncate the seven-day summary on a busy reading day.
  const oldest = footprintDayStart(times[times.length - 1])
  const boundary = first ? Math.min(oldest, footprintWeekStart(Date.now())) : oldest
  const events = collectLocalRows(store.querySqlSync('SELECT ' + FIELDS + filter + ' AND started_at >= ?' + order,
    args.concat(boundary)), readEvent, true)
  const more = collectLocalRows(store.querySqlSync('SELECT 1' + filter + ' AND started_at < ? LIMIT 1',
    args.concat(boundary)), (_row: relationalStore.ResultSet): boolean => true, true).length > 0
  return { days: footprintTimeline(events), before: boundary, more }
}
