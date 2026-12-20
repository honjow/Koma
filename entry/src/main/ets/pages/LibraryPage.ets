import { readableShelfWork, ReaderShelfScope } from '../model/ReaderNextBook'
import { drawShelfWork } from '../model/LibraryRandomReading'
import { HostedShelf } from '../model/HostedShelf'
import { ServerReadBatch, suwayomiDownloadFailureMessage } from '../model/PrivateLibraryFeedback'
import { resumeLabel } from '../components/ResumeCardContent'
import { LibraryContentMotion, SelectionControls } from '../state/LibraryMotion'
import { MangaDetailTransitionCoverSource, comicTransitionCoverSource } from '../state/MangaDetailTransitionCoverSource'
import { MangaDetailTransitionCoordinator, MANGA_DETAIL_MODERN_SHELF_SURFACE_ID } from '../navigation/MangaDetailTransitionCoordinator'
import {
  connectMangaDetailTransition, MangaDetailReturnLayout, MangaDetailTransitionState,
} from '../state/MangaDetailTransitionState'
import { canMigrateLibraryComic } from '../model/SourceMangaMigration'
import { komaMenuOptions, komaSheetOptions, komaToastOptions, komaAlertOptions } from '../theme/KomaPopupOptions'
import {
  BADGE_INSET, LIBRARY_UNREAD_BADGE_FROSTING_ENABLED, libraryUnreadBadgeBackdrop, libraryUnreadBadgeOptions,
} from '../components/LibraryUnreadBadge'
import { LibrarySortMenuItems, librarySortGroups, librarySortLabel, librarySortSummary } from '../components/LibrarySortMenu'
import { LIBRARY_COUNT_DURATION } from '../components/ui/KomaRollingNumber'
import { LIBRARY_CHIP_ROW_HEIGHT, LIBRARY_RAIL_HEIGHT, LibraryModernCategory, LibraryModernHeaderState,
  LibraryModernResumeCarousel, PRIVATE_SHELF_MODERN_MORE_BUTTON, PRIVATE_SHELF_MORE_BUTTON, ShelfTool } from '../components/LibraryModernHeader'
import { cachedLibraryChapterUpdateTimes } from '../model/LibraryChapterUpdates'
import { createLibraryListDetails, LibraryListDetails } from '../model/LibraryListPresentation'
import { MangaStatusBadge } from '../components/MangaStatusBadge'
import { sourceDisplayName } from '../sourceRuntime/SourceRuntimeAppRegistry'
import { common, ConfigurationConstant } from '@kit.AbilityKit'
import { AppearanceState, connectAppearanceState } from '../state/AppearanceState'
import { hiTraceMeter } from '@kit.PerformanceAnalysisKit'
import { isPrivateLibraryComic, privateLibraryCategoryIds, showLibraryComic } from '../model/LibraryPrivacyVisibility'
import { connectLibraryPrivacyState, LibraryPrivacyAuthResult, LibraryPrivacyState, libraryPrivacyAuthMessage } from '../state/LibraryPrivacyState'
import { ColorMetrics, curves, ListModifier, SymbolGlyphModifier, UIUtils } from '@kit.ArkUI'
import { HdsNavigationMenuItemOptions } from '@kit.UIDesignKit'
import { KomaSelectionToolbar, KomaSelectionToolbarAction, SELECTION_TOOLBAR_CLEARANCE } from '../components/ui/KomaSelectionToolbar'
import { KomaMenuController, KomaMenuGroup, KomaMenuAction as LibraryTitleMenuItem, komaTitleMoreIcon } from '../components/ui/KomaMenuController'
import {
  COMIC_COVER_ASPECT_RATIO, ComicCoverCard, ComicCoverInfo, COVER_SUBTITLE_FONT_SIZE, COVER_TITLE_FONT_SIZE,
  leavingCaptionShade,
} from '../components/ComicCoverCard'
import { PullRefresh, PullRefreshController } from '../components/PullRefresh'
import { CachedCoverImage, cachedCoverFailureKey, coverDecodeEdgeForDisplay } from '../components/CachedCoverImage'
import { SecondaryListScaffold } from '../components/SecondaryListScaffold'
import { connectLayoutSafeArea, LayoutSafeAreaState } from '../state/LayoutSafeAreaState'
import { RootNavigationState } from '../state/RootNavigationState'
import { appMotion } from '../state/AppMotion'
import { ReadButtonBounds, ReaderCardBounds, readerCardBounds } from '../state/ReaderEntrySurface'
import {
  beginAppMotion, ROOT_COLD_WORK_QUIET_MS, rootColdWorkRemainingMs, rootInteractionRemainingMs,
} from '../state/RootScrollActivity'
import { ConciseListRow } from '../components/ui/ConciseListRow'
import { GroupedListSection, ListDivider } from '../components/ui/GroupedListSection'
import { KomaActionButton } from '../components/ui/KomaActionButton'
import { KomaEmptyState } from '../components/ui/KomaEmptyState'
import { KomaIconButton } from '../components/ui/KomaIconButton'
import { LibraryPrivacyUnlockButton } from '../components/LibraryPrivacyUnlockButton'
import { playLongPressHaptic } from '../utils/LongPressHaptic'
import { KomaModalScaffold } from '../components/KomaModalScaffold'
import { CategoryPickerDraft, LibraryCategoryChoice, libraryCategoryChoices, LibraryCategoryPicker, libraryCategoryPickerSheetOptions } from '../components/LibraryCategoryPicker'
import { confirmLibraryRemoval } from '../components/LibraryRemoveConfirmation'
import type { LibraryUpdateCategoryTarget } from '../model/LibraryUpdateCoordinator'
import { ThemeConstants } from '../theme/ThemeConstants'
import { componentColor } from '../theme/OptionalColor'
import { gridFallbackContainerWidth } from '../utils/GridColumns'
import type { ContentSidePadding } from '../utils/ContentCutout'
import { libraryCoverGridColumnCount, libraryCoverGridGap } from '../utils/LibraryCoverLayout'
import { LibraryCoverGridAdjustment } from '../state/LibraryCoverGridAdjustment'
import { LibraryGridFrame, LibraryGridMotion, removeRetainedKeys, ShelfCaption } from '../state/LibraryGridMotion'
import { connectLibraryCoverLayout, LibraryCoverLayoutState } from '../state/LibraryCoverLayoutState'
import { LibraryPageUpdateState } from '../state/LibraryPageUpdateState'
import {
  ContinueReadingCardViewModel,
  sameContinueReadingCard,
  LibraryComicPresentation,
  LibraryPresentationByComicId,
  createLibraryComicCard,
  formatLibraryChapterCount,
} from '../model/MockLibraryData'
import {
  Comic,
  ComicId,
  ComicSourceKind,
  CustomLibraryCategory,
  LIBRARY_UNCATEGORIZED_ID,
  ReadingProgress,
  normalizeCategoryIds,
} from '../model/ComicModels'
import {
  LibraryCategoryFilter,
  LibraryCategoryDisplayStrategy,
  compareShelfTime,
  InMemoryLibraryStore,
  LibraryListOptions,
  LibraryReadStateFilter,
  LibrarySortBy,
  LibrarySortDirection,
  librarySortDirection,
  LibraryStore,
} from '../model/LibraryStore'
import {
  LibraryAvailabilityFilter,
  effectiveLibraryDefaultSort, LibrarySortSelection,
  LibraryDefaultSortPreference,
  LibraryFilterPreferences,
  LibraryFilterStore,
  RandomReadingMode,
  LibraryFilterPreferenceChanges,
  DEFAULT_LIBRARY_FILTER_PREFERENCES,
  LIBRARY_LAYOUT_MODES,
  LIBRARY_VIEW_MODES,
  LibraryGridSpacing,
  LibraryLayoutMode,
  LibraryListDensity,
  LibraryMetadataStatusFilter,
  libraryRuntimeIdFromSourceFilter,
  libraryRuntimeSourceFilter,
  libraryServerIdFromSourceFilter,
  libraryServerSourceFilter,
  LibrarySourceFilter,
  LibraryViewMode,
  libraryLayoutModeLabelKey,
  libraryViewModeLabelKey,
} from '../model/LibraryFilterStore'
import { OfflineDownloadQueueEntry, OfflineDownloadQueueStore } from '../model/OfflineDownloadQueueStore'
import { OfflineDownloadStatus } from '../model/OfflineDownloadStore'
import { OfflineDownloadRuntime } from '../model/OfflineDownloadRuntime'
import { TrackerPreferencesStore, ComicTrackerMapping } from '../model/TrackerModels'
import { LibrarySmartCategory, comicMatchesSmartCategory } from '../model/LibrarySmartCategory'
import { LibraryBatchDownloadPlan, LibraryBatchDownloadQueue } from '../model/LibraryBatchDownloadQueue'
import {
  ensureKomaContentStorageBase,
  komaContentStorageBase,
  komaRuntimeStorageKey,
} from '../model/KomaContentStorage'
import { connectRemoteProgressSyncState, RemoteProgressSyncState } from '../state/RemoteProgressSyncState'
import {
  isRemovableLocalComic,
  isRemovableShelfComic,
  LibraryStorePersistenceService,
  setCategoryDisplayStrategyAndPersistLibraryStore,
} from '../model/LibraryPersistence'
import {
  InMemoryReaderSessionStore,
  ReadingPresentationChange,
  ReaderSessionStore,
  ChapterReadMutation,
} from '../model/ReaderSessionStore'
import { AppStrings } from '../i18n/AppStrings'
import { connectLanguageState, LanguageState } from '../state/LanguageState'
import { SourceRuntimeRegistry } from '../sourceRuntime/SourceRuntimeRegistry'
import { appSourceRuntimeRegistry } from '../sourceRuntime/SourceRuntimeAppRegistry'

function s(name: string): string {
  return AppStrings.get(name)
}

interface LibraryServerSourceFilterOption {
  filter: LibrarySourceFilter
  title: string
}

interface LibraryCardCache {
  cards: Map<ComicId, LibraryCachedCard>
  categoryNames: Map<string, string>
  store: LibraryStore
  revision: number
  locale: string
  presentation: LibraryPresentationByComicId
}

interface LibraryCachedCard {
  comic: Comic
  card: ComicCoverInfo
}

interface LibraryCategoryProjection {
  sortBy: LibrarySortBy
  sortDirection: LibrarySortDirection
  libraryStore: LibraryStore
  libraryRevision: number
  readerSessionStore: ReaderSessionStore
  readerProgressRevision: number
  all: Comic[]
  categories: Map<string, Comic[]>
}

// All three styles start their first card at the same edge. The list's
// cover inset belongs inside that card. Moving it above the carousel also
// moves both tool rows and changes the outer Scroll's docking threshold.
const MODERN_BODY_GAP = ThemeConstants.SPACE_LG
const LIBRARY_CATEGORY_PAGE_DURATION = 240
const LIBRARY_PANE_LIGHT_EDGE_FADE = 24
const LIBRARY_PANE_DARK_EDGE_FADE = 40
const LIBRARY_PANE_EDGE_BLUR_PX = 12

class LibraryPaneBlurModifier implements AttributeModifier<StackAttribute> {
  private radius: number
  private options: LinearGradientBlurOptions | undefined

  constructor(radius: number, options: LinearGradientBlurOptions | undefined) {
    this.radius = radius
    this.options = options
  }

  applyNormalAttribute(stack: StackAttribute): void {
    // The direct modifier with undefined options leaves a full-viewport filter
    // in RenderService even with all stops at zero. Install the modifier only
    // when the shelf edge needs it, keeping the same scroll content mounted.
    if (this.options !== undefined) stack.linearGradientBlur(this.radius, this.options)
  }
}

@ObservedV2
class LibraryGridReadingFacts {
  @Trace revision: number = 0
}

@ObservedV2
class LibraryGridRows {
  @Trace comics: Comic[] = []
  @Trace private publishedCount: number = 0

  isPublished(index: number): boolean {
    return index >= 0 && index < this.publishedCount
  }

  update(comics: Comic[]): void {
    this.comics = comics
    this.publishedCount = comics.length
  }

  startCategory(comics: Comic[], columns: number): void {
    // A second row can stay mounted, but neither its pixels nor its actions
    // belong to the new category until the staged publication reaches it.
    const first = comics.slice(0, columns)
    const ids = new Set<ComicId>(first.map((comic: Comic): ComicId => comic.id))
    const retained = this.comics.slice(columns, Math.min(columns * 2, comics.length))
      .filter((comic: Comic): boolean => !ids.has(comic.id))
    this.comics = first.concat(retained)
    this.publishedCount = first.length
  }
}

interface LibraryComicBuilderParams {
  comic: ComicCoverInfo
}

interface LibraryShelfProjection {
  categoryId: LibraryCategoryFilter
  members: Comic[]
  comics: Comic[]
  positions: Map<ComicId, ReadingProgress>
  deferredFacts: boolean
}

interface ShelfRefresh {
  allowRemovalProjection?: boolean
  factsPrepared?: boolean
  deferReturnFacts?: boolean
  choice?: boolean
}

@ObservedV2
class LibraryGridCoverAdmission {
  @Trace ready: boolean = false
}

class LibraryGridCoverAdmissions {
  readonly byIndex = new Map<number, LibraryGridCoverAdmission>()
}

@ObservedV2
class LibraryCategoryPane {
  id: LibraryCategoryFilter
  scroller = new ListScroller()
  @Trace projection?: LibraryShelfProjection = undefined
  @Trace waiting: boolean = false
  @Trace current: boolean = false
  cardLimit: number = 0
  gridBuilt: boolean = false
  firstViewport: number = 0
  firstVisible: number = 0
  @Trace private coverAdmissions = new LibraryGridCoverAdmissions()
  @Trace factsRevision: number = 0
  @Trace offset: number = 0
  attached: boolean = false
  listMode?: boolean = undefined
  attachment: number = 0
  restoring: boolean = false
  restoreQueued: boolean = false
  load?: Promise<void> = undefined
  epoch: number = -1

  constructor(id: LibraryCategoryFilter) { this.id = id }

  canRenderCover(index: number): boolean {
    this.gridBuilt = true
    const byIndex = this.coverAdmissions.byIndex
    let admission = byIndex.get(index)
    if (admission !== undefined) return admission.ready
    // The initial active grid bypasses warmup. Observe only its first
    // viewport so a long scroll never accumulates a slot per work.
    if (this.cardLimit < 0 && index >= this.firstViewport) return true
    // Within this batch a placeholder observes its own slot. Advancing a neighboring
    // page's limit must not invalidate every mounted lazy item in that page.
    admission = new LibraryGridCoverAdmission()
    admission.ready = this.cardLimit < 0 || index < this.cardLimit
    byIndex.set(index, admission)
    return admission.ready
  }

  warmedCoverEnd(): number {
    let end = 0
    this.coverAdmissions.byIndex.forEach((slot: LibraryGridCoverAdmission, index: number): void => {
      if (slot.ready) end = Math.max(end, index + 1)
    })
    return end
  }

  hasPendingCover(limit: number): boolean {
    const slots = this.coverAdmissions.byIndex
    if (!this.attached || !this.gridBuilt || !slots.has(0)) return true
    for (const entry of slots) {
      if (entry[0] < limit && !entry[1].ready) return true
    }
    return false
  }

  setCoverLimit(limit: number): void {
    this.cardLimit = limit
    const byIndex = this.coverAdmissions.byIndex
    if (limit === 0) {
      // A detached List can still have reusable Repeat items. Replace the
      // observed owner so those placeholders reconnect to the current slots.
      if (byIndex.size > 0) this.coverAdmissions = new LibraryGridCoverAdmissions()
      return
    }
    byIndex.forEach((admission: LibraryGridCoverAdmission, index: number): void => {
      const ready = limit < 0 || index < limit
      if (admission.ready !== ready) admission.ready = ready
    })
  }
}

interface LibraryCheckboxBuilderParams {
  comic: ComicCoverInfo
  onCover: boolean
  layoutId: string
}

const HOSTED_DOWNLOAD_BUTTON = 'hosted-shelf-selection-download'
const LIBRARY_SELECTION_CHECKBOX_SIZE = 20
const LIBRARY_SELECTION_CHECKBOX_HIT_INSET =
  (ThemeConstants.TOUCH_TARGET_SM - LIBRARY_SELECTION_CHECKBOX_SIZE) / 2
// The ellipsis circle glyph draws its outline 1vp inside its nominal font box.
const LIBRARY_COVER_MENU_ICON_OFFSET = (ThemeConstants.TOUCH_TARGET_SM - ThemeConstants.FONT_SIZE_H3) / 2 - BADGE_INSET + 1
const LIBRARY_LIST_TEXT_END_INSET_RATIO = 0.8
const LIBRARY_LIST_TEXT_MIN_WIDTH = ThemeConstants.FONT_SIZE_TITLE * 10

/**
 * `displayedComics` is a projection that depends on both the injected library
 * store and persisted filters. Keep the two unresolved states separate so an
 * empty array is never presented as a confirmed empty or filtered library.
 */
enum LibraryProjectionState {
  PENDING,
  READY,
}

const CONTINUE_READING_COVER_HEIGHT = 102

@ComponentV2
struct ContinueReadingShelfCard {
  @Param artworkId: string = ''
  @Param compactList: boolean = false
  @Param info: ContinueReadingCardViewModel = {
    title: '',
    detail: '',
    progress: 0,
    color: ThemeConstants.SOURCE_LOCAL_COLOR,
    comicId: '',
  }
  @Event onOpenReader: (comicId: ComicId, chapterId?: string) => void = (_comicId: ComicId, _chapterId?: string) => {}

  private shouldShowCover(): boolean {
    const coverUri = this.info.coverUri ?? ''
    return coverUri.length > 0
  }


  build() {
    Row({ space: this.compactList ? ThemeConstants.SPACE_SM : ThemeConstants.SPACE_MD }) {
      Stack({ alignContent: Alignment.Center }) {
        SymbolGlyph($r('sys.symbol.book'))
          .fontSize(ThemeConstants.FONT_SIZE_H2)
          .fontColor([ThemeConstants.TEXT_TERTIARY])
        if (this.shouldShowCover()) {
          CachedCoverImage({
            uri: this.info.coverUri ?? '',
            coverOwnerId: this.info.comicId,
            objectFit: ImageFit.Cover,
            sourceRuntimeId: this.info.sourceRuntimeId ?? '',
            sourceImageId: this.info.sourceImageId ?? this.info.comicId,
            sourceKind: this.info.sourceKind,
            remoteServerId: this.info.remoteServerId ?? '',
            sourceMangaUrl: this.info.sourceMangaUrl ?? '',
            decodeMaxEdge: coverDecodeEdgeForDisplay(this.getUIContext(), CONTINUE_READING_COVER_HEIGHT, 256),
          })
        }
      }
      .width(76)
      .height(CONTINUE_READING_COVER_HEIGHT)
      .borderRadius(ThemeConstants.RADIUS_COVER)
      .clip(true)
      .backgroundColor(ThemeConstants.COVER_PLACEHOLDER)

      Column({ space: ThemeConstants.SPACE_SM }) {
        Text(s('library_continue_reading'))
          .fontSize(ThemeConstants.FONT_SIZE_META)
          .fontWeight(FontWeight.Medium)
          .fontColor(ThemeConstants.BRAND_PRIMARY)
        Text(this.info.title)
          .fontSize(ThemeConstants.FONT_SIZE_H2)
          .fontWeight(FontWeight.Bold)
          .fontColor(ThemeConstants.TEXT_PRIMARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        resumeLabel({ text: this.info.detail, size: ThemeConstants.FONT_SIZE_BODY, color: ThemeConstants.TEXT_SECONDARY })
        Progress({ value: this.info.progress, total: 100, type: ProgressType.Linear })
          .height(4)
          .color(ThemeConstants.BRAND_PRIMARY)
          .backgroundColor(ThemeConstants.SOFT_TINT)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding(this.compactList ? ThemeConstants.SPACE_MD : ThemeConstants.SPACE_LG)
    .id(this.artworkId)
    .transition(TransitionEffect.OPACITY)
    .borderRadius(ThemeConstants.RADIUS_CARD)
    .backgroundColor(ThemeConstants.CARD)
    .onClick(() => {
      this.onOpenReader(this.info.comicId)
    })
  }
}

export interface LibraryTitleBarPresentation {
  selectionMode: boolean
  batchProgress?: string
  openUpdates?: () => void
  batchDownloadBusy: boolean
  selectedCount: number
  menuItems: HdsNavigationMenuItemOptions[]
  cancelSelection: () => void
}

@ComponentV2
export struct LibraryPage {
  private detailTransitionScope: string = MangaDetailTransitionCoordinator.allocateScope('library')
  private readonly classicGridModifier = new ListModifier()
  private readonly modernGridModifier = new ListModifier()
  @Local private detailTransition: MangaDetailTransitionState = connectMangaDetailTransition()
  @Local private appearanceState: AppearanceState = connectAppearanceState()
  @Param libraryStore: LibraryStore = new InMemoryLibraryStore()
  @Param libraryRevision: number = 0
  @Param shelfRemovalRevision: number = -1
  @Param libraryPageUpdates: LibraryPageUpdateState = new LibraryPageUpdateState()
  private loadedLibraryPreferencesRevision: number = 0
  @Param readerSessionStore: ReaderSessionStore = new InMemoryReaderSessionStore()
  @Param readerProgressRevision: number = 0
  @Param readingPresentationChange?: ReadingPresentationChange = undefined
  @Param continueReadingCard: ContinueReadingCardViewModel = { title: '', detail: '', progress: 0, color: '', comicId: '' }
  @Param scopedContinueReadingCard: ContinueReadingCardViewModel | undefined = undefined
  @Param modernContinueReadingCards: ContinueReadingCardViewModel[] = []
  @Param modernHeader: LibraryModernHeaderState = new LibraryModernHeaderState()
  @Param modernSurfaceId: string = MANGA_DETAIL_MODERN_SHELF_SURFACE_ID
  @Param rootNavigation: RootNavigationState = new RootNavigationState()
  @Param privateShelf: boolean = false
  @Param host?: HostedShelf = undefined
  @Param serverRepairAvailable: boolean = false
  @Event onRepairServer: () => void = () => {}
  @Event onOpenSourcesRequested: () => void = () => {}
  @Event onOpenExtensionsRequested: () => void = () => {}

  private get secondaryShelf(): boolean { return this.privateShelf || this.host !== undefined }
  private get tabClearance(): number { return this.host ? 0 : ThemeConstants.FLOATING_TAB_BAR_CLEARANCE }
  private get shelfTailClearance(): number {
    return this.host && this.selectionMode ? SELECTION_TOOLBAR_CLEARANCE : this.tabClearance
  }

  private get active(): boolean {
    return this.rootNavigation.libraryTabActive
  }
  @Local private languageState: LanguageState = connectLanguageState()
  @Local private displayedComics: Comic[] = []
  private displayedCategoryComics: Comic[] = []
  @Local private displayedRevision: number = 0
  private gridRows: LibraryGridRows = new LibraryGridRows()
  private firstVisible: number = 0
  private pendingGridCategory: Comic[] | undefined = undefined
  @Local private privacy: LibraryPrivacyState = connectLibraryPrivacyState()
  private categoryRequest: number = 0
  private gridUpdateGeneration: number = 0
  private shelfCategoryProjection?: LibraryCategoryProjection
  private displayedLibraryStore?: LibraryStore
  private displayedLibraryRevision: number = -1
  private displayedCategory?: LibraryCategoryFilter = undefined
  private displayedProgressRevision: number = -1
  private displayedReadingProgress = new Map<ComicId, ReadingProgress>()
  private displayedSessionStore?: ReaderSessionStore
  @Local private projectionState: LibraryProjectionState = LibraryProjectionState.READY
  @Local private selectionMode: boolean = false
  @Local private selectionControls: SelectionControls = new SelectionControls()
  @Local private selectedIds: Set<ComicId> = new Set<ComicId>()
  @Local private batchDownloadBusy: boolean = false
  @Local private suppressOpenComicId: ComicId = ''
  @Local private sortBy: LibrarySortBy = 'lastRead'
  @Local private sortDirection: LibrarySortDirection = 'desc'
  @Local private followsDefaultSort: boolean = false
  @Local private hasCategoryContents: boolean = false
  private defaultSort: LibraryDefaultSortPreference = { sortBy: 'lastRead', sortDirection: 'desc', sortConfigured: false }
  @Local private viewMode: LibraryViewMode = 'grid'
  @Local private listDensity: LibraryListDensity = 'standard'
  @Local private gridSpacing: LibraryGridSpacing = 'standard'
  @Local private showLibraryBadges: boolean = DEFAULT_LIBRARY_FILTER_PREFERENCES.showBadges
  @Local private showLibraryUncategorized: boolean = DEFAULT_LIBRARY_FILTER_PREFERENCES.showUncategorized
  @Local private independentPrivateShelf: boolean = DEFAULT_LIBRARY_FILTER_PREFERENCES.independentPrivateShelf
  @Local private showLibraryChapterCount: boolean = false
  @Local private randomReadingMode: RandomReadingMode = DEFAULT_LIBRARY_FILTER_PREFERENCES.randomReadingMode
  @Local private simpleToolsWidth: number = 0
  @Local private showContinueReadingCard: boolean = true
  @Local private layoutMode: LibraryLayoutMode = DEFAULT_LIBRARY_FILTER_PREFERENCES.layoutMode
  @Local private filterSource: LibrarySourceFilter = 'all'
  @Local private filterReadState: LibraryReadStateFilter = 'all'
  @Local private filterCategory: LibraryCategoryFilter = 'all'
  private smartSubscriptions: (() => void)[] = []
  @Local private filterAvailability: LibraryAvailabilityFilter = 'all'
  @Local private filterMetadataStatus: LibraryMetadataStatusFilter = 'all'
  @Local private containerWidth: number = gridFallbackContainerWidth()
  @Local private containerHeight: number = 0
  @Local private coverLayout: LibraryCoverLayoutState = connectLibraryCoverLayout()
  @Local private gridAdjustment: LibraryCoverGridAdjustment = new LibraryCoverGridAdjustment()
  private readonly gridMotion: LibraryGridMotion = new LibraryGridMotion()
  private pendingShelfChoice?: LibraryShelfProjection
  @Local private layoutSafeArea: LayoutSafeAreaState = connectLayoutSafeArea()
  @Param libraryScroller: ListScroller = new ListScroller()
  @Event onRootScroll: (offset: number, state: ScrollState) => void = (_offset: number, _state: ScrollState) => {}
  private activeFilterCount(): number {
    let count = 0
    if (this.filterSource !== 'all') {
      count += 1
    }
    if (this.filterReadState !== 'all') {
      count += 1
    }
    if (this.filterAvailability !== 'all') {
      count += 1
    }
    if (this.filterMetadataStatus !== 'all') {
      count += 1
    }
    return count
  }

  private filtersButtonLabel(count: number = this.activeFilterCount()): string {
    return count > 0 ? `${s('common_filter')} · ${count}` : s('common_filter')
  }

  private closeFilterSheet(): void {
    this.filtersShown = false
  }

  @Local private filtersShown: boolean = false
  @Local private categoryEditorShown: boolean = false
  @Local private categoryChoices: LibraryCategoryChoice[] = []
  private categoryDraft: CategoryPickerDraft = new CategoryPickerDraft()
  private submittedCategoryStore?: LibraryStore
  private returningToCategories: boolean = false
  @Local private savingCategories: boolean = false
  private categoryEditComicIds: ComicId[] = []
  private titleMenu: KomaMenuController = new KomaMenuController()
  // Adjacent category panes can render the same work. A menu belongs to its card instance.
  @Local private comicActionMenuKey: string = ''
  @Local private remoteProgress: RemoteProgressSyncState = connectRemoteProgressSyncState()
  private filterPreferencesRestoreEpoch: number = 0
  private filterPreferencesMutationRevision: number = 0
  @Param presentationByComicId: LibraryPresentationByComicId = new Map<ComicId, LibraryComicPresentation>()
  @Param sourceRegistry: SourceRuntimeRegistry = appSourceRuntimeRegistry
  @Param libraryPersistenceService?: LibraryStorePersistenceService = undefined
  @Event onOpenMangaDetail: (comicId: ComicId, scope: ReaderShelfScope) => void = (_comicId: ComicId) => {}
  @Event onRandomReading: (comicId: ComicId, scope: ReaderShelfScope) => void = (_id) => {}
  @Event onContinueReading: (comicId: ComicId, bounds: ReaderCardBounds) => void = (_id, _bounds) => {}
  @Event onProgressStoreReloadRequested: () => void = () => {}
  @Event onReadingStateChanged: (comicIds: string[]) => void = () => {}
  @Event onRefresh: (category?: LibraryUpdateCategoryTarget) => Promise<void> = async () => {}
  @Local private scrollEnabled: boolean = true
  @Local private pullRefreshController: PullRefreshController = new PullRefreshController()
  @Local private coverGridScrolling: boolean = false
  @Event onImportRequested: () => void = () => {}
  @Event onSearchRequested: () => void = () => {}
  @Event onMigrationRequested: (comicIds: string[]) => void = () => {}
  @Event onOpenDownloadsRequested: () => void = () => {}
  @Event onOpenUpdatesRequested: () => void = () => {}
  @Event onOpenCategoriesRequested: () => void = () => {}
  @Event onOpenPrivateShelfRequested: () => void = () => {}
  @Event onTitleBarChange: (presentation: LibraryTitleBarPresentation) => void =
    (_presentation: LibraryTitleBarPresentation) => {}
  @Event onRemoveComicRequested: (comicId: ComicId) => Promise<boolean> = async (_comicId: ComicId) => false
  @Event onRemoveComicsRequested: (comicIds: ComicId[]) => Promise<number> = async (_comicIds: ComicId[]) => 0
  private shelfRemovalRunning: boolean = false
  @Event onEditCategoriesRequested: (comicIds: ComicId[], added: string[], removed: string[]) => void =
    (_comicIds: ComicId[], _added: string[], _removed: string[]) => {}

  @Monitor('displayedRevision')
  private updateSelectionTitleBar(): void {
    if (this.selectionMode) this.publishTitleBar()
  }

  // Use the native shelf's bell when the destination has its own updates.
  // A back button plus three actions leaves too little title room in a
  // narrow split pane. Keep the same action in More for that case.
  @Computed
  private get hostedUpdatesInTitle(): boolean {
    return !!this.host && this.libraryViewportWidth() >= 360
  }

  @Computed
  private get hostedProgress(): string { return this.host?.progress ?? '' }

  @Monitor('selectionMode', 'selectedIds', 'viewMode', 'batchDownloadBusy', 'hostedProgress',
    'hostedUpdatesInTitle', 'languageState.effectiveLocale')
  private publishTitleBar(): void {
    const downloadIcon = this.host ? ThemeConstants.SERVER_DOWNLOAD_ICON : $r('sys.symbol.arrow_down_to_line')
    const allowDownload = this.selectionMode && this.canDownloadSelection()
    const items: HdsNavigationMenuItemOptions[] = this.selectionMode ? [
      this.titleMenuItem(s('library_action_select_all'), $r('sys.symbol.checkmark_square'),
        () => { this.selectAllVisibleComics() }, this.hasVisibleLibraryContent),
      this.titleMenuItem(s('library_action_categories'), $r('sys.symbol.folder'),
        () => { this.openCategoryEditor() }, this.selectedCount() > 0, 'library-title-categories'),
      this.titleMenuItem(s('library_batch_mark_read'), $r('sys.symbol.book'),
        () => { this.markSelectedReadState(true) }, this.selectedCount() > 0),
      this.titleMenuItem(s('library_batch_mark_unread'), $r('sys.symbol.book'),
        () => { this.markSelectedReadState(false) }, this.selectedCount() > 0),
      this.titleMenuItem(s(this.host ? 'suwayomi_remove_library' : 'common_remove'), $r('sys.symbol.trash'),
        () => { this.showBatchRemoveConfirmation() }, this.selectedRemovableCount() > 0),
      this.titleMenuItem(s(this.host ? 'suwayomi_enqueue_unread' : 'library_download_unread'), downloadIcon,
        () => { void this.confirmSelectedComicsDownload(true) }, allowDownload),
      this.titleMenuItem(s(this.host ? 'suwayomi_enqueue_all' : 'library_download_all'), downloadIcon,
        () => { void this.confirmSelectedComicsDownload(false) }, allowDownload),
    ] : this.secondaryShelf ? [
      this.titleMenuItem(s('tab_search'), $r('sys.symbol.magnifyingglass'),
        () => { this.onSearchRequested() }, true, 'private-shelf-search'),
      this.titleMenuItem(s('common_more_actions'), komaTitleMoreIcon(),
        () => { this.openTitleMenu('more') }, true, PRIVATE_SHELF_MORE_BUTTON),
    ] : [
      this.titleMenuItem(s('tab_search'), $r('sys.symbol.magnifyingglass'),
        () => { this.onSearchRequested() }, true, 'library-title-search'),
      this.titleMenuItem(s('library_updates_title'), $r('sys.symbol.bell'),
        () => { this.onOpenUpdatesRequested() }, true, 'library-title-updates'),
      this.titleMenuItem(s('common_more_actions'), komaTitleMoreIcon(),
        () => { this.openTitleMenu('more') }, true, 'library-title-more'),
    ]
    if (!this.selectionMode && this.hostedUpdatesInTitle) {
      items.splice(1, 0, this.titleMenuItem(s('suwayomi_updates'), $r('sys.symbol.bell'),
        () => { this.onOpenUpdatesRequested() }, true, 'private-shelf-updates'))
    }
    if (this.selectionMode && this.host) {
      // Keep select-all and categories in their native slots. In overflow,
      // place both server download scopes before the destructive action.
      const downloads = items.splice(-2)
      const remove = items.pop()
      items.splice(2, 0, ...downloads)
      if (remove) items.push(remove)
    }
    if (this.selectionMode) {
      items.splice(2, 0, this.titleMenuItem(s('migration_title'), $r('sys.symbol.arrow_right'), () => {
        const ids = Array.from(this.selectedIds)
        this.exitSelectionMode()
        this.onMigrationRequested(ids)
      }, this.selectedCount() > 0 && Array.from(this.selectedIds).every((id: string): boolean =>
        this.host ? !this.host.progress && !!this.host.sourceIds.get(id) : canMigrateLibraryComic(this.libraryStore.getComicSummary(id)))))
    }
    this.onTitleBarChange({
      selectionMode: this.selectionMode,
      batchProgress: this.hostedProgress,
      openUpdates: this.hostedUpdatesInTitle ? (): void => { this.onOpenUpdatesRequested() } : undefined,
      batchDownloadBusy: this.batchDownloadBusy,
      selectedCount: this.selectedCount(),
      menuItems: this.selectionMode && this.hostedProgress ? [] : items,
      cancelSelection: () => {
        if (this.categoryEditorShown) this.categoryEditorShown = false
        else this.exitSelectionMode()
      },
    })
  }

  private titleMenuItem(label: string, icon: Resource, action: () => void,
    isEnabled: boolean = true, componentId: string = ''): HdsNavigationMenuItemOptions {
    return { content: { label, icon, action, isEnabled, componentId: componentId.length > 0 ? componentId : undefined } }
  }

  private closeTitleMenu(): void { this.titleMenu.close() }

  private openTitleMenu(key: string): void {
    const privateAnchor = this.layoutMode === 'modern' ? PRIVATE_SHELF_MODERN_MORE_BUTTON : PRIVATE_SHELF_MORE_BUTTON
    this.titleMenu.open(this.getUIContext(), this.secondaryShelf ? privateAnchor : `library-title-${key}`,
      () => this.titleMenuGroups(key), () => { this.showToast(s('common_unavailable')) })
  }

  // Pick from the exact projection behind the count, including smart categories and active filters.
  private categoryReady(): boolean {
    return this.displayedCategory === this.filterCategory && !this.isProjectionPending() && !this.lockedCategoryWorks()
  }

  private readingScope(): ReaderShelfScope {
    const category = this.displayedCategory ?? this.filterCategory
    if (this.host) return { category, serverShelf: true }
    if (category !== this.filterCategory || !this.selectedSmartCategory()) return { category }
    return { category, smartMembers: new Set(this.displayedCategoryComics.map((comic: Comic): string => comic.id)) }
  }

  private readRandomWork(): void {
    if (!this.active || this.randomReadingMode === 'off' || this.selectionMode || !this.categoryReady() ||
      (this.layoutMode === 'modern' && this.modernPageAnimating) || !this.displayedComics.length) return
    const rows = UIUtils.getTarget(this.displayedComics)
    const works = this.randomReadingMode === 'detail' ? rows : rows.filter(readableShelfWork)
    const id = drawShelfWork(this.host ?? this.libraryStore, works, this.displayedReadingProgress)
    if (id === undefined) {
      this.showToast(s('common_unavailable'))
      return
    }
    if (this.randomReadingMode === 'detail') {
      this.openComicDetailFromLibrary(id)
      return
    }
    const scope = this.readingScope()
    scope.randomWork = id
    this.onRandomReading(id, scope)
  }

  @Monitor('randomReadingMode', 'layoutMode', 'viewMode', 'sortBy', 'sortDirection', 'filterSource', 'filterReadState', 'filterAvailability',
    'filterMetadataStatus', 'languageState.effectiveLocale', 'displayedRevision', 'filterCategory', 'projectionState',
    'privacy.unlocked', 'privacy.presenting', 'privacy.categoryId')
  private syncModernActions(): void {
    this.countMotion.cancel()
    if (this.layoutMode !== 'modern') return
    this.modernHeader.showRandomReading = this.randomReadingMode !== 'off'
    this.modernHeader.viewMode = this.viewMode
    this.modernHeader.viewDescription = s('settings_row_library_view_mode_title') + ' · ' + s(libraryViewModeLabelKey(this.viewMode))
    const arrow = this.sortDirection === 'asc' ? ' ↑' : ' ↓'
    this.modernHeader.sortLabel = librarySortLabel(this.sortBy) + arrow
    this.modernHeader.shortSortLabel = librarySortLabel(this.sortBy, true) + arrow
    this.modernHeader.sortDescription = librarySortSummary(this.sortBy, this.sortDirection)
    const filters = this.activeFilterCount()
    this.modernHeader.filterLabel = this.filtersButtonLabel(filters)
    this.modernHeader.filterCount = filters
    // Both lengths come from the same privacy-checked category projection.
    // Never expose a previous category's size or count the entire store.
    const ready = this.categoryReady()
    const matches = ready ? this.displayedComics.length.toString() : ''
    const total = ready && filters > 0 ?
      this.displayedCategoryComics.length.toString() : ''
    if (matches === this.modernHeader.matchCount && total === this.modernHeader.categoryCount) return
    const animate = (): boolean => ready && this.modernHeader.matchCount.length > 0 && this.active &&
      this.rootNavigation.visible && this.privacy.presenting
    this.countMotion.update(this.getUIContext(), LIBRARY_COUNT_DURATION, animate, (): void => {
      this.modernHeader.matchCount = matches
      this.modernHeader.categoryCount = total
    })
  }

  @Monitor('layoutMode', 'libraryRevision', 'filterCategory', 'showContinueReadingCard', 'viewMode', 'displayedRevision',
    'showLibraryUncategorized', 'independentPrivateShelf', 'languageState.effectiveLocale',
    'modernContinueReadingCards', 'layoutSafeArea.topAvoidHeight')
  private syncModernHeader(): void {
    this.modernHeader.continueReadingEnabled = this.showContinueReadingCard
    this.modernHeader.enabled = this.layoutMode === 'modern'
    if (!this.modernHeader.enabled) return
    if (!this.modernHeaderReady) {
      this.modernHeader.chooseCategory = (id: string): void => { this.chooseModernCategory(id) }
      this.modernHeader.moveFeed = (delta: number): void => { this.moveModernFeed(delta) }
      this.modernHeader.activateTool = (tool: ShelfTool, anchor: string): void => {
        if (tool === 'random') {
          this.readRandomWork()
          return
        }
        if (tool === 'layout') {
          // The counter advances one step in the shared menu order. More
          // remains the direct picker on both modern shelves.
          const next = (LIBRARY_VIEW_MODES.indexOf(this.viewMode) + 1) % LIBRARY_VIEW_MODES.length
          this.setViewMode(LIBRARY_VIEW_MODES[next])
          return
        }
        if (tool === 'filters') {
          this.filtersShown = true
          return
        }
        this.titleMenu.open(this.getUIContext(), anchor, () => this.sortMenuGroups(),
          () => { this.showToast(s('common_unavailable')) })
      }
      this.syncModernActions()
    }
    const categories: LibraryModernCategory[] = []
    if (!this.privateShelf) {
      categories.push({ id: 'all', name: s('common_all'), locked: false })
      if (this.showLibraryUncategorized) {
        categories.push({ id: LIBRARY_UNCATEGORIZED_ID, name: s('library_category_uncategorized'), locked: false })
      }
    }
    for (const category of this.shelfCategories) {
      categories.push({ id: category.id, name: category.name, locked: !this.privateShelf && category.isPrivate === true })
    }
    if (!this.privateShelf) {
      for (const category of this.libraryStore.listSmartCategories()) {
        categories.push({ id: category.id, name: category.name, locked: false })
      }
    }
    if (categories.length !== this.modernHeader.categories.length ||
      categories.some((category: LibraryModernCategory, index: number): boolean => {
        const previous = this.modernHeader.categories[index]
        return category.id !== previous.id || category.name !== previous.name || category.locked !== previous.locked
      })) {
      this.modernHeader.revealRetainedCategory = this.host !== undefined
      this.modernHeader.categories = categories
    }
    this.syncModernPanes(categories)
    this.syncResumeHeight()
  }

  private syncResumeHeight(): void {
    const hasCards = this.resumeCards.length > 0
    if (hasCards !== this.modernHeroPresent || !this.modernHeaderReady) {
      this.modernHeroPresent = hasCards
      this.modernHeaderReady = true
      this.modernHeader.setHeader(hasCards, this.modernOuterOffset, this.shelfStatusInset())
      this.updateModernPaneSeparation()
    }
  }

  private modernHeroPresent: boolean = false
  private modernHeaderReady: boolean = false
  @Local private resumeCards: ContinueReadingCardViewModel[] = []
  private resumeScope: string = ''
  private readonly resumeMotion = new LibraryContentMotion()
  private readonly countMotion = new LibraryContentMotion()

  // Publish the header and its space in the same transaction. Covered pages
  // must settle immediately so Reader can remeasure the new slot on POP.
  @Monitor('continueReadingCard', 'scopedContinueReadingCard', 'modernContinueReadingCards', 'layoutMode',
    'showContinueReadingCard', 'filterCategory', 'privacy.categoryId', 'privacy.unlocked', 'privacy.presenting',
    'privacy.independentShelfOpen', 'libraryRevision')
  private updateResumeCards(): void {
    const modern = this.layoutMode === 'modern'
    const cards: ContinueReadingCardViewModel[] = modern ?
      (this.showContinueReadingCard ? this.modernContinueReadingCards : []) :
      (this.canShowContinueReading() ? [this.visibleContinueReadingCard()] : [])
    const scope = this.layoutMode + ':' + this.filterCategory + ':' + this.visiblePrivacyCategoryId
    this.resumeMotion.cancel()
    const previous = this.resumeCards
    const sameScope = this.resumeScope === scope
    this.resumeScope = this.hasLibraryContent ? scope : ''
    if (previous.length === cards.length &&
      previous.every((item: ContinueReadingCardViewModel, index: number): boolean => sameContinueReadingCard(item, cards[index]))) return
    const visible = (): boolean => sameScope && this.active && this.rootNavigation.visible &&
      this.hasLibraryContent && this.privacy.presenting &&
      previous.every((item: ContinueReadingCardViewModel): boolean => this.resumeWorkVisible(item.comicId))
    this.resumeMotion.update(this.getUIContext(), 240, visible, (): void => {
      this.resumeCards = cards
      if (modern && this.modernHeaderReady) this.syncResumeHeight()
    })
  }
  private centerModernAfterDock: boolean = false
  @Local private modernPanes: LibraryCategoryPane[] = []
  @Local private activeModernPane?: LibraryCategoryPane = undefined
  @Local private modernPagerIndex: number = 0
  @Local private modernWarmIndex: number = 0
  @Local private modernIdleLayout: boolean = false
  @Local private modernDeferredNeighbor?: LibraryCategoryPane = undefined
  private modernIdleRequest: number = 0
  @Local private retiringModernGrids: LibraryCategoryPane[] = []
  private readonly modernPager = new SwiperController()
  private readonly modernOuterScroller = new Scroller()
  private modernOuterOffset: number = 0
  @Local private modernPaneSeparation: number = 1
  @Local private modernPagerHeight: number = 0
  private modernOuterMounted: boolean = false
  private modernPaneEpoch: number = 0
  private modernPagerMounted: boolean = false
  private modernDocking: boolean = false
  private modernPageAnimating: boolean = false
  // Swiper must receive both transitions of the temporary authentication lock.
  @Local private movingToPrivatePane: boolean = false
  @Local private modernDockPage?: LibraryCategoryPane = undefined
  private modernTapTarget?: LibraryCategoryPane = undefined
  private modernAnimationEnd: number = -1
  private modernSwipeOrigin?: number = undefined
  private modernSelectionIntent: number = 0
  @Local private shelfFactsRevision: number = 0
  private gridReadingFacts = new Map<ComicId, LibraryGridReadingFacts>()
  private shelfFactsDeferred: boolean = false
  private shelfFactsTabActive: boolean = false
  private shelfFactsQueued = new Map<ComicId, Comic>()
  private shelfFactsSeen = new Set<ComicId>()
  private shelfFactsBatchPending: boolean = false
  private shelfRenderFrame: number = -1
  // The persisted layout may be restored before ArkUI attaches the list
  // controller on a cold launch. Start with its natural zero position.

  private onLibraryScroll(offset: number, state: ScrollState): void {
    this.onRootScroll(offset, state)
  }

  private moveModernFeed(delta: number): void {
    const pane = this.activeModernPane
    if (!this.modernOuterMounted || pane === undefined) return
    const body = pane.offset
    if (delta > 0) {
      const beforeDock = Math.max(0, this.modernHeader.dockTarget() - this.modernOuterOffset)
      const headerMove = Math.min(beforeDock, delta)
      if (headerMove !== 0) this.modernOuterScroller.scrollBy(0, headerMove)
      if (delta > headerMove) pane.scroller.scrollBy(0, delta - headerMove)
    } else {
      const bodyMove = Math.min(Math.max(0, body), -delta)
      if (bodyMove !== 0) pane.scroller.scrollBy(0, -bodyMove)
      if (delta + bodyMove < 0) this.modernOuterScroller.scrollBy(0, delta + bodyMove)
    }
  }

  private onModernScroll(state: ScrollState): void {
    const body = this.activeModernPane?.offset ?? 0
    this.modernHeader.scroll(this.modernOuterOffset, body, state === ScrollState.Scroll, this.shelfStatusInset())
    this.onRootScroll(this.modernOuterOffset + body, state)
  }

  private onModernOuterScrollStop(): void {
    this.modernHeader.settle(this.getUIContext(), this.shelfStatusInset(),
      this.host && this.modernOuterMounted && !this.modernDocking ? this.modernOuterScroller : undefined)
    if (this.modernDocking) {
      this.modernDocking = false
      this.warmModernNeighbors()
    }
    if (this.centerModernAfterDock) {
      this.centerModernAfterDock = false
      this.modernHeader.centerRevision++
    }
  }

  private updateModernPaneSeparation(): void {
    const remaining = this.modernHeader.dockTarget() - this.modernOuterOffset
    this.modernPaneSeparation = Math.max(0, Math.min(1, remaining / LIBRARY_CHIP_ROW_HEIGHT))
  }

  private modernPaneTopPadding(pane: LibraryCategoryPane): number {
    if (this.modernPaneSeparation === 0) return 0
    // A scrolled category has consumed some or all of its lead space. Give
    // that part back to the viewport while the shared header is expanded.
    // Ease it out over the existing title row so the list can flow behind
    // the docked glass. Keep the pager and the scrollable lead space fixed.
    const lead = this.modernPaneHeadroom()
    // The faded part of a deep page can run under the lower edge of the
    // chip row, while the continuation card still has its own clear space.
    const overlap = Math.min(this.modernPaneClippedDepth(pane), MODERN_BODY_GAP + ThemeConstants.SPACE_SM)
    return (Math.min(lead, Math.max(0, pane.offset)) - overlap) * this.modernPaneSeparation
  }

  private modernPaneClippedDepth(pane: LibraryCategoryPane): number {
    return Math.max(0, pane.offset - this.modernPaneHeadroom())
  }

  private modernPaneEdgeFade(pane: LibraryCategoryPane): number {
    if (this.modernPaneSeparation === 0) return 0
    const mode = this.appearanceState.colorMode
    const effectiveMode = mode === ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET ?
      (this.getUIContext().getHostContext() as common.UIAbilityContext).config.colorMode : mode
    const limit = effectiveMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK ?
      LIBRARY_PANE_DARK_EDGE_FADE : LIBRARY_PANE_LIGHT_EDGE_FADE
    return Math.min(this.modernPaneClippedDepth(pane), limit) * this.modernPaneSeparation
  }

  private modernPaneFadeEnd(): string {
    // Preserve the shelf RGB at zero alpha to avoid a grey band in light mode.
    const surface = componentColor(ThemeConstants.BG_SUB, this.getUIContext())
    return ColorMetrics.rgba(surface.red, surface.green, surface.blue, 0).color
  }

  private modernPaneBlur(pane: LibraryCategoryPane): LinearGradientBlurOptions | undefined {
    const fade = this.modernPaneEdgeFade(pane)
    const viewport = this.modernPagerHeight - this.modernPaneTopPadding(pane)
    if (fade <= 0 || viewport <= fade) return undefined
    // The strip loses blur at the same edge where the background fade ends.
    return { direction: GradientDirection.Bottom, fractionStops: [[1, 0], [0, fade / viewport], [0, 1]] }
  }

  private currentLibraryScroller(): ListScroller {
    return this.layoutMode === 'modern' ? this.activeModernPane?.scroller ?? this.libraryScroller : this.libraryScroller
  }

  private modernCategoryIndex(id: string): number {
    return this.modernPanes.findIndex((pane: LibraryCategoryPane): boolean => pane.id === id)
  }

  // Off-screen cards can remain mounted in both directions. A switch
  // changes the role of two pages, not the badges on every cached card.
  private activateModernPane(next?: LibraryCategoryPane): void {
    const previous = this.activeModernPane
    if (previous === next) return
    if (previous !== undefined) previous.current = false
    if (next !== undefined) next.current = true
    this.activeModernPane = next
  }

  private syncModernPanes(categories: LibraryModernCategory[]): void {
    const panesChanged = this.modernPanes.length !== categories.length ||
      categories.some((category: LibraryModernCategory, index: number): boolean => this.modernPanes[index].id !== category.id)
    if (panesChanged) {
      const previous = this.modernPanes
      this.modernPanes = categories.map((category: LibraryModernCategory): LibraryCategoryPane =>
        previous.find((pane: LibraryCategoryPane): boolean => pane.id === category.id) ?? new LibraryCategoryPane(category.id))
      // An inserted or removed chip can shift a pending pager index.
      this.modernSelectionIntent++
      this.modernDockPage = undefined
      this.modernSwipeOrigin = undefined
    }
    if (panesChanged || !this.modernPagerMounted || this.activeModernPane === undefined ||
      !this.modernPanes.includes(this.activeModernPane)) {
      this.modernPagerIndex = Math.max(0, this.modernCategoryIndex(this.filterCategory))
      this.retiringModernGrids = []
      this.modernWarmIndex = this.modernPagerIndex
      this.activateModernPane(this.modernPanes[this.modernPagerIndex])
      this.modernHeader.selectCategory(this.filterCategory)
      this.modernHeader.shelfScroller = this.modernOuterScroller
    }
    const pane = this.activeModernPane
    if (pane?.id === this.filterCategory && pane.projection?.comics !== this.displayedComics) {
      pane.setCoverLimit(-1)
      pane.epoch = this.modernPaneEpoch
      pane.projection = {
        categoryId: this.displayedCategory ?? this.filterCategory, members: this.displayedCategoryComics,
        comics: this.displayedComics, positions: this.displayedReadingProgress, deferredFacts: this.shelfFactsDeferred,
      }
      if (this.viewMode !== 'list') pane.firstViewport = this.modernGridWarmLimit(pane)
      this.restoreModernPaneScroll(pane)
      this.warmModernNeighbors()
    }
  }

  @Monitor('libraryRevision', 'readerProgressRevision', 'filterSource', 'filterReadState',
    'filterAvailability', 'filterMetadataStatus', 'libraryPageUpdates.preferencesRevision')
  private invalidateModernNeighbors(): void {
    if (this.layoutMode !== 'modern') return
    this.modernPaneEpoch++
    this.warmModernNeighbors()
  }

  @Monitor('rootNavigation.libraryTabActive', 'rootNavigation.visible', 'projectionState')
  private resumeModernNeighbors(): void {
    if (this.layoutMode === 'modern') this.warmModernNeighbors()
  }

  private warmModernNeighbors(): void {
    if (!this.active || !this.rootNavigation.visible || this.isProjectionPending() || !this.modernPagerMounted ||
      this.modernDocking || this.modernDockPage !== undefined || this.modernPageAnimating) return
    this.getUIContext().postFrameCallback(new LibraryGridFrame((): void => {
      if (!this.active || !this.rootNavigation.visible || this.layoutMode !== 'modern' || !this.modernPagerMounted ||
        this.modernDocking || this.modernDockPage !== undefined || this.modernPageAnimating) return
      if (this.modernWarmIndex !== this.modernPagerIndex) this.releaseOldModernGrids()
      this.modernWarmIndex = this.modernPagerIndex
      this.modernPanes.forEach((pane: LibraryCategoryPane, index: number): void => {
        if (pane === this.activeModernPane) return
        if (Math.abs(this.modernPagerIndex - index) <= 1) {
          void this.prepareModernPane(pane)
        } else if (!pane.waiting && !pane.attached) {
          pane.projection = undefined
          pane.setCoverLimit(0)
        }
      })
      const ticket = ++this.modernIdleRequest
      if (this.privateShelf || this.viewMode === 'list' || this.modernIdleLayout) return
      this.getUIContext().postDelayedFrameCallback(new LibraryGridFrame((stamp: number): void => {
        if (ticket === this.modernIdleRequest) this.layoutIdleNeighbors(stamp)
      }), ROOT_COLD_WORK_QUIET_MS)
    }))
  }

  // Swiper can cache a projection without ever laying out a single card.
  // Do not force either viewport during startup, a gesture or a transition.
  // A tap before this quiet frame follows the ordinary on-demand path.
  private layoutIdleNeighbors(frame: number): void {
    if (!this.modernPagerMounted || !this.active || !this.rootNavigation.visible || this.layoutMode !== 'modern' ||
      this.viewMode === 'list' || this.privateShelf || this.movingToPrivatePane || this.modernDocking ||
      this.modernDockPage !== undefined || this.modernPageAnimating || this.modernSwipeOrigin !== undefined ||
      this.isProjectionPending() || this.modernWarmIndex !== this.modernPagerIndex ||
      this.modernPanes[this.modernPagerIndex] !== this.activeModernPane || this.privateCategoryIds.has(this.filterCategory) ||
      this.shelfRenderFrame === frame || rootColdWorkRemainingMs() > 0) return
    const grids: LibraryCategoryPane[] = []
    for (const index of [this.modernPagerIndex + 1, this.modernPagerIndex - 1]) {
      const pane = this.modernPanes[index]
      if (pane === undefined) continue
      if (this.privateCategoryIds.has(pane.id) || pane.restoring || pane.offset > 0 || pane.waiting ||
        pane.epoch !== this.modernPaneEpoch) return
      if (!pane.gridBuilt && pane.cardLimit > 0 && (pane.projection?.comics.length ?? 0) > 0) grids.push(pane)
    }
    if (grids.length === 0) return
    // The native cache switch applies to both sides. Give each empty List
    // a separate frame, then leave admission to the usual one-card queue.
    this.shelfRenderFrame = frame
    this.modernDeferredNeighbor = grids[1]
    this.modernIdleLayout = true
    for (const pane of grids) {
      pane.setCoverLimit(0)
      void this.prepareModernPane(pane)
    }
    const ui = this.getUIContext()
    ui.postFrameCallback(new LibraryGridFrame((stamp: number): void => {
      const split = this.modernDeferredNeighbor !== undefined
      this.modernDeferredNeighbor = undefined
      if (split && rootInteractionRemainingMs() <= 0) {
        this.shelfRenderFrame = stamp
        ui.postFrameCallback(new LibraryGridFrame((): void => { this.modernIdleLayout = false }))
      } else {
        this.modernIdleLayout = false
      }
    }))
  }

  // A long jump can discard the previous page AND its fully warmed neighbors.
  // Release at most one row across that old viewport per frame. Never retain
  // a private grid, or change real row heights under a saved scroll position.
  private releaseOldModernGrids(): void {
    const hidden: LibraryCategoryPane[] = []
    if (this.viewMode === 'list' || this.privateShelf) {
      this.retiringModernGrids = hidden
      return
    }
    const columns = this.libraryGridColumnCount()
    for (let i = Math.max(0, this.modernWarmIndex - 1); i <= this.modernWarmIndex + 1; i++) {
      const pane = this.modernPanes[i]
      if (pane === undefined || Math.abs(i - this.modernPagerIndex) <= 1 || pane === this.activeModernPane ||
        this.privateCategoryIds.has(pane.id) || !pane.attached || pane.waiting || pane.restoring || pane.offset > 0) continue
      const ready = pane.warmedCoverEnd()
      if (ready > columns && ready <= this.modernGridWarmLimit(pane)) hidden.push(pane)
    }
    this.retiringModernGrids = hidden
    if (hidden.length === 0) return
    let queue = this.retiringModernGrids
    const release = (): void => {
      if (this.retiringModernGrids !== queue) return
      if (!this.active || !this.rootNavigation.visible || this.privateShelf ||
        this.modernDockPage !== undefined || this.modernPageAnimating || this.modernSwipeOrigin !== undefined ||
        this.viewMode === 'list') {
        this.retiringModernGrids = []
        return
      }
      const grid = queue[0]
      const end = grid.warmedCoverEnd()
      if (end <= columns || grid.waiting || !grid.attached || grid.restoring || grid.offset > 0 ||
        grid === this.activeModernPane || this.privateCategoryIds.has(grid.id)) {
        this.retiringModernGrids = queue.slice(1)
        queue = this.retiringModernGrids
        if (queue.length === 0) return
      } else {
        grid.setCoverLimit(end - columns)
      }
      this.getUIContext().postFrameCallback(new LibraryGridFrame(release))
    }
    this.getUIContext().postFrameCallback(new LibraryGridFrame(release))
  }

  private prepareModernPane(pane: LibraryCategoryPane): Promise<void> {
    if (pane.load !== undefined) return pane.load
    const projectionReady = pane.projection !== undefined && pane.epoch === this.modernPaneEpoch
    if (projectionReady && (this.viewMode === 'list' || pane.cardLimit < 0 ||
      pane.cardLimit >= this.modernGridWarmLimit(pane))) return Promise.resolve()
    if (this.paneLocked(pane)) return Promise.resolve()
    pane.waiting = true
    const epoch = this.modernPaneEpoch
    const store = this.libraryStore
    const session = this.readerSessionStore
    const isFresh = (): boolean => this.layoutMode === 'modern' && this.active && this.rootNavigation.visible &&
      epoch === this.modernPaneEpoch && store === this.libraryStore && session === this.readerSessionStore &&
      this.modernPanes.includes(pane) &&
      !this.paneLocked(pane)
    let prepare: Promise<void>
    try {
      prepare = projectionReady ? this.prepareModernGridFrame(pane, isFresh) : this.readModernPane(pane, isFresh)
    } catch (error) {
      // Synchronous setup failures must release the same waiting flag as a rejected load.
      prepare = Promise.reject(error)
    }
    const operation = prepare.then((): void => {
      if (isFresh()) pane.epoch = epoch
    }).catch((): void => {
      console.info('[Library] step=modern_category_projection_failed')
    }).finally((): void => {
      pane.waiting = false
      pane.load = undefined
      if (this.active && this.layoutMode === 'modern' && epoch !== this.modernPaneEpoch) this.warmModernNeighbors()
    })
    pane.load = operation
    return operation
  }

  /** @throws 书架数据或阅读状态加载失败时交由分类页加载流程处理。 */
  private async readModernPane(pane: LibraryCategoryPane, isFresh: () => boolean): Promise<void> {
    const group = this.libraryStore.listSmartCategories()
      .find((category: LibrarySmartCategory): boolean => category.id === pane.id)
    const scope = group === undefined ? pane.id : 'all'
    const strategy = this.libraryStore.getCategoryDisplayStrategy(pane.id)
    const sort = this.effectiveSortForCategory(pane.id, strategy)
    const needsReadingFacts = sort.sortBy === 'latestChapter' || sort.sortBy === 'unreadCount' ||
      this.filterReadState !== 'all' || group !== undefined
    const reading = this.readerSessionStore
    await this.libraryStore.prepareShelfSummaries(scope, isFresh,
      (ids: ComicId[]): Promise<void> => isFresh() ? reading.prepareShelfPositions(ids, isFresh) : Promise.resolve())
    if (!isFresh()) return
    const comics = this.libraryStore.listShelfSummaries(scope)
    await this.readerSessionStore.prepareShelfPositions(comics.map((comic: Comic): ComicId => comic.id), isFresh)
    if (!isFresh()) return
    if (needsReadingFacts) {
      const prepared = await this.readerSessionStore.prepareShelfReadingFactsAsync(comics, isFresh)
      if (!isFresh()) return
      if (!prepared) this.prepareShelfReadingFacts(comics)
    }
    hiTraceMeter.startTrace('KomaModernPublishCategory', comics.length)
    try {
      const positions = this.readerSessionStore.shelfPositions(comics.map((comic: Comic): ComicId => comic.id))
      const ordered = this.shelfComicsForOptions(positions, this.currentListOptions(scope, sort.sortBy, sort.sortDirection))
      // A returning page needs its real row heights at the saved position.
      if (pane.restoring) pane.setCoverLimit(-1)
      pane.projection = this.projectShelfWorks(scope, ordered, positions, !needsReadingFacts, group)
      this.restoreModernPaneScroll(pane)
    } finally {
      hiTraceMeter.finishTrace('KomaModernPublishCategory', comics.length)
    }
    if (!needsReadingFacts && pane.projection !== undefined) {
      const visible = pane.projection.comics.slice(0, 18)
      void this.readerSessionStore.prepareShelfReadingFactsAsync(visible, isFresh,
        (): Promise<void> => this.waitForShelfRender(isFresh, pane)).then(async (prepared: boolean): Promise<void> => {
        if (prepared && await this.nextShelfRenderFrame(isFresh, pane)) {
          pane.factsRevision++
          if (this.viewMode === 'list') this.shelfFactsRevision++
        }
      }).catch((): void => { console.info('[Library] step=visible_reading_facts_failed') })
    }
    if (this.viewMode !== 'list' && pane.cardLimit >= 0) await this.prepareModernGridFrame(pane, isFresh)
  }

  private modernGridWarmLimit(pane: LibraryCategoryPane): number {
    const columns = this.libraryGridColumnCount()
    const rowHeight = this.modernCoverHeight() + this.libraryGridRowGap()
    const height = this.modernPagerHeight || this.containerHeight || this.layoutSafeArea.windowSizeVp.height
    const viewportRows = Math.max(2, Math.ceil(height / Math.max(1, rowHeight)) + 1)
    return Math.min(pane.projection?.comics.length ?? 0, viewportRows * columns)
  }

  private async prepareModernGridFrame(pane: LibraryCategoryPane, isFresh: () => boolean): Promise<void> {
    // Keep the scroll extent from the start. The first frame also lays out
    // the lazy list. Don't build a whole row on top of that work on a tap.
    // The cold layout can report its actual height while warmup is waiting.
    // Keep the limit on an inactive page so finishing warmup cannot unlock
    // every other mounted placeholder in the same frame.
    while (pane.cardLimit >= 0 && pane.cardLimit < this.modernGridWarmLimit(pane) && isFresh()) {
      if (!await this.nextShelfRenderFrame(isFresh, pane)) return
      if (pane.cardLimit < 0) break
      const limit = this.modernGridWarmLimit(pane)
      if (pane.cardLimit >= limit) break
      const cover = pane.cardLimit
      const tapped = pane === this.modernDockPage || pane === this.modernTapTarget
      // Once the List has built its first viewport and filled every mounted
      // slot, the extra estimate no longer needs a frame per offscreen row.
      if (tapped && cover > 0 && !pane.hasPendingCover(limit)) {
        pane.setCoverLimit(limit)
        break
      }
      const count = this.modernPaneRequested(pane) && !(tapped && cover === 0) ? this.libraryGridColumnCount() : 1
      hiTraceMeter.startTrace('KomaModernWarmCover', cover)
      pane.setCoverLimit(Math.min(limit, cover + count))
      hiTraceMeter.finishTrace('KomaModernWarmCover', cover)
    }
  }

  private modernPaneRequested(pane: LibraryCategoryPane): boolean {
    return pane === this.modernTapTarget || pane === this.modernDockPage ||
      this.modernSwipeOrigin !== undefined || this.modernPageAnimating
  }

  private shelfRenderWaitMs(pane?: LibraryCategoryPane): number {
    if (!this.active || !this.rootNavigation.visible || (pane !== undefined && this.modernPaneRequested(pane))) return 0
    return rootInteractionRemainingMs()
  }

  private async waitForShelfRender(isCurrent: () => boolean, pane?: LibraryCategoryPane): Promise<void> {
    // Keep the data prefetch independent of optional UI work. Only explicit
    // category navigation needs the neighboring cover nodes during a gesture.
    while (isCurrent()) {
      const remaining = this.shelfRenderWaitMs(pane)
      if (remaining <= 0) return
      await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, remaining) })
    }
  }

  private async nextShelfRenderFrame(isCurrent: () => boolean, pane?: LibraryCategoryPane): Promise<boolean> {
    while (isCurrent()) {
      await this.waitForShelfRender(isCurrent, pane)
      if (!isCurrent()) return false
      const frame = await new Promise<number>((resolve: (timestamp: number) => void): void => {
        this.getUIContext().postFrameCallback(new LibraryGridFrame(resolve))
      })
      if (!isCurrent()) return false
      // A tap can mount an extra neighbor for Swiper's cache. Its covers
      // aren't on screen during the requested transition. A finger swipe
      // clears modernDockPage and can immediately use either neighbor.
      if (pane !== undefined && this.modernPageAnimating && this.modernDockPage !== undefined &&
        pane !== this.modernDockPage && pane !== this.modernTapTarget) continue
      // Independent callbacks can run in the same VSync. Admit one cover
      // or badge update, even when several queries finish together.
      if (frame !== this.shelfRenderFrame && this.shelfRenderWaitMs(pane) <= 0) {
        this.shelfRenderFrame = frame
        return true
      }
    }
    return false
  }

  private chooseModernCategory(id: string): void {
    const index = this.modernCategoryIndex(id)
    if (index < 0 || this.movingToPrivatePane) return
    const pane = this.modernPanes[index]
    this.modernSwipeOrigin = undefined
    const intent = ++this.modernSelectionIntent
    // Start an uncached read before the chip animation flushes pending
    // ArkUI layout. Keep mounted grids untouched until the chip is selected.
    const locked = this.paneLocked(pane)
    let pending: Promise<void> | undefined
    if (!locked) {
      // The chip animation can run queued promise callbacks synchronously.
      // Mark the user's target before that flush without mounting a List
      // inside it. A fast read must not wait for the offscreen idle timer.
      this.modernTapTarget = pane
      try {
        if (pane !== this.activeModernPane && pane.projection === undefined) pending = this.prepareModernPane(pane)
        this.modernHeader.selectCategory(id)
      } finally {
        this.modernTapTarget = undefined
      }
    }
    this.modernDockPage = pane
    if (this.viewMode !== 'list' && pane !== this.activeModernPane && !locked) {
      // An offscreen List may have warmed its data without creating a single
      // cell. Stage those grids on their first real layout, keeping existing
      // cells and saved scroll positions intact during the native transition.
      for (const other of this.modernPanes) {
        if (other === this.activeModernPane || other.gridBuilt || other.cardLimit === 0 || other.restoring ||
          other.offset > 0 || other.waiting || other.projection === undefined || this.paneLocked(other)) continue
        other.setCoverLimit(0)
        if (other !== pane && other.attached) void this.prepareModernPane(other)
      }
    }
    if (index === this.modernPagerIndex && pane === this.activeModernPane) {
      this.modernAnimationEnd = index
      if (this.paneLocked(pane)) void this.commitModernPage(index, true)
      else this.finishModernDockIfReady()
      return
    }
    // Like the Debug prototype, the tap selects the chip immediately. The
    // native horizontal animation ends before the new page starts docking.
    this.modernAnimationEnd = -1
    const isCurrent = (): boolean => this.modernSelectionIntent === intent && this.active && this.rootNavigation.visible &&
      this.layoutMode === 'modern' && this.modernDockPage === pane
    void (pending ?? this.prepareModernPane(pane)).then((): void => {
      if (isCurrent()) this.modernPager.changeIndex(index, true)
    })
  }

  private finishModernDockIfReady(): void {
    if (this.modernAnimationEnd !== this.modernPagerIndex || this.modernDockPage === undefined ||
      this.modernDockPage !== this.activeModernPane || !this.modernOuterMounted) return
    this.modernDockPage = undefined
    this.dockModernCategory()
  }

  private onModernPageAnimationEnd(index: number): void {
    const origin = this.modernSwipeOrigin
    this.modernSwipeOrigin = undefined
    this.modernPageAnimating = false
    this.modernAnimationEnd = index
    const pane = this.modernPanes[index]
    // A swipe into a page that has used up its lead space brings its saved
    // reading position back under the docked rail. Shallow pages keep the
    // shared header where it is, and the viewport guards the swipe itself.
    if (origin !== undefined && origin !== index && this.modernDockPage === undefined &&
      !this.modernHeader.docked && pane !== undefined && !this.paneLocked(pane) &&
      pane.attached && pane.offset >= this.modernPaneHeadroom()) {
      this.modernDockPage = pane
    }
    this.finishModernDockIfReady()
    this.warmModernNeighbors()
  }

  private dockModernCategory(): void {
    const dock = this.modernHeader.dockTarget()
    const remaining = dock - this.modernOuterOffset
    if (remaining > 0.5) {
      this.modernDocking = true
      this.centerModernAfterDock = true
      this.modernOuterScroller.scrollTo({ xOffset: 0, yOffset: dock,
        animation: { duration: 260, curve: curves.cubicBezierCurve(0.24, 0.70, 0.32, 1) } })
    } else {
      // Half a vp only decides whether to animate. A tap must still move the
      // last pixel, without waiting for a tiny animation to report a stop.
      if (remaining > 0) this.modernOuterScroller.scrollTo({ xOffset: 0, yOffset: dock, animation: false })
      this.modernHeader.centerRevision++
      this.warmModernNeighbors()
    }
  }

  private async commitModernPage(index: number, openLocked: boolean = false): Promise<void> {
    const pane = this.modernPanes[index]
    if (pane === undefined || this.layoutMode !== 'modern' || this.movingToPrivatePane) return
    if (this.modernPagerIndex === index && this.activeModernPane === pane && !openLocked) return
    this.modernPagerIndex = index
    const request = ++this.categoryRequest
    const isCurrent = (): boolean => request === this.categoryRequest && this.layoutMode === 'modern' &&
      this.active && this.rootNavigation.visible && this.modernPanes[this.modernPagerIndex] === pane
    const isPrivate = this.privateCategoryIds.has(pane.id)
    if (isPrivate && !this.privateShelf && this.privacy.visibleCategoryId !== pane.id) {
      this.movingToPrivatePane = true
      const result = await this.privacy.openCategory(this.getUIContext().getHostContext() as common.UIAbilityContext,
        pane.id, isCurrent)
      this.movingToPrivatePane = false
      if (!isCurrent() || result !== LibraryPrivacyAuthResult.SUCCESS) {
        if (this.modernDockPage === pane) this.modernDockPage = undefined
        const previousIndex = this.modernCategoryIndex(this.filterCategory)
        if (previousIndex >= 0 && this.active && this.layoutMode === 'modern') this.modernPager.changeIndex(previousIndex, true)
        this.modernHeader.selectCategory(this.filterCategory)
        const message = libraryPrivacyAuthMessage(result)
        if (message.length > 0 && this.active) this.showToast(message)
        return
      }
    }
    this.modernHeader.selectCategory(pane.id)
    await this.prepareModernPane(pane)
    if (!isCurrent()) return
    const projection = pane.projection
    if (projection === undefined) {
      this.showToast(s('common_unavailable'))
      const previousIndex = this.modernCategoryIndex(this.filterCategory)
      if (previousIndex >= 0) this.modernPager.changeIndex(previousIndex, true)
      this.modernHeader.selectCategory(this.filterCategory)
      return
    }
    if (this.privateShelf && (!isPrivate || !this.privacy.selectIndependentShelfCategory(pane.id))) return
    const previous = this.activeModernPane
    this.markFilterPreferencesMutation()
    this.filterCategory = pane.id
    this.activateModernPane(pane)
    if (this.viewMode !== 'list') pane.firstViewport = this.modernGridWarmLimit(pane)
    pane.setCoverLimit(-1)
    this.modernHeader.setBodyOffset(pane.offset)
    this.applyCategorySort(this.libraryStore.getCategoryDisplayStrategy(pane.id))
    this.setShelfFactsDeferred(projection.deferredFacts)
    this.publishShelfProjection(projection)
    if (!this.privateShelf && previous !== undefined && previous !== pane && this.privateCategoryIds.has(previous.id)) {
      previous.projection = undefined
    }
    if (!isPrivate) {
      this.privacy.leaveCategory()
      this.saveFilterPreferences({ category: pane.id })
    }
    if (this.shelfFactsDeferred) this.queueShelfReadingFacts(projection.comics.slice(0, 18))
    this.getUIContext().postFrameCallback(new LibraryGridFrame((): void => {
      if (isCurrent()) this.finishModernDockIfReady()
    }))
    this.warmModernNeighbors()
  }

  private setShelfFactsDeferred(deferred: boolean): void {
    this.shelfFactsDeferred = deferred
    this.shelfFactsSeen.clear()
    this.shelfFactsQueued.clear()
  }

  private queueShelfReadingFacts(comics: Comic[]): void {
    // Badge builders enqueue missing facts without subscribing the mounted
    // rows to tab activity. The page's monitor owns that gate.
    if (!this.shelfFactsDeferred || !this.shelfFactsTabActive) return
    for (const comic of comics) {
      if (comic.chapterCatalogDeferred !== true || this.shelfFactsSeen.has(comic.id)) continue
      this.shelfFactsSeen.add(comic.id)
      this.shelfFactsQueued.set(comic.id, comic)
    }
    this.scheduleShelfReadingFacts()
  }

  private scheduleShelfReadingFacts(): void {
    if (this.shelfFactsBatchPending || this.shelfFactsQueued.size === 0) return
    this.shelfFactsBatchPending = true
    this.getUIContext().postFrameCallback(new LibraryGridFrame((): void => {
      const works: Comic[] = []
      for (const comic of this.shelfFactsQueued.values()) {
        works.push(comic)
        this.shelfFactsQueued.delete(comic.id)
        if (works.length >= 18) break
      }
      void this.loadVisibleReadingFacts(works).finally((): void => {
        this.shelfFactsBatchPending = false
        this.scheduleShelfReadingFacts()
      })
    }))
  }

  private async loadVisibleReadingFacts(comics: Comic[]): Promise<void> {
    if (comics.length === 0) return
    const revision = this.displayedRevision
    const readingRevision = this.readerProgressRevision
    const session = this.readerSessionStore
    const layoutMode = this.layoutMode
    const isCurrent = (): boolean => this.shelfFactsDeferred && revision === this.displayedRevision &&
      readingRevision === this.readerProgressRevision && session === this.readerSessionStore && layoutMode === this.layoutMode
    try {
      const prepared = await session.prepareShelfReadingFactsAsync(comics, isCurrent,
        (): Promise<void> => this.waitForShelfRender(isCurrent))
      if (!isCurrent()) return
      if (!prepared) this.prepareShelfReadingFacts(comics)
      if (this.viewMode === 'list') {
        if (await this.nextShelfRenderFrame(isCurrent)) this.shelfFactsRevision++
      } else {
        // Keep one database read, and publish each observed badge separately.
        for (let i = 0; i < comics.length; i++) {
          const facts = this.gridReadingFacts.get(comics[i].id)
          if (facts === undefined) continue
          if (!await this.nextShelfRenderFrame(isCurrent)) return
          hiTraceMeter.startTrace('KomaShelfPublishBadge', i)
          facts.revision++
          hiTraceMeter.finishTrace('KomaShelfPublishBadge', i)
        }
      }
    } catch (_error) {
      console.info('[Library] step=visible_reading_facts_failed')
    }
  }

  // Mihon links publish shelf and progress together. Project that committed
  // state once when the shelf is visible, including when returning to it.
  @Monitor('libraryStore', 'libraryRevision', 'readerSessionStore', 'readerProgressRevision',
    'rootNavigation.libraryTabActive', 'rootNavigation.visible')
  private onShelfDataChange(change: IMonitor): void {
    if (this.host && change.dirty.includes('libraryRevision')) {
      try {
        this.applyFilterPreferences(this.host.filters.loadSync())
      } catch (_error) {
        this.beginFilterPreferencesRestore()
      }
      if (this.categoryEditorShown) {
        // A multi-book mutation may have completed only part of the batch.
        // Rebase the open picker on the same identities, even if a successful
        // write removed books from the current category or selection.
        const current = this.categoryEditComicIds.map((id: ComicId): Comic | undefined =>
          this.libraryStore.getComicSummary(id)).filter((item): boolean => item !== undefined) as Comic[]
        if (current.length !== this.categoryEditComicIds.length) {
          this.closeMissingCategoryTargets()
        } else {
          this.confirmCategoryRead(current)
          this.categoryChoices = libraryCategoryChoices(this.libraryStore.listCustomCategories(), current)
        }
      }
    }
    // Returning from server category management is a navigation event.
    // A failed refresh publishes no new revision; keep the submitted
    // changes editable against the old frame until a full read succeeds.
    if (this.host && this.returningToCategories && this.rootNavigation.visible && !this.categoryEditorShown) {
      this.returningToCategories = false
      this.openCategoryEditor(true)
    }
    // Only a live data change within the same visible shelf can reuse its
    // old positions. Tab activation, category switches and detail return
    // already own their transitions.
    if (change.dirty.includes('rootNavigation.visible') || change.dirty.includes('rootNavigation.libraryTabActive')) {
      this.gridMotion.cancelReorder()
      this.syncDisplayedSnapshotFromProps()
      return
    }
    if (this.pendingShelfChoice) {
      // Membership can change visibility while a sheet is still open.
      // Never hold old private works for an exit or reuse a stale sort.
      if (this.displayedLibraryStore !== this.libraryStore || this.displayedLibraryRevision !== this.libraryRevision) {
        this.refreshDisplayedSnapshotFromStore()
      } else this.refreshShelfChoice()
      return
    }
    this.reorderShelf((): void => { this.syncDisplayedSnapshotFromProps() })
  }

  private reorderShelf(publish: () => void, target?: Comic[]): void {
    const pane = this.layoutMode === 'modern' ? this.activeModernPane : undefined
    if (this.coverLayout.layoutMotion === 'off' || !this.active || !this.rootNavigation.visible ||
      this.displayedCategory !== this.filterCategory || (!this.displayedComics.length && !target) ||
      this.isProjectionPending() || this.lockedCategoryWorks() ||
      (this.layoutMode === 'modern' && (!pane?.attached || pane.id !== this.filterCategory || pane.restoring ||
        this.modernPageAnimating || this.modernDocking || this.modernDockPage !== undefined))) {
      this.gridMotion.cancelReorder()
      publish()
      return
    }
    this.gridMotion.reorder(this.getUIContext(), {
      scroller: this.currentLibraryScroller(),
      itemCount: this.displayedComics.length,
      motion: this.coverLayout.layoutMotion,
      listGroup: (): number => this.workGroup(this.viewMode),
      comicIdAt: (index: number): string | undefined => this.displayedComics[index]?.id,
      removeRetained: target ? removeRetainedKeys(target, (comic: Comic): string => comic.id) : undefined,
    }, pane?.firstVisible ?? this.firstVisible, (): number => {
      publish()
      return this.displayedComics.length
    })
  }

  private syncDisplayedSnapshotFromProps(): void {
    this.shelfFactsTabActive = this.active
    if (!this.active || !this.rootNavigation.visible) return
    if (this.pendingShelfChoice) {
      this.refreshDisplayedSnapshotFromStore()
      return
    }
    // Initial grid presentation uses the same visible-work batches as the
    // modern category pager. Keep using them on the startup snapshot refresh.
    const preferVisibleFacts = this.viewMode !== 'list' &&
      (this.displayedLibraryStore === undefined || this.shelfFactsDeferred)
    this.syncDisplayedSnapshot(preferVisibleFacts)
  }

  private syncDisplayedSnapshot(deferReturnFacts: boolean = false): void {
    const sameShelf = this.displayedLibraryStore === this.libraryStore && this.displayedLibraryRevision === this.libraryRevision &&
      this.displayedSessionStore === this.readerSessionStore
    if (sameShelf && !this.usesLiveShelfFiltersOrSort()) {
      if (this.displayedProgressRevision === this.readerProgressRevision) return
      if (this.applyWorkReadingChange(deferReturnFacts)) return
    }
    hiTraceMeter.startTrace('KomaShelfProjection', this.libraryRevision)
    try {
      this.refreshDisplayedSnapshotFromStore({ allowRemovalProjection: true, deferReturnFacts })
    } finally {
      hiTraceMeter.finishTrace('KomaShelfProjection', this.libraryRevision)
    }
  }

  /** Progress alone changes neither category membership nor static filters. */
  private applyWorkReadingChange(deferReturnFacts: boolean): boolean {
    const change = this.readingPresentationChange
    if (change?.revision !== this.readerProgressRevision || this.displayedProgressRevision + 1 !== change.revision ||
      change.comicIds.length !== 1 || this.filterReadState !== 'all' || this.sortBy === 'unreadCount' ||
      this.selectedSmartCategory()?.filters.some(filter => filter.method === 'hasUnread' || filter.method === 'started') === true) {
      return false
    }
    const id = change.comicIds[0]
    const summary = this.libraryStore.getComicSummary(id)
    if (summary !== undefined && !deferReturnFacts) this.prepareShelfReadingFacts([summary])
    const positions = this.displayedReadingProgress
    const progress = this.readerSessionStore.getProgress(id)
    const updatedAt = progress?.updatedAt
    if (this.sortBy === 'lastRead' && positions.get(id)?.updatedAt !== updatedAt) {
      const index = this.displayedComics.findIndex((comic: Comic): boolean => comic.id === id)
      if (index >= 0) {
        const work = this.displayedComics[index]
        const next = this.displayedComics.slice()
        next.splice(index, 1)
        let lower = 0
        let upper = next.length
        while (lower < upper) {
          const mid = Math.floor((lower + upper) / 2)
          const other = next[mid]
          const order = compareShelfTime(updatedAt, positions.get(other.id)?.updatedAt, this.sortDirection) ||
            (other.createdAt - work.createdAt) || work.sortTitle.localeCompare(other.sortTitle)
          if (order === 0) return false
          if (order < 0) upper = mid
          else lower = mid + 1
        }
        if (lower !== index) {
          next.splice(lower, 0, work)
          this.displayedComics = next
          this.displayedRevision += 1
        }
      }
    }
    this.displayedProgressRevision = this.readerProgressRevision
    if (progress === undefined) positions.delete(id)
    else positions.set(id, progress)
    if (summary !== undefined && deferReturnFacts) {
      if (!this.shelfFactsDeferred) this.setShelfFactsDeferred(true)
      this.shelfFactsSeen.delete(id)
      this.queueShelfReadingFacts([summary])
    }
    return true
  }

  private usesLiveShelfFiltersOrSort(): boolean {
    // Downloads, tracking mappings and source identities can change while
    // another page is open without advancing the shelf or progress revisions.
    return this.filterAvailability !== 'all' || this.sortBy === 'source' || this.sortBy === 'lastUpdate' ||
      (this.filterCategory !== 'all' && (this.selectedSmartCategory()?.filters.some(filter =>
        filter.method === 'downloaded' || filter.method === 'tracking') ?? false))
  }

  @Monitor('remoteProgress.syncRevision')
  private onRemoteProgressSyncRevChanged(): void {
    void this.remoteProgress.syncRevision
    this.onProgressStoreReloadRequested()
  }

  @Monitor('libraryPageUpdates.preferencesRevision', 'rootNavigation.libraryTabActive', 'rootNavigation.visible')
  private onLibraryPreferencesChanged(): void {
    // A Settings save only invalidates this shelf. Read it when the shelf is
    // visible so its re-render cannot interrupt the native switch (#361).
    const revision = this.libraryPageUpdates.preferencesRevision
    if (!this.active || !this.rootNavigation.visible || this.loadedLibraryPreferencesRevision === revision) return
    this.loadedLibraryPreferencesRevision = revision
    this.beginFilterPreferencesRestore()
  }

  private lastPrivateCategoryIds?: Set<string>

  @Computed
  private get privateCategoryIds(): Set<string> {
    void this.libraryRevision
    const next = privateLibraryCategoryIds(this.libraryStore.listCustomCategories())
    const previous = this.lastPrivateCategoryIds
    if (previous !== undefined && previous.size === next.size &&
      Array.from(next).every((id: string): boolean => previous.has(id))) return previous
    this.lastPrivateCategoryIds = next
    return next
  }

  @Computed
  private get shelfCategories(): CustomLibraryCategory[] {
    void this.libraryRevision
    const categories = this.libraryStore.listCustomCategories()
    if (this.privateShelf) return categories.filter((category: CustomLibraryCategory): boolean => category.isPrivate === true)
    if (this.independentPrivateShelf) {
      return categories.filter((category: CustomLibraryCategory): boolean => category.isPrivate !== true)
    }
    return categories
  }

  private get visiblePrivacyCategoryId(): string {
    if (!this.privateShelf && this.privacy.independentShelfOpen) return ''
    return this.privacy.visibleCategoryId
  }

  @Monitor('privacy.unlocked', 'privacy.categoryId')
  private refreshPrivacyProjection(): void {
    if (this.privateShelf || !this.privateCategoryIds.has(this.filterCategory)) return
    if (!this.privacy.unlocked) {
      this.categoryEditorShown = false
      this.exitSelectionMode()
    }
    this.refreshDisplayedSnapshotFromStore()
  }

  @Monitor('privacy.presenting')
  private refreshResumedPrivacyProjection(): void {
    if (!this.privateShelf && this.privacy.visibleCategoryId === this.filterCategory) this.refreshDisplayedSnapshotFromStore()
  }

  private refreshShelfChoice(): void {
    this.refreshDisplayedSnapshotFromStore({ choice: true })
  }

  // A full-width sheet can hide every cover below the resume card.
  // Preserve live previews whenever any part of the works is visible.
  private sheetCoversWorks(): boolean {
    if (!this.filtersShown || this.coverLayout.layoutMotion === 'off') return false
    try {
      const ui = this.getUIContext()
      const sheet = ui.getFrameNodeById(this.detailTransitionScope + '-filters')
      const shelf = ui.getFrameNodeById(this.detailTransitionScope)
      if (!sheet || !shelf || sheet.getMeasuredSize().width < shelf.getMeasuredSize().width) return false
      const pane = this.layoutMode === 'modern' ? this.activeModernPane : undefined
      const first = this.displayedComics[pane?.firstVisible ?? this.firstVisible]
      if (!first) return this.displayedComics.length === 0
      const cover = ui.getFrameNodeById(this.detailCardId('layout', first.id, pane) + ':cover')
      // HDS places the sheet by translation after layout.
      return !!cover && cover.getPositionToWindowWithTransform().y >= sheet.getPositionToWindowWithTransform().y
    } catch (_error) {
      // A detached sheet must never block applying a choice.
      return false
    }
  }

  private showShelfChoice(): void {
    const projection = this.pendingShelfChoice
    if (!projection) return
    this.reorderShelf((): void => { this.publishShelfProjection(projection) }, projection.comics)
  }

  private refreshDisplayedSnapshotFromStore(options: ShelfRefresh = {}): void {
    const allowRemovalProjection = options.allowRemovalProjection === true
    const category = this.validCategoryFilter()
    const strategy = this.libraryStore.getCategoryDisplayStrategy(this.filterCategory)
    this.applyCategorySort(strategy)
    // A committed removal doesn't invalidate the reading facts of survivors.
    // Remove it from the last projection without sorting or querying its survivors.
    const removalOnly = allowRemovalProjection && this.shelfRemovalRevision === this.libraryRevision &&
      this.displayedLibraryRevision + 1 === this.libraryRevision && this.displayedCategory === this.filterCategory &&
      this.displayedLibraryStore === this.libraryStore && this.displayedSessionStore === this.readerSessionStore &&
      this.displayedProgressRevision === this.readerProgressRevision
    if (removalOnly) {
      const remains = (comic: Comic): boolean => this.libraryStore.getComicSummary(comic.id) !== undefined
      this.displayedCategoryComics = this.displayedCategoryComics.filter(remains)
      this.hasCategoryContents = this.displayedCategoryComics.length > 0
      this.displayedComics = UIUtils.getTarget(this.displayedComics).filter(remains)
      for (const id of this.displayedReadingProgress.keys()) {
        if (this.libraryStore.getComicSummary(id) === undefined) this.displayedReadingProgress.delete(id)
      }
      this.displayedLibraryRevision = this.libraryRevision
      this.displayedRevision += 1
      this.removeMissingSelectedComics()
      return
    }
    const scoped = this.libraryStore.listShelfSummaries(category)
    const link = this.libraryPageUpdates.mihonLink
    const reading = this.readingPresentationChange
    const scopedLink = allowRemovalProjection && link?.revision === this.libraryRevision &&
      this.displayedLibraryRevision + 1 === this.libraryRevision && this.displayedCategory === this.filterCategory &&
      this.displayedLibraryStore === this.libraryStore && this.displayedSessionStore === this.readerSessionStore &&
      (this.displayedProgressRevision === this.readerProgressRevision ||
        (this.displayedProgressRevision + 1 === this.readerProgressRevision && reading?.revision === this.readerProgressRevision &&
          reading.comicIds.every((id: ComicId): boolean => link.comicIds.includes(id))))
    // The link refreshes the two works' catalogs and positions in a single
    // commit. Keep reading facts for other works from the existing projection.
    const changed = scopedLink ? scoped.filter((comic: Comic): boolean => link.comicIds.includes(comic.id)) : scoped
    const smartCategory = this.selectedSmartCategory()
    const deferDisplayFacts = options.deferReturnFacts === true && smartCategory === undefined && this.filterReadState === 'all' &&
      this.sortBy !== 'latestChapter' && this.sortBy !== 'unreadCount'
    if (deferDisplayFacts) {
      // For ordinary ordering, positions determine the new slot. Chapter
      // statistics can update the visible cards asynchronously after projection.
      this.setShelfFactsDeferred(true)
    } else if (!options.factsPrepared) {
      if (this.shelfFactsDeferred) this.setShelfFactsDeferred(false)
      hiTraceMeter.startTrace('KomaShelfReadingFacts', changed.length)
      try {
        this.prepareShelfReadingFacts(changed)
      } finally {
        hiTraceMeter.finishTrace('KomaShelfReadingFacts', changed.length)
      }
    }
    const positions = this.readerSessionStore.shelfPositions(scoped.map((comic: Comic): ComicId => comic.id))
    const nextComics = this.orderedCategoryComics(category, positions)
    const projection = this.projectShelfWorks(category, nextComics, positions, this.shelfFactsDeferred, smartCategory)
    if (options.choice) {
      this.pendingShelfChoice = projection
      if (this.sheetCoversWorks()) this.gridMotion.cancelReorder()
      else this.showShelfChoice()
    } else {
      this.publishShelfProjection(projection)
    }
    if (deferDisplayFacts) this.queueShelfReadingFacts(this.displayedComics.slice(0, 18))
  }

  private projectShelfWorks(scope: LibraryCategoryFilter, ordered: Comic[], positions: Map<ComicId, ReadingProgress>,
    deferredFacts: boolean, group?: LibrarySmartCategory): LibraryShelfProjection {
    const privateIds = this.privateCategoryIds
    const visibleScope = this.canDisplayPrivateCategory(scope) ? scope : ''
    const visibleComics = this.privateShelf && visibleScope.length === 0 ? [] : privateIds.size === 0 ? ordered :
      ordered.filter((comic: Comic): boolean => showLibraryComic(comic, privateIds, visibleScope))
    const categoryComics = this.filterSmartCategoryComics(visibleComics, group)
    const sourceKinds = this.sourceKindsForFilter()
    const scopedComics = sourceKinds === undefined && this.filterReadState === 'all' ? categoryComics :
      categoryComics.filter((comic: Comic): boolean => {
      if (sourceKinds !== undefined && !sourceKinds.includes(comic.sourceKind)) return false
      return this.filterReadState === 'all' || this.readerSessionStore.comicReadingState(comic) === this.filterReadState
    })
    const comics = this.filterMetadataStatusComics(
      this.filterAvailabilityComics(this.filterPreciseSourceComics(scopedComics)))
    // Smart groups read the same 'all' summaries. Counts, reorders and
    // incremental updates belong to the group that produced these rows.
    return { categoryId: group?.id ?? scope, members: categoryComics, comics, positions, deferredFacts }
  }

  private publishShelfProjection(projection: LibraryShelfProjection): void {
    if (this.pendingShelfChoice) this.gridMotion.cancelReorder()
    this.pendingShelfChoice = undefined
    this.displayedCategoryComics = projection.members
    this.hasCategoryContents = projection.members.length > 0
    this.displayedComics = projection.comics
    this.displayedLibraryStore = this.libraryStore
    this.displayedLibraryRevision = this.libraryRevision
    this.displayedCategory = projection.categoryId
    this.displayedProgressRevision = this.readerProgressRevision
    this.displayedReadingProgress = projection.positions
    this.displayedSessionStore = this.readerSessionStore
    this.displayedRevision += 1
    this.removeMissingSelectedComics()
  }

  private prepareShelfReadingFacts(comics: Comic[]): void {
    if (this.readerSessionStore.prepareShelfReadingFacts(comics)) return
    // Incognito and a failed projection read use the active work's actual state.
    for (const comic of comics) {
      if (comic.chapterCatalogDeferred !== true) continue
      this.libraryStore.getComic(comic.id)
      this.readerSessionStore.prepareWorkChapterStates(comic.id)
    }
  }

  private orderedShelfComics(category: LibraryCategoryFilter, positions: Map<ComicId, ReadingProgress>): Comic[] {
    return this.shelfComicsForOptions(positions, this.currentListOptions(category))
  }

  private shelfComicsForOptions(positions: Map<ComicId, ReadingProgress>, options: LibraryListOptions): Comic[] {
    return this.libraryStore.listOrderedShelfSummaries(positions, options)
  }

  private orderedCategoryComics(category: LibraryCategoryFilter, positions: Map<ComicId, ReadingProgress>): Comic[] {
    // Live source names and chapter-update times need to be read on each refresh.
    if (this.sortBy === 'source' || this.sortBy === 'lastUpdate' || this.sortBy === 'unreadCount' ||
      this.sortBy === 'latestChapter') return this.orderedShelfComics(category, positions)

    const cached = this.shelfCategoryProjection
    // Categories with the same sort take a subsequence of one ordered shelf.
    // Menu actions publish synchronously, before ArkUI would refresh a @Computed cache.
    if (cached !== undefined && cached.sortBy === this.sortBy && cached.sortDirection === this.sortDirection &&
      cached.libraryStore === this.libraryStore && cached.libraryRevision === this.libraryRevision &&
      cached.readerSessionStore === this.readerSessionStore && cached.readerProgressRevision === this.readerProgressRevision) {
      return category === 'all' ? cached.all : cached.categories.get(category) ?? []
    }

    if (category !== 'all') return this.orderedShelfComics(category, positions)
    const all = this.orderedShelfComics('all', positions)
    const categories = new Map<string, Comic[]>()
    all.forEach((comic: Comic): void => {
      const memberships = normalizeCategoryIds(comic.categoryIds)
      const views = memberships.length === 0 ? [LIBRARY_UNCATEGORIZED_ID] : memberships
      views.forEach((id: string): void => {
        const members = categories.get(id)
        if (members === undefined) categories.set(id, [comic])
        else members.push(comic)
      })
    })
    this.shelfCategoryProjection = {
      sortBy: this.sortBy,
      sortDirection: this.sortDirection,
      libraryStore: this.libraryStore,
      libraryRevision: this.libraryRevision,
      readerSessionStore: this.readerSessionStore,
      readerProgressRevision: this.readerProgressRevision,
      all,
      categories,
    }
    return category === 'all' ? all : categories.get(category) ?? []
  }

  private isProjectionPending(): boolean {
    return this.projectionState === LibraryProjectionState.PENDING
  }

  private selectedSmartCategory(): LibrarySmartCategory | undefined {
    return this.libraryStore.listSmartCategories().find((category: LibrarySmartCategory): boolean => category.id === this.filterCategory)
  }

  private filterSmartCategoryComics(comics: Comic[], group?: LibrarySmartCategory): Comic[] {
    if (group === undefined) return comics
    const tracked = new Set<string>()
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    if (group.filters.some((filter): boolean => filter.method === 'tracking')) {
      new TrackerPreferencesStore(context).mappingSnapshot().forEach((mapping: ComicTrackerMapping): void => {
        if (mapping.mappingState === 'confirmed' && mapping.userConfirmed) tracked.add(mapping.comicId)
      })
    }
    const downloaded = group.filters.some((filter): boolean => filter.method === 'downloaded')
      ? new Set<string>(this.downloadedComicAvailability(comics).keys()) : new Set<string>()
    return comics.filter((comic: Comic): boolean => comicMatchesSmartCategory(comic, group,
      { reader: this.readerSessionStore, downloaded, tracked }))
  }

  private markFilterPreferencesMutation(): void {
    this.filterPreferencesMutationRevision += 1
  }

  private filterMetadataStatusComics(comics: Comic[]): Comic[] {
    if (this.filterMetadataStatus === 'all') {
      return comics
    }
    return comics.filter((comic: Comic): boolean =>
      (comic.sourceMetadata?.status ?? comic.localMetadata?.status ?? 'unknown') === this.filterMetadataStatus)
  }

  private filterAvailabilityComics(comics: Comic[]): Comic[] {
    if (this.filterAvailability === 'all') {
      return comics
    }
    const downloadedComics = this.downloadedComicAvailability(comics)
    if (this.filterAvailability === 'downloaded') {
      return comics.filter((comic: Comic): boolean => downloadedComics.has(comic.id))
    }
    if (this.filterAvailability === 'fully_downloaded') {
      return comics.filter((comic: Comic): boolean => downloadedComics.get(comic.id) === OfflineDownloadStatus.DOWNLOADED)
    }
    if (this.filterAvailability === 'partially_downloaded') {
      return comics.filter((comic: Comic): boolean => downloadedComics.get(comic.id) === OfflineDownloadStatus.PARTIAL)
    }
    return comics.filter((comic: Comic): boolean => !downloadedComics.has(comic.id))
  }

  private downloadedComicAvailability(comics: Comic[]): Map<ComicId, OfflineDownloadStatus> {
    if (this.host) return this.host.downloads
    const comicAvailability = new Map<ComicId, OfflineDownloadStatus>()
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      // Shelf filters consume the queue projection for the current shelf scope.
      const entries = new OfflineDownloadQueueStore(komaContentStorageBase(context), komaRuntimeStorageKey(context))
        .loadTasksForComics(comics.map((comic: Comic): ComicId => comic.id))
      const entriesByComicId = new Map<ComicId, OfflineDownloadQueueEntry[]>()
      entries.forEach((entry: OfflineDownloadQueueEntry) => {
        if (entry.status !== OfflineDownloadStatus.DOWNLOADED) {
          return
        }
        const existing = entriesByComicId.get(entry.comicId) ?? []
        existing.push(entry)
        entriesByComicId.set(entry.comicId, existing)
      })
      const chapterIdsByComic = this.libraryStore.listComicsChapterIds(Array.from(entriesByComicId.keys()))
      comics.forEach((comic: Comic) => {
        const chapterEntries = entriesByComicId.get(comic.id)
        if (chapterEntries === undefined) return
        const chapterIds = new Set<string>((chapterIdsByComic.get(comic.id) ?? [])
          .filter((id: string): boolean => id.trim().length > 0))
        if (chapterIds.size === 0) {
          return
        }
        const downloadedChapterIds = new Set<string>()
        for (let index = 0; index < chapterEntries.length; index += 1) {
          const entry = chapterEntries[index]
          if (!chapterIds.has(entry.chapterId)) {
            continue
          }
          downloadedChapterIds.add(entry.chapterId)
        }
        if (downloadedChapterIds.size === 0) {
          return
        }
        if (downloadedChapterIds.size === chapterIds.size) {
          comicAvailability.set(comic.id, OfflineDownloadStatus.DOWNLOADED)
          return
        }
        comicAvailability.set(comic.id, OfflineDownloadStatus.PARTIAL)
      })
    } catch (error) {
      void error
      console.info('[Library] step=download_filter_load_failed reason=download_filter')
    }
    return comicAvailability
  }

  private filterPreciseSourceComics(comics: Comic[]): Comic[] {
    const serverId = libraryServerIdFromSourceFilter(this.filterSource)
    if (serverId !== undefined) {
      if (this.host) return comics.filter((comic: Comic): boolean => this.host?.sourceIds.get(comic.id) === serverId)
      return comics.filter((comic: Comic): boolean => comic.remoteServerId === serverId)
    }
    const sourceId = libraryRuntimeIdFromSourceFilter(this.filterSource)
    if (sourceId !== undefined) {
      return comics.filter((comic: Comic): boolean => comic.sourceRuntimeId === sourceId)
    }
    if (this.filterSource === 'source_package') {
      return comics.filter((comic: Comic): boolean => this.isSourcePackageComic(comic))
    }
    if (this.filterSource === 'private') {
      return comics.filter((comic: Comic): boolean => this.isPrivateLibraryComic(comic))
    }
    return comics
  }

  private isSourcePackageComic(comic: Comic): boolean {
    return comic.sourceKind === ComicSourceKind.PRIVATE_LIBRARY &&
      comic.sourceRuntimeId !== undefined &&
      comic.sourceRuntimeId.trim().length > 0
  }

  private isPrivateLibraryComic(comic: Comic): boolean {
    if (this.isSourcePackageComic(comic)) {
      return false
    }
    return comic.sourceKind === ComicSourceKind.PRIVATE_LIBRARY ||
      comic.sourceKind === ComicSourceKind.KOMGA_REMOTE ||
      comic.sourceKind === ComicSourceKind.KAVITA_REMOTE ||
      comic.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE ||
      comic.sourceKind === ComicSourceKind.OPDS_REMOTE ||
      comic.sourceKind === ComicSourceKind.WEBDAV_REMOTE
  }

  private currentListOptions(category: LibraryCategoryFilter, sortBy: LibrarySortBy = this.sortBy,
    sortDirection: LibrarySortDirection = this.sortDirection): LibraryListOptions {
    return {
      readerSessionStore: this.readerSessionStore,
      sortBy,
      sortDirection,
      chapterUpdateTimes: sortBy === 'lastUpdate' ? this.host?.updateTimes ?? cachedLibraryChapterUpdateTimes() : undefined,
      sourceSortName: sortBy === 'source' ? (comic: Comic): string => this.librarySourceSortName(comic) : undefined,
      filterCategoryId: category,
    }
  }

  private validCategoryFilter(): LibraryCategoryFilter {
    if (this.privateShelf) return this.filterCategory
    if (this.selectedSmartCategory() !== undefined) return 'all'
    if (this.filterCategory === 'all') return 'all'
    if (this.filterCategory === LIBRARY_UNCATEGORIZED_ID && this.showLibraryUncategorized) return LIBRARY_UNCATEGORIZED_ID
    if (this.privateCategoryIds.has(this.filterCategory) && this.privacy.categoryId !== this.filterCategory) {
      this.filterCategory = 'all'
      return 'all'
    }
    const categoryExists = this.libraryStore.listCustomCategories().some((category: CustomLibraryCategory): boolean => {
      return category.id === this.filterCategory
    })
    if (categoryExists) {
      return this.filterCategory
    }
    this.filterCategory = 'all'
    this.markFilterPreferencesMutation()
    this.saveFilterPreferences({ category: 'all' })
    console.info('[Library] step=category_filter_reset reason=missing_category')
    return 'all'
  }

  private sourceKindsForFilter(): ComicSourceKind[] | undefined {
    if (this.filterSource === 'all') {
      return undefined
    }
    if (libraryServerIdFromSourceFilter(this.filterSource) !== undefined) {
      return [
        ComicSourceKind.PRIVATE_LIBRARY,
        ComicSourceKind.KOMGA_REMOTE,
        ComicSourceKind.KAVITA_REMOTE,
        ComicSourceKind.SUWAYOMI_REMOTE,
        ComicSourceKind.OPDS_REMOTE,
        ComicSourceKind.WEBDAV_REMOTE,
      ]
    }
    if (libraryRuntimeIdFromSourceFilter(this.filterSource) !== undefined) {
      return [ComicSourceKind.PRIVATE_LIBRARY]
    }
    if (this.filterSource === 'local') {
      return [ComicSourceKind.LOCAL_ARCHIVE, ComicSourceKind.LOCAL_FOLDER]
    }
    if (this.filterSource === 'private') {
      return [
        ComicSourceKind.PRIVATE_LIBRARY,
        ComicSourceKind.KOMGA_REMOTE,
        ComicSourceKind.KAVITA_REMOTE,
        ComicSourceKind.SUWAYOMI_REMOTE,
        ComicSourceKind.OPDS_REMOTE,
        ComicSourceKind.WEBDAV_REMOTE,
      ]
    }
    if (this.filterSource === 'komga') {
      return [ComicSourceKind.KOMGA_REMOTE]
    }
    if (this.filterSource === 'suwayomi') return [ComicSourceKind.SUWAYOMI_REMOTE]
    if (this.filterSource === 'kavita') {
      return [ComicSourceKind.KAVITA_REMOTE]
    }
    if (this.filterSource === 'opds') {
      return [ComicSourceKind.OPDS_REMOTE]
    }
    if (this.filterSource === 'webdav') {
      return [ComicSourceKind.WEBDAV_REMOTE]
    }
    return [ComicSourceKind.PRIVATE_LIBRARY]
  }

  private beginFilterPreferencesRestore(): void {
    this.filterPreferencesRestoreEpoch += 1
    const restoreEpoch = this.filterPreferencesRestoreEpoch
    const mutationRevision = this.filterPreferencesMutationRevision
    void this.restoreFilterPreferences(restoreEpoch, mutationRevision)
  }

  private async restoreFilterPreferences(restoreEpoch: number, mutationRevision: number): Promise<void> {
    let refreshProjection = true
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      const preferencesValue = await (this.host?.filters ?? new LibraryFilterStore(context)).load()
      if (restoreEpoch !== this.filterPreferencesRestoreEpoch ||
        mutationRevision !== this.filterPreferencesMutationRevision) {
        console.info('[Library] step=filter_restore_discarded reason=state_changed')
        return
      }
      // Display-only preferences do not change membership or ordering (#361).
      // Keep the existing snapshot; only display fields need updating.
      refreshProjection = this.applyFilterPreferences(preferencesValue) ||
        this.displayedLibraryStore !== this.libraryStore || this.displayedLibraryRevision !== this.libraryRevision ||
        this.displayedSessionStore !== this.readerSessionStore || this.displayedProgressRevision !== this.readerProgressRevision
    } catch (error) {
      void error
      console.info('[Library] step=filter_restore_failed reason=filter_restore')
    } finally {
      if (restoreEpoch === this.filterPreferencesRestoreEpoch) {
        // Compute the current projection before exposing it. This covers the
        // persisted snapshot, a user mutation that won the race, and default
        // filters after an unavailable preferences store.
        if (refreshProjection) this.refreshDisplayedSnapshotFromStore()
        this.projectionState = LibraryProjectionState.READY
      }
    }
  }

  private saveFilterPreferences(changes: LibraryFilterPreferenceChanges): void {
    // The two pages share appearance. Temporary filters and selection belong to their page.
    if (this.privateShelf && changes.viewMode === undefined && changes.layoutMode === undefined) return
    const revision = this.filterPreferencesMutationRevision
    const restoreEpoch = this.filterPreferencesRestoreEpoch
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      void (this.host?.filters ?? new LibraryFilterStore(context)).update(changes)
        .then((value: LibraryFilterPreferences) => {
          const current = (): boolean => revision === this.filterPreferencesMutationRevision &&
            restoreEpoch === this.filterPreferencesRestoreEpoch
          if (!current()) return
          const publish = (): void => {
            if (this.applyFilterPreferences(value)) this.refreshDisplayedSnapshotFromStore()
          }
          if (changes.layoutMode === undefined || value.layoutMode === this.layoutMode ||
            !this.active || this.coverLayout.layoutMotion === 'off') {
            publish()
            return
          }
          // Wait for the menu's dismissal transaction. Switch the navigation
          // title separately so only the two feeds participate in the fade.
          const ui = this.getUIContext()
          ui.postFrameCallback(new LibraryGridFrame((): void => {
            if (!current()) return
            if (!this.active || !this.rootNavigation.visible || this.coverLayout.layoutMotion === 'off') {
              publish()
              return
            }
            ui.animateTo({ duration: 0 }, (): void => { this.modernHeader.enabled = value.layoutMode === 'modern' })
            const duration = appMotion().duration(290)
            ui.animateTo({ duration, curve: Curve.EaseInOut, onFinish: beginAppMotion(duration + 100) }, publish)
          }))
        })
        .catch(() => {
          console.info('[Library] step=filter_save_failed reason=filter_save')
          if (revision === this.filterPreferencesMutationRevision && restoreEpoch === this.filterPreferencesRestoreEpoch) {
            void this.recoverFilterPreferencesAfterSave()
          }
        })
    } catch (_error) {
      console.info('[Library] step=filter_save_failed reason=filter_save')
      void this.recoverFilterPreferencesAfterSave()
    }
  }

  private setSortBy(sortBy: LibrarySortBy, sortDirection: LibrarySortDirection): void {
    if (!this.followsDefaultSort && this.sortBy === sortBy && this.sortDirection === sortDirection) {
      return
    }
    if (this.filterCategory !== 'all') {
      this.saveCategorySort(sortBy, sortDirection, false)
      return
    }
    this.markFilterPreferencesMutation()
    this.defaultSort = { sortBy, sortDirection, sortConfigured: true }
    this.refreshShelfChoice()
    this.invalidateModernNeighbors()
    this.saveFilterPreferences({ sortBy, sortDirection })
  }

  private saveCategorySort(sortBy: LibrarySortBy, sortDirection: LibrarySortDirection, followsDefaultSort: boolean): void {
    const persistence = this.libraryPersistenceService
    if (!this.host && persistence === undefined) {
      this.showToast(s('library_category_display_save_failed'))
      return
    }
    const strategy = this.libraryStore.getCategoryDisplayStrategy(this.filterCategory)
    try {
      const next: LibraryCategoryDisplayStrategy = {
        categoryId: this.filterCategory, sortBy, sortDirection, followsDefaultSort,
        readState: strategy?.readState ?? 'all',
        updatedAt: Date.now(),
      }
      if (this.host) this.host.filters.saveOrder(this.libraryStore, next)
      else if (persistence) setCategoryDisplayStrategyAndPersistLibraryStore(this.libraryStore, persistence, next)
      this.refreshShelfChoice()
      this.invalidateModernNeighbors()
    } catch (_error) {
      this.showToast(s('library_category_display_save_failed'))
    }
  }

  private setViewMode(viewMode: LibraryViewMode): void {
    if (this.viewMode === viewMode) {
      return
    }
    this.markFilterPreferencesMutation()
    const swap = this.viewMode === 'list' || viewMode === 'list'
    // On a swap the incoming cover must be able to reuse the outgoing
    // bitmap immediately. Its own target resolution follows the layout.
    const edge = this.viewMode === 'list' ? coverDecodeEdgeForDisplay(this.getUIContext(), this.libraryListCoverHeight()) :
      this.libraryGridCoverDecodeEdge()
    this.changeCardLayout((): void => {
      if (this.layoutMode === 'modern' && this.coverLayout.layoutMotion !== 'off') {
        // Blend the glyphs in place. A restored preference or an unchanged
        // count must not replay the transition.
        this.getUIContext().animateTo({ duration: appMotion().duration(170), curve: Curve.EaseInOut }, (): void => {
          this.modernHeader.viewMode = viewMode
        })
      }
      this.viewMode = viewMode
    }, swap ? 'swap' : 'caption', swap ? edge : 0)
    this.saveFilterPreferences({ viewMode })
  }

  private setCardDensity(value: LibraryListDensity, list: boolean): void {
    if (list !== (this.viewMode === 'list') || value === (list ? this.listDensity : this.gridSpacing)) return
    this.markFilterPreferencesMutation()
    if (list) {
      this.changeCardLayout((): void => { this.listDensity = value }, 'density')
      this.saveFilterPreferences({ listDensity: value })
    } else {
      this.changeCardLayout((): void => { this.gridSpacing = value }, 'gap', this.libraryGridCoverDecodeEdge())
      this.saveFilterPreferences({ gridSpacing: value })
    }
  }

  private workGroup(mode: LibraryViewMode): number {
    return mode === 'list' && this.layoutMode === 'simple' ? (this.resumeCards.length > 0 ? 3 : 2) : 0
  }

  private shelfCaption(): ShelfCaption {
    return {
      onCover: this.viewMode === 'cover_grid',
      titleSize: this.viewMode === 'cover_grid' ? COVER_TITLE_FONT_SIZE :
        this.viewMode === 'list' ? ThemeConstants.FONT_SIZE_TITLE : ThemeConstants.FONT_SIZE_BODY,
      chapterSize: this.viewMode === 'cover_grid' ? COVER_SUBTITLE_FONT_SIZE : ThemeConstants.FONT_SIZE_CAPTION,
    }
  }

  // A menu has no pinch point. Use the work in the middle of the viewport.
  // Reading a saved preference on launch never starts an animation.
  private changeCardLayout(apply: () => void, kind: 'swap' | 'caption' | 'density' | 'gap', oldEdge: number = 0): void {
    const pane = this.layoutMode === 'modern' ? this.activeModernPane : undefined
    const height = pane === undefined ? this.shelfViewportHeight() : this.modernPagerHeight
    this.gridMotion.changeColumns(this.getUIContext(), {
      scroller: this.currentLibraryScroller(),
      itemCount: pane === undefined ? this.displayedComics.length : pane.projection?.comics.length ?? 0,
      windowHeight: this.layoutSafeArea.windowSizeVp.height,
      motion: this.coverLayout.layoutMotion,
      switchCards: kind === 'swap' || kind === 'caption',
      caption: (): ShelfCaption => this.shelfCaption(),
      previousDensity: kind === 'density' ? this.listDensity : undefined,
      listGroup: (): number => this.workGroup(this.viewMode),
      x: this.libraryViewportWidth() / 2, y: height / 2,
      gap: this.libraryGridColumnGap(),
      comicIdAt: (index: number): string | undefined => {
        const id = pane === undefined ? this.displayedComics[index]?.id :
          pane === this.activeModernPane && !this.paneLocked(pane) ? pane.projection?.comics[index]?.id : undefined
        return id === undefined ? undefined : this.detailCardId('layout', id, pane)
      },
    }, oldEdge, apply, kind === 'swap')
  }

  private setSourceFilter(source: LibrarySourceFilter): void {
    if (this.filterSource === source) {
      return
    }
    this.markFilterPreferencesMutation()
    this.filterSource = source
    this.refreshShelfChoice()
    this.saveFilterPreferences({ source })
    console.info(`[Library] step=filter_changed source=${source} readState=${this.filterReadState}`)
  }

  private setReadStateFilter(readState: LibraryReadStateFilter): void {
    if (this.filterReadState === readState) {
      return
    }
    this.markFilterPreferencesMutation()
    this.filterReadState = readState
    this.refreshShelfChoice()
    this.saveFilterPreferences({ readState })
    console.info(`[Library] step=filter_changed source=${this.filterSource} readState=${readState}`)
  }

  private async setCategoryFilter(category: LibraryCategoryFilter): Promise<void> {
    if (category === LIBRARY_UNCATEGORIZED_ID && !this.showLibraryUncategorized) return
    const request = ++this.categoryRequest
    const isPrivate = this.privateCategoryIds.has(category)
    if (this.privateShelf) {
      if (!isPrivate || !this.privacy.selectIndependentShelfCategory(category)) return
    } else if (isPrivate) {
      if (this.independentPrivateShelf) return
      const result = await this.privacy.openCategory(this.getUIContext().getHostContext() as common.UIAbilityContext, category,
        (): boolean => request === this.categoryRequest && this.active && this.rootNavigation.visible &&
          this.privateCategoryIds.has(category))
      if (request !== this.categoryRequest || result !== LibraryPrivacyAuthResult.SUCCESS) {
        const message = libraryPrivacyAuthMessage(result)
        if (request === this.categoryRequest && message.length > 0) this.showToast(message)
        return
      }
    }
    if (this.filterCategory === category) {
      if (!isPrivate) this.privacy.leaveCategory()
      return
    }
    this.markFilterPreferencesMutation()
    const prepareInBackground = this.layoutMode === 'simple' && !isPrivate
    let deferFacts = false
    if (prepareInBackground) {
      const preferenceRevision = this.filterPreferencesMutationRevision
      const library = this.libraryStore
      const reading = this.readerSessionStore
      const isCurrent = (): boolean => request === this.categoryRequest && this.layoutMode === 'simple' &&
        this.active && this.rootNavigation.visible && preferenceRevision === this.filterPreferencesMutationRevision &&
        library === this.libraryStore && reading === this.readerSessionStore && !this.privateCategoryIds.has(category)
      const smart = library.listSmartCategories().some((group: LibrarySmartCategory): boolean => group.id === category)
      const scope = smart ? 'all' : category
      const sort = this.effectiveSortForCategory(category, library.getCategoryDisplayStrategy(category))
      // Only ordering and filtering can require chapter statistics for the whole
      // category. Ordinary cards load their statistics as they enter the viewport.
      deferFacts = !smart && sort.sortBy !== 'latestChapter' && sort.sortBy !== 'unreadCount' && this.filterReadState === 'all'
      try {
        while (isCurrent()) {
          const libraryRevision = this.libraryRevision
          const readingRevision = this.readerProgressRevision
          const isFresh = (): boolean => isCurrent() && libraryRevision === this.libraryRevision &&
            readingRevision === this.readerProgressRevision
          await library.prepareShelfSummaries(scope, isFresh,
            (ids: ComicId[]): Promise<void> => isFresh() ? reading.prepareShelfPositions(ids, isFresh) : Promise.resolve())
          if (!isFresh()) continue
          const comics = library.listShelfSummaries(scope)
          await reading.prepareShelfPositions(comics.map((comic: Comic): ComicId => comic.id), isFresh)
          if (!isFresh()) continue
          if (!deferFacts) {
            const prepared = await reading.prepareShelfReadingFactsAsync(comics, isFresh)
            if (!isFresh()) continue
            if (!prepared) this.prepareShelfReadingFacts(comics)
          }
          break
        }
      } catch (_error) {
        if (isCurrent()) this.showToast(s('common_unavailable'))
        return
      }
      if (!isCurrent()) return
    }
    this.coverGridScrolling = false
    this.filterCategory = category
    if (!isPrivate) this.privacy.leaveCategory()
    if (prepareInBackground) this.setShelfFactsDeferred(deferFacts)
    hiTraceMeter.startTrace('KomaShelfCategoryPublish', request)
    try {
      this.refreshDisplayedSnapshotFromStore({ factsPrepared: prepareInBackground })
    } finally {
      hiTraceMeter.finishTrace('KomaShelfCategoryPublish', request)
    }
    if (this.viewMode !== 'list' && this.displayedComics.length > this.libraryGridColumnCount()) {
      this.pendingGridCategory = this.displayedComics
    }
    if (!isPrivate) this.saveFilterPreferences({ category })
    console.info(`[Library] step=filter_changed category=${category}`)
  }

  private setAvailabilityFilter(availability: LibraryAvailabilityFilter): void {
    if (this.filterAvailability === availability) {
      return
    }
    this.markFilterPreferencesMutation()
    this.filterAvailability = availability
    this.refreshShelfChoice()
    this.saveFilterPreferences({ availability })
    console.info(`[Library] step=filter_changed availability=${availability}`)
  }

  private setMetadataStatusFilter(metadataStatus: LibraryMetadataStatusFilter): void {
    if (this.filterMetadataStatus === metadataStatus) {
      return
    }
    this.markFilterPreferencesMutation()
    this.filterMetadataStatus = metadataStatus
    this.refreshShelfChoice()
    this.saveFilterPreferences({ metadataStatus })
    console.info(`[Library] step=filter_changed metadataStatus=${metadataStatus}`)
  }

  private hasActiveFilters(): boolean {
    return this.activeFilterCount() > 0
  }

  private resetFilters(): void {
    if (!this.hasActiveFilters()) {
      return
    }
    this.markFilterPreferencesMutation()
    this.filterSource = 'all'
    this.filterReadState = 'all'
    this.filterAvailability = 'all'
    this.filterMetadataStatus = 'all'
    this.refreshShelfChoice()
    this.saveFilterPreferences({ source: 'all', readState: 'all', availability: 'all', metadataStatus: 'all' })
    console.info('[Library] step=filters_reset')
  }

  private applyCategorySort(strategy?: LibraryCategoryDisplayStrategy): void {
    const isCategory = this.filterCategory !== 'all'
    this.followsDefaultSort = isCategory && (strategy === undefined || strategy.followsDefaultSort === true)
    const sort = this.effectiveSortForCategory(this.filterCategory, strategy)
    this.sortBy = sort.sortBy
    this.sortDirection = sort.sortDirection
  }

  private effectiveSortForCategory(category: LibraryCategoryFilter,
    strategy?: LibraryCategoryDisplayStrategy): LibrarySortSelection {
    if (category !== 'all' && strategy !== undefined && strategy.followsDefaultSort !== true) {
      return { sortBy: strategy.sortBy, sortDirection: librarySortDirection(strategy.sortBy, strategy.sortDirection) }
    }
    return effectiveLibraryDefaultSort(this.defaultSort, this.libraryStore)
  }

  private sourceLabel(): string {
    const runtimeLabel = this.runtimeSourceLabel()
    if (runtimeLabel !== undefined) {
      return runtimeLabel
    }
    const serverLabel = this.serverSourceLabel()
    if (serverLabel !== undefined) {
      return serverLabel
    }
    if (this.filterSource === 'local') {
      return s('library_source_local')
    }
    if (this.filterSource === 'private') {
      return s('library_source_private')
    }
    if (this.filterSource === 'komga') {
      return s('route_komga_title')
    }
    if (this.filterSource === 'suwayomi') return s('route_suwayomi_title')
    if (this.filterSource === 'kavita') {
      return s('route_kavita_title')
    }
    if (this.filterSource === 'opds') {
      return s('route_opds_title')
    }
    if (this.filterSource === 'webdav') {
      return s('route_webdav_title')
    }
    if (this.filterSource === 'source_package') {
      return s('library_source_package')
    }
    return s('library_source_all')
  }

  private serverSourceLabel(): string | undefined {
    const serverId = libraryServerIdFromSourceFilter(this.filterSource)
    if (serverId === undefined) {
      return undefined
    }
    const option = this.privateServerFilterOptions().find((item: LibraryServerSourceFilterOption): boolean => {
      return item.filter === this.filterSource
    })
    return option === undefined ? s('library_source_private_server') : option.title
  }

  private runtimeSourceLabel(): string | undefined {
    const sourceId = libraryRuntimeIdFromSourceFilter(this.filterSource)
    if (sourceId === undefined) {
      return undefined
    }
    const option = this.runtimeSourceFilterOptions().find((item: LibraryServerSourceFilterOption): boolean => {
      return item.filter === this.filterSource
    })
    return option === undefined ? s('library_source_package') : option.title
  }

  private readStateLabel(readState: LibraryReadStateFilter = this.filterReadState): string {
    if (readState === 'unread') {
      return s('library_read_state_unread')
    }
    if (readState === 'reading') {
      return s('library_read_state_reading')
    }
    if (readState === 'completed') {
      return s('library_read_state_completed')
    }
    return s('library_read_state_all')
  }

  private categoryLabel(categoryId: string = this.filterCategory): string {
    // Category names can change while this shelf stays mounted.
    void this.displayedRevision
    if (categoryId === LIBRARY_UNCATEGORIZED_ID) return s('library_category_uncategorized')
    if (categoryId === 'all') return s('common_all')
    const smart = this.libraryStore.listSmartCategories().find((category: LibrarySmartCategory): boolean =>
      category.id === categoryId)
    if (smart !== undefined) return smart.name
    const customCategory = this.libraryStore.listCustomCategories().find((category: CustomLibraryCategory): boolean => {
      return category.id === categoryId
    })
    if (customCategory !== undefined) {
      return customCategory.name
    }
    return s('common_all')
  }

  private availabilityLabel(): string {
    if (this.filterAvailability === 'downloaded') {
      return s('library_availability_downloaded')
    }
    if (this.filterAvailability === 'fully_downloaded') {
      return s('library_availability_fully_downloaded')
    }
    if (this.filterAvailability === 'partially_downloaded') {
      return s('library_availability_partially_downloaded')
    }
    if (this.filterAvailability === 'not_downloaded') {
      return s('library_availability_not_downloaded')
    }
    return s('library_availability_all')
  }

  private metadataStatusLabel(): string {
    if (this.filterMetadataStatus === 'ongoing') {
      return s('manga_status_ongoing')
    }
    if (this.filterMetadataStatus === 'completed') {
      return s('manga_status_completed')
    }
    if (this.filterMetadataStatus === 'hiatus') {
      return s('manga_status_hiatus')
    }
    if (this.filterMetadataStatus === 'cancelled') {
      return s('manga_status_cancelled')
    }
    if (this.filterMetadataStatus === 'unknown') {
      return s('manga_status_unknown')
    }
    return s('library_metadata_status_all')
  }

  private listRowSubtitle(comic: ComicCoverInfo): string {
    const chapters = this.listDetails(comic).chapterText
    if (this.showLibraryBadges && comic.categoryLabels !== undefined && comic.categoryLabels.length > 0) {
      return [chapters].concat(comic.categoryLabels).filter((label: string): boolean => label !== '').join(' · ')
    }
    return chapters
  }

  @Computed
  private get listDetailsCache(): Map<ComicId, LibraryListDetails> {
    void this.libraryRevision
    void this.readerProgressRevision
    void this.displayedRevision
    void this.shelfFactsRevision
    void this.languageState.effectiveLocale
    return new Map<ComicId, LibraryListDetails>()
  }

  private listDetails(card: ComicCoverInfo): LibraryListDetails {
    const cache = this.listDetailsCache
    const cached = cache.get(card.id)
    if (cached !== undefined) return cached
    const comic = this.libraryStore.getComicSummary(card.id)
    if (comic === undefined) return { authorText: '', status: '', readingText: '', pageText: '', unreadText: '', sourceName: '', chapterText: '' }
    if (this.layoutMode === 'simple') this.queueShelfReadingFacts([comic])
    const progress = this.displayedReadingProgress.get(comic.id) ??
      (this.layoutMode === 'modern' ? this.readerSessionStore.getProgress(comic.id) : undefined)
    const details = createLibraryListDetails(comic, progress,
      progress === undefined ? undefined : this.readerSessionStore.shelfResumeChapterTitle(comic, progress),
      this.readerSessionStore.unreadChapterCount(comic), this.readerSessionStore.hasStartedComic(comic),
      this.librarySourceSortName(comic), this.readerSessionStore.shelfChapterCount(comic))
    cache.set(comic.id, details)
    return details
  }

  private priorLibraryCardCache?: LibraryCardCache

  @Computed
  private get libraryCardCache(): LibraryCardCache {
    const revision = this.libraryRevision
    const locale = this.languageState.effectiveLocale
    const presentation = this.presentationByComicId
    const store = this.libraryStore
    const prior = this.priorLibraryCardCache
    if (prior !== undefined && prior.store === store && prior.locale === locale && prior.presentation === presentation) {
      if (prior.revision === revision) return prior
      const link = this.libraryPageUpdates.mihonLink
      if (link?.revision === revision && prior.revision + 1 === revision) {
        // The committed link changes two work identities. Preserve the other
        // mounted cards so a covered shelf doesn't rebind all their images.
        link.comicIds.forEach((id: ComicId): void => { prior.cards.delete(id) })
        prior.revision = revision
        return prior
      }
    }
    // The #361 display preference belongs to the badge views. Changing it
    // must leave the cached cards, title and cover bindings intact.
    const categoryNames = new Map<string, string>()
    store.listCustomCategories().forEach((category: CustomLibraryCategory): void => {
      categoryNames.set(category.id, category.name)
    })
    const next: LibraryCardCache = { cards: new Map<ComicId, LibraryCachedCard>(), categoryNames,
      store, revision, locale, presentation }
    this.priorLibraryCardCache = next
    return next
  }

  private cardForComic(fallback: Comic): ComicCoverInfo {
    // A retained row can be drawn before the shelf reprojects. Resolve its
    // current record first so a redraw cannot cache old metadata for its ID.
    void this.libraryRevision
    const comic = this.libraryStore.getComicSummary(fallback.id) ?? fallback
    void this.libraryPageUpdates.workCoverRevision(comic.id, comic.sourceKind)
    const cache = this.libraryCardCache
    const existing = cache.cards.get(comic.id)
    if (existing?.comic === comic) return existing.card
    const labels: string[] = []
    if (cache.categoryNames.size > 0) {
      normalizeCategoryIds(comic.categoryIds).forEach((id: string): void => {
        const name = cache.categoryNames.get(id)
        if (name !== undefined) labels.push(name)
      })
    }
    const row = createLibraryComicCard(comic, this.presentationByComicId.get(comic.id), labels)
    cache.cards.set(comic.id, { comic, card: row })
    return row
  }

  private gridCardForComic(comic: Comic): ComicCoverInfo {
    // Virtual grid cells project the current record when the UI actually needs
    // it. A retained cell after a shelf edit still resolves by comic ID.
    return this.cardForComic(comic)
  }

  private simpleWorkId(index: number): ComicId | undefined {
    if (!this.gridRows.isPublished(index) || this.lockedCategoryWorks()) return undefined
    const id = this.gridRows.comics[index]?.id
    return this.displayedComics[index]?.id === id ? id : undefined
  }

  private publishedGridComicId(slot: RepeatItem<Comic>, pane?: LibraryCategoryPane): ComicId | undefined {
    // Gestures can outlive an item moving through the reuse pool. Require a
    // current row in the active category, including after a filter or reorder.
    if (pane === undefined) return this.simpleWorkId(slot.index) === slot.item.id ? slot.item.id : undefined
    if (pane !== this.activeModernPane || this.paneLocked(pane)) return undefined
    return pane.projection?.comics[slot.index]?.id === slot.item.id ? slot.item.id : undefined
  }

  @Monitor('displayedRevision', 'viewMode')
  private updateGridRows(): void {
    const generation = ++this.gridUpdateGeneration
    const comics = this.displayedComics
    const publishInBatches = this.pendingGridCategory === comics
    this.pendingGridCategory = undefined
    if (this.viewMode === 'list') return
    if (!publishInBatches) {
      this.gridRows.update(comics)
      return
    }

    // Each pass attaches only the next row of the new category. Earlier slots
    // keep their content and keys, including when the rest is attached.
    const columns = this.libraryGridColumnCount()
    const ui = this.getUIContext()
    this.gridRows.startCategory(comics, columns)
    const isCurrent = (): boolean => this.gridUpdateGeneration === generation && this.displayedComics === comics
    const addSecondRow = (): void => {
      if (!isCurrent()) return
      if (comics.length <= columns * 2) {
        this.gridRows.update(comics)
        return
      }
      this.gridRows.update(comics.slice(0, columns * 2))
      ui.postFrameCallback(new LibraryGridFrame((): void => {
        if (isCurrent()) this.gridRows.update(comics)
      }))
    }
    // A callback posted from a tap can run before that tap's first layout.
    // Queue the next row from that frame so the first row can paint alone.
    ui.postFrameCallback(new LibraryGridFrame((): void => {
      if (isCurrent()) ui.postFrameCallback(new LibraryGridFrame(addSecondRow))
    }))
  }

  private unreadForCover(comicId: ComicId, pane?: LibraryCategoryPane): number | undefined {
    void this.readerProgressRevision
    void pane?.factsRevision
    if (this.viewMode === 'list') void this.shelfFactsRevision
    else this.observeGridReadingFacts(comicId)
    const comic = this.libraryStore.getComicSummary(comicId)
    if (comic !== undefined && (pane === undefined || pane.current)) {
      this.queueShelfReadingFacts([comic])
    }
    return comic === undefined ? undefined : this.readerSessionStore.unreadChapterCount(comic)
  }

  private observeGridReadingFacts(comicId: ComicId): void {
    let facts = this.gridReadingFacts.get(comicId)
    if (facts === undefined) {
      facts = new LibraryGridReadingFacts()
      this.gridReadingFacts.set(comicId, facts)
    }
    void facts.revision
  }

  private chapterCountForCover(comicId: ComicId, pane?: LibraryCategoryPane): string {
    if (!this.showLibraryChapterCount) return ''
    void this.libraryRevision
    void this.readerProgressRevision
    void pane?.factsRevision
    this.observeGridReadingFacts(comicId)
    const comic = this.libraryStore.getComicSummary(comicId)
    // Use the same prepared catalog as the unread badge when it is available.
    // A known summary can still be shown while the local catalog is incomplete.
    return comic === undefined ? '' :
      formatLibraryChapterCount(this.readerSessionStore.shelfChapterCount(comic) ?? comic.chapterCount)
  }

  private libraryViewportWidth(): number {
    const width = this.layoutSafeArea.windowWidthVp > 0 ? this.layoutSafeArea.windowWidthVp : this.containerWidth
    return this.layoutSafeArea.gridWidth(width, this.libraryHorizontalInset(), this.tabClearance)
  }

  private libraryGridColumnCount(): number {
    const measured = this.libraryViewportWidth() > 0
      ? this.libraryViewportWidth()
      : gridFallbackContainerWidth()
    return libraryCoverGridColumnCount(measured, this.gridSpacing,
      this.gridAdjustment.width(this.coverLayout.gridColumnWidth))
  }

  private libraryGridCoverDecodeEdge(): number {
    const columns = this.libraryGridColumnCount()
    const gap = this.libraryGridColumnGap()
    const available = this.libraryViewportWidth() - 2 * this.libraryHorizontalInset() - (columns - 1) * gap
    return coverDecodeEdgeForDisplay(this.getUIContext(), available / columns / COMIC_COVER_ASPECT_RATIO)
  }

  private updateGridPinch(event: GestureEvent, pane?: LibraryCategoryPane): void {
    const ui = this.getUIContext()
    const x = event.pinchCenterX
    const scroller = pane?.scroller ?? this.libraryScroller
    const y = event.pinchCenterY - this.gridMotion.leading(scroller)
    this.gridAdjustment.updatePinch(event.scale, ui, (apply: () => void, previous: number, next: number): void => {
      if (this.viewMode === 'list' || (pane !== undefined &&
        (!pane.attached || pane !== this.activeModernPane || this.paneLocked(pane)))) {
        apply()
        return
      }
      this.gridMotion.changeColumns(ui, {
        scroller,
        previousColumns: previous,
        nextColumns: next,
        caption: (): ShelfCaption => this.shelfCaption(),
        windowHeight: pane === undefined ? this.containerHeight : this.modernPagerHeight,
        itemCount: pane === undefined ? this.displayedComics.length : pane.projection?.comics.length ?? 0,
        motion: this.coverLayout.layoutMotion,
        listGroup: (): number => 0,
        x, y,
        gap: this.libraryGridColumnGap(),
        comicIdAt: (index: number): string | undefined => {
          const id = pane === undefined ? this.simpleWorkId(index) : pane.projection?.comics[index]?.id
          return id === undefined ? undefined : this.detailCardId('layout', id, pane)
        },
      }, this.libraryGridCoverDecodeEdge(), apply)
    })
  }

  private gridCellDecodeEdge(slot: RepeatItem<Comic>): number {
    return this.gridMotion.heldEdge(slot.index) || this.libraryGridCoverDecodeEdge()
  }

  private libraryGridColumnGap(): number {
    return libraryCoverGridGap(this.gridSpacing)
  }

  private libraryHorizontalInset(): number {
    return this.libraryGridColumnGap()
  }

  // The body commits its target layout immediately to measure the covers.
  // Follow the header's own transition so the Swiper can interpolate both
  // gutters, including the neighbour preview in a compact grid.
  @Computed
  private get modernCarouselInsets(): ContentSidePadding {
    const inset = this.modernHeader.viewMode === 'list' ? ThemeConstants.SPACE_MD : this.libraryHorizontalInset()
    return this.layoutSafeArea.sidePadding(inset, undefined, true, this.tabClearance)
  }

  private libraryGridRowGap(): number {
    if (this.gridSpacing === 'compact') {
      return ThemeConstants.SPACE_LG
    }
    if (this.gridSpacing === 'comfortable') {
      return ThemeConstants.SPACE_XXL
    }
    return ThemeConstants.SPACE_LG
  }

  private libraryGridRowIndexes(comics: ComicCoverInfo[]): number[] {
    const rows: number[] = []
    const columnCount = this.libraryGridColumnCount()
    const rowCount = Math.ceil(comics.length / columnCount)
    for (let index = 0; index < rowCount; index += 1) {
      rows.push(index)
    }
    return rows
  }

  private libraryGridRowComics(comics: ComicCoverInfo[], rowIndex: number): ComicCoverInfo[] {
    const columnCount = this.libraryGridColumnCount()
    const start = rowIndex * columnCount
    return comics.slice(start, start + columnCount)
  }

  private libraryGridMissingCells(rowComics: ComicCoverInfo[]): number[] {
    const cells: number[] = []
    const missing = Math.max(0, this.libraryGridColumnCount() - rowComics.length)
    for (let index = 0; index < missing; index += 1) {
      cells.push(index)
    }
    return cells
  }

 private libraryListSpace(): number {
    if (this.listDensity === 'compact') {
      return ThemeConstants.SPACE_XS
    }
    if (this.listDensity === 'comfortable') {
      return ThemeConstants.SPACE_SM
    }
    return ThemeConstants.SPACE_XS
  }

  // Repeat retains the live ID. Reading it should not re-project a book
  // and subscribe the animation to metadata changes for each moving part.
  private rowLayoutId(row: RepeatItem<Comic>, pane?: LibraryCategoryPane): string {
    return this.detailCardId('layout', row.item.id, pane)
  }

  private rowDensity(pane: LibraryCategoryPane | undefined, row: RepeatItem<Comic>): string {
    return this.gridMotion.density(pane?.scroller ?? this.libraryScroller, row.index, this.listDensity)
  }

  private libraryListCoverWidth(density: string = this.listDensity): number {
    if (density === 'compact') {
      return 64
    }
    if (density === 'comfortable') {
      return 96
    }
    return 80
  }

  private libraryListCoverHeight(density: string = this.listDensity): number {
    if (density === 'compact') {
      return 88
    }
    if (density === 'comfortable') {
      return 136
    }
    return 112
  }

  private privateServerFilterOptions(): LibraryServerSourceFilterOption[] {
    if (this.host) return this.host.sourceChoices
    const seenFilters: string[] = []
    const options: LibraryServerSourceFilterOption[] = []
    this.libraryStore.listSourceFacets().forEach((facet) => {
      if ((facet.sourceRuntimeId !== undefined && facet.sourceRuntimeId.trim().length > 0) ||
        facet.remoteServerId === undefined) {
        return
      }
      const isPrivateServer = facet.sourceKind === ComicSourceKind.PRIVATE_LIBRARY ||
        facet.sourceKind === ComicSourceKind.KOMGA_REMOTE ||
        facet.sourceKind === ComicSourceKind.KAVITA_REMOTE ||
        facet.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE ||
        facet.sourceKind === ComicSourceKind.OPDS_REMOTE ||
        facet.sourceKind === ComicSourceKind.WEBDAV_REMOTE
      if (!isPrivateServer) return
      const serverId = facet.remoteServerId.trim()
      if (serverId.length === 0) {
        return
      }
      const filter = libraryServerSourceFilter(serverId)
      if (seenFilters.includes(filter)) {
        return
      }
      seenFilters.push(filter)
      options.push({
        filter,
        title: this.privateServerFilterTitleForKind(facet.sourceKind),
      })
    })
    return options
  }

  private runtimeSourceFilterOptions(): LibraryServerSourceFilterOption[] {
    const seenFilters = new Set<string>()
    const options: LibraryServerSourceFilterOption[] = []
    this.libraryStore.listSourceFacets().forEach((facet) => {
      if (facet.sourceKind !== ComicSourceKind.PRIVATE_LIBRARY || facet.sourceRuntimeId === undefined) {
        return
      }
      const sourceId = facet.sourceRuntimeId.trim()
      if (sourceId.length === 0) {
        return
      }
      const filter = libraryRuntimeSourceFilter(sourceId)
      if (seenFilters.has(filter)) {
        return
      }
      seenFilters.add(filter)
      const entry = this.sourceRegistry.lookup(sourceId).entry
      options.push({
        filter,
        title: sourceDisplayName(sourceId, entry?.enabled ? entry.manifestName : s('library_source_package')),
      })
    })
    return options
  }

  private privateServerFilterTitle(comic: Comic): string {
    return this.privateServerFilterTitleForKind(comic.sourceKind)
  }

  private privateServerFilterTitleForKind(sourceKind: ComicSourceKind): string {
    if (sourceKind === ComicSourceKind.KOMGA_REMOTE) {
      return s('library_source_server').replace('%s', s('route_komga_title'))
    }
    if (sourceKind === ComicSourceKind.SUWAYOMI_REMOTE) {
      return s('library_source_server').replace('%s', s('route_suwayomi_title'))
    }
    if (sourceKind === ComicSourceKind.KAVITA_REMOTE) {
      return s('library_source_server').replace('%s', s('route_kavita_title'))
    }
    if (sourceKind === ComicSourceKind.OPDS_REMOTE) {
      return s('library_source_server').replace('%s', s('route_opds_title'))
    }
    if (sourceKind === ComicSourceKind.WEBDAV_REMOTE) {
      return s('library_source_server').replace('%s', s('route_webdav_title'))
    }
    return s('library_source_private_server')
  }

  private librarySourceSortName(comic: Comic): string {
    if (this.host) return comic.sourceMetadata?.sourceName ?? ''
    if (comic.sourceRuntimeId) {
      return sourceDisplayName(comic.sourceRuntimeId, comic.sourceMetadata?.sourceName ?? comic.sourceRuntimeId)
    }
    if (comic.sourceKind === ComicSourceKind.PRIVATE_LIBRARY) return s('library_source_private')
    if (this.isPrivateLibraryComic(comic)) return this.privateServerFilterTitle(comic)
    return s('library_source_local')
  }

  // Keep the scroll surface subscribed to emptiness, separate from the
  // category contents that update the virtual rows inside it.
  @Computed
  private get hasLibraryContent(): boolean {
    return this.displayedRevision >= 0 && this.libraryStore.hasComics()
  }

  @Computed
  private get hasVisibleLibraryContent(): boolean {
    return this.displayedRevision >= 0 && this.displayedComics.length > 0
  }

  private canRemoveComic(comicId: ComicId): boolean {
    // A category change doesn't change which actions a comic supports.
    void this.libraryRevision
    if (this.host) return this.host.sourceIds.has(comicId)
    return isRemovableLocalComic(this.libraryStore.getComicSummary(comicId))
  }

  private canSelectComic(comicId: ComicId): boolean {
    const comic = this.libraryStore.getComicSummary(comicId)
    return this.displayedRevision >= 0 && comic !== undefined &&
      showLibraryComic(comic, this.privateCategoryIds, this.visiblePrivacyCategoryId)
  }

  private removeMissingSelectedComics(): void {
    // A successful assignment may hide an edited book from the current tab.
    // Keep the title count and picker on the same batch until it closes.
    if (this.host && (this.categoryEditorShown || this.returningToCategories)) return
    if (this.selectedIds.size === 0) {
      return
    }
    const availableIds = new Set<ComicId>(this.displayedComics.map((comic: Comic): ComicId => comic.id))
    const nextSelectedIds = new Set<ComicId>()
    this.selectedIds.forEach((comicId: ComicId) => {
      if (availableIds.has(comicId)) {
        nextSelectedIds.add(comicId)
      }
    })
    if (nextSelectedIds.size !== this.selectedIds.size) this.selectedIds = nextSelectedIds
  }

  private showSelection(selected?: Set<ComicId>): void {
    const enabled = selected !== undefined
    const animate = this.selectionMode !== enabled && this.active && this.rootNavigation.visible &&
      this.privacy.presenting && (!this.privateShelf || this.privacy.independentShelfVisible)
    // Publish native navigation and input mode before opening the transaction.
    // HDS otherwise animates a fresh overflow button from its default blue.
    this.selectionMode = enabled
    this.selectionControls.show(enabled, this.selectedIds, animate ? this.getUIContext() : undefined)
    if (selected || this.selectedIds.size > 0) this.selectedIds = selected ?? new Set<ComicId>()
  }

  private beginSelectionMode(): void {
    this.comicActionMenuKey = ''
    this.closeTitleMenu()
    this.showSelection(new Set<ComicId>())
  }

  private enterSelectionMode(comicId: ComicId, fromLongPress: boolean = false): void {
    if (this.host?.progress) return
    if (!this.canSelectComic(comicId)) {
      return
    }
    const enteringByLongPress = fromLongPress && !this.selectionMode
    this.showSelection(new Set<ComicId>([comicId]))
    this.comicActionMenuKey = ''
    this.closeTitleMenu()
    this.suppressOpenComicId = comicId
    if (enteringByLongPress) playLongPressHaptic()
  }

  private exitSelectionMode(): void {
    this.returningToCategories = false
    this.submittedCategoryStore = undefined
    this.host?.cancelBatch()
    this.suppressOpenComicId = ''
    this.closeTitleMenu()
    this.comicActionMenuKey = ''
    // Leaving the tab also closes its menus outside selection mode. In that
    // case preserve the empty selection so every grid cell stays clean.
    if (this.selectionMode || this.selectedIds.size > 0) this.showSelection()
  }

  private isComicSelected(comicId: ComicId): boolean {
    return this.selectedIds.has(comicId)
  }

  private handleComicClick(comicId: ComicId): void {
    if (this.suppressOpenComicId === comicId) {
      this.suppressOpenComicId = ''
      return
    }
    if (this.selectionMode) {
      this.toggleSelection(comicId)
    } else {
      const viewMode: LibraryViewMode = this.viewMode
      const filterRevision: number = this.filterPreferencesMutationRevision
      const displayedRevision: number = this.displayedRevision
      const sourceId = this.detailCardId(viewMode === 'list' ? 'list' : 'grid', comicId)
      MangaDetailTransitionCoordinator.open(this.getUIContext(), sourceId, (): void => {
        this.openComicDetailFromLibrary(comicId)
      }, this.detailTransitionSurfaceId(), `${sourceId}-cover`, this.detailTransitionCoverSource(comicId),
        (): boolean => this.active && this.rootNavigation.visible && !this.selectionMode &&
          this.viewMode === viewMode && this.filterPreferencesMutationRevision === filterRevision &&
          this.displayedRevision === displayedRevision &&
          UIUtils.getTarget(this.displayedComics).some((comic: Comic): boolean => comic.id === comicId),
        (replacementId?: string): MangaDetailReturnLayout =>
          this.prepareDetailReturnLayout(comicId, viewMode, displayedRevision, replacementId),
        viewMode === 'list' ? { radius: ThemeConstants.LIST_ROW_RADIUS, background: ThemeConstants.CARD } : undefined,
        (): void => { this.libraryStore.warmComicChapterSummaries(comicId) })
    }
  }

  private prepareDetailReturnLayout(comicId: ComicId, viewMode: LibraryViewMode, openedRevision: number,
    replacementId?: string): MangaDetailReturnLayout {
    if (replacementId !== undefined && (!this.active || this.viewMode !== viewMode || this.selectionMode)) {
      return MangaDetailReturnLayout.SOURCE_NOT_VISIBLE
    }
    const before = this.displayedComics
    // Grid controls are the group's header. In list mode the safe-area spacer,
    // optional continue-reading card and controls precede the group.
    const groupIndex = this.workGroup(viewMode)
    if (this.active && (this.displayedLibraryStore !== this.libraryStore ||
      this.displayedLibraryRevision !== this.libraryRevision || this.displayedSessionStore !== this.readerSessionStore ||
      this.displayedProgressRevision !== this.readerProgressRevision)) {
      this.syncDisplayedSnapshot(this.layoutMode === 'modern')
    }
    if (replacementId === undefined && this.displayedRevision === openedRevision) return MangaDetailReturnLayout.UNCHANGED
    let destinationId = replacementId ?? comicId
    let destinationIndex = this.displayedComics.findIndex((comic: Comic): boolean => comic.id === destinationId)
    if (destinationIndex < 0 && replacementId === undefined && comicId.startsWith('mihon:') && this.viewMode === viewMode) {
      // Opening an imported placeholder can commit its online replacement
      // while the shelf is covered. Only use that saved link as a successor.
      const linkedId = this.libraryStore.getMihonImportWork(comicId)?.targetComicId
      if (linkedId !== undefined) {
        destinationId = linkedId
        destinationIndex = this.displayedComics.findIndex((comic: Comic): boolean => comic.id === destinationId)
      }
    }
    if (destinationIndex < 0) return MangaDetailReturnLayout.SOURCE_NOT_VISIBLE
    if ((replacementId !== undefined || before !== this.displayedComics) && this.viewMode === viewMode) {
      const sourceIndex = before.findIndex((comic: Comic): boolean => comic.id === comicId)
      // The covered shelf still has the old layout. Its native scroller can tell
      // whether the new slot is in the current viewport without changing the offset.
      if (sourceIndex >= 0 && sourceIndex !== destinationIndex) {
        try {
          const source = this.currentLibraryScroller().getItemRectInGroup(groupIndex, sourceIndex)
          const destination = this.currentLibraryScroller().getItemRectInGroup(groupIndex, destinationIndex)
          if (source.height > 0 && destination.height <= 0) return MangaDetailReturnLayout.SOURCE_NOT_VISIBLE
        } catch (_error) {
          // If the list is rebuilding, measure its actual destination after layout.
        }
      }
    }
    if (replacementId !== undefined || destinationId !== comicId) {
      const layout = viewMode === 'list' ? 'list' : 'grid'
      const from = replacementId === undefined ? this.detailCardId(layout, comicId) : ''
      const to = this.detailCardId(layout, destinationId)
      if (this.detailTransition.sourceComponentId !== to &&
        !this.detailTransition.retargetSourceCardForReturn(from, to)) return MangaDetailReturnLayout.SOURCE_NOT_VISIBLE
    }
    return MangaDetailReturnLayout.CHANGED
  }

  private detailTransitionCoverSource(comicId: string): MangaDetailTransitionCoverSource {
    const comic = this.libraryStore.getComicSummary(comicId)
    return comic === undefined ? new MangaDetailTransitionCoverSource() : comicTransitionCoverSource(comic,
      this.viewMode === 'list' ? coverDecodeEdgeForDisplay(this.getUIContext(), this.libraryListCoverHeight()) : this.libraryGridCoverDecodeEdge())
  }

  private detailCardId(mode: string, comicId: string, pane?: LibraryCategoryPane): string {
    const category = pane?.id ?? (this.layoutMode === 'modern' ? this.activeModernPane?.id : undefined)
    const presentation = category === undefined ? mode : mode + ':' + category
    return MangaDetailTransitionCoordinator.sourceId(this.detailTransitionScope, presentation, comicId)
  }

  private detailTransitionSurfaceId(): string {
    // The modern shelf rail and native blur are siblings of the scrolling feed.
    // Capture and animate their shared surface so the return never reveals a body-only image.
    return this.layoutMode === 'modern' ? this.modernSurfaceId : this.detailTransitionScope
  }

  private openComicDetailFromLibrary(comicId: ComicId): void {
    if (this.libraryStore.getComicSummary(comicId) === undefined) {
      this.showToast(s('common_unavailable'))
      return
    }
    this.onOpenMangaDetail(comicId, this.readingScope())
  }

  private handleComicTouch(comicId: ComicId, event: TouchEvent): void {
    if (!this.canSelectComic(comicId)) {
      return
    }
    if (event.type === TouchType.Down) {
      this.suppressOpenComicId = ''
    }
  }

  private toggleSelection(comicId: ComicId): void {
    this.setComicSelected(comicId, !this.isComicSelected(comicId))
  }

  private setComicSelected(comicId: ComicId, selected: boolean): void {
    if (this.host?.progress) return
    if (!this.selectionMode || !this.canSelectComic(comicId) || this.isComicSelected(comicId) === selected) {
      return
    }
    const nextSelectedIds = new Set<ComicId>(this.selectedIds)
    if (selected) {
      nextSelectedIds.add(comicId)
    } else {
      nextSelectedIds.delete(comicId)
    }
    this.selectedIds = nextSelectedIds
  }

  private selectAllVisibleComics(): void {
    if (this.host?.progress) return
    const nextSelectedIds = new Set<ComicId>()
    this.displayedComics.forEach((comic: Comic) => {
      if (this.canSelectComic(comic.id)) {
        nextSelectedIds.add(comic.id)
      }
    })
    this.selectedIds = nextSelectedIds
  }

  private selectedCount(): number {
    return this.selectedIds.size
  }

  private selectedRemovableCount(): number {
    return this.selectedRemovableIds().length
  }

  private selectedRemovableIds(): ComicId[] {
    return this.displayedRevision < 0 ? [] : Array.from(this.selectedIds).filter((comicId: ComicId): boolean =>
      isRemovableShelfComic(this.libraryStore.getComicSummary(comicId)))
  }

  private async verifyShelfRemoval(ids: ComicId[]): Promise<boolean> {
    if (ids.every((id: ComicId): boolean => showLibraryComic(this.libraryStore.getComicSummary(id), this.privateCategoryIds))) return true
    const result = await this.privacy.verify(this.getUIContext().getHostContext() as common.UIAbilityContext)
    const message = libraryPrivacyAuthMessage(result)
    if (message.length > 0) this.showToast(message)
    return result === LibraryPrivacyAuthResult.SUCCESS && this.active && this.rootNavigation.visible &&
      ids.every((id: ComicId): boolean => this.canSelectComic(id))
  }

  private async removeSelectedComics(): Promise<void> {
    const comicIds = this.selectedRemovableIds()
    if (comicIds.length === 0 || this.shelfRemovalRunning) {
      return
    }
    this.shelfRemovalRunning = true
    try {
      if (!await this.verifyShelfRemoval(comicIds)) return
      console.info(`[Library] step=batch_remove count=${comicIds.length}`)
      await this.onRemoveComicsRequested(comicIds)
      this.exitSelectionMode()
    } catch (error) {
      if ((error as Error).message !== 'shelf_batch_cancelled') this.showToast(s('common_remove_from_library_failed'))
    } finally {
      this.shelfRemovalRunning = false
    }
  }

  private async removeConfirmedComic(id: ComicId): Promise<void> {
    if (this.shelfRemovalRunning) return
    this.shelfRemovalRunning = true
    try {
      if (await this.verifyShelfRemoval([id])) await this.onRemoveComicRequested(id)
    } catch (_error) {
      this.showToast(s('common_remove_from_library_failed'))
    } finally {
      this.shelfRemovalRunning = false
    }
  }

  @Monitor('categoryEditorShown')
  private categoryEditorVisibilityChanged(): void {
    if (!this.host || this.categoryEditorShown || this.returningToCategories || !this.selectionMode) return
    this.removeMissingSelectedComics()
    if (!this.selectedIds.size) this.exitSelectionMode()
  }

  private closeMissingCategoryTargets(): void {
    // Leaving a category is safe. A book leaving the library or a change
    // of account must never turn a pending save into a smaller batch.
    this.categoryEditorShown = false
    this.exitSelectionMode()
    this.showToast(s('suwayomi_change_failed'))
  }

  private openCategoryEditor(returning: boolean = false): void {
    if (!returning) {
      this.categoryDraft = new CategoryPickerDraft()
      this.submittedCategoryStore = undefined
    }
    const ids = returning ? this.categoryEditComicIds : Array.from(this.selectedIds)
    const comics = ids.map((id: ComicId): Comic | undefined => this.libraryStore.getComicSummary(id))
      .filter((comic: Comic | undefined): boolean => comic !== undefined) as Comic[]
    if (this.host && comics.length !== ids.length) {
      this.closeMissingCategoryTargets()
      return
    }
    if (comics.length === 0) return
    if (returning) {
      this.selectedIds = new Set<ComicId>(ids)
      this.confirmCategoryRead(comics)
    }
    this.categoryEditComicIds = comics.map((comic: Comic): ComicId => comic.id)
    this.categoryChoices = libraryCategoryChoices(this.libraryStore.listCustomCategories(), comics)
    this.categoryEditorShown = true
  }

  private confirmCategoryRead(comics: Comic[]): void {
    // A hosted shelf replaces its store only after a complete read. Its
    // display revision also advances for partial writes on a failed read.
    if (!this.submittedCategoryStore || this.submittedCategoryStore === this.libraryStore ||
      comics.length !== this.categoryEditComicIds.length) return
    this.categoryDraft.membershipsConfirmed(comics)
    this.submittedCategoryStore = undefined
  }

  private async saveCategoryEditor(added: string[], removed: string[]): Promise<void> {
    if (this.savingCategories) return
    const selected = this.categoryEditComicIds
    if (removed.some((id: string): boolean => this.privateCategoryIds.has(id))) {
      const result = await this.privacy.verify(this.getUIContext().getHostContext() as common.UIAbilityContext)
      const message = libraryPrivacyAuthMessage(result)
      if (message.length > 0) this.showToast(message)
      if (result !== LibraryPrivacyAuthResult.SUCCESS || !this.categoryEditorShown || selected !== this.categoryEditComicIds) return
    }
    try {
      if (this.host) {
        this.savingCategories = true
        this.submittedCategoryStore = this.libraryStore
        await this.host.editCategories(selected, added, removed, this.categoryDraft)
        this.submittedCategoryStore = undefined
      }
      else this.onEditCategoriesRequested(selected, added, removed)
      this.categoryEditorShown = false
      this.exitSelectionMode()
    } catch (error) {
      if (this.host && (!this.categoryEditorShown || selected !== this.categoryEditComicIds)) return
      const reason = (error as Error).message
      if (reason === 'shelf_batch_cancelled') return
      const rejected = selected.length === 1 && reason === 'category_not_saved'
      this.showToast(s(this.host && !rejected ? 'suwayomi_category_unconfirmed' : 'library_category_save_failed'))
    } finally {
      this.savingCategories = false
    }
  }

  @Builder
  private CategoryEditor() {
    LibraryCategoryPicker({
      title: s(this.host ? 'suwayomi_membership' : 'library_action_categories'),
      confirmLabel: s('common_save'),
      choices: this.categoryChoices, saving: this.savingCategories,
      draft: this.host ? this.categoryDraft : undefined,
      managementLabel: this.host ? s('suwayomi_categories') : '',
      onConfirm: (added: string[], removed: string[]): void => { void this.saveCategoryEditor(added, removed) },
      onClose: (): void => { this.categoryEditorShown = false },
      onManageCategories: (): void => {
        this.returningToCategories = !!this.host
        this.categoryEditorShown = false
        this.onOpenCategoriesRequested()
      },
    })
  }

  private showToast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast(komaToastOptions({ message: message }))
    } catch (error) {
      void error
    }
  }

  private markSelectedReadState(isRead: boolean): void {
    const comicIds = Array.from(this.selectedIds)
    if (comicIds.length === 0) {
      return
    }
    if (this.host) {
      if (this.host.progress) return
      const batch = new ServerReadBatch(comicIds.length)
      void this.host.markRead(comicIds, isRead, batch).then((count: number): void => {
        if (!count) {
          this.showToast(s('library_batch_read_state_no_chapters'))
          return
        }
        this.showToast(s(isRead ? 'library_batch_marked_read' : 'library_batch_marked_unread'))
        this.exitSelectionMode()
      }).catch((error: Error): void => {
        if (error.message === 'shelf_batch_cancelled') return
        this.showToast(batch.failure())
      })
      return
    }
    const mutations: ChapterReadMutation[] = []
    for (const comicId of comicIds) {
      for (const chapterId of this.libraryStore.listComicChapterIds(comicId)) {
        mutations.push({ comicId, chapterId, isRead })
      }
    }
    if (mutations.length === 0) {
      this.showToast(s('library_batch_read_state_no_chapters'))
      return
    }
    const result = this.readerSessionStore.commitChapterReadStates(mutations)
    if (!result.committed) {
      this.showToast(s('reader_progress_save_failed'))
      return
    }
    const changedCount = result.changedCount
    if (changedCount > 0) {
      this.onReadingStateChanged(Array.from(new Set(mutations.map((row: ChapterReadMutation): string => row.comicId))))
      console.info(`[Library] step=batch_read_state isRead=${isRead} comics=${comicIds.length} chapters=${changedCount}`)
      this.showToast(isRead ? s('library_batch_marked_read') : s('library_batch_marked_unread'))
      this.exitSelectionMode()
    }
  }

  private showBatchRemoveConfirmation(): void {
    const count = this.selectedRemovableCount()
    if (count === 0) {
      return
    }
    this.getUIContext().showAlertDialog(komaAlertOptions({
      title: s(this.host ? 'suwayomi_remove_library' : 'library_batch_remove_title'),
      message: s(this.host ? 'suwayomi_remove_works' : 'library_batch_remove_message').replace('%s', `${count}`),
      autoCancel: true,
      primaryButton: {
        value: s('common_cancel'),
        action: () => {},
      },
      secondaryButton: {
        value: s('common_remove'),
        fontColor: ThemeConstants.DANGER,
        action: () => {
          void this.removeSelectedComics()
        },
      },
    }))
  }

  private batchDownloadMessage(plan: LibraryBatchDownloadPlan): string {
    const lines: string[] = [
      s('library_download_current_directory').replace('%s', `${plan.comicCount}`)
        .replace('%s', `${plan.matchedChapterCount}`).replace('%s', `${plan.targets.length}`),
    ]
    if (plan.downloadedCount > 0 || plan.existingCount > 0) {
      lines.push(s('library_download_preserved_counts').replace('%s', `${plan.downloadedCount}`)
        .replace('%s', `${plan.existingCount}`))
    }
    if (plan.unavailableComicCount > 0) {
      lines.push(s('library_download_unavailable_comics').replace('%s', `${plan.unavailableComicCount}`))
    }
    return lines.join('\n\n')
  }

  private canDownloadSelection(): boolean {
    if (this.batchDownloadBusy || !this.selectedIds.size) return false
    const host = this.host
    return !host || (!host.progress && Array.from(this.selectedIds).some((id: string): boolean => host.canDownload(id)))
  }

  // Keep the title actions. The four floating shortcuts use the same handlers
  // and the same destination icons as chapter selection, with a work-level
  // category editor in the first slot instead of a phone download.
  @Computed
  private get hostedSelectionActions(): KomaSelectionToolbarAction[] {
    const enabled = this.selectedIds.size > 0 && !this.batchDownloadBusy && !this.hostedProgress
    return [{ id: 'hosted-shelf-selection-categories', icon: $r('sys.symbol.folder'),
      label: s('library_action_categories'), accessibilityText: s('library_action_categories'), enabled,
      onClick: (): void => { this.openCategoryEditor() },
    }, { id: HOSTED_DOWNLOAD_BUTTON, icon: ThemeConstants.SERVER_DOWNLOAD_ICON,
      label: s('suwayomi_to_server_short'), accessibilityText: s('suwayomi_server_download'),
      enabled: this.canDownloadSelection(),
      onClick: (): void => {
        this.titleMenu.open(this.getUIContext(), HOSTED_DOWNLOAD_BUTTON, () => [{
          id: 'download-scope',
          items: [
            { label: s('suwayomi_enqueue_unread'), action: () => { void this.confirmSelectedComicsDownload(true) } },
            { label: s('suwayomi_enqueue_all'), action: () => { void this.confirmSelectedComicsDownload(false) } },
          ],
        }], () => { this.showToast(s('common_unavailable')) })
      },
    }, { id: 'hosted-shelf-selection-mark-read', icon: $r('sys.symbol.checkmark_circle'),
      label: s('chapter_list_filter_read'), accessibilityText: s('library_batch_mark_read'), enabled,
      onClick: (): void => { this.markSelectedReadState(true) },
    }, { id: 'hosted-shelf-selection-mark-unread', icon: $r('sys.symbol.circle'),
      label: s('chapter_list_filter_unread'), accessibilityText: s('library_batch_mark_unread'), enabled,
      onClick: (): void => { this.markSelectedReadState(false) },
    }]
  }

  private async confirmSelectedComicsDownload(unreadOnly: boolean): Promise<void> {
    if (this.batchDownloadBusy || this.selectedIds.size === 0) {
      return
    }
    const host = this.host
    if (host) {
      const scope = UIUtils.getTarget(this.selectedIds)
      const ids = Array.from(scope)
      if (ids.some((id: string): boolean => !host.sourceIds.has(id))) {
        this.showToast(s('suwayomi_shelf_changed'))
        return
      }
      const selected = ids.filter((id: string): boolean => host.canDownload(id))
      if (!selected.length) {
        this.showToast(s('suwayomi_no_pending_downloads'))
        return
      }
      const current = (): boolean => this.selectionMode && this.active && this.host === host &&
        UIUtils.getTarget(this.selectedIds) === scope
      this.getUIContext().showAlertDialog(komaAlertOptions({
        title: s(unreadOnly ? 'suwayomi_enqueue_unread' : 'suwayomi_enqueue_all'),
        message: selected.length === ids.length ? AppStrings.format('suwayomi_enqueue_works', selected.length) :
          AppStrings.format('suwayomi_enqueue_subset', ids.length, ids.length - selected.length, selected.length),
        autoCancel: true,
        primaryButton: { value: s('common_cancel'), action: () => {} },
        secondaryButton: { value: s('suwayomi_server_download'), action: (): void => {
          if (this.batchDownloadBusy || !current()) return
          this.batchDownloadBusy = true
          void host.download(selected, unreadOnly).then((count: number): void => {
            if (!current()) return
            if (!count) {
              this.showToast(s('suwayomi_no_pending_downloads'))
              return
            }
            this.showToast(AppStrings.format('library_download_enqueued', String(count)))
            this.exitSelectionMode()
          }).catch((error: Error): void => {
            if (current() && error.message !== 'shelf_batch_cancelled') this.showToast(suwayomiDownloadFailureMessage(error))
          })
            .finally((): void => { this.batchDownloadBusy = false })
        } },
      }))
      return
    }
    this.batchDownloadBusy = true
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      const storageBase = await ensureKomaContentStorageBase(context)
      const queue = new LibraryBatchDownloadQueue(storageBase, this.libraryStore, this.readerSessionStore,
        komaRuntimeStorageKey(context))
      const selection = this.selectedIds
      const plan = await queue.prepare(Array.from(selection), unreadOnly)
      if (this.selectedIds !== selection) return
      const title = s(unreadOnly ? 'library_download_unread' : 'library_download_all')
      const message = this.batchDownloadMessage(plan)
      if (plan.targets.length === 0) {
        this.getUIContext().showAlertDialog(komaAlertOptions({
          title, message, autoCancel: true,
          confirm: { value: s('common_confirm'), action: () => {} },
        }))
        return
      }
      this.getUIContext().showAlertDialog(komaAlertOptions({
        title, message, autoCancel: true,
        primaryButton: { value: s('common_cancel'), action: () => {} },
        secondaryButton: {
          value: s('manga_detail_action_download_chapter'),
          action: () => { void this.enqueueSelectedComicsDownload(queue, plan, unreadOnly) },
        },
      }))
    } catch (_error) {
      this.showToast(s('library_download_enqueue_failed'))
    } finally {
      this.batchDownloadBusy = false
    }
  }

  private async enqueueSelectedComicsDownload(queue: LibraryBatchDownloadQueue,
    plan: LibraryBatchDownloadPlan, unreadOnly: boolean): Promise<void> {
    if (this.batchDownloadBusy) {
      return
    }
    this.batchDownloadBusy = true
    try {
      const count = await queue.enqueue(plan.targets, unreadOnly, true)
      this.showToast(s('library_download_enqueued').replace('%s', `${count}`))
      this.exitSelectionMode()
    } catch (_error) {
      this.showToast(s('library_download_enqueue_failed'))
    } finally {
      this.batchDownloadBusy = false
    }
  }

  private showRemoveConfirmation(comic: ComicCoverInfo): void {
    const work = this.libraryStore.getComicSummary(comic.id)
    if (this.host && work) {
      this.getUIContext().showAlertDialog(komaAlertOptions({
        title: s('suwayomi_remove_library'), message: AppStrings.format('suwayomi_remove_works', '1'),
        autoCancel: true, primaryButton: { value: s('common_cancel'), action: () => {} },
        secondaryButton: { value: s('common_remove'), fontColor: ThemeConstants.DANGER,
          action: (): void => { void this.removeConfirmedComic(work.id) } },
      }))
      return
    }
    if (work === undefined || !isRemovableLocalComic(work)) return
    confirmLibraryRemoval(this.getUIContext(), work, (): void => { void this.removeConfirmedComic(work.id) })
  }

  @Builder
  private ComicActionMenu(params: LibraryComicBuilderParams) {
    Menu() {
      if (this.canSelectComic(params.comic.id)) {
        MenuItem({ content: s('common_select') })
          .onClick(() => {
            this.enterSelectionMode(params.comic.id)
          })
      }
      if (this.canRemoveComic(params.comic.id)) {
        MenuItem({ content: s(this.host ? 'suwayomi_remove_library' : 'library_action_remove_from_library') })
          .contentFontColor(ThemeConstants.DANGER)
          .onClick(() => {
            this.showRemoveConfirmation(params.comic)
          })
      }
    }
  }

  @Builder
  private SortMenu() {
    Menu() {
      LibrarySortMenuItems(this.sortBy, this.sortDirection, (sortBy: LibrarySortBy, direction: LibrarySortDirection): void => {
        this.setSortBy(sortBy, direction)
      }, this.filterCategory === 'all' ? undefined : (): void => {
        if (!this.followsDefaultSort) this.saveCategorySort(this.sortBy, this.sortDirection, true)
      }, this.followsDefaultSort)
    }
  }

  @Builder
  private SourceMenu(select: (action: () => void) => void) {
    Menu() {
      MenuItem({ content: s('common_all') })
        .onClick(() => {
          select(() => { this.setSourceFilter('all') })
        })
      if (!this.host) {
        MenuItem({ content: s('library_source_local') })
          .onClick(() => {
            select(() => { this.setSourceFilter('local') })
          })
        MenuItem({ content: s('library_source_private') })
          .onClick(() => {
            select(() => { this.setSourceFilter('private') })
          })
        MenuItem({ content: s('route_komga_title') })
          .onClick(() => {
            select(() => { this.setSourceFilter('komga') })
          })
        MenuItem({ content: s('route_kavita_title') })
          .onClick(() => {
            select(() => { this.setSourceFilter('kavita') })
          })
        MenuItem({ content: s('route_suwayomi_title') })
          .onClick(() => { select(() => { this.setSourceFilter('suwayomi') }) })
        MenuItem({ content: s('route_opds_title') })
          .onClick(() => {
            select(() => { this.setSourceFilter('opds') })
          })
        MenuItem({ content: s('route_webdav_title') })
          .onClick(() => {
            select(() => { this.setSourceFilter('webdav') })
          })
      }
      ForEach(this.privateServerFilterOptions(), (option: LibraryServerSourceFilterOption) => {
        MenuItem({ content: option.title })
          .onClick(() => {
            select(() => { this.setSourceFilter(option.filter) })
          })
      }, (option: LibraryServerSourceFilterOption) => option.filter)
      if (!this.host) {
        ForEach(this.runtimeSourceFilterOptions(), (option: LibraryServerSourceFilterOption) => {
          MenuItem({ content: option.title })
            .onClick(() => {
              select(() => { this.setSourceFilter(option.filter) })
            })
        }, (option: LibraryServerSourceFilterOption) => option.filter)
        MenuItem({ content: s('library_source_package') })
          .onClick(() => {
            select(() => { this.setSourceFilter('source_package') })
          })
      }
    }
  }

  @Builder
  private ReadStateMenu(select: (action: () => void) => void) {
    Menu() {
      MenuItem({ content: s('common_all') })
        .onClick(() => {
          select(() => { this.setReadStateFilter('all') })
        })
      MenuItem({ content: s('library_read_state_unread') })
        .onClick(() => {
          select(() => { this.setReadStateFilter('unread') })
        })
      MenuItem({ content: s('library_read_state_reading') })
        .onClick(() => {
          select(() => { this.setReadStateFilter('reading') })
        })
      MenuItem({ content: s('library_read_state_completed') })
        .onClick(() => {
          select(() => { this.setReadStateFilter('completed') })
        })
    }
  }

  @Builder
  private AvailabilityMenu(select: (action: () => void) => void) {
    Menu() {
      MenuItem({ content: s('common_all') })
        .onClick(() => {
          select(() => { this.setAvailabilityFilter('all') })
        })
      MenuItem({ content: s('library_availability_downloaded') })
        .onClick(() => {
          select(() => { this.setAvailabilityFilter('downloaded') })
        })
      MenuItem({ content: s('library_availability_fully_downloaded') })
        .onClick(() => {
          select(() => { this.setAvailabilityFilter('fully_downloaded') })
        })
      MenuItem({ content: s('library_availability_partially_downloaded') })
        .onClick(() => {
          select(() => { this.setAvailabilityFilter('partially_downloaded') })
        })
      MenuItem({ content: s('library_availability_not_downloaded') })
        .onClick(() => {
          select(() => { this.setAvailabilityFilter('not_downloaded') })
        })
    }
  }

  @Builder
  private MetadataStatusMenu(select: (action: () => void) => void) {
    Menu() {
      MenuItem({ content: s('common_all') })
        .onClick(() => {
          select(() => { this.setMetadataStatusFilter('all') })
        })
      MenuItem({ content: s('manga_status_ongoing') })
        .onClick(() => {
          select(() => { this.setMetadataStatusFilter('ongoing') })
        })
      MenuItem({ content: s('manga_status_completed') })
        .onClick(() => {
          select(() => { this.setMetadataStatusFilter('completed') })
        })
      MenuItem({ content: s('manga_status_hiatus') })
        .onClick(() => {
          select(() => { this.setMetadataStatusFilter('hiatus') })
        })
      MenuItem({ content: s('manga_status_cancelled') })
        .onClick(() => {
          select(() => { this.setMetadataStatusFilter('cancelled') })
        })
      MenuItem({ content: s('manga_status_unknown') })
        .onClick(() => {
          select(() => { this.setMetadataStatusFilter('unknown') })
        })
    }
  }

  @Builder
  private CategoryMenu() {
    Menu() {
      MenuItemGroup() {
        if (!this.privateShelf) {
          this.CategoryMenuItem('all', s('common_all'))
          if (this.showLibraryUncategorized) this.CategoryMenuItem(LIBRARY_UNCATEGORIZED_ID, s('library_category_uncategorized'))
        }
        ForEach(this.shelfCategories, (category: CustomLibraryCategory) => {
          this.CategoryMenuItem(category.id, category.name, !this.privateShelf && category.isPrivate === true)
        }, (category: CustomLibraryCategory) => category.id + ':' + category.name + ':' +
          (category.isPrivate === true ? 'private' : 'public'))
      }
      if (!this.privateShelf && this.libraryStore.listSmartCategories().length > 0) {
        MenuItemGroup() {
          ForEach(this.libraryStore.listSmartCategories(), (category: LibrarySmartCategory) => {
            this.CategoryMenuItem(category.id, category.name)
          }, (category: LibrarySmartCategory) => category.id)
        }
      }
      if (!this.privateShelf) MenuItemGroup() {
        MenuItem({ content: s('settings_row_library_categories_title'), startIcon: $r('sys.symbol.folder') })
          .onClick((): void => { this.onOpenCategoriesRequested() })
      }
    }
  }

  @Builder
  private CategoryMenuItem(categoryId: string, title: string, isPrivate: boolean = false) {
    MenuItem({ content: title,
      symbolStartIcon: isPrivate ? new SymbolGlyphModifier($r('sys.symbol.lock')) : undefined })
      .selected(this.filterCategory === categoryId)
      .selectIcon(true)
      .onClick(() => { void this.setCategoryFilter(categoryId) })
  }

  private sortMenuGroups(): KomaMenuGroup[] {
    return librarySortGroups(this.sortBy, this.sortDirection,
      (sortBy: LibrarySortBy, direction: LibrarySortDirection): void => { this.setSortBy(sortBy, direction) },
      this.filterCategory === 'all' ? undefined : (): void => {
        if (!this.followsDefaultSort) this.saveCategorySort(this.sortBy, this.sortDirection, true)
      }, this.followsDefaultSort)
  }

  private titleMenuGroups(key: string): KomaMenuGroup[] {
    if (key !== 'more') return [{ id: key, items: this.titleMenuItems(key) }]
    // Keep sorting and filtering closest to the modern shelf, and retain
    // their native group separators when the choices open inside More.
    const selectionItems: LibraryTitleMenuItem[] = [
      { label: s('common_select'), isEnabled: this.hasVisibleLibraryContent,
        action: () => { this.beginSelectionMode() } },
    ]
    const groups: KomaMenuGroup[] = []
    const cardStyle: LibraryTitleMenuItem = {
      label: s('settings_row_library_view_mode_title'), children: this.titleMenuItems('layout'), action: () => {},
    }
    if (!this.privateShelf) groups.push(
      { id: 'appearance', items: [
        { label: s('library_layout_title'), children: this.titleMenuItems('shelf-layout'), action: () => {} },
        cardStyle,
        { label: s(this.viewMode === 'list' ? 'settings_row_list_density_title' : 'settings_row_grid_spacing_title'),
          children: this.titleMenuItems('card-density'), action: () => {} },
      ] },
    )
    if (!this.secondaryShelf) groups.push(
      { id: 'transfer', items: [
        { label: s('route_import_title'), action: () => { this.onImportRequested() } },
        { label: s('route_downloads_title'), action: () => { this.onOpenDownloadsRequested() } },
      ] },
    )
    if (this.privateShelf && this.layoutMode === 'modern') {
      groups.push({ id: 'appearance', items: [cardStyle] })
    }
    groups.push({ id: 'management', items: selectionItems })
    // The switch owns the entry. An empty private shelf leads to category management.
    if (!this.privateShelf && this.independentPrivateShelf) {
      groups.unshift({ id: 'privacy', items: [
        { label: s('library_private_shelf'), icon: $r('sys.symbol.lock'), action: () => { this.onOpenPrivateShelfRequested() } },
      ] })
    }
    if (this.layoutMode === 'modern') {
      groups.unshift({ id: 'sort-and-filter', items: [
        { label: s('library_layout_sort'), childGroups: this.sortMenuGroups(), action: () => {} },
        { label: this.filtersButtonLabel(), action: () => { this.filtersShown = true } },
      ] })
      if (!this.privateShelf) selectionItems.push({ label: s('settings_row_library_categories_title'),
        action: () => { this.onOpenCategoriesRequested() } })
    }
    if (this.host) {
      const serverActions: LibraryTitleMenuItem[] = [
        { label: s('suwayomi_sources_tab'), action: () => { this.onOpenSourcesRequested() } },
        { label: s('suwayomi_extensions'), action: () => { this.onOpenExtensionsRequested() } },
      ]
      if (!this.hostedUpdatesInTitle) {
        serverActions.push({ label: s('suwayomi_updates'), action: () => { this.onOpenUpdatesRequested() } })
      }
      serverActions.push({ label: s('suwayomi_manage_downloads'), action: () => { this.onOpenDownloadsRequested() } })
      if (this.serverRepairAvailable) {
        serverActions.push({ label: s('suwayomi_server_settings'), action: () => { this.onRepairServer() } })
      }
      groups.unshift({ id: 'server', items: serverActions })
    }
    return groups
  }

  private titleMenuItems(key: string): LibraryTitleMenuItem[] {
    if (key === 'card-density') {
      const list = this.viewMode === 'list'
      const values: LibraryListDensity[] = ['compact', 'standard', 'comfortable']
      return values.map((value: LibraryListDensity): LibraryTitleMenuItem => ({
        label: s(value === 'standard' ? 'common_standard' : 'library_list_density_' + value),
        selected: value === (list ? this.listDensity : this.gridSpacing),
        action: (): void => { this.setCardDensity(value, list) },
      }))
    }
    if (key === 'shelf-layout') {
      return LIBRARY_LAYOUT_MODES.map((mode: LibraryLayoutMode): LibraryTitleMenuItem => ({
        label: s(libraryLayoutModeLabelKey(mode)), selected: this.layoutMode === mode,
        action: () => {
          if (mode === this.layoutMode) return
          this.markFilterPreferencesMutation()
          this.saveFilterPreferences({ layoutMode: mode })
        },
      }))
    }
    if (key === 'layout') {
      return LIBRARY_VIEW_MODES.map((mode: LibraryViewMode): LibraryTitleMenuItem => ({
        label: s(libraryViewModeLabelKey(mode)), selected: this.viewMode === mode,
        action: () => { this.setViewMode(mode) },
      }))
    }
    return []
  }


  @Builder
  private CategorySelector() {
    if (this.privateShelf && this.shelfCategories.length < 2) {
      this.CategorySelectorLabel()
    } else {
      Row() { this.CategorySelectorLabel() }
        .accessibilityText(this.categoryLabel())
        .accessibilityDescription(s('library_category_switch'))
        .bindMenu(this.CategoryMenu(), komaMenuOptions({ placement: Placement.BottomLeft }))
    }
  }

  @Builder
  private CategorySelectorLabel() {
    Row({ space: ThemeConstants.SPACE_XS }) {
      Text(this.categoryLabel())
        .fontSize(ThemeConstants.FONT_SIZE_TITLE)
        .fontWeight(FontWeight.Bold)
        .fontColor(ThemeConstants.TEXT_PRIMARY)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: 'calc(100% - 20vp)' })
      if (!this.privateShelf && this.privateCategoryIds.has(this.filterCategory)) {
        SymbolGlyph($r('sys.symbol.lock'))
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontColor([ThemeConstants.TEXT_TERTIARY])
      }
      if (!this.privateShelf || this.shelfCategories.length > 1) {
        SymbolGlyph($r('sys.symbol.arrowtriangle_down_fill'))
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontColor([ThemeConstants.TEXT_TERTIARY])
      }
    }
    .height(ThemeConstants.BUTTON_HEIGHT)
    .padding({ right: ThemeConstants.SPACE_SM })
    .accessibilityText(this.categoryLabel())
  }

  @Builder
  private LibraryFiltersSheet() {
    Stack() {
      this.LibraryFilterOptions()
    }
    .width('100%')
    .height('100%')
    .id(this.detailTransitionScope + '-filters')
  }

  @Builder
  private LibraryFilterOptions() {
    KomaModalScaffold({
      title: s('common_filter'),
      onClose: () => {
        this.closeFilterSheet()
      },
    }) {
      Column({ space: ThemeConstants.SPACE_LG }) {
          GroupedListSection({ inModal: true }) {
            ConciseListRow({
              title: s('library_filter_source_title'),
              trailingText: this.sourceLabel(),
              trailingDropdown: true,
              dropdownMenuEnabled: true,
              dropdownMenuBuilder: (select: (action: () => void) => void) => {
                this.SourceMenu(select)
              },
            })
            ListDivider()
            ConciseListRow({
              title: s('library_filter_read_state_title'),
              trailingText: this.readStateLabel(),
              trailingDropdown: true,
              dropdownMenuEnabled: true,
              dropdownMenuBuilder: (select: (action: () => void) => void) => {
                this.ReadStateMenu(select)
              },
            })
            ListDivider()
            ConciseListRow({
              title: s(this.host ? 'suwayomi_downloads' : 'library_filter_availability_title'),
              trailingText: this.availabilityLabel(),
              trailingDropdown: true,
              dropdownMenuEnabled: true,
              dropdownMenuBuilder: (select: (action: () => void) => void) => {
                this.AvailabilityMenu(select)
              },
            })
            ListDivider()
            ConciseListRow({
              title: s('library_filter_metadata_title'),
              trailingText: this.metadataStatusLabel(),
              trailingDropdown: true,
              dropdownMenuEnabled: true,
              dropdownMenuBuilder: (select: (action: () => void) => void) => {
                this.MetadataStatusMenu(select)
              },
            })
          }

          if (this.hasActiveFilters()) {
            KomaActionButton({
              label: s('common_reset'),
              kind: 'ghost',
              compact: true,
              action: () => {
                this.resetFilters()
              },
            })
          }
        Blank().height(ThemeConstants.SPACE_XL)
      }
      .width('100%')
      .padding({ top: ThemeConstants.SPACE_LG, bottom: ThemeConstants.SPACE_LG })
    }
  }

  @Computed
  private get simpleToolLevel(): number {
    if (this.randomReadingMode === 'off' || this.simpleToolsWidth <= 0) return 0
    const ui = this.getUIContext()
    const measure = (label: string, size: number = ThemeConstants.FONT_SIZE_BODY): number =>
      ui.px2vp(ui.getMeasureUtils().measureText({ textContent: label, fontSize: `${size}fp`,
        fontWeight: size === ThemeConstants.FONT_SIZE_TITLE ? FontWeight.Bold : FontWeight.Medium }))
    // Reserve category disclosure, control insets, gaps, shuffle, arrow and funnel before shortening labels.
    const fixed = 20 + 5 * ThemeConstants.SPACE_SM + 5 * ThemeConstants.SPACE_XS +
      ThemeConstants.ACTION_CHIP_HEIGHT + ThemeConstants.FONT_SIZE_HEADING + measure('↑', ThemeConstants.FONT_SIZE_TITLE)
    const room = this.simpleToolsWidth - fixed - measure(this.categoryLabel(), ThemeConstants.FONT_SIZE_TITLE) -
      measure(this.filtersButtonLabel())
    if (measure(librarySortLabel(this.sortBy)) <= room) return 0
    return measure(librarySortLabel(this.sortBy, true)) <= room ? 1 : 2
  }

  @Builder
  private SortFilterBar() {
    Row({ space: ThemeConstants.SPACE_XS }) {
      // The spacer takes the available width. The menu anchors to the inner
      // button, whose bounds stop at the disclosure glyph.
      Row() {
        this.CategorySelector()
      }
      .layoutWeight(1)

      if (this.randomReadingMode !== 'off') {
        KomaIconButton({
          icon: $r('sys.symbol.shuffle'), accessibilityLabel: s('library_random_reading'),
          isEnabled: this.categoryReady() && this.displayedComics.length > 0,
          accentColor: ThemeConstants.TEXT_PRIMARY, action: () => { this.readRandomWork() },
        }).id('library-simple-random')
      }
      // Use the same button component and insets for both pressed surfaces.
      KomaActionButton({
        label: librarySortLabel(this.sortBy, this.simpleToolLevel > 0),
        trailingContent: this.sortDirection === 'asc' ? '↑' : '↓',
        accessibilityLabel: librarySortSummary(this.sortBy, this.sortDirection),
        kind: 'ghost',
        horizontalPadding: ThemeConstants.SPACE_SM,
        maxWidth: '53%',
        accentColor: ThemeConstants.TEXT_PRIMARY,
        menuBuilder: () => { this.SortMenu() },
      })

      Row() {
        KomaActionButton({
          label: this.simpleToolLevel < 2 ? this.filtersButtonLabel() :
            (this.hasActiveFilters() ? String(this.activeFilterCount()) : ''),
          accessibilityLabel: this.filtersButtonLabel(),
          // Keep the active count with the label so the funnel always comes last.
          trailingContent: $r('sys.symbol.funnel'),
          kind: 'ghost',
          horizontalPadding: ThemeConstants.SPACE_SM,
          accentColor: this.hasActiveFilters() ? ThemeConstants.BRAND_PRIMARY : ThemeConstants.TEXT_PRIMARY,
          action: () => {
            this.filtersShown = true
          },
        })
      }
    }
    .width('100%')
    .onSizeChange((_old, size): void => { this.simpleToolsWidth = Number(size.width) })
  }

  @Builder
  private LibraryViewControls() {
    this.SortFilterBar()
  }

  @Builder
  private LibraryProjectionLoading() {
    Row() {
      LoadingProgress()
        .width(ThemeConstants.LOADING_SIZE_LARGE)
        .height(ThemeConstants.LOADING_SIZE_LARGE)
        .color(ThemeConstants.BRAND_PRIMARY)
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  private EmptyFilteredLibrary() {
    KomaEmptyState({
      title: s('library_filtered_empty_title'),
      message: this.hasActiveFilters() ? s('library_filtered_empty_message') : s('library_category_read_state_empty'),
      actionLabel: s('common_reset'),
      showAction: this.hasActiveFilters(),
      action: () => {
        this.resetFilters()
      },
    })
  }

  @Computed
  private get simpleCategoryEmpty(): boolean {
    return !this.isProjectionPending() && !this.lockedCategoryWorks() && !this.hasCategoryContents
  }

  private shelfViewportHeight(): number {
    return Math.max(0, this.containerHeight - this.layoutSafeArea.bottomAvoidHeight -
      Math.max(0, this.layoutSafeArea.keyboardHeight) - (this.privateShelf ? 0 : this.tabClearance))
  }

  private modernEmptyHeight(): number {
    // Center within the content below the current category rail.
    return Math.max(0, this.shelfViewportHeight() - this.shelfStatusInset() - LIBRARY_RAIL_HEIGHT -
      MODERN_BODY_GAP - this.modernHeader.railDrop)
  }

  @Builder
  private CenteredEmptyCategory(categoryId: string) {
    KomaEmptyState({
      centered: true,
      icon: $r('sys.symbol.book'),
      title: categoryId === 'all' ? s(this.host ? 'suwayomi_library_empty' : 'library_empty_title') :
        AppStrings.format('library_category_empty_shelf', this.categoryLabel(categoryId)),
      message: !this.host && categoryId === 'all' && !this.hasLibraryContent ? s('library_empty_message') : '',
      showAction: !!this.host && !this.hasLibraryContent && categoryId === 'all',
      actionLabel: s('suwayomi_sources_tab'), action: (): void => { this.onOpenSourcesRequested() },
    })
  }

  @Builder
  private SimpleEmptyContent() {
    Column({ space: this.viewMode === 'list' ? ThemeConstants.SPACE_SM : ThemeConstants.SPACE_LG }) {
      if (this.resumeCards.length > 0) this.LibraryContinueReadingCard(this.viewMode === 'list')
      if (this.hasLibraryContent) {
        this.LibraryViewControls()
      } else {
        this.CategorySelector()
      }
      Column() {
        this.CenteredEmptyCategory(this.filterCategory)
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
    }
    .width('100%')
    .height(Math.max(0, this.shelfViewportHeight() - this.shelfTitleInset()))
  }

  @Builder
  private ComicSelectionCheckbox(params: LibraryCheckboxBuilderParams) {
    Stack({ alignContent: params.onCover ? Alignment.TopEnd : Alignment.Center }) {
      Checkbox({ name: params.comic.id })
        .select(this.selectionControls.checked(params.comic.id, this.selectedIds))
        .selectedColor(ThemeConstants.BRAND_PRIMARY)
        .unselectedColor(ThemeConstants.TEXT_SECONDARY)
        .width(LIBRARY_SELECTION_CHECKBOX_SIZE)
        .height(LIBRARY_SELECTION_CHECKBOX_SIZE)
        .margin({ top: params.onCover ? BADGE_INSET : 0, right: params.onCover ? BADGE_INSET : 0 })
        .backgroundColor(ThemeConstants.CARD)
        .borderRadius(ThemeConstants.RADIUS_ROUND)
        .responseRegion({
          x: params.onCover ? LIBRARY_SELECTION_CHECKBOX_SIZE + BADGE_INSET - ThemeConstants.TOUCH_TARGET_SM :
            -LIBRARY_SELECTION_CHECKBOX_HIT_INSET,
          y: params.onCover ? -BADGE_INSET : -LIBRARY_SELECTION_CHECKBOX_HIT_INSET,
          width: ThemeConstants.TOUCH_TARGET_SM, height: ThemeConstants.TOUCH_TARGET_SM })
        .accessibilityText(params.comic.title)
        .onChange((selected: boolean) => {
          this.setComicSelected(params.comic.id, selected)
        })
    }
    .width(ThemeConstants.TOUCH_TARGET_SM)
    .height(ThemeConstants.TOUCH_TARGET_SM)
    .alignSelf(params.onCover ? ItemAlign.Auto : ItemAlign.Start)
    .id(params.layoutId + ':action')
    .attributeModifier(this.gridMotion.part(params.layoutId, 'action'))
    .transition(TransitionEffect.OPACITY)
  }

  @Builder
  private LibraryGridCell(slot: RepeatItem<Comic>, readComic: () => Comic, pane: LibraryCategoryPane | undefined) {
    Stack({ alignContent: Alignment.TopEnd }) {
      ComicCoverCard({
        transitionCardId: this.detailCardId('grid', readComic().id, pane),
        layoutCoverId: this.detailCardId('layout', readComic().id, pane),
        layoutMotion: this.gridMotion,
        hideCoverForTransition: this.viewMode === 'grid' &&
          this.detailTransition.hidesSource(this.detailCardId('grid', readComic().id, pane)),
        comic: this.gridCardForComic(readComic()),
        subtitle: this.chapterCountForCover(readComic().id, pane),
        titleOnCover: this.viewMode === 'cover_grid',
        showCategoryLabels: this.showLibraryBadges,
        hasTopRightControl: this.selectionControls.visible || this.canRemoveComic(readComic().id),
        unreadBadgeCount: this.unreadForCover(readComic().id, pane),
        selected: this.selectionControls.checked(readComic().id, this.selectedIds),
        reuseAcrossWorks: true,
        cacheUnreadBackdrop: LIBRARY_UNREAD_BADGE_FROSTING_ENABLED,
        coverDecodeMaxEdge: this.gridCellDecodeEdge(slot),
      })
        .onTouch((event: TouchEvent) => {
          const comicId = this.publishedGridComicId(slot, pane)
          if (comicId !== undefined) this.handleComicTouch(comicId, event)
        })
        .priorityGesture(GestureGroup(GestureMode.Exclusive,
          LongPressGesture({ fingers: 1, repeat: false, duration: 500 })
            .onAction(() => {
              const comicId = this.publishedGridComicId(slot, pane)
              if (comicId !== undefined) this.enterSelectionMode(comicId, true)
            }),
          TapGesture()
            .onAction(() => {
              const comicId = this.publishedGridComicId(slot, pane)
              if (comicId !== undefined) this.handleComicClick(comicId)
            })
        ))

      if (this.selectionControls.visible) {
        this.ComicSelectionCheckbox({ comic: this.gridCardForComic(readComic()), onCover: true,
          layoutId: this.detailCardId('layout', readComic().id, pane) })
      } else if (this.canRemoveComic(readComic().id)) {
        KomaIconButton({
          icon: $r('sys.symbol.ellipsis_circle'),
          kind: 'ghost',
          controlSize: ThemeConstants.TOUCH_TARGET_SM,
          iconSize: ThemeConstants.FONT_SIZE_H3,
          iconOffset: { x: LIBRARY_COVER_MENU_ICON_OFFSET, y: -LIBRARY_COVER_MENU_ICON_OFFSET },
          action: () => {
            const comicId = this.publishedGridComicId(slot, pane)
            if (!this.selectionMode && comicId !== undefined) this.comicActionMenuKey = this.detailCardId('grid', comicId, pane)
          },
        })
          .id(this.detailCardId('layout', readComic().id, pane) + ':action')
          .transition(TransitionEffect.OPACITY)
          .attributeModifier(this.gridMotion.part(this.detailCardId('layout', readComic().id, pane), 'action'))
          .opacity(this.detailTransition.hidesSource(this.detailCardId('grid', readComic().id, pane)) ? 0 : 1)
          .bindMenu(this.comicActionMenuKey === this.detailCardId('grid', readComic().id, pane),
            this.ComicActionMenu({ comic: this.gridCardForComic(readComic()) }), komaMenuOptions({
            placement: Placement.BottomRight,
            onDisappear: () => {
              if (this.comicActionMenuKey === this.detailCardId('grid', readComic().id, pane)) {
                this.comicActionMenuKey = ''
              }
            },
          }))
      }
    }
    .width('100%')
    .id(this.viewMode === 'cover_grid' ? this.detailCardId('grid', readComic().id, pane) : '')
    // The cover-only grid fades the whole card during a detail transition.
    // Keep its grouped opacity. The regular grid draws directly so returning
    // to the shelf does not rebuild an offscreen cache for every visible card.
    .renderGroup(pane !== undefined && this.viewMode === 'cover_grid' &&
      !this.gridMotion.movingCard(this.detailCardId('layout', readComic().id, pane)))
    .opacity(this.viewMode === 'cover_grid' &&
      this.detailTransition.hidesSource(this.detailCardId('grid', readComic().id, pane)) ? 0 : 1)
  }

  @Builder
  private LibraryContinueReadingCard(compactList: boolean = false) {
    ForEach(this.resumeCards.slice(0, 1), (card: ContinueReadingCardViewModel) => {
      ContinueReadingShelfCard({
        artworkId: this.detailTransitionScope + '-resume:' + card.comicId,
        compactList: compactList,
        info: this.resumeCards[0] ?? card,
        onOpenReader: (comicId: ComicId) => { this.resumeShelfCard(comicId) },
      })
    }, (card: ContinueReadingCardViewModel): string => card.comicId)
  }

  private hasResumeTarget(id: ComicId): boolean {
    if (!this.active || this.selectionMode || !this.showContinueReadingCard) return false
    if (this.layoutMode === 'simple') return this.visibleContinueReadingCard().comicId === id && this.canShowContinueReading()
    return this.modernContinueReadingCards.some((card: ContinueReadingCardViewModel): boolean => card.comicId === id) &&
      this.resumeWorkVisible(id)
  }

  private resumeWorkVisible(id: ComicId): boolean {
    const comic = this.libraryStore.getComicSummary(id)
    return this.privateShelf ? this.privacy.independentShelfVisible && isPrivateLibraryComic(comic, this.privateCategoryIds) :
      showLibraryComic(comic, this.privateCategoryIds, this.privacy.visibleCategoryId)
  }

  private resumeShelfCard(id: ComicId): void {
    if (!this.hasResumeTarget(id)) return
    const artwork = this.detailTransitionScope + '-resume:' + id
    this.onContinueReading(id, (): ReadButtonBounds | undefined => {
      if (!this.hasResumeTarget(id)) return undefined
      return readerCardBounds(this.getUIContext(), artwork, ThemeConstants.RADIUS_CARD, this.shelfTitleInset())
    })
  }

  private visibleContinueReadingCard(): ContinueReadingCardViewModel {
    const scope = this.visiblePrivacyCategoryId
    const scoped = this.scopedContinueReadingCard
    if (this.privateShelf) return scoped ?? this.continueReadingCard
    if (scope.length > 0 && scope === this.filterCategory && scoped !== undefined &&
      showLibraryComic(this.libraryStore.getComicSummary(scoped.comicId), this.privateCategoryIds, scope)) return scoped
    return this.continueReadingCard
  }

  private canShowContinueReading(): boolean {
    if (!this.showContinueReadingCard) return false
    const comic = this.libraryStore.getComicSummary(this.visibleContinueReadingCard().comicId)
    if (this.privateShelf) {
      return this.privacy.independentShelfVisible && isPrivateLibraryComic(comic, this.privateCategoryIds)
    }
    const scope = this.visiblePrivacyCategoryId
    return comic !== undefined && showLibraryComic(comic, this.privateCategoryIds, scope === this.filterCategory ? scope : '')
  }

  private lockedCategoryWorks(): boolean {
    return this.privateCategoryIds.has(this.filterCategory) && this.privacy.visibleCategoryId !== this.filterCategory
  }

  @Builder
  private LibraryUnlockWorks() {
    Row() {
      LibraryPrivacyUnlockButton({
        isEnabled: this.privacy.presenting && !this.privacy.authenticating,
        action: (): void => { void this.setCategoryFilter(this.filterCategory) },
      })
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
    .padding({ top: 80, bottom: ThemeConstants.SPACE_XXL })
  }

  private shelfStatusInset(): number {
    return this.layoutSafeArea.topAvoidHeight
  }

  private shelfTitleInset(): number {
    return this.shelfStatusInset() + ThemeConstants.TITLE_BAR_HEIGHT
  }

  @Builder
  private LibraryGridHeader() {
    Column({ space: ThemeConstants.SPACE_LG }) {
      Blank().height(this.shelfTitleInset()).width('100%')
      if (this.resumeCards.length > 0) this.LibraryContinueReadingCard()
      this.LibraryViewControls()
    }
    .width('100%')
    .padding({ bottom: ThemeConstants.SPACE_LG })
  }

  @Builder
  private ModernCarousel() {
    if (this.resumeCards.length > 0) {
      LibraryModernResumeCarousel({
        artworkPrefix: this.detailTransitionScope + '-resume:',
        cards: this.resumeCards,
        exitOffset: this.modernHeader.heroExitOffset,
        viewportWidth: this.containerWidth,
        startInset: this.modernCarouselInsets.left,
        endInset: this.modernCarouselInsets.right,
        resume: (comicId: string): void => { this.resumeShelfCard(comicId) },
      })
        .zIndex(1)
    }
  }

  private canDisplayPrivateCategory(id: string): boolean {
    return this.privateShelf ? this.privacy.independentShelfVisible && this.privateCategoryIds.has(id) :
      this.visiblePrivacyCategoryId === id
  }

  private paneLocked(pane: LibraryCategoryPane): boolean {
    return this.privateCategoryIds.has(pane.id) && !this.canDisplayPrivateCategory(pane.id)
  }

  private modernCoverHeight(): number {
    const columns = this.libraryGridColumnCount()
    const gap = this.libraryGridColumnGap()
    return Math.max(0, (this.libraryViewportWidth() - 2 * this.libraryHorizontalInset() - (columns - 1) * gap) /
      columns / COMIC_COVER_ASPECT_RATIO)
  }

  @Builder
  private ModernPaneState(pane: LibraryCategoryPane) {
    if (this.paneLocked(pane)) {
      if (pane.current) this.LibraryUnlockWorks()
      else this.LibraryProjectionLoading()
    } else if (pane.projection === undefined || pane.current && this.isProjectionPending()) {
      this.LibraryProjectionLoading()
    } else if (pane.projection.comics.length === 0) {
      if (pane.projection.members.length === 0) {
        Column() {
          this.CenteredEmptyCategory(pane.id)
        }
        .width('100%')
        .height(this.modernEmptyHeight())
        .justifyContent(FlexAlign.Center)
      } else {
        this.EmptyFilteredLibrary()
      }
    }
  }

  @Builder
  private LibraryGridFooter(pane: LibraryCategoryPane | undefined) {
    Column() {
      if (pane !== undefined) {
        this.ModernPaneState(pane)
      } else if (this.lockedCategoryWorks()) {
        this.LibraryUnlockWorks()
      }
      Blank()
        .height(this.layoutSafeArea.bottomAvoidHeight + ThemeConstants.SPACE_XL +
          ThemeConstants.SPACE_LG - this.libraryGridRowGap() +
          this.shelfTailClearance + Math.max(0, this.layoutSafeArea.keyboardHeight))
        .width('100%')
    }
    .width('100%')
  }

  private showGridPaneComic(comic?: Comic, pane?: LibraryCategoryPane): boolean {
    if (comic === undefined) return false
    if (pane === undefined) return this.canSelectComic(comic.id)
    // A page change updates the selected projection, not each card's
    // permissions. Off-screen rows follow the actual privacy scope directly.
    return showLibraryComic(comic, this.privateCategoryIds, this.privateShelf && this.canDisplayPrivateCategory(pane.id) ?
      pane.id : this.visiblePrivacyCategoryId)
  }

  private attachModernPaneList(pane: LibraryCategoryPane, listMode: boolean): void {
    if (pane.listMode !== listMode || this.paneLocked(pane)) {
      pane.offset = 0
      pane.restoring = false
    }
    pane.listMode = listMode
    pane.attachment++
    pane.restoreQueued = false
    pane.attached = true
    this.restoreModernPaneScroll(pane)
  }

  private detachModernPaneList(pane: LibraryCategoryPane, listMode: boolean): void {
    if (pane.listMode !== listMode) return
    pane.attached = false
    pane.gridBuilt = false
    pane.restoreQueued = false
    // The pager can discard a distant native List and its projection. Keep
    // only the last body offset on the category until its next attachment.
    pane.restoring = pane.offset > 0 && !this.paneLocked(pane)
  }

  private restoreModernPaneScroll(pane: LibraryCategoryPane): void {
    if (!pane.attached || !pane.restoring || pane.restoreQueued || pane.projection === undefined) return
    pane.restoreQueued = true
    const attachment = pane.attachment
    const isAttached = (): boolean => pane.attached && pane.attachment === attachment
    const ui = this.getUIContext()
    ui.postFrameCallback(new LibraryGridFrame((): void => {
      if (!isAttached()) return
      const projection = pane.projection
      if (projection === undefined) {
        pane.restoreQueued = false
        return
      }
      if (projection.comics.length > 0 && !this.paneLocked(pane)) {
        pane.scroller.scrollTo({ xOffset: 0, yOffset: pane.offset, animation: false })
      }
      ui.postFrameCallback(new LibraryGridFrame((): void => {
        if (!isAttached()) return
        // Read the clamped offset after layout. Ignore the new List's initial
        // scroll callbacks and rebase the header without simulating a swipe.
        pane.offset = Math.max(0, pane.scroller.currentOffset().yOffset)
        pane.restoring = false
        pane.restoreQueued = false
        if (pane === this.activeModernPane) this.modernHeader.setBodyOffset(pane.offset)
      }))
    }))
  }

  private paneScrolled(pane: LibraryCategoryPane, offset: number, state: ScrollState): void {
    if (!pane.attached || pane.restoring) return
    pane.offset = offset + this.gridMotion.leading(pane.scroller)
    if (pane !== this.activeModernPane) return
    // Reflow can recenter the same book several times without a vertical
    // drag. Rebase each idle offset so the next gesture starts there.
    if (state === ScrollState.Idle) this.modernHeader.setBodyOffset(pane.offset)
    this.onModernScroll(state)
  }

  @Builder
  private ClassicLibraryGridItems() {
    if (!this.lockedCategoryWorks()) {
      // Keep image, badges and title on the same work. Position keys briefly
      // showed the previous image after a swap. startCategory excludes any
      // duplicate in its hidden second row, before Repeat sees these ids.
      Repeat<Comic>(this.gridRows.comics)
        .each((row: RepeatItem<Comic>) => {
          this.ClassicLibraryGridItem(row)
        })
        .key((comic: Comic): string => comic.id)
        .virtualScroll()
    }
  }

  @Builder
  private ClassicLibraryGridItem(row: RepeatItem<Comic>) {
    ListItem() {
      if (this.showGridPaneComic(row.item)) {
        this.LibraryGridCell(row, (): Comic => row.item, undefined)
      }
    }
    .visibility(this.gridRows.isPublished(row.index) ? Visibility.Visible : Visibility.Hidden)
    .padding({ bottom: this.libraryGridRowGap() })
    .clip(false)
    .attributeModifier(this.gridMotion.item(this.libraryScroller, row.index))
    .zIndex(this.gridMotion.itemZIndex(this.libraryScroller, row.index))
  }

  @Builder
  private ModernLibraryGridItems(pane: LibraryCategoryPane) {
    if (!this.paneLocked(pane) && pane.projection !== undefined &&
      (pane !== this.modernDeferredNeighbor || this.modernPaneRequested(pane))) {
      // The pane already owns the visible projection and the native List
      // owns preloading. Keep the glass header outside this reuse pool.
      Repeat<Comic>(pane.projection.comics)
        .each((row: RepeatItem<Comic>) => {
          this.ModernLibraryGridItem(row, pane)
        })
        .key((comic: Comic): string => comic.id)
        .virtualScroll()
    }
  }

  @Builder
  private ModernLibraryGridItem(row: RepeatItem<Comic>, pane: LibraryCategoryPane) {
    ListItem() {
      if (!pane.canRenderCover(row.index)) {
        Column().width('100%').height(this.modernCoverHeight())
      } else if (this.showGridPaneComic(row.item, pane)) {
        this.LibraryGridCell(row, (): Comic => row.item, pane)
      }
    }
    .padding({ bottom: this.libraryGridRowGap() })
    .clip(false)
    .attributeModifier(this.gridMotion.item(pane.scroller, row.index))
    .zIndex(this.gridMotion.itemZIndex(pane.scroller, row.index))
  }

  @Builder
  private ModernPaneLeadSpace() {
    Blank().width('100%').height(this.modernPaneHeadroom())
  }

  @Builder
  private LibraryGrid(pane: LibraryCategoryPane | undefined) {
    List({ space: 0, scroller: pane?.scroller ?? this.libraryScroller }) {
      // ArkUI recognizes the direct builder call as a full-width group header.
      // Keep the classic controls here and the modern controls outside the pager.
      if (pane === undefined) {
        ListItemGroup({ header: this.LibraryGridHeader(), footer: this.LibraryGridFooter(pane) }) {
          this.ClassicLibraryGridItems()
        }
        .clip(false)
      } else {
        ListItemGroup({ header: this.ModernPaneLeadSpace(), footer: this.LibraryGridFooter(pane) }) {
          this.ModernLibraryGridItems(pane)
        }
        .clip(false)
      }
    }
    .lanes(this.libraryGridColumnCount(), this.libraryGridColumnGap())
    // Inactive pages already warm their viewport explicitly. A second
    // native cache pass can race the placeholder changes in a reattached
    // ListItemGroup. Restore normal prefetch on selection.
    .cachedCount(pane === undefined ? (this.coverGridScrolling ? 1 : 0) : (pane.current ? 1 : 0))
    .scrollBar(BarState.Off)
    .width('100%')
    .height(this.gridMotion.layoutHeight(pane?.scroller ?? this.libraryScroller))
    .margin(this.gridMotion.layoutMargin(pane?.scroller ?? this.libraryScroller))
    .contentStartOffset(this.gridMotion.leading(pane?.scroller ?? this.libraryScroller))
    .contentEndOffset(this.gridMotion.trailing(pane?.scroller ?? this.libraryScroller))
    .padding(this.layoutSafeArea.sidePadding(this.libraryHorizontalInset(), undefined, true,
      this.tabClearance))
    .clipContent(pane === undefined ? this.gridMotion.cardClipMode(this.libraryScroller) : ContentClipMode.BOUNDARY)
    .enableScrollInteraction(this.scrollEnabled)
    .edgeEffect(pane === undefined && this.pullRefreshController.nativeSpringEnabled ? EdgeEffect.Spring : EdgeEffect.None, {
      alwaysEnabled: pane === undefined,
    })
    .attributeModifier(pane === undefined ? this.classicGridModifier : this.modernGridModifier)
    .gesture(PinchGesture({ fingers: 2 })
      .onActionStart((): void => {
        this.gridAdjustment.beginPinch(this.libraryViewportWidth(), this.gridSpacing, this.coverLayout.gridColumnWidth)
      })
      .onActionUpdate((event: GestureEvent): void => { this.updateGridPinch(event, pane) })
      .onActionEnd((): void => { this.gridAdjustment.endPinch(this.getUIContext(), this.host?.filters) })
      .onActionCancel((): void => { this.gridAdjustment.cancelPinch() }))
    .onAttach((): void => { if (pane !== undefined) this.attachModernPaneList(pane, false) })
    .onDetach((): void => { if (pane !== undefined) this.detachModernPaneList(pane, false) })
    .onScrollVisibleContentChange((start: VisibleListContentInfo): void => {
      if (pane === undefined) this.firstVisible = start.itemIndexInGroup ?? 0
      else pane.firstVisible = start.itemIndexInGroup ?? 0
    })
    .onScrollStart(() => { if (pane === undefined) this.coverGridScrolling = true })
    .onScrollStop(() => {
      if (pane === undefined) this.coverGridScrolling = false
      else if (pane === this.activeModernPane && !pane.restoring) {
        this.modernHeader.settle(this.getUIContext(), this.shelfStatusInset())
      }
    })
    .onDidScroll((_offset: number, state: ScrollState) => {
      if (pane !== undefined) this.paneScrolled(pane, pane.scroller.currentOffset().yOffset, state)
      else this.onLibraryScroll(this.libraryScroller.currentOffset().yOffset +
        this.gridMotion.leading(this.libraryScroller), state)
    })
  }

  private shouldShowCoverUri(
    coverUri: string | undefined,
  ): boolean {
    const normalized = coverUri ?? ''
    return normalized.length > 0
  }

  private sourceImageIdForComic(comic: ComicCoverInfo): string {
    return comic.sourceImageId ?? comic.id
  }

  @Builder
  private LibraryListCover(readCard: () => ComicCoverInfo, pane: LibraryCategoryPane | undefined, row: RepeatItem<Comic>) {
    Badge(libraryUnreadBadgeOptions(this.getUIContext(), this.unreadForCover(readCard().id, pane), readCard().accentColor)) {
      Stack({ alignContent: Alignment.Center }) {
        Stack({ alignContent: Alignment.Center }) {
          if (this.shouldShowCoverUri(readCard().coverUri)) {
            Stack({ alignContent: Alignment.Center }) {
              SymbolGlyph($r('sys.symbol.book'))
                .fontSize(ThemeConstants.FONT_SIZE_H2)
                .fontColor([ThemeConstants.TEXT_TERTIARY])
              CachedCoverImage({
                uri: readCard().coverUri ?? '',
                decodeMaxEdge: this.gridMotion.heldEdge(row.index) ||
                  coverDecodeEdgeForDisplay(this.getUIContext(), this.libraryListCoverHeight()),
                coverOwnerId: readCard().id,
                extractMainColor: true,
                mainColorVisible: (this.unreadForCover(readCard().id, pane) ?? 0) > 0,
                objectFit: ImageFit.Cover,
                sourceRuntimeId: readCard().sourceRuntimeId ?? '',
                sourceImageId: this.sourceImageIdForComic(readCard()),
                sourceKind: readCard().sourceKind,
                remoteServerId: readCard().remoteServerId ?? '',
                sourceMangaUrl: readCard().sourceMangaUrl ?? '',
              })
            }.width('100%').height('100%')
            .id(`${this.detailCardId('list', readCard().id, pane)}-cover`)
          } else {
            SymbolGlyph($r('sys.symbol.book'))
              .id(`${this.detailCardId('list', readCard().id, pane)}-cover`)
              .fontSize(ThemeConstants.FONT_SIZE_H2)
              .fontColor([ThemeConstants.TEXT_TERTIARY])
          }
          leavingCaptionShade({ height: this.gridMotion.leavingShadeHeight(this.rowLayoutId(row, pane)),
            visible: this.gridMotion.captionOnCover(this.rowLayoutId(row, pane), false) })
        }
        .width('100%').height('100%')
        .attributeModifier(this.gridMotion.part(this.rowLayoutId(row, pane), 'image'))
        .borderRadius(ThemeConstants.RADIUS_COVER * this.gridMotion.radiusScale(this.rowLayoutId(row, pane)))
        .clip(true)
        .backgroundColor(ThemeConstants.COVER_PLACEHOLDER)
        libraryUnreadBadgeBackdrop({ count: this.unreadForCover(readCard().id, pane), context: this.getUIContext(),
          fallback: readCard().accentColor, coverKey: this.shouldShowCoverUri(readCard().coverUri) ?
            cachedCoverFailureKey(readCard().coverUri, readCard().sourceRuntimeId, this.sourceImageIdForComic(readCard()),
              readCard().sourceKind, readCard().remoteServerId, readCard().sourceMangaUrl) : '' })
      }
      .width(this.libraryListCoverWidth(this.rowDensity(pane, row)))
      .height(this.libraryListCoverHeight(this.rowDensity(pane, row)))
      .id(this.rowLayoutId(row, pane) + ':cover')
    }
    .attributeModifier(this.gridMotion.part(this.rowLayoutId(row, pane), 'cover'))
  }

  @Builder
  private LibraryListRows(pane: LibraryCategoryPane | undefined) {
    Repeat<Comic>(pane?.projection?.comics ?? this.displayedComics)
      .each((row: RepeatItem<Comic>) => {
        ListItem() {
          // Project only mounted rows. Read the live item when ArkUI reuses a node.
          if (this.canSelectComic(row.item.id)) this.LibraryListRow((): ComicCoverInfo => this.cardForComic(row.item), pane, row)
        }
        .attributeModifier(this.gridMotion.item(pane?.scroller ?? this.libraryScroller, row.index))
        .zIndex(this.gridMotion.itemZIndex(pane?.scroller ?? this.libraryScroller, row.index))
      })
      .key((comic: Comic): string => `list:${comic.id}`)
      .virtualScroll()
  }

  private libraryListTextEndPadding(hasTrailingControl: boolean): number {
    // The native card already reserves one small spacing unit at the text end.
    const nativeInset = ThemeConstants.SPACE_SM
    const targetInset = Math.ceil(ThemeConstants.LIST_ROW_RADIUS * LIBRARY_LIST_TEXT_END_INSET_RATIO)
    const trailingWidth = hasTrailingControl ? ThemeConstants.TOUCH_TARGET_SM + ThemeConstants.SPACE_SM : 0
    const viewportWidth = this.libraryViewportWidth() || gridFallbackContainerWidth()
    const textWidth = viewportWidth - 2 * ThemeConstants.SPACE_MD - this.libraryListCoverWidth() -
      2 * ThemeConstants.SPACE_SM - nativeInset - trailingWidth
    return Math.max(0, Math.min(targetInset - nativeInset, textWidth - LIBRARY_LIST_TEXT_MIN_WIDTH))
  }

  @Builder
  private LibraryListText(readCard: () => ComicCoverInfo, pane: LibraryCategoryPane | undefined, row: RepeatItem<Comic>) {
    // CURRENT_STATUS LIBRARY_LIST_CARD_LAYOUT: the former 60/68/78vp covers
    // cramped the text and even the largest was smaller than Continue Reading.
    // Give all three sizes real cover space and clear title/metadata leading.
    // Text still stays inside the cover height; native priorities hide optional
    // rows as a whole. Keep the original HDS insets and interaction surface.
    Column({ space: ThemeConstants.SPACE_XS }) {
      Text(readCard().title)
        .id(this.rowLayoutId(row, pane) + ':title')
        .attributeModifier(this.gridMotion.part(this.rowLayoutId(row, pane), 'title'))
        .fontSize(ThemeConstants.FONT_SIZE_TITLE)
        .lineHeight(ThemeConstants.LINE_HEIGHT_LIST_TITLE)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.gridMotion.captionOnCover(this.rowLayoutId(row, pane), false) ?
          Color.White : ThemeConstants.TEXT_PRIMARY)
        .maxLines(2)
        .wordBreak(WordBreak.BREAK_WORD)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .displayPriority(5)
      if (this.listDetails(readCard()).authorText.length > 0 || this.listDetails(readCard()).status.length > 0) {
        Row({ space: ThemeConstants.SPACE_SM }) {
          if (this.listDetails(readCard()).status.length > 0) {
            MangaStatusBadge({ status: this.listDetails(readCard()).status, presentation: 'inline' })
              .flexShrink(0)
          }
          if (this.listDetails(readCard()).authorText.length > 0) {
            Text(this.listDetails(readCard()).authorText)
              .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
              .lineHeight(ThemeConstants.LINE_HEIGHT_CAPTION)
              .fontColor(ThemeConstants.TEXT_SECONDARY)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
          }
        }
        .width('100%')
        .displayPriority(2)
        .attributeModifier(this.gridMotion.part(this.rowLayoutId(row, pane), 'extra'))
      }
      Row({ space: ThemeConstants.SPACE_SM }) {
        Text(this.listDetails(readCard()).readingText)
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .lineHeight(ThemeConstants.LINE_HEIGHT_CAPTION)
          .fontColor(ThemeConstants.TEXT_PRIMARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        if (this.listDetails(readCard()).pageText.length > 0) {
          Text(this.listDetails(readCard()).pageText)
            .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
            .lineHeight(ThemeConstants.LINE_HEIGHT_CAPTION)
            .fontColor(ThemeConstants.TEXT_SECONDARY)
            .maxLines(1)
            .flexShrink(0)
        }
      }
      .width('100%')
      .displayPriority(3)
      .attributeModifier(this.gridMotion.part(this.rowLayoutId(row, pane), 'extra'))
      Row({ space: ThemeConstants.SPACE_XS }) {
        if (this.listDetails(readCard()).chapterText.length > 0) {
          Text(this.listDetails(readCard()).chapterText)
            .id(this.rowLayoutId(row, pane) + ':chapters')
            .attributeModifier(this.gridMotion.part(this.rowLayoutId(row, pane), 'chapters'))
            .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
            .lineHeight(ThemeConstants.LINE_HEIGHT_CAPTION)
            .fontColor(this.gridMotion.captionOnCover(this.rowLayoutId(row, pane), false) ?
              '#D9FFFFFF' : ThemeConstants.TEXT_SECONDARY)
            .maxLines(1)
            .flexShrink(0)
        }
        if (this.listDetails(readCard()).unreadText.length > 0) {
          if (this.listDetails(readCard()).chapterText.length > 0) {
            Text('·')
              .attributeModifier(this.gridMotion.part(this.rowLayoutId(row, pane), 'extra'))
              .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
              .lineHeight(ThemeConstants.LINE_HEIGHT_CAPTION)
              .fontColor(ThemeConstants.TEXT_TERTIARY)
          }
          Text(this.listDetails(readCard()).unreadText)
            .attributeModifier(this.gridMotion.part(this.rowLayoutId(row, pane), 'extra'))
            .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
            .lineHeight(ThemeConstants.LINE_HEIGHT_CAPTION)
            .fontWeight(FontWeight.Medium)
            .fontColor(ThemeConstants.BRAND_PRIMARY)
            .maxLines(1)
            .flexShrink(0)
        }
        Text(this.listDetails(readCard()).sourceName)
          .attributeModifier(this.gridMotion.part(this.rowLayoutId(row, pane), 'extra'))
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .lineHeight(ThemeConstants.LINE_HEIGHT_CAPTION)
          .fontColor(ThemeConstants.TEXT_SECONDARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .textAlign(TextAlign.End)
          .layoutWeight(1)
      }
      .width('100%')
      .displayPriority(4)
      if (this.showLibraryBadges && (readCard().categoryLabels?.length ?? 0) > 0) {
        Text(readCard().categoryLabels?.join(' · ') ?? '')
          .id(this.rowLayoutId(row, pane) + ':categories')
          .attributeModifier(this.gridMotion.part(this.rowLayoutId(row, pane), 'categories'))
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .lineHeight(ThemeConstants.LINE_HEIGHT_CAPTION)
          .fontColor(ThemeConstants.TEXT_TERTIARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .displayPriority(1)
      }
    }
    .width('100%')
    .padding({ right: this.libraryListTextEndPadding(this.selectionControls.visible || this.canRemoveComic(readCard().id)) })
    .height(this.libraryListCoverHeight(this.rowDensity(pane, row)))
    .constraintSize({ maxHeight: this.libraryListCoverHeight(this.rowDensity(pane, row)) })
    .justifyContent(FlexAlign.SpaceBetween)
    .alignItems(HorizontalAlign.Start)
    .clip(!this.gridMotion.movingCard(this.rowLayoutId(row, pane)))
  }

  @Builder
  private LibraryListRow(readCard: () => ComicCoverInfo, pane: LibraryCategoryPane | undefined, row: RepeatItem<Comic>) {
    Row({ space: ThemeConstants.SPACE_SM }) {
      ConciseListRow({
        title: readCard().title,
        subtitle: this.listRowSubtitle(readCard()),
        textBuilderParam: () => { this.LibraryListText(readCard, pane, row) },
        showChevron: false,
        prefixActsAsLeading: true,
        isEnabled: !this.selectionMode || this.canSelectComic(readCard().id),
        action: () => {
          this.handleComicClick(readCard().id)
        },
        prefixBuilderParam: () => {
          this.LibraryListCover(readCard, pane, row)
        },
      })
        .layoutWeight(1)
        .onTouch((event: TouchEvent) => {
          this.handleComicTouch(readCard().id, event)
        })
        .priorityGesture(GestureGroup(GestureMode.Exclusive,
          LongPressGesture({ fingers: 1, repeat: false, duration: 500 })
            .onAction(() => {
              this.enterSelectionMode(readCard().id, true)
            }),
          TapGesture()
            .onAction(() => {
              this.handleComicClick(readCard().id)
            })
        ))

      if (this.selectionControls.visible) {
        this.ComicSelectionCheckbox({ comic: readCard(), onCover: false,
          layoutId: this.rowLayoutId(row, pane) })
      } else if (this.canRemoveComic(readCard().id)) {
        KomaIconButton({
          icon: $r('sys.symbol.ellipsis_circle'),
          kind: 'ghost',
          controlSize: ThemeConstants.TOUCH_TARGET_SM,
          iconSize: ThemeConstants.FONT_SIZE_H3,
          action: () => {
            if (!this.selectionMode) this.comicActionMenuKey = this.detailCardId('list', readCard().id, pane)
          },
        })
          .id(this.rowLayoutId(row, pane) + ':action')
          .transition(TransitionEffect.OPACITY)
          .attributeModifier(this.gridMotion.part(this.rowLayoutId(row, pane), 'action'))
          .bindMenu(this.comicActionMenuKey === this.detailCardId('list', readCard().id, pane),
            this.ComicActionMenu({ comic: readCard() }), komaMenuOptions({
            placement: Placement.BottomRight,
            onDisappear: () => {
              if (this.comicActionMenuKey === this.detailCardId('list', readCard().id, pane)) {
                this.comicActionMenuKey = ''
              }
            },
          }))
      }
    }
    .width('100%')
    .id(this.detailCardId('list', readCard().id, pane))
    .opacity(this.detailTransition.hidesSource(this.detailCardId('list', readCard().id, pane)) ? 0 : 1)
    // The native row owns its content insets and press surface. Extra outer
    // padding would leave unpressed bands above and below this separate card.
    .borderRadius(ThemeConstants.LIST_ROW_RADIUS)
    .backgroundColor(this.gridMotion.background(this.rowLayoutId(row, pane),
      this.selectionControls.checked(readCard().id, this.selectedIds) ? ThemeConstants.SOFT_TINT : ThemeConstants.CARD))
    .alignItems(VerticalAlign.Center)
  }

  private applyFilterPreferences(preferencesValue: LibraryFilterPreferences): boolean {
    // A restored preference never grants access to a private category.
    this.independentPrivateShelf = preferencesValue.independentPrivateShelf
    if (!this.privateShelf && this.independentPrivateShelf && !this.privacy.independentShelfOpen &&
      this.privacy.categoryId.length > 0) this.privacy.leaveCategory()
    const authenticatedCategory = !this.independentPrivateShelf && !this.privacy.independentShelfOpen ?
      this.privacy.categoryId : ''
    const category = this.privateShelf ? this.privacy.categoryId : authenticatedCategory.length > 0 ? authenticatedCategory :
      this.privateCategoryIds.has(preferencesValue.category) ? 'all' : preferencesValue.category
    const projectionChanged = this.defaultSort.sortBy !== preferencesValue.sortBy ||
      this.defaultSort.sortDirection !== preferencesValue.sortDirection ||
      this.defaultSort.sortConfigured !== preferencesValue.sortConfigured ||
      this.filterCategory !== category || (!this.privateShelf &&
        (this.filterSource !== preferencesValue.source || this.filterReadState !== preferencesValue.readState ||
          this.filterAvailability !== preferencesValue.availability || this.filterMetadataStatus !== preferencesValue.metadataStatus))
    this.defaultSort = preferencesValue
    if (this.layoutMode !== preferencesValue.layoutMode) {
      this.gridMotion.reset()
      this.layoutMode = preferencesValue.layoutMode
      this.modernHeaderReady = false
    }
    this.viewMode = preferencesValue.viewMode
    this.listDensity = preferencesValue.listDensity
    this.gridSpacing = preferencesValue.gridSpacing
    this.showLibraryBadges = preferencesValue.showBadges
    this.showLibraryChapterCount = preferencesValue.showChapterCount
    this.showLibraryUncategorized = preferencesValue.showUncategorized
    this.randomReadingMode = preferencesValue.randomReadingMode
    this.showContinueReadingCard = preferencesValue.showContinueReadingCard
    this.filterCategory = category
    if (!this.privateShelf) {
      this.filterSource = preferencesValue.source
      this.filterReadState = preferencesValue.readState
      this.filterAvailability = preferencesValue.availability
      this.filterMetadataStatus = preferencesValue.metadataStatus
    }
    console.info(
      `[Library] step=filter_restored sortBy=${this.sortBy} viewMode=${this.viewMode} listDensity=${this.listDensity} showBadges=${this.showLibraryBadges} source=${this.filterSource} readState=${this.filterReadState} category=${this.filterCategory} availability=${this.filterAvailability} metadataStatus=${this.filterMetadataStatus}`
    )
    return projectionChanged
  }

  private async recoverFilterPreferencesAfterSave(): Promise<void> {
    const revision = this.filterPreferencesMutationRevision
    const restoreEpoch = this.filterPreferencesRestoreEpoch
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      const value = await (this.host?.filters ?? new LibraryFilterStore(context)).load()
      if (revision !== this.filterPreferencesMutationRevision || restoreEpoch !== this.filterPreferencesRestoreEpoch) return
      this.applyFilterPreferences(value)
      this.refreshDisplayedSnapshotFromStore()
    } catch (_error) {
      console.info('[Library] step=filter_restore_failed reason=filter_save_recovery')
    }
  }

  private restoreInitialFilterPreferences(): void {
    this.loadedLibraryPreferencesRevision = this.libraryPageUpdates.preferencesRevision
    this.filterPreferencesRestoreEpoch += 1
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      this.applyFilterPreferences((this.host?.filters ?? new LibraryFilterStore(context)).loadSync())
    } catch (error) {
      void error
      // Keep the existing asynchronous recovery if the initial read fails.
      this.beginFilterPreferencesRestore()
    }
  }

  aboutToAppear(): void {
    // The shared header scroll consumes upward movement before a modern pane.
    this.modernGridModifier.nestedScroll({
      scrollForward: NestedScrollMode.PARENT_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST,
    })
    if (this.host) {
      this.privacy = new LibraryPrivacyState()
      this.coverLayout = this.host.filters.layout
    } else {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      const refreshSmart = (): void => { if (this.selectedSmartCategory() !== undefined) this.refreshDisplayedSnapshotFromStore() }
      this.smartSubscriptions = [OfflineDownloadRuntime.subscribe(komaRuntimeStorageKey(context), (signal) => {
        if (signal !== 'change' || !this.active || !this.rootNavigation.visible) return
        // Completion and removal can change membership without a shelf edit.
        // A page-by-page progress notification cannot change availability.
        if (this.filterAvailability !== 'all') this.refreshDisplayedSnapshotFromStore()
        else refreshSmart()
      }),
        new TrackerPreferencesStore(context).subscribeMappings(refreshSmart)]
    }
    this.restoreInitialFilterPreferences()
    this.syncDisplayedSnapshotFromProps()
    this.updateResumeCards()
    this.updateGridRows()
    this.publishTitleBar()
    if (this.layoutMode === 'modern') this.syncModernHeader()
  }

  aboutToDisappear(): void {
    this.host?.cancelBatch()
    this.resumeMotion.cancel()
    this.countMotion.cancel()
    this.gridMotion.reset()
    this.gridUpdateGeneration++
    this.smartSubscriptions.forEach((unsubscribe: () => void): void => { unsubscribe() })
    this.smartSubscriptions = []
    this.closeTitleMenu()
  }

  onBackPress(): boolean {
    if (this.categoryEditorShown) {
      this.categoryEditorShown = false
      return true
    }
    if (this.selectionMode) {
      this.exitSelectionMode()
      return true
    }
    return false
  }

  @Builder
  private LibraryListSurface() {
      SecondaryListScaffold({
        scroller: this.libraryScroller,
        onDidScroll: (offset: number, state: ScrollState): void => { this.onLibraryScroll(offset, state) },
        onVisibleContentChange: (start: VisibleListContentInfo): void => { this.firstVisible = start.itemIndexInGroup ?? 0 },
        scrollEnabled: this.scrollEnabled,
        alwaysEnableEdgeSpring: this.pullRefreshController.nativeSpringEnabled,
        listSpace: this.simpleCategoryEmpty ? 0 :
          (this.viewMode === 'list' ? ThemeConstants.SPACE_SM : ThemeConstants.SPACE_LG),
        horizontalPadding: this.viewMode === 'list' ? ThemeConstants.SPACE_MD : this.libraryHorizontalInset(),
        contentClipMode: this.gridMotion.cardClipMode(this.libraryScroller),
        bottomPadding: this.simpleCategoryEmpty ? 0 : ThemeConstants.SPACE_XL,
        floatingTabTailPadding: this.simpleCategoryEmpty ? 0 : this.shelfTailClearance,
      }) {
        if (this.simpleCategoryEmpty) {
          ListItem() { this.SimpleEmptyContent() }
        } else if (!this.lockedCategoryWorks() && this.isProjectionPending()) {
          ListItem() {
            this.LibraryProjectionLoading()
          }
        } else if (this.hasLibraryContent) {
          if (this.layoutMode === 'simple') {
            if (this.resumeCards.length > 0) {
              ListItem() {
                this.LibraryContinueReadingCard(this.viewMode === 'list')
              }
            }
            ListItem() {
              this.LibraryViewControls()
            }
          }

          if (this.lockedCategoryWorks()) {
            ListItem() {
              this.LibraryUnlockWorks()
            }
          } else if (this.hasVisibleLibraryContent) {
            ListItemGroup({ space: this.libraryListSpace() }) {
              this.LibraryListRows(undefined)
            }
            .width('100%')
          } else {
            ListItem() {
              this.EmptyFilteredLibrary()
            }
          }
        } else {
          if (this.layoutMode === 'simple') {
            ListItem() {
              this.CategorySelector()
            }
          }
          ListItem() {
            if (this.lockedCategoryWorks()) {
              this.LibraryUnlockWorks()
            } else {
              this.EmptyFilteredLibrary()
            }
          }
        }
      }
  }

  private usesLibraryGrid(): boolean {
    return this.viewMode !== 'list' && this.hasLibraryContent &&
      (this.lockedCategoryWorks() || !this.isProjectionPending() && this.hasVisibleLibraryContent)
  }

  @Builder
  private ModernListPane(pane: LibraryCategoryPane) {
    SecondaryListScaffold({
      scroller: pane.scroller,
      onVisibleContentChange: (start: VisibleListContentInfo): void => { pane.firstVisible = start.itemIndexInGroup ?? 0 },
      onListAttach: (): void => { this.attachModernPaneList(pane, true) },
      onListDetach: (): void => { this.detachModernPaneList(pane, true) },
      // This list is replaced on a grid swap. Its first visible index can
      // change before the scroll position is ready and is not a user drag.
      onScrollMovement: (_delta: number, offset: number, state: ScrollState): void => {
        this.paneScrolled(pane, offset, state)
      },
      onScrollStop: (): void => {
        if (pane === this.activeModernPane && !pane.restoring) {
          this.modernHeader.settle(this.getUIContext(), this.shelfStatusInset())
        }
      },
      scrollEnabled: this.scrollEnabled,
      alwaysEnableEdgeSpring: false,
      reserveTitleBar: false,
      includeTopSafeArea: false,
      nestedScrollOptions: { scrollForward: NestedScrollMode.PARENT_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST },
      listSpace: ThemeConstants.SPACE_SM,
      horizontalPadding: ThemeConstants.SPACE_MD,
      contentClipMode: ContentClipMode.BOUNDARY,
      surfaceColor: Color.Transparent,
      bottomPadding: ThemeConstants.SPACE_XL,
      floatingTabTailPadding: this.shelfTailClearance,
      deferPrefetch: !pane.current,
    }) {
      ListItemGroup({ header: this.ModernPaneLeadSpace(), space: this.libraryListSpace() }) {
        if (pane.projection !== undefined && !this.paneLocked(pane) && pane.projection.comics.length > 0) {
          this.LibraryListRows(pane)
        } else {
          ListItem() { this.ModernPaneState(pane) }
        }
      }
      .width('100%')
      .clip(false)
    }
  }

  @Builder
  private ModernPaneFade(pane: LibraryCategoryPane) {
    // Match the shelf surface at the viewport's top, leaving the bottom
    // edge and the docked system material out of the effect.
    Column()
      .width('100%')
      .height(this.modernPaneEdgeFade(pane))
      .position({ left: 0, top: this.modernPaneTopPadding(pane) })
      .linearGradient({ direction: GradientDirection.Bottom,
        colors: [[ThemeConstants.BG_SUB, 0], [this.modernPaneFadeEnd(), 1]] })
      .zIndex(1)
      .hitTestBehavior(HitTestMode.None)
      .accessibilityLevel('no')
  }

  @Builder
  private ModernPagerContent() {
      Swiper(this.modernPager) {
        ForEach(this.modernPanes, (pane: LibraryCategoryPane, index: number) => {
          Stack({ alignContent: Alignment.TopStart }) {
            if (pane.current || Math.abs(index - this.modernWarmIndex) <= 1 ||
              pane === this.modernDockPage || this.retiringModernGrids.includes(pane)) {
              Stack() {
                Stack() {
                  if (this.viewMode === 'list') this.ModernListPane(pane)
                  else this.LibraryGrid(pane)
                }
                .width('100%').height('100%')
                .attributeModifier(new LibraryPaneBlurModifier(
                  LIBRARY_PANE_EDGE_BLUR_PX * this.modernPaneSeparation, this.modernPaneBlur(pane)))
              }
              .width('100%').height('100%')
              .padding({ top: this.modernPaneTopPadding(pane) })
              if (this.modernPaneEdgeFade(pane) > 0) this.ModernPaneFade(pane)
            }
          }
          .width('100%').height('100%')
          .accessibilityLevel(pane.current ? 'auto' : 'no-hide-descendants')
        }, (pane: LibraryCategoryPane): string => pane.id)
      }
      .id('library-modern-category-pages')
      // Keep the pager and outer scroll viewport in the same layout pass (#379).
      .width('100%').height('100%')
      .onSizeChange((_old: SizeOptions, size: SizeOptions): void => {
        this.modernPagerHeight = Number(size.height)
      })
      .margin({ top: -this.modernPaneHeadroom() })
      .index(this.modernPagerIndex)
      .indicator(false).loop(false)
      .duration(LIBRARY_CATEGORY_PAGE_DURATION)
      // The neighboring projection is already prepared in warmModernNeighbors.
      // Retain the native list cache without pre-rendering its cover viewport
      // during the active page's first paint or vertical scroll. A chip jump still
      // lays out the explicit destination before its existing dock animation.
      .cachedCount(this.modernDockPage === undefined ? 1 :
        Math.max(1, Math.abs(this.modernPagerIndex - this.modernCategoryIndex(this.modernDockPage.id))),
      this.modernDockPage !== undefined || this.modernIdleLayout)
      .disableSwipe(this.selectionMode || this.movingToPrivatePane)
      .onAppear(() => { this.modernPagerMounted = true; this.warmModernNeighbors() })
      .onDisAppear(() => {
        this.modernPagerMounted = false
        this.modernIdleRequest++
        this.modernDeferredNeighbor = undefined
        this.modernIdleLayout = false
        this.modernDocking = false
        this.modernPageAnimating = false
        this.modernDockPage = undefined
        this.modernSwipeOrigin = undefined
      })
      .onAnimationStart((_index: number, target: number): void => {
        this.modernPageAnimating = true
        const pane = this.modernPanes[target]
        if (pane !== undefined && !this.paneLocked(pane)) this.modernHeader.selectCategory(pane.id)
      })
      .onChange((index: number): void => { void this.commitModernPage(index) })
      .onGestureSwipe((index: number): void => {
        if (this.modernSwipeOrigin === undefined) this.modernSwipeOrigin = index
        if (this.modernDockPage !== undefined) {
          this.modernSelectionIntent++
          this.modernDockPage = undefined
        }
      })
      .onAnimationEnd((index: number): void => { this.onModernPageAnimationEnd(index) })
  }

  @Builder
  private ModernSharedFeed() {
    Scroll(this.modernOuterScroller) {
      Column() {
        Blank().width('100%').height(this.shelfTitleInset())
        this.ModernCarousel()
        Blank().width('100%').height(LIBRARY_RAIL_HEIGHT + MODERN_BODY_GAP)
        this.ModernPagerContent()
      }.width('100%')
    }
    .id('library-modern-shared-scroll')
    .transition(TransitionEffect.OPACITY)
    .width('100%').height('100%')
    .clipContent(ContentClipMode.BOUNDARY)
    .scrollBar(BarState.Off)
    .enableScrollInteraction(this.scrollEnabled)
    .edgeEffect(this.pullRefreshController.nativeSpringEnabled ? EdgeEffect.Spring : EdgeEffect.None, { alwaysEnabled: true })
    .onAppear((): void => { this.modernOuterMounted = true })
    .onDisAppear((): void => {
      this.modernOuterMounted = false
      this.modernOuterOffset = 0
      this.updateModernPaneSeparation()
    })
    .onDidScroll((_offset: number, state: ScrollState): void => {
      const offset = this.modernOuterScroller.currentOffset().yOffset
      const dock = this.modernHeader.dockTarget()
      // Pixel rounding can leave the outer Scroll short of the nominal header height.
      // Only its actual end completes docking, for both glass and reverse-drag reveal.
      this.modernOuterOffset = offset > 0 && offset < dock && this.modernOuterScroller.isAtEnd() ? dock : offset
      this.updateModernPaneSeparation()
      this.onModernScroll(state)
    })
    .onScrollStop((): void => { this.onModernOuterScrollStop() })
  }

  private modernPaneHeadroom(): number {
    // Cancel the full lead space on the pager itself. The two rows are
    // floating controls and must not add another stop to the outer scroll.
    return this.shelfStatusInset() + LIBRARY_RAIL_HEIGHT + MODERN_BODY_GAP
  }

  private refreshCurrentCategory(): Promise<void> {
    const id = this.filterCategory
    if (id === 'all') return this.onRefresh()
    if (this.privateCategoryIds.has(id) && this.privacy.visibleCategoryId !== id) return Promise.resolve()
    const smart = this.selectedSmartCategory()
    const visible = this.libraryStore.listShelfSummaries(smart === undefined ? id : 'all')
      .filter((comic: Comic): boolean => showLibraryComic(comic, this.privateCategoryIds, id))
    if (smart !== undefined) this.prepareShelfReadingFacts(visible)
    const members = this.filterSmartCategoryComics(visible, smart)
    return this.onRefresh({ id, workIds: new Set<string>(members.map((comic: Comic): string => comic.id)) })
  }

  build() {
    Column() {
      Stack({ alignContent: Alignment.TopStart }) {
      PullRefresh({
        scroller: this.layoutMode === 'modern' ? this.modernOuterScroller : this.libraryScroller,
        controller: this.pullRefreshController,
        indicatorTop: this.shelfStatusInset() + ThemeConstants.TITLE_BAR_HEIGHT / 2,
        onRefresh: async (): Promise<void> => { await this.refreshCurrentCategory() },
        onScrollEnableChange: (enabled: boolean): void => { this.scrollEnabled = enabled },
        onTopPullOffsetChange: (offset: number): void => {
          if (this.layoutMode === 'modern') this.modernHeader.pullOffset = offset
        },
      }) {
        if (this.layoutMode === 'modern') {
          this.ModernSharedFeed()
        } else {
          Stack() {
            if (this.usesLibraryGrid()) {
              this.LibraryGrid(undefined)
            } else {
              this.LibraryListSurface()
            }
          }
          .width('100%').height('100%')
          .transition(TransitionEffect.OPACITY)
        }
      }
      if (this.host && this.selectionMode && !this.hostedProgress) {
        KomaSelectionToolbar({ actions: this.hostedSelectionActions, bottomInset: this.layoutSafeArea.bottomAvoidHeight })
      }
      }
      .width('100%').height('100%')
      .bindSheet($$this.filtersShown, this.LibraryFiltersSheet, komaSheetOptions({
        detents: [SheetSize.MEDIUM, SheetSize.LARGE],
        showClose: false,
        enableOutsideInteractive: false,
        scrollSizeMode: ScrollSizeMode.CONTINUOUS,
        enableFloatingDragBar: true,
        onDisappear: () => {
          this.closeFilterSheet()
          this.showShelfChoice()
        },
      }))
    }
    .width('100%')
    .height('100%')
    .backgroundColor(ThemeConstants.BG_SUB)
    .id(this.detailTransitionScope)
    .scale({
      x: this.detailTransition.seamlessSourceScale(this.detailTransitionScope),
      y: this.detailTransition.seamlessSourceScale(this.detailTransitionScope),
      centerX: '50%', centerY: '50%',
    })
    .brightness(this.detailTransition.seamlessSourceBrightness(this.detailTransitionScope))
    // The source snapshot already draws the shelf cards outside the expanding
    // window. Skip the covered live cards while HDS keeps painting its mini bar.
    .opacity(this.detailTransition.seamlessOpeningUsesSourceSnapshot(this.detailTransitionSurfaceId()) ? 0 : 1)
    .bindSheet($$this.categoryEditorShown, this.CategoryEditor, libraryCategoryPickerSheetOptions())
    .onAreaChange((_old: Area, next: Area) => {
      this.containerWidth = next.width as number
      this.containerHeight = next.height as number
    })
  }
}
