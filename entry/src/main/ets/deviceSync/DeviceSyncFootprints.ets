import { common } from '@kit.AbilityKit'
import { taskpool } from '@kit.ArkTS'
import type { FootprintEvent } from '../model/FootprintTimeline'
import { prepareCloudFootprints, putFootprint, sharedFootprint } from '../model/FootprintScope'
import { deleteFootprints, footprintsById, sharedFootprints } from '../model/FootprintRows'
import { openPreparedUserDataWriter, openUserDataSnapshotDatabase } from '../model/UserDataDatabase'
import { writeUserRecords } from '../model/UserKeyedRecords'
import { sourceLibraryComicId } from '../model/SourceLibraryComic'
import { SyncFootprintValue, syncKey, syncKeyParts } from './DeviceSyncData'
import type { SyncLocalSnapshot, SyncLocalValue } from './DeviceSyncStorage'
import { syncDigest } from './DeviceSyncWire'

export interface FootprintChanges {
  ids: string[]
  before: FootprintEvent[]
  after: FootprintEvent[]
}

// Keep the entire IMMEDIATE transaction on the worker. Once the write lock
// is held, a synchronous page save on the UI thread can otherwise block the
// very callback that needs to commit or roll back the footprint changes.
/** @throws 隐私归属核对或提交失败时，禁止启动本轮足迹传输。 */
@Concurrent
export async function prepareCloudFootprintTransfer(context: common.UIAbilityContext): Promise<void> {
  const store = await openPreparedUserDataWriter(context)
  try {
    await prepareCloudFootprints(store)
  } finally {
    await store.close()
  }
}

/** @throws 不完整的快照绝不能被解释为批量清空。 */
@Concurrent
async function projectFootprints(context: common.UIAbilityContext, revisionOnly: boolean): Promise<SyncLocalSnapshot> {
  // A new id for each action allows simultaneous visits even to the same work.
  // Never derive an identity from the time on either device.
  const portable = (row: FootprintEvent): string | undefined => {
    const event = sharedFootprint(row)
    if (event === undefined) return undefined
    const value: SyncFootprintValue = { visit: event.visitId, origin: event.origin, form: event.form,
      source: event.sourceId, work: event.mangaId, title: event.title, sourceName: event.sourceName,
      cover: event.coverUri, chapter: event.chapter, start: event.startedAt, end: event.endedAt,
      marketName: event.marketName }
    // Escape-heavy optional artwork must not prevent a valid event being sent.
    const encoded = JSON.stringify(value)
    if (encoded.length <= 8192) return encoded
    value.cover = ''
    const reduced = JSON.stringify(value)
    return reduced.length <= 8192 ? reduced : undefined
  }

  const store = await openUserDataSnapshotDatabase(context)
  try {
    const values: SyncLocalValue[] = []
    const labels: Record<string, string> = {}
    let skipped = 0
    const chunks: string[] = []
    let pending = ''
    for (const row of sharedFootprints(store)) {
      const value = portable(row)
      if (value === undefined) {
        skipped++
        continue
      }
      const key = syncKey(['visit', row.id])
      pending += key + value + '\n'
      if (pending.length >= 65536) {
        chunks.push(syncDigest(pending))
        pending = ''
      }
      if (!revisionOnly) {
        labels[key] = row.title
        values.push({ key, value })
      }
    }
    chunks.push(syncDigest(pending))
    return { values, labels, revision: syncDigest(chunks.join('')), skipped }
  } finally {
    await store.close()
  }
}

/** @throws 读取或解码失败时保留原库，交由下一轮重新核对。 */
@Concurrent
async function prepareFootprints(context: common.UIAbilityContext, changes: SyncLocalValue[]): Promise<FootprintChanges> {
  const store = await openUserDataSnapshotDatabase(context)
  try {
    const ids: string[] = []
    const after: FootprintEvent[] = []
    for (const change of changes) {
      const parts = syncKeyParts(change.key)
      if (parts[0] !== 'visit' || parts.length !== 2) throw new Error('sync_unsupported_value')
      const id = parts[1]
      ids.push(id)
      if (change.value.length === 0) continue
      const row = JSON.parse(change.value) as SyncFootprintValue
      after.push({ id, visitId: row.visit, origin: row.origin, form: row.form, marketName: row.marketName,
        comicId: sourceLibraryComicId(row.source, row.work), sourceId: row.source, mangaId: row.work,
        title: row.title, sourceName: row.sourceName, coverUri: row.cover, chapter: row.chapter,
        startedAt: row.start, endedAt: row.end })
    }
    return { ids, before: footprintsById(store, ids), after }
  } finally {
    await store.close()
  }
}

/** @throws 仅替换已核对的事件键，失败由现有同步事务日志回放。 */
@Concurrent
async function replaceFootprints(context: common.UIAbilityContext, ids: string[], rows: FootprintEvent[]): Promise<void> {
  const store = await openPreparedUserDataWriter(context)
  try {
    writeUserRecords(store, (): void => {
      deleteFootprints(store, ids, false)
      for (const row of rows) putFootprint(store, row)
    })
  } finally {
    await store.close()
  }
}

/** @throws 读取失败应中止同步计划。 */
export async function footprintSyncSnapshot(context: common.UIAbilityContext, revisionOnly: boolean = false): Promise<SyncLocalSnapshot> {
  return taskpool.execute(projectFootprints, context, revisionOnly) as Promise<SyncLocalSnapshot>
}

/** @throws 不能在缺少原记录时建立恢复日志。 */
export async function footprintSyncChanges(context: common.UIAbilityContext, changes: SyncLocalValue[]): Promise<FootprintChanges> {
  return taskpool.execute(prepareFootprints, context, changes) as Promise<FootprintChanges>
}

/** @throws 未完成的写入必须进入同步回滚流程。 */
export async function applyFootprintChanges(context: common.UIAbilityContext, changes: FootprintChanges,
  committed: boolean): Promise<void> {
  await taskpool.execute(replaceFootprints, context, changes.ids, committed ? changes.after : changes.before)
}
