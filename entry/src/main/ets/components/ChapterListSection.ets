import { RouterHelper } from '../common/RouterHelper'
import { playLongPressHaptic } from '../utils/LongPressHaptic'
import { komaContextMenuOptions, komaMenuOptions } from '../theme/KomaPopupOptions'
import { AppStrings } from '../i18n/AppStrings'
import { connectLanguageState, LanguageState } from '../state/LanguageState'
import { connectLibraryCoverLayout } from '../state/LibraryCoverLayoutState'
import { LibraryContentMotion, SelectionControls } from '../state/LibraryMotion'
import { LibraryGridMotion, removeRetainedKeys } from '../state/LibraryGridMotion'
import { KomaActionButton } from './ui/KomaActionButton'
import { KomaEmptyState } from './ui/KomaEmptyState'
import { KomaMenuChip } from './ui/KomaMenuChip'
import { KomaModalScaffold, komaModalSheetOptions } from './KomaModalScaffold'
import { ConciseListRow, conciseCardOptions } from './ui/ConciseListRow'
import { GroupedListSection, ListDivider, SectionHeader } from './ui/GroupedListSection'
import { KomaRollingNumber } from './ui/KomaRollingNumber'
import { ChapterChoiceText } from './ui/KomaChangingText'
import { ChapterSortBasis, ChapterSortDirection, MangaChapterDownloadStatus, MangaChapterItem } from '../model/MangaDetailModels'
import { KomaChipSize, komaTagWidth } from '../theme/KomaChipSize'
import { ThemeConstants } from '../theme/ThemeConstants'
import { common } from '@kit.AbilityKit'
import { LengthMetrics, UIContext, UIUtils } from '@kit.ArkUI'
import { HdsListItemCard, SuffixCustomBuilder, TextStyleMode } from '@kit.UIDesignKit'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { ChapterListPreferencesStore, ChapterReadFilter } from '../model/ChapterListPreferencesStore'
import { ChapterSortPolicy, compareChapterSort } from '../model/ChapterSortOrder'
import { chapterCategoryLabel, chapterEditionLabel } from '../model/ChapterOrderWorkbenchState'
import { ChapterCategory, ChapterEdition, ChapterMetadataFilter, defaultSkipAutoContinue, ReaderChapterOrder, filterChapterMetadata, previousUnreadChapterIds,
  projectReaderChapterOrder } from '../model/ReaderChapterSequence'
import { sourceCatalogDirection } from '../model/SourceChapterChronology'
import type { SourceChapterOrder } from '../sourceRuntime/SourceChapterOrder'
export { ChapterReadFilter } from '../model/ChapterListPreferencesStore'

const CHAPTER_MENU_HOLD_MS: number = 380
// The funnel has a smaller ink box than the adjacent native AI glyph.
const CHAPTER_FILTER_ICON_SIZE: number = ThemeConstants.FONT_SIZE_META
const CHAPTER_FILTER_CATEGORIES: ChapterCategory[] = ['main', 'prequel', 'extra', 'volume_extra', 'preview',
  'notice', 'celebration']
const CHAPTER_FILTER_EDITIONS: ChapterEdition[] = ['serial', 'tankobon', 'other']

type ChapterBookmarkFilter = 'all' | 'bookmarked' | 'unbookmarked'
type ChapterFilterKind = 'reading' | 'bookmark' | 'category' | 'edition' | 'language' | 'group'

interface ChapterFilterOption {
  value: string
  label: string
}

interface ChapterFilterDimension {
  kind: ChapterFilterKind
  title: string
  options: ChapterFilterOption[]
}

interface ConfirmedChapterFilterCatalog {
  comicId: string
  categories: ChapterCategory[]
  editions: ChapterEdition[]
  chapterIds: Set<string>
  order?: ReaderChapterOrder
}

interface ChapterFilterTag {
  generation: number
  kind: ChapterFilterKind
  value: string
  label: string
}

interface ChapterOrganizationBadge {
  label: string
  ink: ResourceColor
  fill: ResourceColor
}

function s(name: string): string {
  return AppStrings.get(name)
}

interface ChapterVariantOptions {
  languages: string[]
  groups: string[]
}

export enum ChapterBatchDownloadMode {
  FAILED_ONLY = 'failed_only',
  NOT_DOWNLOADED = 'not_downloaded',
}

export enum ChapterBatchScope {
  FILTERED = 'filtered',
  SELECTED = 'selected',
  PREVIOUS = 'previous',
}

@ObservedV2
class ChapterDownloadProgressText {
  @Trace text: string = ''
}

// One presentation state per detail route, shared by both width layouts.
@ObservedV2
export class ChapterListPresentation implements ChapterMetadataFilter {
  comicId: string | undefined = undefined
  @Trace sortBasis: ChapterSortBasis = ChapterSortBasis.SOURCE_ORDER
  @Trace sortDirection: ChapterSortDirection = ChapterSortDirection.FORWARD
  @Trace readFilter: ChapterReadFilter = ChapterReadFilter.ALL
  @Trace languageFilter: string = ''
  @Trace groupFilter: string = ''
  @Trace editionFilter: ChapterEdition | '' = ''
  // Local organization facets are route-local. Reading already resolves confirmed
  // organization separately, and still consumes the existing language/group preference.
  @Trace categoryFilters: ChapterCategory[] = []
  @Trace confirmedFilterCatalog: ConfirmedChapterFilterCatalog | undefined = undefined
  @Trace bookmarkFilter: ChapterBookmarkFilter = 'all'
  @Trace selectionMode: boolean = false
  readonly selectionControls = new SelectionControls()
  @Trace selectedChapterIds: Set<string> = new Set<string>()

  private readonly downloadProgress = new Map<string, ChapterDownloadProgressText>()

  private chapterDownloadProgress(chapterId: string): ChapterDownloadProgressText {
    let progress = this.downloadProgress.get(chapterId)
    if (progress === undefined) {
      progress = new ChapterDownloadProgressText()
      this.downloadProgress.set(chapterId, progress)
    }
    return progress
  }

  showDownloadProgress(chapterId: string, text: string): void {
    this.chapterDownloadProgress(chapterId).text = text
  }

  liveDownloadProgress(chapterId: string): string {
    return this.chapterDownloadProgress(chapterId).text
  }

  setSelectionMode(enabled: boolean, ui?: UIContext): void {
    const changed = enabled !== this.selectionMode
    this.selectionMode = enabled
    this.selectionControls.show(enabled, this.selectedChapterIds, changed ? ui : undefined)
    this.selectedChapterIds = new Set<string>()
  }
}

const CHAPTER_ACTION_SYMBOL_SIZE: number = 18

@ComponentV2
export struct ChapterListSection {
  @Param comicId: string = ''
  @Param archiveBusy: boolean = false
  @Param chapters: MangaChapterItem[] = []
  @Param catalogResolved: boolean = false
  @Param sourceOrder: SourceChapterOrder | undefined = undefined
  @Param chapterOrderAvailable: boolean = false
  @Param confirmedOrder?: ReaderChapterOrder = undefined
  @Event onEditChapterOrder: () => void = () => {}
  @Event onChapterFiltersDismissed: () => void = () => {}
  @Local private languageState: LanguageState = connectLanguageState()
  @Param presentation: ChapterListPresentation = new ChapterListPresentation()
  @Param scroller: ListScroller = new ListScroller()
  @Param groupIndex: number = 0
  @Event firstVisibleChapter: () => number = (): number => -1
  @Local private displayedChapters: MangaChapterItem[] = []
  private displayedComicId: string = ''
  @Local private filtersShown: boolean = false
  @Local private toolbarWidth: number = 0
  @Local private filterSheetWidth: number = 0
  private readonly rowMotion: LibraryGridMotion = new LibraryGridMotion()
  private readonly ratioMotion: LibraryContentMotion = new LibraryContentMotion()
  private ratioTarget: boolean = false
  @Local private ratioSpace: boolean = false
  @Local private ratioVisible: boolean = false
  private readonly headerMotion: LibraryContentMotion = new LibraryContentMotion()
  // A restored or refreshed catalog can also change these labels. Only a
  // toolbar action has a previous on-screen word or digit to animate from.
  @Local private toolbarAction: number = 0
  private readonly emptyMotion: LibraryContentMotion = new LibraryContentMotion()
  private headerCatalog?: MangaChapterItem[]
  // Keep a separate generation per facet (per value for category). A removed
  // unread chip cannot acquire the next unread chip's callback on reversal.
  @Local private tagGenerations: Map<string, number> = new Map()
  @Local private drawnTags: ChapterFilterTag[] = []
  @Local private drawnMatches: number = 0
  @Local private drawnTotal: number = 0
  @Local private readStateMenuChapterId: string = ''
  @Local private downloadMenuChapterId: string = ''
  @Param downloadActionsAvailable: boolean = true
  // Local badges and download filters always describe files on this device.
  @Param serverWork: boolean = false
  @Param serverDownloads?: Map<string, boolean> = undefined
  @Param savedServerChapters?: Set<string> = undefined
  @Param serverDownloadable: boolean = false
  @Event onServerDownload: (id: string, remove: boolean) => void = () => {}
  @Event onDisplayOrderChange: (chapters: MangaChapterItem[]) => void = (_chapters: MangaChapterItem[]) => {}
  @Param chapterCommentsAvailable: boolean = false
  @Event onChapterComments: (chapterId: string, title: string) => void = (_id: string, _title: string) => {}
  @Event onOpenChapter: (chapterId: string) => void = (_chapterId: string) => {}
  @Event onRemoveChapterDownload: (chapterId: string, cancel: boolean) => void = (_id: string, _cancel: boolean) => {}
  @Event onDownloadChapter: (chapterId: string) => void = (_chapterId: string) => {}
  @Event onExportChapter: (chapterId: string, share: boolean) => void = (_chapterId: string, _share: boolean) => {}
  @Event onBookmarkChapter: (chapterId: string, bookmarked: boolean) => void = (_chapterId: string, _bookmarked: boolean) => {}
  @Event onMarkChapterReadState: (chapterId: string, isRead: boolean) => void =
    (_chapterId: string, _isRead: boolean) => {}
  @Event onMarkFilteredChaptersReadState: (chapterIds: string[], isRead: boolean, scope: ChapterBatchScope) => void =
    (_chapterIds: string[], _isRead: boolean, _scope: ChapterBatchScope) => {}

  @Computed
  private get sortedChapters(): MangaChapterItem[] {
    return this.sortedChapterList()
  }

  @Computed
  private get sortedChapterIds(): string[] {
    return this.sortedChapters.map((chapter: MangaChapterItem): string => chapter.id)
  }

  @Computed
  private get sortedChapterIdSet(): Set<string> {
    return new Set<string>(this.sortedChapterIds)
  }

  @Computed
  private get catalogDirection(): SourceChapterOrder | undefined {
    return sourceCatalogDirection(UIUtils.getTarget(this.chapters), this.sourceOrder)
  }

  @Computed
  private get defaultSortDirection(): ChapterSortDirection {
    // Match Mihon's newest-first list for a new work. Never guess a direction
    // for an undeclared legacy catalog; already saved preferences stay intact.
    return this.catalogDirection === 'oldest_first'
      ? ChapterSortDirection.REVERSE : ChapterSortDirection.FORWARD
  }

  /** Keep saved forward/reverse tokens as raw-array directions. Only the menu
   * translates them into chronological ascending/descending, preserving the
   * actual displayed chapters of existing preferences without a data migration.
   */
  private storageSortDirection(direction: ChapterSortDirection): ChapterSortDirection {
    if (this.presentation.sortBasis !== ChapterSortBasis.SOURCE_ORDER || this.catalogDirection !== 'newest_first') return direction
    return direction === ChapterSortDirection.FORWARD ? ChapterSortDirection.REVERSE : ChapterSortDirection.FORWARD
  }

  private reportDisplayOrder(): void {
    if (this.presentation.selectedChapterIds.size > 0) {
      const kept = this.selectedIdsInFilter()
      if (kept.length !== this.presentation.selectedChapterIds.size) {
        this.presentation.selectedChapterIds = new Set<string>(kept)
      }
    }
    // Share the list's own ordering with the route. Selection operations can
    // derive IDs on demand without copying the whole catalog on first layout.
    this.onDisplayOrderChange(this.sortedChapters)
  }

  private publishHeader(): void {
    this.drawnTags = this.activeFilterTags
    // Keep the last numerator while it fades out. Publishing the new total
    // here would roll the outgoing value before its slot has gone away.
    if (this.drawnTags.length > 0) this.drawnMatches = this.sortedChapters.length
    this.drawnTotal = this.chapters.length
  }

  // The numerator and localized separator always have their full width.
  // Move the total first on entry and last on exit. In particular, do not
  // reveal individual rolling digits during a first bind (200200 vs 200/200).
  private updateRatio(ui?: UIContext): void {
    const show = this.activeFilterCount > 0
    const visible = (): boolean => this.firstVisibleChapter() === 0
    if (!ui || !visible() || connectLibraryCoverLayout().layoutMotion === 'off') {
      this.ratioMotion.cancel()
      this.ratioTarget = show
      this.ratioSpace = show
      this.ratioVisible = show
      return
    }
    if (this.ratioTarget === show) return
    this.ratioTarget = show
    this.ratioMotion.update(ui, show ? 220 : 130, visible, (): void => {
      if (show) {
        this.drawnMatches = this.sortedChapters.length
        this.ratioSpace = true
      } else {
        this.ratioVisible = false
      }
    }, (): void => {
      this.ratioMotion.update(ui, show ? 130 : 220, visible, (): void => {
        this.ratioVisible = show
        this.ratioSpace = show
      })
    })
  }

  @Monitor('activeFilterTags', 'sortedChapters')
  private updateHeader(): void {
    const catalog = UIUtils.getTarget(this.chapters)
    const interactive = this.headerCatalog === catalog && this.displayedComicId === this.comicId
    this.headerCatalog = catalog
    this.updateRatio(interactive ? this.getUIContext() : undefined)
    if (this.drawnTotal === this.chapters.length &&
      (!this.activeFilterCount || this.drawnMatches === this.sortedChapters.length) &&
      UIUtils.getTarget(this.drawnTags) === UIUtils.getTarget(this.activeFilterTags)) {
      this.headerMotion.cancel()
      return
    }
    // The clipped strip and its natural footprint change in one layout pass.
    // A catalog replacement or a remounted header has no previous user gesture.
    this.headerMotion.update(interactive ? this.getUIContext() : undefined, 350,
      (): boolean => this.firstVisibleChapter() === 0, (): void => { this.publishHeader() })
  }

  // Selection, playback and persistence use sortedChapters immediately.
  // Keep only the rendered array at the old order until List has supplied
  // its actual row rectangles. Reuse never starts a new transition.
  @Monitor('sortedChapters')
  private displayChapterRows(): void {
    this.reportDisplayOrder()
    const next = UIUtils.getTarget(this.sortedChapters)
    const first = this.firstVisibleChapter()
    this.emptyMotion.cancel()
    if (this.displayedComicId !== this.comicId || first < 0) {
      this.rowMotion.reset()
      this.displayedComicId = this.comicId
      this.displayedChapters = next
      return
    }
    if (this.displayedChapters.length === 0 || next.length === 0) {
      // The empty item has no chapter id. Cross-fade the outgoing and incoming
      // slots together, without waiting for an empty virtual window to move.
      this.rowMotion.reset()
      this.emptyMotion.update(this.getUIContext(), 220, (): boolean => this.firstVisibleChapter() >= 0,
        (): void => { this.displayedChapters = next })
      return
    }
    if (next.length === this.displayedChapters.length &&
      next.every((chapter: MangaChapterItem, index: number): boolean => this.displayedChapters[index] === chapter)) {
      // A filter may match every chapter. Only the header changes the origin.
      this.rowMotion.cancelReorder()
      this.displayedChapters = next
      return
    }
    this.rowMotion.reorder(this.getUIContext(), {
      scroller: this.scroller,
      listGroup: (): number => this.groupIndex,
      itemCount: this.displayedChapters.length,
      motion: connectLibraryCoverLayout().layoutMotion,
      comicIdAt: (index: number): string | undefined => this.displayedChapters[index]?.id,
      removeRetained: removeRetainedKeys(next, (chapter: MangaChapterItem): string => chapter.id),
    }, first, (): number => {
      this.displayedChapters = next
      return next.length
    })
  }

  @Monitor('chapters', 'catalogResolved', 'confirmedOrder')
  private rebuildDataSource(): void {
    this.ensureMetadataFiltersAvailable()
    if (this.catalogResolved) {
      const categories = this.availableCategories
      const editions = this.availableEditions
      const chapterIds = new Set<string>()
      if (this.hasCategoryFilter || this.hasEditionFilter || this.presentation.categoryFilters.length > 0) {
        for (const chapter of this.chapters) chapterIds.add(chapter.id)
      }
      this.presentation.confirmedFilterCatalog = {
        comicId: this.comicId, categories, editions, chapterIds, order: this.confirmedOrder,
      }
      if (this.presentation.editionFilter &&
        (!this.hasEditionFilter || !editions.includes(this.presentation.editionFilter))) {
        this.retireTag('edition', this.presentation.editionFilter)
        this.presentation.editionFilter = ''
      }
      const kept = this.presentation.categoryFilters.filter((category: ChapterCategory): boolean =>
        categories.includes(category))
      if (kept.length !== this.presentation.categoryFilters.length) {
        for (const category of this.presentation.categoryFilters) {
          if (!kept.includes(category)) this.retireTag('category', category)
        }
        this.presentation.categoryFilters = kept
      }
    }
  }

  private selectedIdsInFilter(): string[] {
    return Array.from(new Set<string>(this.sortedChapterIds.filter((id: string): boolean =>
      this.presentation.selectedChapterIds.has(id))))
  }

  private runChapterRowAction(chapterId: string, action: () => void): void {
    // Rendered rows and open menus can outlive the current filter or mode.
    if (!this.presentation.selectionMode && this.sortedChapterIdSet.has(chapterId)) action()
  }

  private setChapterSelected(chapterId: string, selected: boolean): void {
    if (!this.presentation.selectionMode || !this.sortedChapterIdSet.has(chapterId) ||
      this.presentation.selectedChapterIds.has(chapterId) === selected) {
      return
    }
    const next = new Set<string>(this.presentation.selectedChapterIds)
    if (selected) {
      next.add(chapterId)
    } else {
      next.delete(chapterId)
    }
    this.presentation.selectedChapterIds = next
  }

  private sortedChapterList(): MangaChapterItem[] {
    const filtered = this.filteredChapterList()
    if (this.presentation.sortBasis === ChapterSortBasis.SOURCE_ORDER) {
      const order = this.confirmedOrder
      // Confirmed ranks use chronological order. Category-only saves keep
      // the original source array direction, including newest-first catalogs.
      if (order?.hasCustomSequence?.()) {
        const ordered = projectReaderChapterOrder(filtered, order, (chapter: MangaChapterItem): string => chapter.id)
        const newestFirst = this.storageSortDirection(this.presentation.sortDirection) === ChapterSortDirection.REVERSE
        return newestFirst ? ordered.slice().reverse() : ordered
      }
      if (this.presentation.sortDirection === ChapterSortDirection.FORWARD) return filtered
    }
    const sorted = filtered === this.chapters ? UIUtils.getTarget(filtered).slice() : filtered
    if (this.presentation.sortBasis !== ChapterSortBasis.SOURCE_ORDER) {
      const policy: ChapterSortPolicy = {
        basis: this.presentation.sortBasis, locale: this.languageState.effectiveLocale || undefined,
      }
      sorted.sort((left: MangaChapterItem, right: MangaChapterItem): number => compareChapterSort(left, right, policy))
    }
    // Direction reverses the entire result, including all equal/missing values.
    // Neither the source catalog nor chapter IDs/reading state are mutated.
    return this.presentation.sortDirection === ChapterSortDirection.REVERSE ? sorted.reverse() : sorted
  }

  private filteredChapterList(): MangaChapterItem[] {
    let filtered = this.chapters
    if (this.presentation.bookmarkFilter !== 'all') {
      filtered = filtered.filter((chapter: MangaChapterItem): boolean =>
        (chapter.isBookmarked === true) === (this.presentation.bookmarkFilter === 'bookmarked'))
    }
    if (this.presentation.readFilter === ChapterReadFilter.UNREAD) {
      filtered = filtered.filter((chapter: MangaChapterItem): boolean => !chapter.isRead)
    }
    if (this.presentation.readFilter === ChapterReadFilter.READ) {
      filtered = filtered.filter((chapter: MangaChapterItem): boolean => chapter.isRead)
    }
    if (this.presentation.readFilter === ChapterReadFilter.DOWNLOADED) {
      filtered = filtered.filter((chapter: MangaChapterItem): boolean => chapter.isDownloaded)
    }
    const edition = this.presentation.editionFilter
    const categories = this.presentation.categoryFilters
    if (edition !== '' || categories.length > 0) {
      const retained = this.retainedFilterCatalog
      const order = this.catalogResolved ? this.confirmedOrder : retained?.order
      // During an incomplete refresh, use the last confirmed classifications.
      // Newly returned IDs must not enter an active edition or category filter.
      filtered = filtered.filter((chapter: MangaChapterItem): boolean =>
        (this.catalogResolved || retained?.chapterIds.has(chapter.id) === true) &&
        (edition === '' || (order?.edition?.(chapter.id) ?? 'serial') === edition) &&
        (categories.length === 0 || categories.includes(order?.category?.(chapter.id) ?? 'main')))
    }
    return filterChapterMetadata(filtered, this.presentation)
  }

  private sortLabel(compact: boolean = false): string {
    const forward = this.storageSortDirection(this.presentation.sortDirection) === ChapterSortDirection.FORWARD
    const basis = s(this.sortBasisLabel(this.presentation.sortBasis))
    return compact ? `${basis} ${forward ? '↑' : '↓'}` :
      `${basis} · ${s(forward ? 'chapter_list_sort_forward' : 'chapter_list_sort_reverse')}`
  }

  @Computed
  private get showOrganizeAction(): boolean {
    // The workbench owns the complete catalog, even when the view has zero matches.
    return this.chapterOrderAvailable && !this.presentation.selectionMode && this.chapters.length > 0
  }

  @Computed
  private get compactSortLabel(): boolean {
    void this.languageState.effectiveLocale
    return this.needsCompactSort(this.sortLabel())
  }

  private needsCompactSort(label: string): boolean {
    if (this.toolbarWidth <= 0) return false
    const ui = this.getUIContext()
    const textWidth = (label: string, size: number): number => Math.ceil(ui.px2vp(ui.getMeasureUtils()
      .measureText({ textContent: label, fontSize: `${size}fp`, fontWeight: FontWeight.Medium })))
    const sortWidth = textWidth(label, ThemeConstants.FONT_SIZE_META) +
      2 * ThemeConstants.SPACE_SM + ThemeConstants.SPACE_XS + 9
    const filterWidth = textWidth(this.filterButtonLabel(), ThemeConstants.FONT_SIZE_META) +
      2 * ThemeConstants.SPACE_SM + ThemeConstants.SPACE_XS + CHAPTER_FILTER_ICON_SIZE
    const organizeWidth = this.showOrganizeAction ?
      textWidth(s('chapter_order_tidy_short'), ThemeConstants.FONT_SIZE_BODY) +
        3 * ThemeConstants.SPACE_SM + ThemeConstants.FONT_SIZE_HEADING : 0
    // Fit the intrinsic widths in the actual detail column, including both
    // gaps and rounding for native symbols. Only the sort direction shortens.
    const gaps = (this.showOrganizeAction ? 2 : 1) * ThemeConstants.SPACE_SM
    return sortWidth + filterWidth + organizeWidth + gaps + 4 > this.toolbarWidth
  }

  private sortBasisLabel(basis: ChapterSortBasis): string {
    switch (basis) {
      case ChapterSortBasis.CHAPTER_NUMBER:
        return 'chapter_list_sort_number'
      case ChapterSortBasis.UPLOAD_DATE:
        return 'chapter_list_sort_upload_date'
      case ChapterSortBasis.NAME:
        return 'chapter_list_sort_name'
      default:
        return this.confirmedOrder?.hasCustomSequence?.() ?
          'chapter_list_sort_custom' : 'chapter_list_sort_source_order'
    }
  }

  private filterButtonLabel(): string {
    const count = this.activeFilterCount
    return count === 0 ? s('common_filter') : `${s('common_filter')} · ${count}`
  }

  private get retainedFilterCatalog(): ConfirmedChapterFilterCatalog | undefined {
    const catalog = this.presentation.confirmedFilterCatalog
    return catalog?.comicId === this.comicId ? catalog : undefined
  }

  @Computed
  private get availableCategories(): ChapterCategory[] {
    if (!this.catalogResolved) return this.retainedFilterCatalog?.categories ?? []
    const actual = this.confirmedOrder?.availableCategories?.() ?? []
    if (actual.length === 0 && this.chapters.length > 0) return ['main']
    return CHAPTER_FILTER_CATEGORIES.filter((category: ChapterCategory): boolean => actual.includes(category))
  }

  @Computed
  private get hasCategoryFilter(): boolean {
    return this.availableCategories.some((category: ChapterCategory): boolean => category !== 'main')
  }

  @Computed
  private get availableEditions(): ChapterEdition[] {
    if (!this.catalogResolved) return this.retainedFilterCatalog?.editions ?? []
    const actual = this.confirmedOrder?.availableEditions?.() ?? []
    return CHAPTER_FILTER_EDITIONS.filter((edition: ChapterEdition): boolean => actual.includes(edition))
  }

  @Computed
  private get hasEditionFilter(): boolean { return this.availableEditions.length >= 2 }

  private chapterCategory(chapter: MangaChapterItem): string {
    const category = this.confirmedOrder?.category?.(chapter.id)
    if (category === undefined || category === 'main') return ''
    return chapterCategoryLabel(category)
  }

  private isMiscChapter(chapter: MangaChapterItem): boolean {
    return defaultSkipAutoContinue(this.confirmedOrder?.category?.(chapter.id) ?? 'main') ||
      this.confirmedOrder?.skipAutoContinue?.(chapter.id) === true
  }

  private chapterEditionBadge(chapter: MangaChapterItem): string {
    if (!this.hasEditionFilter || this.presentation.editionFilter) return ''
    const edition = this.confirmedOrder?.edition?.(chapter.id)
    return edition === undefined || edition === 'serial' ? '' : chapterEditionLabel(edition)
  }

  private setSortBasis(basis: ChapterSortBasis): void {
    if (this.presentation.sortBasis === basis) return
    const displayedDirection = this.storageSortDirection(this.presentation.sortDirection)
    this.presentation.sortBasis = basis
    this.presentation.sortDirection = this.storageSortDirection(displayedDirection)
    this.toolbarAction++
    this.savePreferences()
  }

  private setSortDirection(direction: ChapterSortDirection): void {
    if (this.presentation.sortDirection === direction) return
    this.presentation.sortDirection = direction
    this.toolbarAction++
    this.savePreferences()
  }

  private filterValue(kind: ChapterFilterKind): string {
    switch (kind) {
      case 'reading': return this.presentation.readFilter === ChapterReadFilter.ALL ? '' : this.presentation.readFilter
      case 'bookmark': return this.presentation.bookmarkFilter === 'all' ? '' : this.presentation.bookmarkFilter
      case 'category': return ''
      case 'edition': return this.presentation.editionFilter
      case 'language': return this.presentation.languageFilter
      case 'group': return this.presentation.groupFilter
    }
  }

  private filterOptionLabel(kind: ChapterFilterKind, value: string): string {
    if (value === '') return s('common_all')
    switch (kind) {
      case 'reading': return s(`chapter_list_filter_${value}`)
      case 'bookmark': return s(`chapter_filter_${value}`)
      case 'category': return chapterCategoryLabel(value as ChapterCategory)
      case 'edition': return chapterEditionLabel(value as ChapterEdition)
      case 'language': return this.formatLanguage(value)
      case 'group': return value
    }
  }

  private filterDimension(kind: ChapterFilterKind, heading: string, values: string[]): ChapterFilterDimension {
    const options = [''].concat(values).map((value: string): ChapterFilterOption =>
      ({ value, label: this.filterOptionLabel(kind, value) }))
    return { kind, title: s(heading), options }
  }

  @Computed
  private get filterDimensions(): ChapterFilterDimension[] {
    void this.languageState.effectiveLocale
    // Options come from the complete catalog, so they're reachable even
    // when the filters exclude every chapter.
    const dimensions: ChapterFilterDimension[] = [
      this.filterDimension('reading', 'library_filter_read_state_title',
        [ChapterReadFilter.UNREAD, ChapterReadFilter.READ, ChapterReadFilter.DOWNLOADED]),
      this.filterDimension('bookmark', 'chapter_bookmarks', ['bookmarked', 'unbookmarked']),
    ]
    if (this.hasCategoryFilter || (this.presentation.categoryFilters.length > 0 && this.availableCategories.length > 0)) {
      dimensions.push(this.filterDimension('category', 'chapter_filter_category_multi_heading', this.availableCategories))
    }
    if (this.hasEditionFilter) dimensions.push(this.filterDimension('edition', 'chapter_list_filter_edition',
      this.availableEditions))
    // A narrowing catalog still needs an independent clear choice for each active facet.
    const options = this.chapterVariantOptions
    if (options.languages.length > 1 || this.presentation.languageFilter.length > 0) {
      dimensions.push(this.filterDimension('language', 'chapter_list_filter_language', options.languages))
    }
    if (options.groups.length > 1 || this.presentation.groupFilter.length > 0) {
      dimensions.push(this.filterDimension('group', 'chapter_list_filter_group', options.groups))
    }
    return dimensions
  }

  private tagGeneration(kind: ChapterFilterKind, value: string): number {
    return this.tagGenerations.get(kind === 'category' ? 'category:' + value : kind) ?? 0
  }

  private retireTag(kind: ChapterFilterKind, value: string): void {
    const next = new Map<string, number>(this.tagGenerations)
    next.set(kind === 'category' ? 'category:' + value : kind, this.tagGeneration(kind, value) + 1)
    this.tagGenerations = next
  }

  private tagCurrent(tag: ChapterFilterTag): boolean {
    return tag.generation === this.tagGeneration(tag.kind, tag.value) &&
      this.filterChoiceSelected(tag.kind, tag.value)
  }

  @Computed
  private get activeFilterTags(): ChapterFilterTag[] {
    void this.languageState.effectiveLocale
    const active: ChapterFilterTag[] = []
    const kinds: ChapterFilterKind[] = ['reading', 'bookmark', 'category', 'edition', 'language', 'group']
    for (const kind of kinds) {
      if (kind === 'category') {
        for (const category of CHAPTER_FILTER_CATEGORIES) {
          if (this.presentation.categoryFilters.includes(category)) {
            active.push({ kind, generation: this.tagGeneration(kind, category), value: category, label: this.filterOptionLabel(kind, category) })
          }
        }
        continue
      }
      const value = this.filterValue(kind)
      if (value === '') continue
      const label = this.filterOptionLabel(kind, value)
      active.push({ kind, generation: this.tagGeneration(kind, value), value, label: kind === 'group' ? `${s('chapter_list_filter_group')}: ${label}` : label })
    }
    return active
  }

  @Computed
  private get activeFilterCount(): number { return this.activeFilterTags.length }

  private categorySelected(value: string): boolean {
    return value === '' ? this.presentation.categoryFilters.length === 0 :
      this.presentation.categoryFilters.includes(value as ChapterCategory)
  }

  private setCategoryFilter(value: string): void {
    if (value === '') {
      if (this.presentation.categoryFilters.length === 0) return
      for (const category of this.presentation.categoryFilters) this.retireTag('category', category)
      this.presentation.categoryFilters = []
    } else {
      const category = value as ChapterCategory
      if (this.categorySelected(category)) {
        this.retireTag('category', category)
        this.presentation.categoryFilters = this.presentation.categoryFilters.filter((entry: ChapterCategory): boolean =>
          entry !== category)
      } else {
        if (!this.availableCategories.includes(category)) return
        this.presentation.categoryFilters = this.presentation.categoryFilters.concat(category)
      }
    }
    this.toolbarAction++
    this.reportDisplayOrder()
  }

  private removeFilterTag(tag: ChapterFilterTag): void {
    if (!this.tagCurrent(tag)) return
    if (tag.kind === 'category') this.setCategoryFilter(tag.value)
    else this.setFilter(tag.kind, '')
  }

  private setFilter(kind: ChapterFilterKind, value: string): void {
    if (kind === 'category') {
      this.setCategoryFilter(value)
      return
    }
    if (value === this.filterValue(kind)) return
    this.retireTag(kind, this.filterValue(kind))
    switch (kind) {
      case 'reading':
        this.presentation.readFilter = value === '' ? ChapterReadFilter.ALL : value as ChapterReadFilter
        break
      case 'bookmark':
        this.presentation.bookmarkFilter = value === '' ? 'all' : value as ChapterBookmarkFilter
        break
      case 'edition':
        this.presentation.editionFilter = value as ChapterEdition | ''
        break
      case 'language':
        this.presentation.languageFilter = value
        break
      case 'group':
        this.presentation.groupFilter = value
        break
    }
    this.toolbarAction++
    this.reportDisplayOrder()
    if (kind !== 'edition') this.savePreferences()
  }

  private resetFilters(): void {
    for (const tag of this.activeFilterTags) this.retireTag(tag.kind, tag.value)
    this.presentation.readFilter = ChapterReadFilter.ALL
    this.presentation.languageFilter = ''
    this.presentation.groupFilter = ''
    this.presentation.bookmarkFilter = 'all'
    this.presentation.editionFilter = ''
    this.presentation.categoryFilters = []
    this.toolbarAction++
    this.reportDisplayOrder()
    this.savePreferences()
  }

  private isCustomSortSelection(): boolean {
    return this.presentation.sortBasis !== ChapterSortBasis.SOURCE_ORDER ||
      this.presentation.sortDirection !== this.defaultSortDirection
  }

  private resetSort(): void {
    this.presentation.sortBasis = ChapterSortBasis.SOURCE_ORDER
    this.presentation.sortDirection = this.defaultSortDirection
    this.toolbarAction++
    this.savePreferences()
  }

  private ensureMetadataFiltersAvailable(): void {
    // Loading/legacy snapshots cannot invalidate a saved edition selection.
    // Only a confirmed, nonempty catalog can retire an unavailable option;
    // publish that same change to the reader's shared preference owner.
    if (!this.catalogResolved || this.chapters.length === 0) return
    const options = this.chapterVariantOptions
    let changed = false
    if (this.presentation.languageFilter.length > 0 && !options.languages.includes(this.presentation.languageFilter.trim())) {
      this.retireTag('language', this.presentation.languageFilter)
      this.presentation.languageFilter = ''
      changed = true
    }
    if (this.presentation.groupFilter.length > 0 && !options.groups.includes(this.presentation.groupFilter.trim())) {
      this.retireTag('group', this.presentation.groupFilter)
      this.presentation.groupFilter = ''
      changed = true
    }
    if (changed) this.savePreferences()
  }

  @Computed
  private get chapterVariantOptions(): ChapterVariantOptions {
    const languages = new Set<string>()
    const groups = new Set<string>()
    // Detail publishes chapter changes by replacing the catalog array.
    // Observe that replacement once instead of tracking two fields per row.
    for (const chapter of UIUtils.getTarget(this.chapters)) {
      const language = this.normalizeMetadataValue(chapter.language)
      const group = this.normalizeMetadataValue(chapter.scanlator)
      if (language.length > 0) languages.add(language)
      if (group.length > 0) groups.add(group)
    }
    return { languages: Array.from(languages).sort(), groups: Array.from(groups).sort() }
  }

  private normalizeMetadataValue(value: string | undefined): string {
    return value === undefined ? '' : value.trim()
  }

  private chapterTitle(chapter: MangaChapterItem): string {
    if (chapter.title.length > 0) {
      return chapter.title
    }
    if (chapter.chapterNumber !== undefined) {
      return s('library_update_chapter_fallback_title').replace('%s', `${chapter.chapterNumber}`)
    }
    return s('manga_detail_chapter_untitled')
  }

  private chapterSubtitle(chapter: MangaChapterItem): string {
    const parts: string[] = []
    // A republished chapter may have the same name and date as a retained
    // local copy. Disambiguate by confirmed identity, never by title.
    const catalogue = this.serverDownloads ?? this.savedServerChapters
    if (catalogue && !catalogue.has(chapter.id) && chapter.isDownloaded) {
      parts.push(s('suwayomi_local_copy'))
    } else if (this.serverDownloads?.get(chapter.id)) {
      parts.push(s('suwayomi_server_copy'))
    }
    if (chapter.scanlator !== undefined && chapter.scanlator.length > 0) {
      parts.push(chapter.scanlator)
    }
    if (chapter.language !== undefined && chapter.language.length > 0) {
      parts.push(this.formatLanguage(chapter.language))
    }
    if (chapter.dateUpload !== undefined) {
      parts.push(this.formatDate(chapter.dateUpload))
    }
    const liveProgress = chapter.downloadStatus === 'downloading' ? this.presentation.liveDownloadProgress(chapter.id) : ''
    const progress = liveProgress.length > 0 ? liveProgress : chapter.downloadProgress
    if (progress !== undefined) {
      parts.push(progress)
    } else if (chapter.pageCount !== undefined && chapter.pageCount > 0) {
      parts.push(this.formatString('chapter_list_page_count', [chapter.pageCount]))
    }
    return parts.join(' · ')
  }

  private formatLanguage(language: string): string {
    return language.length <= 3 ? language.toLocaleUpperCase() : language
  }

  private formatDate(timestamp: number): string {
    const date = new Date(timestamp)
    const month = date.getMonth() + 1
    const day = date.getDate()
    return `${date.getFullYear()}-${this.pad2(month)}-${this.pad2(day)}`
  }

  private pad2(value: number): string {
    return value < 10 ? `0${value}` : `${value}`
  }

  private formatString(key: string, args: Array<string | number>): string {
    let text = s(key)
    args.forEach((value: string | number) => {
      text = text.replace('%s', `${value}`)
    })
    return text
  }

  aboutToAppear(): void {
    this.restorePreferences()
    this.rebuildDataSource()
    this.reportDisplayOrder()
    this.displayedComicId = this.comicId
    this.displayedChapters = this.sortedChapters
    this.headerCatalog = UIUtils.getTarget(this.chapters)
    this.updateRatio()
    this.publishHeader()
  }

  aboutToDisappear(): void {
    for (const tag of this.activeFilterTags) this.retireTag(tag.kind, tag.value)
    this.ratioMotion.cancel()
    this.headerMotion.cancel()
    this.emptyMotion.cancel()
    this.rowMotion.reset()
  }

  @Monitor('comicId')
  private restorePreferences(): void {
    if (this.presentation.comicId === this.comicId) return
    for (const tag of this.activeFilterTags) this.retireTag(tag.kind, tag.value)
    this.presentation.comicId = this.comicId
    this.filtersShown = false
    this.presentation.categoryFilters = []
    this.presentation.confirmedFilterCatalog = undefined
    this.presentation.editionFilter = ''
    try {
      const value = new ChapterListPreferencesStore(this.getUIContext().getHostContext() as common.UIAbilityContext)
        .load(this.comicId, this.defaultSortDirection)
      this.presentation.sortBasis = value.sortBasis
      this.presentation.sortDirection = value.sortDirection
      this.presentation.readFilter = value.readFilter
      this.presentation.languageFilter = value.languageFilter
      this.presentation.groupFilter = value.groupFilter
      this.presentation.bookmarkFilter = value.bookmarkFilter
    } catch (error) { DiagnosticLogger.exception('chapters', 'preferences_load_failed', error as Error) }
    this.presentation.setSelectionMode(false)
  }

  private savePreferences(): void {
    void new ChapterListPreferencesStore(this.getUIContext().getHostContext() as common.UIAbilityContext).save(this.comicId, {
      sortBasis: this.presentation.sortBasis, sortDirection: this.presentation.sortDirection, readFilter: this.presentation.readFilter,
      languageFilter: this.presentation.languageFilter, groupFilter: this.presentation.groupFilter,
      bookmarkFilter: this.presentation.bookmarkFilter,
    }).catch((error: Error): void => { DiagnosticLogger.exception('chapters', 'preferences_save_failed', error) })
  }

  @Builder
  private SortGroupHeader(title: string) {
    Text(title)
      .fontSize($r('sys.float.Body_S'))
      .fontWeight(FontWeight.Regular)
      .fontColor($r('sys.color.font_secondary'))
  }

  @Builder
  private SortBasisItem(basis: ChapterSortBasis) {
    MenuItem({ content: s(this.sortBasisLabel(basis)) })
      .selected(this.presentation.sortBasis === basis)
      .selectIcon(true)
      .enabled(this.presentation.sortBasis !== basis)
      .onClick(() => { this.setSortBasis(basis) })
  }

  @Builder
  private SortMenu() {
    Menu() {
      MenuItemGroup({ header: () => { this.SortGroupHeader(s('chapter_list_sort_by')) } }) {
        this.SortBasisItem(ChapterSortBasis.SOURCE_ORDER)
        this.SortBasisItem(ChapterSortBasis.CHAPTER_NUMBER)
        this.SortBasisItem(ChapterSortBasis.UPLOAD_DATE)
        this.SortBasisItem(ChapterSortBasis.NAME)
      }
      MenuItemGroup({ header: () => { this.SortGroupHeader(s('chapter_list_sort_direction')) } }) {
        MenuItem({ content: s('chapter_list_sort_forward') })
          .selected(this.presentation.sortDirection === this.storageSortDirection(ChapterSortDirection.FORWARD))
          .selectIcon(true)
          .enabled(this.presentation.sortDirection !== this.storageSortDirection(ChapterSortDirection.FORWARD))
          .onClick(() => { this.setSortDirection(this.storageSortDirection(ChapterSortDirection.FORWARD)) })
        MenuItem({ content: s('chapter_list_sort_reverse') })
          .selected(this.presentation.sortDirection === this.storageSortDirection(ChapterSortDirection.REVERSE))
          .selectIcon(true)
          .enabled(this.presentation.sortDirection !== this.storageSortDirection(ChapterSortDirection.REVERSE))
          .onClick(() => { this.setSortDirection(this.storageSortDirection(ChapterSortDirection.REVERSE)) })
      }
      if (this.isCustomSortSelection()) {
        MenuItem({ content: s('chapter_list_reset_sort') }).onClick((): void => { this.resetSort() })
      }
    }
  }

  @Builder
  private FilterOptions($$: ChapterFilterDimension, select: (action: () => void) => void) {
    Menu() {
      ForEach($$.options, (option: ChapterFilterOption): void => {
        MenuItem({ content: option.label })
          .selected(this.filterValue($$.kind) === option.value)
          .selectIcon(true)
          .onClick((): void => { select((): void => { this.setFilter($$.kind, option.value) }) })
      }, (option: ChapterFilterOption): string => JSON.stringify(option))
    }
  }

  private filterChoiceUsesMenu(dimension: ChapterFilterDimension): boolean {
    if (dimension.kind !== 'language' && dimension.kind !== 'group') return false
    const width = this.filterSheetWidth - 2 * (ThemeConstants.LIST_SECTION_INSET + ThemeConstants.SPACE_SM)
    if (width <= 0) return true
    const ui = this.getUIContext()
    let rowWidth = 0
    let rows = 1
    // Keep short dynamic choices direct when every label fits in two wrapped rows.
    // Beyond that, the existing row previews the options and opens the full native menu.
    for (const option of dimension.options) {
      const chipWidth = komaTagWidth(ui, option.label)
      if (/[\r\n]/.test(option.label) || chipWidth > width) return true
      rowWidth = rowWidth === 0 ? chipWidth : rowWidth + KomaChipSize.TAG_GAP + chipWidth
      if (rowWidth > width) {
        rows += 1
        if (rows > 2) return true
        rowWidth = chipWidth
      }
    }
    return false
  }

  private filterChoiceSelected(kind: ChapterFilterKind, value: string): boolean {
    return kind === 'category' ? this.categorySelected(value) : this.filterValue(kind) === value
  }

  private filterOptionsPreview(dimension: ChapterFilterDimension): string {
    const labels = dimension.options.slice(1, 4).map((option: ChapterFilterOption): string => option.label)
    return labels.join(' · ') + (dimension.options.length > 4 ? ' …' : '')
  }

  @Builder
  private FilterDirectChoices(dimension: ChapterFilterDimension) {
    Column({ space: ThemeConstants.SPACE_XS }) {
      Row() {
        SectionHeader({ title: dimension.title })
      }
      .width('100%')
      // SectionHeader adds eight vp on either side. Align its text with the tag text inset.
      .padding({ left: ThemeConstants.SPACE_XS, right: ThemeConstants.SPACE_XS })
      Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center, space: {
        main: LengthMetrics.vp(KomaChipSize.TAG_GAP), cross: LengthMetrics.vp(ThemeConstants.SPACE_XS),
      } }) {
        ForEach(dimension.options, (option: ChapterFilterOption): void => {
          Row() {
            ChapterChoiceText({ label: option.label, selected: this.filterChoiceSelected(dimension.kind, option.value),
              idleInk: ThemeConstants.TEXT_PRIMARY, idleFill: $r('sys.color.comp_background_tertiary') })
          }
          .constraintSize({ minHeight: ThemeConstants.TOUCH_TARGET_SM, maxWidth: '100%' })
          .alignItems(VerticalAlign.Center)
          .id(`chapter-filter-${dimension.kind}-${option.value || 'all'}`)
          .focusable(true)
          .accessibilityText(option.label)
          .accessibilityRole(AccessibilityRoleType.BUTTON)
          .accessibilitySelected(this.filterChoiceSelected(dimension.kind, option.value))
          .onClick((): void => { this.setFilter(dimension.kind, option.value) })
        }, (option: ChapterFilterOption): string => option.value)
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: ThemeConstants.SPACE_SM, right: ThemeConstants.SPACE_SM,
      top: ThemeConstants.SPACE_XS, bottom: ThemeConstants.SPACE_XS })
  }

  @Builder
  private ChapterFiltersSheet() {
    KomaModalScaffold({
      title: s('common_filter'),
      additionalActions: this.activeFilterCount > 0 ? [{
        content: { label: s('common_reset'), type: TextStyleMode.NORMAL, componentId: 'chapter-filter-reset',
          isEnabled: true, action: (): void => { this.resetFilters() } },
      }] : [],
      onClose: (): void => { this.filtersShown = false },
    }) {
      Column({ space: ThemeConstants.SPACE_MD }) {
        GroupedListSection({ inModal: true }) {
          ForEach(this.filterDimensions, (dimension: ChapterFilterDimension, index: number): void => {
            if (index > 0) ListDivider()
            if (!this.filterChoiceUsesMenu(dimension)) {
              this.FilterDirectChoices(dimension)
            } else {
              ConciseListRow({
                title: dimension.title,
                subtitle: this.filterOptionsPreview(dimension),
                trailingText: this.filterOptionLabel(dimension.kind, this.filterValue(dimension.kind)),
                trailingDropdown: true, animateDropdownText: true,
                dropdownMenuEnabled: true,
                dropdownMenuBuilder: (select: (action: () => void) => void): void => {
                  this.FilterOptions({ kind: dimension.kind, title: dimension.title, options: dimension.options }, select)
                },
              })
            }
          // ArkUI retains the option builder for an unchanged key. Remount
          // the row when the complete directory or locale changes its options.
          }, (dimension: ChapterFilterDimension): string => JSON.stringify(dimension))
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding({ top: ThemeConstants.SPACE_LG, bottom: ThemeConstants.SPACE_LG })
      .onSizeChange((_old: SizeOptions, size: SizeOptions): void => {
        const width = Number(size.width)
        if (width > 0 && width !== this.filterSheetWidth) this.filterSheetWidth = width
      })
    }
  }

  @Builder
  private ReadStateMenu(ri: RepeatItem<MangaChapterItem>) {
    Menu() {
      if (this.serverWork) {
        MenuItem({ content: s('suwayomi_select_chapter') })
          .onClick(() => this.runChapterRowAction(ri.item.id, () => {
            this.presentation.setSelectionMode(true, this.getUIContext())
            this.setChapterSelected(ri.item.id, true)
          }))
      }
      if (this.serverDownloadable && this.serverDownloads?.has(ri.item.id)) {
        MenuItem({ content: s(this.serverDownloads?.get(ri.item.id) ? 'suwayomi_delete_download' : 'suwayomi_server_download') })
          .onClick(() => this.runChapterRowAction(ri.item.id, () => {
            this.onServerDownload(ri.item.id, this.serverDownloads?.get(ri.item.id) === true)
          }))
      }
      if (this.chapterCommentsAvailable) {
        MenuItem({ content: s('source_comments_chapter') })
          .onClick(() => this.runChapterRowAction(ri.item.id, () => { this.onChapterComments(ri.item.id, ri.item.title) }))
      }
      MenuItem({ content: s(ri.item.isBookmarked ? 'chapter_bookmark_remove' : 'chapter_bookmark_add') })
        .onClick(() => this.runChapterRowAction(ri.item.id, () => {
          this.onBookmarkChapter(ri.item.id, ri.item.isBookmarked !== true)
        }))
      MenuItem({ content: s('chapter_list_menu_mark_read') })
        .onClick(() => this.runChapterRowAction(ri.item.id, () => { this.onMarkChapterReadState(ri.item.id, true) }))
      MenuItem({ content: s('chapter_list_menu_mark_unread') })
        .onClick(() => this.runChapterRowAction(ri.item.id, () => { this.onMarkChapterReadState(ri.item.id, false) }))
      MenuItem({ content: s('chapter_list_menu_mark_previous_read') })
        .enabled(previousUnreadChapterIds(this.chapters, ri.item.id).length > 0)
        .onClick(() => this.runChapterRowAction(ri.item.id, () => {
          // The anchor must still be actionable; the affected chapters follow the full reading sequence.
          const ids = previousUnreadChapterIds(this.chapters, ri.item.id)
          this.onMarkFilteredChaptersReadState(ids, true, ChapterBatchScope.PREVIOUS)
        }))
      if (ri.item.localReadingIndex !== undefined ||
        (ri.item.isDownloaded && (ri.item.downloadStatus === undefined || ri.item.downloadStatus === 'downloaded'))) {
        MenuItem({ content: s('chapter_export_cbz') }).enabled(!this.archiveBusy)
          .onClick(() => this.runChapterRowAction(ri.item.id, () => { this.onExportChapter(ri.item.id, false) }))
        MenuItem({ content: s('chapter_share_cbz') }).enabled(!this.archiveBusy)
          .onClick(() => this.runChapterRowAction(ri.item.id, () => { this.onExportChapter(ri.item.id, true) }))
      }
    }
  }

  @Builder
  private EmptyChapters() {
    KomaEmptyState({
      title: this.chapters.length === 0 ? s('chapter_list_empty_title') : s('chapter_list_filtered_empty_title'),
      message: this.chapters.length === 0 ? s('chapter_list_empty_message') : s('chapter_list_filtered_empty_message'),
      actionLabel: s('common_reset'),
      showAction: this.chapters.length > 0 && this.activeFilterCount > 0 && this.sortedChapters.length === 0,
      action: () => {
        if (this.sortedChapters.length === 0 && this.activeFilterCount > 0) this.resetFilters()
      },
    })
  }

  private downloadStatusLabel(status: MangaChapterDownloadStatus): string {
    if (status === 'waiting_wifi') return s('downloads_status_waiting_wifi')
    if (status === 'waiting_network') return s('downloads_status_waiting_network')
    if (status === 'canceling') return s('downloads_status_canceling')
    if (status === 'paused') return s('downloads_status_paused')
    if (status === 'queued') {
      return s('downloads_status_queued')
    }
    if (status === 'downloading') {
      return s('downloads_status_downloading')
    }
    if (status === 'partial') {
      return s('downloads_status_partial')
    }
    if (status === 'failed') {
      return s('downloads_status_failed')
    }
    if (status === 'blocked') {
      return s('downloads_status_blocked')
    }
    return s('downloads_status_downloaded')
  }

  private downloadStatusColor(status: MangaChapterDownloadStatus): ResourceColor {
    if (status === 'downloaded') {
      return ThemeConstants.STATUS_SUCCESS
    }
    if (this.isPendingDownload(status) && status !== 'downloading') {
      return ThemeConstants.STATUS_MUTED
    }
    if (status === 'partial' || status === 'downloading') {
      return ThemeConstants.STATUS_INFO
    }
    if (status === 'blocked') {
      return ThemeConstants.STATUS_WARNING
    }
    return ThemeConstants.DANGER
  }

  private downloadStatusIcon(status: MangaChapterDownloadStatus): Resource {
    switch (status) {
      case 'downloaded': return $r('sys.symbol.checkmark_circle')
      case 'queued':
      case 'canceling':
      case 'waiting_network':
      case 'waiting_wifi': return $r('sys.symbol.clock')
      case 'paused': return $r('sys.symbol.pause')
      case 'downloading': return $r('sys.symbol.arrow_down_to_line')
      case 'partial': return $r('sys.symbol.circle_dashed')
      case 'blocked': return $r('sys.symbol.lock')
      case 'failed': return $r('sys.symbol.exclamationmark_triangle')
    }
  }

  private shouldShowDownloadStatus(chapter: MangaChapterItem): boolean {
    return chapter.downloadStatus !== undefined
  }

  @Builder
  private DownloadStatusBadge(ri: RepeatItem<MangaChapterItem>) {
    if (ri.item.downloadStatus !== undefined) {
      Row() {
        SymbolGlyph(this.downloadStatusIcon(ri.item.downloadStatus!))
          .fontSize(CHAPTER_ACTION_SYMBOL_SIZE)
          .fontColor([this.downloadStatusColor(ri.item.downloadStatus!)])
      }
      .width(ThemeConstants.TOUCH_TARGET_SM)
      .height(ThemeConstants.TOUCH_TARGET_SM)
      .justifyContent(FlexAlign.Center)
      .accessibilityText(this.downloadStatusLabel(ri.item.downloadStatus!))
      .accessibilityLevel('yes')
    }
  }

  @Builder
  private ChapterRowActions(ri: RepeatItem<MangaChapterItem>) {
    Row({ space: ThemeConstants.SPACE_XS }) {
      if (!this.presentation.selectionControls.visible) {
        Button({ type: ButtonType.Circle, stateEffect: true }) {
          SymbolGlyph($r('sys.symbol.ellipsis_circle'))
            .fontSize(CHAPTER_ACTION_SYMBOL_SIZE)
            .fontColor([ThemeConstants.TEXT_SECONDARY])
        }
        .width(ThemeConstants.TOUCH_TARGET_SM)
        .height(ThemeConstants.TOUCH_TARGET_SM)
        .backgroundColor(Color.Transparent)
        .accessibilityText(s('common_more_actions'))
        .id(`chapter-row-more-${ri.item.id}`)
        .onClick(() => this.runChapterRowAction(ri.item.id, () => { this.readStateMenuChapterId = ri.item.id }))
        .bindContextMenu(this.readStateMenuChapterId === ri.item.id, this.ReadStateMenu(ri), komaContextMenuOptions({
          placement: Placement.BottomRight,
          hapticFeedbackMode: HapticFeedbackMode.DISABLED,
          onDisappear: () => {
            if (this.readStateMenuChapterId === ri.item.id) this.readStateMenuChapterId = ''
          },
        }))
        .transition(TransitionEffect.OPACITY)
      }
      this.ChapterDownloadAction(ri)
    }
    .padding({ left: ThemeConstants.SPACE_SM, right: ThemeConstants.SPACE_SM })
  }

  private isPendingDownload(status: MangaChapterDownloadStatus): boolean {
    return status === 'queued' || status === 'downloading' || status === 'paused' || status === 'waiting_wifi' ||
      status === 'waiting_network' || status === 'canceling'
  }

  @Builder
  private ChapterDownloadMenu(ri: RepeatItem<MangaChapterItem>) {
    Menu() {
      if (ri.item.downloadStatus !== undefined) {
        if (this.isPendingDownload(ri.item.downloadStatus!)) {
          MenuItem({ content: s('downloads_cancel_task') })
            .onClick(() => this.runChapterRowAction(ri.item.id, () => { this.onRemoveChapterDownload(ri.item.id, true) }))
        } else {
          if (ri.item.downloadStatus !== 'downloaded') {
            MenuItem({ content: s('common_retry') })
              .onClick(() => this.runChapterRowAction(ri.item.id, () => { this.onDownloadChapter(ri.item.id) }))
          }
          MenuItem({ content: s(ri.item.downloadStatus === 'downloaded'
            ? 'downloads_action_delete_files' : 'downloads_clear_task') })
            .onClick(() => this.runChapterRowAction(ri.item.id, () => { this.onRemoveChapterDownload(ri.item.id, false) }))
        }
        MenuItem({ content: s(this.serverWork ? 'suwayomi_device_downloads_title' : 'route_downloads_title') })
          .onClick(() => this.runChapterRowAction(ri.item.id, () => { RouterHelper.pushDownloads() }))
      }
    }
  }

  @Builder
  private ChapterDownloadAction(ri: RepeatItem<MangaChapterItem>) {
    if (this.shouldShowDownloadStatus(ri.item)) {
      if (this.downloadActionsAvailable && !this.presentation.selectionMode) {
        Button({ type: ButtonType.Circle, stateEffect: true }) {
          SymbolGlyph(this.downloadStatusIcon(ri.item.downloadStatus!))
            .fontSize(CHAPTER_ACTION_SYMBOL_SIZE)
            .fontColor([this.downloadStatusColor(ri.item.downloadStatus!)])
        }
        .width(ThemeConstants.TOUCH_TARGET_SM)
        .height(ThemeConstants.TOUCH_TARGET_SM)
        .backgroundColor(Color.Transparent)
        .accessibilityText(this.downloadStatusLabel(ri.item.downloadStatus!))
          .onClick(() => this.runChapterRowAction(ri.item.id, () => { this.downloadMenuChapterId = ri.item.id }))
        .bindMenu(this.downloadMenuChapterId === ri.item.id, this.ChapterDownloadMenu(ri), komaMenuOptions({
          placement: Placement.BottomRight,
          onDisappear: () => { if (this.downloadMenuChapterId === ri.item.id) this.downloadMenuChapterId = '' },
        }))
      } else {
        this.DownloadStatusBadge(ri)
      }
    } else if (this.downloadActionsAvailable || this.presentation.selectionMode) {
      Button({ type: ButtonType.Circle, stateEffect: true }) {
        SymbolGlyph(ri.item.isDownloaded ? $r('sys.symbol.checkmark_circle') : $r('sys.symbol.arrow_down_to_line'))
          .fontSize(CHAPTER_ACTION_SYMBOL_SIZE)
          .fontColor([ri.item.isDownloaded ? ThemeConstants.BRAND_PRIMARY : $r('sys.color.font_tertiary')])
      }
      .width(ThemeConstants.TOUCH_TARGET_SM)
      .height(ThemeConstants.TOUCH_TARGET_SM)
      .backgroundColor(Color.Transparent)
      .enabled(!this.presentation.selectionMode)
      .accessibilityText(s(ri.item.isDownloaded ? 'downloads_status_downloaded' :
        this.serverWork ? 'suwayomi_device_download' : 'manga_detail_action_download_chapter'))
      .onClick(() => this.runChapterRowAction(ri.item.id, () => {
        if (!ri.item.isDownloaded) this.onDownloadChapter(ri.item.id)
      }))
    }
  }

  @Builder
  private OrganizationBadge($$: ChapterOrganizationBadge) {
    // A recycled row can keep its badge mounted when the saved category changes.
    Text($$.label).fontSize(ThemeConstants.FONT_SIZE_TAG).fontColor($$.ink).backgroundColor($$.fill)
      .borderRadius(ThemeConstants.RADIUS_ROUND).padding({ left: 6, right: 6, top: 2, bottom: 2 })
      .margin({ right: ThemeConstants.SPACE_XS })
  }

  @Builder
  private ChapterText(ri: RepeatItem<MangaChapterItem>) {
    Column({ space: ThemeConstants.SPACE_XS }) {
      Row({ space: ThemeConstants.SPACE_XS }) {
        if (!this.presentation.selectionControls.visible && ri.item.isBookmarked) {
          SymbolGlyph($r('sys.symbol.bookmark_fill'))
            .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
            .fontColor([ThemeConstants.TEXT_SECONDARY])
            .transition(TransitionEffect.OPACITY)
        }
        Text(this.chapterTitle(ri.item))
          .fontSize(ThemeConstants.FONT_SIZE_LIST_ITEM)
          .fontColor(ri.item.isRead ? $r('sys.color.font_tertiary') :
            this.isMiscChapter(ri.item) ? ThemeConstants.TEXT_SECONDARY : $r('sys.color.font_primary'))
          .fontWeight(ri.item.isRead ? FontWeight.Regular : FontWeight.Medium)
          .layoutWeight(1)
      }
      .width('100%')
      if (this.chapterCategory(ri.item) || this.confirmedOrder?.skipAutoContinue?.(ri.item.id) === true ||
        this.chapterEditionBadge(ri.item)) {
        Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
          if (this.chapterCategory(ri.item)) {
            this.OrganizationBadge({
              label: this.chapterCategory(ri.item),
              ink: this.isMiscChapter(ri.item) ? ThemeConstants.ORGANIZE_WARNING : ThemeConstants.ORGANIZE_CATEGORY,
              fill: this.isMiscChapter(ri.item) ? ThemeConstants.ORGANIZE_WARNING_FILL : ThemeConstants.ORGANIZE_CATEGORY_FILL,
            })
          }
          if (this.confirmedOrder?.skipAutoContinue?.(ri.item.id) === true) {
            this.OrganizationBadge({ label: s('chapter_organize_skip_badge'), ink: ThemeConstants.ORGANIZE_WARNING,
              fill: ThemeConstants.ORGANIZE_WARNING_FILL })
          }
          if (this.chapterEditionBadge(ri.item)) {
            this.OrganizationBadge({ label: this.chapterEditionBadge(ri.item), ink: ThemeConstants.ORGANIZE_INFO,
              fill: ThemeConstants.ORGANIZE_INFO_FILL })
          }
        }.width('100%')
      }
      if (this.chapterSubtitle(ri.item).length > 0) {
        Text(this.chapterSubtitle(ri.item))
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontColor($r('sys.color.font_secondary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)
    // HDS measures the text slot independently of a custom suffix. Keep the
    // 36vp minimum while allowing long chapter names to grow the row.
    .constraintSize({ minHeight: this.shouldShowDownloadStatus(ri.item) ? 0 : ThemeConstants.TOUCH_TARGET_SM })
    .justifyContent(FlexAlign.Center)
    .onClick(this.presentation.selectionMode ? (): void => {
      this.setChapterSelected(ri.item.id, !this.presentation.selectedChapterIds.has(ri.item.id))
    } : undefined)
  }

  @Builder
  private ChapterContent(ri: RepeatItem<MangaChapterItem>) {
    // Keep the native card, both text lines and the trailing download slot
    // mounted. Only the controls that change roles enter or leave the row.
    Row({ space: ThemeConstants.SPACE_SM }) {
      if (this.presentation.selectionControls.visible) {
        Checkbox({ name: ri.item.id })
          .select(this.presentation.selectionControls.checked(ri.item.id, this.presentation.selectedChapterIds))
          .selectedColor(ThemeConstants.BRAND_PRIMARY)
          .unselectedColor(ThemeConstants.TEXT_SECONDARY)
          .width(24)
          .height(24)
          .margin(0)
          .responseRegion({ x: -6, y: -6, width: 36, height: 36 })
          .accessibilityText(this.chapterTitle(ri.item))
          .onChange((selected: boolean) => {
            this.setChapterSelected(ri.item.id, selected)
          })
          // Grow from the leading edge with the space granted by the row.
          // A full-size mark would cover the title on its way back.
          .transition(TransitionEffect.scale({ x: 0, y: 0, centerX: 0 }).combine(TransitionEffect.OPACITY))
      }
      this.ChapterText(ri)
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
  }

  private openChapterMenuFromLongPress(chapterId: string): void {
    if (this.readStateMenuChapterId.length > 0) return
    this.runChapterRowAction(chapterId, () => {
      this.readStateMenuChapterId = chapterId
      playLongPressHaptic()
    })
  }

  @Builder
  private ChapterRow(ri: RepeatItem<MangaChapterItem>) {
    // Repeat owns the row lifetime. Use the shared HDS press surface with
    // the two slots already owned by this list.
    Column() {
      HdsListItemCard(conciseCardOptions({
        textItem: { customBuilder: () => { this.ChapterContent(ri) } },
        suffixItem: new SuffixCustomBuilder(() => { this.ChapterRowActions(ri) }),
        onClick: () => {
          if (this.readStateMenuChapterId !== ri.item.id) {
            this.runChapterRowAction(ri.item.id, () => { this.onOpenChapter(ri.item.id) })
          }
        },
      }))
    }
    .width('100%')
    // Claim a held touch before the card can interpret its release as a tap.
    // Only the recognized long press requests a light pulse. Opening the same menu by tapping is quiet.
    .priorityGesture(LongPressGesture({ duration: CHAPTER_MENU_HOLD_MS })
      .onAction(() => { this.openChapterMenuFromLongPress(ri.item.id) }))
  }

  @Builder
  private ActiveFilterStrip() {
    // Reserve room between rows for the hit extension of both neighbors.
    Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center,
      space: { main: LengthMetrics.vp(KomaChipSize.COMPACT_GAP),
        cross: LengthMetrics.vp(2 * KomaChipSize.COMPACT_STRIP_HIT_EXTENSION) } }) {
      ForEach(this.drawnTags, (tag: ChapterFilterTag): void => {
        Row({ space: ThemeConstants.SPACE_XS }) {
          Text(tag.label)
            .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
            .fontWeight(FontWeight.Medium)
            .fontColor(ThemeConstants.BRAND_PRIMARY)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .flexShrink(1)
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(ThemeConstants.FONT_SIZE_TAG)
            .fontWeight(FontWeight.Medium)
            .fontColor([ThemeConstants.BRAND_PRIMARY])
            .flexShrink(0)
            .accessibilityLevel('no')
        }
        .height(KomaChipSize.COMPACT_HEIGHT)
        .padding({ left: KomaChipSize.COMPACT_REMOVABLE_START_PADDING, right: ThemeConstants.SPACE_SM })
        .borderRadius(ThemeConstants.RADIUS_ROUND)
        .backgroundColor(ThemeConstants.SOFT_TINT)
        .constraintSize({ maxWidth: '100%' })
        // Expand the hit region without turning a secondary tag into a primary action pill.
        .responseRegion({ x: 0, y: -KomaChipSize.COMPACT_STRIP_HIT_EXTENSION, width: '100%',
          height: KomaChipSize.COMPACT_STRIP_HIT_HEIGHT })
        .id(tag.kind === 'category' ? `chapter-list-remove-filter-category-${tag.value}` :
          `chapter-list-remove-filter-${tag.kind}`)
        .focusable(this.tagCurrent(tag))
        .accessibilityGroup(true)
        .accessibilityRole(AccessibilityRoleType.BUTTON)
        .accessibilityText(this.formatString('chapter_list_remove_filter', [tag.label]))
        .enabled(this.tagCurrent(tag))
        .hitTestBehavior(this.tagCurrent(tag) ? HitTestMode.Default : HitTestMode.None)
        .accessibilityLevel(this.tagCurrent(tag) ? 'yes' : 'no-hide-descendants')
        .transition(TransitionEffect.OPACITY)
        .onClick((): void => { this.removeFilterTag(tag) })
      }, (tag: ChapterFilterTag): string => `${tag.kind}:${tag.value}:${tag.generation}`)
      Row() {
        Text(s('common_clear'))
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontWeight(FontWeight.Medium)
          .fontColor(ThemeConstants.TEXT_SECONDARY)
      }
      .height(KomaChipSize.COMPACT_HEIGHT)
      .padding({ left: ThemeConstants.SPACE_XS, right: ThemeConstants.SPACE_XS })
      .responseRegion({ x: 0, y: -KomaChipSize.COMPACT_STRIP_HIT_EXTENSION, width: '100%',
        height: KomaChipSize.COMPACT_STRIP_HIT_HEIGHT })
      .id('chapter-list-clear-filters')
      .focusable(true)
      .accessibilityRole(AccessibilityRoleType.BUTTON)
      .enabled(this.activeFilterCount > 0)
      .accessibilityLevel(this.activeFilterCount > 0 ? 'yes' : 'no')
      .onClick((): void => { if (this.activeFilterCount > 0) this.resetFilters() })
    }
    .width('100%')
    .padding({ top: ThemeConstants.SPACE_SM })
  }

  @Computed
  private get titleParts(): string[] {
    // Even the prefix can differ (Korean). Keep the total and closing
    // punctuation mounted regardless of which localized pattern is active.
    void this.languageState.effectiveLocale
    return s(this.ratioSpace ? 'chapter_list_title' : 'chapter_list_title_total').split('%s')
  }

  @Builder
  private CountTitle() {
    Row() {
      Row() {
        Stack({ alignContent: Alignment.Start }) {
          ForEach([this.titleParts[0]], (prefix: string): void => {
            Text(prefix).fontSize(ThemeConstants.FONT_SIZE_H3).fontWeight(FontWeight.Bold)
              .fontColor(ThemeConstants.TEXT_PRIMARY).transition(TransitionEffect.OPACITY)
          }, (prefix: string): string => prefix)
        }
        if (this.ratioSpace) {
          Row() {
            KomaRollingNumber({ digits: String(this.drawnMatches), digitSize: ThemeConstants.FONT_SIZE_H3, inheritTiming: true,
              weight: FontWeight.Bold, color: ThemeConstants.TEXT_PRIMARY })
            Text(this.titleParts[1]).fontSize(ThemeConstants.FONT_SIZE_H3).fontWeight(FontWeight.Bold)
              .fontColor(ThemeConstants.TEXT_PRIMARY)
          }.opacity(this.ratioVisible ? 1 : 0)
        }
        KomaRollingNumber({ digits: String(this.drawnTotal), digitSize: ThemeConstants.FONT_SIZE_H3, inheritTiming: true,
          weight: FontWeight.Bold, color: ThemeConstants.TEXT_PRIMARY })
        Text(this.titleParts[this.titleParts.length - 1]).fontSize(ThemeConstants.FONT_SIZE_H3)
          .fontWeight(FontWeight.Bold).fontColor(ThemeConstants.TEXT_PRIMARY)
      }.accessibilityLevel('no-hide-descendants')
    }
    .width('100%')
    .accessibilityGroup(true)
    .accessibilityLevel('yes')
    .accessibilityText(this.activeFilterCount === 0
      ? this.formatString('chapter_list_title_total', [this.chapters.length])
      : this.formatString('chapter_list_title', [this.sortedChapters.length, this.chapters.length]))
  }

  @Builder
  private SectionHeader() {
    Column() {
      this.CountTitle()
      // The sorting and filter anchors stay together on the left. Selected
      // values wrap below; the action row itself never wraps or scrolls.
      Row({ space: ThemeConstants.SPACE_SM }) {
        Row({ space: ThemeConstants.SPACE_SM }) {
          Row() {
            KomaMenuChip({
              label: this.sortLabel(this.compactSortLabel),
              motionPrefix: s(this.sortBasisLabel(this.presentation.sortBasis)),
              detailPart: 'sort', detailAction: this.toolbarAction,
              needsCompactSort: (label: string): boolean => this.needsCompactSort(label),
              controlHeight: KomaChipSize.TOOLBAR_HEIGHT,
              showIndicator: !this.compactSortLabel,
              active: this.isCustomSortSelection(),
            })
          }
          .id('chapter-list-sort')
          .accessibilityText(this.sortLabel())
          .bindMenu(this.SortMenu(), komaMenuOptions())

          Row() {
            KomaMenuChip({ label: this.filterButtonLabel(), motionPrefix: s('common_filter'), leadingIcon: $r('sys.symbol.funnel'), showIndicator: false,
              detailPart: 'count', detailAction: this.toolbarAction,
              controlHeight: KomaChipSize.TOOLBAR_HEIGHT,
              leadingIconSize: CHAPTER_FILTER_ICON_SIZE, leadingIconWeight: FontWeight.Medium, active: this.activeFilterCount > 0, tintedWhenActive: true })
          }
          .id('chapter-list-filter')
          .accessibilityText(this.filterButtonLabel())
          .onClick((): void => { this.filtersShown = true })
        }
        if (this.showOrganizeAction) {
          KomaActionButton({
            componentId: 'chapter-list-ai-order',
            animateContent: true,
            icon: $r('sys.symbol.AI'),
            label: s('chapter_order_tidy_short'),
            accessibilityLabel: s('chapter_order_review'),
            kind: 'secondary',
            compact: true,
            controlHeight: KomaChipSize.TOOLBAR_HEIGHT,
            horizontalPadding: ThemeConstants.SPACE_SM,
            fillColor: $r('sys.color.comp_background_tertiary'),
            contentColor: this.confirmedOrder !== undefined ? ThemeConstants.BRAND_PRIMARY : ThemeConstants.TEXT_PRIMARY,
            action: (): void => { this.onEditChapterOrder() },
          })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .justifyContent(FlexAlign.SpaceBetween)
      .margin({ top: ThemeConstants.SPACE_SM })
      .onSizeChange((_old: SizeOptions, size: SizeOptions): void => { this.toolbarWidth = Number(size.width) })

      // Clip only the changing band. Keep the hit extension inside this clip
      // and out of the first card, including when the last line folds away.
      Column() {
        if (this.drawnTags.length > 0) this.ActiveFilterStrip()
        // An empty Column drops its padding on device. Reserve the same 5 vp
        // even at zero tags, so the unfiltered gap stays at SPACE_MD.
        Row().height(KomaChipSize.COMPACT_STRIP_HIT_EXTENSION).hitTestBehavior(HitTestMode.None)
      }
      .width('100%').alignItems(HorizontalAlign.Start).clip(true)
      .renderFit(RenderFit.TOP_LEFT)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ bottom: ThemeConstants.SPACE_MD - KomaChipSize.COMPACT_STRIP_HIT_EXTENSION })
  }

  build() {
    ListItemGroup({ header: this.SectionHeader(), space: 0 }) {
      if (this.displayedChapters.length === 0) {
        ListItem() {
          this.EmptyChapters()
        }
        .transition(TransitionEffect.OPACITY)
      } else {
        Repeat<MangaChapterItem>(this.displayedChapters)
          .each((ri: RepeatItem<MangaChapterItem>) => {
            ListItem() {
              this.ChapterRow(ri)
            }
            .width('100%')
            .padding({
              left: ThemeConstants.LIST_SECTION_INSET,
              right: ThemeConstants.LIST_SECTION_INSET,
              top: ri.index === 0 ? ThemeConstants.LIST_SECTION_INSET : 0,
              // The native group reserves the separator's own stroke height;
              // a second per-cell spacer would increase every row.
              bottom: ri.index === this.displayedChapters.length - 1 ? ThemeConstants.LIST_SECTION_INSET : 0,
            })
            .backgroundColor(ThemeConstants.CARD)
            .borderRadius({
              topLeft: ri.index === 0 ? ThemeConstants.RADIUS_CARD : 0,
              topRight: ri.index === 0 ? ThemeConstants.RADIUS_CARD : 0,
              bottomLeft: ri.index === this.displayedChapters.length - 1 ? ThemeConstants.RADIUS_CARD : 0,
              bottomRight: ri.index === this.displayedChapters.length - 1 ? ThemeConstants.RADIUS_CARD : 0,
            })
            .clip(true)
            .attributeModifier(this.rowMotion.item(this.scroller, ri.index))
            .zIndex(this.rowMotion.itemZIndex(this.scroller, ri.index))
          })
          .key((chapter: MangaChapterItem): string => chapter.id)
          .virtualScroll()
      }
    }
    .width('100%')
    // Match the library filter: open at the native medium detent and expand for longer filter lists.
    .bindSheet($$this.filtersShown, this.ChapterFiltersSheet, komaModalSheetOptions({
      detents: [SheetSize.MEDIUM, SheetSize.LARGE], showClose: false,
      enableOutsideInteractive: false, scrollSizeMode: ScrollSizeMode.CONTINUOUS,
      onDisappear: (): void => { this.onChapterFiltersDismissed() },
    }))
    // The native group owns separators across virtualized, independently
    // clipped cells. Chapter/open/download/selection handlers stay independent.
    .divider({ strokeWidth: 0.5, color: ThemeConstants.DIVIDER,
      startMargin: ThemeConstants.LIST_SECTION_INSET + ThemeConstants.SPACE_LG,
      endMargin: ThemeConstants.LIST_SECTION_INSET })
  }
}
