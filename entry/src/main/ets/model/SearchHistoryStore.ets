import { BackupRestoreActivity } from './BackupRestoreActivity'
import { safeSyncSearch, syncSearchIdentity } from '../deviceSync/DeviceSyncData'
import { signalDeviceSyncChange, signalDeviceSyncSearchRemoved } from '../deviceSync/DeviceSyncSignals'
import { common } from '@kit.AbilityKit'
import { preferences, relationalStore } from '@kit.ArkData'
import { taskpool } from '@kit.ArkTS'
import { CrossSearchSourceFilter } from './CrossSearchService'
import { copyLibrarySearchSource } from './LibrarySearchQuery'
import { packRecentSearches, RecentSearchBlock, RecentSearchHistory } from './RecentSearchHistory'
import { DEFAULT_SEARCH_MATCH_MODE, normalizeSearchMatchMode, SearchMatchMode } from './SearchMatchMode'
import { hasUserDataMigration, markUserDataMigration, openUserDataDatabase } from './UserDataDatabase'
import { writeUserRecords } from './UserKeyedRecords'
import {
  addSearchHistoryEntry, normalizeSearchHistoryEntries, normalizeSearchSourceFilter, parseStoredSearchHistory,
  planSearchHistoryChanges, readHistoryForEdit, removeSearchHistoryEntry, SearchHistoryChanges, SearchHistoryEntry,
  SearchHistoryScope, SearchHistorySyncRevision, StoredSearchHistoryEntry, writeSearchHistoryChanges,
} from './SearchHistoryRows'

export {
  addSearchHistoryEntry, fingerprintSearchHistoryRows, normalizeSearchHistoryEntries, normalizeSearchHistoryForSync,
  normalizeSearchSourceFilter, parseStoredSearchHistory, readSearchHistoryRows, recentSearchHistoryEntries,
  removeSearchHistoryEntry, searchHistoryEntryKey, searchHistorySyncLocale,
} from './SearchHistoryRows'
export type {
  SearchHistoryEntry, SearchHistoryRecord, SearchHistoryScope, SearchHistorySyncRevision, StoredSearchHistoryEntry,
} from './SearchHistoryRows'

export const SEARCH_HISTORY_STORE_NAME: string = 'koma_search_history_v1'
export const SEARCH_HISTORY_QUERIES_KEY: string = 'search.history.queries'
export const SEARCH_SOURCE_FILTER_KEY: string = 'search.source.filter'
const SEARCH_RESULTS_ONLY_KEY: string = 'search.results.only'
const SEARCH_MATCH_MODE_KEY: string = 'search.match.mode'
const HISTORY_MIGRATION = 'search-history-from-preferences-v1'
const SHARED_HISTORY_MIGRATION = 'search-history-shared-terms-v1'

interface SearchHistoryMutation {
  blocks: RecentSearchBlock[]
  changes?: SearchHistoryChanges
  termRemoved?: boolean
}

/** @throws 旧格式读取或解析失败时不写入迁移标记。 */
@Concurrent
async function prepareHistoryMigration(context: common.UIAbilityContext, legacy?: string): Promise<SearchHistoryChanges> {
  if (legacy !== undefined) return planSearchHistoryChanges([], parseStoredSearchHistory(legacy))
  const previous = await readHistoryForEdit(context)
  return planSearchHistoryChanges(previous, previous.map((row: StoredSearchHistoryEntry): SearchHistoryEntry => row.value))
}

/** @throws 读取失败时向搜索页传播，不以空历史代替。 */
@Concurrent
async function loadSearchEntries(context: common.UIAbilityContext): Promise<RecentSearchBlock[]> {
  const rows = await readHistoryForEdit(context)
  const keys = new Map<SearchHistoryEntry, string>()
  const entries = normalizeSearchHistoryEntries(rows.map((row: StoredSearchHistoryEntry): SearchHistoryEntry => row.value),
    Date.now(), keys)
  return packRecentSearches(entries, keys)
}

/** @throws 读取或整理失败时不发布变更。 */
@Concurrent
async function prepareHistoryRecord(context: common.UIAbilityContext, query: string,
  scope?: SearchHistoryScope): Promise<SearchHistoryMutation> {
  const previous = await readHistoryForEdit(context)
  const keys = new Map<SearchHistoryEntry, string>()
  const entries = addSearchHistoryEntry(previous.map((row: StoredSearchHistoryEntry): SearchHistoryEntry => row.value),
    query, Date.now(), scope, keys)
  return { blocks: packRecentSearches(entries, keys), changes: planSearchHistoryChanges(previous, entries) }
}

/** @throws 读取或整理失败时不发布删除。 */
@Concurrent
async function prepareHistoryRemoval(context: common.UIAbilityContext, query: string,
  scope?: SearchHistoryScope): Promise<SearchHistoryMutation> {
  const previous = await readHistoryForEdit(context)
  const term = syncSearchIdentity(query)
  const matching: StoredSearchHistoryEntry[] = []
  const others: SearchHistoryEntry[] = []
  for (const row of previous) {
    if (syncSearchIdentity(row.value.query) === term) matching.push(row)
    else others.push(row.value)
  }
  // Removing a term can change its representative, but owns no other term.
  const kept = removeSearchHistoryEntry(matching.map(row => row.value), query, scope)
  const changes = matching.length > 0 ? planSearchHistoryChanges(matching, kept) : undefined
  const keys = new Map<SearchHistoryEntry, string>()
  const blocks = packRecentSearches(normalizeSearchHistoryEntries(others.concat(kept), Date.now(), keys), keys)
  return { blocks, changes, termRemoved: kept.length === 0 }
}

/** @throws 写入和回滚均须按当前完整的两张表计算差异，读取失败时中止。 */
@Concurrent
async function prepareHistoryReplacement(context: common.UIAbilityContext, entries: SearchHistoryEntry[]): Promise<SearchHistoryChanges> {
  return planSearchHistoryChanges(await readHistoryForEdit(context), normalizeSearchHistoryEntries(entries))
}

/** @throws 云同步后的剩余词读取失败时不删除本机范围。 */
@Concurrent
async function prepareCloudRemovals(context: common.UIAbilityContext, terms: Set<string>): Promise<SearchHistoryChanges | undefined> {
  const rows = await readHistoryForEdit(context)
  const restored = new Set(rows.filter(row => row.table === 'search_history').map(row => row.key))
  const removed = rows.filter(row => {
    const term = syncSearchIdentity(row.value.query)
    return terms.has(term) && !restored.has(term) && safeSyncSearch(row.value.query)
  })
  return removed.length > 0 ? planSearchHistoryChanges(removed, []) : undefined
}

// Search pages and WebDAV share one write order, including the first migration.
const searchHistoryOperations: Map<string, Promise<void>> = new Map()

export class SearchHistoryStore {
  private context: common.UIAbilityContext

  constructor(context: common.UIAbilityContext) {
    this.context = context
  }

  private ordered<T>(operation: () => Promise<T>): Promise<T> {
    const key = this.context.filesDir
    const result = (searchHistoryOperations.get(key) ?? Promise.resolve()).then(operation)
    searchHistoryOperations.set(key, result.then(() => {}, () => {}))
    return result
  }

  async load(): Promise<SearchHistoryEntry[]> {
    return (await this.loadRecent()).all()
  }

  async loadRecent(): Promise<RecentSearchHistory> {
    return this.ordered(async (): Promise<RecentSearchHistory> => {
      await this.historyStore()
      const blocks = await taskpool.execute(loadSearchEntries, this.context) as RecentSearchBlock[]
      return new RecentSearchHistory(blocks)
    })
  }

  async prepareStorage(): Promise<void> {
    await this.ordered(() => this.historyStore())
  }

  /** @throws 打开或迁移搜索历史失败时向调用者传播。 */
  private async historyStore(): Promise<relationalStore.RdbStore> {
    const store = await openUserDataDatabase(this.context)
    if (hasUserDataMigration(store, SHARED_HISTORY_MIGRATION)) return store
    let legacy: string | undefined = undefined
    if (!hasUserDataMigration(store, HISTORY_MIGRATION)) {
      const value = await (await this.preferences()).get(SEARCH_HISTORY_QUERIES_KEY, '[]')
      if (typeof value !== 'string') throw new Error('search_history_invalid')
      legacy = value
    }
    const changes = await taskpool.execute(prepareHistoryMigration, this.context, legacy) as SearchHistoryChanges
    // Commit even an empty migration. A later clear cannot reread the old key.
    this.writeHistory(store, changes, true)
    return store
  }

  /** @throws 搜索历史事务失败时向调用方传播，不发布未提交的变更。 */
  private writeHistory(store: relationalStore.RdbStore, changes: SearchHistoryChanges, migrating: boolean = false): void {
    // Only the prepared SQL is published here. Never yield in the transaction.
    writeUserRecords(store, (): void => {
      if (migrating && hasUserDataMigration(store, SHARED_HISTORY_MIGRATION)) return
      writeSearchHistoryChanges(store, changes)
      if (migrating) {
        markUserDataMigration(store, HISTORY_MIGRATION)
        markUserDataMigration(store, SHARED_HISTORY_MIGRATION)
      }
    })
  }

  /** Keep snapshot reads ordered with migration and edits. The worker returns
   * the projection directly so the caller never assembles a history payload. */
  captureDeviceSyncSnapshot<T, Input = SearchHistorySyncRevision>(
    project: (context: common.UIAbilityContext, input?: Input) => Promise<T>, input?: Input): Promise<T> {
    return this.ordered(async (): Promise<T> => {
      await this.historyStore()
      return taskpool.execute(project, this.context, input) as Promise<T>
    })
  }

  async record(query: string, scope?: SearchHistoryScope): Promise<SearchHistoryEntry[]> {
    return (await this.recordRecent(query, scope)).all()
  }

  async remove(query: string, scope?: SearchHistoryScope): Promise<SearchHistoryEntry[]> {
    return (await this.removeRecent(query, scope)).all()
  }

  recordRecent(query: string, scope?: SearchHistoryScope): Promise<RecentSearchHistory> {
    return this.changeTerm(query, scope, false)
  }

  removeRecent(query: string, scope?: SearchHistoryScope): Promise<RecentSearchHistory> {
    return this.changeTerm(query, scope, true)
  }

  private changeTerm(query: string, scope: SearchHistoryScope | undefined, removing: boolean): Promise<RecentSearchHistory> {
    return BackupRestoreActivity.runWrite(() => this.ordered(async (): Promise<RecentSearchHistory> => {
      const store = await this.historyStore()
      const prepare = removing ? prepareHistoryRemoval : prepareHistoryRecord
      const input: SearchHistoryScope | undefined = scope === undefined ? undefined : {
        sourceFilter: scope.sourceFilter, syncSourceSet: scope.syncSourceSet, librarySource: copyLibrarySearchSource(scope.librarySource),
      }
      const result = await taskpool.execute(prepare, this.context, query, input) as SearchHistoryMutation
      if (result.changes !== undefined) this.writeHistory(store, result.changes)
      if (!removing) signalDeviceSyncChange('search-history')
      else if (result.termRemoved) signalDeviceSyncSearchRemoved(query)
      return new RecentSearchHistory(result.blocks)
    }))
  }

  async clear(): Promise<void> {
    return BackupRestoreActivity.runWrite(() => this.ordered(async (): Promise<void> => {
      await this.replaceHistory([])
      signalDeviceSyncSearchRemoved()
    }))
  }

  async applyDeviceSyncEntries(entries: SearchHistoryEntry[]): Promise<void> {
    return this.ordered(() => this.replaceHistory(entries))
  }

  /** @throws 准备或写入失败时由调用方处理回滚。 */
  private async replaceHistory(entries: SearchHistoryEntry[]): Promise<void> {
    const store = await this.historyStore()
    const changes = await taskpool.execute(prepareHistoryReplacement, this.context, entries) as SearchHistoryChanges
    this.writeHistory(store, changes)
  }

  async applyCloudTermRemovals(terms: Set<string>): Promise<void> {
    if (terms.size === 0) return
    await this.ordered(async (): Promise<void> => {
      const store = await this.historyStore()
      const changes = await taskpool.execute(prepareCloudRemovals, this.context, terms) as SearchHistoryChanges | undefined
      if (changes !== undefined) this.writeHistory(store, changes)
    })
  }

  async loadSourceFilter(): Promise<CrossSearchSourceFilter> {
    return this.ordered(async (): Promise<CrossSearchSourceFilter> => {
      const store = await this.preferences()
      const value = await store.get(SEARCH_SOURCE_FILTER_KEY, 'all') as string
      return normalizeSearchSourceFilter(value)
    })
  }

  async saveSourceFilter(sourceFilter: CrossSearchSourceFilter): Promise<CrossSearchSourceFilter> {
    return BackupRestoreActivity.runWrite(() => this.ordered(async (): Promise<CrossSearchSourceFilter> => {
      const normalized = normalizeSearchSourceFilter(sourceFilter)
      await this.commit(await this.preferences(), SEARCH_SOURCE_FILTER_KEY, normalized)
      return normalized
    }))
  }

  async loadResultsOnly(): Promise<boolean> {
    return this.ordered(async (): Promise<boolean> => {
      return await (await this.preferences()).get(SEARCH_RESULTS_ONLY_KEY, 'false') === 'true'
    })
  }

  async loadMatchMode(): Promise<SearchMatchMode> {
    return this.ordered(async (): Promise<SearchMatchMode> => {
      const value = await (await this.preferences()).get(SEARCH_MATCH_MODE_KEY,
        DEFAULT_SEARCH_MATCH_MODE) as string
      return normalizeSearchMatchMode(value)
    })
  }

  async saveMatchMode(mode: SearchMatchMode): Promise<SearchMatchMode> {
    return BackupRestoreActivity.runWrite(() => this.ordered(async (): Promise<SearchMatchMode> => {
      const normalized = normalizeSearchMatchMode(mode)
      await this.commit(await this.preferences(), SEARCH_MATCH_MODE_KEY, normalized)
      return normalized
    }))
  }

  async saveResultsOnly(value: boolean): Promise<void> {
    return BackupRestoreActivity.runWrite(() => this.ordered(async (): Promise<void> => {
      await this.commit(await this.preferences(), SEARCH_RESULTS_ONLY_KEY, value ? 'true' : 'false')
    }))
  }

  /** @throws 写入或回滚偏好失败时向调用者传播。 */
  private async commit(store: preferences.Preferences, key: string, value: string): Promise<void> {
    const existed = await store.has(key)
    const previous = await store.get(key, '')
    try {
      await store.put(key, value)
      await store.flush()
    } catch (error) {
      if (existed) await store.put(key, previous)
      else await store.delete(key)
      await store.flush()
      throw error as Error
    }
  }

  /** @throws 打开搜索偏好失败时向调用者传播。 */
  private async preferences(): Promise<preferences.Preferences> {
    return preferences.getPreferences(this.context, SEARCH_HISTORY_STORE_NAME)
  }
}
