import { PageBookmarkGallery } from '../components/PageBookmarkGallery'
import { openUserDataDatabase } from '../model/UserDataDatabase'
import { pageBookmarksFor, removePageBookmarks } from '../model/PageBookmarkRows'
import { connectIncognitoState } from '../state/IncognitoState'
import { PageBookmark } from '../model/PageBookmark'
import { connectMangaDetailTransition, MangaDetailTransitionPhase,
  MangaDetailTransitionState } from '../state/MangaDetailTransitionState'
import { automaticDetailEntryUsesSkeleton, connectAppearanceState, MangaDetailEntryMode } from '../state/AppearanceState'
import { mangaDetailEntryPerformance } from '../navigation/MangaDetailEntryPerformance'
import { deviceInfo } from '@kit.BasicServicesKit'
import { MangaDetailTransitionCoverSource, comicTransitionCoverSource } from '../state/MangaDetailTransitionCoverSource'
import { MangaDetailTransitionCoordinator } from '../navigation/MangaDetailTransitionCoordinator'
import { DetailTranslationSession, DetailTranslationView } from '../readerTranslation/services/DetailTranslationSession'
import { controlTransition, controlFeedback, CONTROL_CHANGE_MS } from '../components/ui/KomaChangingText'
import { connectLibraryCoverLayout, LibraryCoverLayoutState } from '../state/LibraryCoverLayoutState'
import { TitleAliasEmpty, TitleAliasSearch, TitleAliasRail, aliasAction } from '../components/TitleAliasSearch'
import { TextAiContentMotion, textAiFailure } from '../components/TextAiActions'
import { SourceCommentsHost } from '../components/SourceCommentsSheet'
import { SourceCommentScope, SourceCommentsTarget } from '../sourceRuntime/SourceCommentsContract'
import { hasSourceComments } from '../sourceRuntime/SourceCommentsService'
import { SourceAuthenticationSheetHost } from '../components/SourceAuthenticationSheetHost'
import { SourceAuthenticationRequest } from '../sourceRuntime/SourceAuthenticationService'
import { gridColumnCount, gridFallbackContainerWidth } from '../utils/GridColumns'
import { BottomBuilderShowType } from '@kit.UIDesignKit'
import { KomaSelectionToolbar, KomaSelectionToolbarAction, SELECTION_TOOLBAR_CLEARANCE } from '../components/ui/KomaSelectionToolbar'
import { ReaderSuperResolutionService } from '../model/ReaderSuperResolutionService'
import { ReaderPreferencesStore } from '../model/ReaderPreferencesStore'
import { comicFromSourceManga, sourceLibraryComicId } from '../model/SourceLibraryComic'
import { canMigrateLibraryComic } from '../model/SourceMangaMigration'
import { mihonPlaceholder } from '../model/MihonImportPlanning'
import { sourceChapterOrderFor } from '../sourceRuntime/SourceRuntimeAppRegistry'
import { chapterReadingSortFor } from '../model/ChapterListPreferencesStore'
import { komaMenuOptions, komaSheetOptions, komaToastOptions, komaShowToast, komaLoadingDialogOptions,
  komaAlertOptions, komaCustomDialogOptions, komaTextPickerOptions,
  komaDatePickerOptions } from '../theme/KomaPopupOptions'
import { KomaManagedSheet, KomaSheetPresentation, createKomaSheetPresentation } from '../components/KomaManagedSheet'
import { SEARCH_TITLE_BOTTOM_HEIGHT, TrackerSearchTitleFieldContentBuilder } from '../components/SearchTitleField'
import { SearchRouteChromeState } from '../state/SearchRouteChromeState'
import { KomaModalScaffold, komaModalSheetOptions } from '../components/KomaModalScaffold'
import { CategoryPickerDraft, LibraryCategoryChoice, libraryCategoryChoices, LibraryCategoryPicker, libraryCategoryPickerSheetOptions } from '../components/LibraryCategoryPicker'
import { confirmLibraryRemoval } from '../components/LibraryRemoveConfirmation'
import { SourceWebSessionSheet } from '../components/SourceWebSessionSheet'
import { MangaWebRouteParam } from '../common/RouterHelper'
import { RouteName } from '../common/Constants'
import { prepareSourceWebSession } from '../sourceRuntime/SourceWebSessionNavigation'
import { SourceWebChallengeGate, SourceWebChallengeReceipt } from '../sourceRuntime/SourceWebChallengeGate'
import { clearSourceRejectedRequest, selectSourceRejectedRequest } from '../sourceRuntime/SourceRuntimeHttpTransport'
import { newSourceRuntimeOperationGuardId, registerSourceRuntimeOperationGuard } from '../sourceRuntime/SourceRuntimeOperationGuard'
import { appSourceWebSessionStore } from '../sourceRuntime/SourceWebSessionStore'
import { sourceHttpIdentityJson } from '../sourceRuntime/SourceWebSessionStore'
import { firstReaderChapter, ReaderChapterOpenIntent } from '../model/ReaderChapterSequence'
import { normalizeSearchText } from '../model/CrossSearchText'
import { SourceRuntimeError } from '../model/SourceRuntimeError'
import { SourceRuntimeCallResponse } from '../sourceRuntime/NativeSourceRuntime'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { reconcileSourceChapterIdentity } from '../model/SourceChapterIdentity'
import { protectedSourceChapterIds } from '../model/SourceChapterIdentityGuard'
import { ensureKomaContentStorageBase, komaContentStorageBase, komaRuntimeStorageKey } from '../model/KomaContentStorage'
import { appSourceRuntimeRegistry, sourceDisplayName } from '../sourceRuntime/SourceRuntimeAppRegistry'
import { trackerChapterProgress } from '../model/TrackerReadingProgress'
import { mangaHttpUrl } from '../model/MangaWebLink'
import { serverFilters, SourceCatalogFilterState } from '../state/SourceCatalogFilterState'
import { SuwayomiCategory, suwayomiDownloadedComic, suwayomiShelfForDownload, suwayomiTags } from '../remote/SuwayomiModels'
import { SuwayomiWork } from '../model/SuwayomiWork'
import { RemoteServerStore } from '../model/RemoteServerStore'
import { SuwayomiSourceInstall, unavailableSuwayomiSource } from '../model/SuwayomiSourceInstall'
import { requestSuwayomiInstall } from '../components/SuwayomiExtensionAction'
import { privateLibraryFailureMessage, suwayomiDownloadFailureMessage } from '../model/PrivateLibraryFeedback'
import { SuwayomiRoute } from '../state/SuwayomiNavigation'
import { MangaDetailHeader, MangaDetailSectionTitle } from '../components/MangaDetailHeader'
import { DETAIL_READ_BUTTON_CLEARANCE, MangaDetailReadButton, MangaDetailReadMotion } from '../components/MangaDetailReadButton'
import { MangaDetailReadPosition } from '../model/MangaDetailReadPosition'
import { ContentSidePadding, viewportFromArea } from '../utils/ContentCutout'
import { ComicCoverEnhancementSheet, coverEnhancementPreviewHeight, coverEnhancementSheetHeight } from '../components/ComicCoverEnhancementSheet'
import { appMembership } from '../membership/MembershipService'
import { CachedCoverImage } from '../components/CachedCoverImage'
import { ChapterArchiveActions, ChapterArchiveFile, CHAPTER_ARCHIVE_CANCELED, chapterArchiveFailureText,
  prepareChapterArchive } from '../model/ChapterArchiveExport'
import { prepareOriginalArchive, singleArchiveUri, writeLocalChapter } from '../import/LocalArchiveTransfer'
import { repairLinkedCover } from '../import/LocalLinkedArchive'
import { BackupRestoreActivity } from '../model/BackupRestoreActivity'
import { repairLocalEpubCover } from '../import/EpubArchiveReader'
import { localFolderArchiveCoverChapter, repairLocalFolderArchiveCover, repairLocalPdfCover } from '../import/LocalFolderArchiveCover'
import { isEpubArchivePath, isPdfArchivePath } from '../import/ImageSortUtils'
import { selectComicCover, saveComicPersonalization, discardUncommittedComicCover, saveComicCoverEnhancement } from '../model/ComicPersonalization'
import { appMotion } from '../state/AppMotion'
import { AnimatorResult, ColorMetrics, ComponentContent, FrameCallback, LengthMetrics, LoadingDialogV2, PathShape, UIUtils, window } from '@kit.ArkUI'
import { common } from '@kit.AbilityKit'
import { privateLibraryCategoryIds, showLibraryComic } from '../model/LibraryPrivacyVisibility'
import { connectLibraryPrivacyState, LibraryPrivacyAuthResult, libraryPrivacyAuthMessage } from '../state/LibraryPrivacyState'
import { hiTraceMeter } from '@kit.PerformanceAnalysisKit'
import { uniformTypeDescriptor as utd } from '@kit.ArkData'
import { systemShare } from '@kit.ShareKit'
import { MangaDescriptionSection } from '../components/MangaDescriptionSection'
import { MangaTagsSection } from '../components/MangaTagsSection'
import { KomaChipSize, komaTagStyle } from '../theme/KomaChipSize'
import { KomaMenuChip } from '../components/ui/KomaMenuChip'
import { KomaActionButton } from '../components/ui/KomaActionButton'
import { ConciseListRow } from '../components/ui/ConciseListRow'
import { GroupedListSection, ListDivider } from '../components/ui/GroupedListSection'
import { TRACKER_BRAND_IMAGES } from '../components/TrackerBrandIcons'
import { LocalMetadataDialog } from '../components/LocalMetadataDialog'
import { KomaMenuAction, KomaMenuController, KomaMenuGroup } from '../components/ui/KomaMenuController'
import { KomaIconButton } from '../components/ui/KomaIconButton'
import { SecondaryListScaffold } from '../components/SecondaryListScaffold'
import { PullRefresh, PullRefreshController } from '../components/PullRefresh'
import { connectLayoutSafeArea, LayoutSafeAreaState } from '../state/LayoutSafeAreaState'
import { AppForegroundState, connectAppForegroundState } from '../state/AppForegroundState'
import {
  ChapterBatchDownloadMode,
  ChapterBatchScope,
  ChapterListPresentation,
  ChapterListSection,
} from '../components/ChapterListSection'
import { AppStrings } from '../i18n/AppStrings'
import { ChapterOrderWorkbenchRoute } from './ChapterOrderWorkbench'
import { chapterOrderLocalStore } from '../model/ChapterOrderLocalStore'
import type { ReaderChapterOrder } from '../model/ReaderChapterSequence'
import type { ReaderChapterOrderCatalog } from '../model/ChapterOrderTidy'
import { ThemeConstants } from '../theme/ThemeConstants'
import { componentColor } from '../theme/OptionalColor'
import { connectLanguageState, LanguageState } from '../state/LanguageState'
import {
  MangaChapterItem,
  MangaChapterDownloadStatus,
  MangaDetail,
  MangaStatus,
  copyMangaDetail,
  parseMangaChapterFromSourceItem,
  parseMangaDetailFromSourceItem,
  sameMangaDetail,
} from '../model/MangaDetailModels'
import { SourceMangaDetailSnapshot, sourceMangaDetailSnapshotCache } from '../model/SourceMangaDetailSnapshotCache'
import { sourceMangaDetailSnapshotPersistence } from '../model/SourceMangaDetailSnapshotPersistence'
import { sourceChapterDisplayRows } from '../model/SourceChapterVisibility'
import { resolveSourceChapterList } from '../model/SourceChapterListResolver'
import { beginSourceHealthObservation } from '../model/SourceHealthCheck'
import { ReaderChapterDescriptor, cloneReaderChapterDescriptor, filterChapterMetadata } from '../model/ReaderChapterSequence'
import {
  Chapter,
  Comic,
  assignComicSourceCover,
  comicDisplayAuthor,
  comicDisplayCover,
  ComicSourceKind,
  isLinkedArchive,
  copyComicShell,
  CustomLibraryCategory,
  ReadingDirection,
  ReadingProgress,
  readingProgressPageIndex,
  updateReadingProgress,
  normalizeSortKey,
  readerFormatFromTags,
  setCompleteSourceChapterCatalog,
} from '../model/ComicModels'
import { downloadBlockedReason, OfflineDownloadService, OfflineDownloadWaitReason, publicSourceWorkUri } from '../model/OfflineDownloadService'
import { OfflineDownloadQueueEntry, OfflineDownloadQueueSnapshot, OfflineDownloadQueueStore, isOfflineDownloadTaskPending } from '../model/OfflineDownloadQueueStore'
import { OfflineDownloadRuntime } from '../model/OfflineDownloadRuntime'
import {
  OfflineDownloadStatus,
} from '../model/OfflineDownloadStore'
import { LibraryStore } from '../model/LibraryStore'
import { LibraryPageUpdateState } from '../state/LibraryPageUpdateState'
import {
  LibraryStorePersistenceService,
  editComicCategoriesAndPersistLibraryStore,
  isRemovableLocalComic,
  isRemovableShelfComic,
  removeComicRecordAndPersistLibraryStore,
  updateLocalLibraryMetadataAndPersistLibraryStore,
  upsertComicAndPersistLibraryStore,
  refreshSourceComicCoverAndPersistLibraryStore,
  refreshSourceMangaDetailAndPersistLibraryStore,
} from '../model/LibraryPersistence'
import {
  LocalLibraryStoredMetadata,
} from '../model/LocalLibraryMetadataService'
import {
  LocalLibraryFolderRescanActionResult,
  LocalLibraryRefreshComicResult,
  LocalLibraryRefreshService,
  formatLocalLibraryFolderRescanActionResult,
} from '../model/LocalLibraryRefreshService'
import { canRescanLocalLibraryFolder } from '../model/LocalLibraryFolderAccessService'
import { parseSourceRelatedManga, SourceManga } from '../model/SourceModels'
import {
  SourceRuntimeRegistry,
  SourceRuntimeRegistryEntry,
  sourceRuntimeEntryEnabled,
} from '../sourceRuntime/SourceRuntimeRegistry'
import { diagnoseSourceOperation } from '../sourceRuntime/SourceRuntimeRunner'
import { executeSourceRequestInWorker as executeMangaDetailSourceOperation } from '../sourceRuntime/SourceRuntimeWorkerClient'
import {
  SourceSettingsRecord,
  appSourceSettingsStore,
  configureSourceSettingsStore,
} from '../sourceRuntime/SourceSettingsStore'
import { sourceSettingsFingerprint } from '../sourceRuntime/SourceSettingsIdentity'
import {
  InMemoryReaderSessionStore,
  ReaderSessionStore,
  ChapterReadMutation,
} from '../model/ReaderSessionStore'
import { SourceReaderSessionRequest } from '../model/SourceReaderSession'
import { SyncReadingSource } from '../deviceSync/DeviceSyncSignals'
import {
  TrackerProgressSyncResult,
  TrackerProgressSyncReason,
  TrackerProgressSyncService,
} from '../model/TrackerProgressSyncService'
import { RouterHelper } from '../common/RouterHelper'
import { MangaDetailRouteChromeState, MangaDetailTitleAction } from '../state/MangaDetailRouteChromeState'
import { LibraryAutomationPreferences, libraryUpdateSkipReason } from '../model/LibraryAutomationPolicy'
import { LibraryAutomationPreferencesStore } from '../model/LibraryAutomationPreferencesStore'
import { synchronizeBackgroundMaintenance } from '../model/BackgroundMaintenance'
import {
  TrackerMappingSearchService,
  TrackerTitleSearchCandidate,
} from '../model/TrackerMappingSearchService'
import { AssetStoreTrackerCredentialSecretStore, ComicTrackerMapping, TRACKER_PROVIDER_CONFIGS, TrackerEntryFields, TrackerProviderConfig, TrackerProviderId,
  TrackerComicPreferences, TrackerPreferencesStore } from '../model/TrackerModels'

type TrackingNumberField = 'chapters' | 'volumes' | 'score'

export const MANGA_DETAIL_ROUTE_NAME: string = 'MangaDetailPage'

interface MangaDetailRouteParams {
  suwayomi?: SuwayomiRoute
  transitionToken?: number
  mangaId?: string
  sourceId?: string
  sourceName?: string
  initialManga?: SourceManga
  mihonImportId?: string
}

interface DetailReadActionPresentation {
  label: string
  chapterLabel: string
  pageLabel: string
}

interface SourceOperationDataPayload {
  manga?: Record<string, Object>
  item?: Record<string, Object>
  items?: Record<string, Object>[]
  chapters?: Record<string, Object>[]
  chapterContext?: Record<string, Object>
  pages?: Record<string, Object>[]
  page?: SourceRuntimePagePayload
  hasNextPage?: boolean
  hasMore?: boolean
  has_more?: boolean
}

interface SourceRuntimePagePayload {
  hasMore?: boolean
  hasNextPage?: boolean
  has_more?: boolean
  nextCursor?: string | null
  next_cursor?: string | null
}

interface SourceOperationResponsePayload {
  ok?: boolean
  data?: SourceOperationDataPayload
}

interface SourceMangaDetailLoadResult {
  detail: MangaDetail
  embeddedChapters: MangaChapterItem[]
  chapterContext?: Record<string, Object>
}

interface SourceMangaRequestArgs {
  mangaId: string
  mangaUrl?: string
}

interface SourceDetailRequestHostHints {
  network: boolean
}

interface SourceDetailRequest {
  type: string
  version: number
  requestId: string
  operation: string
  sourceId: string
  args: SourceMangaRequestArgs
  settings: SourceSettingsRecord
  hostHints: SourceDetailRequestHostHints
}

function s(name: string): string {
  return AppStrings.get(name)
}

class DetailBodyAfterFrame extends FrameCallback {
  private attachBody: () => void
  constructor(attachBody: () => void) {
    super()
    this.attachBody = attachBody
  }
  onFrame(_frameTimeInNano: number): void { this.attachBody() }
}

enum DetailEntryStage {
  SKELETON,
  SYNOPSIS,
  TAGS,
  READY,
}

const DETAIL_ENTRY_SKELETON_SYNOPSIS_WIDTHS: string[] = ['100%', '92%', '68%']
const DETAIL_ENTRY_SKELETON_NOTES_WIDTHS: string[] = ['68%']
const DETAIL_ENTRY_SKELETON_UNKNOWN_TAG_WIDTHS: number[] = [50, 58, 46]
const DETAIL_ENTRY_SKELETON_MAX_TAGS: number = 12
const DETAIL_ENTRY_SKELETON_CHAPTER_WIDTHS: string[] = ['52%', '46%', '57%']
const DETAIL_ENTRY_SKELETON_CHAPTER_ROW_HEIGHT: number = ThemeConstants.TOUCH_TARGET_SM + ThemeConstants.SPACE_MD
const DETAIL_ENTRY_SKELETON_EXPAND_WIDTH: number = ThemeConstants.TOUCH_TARGET_SM + ThemeConstants.SPACE_LG
const DETAIL_ENTRY_SKELETON_HANDOFF_MS: number = 110
// The rotated band stays off-screen at -travel and its glow first enters the
// clipped viewport ~20ms into the cycle. With the previous 220ms delay, devices
// whose detail resolves in ~300ms lost the skeleton before any light swept, so
// the entry delay is kept short enough for the fast-load window to show it.
const DETAIL_ENTRY_SKELETON_SWEEP_DELAY_MS: number = 60
const DETAIL_ENTRY_SKELETON_SWEEP_MS: number = 1500
const DETAIL_ENTRY_SKELETON_SWEEP_ANGLE: number = 20
const DETAIL_ENTRY_SKELETON_SWEEP_SLOPE: number = Math.tan(DETAIL_ENTRY_SKELETON_SWEEP_ANGLE * Math.PI / 180)

@ObservedV2
class DetailEntrySkeletonSweep {
  @Trace viewport?: Area
  @Trace visible: boolean = false
  @Trace atEnd: boolean = false
  @Trace path: string = ''
  blocks: Map<string, DetailEntrySkeletonBlock> = new Map()
  pathUpdatePending: boolean = false

  @Computed
  get travel(): number {
    // Include the horizontal protrusion of the slanted light at the ends of the viewport.
    return Number(this.viewport?.width ?? 0) + Number(this.viewport?.height ?? 0) * DETAIL_ENTRY_SKELETON_SWEEP_SLOPE / 2
  }
}

interface DetailEntrySkeletonBlock {
  area: Area
  radius: number
}

function detailSkeletonRoundedPath(left: number, top: number, width: number, height: number, radius: number): string {
  const right = left + width
  const bottom = top + height
  const r = Math.min(radius, width / 2, height / 2)
  return `M${left + r} ${top} H${right - r} A${r} ${r} 0 0 1 ${right} ${top + r} ` +
    `V${bottom - r} A${r} ${r} 0 0 1 ${right - r} ${bottom} H${left + r} ` +
    `A${r} ${r} 0 0 1 ${left} ${bottom - r} V${top + r} A${r} ${r} 0 0 1 ${left + r} ${top} Z`
}

function detailEntrySkeletonExit(): TransitionEffect {
  return TransitionEffect.asymmetric(TransitionEffect.IDENTITY,
    TransitionEffect.OPACITY.animation({ duration: DETAIL_ENTRY_SKELETON_HANDOFF_MS, curve: Curve.EaseOut }))
}

// Keep mid-size portrait windows such as device 103 in one column.
const DETAIL_DOWNLOAD_REFRESH_DELAY_MS: number = 120
const DETAIL_CHAPTER_LOADING_ICON_SIZE: number = 20
const DETAIL_TRACKING_RESULT_COVER_WIDTH: number = 60
const DETAIL_TRACKING_RESULT_COVER_HEIGHT: number = 88

const DETAIL_PANES_MIN_CONTENT_WIDTH: number = 700
const DETAIL_EQUAL_PANES_MAX_CONTENT_WIDTH: number = 820
const DETAIL_WIDE_PANES_MIN_CONTENT_WIDTH: number = 1000
const DETAIL_WIDE_INFORMATION_WIDTH: number = 360
const DETAIL_POSITION_SETTLE_FRAMES: number = 4
const DETAIL_POSITION_TOLERANCE: number = 0.5
const DETAIL_COVER_BACKDROP_OPACITY: number = 0.5
const DETAIL_COVER_BACKDROP_BLUR_RADIUS_VP: number = 4
const DETAIL_COVER_BACKDROP_HEIGHT: string = '60%'
const DETAIL_SHEET_VIEWPORT_FALLBACK: number = 640
const DETAIL_PREVIEW_HEIGHT_RATIO: number = 0.8
const DETAIL_PREVIEW_HEIGHT_FALLBACK: number = 520
const DETAIL_PREVIEW_LANDSCAPE_VIEWPORT_RATIO: number = 0.9

interface DetailChapterPosition {
  chapterId: string
  y: number
  height: number
}

// The destination must choose single or split layout before its first frame.
// Prefer the window width published by EntryAbility; the display query is only
// the cold-start fallback when no window measurement has been published yet.
function initialDetailContentWidth(windowWidthVp: number): number {
  const width: number = Number.isFinite(windowWidthVp) && windowWidthVp > 0
    ? windowWidthVp : gridFallbackContainerWidth()
  return Math.max(0, width - 2 * ThemeConstants.SPACE_MD)
}

function detailInformationPaneWidth(contentWidth: number): Length {
  if (contentWidth <= DETAIL_EQUAL_PANES_MAX_CONTENT_WIDTH) return '50%'
  if (contentWidth >= DETAIL_WIDE_PANES_MIN_CONTENT_WIDTH) return DETAIL_WIDE_INFORMATION_WIDTH

  // The split row fills the destination, including the insets excluded from
  // contentWidth. Start at that same half width before returning to 360 vp.
  const lastEqualWidth = DETAIL_EQUAL_PANES_MAX_CONTENT_WIDTH / 2 + ThemeConstants.SPACE_MD
  const progress = (contentWidth - DETAIL_EQUAL_PANES_MAX_CONTENT_WIDTH) /
    (DETAIL_WIDE_PANES_MIN_CONTENT_WIDTH - DETAIL_EQUAL_PANES_MAX_CONTENT_WIDTH)
  return lastEqualWidth + (DETAIL_WIDE_INFORMATION_WIDTH - lastEqualWidth) * progress
}

enum SourceDetailContentState {
  UNRESOLVED = 'unresolved',
  LOADING = 'loading',
  READY = 'ready',
  ERROR = 'error',
  LOCAL = 'local',
}

// Keep button teardown out of the detail page's own render pass. Its
// position and motion are shared with the page and the reader handoff.
@ComponentV2
struct DetailReadActionSlot {
  @Require @Param shown: boolean
  @BuilderParam content: () => void

  build() {
    if (this.shown) {
      this.content()
    }
  }
}

// Only an already visible download row can shrink. Skeleton, cached and local
// entries mount in their final layout. The native download button stays in its Row.
@ComponentV2
struct DetailSecondaryActions {
  @Require @Param sourceId: string
  @Require @Param workId: string
  @Require @Param ready: boolean
  @Require @Param foreground: boolean
  @Require @Param motionOff: boolean
  @Require @Param gap: number
  @Require @Param server: boolean
  @BuilderParam fixedActions: () => void
  @BuilderParam libraryActions: () => void
  @Local private showLibrary: boolean = false
  @Local private progress: number = 0
  private animator?: AnimatorResult
  private mounted: boolean = false
  private previousSource: string = ''
  private previousWork: string = ''
  private wasForeground: boolean = false

  aboutToAppear(): void {
    this.updateActions()
    this.mounted = true
  }

  private stopReveal(): void {
    const previous = this.animator
    this.animator = undefined
    previous?.cancel()
  }

  aboutToDisappear(): void {
    this.mounted = false
    this.stopReveal()
  }

  @Monitor('sourceId', 'workId', 'ready', 'foreground', 'motionOff')
  private updateActions(): void {
    const sameView = this.mounted && this.wasForeground && this.foreground && !this.motionOff &&
      this.sourceId === this.previousSource && this.workId === this.previousWork
    this.previousSource = this.sourceId
    this.previousWork = this.workId
    this.wasForeground = this.foreground
    if (sameView && this.ready && this.animator !== undefined) return
    this.stopReveal()
    if (!sameView || !this.ready || this.showLibrary) {
      this.showLibrary = this.ready
      this.progress = this.ready ? 1 : 0
      return
    }

    // A conditional child inserted inside the parent's layout pass can take its
    // final width in one frame. Reserve its space explicitly, frame by frame.
    const ui = this.getUIContext()
    const animator = ui.createAnimator({
      duration: appMotion().duration(CONTROL_CHANGE_MS), easing: 'ease-in-out',
      delay: 0, fill: 'forwards', direction: 'normal', iterations: 1, begin: 0, end: 1,
    })
    this.animator = animator
    animator.onFrame = (value: number): void => {
      if (this.animator !== animator) return
      if (!this.showLibrary) {
        ui.animateTo(controlFeedback(), (): void => { this.showLibrary = true })
      }
      this.progress = value
    }
    animator.onFinish = (): void => {
      if (this.animator !== animator) return
      this.animator = undefined
      this.showLibrary = true
      this.progress = 1
    }
    animator.play()
  }

  private reservedWidth(): number {
    return (this.server ? 3 : 2) * (ThemeConstants.ACTION_CHIP_HEIGHT + this.gap)
  }

  private actionInset(): number {
    return this.reservedWidth() * this.progress
  }

  private entryEffect(): TransitionEffect {
    if (this.animator === undefined || this.motionOff) return TransitionEffect.IDENTITY
    return TransitionEffect.asymmetric(
      TransitionEffect.scale({ x: 0.92, y: 0.92 }).combine(TransitionEffect.OPACITY),
      TransitionEffect.IDENTITY)
  }

  build() {
    Stack({ alignContent: Alignment.End }) {
      Row({ space: this.gap }) {
        this.fixedActions()
      }
      .width('100%')
      .padding({ right: this.actionInset() })
      if (this.showLibrary) {
        Row({ space: this.gap }) {
          this.libraryActions()
        }
        .translate({ x: this.reservedWidth() - this.actionInset() })
        .transition(this.entryEffect())
      }
    }
    .width('100%')
    .clip(true)
  }
}

@ComponentV2
export struct MangaDetailPage {
  @Param transitionCoverId: string = ''
  @Param readerBackdropColor: ResourceColor = ThemeConstants.BG_SUB
  @Param params: MangaDetailRouteParams = {}
  // A detail object is data, not a loading placeholder. A source route may have a real list-row
  // preview before its full detail is resolved, but it must never render a fabricated manga merely
  // because the request has not started yet.
  @Local private manga: MangaDetail | undefined = undefined
  @Local private chapters: MangaChapterItem[] = []
  @Local private detailBodyReady: boolean = false
  @Local private detailChaptersReady: boolean = false
  @Local private detailTransition: MangaDetailTransitionState = connectMangaDetailTransition()
  @Local private detailEntryStage: DetailEntryStage = DetailEntryStage.READY
  @Local private detailForeground: AppForegroundState = connectAppForegroundState()
  @Local private detailSkeletonSweep: DetailEntrySkeletonSweep = new DetailEntrySkeletonSweep()
  private detailSkeletonSweepTimer: number = -1
  private detailSkeletonSweepGeneration: number = 0
  private detailEntryFramePending: boolean = false
  private detailMountGeneration: number = 0
  @Local private isInLibrary: boolean = false
  @Local private favoriteCategoryPickerShown: boolean = false
  private categoryRequest: number = 0
  private serverActionRevision: number = 0
  private serverInstall?: SuwayomiSourceInstall
  private serverLoadTask?: Promise<void>
  @Local private serverInstallLabel: string = ''
  @Local private serverInstallBusy: boolean = false
  private afterServerManager?: () => void
  @Local private serverCategoryWork?: SuwayomiWork
  @Local private serverCatalogFilters?: SourceCatalogFilterState
  private serverFiltersReady?: Promise<void>
  private serverDraft: CategoryPickerDraft = new CategoryPickerDraft()
  private returnToMembership: boolean = false
  @Local private serverChoices: LibraryCategoryChoice[] = []
  @Local private favoriteCategoryChoices: LibraryCategoryChoice[] = []
  @Local private editingFavoriteId: string = ''
  private favoriteChangePending: boolean = false
  @Local private favoriteMatchesShown: boolean = false
  @Local private favoriteMatches: Comic[] = []
  private favoriteAfterMatch: string = ''
  @Local private sourceDetailContentState: SourceDetailContentState = SourceDetailContentState.UNRESOLVED
  // A route list row is preview data. It is not a resolved detail payload.
  @Local private sourceDetailDataResolved: boolean = false
  @Local private sourceChaptersResolved: boolean = false
  @Local private chapterOrderRevision: number = 0
  @Local private downloadBusy: boolean = false
  @Local private trackerSyncBusy: boolean = false
  @Local private trackerMappingBusy: boolean = false
  @Local private trackingSheet: KomaSheetPresentation = createKomaSheetPresentation()
  @Local private trackingFieldGridWidth: number = 0
  @Local private trackingBodyHeight: number = 0
  @Local private detailViewportHeight: number = 0
  @Local private trackingSheetType?: SheetType
  @Local private trackingProviders: TrackerProviderConfig[] = []
  @Local private trackingMappings: ComicTrackerMapping[] = []
  private unsubscribeTrackingMappings?: () => void
  @Local private trackingRemoteStates: Map<TrackerProviderId, TrackerProgressSyncResult> = new Map()
  private trackingCacheKeys: Map<TrackerProviderId, string> = new Map()
  private trackingRefreshes: Map<TrackerProviderId, string> = new Map()
  private trackingStatusMenu: KomaMenuController = new KomaMenuController()
  @Local private trackingMenuProvider?: TrackerProviderId
  @Local private trackingAliases: TitleAliasSearch = new TitleAliasSearch()
  @Local private trackingQueryBusy: boolean = false
  private trackingQueryRun: number = 0
  private trackingSettingsPending: boolean = false
  @Local private trackingSearchProvider?: TrackerProviderConfig
  @Local private trackingSearchChrome: SearchRouteChromeState = new SearchRouteChromeState(false)
  private trackingSearchContent?: ComponentContent<SearchRouteChromeState>
  @Local private trackingResults: TrackerTitleSearchCandidate[] = []
  @Local private trackingSelection?: TrackerTitleSearchCandidate
  @Local private trackingSearchMessage: string = ''
  @Local private localRefreshBusy: boolean = false
  private closeLocalMetadataDialog?: () => void
  @Local private personalNotes: string = ''
  @Local private notesDraft: string = ''
  @Local private notesEditorShown: boolean = false
  @Local private coverEnhancementShown: boolean = false
  @Local private coverEnhancementComic: Comic | undefined = undefined
  @Local private coverEnhancementArtwork: string = ''
  @Local private detailBackdropDecodeEdge: number = 0
  @Local private personalizationBusy: boolean = false
  private readonly downloadMenu: KomaMenuController = new KomaMenuController()
  private readonly downloadButtonId: string = 'manga-detail-download-button'
  private readonly serverDownloadButtonId: string = 'manga-detail-server-download-button'
  private unsubscribeDownloads?: () => void
  private downloadRefreshTimer: number = -1
  private serverDownloadSnapshot?: OfflineDownloadQueueSnapshot
  @Local private localRefreshText: string = ''
  @Local private feedbackText: string = ''
  // Non-empty only when this route cannot resolve its source package. The
  // failure block owns the single recovery action for that state.
  @Local private missingSourceName: string = ''
  @Local private activeLibraryComicId: string = ''
  @Local private linkShareBusy: boolean = false
  private linkShareController?: systemShare.ShareController = undefined
  @Local private languageState: LanguageState = connectLanguageState()
  @Local private detailSafeArea: LayoutSafeAreaState = connectLayoutSafeArea()
  @Local private detailScrollEnabled: boolean = true
  @Local private coverBackdropOffset: number = 0
  @Local private coverBackdropScale: number = 1
  private detailScrollOffset: number = 0
  private detailTopPullOffset: number = 0
  @Local private coverBackdropWidth: number = 0
  @Local private coverBackdropHeight: number = 0
  private get detailScroller(): ListScroller {
    return this.chrome.detailScroller
  }

  private get chapterScroller(): ListScroller {
    return this.chrome.chapterScroller
  }
  private get chapterPresentation(): ChapterListPresentation {
    return this.chrome.chapterPresentation
  }
  @Local private detailContentWidth: number = initialDetailContentWidth(this.detailSafeArea.windowWidthVp)
  private visibleChapterIndex: number = -1
  private chapterScrolling: boolean = false
  private readMotion = new MangaDetailReadMotion()
  private readonly appearanceState = connectAppearanceState()
  private chapterPosition?: DetailChapterPosition = undefined
  private chapterToRestore?: DetailChapterPosition = undefined
  private chapterRestoreStarted: boolean = false
  private chapterMeasureFailed: boolean = false
  private detailReflowGeneration: number = 0

  // Reserve both panes' usable widths before splitting. Window or device
  // orientation alone does not describe the space inside a destination.
  @Computed
  private get usesDetailPanes(): boolean {
    return this.detailContentWidth >= DETAIL_PANES_MIN_CONTENT_WIDTH
  }
  private detailRefreshController: PullRefreshController = new PullRefreshController()
  private detailRefreshTask: Promise<void> | undefined = undefined
  private updatePolicyBusy: boolean = false
  @Param bookmarksLocked: boolean = true
  @Event canViewBookmarks: (work: string) => boolean = () => false
  @Local private pageBookmarks: PageBookmark[] = []
  @Local private pageBookmarksShown: boolean = false
  private bookmarkDestination?: PageBookmark
  private bookmarkReadRevision: number = 0
  @Param libraryStore?: LibraryStore = undefined
  @Param libraryPageUpdates: LibraryPageUpdateState = new LibraryPageUpdateState()
  @Param libraryRevision: number = 0
  @Param libraryPersistenceService?: LibraryStorePersistenceService = undefined
  @Param readerSessionStore: ReaderSessionStore = new InMemoryReaderSessionStore()
  @Param readerProgressRevision: number = 0
  @Event onReadingStateChanged: (comicId: string) => void = () => {}
  @Event onDetailVisited: (comicId: string, detail: MangaDetail) => void = () => {}
  @Event onRelinkLocalArchive: (comic: Comic) => Promise<boolean> = async (_comic: Comic): Promise<boolean> => false
  @Local private commentsShown: boolean = false
  @Local private commentsTarget?: SourceCommentsTarget = undefined
  @Param sourceRegistry: SourceRuntimeRegistry = new SourceRuntimeRegistry()
  @Param chrome: MangaDetailRouteChromeState = new MangaDetailRouteChromeState()
  @Event onBack: () => void = () => {}
  @Event onOpenTextAi: () => void = () => {}
  @Local private textMotion: TextAiContentMotion = new TextAiContentMotion()
  @Local private textLayout: LibraryCoverLayoutState = connectLibraryCoverLayout()
  @Local private displayedText: DetailTranslationView = { loading: false, showing: false, model: '' }
  private textSession: DetailTranslationSession = new DetailTranslationSession()
  @Local private textView: DetailTranslationView = { loading: false, showing: false, model: '' }

  @Event onOpenChapterOrder: (route: ChapterOrderWorkbenchRoute) => void = () => {}
  @Event onOpenSuwayomi: (target: SuwayomiRoute) => void = () => {}
  @Event onOpenReader: (mangaId: string, chapterId: string, intent: ReaderChapterOpenIntent, fromButton: boolean, bookmark?: PageBookmark) => void =
    (_mangaId: string, _chapterId: string, _intent: ReaderChapterOpenIntent) => {}
  @Event onOpenSourceReader: (request: SourceReaderSessionRequest, intent: ReaderChapterOpenIntent, fromButton: boolean, bookmark?: PageBookmark) => void =
    (_request: SourceReaderSessionRequest, _intent: ReaderChapterOpenIntent) => {}
  @Event onMihonCatalogReady: (snapshot: SourceMangaDetailSnapshot, settingsFingerprint: string,
    isCurrent: () => boolean) => Promise<boolean> = async () => false
  @Event onOpenImportRequested: () => void = () => {}
  @Event onRefreshLocalFolder: (comicId: string) => Promise<LocalLibraryFolderRescanActionResult | undefined> =
    async (_comicId: string) => undefined
  @Event onLibraryChanged: () => void = () => {}
  @Event onRemoveLocalComic: (comicId: string) => Promise<boolean> = async (_id: string) => false
  @Event onEditCategories: (comicId: string, added: string[], removed: string[]) => void =
    (_id: string, _added: string[], _removed: string[]) => {}
  @Event onManageCategories: () => void = () => {}
  @Event onOpenExistingFavorite: (comicId: string) => void = () => {}
  @Event onMigrationRequested: (comicId: string) => void = () => {}
  @Local private detailWebChallenge: SourceWebChallengeReceipt | null = null
  @Local private detailWebChallengeShown: boolean = false
  @Local private detailWebChallengeParams: MangaWebRouteParam = { url: '', title: '' }
  private detailWebChallengeGate: SourceWebChallengeGate = new SourceWebChallengeGate()
  private detailChallengeHandle?: string
  @Local private detailAuthentication: SourceWebChallengeReceipt | null = null
  @Local private authentication: SourceAuthenticationRequest | null = null
  private detailAuthenticationGate: SourceWebChallengeGate = new SourceWebChallengeGate()

  private authenticateSource(): void {
    const receipt = this.detailAuthentication
    if (receipt === null || !this.detailAuthenticationGate.claim(receipt.id, this.chrome.visible)) return
    this.authentication = new SourceAuthenticationRequest(receipt.sourceId,
      (): boolean => this.chrome.formRouteActive && this.detailAuthenticationGate.isCurrentClaim(receipt.id),
      async (): Promise<void> => {
        try { await this.detailAuthenticationGate.complete(receipt.id, this.chrome.formRouteActive) }
        finally { if (this.detailAuthentication?.id === receipt.id) this.detailAuthentication = null }
      }, (): void => {
        const next = this.detailAuthenticationGate.releaseLogin(receipt.id)
        if (this.detailAuthentication?.id === receipt.id) this.detailAuthentication = next
      })
  }

  private detailWebChallengeId: number = 0
  private detailWebChallengeClosing: boolean = false

  private clearDetailWebChallenge(keepRejected: boolean = false): void {
    this.detailAuthenticationGate.clear()
    this.detailAuthentication = null
    this.detailWebChallengeGate.clear()
    this.detailWebChallenge = null
    // The verified retry re-enters with the same operation guard; clearing its
    // staged response here would force the retried read back to the network.
    if (keepRejected) return
    const handle = this.detailChallengeHandle
    this.detailChallengeHandle = undefined
    const sourceId = this.sourceDetailRegistryEntry?.sourceId ?? this.params.sourceId?.trim() ?? ''
    if (handle !== undefined && sourceId.length > 0) clearSourceRejectedRequest(sourceId, handle)
  }

  @Monitor('chrome.visible', 'chrome.formRouteActive', 'detailWebChallenge')
  private handleDetailWebChallenge(): void {
    if (!this.chrome.visible) {
      if (!this.chrome.formRouteActive) this.closeDetailWebChallenge()
      return
    }
    if (this.detailWebChallengeShown || this.detailWebChallengeClosing) return
    const receipt = this.detailWebChallenge
    if (receipt === null || receipt.sourceId !== this.params.sourceId?.trim() ||
      !this.detailWebChallengeGate.claim(receipt.id, this.chrome.visible)) return
    const params = prepareSourceWebSession(receipt.sourceId,
      sourceDisplayName(receipt.sourceId, this.sourceDetailRegistryEntry?.manifestName ?? ''), receipt.requestHandle)
    if (params === undefined) {
      this.detailWebChallengeGate.cancel(receipt.id)
      this.detailWebChallenge = null
      return
    }
    this.detailWebChallengeId = receipt.id
    if (params.sourceSession !== undefined) params.sourceSession.allowClearanceRetry = receipt.allowClearanceRetry
    this.detailWebChallengeParams = params
    this.detailWebChallengeShown = true
  }

  private closeDetailWebChallenge(): void {
    if (this.detailWebChallengeShown) this.detailWebChallengeClosing = true
    this.detailWebChallengeShown = false
    if (this.detailWebChallengeId > 0) this.cancelPresentedDetailWebChallenge()
    else if (!this.detailWebChallengeClosing) this.clearDetailWebChallenge()
  }

  private cancelPresentedDetailWebChallenge(): void {
    const id = this.detailWebChallengeId
    if (id <= 0) return
    const session = this.detailWebChallengeParams.sourceSession
    this.detailWebChallengeId = 0
    this.detailWebChallengeGate.cancel(id)
    if (this.detailWebChallenge?.id === id) this.detailWebChallenge = null
    if (session !== undefined) appSourceWebSessionStore.cancel(session.sourceId, session.sessionId)
  }

  private completeDetailWebChallenge(): void {
    const id = this.detailWebChallengeId
    this.detailWebChallengeClosing = true
    this.detailWebChallengeId = 0
    this.detailWebChallengeShown = false
    if (id <= 0) return
    if (this.detailWebChallenge?.id === id) this.detailWebChallenge = null
    void this.detailWebChallengeGate.complete(id, this.chrome.formRouteActive)
  }

  private finishDetailWebChallengeDismiss(): void {
    this.detailWebChallengeClosing = true
    this.cancelPresentedDetailWebChallenge()
    this.detailWebChallengeClosing = false
    this.handleDetailWebChallenge()
  }

  private publishDetailWebChallenge(error: Object, sourceId: string, mangaId: string, requestEpoch: number,
    retryStage: 'detail' | 'chapters', automaticRecovery: boolean): void {
    const entry = this.sourceDetailRegistryEntry
    const explicitLogin = error instanceof SourceRuntimeError &&
      (error.diagnostic.code === 'auth_required' || error.diagnostic.reason === 'auth_required') &&
      (error.diagnostic.status === 0 || error.diagnostic.status === 401)
    if (!automaticRecovery && explicitLogin && entry?.authentication !== undefined) {
      this.detailAuthentication = this.detailAuthenticationGate.issue(sourceId, 'detail', true,
        (): boolean => this.isCurrentSourceDetailRequest(requestEpoch, sourceId, mangaId),
        async (): Promise<void> => { await this.loadSourceMangaDetail(sourceId, mangaId, true, true, retryStage) })
      return
    }
    const eligible = !automaticRecovery && error instanceof SourceRuntimeError &&
      (error.diagnostic.kind === 'challenge' || (error.diagnostic.code === 'auth_required' && entry?.authentication === undefined)) &&
      entry !== undefined && (entry.webSessionOrigins ?? []).length > 0
    this.detailWebChallenge = this.detailWebChallengeGate.issue(sourceId, 'detail', eligible,
      (): boolean => this.isCurrentSourceDetailRequest(requestEpoch, sourceId, mangaId),
      async (): Promise<void> => { await this.loadSourceMangaDetail(sourceId, mangaId, true, true, retryStage) },
      error instanceof SourceRuntimeError && error.diagnostic.kind === 'challenge', this.detailChallengeHandle)
  }

  @Builder
  private DetailWebChallengeSheet() {
    SourceWebSessionSheet({
      params: this.detailWebChallengeParams,
      autoRetryOnClearance: this.detailWebChallengeParams.sourceSession?.allowClearanceRetry ?? false,
      canProbeOriginal: (): boolean => { return this.chrome.visible && this.detailWebChallengeGate.isCurrentClaim(this.detailWebChallengeId) },
      onClose: () => { this.closeDetailWebChallenge() },
      onCompleted: () => { this.completeDetailWebChallenge() },
    })
  }

  private sourceDetailRequestEpoch: number = 0
  private sourceDetailSettingsRevision: string = ''
  private sourceDetailSettingsFingerprint: string = ''
  private initialDetailLoadStarted: boolean = false
  private triedServerResume: boolean = false
  private initialSourceComic?: Comic
  private sourceDetailRegistryEntry?: SourceRuntimeRegistryEntry
  private handledTitleActionRequestSeq: number = 0

  private formatString(key: string, args: Array<string | number>): string {
    let text = s(key)
    args.forEach((value: string | number) => {
      text = text.replace('%s', `${value}`)
    })
    return text
  }

  private isDetailPending(): boolean {
    return this.sourceDetailContentState === SourceDetailContentState.UNRESOLVED ||
      this.sourceDetailContentState === SourceDetailContentState.LOADING
  }

  private hasResolvedManga(): boolean {
    return this.manga !== undefined
  }

  private shouldRenderChapterList(): boolean {
    return this.manga !== undefined &&
      (this.sourceDetailContentState === SourceDetailContentState.LOCAL ||
        this.sourceDetailContentState === SourceDetailContentState.READY)
  }

  private shouldRenderDetailMetadata(): boolean {
    return this.manga !== undefined &&
      (this.sourceDetailContentState === SourceDetailContentState.LOCAL || this.sourceDetailDataResolved)
  }

  private shouldRenderDetailActions(): boolean {
    // Keep the existing error-state actions and menu behavior. Only a pending
    // request suppresses the row, because its controls cannot yet describe a
    // real chapter result.
    return this.manga !== undefined && !this.isDetailPending()
  }

  private shouldShowChapterCount(): boolean {
    return this.sourceDetailContentState === SourceDetailContentState.LOCAL ||
      this.sourceDetailContentState === SourceDetailContentState.READY
  }

  private canAddCurrentMangaToLibrary(): boolean {
    return this.manga !== undefined &&
      (this.sourceDetailContentState === SourceDetailContentState.LOCAL ||
        this.sourceDetailContentState === SourceDetailContentState.READY)
  }

  private prefersLightweightDetailEntry(mode: MangaDetailEntryMode): boolean {
    if (mode !== MangaDetailEntryMode.AUTO) return mode === MangaDetailEntryMode.SMOOTH
    if (mangaDetailEntryPerformance.usesSmooth(this.detailTransition.mode)) return true
    const deviceClass = deviceInfo.performanceClass
    return automaticDetailEntryUsesSkeleton(deviceInfo.chipType || '',
      deviceClass === deviceInfo.PerformanceClassLevel.CLASS_LEVEL_LOW ||
      deviceClass === deviceInfo.PerformanceClassLevel.CLASS_LEVEL_MEDIUM)
  }

  private canFillDetailEntry(): boolean {
    if (!this.chrome.visible || (this.detailTransition.owns(this.params.transitionToken) &&
      this.detailTransition.phase !== MangaDetailTransitionPhase.OPEN)) return false
    if (!this.isDetailPending()) return true
    // Metadata and its chapter catalog arrive independently on a cold open.
    // Keep the outstanding section's placeholder until that request settles.
    return this.detailEntryStage < DetailEntryStage.TAGS && this.shouldRenderDetailMetadata()
  }

  private canShowDetailSkeletonSweep(): boolean {
    return this.detailEntryStage !== DetailEntryStage.READY && this.detailForeground.active && this.chrome.visible &&
      (!this.detailTransition.owns(this.params.transitionToken) ||
        this.detailTransition.phase === MangaDetailTransitionPhase.OPEN)
  }

  @Monitor('detailEntryStage', 'detailForeground.active', 'chrome.visible', 'detailTransition.phase', 'sourceDetailContentState')
  private syncDetailSkeletonSweep(): void {
    // Leave the current sweep in place until its last placeholder hands off.
    const canShow = this.canShowDetailSkeletonSweep()
    if (!canShow || (!this.detailSkeletonSweep.visible && !this.isDetailPending())) {
      this.stopDetailSkeletonSweep()
      return
    }
    if (this.detailSkeletonSweep.visible || this.detailSkeletonSweepTimer >= 0) return
    const generation = ++this.detailSkeletonSweepGeneration
    this.detailSkeletonSweepTimer = setTimeout((): void => {
      this.detailSkeletonSweepTimer = -1
      if (!this.canShowDetailSkeletonSweep() || !this.isDetailPending()) return
      this.updateDetailSkeletonSweepPath()
      this.detailSkeletonSweep.visible = true
      const ui = this.getUIContext()
      ui.postFrameCallback(new DetailBodyAfterFrame((): void => {
        if (generation !== this.detailSkeletonSweepGeneration || !this.canShowDetailSkeletonSweep()) return
        // Only the light moves. Update the mask when its backing layout changes.
        ui.animateTo({ duration: DETAIL_ENTRY_SKELETON_SWEEP_MS, curve: Curve.Linear, iterations: -1 }, () => {
          this.detailSkeletonSweep.atEnd = true
        })
      }))
    }, DETAIL_ENTRY_SKELETON_SWEEP_DELAY_MS)
  }

  private stopDetailSkeletonSweep(): void {
    this.detailSkeletonSweepGeneration++
    if (this.detailSkeletonSweepTimer >= 0) clearTimeout(this.detailSkeletonSweepTimer)
    this.detailSkeletonSweepTimer = -1
    this.detailSkeletonSweep.visible = false
    this.detailSkeletonSweep.atEnd = false
    this.detailSkeletonSweep.path = ''
  }

  private updateDetailSkeletonSweepBlock(key: string, area?: Area, radius: number = ThemeConstants.RADIUS_ROUND): void {
    if (area === undefined) this.detailSkeletonSweep.blocks.delete(key)
    else this.detailSkeletonSweep.blocks.set(key, { area, radius })
    this.queueDetailSkeletonSweepPath()
  }

  private queueDetailSkeletonSweepPath(): void {
    if (!this.detailSkeletonSweep.visible || this.detailSkeletonSweep.pathUpdatePending) return
    this.detailSkeletonSweep.pathUpdatePending = true
    this.getUIContext().postFrameCallback(new DetailBodyAfterFrame((): void => {
      this.detailSkeletonSweep.pathUpdatePending = false
      if (this.detailSkeletonSweep.visible) this.updateDetailSkeletonSweepPath()
    }))
  }

  private updateDetailSkeletonSweepPath(): void {
    const sweep = this.detailSkeletonSweep
    const viewport = sweep.viewport
    if (viewport === undefined) return
    const ui = this.getUIContext()
    const originX = Number(viewport.globalPosition.x)
    const originY = Number(viewport.globalPosition.y)
    const paths: string[] = []
    sweep.blocks.forEach((block: DetailEntrySkeletonBlock): void => {
      const width = Number(block.area.width)
      const height = Number(block.area.height)
      const left = Number(block.area.globalPosition.x) - originX
      const top = Number(block.area.globalPosition.y) - originY
      if (width <= 0 || height <= 0 || left + width <= 0 || top + height <= 0 ||
        left >= Number(viewport.width) || top >= Number(viewport.height)) return
      paths.push(detailSkeletonRoundedPath(ui.vp2px(left), ui.vp2px(top), ui.vp2px(width), ui.vp2px(height),
        ui.vp2px(block.radius)))
    })
    sweep.path = paths.join(' ')
  }

  private preparedDetailComic: string = ''

  @Monitor('manga', 'chrome.visible', 'activeLibraryComicId')
  private recordVisibleDetail(): void {
    const detail = this.manga
    if (!this.chrome.visible || detail === undefined || !detail.title.trim() ||
      this.chrome.footprintVisit !== undefined || (!this.params.sourceId && !this.activeLibraryComicId)) return
    // Consume the open even when recording is disabled. A later refresh or a
    // return after turning off incognito must not replay the original action.
    this.chrome.footprintVisit = ''
    this.onDetailVisited(this.currentComicId(), detail)
  }

  @Monitor('detailTransition.phase', 'chrome.visible', 'manga', 'detailChaptersReady')
  private warmDetailReaderModel(): void {
    if (!this.chrome.visible || !this.detailChaptersReady || this.manga === undefined ||
      (this.detailTransition.owns(this.params.transitionToken) && this.detailTransition.phase !== MangaDetailTransitionPhase.OPEN)) return
    const comic = this.currentComicId()
    if (!comic || comic === this.preparedDetailComic) return
    this.preparedDetailComic = comic
    const mount = this.detailMountGeneration
    const current = (): boolean => this.chrome.visible && mount === this.detailMountGeneration && this.currentComicId() === comic
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    void new ReaderPreferencesStore(context).loadForComic(comic).then(async (prefs): Promise<void> => {
      if (prefs.superResolutionEnabled && current()) {
        await ReaderSuperResolutionService.prepareSelectedModel(context, prefs.superResolutionModel, prefs.superResolutionBackend, current)
      }
    }).catch((): void => {})
  }

  @Monitor('detailTransition.phase', 'chrome.visible', 'sourceDetailContentState', 'sourceDetailDataResolved', 'manga')
  private scheduleDetailEntryContent(): void {
    if (this.detailEntryStage === DetailEntryStage.READY || this.detailEntryFramePending ||
      !this.canFillDetailEntry()) return
    const mount = this.detailMountGeneration
    this.detailEntryFramePending = true
    this.getUIContext().postFrameCallback(new DetailBodyAfterFrame((): void => {
      if (mount !== this.detailMountGeneration) return
      this.detailEntryFramePending = false
      if (!this.canFillDetailEntry()) return
      if (this.detailEntryStage === DetailEntryStage.SKELETON) {
        this.detailBodyReady = true
        this.detailEntryStage = DetailEntryStage.SYNOPSIS
      } else if (this.detailEntryStage === DetailEntryStage.SYNOPSIS) {
        this.detailEntryStage = DetailEntryStage.TAGS
      } else {
        this.detailChaptersReady = true
        this.detailEntryStage = DetailEntryStage.READY
      }
      hiTraceMeter.traceByValue(hiTraceMeter.HiTraceOutputLevel.COMMERCIAL, 'KomaDetailEntryStage', this.detailEntryStage)
      this.scheduleDetailEntryContent()
    }))
  }

  aboutToAppear(): void {
    configureSourceSettingsStore(this.getUIContext().getHostContext() as common.UIAbilityContext)
    this.chrome.showTitle = false
    hiTraceMeter.startTrace('KomaDetailSeed', 0)
    try {
      if (!this.seedServerDetail()) this.seedSourceDetailFromInitialRouteManga()
    } finally {
      hiTraceMeter.finishTrace('KomaDetailSeed', 0)
    }
    const mount = ++this.detailMountGeneration
    this.refreshPageBookmarks()
    const transition = this.detailTransition
    this.detailEntryFramePending = false
    this.detailEntryStage = DetailEntryStage.READY
    this.syncTransitionCoverSource()
    if (transition.owns(this.params.transitionToken) && transition.phase === MangaDetailTransitionPhase.OPENING) {
      this.detailBodyReady = false
      this.detailChaptersReady = false
      const token = transition.routeToken
      const ui = this.getUIContext()
      const entryMode = connectAppearanceState().detailEntryMode
      // #506: AUTO may use the ordinary full-layout transition when this
      // destination already owns its real catalogue. A title card alone is
      // still pending. Explicit Smooth / Standard and all other sources keep
      // their original policies. Do not teach AUTO from this forced choice.
      const readyServerEntry = entryMode === MangaDetailEntryMode.AUTO && !!this.chrome.suwayomi &&
        this.sourceDetailDataResolved && this.shouldRenderChapterList() &&
        (this.chapters.length > 0 || !!this.chrome.suwayomi.manga)
      if (!readyServerEntry && this.prefersLightweightDetailEntry(entryMode)) {
        if (entryMode === MangaDetailEntryMode.AUTO) {
          hiTraceMeter.traceByValue(hiTraceMeter.HiTraceOutputLevel.COMMERCIAL, 'KomaDetailAutoUsesLearnedSmooth',
            mangaDetailEntryPerformance.usesSmooth(transition.mode) ? 1 : 0)
        }
        // Only the cover landing layout gates the animation. The staged body
        // resumes on separate frames when the real navigation animation ends.
        this.detailEntryStage = DetailEntryStage.SKELETON
        hiTraceMeter.traceByValue(hiTraceMeter.HiTraceOutputLevel.COMMERCIAL, 'KomaDetailEntryStage', this.detailEntryStage)
        ui.postFrameCallback(new DetailBodyAfterFrame((): void => {
          if (this.detailMountGeneration !== mount || !transition.owns(token)) return
          MangaDetailTransitionCoordinator.syncDetailCoverTarget(ui)
          transition.markDetailLayoutReady(token)
        }))
      } else {
        if (entryMode === MangaDetailEntryMode.AUTO && !readyServerEntry) {
          mangaDetailEntryPerformance.start(token, transition.mode)
        }
        // The standard motion waits for the real layout so a list won't mount
        // partway through the animation.
        ui.postFrameCallback(new DetailBodyAfterFrame((): void => {
          if (this.detailMountGeneration !== mount || !transition.owns(token)) return
          this.detailBodyReady = true
          ui.postFrameCallback(new DetailBodyAfterFrame((): void => {
            if (this.detailMountGeneration !== mount || !transition.owns(token)) return
            this.detailChaptersReady = true
            ui.postFrameCallback(new DetailBodyAfterFrame((): void => {
              if (this.detailMountGeneration !== mount || !transition.owns(token)) return
              MangaDetailTransitionCoordinator.syncDetailCoverTarget(ui)
              mangaDetailEntryPerformance.layoutReady(token)
              transition.markDetailLayoutReady(token)
            }))
          }))
        }))
      }
    } else if (!this.usesDetailPanes && this.sourceDetailDataResolved && this.chapters.length > 0) {
      // Let the cover and main reading action render first, followed by the
      // metadata and secondary actions, then the virtual chapter rows.
      const ui = this.getUIContext()
      ui.postFrameCallback(new DetailBodyAfterFrame((): void => {
        if (this.detailMountGeneration !== mount) return
        this.detailBodyReady = true
        ui.postFrameCallback(new DetailBodyAfterFrame((): void => {
          if (this.detailMountGeneration === mount) this.detailChaptersReady = true
        }))
      }))
    } else {
      this.detailBodyReady = true
      this.detailChaptersReady = true
    }
    this.syncTitleActions()
    this.loadInitialDetailWhenVisible()
    this.syncTextTranslation()
    this.unsubscribeTrackingMappings = this.trackingStore().subscribeMappings(() => {
      void this.refreshTrackingAvailability()
    })
    this.refreshTrackingWhenVisible()
    const filesDir = (this.getUIContext().getHostContext() as common.UIAbilityContext).filesDir
    this.unsubscribeDownloads = OfflineDownloadRuntime.subscribe(filesDir, (signal, progress, comicId) => {
      if (signal === 'progress') {
        if (progress !== undefined && this.chrome.visible && progress.comicId === this.currentComicId()) {
          this.chapterPresentation.showDownloadProgress(progress.chapterId,
            this.formatString('downloads_page_progress', [progress.downloadedPageCount, progress.pageCount]))
        }
        return
      }
      if (comicId !== undefined && comicId !== this.currentComicId()) return
      this.scheduleDownloadRefresh()
    })
  }

  private chapterArchives: ChapterArchiveActions = new ChapterArchiveActions()
  @Local private chapterArchiveBusy: boolean = false

  @Builder
  private ArchiveLoading() {
    LoadingDialogV2({ content: $r('app.string.archive_preparing') })
  }

  private async exportChapter(chapterId: string, share: boolean): Promise<void> {
    const chapter = this.chapters.find((item: MangaChapterItem): boolean => item.id === chapterId)
    if (chapter === undefined) return
    const comicId = this.currentComicId()
    const library = this.libraryStore
    const comic = library?.getComicSummary(comicId)
    const local = comic !== undefined && chapterPagesAreLocalOffline(comic.sourceKind)
    const title = this.manga?.title ?? ''
    await this.runArchiveAction(comicId, share, local, async (context, active): Promise<ChapterArchiveFile> => {
      if (!local || comic === undefined) {
        return prepareChapterArchive(context, comicId, chapterId, title, chapter.title)
      }
      const stored = library?.readComicChapter(comic.id, chapterId)
      if (stored === undefined) throw new Error('chapter_archive_read_failed')
      const result = await prepareChapterArchive(context, comicId, chapterId, title, chapter.title,
        (directory: string): Promise<number> => writeLocalChapter(context.cacheDir, comic, stored, directory, active))
      // Never save a rebuilt chapter over the user's CBZ, even for a single-chapter work.
      result.sourceUri = comic.localImportOrigin?.sourceUris[0] ?? stored.sourcePath
      return result
    })
  }

  private async exportOriginal(share: boolean): Promise<void> {
    const library = this.libraryStore
    const comic = library?.getComicSummary(this.currentComicId())
    if (library === undefined || comic === undefined || !singleArchiveUri(library, comic)) return
    await this.runArchiveAction(comic.id, share, true, (context): Promise<ChapterArchiveFile> =>
      prepareOriginalArchive(context, library, comic, share))
  }

  private async runArchiveAction(comicId: string, share: boolean, local: boolean,
    prepare: (context: common.UIAbilityContext, active: () => boolean) => Promise<ChapterArchiveFile>): Promise<void> {
    if (this.chapterArchiveBusy) return
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    const prompt = this.getUIContext().getPromptAction()
    let canceled = false
    let preparing = true
    let dialog = -1
    const active = (): boolean => !canceled && this.chrome.visible && this.currentComicId() === comicId
    const timer = setTimeout((): void => {
      if (!local || !preparing || !active()) return
      void prompt.openCustomDialog(komaLoadingDialogOptions({
        builder: (): void => { this.ArchiveLoading() },
        alignment: DialogAlignment.Center, autoCancel: false,
        onWillDismiss: (action: DismissDialogAction): void => {
          if (preparing) canceled = true
          dialog = -1
          action.dismiss()
        },
      })).then((id: number): void => {
        if (preparing && active()) dialog = id
        else prompt.closeCustomDialog(id)
      }).catch((): void => {})
    }, 220)
    const done = (): void => {
      if (!preparing) return
      preparing = false
      clearTimeout(timer)
      if (dialog < 0) return
      try { prompt.closeCustomDialog(dialog) } catch (_error) { /* The destination already closed. */ }
    }
    this.chapterArchiveBusy = true
    try {
      await this.chapterArchives.performFile(context, share, active, async (): Promise<ChapterArchiveFile> => {
        try {
          return await prepare(context, active)
        } finally { done() }
      })
    } catch (error) {
      if (!active() || (error as Error).message === CHAPTER_ARCHIVE_CANCELED) return
      DiagnosticLogger.exception('chapters', 'archive_export_failed', error as Error)
      this.showToast(chapterArchiveFailureText(error as Error))
    } finally {
      done()
      this.chapterArchiveBusy = false
    }
  }

  private async relinkArchive(): Promise<void> {
    const comic = this.libraryStore?.getComicSummary(this.currentComicId())
    if (this.localRefreshBusy || this.chapterArchiveBusy || comic === undefined || !isLinkedArchive(comic)) return
    this.localRefreshBusy = true
    try {
      if (await this.onRelinkLocalArchive(comic) && this.chrome.visible && this.currentComicId() === comic.id) {
        this.loadLocalOrMissingManga(comic.id)
        this.localRefreshText = s('archive_relink_done')
        this.showToast(this.localRefreshText)
      }
    } catch (error) {
      if (this.chrome.visible && this.currentComicId() === comic.id) {
        const code = (error as Error).message ?? ''
        this.localRefreshText = ['linked_archive_duplicate', 'linked_archive_mismatch'].includes(code) ?
          s(code) : s('archive_relink_failed')
        this.showToast(this.localRefreshText)
      }
    } finally {
      this.localRefreshBusy = false
    }
  }

  @Monitor('chrome.visible')
  private loadInitialDetailWhenVisible(): void {
    // The library/memory snapshot supplies the first frame. Start revalidation
    // from the destination's actual shown lifecycle. Keep one monitor for this
    // exact path so another visibility callback cannot replace the initial load.
    if (!this.chrome.visible) {
      this.categoryRequest++
      this.serverActionRevision++
      this.serverInstallBusy = false
      return
    }
    if (!this.initialDetailLoadStarted) {
      this.initialDetailLoadStarted = true
      void this.loadMangaDetail()
    } else if (this.chrome.suwayomi) {
      this.applyChapterStatesToCurrent()
      const current = this.chrome.suwayomi
      const afterManager = this.afterServerManager
      this.afterServerManager = undefined
      void this.loadServerWork(current, false).then((): void => {
        if (this.chrome.visible && this.chrome.suwayomi === current) afterManager?.()
        if (!this.returnToMembership || !this.chrome.visible || this.chrome.suwayomi !== current) return
        this.returnToMembership = false
        void this.openServerCategories(current, true)
      })
    } else if (this.missingSourceName.length > 0) {
      // Returning from the source manager may have installed or enabled the
      // package. Retry only the missing-source state; normal revisits stay cached.
      void this.loadMangaDetail()
    } else {
      this.refreshLocalEpubChapterProjection()
    }
    this.scheduleDownloadRefresh()
  }

  aboutToDisappear(): void {
    this.clearPageBookmarks()
    this.textMotion.reset()
    this.textSession.leave()
    this.closeLocalMetadataDialog?.()
    this.chrome.suwayomi?.dispose()
    this.chrome.suwayomi = undefined
    this.stopDetailSkeletonSweep()
    this.detailSkeletonSweep.blocks.clear()
    this.preparedDetailComic = ''
    const token = this.params.transitionToken
    if (token !== undefined) mangaDetailEntryPerformance.cancel(token)
    this.commentsShown = false
    this.detailMountGeneration++
    this.detailReflowGeneration++
    this.downloadMenu.close()
    this.unsubscribeDownloads?.()
    this.unsubscribeDownloads = undefined
    if (this.downloadRefreshTimer >= 0) clearTimeout(this.downloadRefreshTimer)
    this.downloadRefreshTimer = -1
    this.leaveTrackingSearch()
    this.trackingAliases.reset(this.trackingSearchChrome)
    this.trackingSearchContent?.dispose()
    this.trackingSearchContent = undefined
    this.unsubscribeTrackingMappings?.()
    this.unsubscribeTrackingMappings = undefined
    this.notesEditorShown = false
    this.coverEnhancementShown = false
    this.favoriteCategoryPickerShown = false
    // A hidden detail route must not let an old source response repaint a later route instance.
    this.closeDetailWebChallenge()
    this.clearDetailWebChallenge()
    this.sourceDetailRequestEpoch = this.sourceDetailRequestEpoch + 1
    this.chrome.pageActionsAvailable = false
    this.chrome.sourceReloadAvailable = false
    this.chrome.relatedMangaAvailable = false
  }

  @Monitor('chrome.actionRequestSeq')
  private consumeTitleActionRequest(): void {
    const requestSeq = this.chrome.actionRequestSeq
    if (requestSeq <= this.handledTitleActionRequestSeq) {
      return
    }
    this.handledTitleActionRequestSeq = requestSeq
    this.runTitleAction(this.chrome.requestedAction)
  }

  @Monitor('manga', 'isInLibrary', 'sourceDetailContentState', 'localRefreshBusy', 'personalizationBusy',
    'linkShareBusy', 'chapterArchiveBusy', 'sourceChaptersResolved', 'chapters')
  private syncTitleActionsFromDetailState(): void {
    this.syncTitleActions()
  }

  private syncTitleActions(): void {
    if (this.sourceDetailContentState === SourceDetailContentState.LOCAL ||
      this.sourceDetailContentState === SourceDetailContentState.READY) {
      const title = this.manga?.title?.trim() ?? ''
      this.chrome.resolvedTitle = title === s('manga_detail_title_fallback') ? '' : title
    }
    const actionsAvailable = this.shouldRenderDetailActions()
    this.chrome.pageActionsAvailable = actionsAvailable
    this.chrome.sourceReloadAvailable = this.canReloadSourceDetail()
    this.chrome.relatedMangaAvailable = actionsAvailable && (this.manga?.relatedManga?.length ?? 0) > 0
    this.chrome.webActionsAvailable = actionsAvailable && this.mangaWebUrl() !== undefined
    this.chrome.linkShareBusy = this.linkShareBusy
    this.chrome.localRefreshAvailable = actionsAvailable && this.canCheckLocalLibraryRefresh()
    this.chrome.localMetadataAvailable = actionsAvailable && this.canEditLocalMetadata()
    const comic = this.libraryStore?.getComicSummary(this.currentComicId())
    this.chrome.originalFileAvailable = actionsAvailable && comic !== undefined && this.libraryStore !== undefined &&
      singleArchiveUri(this.libraryStore, comic) !== undefined
    this.chrome.linkedOriginal = actionsAvailable && isLinkedArchive(comic)
    this.chrome.archiveBusy = this.chapterArchiveBusy
    this.chrome.migrationAvailable = actionsAvailable && canMigrateLibraryComic(comic)
    this.personalNotes = comic?.personalNotes ?? ''
    this.chrome.personalDataAvailable = actionsAvailable && comic !== undefined
    this.chrome.updatePolicyAvailable = actionsAvailable && comic !== undefined && !chapterPagesAreLocalOffline(comic.sourceKind)
    this.chrome.coverActionsAvailable = actionsAvailable && comic !== undefined && !chapterPagesAreLocalOffline(comic.sourceKind)
    this.chrome.customCoverAvailable = comic?.customCoverUri !== undefined
    this.chrome.coverEnhancementAvailable = this.chrome.coverActionsAvailable &&
      (comic?.enhancedCoverUri !== undefined || (this.baseCoverForEnhancement(comic).length > 0))
    this.chrome.chapterOrderReviewAvailable = actionsAvailable && this.canReviewChapterOrder()
    this.chrome.chapterDownloadAvailable = actionsAvailable &&
      (comic === undefined || !chapterPagesAreLocalOffline(comic.sourceKind))
    this.chrome.personalizationBusy = this.personalizationBusy
    this.chrome.localRefreshBusy = this.localRefreshBusy
  }

  private mangaWebUrl(): string | undefined {
    if (this.chrome.suwayomi) return this.chrome.suwayomi.webUrl
    const page = mangaHttpUrl(this.manga?.webUrl)
    if (page !== undefined) return page
    // Private-library sourcePath may be a feed/download URL rather than a work page.
    if ((this.manga?.sourceId?.trim() ?? '').length === 0) return undefined
    return mangaHttpUrl(this.manga?.url)
  }

  private async shareMangaLink(): Promise<void> {
    const url = this.mangaWebUrl()
    if (url === undefined || this.linkShareBusy) return
    this.linkShareBusy = true
    let controller: systemShare.ShareController | undefined = undefined
    const dismissed = (): void => {
      controller?.off('dismiss', dismissed)
      if (this.linkShareController === controller) {
        this.linkShareController = undefined
        this.linkShareBusy = false
      }
    }
    try {
      controller = new systemShare.ShareController(new systemShare.SharedData({
        utd: utd.UniformDataType.HYPERLINK, content: url, title: this.manga?.title ?? '',
      }))
      this.linkShareController = controller
      controller.on('dismiss', dismissed)
      await controller.show(this.getUIContext().getHostContext() as common.UIAbilityContext, {
        selectionMode: systemShare.SelectionMode.SINGLE,
        previewMode: systemShare.SharePreviewMode.DEFAULT,
      })
    } catch (_error) {
      dismissed()
      if (this.chrome.visible) komaShowToast(this.getUIContext(), komaToastOptions({ message: s('manga_detail_share_failed') }))
    }
  }

  private canReloadSourceDetail(): boolean {
    if (this.chrome.suwayomi) return true
    return (this.params.sourceId?.trim().length ?? 0) > 0 &&
      (this.params.mangaId?.trim().length ?? 0) > 0
  }

  private missingSourceDisplayName(sourceId: string): string {
    const currentName = this.manga?.sourceName?.trim() ?? ''
    if (currentName.length > 0) return currentName
    const mangaId = this.params.mangaId?.trim() ?? ''
    const comic = mangaId.length === 0 ? undefined :
      this.findSourceRuntimeComic(sourceId, mangaId, this.sourceComicId(sourceId, mangaId), true)
    const libraryName = comic?.sourceMetadata?.sourceName?.trim() ?? ''
    if (libraryName.length > 0) return libraryName
    const routeName = this.params.sourceName?.trim() ?? ''
    return routeName.length > 0 ? routeName : sourceId
  }

  private openMissingSourceRecovery(): void {
    const sourceId = this.params.sourceId?.trim() ?? ''
    if (sourceId.length === 0) return
    const name = this.missingSourceName.length > 0 ? this.missingSourceName : sourceId
    RouterHelper.openMissingSourceRecovery(sourceId, name)
  }

  private promptMissingSourceRecovery(): void {
    const sourceId = this.params.sourceId?.trim() ?? ''
    if (sourceId.length === 0 || this.missingSourceName.length === 0) return
    RouterHelper.promptMissingSourceRecovery(this.getUIContext(), sourceId, this.missingSourceName,
      this.currentReadingProgress() !== undefined)
  }

  private canPullRefreshDetail(): boolean {
    return this.canReloadSourceDetail() || this.canCheckLocalLibraryRefresh()
  }

  private refreshMangaDetail(): Promise<void> {
    if (this.detailRefreshTask !== undefined) return this.detailRefreshTask
    const task = this.performDetailRefresh().finally((): void => {
      if (this.detailRefreshTask === task) this.detailRefreshTask = undefined
    })
    this.detailRefreshTask = task
    return task
  }

  private async performDetailRefresh(): Promise<void> {
    if (this.chrome.suwayomi) {
      await this.loadServerWork(this.chrome.suwayomi, true)
      return
    }
    if (this.canReloadSourceDetail()) {
      await this.loadSourceMangaDetail(this.params.sourceId!.trim(), this.params.mangaId!.trim(), true)
    } else if (this.canCheckLocalLibraryRefresh()) {
      await this.checkLocalLibraryRefreshNow()
    }
  }

  private async showUpdatePolicy(): Promise<void> {
    if (this.updatePolicyBusy) return
    const comicId = this.currentComicId()
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    const store = new LibraryAutomationPreferencesStore(context)
    this.updatePolicyBusy = true
    try {
      const policy = await store.load()
      const comic = this.libraryStore?.getComic(comicId)
      if (comic === undefined || !this.chrome.visible || comicId !== this.currentComicId()) return
      const reason = libraryUpdateSkipReason(comic, this.readerSessionStore, policy)
      const manualOnly = policy.manualOnlyComicIds?.includes(comicId) === true
      let message = manualOnly ? s('manga_update_policy_manual_detail') : s('manga_update_policy_follow_detail')
      if (reason !== undefined && !manualOnly && reason !== 'automation_skip_not_due') {
        message += '\n' + AppStrings.format('manga_update_policy_skipped', s(reason))
      } else if (!manualOnly && policy.skipOutsideReleasePeriod && comic.updateSchedule !== undefined) {
        const locale = connectLanguageState().effectiveLocale
        const date = new Intl.DateTimeFormat(locale, { year: 'numeric', month: 'long', day: 'numeric' })
          .format(new Date(comic.updateSchedule.nextCheckAt))
        message += '\n' + AppStrings.format('manga_update_policy_expected', date)
      }
      this.getUIContext().showAlertDialog(komaAlertOptions({
        title: s('manga_update_policy'), message, autoCancel: true,
        primaryButton: { value: s('common_cancel'), action: () => {} },
        secondaryButton: { value: s(manualOnly ? 'manga_update_policy_follow' : 'library_update_skip_manual_only'),
          action: (): void => { void this.saveUpdatePolicy(context, comicId, !manualOnly) } },
      }))
    } catch (_error) {
      if (this.chrome.visible) this.showToast(s('manga_update_policy_load_failed'))
    } finally {
      this.updatePolicyBusy = false
    }
  }

  private async saveUpdatePolicy(context: common.UIAbilityContext, comicId: string, manualOnly: boolean): Promise<void> {
    if (this.updatePolicyBusy || this.libraryStore?.getComicSummary(comicId) === undefined) return
    this.updatePolicyBusy = true
    try {
      await new LibraryAutomationPreferencesStore(context).update((policy: LibraryAutomationPreferences): void => {
        const ids = (policy.manualOnlyComicIds ?? []).filter((id: string): boolean => id !== comicId)
        if (manualOnly) ids.push(comicId)
        policy.manualOnlyComicIds = ids
      })
      await synchronizeBackgroundMaintenance(context)
    } catch (error) {
      DiagnosticLogger.exception('library_update', 'work_policy_save_failed', error as Error)
      if (this.chrome.visible) this.showToast(s('automation_save_failed'))
    } finally {
      this.updatePolicyBusy = false
    }
  }

  // Detail and Reader resolve the same complete catalog before their own
  // filters. The detail display direction stays an independent preference.
  private canReviewChapterOrder(): boolean {
    return this.chrome.suwayomi === undefined && this.sourceChaptersResolved &&
      this.sourceDetailContentState === SourceDetailContentState.READY &&
      (this.manga?.sourceId?.length ?? 0) > 0 && this.chapters.length > 1
  }

  private currentChapterOrderCatalog(): ReaderChapterOrderCatalog | undefined {
    const sourceId = this.manga?.sourceId
    if (sourceId === undefined || !this.canReviewChapterOrder()) return undefined
    return {
      sourceId: sourceId, workId: this.currentComicId(), scope: 'complete',
      sourceOrder: sourceChapterOrderFor(sourceId), chapters: UIUtils.getTarget(this.chapters),
    }
  }

  @Computed
  private get confirmedChapterOrder(): ReaderChapterOrder | undefined {
    void this.chapterOrderRevision
    const catalog = this.currentChapterOrderCatalog()
    return catalog === undefined ? undefined : chapterOrderLocalStore.resolve(catalog)
  }

  private clearPageBookmarks(): void {
    this.bookmarkReadRevision++
    this.bookmarkDestination = undefined
    this.pageBookmarksShown = false
    this.pageBookmarks = []
    this.chrome.pageBookmarkWork = ''
    this.chrome.pageBookmarkCount = 0
  }

  private pageBookmarkAccess(work: string): boolean {
    return this.chrome.visible && !this.bookmarksLocked && work.length > 0 &&
      this.currentComicId() === work && this.canViewBookmarks(work)
  }

  @Monitor('chrome.visible', 'activeLibraryComicId', 'manga', 'libraryRevision', 'bookmarksLocked')
  private refreshPageBookmarks(): void {
    const work = this.currentComicId()
    if (!this.pageBookmarkAccess(work) || this.chrome.pageBookmarkWork !== work) this.clearPageBookmarks()
    if (!this.pageBookmarkAccess(work)) return
    const revision = ++this.bookmarkReadRevision
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    void openUserDataDatabase(context).then((store): void => {
      if (revision !== this.bookmarkReadRevision || !this.pageBookmarkAccess(work)) return
      const marks = pageBookmarksFor(store, work, true)
      this.chrome.pageBookmarkWork = work
      this.chrome.pageBookmarkCount = marks.length
      if (this.pageBookmarksShown) {
        this.getUIContext().animateTo(controlFeedback(), (): void => { this.pageBookmarks = marks })
      } else this.pageBookmarks = marks
    }).catch((): void => {
      if (revision === this.bookmarkReadRevision) this.clearPageBookmarks()
    })
  }

  private async deletePageBookmarks(marks: PageBookmark[]): Promise<void> {
    const mark = marks[0]
    if (!mark) return
    if (!this.pageBookmarkAccess(mark.comicId)) return
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    try {
      const store = await openUserDataDatabase(context)
      if (!this.pageBookmarksShown || !this.pageBookmarkAccess(mark.comicId)) return
      const state = connectIncognitoState()
      const incognito = state.isEnabledForSource(this.manga?.sourceId || this.params.sourceId || '') ||
        state.isSourceEnabled(this.libraryStore?.getComicSummary(mark.comicId)?.sourceRuntimeId)
      if (BackupRestoreActivity.isRestoring()) {
        this.showToast(s('page_bookmark_failed'))
        return
      }
      if (!removePageBookmarks(store, context.filesDir, mark.comicId, marks, true, incognito)) {
        this.showToast(s(incognito ? 'page_bookmark_incognito' : 'page_bookmark_failed'))
        return
      }
      this.refreshPageBookmarks()
      this.showToast(s(marks.length === 1 ? 'page_bookmark_removed' : 'page_bookmarks_deleted'))
    } catch (_) {
      if (!this.pageBookmarksShown || !this.pageBookmarkAccess(mark.comicId)) return
      this.refreshPageBookmarks()
      this.showToast(s('page_bookmark_failed'))
    }
  }

  private finishPageBookmarks(): void {
    const mark = this.bookmarkDestination
    this.bookmarkDestination = undefined
    this.pageBookmarksShown = false
    if (!mark || !this.pageBookmarkAccess(mark.comicId)) return
    if (!this.pageBookmarks.some((item: PageBookmark): boolean => item.id === mark.id)) return
    this.openDetailChapter(mark.chapterId, false, mark)
  }

  @Builder
  private BookmarkSheet() {
    KomaModalScaffold({ title: s('page_bookmarks'), contentOwnsScrolling: true,
      onClose: (): void => { this.pageBookmarksShown = false } }) {
      if (!this.bookmarksLocked) {
        PageBookmarkGallery({ marks: this.pageBookmarks,
          active: this.pageBookmarksShown,
          removePages: (marks: PageBookmark[]): void => { void this.deletePageBookmarks(marks) },
          openPage: (mark: PageBookmark): void => {
            if (!this.pageBookmarkAccess(mark.comicId)) return
            this.bookmarkDestination = mark
            this.pageBookmarksShown = false
          },
        })
      }
    }
  }

  private runTitleAction(action: MangaDetailTitleAction): void {
    if (action === MangaDetailTitleAction.OPEN_PAGE_BOOKMARKS) {
      if (this.pageBookmarks.length > 0 && this.pageBookmarkAccess(this.chrome.pageBookmarkWork)) {
        this.bookmarkDestination = undefined
        this.pageBookmarksShown = true
      }
      return
    }
    if (action === MangaDetailTitleAction.REVIEW_CHAPTER_ORDER) {
      const catalog = this.currentChapterOrderCatalog()
      if (catalog === undefined) return
      catalog.chapters = catalog.chapters.map((chapter: ReaderChapterDescriptor): ReaderChapterDescriptor =>
        cloneReaderChapterDescriptor(chapter))
      this.onOpenChapterOrder(new ChapterOrderWorkbenchRoute(this.manga?.title ?? '', catalog,
        (): ReaderChapterOrderCatalog | undefined => this.currentChapterOrderCatalog(),
        (): void => { this.chapterOrderRevision++ }, this.manga === undefined ? undefined : {
          uri: this.visibleCoverUrl(this.manga),
          ownerId: this.currentComicId(),
          sourceId: this.manga.sourceId ?? '',
          sourceImageId: this.manga.sourceImageId ?? this.manga.id,
          sourceMangaUrl: this.manga.url ?? '',
          sourceKind: this.libraryStore?.getComicSummary(this.currentComicId())?.sourceKind,
          remoteServerId: this.libraryStore?.getComicSummary(this.currentComicId())?.remoteServerId ?? '',
        }))
      return
    }
    if (this.chrome.suwayomi && this.serverAction(action, this.chrome.suwayomi)) return
    if (action === MangaDetailTitleAction.SELECT_CHAPTERS && this.chrome.hasDisplayedChapters) {
      this.chapterPresentation.setSelectionMode(true, this.getUIContext())
      return
    }
    if (action === MangaDetailTitleAction.SELECT_ALL_CHAPTERS) {
      this.chrome.toggleFilteredChapterSelection()
      return
    }
    if (action === MangaDetailTitleAction.DOWNLOAD_SELECTED_CHAPTERS) {
      this.downloadSelectedChapters()
      return
    }
    if (action === MangaDetailTitleAction.MARK_SELECTED_CHAPTERS_READ ||
      action === MangaDetailTitleAction.MARK_SELECTED_CHAPTERS_UNREAD) {
      this.markSelectedChaptersRead(action === MangaDetailTitleAction.MARK_SELECTED_CHAPTERS_READ)
      return
    }
    if (action === MangaDetailTitleAction.DOWNLOAD_INCOMPLETE || action === MangaDetailTitleAction.RETRY_FAILED_DOWNLOADS) {
      const mode = action === MangaDetailTitleAction.DOWNLOAD_INCOMPLETE
        ? ChapterBatchDownloadMode.NOT_DOWNLOADED : ChapterBatchDownloadMode.FAILED_ONLY
      this.confirmDownloadFilteredChapters(this.chrome.displayedChapters.map(
        (chapter: MangaChapterItem): string => chapter.id), mode)
      return
    }
    if (action === MangaDetailTitleAction.SHARE_LINK && this.chrome.webActionsAvailable) {
      void this.shareMangaLink()
      return
    }
    if (action === MangaDetailTitleAction.EDIT_NOTES && this.chrome.personalDataAvailable) {
      this.notesDraft = this.personalNotes
      this.notesEditorShown = true
      return
    }
    if (action === MangaDetailTitleAction.EDIT_UPDATE_POLICY && this.chrome.updatePolicyAvailable) {
      void this.showUpdatePolicy()
      return
    }
    if (action === MangaDetailTitleAction.SEARCH_COVER && this.chrome.coverActionsAvailable) {
      const current = this.libraryStore?.getComic(this.currentComicId())
      if (current === undefined || this.personalizationBusy) return
      const target = copyComicShell(current)
      RouterHelper.openSearch({
        query: target.title, sourceFilter: 'source', coverTarget: target,
        applyCover: (uri: string): boolean => {
          const latest = this.libraryStore?.getComic(target.id)
          if (latest === undefined || this.currentComicId() !== target.id || latest.coverUri !== target.coverUri ||
            latest.customCoverUri !== target.customCoverUri || latest.enhancedCoverUri !== target.enhancedCoverUri) return false
          return this.commitPersonalization(undefined, uri, false, target)
        },
      })
      return
    }
    if (action === MangaDetailTitleAction.CHANGE_COVER && this.chrome.coverActionsAvailable) {
      void this.changeCover()
      return
    }
    if (action === MangaDetailTitleAction.ENHANCE_COVER && this.chrome.coverEnhancementAvailable) {
      this.openCoverEnhancement()
      return
    }
    if (action === MangaDetailTitleAction.RESTORE_COVER && this.chrome.customCoverAvailable) {
      this.commitPersonalization(undefined, undefined, true)
      return
    }
    if (action === MangaDetailTitleAction.MIGRATE) {
      const comic = this.libraryStore?.getComic(this.currentComicId())
      if (canMigrateLibraryComic(comic) && comic !== undefined) this.onMigrationRequested(comic.id)
      return
    }
    // Recovery is route-owned and must remain available even before any manga loaded.
    if (action === MangaDetailTitleAction.RELOAD_SOURCE) {
      if (this.canReloadSourceDetail()) {
        void this.refreshMangaDetail()
      }
      return
    }
    if (!this.shouldRenderDetailActions()) {
      return
    }
    if (action === MangaDetailTitleAction.OPEN_RELATED) {
      RouterHelper.pushSourceRelated(this.manga?.relatedManga ?? [])
      return
    }
    if (action === MangaDetailTitleAction.OPEN_WEBVIEW || action === MangaDetailTitleAction.OPEN_BROWSER) {
      const url = this.mangaWebUrl()
      if (url === undefined) return
      if (action === MangaDetailTitleAction.OPEN_WEBVIEW) {
        const work = this.chrome.suwayomi
        RouterHelper.pushMangaWeb({ url, title: this.manga?.title ?? '', sourceId: work ? undefined : this.manga?.sourceId,
          allowPageLink: work ? (page: string): boolean => work.publicPage(page) !== undefined : undefined })
      } else {
        this.openMangaExternalLink(url)
      }
      return
    }
    if (action === MangaDetailTitleAction.EXPORT_ORIGINAL || action === MangaDetailTitleAction.SHARE_ORIGINAL) {
      void this.exportOriginal(action === MangaDetailTitleAction.SHARE_ORIGINAL)
      return
    }
    if (action === MangaDetailTitleAction.RELINK_ORIGINAL) {
      void this.relinkArchive()
      return
    }
    if (action === MangaDetailTitleAction.CHECK_LOCAL_LIBRARY_REFRESH && this.canCheckLocalLibraryRefresh()) {
      void this.checkLocalLibraryRefreshNow()
      return
    }
    if (action === MangaDetailTitleAction.EDIT_LOCAL_METADATA && this.canEditLocalMetadata()) {
      this.openLocalMetadataEditor()
    }
  }

  private openMangaExternalLink(url: string): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    void context.startAbility({ action: 'ohos.want.action.viewData', uri: url }).catch(() => {
      this.getUIContext().getPromptAction().openToast(komaToastOptions({ message: s('manga_detail_open_browser_failed') }))
    })
  }

  private downloadQueue(): OfflineDownloadQueueStore {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    return new OfflineDownloadQueueStore(komaContentStorageBase(context), komaRuntimeStorageKey(context))
  }

  private scheduleDownloadRefresh(): void {
    if (!this.chrome.visible || (this.chapters.length === 0 && !this.chrome.suwayomi?.comic) ||
      this.downloadRefreshTimer >= 0) return
    this.downloadRefreshTimer = setTimeout(() => {
      this.downloadRefreshTimer = -1
      if (this.chrome.visible) this.applyChapterStatesToCurrent()
    }, DETAIL_DOWNLOAD_REFRESH_DELAY_MS)
  }

  private appliedReadingStateRevision: number = -1

  @Monitor('readerProgressRevision', 'chrome.visible')
  private onReadingStateRevision(): void {
    if (!this.chrome.visible || this.appliedReadingStateRevision === this.readerProgressRevision) return
    this.appliedReadingStateRevision = this.readerProgressRevision
    if (!this.refreshLocalEpubChapterProjection()) this.applyChapterStatesToCurrent()
  }

  /** An EPUB may have been upgraded while this detail route was covered by
   * Reader. Refresh only when its stored chapter catalog actually changed. */
  private refreshLocalEpubChapterProjection(): boolean {
    const comic = this.libraryStore?.getComicSummary(this.currentComicId())
    if (comic?.sourceKind !== ComicSourceKind.LOCAL_ARCHIVE || comic.localImportOrigin?.epubOrderRevision !== 1) return false
    const current = UIUtils.getTarget(this.chapters)
    const chapters = this.detailChapterItems(comic, current)
    if (chapters === current) return false
    this.manga = mangaDetailFromComic(comic, this.sourceRegistry)
    this.chapters = this.decorateChapterStates(chapters)
    return true
  }

  private decorateChapterStates(chapters: MangaChapterItem[], downloadSnapshot?: OfflineDownloadQueueSnapshot): MangaChapterItem[] {
    if (chapters.length === 0) return chapters
    const comicId = this.currentComicId()
    hiTraceMeter.startTrace('KomaDetailChapterFlags', 0)
    const chapterFlags = this.readerSessionStore.chapterDisplayFlags(comicId)
    hiTraceMeter.finishTrace('KomaDetailChapterFlags', 0)
    const summaries = new Map<string, OfflineDownloadQueueEntry>()
    let wait: OfflineDownloadWaitReason | undefined
    let downloadRuntimeKey: string = ''
    const comic = this.libraryStore?.getComicSummary(comicId)
    const localOffline = comic !== undefined && chapterPagesAreLocalOffline(comic.sourceKind)
    if (!localOffline) {
      hiTraceMeter.startTrace('KomaDetailQueueSnapshot', 0)
      try {
        const queue = this.downloadQueue()
        downloadRuntimeKey = queue.runtimeKey()
        const snapshot = downloadSnapshot ?? queue.loadComicSnapshot(comicId)
        if (this.chrome.suwayomi?.comicId === comicId) this.serverDownloadSnapshot = snapshot
        wait = downloadBlockedReason(snapshot.preferences)
        snapshot.entries.forEach((entry: OfflineDownloadQueueEntry) => {
          summaries.set(entry.chapterId, entry)
        })
      } catch (error) {
        DiagnosticLogger.exception('manga_detail_page', 'download_snapshot_failed', error as Error)
      } finally {
        hiTraceMeter.finishTrace('KomaDetailQueueSnapshot', 0)
      }
    }
    // A queue notification can belong to another book. Only allocate a
    // replacement after an actual change and keep every untouched row.
    let updated: MangaChapterItem[] | undefined = undefined
    for (let index = 0; index < chapters.length; index++) {
      const chapter = chapters[index]
      const reading = chapterFlags(chapter.id)
      const isRead = reading?.isRead === true
      const isBookmarked = reading?.bookmarked === true
      const summary = summaries.get(chapter.id)
      // The queue and local archive state are authoritative, including after deletion.
      const locallyAvailable = localOffline && (chapter.pageCount ?? 0) > 0
      const isDownloaded = locallyAvailable || summary?.status === OfflineDownloadStatus.DOWNLOADED
      let downloadStatus: MangaChapterDownloadStatus | undefined = locallyAvailable ? 'downloaded' : undefined
      let downloadProgress: string | undefined
      if (summary !== undefined) {
        downloadStatus = summary.status
        if (summary.canceling) downloadStatus = 'canceling'
        else if (isOfflineDownloadTaskPending(summary)) {
          if (summary.pausedByUser || wait === 'paused') downloadStatus = 'paused'
          else if (wait === 'offline') downloadStatus = 'waiting_network'
          else if (wait === 'wifi_only') downloadStatus = 'waiting_wifi'
          else if (summary.status !== OfflineDownloadStatus.DOWNLOADING) downloadStatus = 'queued'
        }
        if (summary.pageCount > 0 && (summary.status === OfflineDownloadStatus.DOWNLOADING ||
          summary.status === OfflineDownloadStatus.PARTIAL)) {
          const downloaded = OfflineDownloadRuntime.pageProgress(downloadRuntimeKey, comicId, chapter.id)
            ?? summary.downloadedPageCount
          downloadProgress = this.formatString('downloads_page_progress', [downloaded, summary.pageCount])
        }
      }
      // An unfetched server chapter can have an unknown total. A complete
      // local download already knows it without another network request.
      const pageCount = (comic?.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE || this.chrome.suwayomi) &&
        !chapter.pageCount && isDownloaded && summary && summary.pageCount > 0
        ? summary.pageCount : chapter.pageCount
      if (chapter.pageCount === pageCount && chapter.isRead === isRead && (chapter.isBookmarked === true) === isBookmarked &&
        chapter.isDownloaded === isDownloaded && chapter.downloadStatus === downloadStatus &&
        chapter.downloadProgress === downloadProgress) continue
      if (updated === undefined) updated = chapters.slice()
      updated[index] = {
        id: chapter.id,
        title: chapter.title,
        chapterNumber: chapter.chapterNumber,
        volumeNumber: chapter.volumeNumber,
        readingOrder: chapter.readingOrder,
        readingGroup: chapter.readingGroup,
        readingVariantGroup: chapter.readingVariantGroup,
        readingVariantSequence: chapter.readingVariantSequence,
        continuationEligible: chapter.continuationEligible,
        localReadingIndex: chapter.localReadingIndex,
        scanlator: chapter.scanlator,
        language: chapter.language,
        dateUpload: chapter.dateUpload,
        pageCount,
        isRead,
        isBookmarked,
        isDownloaded,
        downloadStatus,
        downloadProgress,
      }
    }
    return updated ?? chapters
  }

  @Monitor('libraryRevision')
  private serverShelfChanged(): void {
    if (this.chrome.visible && this.chrome.suwayomi?.comic) this.applyChapterStatesToCurrent()
  }

  private applyChapterStatesToCurrent(): boolean {
    const work = this.chrome.suwayomi
    let fresh = true
    let snapshot: OfflineDownloadQueueSnapshot | undefined = undefined
    if (work?.comic) {
      try {
        snapshot = this.downloadQueue().loadComicSnapshot(work.comicId)
        // The last removal produces no rows to decorate. Record that empty
        // snapshot before a delayed queue notification can fall back to it.
        this.serverDownloadSnapshot = snapshot
      } catch (error) {
        // Absence of queue evidence is not a successful deletion.
        DiagnosticLogger.exception('manga_detail_page', 'download_snapshot_failed', error as Error)
        snapshot = this.serverDownloadSnapshot
        if (!snapshot) return false
        fresh = false
      }
      const changed = work.projectDownloads(snapshot.entries, () => this.libraryStore?.getComic(work.comicId))
      if (changed) {
        this.showServerDetail(changed, snapshot)
        return fresh
      }
    }
    const previous = UIUtils.getTarget(this.chapters)
    const chapters = this.decorateChapterStates(previous, snapshot)
    if (chapters !== previous) this.chapters = chapters
    return fresh
  }

  private showServerDetail(comic: Comic, snapshot?: OfflineDownloadQueueSnapshot): void {
    this.activeLibraryComicId = comic.id
    this.isInLibrary = this.libraryStore?.getComicSummary(comic.id) !== undefined
    const manga = mangaDetailFromComic(comic, this.sourceRegistry)
    manga.isInLibrary = this.isInLibrary
    this.manga = manga
    this.chapters = this.decorateChapterStates(comic.chapters.map((chapter: Chapter): MangaChapterItem =>
      mangaChapterItemFromComicChapter(chapter, comic.sourceKind)), snapshot)
    this.sourceDetailDataResolved = true
    this.sourceDetailContentState = SourceDetailContentState.LOCAL
  }

  // Native details seed the first frame before the destination becomes visible.
  // Prefer the phone's catalogue, including retained offline chapters. An unshelved
  // work can use only a snapshot owned by its current authenticated server session.
  private seedServerDetail(): boolean {
    const id = this.params.mangaId
    if (!id || this.params.sourceId) return false
    const route = this.params.suwayomi
    const saved = this.libraryStore?.getComicSummary(id)
    if (!route && saved?.sourceKind !== ComicSourceKind.SUWAYOMI_REMOTE) return false
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      const work = new SuwayomiWork(context, route?.expectedServerId ?? saved?.remoteServerId ?? '', id)
      this.serverDownloadSnapshot = undefined
      this.chrome.suwayomi = work
      this.serverCatalogFilters = serverFilters(work.server)
      this.serverFiltersReady = this.serverCatalogFilters.prepare(context).catch((): void => {
        DiagnosticLogger.warn('manga_detail_page', 'server_filters', 'catalog visibility unavailable')
      })
      if (!saved) {
        try {
          const entries = this.downloadQueue().loadComicSnapshot(id).entries
          work.comic = suwayomiDownloadedComic(id, entries.filter((row: OfflineDownloadQueueEntry): boolean =>
            row.status === OfflineDownloadStatus.DOWNLOADED))
        } catch (error) {
          DiagnosticLogger.exception('manga_detail_page', 'download_snapshot_failed', error as Error)
        }
      }
      const initial = work.preview(() => this.libraryStore?.getComic(id), () => this.phoneChapters(id)) ?? work.comic
      if (initial) {
        this.showServerDetail(initial)
      } else if (saved) {
        // The shelf keeps personal rows even after a confirmed empty check.
        // Project its chapter summaries before the very first offline frame.
        const stored = copyComicShell(saved)
        stored.chapters = this.libraryStore?.listComicChapterSummaries(saved) ?? saved.chapters
        stored.chapterCatalogDeferred = undefined
        this.showServerDetail(work.fromShelf(stored, () => this.phoneChapters(id)))
      }
      if (!this.manga) {
        const card = route?.initialCard?.()
        if (card?.id === id && card.remoteServerId === work.server) {
          const header = mangaDetailFromComic(card, this.sourceRegistry)
          header.isInLibrary = false
          this.manga = header
          this.sourceDetailDataResolved = false
        }
        this.sourceDetailContentState = SourceDetailContentState.LOADING
      }
    } catch (_error) {
      if (saved) this.loadLocalOrMissingManga(id)
      this.feedbackText = s('suwayomi_change_failed')
      if (!saved) this.sourceDetailContentState = SourceDetailContentState.ERROR
    }
    return true
  }

  private phoneChapters(id: string): Set<string> | undefined {
    try {
      const entries = this.downloadQueue().loadComicSnapshot(id).entries
      return SuwayomiWork.completedChapters(entries)
    } catch (_error) {
      if (this.currentComicId() !== id) return undefined
      return new Set(this.chapters.filter((row: MangaChapterItem): boolean =>
        row.isDownloaded === true).map((row: MangaChapterItem): string => row.id))
    }
  }

  // A saved chapter list can coexist with a missing server source. Start a
  // read-only match after the detail is drawn, even for a non-empty list.
  private prepareServerInstall(work: SuwayomiWork): void {
    const client = RemoteServerStore.currentSuwayomiSession(work.server)
    const source = unavailableSuwayomiSource(work.manga)
    if (!source || !client) {
      this.serverInstall = undefined
      this.serverInstallLabel = ''
      return
    }
    if (this.serverInstallBusy && this.serverInstall?.sourceId === source && this.serverInstall.client === client) return
    const repair = new SuwayomiSourceInstall(client, work.id, source)
    this.serverInstall = repair
    this.serverInstallLabel = 'source_pkg_loading'
    void repair.prepare().then(async (offer): Promise<void> => {
      if (offer?.item.contentWarning === 'NSFW') await this.serverFiltersReady
      if (repair !== this.serverInstall || this.chrome.suwayomi !== work ||
        RemoteServerStore.currentSuwayomiSession(work.server) !== client) return
      this.serverInstallLabel = offer && this.serverCatalogFilters?.canOpenCatalog(offer.item.contentWarning) ?
        'suwayomi_install_extension' : 'suwayomi_extensions'
    })
  }

  private async installServerSource(thenRead?: () => void): Promise<void> {
    const repair = this.serverInstall
    const work = this.chrome.suwayomi
    if (!repair || !work || this.serverInstallBusy) return
    const visit = this.serverActionRevision
    const sameWork = (): boolean => this.chrome.visible && this.detailForeground.active && this.chrome.suwayomi === work &&
      RemoteServerStore.currentSuwayomiSession(work.server) === repair.client
    const current = (): boolean => visit === this.serverActionRevision && sameWork() && this.serverInstall === repair
    if (!current()) return
    this.serverInstallBusy = true
    try {
      // An explicit manager button must always go there. A reading gesture
      // can instead recheck an earlier offline match and resume this chapter.
      const manage = !thenRead && this.serverInstallLabel === 'suwayomi_extensions'
      const result = manage ? 'manage' : await requestSuwayomiInstall(this.getUIContext(), repair, current,
        (stage): void => {
          this.serverInstallLabel = stage === 'matched' ? 'suwayomi_install_extension' : 'source_pkg_installing'
        })
      if (!current()) return
      const resume = (): void => {
        if (sameWork() && work.manga?.source?.id === repair.sourceId) thenRead?.()
      }
      if (result === 'manage') {
        this.serverInstallLabel = 'suwayomi_extensions'
        this.afterServerManager = thenRead ? resume : undefined
        this.onOpenSuwayomi({ screen: 'extensions', title: s('suwayomi_extensions'), available: true,
          expectedServerId: work.server })
      } else if (result === 'ready') {
        // A pull begun before installation may still be applying the saved
        // catalogue. Wait for it before asking for the live source again.
        if (this.serverLoadTask) await this.serverLoadTask
        if (visit !== this.serverActionRevision || !sameWork()) return
        await this.loadServerWork(work, false)
        if (visit === this.serverActionRevision) resume()
      }
    } finally {
      if (visit === this.serverActionRevision) {
        this.serverInstallBusy = false
        if (this.serverInstallLabel === 'source_pkg_installing') this.serverInstallLabel = 'suwayomi_install_extension'
      }
    }
  }

  private openServerChapter(work: SuwayomiWork, id: string, intent: ReaderChapterOpenIntent, fromButton: boolean, bookmark?: PageBookmark): void {
    const row = this.chapters.find((chapter: MangaChapterItem): boolean => chapter.id === id)
    const open = (): void => {
      if (!this.chapters.some((chapter: MangaChapterItem): boolean => chapter.id === id)) {
        this.showToast(s('suwayomi_missing_chapter'))
        return
      }
      this.onOpenReader(work.comicId, id, intent, fromButton, bookmark)
    }
    // Let the reader validate existing pages first, including paused or
    // network-blocked partial copies. Some server versions can also serve
    // their downloads without the extension. An actual miss is handled there.
    if (this.serverInstall && row && !row.isDownloaded && !work.downloaded?.get(id)) {
      const local = this.serverDownloadSnapshot?.entries.find((entry: OfflineDownloadQueueEntry): boolean =>
        entry.chapterId === id)
      if (local?.status !== OfflineDownloadStatus.PARTIAL && !local?.downloadedPageCount) {
        void this.installServerSource(open)
        return
      }
    }
    open()
  }

  private loadServerWork(work: SuwayomiWork, refresh: boolean): Promise<void> {
    if (this.serverLoadTask) return this.serverLoadTask
    const task = this.readServerWork(work, refresh).finally((): void => {
      if (this.serverLoadTask === task) this.serverLoadTask = undefined
    })
    this.serverLoadTask = task
    return task
  }

  private async readServerWork(work: SuwayomiWork, refresh: boolean): Promise<void> {
    if (!this.sourceDetailDataResolved) this.sourceDetailContentState = SourceDetailContentState.LOADING
    try {
      const comic = await work.load(refresh, () => this.libraryStore?.getComic(work.comicId),
        () => this.phoneChapters(work.comicId))
      if (!comic || this.chrome.suwayomi !== work) return
      if (work.manga) this.params.suwayomi?.onMangaChanged?.(work.manga)
      this.showServerDetail(comic)
      // A Web turn can change the local shelf's resume card without the
      // reader ever opening. Publish it only after successful reconciliation.
      if (work.readingChanged) this.onReadingStateChanged(work.comicId)
      this.prepareServerInstall(work)
      const warning = this.serverInstall ? s('suwayomi_source_absent') :
        work.sourceFailure ? privateLibraryFailureMessage(work.sourceFailure, 'Suwayomi') : ''
      this.feedbackText = [warning, work.pending ? s('suwayomi_sync_pending') : ''].filter((text: string): boolean =>
        text.length > 0).join('\n')
      if (work.sourceFailure && !this.chapters.length) this.sourceDetailContentState = SourceDetailContentState.ERROR
      this.syncTitleActions()
      // History targets may have been dismissed while the NAS was loading.
      const resume = this.params.suwayomi?.resumeChapterId
      if (resume && !this.triedServerResume && this.chrome.visible) {
        this.triedServerResume = true
        const id = this.progressChapterId() ?? resume
        if (this.chapters.some((row: MangaChapterItem): boolean => row.id === id)) {
          this.openServerChapter(work, id, 'resume', false)
        } else this.showToast(s('suwayomi_missing_chapter'))
      }
    } catch (error) {
      if (this.chrome.suwayomi !== work) return
      this.serverInstall = undefined
      this.serverInstallLabel = ''
      this.feedbackText = privateLibraryFailureMessage(error as Error, 'Suwayomi')
      // A saved phone catalogue (especially a downloaded chapter) is still
      // useful when the server is offline or a login needs repair.
      if (!this.sourceDetailDataResolved) this.sourceDetailContentState = SourceDetailContentState.ERROR
      this.syncTitleActions()
      const resume = this.params.suwayomi?.resumeChapterId
      if (resume && !this.triedServerResume && this.chrome.visible &&
        this.chapters.some((row: MangaChapterItem): boolean => row.id === resume && row.isDownloaded === true)) {
        this.triedServerResume = true
        this.onOpenReader(work.comicId, resume, 'resume', false)
      }
    }
  }

  private confirmServerChange(title: string, message: string, action: () => void, destructive: boolean = true): void {
    this.getUIContext().showAlertDialog(komaAlertOptions({ title, message, autoCancel: true,
      primaryButton: { value: s('common_cancel'), action: () => {} },
      secondaryButton: { value: s('common_confirm'), fontColor: destructive ? ThemeConstants.DANGER : ThemeConstants.BRAND_PRIMARY,
        action: (): void => { if (this.chrome.visible) action() } } }))
  }

  // The title menu and cloud picker share the same server-only confirmation.
  // Dismissing it must leave pending checks untouched. Never commit them as
  // part of removal or apply the confirmation to a subsequently opened sheet.
  private requestServerRemoval(work: SuwayomiWork | undefined, fromPicker: boolean): void {
    if (!work || !work.manga?.inLibrary || work.busy || this.chrome.suwayomi !== work) return
    const request = this.categoryRequest
    const target = work.manga.source?.name ? work.manga.title + ' · ' + work.manga.source.name : work.manga.title
    this.confirmServerChange(s('suwayomi_remove_library'), target, (): void => {
      if (this.chrome.suwayomi !== work || this.categoryRequest !== request ||
        (fromPicker && (!this.favoriteCategoryPickerShown || this.serverCategoryWork !== work))) return
      void this.changeServerLibrary(work, false)
    })
  }

  private async changeServerLibrary(work: SuwayomiWork, add: boolean): Promise<void> {
    try {
      const result = await work.setLibrary(add)
      if (!result || this.chrome.suwayomi !== work) return
      this.params.suwayomi?.onMangaChanged?.(result)
      if (!add && this.serverCategoryWork === work) this.favoriteCategoryPickerShown = false
      if (this.chrome.visible) this.showToast(s(add ? 'suwayomi_added' : 'suwayomi_detached'))
    } catch (error) {
      // The client already attempted a targeted read. Keep the sheet and
      // unsaved checks when neither response confirmed the requested state.
      if (this.chrome.suwayomi !== work || !this.chrome.visible) return
      if ((error as Error).message === 'favorite_not_changed') {
        this.reconcileServerChoices(work)
        this.showToast(s(add ? 'suwayomi_add_failed' : 'suwayomi_remove_failed'))
      } else this.showToast(s('suwayomi_favorite_unconfirmed'))
    }
  }

  private serverDownloadGuard(work: SuwayomiWork, selection?: Set<string>): () => boolean {
    const route = this.serverActionRevision
    return (): boolean => this.chrome.visible && this.chrome.suwayomi === work &&
      route === this.serverActionRevision && (selection ? this.chapterPresentation.selectionMode &&
      selection === UIUtils.getTarget(this.chapterPresentation.selectedChapterIds) : !this.chapterPresentation.selectionMode)
  }

  private serverDownloadResult(work: SuwayomiWork, keys: string[]): void {
    // A paused or failed chapter is still in the server queue. Offer its
    // existing controls instead of reporting a missing search result.
    if (work.hasQueued(keys)) {
      this.getUIContext().showAlertDialog(komaAlertOptions({
        title: s('suwayomi_server_download'), message: s('suwayomi_in_queue'), autoCancel: true,
        primaryButton: { value: s('common_cancel'), action: () => {} },
        secondaryButton: { value: s('suwayomi_manage_downloads'), action: (): void => {
          if (this.chrome.visible && work === this.chrome.suwayomi) {
            this.serverAction(MangaDetailTitleAction.SERVER_QUEUE, work)
          }
        } },
      }))
    } else this.showToast(s('suwayomi_no_pending_downloads'))
  }

  private async changeServerDownloads(work: SuwayomiWork, keys: string[], remove: boolean,
    selection?: Set<string>, unreadOnly: boolean = false): Promise<void> {
    const current = this.serverDownloadGuard(work, selection)
    if (!current() || work.busy) return
    try {
      const changed = await work.download(keys, remove, unreadOnly)
      if (!current()) return
      if (!changed) {
        if (remove) this.showToast(s(keys.length === 1 && work.downloaded?.get(keys[0]) === false ?
          'suwayomi_download_absent' : 'manga_detail_no_matching_chapters'))
        else this.serverDownloadResult(work, keys)
        return
      }
      if (remove) this.showToast(s('suwayomi_download_deleted'))
      else {
        if (selection) this.chapterPresentation.setSelectionMode(false, this.getUIContext())
        this.serverAction(MangaDetailTitleAction.SERVER_QUEUE, work)
      }
    } catch (error) {
      if (!current()) return
      if (remove && (error as Error).message === 'download_unconfirmed') {
        // If the receipt and single-chapter lookup were lost, a fresh
        // complete catalogue can still confirm the removal without a write.
        const before = work.downloaded
        await this.loadServerWork(work, false)
        if (!current()) return
        const present = before !== work.downloaded ? work.downloaded?.get(keys[0]) : undefined
        this.showToast(s(present === undefined ? 'suwayomi_change_failed' :
          present ? 'suwayomi_download_not_removed' : 'suwayomi_download_deleted'))
      } else {
        this.showToast(suwayomiDownloadFailureMessage(error as Error))
        await this.loadServerWork(work, false)
      }
    }
  }

  private requestServerDownload(key: string, remove: boolean): void {
    const work = this.chrome.suwayomi
    if (!work || work.busy) return
    if (remove) {
      const chapter = this.chapters.find((item: MangaChapterItem): boolean => item.id === key)
      if (chapter) this.confirmServerChange(s('suwayomi_delete_download'), chapter.title, (): void => {
        void this.changeServerDownloads(work, [key], true)
      })
    } else void this.changeServerDownloads(work, [key], false)
  }

  private serverAction(action: MangaDetailTitleAction, work: SuwayomiWork): boolean {
    if (action === MangaDetailTitleAction.MIGRATE) {
      if (work.canMigrate) this.onMigrationRequested(work.comicId)
    } else if (action === MangaDetailTitleAction.SERVER_LIBRARY) {
      if (!work.manga || work.busy) return true
      if (work.manga.inLibrary) this.requestServerRemoval(work, false)
      else void this.changeServerLibrary(work, true)
    } else if (action === MangaDetailTitleAction.SERVER_CATEGORIES) {
      void this.openServerCategories(work)
    } else if (action === MangaDetailTitleAction.SERVER_QUEUE) {
      this.onOpenSuwayomi({ screen: 'downloads', title: s('suwayomi_downloads'), expectedServerId: work.server })
    } else if (action === MangaDetailTitleAction.SERVER_DOWNLOAD_SELECTED) {
      void this.confirmSelectedServerDownloads(work)
    } else return false
    return true
  }

  private async confirmSelectedServerDownloads(work: SuwayomiWork): Promise<void> {
    if (!this.chapterPresentation.selectionMode) return
    await this.confirmServerDownloads(work, this.selectedChapterIds(), UIUtils.getTarget(this.chapterPresentation.selectedChapterIds))
  }

  private async confirmServerDownloads(work: SuwayomiWork, candidates: string[], selection?: Set<string>,
    unreadOnly: boolean = false, limit?: number): Promise<void> {
    if (work.busy || !candidates.length) return
    // Every selection change replaces the Set, including exit and re-entry
    // with the same IDs. A reply belongs to the originating set only.
    const current = this.serverDownloadGuard(work, selection)
    try {
      const available = await work.previewDownloads(candidates, unreadOnly)
      if (!current()) return
      // Limit after checking the server queue and downloads, independently
      // of files and queued jobs on the phone.
      const keys = limit === undefined ? available : this.nextUnreadChapterIds(new Set(available), limit)
      if (!keys.length) {
        this.serverDownloadResult(work, candidates)
        return
      }
      const subset = selection && candidates.length > keys.length
      const chapter = keys.length === 1 ? work.comic?.chapters.find((c: Chapter): boolean => c.id === keys[0]) : undefined
      const title = (work.manga?.title ?? '') + (chapter?.title ? ' · ' + chapter.title : '')
      const count = subset ? this.formatString('suwayomi_download_subset', [candidates.length, keys.length]) :
        this.formatString('manga_detail_chapter_count', [keys.length])
      this.confirmServerChange(s('suwayomi_server_download'), title + (subset ? '\n' : ' · ') + count, (): void => {
        if (current()) void this.changeServerDownloads(work, keys, false, selection, unreadOnly)
      }, false)
    } catch (error) {
      if (current()) this.showToast(privateLibraryFailureMessage(error as Error, 'Suwayomi'))
    }
  }

  private async loadMangaDetail(): Promise<void> {
    const mangaId = this.params.mangaId
    const sourceId = this.params.sourceId
    if (sourceId !== undefined && sourceId.trim().length > 0 &&
      mangaId !== undefined && mangaId.trim().length > 0) {
      try {
        await sourceMangaDetailSnapshotPersistence.hydrate(this.getUIContext().getHostContext() as common.UIAbilityContext)
      } catch (error) {
        DiagnosticLogger.warn('source_detail_cache', 'hydrate_failed', String(error))
      }
      if (this.params.sourceId?.trim() !== sourceId.trim() || this.params.mangaId?.trim() !== mangaId.trim()) return
      // Hydration can add a history-only catalog on a cold start. Reuse the
      // initial shelf projection if no snapshot or changed work was found.
      if (!this.sourceChaptersResolved) this.seedSourceDetailFromInitialRouteManga(true)
      this.initialSourceComic = undefined
      await this.loadSourceMangaDetail(sourceId, mangaId)
      return
    }
    if (this.chrome.suwayomi || this.seedServerDetail()) {
      const work = this.chrome.suwayomi
      if (work) await this.loadServerWork(work, false)
      return
    }
    this.loadLocalOrMissingManga(mangaId)
    if (mangaId !== undefined) void this.refreshLocalArchiveCover(mangaId)
  }

  private async refreshLocalArchiveCover(comicId: string): Promise<void> {
    const library = this.libraryStore
    const persistence = this.libraryPersistenceService
    const summary = library?.getComicSummary(comicId)
    if (summary?.sourceKind === ComicSourceKind.LOCAL_ARCHIVE && !isLinkedArchive(summary) &&
      !isEpubArchivePath(summary.sourcePath) && !isPdfArchivePath(summary.sourcePath)) return
    const comic = library?.getComic(comicId)
    if (comic === undefined || library === undefined || persistence === undefined ||
      (comic.sourceKind !== ComicSourceKind.LOCAL_ARCHIVE && comic.sourceKind !== ComicSourceKind.LOCAL_FOLDER)) return
    const folder = comic.sourceKind === ComicSourceKind.LOCAL_FOLDER
    const coverChapter = folder ? localFolderArchiveCoverChapter(comic) : undefined
    if (folder && coverChapter === undefined) return
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    const restoreRevision = BackupRestoreActivity.revision()
    try {
      const cover = isLinkedArchive(comic) ? await repairLinkedCover(comic, context.filesDir, context.cacheDir) :
        coverChapter !== undefined ?
        await repairLocalFolderArchiveCover(comic, coverChapter, context.filesDir, context.cacheDir) :
        (isPdfArchivePath(comic.sourcePath) ? await repairLocalPdfCover(comic) : await repairLocalEpubCover(comic))
      if (cover === undefined) return
      await BackupRestoreActivity.runWrite(async (): Promise<void> => {
        const latest = library.getComic(comicId)
        if (latest === undefined || BackupRestoreActivity.revision() !== restoreRevision ||
          latest.sourceKind !== comic.sourceKind || latest.sourcePath !== comic.sourcePath ||
          latest.chapters[0]?.sourcePath !== comic.chapters[0]?.sourcePath ||
          latest.chapters[0]?.pages[0]?.uri !== comic.chapters[0]?.pages[0]?.uri ||
          latest.localMetadata?.coverOverridePath !== comic.localMetadata?.coverOverridePath) return
        if (folder && localFolderArchiveCoverChapter(latest)?.sourcePath !== coverChapter?.sourcePath) return
        const previousCover = comic.customCoverUri ? comic.sourceCoverUri : comic.coverUri
        const latestCover = latest.customCoverUri ? latest.sourceCoverUri : latest.coverUri
        if (latestCover === cover || latestCover !== previousCover) return
        const next = copyComicShell(latest)
        assignComicSourceCover(next, cover)
        persistence.persistExistingWorks([next], false)
        library.upsertComic(next)
        this.onLibraryChanged()
      })
    } catch (_error) {
      DiagnosticLogger.warn('local_import', 'archive_cover_repair', '[LocalImport] archive_cover_repair_failed')
    }
  }

  private beginSourceDetailRequest(sourceId: string, mangaId: string): number {
    this.sourceChaptersResolved = false
    this.sourceDetailSettingsRevision = appSourceSettingsStore.revisionForSource(sourceId)
    this.sourceDetailRegistryEntry = undefined
    this.sourceDetailRequestEpoch = this.sourceDetailRequestEpoch + 1
    return this.sourceDetailRequestEpoch
  }

  private isCurrentSourceDetailRequest(requestEpoch: number, sourceId: string, mangaId: string): boolean {
    return this.sourceDetailRequestEpoch === requestEpoch &&
      appSourceSettingsStore.revisionForSource(sourceId) === this.sourceDetailSettingsRevision &&
      this.sourceRegistry.lookup(sourceId).entry === this.sourceDetailRegistryEntry &&
      this.params.sourceId?.trim() === sourceId.trim() &&
      this.params.mangaId?.trim() === mangaId.trim()
  }

  private loadLocalOrMissingManga(mangaId?: string): void {
    const stored = mangaId === undefined ? undefined : this.libraryStore?.getComicSummary(mangaId)
    const pending = stored === undefined && mangaId?.startsWith('mihon:') ?
      this.libraryStore?.readMihonImport(mangaId) : undefined
    const comic = stored ?? (pending === undefined ? undefined : mihonPlaceholder(pending))
    if (comic === undefined) {
      // The sentinel is only a definitive invalid/missing local route. It is never used as a source
      // request's initial or failure value.
      this.manga = missingMangaDetail(mangaId, this.params.sourceId)
      this.chapters = []
      this.isInLibrary = false
      this.sourceDetailDataResolved = false
      this.activeLibraryComicId = ''
      this.feedbackText = mangaId === undefined || mangaId.trim().length === 0 ? '' : s('manga_detail_load_local_failed')
      this.sourceDetailContentState = SourceDetailContentState.ERROR
      this.localRefreshText = ''
      return
    }
    this.activeLibraryComicId = comic.id
    this.manga = mangaDetailFromComic(comic, this.sourceRegistry)
    this.chapters = this.decorateChapterStates(this.detailChapterItems(comic))
    this.isInLibrary = stored !== undefined
    this.sourceDetailDataResolved = true
    this.sourceDetailContentState = SourceDetailContentState.LOCAL
    this.feedbackText = ''
    this.localRefreshText = ''
  }

  private canEditLocalMetadata(): boolean {
    const comic = this.libraryStore?.getComicSummary(this.currentComicId())
    return comic !== undefined &&
      (comic.sourceKind === ComicSourceKind.LOCAL_ARCHIVE || comic.sourceKind === ComicSourceKind.LOCAL_FOLDER)
  }

  private openLocalMetadataEditor(): void {
    if (this.closeLocalMetadataDialog !== undefined) return
    const comic = this.libraryStore?.getComic(this.currentComicId())
    if (comic === undefined) {
      this.showToast(s('manga_detail_local_metadata_unavailable'))
      return
    }
    const prompt = this.getUIContext().getPromptAction()
    let id = -1
    // Keep the draft in the Dialog and scope saving to the work that opened it.
    const close = (): void => {
      if (this.closeLocalMetadataDialog !== close) return
      this.closeLocalMetadataDialog = undefined
      if (id >= 0) prompt.closeCustomDialog(id)
    }
    this.closeLocalMetadataDialog = close
    void prompt.openCustomDialog(komaCustomDialogOptions({
      alignment: DialogAlignment.Center,
      autoCancel: true,
      builder: (): void => { this.LocalMetadataForm(comic, close) },
      onDidDisappear: (): void => {
        if (this.closeLocalMetadataDialog === close) this.closeLocalMetadataDialog = undefined
      },
    })).then((dialogId: number): void => {
      id = dialogId
      if (this.closeLocalMetadataDialog !== close) prompt.closeCustomDialog(id)
    }).catch((): void => {
      if (this.closeLocalMetadataDialog !== close) return
      this.closeLocalMetadataDialog = undefined
      this.showToast(s('manga_detail_local_metadata_unavailable'))
    })
  }

  private saveLocalMetadataOverride(comicId: string, metadata: LocalLibraryStoredMetadata): string {
    if (this.libraryStore === undefined || this.libraryPersistenceService === undefined ||
      this.currentComicId() !== comicId) return s('manga_detail_local_metadata_unavailable')

    try {
      const updated = updateLocalLibraryMetadataAndPersistLibraryStore(
        this.libraryStore,
        this.libraryPersistenceService,
        comicId,
        metadata,
      )
      if (updated === undefined) return s('manga_detail_local_metadata_unavailable')

      this.manga = mangaDetailFromComic(updated, this.sourceRegistry)
      this.chapters = this.decorateChapterStates(
        updated.chapters.map((chapter: Chapter): MangaChapterItem => mangaChapterItemFromComicChapter(chapter, updated.sourceKind))
      )
      this.onLibraryChanged()
      return ''
    } catch (_error) {
      DiagnosticLogger.warn('manga_detail_page', 'save_failed', '[LocalMetadata] step=save_failed failed=true reason=metadata_validation')
      return s('manga_detail_local_metadata_save_failed')
    }
  }

  private hasPendingMihonEdition(): boolean {
    const id = this.params.mihonImportId
    const record = id === undefined ? undefined : this.libraryStore?.getMihonImportWork(id)
    return record !== undefined && !record.targetComicId && record.linkedWork !== undefined
  }

  private async loadSourceMangaDetail(sourceId: string, mangaId: string, forceReload: boolean = false,
    automaticRecovery: boolean = false, retryStage: 'detail' | 'chapters' = 'detail'): Promise<void> {
    this.closeDetailWebChallenge()
    this.clearDetailWebChallenge(automaticRecovery)
    const retainedDetail = this.sourceDetailDataResolved ? this.manga : undefined
    const retainedChapters = retainedDetail === undefined ? [] : UIUtils.getTarget(this.chapters)
    const retainedChaptersResolved = this.sourceChaptersResolved
    const waitingForChapters = retainedDetail !== undefined && retainedChapters.length === 0 && !retainedChaptersResolved
    // Automatic revalidation must not interrupt a readable collected detail
    // with loading/error text. A synced shelf entry can have a title and
    // chapter count before it has any locally usable chapter rows.
    const backgroundRefresh = !forceReload && retainedDetail !== undefined && !waitingForChapters
    const retainedState = this.isDetailPending() ? SourceDetailContentState.READY : this.sourceDetailContentState
    const requestEpoch = this.beginSourceDetailRequest(sourceId, mangaId)
    if (retainedDetail === undefined) {
      this.sourceDetailContentState = SourceDetailContentState.LOADING
      this.sourceDetailDataResolved = false
      this.feedbackText = s('manga_detail_loading_source')
    } else {
      this.sourceDetailContentState = waitingForChapters ? SourceDetailContentState.LOADING : retainedState
      this.sourceChaptersResolved = retainedChaptersResolved
      this.feedbackText = waitingForChapters ? s('manga_detail_loading_chapters') : ''
    }
    try {
      const lookup = this.sourceRegistry.lookup(sourceId)
      if (!lookup.ok || lookup.entry === undefined) {
        throw new Error(lookup.reasonCode ?? 'source lookup failed')
      }
      this.sourceDetailRegistryEntry = lookup.entry
      this.missingSourceName = ''
      if (!sourceRuntimeEntryEnabled(lookup.entry)) {
        if (lookup.entry.packageManifestUnavailable === true) {
          throw new SourceRuntimeError({ ok: false, reasonCode: 'source_manifest_unavailable' })
        }
        throw new Error('source_disabled')
      }
      this.sourceDetailSettingsFingerprint = sourceSettingsFingerprint(appSourceSettingsStore.loadForSource(sourceId))
      const cached = forceReload ? undefined : sourceMangaDetailSnapshotCache.read(lookup.entry, sourceId, mangaId,
        this.sourceMangaRouteUrl(sourceId, mangaId), this.sourceDetailSettingsFingerprint)
      const isCurrent = (): boolean => this.isCurrentSourceDetailRequest(requestEpoch, sourceId, mangaId)
      const pendingMihonEdition = this.hasPendingMihonEdition()
      // A complete catalog already shown for this route needs no request on
      // entry. A synced list of IDs is insufficient unless every row exists
      // locally and it was resolved with the current source settings.
      if (!forceReload && retryStage === 'detail' && retainedDetail !== undefined && !waitingForChapters) {
        if (cached?.chaptersResolved === true || this.hasCompleteSavedSourceCatalog(sourceId, mangaId)) {
          this.sourceChaptersResolved = true
          if (pendingMihonEdition && cached?.chaptersResolved === true && cached.chapters.length > 0) {
            const committed = await this.onMihonCatalogReady(cached, this.sourceDetailSettingsFingerprint, isCurrent)
            if (isCurrent()) this.applySourceMangaDetail(requestEpoch, lookup.entry, sourceId, mangaId,
              cached.detail, cached.chapters, '', SourceDetailContentState.READY, false, cached.excludedChapterIds, committed)
          }
          return
        }
      }
      let detail: MangaDetail
      let chapters: MangaChapterItem[]
      // This value belongs only to the freshly loaded detail request. It must
      // never enter the persisted snapshot or an unrelated chapter recovery.
      let chapterContext: Record<string, Object> | undefined = undefined
      let excludedChapterIds: string[] = []
      const detailGuardId = this.detailChallengeHandle ?? newSourceRuntimeOperationGuardId()
      this.detailChallengeHandle = detailGuardId
      if (retryStage === 'chapters' && retainedDetail !== undefined) {
        detail = retainedDetail
        chapters = retainedChapters
      } else {
        const loaded = await this.runSourceMangaOperation(lookup.entry, 'get_manga', mangaId, detailGuardId,
          (): boolean => this.isCurrentSourceDetailRequest(requestEpoch, sourceId, mangaId))
        if (!this.isCurrentSourceDetailRequest(requestEpoch, sourceId, mangaId)) {
          return
        }
        detail = this.sourceDetailWithRouteIdentity(loaded.detail, sourceId, mangaId)
        chapterContext = loaded.chapterContext
        chapters = loaded.embeddedChapters.length > 0 ? loaded.embeddedChapters : retainedChapters
      }
      // The detail payload is already real data. Keep it visible while the
      // independent chapter request is pending instead of representing this
      // as an empty detail or a fabricated zero-chapter result.
      const detailApplied = retainedDetail !== undefined || this.applySourceMangaDetail(
        requestEpoch,
        lookup.entry,
        sourceId,
        mangaId,
        detail,
        chapters,
        '',
        retainedDetail === undefined ? SourceDetailContentState.LOADING : SourceDetailContentState.READY,
        false, [], pendingMihonEdition,
      )
      if (!detailApplied) {
        return
      }
      if (cached === undefined && retainedDetail === undefined) {
        sourceMangaDetailSnapshotCache.write(lookup.entry, sourceId, mangaId, {
          detail,
          chapters,
          chaptersResolved: false,
        }, this.sourceDetailSettingsRevision, this.sourceDetailSettingsFingerprint)
      }
      let chaptersLoadFailed = false
      let chaptersFailureText = s('manga_detail_load_source_chapters_failed')
      const stored = this.findSourceRuntimeComic(sourceId, mangaId, this.sourceComicId(sourceId, mangaId), true)
      const expectedChapters = Math.max(detail.chapterCount ?? 0, waitingForChapters ? retainedDetail?.chapterCount ?? 0 : 0,
        stored?.chapterCount ?? 0, stored?.sourceMetadata?.sharedChapterIds?.length ?? 0)
      // A successful detail read ends its rejected-GET scope. Only a retry of
      // the chapter operation keeps the staged response for that exact GET.
      if (retryStage !== 'chapters' || retainedDetail === undefined) clearSourceRejectedRequest(sourceId, detailGuardId)
      const releaseChapterGuard = registerSourceRuntimeOperationGuard(detailGuardId,
        (): boolean => this.isCurrentSourceDetailRequest(requestEpoch, sourceId, mangaId))
      try {
        const confirmCatalogHealth = beginSourceHealthObservation(sourceId, 'catalog')
        const chapterResult = await resolveSourceChapterList(lookup.entry, mangaId, detail.url,
          (): boolean => this.isCurrentSourceDetailRequest(requestEpoch, sourceId, mangaId), chapterContext, detailGuardId)
        if (!this.isCurrentSourceDetailRequest(requestEpoch, sourceId, mangaId)) {
          return
        }
        excludedChapterIds = chapterResult.resolved ? chapterResult.excludedChapterIds ?? [] : []
        // A successful response containing no rows contradicts a known positive
        // catalog unless the source explicitly excluded the chapters.
        const unexpectedEmpty = chapterResult.resolved && chapterResult.chapters.length === 0 &&
          excludedChapterIds.length === 0 && expectedChapters > 0
        chaptersLoadFailed = !chapterResult.resolved || unexpectedEmpty
        if (unexpectedEmpty) {
          DiagnosticLogger.warn('manga_detail_page', 'chapter_catalog_empty', 'expected=' + expectedChapters)
        }
        this.sourceChaptersResolved = !chaptersLoadFailed &&
          (chapterResult.chapters.length > 0 || excludedChapterIds.length > 0)
        if (!chaptersLoadFailed && chapterResult.chapters.length > 0) confirmCatalogHealth?.()
        if (chapterResult.chapters.length > 0 || (!chaptersLoadFailed && (forceReload || excludedChapterIds.length > 0))) {
          chapters = chapterResult.chapters
        }
      } catch (_error) {
        if (!this.isCurrentSourceDetailRequest(requestEpoch, sourceId, mangaId)) {
          return
        }
        chaptersLoadFailed = true
        chaptersFailureText = this.sourceOperationFailureText(_error, 'get_chapters', 'manga_detail_load_source_chapters_failed')
        if (!backgroundRefresh) {
          this.publishDetailWebChallenge(_error, sourceId, mangaId, requestEpoch, 'chapters', automaticRecovery)
        }
        const libraryComic = this.findSourceRuntimeComic(sourceId, mangaId, this.sourceComicId(sourceId, mangaId))
        if (libraryComic !== undefined && libraryComic.chapters.length > 0) {
          chapters = libraryComic.chapters.map((chapter: Chapter): MangaChapterItem =>
            mangaChapterItemFromComicChapter(chapter, libraryComic.sourceKind))
        }
      } finally {
        releaseChapterGuard()
      }
      if (!this.isCurrentSourceDetailRequest(requestEpoch, sourceId, mangaId)) {
        return
      }
      if (chaptersLoadFailed && backgroundRefresh) {
        this.sourceChaptersResolved = retainedChaptersResolved
        return
      }
      let catalogCommitted = false
      if (!chaptersLoadFailed) {
        detail.chapterCount = chapters.length
        detail.sourceName = lookup.entry.manifestName
        if (pendingMihonEdition && this.sourceChaptersResolved && chapters.length > 0) {
          catalogCommitted = await this.onMihonCatalogReady({ detail, chapters, chaptersResolved: true, excludedChapterIds },
            this.sourceDetailSettingsFingerprint, isCurrent)
          if (!isCurrent()) return
        }
      }
      if (catalogCommitted) hiTraceMeter.startTrace('KomaMihonPublishCatalog', requestEpoch)
      const applied = this.applySourceMangaDetail(
        requestEpoch,
        lookup.entry,
        sourceId,
        mangaId,
        detail,
        chapters,
        chaptersLoadFailed && !backgroundRefresh ? chaptersFailureText : '',
        chaptersLoadFailed && chapters.length === 0
          ? SourceDetailContentState.ERROR
          : SourceDetailContentState.READY,
        !chaptersLoadFailed && this.sourceChaptersResolved,
        excludedChapterIds,
        catalogCommitted,
      )
      if (catalogCommitted) hiTraceMeter.finishTrace('KomaMihonPublishCatalog', requestEpoch)
      if (applied && (chaptersLoadFailed || !this.sourceChaptersResolved)) {
        this.refreshSourceLibraryDetail(sourceId, mangaId, detail, chapters,
          !chaptersLoadFailed && this.sourceChaptersResolved, excludedChapterIds)
      }
      if (applied && !chaptersLoadFailed) {
        sourceMangaDetailSnapshotCache.write(lookup.entry, sourceId, mangaId, {
          detail,
          chapters,
          chaptersResolved: this.sourceChaptersResolved,
          excludedChapterIds,
        }, this.sourceDetailSettingsRevision, this.sourceDetailSettingsFingerprint)
      }
    } catch (error) {
      if (!this.isCurrentSourceDetailRequest(requestEpoch, sourceId, mangaId)) {
        return
      }
      const currentLookup = this.sourceRegistry.lookup(sourceId)
      const sourceUnavailable = !currentLookup.ok || currentLookup.entry === undefined ||
        currentLookup.entry.packageManifestUnavailable === true || !sourceRuntimeEntryEnabled(currentLookup.entry)
      const unavailableName = sourceUnavailable ? this.missingSourceDisplayName(sourceId) : ''
      this.missingSourceName = unavailableName
      const failureText = unavailableName.length > 0
        ? s('device_sync_missing_source').replace('%s', unavailableName)
        : this.sourceOperationFailureText(error, 'get_manga', 'manga_detail_load_source_failed')
      if (backgroundRefresh) return
      this.publishDetailWebChallenge(error, sourceId, mangaId, requestEpoch, 'detail', automaticRecovery)
      if (retainedDetail !== undefined) {
        this.manga = retainedDetail
        this.chapters = retainedChapters
        this.sourceDetailDataResolved = true
        this.sourceChaptersResolved = retainedChaptersResolved
        this.sourceDetailContentState = waitingForChapters ? SourceDetailContentState.ERROR : retainedState
        // Only a missing source has a warning on the source chip (#271).
        // A failed explicit refresh still needs feedback beside a retained catalog.
        this.feedbackText = sourceUnavailable && !waitingForChapters ? '' : failureText
        return
      }
      const fallbackDetail = this.sourceDetailFromInitialRouteManga(sourceId, mangaId)
      const fallbackComicId = this.sourceComicId(sourceId, mangaId)
      const libraryComic = this.findSourceRuntimeComic(sourceId, mangaId, fallbackComicId)
      if (libraryComic !== undefined) {
        this.loadLocalOrMissingManga(libraryComic.id)
        this.feedbackText = failureText
        return
      }
      if (fallbackDetail !== undefined) {
        fallbackDetail.isInLibrary = false
        this.manga = fallbackDetail
      } else {
        this.manga = undefined
      }
      this.chapters = []
      this.isInLibrary = false
      this.sourceDetailDataResolved = false
      this.activeLibraryComicId = ''
      this.feedbackText = failureText
      this.sourceDetailContentState = SourceDetailContentState.ERROR
      this.localRefreshText = ''
    }
  }

  private hasCompleteSavedSourceCatalog(sourceId: string, mangaId: string): boolean {
    const comic = this.findSourceRuntimeComic(sourceId, mangaId, this.sourceComicId(sourceId, mangaId), true)
    const metadata = comic?.sourceMetadata
    const ids = metadata?.sharedChapterIds
    if (comic === undefined || ids === undefined || ids.length === 0 ||
      metadata?.settingsFingerprint !== this.sourceDetailSettingsFingerprint) return false
    const localIds = new Set<string>(this.libraryStore?.listComicChapterIds(comic.id) ?? [])
    return ids.every((id: string): boolean => localIds.has(id))
  }

  private seedSourceDetailFromInitialRouteManga(afterHydration: boolean = false): void {
    const sourceId = this.params.sourceId?.trim()
    const mangaId = this.params.mangaId?.trim()
    if (sourceId === undefined || sourceId.length === 0 || mangaId === undefined || mangaId.length === 0) {
      return
    }
    const comicId = this.sourceComicId(sourceId, mangaId)
    const libraryComic = this.findSourceRuntimeComic(sourceId, mangaId, comicId, true)
    const lookup = this.sourceRegistry.lookup(sourceId)
    const previousFingerprint = this.sourceDetailSettingsFingerprint
    try {
      this.sourceDetailSettingsFingerprint = sourceSettingsFingerprint(appSourceSettingsStore.loadForSource(sourceId))
    } catch (error) {
      DiagnosticLogger.exception('persistence', 'source_detail_settings_read_failed', error as Error)
    }
    const cached = lookup.entry === undefined ? undefined : sourceMangaDetailSnapshotCache.read(
      lookup.entry, sourceId, mangaId, this.sourceMangaRouteUrl(sourceId, mangaId), this.sourceDetailSettingsFingerprint)
    if (cached !== undefined && cached.chaptersResolved) {
      this.manga = cached.detail
      if (libraryComic?.customCoverUri) this.manga.coverUrl = libraryComic.customCoverUri
      this.manga.isInLibrary = libraryComic !== undefined
      const stored = libraryComic === undefined ? [] : this.detailChapterItems(libraryComic)
      this.chapters = this.decorateChapterStates(sourceChapterDisplayRows(cached.chapters, stored, cached.excludedChapterIds))
      this.appliedReadingStateRevision = this.readerProgressRevision
      this.manga.chapterCount = this.chapters.length
      this.activeLibraryComicId = libraryComic?.id ?? ''
      this.isInLibrary = libraryComic !== undefined
      this.sourceDetailDataResolved = true
      this.sourceChaptersResolved = true
      this.sourceDetailContentState = this.hasPendingMihonEdition() ?
        SourceDetailContentState.LOADING : SourceDetailContentState.READY
      this.feedbackText = ''
      return
    }
    if (afterHydration && libraryComic !== undefined && libraryComic === this.initialSourceComic &&
      previousFingerprint === this.sourceDetailSettingsFingerprint) return
    if (!afterHydration) this.initialSourceComic = libraryComic
    if (libraryComic !== undefined) {
      this.activeLibraryComicId = libraryComic.id
      this.manga = mangaDetailFromComic(libraryComic, this.sourceRegistry)
      const metadata = libraryComic.sourceMetadata
      let excluded = metadata?.excludedChapterIds ?? []
      if (excluded.length > 0) {
        try {
          const fingerprint = sourceSettingsFingerprint(appSourceSettingsStore.loadForSource(sourceId))
          if (metadata?.settingsFingerprint !== fingerprint) excluded = []
        } catch (error) {
          // Settings read failure does not discard an otherwise readable saved detail.
          DiagnosticLogger.exception('persistence', 'source_detail_settings_read_failed', error as Error)
        }
      }
      const stored = this.detailChapterItems(libraryComic)
      // The shared IDs provide source order, but synced IDs alone are not
      // usable rows. Keep locally retained chapters available after that order.
      const storedById = new Map<string, MangaChapterItem>(stored.map((row): [string, MangaChapterItem] => [row.id, row]))
      const ordered: MangaChapterItem[] = []
      metadata?.sharedChapterIds?.forEach((id: string): void => {
        const row = storedById.get(id)
        if (row !== undefined) ordered.push(row)
      })
      this.chapters = this.decorateChapterStates(sourceChapterDisplayRows(ordered, stored, excluded))
      this.appliedReadingStateRevision = this.readerProgressRevision
      if (this.chapters.length > 0) this.manga.chapterCount = this.chapters.length
      this.isInLibrary = true
      this.sourceDetailDataResolved = true
      this.sourceDetailContentState = this.chapters.length > 0 ?
        SourceDetailContentState.LOCAL : SourceDetailContentState.LOADING
      this.feedbackText = this.chapters.length > 0 ? '' : s('manga_detail_loading_chapters')
      return
    }
    if (afterHydration && this.sourceDetailDataResolved && this.manga?.id === mangaId &&
      this.manga?.sourceId === sourceId && this.chapters.length > 0) return
    const detail = this.sourceDetailFromInitialRouteManga(sourceId, mangaId)
    if (this.seedDownloadedSourceDetail(sourceId, mangaId, comicId, detail)) return
    if (detail === undefined) {
      // A reused destination may previously have rendered another source. With no real list-row
      // preview for this route, start unresolved rather than carrying that prior detail forward.
      this.manga = undefined
      this.chapters = []
      this.isInLibrary = false
      this.sourceDetailDataResolved = false
      this.activeLibraryComicId = ''
      this.sourceDetailContentState = SourceDetailContentState.LOADING
      this.feedbackText = s('manga_detail_loading_source')
      this.localRefreshText = ''
      return
    }
    if (lookup.ok && lookup.entry !== undefined) {
      detail.sourceName = lookup.entry.manifestName
    }
    detail.isInLibrary = false
    this.manga = detail
    this.chapters = []
    this.isInLibrary = false
    this.sourceDetailDataResolved = false
    this.activeLibraryComicId = ''
    this.sourceDetailContentState = SourceDetailContentState.LOADING
    this.feedbackText = s('manga_detail_loading_source')
    this.localRefreshText = ''
  }

  // When the content cache was cleared, the download queue can still supply
  // this work's local chapter rows. Keep the source catalog unresolved so it
  // can replace this subset once available, without inventing adjacency.
  private seedDownloadedSourceDetail(sourceId: string, mangaId: string, comicId: string,
    preview?: MangaDetail): boolean {
    let snapshot: OfflineDownloadQueueSnapshot
    try {
      snapshot = this.downloadQueue().loadComicSnapshot(comicId)
    } catch (error) {
      DiagnosticLogger.exception('manga_detail_page', 'download_snapshot_failed', error as Error)
      return false
    }
    const entries = snapshot.entries.filter((entry: OfflineDownloadQueueEntry): boolean =>
      entry.status === OfflineDownloadStatus.DOWNLOADED && entry.pageCount > 0)
    const first = entries[0]
    if (first === undefined) return false
    const title = first.comicTitle?.trim() || preview?.title || ''
    if (title.length === 0) return false
    const detail: MangaDetail = preview ?? {
      id: mangaId, title, sourceId, sourceImageId: mangaId, chapterCount: 0, isInLibrary: false,
      url: publicSourceWorkUri(sourceId, first.sourceMangaUrl),
    }
    detail.sourceName = this.sourceRegistry.lookup(sourceId).entry?.manifestName ?? first.sourceName ?? sourceId
    detail.chapterCount = entries.length
    this.activeLibraryComicId = ''
    this.isInLibrary = false
    this.manga = detail
    this.chapters = this.decorateChapterStates(entries.map((entry: OfflineDownloadQueueEntry): MangaChapterItem => ({
      id: entry.chapterId, title: entry.chapterTitle?.trim() || entry.chapterId,
      pageCount: entry.pageCount, isRead: false, isDownloaded: true,
    })), snapshot)
    this.appliedReadingStateRevision = this.readerProgressRevision
    this.sourceDetailDataResolved = true
    this.sourceChaptersResolved = false
    this.sourceDetailContentState = SourceDetailContentState.READY
    this.feedbackText = ''
    this.localRefreshText = ''
    return true
  }

  private refreshSourceLibraryDetail(sourceId: string, mangaId: string, detail: MangaDetail,
    chapters: MangaChapterItem[], chaptersResolved: boolean, excludedChapterIds: string[]): void {
    if (this.libraryStore === undefined || this.libraryPersistenceService === undefined) return
    const comic = this.findSourceRuntimeComic(sourceId, mangaId, this.sourceComicId(sourceId, mangaId))
    if (comic === undefined) return
    try {
      if (refreshSourceMangaDetailAndPersistLibraryStore(this.libraryStore, this.libraryPersistenceService,
        comic.id, sourceId, mangaId, detail, chapters, chaptersResolved, excludedChapterIds,
        this.sourceDetailSettingsFingerprint)) {
        this.onLibraryChanged()
      }
    } catch (error) {
      DiagnosticLogger.exception('persistence', 'source_detail_refresh_failed', error as Error)
    }
  }

  private applySourceMangaDetail(
    requestEpoch: number,
    entry: SourceRuntimeRegistryEntry,
    sourceId: string,
    mangaId: string,
    detail: MangaDetail,
    chapters: MangaChapterItem[],
    feedbackText: string,
    contentState: SourceDetailContentState = SourceDetailContentState.READY,
    persistResolvedChapterMetadata: boolean = false,
    excludedChapterIds: string[] = [],
    skipLibraryWrite: boolean = false,
  ): boolean {
    if (!this.isCurrentSourceDetailRequest(requestEpoch, sourceId, mangaId)) {
      return false
    }
    const nextDetail = this.sourceDetailWithRouteIdentity(detail, sourceId, mangaId)
    const comicId = this.sourceComicId(sourceId, mangaId)
    const libraryComic = this.findSourceRuntimeComic(sourceId, mangaId, comicId)
    this.activeLibraryComicId = libraryComic?.id ?? ''
    // Publish a changed source cover before the optional chapter refresh. The
    // shelf reads the live library owner; waiting for a resolved chapter
    // catalog left the in-memory shelf row on the old cover until restart.
    if (!skipLibraryWrite && libraryComic !== undefined && this.libraryStore !== undefined && this.libraryPersistenceService !== undefined &&
      detail.coverUrl !== undefined && detail.coverUrl.trim().length > 0) {
      if (refreshSourceComicCoverAndPersistLibraryStore(this.libraryStore, this.libraryPersistenceService,
        libraryComic.id, sourceId, mangaId, detail.coverUrl)) {
        this.onLibraryChanged()
      }
    }
    const chapterIdentity = appSourceRuntimeRegistry.lookup(sourceId).entry?.websitePolicy?.chapterIdentity
    const storageContext = this.getUIContext().getHostContext() as common.UIAbilityContext
    const identity = libraryComic !== undefined && this.sourceChaptersResolved
      ? reconcileSourceChapterIdentity(libraryComic, mangaId, chapters,
        () => protectedSourceChapterIds(libraryComic, komaContentStorageBase(storageContext),
          this.readerSessionStore, chapterIdentity, komaRuntimeStorageKey(storageContext)), chapterIdentity)
      : undefined
    if (!skipLibraryWrite && persistResolvedChapterMetadata && this.sourceChaptersResolved) {
      this.refreshSourceLibraryDetail(sourceId, mangaId, detail, identity?.chapters ?? chapters, true, excludedChapterIds)
    }
    const retainedChapters: MangaChapterItem[] = []
    if (libraryComic !== undefined) {
      (identity?.storedChapters ?? libraryComic.chapters).forEach((chapter: Chapter): void => {
        retainedChapters.push(mangaChapterItemFromComicChapter(chapter, libraryComic.sourceKind))
      })
    }
    const displayedChapters = sourceChapterDisplayRows(identity?.chapters ?? chapters, retainedChapters, excludedChapterIds)
    if (displayedChapters.length > 0 || contentState === SourceDetailContentState.READY) {
      nextDetail.chapterCount = displayedChapters.length
    }
    nextDetail.isInLibrary = libraryComic !== undefined
    nextDetail.sourceName = entry.manifestName
    if (libraryComic?.customCoverUri) nextDetail.coverUrl = libraryComic.customCoverUri
    const previousDetail = this.manga
    // An unchanged refresh should not rebind the detail header and title actions.
    if (previousDetail === undefined ||
      !sameMangaDetail(UIUtils.getTarget(previousDetail), nextDetail)) this.manga = nextDetail
    const nextChapters = this.decorateChapterStates(displayedChapters)
    // Equal background results must not rerun the list's sort/filter and
    // selection reconciliation just because the source returned new objects.
    // Rows are replaced as a batch, so an equality check can read the
    // original array without walking ArkUI's observation proxy on every row.
    const previousChapters = UIUtils.getTarget(this.chapters)
    let changed = nextChapters.length !== previousChapters.length
    nextChapters.forEach((row: MangaChapterItem, index: number): void => {
      const previous = previousChapters[index]
      if (previous !== undefined && sameDetailChapterRow(row, previous)) nextChapters[index] = previous
      else changed = true
    })
    if (changed) this.chapters = nextChapters
    this.appliedReadingStateRevision = this.readerProgressRevision
    this.isInLibrary = nextDetail.isInLibrary
    this.sourceDetailDataResolved = true
    this.feedbackText = feedbackText
    if (this.detailEntryStage === DetailEntryStage.READY &&
      skipLibraryWrite && contentState === SourceDetailContentState.READY && displayedChapters.length > 0 &&
      !this.usesDetailPanes && !this.shouldRenderChapterList()) {
      // A first linked catalog changes the header actions too. Mount the
      // virtual chapter group after that update has had a frame to paint.
      this.detailChaptersReady = false
      const mount = this.detailMountGeneration
      const ui = this.getUIContext()
      ui.postFrameCallback(new DetailBodyAfterFrame((): void => {
        if (this.detailMountGeneration !== mount) return
        ui.postFrameCallback(new DetailBodyAfterFrame((): void => {
          if (this.detailMountGeneration === mount) this.detailChaptersReady = true
        }))
      }))
    }
    this.sourceDetailContentState = contentState
    return true
  }

  private sourceOperationFailureText(error: Object, operation: string, fallbackKey: string): string {
    if (error instanceof SourceRuntimeError) {
      const details = error.diagnostic
      DiagnosticLogger.warn('manga_detail_page', 'source_operation_failed',
        'operation=' + operation + ' reason=' + details.reason + ' error=' + details.code +
        ' http=' + details.status + ' kind=' + details.kind)
      const cause = error.userTextFor('')
      if (cause && ['not_found', 'content_removed', 'no_chapters'].includes(details.kind)) return cause
      return cause ? s(fallbackKey) + ' ' + cause : s(fallbackKey)
    }
    // Unexpected exceptions may contain URLs or credentials. Keep the phase, never their raw message.
    DiagnosticLogger.warn('manga_detail_page', 'source_operation_failed', 'operation=' + operation + ' reason=unexpected_failure')
    return s(fallbackKey)
  }

  private async runSourceMangaOperation(
    entry: SourceRuntimeRegistryEntry,
    operation: string,
    mangaId: string,
    guardId?: string,
    isActive?: () => boolean,
  ): Promise<SourceMangaDetailLoadResult> {
    const args: SourceMangaRequestArgs = { mangaId, mangaUrl: this.sourceMangaRouteUrl(entry.sourceId, mangaId) }
    const request = this.buildSourceDetailRequestJson(entry.sourceId, operation, args, { network: true })
    const releaseGuard = guardId === undefined || isActive === undefined ? undefined :
      registerSourceRuntimeOperationGuard(guardId, isActive)
    let responseJson: string
    try {
      responseJson = await diagnoseSourceOperation(request, () => executeMangaDetailSourceOperation(
        request,
        this.copyWasmBytes(entry),
        sourceHttpIdentityJson(entry, guardId, operation === 'get_manga', operation),
      ))
    } finally {
      releaseGuard?.()
    }
    const runtimeResponse = JSON.parse(responseJson) as SourceRuntimeCallResponse
    if (runtimeResponse.ok !== true) {
      const runtimeError = new SourceRuntimeError(runtimeResponse)
      if (guardId !== undefined && (runtimeError.diagnostic.kind === 'challenge' ||
        (runtimeError.diagnostic.code === 'auth_required' && entry.authentication === undefined))) {
        selectSourceRejectedRequest(entry.sourceId, guardId, runtimeError.challengeRequestId)
      }
      throw runtimeError
    }
    const response = runtimeResponse as SourceOperationResponsePayload
    const item = this.sourceMangaResponseItem(response)
    if (item === undefined) {
      const invalidResponse: SourceRuntimeCallResponse = { ok: false, reasonCode: 'invalid_response' }
      throw new SourceRuntimeError(invalidResponse)
    }
    const context = response.data?.chapterContext
    const detail = parseMangaDetailFromSourceItem(entry.sourceId, item)
    detail.relatedManga = parseSourceRelatedManga(entry.sourceId, mangaId, item['relatedManga'])
    return {
      detail,
      embeddedChapters: this.sourceEmbeddedChapterItems(response, item)
        .map((chapter: Record<string, Object>): MangaChapterItem => parseMangaChapterFromSourceItem(chapter)),
      chapterContext: context !== undefined && context !== null && typeof context === 'object' && !Array.isArray(context)
        ? context : undefined,
    }
  }

  private sourceDetailWithRouteIdentity(
    detail: MangaDetail,
    sourceId: string,
    mangaId: string,
  ): MangaDetail {
    const normalizedMangaId = mangaId.trim()
    const initialManga = this.validInitialRouteManga(sourceId, mangaId)
    const next: MangaDetail = {
      id: normalizedMangaId.length > 0 ? normalizedMangaId : detail.id,
      title: this.firstRouteDetailText([detail.title, initialManga?.title]) ?? detail.title,
      author: this.firstRouteDetailText([detail.author, initialManga?.author]),
      artist: this.firstRouteDetailText([detail.artist, initialManga?.artist]),
      description: this.firstRouteDetailText([detail.description, initialManga?.description]),
      coverUrl: detail.coverUrl ?? initialManga?.coverUrl,
      status: detail.status === undefined || detail.status === MangaStatus.UNKNOWN ?
        this.mangaStatusFromSourceStatus(initialManga?.status) :
        detail.status,
      tags: detail.tags ?? initialManga?.tags,
      relatedManga: detail.relatedManga,
      sourceId,
      sourceImageId: normalizedMangaId.length > 0 ? normalizedMangaId : (detail.sourceImageId ?? detail.id),
      sourceName: detail.sourceName,
      chapterCount: detail.chapterCount,
      isInLibrary: detail.isInLibrary,
      url: detail.url ?? this.sourceMangaRouteUrl(sourceId, mangaId),
      webUrl: detail.webUrl ?? initialManga?.webUrl,
    }
    return next
  }

  private sourceMangaRouteUrl(sourceId: string, mangaId: string): string | undefined {
    const current = this.manga
    const initial = this.validInitialRouteManga(sourceId, mangaId)
    const currentRoute = current?.sourceId === sourceId && current?.id === mangaId ? current.url : undefined
    for (const value of [currentRoute, initial?.url]) {
      const route = value?.trim()
      if (route !== undefined && (route.startsWith('https://') || route.startsWith('http://'))) return route
    }
    const stored = this.findSourceRuntimeComic(sourceId, mangaId, this.sourceComicId(sourceId, mangaId), true)
    // A direct shelf lookup can return another owner. Only its matching source/work may supply a route.
    const storedRoute = stored?.sourceRuntimeId === sourceId && stored?.remoteResourceId === mangaId
      ? stored.sourcePath?.trim() : undefined
    return storedRoute !== undefined && (storedRoute.startsWith('https://') || storedRoute.startsWith('http://')) ?
      storedRoute : undefined
  }

  private firstRouteDetailText(values: Array<string | undefined>): string | undefined {
    for (let index = 0; index < values.length; index += 1) {
      const value = values[index]?.trim()
      if (value !== undefined && value.length > 0) {
        return value
      }
    }
    return undefined
  }

  private mangaStatusFromSourceStatus(status: string | undefined): MangaStatus | undefined {
    if (status === 'ongoing') {
      return MangaStatus.ONGOING
    }
    if (status === 'completed') {
      return MangaStatus.COMPLETED
    }
    if (status === 'hiatus') {
      return MangaStatus.HIATUS
    }
    if (status === 'cancelled') {
      return MangaStatus.CANCELLED
    }
    return undefined
  }

  private validInitialRouteManga(sourceId: string, mangaId: string): SourceManga | undefined {
    const initialManga = this.params.initialManga
    if (initialManga === undefined ||
      initialManga.sourceId.trim() !== sourceId.trim() ||
      initialManga.id.trim() !== mangaId.trim() ||
      initialManga.title.trim().length === 0) {
      return undefined
    }
    return initialManga
  }

  private sourceDetailFromInitialRouteManga(sourceId: string, mangaId: string): MangaDetail | undefined {
    const initialManga = this.validInitialRouteManga(sourceId, mangaId)
    if (initialManga === undefined) {
      return undefined
    }
    return {
      id: mangaId,
      title: initialManga.title.trim(),
      author: initialManga.author,
      artist: initialManga.artist,
      description: initialManga.description,
      coverUrl: initialManga.coverUrl,
      status: this.mangaStatusFromSourceStatus(initialManga.status),
      tags: initialManga.tags,
      sourceId,
      sourceImageId: mangaId,
      sourceName: sourceId,
      chapterCount: 0,
      isInLibrary: false,
      url: initialManga.url,
      webUrl: initialManga.webUrl,
    }
  }

  private buildSourceDetailRequestJson(
    sourceId: string,
    operation: string,
    args: SourceMangaRequestArgs,
    hostHints: SourceDetailRequestHostHints,
  ): string {
    const settings = appSourceSettingsStore.loadForSource(sourceId)
    const request: SourceDetailRequest = {
      type: 'request',
      version: 1,
      requestId: `detail-${operation}-${sourceId}-${Date.now()}`,
      operation,
      sourceId,
      args,
      settings,
      hostHints,
    }
    return JSON.stringify(request)
  }

  private sourceMangaResponseItem(response: SourceOperationResponsePayload): Record<string, Object> | undefined {
    if (response.data?.manga !== undefined) {
      return response.data.manga
    }
    if (response.data?.item !== undefined) {
      return response.data.item
    }
    return response.data?.items === undefined || response.data.items.length === 0 ? undefined : response.data.items[0]
  }

  private runtimeRecordArray(value: Object | undefined): Record<string, Object>[] {
    if (!Array.isArray(value)) {
      return []
    }
    const records: Record<string, Object>[] = []
    value.forEach((item: Object): void => {
      if (item === undefined || item === null || Array.isArray(item) || typeof item !== 'object') {
        return
      }
      records.push(item as Record<string, Object>)
    })
    return records
  }

  private sourceEmbeddedChapterItems(response: SourceOperationResponsePayload, item: Record<string, Object>): Record<string, Object>[] {
    const dataChapters = response.data?.chapters
    if (dataChapters !== undefined && dataChapters.length > 0) {
      return dataChapters
    }
    return this.runtimeRecordArray(item['chapters'])
  }

  private sourceComicId(sourceId: string | undefined, mangaId: string): string {
    return sourceLibraryComicId(sourceId, mangaId)
  }

  private currentComicId(): string {
    if (this.activeLibraryComicId.length > 0) {
      return this.activeLibraryComicId
    }
    const manga = this.manga
    return this.sourceComicId(
      manga?.sourceId ?? this.params.sourceId,
      manga?.id ?? this.params.mangaId?.trim() ?? '',
    )
  }

  private detailChapterItems(comic: Comic, currentEpub?: MangaChapterItem[]): MangaChapterItem[] {
    hiTraceMeter.startTrace('KomaDetailCatalogProjection', 0)
    try {
      const chapters = this.libraryStore?.listComicChapterSummaries(comic) ?? comic.chapters
      // The EPUB upgrade is detected by the same ID and page-count checks
      // as before. Do them against summaries before creating display rows.
      if (currentEpub !== undefined && currentEpub.length === chapters.length &&
        chapters.every((chapter: Chapter, index: number): boolean => currentEpub[index].id === chapter.id &&
          currentEpub[index].pageCount === chapter.pageCount)) return currentEpub
      return chapters.map((chapter: Chapter): MangaChapterItem => mangaChapterItemFromComicChapter(chapter, comic.sourceKind))
    } finally {
      hiTraceMeter.finishTrace('KomaDetailCatalogProjection', 0)
    }
  }

  private findSourceRuntimeComic(sourceId: string, mangaId: string, comicId: string, summaryOnly: boolean = false): Comic | undefined {
    const direct = summaryOnly ? this.libraryStore?.getComicSummary(comicId) : this.libraryStore?.getComic(comicId)
    if (direct !== undefined) {
      return direct
    }
    const normalizedSourceId = sourceId.trim()
    const normalizedMangaId = mangaId.trim()
    if (normalizedSourceId.length === 0 || normalizedMangaId.length === 0) {
      return undefined
    }
    return summaryOnly ? this.libraryStore?.findSourceMangaSummary(normalizedSourceId, normalizedMangaId) :
      this.libraryStore?.findBySourceManga(normalizedSourceId, normalizedMangaId)
  }

  @Computed
  private get readingChaptersValue(): MangaChapterItem[] {
    // Reading, queue and catalog changes replace the chapter array. Observe
    // that replacement and the live filters, not every slot during selection.
    return filterChapterMetadata(UIUtils.getTarget(this.chapters), this.chapterPresentation)
  }

  @Computed
  private get firstUnreadChapterValue(): string | undefined {
    void this.readerSessionStore
    void this.readerProgressRevision
    void this.chapterOrderRevision
    // Follow a newly selected basis before its asynchronous preference flush.
    void this.chapterPresentation.sortBasis
    const comicId = this.currentComicId()
    const chapters = UIUtils.getTarget(this.readingChaptersValue)
    // The current display rows already carry these flags. Reuse them so
    // choosing the start chapter cannot query the database once per row.
    const read = new Set<string>()
    for (const chapter of chapters) {
      if (chapter.isRead) read.add(chapter.id)
    }
    const catalog = this.currentChapterOrderCatalog()
    const order = catalog === undefined ? undefined : chapterOrderLocalStore.resolve(catalog)
    return firstReaderChapter(chapters, sourceChapterOrderFor(this.manga?.sourceId),
      (id: string): boolean => read.has(id), chapterReadingSortFor(comicId), order)?.id
  }

  private firstUnreadChapterId(): string | undefined {
    return this.firstUnreadChapterValue
  }

  private currentReadingProgress(): ReadingProgress | undefined {
    void this.readerProgressRevision
    const id = this.currentComicId()
    const progress = this.readerSessionStore.getProgress(id)
    const library = this.libraryStore
    const comic = library?.getComicSummary(id)
    return library === undefined || comic === undefined ? progress : library.shelfProgress(comic, progress)
  }

  @Computed
  private get progressChapterValue(): string | undefined {
    // Only this explicit detail action can resume a dismissed book. Looking
    // it up must not put it back into history, the mini bar or tracker sync.
    const progress = this.currentReadingProgress() ?? this.readerSessionStore.lastChapterProgress(this.currentComicId())
    if (progress === undefined || progress.chapterId.trim().length === 0) {
      return undefined
    }
    return UIUtils.getTarget(this.readingChaptersValue).some((chapter: MangaChapterItem): boolean => chapter.id === progress.chapterId)
      ? progress.chapterId
      : undefined
  }

  private progressChapterId(): string | undefined {
    return this.progressChapterValue
  }

  @Computed
  private get primaryReadChapterValue(): string | undefined {
    const chapterId = this.progressChapterId() ?? this.firstUnreadChapterId()
    if (chapterId !== undefined) return chapterId
    // Read flags can outlive the work's resume point. A fully read catalog
    // still supports starting again in the same reading order.
    void this.chapterOrderRevision
    const catalog = this.currentChapterOrderCatalog()
    const order = catalog === undefined ? undefined : chapterOrderLocalStore.resolve(catalog)
    return firstReaderChapter(UIUtils.getTarget(this.readingChaptersValue),
      sourceChapterOrderFor(this.manga?.sourceId), undefined, chapterReadingSortFor(this.currentComicId()), order)?.id
  }

  private primaryReadChapterId(): string | undefined {
    return this.primaryReadChapterValue
  }

  private hasReadableChapters(): boolean {
    return this.primaryReadChapterId() !== undefined
  }

  private allChapterIds(): string[] {
    return this.chapters.map((chapter: MangaChapterItem): string => chapter.id)
  }

  private completedProgressForChapter(chapterId: string): ReadingProgress | undefined {
    const chapter = this.chapters.find((item: MangaChapterItem): boolean => item.id === chapterId)
    if (chapter === undefined) {
      return undefined
    }
    const pageCount = 1
    const progress = updateReadingProgress({
      comicId: this.currentComicId(),
      chapterId,
      pageIndex: 0,
      totalPages: pageCount,
      progressRatio: 0,
      completed: false,
      updatedAt: Date.now(),
    }, pageCount - 1, undefined, pageCount)
    return progress
  }

  private latestTrackableMarkedReadProgress(chapterIds: string[]): ReadingProgress | undefined {
    let best: ReadingProgress | undefined
    let bestCount: number = -1
    chapterIds.forEach((id: string): void => {
      const progress = this.completedProgressForChapter(id)
      if (progress === undefined) return
      const count = this.trackerProgressCount(progress)
      if (count !== undefined && count > bestCount) { best = progress; bestCount = count }
    })
    const current = this.currentReadingProgress()
    const currentCount = current === undefined ? undefined : this.trackerProgressCount(current)
    return currentCount !== undefined && currentCount > bestCount ? undefined : best
  }

  private trackerProgressCount(progress: ReadingProgress): number | undefined {
    const chapter = this.chapters.find((item: MangaChapterItem): boolean => item.id === progress.chapterId)
    return trackerChapterProgress(progress, chapter?.chapterNumber)
  }

  private syncMarkedReadTrackerProgress(chapterIds: string[]): void {
    const progress = this.latestTrackableMarkedReadProgress(chapterIds)
    if (progress === undefined) {
      return
    }
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      void new TrackerProgressSyncService(context).pushReadingProgress(
        progress,
        this.allChapterIds(),
        'on_chapter_complete', Date.now(), undefined, this.trackerProgressCount(progress) ?? null,
      )
        .then((result) => {
          console.info(`[TrackerSync] step=marked_read_progress status=${result.status} reason=${result.reason ?? 'none'} queued=${result.queued === true}`)
        })
        .catch((_error: Error) => {
          DiagnosticLogger.warn('manga_detail_page', 'marked_read_progress', '[TrackerSync] step=marked_read_progress failed=true reason=marked_read')
        })
    } catch (_error) {
      DiagnosticLogger.warn('manga_detail_page', 'marked_read_progress', '[TrackerSync] step=marked_read_progress failed=true reason=context')
    }
  }

  // Animate only a confirmed user change. Hydration, row reuse, a cancelled
  // picker and failed persistence must not look like a successful action.
  private bookmarkFeedback(change: () => void): void {
    this.getUIContext().animateTo({ duration: appMotion().duration(170), curve: Curve.EaseInOut }, change)
  }

  private handleLibraryBookmark(): void {
    if (this.favoriteChangePending || this.favoriteMatchesShown || this.favoriteCategoryPickerShown ||
      !this.canAddCurrentMangaToLibrary()) return
    // An in-flight server category request must not replace (or reopen)
    // the phone picker, even when the phone picker was already dismissed.
    this.categoryRequest++
    const comicId = this.currentComicId()
    const existing = this.libraryStore?.getComicSummary(comicId)
    if (existing !== undefined) {
      this.openFavoriteCategoryPicker(existing)
      return
    }
    // A removed local file can only come back through import. Its cached
    // metadata cannot create a readable source favorite.
    if (this.isInLibrary || (this.sourceDetailContentState === SourceDetailContentState.LOCAL &&
      !this.activeLibraryComicId && !this.manga?.sourceId && !this.chrome.suwayomi?.comic)) {
      this.showToast(s('manga_detail_library_unavailable'))
      return
    }
    const title = normalizeSearchText(this.manga?.title ?? '')
    const privateIds = privateLibraryCategoryIds(this.libraryStore?.listCustomCategories() ?? [])
    const matches = title.length === 0 ? [] : (this.libraryStore?.listComicSummaries(false) ?? [])
      .filter((comic: Comic): boolean => comic.id !== comicId && showLibraryComic(comic, privateIds) &&
        normalizeSearchText(comic.title) === title)
    if (matches.length > 0) {
      this.favoriteMatches = matches
      this.favoriteMatchesShown = true
      return
    }
    this.openFavoriteCategoryPicker()
  }

  private openFavoriteCategoryPicker(existing?: Comic): void {
    if (!this.canAddCurrentMangaToLibrary() || (existing === undefined && this.isInLibrary)) return
    this.categoryRequest++
    const categories = this.libraryStore?.listCustomCategories() ?? []
    if (categories.length === 0 && existing === undefined) {
      this.handleAddToLibrary()
      return
    }
    this.serverCategoryWork = undefined
    this.editingFavoriteId = existing?.id ?? ''
    this.favoriteCategoryChoices = libraryCategoryChoices(categories, existing === undefined ? [] : [existing])
    this.favoriteCategoryPickerShown = true
  }

  private favoriteMatchSubtitle(comic: Comic): string {
    const source = comic.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE ? s('route_suwayomi_title') :
      comic.sourceRuntimeId === undefined ? s('tab_library') :
      sourceDisplayName(comic.sourceRuntimeId, comic.sourceMetadata?.sourceName ?? '')
    const progress = this.readerSessionStore.getProgress(comic.id)
    const chapterTitle = progress === undefined ? undefined : this.libraryStore?.readComicChapterTitle(comic.id, progress.chapterId)
    const count = this.formatString('favorite_match_chapters', [comic.chapterCount])
    return progress === undefined ? `${source} · ${count}` :
      `${source} · ${count}\n${chapterTitle ?? ''} ${this.formatString('favorite_match_page', [progress.pageIndex + 1])}`.trim()
  }

  private finishFavoriteMatch(): void {
    const next = this.favoriteAfterMatch
    this.favoriteAfterMatch = ''
    this.favoriteMatches = []
    if (!this.chrome.visible || next.length === 0) return
    if (next === this.currentComicId()) this.openFavoriteCategoryPicker()
    else this.onOpenExistingFavorite(next)
  }

  @Builder
  private FavoriteMatchesSheet() {
    KomaModalScaffold({ title: s('favorite_match_title'), confirmLabel: s('favorite_match_add'),
      onConfirm: (): void => {
        this.favoriteAfterMatch = this.currentComicId()
        this.favoriteMatchesShown = false
      },
      onClose: (): void => { this.favoriteMatchesShown = false },
    }) {
      ListItem() {
        GroupedListSection({ inModal: true }) {
          ForEach(this.favoriteMatches, (comic: Comic, index: number) => {
            if (index > 0) ListDivider()
            ConciseListRow({ title: comic.title, subtitle: this.favoriteMatchSubtitle(comic), action: (): void => {
              this.favoriteAfterMatch = comic.id
              this.favoriteMatchesShown = false
            } })
          }, (comic: Comic): string => comic.id)
        }
      }
    }
  }

  private editingCurrentFavorite(id: string): boolean {
    return this.favoriteCategoryPickerShown && this.chrome.visible && this.editingFavoriteId === id &&
      this.currentComicId() === id && this.libraryStore?.getComicSummary(id) !== undefined
  }

  private async verifyFavoriteChange(comicId: string): Promise<boolean> {
    const result = await connectLibraryPrivacyState().verify(this.getUIContext().getHostContext() as common.UIAbilityContext)
    const message = libraryPrivacyAuthMessage(result)
    if (message.length > 0 && this.chrome.visible) this.showToast(message)
    return result === LibraryPrivacyAuthResult.SUCCESS && this.editingCurrentFavorite(comicId)
  }

  private async confirmFavoriteCategories(added: string[], removed: string[]): Promise<void> {
    if (!this.favoriteCategoryPickerShown || this.favoriteChangePending) return
    const editing = this.editingFavoriteId.length > 0
    const comicId = this.editingFavoriteId || this.currentComicId()
    const library = this.libraryStore
    if (!library || !this.chrome.visible || (editing && !this.editingCurrentFavorite(comicId))) return
    this.favoriteChangePending = true
    try {
      const privateIds = privateLibraryCategoryIds(library.listCustomCategories())
      if (editing && removed.some((id: string): boolean => privateIds.has(id)) &&
        !await this.verifyFavoriteChange(comicId)) return
      // A sync can change membership while the picker is open. Only an
      // explicit change on this page from public to private retains access.
      const wasPublic = showLibraryComic(library.getComicSummary(comicId), privateIds)
      if (editing) {
        // An empty selection must keep the original record, progress and local file.
        this.onEditCategories(comicId, added, removed)
      } else if (!this.handleAddToLibrary(true, added)) return
      const saved = library.getComicSummary(comicId)
      const privacy = connectLibraryPrivacyState()
      if (showLibraryComic(saved, privateIds)) {
        privacy.releaseWorkPrivacy(this.chrome)
      } else if (wasPublic && this.currentComicId() === comicId &&
        added.some((id: string): boolean => privateIds.has(id) && saved?.categoryIds?.includes(id) === true)) {
        const result = await privacy.preserveDetailReading(this.chrome, comicId)
        const message = libraryPrivacyAuthMessage(result)
        if (message && this.chrome.visible) this.showToast(message)
      }
      this.favoriteCategoryPickerShown = false
    } catch (_error) {
      this.showToast(s('library_category_save_failed'))
    } finally {
      this.favoriteChangePending = false
    }
  }

  // The server may have moved a book while this sheet was open. Keep
  // explicit draft checks, but rebase untouched choices on the confirmed
  // single-book lookup even if the next list of categories cannot load.
  private reconcileServerChoices(work: SuwayomiWork): void {
    if (!this.favoriteCategoryPickerShown || this.serverCategoryWork !== work ||
      !work.manga?.inLibrary || !work.manga.categories) return
    const ids = new Set(work.manga.categories.nodes.map((row: SuwayomiCategory): string => String(row.id)))
    this.serverDraft.membershipsConfirmed()
    this.serverChoices = this.serverChoices.map((row: LibraryCategoryChoice): LibraryCategoryChoice => {
      return { id: row.id, name: row.name, initial: ids.has(row.id) ? 'all' : 'none' }
    })
  }

  private async openServerCategories(work: SuwayomiWork, returning: boolean = false): Promise<void> {
    if (work.busy || !work.manga?.inLibrary || this.favoriteChangePending || this.favoriteMatchesShown ||
      this.favoriteCategoryPickerShown && (!returning || work !== this.serverCategoryWork)) return
    const request = ++this.categoryRequest
    const current = (): boolean => request === this.categoryRequest && work === this.chrome.suwayomi &&
      this.chrome.visible && !this.favoriteMatchesShown && !this.favoriteChangePending &&
      (!this.favoriteCategoryPickerShown || (returning && this.serverCategoryWork === work))
    try {
      const rows = await work.categories()
      if (!current()) return
      if (!work.manga?.inLibrary) {
        // The book may have left the library on another device between
        // the preflight and confirmation. Only a successful read may
        // retire that picker. A network failure still owns the draft.
        if (this.serverCategoryWork === work) this.favoriteCategoryPickerShown = false
        if (work.manga) this.params.suwayomi?.onMangaChanged?.(work.manga)
        this.syncTitleActions()
        return
      }
      const ids = new Set(work.manga.categories?.nodes.map((row: SuwayomiCategory): number => row.id) ?? [])
      this.serverChoices = rows.map((row: SuwayomiCategory): LibraryCategoryChoice => {
        return { id: String(row.id), name: row.name, initial: ids.has(row.id) ? 'all' : 'none' }
      })
      if (!returning) this.serverDraft = new CategoryPickerDraft()
      else this.serverDraft.membershipsConfirmed()
      this.serverCategoryWork = work
      this.favoriteCategoryPickerShown = true
    } catch (error) {
      if (!current()) return
      // A return from management still owns the previous sheet and draft.
      // On failure keep both. Confirmation re-reads the book before editing.
      if (returning && this.serverCategoryWork === work && work.manga?.inLibrary) {
        this.favoriteCategoryPickerShown = true
      }
      this.showToast(privateLibraryFailureMessage(error as Error, 'Suwayomi'))
    }
  }

  private async confirmServerCategories(added: string[], removed: string[]): Promise<void> {
    const work = this.serverCategoryWork
    if (!work || !this.favoriteCategoryPickerShown || work !== this.chrome.suwayomi || work.busy) return
    try {
      const result = await work.chooseCategories(added.map((id: string): number => Number(id)),
        removed.map((id: string): number => Number(id)))
      if (!result || work !== this.chrome.suwayomi) return
      this.params.suwayomi?.onMangaChanged?.(result)
      if (work === this.serverCategoryWork) this.favoriteCategoryPickerShown = false
    } catch (error) {
      if (!this.chrome.visible || this.chrome.suwayomi !== work || this.serverCategoryWork !== work ||
        !this.favoriteCategoryPickerShown) return
      // The same session has already checked a missing write receipt. Never
      // refresh chapters or discard unconfirmed edits to dismiss this sheet.
      const reason = (error as Error).message
      if (!work.manga?.inLibrary) {
        this.favoriteCategoryPickerShown = false
        if (work.manga) this.params.suwayomi?.onMangaChanged?.(work.manga)
        this.syncTitleActions()
        this.showToast(s('library_category_save_failed'))
      } else if (reason === 'category_not_saved') {
        this.reconcileServerChoices(work)
        this.showToast(s('library_category_save_failed'))
        await this.openServerCategories(work, true)
      } else {
        this.showToast(s(reason === 'category_unconfirmed' ?
          'suwayomi_category_unconfirmed' : 'suwayomi_category_read_failed'))
      }
    }
  }

  @Builder
  private FavoriteCategoryPicker() {
    if (this.serverCategoryWork) {
      LibraryCategoryPicker({
        title: s('suwayomi_membership'), confirmLabel: s('common_save'),
        managementLabel: s('suwayomi_categories'), choices: this.serverChoices, draft: this.serverDraft,
        saving: this.serverCategoryWork.busy,
        removalLabel: s('suwayomi_remove_library'),
        onRequestRemoval: (): void => { this.requestServerRemoval(this.serverCategoryWork, true) },
        onConfirm: (added: string[], removed: string[]): void => { void this.confirmServerCategories(added, removed) },
        onClose: (): void => { this.favoriteCategoryPickerShown = false },
        onManageCategories: (): void => {
          this.returnToMembership = true
          this.favoriteCategoryPickerShown = false
          this.onOpenSuwayomi({ screen: 'categories', title: s('suwayomi_categories'),
            expectedServerId: this.serverCategoryWork?.server })
        },
      })
    } else {
      this.PhoneCategoryPicker()
    }
  }

  @Builder
  private PhoneCategoryPicker() {
    LibraryCategoryPicker({
      title: s(this.editingFavoriteId ? 'library_action_categories' : 'common_add_to_library'),
      confirmLabel: s(this.editingFavoriteId ? 'common_save' : 'common_confirm'),
      choices: this.favoriteCategoryChoices,
      confirmWithoutChanges: !this.editingFavoriteId,
      onConfirm: (added: string[], removed: string[]): void => { void this.confirmFavoriteCategories(added, removed) },
      onClose: (): void => { this.favoriteCategoryPickerShown = false },
      onManageCategories: (): void => {
        this.favoriteCategoryPickerShown = false
        this.onManageCategories()
      },
      removalLabel: this.editingFavoriteId && isRemovableShelfComic(this.libraryStore?.getComicSummary(this.editingFavoriteId)) ?
        s('library_action_remove_from_library') : '',
      onRequestRemoval: (): void => { this.requestFavoriteRemoval() },
    })
  }

  private requestFavoriteRemoval(): void {
    const comic = this.libraryStore?.getComicSummary(this.editingFavoriteId)
    if (!comic || this.favoriteChangePending || !this.editingCurrentFavorite(comic.id)) return
    confirmLibraryRemoval(this.getUIContext(), comic, (): void => { void this.handleRemoveFromLibrary(comic) })
  }

  private async handleRemoveFromLibrary(confirmed: Comic): Promise<void> {
    const library = this.libraryStore
    const manga = this.manga
    const comicId = confirmed.id
    if (!library || !manga || this.favoriteChangePending || !this.editingCurrentFavorite(comicId)) return
    this.favoriteChangePending = true
    try {
      if (!showLibraryComic(library.getComicSummary(comicId), privateLibraryCategoryIds(library.listCustomCategories())) &&
        !await this.verifyFavoriteChange(comicId)) return
      const previous = library.getComicSummary(comicId)
      if (!previous || previous.sourceKind !== confirmed.sourceKind || previous.sourcePath !== confirmed.sourcePath ||
        isLinkedArchive(previous) !== isLinkedArchive(confirmed)) {
        this.showToast(s('common_remove_from_library_failed'))
        return
      }
      // The shelf owns local file grants, folder exclusions and copy cleanup.
      // Removing an online favorite keeps its downloaded chapters available.
      const local = isRemovableLocalComic(previous)
      const removed = local ? await this.onRemoveLocalComic(comicId) : this.removeSourceFavorite(library, comicId)
      if (!removed) {
        this.showToast(s('common_remove_from_library_failed'))
        return
      }
      if (this.manga !== manga || this.currentComicId() !== comicId) return
      connectLibraryPrivacyState().releaseWorkPrivacy(this.chrome)
      this.favoriteCategoryPickerShown = false
      this.activeLibraryComicId = ''
      this.bookmarkFeedback((): void => { this.isInLibrary = false })
      manga.isInLibrary = false
      if (!local) this.onLibraryChanged()
      this.showToast(s('common_removed_from_library'))
    } catch (error) {
      void error
      DiagnosticLogger.error('manga_detail_page', 'remove_from_library_failed', '[manga-detail] step=remove_from_library_failed reason=library_persist')
      this.showToast(s('common_remove_from_library_failed'))
    } finally {
      this.favoriteChangePending = false
    }
  }

  private removeSourceFavorite(library: LibraryStore, comicId: string): boolean {
    if (this.libraryPersistenceService === undefined) {
      library.removeComic(comicId)
    } else if (!removeComicRecordAndPersistLibraryStore(library, this.libraryPersistenceService, comicId)) {
      return false
    }
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    void new ReaderPreferencesStore(context).copyBannerOverride(comicId, '', true).catch((): void => {
      DiagnosticLogger.warn('manga_detail_page', 'banner_choice_cleanup_failed', '[library-remove] banner_choice_cleanup_failed')
    })
    return true
  }

  private handleAddToLibrary(showFeedback: boolean = true, categoryIds: string[] = []): boolean {
    if (!this.canAddCurrentMangaToLibrary()) {
      return false
    }
    if (this.libraryStore === undefined) {
      this.feedbackText = s('manga_detail_library_unavailable')
      this.showToast(s('manga_detail_library_unavailable'))
      return false
    }
    const manga = this.manga
    if (manga === undefined) {
      return false
    }
    const comicId = this.currentComicId()
    try {
      if (this.libraryStore.getComicSummary(comicId) !== undefined) {
        // A sync may add this work while the picker is open. Apply only the
        // user's checked categories to the latest record.
        editComicCategoriesAndPersistLibraryStore(this.libraryStore, this.libraryPersistenceService,
          [comicId], categoryIds, [])
      } else {
        const comic = this.chrome.suwayomi?.comic ?? comicFromSourceManga(manga, this.chapters, comicId)
        if (comic.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE) comic.categoryIds = []
        if (categoryIds.length > 0) {
          const selected = this.libraryStore.listCustomCategories().filter((category: CustomLibraryCategory): boolean =>
            categoryIds.includes(category.id)).map((category: CustomLibraryCategory): string => category.id)
          if (selected.length > 0) comic.categoryIds = selected
        }
        if (this.sourceChaptersResolved) {
          setCompleteSourceChapterCatalog(comic, this.chapters.map((chapter: MangaChapterItem): string => chapter.id), Date.now())
        }
        if (this.libraryPersistenceService === undefined) {
          this.libraryStore.upsertComic(comic)
        } else {
          upsertComicAndPersistLibraryStore(this.libraryStore, this.libraryPersistenceService, comic)
        }
      }
      this.activeLibraryComicId = comicId
      this.bookmarkFeedback((): void => { this.isInLibrary = true })
      manga.isInLibrary = true
      // A source item becomes a normal shelf/history item only after this
      // explicit user action. Keep its existing progress, but remove the
      // transient-source metadata so History cannot render it twice.
      this.readerSessionStore.removeSourceHistory(comicId)
      this.onLibraryChanged()
      if (showFeedback) this.showToast(s('common_added_to_library'))
      return true
    } catch (error) {
      void error
      DiagnosticLogger.error('manga_detail_page', 'add_to_library_failed', '[manga-detail] step=add_to_library_failed reason=library_persist')
      this.feedbackText = s('common_add_to_library_failed')
      this.showToast(s('common_add_to_library_failed'))
      return false
    }
  }

  private async handleStartReading(): Promise<void> {
    const chapterId = this.primaryReadChapterId()
    if (chapterId === undefined) {
      if (this.serverInstall) {
        await this.installServerSource((): void => { void this.handleStartReading() })
        return
      }
      // A synced work can have a saved location without a local catalogue.
      // Keep the existing recovery route reachable before a chapter can open.
      if (this.missingSourceName.length > 0) {
        this.promptMissingSourceRecovery()
        return
      }
      this.showToast(s('manga_detail_no_readable_chapters'))
      return
    }
    this.openDetailChapter(chapterId, true)
  }

  private async handleOpenChapter(chapterId: string): Promise<void> {
    if (chapterId.trim().length === 0) {
      return
    }
    this.openDetailChapter(chapterId, false)
  }

  private openDetailChapter(chapterId: string, fromButton: boolean, bookmark?: PageBookmark): void {
    if (this.chrome.suwayomi) this.applyChapterStatesToCurrent()
    if (this.chrome.suwayomi && !this.chapters.some((row: MangaChapterItem): boolean => row.id === chapterId)) {
      this.showToast(s('suwayomi_missing_chapter'))
      return
    }
    const useWorkResumePoint = fromButton && this.progressChapterId() === chapterId
    const comicId = this.currentComicId()
    // A direct choice to reread keeps read status and bookmarks, but opens
    // on page one. The work's continue action still honors its saved page.
    const intent: ReaderChapterOpenIntent = !useWorkResumePoint && this.readerSessionStore.isChapterRead(comicId, chapterId)
      ? 'start' : 'resume'
    if (this.chrome.suwayomi) {
      this.openServerChapter(this.chrome.suwayomi, chapterId, intent, fromButton, bookmark)
      return
    }
    const transientRequest = this.isInLibrary ? undefined : this.sourceReaderSessionRequest(chapterId)
    if (transientRequest !== undefined) {
      this.onOpenSourceReader(transientRequest, intent, fromButton, bookmark)
      return
    }
    this.onOpenReader(comicId, chapterId, intent, fromButton, bookmark)
  }

  private sourceReaderSessionRequest(chapterId: string): SourceReaderSessionRequest | undefined {
    const manga = this.manga
    if (manga === undefined) {
      return undefined
    }
    const sourceId = manga.sourceId?.trim()
    const mangaId = manga.id.trim()
    const title = manga.title.trim()
    const resolvedChapterId = chapterId.trim()
    if (sourceId === undefined || sourceId.length === 0 || mangaId.length === 0 || title.length === 0 || resolvedChapterId.length === 0) {
      return undefined
    }
    // This event hands off a detached catalog. Reading the raw array here
    // avoids observing every chapter again during the opening gesture.
    const rows = UIUtils.getTarget(this.chapters)
    const chapterIds = rows.map((chapter: MangaChapterItem): string => chapter.id)
    if (!chapterIds.includes(resolvedChapterId)) {
      return undefined
    }
    const request: SourceReaderSessionRequest = {
      comicId: this.currentComicId(),
      sourceId,
      mangaId,
      mangaUrl: manga.url,
      title,
      readingFormat: readerFormatFromTags(manga.tags),
      chapterId: resolvedChapterId,
      chapterIds,
      chapterTitles: rows.map((chapter: MangaChapterItem): string => chapter.title),
      chapters: rows.map((chapter: MangaChapterItem): ReaderChapterDescriptor => cloneReaderChapterDescriptor(chapter)),
      chaptersResolved: this.sourceChaptersResolved,
    }
    const coverUri = manga.coverUrl?.trim()
    if (coverUri !== undefined && coverUri.length > 0) {
      request.coverUri = coverUri
    }
    const sourceName = manga.sourceName?.trim()
    if (sourceName !== undefined && sourceName.length > 0) {
      request.sourceName = sourceName
    }
    return request
  }

  private canCheckLocalLibraryRefresh(): boolean {
    const comic = this.libraryStore?.getComicSummary(this.currentComicId())
    return comic !== undefined &&
      (comic.sourceKind === ComicSourceKind.LOCAL_ARCHIVE ||
        (comic.sourceKind === ComicSourceKind.LOCAL_FOLDER &&
          (comic.localImportOrigin?.kind === 'images' || canRescanLocalLibraryFolder())))
  }

  private async checkLocalLibraryRefreshNow(): Promise<void> {
    if (this.localRefreshBusy) {
      return
    }
    const libraryStore = this.libraryStore
    const comic = libraryStore?.getComicSummary(this.currentComicId())
    if (libraryStore === undefined || comic === undefined) {
      this.localRefreshText = s('manga_detail_local_refresh_unavailable')
      this.showToast(this.localRefreshText)
      return
    }
    this.localRefreshBusy = true
    this.localRefreshText = s('manga_detail_local_refresh_checking')
    try {
      if (comic.sourceKind === ComicSourceKind.LOCAL_FOLDER && comic.localImportOrigin?.kind !== 'images') {
        const actionResult = await this.onRefreshLocalFolder(comic.id)
        if (actionResult === undefined) {
          throw new Error('local_folder_rescan_unavailable')
        }
        if (actionResult.scannedRootCount > 0) {
          this.loadLocalOrMissingManga(comic.id)
        }
        this.localRefreshText = formatLocalLibraryFolderRescanActionResult(actionResult)
        this.showToast(this.localRefreshText)
        if (actionResult.status === 'reselect_required') {
          this.onOpenImportRequested()
        }
        return
      }
      const result: LocalLibraryRefreshComicResult =
        await new LocalLibraryRefreshService(libraryStore,
          this.getUIContext().getHostContext() as common.UIAbilityContext).checkLocalComicRefresh(comic)
      if (!this.chrome.visible || this.currentComicId() !== comic.id) return
      this.localRefreshText = result.message
      console.info(`[LocalLibraryRefresh] step=detail_check status=${result.status} chapters=${result.previousChapterCount} pages=${result.previousPageCount} missingPages=${result.missingPageCount}`)
      this.showToast(result.message)
    } catch (_error) {
      this.localRefreshText = s('manga_detail_local_refresh_unavailable')
      DiagnosticLogger.warn('manga_detail_page', 'detail_check_failed', '[LocalLibraryRefresh] step=detail_check_failed failed=true reason=local_refresh')
      this.showToast(this.localRefreshText)
    } finally {
      this.localRefreshBusy = false
    }
  }

  private batchDownloadChapterIds(chapterIds: string[], mode: ChapterBatchDownloadMode): string[] {
    const targets = new Set(chapterIds)
    const catalogue = this.chrome.suwayomi?.downloaded ?? this.chrome.suwayomi?.savedChapters
    return UIUtils.getTarget(this.chapters).filter((chapter: MangaChapterItem): boolean => {
      if (catalogue && !catalogue.has(chapter.id)) return false
      if (!targets.has(chapter.id) || chapter.isDownloaded || chapter.downloadStatus === 'queued' ||
        chapter.downloadStatus === 'downloading' || chapter.downloadStatus === 'waiting_wifi' ||
        chapter.downloadStatus === 'paused' || chapter.downloadStatus === 'waiting_network' ||
        chapter.downloadStatus === 'canceling') return false
      return mode !== ChapterBatchDownloadMode.FAILED_ONLY || chapter.downloadStatus === 'failed' ||
        chapter.downloadStatus === 'partial' || chapter.downloadStatus === 'blocked'
    }).map((chapter: MangaChapterItem): string => chapter.id)
  }

  private downloadActionTitle(): string {
    return s(this.chrome.suwayomi ? 'chapter_list_selection_download' : 'manga_detail_action_download_chapter')
  }

  private confirmDownloadFilteredChapters(chapterIds: string[], mode: ChapterBatchDownloadMode,
    scope: ChapterBatchScope = ChapterBatchScope.FILTERED): void {
    const targets = this.batchDownloadChapterIds(chapterIds, mode)
    if (targets.length === 0) {
      this.showToast(s('manga_detail_no_matching_chapters'))
      return
    }
    const title = scope === ChapterBatchScope.SELECTED ? this.downloadActionTitle() :
      mode === ChapterBatchDownloadMode.FAILED_ONLY ? s('chapter_list_menu_retry_failed') :
      s('chapter_list_menu_download_filtered')
    this.getUIContext().showAlertDialog(komaAlertOptions({
      title,
      message: this.formatString('downloads_confirm_chapters', [targets.length]),
      autoCancel: true,
      primaryButton: { value: s('common_cancel'), action: () => {} },
      secondaryButton: { value: this.downloadActionTitle(),
        action: () => { void this.requestDownloads(targets) } },
    }))
  }

  private async requestDownloads(chapterIds: string[]): Promise<void> {
    if (this.downloadBusy || !this.chrome.chapterDownloadAvailable || chapterIds.length === 0) return
    const work = this.chrome.suwayomi
    if (work && !this.libraryStore?.getComicSummary(work.comicId)) {
      if (!work.comic) return
      this.confirmServerChange(this.downloadActionTitle(), s('downloads_add_to_library_prompt'), (): void => {
        if (this.handleAddToLibrary(false)) void this.requestDownloads(chapterIds)
      }, false)
      return
    }
    const comicId = this.currentComicId()
    this.downloadBusy = true
    const requestedAt = Date.now()
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      const storageBase = await ensureKomaContentStorageBase(context)
      const storageReadyAt = Date.now()
      await OfflineDownloadService.ensureQueueInitialized(storageBase, komaRuntimeStorageKey(context))
      const queueReadyAt = Date.now()
      if (!this.chrome.visible || comicId !== this.currentComicId()) return
      if (work && !this.applyChapterStatesToCurrent()) {
        this.showToast(s('library_download_enqueue_failed'))
        return
      }
      const catalogue = work?.downloaded ?? work?.savedChapters
      if (work && (this.chrome.suwayomi !== work ||
        (catalogue && chapterIds.some((key: string): boolean => !catalogue.has(key))))) {
        this.showToast(s('suwayomi_missing_chapter'))
        return
      }
      const manga = this.manga
      let shelved = this.libraryStore?.getComic(comicId)
      if (work && work.comic && shelved && this.libraryStore) {
        const next = suwayomiShelfForDownload(shelved, work.comic, chapterIds)
        if (next !== shelved) {
          if (this.libraryPersistenceService) {
            upsertComicAndPersistLibraryStore(this.libraryStore, this.libraryPersistenceService, next)
          } else this.libraryStore.upsertComic(next)
          shelved = next
          this.onLibraryChanged()
        }
      }
      const comic = shelved ?? (manga?.sourceId !== undefined
        ? comicFromSourceManga(manga, this.chapters.filter((chapter: MangaChapterItem): boolean =>
          chapterIds.includes(chapter.id)), comicId) : undefined)
      if (comic === undefined) {
        this.showToast(s('library_download_enqueue_failed'))
        return
      }
      const queue = this.downloadQueue()
      const count = queue.requestChapters(comic, chapterIds, shelved === undefined,
        shelved === undefined ? publicSourceWorkUri(comic.sourceRuntimeId, comic.sourcePath) : undefined)
      const enqueuedAt = Date.now()
      this.applyChapterStatesToCurrent()
      DiagnosticLogger.info('downloads', 'detail_request_committed',
        `[Downloads] step=detail_request_committed chapters=${count} storageMs=${storageReadyAt - requestedAt} ` +
          `initializeMs=${queueReadyAt - storageReadyAt} enqueueMs=${enqueuedAt - queueReadyAt} ` +
          `repaintMs=${Date.now() - enqueuedAt}`)
      if (count === 0) {
        this.showToast(s('manga_detail_no_matching_chapters'))
        return
      }
      const wait = downloadBlockedReason(queue.loadPreferences())
      this.showToast(wait === 'paused' ? s('downloads_status_paused') :
        wait === 'offline' ? s('downloads_status_waiting_network') :
          wait === 'wifi_only' ? s('downloads_status_waiting_wifi') : this.formatString('library_download_enqueued', [count]))
    } catch (error) {
      DiagnosticLogger.exception('manga_detail_page', 'detail_enqueue_failed', error as Error)
      this.showToast(s('library_download_enqueue_failed'))
    } finally {
      this.downloadBusy = false
    }
  }

  private confirmRemoveChapterDownload(chapterId: string, cancel: boolean): void {
    const chapter = this.chapters.find((item: MangaChapterItem): boolean => item.id === chapterId)
    this.getUIContext().showAlertDialog(komaAlertOptions({
      title: s(cancel ? 'downloads_cancel_task' : 'downloads_remove_title'),
      message: this.formatString(cancel ? 'downloads_cancel_message' : 'downloads_remove_message',
        [chapter?.title ?? chapterId]),
      autoCancel: true,
      primaryButton: { value: s('common_cancel'), action: () => {} },
      secondaryButton: { value: s('common_confirm'), fontColor: ThemeConstants.DANGER,
        action: () => { void this.removeChapterDownload(chapterId, cancel) } },
    }))
  }

  private async removeChapterDownload(chapterId: string, cancel: boolean): Promise<void> {
    try {
      await this.downloadQueue().deleteChapterDownload(this.currentComicId(), chapterId)
      this.applyChapterStatesToCurrent()
      this.showToast(s(cancel ? 'downloads_task_canceled' : 'downloads_toast_removed'))
    } catch (error) {
      DiagnosticLogger.exception('manga_detail_page', 'detail_download_remove_failed', error as Error)
      this.showToast(s('downloads_toast_remove_failed'))
    }
  }

  private downloadUnreadChapterIds(limit?: number): string[] {
    // Keep duplicate identifiers and their display order for "all unread".
    // Only the next few downloads follow the reading order. Resolve the
    // source direction and user sort once per menu, never across openings.
    const chapters = UIUtils.getTarget(this.chapters)
    const unread: string[] = []
    for (const chapter of chapters) {
      if (!chapter.isRead) unread.push(chapter.id)
    }
    const eligible = new Set(this.batchDownloadChapterIds(unread, ChapterBatchDownloadMode.NOT_DOWNLOADED))
    const ids: string[] = []
    if (limit === undefined) {
      for (const chapter of chapters) {
        if (eligible.has(chapter.id)) ids.push(chapter.id)
      }
      return ids
    }
    return this.nextUnreadChapterIds(eligible, limit)
  }

  private nextUnreadChapterIds(eligible: Set<string>, limit: number): string[] {
    const chapters = UIUtils.getTarget(this.chapters)
    const ids: string[] = []
    if (eligible.size === 0 || limit <= 0) return ids
    const sourceOrder = sourceChapterOrderFor(this.manga?.sourceId)
    const sort = chapterReadingSortFor(this.currentComicId())
    for (let index = 0; index < limit && eligible.size > 0; index++) {
      const chapter = firstReaderChapter(chapters, sourceOrder, (id: string): boolean => !eligible.has(id), sort)
      if (chapter === undefined) break
      ids.push(chapter.id)
      eligible.delete(chapter.id)
    }
    return ids
  }

  private serverDownloadMenuGroups(work: SuwayomiWork): KomaMenuGroup[] {
    const chapters = UIUtils.getTarget(this.chapters).filter((c: MangaChapterItem): boolean => work.downloaded?.has(c.id) === true)
    const unread = chapters.filter((c: MangaChapterItem): boolean => !c.isRead)
    const remaining = unread.filter((c: MangaChapterItem): boolean => work.downloaded?.get(c.id) === false).length
    const request = (unreadOnly: boolean, limit?: number): void => {
      const keys = (unreadOnly ? unread : chapters).map((chapter: MangaChapterItem): string => chapter.id)
      void this.confirmServerDownloads(work, keys, undefined, unreadOnly, limit)
    }
    const items: KomaMenuAction[] = [
      { label: s('downloads_next_unread_one'), isEnabled: remaining > 0,
        action: () => { request(true, 1) } },
    ]
    if (remaining > 1) {
      const count = Math.min(remaining, 5)
      items.push({ label: this.formatString('downloads_next_unread_many', [count]), action: () => { request(true, count) } })
    }
    items.push({ label: s('library_download_unread'), isEnabled: remaining > 0, action: () => { request(true) } })
    items.push({ label: s('library_download_all'),
      isEnabled: chapters.some((c: MangaChapterItem): boolean => work.downloaded?.get(c.id) === false),
      action: () => { request(false) } })
    items.push({ label: s('chapter_list_menu_enter_selection'), isEnabled: chapters.length > 0,
      action: () => { this.chapterPresentation.setSelectionMode(true, this.getUIContext()) } })
    items.push({ label: s('suwayomi_manage_downloads'),
      action: () => { this.serverAction(MangaDetailTitleAction.SERVER_QUEUE, work) } })
    return [{ id: 'server-downloads', items }]
  }

  private detailDownloadMenuGroups(): KomaMenuGroup[] {
    const next = this.downloadUnreadChapterIds(5)
    const items: KomaMenuAction[] = [
      { label: s('downloads_next_unread_one'), isEnabled: next.length > 0,
        action: () => { void this.requestDownloads(next.slice(0, 1)) } },
    ]
    if (next.length > 1) {
      items.push({ label: this.formatString('downloads_next_unread_many', [next.length]),
        action: () => { void this.requestDownloads(next) } })
    }
    items.push({ label: s('library_download_unread'), isEnabled: next.length > 0, action: () => {
      this.confirmDownloadFilteredChapters(this.downloadUnreadChapterIds(), ChapterBatchDownloadMode.NOT_DOWNLOADED,
        ChapterBatchScope.SELECTED)
    } })
    items.push({ label: s('chapter_list_menu_enter_selection'),
      action: () => { this.chapterPresentation.setSelectionMode(true, this.getUIContext()) } })
    items.push({ label: s('route_downloads_title'), action: () => { RouterHelper.pushDownloads() } })
    return [{ id: 'detail-downloads', items }]
  }

  private readingSourceIdentity(): SyncReadingSource | undefined {
    const manga = this.manga
    if (manga?.sourceId === undefined) return undefined
    return { source: manga.sourceId, work: manga.id }
  }

  private markChapterReadState(chapterId: string, isRead: boolean): void {
    if (chapterId.trim().length === 0) {
      return
    }
    const result = this.readerSessionStore.commitChapterReadStates([{ comicId: this.currentComicId(), chapterId, isRead }],
      this.readingSourceIdentity())
    if (!result.committed) {
      this.showToast(s('reader_progress_save_failed'))
      return
    }
    this.applyChapterStatesToCurrent()
    this.onReadingStateChanged(this.currentComicId())
    if (isRead) {
      this.syncMarkedReadTrackerProgress([chapterId])
    }
    this.showToast(isRead ? s('manga_detail_marked_read') : s('manga_detail_marked_unread'))
  }

  private confirmMarkFilteredChaptersReadState(chapterIds: string[], isRead: boolean,
    scope: ChapterBatchScope = ChapterBatchScope.FILTERED): void {
    if (this.manga === undefined) {
      return
    }
    const targetIds = Array.from(new Set<string>(chapterIds))
      .filter((chapterId: string): boolean => chapterId.trim().length > 0)
    if (scope !== ChapterBatchScope.FILTERED && targetIds.length === 0) {
      return
    }
    const title = scope === ChapterBatchScope.PREVIOUS ? s('chapter_list_menu_mark_previous_read')
      : scope === ChapterBatchScope.SELECTED
      ? this.formatString(isRead ? 'chapter_list_menu_mark_selected_read' : 'chapter_list_menu_mark_selected_unread', [targetIds.length])
      : isRead ? s('chapter_list_menu_mark_filtered_read') : s('chapter_list_menu_mark_filtered_unread')
    const message = this.formatString(scope === ChapterBatchScope.PREVIOUS
      ? 'manga_detail_mark_previous_read_confirm' : scope === ChapterBatchScope.SELECTED
      ? (isRead ? 'manga_detail_mark_selected_read_confirm' : 'manga_detail_mark_selected_unread_confirm')
      : (isRead ? 'manga_detail_mark_filtered_read_confirm' : 'manga_detail_mark_filtered_unread_confirm'), [targetIds.length])
    if (targetIds.length === 0) {
      this.getUIContext().showAlertDialog(komaAlertOptions({
        title,
        message,
        autoCancel: true,
        confirm: { value: s('common_confirm'), action: () => {} },
      }))
      return
    }
    this.getUIContext().showAlertDialog(komaAlertOptions({
      title,
      message,
      autoCancel: true,
      primaryButton: { value: s('common_cancel'), action: () => {} },
      secondaryButton: {
        value: s('common_confirm'),
        action: () => {
          this.markChaptersReadState(targetIds, isRead)
        },
      },
    }))
  }

  private markChaptersReadState(chapterIds: string[], isRead: boolean): void {
    const targetIds = chapterIds.filter((chapterId: string): boolean => chapterId.trim().length > 0)
    if (targetIds.length === 0) {
      this.showToast(s('manga_detail_no_markable_chapters'))
      return
    }
    const comicId = this.currentComicId()
    const result = this.readerSessionStore.commitChapterReadStates(
      targetIds.map((chapterId: string): ChapterReadMutation => ({ comicId, chapterId, isRead })),
      this.readingSourceIdentity(),
    )
    if (!result.committed) {
      this.showToast(s('reader_progress_save_failed'))
      return
    }
    const changedCount = result.changedCount
    this.applyChapterStatesToCurrent()
    this.onReadingStateChanged(comicId)
    if (isRead) {
      this.syncMarkedReadTrackerProgress(targetIds)
    }
    this.showToast(isRead
      ? this.formatString('manga_detail_marked_count_read', [changedCount])
      : this.formatString('manga_detail_marked_count_unread', [changedCount]))
  }

  private trackerSyncSkippedText(reason: TrackerProgressSyncReason | undefined): string {
    if (reason === 'mapping_missing') {
      return s('manga_detail_tracker_sync_mapping_missing')
    }
    if (reason === 'auto_sync_disabled') {
      return s('manga_detail_tracker_sync_disabled')
    }
    if (reason === 'chapter_progress_unknown') return s('manga_detail_tracker_sync_no_progress')
    if (reason === 'strategy_not_due') {
      return s('manga_detail_tracker_sync_not_due')
    }
    return s('manga_detail_tracker_sync_failed')
  }

  @Monitor('chrome.visible', 'manga')
  private refreshTrackingWhenVisible(): void {
    if (this.chrome.visible && this.manga !== undefined) void this.refreshTrackingAvailability()
  }

  private async refreshTrackingAvailability(): Promise<void> {
    const comicId = this.currentComicId()
    try {
      const preferences = await this.trackingStore().loadComicPreferences(comicId)
      if (!this.chrome.visible || comicId !== this.currentComicId()) return
      this.applyTrackingPreferences(preferences, comicId)
    } catch (_) {
      // A failed background read leaves the last known button state intact.
    }
  }

  private trackingButtonHighlighted(): boolean {
    // Account availability opens the sheet; only this manga's binding lights the button.
    const comicId = this.currentComicId()
    return this.trackingMappings.some((mapping: ComicTrackerMapping): boolean =>
      mapping.comicId === comicId && mapping.mappingState === 'confirmed' && mapping.userConfirmed)
  }

  private async openTrackingSheet(): Promise<void> {
    if (this.trackerMappingBusy || !this.trackingSheet.canOpen) return
    const comicId = this.currentComicId()
    this.trackerMappingBusy = true
    try {
      const preferences = await this.trackingStore().loadComicPreferences(comicId)
      if (!this.chrome.visible || comicId !== this.currentComicId()) return
      this.applyTrackingPreferences(preferences, comicId)
      this.trackingSearchProvider = undefined
      this.trackingBodyHeight = 0
      this.trackingSheet.open()
      void this.loadBoundTrackingStates()
    } catch (_) {
      this.showToast(s('tracker_message_load_failed'))
    } finally {
      this.trackerMappingBusy = false
    }
  }

  private trackingStore(): TrackerPreferencesStore {
    return new TrackerPreferencesStore(this.getUIContext().getHostContext() as common.UIAbilityContext, new AssetStoreTrackerCredentialSecretStore())
  }

  private trackingMapping(providerId: TrackerProviderId): ComicTrackerMapping | undefined {
    return this.trackingMappings.find((mapping: ComicTrackerMapping): boolean => mapping.providerId === providerId)
  }

  @Computed
  private get trackingVisibleProviders(): TrackerProviderConfig[] {
    return TRACKER_PROVIDER_CONFIGS.filter((provider: TrackerProviderConfig): boolean =>
      this.trackingProviderConnected(provider.providerId) || this.trackingMapping(provider.providerId)?.mappingState === 'confirmed' ||
      this.trackingMapping(provider.providerId)?.mappingState === 'candidate')
      .sort((left: TrackerProviderConfig, right: TrackerProviderConfig): number =>
        Number(this.trackingMapping(right.providerId)?.mappingState === 'confirmed') -
        Number(this.trackingMapping(left.providerId)?.mappingState === 'confirmed'))
  }

  private trackingProviderConnected(providerId: TrackerProviderId): boolean {
    return this.trackingProviders.some((provider: TrackerProviderConfig): boolean => provider.providerId === providerId)
  }

  private trackingSyncService(): TrackerProgressSyncService {
    return new TrackerProgressSyncService(this.getUIContext().getHostContext() as common.UIAbilityContext)
  }

  private applyTrackingPreferences(preferences: TrackerComicPreferences, comicId: string): void {
    this.trackingProviders = TRACKER_PROVIDER_CONFIGS.filter((provider: TrackerProviderConfig): boolean =>
      preferences.accounts.some(account => account.providerId === provider.providerId && account.status === 'connected'))
    this.trackingMappings = preferences.comicMappings.filter((mapping: ComicTrackerMapping): boolean =>
      mapping.comicId === comicId)
    const keys = new Map<TrackerProviderId, string>()
    const cached = new Map<TrackerProviderId, TrackerProgressSyncResult>()
    this.trackingProviders.forEach((provider: TrackerProviderConfig): void => {
      const id = provider.providerId
      const mapping = this.trackingMapping(id)
      const account = preferences.accounts.find(item => item.providerId === id && item.status === 'connected')
      if (mapping?.mappingState !== 'confirmed' || account?.credentialAccountKey === undefined) return
      const key = JSON.stringify([comicId, account.credentialAccountKey, mapping.providerTitleId, mapping.createdAt])
      keys.set(id, key)
      const state = this.trackingRemoteStates.get(id)
      if (this.trackingCacheKeys.get(id) === key && state !== undefined) cached.set(id, state)
    })
    this.trackingCacheKeys = keys
    this.trackingRemoteStates = cached
  }

  private async loadBoundTrackingStates(): Promise<void> {
    const comicId = this.currentComicId()
    const service = this.trackingSyncService()
    await Promise.all(this.trackingProviders.map(async (provider: TrackerProviderConfig): Promise<void> => {
      const id = provider.providerId
      const key = this.trackingCacheKeys.get(id)
      if (key === undefined || this.trackingRefreshes.get(id) === key) return
      const cached = this.trackingRemoteStates.get(id)
      this.trackingRefreshes.set(id, key)
      try {
        const result = await service.pullReadingProgress(comicId, Date.now(), id)
        // A refresh can finish after the sheet closes. Keep it for reopening,
        // but do not replace a newer edit or a different binding's state.
        if (result.status !== 'failed' && comicId === this.currentComicId() &&
          this.trackingCacheKeys.get(id) === key && this.trackingRemoteStates.get(id) === cached) {
          this.setTrackingRemoteState(id, result)
        }
      } catch (_) {
        // Retain the last known values when the website is unavailable.
      } finally {
        if (this.trackingRefreshes.get(id) === key) this.trackingRefreshes.delete(id)
      }
    }))
  }

  private setTrackingRemoteState(providerId: TrackerProviderId, state: TrackerProgressSyncResult): void {
    const next = new Map<TrackerProviderId, TrackerProgressSyncResult>(this.trackingRemoteStates)
    next.set(providerId, state)
    this.trackingRemoteStates = next
  }

  private trackingStatusLabel(providerId: TrackerProviderId): string {
    if (!this.trackingProviderConnected(providerId)) return s('tracker_status_disconnected')
    const state = this.trackingRemoteStates.get(providerId)
    if (state?.status !== 'synced') return ''
    if (state.completed) return s('manga_detail_tracker_finished')
    const status = state.providerStatus?.toLowerCase() ?? ''
    if (status === 'repeating' || status === 'rereading') return s('manga_detail_tracker_rereading')
    if (['current', 'reading'].includes(status) ||
      (providerId === 'bangumi' && status === '3') || (providerId === 'mangaupdates' && status === '0')) {
      return s('manga_detail_tracker_reading')
    }
    if (['planning', 'planned', 'plan_to_read'].includes(status) ||
      (providerId === 'bangumi' && status === '1') || (providerId === 'mangaupdates' && status === '1')) {
      return s('manga_detail_tracker_planned')
    }
    if (['paused', 'on_hold'].includes(status) || (providerId === 'bangumi' && status === '4')) {
      return s('manga_detail_tracker_paused')
    }
    if (status === 'dropped' || (providerId === 'bangumi' && status === '5')) return s('manga_detail_tracker_dropped')
    return s('manga_status_unknown')
  }

  private async saveTrackingProgress(provider: TrackerProviderConfig, progress: number | undefined,
    status?: string, fields?: TrackerEntryFields): Promise<void> {
    const providerId = provider.providerId
    const previous = this.trackingRemoteStates.get(providerId)
    if (this.trackerSyncBusy || previous?.status !== 'synced') return
    const comicId = this.currentComicId()
    const optimistic: TrackerProgressSyncResult = {
      status: 'synced',
      providerId,
      providerTitleId: previous.providerTitleId,
      providerProgress: progress ?? previous.providerProgress,
      providerStatus: status ?? previous.providerStatus,
      completed: status === undefined ? previous.completed : status === '2' || status.toLowerCase() === 'completed',
      volumes: fields?.volumes ?? previous.volumes,
      score: fields?.score ?? previous.score,
      startedAt: fields?.startedAt ?? previous.startedAt,
      completedAt: fields?.completedAt ?? previous.completedAt,
    }
    this.trackerSyncBusy = true
    // Apply the selected value before awaiting the website. Restore only this edit's snapshot.
    this.setTrackingRemoteState(providerId, optimistic)
    try {
      const result = await this.trackingSyncService().editComicProgress(comicId, providerId, progress, status, fields)
      if (result.status !== 'synced' ||
        (progress !== undefined && result.providerProgress !== progress) ||
        (status !== undefined && result.providerStatus?.toLowerCase() !== status.toLowerCase()) ||
        (fields?.volumes !== undefined && (result.volumes ?? 0) !== fields.volumes) ||
        (fields?.score !== undefined && (result.score ?? 0) !== fields.score) ||
        (fields?.startedAt !== undefined && result.startedAt !== fields.startedAt) ||
        (fields?.completedAt !== undefined && result.completedAt !== fields.completedAt)) {
        throw new Error('tracker_edit_failed')
      }
      if (comicId === this.currentComicId() && this.trackingRemoteStates.get(providerId) === optimistic) {
        this.setTrackingRemoteState(providerId, result)
      }
    } catch (_) {
      if (comicId === this.currentComicId() && this.trackingRemoteStates.get(providerId) === optimistic) {
        this.setTrackingRemoteState(providerId, previous)
        this.showToast(s('manga_detail_tracker_edit_failed'))
      }
    } finally {
      this.trackerSyncBusy = false
    }
  }

  private confirmTrackingUnbind(provider: TrackerProviderConfig): void {
    this.getUIContext().showAlertDialog(komaAlertOptions({
      title: s('manga_detail_tracker_unbind'), message: s('manga_detail_tracker_unbind_message'),
      primaryButton: { value: s('common_cancel'), action: () => {} },
      secondaryButton: { value: s('manga_detail_tracker_unbind'), fontColor: ThemeConstants.DANGER,
        action: () => { void this.unbindTrackingTitle(provider.providerId) } },
    }))
  }

  private async unbindTrackingTitle(providerId: TrackerProviderId): Promise<void> {
    if (this.trackerSyncBusy) return
    const comicId = this.currentComicId()
    this.trackerSyncBusy = true
    try {
      const preferences = await this.trackingSyncService().unbindComic(comicId, providerId)
      if (comicId === this.currentComicId()) this.applyTrackingPreferences(preferences, comicId)
    } catch (_) {
      this.showToast(s('manga_detail_tracker_stop_failed'))
    } finally {
      this.trackerSyncBusy = false
    }
  }

  private leaveTrackingSearch(): void {
    this.trackingAliases.cancel(this.trackingSearchChrome)
    this.trackingQueryRun++
    this.trackingQueryBusy = false
    this.trackingSelection = undefined
    this.trackingSearchProvider = undefined
  }

  @Monitor('trackingSheet.revision', 'chrome.visible')
  private cancelHiddenTrackingAliases(): void {
    if (!this.trackingSheet.isOpen || !this.chrome.visible) this.trackingAliases.cancel(this.trackingSearchChrome)
  }

  @Monitor('trackingSearchChrome.aliasRequestSeq')
  private requestTrackingAliases(): void {
    const provider = this.trackingSearchProvider
    const manga = this.manga
    if (!provider || !manga || this.trackerMappingBusy) return
    const visible = (): boolean => this.chrome.visible && this.trackingSheet.isOpen &&
      this.trackingSearchProvider === provider && this.manga === manga
    void this.trackingAliases.toggle(this.getUIContext(), { title: manga.title, author: manga.author },
      provider.providerId, this.trackingSearchChrome, visible, (): void => {
        this.trackingSettingsPending = true
        this.trackingSheet.requestClose()
      })
  }

  private startTrackingSearch(provider: TrackerProviderConfig): void {
    if (this.trackingSearchContent === undefined || this.trackingSearchContent.isDisposed()) {
      this.trackingSearchContent = new ComponentContent<SearchRouteChromeState>(this.getUIContext(),
        wrapBuilder<[SearchRouteChromeState]>(TrackerSearchTitleFieldContentBuilder), this.trackingSearchChrome)
    }
    const mapping = this.trackingMapping(provider.providerId)
    this.trackingSearchChrome.query = mapping?.providerTitle ?? this.manga?.title ?? ''
    this.trackingSearchProvider = provider
    const restored = this.manga && this.trackingAliases.restore({ title: this.manga.title, author: this.manga.author },
      provider.providerId, this.trackingSearchChrome)
    if (mapping?.mappingState === 'candidate') {
      const candidate: TrackerTitleSearchCandidate = {
        providerId: provider.providerId, providerTitleId: mapping.providerTitleId,
        title: mapping.providerTitle || this.manga?.title || provider.displayName,
      }
      this.trackingSearchMessage = ''
      this.trackingResults = [candidate]
      this.trackingSelection = candidate
      return
    }
    if (restored) this.trackingSearchChrome.submitQuery(this.trackingAliases.values[0])
    else void this.searchTrackingTitles()
  }

  @Monitor('trackingSearchChrome.queryChangeSeq')
  private onTrackingSearchQueryChange(): void {
    this.trackingAliases.cancel(this.trackingSearchChrome)
    this.trackingQueryRun++
    this.trackingQueryBusy = false
    this.trackingSelection = undefined
    this.trackingResults = []
    this.trackingSearchMessage = ''
  }

  @Monitor('trackingSearchChrome.querySubmitSeq')
  private onTrackingSearchQuerySubmit(): void {
    if (this.trackingSearchChrome.aliasLoading) this.trackingAliases.cancel(this.trackingSearchChrome)
    void this.searchTrackingTitles()
  }

  private async searchTrackingTitles(): Promise<void> {
    const provider = this.trackingSearchProvider
    const query = this.trackingSearchChrome.query.trim()
    if (provider === undefined || query.length === 0 || this.trackerMappingBusy) return
    this.trackingSelection = undefined
    this.trackingResults = []
    this.trackingSearchMessage = ''
    const run = ++this.trackingQueryRun
    this.trackingQueryBusy = true
    try {
      const result = await new TrackerMappingSearchService(this.getUIContext().getHostContext() as common.UIAbilityContext)
        .searchComicTitles(provider.providerId, query)
      if (run !== this.trackingQueryRun) return
      this.trackingResults = result ?? []
      this.trackingSearchMessage = result === undefined ? s('manga_detail_tracker_mapping_failed') :
        result.length === 0 ? s('manga_detail_tracker_mapping_not_found') : ''
    } catch (_) {
      if (run === this.trackingQueryRun) this.trackingSearchMessage = s('manga_detail_tracker_mapping_failed')
    } finally {
      if (run === this.trackingQueryRun) this.trackingQueryBusy = false
    }
  }

  private async bindTrackingTitle(): Promise<void> {
    const selected = this.trackingSelection
    if (selected === undefined || this.trackerMappingBusy || this.trackingSearchChrome.aliasLoading) return
    const comicId = this.currentComicId()
    const now = Date.now()
    this.trackerMappingBusy = true
    try {
      const local = this.localTrackerReadingProgress()
      const localProgress = local === undefined ? 0 : this.trackerProgressCount(local) ?? 0
      const result = await this.trackingSyncService().bindComic({
        comicId, providerId: selected.providerId, providerTitleId: selected.providerTitleId,
        providerTitle: selected.title, mappingState: 'confirmed', userConfirmed: true,
        createdAt: this.trackingMapping(selected.providerId)?.createdAt ?? now, updatedAt: now,
      }, localProgress)
      if (result.status !== 'synced') {
        this.showToast(s('manga_detail_tracker_start_failed'))
        return
      }
      await this.refreshTrackingAvailability()
      if (comicId !== this.currentComicId()) return
      this.setTrackingRemoteState(selected.providerId, result)
      this.leaveTrackingSearch()
    } catch (_) {
      this.showToast(s('manga_detail_tracker_start_failed'))
    } finally {
      this.trackerMappingBusy = false
    }
  }

  private localTrackerReadingProgress(): ReadingProgress | undefined {
    const comicId = this.currentComicId()
    const chapterFlags = this.readerSessionStore.chapterDisplayFlags(comicId)
    const markedIds = this.chapters.filter((chapter: MangaChapterItem): boolean =>
      chapterFlags(chapter.id)?.isRead === true).map((chapter: MangaChapterItem): string => chapter.id)
    // Resume location and completed chapters are stored independently.
    return this.latestTrackableMarkedReadProgress(markedIds) ?? this.currentReadingProgress()
  }

  private async syncTrackerProgressNow(providerId: TrackerProviderId): Promise<void> {
    if (this.trackerSyncBusy) {
      return
    }
    DiagnosticLogger.info('manga_detail_page', 'manual_tracker_upload', 'start provider=' + providerId)
    const progress = this.localTrackerReadingProgress()
    if (progress === undefined) {
      this.showToast(s('manga_detail_tracker_sync_no_local_reading'))
      return
    }
    this.trackerSyncBusy = true

    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      const result = await new TrackerProgressSyncService(context).pushReadingProgress(
        progress,
        this.allChapterIds(),
        'manual', Date.now(), providerId, this.trackerProgressCount(progress) ?? null,
      )
      DiagnosticLogger.info('manga_detail_page', 'manual_tracker_upload',
        `provider=${providerId} status=${result.status} reason=${result.reason ?? 'none'} queued=${result.queued === true}`)
      if (result.status === 'synced') {
        this.setTrackingRemoteState(providerId, result)
        this.showToast(s('manga_detail_tracker_sync_done'))
        return
      }
      if (result.queued === true) {
        this.showToast(s('manga_detail_tracker_sync_queued'))
        return
      }
      if (result.status === 'skipped') {
        this.showToast(this.trackerSyncSkippedText(result.reason))
        return
      }
      this.showToast(s('manga_detail_tracker_sync_failed'))
    } catch (_error) {
      DiagnosticLogger.warn('manga_detail_page', 'manual_progress', '[TrackerSync] step=manual_progress failed=true reason=manual_progress')
      this.showToast(s('manga_detail_tracker_sync_failed'))
    } finally {
      this.trackerSyncBusy = false
    }
  }

  private async pullTrackerProgressNow(providerId: TrackerProviderId): Promise<void> {
    if (this.trackerSyncBusy) {
      return
    }
    this.trackerSyncBusy = true
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      const result = await new TrackerProgressSyncService(context).pullReadingProgress(this.currentComicId(), Date.now(), providerId)
      console.info(`[TrackerSync] step=manual_pull_progress status=${result.status} reason=${result.reason ?? 'none'}`)
      if (result.status !== 'failed') this.setTrackingRemoteState(providerId, result)
      if (result.status === 'synced') {
        const count = result.providerProgress ?? 0
        const comicId = this.currentComicId()
        const matchingIds = this.chapters.filter((chapter: MangaChapterItem): boolean => {
          const number = chapter.chapterNumber
          return count > 0 && number !== undefined && Number.isFinite(number) && number > 0 && number <= count
        }).map((chapter: MangaChapterItem): string => chapter.id)
        const chapterFlags = this.readerSessionStore.chapterDisplayFlags(comicId)
        const targetIds = matchingIds.filter((id: string): boolean => chapterFlags(id)?.isRead !== true)
        if (targetIds.length === 0) {
          this.showToast(s(count <= 0 ? 'manga_detail_tracker_pull_empty' :
            matchingIds.length === 0 ? 'manga_detail_tracker_pull_no_match' : 'manga_detail_tracker_pull_up_to_date'))
          return
        }
        this.getUIContext().showAlertDialog(komaAlertOptions({
          title: s('manga_detail_menu_pull_tracker'),
          message: this.formatString('manga_detail_tracker_pull_confirm', [targetIds.length]),
          primaryButton: { value: s('common_cancel'), action: () => {} },
          secondaryButton: { value: s('common_confirm'), action: () => {
            if (comicId !== this.currentComicId()) return
            // Import only read facts. Keep the resume location and do not echo them back to trackers.
            const saved = this.readerSessionStore.commitChapterReadStates(
              targetIds.map((chapterId: string): ChapterReadMutation => ({ comicId, chapterId, isRead: true })),
              this.readingSourceIdentity())
            if (!saved.committed) {
              this.showToast(s('reader_progress_save_failed'))
              return
            }
            this.applyChapterStatesToCurrent()
            this.onReadingStateChanged(this.currentComicId())
            this.showToast(s('manga_detail_tracker_pull_done'))
          } },
        }))
        return
      }
      if (result.reason === 'remote_progress_missing') {
        this.showToast(s('manga_detail_tracker_pull_empty'))
        return
      }
      if (result.status === 'skipped') {
        this.showToast(this.trackerSyncSkippedText(result.reason))
        return
      }
      this.showToast(s('manga_detail_tracker_sync_failed'))
    } catch (_error) {
      DiagnosticLogger.warn('manga_detail_page', 'manual_pull_progress', '[TrackerSync] step=manual_pull_progress failed=true reason=manual_pull')
      this.showToast(s('manga_detail_tracker_sync_failed'))
    } finally {
      this.trackerSyncBusy = false
    }
  }

  private copyWasmBytes(entry: SourceRuntimeRegistryEntry): Uint8Array {
    const copy = new Uint8Array(entry.wasmBytes.byteLength)
    copy.set(entry.wasmBytes)
    return copy
  }

  private optionalSourceString(value: Object | string | number | boolean | null | undefined): string | undefined {
    if (typeof value !== 'string' || value.trim().length === 0) {
      return undefined
    }
    return value
  }

  private showToast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast(komaToastOptions({ message: message }))
    } catch (_err) {
    }
  }

  private visibleCoverUrl(manga: MangaDetail): string {
    void this.libraryRevision
    void this.workCoverRevision
    const comic = this.libraryStore?.getComicSummary(this.currentComicId())
    // #362: a collected work has one display owner. Route previews and cached
    // source details must not override the shelf's newer base or user cover.
    if (comic !== undefined) return comicDisplayCover(comic) ?? ''
    // A source can keep the opened preview stable while its detail cover
    // remains available to the source snapshot and shelf.
    const sourceId = manga.sourceId
    const policy = sourceId === undefined ? undefined : appSourceRuntimeRegistry.lookup(sourceId).entry?.websitePolicy
    if (sourceId !== undefined && policy?.preserveRouteCover === true) {
      const preview = this.validInitialRouteManga(sourceId, manga.id)?.coverUrl?.trim()
      const placeholder = policy.routeCoverPlaceholderSuffix
      if (preview && (placeholder === undefined || !preview.includes(placeholder))) return preview
    }
    return manga.coverUrl ?? ''
  }

  @Computed
  private get workCoverRevision(): number {
    void this.libraryRevision
    const comic = this.libraryStore?.getComicSummary(this.currentComicId())
    return comic === undefined ? 0 : this.libraryPageUpdates.workCoverRevision(comic.id, comic.sourceKind)
  }

  @Monitor('manga', 'libraryRevision', 'workCoverRevision', 'chrome.visible')
  private syncTransitionCoverSource(): void {
    const manga = this.manga
    if (manga === undefined) return
    const transition = connectMangaDetailTransition()
    const comic = this.libraryStore?.getComicSummary(this.currentComicId())
    let source: MangaDetailTransitionCoverSource
    if (comic !== undefined) {
      source = comicTransitionCoverSource(comic, transition.coverSource?.decodeMaxEdge ?? 320)
    } else {
      source = new MangaDetailTransitionCoverSource()
      source.uri = this.visibleCoverUrl(manga)
      source.sourceRuntimeId = manga.sourceId ?? ''
      source.sourceImageId = manga.sourceImageId ?? manga.id
      source.sourceMangaUrl = manga.url ?? ''
      // The server can own this work even when no local shelf row exists.
      // Match the rendered cover's identity so a normal return doesn't
      // mistake an unchanged server image for a newly selected cover.
      const work = this.chrome.suwayomi
      if (work && work.comicId === manga.id) {
        source.sourceKind = ComicSourceKind.SUWAYOMI_REMOTE
        source.remoteServerId = work.server
      }
      source.decodeMaxEdge = transition.coverSource?.decodeMaxEdge ?? 320
    }
    transition.setDetailCoverSource(this.params.transitionToken, source)
    if (this.chrome.visible) this.syncTitleActions()
  }

  private displayedManga(manga: MangaDetail): MangaDetail {
    const sourceName = this.chrome.suwayomi?.manga?.source?.name || manga.sourceName
    return {
      id: manga.id,
      title: manga.title,
      author: manga.author,
      artist: manga.artist,
      contentRating: manga.contentRating,
      description: manga.description,
      coverUrl: this.visibleCoverUrl(manga),
      status: manga.status,
      tags: manga.tags,
      sourceId: manga.sourceId,
      sourceImageId: manga.sourceImageId,
      // A Suwayomi work can be in the NAS catalogue without being on the phone's shelf.
      sourceName: this.chrome.suwayomi ? s('route_suwayomi_title') +
        (sourceName && sourceName !== 'Suwayomi' ? ' · ' + sourceName : '') :
        manga.sourceId === undefined ? s('tab_library') : sourceDisplayName(manga.sourceId, manga.sourceName ?? ''),
      chapterCount: this.chapters.length,
      isInLibrary: this.isInLibrary,
      url: manga.url,
    }
  }

  // Same-chapter turns keep the chapter ID and row state. The button reads
  // the progress revision directly so returning to this detail instance
  // refreshes its label without rebuilding the chapter list.
  @Computed
  private get readActionPresentation(): DetailReadActionPresentation {
    void this.readerProgressRevision
    void this.chrome.visible
    const chapterId = this.progressChapterId()
    if (chapterId === undefined) {
      return {
        label: s('common_start_reading'),
        chapterLabel: '',
        pageLabel: '',
      }
    }
    const chapter = this.chapters.find((item: MangaChapterItem): boolean => item.id === chapterId)
    const chapterLabel = chapter === undefined ? '' :
      (chapter.title.trim().replace(/\s+/g, ' ') || s('manga_detail_chapter_untitled'))
    let pageLabel = ''
    const comicId = this.currentComicId()
    const progress = this.readerSessionStore.getChapterProgress(comicId, chapterId)
    const comic = this.libraryStore?.getComicSummary(comicId)
    // The label needs only the saved count and page identities. Leave image
    // records, text overlays and other chapters to the reader.
    const chapterPages = comic === undefined ? undefined :
      this.libraryStore?.readResumeChapterPages(comic, chapterId, progress?.pageId !== undefined)
    const catalogChapter = comic !== undefined && chapterPages !== undefined &&
      (chapterPages.hasPages || chapterPagesAreLocalOffline(comic.sourceKind)) ? chapterPages : undefined
    const totalPages = catalogChapter?.pageCount ?? progress?.totalPages ?? 0
    if (totalPages > 0) {
      const pageIndex = progress === undefined ? 0 : readingProgressPageIndex(progress, totalPages, catalogChapter?.pageIds)
      pageLabel = this.formatString('manga_detail_resume_page', [
        pageIndex + 1, totalPages,
      ])
    }
    return {
      label: s('library_continue_reading'),
      chapterLabel: chapterLabel,
      pageLabel: pageLabel,
    }
  }

  @Monitor('textLayout.layoutMotion')
  private settleTranslation(): void {
    if (this.textLayout.layoutMotion === 'off') {
      this.textMotion.reset()
      this.displayedText = this.textView
    }
  }

  private publishTranslation(view: DetailTranslationView, silent: boolean): void {
    if (silent || this.textLayout.layoutMotion === 'off') {
      this.textMotion.reset()
      this.textView = view
      this.displayedText = view
      return
    }
    // Input, cancellation and accessibility use the live session immediately.
    // Body and chips wait for the same transparent frame, including on retry.
    const ui = this.getUIContext()
    ui.animateTo(controlFeedback(), (): void => { this.textView = view })
    const shown = this.displayedText
    const changed = shown.showing !== view.showing || (view.showing && shown.result !== view.result)
    this.textMotion.change(ui, changed, (): void => { this.displayedText = view })
  }

  @Monitor('manga', 'chrome.visible', 'languageState.effectiveLocale')
  private syncTextTranslation(): void {
    if (!this.chrome.visible || !this.manga) {
      this.textMotion.reset()
      this.textSession.leave()
      return
    }
    this.updateTextTranslation('open')
  }

  private updateTextTranslation(action: 'open' | 'tap' | 'refresh'): void {
    const manga = this.manga
    if (!this.chrome.visible || !manga) return
    const description = manga.description ?? ''
    const tags = manga.tags?.slice() ?? []
    if (!description.trim() && !tags.length) {
      this.textSession.leave()
      this.publishTranslation({ loading: false, showing: false, model: '' }, true)
      return
    }
    const source = manga.sourceId ?? this.params.sourceId ?? ''
    const id = manga.sourceImageId || manga.id || this.currentComicId()
    const active = (): boolean => {
      const now = this.manga
      return this.chrome.visible && now !== undefined && (now.sourceId ?? this.params.sourceId ?? '') === source &&
        (now.sourceImageId || now.id || this.currentComicId()) === id && (now.description ?? '') === description &&
        JSON.stringify(now.tags ?? []) === JSON.stringify(tags)
    }
    void this.textSession.update(this.getUIContext().getHostContext() as common.UIAbilityContext,
      source, id, { description: description, tags: tags }, action,
      (view: DetailTranslationView): void => { this.publishTranslation(view, action === 'open') }, active)
      .catch((error: Error): void => {
        if (action !== 'open' && active()) textAiFailure(this.getUIContext(), error, this.onOpenTextAi)
      })
  }

  private sourceCommentsAvailable(scope: SourceCommentScope): boolean {
    const manga = this.manga
    return manga !== undefined && manga.sourceId !== undefined && (manga.sourceImageId?.length ?? 0) > 0 &&
      hasSourceComments(this.sourceRegistry, manga.sourceId, scope)
  }

  private openSourceComments(chapterId?: string, title?: string): void {
    const manga = this.manga
    if (this.commentsShown || manga?.sourceId === undefined || manga.sourceImageId === undefined ||
      !this.sourceCommentsAvailable(chapterId === undefined ? 'manga' : 'chapter')) return
    this.commentsTarget = { sourceId: manga.sourceId, mangaId: manga.sourceImageId,
      chapterId, subtitle: title || manga.title }
    this.commentsShown = true
  }

  // The approved Suwayomi row keeps both downloads visible, then tracking,
  // phone bookmark and server library (cloud). Do not collapse the destinations
  // into a shared toggle or derive the cloud state from the phone shelf.
  @Builder
  private ServerDownloadButton(work: SuwayomiWork) {
    KomaActionButton({
      componentId: this.serverDownloadButtonId,
      label: s('suwayomi_to_server_short'),
      kind: 'secondary',
      horizontalPadding: ThemeConstants.SPACE_XS,
      fill: true,
      compact: true,
      controlHeight: ThemeConstants.ACTION_CHIP_HEIGHT,
      isEnabled: !this.chapterPresentation.selectionMode && !work.busy && work.acceptsServerDownloads,
      action: () => {
        this.downloadMenu.open(this.getUIContext(), this.serverDownloadButtonId, () => this.serverDownloadMenuGroups(work),
          () => { DiagnosticLogger.warn('manga_detail_page', 'server_download_menu_open_failed', 'result=failed') })
      },
    })
  }

  @Builder
  private ServerBookmarkButton(work: SuwayomiWork) {
    KomaIconButton({
      icon: $r('sys.symbol.cloud'),
      accessibilityLabel: s(!work.manga ? 'suwayomi_library' :
        (work.manga.inLibrary ? 'suwayomi_membership' : 'suwayomi_add_library')),
      kind: work.manga?.inLibrary ? 'primary' : 'secondary',
      controlSize: ThemeConstants.ACTION_CHIP_HEIGHT,
      iconSize: ThemeConstants.FONT_SIZE_TITLE,
      iconWeight: FontWeight.Bold,
      isEnabled: !!work.manga && !work.busy && !this.favoriteCategoryPickerShown && !this.favoriteMatchesShown,
      action: () => {
        this.serverAction(work.manga?.inLibrary ? MangaDetailTitleAction.SERVER_CATEGORIES :
          MangaDetailTitleAction.SERVER_LIBRARY, work)
      },
    })
  }

  @Builder
  private SecondaryActions() {
    DetailSecondaryActions({
      sourceId: this.params.sourceId ?? '',
      workId: this.params.mangaId ?? this.manga?.id ?? '',
      ready: this.canAddCurrentMangaToLibrary(),
      foreground: this.chrome.visible && this.detailForeground.active,
      motionOff: this.textLayout.layoutMotion === 'off',
      gap: this.chrome.suwayomi ? ThemeConstants.SPACE_SM : ThemeConstants.SPACE_MD,
      server: !!this.chrome.suwayomi,
      fixedActions: (): void => { this.DownloadAndCommentActions() },
      libraryActions: (): void => { this.LibraryActions() },
    })
  }

  @Builder
  private DownloadAndCommentActions() {
    KomaActionButton({
      componentId: this.downloadButtonId,
      label: this.downloadActionTitle(),
      kind: 'secondary',
      icon: this.chrome.suwayomi ? undefined : $r('sys.symbol.arrow_down_to_line'),
      horizontalPadding: this.chrome.suwayomi ? ThemeConstants.SPACE_XS : undefined,
      fill: true,
      compact: true,
      controlHeight: ThemeConstants.ACTION_CHIP_HEIGHT,
      isEnabled: this.chrome.chapterDownloadAvailable && this.chapters.length > 0 && !this.downloadBusy &&
        (!this.chrome.suwayomi || !this.chapterPresentation.selectionMode),
      action: () => {
        // Attach to the native Button. A modifier on the custom component
        // wraps it and loses the layout weight used by this action row.
        this.downloadMenu.open(this.getUIContext(), this.downloadButtonId, () => this.detailDownloadMenuGroups(),
          () => { DiagnosticLogger.warn('manga_detail_page', 'download_menu_open_failed', 'result=failed') })
      },
    })
    if (this.chrome.suwayomi) {
      this.ServerDownloadButton(this.chrome.suwayomi)
    }
    if (this.sourceCommentsAvailable('manga')) {
      KomaIconButton({
        icon: $r('sys.symbol.topic_message'),
        accessibilityLabel: s('source_comments_manga'),
        kind: 'secondary',
        controlSize: ThemeConstants.ACTION_CHIP_HEIGHT,
        iconSize: ThemeConstants.FONT_SIZE_TITLE,
        iconWeight: FontWeight.Bold,
        action: () => { this.openSourceComments() },
      })
    }
  }

  @Builder
  private LibraryActions() {
    KomaIconButton({
      icon: $r('sys.symbol.arrow_2_circlepath'),
      kind: this.trackingButtonHighlighted() ? 'primary' : 'secondary',
      controlSize: ThemeConstants.ACTION_CHIP_HEIGHT,
      iconSize: ThemeConstants.FONT_SIZE_TITLE,
      iconWeight: FontWeight.Bold,
      isEnabled: !this.trackerMappingBusy,
      action: () => { void this.openTrackingSheet() },
    })
      .accessibilityText(s('settings_pane_tracking_title'))
    KomaIconButton({
      icon: this.isInLibrary ? $r('sys.symbol.bookmark_fill') : $r('sys.symbol.bookmark'),
      replaceIcon: true,
      kind: this.isInLibrary ? 'primary' : 'secondary',
      controlSize: ThemeConstants.ACTION_CHIP_HEIGHT,
      iconSize: ThemeConstants.FONT_SIZE_TITLE,
      // Match the adjacent tracking glyph's weight while the bookmark is outlined.
      iconWeight: this.isInLibrary ? FontWeight.Normal : FontWeight.Bold,
      accessibilityLabel: s(this.isInLibrary ? 'library_action_categories' : 'common_add_to_library'),
      action: () => { this.handleLibraryBookmark() },
    })
    if (this.chrome.suwayomi) {
      this.ServerBookmarkButton(this.chrome.suwayomi)
    }
  }

  private trackingSheetHeight(): number {
    const estimatedBody = Math.max(1, this.trackingProviders.length) * ThemeConstants.TITLE_BAR_HEIGHT
    const content = this.trackingBodyHeight > 0 ? this.trackingBodyHeight : estimatedBody
    const searchHeight = this.trackingSearchProvider === undefined ? 0 : SEARCH_TITLE_BOTTOM_HEIGHT
    const chrome = ThemeConstants.TITLE_BAR_HEIGHT + ThemeConstants.SPACE_MD + this.detailSafeArea.bottomAvoidHeight + searchHeight
    const limit = this.detailViewportHeight > 0 ?
      this.detailViewportHeight * DETAIL_PREVIEW_HEIGHT_RATIO : DETAIL_PREVIEW_HEIGHT_FALLBACK
    // The system clamps centered sheets to 90% of the window's short side.
    // Give the inner list the same bounds so the outer sheet cannot scroll its title away.
    const centeredLimit = this.trackingSheetType === SheetType.CENTER && this.detailContentWidth > 0
      ? Math.floor(Math.min(this.detailContentWidth, this.detailViewportHeight) * DETAIL_PREVIEW_LANDSCAPE_VIEWPORT_RATIO) : limit
    return Math.min(Math.ceil(content + chrome), limit, centeredLimit)
  }

  @Builder
  private TrackingSheet() {
    Column() {
      KomaModalScaffold({
        title: this.trackingSearchProvider?.displayName ??
          s('settings_pane_tracking_title'),
        titleSearch: this.trackingSearchChrome,
        keepScrollInContent: this.trackingSearchProvider !== undefined,
        titleBottom: this.trackingSearchProvider === undefined ? undefined : {
          builder: () => {},
          builderComponent: this.trackingSearchContent,
          height: SEARCH_TITLE_BOTTOM_HEIGHT,
          showType: BottomBuilderShowType.DIRECTLY_SHOW,
        },
        confirmLabel: this.trackingSearchProvider === undefined ? undefined : s('manga_detail_tracker_bind'),
        additionalActions: this.trackingSearchProvider ? [aliasAction(this.trackingSearchChrome, !this.trackerMappingBusy)] : [],
        confirmEnabled: this.trackingSelection !== undefined && !this.trackerMappingBusy && !this.trackingSearchChrome.aliasLoading,
        onClose: () => {
          if (this.trackerMappingBusy || this.trackerSyncBusy) return
          if (this.trackingSearchProvider !== undefined) this.leaveTrackingSearch()
          else this.trackingSheet.requestClose()
        },
        onConfirm: () => { void this.bindTrackingTitle() },
      }) {
        if (this.trackingSearchProvider !== undefined) {
          this.TrackingSearchContent()
        } else {
          ListItem() {
            Column({ space: ThemeConstants.SPACE_SM }) {
              if (this.trackingVisibleProviders.length === 0) {
                ConciseListRow({
                  title: s('manga_detail_tracker_mapping_account_missing'),
                  showChevron: true,
                  action: () => {
                    if (!this.trackingSheet.isOpen) return
                    this.trackingSheet.requestClose()
                    RouterHelper.pushTrackerSettings()
                  },
                })
              } else {
                GroupedListSection({ inModal: true }) {
                  ForEach(this.trackingVisibleProviders, (provider: TrackerProviderConfig, index: number) => {
                    this.TrackingProviderRow(provider)
                    if (index < this.trackingVisibleProviders.length - 1) ListDivider()
                  }, (provider: TrackerProviderConfig): string => provider.providerId)
                }
              }
            }
            .width('100%')
            .onSizeChange((_old: SizeOptions, size: SizeOptions): void => {
              const height = Math.ceil(Number(size.height))
              if (height > 0 && height !== this.trackingBodyHeight) this.trackingBodyHeight = height
            })
          }
        }
      }
    }
    // The sheet fits this measured root on tablets. The bottom detent uses the same height.
    .width('100%')
    .height(this.trackingSheetHeight())
  }

  @Builder
  private TrackingSearchContent() {
    ListItemGroup({ space: ThemeConstants.SPACE_SM }) {
      if (this.trackingAliases.values.length > 0) {
        ListItem() { TitleAliasRail({ chrome: this.trackingSearchChrome, search: this.trackingAliases }) }
          .transition(controlTransition())
      }
      if (this.trackingQueryBusy && this.trackingResults.length === 0) {
        ListItem() {
          Column() {
            LoadingProgress()
              .width(ThemeConstants.LOADING_SIZE_LARGE)
              .height(ThemeConstants.LOADING_SIZE_LARGE)
              .color(ThemeConstants.BRAND_PRIMARY)
          }
          .width('100%')
          .height(ThemeConstants.TITLE_BAR_HEIGHT)
          .alignItems(HorizontalAlign.Center)
          .justifyContent(FlexAlign.Center)
        }
      } else if (this.trackingSearchMessage === s('manga_detail_tracker_mapping_not_found')) {
        ListItem() {
          TitleAliasEmpty({ title: this.trackingSearchMessage, chrome: this.trackingSearchChrome,
            request: (): void => this.requestTrackingAliases() })
        }.transition(TransitionEffect.asymmetric(controlTransition(), TransitionEffect.IDENTITY))
      } else if (this.trackingSearchMessage.length > 0) {
        ListItem() {
          Text(this.trackingSearchMessage).fontColor(ThemeConstants.TEXT_SECONDARY)
            .width('100%').constraintSize({ minHeight: ThemeConstants.TITLE_BAR_HEIGHT }).textAlign(TextAlign.Center)
        }
      }
      ForEach(this.trackingResults, (result: TrackerTitleSearchCandidate) => {
        ListItem() {
          this.TrackingResultCard(result)
        }
      }, (result: TrackerTitleSearchCandidate): string => result.providerTitleId)
    }
    .onSizeChange((_old: SizeOptions, size: SizeOptions): void => {
      const height = Math.ceil(Number(size.height))
      if (height > this.trackingBodyHeight) this.trackingBodyHeight = height
    })
  }

  private trackingResultMetadata(result: TrackerTitleSearchCandidate): string {
    const details: string[] = []
    const format = result.format?.toLowerCase()
    if (format === 'manga') details.push(s('manga_detail_tracker_format_manga'))
    else if (format === 'one_shot' || format === 'oneshot') details.push(s('manga_detail_tracker_format_one_shot'))
    else if (result.format && !/^[a-z_]+$/i.test(result.format)) details.push(result.format)
    const status = result.status?.toLowerCase()
    if (status === 'finished' || status === 'finished_publishing') details.push(s('manga_status_completed'))
    else if (status === 'releasing' || status === 'currently_publishing' || status === 'current') {
      details.push(s('manga_status_ongoing'))
    } else if (status === 'hiatus') details.push(s('manga_status_hiatus'))
    else if (status === 'cancelled') details.push(s('manga_status_cancelled'))
    if (result.startYear && /^\d{4}$/.test(result.startYear)) details.push(result.startYear)
    if (result.chapterCount && result.chapterCount > 0) {
      details.push(this.formatString('manga_detail_tracker_chapter_count', [result.chapterCount]))
    }
    return details.join(' · ')
  }

  @Builder
  private TrackingResultCard(result: TrackerTitleSearchCandidate) {
    Column({ space: ThemeConstants.SPACE_SM }) {
      Row({ space: ThemeConstants.SPACE_SM }) {
        Stack({ alignContent: Alignment.Center }) {
          SymbolGlyph($r('sys.symbol.bookmark'))
            .fontSize(ThemeConstants.FONT_SIZE_TITLE)
            .fontColor([ThemeConstants.TEXT_TERTIARY])
          if (result.coverImageUrl?.startsWith('https://')) {
            CachedCoverImage({ uri: result.coverImageUrl })
              .width('100%').height('100%')
          }
        }
        .width(DETAIL_TRACKING_RESULT_COVER_WIDTH).height(DETAIL_TRACKING_RESULT_COVER_HEIGHT)
        .backgroundColor(ThemeConstants.COVER_PLACEHOLDER)
        .borderRadius(ThemeConstants.RADIUS_COVER)
        .clip(true)
        Column({ space: ThemeConstants.SPACE_XS }) {
          Text(result.title).fontSize(ThemeConstants.FONT_SIZE_TITLE).fontWeight(FontWeight.Medium)
            .fontColor(ThemeConstants.TEXT_PRIMARY).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (result.nativeTitle && result.nativeTitle !== result.title) {
            Text(result.nativeTitle).fontSize(ThemeConstants.FONT_SIZE_CAPTION)
              .fontColor(ThemeConstants.TEXT_SECONDARY).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          if (this.trackingResultMetadata(result).length > 0) {
            Text(this.trackingResultMetadata(result)).fontSize(ThemeConstants.FONT_SIZE_CAPTION)
              .fontColor(ThemeConstants.TEXT_SECONDARY).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        if (this.trackingSelection?.providerTitleId === result.providerTitleId) {
          SymbolGlyph($r('sys.symbol.checkmark_circle')).fontSize(ThemeConstants.FONT_SIZE_TITLE)
            .fontColor([ThemeConstants.BRAND_PRIMARY])
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)
      if (result.summary?.trim()) {
        Text(result.summary.replace(/<[^>]*>/g, '').trim()).fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontColor(ThemeConstants.TEXT_SECONDARY).maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
    }
    .width('100%')
    .padding(ThemeConstants.SPACE_MD)
    .borderRadius(ThemeConstants.RADIUS_CARD)
    .border({
      width: 1,
      color: this.trackingSelection?.providerTitleId === result.providerTitleId ?
        ThemeConstants.BRAND_PRIMARY : Color.Transparent
    })
    .backgroundColor(ThemeConstants.CARD)
    .onClick(() => {
      if (this.trackingResults.includes(result) && !this.trackingSearchChrome.aliasLoading) this.trackingSelection = result
    })
  }

  private trackingWebsiteUrl(providerId: TrackerProviderId): string | undefined {
    const id = this.trackingMapping(providerId)?.providerTitleId
    if (id === undefined || !/^\d+$/.test(id)) return undefined
    if (providerId === 'anilist') return `https://anilist.co/manga/${id}`
    if (providerId === 'myanimelist') return `https://myanimelist.net/manga/${id}`
    if (providerId === 'bangumi') return `https://bgm.tv/subject/${id}`
    return undefined
  }

  private openTrackingWebsite(providerId: TrackerProviderId): void {
    const uri = this.trackingWebsiteUrl(providerId)
    if (uri === undefined) return
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    void context.startAbility({ action: 'ohos.want.action.viewData', uri }).catch(() => {
      this.showToast(s('manga_detail_open_browser_failed'))
    })
  }

  @Builder
  private TrackingProviderMenu(provider: TrackerProviderConfig) {
    Menu() {
      if (this.trackingWebsiteUrl(provider.providerId) !== undefined) {
        MenuItem({ content: s('manga_detail_tracker_view_website') })
          .onClick(() => { this.openTrackingWebsite(provider.providerId) })
      }
      if (this.trackingProviderConnected(provider.providerId)) {
        MenuItem({ content: s('manga_detail_tracker_change_title') }).onClick(() => { this.startTrackingSearch(provider) })
        MenuItem({ content: s('manga_detail_menu_sync_tracker') }).onClick(() => { void this.syncTrackerProgressNow(provider.providerId) })
        MenuItem({ content: s('manga_detail_menu_pull_tracker') }).onClick(() => { void this.pullTrackerProgressNow(provider.providerId) })
      }
      MenuItem({ content: s('manga_detail_tracker_unbind') }).onClick(() => { this.confirmTrackingUnbind(provider) })
    }
  }

  @Builder
  private TrackingProviderRow(provider: TrackerProviderConfig) {
    if (this.trackingMapping(provider.providerId)?.mappingState === 'confirmed') {
      Column() {
        ConciseListRow({
          title: this.trackingMapping(provider.providerId)?.providerTitle ?? provider.displayName,
          leadingImage: TRACKER_BRAND_IMAGES[provider.providerId],
          leadingImageSize: ThemeConstants.SOURCE_LIST_ICON_SIZE,
          leadingImageRadius: ThemeConstants.SOURCE_LIST_ICON_RADIUS,
          subtitle: provider.displayName,
          showChevron: false,
          trailingIcon: $r('sys.symbol.dot_grid_2x2'),
          trailingIconAction: () => { this.trackingMenuProvider = provider.providerId },
        })
        .bindMenu(this.trackingMenuProvider === provider.providerId, this.TrackingProviderMenu(provider),
          komaMenuOptions({
            placement: Placement.BottomRight,
            onDisappear: () => { this.trackingMenuProvider = undefined },
          }))
        if (this.trackingStatusLabel(provider.providerId).length > 0) this.TrackingProgressControls(provider)
      }
    } else if (this.trackingMapping(provider.providerId)?.mappingState === 'candidate') {
      ConciseListRow({
        title: this.trackingMapping(provider.providerId)?.providerTitle || provider.displayName,
        subtitle: provider.displayName,
        leadingImage: TRACKER_BRAND_IMAGES[provider.providerId],
        leadingImageSize: ThemeConstants.SOURCE_LIST_ICON_SIZE,
        leadingImageRadius: ThemeConstants.SOURCE_LIST_ICON_RADIUS,
        showChevron: this.trackingProviderConnected(provider.providerId),
        action: this.trackingProviderConnected(provider.providerId) ? () => { this.startTrackingSearch(provider) } : undefined,
      })
    } else {
      ConciseListRow({
        title: provider.displayName,
        leadingImage: TRACKER_BRAND_IMAGES[provider.providerId],
        leadingImageSize: ThemeConstants.SOURCE_LIST_ICON_SIZE,
        leadingImageRadius: ThemeConstants.SOURCE_LIST_ICON_RADIUS,
        trailingText: s('manga_detail_tracker_start'),
        action: () => { this.startTrackingSearch(provider) },
      })
    }
  }

  private trackingStatusValues(providerId: TrackerProviderId): string[] {
    if (providerId === 'bangumi') return ['1', '3', '2', '4', '5']
    if (providerId === 'anilist') return ['PLANNING', 'CURRENT', 'COMPLETED', 'PAUSED', 'DROPPED', 'REPEATING']
    if (providerId === 'myanimelist') return ['plan_to_read', 'reading', 'completed', 'on_hold', 'dropped']
    return []
  }

  private openTrackingStatusMenu(provider: TrackerProviderConfig): void {
    if (this.trackerSyncBusy) return
    const providerId = provider.providerId
    const state = this.trackingRemoteStates.get(providerId)
    const progress = state?.providerProgress
    if (progress === undefined) return
    const labels = [s('manga_detail_tracker_planned'), s('manga_detail_tracker_reading'),
      s('manga_detail_tracker_finished'), s('manga_detail_tracker_paused'),
      s('manga_detail_tracker_dropped'), s('manga_detail_tracker_rereading')]
    const items = this.trackingStatusValues(providerId).map((status: string, index: number): KomaMenuAction => ({
      label: labels[index],
      selected: status.toLowerCase() === state?.providerStatus?.toLowerCase(),
      action: () => { void this.saveTrackingProgress(provider, undefined, status) },
    }))
    this.trackingStatusMenu.open(this.getUIContext(), 'tracking-status-' + providerId,
      () => [{ id: 'tracking-status', items }], () => { this.showToast(s('manga_detail_tracker_sync_failed')) })
  }

  private openTrackingNumberPicker(provider: TrackerProviderConfig, field: TrackingNumberField): void {
    const state = this.trackingRemoteStates.get(provider.providerId)
    const progress = state?.providerProgress
    if (progress === undefined || this.trackerSyncBusy || !this.trackingProviderConnected(provider.providerId)) return
    const selected = field === 'chapters' ? progress : field === 'volumes' ? state?.volumes ?? 0 : state?.score ?? 0
    const max = field === 'score' ? (provider.providerId === 'anilist' ? 100 : 10)
      : Math.max(field === 'volumes' ? 200 : 1000, selected + 100, this.chapters.length)
    const range = Array.from({ length: max + 1 }, (_: string, index: number): string => String(index))
    this.getUIContext().showTextPickerDialog(komaTextPickerOptions({
      selectedTextStyle: { color: ThemeConstants.BRAND_PRIMARY },
      acceptButtonStyle: { fontColor: ThemeConstants.BRAND_PRIMARY },
      cancelButtonStyle: { fontColor: ThemeConstants.TEXT_SECONDARY },
      range,
      selected: Math.min(max, Math.floor(selected)),
      canLoop: false,
      onAccept: (result: TextPickerResult): void => {
        const value = Number(result.value)
        if (!Number.isSafeInteger(value) || value === selected) return
        if (field === 'chapters') void this.saveTrackingProgress(provider, value)
        else {
          const fields: TrackerEntryFields = field === 'volumes' ? { volumes: value } : { score: value }
          void this.saveTrackingProgress(provider, undefined, undefined, fields)
        }
      },
    }))
  }

  private openTrackingDatePicker(provider: TrackerProviderConfig, start: boolean): void {
    const state = this.trackingRemoteStates.get(provider.providerId)
    const progress = state?.providerProgress
    if (progress === undefined || this.trackerSyncBusy || !this.trackingProviderConnected(provider.providerId)) return
    const value = start ? state?.startedAt : state?.completedAt
    const date = value ? new Date(value + 'T12:00:00') : new Date()
    this.getUIContext().showDatePickerDialog(komaDatePickerOptions({
      selectedTextStyle: { color: ThemeConstants.BRAND_PRIMARY },
      acceptButtonStyle: { fontColor: ThemeConstants.BRAND_PRIMARY },
      cancelButtonStyle: { fontColor: ThemeConstants.TEXT_SECONDARY },
      selected: Number.isNaN(date.getTime()) ? new Date() : date,
      onDateAccept: (selected: Date): void => {
        const dateValue = `${selected.getFullYear()}-${String(selected.getMonth() + 1).padStart(2, '0')}-${String(selected.getDate()).padStart(2, '0')}`
        const fields: TrackerEntryFields = start ? { startedAt: dateValue } : { completedAt: dateValue }
        void this.saveTrackingProgress(provider, undefined, undefined, fields)
      },
    }))
  }

  private trackingFieldWidth(providerId: TrackerProviderId): number {
    const minimum = 108
    const gap = ThemeConstants.SPACE_SM
    const padding = ThemeConstants.SPACE_LG
    const width = this.trackingFieldGridWidth
    if (width <= 0) return minimum
    const fieldCount = providerId === 'bangumi' ? 4 :
      providerId === 'anilist' || providerId === 'myanimelist' ? 6 : 2
    const columns = Math.min(fieldCount, gridColumnCount(width, minimum, gap, padding))
    return Math.floor((width - padding * 2 - (columns - 1) * gap) / columns)
  }

  @Builder
  private TrackingField(providerId: TrackerProviderId, label: string, readValue: () => string, action: () => void, anchorId: string = '',
    hasMenu: boolean = false) {
    Column({ space: ThemeConstants.SPACE_XS }) {
      Text(label).fontSize(ThemeConstants.FONT_SIZE_CAPTION).fontColor(ThemeConstants.TEXT_SECONDARY)
      // Evaluate the value in this node's update scope. A precomputed
      // string passed by value to @Builder stays frozen after an edit.
      KomaActionButton({ label: readValue(), kind: 'secondary', fullWidth: true,
        icon: hasMenu ? $r('sys.symbol.arrowtriangle_down_fill') : undefined, action })
        .id(anchorId)
    }.width(this.trackingFieldWidth(providerId)).alignItems(HorizontalAlign.Start)
  }

  @Builder
  private TrackingProgressControls(provider: TrackerProviderConfig) {
    // Like the reference tracker card, equal fields flow according to the card width.
    Flex({ wrap: FlexWrap.Wrap, space: {
      main: LengthMetrics.vp(ThemeConstants.SPACE_SM),
      cross: LengthMetrics.vp(ThemeConstants.SPACE_SM),
    } }) {
      this.TrackingField(provider.providerId, s('manga_detail_local_metadata_field_status'), () => this.trackingStatusLabel(provider.providerId),
        () => { this.openTrackingStatusMenu(provider) }, 'tracking-status-' + provider.providerId,
        this.trackingStatusValues(provider.providerId).length > 0 && this.trackingProviderConnected(provider.providerId))
      this.TrackingField(provider.providerId, s('manga_detail_tracker_read_chapters'),
        () => this.formatString('manga_detail_tracker_chapter_count',
          [this.trackingRemoteStates.get(provider.providerId)?.providerProgress ?? 0]),
        () => { this.openTrackingNumberPicker(provider, 'chapters') })
      if (provider.providerId === 'bangumi' || provider.providerId === 'anilist' || provider.providerId === 'myanimelist') {
        this.TrackingField(provider.providerId, s('manga_detail_tracker_read_volumes'),
          () => String(this.trackingRemoteStates.get(provider.providerId)?.volumes ?? 0),
          () => { this.openTrackingNumberPicker(provider, 'volumes') })
        this.TrackingField(provider.providerId, s('manga_detail_tracker_score'),
          () => this.trackingRemoteStates.get(provider.providerId)?.score
            ? String(this.trackingRemoteStates.get(provider.providerId)?.score) : s('manga_detail_tracker_unset'),
          () => { this.openTrackingNumberPicker(provider, 'score') })
      }
      if (provider.providerId === 'anilist' || provider.providerId === 'myanimelist') {
        this.TrackingField(provider.providerId, s('manga_detail_tracker_started'),
          () => this.trackingRemoteStates.get(provider.providerId)?.startedAt || s('manga_detail_tracker_unset'),
          () => { this.openTrackingDatePicker(provider, true) })
        this.TrackingField(provider.providerId, s('manga_detail_tracker_completed_date'),
          () => this.trackingRemoteStates.get(provider.providerId)?.completedAt || s('manga_detail_tracker_unset'),
          () => { this.openTrackingDatePicker(provider, false) })
      }
    }
    .width('100%')
    .padding({ left: ThemeConstants.SPACE_LG, right: ThemeConstants.SPACE_LG, bottom: ThemeConstants.SPACE_MD })
    .onSizeChange((_old: SizeOptions, size: SizeOptions) => {
      const width = Number(size.width)
      if (width > 0 && width !== this.trackingFieldGridWidth) this.trackingFieldGridWidth = width
    })
  }

  private baseCoverForEnhancement(comic: Comic | undefined): string {
    return (comic?.customCoverUri ?? comic?.coverUri ?? this.manga?.coverUrl ?? '').trim()
  }

  private openCoverEnhancement(): void {
    const comic = this.libraryStore?.getComic(this.currentComicId())
    if (comic === undefined || this.coverEnhancementShown) return
    if (!appMembership.hasProAccess() && comic.enhancedCoverUri === undefined) {
      this.showToast(AppStrings.get('membership_pro_required'))
      return
    }
    this.coverEnhancementComic = copyComicShell(comic)
    this.coverEnhancementArtwork = this.baseCoverForEnhancement(comic)
    this.coverEnhancementShown = true
  }

  private applyCoverEnhancement(cover: string | undefined, model: string | undefined): boolean {
    const baseline = this.coverEnhancementComic
    if (!this.chrome.visible || baseline === undefined || this.libraryStore === undefined ||
      this.libraryPersistenceService === undefined) return false
    try {
      saveComicCoverEnhancement(this.libraryStore, this.libraryPersistenceService, baseline, cover, model)
      if (this.manga !== undefined) this.manga = copyMangaDetail(this.manga)
      this.syncTitleActions()
      this.onLibraryChanged()
      DiagnosticLogger.info('cover-enhancement', cover === undefined ? 'undone' : 'applied', 'model=' + (model ?? ''))
      return true
    } catch (error) {
      DiagnosticLogger.exception('cover-enhancement', 'save_failed', error as Error)
      return false
    }
  }

  private coverEnhancementHeight(): number {
    return coverEnhancementSheetHeight(this.detailViewportHeight || DETAIL_SHEET_VIEWPORT_FALLBACK, this.detailSafeArea.bottomAvoidHeight,
      this.coverEnhancementComic?.enhancedCoverUri !== undefined)
  }

  @Builder
  private CoverEnhancement() {
    Column() {
      if (this.coverEnhancementComic !== undefined) {
        ComicCoverEnhancementSheet({
          comic: this.coverEnhancementComic,
          baseCover: this.coverEnhancementArtwork,
      previewHeight: coverEnhancementPreviewHeight(this.detailViewportHeight || DETAIL_SHEET_VIEWPORT_FALLBACK),
          sourceImageId: this.manga?.sourceImageId ?? this.coverEnhancementComic.remoteResourceId ?? this.coverEnhancementComic.id,
          active: this.coverEnhancementShown && this.chrome.visible,
          onClose: (): void => { this.coverEnhancementShown = false },
          onApply: (cover: string | undefined, model: string | undefined): boolean => this.applyCoverEnhancement(cover, model),
        })
      }
    }.width('100%').height(this.coverEnhancementHeight())
  }

  @Builder
  private NotesEditor() {
    KomaModalScaffold({ title: s('manga_notes'), contentHorizontalPadding: ThemeConstants.SPACE_LG,
      confirmLabel: s('common_save'), onClose: (): void => { this.notesEditorShown = false }, onConfirm: (): void => {
        if (this.commitPersonalization(this.notesDraft.trim(), undefined)) this.notesEditorShown = false
      } }) {
      ListItem() {
        TextArea({ text: this.notesDraft, placeholder: s('manga_notes_placeholder') })
          .height(240).fontSize(ThemeConstants.FONT_SIZE_BODY)
          .placeholderFont({ size: ThemeConstants.FONT_SIZE_BODY })
          .fontColor(ThemeConstants.TEXT_PRIMARY).backgroundColor($r('sys.color.ohos_id_color_button_normal'))
          .borderRadius(ThemeConstants.LIST_ROW_RADIUS)
          .onChange((value: string): void => { this.notesDraft = value })
      }
    }
  }

  private commitPersonalization(notes: string | undefined, cover: string | undefined,
    reset: boolean = false, baseline?: Comic): boolean {
    const comic = baseline ?? this.libraryStore?.getComic(this.currentComicId())
    if (comic === undefined || this.libraryStore === undefined || this.libraryPersistenceService === undefined) return false
    try {
      saveComicPersonalization(this.libraryStore, this.libraryPersistenceService, comic, notes, cover, reset)
      const updated = this.libraryStore.getComic(comic.id)!
      this.personalNotes = updated.personalNotes ?? ''
      if (this.manga !== undefined) {
        const detail = copyMangaDetail(this.manga)
        detail.coverUrl = updated.coverUri
        this.manga = detail
      }
      this.syncTitleActions()
      this.onLibraryChanged()
      return true
    } catch (error) {
      DiagnosticLogger.exception('manga', 'personalization_save_failed', error as Error)
      this.showToast(s('manga_personalization_failed'))
      return false
    }
  }

  private async changeCover(): Promise<void> {
    const baseline = this.libraryStore?.getComic(this.currentComicId())
    if (baseline === undefined || this.personalizationBusy) return
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    this.personalizationBusy = true
    let selected: string | undefined
    let committed = false
    try {
      selected = await selectComicCover(context)
      if (selected !== undefined && this.chrome.visible) committed = this.commitPersonalization(undefined, selected, false, baseline)
    } catch (error) {
      DiagnosticLogger.exception('manga', 'cover_selection_failed', error as Error)
      if (this.chrome.visible) this.showToast(s('manga_personalization_failed'))
    } finally {
      if (selected !== undefined && !committed) await discardUncommittedComicCover(context, selected)
      this.personalizationBusy = false
    }
  }

  @Builder
  private LocalMetadataForm(comic: Comic, close: () => void) {
    LocalMetadataDialog({
      comic: comic,
      cancel: close,
      save: (metadata: LocalLibraryStoredMetadata): string => {
        if (this.closeLocalMetadataDialog !== close) return s('manga_detail_local_metadata_unavailable')
        const error = this.saveLocalMetadataOverride(comic.id, metadata)
        if (error.length === 0) {
          close()
          this.showToast(s('manga_detail_local_metadata_saved'))
        }
        return error
      },
    })
  }

  @Builder
  private DetailPendingState(chaptersOnly: boolean = false) {
    Column({ space: ThemeConstants.SPACE_MD }) {
      LoadingProgress()
        .width(ThemeConstants.LOADING_SIZE_LARGE)
        .height(ThemeConstants.LOADING_SIZE_LARGE)
        .color(ThemeConstants.BRAND_PRIMARY)
      Text(s(chaptersOnly ? 'manga_detail_loading_chapters' : 'manga_detail_loading_source'))
        .fontSize(ThemeConstants.FONT_SIZE_META)
        .fontColor(ThemeConstants.TEXT_SECONDARY)
        .textAlign(TextAlign.Center)
    }
    .width('100%')
    .height(260)
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  private CoverBackdrop() {
    // Reuse the foreground cover identity. Keep more of its colour visible
    // through the existing theme fade, outside the list and PullRefresh.
    if (this.manga !== undefined && this.visibleCoverUrl(this.manga).length > 0) {
      Stack({ alignContent: Alignment.TopStart }) {
        Stack() {
          Column() {
            CachedCoverImage({
              uri: this.visibleCoverUrl(this.manga),
              decodeMaxEdge: this.detailBackdropDecodeEdge > 0 ? this.detailBackdropDecodeEdge :
                this.backdropCoverDecodeEdge(this.detailContentWidth, 0),
              objectFit: ImageFit.Cover,
              sourceRuntimeId: this.manga.sourceId ?? '',
              sourceImageId: this.manga.sourceImageId ?? this.manga.id,
              sourceKind: this.chrome.suwayomi ? ComicSourceKind.SUWAYOMI_REMOTE : this.libraryStore?.getComicSummary(this.currentComicId())?.sourceKind,
              remoteServerId: this.chrome.suwayomi?.server ?? this.libraryStore?.getComicSummary(this.currentComicId())?.remoteServerId ?? '',
              sourceMangaUrl: this.manga.url ?? '',
              coverOwnerId: this.currentComicId(),
              backdropBlurRadius: DETAIL_COVER_BACKDROP_BLUR_RADIUS_VP,
              backdropWidth: this.coverBackdropWidth,
              backdropHeight: this.coverBackdropHeight,
            })
          }
            .width('100%')
            .height('100%')
            .opacity(DETAIL_COVER_BACKDROP_OPACITY)
          Column() {}
            .width('100%')
            .height('100%')
            .linearGradient({ direction: GradientDirection.Bottom,
              colors: [[this.backdropFadeStart(), 0], [ThemeConstants.BG_SUB, 1]],
            })
        }
        .width('100%')
        .height(DETAIL_COVER_BACKDROP_HEIGHT)
        .translate({ y: -this.coverBackdropOffset })
        .scale({ x: this.coverBackdropScale, y: this.coverBackdropScale, centerX: '50%', centerY: 0 })
        .onSizeChange((_old: SizeOptions, size: SizeOptions): void => {
          this.coverBackdropWidth = Number(size.width)
          this.coverBackdropHeight = Number(size.height)
          const decodeEdge = this.backdropCoverDecodeEdge(this.coverBackdropWidth, this.coverBackdropHeight)
          if (decodeEdge !== this.detailBackdropDecodeEdge) this.detailBackdropDecodeEdge = decodeEdge
          this.updateCoverBackdropTransform()
        })
        .clip(true)
      }
      .width(this.usesDetailPanes ? detailInformationPaneWidth(this.detailContentWidth) : '100%')
      .height('100%')
      .position({ x: 0, y: 0 })
      // Crop the enlarged image at the information pane's edges.
      .clip(true)
      .hitTestBehavior(HitTestMode.None)
    }
  }

  private backdropCoverDecodeEdge(width: number, height: number): number {
    // The backdrop crops portrait artwork across the pane. Budget more
    // pixels than a thumbnail before applying the existing blur and gradient.
    const edge = Math.max(width / 0.68, height)
    if (!Number.isFinite(edge) || edge <= 0) return 320
    return Math.max(320, Math.min(1600, Math.ceil(this.getUIContext().vp2px(edge) / 128) * 128))
  }

  private restoreChapterFilterStatusBar(): void {
    if (deviceInfo.deviceType === '2in1') return
    const ui = this.getUIContext()
    const mount = this.detailMountGeneration
    // Native sheet dismissal can reset the foreground after the destination's
    // style was applied. Restore the active detail's resource on its next frame.
    ui.postFrameCallback(new DetailBodyAfterFrame((): void => {
      if (mount !== this.detailMountGeneration || !this.chrome.visible || !this.detailForeground.active) return
      try {
        const windowName = ui.getWindowName()
        if (windowName === undefined) return
        // Window takes #AARRGGBB, while ColorMetrics.color is an ArkUI rgba string.
        const color = componentColor(ThemeConstants.TEXT_PRIMARY, ui)
        const statusBarContentColor = '#' + [color.alpha, color.red, color.green, color.blue]
          .map((channel: number): string => channel.toString(16).padStart(2, '0')).join('')
        void window.findWindow(windowName).setWindowSystemBarProperties({ statusBarContentColor })
          .catch((error: Error): void => {
            DiagnosticLogger.exception('manga_detail_page', 'chapter_filter_status_bar_restore_failed', error)
          })
      } catch (error) {
        DiagnosticLogger.exception('manga_detail_page', 'chapter_filter_status_bar_restore_failed', error as Error)
      }
    }))
  }

  private backdropFadeStart(): string {
    // Transparent black interpolates through grey on a light page. Keep the
    // theme background's RGB at both ends; only its alpha changes. The taller
    // page-relative backdrop reaches the description without changing layout.
    const background = componentColor(ThemeConstants.BG_SUB, this.getUIContext())
    return ColorMetrics.rgba(background.red, background.green, background.blue, 0).color
  }

  @Builder
  private DetailEntrySkeletonSweepLayer() {
    if (this.detailSkeletonSweep.visible && this.detailSkeletonSweep.viewport !== undefined) {
      Stack({ alignContent: Alignment.TopStart }) {
        Stack() {
          Row()
            .width('100%')
            .height('100%')
            .linearGradient({ direction: GradientDirection.Right,
              colors: [['#00FFFFFF', 0.04], [$r('app.color.koma_detail_skeleton_highlight'), 0.44],
                [$r('app.color.koma_detail_skeleton_highlight'), 0.56], ['#00FFFFFF', 0.96]] })
            .rotate({ angle: DETAIL_ENTRY_SKELETON_SWEEP_ANGLE })
        }
        .width('100%')
        .height(Number(this.detailSkeletonSweep.viewport.height) + Number(this.detailSkeletonSweep.viewport.width))
        .position({ x: 0, y: -Number(this.detailSkeletonSweep.viewport.width) / 2 })
        .translate({ x: this.detailSkeletonSweep.atEnd ? this.detailSkeletonSweep.travel : -this.detailSkeletonSweep.travel })
      }
      .width('100%')
      .height('100%')
      .position({ x: 0, y: 0 })
      .clipShape(new PathShape({ commands: this.detailSkeletonSweep.path }))
      .opacity(this.detailSkeletonSweep.path.length > 0 ? 1 : 0)
      .hitTestBehavior(HitTestMode.None)
      .accessibilityLevel('no-hide-descendants')
    }
  }

  @Builder
  private DetailEntrySkeletonLine(width: string, key: string) {
    Blank()
      .width(width)
      .height(ThemeConstants.SPACE_MD)
      .borderRadius(ThemeConstants.RADIUS_SM)
      .backgroundColor(ThemeConstants.DIVIDER)
      .onAreaChange((_old: Area, area: Area): void => {
        this.updateDetailSkeletonSweepBlock(key, area, ThemeConstants.RADIUS_SM)
      })
      .onDisAppear((): void => { this.updateDetailSkeletonSweepBlock(key) })
  }

  @Builder
  private DetailEntrySkeletonRows(widths: string[], height: number, scope: string, textInset: number = 0) {
    Column() {
      ForEach(widths, (width: string, index: number) => {
        Row() {
          this.DetailEntrySkeletonLine(width, `${scope}-${index}`)
        }
        .width('100%')
        .height(height)
      }, (width: string): string => width)
    }
    .width('100%')
    .offset({ x: textInset })
    .hitTestBehavior(HitTestMode.None)
  }

  @Builder
  private DetailEntrySkeletonCapsule(width: Length, key: string) {
    Blank()
      .width(width)
      .constraintSize({ maxWidth: '100%' })
      .height(ThemeConstants.ACTION_CHIP_HEIGHT)
      .borderRadius(ThemeConstants.RADIUS_ROUND)
      .backgroundColor(ThemeConstants.DIVIDER)
      .onAreaChange((_old: Area, area: Area): void => { this.updateDetailSkeletonSweepBlock(key, area) })
      .onDisAppear((): void => { this.updateDetailSkeletonSweepBlock(key) })
  }

  @Builder
  private DetailEntrySkeletonActions() {
    Row({ space: ThemeConstants.SPACE_MD }) {
      Blank()
        .layoutWeight(1)
        .height(ThemeConstants.ACTION_CHIP_HEIGHT)
        .borderRadius(ThemeConstants.RADIUS_ROUND)
        .backgroundColor(ThemeConstants.DIVIDER)
        .onAreaChange((_old: Area, area: Area): void => { this.updateDetailSkeletonSweepBlock('download', area) })
        .onDisAppear((): void => { this.updateDetailSkeletonSweepBlock('download') })
      if (this.sourceCommentsAvailable('manga')) {
        this.DetailEntrySkeletonCapsule(ThemeConstants.ACTION_CHIP_HEIGHT, 'comments')
      }
      if (this.canAddCurrentMangaToLibrary()) {
        this.DetailEntrySkeletonCapsule(ThemeConstants.ACTION_CHIP_HEIGHT, 'library')
        this.DetailEntrySkeletonCapsule(ThemeConstants.ACTION_CHIP_HEIGHT, 'tracking')
      }
    }
    .width('100%')
    .hitTestBehavior(HitTestMode.None)
    .transition(detailEntrySkeletonExit())
  }

  @Builder
  private DetailEntrySkeletonSynopsis(titleKey: string, showExpand: boolean) {
    Column({ space: ThemeConstants.SPACE_MD }) {
      MangaDetailSectionTitle(s(titleKey))
      Column({ space: ThemeConstants.SPACE_MD }) {
        this.DetailEntrySkeletonRows(showExpand ? DETAIL_ENTRY_SKELETON_SYNOPSIS_WIDTHS :
          DETAIL_ENTRY_SKELETON_NOTES_WIDTHS, ThemeConstants.LINE_HEIGHT_TITLE, titleKey)
        if (showExpand) {
          this.DetailEntrySkeletonCapsule(DETAIL_ENTRY_SKELETON_EXPAND_WIDTH, 'expand')
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .transition(detailEntrySkeletonExit())
  }

  @Builder
  private DetailEntrySkeletonTags() {
    Column({ space: ThemeConstants.SPACE_MD }) {
      MangaDetailSectionTitle(s('common_tags'))
      if (this.shouldRenderDetailMetadata() && (this.manga?.tags?.length ?? 0) === 0) {
        Text(s('manga_detail_tags_empty'))
          .width('100%')
          .fontSize(ThemeConstants.FONT_SIZE_BODY)
          .fontColor(ThemeConstants.TEXT_SECONDARY)
      } else {
        Flex({ wrap: FlexWrap.Wrap }) {
          if ((this.manga?.tags?.length ?? 0) > 0) {
            ForEach(this.manga?.tags?.slice(0, DETAIL_ENTRY_SKELETON_MAX_TAGS) ?? [], (tag: string, index: number) => {
              // Keep the tag's actual text layout without exposing its label during loading.
              Text(tag)
                .attributeModifier(komaTagStyle())
                .fontColor(Color.Transparent)
                .backgroundColor(ThemeConstants.DIVIDER)
                .onAreaChange((_old: Area, area: Area): void => {
                  this.updateDetailSkeletonSweepBlock(`known-tag-${index}`, area)
                })
                .onDisAppear((): void => { this.updateDetailSkeletonSweepBlock(`known-tag-${index}`) })
                .margin({ right: KomaChipSize.TAG_GAP, bottom: ThemeConstants.SPACE_SM })
            }, (tag: string, index: number): string => `${index}:${tag}`)
          } else {
            ForEach(DETAIL_ENTRY_SKELETON_UNKNOWN_TAG_WIDTHS, (width: number) => {
              // Until the labels are known, use one hidden glyph to reserve a natural tag line.
              Text('字')
                .attributeModifier(komaTagStyle())
                .width(width)
                .maxLines(1)
                .fontColor(Color.Transparent)
                .backgroundColor(ThemeConstants.DIVIDER)
                .onAreaChange((_old: Area, area: Area): void => {
                  this.updateDetailSkeletonSweepBlock(`unknown-tag-${width}`, area)
                })
                .onDisAppear((): void => { this.updateDetailSkeletonSweepBlock(`unknown-tag-${width}`) })
                .margin({ right: KomaChipSize.TAG_GAP, bottom: ThemeConstants.SPACE_SM })
            }, (width: number): string => `${width}`)
          }
        }
        .width('100%')
        .hitTestBehavior(HitTestMode.None)
        .accessibilityLevel('no-hide-descendants')
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .transition(detailEntrySkeletonExit())
  }

  @Builder
  private DetailEntrySkeletonFilter(label: string, key: string, icon?: Resource) {
    KomaMenuChip({ label, placeholder: true, showIndicator: false, leadingIcon: icon })
      .onAreaChange((_old: Area, area: Area): void => { this.updateDetailSkeletonSweepBlock(key, area) })
      .onDisAppear((): void => { this.updateDetailSkeletonSweepBlock(key) })
  }

  @Builder
  private DetailEntrySkeletonChapters() {
    Column() {
      Column({ space: ThemeConstants.SPACE_SM }) {
        MangaDetailSectionTitle(s('chapter_list_heading'))
        Row({ space: ThemeConstants.SPACE_SM }) {
          this.DetailEntrySkeletonFilter(`${s('chapter_list_sort_source_order')} ↓`, 'sort')
          this.DetailEntrySkeletonFilter(s('common_filter'), 'filter', $r('sys.symbol.funnel'))
          Blank().layoutWeight(1)
          this.DetailEntrySkeletonFilter(s('chapter_order_tidy_short'), 'organize', $r('sys.symbol.AI'))
        }
        .width('100%')
        .accessibilityLevel('no-hide-descendants')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding({ bottom: ThemeConstants.SPACE_MD })
      Column() {
        // The section inset also wraps live rows. Match the HDS title's inset within each row.
        this.DetailEntrySkeletonRows(DETAIL_ENTRY_SKELETON_CHAPTER_WIDTHS, DETAIL_ENTRY_SKELETON_CHAPTER_ROW_HEIGHT, 'chapter',
          ThemeConstants.LIST_ROW_TEXT_INDENT)
      }
      .width('100%')
      .padding(ThemeConstants.LIST_SECTION_INSET)
      .borderRadius(ThemeConstants.RADIUS_CARD)
      .backgroundColor(ThemeConstants.CARD)
    }
    .width('100%')
    .hitTestBehavior(HitTestMode.None)
  }

  @Builder
  private DetailInformationItems() {
    if (this.manga !== undefined) {
      MangaDetailHeader({
        transitionCoverId: this.transitionCoverId,
        manga: this.displayedManga(this.manga),
        showChapterCount: this.shouldShowChapterCount(),
        reserveChapterCountSpace: this.isDetailPending(),
        sourceKind: this.chrome.suwayomi ? ComicSourceKind.SUWAYOMI_REMOTE : this.libraryStore?.getComicSummary(this.currentComicId())?.sourceKind,
        remoteServerId: this.chrome.suwayomi?.server ?? this.libraryStore?.getComicSummary(this.currentComicId())?.remoteServerId ?? '',
        sourceUnavailable: this.missingSourceName.length > 0,
        onTitleClick: (): void => {
          const title = this.manga?.title.trim() ?? ''
          if (title.length > 0) RouterHelper.openSearch({ query: title, sourceFilter: 'source' })
        },
        onCreatorClick: (name: string): void => {
          // Source results may match the creator even when the title does not.
          if (name.length > 0) {
            RouterHelper.openSearch({
              query: name,
              sourceFilter: 'all',
              initialMatchMode: 'loose',
              automaticallyOpenWebChallenge: false,
            })
          }
        },
        hasRemoteSource: this.serverInstallLabel.length > 0 || (!!this.chrome.suwayomi?.manga?.source?.id &&
          this.serverCatalogFilters?.canOpenCatalog(this.chrome.suwayomi?.manga?.source?.contentWarning ?? '') === true),
        onSourceClick: (): void => {
          if (this.serverInstall) {
            void this.installServerSource()
            return
          }
          const work = this.chrome.suwayomi
          const source = work?.manga?.source
          if (work && source?.id) {
            if (!this.serverCatalogFilters?.canOpenCatalog(source.contentWarning)) return
            this.onOpenSuwayomi({ screen: 'source', source, expectedServerId: work.server, title: source.name })
            return
          }
          if (this.missingSourceName.length > 0) {
            this.promptMissingSourceRecovery()
            return
          }
          const sourceId = this.manga?.sourceId
          const name = this.manga?.sourceName
          if (sourceId && name) RouterHelper.openSearch({ librarySource: { key: `source:${sourceId}`, name } })
        },
      })
    }

    if (this.detailEntryStage !== DetailEntryStage.READY ||
      this.shouldRenderDetailActions() || this.shouldRenderDetailMetadata()) {
      if (this.detailEntryStage === DetailEntryStage.SKELETON) {
        this.DetailEntrySkeletonActions()
      } else if (this.manga !== undefined && (this.detailBodyReady || this.usesDetailPanes)) {
        this.SecondaryActions()
      }
    } else if (this.isDetailPending()) {
      this.DetailPendingState()
    }

    if ((this.shouldRenderChapterList() || (!this.usesDetailPanes && !this.sourceDetailDataResolved)) &&
      !this.isDetailPending() && this.feedbackText.length > 0) {
      this.DetailFailureFeedback(!this.usesDetailPanes)
    }

    if (this.localRefreshText.length > 0) {
      Text(this.localRefreshText)
        .width('100%')
        .fontSize(ThemeConstants.FONT_SIZE_META)
        .fontColor(ThemeConstants.TEXT_SECONDARY)
    }

    if (this.detailEntryStage === DetailEntryStage.SKELETON) {
      if (this.personalNotes.trim().length > 0) this.DetailEntrySkeletonSynopsis('manga_notes', false)
      this.DetailEntrySkeletonSynopsis('common_description',
        !this.shouldRenderDetailMetadata() || (this.manga?.description?.trim()?.length ?? 0) > 0)
    } else if (this.manga !== undefined && (this.detailBodyReady || this.usesDetailPanes)) {
      if (this.shouldRenderDetailMetadata()) {
        if (this.personalNotes.trim().length > 0) {
          MangaDescriptionSection({ description: this.personalNotes, titleKey: 'manga_notes',
            expandOnlyWhenOverflow: true })
        }
        MangaDescriptionSection({
          contentAlpha: this.textMotion.alpha,
          description: this.displayedText.showing ? this.displayedText.result?.description ?? this.manga.description :
            this.manga.description,
          translation: this.manga.description?.trim() ? this.textView : undefined,
          onTranslate: (refresh: boolean) => this.updateTextTranslation(refresh ? 'refresh' : 'tap'),
          formatSynopsis: true,
          synopsisComicId: this.currentComicId(),
          onLinkClick: (url: string) => { this.openMangaExternalLink(url) },
        })

      }
    }
    if (this.detailEntryStage < DetailEntryStage.TAGS) {
      this.DetailEntrySkeletonTags()
    } else if (this.manga !== undefined && (this.detailBodyReady || this.usesDetailPanes) &&
      this.shouldRenderDetailMetadata()) {
      MangaTagsSection({
        useHeading: !this.manga.description?.trim() && (this.manga.tags?.length ?? 0) > 0,
        translation: this.textView,
        displayedTranslation: this.displayedText,
        contentAlpha: this.textMotion.alpha,
        onTranslate: (refresh: boolean) => this.updateTextTranslation(refresh ? 'refresh' : 'tap'),
        tags: this.manga.tags === undefined ? [] : this.manga.tags,
        onTagClick: (tag: string) => {
          RouterHelper.openSearch({ query: tag })
        },
      })
    }
  }

  @Builder
  private DetailChapterItems() {
    if (this.detailEntryStage !== DetailEntryStage.READY) {
      ListItem() {
        this.DetailEntrySkeletonChapters()
      }
      .transition(detailEntrySkeletonExit())
    } else if (this.shouldRenderChapterList()) {
      ChapterListSection({
        scroller: this.usesDetailPanes ? this.chapterScroller : this.detailScroller,
        groupIndex: this.chapterGroupIndex(this.usesDetailPanes),
        firstVisibleChapter: (): number => !this.chrome.visible || this.chapterScrolling ||
          this.chapterToRestore !== undefined ? -1 : this.visibleChapterIndex,
        sourceOrder: sourceChapterOrderFor(this.manga?.sourceId),
        chapterCommentsAvailable: this.sourceCommentsAvailable('chapter'),
        onChapterComments: (chapterId: string, title: string) => { this.openSourceComments(chapterId, title) },
        downloadActionsAvailable: this.chrome.chapterDownloadAvailable,
        serverWork: !!this.chrome.suwayomi,
        serverDownloads: this.chrome.suwayomi?.downloaded,
        savedServerChapters: this.chrome.suwayomi?.savedChapters,
        serverDownloadable: this.chrome.suwayomi?.acceptsServerDownloads ?? false,
        onServerDownload: (id: string, remove: boolean): void => { this.requestServerDownload(id, remove) },
        comicId: this.currentComicId(),
        presentation: this.chapterPresentation,
        // The chapter header shares the More menu's availability and route.
        chapterOrderAvailable: this.chrome.chapterOrderReviewAvailable,
        confirmedOrder: this.confirmedChapterOrder,
        onEditChapterOrder: (): void => { this.runTitleAction(MangaDetailTitleAction.REVIEW_CHAPTER_ORDER) },
        onChapterFiltersDismissed: (): void => { this.restoreChapterFilterStatusBar() },
        onDisplayOrderChange: (chapters: MangaChapterItem[]) => { this.chrome.displayedChapters = chapters },
        archiveBusy: this.chapterArchiveBusy,
        chapters: this.chapters,
        catalogResolved: this.sourceDetailContentState === SourceDetailContentState.LOCAL
          ? (this.manga?.sourceId?.trim().length ?? 0) === 0
          : this.sourceDetailContentState === SourceDetailContentState.READY && this.sourceChaptersResolved,
        onExportChapter: (chapterId: string, share: boolean) => { void this.exportChapter(chapterId, share) },
        onBookmarkChapter: (chapterId: string, bookmarked: boolean) => {
          if (this.readerSessionStore.commitChapterBookmark(this.currentComicId(), chapterId, bookmarked, this.readingSourceIdentity())) {
            this.bookmarkFeedback((): void => { this.applyChapterStatesToCurrent() })
            this.onReadingStateChanged(this.currentComicId())
          } else this.showToast(s('chapter_bookmark_save_failed'))
        },
        onOpenChapter: (chapterId: string) => {
          void this.handleOpenChapter(chapterId)
            .catch((error: Error) => {
              void error
              DiagnosticLogger.error('manga_detail_page', 'source_pages_load_failed', '[manga-detail] step=source_pages_load_failed reason=source_pages')
              this.showToast(s('manga_detail_chapter_pages_load_failed'))
            })
        },
        onDownloadChapter: (chapterId: string) => {
          void this.requestDownloads([chapterId])
        },
        onRemoveChapterDownload: (chapterId: string, cancel: boolean) => {
          this.confirmRemoveChapterDownload(chapterId, cancel)
        },
        onMarkChapterReadState: (chapterId: string, isRead: boolean) => {
          this.markChapterReadState(chapterId, isRead)
        },
        onMarkFilteredChaptersReadState: (chapterIds: string[], isRead: boolean, scope: ChapterBatchScope) => {
          this.confirmMarkFilteredChaptersReadState(chapterIds, isRead, scope)
        },
      })
    } else if (this.usesDetailPanes && this.isDetailPending()) {
      ListItem() {
        this.DetailPendingState(this.sourceDetailDataResolved)
      }
    } else if ((this.usesDetailPanes || this.sourceDetailDataResolved) &&
      !this.isDetailPending() && this.feedbackText.length > 0) {
      ListItem() {
        // A synopsis restored from sync can render without any usable chapters.
        // In that case this is the failure row in both single and dual panes.
        this.DetailFailureFeedback(true)
      }
    }
  }

  private chapterGroupIndex(inChapterPane: boolean): number {
    return inChapterPane ? 1 : 2 // The portrait list also has one work-information row.
  }

  private onChapterViewport(start: VisibleListContentInfo, end: VisibleListContentInfo, inChapterPane: boolean): void {
    if (this.detailEntryStage !== DetailEntryStage.READY || inChapterPane !== this.usesDetailPanes ||
      !this.shouldRenderChapterList()) return
    const groupIndex = this.chapterGroupIndex(inChapterPane)
    this.visibleChapterIndex = start.index <= groupIndex && end.index >= groupIndex
      ? (start.index === groupIndex ? start.itemIndexInGroup : undefined) ?? 0 : -1
    // Only the incoming list can report its visible rows. During a pane
    // switch the size callback can run before that list has a controller.
    if (this.chapterToRestore !== undefined && !this.chapterRestoreStarted) {
      this.chapterRestoreStarted = true
      this.restoreChapterPosition()
      return
    }
    this.onChapterScroll(inChapterPane)
  }

  private onChapterScrollStart(inChapterPane: boolean): void {
    if (inChapterPane !== this.usesDetailPanes) return
    this.readMotion.beginScroll()
    this.chapterScrolling = true
  }

  private onChapterScrollStop(inChapterPane: boolean): void {
    if (inChapterPane !== this.usesDetailPanes) return
    this.onChapterScroll(inChapterPane)
    this.readMotion.settle(this.getUIContext())
    this.chapterScrolling = false
  }

  private onReadButtonScroll(delta: number, offset: number, inChapterPane: boolean): void {
    if (inChapterPane !== this.usesDetailPanes) return
    if (this.chrome.visible && this.detailEntryStage === DetailEntryStage.READY &&
      this.chapterToRestore === undefined && !this.chapterPresentation.selectionMode && this.detailScrollEnabled) {
      this.readMotion.followScroll(delta, offset, this.getUIContext())
    }
  }

  private onReadButtonWillScroll(source: ScrollSource, inChapterPane: boolean): void {
    if (inChapterPane === this.usesDetailPanes) this.readMotion.willScroll(source)
  }

  // During a pane switch the native list may temporarily have no measurable
  // row. Keep the last valid chapter position until measurement recovers.
  private measureChapterRect(scroller: ListScroller, group: number, index: number): RectResult | undefined {
    try {
      const rect = scroller.getItemRectInGroup(group, index)
      this.chapterMeasureFailed = false
      return rect
    } catch (_error) {
      if (!this.chapterMeasureFailed) {
        DiagnosticLogger.warn('manga_detail_page', 'chapter_measure_failed', 'reason=unavailable')
        this.chapterMeasureFailed = true
      }
      return undefined
    }
  }

  private onChapterScroll(inChapterPane: boolean): void {
    if (inChapterPane !== this.usesDetailPanes || !this.chapterScrolling || this.chapterToRestore !== undefined) return
    const index = this.visibleChapterIndex
    const chapter = this.chrome.displayedChapters[index]
    const scroller = inChapterPane ? this.chapterScroller : this.detailScroller
    if (chapter === undefined || scroller.currentOffset().yOffset <= 0) {
      this.chapterPosition = undefined
      return
    }
    const rect = this.measureChapterRect(scroller, this.chapterGroupIndex(inChapterPane), index)
    if (rect === undefined) return
    this.chapterPosition = rect.height > 0 ? { chapterId: chapter.id, y: rect.y, height: rect.height } : undefined
  }

  private restoreChapterPosition(): void {
    const position = this.chapterToRestore
    if (position === undefined) return
    const index = this.chrome.displayedChapters.findIndex((chapter: MangaChapterItem): boolean =>
      chapter.id === position.chapterId)
    if (index < 0) {
      this.chapterToRestore = undefined
      return
    }
    const group = this.chapterGroupIndex(this.usesDetailPanes)
    const scroller = this.usesDetailPanes ? this.chapterScroller : this.detailScroller
    const generation = this.detailReflowGeneration
    const align = (frame: number): void => {
      if (generation !== this.detailReflowGeneration) return
      const y = Math.min(position.y, Math.max(0, this.detailViewportHeight - position.height))
      const rect = this.measureChapterRect(scroller, group, index)
      if (rect !== undefined && rect.height > 0) {
        if (Math.abs(rect.y - y) >= DETAIL_POSITION_TOLERANCE) scroller.scrollBy(0, rect.y - y)
      } else if (rect !== undefined && frame === 1) {
        scroller.scrollToItemInGroup(group, index, false, ScrollAlign.START)
      }
      // A new leading information row and the new title-bar inset can move
      // the chapter again while the first native layout is being applied.
      if (frame < DETAIL_POSITION_SETTLE_FRAMES) {
        this.getUIContext().postFrameCallback(new DetailBodyAfterFrame((): void => { align(frame + 1) }))
      } else {
        this.chapterToRestore = undefined
        this.chapterPosition = rect !== undefined && rect.height > 0 ?
          { chapterId: position.chapterId, y, height: rect.height } : position
      }
    }
    align(1)
  }

  private updateDetailWidth(availableWidth: number): void {
    if (availableWidth === this.detailContentWidth) return
    const switchingPanes = (availableWidth >= DETAIL_PANES_MIN_CONTENT_WIDTH) !== this.usesDetailPanes
    if (!switchingPanes) {
      this.detailContentWidth = availableWidth
      return
    }
    // Native rotation can wrap the outgoing chapter heading before this size
    // callback. Restore the last user scroll position across the two lists.
    this.chapterToRestore = this.chapterPosition
    this.chapterRestoreStarted = false
    this.chapterScrolling = false
    this.visibleChapterIndex = -1
    this.detailReflowGeneration++
    this.detailContentWidth = availableWidth
  }

  private onInformationScroll(offset: number): void {
    this.detailScrollOffset = offset
    this.updateCoverBackdropTransform()
    const showTitle = offset > 160
    if (this.chrome.showTitle !== showTitle) this.chrome.showTitle = showTitle
  }

  private updateCoverBackdropTransform(): void {
    // While scrolling into the page the backdrop moves with the list until
    // it leaves the viewport. Pulling past the top grows it from the top edge.
    const scrollOffset = Math.max(0, this.detailScrollOffset)
    const offset = this.coverBackdropHeight > 0
      ? Math.min(scrollOffset, this.coverBackdropHeight) : scrollOffset
    const pullOffset = Math.max(this.detailTopPullOffset, -this.detailScrollOffset, 0)
    const scale = this.coverBackdropHeight > 0 ? 1 + pullOffset / this.coverBackdropHeight : 1
    if (this.coverBackdropOffset !== offset) this.coverBackdropOffset = offset
    if (this.coverBackdropScale !== scale) this.coverBackdropScale = scale
  }

  private selectedChapterIds(): string[] {
    return this.chrome.displayedChapters.filter((chapter: MangaChapterItem): boolean =>
      this.chapterPresentation.selectedChapterIds.has(chapter.id)).map((chapter: MangaChapterItem): string => chapter.id)
  }

  private downloadSelectedChapters(): void {
    if (!this.chapterPresentation.selectionMode || !this.chrome.chapterDownloadAvailable) return
    this.confirmDownloadFilteredChapters(this.selectedChapterIds(), ChapterBatchDownloadMode.NOT_DOWNLOADED,
      ChapterBatchScope.SELECTED)
  }

  private markSelectedChaptersRead(isRead: boolean): void {
    if (!this.chapterPresentation.selectionMode) return
    this.confirmMarkFilteredChaptersReadState(this.selectedChapterIds(), isRead, ChapterBatchScope.SELECTED)
  }

  private chapterListBottomPadding(): number {
    // Either hand can put the button above a pane. Keep the tail constant
    // throughout a morph so its width never changes the list's scroll extent.
    const readClearance = this.manga === undefined ? 0 : DETAIL_READ_BUTTON_CLEARANCE
    const selectionClearance = this.chapterPresentation.selectionMode ? SELECTION_TOOLBAR_CLEARANCE : 0
    return ThemeConstants.SPACE_XL + Math.max(readClearance, selectionClearance)
  }

  private showsFloatingReadAction(): boolean {
    return this.manga !== undefined && (this.chrome.visible || this.chrome.readButtonInTransition) &&
      this.detailEntryStage === DetailEntryStage.READY &&
      !this.chapterPresentation.selectionMode
  }

  @Builder
  private FloatingReadAction() {
    DetailReadActionSlot({ shown: this.showsFloatingReadAction() }) {
      MangaDetailReadButton({
        chrome: this.chrome,
        motionState: this.readMotion,
        readStyle: this.appearanceState.detailReadStyle,
        themeOpacity: this.appearanceState.detailReadOpacity,
        alignmentMode: this.appearanceState.detailReadPosition,
        label: this.isDetailPending() ? s('manga_detail_loading_chapters') : this.readActionPresentation.label,
        chapter: this.isDetailPending() ? '' : this.readActionPresentation.chapterLabel,
        page: this.isDetailPending() ? '' : this.readActionPresentation.pageLabel,
        loading: this.isDetailPending(),
        canRead: this.hasReadableChapters() || this.serverInstallLabel.length > 0 ||
          (this.progressChapterId() === undefined && this.missingSourceName.length > 0),
        viewportWidth: this.detailContentWidth + ThemeConstants.SPACE_MD * 2,
        leftInset: this.readButtonInsets().left,
        rightInset: this.readButtonInsets().right,
        bottomInset: this.detailSafeArea.bottomAvoidHeight,
        onRead: () => { void this.handleStartReading() },
      })
    }
  }

  private readButtonInsets(): ContentSidePadding {
    const area = this.detailSkeletonSweep.viewport
    return this.detailSafeArea.sidePadding(ThemeConstants.SPACE_MD, area === undefined ? undefined : viewportFromArea(area),
      true, DETAIL_READ_BUTTON_CLEARANCE)
  }

  @Monitor('chrome.chapterPresentation.selectionMode', 'chrome.chapterPresentation.selectedChapterIds',
    'chrome.chapterDownloadAvailable', 'downloadBusy', 'chapters')
  private syncChapterSelectionActions(): void {
    const hasSelection = this.chapterPresentation.selectionMode && this.chapterPresentation.selectedChapterIds.size > 0
    this.chrome.selectedChapterDownloadEnabled = hasSelection && this.chrome.chapterDownloadAvailable && !this.downloadBusy &&
      (!this.chrome.suwayomi || this.batchDownloadChapterIds(Array.from(this.chapterPresentation.selectedChapterIds),
        ChapterBatchDownloadMode.NOT_DOWNLOADED).length > 0)
  }

  @Computed
  private get chapterToolbarActions(): KomaSelectionToolbarAction[] {
    const selected = this.chapterPresentation.selectedChapterIds
    const hasSelection = selected.size > 0
    const work = this.chrome.suwayomi
    const actions: KomaSelectionToolbarAction[] = [
      { id: 'detail-selected-download', icon: $r('sys.symbol.arrow_down_to_line'),
        label: s('chapter_list_selection_download'),
        accessibilityText: this.chrome.suwayomi ? s('suwayomi_device_download') : this.downloadActionTitle(),
        enabled: this.chrome.selectedChapterDownloadEnabled,
        onClick: (): void => { this.downloadSelectedChapters() } },
      { id: 'detail-selected-mark-read', icon: $r('sys.symbol.checkmark_circle'),
        label: s('chapter_list_filter_read'), accessibilityText: s('chapter_list_menu_mark_read'), enabled: hasSelection,
        onClick: (): void => { this.markSelectedChaptersRead(true) } },
      { id: 'detail-selected-mark-unread', icon: $r('sys.symbol.circle'),
        label: s('chapter_list_filter_unread'), accessibilityText: s('chapter_list_menu_mark_unread'), enabled: hasSelection,
        onClick: (): void => { this.markSelectedChaptersRead(false) } },
    ]
    if (work) {
      actions.splice(1, 0, { id: 'detail-selected-server-download', icon: ThemeConstants.SERVER_DOWNLOAD_ICON,
        label: s('suwayomi_to_server_short'), accessibilityText: s('suwayomi_server_download'),
        enabled: work.canDownload(selected), onClick: (): void => { void this.confirmSelectedServerDownloads(work) } })
    }
    return actions
  }

  @Builder
  private ChapterViewport(inChapterPane: boolean) {
    // Keep the list mounted when toggling selection. The action bar overlays
    // only the chapter viewport, and the list tail clears the shared toolbar.
    Stack({ alignContent: Alignment.Bottom }) {
      this.RefreshableDetail(inChapterPane)
      if (this.chapterPresentation.selectionMode) {
        // The toolbar owns its transition and transparent full-screen host.
        // A second transition creates a hit-testable wrapper over all rows.
        KomaSelectionToolbar({ actions: this.chapterToolbarActions, bottomInset: this.detailSafeArea.bottomAvoidHeight })
      }
    }
    .width('100%')
    .height('100%')
  }

  @Computed
  private get detailRefreshSpringEdge(): number {
    // While a finger is down, the refresh container owns the top gesture.
    // The list still needs its native end spring even if its contents fit.
    return this.detailRefreshController.nativeSpringEnabled ? EffectEdge.START | EffectEdge.END : EffectEdge.END
  }

  @Builder
  private InformationList(refreshable: boolean) {
    SecondaryListScaffold({
      surfaceColor: Color.Transparent,
      scroller: this.detailScroller,
      scrollEnabled: this.usesDetailPanes || this.detailScrollEnabled,
      deferPrefetch: !this.chrome.visible,
      alwaysEnableEdgeSpring: !refreshable || !this.detailRefreshController.refreshOwnsEdge,
      springEffectEdge: refreshable ? this.detailRefreshSpringEdge : undefined,
      horizontalPadding: ThemeConstants.SPACE_MD,
      bottomPadding: this.chapterListBottomPadding(),
      listSpace: ThemeConstants.SPACE_LG,
      onScrollStart: () => { this.onChapterScrollStart(false) },
      onScrollStop: () => { this.onChapterScrollStop(false) },
      onWillScroll: (_offset: number, _state: ScrollState, source: ScrollSource) => { this.onReadButtonWillScroll(source, false) },
      onScrollMovement: (delta: number, offset: number) => { this.onReadButtonScroll(delta, offset, false) },
      onDidScroll: (offset: number) => {
        this.onInformationScroll(offset)
        this.onChapterScroll(false)
      },
      onVisibleContentChange: (start: VisibleListContentInfo, end: VisibleListContentInfo) => {
        this.onChapterViewport(start, end, false)
      },
    }) {
      // One information row lays out the visible header, actions and text.
      // The chapter group still creates rows only when they enter the viewport.
      ListItem() {
        Column({ space: ThemeConstants.SPACE_LG }) {
          this.DetailInformationItems()
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      .clip(false)
      if (!this.usesDetailPanes && (this.detailChaptersReady || this.detailEntryStage !== DetailEntryStage.READY)) {
        this.DetailChapterItems()
      }
    }
  }

  @Builder
  private ChapterPane(refreshable: boolean) {
    SecondaryListScaffold({
      surfaceColor: Color.Transparent,
      scroller: this.chapterScroller,
      scrollEnabled: this.detailScrollEnabled,
      deferPrefetch: !this.chrome.visible,
      alwaysEnableEdgeSpring: !refreshable || !this.detailRefreshController.refreshOwnsEdge,
      springEffectEdge: refreshable ? this.detailRefreshSpringEdge : undefined,
      horizontalPadding: ThemeConstants.SPACE_MD,
      bottomPadding: this.chapterListBottomPadding(),
      listSpace: ThemeConstants.SPACE_LG,
      onScrollStart: () => { this.onChapterScrollStart(true) },
      onScrollStop: () => { this.onChapterScrollStop(true) },
      onWillScroll: (_offset: number, _state: ScrollState, source: ScrollSource) => { this.onReadButtonWillScroll(source, true) },
      onScrollMovement: (delta: number, offset: number) => { this.onReadButtonScroll(delta, offset, true) },
      onDidScroll: () => { this.onChapterScroll(true) },
      onVisibleContentChange: (start: VisibleListContentInfo, end: VisibleListContentInfo) => {
        this.onChapterViewport(start, end, true)
      },
    }) {
      this.DetailChapterItems()
    }
  }

  @Builder
  private RefreshableDetail(chapterPane: boolean) {
    if (this.canPullRefreshDetail()) {
      PullRefresh({
        scroller: chapterPane ? this.chapterScroller : this.detailScroller,
        controller: this.detailRefreshController,
        indicatorTop: this.detailSafeArea.topAvoidHeight + ThemeConstants.TITLE_BAR_HEIGHT / 2,
        onRefresh: async (): Promise<void> => { await this.refreshMangaDetail() },
        onScrollEnableChange: (enabled: boolean): void => { this.detailScrollEnabled = enabled },
        onTopPullOffsetChange: chapterPane ? undefined : (offset: number): void => {
          this.detailTopPullOffset = offset
          this.updateCoverBackdropTransform()
        },
      }) {
        if (chapterPane) {
          this.ChapterPane(true)
        } else {
          this.InformationList(true)
        }
      }
    } else if (chapterPane) {
      this.ChapterPane(false)
    } else {
      this.InformationList(false)
    }
  }

  @Builder
  private DetailLayout() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.usesDetailPanes) {
        Row() {
          Stack({ alignContent: Alignment.TopStart }) {
            this.InformationList(false)
          }
          .width(detailInformationPaneWidth(this.detailContentWidth))
          .height('100%')

          Column() {
            this.ChapterViewport(true)
          }
          .layoutWeight(1)
          .height('100%')
        }
        .width('100%')
        .height('100%')
      } else {
        this.ChapterViewport(false)
      }
    }
    .width('100%')
    .height('100%')
    .scale({ x: this.chrome.readerBackdropScale, y: this.chrome.readerBackdropScale })
  }

  @Builder
  private DetailFailureFeedback(ownsMissingSourceFeedback: boolean) {
    if (!(this.missingSourceName.length > 0 && !ownsMissingSourceFeedback)) {
      if (this.detailAuthentication !== null) {
        Column({ space: ThemeConstants.SPACE_MD }) {
          Text(s('source_login_required')).width('100%').fontSize(ThemeConstants.FONT_SIZE_META).fontColor(ThemeConstants.TEXT_SECONDARY)
          KomaActionButton({ label: s('source_login'), kind: 'primary', action: () => { this.authenticateSource() } })
        }.width('100%')
      } else {
        Column({ space: ThemeConstants.SPACE_MD }) {
          Text(this.feedbackText).width('100%').fontSize(ThemeConstants.FONT_SIZE_META).fontColor(ThemeConstants.TEXT_SECONDARY)
          if (this.serverInstallLabel.length > 0) {
            KomaActionButton({ label: s(this.serverInstallLabel), busy: this.serverInstallBusy,
              action: (): void => { void this.installServerSource() } })
          } else if (this.sourceDetailContentState === SourceDetailContentState.ERROR && this.missingSourceName.length > 0) {
            KomaActionButton({ label: s('device_sync_find_source'), action: () => { this.openMissingSourceRecovery() } })
          } else if (this.sourceDetailContentState === SourceDetailContentState.ERROR && this.canReloadSourceDetail()) {
            KomaActionButton({ label: s('common_retry'), action: () => { void this.refreshMangaDetail() } })
          }
        }.width('100%')
      }
    }
  }

  build() {
    if (this.languageState.effectiveLocale.length >= 0) {
      Stack({ alignContent: Alignment.TopEnd }) {
        SourceAuthenticationSheetHost({ request: this.authentication, active: this.chrome.formRouteActive })
        Column() {}.width(0).height(0)
          .bindSheet($$this.pageBookmarksShown, this.BookmarkSheet, komaModalSheetOptions({
            detents: [SheetSize.MEDIUM, SheetSize.LARGE], showClose: false, enableOutsideInteractive: false,
            onDisappear: (): void => { this.finishPageBookmarks() },
          }))
        Column() {}.width(0).height(0)
          .bindSheet($$this.favoriteMatchesShown, this.FavoriteMatchesSheet, komaSheetOptions({
            height: SheetSize.MEDIUM, detents: [SheetSize.MEDIUM, SheetSize.LARGE],
            showClose: false, enableOutsideInteractive: false, enableFloatingDragBar: true,
            onDisappear: (): void => { this.finishFavoriteMatch() },
          }))
        Column() {}.width(0).height(0)
          .bindSheet($$this.favoriteCategoryPickerShown, this.FavoriteCategoryPicker, libraryCategoryPickerSheetOptions())
        Column() {}.width(0).height(0)
          .bindSheet($$this.notesEditorShown, this.NotesEditor, komaSheetOptions({
            detents: [SheetSize.LARGE], showClose: false, enableFloatingDragBar: true,
          }))
        Column() {}
          .width(0)
          .height(0)
          .bindSheet($$this.detailWebChallengeShown, this.DetailWebChallengeSheet, komaSheetOptions({
            detents: [SheetSize.LARGE], showClose: false,
            enableOutsideInteractive: false, enableFloatingDragBar: true,
            onDisappear: () => { this.finishDetailWebChallengeDismiss() },
          }))
        KomaManagedSheet({ presentation: this.trackingSheet, anchorSize: 0,
          canDismiss: (): boolean => !this.trackerMappingBusy && !this.trackerSyncBusy,
          onClosed: (): void => {
            this.leaveTrackingSearch()
            this.trackingAliases.reset(this.trackingSearchChrome)
            const route = this.trackingSettingsPending && this.chrome.visible
            this.trackingSettingsPending = false
            if (route) this.onOpenTextAi()
          },
          options: {
            height: SheetSize.FIT_CONTENT,
            detents: [this.trackingSheetHeight(), SheetSize.LARGE],
            detentSelection: this.trackingSheetHeight(),
            onTypeDidChange: (type: SheetType) => { this.trackingSheetType = type },
            scrollSizeMode: ScrollSizeMode.CONTINUOUS,
            showClose: false, enableFloatingDragBar: true,
          } }) {
          this.TrackingSheet()
        }
        SourceCommentsHost({ shown: this.commentsShown, registry: this.sourceRegistry, target: this.commentsTarget,
          isVisible: () => this.commentsShown && this.chrome.visible,
          onClose: () => { this.commentsShown = false }, onOpenTextAi: this.onOpenTextAi })
        Column() {}.width(0).height(0)
          .bindSheet($$this.coverEnhancementShown, this.CoverEnhancement, komaModalSheetOptions({
            height: SheetSize.FIT_CONTENT, detents: [this.coverEnhancementHeight(), SheetSize.LARGE],
            detentSelection: this.coverEnhancementHeight(), showClose: false, enableOutsideInteractive: false,
            scrollSizeMode: ScrollSizeMode.CONTINUOUS,
            onDisappear: (): void => { this.coverEnhancementComic = undefined },
          }))
        // Dim the whole viewport. Only the foreground recedes. Keep the
        // live blur at its scroll position and original pane width, even
        // during rotation, so the top and sides never expose a solid rim.
        Stack({ alignContent: Alignment.TopStart }) {
          this.CoverBackdrop()
          this.DetailLayout()
        }
        .width('100%').height('100%')
        .backgroundColor(ThemeConstants.BG_SUB)
        .brightness(this.chrome.readerBackdropBrightness)
        this.FloatingReadAction()
        this.DetailEntrySkeletonSweepLayer()
      }
      .width('100%')
      .height('100%')
      // The unscaled viewport must darken along with the shrinking page.
      // Use the same backing fill as the card transition in Index.
      .backgroundColor(this.readerBackdropColor)
      .onTouch((event: TouchEvent): void => {
        if ((this.appearanceState.detailReadPosition === MangaDetailReadPosition.FOLLOW_OPERATION ||
          this.appearanceState.detailReadPosition === MangaDetailReadPosition.HYBRID) &&
          this.showsFloatingReadAction()) {
          this.readMotion.followOperation(event, this.detailContentWidth + ThemeConstants.SPACE_MD * 2)
        }
      })
      .onAreaChange((_old: Area, area: Area): void => {
        this.detailSkeletonSweep.viewport = area
        this.queueDetailSkeletonSweepPath()
      })
      .onSizeChange((_old: SizeOptions, size: SizeOptions): void => {
        const width = Number(size.width)
        const height = Number(size.height)
        const transition = connectMangaDetailTransition()
        const token = this.params.transitionToken
        if (transition.owns(token) && transition.isCoverExpand()) {
          const generation = this.detailMountGeneration
          this.getUIContext().postFrameCallback(new DetailBodyAfterFrame((): void => {
            if (generation === this.detailMountGeneration && transition.owns(token)) {
              MangaDetailTransitionCoordinator.syncDetailCoverTarget(this.getUIContext())
            }
          }))
        }
        if (height > 0 && height !== this.detailViewportHeight) this.detailViewportHeight = height
        if (Number.isFinite(width) && width > 0) {
          const availableWidth = Math.max(0, width - 2 * ThemeConstants.SPACE_MD)
          this.updateDetailWidth(availableWidth)
        }
      })
    }
  }
}

function sameDetailChapterRow(left: MangaChapterItem, right: MangaChapterItem): boolean {
  return left.id === right.id && left.title === right.title && left.chapterNumber === right.chapterNumber &&
    left.volumeNumber === right.volumeNumber && left.readingOrder === right.readingOrder &&
    left.readingGroup === right.readingGroup && left.readingVariantGroup === right.readingVariantGroup &&
    left.readingVariantSequence === right.readingVariantSequence &&
    left.continuationEligible === right.continuationEligible &&
    left.localReadingIndex === right.localReadingIndex && left.scanlator === right.scanlator &&
    left.language === right.language && left.dateUpload === right.dateUpload &&
    (left.pageCount ?? 0) === (right.pageCount ?? 0) && left.isRead === right.isRead &&
    (left.isBookmarked === true) === (right.isBookmarked === true) && left.isDownloaded === right.isDownloaded &&
    left.downloadStatus === right.downloadStatus && left.downloadProgress === right.downloadProgress
}

function mangaDetailFromComic(comic: Comic, registry: SourceRuntimeRegistry): MangaDetail {
  let status = comic.sourceMetadata?.status as MangaStatus | undefined ?? MangaStatus.UNKNOWN
  if (comic.localMetadata?.status === 'ongoing') {
    status = MangaStatus.ONGOING
  } else if (comic.localMetadata?.status === 'completed') {
    status = MangaStatus.COMPLETED
  } else if (comic.localMetadata?.status === 'hiatus') {
    status = MangaStatus.HIATUS
  } else if (comic.localMetadata?.status === 'cancelled') {
    status = MangaStatus.CANCELLED
  }
  return {
    id: comic.sourceRuntimeId === undefined ? comic.id : comic.remoteResourceId ?? comic.id,
    title: comic.title,
    author: comicDisplayAuthor(comic),
    artist: comic.sourceMetadata?.artist,
    contentRating: comic.sourceMetadata?.contentRating,
    // A phone catalogue saved by an older version can still contain empty genres.
    tags: comic.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE ? suwayomiTags(comic.sourceMetadata?.tags) :
      comic.sourceMetadata?.tags?.slice(),
    description: comic.subtitle,
    coverUrl: comic.coverUri,
    status,
    chapterCount: comic.chapterCount,
    isInLibrary: true,
    sourceId: comic.sourceRuntimeId,
    sourceImageId: comic.remoteResourceId,
    sourceName: comic.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE ? comic.sourceMetadata?.sourceName :
      comic.sourceRuntimeId === undefined ? '' :
      (registry.list().find((entry) => entry.sourceId === comic.sourceRuntimeId)?.manifestName?.trim() ||
        comic.sourceMetadata?.sourceName?.trim() || s('library_source_package')),
    url: comic.sourcePath,
    webUrl: comic.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE ? undefined : comic.sourceMetadata?.webUrl,
  }
}

function chapterPagesAreLocalOffline(sourceKind: ComicSourceKind): boolean {
  return sourceKind === ComicSourceKind.LOCAL_ARCHIVE || sourceKind === ComicSourceKind.LOCAL_FOLDER
}

function mangaChapterItemFromComicChapter(chapter: Chapter, sourceKind: ComicSourceKind): MangaChapterItem {
  return {
    id: chapter.id,
    title: chapter.title,
    chapterNumber: chapter.chapterNumber ?? (sourceKind !== ComicSourceKind.PRIVATE_LIBRARY &&
      chapter.continuationEligible === undefined ? chapter.index + 1 : undefined),
    volumeNumber: chapter.volumeNumber,
    readingOrder: chapter.readingOrder,
    readingGroup: chapter.readingGroup,
    readingVariantGroup: chapter.readingVariantGroup,
    readingVariantSequence: chapter.readingVariantSequence,
    continuationEligible: chapter.continuationEligible,
    localReadingIndex: chapterPagesAreLocalOffline(sourceKind) ? chapter.index : undefined,
    scanlator: chapter.scanlator,
    language: chapter.language,
    dateUpload: chapter.dateUpload,
    pageCount: chapter.pageCount,
    isRead: false,
    isDownloaded: chapterPagesAreLocalOffline(sourceKind) && chapter.pageCount > 0,
    downloadStatus: chapterPagesAreLocalOffline(sourceKind) && chapter.pageCount > 0 ? 'downloaded' : undefined,
  }
}


function missingMangaDetail(mangaId: string | undefined, sourceId: string | undefined): MangaDetail {
  const normalizedMangaId = mangaId?.trim() ?? ''
  const normalizedSourceId = sourceId?.trim() ?? ''
  return {
    id: normalizedMangaId.length > 0 ? normalizedMangaId : 'missing-manga',
    title: normalizedMangaId.length > 0 ? normalizedMangaId : AppStrings.get('manga_detail_title_fallback'),
    status: MangaStatus.UNKNOWN,
    sourceId: normalizedSourceId.length > 0 ? normalizedSourceId : undefined,
    sourceImageId: normalizedMangaId.length > 0 ? normalizedMangaId : undefined,
    sourceName: normalizedSourceId,
    chapterCount: 0,
    isInLibrary: false,
  }
}
