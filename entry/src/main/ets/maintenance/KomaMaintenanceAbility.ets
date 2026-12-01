import { WorkSchedulerExtensionAbility, workScheduler } from '@kit.BackgroundTasksKit'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { AppStrings } from '../i18n/AppStrings'
import { LanguageSettings } from '../i18n/LanguageSettings'
import { connectLanguageState } from '../state/LanguageState'
import { executeBackgroundMaintenance, foregroundKomaIsRunning } from '../model/BackgroundMaintenanceWorker'
import { ARCHIVE_MIGRATION_BACKGROUND_WORK_ID, BACKUP_BACKGROUND_WORK_ID } from '../model/BackgroundMaintenanceContract'
import { runBackgroundArchiveMigration } from '../model/BackgroundArchiveMigrationWorker'
import { bootstrapSourceRuntimeAppRegistry, appSourceRuntimeRegistry } from '../sourceRuntime/SourceRuntimeAppRegistry'
import { prepareSourceConfigurationDatabases } from '../sourceRuntime/SourceConfigurationDatabases'
import { configureSourceRuntimeHttpTransport } from '../sourceRuntime/SourceRuntimeHttpTransport'
import { appSourceWebSessionStore } from '../sourceRuntime/SourceWebSessionStore'

export default class KomaMaintenanceAbility extends WorkSchedulerExtensionAbility {
  private cancelled: Map<number, boolean> = new Map()

  onWorkStart(work: workScheduler.WorkInfo): void {
    DiagnosticLogger.info('maintenance', 'work_started', 'work_id=' + work.workId)
    this.cancelled.set(work.workId, false)
    if (work.workId === ARCHIVE_MIGRATION_BACKGROUND_WORK_ID) {
      void runBackgroundArchiveMigration(this.context, (): boolean => this.cancelled.get(work.workId) === true)
        .then((complete: boolean): void => {
          if (!this.cancelled.get(work.workId)) {
            work.parameters = {}
            workScheduler.stopWork(work, complete)
          }
        })
        .catch((error: Error): void => {
          DiagnosticLogger.exception('maintenance', 'archive_migration_failed', error)
          work.parameters = {}
          if (!this.cancelled.get(work.workId)) {
            try { workScheduler.stopWork(work, false) }
            catch (failure) { DiagnosticLogger.exception('maintenance', 'work_stop_failed', failure as Error) }
          }
        })
        .finally((): void => { this.cancelled.delete(work.workId) })
      return
    }
    // Shared adapters require file/resource Context services, never fabricated UIAbility operations.
    const context = this.context
    void Promise.resolve().then(async (): Promise<void> => {
      if (work.workId === BACKUP_BACKGROUND_WORK_ID && await foregroundKomaIsRunning()) {
        DiagnosticLogger.info('maintenance', 'foreground_skip', '')
        return
      }
      AppStrings.init(context)
      configureSourceRuntimeHttpTransport()
      await prepareSourceConfigurationDatabases(context, false)
      // A headless process has no EntryAbility restore. Reuse the preference
      // owner once before source work; page/image calls only read this snapshot.
      if (connectLanguageState().effectiveLocale.length === 0) await LanguageSettings.restore(context)
      bootstrapSourceRuntimeAppRegistry(context)
      appSourceWebSessionStore.configure(context, appSourceRuntimeRegistry)
      return executeBackgroundMaintenance(context, work.workId, appSourceRuntimeRegistry,
        (): boolean => this.cancelled.get(work.workId) === true)
    })
      .catch((error: Error): void => { DiagnosticLogger.exception('maintenance', 'work_failed', error) })
      .finally(() => {
        // Native stopWork parses the complete WorkInfo, including its conditions and WantParams.
        // These jobs carry no custom parameters; undefined is rejected by this device's parser.
        work.parameters = {}
        try {
          workScheduler.stopWork(work, false)
          DiagnosticLogger.info('maintenance', 'work_stopped', 'work_id=' + work.workId)
        }
        catch (error) { DiagnosticLogger.exception('maintenance', 'work_stop_failed', error as Error) }
        this.cancelled.delete(work.workId)
      })
  }

  onWorkStop(work: workScheduler.WorkInfo): void { this.cancelled.set(work.workId, true) }
}
