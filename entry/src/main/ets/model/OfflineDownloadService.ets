import { komaDownloadVerificationWork } from '../state/KomaDeviceVerificationIsolation'
import { DEFAULT_DOWNLOAD_PAGE_CONCURRENCY, loadDownloadPageConcurrency, loadDownloadSaveAsCbz } from './DownloadFormatPreferences'
import { cleanupCompletedDownload, DOWNLOAD_CBZ_INSUFFICIENT_SPACE, finishOfflineDownload,
  isDownloadCbzSpaceError } from './OfflineDownloadCbz'
import { parseComicZipPage } from '../import/ComicZipPage'
import { appSourceRuntimeRegistry, sourceDisplayName } from '../sourceRuntime/SourceRuntimeAppRegistry'
import { DiagnosticLogger, DiagnosticOperation } from '../diagnostics/DiagnosticLogger'
import { SourceRequiredImageDecodeService } from './SourceRequiredImageDecode'
import { downloadImagePathForBytes } from './DownloadImageFormat'
import { persistDownloadCover } from './OfflineDownloadCover'
import { saveDownloadManifestAsync, validateDownloadManifestAsync } from './OfflineDownloadManifestWorker'
import { BackgroundDownloadOwner } from './BackgroundDownloadOwner'
import { common } from '@kit.AbilityKit'
import { ReaderCancellation } from '@reader-kit/core'
import { fileIo as fs } from '@kit.CoreFileKit'
import { taskpool, url } from '@kit.ArkTS'
import { OfflineDownloadRuntime } from './OfflineDownloadRuntime'
import { BackupRestoreActivity } from './BackupRestoreActivity'
import { downloadWriteFailureReason } from './DownloadDirectoryIndex'
import { connection } from '@kit.NetworkKit'
import { PrivateLibraryRequestError, suwayomiPageFailure } from '../remote/PrivateLibraryRequest'
import { privateLibraryReasonKey } from './PrivateLibraryFeedback'
import {
  Chapter,
  Comic,
  ComicSourceKind,
  Page,
} from './ComicModels'
import {
  ReaderPageRenderKind,
  cacheSourceTextPageImage,
  ReaderPageRenderSource,
  createReaderPageRenderSource,
  fetchReaderRemoteSourceBytes,
} from './ReaderPageSourceAdapter'
import { createReaderSessionConfigFromComic } from './ReaderSessionStore'
import {
  OfflineChapterDownloadManifest,
  OfflineChapterManifestLabels,
  OfflineChapterManifestIdentity,
  OfflineDownloadedChapterStatus,
  OfflineDownloadSummary,
  OfflineDownloadStatus,
  OfflineDownloadStore,
  OfflineDownloadedPage,
  createOfflineDownloadFileContentHash,
  createOfflineDownloadStableByteHash,
} from './OfflineDownloadStore'
import {
  OfflineDownloadQueueEntry,
  OfflineDownloadQueuePreferences,
  OfflineDownloadQueueStore,
} from './OfflineDownloadQueueStore'
import {
  OfflineDownloadNotificationLabels as OfflineDownloadLabels,
} from './OfflineDownloadNotificationStore'

const OFFLINE_DOWNLOAD_MANIFEST_PROGRESS_INTERVAL_MS: number = 1000

function closeFileQuietly(file: fs.File | undefined): void {
  if (file === undefined) {
    return
  }
  try {
    fs.closeSync(file)
  } catch (_err) {
  }
}

interface OfflineDownloadPageWriteResult {
  size: number
  contentHash: string
  localPath?: string
  requiredImageDecodeResolved?: boolean
}

interface OfflineDownloadPageTransfer {
  page: OfflineDownloadedPage
  reused: boolean
}

interface OfflineDownloadPageCompletion {
  index: number
  transfer?: OfflineDownloadPageTransfer
  error?: Error
}

/** @throws 写入、关闭或校验失败时向下载协调器传播，不记录为完成页面。 */
@Concurrent
function writeDownloadPageBytesWorker(path: string, bytes: ArrayBuffer): OfflineDownloadPageWriteResult {
  let file: fs.File | undefined = undefined
  let writeCompleted = false
  try {
    file = fs.openSync(path, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC)
    const written = fs.writeSync(file.fd, bytes)
    if (written !== bytes.byteLength) throw new Error('Incomplete download page write')
    writeCompleted = true
  } finally {
    if (file !== undefined) {
      if (writeCompleted) {
        // A failed close cannot publish this page as a completed download.
        fs.closeSync(file)
      } else {
        // Preserve the write failure while still attempting to close the descriptor.
        try { fs.closeSync(file) } catch (_error) {}
      }
    }
  }
  const size = fs.statSync(path).size
  if (size !== bytes.byteLength) throw new Error('Incomplete download page file')
  return {
    size,
    contentHash: createOfflineDownloadStableByteHash(new Uint8Array(bytes)),
  }
}

/** @throws 页面写入任务失败时向下载协调器传播。 */
async function writeDownloadPageBytes(path: string, bytes: ArrayBuffer): Promise<OfflineDownloadPageWriteResult> {
  return await taskpool.execute(writeDownloadPageBytesWorker, path, bytes) as OfflineDownloadPageWriteResult
}

/** @throws 本地页读取、复制或摘要失败时向下载协调器传播，不记录为完成页面。 */
@Concurrent
function copyDownloadPageFileWorker(sourcePath: string, targetPath: string): OfflineDownloadPageWriteResult {
  const source = fs.openSync(sourcePath, fs.OpenMode.READ_ONLY)
  const header = new ArrayBuffer(32)
  let count: number = 0
  try {
    count = fs.readSync(source.fd, header)
    if (count < 0 || count > header.byteLength) throw new Error('download_image_header_read_failed')
    // A signature can span short reads; EOF is valid for a short image.
    while (count > 0 && count < header.byteLength) {
      const chunk = new ArrayBuffer(header.byteLength - count)
      const next = fs.readSync(source.fd, chunk)
      if (next < 0 || next > chunk.byteLength) throw new Error('download_image_header_read_failed')
      if (next === 0) break
      new Uint8Array(header, count, next).set(new Uint8Array(chunk, 0, next))
      count += next
    }
  } finally { fs.closeSync(source) }
  targetPath = downloadImagePathForBytes(targetPath, new Uint8Array(header, 0, count))
  if (sourcePath !== targetPath) {
    fs.copyFileSync(sourcePath, targetPath, 0)
  }
  return {
    size: fs.statSync(targetPath).size,
    contentHash: createOfflineDownloadFileContentHash(targetPath),
    localPath: targetPath,
  }
}

/** @throws 本地页面复制任务失败时向下载协调器传播。 */
async function copyLocalFile(sourcePath: string, targetPath: string): Promise<OfflineDownloadPageWriteResult> {
  return await taskpool.execute(copyDownloadPageFileWorker, sourcePath, targetPath) as OfflineDownloadPageWriteResult
}

function extensionFromUri(uri: string): string {
  const withoutRef = uri.split('?')[0].split('#')[0].toLocaleLowerCase()
  const lastSegment = withoutRef.split('/').pop() ?? ''
  const dotIndex = lastSegment.lastIndexOf('.')
  if (dotIndex < 0 || dotIndex === lastSegment.length - 1) {
    return 'img'
  }
  const extension = lastSegment.slice(dotIndex + 1).replace(/[^a-z0-9]/g, '')
  return extension.length === 0 ? 'img' : extension
}

// Only the installed package's public work origins can persist a safe URL.
export function publicSourceWorkUri(sourceId: string | undefined, value: string | undefined): string | undefined {
  if (sourceId === undefined || value === undefined) return undefined
  const domains = appSourceRuntimeRegistry.lookup(sourceId).entry?.websitePolicy?.publicWorkUrlDomains
  if (domains === undefined) return undefined
  try {
    const parsed = new url.URL(value)
    const host = parsed.hostname.toLowerCase()
    if ((parsed.protocol !== 'https:' && parsed.protocol !== 'http:') || parsed.username.length > 0 ||
      parsed.password.length > 0 || parsed.search.length > 0 || parsed.hash.length > 0 ||
      !domains.some((domain: string): boolean => host === domain || host.endsWith('.' + domain))) return undefined
    return value
  } catch (_error) { return undefined }
}

function manifestIdentityFromComic(comic: Comic): OfflineChapterManifestIdentity {
  return {
    sourceKind: comic.sourceKind,
    sourceId: comic.sourceRuntimeId ?? comic.remoteServerId ?? comic.sourceKind,
    sourceMangaUrl: publicSourceWorkUri(comic.sourceRuntimeId, comic.sourcePath),
    seriesId: comic.id,
  }
}

function manifestSourceNameFromComic(comic: Comic): string | undefined {
  const storedName = comic.sourceMetadata?.sourceName?.trim() ?? ''
  const sourceId = comic.sourceRuntimeId?.trim() ?? ''
  if (sourceId.length === 0) return storedName.length > 0 ? storedName : undefined
  const fallback = storedName.length > 0 ? storedName : sourceId
  const displayName = sourceDisplayName(sourceId, fallback).trim()
  return displayName.length > 0 ? displayName : fallback
}

function manifestLabelsFromDownload(comic: Comic, chapter?: Chapter, labels?: OfflineDownloadLabels): OfflineChapterManifestLabels {
  return {
    comicTitle: labels?.comicTitle ?? comic.title,
    chapterTitle: labels?.chapterTitle ?? chapter?.title,
    sourceName: manifestSourceNameFromComic(comic),
  }
}

function applyManifestLabels(
  manifest: OfflineChapterDownloadManifest,
  comic: Comic,
  chapter?: Chapter,
  labels?: OfflineDownloadLabels
): OfflineChapterDownloadManifest {
  const manifestLabels = manifestLabelsFromDownload(comic, chapter, labels)
  manifest.comicTitle = manifestLabels.comicTitle
  manifest.chapterTitle = manifestLabels.chapterTitle
  manifest.sourceName = manifestLabels.sourceName
  return manifest
}

export type OfflineDownloadWaitReason = 'paused' | 'wifi_only' | 'offline'

export function downloadBlockedReason(preferences: OfflineDownloadQueuePreferences): OfflineDownloadWaitReason | undefined {
  if (preferences.isPaused) return 'paused'
  try {
    const netHandle = connection.getDefaultNetSync()
    if (netHandle.netId === 0) return 'offline'
    if (preferences.wifiOnly) {
      const capabilities = connection.getNetCapabilitiesSync(netHandle)
      if (capabilities.bearerTypes.indexOf(connection.NetBearType.BEARER_WIFI) < 0) return 'wifi_only'
    }
  } catch (_error) {
    return 'offline'
  }
  return undefined
}

export function canRunOfflineDownloadQueueNow(preferences: OfflineDownloadQueuePreferences): boolean {
  return downloadBlockedReason(preferences) === undefined
}

/** @throws 队列解析或下载检查失败时向中断恢复任务传播。 */
@Concurrent
function reconcileInterruptedDownloads(filesDir: string, runtimeKey: string, payload: string): string | undefined {
  return new OfflineDownloadQueueStore(filesDir, runtimeKey).reconcileInterruptedText(payload)
}

export class OfflineDownloadService {
  private readonly requestContext?: common.UIAbilityContext
  private readonly store: OfflineDownloadStore
  private readonly queueStore: OfflineDownloadQueueStore

  constructor(store: OfflineDownloadStore, queueStore?: OfflineDownloadQueueStore, requestContext?: common.UIAbilityContext) {
    this.requestContext = requestContext
    this.store = store
    this.queueStore = queueStore ?? new OfflineDownloadQueueStore(store.filesRootDir(), store.runtimeKey())
  }

  /** Startup restores interrupted chapters only. The explicit rescan keeps the
   * full manifest scan, and opening a chapter still validates its own pages. */
  static ensureQueueInitialized(filesDir: string, runtimeKey: string = filesDir): Promise<void> {
    // Both foreground pages and the worker call this entry. A scoped debug
    // run must not reconcile or finish cancellations for the device queue,
    // nor mark that queue initialized for a later ordinary launch.
    if (komaDownloadVerificationWork()) return Promise.resolve()
    return OfflineDownloadRuntime.initialize(runtimeKey, () => BackupRestoreActivity.runWrite(async (): Promise<void> => {
      const startedAt = Date.now()
      const queue = new OfflineDownloadQueueStore(filesDir, runtimeKey)
      const interrupted = queue.entriesNeedingReconcile()
      let reconciledCount = 0
      if (interrupted.length > 0) {
        const payload = JSON.stringify(interrupted)
        const reconciled = await taskpool.execute(new taskpool.Task(reconcileInterruptedDownloads,
          filesDir, runtimeKey, payload)) as string | undefined
        if (reconciled !== undefined) {
          const changed = JSON.parse(reconciled) as OfflineDownloadQueueEntry[]
          reconciledCount = queue.applyReconciledEntries(interrupted, changed)
        }
      }
      await queue.finishCanceledTasks()
      DiagnosticLogger.info('downloads', 'queue_initialized',
        `[Downloads] step=queue_initialized interrupted=${interrupted.length} reconciled=${reconciledCount} ` +
          `elapsedMs=${Date.now() - startedAt}`)
      OfflineDownloadRuntime.publish(runtimeKey)
    }))
  }

  /** @throws 下载清单或文件检查失败时向调用方传播。 */
  getChapterSummary(comicId: string, chapterId: string): OfflineDownloadSummary | undefined {
    return this.store.loadSummary(comicId, chapterId)
  }

  /** @throws 队列准备或阻塞状态保存失败时向下载批次传播。 */
  async blockChapterDownload(comic: Comic, chapterId: string, reasonCode: string, labels?: OfflineDownloadLabels,
    isRequested: () => boolean = () => true): Promise<OfflineChapterDownloadManifest> {
    const filesDir = this.store.filesRootDir()
    const runtimeKey = this.store.runtimeKey()
    await OfflineDownloadService.ensureQueueInitialized(filesDir, runtimeKey)
    return OfflineDownloadRuntime.run(runtimeKey, comic.id, chapterId,
      async (): Promise<OfflineChapterDownloadManifest> => {
        if (!isRequested()) throw new Error('download_request_removed')
        return this.saveBlockedChapter(comic, chapterId, reasonCode, labels)
      })
  }

  /** @throws 清单或队列状态保存失败时向章节下载流程传播。 */
  private saveBlockedChapter(comic: Comic, chapterId: string, reasonCode: string, labels?: OfflineDownloadLabels): OfflineChapterDownloadManifest {
    const chapter = comic.chapters.find((item: Chapter): boolean => item.id === chapterId)
    // A source lookup failure must not orphan pages already downloaded for this chapter.
    let manifest = this.store.loadManifest(comic.id, chapterId)
    if (manifest === undefined) {
      manifest = this.store.createManifest(
        comic.id,
        chapterId,
        0,
        OfflineDownloadStatus.BLOCKED,
        manifestIdentityFromComic(comic),
        manifestLabelsFromDownload(comic, chapter, labels)
      )
    } else if (manifest.pages.length > 0) {
      manifest.status = manifest.status === OfflineDownloadStatus.DOWNLOADED
        ? OfflineDownloadStatus.DOWNLOADED : OfflineDownloadStatus.PARTIAL
    } else {
      manifest.status = OfflineDownloadStatus.BLOCKED
    }
    manifest.failureReasonCode = reasonCode
    manifest = this.store.saveManifest(applyManifestLabels(manifest, comic, chapter, labels))
    this.queueStore.upsert(this.queueStore.fromManifest(manifest, labels?.comicTitle ?? comic.title, labels?.chapterTitle ?? chapter?.title))
    return manifest
  }

  async downloadChapter(comic: Comic, chapterId: string, labels?: OfflineDownloadLabels,
    isRequested: () => boolean = () => true, preparedPages?: Page[],
    pagesStarted?: () => void): Promise<OfflineChapterDownloadManifest> {
    const trace = DiagnosticLogger.begin('download', 'chapter')
    try {
      const filesDir = this.store.filesRootDir()
      const runtimeKey = this.store.runtimeKey()
      await OfflineDownloadService.ensureQueueInitialized(filesDir, runtimeKey)
      const key = OfflineDownloadRuntime.key(runtimeKey, comic.id, chapterId)
      const manifest = await OfflineDownloadRuntime.run(runtimeKey, comic.id, chapterId,
        (cancellation: ReaderCancellation) => {
          const start = (): Promise<OfflineChapterDownloadManifest> => {
            cancellation.check()
            if (!isRequested()) throw new Error('download_request_removed')
            return this.runChapterDownload(comic, chapterId, key, cancellation, trace, labels, preparedPages, pagesStarted)
          }
          return canRunOfflineDownloadQueueNow(this.queueStore.loadPreferences())
            ? BackgroundDownloadOwner.run(this.requestContext, start) : start()
        })
      trace.finish(manifest.status === OfflineDownloadStatus.DOWNLOADED ? 'completed' : manifest.status,
        'pages=' + manifest.downloadedPageCount + '/' + manifest.pageCount + ' reason=' + (manifest.failureReasonCode ?? 'none'))
      return manifest
    } catch (error) { trace.fail(error as Error); throw error as Error }
  }

  private saveWorkCover(comic: Comic): void {
    const uri = (comic.customCoverUri === undefined ? comic.coverUri : comic.sourceCoverUri) ?? ''
    if (this.requestContext === undefined || uri.length === 0) return
    void persistDownloadCover(this.requestContext, this.store.comicDir(comic.id), {
      uri,
      sourceId: comic.sourceRuntimeId,
      imageId: comic.remoteResourceId ?? comic.id,
      mangaUrl: comic.sourcePath,
      sourceKind: comic.sourceKind,
      serverId: comic.remoteServerId,
    })
  }

  /** @throws 下载准备、取消或检查点更新失败时向章节下载调用方传播。 */
  private async runChapterDownload(
    comic: Comic, chapterId: string, executionKey: string, cancellation: ReaderCancellation,
    trace: DiagnosticOperation, labels?: OfflineDownloadLabels,
    preparedPages?: Page[], pagesStarted?: () => void,
  ): Promise<OfflineChapterDownloadManifest> {
    const initialPreferences = this.queueStore.loadPreferences()
    this.queueStore.upsert({
      comicId: comic.id,
      chapterId,
      comicTitle: labels?.comicTitle ?? comic.title,
      chapterTitle: labels?.chapterTitle,
      status: OfflineDownloadStatus.QUEUED,
      pageCount: 0,
      downloadedPageCount: 0,
      updatedAt: Date.now(),
    })
    const latestPreferences = this.queueStore.loadPreferences()
    const blockedReason = downloadBlockedReason(latestPreferences) ?? downloadBlockedReason(initialPreferences)
    if (blockedReason !== undefined) {
      let existingManifest = this.store.loadManifest(comic.id, chapterId)
      if (existingManifest !== undefined) {
        const validation = await validateDownloadManifestAsync(this.store, comic.id, chapterId)
        cancellation.check()
        const complete = validation.status === OfflineDownloadedChapterStatus.DOWNLOADED
        existingManifest.status = complete ? OfflineDownloadStatus.DOWNLOADED :
          (existingManifest.downloadedPageCount > 0 ? OfflineDownloadStatus.PARTIAL : OfflineDownloadStatus.QUEUED)
        existingManifest.failureReasonCode = complete ? undefined : blockedReason
        existingManifest = this.store.saveManifest(applyManifestLabels(existingManifest, comic, undefined, labels))
        this.queueStore.upsert(this.queueStore.fromManifest(existingManifest, labels?.comicTitle ?? comic.title, labels?.chapterTitle))
        return existingManifest
      }
      const queuedManifest = this.store.createManifest(
        comic.id,
        chapterId,
        0,
        OfflineDownloadStatus.QUEUED,
        manifestIdentityFromComic(comic),
        manifestLabelsFromDownload(comic, undefined, labels)
      )
      queuedManifest.failureReasonCode = blockedReason
      this.store.saveManifest(queuedManifest)
      this.queueStore.upsert(this.queueStore.fromManifest(queuedManifest, labels?.comicTitle ?? comic.title, labels?.chapterTitle))
      return queuedManifest
    }
    const chapter = comic.chapters.find((item: Chapter): boolean => item.id === chapterId)
    if (chapter === undefined) {
      trace.warn('download_blocked', `[ReaderOffline] step=download_blocked reason=chapter_missing`)
      return this.saveBlockedChapter(comic, chapterId, 'chapter_missing', labels)
    }
    const pages = preparedPages ?? chapter.pages
    if (pages.length === 0) {
      trace.warn('download_blocked', `[ReaderOffline] step=download_blocked reason=pages_missing`)
      return this.saveBlockedChapter(comic, chapterId, 'pages_missing', labels)
    }

    const existingValidation = await validateDownloadManifestAsync(this.store, comic.id, chapterId, { includeInterrupted: true })
    cancellation.check()
    if (existingValidation.status === OfflineDownloadedChapterStatus.DOWNLOADED &&
      existingValidation.manifest !== undefined) {
      existingValidation.manifest.status = OfflineDownloadStatus.DOWNLOADED
      existingValidation.manifest.failureReasonCode = undefined
      const manifest = await saveDownloadManifestAsync(this.store, applyManifestLabels(existingValidation.manifest, comic, chapter, labels))
      this.queueStore.upsert(this.queueStore.fromManifest(manifest, labels?.comicTitle ?? comic.title, labels?.chapterTitle ?? chapter.title))
      await cleanupCompletedDownload(this.store, manifest)
      this.saveWorkCover(comic)
      trace.info('download_reused', `[ReaderOffline] step=download_reused pages=${existingValidation.availablePageCount}/${existingValidation.pageCount}`)
      return manifest
    }
    const pagesByIndex = new Map<number, Page>()
    for (let index = pages.length - 1; index >= 0; index -= 1) {
      pagesByIndex.set(pages[index].index, pages[index])
    }
    const reusablePages = existingValidation.status === OfflineDownloadedChapterStatus.PARTIAL && existingValidation.manifest !== undefined ?
      existingValidation.manifest.pages.filter((page: OfflineDownloadedPage): boolean =>
        page.archiveEntry === undefined && page.pageIndex >= 0 && page.pageIndex < pages.length &&
        ((pagesByIndex.get(page.pageIndex) ?? pages[page.pageIndex])?.id ?? `page-${page.pageIndex + 1}`) === page.pageId &&
        fs.accessSync(page.localPath)) : []
    let manifest = this.store.createManifest(
      comic.id,
      chapterId,
      pages.length,
      OfflineDownloadStatus.DOWNLOADING,
      manifestIdentityFromComic(comic),
      manifestLabelsFromDownload(comic, chapter, labels),
      reusablePages
    )
    this.queueStore.upsert(this.queueStore.fromManifest(manifest, labels?.comicTitle ?? comic.title, labels?.chapterTitle ?? chapter.title))
    const config = createReaderSessionConfigFromComic(comic, chapterId, preparedPages, false)
    const reusableById = new Map<string, OfflineDownloadedPage>()
    const reusableByIndex = new Map<number, OfflineDownloadedPage>()
    for (let index = reusablePages.length - 1; index >= 0; index -= 1) {
      const page = reusablePages[index]
      reusableById.set(page.pageId, page)
      reusableByIndex.set(page.pageIndex, page)
    }
    // Repeated source page IDs keep the last source index even when a slower
    // earlier request completes later. Checkpoints retain source page order.
    const savedPages = new Map<string, OfflineDownloadedPage>()
    reusablePages.forEach((page: OfflineDownloadedPage): void => { savedPages.set(page.pageId, page) })
    const recordPage = (page: OfflineDownloadedPage): void => {
      const previous = savedPages.get(page.pageId)
      if (previous === undefined || page.pageIndex >= previous.pageIndex) savedPages.set(page.pageId, page)
      manifest.downloadedPageCount = savedPages.size
    }
    const checkpoint = async (): Promise<void> => {
      manifest.pages = Array.from(savedPages.values()).sort((left, right): number => left.pageIndex - right.pageIndex)
      manifest = await saveDownloadManifestAsync(this.store, manifest)
    }
    let lastCheckpointAt = Date.now()
    const publishPage = async (): Promise<void> => {
      // Report a finished image immediately. Only the durable recovery record is throttled.
      OfflineDownloadRuntime.publishProgress(this.store.runtimeKey(), executionKey, {
        comicId: comic.id,
        chapterId,
        downloadedPageCount: manifest.downloadedPageCount,
        pageCount: manifest.pageCount,
      })
      const now = Date.now()
      if (now - lastCheckpointAt >= OFFLINE_DOWNLOAD_MANIFEST_PROGRESS_INTERVAL_MS) {
        await checkpoint()
        lastCheckpointAt = now
      }
    }
    let pageFetchFailure: string | undefined
    let finalizing = false
    let pagePreferences: OfflineDownloadQueuePreferences | undefined
    const unsubscribeQueue = OfflineDownloadRuntime.subscribe(this.store.runtimeKey(), (signal) => {
      if (signal === 'change') pagePreferences = undefined
    })
    const waitReason = (): OfflineDownloadWaitReason | undefined => {
      if (OfflineDownloadRuntime.isPauseRequested(executionKey)) return 'paused'
      // The queue owner publishes committed preference changes synchronously.
      // Recheck live connectivity at each page even when preferences are unchanged.
      pagePreferences = pagePreferences ?? this.queueStore.loadPreferences()
      return downloadBlockedReason(pagePreferences)
    }
    const saveDeferred = async (reason: OfflineDownloadWaitReason): Promise<OfflineChapterDownloadManifest> => {
      manifest.status = manifest.downloadedPageCount > 0 ? OfflineDownloadStatus.PARTIAL : OfflineDownloadStatus.QUEUED
      manifest.failureReasonCode = reason
      await checkpoint()
      this.queueStore.upsert(this.queueStore.fromManifest(manifest, labels?.comicTitle ?? comic.title, labels?.chapterTitle ?? chapter.title))
      return manifest
    }
    const transferPage = async (index: number): Promise<OfflineDownloadPageTransfer | undefined> => {
      const page = pagesByIndex.get(index) ?? pages[index]
      const pageId = page?.id ?? `page-${index + 1}`
      const reusablePage = pageId.trim().length > 0 ? reusableById.get(pageId) : reusableByIndex.get(index)
      if (reusablePage !== undefined && fs.accessSync(reusablePage.localPath)) {
        return { reused: true, page: {
          pageId,
          pageIndex: index,
          fileName: reusablePage.fileName,
          width: page?.width ?? reusablePage.width,
          height: page?.height ?? reusablePage.height,
          localPath: reusablePage.localPath,
          size: reusablePage.size,
          contentHash: reusablePage.contentHash,
          imageProcessing: reusablePage.imageProcessing,
          imageProcessingResolved: reusablePage.imageProcessingResolved,
          imageProcessingFingerprint: reusablePage.imageProcessingFingerprint,
          sourceOriginalUri: reusablePage.sourceOriginalUri,
          sourceTextOverlay: page === undefined ? reusablePage.sourceTextOverlay : page.sourceTextOverlay,
          requiredImageDecodeResolved: reusablePage.requiredImageDecodeResolved,
          updatedAt: reusablePage.updatedAt,
        } }
      }
      const source = createReaderPageRenderSource(config, index, { preferOffline: false })
      const extension = source.kind === ReaderPageRenderKind.SOURCE_TEXT_REQUEST ? 'png' :
        extensionFromUri(source.uri.length > 0 ? source.uri : source.imageUri)
      let localPath = this.store.stagingPagePath(comic.id, chapterId, index, extension)
      let writtenPage: OfflineDownloadPageWriteResult
      try {
        writtenPage = await this.writePage(source, localPath, cancellation)
        localPath = writtenPage.localPath ?? localPath
      } catch (error) {
        cancellation.check()
        const failure = comic.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE ?
          suwayomiPageFailure(error as Error) : error as Error
        if (comic.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE && failure instanceof PrivateLibraryRequestError) {
          pageFetchFailure = privateLibraryReasonKey(failure)
        } else pageFetchFailure = pageFetchFailure ?? 'page_fetch_failed'
        trace.warn('download_page_failed', `[ReaderOffline] step=download_page_failed page=${index} reason=page_fetch_failed ${DiagnosticLogger.errorSummary(error as Error)}`)
        return undefined
      }
      const row: OfflineDownloadedPage = {
        pageId,
        pageIndex: index,
        width: page?.width,
        height: page?.height,
        localPath,
        size: writtenPage.size,
        contentHash: writtenPage.contentHash,
        imageProcessing: source.imageProcessing,
        imageProcessingResolved: source.imageProcessingResolved,
        imageProcessingFingerprint: source.imageProcessingFingerprint,
        sourceOriginalUri: publicSourceWorkUri(comic.sourceRuntimeId, page?.uri),
        sourceTextOverlay: page?.sourceTextOverlay,
        requiredImageDecodeResolved: writtenPage.requiredImageDecodeResolved,
        updatedAt: Date.now(),
      }
      return { page: row, reused: false }
    }
    try {
      const pageConcurrency = this.requestContext === undefined ?
        DEFAULT_DOWNLOAD_PAGE_CONCURRENCY : await loadDownloadPageConcurrency(this.requestContext)
      const sourceId = OfflineDownloadRuntime.sourceKey(manifest.sourceKind, manifest.sourceId)
      const transfers = new Map<number, Promise<OfflineDownloadPageCompletion>>()
      let nextPage = 0
      let admittedPages = 0
      let deferred: OfflineDownloadWaitReason | undefined
      let transferFailure: Error | undefined
      const canStartPage = (): boolean => {
        if (transferFailure !== undefined) return false
        deferred = deferred ?? waitReason()
        return deferred === undefined
      }
      const fillAvailableSlots = (): void => {
        while (transfers.size < pageConcurrency && nextPage < config.totalPages &&
          deferred === undefined && transferFailure === undefined) {
          const index = nextPage++
          const pending = OfflineDownloadRuntime.runSourcePage<OfflineDownloadPageTransfer | undefined>(
            this.store.runtimeKey(), sourceId, pageConcurrency, async () => {
              // The chapter may have paused while waiting for a shared source slot.
              if (!canStartPage()) return undefined
              admittedPages += 1
              // After the last page has a slot, the next chapter can use any slots that free up.
              if (admittedPages === config.totalPages) pagesStarted?.()
              return transferPage(index)
            }, cancellation).then((transfer): OfflineDownloadPageCompletion => ({ index, transfer }),
              (error: Error): OfflineDownloadPageCompletion => ({ index, error }))
          transfers.set(index, pending)
        }
      }
      fillAvailableSlots()
      while (transfers.size > 0) {
        const result = await Promise.race(Array.from(transfers.values()))
        transfers.delete(result.index)
        transferFailure = transferFailure ?? result.error
        // Replace a completed transfer immediately. The coordinator alone
        // records completed pages and serializes the durable checkpoints.
        fillAvailableSlots()
        if (result.transfer !== undefined) {
          recordPage(result.transfer.page)
          if (transferFailure === undefined && !cancellation.isCancelled()) {
            if (!result.transfer.reused) {
              BackgroundDownloadOwner.progress(labels?.chapterTitle ?? chapter.title,
                manifest.downloadedPageCount, manifest.pageCount)
            }
            try {
              await publishPage()
            } catch (error) {
              transferFailure = error as Error
            }
          }
        }
      }
      cancellation.check()
      if (transferFailure !== undefined) throw transferFailure
      const finalWait = deferred ?? waitReason()
      if (finalWait !== undefined) return await saveDeferred(finalWait)
      await checkpoint()
      const finalValidation = await validateDownloadManifestAsync(this.store, comic.id, chapterId,
        { validateContentHash: false, includeInterrupted: true }, this.store.chapterDir(comic.id, chapterId))
      cancellation.check()
      if (finalValidation.status === OfflineDownloadedChapterStatus.CORRUPT ||
        finalValidation.pageCount <= 0 || finalValidation.availablePageCount !== finalValidation.pageCount) {
        manifest.status = finalValidation.availablePageCount > 0 ? OfflineDownloadStatus.PARTIAL : OfflineDownloadStatus.FAILED
        manifest.failureReasonCode = pageFetchFailure ?? finalValidation.reasonCode ?? 'manifest_validation_failed'
        await checkpoint()
        this.queueStore.upsert(this.queueStore.fromManifest(manifest, labels?.comicTitle ?? comic.title, labels?.chapterTitle ?? chapter.title))
        trace.warn('download_final_validation_failed', `[ReaderOffline] step=download_final_validation_failed pages=${finalValidation.availablePageCount}/${finalValidation.pageCount} reason=${manifest.failureReasonCode}`)
        return manifest
      }
      finalizing = true
      const asCbz = this.requestContext === undefined || await loadDownloadSaveAsCbz(this.requestContext)
      cancellation.check()
      manifest = await finishOfflineDownload(this.store, manifest, asCbz)
      finalizing = false
      this.queueStore.upsert(this.queueStore.fromManifest(manifest, labels?.comicTitle ?? comic.title, labels?.chapterTitle ?? chapter.title))
      this.saveWorkCover(comic)
      trace.info('download_done', `[ReaderOffline] step=download_done pages=${manifest.downloadedPageCount}/${manifest.pageCount}`)
      return manifest
    } catch (error) {
      cancellation.check()
      // A later queue failure must never restore a checkpoint whose pages have
      // already been replaced. The completed manifest owns recovery.
      if (manifest.status === OfflineDownloadStatus.DOWNLOADED) throw error as Error
      manifest.status = manifest.downloadedPageCount > 0 ? OfflineDownloadStatus.PARTIAL : OfflineDownloadStatus.FAILED
      manifest.failureReasonCode = finalizing && isDownloadCbzSpaceError(error as Error) ?
        DOWNLOAD_CBZ_INSUFFICIENT_SPACE :
        downloadWriteFailureReason(error as Error) ?? (finalizing ? 'download_publish_failed' : 'page_fetch_failed')
      await checkpoint()
      this.queueStore.upsert(this.queueStore.fromManifest(manifest, labels?.comicTitle ?? comic.title, labels?.chapterTitle ?? chapter.title))
      trace.warn('download_failed', `[ReaderOffline] step=download_failed pages=${manifest.downloadedPageCount}/${manifest.pageCount} reason=${manifest.failureReasonCode} ${DiagnosticLogger.errorSummary(error as Error)}`)
      return manifest
    } finally {
      unsubscribeQueue()
    }
  }

  /** @throws 获取、处理或保存页面失败时向章节下载流程传播。 */
  private async writePage(source: ReaderPageRenderSource, localPath: string,
    cancellation: ReaderCancellation): Promise<OfflineDownloadPageWriteResult> {
    cancellation.check()
    if (source.kind === ReaderPageRenderKind.LOCAL_FILE_IMAGE) {
      if (source.sourceText !== undefined) {
        if (source.requiredImageDecode !== undefined) throw new Error('source_required_decode_invalid')
        const path = await cacheSourceTextPageImage(source.sourceText)
        cancellation.check()
        return copyLocalFile(path, localPath)
      }
      if (parseComicZipPage(source.uri) === undefined &&
        (source.requiredImageDecode === undefined || source.requiredImageDecodeResolved === true)) {
        const copied = await copyLocalFile(source.imageUri, localPath)
        if (source.requiredImageDecodeResolved === true) copied.requiredImageDecodeResolved = true
        return copied
      }
    }
    if (source.kind !== ReaderPageRenderKind.LOCAL_FILE_IMAGE && source.kind !== ReaderPageRenderKind.REMOTE_URL_IMAGE &&
      source.kind !== ReaderPageRenderKind.SOURCE_TEXT_REQUEST) {
      throw new Error('unsupported page source')
    }
    if (source.kind === ReaderPageRenderKind.SOURCE_TEXT_REQUEST && source.requiredImageDecode !== undefined) {
      throw new Error('source_required_decode_invalid')
    }
    const bytes = await fetchReaderRemoteSourceBytes(source, this.requestContext, cancellation)
    cancellation.check()
    if (source.requiredImageDecode !== undefined && source.requiredImageDecodeResolved !== true) {
      const decoded = await SourceRequiredImageDecodeService.decodeBytes(bytes, source.requiredImageDecode)
      cancellation.check()
      // Canonical file extension follows actual GIF bytes, never the URL suffix.
      const canonicalPath = localPath.replace(/\.[^/.]+$/, '.' + decoded.extension)
      const result = await writeDownloadPageBytes(canonicalPath, decoded.bytes)
      result.localPath = canonicalPath
      result.requiredImageDecodeResolved = true
      return result
    }
    const detectedPath = downloadImagePathForBytes(localPath, new Uint8Array(bytes, 0, Math.min(32, bytes.byteLength)))
    const result = await writeDownloadPageBytes(detectedPath, bytes)
    result.localPath = detectedPath
    if (source.requiredImageDecodeResolved === true) result.requiredImageDecodeResolved = true
    return result
  }
}
