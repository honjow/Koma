import { common } from '@kit.AbilityKit'
import { taskpool } from '@kit.ArkTS'
import { hiTraceMeter } from '@kit.PerformanceAnalysisKit'
import { openUserDataSnapshotDatabase } from './UserDataDatabase'
import { readLibraryUpdateJobRow, readLibraryUpdateSummaryRow } from './LibraryUpdateReportRows'
import { LibraryUpdateJobStatus, LibraryUpdateResultStore, hydrateLibraryUpdateJobSnapshotObject,
  hydrateLibraryUpdateSummaryObject, libraryUpdateTotals, LibraryUpdateFailureDetails,
  readSavedNotices, SavedNotices } from './LibraryUpdateResultStore'
import type { LibraryUpdateTotals } from './LibraryUpdateReport'

export interface LibraryUpdateSettingsStatus {
  job?: LibraryUpdateJobStatus
  summary?: LibraryUpdateTotals
}

// A damaged result or provider can invalidate the whole report. Keep the
// same validation as the details page, but send back only the status fields.
/** @throws 快照打开、查询或关闭失败时让调用方回到已准备的实时库。 */
@Concurrent
async function readSettingsStatus(context: common.UIAbilityContext): Promise<LibraryUpdateSettingsStatus> {
  hiTraceMeter.startTrace('KomaSettingsCheckStatus', 0)
  try {
    const database = await openUserDataSnapshotDatabase(context)
    try {
      const status: LibraryUpdateSettingsStatus = {}
      const jobRow = readLibraryUpdateJobRow(database)
      if (jobRow !== undefined) {
        const job = hydrateLibraryUpdateJobSnapshotObject(jobRow)
        if (job !== undefined) status.job = { state: job.state, updatedAt: job.updatedAt }
      }
      const row = readLibraryUpdateSummaryRow(database)
      if (row !== undefined) {
        const summary = hydrateLibraryUpdateSummaryObject(row)
        if (summary !== undefined) status.summary = libraryUpdateTotals(summary)
      }
      return status
    } finally {
      await database.close()
    }
  } finally {
    hiTraceMeter.finishTrace('KomaSettingsCheckStatus', 0)
  }
}

/** @throws 旧报告迁移失败时由设置页保留当前时间。 */
export async function loadLibraryUpdateSettingsStatus(context: common.UIAbilityContext): Promise<LibraryUpdateSettingsStatus> {
  const store = new LibraryUpdateResultStore(context)
  await store.prepareReports()
  try {
    return await taskpool.execute(readSettingsStatus, context) as LibraryUpdateSettingsStatus
  } catch (_error) {
    console.warn('[LibraryUpdates] step=settings_snapshot_failed')
    // Preserve the independent job and report fallbacks of the live store.
    const status: LibraryUpdateSettingsStatus = {}
    const job = await store.loadJobSnapshot()
    if (job !== undefined) status.job = { state: job.state, updatedAt: job.updatedAt }
    const summary = await store.load()
    if (summary !== undefined) status.summary = libraryUpdateTotals(summary)
    return status
  }
}

/** @throws 快照读取失败交由实时库处理。 */
@Concurrent
async function readNoticeSnapshot(context: common.UIAbilityContext): Promise<SavedNotices> {
  return readSavedNotices(context)
}

/** @throws 清除标记读取失败时由更新页处理。 */
export function loadLibraryUpdateNotices(store: LibraryUpdateResultStore): Promise<LibraryUpdateFailureDetails> {
  return store.loadFailureDetails(async (context: common.UIAbilityContext): Promise<SavedNotices> => {
    return await taskpool.execute(readNoticeSnapshot, context) as SavedNotices
  })
}
