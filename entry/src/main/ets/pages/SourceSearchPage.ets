import type { SourceSelectionFeed, SourceSelectionFilterContext } from '../viewmodel/MangaMigrationProvider'
import { ResultEntrance } from '../state/ResultEntrance'
import { SourceSearchPresetSheetHost } from '../components/SourceSearchPresetSheetHost'
import { SourceAuthenticationSheetHost } from '../components/SourceAuthenticationSheetHost'
import { SourceAuthenticationRequest } from '../sourceRuntime/SourceAuthenticationService'
import { komaSheetOptions, komaToastOptions, komaShowToast } from "../theme/KomaPopupOptions"
import { common } from '@kit.AbilityKit'
import { HdsNavigationMenuItemOptions } from '@kit.UIDesignKit'
import { SourceSettingsSheetHost } from '../components/SourceSettingsSheetHost'
import { MangaWebRouteParam } from '../common/RouterHelper'
import { SourceWebSessionSheet, sourceWebSessionSheetOptions } from '../components/SourceWebSessionSheet'
import { appSourceWebSessionStore } from '../sourceRuntime/SourceWebSessionStore'
import { SourceWebChallengeScope } from '../sourceRuntime/SourceWebChallengeGate'
import { SourceMangaGrid } from '../components/SourceMangaGrid'
import { SOURCE_SEARCH_TITLE_BOTTOM_HEIGHT } from '../components/SourceSearchTitleField'
import { SourcePaginationFooter } from '../components/SourcePaginationFooter'
import { KomaEmptyState } from '../components/ui/KomaEmptyState'
import { MangaGridItem } from '../components/MangaGridItem'
import { connectLayoutSafeArea, LayoutSafeAreaState } from '../state/LayoutSafeAreaState'
import { gridFallbackContainerWidth } from '../utils/GridColumns'
import { libraryCoverGridColumnCount, libraryCoverGridGap } from '../utils/LibraryCoverLayout'
import { connectLibraryCoverLayout, LibraryCoverLayoutState } from '../state/LibraryCoverLayoutState'
import { SourceFiltersSheetScaffold } from '../components/SourceFiltersSheetScaffold'
import { sourceFilterSheetOptions } from '../components/SourceFilterSheetOptions'
import { SourceFilterControlValue } from '../components/SourceFilterControls'
import { AppStrings } from '../i18n/AppStrings'
import { openSourceWebSession, prepareSourceWebSession } from '../sourceRuntime/SourceWebSessionNavigation'
import { safeSearchDiagnostic } from '../model/SearchStateMapper'
import { SourceFilter, SourceManga, sourceFiltersForQuery } from '../model/SourceModels'
import { connectLanguageState, LanguageState } from '../state/LanguageState'
import { SourceSearchRouteChromeState } from '../state/SourceRouteChromeState'
import { ThemeConstants } from '../theme/ThemeConstants'
import { BrowseViewModel } from '../viewmodel/BrowseViewModel'
import { SourceRuntimeRegistryInstalledSourceSummary } from '../sourceRuntime/SourceRuntimeRegistry'

import { LibraryStore } from '../model/LibraryStore'
import { SourceBrowsePreferencesStore } from '../model/SourceBrowsePreferencesStore'
import { connectSourceBrowseState, SourceBrowseState } from '../state/SourceBrowseState'
import { projectSourceLibrary, sourceLibraryKeys, SourceLibraryItem } from '../model/SourceLibraryProjection'

function s(name: string): string {
  return AppStrings.get(name)
}

interface SourceSearchGridRow {
  key: string
  kind: 'manga' | 'loading' | 'empty' | 'error' | 'footer'
  manga?: SourceManga
  inLibrary?: boolean
  bottomPadding: number
}
interface SourceSearchGridProjection {
  rows: SourceSearchGridRow[]
  fullRowIndexes: number[]
}

@ComponentV2
export struct SourceSearchPage {
  @Param feed?: SourceSelectionFeed = undefined
  @BuilderParam selectionFilters: (params: SourceSelectionFilterContext) => void = this.EmptySelectionFilters
  @Param selectionMode: boolean = false
  @Event onMangaSelected: (manga: SourceManga) => void = (_manga: SourceManga) => {}
  @Param source: SourceRuntimeRegistryInstalledSourceSummary = {
    sourceId: '',
    displayName: '',
    version: '',
    wasmByteCount: 0,
    importStatus: 'staged',
    networkEnabled: false,
    httpEnabled: false,
    enabled: true,
    language: '',
    nsfw: false,
    status: 'staged',
    capabilities: [],
  }
  @Param libraryStore?: LibraryStore = undefined
  @Param libraryRevision: number = 0
  @Local private sourceBrowseState: SourceBrowseState = connectSourceBrowseState()

  @Computed
  private get shelvedKeys(): Set<string> {
    if (this.feed) return this.feed.shelved
    void this.libraryRevision
    return sourceLibraryKeys(this.libraryStore?.listSourceComicSummaries(this.source.sourceId) ?? [])
  }

  @Param viewModel: BrowseViewModel = new BrowseViewModel()
  @Param chrome: SourceSearchRouteChromeState = new SourceSearchRouteChromeState()
  private readonly entrance: ResultEntrance = new ResultEntrance()
  @Local private languageState: LanguageState = connectLanguageState()
  @Local private query: string = ''
  @Local private safeArea: LayoutSafeAreaState = connectLayoutSafeArea()
  @Local private coverLayout: LibraryCoverLayoutState = connectLibraryCoverLayout()
  @Local private filtersShown: boolean = false
  @Local private presetRequestSeq: number = 0
  private openPresetsAfterFilters: boolean = false
  private searchTimer: number = 0
  private handledFilterRequestSeq: number = 0
  private handledRefreshRequestSeq: number = 0

  @Local private webChallengeShown: boolean = false
  @Local private webChallengeParams: MangaWebRouteParam = { url: '', title: '' }
  private webChallengeClosing: boolean = false
  private webChallengeId: number = 0
  private webChallengeScope: SourceWebChallengeScope = 'browse'

  @Monitor('chrome.visible', 'chrome.formRouteActive', 'viewModel.browseWebChallenge', 'viewModel.searchWebChallenge')
  private handleWebChallenge(): void {
    if (this.feed) return
    if (!this.chrome.visible) {
      this.viewModel.cancelFilterDataLoad()
      if (!this.chrome.formRouteActive) this.closeWebChallenge()
      return
    }
    if (this.webChallengeShown || this.webChallengeClosing) return
    const receipt = this.viewModel.searchWebChallenge
    if (receipt === null || receipt.sourceId !== this.source.sourceId) return
    if (!this.viewModel.claimWebChallenge(receipt.scope, receipt.id, this.chrome.visible)) return
    const source = this.currentSource()
    const params = prepareSourceWebSession(source.sourceId, source.displayName, receipt.requestHandle)
    if (params === undefined) {
      this.viewModel.cancelWebChallenge(receipt.scope, receipt.id)
      return
    }
    this.webChallengeId = receipt.id
    this.webChallengeScope = receipt.scope
    if (params.sourceSession !== undefined) params.sourceSession.allowClearanceRetry = receipt.allowClearanceRetry
    this.webChallengeParams = params
    this.webChallengeShown = true
  }

  private closeWebChallenge(): void {
    if (this.webChallengeShown) this.webChallengeClosing = true
    this.webChallengeShown = false
    this.cancelPresentedWebChallenge()
  }

  private cancelPresentedWebChallenge(): void {
    const session = this.webChallengeParams.sourceSession
    if (session !== undefined) appSourceWebSessionStore.cancel(session.sourceId, session.sessionId)
    if (this.webChallengeId > 0) this.viewModel.cancelWebChallenge(this.webChallengeScope, this.webChallengeId)
    this.webChallengeId = 0
  }

  private completeWebChallenge(): void {
    const id = this.webChallengeId
    const scope = this.webChallengeScope
    this.webChallengeClosing = true
    this.webChallengeId = 0
    this.webChallengeShown = false
    if (id > 0) void this.viewModel.completeWebChallenge(scope, id, this.chrome.formRouteActive)
  }

  private finishWebChallengeDismiss(): void {
    this.webChallengeClosing = true
    this.cancelPresentedWebChallenge()
    this.webChallengeClosing = false
    this.handleWebChallenge()
  }

  @Builder
  private WebChallengeSheet() {
    SourceWebSessionSheet({
      params: this.webChallengeParams,
      autoRetryOnClearance: this.webChallengeParams.sourceSession?.allowClearanceRetry ?? false,
      canProbeOriginal: (): boolean => { return this.viewModel.canRetryWebChallenge(this.webChallengeScope, this.webChallengeId, this.chrome.visible) },
      onClose: () => { this.closeWebChallenge() },
      onCompleted: () => { this.completeWebChallenge() },
    })
  }


  @Monitor('chrome.refreshRequestSeq')
  private handleSourceSessionReturn(): void {
    if (this.chrome.refreshRequestSeq <= this.handledRefreshRequestSeq) return
    this.handledRefreshRequestSeq = this.chrome.refreshRequestSeq
    if (this.feed) { this.feed.retry(); return }
    if (!this.searchFiltersReady) {
      void this.initializeSearch(true)
      return
    }
    if (!this.viewModel.hasActiveSearch) {
      return
    }
    if (this.viewModel.searchErrorMessage.length > 0 && !this.viewModel.loadingSearch) {
      void this.viewModel.retrySearchPage()
      return
    }
    void this.viewModel.runSearch(this.currentSource(), this.viewModel.searchQuery, false, undefined,
      this.viewModel.searchQuery.trim().length === 0)
  }

  @Monitor('languageState.revision', 'chrome.visible')
  private refreshSourceLanguage(): void {
    if (!this.feed && this.chrome.visible) void this.viewModel.refreshSourceLanguage()
  }

  @Local private authentication: SourceAuthenticationRequest | null = null
  private handledAuthenticationRequestSeq: number = 0
  private authenticationFingerprint(): string {
    const source = this.currentSource()
    return JSON.stringify([source.sourceId, source.version, source.wasmByteCount, this.chrome.query,
      this.viewModel.selectedListingId, this.viewModel.browseFilterValues, this.viewModel.searchFilterValues])
  }
  @Monitor('chrome.authenticationRequestSeq')
  private handleAuthenticationRequest(): void {
    if (this.chrome.authenticationRequestSeq <= this.handledAuthenticationRequestSeq) return
    this.handledAuthenticationRequestSeq = this.chrome.authenticationRequestSeq
    if (!this.chrome.visible || this.currentSource().authentication === undefined) return
    if (this.canAuthenticateSource()) { this.authenticateSource(); return }
    const fingerprint = this.authenticationFingerprint()
    this.authentication = new SourceAuthenticationRequest(this.currentSource().sourceId,
      (): boolean => this.chrome.formRouteActive && this.authenticationFingerprint() === fingerprint,
      async (): Promise<void> => { this.chrome.markRefreshNeeded(); this.chrome.resume() }, undefined, true)
  }

  private canAuthenticateSource(): boolean {
    return this.viewModel.searchAuthentication !== null
  }
  private authenticateSource(): void {
    this.authentication = this.viewModel.authenticationRequest('search', (): boolean => this.chrome.formRouteActive)
  }

  private canVerifySource(): boolean {
    return this.viewModel.searchNeedsWebSession && (this.currentSource().webSessionOrigins ?? []).length > 0
  }

  private verifySource(): void {
    const source = this.currentSource()
    if (!openSourceWebSession(source.sourceId, source.displayName, () => { this.chrome.markRefreshNeeded() })) {
      komaShowToast(this.getUIContext(), komaToastOptions({ message: s('source_web_not_allowed') }))
    }
  }

  private handledQueryChangeSeq: number = 0
  private handledQuerySubmitSeq: number = 0
  private searchInitializationStarted: boolean = false
  private searchInitEpoch: number = 0
  private searchFiltersReady: boolean = false
  private routeActive: boolean = false
  @Event onMangaTap: (manga: SourceManga) => void = (_manga: SourceManga) => {}

  private currentSource(): SourceRuntimeRegistryInstalledSourceSummary {
    return this.viewModel.sourceSummaryForId(this.source.sourceId) ?? this.source
  }

  private clearPendingSearchTimer(): void {
    if (this.searchTimer > 0) {
      clearTimeout(this.searchTimer)
      this.searchTimer = 0
    }
  }

  private scheduleSearch(value: string): void {
    this.query = value
    this.syncTitleActions()
    this.clearPendingSearchTimer()
    if (!this.searchFiltersReady) {
      return
    }
    if (this.feed) {
      this.feed.editing()
      if (!value.trim()) this.feed.search('')
      else this.searchTimer = setTimeout((): void => {
        this.feed?.search(this.query)
        this.searchTimer = 0
      }, 300)
      return
    }
    if (value.trim().length === 0) {
      this.viewModel.clearSearch(this.currentSource())
      return
    }
    this.searchTimer = setTimeout(() => {
      void this.viewModel.runSearch(this.currentSource(), this.query)
      this.searchTimer = 0
    }, 300)
  }

  private submitSearch(value: string): void {
    this.query = value
    this.syncTitleActions()
    this.clearPendingSearchTimer()
    if (this.feed) { this.feed.search(value); return }
    if (!this.searchFiltersReady) {
      return
    }
    if (value.trim().length === 0) {
      this.viewModel.clearSearch(this.currentSource())
      return
    }
    void this.viewModel.submitSearch(this.currentSource(), value)
  }

  private rerunSearchIfReady(): void {
    if (this.searchFiltersReady && (this.query.trim().length > 0 || this.viewModel.useSearchForFilters)) {
      this.clearPendingSearchTimer()
      void this.viewModel.runSearch(this.currentSource(), this.query, false, undefined, true)
    }
  }

  private retrySearch(): void {
    this.clearPendingSearchTimer()
    if (this.feed) { this.feed.retry(); return }
    if (!this.searchFiltersReady) {
      void this.initializeSearch()
      return
    }
    if (!this.viewModel.hasActiveSearch) {
      return
    }
    void this.viewModel.retrySearchPage()
  }

  private setSearchFilterValue(filter: SourceFilter, value: SourceFilterControlValue | undefined): void {
    if (this.viewModel.setSearchFilterValue(filter.id, value)) {
      this.rerunSearchIfReady()
    }
  }

  private hasActiveSearchFilters(): boolean {
    if (this.feed) return this.feed.hasFilters()
    return this.viewModel.hasSearchFilterChanges(this.query)
  }

  private hasRuntimeFilters(): boolean {
    return this.runtimeFilters().length > 0
  }

  private runtimeFilters(): SourceFilter[] {
    return sourceFiltersForQuery(this.viewModel.filters, this.query, this.viewModel.useSearchForFilters)
  }

  private isFilteredEmptySearch(): boolean {
    return this.viewModel.hasActiveSearch && this.hasActiveSearchFilters()
  }

  private resetSearchFilters(): void {
    if (this.feed) { this.feed.resetFilters(this.query); return }
    this.viewModel.resetSearchFilters(this.query)
    this.submitSearch(this.query)
  }

  private openFilters(): void {
    if (this.feed) {
      this.getUIContext().getFocusController().clearFocus()
      this.filtersShown = true
      return
    }
    this.filtersShown = true
    void this.loadFilterData()
  }

  private async loadFilterData(): Promise<void> {
    const error = await this.viewModel.fetchSourceFilterData()
    if (this.filtersShown && error.length > 0) komaShowToast(this.getUIContext(), komaToastOptions({ message: error }))
  }

  private closeFilters(): void {
    this.filtersShown = false
  }

  private finishFiltersDismiss(): void {
    this.closeFilters()
    if (!this.openPresetsAfterFilters) return
    this.openPresetsAfterFilters = false
    if (this.chrome.visible) this.presetRequestSeq++
  }

  private presetActions(): HdsNavigationMenuItemOptions[] {
    if (this.selectionMode || !this.viewModel.sourceCanSearch(this.currentSource())) return []
    return [{ content: { label: s('source_search_presets'), icon: $r('sys.symbol.bookmark'),
      isEnabled: this.searchFiltersReady, action: (): void => {
        this.openPresetsAfterFilters = true
        this.closeFilters()
      } } }]
  }

  private syncTitleActions(): void {
    if (this.feed) { this.chrome.filtersAvailable = true; return }
    const source = this.currentSource()
    this.chrome.authenticationAvailable = source.enabled && source.authentication !== undefined
    this.chrome.webLoginAvailable = source.enabled && source.authentication?.kind === 'web'
    this.chrome.webSessionAvailable = source.enabled && (source.webSessionOrigins ?? []).length > 0
    this.chrome.filtersAvailable = this.hasRuntimeFilters() ||
      (!this.selectionMode && this.searchFiltersReady && this.viewModel.sourceCanSearch(source))
  }

  @Monitor('chrome.filterRequestSeq')
  private handleTitleFilterRequest(): void {
    const requestSeq = this.chrome.filterRequestSeq
    if (requestSeq <= this.handledFilterRequestSeq) {
      return
    }
    this.handledFilterRequestSeq = requestSeq
    this.openFilters()
  }

  @Monitor('chrome.queryChangeSeq')
  private handleTitleQueryChange(): void {
    const requestSeq = this.chrome.queryChangeSeq
    if (requestSeq <= this.handledQueryChangeSeq) {
      return
    }
    this.handledQueryChangeSeq = requestSeq
    this.scheduleSearch(this.chrome.query)
  }

  @Monitor('chrome.querySubmitSeq')
  private handleTitleQuerySubmit(): void {
    const requestSeq = this.chrome.querySubmitSeq
    if (requestSeq <= this.handledQuerySubmitSeq) {
      return
    }
    this.handledQuerySubmitSeq = requestSeq
    this.submitSearch(this.chrome.query)
  }

  @Monitor('viewModel.filters')
  private syncTitleActionsFromViewModel(): void {
    this.syncTitleActions()
  }

  private emptySearchTitle(): string {
    if (this.query.trim().length === 0 && !this.viewModel.hasActiveSearch) {
      return s('source_search_empty_idle_title')
    }
    if (!this.selectionMode && this.sourceBrowseState.hideInLibrary && this.viewModel.searchResults.length > 0) return s('source_all_in_library')
    return this.isFilteredEmptySearch() ? s('source_search_filtered_empty_title') : s('source_search_empty_results_title')
  }

  private emptySearchMessage(): string {
    if (this.query.trim().length === 0 && !this.viewModel.hasActiveSearch) {
      return s('source_search_empty_idle_message')
    }
    if (!this.selectionMode && this.sourceBrowseState.hideInLibrary && this.viewModel.searchResults.length > 0) return s('source_all_in_library_hint')
    return this.isFilteredEmptySearch() ? s('source_search_filtered_empty_message') : s('source_search_empty_results_message')
  }

  @Builder
  private EmptySearch() {
    KomaEmptyState({
      title: this.emptySearchTitle(),
      message: this.emptySearchMessage(),
      actionLabel: s('common_reset'),
      showAction: this.isFilteredEmptySearch(),
      action: () => {
        this.resetSearchFilters()
      },
    })
  }

  @Builder
  private SearchErrorState() {
    KomaEmptyState({
      title: this.canAuthenticateSource() ? s(this.chrome.webLoginAvailable ? 'source_web_login_required' : 'source_login_required') :
        s('source_search_error_title'),
      message: this.canAuthenticateSource() || this.viewModel.searchErrorMessage === s('search_state_failed')
        ? '' : this.viewModel.searchErrorMessage,
      actionLabel: this.canAuthenticateSource() ? s(this.chrome.webLoginAvailable ? 'source_web_login' : 'source_login') :
        this.canVerifySource() ? s('source_web_open') : s('common_retry'),
      showAction: !this.searchFiltersReady || this.viewModel.hasActiveSearch,
      action: () => {
        if (this.canAuthenticateSource()) this.authenticateSource()
        else if (this.canVerifySource()) this.verifySource()
        else this.retrySearch()
      },
    })
  }

  @Monitor('viewModel.searchResults')
  private onNewResults(): void {
    if (this.selectionMode || this.viewModel.searchPage !== 1) return
    this.entrance.grid(this.getUIContext(), this.gridProjection.rows, this.chrome.visible && !this.viewModel.loadingSearch)
  }

  @Computed
  private get gridProjection(): SourceSearchGridProjection {
    const rows: SourceSearchGridRow[] = []
    // Migration matching must retain its complete candidate list.
    const visible = projectSourceLibrary(this.viewModel.searchResults, this.shelvedKeys,
      !this.selectionMode && this.sourceBrowseState.hideInLibrary)
    if (visible.length === 0) {
      const kind: 'loading' | 'error' | 'empty' = this.viewModel.loadingSearch ? 'loading' : this.viewModel.searchErrorMessage.length > 0 ? 'error' : 'empty'
      rows.push({ key: kind, kind, bottomPadding: ThemeConstants.SPACE_MD })
    } else {
      const width = this.safeArea.windowWidthVp > 0 ? this.safeArea.windowWidthVp : gridFallbackContainerWidth()
      const columns = libraryCoverGridColumnCount(this.safeArea.gridWidth(width,
        libraryCoverGridGap(this.coverLayout.gridSpacing)), this.coverLayout.gridSpacing, this.coverLayout.gridColumnWidth)
      const lastRowStart = Math.floor((visible.length - 1) / columns) * columns
      visible.forEach((item: SourceLibraryItem, index: number) => {
        rows.push({ key: `manga:${item.manga.sourceId}:${item.manga.id}`, kind: 'manga', manga: item.manga,
          inLibrary: item.inLibrary,
          bottomPadding: index >= lastRowStart ? ThemeConstants.SPACE_MD : ThemeConstants.SPACE_LG })
      })
      rows.push({ key: 'footer', kind: 'footer', bottomPadding: ThemeConstants.SPACE_MD })
    }
    const fullRowIndexes: number[] = []
    rows.forEach((row: SourceSearchGridRow, index: number) => {
      if (row.kind !== 'manga') fullRowIndexes.push(index)
    })
    return { rows, fullRowIndexes }
  }

  @Computed
  private get paginationItemIndex(): number {
    return this.chrome.visible && !this.viewModel.loadingSearch && this.viewModel.hasMoreSearch &&
      this.viewModel.searchErrorMessage.length === 0 ? this.gridProjection.rows.length - 1 : -1
  }

  @Builder
  private GridRowContent(row: RepeatItem<SourceSearchGridRow>) {
    if (row.item.kind === 'manga' && this.selectionMode) {
      Column() {
        MangaGridItem({ manga: row.item.manga!, inLibrary: row.item.inLibrary === true, reserveTitleSpace: true,
          coverOptions: this.feed?.cover(row.item.manga!),
          onMangaTap: (selected: SourceManga) => { this.onMangaSelected(selected) } })
      }.width('100%')
      .priorityGesture(LongPressGesture({ repeat: false }).onAction((): void => { this.onMangaTap(row.item.manga!) }))
    } else if (row.item.kind === 'manga') {
      MangaGridItem({ manga: row.item.manga!, inLibrary: row.item.inLibrary === true, arriving: this.entrance.entering(row.item.key),
        onMangaTap: (selected: SourceManga) => { this.onMangaTap(selected) } })
    } else if (row.item.kind === 'loading') {
      this.LoadingSearchState()
    } else if (row.item.kind === 'error') {
      this.SearchErrorState()
    } else if (row.item.kind === 'empty') {
      this.EmptySearch()
    } else {
      SourcePaginationFooter({
        isLoading: this.viewModel.loadingSearch,
        hasMore: this.viewModel.hasMoreSearch,
        isError: this.viewModel.searchErrorMessage.length > 0,
        errorMessage: this.viewModel.searchErrorMessage.length > 0
          ? `${this.viewModel.searchErrorMessage} · ${s('common_retry')}` : '',
        onRetry: () => { this.retrySearch() },
      })
    }
  }

  @Builder
  private EmptySelectionFilters(_params: SourceSelectionFilterContext) {}

  @Builder
  private SearchFiltersSheet() {
    if (this.feed) {
      this.selectionFilters({ feed: this.feed, query: this.query,
        close: (): void => { this.clearPendingSearchTimer(); this.closeFilters() } })
    } else {
      this.NativeSearchFiltersSheet()
    }
  }

  @Builder
  private NativeSearchFiltersSheet() {
    SourceFiltersSheetScaffold({
      title: s('common_filter'),
      additionalActions: this.presetActions(),
      resetLabel: s('common_reset'),
      showReset: this.hasActiveSearchFilters(),
      resetEnabled: !this.viewModel.loadingSearch,
      filters: this.runtimeFilters(),
      values: this.viewModel.searchFilterValues,
      optionsLoading: this.viewModel.loadingFilterData,
      onFilterChange: (filter: SourceFilter, value: SourceFilterControlValue | undefined) => {
        this.setSearchFilterValue(filter, value)
      },
      onApplyText: (changes: Record<string, string>) => {
        if (this.viewModel.applySearchTextFilters(changes)) this.rerunSearchIfReady()
      },
      onClose: () => {
        this.closeFilters()
      },
      onReset: () => {
        this.resetSearchFilters()
      },
    })
  }

  @Builder
  private LoadingSearchState() {
    Column({ space: ThemeConstants.SPACE_MD }) {
      LoadingProgress()
        .width(ThemeConstants.LOADING_SIZE_LARGE)
        .height(ThemeConstants.LOADING_SIZE_LARGE)
        .color(ThemeConstants.BRAND_PRIMARY)
      Text(s('common_loading'))
        .fontSize(ThemeConstants.FONT_SIZE_META)
        .fontColor(ThemeConstants.TEXT_SECONDARY)
        .textAlign(TextAlign.Center)
    }
    .width('100%')
    .height(260)
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
  }

  aboutToDisappear(): void {
    this.feed?.dispose()
    this.viewModel.cancelFilterDataLoad()
    this.closeWebChallenge()
    this.routeActive = false
    this.clearPendingSearchTimer()
  }

  aboutToAppear(): void {
    this.routeActive = true
    void new SourceBrowsePreferencesStore(this.getUIContext().getHostContext() as common.UIAbilityContext).load().catch(() => {})
    if (this.feed) {
      this.searchFiltersReady = true
      this.query = this.chrome.query
      this.handledQueryChangeSeq = this.chrome.queryChangeSeq
      this.handledQuerySubmitSeq = this.chrome.querySubmitSeq
      this.syncTitleActions()
      this.feed.attachSearch(this.query)
      return
    }
    this.viewModel.loadInstalledSources(this.source.sourceId)
    this.viewModel.setSearchMatchMode(this.chrome.matchMode)
    this.query = this.chrome.query
    this.syncTitleActions()
    void this.initializeSearch()
  }

  private async initializeSearch(force: boolean = false): Promise<void> {
    if (!force && this.searchInitializationStarted) {
      return
    }
    this.searchInitializationStarted = true
    const initEpoch = ++this.searchInitEpoch
    const current = (): boolean => this.routeActive && initEpoch === this.searchInitEpoch
    this.viewModel.loadingSearch = true
    this.viewModel.searchErrorMessage = ''
    try {
      await this.viewModel.ensureSearchFilters(this.currentSource(), this.chrome.initialQuery.length === 0, current)
    } catch (error) {
      if (current()) {
        this.searchInitializationStarted = false
        this.viewModel.searchErrorMessage = safeSearchDiagnostic(error as Error).userText
      }
      return
    } finally {
      if (current()) {
        this.viewModel.loadingSearch = false
      }
    }
    if (!current()) {
      return
    }
    this.searchFiltersReady = true
    this.syncTitleActions()
    this.handledQueryChangeSeq = this.chrome.queryChangeSeq
    this.handledQuerySubmitSeq = this.chrome.querySubmitSeq
    this.query = this.chrome.query
    if (this.query.trim().length > 0) {
      this.submitSearch(this.query)
    }
  }

  build() {
    if (this.languageState.effectiveLocale.length >= 0) {
      Stack() {
        if (!this.feed) {
          SourceSearchPresetSheetHost({
            sourceId: this.source.sourceId, query: this.query, active: this.chrome.visible,
            requestSeq: this.presetRequestSeq, viewModel: this.viewModel,
            onApply: (query: string): void => {
              this.chrome.query = query
              this.query = query
              this.rerunSearchIfReady()
            },
          })
          SourceAuthenticationSheetHost({ request: this.authentication, active: this.chrome.formRouteActive })
          SourceSettingsSheetHost({
            sourceId: this.source.sourceId,
            sourceName: this.source.displayName,
            requestSeq: this.chrome.settingsRequestSeq,
            active: this.chrome.formRouteActive,
            onAvailabilityChanged: (available: boolean) => { this.chrome.settingsAvailable = available },
            onSettingsSaved: () => {
              this.chrome.markRefreshNeeded()
              this.chrome.resume()
            },
          })
          Column() {}
            .width(0)
            .height(0)
            .bindSheet($$this.webChallengeShown, this.WebChallengeSheet,
              sourceWebSessionSheetOptions(() => { this.finishWebChallengeDismiss() }))
        }
        SourceMangaGrid({
          titleSearch: this.chrome,
          scroller: this.chrome.scroller,
          useSharedColumnWidth: true,
          contentItemCount: this.gridProjection.rows.length,
          fullRowIndexes: this.gridProjection.fullRowIndexes,
          pinnedOverlayHeight: SOURCE_SEARCH_TITLE_BOTTOM_HEIGHT,
          paginationItemIndex: this.paginationItemIndex,
          onPaginationRequested: () => {
            if (this.paginationItemIndex < 0) return
            if (this.feed) void this.feed.load(true)
            else void this.viewModel.loadMoreSearch()
          },
        }) {
          Repeat<SourceSearchGridRow>(this.gridProjection.rows)
            .each((row: RepeatItem<SourceSearchGridRow>) => {
              GridItem() { this.GridRowContent(row) }
                .padding({ bottom: row.item.bottomPadding })
                .clip(false)
            })
            .key((row: SourceSearchGridRow): string => row.key)
            .virtualScroll()
        }
      }
      .width('100%')
      .height('100%')
      .bindSheet($$this.filtersShown, this.SearchFiltersSheet,
        komaSheetOptions(sourceFilterSheetOptions(() => {
          this.finishFiltersDismiss()
        })))
    }
  }
}
