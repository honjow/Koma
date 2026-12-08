import { common } from '@kit.AbilityKit'
import { workScheduler } from '@kit.BackgroundTasksKit'
import { fileIo as fs } from '@kit.CoreFileKit'
import { KOMA_BUNDLE_NAME } from '../common/Constants'
import { writeAppTextFile } from './AppFileTextPersistence'
import { automationEpoch } from './AutomationStateEpoch'
import { ARCHIVE_MIGRATION_BACKGROUND_WORK_ID, ARCHIVE_MIGRATION_DONE, ARCHIVE_MIGRATION_PLAN,
  BackgroundArchiveMigrationPlan, MAINTENANCE_ABILITY } from './BackgroundMaintenanceContract'
import { loadDownloadSaveAsCbz } from './DownloadFormatPreferences'
import { ensureKomaContentStorageBase } from './KomaContentStorage'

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
  const root = await ensureKomaContentStorageBase(context)
  const convertLoose = await loadDownloadSaveAsCbz(context)
  const epoch = automationEpoch(context)
  if (epoch.restoring) return
  const plan: BackgroundArchiveMigrationPlan = { root, generation: epoch.generation, convertLoose }
  const payload = JSON.stringify(plan)
  const path = `${context.filesDir}/${ARCHIVE_MIGRATION_PLAN}`
  if (!fs.accessSync(path) || fs.readTextSync(path) !== payload) writeAppTextFile(path, payload)
  const done = `${context.filesDir}/${ARCHIVE_MIGRATION_DONE}`
  const existing = (await workScheduler.obtainAllWorks()).find((work: workScheduler.WorkInfo): boolean =>
    work.workId === ARCHIVE_MIGRATION_BACKGROUND_WORK_ID)
  if (fs.accessSync(done) && fs.readTextSync(done) === payload) {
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
