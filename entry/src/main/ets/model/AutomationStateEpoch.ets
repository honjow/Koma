import { common } from '@kit.AbilityKit'
import { fileIo as fs } from '@kit.CoreFileKit'
import { writeAppTextFile } from './AppFileTextPersistence'
import { clearGeneratedDownloadWork } from './GeneratedDownloadWork'

interface AutomationEpoch { generation: number; restoring: boolean }
const EPOCH_FILE: string = 'automation-state-epoch.v1.json'

/** @throws 自动任务代次读取失败时向调用方传播。 */
export function automationEpoch(context: common.Context): AutomationEpoch {
  return readAutomationEpoch(context.filesDir)
}

/** @throws 代次文件检查、读取或解析失败时向调用方传播。 */
function readAutomationEpoch(filesDir: string): AutomationEpoch {
  const path = `${filesDir}/${EPOCH_FILE}`
  return fs.accessSync(path) ? JSON.parse(fs.readTextSync(path)) as AutomationEpoch : { generation: 0, restoring: false }
}

/** @throws 代次读取失败时向自动任务传播，不能把失败当作可继续执行。 */
export function currentAutomationEpoch(context: common.Context, generation: number): boolean {
  const epoch = automationEpoch(context)
  return !epoch.restoring && epoch.generation === generation
}

// Restore changes the data to which generated work belongs. An Extension awaiting a source
// response must not publish that response into the newly restored library, even after rollback.
/** @throws 代次读取或保存失败时向恢复流程传播。 */
export function beginAutomationRestore(context: common.Context): void {
  const value: AutomationEpoch = { generation: Math.max(Date.now(), automationEpoch(context).generation + 1), restoring: true }
  writeAppTextFile(`${context.filesDir}/${EPOCH_FILE}`, JSON.stringify(value))
}

/** @throws 代次读取或保存失败时向恢复流程传播。 */
export function finishAutomationRestore(context: common.Context): void {
  finishAutomationRestoreInDirectory(context.filesDir)
}

/** @throws 代次读取或保存失败时向恢复流程传播。 */
export function finishAutomationRestoreInDirectory(filesDir: string): void {
  const value = readAutomationEpoch(filesDir)
  value.restoring = false
  writeAppTextFile(`${filesDir}/${EPOCH_FILE}`, JSON.stringify(value))
}

/** @throws 生成任务或记录清理失败时向恢复流程传播，不能把清理失败视为恢复完成。 */
export async function resetGeneratedAutomationWork(context: common.Context): Promise<void> {
  await clearGeneratedDownloadWork(context)
  for (const name of ['background-update-cursor.v1.json', 'background-backup-result.v1.json', 'background-backup-snapshot.v1.json']) {
    const path = `${context.filesDir}/${name}`
    if (fs.accessSync(path)) fs.unlinkSync(path)
  }
  const journals = `${context.filesDir}/background-library-results`
  if (fs.accessSync(journals)) {
    for (const name of fs.listFileSync(journals).filter((name: string): boolean => /^\d+-\d+\.json$/.test(name))) {
      fs.unlinkSync(`${journals}/${name}`)
    }
  }
}
