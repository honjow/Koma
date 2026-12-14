import { shelfRowsRevision } from '../deviceSync/DeviceSyncShelfApply'
import { common } from '@kit.AbilityKit'
import { relationalStore } from '@kit.ArkData'
import { taskpool } from '@kit.ArkTS'
import { hiTraceMeter } from '@kit.PerformanceAnalysisKit'
import type { Comic, ReadingProgress } from './ComicModels'
import type { HistoryPositionMatch, HistoryPositionRequest } from './HistoryLocalPositions'
import type { LibraryCategorySnapshotReader, LibraryWorkReference, PrepareShelfPositions } from './LibraryStore'
import { openUserDataSnapshotDatabase } from './UserDataDatabase'
import { LibraryRdbStorage, withShelfSnapshot } from './LibraryRdbStorage'
import type { LibraryReadingMetadata } from './LibraryRdbStorage'
import { LibraryLaunchSnapshot, liveLibraryWriteRevision, PersistedComic, PersistedLibraryStoreDocument,
  readLibraryLaunchSnapshot, summarizeShelfComic } from './LibraryPersistence'
import { ProgressChapter, ProgressPage, queryRemoteWorks, queryRemoteChapters, queryRemotePage } from './RemoteProgressProjection'
import { ReaderRdbStorage, RECENT_SHELF_PAGE_SIZE } from './ReaderRdbStorage'
import { readReaderPositions, readRecentReaderPositions, RecentPositionKey } from './ReaderDataRows'
import type { ReaderSessionDocumentSnapshot, StartupPositionReceiver } from './ReaderSessionStore'

interface StartupShelfData {
  library: LibraryLaunchSnapshot
  positions?: ReadingProgress[]
  recent?: RecentPositionKey[]
}

/** @throws 必需数据缺失时不发布半份启动书架。 */
@Concurrent
async function readStartupShelf(context: common.UIAbilityContext, category: string,
  includePositions: boolean): Promise<StartupShelfData | undefined> {
  hiTraceMeter.startTrace('KomaStartupShelfRead', 0)
  try {
    return await withShelfSnapshot(context, (database: LibraryRdbStorage, snapshot: relationalStore.Transaction):
      StartupShelfData | undefined => {
      const library = readLibraryLaunchSnapshot(database, category, snapshot)
      if (library === undefined) return undefined
      const result: StartupShelfData = { library }
      if (!includePositions) return result
      const works = library.saved.comics
      hiTraceMeter.startTrace('KomaStartupPositions', works.length)
      try {
        result.positions = readReaderPositions(snapshot, works.map((comic: Comic): string => comic.id))
      } catch (_error) {
        // Keep the shelf snapshot usable. The reader will retry all missing
        // IDs on demand rather than treating a partial result as an empty one.
        console.warn('[Reader] step=startup_positions_failed')
      } finally {
        hiTraceMeter.finishTrace('KomaStartupPositions', works.length)
      }
      // With the full shelf every position is already known. A partial
      // shelf still needs the newest keys from outside the loaded category.
      if (library.category !== 'all' && result.positions !== undefined) {
        hiTraceMeter.startTrace('KomaStartupRecentKeys', 0)
        try {
          result.recent = readRecentReaderPositions(snapshot, RECENT_SHELF_PAGE_SIZE, 0, [], true)
        } catch (_error) {
          // Never publish an incomplete page as the end of reading history.
          console.warn('[Reader] step=startup_recent_keys_failed')
        } finally {
          hiTraceMeter.finishTrace('KomaStartupRecentKeys', 0)
        }
      }
      return result
    })
  } finally {
    hiTraceMeter.finishTrace('KomaStartupShelfRead', 0)
  }
}

export const STARTUP_SHELF_KEY = 'koma.startup.shelf'
export interface StartupShelf {
  take: (directory: string, category: string) => LibraryLaunchSnapshot | undefined
}

/** Keep raw shelf rows out of reactive state. Only the first page of this
 * WindowStage can take them, and only until the next committed shelf edit.
 * @throws 后台读取失败时由启动入口保留实时读取。 */
export async function prepareStartupShelf(context: common.UIAbilityContext, category: string,
  acceptPositions?: StartupPositionReceiver): Promise<StartupShelf | undefined> {
  const directory = context.filesDir
  const revision = liveLibraryWriteRevision(directory)
  if (revision === undefined) return undefined
  let snapshot = await taskpool.execute(readStartupShelf, context, category, acceptPositions !== undefined) as
    StartupShelfData | undefined
  if (snapshot === undefined || revision !== liveLibraryWriteRevision(directory)) return undefined
  return {
    take: (path: string, requested: string): LibraryLaunchSnapshot | undefined => {
      const ready = snapshot
      snapshot = undefined
      if (path !== directory || requested !== category || revision !== liveLibraryWriteRevision(directory)) return undefined
      if (ready?.positions !== undefined) {
        acceptPositions?.(ready.library.saved.comics, ready.positions, ready.recent === undefined ? undefined : {
          keys: ready.recent, current: (): boolean => revision === liveLibraryWriteRevision(directory),
        })
      }
      return ready?.library
    },
  }
}

interface ShelfCategorySnapshot {
  works: Comic[]
  order?: string[]
}

/** @throws 书架查询不完整时由历史页按当前进度重新核对。 */
@Concurrent
async function readHistoryWorks(context: common.UIAbilityContext, ids: string[]): Promise<Comic[]> {
  const rows = await withShelfSnapshot(context, (database: LibraryRdbStorage, snapshot: relationalStore.Transaction):
    PersistedComic[] => database.readWorkSummariesByIds(ids, snapshot))
  return rows.map(summarizeShelfComic)
}

/** @throws 后台读取失败时保留已有历史。 */
export async function loadHistoryWorks(context: common.UIAbilityContext, ids: string[]): Promise<Comic[]> {
  return await taskpool.execute(readHistoryWorks, context, ids) as Comic[]
}

/** @throws 本地目录必须在同一快照中核对完成。 */
@Concurrent
async function readHistoryPositions(context: common.UIAbilityContext,
  requests: HistoryPositionRequest[]): Promise<HistoryPositionMatch[]> {
  hiTraceMeter.startTrace('KomaHistoryPositionRead', requests.length)
  try {
    return await withShelfSnapshot(context,
      (database: LibraryRdbStorage, snapshot: relationalStore.Transaction): HistoryPositionMatch[] =>
        database.readHistoryPositions(requests, snapshot))
  } finally {
    hiTraceMeter.finishTrace('KomaHistoryPositionRead', requests.length)
  }
}

/** @throws 目录读取失败时保留实时逐本核对能力。 */
export async function loadHistoryPositions(context: common.UIAbilityContext,
  requests: HistoryPositionRequest[]): Promise<HistoryPositionMatch[]> {
  return await taskpool.execute(readHistoryPositions, context, requests) as HistoryPositionMatch[]
}

/** Async querySql alone leaves cursor traversal, grouping and hydration on the
 * UI thread. Read the four related tables together, without chapter/page catalogs.
 * @throws 读库、关闭或摘要校验失败时由实时书架重试原查询。 */
@Concurrent
async function readShelfCategory(context: common.UIAbilityContext, category: string, request: number,
  known: string[], overlap: boolean): Promise<ShelfCategorySnapshot> {
  hiTraceMeter.startTrace('KomaShelfCategoryQuery', request)
  try {
    const order: string[] | undefined = category === 'all' && known.length > 0 ? [] : undefined
    const idsReady = (ids: string[]): void => {
      if (!overlap) return
      try {
        taskpool.Task.sendData(ids)
      } catch (_error) {
        // The regular position pass below the query will cover all missing IDs.
        console.info('[Library] step=shelf_positions_prefetch_skipped')
      }
    }
    const works = await withShelfSnapshot(context,
      (database: LibraryRdbStorage, snapshot: relationalStore.Transaction): PersistedComic[] =>
        order === undefined ? database.readWorkSummaries(category, snapshot) :
          database.readRemainingShelfWorks(snapshot, known, order, idsReady))
    return { works: works.map(summarizeShelfComic), order }
  } finally {
    hiTraceMeter.finishTrace('KomaShelfCategoryQuery', request)
  }
}

// Use the same module as the live library. ApplicationContext can resolve a
// different store. Keep the reader on the page's service, not the global RDB.
export function shelfCategorySnapshotReader(context: common.UIAbilityContext): LibraryCategorySnapshotReader {
  let request = 0
  return async (category: string, known: Comic[], preparePositions?: PrepareShelfPositions): Promise<Comic[]> => {
    const ids = known.map((work: Comic): string => work.id)
    let result: ShelfCategorySnapshot
    if (category === 'all' && ids.length > 0 && preparePositions !== undefined) {
      // The order scan knows the missing IDs before the expensive joins. Let
      // the normal progress reader run in parallel. A late or failed hint is
      // harmless: the page still checks the actual IDs after merging live edits.
      const task = new taskpool.Task(readShelfCategory, context, category, ++request, ids, true)
      let waiting: Promise<void> | undefined
      let closed = false
      task.onReceiveData((missing: string[]): void => {
        if (closed) return
        waiting = preparePositions(missing).catch((): void => {
          console.info('[Library] step=shelf_positions_prefetch_failed')
        })
      })
      try {
        result = await taskpool.execute(task) as ShelfCategorySnapshot
      } finally {
        closed = true
      }
      if (waiting !== undefined) await waiting
    } else {
      result = await taskpool.execute(readShelfCategory, context, category, ++request, ids, false) as ShelfCategorySnapshot
    }
    if (result.order === undefined) return result.works
    const byId = new Map<string, Comic>()
    for (const row of known) byId.set(row.id, row)
    for (const row of result.works) byId.set(row.id, row)
    return result.order.map((id: string): Comic => {
      const row = byId.get(id)
      if (row === undefined) throw new Error('incomplete_shelf_snapshot')
      return row
    })
  }
}

export interface ReadingSyncDatabaseInput {
  works: LibraryReadingMetadata[]
  reading: ReaderSessionDocumentSnapshot
}

/** @throws 数据库打开、读取或关闭失败时向同步流程传播，不返回不完整快照。 */
@Concurrent
export async function readReadingSyncDatabaseInput(context: common.UIAbilityContext): Promise<ReadingSyncDatabaseInput> {
  const store = await openUserDataSnapshotDatabase(context)
  try {
    return { works: new LibraryRdbStorage(store).readReadingMetadata(), reading: new ReaderRdbStorage(store).readForSync() }
  } finally {
    await store.close()
  }
}

export interface ShelfSyncDatabaseInput {
  library?: PersistedLibraryStoreDocument
  revision: string
}

/** @throws 数据库打开、读取或关闭失败时向同步流程传播，不返回不完整快照。 */
@Concurrent
export async function readShelfSyncDatabaseInput(context: common.UIAbilityContext): Promise<ShelfSyncDatabaseInput> {
  const store = await openUserDataSnapshotDatabase(context)
  try {
    const library = new LibraryRdbStorage(store).readShelfSync()
    return { library, revision: shelfRowsRevision(library) }
  } finally { await store.close() }
}

/** Deletion recovery needs the exact content of the deleted works.
 * @throws 读取、缺失作品或数据库关闭失败时向恢复流程传播。 */
@Concurrent
export async function readShelfWorksForRecovery(context: common.UIAbilityContext, comicIds: string[]): Promise<PersistedComic[]> {
  const store = await openUserDataSnapshotDatabase(context)
  try {
    const library = new LibraryRdbStorage(store)
    const works: PersistedComic[] = []
    for (const id of comicIds) {
      const work = library.readWork(id)
      if (work === undefined) throw new Error('sync_local_changed')
      works.push(work)
    }
    return works
  } finally {
    await store.close()
  }
}

/** @throws 作品、章节和目标页分开读取，不跨远端请求持有数据库快照。 */
@Concurrent
async function remoteWorks(context: common.UIAbilityContext): Promise<LibraryWorkReference[]> {
  return withShelfSnapshot(context, (_db: LibraryRdbStorage, tx: relationalStore.Transaction) => queryRemoteWorks(tx))
}

/** @throws 后台目录读取失败时保留现有进度。 */
@Concurrent
async function remoteChapters(context: common.UIAbilityContext, work: LibraryWorkReference): Promise<ProgressChapter[]> {
  return withShelfSnapshot(context, (_db: LibraryRdbStorage, tx: relationalStore.Transaction) =>
    queryRemoteChapters(tx, work))
}

/** @throws 等待远端期间记录被替换时取消保存。 */
@Concurrent
async function remotePage(context: common.UIAbilityContext, work: LibraryWorkReference, chapter: ProgressChapter,
  pageIndex: number): Promise<ProgressPage> {
  return withShelfSnapshot(context, (_db: LibraryRdbStorage, tx: relationalStore.Transaction) =>
    queryRemotePage(tx, work, chapter, pageIndex))
}

/** @throws 后台读取失败时通知本轮同步。 */
export async function readRemoteWorks(context: common.UIAbilityContext): Promise<LibraryWorkReference[]> {
  return await taskpool.execute(remoteWorks, context) as LibraryWorkReference[]
}

/** @throws 后台读取失败时通知当前作品。 */
export async function readRemoteChapters(context: common.UIAbilityContext,
  work: LibraryWorkReference): Promise<ProgressChapter[]> {
  return await taskpool.execute(remoteChapters, context, work) as ProgressChapter[]
}

/** @throws 后台读取失败时通知当前作品。 */
export async function readRemotePageId(context: common.UIAbilityContext, work: LibraryWorkReference,
  chapter: ProgressChapter, pageIndex: number): Promise<string | undefined> {
  const page = await taskpool.execute(remotePage, context, work, chapter, pageIndex) as ProgressPage
  return page.id
}
