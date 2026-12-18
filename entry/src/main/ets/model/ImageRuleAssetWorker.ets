import { common } from '@kit.AbilityKit'
import { relationalStore } from '@kit.ArkData'
import { cleanImageRuleFiles, materializeImageRuleFiles, stageImageRuleFiles } from './ImageRuleAssetFiles'
import type { ImageRuleDatabaseRow } from './ImageRuleAssetFiles'
import { replaceImageRuleRowsInTransaction } from './ImageRuleRows'
import { openPreparedUserDataWriter } from './UserDataDatabase'

// A startup subscription check can finish while the reader is saving a page.
// Stage assets before taking the lock and keep every continuation that can
// release it on this worker. A synchronous page save must not block our commit.
/** @throws 暂存、写入或提交失败时不得发布新目录或清理旧素材。 */
@Concurrent
export async function commitImageRuleSnapshot(context: common.Context, payload: string | undefined): Promise<string[]> {
  const rows = payload === undefined ? undefined :
    JSON.parse(stageImageRuleFiles(context.filesDir + '/image-rule-assets', payload)) as ImageRuleDatabaseRow[]
  const store = await openPreparedUserDataWriter(context)
  try {
    const transaction = await store.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      await replaceImageRuleRowsInTransaction(transaction, rows)
      await transaction.commit()
    } catch (error) {
      await transaction.rollback()
      throw error as Error
    }
    return rows?.map((row: ImageRuleDatabaseRow): string => row.asset) ?? []
  } finally {
    await store.close()
  }
}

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
