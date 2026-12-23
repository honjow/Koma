import { appDeviceSync } from '../deviceSync/DeviceSyncRuntime'
import { appHuaweiCloudSync } from '../deviceSync/HuaweiCloudSync'
import { appMembership } from '../membership/MembershipService'
import { synchronizeBackgroundMaintenance } from '../model/BackgroundMaintenance'
import { claimLiveArchiveStorage } from '../model/ArchiveMigrationOwnership'
import { scheduleBackgroundArchiveMigration } from '../model/BackgroundArchiveMigrationSchedule'
import { ChapterListPreferencesStore } from '../model/ChapterListPreferencesStore'
import { appSourceBrowseDestinationPreferences } from '../model/SourceBrowseDestinationPreferences'
import { sourceBrowseLayoutRecords, synopsisRecords, trackerMappingRecords, readerGlobalRecords,
  readerModeRecords, readerBannerRecords, catalogFilterRecords } from '../model/MigratedPreferenceRecords'
import { deviceInfo } from '@kit.BasicServicesKit'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { DiagnosticsSettings } from '../diagnostics/DiagnosticsSettings'
import { AppearancePreferencesStore } from '../model/AppearancePreferencesStore'
import { mangaDetailReadPlacement } from '../model/MangaDetailReadPosition'
import { mangaDetailEntryPerformance } from '../navigation/MangaDetailEntryPerformance'
import { IncognitoPreferencesStore } from '../model/IncognitoPreferencesStore'
import { LibraryFilterStore } from '../model/LibraryFilterStore'
import { restoreReaderRemoteImageCache } from '../model/ReaderPageSourceAdapter'
import { UIAbility, Want, AbilityConstant, Configuration, bundleManager } from '@kit.AbilityKit'
import { appReaderContinuation } from '../continuation/ReaderContinuationService'
import { ContinuationPreferencesStore } from '../model/ContinuationPreferencesStore'
import { captureReaderLabWant, updateReaderLabForeground } from '@reader-kit/ui'
import { KeyboardAvoidMode, window } from '@kit.ArkUI'
import {
  KOMA_LAUNCH_ROUTE_DOWNLOADS,
  KOMA_LAUNCH_ROUTE_LIBRARY_UPDATES,
  KOMA_LAUNCH_ROUTE_LIBRARY_UPDATE_RESULTS,
  KOMA_LAUNCH_ROUTE_PARAM,
  KOMA_LAUNCH_ROUTE_READER,
  KOMA_LAUNCH_ROUTE_SOURCE_PACKAGE_MANAGER,
  KOMA_LAUNCH_ROUTE_TRACKER_SETTINGS,
} from '../common/Constants'
import { RouterHelper } from '../common/RouterHelper'
import { ReaderPreferencesStore, bindReaderThemeWindow, unbindReaderThemeWindow } from '../model/ReaderPreferencesStore'
import { requestRemoteProgressBootstrapSync } from '../model/RemoteProgressBootstrapSync'
import { appSourceRuntimeRegistry, bootstrapSourceRuntimeAppRegistryForStartup, sourceDisplayName } from '../sourceRuntime/SourceRuntimeAppRegistry'
import { maybeRunSourceRuntimeDeviceSmoke } from '../sourceRuntime/SourceRuntimeDeviceSmoke'
import { configureSourceRuntimeHttpTransport } from '../sourceRuntime/SourceRuntimeHttpTransport'
import { SourceBodyHost } from '../sourceRuntime/SourceBodyHost'
import { configureSourceSettingsStore } from '../sourceRuntime/SourceSettingsStore'
import { prepareSourceConfigurationDatabases } from '../sourceRuntime/SourceConfigurationDatabases'
import { LayoutSafeAreaBridge } from '../state/LayoutSafeAreaState'
import { CUTOUT_BOUNDARY_TOLERANCE_PX, CutoutRect } from '../utils/ContentCutout'
import { AppForegroundStateBridge } from '../state/AppForegroundState'
import { connectLibraryPrivacyState } from '../state/LibraryPrivacyState'
import { connectAppearanceState } from '../state/AppearanceState'
import {
  captureKomaDeviceVerificationIsolation,
  shouldSuppressKomaDeviceVerificationBackgroundSideEffects,
} from '../state/KomaDeviceVerificationIsolation'
import { AppStrings } from '../i18n/AppStrings'
import { LanguageSettings } from '../i18n/LanguageSettings'
import { connectLanguageState } from '../state/LanguageState'
import { BackupRestoreCheckpoint } from '../model/BackupRestoreCheckpoint'
import { BackupRestoreAttachments } from '../model/BackupRestoreAttachments'
import { BackupRestoreActivity } from '../model/BackupRestoreActivity'
import { TRACKER_APP_CALLBACK_URI } from '../model/TrackerModels'
import { TrackerOAuthCompletionService } from '../model/TrackerOAuthCompletionService'
import { connectTrackerBrowserAuthorization } from '../state/TrackerBrowserAuthorizationState'
import { automationEpoch, finishAutomationRestore, resetGeneratedAutomationWork } from '../model/AutomationStateEpoch'
import { discardObsoleteStorageLocator, ensureKomaContentStorageBase, komaContentStorageBase } from '../model/KomaContentStorage'
import { taskpool } from '@kit.ArkTS'
import { fileIo as fs } from '@kit.CoreFileKit'
import { OFFLINE_DOWNLOAD_ROOT_DIR_NAME } from '../model/OfflineDownloadStore'
import { hasPreparedOfflineDownloadLayout } from '../model/DownloadLayoutMigration'
import { prepareOfflineDownloadLayout } from '../model/OfflineDownloadImageMigrationWorker'
import { BackupService } from '../model/BackupService'
import { prepareLiveLibraryStorage } from '../model/LibraryPersistence'
import { importStartupReading, importStartupShelf } from '../model/StartupDataMigration'
import { prepareStartupShelf, StartupShelf, STARTUP_SHELF_KEY } from '../model/UserDataSnapshot'
import { prepareLiveReaderStorage, startupPositionReceiver } from '../model/ReaderSessionStore'
import { OfflineDownloadQueueStore, prepareOfflineQueueDatabase } from '../model/OfflineDownloadQueueStore'
import { prepareImageRuleDatabase } from '../model/ImageRuleDatabase'

const TRANSPARENT_COLOR: string = '#00FFFFFF'
const ENTRY_PAGE: string = 'pages/Index'
const STARTUP_WAIT_PAGE: string = 'pages/StartupWaitPage'
const STARTUP_WAIT_MS: number = 2000
const FALLBACK_TOP_AVOID: number = 40
const FALLBACK_BOTTOM_AVOID: number = 0

export default class EntryAbility extends UIAbility {
  private layoutWindow: window.Window | undefined = undefined
  private layoutWindowSizeCallback: ((size: window.Size) => void) | undefined = undefined
  private keyboardHeightCallback: ((height: number) => void) | undefined = undefined
  private startupShelf?: StartupShelf
  private startupReady: boolean = false
  private startupPromise: Promise<void> = Promise.resolve()
  private startupWindowStage?: window.WindowStage
  private entryContentLoaded: boolean = false
  private windowConfiguredStage?: window.WindowStage
  private syncForegroundGeneration: number = 0
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    DiagnosticLogger.configure(false)
    DiagnosticLogger.initializePersistentSink(this.context)
    appReaderContinuation.attachContext(this.context)
    captureReaderLabWant(want, this.context.applicationInfo.debug)
    captureKomaDeviceVerificationIsolation(want, this.context.applicationInfo.debug)
    AppStrings.init(this.context, (): string => connectLanguageState().effectiveLocale)
    this.startupPromise = this.prepareStartup(want).catch((error: Error): void => {
      this.startupShelf = undefined
      DiagnosticLogger.exception('app', 'startup_cause', error)
      BackupRestoreActivity.blockUntilRestart()
      DiagnosticLogger.error('app', 'startup_failed', '[BackupRecovery] step=startup_failed code=backup_recovery_pending')
    })
    this.handleTrackerBrowserCallback(want, true)
    this.handleContinuationLaunch(want, launchParam)
  }

  /** @throws 启动准备或数据恢复失败时向启动流程传播，阻止加载普通页面。 */
  private async prepareStartup(want: Want): Promise<void> {
    // Recover before theme Preferences, installed packages, Library or Reader
    // consumers are initialized. A failed recovery never loads ordinary Index.
    await claimLiveArchiveStorage(this.context.filesDir)
    await DiagnosticsSettings.restore(this.context)
    try {
      const bundle = bundleManager.getBundleInfoForSelfSync(0)
      DiagnosticLogger.info('app', 'startup', 'version=' + bundle.versionName + ' versionCode=' + bundle.versionCode +
        ' debug=' + this.context.applicationInfo.debug + ' model=' + deviceInfo.productModel + ' sdk=' + deviceInfo.sdkApiVersion)
      DiagnosticLogger.info('app', 'platform', 'os=' + deviceInfo.osFullName +
        ' performanceClass=' + deviceInfo.performanceClass)
    } catch (error) { DiagnosticLogger.exception('app', 'metadata_failed', error as Error) }
    await Promise.all([
      prepareLiveLibraryStorage(this.context, false, importStartupShelf),
      prepareLiveReaderStorage(this.context, false, importStartupReading),
      prepareOfflineQueueDatabase(this.context),
      prepareImageRuleDatabase(this.context),
      prepareSourceConfigurationDatabases(this.context, false),
    ])
    await BackupRestoreCheckpoint.recoverBeforeStartup(this.context)
    await BackupRestoreAttachments.discardInterrupted(this.context.cacheDir).catch((error: Error): void => {
      DiagnosticLogger.exception('backup', 'restore_attachment_cleanup_failed', error)
    })
    await appDeviceSync.startup(this.context, async (): Promise<void> => {
      await prepareLiveLibraryStorage(this.context, true, importStartupShelf)
      await prepareLiveReaderStorage(this.context, true, importStartupReading)
    })
    await prepareSourceConfigurationDatabases(this.context, true).catch((error: Error): void => {
      DiagnosticLogger.exception('source_runtime_configuration', 'preferences_migration_failed', error)
    })
    if (automationEpoch(this.context).restoring) {
      await resetGeneratedAutomationWork(this.context)
      finishAutomationRestore(this.context)
    }
    configureSourceSettingsStore(this.context)
    SourceBodyHost.configure(this.context.cacheDir)
    configureSourceRuntimeHttpTransport()
    // These owners read independent data after recovery. Keep their first
    // consumers behind preparation without serializing each preference read.
    await Promise.all([
      bootstrapSourceRuntimeAppRegistryForStartup(this.context),
      this.prepareEntryContentStorage(),
      this.prepareRemainingDataStorage(),
      LanguageSettings.restore(this.context).catch((_error: Error): void => {
        DiagnosticLogger.warn('app', 'startup_apply_failed', '[Language] startup_apply_failed retained_previous_runtime=true')
      }),
      restoreReaderRemoteImageCache(this.context),
      new ChapterListPreferencesStore(this.context).prepare().catch((error: Error): void => {
        DiagnosticLogger.exception('chapters', 'preferences_prepare_failed', error)
      }),
      sourceBrowseLayoutRecords.prepare(this.context).catch((error: Error): void => {
        DiagnosticLogger.exception('browse', 'preferences_prepare_failed', error)
      }),
      appSourceBrowseDestinationPreferences.prepare(this.context).catch((error: Error): void => {
        DiagnosticLogger.exception('browse', 'destination_prepare_failed', error)
      }),
      synopsisRecords.prepare(this.context).catch((error: Error): void => {
        DiagnosticLogger.exception('detail', 'preferences_prepare_failed', error)
      }),
      trackerMappingRecords.prepare(this.context).catch((error: Error): void => {
        DiagnosticLogger.exception('tracker', 'preferences_prepare_failed', error)
      }),
      new AppearancePreferencesStore(this.context).load().catch((_error: Error): void => {
        DiagnosticLogger.warn('app', 'startup_load_failed', '[Appearance] startup_load_failed retained_previous_runtime=true')
      }),
      mangaDetailEntryPerformance.load(this.context).catch((error: Error): void => {
        DiagnosticLogger.exception('detail-entry', 'auto_load_failed', error)
      }),
      new ContinuationPreferencesStore(this.context).load().catch((_error: Error): void => {
        DiagnosticLogger.warn('app', 'startup_load_failed', '[Continuation] startup_load_failed retained_previous_runtime=true')
      }),
      new IncognitoPreferencesStore(this.context).load().catch((_error: Error): void => {
        DiagnosticLogger.warn('app', 'startup_load_failed', '[Incognito] startup_load_failed retained_previous_runtime=true')
      }),
      new LibraryFilterStore(this.context).load().then(async (filters): Promise<void> => {
        // Native cloud writes can bypass the in-process shelf revision. Leave
        // those launches on the live read, after their recovery and publication.
        if (appHuaweiCloudSync.view.enabled || appHuaweiCloudSync.view.verificationOnly || appDeviceSync.view.busy) return
        try {
          this.startupShelf = await prepareStartupShelf(this.context, filters.category,
            startupPositionReceiver(this.context.filesDir))
        } catch (error) {
          DiagnosticLogger.exception('persistence', 'startup_shelf_worker_failed', error as Error)
        }
      }).catch((_error: Error): void => {
        DiagnosticLogger.warn('app', 'startup_load_failed', '[LibraryCover] startup_load_failed retained_previous_runtime=true')
      }),
    ])
    this.openLaunchRouteFromWant(want)
    maybeRunSourceRuntimeDeviceSmoke(want, this.context.resourceManager, this.context)
    appReaderContinuation.syncMissionContinueState()
    this.startupReady = true
  }

  private async prepareRemainingDataStorage(): Promise<void> {
    const context = this.context
    // Keep records read synchronously by the first consumers ready. Search
    // history, tracker retries, update reports, subscriptions, image rules and
    // generated download jobs already await migration in their owning stores.
    const domains = [
      Promise.all([readerGlobalRecords.prepare(context), readerModeRecords.prepare(context), readerBannerRecords.prepare(context)]),
      catalogFilterRecords.prepare(context),
    ]
    const names = ['reader', 'source-catalog']
    const results = await Promise.allSettled(domains)
    results.forEach((result, index: number): void => {
      if (result.status === 'rejected') DiagnosticLogger.exception('persistence', names[index] + '_migration_failed',
        result.reason as Error)
    })
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    appReaderContinuation.attachContext(this.context)
    captureReaderLabWant(want, this.context.applicationInfo.debug)
    captureKomaDeviceVerificationIsolation(want, this.context.applicationInfo.debug)
    this.handleTrackerBrowserCallback(want, false)
    if (this.handleContinuationLaunch(want, launchParam)) return
    void this.startupPromise.then((): void => {
      if (!this.startupReady) return
      this.openLaunchRouteFromWant(want)
      maybeRunSourceRuntimeDeviceSmoke(want, this.context.resourceManager, this.context)
    })
  }

  async onContinue(wantParam: Record<string, Object>): Promise<AbilityConstant.OnContinueResult> {
    await this.startupPromise
    return appReaderContinuation.handleOnContinue(this.context, wantParam)
  }

  private handleContinuationLaunch(want: Want, launchParam: AbilityConstant.LaunchParam): boolean {
    if (launchParam.launchReason !== AbilityConstant.LaunchReason.CONTINUATION) return false
    appReaderContinuation.setRestoreGateOpen(false)
    appReaderContinuation.beginTargetRestore(this.context, want)
    try {
      this.context.restoreWindowStage(new LocalStorage())
    } catch (error) {
      DiagnosticLogger.exception('continuation', 'restore_window_stage_failed', error as Error)
    }
    return true
  }

  private handleTrackerBrowserCallback(want: Want, coldStart: boolean): void {
    const uri = want.uri
    if (uri === undefined || (!uri.startsWith(TRACKER_APP_CALLBACK_URI + '?') &&
      !uri.startsWith(TRACKER_APP_CALLBACK_URI + '#'))) return
    void this.startupPromise.then(async (): Promise<void> => {
      if (!this.startupReady) return
      const result = await new TrackerOAuthCompletionService(this.context).completeBrowserCallback(uri)
      if (result === undefined) return
      if (result.status === 'failed') {
        DiagnosticLogger.warn('tracker', 'browser_callback_failed',
          '[Tracker] provider=' + result.providerId + ' reason=' + (result.reason ?? 'unknown'))
      }
      const state = connectTrackerBrowserAuthorization()
      state.providerId = result.providerId
      state.connected = result.status === 'connected'
      state.revision += 1
      if (coldStart) RouterHelper.pushTrackerSettings()
    }).catch(() => {
      DiagnosticLogger.warn('tracker', 'browser_callback_failed', '[Tracker] step=browser_callback_failed')
    })
  }

  private configureMainWindow(windowStage: window.WindowStage): void {
    if (this.windowConfiguredStage === windowStage) return
    this.windowConfiguredStage = windowStage
    try {
      const win = windowStage.getMainWindowSync()
      void connectLibraryPrivacyState().attach(win, windowStage)
      win.setWindowLayoutFullScreen(true)
      // Desktop windows keep system-managed bars and orientation.
      if (deviceInfo.deviceType !== '2in1') {
        win.setWindowSystemBarProperties({
          statusBarColor: TRANSPARENT_COLOR,
          navigationBarColor: TRANSPARENT_COLOR,
        })
        // Match NextE: opt the main window into sensor-driven rotation. The
        // system rotation-lock toggle still pins portrait when enabled.
        win.setPreferredOrientation(window.Orientation.AUTO_ROTATION_UNSPECIFIED)
          .catch((error: Error) => {
            DiagnosticLogger.error('app', 'set_orientation_failed', '[EntryAbility] step=set_orientation_failed code=orientation_request_failed msg=' + error.message)
          })
      }
    } catch (error) {
      void error
      DiagnosticLogger.error('app', 'configure_window_failed', '[EntryAbility] step=configure_window_failed code=window_configure_failed')
    }
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    this.configureMainWindow(windowStage)
    this.startupWindowStage = windowStage
    void this.loadEntryContent(windowStage)
  }

  onWindowStageRestore(windowStage: window.WindowStage): void {
    // Hot-start continuation reuses the active UIContent when WindowStage is
    // unchanged; otherwise loadEntryContent replaces UIContent before opening the gate.
    if (this.entryContentLoaded && this.startupWindowStage === windowStage) {
      this.configureMainWindow(windowStage)
      appReaderContinuation.setRestoreGateOpen(true)
      return
    }
    this.configureMainWindow(windowStage)
    this.startupWindowStage = windowStage
    void this.loadEntryContent(windowStage)
  }

  private async loadEntryContent(windowStage: window.WindowStage): Promise<void> {
    // Keep the owning pages behind startup recovery and migration. Only slow
    // starts replace the system splash with an app-owned loading dialog.
    const storage = new LocalStorage()
    storage.setOrCreate('startupFailed', false)
    let waitPage: Promise<void> | undefined
    const timer = setTimeout((): void => {
      if (this.startupWindowStage === windowStage) waitPage = this.loadStartupWaitPage(windowStage, storage)
    }, STARTUP_WAIT_MS)
    try {
      await this.startupPromise
    } finally {
      clearTimeout(timer)
    }
    // loadContent replaces the current UI. Serialize the two loads even
    // when startup completes while the waiting page is still opening.
    await waitPage
    if (this.startupWindowStage !== windowStage) return
    if (!this.startupReady) {
      storage.set('startupFailed', true)
      if (waitPage === undefined) await this.loadStartupWaitPage(windowStage, storage)
      return
    }
    if (this.startupShelf !== undefined) {
      storage.setOrCreate(STARTUP_SHELF_KEY, this.startupShelf)
      this.startupShelf = undefined
    }
    windowStage.loadContent(ENTRY_PAGE, storage, (err) => {
      if (this.startupWindowStage !== windowStage) return
      if (err.code) {
        DiagnosticLogger.error('app', 'load_content_failed', '[EntryAbility] step=load_content_failed code=load_content_failed')
        return
      }
      this.entryContentLoaded = true
      bindReaderThemeWindow(this.context)
      this.applySavedThemeMode()
      this.configureAvoidAreas(windowStage)
      this.bindLayoutWindow(windowStage.getMainWindowSync())
      appReaderContinuation.setRestoreGateOpen(true)
      void ensureKomaContentStorageBase(this.context)
        .then(() => new BackupService(this.context).ensureDefaultAutomaticBackupDirectory())
        .catch((error: Error): void => {
          DiagnosticLogger.exception('backup', 'automatic_default_directory_failed', error)
        })
      if (!shouldSuppressKomaDeviceVerificationBackgroundSideEffects()) {
        setTimeout(() => {
          this.syncRemoteProgressInBackground()
        }, 250)
      }
    })
  }

  private loadStartupWaitPage(windowStage: window.WindowStage, storage: LocalStorage): Promise<void> {
    return new Promise<void>((resolve): void => {
      windowStage.loadContent(STARTUP_WAIT_PAGE, storage, (err) => {
        if (err.code) DiagnosticLogger.error('app', 'load_startup_wait_failed', 'code=' + err.code)
        resolve()
      })
    }).catch((error: Error): void => {
      DiagnosticLogger.exception('app', 'load_startup_wait_failed', error)
    })
  }

  private async prepareEntryContentStorage(): Promise<void> {
    try {
      discardObsoleteStorageLocator(this.context)
      const base = komaContentStorageBase(this.context)
      const queue = new OfflineDownloadQueueStore(base, this.context.filesDir)
      queue.prepareDatabase()
      queue.migratePublicQueue()
      // This is the in-place file extension repair inside DOWNLOAD. Never
      // import from a different root or scan a directory already completed.
      if (hasPreparedOfflineDownloadLayout(base, this.context.filesDir) ||
        !fs.accessSync(base + '/' + OFFLINE_DOWNLOAD_ROOT_DIR_NAME)) return
      const names: Record<string, string> = {}
      for (const entry of appSourceRuntimeRegistry.list()) names[entry.sourceId] = sourceDisplayName(entry.sourceId)
      const summary = await taskpool.execute(prepareOfflineDownloadLayout, base, this.context.filesDir,
        JSON.stringify(names)) as string
      DiagnosticLogger.info('storage', 'download_image_suffix_migration', summary)
    } catch (error) {
      DiagnosticLogger.exception('storage', 'startup_content_storage_failed', error as Error)
    }
  }

  onConfigurationUpdate(config: Configuration): void {
    AppStrings.invalidateResources()
    if (config.colorMode !== undefined) connectAppearanceState().colorMode = config.colorMode
    this.publishLayoutWindowSize()
  }

  onDestroy(): void {
    mangaDetailReadPlacement.setForeground(false)
    this.syncForegroundGeneration++
    appReaderContinuation.dispose()
    DiagnosticLogger.info('app', 'destroy', '')
    DiagnosticLogger.closePersistentSink()
    this.unbindLayoutWindow()
    unbindReaderThemeWindow()
  }

  onWindowStageDestroy(): void {
    this.startupWindowStage = undefined
    this.windowConfiguredStage = undefined
    this.entryContentLoaded = false
    connectLibraryPrivacyState().detach()
    this.unbindLayoutWindow()
    unbindReaderThemeWindow()
  }

  onForeground(): void {
    mangaDetailReadPlacement.setForeground(true)
    DiagnosticLogger.info('app', 'foreground', '')
    updateReaderLabForeground(true, this.context.applicationInfo.debug)
    void appMembership.onForeground(this.context)
    connectLibraryPrivacyState().onForeground()
    AppForegroundStateBridge.onForeground()
    const syncGeneration = ++this.syncForegroundGeneration
    if (!shouldSuppressKomaDeviceVerificationBackgroundSideEffects()) {
      void this.startupPromise.then((): void => {
        if (this.syncForegroundGeneration === syncGeneration) appDeviceSync.onForeground(true)
      })
    }
    if (!shouldSuppressKomaDeviceVerificationBackgroundSideEffects()) {
      setTimeout(() => {
        this.syncRemoteProgressInBackground()
      }, 250)
    }
  }

  onWillBackground(): void {
    connectLibraryPrivacyState().onBackground()
  }

  onBackground(): void {
    mangaDetailReadPlacement.setForeground(false)
    mangaDetailEntryPerformance.cancel()
    connectLibraryPrivacyState().onBackground()
    this.syncForegroundGeneration++
    DiagnosticLogger.info('app', 'background', '')
    updateReaderLabForeground(false, this.context.applicationInfo.debug)
    AppForegroundStateBridge.onBackground()
    appDeviceSync.onForeground(false)
    if (!shouldSuppressKomaDeviceVerificationBackgroundSideEffects()) {
      void this.startupPromise.then(() => scheduleBackgroundArchiveMigration(this.context))
        .catch((error: Error): void => { DiagnosticLogger.exception('maintenance', 'archive_schedule_failed', error) })
      void this.startupPromise.then(() => synchronizeBackgroundMaintenance(this.context, true))
        .catch((error: Error): void => { DiagnosticLogger.exception('maintenance', 'snapshot_failed', error) })
    }
  }

  private bindLayoutWindow(win: window.Window): void {
    this.unbindLayoutWindow()
    this.layoutWindow = win
    mangaDetailEntryPerformance.bindWindow(win)
    this.publishLayoutWindowSize()
    this.layoutWindowSizeCallback = (size: window.Size): void => {
      mangaDetailEntryPerformance.cancel()
      try {
        const context = win.getUIContext()
        mangaDetailReadPlacement.updateWindowSize(size.width, size.height)
        LayoutSafeAreaBridge.publishWindowSize(context.px2vp(size.width), context.px2vp(size.height))
        // Folding switches the display, which changes the status-bar and
        // navigation avoid areas. Re-publish them here so the incognito strip
        // and every safe-area consumer recompute on inner/outer screen switch.
        this.publishAvoidHeights(win)
      } catch (_error) {
        // Keep the last valid size if this window is being torn down.
      }
    }
    try {
      win.on('windowSizeChange', this.layoutWindowSizeCallback)
    } catch (_error) {
      DiagnosticLogger.warn('app', 'window_listener_unavailable', '[LibraryLayout] step=window_listener_unavailable')
    }
  }

  private publishLayoutWindowSize(): void {
    const win = this.layoutWindow
    if (win === undefined) return
    try {
      const context = win.getUIContext()
      const rect = win.getWindowProperties().windowRect
      mangaDetailReadPlacement.updateWindowSize(rect.width, rect.height)
      LayoutSafeAreaBridge.publishWindowSize(context.px2vp(rect.width), context.px2vp(rect.height))
    } catch (_error) {
      // Keep the last valid size; consumers retain their initial fallback.
    }
  }

  private unbindLayoutWindow(): void {
    mangaDetailEntryPerformance.bindWindow(undefined)
    if (this.layoutWindow !== undefined && this.layoutWindowSizeCallback !== undefined) {
      try {
        this.layoutWindow.off('windowSizeChange', this.layoutWindowSizeCallback)
      } catch (_error) {
        // This main window may already have been destroyed.
      }
    }
    this.layoutWindowSizeCallback = undefined
    this.layoutWindow = undefined
  }

  private configureAvoidAreas(windowStage: window.WindowStage): void {
    try {
      const win = windowStage.getMainWindowSync()
      const uiContext = win.getUIContext()
      // Forms are List-based.  Compression gives the List a smaller real
      // viewport and preserves native scrolling to its tail above the IME;
      // caret-only avoidance left the viewport at full height on device.
      uiContext.setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE)
      this.publishAvoidHeights(win)
      win.on('avoidAreaChange', (data) => {
        if (data.type === window.AvoidAreaType.TYPE_KEYBOARD) {
          LayoutSafeAreaBridge.publishKeyboardHeight(uiContext.px2vp(data.area.bottomRect.height))
          return
        }
        this.publishAvoidHeights(win)
      })
      // Keyboard avoid-area notifications are not delivered consistently by
      // this device while the window is resized.  The Window keyboard-height
      // callback is the authoritative signal for the root tab shell and every
      // list scaffold; keep the avoid-area branch above only as a fallback.
      this.keyboardHeightCallback = (height: number): void => {
        LayoutSafeAreaBridge.publishKeyboardHeight(uiContext.px2vp(Math.max(0, height)))
      }
      win.on('keyboardHeightChange', this.keyboardHeightCallback)
    } catch (error) {
      void error
      DiagnosticLogger.error('app', 'configure_avoid_areas_failed', '[EntryAbility] step=configure_avoid_areas_failed code=avoid_area_failed')
      LayoutSafeAreaBridge.publishInsets(FALLBACK_TOP_AVOID, FALLBACK_BOTTOM_AVOID)
      LayoutSafeAreaBridge.publishTopCutout(0, 0, 0)
      LayoutSafeAreaBridge.publishCutoutLayout(undefined)
      LayoutSafeAreaBridge.publishKeyboardHeight(0)
    }
  }

  private publishAvoidHeights(win: window.Window): void {
    try {
      const uiContext = win.getUIContext()
      const systemTop = this.topHeight(win, uiContext, window.AvoidAreaType.TYPE_SYSTEM)
      const top = Math.max(systemTop, this.topHeight(win, uiContext, window.AvoidAreaType.TYPE_CUTOUT))
      const bottom: number = Math.max(
        this.bottomHeight(win, uiContext, window.AvoidAreaType.TYPE_SYSTEM),
        this.bottomHeight(win, uiContext, window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR),
        this.bottomHeight(win, uiContext, window.AvoidAreaType.TYPE_SYSTEM_GESTURE),
      )
      const keyboardArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_KEYBOARD)
      const cutout = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_CUTOUT)
      const cutoutRect = cutout.topRect
      this.publishContentCutout(win, uiContext, cutout, top, bottom)
      LayoutSafeAreaBridge.publishInsets(top, bottom, systemTop)
      LayoutSafeAreaBridge.publishTopCutout(
        uiContext.px2vp(cutoutRect.left),
        uiContext.px2vp(cutoutRect.left + cutoutRect.width),
        uiContext.px2vp(cutoutRect.top + cutoutRect.height),
      )
      LayoutSafeAreaBridge.publishKeyboardHeight(uiContext.px2vp(keyboardArea.bottomRect.height))
    } catch (error) {
      void error
      DiagnosticLogger.error('app', 'publish_avoid_heights_failed', '[EntryAbility] step=publish_avoid_heights_failed code=avoid_area_failed')
      LayoutSafeAreaBridge.publishInsets(FALLBACK_TOP_AVOID, FALLBACK_BOTTOM_AVOID)
      LayoutSafeAreaBridge.publishTopCutout(0, 0, 0)
      LayoutSafeAreaBridge.publishCutoutLayout(undefined)
      LayoutSafeAreaBridge.publishKeyboardHeight(0)
    }
  }

  private publishContentCutout(win: window.Window, uiContext: UIContext, cutout: window.AvoidArea,
    topInset: number, bottomInset: number): void {
    try {
      const bounds = win.getWindowProperties().windowRect
      const toVp = (rect: window.Rect): CutoutRect => ({
        left: uiContext.px2vp(rect.left), top: uiContext.px2vp(rect.top),
        width: uiContext.px2vp(rect.width), height: uiContext.px2vp(rect.height),
      })
      LayoutSafeAreaBridge.publishCutoutLayout({
        window: toVp({ left: 0, top: 0, width: bounds.width, height: bounds.height }),
        left: toVp(cutout.leftRect), right: toVp(cutout.rightRect),
        topInset, bottomInset,
        boundaryTolerance: uiContext.px2vp(CUTOUT_BOUNDARY_TOLERANCE_PX),
      })
    } catch (_error) {
      LayoutSafeAreaBridge.publishCutoutLayout(undefined)
    }
  }

  private topHeight(win: window.Window, uiCtx: UIContext, type: window.AvoidAreaType): number {
    try {
      return uiCtx.px2vp(win.getWindowAvoidArea(type).topRect.height)
    } catch (_error) {
      return 0
    }
  }

  private bottomHeight(win: window.Window, uiCtx: UIContext, type: window.AvoidAreaType): number {
    try {
      return uiCtx.px2vp(win.getWindowAvoidArea(type).bottomRect.height)
    } catch (_error) {
      return 0
    }
  }

  private syncRemoteProgressInBackground(): void {
    void this.startupPromise.then((): void => {
      if (this.startupReady) requestRemoteProgressBootstrapSync(this.context)
    })
  }

  private applySavedThemeMode(): void {
    void new ReaderPreferencesStore(this.context).load()
      .then((preferences) => {
        DiagnosticLogger.info('app', 'apply_startup_theme', '[Settings] step=apply_startup_theme value=' + preferences.themeMode)
      })
      .catch((error: Error) => {
        void error
        DiagnosticLogger.warn('app', 'apply_startup_theme_failed', '[Settings] step=apply_startup_theme_failed code=theme_apply_failed')
      })
  }

  private openLaunchRouteFromWant(want: Want): void {
    const route = want.parameters?.[KOMA_LAUNCH_ROUTE_PARAM]
    // Notifications posted before the upgrade can still carry the old report route.
    if (route === KOMA_LAUNCH_ROUTE_LIBRARY_UPDATES || route === KOMA_LAUNCH_ROUTE_LIBRARY_UPDATE_RESULTS) {
      RouterHelper.pushLibraryUpdates()
    } else if (route === KOMA_LAUNCH_ROUTE_DOWNLOADS) {
      RouterHelper.pushDownloads()
    } else if (route === KOMA_LAUNCH_ROUTE_SOURCE_PACKAGE_MANAGER) {
      RouterHelper.pushSourcePackageManager()
    } else if (route === KOMA_LAUNCH_ROUTE_TRACKER_SETTINGS) {
      RouterHelper.pushTrackerSettings()
    } else if (route === KOMA_LAUNCH_ROUTE_READER) {
      RouterHelper.pushReader()
    }
  }
}
