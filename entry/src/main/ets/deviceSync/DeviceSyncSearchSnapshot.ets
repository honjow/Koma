import { common } from '@kit.AbilityKit'
import { hiTraceMeter } from '@kit.PerformanceAnalysisKit'
import {
  fingerprintSearchHistoryRows, normalizeSearchHistoryForSync, readSearchHistoryRows, searchHistorySyncLocale,
  SearchHistoryEntry, SearchHistorySyncRevision,
} from '../model/SearchHistoryStore'
import { safeSyncSearch, syncKey, syncSearchIdentity, SyncSearchValue } from './DeviceSyncData'
import type { SyncLocalSnapshot, SyncLocalValue } from './DeviceSyncStorage'
import { syncDigest } from './DeviceSyncWire'

export interface DatabaseSearchSnapshot {
  snapshot: SyncLocalSnapshot
  hint?: SearchHistorySyncRevision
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
