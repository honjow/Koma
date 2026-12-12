import { common } from '@kit.AbilityKit'
import {
  ReaderRemoteImageCacheStats,
  clearReaderRemoteImageCache,
  getReaderRemoteImageCacheStats,
} from './ReaderPageSourceAdapter'
import { clearCoverImageCache, getCoverImageCacheStats } from './CoverImageCacheService'
import { clearSourceIndexIconCache, getSourceIndexIconCacheStats } from './SourceIndexIconCache'

function aggregate(totalBytes: number, entryCount: number): ReaderRemoteImageCacheStats {
  return { totalBytes, entryCount }
}

/** User-facing image cache: reader pages, covers and source-index icons.
 * @throws 任一统计任务失败时由设置页显示加载失败，不返回缺项的总数。 */
export async function getAllImageCacheStats(context: common.UIAbilityContext): Promise<ReaderRemoteImageCacheStats> {
  const stats = await Promise.all([
    getReaderRemoteImageCacheStats(),
    getCoverImageCacheStats(context),
  ])
  const reader = stats[0]
  const covers = stats[1]
  const icons = await getSourceIndexIconCacheStats(context)
  return aggregate(reader.totalBytes + covers.totalBytes + icons.totalBytes,
    reader.entryCount + covers.entryCount + icons.fileCount)
}

/** @throws 清理或复查失败时由设置页提示失败。 */
export async function clearAllImageCaches(context: common.UIAbilityContext): Promise<ReaderRemoteImageCacheStats> {
  await clearReaderRemoteImageCache()
  await clearCoverImageCache(context)
  await clearSourceIndexIconCache(context)
  return getAllImageCacheStats(context)
}
