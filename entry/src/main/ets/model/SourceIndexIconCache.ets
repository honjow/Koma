import { hiTraceMeter } from '@kit.PerformanceAnalysisKit'
import { taskpool } from '@kit.ArkTS'
import { common } from '@kit.AbilityKit'
import { fileIo as fs } from '@kit.CoreFileKit'

export const SOURCE_INDEX_ICON_CACHE_DIRECTORY_NAME: string = 'source-index-icon-cache'

export interface SourceIndexIconCacheStats {
  totalBytes: number
  fileCount: number
}

function directory(context: common.UIAbilityContext): string {
  return context.filesDir + '/' + SOURCE_INDEX_ICON_CACHE_DIRECTORY_NAME
}

// Preserve the legacy filesDir scope and best-effort traversal. The active
// subscription cache in cacheDir has a separate owner and eviction policy.
@Concurrent
function visitIconDirectory(root: string, clear: boolean): SourceIndexIconCacheStats {
  const stats: SourceIndexIconCacheStats = { totalBytes: 0, fileCount: 0 }
  const visit = (path: string): void => {
    let names: string[] = []
    try {
      names = fs.listFileSync(path)
    } catch (_error) {
      return
    }
    for (const name of names) {
      const child = path + '/' + name
      try {
        const info = fs.statSync(child)
        if (info.isDirectory()) {
          visit(child)
          if (clear) fs.rmdirSync(child)
        } else if (clear) {
          fs.unlinkSync(child)
        } else {
          stats.totalBytes += info.size
          stats.fileCount++
        }
      } catch (_error) {
        // Files can disappear while the cache is being maintained.
      }
    }
  }
  if (!clear) hiTraceMeter.startTrace('KomaIconStatsScan', 0)
  try {
    visit(root)
    if (clear) {
      try { fs.rmdirSync(root) } catch (_error) {}
    }
    return stats
  } finally {
    if (!clear) hiTraceMeter.finishTrace('KomaIconStatsScan', 0)
  }
}

/** @throws 任务调度失败交给设置页报告，不能把失败当作空目录。 */
export async function getSourceIndexIconCacheStats(context: common.UIAbilityContext): Promise<SourceIndexIconCacheStats> {
  return await taskpool.execute(visitIconDirectory, directory(context), false) as SourceIndexIconCacheStats
}

/** @throws 任务调度失败交给设置页报告。残留文件由清理后的统一统计读取。 */
export async function clearSourceIndexIconCache(context: common.UIAbilityContext): Promise<void> {
  await taskpool.execute(visitIconDirectory, directory(context), true)
}
