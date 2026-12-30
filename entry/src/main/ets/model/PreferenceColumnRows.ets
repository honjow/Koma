import type { relationalStore } from '@kit.ArkData'
import { hasUserDataMigration, markUserDataMigration } from './UserDataDatabase'
import { booleanValue, collectLocalRows, LocalColumnValue } from './LocalDataRows'
import type { TrackerPendingProgressSummary, TrackerPendingProgressSyncEntry } from './TrackerPendingSyncStore'
import type { LibraryChapterUpdate } from './LibraryChapterUpdates'
import { insertChapterDiscoveries, readLibraryUpdateJobRow, readLibraryUpdateReport, readLibraryUpdateSummaryRow, REPORT_JOB_KEY,
  REPORT_RESULT_KEY, writeLibraryUpdateJobRow, writeLibraryUpdateReport,
  writeLibraryUpdateSummaryRow } from './LibraryUpdateReportRows'
import type { PersistedLibraryUpdateJobSnapshot, PersistedLibraryUpdateSummary } from './LibraryUpdateResultStore'
import { UserKeyedRecords, UserRecordValues, writeUserRecords } from './UserKeyedRecords'
import { PRESET_FIELDS, READER_PRESETS_KEY, BOOK_READER_FIELDS, BOOK_READER_PREFERENCES_KEY, isDeviceLocalReaderPageMode, READER_GLOBAL_DOMAIN,
  readReaderPreferenceColumns, readerPreferenceWrites } from './ReaderPreferenceColumns'

const TRIM_SPACES = '\u0009\u000A\u000B\u000C\u000D\u0020\u00A0\u1680\u2000\u2001\u2002\u2003' +
  '\u2004\u2005\u2006\u2007\u2008\u2009\u200A\u2028\u2029\u202F\u205F\u3000\uFEFF'

interface PreferenceField {
  name: string
  column: string
  type: string
}

interface PreferenceLayout {
  table: string
  keyColumn: string
  fields: PreferenceField[]
  ordered?: boolean
  chapters?: boolean
  presenceColumn?: string
}

function field(name: string, column: string, type: string): PreferenceField {
  return { name, column, type }
}

function layoutFor(key: string): PreferenceLayout | undefined {
  if (key === READER_PRESETS_KEY) return { table: 'reader_layout_presets', keyColumn: 'id',
    fields: PRESET_FIELDS.map(item => field(item.key, item.column, item.type)) }
  if (key === BOOK_READER_PREFERENCES_KEY) return { table: 'book_reader_preferences', keyColumn: 'comic_id',
    fields: BOOK_READER_FIELDS.map(item => field(item.key, item.column, item.type)) }
  if (key === 'chapterList.overrides.v1') return { table: 'book_preferences', keyColumn: 'comic_id',
    presenceColumn: 'has_chapter_settings', fields: [
    field('sortBasis', 'sort_basis', 'string'), field('sortDirection', 'sort_direction', 'string'),
    field('readFilter', 'read_filter', 'string'), field('languageFilter', 'language_filter', 'string'),
    field('groupFilter', 'group_filter', 'string'), field('bookmarkFilter', 'bookmark_filter', 'string'),
  ] }
  if (key === 'reader.seriesModeOverrides.v1') return { table: 'book_reader_modes', keyColumn: 'comic_id', fields: [
    field('pageMode', 'page_mode', 'string'), field('readingDirection', 'reading_direction', 'string'),
  ] }
  if (key === 'tracker.comicMappings') return { table: 'tracker_mappings', keyColumn: 'binding_key', ordered: true, fields: [
    field('comicId', 'comic_id', 'string'), field('providerId', 'provider_id', 'string'),
    field('providerTitleId', 'provider_title_id', 'string'), field('providerTitle', 'provider_title', 'string'),
    field('mappingState', 'mapping_state', 'string'), field('confidence', 'confidence', 'number'),
    field('userConfirmed', 'user_confirmed', 'boolean'), field('createdAt', 'created_at', 'number'),
    field('updatedAt', 'updated_at', 'number'),
  ] }
  if (key === 'tracker.pendingProgressQueue') return { table: 'tracker_progress_outbox', keyColumn: 'operation_key', ordered: true,
    chapters: true, fields: [
      field('providerId', 'provider_id', 'string'), field('comicId', 'comic_id', 'string'), field('chapterId', 'chapter_id', 'string'),
      field('trigger', 'trigger_kind', 'string'), field('pageIndex', 'page_index', 'number'), field('totalPages', 'total_pages', 'number'),
      field('progressRatio', 'progress_ratio', 'number'), field('completed', 'completed', 'boolean'),
      field('providerProgress', 'provider_progress', 'number'), field('attempts', 'attempts', 'number'),
      field('firstQueuedAt', 'first_queued_at', 'number'), field('updatedAt', 'updated_at', 'number'),
      field('lastReason', 'last_reason', 'string'),
    ] }
  if (key === 'libraryUpdate.chapterUpdatesJson') return { table: 'library_chapter_discoveries', keyColumn: 'discovery_key',
    ordered: true, fields: [field('comicId', 'comic_id', 'string'), field('chapterId', 'chapter_id', 'string'),
      field('discoveredAt', 'discovered_at', 'number')] }
  return undefined
}

interface OrderedRecord {
  order: number
  value: Record<string, Object>
}

interface EncodedPreference {
  key: string
  value: string
}

/** @throws 游标字段读取失败时向调用者传播。 */
function scalarFromRow(row: relationalStore.ResultSet, lists: Map<string, string[]>): string {
  const type = row.getString(1)
  if (type === 'string') return JSON.stringify(row.getString(2))
  if (type === 'number') return JSON.stringify(row.getDouble(3))
  if (type === 'boolean') return row.getLong(4) === 0 ? 'false' : 'true'
  if (type === 'list') return JSON.stringify(lists.get(row.getString(0)) ?? [])
  if (type === 'null') return 'null'
  throw new Error('unexpected_scalar_preference_type')
}

/** Existing Preferences codecs still read the portable value at API boundaries.
 * The database stores individual fields for records the host fully defines.
 */
export class PreferenceColumnRows {
  private readonly store: relationalStore.RdbStore
  private readonly domain: string
  private readonly marker: string
  private readonly layout?: PreferenceLayout
  private readonly previous: UserKeyedRecords
  private readonly bookScalar?: string

  constructor(store: relationalStore.RdbStore, name: string, key: string) {
    this.store = store
    this.domain = 'preferences/' + name + '/' + key
    this.marker = 'preference-columns/' + this.domain
    this.layout = layoutFor(key)
    if (name === 'koma_reader_preferences_v1' && key === 'reader.bannerFilterOverrides.v1') {
      this.bookScalar = 'banner_filter'
    }
    if (name === 'koma_manga_synopsis_v1' && key === '') this.bookScalar = 'synopsis_expanded'
    this.previous = new UserKeyedRecords(store, this.domain)
  }

  /** @throws 检查迁移标记失败时向调用者传播。 */
  isMigrated(): boolean {
    return hasUserDataMigration(this.store, this.marker)
  }

  /** @throws 旧数据库迁移标记读取失败时向迁移或检查点恢复流程传播。 */
  usesPreviousDatabase(): boolean {
    return this.previous.isMigrated()
  }

  /** @throws 旧偏好读取或迁移事务失败时向迁移或检查点恢复流程传播。 */
  migrate(fromPreferences: UserRecordValues | undefined): void {
    writeUserRecords(this.store, (): void => {
      if (this.isMigrated()) return
      this.replaceInTransaction(this.previous.isMigrated() ? this.previous.entries() : fromPreferences)
      markUserDataMigration(this.store, this.marker)
    })
  }

  /** @throws 查询或关闭游标失败时向调用者传播，不把失败视为集合不存在。 */
  collectionExists(): boolean {
    const rows = this.store.querySqlSync('SELECT domain FROM typed_preference_collections WHERE domain = ?', [this.domain])
    try {
      return rows.goToNextRow()
    } finally {
      rows.close()
    }
  }

  /** @throws 写入集合标记失败时向调用者传播。 */
  private ensureCollection(): void {
    this.store.executeSync('INSERT OR IGNORE INTO typed_preference_collections (domain) VALUES (?)', [this.domain])
  }

  /** @throws 写入集合标记失败时向事务所有者传播。 */
  ensureCollectionInTransaction(): void {
    this.ensureCollection()
  }

  /** @throws 排序查询或关闭游标失败时向调用者传播。 */
  minOrderedRank(fallback: number = 0): number {
    const layout = this.layout
    if (layout?.ordered !== true) return fallback
    const rows = this.store.querySqlSync('SELECT COALESCE(MIN(list_order), ?) FROM ' + layout.table, [fallback])
    try {
      return rows.goToNextRow() ? rows.getLong(0) : fallback
    } finally {
      rows.close()
    }
  }

  /** @throws 删除事务失败时向调用方传播，不能视为操作成功。 */
  removeOrderedWhere(predicate: string, args: LocalColumnValue[]): number {
    const layout = this.layout
    if (layout === undefined) return 0
    let removed = 0
    writeUserRecords(this.store, (): void => {
      const countRows = this.store.querySqlSync('SELECT COUNT(*) FROM ' + layout.table + ' WHERE ' + predicate, args)
      try {
        if (countRows.goToNextRow()) removed = countRows.getLong(0)
      } finally {
        countRows.close()
      }
      if (removed > 0) this.store.executeSync('DELETE FROM ' + layout.table + ' WHERE ' + predicate, args)
    })
    return removed
  }

  /** @throws 结构化报告查询失败时向报告读取方传播。 */
  readStructuredReport(key: string): Object | undefined {
    if (this.domain !== 'preferences/koma_library_update_results_v1/') return undefined
    if (key === REPORT_JOB_KEY) return readLibraryUpdateJobRow(this.store)
    if (key === REPORT_RESULT_KEY) return readLibraryUpdateSummaryRow(this.store)
    return undefined
  }

  /** @throws 写入结构化报告失败时向事务所有者传播。 */
  writeStructuredReportInTransaction(key: string, value: Object | undefined): void {
    if (this.domain !== 'preferences/koma_library_update_results_v1/') return
    if (value !== undefined) this.ensureCollection()
    if (key === REPORT_JOB_KEY) writeLibraryUpdateJobRow(this.store, value as PersistedLibraryUpdateJobSnapshot | undefined)
    else if (key === REPORT_RESULT_KEY) writeLibraryUpdateSummaryRow(this.store, value as PersistedLibraryUpdateSummary | undefined)
  }

  /** @throws 偏好查询或游标读取失败时向调用者传播，不把失败视为无数据。 */
  private rows(key?: string): EncodedPreference[] {
    const bookScalar = this.bookScalar
    if (bookScalar !== undefined) {
      const predicate = key === undefined ? '' : ' AND comic_id = ?'
      return collectLocalRows(this.store.querySqlSync('SELECT comic_id, ' + bookScalar + ' FROM book_preferences WHERE ' +
        bookScalar + ' IS NOT NULL' + predicate + ' ORDER BY rowid', key === undefined ? undefined : [key]),
      (row: relationalStore.ResultSet): EncodedPreference => ({
        key: row.getString(0), value: JSON.stringify(bookScalar === 'banner_filter' ? row.getString(1) : row.getLong(1) !== 0),
      }))
    }
    const layout = this.layout
    if (layout === undefined) {
      const predicate = key === undefined ? '' : ' AND preference_id = ?'
      const result = this.store.querySqlSync('SELECT preference_id, value_kind, value_text, value_number, value_boolean ' +
        'FROM typed_local_preferences WHERE domain = ?' + predicate + ' ORDER BY rowid',
        key === undefined ? [this.domain] : [this.domain, key])
      const lists = this.preferenceLists(key)
      const entries = collectLocalRows(result, (row: relationalStore.ResultSet): EncodedPreference =>
        ({ key: row.getString(0), value: scalarFromRow(row, lists) }))
      if (this.domain === READER_GLOBAL_DOMAIN) {
        readReaderPreferenceColumns(this.store, key).forEach((value: string, id: string): void => {
          entries.push({ key: id, value })
        })
      }
      if (this.domain === 'preferences/koma_library_update_results_v1/') {
        for (const report of [REPORT_RESULT_KEY, REPORT_JOB_KEY]) {
          if (key !== undefined && key !== report) continue
          const value = readLibraryUpdateReport(this.store, report)
          if (value !== undefined) entries.push({ key: report, value })
        }
      }
      return entries
    }
    const presence = layout.presenceColumn === undefined ? '' : ' WHERE ' + layout.presenceColumn + '=1'
    const keyFilter = key === undefined ? '' : (presence === '' ? ' WHERE ' : ' AND ') + layout.keyColumn + ' = ?'
    return this.recordRows(layout, presence + keyFilter, key === undefined ? undefined : [key], key)
  }

  // Legacy imports preserve whitespace and duplicate rows. Match the same
  // leading/trailing whitespace as String.trim(), then let the domain pick
  // the winning row in the original list order. Keep malformed unrelated
  // rows so validation still prevents sending from a damaged collection.
  /** @throws 单书查询失败向追踪同步传播，不能视作未绑定。 */
  trackerMappingEntries(comicId?: string): UserRecordValues | undefined {
    const layout = this.layout
    if (layout?.table !== 'tracker_mappings') throw new Error('tracker_mappings_required')
    if (!this.collectionExists()) return undefined
    // Numeric affinity keeps non-numeric input as text. NOT BETWEEN also
    // catches such values and infinities, while allowing optional NULLs.
    const invalidNumber = ' NOT BETWEEN -1.7976931348623157e308 AND 1.7976931348623157e308'
    // The account screen needs only malformed rows to preserve the same
    // load failure. A single-comic consumer also needs its actual mappings.
    const match = comicId === undefined ? '' : '(instr(comic_id, ?) > 0 AND trim(comic_id, ?) = ?) OR '
    const args = comicId === undefined ? [] : [comicId, TRIM_SPACES, comicId]
    const filter = ' WHERE ' + match +
      'comic_id IS NULL OR provider_id IS NULL OR provider_title_id IS NULL OR mapping_state IS NULL' +
      ' OR user_confirmed IS NULL OR created_at IS NULL' +
      ' OR created_at' + invalidNumber + ' OR confidence' + invalidNumber + ' OR updated_at' + invalidNumber
    const entries: UserRecordValues = new Map()
    for (const row of this.recordRows(layout, filter, args)) entries.set(row.key, row.value)
    return entries
  }

  /** @throws 查询和关闭游标失败时不能把待重试进度当成空队列。 */
  async trackerPendingSummary(providers: string[]): Promise<TrackerPendingProgressSummary | undefined> {
    if (this.layout?.table !== 'tracker_progress_outbox') throw new Error('tracker_outbox_required')
    if (!this.collectionExists()) {
      return { totalCount: 0, anilistCount: 0, myAnimeListCount: 0, completedCount: 0, failedAttemptCount: 0 }
    }
    // Only aggregate canonical rows. A legacy duplicate needs the domain's
    // winner selection. Invalid identities outside the retry window must fail too.
    const known = providers.map((): string => '?').join(', ')
    // IDs containing a letter or digit are certainly nonblank. For other
    // identities (including non-Latin ones), match JavaScript trim exactly.
    const rows = await this.store.querySql(
      "SELECT count(*), count(CASE WHEN provider_id = 'anilist' THEN 1 END), " +
      "count(CASE WHEN provider_id = 'myanimelist' THEN 1 END), count(CASE WHEN completed = 1 THEN 1 END), " +
      "total(attempts), count(CASE WHEN provider_id IN (" + known + ") " +
      "AND (comic_id GLOB '*[0-9A-Za-z]*' OR trim(comic_id, ?) <> '') " +
      "AND (chapter_id GLOB '*[0-9A-Za-z]*' OR trim(chapter_id, ?) <> '') " +
      "AND completed IN (0, 1) AND typeof(attempts) = 'integer' " +
      "AND attempts BETWEEN 1 AND 2147483647 AND typeof(updated_at) = 'integer' " +
      "AND updated_at BETWEEN -9007199254740991 AND 9007199254740991 THEN 1 END), " +
      'EXISTS(SELECT 1 FROM tracker_progress_outbox GROUP BY provider_id, comic_id, chapter_id HAVING count(*) > 1) ' +
      'FROM tracker_progress_outbox', providers.concat([TRIM_SPACES, TRIM_SPACES]))
    try {
      if (!rows.goToNextRow()) throw new Error('tracker_pending_summary_missing')
      const total = rows.getLong(0)
      if (total !== rows.getLong(5) || rows.getLong(6) !== 0) return undefined
      return { totalCount: total, anilistCount: rows.getLong(1), myAnimeListCount: rows.getLong(2),
        completedCount: rows.getLong(3), failedAttemptCount: rows.getDouble(4) }
    } finally {
      rows.close()
    }
  }

  /** @throws 只在无重复、已验证的队列选重试记录。查询失败时中止重试。 */
  trackerRetryHeaders(limit: number): EncodedPreference[] {
    const layout = this.layout
    if (layout?.table !== 'tracker_progress_outbox') throw new Error('tracker_outbox_required')
    return this.recordRows(layout, '', [limit], undefined, true)
  }

  /** @throws 重试只更新原记录，事务失败时保留章节明细和原有尝试次数。 */
  recordTrackerRetryFailure(key: string, prior: TrackerPendingProgressSyncEntry,
    reason: string, now: number): boolean {
    if (this.layout?.table !== 'tracker_progress_outbox') throw new Error('tracker_outbox_required')
    let updated: boolean = false
    writeUserRecords(this.store, (): void => {
      // Clearing or replacing pending work while the request is in flight
      // must not bring the old entry back or increment a different attempt.
      const match = 'operation_key = ? AND updated_at = ? AND attempts = ? AND first_queued_at = ?'
      const args: LocalColumnValue[] = [key, prior.updatedAt, prior.attempts, prior.firstQueuedAt]
      const rows = this.store.querySqlSync('SELECT 1 FROM tracker_progress_outbox WHERE ' + match, args)
      try {
        updated = rows.goToNextRow()
      } finally {
        rows.close()
      }
      if (updated) {
        this.store.executeSync('UPDATE tracker_progress_outbox SET attempts = attempts + 1, updated_at = ?, ' +
          'last_reason = ?, trigger_kind = ?, list_order = ? WHERE ' + match,
          [now, reason, prior.trigger ?? 'manual', this.minOrderedRank(0) - 1, ...args])
      }
    })
    return updated
  }

  /** @throws 查询、取列和关闭游标失败时向调用者传播。 */
  private recordRows(layout: PreferenceLayout, filter: string, args?: LocalColumnValue[], key?: string,
    retryHeaders: boolean = false): EncodedPreference[] {
    const extras = (layout.ordered ? ', list_order' : '') + (layout.chapters ? ', has_chapters' : '')
    const table = layout.table === 'book_reader_modes' ? 'book_reader_modes_all' : layout.table
    const order = retryHeaders ? 'updated_at DESC, list_order, rowid LIMIT ?' :
      (layout.table === 'book_reader_modes' ? 'storage_order, comic_id' : 'rowid')
    const result = this.store.querySqlSync('SELECT ' + layout.keyColumn + ', ' +
      layout.fields.map((column: PreferenceField): string => column.column).join(', ') + extras + ' FROM ' + table +
      filter + ' ORDER BY ' + order, args)
    const chapters = layout.chapters && !retryHeaders ? this.chapterIds(key) : new Map<string, string[]>()
    return collectLocalRows(result, (row: relationalStore.ResultSet): EncodedPreference => {
      const rowKey = row.getString(0)
      const value: Record<string, Object> = {}
      layout.fields.forEach((column: PreferenceField, index: number): void => {
        const i = index + 1
        if (row.isColumnNull(i)) return
        if (column.type === 'boolean') value[column.name] = row.getLong(i) !== 0
        else if (column.type === 'number') value[column.name] = row.getDouble(i)
        else value[column.name] = row.getString(i)
      })
      if (layout.chapters && row.getLong(layout.fields.length + 2) !== 0) value['chapterIds'] = chapters.get(rowKey) ?? []
      if (!layout.ordered) return { key: rowKey, value: JSON.stringify(value) }
      const record: OrderedRecord = { order: row.getLong(layout.fields.length + 1), value }
      return { key: rowKey, value: JSON.stringify(record) }
    })
  }

  /** @throws 偏好列表查询或关闭游标失败时向调用者传播。 */
  private preferenceLists(key?: string): Map<string, string[]> {
    const args = key === undefined ? [this.domain] : [this.domain, key]
    const predicate = key === undefined ? '' : ' AND preference_id = ?'
    const rows = this.store.querySqlSync('SELECT preference_id, item_text FROM typed_local_preference_items WHERE domain = ?' +
      predicate + ' ORDER BY preference_id, item_order', args)
    const lists = new Map<string, string[]>()
    try {
      while (rows.goToNextRow()) {
        const id = rows.getString(0)
        const items = lists.get(id)
        if (items === undefined) lists.set(id, [rows.getString(1)])
        else items.push(rows.getString(1))
      }
    } finally {
      rows.close()
    }
    return lists
  }

  /** @throws 章节标识查询或关闭游标失败时向调用者传播。 */
  private chapterIds(key?: string): Map<string, string[]> {
    const rows = this.store.querySqlSync('SELECT operation_key, chapter_id FROM tracker_outbox_chapters' +
      (key === undefined ? '' : ' WHERE operation_key = ?') + ' ORDER BY chapter_order', key === undefined ? undefined : [key])
    const ids = new Map<string, string[]>()
    try {
      while (rows.goToNextRow()) {
        const operation = rows.getString(0)
        const chapters = ids.get(operation)
        if (chapters === undefined) ids.set(operation, [rows.getString(1)])
        else chapters.push(rows.getString(1))
      }
    } finally {
      rows.close()
    }
    return ids
  }

  /** @throws 查询偏好失败时向调用者传播。 */
  get(key: string): string | undefined {
    return this.rows(key)[0]?.value
  }

  /** @throws 查询偏好失败时向调用者传播。 */
  entries(): UserRecordValues | undefined {
    const present = this.collectionExists()
    // Rows received from the cloud have no device-local collection marker.
    if (!present && this.layout?.table !== 'book_reader_modes' && this.domain !== READER_GLOBAL_DOMAIN) return undefined
    const entries: UserRecordValues = new Map()
    for (const row of this.rows()) entries.set(row.key, row.value)
    if (!present && entries.size === 0) return undefined
    return entries
  }

  /** @throws 偏好写入事务失败时向调用方传播。 */
  put(key: string, raw: string | undefined): void {
    writeUserRecords(this.store, (): void => this.putInTransaction(key, raw))
  }

  /** @throws 新章或集合标记写入失败时回滚外层检查事务。 */
  prependChapterDiscoveries(records: LibraryChapterUpdate[]): LibraryChapterUpdate[] {
    if (this.layout?.table !== 'library_chapter_discoveries') throw new Error('chapter_discoveries_required')
    const inserted = insertChapterDiscoveries(this.store, records)
    if (inserted.length > 0) this.ensureCollection()
    return inserted
  }

  /** @throws 偏好写入失败时向事务所有者传播。 */
  putInTransaction(key: string, raw: string | undefined): void {
    const layout = this.layout
    const bookScalar = this.bookScalar
    if (bookScalar !== undefined) {
      if (raw === undefined) {
        this.store.executeSync('UPDATE book_preferences SET ' + bookScalar + '=NULL WHERE comic_id=?', [key])
        this.deleteEmptyBookPreferences(key)
      } else {
        const value = JSON.parse(raw) as Object
        this.ensureCollection()
        this.store.executeSync('INSERT INTO book_preferences (comic_id, ' + bookScalar + ') VALUES (?, ?) ' +
          'ON CONFLICT(comic_id) DO UPDATE SET ' + bookScalar + '=excluded.' + bookScalar,
          [key, bookScalar === 'banner_filter' ? value as string : booleanValue(value === true)])
      }
      return
    }
    if (this.domain === READER_GLOBAL_DOMAIN) {
      const reader = readerPreferenceWrites(key, raw)
      if (reader !== undefined) {
        if (raw !== undefined) this.ensureCollection()
        for (const write of reader) this.store.executeSync(write.sql, write.values)
        return
      }
    }
    if (this.domain === 'preferences/koma_library_update_results_v1/' &&
      (key === REPORT_RESULT_KEY || key === REPORT_JOB_KEY)) {
      if (raw !== undefined) this.ensureCollection()
      writeLibraryUpdateReport(this.store, key, raw)
      return
    }
    if (layout?.table === 'book_reader_modes') {
      this.putBookMode(layout, key, raw)
      return
    }
    if (raw === undefined) {
      if (layout === undefined) {
        this.store.executeSync('DELETE FROM typed_local_preference_items WHERE domain = ? AND preference_id = ?', [this.domain, key])
        this.store.executeSync('DELETE FROM typed_local_preferences WHERE domain = ? AND preference_id = ?', [this.domain, key])
      } else {
        if (layout.chapters) this.store.executeSync('DELETE FROM tracker_outbox_chapters WHERE operation_key = ?', [key])
        const presence = layout.presenceColumn
        if (presence === undefined) {
          this.store.executeSync('DELETE FROM ' + layout.table + ' WHERE ' + layout.keyColumn + ' = ?', [key])
        } else {
          const cleared = layout.fields.map((field: PreferenceField): string => field.column + '=NULL').join(', ')
          this.store.executeSync('UPDATE book_preferences SET ' + cleared + ', ' + presence + '=0 WHERE comic_id=?', [key])
          this.deleteEmptyBookPreferences(key)
        }
      }
      return
    }
    this.ensureCollection()
    if (layout === undefined) this.putScalar(key, raw)
    else this.putRecord(layout, key, raw)
  }

  /** @throws 清理失败时向调用者传播。 */
  private deleteEmptyBookPreferences(key: string): void {
    this.store.executeSync('DELETE FROM book_preferences WHERE comic_id=? AND has_chapter_settings=0 AND ' +
      'banner_filter IS NULL AND synopsis_expanded IS NULL', [key])
  }

  /** @throws 查询、游标关闭或写入失败时向调用者传播。 */
  private putBookMode(layout: PreferenceLayout, key: string, raw: string | undefined): void {
    if (raw === undefined) {
      this.store.executeSync('DELETE FROM book_reader_modes WHERE comic_id = ?', [key])
      this.store.executeSync('DELETE FROM book_reader_modes_local WHERE comic_id = ?', [key])
      return
    }
    this.ensureCollection()
    const mode = JSON.parse(raw) as Record<string, Object>
    const rows = this.store.querySqlSync('SELECT 1 FROM shelf_works WHERE comic_id = ? ' +
      'UNION ALL SELECT 1 FROM reader_source_history WHERE comic_id = ? ' +
      'UNION ALL SELECT 1 FROM reader_chapter_states WHERE comic_id = ? LIMIT 1', [key, key, key])
    let portable: boolean
    try {
      portable = !isDeviceLocalReaderPageMode(mode['pageMode']) && rows.goToNextRow()
    } finally { rows.close() }
    const target = portable ? 'book_reader_modes' : 'book_reader_modes_local'
    const previous = portable ? 'book_reader_modes_local' : 'book_reader_modes'
    this.putRecord(layout, key, raw, target)
    this.store.executeSync('DELETE FROM ' + previous + ' WHERE comic_id = ?', [key])
  }

  /** @throws 偏好写入失败时向调用者传播。 */
  private putScalar(key: string, raw: string): void {
    const value = JSON.parse(raw) as Object
    const type = value === null ? 'null' : Array.isArray(value) ? 'list' : typeof value
    if (!['null', 'list', 'string', 'number', 'boolean'].includes(type)) throw new Error('unexpected_scalar_preference_type')
    this.store.executeSync('INSERT INTO typed_local_preferences (domain, preference_id, value_kind, value_text, ' +
      'value_number, value_boolean) VALUES (?, ?, ?, ?, ?, ?) ON CONFLICT(domain, preference_id) DO UPDATE SET ' +
      'value_kind=excluded.value_kind, value_text=excluded.value_text, value_number=excluded.value_number, ' +
      'value_boolean=excluded.value_boolean',
      [this.domain, key, type, typeof value === 'string' ? value : null, typeof value === 'number' ? value : null,
        typeof value === 'boolean' ? booleanValue(value) : null])
    this.store.executeSync('DELETE FROM typed_local_preference_items WHERE domain = ? AND preference_id = ?', [this.domain, key])
    if (Array.isArray(value)) {
      (value as string[]).forEach((item: string, order: number): void => {
        if (typeof item !== 'string') throw new Error('unexpected_local_preference_item')
        this.store.executeSync('INSERT INTO typed_local_preference_items (domain, preference_id, item_order, item_text) ' +
          'VALUES (?, ?, ?, ?)', [this.domain, key, order, item])
      })
    }
  }

  /** @throws 偏好记录写入失败时向调用者传播。 */
  private putRecord(layout: PreferenceLayout, key: string, raw: string, table: string = layout.table): void {
    const parsed = JSON.parse(raw) as Object
    const value = layout.ordered ? (parsed as OrderedRecord).value : parsed as Record<string, Object>
    const columns = layout.fields.map((column: PreferenceField): string => column.column)
    const args: LocalColumnValue[] = [key]
    for (const column of layout.fields) {
      const item = value[column.name]
      if (typeof item === 'string' || typeof item === 'number') args.push(item)
      else args.push(typeof item === 'boolean' ? booleanValue(item) : null)
    }
    if (layout.ordered) {
      columns.push('list_order')
      args.push((parsed as OrderedRecord).order)
    }
    const chapterIds = layout.chapters ? value['chapterIds'] as string[] | undefined : undefined
    if (layout.chapters) {
      columns.push('has_chapters')
      args.push(booleanValue(chapterIds !== undefined))
    }
    if (layout.presenceColumn !== undefined) {
      columns.push(layout.presenceColumn)
      args.push(1)
    }
    this.store.executeSync('INSERT INTO ' + table + ' (' + layout.keyColumn + ', ' + columns.join(', ') +
      ') VALUES (' + args.map((): string => '?').join(', ') + ') ON CONFLICT(' + layout.keyColumn + ') DO UPDATE SET ' +
      columns.map((column: string): string => column + '=excluded.' + column).join(', '), args)
    if (layout.chapters) {
      this.store.executeSync('DELETE FROM tracker_outbox_chapters WHERE operation_key = ?', [key])
      if (chapterIds !== undefined) this.insertTrackerChapters(key, chapterIds)
    }
  }

  /** @throws 任一批次写入失败时和父记录一起回滚，备份恢复沿用同一事务。 */
  private insertTrackerChapters(key: string, chapterIds: string[]): void {
    // Three bindings per chapter, at most 900 per statement.
    const batchSize = 300
    for (let start = 0; start < chapterIds.length; start += batchSize) {
      const end = Math.min(chapterIds.length, start + batchSize)
      const args: LocalColumnValue[] = []
      const slots: string[] = []
      for (let i = start; i < end; i++) {
        args.push(key, i, chapterIds[i])
        slots.push('(?, ?, ?)')
      }
      this.store.executeSync('INSERT INTO tracker_outbox_chapters (operation_key, chapter_order, chapter_id) VALUES ' +
        slots.join(', '), args)
    }
  }

  /** @throws 偏好替换事务失败时向调用方传播。 */
  replace(values: UserRecordValues | undefined): void {
    writeUserRecords(this.store, (): void => this.replaceInTransaction(values))
  }

  /** @throws 偏好批量更新失败时向事务调用方传播。 */
  putEntries(entries: UserRecordValues, deletedKeys: string[] = []): void {
    writeUserRecords(this.store, (): void => {
      if (entries.size > 0) this.ensureCollection()
      deletedKeys.forEach((key: string): void => this.putInTransaction(key, undefined))
      entries.forEach((value: string, key: string): void => this.putInTransaction(key, value))
    })
  }

  /** @throws 偏好替换失败时向事务所有者传播。 */
  replaceInTransaction(values: UserRecordValues | undefined): void {
    const previous = this.entries()
    previous?.forEach((_value: string, key: string): void => {
      if (!values?.has(key)) this.putInTransaction(key, undefined)
    })
    if (values === undefined) {
      this.store.executeSync('DELETE FROM typed_preference_collections WHERE domain = ?', [this.domain])
    } else {
      this.ensureCollection()
      this.mergeInTransaction(values, previous)
    }
  }

  /** @throws 读取或合并偏好失败时向事务所有者传播。 */
  mergeInTransaction(values: UserRecordValues, previous: UserRecordValues | undefined = this.entries()): void {
    this.ensureCollection()
    values.forEach((value: string, key: string): void => {
      if (value !== previous?.get(key)) this.putInTransaction(key, value)
    })
  }
}
