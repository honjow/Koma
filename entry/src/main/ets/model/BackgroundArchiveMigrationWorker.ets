import { appManager, common } from '@kit.AbilityKit'
import { fileIo as fs } from '@kit.CoreFileKit'
import { KOMA_BUNDLE_NAME } from '../common/Constants'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { LegacyZipImportMigration } from '../import/LegacyZipImportMigration'
import { LocalImportCommitService } from '../import/LocalImportCommitService'
import { archiveMigrationHasLiveOwner, tryArchiveMigrationWriter, tryArchivePreparation } from './ArchiveMigrationOwnership'
import { writeAppTextFile } from './AppFileTextPersistence'
import { currentAutomationEpoch } from './AutomationStateEpoch'
import { ARCHIVE_MIGRATION_DONE, ARCHIVE_MIGRATION_PLAN, BackgroundArchiveMigrationPlan } from './BackgroundMaintenanceContract'
import { komaContentStorageBase } from './KomaContentStorage'
import { AppFilesLibraryStorePersistenceAdapter, LibraryStorePersistenceService, prepareLiveLibraryStorage } from './LibraryPersistence'
import { InMemoryLibraryStore } from './LibraryStore'
import { listFlatCbzMigrationWork, migrateDownloadedChapterToFlatCbz, prepareBackgroundDownloadCbz } from './OfflineDownloadCbz'
import { createOfflineDownloadStableHash, OfflineDownloadStore } from './OfflineDownloadStore'

// Leave time for the current operation to release the writer before the system's 120 second limit.
const SLICE_MS: number = 105000
const STAGING_BUDGET: number = 256 * 1024 * 1024

/** @throws 暂存目录检查或列举失败时向后台迁移任务传播。 */
async function stagingSpace(cacheDir: string): Promise<(bytes: number) => boolean> {
  let used = 0
  const stale = Date.now() / 1000 - 24 * 3600
  for (const name of ['archive-upgrade', 'download-cbz-upgrade']) {
    const directory = `${cacheDir}/${name}`
    if (!await fs.access(directory)) continue
    for (const leaf of await fs.listFile(directory)) {
      if (!/^[0-9a-f]+\.(cbz|zip)(\.tmp)?$/.test(leaf)) continue
      const path = `${directory}/${leaf}`
      try {
        const stat = await fs.lstat(path)
        if (!stat.isFile()) continue
        if (leaf.endsWith('.tmp') || stat.mtime < stale) await fs.unlink(path)
        else used += stat.size
      } catch (_error) {
        // The live owner may have consumed a staged file during the scan.
      }
    }
  }
  return (bytes: number): boolean => {
    // One unusually large chapter or book can still be prepared in an empty cache.
    if (used > 0 && used + bytes > STAGING_BUDGET) return false
    used += bytes
    return true
  }
}

/** @throws 迁移准备或任务级操作失败时由维护 Ability 的失败路径记录。 */
export async function runBackgroundArchiveMigration(context: common.Context, cancelled: () => boolean): Promise<boolean> {
  const deadline = Date.now() + SLICE_MS
  const path = `${context.filesDir}/${ARCHIVE_MIGRATION_PLAN}`
  if (!fs.accessSync(path)) return true
  const payload = fs.readTextSync(path)
  const plan = JSON.parse(payload) as BackgroundArchiveMigrationPlan
  const stopped = (): boolean => cancelled() || Date.now() >= deadline ||
    !currentAutomationEpoch(context, plan.generation) || fs.readTextSync(path) !== payload
  const root = komaContentStorageBase(context)
  if (stopped()) return false
  const donePath = `${context.filesDir}/${ARCHIVE_MIGRATION_DONE}`
  const completed = JSON.stringify({ generation: plan.generation, convertLoose: plan.convertLoose })
  if (fs.accessSync(donePath)) {
    const stamp = fs.readTextSync(donePath)
    if (stamp === completed || stamp === payload) return true
  }

  const writer = tryArchiveMigrationWriter(context.filesDir)
  if (writer === undefined) {
    const processes = await appManager.getRunningProcessInformation()
    if (processes.some((process: appManager.ProcessInformation): boolean => process.processName === KOMA_BUNDLE_NAME &&
      (process.state === appManager.ProcessState.STATE_FOREGROUND || process.state === appManager.ProcessState.STATE_ACTIVE))) return false
    const preparation = tryArchivePreparation(context.filesDir)
    if (preparation === undefined) return false
    try {
      if (stopped()) return false
      // Warm UI processes keep their existing manifests and catalog. Preparation writes only disposable cache files.
      DiagnosticLogger.info('maintenance', 'archive_migration_staging', '')
      const space = await stagingSpace(context.cacheDir)
      const importsComplete = await runImportMigration(context, root,
        (): boolean => !stopped() && Date.now() < deadline - SLICE_MS / 2, space)
      if (stopped()) return false
      const downloadsComplete = await runDownloadMigration(context, root, plan, (): boolean => !stopped(), space)
      if (!importsComplete || !downloadsComplete || stopped()) return false
      writeAppTextFile(donePath, completed)
      return true
    } finally {
      fs.closeSync(preparation)
    }
  }
  try {
    const idle = (): boolean => !stopped() && !archiveMigrationHasLiveOwner(context.filesDir)
    if (!idle()) return false
    DiagnosticLogger.info('maintenance', 'archive_migration_writer_acquired', '')
    const importsComplete = await runImportMigration(context, root,
      (): boolean => idle() && Date.now() < deadline - SLICE_MS / 2)
    if (!idle()) return false
    if (!await runDownloadMigration(context, root, plan, idle) || !importsComplete || !idle()) return false
    writeAppTextFile(donePath, completed)
    return true
  } finally {
    fs.closeSync(writer)
  }
}

/** @throws 本地导入迁移失败时向后台迁移任务传播。 */
async function runImportMigration(context: common.Context, root: string, idle: () => boolean,
  stageSpace?: (bytes: number) => boolean): Promise<boolean> {
  if (!idle()) return false
  await prepareLiveLibraryStorage(context, false)
  const library = new InMemoryLibraryStore()
  const persistence = new LibraryStorePersistenceService(library, new AppFilesLibraryStorePersistenceAdapter(context.filesDir))
  persistence.restoreForLaunch('all')
  const imports = new LocalImportCommitService(library, persistence)
  return await new LegacyZipImportMigration(library, persistence, imports).run(context, idle, () => {}, root, stageSpace)
}

/** @throws 迁移清单或完成标记操作失败时向后台任务传播；单章失败独立记录并保留重试。 */
async function runDownloadMigration(context: common.Context, root: string, plan: BackgroundArchiveMigrationPlan, idle: () => boolean,
  stageSpace?: (bytes: number) => boolean): Promise<boolean> {
  const prepareOnly = stageSpace !== undefined
  const filesDir = context.filesDir
  const marker = filesDir + '/.koma-cbz-flat-v1-' + createOfflineDownloadStableHash(root)
  if (fs.accessSync(marker)) {
    const finished = fs.readTextSync(marker)
    if (finished === 'all' || (!plan.convertLoose && finished === 'packed')) return true
  }
  const jobs = await listFlatCbzMigrationWork(root, filesDir, plan.convertLoose)
  if (!idle()) return false
  if (prepareOnly && jobs.length === 0) return true
  const store = new OfflineDownloadStore(root, filesDir)
  let complete = true
  for (const job of jobs) {
    for (const chapterId of job.chapterIds) {
      if (!idle()) return false
      try {
        if (prepareOnly) {
          await prepareBackgroundDownloadCbz(store, job.comicId, chapterId, context.cacheDir, idle, stageSpace)
        } else {
          await migrateDownloadedChapterToFlatCbz(store, job.comicId, chapterId, plan.convertLoose, idle, context.cacheDir, idle)
        }
      } catch (error) {
        if (!idle()) return false
        complete = false
        DiagnosticLogger.exception('downloads', 'download_cbz_background_chapter_failed', error as Error)
      }
    }
  }
  if (prepareOnly || !complete || !idle()) return false
  writeAppTextFile(marker, plan.convertLoose ? 'all' : 'packed')
  return true
}
