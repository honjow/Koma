import { SyncFact, SyncVersion, checkedSyncFact, mergeSyncFact, syncObserves, syncVisibleHeads } from './DeviceSyncFacts'
import { SyncPositionValue, SyncRecentValue, syncKeyParts } from './DeviceSyncData'
import { SyncDataset, SyncShardRef, rewriteSharedSyncShard } from './DeviceSyncWire'

function sameChapterRecord(key: string, old: string, next: string): boolean {
  if (syncKeyParts(key)[0] === 'position') {
    return (JSON.parse(old) as SyncPositionValue).total === (JSON.parse(next) as SyncPositionValue).total
  }
  const a = JSON.parse(old) as SyncRecentValue
  const b = JSON.parse(next) as SyncRecentValue
  return a.chapter === b.chapter && a.title === b.title && a.sourceName === b.sourceName &&
    a.chapterTitle === b.chapterTitle && a.workUrl === b.workUrl
}

export function rewritePageDeltaShard(dataset: string, shard: SyncShardRef, rows: SyncFact[],
  updates: SyncFact[], epoch: number): SyncDataset | undefined {
  const replacements = new Map<string, SyncFact>()
  for (const local of updates) {
    const remote = rows.find((row: SyncFact): boolean => row.key === local.key)
    if (remote === undefined || remote.barriers.length > 0 || remote.cleared.length > 0) return undefined
    const next = syncVisibleHeads(local)
    const before = syncVisibleHeads(remote)
    // The normal planner owns concurrent progress, deletions, and metadata
    // changes. A page delta advances an already published chapter on a
    // causally observed head and carries the exact existing fact forward.
    if (next.length !== 1 || before.length !== 1 || !syncObserves(next[0].observed, before[0].version) ||
      !remote.seen.every((version: SyncVersion): boolean => syncObserves(local.seen, version)) ||
      !sameChapterRecord(local.key, before[0].value, next[0].value)) return undefined
    const merged = mergeSyncFact(local, remote)
    if (JSON.stringify(merged) !== JSON.stringify(checkedSyncFact(local))) return undefined
    replacements.set(local.key, merged)
  }
  return rewriteSharedSyncShard(dataset, shard,
    rows.map((row: SyncFact): SyncFact => replacements.get(row.key) ?? row), epoch)
}
