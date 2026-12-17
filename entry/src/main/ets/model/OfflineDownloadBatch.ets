import { common } from '@kit.AbilityKit'
import { Chapter, Comic, ComicSourceKind, Page, sameComicIdentity } from './ComicModels'
import { LibraryStore } from './LibraryStore'
import { SourceRuntimeRegistry } from '../sourceRuntime/SourceRuntimeRegistry'
import { resolveSuwayomiPages } from './SuwayomiReading'
import { PrivateLibraryRequestError } from '../remote/PrivateLibraryRequest'
import { privateLibraryReasonKey } from './PrivateLibraryFeedback'
import { resolveDownloadChapterPages, resolveSourceChapterPages, SourceChapterPageHydrationResult } from './SourceChapterPageHydrator'
import { hasOfflineDownloadSourceIdentity, isSuwayomiDownloadFailure, OfflineDownloadQueueEntry, OfflineDownloadQueueStore,
  isOfflineDownloadTaskPending, offlineDownloadTaskKey } from './OfflineDownloadQueueStore'
import { comicFromSourceManga } from './SourceLibraryComic'
import { fetchSourceMangaDetail } from './SourceMangaDetailRequest'
import { sourceMangaDetailSnapshotCache } from './SourceMangaDetailSnapshotCache'
import { appSourceSettingsStore } from '../sourceRuntime/SourceSettingsStore'
import { sourceSettingsFingerprint } from '../sourceRuntime/SourceSettingsIdentity'
import { canRunOfflineDownloadQueueNow, OfflineDownloadService, publicSourceWorkUri } from './OfflineDownloadService'
import { OfflineDownloadStatus, OfflineDownloadStore } from './OfflineDownloadStore'
import { downloadWriteFailureReason } from './DownloadDirectoryIndex'
import { openLiveDownloadStore } from './OfflineDownloadManifestWorker'
import { BackgroundDownloadOwner } from './BackgroundDownloadOwner'
import { publishOfflineDownloadSummary } from './OfflineDownloadNotificationStore'
import { runOrderedDownloadQueueBatch } from './OfflineDownloadQueueExecution'
import { OfflineDownloadRuntime } from './OfflineDownloadRuntime'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { BackupRestoreActivity } from './BackupRestoreActivity'
import { ensureKomaContentStorageBase, komaRuntimeStorageKey } from './KomaContentStorage'

export interface OfflineDownloadBatchRequest {
  context: common.UIAbilityContext
  library: LibraryStore
  registry: SourceRuntimeRegistry
  verificationWork?: string
  canRun?: () => boolean
}

export function recoverableDownloadEntry(entry: OfflineDownloadQueueEntry): boolean {
  return entry.status !== OfflineDownloadStatus.BLOCKED ||
    (entry.comicId.startsWith('suwayomi:') && isSuwayomiDownloadFailure(entry.failureReasonCode ?? '')) ||
    ['pages_missing', 'source_pages_failed', 'source_lookup_failed', 'source_not_installed', 'source_disabled', 'wifi_only', 'offline', 'paused', 'download_interrupted']
      .includes(entry.failureReasonCode ?? '')
}

/** Queue metadata can reconstruct a source request after a cold start, without
 * creating a shelf item or persisting resolved page URLs in the queue. */
function standaloneDownloadComic(entry: OfflineDownloadQueueEntry): Comic | undefined {
  if (!hasOfflineDownloadSourceIdentity(entry)) return undefined
  return comicFromSourceManga({ id: entry.sourceMangaId!, sourceId: entry.sourceId, title: entry.comicTitle ?? '',
    sourceName: entry.sourceName, url: publicSourceWorkUri(entry.sourceId, entry.sourceMangaUrl),
    chapterCount: 1, isInLibrary: false },
    [{ id: entry.chapterId, title: entry.chapterTitle ?? '', pageCount: entry.pageCount,
      isRead: false, isDownloaded: false }], entry.comicId)
}

async function standaloneWorkUrl(registry: SourceRuntimeRegistry, entry: OfflineDownloadQueueEntry): Promise<string | undefined> {
  const saved = publicSourceWorkUri(entry.sourceId, entry.sourceMangaUrl)
  if (saved !== undefined || entry.sourceId === undefined || entry.sourceMangaId === undefined) return saved
  const source = registry.lookup(entry.sourceId).entry
  if (source === undefined || !source.enabled) return undefined
  const settings = appSourceSettingsStore.loadForSource(entry.sourceId)
  const cached = sourceMangaDetailSnapshotCache.read(source, entry.sourceId, entry.sourceMangaId,
    undefined, sourceSettingsFingerprint(settings))
  if (cached?.detail.url) return cached.detail.url
  // Keep source-supplied routes in memory only. Some providers need their
  // canonical work URL in get_pages or get_image_request even with a chapter ID.
  try {
    const response = await fetchSourceMangaDetail(source, entry.sourceMangaId, undefined, settings, 'download')
    return response.detail.url
  } catch (_error) {
    return undefined
  }
}

function queuedSourceKey(library: LibraryStore, entry: OfflineDownloadQueueEntry): string {
  const comic = library.getComicSummary(entry.comicId)
  return OfflineDownloadRuntime.sourceKey(comic?.sourceKind ??
    (entry.sourceId === undefined ? undefined : ComicSourceKind.PRIVATE_LIBRARY),
    comic?.sourceRuntimeId ?? comic?.remoteServerId ?? entry.sourceId)
}

/** Page actions and automatic updates use the same live queue and chapter ownership checks.
 * @throws 队列调度失败时向自动下载流程传播。 */
async function executeBatch(request: OfflineDownloadBatchRequest, queue: OfflineDownloadQueueStore,
  storageBase: string, runtimeKey: string): Promise<OfflineDownloadQueueEntry[]> {
  const restoreRevision = BackupRestoreActivity.revision()
  const isCurrent = (): boolean => restoreRevision === BackupRestoreActivity.revision() &&
    !BackupRestoreActivity.isRestoring() && request.canRun?.() !== false
  const canStartChapter = (): boolean => isCurrent() && !BackupRestoreActivity.isRestoreWaiting() &&
    canRunOfflineDownloadQueueNow(queue.loadPreferences())
  const canSelect = (entry: OfflineDownloadQueueEntry): boolean => entry.automatic === true &&
    (!request.verificationWork || request.verificationWork === entry.comicId) &&
    entry.status !== OfflineDownloadStatus.DOWNLOADING && isOfflineDownloadTaskPending(entry) &&
    !OfflineDownloadRuntime.isActive(runtimeKey, entry.comicId, entry.chapterId)
  let store: OfflineDownloadStore | undefined = undefined
  try {
    store = await openLiveDownloadStore(storageBase, runtimeKey, canStartChapter)
  } catch (error) {
    const reason = downloadWriteFailureReason(error as Error)
    if (reason === undefined) throw error as Error
    DiagnosticLogger.exception('downloads', 'download_directory_prepare_failed', error as Error)
    // Creating downloads/ can fail before the first chapter is admitted. Keep
    // the same retry action and progress as a failed work/chapter directory.
    if (!canStartChapter()) return []
    return BackupRestoreActivity.runWrite(async (): Promise<OfflineDownloadQueueEntry[]> => {
      if (!canStartChapter()) return []
      const pending = queue.loadAutomaticPendingEntries().filter((entry: OfflineDownloadQueueEntry): boolean =>
        canSelect(entry) && recoverableDownloadEntry(entry) &&
        !OfflineDownloadRuntime.isRemovingChapter(runtimeKey, entry.comicId, entry.chapterId))
      const failed = pending.map((entry: OfflineDownloadQueueEntry): OfflineDownloadQueueEntry => ({
        comicId: entry.comicId, chapterId: entry.chapterId, pageCount: entry.pageCount,
        downloadedPageCount: entry.downloadedPageCount, updatedAt: entry.updatedAt,
        status: OfflineDownloadStatus.FAILED, failureReasonCode: reason,
      }))
      queue.applyReconciledEntries(pending, failed)
      return pending
    })
  }
  if (store === undefined) return []
  const service = new OfflineDownloadService(store, queue, request.context)
  const attempted = new Map<string, OfflineDownloadQueueEntry>()
  await runOrderedDownloadQueueBatch(queue, async (entry: OfflineDownloadQueueEntry,
    pagesStarted: () => void): Promise<void> => {
      attempted.set(offlineDownloadTaskKey(entry), entry)
      const isPending = (): boolean => {
        if (!isCurrent()) return false
        if (OfflineDownloadRuntime.isRemovingChapter(runtimeKey, entry.comicId, entry.chapterId)) return false
        const current = queue.loadTask(entry)
        return current !== undefined && current.requestId === entry.requestId &&
          !current.pausedByUser && isOfflineDownloadTaskPending(current)
      }
      if (!recoverableDownloadEntry(entry) || !isPending()) return
      const shelved = request.library.getComic(entry.comicId)
      const standalone = shelved?.chapters.some((chapter: Chapter): boolean => chapter.id === entry.chapterId) !== true
        ? standaloneDownloadComic(entry) : undefined
      const comic = standalone ?? shelved
      if (comic === undefined) {
        await BackupRestoreActivity.runWrite(async (): Promise<void> => {
          if (!isPending() || !canStartChapter()) return
          queue.upsert({ comicId: entry.comicId, chapterId: entry.chapterId, comicTitle: entry.comicTitle,
            chapterTitle: entry.chapterTitle, status: OfflineDownloadStatus.BLOCKED,
            pageCount: entry.pageCount, downloadedPageCount: entry.downloadedPageCount,
            failureReasonCode: 'comic_missing', updatedAt: Date.now() })
        })
        return
      }
      let preparedPages: Page[] | undefined
      let hydration: SourceChapterPageHydrationResult = { hydrated: true, pageCount: 0 }
      try {
        if (standalone !== undefined) {
          const mangaUrl = await standaloneWorkUrl(request.registry, entry)
          if (!isPending()) return
          if (mangaUrl !== undefined) standalone.sourcePath = mangaUrl
          const resolved = await resolveSourceChapterPages(request.registry, { comicId: standalone.id,
            sourceId: entry.sourceId!, mangaId: entry.sourceMangaId, chapterId: entry.chapterId,
            mangaUrl })
          standalone.chapters[0].pages = resolved.pages
          standalone.chapters[0].pageCount = resolved.pages.length
          hydration = { hydrated: resolved.pages.length > 0, pageCount: resolved.pages.length,
            reasonCode: resolved.reasonCode, sourceFailure: resolved.sourceFailure }
        } else if (comic.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE) {
          preparedPages = await resolveSuwayomiPages(request.context, comic, entry.chapterId)
          hydration = { hydrated: true, pageCount: preparedPages.length }
        } else if (comic.sourceRuntimeId) {
          const chapter = comic.chapters.find((item: Chapter): boolean => item.id === entry.chapterId)
          if (chapter === undefined) return
          const plan = await resolveDownloadChapterPages(request.registry, comic, chapter)
          preparedPages = plan.pages
          hydration = { hydrated: plan.pages.length > 0, pageCount: plan.pages.length,
            reasonCode: plan.reasonCode, sourceFailure: plan.sourceFailure }
        }
      } catch (error) {
        DiagnosticLogger.exception('downloads', 'chapter_hydration_failed', error as Error)
        const reasonCode = comic.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE && error instanceof PrivateLibraryRequestError ?
          privateLibraryReasonKey(error) : 'source_pages_failed'
        hydration = { hydrated: false, pageCount: 0, reasonCode }
      }
      if (!isPending() || !canStartChapter()) return
      // Source lookup is read-only. The chapter owns the write protection
      // from its first staged page through its manifest/checkpoint publication.
      await BackupRestoreActivity.runWrite(async (): Promise<void> => {
        if (!isPending() || !canStartChapter()) return
        const current = standalone ?? request.library.getComic(entry.comicId)
        if (current === undefined) {
          entry.status = OfflineDownloadStatus.BLOCKED
          entry.failureReasonCode = 'comic_missing'
          queue.upsert(entry)
          return
        }
        if (!sameComicIdentity(comic, current)) return
        try {
          if (!hydration.hydrated) {
            const reason = hydration.sourceFailure?.kind === 'auth' ? 'source_login_required' :
              hydration.reasonCode ?? 'pages_missing'
            await service.blockChapterDownload(current, entry.chapterId, reason,
              { comicTitle: entry.comicTitle ?? current.title, chapterTitle: entry.chapterTitle }, isPending)
            return
          }
          await service.downloadChapter(current, entry.chapterId,
            { comicTitle: entry.comicTitle ?? current.title, chapterTitle: entry.chapterTitle },
            isPending, preparedPages, pagesStarted)
        } catch (error) {
          if (!isPending()) return
          DiagnosticLogger.exception('downloads', 'chapter_execution_failed', error as Error)
          entry.status = OfflineDownloadStatus.FAILED
          entry.failureReasonCode = downloadWriteFailureReason(error as Error)
          queue.upsert(entry)
        }
      })
  }, {
    canRun: canStartChapter,
    canSelect,
    sourceKey: (entry: OfflineDownloadQueueEntry): string => queuedSourceKey(request.library, entry),
    subscribe: (wake: () => void): (() => void) => OfflineDownloadRuntime.subscribe(runtimeKey, (signal) => {
      if (signal === 'change') wake()
    }),
  })
  return isCurrent() ? Array.from(attempted.values()) : []
}

const automaticBatches: Map<string, Promise<void>> = new Map()

export function resumeAutomaticDownloads(request: OfflineDownloadBatchRequest): Promise<void> {
  const filesDir = request.context.filesDir
  const active = automaticBatches.get(filesDir)
  if (active !== undefined) return active
  const pending = Promise.resolve().then(async (): Promise<void> => {
    const storageBase = await ensureKomaContentStorageBase(request.context)
    const runtimeKey = komaRuntimeStorageKey(request.context)
    const queue = new OfflineDownloadQueueStore(storageBase, runtimeKey)
    // Recover interrupted tasks before checking for runnable work. A cold queue
    // can contain only the chapter that was downloading when the app stopped.
    if (request.canRun?.() === false) return
    await OfflineDownloadService.ensureQueueInitialized(storageBase, runtimeKey)
    if (!canRunOfflineDownloadQueueNow(queue.loadPreferences())) return
    if (!queue.loadAutomaticPendingEntries().some((entry: OfflineDownloadQueueEntry): boolean =>
      (!request.verificationWork || request.verificationWork === entry.comicId) &&
        entry.status !== OfflineDownloadStatus.DOWNLOADING)) return
    const attempted = await BackgroundDownloadOwner.run(request.context,
      () => executeBatch(request, queue, storageBase, runtimeKey))
    if (request.verificationWork) return
    const requests = new Map<string, string | undefined>()
    for (const target of attempted) requests.set(offlineDownloadTaskKey(target), target.requestId)
    let completed = 0
    let failed = 0
    queue.loadTasks(attempted).forEach((entry: OfflineDownloadQueueEntry): void => {
      const key = offlineDownloadTaskKey(entry)
      if (!requests.has(key) || entry.requestId !== requests.get(key)) return
      if (entry.status === OfflineDownloadStatus.DOWNLOADED) completed += 1
      else if (!isOfflineDownloadTaskPending(entry) && !entry.pausedByUser && !entry.canceling) failed += 1
    })
    if ((completed > 0 || failed > 0) && queue.loadAutomaticPendingEntries(true).length === 0) {
      await publishOfflineDownloadSummary(request.context, completed, failed)
    }
  }).finally(() => { automaticBatches.delete(filesDir) })
  automaticBatches.set(filesDir, pending)
  return pending
}
