import { taskpool } from '@kit.ArkTS'
import { ComicId } from './ComicModels'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { adoptDownloadDirectoryIndex, prepareDownloadDirectoryIndex,
  PreparedDownloadDirectoryIndex } from './DownloadDirectoryIndex'
import {
  OFFLINE_DOWNLOAD_ROOT_DIR_NAME,
  OfflineChapterDownloadManifest,
  OfflineDownloadManifestScan,
  OfflineDownloadManifestScanTarget,
  OfflineDownloadManifestValidation,
  OfflineDownloadStore,
  OfflineDownloadStatus,
  OfflineDownloadValidationOptions,
  offlineDownloadIndexDirectory,
  persistDownloadManifest,
  scanDownloadManifestObservations,
} from './OfflineDownloadStore'

export interface OfflineIndexedChapterStatus {
  comicId: ComicId
  chapterId: string
  status: OfflineDownloadStatus
}

/** @throws 索引准备失败时将错误传回下载任务。 */
@Concurrent
function prepareLiveDownloadIndex(root: string, indexDir: string): PreparedDownloadDirectoryIndex {
  return prepareDownloadDirectoryIndex(root, indexDir)
}

/** Resume a live batch without traversing its existing chapter tree on the UI
 * thread. Recheck after the worker returns so restore and newer index writes win.
 * @throws 准备或发布失败、重试后版本仍冲突时中止本批下载。 */
export async function openLiveDownloadStore(filesDir: string, runtimeKey: string,
  isCurrent: () => boolean): Promise<OfflineDownloadStore | undefined> {
  const root = `${filesDir.replace(/\/+$/, '')}/${OFFLINE_DOWNLOAD_ROOT_DIR_NAME}`
  const indexDir = offlineDownloadIndexDirectory(filesDir, runtimeKey)
  for (let attempt = 0; attempt < 2; attempt++) {
    const prepared = await taskpool.execute(prepareLiveDownloadIndex, root, indexDir) as PreparedDownloadDirectoryIndex
    if (!isCurrent()) return undefined
    if (adoptDownloadDirectoryIndex(root, indexDir, prepared)) {
      return new OfflineDownloadStore(filesDir, runtimeKey, prepared.index)
    }
  }
  throw new Error('download_directory_index_changed')
}

/** A cold directory scan and its manifest lookups can hold the UI thread
 * for seconds. Only the requested status rows cross back to the batch planner.
 * @throws 整个目录索引不可读时中止检查，单部作品的清单失败仍按队列状态处理。 */
@Concurrent
function inspectIndexedChapters(filesDir: string, runtimeKey: string,
  targets: OfflineDownloadManifestScanTarget[]): OfflineIndexedChapterStatus[] {
  const store = OfflineDownloadStore.openForInspection(filesDir, runtimeKey)
  const byComic = new Map<ComicId, Set<string>>()
  for (const target of targets) {
    let chapterIds = byComic.get(target.comicId)
    if (chapterIds === undefined) {
      chapterIds = new Set<string>()
      byComic.set(target.comicId, chapterIds)
    }
    chapterIds.add(target.chapterId)
  }
  const rows: OfflineIndexedChapterStatus[] = []
  byComic.forEach((chapterIds: Set<string>, comicId: ComicId): void => {
    try {
      const statuses = store.indexedChapterStatuses(comicId, (chapterId: string): boolean => chapterIds.has(chapterId))
      statuses.forEach((status: OfflineDownloadStatus, chapterId: string): void => {
        rows.push({ comicId, chapterId, status })
      })
    } catch (error) {
      // Keep the queue status authoritative even if one work's manifests are unreadable.
      DiagnosticLogger.exception('download_batch', 'manifest_status_read_failed', error as Error)
    }
  })
  return rows
}

/** @throws 检查任务失败时拒绝本次计划，不能据此判断所有章节都未下载。 */
export async function inspectIndexedChaptersAsync(filesDir: string, runtimeKey: string,
  targets: OfflineDownloadManifestScanTarget[]): Promise<OfflineIndexedChapterStatus[]> {
  if (targets.length === 0) return []
  return await taskpool.execute(inspectIndexedChapters, filesDir, runtimeKey, targets) as OfflineIndexedChapterStatus[]
}

/** @throws 清单扫描失败时向恢复任务传播。 */
@Concurrent
function scanDownloadManifests(filesDir: string, runtimeKey: string,
  completed: OfflineDownloadManifestScanTarget[]): OfflineDownloadManifestScan {
  return scanDownloadManifestObservations(filesDir, runtimeKey, completed)
}

/** @throws 扫描任务失败时向队列恢复流程传播，不能把失败当作空结果。 */
export async function scanDownloadManifestsAsync(filesDir: string, runtimeKey: string,
  completed: OfflineDownloadManifestScanTarget[]): Promise<OfflineDownloadManifestScan> {
  return await taskpool.execute(scanDownloadManifests, filesDir, runtimeKey, completed) as OfflineDownloadManifestScan
}

/** @throws 清单校验或写入失败时向下载任务传播。 */
@Concurrent
function writeDownloadManifest(filesDir: string, chapterDir: string,
  manifest: OfflineChapterDownloadManifest, appFilesDir: string): OfflineChapterDownloadManifest {
  return persistDownloadManifest(filesDir, chapterDir, manifest, appFilesDir)
}

/** @throws 下载清单或文件检查失败时向验证任务传播。 */
@Concurrent
function validateOfflineDownload(filesDir: string, runtimeKey: string, comicId: ComicId,
  chapterId: string, options: OfflineDownloadValidationOptions, writtenChapterDir: string): OfflineDownloadManifestValidation {
  if (writtenChapterDir.length > 0) {
    return OfflineDownloadStore.validateChapterDirectory(filesDir, writtenChapterDir, comicId, chapterId, options, runtimeKey)
  }
  // Before writing, another batch may already have saved or resumed this
  // chapter. Resolve the latest directory mapping before reusing its pages.
  return new OfflineDownloadStore(filesDir, runtimeKey).validateDownloadedChapter(comicId, chapterId, options)
}


/** @throws 下载目录或清单保存失败时向调用方传播。 */
export function saveDownloadManifestAsync(store: OfflineDownloadStore,
  manifest: OfflineChapterDownloadManifest): Promise<OfflineChapterDownloadManifest> {
  return store.persistManifestWith(manifest, async (filesDir: string, chapterDir: string,
    normalized: OfflineChapterDownloadManifest, appFilesDir: string): Promise<OfflineChapterDownloadManifest> => {
    return await taskpool.execute(writeDownloadManifest, filesDir, chapterDir, normalized, appFilesDir) as OfflineChapterDownloadManifest
  })
}

/** @throws 下载清单检查任务失败时向调用方传播。 */
export async function validateDownloadManifestAsync(store: OfflineDownloadStore, comicId: ComicId,
  chapterId: string, options: OfflineDownloadValidationOptions = {},
  writtenChapterDir: string = ''): Promise<OfflineDownloadManifestValidation> {
  return validateStoredDownloadManifestAsync(store.filesRootDir(), store.runtimeKey(),
    comicId, chapterId, options, writtenChapterDir)
}

/** The caller need not open the index or construct a store on the UI thread.
 * @throws 检查任务失败时向调用方传播，不把失败当作缺失章节。 */
export async function validateStoredDownloadManifestAsync(filesDir: string, runtimeKey: string, comicId: ComicId,
  chapterId: string, options: OfflineDownloadValidationOptions, writtenChapterDir: string = ''):
  Promise<OfflineDownloadManifestValidation> {
  return await taskpool.execute(validateOfflineDownload, filesDir, runtimeKey,
    comicId, chapterId, options, writtenChapterDir) as OfflineDownloadManifestValidation
}
