import { taskpool } from '@kit.ArkTS'
import { ComicId } from './ComicModels'
import {
  OfflineChapterDownloadManifest,
  OfflineDownloadManifestScan,
  OfflineDownloadManifestScanTarget,
  OfflineDownloadManifestValidation,
  OfflineDownloadStore,
  OfflineDownloadValidationOptions,
  persistDownloadManifest,
  scanDownloadManifestObservations,
} from './OfflineDownloadStore'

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
