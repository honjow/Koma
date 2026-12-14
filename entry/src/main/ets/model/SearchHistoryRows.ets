import { safeSyncSearch, syncSearchIdentity } from '../deviceSync/DeviceSyncData'
import { common } from '@kit.AbilityKit'
import { relationalStore } from '@kit.ArkData'
import { hiTraceMeter } from '@kit.PerformanceAnalysisKit'
import { i18n } from '@kit.LocalizationKit'
import type { CrossSearchSourceFilter } from './CrossSearchService'
import type { LocalColumnValue } from './LocalDataRows'
import { LibrarySearchSource, copyLibrarySearchSource, parseLibrarySearchQuery } from './LibrarySearchQuery'
import { openUserDataSnapshotDatabase } from './UserDataDatabase'
import { syncDigest } from '../deviceSync/DeviceSyncWire'

export interface SearchHistoryScope {
  syncSourceSet?: string
  sourceFilter?: CrossSearchSourceFilter
  librarySource?: LibrarySearchSource
}

export interface SearchHistoryEntry extends SearchHistoryScope {
  query: string
  updatedAt: number
}

export interface SearchHistoryRecord {
  syncSourceSet?: string
  query?: string
  updatedAt?: number
  sourceFilter?: string
  librarySource?: LibrarySearchSource
}

export function parseStoredSearchHistory(payload: string): SearchHistoryEntry[] {
  const parsed = JSON.parse(payload) as SearchHistoryRecord[]
  checkSearchHistoryRecords(parsed)
  return normalizeSearchHistoryEntries(parsed)
}

function checkSearchHistoryRecords(parsed: SearchHistoryRecord[]): void {
  if (!Array.isArray(parsed)) {
    throw new Error('search_history_invalid')
  }
  parsed.forEach((record: SearchHistoryRecord): void => {
    if (record === null || typeof record !== 'object' || Array.isArray(record) ||
      (record.query !== undefined && typeof record.query !== 'string') ||
      (record.updatedAt !== undefined && typeof record.updatedAt !== 'number') ||
      (record.sourceFilter !== undefined && typeof record.sourceFilter !== 'string') ||
      (record.syncSourceSet !== undefined && typeof record.syncSourceSet !== 'string') ||
      (record.librarySource !== undefined && (record.librarySource === null || typeof record.librarySource !== 'object' ||
        typeof record.librarySource.key !== 'string' || record.librarySource.key.trim().length === 0 ||
        typeof record.librarySource.name !== 'string' || record.librarySource.name.trim().length === 0))) {
      throw new Error('search_history_invalid')
    }
  })
}

export function searchHistoryEntryKey(query: string, scope?: SearchHistoryScope): string {
  if (scope?.syncSourceSet !== undefined) {
    return JSON.stringify([syncSearchIdentity(query), 'source', '', scope.syncSourceSet])
  }
  return JSON.stringify([normalizeSearchQuery(query).toLocaleLowerCase(), scope?.sourceFilter ?? 'all', scope?.librarySource?.key ?? ''])
}

function copyHistoryScope(target: SearchHistoryEntry, scope: SearchHistoryScope): void {
  target.syncSourceSet = scope.syncSourceSet
  if (scope.sourceFilter !== undefined) target.sourceFilter = normalizeSearchSourceFilter(scope.sourceFilter)
  if (scope.librarySource !== undefined) target.librarySource = copyLibrarySearchSource(scope.librarySource)
}

function normalizeSearchQuery(value: string): string {
  return value.trim().replace(/\s+/g, ' ')
}

export type SearchHistoryRange = 'all' | 'local' | 'private'

export function searchHistoryRange(scope?: SearchHistoryScope, query: string = ''): SearchHistoryRange {
  if (scope?.librarySource !== undefined || scope?.sourceFilter === 'local') return 'local'
  // Legacy history may lack a saved scope. Recognize explicit shelf syntax.
  if (scope?.sourceFilter === undefined && query.length > 0 && parseLibrarySearchQuery(query).libraryOnly) return 'local'
  return scope?.sourceFilter === 'private' ? 'private' : 'all'
}

// Only for grouping in-memory chips. Keep the range and kind before the
// unescaped word, so a named shortcut cannot collide with a literal keyword.
export function recentSearchPrefix(range: SearchHistoryRange): string {
  return range + ':'
}

export function recentSearchHistoryKey(query: string, scope?: SearchHistoryScope): string {
  const prefix = recentSearchPrefix(searchHistoryRange(scope, query))
  return prefix + (query.length === 0 ? 'source:' + (scope?.librarySource?.key ?? '') : 'word:' + syncSearchIdentity(query))
}

/** Entries are already newest first. A word can be reused across online
 * filters, while shelf and private-library words stay in their own range. */
export function recentSearchHistoryEntries(entries: SearchHistoryEntry[],
  sourceFilter: CrossSearchSourceFilter): SearchHistoryEntry[] {
  const range = searchHistoryRange({ sourceFilter })
  const seen = new Set<string>()
  return entries.filter((entry: SearchHistoryEntry): boolean => {
    if (searchHistoryRange(entry, entry.query) !== range) return false
    const key = recentSearchHistoryKey(entry.query, entry)
    if (seen.has(key)) return false
    seen.add(key)
    return true
  })
}

function normalizeSearchHistoryTimestamp(value: number | undefined, fallback: number): number {
  if (value === undefined || !Number.isFinite(value) || value <= 0) {
    return fallback
  }
  return Math.floor(value)
}

export function normalizeSearchSourceFilter(value: string | undefined): CrossSearchSourceFilter {
  if (value === 'wasm') {
    return 'source'
  }
  if (value === 'local' || value === 'private' || value === 'source' || value === 'pinned') {
    return value
  }
  return 'all'
}

export function normalizeSearchHistoryEntries(input: SearchHistoryRecord[], now: number = Date.now(),
  entryKeys?: Map<SearchHistoryEntry, string>): SearchHistoryEntry[] {
  const entries: SearchHistoryEntry[] = []
  // Preserve the locale-sensitive query and scope identity used by the search UI.
  const byKey = new Map<string, SearchHistoryEntry>()
  input.forEach((record: SearchHistoryRecord) => {
    const query = normalizeSearchQuery(record.query ?? '')
    if (query.length === 0 && record.librarySource === undefined) {
      return
    }
    const updatedAt = normalizeSearchHistoryTimestamp(record.updatedAt, now)
    const scope: SearchHistoryScope = {
      sourceFilter: record.sourceFilter === undefined ? undefined : normalizeSearchSourceFilter(record.sourceFilter),
      librarySource: record.librarySource,
      syncSourceSet: record.sourceFilter === 'source' && record.librarySource === undefined ? record.syncSourceSet : undefined,
    }
    const key = searchHistoryEntryKey(query, scope)
    const existing = byKey.get(key)
    if (existing === undefined) {
      const entry: SearchHistoryEntry = { query, updatedAt }
      copyHistoryScope(entry, scope)
      entries.push(entry)
      byKey.set(key, entry)
      // The worker can reuse the exact locale-aware key after sorting. Do
      // not store this transient index in returned entries or sync data.
      entryKeys?.set(entry, key)
      return
    }
    if (updatedAt > existing.updatedAt) {
      existing.query = query
      existing.updatedAt = updatedAt
      copyHistoryScope(existing, scope)
    }
  })
  return entries.sort((left: SearchHistoryEntry, right: SearchHistoryEntry): number => {
    return right.updatedAt - left.updatedAt
  })
}

export function addSearchHistoryEntry(entries: SearchHistoryEntry[], query: string, updatedAt: number = Date.now(),
  scope?: SearchHistoryScope, entryKeys?: Map<SearchHistoryEntry, string>): SearchHistoryEntry[] {
  const normalizedQuery = normalizeSearchQuery(query)
  if (normalizedQuery.length === 0 && scope?.librarySource === undefined) {
    return normalizeSearchHistoryEntries(entries, Date.now(), entryKeys)
  }
  const key = searchHistoryEntryKey(normalizedQuery, scope)
  const next = entries.filter((entry: SearchHistoryEntry): boolean => searchHistoryEntryKey(entry.query, entry) !== key)
  const entry: SearchHistoryEntry = { query: normalizedQuery, updatedAt: normalizeSearchHistoryTimestamp(updatedAt, Date.now()) }
  if (scope !== undefined) copyHistoryScope(entry, scope)
  next.unshift(entry)
  return normalizeSearchHistoryEntries(next, Date.now(), entryKeys)
}

export function removeSearchHistoryEntry(entries: SearchHistoryEntry[], query: string, scope?: SearchHistoryScope): SearchHistoryEntry[] {
  const normalizedQuery = normalizeSearchQuery(query)
  if (normalizedQuery.length === 0 && scope?.librarySource === undefined) {
    return normalizeSearchHistoryEntries(entries)
  }
  // Remove every record behind this chip within its range.
  const key = recentSearchHistoryKey(normalizedQuery, scope)
  const term = syncSearchIdentity(normalizedQuery)
  return normalizeSearchHistoryEntries(entries).filter((entry: SearchHistoryEntry): boolean => {
    return scope === undefined ? syncSearchIdentity(entry.query) !== term : recentSearchHistoryKey(entry.query, entry) !== key
  })
}

const HISTORY_COLUMNS = 'entry_key, query, updated_at, list_order, source_filter, library_source_key, library_source_name, sync_source_set'
const UPDATE_HISTORY_ROW = ' ON CONFLICT(entry_key) DO UPDATE SET ' +
  'query=excluded.query, updated_at=excluded.updated_at, list_order=excluded.list_order, ' +
  'source_filter=excluded.source_filter, library_source_key=excluded.library_source_key, ' +
  'library_source_name=excluded.library_source_name, sync_source_set=excluded.sync_source_set'

export interface StoredSearchHistoryEntry {
  key: string
  table: string
  order: number
  value: SearchHistoryEntry
}

export interface SearchHistorySyncRevision {
  fingerprint: string
  revision: string
}

/** WebDAV also reads search history while the reader is moving. Keep the
 * ResultSet iteration and native completion callback off the UI thread.
 * @throws 查询或关闭游标失败时向任务调用者传播。 */
export async function readSearchHistoryRows(context: common.UIAbilityContext): Promise<StoredSearchHistoryEntry[]> {
  const store = await openUserDataSnapshotDatabase(context)
  try {
    const result = store.querySqlSync('SELECT ' + HISTORY_COLUMNS + ", 'search_history' FROM search_history UNION ALL " +
      'SELECT ' + HISTORY_COLUMNS + ", 'search_history_local' FROM search_history_local ORDER BY updated_at DESC, list_order")
    const rows: StoredSearchHistoryEntry[] = []
    try {
      while (result.goToNextRow()) {
        const value: SearchHistoryEntry = { query: result.getString(1), updatedAt: result.getLong(2) }
        if (!result.isColumnNull(4)) value.sourceFilter = result.getString(4) as CrossSearchSourceFilter
        if (!result.isColumnNull(5)) value.librarySource = { key: result.getString(5), name: result.getString(6) }
        if (!result.isColumnNull(7)) value.syncSourceSet = result.getString(7)
        rows.push({ key: result.getString(0), table: result.getString(8), order: result.getLong(3), value })
      }
      if (rows.length !== result.rowCount) throw new Error('incomplete_search_history')
    } finally {
      result.close()
    }
    return rows
  } finally {
    await store.close()
  }
}

function restoreSearchHistoryScopes(rows: StoredSearchHistoryEntry[]): void {
  for (const row of rows) {
    if (row.value.sourceFilter !== undefined) row.value.sourceFilter = normalizeSearchSourceFilter(row.value.sourceFilter)
  }
}

export function searchHistorySyncLocale(): string {
  try {
    // Keep the complete locale tag, including region and extensions, in the revision hint.
    return JSON.stringify([i18n.System.getSystemLocaleInstance().toString(), i18n.System.getAppPreferredLanguage()])
  } catch (_error) {
    return ''
  }
}

export function fingerprintSearchHistoryRows(rows: StoredSearchHistoryEntry[], locale: string): string | undefined {
  // Legacy invalid dates use the current time when normalized. They cannot
  // reuse a revision based on persisted rows alone.
  if (locale === '' || rows.some((row: StoredSearchHistoryEntry): boolean =>
    !Number.isSafeInteger(row.value.updatedAt) || row.value.updatedAt <= 0)) return undefined
  return syncDigest(JSON.stringify([locale, rows]))
}

/** Called in the sync worker after the ordered store has completed migration. */
export function normalizeSearchHistoryForSync(rows: StoredSearchHistoryEntry[]): SearchHistoryEntry[] {
  hiTraceMeter.startSyncTrace(hiTraceMeter.HiTraceOutputLevel.COMMERCIAL, 'KomaSearchHistoryNormalizeSnapshot')
  try {
    restoreSearchHistoryScopes(rows)
    const entries = normalizeSearchHistoryEntries(rows.map((row: StoredSearchHistoryEntry): SearchHistoryEntry => row.value))
    checkSearchHistoryRecords(entries)
    return entries
  } finally {
    hiTraceMeter.finishSyncTrace(hiTraceMeter.HiTraceOutputLevel.COMMERCIAL)
  }
}

/** Search and sync both compare against the full physical rows. Keep the
 * pre-normalization snapshot for the exact WebDAV fingerprint.
 * @throws 历史未读完整时中止本次编辑，不能将缺失行视为删除。 */
export async function readHistoryForEdit(context: common.UIAbilityContext): Promise<StoredSearchHistoryEntry[]> {
  const rows = await readSearchHistoryRows(context)
  restoreSearchHistoryScopes(rows)
  return rows
}

interface HistoryRowChanges {
  upserts: LocalColumnValue[][]
  removals: string[][]
}

export interface SearchHistoryChanges {
  shared: HistoryRowChanges
  local: HistoryRowChanges
}

// Eight columns per row. Use the same conservative bind limit as LocalDataRows.
const HISTORY_BIND_LIMIT = 900
const HISTORY_BATCH_BINDS = Math.floor(HISTORY_BIND_LIMIT / 8) * 8

/** Prepare bound values in the same worker as the read. The UI only publishes
 * these changes inside the owning transaction. Keep row order within each
 * table, including the relative order of entries with equal timestamps. */
export function planSearchHistoryChanges(previous: StoredSearchHistoryEntry[], entries: SearchHistoryEntry[]): SearchHistoryChanges {
  const changes: SearchHistoryChanges = {
    shared: { upserts: [], removals: [] }, local: { upserts: [], removals: [] },
  }
  const remaining = new Map<string, StoredSearchHistoryEntry>()
  for (const row of previous) remaining.set(row.table + ':' + row.key, row)
  const sharedTerms = new Set<string>()
  let tieOrder = 0
  for (let index = 0; index < entries.length; index++) {
    const entry = entries[index]
    tieOrder = index > 0 && entries[index - 1].updatedAt === entry.updatedAt ? tieOrder + 1 : 0
    const term = safeSyncSearch(entry.query) ? syncSearchIdentity(entry.query) : ''
    // Each portable term has one real history row. Other contexts and
    // non-portable terms retain their own local rows.
    const shared = term !== '' && !sharedTerms.has(term)
    if (shared) sharedTerms.add(term)
    const key = shared ? term : searchHistoryEntryKey(entry.query, entry)
    const identity = (shared ? 'search_history:' : 'search_history_local:') + key
    const old = remaining.get(identity)
    remaining.delete(identity)
    if (old !== undefined && old.order === tieOrder && old.value.query === entry.query &&
      old.value.updatedAt === entry.updatedAt && old.value.sourceFilter === entry.sourceFilter &&
      old.value.syncSourceSet === entry.syncSourceSet && old.value.librarySource?.name === entry.librarySource?.name &&
      old.value.librarySource?.key === entry.librarySource?.key) continue
    const batches = (shared ? changes.shared : changes.local).upserts
    if (batches.length === 0 || batches[batches.length - 1].length >= HISTORY_BATCH_BINDS) batches.push([])
    batches[batches.length - 1].push(key, entry.query, entry.updatedAt, tieOrder, entry.sourceFilter ?? null,
      entry.librarySource?.key ?? null, entry.librarySource?.name ?? null, entry.syncSourceSet ?? null)
  }
  for (const row of remaining.values()) {
    const batches = (row.table === 'search_history' ? changes.shared : changes.local).removals
    if (batches.length === 0 || batches[batches.length - 1].length >= HISTORY_BIND_LIMIT) batches.push([])
    batches[batches.length - 1].push(row.key)
  }
  return changes
}

/** @throws 批量增删任一失败时由所属事务整体回滚。 */
export function writeSearchHistoryChanges(store: relationalStore.RdbStore, changes: SearchHistoryChanges): void {
  writeHistoryTable(store, 'search_history', changes.shared)
  writeHistoryTable(store, 'search_history_local', changes.local)
}

/** @throws 语句执行失败时交给搜索历史事务处理。 */
function writeHistoryTable(store: relationalStore.RdbStore, table: string, changes: HistoryRowChanges): void {
  const slots = '(?, ?, ?, ?, ?, ?, ?, ?)'
  for (const args of changes.upserts) {
    const values = slots + (', ' + slots).repeat(args.length / 8 - 1)
    store.executeSync('INSERT INTO ' + table + ' (' + HISTORY_COLUMNS + ') VALUES ' + values + UPDATE_HISTORY_ROW, args)
  }
  for (const keys of changes.removals) {
    const slots = '?' + ', ?'.repeat(keys.length - 1)
    store.executeSync('DELETE FROM ' + table + ' WHERE entry_key IN (' + slots + ')', keys)
  }
}
