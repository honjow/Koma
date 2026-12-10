import { common } from '@kit.AbilityKit'
import { hiTraceMeter } from '@kit.PerformanceAnalysisKit'
import { readSearchHistoryForSync, SearchHistoryEntry } from '../model/SearchHistoryStore'
import { safeSyncSearch, syncKey, syncSearchIdentity, SyncSearchValue } from './DeviceSyncData'
import type { SyncLocalSnapshot, SyncLocalValue } from './DeviceSyncStorage'
import { syncDigest } from './DeviceSyncWire'

/** Read, normalize and project in one task. The revision still covers the
 * complete local history so an edit to a local-only entry can fence a commit. */
@Concurrent
export async function projectDatabaseSearchSnapshot(context: common.UIAbilityContext): Promise<SyncLocalSnapshot> {
  const entries = await readSearchHistoryForSync(context)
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
    return { values, labels, revision: syncDigest(JSON.stringify(entries)), skipped: 0 }
  } finally {
    hiTraceMeter.finishSyncTrace(hiTraceMeter.HiTraceOutputLevel.COMMERCIAL)
  }
}
