import { RouterHelper } from '../common/RouterHelper'
import { playLongPressHaptic } from '../utils/LongPressHaptic'
import { komaContextMenuOptions, komaMenuOptions } from '../theme/KomaPopupOptions'
import { AppStrings } from '../i18n/AppStrings'
import { connectLanguageState, LanguageState } from '../state/LanguageState'
import { connectLibraryCoverLayout } from '../state/LibraryCoverLayoutState'
import { SelectionControls } from '../state/LibraryMotion'
import { LibraryGridMotion, removeRetainedKeys } from '../state/LibraryGridMotion'
import { KomaActionButton } from './ui/KomaActionButton'
import { KomaEmptyState } from './ui/KomaEmptyState'
import { KomaMenuChip } from './ui/KomaMenuChip'
import { MangaDetailSectionTitle } from './MangaDetailHeader'
import { conciseCardOptions } from './ui/ConciseListRow'
import { ChapterSortBasis, ChapterSortDirection, MangaChapterDownloadStatus, MangaChapterItem } from '../model/MangaDetailModels'
import { ThemeConstants } from '../theme/ThemeConstants'
import { common } from '@kit.AbilityKit'
import { UIContext, UIUtils } from '@kit.ArkUI'
import { HdsListItemCard, SuffixCustomBuilder } from '@kit.UIDesignKit'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { ChapterListPreferencesStore, ChapterReadFilter } from '../model/ChapterListPreferencesStore'
import { ChapterSortPolicy, compareChapterSort } from '../model/ChapterSortOrder'
import { chapterCategoryLabel, chapterEditionLabel } from '../model/ChapterOrderWorkbenchState'
import { ChapterEdition, ChapterMetadataFilter, defaultSkipAutoContinue, ReaderChapterOrder, filterChapterMetadata, previousUnreadChapterIds,
  projectReaderChapterOrder } from '../model/ReaderChapterSequence'
import { sourceCatalogDirection } from '../model/SourceChapterChronology'
import type { SourceChapterOrder } from '../sourceRuntime/SourceChapterOrder'
export { ChapterReadFilter } from '../model/ChapterListPreferencesStore'

const CHAPTER_MENU_HOLD_MS: number = 380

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
  @Trace bookmarkFilter: 'all' | 'bookmarked' | 'unbookmarked' = 'all'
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
  @Local private languageState: LanguageState = connectLanguageState()
  @Param presentation: ChapterListPresentation = new ChapterListPresentation()
  @Param scroller: ListScroller = new ListScroller()
  @Param groupIndex: number = 0
  @Event firstVisibleChapter: () => number = (): number => -1
  @Local private displayedChapters: MangaChapterItem[] = []
  private displayedComicId: string = ''
  private readonly rowMotion: LibraryGridMotion = new LibraryGridMotion()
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

  @Monitor('sortedChapters')
  private reportDisplayOrder(): void {
    // Share the list's own ordering with the route. Selection operations can
    // derive IDs on demand without copying the whole catalog on first layout.
    this.onDisplayOrderChange(this.sortedChapters)
  }

  // Selection, playback and persistence use sortedChapters immediately.
  // Keep only the rendered array at the old order until List has supplied
  // its actual row rectangles. Reuse never starts a new transition.
  @Monitor('sortedChapters')
  private displayChapterRows(): void {
    const next = UIUtils.getTarget(this.sortedChapters)
    const first = this.firstVisibleChapter()
    if (this.displayedComicId !== this.comicId || first < 0) {
      this.rowMotion.reset()
      this.displayedComicId = this.comicId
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
    if (this.presentation.editionFilter && this.catalogResolved &&
      (!this.hasEditionFilter || !this.availableEditions.includes(this.presentation.editionFilter))) {
      this.presentation.editionFilter = ''
    }
    if (this.presentation.selectedChapterIds.size > 0) {
      // A phone progress refresh can rebuild rows during a server preview.
      // Preserve this selection's identity unless an ID really left the filter.
      const kept = this.selectedIdsInFilter()
      if (kept.length !== this.presentation.selectedChapterIds.size) {
        this.presentation.selectedChapterIds = new Set<string>(kept)
      }
    }
  }

  private selectedIdsInFilter(): string[] {
    return Array.from(new Set<string>(this.sortedChapterIds.filter((id: string): boolean =>
      this.presentation.selectedChapterIds.has(id))))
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
      if (order !== undefined) {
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
    if (this.hasEditionFilter && this.presentation.editionFilter) {
      filtered = filtered.filter((chapter: MangaChapterItem): boolean =>
        (this.confirmedOrder?.edition?.(chapter.id) ?? 'serial') === this.presentation.editionFilter)
    }
    return filterChapterMetadata(filtered, this.presentation)
  }

  private sortLabel(): string {
    const direction = s(this.storageSortDirection(this.presentation.sortDirection) === ChapterSortDirection.FORWARD
      ? 'chapter_list_sort_forward' : 'chapter_list_sort_reverse')
    return s(this.sortBasisLabel(this.presentation.sortBasis)) + ' · ' + direction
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
        return 'chapter_list_sort_source_order'
    }
  }

  private filterLabel(): string {
    if (this.presentation.readFilter === ChapterReadFilter.UNREAD) {
      return s('chapter_list_filter_unread')
    }
    if (this.presentation.readFilter === ChapterReadFilter.READ) {
      return s('chapter_list_filter_read')
    }
    if (this.presentation.readFilter === ChapterReadFilter.DOWNLOADED) {
      return s('chapter_list_filter_downloaded')
    }
    return s('chapter_list_filter_all')
  }

  @Computed
  private get availableEditions(): ChapterEdition[] {
    return this.confirmedOrder?.availableEditions?.() ?? []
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

  private setEditionFilter(edition: ChapterEdition | ''): void {
    this.presentation.editionFilter = edition
    this.rebuildDataSource()
  }

  private languageFilterLabel(): string {
    if (this.presentation.languageFilter.length === 0) {
      return s('chapter_list_filter_language')
    }
    return `${s('chapter_list_filter_language')}: ${this.formatLanguage(this.presentation.languageFilter)}`
  }

  private groupFilterLabel(): string {
    if (this.presentation.groupFilter.length === 0) {
      return s('chapter_list_filter_group')
    }
    return `${s('chapter_list_filter_group')}: ${this.presentation.groupFilter}`
  }

  private setSortBasis(basis: ChapterSortBasis): void {
    if (this.presentation.sortBasis === basis) return
    const displayedDirection = this.storageSortDirection(this.presentation.sortDirection)
    this.presentation.sortBasis = basis
    this.presentation.sortDirection = this.storageSortDirection(displayedDirection)
    this.savePreferences()
  }

  private setSortDirection(direction: ChapterSortDirection): void {
    if (this.presentation.sortDirection === direction) return
    this.presentation.sortDirection = direction
    this.savePreferences()
  }

  private setReadFilter(readFilter: ChapterReadFilter): void {
    this.presentation.readFilter = readFilter
    this.rebuildDataSource()
    this.savePreferences()
  }

  private setLanguageFilter(language: string): void {
    this.presentation.languageFilter = language
    this.rebuildDataSource()
    this.savePreferences()
  }

  private setGroupFilter(group: string): void {
    this.presentation.groupFilter = group
    this.rebuildDataSource()
    this.savePreferences()
  }

  private hasActiveFilters(): boolean {
    return this.presentation.sortBasis !== ChapterSortBasis.SOURCE_ORDER ||
      this.presentation.sortDirection !== this.defaultSortDirection ||
      this.presentation.readFilter !== ChapterReadFilter.ALL ||
      this.presentation.languageFilter.length > 0 ||
      this.presentation.groupFilter.length > 0 || this.presentation.bookmarkFilter !== 'all' ||
      (this.hasEditionFilter && this.presentation.editionFilter !== '')
  }

  private shouldShowLanguageFilter(): boolean {
    return this.presentation.languageFilter.length > 0 || this.chapterVariantOptions.languages.length > 1
  }

  private shouldShowGroupFilter(): boolean {
    return this.presentation.groupFilter.length > 0 || this.chapterVariantOptions.groups.length > 1
  }

  private resetFilters(): void {
    if (!this.hasActiveFilters()) {
      return
    }
    this.presentation.sortBasis = ChapterSortBasis.SOURCE_ORDER
    this.presentation.sortDirection = this.defaultSortDirection
    this.presentation.readFilter = ChapterReadFilter.ALL
    this.presentation.languageFilter = ''
    this.presentation.groupFilter = ''
    this.presentation.bookmarkFilter = 'all'
    this.presentation.editionFilter = ''
    this.rebuildDataSource()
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
      this.presentation.languageFilter = ''
      changed = true
    }
    if (this.presentation.groupFilter.length > 0 && !options.groups.includes(this.presentation.groupFilter.trim())) {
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
  }

  aboutToDisappear(): void {
    this.rowMotion.reset()
  }

  @Monitor('comicId')
  private restorePreferences(): void {
    if (this.presentation.comicId === this.comicId) return
    this.presentation.comicId = this.comicId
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
    }
  }

  @Builder
  private FilterMenu() {
    Menu() {
      MenuItem({ content: s('chapter_list_filter_all') })
        .onClick(() => {
          this.setReadFilter(ChapterReadFilter.ALL)
        })
      MenuItem({ content: s('chapter_list_filter_unread') })
        .onClick(() => {
          this.setReadFilter(ChapterReadFilter.UNREAD)
        })
      MenuItem({ content: s('chapter_list_filter_read') })
        .onClick(() => {
          this.setReadFilter(ChapterReadFilter.READ)
        })
      MenuItem({ content: s('chapter_list_filter_downloaded') })
        .onClick(() => {
          this.setReadFilter(ChapterReadFilter.DOWNLOADED)
        })
    }
  }

  @Builder
  private BookmarkFilterMenu() {
    Menu() {
      MenuItem({ content: s('common_all') }).onClick(() => { this.setBookmarkFilter('all') })
      MenuItem({ content: s('chapter_filter_bookmarked') }).onClick(() => { this.setBookmarkFilter('bookmarked') })
      MenuItem({ content: s('chapter_filter_unbookmarked') }).onClick(() => { this.setBookmarkFilter('unbookmarked') })
    }
  }

  private setBookmarkFilter(value: 'all' | 'bookmarked' | 'unbookmarked'): void {
    this.presentation.bookmarkFilter = value
    this.rebuildDataSource()
    this.savePreferences()
  }

  @Builder
  private LanguageFilterMenu() {
    Menu() {
      MenuItem({ content: s('chapter_list_filter_language_all') })
        .onClick(() => {
          this.setLanguageFilter('')
        })
      ForEach(this.chapterVariantOptions.languages, (language: string) => {
        MenuItem({ content: this.formatLanguage(language) })
          .onClick(() => {
            this.setLanguageFilter(language)
          })
      }, (language: string) => language)
    }
  }

  @Builder
  private EditionFilterMenu() {
    Menu() {
      MenuItem({ content: s('chapter_organize_edition_all') }).onClick(() => { this.setEditionFilter('') })
      ForEach(this.availableEditions, (edition: ChapterEdition): void => {
        MenuItem({ content: chapterEditionLabel(edition) }).onClick(() => { this.setEditionFilter(edition) })
      }, (edition: ChapterEdition): string => edition)
    }
  }

  @Builder
  private GroupFilterMenu() {
    Menu() {
      MenuItem({ content: s('chapter_list_filter_group_all') })
        .onClick(() => {
          this.setGroupFilter('')
        })
      ForEach(this.chapterVariantOptions.groups, (group: string) => {
        MenuItem({ content: group })
          .onClick(() => {
            this.setGroupFilter(group)
          })
      }, (group: string) => group)
    }
  }

  @Builder
  private ReadStateMenu(ri: RepeatItem<MangaChapterItem>) {
    Menu() {
      if (this.serverWork) {
        MenuItem({ content: s('suwayomi_select_chapter') }).onClick(() => {
          if (this.presentation.selectionMode || !this.sortedChapterIdSet.has(ri.item.id)) return
          this.presentation.setSelectionMode(true, this.getUIContext())
          this.setChapterSelected(ri.item.id, true)
        })
      }
      if (this.serverDownloadable && this.serverDownloads?.has(ri.item.id)) {
        MenuItem({ content: s(this.serverDownloads?.get(ri.item.id) ? 'suwayomi_delete_download' : 'suwayomi_server_download') })
          .onClick(() => { this.onServerDownload(ri.item.id, this.serverDownloads?.get(ri.item.id) === true) })
      }
      if (this.chapterCommentsAvailable) {
        MenuItem({ content: s('source_comments_chapter') }).onClick(() => {
          this.onChapterComments(ri.item.id, ri.item.title)
        })
      }
      MenuItem({ content: s(ri.item.isBookmarked ? 'chapter_bookmark_remove' : 'chapter_bookmark_add') })
        .onClick(() => { this.onBookmarkChapter(ri.item.id, ri.item.isBookmarked !== true) })
      MenuItem({ content: s('chapter_list_menu_mark_read') })
        .onClick(() => {
          this.onMarkChapterReadState(ri.item.id, true)
        })
      MenuItem({ content: s('chapter_list_menu_mark_unread') })
        .onClick(() => {
          this.onMarkChapterReadState(ri.item.id, false)
        })
      MenuItem({ content: s('chapter_list_menu_mark_previous_read') })
        .enabled(previousUnreadChapterIds(this.chapters, ri.item.id).length > 0)
        .onClick(() => {
          const ids = previousUnreadChapterIds(this.chapters, ri.item.id)
          this.onMarkFilteredChaptersReadState(ids, true, ChapterBatchScope.PREVIOUS)
        })
      if (ri.item.localReadingIndex !== undefined ||
        (ri.item.isDownloaded && (ri.item.downloadStatus === undefined || ri.item.downloadStatus === 'downloaded'))) {
        MenuItem({ content: s('chapter_export_cbz') }).enabled(!this.archiveBusy)
          .onClick(() => { this.onExportChapter(ri.item.id, false) })
        MenuItem({ content: s('chapter_share_cbz') }).enabled(!this.archiveBusy)
          .onClick(() => { this.onExportChapter(ri.item.id, true) })
      }
    }
  }

  @Builder
  private EmptyChapters() {
    KomaEmptyState({
      title: this.chapters.length === 0 ? s('chapter_list_empty_title') : s('chapter_list_filtered_empty_title'),
      message: this.chapters.length === 0 ? s('chapter_list_empty_message') : s('chapter_list_filtered_empty_message'),
      actionLabel: s('common_reset'),
      showAction: this.chapters.length > 0 && this.hasActiveFilters(),
      action: () => {
        this.resetFilters()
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
        .onClick(() => { if (!this.presentation.selectionMode) this.readStateMenuChapterId = ri.item.id })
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
            .onClick(() => { this.onRemoveChapterDownload(ri.item.id, true) })
        } else {
          if (ri.item.downloadStatus !== 'downloaded') {
            MenuItem({ content: s('common_retry') }).onClick(() => { this.onDownloadChapter(ri.item.id) })
          }
          MenuItem({ content: s(ri.item.downloadStatus === 'downloaded'
            ? 'downloads_action_delete_files' : 'downloads_clear_task') })
            .onClick(() => { this.onRemoveChapterDownload(ri.item.id, false) })
        }
        MenuItem({ content: s(this.serverWork ? 'suwayomi_device_downloads_title' : 'route_downloads_title') })
          .onClick(() => { RouterHelper.pushDownloads() })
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
          .onClick(() => { if (!this.presentation.selectionMode) this.downloadMenuChapterId = ri.item.id })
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
      .onClick(() => {
        if (!this.presentation.selectionMode && !ri.item.isDownloaded) {
          this.onDownloadChapter(ri.item.id)
        }
      })
    }
  }

  @Builder
  private OrganizationBadge(label: string, ink: ResourceColor, fill: ResourceColor) {
    Text(label).fontSize(ThemeConstants.FONT_SIZE_TAG).fontColor(ink).backgroundColor(fill)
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
          if (this.chapterCategory(ri.item)) this.OrganizationBadge(this.chapterCategory(ri.item),
            this.isMiscChapter(ri.item) ? ThemeConstants.ORGANIZE_WARNING : ThemeConstants.ORGANIZE_CATEGORY,
            this.isMiscChapter(ri.item) ? ThemeConstants.ORGANIZE_WARNING_FILL : ThemeConstants.ORGANIZE_CATEGORY_FILL)
          if (this.confirmedOrder?.skipAutoContinue?.(ri.item.id) === true) {
            this.OrganizationBadge(s('chapter_organize_skip_badge'), ThemeConstants.ORGANIZE_WARNING,
              ThemeConstants.ORGANIZE_WARNING_FILL)
          }
          if (this.chapterEditionBadge(ri.item)) {
            this.OrganizationBadge(this.chapterEditionBadge(ri.item), ThemeConstants.ORGANIZE_INFO,
              ThemeConstants.ORGANIZE_INFO_FILL)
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
    if (this.presentation.selectionMode || this.readStateMenuChapterId.length > 0) return
    this.readStateMenuChapterId = chapterId
    playLongPressHaptic()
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
          if (!this.presentation.selectionMode && this.readStateMenuChapterId !== ri.item.id) this.onOpenChapter(ri.item.id)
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
  private SectionHeader() {
    Column({ space: ThemeConstants.SPACE_SM }) {
      MangaDetailSectionTitle(this.formatString('chapter_list_title', [this.sortedChapters.length, this.chapters.length]))

      if (this.confirmedOrder !== undefined && !this.presentation.selectionMode) {
        KomaActionButton({
          label: s(this.presentation.sortBasis === ChapterSortBasis.SOURCE_ORDER
            ? 'chapter_order_active' : 'chapter_order_switch'),
          icon: $r('sys.symbol.list_bullet'), compact: true, kind: 'secondary',
          action: (): void => {
            if (this.presentation.sortBasis === ChapterSortBasis.SOURCE_ORDER) this.onEditChapterOrder()
            else this.setSortBasis(ChapterSortBasis.SOURCE_ORDER)
          },
        })
      }

      Row({ space: ThemeConstants.SPACE_SM }) {
        Flex({ wrap: FlexWrap.Wrap }) {
          Row() {
            KomaMenuChip({ label: this.filterLabel(), active: this.presentation.readFilter !== ChapterReadFilter.ALL })
          }
          .margin({ right: ThemeConstants.SPACE_SM, bottom: ThemeConstants.SPACE_SM })
          .bindMenu(this.FilterMenu(), komaMenuOptions())
          Row() {
            KomaMenuChip({ label: s(this.presentation.bookmarkFilter === 'all' ? 'chapter_bookmarks' :
              this.presentation.bookmarkFilter === 'bookmarked' ? 'chapter_filter_bookmarked' : 'chapter_filter_unbookmarked'),
              active: this.presentation.bookmarkFilter !== 'all' })
          }
          .margin({ right: ThemeConstants.SPACE_SM, bottom: ThemeConstants.SPACE_SM })
          .bindMenu(this.BookmarkFilterMenu(), komaMenuOptions())
          if (this.shouldShowLanguageFilter()) {
            Row() {
              KomaMenuChip({ label: this.languageFilterLabel(), active: this.presentation.languageFilter.length > 0 })
            }
            .margin({ right: ThemeConstants.SPACE_SM, bottom: ThemeConstants.SPACE_SM })
            .bindMenu(this.LanguageFilterMenu(), komaMenuOptions())
          }
          if (this.shouldShowGroupFilter()) {
            Row() {
              KomaMenuChip({ label: this.groupFilterLabel(), active: this.presentation.groupFilter.length > 0 })
            }
            .margin({ right: ThemeConstants.SPACE_SM, bottom: ThemeConstants.SPACE_SM })
            .bindMenu(this.GroupFilterMenu(), komaMenuOptions())
          }
          if (this.hasEditionFilter) {
            Row() {
              KomaMenuChip({ label: this.presentation.editionFilter ? chapterEditionLabel(this.presentation.editionFilter) :
                s('chapter_organize_edition_all'), active: this.presentation.editionFilter !== '' })
            }
            .id('chapter-list-edition-filter')
            .margin({ right: ThemeConstants.SPACE_SM, bottom: ThemeConstants.SPACE_SM })
            .bindMenu(this.EditionFilterMenu(), komaMenuOptions())
          }
          Row() {
            KomaMenuChip({ label: this.sortLabel(), active: this.presentation.sortBasis !== ChapterSortBasis.SOURCE_ORDER ||
              this.presentation.sortDirection !== this.defaultSortDirection })
          }
          .margin({ right: ThemeConstants.SPACE_SM, bottom: ThemeConstants.SPACE_SM })
          .bindMenu(this.SortMenu(), komaMenuOptions())
          if (this.hasActiveFilters()) {
            KomaActionButton({
              label: s('common_reset'),
              kind: 'ghost',
              compact: true,
              controlHeight: ThemeConstants.ACTION_CHIP_HEIGHT,
              action: () => {
                this.resetFilters()
              },
            })
              .margin({ right: ThemeConstants.SPACE_SM, bottom: ThemeConstants.SPACE_SM })
          }
        }
        .layoutWeight(1)

        // Keep the shortcut at the right edge as filters wrap. More also omits chapter actions with no results.
        if (this.chapterOrderAvailable && !this.presentation.selectionMode && this.sortedChapters.length > 0) {
          KomaActionButton({
            componentId: 'chapter-list-ai-order',
            icon: $r('sys.symbol.AI'),
            label: s('chapter_order_tidy_short'),
            accessibilityLabel: s('chapter_order_review'),
            kind: 'secondary',
            compact: true,
            controlHeight: ThemeConstants.ACTION_CHIP_HEIGHT,
            horizontalPadding: ThemeConstants.SPACE_SM,
            fillColor: $r('sys.color.comp_background_tertiary'),
            contentColor: this.confirmedOrder !== undefined ? ThemeConstants.BRAND_PRIMARY : ThemeConstants.TEXT_PRIMARY,
            action: (): void => { this.onEditChapterOrder() },
          })
          .margin({ bottom: ThemeConstants.SPACE_SM })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ bottom: ThemeConstants.SPACE_MD })
  }

  build() {
    ListItemGroup({ header: this.SectionHeader(), space: 0 }) {
      if (this.displayedChapters.length === 0) {
        ListItem() {
          this.EmptyChapters()
        }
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
    // The native group owns separators across virtualized, independently
    // clipped cells. Chapter/open/download/selection handlers stay independent.
    .divider({ strokeWidth: 0.5, color: ThemeConstants.DIVIDER,
      startMargin: ThemeConstants.LIST_SECTION_INSET + ThemeConstants.SPACE_LG,
      endMargin: ThemeConstants.LIST_SECTION_INSET })
  }
}
