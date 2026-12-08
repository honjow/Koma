import { cleanImageRuleFiles, materializeImageRuleFiles, stageImageRuleFiles } from './ImageRuleAssetFiles'

/** @throws 图片规则素材暂存失败时向数据库写入流程传播。 */
@Concurrent
export function stageImageRuleRows(directory: string, payload: string): string {
  return stageImageRuleFiles(directory, payload)
}

@Concurrent
export function readImageRuleRows(directory: string, payload: string): string {
  return materializeImageRuleFiles(directory, payload)
}

/** @throws 规则素材清理失败时向调用方传播，由其按现有规则处理。 */
@Concurrent
export function pruneImageRuleAssets(directory: string, retainedDigests: string[]): void {
  cleanImageRuleFiles(directory, retainedDigests)
}
