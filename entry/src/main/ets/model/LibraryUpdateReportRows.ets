import type { LibraryChapterUpdate, LibraryChapterUpdateTime } from './LibraryChapterUpdates'
import type { relationalStore } from '@kit.ArkData'
import type { LibraryUpdateJobState, PersistedLibraryUpdateJobSnapshot, PersistedLibraryUpdateProviderSummary,
  PersistedLibraryUpdateResult, PersistedLibraryUpdateSummary } from './LibraryUpdateResultStore'
import type { LibraryUpdateProviderKind, LibraryUpdateResultStatus } from './LibraryUpdateService'
import { collectLocalRows, integerColumn, LocalColumnValue, LocalRecord, textColumn } from './LocalDataRows'

export const REPORT_RESULT_KEY = 'libraryUpdate.latestResultJson'
export const REPORT_JOB_KEY = 'libraryUpdate.latestJobJson'

export interface LibraryDiscoverySnapshot {
  records?: LibraryChapterUpdate[]
  times?: LibraryChapterUpdateTime[]
  preview?: LibraryChapterUpdate[]
  orderedUnique?: boolean
}

interface DiscoveryRecords {
  records: LibraryChapterUpdate[]
  orderedUnique: boolean
}

// The shelf only sorts by the latest discovery per work. Keep short histories
// ready for immediate opening. For a large one do not transfer every chapter
// through the UI runtime merely to compute the badge and sort keys.
/** @throws 聚合发现异常记录或游标中断时拒绝更新书架排序和红点。 */
export async function readDiscoveryData(database: relationalStore.RdbStore,
  details: boolean): Promise<LibraryDiscoverySnapshot> {
  if (!details) {
    const probe = database.querySqlSync('SELECT 1 FROM library_chapter_discoveries LIMIT 1 OFFSET 256')
    let large = false
    try {
      large = probe.goToNextRow()
    } finally {
      probe.close()
    }
    if (large) {
      const rows = database.querySqlSync('SELECT comic_id, MAX(discovered_at), MIN(discovered_at), ' +
        'COUNT(*), COUNT(chapter_id), COUNT(discovered_at) FROM library_chapter_discoveries GROUP BY comic_id')
      const times = collectLocalRows(rows, (row: relationalStore.ResultSet): LibraryChapterUpdateTime => {
        const latest = row.getDouble(1)
        const earliest = row.getDouble(2)
        const count = row.getLong(3)
        if (row.isColumnNull(0) || !Number.isFinite(latest) || !Number.isFinite(earliest) ||
          earliest <= 0 || latest <= 0 || count !== row.getLong(4) || count !== row.getLong(5)) {
          throw new Error('library_updates_invalid')
        }
        return { comicId: row.getString(0), discoveredAt: latest }
      }, true)
      // A single display batch keeps the page transition populated while
      // the page fetches the rest. Never treat this prefix as the complete list.
      const first = await readDiscoveryRows(database, false, true)
      return { times, preview: first.records }
    }
  }
  return readDiscoveryRows(database, false)
}

// Keep the backup codec for migration and export. On the normal path retain
// its stable list_order sort (ties in rowid order), including legacy duplicates.
/** @throws 无效记录或游标中断时拒绝发布整批。 */
export async function readDiscoveryRows(database: relationalStore.RdbStore, yieldToUi: boolean,
  preview: boolean = false): Promise<DiscoveryRecords> {
  const verifyKeys = !yieldToUi && !preview
  const rows = await database.querySql('SELECT comic_id, chapter_id, discovered_at' + (verifyKeys ? ', discovery_key' : '') +
    ' FROM library_chapter_discoveries ' +
    'ORDER BY list_order, rowid' + (preview ? ' LIMIT 100' : ''))
  const records: LibraryChapterUpdate[] = []
  try {
    const count = rows.rowCount
    let orderedUnique = verifyKeys
    let previousTime = Number.POSITIVE_INFINITY
    let deadline = yieldToUi ? Date.now() + 3 : 0
    while (rows.goToNextRow()) {
      const row = rows.getCurrentRowData()
      if (row[0] === null || row[1] === null || row[2] === null) throw new Error('library_updates_invalid')
      const comicId = typeof row[0] === 'string' ? row[0] : rows.getString(0)
      const chapterId = typeof row[1] === 'string' ? row[1] : rows.getString(1)
      const discoveredAt = typeof row[2] === 'number' ? row[2] : rows.getDouble(2)
      if (!Number.isFinite(discoveredAt) || discoveredAt <= 0) throw new Error('library_updates_invalid')
      // A matching primary key proves uniqueness. Legacy duplicate keys have
      // an extra suffix. Do this once in the worker, never on the UI fallback.
      if (orderedUnique && (discoveredAt > previousTime || row[3] !== JSON.stringify([comicId, chapterId]))) {
        orderedUnique = false
      }
      previousTime = discoveredAt
      records.push({ comicId, chapterId, discoveredAt })
      if (yieldToUi && records.length % 256 === 0 && records.length < count && Date.now() >= deadline) {
        // Only the UI fallback yields. A zero-delay chain can starve input.
        await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, 1) })
        deadline = Date.now() + 3
      }
    }
    if (records.length !== count) throw new Error('library_updates_incomplete')
    return { records, orderedUnique }
  } finally {
    rows.close()
  }
}

/** @throws 更新报告查询或关闭游标失败时向调用者传播。 */
function readProviders(store: relationalStore.RdbStore, kind: string): PersistedLibraryUpdateProviderSummary[] {
  const codes = new Map<number, string[]>()
  const rows = store.querySqlSync('SELECT provider_order, failure_code FROM library_update_provider_failures ' +
    'WHERE report_kind = ? ORDER BY provider_order, code_order', [kind])
  try {
    while (rows.goToNextRow()) {
      const index = rows.getLong(0)
      const list = codes.get(index)
      if (list === undefined) codes.set(index, [rows.getString(1)])
      else list.push(rows.getString(1))
    }
  } finally {
    rows.close()
  }
  return collectLocalRows(store.querySqlSync('SELECT provider_order, provider_kind, source_key, total_count, ' +
    'updated_count, unchanged_count, skipped_count, failed_count, new_chapter_count FROM library_update_provider_results ' +
    'WHERE report_kind = ? ORDER BY provider_order', [kind]),
    (cursor: relationalStore.ResultSet): PersistedLibraryUpdateProviderSummary => {
      const row = new LocalRecord(cursor)
      return {
        providerKind: row.string(1) as LibraryUpdateProviderKind, sourceKey: row.string(2), totalCount: row.long(3),
        updatedCount: row.long(4), unchangedCount: row.long(5), skippedCount: row.long(6), failedCount: row.long(7),
        newChapterCount: row.long(8), failureCodes: codes.get(row.long(0)) ?? [],
      }
    })
}

/** @throws 更新摘要查询或关闭游标失败时向调用者传播。 */
function readSummary(store: relationalStore.RdbStore, kind: string): PersistedLibraryUpdateSummary | undefined {
  const row = store.querySqlSync('SELECT checked_at, total_count, updated_count, unchanged_count, skipped_count, failed_count ' +
    'FROM library_update_summaries WHERE report_kind = ?', [kind])
  let summary: PersistedLibraryUpdateSummary
  try {
    if (!row.goToNextRow()) return undefined
    summary = { checkedAt: row.getLong(0), totalCount: row.getLong(1), updatedCount: row.getLong(2), unchangedCount: row.getLong(3),
      skippedCount: row.getLong(4), failedCount: row.getLong(5), providerSummaries: [], results: [] }
  } finally {
    row.close()
  }
  summary.providerSummaries = readProviders(store, kind)
  summary.results = collectLocalRows(store.querySqlSync('SELECT comic_id, provider_kind, source_key, status, previous_chapter_count, ' +
    'new_chapter_count, added_chapter_count, message FROM library_update_results WHERE report_kind = ? ORDER BY result_order', [kind]),
    (cursor: relationalStore.ResultSet): PersistedLibraryUpdateResult => {
      const result = new LocalRecord(cursor)
      return {
        comicId: result.string(0), providerKind: result.string(1) as LibraryUpdateProviderKind, sourceKey: result.string(2),
        status: result.string(3) as LibraryUpdateResultStatus, previousChapterCount: result.long(4),
        newChapterCount: result.long(5), addedChapterCount: result.integer(6), message: result.string(7),
      }
    })
  return summary
}

/** @throws 更新任务查询或关闭游标失败时向调用者传播。 */
function readJob(store: relationalStore.RdbStore): PersistedLibraryUpdateJobSnapshot | undefined {
  const rows = store.querySqlSync('SELECT state, updated_at, started_at, finished_at, next_due_at, failure_code ' +
    'FROM library_update_job WHERE id = 1')
  let job: PersistedLibraryUpdateJobSnapshot
  try {
    if (!rows.goToNextRow()) return undefined
    job = { state: rows.getString(0) as LibraryUpdateJobState, updatedAt: rows.getLong(1),
      startedAt: integerColumn(rows, 2), finishedAt: integerColumn(rows, 3), nextDueAt: integerColumn(rows, 4),
      failureCode: textColumn(rows, 5), providerSummaries: [] }
  } finally {
    rows.close()
  }
  job.providerSummaries = readProviders(store, 'job')
  job.summary = readSummary(store, 'job_summary')
  return job
}

/** @throws 摘要查询失败时向报告读取方传播。 */
export function readLibraryUpdateSummaryRow(store: relationalStore.RdbStore): PersistedLibraryUpdateSummary | undefined {
  return readSummary(store, 'latest')
}

/** @throws 任务报告查询失败时向报告读取方传播。 */
export function readLibraryUpdateJobRow(store: relationalStore.RdbStore): PersistedLibraryUpdateJobSnapshot | undefined {
  return readJob(store)
}

/** @throws 摘要清除或写入失败时向事务所有者传播。 */
export function writeLibraryUpdateSummaryRow(store: relationalStore.RdbStore, summary: PersistedLibraryUpdateSummary | undefined): void {
  clearReport(store, 'latest')
  if (summary !== undefined) insertSummary(store, 'latest', summary)
}

/** @throws 更新任务报告写入失败时向调用方事务传播。 */
export function writeLibraryUpdateJobRow(store: relationalStore.RdbStore, job: PersistedLibraryUpdateJobSnapshot | undefined): void {
  clearReport(store, 'job')
  clearReport(store, 'job_summary')
  store.executeSync('DELETE FROM library_update_job')
  if (job === undefined) return
  store.executeSync('INSERT INTO library_update_job (id, state, updated_at, started_at, finished_at, next_due_at, failure_code) ' +
    'VALUES (1, ?, ?, ?, ?, ?, ?)',
    [job.state, job.updatedAt, job.startedAt ?? null, job.finishedAt ?? null, job.nextDueAt ?? null, job.failureCode ?? null])
  insertProviders(store, 'job', job.providerSummaries ?? [])
  if (job.summary !== undefined) insertSummary(store, 'job_summary', job.summary)
}

/** @throws 报告查询失败时向偏好读取方传播。 */
export function readLibraryUpdateReport(store: relationalStore.RdbStore, key: string): string | undefined {
  const value = key === REPORT_JOB_KEY ? readJob(store) : readSummary(store, 'latest')
  return value === undefined ? undefined : JSON.stringify(JSON.stringify(value))
}

/** @throws 清除报告失败时向调用者传播。 */
function clearReport(store: relationalStore.RdbStore, kind: string): void {
  for (const table of ['library_update_provider_failures', 'library_update_provider_results',
    'library_update_results', 'library_update_summaries']) {
    store.executeSync('DELETE FROM ' + table + ' WHERE report_kind = ?', [kind])
  }
}

// Keep the owner's transaction and fail on conflicting rows. Use the same
// 900-bind ceiling as LocalDataRows, including for the last partial batch.
class UpdateInserts {
  private readonly store: relationalStore.RdbStore
  private readonly sql: string
  private readonly slots: string
  private readonly width: number
  private args: LocalColumnValue[] = []

  constructor(store: relationalStore.RdbStore, table: string, columns: string[]) {
    this.store = store
    this.width = columns.length
    this.sql = 'INSERT INTO ' + table + ' (' + columns.join(', ') + ') VALUES '
    this.slots = '(' + new Array<string>(this.width).fill('?').join(', ') + ')'
  }

  /** @throws 字段不齐或批量写入失败时回滚整份报告。 */
  add(values: LocalColumnValue[]): void {
    if (values.length !== this.width) throw new Error('library_update_columns_mismatch')
    if (this.args.length + this.width > 900) this.flush()
    this.args.push(...values)
  }

  /** @throws 批量写入失败交由外层事务处理。 */
  flush(): void {
    if (this.args.length === 0) return
    this.store.executeSync(this.sql + new Array<string>(this.args.length / this.width).fill(this.slots).join(', '), this.args)
    this.args = []
  }
}

// The discovery key is also the identity used by orderedPreferenceRecords
// during migration/export. Keep the earliest stored value, even when a later
// check reports that the chapter disappeared and was added again.
/** @throws 查询中断、主键冲突或批量写入失败时回滚本次检查。 */
export function insertChapterDiscoveries(store: relationalStore.RdbStore,
  updates: LibraryChapterUpdate[]): LibraryChapterUpdate[] {
  const inserted: LibraryChapterUpdate[] = []
  const rows = new UpdateInserts(store, 'library_chapter_discoveries',
    ['discovery_key', 'comic_id', 'chapter_id', 'discovered_at', 'list_order'])
  let order: number | undefined = undefined
  for (let start = 0; start < updates.length; start += 180) {
    const batch = updates.slice(start, start + 180)
    const keys = batch.map((record: LibraryChapterUpdate): string => JSON.stringify([record.comicId, record.chapterId]))
    const found = store.querySqlSync('SELECT discovery_key FROM library_chapter_discoveries WHERE discovery_key IN (' +
      new Array<string>(keys.length).fill('?').join(', ') + ')', keys)
    const existing = new Set<string>(collectLocalRows(found, (row: relationalStore.ResultSet): string => row.getString(0), true))
    for (let i = 0; i < batch.length; i++) {
      const key = keys[i]
      if (existing.has(key)) continue
      if (order === undefined) {
        const first = store.querySqlSync('SELECT COALESCE(MIN(list_order), 0) FROM library_chapter_discoveries')
        try {
          if (!first.goToNextRow()) throw new Error('library_updates_incomplete')
          order = first.getLong(0) - updates.length
        } finally {
          first.close()
        }
      }
      const update = batch[i]
      rows.add([key, update.comicId, update.chapterId, update.discoveredAt, order++])
      existing.add(key)
      inserted.push(update)
    }
    rows.flush()
  }
  return inserted
}

/** @throws 来源统计或错误码写入失败交由外层事务处理。 */
function insertProviders(store: relationalStore.RdbStore, kind: string, providers: PersistedLibraryUpdateProviderSummary[]): void {
  if (providers.length === 0) return
  const rows = new UpdateInserts(store, 'library_update_provider_results', ['report_kind', 'provider_order',
    'provider_kind', 'source_key', 'total_count', 'updated_count', 'unchanged_count', 'skipped_count', 'failed_count',
    'new_chapter_count'])
  providers.forEach((provider: PersistedLibraryUpdateProviderSummary, index: number): void => {
    rows.add([kind, index, provider.providerKind, provider.sourceKey, provider.totalCount, provider.updatedCount,
      provider.unchangedCount, provider.skippedCount, provider.failedCount, provider.newChapterCount])
  })
  rows.flush()
  // The failure table references the providers, including the final batch.
  const failures = new UpdateInserts(store, 'library_update_provider_failures',
    ['report_kind', 'provider_order', 'code_order', 'failure_code'])
  providers.forEach((provider: PersistedLibraryUpdateProviderSummary, index: number): void => {
    provider.failureCodes.forEach((code: string, order: number): void => {
      failures.add([kind, index, order, code])
    })
  })
  failures.flush()
}

/** @throws 写入报告摘要失败时向调用者传播。 */
function insertSummary(store: relationalStore.RdbStore, kind: string, summary: PersistedLibraryUpdateSummary): void {
  store.executeSync('INSERT INTO library_update_summaries (report_kind, checked_at, total_count, updated_count, unchanged_count, ' +
    'skipped_count, failed_count) VALUES (?, ?, ?, ?, ?, ?, ?)',
    [kind, summary.checkedAt, summary.totalCount, summary.updatedCount, summary.unchangedCount, summary.skippedCount, summary.failedCount])
  insertProviders(store, kind, summary.providerSummaries ?? [])
  const results = new UpdateInserts(store, 'library_update_results', ['report_kind', 'result_order', 'comic_id',
    'provider_kind', 'source_key', 'status', 'previous_chapter_count', 'new_chapter_count', 'added_chapter_count', 'message'])
  summary.results.forEach((result: PersistedLibraryUpdateResult, order: number): void => {
    results.add([kind, order, result.comicId, result.providerKind, result.sourceKey, result.status, result.previousChapterCount,
      result.newChapterCount, result.addedChapterCount ?? null, result.message])
  })
  results.flush()
}

/** @throws 报告解析或写入失败时向事务所有者传播。 */
export function writeLibraryUpdateReport(store: relationalStore.RdbStore, key: string, value: string | undefined): void {
  const raw = value === undefined ? undefined : JSON.parse(value) as string
  if (key === REPORT_RESULT_KEY) {
    writeLibraryUpdateSummaryRow(store, raw === undefined || raw === '' ? undefined : JSON.parse(raw) as PersistedLibraryUpdateSummary)
    return
  }
  writeLibraryUpdateJobRow(store, raw === undefined || raw === '' ? undefined : JSON.parse(raw) as PersistedLibraryUpdateJobSnapshot)
}
