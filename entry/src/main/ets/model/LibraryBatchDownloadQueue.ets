import { Chapter, Comic, ComicId, ComicSourceKind } from './ComicModels'
import { LibraryStore } from './LibraryStore'
import { ReaderSessionStore } from './ReaderSessionStore'
import { selectedChapterIdsInReadingOrder } from './ReaderChapterSequence'
import { OfflineDownloadQueueEntry, OfflineDownloadQueueStore, offlineDownloadTaskKey } from './OfflineDownloadQueueStore'
import { OfflineDownloadManifestScanTarget, OfflineDownloadStatus } from './OfflineDownloadStore'
import { inspectIndexedChaptersAsync } from './OfflineDownloadManifestWorker'
import { OfflineDownloadRuntime } from './OfflineDownloadRuntime'
import { OfflineDownloadService } from './OfflineDownloadService'

export interface LibraryBatchDownloadTarget {
  comicId: ComicId
  chapterId: string
  comicTitle: string
  chapterTitle: string
  pageCount: number
}

export interface LibraryBatchDownloadPlan {
  comicCount: number
  matchedChapterCount: number
  downloadedCount: number
  existingCount: number
  unavailableComicCount: number
  targets: LibraryBatchDownloadTarget[]
}

// Creates only new queue entries. Execution/hydration stays with DownloadsPage and OfflineDownloadService.
export class LibraryBatchDownloadQueue {
  private readonly queue: OfflineDownloadQueueStore
  private readonly filesDir: string
  private readonly runtimeKeyValue: string
  private readonly library: LibraryStore
  private readonly reader: ReaderSessionStore

  constructor(filesDir: string, library: LibraryStore, reader: ReaderSessionStore, runtimeKey?: string) {
    this.filesDir = filesDir
    this.runtimeKeyValue = runtimeKey ?? filesDir
    this.library = library
    this.reader = reader
    this.queue = new OfflineDownloadQueueStore(filesDir, this.runtimeKeyValue)
  }

  // A detached Suwayomi chapter can still hold offline pages and progress.
  // It stays readable but must not become a new shelf download. Re-evaluate
  // the current catalogue at both preview and confirmation.
  private availableChapters(comic: Comic): Chapter[] {
    if (comic.sourceKind !== ComicSourceKind.SUWAYOMI_REMOTE ||
      comic.sourceMetadata?.sharedChapterIds === undefined) return comic.chapters
    const live = new Set<string>(comic.sourceMetadata.sharedChapterIds)
    return comic.chapters.filter((chapter: Chapter): boolean => live.has(chapter.id))
  }

  private isRemoteComic(comic: Comic): boolean {
    return comic.sourceKind === ComicSourceKind.PRIVATE_LIBRARY || comic.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE ||
      comic.sourceKind === ComicSourceKind.KOMGA_REMOTE || comic.sourceKind === ComicSourceKind.KAVITA_REMOTE ||
      comic.sourceKind === ComicSourceKind.OPDS_REMOTE || comic.sourceKind === ComicSourceKind.WEBDAV_REMOTE
  }

  private existingStatus(comicId: ComicId, chapterId: string,
    queued: Map<string, OfflineDownloadQueueEntry>): OfflineDownloadStatus | undefined {
    const entry = queued.get(offlineDownloadTaskKey({ comicId, chapterId }))
    if (entry !== undefined) {
      return entry.status
    }
    return OfflineDownloadRuntime.isActive(this.runtimeKeyValue, comicId, chapterId) ? OfflineDownloadStatus.DOWNLOADING : undefined
  }

  /** Index the loaded rows once; scanning them per chapter was quadratic on a
   * long catalogue. */
  private queueIndex(entries: OfflineDownloadQueueEntry[]): Map<string, OfflineDownloadQueueEntry> {
    const index = new Map<string, OfflineDownloadQueueEntry>()
    entries.forEach((entry: OfflineDownloadQueueEntry): void => {
      index.set(offlineDownloadTaskKey(entry), entry)
    })
    return index
  }

  /** @throws 目录检查失败时向计划或入队入口传播，避免重复下载。 */
  private async diskStatuses(targets: LibraryBatchDownloadTarget[]): Promise<Map<string, OfflineDownloadStatus>> {
    const requested = targets.map((target: LibraryBatchDownloadTarget): OfflineDownloadManifestScanTarget => ({
      comicId: target.comicId, chapterId: target.chapterId,
    }))
    const rows = await inspectIndexedChaptersAsync(this.filesDir, this.runtimeKeyValue, requested)
    const statuses = new Map<string, OfflineDownloadStatus>()
    for (const row of rows) statuses.set(offlineDownloadTaskKey({ comicId: row.comicId, chapterId: row.chapterId }), row.status)
    return statuses
  }

  private planStatus(comicId: ComicId, chapterId: string, queued: Map<string, OfflineDownloadQueueEntry>,
    disk: Map<string, OfflineDownloadStatus>): OfflineDownloadStatus | undefined {
    const status = this.existingStatus(comicId, chapterId, queued)
    if (status !== undefined) return status
    return disk.get(offlineDownloadTaskKey({ comicId, chapterId }))
  }

  /** @throws 队列读取失败时向批量下载入口传播，不生成不完整计划。 */
  async prepare(comicIds: ComicId[], unreadOnly: boolean): Promise<LibraryBatchDownloadPlan> {
    const ids = Array.from(new Set<ComicId>(comicIds))
    const plan: LibraryBatchDownloadPlan = {
      comicCount: ids.length, matchedChapterCount: 0, downloadedCount: 0,
      existingCount: 0, unavailableComicCount: 0, targets: [],
    }
    const candidates: LibraryBatchDownloadTarget[] = []
    ids.forEach((comicId: ComicId) => {
      const comic = this.library.getComic(comicId)
      const available = comic && this.isRemoteComic(comic) ? this.availableChapters(comic) : []
      if (comic === undefined || available.length === 0) {
        plan.unavailableComicCount += 1
        return
      }
      const chapters = new Map<string, Chapter>()
      available.forEach((chapter: Chapter): void => {
        if (!chapters.has(chapter.id)) chapters.set(chapter.id, chapter)
      })
      const isRead = unreadOnly ? this.reader.chapterReadLookup(comicId, chapters.size) : undefined
      const chapterIds = selectedChapterIdsInReadingOrder(available, Array.from(chapters.keys()))
      chapterIds.forEach((chapterId: string): void => {
        const chapter = chapters.get(chapterId)
        if (chapter === undefined || chapter.id.length === 0 || isRead?.(chapter.id)) {
          return
        }
        plan.matchedChapterCount += 1
        candidates.push({ comicId, chapterId: chapter.id, comicTitle: comic.title,
          chapterTitle: chapter.title, pageCount: Math.max(chapter.pages.length, chapter.pageCount) })
      })
    })
    const disk = await this.diskStatuses(candidates)
    // Work can be started or canceled while the worker is reading files.
    const entries = this.queueIndex(this.queue.loadTasks(candidates))
    for (const candidate of candidates) {
      const status = this.planStatus(candidate.comicId, candidate.chapterId, entries, disk)
      if (status === OfflineDownloadStatus.DOWNLOADED) {
        plan.downloadedCount += 1
      } else if (status !== undefined) {
        plan.existingCount += 1
      } else {
        plan.targets.push(candidate)
      }
    }
    return plan
  }

  /** @throws 队列初始化、读取或写入失败时向批量下载入口传播。 */
  async enqueue(targets: LibraryBatchDownloadTarget[], unreadOnly: boolean, automatic: boolean = false): Promise<number> {
    const snapshot = targets.map((target: LibraryBatchDownloadTarget): LibraryBatchDownloadTarget => ({
      comicId: target.comicId, chapterId: target.chapterId, comicTitle: target.comicTitle,
      chapterTitle: target.chapterTitle, pageCount: target.pageCount,
    }))
    await OfflineDownloadService.ensureQueueInitialized(this.filesDir, this.runtimeKeyValue)
    const disk = await this.diskStatuses(snapshot)
    const entries = this.queueIndex(this.queue.loadTasks(snapshot))
    const additions: OfflineDownloadQueueEntry[] = []
    // Preserve the first requested book's batch position. Recheck chapter order
    // against current metadata after initialization, including automatic requests.
    const byComic = new Map<ComicId, LibraryBatchDownloadTarget[]>()
    snapshot.forEach((target: LibraryBatchDownloadTarget): void => {
      const selected = byComic.get(target.comicId) ?? []
      selected.push(target)
      byComic.set(target.comicId, selected)
    })
    byComic.forEach((selected: LibraryBatchDownloadTarget[], comicId: ComicId): void => {
      const comic = this.library.getComic(comicId)
      if (comic === undefined || !this.isRemoteComic(comic)) return
      const byChapter = new Map<string, LibraryBatchDownloadTarget>()
      selected.forEach((target: LibraryBatchDownloadTarget): void => {
        if (!byChapter.has(target.chapterId)) byChapter.set(target.chapterId, target)
      })
      // Never reuse the plan's read flags across queue initialization.
      const isRead = unreadOnly ? this.reader.chapterReadLookup(comicId, byChapter.size) : undefined
      const available = this.availableChapters(comic)
      const chapterIds = selectedChapterIdsInReadingOrder(available, Array.from(byChapter.keys()))
      const catalogIds = new Set<string>(available.map((chapter: Chapter): string => chapter.id))
      chapterIds.forEach((chapterId: string): void => {
        const target = byChapter.get(chapterId)
        if (target === undefined || !catalogIds.has(chapterId) ||
          isRead?.(chapterId) ||
          this.planStatus(comicId, chapterId, entries, disk) !== undefined) return
        additions.push({
          automatic: automatic ? true : undefined,
          comicId, chapterId,
          comicTitle: target.comicTitle, chapterTitle: target.chapterTitle,
          status: OfflineDownloadStatus.QUEUED, pageCount: target.pageCount,
          downloadedPageCount: 0, updatedAt: Date.now(),
        })
      })
    })
    return this.queue.addNewEntries(additions)
  }
}
