import { common } from '@kit.AbilityKit'
import { hiTraceMeter } from '@kit.PerformanceAnalysisKit'
import {
  fingerprintSearchHistoryRows, normalizeSearchHistoryEntries, normalizeSearchHistoryForSync, readSearchHistoryRows, searchHistorySyncLocale,
  SearchHistoryEntry, SearchHistorySyncRevision,
} from '../model/SearchHistoryStore'
import { safeSyncSearch, syncKey, syncKeyParts, syncSearchIdentity, SyncSearchValue } from './DeviceSyncData'
import type { SyncLocalSnapshot, SyncLocalValue } from './DeviceSyncStorage'
import { syncDigest } from './DeviceSyncWire'

export interface DatabaseSearchSnapshot {
  snapshot: SyncLocalSnapshot
  hint?: SearchHistorySyncRevision
}

export interface DatabaseSearchEdit {
  previous: SearchHistoryEntry[]
  next: SearchHistoryEntry[]
}

/** Keep both images for rollback. Do not merge against the portable projection,
 * which omits local scopes and unsafe words.
 * @throws 不完整的查询或无效变更中止本轮，不能用部分结果覆盖原库。 */
@Concurrent
export async function prepareDatabaseSearchEdit(context: common.UIAbilityContext,
  changes?: SyncLocalValue[]): Promise<DatabaseSearchEdit> {
  const previous = normalizeSearchHistoryForSync(await readSearchHistoryRows(context))
  hiTraceMeter.startSyncTrace(hiTraceMeter.HiTraceOutputLevel.COMMERCIAL, 'KomaDeviceSyncMergeSearch')
  try {
    // The wire identity and the UI's locale/scope key differ. Keep the original
    // row order until all edits have run. In particular, a legacy source-set
    // deletion may expose another local representative of the same word.
    const next = previous.slice()
    const positions = new Map<string, number[]>()
    const removed = new Set<number>()
    for (let i = 0; i < next.length; i++) {
      const term = syncSearchIdentity(next[i].query)
      const slots = positions.get(term)
      if (slots === undefined) positions.set(term, [i])
      else slots.push(i)
    }
    for (const change of changes ?? []) {
      const key = syncKeyParts(change.key)
      const term = key[1]
      const slots = positions.get(term)
      if (change.value === '') {
        if (slots === undefined) continue
        const kept = slots.filter((i: number): boolean => {
          if (key.length === 3 && next[i].syncSourceSet !== key[2]) return true
          removed.add(i)
          return false
        })
        if (kept.length === 0) positions.delete(term)
        else positions.set(term, kept)
        continue
      }
      const value = JSON.parse(change.value) as SyncSearchValue
      if (slots === undefined) {
        positions.set(term, [next.length])
        next.push(key.length === 3 ? { query: value.text, updatedAt: value.date, sourceFilter: 'source', syncSourceSet: key[2] } :
          { query: value.text, updatedAt: value.date })
      } else {
        const current = next[slots[0]]
        if ((key.length === 2 || current.updatedAt < value.date) &&
          (current.updatedAt !== value.date || current.query !== value.text)) {
          next[slots[0]] = { query: value.text, updatedAt: value.date, sourceFilter: current.sourceFilter,
            librarySource: current.librarySource }
        }
      }
    }
    const kept = next.filter((_entry: SearchHistoryEntry, i: number): boolean => !removed.has(i))
    return { previous, next: normalizeSearchHistoryEntries(kept) }
  } finally {
    hiTraceMeter.finishSyncTrace(hiTraceMeter.HiTraceOutputLevel.COMMERCIAL)
  }
}

/** Read, normalize and project in one task. The revision still covers the
 * complete local history so an edit to a local-only entry can fence a commit.
 * @throws 读取失败时向同步计划传播，不能将读取失败同步为空历史。 */
@Concurrent
export async function projectDatabaseSearchSnapshot(context: common.UIAbilityContext): Promise<DatabaseSearchSnapshot> {
  const rows = await readSearchHistoryRows(context)
  const locale = searchHistorySyncLocale()
  const fingerprint = fingerprintSearchHistoryRows(rows, locale)
  const entries = normalizeSearchHistoryForSync(rows)
  hiTraceMeter.startSyncTrace(hiTraceMeter.HiTraceOutputLevel.COMMERCIAL, 'KomaDeviceSyncProjectSearchSnapshot')
  try {
    const terms = new Map<string, SearchHistoryEntry>()
    for (const item of entries) {
      if (!safeSyncSearch(item.query)) continue
      const key = syncSearchIdentity(item.query)
      if ((terms.get(key)?.updatedAt ?? 0) <= item.updatedAt) terms.set(key, item)
    }
    const values: SyncLocalValue[] = []
    const labels: Record<string, string> = {}
    terms.forEach((item: SearchHistoryEntry, term: string): void => {
      const key = syncKey(['query', term])
      const value: SyncSearchValue = { text: item.query, date: item.updatedAt }
      values.push({ key, value: JSON.stringify(value) })
      labels[key] = item.query
    })
    const revision = syncDigest(JSON.stringify(entries))
    const snapshot: SyncLocalSnapshot = { values, labels, revision, skipped: 0 }
    const hint: SearchHistorySyncRevision | undefined = fingerprint !== undefined && locale === searchHistorySyncLocale() ?
      { fingerprint, revision } : undefined
    return { snapshot, hint }
  } finally {
    hiTraceMeter.finishSyncTrace(hiTraceMeter.HiTraceOutputLevel.COMMERCIAL)
  }
}

/** A commit still rereads both tables. Reuse only the revision of the exact
 * input already normalized for this plan. Recovered plans and changed inputs
 * use the same canonical revision calculation as before.
 * @throws 重新读取失败时中止提交，不能仅凭旧摘要放行。 */
@Concurrent
export async function verifyDatabaseSearchRevision(context: common.UIAbilityContext,
  hint?: SearchHistorySyncRevision): Promise<string> {
  const rows = await readSearchHistoryRows(context)
  if (hint !== undefined && fingerprintSearchHistoryRows(rows, searchHistorySyncLocale()) === hint.fingerprint) {
    hiTraceMeter.traceByValue('KomaDeviceSyncSearchRevisionReused', 1)
    return hint.revision
  }
  return syncDigest(JSON.stringify(normalizeSearchHistoryForSync(rows)))
}
