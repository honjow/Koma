import { PageBookmark } from '../model/PageBookmark'
import { sourceSettingsFingerprint } from '../sourceRuntime/SourceSettingsIdentity'
import { ChapterOrderWorkbench, ChapterOrderWorkbenchRoute } from './ChapterOrderWorkbench'
import { SuwayomiSelectionFilters } from './SuwayomiFilters'
import { SuwayomiWork } from '../model/SuwayomiWork'
import { PrivateLibraryRequestError } from '../remote/PrivateLibraryRequest'
import { privateLibraryFailureMessage } from '../model/PrivateLibraryFeedback'
import { copyCustomCover, discardUncommittedComicCover, saveComicPersonalization } from '../model/ComicPersonalization'
import { komaDeviceMaterialPreset, komaHdsMaterial, komaBlurDisabled, komaTitleBarStyle } from '../theme/KomaMaterial'
import { CachedCoverImage } from '../components/CachedCoverImage'
import { ReadButtonBounds, ReaderCardBounds, ReaderCardEntry, ReaderEntrySurface, readerCardBounds } from '../state/ReaderEntrySurface'
import { ReadButtonTransition } from '../navigation/ReadButtonTransition'
import { MangaDetailTransitionCoordinator, MANGA_DETAIL_MODERN_SHELF_SURFACE_ID, MANGA_DETAIL_ROOT_ID,
  MANGA_DETAIL_ROOT_TABS_ID } from '../navigation/MangaDetailTransitionCoordinator'
import { MangaDetailTransitionCoverSource, sameTransitionCover } from '../state/MangaDetailTransitionCoverSource'
import { connectMangaDetailTransition, MangaDetailTransitionState, MangaDetailTransitionPhase } from '../state/MangaDetailTransitionState'
import { appDeviceSync } from '../deviceSync/DeviceSyncRuntime'
import { RootTabMotion } from '../state/RootTabMotion'
import { LibraryContentMotion } from '../state/LibraryMotion'
import { LibraryGridFrame } from '../state/LibraryGridMotion'
import { noteRootScroll, noteRootTouch } from '../state/RootScrollActivity'
import { SyncGroup } from '../deviceSync/DeviceSyncFacts'
import { SyncReadingWorkConflict } from '../deviceSync/DeviceSyncEngine'
import { continuationResumeResolution, SyncReadingWorkProgress } from '../deviceSync/DeviceSyncData'
import { DeviceSyncConnectionPage, DeviceSyncHuaweiCloudPage, DeviceSyncOverviewPage, DeviceSyncReviewPage, DeviceSyncReviewReason,
  DeviceSyncWebDavChrome, DeviceSyncWebDavPage } from './DeviceSyncPages'
import { ImagePluginsPage } from './ImagePluginsPage'
import { ImageRuleStore } from '../model/ImageRuleStore'
import { AppearanceState, connectAppearanceState } from '../state/AppearanceState'
import { ResumeMiniBarMode } from '../model/AppearancePreferenceValues'
import { shouldHideBottomBarOnScroll } from '../model/BottomBarDisplayMode'
import { isCompactChromeWindow, resolveDynamicHideTitleBarFlags } from '../model/WindowChromePolicy'
import { connectImageRuleState, ImageRuleState } from '../state/ImageRuleState'
import { SourceCatalogSectionsBuilder, SourceCatalogSectionsParams, SOURCE_MANAGER_SECTIONS_HEIGHT } from '../components/SourceCatalogSections'
import { connectSourcePackageBatch, SourcePackageBatchState } from '../state/SourcePackageBatchState'
import { ImagePluginsRequest } from '../model/ImagePluginManagement'
import { ReaderPreferencesStore } from '../model/ReaderPreferencesStore'
import { LibraryUpdatesPage } from './LibraryUpdatesPage'
import { PullRefreshController } from '../components/PullRefresh'
import { classifyLibraryUpdateSummary, LibraryUpdateResultStore } from '../model/LibraryUpdateResultStore'
import { countLibraryUpdateNewChapters } from '../model/LibraryUpdateService'
import { setCachedLibraryChapterUpdates } from '../model/LibraryChapterUpdates'
import { SourceSubscriptionsPage } from './SourceSubscriptionsPage'
import { TextStyleMode } from '@kit.UIDesignKit'
import { SourceCatalogPageChrome } from '../state/SourceCatalogPageChrome'
import { SourceCatalogHeaderActionsParams } from '../components/SourceCatalogHeaderActions'
import { BrowseCatalogTitleBottomBuilder, BrowseCatalogTitleBottomParams } from '../components/BrowseCatalogTitleBottom'
import { appSourceCatalogFilters, serverFilters, SourceCatalogFilterState } from '../state/SourceCatalogFilterState'
import { appSourcePackageLocalImport, SourcePackageLocalImport } from '../sourceRuntime/SourcePackageLocalImport'
import { requireSourceUseNotice, showSourceUseNotice } from '../components/ui/SourceUseNotice'
import { connectReaderDisplayPreview, ReaderDisplayPreviewState } from '../state/ReaderDisplayPreviewState'
import { ReaderBrightnessController } from '../model/ReaderBrightnessController'
import { ReaderDisplaySettings } from '../model/ReaderDisplaySettings'
import { applyBackgroundLibraryResults, synchronizeBackgroundMaintenance } from '../model/BackgroundMaintenance'
import { SuwayomiSync } from '../model/SuwayomiSync'
import { mergeSuwayomiChapter } from '../model/SuwayomiProgress'
import { resolveSuwayomiPages } from '../model/SuwayomiReading'
import { requestSuwayomiInstall } from '../components/SuwayomiExtensionAction'
import { RemoteServerStore } from '../model/RemoteServerStore'
import { SuwayomiSourceInstall, unavailableSuwayomiSource } from '../model/SuwayomiSourceInstall'
import { bindRemoteProgressLibrary } from '../model/RemoteProgressBootstrapSync'
import { SourcePackageManagerCache, appSourcePackageManagerCache } from '../viewmodel/SourcePackageManagerCache'
import { sourceChapterOrderFor } from '../sourceRuntime/SourceRuntimeAppRegistry'
import { komaMenuOptions, komaToastOptions, komaShowToast, komaAlertOptions, komaLoadingDialogOptions,
  komaCustomDialogOptions } from "../theme/KomaPopupOptions"
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { OfflineDownloadService } from '../model/OfflineDownloadService'
import { connectDownloadCbzConversionQueue } from '../state/DownloadCbzConversionQueue'
import { AutomaticDownloadController } from '../model/AutomaticDownloadController'
import { ReadDownloadCleanup } from '../model/ReadDownloadCleanup'
import {
  appReaderContinuation,
  connectReaderContinuationRuntimeState,
  ReaderContinuationRuntimeState,
  ReaderContinuationSnapshot,
  RestoredContinuationTask,
} from '../continuation/ReaderContinuationService'
import {
  buildSourceRequestFromContinuation,
  canContinueSourceSession,
  ReaderContinuationPayload,
  resolveContinuationPageIndex,
} from '../continuation/ReaderContinuationPayload'
import { connectContinuationState, ContinuationState } from '../state/ContinuationState'
import {
  getInstalledSourcePackage,
  setEnabled as setSourcePackageEnabled,
  sourceDisplayName,
} from '../sourceRuntime/SourceRuntimeAppRegistry'
import { SourceIndexService } from '../sourceRuntime/SourceIndexService'
import { common } from '@kit.AbilityKit'
import { hiTraceMeter } from '@kit.PerformanceAnalysisKit'
import { KomaReaderEntryStage, KomaReaderLabPage } from '../readerLab/KomaReaderLabPage'
import { KomaReaderCatalogHost, KomaReaderChapterCatalogUpdate } from '../readerLab/KomaReaderCatalogHost'
import { KomaReaderFailure } from '../readerLab/KomaReaderFailure'
import { comicArchiveExtractionRoot } from '../import/ComicArchiveBookmarks'
import { readOrderedEpubImages } from '../import/EpubArchiveReader'
import { planLegacyEpubOrder } from '../import/LegacyEpubOrder'
import { isPersistedLocalZip, LocalZipRepair, matchesLocalZipRepair, prepareLocalZipRepairs } from '../import/LocalZipPageOrder'
import { SourceFailureDetails, SourceRuntimeError } from '../model/SourceRuntimeError'
import { createKomaReaderLabOfflineConfig } from '../readerLab/KomaReaderLabOfflineConfig'
import { ReaderLabLaunchState, ReaderLabRequest, connectReaderLabLaunch, ReaderRouteTransition } from '@reader-kit/ui'
import { ReaderCancellation, ReaderObservedPosition, ReaderUnitKey } from '@reader-kit/core'
import {
  BlurStrategy,
  DynamicHideParams,
  HdsNavDestination,
  HdsNavigation,
  HdsAnimationMode,
  HdsBarStyle,
  HdsNavigationMenuItemOptions,
  HdsNavDestinationTitleMode,
  HdsNavigationTitleMode,
  HdsTabs,
  HdsTabsController,
  HdsTabsFloatingStyle,
  HideMode,
  BottomBuilderShowType,
} from '@kit.UIDesignKit'
import { AdvancedDialogV2Button, ComponentContent, CustomContentDialogV2, LoadingDialogV2, SymbolGlyphModifier, UIUtils } from '@kit.ArkUI'
import { ReaderSourceSurface, sourceBackdropColor } from '../components/ReaderSourceSurface'
import { LibraryPage, LibraryTitleBarPresentation } from './LibraryPage'
import { LibraryModernHeader, LibraryModernHeaderState, PRIVATE_SHELF_MORE_BUTTON } from '../components/LibraryModernHeader'
import { BrowsePage, PrivateBrowseSourceKey } from './BrowsePage'
import { HistoryPage } from './HistoryPage'
import { FootprintsPage, FootprintChrome } from './FootprintsPage'
import { ReadingStatisticsPage } from './ReadingStatisticsPage'
import { util } from '@kit.ArkTS'
import { FootprintStore } from '../model/FootprintStore'
import { footprintParent, FootprintWork, PRIVATE_FOOTPRINT_PREFIX } from '../model/FootprintTimeline'
import { privateFootprint, privateFootprintTarget, privateHistoryAlbum, privateReaderFootprint } from '../model/PrivateLibraryWork'
import type { MangaDetail } from '../model/MangaDetailModels'
import { ReadingSessionRecorder, ReadingSessionRecord } from '../model/ReadingStatistics'
import { TrackerPreferencesStore } from '../model/TrackerModels'
import { RemoteReadHistoryEntry, copyRemoteReadHistoryEntry, webDavHistoryDirectory } from '../model/RemoteReaderSession'
import { SearchPage } from './SearchPage'
import { CatalogSearchTitleFieldContentBuilder, ModelSearchTitleFieldContentBuilder, CatalogModelSearchTitleFieldContentBuilder, SEARCH_TITLE_BOTTOM_HEIGHT, SearchTitleFieldContentBuilder } from '../components/SearchTitleField'
import { SettingsPage, SettingsPaneKey, settingsPaneTitle, usesWideSettingsHome } from './SettingsPage'
import { MEMBERSHIP_ENABLED } from '../membership/MembershipBuild'
import { appMembership, MembershipService } from '../membership/MembershipService'
import { MembershipAccountContent } from '../membership/MembershipViews'
import { CollapsingCategoriesLabPage } from './CollapsingCategoriesLabPage'
import { buildResumeMiniBarContent, MINI_BAR_ARTWORK_ID, MINI_BAR_COVER_ID, MINI_BAR_ID, ResumeMiniBarContentParams,
  ResumeMiniBarDestination } from '../components/LibraryResumeMiniBar'
import { KomaModalContent, komaModalCloseAction, komaModalTitleBarOptions } from '../components/KomaModalScaffold'
import { KomaModalNavigation, KomaModalNavigationScaffold } from '../components/KomaModalNavigation'
import { KomaManagedSheet, KomaSheetPresentation, createKomaSheetPresentation } from '../components/KomaManagedSheet'
import { FormTitleActionState } from '../state/FormTitleActionState'
import { MODEL_SOURCE_ADD_BUTTON_ID, ModelSourcesTitleAction } from '../components/KomaTranslationSourcesContent'
import { KomaMenuController, KomaMenuAction, KomaMenuGroup, komaTitleMoreIcon } from '../components/ui/KomaMenuController'
import { ImportPage, LocalFolderImportPersistResult } from './ImportPage'
import { LocalArchiveImportChoice, LocalImportCoordinator, pickArchiveUris } from '../import/LocalImportCoordinator'
import { importLinkedArchive, releaseLinkedArchive } from '../import/LocalLinkedArchive'
import { LocalArchiveImportDialog } from '../components/LocalArchiveImportDialog'
import { LocalFolderImportChoice, LocalFolderImportDialog } from '../components/LocalFolderImportDialog'
import { LocalImportCommitService } from '../import/LocalImportCommitService'
import { LocalImportedCoverQueue } from '../import/LocalImportedCoverQueue'
import { isEpubArchivePath, isPdfArchivePath } from '../import/ImageSortUtils'
import { localFolderArchiveCoverChapter } from '../import/LocalFolderArchiveCover'
import { LegacyZipImportMigration } from '../import/LegacyZipImportMigration'
import { managedLocalArchiveHash } from '../import/ManagedLocalArchive'
import { MangaDetailPage } from './MangaDetailPage'
import { MangaWebPage } from './MangaWebPage'
import { SourceWebVerificationDestination } from './SourceWebVerificationDestination'
import { resolveSourceChapterList, SourceChapterListResult } from '../model/SourceChapterListResolver'
import { appSourceHealthBatch, beginSourceHealthObservation, catalogHealthCheckOrder, prepareSourceHealth,
  SourceHealthBatch } from '../model/SourceHealthCheck'
import { SourceBrowsePreferencesStore } from '../model/SourceBrowsePreferencesStore'
import { BrowseRootSection, SourceBrowseState, connectSourceBrowseState } from '../state/SourceBrowseState'
import { sourceMatchesCatalogFilters } from '../model/SourceCatalogPresentation'
import { compareSourceNames } from '../sourceRuntime/SourceListOrder'
import {
  ReaderChapterDescriptor,
  ReaderChapterOpenIntent,
  cloneReaderChapterDescriptor,
  firstReaderChapter,
  needsSourceCatalogChronology,
  readerChapterNavigation,
} from '../model/ReaderChapterSequence'
import { SourceBrowsePage } from './SourceBrowsePage'
import {
  chapterReadingChaptersFor, chapterReadingMetadataPendingFor, chapterReadingPolicyFor, chapterReadingSortFor,
} from '../model/ChapterListPreferencesStore'
import { SourceWebFetchBridgeHost } from '../components/SourceWebFetchBridgeHost'
import { SourceSearchPage } from './SourceSearchPage'
import { SourceMangaGrid } from '../components/SourceMangaGrid'
import { MangaGridItem } from '../components/MangaGridItem'
import { MangaMigrationPage } from './MangaMigrationPage'
import { mihonSourceCandidate } from '../model/MihonImportPlanning'
import { MihonImportService } from '../model/MihonImportService'
import { LibraryFilterStore } from '../model/LibraryFilterStore'
import { LibraryPageUpdateState } from '../state/LibraryPageUpdateState'
import { SourceMangaDetailSnapshot, sourceMangaDetailSnapshotCache } from '../model/SourceMangaDetailSnapshotCache'
import { LocalMangaMigration } from '../viewmodel/LocalMangaMigration'
import { SuwayomiMigration } from '../viewmodel/SuwayomiMigration'
import type { MangaMigrationProvider } from '../viewmodel/MangaMigrationProvider'
import type { SuwayomiMigrationOrigin, SuwayomiMigrationRequest } from '../model/SuwayomiMigrationService'
import { MigrationCommand } from '../state/MangaMigrationRouteChromeState'
import { aliasAction } from '../components/TitleAliasSearch'
import { MangaMigrationRouteParam, MangaMigrationSearchRouteParam } from '../common/RouterHelper'
import { SOURCE_SEARCH_TITLE_BOTTOM_HEIGHT, SourceSearchTitleFieldContentBuilder } from '../components/SourceSearchTitleField'
import { SOURCE_BROWSE_TITLE_BOTTOM_HEIGHT, SourceBrowseTitleFieldContentBuilder } from '../components/SourceBrowseTitleField'
import { KomgaSeriesPage, KomgaSeriesRouteParam } from './KomgaSeriesPage'
import { SuwayomiBrowsePage } from './SuwayomiBrowsePage'
import { SuwayomiServerPage } from './SuwayomiServerPage'
import { SuwayomiChapter, SuwayomiManga, suwayomiComicId, suwayomiDownloadedComic, suwayomiDownloadIdentity,
  SuwayomiDownloadIdentity, suwayomiSavedCatalogue } from '../remote/SuwayomiModels'
import { SuwayomiRoute, SuwayomiScreen, SuwayomiVisibility } from '../state/SuwayomiNavigation'
import { KavitaBrowsePage, KavitaBrowseRouteParam } from './KavitaBrowsePage'
import { OpdsBrowsePage, OpdsBrowseRouteParam } from './OpdsBrowsePage'
import { WebDavBrowsePage, WebDavBrowseRouteParam } from './WebDavBrowsePage'
import { LibraryCategoryManagementChrome } from '../model/HostedCategories'
import { LibraryCategoryManagementPage } from './LibraryCategoryManagementPage'
import { KomgaServerPage } from './KomgaServerPage'
import { KavitaServerPage } from './KavitaServerPage'
import { OpdsServerPage } from './OpdsServerPage'
import { SourcePackageManagerPage } from './SourcePackageManagerPage'
import { WebDavServerPage } from './WebDavServerPage'
import { DownloadsPage } from './DownloadsPage'
import { DownloadsChrome, DownloadsCommand } from '../state/DownloadsChrome'
import { LibraryUpdatesChrome } from '../state/LibraryUpdatesChrome'
import { BackupManagementPage } from './BackupManagementPage'
import { BackupRestoreActivity } from '../model/BackupRestoreActivity'
import { TrackerSettingsPage } from './TrackerSettingsPage'
import { PrivateLibraryDisplay, PrivateLibraryRoute } from '../state/PrivateLibraryDisplay'
import { RouteName, TabIndex, tabLabel } from '../common/Constants'
import { MangaDetailTitleAction, MangaDetailRouteChromeState } from '../state/MangaDetailRouteChromeState'
import {
  MangaDetailRouteParam,
  MangaDetailSearchReturn,
  MangaWebRouteParam,
  RouterHelper,
  SearchRouteParam,
  SourceBrowseRouteParam,
  SourcePackageManagerRouteParam,
  SourceRelatedRouteParam,
  SourceSearchRouteParam,
} from '../common/RouterHelper'
import { KomaTabBounce, KomaTabIcon } from '../components/KomaTabIcon'
import { ThemeConstants } from '../theme/ThemeConstants'
import { optionalColor } from '../theme/OptionalColor'
import {
  LibraryPresentationByComicId,
  ContinueReadingCardViewModel,
  sameContinueReadingCard,
  createLibraryContinueReadingCard,
  MOCK_LIBRARY_READER_SESSION,
  createMockLibraryPresentationMap,
  createSeededLibraryStore,
} from '../model/MockLibraryData'
import {
  Chapter,
  findObservedChapter,
  Comic,
  ComicId,
  ComicSourceKind,
  isLinkedArchive,
  copyComicShell,
  ReadingDirection,
  Page,
  ReadingProgress,
  copyChapter,
  readingProgressPageIndex,
  setCompleteSourceChapterCatalog,
} from '../model/ComicModels'
import {
  LocalLibraryFolderScanResult,
  buildKnownLocalLibraryFolderSeriesFromComics,
  folderArchiveCoverChapter,
  localLibraryFolderRootUriFromComic,
  localLibraryFolderRootUrisFromComics,
  localLibraryFolderUri,
} from '../model/LocalLibraryFolderContract'
import {
  activateLocalLibraryFolderAccess,
  activateLocalLibraryFolderAccessForComics,
  canImportLocalLibraryFolder,
} from '../model/LocalLibraryFolderAccessService'
import { LocalLibraryFolderRescanActionResult } from '../model/LocalLibraryRefreshService'
import { LibraryStore } from '../model/LibraryStore'
import { shelfCategorySnapshotReader, StartupShelf, STARTUP_SHELF_KEY } from '../model/UserDataSnapshot'
import type { LibraryShelfSyncEdits } from '../model/LibraryRdbStorage'
import { isPrivateLibraryComic, privateLibraryCategoryIds, showLibraryComic, visibleLibraryMembership } from '../model/LibraryPrivacyVisibility'
import { nextReaderBook, readerShelfBooks, ReaderNextBook, ReaderShelfScope } from '../model/ReaderNextBook'
import { connectLibraryPrivacyState, LibraryPrivacyAuthResult, LibraryPrivacyState, libraryPrivacyAuthMessage } from '../state/LibraryPrivacyState'
import { KomaIconButton } from '../components/ui/KomaIconButton'
import { KomaEmptyState } from '../components/ui/KomaEmptyState'
import { LibraryPrivacyUnlockButton } from '../components/LibraryPrivacyUnlockButton'
import {
  AppFilesLibraryStorePersistenceAdapter,
  LibraryStorePersistenceService,
  LocalFolderCategoryChoice,
  LocalFolderImportCatalog,
  LocalFolderImportTarget,
  LocalFolderRemovedWork,
  LocalFolderRestoreSelection,
  applyLibraryShelfSyncEdits,
  editComicCategoriesAndPersistLibraryStore,
  isRemovableLocalComic,
  isRemovableShelfComic,
  linkedLocalFolderCategory,
  localLibraryFolderComicsForRoot,
  localLibraryFolderImportCatalog,
  removedLocalFolderWorks,
  removeComicAndPersistLibraryStore,
  removeComicsAndPersistLibraryStore,
  retainLibrarySourceNameAndPersist,
  retainLibrarySourceNamesAndPersist,
  resolveLocalFolderImport,
  upsertComicAndPersistLibraryStore,
  upsertLocalLibraryFolderScanAndPersistLibraryStore,
  upsertLocalLibraryFolderRescanAndPersistLibraryStore,
} from '../model/LibraryPersistence'
import { OfflineDownloadQueueStore } from '../model/OfflineDownloadQueueStore'
import { validateStoredDownloadManifestAsync } from '../model/OfflineDownloadManifestWorker'
import {
  OfflineDownloadedChapterStatus,
  OfflineDownloadManifestValidation,
} from '../model/OfflineDownloadStore'
import {
  ensureKomaContentStorageBase,
  komaContentStorageBase,
  komaRuntimeStorageKey,
} from '../model/KomaContentStorage'
import {
  appReaderSessionStore,
  InMemoryReaderSessionStore,
  PersistentReaderSessionStore,
  ReaderSessionConfig,
  ReadingPresentationChange,
  ReaderSessionStore,
  cloneReaderSessionConfig,
  createReaderSessionConfigFromComic,
  getReaderSessionPageId,
} from '../model/ReaderSessionStore'
import { SourceChapterPageFailure, SourceChapterPageHydrator, SourceChapterPageHydrationResult,
  SourceChapterPagesResolveResult, resolveSourceChapterPages, sourceChapterPagesMatchSettings } from '../model/SourceChapterPageHydrator'
import {
  SourceReadHistoryEntry,
  SourceReaderCatalogMode,
  SourceReaderSessionRequest,
  cloneSourceReaderSessionRequest,
  mergeSourceReaderResumeRequest,
  publishedSourceReaderCatalog,
  sourceReadHistoryEntryFromRequest,
  sourceReaderSessionRequestFromHistory,
  sourceReaderSessionRequestForChapter,
} from '../model/SourceReaderSession'
import { SourceRuntimeRegistry, sourceRuntimeEntryEnabled } from '../sourceRuntime/SourceRuntimeRegistry'
import { SourceRuntimeRegistryInstalledSourceSummary } from '../sourceRuntime/SourceRuntimeRegistry'
import { connectSourceRuntimeState, SourceRuntimeState } from '../state/SourceRuntimeState'
import { SourceManga } from '../model/SourceModels'
import {
  appSourceRuntimeRegistry,
  bootstrapSourceRuntimeAppRegistry,
} from '../sourceRuntime/SourceRuntimeAppRegistry'
import { appSourceSettingsStore, configureSourceSettingsStore } from '../sourceRuntime/SourceSettingsStore'
import { SourcePrivateSessionHost } from '../sourceRuntime/SourcePrivateSessionHost'
import { appSourceWebSessionStore, sourceWebOrigin, sourceWebPackageIdentity } from '../sourceRuntime/SourceWebSessionStore'
import { openSourceWebSession, prepareSourceWebSession } from '../sourceRuntime/SourceWebSessionNavigation'
import { clearSourceRejectedRequest, sourceRejectedRequestUrl } from '../sourceRuntime/SourceRuntimeHttpTransport'
import { newSourceRuntimeOperationGuardId, registerSourceRuntimeOperationGuard } from '../sourceRuntime/SourceRuntimeOperationGuard'
import { ReaderSourceWebChallenge } from '../readerLab/ReaderSourceWebChallenge'
import { normalizeSourceHomepage } from '../sourceRuntime/SourcePackageMetadata'
import { selectedSourceHomepage } from '../sourceRuntime/SourceHomepageSelection'
import { configureSourceFilterPreferencesStore } from '../sourceRuntime/SourceFilterPreferencesStore'
import { AppStrings } from '../i18n/AppStrings'
import { chapterOrderLocalStore } from '../model/ChapterOrderLocalStore'
import { connectLanguageState, LanguageState } from '../state/LanguageState'
import { connectLayoutSafeArea, LayoutSafeAreaState } from '../state/LayoutSafeAreaState'
import { connectIncognitoState, IncognitoState } from '../state/IncognitoState'
import { IncognitoStatusBarOverlay } from '../components/IncognitoStatusBarOverlay'
import { BackupService, BackupAutomaticRunResult } from '../model/BackupService'
import { TrackerPendingProgressDrainSummary, TrackerProgressSyncService } from '../model/TrackerProgressSyncService'
import { ReaderTrackerProgressCoordinator } from '../model/TrackerReadingProgress'
import { SourceBrowseRouteChromeState, SourceSearchRouteChromeState } from '../state/SourceRouteChromeState'
import { SourceBrowseLayout, SourceBrowseLayoutPreferences } from '../model/SourceBrowseLayoutPreferences'
import { SearchRouteChromeState } from '../state/SearchRouteChromeState'
import { AppForegroundState, connectAppForegroundState } from '../state/AppForegroundState'
import { SecondaryShelfChrome } from '../state/SecondaryShelfChrome'
import { RootNavigationState } from '../state/RootNavigationState'
import { komaDownloadVerificationWork, shouldSuppressKomaDeviceVerificationBackgroundSideEffects } from '../state/KomaDeviceVerificationIsolation'
import { LibraryUpdateState, connectLibraryUpdateState } from '../state/LibraryUpdateState'
import { LibraryUpdateCategoryTarget, LibraryUpdateCheckResult,
  requestLibraryUpdateCheck } from '../model/LibraryUpdateCoordinator'

const readerSessionStore: ReaderSessionStore = new InMemoryReaderSessionStore()
const seededLibraryStore: LibraryStore = createSeededLibraryStore()
const libraryPresentationByComicId: LibraryPresentationByComicId = createMockLibraryPresentationMap()
const sourceRuntimeRegistry: SourceRuntimeRegistry = appSourceRuntimeRegistry
// HDS uses one slot for More when the source has more than three actions.
const SOURCE_ROUTE_TITLE_MENU_MAX_COUNT = 3
const SETTINGS_MODAL_ROUTE = 'SettingsModal'
const ROOT_BACK_CONFIRMATION_MS: number = 1000
const SETTINGS_MODAL_HOME = 'SettingsModalHome'
const CONTINUATION_RESUME_LOADING_SIZE: number = 20
interface FootprintReading {
  id: string
  work: FootprintWork
  chapterId: string
  chapter: string
}

interface ContinuationTargetPage {
  comicId: string
  chapterId: string
  pageIndex: number
}

interface SettingsPaneRouteParam {
  pane: string
  searchTarget?: string
  scroller: Scroller
  formTitleAction: FormTitleActionState
  modelSourcesTitleAction: ModelSourcesTitleAction
}

interface DeviceSyncWebDavRouteParam {
  chrome: DeviceSyncWebDavChrome
}

interface DeviceSyncConnectionRouteParam extends DeviceSyncWebDavRouteParam {
  titleKey: string
}

interface DeviceSyncReviewRouteParam extends DeviceSyncWebDavRouteParam {
  groups: SyncGroup[]
  reason: DeviceSyncReviewReason
}

interface SettingsSearchRouteParam {
  searchTarget: string
}

interface BackupManagementRouteParam {
  searchTarget: string
  scroller: Scroller
}

interface SettingsModalDestination {
  name: string
  param: Object
  scroller: Scroller
}

interface ReaderResumeSnapshot {
  cachedChapter?: ReaderSessionConfig
  source: string
  work: string
  chapter: string
  index: number
  id: string
  uri: string
  savedAt: number
  updatedAt: number
}

@Entry
@ComponentV2
struct Index {
  private privateShelfOpenedComicId: ComicId = ''
  private libraryUpdatesRefreshController: PullRefreshController = new PullRefreshController()
  private libraryUpdateBadgeRevision: number = 0
  @Local private enhancementModelsRevision: number = 0

  private readonly tabBounces: KomaTabBounce[] = [new KomaTabBounce(), new KomaTabBounce(),
    new KomaTabBounce(), new KomaTabBounce()]
  @Local private readerLabLaunch: ReaderLabLaunchState = connectReaderLabLaunch()
  @Local private sharedReaderRequest: ReaderLabRequest = new ReaderLabRequest('', '', 0)
  private sharedReaderCatalogHost: KomaReaderCatalogHost | null = null
  private readerPreparation: Promise<void> | null = null
  @Local private readerEntryStage: KomaReaderEntryStage = 'chapter'
  @Local private detailTransition: MangaDetailTransitionState = connectMangaDetailTransition()
  @Local private readerRouteTransition: ReaderRouteTransition = new ReaderRouteTransition()

  @Local private readButtonTransition?: ReadButtonTransition = undefined

  // Keep only the last displayed local file reference. Never reuse a signed
  // request, a prepared session or a previous open's progress as authority.
  private lastReaderPage?: ReaderResumeSnapshot
  private entrySourceKey: string = ''
  private entryPreview?: ReaderResumeSnapshot

  private previewSourceKey(config: ReaderSessionConfig): string {
    const id = config.sourceRuntimeId
    if (!id || this.privateContinuationSession(config.comicId) || this.incognito.isSourceEnabled(id)) return ''
    const comic = this.readerComicForOpen(config.comicId)
    if (comic && isPrivateLibraryComic(comic, this.privateCategoryIds)) return ''
    const entry = this.sourceRegistry.lookup(id).entry
    if (!entry || !sourceRuntimeEntryEnabled(entry)) return ''
    const identity = sourceWebPackageIdentity(entry)
    const webSessions = (entry.webSessionOrigins ?? []).map((origin: string): string =>
      appSourceWebSessionStore.status(id, origin).sessionId)
    return JSON.stringify([identity, appSourceSettingsStore.revisionForSource(id), this.imageRuleState.userRevision,
      SourcePrivateSessionHost.authenticationRevision(id, entry.sessionStorageIdentity ?? identity), webSessions])
  }

  private takeReaderResume(config: ReaderSessionConfig): ReaderResumeSnapshot | undefined {
    const page = this.lastReaderPage
    this.lastReaderPage = undefined
    if (!page || !this.entrySourceKey || page.source !== this.entrySourceKey || page.work !== config.comicId ||
      page.chapter !== config.chapterId || Date.now() - page.savedAt > 60000) return undefined
    const saved = this.readerSessionStore.getChapterProgress(config.comicId, config.chapterId)
    const index = this.readerOpenIntent === 'start' ? 0 :
      this.readerOpenIntent === 'resume' ? saved?.pageIndex : undefined
    if (saved?.updatedAt !== page.updatedAt || page.index !== index ||
      (this.readerOpenIntent === 'resume' && saved?.pageId && saved.pageId !== page.id) ||
      (config.totalPages > 0 && config.pageIds?.[index] !== page.id)) return undefined
    return page
  }

  private rememberReaderResume(work: string, chapter: string, index: number, uri: string): void {
    const config = this.readerSessionConfig
    const id = config.pageIds?.[index]
    if (!id || config.comicId !== work || config.chapterId !== chapter || index !== this.readerPageIndex ||
      !this.entrySourceKey || this.entrySourceKey !== this.previewSourceKey(config)) return
    const progress = this.readerSessionStore.getChapterProgress(work, chapter)
    if (progress?.pageIndex !== index) return
    // This snapshot supplies page order and cache keys only. Never send a
    // previous route's signed addresses to a provider on a cache miss.
    const cachedChapter = !config.offlinePages && config.pageIds?.length === config.totalPages &&
      config.pageIds.every((key: string): boolean => key.length > 0) &&
      new Set(config.pageIds).size === config.totalPages && config.pageUris.length === config.totalPages &&
      !config.pageTextRequests?.some((item): boolean => !!item) &&
      !config.pageTextPages?.some((item): boolean => !!item)
      ? cloneReaderSessionConfig(config) : undefined
    if (cachedChapter === undefined && !uri) return
    this.lastReaderPage = { cachedChapter, updatedAt: progress.updatedAt, source: this.entrySourceKey,
      work, chapter, index, id, uri, savedAt: Date.now() }
  }

  private captureSharedReaderEntry(newRoute: boolean, animated: boolean = true,
    entry?: ReaderEntrySurface | 'catalog', bookmark?: PageBookmark): boolean {
    this.continuationObservedPage = undefined
    if (this.readerWebChallenge !== null) this.finishReaderWebChallenge(this.readerWebChallenge, false)
    if (newRoute) {
      // The chapter list uses Navigation's own push/pop. Resume intent alone cannot
      // distinguish a tap on an unread chapter from a tap on the floating button.
      this.readButtonTransition = animated && entry !== undefined && entry !== 'catalog'
        ? ReadButtonTransition.capture(this.getUIContext(), entry) : undefined
      if (animated && (entry === undefined ||
        ((entry === this.miniBarEntry || entry instanceof ReaderCardEntry) && !this.readButtonTransition))) {
        this.readerRouteTransition.begin()
      } else this.readerRouteTransition.skip()
    }
    const config = this.readerSessionConfig
    this.entrySourceKey = newRoute && animated && entry !== undefined ? this.previewSourceKey(config) : ''
    this.entryPreview = bookmark ? undefined : this.takeReaderResume(config)
    const resume = this.entryPreview
    if (resume?.cachedChapter !== undefined) {
      this.readerSessionConfig = resume.cachedChapter
      this.readerPageIndex = resume.index
      this.readerSessionLoading = false
      this.readerOpenIntent = 'resume'
    }
    const request = new ReaderLabRequest(config.comicId, config.chapterId, this.readerPageIndex)
    request.readingChrome = true
    request.progressReadWrite = true
    request.preferencesReadWrite = true
    this.sharedReaderCatalogHost = this.createReaderLabCatalogHost(true)
    this.sharedReaderCatalogHost.pageBookmark = bookmark
    this.sharedReaderCatalogHost.cachedEntry = resume?.cachedChapter
    this.sharedReaderCatalogHost.randomEntry = newRoute && this.readerShelfScope?.randomWork === config.comicId
    this.sharedReaderRequest = request
    return resume?.cachedChapter !== undefined
  }


  @Monitor('readerLabLaunch.version')
  private handleReaderLabLaunch(): void {
    const request = this.readerLabLaunch.consume()
    if (request !== null) this.appPathStack.pushPath({ name: 'ReaderLab', param: request })
  }
  private readonly rootTabMotion: RootTabMotion = new RootTabMotion()
  @Local selectedTab: number = TabIndex.LIBRARY
  @Local private rootNavigation: RootNavigationState = new RootNavigationState()
  private lastRootBackAt: number | undefined = undefined
  @Local private settingsModal: KomaSheetPresentation = createKomaSheetPresentation()
  @Local private settingsModalNavigation: KomaModalNavigation = new KomaModalNavigation()

  private get settingsModalStack(): NavPathStack {
    return this.settingsModalNavigation.stack
  }
  private afterSettingsModalDismiss?: () => void
  @Local private settingsModalDestination?: SettingsModalDestination = undefined
  @Local private importMenuShown: boolean = false
  private localImportInProgress: boolean = false
  private closeLocalImportDialog?: () => void
  @Local private trackerSettingsRevision: number = 0
  @Local private applicationSettingsRestoreRevision: number = 0
  @Local private backupSettingsRevision: number = 0
  private readonly libraryPageUpdates: LibraryPageUpdateState = new LibraryPageUpdateState()
  @Local private libraryModernHeader: LibraryModernHeaderState = new LibraryModernHeaderState()
  @Local private libraryTitleBar: LibraryTitleBarPresentation = {
    selectionMode: false,
    batchDownloadBusy: false,
    selectedCount: 0,
    menuItems: [],
    cancelSelection: () => {},
  }
  @Local private languageState: LanguageState = connectLanguageState()
  @Local private layoutSafeArea: LayoutSafeAreaState = connectLayoutSafeArea()
  @Local private appForegroundState: AppForegroundState = connectAppForegroundState()
  @Local private membership: MembershipService = appMembership
  @Local private libraryPrivacy: LibraryPrivacyState = connectLibraryPrivacyState()
  @Local private readerPrivateDetail?: MangaDetailRouteChromeState
  private handledForegroundReauthRevision: number = 0
  @Local private incognito: IncognitoState = connectIncognitoState()
  @Local private libraryUpdateState: LibraryUpdateState = connectLibraryUpdateState()
  @Local private libraryUpdatesUnseen: boolean = false
  @Local private readerOpen: boolean = false
  @Local private readerClosing: boolean = false
  @Local private readerRouteVisible: boolean = false
  @Local private readerWebChallenge: ReaderSourceWebChallenge | null = null
  @Local private readerSessionLoading: boolean = false
  @Local private readerCloseRequestId: number = 0
  @Local private continuationState: ContinuationState = connectContinuationState()
  @Local private continuationRuntime: ReaderContinuationRuntimeState = connectReaderContinuationRuntimeState()
  @Local private continuationAwayResuming: boolean = false
  private continuationAwayDialogId: number = -1
  private continuationReadyForRestore: boolean = false
  private rootNavigationMounted: boolean = false
  private pendingContinuationAfterSourceInstall?: RestoredContinuationTask
  private activeContinuationRestore?: RestoredContinuationTask
  private continuationTargetPage?: ContinuationTargetPage
  private continuationObservedPage?: ContinuationTargetPage
  // Passed through the entry request when opening. Progress writes can update
  // the resume position without invalidating the navigation root mid-turn.
  private readerPageIndex: number = 0
  @Local private readerSessionConfig: ReaderSessionConfig = MOCK_LIBRARY_READER_SESSION
  // The reader writes this store directly. Bump the revision only after its
  // close path has flushed so LibraryPage can rebuild `lastRead` ordering from
  // the same in-memory snapshot rather than reopening a second store.
  @Local private readerProgressRevision: number = 0
  @Local private readingPresentationChange?: ReadingPresentationChange = undefined
  @Local private libraryRevision: number = 0
  @Local private shelfRemovalRevision: number = -1
  @Local private shelfCategoryRevision: number = 0
  @Local private continueReadingShelfRevision: number = 0
  private libraryPresentationPending: boolean = false
  private pendingDetailShelfPublicationToken?: number
  private readingPresentationPending: boolean = false
  private pendingReadingComicIds?: string[]
  private readonly pendingImportedCoverIds: Set<string> = new Set()
  @Local private imageRuleState: ImageRuleState = connectImageRuleState()
  @Local private sourcePackageManagerCache: SourcePackageManagerCache = appSourcePackageManagerCache
  private migrationOpening: boolean = false
  private pendingMihonResume: string | undefined = undefined
  @Local private mihonSourceState: SourceRuntimeState = connectSourceRuntimeState()
  private mihonMatching: Promise<void> = Promise.resolve()
  private mihonSourceVersions: Map<string, string> = new Map()
  private mihonSourceVersionsLoaded: boolean = false
  private detailMenu: KomaMenuController = new KomaMenuController()
  private chapterOrderMenu: KomaMenuController = new KomaMenuController()
  private downloadsMenu: KomaMenuController = new KomaMenuController()
  private footprintMenu: KomaMenuController = new KomaMenuController()
  private sourceBrowseMenu: KomaMenuController = new KomaMenuController()
  @Local private browseCatalogChrome: SourceCatalogPageChrome = new SourceCatalogPageChrome()
  @Local private sourceHealthBatch: SourceHealthBatch = appSourceHealthBatch
  @Local private catalogFilters: SourceCatalogFilterState = appSourceCatalogFilters
  @Local private sourceBrowseState: SourceBrowseState = connectSourceBrowseState()
  private healthSchedulerMounted: boolean = false
  private healthSchedulerReady: boolean = false
  private automaticHealthTimer: number = -1
  @Local private localSourceImport: SourcePackageLocalImport = appSourcePackageLocalImport
  private defaultSourceManagerChrome: SourceCatalogPageChrome = new SourceCatalogPageChrome()
  @Local private sourcePackageBatch: SourcePackageBatchState = connectSourcePackageBatch()
  private sourceManagerSectionContents: Map<SourceCatalogPageChrome, ComponentContent<SourceCatalogSectionsParams>> = new Map()
  private browseCatalogTitleBottom?: ComponentContent<BrowseCatalogTitleBottomParams>
  private browseSectionRequest: number = 0
  private browseSectionWrite?: Promise<void>
  @Builder
  private catalogSpacer() {
    Blank().width('100%').hitTestBehavior(HitTestMode.None)
  }

  private browseCatalogTitleBottomContent(): ComponentContent<BrowseCatalogTitleBottomParams> {
    const existing = this.browseCatalogTitleBottom
    if (existing !== undefined && !existing.isDisposed()) return existing
    const content = new ComponentContent<BrowseCatalogTitleBottomParams>(this.getUIContext(),
      wrapBuilder<[BrowseCatalogTitleBottomParams]>(BrowseCatalogTitleBottomBuilder), {
        actions: new SourceCatalogHeaderActionsParams((): void => { this.openSettingsSecondary(RouteName.SOURCE_PACKAGE_MANAGER) }),
        chrome: this.browseCatalogChrome,
        state: this.sourceBrowseState,
        select: (section: BrowseRootSection): void => { void this.selectBrowseRootSection(section) },
      })
    this.browseCatalogTitleBottom = content
    return content
  }

  private setCatalogSearch(chrome: SourceCatalogPageChrome, expanded: boolean): void {
    if (chrome.searchExpanded === expanded) return
    if (expanded) chrome.openSearch()
    else {
      this.getUIContext().getFocusController().clearFocus()
      chrome.closeSearch()
    }
  }

  private toggleManagerCatalogSearch(chrome: SourceCatalogPageChrome): void {
    // Adopted NextE downloads contract: replace the fixed segment slot; no extra bottom row.
    if (chrome.searchExpanded) {
      this.getUIContext().getFocusController().clearFocus()
      chrome.closeSearch()
    } else chrome.openSearch()
  }

  private sourceManagerSectionContent(chrome: SourceCatalogPageChrome, recovery: boolean): ComponentContent<SourceCatalogSectionsParams> {
    const existing = this.sourceManagerSectionContents.get(chrome)
    if (existing !== undefined && !existing.isDisposed()) return existing
    const content = new ComponentContent<SourceCatalogSectionsParams>(this.getUIContext(),
      wrapBuilder<[SourceCatalogSectionsParams]>(SourceCatalogSectionsBuilder), { chrome, recovery })
    this.sourceManagerSectionContents.set(chrome, content)
    return content
  }

  private disposeSourceManagerSection(chrome: SourceCatalogPageChrome): void {
    const content = this.sourceManagerSectionContents.get(chrome)
    this.sourceManagerSectionContents.delete(chrome)
    if (content !== undefined && !content.isDisposed()) content.dispose()
  }

  private sourceManagerChrome(param?: SourcePackageManagerRouteParam): SourceCatalogPageChrome {
    if (param === undefined) return this.defaultSourceManagerChrome
    if (param.chrome === undefined) param.chrome = new SourceCatalogPageChrome()
    return param.chrome
  }

  private sourceManagerTitleBarOptions(param?: SourcePackageManagerRouteParam, stack: NavPathStack = this.appPathStack,
    server?: SuwayomiRoute): Record<string, Object> {
    // Flat actions use HDS's native overflow; only Filter remains exposed.
    const host = server?.visibility
    const chrome = host?.catalog ?? this.sourceManagerChrome(param)
    const recovery = (param?.recoverySourceId?.length ?? 0) > 0
    const options = this.navDestTitleBarOpts(chrome.selecting
      ? AppStrings.format('source_pkg_selected_count', chrome.selectedSourceIds.size)
      : chrome.tabs?.title ?? AppStrings.get('route_source_package_manager_title'))
    if ((param?.settingsSourceId.length ?? 0) > 0) return options
    const content = options['content'] as Record<string, Object>
    // HDS retains a previously supplied custom back icon unless it is reset.
    content['backIcon'] = {} as Record<string, Object>
    content['stackBuilderComponent'] = this.sourceManagerSectionContent(chrome, recovery)
    content['bottomBuilder'] = { 'builder': this.catalogSpacer.bind(this), 'height': chrome.inlineSections ? 0 : SOURCE_MANAGER_SECTIONS_HEIGHT,
      'showType': BottomBuilderShowType.DIRECTLY_SHOW } as Record<string, Object>
    if (chrome.section === 'plugins') {
      content['menu'] = (this.imagePluginsTitleBarOptions(stack)['content'] as Record<string, Object>)['menu']
      return options
    }
    const filter: Record<string, Object> = { 'label': AppStrings.get('common_filter'), 'icon': $r('sys.symbol.funnel'),
      'action': (): void => { if (host) host.request('filters'); else chrome.request('filters') } }
    const local: Record<string, Object> = { 'label': AppStrings.get('source_pkg_local_import'), 'icon': $r('sys.symbol.folder'),
      'isEnabled': !this.localSourceImport.busy, 'action': (): void => { chrome.request('import') } }
    const subscriptions: Record<string, Object> = { 'label': AppStrings.get(host ? 'suwayomi_stores' : 'source_pkg_index_url_heading'), 'icon': $r('sys.symbol.link'),
      'action': (): void => {
        if (host) {
          this.pushSuwayomi({ screen: 'stores', title: AppStrings.get('suwayomi_stores'), expectedServerId: server?.expectedServerId })
        } else stack.pushPath({ name: RouteName.SOURCE_SUBSCRIPTIONS, param: new SourceCatalogPageChrome() })
      } }
    // Both managers show updates on Installed. Language and rating are
    // persistent display preferences, not work waiting on the funnel.
    const filterItem: Record<string, Object> = { 'content': filter }
    const localItem: Record<string, Object> = { 'content': local }
    const subscriptionsItem: Record<string, Object> = { 'content': subscriptions }
    const search: Record<string, Object> = { 'label': AppStrings.get(chrome.searchExpanded ?
      'source_catalog_search_close' : 'source_catalog_search_placeholder'),
      'icon': chrome.searchExpanded ? $r('sys.symbol.xmark') : $r('sys.symbol.magnifyingglass'),
      'componentId': 'source-catalog-manager-search',
      'action': (): void => { this.toggleManagerCatalogSearch(chrome) } }
    if (chrome.selecting) {
      const close: Record<string, Object> = { 'label': AppStrings.get('common_cancel'), 'icon': $r('sys.symbol.xmark'),
        'action': (): void => { chrome.exitSourceSelection() } }
      content['backIcon'] = close
      const selectAll: Record<string, Object> = { 'label': AppStrings.get(chrome.allSourcesSelected
        ? 'chapter_list_menu_deselect_all_filtered' : 'chapter_list_menu_select_all_filtered'),
        'icon': chrome.allSourcesSelected ? $r('sys.symbol.square') : $r('sys.symbol.checkmark_square'),
        'action': (): void => { chrome.request('selectAll') } }
      const selectionItems: Record<string, Object>[] = [{ 'content': selectAll }, { 'content': search }, filterItem]
      content['menu'] = { 'value': selectionItems, 'maxCount': 3 } as Record<string, Object>
      return options
    }
    const items: Record<string, Object>[] = recovery ?
      [filterItem, localItem, subscriptionsItem] : [{ 'content': search }, filterItem, localItem, subscriptionsItem]
    if (host) items.splice(items.indexOf(localItem), 1)
    if (!recovery) {
      const select: Record<string, Object> = { 'label': AppStrings.get('common_select'),
        'icon': $r('sys.symbol.checkmark_square'), 'action': (): void => { chrome.request('select') } }
      items.splice(2, 0, { 'content': select })
      if (host ? host.hasBatchResult : this.sourcePackageBatch.result !== undefined) {
        const result: Record<string, Object> = { 'label': AppStrings.get(host ? 'suwayomi_extension_result' : 'source_pkg_batch_result'),
          'action': (): void => { chrome.request('batchResult') } }
        items.push({ 'content': result })
      }
    }
    if (!host) items.push({ 'content': {
      'label': AppStrings.get('source_use_notice_title'),
      'action': (): void => { void showSourceUseNotice(this.getUIContext()) },
    } as Record<string, Object> })
    content['menu'] = { 'value': items, 'maxCount': recovery ? 2 : 3 } as Record<string, Object>
    return options
  }

  @Builder
  private ChapterOrderDestination(route: ChapterOrderWorkbenchRoute) {
    HdsNavDestination() {
      ChapterOrderWorkbench({ route,
        onSettings: (): void => { this.openSettingsPane('chapter-order') },
        onClose: (): void => { this.appPathStack.pop() } })
    }
    .backgroundColor(ThemeConstants.BG_SUB)
    .titleMode(HdsNavDestinationTitleMode.MINI)
    .titleBar(this.chapterOrderTitleBarOptions(route))
    .bindToScrollable(route.chrome.managerScrollers)
    .dynamicHideTitleBar(this.compactDynamicHideTitleBar(route.chrome.hideManagerTitle, false, route.chrome.search.searchFocused))
    .onShown((): void => { route.visible = true; route.refreshBinding() })
    .onHidden((): void => { route.visible = false; this.chapterOrderMenu.close() })
    .onBackPressed((): boolean => {
      if (!route.chrome.searchExpanded) return route.interceptBack()
      this.toggleManagerCatalogSearch(route.chrome)
      return true
    })
    .onWillDisappear((): void => { route.endAnalysis() })
    .onDisAppear((): void => {
      this.disposeSourceManagerSection(route.chrome)
      this.disposeSearchFieldContent(route.chrome.search)
    })
  }

  private chapterOrderTitleBarOptions(route: ChapterOrderWorkbenchRoute): Record<string, Object> {
    const chrome = route.chrome
    const options = this.navDestTitleBarOpts(chrome.tabs!.title)
    const content = options['content'] as Record<string, Object>
    content['stackBuilderComponent'] = this.sourceManagerSectionContent(chrome, false)
    content['bottomBuilder'] = { 'builder': this.catalogSpacer.bind(this),
      'height': chrome.inlineSections ? 0 : SOURCE_MANAGER_SECTIONS_HEIGHT,
      'showType': BottomBuilderShowType.DIRECTLY_SHOW } as Record<string, Object>

    const items: Record<string, Object>[] = []
    if (chrome.tabs!.selected === 1) {
      const search: Record<string, Object> = {
        'label': AppStrings.get(chrome.searchExpanded ? 'source_catalog_search_close' : 'chapter_order_search'),
        'icon': chrome.searchExpanded ? $r('sys.symbol.xmark') : $r('sys.symbol.magnifyingglass'),
        'componentId': 'chapter-order-search',
        'action': (): void => { this.toggleManagerCatalogSearch(chrome) },
      }
      items.push({ 'content': search })
    }
    const settings: Record<string, Object> = {
      'label': AppStrings.get('chapter_order_settings_action'),
      'icon': $r('sys.symbol.gearshape'),
      'componentId': 'chapter-order-settings',
      'action': (): void => { this.openSettingsPane('chapter-order') },
    }
    items.push({ 'content': settings })
    if (route.hasSaved) {
      // Keep both primary icons exposed. The shared controller anchors a
      // native menu to this HDS item and closes it with the destination.
      const more: Record<string, Object> = {
        'label': AppStrings.get('common_more_actions'),
        'icon': komaTitleMoreIcon(), 'componentId': route.menuAnchorId, 'isEnabled': !route.busy,
        'action': (): void => {
          this.chapterOrderMenu.open(this.getUIContext(), route.menuAnchorId, (): KomaMenuGroup[] => [{
            id: 'chapter-order', items: [{
              label: AppStrings.get('chapter_order_restore_menu'),
              action: (): void => { route.requestRestore() },
            }],
          }], (): void => {
            DiagnosticLogger.warn('chapter_order', 'menu_open_failed', 'result=failed')
          })
        },
      }
      items.push({ 'content': more })
    }
    content['menu'] = { 'value': items, 'maxCount': 3 } as Record<string, Object>
    return options
  }

  private imagePluginsTitleBarOptions(stack: NavPathStack = this.appPathStack): Record<string, Object> {
    const options = this.navDestTitleBarOpts(AppStrings.get('image_plugins_title'))
    const content = options['content'] as Record<string, Object>
    const subscriptions: Record<string, Object> = { 'label': AppStrings.get('source_pkg_index_url_heading'),
      'type': TextStyleMode.NORMAL, 'action': (): void => {
        stack.pushPath({ name: RouteName.SOURCE_SUBSCRIPTIONS, param: new SourceCatalogPageChrome() })
      } }
    const items: Record<string, Object>[] = [{ 'content': subscriptions }]
    content['menu'] = { 'value': items, 'maxCount': 1 } as Record<string, Object>
    return options
  }

  private sourceSubscriptionsTitleBarOptions(chrome: SourceCatalogPageChrome): Record<string, Object> {
    const options = this.navDestTitleBarOpts(AppStrings.get('source_pkg_index_url_heading'))
    const content = options['content'] as Record<string, Object>
    const add: Record<string, Object> = { 'label': AppStrings.get('source_pkg_add_subscription'),
      'type': TextStyleMode.NORMAL, 'action': (): void => { chrome.request('addSubscription') } }
    const items: Record<string, Object>[] = [{ 'content': add }]
    content['menu'] = { 'value': items, 'maxCount': 1 } as Record<string, Object>
    return options
  }

  private libraryCategoryTitleBarOptions(chrome: LibraryCategoryManagementChrome, title?: string): Record<string, Object> {
    const options = this.navDestTitleBarOpts(title || AppStrings.get('route_library_categories_title'))
    const content = options['content'] as Record<string, Object>
    const add: Record<string, Object> = { 'label': AppStrings.get('library_category_create_section'),
      'icon': $r('sys.symbol.plus'), 'componentId': 'library-category-create', 'isEnabled': !chrome.busy,
      'action': (): void => { chrome.createRequest++ } }
    const items: Record<string, Object>[] = [{ 'content': add }]
    content['menu'] = { 'value': items, 'maxCount': 1 } as Record<string, Object>
    return options
  }

  private footprintTitle(chrome: FootprintChrome): Record<string, Object> {
    const options = this.navDestTitleBarOpts(AppStrings.get('footprint_title'))
    const content = options['content'] as Record<string, Object>
    const more: Record<string, Object> = { 'label': AppStrings.get('common_more_actions'),
      'icon': komaTitleMoreIcon(), 'componentId': chrome.anchor, 'action': (): void => {
        this.footprintMenu.open(this.getUIContext(), chrome.anchor,
          (): KomaMenuGroup[] => chrome.menu(),
          (): void => { DiagnosticLogger.warn('footprints', 'menu_open_failed', 'result=failed') })
      } }
    const items: Record<string, Object>[] = [{ 'content': more }]
    content['menu'] = { 'value': items, 'maxCount': 1 } as Record<string, Object>
    return options
  }

  private openFootprint(work: FootprintWork): void {
    if (!this.canOpenLibraryComic(work.comicId) ||
      isPrivateLibraryComic(this.libraryStore.getComicSummary(work.comicId), this.privateCategoryIds)) return
    if (work.sourceId.startsWith(PRIVATE_FOOTPRINT_PREFIX)) {
      this.openPrivateFootprint(work)
    } else if (work.sourceId && work.mangaId) {
      RouterHelper.pushMangaDetail({ sourceId: work.sourceId, mangaId: work.mangaId, sourceName: work.sourceName,
        initialManga: { id: work.mangaId, sourceId: work.sourceId, title: work.title, coverUrl: work.coverUri || undefined } })
    } else if (this.libraryStore.getComicSummary(work.comicId) || work.comicId.startsWith('mihon:')) {
      this.openHistoryDetail(work.comicId)
    } else {
      komaShowToast(this.getUIContext(), komaToastOptions({ message: AppStrings.get('footprint_unavailable') }))
    }
  }

  // A footprint survives removing the work from History. Resolve its own
  // catalogue identity and never pass a private locator to a source plugin.
  private openPrivateFootprint(work: FootprintWork): void {
    const parent = footprintParent(work)
    if (parent && isPrivateLibraryComic(this.libraryStore.getComicSummary(parent), this.privateCategoryIds)) return
    const target = privateFootprintTarget(work)
    if (!target) {
      if (this.libraryStore.getComicSummary(work.comicId)?.remoteServerId) this.openLibraryMangaDetail(work.comicId)
      else this.showToast(AppStrings.get('footprint_unavailable'))
      return
    }
    const server = target.serverId
    if (target.kind === 'suwayomi') {
      this.pushSuwayomi({ screen: 'manga', expectedServerId: server, mangaId: Number(target.resourceId), title: work.title })
    } else if (target.kind === 'komga') {
      const params: KomgaSeriesRouteParam = { expectedServerId: server, seriesId: target.resourceId, seriesTitle: work.title }
      this.pushPrivateLibrary(RouteName.KOMGA_BROWSE, params)
    } else if (target.kind === 'kavita') {
      const params: KavitaBrowseRouteParam = { expectedServerId: server, seriesId: target.resourceId,
        seriesTitle: work.title, libraryId: target.libraryId }
      this.pushPrivateLibrary(RouteName.KAVITA_BROWSE, params)
    } else if (target.kind === 'webdav') {
      // A single image has no detail destination. Locate that exact image
      // in its original parent instead of reading the entire directory.
      const params: WebDavBrowseRouteParam = { expectedServerId: server, pathSegments: target.pathSegments,
        expectedDirectoryKey: target.directoryKey, resumeChapterId: target.resourceId.startsWith('image:') ?
          'webdav:' + server + ':chapter:' + target.resourceId : undefined }
      this.pushPrivateLibrary(RouteName.WEBDAV_BROWSE, params)
    } else if (target.publication) {
      this.openRemoteHistory(target.publication, false)
    }
  }

  private downloadsTitleBarOptions(chrome: DownloadsChrome): Record<string, Object> {
    // HDS keeps the modifier used by the play icon; refresh the title options
    // when the system changes colour mode, without changing queue state.
    void this.appearanceState.colorMode
    const title = chrome.selecting ? AppStrings.get('downloads_selected_count').replace('%s', String(chrome.selectedCount)) :
      AppStrings.get('route_downloads_title')
    const options = this.navDestTitleBarOpts(title)
    const content = options['content'] as Record<string, Object>
    const items: Record<string, Object>[] = []
    const iconAction = (label: string, icon: Resource | SymbolGlyphModifier, command: DownloadsCommand): void => {
      items.push({ 'content': { 'label': AppStrings.get(label), 'icon': icon,
        'action': (): void => { chrome.request(command) } } as Record<string, Object> })
    }
    // HDS can promote remaining items when the queue state changes. Give the
    // toolbar explicit symbol actions and keep localized text in the menu.
    if (chrome.selecting && chrome.hasVisible) {
      iconAction(chrome.allSelected ? 'downloads_deselect_all' : 'library_action_select_all',
        chrome.allSelected ? $r('sys.symbol.square') : $r('sys.symbol.checkmark_square'), 'toggleAll')
    } else if (!chrome.selecting && chrome.queueAction.length > 0) {
      let icon: Resource | SymbolGlyphModifier = $r('sys.symbol.pause')
      if (chrome.queueAction !== 'downloads_action_pause_all') {
        // Match the HDS icon size and center the triangle's visual weight.
        icon = new SymbolGlyphModifier($r('sys.symbol.play'))
          .fontSize(ThemeConstants.FONT_SIZE_H1).fontColor([$r('sys.color.font_primary')]).translate({ x: 2 })
      }
      iconAction(chrome.queueAction, icon, 'queue')
    } else if (!chrome.selecting && chrome.hasRetryable) {
      iconAction('downloads_action_retry_failed', $r('sys.symbol.arrow_clockwise'), 'retryAll')
    }
    const more: Record<string, Object> = { 'label': AppStrings.get('common_more_actions'),
      'icon': komaTitleMoreIcon(), 'componentId': chrome.menuAnchorId, 'action': (): void => {
        this.downloadsMenu.open(this.getUIContext(), chrome.menuAnchorId,
          (): KomaMenuGroup[] => [{ id: 'downloads', items: this.downloadsMenuActions(chrome) }],
          (): void => { DiagnosticLogger.warn('downloads', 'menu_open_failed', 'result=failed') })
      } }
    items.push({ 'content': more })
    content['menu'] = { 'value': items, 'maxCount': items.length } as Record<string, Object>
    return options
  }

  private downloadsMenuActions(chrome: DownloadsChrome): KomaMenuAction[] {
    const items: KomaMenuAction[] = []
    const add = (label: string, command: DownloadsCommand, visible: boolean = true): void => {
      if (!visible) return
      items.push({ label: AppStrings.get(label), action: (): void => { chrome.request(command) } })
    }
    if (chrome.selecting) {
      add('downloads_pause_selected', 'pauseSelected', chrome.canPauseSelected)
      add('downloads_resume_selected', 'resumeSelected', chrome.canResumeSelected)
      add('downloads_retry_selected', 'retrySelected', chrome.canRetrySelected)
      add('downloads_cancel_selected', 'cancelSelected', chrome.canCancelSelected)
      add('downloads_delete_selected', 'deleteSelected', chrome.canDeleteSelected)
      add('downloads_exit_selection', 'exitSelection')
    } else {
      add('downloads_cancel_all_tasks', 'cancelAll', chrome.hasTasks)
      add('downloads_action_retry_failed', 'retryAll', chrome.queueAction.length > 0 && chrome.hasRetryable)
      add('downloads_clear_failed', 'clearFailed', chrome.hasFailures)
      add('downloads_delete_all', 'deleteDownloaded', chrome.hasDownloaded)
      add('chapter_list_menu_enter_selection', 'select', chrome.hasVisible)
      add('downloads_action_rescan', 'rescan')
    }
    return items
  }

  private tabController: HdsTabsController = new HdsTabsController()
  private readonly miniBarEntry: ReaderEntrySurface = new ReaderEntrySurface()
  @Local private resumeMiniBarExpanded: boolean = false
  @Local private resumeMiniBarContent?: ComponentContent<ResumeMiniBarContentParams>
  private readonly miniBarMotion = new LibraryContentMotion()
  private libraryScroller: ListScroller = new ListScroller()
  private rootTabScrollers: Scroller[] = [this.libraryScroller, new Scroller(), new Scroller(), new Scroller()]
  @Local private appearanceState: AppearanceState = connectAppearanceState()
  private rootTabsMounted: boolean = false
  private bottomBarScrollHideEnabled: boolean = false
  private bottomBarVisibleByScroll: boolean = true
  private bottomBarOffsets: number[] = [0, 0, 0, 0]
  private bottomBarAnimationTimer: number = -1
  private tabBarHiddenForKeyboard: boolean = false
  private readerSessionStore: ReaderSessionStore = readerSessionStore
  private persistentReaderSessionStore: PersistentReaderSessionStore | undefined = undefined
  private incognitoReaderSessionStore: ReaderSessionStore | undefined = undefined
  private libraryStore: LibraryStore = seededLibraryStore
  private presentationByComicId: LibraryPresentationByComicId = libraryPresentationByComicId
  private sourceRegistry: SourceRuntimeRegistry = sourceRuntimeRegistry
  private appPathStack: NavPathStack = new NavPathStack()
  private searchFieldContents: Map<SearchRouteChromeState, ComponentContent<SearchRouteChromeState>> = new Map()
  private sourceSearchFieldContents: Map<SourceSearchRouteChromeState, ComponentContent<SourceSearchRouteChromeState>> = new Map()
  private sourceBrowseFieldContents: Map<SourceBrowseRouteChromeState, ComponentContent<SourceBrowseRouteChromeState>> = new Map()
  private readonly localImportCoordinator: LocalImportCoordinator = new LocalImportCoordinator()
  private readonly localImportedCovers: LocalImportedCoverQueue = new LocalImportedCoverQueue()
  private libraryPersistenceService?: LibraryStorePersistenceService
  private readerSessionPersistenceReady: boolean = false
  private libraryPersistenceRestored: boolean = false
  private libraryUpdateReady: boolean = false
  private automaticDownloads?: AutomaticDownloadController
  private suwayomiSync?: SuwayomiSync
  private readDownloadCleanup?: ReadDownloadCleanup
  private cleanupProgressCommitted: boolean = false
  private automaticBackupPending: boolean = false
  private pendingTrackerProgressChecked: boolean = false
  private readerShelfScope?: ReaderShelfScope
  private readerOpenEpoch: number = 0
  private readerManagerReturn?: (returned: boolean) => void
  /**
   * RDR-004-B one-shot chapter open intent. It is runtime-only state: it never
   * enters ReaderSessionConfig, LibraryPersistence or any backup schema. The
   * open entry points set it, the terminal session publication consumes it, and
   * 'start'/'end' are only ever produced by a chapter-edge crossing.
   */
  private readerOpenIntent: ReaderChapterOpenIntent = 'resume'
  private sourceReaderOpenRequest: number = 0
  private historyResumeLoadingTimer: number = -1
  private historyResumeCanContinue?: () => boolean
  private historyResumeLoadingDialog: number = -1
  private readingConflictHold?: () => void
  /** Present only while Reader was launched from an un-shelved source item. */
  private activeSourceReaderRequest?: SourceReaderSessionRequest
  /** Read-only remote catalogues and standalone downloads used for this reader route. */
  private activeReaderComicSnapshot?: Comic
  // Kavita's library belongs to the open series. Page preparation and
  // cross-chapter navigation both replace the chapter configuration.
  private activeKavitaHistory?: RemoteReadHistoryEntry
  private displayedRemoteLocation?: RemoteReadHistoryEntry
  private displayedRemoteChapter: string = ''

  private readerLocation(config: ReaderSessionConfig): RemoteReadHistoryEntry | undefined {
    const entry = config.sourceKind === ComicSourceKind.KAVITA_REMOTE ? this.activeKavitaHistory : config.remoteHistory
    return entry?.comicId === config.comicId && entry.serverId === config.remoteServerId ? entry : undefined
  }

  private readerComicForOpen(comicId: ComicId): Comic | undefined {
    if (this.activeReaderComicSnapshot?.id === comicId) return this.activeReaderComicSnapshot
    return this.libraryStore.getComic(comicId)
  }

  private readerTrackerProgress?: ReaderTrackerProgressCoordinator
  private readonly observedSourceChapter = new WeakMap<ReaderChapterDescriptor[], number>()
  private readerBrightness: ReaderBrightnessController = new ReaderBrightnessController()
  @Local private displayPreview: ReaderDisplayPreviewState = connectReaderDisplayPreview()
  @Local private readerWorkDisplay: ReaderDisplaySettings | null = null

  @Monitor('readerOpen', 'readerRouteVisible', 'appForegroundState.active', 'readerWorkDisplay', 'displayPreview.settings')
  private syncReaderBrightness(): void {
    this.readerBrightness.update(this.getUIContext().getHostContext() as common.UIAbilityContext,
      this.readerOpen && this.readerRouteVisible && this.appForegroundState.active,
      this.displayPreview.settings ?? this.readerWorkDisplay)
  }

  private readingFootprint?: FootprintReading

  private readingStatisticsRecorder: ReadingSessionRecorder = new ReadingSessionRecorder((record: ReadingSessionRecord): void => {
    if (!this.readerSessionPersistenceReady) return
    this.readerSessionStore.addReadingSession(record)
    const visit = this.readingFootprint
    if (visit !== undefined && visit.work.comicId === record.comicId && visit.chapterId === record.chapterId) {
      this.saveFootprint(visit.work, visit.id, record.startedAt, record.endedAt, visit.chapter)
    }
  })

  private saveFootprint(work: FootprintWork, visit: string, start: number, end: number, chapter: string): void {
    if (this.incognito.isEnabledForSource(work.sourceId) || this.privateContinuationSession(work.comicId)) return
    try {
      const summary = this.libraryStore.getComicSummary(work.comicId)
      const catalogue = work.sourceId.startsWith(PRIVATE_FOOTPRINT_PREFIX)
      if (isPrivateLibraryComic(summary, this.privateCategoryIds) || (summary?.remoteServerId && !catalogue) ||
        (catalogue && !summary?.remoteServerId && !privateFootprintTarget(work))) return
      const store = new FootprintStore(this.getUIContext().getHostContext() as common.UIAbilityContext)
      void store.record(work, visit, start, end, chapter).catch((): void => {
        DiagnosticLogger.warn('footprints', 'record_failed', 'phase=write')
      })
    } catch (_error) {
      DiagnosticLogger.warn('footprints', 'record_failed', 'phase=scope')
    }
  }

  private visitPrivateWork(work: FootprintWork): string {
    if (!this.appForegroundState.active || this.incognito.enabled) return ''
    const key = util.generateRandomUUID(true)
    const at = Date.now()
    this.saveFootprint(work, key, at, at, '')
    return key
  }

  private visitDetail(route: MangaDetailRouteParam, comicId: string, detail: MangaDetail): void {
    if (route.suwayomi || this.libraryStore.getComicSummary(comicId)?.remoteServerId) {
      if (!this.appForegroundState.active || this.incognito.enabled) return
      let work = privateFootprint(comicId, detail.title)
      // A shelf-only OPDS or WebDAV work can fall back to the shelf.
      // History should never prevent a visible detail from opening.
      if (work && !privateFootprintTarget(work)) {
        try {
          const history = this.readerSessionStore.getRemoteHistory(comicId)
          if (history?.comicId === comicId) work = privateReaderFootprint(history) ?? work
        } catch (error) {
          DiagnosticLogger.exception('footprints', 'locator_read_failed', error)
        }
      }
      if (work) {
        work.title = detail.title
        RouterHelper.ensureMangaDetailRouteChrome(route).footprintVisit = this.visitPrivateWork(work)
      }
      return
    }
    const source = route.sourceId ?? detail.sourceId ?? ''
    if (!comicId || !this.appForegroundState.active || this.incognito.isEnabledForSource(source)) return
    const key = util.generateRandomUUID(true)
    RouterHelper.ensureMangaDetailRouteChrome(route).footprintVisit = key
    const at = Date.now()
    const name = source ? sourceDisplayName(source, this.sourceRegistry.lookup(source).entry?.manifestName ||
      route.sourceName || detail.sourceName || source) : ''
    this.saveFootprint({ comicId, title: detail.title, sourceId: source, mangaId: source ? detail.id : '',
      sourceName: name, coverUri: detail.coverUrl ?? '' }, key, at, at, '')
  }

  // Observe only after the statistics recorder has committed the preceding
  // chapter. The live Reader config can already contain the next work then.
  private beginReadingFootprint(comicId: string, chapterId: string): void {
    const previous = this.readingFootprint
    if (previous?.work.comicId === comicId && previous.chapterId === chapterId) return
    this.readingFootprint = undefined
    const config = this.readerSessionConfig
    if (this.incognito.enabled || this.privateContinuationSession(comicId)) return
    try {
      const comic = this.activeReaderComicSnapshot?.id === comicId ? this.activeReaderComicSnapshot :
        this.libraryStore.getComicSummary(comicId)
      const path = this.appPathStack.getAllPathName()
      const index = path.length - 2
      const detail = path[index] === RouteName.MANGA_DETAIL ?
        this.appPathStack.getParamByIndex(index) as MangaDetailRouteParam | undefined : undefined
      if (comic?.remoteServerId || config.remoteServerId) {
        const display = path[index] === RouteName.KOMGA_BROWSE || path[index] === RouteName.KAVITA_BROWSE ||
          path[index] === RouteName.WEBDAV_BROWSE || path[index] === RouteName.OPDS_BROWSE ?
          (this.appPathStack.getParamByIndex(index) as PrivateLibraryRoute | undefined)?.display : undefined
        const origin = display?.work?.comicId === comicId ? display : undefined
        const fromDetail = detail?.mangaId === comicId ? detail.chrome?.footprintVisit : origin?.visitId
        const history = this.readerLocation(config) ?? this.readerSessionStore.getRemoteHistory(comicId)
        const preceding = previous?.work.comicId === comicId ? previous : undefined
        const work = preceding?.work ?? origin?.work ?? (history?.comicId === comicId ?
          privateReaderFootprint(history) : privateFootprint(comicId, comic?.title || config.title || ''))
        if (work) this.readingFootprint = { id: preceding?.id || fromDetail || util.generateRandomUUID(true),
          work, chapterId, chapter: config.chapterTitle ?? '' }
        return
      }
      const request = this.activeSourceReaderRequest
      const source = request?.comicId === comicId ? request : this.readerSessionStore.getSourceHistory(comicId)
      const sourceId = source?.sourceId ?? comic?.sourceRuntimeId ?? config.sourceRuntimeId ?? ''
      if (this.incognito.isSourceEnabled(sourceId)) return
      const mangaId = source?.mangaId ?? comic?.remoteResourceId ?? ''
      const same = detail !== undefined && (detail.sourceId ? detail.sourceId === sourceId &&
        detail.mangaId === mangaId : detail.mangaId === comicId)
      const fromDetail = same ? detail?.chrome?.footprintVisit : undefined
      const id = previous?.work.comicId === comicId ? previous.id : fromDetail || util.generateRandomUUID(true)
      const title = source?.title || comic?.title || config.title
      if (!title || (!comic && !source)) return
      const work: FootprintWork = { comicId, title, sourceId, mangaId,
        sourceName: sourceId ? sourceDisplayName(sourceId, source?.sourceName || comic?.sourceMetadata?.sourceName || sourceId) : '',
        coverUri: source?.coverUri || comic?.coverUri || '' }
      this.readingFootprint = { id, work, chapterId, chapter: config.chapterTitle ?? '' }
    } catch (_error) {
      DiagnosticLogger.warn('footprints', 'record_failed', 'phase=reader')
    }
  }

  @Monitor('readerRouteVisible', 'readerOpen', 'readerSessionLoading', 'appForegroundState.active', 'continuationRuntime.continuedAway')
  private syncReadingSessionActivity(): void {
    const active = this.readerSessionPersistenceReady && this.readerOpen && this.readerRouteVisible &&
      !this.readerSessionLoading && this.appForegroundState.active && !this.continuationRuntime.continuedAway &&
      !this.privateContinuationSession(this.readerSessionConfig.comicId) &&
      !this.incognito.isSourceEnabled(this.readerSessionConfig.sourceRuntimeId)
    this.readingStatisticsRecorder.setActive(active)
    if (!active && this.readerSessionPersistenceReady) this.readerSessionStore.flush()
  }

  @Monitor('readerOpen', 'readerClosing', 'readerRouteVisible', 'readerSessionLoading', 'readerSessionConfig',
    'appForegroundState.active', 'incognito.enabled', 'incognito.sourceIds',
    'libraryPrivacy.unlocked', 'libraryPrivacy.presenting',
    'continuationState.enabled', 'continuationRuntime.continuedAway', 'membership.activePro', 'libraryRevision',
    'libraryPrivacy.workPrivacyRevision')
  private syncReaderContinuationState(): void {
    const config = this.readerSessionConfig
    const observed = this.continuationObservedPage
    if (!this.membership.hasProAccess() || !this.continuationState.enabled || !this.readerOpen || !this.readerRouteVisible ||
      this.readerClosing || this.readerSessionLoading || !this.appForegroundState.active ||
      observed?.comicId !== config.comicId || observed.chapterId !== config.chapterId) {
      appReaderContinuation.publishActiveReading(undefined)
      return
    }
    const sourceRequest = this.activeSourceReaderRequest
    const usingSourceRequest = sourceRequest !== undefined && sourceRequest.comicId === config.comicId
    const privacySummary = this.libraryStore.getComicSummary(config.comicId)
    const activeComic = this.activeReaderComicSnapshot
    const comic = usingSourceRequest ? undefined : activeComic?.id === config.comicId ? activeComic : privacySummary
    const sourceId = usingSourceRequest ? sourceRequest.sourceId : (comic?.sourceRuntimeId ?? config.sourceRuntimeId)
    const mangaId = usingSourceRequest ? sourceRequest.mangaId : (comic?.remoteResourceId ?? '')
    const sourceKind = usingSourceRequest ? ComicSourceKind.PRIVATE_LIBRARY : (comic?.sourceKind ?? config.sourceKind)
    const privateCategoryId = privacySummary?.categoryIds?.find((id: string): boolean => this.privateCategoryIds.has(id))
    const standalonePrivate = this.privateContinuationSession(config.comicId)
    const requiresPrivacyAuth = standalonePrivate || privateCategoryId !== undefined
    const eligible = canContinueSourceSession({
      continuationEnabled: this.continuationState.enabled,
      readerOpen: this.readerOpen && this.appForegroundState.active,
      readerClosing: this.readerClosing,
      readerRouteVisible: this.readerRouteVisible && this.isReaderRouteVisible(),
      readerSessionLoading: this.readerSessionLoading,
      continuedAway: this.continuationRuntime.continuedAway,
      incognitoEnabled: this.incognito.enabled,
      sourceIncognitoEnabled: this.incognito.isSourceEnabled(sourceId),
      privacyLocked: this.showPrivateRouteLock() ||
        (requiresPrivacyAuth && (!this.libraryPrivacy.presenting ||
          (standalonePrivate ? !this.libraryPrivacy.visibleContinuation(config.comicId) : !this.libraryPrivacy.unlocked))),
      sourceKind,
      sourceId,
      mangaId,
      chapterId: config.chapterId,
    })
    if (!eligible || sourceId === undefined || sourceId.trim().length === 0 || mangaId.trim().length === 0) {
      appReaderContinuation.publishActiveReading(undefined)
      return
    }
    const resolvedSourceName = sourceDisplayName(sourceId,
      (usingSourceRequest ? sourceRequest.sourceName : comic?.sourceMetadata?.sourceName) ?? sourceId)
    const snapshot: ReaderContinuationSnapshot = {
      sourceId,
      sourceName: resolvedSourceName,
      mangaId,
      comicId: config.comicId,
      title: (usingSourceRequest ? sourceRequest.title : comic?.title) ?? config.title ?? config.comicId,
      chapterId: config.chapterId,
      pageIndex: observed.pageIndex,
      totalPages: Math.max(0, config.totalPages),
      requiresPrivacyAuth,
    }
    const mangaUrl = usingSourceRequest ? sourceRequest.mangaUrl : (comic?.sourcePath ?? config.sourceMangaUrl)
    if (mangaUrl !== undefined && mangaUrl.length > 0) snapshot.mangaUrl = mangaUrl
    const coverUri = usingSourceRequest ? sourceRequest.coverUri : comic?.coverUri
    if (coverUri !== undefined && coverUri.length > 0) snapshot.coverUri = coverUri
    const readingFormat = usingSourceRequest ? sourceRequest.readingFormat : config.readingFormat
    if (readingFormat !== undefined) snapshot.readingFormat = readingFormat
    if (config.chapterTitle !== undefined && config.chapterTitle.length > 0) snapshot.chapterTitle = config.chapterTitle
    if (privateCategoryId !== undefined) snapshot.privateCategoryId = privateCategoryId
    appReaderContinuation.publishActiveReading(snapshot)
  }

  private tryStartPendingContinuationTask(): void {
    if (this.continuationReadyForRestore && this.rootNavigationMounted &&
      this.appForegroundState.active && !this.readerClosing && this.continuationRuntime.pendingTaskId > 0) {
      void this.processPendingContinuationTask().catch((error: Error): void => {
        DiagnosticLogger.exception('continuation', 'target_open_failed', error)
      })
    }
  }

  @Monitor('continuationRuntime.pendingTaskId', 'appForegroundState.active', 'readerClosing')
  private onContinuationTaskChanged(): void {
    this.tryStartPendingContinuationTask()
  }

  @Monitor('continuationRuntime.continuedAway')
  private onContinuedAwayChanged(): void {
    if (!this.continuationRuntime.continuedAway) {
      this.closeContinuationAwayDialog()
    }
  }

  @Monitor('layoutSafeArea.keyboardHeight')
  private updateRootTabBarForKeyboard(): void {
    const shouldHide: boolean = this.layoutSafeArea.keyboardHeight > 0
    if (shouldHide === this.tabBarHiddenForKeyboard) {
      return
    }
    this.tabBarHiddenForKeyboard = shouldHide
    if (shouldHide) {
      this.tabController.applyHideAnimation(HdsAnimationMode.SCROLL_ANIMATION)
      return
    }
    if (this.bottomBarVisibleByScroll) this.tabController.applyShowAnimation(HdsAnimationMode.SCROLL_ANIMATION)
  }

  @Monitor('appearanceState.bottomBarDisplayMode', 'layoutSafeArea.windowSizeVp')
  private applyBottomBarDisplayMode(): void {
    if (!this.rootTabsMounted) return
    const size = this.layoutSafeArea.windowSizeVp
    const enabled = shouldHideBottomBarOnScroll(this.appearanceState.bottomBarDisplayMode, size.width, size.height)
    if (enabled === this.bottomBarScrollHideEnabled) return
    this.bottomBarScrollHideEnabled = enabled
    this.rootTabScrollers.forEach((scroller: Scroller, index: number): void => {
      if (enabled) this.tabController.bindScroller(index, scroller)
      else this.tabController.unbindScroller(scroller)
    })
    if (!enabled) {
      if (this.bottomBarAnimationTimer !== -1) clearTimeout(this.bottomBarAnimationTimer)
      this.bottomBarAnimationTimer = -1
      // Native scroll binding can hide the bar before the offset callback
      // reports it. Request the visible state when leaving scroll-hide mode.
      this.bottomBarVisibleByScroll = true
      if (!this.tabBarHiddenForKeyboard) this.tabController.applyShowAnimation(HdsAnimationMode.SCROLL_ANIMATION)
    }
  }

  private isCompactChrome(): boolean {
    const size = this.layoutSafeArea.windowSizeVp
    return isCompactChromeWindow(size.width, size.height)
  }

  private compactDynamicHideTitleBar(baseHideTitleArea: boolean = false,
    baseHideBottomBuilder: boolean = false, blocked: boolean = false): DynamicHideParams {
    const flags = resolveDynamicHideTitleBarFlags(
      this.layoutSafeArea.windowSizeVp.width,
      this.layoutSafeArea.windowSizeVp.height,
      baseHideTitleArea,
      baseHideBottomBuilder,
      blocked,
    )
    return {
      hideTitleArea: flags.hideTitleArea,
      hideBottomBuilder: flags.hideBottomBuilder,
      hideStatusBar: flags.hideStatusBar,
      mode: HideMode.SCROLL_UP,
    }
  }

  private restoreBottomBar(): void {
    if (this.bottomBarVisibleByScroll) return
    this.bottomBarVisibleByScroll = true
    if (!this.tabBarHiddenForKeyboard) this.tabController.applyShowAnimation(HdsAnimationMode.SCROLL_ANIMATION)
  }

  private onRootTabScroll(index: number, offset: number, state: ScrollState): void {
    if (index === this.selectedTab && state !== ScrollState.Idle) noteRootScroll()
    // Accumulate small scroll updates so a slow reverse gesture also restores the bar.
    const previous = this.bottomBarOffsets[index]
    if (index !== this.selectedTab || !this.bottomBarScrollHideEnabled || this.tabBarHiddenForKeyboard) {
      this.bottomBarOffsets[index] = offset
      return
    }
    if (offset <= 6) {
      this.bottomBarOffsets[index] = offset
      this.restoreBottomBar()
      return
    }
    if (state === ScrollState.Idle || this.bottomBarAnimationTimer !== -1) return
    const delta = offset - previous
    if (Math.abs(delta) <= 6) return
    this.bottomBarOffsets[index] = offset
    const visible = delta < 0
    if (visible === this.bottomBarVisibleByScroll) return
    this.bottomBarVisibleByScroll = visible
    if (visible) this.tabController.applyShowAnimation(HdsAnimationMode.SCROLL_ANIMATION)
    else this.tabController.applyHideAnimation(HdsAnimationMode.SCROLL_ANIMATION)
    this.bottomBarAnimationTimer = setTimeout((): void => { this.bottomBarAnimationTimer = -1 }, 180)
  }

  @Monitor('libraryUpdateState.revision')
  private onLibraryUpdateCompleted(): void {
    this.refreshLibraryUpdateBadge(this.getUIContext().getHostContext() as common.UIAbilityContext)
    if (this.libraryUpdateState.shelfChanged) this.refreshLibrarySnapshot()
  }

  // Publishing the shelf also serves local imports and metadata edits. Download
  // work is signaled by its queue or by workflows that replace its inputs.
  private refreshLibrarySnapshot(removedIds?: ComicId[]): void {
    const publishNow = !this.isReaderRouteVisible()
    if (removedIds !== undefined && publishNow && !this.libraryPresentationPending) {
      this.shelfRemovalRevision = this.libraryRevision + 1
      // Removing a work cannot change the active category or promote another
      // resume card while the existing card still belongs to the shelf.
      if (removedIds.includes(this.continueReadingCard.comicId) ||
        removedIds.includes(this.scopedContinueReadingCard?.comicId ?? '') ||
        this.modernContinueReadingCards.some((card: ContinueReadingCardViewModel): boolean => removedIds.includes(card.comicId)) ||
        this.privateShelfContinueReadingCards.some((card: ContinueReadingCardViewModel): boolean => removedIds.includes(card.comicId))) {
        this.continueReadingShelfRevision += 1
      }
    } else {
      this.shelfRemovalRevision = -1
    }
    this.libraryPageUpdates.mihonLink = undefined
    this.libraryPresentationPending = true
    if (publishNow) this.publishDeferredReaderBackgroundPresentation()
  }

  @Computed
  private get continueReadingCard(): ContinueReadingCardViewModel {
    return this.latestVisibleContinueReadingCard('')
  }

  @Computed
  private get scopedContinueReadingCard(): ContinueReadingCardViewModel | undefined {
    const scope = this.libraryPrivacy.independentShelfOpen ? '' : this.libraryPrivacy.visibleCategoryId
    return scope.length > 0 ? this.latestVisibleContinueReadingCard(scope) : undefined
  }

  private latestVisibleContinueReadingCard(scope: string): ContinueReadingCardViewModel {
    return this.recentVisibleContinueReadingCards(scope, 1)[0] ?? createLibraryContinueReadingCard([])
  }

  @Computed
  private get modernContinueReadingCards(): ContinueReadingCardViewModel[] {
    if (!this.libraryModernHeader.enabled || !this.libraryModernHeader.continueReadingEnabled) return []
    const scope = this.libraryPrivacy.independentShelfOpen ? '' : this.libraryPrivacy.visibleCategoryId
    return this.recentVisibleContinueReadingCards(scope, 3)
  }

  @Computed
  private get privateShelfContinueReadingCards(): ContinueReadingCardViewModel[] {
    if (!this.libraryPrivacy.independentShelfVisible) return []
    return this.recentVisibleContinueReadingCards('', 3, true)
  }

  private recentVisibleContinueReadingCards(scope: string, limit: number, privateShelf: boolean = false): ContinueReadingCardViewModel[] {
    // The protected shelf shares one resume list across its private categories.
    void this.continueReadingShelfRevision
    void this.readerProgressRevision
    void this.languageState.effectiveLocale
    if (!this.libraryStore.hasComics()) return []
    const privateIds = this.privateCategoryIds
    const visibleMembership = privateIds.size === 0 && !privateShelf ? undefined :
      (ids: string[] | undefined): boolean => visibleLibraryMembership(ids, privateIds, scope, privateShelf)
    const candidates: Comic[] = []
    const positions = new Map<ComicId, ReadingProgress>()
    const traceId = scope.length === 0 && !privateShelf ? 0 : 1
    hiTraceMeter.startTrace('KomaShelfFindResume', traceId)
    let latest: ReadingProgress[]
    try {
      latest = this.readerSessionStore.latestMatchingProgress((progress: ReadingProgress): boolean => {
        const comic = this.libraryStore.getComicSummary(progress.comicId)
        if (comic === undefined || this.libraryStore.isLocalFolderWorkMissing(comic.id)) return false
        const visible = privateShelf ? isPrivateLibraryComic(comic, this.privateCategoryIds) :
          showLibraryComic(comic, this.privateCategoryIds, scope)
        if (!visible) return false
        const saved = this.libraryStore.shelfProgress(comic, progress)
        if (saved === undefined) return false
        positions.set(comic.id, saved)
        return true
      }, limit, this.libraryStore.resumeShelfScope(visibleMembership))
    } finally {
      hiTraceMeter.finishTrace('KomaShelfFindResume', traceId)
    }
    for (const progress of latest) {
      const comic = this.libraryStore.getComicSummary(progress.comicId)
      if (comic !== undefined) candidates.push(comic)
    }
    candidates.sort((left: Comic, right: Comic): number =>
      (positions.get(right.id)?.updatedAt ?? 0) - (positions.get(left.id)?.updatedAt ?? 0) ||
      left.sortTitle.localeCompare(right.sortTitle) || left.createdAt - right.createdAt)
    return candidates.slice(0, limit).map((comic: Comic): ContinueReadingCardViewModel => {
      void this.libraryPageUpdates.workCoverRevision(comic.id, comic.sourceKind)
      return createLibraryContinueReadingCard([comic], this.readerSessionStore, this.presentationByComicId,
        positions, (id: ComicId, chapterId?: string): string | undefined =>
          this.libraryStore.readComicChapterTitle(id, chapterId))
    })
  }

  @Computed
  private get privateCategoryIds(): Set<string> {
    void this.shelfCategoryRevision
    return privateLibraryCategoryIds(this.libraryStore.listCustomCategories())
  }

  @Monitor('shelfCategoryRevision')
  private reconcileLibraryPrivacy(): void {
    const scope = this.libraryPrivacy.categoryId
    if (scope.length > 0 && !this.privateCategoryIds.has(scope)) {
      if (this.libraryPrivacy.independentShelfOpen) this.libraryPrivacy.lock()
      else this.libraryPrivacy.leaveCategory()
    }
  }

  private canOpenLibraryComic(comicId: ComicId, detail?: MangaDetailRouteChromeState): boolean {
    const comic = this.libraryStore.getComicSummary(comicId)
    if (comicId === this.privateShelfOpenedComicId && this.libraryPrivacy.independentShelfVisible &&
      isPrivateLibraryComic(comic, this.privateCategoryIds)) return true
    if (showLibraryComic(comic, this.privateCategoryIds, this.libraryPrivacy.visibleCategoryId)) return true
    // Only reads requested by the visible detail can use its single-book grant.
    // The shelf, history, next book and other entry points retain their own scope.
    if (!detail?.visible || this.detailAt(this.appPathStack.size() - 1) !== detail) return false
    const owner = this.activePrivateDetail()
    return owner !== undefined && this.libraryPrivacy.detailWork(owner) === comicId && this.libraryPrivacy.visibleDetail(owner)
  }

  private readerChapterIdForComic(comic: Comic): string | undefined {
    // The last read server chapter can be newer than the saved phone
    // catalogue. Let openReader resolve the ID instead of replacing it here.
    if (comic.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE) return this.readerChapterIdForOpen(comic)
    const progress = this.readerSessionStore.getComicProgress(comic)
    if (progress !== undefined && comic.chapters.some((chapter: Chapter): boolean => chapter.id === progress.chapterId)) {
      return progress.chapterId
    }
    const sourceOrder = sourceChapterOrderFor(comic.sourceRuntimeId)
    return firstReaderChapter(chapterReadingChaptersFor(comic.id, comic.chapters), sourceOrder,
      this.readerSessionStore.chapterReadLookup(comic.id), chapterReadingSortFor(comic.id),
      chapterOrderLocalStore.resolveComic(comic, sourceOrder))?.id
  }

  private openLibraryContinueReading(comicId: ComicId, privateShelf: boolean = false,
    entry?: ReaderEntrySurface, scope?: ReaderShelfScope): void {
    if (privateShelf && (this.topPrivateShelf() === undefined || !this.allowPrivateShelfWork(comicId))) return
    if (!this.canOpenLibraryComic(comicId)) return
    const comic = this.libraryStore.getComic(comicId)
    if (comic === undefined) {
      this.showToast(AppStrings.get('common_unavailable'))
      return
    }
    const chapterId = this.readerChapterIdForComic(comic)
    void this.openReader(comicId, chapterId, 'resume', undefined, undefined, undefined, entry, undefined, scope)
  }

  private canContinueBook(work: string): boolean {
    return this.readerOpen && !this.readerClosing && this.readerRouteVisible && this.isReaderRouteVisible() &&
      this.readerSessionConfig.comicId === work && !this.readerSessionLoading && this.appForegroundState.active &&
      !this.continuationRuntime.continuedAway && !this.privateContinuationSession(work)
  }

  private async findNextBook(work: string, current: () => boolean): Promise<ReaderNextBook | undefined> {
    const epoch = this.readerOpenEpoch
    const active = (): boolean => current() && epoch === this.readerOpenEpoch && this.canContinueBook(work)
    if (!active() || !this.libraryStore.getComicSummary(work)) return undefined
    const books = await readerShelfBooks(this.libraryStore, this.readerShelfScope, active)
    if (!active()) return undefined
    return nextReaderBook(books, work, this.privateCategoryIds,
      this.libraryPrivacy.visibleCategoryId, (source?: string): boolean => this.incognito.isSourceEnabled(source))
  }

  private async continueNextBook(work: string, next: ReaderNextBook): Promise<void> {
    if (!this.canContinueBook(work) || !this.canOpenLibraryComic(work) || !this.canOpenLibraryComic(next.id)) return
    const comic = this.libraryStore.getComic(next.id)
    const chapter = comic === undefined ? undefined : this.readerChapterIdForComic(comic)
    if (!comic || comic.title !== next.title || !chapter || this.libraryStore.isLocalFolderWorkMissing(next.id)) {
      this.showToast(AppStrings.get('common_unavailable'))
      return
    }
    // Commit the old work before the new session takes ownership of progress.
    // Keep the current Reader destination and its original Back destination.
    this.commitReaderWork()
    this.refreshReadingPresentation([work])
    try {
      await this.openReader(next.id, chapter, 'resume', undefined, undefined, undefined, undefined, undefined, this.readerShelfScope)
    } finally {
      if (this.readerOpen && !this.readerClosing) {
        this.syncReadingSessionActivity()
        this.beginReaderTracking(this.readerSessionConfig.comicId, this.readerSessionConfig.sourceRuntimeId)
      }
    }
  }

  private resumeMiniBarCard(): ContinueReadingCardViewModel {
    const scoped = this.scopedContinueReadingCard
    if (this.libraryPrivacy.visibleCategoryId.length > 0 && scoped !== undefined &&
      this.canOpenLibraryComic(scoped.comicId)) return scoped
    return this.continueReadingCard
  }

  private canShowResumeMiniBar(): boolean {
    // This device's bottom MiniBar preference is independent of the shelf card.
    if (this.appearanceState.resumeMiniBarMode === ResumeMiniBarMode.OFF) return false
    const comicId = this.resumeMiniBarCard().comicId
    return comicId.length > 0 && this.canOpenLibraryComic(comicId) &&
      (this.selectedTab !== TabIndex.LIBRARY || !this.libraryTitleBar.selectionMode)
  }

  @Computed
  private get resumeMiniBarVisible(): boolean {
    return this.displayedResumeMiniBarCard !== undefined
  }

  @Computed
  private get resumeMiniBarDirect(): boolean {
    return this.appearanceState.resumeMiniBarMode === ResumeMiniBarMode.READ
  }

  @Computed
  private get displayedResumeMiniBarCard(): ContinueReadingCardViewModel | undefined {
    return this.canShowResumeMiniBar() ? this.resumeMiniBarCard() : undefined
  }

  @Computed
  private get rootTabsFloatingStyle(): HdsTabsFloatingStyle {
    const content = this.resumeMiniBarContent
    return {
      barBottomMargin: ThemeConstants.SPACE_XL,
      adaptToHandedness: true,
      // Pass the same mounted content through native tab transitions. A builder
      // callback can recreate the Image when HDS attaches the slot again.
      miniBar: content === undefined || !this.resumeMiniBarVisible ? undefined : {
        miniBarBuilder: content,
        miniBarStyle: this.resumeMiniBarDirect ? HdsBarStyle.COLLAPSE : undefined,
        // An interrupted animation can report its old style on completion.
        onBarStyleChange: (style: HdsBarStyle): void => {
          this.resumeMiniBarExpanded = style === HdsBarStyle.EXPAND
        },
      },
      systemMaterialEffect: komaHdsMaterial(),
    }
  }

  private resumeMiniBarBounds(): ReadButtonBounds | undefined {
    // Measure both legs independently. HDS decides the location, size and
    // handedness of the slot. Never land on a hidden or different work.
    if (this.displayedResumeMiniBarCard?.comicId !== this.readerSessionConfig.comicId) return undefined
    if (!this.resumeMiniBarDirect && this.resumeMiniBarExpanded) return readerCardBounds(this.getUIContext(), MINI_BAR_ID)
    // The slot owns the geometry even when its image is not available.
    const bounds = readerCardBounds(this.getUIContext(), MINI_BAR_COVER_ID)
    if (bounds) {
      bounds.artworkId = MINI_BAR_ARTWORK_ID
      bounds.fillsFrame = true
    }
    return bounds
  }

  private resumeMiniBarParams(): ResumeMiniBarContentParams {
    return {
      info: this.displayedResumeMiniBarCard,
      expanded: !this.resumeMiniBarDirect && this.resumeMiniBarExpanded,
      direct: this.resumeMiniBarDirect,
      onOpen: (comicId: ComicId, destination: ResumeMiniBarDestination): void => {
        if ((this.resumeMiniBarDirect ? destination === 'reader' : this.resumeMiniBarExpanded) && this.canShowResumeMiniBar() &&
          comicId === this.resumeMiniBarCard().comicId) {
          // Only the user controls the native MiniBar. Opening a destination
          // must not ask HDS to collapse it underneath the outgoing frame.
          if (destination === 'detail') this.openLibraryMangaDetail(comicId)
          else this.openLibraryContinueReading(comicId, false, this.miniBarEntry)
        }
      },
    }
  }

  @Monitor('displayedResumeMiniBarCard', 'resumeMiniBarExpanded', 'resumeMiniBarDirect')
  private updateResumeMiniBarContent(change: IMonitor): void {
    const params = this.resumeMiniBarParams()
    const previous = change.value<ContinueReadingCardViewModel | undefined>('displayedResumeMiniBarCard')?.before
    const styleChanged = change.dirty.includes('resumeMiniBarExpanded') || change.dirty.includes('resumeMiniBarDirect')
    if (!styleChanged && previous && params.info &&
      sameContinueReadingCard(previous, params.info)) return
    // Native HDS owns expand/collapse. Only fade a visible card's contents.
    const replace = !!previous && !!params.info && !styleChanged &&
      this.canOpenLibraryComic(previous.comicId)
    this.miniBarMotion.update(this.getUIContext(), 200, (): boolean => replace && this.rootNavigation.visible,
      (): void => { this.resumeMiniBarContent?.update(params) })
  }

  private queueReadingPresentation(comicIds?: string[]): void {
    if (!this.readingPresentationPending) this.pendingReadingComicIds = comicIds
    else if (comicIds === undefined) this.pendingReadingComicIds = undefined
    else if (this.pendingReadingComicIds !== undefined) {
      this.pendingReadingComicIds = Array.from(new Set(this.pendingReadingComicIds.concat(comicIds)))
    }
    this.readingPresentationPending = true
  }

  private refreshReadingPresentation(comicIds?: string[], immediate: boolean = false): void {
    this.queueReadingPresentation(comicIds)
    if (immediate || !this.isReaderRouteVisible()) this.publishDeferredReaderBackgroundPresentation()
  }

  /** The stores and sync continue live. Refresh the covered views when Reader yields the route. */
  private publishDeferredReaderBackgroundPresentation(): void {
    if (!this.readerRouteVisible && this.pendingImportedCoverIds.size > 0) {
      this.libraryPageUpdates.publishWorkCovers(Array.from(this.pendingImportedCoverIds))
      this.pendingImportedCoverIds.clear()
    }
    if (this.libraryPresentationPending) {
      this.libraryPresentationPending = false
      if (this.shelfRemovalRevision !== this.libraryRevision + 1) {
        // Linking replaces a work and its reading state, without editing category definitions.
        if (this.libraryPageUpdates.mihonLink?.revision !== this.libraryRevision + 1) this.shelfCategoryRevision += 1
        // A paired progress publication already refreshes the continue card.
        if (!this.readingPresentationPending) this.continueReadingShelfRevision += 1
      }
      this.libraryRevision += 1
    }
    if (this.readingPresentationPending) {
      this.readingPresentationPending = false
      const ids = this.pendingReadingComicIds
      this.pendingReadingComicIds = undefined
      this.readingPresentationChange = ids === undefined ? undefined : { revision: this.readerProgressRevision + 1, comicIds: ids }
      this.readerProgressRevision += 1
    }
  }

  @Monitor('detailTransition.phase')
  private publishLinkedShelfBehindDetail(): void {
    const token = this.pendingDetailShelfPublicationToken
    if (token === undefined) return
    if (!this.detailTransition.owns(token)) {
      this.pendingDetailShelfPublicationToken = undefined
      return
    }
    if (this.detailTransition.phase !== MangaDetailTransitionPhase.OPEN) return
    this.pendingDetailShelfPublicationToken = undefined
    // Once the detail has settled, publish the committed link while it
    // covers the shelf. A fast Back keeps the normal return-time handoff.
    this.afterTwoFrames((): void => {
      const paths = this.appPathStack.getAllPathName()
      const top = paths.length - 1
      if (paths[top] !== RouteName.MANGA_DETAIL) return
      const param = this.appPathStack.getParamByIndex(top) as MangaDetailRouteParam | undefined
      const link = this.libraryPageUpdates.mihonLink
      if (!this.appForegroundState.active || param?.transitionToken !== token || !this.detailTransition.owns(token) ||
        this.detailTransition.phase !== MangaDetailTransitionPhase.OPEN || !this.libraryPresentationPending ||
        link?.revision !== this.libraryRevision + 1 ||
        (this.readingPresentationPending && !this.pendingReadingComicIds?.every((id: string): boolean => link.comicIds.includes(id)))) return
      hiTraceMeter.startTrace('KomaPublishLinkedShelfBehindDetail', token)
      try {
        this.publishDeferredReaderBackgroundPresentation()
      } finally {
        hiTraceMeter.finishTrace('KomaPublishLinkedShelfBehindDetail', token)
      }
    })
  }

  private cleanupService(): ReadDownloadCleanup {
    if (this.readDownloadCleanup === undefined) {
      this.readDownloadCleanup = new ReadDownloadCleanup()
    }
    return this.readDownloadCleanup
  }

  private resumeAutomaticDownloadQueue(): void {
    if (!this.libraryUpdateReady) return
    const isolated = shouldSuppressKomaDeviceVerificationBackgroundSideEffects()
    const work = komaDownloadVerificationWork()
    if (this.automaticDownloads && !this.automaticDownloads.isCurrent()) {
      this.automaticDownloads.dispose()
      this.automaticDownloads = undefined
    }
    if (isolated && !work) return
    if (this.automaticDownloads === undefined) {
      this.automaticDownloads = new AutomaticDownloadController({ context: this.getUIContext().getHostContext() as common.UIAbilityContext,
        library: this.libraryStore, registry: this.sourceRegistry,
        verificationWork: isolated ? work : undefined,
        canRun: (): boolean => shouldSuppressKomaDeviceVerificationBackgroundSideEffects() === isolated &&
          komaDownloadVerificationWork() === work,
      }, (): void => { if (!isolated) this.suwayomiSync?.schedule() })
    }
    this.automaticDownloads.wake()
  }

  private automaticSourceHealthActive(): boolean {
    return this.healthSchedulerMounted && this.healthSchedulerReady && this.catalogFilters.loaded &&
      this.sourceBrowseState.autoHealthEnabled && this.appForegroundState.active &&
      !shouldSuppressKomaDeviceVerificationBackgroundSideEffects()
  }

  @Monitor('appForegroundState.active', 'catalogFilters.loaded', 'sourceBrowseState.autoHealthEnabled',
    'sourceBrowseState.autoHealthIntervalMinutes')
  private scheduleAutomaticSourceHealth(): void {
    if (this.automaticHealthTimer >= 0) clearTimeout(this.automaticHealthTimer)
    this.automaticHealthTimer = -1
    if (this.automaticSourceHealthActive()) {
      this.automaticHealthTimer = setTimeout((): void => { this.runAutomaticSourceHealth() }, 500)
    }
  }

  private runAutomaticSourceHealth(): void {
    this.automaticHealthTimer = -1
    if (!this.automaticSourceHealthActive()) return
    if (!appSourceHealthBatch.running) {
      // A transient search in Browse cannot narrow an application-wide scheduled check.
      const filters = this.catalogFilters.filters
      const sources = this.sourceRegistry.listInstalledSourceCatalog().filter((source): boolean => source.enabled &&
        sourceMatchesCatalogFilters(source.language, source.nsfw, source.contentRating, filters))
      const names = new Map<string, string>()
      sources.forEach((source): void => { names.set(source.sourceId, sourceDisplayName(source.sourceId, source.displayName)) })
      const collator = new Intl.Collator('zh-CN')
      sources.sort((left, right): number => compareSourceNames(names.get(left.sourceId) ?? left.displayName, left.sourceId,
        names.get(right.sourceId) ?? right.displayName, right.sourceId, collator))
      const ids = catalogHealthCheckOrder(sources, this.catalogFilters.pinnedSourceIds,
        (language: string): boolean => this.catalogFilters.languageGroupExpanded(language, '') === false)
      appSourceHealthBatch.startAutomatic(ids, this.sourceBrowseState.autoHealthIntervalMinutes * 60000,
        (): boolean => this.automaticSourceHealthActive())
    }
    this.automaticHealthTimer = setTimeout((): void => { this.runAutomaticSourceHealth() }, 60000)
  }

  @Monitor('appForegroundState.revision')
  private runForegroundLibraryUpdate(): void {
    if (!this.libraryUpdateReady || !this.appForegroundState.active ||
      shouldSuppressKomaDeviceVerificationBackgroundSideEffects()) {
      return
    }
    this.resumeAutomaticDownloadQueue()
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    void (this.libraryUpdateState.busy ? Promise.resolve() :
      applyBackgroundLibraryResults(context, this.libraryStore, this.libraryPersistenceService)).then(() => requestLibraryUpdateCheck({
      context,
      libraryStore: this.libraryStore,
      sourceRegistry: this.sourceRegistry,
      libraryPersistenceService: this.libraryPersistenceService,
      reason: 'due',
      requireForeground: true,
    })).then((result) => {
      console.info('[LibraryUpdate] step=foreground_check status=' + result.status)
      if (result !== undefined) this.showLibraryUpdateResult(result, false)
    }).catch((_error: Error) => {
      DiagnosticLogger.warn('index', 'foreground_check_failed', '[LibraryUpdate] step=foreground_check_failed')
    })
  }

  @Monitor('membership.activePro')
  private onProAccessChanged(): void {
    if (shouldSuppressKomaDeviceVerificationBackgroundSideEffects()) return
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    this.runForegroundLibraryUpdate()
    void synchronizeBackgroundMaintenance(context)
      .catch((error: Error): void => { DiagnosticLogger.exception('maintenance', 'membership_schedule_failed', error) })
  }

  private checkLibraryUpdatesNow(showStart: boolean = false, category?: LibraryUpdateCategoryTarget): Promise<void> {
    if (showStart && this.appForegroundState.active) this.showLibraryUpdateToast(AppStrings.get('library_updates_checking'))
    return this.runLibraryUpdateCheck(category)
  }

  private async runLibraryUpdateCheck(category?: LibraryUpdateCategoryTarget): Promise<void> {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      await applyBackgroundLibraryResults(context, this.libraryStore, this.libraryPersistenceService)
      const result = await requestLibraryUpdateCheck({ context, libraryStore: this.libraryStore,
        sourceRegistry: this.sourceRegistry, libraryPersistenceService: this.libraryPersistenceService,
        reason: 'manual', category, requireForeground: true })
      this.showLibraryUpdateResult(result, true)
    } catch (error) {
      DiagnosticLogger.exception('library_updates', 'check_failed', error as Error)
      if (this.appForegroundState.active) this.showLibraryUpdateToast(AppStrings.get('library_updates_check_failed'))
    }
  }

  private showLibraryUpdateToast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast(komaToastOptions({ message }))
    } catch (_error) {
      // An unavailable prompt cannot prevent a manual update check from starting.
      DiagnosticLogger.warn('library_updates', 'toast_failed', 'reason=unavailable')
    }
  }

  private showLibraryUpdateResult(result: LibraryUpdateCheckResult, manual: boolean): void {
    if (!this.appForegroundState.active) return
    const summary = result.summary
    const count = summary === undefined ? 0 : countLibraryUpdateNewChapters(summary)
    if (count > 0) {
      this.showLibraryUpdateToast(AppStrings.get('library_update_found_new_chapters').replace('%s', `${count}`))
    } else if (manual) {
      const failed = result.status === 'failed' || result.status === 'unavailable' ||
        (summary !== undefined && classifyLibraryUpdateSummary(summary) === 'all-failed')
      this.showLibraryUpdateToast(AppStrings.get(result.persistenceFailed ? 'library_updates_save_failed' :
        failed ? 'library_updates_check_failed' : 'library_update_no_new_chapters'))
    }
  }

  private async refreshBookshelf(category?: LibraryUpdateCategoryTarget): Promise<void> {
    try {
      await this.syncFromRootRefresh()
    } finally {
      // Include newly synced books and avoid competing for the library write guard.
      void this.checkLibraryUpdatesNow(true, category)
    }
  }

  private async syncFromRootRefresh(): Promise<void> {
    try {
      await appDeviceSync.syncFromRefresh()
    } catch (error) {
      if ((error as Error).message !== 'sync_local_busy') throw error as Error
      await BackupRestoreActivity.waitForDeviceSyncIdle()
      await appDeviceSync.syncFromRefresh()
    }
  }

  private libraryUpdatesTitleBarOptions(chrome: LibraryUpdatesChrome, server?: SuwayomiVisibility): Record<string, Object> {
    const canCancel = !chrome.busy || !!server?.selectionProgress
    const options = this.navDestTitleBarOpts(chrome.selecting
      ? (server?.selectionProgress || AppStrings.get('chapter_list_selected_count').replace('%s', `${chrome.selectedKeys.size}`))
      : AppStrings.get(server ? 'suwayomi_updates' : 'library_updates_title'))
    const content = options['content'] as Record<string, Object>
    // Clearing the override restores the system back button after selection.
    const close: Record<string, Object> = {
      'label': AppStrings.get('common_cancel'), 'icon': $r('sys.symbol.xmark'), 'isEnabled': canCancel,
      'action': (): void => { if (canCancel) chrome.exitSelection(this.getUIContext()) },
    }
    content['backIcon'] = chrome.selecting ? close : {} as Record<string, Object>
    const canChange = !chrome.busy && !server?.busy
    if (chrome.selecting) {
      const select: Record<string, Object> = {
        'label': AppStrings.get(chrome.allSelected ? 'chapter_list_menu_deselect_all_filtered' :
          'chapter_list_menu_select_all_filtered'),
        'icon': chrome.allSelected ? $r('sys.symbol.square') : $r('sys.symbol.checkmark_square'),
        'isEnabled': canChange, 'action': (): void => { chrome.request('toggleAll') },
      }
      const enabled = chrome.selectedKeys.size > 0 && canChange
      const download: Record<string, Object> = { 'label': AppStrings.get(server ? 'suwayomi_to_server_short' : 'manga_detail_action_download_chapter'),
        'isEnabled': enabled, 'action': (): void => { chrome.request('download') } }
      const mark: Record<string, Object> = { 'label': AppStrings.get('chapter_list_menu_mark_read'),
        'isEnabled': enabled, 'action': (): void => { chrome.request('markRead') } }
      const items: Record<string, Object>[] = [{ 'content': select }, { 'content': download }, { 'content': mark }]
      if (server) {
        download['icon'] = ThemeConstants.SERVER_DOWNLOAD_ICON
        mark['icon'] = $r('sys.symbol.checkmark_circle')
      }
      content['menu'] = { 'value': items, 'maxCount': server ? 3 : 2 } as Record<string, Object>
      return options
    }
    // The dot follows the unread-only view, independently of the shelf's new-update badge.
    const visibilityIcon: Resource | SymbolGlyphModifier = chrome.unreadOnly
      ? new SymbolGlyphModifier($r('sys.symbol.envelope_badge_dot')).fontSize(ThemeConstants.FONT_SIZE_H1)
        .fontColor([ThemeConstants.BRAND_PRIMARY])
      : $r('sys.symbol.envelope')
    const visibility: Record<string, Object> = { 'label': AppStrings.get(chrome.unreadOnly ?
      'library_updates_show_all' : 'library_updates_unread_only'), 'icon': visibilityIcon, 'isEnabled': !server || canChange,
      'action': (): void => {
        if (server) {
          // Keep the old filter and its rows until the server confirms
          // the new scope. A timeout must not announce a successful switch.
          if (canChange) server.request('toggleUnread')
          return
        }
        chrome.unreadOnly = !chrome.unreadOnly
        this.showLibraryUpdateToast(AppStrings.get(chrome.unreadOnly ?
          'library_updates_showing_unread' : 'library_updates_showing_all'))
      } }
    if (server) {
      const run: Record<string, Object> = { 'label': AppStrings.get(server.running ? 'suwayomi_stop' : 'suwayomi_update_all'),
        'icon': server.running ? $r('sys.symbol.square_fill') : $r('sys.symbol.arrow_clockwise'),
        'isEnabled': canChange && server.updateStateKnown, 'action': (): void => { server.request('start') } }
      const items: Record<string, Object>[] = [{ 'content': visibility }, { 'content': run }]
      if (!server.running && server.updateStateKnown && server.hasUpdateCategories) {
        const choose: Record<string, Object> = { 'label': AppStrings.get('suwayomi_update_category'),
          'icon': $r('sys.symbol.folder'), 'isEnabled': canChange,
          'action': (): void => { server.request('selectCategory') } }
        items.push({ 'content': choose })
      }
      content['menu'] = { 'value': items, 'maxCount': 2 } as Record<string, Object>
      return options
    }
    const check: Record<string, Object> = { 'label': AppStrings.get('source_pkg_check_updates'),
      'icon': $r('sys.symbol.arrow_clockwise'), 'isEnabled': !this.libraryUpdateState.busy,
      'action': (): void => { this.libraryUpdatesRefreshController.triggerTopRefresh() } }
    const items: Record<string, Object>[] = [{ 'content': visibility }, { 'content': check }]
    content['menu'] = { 'value': items, 'maxCount': 2 } as Record<string, Object>
    return options
  }

  private openLibraryCategories(stack: NavPathStack = this.appPathStack): void {
    stack.pushPath({ name: RouteName.LIBRARY_CATEGORIES, param: new LibraryCategoryManagementChrome() })
  }

  private editShelfCategories(comicIds: ComicId[], added: string[], removed: string[]): void {
    const changed = editComicCategoriesAndPersistLibraryStore(this.libraryStore,
      this.ensureLibraryPersistenceService(), comicIds, added, removed)
    if (changed > 0) {
      this.refreshLibrarySnapshot()
      this.resumeAutomaticDownloadQueue()
    }
  }

  private onMangaDetailLibraryChanged(): void {
    this.refreshLibrarySnapshot()
    const transientRequest = this.activeSourceReaderRequest
    if (transientRequest === undefined) {
      return
    }
    if (this.libraryStore.getComicSummary(transientRequest.comicId) !== undefined) {
      // The user explicitly collected this source item while its Reader was
      // open. From this point it owns normal shelf/history semantics, so a
      // later chapter switch must not recreate transient source history.
      this.activeSourceReaderRequest = undefined
    }
  }

  private readerChapterIdForOpen(comic: Comic, requestedChapterId?: string): string | undefined {
    if (requestedChapterId !== undefined && requestedChapterId.trim().length > 0) {
      return requestedChapterId
    }
    const progress = this.readerSessionStore.getProgress(comic.id)
    if (progress !== undefined && (comic.chapters.some((chapter: Chapter): boolean => chapter.id === progress.chapterId) ||
      comic.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE ||
      (comic.sourceRuntimeId !== undefined && comic.sourceRuntimeId.trim().length > 0))) {
      return progress.chapterId
    }
    const sourceOrder = sourceChapterOrderFor(comic.sourceRuntimeId)
    const firstChapter = firstReaderChapter(chapterReadingChaptersFor(comic.id, comic.chapters), sourceOrder,
      this.readerSessionStore.chapterReadLookup(comic.id), chapterReadingSortFor(comic.id),
      chapterOrderLocalStore.resolveComic(comic, sourceOrder))
    return firstChapter?.id
  }

  private chapterNeedsReaderSourcePages(comic: Comic, chapterId: string | undefined): boolean {
    if (chapterId === undefined ||
      comic.sourceKind !== ComicSourceKind.PRIVATE_LIBRARY ||
      comic.sourceRuntimeId === undefined ||
      comic.sourceRuntimeId.trim().length === 0) {
      return false
    }
    const chapter = comic.chapters.find((item: Chapter): boolean => item.id === chapterId)
    // Keep valid plans cache-first. A changed source preference must reach
    // get_pages again; existing image files and downloaded chapters stay intact.
    return chapter !== undefined && !sourceChapterPagesMatchSettings(chapter, comic.sourceRuntimeId)
  }

  private logReaderSourcePagesUnavailable(reasonCode?: string): void {
    if (reasonCode === 'pages_missing' ||
      reasonCode === 'chapter_missing' ||
      reasonCode === 'source_missing' ||
      reasonCode === 'source_not_installed' ||
      reasonCode === 'source_lookup_failed' ||
      reasonCode === 'source_disabled' ||
      reasonCode === 'source_pages_failed') {
      DiagnosticLogger.warn('index', 'open_source_pages_unavailable', `[Reader] step=open_source_pages_unavailable failed=true reason=${reasonCode}`)
      return
    }
    DiagnosticLogger.warn('index', 'open_source_pages_unavailable', '[Reader] step=open_source_pages_unavailable failed=true reason=source_pages_unavailable')
  }

  private async readOfflineReaderChapter(comicId: ComicId, chapterId: string | undefined):
    Promise<OfflineDownloadManifestValidation | undefined> {
    if (chapterId === undefined || chapterId.length === 0) {
      return undefined
    }
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      if (context === undefined || context.filesDir === undefined || context.filesDir.length === 0) {
        return undefined
      }
      const root = komaContentStorageBase(context)
      const key = komaRuntimeStorageKey(context)
      const queue = new OfflineDownloadQueueStore(root, key)
      const before = queue.loadTask({ comicId, chapterId })
      const validation = await validateStoredDownloadManifestAsync(root, key, comicId, chapterId,
        { validateContentHash: false })
      if (before !== undefined) queue.recordChapterAvailability(before, validation)
      return validation
    } catch (_error) {
      DiagnosticLogger.warn('index', 'open_manifest_probe', '[ReaderOffline] step=open_manifest_probe failed=true reason=manifest_session')
      return undefined
    }
  }

  private async readReaderPagesWithVerification<T>(sourceId: string | undefined,
    read: (guardId?: string) => Promise<T>, current?: () => boolean, interactive: boolean = true): Promise<T> {
    const entry = sourceId === undefined ? undefined : this.sourceRegistry.lookup(sourceId).entry
    if (sourceId === undefined || entry === undefined || current === undefined || (entry.webSessionOrigins ?? []).length === 0) {
      return read()
    }
    const guard = newSourceRuntimeOperationGuardId()
    const release = registerSourceRuntimeOperationGuard(guard, current)
    try {
      // Page plans return structured failures; chapter catalogues throw them.
      // Both belong to the same visible reader operation and exact HTTP retry.
      let result: T | undefined = undefined
      let failure: SourceRuntimeError | undefined = undefined
      try { result = await read(guard) } catch (error) {
        if (!(error instanceof SourceRuntimeError)) throw error as Error
        failure = error
      }
      const details = failure?.diagnostic ?? (result as SourceChapterPageFailure | undefined)?.sourceFailure
      const finish = (): T => {
        if (failure !== undefined) throw failure
        return result as T
      }
      // Speculative page plans can fail without interrupting the current chapter.
      // Keep the same error so an actual chapter selection can recover it.
      if (!interactive || details?.kind !== 'challenge' || !current()) return finish()
      const pending = this.readerWebChallenge
      if (pending !== null) {
        if (pending.params.sourceSession?.sourceId !== sourceId) return finish()
        const verified = await pending.completed
        return verified && current() ? await read(guard) : finish()
      }
      const exactUrl = sourceRejectedRequestUrl(sourceId, guard)
      if (exactUrl.length === 0 || !(entry.webSessionOrigins ?? []).includes(sourceWebOrigin(exactUrl))) return finish()
      const params = prepareSourceWebSession(sourceId, entry.manifestName, guard)
      if (params?.sourceSession === undefined) return finish()
      const verified = await new Promise<boolean>((resolve: (value: boolean) => void): void => {
        this.readerWebChallenge = new ReaderSourceWebChallenge(params, current, resolve)
      })
      return verified && current() ? await read(guard) : finish()
    } finally {
      release()
      clearSourceRejectedRequest(sourceId, guard)
    }
  }

  private finishReaderWebChallenge(request: ReaderSourceWebChallenge, verified: boolean): void {
    if (this.readerWebChallenge !== request) return
    this.readerWebChallenge = null
    request.finish(verified)
  }

  private readerPageRequestCurrent(openEpoch: number): boolean {
    return this.readerOpenEpoch === openEpoch && this.readerOpen && !this.readerClosing
  }

  private async ensureReaderSourceChapterPages(comic: Comic, chapterId: string | undefined,
    onSourceFailure?: (reason: string | undefined, details?: SourceFailureDetails) => void,
    forceRefresh: boolean = false, current?: () => boolean, interactive: boolean = true): Promise<boolean> {
    if (!forceRefresh && !this.chapterNeedsReaderSourcePages(comic, chapterId)) {
      return true
    }
    try {
      const hydrator = new SourceChapterPageHydrator(
        this.libraryStore,
        this.sourceRegistry,
        this.ensureLibraryPersistenceService(),
        () => {
          this.refreshLibrarySnapshot()
        },
      )
      const result = await this.readReaderPagesWithVerification<SourceChapterPageHydrationResult>(comic.sourceRuntimeId,
        (guard?: string): Promise<SourceChapterPageHydrationResult> =>
          hydrator.ensureChapterPages(comic.id, comic.sourceRuntimeId, chapterId as string, forceRefresh, guard), current, interactive)
      if (!result.hydrated) {
        onSourceFailure?.(result.sourceFailureReason, result.sourceFailure)
        this.logReaderSourcePagesUnavailable(result.reasonCode)
        return false
      }
      return true
    } catch (_error) {
      this.logReaderSourcePagesUnavailable('source_pages_lookup')
      return false
    }
  }

  // The page plan can be the first server response after an import, or
  // contain a newer page than the detail screen. Apply it only to this
  // validated session. An unacknowledged phone page has priority.
  private prepareSuwayomiResume(config: ReaderSessionConfig, comic: Comic, chapter?: SuwayomiChapter): void {
    if (!chapter || !comic.remoteServerId || !this.persistentReaderSessionStore) return
    const local = this.readerSessionStore.chapterReadingState(comic.id, config.chapterId)
    const position = mergeSuwayomiChapter(comic.id, config.chapterId, chapter, local)?.position
    if (!position || (local?.position && position.updatedAt <= local.position.updatedAt)) return
    try {
      const edits = this.persistentReaderSessionStore.pendingSuwayomi(comic.remoteServerId, comic.id)
      if (!edits.some((edit): boolean => edit.chapterId === config.chapterId && edit.page !== undefined)) {
        config.suwayomiResume = position
      }
    } catch (_error) {
      // If the journal is temporarily unavailable, preserve the phone's
      // last known position and still allow reading the validated pages.
    }
  }

  // A shelf chapter can advertise its page count before get_pages succeeds.
  // Match the adapter's catalog contract so metadata alone cannot hide a source error.
  private hasReaderPagePlan(config: ReaderSessionConfig): boolean {
    return config.totalPages > 0 && config.pageUris.length === config.totalPages
  }

  // History and an already open Reader can lose the extension after the
  // detail was shown. Resolve the work on this session, never from the
  // network error text. Prefetch and background downloads never call here.
  private async installReaderSource(work: string, chapter: string, active: () => boolean,
    enteringManager?: () => void): Promise<boolean> {
    const identity = suwayomiDownloadIdentity(work, chapter)
    if (!identity) return false
    const client = RemoteServerStore.currentSuwayomiSession(identity.serverId)
    const epoch = this.readerOpenEpoch
    const current = (): boolean => epoch === this.readerOpenEpoch && active() && this.appForegroundState.active &&
      this.isReaderRouteVisible() &&
      RemoteServerStore.currentSuwayomiSession(identity.serverId) === client
    if (!client || !current()) return false
    try {
      const manga = await client.manga(identity.mangaId)
      if (!current()) return false
      if (manga.source && manga.source.id === manga.sourceId) return true
      const source = unavailableSuwayomiSource(manga)
      const repair = source ? new SuwayomiSourceInstall(client, identity.mangaId, source) : undefined
      const result = repair ? await requestSuwayomiInstall(this.getUIContext(), repair, current,
        (stage): void => { if (stage === 'installing') this.showToast(AppStrings.get('source_pkg_installing')) }) : 'manage'
      if (!current()) return false
      if (result !== 'manage') return result === 'ready'
      // The normal manager may be needed for an ambiguous catalogue.
      // A return by itself is not proof that the work has been repaired.
      if (this.readerManagerReturn) return false
      const returned = await new Promise<boolean>((resolve: (value: boolean) => void): void => {
        enteringManager?.()
        this.readerManagerReturn = resolve
        try {
          this.pushSuwayomi({ screen: 'extensions', title: AppStrings.get('suwayomi_extensions'),
            available: true, expectedServerId: identity.serverId })
        } catch (error) {
          this.readerManagerReturn = undefined
          throw error as Error
        }
      })
      return returned && current() && !!repair && await repair.sourceState() === 'ready' && current()
    } catch (error) {
      if (current()) this.showToast(privateLibraryFailureMessage(error as Error, 'Suwayomi'))
      return false
    }
  }

  private async prepareReaderSession(
    comicId: ComicId,
    chapterId: string | undefined,
    openEpoch: number,
    offline: Promise<OfflineDownloadManifestValidation | undefined>,
    checkOffline: boolean,
  ): Promise<void> {
    let originalComic = this.readerComicForOpen(comicId)
    if (originalComic === undefined) {
      if (openEpoch === this.readerOpenEpoch) {
        this.readerSessionLoading = false
      }
      return
    }
    if (this.readerPageRequestCurrent(openEpoch) && originalComic.sourceKind === ComicSourceKind.LOCAL_ARCHIVE) {
      this.readerEntryStage = 'local'
    }
    if (!isLinkedArchive(originalComic)) {
      await this.upgradeLegacyEpubOrder(originalComic, openEpoch)
      await this.upgradeLegacyZipOrder(originalComic, openEpoch)
    }
    if (!this.readerPageRequestCurrent(openEpoch)) return
    originalComic = this.readerComicForOpen(comicId) ?? originalComic
    if (originalComic.sourceKind === ComicSourceKind.LOCAL_FOLDER) {
      const rootUri = localLibraryFolderRootUriFromComic(originalComic)
      if (rootUri !== undefined) {
        this.readerEntryStage = 'local'
        const access = await activateLocalLibraryFolderAccess(rootUri)
        console.info('[LocalFolderAccess] step=reader_activate status=' + access.status)
      }
    }
    if (!this.readerPageRequestCurrent(openEpoch)) return
    if (checkOffline) this.readerEntryStage = 'offline'
    const validation = await offline
    if (openEpoch !== this.readerOpenEpoch || !this.readerOpen || this.readerClosing) return
    const offlineReaderPagesReady = validation?.status === OfflineDownloadedChapterStatus.DOWNLOADED ||
      validation?.status === OfflineDownloadedChapterStatus.PARTIAL
    let sourcePagesReady = true
    let sourceFailureReason: string | undefined = undefined
    let sourceFailure: SourceFailureDetails | undefined = undefined
    let planChapter: SuwayomiChapter | undefined = undefined
    let suwayomiFailure: PrivateLibraryRequestError | undefined = undefined
    let remotePages: Page[] | undefined = undefined
    if (!offlineReaderPagesReady && originalComic.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE) {
      this.readerEntryStage = 'source'
      const key = chapterId || createReaderSessionConfigFromComic(originalComic).chapterId
      for (let attempt = 0; attempt < 2; attempt++) {
        try {
          remotePages = await resolveSuwayomiPages(this.getUIContext().getHostContext() as common.UIAbilityContext,
            originalComic, key, (chapter: SuwayomiChapter): void => { planChapter = chapter })
          break
        } catch (error) {
          if (error instanceof PrivateLibraryRequestError && error.kind === 'source_missing' && attempt === 0 &&
            await this.installReaderSource(comicId, key, (): boolean => this.readerPageRequestCurrent(openEpoch))) continue
          if (error instanceof PrivateLibraryRequestError) suwayomiFailure = error
          sourcePagesReady = false
          break
        }
      }
    } else if (!offlineReaderPagesReady && this.chapterNeedsReaderSourcePages(originalComic, chapterId)) {
      this.readerEntryStage = 'source'
      sourcePagesReady = await this.ensureReaderSourceChapterPages(originalComic, chapterId,
        (reason: string | undefined, details?: SourceFailureDetails): void => { sourceFailureReason = reason; sourceFailure = details },
        false, (): boolean => this.readerPageRequestCurrent(openEpoch))
    }
    const comic = this.readerComicForOpen(comicId) ?? originalComic
    if (openEpoch !== this.readerOpenEpoch || !this.readerOpen || this.readerClosing) {
      return
    }
    this.readerEntryStage = 'chapter'
    let nextSessionConfig = createKomaReaderLabOfflineConfig(createReaderSessionConfigFromComic(comic, chapterId, remotePages), validation)
    this.prepareSuwayomiResume(nextSessionConfig, originalComic, planChapter)
    if (!sourcePagesReady && !this.hasReaderPagePlan(nextSessionConfig)) {
      nextSessionConfig = this.createSourceUnavailableReaderSessionConfig(comic, chapterId, nextSessionConfig, sourceFailureReason, sourceFailure)
      nextSessionConfig.suwayomiFailure = suwayomiFailure
    }
    this.readerSessionConfig = nextSessionConfig
    this.readerPageIndex = this.openPageIndexForSession(nextSessionConfig, this.readerOpenIntent, true)
    // This can also be a network failure immediately after installation.
    // Only consume the original intent once we have the real server pages.
    if (originalComic.sourceKind !== ComicSourceKind.SUWAYOMI_REMOTE ||
      !nextSessionConfig.pageUris.includes('source-placeholder://chapter')) this.readerOpenIntent = 'resume'
    this.readerSessionLoading = false
  }

  /** A legacy EPUB is changed only when every saved position maps to the same
   * image in the corrected spine. Pin old page IDs before publishing the new
   * list so an interrupted write cannot move the reader to another image. */
  private async upgradeLegacyEpubOrder(comic: Comic, openEpoch: number): Promise<void> {
    if (!this.readerSessionPersistenceReady || comic.sourceKind !== ComicSourceKind.LOCAL_ARCHIVE ||
      !/\.epub$/i.test(comic.sourcePath) || comic.localImportOrigin?.epubOrderRevision === 1 ||
      comic.chapters.length !== 1 || this.activeReaderComicSnapshot?.id === comic.id) return
    const root = comicArchiveExtractionRoot(comic.chapters[0].pages[0]?.uri ?? '')
    if (root === undefined) return
    try {
      const paths = await readOrderedEpubImages(root)
      await BackupRestoreActivity.runWrite(async (): Promise<void> => {
        if (openEpoch !== this.readerOpenEpoch || !this.readerOpen || this.readerClosing) return
        const current = this.libraryStore.getComic(comic.id)
        if (current === undefined || current.sourcePath !== comic.sourcePath || current.chapters.length !== 1 ||
          current.chapters[0].id !== comic.chapters[0].id || current.localImportOrigin?.epubOrderRevision === 1) return
        const chapterId = current.chapters[0].id
        const positions = this.localArchivePositions(current.id, chapterId)
        const plan = planLegacyEpubOrder(current, root, paths, positions)
        if (plan === undefined || !this.readerSessionStore.reconcileLocalArchivePositions(
          current.id, chapterId, plan.anchoredPageIds, false)) return
        const persistence = this.ensureLibraryPersistenceService()
        if (persistence === undefined) return
        upsertComicAndPersistLibraryStore(this.libraryStore, persistence, plan.comic)
        this.readerSessionStore.reconcileLocalArchivePositions(current.id, chapterId,
          plan.comic.chapters[0].pages.map((page: Page): string => page.id), true)
        this.refreshLibrarySnapshot()
      })
    } catch (_error) {
      DiagnosticLogger.warn('local_import', 'epub_order_upgrade', '[LocalImport] epub_order_upgrade_failed')
    }
  }

  private localArchivePositions(comicId: ComicId, chapterId: string): ReadingProgress[] {
    const positions: ReadingProgress[] = []
    const recent = this.readerSessionStore.getProgress(comicId)
    if (recent !== undefined && recent.chapterId === chapterId) positions.push(recent)
    const chapter = this.readerSessionStore.getChapterProgress(comicId, chapterId)
    if (chapter !== undefined) positions.push(chapter)
    return positions
  }

  /** Upgrade the saved list in place before the reader asks for its initial
   * page. Anchor progress before writing the catalog so an interrupted write
   * always resumes the same image, regardless of which list was committed. */
  private async upgradeLegacyZipOrder(comic: Comic, openEpoch: number): Promise<void> {
    if (!this.readerSessionPersistenceReady || !isPersistedLocalZip(comic)) return
    const chapters = comic.chapters
    const active = (): boolean => this.readerPageRequestCurrent(openEpoch) && this.readerSessionPersistenceReady &&
      this.activeReaderComicSnapshot?.id !== comic.id && this.continuationTargetPage?.comicId !== comic.id &&
      comic.chapters === chapters
    try {
      const repairs = await prepareLocalZipRepairs(chapters, active)
      if (!repairs.length || !active()) return
      await BackupRestoreActivity.runWrite(async (): Promise<void> => {
        if (!active()) return
        const current = this.libraryStore.getComic(comic.id)
        if (current === undefined || current.sourcePath !== comic.sourcePath || !isPersistedLocalZip(current) ||
          !repairs.every((repair: LocalZipRepair): boolean => matchesLocalZipRepair(current.chapters, repair))) return
        const persistence = this.ensureLibraryPersistenceService()
        if (persistence === undefined) return
        const repaired = copyComicShell(current, 'shallow')
        for (const repair of repairs) {
          const chapter = repair.chapter
          const oldPageIds = repair.ids
          const anchors = this.localArchivePositions(current.id, chapter.id).map((position: ReadingProgress): string =>
            oldPageIds[readingProgressPageIndex(position, oldPageIds.length, oldPageIds)])
          if (!this.readerSessionStore.reconcileLocalArchivePositions(current.id, chapter.id, anchors, false)) return
          const nextChapter = copyChapter(chapter)
          nextChapter.pages = repair.ordered
          repaired.chapters[repair.index] = nextChapter
        }
        upsertComicAndPersistLibraryStore(this.libraryStore, persistence, repaired)
        for (const repair of repairs) {
          this.readerSessionStore.reconcileLocalArchivePositions(current.id, repair.chapter.id, repair.orderedIds, true)
        }
        this.refreshLibrarySnapshot()
      })
    } catch (_error) {
      DiagnosticLogger.warn('local_import', 'zip_page_order_upgrade', '[LocalImport] zip_page_order_upgrade_failed')
    }
  }

  private createSourceReaderSessionConfig(
    request: SourceReaderSessionRequest,
    pages: Page[],
  ): ReaderSessionConfig {
    const catalog = publishedSourceReaderCatalog(request, sourceChapterOrderFor(request.sourceId),
      chapterReadingPolicyFor(request.comicId), pages.length === 0)
    return {
      comicId: request.comicId,
      chapterId: request.chapterId,
      chapterIds: catalog.chapterIds.slice(),
      chapterTitles: catalog.chapterTitles.slice(),
      continuationChapterIds: catalog.continuationChapterIds?.slice(),
      sourceChapterChronologyPending: catalog.pending,
      title: request.title,
      chapterTitle: catalog.chapterTitle,
      readingFormat: request.readingFormat,
      totalPages: pages.length,
      pageUris: pages.map((page: Page): string => page.uri),
      pageIds: pages.map((page: Page): string => page.id),
      pageWidths: pages.map((page: Page): number | undefined => page.width),
      pageHeights: pages.map((page: Page): number | undefined => page.height),
      pageTextPages: pages.map((page: Page) => page.sourceText),
      pageTextRequests: pages.map((page: Page) => page.sourceTextRequest),
      pageTextOverlays: pages.map((page: Page) => page.sourceTextOverlay),
      sourceRuntimeId: request.sourceId,
      sourceMangaUrl: request.mangaUrl,
    }
  }

  private createUnavailableSourceReaderSessionConfig(request: SourceReaderSessionRequest,
    sourceFailureReason?: string, sourceFailure?: SourceFailureDetails): ReaderSessionConfig {
    const config = this.createSourceReaderSessionConfig(request, [])
    config.totalPages = 1
    config.pageUris = ['source-placeholder://chapter']
    config.pageIds = [`${request.chapterId}:source-unavailable`]
    config.pageWidths = [undefined]
    config.pageHeights = [undefined]
    config.sourceFailureReason = sourceFailureReason
    config.sourceFailure = sourceFailure
    return config
  }

  private async prepareSourceReaderSession(
    request: SourceReaderSessionRequest,
    openEpoch: number,
    offline: Promise<OfflineDownloadManifestValidation | undefined>,
  ): Promise<void> {
    if (!this.readerPageRequestCurrent(openEpoch)) return
    this.readerEntryStage = 'offline'
    const validation = await offline
    if (!this.readerPageRequestCurrent(openEpoch)) return
    const local = validation?.status === OfflineDownloadedChapterStatus.DOWNLOADED
      ? createKomaReaderLabOfflineConfig(this.createSourceReaderSessionConfig(request, []), validation) : undefined
    // History already identifies the exact chapter. The adapter fills in the
    // manual catalog and verified continuation in the background.
    // Do not share the library hydrator's result here. Source hosts may issue
    // short-lived descriptors; transient online opens resolve pages afresh.
    const pagePlanStartedAt = Date.now()
    if (local === undefined) this.readerEntryStage = 'source'
    const resolution = local !== undefined ? undefined :
      await this.readReaderPagesWithVerification<SourceChapterPagesResolveResult>(request.sourceId,
      (guard?: string): Promise<SourceChapterPagesResolveResult> => resolveSourceChapterPages(this.sourceRegistry, {
      comicId: request.comicId,
      sourceId: request.sourceId,
      mangaId: request.mangaId,
      mangaUrl: request.mangaUrl,
      chapterId: request.chapterId,
      operationGuardId: guard,
    }), (): boolean => this.readerPageRequestCurrent(openEpoch))
    const activeRequest = this.activeSourceReaderRequest
    if (openEpoch !== this.readerOpenEpoch ||
      !this.readerOpen ||
      this.readerClosing ||
      activeRequest === undefined ||
      activeRequest.comicId !== request.comicId ||
      activeRequest.chapterId !== request.chapterId) {
      return
    }
    this.readerEntryStage = 'chapter'
    DiagnosticLogger.info('reader', 'source_entry_page_plan',
      `elapsedMs=${Date.now() - pagePlanStartedAt} ready=${local !== undefined || (resolution?.pages.length ?? 0) > 0} offline=${local !== undefined}`)
    this.activeSourceReaderRequest = request
    if (resolution !== undefined && resolution.pages.length === 0) {
      this.logReaderSourcePagesUnavailable(resolution.reasonCode)
      const unavailableConfig = this.createUnavailableSourceReaderSessionConfig(request, resolution.sourceFailureReason, resolution.sourceFailure)
      this.readerSessionConfig = unavailableConfig
      // An unavailable placeholder has no real pages: an 'end' intent must not
      // be consumed as a successful landing (openPageIndex returns 0 there).
      const saved = this.readerOpenIntent === 'resume' &&
        appDeviceSync.receivedReading(request.comicId, request.chapterId) ?
        this.readerSessionStore.getChapterProgress(request.comicId, request.chapterId) : undefined
      // The shared reader retries with its initial index after local login.
      // Do not clamp a synced resume position against the failure placeholder.
      this.readerPageIndex = this.hasContinuationPage(unavailableConfig)
        ? this.openPageIndexForSession(unavailableConfig, this.readerOpenIntent, false)
        : saved?.pageIndex ?? this.readerSessionStore.openPageIndex(unavailableConfig, this.readerOpenIntent)
      this.readerSessionLoading = false
      return
    }
    const nextSessionConfig = local ?? this.createSourceReaderSessionConfig(request, resolution?.pages ?? [])
    const hasContinuationOverride = this.hasContinuationPage(nextSessionConfig)
    if (!hasContinuationOverride && !this.privateContinuationSession(request.comicId) && this.readerOpenIntent !== 'start' &&
      !appDeviceSync.validateReadingPages(request.comicId, request.chapterId, nextSessionConfig.totalPages)) {
      if (openEpoch !== this.readerOpenEpoch || !this.readerOpen || this.readerClosing) return
      this.readerSessionConfig = this.createUnavailableSourceReaderSessionConfig(request, 'sync_saved_position_changed')
      this.readerSessionLoading = false
      this.showSyncedChapterChanged(request)
      return
    }
    if (openEpoch !== this.readerOpenEpoch || !this.readerOpen || this.readerClosing) return
    this.readerSessionConfig = nextSessionConfig
    this.readerPageIndex = this.openPageIndexForSession(nextSessionConfig, this.readerOpenIntent, true)
    // Terminal publication for the transient source session.
    this.readerOpenIntent = 'resume'
    // Persist only stable identity/title/cover/current-chapter metadata. Page
    // descriptors intentionally stay in the route-local Reader config.
    this.saveSourceReaderHistory(request)
    this.readerSessionLoading = false
  }

  private rememberSharedChapterCatalog(request: SourceReaderSessionRequest): void {
    const comic = this.libraryStore.getComic(request.comicId)
    if (request.chaptersResolved !== true || request.chapters === undefined || comic === undefined ||
      comic.sourceRuntimeId !== request.sourceId || comic.remoteResourceId !== request.mangaId) return
    const next = copyComicShell(comic)
    if (!setCompleteSourceChapterCatalog(next, request.chapters.map((item: ReaderChapterDescriptor): string => item.id), Date.now())) return
    const persistence = this.ensureLibraryPersistenceService()
    if (persistence === undefined) return
    upsertComicAndPersistLibraryStore(this.libraryStore, persistence, next, false)
    this.refreshLibrarySnapshot()
  }

  private showSyncedChapterChanged(request: SourceReaderSessionRequest): void {
    this.getUIContext().showAlertDialog(komaAlertOptions({ title: AppStrings.get('device_sync_changed_chapter'),
      message: AppStrings.get('device_sync_saved_location'),
      primaryButton: { value: AppStrings.get('common_cancel'), action: (): void => { this.closeReader() } },
      secondaryButton: { value: AppStrings.get('device_sync_start_chapter'), action: (): void => {
        void this.openSourceReader(request, 'start', undefined, undefined, undefined, 'snapshot', this.readerShelfScope)
      } },
    }))
  }

  private readerLabInitialConfig(work: string, unit: string): ReaderSessionConfig | null {
    if (this.readerSessionConfig.comicId === work && this.readerSessionConfig.chapterId === unit &&
      this.readerSessionConfig.totalPages > 0 && this.readerSessionConfig.pageUris.length > 0) {
      return cloneReaderSessionConfig(this.readerSessionConfig)
    }
    const comic = this.readerComicForOpen(work)
    if (comic === undefined || isLinkedArchive(comic)) return null
    const config = createReaderSessionConfigFromComic(comic, unit)
    return config.chapterId === unit && this.hasReaderPagePlan(config) ? config : null
  }

  /** @throws 目录页表加载或校验失败时拒绝切章，让当前章节保持可读。 */
  private async prepareReaderLabCatalog(target: ReaderUnitKey,
    cancellation: ReaderCancellation, forceRefresh: boolean = false, interactive: boolean = true): Promise<ReaderSessionConfig | null> {
    if (target.scope !== 'koma-local') return null
    const openEpoch = this.readerOpenEpoch
    // Bind adjacent requests to their originating chapter. Only an explicit
    // chapter action may present recovery while the current chapter is visible.
    const originChapter = this.readerSessionConfig.chapterId
    const current = this.readerSessionConfig.comicId === target.work
      ? (): boolean => !cancellation.isCancelled() && this.readerPageRequestCurrent(openEpoch) &&
        this.readerSessionConfig.comicId === target.work && this.readerSessionConfig.chapterId === originChapter : undefined
    const sourceRequest = this.activeSourceReaderRequest
    if (sourceRequest !== undefined && sourceRequest.comicId === target.work) {
      const nextRequest = sourceReaderSessionRequestForChapter(sourceRequest, target.unit, 'published')
      if (nextRequest === undefined) return null
      if (!forceRefresh && sourceRequest.chapterId === target.unit &&
        this.readerSessionConfig.comicId === target.work && this.readerSessionConfig.chapterId === target.unit &&
        this.readerSessionConfig.totalPages > 0 &&
        this.readerSessionConfig.pageUris.length === this.readerSessionConfig.totalPages &&
        !this.readerSessionConfig.pageUris.includes('source-placeholder://chapter')) {
        // The normal source open already resolved this exact current chapter.
        // Reuse that immutable route snapshot instead of issuing a second
        // provider request before the shared surface can display it.
        return cloneReaderSessionConfig(this.readerSessionConfig)
      }
      const validation = await this.readOfflineReaderChapter(target.work, target.unit)
      cancellation.check()
      if (validation?.status === OfflineDownloadedChapterStatus.DOWNLOADED) {
        return createKomaReaderLabOfflineConfig(this.createSourceReaderSessionConfig(nextRequest, []), validation)
      }
      const resolution = await this.readReaderPagesWithVerification<SourceChapterPagesResolveResult>(nextRequest.sourceId,
        (guard?: string): Promise<SourceChapterPagesResolveResult> => resolveSourceChapterPages(this.sourceRegistry, {
        comicId: nextRequest.comicId,
        sourceId: nextRequest.sourceId,
        mangaId: nextRequest.mangaId,
        mangaUrl: nextRequest.mangaUrl,
        chapterId: nextRequest.chapterId,
        operationGuardId: guard,
      }), current, interactive)
      cancellation.check()
      // A chapter handoff is prepared beside the still-readable shared session.
      // Do not turn a provider failure into a committed placeholder unit: reject
      // the handoff so the current chapter stays visible and can be retried.
      if (resolution.pages.length === 0) throw KomaReaderFailure.sourceError(resolution.sourceFailureReason, resolution.sourceFailure)
      if (!this.hasContinuationPage(this.readerSessionConfig) && !this.privateContinuationSession(target.work) &&
        this.readerOpenIntent === 'resume' && this.readerSessionConfig.chapterId === target.unit &&
        this.readerSessionConfig.pageUris.includes('source-placeholder://chapter') &&
        !appDeviceSync.validateReadingPages(target.work, target.unit, resolution.pages.length)) {
        this.showSyncedChapterChanged(nextRequest)
        throw new Error('sync_saved_position_changed')
      }
      return this.createSourceReaderSessionConfig(nextRequest, resolution.pages)
    }
    let original = this.readerComicForOpen(target.work)
    if (original === undefined) return null
    // Keep local-folder permission activation in the adapter's established path.
    if (original.sourceKind === ComicSourceKind.LOCAL_FOLDER || isLinkedArchive(original)) return null
    if (original.sourceKind === ComicSourceKind.LOCAL_ARCHIVE) return createReaderSessionConfigFromComic(original, target.unit)
    const validation = await this.readOfflineReaderChapter(target.work, target.unit)
    cancellation.check()
    if (validation?.status === OfflineDownloadedChapterStatus.DOWNLOADED) {
      return createKomaReaderLabOfflineConfig(createReaderSessionConfigFromComic(original, target.unit), validation)
    }
    if (original.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE) {
      let chapter: SuwayomiChapter | undefined = undefined
      const pages = validation?.status === OfflineDownloadedChapterStatus.PARTIAL ? undefined :
        await resolveSuwayomiPages(this.getUIContext().getHostContext() as common.UIAbilityContext, original, target.unit,
          (remote: SuwayomiChapter): void => { chapter = remote })
      cancellation.check()
      const session = createKomaReaderLabOfflineConfig(createReaderSessionConfigFromComic(original, target.unit, pages), validation)
      this.prepareSuwayomiResume(session, original, chapter)
      return session
    }
    if (original.sourceRuntimeId !== undefined &&
      !original.chapters.some((chapter: Chapter): boolean => chapter.id === target.unit)) {
      await this.readReaderPagesWithVerification<boolean>(original.sourceRuntimeId,
        (guard?: string): Promise<boolean> => new SourceChapterPageHydrator(this.libraryStore, this.sourceRegistry,
          this.ensureLibraryPersistenceService()).ensureChapterDescriptor(target.work, target.unit,
            (): boolean => !cancellation.isCancelled() && this.readerPageRequestCurrent(openEpoch), guard), current, interactive)
      cancellation.check()
      original = this.readerComicForOpen(target.work) ?? original
    }
    let sourceFailureReason: string | undefined = undefined
    let sourceFailure: SourceFailureDetails | undefined = undefined
    if (validation?.status !== OfflineDownloadedChapterStatus.PARTIAL) {
      const hydrated = await this.ensureReaderSourceChapterPages(original, target.unit,
        (reason: string | undefined, details?: SourceFailureDetails): void => { sourceFailureReason = reason; sourceFailure = details },
        forceRefresh, current, interactive)
      // A failed explicit refresh must not silently reuse the same stale page plan.
      if (forceRefresh && !hydrated) throw KomaReaderFailure.sourceError(sourceFailureReason, sourceFailure)
    }
    cancellation.check()
    const comic = this.readerComicForOpen(target.work) ?? original
    cancellation.check()
    const config = createKomaReaderLabOfflineConfig(createReaderSessionConfigFromComic(comic, target.unit), validation)
    if (this.hasReaderPagePlan(config)) return config
    if (this.chapterNeedsReaderSourcePages(comic, target.unit)) {
      throw KomaReaderFailure.sourceError(sourceFailureReason, sourceFailure)
    }
    return null
  }

  /** Legacy libraries acquire source ordinals in the background, never by
   * reversing their possibly merged stored array or delaying the cached page. */
  private async prepareReaderLabSequence(target: ReaderUnitKey,
    cancellation: ReaderCancellation): Promise<KomaReaderChapterCatalogUpdate | undefined> {
    const epoch = this.readerOpenEpoch
    const isCurrent = (): boolean => !cancellation.isCancelled() && epoch === this.readerOpenEpoch &&
      this.readerOpen && !this.readerClosing
    const source = this.activeSourceReaderRequest
    if (source !== undefined && source.comicId === target.work) {
      const lookup = this.sourceRegistry.lookup(source.sourceId)
      if (!lookup.ok || lookup.entry === undefined || !sourceRuntimeEntryEnabled(lookup.entry)) return undefined
      const settingsRevision = appSourceSettingsStore.revisionForSource(source.sourceId)
      const sourceCurrent = (): boolean => isCurrent() && this.sourceRegistry.lookup(source.sourceId).entry === lookup.entry
      const catalog = await this.readReaderPagesWithVerification<SourceChapterListResult>(source.sourceId,
        async (guard?: string): Promise<SourceChapterListResult> => {
          const confirmCatalogHealth = beginSourceHealthObservation(source.sourceId, 'catalog')
          const result = await resolveSourceChapterList(lookup.entry!, source.mangaId,
            source.mangaUrl, sourceCurrent, undefined, guard)
          if (result.resolved && result.chapters.length > 0 && sourceCurrent()) confirmCatalogHealth?.()
          return result
        }, sourceCurrent)
      cancellation.check()
      if (!catalog.resolved || !sourceCurrent() ||
        !catalog.chapters.some((chapter: ReaderChapterDescriptor): boolean => chapter.id === target.unit)) return undefined
      const active = this.activeSourceReaderRequest
      if (active === undefined || active.comicId !== source.comicId || active.sourceId !== source.sourceId ||
        active.mangaId !== source.mangaId) return undefined
      const updated = cloneSourceReaderSessionRequest(active, 'published')
      updated.chapters = catalog.chapters.map((chapter: ReaderChapterDescriptor): ReaderChapterDescriptor =>
        cloneReaderChapterDescriptor(chapter))
      updated.chapterIds = catalog.chapters.map((chapter: ReaderChapterDescriptor): string => chapter.id)
      updated.chapterTitles = catalog.chapters.map((chapter: ReaderChapterDescriptor): string => chapter.title)
      updated.chaptersResolved = true
      this.activeSourceReaderRequest = updated
      this.rememberSharedChapterCatalog(updated)
      sourceMangaDetailSnapshotCache.rememberVerifiedReaderCatalog(lookup.entry, source.mangaId, source.mangaUrl,
        settingsRevision, catalog.chapters, catalog.excludedChapterIds)
      const readingChapters = chapterReadingChaptersFor(target.work, catalog.chapters, target.unit)
      const sourceOrder = sourceChapterOrderFor(source.sourceId)
      const chapterOrder = chapterOrderLocalStore.resolve({
        sourceId: source.sourceId, workId: target.work, chapters: catalog.chapters, sourceOrder: sourceOrder, scope: 'complete',
      })
      const navigation = readerChapterNavigation(readingChapters, target.unit, sourceOrder,
        chapterReadingSortFor(target.work), chapterOrder)
      return {
        continuation: navigation.continuationChapterIds,
        chapterIds: navigation.chapterIds,
        chapterTitles: navigation.picker.map((chapter: ReaderChapterDescriptor): string => chapter.title),
      }
    }
    const sourceId = this.readerComicForOpen(target.work)?.sourceRuntimeId
    const continuation = await this.readReaderPagesWithVerification<string[] | undefined>(sourceId,
      (guard?: string): Promise<string[] | undefined> => new SourceChapterPageHydrator(this.libraryStore, this.sourceRegistry,
        this.ensureLibraryPersistenceService()).resolveChapterSequence(target.work, target.unit, isCurrent, guard,
        sourceId === undefined ? undefined : beginSourceHealthObservation(sourceId, 'catalog')), isCurrent)
    if (continuation === undefined) return undefined
    const comic = this.readerComicForOpen(target.work)
    if (comic === undefined) return { continuation }
    const order = chapterOrderLocalStore.resolveComic(comic, sourceChapterOrderFor(sourceId))
    const updated = createReaderSessionConfigFromComic(comic, target.unit, undefined, true, order)
    return { continuation: order === undefined ? continuation : (updated.continuationChapterIds ?? continuation),
      chapterIds: updated.chapterIds, chapterTitles: updated.chapterTitles }
  }

  private createReaderLabCatalogHost(production: boolean = false): KomaReaderCatalogHost {
    // The root already attempted this shelf chapter before publishing the
    // shared entry. Consume that terminal failure once for shelf and transient
    // source opens; only an explicit catalog retry asks the provider again.
    const initialConfig = this.readerSessionConfig
    let initialFailurePending = initialConfig.totalPages === 1 && initialConfig.pageUris.length === 1 &&
      initialConfig.pageUris[0] === 'source-placeholder://chapter'
    const initialWork = initialConfig.comicId
    const initialUnit = initialConfig.chapterId
    const openEpoch = this.readerOpenEpoch
    let initialProductionPending = production
    return new KomaReaderCatalogHost(
      (work: string, unit: string): ReaderSessionConfig | null => this.readerLabInitialConfig(work, unit),
      async (target: ReaderUnitKey, cancellation: ReaderCancellation, forceRefresh: boolean,
        interactive: boolean): Promise<ReaderSessionConfig | null> => {
        if (forceRefresh) return this.prepareReaderLabCatalog(target, cancellation, true, interactive)
        if (initialProductionPending && target.work === initialWork && target.unit === initialUnit) {
          initialProductionPending = false
          await this.readerPreparation
          cancellation.check()
          if (openEpoch !== this.readerOpenEpoch || !this.readerOpen) throw new Error('closed_koma_reader')
          const prepared = this.readerSessionConfig
          initialFailurePending = false
          if (prepared.pageUris.includes('source-placeholder://chapter')) {
            throw prepared.suwayomiFailure ?? KomaReaderFailure.sourceError(prepared.sourceFailureReason, prepared.sourceFailure)
          }
          const ready = this.readerLabInitialConfig(target.work, target.unit)
          if (ready !== null) return ready
        }
        const consumeInitialFailure = initialFailurePending &&
          target.work === initialWork && target.unit === initialUnit
        initialFailurePending = false
        if (consumeInitialFailure) throw initialConfig.suwayomiFailure ?? KomaReaderFailure.sourceError(initialConfig.sourceFailureReason, initialConfig.sourceFailure)
        return this.prepareReaderLabCatalog(target, cancellation, false, interactive)
      },
      (target: ReaderUnitKey, config: ReaderSessionConfig): void => this.commitReaderLabCatalog(target, config),
      (target: ReaderUnitKey, cancellation: ReaderCancellation): Promise<KomaReaderChapterCatalogUpdate | undefined> =>
        this.prepareReaderLabSequence(target, cancellation),
      (work: string): Comic | undefined => this.readerComicForOpen(work),
    )
  }

  private commitReaderLabCatalog(target: ReaderUnitKey, config: ReaderSessionConfig): void {
    if (target.scope !== 'koma-local' || config.comicId !== target.work || config.chapterId !== target.unit ||
      config.totalPages < 1 || config.pageUris.length !== config.totalPages) return
    // The catalog host has already detached this snapshot from the adapter.
    this.readerSessionConfig = config
    if (this.continuationRuntime.continuedAway || this.privateContinuationSession(config.comicId)) return
    const sourceRequest = this.activeSourceReaderRequest
    if (sourceRequest === undefined || sourceRequest.comicId !== target.work) {
      this.beginShelfReadingSync(this.readerComicForOpen(target.work), target.unit)
      return
    }
    const committedRequest = sourceReaderSessionRequestForChapter(sourceRequest, target.unit, 'published')
    if (committedRequest === undefined) return
    if (sourceRequest.chapterId === committedRequest.chapterId &&
      this.readerSessionStore.getSourceHistory(target.work)?.chapterId === target.unit) return
    this.activeSourceReaderRequest = committedRequest
    if (!this.incognito.isEnabledForSource(committedRequest.sourceId)) appDeviceSync.beginReadingChapter(committedRequest)
    // The first displayed page queues its position immediately after this
    // callback. Keep chapter history in that batch, outside the scroll callback.
    this.saveSourceReaderHistory(committedRequest, false)
  }

  private saveSourceReaderHistory(request: SourceReaderSessionRequest, flush: boolean = true): void {
    // A private source doesn't publish activity even into the global incognito
    // history overlay. Existing recorded history remains available for resume.
    if (this.incognito.isSourceEnabled(request.sourceId) || this.privateContinuationSession(request.comicId)) return
    this.readerSessionStore.saveSourceHistory(sourceReadHistoryEntryFromRequest(request))
    if (flush) this.readerSessionStore.flush()
  }

  private readerNeedsAsyncPreparation(comic: Comic, chapterId: string | undefined): boolean {
    if (this.chapterNeedsReaderSourcePages(comic, chapterId)) {
      return true
    }
    return comic.sourceKind === ComicSourceKind.LOCAL_FOLDER || isLinkedArchive(comic) ||
      comic.sourceKind === ComicSourceKind.KOMGA_REMOTE ||
      comic.sourceKind === ComicSourceKind.KAVITA_REMOTE ||
      comic.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE ||
      comic.sourceKind === ComicSourceKind.OPDS_REMOTE ||
      comic.sourceKind === ComicSourceKind.WEBDAV_REMOTE
  }

  private beginShelfReadingSync(comic: Comic | undefined, chapter: string): void {
    // A reader request may still fail before displaying a single page.
    // Suwayomi history follows the accepted page position below.
    if (comic?.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE) return
    if (comic?.sourceRuntimeId === undefined || comic.remoteResourceId === undefined) return
    if (this.incognito.isSourceEnabled(comic.sourceRuntimeId) || this.privateContinuationSession(comic.id)) return
    appDeviceSync.beginReadingChapter({ comicId: comic.id, sourceId: comic.sourceRuntimeId,
      mangaId: comic.remoteResourceId, mangaUrl: comic.sourcePath, sourceName: comic.sourceMetadata?.sourceName,
      title: comic.title, chapterId: chapter, chapterIds: [chapter],
      chapterTitles: [comic.chapters.find((item: Chapter): boolean => item.id === chapter)?.title ?? ''] })
  }

  private async openDownloadedChapter(comicId: ComicId, chapterId: string,
    validatedDownload?: OfflineDownloadManifestValidation, entry?: ReaderEntrySurface): Promise<void> {
    if (!this.canOpenLibraryComic(comicId)) return
    const comic = this.libraryStore.getComic(comicId)
    if (comic?.chapters.some((chapter: Chapter): boolean => chapter.id === chapterId)) {
      await this.openReader(comicId, chapterId, 'resume', undefined, validatedDownload, undefined, entry)
      return
    }
    // Finished downloads own their local bytes and labels even after unfavoriting.
    // A detached Reader snapshot must never re-add the work to the bookshelf.
    const epoch = ++this.readerOpenEpoch
    const origin = this.appPathStack.getAllPathName().join('|')
    const validation = validatedDownload ?? await this.readOfflineReaderChapter(comicId, chapterId)
    if (epoch !== this.readerOpenEpoch || origin !== this.appPathStack.getAllPathName().join('|')) return
    const manifest = validation?.manifest
    if (validation === undefined || manifest === undefined || validation.status !== OfflineDownloadedChapterStatus.DOWNLOADED) {
      this.showToast(AppStrings.get('downloads_toast_entry_unavailable'))
      return
    }
    const serverWork = suwayomiDownloadedComic(comicId, [manifest])
    if (serverWork && serverWork.chapters[0].id === chapterId) {
      await this.openReader(comicId, chapterId, 'resume', serverWork, validation, undefined, entry)
      return
    }
    const title = comic?.title ?? manifest.comicTitle ?? AppStrings.get('downloads_local_section')
    const chapter: Chapter = {
      id: chapterId, comicId, title: manifest.chapterTitle ?? chapterId, index: 0,
      sourcePath: '', sortKey: '', pages: [], pageCount: manifest.pageCount,
      createdAt: manifest.updatedAt, updatedAt: manifest.updatedAt,
    }
    const snapshot: Comic = {
      id: comicId, title, sortTitle: title, sourceKind: ComicSourceKind.PRIVATE_LIBRARY,
      sourceRuntimeId: comic?.sourceRuntimeId ?? manifest.sourceId,
      sourcePath: '', preferredDirection: comic?.preferredDirection ?? ReadingDirection.RIGHT_TO_LEFT,
      chapters: [chapter], chapterCount: 1, pageCount: manifest.pageCount,
      createdAt: manifest.updatedAt, updatedAt: manifest.updatedAt, lastImportedAt: manifest.updatedAt,
    }
    await this.openReader(comicId, chapterId, 'resume', snapshot, validation, undefined, entry)
  }

  private privateContinuationSession(comicId: string): boolean {
    // Without a local private category, normal history would expose the work
    // in recent reads and on other devices. Keep this grant and activity route-local.
    return this.libraryPrivacy.privateContinuation(comicId)
  }

  private hasContinuationPage(config: ReaderSessionConfig): boolean {
    const target = this.continuationTargetPage
    return target?.comicId === config.comicId && target.chapterId === config.chapterId
  }

  private openPageIndexForSession(
    config: ReaderSessionConfig,
    intent: ReaderChapterOpenIntent,
    consume: boolean,
  ): number {
    const target = this.continuationTargetPage
    if (target !== undefined && target.comicId === config.comicId && target.chapterId === config.chapterId) {
      const totalPages = config.pageUris.includes('source-placeholder://chapter') ? 0 : config.totalPages
      const resolved = resolveContinuationPageIndex(target.pageIndex, totalPages)
      if (consume && totalPages > 0) {
        this.continuationTargetPage = undefined
      }
      return resolved
    }
    return this.readerSessionStore.openPageIndex(config, intent)
  }

  private beginReaderTracking(comicId: string, sourceId?: string): void {
    if (this.readerSessionPersistenceReady && !this.privateContinuationSession(comicId) &&
      !this.incognito.isSourceEnabled(sourceId)) this.readerTrackerCoordinator().beginReading()
  }

  private async openReader(
    comicId: ComicId,
    chapterId?: string,
    intent: ReaderChapterOpenIntent = 'resume',
    comicSnapshot?: Comic,
    validatedDownload?: OfflineDownloadManifestValidation,
    continuationPageIndex?: number,
    entry?: ReaderEntrySurface | 'catalog',
    remoteEntry?: RemoteReadHistoryEntry,
    scope?: ReaderShelfScope,
    detail?: MangaDetailRouteChromeState,
    bookmark?: PageBookmark,
  ): Promise<void> {
    if (!this.canOpenLibraryComic(comicId, detail)) return
    const openEpoch = ++this.readerOpenEpoch
    if (comicId.startsWith('mihon:')) {
      if (!await this.openMihonImportedWork(comicId)) this.showToast(AppStrings.get('mihon_import_resume_failed'))
      return
    }
    const originPaths = this.appPathStack.getAllPathName().join('|')
    const originTab = this.selectedTab
    const isCurrent = (): boolean => openEpoch === this.readerOpenEpoch &&
      originPaths === this.appPathStack.getAllPathName().join('|') && originTab === this.selectedTab &&
      this.canOpenLibraryComic(comicId, detail)
    this.continuationTargetPage = continuationPageIndex !== undefined && chapterId !== undefined
      ? { comicId, chapterId, pageIndex: continuationPageIndex } : undefined
    if (comicSnapshot !== undefined) this.activeReaderComicSnapshot = comicSnapshot
    else if (this.activeReaderComicSnapshot?.id !== comicId) this.activeReaderComicSnapshot = undefined
    let comic = this.readerComicForOpen(comicId)
    if (!comicSnapshot && comic?.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE && comic.remoteServerId) {
      // Direct opens from downloads, the shelf and history need the same
      // sequence as the detail. A validated local file wins even when the
      // queue or the server is unavailable. Never mutate the saved shelf.
      const saved = this.libraryStore.getComic(comicId) ?? comic
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      const completed = (): Set<string> | undefined =>
        this.completedServerChapters(context, comicId, validatedDownload)
      const preview = new SuwayomiWork(context, comic.remoteServerId, comicId)
      try {
        comic = preview.preview(() => saved, completed) ?? suwayomiSavedCatalogue(saved, completed)
        this.activeReaderComicSnapshot = comic
      } finally {
        preview.dispose()
      }
    }
    let targetChapterId = comic === undefined ? chapterId : this.readerChapterIdForOpen(comic, chapterId)
    if (comic?.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE && comic.remoteServerId && targetChapterId &&
      !validatedDownload && !comic.chapters.some((row: Chapter): boolean => row.id === targetChapterId)) {
      // Never let a stale phone catalogue turn the saved ID into chapter 1.
      // A locally retained download already has its own usable catalogue.
      const generation = ++this.sourceReaderOpenRequest
      const current = (): boolean => generation === this.sourceReaderOpenRequest && isCurrent() &&
        this.appForegroundState.active
      const timer = this.startHistoryResumeLoading(current)
      try {
        const retained = await this.readOfflineReaderChapter(comicId, targetChapterId)
        if (!current()) return
        const localWork = retained?.status === OfflineDownloadedChapterStatus.DOWNLOADED && retained.manifest ?
          suwayomiDownloadedComic(comicId, [retained.manifest]) : undefined
        if (localWork) validatedDownload = retained
        const updated = localWork ?? await this.readerServerCatalogue(comic.remoteServerId, comicId)
        if (!current()) return
        if (!updated?.chapters.some((row: Chapter): boolean => row.id === targetChapterId)) {
          this.showToast(AppStrings.get('suwayomi_missing_chapter'))
          return
        }
        this.activeReaderComicSnapshot = updated
        comic = updated
      } catch (error) {
        if (current()) this.showToast(privateLibraryFailureMessage(error as Error, 'Suwayomi'))
        return
      } finally {
        if (this.historyResumeLoadingTimer === timer) this.closeHistoryResumeLoading()
      }
    }
    if (continuationPageIndex !== undefined && targetChapterId !== undefined) {
      this.continuationTargetPage = { comicId, chapterId: targetChapterId, pageIndex: continuationPageIndex }
    }
    if (chapterId === undefined && comic !== undefined && comic.sourceRuntimeId !== undefined &&
      comic.remoteResourceId !== undefined && !this.incognito.isEnabledForSource(comic.sourceRuntimeId)) {
      const syncChapter = targetChapterId ?? comic.chapters[0]?.id
      if (syncChapter !== undefined) {
        const syncRequest: SourceReaderSessionRequest = { comicId: comic.id, sourceId: comic.sourceRuntimeId,
          mangaId: comic.remoteResourceId, mangaUrl: comic.sourcePath, sourceName: comic.sourceMetadata?.sourceName,
          title: comic.title, chapterId: syncChapter, chapterIds: [syncChapter],
          chapterTitles: [comic.chapters.find((item: Chapter): boolean => item.id === syncChapter)?.title ?? ''] }
        const syncCurrent = (): boolean => isCurrent() && this.appForegroundState.active
        const conflict = await appDeviceSync.waitForReadingSync(syncRequest, syncCurrent)
        if (!syncCurrent()) return
        if (conflict !== undefined) {
          this.showReadingResumeConflict(conflict, syncRequest, scope)
          return
        }
        comic = this.readerComicForOpen(comicId) ?? comic
        targetChapterId = this.readerChapterIdForOpen(comic, chapterId)
      }
    }
    const local = comic?.sourceKind === ComicSourceKind.LOCAL_ARCHIVE || comic?.sourceKind === ComicSourceKind.LOCAL_FOLDER
    const offline = validatedDownload !== undefined || local ? Promise.resolve(validatedDownload)
      : this.readOfflineReaderChapter(comicId, targetChapterId)
    if (targetChapterId !== undefined && comic?.sourceRuntimeId && appDeviceSync.receivedReading(comicId, targetChapterId)) {
      const history = this.readerSessionStore.getSourceHistoryForResume(comicId)
      const request = history === undefined || history.chapterId !== targetChapterId ? undefined :
        sourceReaderSessionRequestFromHistory(history)
      if (request !== undefined) {
        const validation = await offline
        if (!isCurrent()) return
        if (validation?.status !== OfflineDownloadedChapterStatus.DOWNLOADED &&
          validation?.status !== OfflineDownloadedChapterStatus.PARTIAL) {
          await this.openSourceReader(request, intent, offline, continuationPageIndex, entry, 'snapshot', scope, detail, bookmark)
          return
        }
      }
    }
    if (comic !== undefined && targetChapterId !== undefined &&
      comic.sourceRuntimeId !== undefined && comic.sourceRuntimeId.trim().length > 0 &&
      !comic.chapters.some((chapter: Chapter): boolean => chapter.id === targetChapterId)) {
      const validation = await offline
      if (!isCurrent()) return
      if (validation?.status !== OfflineDownloadedChapterStatus.DOWNLOADED) {
        this.showToast(AppStrings.get('manga_detail_loading_source'))
        try {
          const restored = await new SourceChapterPageHydrator(
            this.libraryStore, this.sourceRegistry, this.ensureLibraryPersistenceService(),
            () => { this.refreshLibrarySnapshot() },
          ).ensureChapterDescriptor(comicId, targetChapterId, isCurrent)
          comic = this.libraryStore.getComic(comicId)
          if (!isCurrent()) {
            return
          }
          // Only restore the chapter identity before navigation. Foreground page
          // resolution belongs to the reader and may need its verification sheet.
          if (!restored || comic === undefined) {
            if (isCurrent()) {
              this.showToast(AppStrings.get('manga_detail_load_source_chapters_failed'))
            }
            return
          }
        } catch (_error) {
          if (isCurrent()) {
            this.showToast(AppStrings.get('manga_detail_load_source_chapters_failed'))
          }
          return
        }
      }
    }
    if (comic?.sourceRuntimeId && comic.remoteResourceId && targetChapterId &&
      comic.sourceKind !== ComicSourceKind.SUWAYOMI_REMOTE &&
      !this.incognito.isSourceEnabled(comic.sourceRuntimeId) && !this.privateContinuationSession(comicId)) {
      const prepare = appDeviceSync.prepareReadingChapter(comic.sourceRuntimeId, comic.remoteResourceId, targetChapterId)
      if (prepare !== undefined) {
        const sourceGeneration = this.sourceReaderOpenRequest
        await prepare
        if (!isCurrent() || sourceGeneration !== this.sourceReaderOpenRequest) return
      }
    }
    this.readerShelfScope = scope
    this.readerOpenIntent = intent
    this.activeSourceReaderRequest = undefined
    const readerDetailVisible = this.isReaderDetailRouteVisible()
    const shouldPresentReader = !this.readerOpen || this.readerClosing
    this.readerSessionLoading = comic !== undefined && this.readerNeedsAsyncPreparation(comic, targetChapterId)
    this.readerSessionConfig = comic === undefined
      ? MOCK_LIBRARY_READER_SESSION
      : createKomaReaderLabOfflineConfig(createReaderSessionConfigFromComic(comic, targetChapterId), validatedDownload)
    this.activeKavitaHistory = undefined
    if (comic?.sourceKind === ComicSourceKind.KAVITA_REMOTE) {
      const entry = remoteEntry ?? this.readerSessionStore.getRemoteHistory(comicId)
      if (entry?.kind === 'kavita' && entry.comicId === comicId && entry.serverId === comic.remoteServerId) {
        this.activeKavitaHistory = copyRemoteReadHistoryEntry(entry)
      }
    }
    this.beginShelfReadingSync(comic, this.readerSessionConfig.chapterId)
    this.readerPageIndex = this.openPageIndexForSession(this.readerSessionConfig, this.readerOpenIntent, false)
    this.readerPreparation = null
    const animatedRoute = continuationPageIndex === undefined
    this.readerEntryStage = 'chapter'
    const resumed = this.captureSharedReaderEntry(shouldPresentReader, animatedRoute, entry, bookmark)
    // Starting a chapter from a detail page that was opened by Reader updates
    // the already-mounted Reader beneath it.  It is not a second Reader route.
    if (readerDetailVisible) {
      this.appPathStack.pop(true)
    }
    if (shouldPresentReader) {
      this.beginReaderTracking(comicId, comic?.sourceRuntimeId)
      this.readerClosing = false
      this.readerRouteVisible = false
      this.readerOpen = true
      // Native root navigation presents the Reader immediately. Descriptor
      // refresh remains session work and never blocks route presentation.
      this.appPathStack.pushPath({ name: RouteName.READER }, animatedRoute)
      if (!animatedRoute) {
        DiagnosticLogger.info('continuation', 'reader_route_pushed',
          'kind=library stack=' + this.appPathStack.getAllPathName().join(',') +
          ' navMounted=' + this.rootNavigationMounted + ' navVisible=' + this.rootNavigation.visible)
      }
    }
    if (resumed) return
    if (comic !== undefined) {
      this.readerPreparation = this.prepareReaderSession(comicId, targetChapterId, openEpoch, offline,
        !local && validatedDownload === undefined && targetChapterId !== undefined)
    } else {
      // No session preparation will follow, so this publication is terminal.
      this.readerOpenIntent = 'resume'
    }
  }

  private reuseVerifiedReaderCatalog(request: SourceReaderSessionRequest): void {
    const existing = request.chapters?.find((chapter: ReaderChapterDescriptor): boolean => chapter.id === request.chapterId)
    if (request.chaptersResolved === true && existing !== undefined && !needsSourceCatalogChronology(existing) &&
      !chapterReadingMetadataPendingFor(request.comicId, existing)) return
    const lookup = this.sourceRegistry.lookup(request.sourceId)
    if (!lookup.ok || lookup.entry === undefined || !sourceRuntimeEntryEnabled(lookup.entry) ||
      lookup.entry.authentication !== undefined) return
    const cached = sourceMangaDetailSnapshotCache.read(lookup.entry, request.sourceId, request.mangaId, request.mangaUrl)
    const current = cached?.chapters.find((chapter: ReaderChapterDescriptor): boolean => chapter.id === request.chapterId)
    if (cached?.chaptersResolved !== true || current === undefined || needsSourceCatalogChronology(current) ||
      chapterReadingMetadataPendingFor(request.comicId, current)) return
    // Restore only a verified catalog. Each new source-reader entry still
    // requests fresh page descriptors so signed URLs and auth stay current.
    request.chapters = cached.chapters
    request.chapterIds = cached.chapters.map((chapter: ReaderChapterDescriptor): string => chapter.id)
    request.chapterTitles = cached.chapters.map((chapter: ReaderChapterDescriptor): string => chapter.title)
    request.chaptersResolved = true
  }

  private async openSourceReader(
    request: SourceReaderSessionRequest,
    intent: ReaderChapterOpenIntent = 'resume',
    offline?: Promise<OfflineDownloadManifestValidation | undefined>,
    continuationPageIndex?: number,
    entry?: ReaderEntrySurface | 'catalog',
    catalog: SourceReaderCatalogMode = 'snapshot',
    scope?: ReaderShelfScope,
    detail?: MangaDetailRouteChromeState,
    bookmark?: PageBookmark,
  ): Promise<void> {
    if (!this.canOpenLibraryComic(request.comicId, detail)) return
    const nextRequest = cloneSourceReaderSessionRequest(request, catalog)
    if (nextRequest.sourceId.trim().length === 0 ||
      nextRequest.mangaId.trim().length === 0 ||
      nextRequest.comicId.trim().length === 0 ||
      nextRequest.chapterId.trim().length === 0 ||
      !nextRequest.chapterIds.includes(nextRequest.chapterId)) {
      return
    }
    this.continuationTargetPage = continuationPageIndex !== undefined
      ? { comicId: nextRequest.comicId, chapterId: nextRequest.chapterId, pageIndex: continuationPageIndex } : undefined
    const generation = ++this.sourceReaderOpenRequest
    if (nextRequest.sourceId.startsWith('mihon:')) {
      if (!await this.openMihonImportedWork(nextRequest.comicId)) this.showToast(AppStrings.get('mihon_import_resume_failed'))
      return
    }
    this.reuseVerifiedReaderCatalog(nextRequest)
    const sourceIncognito = this.incognito.isSourceEnabled(nextRequest.sourceId) ||
      this.privateContinuationSession(nextRequest.comicId)
    const downloaded = offline ?? this.readOfflineReaderChapter(nextRequest.comicId, nextRequest.chapterId)
    if (!sourceIncognito) {
      const prepare = appDeviceSync.prepareReadingChapter(nextRequest.sourceId, nextRequest.mangaId, nextRequest.chapterId)
      if (prepare !== undefined) {
        const origin = this.appPathStack.getAllPathName().join('|')
        const originTab = this.selectedTab
        const epoch = this.readerOpenEpoch
        await prepare
        if (generation !== this.sourceReaderOpenRequest || epoch !== this.readerOpenEpoch ||
          origin !== this.appPathStack.getAllPathName().join('|') || originTab !== this.selectedTab ||
          !this.canOpenLibraryComic(nextRequest.comicId, detail) || this.incognito.isSourceEnabled(nextRequest.sourceId) ||
          this.privateContinuationSession(nextRequest.comicId)) return
      }
    }
    if (appDeviceSync.openReading(nextRequest, !sourceIncognito) === 'missing') {
      const origin = this.appPathStack.getAllPathName().join('|')
      const originTab = this.selectedTab
      const epoch = this.readerOpenEpoch
      const validation = await downloaded
      if (generation !== this.sourceReaderOpenRequest || epoch !== this.readerOpenEpoch ||
        origin !== this.appPathStack.getAllPathName().join('|') || originTab !== this.selectedTab ||
        !this.canOpenLibraryComic(nextRequest.comicId, detail)) return
      if (validation?.status !== OfflineDownloadedChapterStatus.DOWNLOADED) {
        const name = nextRequest.sourceName || nextRequest.sourceId
        RouterHelper.promptMissingSourceRecovery(this.getUIContext(), nextRequest.sourceId, name, true)
        return
      }
      if (!sourceIncognito) appDeviceSync.beginReadingChapter(nextRequest)
    }
    this.readerShelfScope = scope
    this.readerOpenIntent = intent
    const readerDetailVisible = this.isReaderDetailRouteVisible()
    const shouldPresentReader = !this.readerOpen || this.readerClosing
    const openEpoch = this.readerOpenEpoch + 1
    this.readerOpenEpoch = openEpoch
    this.activeSourceReaderRequest = nextRequest
    this.activeReaderComicSnapshot = undefined
    this.activeKavitaHistory = undefined
    this.readerSessionLoading = true
    this.readerSessionConfig = this.createSourceReaderSessionConfig(nextRequest, [])
    this.readerPageIndex = this.openPageIndexForSession(this.readerSessionConfig, this.readerOpenIntent, false)
    this.readerPreparation = null
    const animatedRoute = continuationPageIndex === undefined
    this.readerEntryStage = 'chapter'
    const resumed = this.captureSharedReaderEntry(shouldPresentReader, animatedRoute, entry, bookmark)
    // This matches normal Reader chapter switching: a detail page opened from
    // Reader is popped before the already-mounted Reader receives its next
    // transient session.
    if (readerDetailVisible) {
      this.appPathStack.pop(true)
    }
    if (shouldPresentReader) {
      if (this.readerSessionPersistenceReady && !sourceIncognito) this.readerTrackerCoordinator().beginReading()
      this.readerClosing = false
      this.readerRouteVisible = false
      this.readerOpen = true
      this.appPathStack.pushPath({ name: RouteName.READER }, animatedRoute)
      if (!animatedRoute) {
        DiagnosticLogger.info('continuation', 'reader_route_pushed',
          'kind=source stack=' + this.appPathStack.getAllPathName().join(',') +
          ' navMounted=' + this.rootNavigationMounted + ' navVisible=' + this.rootNavigation.visible)
      }
    }
    if (resumed) {
      this.saveSourceReaderHistory(nextRequest)
      return
    }
    this.readerPreparation = this.prepareSourceReaderSession(nextRequest, openEpoch, downloaded)
  }

  private async resumeSourceFromHistory(request: SourceReaderSessionRequest, entry?: ReaderCardEntry): Promise<void> {
    if (!this.canOpenLibraryComic(request.comicId)) return
    if (request.sourceId.startsWith('mihon:')) {
      await this.resumeMihonFromHistory(request.comicId, entry)
      return
    }
    this.closeHistoryResumeLoading()
    const local = this.readerSessionStore.getSourceHistoryForResume(request.comicId)
    const savedRequest = local === undefined ? undefined : sourceReaderSessionRequestFromHistory(local)
    if (savedRequest === undefined) return
    if (this.incognito.isSourceEnabled(request.sourceId)) {
      await this.openSourceReader(savedRequest, 'resume', undefined, undefined, entry)
      return
    }
    const generation = ++this.sourceReaderOpenRequest
    const isCurrent = (): boolean => generation === this.sourceReaderOpenRequest &&
      this.selectedTab === TabIndex.HISTORY && this.rootNavigation.visible && this.appForegroundState.active &&
      this.canOpenLibraryComic(request.comicId)
    const timer = this.startHistoryResumeLoading(isCurrent)
    const syncStartedAt = Date.now()
    let conflict: SyncReadingWorkConflict | undefined
    try {
      conflict = await appDeviceSync.waitForReadingSync(savedRequest, isCurrent)
    } finally {
      if (this.historyResumeLoadingTimer === timer) this.closeHistoryResumeLoading()
    }
    if (!isCurrent()) return
    DiagnosticLogger.info('reader', 'history_resume_sync',
      `elapsedMs=${Date.now() - syncStartedAt} conflict=${conflict !== undefined}`)
    if (conflict !== undefined) {
      this.showReadingResumeConflict(conflict, savedRequest)
      return
    }
    const history = this.readerSessionStore.getSourceHistoryForResume(request.comicId)
    const latest = history === undefined ? undefined : sourceReaderSessionRequestFromHistory(history)
    if (latest !== undefined) await this.openSourceReader(latest, 'resume', undefined, undefined, entry)
  }

  private async resumeMihonFromHistory(comicId: string, entry?: ReaderCardEntry): Promise<void> {
    await this.openMihonImportedWork(comicId, true, true, entry)
  }

  private startHistoryResumeLoading(isCurrent: () => boolean, content: Resource = $r('app.string.history_resume_loading')): number {
    const prompt = this.getUIContext().getPromptAction()
    let dismissed = false
    // Delay only the dialog so a warm resume never flashes before navigation.
    const timer = setTimeout((): void => {
      if (!isCurrent()) return
      void prompt.openCustomDialog(komaLoadingDialogOptions({
        builder: () => { this.OperationLoading(content) },
        alignment: DialogAlignment.Center,
        autoCancel: false,
        onWillDismiss: (action: DismissDialogAction): void => {
          dismissed = true
          if (this.historyResumeLoadingTimer === timer) {
            this.historyResumeLoadingDialog = -1
            this.cancelHistoryResume()
          }
          action.dismiss()
        },
      })).then((id: number): void => {
        if (dismissed) return
        if (this.historyResumeLoadingTimer === timer && isCurrent()) this.historyResumeLoadingDialog = id
        else prompt.closeCustomDialog(id)
      }).catch((): void => {
        // Failure to show feedback must not prevent resuming the saved chapter.
      })
    }, 220)
    this.historyResumeLoadingTimer = timer
    this.historyResumeCanContinue = isCurrent
    return timer
  }

  private readingProgressLabel(progress: SyncReadingWorkProgress): string {
    const chapter = progress.recent.chapterTitle || progress.recent.chapter || progress.recent.title
    const total = progress.total > 0 ? ' / ' + progress.total.toString() : ''
    return chapter + ' · ' + (progress.page + 1).toString() + total
  }

  private showReadingResumeConflict(conflict: SyncReadingWorkConflict, request: SourceReaderSessionRequest,
    scope?: ReaderShelfScope): void {
    this.readingConflictHold?.()
    this.readingConflictHold = appDeviceSync.holdAutomaticForReview()
    const message = AppStrings.get('device_sync_progress_conflict_message') + '\n' +
      AppStrings.get('device_sync_progress_remote') + ': ' + this.readingProgressLabel(conflict.remote) + '\n' +
      AppStrings.get('device_sync_progress_local') + ': ' + this.readingProgressLabel(conflict.local)
    this.getUIContext().showAlertDialog(komaAlertOptions({ title: AppStrings.get('device_sync_progress_conflict_title'), message,
      autoCancel: false,
      primaryButton: { value: AppStrings.get('device_sync_keep_local_progress'), action: (): void => {
        void this.resolveReadingResumeConflict(conflict, false, request, scope)
      } },
      secondaryButton: { value: AppStrings.get('device_sync_use_remote_progress'), action: (): void => {
        void this.resolveReadingResumeConflict(conflict, true, request, scope)
      } },
    }))
  }

  private async resolveReadingResumeConflict(conflict: SyncReadingWorkConflict, useRemote: boolean,
    request: SourceReaderSessionRequest, scope?: ReaderShelfScope): Promise<void> {
    const chosen = useRemote ? conflict.remote : conflict.local
    try {
      await appDeviceSync.resolveReadingResumeConflict(conflict, useRemote)
      const history = this.readerSessionStore.getSourceHistoryForResume(request.comicId)
      const rawLatest = history === undefined ? undefined : sourceReaderSessionRequestFromHistory(history)
      if (rawLatest !== undefined) {
        if (rawLatest.chapterId !== chosen.chapter) throw new Error('sync_reading_choice_not_applied')
        const latest = mergeSourceReaderResumeRequest(rawLatest, request)
        DiagnosticLogger.info('device-sync', 'reading-choice-applied', `useRemote=${useRemote}`)
        await this.openSourceReader(latest, 'resume', undefined, undefined, undefined, 'snapshot', scope)
        return
      }
      if (this.libraryStore.getComicSummary(request.comicId) !== undefined) {
        const progress = this.readerSessionStore.getProgress(request.comicId)
        if (progress !== undefined && progress.chapterId !== chosen.chapter) throw new Error('sync_reading_choice_not_applied')
        DiagnosticLogger.info('device-sync', 'reading-choice-applied', `useRemote=${useRemote} library=true`)
        await this.openReader(request.comicId, chosen.chapter, 'resume', undefined, undefined, undefined, undefined, undefined, scope)
        return
      }
      throw new Error('sync_reading_choice_not_applied')
    } catch (error) {
      DiagnosticLogger.exception('device-sync', 'reading-choice-failed', error as Error)
      this.showToast(AppStrings.get('device_sync_progress_resolve_failed'))
    } finally {
      this.readingConflictHold?.()
      this.readingConflictHold = undefined
    }
  }

  @Builder
  private OperationLoading(content: Resource) {
    LoadingDialogV2({ content })
  }

  private closeHistoryResumeLoading(): void {
    if (this.historyResumeLoadingTimer >= 0) clearTimeout(this.historyResumeLoadingTimer)
    this.historyResumeLoadingTimer = -1
    this.historyResumeCanContinue = undefined
    if (this.historyResumeLoadingDialog < 0) return
    const id = this.historyResumeLoadingDialog
    this.historyResumeLoadingDialog = -1
    try {
      this.getUIContext().getPromptAction().closeCustomDialog(id)
    } catch (error) {
      console.warn('[Koma] closeCustomDialog failed', error)
    }
  }

  private cancelHistoryResume(): void {
    if (this.historyResumeLoadingTimer < 0) return
    this.sourceReaderOpenRequest++
    this.closeHistoryResumeLoading()
  }

  @Monitor('selectedTab', 'rootNavigation.visible', 'appForegroundState.active')
  private cancelHistoryResumeWhenCovered(): void {
    if (this.historyResumeCanContinue?.() === false) {
      this.cancelHistoryResume()
    }
  }

  private openHistoryDetail(comicId: ComicId, source?: SourceReadHistoryEntry, remote?: RemoteReadHistoryEntry): void {
    if (!this.canOpenLibraryComic(comicId)) return
    this.cancelHistoryResume()
    if (comicId.startsWith('mihon:')) {
      void this.openMihonImportedWork(comicId, false, true)
      return
    }
    if (source !== undefined) {
      RouterHelper.pushMangaDetail({
        mangaId: source.mangaId, sourceId: source.sourceId, sourceName: source.sourceName,
        initialManga: {
          id: source.mangaId, sourceId: source.sourceId, title: source.title,
          coverUrl: source.coverUri, url: source.mangaUrl,
        },
      })
    } else if (remote !== undefined) {
      this.openRemoteHistory(remote, false)
    } else {
      this.openLibraryMangaDetail(comicId)
    }
  }

  // Each real drill-down owns a destination. Search/history push only their
  // target so that native back (including edge swipe) returns to the caller.
  private pushPrivateLibrary(name: string, target: PrivateLibraryRoute = {}): void {
    target.display = new PrivateLibraryDisplay()
    this.appPathStack.pushPath({ name, param: target })
  }

  private detailSearchReturn(chrome?: SourceBrowseRouteChromeState): MangaDetailSearchReturn | undefined {
    if (!chrome?.focusedSearchFieldId || !this.detailTransition.keyboardDismissalDeferred ||
      this.detailTransition.pendingToken() === undefined) return undefined
    return { source: chrome, fieldId: chrome.focusedSearchFieldId }
  }

  private pushSuwayomi(target: SuwayomiRoute = {}, browse?: SourceBrowseRouteChromeState,
    newInstance: boolean = false): void {
    if (target.screen === 'source' && (!target.expectedServerId || !target.source ||
      !serverFilters(target.expectedServerId).canOpenCatalog(target.source.contentWarning))) return
    // Every entry uses the same detail, including unshelved search results.
    // Only remote catalogue and administration levels own private routes.
    if (target.screen === 'manga') {
      if (target.expectedServerId && target.mangaId) {
        // A public server result can have a private phone copy with notes.
        // Gate the common detail before its first frame reads local data.
        const mangaId = suwayomiComicId(target.expectedServerId, target.mangaId)
        if (!this.canOpenLibraryComic(mangaId)) return
        target.initialCard = SuwayomiWork.initialCard(target.expectedServerId, target.mangaId, target.title,
          target.author, target.source)
        RouterHelper.pushMangaDetail({ mangaId, suwayomi: target, shelfScope: target.shelfScope,
          returnSearchFocus: this.detailSearchReturn(browse) }, newInstance)
      }
      return
    }
    target.visibility = new SuwayomiVisibility(target)
    this.appPathStack.pushPath({ name: RouteName.SUWAYOMI_BROWSE, param: target })
  }

  // Use the very same HDS components as Browse, Source management and
  // the source result page. A library route never mounts its own search row.
  private suwayomiTitle(param: SuwayomiRoute): Record<string, Object> {
    const route = param.visibility!
    const chrome = route.catalog
    const screen = param.screen ?? 'home'
    if (route.shelf) return this.secondaryShelfTitleBarOptions(route.shelf,
      param.title || AppStrings.get('route_suwayomi_title'), true)
    if (screen === 'categories') return this.libraryCategoryTitleBarOptions(route.categories, param.title)
    const sources = screen === 'sources'
    if (screen === 'extensions') return this.sourceManagerTitleBarOptions(undefined, this.appPathStack, param)
    const options = this.navDestTitleBarOpts(param.title || AppStrings.get('route_suwayomi_title'))
    const content = options['content'] as Record<string, Object>
    const items: Record<string, Object>[] = []
    const add = (key: string, icon: Resource, run: () => void, enabled: boolean = true, count: number = 0): void => {
      const action: Record<string, Object> = { 'label': AppStrings.get(key) + (count ? ' · ' + count : ''),
        'icon': icon, 'isEnabled': enabled, 'action': run }
      const item: Record<string, Object> = { 'content': action }
      if (count > 0) item['badge'] = { 'count': count } as Record<string, Object>
      items.push(item)
    }
    const visit = (screen: SuwayomiScreen, title: string): void => {
      this.pushSuwayomi({ screen, title: AppStrings.get(title), expectedServerId: param.expectedServerId })
    }
    if (sources) {
      if (chrome.searchExpanded) {
        content['bottomBuilder'] = { 'builderComponent': this.searchFieldContent(chrome.search, true),
          'height': SEARCH_TITLE_BOTTOM_HEIGHT, 'showType': BottomBuilderShowType.DIRECTLY_SHOW } as Record<string, Object>
      }
      add(chrome.searchExpanded ? 'source_catalog_search_close' : 'tab_search',
        chrome.searchExpanded ? $r('sys.symbol.xmark') : $r('sys.symbol.magnifyingglass'),
        (): void => { this.setCatalogSearch(chrome, !chrome.searchExpanded) })
      add('suwayomi_extensions', $r('sys.symbol.plus'), (): void => { visit('extensions', 'suwayomi_extensions') })
    } else if (screen === 'source') {
      content['bottomBuilder'] = { 'builderComponent': this.browseFieldContent(route.browse),
        'height': SOURCE_BROWSE_TITLE_BOTTOM_HEIGHT, 'showType': BottomBuilderShowType.DIRECTLY_SHOW } as Record<string, Object>
    }
    if (sources) {
      add('common_filter', $r('sys.symbol.funnel'), (): void => { route.request('filters') })
    }
    if (screen === 'source') {
      add('common_filter', $r('sys.symbol.funnel'), (): void => { route.browse.requestFilters() }, true, route.browse.filterCount)
      items.push(this.sourceBrowseOverflow(route.browse, []))
      content['menu'] = { 'value': items, 'maxCount': SOURCE_ROUTE_TITLE_MENU_MAX_COUNT } as Record<string, Object>
      return this.sourceRouteTitleBarOpts(content)
    }
    if (screen === 'stores') {
      add('suwayomi_store_add',
        $r('sys.symbol.plus'), (): void => { route.request('create') }, !route.busy)
    } else if (screen === 'downloads' && route.hasQueue) {
      add(route.running ? 'downloads_action_pause_queue' : 'downloads_action_start_queue',
        route.running ? $r('sys.symbol.pause') : $r('sys.symbol.play'),
        (): void => { route.request('start') }, !route.busy)
      add('suwayomi_clear', $r('sys.symbol.trash'), (): void => { route.request('clear') }, !route.busy)
    }
    content['menu'] = { 'value': items, 'maxCount': 3 } as Record<string, Object>
    return options
  }

  private privateLibraryTitle(title: string, display?: PrivateLibraryDisplay): Record<string, Object> {
    const options = this.navDestTitleBarOpts(title)
    if (!display?.canSwitch) return options
    const content = options['content'] as Record<string, Object>
    const item = this.privateLibraryLayoutAction(display)
    content['menu'] = { 'value': [item], 'maxCount': 1 } as Record<string, Object>
    return options
  }

  private privateLibraryLayoutAction(display: PrivateLibraryDisplay): Record<string, Object> {
    const toGrid = display.layout === 'list'
    const layout: Record<string, Object> = {
      'label': AppStrings.get(toGrid ? 'library_view_mode_grid' : 'library_view_mode_list'),
      'icon': toGrid ? $r('sys.symbol.square_grid_2x2') : $r('sys.symbol.list_bullet'),
      'isEnabled': true,
      'action': (): void => {
        void display.toggle(this.getUIContext().getHostContext() as common.UIAbilityContext).catch((): void => {
          this.showToast(AppStrings.get('settings_library_view_mode_save_failed'))
        })
      },
    }
    return { 'content': layout }
  }

  private openRemoteHistory(entry: RemoteReadHistoryEntry, resume: boolean = true): void {
    if (!this.canOpenLibraryComic(entry.comicId)) return
    const history = copyRemoteReadHistoryEntry(entry)
    if (history === undefined || (resume && this.readerSessionStore.getProgress(history.comicId)?.chapterId !== history.chapterId)) return
    const parent = privateHistoryAlbum(history, this.libraryStore, this.privateCategoryIds, this.libraryPrivacy.visibleCategoryId)
    if (parent && !this.canOpenLibraryComic(parent)) return
    const resumeChapterId = resume ? history.chapterId : undefined
    if (history.kind === 'komga') {
      const params: KomgaSeriesRouteParam = { seriesId: history.resourceId, seriesTitle: history.title,
        expectedServerId: history.serverId, resumeChapterId }
      this.pushPrivateLibrary(RouteName.KOMGA_BROWSE, params)
    } else if (history.kind === 'kavita') {
      const params: KavitaBrowseRouteParam = { libraryId: history.libraryId, seriesId: history.resourceId,
        seriesTitle: history.title, expectedServerId: history.serverId, resumeChapterId }
      this.pushPrivateLibrary(RouteName.KAVITA_BROWSE, params)
    } else if (history.kind === 'suwayomi') {
      this.pushSuwayomi({ screen: 'manga', mangaId: Number(history.resourceId), title: history.title,
        expectedServerId: history.serverId, resumeChapterId })
    } else if (history.kind === 'webdav') {
      const params: WebDavBrowseRouteParam = { pathSegments: history.pathSegments,
        expectedDirectoryKey: webDavHistoryDirectory(history), expectedServerId: history.serverId, resumeChapterId,
        expectedImageChapter: !resume && history.chapterId.startsWith('webdav:' + history.serverId + ':chapter:image:') ?
          history.chapterId : undefined }
      this.pushPrivateLibrary(RouteName.WEBDAV_BROWSE, params)
    } else {
      const params: OpdsBrowseRouteParam = { remoteHistory: history, historyDetailOnly: !resume }
      this.pushPrivateLibrary(RouteName.OPDS_BROWSE, params)
    }
  }

  private openExternalReaderSession(session?: ReaderSessionConfig): void {
    if ((this.readerOpen && !this.readerClosing) || (session && !this.canOpenLibraryComic(session.comicId))) {
      return
    }
    this.readerOpenEpoch += 1
    this.activeSourceReaderRequest = undefined
    this.activeReaderComicSnapshot = undefined
    this.activeKavitaHistory = undefined
    this.readerSessionLoading = false
    this.readerSessionConfig = cloneReaderSessionConfig(session ?? MOCK_LIBRARY_READER_SESSION)
    this.readerPageIndex = this.readerSessionStore.restorePageIndex(this.readerSessionConfig)
    this.readerPreparation = null
    this.captureSharedReaderEntry(true)
    this.readerClosing = false
    this.readerRouteVisible = false
    this.readerOpen = true
    this.appPathStack.pushPath({ name: RouteName.READER }, true)
  }

  private showToast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast(komaToastOptions({ message }))
    } catch (_error) {
    }
  }

  private createSourceUnavailableReaderSessionConfig(
    comic: Comic,
    chapterId: string | undefined,
    baseConfig: ReaderSessionConfig,
    sourceFailureReason?: string,
    sourceFailure?: SourceFailureDetails,
  ): ReaderSessionConfig {
    const resolvedChapterId = chapterId !== undefined && chapterId.length > 0 ? chapterId : baseConfig.chapterId
    const chapter = comic.chapters.find((item: Chapter): boolean => item.id === resolvedChapterId)
    const fallbackChapterId = resolvedChapterId.length > 0 ? resolvedChapterId : 'source-unavailable'
    const chapterIds = baseConfig.chapterIds.includes(fallbackChapterId) ? baseConfig.chapterIds : baseConfig.chapterIds.concat([fallbackChapterId])
    const chapterTitles = chapterIds.map((item: string, index: number): string => {
      const existingTitle = baseConfig.chapterTitles?.[index] ?? ''
      if (existingTitle.length > 0 || item !== fallbackChapterId) {
        return existingTitle
      }
      return chapter?.title ?? ''
    })
    return {
      comicId: comic.id,
      chapterId: fallbackChapterId,
      title: comic.title,
      chapterTitle: baseConfig.chapterTitle ?? chapter?.title,
      chapterIds,
      continuationChapterIds: baseConfig.continuationChapterIds,
      sourceChapterChronologyPending: baseConfig.sourceChapterChronologyPending,
      chapterTitles,
      totalPages: 1,
      pageUris: ['source-placeholder://chapter'],
      pageIds: [`${fallbackChapterId}:source-unavailable`],
      pageWidths: [undefined],
      pageHeights: [undefined],
      sourceRuntimeId: comic.sourceRuntimeId,
      sourceFailureReason,
      sourceFailure,
    }
  }

  private isReaderDetailRouteVisible(): boolean {
    const names = this.appPathStack.getAllPathName()
    return names.length >= 2 &&
      names[names.length - 1] === RouteName.MANGA_DETAIL &&
      names[names.length - 2] === RouteName.READER
  }

  private isReaderRouteVisible(): boolean {
    const names = this.appPathStack.getAllPathName()
    return names.length > 0 && names[names.length - 1] === RouteName.READER
  }

  private closeReader(): void {
    if (!this.readerOpen || this.readerClosing) {
      return
    }
    // Detail is a normal root route above Reader. Its own destination handles
    // Back; never begin a Reader close while that route is still on top.
    if (this.isReaderDetailRouteVisible()) {
      this.appPathStack.pop(true)
      return
    }
    this.readerOpenEpoch += 1
    this.readerSessionLoading = false
    if (!this.isReaderRouteVisible()) {
      return
    }
    // During the native enter transition the reader may not have received
    // onShown yet. There is no Reader-owned status bar to restore in that
    // window, so let the root stack cancel the in-flight route directly.
    if (!this.readerRouteVisible) {
      this.readerClosing = true
      this.appPathStack.pop(true)
      return
    }
    // The reader restores the application system bar before the native pop.
    this.readerCloseRequestId += 1
  }

  private popReaderRouteAfterSystemBarRestore(): void {
    if (!this.readerOpen || this.readerClosing || !this.isReaderRouteVisible()) {
      return
    }
    // Page order can be reused even when cropping, split pages or continuous
    // layout rule out a visual preview. Only an observed position is eligible.
    const observed = this.continuationObservedPage
    if (!this.lastReaderPage && observed) {
      this.rememberReaderResume(observed.comicId, observed.chapterId, observed.pageIndex, '')
    }
    this.cleanupProgressCommitted = this.commitReaderWork()
    this.refreshReadingPresentation([this.readerSessionConfig.comicId], true)
    this.readerClosing = true
    this.readerRouteVisible = false
    this.appPathStack.pop(true)
  }

  // Both exiting and continuing to another book end the current work.
  // Flush its observed page before publishing progress to the shelf.
  private commitReaderWork(): boolean {
    this.readingStatisticsRecorder.close()
    this.readingFootprint = undefined
    this.displayedRemoteLocation = undefined
    this.displayedRemoteChapter = ''
    const committed = this.readerSessionPersistenceReady && this.readerSessionStore.flush()
    const sourceIncognito = this.incognito.isSourceEnabled(this.readerSessionConfig.sourceRuntimeId) ||
      this.privateContinuationSession(this.readerSessionConfig.comicId)
    if (!sourceIncognito) {
      appDeviceSync.retainBlockedReading()
      if (committed) appDeviceSync.readerClosed()
    }
    this.readerTrackerProgress?.close(committed)
    return committed && !sourceIncognito
  }

  private finishReaderRouteClose(): void {
    this.readerManagerReturn?.(false)
    this.readerManagerReturn = undefined
    if (this.readerWebChallenge !== null) this.finishReaderWebChallenge(this.readerWebChallenge, false)
    if (!this.readerClosing) {
      return
    }
    this.readButtonTransition = undefined
    this.entryPreview = undefined
    this.readerOpen = false
    this.readerShelfScope = undefined
    this.readerWorkDisplay = null
    this.readerClosing = false
    this.readerRouteVisible = false
    this.readerSessionLoading = false
    this.activeReaderComicSnapshot = undefined
    this.activeKavitaHistory = undefined
    this.continuationTargetPage = undefined
    this.continuationObservedPage = undefined
    this.libraryPrivacy.releaseContinuationPrivacy(this.readerSessionConfig.comicId)
    this.releaseReaderPrivateDetail()
    appReaderContinuation.setContinuedAway(false)
    this.syncReaderContinuationState()
    if (this.cleanupProgressCommitted) {
      this.cleanupProgressCommitted = false
      void this.cleanupService().run(this.getUIContext().getHostContext() as common.UIAbilityContext,
        this.libraryStore, this.readerSessionStore).then(() => { this.readerProgressRevision += 1 }).catch((error: Error): void => {
        DiagnosticLogger.exception('downloads', 'read_cleanup_failed', error)
      })
    }
  }

  private handleSourceContinuedAway(): void {
    if (!this.readerOpen || this.readerClosing || !this.isReaderRouteVisible()) {
      appReaderContinuation.setContinuedAway(false)
      return
    }
    this.readingStatisticsRecorder.setActive(false)
    const committed = this.readerSessionPersistenceReady && this.readerSessionStore.flush()
    const sourceIncognito = this.incognito.isSourceEnabled(this.readerSessionConfig.sourceRuntimeId) ||
      this.privateContinuationSession(this.readerSessionConfig.comicId)
    if (!sourceIncognito) {
      if (committed) appDeviceSync.readingContinuedAway()
      else appDeviceSync.retainBlockedReading()
    }
    this.syncReaderContinuationState()
    this.showContinuationAwayDialog()
  }

  @Builder
  private ContinuationAwayDialogContent() {
    Column({ space: ThemeConstants.SPACE_SM }) {
      Text(AppStrings.get('continuation_source_away_message'))
        .fontSize(ThemeConstants.FONT_SIZE_BODY)
        .fontColor(ThemeConstants.TEXT_SECONDARY)
      if (this.continuationAwayResuming) {
        Row({ space: ThemeConstants.SPACE_SM }) {
          LoadingProgress()
            .width(CONTINUATION_RESUME_LOADING_SIZE)
            .height(CONTINUATION_RESUME_LOADING_SIZE)
            .color(ThemeConstants.BRAND_PRIMARY)
          Text(AppStrings.get('history_resume_loading'))
            .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
            .fontColor(ThemeConstants.TEXT_SECONDARY)
        }
        .width('100%')
        .margin({ top: ThemeConstants.SPACE_XS })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private ContinuationAwayDialog() {
    CustomContentDialogV2({
      primaryTitle: AppStrings.get('continuation_source_away_title'),
      contentBuilder: (): void => { this.ContinuationAwayDialogContent() },
      buttons: [
        new AdvancedDialogV2Button({
          content: AppStrings.get('continuation_close_reader'),
          buttonStyle: ButtonStyleMode.TEXTUAL,
          enabled: !this.continuationAwayResuming,
          action: (): void => {
            this.closeContinuationAwayDialog()
            // The shared reader emits its last observed page while closing.
            // Keep the sent session frozen until that callback has finished.
            this.closeReader()
          },
        }),
        new AdvancedDialogV2Button({
          content: AppStrings.get('continuation_resume_here'),
          fontColor: optionalColor(ThemeConstants.BRAND_PRIMARY),
          buttonStyle: ButtonStyleMode.TEXTUAL,
          enabled: !this.continuationAwayResuming,
          action: (): void => {
            void this.resumeReaderAfterContinuationAway()
          },
        }),
      ],
    })
  }

  private showContinuationAwayDialog(): void {
    if (this.continuationAwayDialogId >= 0) return
    this.continuationAwayResuming = false
    const prompt = this.getUIContext().getPromptAction()
    void prompt.openCustomDialog(komaCustomDialogOptions({
      alignment: DialogAlignment.Center,
      autoCancel: false,
      builder: (): void => { this.ContinuationAwayDialog() },
      onWillDismiss: (_action: DismissDialogAction): void => {},
    })).then((id: number): void => {
      if (this.continuationRuntime.continuedAway && this.readerOpen && !this.readerClosing) {
        this.continuationAwayDialogId = id
      } else {
        prompt.closeCustomDialog(id)
      }
    }).catch((): void => {
      appReaderContinuation.setContinuedAway(false)
    })
  }

  private closeContinuationAwayDialog(): void {
    this.continuationAwayResuming = false
    if (this.continuationAwayDialogId < 0) return
    const id = this.continuationAwayDialogId
    this.continuationAwayDialogId = -1
    try {
      this.getUIContext().getPromptAction().closeCustomDialog(id)
    } catch (_error) {
    }
  }

  private async resumeReaderAfterContinuationAway(): Promise<void> {
    if (this.continuationAwayResuming) return
    this.continuationAwayResuming = true
    const config = this.readerSessionConfig
    const openEpoch = this.readerOpenEpoch
    const sourceRequest = this.activeSourceReaderRequest
    const comic = sourceRequest !== undefined && sourceRequest.comicId === config.comicId
      ? undefined : this.readerComicForOpen(config.comicId)
    const syncSourceId = sourceRequest?.sourceId ?? comic?.sourceRuntimeId ?? config.sourceRuntimeId ?? ''
    const syncMangaId = sourceRequest?.mangaId ?? comic?.remoteResourceId ?? ''
    let syncedChapterId: string | undefined
    let syncedPageIndex: number | undefined
    let askConflict: SyncReadingWorkConflict | undefined
    let askRequest: SourceReaderSessionRequest | undefined
    let refreshedSession: SourceReaderSessionRequest | undefined
    try {
      if (syncSourceId.length > 0 && syncMangaId.length > 0 && !this.incognito.enabled &&
        !this.privateContinuationSession(config.comicId) &&
        !this.incognito.isSourceEnabled(syncSourceId)) {
        const syncRequest: SourceReaderSessionRequest = sourceRequest !== undefined && sourceRequest.comicId === config.comicId
          ? sourceRequest : {
            comicId: config.comicId,
            sourceId: syncSourceId,
            mangaId: syncMangaId,
            mangaUrl: comic?.sourcePath ?? config.sourceMangaUrl,
            sourceName: comic?.sourceMetadata?.sourceName,
            title: comic?.title ?? config.title ?? config.comicId,
            chapterId: config.chapterId,
            chapterIds: config.chapterIds.slice(),
            chapterTitles: config.chapterTitles?.slice(),
          }
        const conflict = await appDeviceSync.waitForReadingSync(syncRequest,
          (): boolean => this.readerOpenEpoch === openEpoch && this.continuationRuntime.continuedAway)
        if (conflict !== undefined) {
          const decision = continuationResumeResolution(conflict.local, conflict.remote)
          if (decision === 'ask') {
            askConflict = conflict
            askRequest = syncRequest
          } else {
            await appDeviceSync.resolveReadingResumeConflict(conflict, decision === 'remote')
            refreshedSession = syncRequest
          }
        }
        const latest = this.readerSessionStore.getProgress(config.comicId)
        if (askConflict === undefined && latest !== undefined &&
          (latest.chapterId !== config.chapterId || latest.pageIndex !== this.readerPageIndex)) {
          syncedChapterId = latest.chapterId
          syncedPageIndex = latest.pageIndex
        }
      }
    } catch (_error) {
    }
    if (this.readerOpenEpoch !== openEpoch || !this.continuationRuntime.continuedAway) return
    this.closeContinuationAwayDialog()
    appReaderContinuation.setContinuedAway(false)
    if (!this.readerOpen || this.readerClosing) return
    if (askConflict !== undefined && askRequest !== undefined) {
      this.syncReadingSessionActivity()
      this.syncReaderContinuationState()
      this.showReadingResumeConflict(askConflict, askRequest, this.readerShelfScope)
      return
    }
    if (syncedChapterId !== undefined && syncedPageIndex !== undefined) {
      if (sourceRequest !== undefined && sourceRequest.comicId === config.comicId) {
        const nextRequest = sourceReaderSessionRequestForChapter(sourceRequest, syncedChapterId) ?? {
          comicId: sourceRequest.comicId,
          sourceId: sourceRequest.sourceId,
          mangaId: sourceRequest.mangaId,
          mangaUrl: sourceRequest.mangaUrl,
          title: sourceRequest.title,
          coverUri: sourceRequest.coverUri,
          sourceName: sourceRequest.sourceName,
          readingFormat: sourceRequest.readingFormat,
          chapterId: syncedChapterId,
          chapterIds: sourceRequest.chapterIds.includes(syncedChapterId)
            ? sourceRequest.chapterIds.slice() : sourceRequest.chapterIds.concat([syncedChapterId]),
          chapterTitles: sourceRequest.chapterTitles?.slice(),
          chapters: sourceRequest.chapters,
          chaptersResolved: false,
        }
        await this.openSourceReader(nextRequest, 'resume', undefined, syncedPageIndex, undefined, 'snapshot', this.readerShelfScope)
      } else {
        await this.openReader(config.comicId, syncedChapterId, 'resume', undefined, undefined, syncedPageIndex,
          undefined, undefined, this.readerShelfScope)
      }
    } else if (refreshedSession !== undefined) {
      appDeviceSync.beginReadingChapter(refreshedSession)
    }
    this.syncReadingSessionActivity()
    this.syncReaderContinuationState()
  }

  private async processPendingContinuationTask(): Promise<void> {
    const task = appReaderContinuation.consumePendingRestore()
    if (task === undefined) return
    this.pendingContinuationAfterSourceInstall = undefined
    await this.restoreContinuedWork(task)
  }

  private async restoreContinuedWork(task: RestoredContinuationTask): Promise<void> {
    const wantsRestore = (): boolean => this.continuationReadyForRestore && this.continuationState.enabled &&
      appReaderContinuation.isCurrentRestore(task.id)
    const isCurrent = (): boolean => wantsRestore() && this.membership.hasProAccess()
    let startedRestore = false
    try {
      if (!wantsRestore()) return
      if (!this.membership.hasProAccess()) {
        await this.membership.onForeground(this.getUIContext().getHostContext() as common.UIAbilityContext)
        if (!wantsRestore()) return
        if (!this.membership.hasProAccess()) {
          this.showToast(AppStrings.get('membership_pro_required'))
          return
        }
      }
      this.activeContinuationRestore = task
      startedRestore = true
      if (!isCurrent() || !await this.ensureContinuationPrivacyUnlocked(task, isCurrent) || !isCurrent()) return
      if (!await this.ensureContinuationSourceReady(task, isCurrent) || !isCurrent()) return
      // Installing or enabling a source can outlive the first local auth grant.
      if (!await this.ensureContinuationPrivacyUnlocked(task, isCurrent) || !isCurrent()) return
      await this.openContinuedWork(task.payload)
    } finally {
      appReaderContinuation.cleanupDistributedTempFile(task.sourcePackagePath)
      if (this.activeContinuationRestore === task) this.activeContinuationRestore = undefined
      if (startedRestore && this.activeContinuationRestore?.payload.comicId !== task.payload.comicId &&
        (!this.readerOpen || this.readerSessionConfig.comicId !== task.payload.comicId)) {
        this.libraryPrivacy.releaseContinuationPrivacy(task.payload.comicId)
      }
    }
  }

  private async ensureContinuationPrivacyUnlocked(
    task: RestoredContinuationTask,
    isCurrent: () => boolean,
  ): Promise<boolean> {
    const payload = task.payload
    const summary = this.libraryStore.getComicSummary(payload.comicId)
    const localPrivateCategoryId = summary?.categoryIds?.find((id: string): boolean => this.privateCategoryIds.has(id))
    const needsAuth = payload.requiresPrivacyAuth || localPrivateCategoryId !== undefined
    if (!needsAuth) return true
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    const authResult = localPrivateCategoryId === undefined
      ? await this.libraryPrivacy.activateContinuationPrivacy(context, payload.comicId, isCurrent)
      : await this.libraryPrivacy.openCategory(context, localPrivateCategoryId, isCurrent)
    if (!isCurrent()) return false
    if (authResult === LibraryPrivacyAuthResult.SUCCESS) return true
    const message = libraryPrivacyAuthMessage(authResult) || AppStrings.get('continuation_privacy_required')
    this.showToast(message)
    return false
  }

  private async ensureContinuationSourceReady(
    task: RestoredContinuationTask,
    isCurrent: () => boolean,
  ): Promise<boolean> {
    const payload = task.payload
    const lookup = this.sourceRegistry.lookup(payload.sourceId)
    if (lookup.ok && lookup.entry !== undefined && sourceRuntimeEntryEnabled(lookup.entry)) {
      return true
    }
    const offline = await this.readOfflineReaderChapter(payload.comicId, payload.chapterId)
    if (!isCurrent()) return false
    if (offline?.status === OfflineDownloadedChapterStatus.DOWNLOADED) {
      return true
    }
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    const installed = getInstalledSourcePackage(payload.sourceId)
    if (installed !== undefined && !installed.enabled) {
      if (this.continuationState.autoInstallMissingSource) {
        return this.enableContinuationSource(context, payload)
      }
      return new Promise<boolean>((resolve: (value: boolean) => void): void => {
        let settled = false
        const finish = (value: boolean): void => {
          if (!settled) { settled = true; resolve(value) }
        }
        this.getUIContext().showAlertDialog(komaAlertOptions({
          title: AppStrings.format('continuation_enable_source_title', payload.sourceName),
          message: AppStrings.format('continuation_enable_source_message', payload.sourceName),
          autoCancel: false,
          primaryButton: { value: AppStrings.get('common_cancel'), action: (): void => { finish(false) } },
          secondaryButton: {
            value: AppStrings.get('continuation_enable_and_continue'),
            action: (): void => { finish(isCurrent() && this.enableContinuationSource(context, payload)) },
          },
          cancel: (): void => { finish(false) },
        }))
      })
    }

    if (task.sourcePackageUri !== undefined && task.sourcePackageUri.length > 0) {
      if (this.continuationState.autoInstallMissingSource) {
        return this.installContinuationSourceArchive(context, task, isCurrent, true)
      }
      const accepted = await new Promise<boolean>((resolve: (value: boolean) => void): void => {
        let settled = false
        const finish = (value: boolean): void => {
          if (!settled) { settled = true; resolve(value) }
        }
        this.getUIContext().showAlertDialog(komaAlertOptions({
          title: AppStrings.get('continuation_install_source_title'),
          message: payload.requiresPrivacyAuth
            ? payload.sourceName
            : AppStrings.format('continuation_install_source_message', payload.sourceName, payload.sourceId, payload.title),
          autoCancel: false,
          primaryButton: { value: AppStrings.get('common_cancel'), action: (): void => { finish(false) } },
          secondaryButton: {
            value: AppStrings.get('continuation_install_and_continue'),
            action: (): void => { finish(true) },
          },
          cancel: (): void => { finish(false) },
        }))
      })
      if (!isCurrent() || !accepted) return false
      return this.installContinuationSourceArchive(context, task, isCurrent)
    }

    this.pendingContinuationAfterSourceInstall = task
    RouterHelper.promptMissingSourceRecovery(this.getUIContext(), payload.sourceId, payload.sourceName, true)
    return false
  }

  private enableContinuationSource(context: common.UIAbilityContext, payload: ReaderContinuationPayload): boolean {
    if (!setSourcePackageEnabled(context, payload.sourceId, true)) {
      this.showToast(AppStrings.format('continuation_install_source_failed', payload.sourceName))
      return false
    }
    const source = getInstalledSourcePackage(payload.sourceId)
    if (source !== undefined) appSourcePackageManagerCache.recordInstalledPackage(source)
    return true
  }

  private async installContinuationSourceArchive(
    context: common.UIAbilityContext,
    task: RestoredContinuationTask,
    isCurrent: () => boolean,
    automatic: boolean = false,
  ): Promise<boolean> {
    const uri = task.sourcePackageUri
    const payload = task.payload
    if (uri === undefined || uri.length === 0) return false
    if (!await requireSourceUseNotice(this.getUIContext(), context, 'import') || !isCurrent()) return false
    if (automatic) this.showToast(AppStrings.format('continuation_auto_installing_source', payload.sourceName))
    try {
      const result = await new SourceIndexService(context).installLocalArchive(uri, payload.sourceId, isCurrent)
      if (!isCurrent()) return false
      if (result.ok) {
        const installedId = result.id ?? payload.sourceId
        const source = getInstalledSourcePackage(installedId)
        if (source !== undefined) appSourcePackageManagerCache.recordInstalledPackage(source)
        const lookup = this.sourceRegistry.lookup(payload.sourceId)
        if (lookup.ok && lookup.entry !== undefined) {
          if (!sourceRuntimeEntryEnabled(lookup.entry)) {
            return this.enableContinuationSource(context, payload)
          }
          return true
        }
      }
    } catch (error) {
      DiagnosticLogger.exception('continuation', 'install_source_archive_failed', error as Error)
    }
    if (!isCurrent()) return false
    this.pendingContinuationAfterSourceInstall = {
      id: task.id,
      payload,
    }
    this.showToast(AppStrings.format('continuation_install_source_failed', payload.sourceName))
    RouterHelper.openMissingSourceRecovery(payload.sourceId, payload.sourceName)
    return false
  }

  private async openContinuedWork(payload: ReaderContinuationPayload): Promise<void> {
    const previousWork = this.readerSessionConfig.comicId
    this.closeContinuationAwayDialog()
    this.settingsModal.requestClose()
    const routes = this.appPathStack.getAllPathName()
    if (routes.length > 0 && !this.isReaderRouteVisible() && !this.isReaderDetailRouteVisible()) {
      if (routes.includes(RouteName.READER)) this.appPathStack.popToName(RouteName.READER, false)
      else this.appPathStack.clear(false)
    }
    appReaderContinuation.setContinuedAway(false)
    const libraryComic = this.libraryStore.getComicSummary(payload.comicId)
    if (libraryComic !== undefined && libraryComic.sourceRuntimeId === payload.sourceId) {
      await this.openReader(libraryComic.id, payload.chapterId, 'resume', undefined, undefined, payload.pageIndex)
    } else {
      await this.openSourceReader(buildSourceRequestFromContinuation(payload), 'resume', undefined, payload.pageIndex)
    }
    if (this.readerSessionConfig.comicId !== previousWork) this.libraryPrivacy.releaseContinuationPrivacy(previousWork)
  }

  private reloadReaderSessionStore(reason: string): void {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      if (context.filesDir === undefined || context.filesDir.length === 0) {
        return
      }
      this.persistentReaderSessionStore = appReaderSessionStore(context.filesDir)
      this.incognitoReaderSessionStore = undefined
      this.applyIncognitoReaderStore()
      this.readerSessionPersistenceReady = true
      this.readerProgressRevision += 1
      console.info(`[Reader] step=progress_store_reloaded reason=${reason}`)
    } catch (_error) {
      DiagnosticLogger.warn('index', 'restore_progress_failed', '[Reader] step=restore_progress_failed reason=session_store')
    }
  }

  // Incognito keeps reading progress in a memory overlay seeded from the real
  // store: resume and history work during the session, while nothing reaches
  // the persistent record. Turning incognito off switches back to the real
  // store, so the pre-incognito state returns intact.
  private applyIncognitoReaderStore(): void {
    const base = this.persistentReaderSessionStore
    if (base === undefined) return
    if (this.incognito.enabled) {
      if (this.incognitoReaderSessionStore === undefined) {
        const memory = new InMemoryReaderSessionStore()
        memory.restoreReadingState(base.snapshotReadingState())
        this.incognitoReaderSessionStore = memory
      }
      this.readerSessionStore = this.incognitoReaderSessionStore
    } else {
      this.incognitoReaderSessionStore = undefined
      this.readerSessionStore = base
    }
    this.readerTrackerProgress = undefined
    this.displayedRemoteLocation = undefined
    this.displayedRemoteChapter = ''
  }

  @Monitor('incognito.enabled')
  private syncIncognitoReaderStore(): void {
    this.applyIncognitoReaderStore()
    this.readerProgressRevision += 1
  }

  private readReaderLabInitialColumn(work: string, unit: string): 'odd_left' | 'even_left' {
    if (!this.readerSessionPersistenceReady) throw new Error('reader_lab_progress_owner_unavailable')
    const config: ReaderSessionConfig = {
      comicId: work, chapterId: unit, chapterIds: [unit], totalPages: 0, pageUris: []
    }
    return this.readerSessionStore.restoreColumnMode(config, 'odd_left')
  }

  private readReaderLabInitialPage(work: string, unit: string): number {
    if (!this.readerSessionPersistenceReady) throw new Error('reader_lab_progress_owner_unavailable')
    const config = this.readerLabInitialConfig(work, unit)
    if (config === null) return 0
    return this.readerSessionStore.restorePageIndex(config)
  }

  private readerTrackerCoordinator(): ReaderTrackerProgressCoordinator {
    if (this.readerTrackerProgress === undefined) {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      this.readerTrackerProgress = new ReaderTrackerProgressCoordinator(this.readerSessionStore,
        new TrackerProgressSyncService(context))
    }
    return this.readerTrackerProgress
  }


  private observeReaderTrackerProgress(progress: ReadingProgress): void {
    if (!this.readerOpen || !this.readerSessionPersistenceReady ||
      progress.comicId !== this.readerSessionConfig.comicId || progress.chapterId !== this.readerSessionConfig.chapterId) return
    void this.cleanupService().observe(this.getUIContext().getHostContext() as common.UIAbilityContext, progress)
      .catch((error: Error): void => { DiagnosticLogger.exception('downloads', 'read_cleanup_record_failed', error) })
    const source = this.activeSourceReaderRequest
    const chapters = source?.comicId === progress.comicId ? source.chapters : undefined
    const chapter = chapters === undefined ? undefined : findObservedChapter(chapters, progress.chapterId,
      this.observedSourceChapter, (row: ReaderChapterDescriptor): string => row.id)
    const number = chapter?.chapterNumber ?? this.libraryStore.trackerChapterNumber(progress.comicId, progress.chapterId)
    // ReaderSessionConfig replaces its picker order. Hold the raw version
    // observed here until the local flush, even if a new catalog arrives.
    this.readerTrackerCoordinator().observe(progress, UIUtils.getTarget(this.readerSessionConfig.chapterIds),
      number, 'published')
  }

  private observeReadingPages(comicId: string, chapterId: string, pages: number[]): void {
    if (this.continuationRuntime.continuedAway || !this.readerSessionPersistenceReady ||
      this.privateContinuationSession(comicId) ||
      comicId !== this.readerSessionConfig.comicId ||
      chapterId !== this.readerSessionConfig.chapterId ||
      this.incognito.isSourceEnabled(this.readerSessionConfig.sourceRuntimeId)) return
    this.syncReadingSessionActivity()
    this.readingStatisticsRecorder.observePages(comicId, chapterId, pages)
    if (pages.length > 0) this.beginReadingFootprint(comicId, chapterId)
  }

  private persistReaderLabObserved(position: ReaderObservedPosition,
    column: 'odd_left' | 'even_left'): void {
    if (this.continuationRuntime.continuedAway || !this.readerSessionPersistenceReady ||
      this.privateContinuationSession(position.anchor.unit.work) ||
      position.anchor.unit.scope !== 'koma-local') return
    const anchor = position.anchor
    const current = this.readerSessionConfig
    // The active route only reads the exact page ID and page count here.
    // Catalog consumers still receive detached configs with their full arrays.
    const config = current.comicId === anchor.unit.work && current.chapterId === anchor.unit.unit && current.totalPages > 0
      ? current : this.readerLabInitialConfig(anchor.unit.work, anchor.unit.unit)
    // The reader still advances its live page index, so paging and crossing
    // chapters work while the last recorded position and history stay intact.
    if (config === null || this.incognito.isSourceEnabled(config.sourceRuntimeId)) return
    if (config.chapterId !== anchor.unit.unit || config.totalPages !== position.pageCount ||
      anchor.sourceIndexHint < 0 || anchor.sourceIndexHint >= config.totalPages) return
    const index = anchor.sourceIndexHint
    const progress: ReadingProgress = {
      comicId: config.comicId,
      chapterId: config.chapterId,
      pageId: getReaderSessionPageId(config, index),
      pageIndex: index,
      totalPages: config.totalPages,
      progressRatio: (index + 1) / config.totalPages,
      completed: position.terminalSourceDisplayed,
      updatedAt: Date.now(),
      columnMode: column,
    }
    // Incognito writes progress into its memory overlay so resume works, but
    // cross-device sync and tracker observation stay suppressed.
    // A route can change without a chapter change (a new OPDS search).
    // Queue the locator only on first display, never while fetching pages.
    const remote = this.readerLocation(config)
    const locationChanged = this.displayedRemoteLocation !== remote ||
      this.displayedRemoteChapter !== progress.chapterId
    let location: RemoteReadHistoryEntry | undefined = undefined
    if (locationChanged && remote && (remote.chapterId === progress.chapterId || remote.kind === 'kavita')) {
      location = copyRemoteReadHistoryEntry(remote)
      if (location) {
        location.chapterId = progress.chapterId
        location.chapterTitle = config.chapterTitle || remote.chapterTitle
      }
    } else if (locationChanged && !this.incognito.enabled && progress.comicId.startsWith('suwayomi:')) {
      const work = this.readerComicForOpen(progress.comicId)
      if (work?.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE && work.remoteServerId && work.remoteResourceId) {
        location = { kind: 'suwayomi', comicId: progress.comicId, chapterId: progress.chapterId,
          serverId: work.remoteServerId, resourceId: work.remoteResourceId, title: work.title,
          chapterTitle: config.chapterTitle }
      }
    }
    this.readerSessionStore.saveProgress(progress, config.chapterTitle, location)
    this.displayedRemoteLocation = remote
    this.displayedRemoteChapter = progress.chapterId
    if (!this.incognito.enabled) {
      appDeviceSync.observeReading(progress)
      if (this.readerOpen) this.observeReaderTrackerProgress(progress)
    }
    // Keep page persistence live, but do not rebuild the covered shelf/history
    // and full chapter catalog on every page crossing. Reader close publishes
    // the saved state; a detail destination also refreshes in onShown.
    if (!this.isReaderRouteVisible()) this.readerProgressRevision += 1
  }

  private onBackupRestored(): void {
    this.readingStatisticsRecorder.reset()
    this.readingFootprint = undefined
    this.displayedRemoteLocation = undefined
    this.displayedRemoteChapter = ''
    setCachedLibraryChapterUpdates(undefined)
    appSourcePackageManagerCache.invalidate()
    this.catalogFilters.invalidate()
    void this.catalogFilters.prepare(this.getUIContext().getHostContext() as common.UIAbilityContext)
      .catch((): void => { DiagnosticLogger.warn('source_catalog', 'filters_load_failed', 'phase=restore') })
    this.readerTrackerProgress?.resetAfterRestore()
    this.ensureLibraryPersistenceService()?.restoreForLaunch(this.savedShelfCategory())
    new TrackerPreferencesStore(this.getUIContext().getHostContext() as common.UIAbilityContext).invalidateMappingSnapshot()
    this.libraryPageUpdates.preferencesRevision += 1
    void synchronizeBackgroundMaintenance(this.getUIContext().getHostContext() as common.UIAbilityContext)
      .catch((error: Error): void => { DiagnosticLogger.exception('maintenance', 'restore_schedule_failed', error) })
    this.applicationSettingsRestoreRevision += 1
    this.readerProgressRevision += 1
    this.refreshLibrarySnapshot()
    this.resumeAutomaticDownloadQueue()
    this.loadLibraryChapterUpdateHistory(this.getUIContext().getHostContext() as common.UIAbilityContext)
    this.syncReaderContinuationState()
  }

  private refreshMihonImport(): void {
    this.refreshLibrarySnapshot()
    this.resumeAutomaticDownloadQueue()
    this.refreshReadingPresentation()
  }

  private onMihonImported(): void {
    this.refreshMihonImport()
    this.queueMihonMatching()
  }

  private queueMihonMatching(sourceIds?: string[], directOnly: boolean = false): void {
    const service = new MihonImportService(this.getUIContext().getHostContext() as common.UIAbilityContext, this.libraryStore)
    this.mihonMatching = this.mihonMatching.then((): Promise<boolean> =>
      service.matchUnresolved(sourceIds, directOnly))
      .then((changed: boolean): void => {
      if (changed) this.refreshMihonImport()
    }).catch((error: Error): void => { DiagnosticLogger.exception('backup', 'mihon_background_match_failed', error) })
  }

  // A registry revision is a background matching signal, not completion of
  // the installation requested by this route. Resume on the committed row.
  private finishMihonRecovery(stack: NavPathStack, sourceId: string, route?: SourcePackageManagerRouteParam): void {
    const recovered = route?.onSourceRecovered
    if (route === undefined || recovered === undefined || route.recoverySourceId !== sourceId ||
      !sourceRuntimeEntryEnabled(this.sourceRegistry.lookup(sourceId).entry)) return
    const paths = stack.getAllPathName()
    const top = paths.length - 1
    if (paths[top] !== RouteName.SOURCE_PACKAGE_MANAGER) return
    const active = stack.getParamByIndex(top) as SourcePackageManagerRouteParam | undefined
    if (active?.onSourceRecovered !== recovered) return
    route.onSourceRecovered = undefined
    stack.pop(false)
    // Never wait for unrelated title searches. The ordinary open path can
    // resolve this single work directly from the newly installed manifest.
    void recovered().catch((error: Error): void => {
      DiagnosticLogger.exception('backup', 'mihon_recovery_failed', error)
    })
  }

  @Monitor('mihonSourceState.revision')
  private retryMihonAfterSourceChange(): void {
    if (!this.libraryPersistenceRestored) return
    const versions = new Map<string, string>()
    const changed: string[] = []
    // These keys only track matching inputs. Source display summaries also
    // normalize presentation and resolve package icons on the UI thread.
    for (const entry of this.sourceRegistry.list()) {
      if (!entry.enabled) continue
      const version = entry.manifestVersion + ':' + JSON.stringify(entry.mihonImport ?? null) + ':' + (entry.catalogOrigin ?? '')
      versions.set(entry.sourceId, version)
      if (version !== this.mihonSourceVersions.get(entry.sourceId)) changed.push(entry.sourceId)
    }
    const firstLoad = !this.mihonSourceVersionsLoaded
    this.mihonSourceVersionsLoaded = true
    this.mihonSourceVersions = versions
    if (changed.length > 0) this.queueMihonMatching(changed, firstLoad)
    const pending = this.pendingContinuationAfterSourceInstall
    if (pending !== undefined) {
      const lookup = this.sourceRegistry.lookup(pending.payload.sourceId)
      if (lookup.ok && lookup.entry !== undefined && sourceRuntimeEntryEnabled(lookup.entry)) {
        this.pendingContinuationAfterSourceInstall = undefined
        void this.restoreContinuedWork(pending).catch((error: Error): void => {
          DiagnosticLogger.exception('continuation', 'target_open_after_install_failed', error)
        })
      }
    }
  }

  private loadLibraryChapterUpdateHistory(context: common.UIAbilityContext): void {
    void new LibraryUpdateResultStore(context).loadChapterUpdateTimes()
      .then((): void => {
        this.libraryPageUpdates.mihonLink = undefined
        this.libraryPresentationPending = true
        if (!this.isReaderRouteVisible()) this.publishDeferredReaderBackgroundPresentation()
      })
      .catch((): void => { DiagnosticLogger.warn('library_updates', 'history_load_failed', 'phase=preferences') })
    this.refreshLibraryUpdateBadge(context)
  }

  private refreshLibraryUpdateBadge(context: common.UIAbilityContext): void {
    const revision = ++this.libraryUpdateBadgeRevision
    void new LibraryUpdateResultStore(context).hasUnseenChapterUpdates().then((unseen: boolean): void => {
      if (revision === this.libraryUpdateBadgeRevision) this.libraryUpdatesUnseen = unseen
    }).catch((): void => {})
  }

  private markLibraryUpdatesSeen(): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    void new LibraryUpdateResultStore(context).markChapterUpdatesSeen()
      .then((): void => { this.refreshLibraryUpdateBadge(context) }).catch((): void => {})
  }

  private openLibraryMangaDetail(comicId: ComicId, newInstance: boolean = false, transitionToken?: number,
    scope?: ReaderShelfScope): void {
    if (!this.canOpenLibraryComic(comicId)) return
    // Existing search rows can still refer to the imported ID after a
    // successful link has replaced the corresponding shelf entry.
    if (comicId.startsWith('mihon:')) {
      void this.openMihonImportedWork(comicId, false, false, undefined, scope)
      return
    }
    const comic = this.libraryStore.getComicSummary(comicId)
    if (comic === undefined) {
      return
    }
    const sourceId = comic.sourceRuntimeId?.trim() ?? ''
    const remoteMangaId = comic.remoteResourceId?.trim() ?? ''
    const params: MangaDetailRouteParam = sourceId.length > 0 && remoteMangaId.length > 0
      ? {
        mangaId: remoteMangaId,
        sourceId,
        sourceName: comic.sourceMetadata?.sourceName,
        initialManga: {
          id: remoteMangaId,
          sourceId,
          title: comic.title,
          coverUrl: comic.coverUri,
          url: comic.sourcePath,
        },
      }
      : { mangaId: comic.id }
    params.shelfScope = scope
    params.transitionToken = transitionToken
    RouterHelper.pushMangaDetail(params, newInstance)
  }

  private openReaderMangaDetail(): void {
    const comicId = this.readerSessionConfig.comicId
    if (comicId.length === 0 || !this.isReaderRouteVisible()) {
      return
    }
    const sourceRequest = this.activeSourceReaderRequest
    if (sourceRequest !== undefined && sourceRequest.comicId === comicId) {
      const detailParam: MangaDetailRouteParam = {
        shelfScope: this.readerShelfScope,
        mangaId: sourceRequest.mangaId,
        sourceId: sourceRequest.sourceId,
        sourceName: sourceRequest.sourceName,
        initialManga: {
          id: sourceRequest.mangaId,
          sourceId: sourceRequest.sourceId,
          title: sourceRequest.title,
          coverUrl: sourceRequest.coverUri,
          url: sourceRequest.mangaUrl,
        },
      }
      this.appPathStack.pushPath({
        name: RouteName.MANGA_DETAIL,
        param: detailParam,
      }, true)
      return
    }
    const comic = this.libraryStore.getComicSummary(comicId)
    const routes = this.appPathStack.getAllPathName()
    const belowReader = routes[routes.length - 2]
    const privateBrowse = belowReader === RouteName.KOMGA_BROWSE || belowReader === RouteName.KAVITA_BROWSE ||
      belowReader === RouteName.SUWAYOMI_BROWSE || belowReader === RouteName.WEBDAV_BROWSE || belowReader === RouteName.OPDS_BROWSE
    if (comic === undefined && (this.activeReaderComicSnapshot?.id === comicId ||
      privateBrowse)) {
      // The original private browse page is still below Reader. Retire Reader
      // through its normal persistence/system-bar close before returning there.
      this.closeReader()
      return
    }
    const sourceId = comic?.sourceRuntimeId?.trim() ?? ''
    const remoteMangaId = comic?.remoteResourceId?.trim() ?? ''
    const detailParam: MangaDetailRouteParam = sourceId.length > 0 && remoteMangaId.length > 0
      ? {
        mangaId: remoteMangaId,
        sourceId,
        sourceName: comic?.sourceMetadata?.sourceName,
        initialManga: {
          id: remoteMangaId,
          sourceId,
          title: comic?.title ?? this.readerSessionConfig.title ?? comicId,
          coverUrl: comic?.coverUri,
          url: comic?.sourcePath,
        },
      }
      : { mangaId: comic?.id ?? comicId }
    detailParam.shelfScope = this.readerShelfScope
    this.appPathStack.pushPath({ name: RouteName.MANGA_DETAIL, param: detailParam }, true)
  }

  private openImport(): void {
    this.importMenuShown = true
  }

  private showLocalImportLoading(): void {
    if (this.closeLocalImportDialog !== undefined) return
    try {
      const prompt = this.getUIContext().getPromptAction()
      let dialogId: number = -1
      const close = (): void => {
        this.closeLocalImportDialog = undefined
        if (dialogId >= 0) {
          try { prompt.closeCustomDialog(dialogId) } catch (_error) {}
        }
      }
      this.closeLocalImportDialog = close
      void prompt.openCustomDialog(komaLoadingDialogOptions({
        builder: () => { this.OperationLoading($r('app.string.import_feedback_busy')) },
        alignment: DialogAlignment.Center,
        autoCancel: false,
        onWillDismiss: (_action: DismissDialogAction): void => {},
      })).then((id: number): void => {
        if (this.closeLocalImportDialog === close) dialogId = id
        else prompt.closeCustomDialog(id)
      }).catch((): void => {
        if (this.closeLocalImportDialog === close) this.closeLocalImportDialog = undefined
      })
    } catch (_error) {
      // Picker and storage completion are independent of the prompt window.
      this.closeLocalImportDialog = undefined
    }
  }

  private finishLocalImport(): void {
    this.closeLocalImportDialog?.()
    this.localImportInProgress = false
    this.runLegacyZipImportMigration()
  }

  private async startArchiveImport(): Promise<void> {
    if (this.localImportInProgress) return
    this.localImportInProgress = true
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      const result = await this.localImportCoordinator.pickAndImportArchives(
        context, (comic: Comic): Promise<void> => this.persistLocalImport(comic), () => this.showLocalImportLoading(),
        (count: number) => this.confirmArchiveImport(count))
      const succeededCount = result.succeededCount
      const failedCount = result.failedCount
      if (succeededCount === 0 && failedCount === 0) return
      if (succeededCount > 0) this.showImportedWorks()
      if (failedCount === 0) {
        this.showToast(AppStrings.format('import_feedback_success', succeededCount))
      } else if (succeededCount === 0) {
        this.showToast(result.permissionFailureCount === failedCount ? AppStrings.get('linked_archive_permission') :
          result.passwordRequiredCount === failedCount ? AppStrings.get('import_pdf_password_required') :
          AppStrings.format('import_feedback_failed_files', failedCount))
      } else {
        this.showToast(AppStrings.format('import_feedback_partial', succeededCount, failedCount))
      }
    } catch (error) {
      DiagnosticLogger.error('index', 'archive_import_failed', '[Import] step=archive_import_failed code=archive_import_failed')
      this.showToast(AppStrings.get('import_feedback_failed_file'))
    } finally {
      this.legacyZipImportMigration?.requestStorageCleanup()
      this.finishLocalImport()
    }
  }

  private async startImageImport(): Promise<void> {
    if (this.localImportInProgress) return
    this.localImportInProgress = true
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      const results = await this.localImportCoordinator.pickAndImportImages(context, 300, () => this.showLocalImportLoading())
      let succeededCount = 0
      let failedCount = 0
      for (const result of results) {
        if (result.status === 'succeeded') {
          succeededCount += 1
          await this.handleArchiveImportSucceeded(result.importResult.comic)
        } else {
          failedCount += 1
        }
      }
      if (results.length === 0) {
        return
      }
      if (failedCount === 0) {
        this.showToast(AppStrings.format('import_feedback_success', succeededCount))
      } else if (succeededCount === 0) {
        this.showToast(AppStrings.get('import_feedback_failed_images'))
      } else {
        this.showToast(AppStrings.format('import_feedback_partial', succeededCount, failedCount))
      }
    } catch (error) {
      DiagnosticLogger.error('index', 'image_import_failed', '[Import] step=image_import_failed code=image_import_failed')
      this.showToast(AppStrings.get('import_feedback_failed_images'))
    } finally {
      this.finishLocalImport()
    }
  }

  private async startFolderImport(): Promise<void> {
    if (this.localImportInProgress) return
    this.localImportInProgress = true
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      const results = await this.localImportCoordinator.pickAndScanFolders(context, 1, () => this.showLocalImportLoading())
      let importedCount = 0
      let checkedCount = 0
      let addedCount = 0
      let changedCount = 0
      let missingCount = 0
      let metadataChangedCount = 0
      let rejectedEntryCount = 0
      let failedCount = 0
      for (const result of results) {
        if (result.status === 'succeeded') {
          try {
            const persistResult = await this.confirmLocalFolderImport(result.scanResult, result.rootUri, true)
            if (persistResult === undefined) return
            importedCount += persistResult.importedCount
            checkedCount += persistResult.checkedCount
            addedCount += persistResult.addedCount
            changedCount += persistResult.changedCount
            missingCount += persistResult.missingCount
            metadataChangedCount += persistResult.metadataChangedCount
            rejectedEntryCount += persistResult.rejectedEntryCount
          } catch (error) {
            failedCount += 1
          }
          continue
        }
        failedCount += 1
      }
      if (results.length === 0) {
        return
      }
      if (importedCount > 0 && failedCount === 0 &&
        (addedCount > 0 || changedCount > 0 || metadataChangedCount > 0 || missingCount > 0 || rejectedEntryCount > 0)) {
        this.showToast(AppStrings.format('import_feedback_folder_rescan_done', addedCount, changedCount, metadataChangedCount, missingCount, rejectedEntryCount))
      } else if (importedCount > 0 && failedCount === 0) {
        this.showToast(AppStrings.format('import_feedback_success', importedCount))
      } else if (importedCount > 0) {
        this.showToast(AppStrings.format('import_feedback_partial', importedCount, failedCount))
      } else if (failedCount > 0) {
        this.showToast(AppStrings.get('import_feedback_folder_unavailable'))
      } else if (checkedCount > 0 && (missingCount > 0 || rejectedEntryCount > 0)) {
        this.showToast(AppStrings.format('import_feedback_folder_rescan_missing', missingCount, rejectedEntryCount))
      } else if (checkedCount > 0) {
        this.showToast(AppStrings.get('import_feedback_folder_rescan_unchanged'))
      } else {
        this.showToast(AppStrings.get('import_feedback_folder_empty'))
      }
    } catch (error) {
      DiagnosticLogger.error('index', 'folder_import_failed', '[Import] step=folder_import_failed code=folder_import_failed')
      this.showToast(AppStrings.get('import_feedback_folder_unavailable'))
    } finally {
      this.finishLocalImport()
    }
  }

  private async confirmArchiveImport(count: number): Promise<LocalArchiveImportChoice | undefined> {
    const original = await this.confirmImportChoice<boolean>((complete: (choice?: boolean) => void): void => {
      this.ArchiveConfirmation(count, complete)
    })
    if (original === undefined) return undefined
    if (!original) return {}
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    return { importOriginal: (uri: string): Promise<void> =>
      importLinkedArchive(context.cacheDir, uri, (comic: Comic) => this.persistLocalImport(comic)) }
  }

  @Builder
  private ArchiveConfirmation(count: number, complete: (choice?: boolean) => void) {
    LocalArchiveImportDialog({ count, complete })
  }

  private confirmImportChoice<T>(content: (complete: (choice?: T) => void) => void): Promise<T | undefined> {
    const prompt = this.getUIContext().getPromptAction()
    return new Promise<T | undefined>((resolve, reject) => {
      let dialogId = -1
      let finished = false
      const close = (): void => { if (dialogId >= 0) prompt.closeCustomDialog(dialogId) }
      const complete = (choice?: T): void => {
        if (finished) return
        finished = true
        resolve(choice)
      }
      void prompt.openCustomDialog(komaCustomDialogOptions({
        alignment: DialogAlignment.Center, autoCancel: true,
        builder: (): void => { content((choice?: T): void => { complete(choice); close() }) },
        onDidDisappear: (): void => { complete() },
      })).then((id: number): void => {
        dialogId = id
        if (finished) close()
      }).catch((error: Error): void => { reject(error) })
    })
  }

  @Builder
  private LocalFolderConfirmation(folderName: string, workCount: number, target: LocalFolderImportTarget,
    removedWorks: LocalFolderRemovedWork[], complete: (choice?: LocalFolderImportChoice) => void) {
    LocalFolderImportDialog({ folderName, workCount, categoryName: target.categoryName, linked: target.linked !== undefined,
      reuseCategory: target.existing !== undefined, removedWorks,
      onConfirm: complete, onCancel: (): void => { complete() } })
  }

  /** @throws 分类查询或导入保存失败时由调用入口反馈。 */
  private async confirmLocalFolderImport(scan: LocalLibraryFolderScanResult, rootUri: string,
    showLoading: boolean = false): Promise<LocalFolderImportPersistResult | undefined> {
    const persistence = this.ensureLibraryPersistenceService()
    if (persistence === undefined) throw new Error('Local import persistence unavailable')
    const folderName = scan.contract.rootName
    const target = resolveLocalFolderImport(this.libraryStore, persistence, rootUri, folderName)
    const linked = target.linked
    let categoryChoice: LocalFolderCategoryChoice | undefined
    let restore: LocalFolderRestoreSelection | undefined
    if (scan.series.length > 0 || linked !== undefined) {
      const removed: LocalFolderRemovedWork[] = linked === undefined ? [] : await removedLocalFolderWorks(persistence, scan, target.rootUri)
      if (showLoading) this.closeLocalImportDialog?.()
      const choice = await this.confirmImportChoice<LocalFolderImportChoice>((complete: (value?: LocalFolderImportChoice) => void): void => {
        this.LocalFolderConfirmation(folderName, scan.series.length, target, removed, complete)
      })
      if (choice === undefined) return undefined
      if (linked !== undefined) {
        restore = { categoryId: linked.id, relativePaths: choice.restorePaths }
      } else {
        categoryChoice = choice.linkCategory ? target.existing ?? target.categoryName : null
      }
    }
    if (showLoading) this.showLocalImportLoading()
    return this.handleLocalFolderImportSucceeded(scan, target.rootUri, categoryChoice, restore)
  }

  @Builder
  private ImportMenu() {
    Menu() {
      MenuItem({
        startIcon: $r('sys.symbol.doc_plaintext'),
        content: AppStrings.get('import_archive_title'),
      })
      .onClick(() => {
        this.importMenuShown = false
        void this.startArchiveImport()
      })

      MenuItem({
        startIcon: $r('sys.symbol.picture'),
        content: AppStrings.get('import_image_title'),
      })
      .onClick(() => {
        this.importMenuShown = false
        void this.startImageImport()
      })

      if (canImportLocalLibraryFolder()) {
        MenuItem({
          startIcon: $r('sys.symbol.folder'),
          content: AppStrings.get('import_folder_title'),
        })
        .onClick(() => {
          this.importMenuShown = false
          void this.startFolderImport()
        })
      }
    }
  }

  private sourceManagerOpening: boolean = false

  private openSettingsSecondary(routeName: string, stack: NavPathStack = this.appPathStack): void {
    if (routeName === RouteName.DOWNLOADS) {
      this.leaveSettingsModalFor((): void => { RouterHelper.pushDownloads() }, stack !== this.appPathStack)
      return
    }
    if (routeName !== RouteName.SOURCE_PACKAGE_MANAGER) {
      stack.pushPath({ name: routeName })
      return
    }
    if (this.sourceManagerOpening) return
    this.sourceManagerOpening = true
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    // Disk hydration finishes before the destination exists; a warm revisit
    // consumes the same ready snapshot, without another network check.
    void appSourcePackageManagerCache.prepare(context, connectLanguageState().effectiveLocale).then((): void => {
      if (stack !== this.appPathStack && stack !== this.settingsModalStack) return
      appSourcePackageManagerCache.revalidateInBackground(context)
      stack.pushPath({ name: routeName,
        param: { settingsSourceId: '', chrome: new SourceCatalogPageChrome() } as SourcePackageManagerRouteParam })
    }).finally((): void => { this.sourceManagerOpening = false })
  }

  private async openMihonImportedWork(comicId: string, resume: boolean = true, fromHistory: boolean = false,
    entry?: ReaderCardEntry, scope?: ReaderShelfScope): Promise<boolean> {
    let imported = this.libraryStore.getMihonImportWork(comicId)
    if (imported === undefined) return false
    let retryInstalled = false
    if (!imported.targetComicId) {
      const cache = this.sourcePackageManagerCache
      let source = mihonSourceCandidate(imported, this.sourceRegistry.list(), cache.indexEntries)
      if (source === undefined && cache.indexEntries.length === 0) {
        const request = ++this.sourceReaderOpenRequest
        const tab = this.selectedTab
        const path = this.appPathStack.getAllPathName().join('/')
        try {
          await cache.prepareMihonCatalog(this.getUIContext().getHostContext() as common.UIAbilityContext,
            this.languageState.effectiveLocale)
        } catch (error) {
          DiagnosticLogger.exception('backup', 'mihon_catalog_unavailable', error as Error)
        }
        if (request !== this.sourceReaderOpenRequest || tab !== this.selectedTab ||
          path !== this.appPathStack.getAllPathName().join('/') || !this.appForegroundState.active) return true
        imported = this.libraryStore.getMihonImportWork(comicId)
        if (imported === undefined) return true
        source = mihonSourceCandidate(imported, this.sourceRegistry.list(), cache.indexEntries)
      }
      if (!imported.targetComicId && source !== undefined && !source.enabled) {
        if (!resume) RouterHelper.pushMangaDetail({ mangaId: comicId, shelfScope: scope }, true)
        RouterHelper.promptMissingSourceRecovery(this.getUIContext(), source.id, source.name, true, async (): Promise<void> => {
          if (!resume) {
            const top = this.appPathStack.getAllPathName().length - 1
            const detail = this.appPathStack.getParamByIndex(top) as MangaDetailRouteParam | undefined
            if (detail?.mangaId !== comicId) return
            this.appPathStack.pop(false)
          }
          await this.openMihonImportedWork(comicId, resume, fromHistory, entry, scope)
        })
        return true
      }
      retryInstalled = source?.enabled === true && !imported.matchedSourceId && !imported.linkedWork
    }
    // An exact edition can show its detail immediately. Its successful catalog
    // load resolves the original progress with the same response.
    if (!imported.targetComicId && (retryInstalled || (resume ? fromHistory || imported.linkedWork !== undefined ||
      imported.matchedSourceId !== undefined : imported.linkedWork === undefined && imported.matchedSourceId !== undefined))) {
      this.closeHistoryResumeLoading()
      const generation = ++this.sourceReaderOpenRequest
      const tab = this.selectedTab
      const route = this.appPathStack.getAllPathName().join('/')
      const current = (): boolean => generation === this.sourceReaderOpenRequest && this.selectedTab === tab &&
        this.appPathStack.getAllPathName().join('/') === route && this.appForegroundState.active &&
        (!fromHistory || this.rootNavigation.visible)
      const timer = this.startHistoryResumeLoading(current,
        resume ? $r('app.string.history_resume_loading') : $r('app.string.manga_detail_loading_source'))
      try {
        const service = new MihonImportService(this.getUIContext().getHostContext() as common.UIAbilityContext, this.libraryStore)
        await service.retryFromHistory(comicId, current)
      } catch (error) {
        DiagnosticLogger.exception('backup', 'mihon_history_retry_failed', error as Error)
      } finally {
        if (this.historyResumeLoadingTimer === timer) this.closeHistoryResumeLoading()
      }
      if (!current()) return true
      const updated = this.libraryStore.getMihonImportWork(comicId)
      if (updated === undefined) {
        this.showToast(AppStrings.get('mihon_import_resume_failed'))
        return true
      }
      if (updated !== imported) {
        // The reader can open from the committed rows. Refresh the covered
        // list on its next appearance instead of rebuilding it during resume.
        this.libraryPageUpdates.mihonLink = undefined
        this.libraryPresentationPending = true
        this.queueReadingPresentation(updated.targetComicId === undefined ? [comicId] : [comicId, updated.targetComicId])
      }
      imported = updated
    }
    const target = imported.targetComicId
    const existing = target === undefined ? undefined : this.libraryStore.getComic(target)
    const progress = target === undefined ? undefined : this.readerSessionStore.getProgress(target)
    const paths = this.appPathStack.getAllPathName()
    const top = paths.length - 1
    const detail = paths[top] === RouteName.MANGA_DETAIL ?
      this.appPathStack.getParamByIndex(top) as MangaDetailRouteParam | undefined : undefined
    if (resume && (target !== undefined || imported.linkedWork !== undefined) &&
      (detail?.mangaId === comicId || detail?.sourceId === 'mihon:' + imported.work.sourceId &&
        detail.mangaId === (imported.work.url.trim() || comicId))) {
      this.appPathStack.pop(false)
    }
    if (existing !== undefined) {
      if (resume && progress !== undefined && existing.chapters.some((chapter: Chapter): boolean => chapter.id === progress.chapterId)) {
        await this.openReader(existing.id, progress.chapterId, 'resume', undefined, undefined, undefined, entry, undefined, scope)
      } else {
        const hasOriginalHistory = resume && (this.libraryStore.readMihonImport(comicId)?.work.history.length ?? 0) > 0
        if (resume && !hasOriginalHistory && existing.chapters.length > 0) {
          await this.openReader(existing.id, undefined, 'resume', undefined, undefined, undefined, entry, undefined, scope)
        } else {
          if (hasOriginalHistory) this.showToast(AppStrings.get('mihon_import_resume_chapter_unmatched'))
          this.openLibraryMangaDetail(existing.id, !resume, undefined, scope)
        }
      }
    } else if (imported.linkedWork !== undefined) {
      const work = imported.linkedWork
      const history = target === undefined ? undefined : this.readerSessionStore.getSourceHistoryForResume(target)
      const request = history !== undefined && history.chapterId === progress?.chapterId ?
        sourceReaderSessionRequestFromHistory(history) : undefined
      if (resume && request !== undefined) {
        await this.openSourceReader(request, 'resume', undefined, undefined, entry, 'snapshot', scope)
      } else if (detail?.sourceId !== work.sourceId || detail.mangaId !== work.id) {
        if (resume && target !== undefined) this.showToast(AppStrings.get('mihon_import_resume_chapter_unmatched'))
        RouterHelper.pushMangaDetail({ mangaId: work.id, sourceId: work.sourceId, initialManga: work, shelfScope: scope,
          mihonImportId: target === undefined ? comicId : undefined }, true)
      } else if (resume) {
        this.showToast(AppStrings.get(target === undefined ? 'mihon_import_resume_failed' : 'mihon_import_resume_chapter_unmatched'))
      }
    } else if (!resume) {
      RouterHelper.pushMangaDetail({ mangaId: comicId, shelfScope: scope }, true)
    } else {
      this.showToast(AppStrings.get('mihon_import_original_source_unmatched'))
      // A successful match removes the placeholder from the library. Retire
      // its detail route too when reading from it opened the matching flow.
      const fromDetail = paths[paths.length - 1] === RouteName.MANGA_DETAIL
      await this.openMangaMigration([comicId], fromDetail, true)
    }
    if (this.rootNavigation.visible && this.appPathStack.getAllPathName().length === 0) {
      this.publishDeferredReaderBackgroundPresentation()
    }
    return true
  }

  private async openMangaMigration(comicIds: string[], fromDetail: boolean, fromMihon: boolean = false,
    remote?: SuwayomiMigrationRequest): Promise<void> {
    if (this.migrationOpening || !comicIds.length) return
    this.migrationOpening = true
    const depth = this.appPathStack.size()
    const route = depth ? this.appPathStack.getParamByIndex(depth - 1) as Object | undefined : undefined
    const current = (): boolean => depth === this.appPathStack.size() &&
      (!depth || this.appPathStack.getParamByIndex(depth - 1) === route)
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      const provider: MangaMigrationProvider = remote
        ? await SuwayomiMigration.create(context, remote, (target: SuwayomiRoute, completed: boolean): void => {
          this.pushSuwayomi(target, undefined, completed)
        })
        : new LocalMangaMigration(context, comicIds, fromMihon, this.sourceRegistry, this.libraryStore,
          this.readerSessionStore, (): void => {
            this.onMangaDetailLibraryChanged()
            this.readerProgressRevision += 1
          }, this.ensureLibraryPersistenceService())
      const selectedSources = await provider.preferences.load()
      const matchOptions = await provider.preferences.loadOptions()
      if (!current()) return
      if (!provider.originals.length) throw new Error('migration_source_changed')
      const param: MangaMigrationRouteParam = { provider, comicIds, fromDetail, fromMihon, selectedSources, matchOptions }
      RouterHelper.ensureMigrationRouteChrome(param)
      this.appPathStack.pushPath({ name: RouteName.MANGA_MIGRATION, param })
    } catch (error) {
      if (!current()) return
      if ((error as Error).message === 'migration_source_changed') this.showToast(AppStrings.get('migration_source_changed'))
      else if (!remote || (error as Error).message === 'migration_preferences_load_failed') {
        this.showToast(AppStrings.get('migration_preferences_load_failed'))
      } else this.showToast(privateLibraryFailureMessage(error as Error, 'Suwayomi'))
    } finally { this.migrationOpening = false }
  }

  private removeMigratedDetail(replacementId?: ComicId): number | undefined {
    const removed = this.appPathStack.pop(false)
    if (removed?.name !== RouteName.MANGA_DETAIL) return undefined
    const token = (removed.param as MangaDetailRouteParam).transitionToken
    if (token !== undefined && replacementId !== undefined && this.selectedTab === TabIndex.LIBRARY &&
      this.appPathStack.size() === 0 && this.canOpenLibraryComic(replacementId) &&
      this.libraryStore.getComicSummary(replacementId) !== undefined) {
      const returnToken = MangaDetailTransitionCoordinator.prepareShelfReplacementReturn(token, replacementId)
      if (returnToken !== undefined) return returnToken
    }
    this.detailTransition.discardRouteContext(token)
    return undefined
  }

  private openSettingsPane(pane: SettingsPaneKey, rowKey?: string, fromHome: boolean = false, stack: NavPathStack = this.appPathStack): void {
    if ((pane === 'translation' || pane === 'llm-sources') && !this.membership.hasProAccess()) {
      this.showToast(AppStrings.get('membership_pro_required'))
      return
    }
    if (pane === 'backup' && rowKey === 'device-sync') {
      const param: DeviceSyncWebDavRouteParam = { chrome: new DeviceSyncWebDavChrome() }
      this.presentSettingsDestination(RouteName.DEVICE_SYNC, param, fromHome, param.chrome.scroller, stack)
      return
    }
    if (pane === 'backup' && rowKey === 'device-sync-webdav') {
      const param: DeviceSyncWebDavRouteParam = { chrome: new DeviceSyncWebDavChrome() }
      this.presentSettingsDestination(RouteName.DEVICE_SYNC_WEBDAV, param, fromHome, param.chrome.scroller, stack)
      return
    }
    if (pane === 'backup' && rowKey === 'device-sync-huawei') {
      const param: DeviceSyncWebDavRouteParam = { chrome: new DeviceSyncWebDavChrome() }
      this.presentSettingsDestination(RouteName.DEVICE_SYNC_HUAWEI, param, fromHome, param.chrome.scroller, stack)
      return
    }
    // Backup owns its configuration and task navigation; do not insert a
    // second settings directory whose entries all open the same home page.
    if (pane === 'backup') {
      const param: BackupManagementRouteParam = { searchTarget: rowKey ?? '', scroller: new Scroller() }
      this.presentSettingsDestination(RouteName.BACKUP_MANAGEMENT, param, fromHome, param.scroller, stack)
      return
    }
    if (pane === 'tracking') {
      this.presentSettingsDestination(RouteName.TRACKER_SETTINGS, { searchTarget: rowKey ?? '' } as SettingsSearchRouteParam, fromHome, undefined, stack)
      return
    }
    const routeParam: SettingsPaneRouteParam = { pane: pane, searchTarget: rowKey, scroller: new Scroller(),
      formTitleAction: new FormTitleActionState(),
      modelSourcesTitleAction: new ModelSourcesTitleAction() }
    this.presentSettingsDestination(RouteName.SETTINGS_PANE, routeParam, fromHome, routeParam.scroller, stack)
  }

  private presentSettingsDestination(name: string, param: Object, fromHome: boolean, scroller?: Scroller,
    stack: NavPathStack = this.appPathStack): void {
    // This decision belongs to the entry action. Keep an open sheet and its
    // scroll position through resizes and deeper navigation until dismissal.
    if (fromHome && usesWideSettingsHome(this.layoutSafeArea.windowWidthVp)) {
      if (this.settingsModalDestination !== undefined) return
      this.settingsModalDestination = { name, param, scroller: scroller ?? new Scroller() }
      this.settingsModalNavigation.open({ name: SETTINGS_MODAL_HOME, param: this.settingsModalDestination })
      this.appPathStack.pushPath({ name: SETTINGS_MODAL_ROUTE }, false)
    } else {
      stack.pushPath({ name, param })
    }
  }

  private canDismissSettingsModal(): boolean {
    return this.settingsModalDestination?.name !== RouteName.BACKUP_MANAGEMENT || !BackupRestoreActivity.isRestoring()
  }

  private handleSettingsModalBack(): boolean {
    // ArkUI delivers Back to the sheet before its inner Navigation on some
    // window modes. Forward it to the displayed destination when it has a parent.
    if (this.settingsModalStack.size() > 1) {
      this.backWithinSettingsModal()
      return true
    }
    return false
  }

  private openDeviceSyncOverview(stack: NavPathStack = this.appPathStack): void {
    const param: DeviceSyncWebDavRouteParam = { chrome: new DeviceSyncWebDavChrome() }
    stack.pushPath({ name: RouteName.DEVICE_SYNC, param })
  }

  private openDeviceSyncWebDav(stack: NavPathStack = this.appPathStack): void {
    const param: DeviceSyncWebDavRouteParam = { chrome: new DeviceSyncWebDavChrome() }
    stack.pushPath({ name: RouteName.DEVICE_SYNC_WEBDAV, param })
  }

  private openDeviceSyncHuaweiCloud(stack: NavPathStack): void {
    const param: DeviceSyncWebDavRouteParam = { chrome: new DeviceSyncWebDavChrome() }
    stack.pushPath({ name: RouteName.DEVICE_SYNC_HUAWEI, param })
  }

  private openDeviceSyncConnection(stack: NavPathStack = this.appPathStack): void {
    const param: DeviceSyncConnectionRouteParam = { chrome: new DeviceSyncWebDavChrome(),
      titleKey: appDeviceSync.view.configured ? 'device_sync_edit' : 'device_sync_configure' }
    stack.pushPath({ name: RouteName.DEVICE_SYNC_CONNECTION, param })
  }

  private openDeviceSyncReview(groups: SyncGroup[], reason: DeviceSyncReviewReason,
    stack: NavPathStack = this.appPathStack): void {
    const param: DeviceSyncReviewRouteParam = { chrome: new DeviceSyncWebDavChrome(), groups, reason }
    stack.pushPath({ name: RouteName.DEVICE_SYNC_REVIEW, param })
  }

  private changeSelectedTab(index: number): void {
    const previous = this.selectedTab
    if (previous === index) return
    // Finish updating the HDS title before the content animation starts.
    // Otherwise a reused button gaining a badge can intercept both taps (#426).
    try {
      UIUtils.applySync((): void => { this.selectedTab = index })
    } catch (error) {
      this.selectedTab = index
      DiagnosticLogger.exception('navigation', 'tab_selection_sync_failed', error as Error)
      return
    }
    if (this.rootTabsMounted && this.rootNavigation.visible) {
      this.rootTabMotion.switchTo(this.getUIContext(), previous, index)
    }
  }

  private selectRootTab(index: number): void {
    this.leaveLibrarySelection(index)
    this.changeSelectedTab(index)
    this.rootNavigation.libraryTabActive = index === TabIndex.LIBRARY
    this.tabController.changeIndex(index)
  }

  private leaveLibrarySelection(nextTab: number): void {
    if (this.selectedTab === TabIndex.LIBRARY && nextTab !== TabIndex.LIBRARY) {
      this.libraryTitleBar.cancelSelection()
    }
    if (this.selectedTab === TabIndex.BROWSE && nextTab !== TabIndex.BROWSE) {
      this.setCatalogSearch(this.browseCatalogChrome, false)
    }
  }

  private settingsPaneFromParam(param: Object): SettingsPaneKey {
    const pane = (param as Record<string, string>)?.pane
    if (pane === 'appearance' ||
      pane === 'app-icon' ||
      pane === 'library' ||
      pane === 'grid-column-width' ||
      pane === 'reader' ||
      pane === 'services' ||
      pane === 'downloads' ||
      pane === 'tracking' ||
      pane === 'backup' ||
      pane === 'storage' ||
      pane === 'advanced' || pane === 'translation' || pane === 'llm-sources' || pane === 'chapter-order' || pane === 'text-ai' || pane === 'reader-presets' || pane === 'enhancement-models' ||
      pane === 'about' || pane === 'diagnostics') {
      return pane
    }
    return 'root'
  }

  private localImportCommitService?: LocalImportCommitService
  private legacyZipImportMigration?: LegacyZipImportMigration

  private ensureLocalImportCommitService(persistence: LibraryStorePersistenceService): LocalImportCommitService {
    if (this.localImportCommitService === undefined) {
      this.localImportCommitService = new LocalImportCommitService(this.libraryStore, persistence)
    }
    return this.localImportCommitService
  }

  private requestArchiveStorageCleanup(): void {
    this.legacyZipImportMigration?.requestStorageCleanup()
    this.runLegacyZipImportMigration()
  }

  @Monitor('readerOpen', 'readerClosing', 'readerRouteVisible', 'readerSessionLoading', 'appForegroundState.active')
  private runLegacyZipImportMigration(): void {
    if (!this.libraryUpdateReady || shouldSuppressKomaDeviceVerificationBackgroundSideEffects()) return
    const idle = (): boolean => !this.readerOpen && !this.readerClosing &&
      !this.readerRouteVisible && !this.readerSessionLoading && !this.localImportInProgress
    if (!idle()) return
    const persistence = this.ensureLibraryPersistenceService()
    if (persistence === undefined) return
    if (this.legacyZipImportMigration === undefined) {
      this.legacyZipImportMigration = new LegacyZipImportMigration(this.libraryStore, persistence,
        this.ensureLocalImportCommitService(persistence))
    }
    void this.legacyZipImportMigration.run(this.getUIContext().getHostContext() as common.UIAbilityContext, idle, (): void => {
      this.refreshLibrarySnapshot()
    })
  }

  private async handleArchiveImportSucceeded(comic: Comic): Promise<void> {
    await this.persistLocalImport(comic)
    this.showImportedWorks()
  }

  /** @throws 选择、核验或关联失败由当前作品详情反馈，原书架记录保持不变。 */
  private async relinkLocalArchive(previous: Comic): Promise<boolean> {
    if (!isLinkedArchive(previous) || this.localImportInProgress) return false
    this.localImportInProgress = true
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      const uris = await pickArchiveUris(context, 1)
      if (uris.length === 0) return false
      this.showLocalImportLoading()
      await importLinkedArchive(context.cacheDir, uris[0],
        (comic: Comic): Promise<void> => this.persistLocalImport(comic, previous), previous)
      this.refreshLibrarySnapshot([previous.id])
      return true
    } finally {
      this.finishLocalImport()
    }
  }

  private async persistLocalImport(comic: Comic, replacing?: Comic): Promise<void> {
    const persistenceService = this.ensureLibraryPersistenceService()
    if (persistenceService === undefined) throw new Error('Local import persistence unavailable')
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      const released = await this.ensureLocalImportCommitService(persistenceService).commit(comic, context, replacing,
        (work: Comic): Promise<string> => managedLocalArchiveHash(context, work))
      if (released !== undefined) await releaseLinkedArchive(released)
    } catch (error) {
      DiagnosticLogger.exception('index', 'persist_imported_comic_failed', error as Error)
      throw error as Error
    }
    if (comic.sourceKind === ComicSourceKind.LOCAL_ARCHIVE &&
      (isLinkedArchive(comic) || isPdfArchivePath(comic.sourcePath) || isEpubArchivePath(comic.sourcePath))) {
      this.queueImportedCovers([comic.id], persistenceService)
    }
  }

  private showImportedWorks(): void {
    try {
      this.refreshLibrarySnapshot()
      this.selectRootTab(TabIndex.LIBRARY)
    } catch (error) {
      DiagnosticLogger.exception('local_import', 'publish_imported_works_failed', error as Error)
    }
  }

  private queueImportedCovers(ids: string[], persistence: LibraryStorePersistenceService): void {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      this.localImportedCovers.enqueue(ids, this.libraryStore, persistence, context.filesDir, context.cacheDir,
        (changed: string[]): void => {
          if (!this.isReaderRouteVisible()) this.libraryPageUpdates.publishWorkCovers(changed)
          else changed.forEach((id: string): void => { this.pendingImportedCoverIds.add(id) })
        })
    } catch (error) {
      DiagnosticLogger.exception('local_import', 'schedule_imported_covers_failed', error as Error)
    }
  }

  private queueScannedFolderCovers(scan: LocalLibraryFolderScanResult, rootUri: string,
    persistence: LibraryStorePersistenceService): void {
    try {
      this.collectScannedFolderCovers(scan, rootUri, persistence)
    } catch (_error) {
      DiagnosticLogger.warn('local_import', 'folder_cover_schedule_failed', 'Unable to queue folder covers')
    }
  }

  /** @throws 读取作品失败时由封面队列入口记录，不改变已完成的导入。 */
  private collectScannedFolderCovers(scan: LocalLibraryFolderScanResult, rootUri: string,
    persistence: LibraryStorePersistenceService): void {
    const archivePaths = new Set<string>()
    for (const series of scan.series) {
      const chapter = folderArchiveCoverChapter(series)
      if (chapter !== undefined) archivePaths.add(localLibraryFolderUri(rootUri, chapter.relativePath))
    }
    if (archivePaths.size === 0) return
    const comics = localLibraryFolderComicsForRoot(this.libraryStore, rootUri)
    const ids = comics.filter((comic: Comic): boolean =>
      archivePaths.has(localFolderArchiveCoverChapter(comic)?.sourcePath ?? '')).map((comic: Comic): string => comic.id)
    this.queueImportedCovers(ids, persistence)
  }

  private async handleLocalFolderImportSucceeded(scanResult: LocalLibraryFolderScanResult,
    rootUri: string, categoryChoice?: LocalFolderCategoryChoice, restore?: LocalFolderRestoreSelection): Promise<LocalFolderImportPersistResult> {
    const persistence = this.ensureLibraryPersistenceService()
    if (persistence === undefined) throw new Error('Local import persistence unavailable')
    const startedAt = Date.now()
    const result = await BackupRestoreActivity.runWrite(() => {
      const catalog = localLibraryFolderImportCatalog(this.libraryStore, rootUri, restore === undefined)
      rootUri = catalog.rootUri
      return this.commitLocalFolderScan(scanResult, catalog, persistence, categoryChoice, restore)
    })
    DiagnosticLogger.info('local_import', 'folder_commit_complete',
      `works=${scanResult.series.length} written=${result.importedCount} elapsedMs=${Date.now() - startedAt}`)
    if (result.importedCount > 0) this.showImportedWorks()
    this.queueScannedFolderCovers(scanResult, rootUri, persistence)
    return result
  }

  private async commitLocalFolderScan(scanResult: LocalLibraryFolderScanResult,
    catalog: LocalFolderImportCatalog, persistenceService: LibraryStorePersistenceService,
    categoryChoice?: LocalFolderCategoryChoice, restore?: LocalFolderRestoreSelection): Promise<LocalFolderImportPersistResult> {
    const rootUri = catalog.rootUri
    let importedCount = 0
    let checkedCount = scanResult.series.length
    let addedCount = 0
    let changedCount = 0
    let missingCount = 0
    let metadataChangedCount = 0
    let rejectedEntryCount = 0
    try {
      const previousKnownSeries = buildKnownLocalLibraryFolderSeriesFromComics(catalog.comics, rootUri)
      if (previousKnownSeries.length === 0) {
        importedCount = await upsertLocalLibraryFolderScanAndPersistLibraryStore(
          this.libraryStore,
          persistenceService,
          scanResult,
          rootUri,
          Date.now(),
          categoryChoice,
          restore,
        )
        rejectedEntryCount = scanResult.rejectedEntries.length
      } else {
        const result = await upsertLocalLibraryFolderRescanAndPersistLibraryStore(
          this.libraryStore,
          persistenceService,
          previousKnownSeries,
          scanResult,
          rootUri,
          [],
          Date.now(),
          categoryChoice,
          restore,
        )
        importedCount = result.upsertedCount
        checkedCount = result.summary.previousSeriesCount
        addedCount = result.summary.addedCount
        changedCount = result.summary.changedCount
        missingCount = result.summary.missingCount
        metadataChangedCount = result.summary.metadataChangedCount
        rejectedEntryCount = result.summary.rejectedEntryCount
        console.info('[Import] step=folder_rescan_persisted added=' + result.summary.addedCount +
          ' changed=' + result.summary.changedCount +
          ' metadata_changed=' + result.summary.metadataChangedCount +
          ' missing=' + result.summary.missingCount +
          ' rejected=' + result.summary.rejectedEntryCount +
          ' upserted=' + result.upsertedCount)
      }
    } catch (error) {
      DiagnosticLogger.exception('index', 'persist_imported_folder_failed', error as Error)
      throw error as Error
    }
    return {
      importedCount,
      checkedCount,
      addedCount,
      changedCount,
      missingCount,
      metadataChangedCount,
      rejectedEntryCount,
    }
  }

  private emptyLocalLibraryFolderRescanResult(rootCount: number): LocalLibraryFolderRescanActionResult {
    return {
      status: rootCount === 0 ? 'no_local_folders' : 'failed',
      rootCount,
      scannedRootCount: 0,
      reselectRequiredCount: 0,
      failedRootCount: 0,
      addedCount: 0,
      changedCount: 0,
      missingCount: 0,
      metadataChangedCount: 0,
      rejectedEntryCount: 0,
      upsertedCount: 0,
    }
  }

  private finalizeLocalLibraryFolderRescanResult(
    result: LocalLibraryFolderRescanActionResult,
  ): LocalLibraryFolderRescanActionResult {
    if (result.scannedRootCount > 0) {
      result.status = result.addedCount > 0 ||
        result.changedCount > 0 ||
        result.missingCount > 0 ||
        result.metadataChangedCount > 0
        ? 'updated'
        : 'unchanged'
    } else if (result.reselectRequiredCount > 0 && result.failedRootCount === 0) {
      result.status = 'reselect_required'
    } else {
      result.status = 'failed'
    }
    return result
  }

  private async rescanLocalLibraryFolders(comicId?: string, selectedRootUri?: string): Promise<LocalLibraryFolderRescanActionResult> {
    let targetComics: Comic[] = []
    if (selectedRootUri === undefined && comicId === undefined) {
      targetComics = this.libraryStore.listComicSummariesByKind([ComicSourceKind.LOCAL_FOLDER])
    } else if (selectedRootUri === undefined && comicId !== undefined) {
      const targetComic = this.libraryStore.getComic(comicId)
      if (targetComic !== undefined) {
        targetComics.push(targetComic)
      }
    }
    const rootUris = selectedRootUri === undefined ? localLibraryFolderRootUrisFromComics(targetComics) : [selectedRootUri]
    const result = this.emptyLocalLibraryFolderRescanResult(rootUris.length)
    if (rootUris.length === 0) {
      return result
    }
    const persistenceService = this.ensureLibraryPersistenceService()
    if (persistenceService === undefined) {
      result.failedRootCount = rootUris.length
      return result
    }
    for (const rootUri of rootUris) {
      const runtimeResult = await this.localImportCoordinator.rescanPersistedFolder(rootUri)
      if (runtimeResult.status === 'reselect_required') {
        result.reselectRequiredCount += 1
        continue
      }
      const scanResult = runtimeResult.scanResult
      if (runtimeResult.status !== 'succeeded' || scanResult === undefined) {
        result.failedRootCount += 1
        continue
      }
      try {
        const previousKnownSeries = buildKnownLocalLibraryFolderSeriesFromComics(
          localLibraryFolderComicsForRoot(this.libraryStore, rootUri),
          rootUri,
        )
        if (previousKnownSeries.length === 0 && selectedRootUri === undefined) {
          result.failedRootCount += 1
          continue
        }
        const persisted = await BackupRestoreActivity.runWrite(() => {
          if (selectedRootUri !== undefined && linkedLocalFolderCategory(this.libraryStore, persistenceService, rootUri) === undefined) {
            throw new Error('local_folder_category_changed')
          }
          return upsertLocalLibraryFolderRescanAndPersistLibraryStore(
            this.libraryStore, persistenceService, previousKnownSeries, scanResult, rootUri)
        })
        result.scannedRootCount += 1
        result.addedCount += persisted.summary.addedCount
        result.changedCount += persisted.summary.changedCount
        result.missingCount += persisted.summary.missingCount
        result.metadataChangedCount += persisted.summary.metadataChangedCount
        result.rejectedEntryCount += persisted.summary.rejectedEntryCount
        result.upsertedCount += persisted.upsertedCount
        this.queueScannedFolderCovers(scanResult, rootUri, persistenceService)
      } catch (_error) {
        result.failedRootCount += 1
      }
    }
    if (result.upsertedCount > 0) {
      this.refreshLibrarySnapshot()
    }
    const finalized = this.finalizeLocalLibraryFolderRescanResult(result)
    console.info('[LocalFolderRescan] step=done roots=' + finalized.rootCount +
      ' scanned=' + finalized.scannedRootCount +
      ' reselect=' + finalized.reselectRequiredCount +
      ' failed=' + finalized.failedRootCount +
      ' added=' + finalized.addedCount +
      ' changed=' + finalized.changedCount +
      ' missing=' + finalized.missingCount)
    return finalized
  }

  private async handleRemoveComicRequested(comicId: ComicId): Promise<boolean> {
    const requestedComic = this.libraryStore.getComicSummary(comicId)
    const removable = isRemovableLocalComic(requestedComic)
    console.info(
      `[library-remove] requested found=${requestedComic !== undefined} removable=${removable}`
    )
    const persistenceService = this.ensureLibraryPersistenceService()
    if (persistenceService === undefined) {
      if (!removable) {
        console.info('[library-remove] result removed=false persistence=unavailable')
        return false
      }
      this.libraryStore.removeComic(comicId)
      this.refreshLibrarySnapshot([comicId])
      this.cleanupRemovedComicDownloads(comicId)
      console.info('[library-remove] result removed=true persistence=unavailable')
      return true
    }
    try {
      if (await removeComicAndPersistLibraryStore(this.libraryStore, persistenceService, comicId)) {
        this.refreshLibrarySnapshot([comicId])
        this.cleanupRemovedComicDownloads(comicId)
        if (requestedComic?.sourceKind === ComicSourceKind.LOCAL_ARCHIVE) this.requestArchiveStorageCleanup()
        if (requestedComic !== undefined && isLinkedArchive(requestedComic)) await releaseLinkedArchive(requestedComic.sourcePath)
        console.info('[library-remove] result removed=true persistence=available')
        return true
      } else {
        console.info('[library-remove] result removed=false persistence=available')
        return false
      }
    } catch (error) {
      DiagnosticLogger.error('index', 'persist_removed_comic_failed', '[Library] step=persist_removed_comic_failed code=library_persist_failed')
      throw error as Error
    }
  }

  private async handleRemoveComicsRequested(comicIds: ComicId[]): Promise<number> {
    const removableIds = comicIds.filter((comicId: ComicId): boolean => {
      return isRemovableShelfComic(this.libraryStore.getComicSummary(comicId))
    })
    console.info(`[library-remove] batch_requested count=${comicIds.length} removable=${removableIds.length}`)
    if (removableIds.length === 0) {
      console.info('[library-remove] batch_result removed=0')
      return 0
    }
    // A source favorite can be removed while its downloads remain usable,
    // matching the detail page's shelf toggle. Keep local cleanup separate.
    const localIds = new Set<ComicId>(removableIds.filter((comicId: ComicId): boolean =>
      isRemovableLocalComic(this.libraryStore.getComicSummary(comicId))))
    const persistenceService = this.ensureLibraryPersistenceService()
    if (persistenceService === undefined) {
      removableIds.forEach((comicId: ComicId) => {
        this.libraryStore.removeComic(comicId)
      })
      this.refreshLibrarySnapshot(removableIds)
      removableIds.forEach((comicId: ComicId) => {
        if (localIds.has(comicId)) this.cleanupRemovedComicDownloads(comicId)
      })
      console.info(`[library-remove] batch_result removed=${removableIds.length} persistence=unavailable`)
      return removableIds.length
    }
    try {
      const links = new Map<string, string>()
      localIds.forEach((id: ComicId): void => {
        const comic = this.libraryStore.getComicSummary(id)
        if (comic !== undefined && isLinkedArchive(comic)) links.set(id, comic.sourcePath)
      })
      const removedIds = await removeComicsAndPersistLibraryStore(this.libraryStore, persistenceService, removableIds)
      if (removedIds.length > 0) {
        this.refreshLibrarySnapshot(removedIds)
        removedIds.forEach((comicId: ComicId) => {
          if (localIds.has(comicId)) this.cleanupRemovedComicDownloads(comicId)
        })
        if (removedIds.some((comicId: ComicId): boolean => localIds.has(comicId))) this.requestArchiveStorageCleanup()
        for (const id of removedIds) {
          const uri = links.get(id)
          if (uri !== undefined) await releaseLinkedArchive(uri)
        }
      }
      console.info(`[library-remove] batch_result removed=${removedIds.length} persistence=available`)
      return removedIds.length
    } catch (error) {
      DiagnosticLogger.error('index', 'persist_removed_comics_failed', '[Library] step=persist_removed_comics_failed code=library_persist_failed')
      throw error as Error
    }
  }

  private cleanupRemovedComicDownloads(comicId: ComicId): void {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      void new ReaderPreferencesStore(context).copyBannerOverride(comicId, '', true).catch((): void => {
        DiagnosticLogger.warn('index', 'banner_choice_cleanup_failed', '[library-remove] banner_choice_cleanup_failed')
      })
      void ensureKomaContentStorageBase(context)
        .then(async (storageBase: string): Promise<number> => {
          const runtimeKey = komaRuntimeStorageKey(context)
          await OfflineDownloadService.ensureQueueInitialized(storageBase, runtimeKey)
          return new OfflineDownloadQueueStore(storageBase, runtimeKey).deleteComicDownloads(comicId)
        })
        .then((removedCount: number) => {
          console.info(`[library-remove] downloads_cleanup removed=${removedCount}`)
        })
        .catch((_error: Error) => {
          DiagnosticLogger.warn('index', 'downloads_cleanup_failed', '[library-remove] downloads_cleanup_failed reason=delete_downloads')
        })
    } catch (_error) {
      DiagnosticLogger.warn('index', 'downloads_cleanup_failed', '[library-remove] downloads_cleanup_failed reason=context_unavailable')
    }
  }

  private ensureLibraryPersistenceService(): LibraryStorePersistenceService | undefined {
    if (this.libraryPersistenceService !== undefined) {
      return this.libraryPersistenceService
    }
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    if (context === undefined || context.filesDir === undefined || context.filesDir.length === 0) {
      return undefined
    }
    this.libraryPersistenceService = new LibraryStorePersistenceService(
      this.libraryStore,
      new AppFilesLibraryStorePersistenceAdapter(context.filesDir),
      shelfCategorySnapshotReader(context)
    )
    return this.libraryPersistenceService
  }

  private savedShelfCategory(): string {
    try {
      return new LibraryFilterStore(this.getUIContext().getHostContext() as common.UIAbilityContext).loadSync().category
    } catch (_error) {
      return 'all'
    }
  }

  @Monitor('appForegroundState.revision', 'readerOpen', 'readerClosing', 'readerSessionLoading')
  private runForegroundAutomaticBackup(): void {
    if (!this.libraryUpdateReady || !this.appForegroundState.active ||
      this.readerOpen || this.readerClosing || this.readerSessionLoading ||
      shouldSuppressKomaDeviceVerificationBackgroundSideEffects()) return
    this.triggerAutomaticBackup(this.getUIContext().getHostContext() as common.UIAbilityContext)
  }

  private triggerAutomaticBackup(context: common.UIAbilityContext): void {
    if (this.automaticBackupPending) {
      return
    }
    this.automaticBackupPending = true
    const service = new BackupService(context)
    void service.ensureDefaultAutomaticBackupDirectory()
      .catch((error: Error): void => {
        DiagnosticLogger.exception('backup', 'automatic_default_directory_failed', error)
      })
      .then(() => service.runAutomaticLocalBackupIfDue(Date.now(), true,
        () => !this.readerOpen && !this.readerClosing && !this.readerSessionLoading))
      .then((result: BackupAutomaticRunResult) => {
        if (result.ran || result.failureCode !== undefined) this.backupSettingsRevision += 1
        if (result.ran) {
          console.info(`[Backup] step=app_open_auto_backup deleted=${result.deletedCount}`)
        } else if (result.failureCode !== undefined) {
          DiagnosticLogger.error('index', 'app_open_auto_backup_failed', `[Backup] step=app_open_auto_backup_failed code=${result.failureCode}`)
        } else {
          console.info('[Backup] step=auto_admission status=' + result.skippedReason)
        }
      })
      .catch((error: Error) => {
        if (error.message === 'backup_restore_busy') {
          console.info('[Backup] step=auto_admission status=restore_busy')
        } else {
          DiagnosticLogger.error('index', 'app_open_auto_backup_failed', '[Backup] step=app_open_auto_backup_failed code=backup_auto_export_failed')
        }
      })
      .finally(() => { this.automaticBackupPending = false })
  }

  private triggerPendingTrackerProgressSync(context: common.UIAbilityContext): void {
    if (this.pendingTrackerProgressChecked) {
      return
    }
    this.pendingTrackerProgressChecked = true
    void new TrackerProgressSyncService(context).retryPendingProgress(10)
      .then((summary: TrackerPendingProgressDrainSummary) => {
        if (summary.scannedCount > 0) {
          console.info('[TrackerSync] step=app_open_pending_progress scanned=' + summary.scannedCount +
            ' synced=' + summary.syncedCount +
            ' retained=' + summary.retainedCount +
            ' failed=' + summary.failedCount +
            ' skipped=' + summary.skippedCount)
        }
      })
      .catch((_error: Error) => {
        DiagnosticLogger.warn('index', 'app_open_pending_progress', '[TrackerSync] step=app_open_pending_progress status=failed reason=provider_failed')
      })
  }

  aboutToDisappear(): void {
    this.rootTabsMounted = false
    this.bottomBarScrollHideEnabled = false
    this.closeLocalImportDialog?.()
    this.localImportedCovers.clear()
    this.healthSchedulerMounted = false
    this.scheduleAutomaticSourceHealth()
    this.continuationReadyForRestore = false
    appReaderContinuation.attachSourceHandlers()
    this.detailTransition.reset()
    this.rootTabScrollers.forEach((scroller: Scroller): void => { this.tabController.unbindScroller(scroller) })
    if (this.bottomBarAnimationTimer !== -1) clearTimeout(this.bottomBarAnimationTimer)
    this.bottomBarAnimationTimer = -1
    this.cancelHistoryResume()
    this.readingConflictHold?.()
    this.readingConflictHold = undefined
    this.readingStatisticsRecorder.close()
    // HdsTabs owns the MiniBar through reader and detail navigation.
    this.miniBarEntry.readButtonBounds = undefined
    this.miniBarMotion.cancel()
    this.resumeMiniBarContent?.dispose()
    this.resumeMiniBarContent = undefined
    if (this.browseCatalogTitleBottom !== undefined && !this.browseCatalogTitleBottom.isDisposed()) {
      this.browseCatalogTitleBottom.dispose()
    }
    this.browseCatalogTitleBottom = undefined
    if (this.readerSessionPersistenceReady) this.readerSessionStore.flush()
    this.closeContinuationAwayDialog()
    this.libraryPrivacy.releaseContinuationPrivacy(this.readerSessionConfig.comicId)
    this.releaseReaderPrivateDetail()
    appReaderContinuation.publishActiveReading(undefined)
    this.automaticDownloads?.dispose()
    this.automaticDownloads = undefined
  }

  aboutToAppear(): void {
    // ArkUI can still report SMOOTH for all devices during ability creation.
    // Resolve in the root UI context before the shelf and its controls are built.
    this.appearanceState.materialLevelPreset = komaDeviceMaterialPreset()
    this.healthSchedulerMounted = true
    this.miniBarEntry.readButtonBounds = (): ReadButtonBounds | undefined => this.resumeMiniBarBounds()
    this.resumeMiniBarContent = new ComponentContent<ResumeMiniBarContentParams>(this.getUIContext(),
      wrapBuilder<[ResumeMiniBarContentParams]>(buildResumeMiniBarContent), this.resumeMiniBarParams())
    this.handleReaderLabLaunch()
    appReaderContinuation.attachSourceHandlers((): void => { this.handleSourceContinuedAway() })
    RouterHelper.setAppPathStack(this.appPathStack)
    RouterHelper.setReaderOpener((session?: ReaderSessionConfig): void => {
      this.openExternalReaderSession(session)
    })
    RouterHelper.consumePendingLaunchRoute()
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    chapterOrderLocalStore.configure(context.filesDir, (sourceId: string): string =>
      sourceSettingsFingerprint(appSourceSettingsStore.loadForSource(sourceId)))
    if (!this.readerSessionPersistenceReady) {
      this.reloadReaderSessionStore('app_appear')
    }
    appDeviceSync.attachPublisher((groups: SyncGroup[], readingComicIds?: string[], shelfEdits?: LibraryShelfSyncEdits): void => {
      if (groups.includes('shelf')) {
        if (shelfEdits === undefined) this.ensureLibraryPersistenceService()?.restoreForLaunch(this.savedShelfCategory())
        else applyLibraryShelfSyncEdits(context.filesDir, this.libraryStore, shelfEdits)
        this.refreshLibrarySnapshot()
        this.resumeAutomaticDownloadQueue()
      }
      if (groups.includes('reading')) this.refreshReadingPresentation(readingComicIds)
    })
    this.loadLibraryChapterUpdateHistory(context)
    configureSourceSettingsStore(context)
    configureSourceFilterPreferencesStore(context)
    void this.catalogFilters.prepare(context).catch((): void => {
      DiagnosticLogger.warn('source_catalog', 'filters_load_failed', 'phase=preferences')
    })
    if (this.sourceRegistry.count() === 0) {
      bootstrapSourceRuntimeAppRegistry(context)
    }
    // Publish saved package state for the first frame, including a saved
    // Browse tab. Network revalidation belongs to the first-frame follow-up.
    const sourcePackagesReady = appSourcePackageManagerCache.prepare(context, connectLanguageState().effectiveLocale)
      .then((): boolean => true)
      .catch((error: Error): boolean => {
        DiagnosticLogger.exception('source_index', 'startup_prepare_failed', error)
        return false
      })
    appSourceWebSessionStore.configure(context, this.sourceRegistry)
    if (!this.libraryPersistenceRestored) {
      this.libraryPersistenceRestored = true
      const persistenceService = this.ensureLibraryPersistenceService()
      if (persistenceService !== undefined) {
        try {
          const category = this.savedShelfCategory()
          const storage = this.getUIContext().getSharedLocalStorage()
          const initial = storage?.get<StartupShelf>(STARTUP_SHELF_KEY)
          if (initial !== undefined) storage?.delete(STARTUP_SHELF_KEY)
          const prepared = appDeviceSync.view.busy ? undefined : initial?.take(context.filesDir, category)
          persistenceService.restoreForLaunch(category, prepared)
          bindRemoteProgressLibrary((): LibraryStore => this.libraryStore)
          this.suwayomiSync = new SuwayomiSync(context)
          this.suwayomiSync.bind(!shouldSuppressKomaDeviceVerificationBackgroundSideEffects(),
            (comicId: string): void => { this.refreshReadingPresentation([comicId]) })
          void activateLocalLibraryFolderAccessForComics(this.libraryStore.listComicSummariesByKind([ComicSourceKind.LOCAL_FOLDER]))
            .then((summary) => {
              console.info('[LocalFolderAccess] step=restore_activate roots=' + summary.rootCount +
                ' activated=' + summary.activatedCount +
                ' reselect=' + summary.notPersistedCount +
                ' unsupported=' + summary.unsupportedCount +
                ' failed=' + summary.failedCount)
            })
            .finally(() => {
              this.refreshLibrarySnapshot()
              this.afterTwoFrames((): void => {
                this.libraryUpdateReady = true
                this.runLegacyZipImportMigration()
                this.retryMihonAfterSourceChange()
                if (!this.appForegroundState.active || komaDownloadVerificationWork()) this.resumeAutomaticDownloadQueue()
                this.runForegroundLibraryUpdate()
                this.runForegroundAutomaticBackup()
              })
            })
        } catch (error) {
          DiagnosticLogger.exception('index', 'restore_failed', error as Error)
        }
      }
    }
    this.afterTwoFrames((): void => {
      this.persistentReaderSessionStore?.finishStartupPositions()
      this.continuationReadyForRestore = true
      this.tryStartPendingContinuationTask()
      if (!shouldSuppressKomaDeviceVerificationBackgroundSideEffects()) {
        void connectDownloadCbzConversionQueue().startUpgradeMigration(context,
          (): boolean => !this.readerOpen && !this.readerSessionLoading)
      }
      void sourcePackagesReady.then((ready: boolean): void => {
        if (ready) appSourcePackageManagerCache.revalidateInBackground(context)
      })
      void Promise.all([prepareSourceHealth(context), new SourceBrowsePreferencesStore(context).load()])
        .catch((error: Error): void => { DiagnosticLogger.exception('source_health', 'startup_failed', error) })
        .then((): void => {
          this.healthSchedulerReady = true
          this.scheduleAutomaticSourceHealth()
        })
      ImageRuleStore.forContext(context).revalidateInBackground()
      if (!shouldSuppressKomaDeviceVerificationBackgroundSideEffects()) this.triggerPendingTrackerProgressSync(context)
    })
  }

  /** Let the current layout reach the first frame before starting optional work. */
  private afterTwoFrames(work: () => void): void {
    const ui = this.getUIContext()
    ui.postFrameCallback(new LibraryGridFrame((): void => {
      ui.postFrameCallback(new LibraryGridFrame(work))
    }))
  }

  private catalogUpdateCount(): number {
    void this.sourcePackageManagerCache.revision
    return this.sourcePackageManagerCache.visibleUpdateCount(this.catalogFilters.filters) + this.imageRuleState.updateCount
  }

  private hasInstalledCatalogSources(): boolean {
    void this.mihonSourceState.revision
    return this.sourceRegistry.count() > 0
  }

  @Monitor('mihonSourceState.revision')
  private closeEmptyCatalogSearch(): void {
    if (this.browseCatalogChrome.searchExpanded && !this.hasInstalledCatalogSources()) {
      this.setCatalogSearch(this.browseCatalogChrome, false)
    }
  }

  private browseTitleActions(): HdsNavigationMenuItemOptions[] {
    const count = this.catalogUpdateCount()
    const manage: HdsNavigationMenuItemOptions = {
      content: { label: AppStrings.get('route_source_package_manager_title'), icon: $r('sys.symbol.plus'),
        componentId: 'source-catalog-manage',
        action: (): void => { this.openSettingsSecondary(RouteName.SOURCE_PACKAGE_MANAGER) } },
    }
    if (count > 0) manage.badge = { count }
    return [
      { content: { label: AppStrings.get('source_catalog_search_placeholder'), icon: $r('sys.symbol.magnifyingglass'),
        componentId: 'source-catalog-search',
        action: (): void => { void this.toggleBrowseSourceSearch() } } },
      manage,
      { content: { label: AppStrings.get('common_filter'),
        action: (): void => { this.browseCatalogChrome.request('filters') } } },
      { content: { label: AppStrings.get(this.sourceHealthBatch.running ? 'source_health_stop' : 'source_health_action'),
        action: (): void => { this.browseCatalogChrome.request('healthCheck') } } },
    ]
  }

  private async toggleBrowseSourceSearch(): Promise<void> {
    await this.selectBrowseRootSection('sources')
    if (this.sourceBrowseState.rootSection === 'sources' && this.selectedTab === TabIndex.BROWSE && this.rootNavigation.visible) {
      this.setCatalogSearch(this.browseCatalogChrome, !this.browseCatalogChrome.searchExpanded)
    }
  }

  private async selectBrowseRootSection(section: BrowseRootSection): Promise<void> {
    if (section === this.sourceBrowseState.displayedRootSection) {
      await this.browseSectionWrite
      return
    }
    const request = ++this.browseSectionRequest
    // Commit the visible selection when the native drag ends. Ordered saves
    // still own the persisted selection and the rollback if the write fails.
    this.sourceBrowseState.pendingRootSection = section
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    const write = new SourceBrowsePreferencesStore(context).saveRootSection(section)
    this.browseSectionWrite = write.catch((): void => {})
    try {
      await write
    } catch (_error) {
      if (request === this.browseSectionRequest) this.showToast(AppStrings.get('source_catalog_filter_save_failed'))
    } finally {
      if (request === this.browseSectionRequest) {
        this.sourceBrowseState.pendingRootSection = undefined
        this.browseSectionWrite = undefined
      }
    }
  }

  private configureBrowsePrivateLibrary(key: PrivateBrowseSourceKey): void {
    switch (key) {
      case 'komga': this.openSettingsSecondary(RouteName.KOMGA_SERVER); return
      case 'kavita': this.openSettingsSecondary(RouteName.KAVITA_SERVER); return
      case 'suwayomi': this.openSettingsSecondary(RouteName.SUWAYOMI_SERVER); return
      case 'opds': this.openSettingsSecondary(RouteName.OPDS_SERVER); return
      case 'webdav': this.openSettingsSecondary(RouteName.WEBDAV_SERVER); return
    }
  }

  @Builder
  TabIcon(title: string, idx: number) {
    KomaTabIcon({
      title: title,
      idx: idx,
      selected: this.selectedTab === idx,
      bounce: this.tabBounces[idx],
      badgeCount: idx === TabIndex.BROWSE ? this.catalogUpdateCount() : 0,
    })
  }

  private popMangaDetail(param: MangaDetailRouteParam): void {
    if (!MangaDetailTransitionCoordinator.preparePop(this.getUIContext(), param.transitionToken,
      (systemAnimation: boolean): void => {
        this.appPathStack.pop(systemAnimation || this.isReaderDetailRouteVisible())
      }, this.mangaDetailReturnsToShelf())) {
      this.appPathStack.pop(this.isReaderDetailRouteVisible())
    }
  }

  private mangaDetailReturnsToShelf(): boolean {
    return this.selectedTab === TabIndex.LIBRARY && this.appPathStack.getAllPathName().length === 1
  }

  private ownsDetailTransition(param: MangaDetailRouteParam): boolean {
    return this.detailTransition.owns(param.transitionToken)
  }

  private readerBackdrop(owner?: Object): ReaderEntrySurface | undefined {
    const entry = this.readButtonTransition?.chrome
    if (entry instanceof ReaderCardEntry) return entry.owner === owner ? entry : undefined
    return owner === undefined && entry === this.miniBarEntry ? entry : undefined
  }

  private ownsReaderEntry(source: NavContentInfo, entry: ReaderEntrySurface): boolean {
    if (entry instanceof ReaderCardEntry && entry.owner !== undefined) return source.param === entry.owner
    if (entry instanceof ReaderCardEntry || entry === this.miniBarEntry) return source.index === -1 || !source.name
    return source.name === RouteName.MANGA_DETAIL && source.param !== undefined &&
      RouterHelper.ensureMangaDetailRouteChrome(source.param as MangaDetailRouteParam) === entry
  }

  private readerNavTransition(from: NavContentInfo, to: NavContentInfo,
    operation: NavigationOperation): NavigationAnimatedTransition | undefined {
    const flight = this.readButtonTransition
    if (flight !== undefined) {
      const opening = operation === NavigationOperation.PUSH && to.name === RouteName.READER
      const closing = operation === NavigationOperation.POP && from.name === RouteName.READER
      if ((opening || closing) && this.ownsReaderEntry(opening ? from : to, flight.chrome)) {
        // Navigation can still supply its ordinary POP here. Once the custom
        // transition has started, the retained entry is measured again.
        if (closing && flight.card && !flight.chrome.readButtonBounds?.()) return undefined
        return flight.transition(this.getUIContext(), opening, (run: () => void) => this.afterTwoFrames(run),
          !!this.entryPreview?.uri)
      }
    }
    if (operation !== NavigationOperation.PUSH || to.name !== RouteName.READER ||
      !this.readerRouteTransition.pending()) return undefined
    return this.readerRouteTransition.transition(this.getUIContext(), (_success: boolean): void => {})
  }

  private pageBookmarkAccess(work: string, detail?: MangaDetailRouteChromeState): boolean {
    if (!work || this.showPrivateRouteLock()) return false
    if (this.canOpenLibraryComic(work, detail)) return true
    const owner = this.activePrivateDetail()
    return owner !== undefined && this.libraryPrivacy.detailWork(owner) === work && this.libraryPrivacy.visibleDetail(owner)
  }

  private canSetReaderPageCover(work: string): boolean {
    return this.readerSessionConfig.comicId === work && !this.incognito.isSourceEnabled(this.readerSessionConfig.sourceRuntimeId) &&
      !this.incognito.enabled && this.canOpenLibraryComic(work) && this.libraryStore.getComic(work) !== undefined
  }

  private async setReaderPageCover(work: string, uri: string, current: () => boolean): Promise<boolean> {
    const baseline = this.libraryStore.getComic(work)
    const persistence = this.ensureLibraryPersistenceService()
    if (baseline === undefined || persistence === undefined || !current() || !this.canSetReaderPageCover(work)) return false
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    const original = copyComicShell(baseline)
    const cover = await copyCustomCover(context, uri)
    let committed = false
    try {
      const latest = this.libraryStore.getComic(work)
      if (!current() || !this.canSetReaderPageCover(work) || latest === undefined ||
        latest.customCoverUri !== original.customCoverUri || latest.enhancedCoverUri !== original.enhancedCoverUri) return false
      saveComicPersonalization(this.libraryStore, persistence, original, undefined, cover)
      committed = true
      this.refreshLibrarySnapshot()
      return true
    } finally {
      if (!committed) await discardUncommittedComicCover(context, cover)
    }
  }

  @Builder
  private ReaderDestination() {
    KomaReaderLabPage({
        onOpenTextAi: (): void => { this.openSettingsPane('text-ai') },
        request: this.sharedReaderRequest,
        productionEntry: true,
        bookmarkAccessible: this.pageBookmarkAccess(this.readerSessionConfig.comicId),
        bookmarkIncognito: this.incognito.isEnabledForSource(this.readerSessionConfig.sourceRuntimeId ?? ''),
        inputLocked: this.continuationRuntime.continuedAway,
        routeTransition: this.readerRouteTransition,
        readButtonTransition: this.readButtonTransition,
        closeRequestId: this.readerCloseRequestId,
        entryStage: this.readerEntryStage,
        catalogHost: this.sharedReaderCatalogHost,
        webChallenge: this.readerWebChallenge,
        onWebChallengeFinished: (request: ReaderSourceWebChallenge, verified: boolean): void => {
          this.finishReaderWebChallenge(request, verified)
        },
        entryPreviewUri: this.entryPreview?.uri ?? '',
        previewMatches: (): boolean => {
          const page = this.entryPreview
          const config = this.readerSessionConfig
          return page !== undefined && config.comicId === page.work && config.chapterId === page.chapter &&
            this.readerPageIndex === page.index && config.pageIds?.[page.index] === page.id
        },
        rememberPreview: (work: string, chapter: string, index: number, uri: string): void =>
          this.rememberReaderResume(work, chapter, index, uri),
        prepareInitial: async (): Promise<void> => { await this.readerPreparation },
        readInitialColumn: (work: string, unit: string): 'odd_left' | 'even_left' =>
          this.readReaderLabInitialColumn(work, unit),
        readInitialPage: (work: string, unit: string): number =>
          this.readerSessionConfig.comicId === work && this.readerSessionConfig.chapterId === unit
            ? this.readerPageIndex : this.readReaderLabInitialPage(work, unit),
        isChapterRead: (work: string, unit: string): boolean => this.readerSessionStore.isChapterRead(work, unit),
        canSetPageCover: (work: string): boolean => this.canSetReaderPageCover(work),
        setPageCover: (work: string, uri: string, current: () => boolean): Promise<boolean> => this.setReaderPageCover(work, uri, current),
        persistObserved: (position: ReaderObservedPosition, column: 'odd_left' | 'even_left'): void => {
          this.persistReaderLabObserved(position, column)
          if (!this.continuationRuntime.continuedAway &&
            position.anchor.unit.work === this.readerSessionConfig.comicId &&
            position.anchor.unit.unit === this.readerSessionConfig.chapterId &&
            position.anchor.sourceIndexHint >= 0 && position.anchor.sourceIndexHint < this.readerSessionConfig.totalPages) {
            this.readerPageIndex = position.anchor.sourceIndexHint
            this.continuationObservedPage = {
              comicId: position.anchor.unit.work, chapterId: position.anchor.unit.unit, pageIndex: position.anchor.sourceIndexHint,
            }
            this.syncReaderContinuationState()
          }
        },
        flushObserved: (): void => { if (this.readerSessionPersistenceReady) this.readerSessionStore.flush() },
        observeReadingPages: (work: string, chapter: string, pages: number[]): void => {
          this.observeReadingPages(work, chapter, pages)
        },
        onOpenMangaDetail: (_work: string): void => { this.openReaderMangaDetail() },
        onInstallServerSource: (key: ReaderUnitKey, current: () => boolean, managing: () => void): Promise<boolean> =>
          this.installReaderSource(key.work, key.unit, current, managing),
        recoveredServerPage: (config: ReaderSessionConfig): number => {
          const index = this.openPageIndexForSession(config, this.readerOpenIntent, true)
          this.readerOpenIntent = 'resume'
          return index
        },
        findNextBook: (work: string, current: () => boolean): Promise<ReaderNextBook | undefined> =>
          this.findNextBook(work, current),
        onNextBook: (work: string, next: ReaderNextBook): Promise<void> => this.continueNextBook(work, next),
        onWorkDisplayChange: (settings: ReaderDisplaySettings | null): void => {
          this.readerWorkDisplay = settings
        },
        onRouteVisibleChange: (visible: boolean): void => {
          this.readerRouteVisible = visible
          if (visible && this.isReaderRouteVisible()) {
            this.readerManagerReturn?.(true)
            this.readerManagerReturn = undefined
          }
          if (!visible) {
            this.readerRouteTransition.cancel()
            this.publishDeferredReaderBackgroundPresentation()
          }
        },
        onRouteDisappear: (): void => { this.finishReaderRouteClose() },
        onClose: (): void => { this.popReaderRouteAfterSystemBarRestore() },
      })
  }

  @Builder
  private SourceBrowseDestination(param: SourceBrowseRouteParam) {
    HdsNavDestination() {
      SourceBrowsePage({
        libraryStore: this.libraryStore, libraryRevision: this.libraryRevision,
        source: param.source,
        chrome: param.chrome,
        onSearchRequested: (source: SourceRuntimeRegistryInstalledSourceSummary) => {
          RouterHelper.pushSourceSearch({ source: source })
        },
        onMangaTap: (manga: SourceManga) => {
          const returnSearchFocus = this.detailSearchReturn(param.chrome)
          RouterHelper.pushMangaDetail({
            mangaId: manga.id, sourceId: manga.sourceId, initialManga: manga, returnSearchFocus,
          })
        },
      })
    }
    // A return recapture needs the destination's title and search along with its scrolling content.
    .id(param.chrome.transitionSurfaceId)
    .onDisAppear(() => {
      this.disposeSourceBrowseFieldContent(param.chrome)
    })
    .onShown(() => { param.chrome.resume() })
    .onHidden((reason: VisibilityChangeReason) => {
      param.chrome.hide(reason === VisibilityChangeReason.CONTENT_COVER)
      this.sourceBrowseMenu.close()
    })
    .titleBar(this.sourceBrowseTitleBarOpts(param))
    .dynamicHideTitleBar(this.compactDynamicHideTitleBar(true, false, param.chrome.focusedSearchFieldId.length > 0))
    .bindToScrollable([param.chrome.scroller])
  }

  @Builder
  private SourceRelatedDestination(param: SourceRelatedRouteParam) {
    HdsNavDestination() {
      SourceMangaGrid({ contentItemCount: param.manga.length }) {
        ForEach(param.manga, (manga: SourceManga) => {
          GridItem() {
            MangaGridItem({ manga,
              onMangaTap: (item: SourceManga): void => {
                RouterHelper.pushMangaDetail({ mangaId: item.id, sourceId: item.sourceId, initialManga: item }, true)
              },
            })
          }
          .padding({ bottom: ThemeConstants.SPACE_LG })
          .clip(false)
        }, (manga: SourceManga): string => manga.id)
      }
    }
    .titleBar(this.navDestTitleBarOpts(AppStrings.get('manga_detail_related')))
  }

  @Builder
  private SourceSearchDestination(param: SourceSearchRouteParam) {
    HdsNavDestination() {
      if (param.feed) {
        SourceSearchPage({ feed: param.feed, viewModel: param.feed.presentation, chrome: param.chrome, selectionMode: true,
          selectionFilters: SuwayomiSelectionFilters,
          onMangaTap: (manga: SourceManga): void => { param.onPreview?.(manga) },
          onMangaSelected: (manga: SourceManga): void => {
            this.appPathStack.pop(false)
            param.onMangaSelected?.(manga)
          },
        })
      } else if (param.source) {
        SourceSearchPage({
          libraryStore: this.libraryStore, libraryRevision: this.libraryRevision,
          source: param.source,
          chrome: param.chrome,
          selectionMode: param.onMangaSelected !== undefined,
          onMangaTap: (manga: SourceManga) => {
            RouterHelper.pushMangaDetail({ mangaId: manga.id, sourceId: manga.sourceId, initialManga: manga })
          },
          onMangaSelected: (manga: SourceManga) => {
            if (param.onMangaSelected !== undefined) {
              const onSelected = param.onMangaSelected
              this.appPathStack.pop(false)
              onSelected(manga)
            } else {
              RouterHelper.pushMangaDetail({ mangaId: manga.id, sourceId: manga.sourceId, initialManga: manga })
            }
          },
        })
      }
    }
    .onShown(() => { param.chrome.resume() })
    .onHidden((reason: VisibilityChangeReason) => { param.chrome.hide(reason === VisibilityChangeReason.CONTENT_COVER) })
    .titleBar(this.sourceSearchTitleBarOpts(param))
    .dynamicHideTitleBar(this.compactDynamicHideTitleBar(false, false, param.chrome.focusedSearchFieldId.length > 0))
    .bindToScrollable([param.chrome.scroller])
    .onDisAppear(() => {
      // A detail route only hides this destination. Dispose the cached title
      // field after the search route itself has genuinely left the stack.
      this.disposeSourceSearchFieldContent(param.chrome)
    })
  }

  @Builder
  private SearchDestination(param: SearchRouteParam) {
    HdsNavDestination() {
      if (param.privateShelf === true && !this.privateShelfSearchAllowed()) {
        this.PrivateRouteLock(param)
      } else {
        SearchPage({
          serverShelf: param.serverShelf,
          privateShelfAccess: param.privateShelf === true ? (): boolean => this.privateShelfSearchAllowed() : undefined,
          chrome: RouterHelper.ensureSearchRouteChrome(param),
          initialLibrarySource: param.librarySource,
          coverTarget: param.coverTarget,
          onApplyCover: (uri: string): boolean => this.isTopSearchRoute(param) && param.applyCover?.(uri) === true,
          onCoverCommitted: (): void => { if (this.isTopSearchRoute(param)) this.appPathStack.pop() },
          initialSourceFilter: param.sourceFilter,
          initialMatchMode: param.initialMatchMode,
          automaticallyOpenWebChallenge: param.automaticallyOpenWebChallenge ?? true,
          onOpenLibraryResult: (comicId: string) => {
            if (param.privateShelf === true && (!this.isTopSearchRoute(param) || !this.allowPrivateShelfWork(comicId))) return
            if (param.serverShelf) {
              const selected = param.serverShelf.frame?.store.getComicSummary(comicId)
              if (selected && this.isTopSearchRoute(param)) {
                this.pushSuwayomi({ screen: 'manga', expectedServerId: selected.remoteServerId,
                  mangaId: Number(selected.remoteResourceId),
                  onMangaChanged: (row: SuwayomiManga): void => {
                    void param.serverShelf?.acceptDetail(row).catch((): void => {
                      DiagnosticLogger.warn('suwayomi', 'shelf_recheck_failed', 'refresh on shelf return')
                    })
                  } })
              }
            } else this.openLibraryMangaDetail(comicId)
          },
          libraryStore: param.serverShelf?.frame?.store ?? this.libraryStore,
          libraryPageUpdates: this.libraryPageUpdates,
          libraryRevision: param.serverShelf?.revision ?? this.libraryRevision,
          libraryPersistenceService: param.serverShelf ? undefined : this.ensureLibraryPersistenceService(),
          onLibraryChanged: () => {
            this.refreshLibrarySnapshot()
          },
          onOpenKomgaResult: (routeParam: KomgaSeriesRouteParam) => {
            this.pushPrivateLibrary(RouteName.KOMGA_BROWSE, routeParam)
          },
          onOpenSuwayomiResult: (target: SuwayomiRoute): void => { this.pushSuwayomi(target) },
          onOpenKavitaResult: (routeParam: KavitaBrowseRouteParam) => {
            this.pushPrivateLibrary(RouteName.KAVITA_BROWSE, routeParam)
          },
          onOpenWebDavResult: (routeParam: WebDavBrowseRouteParam) => {
            this.pushPrivateLibrary(RouteName.WEBDAV_BROWSE, routeParam)
          },
          onOpenOpdsResult: (routeParam: OpdsBrowseRouteParam) => {
            this.pushPrivateLibrary(RouteName.OPDS_BROWSE, routeParam)
          },
        })
      }
    }
    .onShown(() => { RouterHelper.ensureSearchRouteChrome(param).setRouteVisibility(true) })
    .onHidden((reason: VisibilityChangeReason) => { RouterHelper.ensureSearchRouteChrome(param).setRouteVisibility(false, reason === VisibilityChangeReason.CONTENT_COVER) })
    .titleBar(this.searchTitleBarOpts(param))
    .hideTitleBar(param.privateShelf === true && !this.privateShelfSearchAllowed())
    .dynamicHideTitleBar(this.compactDynamicHideTitleBar(
      false,
      false,
      RouterHelper.ensureSearchRouteChrome(param).searchFocused ||
        (param.privateShelf === true && !this.privateShelfSearchAllowed()),
    ))
    .bindToScrollable([RouterHelper.ensureSearchRouteChrome(param).scroller])
    .onDisAppear(() => {
      this.disposeSearchFieldContent(RouterHelper.ensureSearchRouteChrome(param))
    })
  }

  private closeMigrationSearch(param: MangaMigrationSearchRouteParam): boolean {
    const top = this.appPathStack.getAllPathName().length - 1
    if (top < 0 || this.appPathStack.getParamByIndex(top) !== param) return false
    this.appPathStack.pop()
    return true
  }

  @Builder
  private MigrationSearchDestination(param: MangaMigrationSearchRouteParam) {
    HdsNavDestination() {
      SearchPage({ chrome: param.chrome, migrationSources: param.sourceIds, migrationCatalog: param.catalog,
        onMigrationShelfResults: param.onShelfResults, aliasBook: param.aliasBook,
        languageCode: param.languageCode, onOpenTextAi: param.onOpenTextAi,
        automaticallyOpenWebChallenge: !param.fromMihon,
        libraryStore: this.libraryStore, libraryRevision: this.libraryRevision,
        libraryPersistenceService: this.ensureLibraryPersistenceService(),
        onMangaSelected: (manga: SourceManga): void => {
          if (this.closeMigrationSearch(param)) param.onMangaSelected(manga)
        },
      })
    }
    .titleBar(this.migrationSearchTitleBarOpts(param.chrome, param.fromMihon, true, param.aliasBook !== undefined, (): void => {
      if (this.closeMigrationSearch(param)) param.onChooseSources()
    }))
    .dynamicHideTitleBar(this.compactDynamicHideTitleBar(false, false, param.chrome.searchFocused))
    .bindToScrollable([param.chrome.scroller])
    .onShown((): void => { param.chrome.setRouteVisibility(true) })
    .onHidden((reason: VisibilityChangeReason): void => { param.chrome.setRouteVisibility(false, reason === VisibilityChangeReason.CONTENT_COVER) })
    .onDisAppear((): void => { this.disposeSearchFieldContent(param.chrome) })
  }

  @Builder
  private AppDestination(name: string, param: Object) {
    if (MEMBERSHIP_ENABLED && name === RouteName.MEMBERSHIP_ACCOUNT) {
      HdsNavDestination() {
        MembershipAccountContent({
          onOpenAutomaticUpdates: () => { this.openSettingsPane('library', 'library-auto-update') },
          onOpenCloudBackup: () => { this.openSettingsPane('backup', 'backup-automatic') },
          onSignedOut: () => {
            const names = this.appPathStack.getAllPathName()
            if (names[names.length - 1] === RouteName.MEMBERSHIP_ACCOUNT) this.appPathStack.pop()
          },
        })
      }
      .titleBar(this.navDestTitleBarOpts(AppStrings.get('membership_account')))
    } else if (name === SETTINGS_MODAL_ROUTE) {
      HdsNavDestination() {
        KomaManagedSheet({ presentation: this.settingsModal,
          options: {},
          canDismiss: (): boolean => this.canDismissSettingsModal(),
          onBack: (): boolean => this.handleSettingsModalBack(),
          onClosed: (): void => { this.finishSettingsModalClose() } }) {
          this.SettingsModal()
        }
      }
      .mode(NavDestinationMode.DIALOG)
      .hideTitleBar(true)
      .backgroundColor(Color.Transparent)
      .onShown((): void => { this.settingsModal.open() })
    } else if (name === RouteName.COLLAPSING_CATEGORIES_LAB) {
      HdsNavDestination() {
        CollapsingCategoriesLabPage({
          topInset: this.layoutSafeArea.topAvoidHeight,
          onClose: () => { this.appPathStack.pop() },
        })
      }
      .hideTitleBar(true)
    } else if (name === 'ReaderLab') {
      KomaReaderLabPage({ request: param as ReaderLabRequest,
        onOpenTextAi: (): void => { this.openSettingsPane('text-ai') },
        catalogHost: this.createReaderLabCatalogHost(),
        readInitialColumn: (work: string, unit: string): 'odd_left' | 'even_left' => {
          return this.readReaderLabInitialColumn(work, unit)
        }, readInitialPage: (work: string, unit: string): number => {
          return this.readReaderLabInitialPage(work, unit)
        }, persistObserved: (position: ReaderObservedPosition, column: 'odd_left' | 'even_left'): void => {
          this.persistReaderLabObserved(position, column)
        }, flushObserved: (): void => {
          if (this.readerSessionPersistenceReady) this.readerSessionStore.flush()
        }, onOpenMangaDetail: (work: string): void => {
          this.openLibraryMangaDetail(work)
        }, onClose: () => { this.appPathStack.pop() } })
    } else if (name === RouteName.READER) {
      this.ReaderDestination()
    } else if (name === RouteName.IMPORT) {
      HdsNavDestination() {
        ImportPage({
          onArchiveChoice: (count: number) => this.confirmArchiveImport(count),
          onArchiveImported: (comic: Comic): Promise<void> => this.persistLocalImport(comic),
          onArchiveBatchCompleted: (): void => {
            this.showImportedWorks()
            const routes = this.appPathStack.getAllPathName()
            if (routes[routes.length - 1] === RouteName.IMPORT) this.appPathStack.pop(false)
          },
          onLocalImageImportSucceeded: async (comic: Comic): Promise<void> => {
            await this.handleArchiveImportSucceeded(comic)
            this.appPathStack.pop(false)
          },
          onLocalFolderImportSucceeded: async (scanResult: LocalLibraryFolderScanResult,
            rootUri: string): Promise<LocalFolderImportPersistResult | undefined> => {
            const result = await this.confirmLocalFolderImport(scanResult, rootUri)
            const routes = this.appPathStack.getAllPathName()
            if (result !== undefined && result.importedCount > 0 && routes[routes.length - 1] === RouteName.IMPORT) {
              this.appPathStack.pop(false)
            }
            return result
          }
        })
      }
      .titleBar(this.navDestTitleBarOpts(AppStrings.get('route_import_title')))
    } else if (name === RouteName.SEARCH) {
      this.SearchDestination(param as SearchRouteParam)
    } else if (name === RouteName.MANGA_WEB) {
      MangaWebPage({ params: param as MangaWebRouteParam })
    } else if (name === RouteName.SOURCE_WEB_VERIFICATION) {
      SourceWebVerificationDestination({ params: param as MangaWebRouteParam, onDismiss: (completed: boolean): void => {
        const top = this.appPathStack.getAllPathName().length - 1
        if (top < 0 || this.appPathStack.getParamByIndex(top) !== param) return
        try {
          // Browse and Search mark their refresh before the underlying route resumes.
          if (completed) (param as MangaWebRouteParam).onSessionCompleted?.()
        } finally {
          if (this.appPathStack.getParamByIndex(top) === param) {
            if (this.appPathStack.getAllPathName().length === top + 1) this.appPathStack.pop(false)
            else this.appPathStack.removeByIndexes([top])
          }
        }
      } })
    } else if (name === RouteName.MANGA_DETAIL) {
      HdsNavDestination() {
        Stack() {
          Column() {}.width('100%').height('100%').backgroundColor(ThemeConstants.BG_SUB)
          if (this.ownsDetailTransition(param as MangaDetailRouteParam) && !this.detailTransition.isCoverExpand() && this.detailTransition.cardSnapshot !== undefined) {
            Image(this.detailTransition.cardSnapshot)
              .width('100%').height('100%').objectFit(ImageFit.Fill).syncLoad(true)
              .opacity(this.detailTransition.cardOpacity).hitTestBehavior(HitTestMode.None)
              .transition(TransitionEffect.IDENTITY)
          }
          MangaDetailPage({
            bookmarksLocked: this.showPrivateRouteLock(),
            canViewBookmarks: (work: string): boolean => this.pageBookmarkAccess(work,
              RouterHelper.ensureMangaDetailRouteChrome(param as MangaDetailRouteParam)),
            onOpenTextAi: (): void => { this.openSettingsPane('text-ai') },
            onRelinkLocalArchive: (comic: Comic) => this.relinkLocalArchive(comic),
            params: param as MangaDetailRouteParam,
            readerBackdropColor: sourceBackdropColor(this.getUIContext(),
              RouterHelper.ensureMangaDetailRouteChrome(param as MangaDetailRouteParam).readerBackdropBrightness),
            transitionCoverId: this.ownsDetailTransition(param as MangaDetailRouteParam) && this.detailTransition.isCoverExpand()
            ? this.detailTransition.targetCoverComponentId : '',
            libraryStore: this.libraryStore,
            libraryPageUpdates: this.libraryPageUpdates,
            libraryRevision: this.libraryRevision,
            libraryPersistenceService: this.ensureLibraryPersistenceService(),
            readerSessionStore: this.readerSessionStore,
            readerProgressRevision: this.readerProgressRevision,
            onReadingStateChanged: (comicId: string) => { this.queueReadingPresentation([comicId]) },
            onDetailVisited: (id: string, detail: MangaDetail): void => {
              this.visitDetail(param as MangaDetailRouteParam, id, detail)
            },
            sourceRegistry: this.sourceRegistry,
            chrome: RouterHelper.ensureMangaDetailRouteChrome(param as MangaDetailRouteParam),
            onBack: () => {
              this.popMangaDetail(param as MangaDetailRouteParam)
            },
            onOpenChapterOrder: (route: ChapterOrderWorkbenchRoute): void => {
              this.appPathStack.pushPath({ name: RouteName.CHAPTER_ORDER_WORKBENCH, param: route })
            },
            onOpenSuwayomi: (target: SuwayomiRoute): void => { this.pushSuwayomi(target) },
            onOpenReader: (mangaId: string, chapterId: string, intent: ReaderChapterOpenIntent, fromButton: boolean, bookmark?: PageBookmark) => {
              const chrome = RouterHelper.ensureMangaDetailRouteChrome(param as MangaDetailRouteParam)
              void this.openReader(mangaId, chapterId, intent, chrome.suwayomi?.comic, undefined, undefined,
                fromButton ? chrome : 'catalog', undefined, (param as MangaDetailRouteParam).shelfScope, chrome, bookmark)
            },
            onOpenSourceReader: (request: SourceReaderSessionRequest, intent: ReaderChapterOpenIntent, fromButton: boolean, bookmark?: PageBookmark) => {
              const chrome = RouterHelper.ensureMangaDetailRouteChrome(param as MangaDetailRouteParam)
              const importedId = (param as MangaDetailRouteParam).mihonImportId
              const imported = importedId === undefined ? undefined : this.libraryStore.getMihonImportWork(importedId)
              if (imported !== undefined && !imported.targetComicId) {
                void this.openMihonImportedWork(imported.id, true, false, undefined, (param as MangaDetailRouteParam).shelfScope)
              } else void this.openSourceReader(request, intent, undefined, undefined,
                fromButton ? chrome : 'catalog', 'published', (param as MangaDetailRouteParam).shelfScope, chrome, bookmark)
            },
            onMihonCatalogReady: async (snapshot: SourceMangaDetailSnapshot, fingerprint: string,
              isCurrent: () => boolean): Promise<boolean> => {
              const importedId = (param as MangaDetailRouteParam).mihonImportId
              if (importedId === undefined) return false
              try {
                const service = new MihonImportService(this.getUIContext().getHostContext() as common.UIAbilityContext, this.libraryStore)
                if (!await service.linkOpenedCatalog(importedId, snapshot, fingerprint, isCurrent)) return false
                const targetId = this.libraryStore.getMihonImportWork(importedId)?.targetComicId
                const changed = targetId === undefined ? undefined : [importedId, targetId]
                // Keep the two affected works together. With another pending
                // change, the shelf still needs the normal full projection.
                if (!this.libraryPresentationPending) {
                  this.libraryPageUpdates.mihonLink = changed === undefined ? undefined :
                    { revision: this.libraryRevision + 1, comicIds: changed }
                } else {
                  this.libraryPageUpdates.mihonLink = undefined
                }
                this.libraryPresentationPending = true
                this.queueReadingPresentation(changed)
                if (this.rootNavigation.visible) this.publishDeferredReaderBackgroundPresentation()
                else if (this.libraryPageUpdates.mihonLink !== undefined && this.ownsDetailTransition(param as MangaDetailRouteParam)) {
                  this.pendingDetailShelfPublicationToken = (param as MangaDetailRouteParam).transitionToken
                  this.publishLinkedShelfBehindDetail()
                }
                return true
              } catch (error) {
                DiagnosticLogger.exception('backup', 'mihon_detail_restore_failed', error as Error)
                if (isCurrent()) this.showToast(AppStrings.get('mihon_import_resume_failed'))
                return false
              }
            },
            onOpenImportRequested: () => { this.openImport() },
            onRefreshLocalFolder: (comicId: string) => this.rescanLocalLibraryFolders(comicId),
            onLibraryChanged: () => { this.onMangaDetailLibraryChanged() },
            onRemoveLocalComic: (comicId: ComicId): Promise<boolean> => this.handleRemoveComicRequested(comicId),
            onEditCategories: (comicId: ComicId, added: string[], removed: string[]): void => {
              this.editShelfCategories([comicId], added, removed)
            },
            onManageCategories: (): void => { this.openLibraryCategories() },
            onOpenExistingFavorite: (comicId: string): void => { this.openLibraryMangaDetail(comicId, true) },
            onMigrationRequested: (comicId: string) => {
              const work = RouterHelper.ensureMangaDetailRouteChrome(param as MangaDetailRouteParam).suwayomi
              if (work) {
                const request = work.migrationRequest()
                if (request) void this.openMangaMigration([comicId], true, false, request)
                return
              }
              const imported = this.libraryStore.getMihonImportWork(comicId)
              void this.openMangaMigration([comicId], true, imported !== undefined && !imported.targetComicId)
            }
          })
          .opacity(this.ownsDetailTransition(param as MangaDetailRouteParam) ? this.detailTransition.contentOpacity : 1)
          this.MangaDetailMenuPosition(RouterHelper.ensureMangaDetailRouteChrome(param as MangaDetailRouteParam))
        }
        .id(RouterHelper.ensureMangaDetailRouteChrome(param as MangaDetailRouteParam).menuSurfaceId)
        .width('100%').height('100%')
      }
      .titleBar(this.mangaDetailTitleBarOpts(param as MangaDetailRouteParam))
      // A focusable destination makes Navigation close the keyboard before the custom animation.
      .focusable(!this.ownsDetailTransition(param as MangaDetailRouteParam) || !this.detailTransition.keyboardDismissalDeferred)
      .hideTitleBar(this.ownsDetailTransition(param as MangaDetailRouteParam) && !this.detailTransition.chromeVisible, false)
      .backgroundColor(this.ownsDetailTransition(param as MangaDetailRouteParam) ? Color.Transparent : ThemeConstants.BG_SUB)
      .scale({ x: this.ownsDetailTransition(param as MangaDetailRouteParam) && !this.detailTransition.isCoverExpand() ? this.detailTransition.scaleX : 1,
        y: this.ownsDetailTransition(param as MangaDetailRouteParam) && !this.detailTransition.isCoverExpand() ? this.detailTransition.scaleY : 1,
        centerX: '50%', centerY: '50%' })
      .translate({ x: this.ownsDetailTransition(param as MangaDetailRouteParam) && !this.detailTransition.isCoverExpand() ? this.detailTransition.translateX : 0,
        y: this.ownsDetailTransition(param as MangaDetailRouteParam) && !this.detailTransition.isCoverExpand() ? this.detailTransition.translateY : 0 })
      .bindToScrollable(this.mangaDetailScrollers(param as MangaDetailRouteParam))
      .onBackPressed((): boolean => {
        const selection = RouterHelper.ensureMangaDetailRouteChrome(param as MangaDetailRouteParam).chapterPresentation
        if (selection.selectionMode) { selection.setSelectionMode(false, this.getUIContext()); return true }
        return MangaDetailTransitionCoordinator.preparePop(this.getUIContext(),
          (param as MangaDetailRouteParam).transitionToken, (): void => { this.appPathStack.pop() },
          this.mangaDetailReturnsToShelf())
      })
      .onShown(() => {
        RouterHelper.ensureMangaDetailRouteChrome(param as MangaDetailRouteParam).setRouteVisibility(true)
      })
      .onHidden((reason: VisibilityChangeReason) => {
        RouterHelper.ensureMangaDetailRouteChrome(param as MangaDetailRouteParam).setRouteVisibility(false, reason === VisibilityChangeReason.CONTENT_COVER)
        this.detailMenu.close()
      })
      .onWillDisappear((): void => {
        this.releaseDetailReading(RouterHelper.ensureMangaDetailRouteChrome(param as MangaDetailRouteParam))
      })
    } else if (name === RouteName.CHAPTER_ORDER_WORKBENCH) {
      this.ChapterOrderDestination(param as ChapterOrderWorkbenchRoute)
    } else if (name === RouteName.MANGA_MIGRATION) {
      HdsNavDestination() {
        MangaMigrationPage({
          provider: (param as MangaMigrationRouteParam).provider,
          fromMihon: (param as MangaMigrationRouteParam).fromMihon === true,
          initialSources: (param as MangaMigrationRouteParam).selectedSources ?? [],
          initialMatchOptions: (param as MangaMigrationRouteParam).matchOptions ?? { deepSearch: false, prioritizeChapters: false },
          chrome: RouterHelper.ensureMigrationRouteChrome(param as MangaMigrationRouteParam),
          libraryStore: this.libraryStore, persistence: this.ensureLibraryPersistenceService(),
          onBusyChanged: (busy: boolean): void => { (param as MangaMigrationRouteParam).committing = busy },
          onOpenTextAi: (): void => { this.openSettingsPane('text-ai') },
          onOpenSearch: (search: MangaMigrationSearchRouteParam): void => {
            const top = this.appPathStack.getAllPathName().length - 1
            if (top >= 0 && this.appPathStack.getParamByIndex(top) === param) {
              this.appPathStack.pushPath({ name: RouteName.MANGA_MIGRATION_SEARCH, param: search },
                { launchMode: LaunchMode.NEW_INSTANCE })
            }
          },
          onComplete: (ids: string[]): void => {
            // An asynchronous result may only pop the migration route that issued it.
            const top = this.appPathStack.size() - 1
            if (top < 0 || this.appPathStack.getParamByIndex(top) !== param) return
            const route = param as MangaMigrationRouteParam
            const fromDetail = route.fromDetail === true
            DiagnosticLogger.info('manga_migration', 'return', `fromDetail=${fromDetail} targets=${ids.length}`)
            if (route.fromMihon && ids.length === 1 && route.comicIds.length === 1) {
              // The reader's entrance needs the root page to be visible after
              // the migration route is dismissed.
              const resumeFromRoot = !fromDetail && this.appPathStack.getAllPathName().length === 1
              if (resumeFromRoot) this.pendingMihonResume = route.comicIds[0]
              this.appPathStack.pop(false)
              if (fromDetail) this.removeMigratedDetail()
              if (!resumeFromRoot) void this.openMihonImportedWork(route.comicIds[0], false)
              return
            }
            this.appPathStack.pop(false)
            if (fromDetail && ids.length === 1) {
              if (route.provider.completed) {
                this.removeMigratedDetail()
                route.provider.completed(ids[0])
                return
              }
              const returnToken = this.removeMigratedDetail(ids[0])
              // NavPathStack otherwise reuses the just-popped same-name detail,
              // retaining the old source's component state after the migration.
              this.openLibraryMangaDetail(ids[0], true, returnToken)
            }
          },
        })
      }
      .titleBar(this.migrationTitleBarOpts(param as MangaMigrationRouteParam))
      .onShown((): void => {
        const chrome = RouterHelper.ensureMigrationRouteChrome(param as MangaMigrationRouteParam)
        chrome.visible = true
      })
      .onHidden((): void => { RouterHelper.ensureMigrationRouteChrome(param as MangaMigrationRouteParam).visible = false })
      .onDisAppear((): void => {
        this.disposeSearchFieldContent(RouterHelper.ensureMigrationRouteChrome(param as MangaMigrationRouteParam).search)
      })
      .onBackPressed((): boolean => RouterHelper.ensureMigrationRouteChrome(param as MangaMigrationRouteParam).busy)
    } else if (name === RouteName.MANGA_MIGRATION_SEARCH) {
      this.MigrationSearchDestination(param as MangaMigrationSearchRouteParam)
    } else if (name === RouteName.SOURCE_BROWSE) {
      this.SourceBrowseDestination(param as SourceBrowseRouteParam)
    } else if (name === RouteName.SOURCE_SEARCH) {
      this.SourceSearchDestination(param as SourceSearchRouteParam)
    } else if (name === RouteName.SOURCE_RELATED) {
      this.SourceRelatedDestination(param as SourceRelatedRouteParam)
    } else if (name === RouteName.KOMGA_BROWSE) {
      HdsNavDestination() {
        KomgaSeriesPage({
          params: param as KomgaSeriesRouteParam,
          onNavigate: (next: KomgaSeriesRouteParam): void => { this.pushPrivateLibrary(RouteName.KOMGA_BROWSE, next) },
          libraryStore: this.libraryStore,
          libraryPersistenceService: this.ensureLibraryPersistenceService(),
          onLibraryChanged: () => {
            this.refreshLibrarySnapshot()
          },
        })
      }
      .titleBar(this.privateLibraryTitle((param as KomgaSeriesRouteParam)?.seriesTitle ||
        AppStrings.get('route_komga_title'), (param as KomgaSeriesRouteParam)?.display))
      .dynamicHideTitleBar(this.compactDynamicHideTitleBar(false, false, false))
      .bindToScrollable((param as PrivateLibraryRoute)?.display ? [(param as PrivateLibraryRoute).display!.scroller] : [])
      .onShown((): void => { (param as PrivateLibraryRoute)?.display?.show((work: FootprintWork): string => this.visitPrivateWork(work)) })
      .onHidden((): void => { (param as PrivateLibraryRoute)?.display?.hide() })
    } else if (name === RouteName.KAVITA_BROWSE) {
      HdsNavDestination() {
        KavitaBrowsePage({
          params: param as KavitaBrowseRouteParam,
          onNavigate: (next: KavitaBrowseRouteParam): void => { this.pushPrivateLibrary(RouteName.KAVITA_BROWSE, next) },
          libraryStore: this.libraryStore,
          libraryPersistenceService: this.ensureLibraryPersistenceService(),
          onLibraryChanged: () => {
            this.refreshLibrarySnapshot()
          },
          onOpenReader: (comic: Comic, chapterId: string, history?: RemoteReadHistoryEntry) => {
            void this.openReader(comic.id, chapterId, 'resume', comic, undefined, undefined, undefined, history)
          },
        })
      }
      .titleBar(this.privateLibraryTitle((param as KavitaBrowseRouteParam)?.seriesTitle || (param as KavitaBrowseRouteParam)?.libraryName ||
        AppStrings.get('route_kavita_title'), (param as KavitaBrowseRouteParam)?.display))
      .dynamicHideTitleBar(this.compactDynamicHideTitleBar(false, false, false))
      .bindToScrollable((param as PrivateLibraryRoute)?.display ? [(param as PrivateLibraryRoute).display!.scroller] : [])
      .onShown((): void => { (param as PrivateLibraryRoute)?.display?.show((work: FootprintWork): string => this.visitPrivateWork(work)) })
      .onHidden((): void => { (param as PrivateLibraryRoute)?.display?.hide() })
    } else if (name === RouteName.SUWAYOMI_BROWSE && (param as SuwayomiRoute).screen === 'updates') {
      this.ServerUpdatesDestination(param as SuwayomiRoute, (param as SuwayomiRoute).visibility!)
    } else if (name === RouteName.SUWAYOMI_BROWSE && (param as SuwayomiRoute).screen === 'source') {
      this.ServerSourceDestination(param as SuwayomiRoute, (param as SuwayomiRoute).visibility!)
    } else if (name === RouteName.SUWAYOMI_BROWSE) {
      HdsNavDestination() {
        if ((param as SuwayomiRoute).visibility?.shelf) {
          this.SecondaryShelfBody((param as SuwayomiRoute).visibility!.shelf!, param as SuwayomiRoute)
        } else {
          this.SuwayomiContent(param as SuwayomiRoute)
        }
      }
      .id((param as SuwayomiRoute).visibility?.shelf?.transitionSurfaceId ?? '')
      .backgroundColor(ThemeConstants.BG_SUB)
      .titleBar(this.suwayomiTitle(param as SuwayomiRoute))
      .hideTitleBar((param as SuwayomiRoute).visibility?.shelf?.header.enabled === true &&
        !(param as SuwayomiRoute).visibility?.shelf?.titleBar.selectionMode)
      .dynamicHideTitleBar(this.compactDynamicHideTitleBar(
        (param as SuwayomiRoute).screen === 'extensions' &&
          (param as SuwayomiRoute).visibility?.catalog.hideManagerTitle === true,
        false,
        (param as SuwayomiRoute).visibility?.shelf?.titleBar.selectionMode === true ||
          (param as SuwayomiRoute).visibility?.catalog.selecting === true ||
          (param as SuwayomiRoute).visibility?.catalog.search.searchFocused === true,
      ))
      .bindToScrollable(this.suwayomiScrollers(param as SuwayomiRoute))
      .onBackPressed((): boolean => {
        const route = (param as SuwayomiRoute).visibility
        if (route?.shelf?.titleBar.selectionMode) {
          route.shelf.titleBar.cancelSelection()
          return true
        }
        const chrome = route?.catalog
        if (chrome?.selecting && !chrome.searchExpanded) {
          chrome.exitSourceSelection()
          return true
        }
        if (!chrome?.searchExpanded) return false
        this.toggleManagerCatalogSearch(chrome)
        return true
      })
      .onDisAppear((): void => {
        const route = (param as SuwayomiRoute).visibility
        if (route?.catalog.tabs) this.disposeSourceManagerSection(route.catalog)
        if (route) {
          this.disposeSearchFieldContent(route.catalog.search)
          this.disposeSourceBrowseFieldContent(route.browse)
        }
      })
      .onShown((): void => { (param as SuwayomiRoute).visibility?.show() })
      .onHidden((): void => { (param as SuwayomiRoute).visibility?.hide() })
    } else if (name === RouteName.OPDS_BROWSE) {
      HdsNavDestination() {
        OpdsBrowsePage({
          params: param as OpdsBrowseRouteParam,
          onNavigate: (next: OpdsBrowseRouteParam): void => { this.pushPrivateLibrary(RouteName.OPDS_BROWSE, next) },
          libraryStore: this.libraryStore,
          libraryPersistenceService: this.ensureLibraryPersistenceService(),
          onLibraryChanged: () => {
            this.refreshLibrarySnapshot()
          },
        })
      }
      .titleBar(this.privateLibraryTitle((param as OpdsBrowseRouteParam)?.publicationTitle || (param as OpdsBrowseRouteParam)?.remoteHistory?.title || (param as OpdsBrowseRouteParam)?.feedTitle ||
        AppStrings.get('route_opds_title'), (param as OpdsBrowseRouteParam)?.display))
      .dynamicHideTitleBar(this.compactDynamicHideTitleBar(false, false, false))
      .bindToScrollable((param as PrivateLibraryRoute)?.display ? [(param as PrivateLibraryRoute).display!.scroller] : [])
      .onShown((): void => { (param as PrivateLibraryRoute)?.display?.show((work: FootprintWork): string => this.visitPrivateWork(work)) })
      .onHidden((): void => { (param as PrivateLibraryRoute)?.display?.hide() })
    } else if (name === RouteName.WEBDAV_BROWSE) {
      HdsNavDestination() {
        WebDavBrowsePage({
          params: param as WebDavBrowseRouteParam,
          onNavigate: (next: WebDavBrowseRouteParam): void => { this.pushPrivateLibrary(RouteName.WEBDAV_BROWSE, next) },
          libraryStore: this.libraryStore,
          libraryPersistenceService: this.ensureLibraryPersistenceService(),
          onLibraryChanged: () => {
            this.refreshLibrarySnapshot()
          },
        })
      }
      .titleBar(this.privateLibraryTitle((param as WebDavBrowseRouteParam)?.pathSegments?.slice(-1)[0] ||
        AppStrings.get('route_webdav_title'), (param as WebDavBrowseRouteParam)?.display))
      .dynamicHideTitleBar(this.compactDynamicHideTitleBar(false, false, false))
      .bindToScrollable((param as PrivateLibraryRoute)?.display ? [(param as PrivateLibraryRoute).display!.scroller] : [])
      .onShown((): void => { (param as PrivateLibraryRoute)?.display?.show((work: FootprintWork): string => this.visitPrivateWork(work)) })
      .onHidden((): void => { (param as PrivateLibraryRoute)?.display?.hide() })
    } else if (name === RouteName.LIBRARY_UPDATES) {
      HdsNavDestination() {
        ReaderSourceSurface({ entry: this.readerBackdrop(param as LibraryUpdatesChrome),
          detailSurfaceId: (param as LibraryUpdatesChrome).transitionSurfaceId }) {
          LibraryUpdatesPage({ chrome: param as LibraryUpdatesChrome,
            libraryStore: this.libraryStore, libraryRevision: this.libraryRevision,
            refreshController: this.libraryUpdatesRefreshController,
            readerSessionStore: this.readerSessionStore, readerProgressRevision: this.readerProgressRevision,
            onOpenReader: (comicId: string, chapterId: string, entry: ReaderCardEntry): void => {
              void this.openReader(comicId, chapterId, 'resume', undefined, undefined, undefined, entry)
            },
            onOpenComic: (comicId: string): void => { this.openLibraryMangaDetail(comicId) },
            onReadingStateChanged: (comicIds: string[]): void => { this.refreshReadingPresentation(comicIds) },
            onRefresh: async (): Promise<void> => { await this.checkLibraryUpdatesNow() } })
        }
      }
      .id((param as LibraryUpdatesChrome).transitionSurfaceId)
      .titleBar(this.libraryUpdatesTitleBarOptions(param as LibraryUpdatesChrome))
      .dynamicHideTitleBar(this.compactDynamicHideTitleBar(false, false, (param as LibraryUpdatesChrome).selecting))
      .bindToScrollable([(param as LibraryUpdatesChrome).scroller])
      .onBackPressed((): boolean => {
        const chrome = param as LibraryUpdatesChrome
        if (!chrome.selecting) return false
        if (!chrome.busy) chrome.exitSelection(this.getUIContext())
        return true
      })
      .onShown((): void => {
        (param as LibraryUpdatesChrome).covered = false
        this.markLibraryUpdatesSeen()
      })
      .onHidden((): void => { (param as LibraryUpdatesChrome).covered = true })
    } else if (name === RouteName.PRIVATE_SHELF) {
      this.PrivateShelfDestination(param as SecondaryShelfChrome)
    } else if (name === RouteName.DOWNLOADS) {
      HdsNavDestination() {
        DownloadsPage({ chrome: param as DownloadsChrome, libraryStore: this.libraryStore,
          onOpenServerWork: (identity: SuwayomiDownloadIdentity, title?: string): void => {
            this.pushSuwayomi({ screen: 'manga', mangaId: identity.mangaId, expectedServerId: identity.serverId, title })
          },
          onOpenReader: (comicId: ComicId, chapterId: string, validation?: OfflineDownloadManifestValidation): void => {
            void this.openDownloadedChapter(comicId, chapterId, validation)
          } })
      }
      .titleBar(this.downloadsTitleBarOptions(param as DownloadsChrome))
      .dynamicHideTitleBar(this.compactDynamicHideTitleBar(false, false, (param as DownloadsChrome).selecting))
      .bindToScrollable([(param as DownloadsChrome).scroller])
      .onHidden((): void => { this.downloadsMenu.close() })
      .onBackPressed((): boolean => {
        const chrome = param as DownloadsChrome
        if (!chrome.selecting) return false
        chrome.request('exitSelection')
        return true
      })
    } else if (name === RouteName.FOOTPRINTS) {
      HdsNavDestination() {
        FootprintsPage({ chrome: param as FootprintChrome, libraryRevision: this.libraryRevision,
          libraryStore: this.libraryStore,
          onOpen: (work: FootprintWork): void => { this.openFootprint(work) } })
      }
      .titleBar(this.footprintTitle(param as FootprintChrome))
      .dynamicHideTitleBar(this.compactDynamicHideTitleBar(false, false, false))
      .bindToScrollable([(param as FootprintChrome).scroller])
      .onShown((): void => { (param as FootprintChrome).visible = true })
      .onHidden((): void => {
        (param as FootprintChrome).visible = false
        this.footprintMenu.close()
      })
    } else if (name === RouteName.READING_STATISTICS) {
      HdsNavDestination() {
        ReadingStatisticsPage({ libraryStore: this.libraryStore, sessionStore: this.readerSessionStore })
      }
      .titleBar(this.navDestTitleBarOpts(AppStrings.get('reading_statistics_title')))
    } else {
      this.SettingsDestination(name, param, this.appPathStack)
    }
  }

  private settingsModalOffset(name: string, param?: Object): string {
    return this.settingsModalNavigation.offset(name, param)
  }

  private settingsDestinationTitleMode(inModal: boolean): HdsNavDestinationTitleMode {
    // HDS reserves the same top inset on every sheet route, including the native back button.
    return inModal ? HdsNavDestinationTitleMode.MODAL : HdsNavDestinationTitleMode.MINI
  }

  private settingsDestinationTitleOptions(inModal: boolean, options: Record<string, Object>): Record<string, Object> {
    if (inModal) {
      options['avoidLayoutSafeArea'] = false
      options['enableComponentSafeArea'] = true
    }
    return options
  }

  @Builder
  private ModalSettingsDestination(name: string, param: Object) {
    if (name === SETTINGS_MODAL_HOME) {
      this.SettingsModalHome(param as SettingsModalDestination)
    } else {
      this.SettingsDestination(name, param, this.settingsModalStack, true)
    }
  }

  @Builder
  private SettingsDestination(name: string, param: Object, stack: NavPathStack, inModal: boolean = false) {
    if (name === RouteName.LIBRARY_CATEGORIES) {
      HdsNavDestination() {
        KomaModalContent({ useInset: inModal }) {
          LibraryCategoryManagementPage({
            inModal: inModal,
            chrome: param as LibraryCategoryManagementChrome,
            libraryStore: this.libraryStore,
            libraryRevision: this.libraryRevision,
            libraryPersistenceService: this.ensureLibraryPersistenceService(),
            onRescanLocalFolder: (rootUri: string): Promise<LocalLibraryFolderRescanActionResult> =>
              this.rescanLocalLibraryFolders(undefined, rootUri),
            onLibraryChanged: (membershipChanged?: boolean) => {
              this.refreshLibrarySnapshot()
              if (membershipChanged === true) this.resumeAutomaticDownloadQueue()
            }
          })
        }
      }
      .backgroundColor(inModal ? Color.Transparent : undefined)
      .translate({ x: inModal ? this.settingsModalOffset(name, param) : '0%' })
      .titleMode(this.settingsDestinationTitleMode(inModal))
      .titleBar(this.settingsDestinationTitleOptions(inModal,
        this.libraryCategoryTitleBarOptions(param as LibraryCategoryManagementChrome)))
    } else if (name === RouteName.KOMGA_SERVER) {
      HdsNavDestination() {
        KomaModalContent({ useInset: inModal }) {
          KomgaServerPage({ inModal: inModal })
        }
      }
      .backgroundColor(inModal ? Color.Transparent : undefined)
      .translate({ x: inModal ? this.settingsModalOffset(name, param) : '0%' })
      .titleMode(this.settingsDestinationTitleMode(inModal))
      .titleBar(this.settingsDestinationTitleOptions(inModal, this.navDestTitleBarOpts(AppStrings.get('route_komga_title'))))
    } else if (name === RouteName.KAVITA_SERVER) {
      HdsNavDestination() {
        KomaModalContent({ useInset: inModal }) {
          KavitaServerPage({ inModal: inModal })
        }
      }
      .backgroundColor(inModal ? Color.Transparent : undefined)
      .translate({ x: inModal ? this.settingsModalOffset(name, param) : '0%' })
      .titleMode(this.settingsDestinationTitleMode(inModal))
      .titleBar(this.settingsDestinationTitleOptions(inModal, this.navDestTitleBarOpts(AppStrings.get('route_kavita_title'))))
    } else if (name === RouteName.SUWAYOMI_SERVER) {
      HdsNavDestination() {
        KomaModalContent({ useInset: inModal }) {
          SuwayomiServerPage({ inModal: inModal })
        }
      }
      .backgroundColor(inModal ? Color.Transparent : undefined)
      .translate({ x: inModal ? this.settingsModalOffset(name, param) : '0%' })
      .titleMode(this.settingsDestinationTitleMode(inModal))
      .titleBar(this.settingsDestinationTitleOptions(inModal, this.navDestTitleBarOpts(AppStrings.get('route_suwayomi_title'))))
    } else if (name === RouteName.OPDS_SERVER) {
      HdsNavDestination() {
        KomaModalContent({ useInset: inModal }) {
          OpdsServerPage({ inModal: inModal })
        }
      }
      .backgroundColor(inModal ? Color.Transparent : undefined)
      .translate({ x: inModal ? this.settingsModalOffset(name, param) : '0%' })
      .titleMode(this.settingsDestinationTitleMode(inModal))
      .titleBar(this.settingsDestinationTitleOptions(inModal, this.navDestTitleBarOpts(AppStrings.get('route_opds_title'))))
    } else if (name === RouteName.WEBDAV_SERVER) {
      HdsNavDestination() {
        KomaModalContent({ useInset: inModal }) {
          WebDavServerPage({ inModal: inModal })
        }
      }
      .backgroundColor(inModal ? Color.Transparent : undefined)
      .translate({ x: inModal ? this.settingsModalOffset(name, param) : '0%' })
      .titleMode(this.settingsDestinationTitleMode(inModal))
      .titleBar(this.settingsDestinationTitleOptions(inModal, this.navDestTitleBarOpts(AppStrings.get('route_webdav_title'))))
    } else if (name === RouteName.SOURCE_PACKAGE_MANAGER) {
      HdsNavDestination() {
        KomaModalContent({ useInset: inModal }) {
          SourcePackageManagerPage({
            inModal: inModal,
            onOpenSubscriptions: (): void => {
              stack.pushPath({ name: RouteName.SOURCE_SUBSCRIPTIONS, param: new SourceCatalogPageChrome() })
            },
            onCloseSettingsRoute: (): void => { stack.pop(false) },
            onOpenSourceCatalog: (action: () => void): void => { this.leaveSettingsModalFor(action, inModal) },
            chrome: this.sourceManagerChrome(param as SourcePackageManagerRouteParam | undefined),
            initialSettingsSourceId: (param as SourcePackageManagerRouteParam | undefined)?.settingsSourceId ?? '',
            recoverySourceId: (param as SourcePackageManagerRouteParam | undefined)?.recoverySourceId ?? '',
            recoverySourceName: (param as SourcePackageManagerRouteParam | undefined)?.recoverySourceName ?? '',
            onSourceRecovered: (sourceId: string): void => {
              this.finishMihonRecovery(stack, sourceId, param as SourcePackageManagerRouteParam | undefined)
            },
            onSettingsSaved: () => { (param as SourcePackageManagerRouteParam | undefined)?.onSettingsSaved?.() },
            onBeforeRemove: (sourceId: string, sourceName: string): void => {
              const persistence = this.ensureLibraryPersistenceService()
              if (persistence === undefined) throw new Error('library_persistence_unavailable')
              if (retainLibrarySourceNameAndPersist(this.libraryStore, persistence, sourceId, sourceName)) {
                this.refreshLibrarySnapshot()
              }
            },
            onBeforeBatchRemove: (sourceNames: Map<string, string>): void => {
              const persistence = this.ensureLibraryPersistenceService()
              if (persistence === undefined) throw new Error('library_persistence_unavailable')
              if (retainLibrarySourceNamesAndPersist(this.libraryStore, persistence, sourceNames)) {
                this.refreshLibrarySnapshot()
              }
            },
          })
        }
      }
      .backgroundColor(inModal ? Color.Transparent : undefined)
      .translate({ x: inModal ? this.settingsModalOffset(name, param) : '0%' })
      .titleMode(this.settingsDestinationTitleMode(inModal))
      .titleBar(this.settingsDestinationTitleOptions(inModal, this.sourceManagerTitleBarOptions(param as SourcePackageManagerRouteParam | undefined, stack)))
      .dynamicHideTitleBar(this.compactDynamicHideTitleBar(
        this.sourceManagerChrome(param as SourcePackageManagerRouteParam | undefined).hideManagerTitle,
        false,
        inModal ||
          this.sourceManagerChrome(param as SourcePackageManagerRouteParam | undefined).selecting ||
          this.sourceManagerChrome(param as SourcePackageManagerRouteParam | undefined).search.searchFocused,
      ))
      .bindToScrollable(this.sourceManagerChrome(param as SourcePackageManagerRouteParam | undefined).managerScrollers)
      .onBackPressed((): boolean => {
        const chrome = this.sourceManagerChrome(param as SourcePackageManagerRouteParam | undefined)
        if (chrome.selecting) { chrome.exitSourceSelection(); return true }
        if (!chrome.searchExpanded) return false
        this.toggleManagerCatalogSearch(chrome)
        return true
      })
      .onDisAppear((): void => {
        const chrome = this.sourceManagerChrome(param as SourcePackageManagerRouteParam | undefined)
        this.disposeSourceManagerSection(chrome)
      })
    } else if (name === RouteName.SOURCE_SUBSCRIPTIONS) {
      HdsNavDestination() {
        KomaModalContent({ useInset: inModal }) {
          SourceSubscriptionsPage({ chrome: param as SourceCatalogPageChrome, embedded: inModal })
        }
      }
      .backgroundColor(inModal ? Color.Transparent : undefined)
      .translate({ x: inModal ? this.settingsModalOffset(name, param) : '0%' })
      .titleMode(this.settingsDestinationTitleMode(inModal))
      .titleBar(this.settingsDestinationTitleOptions(inModal, this.sourceSubscriptionsTitleBarOptions(param as SourceCatalogPageChrome)))
    } else if (name === RouteName.IMAGE_PLUGINS) {
      HdsNavDestination() {
        KomaModalContent({ useInset: inModal }) {
            ImagePluginsPage({ request: param as ImagePluginsRequest, embedded: inModal })
        }
      }
      .backgroundColor(inModal ? Color.Transparent : undefined)
      .translate({ x: inModal ? this.settingsModalOffset(name, param) : '0%' })
      .titleMode(this.settingsDestinationTitleMode(inModal))
      .titleBar(this.settingsDestinationTitleOptions(inModal, this.imagePluginsTitleBarOptions(stack)))
    } else if (name === RouteName.SETTINGS_PANE) {
      HdsNavDestination() {
        KomaModalContent({ useInset: inModal }) {
          this.SettingsPaneContent(param as SettingsPaneRouteParam, (param as SettingsPaneRouteParam).scroller, inModal, stack)
        }
      }
      .backgroundColor(inModal ? Color.Transparent : undefined)
      .translate({ x: inModal ? this.settingsModalOffset(name, param) : '0%' })
      .titleMode(this.settingsDestinationTitleMode(inModal))
      .titleBar(this.settingsDestinationTitleOptions(inModal, this.settingsPaneTitleBarOpts(param as SettingsPaneRouteParam)))
      .dynamicHideTitleBar(this.compactDynamicHideTitleBar(false, false, inModal))
      .bindToScrollable(this.settingsPaneTitleScrollers(param as SettingsPaneRouteParam))
      .onDisAppear((): void => {
        const route = param as SettingsPaneRouteParam
        if (route.pane === 'llm-sources' && route.modelSourcesTitleAction.page === 'models') {
          this.disposeSearchFieldContent(route.modelSourcesTitleAction.search)
        }
      })
    } else if (name === RouteName.BACKUP_MANAGEMENT) {
      HdsNavDestination() {
        KomaModalContent({ useInset: inModal }) {
          this.BackupSettingsContent(param as BackupManagementRouteParam, inModal)
        }
      }
      .backgroundColor(inModal ? Color.Transparent : undefined)
      .translate({ x: inModal ? this.settingsModalOffset(name, param) : '0%' })
      .titleMode(this.settingsDestinationTitleMode(inModal))
      .titleBar(this.settingsDestinationTitleOptions(inModal, this.navDestTitleBarOpts(AppStrings.get('route_backup_management_title'))))
      .dynamicHideTitleBar(this.compactDynamicHideTitleBar(false, false, inModal))
      .bindToScrollable([(param as BackupManagementRouteParam).scroller])
      .onBackPressed(() => BackupRestoreActivity.isRestoring())
    } else if (name === RouteName.DEVICE_SYNC) {
      HdsNavDestination() {
        KomaModalContent({ useInset: inModal }) {
          DeviceSyncOverviewPage({ inModal: inModal, scroller: (param as DeviceSyncWebDavRouteParam).chrome.scroller,
            onOpenWebDav: (): void => { this.openDeviceSyncWebDav(stack) },
            onOpenHuaweiCloud: (): void => { this.openDeviceSyncHuaweiCloud(stack) } })
        }
      }
      .backgroundColor(inModal ? Color.Transparent : undefined)
      .translate({ x: inModal ? this.settingsModalOffset(name, param) : '0%' })
      .titleMode(this.settingsDestinationTitleMode(inModal))
      .titleBar(this.settingsDestinationTitleOptions(inModal, this.navDestTitleBarOpts(AppStrings.get('device_sync_title'))))
      .dynamicHideTitleBar(this.compactDynamicHideTitleBar(false, false, inModal))
      .bindToScrollable([(param as DeviceSyncWebDavRouteParam).chrome.scroller])
    } else if (name === RouteName.DEVICE_SYNC_HUAWEI) {
      HdsNavDestination() {
        KomaModalContent({ useInset: inModal }) {
          DeviceSyncHuaweiCloudPage({ inModal: inModal, scroller: (param as DeviceSyncWebDavRouteParam).chrome.scroller })
        }
      }
      .backgroundColor(inModal ? Color.Transparent : undefined)
      .translate({ x: inModal ? this.settingsModalOffset(name, param) : '0%' })
      .titleMode(this.settingsDestinationTitleMode(inModal))
      .titleBar(this.settingsDestinationTitleOptions(inModal, this.navDestTitleBarOpts(AppStrings.get('device_sync_cloud_title'))))
      .dynamicHideTitleBar(this.compactDynamicHideTitleBar(false, false, inModal))
      .bindToScrollable([(param as DeviceSyncWebDavRouteParam).chrome.scroller])
    } else if (name === RouteName.DEVICE_SYNC_WEBDAV) {
      HdsNavDestination() {
        KomaModalContent({ useInset: inModal }) {
          this.DeviceSyncWebDavContent(param as DeviceSyncWebDavRouteParam, stack, inModal)
        }
      }
      .backgroundColor(inModal ? Color.Transparent : undefined)
      .translate({ x: inModal ? this.settingsModalOffset(name, param) : '0%' })
      .titleMode(this.settingsDestinationTitleMode(inModal))
      .titleBar(this.settingsDestinationTitleOptions(inModal, this.deviceSyncWebDavTitleBarOpts()))
      .dynamicHideTitleBar(this.compactDynamicHideTitleBar(false, false, inModal))
      .bindToScrollable([(param as DeviceSyncWebDavRouteParam).chrome.scroller])
      .onShown((): void => {
        (param as DeviceSyncWebDavRouteParam).chrome.shownSeq++
      })
    } else if (name === RouteName.DEVICE_SYNC_CONNECTION) {
      HdsNavDestination() {
        KomaModalContent({ useInset: inModal }) {
          DeviceSyncConnectionPage({ inModal: inModal, chrome: (param as DeviceSyncConnectionRouteParam).chrome,
            titleAction: (param as DeviceSyncConnectionRouteParam).chrome.confirm,
            onSaved: (): void => { stack.pop() } })
        }
      }
      .backgroundColor(inModal ? Color.Transparent : undefined)
      .translate({ x: inModal ? this.settingsModalOffset(name, param) : '0%' })
      .titleMode(this.settingsDestinationTitleMode(inModal))
      .titleBar(this.settingsDestinationTitleOptions(inModal, this.deviceSyncActionTitleBarOpts((param as DeviceSyncConnectionRouteParam).chrome,
        (param as DeviceSyncConnectionRouteParam).titleKey, 'common_save')))
      .dynamicHideTitleBar(this.compactDynamicHideTitleBar(false, false, inModal))
      .bindToScrollable([(param as DeviceSyncConnectionRouteParam).chrome.scroller])
      .onBackPressed((): boolean => (param as DeviceSyncConnectionRouteParam).chrome.busy)
    } else if (name === RouteName.DEVICE_SYNC_REVIEW) {
      HdsNavDestination() {
        KomaModalContent({ useInset: inModal }) {
          DeviceSyncReviewPage({ inModal: inModal, chrome: (param as DeviceSyncReviewRouteParam).chrome,
            titleAction: (param as DeviceSyncReviewRouteParam).chrome.confirm,
            selected: (param as DeviceSyncReviewRouteParam).groups, reason: (param as DeviceSyncReviewRouteParam).reason,
            onCompleted: (): void => { stack.pop() } })
        }
      }
      .backgroundColor(inModal ? Color.Transparent : undefined)
      .translate({ x: inModal ? this.settingsModalOffset(name, param) : '0%' })
      .titleMode(this.settingsDestinationTitleMode(inModal))
      .titleBar(this.settingsDestinationTitleOptions(inModal, this.deviceSyncActionTitleBarOpts((param as DeviceSyncReviewRouteParam).chrome,
        this.deviceSyncReviewTitle((param as DeviceSyncReviewRouteParam).reason), 'device_sync_confirm_merge')))
      .dynamicHideTitleBar(this.compactDynamicHideTitleBar(false, false, inModal))
      .bindToScrollable([(param as DeviceSyncReviewRouteParam).chrome.scroller])
      .onBackPressed((): boolean => (param as DeviceSyncReviewRouteParam).chrome.busy)

    } else if (name === RouteName.TRACKER_SETTINGS) {
      HdsNavDestination() {
        KomaModalContent({ useInset: inModal }) {
          this.TrackerSettingsContent(param as SettingsSearchRouteParam, new Scroller(), inModal)
        }
      }
      .backgroundColor(inModal ? Color.Transparent : undefined)
      .translate({ x: inModal ? this.settingsModalOffset(name, param) : '0%' })
      .titleMode(this.settingsDestinationTitleMode(inModal))
      .titleBar(this.settingsDestinationTitleOptions(inModal, this.navDestTitleBarOpts(settingsPaneTitle('tracking'))))
      .onShown(() => {
        this.trackerSettingsRevision += 1
      })
    }
  }

  @Builder
  private DeviceSyncWebDavContent(param: DeviceSyncWebDavRouteParam, stack: NavPathStack, inModal: boolean) {
    DeviceSyncWebDavPage({ inModal: inModal, chrome: param.chrome,
      onEditConnection: (): void => { this.openDeviceSyncConnection(stack) },
      onReview: (groups: SyncGroup[], reason: DeviceSyncReviewReason): void => {
        this.openDeviceSyncReview(groups, reason, stack)
      } })
  }

  @Builder
  private SettingsPaneContent(param: SettingsPaneRouteParam, scroller: Scroller = new Scroller(),
    inModal: boolean = false, stack: NavPathStack = this.appPathStack) {
    SettingsPage({
      enhancementModelsRevision: this.enhancementModelsRevision,
      onEnhancementModelsChanged: () => { this.enhancementModelsRevision += 1 },
      preferencesRestoreRevision: this.applicationSettingsRestoreRevision,
      pane: this.settingsPaneFromParam(param),
      inModal: inModal,
      scroller: scroller,
      searchTarget: param.searchTarget ?? '',
      formTitleAction: param.formTitleAction,
      modelSourcesTitleAction: param.modelSourcesTitleAction,
      onModelPage: (page: ModelSourcesTitleAction): void => {
        const child: SettingsPaneRouteParam = { pane: 'llm-sources', scroller: new Scroller(),
          formTitleAction: new FormTitleActionState(), modelSourcesTitleAction: page }
        stack.pushPath({ name: RouteName.SETTINGS_PANE, param: child })
      },
      onClosePane: () => {
        if (inModal && stack.size() === 1) this.settingsModal.requestClose()
        else stack.pop()
      },
      onLibraryPreferencesChanged: () => { this.libraryPageUpdates.preferencesRevision += 1 },
      libraryStore: this.libraryStore,
      libraryPersistenceService: this.ensureLibraryPersistenceService(),
      sourceRegistry: this.sourceRegistry,
      onOpenSettingsPane: (nextPane: SettingsPaneKey, rowKey?: string) => {
        this.openSettingsPane(nextPane, rowKey, false, stack)
      },
      onOpenKomgaSettings: () => {
        this.openSettingsSecondary(RouteName.KOMGA_SERVER, stack)
      },
      onOpenKavitaSettings: () => {
        this.openSettingsSecondary(RouteName.KAVITA_SERVER, stack)
      },
      onOpenSuwayomiSettings: (): void => { this.openSettingsSecondary(RouteName.SUWAYOMI_SERVER, stack) },
      onOpenOpdsSettings: () => {
        this.openSettingsSecondary(RouteName.OPDS_SERVER, stack)
      },
      onOpenWebDavSettings: () => {
        this.openSettingsSecondary(RouteName.WEBDAV_SERVER, stack)
      },
      onOpenImagePlugins: (request: ImagePluginsRequest): void => { stack.pushPath({ name: RouteName.IMAGE_PLUGINS, param: request }) },
      onOpenSourcePackageManager: () => {
        this.openSettingsSecondary(RouteName.SOURCE_PACKAGE_MANAGER, stack)
      },
      onOpenLibraryCategories: (): void => { this.openLibraryCategories(stack) },
      onOpenDownloads: () => {
        this.openSettingsSecondary(RouteName.DOWNLOADS, stack)
      },
      onOpenCollapsingCategoriesLab: (): void => {
        this.leaveSettingsModalFor((): void => {
          this.appPathStack.pushPath({ name: RouteName.COLLAPSING_CATEGORIES_LAB })
        }, inModal)
      },
      onOpenImportRequested: () => {
        this.leaveSettingsModalFor((): void => { this.openImport() }, inModal)
      },
      onRefreshLocalFolders: () => this.rescanLocalLibraryFolders(),
      onLibraryChanged: () => {
        this.refreshLibrarySnapshot()
      }
    })
  }

  @Builder
  private BackupSettingsContent(param: BackupManagementRouteParam, inModal: boolean = false) {
    BackupManagementPage({ refreshRevision: this.backupSettingsRevision, searchTarget: param.searchTarget,
      backupScroller: param.scroller, inModal: inModal, libraryStore: this.libraryStore,
      onMihonImported: (): void => { this.onMihonImported() },
      onOpenDeviceSync: (): void => { this.openDeviceSyncOverview(inModal ? this.settingsModalStack : this.appPathStack) },
      onRestoreCompleted: () => { this.onBackupRestored() } })
  }

  @Builder
  private TrackerSettingsContent(param: SettingsSearchRouteParam, scroller: Scroller = new Scroller(),
    inModal: boolean = false) {
    TrackerSettingsPage({ refreshRevision: this.trackerSettingsRevision, settingsScroller: scroller, inModal: inModal,
      searchTarget: param?.searchTarget ?? '', preferencesRestoreRevision: this.applicationSettingsRestoreRevision })
  }

  private settingsModalTitle(destination: SettingsModalDestination): string {
    if (destination.name === RouteName.BACKUP_MANAGEMENT) return AppStrings.get('route_backup_management_title')
    if (destination.name === RouteName.TRACKER_SETTINGS) return settingsPaneTitle('tracking')
    if (destination.name === RouteName.DEVICE_SYNC) return AppStrings.get('device_sync_title')
    if (destination.name === RouteName.DEVICE_SYNC_WEBDAV) return AppStrings.get('device_sync_webdav')
    if (destination.name === RouteName.DEVICE_SYNC_HUAWEI) return AppStrings.get('device_sync_cloud_title')
    return settingsPaneTitle(this.settingsPaneFromParam(destination.param))
  }

  private settingsModalActions(destination: SettingsModalDestination): HdsNavigationMenuItemOptions[] {
    let actions: HdsNavigationMenuItemOptions[] = []
    if (destination.name === RouteName.SETTINGS_PANE) {
      actions = this.settingsPaneTitleActions(destination.param as SettingsPaneRouteParam)
    }
    // HDS reserves the final slot for overflow. Keep Close on the title bar.
    actions.splice(actions.length > 2 ? 1 : actions.length, 0, komaModalCloseAction((): void => {
      if (this.canDismissSettingsModal()) this.settingsModal.requestClose()
    }))
    return actions
  }

  @Builder
  private SettingsModalHome(destination: SettingsModalDestination) {
    HdsNavDestination() {
      KomaModalContent() {
        if (destination.name === RouteName.BACKUP_MANAGEMENT) {
          this.BackupSettingsContent(destination.param as BackupManagementRouteParam, true)
        } else if (destination.name === RouteName.TRACKER_SETTINGS) {
          this.TrackerSettingsContent(destination.param as SettingsSearchRouteParam, destination.scroller, true)
        } else if (destination.name === RouteName.DEVICE_SYNC) {
          DeviceSyncOverviewPage({ inModal: true, scroller: destination.scroller,
            onOpenWebDav: (): void => { this.openDeviceSyncWebDav(this.settingsModalStack) },
            onOpenHuaweiCloud: (): void => { this.openDeviceSyncHuaweiCloud(this.settingsModalStack) } })
        } else if (destination.name === RouteName.DEVICE_SYNC_WEBDAV) {
          this.DeviceSyncWebDavContent(destination.param as DeviceSyncWebDavRouteParam, this.settingsModalStack, true)
        } else if (destination.name === RouteName.DEVICE_SYNC_HUAWEI) {
          DeviceSyncHuaweiCloudPage({ inModal: true, scroller: destination.scroller })
        } else {
          this.SettingsPaneContent(destination.param as SettingsPaneRouteParam, destination.scroller, true,
            this.settingsModalStack)
        }
      }
    }
    .titleBar(komaModalTitleBarOptions(this.settingsModalTitle(destination), this.settingsModalActions(destination)))
    .titleMode(HdsNavDestinationTitleMode.MODAL)
    .hideBackButton(true)
    .bindToScrollable([destination.scroller])
    .backgroundColor(Color.Transparent)
    .translate({ x: this.settingsModalOffset(SETTINGS_MODAL_HOME, destination) })
    .onBackPressed((): boolean => !this.canDismissSettingsModal())
  }

  @Builder
  private SettingsModalContent() {
    KomaModalNavigationScaffold({
      navigation: this.settingsModalNavigation,
      destination: (name: string, param: Object): void => { this.ModalSettingsDestination(name, param) },
    })
  }

  private backWithinSettingsModal(): void {
    const paths = this.settingsModalStack.getAllPathName()
    const name = paths[paths.length - 1]
    const param = this.settingsModalStack.getParamByIndex(paths.length - 1) as Object | undefined
    if (name === RouteName.SOURCE_PACKAGE_MANAGER) {
      const chrome = this.sourceManagerChrome(param as SourcePackageManagerRouteParam | undefined)
      if (chrome.searchExpanded) {
        this.toggleManagerCatalogSearch(chrome)
        return
      }
    }
    if (name === RouteName.BACKUP_MANAGEMENT && BackupRestoreActivity.isRestoring()) return
    if ((name === RouteName.DEVICE_SYNC_CONNECTION || name === RouteName.DEVICE_SYNC_REVIEW) &&
      (param as DeviceSyncWebDavRouteParam).chrome.busy) return
    this.settingsModalStack.pop()
  }

  private leaveSettingsModalFor(action: () => void, inModal: boolean): void {
    if (inModal) {
      if (!this.settingsModal.isOpen) return
      this.afterSettingsModalDismiss = action
      this.settingsModal.requestClose()
    } else {
      action()
    }
  }

  private finishSettingsModalClose(): void {
    this.settingsModalDestination = undefined
    this.settingsModalNavigation.reset()
    const paths = this.appPathStack.getAllPathName()
    if (paths[paths.length - 1] === SETTINGS_MODAL_ROUTE) this.appPathStack.pop(false)
    const action = this.afterSettingsModalDismiss
    this.afterSettingsModalDismiss = undefined
    action?.()
  }

  @Builder
  private SettingsModal() {
    if (this.settingsModalDestination !== undefined) {
      this.SettingsModalContent()
    }
  }

  @Monitor('selectedTab', 'appForegroundState.revision', 'appearanceState.doubleBackToExit')
  private resetRootBackConfirmation(): void {
    this.lastRootBackAt = undefined
  }

  onBackPress(): boolean {
    const previousRootBackAt = this.lastRootBackAt
    this.lastRootBackAt = undefined
    if (this.readerOpen && this.isReaderRouteVisible()) {
      this.closeReader()
      return true
    }
    if (this.appPathStack.getAllPathName().length > 0) return false
    if (this.selectedTab === TabIndex.BROWSE && this.browseCatalogChrome.searchExpanded) {
      this.setCatalogSearch(this.browseCatalogChrome, false)
      return true
    }
    if (this.selectedTab === TabIndex.LIBRARY && this.libraryTitleBar.selectionMode) {
      this.libraryTitleBar.cancelSelection()
      return true
    }
    if (!this.appearanceState.doubleBackToExit) return false

    // NextE uses a one-second confirmation at the root. Child navigation and
    // transient modes handle Back first. Let the system handle the confirmed exit.
    const now = Date.now()
    if (previousRootBackAt !== undefined && now >= previousRootBackAt &&
      now - previousRootBackAt < ROOT_BACK_CONFIRMATION_MS) return false
    this.lastRootBackAt = now
    this.showToast(AppStrings.get('navigation_back_guard_toast'))
    return true
  }

  private detailAt(index: number): MangaDetailRouteChromeState | undefined {
    if (index < 0 || this.appPathStack.getAllPathName()[index] !== RouteName.MANGA_DETAIL) return undefined
    return (this.appPathStack.getParamByIndex(index) as MangaDetailRouteParam | undefined)?.chrome
  }

  private activePrivateDetail(): MangaDetailRouteChromeState | undefined {
    if (!this.libraryPrivacy.hasProtectedWork) return undefined
    const top = this.appPathStack.size() - 1
    const detail = this.detailAt(top)
    if (detail && this.libraryPrivacy.detailWork(detail)) return detail
    const reader = detail ? top - 1 : top
    if (reader < 0 || this.appPathStack.getAllPathName()[reader] !== RouteName.READER) return undefined
    const owner = this.readerPrivateDetail ?? this.detailAt(reader - 1)
    return owner && this.libraryPrivacy.detailWork(owner) === this.readerSessionConfig.comicId ? owner : undefined
  }

  private releaseDetailReading(detail: MangaDetailRouteChromeState): void {
    const work = this.libraryPrivacy.detailWork(detail)
    if (!work) return
    // A detail opened from Reader pops when it picks a chapter. Keep that
    // Reader protected until it closes, without authorizing a new route.
    if (this.readerOpen && !this.readerClosing && this.isReaderRouteVisible() &&
      this.readerSessionConfig.comicId === work) {
      this.releaseReaderPrivateDetail()
      this.readerPrivateDetail = detail
    } else this.libraryPrivacy.releaseWorkPrivacy(detail)
  }

  private releaseReaderPrivateDetail(): void {
    if (!this.readerPrivateDetail) return
    this.libraryPrivacy.releaseWorkPrivacy(this.readerPrivateDetail)
    this.readerPrivateDetail = undefined
  }

  @Monitor('libraryPrivacy.unlocked', 'libraryPrivacy.categoryId', 'libraryPrivacy.independentShelfOpen',
    'libraryPrivacy.workPrivacyRevision')
  private guardDetailMenuPrivacy(): void {
    if (this.showPrivateRouteLock()) this.detailMenu.close()
  }

  private showPrivateRouteLock(): boolean {
    if ((this.isReaderRouteVisible() || this.isReaderDetailRouteVisible()) &&
      this.privateContinuationSession(this.readerSessionConfig.comicId) &&
      !this.libraryPrivacy.visibleContinuation(this.readerSessionConfig.comicId)) return true
    const owner = this.activePrivateDetail()
    if (owner) return !this.libraryPrivacy.visibleDetail(owner)
    const scope = this.libraryPrivacy.categoryId
    if (scope.length === 0 || this.libraryPrivacy.visibleCategoryId === scope || this.rootNavigation.visible) return false
    const paths = this.appPathStack.getAllPathName()
    const destination = paths[paths.length - 1]
    if (destination === RouteName.READER) return !this.canOpenLibraryComic(this.readerSessionConfig.comicId)
    if (destination !== RouteName.MANGA_DETAIL) return false
    const detail = this.appPathStack.getParamByIndex(paths.length - 1) as MangaDetailRouteParam | undefined
    if (detail === undefined) return false
    const sourceId = detail.sourceId?.trim() ?? ''
    const comic = sourceId.length > 0 ? this.libraryStore.findSourceMangaSummary(sourceId, detail.mangaId) :
      this.libraryStore.getComicSummary(detail.mangaId)
    return !showLibraryComic(comic, this.privateCategoryIds)
  }

  @Monitor('libraryPrivacy.foregroundReauthRevision', 'libraryPrivacy.presenting')
  private offerAutomaticShelfReauth(): void {
    const revision = this.libraryPrivacy.foregroundReauthRevision
    if (!this.libraryPrivacy.presenting || this.handledForegroundReauthRevision === revision) return
    // Consume the foreground request once, even if the user came back to a
    // different tab or dismisses the system authentication.
    this.handledForegroundReauthRevision = revision
    const shelf = this.topPrivateShelf()
    if (this.libraryPrivacy.independentShelfOpen && shelf !== undefined) {
      void this.openPrivateShelf(shelf)
    } else if (!this.libraryPrivacy.independentShelfOpen &&
      this.libraryPrivacy.categoryId.length > 0 && this.isShelfForeground()) {
      void this.unlockPrivateCategory((): boolean => this.isShelfForeground())
    }
  }

  private isShelfForeground(): boolean {
    return this.rootNavigation.visible && this.selectedTab === TabIndex.LIBRARY
  }

  private async unlockPrivateCategory(isCurrent: () => boolean): Promise<void> {
    const category = this.libraryPrivacy.categoryId
    const result = await this.libraryPrivacy.openCategory(this.getUIContext().getHostContext() as common.UIAbilityContext,
      category, (): boolean => isCurrent() && this.libraryPrivacy.categoryId === category &&
        this.privateCategoryIds.has(category), this.libraryPrivacy.independentShelfOpen)
    const message = libraryPrivacyAuthMessage(result)
    if (result !== LibraryPrivacyAuthResult.SUCCESS && message.length > 0) this.showToast(message)
  }

  private async unlockPrivateDetail(owner: MangaDetailRouteChromeState): Promise<void> {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    const result = await this.libraryPrivacy.unlockDetail(context, owner, (): boolean => this.activePrivateDetail() === owner)
    const message = libraryPrivacyAuthMessage(result)
    if (message && this.activePrivateDetail() === owner) this.showToast(message)
  }

  @Builder
  private PrivateRouteLock(search?: SearchRouteParam) {
    Column() {
      Row() {
        KomaIconButton({
          icon: $r('sys.symbol.chevron_left'),
          accessibilityLabel: AppStrings.get('common_back'),
          action: (): void => {
            if (this.isReaderRouteVisible()) this.closeReader()
            else this.appPathStack.pop(false)
          },
        })
      }
      .width('100%')
      .padding({ left: ThemeConstants.SPACE_MD, top: this.layoutSafeArea.topAvoidHeight })
      .justifyContent(FlexAlign.Start)
      Column() {
        LibraryPrivacyUnlockButton({
          isEnabled: this.libraryPrivacy.presenting && !this.libraryPrivacy.authenticating,
          action: (): void => {
            if (search !== undefined) {
              void this.unlockPrivateCategory((): boolean => this.isTopSearchRoute(search))
              return
            }
            const workId = this.readerSessionConfig.comicId
            if (this.privateContinuationSession(workId) && !this.libraryPrivacy.visibleContinuation(workId)) {
              const context = this.getUIContext().getHostContext() as common.UIAbilityContext
              void this.libraryPrivacy.activateContinuationPrivacy(context, workId,
                (): boolean => this.readerSessionConfig.comicId === workId && this.showPrivateRouteLock())
              return
            }
            const detail = this.activePrivateDetail()
            if (detail) void this.unlockPrivateDetail(detail)
            else void this.unlockPrivateCategory((): boolean => this.showPrivateRouteLock())
          },
        })
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(ThemeConstants.BG_SUB)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }

  private mangaDetailWindowClipActive(): boolean {
    return this.detailTransition.eligible &&
      !this.detailTransition.independentPopSurfaceActive &&
      (this.detailTransition.phase === MangaDetailTransitionPhase.OPENING ||
        this.detailTransition.phase === MangaDetailTransitionPhase.CLOSING)
  }

  private reuseShelfSnapshotDuringDetailReturn(): boolean {
    // The source snapshot contains the full shelf, including native tab and
    // resume bars. Keep live layout for the landing and use that image until
    // the existing navigation handoff. Recaptured routes keep their own path.
    return this.selectedTab === TabIndex.LIBRARY &&
      this.detailTransition.seamlessReturnReusesSourceSnapshot()
  }

  private sourceCoverLeftInCard(): number {
    return Math.max(0, Math.min(
      this.detailTransition.handoffWidth,
      this.detailTransition.sourceCoverX - this.detailTransition.handoffX,
    ))
  }

  private sourceCoverTopInCard(): number {
    return Math.max(0, Math.min(
      this.detailTransition.handoffHeight,
      this.detailTransition.sourceCoverY - this.detailTransition.handoffY,
    ))
  }

  private sourceCoverRightInCard(): number {
    return Math.max(this.sourceCoverLeftInCard(), Math.min(
      this.detailTransition.handoffWidth,
      this.detailTransition.sourceCoverX + this.detailTransition.sourceCoverWidth -
        this.detailTransition.handoffX,
    ))
  }

  private sourceCoverBottomInCard(): number {
    return Math.max(this.sourceCoverTopInCard(), Math.min(
      this.detailTransition.handoffHeight,
      this.detailTransition.sourceCoverY + this.detailTransition.sourceCoverHeight -
        this.detailTransition.handoffY,
    ))
  }

  // These nodes are disposable transition resources, not another animation owner. Identity only
  // disables ArkUI's implicit If enter/exit; the coordinator still owns all 350ms geometry/opacity.
  @Builder
  private MangaDetailCardSnapshotSlice(
    sliceX: number,
    sliceY: number,
    sliceWidth: number,
    sliceHeight: number,
  ) {
    if (
      this.detailTransition.cardSnapshot !== undefined &&
      sliceWidth > 0 &&
      sliceHeight > 0
    ) {
      Stack({ alignContent: Alignment.TopStart }) {
        Image(this.detailTransition.cardSnapshot)
          .width(this.detailTransition.handoffWidth)
          .height(this.detailTransition.handoffHeight)
          .objectFit(ImageFit.Fill)
          .syncLoad(true)
          .position({
            x: -sliceX,
            y: -sliceY,
          })
          .hitTestBehavior(HitTestMode.None)
          .transition(TransitionEffect.IDENTITY)
      }
      .width(sliceWidth)
      .height(sliceHeight)
      .position({
        x: sliceX,
        y: sliceY,
      })
      .clip(true)
      .hitTestBehavior(HitTestMode.None)
      .transition(TransitionEffect.IDENTITY)
    }
  }

  @Builder
  private MangaDetailSourceCardRemainder() {
    Stack({ alignContent: Alignment.TopStart }) {
      this.MangaDetailCardSnapshotSlice(
        0,
        0,
        this.detailTransition.handoffWidth,
        this.sourceCoverTopInCard(),
      )
      this.MangaDetailCardSnapshotSlice(
        0,
        this.sourceCoverTopInCard(),
        this.sourceCoverLeftInCard(),
        this.sourceCoverBottomInCard() - this.sourceCoverTopInCard(),
      )
      this.MangaDetailCardSnapshotSlice(
        this.sourceCoverRightInCard(),
        this.sourceCoverTopInCard(),
        this.detailTransition.handoffWidth - this.sourceCoverRightInCard(),
        this.sourceCoverBottomInCard() - this.sourceCoverTopInCard(),
      )
      this.MangaDetailCardSnapshotSlice(
        0,
        this.sourceCoverBottomInCard(),
        this.detailTransition.handoffWidth,
        this.detailTransition.handoffHeight - this.sourceCoverBottomInCard(),
      )
    }
    .width(this.detailTransition.handoffWidth)
    .height(this.detailTransition.handoffHeight)
    .position({
      x: this.detailTransition.handoffX,
      y: this.detailTransition.handoffY,
    })
    // The cropped cover slot on a list row should reveal that row's background
    // while the flying cover is still on its way back.
    .backgroundColor(this.detailTransition.sourceSurfaceBackground ?? Color.Transparent)
    .borderRadius(this.detailTransition.sourceSurfaceRadius)
    .clip(true)
    .opacity(this.detailTransition.cardOpacity)
    .zIndex(2)
    .hitTestBehavior(HitTestMode.None)
    .transition(TransitionEffect.IDENTITY)
  }

  @Builder
  private MangaDetailSourceSurfaceSnapshot() {
    if (this.detailTransition.sourceSnapshot !== undefined) {
      // Keep the material and its contents in the same source surface so gradients stay continuous.
      Image(this.detailTransition.sourceSnapshot)
        .width(this.detailTransition.sourceSnapshotWidth)
        .height(this.detailTransition.sourceSnapshotHeight)
        .objectFit(ImageFit.Fill)
        .syncLoad(true)
        .position({
          x: this.detailTransition.sourceSnapshotX,
          y: this.detailTransition.sourceSnapshotY,
        })
        .scale({
          x: this.detailTransition.sourceSurfaceScale,
          y: this.detailTransition.sourceSurfaceScale,
          centerX: this.detailTransition.rootWidth / 2 - this.detailTransition.sourceSnapshotX,
          centerY: this.detailTransition.rootHeight / 2 - this.detailTransition.sourceSnapshotY,
        })
        .brightness(this.detailTransition.sourceSurfaceBrightness)
        .hitTestBehavior(HitTestMode.None)
        .transition(TransitionEffect.IDENTITY)
    }
  }

  @Builder
  private MangaDetailFlightCover(token: number, source: MangaDetailTransitionCoverSource | undefined) {
    if (source !== undefined && source.uri.length > 0) {
      CachedCoverImage({
        uri: source.uri,
        sourceRuntimeId: source.sourceRuntimeId,
        sourceImageId: source.sourceImageId,
        sourceMangaUrl: source.sourceMangaUrl,
        sourceCoverHeaders: source.sourceCoverHeaders,
        sourceKind: source.sourceKind,
        remoteServerId: source.remoteServerId,
        decodeMaxEdge: source.decodeMaxEdge,
        onReady: (): void => {
          if (this.detailTransition.owns(token) && sameTransitionCover(source, this.detailTransition.coverSource)) {
            this.detailTransition.markCoverResourceReady()
          }
        },
      }).transition(TransitionEffect.IDENTITY)
    }
  }

  private topPrivateShelf(): SecondaryShelfChrome | undefined {
    const names = this.appPathStack.getAllPathName()
    const top = names.length - 1
    return names[top] === RouteName.PRIVATE_SHELF ?
      this.appPathStack.getParamByIndex(top) as SecondaryShelfChrome : undefined
  }

  private privateShelfSearchAllowed(): boolean {
    return this.libraryPrivacy.independentShelfVisible &&
      this.appPathStack.getAllPathName().includes(RouteName.PRIVATE_SHELF)
  }

  private isTopSearchRoute(param: SearchRouteParam): boolean {
    const top = this.appPathStack.size() - 1
    return top >= 0 && this.appPathStack.getParamByIndex(top) === param
  }

  private allowPrivateShelfWork(comicId: ComicId): boolean {
    if (!this.privateShelfSearchAllowed() ||
      !isPrivateLibraryComic(this.libraryStore.getComicSummary(comicId), this.privateCategoryIds)) return false
    // Search and resume may open a work from another private category.
    // Limit the grant to that work and keep the selected category and scroll position.
    this.privateShelfOpenedComicId = comicId
    return true
  }

  private openShelfSearch(privateShelf: boolean): void {
    if (privateShelf && (this.topPrivateShelf() === undefined || !this.privateShelfSearchAllowed())) return
    RouterHelper.openSearch({ privateShelf })
  }

  private async openPrivateShelf(shelf?: SecondaryShelfChrome): Promise<void> {
    // An empty shelf owns a route but no grant. After the first private category is
    // added, authenticate on that same route and never grant access to a later visit.
    const isCurrent = (): boolean => shelf === undefined ? this.isShelfForeground() && this.appPathStack.size() === 0 :
      this.topPrivateShelf() === shelf
    if (!isCurrent()) return
    const current = this.libraryPrivacy.categoryId
    const category = shelf !== undefined && this.privateCategoryIds.has(current) ? current :
      this.libraryStore.listCustomCategories().find((item): boolean => item.isPrivate === true)?.id ?? ''
    if (category.length > 0) {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      const result = await this.libraryPrivacy.openCategory(context, category,
        (): boolean => isCurrent() && this.privateCategoryIds.has(category), true)
      if (!isCurrent()) return
      if (result !== LibraryPrivacyAuthResult.SUCCESS) {
        const message = libraryPrivacyAuthMessage(result)
        if (message.length > 0) this.showToast(message)
        return
      }
    }
    if (shelf === undefined) {
      this.appPathStack.pushPath({ name: RouteName.PRIVATE_SHELF, param: new SecondaryShelfChrome() })
    }
  }

  private secondaryShelfTitleBarOptions(chrome: SecondaryShelfChrome, name: string, visible: boolean): Record<string, Object> {
    const selecting = visible && chrome.titleBar.selectionMode
    const title = selecting ? (chrome.titleBar.batchProgress ||
      AppStrings.format('library_selected_count', chrome.titleBar.selectedCount)) : name
    const options = this.navDestTitleBarOpts(title)
    // Like the ordinary shelf, keep heading clearance inside the scrolling
    // content so covers can pass under the native title's gradient blur.
    const content = options['content'] as Record<string, Object>
    // HDS retains the previous native controls when their options are omitted.
    const titleOwnsActions = visible && (!chrome.header.enabled || selecting)
    content['menu'] = { 'value': titleOwnsActions ? chrome.titleBar.menuItems : [],
      'maxCount': selecting || chrome.titleBar.openUpdates ? 3 : 2 } as Record<string, Object>
    content['backIcon'] = selecting ? {
      'label': AppStrings.get('common_cancel'), 'icon': $r('sys.symbol.xmark'),
      'action': (): void => { chrome.titleBar.cancelSelection() },
    } as Record<string, Object> : {} as Record<string, Object>
    return options
  }

  @Builder
  private SecondaryShelfHeader(chrome: SecondaryShelfChrome, name: string) {
    if (chrome.header.enabled) {
      LibraryModernHeader({
        state: chrome.header,
        shelfScroller: chrome.header.shelfScroller ?? chrome.scroller,
        title: name,
        topInset: this.layoutSafeArea.topAvoidHeight,
        selecting: chrome.titleBar.selectionMode,
        collapseAllChrome: this.isCompactChrome(),
        showBackButton: true,
        destinationUpdates: chrome.titleBar.openUpdates !== undefined,
        onUpdates: (): void => { chrome.titleBar.openUpdates?.() },
        onClose: (): void => { this.appPathStack.pop() },
        onSearch: (): void => { chrome.titleBar.menuItems[0]?.content?.action?.() },
        onMore: (): void => {
          chrome.titleBar.menuItems.find((item) => item.content?.componentId === PRIVATE_SHELF_MORE_BUTTON)?.content?.action?.()
        },
      })
    }
  }

  private completedServerChapters(context: common.UIAbilityContext, id: string,
    validation?: OfflineDownloadManifestValidation): Set<string> | undefined {
    const manifest = validation?.manifest
    const verified = validation?.status === OfflineDownloadedChapterStatus.DOWNLOADED &&
      manifest?.comicId === id && suwayomiDownloadIdentity(id, manifest.chapterId) ? manifest.chapterId : undefined
    try {
      const queue = new OfflineDownloadQueueStore(komaContentStorageBase(context), komaRuntimeStorageKey(context))
      const completed = SuwayomiWork.completedChapters(queue.loadComicSnapshot(id).entries)
      if (verified) completed.add(verified)
      return completed
    } catch (_error) {
      return verified ? new Set([verified]) : undefined
    }
  }

  // A server shelf pick or release can be newer than the phone catalogue.
  // Resolve the complete sequence without adding the book to the phone.
  /** @throws 显示本次打开失败，保留手机目录与原阅读进度。 */
  private async readerServerCatalogue(server: string, comicId: string): Promise<Comic | undefined> {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    const work = new SuwayomiWork(context, server, comicId)
    try {
      return await work.load(false, () => this.libraryStore.getComic(comicId),
        () => this.completedServerChapters(context, comicId))
    } finally {
      work.dispose()
    }
  }

  // Updates target a specific release. A random shelf pick only has a summary,
  // so resolve the resume point after reconciling the server catalogue.
  private async readServerWork(server: string | undefined, route: SuwayomiVisibility,
    comicId: string, chapterId?: string, entry?: ReaderCardEntry, scope?: ReaderShelfScope): Promise<void> {
    if (!route.shown || !server || !this.canOpenLibraryComic(comicId)) return
    if (scope ? this.historyResumeLoadingTimer >= 0 : route.updates.busy) return
    const visit = route.visits
    const generation = this.sourceReaderOpenRequest
    const current = (): boolean => route.shown && route.visits === visit && this.appForegroundState.active &&
      generation === this.sourceReaderOpenRequest && this.canOpenLibraryComic(comicId)
    const timer = scope ? this.startHistoryResumeLoading(current) : undefined
    if (!scope) route.updates.busy = true
    try {
      if (chapterId) {
        const retained = await this.readOfflineReaderChapter(comicId, chapterId)
        if (!current()) return
        if (retained?.status === OfflineDownloadedChapterStatus.DOWNLOADED) {
          await this.openDownloadedChapter(comicId, chapterId, retained, entry)
          return
        }
      }
      const comic = await this.readerServerCatalogue(server, comicId)
      if (!current() || !comic) return
      const target = chapterId ?? this.readerChapterIdForComic(comic)
      // With no resume or unread chapter, let the reader restart in catalogue
      // order. A missing explicit ID must never silently open another chapter.
      if (target === undefined ? comic.chapters.length > 0 : comic.chapters.some((row: Chapter): boolean => row.id === target)) {
        await this.openReader(comicId, target, 'resume', comic, undefined, undefined, entry, undefined, scope)
      } else this.showToast(AppStrings.get('suwayomi_missing_chapter'))
    } catch (error) {
      if (current()) this.showToast(privateLibraryFailureMessage(error as Error, 'Suwayomi'))
    } finally {
      if (timer !== undefined && this.historyResumeLoadingTimer === timer) this.closeHistoryResumeLoading()
      if (!scope) route.updates.busy = false
    }
  }

  @Builder
  private ServerUpdatesDestination(param: SuwayomiRoute, route: SuwayomiVisibility) {
    HdsNavDestination() {
      ReaderSourceSurface({ entry: this.readerBackdrop(route.updates), detailSurfaceId: route.updates.transitionSurfaceId }) {
        SuwayomiBrowsePage({ params: param, routeVisibility: route,
          onNavigate: (target: SuwayomiRoute): void => { this.pushSuwayomi(target) },
          onRead: (comic: string, chapter: string, entry: ReaderCardEntry): void => {
            void this.readServerWork(param.expectedServerId, route, comic, chapter, entry)
          },
        })
      }
    }
    .id(route.updates.transitionSurfaceId)
    .titleBar(this.libraryUpdatesTitleBarOptions(route.updates, route))
    .dynamicHideTitleBar(this.compactDynamicHideTitleBar(false, false, route.updates.selecting))
    .bindToScrollable([route.updates.scroller])
    .onBackPressed((): boolean => {
      if (!route.updates.selecting) return false
      if (!route.updates.busy || route.selectionProgress) route.updates.exitSelection(this.getUIContext())
      return true
    })
    .onShown((): void => { route.show() })
    .onHidden((): void => { route.hide() })
  }

  @Builder
  private ServerSourceDestination(param: SuwayomiRoute, route: SuwayomiVisibility) {
    HdsNavDestination() {
      this.SuwayomiContent(param)
    }
    .id(route.browse.transitionSurfaceId)
    .onBackPressed((): boolean => {
      if (!route.browse.query.length && !route.browse.filterCount) return false
      route.browse.clearListingSearch()
      return true
    })
    .onDisAppear((): void => { this.disposeSourceBrowseFieldContent(route.browse) })
    .onShown((): void => {
      route.show()
      route.browse.resume()
    })
    .onHidden((reason: VisibilityChangeReason): void => {
      route.hide()
      route.browse.hide(reason === VisibilityChangeReason.CONTENT_COVER)
      this.sourceBrowseMenu.close()
    })
    .titleBar(this.suwayomiTitle(param))
    .dynamicHideTitleBar(this.compactDynamicHideTitleBar(true, false, route.browse.focusedSearchFieldId.length > 0))
    .bindToScrollable([route.browse.scroller])
  }

  @Builder
  private SecondaryShelfBody(chrome: SecondaryShelfChrome, server?: SuwayomiRoute) {
    // A pushed shelf has no root tabs. Its own backdrop must include the
    // title and category rail, including when a reordered return needs a new image.
    ReaderSourceSurface({ entry: this.readerBackdrop(chrome), detailSurfaceId: chrome.transitionSurfaceId }) {
      if (server) {
        this.SuwayomiContent(server)
      } else {
        this.ShelfContent(chrome)
      }
      this.SecondaryShelfHeader(chrome, server ? server.title || AppStrings.get('route_suwayomi_title') :
        AppStrings.get('library_private_shelf'))
    }
  }

  @Builder
  private SuwayomiContent(param: SuwayomiRoute) {
    SuwayomiBrowsePage({
      params: param, routeVisibility: param.visibility,
      onMigrationRequested: (request: SuwayomiMigrationRequest): void => {
        const ids = request.origins.map((origin: SuwayomiMigrationOrigin): string => origin.comic.id)
        void this.openMangaMigration(ids, false, false, request)
      },
      onRandomReading: (server: string, comic: string, scope: ReaderShelfScope): void => {
        if (param.visibility?.shelf) void this.readServerWork(server, param.visibility, comic, undefined, undefined, scope)
      },
      onRepair: (): void => {
        if (param.visibility?.shown && param.visibility.shelf) {
          this.appPathStack.replacePath({ name: RouteName.SUWAYOMI_SERVER })
        }
      },
      onNavigate: (target: SuwayomiRoute): void => {
        this.pushSuwayomi(target, param.screen === 'source' ? param.visibility?.browse : undefined)
      },
    })
  }

  private suwayomiScrollers(param: SuwayomiRoute): Scroller[] {
    const route = param.visibility
    if (!route) return []
    if (param.screen === 'extensions') return route.catalog.managerScrollers
    if (param.screen === 'categories') return [route.categories.scroller]
    if (param.screen === 'sources' || param.screen === 'downloads' || param.screen === 'stores') {
      return [route.catalog.scroller]
    }
    const chrome = route.shelf
    if (!chrome || chrome.header.enabled && !chrome.titleBar.selectionMode) return []
    return [chrome.header.shelfScroller ?? chrome.scroller]
  }

  @Builder
  private PrivateShelfDestination(chrome: SecondaryShelfChrome) {
    HdsNavDestination() {
      if (this.libraryPrivacy.independentShelfVisible) {
        this.SecondaryShelfBody(chrome)
      } else {
        Column() {
          if (this.privateCategoryIds.size === 0) {
            KomaEmptyState({
              centered: true,
              icon: $r('sys.symbol.lock'),
              title: AppStrings.get('library_private_shelf_empty'),
              showAction: true,
              actionLabel: AppStrings.get('settings_row_library_categories_title'),
              action: (): void => { this.openLibraryCategories() },
            })
          } else {
            LibraryPrivacyUnlockButton({
              isEnabled: this.libraryPrivacy.presenting && !this.libraryPrivacy.authenticating,
              action: (): void => { void this.openPrivateShelf(chrome) },
            })
          }
        }
        .width('100%').height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor(ThemeConstants.BG_SUB)
      }
    }
    .id(chrome.transitionSurfaceId)
    .backgroundColor(ThemeConstants.BG_SUB)
    .titleBar(this.secondaryShelfTitleBarOptions(chrome, AppStrings.get('library_private_shelf'), this.libraryPrivacy.independentShelfVisible))
    .hideTitleBar(this.libraryPrivacy.independentShelfVisible && chrome.header.enabled && !chrome.titleBar.selectionMode)
    .bindToScrollable(chrome.header.enabled && !chrome.titleBar.selectionMode ?
      [] : [chrome.header.shelfScroller ?? chrome.scroller])
    .onShown((): void => { chrome.navigation.visible = true })
    .onHidden((): void => { chrome.navigation.visible = false })
    .onWillDisappear((): void => {
      this.privateShelfOpenedComicId = ''
      this.libraryPrivacy.leaveCategory()
    })
    .onBackPressed((): boolean => {
      if (!this.libraryPrivacy.independentShelfVisible || !chrome.titleBar.selectionMode) return false
      chrome.titleBar.cancelSelection()
      return true
    })
  }

  @Builder
  private ShelfContent(privateChrome?: SecondaryShelfChrome) {
    LibraryPage({
      libraryScroller: privateChrome?.scroller ?? this.libraryScroller,
      onRootScroll: (offset: number, state: ScrollState): void => {
        if (privateChrome === undefined) this.onRootTabScroll(TabIndex.LIBRARY, offset, state)
      },
      rootNavigation: privateChrome?.navigation ?? this.rootNavigation,
      privateShelf: privateChrome !== undefined,
      libraryStore: this.libraryStore,
      libraryPageUpdates: this.libraryPageUpdates,
      libraryRevision: this.libraryRevision,
      shelfRemovalRevision: this.shelfRemovalRevision,
      readerSessionStore: this.readerSessionStore,
      readerProgressRevision: this.readerProgressRevision,
      readingPresentationChange: this.readingPresentationChange,
      continueReadingCard: privateChrome === undefined ? this.continueReadingCard : createLibraryContinueReadingCard([]),
      scopedContinueReadingCard: privateChrome === undefined ? this.scopedContinueReadingCard : this.privateShelfContinueReadingCards[0],
      modernHeader: privateChrome?.header ?? this.libraryModernHeader,
      modernSurfaceId: privateChrome?.transitionSurfaceId ?? MANGA_DETAIL_MODERN_SHELF_SURFACE_ID,
      modernContinueReadingCards: privateChrome === undefined ? this.modernContinueReadingCards : this.privateShelfContinueReadingCards,
      presentationByComicId: this.presentationByComicId,
      sourceRegistry: this.sourceRegistry,
      libraryPersistenceService: this.ensureLibraryPersistenceService(),
      onOpenMangaDetail: (comicId: ComicId, scope: ReaderShelfScope) => {
        this.openLibraryMangaDetail(comicId, false, undefined, scope)
      },
      onRandomReading: (comicId: ComicId, scope: ReaderShelfScope) => {
        this.openLibraryContinueReading(comicId, privateChrome !== undefined, undefined, scope)
      },
      onContinueReading: (comicId: ComicId, bounds: ReaderCardBounds) => {
        this.openLibraryContinueReading(comicId, privateChrome !== undefined, new ReaderCardEntry(bounds, privateChrome))
      },
      onProgressStoreReloadRequested: () => {
        this.reloadReaderSessionStore('bootstrap_sync')
      },
      onReadingStateChanged: (comicIds: string[]): void => { this.refreshReadingPresentation(comicIds) },
      onRefresh: async (category?: LibraryUpdateCategoryTarget): Promise<void> => {
        await this.refreshBookshelf(category)
      },
      onImportRequested: () => {
        this.openImport()
      },
      onSearchRequested: () => {
        this.openShelfSearch(privateChrome !== undefined)
      },
      onMigrationRequested: (comicIds: string[]): void => {
        void this.openMangaMigration(comicIds, false)
      },
      onOpenUpdatesRequested: (): void => {
        RouterHelper.pushLibraryUpdates()
      },
      onOpenPrivateShelfRequested: (): void => { void this.openPrivateShelf() },
      onOpenCategoriesRequested: (): void => { this.openLibraryCategories() },
      onOpenDownloadsRequested: () => {
        this.openSettingsSecondary(RouteName.DOWNLOADS)
      },
      onTitleBarChange: (presentation: LibraryTitleBarPresentation) => {
        if (privateChrome === undefined) this.libraryTitleBar = presentation
        else privateChrome.titleBar = presentation
      },
      onRemoveComicRequested: (comicId: ComicId) => {
        return this.handleRemoveComicRequested(comicId)
      },
      onRemoveComicsRequested: (comicIds: ComicId[]) => {
        return this.handleRemoveComicsRequested(comicIds)
      },
      onEditCategoriesRequested: (comicIds: ComicId[], added: string[], removed: string[]): void => {
        this.editShelfCategories(comicIds, added, removed)
      }
    })
  }

  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      // Application-scoped bridged WebView: history and shelf reader entries
      // must not depend on SourceBrowsePage still being mounted.
      SourceWebFetchBridgeHost()
      if (this.detailTransition.eligible && this.detailTransition.sourceSnapshot !== undefined &&
        !this.detailTransition.independentPopSurfaceActive && (!this.detailTransition.isCoverExpand() ||
          this.detailTransition.phase === MangaDetailTransitionPhase.OPENING ||
          this.detailTransition.phase === MangaDetailTransitionPhase.CLOSING ||
          this.detailTransition.phase === MangaDetailTransitionPhase.POST_POP_HANDOFF)) {
        this.MangaDetailSourceSurfaceSnapshot()
      }
      if (this.languageState.effectiveLocale.length >= 0) {
        Stack({ alignContent: Alignment.TopStart }) {
        HdsNavigation(this.appPathStack) {
          ReaderSourceSurface({ entry: this.readerBackdrop(), detailSurfaceId: MANGA_DETAIL_ROOT_TABS_ID }) {
          HdsTabs({ controller: this.tabController }) {
            TabContent() {
              Stack({ alignContent: Alignment.TopStart }) {
              this.ShelfContent(undefined)
              // Keep the rail inside its TabContent. HDS owns its visibility
              // and stacking during both tab changes and navigation pops.
              if (this.libraryModernHeader.enabled) {
                LibraryModernHeader({
                  state: this.libraryModernHeader,
                  shelfScroller: this.libraryModernHeader.shelfScroller ?? this.libraryScroller,
                  title: tabLabel(TabIndex.LIBRARY),
                  topInset: this.layoutSafeArea.topAvoidHeight,
                  selecting: this.libraryTitleBar.selectionMode,
                  collapseAllChrome: this.isCompactChrome(),
                  updatesUnseen: this.libraryUpdatesUnseen,
                  onSearch: (): void => { RouterHelper.openSearch({}) },
                  onUpdates: (): void => { RouterHelper.pushLibraryUpdates() },
                  onMore: (): void => {
                    this.libraryTitleBar.menuItems.find((item: HdsNavigationMenuItemOptions): boolean =>
                      item.content?.componentId === 'library-title-more')?.content?.action?.()
                  },
                })
              }
              }
              .width('100%').height('100%')
              .id(MANGA_DETAIL_MODERN_SHELF_SURFACE_ID)
              .scale({
                x: this.detailTransition.seamlessSourceScale(MANGA_DETAIL_MODERN_SHELF_SURFACE_ID),
                y: this.detailTransition.seamlessSourceScale(MANGA_DETAIL_MODERN_SHELF_SURFACE_ID),
                centerX: '50%', centerY: '50%',
              })
              .brightness(this.detailTransition.seamlessSourceBrightness(MANGA_DETAIL_MODERN_SHELF_SURFACE_ID))
            }.tabBar(this.TabIcon(tabLabel(TabIndex.LIBRARY), TabIndex.LIBRARY))
              .attributeModifier(this.rootTabMotion.pose(TabIndex.LIBRARY))

            TabContent() {
              BrowsePage({
                chrome: this.browseCatalogChrome,
                rootSection: this.sourceBrowseState.displayedRootSection,
                browseScroller: this.rootTabScrollers[TabIndex.BROWSE],
                onRootScroll: (offset: number, state: ScrollState): void => { this.onRootTabScroll(TabIndex.BROWSE, offset, state) },
                active: this.selectedTab === TabIndex.BROWSE,
                rootNavigation: this.rootNavigation,
                sourceRegistry: this.sourceRegistry,
                libraryStore: this.libraryStore,
                libraryPersistenceService: this.ensureLibraryPersistenceService(),
                onLibraryChanged: () => {
                  this.refreshLibrarySnapshot()
                  this.selectRootTab(TabIndex.LIBRARY)
                },
                onOpenReader: (comicId: string, chapterId?: string) => {
                  void this.openReader(comicId, chapterId)
                },
                onOpenSourcePackageManager: () => {
                  this.openSettingsSecondary(RouteName.SOURCE_PACKAGE_MANAGER)
                },
                onConfigurePrivateSource: (key: PrivateBrowseSourceKey): void => { this.configureBrowsePrivateLibrary(key) },
                onOpenKomgaBrowse: () => {
                  this.pushPrivateLibrary(RouteName.KOMGA_BROWSE)
                },
                onOpenKavitaBrowse: () => {
                  this.pushPrivateLibrary(RouteName.KAVITA_BROWSE)
                },
                onOpenSuwayomiBrowse: (): void => { this.pushSuwayomi() },
                onOpenOpdsBrowse: () => {
                  this.pushPrivateLibrary(RouteName.OPDS_BROWSE)
                },
                onOpenWebDavBrowse: () => {
                  this.pushPrivateLibrary(RouteName.WEBDAV_BROWSE)
                }
              })
            }.tabBar(this.TabIcon(tabLabel(TabIndex.BROWSE), TabIndex.BROWSE))
              .attributeModifier(this.rootTabMotion.pose(TabIndex.BROWSE))

            TabContent() {
              HistoryPage({
                libraryPageUpdates: this.libraryPageUpdates,
                scroller: this.rootTabScrollers[TabIndex.HISTORY],
                onRootScroll: (offset: number, state: ScrollState): void => { this.onRootTabScroll(TabIndex.HISTORY, offset, state) },
                libraryStore: this.libraryStore,
                libraryRevision: this.libraryRevision,
                active: this.selectedTab === TabIndex.HISTORY,
                returningFromReader: this.readerClosing && this.readerBackdrop() instanceof ReaderCardEntry,
                rootNavigation: this.rootNavigation,
                readerSessionStore: this.readerSessionStore,
                readerProgressRevision: this.readerProgressRevision,
                readingPresentationChange: this.readingPresentationChange,
                onReadingStateChanged: (comicIds: string[]): void => { this.refreshReadingPresentation(comicIds) },
                onRefresh: async (): Promise<void> => { await this.syncFromRootRefresh() },
                onOpenDetail: (comicId: ComicId, source?: SourceReadHistoryEntry, remote?: RemoteReadHistoryEntry) => {
                  this.openHistoryDetail(comicId, source, remote)
                },
                onOpenReader: (comicId: ComicId, chapterId: string | undefined, entry: ReaderCardEntry) => {
                  this.cancelHistoryResume()
                  const comic = this.libraryStore.getComicSummary(comicId)
                  if (comic?.sourceRuntimeId?.startsWith('mihon:')) {
                    void this.resumeMihonFromHistory(comicId, entry)
                    return
                  }
                  // A history row resumes the work, including progress received
                  // since it was rendered. Explicit chapter opens keep their ID.
                  const sourceResume = comic?.sourceRuntimeId !== undefined && comic.remoteResourceId !== undefined
                  void this.openReader(comicId, sourceResume ? undefined : chapterId, 'resume', undefined, undefined,
                    undefined, entry)
                },
                onOpenSourceReader: (request: SourceReaderSessionRequest, entry: ReaderCardEntry) => {
                  void this.resumeSourceFromHistory(request, entry)
                },
                onOpenRemoteReader: (entry: RemoteReadHistoryEntry) => {
                  this.cancelHistoryResume()
                  this.openRemoteHistory(entry)
                }
              })
            }.tabBar(this.TabIcon(tabLabel(TabIndex.HISTORY), TabIndex.HISTORY))
              .attributeModifier(this.rootTabMotion.pose(TabIndex.HISTORY))

            TabContent() {
              SettingsPage({
                active: this.selectedTab === TabIndex.SETTINGS,
                rootNavigation: this.rootNavigation,
                enhancementModelsRevision: this.enhancementModelsRevision,
                onEnhancementModelsChanged: () => { this.enhancementModelsRevision += 1 },
                scroller: this.rootTabScrollers[TabIndex.SETTINGS],
                onRootScroll: (offset: number, state: ScrollState): void => { this.onRootTabScroll(TabIndex.SETTINGS, offset, state) },
            preferencesRestoreRevision: this.applicationSettingsRestoreRevision,
                pane: 'root',
                onOpenMembershipAccount: () => {
                  if (MEMBERSHIP_ENABLED && appMembership.account !== undefined &&
                    !this.appPathStack.getAllPathName().includes(RouteName.MEMBERSHIP_ACCOUNT)) {
                    this.appPathStack.pushPath({ name: RouteName.MEMBERSHIP_ACCOUNT })
                  }
                },
                onLibraryPreferencesChanged: () => { this.libraryPageUpdates.preferencesRevision += 1 },
                libraryStore: this.libraryStore,
                libraryPersistenceService: this.ensureLibraryPersistenceService(),
                sourceRegistry: this.sourceRegistry,
                onOpenSettingsPane: (pane: SettingsPaneKey, rowKey?: string) => {
                  this.openSettingsPane(pane, rowKey, true)
                },
                onOpenKomgaSettings: () => {
                  this.openSettingsSecondary(RouteName.KOMGA_SERVER)
                },
                onOpenKavitaSettings: () => {
                  this.openSettingsSecondary(RouteName.KAVITA_SERVER)
                },
                onOpenSuwayomiSettings: (): void => { this.openSettingsSecondary(RouteName.SUWAYOMI_SERVER) },
                onOpenOpdsSettings: () => {
                  this.openSettingsSecondary(RouteName.OPDS_SERVER)
                },
                onOpenWebDavSettings: () => {
                  this.openSettingsSecondary(RouteName.WEBDAV_SERVER)
                },
                onOpenSourcePackageManager: () => {
                  this.openSettingsSecondary(RouteName.SOURCE_PACKAGE_MANAGER)
                },
                onOpenLibraryCategories: (): void => { this.openLibraryCategories() },
                onOpenDownloads: () => {
                  this.openSettingsSecondary(RouteName.DOWNLOADS)
                },
                onOpenImportRequested: () => {
                  this.openImport()
                },
                onRefreshLocalFolders: () => this.rescanLocalLibraryFolders(),
                onLibraryChanged: () => {
                  this.refreshLibrarySnapshot()
                }
              })
            }.tabBar(this.TabIcon(tabLabel(TabIndex.SETTINGS), TabIndex.SETTINGS))
              .attributeModifier(this.rootTabMotion.pose(TabIndex.SETTINGS))
          }
          .id(MANGA_DETAIL_ROOT_TABS_ID)
          .onTouch((event: TouchEvent): void => {
            if (event.type !== TouchType.Move) noteRootTouch()
          })
          .visibility(this.reuseShelfSnapshotDuringDetailReturn() ? Visibility.Hidden : Visibility.Visible)
          .barOverlap(true)
          .barPosition(BarPosition.End)
          .barMode(BarMode.Fixed)
          .scrollable(false)
          .animationDuration(0)
          .barFloatingStyle(this.rootTabsFloatingStyle)
          // barOverlap independently enables COMPONENT_THICK even without a material.
          .blurStrategy(komaBlurDisabled() ? BlurStrategy.DISABLE : BlurStrategy.ADAPTIVE)
          .barBackgroundBlurStyle(komaBlurDisabled() ? BlurStyle.NONE : BlurStyle.COMPONENT_THICK)
          .onAppear(() => {
            this.rootTabsMounted = true
            this.applyBottomBarDisplayMode()
          })
          .onTabBarClick((index: number) => {
            if (index < 0 || index >= this.tabBounces.length) return
            this.tabBounces[index].trigger += 1
          })
          .onChange((index: number) => {
            this.leaveLibrarySelection(index)
            this.changeSelectedTab(index)
            this.rootNavigation.libraryTabActive = index === TabIndex.LIBRARY
            this.restoreBottomBar()
            if (index === TabIndex.HISTORY) appDeviceSync.historyOpened()
            if (index === TabIndex.LIBRARY) appDeviceSync.bookshelfOpened()
          })
          }
        }
        .titleBar(this.titleBarOptions())
        .hideTitleBar(this.isModernLibraryTab() && !this.libraryTitleBar.selectionMode)
        .systemBarStyle(
          this.isModernLibraryTab() ? { statusBarContentColor: optionalColor(ThemeConstants.TEXT_PRIMARY)?.color } : undefined,
          this.isModernLibraryTab() ? { statusBarContentColor: optionalColor(ThemeConstants.TEXT_PRIMARY)?.color } : undefined
        )
        // Bind title blur to the same selection, including programmatic switches.
        .bindToScrollable(this.isModernLibraryTab()
          ? (this.libraryTitleBar.selectionMode ? [this.libraryModernHeader.shelfScroller ?? this.libraryScroller] : [])
          : [this.rootTabScrollers[this.selectedTab]])
        .titleMode(HdsNavigationTitleMode.MINI)
        .hideBackButton(this.selectedTab !== TabIndex.LIBRARY || !this.libraryTitleBar.selectionMode)
        .dynamicHideTitleBar(this.compactDynamicHideTitleBar(
          this.selectedTab === TabIndex.BROWSE && this.browseCatalogChrome.searchExpanded,
          false,
          (this.selectedTab === TabIndex.LIBRARY && this.libraryTitleBar.selectionMode) ||
            (this.selectedTab === TabIndex.BROWSE && this.browseCatalogChrome.search.searchFocused),
        ))
        .navDestination(this.AppDestination)
        .customNavContentTransition((from: NavContentInfo, to: NavContentInfo,
          operation: NavigationOperation): NavigationAnimatedTransition | undefined =>
          MangaDetailTransitionCoordinator.transition(this.getUIContext(), from, to, operation) ??
          this.readerNavTransition(from, to, operation))
        .mode(NavigationMode.Stack)
        .accessibilityLevel(this.showPrivateRouteLock() ? 'no-hide-descendants' : 'auto')
        .onAppear(() => {
          this.rootNavigationMounted = true
          this.tryStartPendingContinuationTask()
        })
        .onNavBarStateChange((visible: boolean) => {
          this.rootNavigation.visible = visible
          if (visible) {
            if (!this.rootNavigationMounted) this.rootNavigationMounted = true
            this.tryStartPendingContinuationTask()
            this.publishDeferredReaderBackgroundPresentation()
            const comicId = this.pendingMihonResume
            this.pendingMihonResume = undefined
            if (comicId !== undefined) void this.openMihonImportedWork(comicId)
          } else this.resetRootBackConfirmation()
        })
        .width(this.mangaDetailWindowClipActive() ? Math.max(1, this.detailTransition.rootWidth) : '100%')
        .height(this.mangaDetailWindowClipActive() ? Math.max(1, this.detailTransition.rootHeight) : '100%')
        .position({ x: this.mangaDetailWindowClipActive() ? -this.detailTransition.clipX : 0,
          y: this.mangaDetailWindowClipActive() ? -this.detailTransition.clipY : 0 })
        .id(MANGA_DETAIL_ROOT_ID)
        .backgroundColor(this.detailTransition.eligible ? Color.Transparent : ThemeConstants.BG_SUB)
        }
        .width(this.mangaDetailWindowClipActive() ? Math.max(1, this.detailTransition.clipWidth) : '100%')
        .height(this.mangaDetailWindowClipActive() ? Math.max(1, this.detailTransition.clipHeight) : '100%')
        .position({ x: this.mangaDetailWindowClipActive() ? this.detailTransition.clipX : 0,
          y: this.mangaDetailWindowClipActive() ? this.detailTransition.clipY : 0 })
        .backgroundColor(ThemeConstants.BG_SUB)
        // Independent POP has finished navigation underneath its separate detail snapshot. The live
        // shelf can now restore its scale without moving the detail or the already measured landing.
        .scale({
          x: this.detailTransition.independentPopSurfaceActive ? this.detailTransition.sourceSurfaceScale : 1,
          y: this.detailTransition.independentPopSurfaceActive ? this.detailTransition.sourceSurfaceScale : 1,
          centerX: '50%', centerY: '50%',
        })
        .brightness(this.detailTransition.independentPopSurfaceActive ?
          this.detailTransition.sourceSurfaceBrightness : 1)
        // A recaptured cover return moves the detail into its own shell below.
        // This stack now holds the receding page. A second shadow darkens its window rim.
        .shadow(this.detailTransition.independentPopSurfaceActive ? undefined : ShadowStyle.OUTER_DEFAULT_MD)
        // Both modes clip the foreground in window coordinates. The seamless
        // destination's non-uniform content scale stays inside this shell.
        .borderRadius(this.mangaDetailWindowClipActive() ? this.detailTransition.radius : 0)
        .clip(this.mangaDetailWindowClipActive())
      }
      if (this.detailTransition.independentPopSurfaceVisible()) {
        Stack({ alignContent: Alignment.TopStart }) {
          Image(this.detailTransition.detailSnapshot)
            .width(this.detailTransition.rootWidth)
            .height(this.detailTransition.rootHeight)
            .objectFit(ImageFit.Fill)
            .syncLoad(true)
            .position({
              x: -this.detailTransition.clipX,
              y: -this.detailTransition.clipY,
            })
            // Match the live detail content fade. The opaque shell and the independent cover
            // still follow the original path, but chapter text cannot outlive their handoff.
            .opacity(this.detailTransition.contentOpacity)
            .hitTestBehavior(HitTestMode.None)
            .transition(TransitionEffect.IDENTITY)
        }
        .width(Math.max(1, this.detailTransition.clipWidth))
        .height(Math.max(1, this.detailTransition.clipHeight))
        .position({
          x: this.detailTransition.clipX,
          y: this.detailTransition.clipY,
        })
        .backgroundColor(ThemeConstants.BG_SUB)
        .shadow(ShadowStyle.OUTER_DEFAULT_MD)
        .borderRadius(this.detailTransition.radius)
        .clip(true)
        .zIndex(1)
        .hitTestBehavior(HitTestMode.None)
        .transition(TransitionEffect.IDENTITY)
      }
      if (
        (this.detailTransition.phase === MangaDetailTransitionPhase.PREPARING ||
          (this.detailTransition.phase === MangaDetailTransitionPhase.OPENING && !this.detailTransition.animationStarted)) &&
        this.detailTransition.cardSnapshot !== undefined
      ) {
        Image(this.detailTransition.cardSnapshot)
          .width(this.detailTransition.handoffWidth)
          .height(this.detailTransition.handoffHeight)
          .objectFit(ImageFit.Fill)
          .syncLoad(true)
          .position({
            x: this.detailTransition.handoffX,
            y: this.detailTransition.handoffY,
          })
          .hitTestBehavior(HitTestMode.None)
          .transition(TransitionEffect.IDENTITY)
      }
      if (
        this.detailTransition.eligible &&
        this.detailTransition.isCoverExpand() &&
        this.detailTransition.cardSnapshot !== undefined
      ) {
        if (this.detailTransition.preserveSourceCoverBackground) {
          // The card snapshot was captured after only the foreground image became transparent. Its real
          // blur/gradient layer therefore remains complete and needs no synthetic mask or background patch.
          Image(this.detailTransition.cardSnapshot)
            .width(this.detailTransition.handoffWidth)
            .height(this.detailTransition.handoffHeight)
            .objectFit(ImageFit.Fill)
            .syncLoad(true)
            .position({
              x: this.detailTransition.handoffX,
              y: this.detailTransition.handoffY,
            })
            .borderRadius(this.detailTransition.sourceSurfaceRadius)
            .clip(true)
            .opacity(this.detailTransition.cardOpacity)
            .zIndex(2)
            .hitTestBehavior(HitTestMode.None)
            .transition(TransitionEffect.IDENTITY)
        } else {
          // Covers without a separate backdrop keep the existing four-slice path so the expanding detail
          // surface is revealed instead of exposing the thumbnail's generic loading placeholder.
          this.MangaDetailSourceCardRemainder()
        }
      }
      if (
        this.detailTransition.coverFlightVisible() &&
        this.detailTransition.coverSnapshot !== undefined
      ) {
        // The cover belongs to the expanding card surface. Give it a second clip with exactly the
        // surface bounds/radius so it can never protrude past a rounded container corner while flying.
        Stack({ alignContent: Alignment.TopStart }) {
          Stack() {
            this.MangaDetailFlightCover(this.detailTransition.routeToken, this.detailTransition.coverSource)
            if (!this.detailTransition.coverResourceReady) {
              // The click-time pixels guarantee that the first transition frame cannot be blank.
              // Once the already-cached thumbnail resource paints, it takes over at the identical
              // Cover crop and can reveal the full image continuously as the flight rect changes.
              Image(this.detailTransition.coverSnapshot)
                .width('100%')
                .height('100%')
                .objectFit(ImageFit.Cover)
                .syncLoad(true)
                .transition(TransitionEffect.IDENTITY)
            }
          }
            .width(this.detailTransition.flightCoverWidth)
            .height(this.detailTransition.flightCoverHeight)
            .position({
              x: this.detailTransition.flightCoverX - this.detailTransition.clipX,
              y: this.detailTransition.flightCoverY - this.detailTransition.clipY,
            })
            .borderRadius(this.detailTransition.flightCoverRadius)
            .clip(true)
            .renderGroup(true)
            .hitTestBehavior(HitTestMode.None)
            .transition(TransitionEffect.IDENTITY)
        }
        .width(Math.max(1, this.detailTransition.clipWidth))
        .height(Math.max(1, this.detailTransition.clipHeight))
        .position({
          x: this.detailTransition.clipX,
          y: this.detailTransition.clipY,
        })
        .borderRadius(this.detailTransition.radius)
        .clip(true)
        .zIndex(3)
        .hitTestBehavior(HitTestMode.None)
        .transition(TransitionEffect.IDENTITY)
      }
      if (
        this.detailTransition.fallbackCoverVisible() &&
        this.detailTransition.coverSnapshot !== undefined
      ) {
        // When the detail cover is off-screen there is no valid flight origin. Fade the click-time
        // source pixels in at their exact landing rect while the detail surface finishes collapsing;
        // this avoids exposing the intentionally hidden source card as an empty cover slot.
        Image(this.detailTransition.coverSnapshot)
          .width(this.detailTransition.sourceCoverWidth)
          .height(this.detailTransition.sourceCoverHeight)
          .objectFit(ImageFit.Fill)
          .syncLoad(true)
          .position({
            x: this.detailTransition.sourceCoverX,
            y: this.detailTransition.sourceCoverY,
          })
          .borderRadius(this.detailTransition.sourceCoverRadius)
          .clip(true)
          .opacity(this.detailTransition.fallbackCoverOpacity)
          .zIndex(3)
          .hitTestBehavior(HitTestMode.None)
          .transition(TransitionEffect.IDENTITY)
      }

      Row()
        .width(1)
        .height(1)
        .margin({ top: this.layoutSafeArea.topAvoidHeight + 48, right: ThemeConstants.SPACE_MD })
        .hitTestBehavior(HitTestMode.None)
        .bindMenu(this.importMenuShown, this.ImportMenu, komaMenuOptions({
          placement: Placement.BottomRight,
          onDisappear: () => {
            this.importMenuShown = false
          },
        }))

      // Incognito status strip sits above every page below the reader. The
      // reader route owns its own chrome, so hide the strip while it is open.
      if (!this.readerOpen && !this.readerRouteVisible) {
        IncognitoStatusBarOverlay()
      }
      if (this.showPrivateRouteLock()) this.PrivateRouteLock()
    }
    .width('100%')
    .height('100%')
    .backgroundColor(sourceBackdropColor(this.getUIContext(), this.detailTransition.sourceSurfaceBrightness))
  }

  private isModernLibraryTab(): boolean {
    return this.selectedTab === TabIndex.LIBRARY && this.libraryModernHeader.enabled
  }

  private libraryTitleActions(): HdsNavigationMenuItemOptions[] {
    return this.libraryTitleBar.menuItems.map((item: HdsNavigationMenuItemOptions): HdsNavigationMenuItemOptions => {
      const action = item.content
      if (action === undefined || action.componentId !== 'library-title-updates' || !this.libraryUpdatesUnseen) return item
      return { content: action, badge: { value: '' } }
    })
  }

  private titleBarOptions(): Record<string, Object> {
    let titleInfo: Record<string, Object> = { 'mainTitle': tabLabel(this.selectedTab) }
    let content: Record<string, Object> = { 'title': titleInfo }
    const menu: Record<string, Object> = {}
    if (this.selectedTab === TabIndex.LIBRARY) {
      if (this.libraryTitleBar.selectionMode) {
        titleInfo = {
          'mainTitle': AppStrings.get('library_selected_count').replace('%s', `${this.libraryTitleBar.selectedCount}`),
        }
        content['title'] = titleInfo
        const cancelContent: Record<string, Object> = {
          'label': AppStrings.get('common_cancel'),
          'icon': $r('sys.symbol.xmark'),
          'action': () => { this.libraryTitleBar.cancelSelection() },
        }
        content['backIcon'] = cancelContent
      }
      if (this.libraryTitleBar.batchDownloadBusy) {
        titleInfo = { 'mainTitle': AppStrings.get('library_download_enqueuing') }
        content['title'] = titleInfo
      }
      const replaceActions = this.isModernLibraryTab() && !this.libraryTitleBar.selectionMode
      menu['value'] = replaceActions ? [] : this.libraryTitleActions()
      menu['maxCount'] = replaceActions ? 0 : 3
    } else if (this.selectedTab === TabIndex.HISTORY) {
      const statisticsContent: Record<string, Object> = { 'label': AppStrings.get('reading_statistics_title'),
        'icon': $r('app.media.ic_reading_statistics'),
        'action': (): void => { this.appPathStack.pushPath({ name: RouteName.READING_STATISTICS }) } }
      const statisticsItem: Record<string, Object> = { 'content': statisticsContent }
      const footprints: Record<string, Object> = { 'label': AppStrings.get('footprint_title'),
        'icon': $r('app.media.ic_footprints'), 'componentId': 'history-footprints',
        'action': (): void => { this.appPathStack.pushPath({ name: RouteName.FOOTPRINTS, param: new FootprintChrome() }) } }
      menu['value'] = [{ 'content': footprints } as Record<string, Object>, statisticsItem]
      menu['maxCount'] = 2
    } else if (this.selectedTab === TabIndex.BROWSE) {
      // The switcher and search fade through the same responsive HDS slot.
      content['stackBuilderComponent'] = this.browseCatalogTitleBottomContent()
      content['bottomBuilder'] = { 'builder': this.catalogSpacer.bind(this), 'height': this.browseCatalogChrome.inlineSections ? 0 : SEARCH_TITLE_BOTTOM_HEIGHT,
        'showType': BottomBuilderShowType.DIRECTLY_SHOW } as Record<string, Object>
      if (this.hasInstalledCatalogSources()) {
        // The title bar reserves the third visible slot for its native overflow.
        menu['value'] = this.browseTitleActions()
        menu['maxCount'] = 3
      } else {
        menu['value'] = []
        menu['maxCount'] = 0
      }
    } else {
      // HDS retains the preceding title menu unless the next tab explicitly
      // supplies an empty menu. Global search belongs only to the Library root.
      menu['value'] = []
      menu['maxCount'] = 0
    }
    content['menu'] = menu
    const style = komaTitleBarStyle(this.selectedTab === TabIndex.LIBRARY ? $r('sys.color.font_primary') : undefined)
    return {
      'avoidLayoutSafeArea': true,
      'enableComponentSafeArea': false,
      'content': content,
      'style': style,
    }
  }

  private sourceRouteTitleBarOpts(content: Record<string, Object>): Record<string, Object> {
    const style = komaTitleBarStyle()
    return {
      'avoidLayoutSafeArea': true,
      'enableComponentSafeArea': false,
      'content': content,
      'style': style,
    }
  }

  private searchFieldContent(chrome: SearchRouteChromeState, catalog: boolean = false, model: boolean = false,
    catalogOnly: boolean = false): ComponentContent<SearchRouteChromeState> {
    const existing = this.searchFieldContents.get(chrome)
    if (existing !== undefined && !existing.isDisposed()) {
      return existing
    }
    if (existing !== undefined) {
      this.searchFieldContents.delete(chrome)
    }
    const content = new ComponentContent<SearchRouteChromeState>(
      this.getUIContext(),
      catalogOnly ? wrapBuilder<[SearchRouteChromeState]>(CatalogModelSearchTitleFieldContentBuilder) :
      model ? wrapBuilder<[SearchRouteChromeState]>(ModelSearchTitleFieldContentBuilder) :
      catalog ? wrapBuilder<[SearchRouteChromeState]>(CatalogSearchTitleFieldContentBuilder) :
        wrapBuilder<[SearchRouteChromeState]>(SearchTitleFieldContentBuilder),
      chrome,
    )
    this.searchFieldContents.set(chrome, content)
    return content
  }

  private disposeSearchFieldContent(chrome: SearchRouteChromeState): void {
    const content = this.searchFieldContents.get(chrome)
    this.searchFieldContents.delete(chrome)
    if (content !== undefined && !content.isDisposed()) {
      content.dispose()
    }
  }

  private browseFieldContent(chrome: SourceBrowseRouteChromeState): ComponentContent<SourceBrowseRouteChromeState> {
    const existing = this.sourceBrowseFieldContents.get(chrome)
    if (existing !== undefined && !existing.isDisposed()) {
      return existing
    }
    if (existing !== undefined) {
      this.sourceBrowseFieldContents.delete(chrome)
    }
    const content = new ComponentContent<SourceBrowseRouteChromeState>(
      this.getUIContext(),
      wrapBuilder<[SourceBrowseRouteChromeState]>(SourceBrowseTitleFieldContentBuilder),
      chrome,
    )
    this.sourceBrowseFieldContents.set(chrome, content)
    return content
  }

  private disposeSourceBrowseFieldContent(chrome: SourceBrowseRouteChromeState): void {
    const content = this.sourceBrowseFieldContents.get(chrome)
    this.sourceBrowseFieldContents.delete(chrome)
    if (content !== undefined && !content.isDisposed()) {
      content.dispose()
    }
  }

  private searchTitleBarOpts(param: SearchRouteParam, migration: boolean = false): Record<string, Object> {
    const chrome = RouterHelper.ensureSearchRouteChrome(param)
    const title: Record<string, Object> = {}
    title['mainTitle'] = AppStrings.get(param.coverTarget !== undefined ? 'cover_search' : migration ? 'migration_title' : 'tab_search')
    const bottomBuilder: Record<string, Object> = {}
    bottomBuilder['builderComponent'] = this.searchFieldContent(chrome)
    bottomBuilder['height'] = SEARCH_TITLE_BOTTOM_HEIGHT
    bottomBuilder['showType'] = BottomBuilderShowType.DIRECTLY_SHOW
    const filterContent: Record<string, Object> = {
      'label': AppStrings.get('search_filter_label'),
      'icon': $r('sys.symbol.funnel'),
      'componentId': chrome.filterAnchorId,
      'isEnabled': true,
      'action': () => {
        chrome.requestFilters()
      },
    }
    const filterItem: Record<string, Object> = {}
    filterItem['content'] = filterContent
    const modeContent: Record<string, Object> = {
      'label': AppStrings.get(chrome.resultsOnly ? 'search_results_only' : 'search_results_all'),
      'type': TextStyleMode.NORMAL,
      'componentId': chrome.resultModeAnchorId,
      'action': (): void => { chrome.requestResultMode() },
    }
    const modeItem: Record<string, Object> = { 'content': modeContent }
    const menu: Record<string, Object> = {}
    menu['value'] = [filterItem, modeItem]
    menu['maxCount'] = 2
    const content: Record<string, Object> = {}
    content['title'] = title
    content['bottomBuilder'] = bottomBuilder
    if (!migration && !param.serverShelf && param.privateShelf !== true) content['menu'] = menu
    return this.sourceRouteTitleBarOpts(content)
  }

  private sourceHomepageMenuItem(source: SourceRuntimeRegistryInstalledSourceSummary,
    isCurrent: () => boolean): Record<string, Object> | undefined {
    // 2026-10-27: only advertise an address already declared by this source.
    // The user's no-empty-entry decision replaces optimistic IO on menu taps.
    const installedHomepage = normalizeSourceHomepage(source.homepage)
    const homepage = installedHomepage ?? normalizeSourceHomepage(
      appSourcePackageManagerCache.indexEntries.find((entry): boolean => entry.id === source.sourceId)?.homepage)
    if (homepage === undefined) return undefined
    const content: Record<string, Object> = {
      'label': AppStrings.get('manga_detail_menu_open_webview'),
      'icon': $r('sys.symbol.worldclock'),
      'isEnabled': true,
      'action': (): void => {
        if (!isCurrent()) return
        const selected = selectedSourceHomepage(source.sourceId)
        RouterHelper.pushMangaWeb({ url: selected ?? homepage, sourceId: source.sourceId, title: sourceDisplayName(source.sourceId, source.displayName) })
      },
    }
    return { 'content': content }
  }

  private setSourceBrowseLayout(chrome: SourceBrowseRouteChromeState, layout: SourceBrowseLayout): void {
    if (!chrome.visible) return
    const store = new SourceBrowseLayoutPreferences(this.getUIContext().getHostContext() as common.UIAbilityContext)
    void store.save(chrome.sourceId, layout).then((): void => {
      if (chrome.visible && chrome.onLayoutSelected !== undefined) chrome.onLayoutSelected(layout)
      else chrome.layout = layout
    }).catch((): void => {
      this.getUIContext().getPromptAction().showToast(komaToastOptions({
        message: AppStrings.get('source_browse_layout_save_failed'),
      }))
    })
  }

  private sourceBrowseOverflow(chrome: SourceBrowseRouteChromeState, items: Record<string, Object>[]): Record<string, Object> {
    const content: Record<string, Object> = {
      'label': AppStrings.get('common_more_actions'),
      'icon': komaTitleMoreIcon(), 'componentId': chrome.menuAnchorId, 'isEnabled': true,
      'action': (): void => {
        if (!chrome.visible) return
        this.sourceBrowseMenu.open(this.getUIContext(), chrome.menuAnchorId, (): KomaMenuGroup[] => {
          const actions: KomaMenuAction[] = items.map((item: Record<string, Object>): KomaMenuAction => {
            const action = item['content'] as Record<string, Object>
            return { label: action['label'] as string, icon: action['icon'] as Resource,
              isEnabled: action['isEnabled'] as boolean, action: action['action'] as () => void }
          })
          const layout: KomaMenuAction = {
            label: AppStrings.get('source_browse_layout_style'), action: (): void => {},
            children: [
              { label: AppStrings.get('library_view_mode_grid'), selected: chrome.layout === 'grid',
                action: (): void => { this.setSourceBrowseLayout(chrome, 'grid') } },
              { label: AppStrings.get('library_view_mode_list'), selected: chrome.layout === 'list',
                action: (): void => { this.setSourceBrowseLayout(chrome, 'list') } },
            ],
          }
          return [{ id: 'source-actions', items: actions }, { id: 'source-layout', items: [layout] }]
        }, (): void => { DiagnosticLogger.warn('source_browse', 'menu_open_failed', 'result=failed') })
      },
    }
    return { 'content': content }
  }

  private sourceBrowseTitleBarOpts(param: SourceBrowseRouteParam): Record<string, Object> {
    const source = param.source
    const chrome = param.chrome
    const title: Record<string, Object> = {}
    title['mainTitle'] = sourceDisplayName(source.sourceId, source.displayName)
    const content: Record<string, Object> = {}
    content['title'] = title
    const bottomBuilder: Record<string, Object> = {}
    bottomBuilder['builderComponent'] = this.browseFieldContent(chrome)
    bottomBuilder['height'] = SOURCE_BROWSE_TITLE_BOTTOM_HEIGHT
    bottomBuilder['showType'] = BottomBuilderShowType.DIRECTLY_SHOW
    content['bottomBuilder'] = bottomBuilder
    const menuItems: Record<string, Object>[] = []
    if (chrome.filtersAvailable) {
      const filterContent: Record<string, Object> = {}
      filterContent['label'] = AppStrings.get('common_filter')
      filterContent['icon'] = $r('sys.symbol.funnel')
      filterContent['isEnabled'] = true
      filterContent['action'] = () => {
        chrome.requestFilters()
      }
      const filterItem: Record<string, Object> = {}
      filterItem['content'] = filterContent
      menuItems.push(filterItem)
    }
    if (chrome.authenticationAvailable) {
      const authenticationContent: Record<string, Object> = {
        'label': AppStrings.get(chrome.webLoginAvailable ? 'source_account_settings' : 'source_login'),
        'icon': $r('sys.symbol.person'),
        'isEnabled': source.enabled, 'action': () => { chrome.requestAuthentication() },
      }
      menuItems.push({ 'content': authenticationContent })
    }
    if (chrome.settingsAvailable) {
      const settingsContent: Record<string, Object> = {
        'label': AppStrings.get('source_pkg_settings'),
        'icon': $r('sys.symbol.gearshape'),
        'isEnabled': true,
        'action': () => { chrome.requestSettings() },
      }
      menuItems.push({ 'content': settingsContent })
    }
    const homepage = this.sourceHomepageMenuItem(source, (): boolean => chrome.visible)
    if (homepage !== undefined) menuItems.push(homepage)
    // The avatar is the manual account entry for sources with declared Web login.
    if (chrome.webSessionAvailable && !chrome.webLoginAvailable) {
      const webContent: Record<string, Object> = {
        'label': AppStrings.get('source_web_open'),
        'icon': $r('sys.symbol.website'),
        'isEnabled': source.enabled,
        'action': () => {
          if (!openSourceWebSession(source.sourceId, sourceDisplayName(source.sourceId, source.displayName),
            () => { chrome.markRefreshNeeded() })) {
            this.getUIContext().getPromptAction().showToast(komaToastOptions({ message: AppStrings.get('source_web_not_allowed') }))
          }
        },
      }
      menuItems.push({ 'content': webContent })
    }
    // The HDS automatic overflow is flat. Keep the existing action order and
    // two direct slots, with the shared native layout submenu in the last slot.
    const direct = menuItems.slice(0, SOURCE_ROUTE_TITLE_MENU_MAX_COUNT - 1)
    direct.push(this.sourceBrowseOverflow(chrome, menuItems.slice(direct.length)))
    const menu: Record<string, Object> = { 'value': direct, 'maxCount': SOURCE_ROUTE_TITLE_MENU_MAX_COUNT }
    content['menu'] = menu
    return this.sourceRouteTitleBarOpts(content)
  }

  private sourceSearchFieldContent(chrome: SourceSearchRouteChromeState): ComponentContent<SourceSearchRouteChromeState> {
    const existing = this.sourceSearchFieldContents.get(chrome)
    if (existing !== undefined && !existing.isDisposed()) {
      return existing
    }
    if (existing !== undefined) {
      this.sourceSearchFieldContents.delete(chrome)
    }
    const content = new ComponentContent<SourceSearchRouteChromeState>(
      this.getUIContext(),
      wrapBuilder<[SourceSearchRouteChromeState]>(SourceSearchTitleFieldContentBuilder),
      chrome,
    )
    this.sourceSearchFieldContents.set(chrome, content)
    return content
  }

  private disposeSourceSearchFieldContent(chrome: SourceSearchRouteChromeState): void {
    const content = this.sourceSearchFieldContents.get(chrome)
    this.sourceSearchFieldContents.delete(chrome)
    if (content !== undefined && !content.isDisposed()) {
      content.dispose()
    }
  }

  private sourceSearchTitleBarOpts(param: SourceSearchRouteParam): Record<string, Object> {
    const source = param.source
    const chrome = param.chrome
    const title: Record<string, Object> = {}
    title['mainTitle'] = (source ? sourceDisplayName(source.sourceId, source.displayName) : chrome.sourceName) || AppStrings.get('tab_search')
    const bottomBuilder: Record<string, Object> = {}
    bottomBuilder['builderComponent'] = this.sourceSearchFieldContent(chrome)
    bottomBuilder['height'] = SOURCE_SEARCH_TITLE_BOTTOM_HEIGHT
    bottomBuilder['showType'] = BottomBuilderShowType.DIRECTLY_SHOW
    const content: Record<string, Object> = {}
    content['title'] = title
    content['bottomBuilder'] = bottomBuilder
    const menuItems: Record<string, Object>[] = []
    if (chrome.filtersAvailable) {
      const filterContent: Record<string, Object> = {}
      filterContent['label'] = AppStrings.get('common_filter')
      filterContent['icon'] = $r('sys.symbol.funnel')
      filterContent['isEnabled'] = true
      filterContent['action'] = () => {
        chrome.requestFilters()
      }
      const filterItem: Record<string, Object> = {}
      filterItem['content'] = filterContent
      menuItems.push(filterItem)
    }
    if (!source) {
      if (menuItems.length) content['menu'] = { 'value': menuItems, 'maxCount': SOURCE_ROUTE_TITLE_MENU_MAX_COUNT } as Record<string, Object>
      return this.sourceRouteTitleBarOpts(content)
    }
    if (chrome.authenticationAvailable) {
      const authenticationContent: Record<string, Object> = {
        'label': AppStrings.get(chrome.webLoginAvailable ? 'source_account_settings' : 'source_login'),
        'icon': $r('sys.symbol.person'),
        'isEnabled': source.enabled, 'action': () => { chrome.requestAuthentication() },
      }
      menuItems.push({ 'content': authenticationContent })
    }
    if (chrome.settingsAvailable) {
      const settingsContent: Record<string, Object> = {
        'label': AppStrings.get('source_pkg_settings'),
        'icon': $r('sys.symbol.gearshape'),
        'isEnabled': true,
        'action': () => { chrome.requestSettings() },
      }
      menuItems.push({ 'content': settingsContent })
    }
    const homepage = this.sourceHomepageMenuItem(source, (): boolean => chrome.visible)
    if (homepage !== undefined) menuItems.push(homepage)
    if (chrome.webSessionAvailable && !chrome.webLoginAvailable) {
      const webContent: Record<string, Object> = {
        'label': AppStrings.get('source_web_open'),
        'icon': $r('sys.symbol.website'),
        'isEnabled': source.enabled,
        'action': () => {
          if (!openSourceWebSession(source.sourceId, sourceDisplayName(source.sourceId, source.displayName),
            () => { chrome.markRefreshNeeded() })) {
            this.getUIContext().getPromptAction().showToast(komaToastOptions({ message: AppStrings.get('source_web_not_allowed') }))
          }
        },
      }
      menuItems.push({ 'content': webContent })
    }
    const menu: Record<string, Object> = { 'value': menuItems, 'maxCount': SOURCE_ROUTE_TITLE_MENU_MAX_COUNT }
    content['menu'] = menu
    return this.sourceRouteTitleBarOpts(content)
  }

  private settingsPaneTitleBarOpts(param: SettingsPaneRouteParam): Record<string, Object> {
    const options = this.navDestTitleBarOpts(param.pane === 'llm-sources' ?
      AppStrings.get(param.modelSourcesTitleAction.titleKey) : settingsPaneTitle(this.settingsPaneFromParam(param)))
    if (param.pane === 'llm-sources' && param.modelSourcesTitleAction.page === 'models') {
      const content = options['content'] as Record<string, Object>
      content['bottomBuilder'] = { 'builderComponent': this.searchFieldContent(param.modelSourcesTitleAction.search, false, true,
          param.modelSourcesTitleAction.catalogOnly),
        'height': SEARCH_TITLE_BOTTOM_HEIGHT, 'showType': BottomBuilderShowType.DIRECTLY_SHOW } as Record<string, Object>
    }
    const actions = this.settingsPaneTitleActions(param)
    if (actions.length > 0) {
      const content = options['content'] as Record<string, Object>
      content['menu'] = { 'value': actions, 'maxCount': 1 } as Record<string, Object>
    }
    return options
  }

  private settingsPaneTitleScrollers(param: SettingsPaneRouteParam): Scroller[] {
    // Translation panes keep their own scroll position while a child covers them.
    // HDS uses that same list to derive the title material on entry and return.
    return param.searchTarget || param.pane === 'translation' || param.pane === 'llm-sources' ||
      param.pane === 'text-ai' || param.pane === 'chapter-order' ? [param.scroller] : []
  }

  private settingsPaneTitleActions(param: SettingsPaneRouteParam): HdsNavigationMenuItemOptions[] {
    if (param.pane === 'llm-sources') {
      const page = param.modelSourcesTitleAction
      if (page.page === 'models') return []
      if (page.page === 'connection') {
        return [{ content: { 'label': AppStrings.get('common_save'), 'icon': $r('sys.symbol.checkmark'),
          'componentId': 'model-source-save', 'isEnabled': page.enabled,
          'action': (): void => { page.requestId++ } } }]
      }
      return [{ content: { 'label': AppStrings.get('llm_source_add'),
        'icon': $r('sys.symbol.plus'), 'componentId': MODEL_SOURCE_ADD_BUTTON_ID,
        'isEnabled': param.modelSourcesTitleAction.enabled,
        'action': (): void => { param.modelSourcesTitleAction.requestId++ } } }]
    }
    if (param.pane !== 'translation') return []
    return [{ content: {
      'label': AppStrings.get('common_save'), 'icon': $r('sys.symbol.checkmark'),
      'isEnabled': param.formTitleAction.enabled,
      'action': (): void => { param.formTitleAction.requestSave() },
    } }]
  }

  private deviceSyncReviewTitle(reason: DeviceSyncReviewReason): string {
    if (reason === 'first') return 'device_sync_review_first_title'
    if (reason === 'scope') return 'device_sync_review_scope_title'
    if (reason === 'restore') return 'device_sync_review_restore_title'
    if (reason === 'pending') return 'device_sync_pending_items'
    if (reason === 'recovery') return 'device_sync_continue_previous'
    return 'device_sync_review_differences'
  }

  private deviceSyncActionTitleBarOpts(chrome: DeviceSyncWebDavChrome, titleKey: string, actionKey: string): Record<string, Object> {
    const titleAction = chrome.confirm
    const options = this.navDestTitleBarOpts(AppStrings.get(titleKey))
    const content = options['content'] as Record<string, Object>
    const items: Record<string, Object>[] = []
    if (chrome.actionVisible) {
      const action: Record<string, Object> = { 'label': AppStrings.get(actionKey),
        'type': TextStyleMode.NORMAL, 'isEnabled': titleAction.enabled,
        'action': (): void => { titleAction.requestSave() } }
      items.push({ 'content': action })
    }
    // HDS preserves the previous menu when the property is omitted.
    const menu: Record<string, Object> = { 'value': items, 'maxCount': 1 }
    content['menu'] = menu
    return options
  }

  private deviceSyncWebDavTitleBarOpts(): Record<string, Object> {
    const options = this.navDestTitleBarOpts(AppStrings.get('device_sync_webdav'))
    const content = options['content'] as Record<string, Object>
    const state = appDeviceSync.view
    const items: Record<string, Object>[] = []
    if (state.configured) {
      const automatic: Record<string, Object> = { 'type': TextStyleMode.NORMAL,
        'label': AppStrings.get(state.automatic ? 'device_sync_switch_manual' : 'device_sync_switch_auto'),
        'action': (): void => { appDeviceSync.setAutomatic(!appDeviceSync.view.automatic) } }
      items.push({ 'content': automatic })
      const disconnect: Record<string, Object> = { 'type': TextStyleMode.NORMAL, 'label': AppStrings.get('device_sync_disconnect'),
        'action': (): void => {
          this.getUIContext().showAlertDialog(komaAlertOptions({ title: AppStrings.get('device_sync_disconnect'),
            message: AppStrings.get('device_sync_disconnect_detail'),
            primaryButton: { value: AppStrings.get('common_cancel'), action: (): void => {} },
            secondaryButton: { value: AppStrings.get('device_sync_disconnect'), action: (): void => {
              void appDeviceSync.disconnect().catch((): void => {})
            } } }))
        } }
      items.push({ 'content': disconnect })
    }
    content['menu'] = { 'value': items, 'maxCount': 1 } as Record<string, Object>
    return options
  }

  private navDestTitleBarOpts(title?: string): Record<string, Object> {
    const style = komaTitleBarStyle()
    let content: Record<string, Object> = {}
    if (title) {
      content['title'] = { 'mainTitle': title } as Record<string, Object>
    }
    return {
      'avoidLayoutSafeArea': true,
      'enableComponentSafeArea': false,
      'content': content,
      'style': style,
    }
  }

  private migrationSearchTitleBarOpts(chrome: SearchRouteChromeState, fromMihon: boolean, enabled: boolean, aliases: boolean,
    onChooseSources: () => void): Record<string, Object> {
    const options = this.searchTitleBarOpts({ chrome }, true)
    const content = options['content'] as Record<string, Object>
    if (fromMihon) {
      content['title'] = { 'mainTitle': AppStrings.get('tab_search') } as Record<string, Object>
    }
    const itemContent: Record<string, Object> = { 'label': AppStrings.get('migration_choose_sources'),
      'icon': $r('sys.symbol.funnel'), 'isEnabled': enabled, 'action': onChooseSources }
    const item: Record<string, Object> = { 'content': itemContent }
    content['menu'] = aliases ? { 'value': [aliasAction(chrome, enabled), item], 'maxCount': 2 } as Record<string, Object> :
      { 'value': [item], 'maxCount': 1 } as Record<string, Object>
    return options
  }

  private migrationTitleBarOpts(param: MangaMigrationRouteParam): Record<string, Object> {
    const chrome = RouterHelper.ensureMigrationRouteChrome(param)
    if (chrome.stage === 'search') {
      return this.migrationSearchTitleBarOpts(chrome.search, param.fromMihon === true, !chrome.busy,
        param.provider.catalog === undefined && !param.fromMihon,
        (): void => { chrome.request('sources') })
    }
    const items: Record<string, Object>[] = []
    const add = (label: string, icon: Resource, command: MigrationCommand, enabled: boolean): void => {
      const content: Record<string, Object> = { 'label': AppStrings.get(label), 'icon': icon,
        'isEnabled': enabled && !chrome.busy, 'action': (): void => { chrome.request(command) } }
      const item: Record<string, Object> = { 'content': content }
      items.push(item)
    }
    if (chrome.stage === 'sources') {
      add('migration_continue', $r('sys.symbol.arrow_right'), 'continue', chrome.canContinue)
    } else {
      if (!param.fromMihon) add('migration_copy', $r('sys.symbol.doc_plaintext'), 'copy', chrome.readyCount > 0)
      add(param.fromMihon ? 'mihon_import_match_action' : 'migration_move', $r('sys.symbol.arrow_right'), 'move', chrome.readyCount > 0)
      add('migration_choose_sources', $r('sys.symbol.funnel'), 'sources', true)
      if (!param.fromMihon) {
        add('migration_retry_failed', $r('sys.symbol.arrow_clockwise'), 'retryFailed', chrome.failedCount > 0 && chrome.searchingCount === 0)
      }
      add('migration_finish', $r('sys.symbol.checkmark'), 'finish', true)
    }
    const title: Record<string, Object> = { 'mainTitle': AppStrings.get(param.fromMihon ? 'mihon_import_find_work' : 'migration_title') }
    const menu: Record<string, Object> = { 'value': items, 'maxCount': 2 }
    const content: Record<string, Object> = { 'title': title, 'menu': menu }
    return this.sourceRouteTitleBarOpts(content)
  }

  private mangaDetailTitle(param: MangaDetailRouteParam): string {
    const resolvedTitle = param.chrome?.resolvedTitle?.trim() ?? ''
    if (resolvedTitle.length > 0) return resolvedTitle
    const initialTitle = param.initialManga?.title?.trim() ?? ''
    if (initialTitle.length > 0) {
      return initialTitle
    }
    const sourceId = param.sourceId?.trim() ?? ''
    const mangaId = param.mangaId.trim()
    const comic = sourceId.length > 0
      ? this.libraryStore.findSourceMangaSummary(sourceId, mangaId)
      : this.libraryStore.getComicSummary(param.mangaId)
    const comicTitle = comic?.title?.trim() ?? ''
    if (comicTitle.length > 0) {
      return comicTitle
    }
    return ''
  }

  private mangaDetailMenuGroups(chrome: MangaDetailRouteChromeState): KomaMenuGroup[] {
    const work: KomaMenuAction[] = []
    const opening: KomaMenuAction[] = []
    const add = (items: KomaMenuAction[], key: string, command: MangaDetailTitleAction, enabled: boolean = true,
      count?: number): void => {
      const label = AppStrings.get(key)
      items.push({ label: count === undefined ? label : label.replace('%s', `${count}`), isEnabled: enabled,
        showVipBadge: command === MangaDetailTitleAction.ENHANCE_COVER && this.membership.shouldShowVipBadges(),
        action: (): void => { if (chrome.visible) chrome.requestAction(command) } })
    }
    if (chrome.chapterPresentation.selectionMode) {
      const items: KomaMenuAction[] = []
      const count = chrome.chapterPresentation.selectedChapterIds.size
      const hasSelection = count > 0
      // The native selection title already carries the selected count. On a
      // Suwayomi work each destination can skip a different set of chapters.
      add(items, chrome.suwayomi ? 'chapter_list_selection_download' : 'chapter_list_menu_download_selected',
        MangaDetailTitleAction.DOWNLOAD_SELECTED_CHAPTERS,
        hasSelection && chrome.selectedChapterDownloadEnabled, chrome.suwayomi ? undefined : count)
      if (chrome.suwayomi) {
        add(items, 'suwayomi_server_download', MangaDetailTitleAction.SERVER_DOWNLOAD_SELECTED,
          chrome.suwayomi.canDownload(chrome.chapterPresentation.selectedChapterIds))
      }
      add(items, 'chapter_list_menu_mark_read', MangaDetailTitleAction.MARK_SELECTED_CHAPTERS_READ, hasSelection)
      add(items, 'chapter_list_menu_mark_unread', MangaDetailTitleAction.MARK_SELECTED_CHAPTERS_UNREAD, hasSelection)
      return [{ id: 'selected-chapters', items }]
    }
    if (chrome.sourceReloadAvailable) add(opening, 'manga_detail_menu_reload_source', MangaDetailTitleAction.RELOAD_SOURCE)
    if (chrome.relatedMangaAvailable) add(opening, 'manga_detail_related', MangaDetailTitleAction.OPEN_RELATED)
    if (chrome.pageActionsAvailable) {
      if (chrome.personalDataAvailable) add(work, 'manga_notes', MangaDetailTitleAction.EDIT_NOTES, !chrome.personalizationBusy)
      if (chrome.updatePolicyAvailable) add(work, 'manga_update_policy', MangaDetailTitleAction.EDIT_UPDATE_POLICY)
      if (chrome.coverActionsAvailable) {
        const covers: KomaMenuAction[] = []
        add(covers, 'cover_from_album', MangaDetailTitleAction.CHANGE_COVER)
        add(covers, 'cover_search', MangaDetailTitleAction.SEARCH_COVER)
        if (chrome.customCoverAvailable) add(covers, 'manga_cover_restore', MangaDetailTitleAction.RESTORE_COVER)
        work.push({ label: AppStrings.get('manga_cover_change'), children: covers,
          isEnabled: !chrome.personalizationBusy, action: (): void => {} })
        if (chrome.coverEnhancementAvailable) add(work, 'cover_sr_title', MangaDetailTitleAction.ENHANCE_COVER, !chrome.personalizationBusy)
      } else if (chrome.customCoverAvailable && chrome.personalDataAvailable) {
        add(work, 'manga_cover_restore', MangaDetailTitleAction.RESTORE_COVER, !chrome.personalizationBusy)
      }
      if (chrome.suwayomi ? chrome.suwayomi.canMigrate : chrome.migrationAvailable) {
        add(work, 'migration_title', MangaDetailTitleAction.MIGRATE)
      }
      if (chrome.localMetadataAvailable) add(work, 'manga_detail_menu_edit_local_metadata', MangaDetailTitleAction.EDIT_LOCAL_METADATA)
      if (chrome.originalFileAvailable) {
        add(opening, 'archive_export_original', MangaDetailTitleAction.EXPORT_ORIGINAL, !chrome.archiveBusy)
        add(opening, 'archive_share_original', MangaDetailTitleAction.SHARE_ORIGINAL, !chrome.archiveBusy)
      }
      if (chrome.linkedOriginal) add(opening, 'archive_relink_original', MangaDetailTitleAction.RELINK_ORIGINAL,
        !chrome.localRefreshBusy && !chrome.archiveBusy)
      if (chrome.webActionsAvailable) add(opening, 'manga_detail_menu_open_browser', MangaDetailTitleAction.OPEN_BROWSER)
      if (chrome.localRefreshAvailable) add(opening, chrome.localRefreshBusy ? 'manga_detail_local_refresh_checking' :
        'manga_detail_menu_check_local_refresh', MangaDetailTitleAction.CHECK_LOCAL_LIBRARY_REFRESH, !chrome.localRefreshBusy)
    }
    const chapters: KomaMenuAction[] = []
    if (chrome.pageBookmarkCount > 0 && this.pageBookmarkAccess(chrome.pageBookmarkWork, chrome)) {
      add(chapters, 'page_bookmarks_count', MangaDetailTitleAction.OPEN_PAGE_BOOKMARKS, true, chrome.pageBookmarkCount)
    }
    if (chrome.hasDisplayedChapters) {
      if (chrome.chapterOrderReviewAvailable) add(chapters, 'chapter_order_review', MangaDetailTitleAction.REVIEW_CHAPTER_ORDER)
      add(chapters, 'chapter_list_menu_enter_selection', MangaDetailTitleAction.SELECT_CHAPTERS)
      if (chrome.chapterDownloadAvailable) {
        const downloads: KomaMenuAction[] = []
        add(downloads, 'chapter_list_menu_download_incomplete', MangaDetailTitleAction.DOWNLOAD_INCOMPLETE)
        add(downloads, 'chapter_list_menu_retry_failed', MangaDetailTitleAction.RETRY_FAILED_DOWNLOADS)
        chapters.push({ label: AppStrings.get(chrome.suwayomi ? 'chapter_list_selection_download' : 'manga_detail_action_download_chapter'),
          children: downloads, action: (): void => {} })
      }
    }
    const remote = chrome.suwayomi
    if (remote?.manga) {
      const server: KomaMenuAction[] = []
      if (remote.manga.inLibrary) add(server, 'suwayomi_membership', MangaDetailTitleAction.SERVER_CATEGORIES, !remote.busy)
      add(server, 'suwayomi_manage_downloads', MangaDetailTitleAction.SERVER_QUEUE)
      add(server, remote.manga.inLibrary ? 'suwayomi_remove_library' : 'suwayomi_add_library',
        MangaDetailTitleAction.SERVER_LIBRARY, !remote.busy)
      return [{ id: 'server', items: server }, { id: 'chapters', items: chapters },
        { id: 'work', items: work }, { id: 'opening', items: opening }]
    }
    return [{ id: 'chapters', items: chapters }, { id: 'work', items: work }, { id: 'opening', items: opening }]
  }

  private mangaDetailScrollers(param: MangaDetailRouteParam): ListScroller[] {
    const chrome = RouterHelper.ensureMangaDetailRouteChrome(param)
    return [chrome.detailScroller, chrome.chapterScroller]
  }

  @Builder
  private MangaDetailMenuPosition(chrome: MangaDetailRouteChromeState) {
    Row() {}
      .width(chrome.menuBounds.width).height(chrome.menuBounds.height)
      .position({ right: chrome.menuBounds.right, top: chrome.menuBounds.top })
      .hitTestBehavior(HitTestMode.None).accessibilityLevel('no')
      .id(chrome.menuPositionId)
  }

  private captureMangaDetailMenuPosition(chrome: MangaDetailRouteChromeState): boolean {
    try {
      const context = this.getUIContext()
      const components = context.getComponentUtils()
      const button = components.getRectangleById(chrome.menuAnchorId)
      const surface = components.getRectangleById(chrome.menuSurfaceId)
      if (button.size.width <= 0 || button.size.height <= 0 || surface.size.width <= 0) return false
      chrome.menuBounds = {
        width: context.px2vp(button.size.width),
        height: context.px2vp(button.size.height),
        right: context.px2vp(surface.windowOffset.x + surface.size.width - button.windowOffset.x - button.size.width),
        top: context.px2vp(button.windowOffset.y - surface.windowOffset.y),
      }
      return true
    } catch (_error) {
      // A missing layout node follows the controller's existing failure path,
      // which releases the pending request and allows another attempt.
      return false
    }
  }

  private mangaDetailOverflow(chrome: MangaDetailRouteChromeState): Record<string, Object> {
    const content: Record<string, Object> = {
      'label': AppStrings.get('common_more_actions'),
      'icon': komaTitleMoreIcon(), 'componentId': chrome.menuAnchorId, 'isEnabled': true,
      'action': (): void => {
        // Silent detail completion can turn the HDS four-dot node into the WebView
        // button. Anchor the native menu at the tapped bounds on the stable route instead.
        this.detailMenu.open(this.getUIContext(), chrome.menuPositionId, () => this.mangaDetailMenuGroups(chrome), (): void => {
          DiagnosticLogger.warn('manga_detail', 'menu_open_failed', 'result=failed')
        }, (): boolean => chrome.visible && this.captureMangaDetailMenuPosition(chrome))
      },
    }
    return { 'content': content }
  }

  private mangaDetailTitleBarOpts(param: MangaDetailRouteParam): Record<string, Object> {
    const chrome = RouterHelper.ensureMangaDetailRouteChrome(param)
    const selection = chrome.chapterPresentation
    if (selection.selectionMode) {
      const allSelected = chrome.allFilteredChaptersSelected()
      const selectAllContent: Record<string, Object> = {
        'label': AppStrings.get(allSelected ? 'chapter_list_menu_deselect_all_filtered' : 'chapter_list_menu_select_all_filtered'),
        'icon': allSelected ? $r('sys.symbol.square') : $r('sys.symbol.checkmark_square'),
        'isEnabled': chrome.hasDisplayedChapters,
        'action': (): void => { chrome.requestAction(MangaDetailTitleAction.SELECT_ALL_CHAPTERS) },
      }
      const selectionMenu: Record<string, Object>[] = [{ 'content': selectAllContent }, this.mangaDetailOverflow(chrome)]
      return this.sourceRouteTitleBarOpts({
        'title': { 'mainTitle': AppStrings.get('chapter_list_selected_count')
          .replace('%s', `${selection.selectedChapterIds.size}`) } as Record<string, Object>,
        'backIcon': {
          'label': AppStrings.get('common_cancel'),
          'icon': $r('sys.symbol.xmark'),
          'action': (): void => { selection.setSelectionMode(false, this.getUIContext()) },
        } as Record<string, Object>,
        'menu': { 'value': selectionMenu, 'maxCount': 3 } as Record<string, Object>,
      })
    }
    const title: Record<string, Object> = { 'mainTitle': chrome.showTitle ? this.mangaDetailTitle(param) : '' }
    // Send empty back-button options on exit. Omitting the option leaves HDS
    // with the previous selection icon. Normal navigation uses the default icon and action.
    const content: Record<string, Object> = { 'title': title, 'backIcon': {} as Record<string, Object> }
    const items: Record<string, Object>[] = []
    // Fixed work-page pair: the host always renders WebView and Share together
    // when a public page URL exists. Sources supply only that URL; they never
    // add their own title button or a duplicate Share in the overflow menu.
    // A work without a page URL must not advertise either action.
    if (chrome.webActionsAvailable) {
      items.push({ 'content': { 'label': AppStrings.get('manga_detail_menu_open_webview'),
        'icon': $r('sys.symbol.worldclock'), 'isEnabled': true,
        'action': (): void => { chrome.requestAction(MangaDetailTitleAction.OPEN_WEBVIEW) },
      } as Record<string, Object> })
      items.push({ 'content': { 'label': AppStrings.get('manga_detail_menu_share_link'),
        'icon': $r('sys.symbol.share'), 'isEnabled': !chrome.linkShareBusy,
        'action': (): void => { chrome.requestAction(MangaDetailTitleAction.SHARE_LINK) },
      } as Record<string, Object> })
    }
    if (chrome.pageActionsAvailable || chrome.sourceReloadAvailable || chrome.hasDisplayedChapters ||
      (chrome.pageBookmarkCount > 0 && this.pageBookmarkAccess(chrome.pageBookmarkWork, chrome))) {
      items.push(this.mangaDetailOverflow(chrome))
    }
    if (items.length > 0) content['menu'] = { 'value': items, 'maxCount': 3 } as Record<string, Object>
    return this.sourceRouteTitleBarOpts(content)
  }

}
