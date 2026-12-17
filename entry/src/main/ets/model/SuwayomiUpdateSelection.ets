import { LibraryChapterUpdate } from './LibraryChapterUpdates'
import { updateRowKey } from './LibraryUpdatePresentation'
import { PrivateLibraryRequestError } from '../remote/PrivateLibraryRequest'
import type { SuwayomiClient } from '../remote/SuwayomiClient'
import { SUWAYOMI_LOCAL_SOURCE_ID, suwayomiChapterId, suwayomiComicId, suwayomiId } from '../remote/SuwayomiModels'

export interface SuwayomiUpdateTarget extends LibraryChapterUpdate {
  read: boolean
  downloaded: boolean
  localSource: boolean
}

// "All" is a snapshot of identities, not an instruction to mount the full
// library. The ordinary update list keeps its independently paged viewport.
// A cancelled scan never publishes a partly selected set.
/** @throws 服务器翻页期间发生增删或重复时，保留用户之前的选择。 */
export async function collectUpdateSelection(client: SuwayomiClient, unread: boolean,
  active: () => boolean, progress: (done: number, total: number) => void,
  selected?: Map<string, LibraryChapterUpdate>): Promise<Map<string, SuwayomiUpdateTarget> | undefined> {
  const result = new Map<string, SuwayomiUpdateTarget>()
  // Refresh a few selected IDs even when their pages were evicted. For a
  // large selection, reuse the paged key scan without an unbounded IN list.
  if (selected?.size === 0) return result
  const ids = selected && selected.size <= 500 ? Array.from(selected.values()).map(
    (item: LibraryChapterUpdate): number => suwayomiId(item.chapterId, client.serverId, 'chapter')) : undefined
  let total: number = -1
  let tail: number | undefined
  while (active()) {
    const page = await client.releaseKeys(result.size, unread, ids, tail)
    if (!active()) return undefined
    if (total < 0) total = page.totalCount
    if (page.totalCount !== total || (!page.nodes.length && page.pageInfo?.hasNextPage)) {
      throw new PrivateLibraryRequestError('pagination')
    }
    for (const item of page.nodes) {
      const target: SuwayomiUpdateTarget = {
        comicId: suwayomiComicId(client.serverId, item.mangaId), chapterId: suwayomiChapterId(client.serverId, item.id),
        discoveredAt: Number(item.fetchedAt) * 1000, read: item.isRead, downloaded: item.isDownloaded,
        localSource: item.manga.sourceId === SUWAYOMI_LOCAL_SOURCE_ID }
      const key = updateRowKey(target)
      if (result.has(key)) throw new PrivateLibraryRequestError('pagination')
      result.set(key, target)
      tail = item.id
    }
    if ((result.size < total) !== !!page.pageInfo?.hasNextPage || result.size > total) {
      throw new PrivateLibraryRequestError('pagination')
    }
    progress(result.size, total)
    if (!page.pageInfo?.hasNextPage) {
      if (selected) {
        for (const key of Array.from(result.keys())) if (!selected.has(key)) result.delete(key)
      }
      return result
    }
    await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, 0) })
  }
  return undefined
}

// A local unread waiting to be sent can supersede a server read. An
// explicit newer mark-read must include that chapter in the confirmation.
export function actionableUpdates(rows: SuwayomiUpdateTarget[], pendingRead: Map<string, boolean>,
  queued?: Set<string>): SuwayomiUpdateTarget[] {
  return rows.filter((item: SuwayomiUpdateTarget): boolean => queued ?
    !item.localSource && !item.downloaded && !queued.has(item.chapterId) : !(pendingRead.get(item.chapterId) ?? item.read))
}
