import { common } from '@kit.AbilityKit'
import { workScheduler } from '@kit.BackgroundTasksKit'
import { fileIo as fs } from '@kit.CoreFileKit'
import { KOMA_BUNDLE_NAME } from '../common/Constants'
import { writeAppTextFile } from './AppFileTextPersistence'
import { automationEpoch } from './AutomationStateEpoch'
import { ARCHIVE_MIGRATION_BACKGROUND_WORK_ID, ARCHIVE_MIGRATION_DONE, ARCHIVE_MIGRATION_PLAN,
  BackgroundArchiveMigrationPlan, MAINTENANCE_ABILITY } from './BackgroundMaintenanceContract'
import { loadDownloadSaveAsCbz } from './DownloadFormatPreferences'

let scheduling: Promise<void> | undefined

/** @throws 后台迁移计划或系统调度失败时向调用方传播。 */
export function scheduleBackgroundArchiveMigration(context: common.UIAbilityContext): Promise<void> {
  if (scheduling === undefined) {
    scheduling = synchronize(context).finally((): void => { scheduling = undefined })
  }
  return scheduling
}

/** @throws 计划读写或系统调度失败时向调用方传播，释放调度状态以便下次重试。 */
async function synchronize(context: common.UIAbilityContext): Promise<void> {
  const convertLoose = await loadDownloadSaveAsCbz(context)
  const epoch = automationEpoch(context)
  if (epoch.restoring) return
  const plan: BackgroundArchiveMigrationPlan = { generation: epoch.generation, convertLoose }
  const payload = JSON.stringify(plan)
  const path = `${context.filesDir}/${ARCHIVE_MIGRATION_PLAN}`
  if (!fs.accessSync(path) || fs.readTextSync(path) !== payload) writeAppTextFile(path, payload)
  const done = `${context.filesDir}/${ARCHIVE_MIGRATION_DONE}`
  const existing = (await workScheduler.obtainAllWorks()).find((work: workScheduler.WorkInfo): boolean =>
    work.workId === ARCHIVE_MIGRATION_BACKGROUND_WORK_ID)
  if (fs.accessSync(done) && matchesCompletedPlan(done, plan, payload)) {
    if (existing !== undefined) {
      existing.parameters = {}
      workScheduler.stopWork(existing, true)
    }
    return
  }
  if (existing !== undefined) return
  const work: workScheduler.WorkInfo = {
    workId: ARCHIVE_MIGRATION_BACKGROUND_WORK_ID, bundleName: KOMA_BUNDLE_NAME, abilityName: MAINTENANCE_ABILITY,
    storageRequest: workScheduler.StorageRequest.STORAGE_LEVEL_OKAY,
    isRepeat: true, repeatCycleTime: 2 * 3600000, isPersisted: true, parameters: {},
  }
  workScheduler.startWork(work)
}

/**
 * Removing the stored locator cannot invalidate a completed format conversion.
 * @throws 读写完成标记失败时向调度方传播，不能因此重复转换文件。
 */
function matchesCompletedPlan(path: string, plan: BackgroundArchiveMigrationPlan, payload: string): boolean {
  const previous = fs.readTextSync(path)
  if (previous === payload) return true
  let completed: BackgroundArchiveMigrationPlan
  try { completed = JSON.parse(previous) as BackgroundArchiveMigrationPlan } catch (_error) { return false }
  if (completed?.generation !== plan.generation || completed.convertLoose !== plan.convertLoose) return false
  writeAppTextFile(path, payload)
  return true
}
