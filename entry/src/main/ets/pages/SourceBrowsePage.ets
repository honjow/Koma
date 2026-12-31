import { restoreCatalogCell } from '../state/SourceCatalogMotion'
import { SuwayomiSourceFeed } from '../viewmodel/SuwayomiSourceFeed'
import { SuwayomiFilters } from './SuwayomiFilters'
import { suwayomiComicId, SuwayomiFilterChange } from '../remote/SuwayomiModels'
import { SourceListingSelector } from '../components/SourceListingSelector'
import { ResultEntrance } from '../state/ResultEntrance'
import { connectMangaDetailTransition, MangaDetailTransitionState } from '../state/MangaDetailTransitionState'
import { HdsNavigationMenuItemOptions } from '@kit.UIDesignKit'
import { SourceSearchPresetSheetHost } from '../components/SourceSearchPresetSheetHost'
import { SourceAuthenticationSheetHost } from '../components/SourceAuthenticationSheetHost'
import { SourceAuthenticationRequest } from '../sourceRuntime/SourceAuthenticationService'
import { komaSheetOptions, komaToastOptions, komaShowToast } from "../theme/KomaPopupOptions"
import { SourceSettingsSheetHost } from '../components/SourceSettingsSheetHost'
import { MangaWebRouteParam } from '../common/RouterHelper'
import { SourceWebSessionSheet, sourceWebSessionSheetOptions } from '../components/SourceWebSessionSheet'
import { webview } from '@kit.ArkWeb'
import { requestSourceWebFetchBridgeHost } from '../sourceRuntime/SourceWebFetchBridge'
import { appSourceWebSessionStore } from '../sourceRuntime/SourceWebSessionStore'
import { SourceWebChallengeScope } from '../sourceRuntime/SourceWebChallengeGate'
import { SourceMangaGrid } from '../components/SourceMangaGrid'
import { SOURCE_BROWSE_TITLE_BOTTOM_HEIGHT } from '../components/SourceBrowseTitleField'
import { SourcePaginationFooter } from '../components/SourcePaginationFooter'
import { KomaActionButton } from '../components/ui/KomaActionButton'
import { KomaEmptyState } from '../components/ui/KomaEmptyState'
import { MangaGridItem, MangaGridCoverOptions } from '../components/MangaGridItem'
import { gridFallbackContainerWidth } from '../utils/GridColumns'
import { libraryCoverGridColumnCount, libraryCoverGridGap } from '../utils/LibraryCoverLayout'
import { connectLibraryCoverLayout, LibraryCoverLayoutState } from '../state/LibraryCoverLayoutState'
import { LibraryCoverGridAdjustment } from '../state/LibraryCoverGridAdjustment'
import { LibraryGridFrame, LibraryGridMotion } from '../state/LibraryGridMotion'
import { SourceFiltersSheetScaffold } from '../components/SourceFiltersSheetScaffold'
import { sourceFilterSheetOptions } from '../components/SourceFilterSheetOptions'
import { SourceFilterControlValue } from '../components/SourceFilterControls'
import { AppStrings } from '../i18n/AppStrings'
import { openSourceWebSession, prepareSourceWebSession } from '../sourceRuntime/SourceWebSessionNavigation'
import { SourceFilter, SourceManga, sourceFiltersForQuery } from '../model/SourceModels'
import { SourceBrowseLayout, SourceBrowseLayoutPreferences } from '../model/SourceBrowseLayoutPreferences'
import { beginSourceHealthObservation } from '../model/SourceHealthCheck'
import { connectLanguageState, LanguageState } from '../state/LanguageState'
import { connectLayoutSafeArea, LayoutSafeAreaState } from '../state/LayoutSafeAreaState'
import { connectSourceRuntimeState, SourceRuntimeState } from '../state/SourceRuntimeState'
import { SourceBrowseRouteChromeState } from '../state/SourceRouteChromeState'
import { ThemeConstants } from '../theme/ThemeConstants'
import {
  BrowseSourceSectionState,
  BrowseContentState,
  BrowseLoadIntent,
  BrowseViewModel,
  SourceHomeSectionState,
  SourceListingDescriptor,
} from '../viewmodel/BrowseViewModel'
import { SourceRuntimeRegistryInstalledSourceSummary } from '../sourceRuntime/SourceRuntimeRegistry'
import { common } from '@kit.AbilityKit'

import { LibraryStore } from '../model/LibraryStore'
import { SourceBrowsePreferencesStore } from '../model/SourceBrowsePreferencesStore'
import { connectSourceBrowseState, SourceBrowseState } from '../state/SourceBrowseState'
import { projectSourceLibrary, sourceLibraryKeys, sourceLibraryKey, SourceLibraryItem } from '../model/SourceLibraryProjection'
import { Comic, ComicSourceKind, comicDisplayCover } from '../model/ComicModels'

function s(name: string): string {
  return AppStrings.get(name)
}

interface SourceBrowseGridRow {
  key: string
  kind: 'home-header' | 'browse-selector' | 'manga' | 'loading' | 'empty-search' | 'empty-browse' | 'error' | 'footer' | 'empty-library'
  manga?: SourceManga
  inLibrary?: boolean
  visibleMangaCount?: number
  homeSection?: SourceHomeSectionState
  bottomPadding: number
}
interface SourceBrowseGridProjection {
  rows: SourceBrowseGridRow[]
  fullRowIndexes: number[]
  lastMangaIndex: number
}

@ComponentV2
export struct SourceBrowsePage {
  @Local private detailTransition: MangaDetailTransitionState = connectMangaDetailTransition()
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

  @Computed
  private get shelvedCovers(): Map<string, string> {
    void this.libraryRevision
    const covers = new Map<string, string>()
    const comics = this.libraryStore?.listSourceComicSummaries(this.source.sourceId) ?? []
    comics.forEach((comic: Comic): void => {
      if (comic.sourceRuntimeId && comic.remoteResourceId) {
        const cover = comicDisplayCover(comic)
        if (cover !== undefined) covers.set(sourceLibraryKey(comic.sourceRuntimeId, comic.remoteResourceId), cover)
      }
    })
    return covers
  }

  @Param feed?: SuwayomiSourceFeed = undefined
  @Param viewModel: BrowseViewModel = new BrowseViewModel()
  @Param chrome: SourceBrowseRouteChromeState = new SourceBrowseRouteChromeState()
  private readonly entrance: ResultEntrance = new ResultEntrance()
  @Local private languageState: LanguageState = connectLanguageState()
  @Local private safeArea: LayoutSafeAreaState = connectLayoutSafeArea()
  @Local private coverLayout: LibraryCoverLayoutState = connectLibraryCoverLayout()
  @Local private gridAdjustment: LibraryCoverGridAdjustment = new LibraryCoverGridAdjustment()
  private readonly gridMotion: LibraryGridMotion = new LibraryGridMotion()
  @Local private sourceRuntimeState: SourceRuntimeState = connectSourceRuntimeState()
  private pendingSourceRuntimeRevision: number = 0
  @Local private filtersShown: boolean = false
  @Local private presetRequestSeq: number = 0
  private openPresetsAfterFilters: boolean = false
  @Local private listingMenuOpen: boolean = false
  private handledFilterRequestSeq: number = 0
  private handledRefreshRequestSeq: number = 0

  @Local private webChallengeShown: boolean = false
  @Local private webChallengeParams: MangaWebRouteParam = { url: '', title: '' }
  private webChallengeClosing: boolean = false
  private webChallengeId: number = 0
  private webChallengeScope: SourceWebChallengeScope = 'browse'

  @Monitor('chrome.visible', 'chrome.formRouteActive', 'viewModel.browseWebChallenge', 'viewModel.searchWebChallenge')
  private handleWebChallenge(): void {
    if (!this.chrome.visible) {
      this.viewModel.cancelFilterDataLoad()
      if (!this.chrome.formRouteActive) this.closeWebChallenge()
      return
    }
    if (this.webChallengeShown || this.webChallengeClosing) return
    const receipt = this.isSearchActive() ? this.viewModel.searchWebChallenge : this.viewModel.browseWebChallenge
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
    const bridgeSource = this.webChallengeParams.sourceSession?.sourceId
    const bridgeUrl = this.webChallengeParams.url
    if (bridgeSource !== undefined && bridgeSource.length > 0 && bridgeUrl.length > 0) {
      // The root host owns the WebView; browse only hands over the granted URL.
      requestSourceWebFetchBridgeHost(bridgeSource, bridgeUrl)
    }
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
    if (this.feed) {
      void this.feed.load(false)
      return
    }
    if (this.isSearchActive()) void this.viewModel.runSearch(this.currentSource(), this.viewModel.searchQuery)
    else if (this.viewModel.browseErrorIntent !== BrowseLoadIntent.NONE) this.retryBrowseError()
    else void this.loadBrowse(BrowseLoadIntent.REFRESH, true)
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
    return (this.isSearchActive() ? this.viewModel.searchAuthentication : this.viewModel.browseAuthentication) !== null
  }
  private authenticateSource(): void {
    this.authentication = this.viewModel.authenticationRequest(this.isSearchActive() ? 'search' : 'browse',
      (): boolean => this.chrome.formRouteActive)
  }

  private canVerifySource(): boolean {
    const needsSession = this.isSearchActive() ? this.viewModel.searchNeedsWebSession : this.viewModel.browseNeedsWebSession
    return needsSession && (this.currentSource().webSessionOrigins ?? []).length > 0
  }

  private verifySource(): void {
    const source = this.currentSource()
    if (!openSourceWebSession(source.sourceId, source.displayName, () => { this.chrome.markRefreshNeeded() })) {
      komaShowToast(this.getUIContext(), komaToastOptions({ message: s('source_web_not_allowed') }))
    }
  }

  private searchTimer: number = 0
  private handledQueryChangeSeq: number = 0
  private handledQuerySubmitSeq: number = 0
  @Event onSearchRequested: (source: SourceRuntimeRegistryInstalledSourceSummary) => void =
    (_source: SourceRuntimeRegistryInstalledSourceSummary) => {}
  @Event onMangaTap: (manga: SourceManga) => void = (_manga: SourceManga) => {}

  private listingForHomeSection(section: SourceHomeSectionState): SourceListingDescriptor | undefined {
    if (section.listingId === undefined) {
      return undefined
    }
    return this.viewModel.listings.find((listing: SourceListingDescriptor): boolean => listing.id === section.listingId)
  }

  private hasListingForHomeSection(section: SourceHomeSectionState): boolean {
    return this.listingForHomeSection(section) !== undefined
  }

  private openHomeSectionListing(section: SourceHomeSectionState): void {
    const listing = this.listingForHomeSection(section)
    if (listing !== undefined) {
      this.switchBrowseDestination(listing)
    }
  }

  private switchBrowseDestination(listing?: SourceListingDescriptor): void {
    if ((listing?.id ?? '') === this.viewModel.selectedListingId) return
    this.chrome.scroller.scrollTo({ xOffset: 0, yOffset: 0 })
    if (this.feed && listing) this.feed.changeListing(listing)
    else if (listing === undefined) void this.viewModel.selectBrowseHome()
    else void this.viewModel.selectBrowseListing(listing)
  }

  private hasBrowseContent(): boolean {
    return this.viewModel.homeSections.length > 0 || this.viewModel.browseSections.some((section: BrowseSourceSectionState): boolean => {
      return section.manga.length > 0
    })
  }

  private isBlockingBrowseLoading(): boolean {
    return this.viewModel.browseContentState === BrowseContentState.UNRESOLVED ||
      (this.viewModel.browseContentState === BrowseContentState.LOADING && this.listingChoiceCount() === 0)
  }

  private isSearchActive(): boolean {
    return this.feed?.searching ?? this.viewModel.hasActiveSearch
  }

  private clearPendingSearchTimer(): void {
    if (this.searchTimer !== 0) {
      clearTimeout(this.searchTimer)
      this.searchTimer = 0
    }
  }

  private scheduleBrowseSearch(value: string): void {
    this.clearPendingSearchTimer()
    if (value.trim().length === 0) {
      if (this.feed) this.feed.search('')
      else this.viewModel.clearSearch(this.currentSource())
      return
    }
    this.feed?.editing()
    this.searchTimer = setTimeout(() => {
      if (this.feed) this.feed.search(value)
      else void this.viewModel.runSearch(this.currentSource(), value)
      this.searchTimer = 0
    }, 300)
  }

  private submitBrowseSearch(value: string): void {
    this.clearPendingSearchTimer()
    if (value.trim().length === 0) {
      if (this.feed) this.feed.search('')
      else this.viewModel.clearSearch(this.currentSource())
      return
    }
    if (this.feed) this.feed.search(value)
    else void this.viewModel.submitSearch(this.currentSource(), value)
  }

  @Monitor('chrome.queryChangeSeq')
  private handleTitleQueryChange(): void {
    const requestSeq = this.chrome.queryChangeSeq
    if (requestSeq <= this.handledQueryChangeSeq) {
      return
    }
    this.handledQueryChangeSeq = requestSeq
    this.scheduleBrowseSearch(this.chrome.query)
    this.syncTitleActions()
  }

  @Monitor('chrome.querySubmitSeq')
  private handleTitleQuerySubmit(): void {
    const requestSeq = this.chrome.querySubmitSeq
    if (requestSeq <= this.handledQuerySubmitSeq) {
      return
    }
    this.handledQuerySubmitSeq = requestSeq
    this.submitBrowseSearch(this.chrome.query)
    this.syncTitleActions()
  }

  @Monitor('chrome.clearListingRevision')
  private leaveListingSearch(): void {
    this.clearPendingSearchTimer()
    this.feed?.search('', [])
  }

  @Monitor('chrome.listingOffsetRevision')
  private restoreListingPosition(): void {
    const feed = this.feed
    if (!feed) return
    const ticket = this.chrome.listingOffsetRevision
    restoreCatalogCell(this.getUIContext(), this.chrome.scroller, feed.restoredIndex, feed.restoredY,
      (): boolean => this.chrome.visible && ticket === this.chrome.listingOffsetRevision)
  }

  aboutToDisappear(): void {
    this.feed?.dispose()
    this.chrome.onLayoutSelected = undefined
    this.gridMotion.reset()
    this.viewModel.cancelFilterDataLoad()
    this.closeWebChallenge()
    this.clearPendingSearchTimer()
  }

  private shouldLoadBrowseOnAppear(): boolean {
    if (this.viewModel.loadingBrowse) {
      return false
    }
    const current = this.currentSource()
    const selected = this.viewModel.selectedSource
    if (selected?.sourceId !== current.sourceId ||
      selected?.version !== current.version ||
      selected?.wasmByteCount !== current.wasmByteCount) {
      return true
    }
    return this.viewModel.browseContentState === BrowseContentState.UNRESOLVED
  }

  private currentSource(): SourceRuntimeRegistryInstalledSourceSummary {
    return this.viewModel.sourceSummaryForId(this.source.sourceId) ?? this.source
  }

  private reloadBrowse(): void {
    void this.loadBrowse(BrowseLoadIntent.INITIAL)
  }

  private async refreshBrowse(): Promise<void> {
    await this.loadBrowse(BrowseLoadIntent.REFRESH)
  }

  private async loadBrowse(intent: BrowseLoadIntent, force: boolean = false): Promise<void> {
    if (this.viewModel.loadingBrowse && !force) {
      return
    }
    try {
      await this.viewModel.loadBrowseHome(this.currentSource(), intent)
    } finally {
      if (this.pendingSourceRuntimeRevision > 0) {
        this.pendingSourceRuntimeRevision = 0
        this.reloadBrowse()
      }
    }
  }

  private retryBrowseError(): void {
    void this.viewModel.retryBrowseFailure()
  }

  private setRuntimeFilterValue(filter: SourceFilter, value: SourceFilterControlValue | undefined): void {
    // This page owns both listings and source search. The shared sheet must
    // target the visible result's scope, including its saved values and busy
    // state (CURRENT_STATUS: SOURCE_FILTERS).
    if (this.hasSearchFilterQuery()) {
      if (this.viewModel.setSearchFilterValue(filter.id, value)) {
        this.submitFilterSearch()
      }
      return
    }
    void this.viewModel.setBrowseFilterValue(filter.id, value)
  }

  private resetRuntimeFilters(): void {
    if (this.hasSearchFilterQuery()) {
      this.viewModel.resetSearchFilters(this.chrome.query)
      this.submitBrowseSearch(this.chrome.query)
      return
    }
    void this.viewModel.resetBrowseFilters()
  }

  private hasRuntimeFilters(): boolean {
    return this.runtimeFilters().length > 0
  }

  private hasSearchFilterQuery(): boolean {
    return this.viewModel.useSearchForFilters || this.chrome.query.trim().length > 0
  }

  private runtimeFilters(): SourceFilter[] {
    if (!this.hasSearchFilterQuery() && !this.viewModel.browseListingAllowsFilters()) return []
    return sourceFiltersForQuery(this.viewModel.filters, this.chrome.query, this.viewModel.useSearchForFilters)
  }

  private submitFilterSearch(): void {
    this.clearPendingSearchTimer()
    void this.viewModel.runSearch(this.currentSource(), this.chrome.query, false, undefined, true)
  }

  private shouldOfferSearchFromEmptyState(): boolean {
    if (this.feed) return false
    const source = this.currentSource()
    return !this.viewModel.sourceCanBrowse(source) && this.viewModel.sourceCanSearch(source)
  }

  private canOpenSearchPresets(): boolean {
    return this.hasSearchFilterQuery() && this.viewModel.sourceCanSearch(this.currentSource())
  }

  private openFilters(): void {
    if (this.feed) {
      this.getUIContext().getFocusController().clearFocus()
      this.filtersShown = true
      return
    }
    if (!this.hasRuntimeFilters() && !this.canOpenSearchPresets()) return
    if (this.viewModel.useSearchForFilters) void this.viewModel.ensureSearchFilters(this.currentSource())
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
    if (!this.canOpenSearchPresets()) return []
    return [{ content: { label: s('source_search_presets'), icon: $r('sys.symbol.bookmark'),
      isEnabled: !this.viewModel.loadingSearch, action: (): void => {
        this.openPresetsAfterFilters = true
        this.closeFilters()
      } } }]
  }

  private syncTitleActions(): void {
    if (this.feed) {
      this.chrome.filtersAvailable = true
      return
    }
    const source = this.currentSource()
    this.chrome.authenticationAvailable = source.enabled && source.authentication !== undefined
    this.chrome.webLoginAvailable = source.enabled && source.authentication?.kind === 'web'
    this.chrome.webSessionAvailable = source.enabled && (source.webSessionOrigins ?? []).length > 0
    this.chrome.filtersAvailable = this.hasRuntimeFilters() || this.canOpenSearchPresets()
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

  @Monitor('viewModel.filters', 'viewModel.selectedListingId')
  private syncTitleActionsFromViewModel(): void {
    this.syncTitleActions()
  }

  @Builder
  private ListingMenu() {
    Menu() {
      if (this.viewModel.homeAvailable) {
        MenuItem({ content: s('common_home') })
          .selected(this.viewModel.selectedListingId.length === 0)
          .selectIcon(true)
          .onClick(() => {
            this.listingMenuOpen = false
            this.switchBrowseDestination()
          })
      }
      ForEach(this.viewModel.listings, (listing: SourceListingDescriptor) => {
        MenuItem({ content: this.listingLabel(listing) })
          .selected(this.viewModel.selectedListingId === listing.id)
          .selectIcon(true)
          .onClick(() => {
            this.listingMenuOpen = false
            this.switchBrowseDestination(listing)
          })
      }, (listing: SourceListingDescriptor) => listing.id)
    }
  }

  private openListingMenu(): void {
    if (this.listingChoiceCount() > 1 && this.viewModel.browseLoadIntent !== BrowseLoadIntent.INITIAL) {
      this.listingMenuOpen = true
    }
  }

  private listingChoiceCount(): number {
    return this.viewModel.listings.length + (this.viewModel.homeAvailable ? 1 : 0)
  }

  private selectedListingName(): string {
    if (this.viewModel.homeAvailable && this.viewModel.selectedListingId.length === 0) return s('common_home')
    const listing = this.viewModel.listings.find((item: SourceListingDescriptor): boolean =>
      item.id === this.viewModel.selectedListingId)
    return listing === undefined ? '' : this.listingLabel(listing)
  }

  private listingLabel(listing: SourceListingDescriptor): string {
    // Localize the standard tabs without renaming a site's actual categories or rankings.
    if ((listing.kind === 'popular' || listing.id === 'popular' || listing.id === 'listing:popular') &&
      ['Popular', '热门', '熱門'].includes(listing.name)) return s('common_popular')
    if ((listing.kind === 'latest' || listing.id === 'latest' || listing.id === 'listing:latest') &&
      ['Latest', 'Latest Updates', '最新', '最近更新'].includes(listing.name)) return s('source_listing_recent_updates')
    return listing.name
  }

  @Builder
  private ListingSelector() {
    SourceListingSelector({
      label: this.selectedListingName(), selectable: this.listingChoiceCount() > 1,
      opened: this.listingMenuOpen, menu: (): void => { this.ListingMenu() },
      open: (): void => { this.openListingMenu() }, dismiss: (): void => { this.listingMenuOpen = false },
      count: this.viewModel.selectedListingId.length > 0 && this.viewModel.browsePage === 1 &&
        !this.viewModel.hasMoreBrowse && this.viewModel.browseContentState === BrowseContentState.CONTENT ?
        this.viewModel.popularManga.length : undefined,
    })
  }

  @Builder
  private HomeSectionHeader(row: RepeatItem<SourceBrowseGridRow>) {
      Row() {
        Text(row.item.homeSection!.title)
          .fontSize(ThemeConstants.FONT_SIZE_H3)
          .fontWeight(FontWeight.Bold)
          .fontColor(ThemeConstants.TEXT_PRIMARY)
        Blank()
        if (this.hasListingForHomeSection(row.item.homeSection!)) {
          KomaActionButton({
            label: s('browse_section_open_listing'),
            kind: 'ghost',
            compact: true,
            isEnabled: !this.viewModel.loadingBrowse,
            action: () => {
              this.openHomeSectionListing(row.item.homeSection!)
            },
          })
        } else {
          Text(s('library_count_books').replace('%s', `${row.item.visibleMangaCount ?? row.item.homeSection!.manga.length}`))
            .fontSize(ThemeConstants.FONT_SIZE_META)
            .fontColor(ThemeConstants.TEXT_SECONDARY)
        }
      }
      .width('100%')
  }

  private changeGridLayout(x: number, y: number, apply: () => void, switchCards: boolean = false): void {
    this.gridMotion.changeColumns(this.getUIContext(), {
      scroller: this.chrome.scroller, x, y,
      itemCount: this.gridProjection.rows.length + 1,
      windowHeight: this.safeArea.windowSizeVp.height,
      motion: this.coverLayout.layoutMotion, switchCards,
      gap: libraryCoverGridGap(this.coverLayout.gridSpacing),
      comicIdAt: (index: number): string | undefined => {
        // Grid index zero is the top inset. A heading, selector or pagination
        // footer cannot identify a cover, and a work can occur in two sections.
        const row = this.gridProjection.rows[index - 1]
        return row?.kind === 'manga' ? this.chrome.transitionSurfaceId + ':' + row.key : undefined
      },
    }, 0, apply)
  }

  private sourceGridColumnCount(): number {
    const width = this.safeArea.windowWidthVp > 0 ? this.safeArea.windowWidthVp : gridFallbackContainerWidth()
    return libraryCoverGridColumnCount(this.safeArea.gridWidth(width,
      libraryCoverGridGap(this.coverLayout.gridSpacing)), this.coverLayout.gridSpacing,
      this.gridAdjustment.width(this.coverLayout.gridColumnWidth))
  }

  private appendMangaRows(rows: SourceBrowseGridRow[], prefix: string, manga: SourceManga[]): void {
    const columns = this.sourceGridColumnCount()
    const visible = projectSourceLibrary(manga, this.shelvedKeys, this.sourceBrowseState.hideInLibrary)
    const lastRowStart = Math.floor((visible.length - 1) / columns) * columns
    visible.forEach((item: SourceLibraryItem, index: number) => {
      rows.push({ key: `${prefix}:manga:${item.manga.sourceId}:${item.manga.id}`, kind: 'manga', manga: item.manga,
        inLibrary: item.inLibrary,
        bottomPadding: index >= lastRowStart ? ThemeConstants.SPACE_MD : ThemeConstants.SPACE_LG })
    })
  }

  @Monitor('viewModel.homeSections', 'viewModel.browseSections', 'viewModel.searchResults')
  private onNewResults(): void {
    const search = this.isSearchActive()
    if ((search ? this.viewModel.searchPage : this.viewModel.browsePage) !== 1 ||
      this.feed && !this.feed.animateResults) return
    const loading = search ? this.viewModel.loadingSearch : this.viewModel.loadingBrowse
    this.entrance.grid(this.getUIContext(), this.gridProjection.rows, this.chrome.visible && !loading)
  }

  @Computed
  private get gridProjection(): SourceBrowseGridProjection {
    const rows: SourceBrowseGridRow[] = []
    if (this.isSearchActive()) {
      if (this.viewModel.loadingSearch && !this.feed?.emptySearchRefreshing && this.viewModel.searchResults.length === 0) {
        rows.push({ key: 'search-loading', kind: 'loading', bottomPadding: ThemeConstants.SPACE_MD })
      } else if (this.viewModel.searchResults.length === 0 && this.viewModel.searchErrorMessage.length > 0) {
        rows.push({ key: 'search-error', kind: 'error', bottomPadding: ThemeConstants.SPACE_MD })
      } else if (this.viewModel.searchResults.length === 0) {
        rows.push({ key: 'search-empty', kind: 'empty-search', bottomPadding: ThemeConstants.SPACE_MD })
      } else {
        this.appendMangaRows(rows, 'search', this.viewModel.searchResults)
        rows.push({ key: 'search-footer', kind: 'footer', bottomPadding: ThemeConstants.SPACE_MD })
      }
    } else if (!this.isBlockingBrowseLoading()) {
      // Keep one selector immediately below the existing pinned search field.
      // It shares the Grid owner; selecting a listing never appends Home rows.
      if (this.listingChoiceCount() > 0) {
        rows.push({ key: 'browse-selector', kind: 'browse-selector', bottomPadding: ThemeConstants.SPACE_MD })
      }
      if (this.viewModel.browseContentState === BrowseContentState.ERROR && !this.hasBrowseContent()) {
        rows.push({ key: 'browse-error', kind: 'error', bottomPadding: ThemeConstants.SPACE_MD })
      } else if (this.viewModel.browseContentState === BrowseContentState.EMPTY) {
        rows.push({ key: 'browse-empty', kind: 'empty-browse', bottomPadding: ThemeConstants.SPACE_MD })
      } else if (this.viewModel.browseContentState !== BrowseContentState.LOADING) {
        this.viewModel.homeSections.forEach((section: SourceHomeSectionState) => {
          const prefix = `home:${section.id}`
          rows.push({ key: `${prefix}:header`, kind: 'home-header', homeSection: section,
            visibleMangaCount: projectSourceLibrary(section.manga, this.shelvedKeys, this.sourceBrowseState.hideInLibrary).length,
            bottomPadding: section.manga.length > 0 ? ThemeConstants.SPACE_MD : ThemeConstants.SPACE_MD * 2 })
          this.appendMangaRows(rows, prefix, section.manga)
        })
        this.viewModel.browseSections.forEach((section: BrowseSourceSectionState) => {
          const prefix = `browse:${section.listing.id}`
          this.appendMangaRows(rows, prefix, section.manga)
        })
        if (this.viewModel.browseContentState === BrowseContentState.ERROR &&
          this.viewModel.errorMessage.length > 0 && this.viewModel.browseErrorIntent !== BrowseLoadIntent.PAGINATION) {
          rows.push({ key: 'browse-error', kind: 'error', bottomPadding: ThemeConstants.SPACE_MD })
        } else if (this.viewModel.browseSections.length > 0) {
          rows.push({ key: 'browse-footer', kind: 'footer', bottomPadding: ThemeConstants.SPACE_MD })
        }
      }
    }
    const hasRawManga = this.isSearchActive() ? this.viewModel.searchResults.length > 0 :
      this.viewModel.homeSections.some((section: SourceHomeSectionState): boolean => section.manga.length > 0) ||
      this.viewModel.browseSections.some((section: BrowseSourceSectionState): boolean => section.manga.length > 0)
    if (hasRawManga && this.sourceBrowseState.hideInLibrary && !rows.some((row: SourceBrowseGridRow): boolean => row.kind === 'manga')) {
      const footer = rows.findIndex((row: SourceBrowseGridRow): boolean => row.kind === 'footer')
      rows.splice(footer < 0 ? rows.length : footer, 0,
        { key: 'hidden-library-empty', kind: 'empty-library', bottomPadding: ThemeConstants.SPACE_MD })
    }
    const fullRowIndexes: number[] = []
    let lastMangaIndex = -1
    rows.forEach((row: SourceBrowseGridRow, index: number) => {
      if (row.kind === 'manga') lastMangaIndex = index
      else fullRowIndexes.push(index)
    })
    return { rows, fullRowIndexes, lastMangaIndex }
  }

  @Computed
  private get paginationItemIndex(): number {
    if (!this.chrome.visible) return -1
    if (this.isSearchActive()) {
      return !this.viewModel.loadingSearch && this.viewModel.hasMoreSearch &&
        this.viewModel.searchErrorMessage.length === 0 ?
          (this.gridProjection.lastMangaIndex >= 0 ? this.gridProjection.lastMangaIndex : this.gridProjection.rows.length - 1) : -1
    }
    if (this.viewModel.loadingBrowse || !this.viewModel.hasMoreBrowse ||
      this.viewModel.browseErrorIntent !== BrowseLoadIntent.NONE) return -1
    const lastMangaIndex = this.gridProjection.lastMangaIndex
    // An empty source page can still advertise a following page. Keep the
    // bottom inset as its continuation anchor until actual cards arrive.
    return lastMangaIndex >= 0 ? lastMangaIndex : this.gridProjection.rows.length
  }

  private rowBottomPadding(row: SourceBrowseGridRow): number {
    if (this.chrome.layout === 'list' && row.kind === 'manga') return ThemeConstants.SPACE_SM
    return row.bottomPadding
  }

  private coverOptions(manga: SourceManga): MangaGridCoverOptions | undefined {
    if (!this.feed) return undefined
    // A server result has no site URL. Use the same internal identity as the
    // detail's comic only for the transition, never for web navigation.
    const server = this.feed.client.serverId
    return { nativeImage: false, sourceKind: ComicSourceKind.SUWAYOMI_REMOTE,
      remoteServerId: server, imageId: manga.id, transitionSourcePath: suwayomiComicId(server, Number(manga.id)) }
  }

  @Builder
  private GridRowContent(row: RepeatItem<SourceBrowseGridRow>) {
    if (row.item.kind === 'manga') {
      MangaGridItem({ arriving: this.entrance.entering(row.item.key), detailTransitionScope: this.chrome.transitionSurfaceId,
        layoutMotion: this.gridMotion,
        layoutCoverId: this.chrome.transitionSurfaceId + ':' + row.item.key,
        coverOptions: this.coverOptions(row.item.manga!),
        coverUriOverride: this.shelvedCovers.get(sourceLibraryKey(row.item.manga!.sourceId, row.item.manga!.id)),
        transitionSourceIsCurrent: (): boolean => this.chrome.visible, manga: row.item.manga!, inLibrary: row.item.inLibrary === true, listLayout: this.chrome.layout === 'list', deferOffscreenCover: true,
        onMangaTap: (selected: SourceManga) => { this.onMangaTap(selected) } })
    } else if (row.item.kind === 'home-header') {
      this.HomeSectionHeader(row)
    } else if (row.item.kind === 'browse-selector') {
      this.ListingSelector()
    } else if (row.item.kind === 'loading') {
      this.LoadingBrowseState()
    } else if (row.item.kind === 'empty-library') {
      KomaEmptyState({ title: s('source_all_in_library'), message: s('source_all_in_library_hint') })
    } else if (row.item.kind === 'empty-search') {
      KomaEmptyState({ title: s('source_search_empty_results_title'),
        message: s('source_search_empty_results_message') })
    } else if (row.item.kind === 'empty-browse') {
      this.EmptyBrowseResults()
    } else if (row.item.kind === 'error') {
      this.BrowseErrorState()
    } else {
      SourcePaginationFooter({
        isLoading: this.isSearchActive() ? this.viewModel.loadingSearch :
          this.viewModel.loadingBrowse && this.viewModel.browseLoadIntent === BrowseLoadIntent.PAGINATION,
        hasMore: this.isSearchActive() ? this.viewModel.hasMoreSearch : this.viewModel.hasMoreBrowse,
        isError: this.isSearchActive() ? this.viewModel.errorMessage.length > 0 :
          this.viewModel.browseErrorIntent === BrowseLoadIntent.PAGINATION,
        errorMessage: this.isSearchActive() && this.viewModel.searchErrorMessage.length > 0
          ? `${this.viewModel.searchErrorMessage} · ${s('common_retry')}` : '',
        onRetry: () => {
          if (this.feed) this.feed.retry()
          else if (this.isSearchActive()) void this.viewModel.retrySearchPage()
          else void this.viewModel.retryBrowseFailure()
        },
      })
    }
  }

  @Builder
  private EmptyBrowseResults() {
    KomaEmptyState({
      title: s('source_browse_empty_results_title'),
      message: s('source_browse_empty_results_message'),
      actionLabel: this.shouldOfferSearchFromEmptyState() ? s('tab_search') : s('common_reset'),
      showAction: this.shouldOfferSearchFromEmptyState() ||
        (this.viewModel.browseListingAllowsFilters() && this.viewModel.filters.length > 0),
      action: () => {
        if (this.shouldOfferSearchFromEmptyState()) {
          this.onSearchRequested(this.currentSource())
        } else {
          void this.viewModel.resetBrowseFilters()
        }
      },
    })
  }

  private browseErrorTitle(): string {
    if (this.canAuthenticateSource()) return s(this.chrome.webLoginAvailable ? 'source_web_login_required' : 'source_login_required')
    if (this.isSearchActive()) return s('source_search_error_title')
    return this.viewModel.browseErrorIntent === BrowseLoadIntent.PAGINATION
      ? s('browse_error_load_more') : s('browse_error_load_home')
  }

  @Builder
  private BrowseErrorState() {
    KomaEmptyState({
      title: this.browseErrorTitle(),
      message: this.canAuthenticateSource() || this.viewModel.errorMessage === this.browseErrorTitle() ||
        (this.isSearchActive() && this.viewModel.errorMessage === s('search_state_failed')) ? '' : this.viewModel.errorMessage,
      actionLabel: this.canAuthenticateSource() ? s(this.chrome.webLoginAvailable ? 'source_web_login' : 'source_login') :
        this.canVerifySource() ? s('source_web_open') : s('common_retry'),
      showAction: true,
      action: () => {
        if (this.feed) this.feed.retry()
        else if (this.canAuthenticateSource()) this.authenticateSource()
        else if (this.canVerifySource()) this.verifySource()
        else if (this.isSearchActive()) void this.viewModel.retrySearchPage()
        else this.retryBrowseError()
      },
    })
  }

  @Builder
  private SourceFiltersSheet() {
    if (this.feed) {
      SuwayomiFilters({
        feed: this.feed,
        onClose: (): void => { this.closeFilters() },
        onApply: (changes: SuwayomiFilterChange[]): void => {
          this.closeFilters()
          this.clearPendingSearchTimer()
          this.feed?.search(this.chrome.query, changes)
        },
      })
    } else {
      this.NativeFiltersSheet()
    }
  }

  @Builder
  private NativeFiltersSheet() {
    SourceFiltersSheetScaffold({
      title: s('common_filter'),
      additionalActions: this.presetActions(),
      resetLabel: s('common_reset'),
      showReset: this.hasRuntimeFilters(),
      resetEnabled: !(this.hasSearchFilterQuery() ? this.viewModel.loadingSearch : this.viewModel.loadingBrowse),
      filters: this.runtimeFilters(),
      values: this.hasSearchFilterQuery() ? this.viewModel.searchFilterValues : this.viewModel.browseFilterValues,
      optionsLoading: this.viewModel.loadingFilterData,
      onFilterChange: (filter: SourceFilter, value: SourceFilterControlValue | undefined) => {
        this.setRuntimeFilterValue(filter, value)
      },
      onApplyText: (changes: Record<string, string>) => {
        if (this.hasSearchFilterQuery()) {
          if (this.viewModel.applySearchTextFilters(changes)) this.submitFilterSearch()
        } else {
          void this.viewModel.applyBrowseTextFilters(changes)
        }
      },
      onClose: () => {
        this.closeFilters()
      },
      onReset: () => {
        this.resetRuntimeFilters()
      },
    })
  }

  @Builder
  private LoadingBrowseState() {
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
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  private BrowseLoadingOverlay(blocking: boolean) {
    Column() {
      Blank().height(this.safeArea.topAvoidHeight + ThemeConstants.TITLE_BAR_HEIGHT +
        (blocking ? 0 : SOURCE_BROWSE_TITLE_BOTTOM_HEIGHT))
      Column() {
        this.LoadingBrowseState()
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)
      Blank().height(this.safeArea.bottomAvoidHeight + ThemeConstants.SPACE_XL)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(blocking ? ThemeConstants.BG_SUB : Color.Transparent)
    .hitTestBehavior(HitTestMode.Transparent)
  }

  aboutToAppear(): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    this.chrome.onLayoutSelected = (layout: SourceBrowseLayout): void => {
      if (this.chrome.layout === layout) return
      // A save can complete in the menu's dismissal transaction. Start the
      // destination's own layout transaction on the next native frame.
      this.getUIContext().postFrameCallback(new LibraryGridFrame((): void => {
        if (!this.chrome.visible) {
          this.chrome.layout = layout
          return
        }
        const size = this.safeArea.windowSizeVp
        this.changeGridLayout(size.width / 2, size.height / 2, (): void => { this.chrome.layout = layout }, true)
      }))
    }
    try {
      this.chrome.layout = new SourceBrowseLayoutPreferences(context).load(this.feed ? this.chrome.sourceId : this.source.sourceId,
        this.feed ? 'private-library:' + this.feed.client.serverId : undefined)
    } catch (_error) {
      // A failed local preference read keeps the route's default grid.
    }
    void new SourceBrowsePreferencesStore(context).load().catch(() => {})
    if (this.feed) {
      this.syncTitleActions()
      this.feed.attach()
      return
    }
    this.viewModel.beginBrowseHealthObservation = (sourceId: string): (() => void) | undefined =>
      beginSourceHealthObservation(sourceId, 'browse')
    // Startup validates the packages. Install, remove and restore publish their
    // changes to the same registry before notifying this destination.
    this.syncTitleActions()
    if (this.shouldLoadBrowseOnAppear()) {
      this.reloadBrowse()
    }
  }

  @Monitor('sourceRuntimeState.revision')
  private refreshCurrentSourceSummary(): void {
    if (this.feed) return
    if (this.viewModel.loadingBrowse) {
      this.pendingSourceRuntimeRevision = this.sourceRuntimeState.revision
      return
    }
    this.syncTitleActions()
    if (this.shouldLoadBrowseOnAppear()) {
      this.reloadBrowse()
    }
  }

  build() {
    if (this.languageState.effectiveLocale.length >= 0) {
      Stack() {
        if (!this.feed) {
          SourceSearchPresetSheetHost({
            sourceId: this.source.sourceId, query: this.chrome.query, active: this.chrome.visible,
            requestSeq: this.presetRequestSeq, viewModel: this.viewModel,
            onApply: (query: string): void => {
              this.chrome.query = query
              this.submitFilterSearch()
              this.syncTitleActions()
            },
          })
          SourceAuthenticationSheetHost({ request: this.authentication, active: this.chrome.formRouteActive })
          SourceSettingsSheetHost({
            sourceId: this.source.sourceId,
            sourceName: this.source.displayName,
            requestSeq: this.chrome.settingsRequestSeq,
            active: this.chrome.formRouteActive,
            sourceRevision: this.sourceRuntimeState.revision,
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
          layoutMotion: this.gridMotion,
          singleColumn: this.chrome.layout === 'list',
          useSharedColumnWidth: true,
          gridAdjustment: this.gridAdjustment,
          onColumnChange: (x: number, y: number, apply: () => void): void => { this.changeGridLayout(x, y, apply) },
          contentItemCount: this.gridProjection.rows.length,
          fullRowIndexes: this.gridProjection.fullRowIndexes,
          pinnedOverlayHeight: SOURCE_BROWSE_TITLE_BOTTOM_HEIGHT,
          withPullRefresh: true,
          paginationItemIndex: this.paginationItemIndex,
          onFirstVisible: (index: number): void => {
            if (this.feed) this.feed.firstVisible = Math.max(0, index)
          },
          onRefresh: async () => {
            if (this.feed) await this.feed.load(false)
            else if (this.isSearchActive()) await this.viewModel.runSearch(this.currentSource(), this.viewModel.searchQuery)
            else await this.refreshBrowse()
          },
          onPaginationRequested: () => {
            if (this.paginationItemIndex < 0) return
            if (this.feed) void this.feed.load(true)
            else if (this.isSearchActive()) void this.viewModel.loadMoreSearch()
            else void this.viewModel.loadMoreBrowse()
          },
        }) {
          Repeat<SourceBrowseGridRow>(this.gridProjection.rows)
            .each((row: RepeatItem<SourceBrowseGridRow>) => {
              GridItem() { this.GridRowContent(row) }
                .padding({ bottom: this.rowBottomPadding(row.item) })
                .clip(false)
                .attributeModifier(this.gridMotion.item(this.chrome.scroller, row.index + 1))
            })
            .key((row: SourceBrowseGridRow): string => row.key)
            .virtualScroll()
        }
        if (!this.isSearchActive() && (this.isBlockingBrowseLoading() ||
          this.viewModel.browseContentState === BrowseContentState.LOADING)) {
          this.BrowseLoadingOverlay(this.isBlockingBrowseLoading())
        }
      }
      .width('100%')
      .height('100%')
      .scale({
        x: this.detailTransition.seamlessSourceScale(this.chrome.transitionSurfaceId),
        y: this.detailTransition.seamlessSourceScale(this.chrome.transitionSurfaceId),
        centerX: '50%', centerY: '50%',
      })
      .brightness(this.detailTransition.seamlessSourceBrightness(this.chrome.transitionSurfaceId))
      .bindSheet($$this.filtersShown, this.SourceFiltersSheet,
        komaSheetOptions(sourceFilterSheetOptions(() => { this.finishFiltersDismiss() })))
    }
  }
}
