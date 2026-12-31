import { PageBookmarkGallery } from '../components/PageBookmarkGallery'
import { controlFeedback } from '../components/ui/KomaChangingText'
import { relationalStore } from '@kit.ArkData'
import { PageBookmark, PageBookmarkIndex, pageAnchors, resolvePageBookmark } from '../model/PageBookmark'
import { pageBookmarksFor, changePageBookmark, removePageBookmarks } from '../model/PageBookmarkRows'
import { bookmarkImageName } from '../model/PageBookmarkFiles'
import { openUserDataDatabase } from '../model/UserDataDatabase'
import { BackupRestoreActivity } from '../model/BackupRestoreActivity'
import { fillBookmarkImage } from './PageBookmarkThumbnail'
import { komaBlurDisabled } from '../theme/KomaMaterial'
import { KOMA_READER_STATUS_FONT_SIZE, KOMA_READER_STATUS_HEIGHT_VP, ReaderCornerIndicators } from './ReaderCornerIndicators'
import { SourceCommentsHost } from '../components/SourceCommentsSheet'
import { SourceCommentsTarget } from '../sourceRuntime/SourceCommentsContract'
import { hasSourceComments } from '../sourceRuntime/SourceCommentsService'
import { appSourceRuntimeRegistry } from '../sourceRuntime/SourceRuntimeAppRegistry'
import { connectImageRuleState, ImageRuleState } from '../state/ImageRuleState'
import { SourceAuthenticationSheetHost } from '../components/SourceAuthenticationSheetHost'
import { SourceAuthenticationRequest } from '../sourceRuntime/SourceAuthenticationService'
import { SourceWebSessionSheet } from '../components/SourceWebSessionSheet'
import { ReaderSourceWebChallenge } from './ReaderSourceWebChallenge'
import { effectiveBannerFilter } from '../model/ImageBannerRules'
import { connectReaderDisplayPreview, ReaderDisplayPreviewState } from '../state/ReaderDisplayPreviewState'
import { ReaderDisplaySettings } from '../model/ReaderDisplaySettings'
import { komaReaderImageEffects } from './KomaReaderDisplayEffects'
import { readerHdrBrightnessAvailable } from '@reader-kit/ui'
import { util } from '@kit.ArkTS'
import { sha256Hex } from '../Sha256'
import { KomaReaderTranslationConfiguration, KomaReaderTranslationProvider } from './KomaReaderTranslationProvider'
import { KomaTranslationSettings, KomaTranslationSettingsSnapshot, KomaTranslationSettingsState, connectKomaTranslationSettings } from '../readerTranslation/KomaTranslationSettings'
import { komaSheetOptions, komaToastOptions, komaReaderMenuOptions, komaReaderMenuTextColor, komaShowToast,
  komaAlertOptions, komaReaderContextMenuOptions, applyKomaInformationDialogSurface } from '../theme/KomaPopupOptions'
import { Binding, FrameCallback, LengthMetrics, window } from '@kit.ArkUI'
import { ReaderTitleContent } from '../components/ReaderTitleContent'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { ReaderDirectionControl } from '../components/ReaderDirectionControl'
import { ReaderDirectionChoice, readerControlDirectionLabelKey } from '../model/ReaderControlChoices'
import { ReadingDirection } from '../model/ComicModels'
import { suwayomiDownloadIdentity } from '../remote/SuwayomiModels'
import { vibrator } from '@kit.SensorServiceKit'
import { ReaderSuperResolutionModelRegistry } from '../model/ReaderSuperResolutionModelRegistry'
import { ReaderSuperResolutionModelService } from '../model/ReaderSuperResolutionModelService'
import { LibraryAutomationPreferencesStore } from '../model/LibraryAutomationPreferencesStore'
import { common } from '@kit.AbilityKit'
import { pasteboard } from '@kit.BasicServicesKit'
import { fileIo } from '@kit.CoreFileKit'
import { image } from '@kit.ImageKit'
import { ReadButtonTransition } from '../navigation/ReadButtonTransition'
import { resumeCoverPlaceholder } from '../components/ResumeCardContent'
import { HdsNavDestination } from '@kit.UIDesignKit'
import { ReaderCancellation, ReaderDisplayPolicy, ReaderImageMenuTarget, ReaderImageSaveChoice, ReaderImageSaveHost, ReaderImageSaveTarget, ReaderImageShareHost, ReaderInputPort, ReaderMoveIntent,
  ReaderPagedSnapshot, ReaderReadingAnchor, ReaderObservedPosition, ReaderPagedSession, ReaderUnitKey, ReaderUnit, ReaderLayout, ReaderVariantPreference, ReaderAsset, ReaderPage, ReaderPagedFrame, ReaderPagedItemSnapshot,
  ReaderProcessingState } from '@reader-kit/core'
import { ReaderActivitySink, ReaderAutoReadControlParams, ReaderAutoReadPolicy, ReaderCenterAction, ReaderCropPolicy, ReaderChapterNavigation, ReaderHostAction, ReaderHostActionBadge, ReaderHostSettings, ReaderObservationSink, ReaderPreferenceSink, ReaderHostActions, ReaderMediaActions, ReaderKeepScreenOn, ReaderLabRequest, ReaderLabSurface, ReaderSurface, ReaderTrialLayoutCommit, ReaderTrialWindow,
  ReaderLabVisibilityState, ReaderSystemImageSaveHost, ReaderVolumeKeys, connectReaderLabVisibility, ReaderTapAction,
  ReaderTapZonePreviewRegion, ReaderModeControlParams, ReaderTitleParams, ReaderChromeAppearance, ReaderRouteTransition, ReaderVariantPolicy, ReaderTemporaryVariantControl, ReaderHostStatus } from '@reader-kit/ui'
import { KomaReaderLabAdapter, KomaReaderLabChapterChoice } from './KomaReaderLabAdapter'
import type { ReaderNextBook } from '../model/ReaderNextBook'
import { KomaReaderStatusBarContrast, sampleReaderStatusBarLightIcons } from './KomaReaderStatusBarContrast'
import { KomaReaderTurnVSync } from './KomaReaderTurnVSync'
import { KomaReaderLabImageShareHost } from './KomaReaderLabImageShareHost'
import { connectLayoutSafeArea, LayoutSafeAreaState } from '../state/LayoutSafeAreaState'
import { ThemeConstants } from '../theme/ThemeConstants'
import { optionalColor } from '../theme/OptionalColor'
import { appMembership, MembershipService } from '../membership/MembershipService'
import { PRESET_LAYOUT_KEYS } from '../model/ReaderPreferenceColumns'
import { ReaderColumnMode, ReaderEntryFormat, ReaderPreferences, ReaderPreferencesStore,
  continuousPageGapVp, pagedPageGapVp, normalizeReaderPreferences, normalizeReaderTapZonePreset, normalizeReaderTapZoneInvert,
  readerPreferencesAllowFormatDetection } from '../model/ReaderPreferencesStore'
import { readerTapZoneRegions, resolveReaderTapZoneAction } from '../model/ReaderTapZoneGeometry'
import { KomaReaderScreenOrientation } from './KomaReaderScreenOrientation'
import { KomaReaderInitialPolicy } from './KomaReaderInitialPolicy'
import { KomaReaderPreferenceBridge } from './KomaReaderPreferenceBridge'
import { connectReaderModeState, ReaderModeState, READER_SUPER_RESOLUTION_AUTO_INPUT } from '../state/ReaderModeState'
import { ReaderMode, ReaderSessionConfig } from '../model/ReaderSessionStore'
import { READER_RUNTIME_SHAPE_POLICY, ReaderImagePixelSize, readerPolicyRotatesPage, readerReadingShape } from '@reader-kit/core'
import { readerSessionFormatForOpen } from '../model/ReaderLocalFormatProbe'
import { ReaderSettingsContent } from '../components/ReaderSettingsContent'
import { KomaModalScaffold, KOMA_MODAL_TABS_HEADER_HEIGHT } from '../components/KomaModalScaffold'
import { ConciseListRow } from '../components/ui/ConciseListRow'
import { AppStrings } from '../i18n/AppStrings'
import { KomaReaderCatalogHost } from './KomaReaderCatalogHost'
import { KomaReaderSuperResolutionViewport } from './KomaReaderSuperResolutionViewport'
import { KomaReaderSuperResolutionConfiguration, KomaReaderSuperResolutionProvider } from './KomaReaderSuperResolutionProvider'
import { ReaderSuperResolutionService, readerSuperResolutionSetInteractionPaused } from '../model/ReaderSuperResolutionService'
import { ReaderPreloadNetworkMonitor, readerRemotePreloadAllowed } from '../model/ReaderPreloadNetwork'
import { setReaderImageCacheEvictionPaused } from '../model/ReaderPageSourceAdapter'
import { beginSourceHealthObservation } from '../model/SourceHealthCheck'
import { setDeviceSyncReaderMoving } from '../deviceSync/DeviceSyncMetrics'
import { GazePageTurnController, GazeTurnUiState } from '../readerGaze/GazePageTurnController'
import { GazePageTurnIndicator } from '../readerGaze/GazePageTurnIndicator'
import { GazePhase } from '../readerGaze/GazePageTurnEngine'
import { ReaderTurnAssist, ReaderTurnAssistControl } from '../components/ReaderTurnAssistControl'
import { ReaderSmartKeyNavigation } from '../model/ReaderSmartKeyNavigation'
import { KomaReaderCropEditor } from './KomaReaderCropEditor'
import { KomaReaderCropEdits, KomaReaderCropPreview, KomaReaderManualCrop } from '../model/ReaderManualCrop'

const READER_ENHANCEMENT_HAPTIC_MS = 20
const READER_END_TOAST_DURATION_MS = 1500
const READER_SURFACE_SNAPSHOT_ID = 'rkit-reading-surface'
const READER_FILTER_PREVIEW_MAX_HEIGHT_RATIO: number = 0.55

class KomaReaderCropTarget {
  readonly page: ReaderPage
  readonly pageCount: number
  readonly session: ReaderPagedSession
  readonly adapter: KomaReaderLabAdapter
  constructor(page: ReaderPage, pageCount: number, session: ReaderPagedSession, adapter: KomaReaderLabAdapter) {
    this.page = page
    this.pageCount = pageCount
    this.session = session
    this.adapter = adapter
  }
}

// ReaderSurface and ReaderChrome validate a pressed strip frame before opening
// its native menu. Queries also happen during build, so only cache the verified
// anchor here. Dispatch still checks the live frame, navigation and asset.
class KomaReaderPagedSession extends ReaderPagedSession {
  verifiedPress: ReaderReadingAnchor | null = null

  imageMenuSnapshot(target: ReaderImageMenuTarget): ReaderPagedSnapshot | null {
    const snapshot = super.imageMenuSnapshot(target)
    this.verifiedPress = snapshot?.anchor ?? null
    return snapshot
  }
}

// A surface keeps one non-null session for its whole component lifetime.
// Re-entry replaces the entry, rather than updating a mounted surface to null.
class KomaReaderSessionEntry {
  readonly id: number
  readonly session: ReaderPagedSession
  readonly unit: ReaderUnitKey
  readonly initialIndex: number

  constructor(id: number, session: ReaderPagedSession, unit: ReaderUnitKey, initialIndex: number) {
    this.id = id
    this.session = session
    this.unit = unit
    this.initialIndex = initialIndex
  }
}

// Run after native list layout, without a guessed sheet-animation delay.
class KomaReaderAfterLayout extends FrameCallback {
  private observe: () => void
  constructor(observe: () => void) { super(); this.observe = observe }
  onIdle(_timeLeftInNano: number): void { this.observe() }
}

export type KomaReaderEntryStage = 'chapter' | 'offline' | 'local' | 'source'

@ComponentV2
export struct KomaReaderLabPage {
  @Local private imageRules: ImageRuleState = connectImageRuleState()

  @Monitor('imageRules.userRevision')
  private imageRuleSelectionChanged(): void {
    const adapter = this.adapter
    const session = this.session
    if (adapter === null || session === null) return
    const anchor = session.snapshot().anchor
    void adapter.refreshImageRules().then((): void => {
      if (anchor !== undefined && anchor !== null && this.session === session) void session.open(anchor.unit, anchor.sourceIndexHint)
    })
  }

  @Local private displayPreview: ReaderDisplayPreviewState = connectReaderDisplayPreview()
  @Require @Param request: ReaderLabRequest
  @Param productionEntry: boolean = false
  @Param bookmarkAccessible: boolean = false
  @Param bookmarkIncognito: boolean = false
  @Local private pageBookmarks: PageBookmark[] = []
  @Local private bookmarkPageIndex: number = -1
  private bookmarkStore?: relationalStore.RdbStore
  @Local private bookmarkMenuAnchor: ReaderReadingAnchor | null = null
  @Computed
  private get bookmarkIndex(): PageBookmarkIndex {
    return new PageBookmarkIndex(this.pageBookmarks)
  }
  private pendingBookmark?: PageBookmark
  @Param inputLocked: boolean = false
  @Param readButtonTransition?: ReadButtonTransition = undefined
  @Param routeTransition: ReaderRouteTransition = new ReaderRouteTransition()
  @Param closeRequestId: number = 0
  @Param entryStage: KomaReaderEntryStage = 'chapter'
  @Param entryPreviewUri: string = ''
  @Event previewMatches: () => boolean = (): boolean => false
  @Event rememberPreview: (work: string, chapter: string, index: number, uri: string) => void = () => {}
  @Local private previewVisible: boolean = false
  private previewFailureCheck: number = -1

  @Computed
  private get showingPreview(): boolean {
    return this.previewVisible && this.webChallenge === null && !this.authenticationShown && !this.inputLocked
  }

  // The surface owns the session subscription. Failed pages never report an
  // observed position, so expose retry UI without timing out a valid preview.
  private watchPreviewFailure(session: ReaderPagedSession): void {
    if (!this.previewVisible) return
    this.previewFailureCheck = setTimeout((): void => {
      this.previewFailureCheck = -1
      if (!this.previewVisible || this.session !== session || this.readerClosed) return
      const state = session.snapshot()
      if (state.phase === 'failed' || state.phase === 'closed' ||
        state.frames.some((frame: ReaderPagedFrame): boolean =>
          frame.asset.phase === 'failed' || frame.asset.phase === 'suppressed')) {
        this.retirePreview()
        return
      }
      this.watchPreviewFailure(session)
    }, 300)
  }

  private retirePreview(): void {
    if (this.previewFailureCheck >= 0) clearTimeout(this.previewFailureCheck)
    this.previewFailureCheck = -1
    this.previewVisible = false
  }

  private rememberDisplayedPage(): void {
    if (!this.productionEntry || this.previewVisible || !this.observedSourceSignature || this.readerClosed) return
    const state = this.session?.snapshot()
    if (!state || state.frames.length !== 1 || state.policy.layout === 'continuous') return
    const frame = state.frames[0]
    if (frame.part.fragment !== 'whole' || frame.crop.applied() || frame.cropPending ||
      frame.asset.variant === 'translated' || !frame.asset.uri.startsWith('file:///')) return
    this.rememberPreview(frame.part.unit.work, frame.part.unit.unit, frame.part.sourceIndex, frame.asset.uri)
  }

  @Event prepareInitial: () => Promise<void> = async (): Promise<void> => {}
  @Event onRouteVisibleChange: (visible: boolean) => void = (_visible: boolean) => {}
  @Event onRouteDisappear: () => void = () => {}
  @Event onWorkDisplayChange: (settings: ReaderDisplaySettings | null) => void = () => {}
  @Local private seriesOverrideActive: boolean = false
  private initialFormat?: ReaderEntryFormat
  private preferenceEditRevision: number = 0
  @Local private sessionEnhancement: boolean | null = null
  @Local private checkedEnhancementModel: string = ''
  @Local private usableEnhancementModel: string = ''
  private enhancementModelCheck: number = 0
  // Original Koma ReaderChrome geometry and action placement. The counter
  // sides follow RTL together with the reversed slider; leaving them fixed
  // made the neighbouring page numbers disagree with the track direction.
  @Computed
  private get chromeAppearance(): ReaderChromeAppearance {
    return {
      bottomHeight: 104, sliderHeight: 32, controlsHeight: 52,
      controlsPadding: ThemeConstants.SPACE_LG, columnSpacing: 0,
      topActionSpacing: ThemeConstants.SPACE_XS, fixedCounterSides: false, mediaActionsInMenu: true,
      groupMoreActions: true, compactMoreActions: this.productionEntry,
      disableControlBlur: komaBlurDisabled(),
      resolveMenuOptions: (options: MenuOptions): MenuOptions => {
        // Only openMenu(false) supplies BottomRight. Submenu styling can run
        // during build and must never publish a selection.
        if (this.productionEntry && options.placement === Placement.BottomRight) {
          this.bindBookmarkMenu(options, this.session?.snapshot().anchor ?? null)
        }
        return komaReaderMenuOptions(options)
      },
      resolveImageContextMenuOptions: this.productionEntry ?
        (options: ContextMenuOptions): ContextMenuOptions => this.bookmarkMenuOptions(options) : undefined,
      applyInformationDialogSurface: applyKomaInformationDialogSurface,
      resolveMoreMenuTextColor: komaReaderMenuTextColor,
      spreadControlsLeading: true,
    }
  }
  @Local private translationSettings: KomaTranslationSettingsSnapshot = new KomaTranslationSettingsSnapshot()
  @Local private translationState: KomaTranslationSettingsState = connectKomaTranslationSettings()
  @Local private translationAutoEnabled: boolean = false
  private translationCurrentIndex: number = -1
  @Local private translationActionsAvailable: boolean = false
  @Local private translationOriginalAvailable: boolean = false
  @Local private translationVisibleBusy: boolean = false
  @Local private translationVisibleError: boolean = false
  @Local private translationRequestedPages: number[] = []
  @Local private translationHiddenPages: number[] = []
  @Local private translationAutoFailedPages: number[] = []
  private translationBusyPage: number = -1
  private translationErrorPage: number = -1
  @Local private translationRevision: number = 0
  private translationUnit: ReaderUnitKey | null = null
  private translationProjectId: string = ''
  private translationSettingsGeneration: number = 0
  private translationProvider: KomaReaderTranslationProvider | null = null
  private enhancementInteractionTimer: number = -1
  private observedCloseRequestId: number = 0

  @Event readInitialColumn: (work: string, unit: string) => ReaderColumnMode = () => {
    throw new Error('reader_lab_progress_owner_unavailable')
  }
  @Event readInitialPage: (work: string, unit: string) => number = () => {
    throw new Error('reader_lab_progress_owner_unavailable')
  }
  @Event isChapterRead: (work: string, unit: string) => boolean = () => false
  @Event canSetPageCover: (work: string) => boolean = () => false
  @Event setPageCover: (work: string, uri: string, current: () => boolean) => Promise<boolean> =
    async (): Promise<boolean> => false
  @Event persistObserved: (position: ReaderObservedPosition, column: ReaderColumnMode) => void = () => {}
  @Event observeReadingPages: (work: string, chapter: string, pages: number[]) => void = () => {}
  @Event flushObserved: () => void = () => {}
  @Event onOpenTextAi: () => void = () => {}
  @Event onOpenMangaDetail: (work: string) => void = () => {}
  @Event onInstallServerSource: (unit: ReaderUnitKey, current: () => boolean,
    managing: () => void) => Promise<boolean> = async () => false
  @Event recoveredServerPage: (config: ReaderSessionConfig) => number = () => 0
  @Event findNextBook: (work: string, current: () => boolean) => Promise<ReaderNextBook | undefined> =
    async (): Promise<ReaderNextBook | undefined> => undefined
  @Event onNextBook: (work: string, next: ReaderNextBook) => Promise<void> = async (): Promise<void> => {}
  @Event onClose: () => void = () => {}
  @Param catalogHost: KomaReaderCatalogHost | null = null
  @Param webChallenge: ReaderSourceWebChallenge | null = null
  @Event onWebChallengeFinished: (request: ReaderSourceWebChallenge, verified: boolean) => void = () => {}
  @Local private session: ReaderPagedSession | null = null
  @Local private surfaceEntries: KomaReaderSessionEntry[] = []
  private surfaceGeneration: number = 0
  @Local private labVisibility: ReaderLabVisibilityState = connectReaderLabVisibility()
  @Local private routeActive: boolean = false
  @Local private preparingEntryPreferences: boolean = false
  private entryDirectionShown: boolean = false
  private directionTimer: number = -1
  @Local private entryDirectionPending: boolean = false
  @Local private preloadNetworkWifi: boolean = false
  private preloadNetworkMonitor: ReaderPreloadNetworkMonitor | null = null
  @Local private safeArea: LayoutSafeAreaState = connectLayoutSafeArea()
  @Local private error: string = ''
  @Local private chapterBusy: boolean = false
  private lastEndToastAt: number = 0
  private endRequest: number = 0
  private endUnit?: ReaderUnitKey
  private endBook?: ReaderNextBook
  @Local private readerMode: ReaderModeState = connectReaderModeState()
  @Local private membership: MembershipService = appMembership
  @Local private readerSettingsSheetShown: boolean = false
  @Local private manualCropTarget: KomaReaderCropTarget | null = null
  @Local private manualCropSaving: boolean = false
  @Local private manualCropRevision: number = 0
  private manualCropDirty: boolean = false
  private manualCrop: KomaReaderManualCrop = new KomaReaderManualCrop()
  private pausedCropChapters: Set<string> = new Set()
  @Local private authentication: SourceAuthenticationRequest | null = null
  @Local private authenticationShown: boolean = false
  @Local private webChallengeShown: boolean = false
  @Local private presentedWebChallenge: ReaderSourceWebChallenge | null = null
  private webChallengeVerified: boolean = false

  @Monitor('webChallenge', 'routeActive', 'labVisibility.foreground')
  private syncWebChallenge(): void {
    const request = this.webChallenge
    const active = this.routeActive && this.labVisibility.foreground && !this.readerClosed
    if (this.presentedWebChallenge !== null) {
      if (!active || request !== this.presentedWebChallenge || !request.current()) this.dismissWebChallenge(false)
      return
    }
    if (request === null || !active) return
    if (!request.current()) { this.onWebChallengeFinished(request, false); return }
    this.presentedWebChallenge = request
    this.webChallengeVerified = false
    this.webChallengeShown = true
  }

  private dismissWebChallenge(verified: boolean): void {
    if (!this.webChallengeShown) return
    this.webChallengeVerified = verified
    this.webChallengeShown = false
  }

  private finishWebChallengeDismissal(): void {
    const request = this.presentedWebChallenge
    this.presentedWebChallenge = null
    if (request !== null) this.onWebChallengeFinished(request, this.webChallengeVerified && request.current())
  }

  private requestSourceAuthentication(sourceId: string, unit: ReaderUnitKey, current: () => boolean,
    reopenCatalog: boolean = false): Promise<boolean> {
    const session = this.session
    const adapter = this.adapter
    if (session === null || adapter === null || this.readerClosed || !this.routeActive || !current()) return Promise.resolve(false)
    return new Promise<boolean>((resolve: (value: boolean) => void): void => {
      let settled = false
      const active = (): boolean => !settled && !this.readerClosed && this.routeActive && this.labVisibility.foreground &&
        this.session === session && this.adapter === adapter && current()
      const finish = (value: boolean): void => { if (!settled) { settled = true; resolve(value) } }
      this.authentication?.cancel()
      this.authentication = new SourceAuthenticationRequest(sourceId, active,
        async (): Promise<void> => {
          if (!active()) { finish(false); return }
          if (reopenCatalog) {
            adapter.invalidateAuthenticationCatalog(unit)
            const anchor = session.snapshot().anchor
            const page = anchor !== null && anchor.unit.equals(unit) ? anchor.sourceIndexHint : 0
            try { await session.open(unit.copy(), page) } finally { finish(false) }
          } else finish(true)
        }, (): void => { finish(false) })
    })
  }

  private async recoverCatalogFailure(): Promise<void> {
    const session = this.session
    const adapter = this.adapter
    if (session === null || adapter === null || this.chapterRequest) return
    const missing = adapter.catalogMissingTarget()
    // The first install prompt can succeed before Reader mounts. If the
    // next page query fails, the session only knows the placeholder index.
    const recovery = missing ?? this.serverPageRecovery ?? (this.productionEntry && session.snapshot().unit === null &&
      suwayomiDownloadIdentity(this.unitKey.work, this.unitKey.unit) ? this.unitKey.copy() : null)
    if (recovery) {
      const cancel = new ReaderCancellation()
      this.chapterRequest = cancel
      const active = (): boolean => this.chapterRequest === cancel && !cancel.isCancelled() && !this.readerClosed &&
        this.routeActive && this.labVisibility.foreground && this.session === session && this.adapter === adapter &&
        session.snapshot().error.length > 0
      try {
        if (missing && !await this.installServerSource(missing, active, cancel)) return
        if (!active()) return
        // Keep the original position even if installation succeeds and a
        // separate network failure prevents the first page-list request.
        this.serverPageRecovery = recovery
        await adapter.prepare(recovery, cancel)
        const config = adapter.sessionConfig(recovery)
        if (active() && config) {
          this.serverPageRecovery = null
          this.serverPageFailure = ''
          await session.open(recovery, this.recoveredServerPage(config))
        }
      } catch (_error) {
        if (active()) {
          this.serverPageRecovery = recovery.copy()
          // prepare() can fail before session.open() publishes a new snapshot.
          // Replace the old install action and message together in that case.
          this.serverPageFailure = adapter.catalogMissingTarget() ? '' :
            adapter.catalogFailureMessage() || AppStrings.get('manga_detail_chapter_pages_load_failed')
        }
      } finally {
        if (this.chapterRequest === cancel) this.chapterRequest = null
      }
      return
    }
    const sourceId = adapter.catalogAuthenticationSource()
    const target = adapter.catalogAuthenticationTarget()
    if (sourceId.length === 0 || target === null) { await session.retry(); return }
    const current = (): boolean => this.session === session && this.adapter === adapter &&
      adapter.catalogAuthenticationTarget()?.equals(target) === true && session.snapshot().error.length > 0
    if (await this.requestSourceAuthentication(sourceId, target, current) && current()) await session.retry()
  }
  @Local private filterSheetHeight: number = 0
  @Computed
  private get filterPreviewDetent(): SheetSize | number {
    const windowHeight = this.safeArea.windowSizeVp.height
    if (this.filterSheetHeight <= 0 || windowHeight <= 0) return SheetSize.MEDIUM
    // Keep the manga visible while selecting swatches; the list can still scroll or expand.
    return Math.min(this.filterSheetHeight, Math.floor(windowHeight * READER_FILTER_PREVIEW_MAX_HEIGHT_RATIO))
  }
  @Local private readerFilterPreview: boolean = false
  @Local private hostPreferences: ReaderPreferences | null = null
  private hdrAvailable: boolean = false
  @Local private tapZonePreviewRevision: number = 0
  @Local private bookmarkTab: number = 0
  @Local private pickerHeader: number = KOMA_MODAL_TABS_HEADER_HEIGHT
  @Local private bookmarkScrolled: boolean = false
  @Local private chaptersScrolled: boolean = false
  @Local private chapterPickerShown: boolean = false
  @Local private commentsShown: boolean = false
  @Local private commentsTarget?: SourceCommentsTarget = undefined
  @Local private chapterChoices: KomaReaderLabChapterChoice[] = []
  @Local private chapterPickerKind: '' | 'chapters' | 'contents' = ''
  @Local private currentChapterUnit: string = ''
  @Local private readingChapterIndex: number = -1
  @Local private readingChapterTotal: number = 0
  @Local private chapterPickerSelected: number = -1
  private unitKey: ReaderUnitKey = new ReaderUnitKey('', '', '')
  private initialPageIndex: number = 0
  // onShown can precede the custom navigation proxy's completion. Preserve
  // the existing system bar, orientation and direction prompt handoff.
  @Computed
  private get entryReady(): boolean {
    return this.routeTransition.ready() && this.readButtonTransition?.active !== true
  }

  private trialWindow: ReaderTrialWindow = new ReaderTrialWindow(null, true,
    undefined, (): boolean => !this.readerClosed && this.routeActive && this.labVisibility.foreground && this.entryReady)
  private statusBarContrast: KomaReaderStatusBarContrast = new KomaReaderStatusBarContrast()
  private readerChromeVisible: boolean = false
  private readerInteractionBusy: boolean = false
  private sampleStatusBarContrast = async (current: () => boolean): Promise<void> => {
    if (!current() || !this.ownsReadingStatusBar() || this.readerInteractionBusy) return
    const session = this.session
    const presentation = this.trialWindow.presentation
    const lightIcons = await sampleReaderStatusBarLightIcons(this.getUIContext(), READER_SURFACE_SNAPSHOT_ID,
      this.safeArea.topAvoidHeight, presentation.lightIcons)
    const ownsStatusBar = (): boolean => this.session === session && this.ownsReadingStatusBar()
    if (!current() || !ownsStatusBar() || this.readerInteractionBusy || lightIcons === presentation.lightIcons) return
    // Use the current window lease so the source page still restores its
    // original status-bar properties on return.
    await presentation.requestVisible(true, lightIcons, ownsStatusBar)
  }
  private screenOrientation: KomaReaderScreenOrientation = new KomaReaderScreenOrientation()
  private keepScreenOn: ReaderKeepScreenOn | null = null
  private imageSave: ReaderImageSaveHost | null = null
  private imageShare: ReaderImageShareHost | null = null
  private adapter: KomaReaderLabAdapter | null = null
  @Local private enhancementWidthPx: number = 0
  @Local private enhancementHeightPx: number = 0
  private measuredPageSizes: Map<number, ReaderImagePixelSize> = new Map()
  private chapterRequest: ReaderCancellation | null = null
  private managerRequest: ReaderCancellation | null = null
  private serverPageRecovery: ReaderUnitKey | null = null
  @Local private serverPageFailure: string = ''
  private chapterProbeUsed: boolean = false
  private readerClosed: boolean = false
  private initialization: ReaderCancellation | null = null
  private input: ReaderInputPort = new ReaderInputPort()
  private volumeInput: ReaderInputPort = new ReaderInputPort()
  private volumeInputConnection: number = 0
  private volumeKeys: ReaderVolumeKeys = new ReaderVolumeKeys(this.volumeInput)
  private volumeTurnVSync: KomaReaderTurnVSync = new KomaReaderTurnVSync()
  private smartKey: ReaderSmartKeyNavigation = new ReaderSmartKeyNavigation((next: boolean): void => {
    if (this.smartKeyAdmitted()) this.input.move(next ? 'next' : 'previous')
  })
  private gazePageTurn: GazePageTurnController = new GazePageTurnController(
    (): boolean => !this.turnAssistMenuShown && this.input.move('next'), (): boolean => this.gazeAdmitted())
  // Toolbar choices are for this reading session; the stored gaze setting
  // remains the default. The Kit owns the actual auto-read timer.
  @Local private gazeTurnOverride: boolean | null = null
  @Local private autoReadStopRevision: number = 0
  @Local private autoScrollEnabled: boolean = false
  @Local private autoScrollSpeed: number = 66
  @Local private skipReadChapters: boolean = false
  @Local private pageImageActionBusy: boolean = false
  private turnAssistMenuShown: boolean = false
  @Local private gazeUiState: GazeTurnUiState = {
    tracking: false, phase: GazePhase.CALIBRATING, errorMessage: null
  }
  private preferencesStore: ReaderPreferencesStore | null = null
  private preferenceWrites: Promise<void> = Promise.resolve()
  private chapterPickerTarget: ReaderUnitKey | null = null
  private chapterPickerTargetPage: number | undefined = undefined
  private chapterChoiceIdentity: string = ''
  @Local private chapterCatalogIncomplete: boolean = false
  @Local private observedCatalogUnit: ReaderUnitKey | null = null
  private observedSourceSignature: string = ''
  private chapterPickerScroller: ListScroller = new ListScroller()
  private hostActionDispatch: ReaderHostActions = new ReaderHostActions(
    [new ReaderHostAction('manga_detail', AppStrings.get('reader_action_return_to_detail'), true, false, false, 'detail')],
    (id: string, source: ReaderUnitKey, navigation: number, sourceIndex: number): void => {
      this.openMangaDetail(id, source, navigation, sourceIndex)
    })

  private chapterPickerSavedUnit: string = ''
  private chapterPickerSavedCatalog: string = ''
  private chapterPickerVisibleIndex: number = 0
  private chapterPickerFirstIndex: number = 0
  private chapterPickerFirstY: number = 0
  private chapterPickerPositionReady: boolean = false
  private chapterPickerOpening: boolean = false
  private chapterPickerLayoutRevision: number = 0
  private chapterPickerMeasureFailed: boolean = false

  private hasChapterPickerPosition(): boolean {
    return this.chapterPickerSavedUnit === this.currentChapterUnit &&
      this.chapterPickerSavedCatalog === this.chapterChoiceIdentity
  }

  private chapterPickerInitialIndex(): number {
    if (this.hasChapterPickerPosition()) return this.chapterPickerFirstIndex
    return Math.max(0, this.chapterPickerSelected)
  }

  private restoreChapterPickerPosition(): void {
    this.chapterPickerPositionReady = false
    this.chapterPickerVisibleIndex = this.chapterPickerInitialIndex()
    const unit = this.currentChapterUnit
    const catalog = this.chapterChoiceIdentity
    const restore = this.hasChapterPickerPosition()
    const index = this.chapterPickerInitialIndex()
    const y = restore ? this.chapterPickerFirstY : 0
    const revision = ++this.chapterPickerLayoutRevision
    this.getUIContext().postFrameCallback(new KomaReaderAfterLayout((): void => {
      if (revision !== this.chapterPickerLayoutRevision || !this.chapterPickerShown || this.readerClosed ||
        unit !== this.currentChapterUnit || catalog !== this.chapterChoiceIdentity) return
      this.chapterPickerScroller.scrollToIndex(index, false, ScrollAlign.START,
        { extraOffset: LengthMetrics.vp(-y) })
      this.getUIContext().postFrameCallback(new KomaReaderAfterLayout((): void => {
        if (revision !== this.chapterPickerLayoutRevision || !this.chapterPickerShown || this.readerClosed ||
          unit !== this.currentChapterUnit || catalog !== this.chapterChoiceIdentity) return
        // Native START alignment includes List content padding. Correct from
        // the measured row position rather than baking that padding into math.
        const rect = this.chapterPickerItemRect(index)
        if (restore && rect !== undefined && rect.height > 0) this.chapterPickerScroller.scrollBy(0, rect.y - y)
        this.chapterPickerPositionReady = !this.chapterPickerOpening
      }))
    }))
  }

  private chapterPickerItemRect(index: number): RectResult | undefined {
    try {
      const rect = this.chapterPickerScroller.getItemRect(index)
      this.chapterPickerMeasureFailed = false
      return rect
    } catch (_error) {
      if (!this.chapterPickerMeasureFailed) {
        DiagnosticLogger.warn('reader', 'chapter_picker_measure_failed', 'reason=unavailable')
        this.chapterPickerMeasureFailed = true
      }
      return undefined
    }
  }

  private rememberChapterPickerPosition(index: number): void {
    if (!this.chapterPickerShown || !this.chapterPickerPositionReady || index < 0) return
    const rect = this.chapterPickerItemRect(index)
    if (rect === undefined || rect.height <= 0) return
    this.chapterPickerSavedUnit = this.currentChapterUnit
    this.chapterPickerSavedCatalog = this.chapterChoiceIdentity
    this.chapterPickerFirstIndex = index
    this.chapterPickerFirstY = rect.y
  }

  private readerPreloadDepth(observedUnit?: ReaderUnitKey): number {
    const depth = this.hostPreferences?.preloadPages ?? this.readerMode.preloadPages
    const wifiOnly = this.hostPreferences?.preloadWifiOnly ?? this.readerMode.preloadWifiOnly
    if (!wifiOnly || this.preloadNetworkWifi) return depth
    const unit = observedUnit ?? this.session?.snapshot().unit?.key
    return unit === undefined || this.adapter?.unitUsesRemoteImages(unit) === true ? 0 : depth
  }

  aboutToAppear(): void {
    this.hdrAvailable = readerHdrBrightnessAvailable(this.getUIContext().getHostContext())
    this.volumeInputConnection = this.volumeInput.connect((intent: ReaderMoveIntent): boolean => this.moveFromVolumeKey(intent))
    // Warm the automation policy cache here so the first post-read cleanup
    // never performs its two native preference calls inside a scroll window.
    void new LibraryAutomationPreferencesStore(
      this.getUIContext().getHostContext() as common.UIAbilityContext).load().catch((): void => {})
    this.preloadNetworkMonitor = new ReaderPreloadNetworkMonitor((wifi: boolean): void => {
      this.preloadNetworkWifi = wifi
      this.session?.setPreloadDepth(this.readerPreloadDepth())
    })
    this.gazePageTurn.onStateChange((state: GazeTurnUiState): void => { this.gazeUiState = state })
    this.initializeReader()
  }

  @Monitor('request')
  private onEntryRequestChanged(): void {
    if (!this.productionEntry) return
    this.volumeTurnVSync.close()
    this.initialization?.cancel()
    this.session?.close()
    this.adapter?.close()
    this.cancelChapterRequest()
    this.readerSettingsSheetShown = false
    this.chapterPickerShown = false
    this.commentsShown = false
    this.initializeReader()
  }

  @Monitor('closeRequestId')
  private onExternalCloseRequest(): void {
    if (!this.productionEntry || this.closeRequestId === this.observedCloseRequestId) return
    this.observedCloseRequestId = this.closeRequestId
    this.closeReader()
  }

  private initializeReader(): void {
    this.retirePreview()
    this.serverPageRecovery = null
    this.serverPageFailure = ''
    // A slow chapter refresh must not replace a visible page with a spinner.
    this.previewVisible = this.entryPreviewUri.length > 0
    this.gazePageTurn.stopTracking()
    this.gazeTurnOverride = null
    this.turnAssistMenuShown = false
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    if (!this.productionEntry && !context.applicationInfo.debug) return
    this.observedCloseRequestId = this.closeRequestId
    this.error = ''
    this.seriesOverrideActive = false
    this.measuredPageSizes.clear()
    this.preferenceEditRevision += 1
    this.initialFormat = undefined
    this.onWorkDisplayChange(null)
    this.sessionEnhancement = null
    this.checkedEnhancementModel = ''
    this.usableEnhancementModel = ''
    this.enhancementModelCheck += 1
    this.observedCatalogUnit = null
    this.pageBookmarks = []
    this.bookmarkMenuAnchor = null
    this.bookmarkPageIndex = -1
    this.pendingBookmark = undefined
    this.manualCropTarget = null
    this.manualCropDirty = false
    this.manualCropSaving = false
    this.manualCrop = new KomaReaderManualCrop()
    this.pausedCropChapters.clear()
    this.manualCropRevision = 0
    this.observedSourceSignature = ''
    this.initialization?.cancel()
    this.surfaceEntries = []
    if (this.request.readingChrome) this.session = null
    this.readerClosed = false
    this.cancelDirectionTimer()
    this.entryDirectionShown = false
    this.entryDirectionPending = false
    this.preparingEntryPreferences = false
    // A replaced entry is a new reading session, even when this component is retained.
    this.translationAutoEnabled = false
    this.autoScrollEnabled = false
    this.translationRequestedPages = []
    this.translationHiddenPages = []
    this.translationAutoFailedPages = []
    this.translationBusyPage = -1
    this.translationErrorPage = -1
    this.translationCurrentIndex = -1
    this.refreshTranslationPresentation()
    this.translationUnit = null
    this.translationProjectId = ''
    this.translationRevision += 1
    void this.reloadTranslationSettings()
    try {
      // Match the shared ReaderThumbnailRail tile's image height in physical pixels.
      const thumbnailHeightPx = Math.ceil(this.getUIContext().vp2px(118))
      const adapter = new KomaReaderLabAdapter(context.filesDir, context.cacheDir, thumbnailHeightPx,
        this.catalogHost, context, this.productionEntry,
        (): string => this.hostPreferences?.cropStrength ?? 'standard',
        (): boolean => readerRemotePreloadAllowed(this.hostPreferences?.preloadWifiOnly === true),
        () => effectiveBannerFilter(this.hostPreferences?.bannerFilter, this.hostPreferences?.bannerFilterOverride))
      this.adapter = adapter
      adapter.manualCropRule = (page: ReaderPage) => this.manualCropMode() && !this.pausedCropChapters.has(page.unit.unit)
        ? this.manualCrop.rule(page.unit.unit, page.key) : undefined
      adapter.automaticCropEnabled = (): boolean => !this.manualCropMode() || this.manualCropRevision === 0 ||
        (this.hostPreferences?.trimPageMarginsEnabled ?? this.readerMode.trimPageMarginsEnabled)
      if (this.productionEntry) {
        adapter.beginImageHealthObservation = (sourceId: string): (() => void) | undefined =>
          beginSourceHealthObservation(sourceId, 'reading')
      }
      adapter.onPageSize = (unit: ReaderUnitKey, pageCount: number, index: number, width: number, height: number): void => {
        this.onMeasuredPageSize(unit, pageCount, index, width, height)
      }
      adapter.onAuthenticationRequested = (sourceId: string, unit: ReaderUnitKey, current: () => boolean,
        reopen: boolean): Promise<boolean> => this.requestSourceAuthentication(sourceId, unit, current, reopen)
      this.imageSave = new ReaderSystemImageSaveHost(context)
      this.imageShare = new KomaReaderLabImageShareHost(context, adapter)
      this.unitKey = adapter.initialKey(this.request.work, this.request.unit)
      this.initialPageIndex = this.request.pageIndex
      const enhancement = new KomaReaderSuperResolutionProvider(context, adapter,
        (): KomaReaderSuperResolutionConfiguration => this.superResolutionConfiguration(),
        (page: ReaderPage, path: string) => adapter.cropSource(page, path),
        undefined, (page: ReaderPage, cancellation: ReaderCancellation): Promise<ReaderAsset> =>
          adapter.load(page, 'original', cancellation, false),
        (page: ReaderPage, viewport: KomaReaderSuperResolutionViewport): number => this.autoEnhancementWidth(page, viewport))
      const translation = new KomaReaderTranslationProvider(context, enhancement,
        (page: ReaderPage): KomaReaderTranslationConfiguration => this.translationConfiguration(page),
        (page: ReaderPage, path: string) => adapter.cropSource(page, path), undefined,
        (page: ReaderPage, cancellation: ReaderCancellation): Promise<ReaderAsset> => adapter.load(page, 'original', cancellation, false))
      this.translationProvider = translation
      const session = new KomaReaderPagedSession(adapter, translation, adapter, adapter)
      adapter.skipChapter = (work: string, chapter: string): boolean =>
        this.skipReadChapters && this.isChapterRead(work, chapter)
      adapter.automaticPaging = (): boolean => this.hostPreferences?.pageMode === 'auto_page'
      adapter.onAutomaticPageSize = (page: ReaderPage): void => { session.reportAutomaticPageSize(page) }
      adapter.onSequenceReady = (): void => {
        session.refreshAdjacency()
        const unit = session.snapshot().unit?.key
        if (unit !== undefined) {
          if (this.chapterPickerShown) this.syncChapterChoices(unit)
          else this.syncChapterControls(unit)
        }
      }
      if (this.request.readingChrome) {
        this.trialWindow.open(context)
        // Keep one owner for this route. Recapturing after a book switch
        // would save the previous book's forced-on value as the app default.
        if (this.keepScreenOn === null) this.keepScreenOn = new ReaderKeepScreenOn(context)
        void this.initializeSession(context, session)
      } else {
        this.session = session
        this.surfaceEntries = [new KomaReaderSessionEntry(++this.surfaceGeneration, session,
          this.unitKey.copy(), this.initialPageIndex)]
      }
    } catch (error) {
      DiagnosticLogger.exception('reader', 'initialize_failed', error as Error)
      this.retirePreview()
      this.error = 'reader_lab_library_unavailable'
    }
  }

  private async initializeSession(context: common.UIAbilityContext, session: ReaderPagedSession): Promise<void> {
    const cancellation = new ReaderCancellation()
    this.initialization?.cancel()
    this.initialization = cancellation
    try {
      const preferencesStore = new ReaderPreferencesStore(context)
      const work = this.unitKey.work
      const formatRead = this.productionEntry ? preferencesStore.loadEntryFormatForComic(work)
        .catch((): ReaderEntryFormat => {
          DiagnosticLogger.warn('reader_format_auto', 'read_decision_failed', 'keep_default=true')
          return 'default'
        }) : undefined
      if (cancellation.isCancelled() || this.readerClosed) return
      if (this.productionEntry) await this.prepareInitial()
      if (cancellation.isCancelled() || this.readerClosed) return
      if (this.previewVisible && !this.previewMatches()) this.retirePreview()
      this.preparingEntryPreferences = true
      const initial = this.catalogHost?.initial(work, this.unitKey.unit)
      const savedFormat = await formatRead
      if (cancellation.isCancelled() || this.readerClosed) return
      const initialFormat = savedFormat ?? (this.productionEntry ? await readerSessionFormatForOpen(initial ?? undefined) : undefined)
      if (cancellation.isCancelled() || this.readerClosed) return
      const preferences = this.productionEntry
        ? await preferencesStore.loadForComic(this.unitKey.work, initialFormat) :
        await preferencesStore.load()
      let bookModeOverride = false
      if (this.productionEntry) {
        this.initialFormat = initialFormat
        this.seriesOverrideActive = await preferencesStore.hasBookOverride(work)
        bookModeOverride = await preferencesStore.hasBookModeOverride(work)
        const crop = await preferencesStore.loadManualCropForComic(work).catch((): KomaReaderManualCrop => {
          DiagnosticLogger.warn('reader', 'manual_crop_load_failed', '[KomaReader] manual_crop_load_failed')
          return new KomaReaderManualCrop()
        })
        if (cancellation.isCancelled() || this.readerClosed || this.unitKey.work !== work) return
        this.manualCrop = crop
        this.manualCropRevision = crop.hasAnyRules() ? 1 : 0
      }
      if (cancellation.isCancelled() || this.readerClosed) return
      this.preferencesStore = preferencesStore
      const column = this.readInitialColumn(this.unitKey.work, this.unitKey.unit)
      preferences.columnMode = column
      this.hostPreferences = preferences
      this.onWorkDisplayChange(preferences.displaySettings)
      this.refreshEnhancementModel()
      if (cancellation.isCancelled() || this.readerClosed) return
      if (this.request.progressReadWrite && !this.request.pageIndexProvided) {
        this.initialPageIndex = this.readInitialPage(this.unitKey.work, this.unitKey.unit)
      }
      if (cancellation.isCancelled() || this.readerClosed) return
      if (this.productionEntry) {
        const mark = this.catalogHost?.pageBookmark
        try {
          this.bookmarkStore = await openUserDataDatabase(context)
          if (cancellation.isCancelled() || this.readerClosed) return
          this.reloadPageBookmarks()
          if (mark !== undefined) {
            // Resolve against the prepared catalog (including deferred archives) before
            // mounting ReaderSurface. No intermediate page can become an observation.
            await this.adapter?.prepare(this.unitKey, cancellation)
            if (cancellation.isCancelled() || this.readerClosed) return
            this.initialPageIndex = this.resolveBookmarkTarget(mark, this.unitKey)
            if (this.initialPageIndex < 0) {
              this.bookmarkToast('page_bookmark_missing')
              this.closeReader()
              return
            }
            if (this.catalogHost) this.catalogHost.pageBookmark = undefined
          }
        } catch (_) {
          if (cancellation.isCancelled() || this.readerClosed) return
          if (mark !== undefined) {
            this.bookmarkToast('page_bookmark_missing')
            this.closeReader()
            return
          }
        }
      }
      session.setPolicy(KomaReaderInitialPolicy.resolve(preferences, column, this.request))
      this.entryDirectionPending = this.productionEntry && initialFormat === undefined && !bookModeOverride &&
        readerPreferencesAllowFormatDetection(preferences)
      if (this.productionEntry && savedFormat === undefined && initialFormat !== undefined && !bookModeOverride) {
        this.rememberEntryFormat(initialFormat)
      }
      this.session = session
      this.watchPreviewFailure(session)
      this.surfaceEntries = [new KomaReaderSessionEntry(++this.surfaceGeneration, session,
        this.unitKey.copy(), this.initialPageIndex)]
      this.syncKeepScreenOn()
      this.syncVolumeKeys()
      this.syncEyeGazePageTurn()
    } catch (_error) {
      if (cancellation.isCancelled() || this.readerClosed) return
      DiagnosticLogger.warn('reader', 'initial_policy_unavailable', '[KomaReaderLab] initial_policy_unavailable')
      this.closeReader()
    } finally {
      if (this.initialization === cancellation) this.initialization = null
    }
  }

  private cancelDirectionTimer(): void {
    if (this.directionTimer >= 0) clearTimeout(this.directionTimer)
    this.directionTimer = -1
  }

  /** Announce the applied policy only after the entry's direction is settled. */
  @Monitor('routeActive', 'entryReady', 'labVisibility.foreground', 'session', 'entryDirectionPending')
  private showEntryDirection(): void {
    const session = this.session
    if (!this.routeActive || !this.labVisibility.foreground) this.cancelDirectionTimer()
    if (!this.productionEntry || !this.routeActive || !this.labVisibility.foreground || !this.entryReady ||
      this.readerClosed || this.entryDirectionPending || this.entryDirectionShown || session === null) return
    this.entryDirectionShown = true
    if (this.catalogHost?.randomEntry && this.adapter) {
      const unit = this.unitKey
      const title = this.adapter.workTitle(unit).trim()
      const chapter = this.adapter.chapterTitle(unit).trim()
      const message = [title, chapter].filter((line: string): boolean => line.length > 0).join('\n')
      if (message) {
        try {
          // Allow the system toast to finish dismissing before announcing the applied direction.
          this.getUIContext().getPromptAction().showToast(komaToastOptions({ message, duration: 2400 }))
          this.directionTimer = setTimeout((): void => {
            this.directionTimer = -1
            if (this.session === session && this.unitKey.equals(unit)) this.announceDirection()
          }, 2900)
          return
        } catch (error) {
          DiagnosticLogger.exception('reader', 'random_entry_toast_failed', error as Error)
        }
      }
    }
    this.announceDirection()
  }

  private announceDirection(): void {
    const session = this.session
    if (!session || this.readerClosed || !this.routeActive || !this.labVisibility.foreground || !this.entryReady) return
    const direction = KomaReaderPreferenceBridge.directionChoice(session.snapshot().policy)
    try {
      this.getUIContext().getPromptAction().showToast(komaToastOptions({
        message: AppStrings.get(readerControlDirectionLabelKey(direction)),
        duration: 1600,
      }))
      DiagnosticLogger.info('reader_format_auto', 'direction_toast', `direction=${direction}`)
    } catch (error) {
      DiagnosticLogger.exception('reader', 'entry_direction_toast_failed', error as Error)
    }
  }

  private entryLoadingLabel(): string {
    if (this.webChallenge !== null) return AppStrings.get('reader_entry_loading_verification')
    if (this.preparingEntryPreferences) return AppStrings.get('reader_entry_loading_settings')
    return AppStrings.get('reader_entry_loading_' + this.entryStage)
  }

  private resolveTapZone(x: number, y: number, _layout: ReaderLayout): ReaderTapAction {
    if (this.readerClosed || !this.readerMode.hydrated || !this.routeActive ||
      !this.labVisibility.foreground || this.session === null) return 'none'
    const action = resolveReaderTapZoneAction(
      normalizeReaderTapZonePreset(this.hostPreferences?.tapZonePreset ?? this.readerMode.tapZonePreset),
      normalizeReaderTapZoneInvert(this.hostPreferences?.tapZoneInvert ?? this.readerMode.tapZoneInvert), x, y, 1, 1)
    return action === 'center' ? 'menu' : action
  }

  /** Koma owns fullscreen preference semantics; reader-kit only sequences the window lease. */


  aboutToDisappear(): void {
    this.retirePreview()
    this.statusBarContrast.cancel()
    this.preloadNetworkMonitor?.dispose()
    this.preloadNetworkMonitor = null
    this.releaseEnhancementInteraction()
    this.translationAutoEnabled = false
    this.translationSettingsGeneration += 1
    this.cancelDirectionTimer()
    this.readerClosed = true
    this.authentication?.cancel()
    this.authentication = null
    this.readerSettingsSheetShown = false
    this.manualCropTarget = null
    this.chapterPickerShown = false
    this.commentsShown = false
    this.chapterPickerTarget = null
    this.initialization?.cancel()
    this.volumeKeys.close()
    this.volumeInput.disconnect(this.volumeInputConnection)
    this.smartKey.close()
    this.gazePageTurn.dispose()
    this.cancelChapterRequest()
    this.adapter?.close()
    void this.keepScreenOn?.close()
    this.keepScreenOn = null
    if (this.request.readingChrome) {
      void this.restoreScreenOrientation()
      this.trialWindow.close()
    }
  }

  private restoreScreenOrientation(): Promise<void> {
    return this.screenOrientation.apply(this.getUIContext().getHostContext() as common.UIAbilityContext, 'system')
  }

  @Monitor('routeActive', 'entryReady', 'hostPreferences', 'labVisibility.foreground')
  private syncScreenOrientation(): void {
    if (!this.productionEntry || this.readerClosed || !this.request.readingChrome) return
    if (!this.routeActive) {
      void this.restoreScreenOrientation()
      return
    }
    if (!this.labVisibility.foreground || !this.entryReady) return
    const orientation = this.hostPreferences?.screenOrientation ?? 'system'
    void this.screenOrientation.apply(this.getUIContext().getHostContext() as common.UIAbilityContext, orientation)
  }

  @Monitor('entryReady', 'routeActive')
  private replayRouteWindowAdmission(): void {
    if (!this.readerClosed && this.routeActive && this.labVisibility.foreground && this.entryReady) {
      // open() retires its started flag while the root transition is pending.
      // Re-admit that same lease; replay alone would remain blocked by it.
      this.trialWindow.open(this.getUIContext().getHostContext() as common.UIAbilityContext)
    }
  }

  private showsCornerIndicators(): boolean {
    return this.productionEntry && this.request.readingChrome && !this.readerClosed &&
      this.routeActive && this.labVisibility.foreground && this.entryReady && this.session !== null &&
      !this.trialWindow.statusBarVisible() && this.safeArea.systemTopAvoidHeight === 0 && !this.readerChromeVisible &&
      !this.inputLocked && !this.authenticationShown && !this.readerSettingsSheetShown && this.manualCropTarget === null &&
      !this.chapterPickerShown && !this.commentsShown && this.presentedWebChallenge === null &&
      ((this.hostPreferences?.showReaderClock ?? this.readerMode.showReaderClock) ||
        (this.hostPreferences?.showReaderBattery ?? this.readerMode.showReaderBattery))
  }

  private ownsReadingStatusBar(): boolean {
    return this.productionEntry && this.request.readingChrome && !this.readerClosed &&
      this.routeActive && this.labVisibility.foreground && this.entryReady && this.session !== null &&
      !(this.hostPreferences?.fullscreen ?? this.readerMode.fullscreen) && !this.readerChromeVisible &&
      !this.inputLocked && !this.authenticationShown && !this.readerSettingsSheetShown && this.manualCropTarget === null &&
      !this.chapterPickerShown && !this.commentsShown && this.presentedWebChallenge === null &&
      this.safeArea.topAvoidHeight > 0
  }

  @Monitor('hostPreferences', 'readerMode.fullscreen', 'routeActive', 'entryReady',
    'labVisibility.foreground', 'safeArea.topAvoidHeight', 'inputLocked', 'authenticationShown',
    'readerSettingsSheetShown', 'manualCropTarget', 'chapterPickerShown', 'commentsShown', 'presentedWebChallenge')
  private updateStatusBarContrast(): void {
    if (this.ownsReadingStatusBar() && !this.readerInteractionBusy) {
      this.statusBarContrast.request(this.sampleStatusBarContrast)
    } else {
      this.statusBarContrast.cancel()
    }
  }

  @Monitor('routeActive')
  private yieldCoveredReaderSystemBar(): void {
    if (!this.request.readingChrome || this.readerClosed || this.routeActive) return
    // Covering Reader does not end its window lease. Retire its queued colors
    // through that same owner; returning Reader presents its chrome again.
    const color = optionalColor(ThemeConstants.TEXT_PRIMARY)
    const properties: window.SystemBarProperties = {}
    if (color !== undefined) {
      // ColorMetrics.color is rgba(...); Window accepts hexadecimal colors.
      properties.statusBarContentColor = '#' + [color.red, color.green, color.blue]
        .map((channel: number): string => channel.toString(16).padStart(2, '0')).join('')
      properties.isStatusBarLightIcon = color.red + color.green + color.blue >= 384
    }
    void this.trialWindow.presentation.request(true, properties,
      (): boolean => !this.readerClosed && !this.routeActive, true)
      .catch((): void => { DiagnosticLogger.warn('reader', 'covered_status_bar_failed', '[KomaReader] covered_status_bar_failed') })
  }

  @Monitor('routeActive', 'labVisibility.foreground', 'readerMode.hydrated', 'readerMode.keepScreenAwake',
    'readerSettingsSheetShown', 'chapterPickerShown', 'authenticationShown')
  syncKeepScreenOn(): void {
    this.keepScreenOn?.setActive(this.request.readingChrome && this.session !== null && this.routeActive &&
      this.labVisibility.foreground && this.readerMode.hydrated && !this.authenticationShown && !this.readerSettingsSheetShown && !this.chapterPickerShown &&
      (this.hostPreferences?.keepScreenAwake ?? this.readerMode.keepScreenAwake))
  }

  private closeReader(): void {
    this.rememberDisplayedPage()
    this.statusBarContrast.cancel()
    this.releaseEnhancementInteraction()
    this.translationAutoEnabled = false
    this.translationSettingsGeneration += 1
    this.cancelDirectionTimer()
    this.readerClosed = true
    this.readerSettingsSheetShown = false
    this.manualCropTarget = null
    this.chapterPickerShown = false
    this.commentsShown = false
    this.chapterPickerTarget = null
    this.initialization?.cancel()
    this.volumeKeys.close()
    this.smartKey.close()
    this.gazePageTurn.stopTracking()
    this.cancelChapterRequest()
    void this.keepScreenOn?.close()
    if (this.request.progressReadWrite) this.flushObserved()
    const orientationRestored = this.restoreScreenOrientation()
    if (this.productionEntry) {
      void this.preferenceWrites.then(async (): Promise<void> => {
        await orientationRestored
        await this.trialWindow.close()
        this.onClose()
      })
    } else {
      this.onClose()
    }
  }

  @Monitor('routeActive', 'labVisibility.foreground', 'readerMode.hydrated',
    'readerMode.volumeKeyNavigationEnabled', 'readerMode.volumeKeyBehavior', 'readerSettingsSheetShown', 'authenticationShown',
    'chapterPickerShown', 'commentsShown', 'session', 'inputLocked', 'manualCropTarget')
  syncVolumeKeys(): void {
    const enabled = this.request.volumeKeysOverride ??
      (this.hostPreferences?.volumeKeyNavigationEnabled ?? this.readerMode.volumeKeyNavigationEnabled)
    const active = this.volumeKeys.setActive(!this.readerClosed && !this.inputLocked && this.request.readingChrome && this.session !== null &&
      this.routeActive && this.labVisibility.foreground && this.readerMode.hydrated &&
      !this.authenticationShown && !this.readerSettingsSheetShown && this.manualCropTarget === null &&
      !this.chapterPickerShown && !this.commentsShown && enabled,
      (this.hostPreferences?.volumeKeyBehavior ?? this.readerMode.volumeKeyBehavior) === 'up_next_down_previous')
    if (active) {
      this.volumeTurnVSync.prepare()
    } else {
      this.volumeTurnVSync.close()
    }
  }

  private moveFromVolumeKey(intent: ReaderMoveIntent): boolean {
    if (!this.input.move(intent)) return false
    const animated = this.request.pageTurnAnimationOverride ??
      (this.hostPreferences?.pageTurnAnimation ?? this.readerMode.pageTurnAnimation)
    if (!animated) return true
    const layout = this.session?.displayPolicyForUnit(this.observedCatalogUnit ?? this.unitKey)?.layout ??
      this.session?.snapshot().policy.layout
    if (layout !== undefined && layout !== 'continuous') this.volumeTurnVSync.start()
    return true
  }

  private gazeRequested(): boolean {
    return this.gazeTurnOverride ??
      (this.hostPreferences?.eyeGazePageTurnEnabled ?? this.readerMode.eyeGazePageTurnEnabled)
  }

  private smartKeyAdmitted(): boolean {
    return this.membership.hasProAccess() && !this.readerClosed && !this.inputLocked &&
      this.request.readingChrome && this.session !== null && this.routeActive &&
      this.labVisibility.foreground && this.readerMode.hydrated && !this.turnAssistMenuShown &&
      !this.authenticationShown && !this.readerSettingsSheetShown && this.manualCropTarget === null &&
      !this.chapterPickerShown && !this.commentsShown &&
      (this.hostPreferences?.smartKeyPageTurnEnabled ?? this.readerMode.smartKeyPageTurnEnabled)
  }

  @Monitor('routeActive', 'labVisibility.foreground', 'readerMode.hydrated', 'readerMode.smartKeyPageTurnEnabled',
    'hostPreferences', 'readerSettingsSheetShown', 'authenticationShown', 'chapterPickerShown', 'commentsShown', 'session', 'inputLocked',
    'manualCropTarget', 'membership.activePro')
  private syncSmartKey(): void {
    this.smartKey.setActive(this.smartKeyAdmitted())
  }

  private gazeAdmitted(): boolean {
    return !this.readerClosed && !this.inputLocked && this.request.readingChrome && this.session !== null &&
      this.routeActive && this.labVisibility.foreground && this.readerMode.hydrated &&
      !this.authenticationShown && !this.readerSettingsSheetShown && this.manualCropTarget === null &&
      !this.chapterPickerShown && !this.commentsShown && this.gazeRequested()
  }

  private selectTurnAssist(mode: ReaderTurnAssist, params: ReaderAutoReadControlParams): void {
    if (!this.routeActive || !this.labVisibility.foreground || this.readerClosed) return
    if (mode !== 'auto') params.onSetEnabled(false)
    this.autoScrollEnabled = mode === 'scroll' && this.verticalContinuous()
    this.gazeTurnOverride = mode === 'gaze'
    if (mode === 'gaze' && this.gazeUiState.errorMessage !== null) this.gazePageTurn.stopTracking()
    this.syncEyeGazePageTurn()
    if (mode === 'auto') params.onSetEnabled(true)
  }

  private verticalContinuous(): boolean {
    const policy = this.session?.displayPolicyForUnit(this.observedCatalogUnit ?? this.unitKey)
    return policy?.layout === 'continuous' && policy.continuousAxis === 'vertical'
  }

  @Builder
  private HostAutoReadControl(params: ReaderAutoReadControlParams) {
    ReaderTurnAssistControl({
      mode: params.enabled ? 'auto' : this.autoScrollEnabled ? 'scroll' : this.gazeRequested() ? 'gaze' : 'off',
      gazeTracking: this.gazeUiState.tracking,
      controlEnabled: params.active && (params.ready || params.enabled || this.gazeRequested()),
      autoAvailable: params.available,
      scrollAvailable: params.ready && this.verticalContinuous(),
      scrollSpeed: this.autoScrollSpeed,
      onScrollSpeed: (speed: number): void => { this.autoScrollSpeed = speed },
      gazeAvailable: params.ready,
      onSelect: (mode: ReaderTurnAssist): void => { this.selectTurnAssist(mode, params) },
      onMenuVisible: (shown: boolean): void => {
        this.turnAssistMenuShown = shown
        this.syncSmartKey()
        params.onMenuVisible(shown)
      },
    })
  }

  @Monitor('routeActive', 'labVisibility.foreground', 'readerMode.hydrated',
    'readerMode.eyeGazePageTurnEnabled', 'readerSettingsSheetShown', 'authenticationShown',
    'chapterPickerShown', 'commentsShown', 'session', 'inputLocked', 'manualCropTarget')
  private syncEyeGazePageTurn(): void {
    if (this.gazeAdmitted()) {
      void this.gazePageTurn.setActive(true, this.getUIContext().getHostContext() as common.UIAbilityContext)
    } else {
      this.gazePageTurn.stopTracking()
    }
  }

  @Monitor('routeActive', 'labVisibility.foreground')
  onChapterActivityChanged(): void {
    if (!this.routeActive || !this.labVisibility.foreground) this.autoScrollEnabled = false
    // A trip to the extension manager deliberately hides this route.
    // Keep only its explicit chapter request. Every other hide still cancels.
    if (this.managerRequest && this.chapterRequest === this.managerRequest && !this.routeActive) return
    if (!this.routeActive || !this.labVisibility.foreground) this.cancelChapterRequest()
  }

  private async installServerSource(target: ReaderUnitKey, active: () => boolean,
    request: ReaderCancellation): Promise<boolean> {
    try {
      return await this.onInstallServerSource(target, active, (): void => { this.managerRequest = request })
    } finally {
      if (this.managerRequest === request) this.managerRequest = null
    }
  }

  private cancelChapterRequest(): void {
    this.clearBookEnd()
    this.chapterRequest?.cancel()
    this.chapterRequest = null
    this.chapterBusy = false
  }

  private async runChapterPreparationProbe(cancellation: ReaderCancellation): Promise<void> {
    if (this.chapterProbeUsed || this.request.chapterProbe.length === 0) return
    this.chapterProbeUsed = true
    DiagnosticLogger.info('reader', 'chapter_probe', `[KomaReaderLab] chapter_probe kind=${this.request.chapterProbe}`)
    if (this.request.chapterProbe === 'prepare-fail-once') throw new Error('reader_lab_chapter_prepare_probe')
    await new Promise<void>((resolve): void => { setTimeout(resolve, 3000) })
    cancellation.check()
  }

  private async openChapterTarget(target: ReaderUnitKey, sourceUnit: ReaderUnitKey,
    reason: 'previous' | 'next' | 'picker', bookmark?: PageBookmark): Promise<void> {
    const session = this.session
    const adapter = this.adapter
    if (session === null || adapter === null || this.readerClosed || (!bookmark && target.equals(sourceUnit)) ||
      !this.routeActive || !this.labVisibility.foreground) return
    const current = session.snapshot()
    if (current.phase !== 'ready' || current.unit === null || !current.unit.key.equals(sourceUnit)) return
    if (target.scope !== sourceUnit.scope || target.work !== sourceUnit.work) return
    if (bookmark && target.equals(sourceUnit)) {
      this.cancelChapterRequest()
      const index = this.resolveBookmarkTarget(bookmark, target)
      if (index < 0) this.bookmarkToast('page_bookmark_missing')
      else session.seekSource(index, target, current.navigationRevision)
      return
    }
    if (this.entryDirectionPending) this.rememberEntryFormat('default')
    this.chapterRequest?.cancel()
    DiagnosticLogger.info('reader', 'chapter_boundary', `[KomaReaderLab] chapter_boundary direction=${reason}`)
    const source = sourceUnit.copy()
    const cancellation = new ReaderCancellation()
    this.chapterRequest = cancellation
    this.chapterBusy = true
    if (!adapter.chapterPrepared(target)) {
      try {
        this.getUIContext().getPromptAction().showToast(komaToastOptions({ message: $r('app.string.manga_detail_loading_source') }))
      } catch (_error) {
        DiagnosticLogger.warn('reader', 'chapter_toast_failed', 'reason=unavailable')
      }
    }
    const isCurrent = (): boolean => this.chapterRequest === cancellation && !cancellation.isCancelled() &&
      !this.readerClosed && this.routeActive && this.labVisibility.foreground && this.session === session &&
      session.snapshot().unit?.key.equals(source) === true
    try {
      await this.runChapterPreparationProbe(cancellation)
      let prepared: ReaderUnit
      try {
        prepared = await adapter.prepare(target, cancellation)
      } catch (error) {
        if (!isCurrent() || !adapter.catalogMissingTarget()?.equals(target)) throw error as Error
        if (!await this.installServerSource(target, isCurrent, cancellation) || !isCurrent()) return
        prepared = await adapter.prepare(target, cancellation)
      }
      if (!isCurrent()) return
      // Backward continuation enters the prepared chapter at its real final page.
      // Forward continuation and explicit picker selection retain their first-page rule.
      const targetPageIndex = bookmark ? this.resolveBookmarkTarget(bookmark, target) :
        (reason === 'previous' ? prepared.pageCount - 1 : 0)
      if (bookmark && (targetPageIndex < 0 || targetPageIndex >= prepared.pageCount)) {
        this.bookmarkToast('page_bookmark_missing')
        return
      }
      await session.open(target, targetPageIndex)
      const opened = session.snapshot()
      if (!cancellation.isCancelled() && !this.readerClosed && opened.phase === 'ready' &&
        opened.unit?.key.equals(target) === true && this.chapterRequest === cancellation &&
        this.session === session && this.routeActive && this.labVisibility.foreground) {
        this.syncChapterControls(target)
        const title = adapter.chapterTitle(target).trim()
        if (reason !== 'picker' && title.length > 0) {
          try {
            this.getUIContext().getPromptAction().showToast(komaToastOptions({ message: title }))
          } catch (_error) {
            DiagnosticLogger.warn('reader', 'chapter_toast_failed', 'reason=unavailable')
          }
        }
        DiagnosticLogger.info('reader', 'chapter_opened', `[KomaReaderLab] chapter_opened direction=${reason}`)
      }
    } catch (_error) {
      if (isCurrent()) {
        DiagnosticLogger.warn('reader', 'chapter_failed', `[KomaReaderLab] chapter_failed direction=${reason}`)
        try {
          this.getUIContext().getPromptAction().showToast(komaToastOptions({ message: $r('app.string.manga_detail_chapter_pages_load_failed') }))
        } catch (_toastError) {
          DiagnosticLogger.warn('reader', 'chapter_toast_failed', 'reason=unavailable')
        }
      } else if (cancellation.isCancelled()) {
        DiagnosticLogger.info('reader', 'chapter_cancelled', `[KomaReaderLab] chapter_cancelled direction=${reason}`)
      }
    } finally {
      if (this.chapterRequest === cancellation) {
        this.chapterRequest = null
        this.chapterBusy = false
      }
    }
  }

  private async switchChapter(direction: 'previous' | 'next', sourceUnit: ReaderUnitKey): Promise<void> {
    const session = this.session
    const adapter = this.adapter
    if (session === null || adapter === null || this.chapterBusy) return
    const current = session.snapshot()
    if (current.phase !== 'ready' || current.unit === null || !current.unit.key.equals(sourceUnit)) return
    const target = adapter.adjacent(current.unit, direction)
    if (target !== null) await this.openChapterTarget(target, sourceUnit, direction)
  }

  private clearBookEnd(): void {
    this.endRequest += 1
    this.lastEndToastAt = 0
    this.endUnit = undefined
    this.endBook = undefined
  }

  private atBookEnd(unit: ReaderUnitKey): boolean {
    // A missing neighbor can mean the source catalog is still resolving.
    // Only the same verified chapter order used for continuation can confirm the end.
    const position = this.adapter?.chapterReadingPosition(unit)
    return position !== undefined && position.index + 1 === position.total
  }

  private async onBookEnd(unit: ReaderUnitKey): Promise<void> {
    if (this.chapterBusy) return
    if (!this.atBookEnd(unit)) {
      this.clearBookEnd()
      return
    }
    const request = ++this.endRequest
    const current = (): boolean => request === this.endRequest && !this.readerClosed && this.routeActive &&
      this.labVisibility.foreground && !this.inputLocked && !this.chapterBusy
    if (!current()) return
    const elapsed = Date.now() - this.lastEndToastAt
    const repeat = this.endUnit?.equals(unit) === true && elapsed >= 0 && elapsed < READER_END_TOAST_DURATION_MS
    if (repeat && this.endBook === undefined) return
    // Recheck the shelf and access on the confirming gesture. A newly inserted
    // or renamed successor must be announced before it can be opened.
    let next: ReaderNextBook | undefined
    try {
      next = await this.findNextBook(unit.work, current)
    } catch (_error) {
      DiagnosticLogger.warn('reader', 'next_book_lookup_failed', 'reason=unavailable')
    }
    if (!current() || !this.atBookEnd(unit)) return
    if (repeat && next !== undefined && this.endBook?.id === next.id && this.endBook.title === next.title) {
      this.clearBookEnd()
      const session = this.session
      this.chapterBusy = true
      try {
        await this.onNextBook(unit.work, next)
      } catch (error) {
        DiagnosticLogger.exception('reader', 'next_book_failed', error as Error)
        if (this.routeActive && !this.readerClosed && session === this.session) {
          komaShowToast(this.getUIContext(), komaToastOptions({ message: $r('app.string.common_unavailable') }))
        }
      } finally {
        if (session === this.session && this.chapterRequest === null) this.chapterBusy = false
      }
      return
    }
    this.endUnit = unit
    this.endBook = next
    this.lastEndToastAt = Date.now()
    komaShowToast(this.getUIContext(), komaToastOptions({
      message: next === undefined ? $r('app.string.reader_last_page_reached') :
        $r('app.string.reader_last_page_next_book', next.title),
      duration: READER_END_TOAST_DURATION_MS,
    }))
  }

  // Only the picker needs materialized directory rows. Crossing a chapter
  // updates its toolbar and action metadata while the original list scrolls.
  private syncChapterControls(unit: ReaderUnitKey): void {
    this.chapterCatalogIncomplete = this.adapter?.chapterCatalogPending(unit) ?? false
    const position = this.adapter?.chapterReadingPosition(unit)
    this.readingChapterIndex = position?.index ?? -1
    this.readingChapterTotal = position?.total ?? 0
    this.chapterPickerKind = this.adapter?.chapterPickerKind(unit) ?? ''
    this.currentChapterUnit = unit.unit
  }

  private syncChapterChoices(unit: ReaderUnitKey): void {
    this.syncChapterControls(unit)
    const choices = this.adapter?.chapterChoices(unit) ?? []
    const identity = JSON.stringify(choices.map((choice: KomaReaderLabChapterChoice): string =>
      `${choice.key.scope}:${choice.key.work}:${choice.key.unit}:${choice.title}:${choice.pageIndex ?? -1}`))
    if (identity !== this.chapterChoiceIdentity) {
      this.chapterChoiceIdentity = identity
      this.chapterChoices = choices
    }
  }

  private chapterControlLabel(): string {
    if (this.chapterPickerKind === 'contents') {
      return AppStrings.get('reader_control_contents')
    }
    const title = AppStrings.get('reader_control_chapter')
    return this.readingChapterIndex < 0 ? title :
      `${title} ${this.readingChapterIndex + 1} / ${this.readingChapterTotal}`
  }

  private chapterPickerTitle(choice: KomaReaderLabChapterChoice, index: number): string {
    const title = choice.title.trim()
    return title.length > 0 ? title : `${AppStrings.get('reader_control_chapter')} ${index + 1}`
  }

  private openMangaDetail(id: string, source: ReaderUnitKey, navigation: number, sourceIndex: number): void {
    const snapshot = this.session?.snapshot()
    if (id !== 'manga_detail' || snapshot?.phase !== 'ready' || snapshot.unit === null ||
      !snapshot.unit.key.equals(source) || snapshot.navigationRevision !== navigation ||
      snapshot.anchor?.sourceIndexHint !== sourceIndex) return
    this.onOpenMangaDetail(source.work)
  }

  private async openChapterPicker(source: ReaderUnitKey, navigation: number): Promise<void> {
    const snapshot = this.session?.snapshot()
    if (snapshot?.phase !== 'ready' || snapshot.unit === null || !snapshot.unit.key.equals(source) ||
      snapshot.navigationRevision !== navigation) return
    this.syncChapterChoices(source)
    if (this.chapterCatalogIncomplete && this.chapterChoices.length <= 1) {
      await this.adapter?.retryChapterCatalog(source)
      const current = this.session?.snapshot()
      if (this.readerClosed || !this.routeActive || current?.phase !== 'ready' || current.unit === null ||
        !current.unit.key.equals(source) || current.navigationRevision !== navigation) return
      this.syncChapterChoices(source)
      if (this.chapterCatalogIncomplete && !this.productionEntry) return
    }
    if (this.chapterChoices.length > 0) {
      if (this.productionEntry) this.refreshDisplayedBookmarks()
      const sourceIndex = snapshot.anchor?.sourceIndexHint ?? 0
      let selected = this.chapterChoices.findIndex((choice: KomaReaderLabChapterChoice): boolean =>
        choice.key.unit === source.unit && choice.pageIndex === undefined)
      this.chapterChoices.forEach((choice: KomaReaderLabChapterChoice, index: number): void => {
        if (choice.key.unit === source.unit && choice.pageIndex !== undefined && choice.pageIndex <= sourceIndex) selected = index
      })
      this.chapterPickerSelected = selected
      // The new List can report its initial index before onAppear. Keep that
      // layout from overwriting the retained position before restoration.
      this.chapterPickerPositionReady = false
      this.chapterPickerOpening = true
      this.bookmarkTab = 0
      this.bookmarkScrolled = false
      this.pendingBookmark = undefined
      this.chapterPickerShown = true
      this.syncKeepScreenOn()
      this.syncVolumeKeys()
    }
  }

  private selectChapterFromPicker(choice: KomaReaderLabChapterChoice): void {
    this.chapterPickerTarget = choice.key.copy()
    this.chapterPickerTargetPage = choice.pageIndex
    this.chapterPickerShown = false
  }

  private finishChapterPickerDismissal(): void {
    this.chapterPickerPositionReady = false
    this.chapterPickerOpening = false
    this.chapterPickerLayoutRevision++
    const target = this.chapterPickerTarget
    const targetPage = this.chapterPickerTargetPage
    const mark = this.pendingBookmark
    this.pendingBookmark = undefined
    this.chapterPickerTarget = null
    this.chapterPickerTargetPage = undefined
    this.chapterPickerShown = false
    this.syncKeepScreenOn()
    this.syncVolumeKeys()
    const snapshot = this.session?.snapshot()
    if (target !== null && snapshot?.phase === 'ready' && snapshot.unit !== null) {
      if (mark) {
        void this.openChapterTarget(target, snapshot.unit.key.copy(), 'picker', mark)
      } else if (targetPage !== undefined && snapshot.unit.key.equals(target)) {
        this.session?.seekSource(targetPage, target, snapshot.navigationRevision)
      } else if (!snapshot.unit.key.equals(target)) {
        void this.openChapterTarget(target, snapshot.unit.key.copy(), 'picker')
      }
    }
  }

  private onObservedPosition(position: ReaderObservedPosition): void {
    if (this.previewVisible) this.retirePreview()
    const session = this.session
    if (session === null || this.readerClosed || !this.routeActive ||
      !this.labVisibility.foreground) return
    this.adapter?.confirmDisplayedSourceImages(position.anchor.unit, position.displayedSourceIndexes)
    // Observe fractional movement before the per-page persistence deduplication.
    this.updateStatusBarContrast()
    // Fractional scroll observations only need the current chapter and policy.
    const policy = session.displayPolicyForUnit(position.anchor.unit)
    if (policy === null) return
    // Once a decoded original is on screen, the reader is already using this direction.
    if (this.entryDirectionPending) this.rememberEntryFormat('default')
    const column = this.hostPreferences?.columnMode ?? 'odd_left'
    const signature = JSON.stringify([position.anchor.unit.scope, position.anchor.unit.work,
      position.anchor.unit.unit, position.anchor.pageKey, position.anchor.sourceIndexHint,
      position.pageCount, position.terminalSourceDisplayed, column])
    // Koma persists source pages, not pixel offsets. Fractional scroll on the
    // same page must not clone/commit its catalog or invalidate the root page.
    if (signature === this.observedSourceSignature) {
      if (this.request.progressReadWrite) this.observeReadingPages(
        position.anchor.unit.work, position.anchor.unit.unit, position.displayedSourceIndexes)
      return
    }
    // The validated observation already carries the current unit. Avoid projecting
    // the chapter and its native page window just to decide network eligibility.
    if (this.productionEntry && this.bookmarkAccessible) {
      this.bookmarkPageIndex = position.anchor.sourceIndexHint
      this.repairPageBookmarks(position)
    }
    session.setPreloadDepth(this.readerPreloadDepth(position.anchor.unit))
    if (this.observedCatalogUnit?.equals(position.anchor.unit) !== true) {
      const chapterChanged = this.observedCatalogUnit !== null
      if (this.chapterPickerShown) this.syncChapterChoices(position.anchor.unit)
      else this.syncChapterControls(position.anchor.unit)
      const config = this.adapter?.sessionConfig(position.anchor.unit) ?? null
      if (config !== null) this.catalogHost?.commit(position.anchor.unit, config)
      this.observedCatalogUnit = position.anchor.unit.copy()
      if (chapterChanged) {
        this.autoScrollEnabled = false
        if (this.skipReadChapters) {
          const unit = position.anchor.unit.copy()
          setTimeout((): void => {
            if (this.session === session && this.skipReadChapters && !this.readerClosed &&
              session.snapshot().unit?.key.equals(unit) === true) session.refreshAdjacency(true)
          }, 0)
        }
      }
      if (chapterChanged) void this.adapter?.retryChapterCatalog(position.anchor.unit)
      if (chapterChanged && !this.chapterBusy) {
        const title = this.adapter?.chapterTitle(position.anchor.unit).trim() ?? ''
        if (title.length > 0) {
          try {
            this.getUIContext().getPromptAction().showToast(komaToastOptions({ message: title }))
          } catch (_error) {
            // A missing title prompt must not interrupt page progress and statistics.
            DiagnosticLogger.warn('reader', 'chapter_toast_failed', 'reason=unavailable')
          }
        }
      }
    }
    this.observeTranslationPosition(position)
    this.clearBookEnd()
    this.observedSourceSignature = signature
    if (!this.request.progressReadWrite) return
    // Publish after the host commits the actual chapter. Statistics count every
    // visible original page; the position write still ignores fractional scroll.
    this.observeReadingPages(position.anchor.unit.work, position.anchor.unit.unit, position.displayedSourceIndexes)
    this.persistObserved(position, policy.firstPageAlone ? 'even_left' : 'odd_left')
  }

  private enqueuePreferenceWrite(next: ReaderPreferences, explicitFields?: string[]): void {
    const store = this.preferencesStore
    if (store === null) return
    const previous = this.hostPreferences
    const work = this.unitKey.work
    const format = this.initialFormat
    const revision = ++this.preferenceEditRevision
    this.hostPreferences = next
    if (previous?.pageMode !== next.pageMode || previous?.readingDirection !== next.readingDirection) {
      if (this.entryDirectionPending) {
        this.entryDirectionShown = true
        this.entryDirectionPending = false
        this.measuredPageSizes.clear()
      }
    }
    this.preferenceWrites = this.preferenceWrites.then(async (): Promise<void> => {
      if (this.productionEntry && previous !== null) {
        await store.saveChangesForComic(work, previous, next, format, explicitFields)
        if (explicitFields && !this.readerClosed && this.unitKey.work === work && this.preferenceEditRevision === revision) {
          komaShowToast(this.getUIContext(), komaToastOptions({ message: AppStrings.get('reader_preset_applied') }))
        }
        const overridden = await store.hasBookOverride(work)
        if (!this.readerClosed && this.unitKey.work === work) this.seriesOverrideActive = overridden
      } else {
        await store.save(next)
      }
    }).catch(async (): Promise<void> => {
      DiagnosticLogger.warn('reader', 'preference_persist_failed', '[KomaReaderLab] preference_persist_failed')
      if (this.productionEntry && !this.readerClosed && this.preferenceEditRevision === revision) {
        try {
          const current = await store.loadForComic(work, format)
          if (this.readerClosed || this.preferenceEditRevision !== revision) return
          current.columnMode = next.columnMode
          this.applyHostPreferences(current)
        } catch (_error) {
          // Keep the reader usable even if the preference store cannot be read back.
          if (previous !== null && !this.readerClosed && this.preferenceEditRevision === revision) {
            this.applyHostPreferences(previous)
          }
        }
        if (!this.readerClosed && this.preferenceEditRevision === revision) this.preferenceWriteFailed()
      }
    })
  }

  private preferenceWriteFailed(): void {
    komaShowToast(this.getUIContext(), komaToastOptions({
      message: AppStrings.get('reader_book_settings_save_failed'),
    }))
  }

  private onPolicyChanged(policy: ReaderDisplayPolicy): void {
    if (policy.layout !== 'continuous' || policy.continuousAxis !== 'vertical') this.autoScrollEnabled = false
    const current = this.hostPreferences
    if (!this.request.preferencesReadWrite || current === null || this.readerClosed || !this.routeActive ||
      !this.labVisibility.foreground || this.session === null) return
    this.enqueuePreferenceWrite(KomaReaderPreferenceBridge.applyPolicy(current, policy))
  }

  @Builder
  private HostTitleControl(params: Binding<ReaderTitleParams>) {
    ReaderTitleContent({ title: this.adapter?.workTitle(params.value.unitKey ?? this.unitKey) ?? '',
      chapterTitle: this.adapter?.chapterTitle(params.value.unitKey ?? this.unitKey) ?? '',
      pageIndex: params.value.pageIndex, pageTotal: params.value.pageCount })
  }

  @Builder
  private HostModeControl(params: ReaderModeControlParams) {
    ReaderDirectionControl({
      readingMode: KomaReaderPreferenceBridge.directionChoice(params.policy),
      controlEnabled: params.enabled,
      onDirectionChange: (direction: ReaderDirectionChoice): void => {
        const policy = params.policy.copy()
        const horizontalContinuous = direction === 'continuous_ltr' || direction === 'continuous_rtl'
        const continuous = direction === 'continuous' || horizontalContinuous
        policy.layout = continuous ? 'continuous' : policy.layout === 'spread' ? 'spread' : 'single'
        policy.pagingAxis = direction === 'vertical_page' ? 'vertical' : 'horizontal'
        policy.continuousAxis = horizontalContinuous ? 'horizontal' : 'vertical'
        if (direction === 'vertical_page') policy.layout = 'single'
        if (direction === 'vertical_page' || continuous) policy.automaticPaging = false
        if (direction === 'rtl' || direction === 'continuous_rtl') policy.direction = 'rtl'
        if (direction === 'ltr' || direction === 'continuous_ltr') policy.direction = 'ltr'
        params.onChange(policy)
      },
      onMenuVisible: (visible: boolean): void => { params.onMenuVisible(visible) },
    })
  }

  private onCropChanged(enabled: boolean): void {
    const current = this.hostPreferences
    if (!this.request.preferencesReadWrite || current === null || this.readerClosed || !this.routeActive ||
      !this.labVisibility.foreground || this.session === null) return
    const unit = this.observedCatalogUnit ?? this.unitKey
    if (this.manualCropMode() && this.manualCrop.hasRules(unit.unit)) {
      // The quick action temporarily hides or restores the chapter's custom display.
      if (enabled) this.pausedCropChapters.delete(unit.unit)
      else this.pausedCropChapters.add(unit.unit)
      this.manualCropRevision += 1
      if (enabled || !current.trimPageMarginsEnabled) return
    }
    this.enqueuePreferenceWrite(KomaReaderPreferenceBridge.applyCrop(current, enabled))
  }

  private manualCropMode(): boolean {
    const mode = this.hostPreferences?.pageMode ?? this.readerMode.pageMode
    return this.productionEntry && (mode === 'single_page' || mode === 'vertical_page')
  }

  private currentCropPolicy(): ReaderCropPolicy {
    const automatic = this.hostPreferences?.trimPageMarginsEnabled ?? this.readerMode.trimPageMarginsEnabled
    const strength = this.hostPreferences?.cropStrength ?? this.readerMode.cropStrength
    if (this.manualCropRevision === 0) return new ReaderCropPolicy(automatic, true, strength)
    const unit = this.observedCatalogUnit ?? this.unitKey
    const manual = this.manualCropMode() && this.manualCrop.hasRules(unit.unit)
    const enabled = automatic || (manual && !this.pausedCropChapters.has(unit.unit))
    return new ReaderCropPolicy(enabled, true, JSON.stringify([strength, automatic, this.manualCropMode(),
      this.manualCropRevision]))
  }

  private openManualCrop(): void {
    const session = this.session
    const adapter = this.adapter
    if (session === null || adapter === null || !this.manualCropMode() || this.readerClosed || !this.routeActive) return
    const snapshot = session.snapshot()
    const observed = snapshot.observedPosition()
    const frame = snapshot.frames.find((item: ReaderPagedFrame): boolean => item.part.fragment === 'whole' &&
      item.part.sourceIndex === observed?.anchor.sourceIndexHint && item.asset.phase === 'displayed')
    const page = frame?.asset.page
    if (page === null || page === undefined || snapshot.unit === null || !snapshot.unit.key.equals(page.unit) ||
      snapshot.policy.layout !== 'single' || snapshot.policy.automaticPaging || readerPolicyRotatesPage(snapshot.policy, page)) {
      komaShowToast(this.getUIContext(), komaToastOptions({ message: AppStrings.get('reader_manual_crop_unavailable') }))
      return
    }
    this.manualCropDirty = false
    this.manualCropTarget = new KomaReaderCropTarget(page.copy(), snapshot.unit.pageCount, session, adapter)
    this.closeHostSettings()
  }

  private async saveManualCrop(target: KomaReaderCropTarget, edits: KomaReaderCropEdits): Promise<void> {
    const store = this.preferencesStore
    if (this.manualCropTarget !== target || this.manualCropSaving || store === null || !edits.changed()) return
    const snapshot = target.session.snapshot()
    if (this.session !== target.session || !this.routeActive || !this.labVisibility.foreground || !this.manualCropMode() ||
      snapshot.unit?.key.equals(target.page.unit) !== true) return
    this.manualCropSaving = true
    try {
      const work = target.page.unit.work
      const chapter = target.page.unit.unit
      const crop = await store.saveManualCropForComic(work, chapter, edits)
      const overridden = crop.hasAnyRules() || await store.hasBookOverride(work).catch((): boolean => this.seriesOverrideActive)
      if (this.manualCropTarget !== target || this.session !== target.session) return
      this.manualCrop = crop
      this.pausedCropChapters.delete(chapter)
      this.manualCropRevision += 1
      this.seriesOverrideActive = overridden
      this.manualCropDirty = false
      this.manualCropSaving = false
      this.manualCropTarget = null
    } catch (error) {
      DiagnosticLogger.exception('reader', 'manual_crop_save_failed', error as Error)
      if (this.manualCropTarget === target) {
        this.manualCropSaving = false
        this.preferenceWriteFailed()
      }
    }
  }

  private closeManualCrop(): void {
    const target = this.manualCropTarget
    if (target === null || this.manualCropSaving) return
    if (!this.manualCropDirty) {
      this.manualCropTarget = null
      return
    }
    this.getUIContext().showAlertDialog(komaAlertOptions({
      message: AppStrings.get('reader_manual_crop_discard_title'),
      primaryButton: { value: AppStrings.get('common_cancel'), action: (): void => {} },
      secondaryButton: { value: AppStrings.get('reader_manual_crop_discard'), action: (): void => {
        if (this.manualCropTarget !== target || this.manualCropSaving) return
        this.manualCropDirty = false
        this.manualCropTarget = null
      } } }))
  }

  private openHostSettings(): void {
    if (!this.request.preferencesReadWrite || this.hostPreferences === null || this.readerClosed ||
      !this.routeActive || !this.labVisibility.foreground || this.session === null) return
    this.readerFilterPreview = this.readerMode.settingsSheetTab === 2
    this.readerSettingsSheetShown = true
    this.syncKeepScreenOn()
    this.syncVolumeKeys()
    this.syncEyeGazePageTurn()
  }

  private closeHostSettings(): void {
    this.filterSheetHeight = 0
    this.readerFilterPreview = false
    this.readerSettingsSheetShown = false
    this.syncKeepScreenOn()
    this.syncVolumeKeys()
    this.syncEyeGazePageTurn()
  }

  @Monitor('translationState.revision')
  private translationSettingsChanged(): void {
    if (!this.readerClosed && this.translationState.revision !== this.translationSettings.revision) {
      void this.reloadTranslationSettings()
    }
  }

  @Monitor('membership.activePro')
  private translationMembershipChanged(): void {
    if (this.readerClosed) return
    if (this.membership.hasProAccess()) {
      void this.reloadTranslationSettings()
      return
    }
    // Retire pending variants and the session's automatic mode. Persisted
    // settings and cached translations can be used again after renewal.
    this.translationSettingsGeneration += 1
    this.translationAutoEnabled = false
    this.translationRequestedPages = []
    this.translationHiddenPages = []
    this.translationAutoFailedPages = []
    this.translationBusyPage = -1
    this.translationErrorPage = -1
    this.translationRevision += 1
    this.refreshTranslationPresentation()
  }

  private async reloadTranslationSettings(): Promise<void> {
    if (!this.membership.hasProAccess()) return
    const generation = ++this.translationSettingsGeneration
    try {
      const settings = await KomaTranslationSettings.load(this.getUIContext().getHostContext() as common.UIAbilityContext)
      if (this.readerClosed || generation !== this.translationSettingsGeneration || !this.membership.hasProAccess()) return
      this.translationSettings = settings
      this.translationRequestedPages = []
      this.translationHiddenPages = []
      this.translationAutoFailedPages = []
      this.translationBusyPage = -1
      this.translationErrorPage = -1
      if (!settings.configured()) this.translationAutoEnabled = false
      this.translationRevision += 1
      this.refreshTranslationPresentation()
    } catch (_error) {
      // An optional feature's unavailable secure storage must not prevent original-image reading.
      DiagnosticLogger.warn('reader', 'translation_configuration_unavailable', 'configuration_read_failed')
    }
  }

  private observeTranslationPosition(position: ReaderObservedPosition): void {
    const unit = position.anchor.unit
    const changedUnit = this.translationUnit?.equals(unit) !== true
    if (changedUnit) {
      this.translationUnit = unit.copy()
      this.translationProjectId = this.translationProjectForUnit(unit)
      this.translationRequestedPages = []
      this.translationHiddenPages = []
      this.translationAutoFailedPages = []
      this.translationBusyPage = -1
      this.translationErrorPage = -1
      if (this.translationAutoEnabled) this.translationRevision += 1
    }
    this.translationCurrentIndex = position.anchor.sourceIndexHint
    if (this.translationAutoEnabled) {
      const state = this.session?.snapshot()
      const priorFailure = state?.processingStates.some((value: ReaderProcessingState): boolean =>
        value.sourceIndex === this.translationCurrentIndex && value.preference.variant === 'translated' &&
        value.phase === 'unavailable') === true
      if (priorFailure && !this.translationAutoFailedPages.includes(this.translationCurrentIndex)) {
        // A speculative failure belongs to this chapter only once it is visible.
        this.translationAutoFailedPages = this.translationAutoFailedPages.concat([this.translationCurrentIndex])
        this.translationBusyPage = -1
        this.translationErrorPage = this.translationCurrentIndex
        this.translationRevision += 1
      } else if (!this.translationAutoFailedPages.includes(this.translationCurrentIndex) &&
        !this.translationHiddenPages.includes(this.translationCurrentIndex) && !state?.frames.some(
          (frame: ReaderPagedFrame): boolean => frame.part.sourceIndex === this.translationCurrentIndex &&
            frame.asset.variant === 'translated')) {
        this.translationBusyPage = this.translationCurrentIndex
      }
    }
    this.refreshTranslationPresentation()
  }

  /** Ordinary page turns do not change the translation policy or rebuild host controls. */
  private refreshTranslationPresentation(): void {
    const index = this.translationCurrentIndex
    const allowed = this.membership.hasProAccess()
    this.translationActionsAvailable = index >= 0
    this.translationVisibleBusy = allowed && index >= 0 && this.translationBusyPage === index
    this.translationVisibleError = allowed && index >= 0 && this.translationErrorPage === index
    this.translationOriginalAvailable = allowed && index >= 0 && !this.translationHiddenPages.includes(index) &&
      (this.translationAutoEnabled || this.translationRequestedPages.includes(index)) &&
      this.translationFrame(index)?.asset.variant === 'translated'
  }

  private translationProjectForUnit(unit: ReaderUnitKey): string {
    try {
      return 'koma:' + sha256Hex(new util.TextEncoder().encodeInto(JSON.stringify([unit.scope, unit.work, unit.unit])))
    } catch (_error) {
      // Clear the previous chapter's project. A disabled configuration cannot address a cached translation.
      DiagnosticLogger.warn('reader', 'translation_project_unavailable', 'project_digest_failed')
      return ''
    }
  }

  private translationConfiguration(page: ReaderPage): KomaReaderTranslationConfiguration {
    const settings = this.translationSettings
    const sameUnit = this.translationUnit?.equals(page.unit) === true
    // Automatic translation may prepare the next verified chapter while the
    // current chapter is still displayed. Manual page choices stay unit-local.
    const futureAutomatic = this.translationAutoEnabled && this.translationUnit !== null &&
      this.translationUnit.scope === page.unit.scope && this.translationUnit.work === page.unit.work
    const project = sameUnit ? this.translationProjectId : futureAutomatic ? this.translationProjectForUnit(page.unit) : ''
    return new KomaReaderTranslationConfiguration(this.membership.hasProAccess() && this.request.preferencesReadWrite &&
      settings.configured() && settings.revision === this.translationState.revision &&
      project.length > 0, project,
      settings.targetLanguage, settings.sourceLanguage, settings.revision,
      `${effectiveBannerFilter(this.hostPreferences?.bannerFilter, this.hostPreferences?.bannerFilterOverride)}:${this.imageRules.userRevision}`)
  }

  private translationFrame(sourceIndex: number): ReaderPagedFrame | undefined {
    return this.session?.snapshot().frames.find((frame: ReaderPagedFrame): boolean => frame.part.sourceIndex === sourceIndex)
  }

  private enhancementPreference(): ReaderVariantPreference {
    const enhancement = this.superResolutionConfiguration()
    if (enhancement.inputPercent === READER_SUPER_RESOLUTION_AUTO_INPUT && enhancement.viewport === null) return new ReaderVariantPreference()
    return enhancement.enabled && enhancement.model !== 'none'
      ? new ReaderVariantPreference('enhanced', enhancement.identity()) : new ReaderVariantPreference()
  }

  private translationPreference(page: ReaderPage, automatic: boolean): ReaderVariantPreference {
    const index = page.sourceIndex
    const sameUnit = this.translationUnit?.equals(page.unit) === true
    // An explicit page request belongs to its current chapter only. A later
    // chapter may inherit the automatic setting, never another chapter's page controls.
    const requested = (sameUnit && this.translationRequestedPages.includes(index)) ||
      (this.translationAutoEnabled && automatic && (!sameUnit || !this.translationAutoFailedPages.includes(index)))
    const identity = this.translationConfiguration(page).identity()
    return requested && (!sameUnit || !this.translationHiddenPages.includes(index)) && identity.length > 0
      ? new ReaderVariantPreference('translated', identity) : this.enhancementPreference()
  }

  private variantPreference(index: number): ReaderVariantPreference {
    const state = this.session?.snapshot()
    const page = this.translationFrame(index)?.asset.page ?? state?.pageMetadata.find(
      (value: ReaderPage): boolean => value.sourceIndex === index)
    return page === undefined || page === null ? this.enhancementPreference() :
      this.translationPreference(page, index === this.translationCurrentIndex)
  }

  private translationPolicy(): ReaderVariantPolicy {
    // Enhancement needs the shared processing lane even without translation:
    // fallback-only policies select visible assets and never warm future pages.
    // Keep disabled/default reading cheap and do not call a translation service
    // merely because it is configured (2026-10-26 user preload regression).
    if (!this.membership.hasProAccess() || !this.translationSettings.configured() || (!this.translationAutoEnabled &&
      this.translationRequestedPages.length === 0 && this.translationHiddenPages.length === 0)) {
      const enhancement = this.enhancementPreference()
      return enhancement.variant === 'enhanced'
        ? new ReaderVariantPolicy(enhancement, 0, null, null,
          (_page: ReaderPage, _automatic: boolean): ReaderVariantPreference => this.enhancementPreference())
        : new ReaderVariantPolicy(enhancement)
    }
    const unit = this.translationUnit?.copy() ?? null
    const settingsRevision = this.translationSettings.revision
    return new ReaderVariantPolicy(this.enhancementPreference(), this.translationRevision,
      (index: number): ReaderVariantPreference => this.variantPreference(index),
      (index: number, preference: ReaderVariantPreference, result: 'changed' | 'unchanged' | 'unavailable' | 'stale'): void => {
        if (!this.membership.hasProAccess() || preference.variant !== 'translated' || unit === null ||
          this.translationUnit?.equals(unit) !== true ||
          this.session?.snapshot().unit?.key.equals(unit) !== true ||
          this.translationSettings.revision !== settingsRevision || this.readerClosed || result === 'stale') return
        if (this.translationBusyPage === index) this.translationBusyPage = -1
        if (result === 'changed' || result === 'unchanged') {
          if (!this.translationRequestedPages.includes(index)) this.translationRequestedPages = this.translationRequestedPages.concat([index])
          if (this.translationErrorPage === index) this.translationErrorPage = -1
        } else {
          this.translationRequestedPages = this.translationRequestedPages.filter((value: number): boolean => value !== index)
          if (this.translationAutoEnabled && !this.translationAutoFailedPages.includes(index)) {
            this.translationAutoFailedPages = this.translationAutoFailedPages.concat([index])
          }
          if (index === this.translationCurrentIndex) this.translationErrorPage = index
          this.translationRevision += 1
        }
        this.refreshTranslationPresentation()
      }, (page: ReaderPage, automatic: boolean): ReaderVariantPreference => this.translationPreference(page, automatic),
      this.translationAutoEnabled)
  }

  private translationActions(): ReaderHostAction[] {
    if (!this.translationActionsAvailable || !this.request.preferencesReadWrite) return []
    const allowed = this.membership.hasProAccess()
    const group = this.productionEntry ? 'translation' : ''
    const badge = this.membership.shouldShowVipBadges() ? new ReaderHostActionBadge('VIP',
      $r('app.color.koma_membership_button_text'), $r('app.color.koma_membership_button_fill')) : undefined
    return [new ReaderHostAction('translate_page', AppStrings.get('reader_comic_translation_action'), true,
      false, allowed && this.translationVisibleBusy, group, badge),
      new ReaderHostAction('translate_auto', AppStrings.get('reader_comic_translation_auto'), true,
        allowed && this.translationAutoEnabled, false, group, badge),
      new ReaderHostAction('translate_original', AppStrings.get('reader_comic_translation_show_original'),
        this.translationOriginalAvailable, false, false, group)]
  }

  private admitTranslationAction(): boolean {
    if (this.membership.hasProAccess()) return true
    komaShowToast(this.getUIContext(), komaToastOptions({ message: AppStrings.get('membership_pro_required') }))
    return false
  }

  private translationTargetCurrent(source: ReaderUnitKey, navigation: number, index: number): boolean {
    const state = this.session?.snapshot()
    return !this.readerClosed && this.routeActive && this.labVisibility.foreground && state?.phase === 'ready' &&
      state.unit?.key.equals(source) === true && state.navigationRevision === navigation && state.anchor?.sourceIndexHint === index
  }

  private bookmarkToast(key: string): void {
    komaShowToast(this.getUIContext(), komaToastOptions({ message: AppStrings.get(key) }))
  }

  // A permission change or reopening the picker can make an old thumbnail
  // repairable without changing the reading position. Never reset progress
  // deduplication or request an image just to retry a local derivative.
  @Monitor('bookmarkAccessible', 'routeActive', 'bookmarkIncognito')
  private refreshDisplayedBookmarks(): void {
    this.reloadPageBookmarks()
    if (!this.productionEntry || !this.routeActive || !this.labVisibility.foreground ||
      !this.pageBookmarks.length || !this.writableBookmarks(this.unitKey.work)) return
    const position = this.session?.snapshot().observedPosition()
    if (position) this.repairPageBookmarks(position)
  }

  private reloadPageBookmarks(): void {
    if (!this.bookmarkAccessible) {
      if (this.pendingBookmark) this.chapterPickerTarget = null
      this.pendingBookmark = undefined
      this.bookmarkTab = 0
      this.bookmarkMenuAnchor = null
      this.pageBookmarks = []
      return
    }
    if (!this.bookmarkStore || !this.productionEntry) return
    try {
      const rows = pageBookmarksFor(this.bookmarkStore, this.unitKey.work, this.bookmarkAccessible)
      if (this.chapterPickerShown) {
        this.getUIContext().animateTo(controlFeedback(), (): void => { this.pageBookmarks = rows })
      } else this.pageBookmarks = rows
    } catch (_) {
      this.pageBookmarks = []
    }
  }

  private resolveBookmarkTarget(mark: PageBookmark, key: ReaderUnitKey): number {
    if (!this.bookmarkAccessible || !this.bookmarkStore || key.work !== mark.comicId || key.unit !== mark.chapterId) return -1
    const config = this.adapter?.sessionConfig(key)
    if (!config || config.comicId !== key.work || config.chapterId !== key.unit ||
      config.pageUris.includes('source-placeholder://chapter')) return -1
    const current = this.pageBookmarks.find((item: PageBookmark): boolean => item.id === mark.id)
    if (!current || current.chapterId !== key.unit || current.comicId !== key.work) return -1
    return resolvePageBookmark(current, pageAnchors(config))
  }

  private writableBookmarks(work: string): boolean {
    return this.bookmarkAccessible && this.request.progressReadWrite && !this.bookmarkIncognito &&
      !this.readerClosed && this.unitKey.work === work && !BackupRestoreActivity.isRestoring()
  }

  private supplyBookmarkThumbnail(mark: PageBookmark, uri: string, displayedIndex?: number): void {
    const store = this.bookmarkStore
    if (!store || !this.writableBookmarks(mark.comicId)) return
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    // A legacy upgrade may finish after a swipe. Check the actual displayed
    // index (which can differ from the saved ordinal after an insertion).
    void fillBookmarkImage(store, context.filesDir, mark, uri, (): boolean => {
      if (!this.writableBookmarks(mark.comicId)) return false
      if (displayedIndex === undefined) return true
      const current = this.session?.snapshot().observedPosition()
      return this.routeActive && this.labVisibility.foreground && !!current &&
        current.anchor.unit.unit === mark.chapterId && current.displayedSourceIndexes.includes(displayedIndex)
    }).then((changed: boolean): void => {
      if (!changed || !this.writableBookmarks(mark.comicId)) return
      // Opening the picker reads fresh rows. A repaired JPEG alone does not
      // change any anchor, so keep the chapter index while scrolling.
      mark.thumbPath = bookmarkImageName(mark.id)
      if (this.chapterPickerShown) this.reloadPageBookmarks()
    })
  }

  private repairPageBookmarks(position: ReaderObservedPosition): void {
    const key = position.anchor.unit
    if (!this.writableBookmarks(key.work)) return
    let state: ReaderPagedSnapshot | undefined
    for (const index of position.displayedSourceIndexes) {
      const mark = this.adapter?.bookmarkAt(key, index, this.bookmarkIndex)
      if (!mark) continue
      if (!state) state = this.session?.snapshot()
      const item = state?.window.find((row: ReaderPagedItemSnapshot): boolean =>
        row.frames.some((f: ReaderPagedFrame): boolean => f.part.unit.equals(key) && f.part.sourceIndex === index))
      const frame = (item?.frames ?? state?.frames ?? []).find((f: ReaderPagedFrame): boolean =>
        f.part.unit.equals(key) && f.part.sourceIndex === index && f.asset.kind === 'original' && f.asset.phase === 'displayed')
      if (frame) this.supplyBookmarkThumbnail(mark, frame.asset.saveUri, index)
    }
  }

  private changeBookmark(marks: PageBookmark[], remove: boolean, uri: string = ''): void {
    const mark = marks[0]
    if (!mark) return
    if (!this.bookmarkAccessible || !this.routeActive || !this.labVisibility.foreground ||
      this.unitKey.work !== mark.comicId) return
    if (this.bookmarkIncognito || !this.request.progressReadWrite) {
      this.bookmarkToast('page_bookmark_incognito')
      return
    }
    try {
      const store = this.bookmarkStore
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      if (!store || !this.writableBookmarks(mark.comicId) ||
        !(remove ? removePageBookmarks(store, context.filesDir, mark.comicId, marks, this.bookmarkAccessible, this.bookmarkIncognito)
          : changePageBookmark(store, mark, false, this.bookmarkAccessible, this.bookmarkIncognito))) {
        this.bookmarkToast('page_bookmark_failed')
        return
      }
      this.reloadPageBookmarks()
      if (!remove) this.supplyBookmarkThumbnail(this.pageBookmarks.find((row: PageBookmark): boolean =>
        row.id === mark.id) ?? mark, uri)
      this.bookmarkToast(!remove ? 'page_bookmark_saved' : marks.length === 1 ? 'page_bookmark_removed' : 'page_bookmarks_deleted')
    } catch (_) {
      this.bookmarkToast('page_bookmark_failed')
    }
  }

  private togglePageBookmark(target: ReaderImageSaveTarget): void {
    const key = target.unit.key
    const item = target.items[0]
    if (!item) return
    const saved = this.adapter?.bookmarkAt(key, item.sourceIndex, this.bookmarkIndex)
    if (saved) {
      this.changeBookmark([saved], true)
      return
    }
    const config = this.adapter?.sessionConfig(key)
    if (!config || config.comicId !== key.work || config.chapterId !== key.unit) return
    const pages = pageAnchors(config)
    const anchor = pages[item.sourceIndex]
    if (!anchor) return
    const now = Date.now()
    const mark: PageBookmark = { id: util.generateRandomUUID(true), comicId: key.work, chapterId: key.unit,
      chapterTitle: this.adapter?.chapterTitle(key) ?? '', chapterIndex: config.chapterIds.indexOf(key.unit),
      pageKey: anchor.pageKey, pageUrlHash: anchor.pageUrlHash, entryPath: anchor.entryPath,
      sourceIndex: item.sourceIndex, pageCount: pages.length, note: '', createdAt: now, updatedAt: now }
    this.changeBookmark([mark], false, item.uri)
  }

  private bookmarkMenuOptions(options: ContextMenuOptions): ContextMenuOptions {
    const session = this.session
    this.bindBookmarkMenu(options, session instanceof KomaReaderPagedSession ? session.verifiedPress : null)
    return komaReaderContextMenuOptions(options)
  }

  private bindBookmarkMenu(options: MenuOptions | ContextMenuOptions, anchor: ReaderReadingAnchor | null): void {
    const session = this.session
    this.bookmarkMenuAnchor = anchor
    const dismiss = options.onDisappear
    options.onDisappear = (): void => {
      if (this.bookmarkMenuAnchor === anchor) {
        this.bookmarkMenuAnchor = null
        if (session instanceof KomaReaderPagedSession) session.verifiedPress = null
      }
      dismiss?.()
    }
  }

  private bookmarkActionLabel(): string {
    const unit = this.observedCatalogUnit ?? this.unitKey
    const layout = this.session?.displayPolicyForUnit(unit)?.layout
    if (layout === 'spread') return AppStrings.get('page_bookmark_action')
    const anchor = this.bookmarkMenuAnchor
    const saved = this.adapter?.bookmarkAt(anchor?.unit ?? unit, anchor?.sourceIndexHint ?? this.bookmarkPageIndex,
      this.bookmarkIndex)
    return AppStrings.get(saved ? 'page_bookmark_remove' : 'page_bookmark_add')
  }

  private bookmarkSideLabel(frame: ReaderPagedFrame, side: string): string {
    const index = frame.part.sourceIndex
    const mark = this.adapter?.bookmarkAt(frame.part.unit, index, this.bookmarkIndex)
    return AppStrings.get(side) + ' P' + (index + 1) + ' · ' +
      AppStrings.get(mark ? 'page_bookmark_remove' : 'page_bookmark_add')
  }

  private availableHostActions(): ReaderHostAction[] {
    const actions = this.hostActionDispatch.items().concat(this.translationActions())
    if (this.productionEntry) {
      if (this.bookmarkAccessible) {
        actions.push(new ReaderHostAction('bookmark_page', this.bookmarkActionLabel(), !this.pageImageActionBusy, false, false, 'page'))
      }
      actions.push(new ReaderHostAction('copy_page_image', AppStrings.get('reader_copy_page_image'),
        !this.pageImageActionBusy, false, false, 'page'))
      if (this.request.progressReadWrite && this.canSetPageCover(this.unitKey.work)) {
        actions.push(new ReaderHostAction('set_page_cover', AppStrings.get('reader_set_page_cover'),
          !this.pageImageActionBusy, false, false, 'page-secondary'))
      }
    }
    // Re-evaluate at a chapter change. The session's exact unit, not its
    // displayed chapter number, identifies the provider's discussion.
    if (this.currentChapterUnit.length === 0) return actions
    const key = new ReaderUnitKey(this.unitKey.scope, this.unitKey.work, this.currentChapterUnit)
    const target = this.adapter?.chapterCommentsTarget(key)
    if (target !== undefined && hasSourceComments(appSourceRuntimeRegistry, target.sourceId, 'chapter')) {
      actions.push(new ReaderHostAction('chapter_comments', AppStrings.get('source_comments_chapter'),
        true, false, false, this.productionEntry ? 'chapter' : 'detail'))
    }
    return actions
  }

  private openChapterComments(source: ReaderUnitKey, navigation: number): void {
    const snapshot = this.session?.snapshot()
    if (this.commentsShown || snapshot?.phase !== 'ready' || snapshot.unit === null ||
      !snapshot.unit.key.equals(source) || snapshot.navigationRevision !== navigation) return
    const target = this.adapter?.chapterCommentsTarget(source)
    if (target === undefined || !hasSourceComments(appSourceRuntimeRegistry, target.sourceId, 'chapter')) return
    this.commentsTarget = target
    this.commentsShown = true
  }

  private handleHostAction(id: string, source: ReaderUnitKey, navigation: number, index: number,
    imageTarget?: ReaderImageMenuTarget): void {
    if (id === 'copy_page_image' || id === 'set_page_cover' || id === 'bookmark_page') {
      const target = imageTarget === undefined ? undefined : this.session?.imageMenuSnapshot(imageTarget)
      const current = imageTarget === undefined ? this.translationTargetCurrent(source, navigation, index) :
        target?.unit?.key.equals(source) === true && target.anchor?.sourceIndexHint === index
      if (current) void this.performPageImageAction(id === 'set_page_cover', imageTarget, id === 'bookmark_page')
      return
    }
    if (id === 'chapter_comments') { this.openChapterComments(source, navigation); return }
    if (!id.startsWith('translate_')) { this.hostActionDispatch.request(id, source, navigation, index); return }
    if (!this.translationTargetCurrent(source, navigation, index) || !this.admitTranslationAction()) return
    if (id === 'translate_original') {
      if (!this.translationHiddenPages.includes(index)) this.translationHiddenPages = this.translationHiddenPages.concat([index])
      this.translationRequestedPages = this.translationRequestedPages.filter((value: number): boolean => value !== index)
      this.translationErrorPage = -1
      this.translationRevision += 1
      this.refreshTranslationPresentation()
      return
    }
    if (id === 'translate_auto' && this.translationAutoEnabled) {
      this.translationAutoEnabled = false
      this.translationRevision += 1
      this.refreshTranslationPresentation()
      return
    }
    if (this.translationProjectId.length === 0 && this.translationUnit?.equals(source)) {
      this.translationProjectId = this.translationProjectForUnit(source)
    }
    if (!this.translationSettings.configured() || this.translationProjectId.length === 0) {
      komaShowToast(this.getUIContext(), komaToastOptions({ message: AppStrings.get('reader_comic_translation_provider_unavailable') }))
      return
    }
    if (id === 'translate_auto') {
      const revision = this.translationSettings.revision
      this.getUIContext().showAlertDialog(komaAlertOptions({ title: AppStrings.get('reader_comic_translation_auto'),
        message: AppStrings.get('reader_comic_translation_auto_confirm'),
        primaryButton: { value: AppStrings.get('common_cancel'), action: (): void => {} },
        secondaryButton: { value: AppStrings.get('common_on'), action: (): void => {
          if (!this.translationTargetCurrent(source, navigation, index) || this.translationSettings.revision !== revision ||
            !this.admitTranslationAction()) return
          this.translationAutoFailedPages = []
          this.translationHiddenPages = this.translationHiddenPages.filter((value: number): boolean => value !== index)
          if (this.translationFrame(index)?.asset.variant !== 'translated') this.translationBusyPage = index
          this.translationAutoEnabled = true; this.translationRevision += 1
          this.refreshTranslationPresentation()
        } } }))
      return
    }
    if (id !== 'translate_page' || this.translationBusyPage === index) return
    this.translationHiddenPages = this.translationHiddenPages.filter((value: number): boolean => value !== index)
    this.translationAutoFailedPages = this.translationAutoFailedPages.filter((value: number): boolean => value !== index)
    if (!this.translationRequestedPages.includes(index)) this.translationRequestedPages = this.translationRequestedPages.concat([index])
    this.translationBusyPage = index
    this.translationErrorPage = -1
    this.translationRevision += 1
    this.refreshTranslationPresentation()
  }

  private async performPageImageAction(setCover: boolean, imageTarget?: ReaderImageMenuTarget, bookmark: boolean = false): Promise<void> {
    const session = this.session
    if (session === null || this.pageImageActionBusy) return
    const currentSnapshot = () => imageTarget === undefined ? session.snapshot() : session.imageMenuSnapshot(imageTarget)
    const snapshot = currentSnapshot()
    const work = snapshot?.unit?.key.work
    if (snapshot === null || work === undefined || (setCover && (!this.request.progressReadWrite || !this.canSetPageCover(work)))) return
    if (bookmark && (this.bookmarkIncognito || !this.request.progressReadWrite)) {
      this.bookmarkToast('page_bookmark_incognito')
      return
    }
    this.pageImageActionBusy = true
    try {
      let choice: ReaderImageSaveChoice = 'current'
      if (snapshot.policy.layout === 'spread' && snapshot.frames.length === 2) {
        let selected: number
        try {
          const result = await this.getUIContext().getPromptAction().showActionMenu({
            title: bookmark ? AppStrings.get('page_bookmarks') : setCover ? $r('app.string.reader_set_page_cover') : $r('app.string.reader_copy_page_image'),
            buttons: [{ text: bookmark ? this.bookmarkSideLabel(snapshot.frames[0], 'reader_image_left_page') :
              AppStrings.get('reader_image_left_page'), color: '' },
              { text: bookmark ? this.bookmarkSideLabel(snapshot.frames[1], 'reader_image_right_page') :
                AppStrings.get('reader_image_right_page'), color: '' }],
          })
          selected = result.index
        } catch (_) { return }
        if (selected !== 0 && selected !== 1) return
        choice = selected === 0 ? 'left' : 'right'
      }
      const target = ReaderImageSaveTarget.from(snapshot, choice)
      const current = (): boolean => {
        if (!this.routeActive || !this.labVisibility.foreground || this.readerClosed || this.session !== session || target === null) return false
        const liveSnapshot = currentSnapshot()
        const live = liveSnapshot === null ? null : ReaderImageSaveTarget.from(liveSnapshot, choice)
        return live !== null && live.equals(target)
      }
      if (target === null) throw new Error('reader_page_image_not_ready')
      if (!current()) return
      if (bookmark) {
        this.togglePageBookmark(target)
        return
      }
      if (setCover) {
        if (!await this.setPageCover(work, target.items[0].uri, current)) return
      } else {
        const file = await fileIo.open(target.items[0].uri, fileIo.OpenMode.READ_ONLY)
        try {
          const decoder = image.createImageSource(file.fd)
          try {
            const pixelMap = await decoder.createPixelMap()
            try {
              if (!current()) return
              const data = pasteboard.createData(pasteboard.MIMETYPE_PIXELMAP, pixelMap)
            const property = data.getProperty()
            property.shareOption = pasteboard.ShareOption.LOCALDEVICE
            data.setProperty(property)
              await pasteboard.getSystemPasteboard().setData(data)
            } finally { await pixelMap.release() }
          } finally { await decoder.release() }
        } finally { await fileIo.close(file) }
      }
      if (current()) komaShowToast(this.getUIContext(), komaToastOptions({ message: AppStrings.get(
        setCover ? 'reader_page_cover_set' : 'reader_page_image_copied') }))
    } catch (error) {
      DiagnosticLogger.exception('reader', 'page_image_action_failed', error as Error)
      if (this.routeActive && this.labVisibility.foreground && this.session === session) {
        komaShowToast(this.getUIContext(), komaToastOptions({ message: AppStrings.get('reader_page_image_action_failed') }))
      }
    } finally {
      this.pageImageActionBusy = false
    }
  }

  private translationStatus(): ReaderHostStatus | null {
    const index = this.translationCurrentIndex
    if (this.translationVisibleBusy) return new ReaderHostStatus(AppStrings.get('reader_comic_translation_running'), true)
    if (!this.translationVisibleError) return null
    const page = this.translationFrame(index)?.asset.page ?? this.session?.snapshot().pageMetadata.find(
      (value: ReaderPage): boolean => value.sourceIndex === index)
    const code = page === null || page === undefined ? '' : this.translationProvider?.lastFailureCode(page) ?? ''
    const key = code === 'provider_configuration' ? 'reader_comic_translation_provider_unavailable' :
      code === 'local_visual_unavailable' ? 'reader_comic_translation_local_visual_unavailable' :
      code === 'no_translatable_text' ? 'reader_comic_translation_no_translatable_text' :
      code === 'image_unavailable' ? 'reader_comic_translation_image_unavailable' : 'reader_comic_translation_failed'
    return new ReaderHostStatus(AppStrings.get(key))
  }

  @Computed
  private get preferredEnhancementModel(): string {
    void this.membership.activePro
    return ReaderSuperResolutionModelService.effectiveReaderModel(
      this.hostPreferences?.superResolutionModel ?? this.readerMode.superResolutionModel)
  }

  @Monitor('preferredEnhancementModel', 'membership.activePro')
  private refreshEnhancementModel(): void {
    if (!this.productionEntry || !this.request.preferencesReadWrite || this.hostPreferences === null ||
      this.readerClosed) return
    const preferred = this.preferredEnhancementModel
    const request = ++this.enhancementModelCheck
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    void this.resolveEnhancementModel(context, preferred).then((model: string): void => {
      if (this.readerClosed || request !== this.enhancementModelCheck) return
      this.checkedEnhancementModel = preferred
      this.usableEnhancementModel = model
      const configuration = this.superResolutionConfiguration()
      if (configuration.enabled) {
        void ReaderSuperResolutionService.prepareSelectedModel(context, model, configuration.backend, (): boolean =>
          !this.readerClosed && request === this.enhancementModelCheck && this.superResolutionConfiguration().enabled &&
          this.superResolutionConfiguration().identity() === configuration.identity())
      }
    }).catch((): void => {})
  }

  private async resolveEnhancementModel(context: common.UIAbilityContext, preferred: string): Promise<string> {
    if (await ReaderSuperResolutionModelService.isInstalled(context, preferred) &&
      ReaderSuperResolutionModelService.canUseInReader(preferred)) return preferred
    const installed = await ReaderSuperResolutionModelService.installedModels(context)
    return ReaderSuperResolutionModelRegistry.preferredInstalled(
      installed.filter((model: string): boolean => ReaderSuperResolutionModelService.canUseInReader(model)))
  }

  private savedEnhancementEnabled(): boolean {
    return this.hostPreferences?.superResolutionEnabled ?? this.readerMode.superResolutionEnabled
  }

  /** Both visible and prefetched enhancement requests consume the same host session choice. */
  private superResolutionConfiguration(): KomaReaderSuperResolutionConfiguration {
    const prefs = this.hostPreferences
    const preferred = this.preferredEnhancementModel
    const model = ReaderSuperResolutionModelService.effectiveReaderModel(
      this.checkedEnhancementModel === preferred ? this.usableEnhancementModel : preferred)
    const enabled = this.sessionEnhancement ?? this.savedEnhancementEnabled()
    const percent = prefs?.superResolutionInputPercent ?? this.readerMode.superResolutionInputPercent
    let viewport: KomaReaderSuperResolutionViewport | null = null
    if (percent === READER_SUPER_RESOLUTION_AUTO_INPUT &&
      this.enhancementWidthPx > 0 && this.enhancementHeightPx > 0) {
      const policy = this.session?.displayPolicyForUnit(this.observedCatalogUnit ?? this.unitKey) ??
        this.session?.snapshot().policy
      if (policy !== undefined) viewport = new KomaReaderSuperResolutionViewport(this.enhancementWidthPx,
        this.enhancementHeightPx, policy, (prefs?.webtoonWidth ?? this.readerMode.webtoonWidth) / 100,
        Math.round(this.getUIContext().vp2px(this.readerPageGap())))
    }
    return new KomaReaderSuperResolutionConfiguration(enabled, model,
      prefs?.superResolutionBackend ?? this.readerMode.superResolutionBackend,
      prefs?.superResolutionMaxHeight ?? this.readerMode.superResolutionMaxHeight,
      `${effectiveBannerFilter(prefs?.bannerFilter, prefs?.bannerFilterOverride)}:${this.imageRules.userRevision}`,
      percent, viewport)
  }

  private autoEnhancementWidth(page: ReaderPage, viewport: KomaReaderSuperResolutionViewport): number {
    if (viewport.policy.layout === 'continuous') return viewport.targetWidth(page, [])
    const snapshot = this.session?.snapshot()
    const item = snapshot?.window.find((item: ReaderPagedItemSnapshot): boolean => item.frames.some(
      (frame: ReaderPagedFrame): boolean => frame.part.sourceIndex === page.sourceIndex && frame.part.unit.equals(page.unit)))
    return viewport.targetWidth(page, item?.frames ?? snapshot?.frames ?? [])
  }

  private canToggleSessionEnhancement(): boolean {
    // A saved off setting hides HD. Long-pressing HD off leaves it available to turn back on.
    return this.productionEntry && this.request.preferencesReadWrite && this.savedEnhancementEnabled() &&
      this.checkedEnhancementModel ===
      this.preferredEnhancementModel && this.usableEnhancementModel !== '' && this.usableEnhancementModel !== 'none' &&
      ReaderSuperResolutionModelService.canUseInReader(this.usableEnhancementModel)
  }

  private toggleSessionEnhancement(): void {
    if (this.readerClosed || !this.routeActive || !this.labVisibility.foreground || !this.canToggleSessionEnhancement()) return
    const enabled = !this.superResolutionConfiguration().enabled
    this.sessionEnhancement = enabled
    try {
      if (vibrator.isHdHapticSupported()) {
        void vibrator.startVibration({ type: 'preset', effectId: vibrator.HapticFeedback.EFFECT_SOFT, count: 1 },
          { usage: 'physicalFeedback' }).catch((): void => {})
      } else {
        void vibrator.startVibration({ type: 'time', duration: READER_ENHANCEMENT_HAPTIC_MS },
          { usage: 'physicalFeedback' }).catch((): void => {})
      }
    } catch (_error) {}
    komaShowToast(this.getUIContext(), komaToastOptions({
      message: AppStrings.get(enabled ? 'reader_session_enhancement_enabled' : 'reader_session_enhancement_disabled'),
    }))
  }

  private cacheSettleTimer: number = -1
  private imageDiagnosticTimer: number = -1

  private setEnhancementInteractionBusy(busy: boolean): void {
    if (this.imageDiagnosticTimer >= 0) clearTimeout(this.imageDiagnosticTimer)
    this.imageDiagnosticTimer = -1
    if (!busy) this.imageDiagnosticTimer = setTimeout((): void => {
      this.imageDiagnosticTimer = -1
      if (this.readerClosed || !this.routeActive) return
      const state = this.session?.snapshot()
      if (state === undefined) return
      state.frames.forEach((frame: ReaderPagedFrame): void => {
        const value = frame.asset
        DiagnosticLogger.info('reader_asset', 'visible_state', `page=${frame.part.sourceIndex + 1} slot=${frame.slotId} ` +
          `phase=${value.phase} request=${value.requestId} asset=${value.assetRequestId} fileReady=${value.uri.length > 0} ` +
          `variant=${value.variant} width=${value.page?.width ?? 0} height=${value.page?.height ?? 0} ` +
          `loaded=${value.loadProgressLoaded} total=${value.loadProgressTotal}`)
      })
    }, 3000)
    if (!busy) this.volumeTurnVSync.stop()
    if (this.enhancementInteractionTimer >= 0) clearTimeout(this.enhancementInteractionTimer)
    this.enhancementInteractionTimer = -1
    if (this.cacheSettleTimer >= 0) clearTimeout(this.cacheSettleTimer)
    this.cacheSettleTimer = -1
    setReaderImageCacheEvictionPaused(busy)
    if (busy) {
      setDeviceSyncReaderMoving(true)
      readerSuperResolutionSetInteractionPaused(true)
      return
    }
    // NextE's GPU interaction protection; this never delays navigation or pixels.
    this.enhancementInteractionTimer = setTimeout((): void => {
      this.enhancementInteractionTimer = -1
      readerSuperResolutionSetInteractionPaused(false)
    }, 420)
    // The shared busy signal ends on touch-up, before native List inertia.
    // Keep sync slices paced through the existing cache settle window.
    this.cacheSettleTimer = setTimeout((): void => {
      this.cacheSettleTimer = -1
      setDeviceSyncReaderMoving(false)
      setReaderImageCacheEvictionPaused(false)
    }, 1600)
  }

  private releaseEnhancementInteraction(): void {
    if (this.imageDiagnosticTimer >= 0) clearTimeout(this.imageDiagnosticTimer)
    this.imageDiagnosticTimer = -1
    setDeviceSyncReaderMoving(false)
    this.volumeTurnVSync.close()
    if (this.enhancementInteractionTimer >= 0) clearTimeout(this.enhancementInteractionTimer)
    this.enhancementInteractionTimer = -1
    if (this.cacheSettleTimer >= 0) clearTimeout(this.cacheSettleTimer)
    this.cacheSettleTimer = -1
    readerSuperResolutionSetInteractionPaused(false)
    setReaderImageCacheEvictionPaused(false)
  }

  private currentReaderMode(): ReaderMode {
    const policy = this.session?.snapshot().policy
    if (policy !== undefined) {
      if (policy.layout === 'continuous') return ReaderMode.CONTINUOUS_SCROLL
      if (policy.layout === 'spread') return ReaderMode.DUAL_PAGE
      return policy.pagingAxis === 'vertical' ? ReaderMode.VERTICAL_PAGE : ReaderMode.SINGLE_PAGE
    }
    const mode = this.hostPreferences?.pageMode ?? this.readerMode.pageMode
    if (mode === 'double_page') return ReaderMode.DUAL_PAGE
    if (mode === 'vertical_page') return ReaderMode.VERTICAL_PAGE
    if (mode === 'continuous_scroll' || mode === 'horizontal_continuous_scroll') return ReaderMode.CONTINUOUS_SCROLL
    return ReaderMode.SINGLE_PAGE
  }

  private rememberEntryFormat(format: ReaderEntryFormat): void {
    this.initialFormat = format
    this.entryDirectionPending = false
    this.measuredPageSizes.clear()
    if (!this.request.preferencesReadWrite) return
    void this.preferencesStore?.rememberEntryFormatForComic(this.unitKey.work, format).catch((): void => {
      DiagnosticLogger.warn('reader_format_auto', 'save_decision_failed', 'retry=next_entry')
    })
  }

  /** Only the entry chapter can contribute size evidence, before any original is shown. */
  private onMeasuredPageSize(unit: ReaderUnitKey, pageCount: number, index: number, width: number, height: number): void {
    if (!this.entryDirectionPending || !this.unitKey.equals(unit) || this.readerClosed) return
    const current = this.hostPreferences
    const session = this.session
    if (current === null || session === null) return
    const sampleCount = Math.min(pageCount, READER_RUNTIME_SHAPE_POLICY.sample)
    if (index >= sampleCount || width <= 0 || height <= 0) return
    this.measuredPageSizes.set(index, { width, height })
    const sizes: Array<ReaderImagePixelSize | undefined> = []
    let known = 0
    for (let sampleIndex = 0; sampleIndex < sampleCount; sampleIndex += 1) {
      const size = this.measuredPageSizes.get(sampleIndex)
      if (size !== undefined) known += 1
      sizes.push(size)
    }
    const shape = readerReadingShape(sizes)
    DiagnosticLogger.info('reader_format_auto', 'evaluate_shared', 'known=' + known + ' shape=' + shape)
    if (shape !== 'webtoon') {
      if (!KomaReaderInitialPolicy.canStillDetectWebtoon(sizes)) this.rememberEntryFormat('default')
      return
    }
    const snapshot = session.snapshot()
    // A native page turn can be accepted before its original reports visibility.
    const initial = Math.max(0, Math.min(Math.floor(this.initialPageIndex), pageCount - 1))
    if (snapshot.anchor !== null && (!snapshot.anchor.unit.equals(unit) || snapshot.anchor.sourceIndexHint !== initial)) {
      this.rememberEntryFormat('default')
      return
    }
    const next = normalizeReaderPreferences(current)
    next.pageMode = 'continuous_scroll'
    const policy = KomaReaderInitialPolicy.resolveHost(next, next.columnMode)
    this.rememberEntryFormat('measured_webtoon')
    session.setPolicy(policy)
    this.hostPreferences = KomaReaderPreferenceBridge.applyPolicy(current, policy)
    this.showEntryDirection()
  }

  private onHostPreferencesChanged(next: ReaderPreferences, fromCoveredEditor: boolean = false,
    explicitFields?: string[]): void {
    const session = this.session
    if (!this.request.preferencesReadWrite || session === null || this.readerClosed || (!this.routeActive && !fromCoveredEditor) ||
      !this.labVisibility.foreground) return
    const previous = this.hostPreferences
    if (previous?.superResolutionEnabled !== next.superResolutionEnabled ||
      previous?.superResolutionModel !== next.superResolutionModel) this.sessionEnhancement = null
    this.enqueuePreferenceWrite(next, explicitFields)
    this.applyHostPreferences(next, previous)
  }

  private applyHostPreferences(next: ReaderPreferences, previous: ReaderPreferences | null = this.hostPreferences): void {
    const session = this.session
    if (session === null) return
    this.hostPreferences = next
    this.onWorkDisplayChange(next.displaySettings)
    if (previous?.pageMode !== next.pageMode || previous?.readingDirection !== next.readingDirection) {
      this.autoScrollEnabled = false
    }
    if (previous !== null && previous.eyeGazePageTurnEnabled !== next.eyeGazePageTurnEnabled) {
      this.gazeTurnOverride = null
      if (next.eyeGazePageTurnEnabled) this.autoReadStopRevision += 1
    }
    if (previous !== null && (previous.tapZonePreset !== next.tapZonePreset ||
      previous.tapZoneInvert !== next.tapZoneInvert)) this.tapZonePreviewRevision += 1
    session.setPolicy(KomaReaderInitialPolicy.resolveHost(next, next.columnMode))
    const bannerChanged = effectiveBannerFilter(previous?.bannerFilter, previous?.bannerFilterOverride) !== effectiveBannerFilter(next.bannerFilter, next.bannerFilterOverride)
    if (bannerChanged) {
      const anchor = session.snapshot().anchor
      this.adapter?.invalidatePresentation()
      if (anchor !== undefined && anchor !== null) void session.open(anchor.unit, anchor.sourceIndexHint)
    }
    this.syncKeepScreenOn()
    this.syncVolumeKeys()
    this.syncEyeGazePageTurn()
  }

  private readerCanvasBackground(): ResourceColor {
    const mode = this.hostPreferences?.backgroundMode ?? this.readerMode.backgroundMode
    if (mode === 'gray') return ThemeConstants.READER_BACKGROUND_GRAY
    if (mode === 'white') return ThemeConstants.READER_BACKGROUND_WHITE
    if (mode === 'auto') return ThemeConstants.BG_PRIMARY
    return ThemeConstants.READER_BACKGROUND_BLACK
  }

  private readerCanvasForeground(): ResourceColor {
    const mode = this.hostPreferences?.backgroundMode ?? this.readerMode.backgroundMode
    if (mode === 'black') return ThemeConstants.READER_FOREGROUND_LIGHT
    if (mode === 'auto') return ThemeConstants.TEXT_PRIMARY
    return ThemeConstants.READER_FOREGROUND_DARK
  }

  private readerLoadingInk(): ResourceColor {
    const mode = this.hostPreferences?.backgroundMode ?? this.readerMode.backgroundMode
    // Loading stays light on black/gray; only a white canvas uses dark ink.
    return mode === 'gray' ? ThemeConstants.READER_FOREGROUND_LIGHT : this.readerCanvasForeground()
  }

  /** Preserve Koma's existing spacing scale while reader-kit owns only layout. */
  private readerPageGap(): number {
    const pageMode = this.hostPreferences?.pageMode ?? this.readerMode.pageMode
    const direction = this.hostPreferences?.readingDirection ?? this.readerMode.readingDirection
    if (pageMode === 'horizontal_continuous_scroll') return 0
    if (pageMode === 'continuous_scroll' || (pageMode !== 'vertical_page' && direction === ReadingDirection.WEBTOON)) {
      return continuousPageGapVp(this.hostPreferences?.continuousPageGapMode ?? this.readerMode.continuousPageGapMode)
    }
    const mode = this.hostPreferences?.pageGapMode ?? this.readerMode.pageGapMode
    return pagedPageGapVp(mode)
  }

  private sharedTapZoneAction(action: string): ReaderTapAction {
    if (action === 'previous' || action === 'next' || action === 'left' || action === 'right') return action
    return 'menu'
  }

  private sharedTapZonePreviewRegions(): ReaderTapZonePreviewRegion[] {
    const preferences = this.hostPreferences
    if (preferences === null) return []
    return readerTapZoneRegions(
      normalizeReaderTapZonePreset(preferences.tapZonePreset),
      normalizeReaderTapZoneInvert(preferences.tapZoneInvert),
    ).map((region): ReaderTapZonePreviewRegion => new ReaderTapZonePreviewRegion(
      this.sharedTapZoneAction(region.action), region.left, region.top, region.right, region.bottom))
  }

  private resetSeriesOverride(): void {
    const store = this.preferencesStore
    if (!this.productionEntry || store === null || this.readerClosed) return
    const work = this.unitKey.work
    const format = this.initialFormat
    const revision = ++this.preferenceEditRevision
    this.preferenceWrites = this.preferenceWrites.then(async (): Promise<void> => {
      const effective = await store.clearSeriesOverride(work, format)
      if (this.readerClosed || this.preferenceEditRevision !== revision) return
      effective.columnMode = this.hostPreferences?.columnMode ?? effective.columnMode
      this.seriesOverrideActive = false
      this.sessionEnhancement = null
      this.manualCrop = new KomaReaderManualCrop()
      this.pausedCropChapters.clear()
      this.manualCropRevision += 1
      this.applyHostPreferences(effective)
    }).catch((): void => {
      DiagnosticLogger.warn('reader', 'preference_reset_failed', '[KomaReader] preference_reset_failed')
      if (!this.readerClosed && this.preferenceEditRevision === revision) this.preferenceWriteFailed()
    })
  }

  private setSkipReadChapters(enabled: boolean): void {
    if (!this.readerSettingsSheetShown || this.readerClosed || !this.routeActive ||
      !this.labVisibility.foreground || this.skipReadChapters === enabled) return
    this.skipReadChapters = enabled
    this.clearBookEnd()
    this.session?.refreshAdjacency(true)
  }

  @Builder
  private ReaderHostSettingsSheet() {
    if (this.hostPreferences !== null) {
      ReaderSettingsContent({
        readerMode: this.currentReaderMode(),
        verticalWebtoon: this.currentReaderMode() === ReaderMode.CONTINUOUS_SCROLL &&
          this.session?.snapshot().policy.continuousAxis === 'vertical',
        preferences: this.hostPreferences,
        selectedTab: this.readerMode.settingsSheetTab,
        skipReadChapters: this.productionEntry && this.chapterPickerKind === 'chapters'
          ? this.skipReadChapters : undefined,
        onSkipReadChaptersChange: (enabled: boolean): void => { this.setSkipReadChapters(enabled) },
        onTabSelect: (index: number): void => { this.readerMode.settingsSheetTab = index },
        seriesOverrideActive: this.seriesOverrideActive,
        bookSettingsAvailable: this.productionEntry,
        onEnhancementModelsChanged: (): void => { this.refreshEnhancementModel() },
        cropControlsAvailable: true,
        manualCropAvailable: this.manualCropMode(),
        onOpenManualCrop: (): void => { this.openManualCrop() },
        enhancementControlsAvailable: true,
        onResetSeriesOverride: (): void => { this.resetSeriesOverride() },
        onApplyPreset: (next: ReaderPreferences): void => { this.onHostPreferencesChanged(next, false, PRESET_LAYOUT_KEYS) },
        onPreferencesChange: (next: ReaderPreferences): void => { this.onHostPreferencesChanged(next) },
        onFilterSheetHeightChange: (height: number): void => { this.filterSheetHeight = height },
        onFilterPreviewChange: (active: boolean): void => { this.readerFilterPreview = active },
        onClose: (): void => { this.closeHostSettings() },
        onRevealTapZones: (): void => { this.closeHostSettings() },
      })
    }
  }

  @Builder
  private ChapterSelectedCheckmark() {
    SymbolGlyph($r('sys.symbol.checkmark')).fontSize(22).fontWeight(FontWeight.Medium)
      .fontColor([ThemeConstants.BRAND_PRIMARY])
  }

  @Builder
  private ReaderHostChapterPickerSheet() {
    KomaModalScaffold({
      tabLabels: this.productionEntry && this.bookmarkAccessible ? [AppStrings.get('reader_control_chapter'), this.pageBookmarks.length > 0 ?
        AppStrings.get('page_bookmarks_count').replace('%s', this.pageBookmarks.length.toString()) :
        AppStrings.get('page_bookmarks')] : [],
      selectedTab: this.bookmarkTab,
      tabScrolled: this.bookmarkTab === 0 ? this.chaptersScrolled : this.bookmarkScrolled,
      onTabHeaderHeightChange: (height: number): void => { this.pickerHeader = height },
      onTabSelect: (index: number): void => {
        if (!this.productionEntry || !this.bookmarkAccessible) return
        this.getUIContext().animateTo(controlFeedback(), (): void => { this.bookmarkTab = index })
      },
      title: this.chapterChoices.some((choice: KomaReaderLabChapterChoice): boolean => choice.pageIndex !== undefined)
        ? $r('app.string.reader_control_contents') : $r('app.string.reader_control_chapter'),
      modalSurfaceColor: ThemeConstants.BG_SUB,
      contentOwnsScrolling: true,
      onClose: (): void => { this.chapterPickerShown = false },
    }) {
      Stack() {
      List({ scroller: this.chapterPickerScroller, space: ThemeConstants.SPACE_SM,
        initialIndex: this.chapterPickerInitialIndex() }) {
        ForEach(this.chapterChoices, (choice: KomaReaderLabChapterChoice, index: number) => {
          ListItem() {
            ConciseListRow({
              title: this.chapterPickerTitle(choice, index),
              primaryColor: index === this.chapterPickerSelected ? ThemeConstants.BRAND_PRIMARY : undefined,
              showChevron: index !== this.chapterPickerSelected,
              suffixBuilderParam: index === this.chapterPickerSelected ? (): void => {
                this.ChapterSelectedCheckmark()
              } : undefined,
              action: (): void => { this.selectChapterFromPicker(choice) },
            })
          }
        }, (choice: KomaReaderLabChapterChoice): string => `${choice.key.unit}:${choice.pageIndex ?? -1}:${choice.title}`)
      }.width('100%').height('100%')
        .contentStartOffset(this.productionEntry && this.bookmarkAccessible ? this.pickerHeader : ThemeConstants.SPACE_SM)
        .contentEndOffset(ThemeConstants.SPACE_XL)
        .scrollBar(BarState.Off).edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
        .onAppear((): void => { this.restoreChapterPickerPosition() })
        .onAreaChange((_oldArea: Area, newArea: Area): void => {
          // initialIndex can be clamped against the sheet's earlier viewport.
          // Reconcile while opening; later user resizing/scrolling keeps native ownership.
          if (this.chapterPickerOpening && Number(newArea.height) > 0) this.restoreChapterPickerPosition()
        })
        .onScrollIndex((start: number): void => {
          this.chaptersScrolled = start > 0
          this.chapterPickerVisibleIndex = start
          this.rememberChapterPickerPosition(start)
        })
        .onDidScroll((): void => { this.rememberChapterPickerPosition(this.chapterPickerVisibleIndex) })
        .visibility(this.bookmarkTab === 0 ? Visibility.Visible : Visibility.Hidden)
      if (this.productionEntry && this.bookmarkAccessible) {
        PageBookmarkGallery({
          marks: this.pageBookmarks, headerHeight: this.pickerHeader,
          scrolled: (pastTop: boolean): void => { this.bookmarkScrolled = pastTop },
          active: this.chapterPickerShown && this.bookmarkTab === 1,
          removePages: (marks: PageBookmark[]): void => { this.changeBookmark(marks, true) },
          openPage: (mark: PageBookmark): void => {
            if (!this.bookmarkAccessible || mark.comicId !== this.unitKey.work) return
            this.pendingBookmark = mark
            this.chapterPickerTarget = new ReaderUnitKey(this.unitKey.scope, mark.comicId, mark.chapterId)
            this.chapterPickerShown = false
          },
        }).visibility(this.bookmarkTab === 1 ? Visibility.Visible : Visibility.Hidden)
      }
      }.width('100%').height('100%')
    }
  }

  @Builder
  private ReaderWebChallengeSheet() {
    if (this.presentedWebChallenge !== null) {
      SourceWebSessionSheet({
        params: this.presentedWebChallenge.params,
        autoRetryOnClearance: true,
        canProbeOriginal: (): boolean => this.webChallengeShown && this.presentedWebChallenge?.current() === true,
        onClose: (): void => { this.dismissWebChallenge(false) },
        onCompleted: (): void => { this.dismissWebChallenge(true) },
      })
    }
  }

  @Builder
  private ReaderContent() {
    Column() {
      SourceAuthenticationSheetHost({ request: this.authentication, active: this.routeActive && this.labVisibility.foreground,
        onPresentedChanged: (shown: boolean) => { this.authenticationShown = shown } })
      SourceCommentsHost({ shown: this.commentsShown, registry: appSourceRuntimeRegistry, target: this.commentsTarget,
        isVisible: () => this.commentsShown && this.routeActive && !this.readerClosed,
        onClose: () => { this.commentsShown = false }, onOpenTextAi: this.onOpenTextAi })
      Column() {}.width(0).height(0)
        .bindSheet($$this.webChallengeShown, this.ReaderWebChallengeSheet, komaSheetOptions({
          detents: [SheetSize.LARGE], showClose: false,
          enableOutsideInteractive: false, enableFloatingDragBar: true,
          // Native gestures close the bound sheet. Complete or cancel the request once it disappears.
          onDisappear: (): void => { this.finishWebChallengeDismissal() },
        }))
      if (this.session !== null) {
        ForEach(this.surfaceEntries, (entry: KomaReaderSessionEntry) => {
          if (this.request.readingChrome) {
            ReaderSurface({ session: entry.session, initialUnit: entry.unit, initialIndex: entry.initialIndex,
              fitPagedImageDecode: true,
              imageScaleType: this.hostPreferences?.imageScaleType ?? this.readerMode.imageScaleType,
              zoomStart: this.hostPreferences?.zoomStart ?? this.readerMode.zoomStart,
              doubleTapEnabled: this.hostPreferences?.doubleTapZoomEnabled ?? this.readerMode.doubleTapZoomEnabled,
              imageLongPressEnabled: this.hostPreferences?.imageLongPressMenuEnabled ?? this.readerMode.imageLongPressMenuEnabled,
              doubleTapIntervalMs: this.hostPreferences?.doubleTapIntervalMs ?? this.readerMode.doubleTapIntervalMs,
              chromeAppearance: this.chromeAppearance,
              chromeSuppressed: this.readerFilterPreview,
              modeControl: (params: ReaderModeControlParams): void => { this.HostModeControl(params) },
              titleControl: (params: Binding<ReaderTitleParams>): void => { this.HostTitleControl(params) },
              catalogFailureText: (): string => this.serverPageFailure || this.adapter?.catalogFailureMessage() || '',
              catalogFailureActionLabel: (): string => this.serverPageFailure ? '' : this.adapter?.catalogMissingTarget() ?
                AppStrings.get('suwayomi_install_extension') : (this.adapter?.catalogAuthenticationSource().length ?? 0) > 0
                  ? AppStrings.get('source_login') : '',
              catalogFailureAction: (): Promise<void> => this.recoverCatalogFailure(),
              imageInterpolation: (this.hostPreferences?.imageScalingQuality ?? this.readerMode.imageScalingQuality) === 'low'
                ? ImageInterpolation.Low :
                (this.hostPreferences?.imageScalingQuality ?? this.readerMode.imageScalingQuality) === 'high'
                  ? ImageInterpolation.High : ImageInterpolation.Medium,
              imageEffects: komaReaderImageEffects(
                this.displayPreview.settings ?? this.hostPreferences?.displaySettings ?? this.readerMode.displaySettings,
                this.hdrAvailable),
              canvasBackground: this.readerCanvasBackground(), canvasForeground: this.readerCanvasForeground(),
              loadingInk: this.readerLoadingInk(),
              input: this.input, mediaActions: new ReaderMediaActions(this.imageShare, this.imageSave),
              tapZoneResolver: (x: number, y: number, layout: ReaderLayout): ReaderTapAction => this.resolveTapZone(x, y, layout),
              tapZonePreviewRegions: this.sharedTapZonePreviewRegions(),
              tapZonePreviewRevision: this.tapZonePreviewRevision,
              autoReadControl: (params: ReaderAutoReadControlParams): void => { this.HostAutoReadControl(params) },
              autoReadStopRevision: this.autoReadStopRevision,
              autoScrollSpeed: this.autoScrollEnabled && !this.pageImageActionBusy ? this.autoScrollSpeed : 0,
              onAutoScrollStop: (): void => { this.autoScrollEnabled = false },
              bottomStatusVisible: this.gazeUiState.tracking || this.gazeUiState.errorMessage !== null,
              bottomStatus: (): void => { this.GazeStatus() },
              autoReadPolicy: new ReaderAutoReadPolicy(true,
                this.hostPreferences?.autoPageSeconds ?? this.readerMode.autoPageSeconds),
              pageTurnAnimation: this.request.pageTurnAnimationOverride ??
                (this.hostPreferences?.pageTurnAnimation ?? this.readerMode.pageTurnAnimation),
              pageGap: this.readerPageGap(),
              webtoonWidthRatio: (this.hostPreferences?.webtoonWidth ?? this.readerMode.webtoonWidth) / 100,
              webtoonTurnDistanceRatio: (this.hostPreferences?.webtoonTurnDistance ??
                this.readerMode.webtoonTurnDistance) / 100,
              preloadDepth: this.readerPreloadDepth(),
              activitySink: new ReaderActivitySink((visible: boolean): void => {
                this.readerChromeVisible = visible
                this.updateStatusBarContrast()
              }, (busy: boolean): void => {
                this.readerInteractionBusy = busy
                this.updateStatusBarContrast()
                this.setEnhancementInteractionBusy(busy)
              }),
              variantPolicy: this.translationPolicy(),
              temporaryVariantControl: new ReaderTemporaryVariantControl(
                this.enhancementPreference().variant === 'enhanced', null,
                this.canToggleSessionEnhancement() ? this.superResolutionConfiguration().enabled : null,
                this.canToggleSessionEnhancement() ? (): void => { this.toggleSessionEnhancement() } : null),
              cropPolicy: this.currentCropPolicy(),
              hostSettings: this.request.preferencesReadWrite
                ? new ReaderHostSettings((): void => { this.openHostSettings() }) : null,
              hostActions: new ReaderHostActions(this.availableHostActions(),
                (id: string, source: ReaderUnitKey, navigation: number, index: number,
                  imageTarget?: ReaderImageMenuTarget): void => {
                  this.handleHostAction(id, source, navigation, index, imageTarget)
                }),
              hostStatus: this.translationStatus(),
              active: this.routeActive && this.labVisibility.foreground && !this.inputLocked && !this.authenticationShown &&
                !this.readerSettingsSheetShown && this.manualCropTarget === null &&
                !this.chapterPickerShown && !this.commentsShown && this.presentedWebChallenge === null,
              centerAction: this.chapterPickerKind.length > 0
                ? new ReaderCenterAction(this.chapterControlLabel(),
                  (sourceUnit: ReaderUnitKey, navigation: number): void => {
                    this.openChapterPicker(sourceUnit, navigation)
                  }) : null,
              showPageNumber: this.hostPreferences?.showPageNumber ?? this.readerMode.showPageNumber,
              pageNumberFontSize: KOMA_READER_STATUS_FONT_SIZE,
              pageStatusAlignmentHeight: KOMA_READER_STATUS_HEIGHT_VP,
              showPersistentEnhancement: this.hostPreferences?.showEnhancementIndicator ??
                this.readerMode.showEnhancementIndicator,
              observation: new ReaderObservationSink(null,
                (position: ReaderObservedPosition): void => { this.onObservedPosition(position) }),
              preferenceSink: new ReaderPreferenceSink(
                (policy: ReaderDisplayPolicy): void => { this.onPolicyChanged(policy) },
                (enabled: boolean): void => { this.onCropChanged(enabled) }),
              chapterNavigation: new ReaderChapterNavigation(this.chapterBusy,
                (direction: 'previous' | 'next', sourceUnit: ReaderUnitKey): void => {
                  void this.switchChapter(direction, sourceUnit)
                }),
              onForwardBoundary: (unit: ReaderUnitKey): void => { void this.onBookEnd(unit) },
              windowPresentation: this.trialWindow.presentation,
              windowFullscreen: this.hostPreferences?.fullscreen ?? this.readerMode.fullscreen,
              windowCanvasDark: true,
              topInset: this.safeArea.topAvoidHeight, bottomInset: this.safeArea.bottomAvoidHeight,
              accent: ThemeConstants.BRAND_PRIMARY, onClose: (): void => { this.closeReader() } })
              .onSizeChange((_old: SizeOptions, size: SizeOptions): void => {
                this.enhancementWidthPx = Math.round(this.getUIContext().vp2px(Number(size.width)))
                this.enhancementHeightPx = Math.round(this.getUIContext().vp2px(Number(size.height)))
              })
            Row().width(1).height(1).position({ x: 0, y: 0 }).hitTestBehavior(HitTestMode.None)
              .bindSheet($$this.chapterPickerShown, this.ReaderHostChapterPickerSheet, komaSheetOptions({
                detents: [SheetSize.MEDIUM, SheetSize.LARGE],
                showClose: false,
                enableOutsideInteractive: false,
                scrollSizeMode: ScrollSizeMode.CONTINUOUS,
                enableFloatingDragBar: true,
                onAppear: (): void => {
                  this.chapterPickerOpening = false
                  this.restoreChapterPickerPosition()
                },
                onDisappear: (): void => { this.finishChapterPickerDismissal() },
              }))
          } else {
            ReaderLabSurface({ session: entry.session, initialUnit: entry.unit, initialIndex: entry.initialIndex,
              preloadDepth: this.readerMode.preloadPages,
              active: this.routeActive && this.labVisibility.foreground })
          }
        }, (entry: KomaReaderSessionEntry): string => `${entry.id}`)
      } else if (this.productionEntry) {
        Column({ space: 10 }) {
          if (this.error.length > 0) {
            Text(AppStrings.get('reader_page_load_failed')).fontSize(16).fontColor(Color.White)
          } else if (!this.showingPreview) {
            LoadingProgress().width(32).height(32).color(Color.White)
            Text(this.entryLoadingLabel()).fontSize(14).fontColor(Color.White)
              .textAlign(TextAlign.Center).id('koma-reader-entry-loading-label')
          }
        }.width('100%').height('100%').justifyContent(FlexAlign.Center)
      } else {
        Text(this.error)
      }
    }
    .width('100%').height('100%')
    .backgroundColor(this.productionEntry ? this.readerCanvasBackground() : Color.Transparent)
    .onSizeChange((): void => { this.updateStatusBarContrast() })
    .padding({ top: this.productionEntry || this.request.readingChrome && this.session !== null ? 0 : this.safeArea.topAvoidHeight + ThemeConstants.TITLE_BAR_HEIGHT,
      bottom: this.productionEntry || this.request.readingChrome && this.session !== null ? 0 : this.safeArea.bottomAvoidHeight })
    .bindSheet($$this.readerSettingsSheetShown, this.ReaderHostSettingsSheet, komaSheetOptions({
      detents: [this.filterPreviewDetent, SheetSize.LARGE],
      detentSelection: this.filterPreviewDetent,
      showClose: false,
      enableOutsideInteractive: false,
      maskColor: this.readerFilterPreview ? Color.Transparent : $r('sys.color.ohos_id_color_mask_thin'),
      scrollSizeMode: ScrollSizeMode.CONTINUOUS,
      enableFloatingDragBar: true,
      onDisappear: (): void => { this.closeHostSettings() },
    }))
  }

  @Builder
  private GazeStatus() {
    GazePageTurnIndicator({ state: this.gazeUiState })
  }

  @Builder private ManualCropOverlay(target: KomaReaderCropTarget) {
    KomaReaderCropEditor({
      pageIndex: target.page.sourceIndex, pageCount: target.pageCount, chapterId: target.page.unit.unit,
      saved: this.manualCrop, saving: this.manualCropSaving,
      chapterTitle: target.adapter.chapterTitle(target.page.unit), canvasColor: this.readerCanvasBackground(),
      canvasInk: this.readerLoadingInk(),
      topInset: this.safeArea.topAvoidHeight, bottomInset: this.safeArea.bottomAvoidHeight,
      loadPage: (index: number, cancellation: ReaderCancellation): Promise<KomaReaderCropPreview> =>
        target.adapter.prepareCropPreview(target.page.unit, index, cancellation),
      onSave: (edits: KomaReaderCropEdits): void => { void this.saveManualCrop(target, edits) },
      onDraftChange: (dirty: boolean): void => { if (this.manualCropTarget === target) this.manualCropDirty = dirty },
      onCancel: (): void => { this.closeManualCrop() },
    })
  }

  build() {
    HdsNavDestination() {
      Stack() {
        Stack() {
          if (this.readButtonTransition?.active && this.readButtonTransition.fillsFrame) {
            // A cover or painted card fills the one animated clip. Keep it opaque while
            // the reader fades over it. Fading both exposes a second title
            // on the shelf between the two layers.
            if (this.readButtonTransition.label !== undefined) {
              Image(this.readButtonTransition.label)
                .syncLoad(true).objectFit(ImageFit.Cover)
                .width('100%').height('100%')
                .hitTestBehavior(HitTestMode.None)
            } else {
              resumeCoverPlaceholder()
            }
          } else if (this.readButtonTransition?.active) {
            Stack() {
              // Paint the button tint over the blur so its material cannot wash out the accent.
              Column() {}.width('100%').height('100%').backgroundColor(this.readButtonTransition.tint)
              if (this.readButtonTransition.label !== undefined) {
                Image(this.readButtonTransition.label)
                  .syncLoad(true).objectFit(ImageFit.Contain)
                  .width(this.readButtonTransition.labelWidth).height(this.readButtonTransition.labelHeight)
                  .scale({ x: this.readButtonTransition.labelScaleX, y: this.readButtonTransition.labelScaleY })
                  .opacity(this.readButtonTransition.labelOpacity)
              }
            }
            .width('100%').height('100%')
            .backgroundBlurStyle(komaBlurDisabled() ? BlurStyle.NONE : BlurStyle.COMPONENT_THICK)
            .hitTestBehavior(HitTestMode.None)
          }
          Stack() {
            this.ReaderContent()
            // A visual handoff only. The live reader owns decoding, input,
            // verification and progress, including the first observed page.
            if (this.showingPreview) {
              Image(this.entryPreviewUri)
                .width('100%').height('100%').objectFit(ImageFit.Contain)
                .backgroundColor(this.readerCanvasBackground())
                .hitTestBehavior(HitTestMode.None)
                .onError((): void => this.retirePreview())
            }
            if (this.showsCornerIndicators()) {
              ReaderCornerIndicators({ showClock: this.hostPreferences?.showReaderClock ?? this.readerMode.showReaderClock,
                showBattery: this.hostPreferences?.showReaderBattery ?? this.readerMode.showReaderBattery })
            }
            if (this.manualCropTarget !== null && !this.readerSettingsSheetShown) {
              this.ManualCropOverlay(this.manualCropTarget)
            }
          }
          .width(this.readButtonTransition?.viewportWidth ?? '100%')
          .height(this.readButtonTransition?.viewportHeight ?? '100%')
          // Composite the page with its canvas before applying the outer
          // fade. Inherited alpha otherwise exposes the dark layers between
          // them. Keep ordinary reading out of the offscreen render group.
          .renderGroup(this.readButtonTransition?.active === true)
          .opacity(this.readButtonTransition?.opacity ?? 1)
          .scale({ x: this.readButtonTransition?.contentScale ?? 1, y: this.readButtonTransition?.contentScale ?? 1 })
        }
        .width(this.readButtonTransition?.width ?? '100%')
        .height(this.readButtonTransition?.height ?? '100%')
        .translate({ x: this.readButtonTransition?.offsetX ?? 0, y: this.readButtonTransition?.offsetY ?? 0 })
        .borderRadius(this.readButtonTransition?.radius ?? 0)
        .clip(this.readButtonTransition?.active === true)
      }.width('100%').height('100%')
    }.titleBar({
      avoidLayoutSafeArea: true,
      enableComponentSafeArea: false,
      content: { title: { mainTitle: $r('app.string.rkit_lab_title') } },
    })
    .hideTitleBar(this.productionEntry || this.request.readingChrome && this.session !== null)
    .backgroundColor(this.readButtonTransition !== undefined ? Color.Transparent : undefined)
    .translate({ x: this.productionEntry ? this.routeTransition.offset() : '0%' })
    .onBackPressed((): boolean => {
      if (!this.request.readingChrome) return false
      if (this.manualCropTarget !== null) { this.closeManualCrop(); return true }
      if (this.commentsShown) { this.commentsShown = false; return true }
      this.closeReader()
      return true
    })
    .onShown((): void => { this.routeActive = true; this.onRouteVisibleChange(true) })
    .onWillHide((): void => { this.routeActive = false; this.onRouteVisibleChange(false) })
    .onHidden((): void => { this.routeActive = false; this.onRouteVisibleChange(false) })
    .onWillDisappear((): void => { this.routeActive = false; this.onRouteVisibleChange(false) })
    .onDisAppear((): void => { this.onRouteDisappear() })
  }
}
