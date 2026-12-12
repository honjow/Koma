import { common } from '@kit.AbilityKit'
import { taskpool } from '@kit.ArkTS'
import { importLegacyShelf } from './LibraryPersistence'
import { importLegacyReading } from './ReaderSessionStore'

/** EntryAbility awaits the original recovery barriers. Background extensions
 * already run their own importers.
 * @throws 旧记录导入或事务失败时向启动入口传播，不能发布未提交的数据。 */
@Concurrent
async function importRecords(context: common.Context, previousDatabase: boolean, domain: 'shelf' | 'reading'): Promise<void> {
  if (domain === 'shelf') await importLegacyShelf(context, previousDatabase)
  else await importLegacyReading(context, previousDatabase)
}

/** @throws 导入失败时保留原始数据和迁移标记，交由启动恢复流程报告。 */
export async function importStartupShelf(context: common.Context, previousDatabase: boolean): Promise<void> {
  await taskpool.execute(importRecords, context, previousDatabase, 'shelf')
}

/** @throws 导入失败时保留原始数据和迁移标记，交由启动恢复流程报告。 */
export async function importStartupReading(context: common.Context, previousDatabase: boolean): Promise<void> {
  await taskpool.execute(importRecords, context, previousDatabase, 'reading')
}
