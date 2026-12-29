import { common } from '@kit.AbilityKit'
import { connection } from '@kit.NetworkKit'
import { BusinessError } from '@kit.BasicServicesKit'
import { backgroundTaskManager } from '@kit.BackgroundTasksKit'
import { hiTraceMeter } from '@kit.PerformanceAnalysisKit'
import { util } from '@kit.ArkTS'
import { ReadingProgress } from '../model/ComicModels'
import { appReaderSessionStore } from '../model/ReaderSessionStore'
import { SourceReaderSessionRequest } from '../model/SourceReaderSession'
import { getInstalledSourcePackage } from '../sourceRuntime/SourceRuntimeAppRegistry'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { komaCloudReadingVerificationWork } from '../state/KomaDeviceVerificationIsolation'
import { appHuaweiCloudSync } from './HuaweiCloudSync'
import { DeviceSyncEngine, DeviceSyncLocalEdit, SyncGroupError, SyncMergeChoice, SyncPreview,
  SyncReadingWorkConflict, SyncReadingWorkResult, syncRequiresExplicitReview } from './DeviceSyncEngine'
import { DeviceSyncShardCache } from './DeviceSyncShardCache'
import { DEFAULT_SYNC_GROUPS, mergeSyncVectors, SyncEditKind, SyncGroup, SyncVersion } from './DeviceSyncFacts'
import { DeviceSyncSliceBudget } from './DeviceSyncMetrics'
import { KomaDeviceSyncOwners, SyncShelfRemoval } from './DeviceSyncOwners'
import type { LibraryShelfSyncEdits } from '../model/LibraryRdbStorage'
import {
  DeviceSyncStorage, prepareSyncFacts, readSyncCredential, SyncBlockedReading, SyncGroupState, SyncLocalDocument, SyncReadingRestoreCandidate,
} from './DeviceSyncStorage'
import {
  syncBusinessKey, syncCatalogRecordKey, syncKey, syncKeyParts, syncReadingIdentity, syncReadingPosition, syncReadingRecent, syncSearchIdentity,
  syncShelfIdentity, SyncPositionValue, SyncReadingWorkProgress,
  SyncReaderMode,
} from './DeviceSyncData'
import { connectDeviceSyncOwnerEdits, connectDeviceSyncProgress, connectDeviceSyncReadingCapture, connectDeviceSyncRestore,
  connectDeviceSyncSignals, connectDeviceSyncSearchHistory, deviceSyncActionCaptureKey, deviceSyncCaptureKey, SyncBookModeSignal, SyncCapturedReadingEdit,
  SyncCaptureId, SyncLibrarySignal, SyncReadingActionCapture, SyncReadingCapture, SyncReadingPositionId, SyncReadingSignal,
  SyncReadingSource } from './DeviceSyncSignals'
import type { BackupUndo } from '../model/BackupUndo'
import { SyncConnectionDraft } from './DeviceSyncWebDav'
import { subscriptionIdentity } from '../sourceRuntime/SourceIndexMetadata'

const IDLE_CHECK_MIN_MS: number = 60000
const IDLE_CHECK_MAX_MS: number = 300000
const READING_RESUME_SYNC_BUDGET_MS: number = 2000
type SyncScheduleReason = 'activity' | 'idle' | 'retry'

@ObservedV2
export class DeviceSyncViewState {
  @Trace ready: boolean = false
  @Trace connected: boolean = false
  @Trace configured: boolean = false
  @Trace awaitingFirstMerge: boolean = false
  @Trace unresolvedCommit: boolean = false
  @Trace selected: SyncGroup[] = DEFAULT_SYNC_GROUPS.slice()
  @Trace automatic: boolean = false
  @Trace enabled: boolean = true
  @Trace busy: boolean = false
  @Trace transferInFlight: boolean = false
  @Trace manualInProgress: boolean = false
  @Trace needsReview: boolean = false
  @Trace requiresExplicitReview: boolean = false
  @Trace lastSuccess: number = 0
  @Trace error: string = ''
  @Trace errorGroup?: SyncGroup
  @Trace revision: number = 0
  @Trace searchHistoryRevision: number = 0
  @Trace footprintRevision: number = 0
  @Trace shelfRemovals: SyncShelfRemoval[] = []
  @Trace blockedReadings: SyncBlockedReading[] = []
}

interface ActiveReadingSync {
  comicId: string
  scope: string
  source: string
  work: string
  chapter: string
  title: string
  sourceName: string
  chapterTitle: string
  workUrl?: string
  positionKey: string
  recentKey: string
  readKey: string
  positionSeen: SyncVersion[]
  recentSeen: SyncVersion[]
  recentCleared: SyncVersion[]
  readSeen: SyncVersion[]
  lastPage: number
  lastComplete: boolean
}

interface PendingReadingSync {
  session: ActiveReadingSync
  progress: ReadingProgress
  id: string
  observedActions: string[]
}

export interface WebDavBackupCredentials {
  active?: SyncConnectionDraft
  pending?: SyncConnectionDraft
}

class DeviceSyncRuntime {
  readonly view: DeviceSyncViewState = new DeviceSyncViewState()
  private context?: common.UIAbilityContext
  private engine?: DeviceSyncEngine
  private storage?: DeviceSyncStorage
  private owners?: KomaDeviceSyncOwners
  private foreground: boolean = false
  private openReviews: number = 0
  private timer: number = -1
  private deadline: number = 0
  private idleCheckDelay: number = IDLE_CHECK_MIN_MS
  private activeSync?: Promise<void>
  private manualSync?: Promise<void>
  private editingConnection: boolean = false
  private taskDone?: Promise<void>
  private changeGeneration: number = 0
  private syncedGeneration: number = -1
  private ownerGeneration: number = 0
  private syncedOwnerGeneration: number = -1
  private failures: number = 0
  private network?: connection.NetConnection
  private session?: ActiveReadingSync
  private pendingReading: Map<string, PendingReadingSync> = new Map()
  private blockedReading?: PendingReadingSync
  private recoveredOnForeground: boolean = false
  private libraryEdits: Promise<void> = Promise.resolve()
  private bookModeEdits: Promise<void> = Promise.resolve()
  private readonly writingBlockedReadings: Set<string> = new Set<string>()

  async restoreBackupCredentials(context: common.Context, data: WebDavBackupCredentials, undo: BackupUndo): Promise<void> {
    if (!data || typeof data !== 'object' || Array.isArray(data)) throw new Error('backup_content_invalid')
    if (data.active === undefined && data.pending === undefined) return
    const existing = this.context?.filesDir === context.filesDir ? this.storage : undefined
    const storage = existing ?? new DeviceSyncStorage(context.filesDir)
    await storage.prepare()
    try {
      await storage.restoreBackupCredentials(data.active, data.pending, undo)
    } finally {
      if (!existing) await storage.releaseCheckpointFile()
    }
  }

  /** Capture saved connection drafts without reading any remote data or
   * bringing device identity, cursors, or uncommitted edits into a backup. */
  async exportBackupCredentials(context: common.Context): Promise<WebDavBackupCredentials> {
    const existing = this.context?.filesDir === context.filesDir ? this.storage : undefined
    const storage = existing ?? new DeviceSyncStorage(context.filesDir)
    await storage.prepare()
    try {
      const state = storage.load()
      const active = state.active?.credential
      const pending = state.pendingConfiguration?.credential
      return {
        active: active === undefined ? undefined : await readSyncCredential(active),
        pending: pending === undefined || pending === active ? undefined : await readSyncCredential(pending),
      }
    } finally {
      if (existing === undefined) await storage.releaseCheckpointFile()
    }
  }

  /** @throws 同步恢复或初始化失败时向应用启动流程传播，不提前加载普通页面。 */
  async startup(context: common.UIAbilityContext, afterRecovery?: () => Promise<void>): Promise<void> {
    if (this.engine !== undefined) return
    this.context = context
    const storage = new DeviceSyncStorage(context.filesDir)
    const owners = new KomaDeviceSyncOwners(context, storage)
    // Keep optional metadata failure handling in recovery and refresh.
    await storage.prepare().catch((): void => {})
    await owners.recoverBeforeStartup()
    // This index only reads the recovered WebDAV file. Overlap it with
    // independent startup work. Restore still rechecks the file and needs
    // both the cloud journal and the live shelf to be ready.
    const projectionReady = owners.prepareProjectionLookup().catch((): void => {})
    await appHuaweiCloudSync.startup(context, owners, (): SyncGroup[] => this.view.selected.slice())
    await afterRecovery?.()
    await projectionReady
    await owners.restoreKeptShelfDetails().catch((): void => {})
    this.owners = owners
    this.storage = storage
    this.engine = new DeviceSyncEngine(storage, owners, new DeviceSyncShardCache(context.cacheDir))
    try {
      this.engine.upgradeFootprintSelection()
      this.refresh()
      this.view.ready = true
    } catch (_error) {
      // Optional sync metadata is isolated from normal shelf and Reader startup.
      this.engine = undefined
      this.owners = undefined
      this.setError('sync_local_state_invalid')
      return
    }
    connectDeviceSyncSignals((group: SyncGroup, capturedPageTurns: boolean): void => { this.changed(group, capturedPageTurns) })
    connectDeviceSyncSearchHistory((query?: string): void => { this.removeSharedSearch(query) })
    connectDeviceSyncRestore((catalogMerge: boolean): Promise<void> => this.beginRestore(catalogMerge),
      (committed: boolean, catalogMerge: boolean): Promise<void> => this.finishRestore(committed, catalogMerge))
    connectDeviceSyncProgress((progress: ReadingProgress): boolean => this.allowProgress(progress))
    connectDeviceSyncReadingCapture((rows: ReadingProgress[]): SyncReadingCapture[] => this.stagePositions(rows),
      (capture: SyncReadingPositionId): boolean => owners.readingAcknowledged(capture),
      (actions: SyncReadingSignal[]): SyncReadingActionCapture[] => this.stageReaderActions(actions),
      (capture: SyncCaptureId): boolean => owners.readingActionAcknowledged(capture),
      () => owners.readingActionScope(),
      (hasCaptures: () => boolean): Promise<void> | undefined => owners.prepareReadingReceipts(hasCaptures))
    connectDeviceSyncOwnerEdits((actions: SyncLibrarySignal[]): void => { this.recordLibrary(actions) },
      (action: SyncBookModeSignal): void => { this.recordBookMode(action) },
      (address: string): void => { this.removeSharedSubscription(address) },
      (): string | undefined => this.engine?.groupScope('shelf') ? this.engine.active()?.space : undefined)
  }

  onForeground(active: boolean): void {
    appHuaweiCloudSync.onForeground(active)
    const wasForeground = this.foreground
    this.foreground = active
    if (!active) {
      this.retainBlockedReading()
      this.cancelTimer()
      this.recoveredOnForeground = false
      if (wasForeground) this.flushReadingInBackground()
      return
    }
    if (this.network === undefined) {
      const network = connection.createNetConnection()
      this.network = network
      network.on('netAvailable', (): void => { this.schedule(2500) })
      network.register((_error: BusinessError): void => {})
    }
    this.recoverForeground()
    this.schedule(0)
  }

  private recoverForeground(): void {
    if (this.recoveredOnForeground || !this.foreground || this.openReviews > 0 || this.engine === undefined ||
      !this.view.enabled || this.view.busy) return
    this.recoveredOnForeground = true
    void this.task((): Promise<void> => this.needed().recoverOnForeground()).catch((): void => {})
  }

  attachPublisher(publish: (groups: SyncGroup[], readingComicIds?: string[], shelfEdits?: LibraryShelfSyncEdits) => void): void {
    const publishGroups = (groups: SyncGroup[], readingComicIds?: string[], shelfEdits?: LibraryShelfSyncEdits): void => {
      this.view.revision++
      if (groups.includes('search-history')) this.view.searchHistoryRevision++
      if (groups.includes('footprints')) this.view.footprintRevision++
      publish(groups, readingComicIds, shelfEdits)
    }
    this.owners?.publishWith(publishGroups)
    appHuaweiCloudSync.attachPublisher((groups: SyncGroup[], readingComicIds?: string[], shelfEdits?: LibraryShelfSyncEdits): void => {
      if (groups.length > 0) this.ownerGeneration++
      publishGroups(groups, readingComicIds, shelfEdits)
    })
  }

  private reviewItemsDirty: boolean = false

  refreshReviewItemsIfNeeded(): void {
    if (this.reviewItemsDirty) this.refresh()
  }

  private refresh(): void {
    const state = this.engine?.active()
    const configuration = this.engine?.configuration()
    this.view.connected = state !== undefined
    this.view.configured = configuration !== undefined
    this.view.awaitingFirstMerge = configuration !== undefined && state === undefined
    this.view.unresolvedCommit = this.engine?.hasUnresolvedCommit() ?? false
    this.view.selected = this.engine?.selection() ?? this.view.selected
    this.view.automatic = configuration?.automatic ?? false
    this.view.enabled = configuration !== undefined && configuration.enabled !== false
    this.view.requiresExplicitReview = state?.restoreReview === true && syncRequiresExplicitReview(state)
    this.view.needsReview = state?.groups.some((group: SyncGroupState): boolean =>
      group.id !== 'reading' && state.selected.includes(group.id) && (group.deferred?.length ?? 0) > 0) ?? false
    this.view.lastSuccess = state?.lastSuccess ?? 0
    this.view.shelfRemovals = state?.selected.includes('shelf') ? this.owners?.blockedShelfItems() ?? [] : []
    const retained = state?.selected.includes('reading') ? (this.storage?.load().blockedReadings ?? [])
      .filter((item: SyncBlockedReading): boolean => item.capture.space === state.space) : []
    const labelKeys = retained.map((item: SyncBlockedReading): string =>
      syncKey(['position', item.capture.source, item.capture.work, item.capture.chapterId]))
    const labels: Record<string, string> = labelKeys.length === 0 ? {} : this.owners?.readingLabels(labelKeys) ?? {}
    this.view.blockedReadings = retained.map((item: SyncBlockedReading): SyncBlockedReading =>
      ({ title: labels[syncKey(['position', item.capture.source, item.capture.work, item.capture.chapterId])] ?? item.title, capture: item.capture }))
    this.reviewItemsDirty = false
  }

  private needed(): DeviceSyncEngine {
    if (this.engine === undefined) throw new Error('sync_not_ready')
    return this.engine
  }

  private setError(message: string = '', group?: SyncGroup): void {
    this.view.error = message
    this.view.errorGroup = group
  }

  private async task<T>(action: () => Promise<T>, publishError: boolean = true, resumeRecovery: boolean = true): Promise<T> {
    if (this.view.busy) throw new Error('sync_already_running')
    let finish: () => void = (): void => {}
    this.taskDone = new Promise<void>((resolve: () => void): void => { finish = resolve })
    const stateGuard = this.engine?.stateGuard()
    this.view.busy = true
    // Draft requests share the task lock, while their errors belong to the form.
    if (publishError) this.setError()
    try {
      const result = await action()
      this.refresh()
      return result
    } catch (error) {
      let current = true
      try { stateGuard?.() } catch (_changed) { current = false }
      const group = error instanceof SyncGroupError ? error.group : undefined
      if (publishError && current && this.engine?.active()?.enabled !== false) {
        this.setError((error as Error).message, group)
      }
      if (current) DiagnosticLogger.exception('device-sync', group === undefined ? 'task-failed' : group + '-failed', error as Error)
      this.refresh()
      throw error as Error
    } finally {
      this.view.busy = false
      this.taskDone = undefined
      finish()
      if (resumeRecovery) this.recoverForeground()
    }
  }

  private async editConnection<T>(action: () => Promise<T>): Promise<T> {
    if (this.editingConnection) throw new Error('sync_already_running')
    this.editingConnection = true
    try {
      const result = await action()
      this.refresh()
      return result
    } catch (error) {
      DiagnosticLogger.exception('device-sync', 'connection-failed', error as Error)
      throw error as Error
    } finally { this.editingConnection = false }
  }

  test(draft: SyncConnectionDraft, selected: SyncGroup[]): Promise<boolean> {
    return this.editConnection(async (): Promise<boolean> => {
      const recovered = await this.needed().testConnection(draft, selected)
      return recovered
    })
  }

  cancelConnectionTest(): void { this.engine?.cancelConnectionTest() }

  saveConfiguration(draft: SyncConnectionDraft): Promise<void> {
    return this.editConnection(async (): Promise<void> => {
      const previous = this.needed().configuration()?.endpointIdentity
      await this.needed().saveConfiguration(draft)
      if (previous !== this.needed().configuration()?.endpointIdentity) {
        this.setError()
      }
    })
  }

  prepareSaved(selected: SyncGroup[]): Promise<SyncPreview> {
    return this.task(async (): Promise<SyncPreview> => {
      const engine = this.needed()
      const permit = engine.beginReview()
      const guard = engine.reviewRequestGuard(permit)
      if (this.view.connected && selected.includes('reading')) await this.recordPositions(guard)
      guard()
      return engine.prepareSaved(selected, permit)
    }, false, false)
  }

  recoverLastSync(): Promise<void> {
    return this.task(async (): Promise<void> => {
      await this.needed().recoverOnForeground()
      this.setError()
    })
  }

  draft(): Promise<SyncConnectionDraft | undefined> {
    return this.needed().connectionDraft()
  }

  prepare(draft: SyncConnectionDraft, selected: SyncGroup[], publishError: boolean = true): Promise<SyncPreview> {
    return this.task(async (): Promise<SyncPreview> => {
      if (selected.includes('reading')) await this.recordPositions()
      return this.needed().prepare(draft, selected)
    }, publishError)
  }

  confirm(token: string, choices: SyncMergeChoice[], publishError: boolean = true): Promise<void> {
    return this.task(async (): Promise<void> => {
      await this.needed().confirm(token, choices)
      this.setError()
    }, publishError).then((): void => { this.schedule(0) })
  }

  discard(token?: string): void {
    this.engine?.discardPreview(token)
  }

  holdAutomaticForReview(): () => void {
    // Keep an explicit review stable without interrupting an in-flight write.
    this.openReviews++
    this.cancelTimer()
    const releaseCloud = appHuaweiCloudSync.holdReview()
    let held = true
    return (): void => {
      if (!held) return
      held = false
      releaseCloud()
      this.openReviews--
      if (this.openReviews !== 0) return
      this.recoverForeground()
      this.schedule(0)
    }
  }

  waitForCurrentTransfer(): Promise<void> {
    // Transfer errors are reported separately from the requested settings action.
    return this.activeSync?.catch((): void => {}) ?? Promise.resolve()
  }

  previewChoices(token: string, choices: SyncMergeChoice[]): Promise<SyncPreview> {
    return this.needed().previewChoices(token, choices)
  }

  sync(allowIdle: boolean = false): Promise<void> {
    if (this.activeSync !== undefined) return this.activeSync
    if (this.view.busy) return Promise.reject(new Error('sync_already_running'))
    const generation = this.changeGeneration
    const ownerGeneration = this.ownerGeneration
    this.view.transferInFlight = true
    const active = this.task(async (): Promise<void> => {
      await this.owners?.recoverPendingLocalRollback?.()
      const pageVersions: SyncVersion[] = []
      await this.recordPositions(undefined, undefined, pageVersions)
      const engine = this.needed()
      const ownerUnchanged = (): boolean => this.ownerGeneration === ownerGeneration &&
        this.syncedOwnerGeneration === ownerGeneration
      if (allowIdle && pageVersions.length > 0) {
        hiTraceMeter.traceByValue('KomaDeviceSyncPageDeltaCapturedEdits', pageVersions.length)
        if (!ownerUnchanged()) hiTraceMeter.traceByValue('KomaDeviceSyncPageDeltaFallback:owner', 1)
      }
      await engine.syncNow(allowIdle && generation === this.syncedGeneration && ownerUnchanged(),
        allowIdle ? { versions: pageVersions, isCurrent: ownerUnchanged } : undefined)
      this.syncedGeneration = generation
      this.syncedOwnerGeneration = ownerGeneration
    }).finally((): void => {
      this.activeSync = undefined
      this.view.transferInFlight = false
    })
    this.activeSync = active
    return active
  }

  syncFromRefresh(): Promise<void> {
    const state = this.view
    // Pulling is an explicit request, even when automatic checks are off.
    if (!state.configured || !state.enabled || state.selected.length === 0 || state.requiresExplicitReview) {
      return Promise.resolve()
    }
    return this.syncManually()
  }

  syncManually(): Promise<void> {
    if (this.manualSync !== undefined) return this.manualSync
    this.manualSync = this.runManualSync().finally((): void => { this.manualSync = undefined })
    return this.manualSync
  }

  private async runManualSync(): Promise<void> {
    this.view.manualInProgress = true
    try {
      while (this.activeSync === undefined && this.taskDone !== undefined) await this.taskDone
      await this.sync()
      if (this.changeGeneration !== this.syncedGeneration || this.needed().lastRoundReadingPending === undefined ||
        this.needed().lastRoundWasPageDelta) await this.sync()
    } finally {
      this.view.manualInProgress = false
    }
  }

  disconnect(): Promise<void> {
    // Invalidate queued work immediately even if an earlier HTTP response has
    // not arrived. The engine keeps the old intent separate.
    return this.needed().disconnect().then((): void => {
      this.setError()
      this.refresh()
    })
  }

  setAutomatic(value: boolean): void {
    this.needed().setAutomatic(value)
    this.refresh()
    if (value) this.schedule(0)
    else this.cancelTimer()
  }

  setEnabled(value: boolean): void {
    this.needed().setEnabled(value)
    this.cancelTimer()
    this.refresh()
    this.recoveredOnForeground = false
    if (value) this.recoverForeground()
    if (value) this.schedule(3000)
  }

  setSelection(selected: SyncGroup[]): void {
    this.needed().setSelection(selected)
    this.cancelTimer()
    this.refresh()
    appHuaweiCloudSync.selectionChanged()
    if (this.activeSync === undefined) this.schedule(0)
    else void this.waitForCurrentTransfer().then((): void => { this.schedule(0) })
  }

  resolveShelfRemoval(item: SyncShelfRemoval, keep: boolean): Promise<void> {
    return this.task(async (): Promise<void> => {
      const engine = this.needed()
      const owners = this.owners
      const scope = engine.groupScope('shelf')
      if (owners === undefined || scope === '' || !owners.blockedShelfItems().some((row: SyncShelfRemoval): boolean => row.id === item.id)) return
      if (!keep) {
        await owners.acceptShelfRemoval(item)
        return
      }
      const label = owners.shelfWorkLabel(item.source, item.work)
      if (label === undefined) return
      if (scope !== engine.groupScope('shelf')) throw new Error('sync_connection_changed')
      engine.recordEdits('shelf', [{ key: syncKey(['book', item.source, item.work]), kind: 'set', value: JSON.stringify(label) }])
      await engine.syncNow()
    })
  }

  /** @throws 无法读取待发记录或暂存恢复前状态时，通知调用方停止恢复。 */
  async beginRestore(catalogMerge: boolean = false): Promise<void> {
    appHuaweiCloudSync.setRestoring(true)
    if (catalogMerge) {
      await this.engine?.beginRestore(true)
      return
    }
    const engine = this.engine
    const active = engine?.active()
    const context = this.context
    const owners = this.owners
    if (active !== undefined && context !== undefined && owners !== undefined) {
      const reader = appReaderSessionStore(context.filesDir)
      const guard = engine?.stateGuard() ?? (() => {})
      await reader.prepareDeviceSyncOutbox(guard)
      guard()
      if (!reader.flush()) throw new Error('reader_progress_save_failed')
      const positions = reader.pendingDeviceSyncPositions().filter((capture: SyncReadingCapture): boolean =>
        capture.space === active.space && !owners.readingAcknowledged(capture))
      const actions = reader.pendingDeviceSyncActions().filter((capture: SyncReadingActionCapture): boolean =>
        capture.space === active.space && !owners.readingActionAcknowledged(capture))
      if (positions.length > 0 || actions.length > 0) {
        await this.storage?.updateInBackground((state: SyncLocalDocument): boolean => {
          if (state.active?.space !== active.space) throw new Error('sync_connection_changed')
          const all = state.readingRestoreCandidates ?? []
          const previous = all.find((candidate: SyncReadingRestoreCandidate): boolean => candidate.space === active.space)
          const positionKeys = new Set(positions.map(deviceSyncCaptureKey))
          const actionIds = new Set(actions.map((capture: SyncReadingActionCapture): string => capture.id))
          const saved: SyncReadingRestoreCandidate = {
            space: active.space, positions: (previous?.positions ?? []).filter((old: SyncReadingCapture): boolean =>
              !positionKeys.has(deviceSyncCaptureKey(old))).concat(positions),
            actions: (previous?.actions ?? []).filter((old: SyncReadingActionCapture): boolean =>
              !actionIds.has(old.id)).concat(actions),
          }
          state.readingRestoreCandidates = all.filter((candidate: SyncReadingRestoreCandidate): boolean =>
            candidate.space !== active.space).concat(saved)
          return true
        }, guard)
      }
    }
    await engine?.beginRestore()
  }

  async finishRestore(committed: boolean, catalogMerge: boolean = false): Promise<void> {
    try {
      await this.engine?.finishRestore(committed)
    } finally {
      appHuaweiCloudSync.setRestoring(false)
    }
    // Refresh pending-item labels when the sync page next needs them.
    if (catalogMerge) this.reviewItemsDirty = true
    else this.refresh()
  }

  changed(group: SyncGroup, capturedPageTurns: boolean = false): void {
    // Local browsing must not wake either sync service or invalidate unrelated page deltas.
    if (group === 'footprints' && !this.view.selected.includes(group)) return
    appHuaweiCloudSync.changed(group)
    if (group !== 'reading' || !capturedPageTurns) this.ownerGeneration++
    if (this.view.selected.includes(group)) {
      this.changeGeneration++
      this.schedule(group === 'reading' ? 1500 : 5000)
    }
  }

  readerClosed(): void {
    this.session = undefined
    if (this.view.selected.includes('reading')) this.schedule(0)
  }

  readingContinuedAway(): void {
    this.retainBlockedReading()
    if (this.view.selected.includes('reading')) this.schedule(0)
  }

  historyOpened(): void { this.syncOnTabOpen() }

  footprintsOpened(): void {
    if (this.view.selected.includes('footprints')) this.syncOnTabOpen()
  }

  bookshelfOpened(): void {
    if (this.view.selected.includes('shelf') || this.view.selected.includes('reading')) this.syncOnTabOpen()
  }

  private syncOnTabOpen(): void {
    // A tab open requests a pull, so an in-flight pull already serves it.
    // Actual local changes still schedule independently via changed().
    if (this.activeSync === undefined) this.schedule(0)
  }

  async waitForReadingSync(request: SourceReaderSessionRequest, isCurrent?: () => boolean): Promise<SyncReadingWorkConflict | undefined> {
    if (!this.foreground || !this.automaticAllowed() || !this.view.selected.includes('reading')) return undefined
    const deadline = Date.now() + READING_RESUME_SYNC_BUDGET_MS
    let expired = false
    let timer = -1
    const guard = (): void => {
      if (expired || Date.now() >= deadline || isCurrent?.() === false) throw new Error('sync_reading_focus_expired')
    }
    const timeout = new Promise<SyncReadingWorkResult | undefined>((resolve): void => {
      timer = setTimeout((): void => { expired = true; resolve(undefined) }, READING_RESUME_SYNC_BUDGET_MS)
    })
    try {
      // The active transfer, local preparation, and focused request share one budget.
      const result = await Promise.race([this.syncReadingResumeWork(request, guard), timeout])
      if (!expired && isCurrent?.() !== false && result?.conflict !== undefined) {
        this.cancelTimer()
        return result.conflict
      }
    } catch (error) {
      if ((error as Error).message !== 'sync_reading_focus_expired') {
        DiagnosticLogger.exception('device-sync', 'reading-focus-failed', error as Error)
      }
    } finally {
      if (timer >= 0) clearTimeout(timer)
    }
    return undefined
  }

  /** @throws 无法核对本地记录或请求过期时交给续读入口处理。 */
  private async syncReadingResumeWork(request: SourceReaderSessionRequest,
    guard: () => void): Promise<SyncReadingWorkResult | undefined> {
    const waiting = this.activeSync
    if (waiting !== undefined) {
      try { await waiting } catch (_error) { /* The focused request can still succeed. */ }
    }
    guard()
    if (this.view.busy) return undefined
    await this.recordPositions(guard, { source: request.sourceId, work: request.mangaId })
    guard()
    const reader = this.context === undefined ? undefined : appReaderSessionStore(this.context.filesDir)
    const progress = reader?.getProgress(request.comicId)
    const chapterProgress = progress === undefined ? undefined : reader?.getChapterProgress(request.comicId, progress.chapterId)
    const position = progress === undefined ? undefined :
      syncReadingPosition(progress.pageIndex, progress.totalPages, progress.updatedAt) ??
      (chapterProgress === undefined ? undefined : syncReadingPosition(chapterProgress.pageIndex, chapterProgress.totalPages,
        Math.max(progress.updatedAt, chapterProgress.updatedAt)))
    let saved: SyncReadingWorkProgress | undefined
    if (progress !== undefined) {
      const recentDate = Math.max(progress.updatedAt, position?.date ?? 0)
      const recent = syncReadingRecent(request.sourceId, progress.chapterId, recentDate, request.title,
        request.sourceName ?? request.sourceId, request.chapterTitles?.[request.chapterIds.indexOf(progress.chapterId)] ?? '',
        position?.page, request.mangaUrl)
      saved = { recent, position, chapter: progress.chapterId, page: position?.page ?? 0,
        total: position?.total ?? 0, date: position?.date ?? recent.date }
    }
    return this.needed().syncReadingWork(request.sourceId, request.mangaId, saved, guard)
  }

  async resolveReadingResumeConflict(conflict: SyncReadingWorkConflict, useRemote: boolean): Promise<void> {
    await Promise.all([this.waitForCurrentTransfer(), appHuaweiCloudSync.waitForIdle()])
    while (this.view.busy && this.taskDone !== undefined) {
      try { await this.taskDone } catch (_error) { break }
    }
    await this.task(async (): Promise<void> => {
      const engine = this.needed()
      await engine.resolveReadingWork(conflict, useRemote, engine.requestGuard())
    }, false, false)
    this.schedule(0)
  }

  private automaticAllowed(): boolean {
    return this.openReviews === 0 && this.view.configured && this.view.enabled && this.view.automatic &&
      !this.view.requiresExplicitReview && this.view.selected.length > 0
  }

  private cancelTimer(): void {
    if (this.timer >= 0) clearTimeout(this.timer)
    this.timer = -1
    this.deadline = 0
  }

  private flushReadingInBackground(): void {
    const context = this.context
    if (context === undefined || !this.automaticAllowed() || !this.view.selected.includes('reading')) return
    const reader = appReaderSessionStore(context.filesDir)
    if (!reader.flush()) return
    // An active transfer already needs the delay. Only inspect the durable
    // outbox if the sync journal alone cannot settle the suspend decision.
    if (this.activeSync === undefined) {
      if (this.view.busy) return
      const connection = this.engine?.active()
      if (connection === undefined) return
      const pending = connection.groups.some((group: SyncGroupState): boolean =>
        group.id === 'reading' && group.pending.length > 0)
      try {
        if (!pending && !reader.hasPendingDeviceSyncReading(connection.space,
          (row: SyncReadingPositionId): boolean => this.owners?.readingAcknowledged(row) === true,
          (row: SyncCaptureId): boolean => this.owners?.readingActionAcknowledged(row) === true)) return
      } catch (error) {
        DiagnosticLogger.exception('device-sync', 'background-reading-check-failed', error as Error)
        return
      }
    }
    try {
      let id = -1
      const finish = (): void => {
        if (id < 0) return
        const request = id
        id = -1
        try { backgroundTaskManager.cancelSuspendDelay(request) } catch (_error) {}
      }
      id = backgroundTaskManager.requestSuspendDelay('Koma', finish).requestId
      void this.sync().catch((): void => {}).finally(finish)
    } catch (_error) {
      // The reader document already owns the outbox if the OS denies extra time.
    }
  }

  private schedule(delay: number, reason: SyncScheduleReason = 'activity'): void {
    if (!this.foreground || !this.automaticAllowed()) return
    if (reason === 'activity') this.idleCheckDelay = IDLE_CHECK_MIN_MS
    const deadline = Date.now() + delay
    if (this.timer >= 0 && this.deadline <= deadline) return
    this.cancelTimer()
    this.deadline = deadline
    this.timer = setTimeout((): void => {
      this.timer = -1
      this.deadline = 0
      if (!this.foreground || !this.automaticAllowed()) return
      if (this.view.busy) {
        this.schedule(1500, reason)
        return
      }
      const lastApplied = this.view.lastSuccess
      void this.sync(true).then((): void => {
        this.failures = 0
        // Local changes and user entry points still pull promptly. An unchanged
        // idle probe should spend less time on the remote directory next time.
        this.idleCheckDelay = reason === 'idle' && this.view.lastSuccess === lastApplied ?
          Math.min(IDLE_CHECK_MAX_MS, this.idleCheckDelay * 2) : IDLE_CHECK_MIN_MS
        this.schedule(this.idleCheckDelay, 'idle')
      }).catch((): void => {
        this.failures++
        this.schedule(Math.min(IDLE_CHECK_MAX_MS, IDLE_CHECK_MIN_MS * this.failures), 'retry')
      })
    }, delay)
  }

  // Prepare local state only. Never wait for the network here, and don't
  // replace the active reading session until the open is still current.
  prepareReadingChapter(source: string, work: string, chapter: string): Promise<void> | undefined {
    const engine = this.engine
    if (engine === undefined || komaCloudReadingVerificationWork() !== '' ||
      !syncReadingIdentity(source, work, chapter) || engine.readingScope() === '') return undefined
    const group = engine.active()?.groups.find((item: SyncGroupState): boolean => item.id === 'reading')
    const prepare = prepareSyncFacts(group, new DeviceSyncSliceBudget((): void => {}))
    return prepare?.catch((error: Error): void => {
      // Keep the original checkpoint and its ordinary observation retry.
      // A failed prefetch is never proof that there is no peer reset.
      DiagnosticLogger.exception('device-sync', 'reading-observation-prepare', error)
    })
  }

  beginReadingChapter(request: SourceReaderSessionRequest): void {
    // The cloud reading acceptance must prove transport without staging the same
    // test progress for the user's existing WebDAV connection.
    if (komaCloudReadingVerificationWork() !== '') return
    if (this.session?.comicId === request.comicId && this.session.chapter === request.chapterId &&
      this.session.scope === this.engine?.readingScope()) return
    this.retainBlockedReading()
    this.session = undefined
    const scope = this.engine?.readingScope() ?? ''
    if (scope === '' || !syncReadingIdentity(request.sourceId, request.mangaId, request.chapterId)) return
    const suffix = [request.sourceId, request.mangaId, request.chapterId]
    const positionKey = syncKey(['position'].concat(suffix))
    const recentKey = syncKey(['recent', request.sourceId, request.mangaId])
    const readKey = syncKey(['read'].concat(suffix))
    const engine = this.needed()
    const previous = this.context === undefined ? undefined : appReaderSessionStore(this.context.filesDir).getProgress(request.comicId)
    this.session = { comicId: request.comicId, scope, source: request.sourceId, work: request.mangaId, chapter: request.chapterId,
      title: request.title, sourceName: request.sourceName ?? getInstalledSourcePackage(request.sourceId)?.name ?? request.sourceId,
      chapterTitle: request.chapterTitles?.[request.chapterIds.indexOf(request.chapterId)] ?? '', workUrl: request.mangaUrl,
      positionKey, recentKey, readKey,
      positionSeen: engine.observed('reading', positionKey), recentSeen: engine.observed('reading', recentKey),
      recentCleared: engine.cleared('reading', recentKey),
      readSeen: engine.observed('reading', readKey), lastPage: previous?.chapterId === request.chapterId ? previous.pageIndex : -1,
      lastComplete: previous?.chapterId === request.chapterId && previous.completed }
  }

  openReading(request: SourceReaderSessionRequest, recordProgress: boolean = true): 'ready' | 'missing' {
    this.retainBlockedReading()
    this.session = undefined
    // Missing sources have the same recovery path for local and received history.
    if (getInstalledSourcePackage(request.sourceId)?.enabled !== true) return 'missing'
    if (recordProgress) this.beginReadingChapter(request)
    return 'ready'
  }

  receivedReading(comicId: string, chapterId: string): boolean {
    return this.owners?.receivedReading(comicId, chapterId) ?? false
  }

  private allowProgress(progress: ReadingProgress): boolean {
    const session = this.session
    if (session === undefined || this.engine?.readingScope() !== session.scope ||
      session.comicId !== progress.comicId || session.chapter !== progress.chapterId) return true
    return this.engine?.hasUnseenBarrier('reading', session.positionKey, session.positionSeen) !== true &&
      this.engine?.hasUnseenBarrier('reading', session.recentKey, session.recentSeen, session.recentCleared) !== true
  }

  observeReading(progress: ReadingProgress): void {
    const session = this.session
    if (session === undefined || this.engine?.readingScope() !== session.scope || session.comicId !== progress.comicId || session.chapter !== progress.chapterId ||
      syncReadingPosition(progress.pageIndex, progress.totalPages) === undefined ||
      (session.lastPage === progress.pageIndex && session.lastComplete === progress.completed)) return
    const reader = this.context === undefined ? undefined : appReaderSessionStore(this.context.filesDir)
    let observedActions: string[] = []
    try {
      if (reader !== undefined) observedActions = reader.observedDeviceSyncActions(session.source, session.work, session.chapter)
    } catch (_error) {
      // The store logged the failed read. Don't invent an empty observation
      // or suppress a retry when the reader reports this same page again.
      return
    }
    const pending: PendingReadingSync = { session, progress, id: util.generateRandomUUID(), observedActions }
    if (this.allowProgress(progress)) this.pendingReading.set(session.positionKey, pending)
    else this.blockedReading = pending
    session.lastPage = progress.pageIndex
    session.lastComplete = progress.completed
  }

  retainBlockedReading(): void {
    const blocked = this.blockedReading
    const engine = this.engine
    const active = engine?.active()
    const storage = this.storage
    if (blocked === undefined || engine === undefined || active === undefined || storage === undefined ||
      engine.readingScope() !== blocked.session.scope || this.writingBlockedReadings.has(blocked.id)) return
    const session = blocked.session
    const progress = blocked.progress
    const capture: SyncReadingCapture = { id: blocked.id, space: active.space, source: session.source, work: session.work,
      comicId: session.comicId, chapterId: session.chapter, page: progress.pageIndex, total: progress.totalPages,
      complete: progress.completed, date: progress.updatedAt, recent: syncReadingRecent(session.source, session.chapter, progress.updatedAt, session.title,
        session.sourceName, session.chapterTitle, progress.pageIndex, session.workUrl),
      observedActions: blocked.observedActions, positionSeen: session.positionSeen, recentSeen: session.recentSeen,
      recentCleared: session.recentCleared, readSeen: session.readSeen }
    this.writingBlockedReadings.add(blocked.id)
    void storage.updateInBackground((state: SyncLocalDocument): boolean => {
        if (state.active?.space !== active.space) return false
        const key = deviceSyncCaptureKey(capture)
        state.blockedReadings = (state.blockedReadings ?? []).filter((item: SyncBlockedReading): boolean =>
          deviceSyncCaptureKey(item.capture) !== key).concat({ title: session.title, capture })
        return true
      }, engine.stateGuard()).then((): void => {
      if (engine.active()?.space !== active.space) return
      if (this.blockedReading === blocked) this.blockedReading = undefined
      this.view.blockedReadings = (storage.load().blockedReadings ?? []).filter((item: SyncBlockedReading): boolean =>
        item.capture.space === active.space)
    }).catch((): void => {
      this.setError('sync_local_recovery_required')
    }).finally((): void => {
      this.writingBlockedReadings.delete(blocked.id)
    })
  }

  recoverBlockedReading(item: SyncBlockedReading): Promise<void> {
    return this.task(async (): Promise<void> => {
      const capture = item.capture
      const engine = this.needed()
      const owners = this.owners
      const scope = engine.readingScope()
      if (owners === undefined || scope === '' || capture.space !== engine.active()?.space) throw new Error('sync_connection_changed')
      const guard = engine.requestGuard()
      const position = syncReadingPosition(capture.page, capture.total, capture.date)
      if (position === undefined || !syncReadingIdentity(capture.source, capture.work, capture.chapterId)) {
        throw new Error('sync_unsupported_value')
      }
      const recent = owners.localReadingRecent(capture)
      const positionKey = syncKey(['position', capture.source, capture.work, capture.chapterId])
      const recentKey = syncKey(['recent', capture.source, capture.work])
      await engine.assertReadingUnprotected([positionKey, recentKey])
      guard()
      if (scope !== engine.readingScope()) throw new Error('sync_connection_changed')
      const receiptKey = deviceSyncCaptureKey(capture)
      const version = engine.recordEdits('reading', [
        { key: positionKey, kind: 'set', value: JSON.stringify(position) },
        { key: recentKey, kind: 'set', value: JSON.stringify(recent) },
      ], { key: receiptKey, id: capture.id }) ?? this.storage?.load().readingReceipts?.find(item =>
        item.key === receiptKey && item.id === capture.id)?.version
      await engine.syncNow()
      if (engine.readingWritePending(version)) throw new Error('sync_reading_proof_pending')
      await this.storage?.updateInBackground((state: SyncLocalDocument): boolean => {
        const remaining = state.blockedReadings?.filter((row: SyncBlockedReading): boolean => row.capture.id !== capture.id)
        if (remaining?.length === state.blockedReadings?.length) return false
        state.blockedReadings = remaining
        return true
      }, guard)
    })
  }

  private stagePositions(rows: ReadingProgress[]): SyncReadingCapture[] {
    const active = this.engine?.active()
    const scope = this.engine?.readingScope()
    if (active === undefined || scope === '') return []
    const captures: SyncReadingCapture[] = []
    this.pendingReading.forEach((pending: PendingReadingSync, key: string): void => {
      const session = pending.session
      if (session.scope !== scope) {
        this.pendingReading.delete(key)
        return
      }
      const progress = rows.find((row: ReadingProgress): boolean => row.comicId === session.comicId &&
        row.chapterId === session.chapter && row.pageIndex === pending.progress.pageIndex && row.totalPages === pending.progress.totalPages)
      if (progress === undefined) return
      const capture: SyncReadingCapture = { id: pending.id, space: active.space, source: session.source, work: session.work,
        comicId: session.comicId, chapterId: session.chapter, page: progress.pageIndex, total: progress.totalPages,
        complete: progress.completed, date: progress.updatedAt, recent: syncReadingRecent(session.source, session.chapter, progress.updatedAt, session.title,
          session.sourceName, session.chapterTitle, progress.pageIndex, session.workUrl), observedActions: pending.observedActions,
        positionSeen: session.positionSeen, recentSeen: session.recentSeen, recentCleared: session.recentCleared, readSeen: session.readSeen }
      if (this.owners?.readingAcknowledged(capture) === true) this.pendingReading.delete(key)
      else captures.push(capture)
    })
    return captures
  }

  validateReadingPages(comicId: string, chapterId: string, totalPages: number): boolean {
    if (this.context === undefined || this.owners?.receivedReadingPosition(comicId, chapterId) !== true) return true
    const progress = appReaderSessionStore(this.context.filesDir).getChapterProgress(comicId, chapterId)
    return progress === undefined || progress.totalPages === totalPages
  }

  /** @throws 待发记录不完整或同步空间改变时放弃本次提交。 */
  private async recordPositions(reviewGuard?: () => void, focus?: SyncReadingSource, pageVersions?: SyncVersion[]): Promise<void> {
    const context = this.context
    const owners = this.owners
    const engine = this.engine
    const scope = engine?.readingScope() ?? ''
    if (context === undefined || owners === undefined || engine === undefined || engine.active()?.enabled === false || scope === '' ||
      (engine.active()?.restoreReview === true && syncRequiresExplicitReview(engine.active()))) return
    const serviceGuard = engine.requestGuard()
    const guard = (): void => {
      serviceGuard()
      reviewGuard?.()
      if (engine.readingScope() !== scope) throw new Error('sync_connection_changed')
    }
    const reader = appReaderSessionStore(context.filesDir)
    const scoped = await reader.prepareDeviceSyncOutbox(guard, focus)
    guard()
    if (!(await reader.flushAsync())) throw new Error('sync_local_reading_save_failed')
    guard()
    const allActions = scoped?.actions() ?? reader.pendingDeviceSyncActions()
    const actions = focus === undefined ? allActions : allActions.filter((capture: SyncReadingActionCapture): boolean =>
      capture.source === focus.source && capture.work === focus.work)
    await this.recordReaderActions(actions, scope, guard)
    guard()
    const pending = scoped?.positions() ?? reader.pendingDeviceSyncPositions()
    // Index the fixed outbox only when several positions can use it. An ID
    // can occur more than once in restored records. Preserve outbox order and
    // recheck the current receipts after each asynchronous position commit.
    const byId = new Map<string, number[]>()
    const observedActions = (capture: SyncReadingCapture): SyncReadingActionCapture[] => {
      if (capture.observedActions.length === 0 || actions.length === 0) return []
      const ids = new Set<string>(capture.observedActions)
      if (pending.length === 1 || ids.size * 2 >= actions.length) {
        return actions.filter((action: SyncReadingActionCapture): boolean => action.space === capture.space && ids.has(action.id))
      }
      if (byId.size === 0) {
        actions.forEach((action: SyncReadingActionCapture, index: number): void => {
          const indexes = byId.get(action.id)
          if (indexes === undefined) byId.set(action.id, [index])
          else indexes.push(index)
        })
      }
      const matches: number[] = []
      for (const id of ids) {
        const indexes = byId.get(id)
        if (indexes === undefined) continue
        for (const index of indexes) {
          if (actions[index].space === capture.space) matches.push(index)
        }
      }
      return matches.sort((a: number, b: number): number => a - b).map((index: number) => actions[index])
    }
    const positionSeenAfterLocalActions = (observed: SyncReadingActionCapture[], key: string, seen: SyncVersion[]): SyncVersion[] => {
      const versions: SyncVersion[] = []
      observed.forEach((action: SyncReadingActionCapture): void => {
        if (action.edits.some((edit: SyncCapturedReadingEdit): boolean => edit.key === key)) {
          const version = owners.readingActionReceipt(action)?.version
          if (version !== undefined) versions.push(version)
        }
      })
      return mergeSyncVectors(seen, versions)
    }
    for (const capture of pending) {
      if (focus !== undefined && (capture.source !== focus.source || capture.work !== focus.work)) continue
      if (capture.space !== engine.active()?.space || owners.readingAcknowledged(capture)) continue
      const suffix = [capture.source, capture.work, capture.chapterId]
      const positionKey = syncKey(['position'].concat(suffix))
      const recentKey = syncKey(['recent', capture.source, capture.work])
      const readKey = syncKey(['read'].concat(suffix))
      const position = syncReadingPosition(capture.page, capture.total, capture.date)
      if (position === undefined || !syncReadingIdentity(capture.source, capture.work, capture.chapterId)) {
        // A legacy capture that cannot form a valid wire record will not become
        // sendable on retry. Retire that capture only and leave reading data intact.
        await engine.recordReadingEdits([], { key: deviceSyncCaptureKey(capture), id: capture.id }, guard)
        continue
      }
      const recent = owners.localReadingRecent(capture)
      const saved = reader.getProgress(capture.comicId)
      const edits: DeviceSyncLocalEdit[] = []
      const observed = observedActions(capture)
      const positionSeen = positionSeenAfterLocalActions(observed, positionKey, capture.positionSeen)
      const recentSeen = positionSeenAfterLocalActions(observed, recentKey, capture.recentSeen)
      const readSeen = positionSeenAfterLocalActions(observed, readKey, capture.readSeen)
      if (!engine.hasUnseenBarrier('reading', positionKey, positionSeen)) {
        edits.push({ key: positionKey, kind: 'set', value: JSON.stringify(position), observed: positionSeen })
      }
      if (saved?.chapterId === capture.chapterId &&
        !owners.readingHistoryAcknowledged?.(capture) &&
        !engine.hasUnseenBarrier('reading', recentKey, recentSeen, capture.recentCleared)) {
        edits.push({ key: recentKey, kind: 'set', value: JSON.stringify(recent), observed: recentSeen })
      }
      if (capture.complete && !engine.hasUnseenBarrier('reading', readKey, readSeen)) {
        edits.push({ key: readKey, kind: 'set', value: 'true', observed: readSeen })
      }
      const key = deviceSyncCaptureKey(capture)
      const version = await engine.recordReadingEdits(edits, { key, id: capture.id }, guard)
      if (version !== undefined) pageVersions?.push(version)
      const session = this.session
      if (version !== undefined && session?.chapter === capture.chapterId && session.comicId === capture.comicId && session.scope === scope) {
        if (edits.some((edit: DeviceSyncLocalEdit): boolean => edit.key === positionKey)) session.positionSeen = mergeSyncVectors(session.positionSeen, [version])
        if (edits.some((edit: DeviceSyncLocalEdit): boolean => edit.key === recentKey)) session.recentSeen = mergeSyncVectors(session.recentSeen, [version])
        if (edits.some((edit: DeviceSyncLocalEdit): boolean => edit.key === readKey)) session.readSeen = mergeSyncVectors(session.readSeen, [version])
      }
    }
  }

  private stageReaderActions(actions: SyncReadingSignal[]): SyncReadingActionCapture[] {
    if (komaCloudReadingVerificationWork() !== '') return []
    const engine = this.engine
    const active = engine?.active()
    if (actions.length === 0 || engine === undefined || active === undefined || engine.readingScope() === '') return []
    const captured: SyncReadingActionCapture[] = []
    const requested = new Set<string>()
    for (const action of actions) {
      if (action.identity === undefined) requested.add(action.comicId)
    }
    const ids = Array.from(requested)
    const single = ids.length === 1 ? this.owners?.sourceIdentity(ids[0]) : undefined
    const sources = ids.length > 1 ? this.owners?.sourceIdentities(ids) : undefined
    const observed = actions.length < 8 ? (key: string): SyncVersion[] => engine.observed('reading', key) :
      engine.batchObservations('reading')
    for (const action of actions) {
      const identity = action.identity ?? (sources === undefined ? single : sources.get(action.comicId))
      if (identity === undefined || !syncReadingIdentity(identity.source, identity.work, action.chapterId || undefined)) continue
      const source = identity.source
      const work = identity.work
      const edits: SyncCapturedReadingEdit[] = []
      const append = (key: string, kind: SyncEditKind, value: string): void => {
        edits.push({ key, kind, value, observed: observed(key) })
      }
      if (action.kind === 'remove-history' || action.kind === 'clear-history') {
        const key = syncKey(['recent', source, work])
        const seen = observed(key)
        if (seen.length > 0) {
          edits.push({ key, kind: action.kind === 'clear-history' ? 'clear-observed' : 'delete', value: '', observed: seen })
        }
      } else if (action.chapterId !== '') {
        const suffix = [source, work, action.chapterId]
        if (action.kind === 'bookmark' || action.kind === 'unbookmark') {
          append(syncKey(['bookmark'].concat(suffix)), action.kind === 'bookmark' ? 'set' : 'delete',
            action.kind === 'bookmark' ? 'true' : '')
        } else if (action.kind === 'read') {
          append(syncKey(['read'].concat(suffix)), 'set', 'true')
        } else {
          append(syncKey(['read'].concat(suffix)), 'reset', 'false')
          // Marking unread rewinds to page one. Explicit erasure must leave
          // no position for the detail button to resume on another device.
          append(syncKey(['position'].concat(suffix)), action.kind === 'erase-progress' ? 'delete' : 'reset', '')
        }
      }
      if (edits.length > 0) captured.push({ id: util.generateRandomUUID(), space: active.space, source, work,
        chapterId: action.chapterId, edits })
    }
    return captured
  }

  private async recordReaderActions(actions: SyncReadingActionCapture[], scope: string,
    guard: () => void = (): void => {}): Promise<void> {
    const engine = this.engine
    const owners = this.owners
    if (engine === undefined || owners === undefined || actions.length === 0) return
    const earlier = new Map<string, SyncVersion[]>()
    // A retained queue can consist entirely of acknowledged actions. Then
    // there is no write to yield on, but later edits still need these clocks.
    const budget = new DeviceSyncSliceBudget(guard)
    let scanned = 0
    for (const capture of actions) {
      if (++scanned % 32 === 0) {
        const pause = budget.yieldIfNeeded()
        if (pause !== undefined) {
          await pause
          if (engine.readingScope() !== scope) return
        }
      }
      if (capture.space !== engine.active()?.space) continue
      let receipt = owners.readingActionReceipt(capture)
      if (receipt === undefined) {
        guard()
        if (engine.readingScope() !== scope) return
        const edits = capture.edits.map((edit: SyncCapturedReadingEdit): DeviceSyncLocalEdit => {
          let value = edit.value
          let kind = edit.kind
          if (kind === 'reset' && value === '') {
            const known = engine.knownReadingValue(edit.key)
            if (known === undefined) kind = 'delete'
            else {
              const reset = JSON.parse(known) as SyncPositionValue
              reset.page = 0
              value = JSON.stringify(reset)
            }
          }
          return { key: edit.key, kind, value, observed: mergeSyncVectors(edit.observed, earlier.get(edit.key) ?? []) }
        })
        await engine.recordReadingEdits(edits, { key: deviceSyncActionCaptureKey(capture), id: capture.id }, guard)
        receipt = owners.readingActionReceipt(capture)
      }
      const version = receipt?.version
      if (version !== undefined) {
        capture.edits.forEach((edit: SyncCapturedReadingEdit): void => {
          const prior = earlier.get(edit.key)
          earlier.set(edit.key, prior === undefined ? [version] : mergeSyncVectors(prior, [version]))
        })
      }
    }
  }

  private recordLibrary(actions: SyncLibrarySignal[]): void {
    const scope = this.engine?.groupScope('shelf') ?? ''
    if (actions.length === 0) return
    this.libraryEdits = this.libraryEdits.then(async (): Promise<void> => {
      if (actions.some((action: SyncLibrarySignal): boolean => action.kind === 'add-book')) {
        await this.owners?.restoreKeptShelfDetails()
      }
      if (scope !== '') await this.applyLibraryActions(actions, scope)
    })
      .catch((error: Error): void => { this.setError(error.message) })
  }

  private async applyLibraryActions(actions: SyncLibrarySignal[], scope: string): Promise<void> {
    const owners = this.owners
    const engine = this.engine
    if (owners === undefined || engine === undefined || scope !== engine.groupScope('shelf')) return
    const output: DeviceSyncLocalEdit[] = []
    const pending = new Set<string>()
    const add = (key: string, kind: SyncEditKind, value: string): void => {
      if (pending.has(key)) return
      pending.add(key)
      output.push({ key, kind, value })
    }
    for (const action of actions) {
      if (action.kind === 'remove-category' || action.kind === 'category-privacy') {
        const categories = new Set<string>(owners.sharedCategories(action.category ?? ''))
        if (action.kind === 'category-privacy') {
          for (const category of categories) {
            add(syncKey(['category-privacy', category]), 'set', JSON.stringify(action.isPrivate === true))
          }
          continue
        }
        for (const category of categories) {
          const key = syncKey(['category', category])
          if (engine.observed('shelf', key).length > 0) add(key, 'delete', '')
          const privacy = syncKey(['category-privacy', category])
          if (engine.observed('shelf', privacy).length > 0) add(privacy, 'delete', '')
        }
        engine.knownGroupKeys('shelf').forEach((item: string): void => {
          const parts = syncKeyParts(item)
          if (parts[0] === 'member' && categories.has(parts[3])) add(item, 'delete', '')
        })
        continue
      }
      const source = action.source ?? ''
      const work = action.work ?? ''
      if (!syncShelfIdentity(source, work)) continue
      if (action.kind === 'remove-book') {
        const key = syncKey(['book', source, work])
        if (engine.observed('shelf', key).length > 0) add(key, 'delete', '')
        engine.knownGroupKeys('shelf').forEach((item: string): void => {
          const parts = syncKeyParts(item)
          if (parts[0] === 'member' && parts[1] === source && parts[2] === work) add(item, 'delete', '')
        })
      } else if (action.kind === 'add-book') {
        const label = owners.shelfWorkLabel(source, work)
        if (label !== undefined) {
          const key = syncKey(['book', source, work])
          add(key, 'set', JSON.stringify(label))
          if (engine.hasShelfMove(key)) {
            const categories = owners.shelfMemberships(source, work)
            engine.knownGroupKeys('shelf').forEach((item: string): void => {
              const parts = syncKeyParts(item)
              if (parts[0] === 'member' && parts[1] === source && parts[2] === work && !categories.includes(parts[3])) {
                add(item, 'delete', '')
              }
            })
          }
        }
      } else {
        if (action.kind === 'remove-member') {
          for (const category of owners.sharedCategories(action.category ?? '')) {
            const key = syncKey(['member', source, work, category])
            if (engine.observed('shelf', key).length > 0) add(key, 'delete', '')
          }
        } else if (owners.shelfWorkLabel(source, work) !== undefined) {
          const category = owners.sharedCategory(action.category ?? '')
          if (category !== undefined) add(syncKey(['member', source, work, category]), 'set', 'true')
        }
      }
    }
    if (scope !== engine.groupScope('shelf')) return
    engine.recordEdits('shelf', output)
    this.changed('shelf')
  }

  private recordBookMode(action: SyncBookModeSignal): void {
    const scope = this.engine?.groupScope('reader-settings') ?? ''
    if (scope === '') return
    this.bookModeEdits = this.bookModeEdits.then((): Promise<void> => this.applyBookMode(action, scope))
      .catch((error: Error): void => { this.setError(error.message) })
  }

  private async applyBookMode(action: SyncBookModeSignal, scope: string): Promise<void> {
    const engine = this.engine
    const owners = this.owners
    if (owners === undefined || engine === undefined || scope !== engine.groupScope('reader-settings')) return
    const identity = owners.sourceIdentity(action.comicId)
    if (identity === undefined) return
    const key = syncKey(['book-mode', identity.source, identity.work])
    if (action.mode === undefined || action.direction === undefined) {
      if (engine.observed('reader-settings', key).length > 0) {
        engine.recordEdits('reader-settings', [{ key, kind: 'delete', value: '' }])
      }
    } else {
      const value: SyncReaderMode = { mode: action.mode, direction: action.direction }
      if (scope === engine.groupScope('reader-settings')) {
        engine.recordEdits('reader-settings', [{ key, kind: 'set', value: JSON.stringify(value) }])
      }
    }
    this.changed('reader-settings')
  }

  private removeSharedSubscription(address: string): void {
    const engine = this.engine
    if (engine === undefined || engine.groupScope('source-subscriptions') === '') return
    const key = syncCatalogRecordKey(subscriptionIdentity(address))
    const known = engine.knownGroupKeys('source-subscriptions').filter((item: string): boolean =>
      syncBusinessKey('source-subscriptions', item) === key)
    try {
      engine.recordEdits('source-subscriptions', known.map((item: string): DeviceSyncLocalEdit =>
        ({ key: item, kind: 'delete', value: '' })))
      this.changed('source-subscriptions')
    } catch (error) { this.setError((error as Error).message) }
  }

  private removeSharedSearch(query?: string): void {
    const engine = this.engine
    if (engine === undefined || engine.groupScope('search-history') === '') return
    const term = query === undefined ? undefined : syncSearchIdentity(query)
    const keys = engine.knownGroupKeys('search-history').filter((key: string): boolean =>
      term === undefined || syncKeyParts(key)[1] === term)
    const kind: SyncEditKind = term === undefined ? 'clear-observed' : 'delete'
    try {
      engine.recordEdits('search-history', keys.map((key: string): DeviceSyncLocalEdit => ({ key, kind, value: '' })))
      this.changed('search-history')
    } catch (error) { this.setError((error as Error).message) }
  }

}

export const appDeviceSync: DeviceSyncRuntime = new DeviceSyncRuntime()
