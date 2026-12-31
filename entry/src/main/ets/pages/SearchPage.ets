import type { MigrationCatalog } from '../viewmodel/MangaMigrationProvider'
import type { SuwayomiShelf } from '../model/SuwayomiShelf'
import { ResultEntrance } from '../state/ResultEntrance'
import { SourceAuthenticationSheetHost } from '../components/SourceAuthenticationSheetHost'
import { appSourceCatalogFilters } from '../state/SourceCatalogFilterState'
import { SourceAuthenticationRequest } from '../sourceRuntime/SourceAuthenticationService'
import { PrivateLibraryFailure, PrivateLibraryState } from '../components/PrivateLibraryState'
import { TitleAliasInput } from '../readerTranslation/services/TitleAliasAiService'
import { controlTransition } from '../components/ui/KomaChangingText'
import { TitleAliasEmpty, TitleAliasRail, TitleAliasSearch } from '../components/TitleAliasSearch'
import { KomaActionButton } from '../components/ui/KomaActionButton'
import { appDeviceSync, DeviceSyncViewState } from '../deviceSync/DeviceSyncRuntime'
import { SearchResultRow, SearchResultRowSource } from '../model/SearchResultRowSource'
import { komaSheetOptions, komaAlertOptions } from '../theme/KomaPopupOptions'
import { SourceWebSessionSheet } from '../components/SourceWebSessionSheet'
import { MangaWebRouteParam } from '../common/RouterHelper'
import { SourceWebChallengeReceipt } from '../sourceRuntime/SourceWebChallengeGate'
import { prepareSourceWebSession } from '../sourceRuntime/SourceWebSessionNavigation'
import { appSourceWebSessionStore } from '../sourceRuntime/SourceWebSessionStore'
import { cancelSourceWebProbe } from '../sourceRuntime/SourceRuntimeHttpTransport'
import { KomaMenuController, KomaMenuGroup, KomaMenuAction } from '../components/ui/KomaMenuController'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { sourceDisplayName } from '../sourceRuntime/SourceRuntimeAppRegistry'
import { common } from '@kit.AbilityKit'
import { RouterHelper } from '../common/RouterHelper'
import { SEARCH_TITLE_BOTTOM_HEIGHT } from '../components/SearchTitleField'
import { SecondaryListScaffold } from '../components/SecondaryListScaffold'
import {
  CrossSearchResultItem,
  CrossSearchSection,
  CrossSearchService,
  CrossSearchSourceFilter,
  isCrossSearchQueryMeaningful,
} from '../model/CrossSearchService'
import { ThemeConstants } from '../theme/ThemeConstants'
import { CoverSearchPreview } from '../components/CoverSearchPreview'
import { komaModalSheetOptions } from '../components/KomaModalScaffold'
import { Comic, ComicSourceKind, comicDisplayCover } from '../model/ComicModels'
import { KomgaSeriesRouteParam } from './KomgaSeriesPage'
import { SuwayomiManga } from '../remote/SuwayomiModels'
import { SuwayomiRoute } from '../state/SuwayomiNavigation'
import { KavitaBrowseRouteParam } from './KavitaBrowsePage'
import { OpdsBrowseRouteParam } from './OpdsBrowsePage'
import { WebDavBrowseRouteParam } from './WebDavBrowsePage'
import { webDavResourceHash } from '../model/WebDavNames'
import { LibraryStore } from '../model/LibraryStore'
import { LibraryPageUpdateState } from '../state/LibraryPageUpdateState'
import { isPrivateLibraryComic, privateLibraryCategoryIds, showLibraryComic } from '../model/LibraryPrivacyVisibility'
import { LibrarySearchSource, copyLibrarySearchSource, parseLibrarySearchQuery } from '../model/LibrarySearchQuery'
import { LibraryStorePersistenceService } from '../model/LibraryPersistence'
import { createSeededLibraryStore } from '../model/MockLibraryData'
import { RecentSearchHistory, recentSearchRowKey, visibleSearchEntry } from '../model/RecentSearchHistory'
import {
  SearchHistoryEntry,
  SearchHistoryScope,
  SearchHistoryStore,
} from '../model/SearchHistoryStore'
import { safeSearchDiagnostic, searchStateUserText } from '../model/SearchStateMapper'
import {
  DEFAULT_SEARCH_MATCH_MODE,
  normalizeSearchMatchMode,
  searchMatchModeLabelKey,
  SEARCH_MATCH_MODES,
  SearchMatchMode,
} from '../model/SearchMatchMode'
import { AppStrings } from '../i18n/AppStrings'
import { connectLanguageState, LanguageState } from '../state/LanguageState'
import { connectIncognitoState, IncognitoState } from '../state/IncognitoState'
import { SearchRouteChromeState } from '../state/SearchRouteChromeState'
import { dismissInputOnDrag } from '../state/ScrollInputFocus'
import { appSourceRuntimeRegistry } from '../sourceRuntime/SourceRuntimeAppRegistry'
import { SourceRuntimeRegistryInstalledSourceSummary } from '../sourceRuntime/SourceRuntimeRegistry'
import { SourceManga } from '../model/SourceModels'
import { MangaGridCoverOptions, MangaGridItem, MangaGridSubtitle } from '../components/MangaGridItem'

const SEARCH_DEBOUNCE_MS: number = 400
const SEARCH_HISTORY_PAGE_SIZE: number = 20
const SEARCH_RESULT_CARD_WIDTH: number = 92
const SEARCH_SIDE_INSET: number = ThemeConstants.SPACE_MD
const SEARCH_SIDE_PADDING: Padding = { left: SEARCH_SIDE_INSET, right: SEARCH_SIDE_INSET }

enum SearchHistoryLoadState {
  LOADING = 'loading',
  READY = 'ready',
  FAILED = 'failed',
}

function s(name: string): string {
  return AppStrings.get(name)
}

@ComponentV2
export struct SearchPage {
  @Param serverShelf?: SuwayomiShelf = undefined
  @Param privateShelfAccess?: () => boolean = undefined
  @Param coverTarget?: Comic = undefined
  @Event onApplyCover: (uri: string) => boolean = () => false
  @Event onCoverCommitted: () => void = () => {}
  @Local private candidate?: SourceManga = undefined
  @Local private previewShown: boolean = false
  private coverCommitted: boolean = false
  @Param aliasBook?: TitleAliasInput = undefined
  @Param languageCode: string = ''
  @Event onOpenTextAi: () => void = () => {}
  @Local private aliases: TitleAliasSearch = new TitleAliasSearch()

  @Monitor('chrome.aliasRequestSeq')
  private toggleAliases(): void {
    const book = this.aliasBook
    const code = this.languageCode
    if (!book) return
    void this.aliases.toggle(this.getUIContext(), book, code, this.chrome,
      (): boolean => this.routeActive && this.chrome.visible && this.languageCode === code &&
        this.aliasBook?.title === book.title && this.aliasBook?.author === book.author, this.onOpenTextAi)
  }

  @Param migrationCatalog?: MigrationCatalog = undefined
  @Param migrationSources: string[] | undefined = undefined
  @Event onMigrationShelfResults: (query: string) => CrossSearchSection | undefined = (_query: string) => undefined
  @Param automaticallyOpenWebChallenge: boolean = true
  @Event onMangaSelected: (manga: SourceManga) => void = (_manga: SourceManga) => {}
  @Param chrome: SearchRouteChromeState = new SearchRouteChromeState()
  @Param initialLibrarySource: LibrarySearchSource | undefined = undefined
  @Param initialSourceFilter?: CrossSearchSourceFilter = undefined
  @Param initialMatchMode?: SearchMatchMode = undefined
  @Local private librarySource: LibrarySearchSource | undefined = undefined
  private readonly entrance: ResultEntrance = new ResultEntrance()
  @Local private languageState: LanguageState = connectLanguageState()
  @Local private queryText: string = ''
  @Local private sections: CrossSearchSection[] = []
  @Local private authentication: SourceAuthenticationRequest | null = null
  private authenticateSection(section: CrossSearchSection): void {
    const service = this.service
    const receipt = section.authentication
    if (receipt === undefined || service === undefined || !service.claimWebChallenge(receipt, this.routeActive && this.chrome.visible)) return
    this.authentication = new SourceAuthenticationRequest(receipt.sourceId,
      (): boolean => service === this.service && service.canRetryWebChallenge(receipt, this.routeActive && this.chrome.formRouteActive),
      async (): Promise<void> => { await service.completeWebChallenge(receipt, this.routeActive && this.chrome.formRouteActive) },
      (): void => {
        if (section.authentication?.id === receipt.id) {
          section.authentication = service.releaseAuthentication(receipt)
          this.sections = this.sections.slice()
        }
      })
  }

  @Local private history: RecentSearchHistory = new RecentSearchHistory()
  @Computed
  private get recentHistory(): SearchHistoryEntry[] {
    // One extra entry keeps the existing tail visibility trigger intact.
    return this.history.recent(this.effectiveSourceFilter(), this.visibleHistoryCount + 1)
  }

  @Local private visibleHistoryCount: number = SEARCH_HISTORY_PAGE_SIZE
  @Local private historyLoadState: SearchHistoryLoadState = SearchHistoryLoadState.LOADING
  @Local private loading: boolean = false
  @Local private feedbackText: string = ''
  @Local private privateRetries: string[] = []
  @Local private webDavOpenFailure?: PrivateLibraryFailure = undefined
  @Local private webDavOpening: boolean = false
  @Local private sourceFilter: CrossSearchSourceFilter = 'all'
  @Local private matchMode: SearchMatchMode = DEFAULT_SEARCH_MATCH_MODE
  @Local private resultRowCount: number = 0
  private resultModeMutationEpoch: number = 0
  private matchModeMutationEpoch: number = 0
  private matchModeLoaded: boolean = false
  private filterMenu: KomaMenuController = new KomaMenuController()
  @Local private webChallengeShown: boolean = false
  @Local private webChallengeParams: MangaWebRouteParam = { url: '', title: '' }
  private webChallengeReceipt: SourceWebChallengeReceipt | undefined = undefined
  private webChallengeClosing: boolean = false
  private webChallengeRetryPending: boolean = false
  private webChallengeRetrySerial: number = 0
  private webChallengeEpoch: number = 0
  private searchTimer: number = 0
  private searchSerial: number = 0
  private resultOpenSerial: number = 0
  private routeEpoch: number = 0
  private routeActive: boolean = false
  private historyMutationEpoch: number = 0
  private historyWriteTail: Promise<void> = Promise.resolve()
  private sourceFilterMutationEpoch: number = 0
  private sourceFilterWriteTail: Promise<void> = Promise.resolve()
  private handledQueryChangeSeq: number = 0
  private handledQuerySubmitSeq: number = 0
  private sourceFilterLoaded: boolean = false
  private resultsQuery: string = ''
  private resultsSourceFilter: CrossSearchSourceFilter = 'all'
  private resultsMatchMode: SearchMatchMode = DEFAULT_SEARCH_MATCH_MODE
  private resultsLibrarySourceKey: string = ''
  private resultsLibraryRevision: number = -1
  private resultRows: SearchResultRowSource = new SearchResultRowSource()
  private service?: CrossSearchService
  private historyStore?: SearchHistoryStore
  @Local private syncView: DeviceSyncViewState = appDeviceSync.view
  @Local private incognito: IncognitoState = connectIncognitoState()
  @Param libraryStore: LibraryStore = createSeededLibraryStore()
  @Param libraryPageUpdates: LibraryPageUpdateState = new LibraryPageUpdateState()
  @Param libraryRevision: number = 0
  @Param libraryPersistenceService?: LibraryStorePersistenceService = undefined
  @Event onLibraryChanged: () => void = () => {}
  @Event onOpenLibraryResult: (comicId: string) => void = (_comicId: string) => {}
  @Event onOpenKomgaResult: (param: KomgaSeriesRouteParam) => void = (_param: KomgaSeriesRouteParam) => {}
  @Event onOpenSuwayomiResult: (param: SuwayomiRoute) => void = (_param: SuwayomiRoute) => {}
  @Event onOpenKavitaResult: (param: KavitaBrowseRouteParam) => void = (_param: KavitaBrowseRouteParam) => {}
  @Event onOpenWebDavResult: (param: WebDavBrowseRouteParam) => void = () => {}
  @Event onOpenOpdsResult: (param: OpdsBrowseRouteParam) => void = (_param: OpdsBrowseRouteParam) => {}

  @Monitor('sections')
  private onNewResults(): void {
    if (this.migrationSources !== undefined) return
    // A provider publishes one horizontal row. Its virtualized cards slide
    // together only on the first result, not on header or status changes.
    const rows: string[] = []
    for (const section of this.sections) {
      if (section.items.length > 0) rows.push(section.id)
    }
    this.entrance.publish(this.getUIContext(), rows, this.routeActive && this.chrome.visible)
  }

  @Monitor('sections', 'migrationSources', 'chrome.resultsOnly', 'libraryRevision')
  private updateResultRows(): void {
    const sections = this.visibleSearchSections()
    // One empty state for the whole search. Keep continuation, failure and
    // authentication rows actionable, even with zero visible results.
    const empty = this.aliasBook && sections.every((section: CrossSearchSection): boolean => !section.items.length)
    this.resultRows.update(empty ? sections.filter((section: CrossSearchSection): boolean =>
      section.state !== 'empty' || !!section.hasMore || !!section.authentication) : sections, this.chrome.resultsOnly)
    this.resultRowCount = this.resultRows.totalCount()
  }

  private visibleSearchSections(): CrossSearchSection[] {
    const privateShelf = this.privateShelfAccess !== undefined
    if (privateShelf && !this.privateShelfAccess?.()) return []
    const privateIds = privateLibraryCategoryIds(this.libraryStore.listCustomCategories())
    // A retained search can outlive a book removed from its detail page.
    // Recheck shelf results on library changes without rerunning the providers
    // or walking the whole shelf on every remote response to a fresh query.
    if (!privateShelf && privateIds.size === 0 && this.resultsLibraryRevision === this.libraryRevision) {
      return this.sections
    }
    return this.sections.map((section: CrossSearchSection): CrossSearchSection => {
      if (!privateShelf && section.sourceKind !== 'local') return section
      const items = section.items.filter((item: CrossSearchResultItem): boolean => {
        if (item.localComicId === undefined) return !privateShelf
        const comic = this.libraryStore.getComicSummary(item.localComicId)
        if (comic === undefined || this.libraryStore.isLocalFolderWorkMissing(item.localComicId)) return false
        return privateShelf ? isPrivateLibraryComic(comic, privateIds) : showLibraryComic(comic, privateIds)
      })
      if (items.length === section.items.length) return section
      return { id: section.id, title: section.title, sourceKind: section.sourceKind,
        loading: section.loading, state: section.state === 'ready' && items.length === 0 ? 'empty' : section.state,
        resultCount: items.length, diagnosticCode: section.diagnosticCode,
        hasMore: section.hasMore,
        errorText: section.errorText, items, webChallenge: section.webChallenge, authentication: section.authentication }
    })
  }

  aboutToAppear(): void {
    this.routeEpoch += 1
    this.routeActive = true
    this.searchSerial += 1
    this.sourceFilterLoaded = false
    this.matchModeLoaded = this.migrationSources !== undefined
    this.librarySource = copyLibrarySearchSource(this.initialLibrarySource)
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    this.service = new CrossSearchService(context, this.libraryStore, this.serverShelf?.frame?.sessions)
    this.historyStore = !this.serverShelf && this.privateShelfAccess === undefined ? new SearchHistoryStore(context) : undefined
    if (this.serverShelf || this.privateShelfAccess !== undefined) {
      this.sourceFilter = 'local'
      this.sourceFilterLoaded = true
      this.matchModeLoaded = true
      this.historyLoadState = SearchHistoryLoadState.READY
    } else if (this.migrationSources !== undefined) {
      this.sourceFilter = 'source'
      this.sourceFilterLoaded = true
      this.historyLoadState = SearchHistoryLoadState.READY
    } else {
      if (this.initialMatchMode === undefined) {
        this.loadMatchMode()
      } else {
        this.matchMode = this.initialMatchMode
        this.matchModeLoaded = true
      }
      if (this.initialSourceFilter !== undefined) {
        this.sourceFilter = this.initialSourceFilter
        this.sourceFilterLoaded = true
      } else {
        this.loadSourceFilter()
      }
      this.loadResultMode()
      if (this.coverTarget === undefined) this.loadHistory()
    }
    this.consumeChromeQuery()
    console.info('[Search] step=page_appear')
  }

  aboutToReuse(): void {
    if (this.aliasBook) {
      this.aliases.cancel(this.chrome)
      this.aliases.restore(this.aliasBook, this.languageCode, this.chrome)
    }
    this.consumeChromeQuery()
  }

  aboutToDisappear(): void {
    if (this.aliasBook) this.aliases.reset(this.chrome)
    this.filterMenu.close()
    this.invalidateWebChallenges()
    this.service?.cancelPendingSearch()
    this.routeActive = false
    this.routeEpoch += 1
    this.searchSerial += 1
    if (this.searchTimer > 0) {
      clearTimeout(this.searchTimer)
      this.searchTimer = 0
    }
  }

  @Monitor('libraryRevision')
  private refreshServerShelfSearch(): void {
    const frame = this.serverShelf?.frame
    if (!frame || !this.routeActive) return
    // Each completed server refresh publishes a new pair of stores. Rebind
    // retained searches as well as future queries to that same snapshot.
    this.service = new CrossSearchService(this.getUIContext().getHostContext() as common.UIAbilityContext,
      frame.store, frame.sessions)
    const query = this.chrome.query.trim()
    if (query && query === this.resultsQuery) void this.runSearch(query, false)
  }

  @Monitor('chrome.visible', 'chrome.formRouteActive')
  private synchronizeWebChallengeVisibility(): void {
    if (!this.chrome.visible) {
      if (this.aliasBook) this.aliases.cancel(this.chrome)
      if (!this.chrome.formRouteActive) this.invalidateWebChallenges()
    }
    else if (this.candidate !== undefined) this.previewShown = true
    else this.handleWebChallenges()
  }

  private cancelCurrentWebSession(): void {
    const session = this.webChallengeParams.sourceSession
    if (session === undefined) return
    cancelSourceWebProbe(session.sourceId, session.sessionId)
    appSourceWebSessionStore.cancel(session.sourceId, session.sessionId)
  }

  private invalidateWebChallenges(): void {
    this.webChallengeEpoch += 1
    this.webChallengeRetrySerial += 1
    this.webChallengeRetryPending = false
    this.cancelCurrentWebSession()
    this.service?.cancelWebChallenges()
    this.webChallengeReceipt = undefined
    if (this.webChallengeShown) this.webChallengeClosing = true
    this.webChallengeShown = false
  }

  private handleWebChallenges(): void {
    const service = this.service
    if (!this.automaticallyOpenWebChallenge || !this.routeActive || !this.chrome.visible || service === undefined ||
      this.webChallengeShown || this.webChallengeClosing || this.webChallengeRetryPending || this.previewShown) return
    for (const section of this.sections) {
      const receipt = section.webChallenge
      if (receipt === undefined || !service.claimWebChallenge(receipt, true)) continue
      const params = prepareSourceWebSession(receipt.sourceId, section.title, receipt.requestHandle)
      if (params?.sourceSession === undefined) {
        service.cancelWebChallenge(receipt)
        continue
      }
      params.sourceSession.allowClearanceRetry = receipt.allowClearanceRetry
      this.webChallengeReceipt = receipt
      this.webChallengeParams = params
      this.webChallengeShown = true
      return
    }
  }

  private closeWebChallenge(): void {
    if (this.webChallengeShown) this.webChallengeClosing = true
    this.webChallengeShown = false
    this.cancelPresentedWebChallenge()
  }

  private cancelPresentedWebChallenge(): void {
    const receipt = this.webChallengeReceipt
    if (receipt !== undefined) {
      this.cancelCurrentWebSession()
      this.service?.cancelWebChallenge(receipt)
    }
    this.webChallengeReceipt = undefined
  }

  private async completeWebChallenge(): Promise<void> {
    const receipt = this.webChallengeReceipt
    const service = this.service
    this.webChallengeReceipt = undefined
    this.webChallengeClosing = true
    this.webChallengeShown = false
    if (receipt === undefined || service === undefined) return
    const retrySerial = ++this.webChallengeRetrySerial
    this.webChallengeRetryPending = true
    try {
      // Finish this original read before another source can acquire the single
      // native verification probe. Other ordinary search results still arrive.
      await service.completeWebChallenge(receipt, this.routeActive && this.chrome.formRouteActive)
    } finally {
      if (retrySerial === this.webChallengeRetrySerial) {
        this.webChallengeRetryPending = false
        this.handleWebChallenges()
      }
    }
  }

  private finishWebChallengeDismiss(): void {
    this.webChallengeClosing = true
    this.cancelPresentedWebChallenge()
    this.webChallengeClosing = false
    this.handleWebChallenges()
  }

  @Builder
  private WebChallengeSheet() {
    SourceWebSessionSheet({
      params: this.webChallengeParams,
      autoRetryOnClearance: this.webChallengeParams.sourceSession?.allowClearanceRetry ?? false,
      canProbeOriginal: (): boolean => {
        const receipt = this.webChallengeReceipt
        return receipt !== undefined && (this.service?.canRetryWebChallenge(receipt,
          this.routeActive && this.chrome.visible) ?? false)
      },
      onClose: () => { this.closeWebChallenge() },
      onCompleted: () => { void this.completeWebChallenge() },
    })
  }

  private ownsRoute(routeEpoch: number): boolean {
    return this.routeActive && routeEpoch === this.routeEpoch && (this.privateShelfAccess?.() ?? true)
  }

  private scheduleSearch(value: string): void {
    const routeEpoch = this.routeEpoch
    if (!this.ownsRoute(routeEpoch)) {
      return
    }
    this.invalidateWebChallenges()
    this.service?.cancelPendingSearch()
    this.queryText = value
    if (this.searchTimer > 0) {
      clearTimeout(this.searchTimer)
      this.searchTimer = 0
    }
    // Input takes ownership immediately, including the debounce interval.
    this.searchSerial += 1
    const serial = this.searchSerial
    const query = value.trim()
    this.prepareSearchResults(query)
    if (!this.hasMeaningfulSearchQuery(query)) {
      return
    }
    const timer = setTimeout(() => {
      if (this.searchTimer === timer) {
        this.searchTimer = 0
      }
      if (!this.ownsRoute(routeEpoch) || serial !== this.searchSerial) {
        return
      }
      void this.runSearch(query)
    }, SEARCH_DEBOUNCE_MS)
    this.searchTimer = timer
  }

  private prepareSearchResults(query: string,
    pinnedIds: string[] = appSourceCatalogFilters.loaded ? appSourceCatalogFilters.pinnedSourceIds : []): void {
    this.feedbackText = ''
    this.privateRetries = []
    this.webDavOpenFailure = undefined
    this.webDavOpening = false
    if (!this.hasMeaningfulSearchQuery(query)) {
      this.resultsQuery = ''
      this.sections = []
      this.loading = false
      return
    }
    const service = this.service
    if (service === undefined) {
      this.loading = false
      return
    }
    const sourceFilter = this.effectiveSourceFilter(query)
    const sourceKey = this.librarySource?.key ?? ''
    const sameSearch = this.resultsQuery === query && this.resultsSourceFilter === sourceFilter &&
      this.resultsMatchMode === this.matchMode && this.resultsLibrarySourceKey === sourceKey
    if (!sameSearch) this.resultsLibraryRevision = this.libraryRevision
    const shelf = this.onMigrationShelfResults(query)
    const catalog = this.migrationCatalog
    const pending = catalog ? (this.migrationSources ?? []).map((id: string): CrossSearchSection => catalog.pending(id)) :
      service.pendingSections(sourceFilter, this.migrationSources, pinnedIds)
    if (shelf !== undefined) pending.unshift(shelf)
    // A refresh keeps results owned by this same query/filter until replacement
    // data arrives. A changed query/filter starts with its existing pending UI.
    this.sections = sameSearch ? pending.map((section: CrossSearchSection): CrossSearchSection => {
      return this.sections.find((current: CrossSearchSection) => current.id === section.id) ?? section
    }) : pending
    this.resultsQuery = query
    this.resultsSourceFilter = sourceFilter
    this.resultsMatchMode = this.matchMode
    this.resultsLibrarySourceKey = sourceKey
    this.loading = true
  }

  private async searchCatalog(catalog: MigrationCatalog, ids: string[], query: string, current: () => boolean,
    publish: (section: CrossSearchSection) => void): Promise<CrossSearchSection[]> {
    const rows = ids.map((id: string): CrossSearchSection => catalog.pending(id))
    let next = 0
    const worker = async (): Promise<void> => {
      while (current() && next < ids.length) {
        const index = next++
        const result = await catalog.resolve(ids[index], query, current)
        if (!current()) return
        rows[index] = result
        publish(result)
      }
    }
    await Promise.all([worker(), worker()])
    return rows
  }

  private async runSearch(value: string, recordQuery: boolean = true): Promise<void> {
    const routeEpoch = this.routeEpoch
    if (!this.ownsRoute(routeEpoch)) {
      return
    }
    this.invalidateWebChallenges()
    const webChallengeEpoch = this.webChallengeEpoch
    const query = value.trim()
    this.searchSerial += 1
    const serial = this.searchSerial
    if (!this.hasMeaningfulSearchQuery(query)) {
      this.prepareSearchResults(query)
      console.info(query.length === 0 ? '[Search] step=query_cleared' : '[Search] step=query_ignored reason=not_meaningful')
      return
    }
    const service = this.service
    if (service === undefined) {
      return
    }
    const sourceFilter = this.effectiveSourceFilter(query)
    const sourceIds = this.migrationSources
    if (sourceIds === undefined && ['all', 'source', 'pinned'].includes(sourceFilter) && !appSourceCatalogFilters.loaded) {
      try {
        await appSourceCatalogFilters.prepare(this.getUIContext().getHostContext() as common.UIAbilityContext)
      } catch (error) {
        if (!this.ownsRoute(routeEpoch) || serial !== this.searchSerial) return
        const diagnostic = safeSearchDiagnostic(error as Error)
        DiagnosticLogger.error('search_page', 'pinned_sources_load_failed', diagnostic.code)
        if (sourceFilter === 'pinned') {
          this.sections = []
          this.loading = false
          this.feedbackText = diagnostic.userText
          return
        }
      }
      if (!this.ownsRoute(routeEpoch) || serial !== this.searchSerial) return
    }
    // Both stages use one snapshot, even if pins change while requests are running.
    const pinnedIds = appSourceCatalogFilters.loaded ? appSourceCatalogFilters.pinnedSourceIds.slice() : []
    this.prepareSearchResults(query, pinnedIds)
    const shelf = this.sections.find((section: CrossSearchSection): boolean => section.id === 'migration-shelf')
    if (recordQuery && this.coverTarget === undefined && this.migrationSources === undefined && !this.serverShelf && this.privateShelfAccess === undefined) this.recordHistory(query)
    console.info(`[Search] step=ui_search_start serial=${serial}`)
    try {
      const publish = (section: CrossSearchSection): void => {
        if (!this.ownsRoute(routeEpoch) || serial !== this.searchSerial) {
          return
        }
        const sectionIndex = this.sections.findIndex((candidate: CrossSearchSection) => candidate.id === section.id)
        if (sectionIndex < 0) {
          return
        }
        const nextSections = this.sections.slice()
        nextSections[sectionIndex] = section
        this.sections = nextSections
        this.handleWebChallenges()
        console.info(`[Search] step=ui_section_resolved serial=${serial} source=${section.id} state=${section.state}`)
      }
      const current = (): boolean => this.ownsRoute(routeEpoch) && serial === this.searchSerial
      const result = this.migrationCatalog
        ? await this.searchCatalog(this.migrationCatalog, sourceIds ?? [], query, current, publish)
        : await service.search(query, sourceFilter, publish,
          (): boolean => current() && webChallengeEpoch === this.webChallengeEpoch && this.chrome.formRouteActive,
          sourceIds, this.librarySource, undefined, this.resultsMatchMode, pinnedIds, this.privateShelfAccess)
      if (!this.ownsRoute(routeEpoch) || serial !== this.searchSerial) {
        console.info(`[Search] step=ui_search_stale serial=${serial}`)
        return
      }
      // A verified source may already have retried while the other original
      // tasks were still pending. Their final aggregate must retain that result.
      const resolved = result.map((section: CrossSearchSection): CrossSearchSection =>
        this.sections.find((current: CrossSearchSection): boolean => current.id === section.id) ?? section)
      this.sections = shelf === undefined ? resolved : [shelf].concat(resolved)
      this.handleWebChallenges()
      this.feedbackText = ''
      console.info(`[Search] step=ui_search_done serial=${serial} sections=${result.length}`)
    } catch (error) {
      const e = error as Error
      if (!this.ownsRoute(routeEpoch) || serial !== this.searchSerial) {
        return
      }
      this.invalidateWebChallenges()
      this.sections = shelf === undefined ? [] : [shelf]
      const diagnostic = safeSearchDiagnostic(e)
      this.feedbackText = diagnostic.userText
      DiagnosticLogger.error('search_page', 'ui_search_failed', '[Search] step=ui_search_failed code=' + diagnostic.code)
    } finally {
      if (this.ownsRoute(routeEpoch) && serial === this.searchSerial) {
        this.loading = false
      }
    }
  }

  @Monitor('syncView.searchHistoryRevision')
  private refreshSyncedHistory(): void {
    if (this.routeActive && this.migrationSources === undefined && !this.serverShelf && this.privateShelfAccess === undefined) this.loadHistory(true)
  }

  private loadHistory(quiet: boolean = false): void {
    const store = this.historyStore
    const routeEpoch = this.routeEpoch
    const mutationEpoch = this.historyMutationEpoch
    if (!quiet) this.historyLoadState = SearchHistoryLoadState.LOADING
    if (store === undefined) {
      if (this.ownsRoute(routeEpoch)) {
        this.historyLoadState = SearchHistoryLoadState.FAILED
      }
      return
    }
    void store.loadRecent().then((entries: RecentSearchHistory) => {
      if (!this.ownsRoute(routeEpoch) || mutationEpoch !== this.historyMutationEpoch) {
        return
      }
      this.history = entries
      this.historyLoadState = SearchHistoryLoadState.READY
    }).catch((error: Error) => {
      if (!this.ownsRoute(routeEpoch) || mutationEpoch !== this.historyMutationEpoch) {
        return
      }
      if (!quiet || this.historyLoadState !== SearchHistoryLoadState.READY) {
        this.historyLoadState = SearchHistoryLoadState.FAILED
      }
      DiagnosticLogger.error('search_page', 'history_load_failed', '[Search] step=history_load_failed code=' + safeSearchDiagnostic(error).code)
    })
  }

  private recordHistory(query: string): void {
    if (!this.ownsRoute(this.routeEpoch)) {
      return
    }
    // Incognito: the search still runs, but leaves no stored query trace.
    if (this.incognito.enabled) return
    const startedAt = Date.now()
    const store = this.historyStore
    const mutationEpoch = this.historyMutationEpoch + 1
    this.historyMutationEpoch = mutationEpoch
    const scope: SearchHistoryScope = { sourceFilter: this.effectiveSourceFilter(query),
      librarySource: copyLibrarySearchSource(this.librarySource) }
    this.history = this.history.record(query, Date.now(), scope)
    DiagnosticLogger.info('search', 'history_prepared', `durationMs=${Date.now() - startedAt} entries=${this.history.length}`)
    this.historyLoadState = SearchHistoryLoadState.READY
    if (store === undefined) {
      return
    }
    this.enqueueHistoryMutation(mutationEpoch, 'history_record', () => {
      return store.recordRecent(query, scope)
    })
  }

  private clearHistory(): void {
    if (!this.ownsRoute(this.routeEpoch)) {
      return
    }
    const store = this.historyStore
    const mutationEpoch = this.historyMutationEpoch + 1
    this.historyMutationEpoch = mutationEpoch
    this.history = new RecentSearchHistory()
    this.historyLoadState = SearchHistoryLoadState.LOADING
    if (store === undefined) {
      this.historyLoadState = SearchHistoryLoadState.READY
      return
    }
    this.enqueueHistoryMutation(mutationEpoch, 'history_clear', () => {
      return store.clear().then((): RecentSearchHistory | undefined => {
        return undefined
      })
    })
  }

  private enqueueHistoryMutation(
    mutationEpoch: number,
    step: string,
    operation: () => Promise<RecentSearchHistory | undefined>,
  ): void {
    const routeEpoch = this.routeEpoch
    const queued = this.historyWriteTail.then(operation, operation)
    this.historyWriteTail = queued.then(
      (): void => {},
      (): void => {},
    )
    void queued.then((entries: RecentSearchHistory | undefined) => {
      if (!this.ownsRoute(routeEpoch) || mutationEpoch !== this.historyMutationEpoch) {
        return
      }
      if (entries !== undefined) {
        this.history = entries
      }
      this.historyLoadState = SearchHistoryLoadState.READY
    }).catch((error: Error) => {
      if (!this.ownsRoute(routeEpoch) || mutationEpoch !== this.historyMutationEpoch) {
        return
      }
      DiagnosticLogger.error('search_page', 'step', '[Search] step=' + step + '_failed code=' + safeSearchDiagnostic(error).code)
      this.loadHistory()
    })
  }

  private loadSourceFilter(): void {
    const store = this.historyStore
    const routeEpoch = this.routeEpoch
    const mutationEpoch = this.sourceFilterMutationEpoch
    if (store === undefined) {
      if (this.ownsRoute(routeEpoch)) {
        this.sourceFilterLoaded = true
        this.consumeChromeQuery()
      }
      return
    }
    void store.loadSourceFilter()
      .then((sourceFilter: CrossSearchSourceFilter) => {
        if (!this.ownsRoute(routeEpoch) || mutationEpoch !== this.sourceFilterMutationEpoch) {
          return
        }
        this.sourceFilter = sourceFilter
        console.info('[Search] step=source_filter_restored value=' + sourceFilter)
      })
      .catch((error: Error) => {
        if (!this.ownsRoute(routeEpoch) || mutationEpoch !== this.sourceFilterMutationEpoch) {
          return
        }
        DiagnosticLogger.error('search_page', 'source_filter_load_failed', '[Search] step=source_filter_load_failed code=' + safeSearchDiagnostic(error).code)
      })
      .finally(() => {
        if (!this.ownsRoute(routeEpoch)) {
          return
        }
        this.sourceFilterLoaded = true
        this.consumeChromeQuery()
      })
  }

  private confirmClearHistory(): void {
    const count = this.history.length
    if (count === 0) {
      return
    }
    this.getUIContext().showAlertDialog(komaAlertOptions({
      title: s('search_history_clear_title'),
      message: appDeviceSync.view.connected && appDeviceSync.view.selected.includes('search-history') ?
        s('device_sync_search_clear_hint') : s('search_history_clear_message').replace('%s', `${count}`),
      autoCancel: true,
      primaryButton: {
        value: s('common_cancel'),
        action: () => {},
      },
      secondaryButton: {
        value: s('common_clear'),
        fontColor: ThemeConstants.DANGER,
        action: () => {
          this.clearHistory()
        },
      },
    }))
  }

  private removeHistoryEntry(observed: SearchHistoryEntry): void {
    if (!this.ownsRoute(this.routeEpoch)) return
    const entry = visibleSearchEntry(this.recentHistory, this.visibleHistoryCount, observed)
    if (entry === undefined) return
    const store = this.historyStore
    const mutationEpoch = this.historyMutationEpoch + 1
    this.historyMutationEpoch = mutationEpoch
    this.history = this.history.remove(entry)
    this.historyLoadState = SearchHistoryLoadState.READY
    if (store === undefined) {
      return
    }
    this.enqueueHistoryMutation(mutationEpoch, 'history_remove', () => {
      return store.removeRecent(entry.query, entry)
    })
  }

  private runHistoryQuery(observed: SearchHistoryEntry): void {
    if (!this.ownsRoute(this.routeEpoch)) return
    const entry = visibleSearchEntry(this.recentHistory, this.visibleHistoryCount, observed)
    if (entry === undefined) return
    DiagnosticLogger.info('search', 'history_submit', 'recent_query')
    // A chip without a keyword explicitly names its shelf source.
    if (entry.query.length === 0) this.librarySource = copyLibrarySearchSource(entry.librarySource)
    this.chrome.submitQuery(entry.query)
  }

  private runImmediateQuery(query: string, recordQuery: boolean = true): void {
    if (!this.ownsRoute(this.routeEpoch)) {
      return
    }
    if (this.searchTimer > 0) {
      clearTimeout(this.searchTimer)
      this.searchTimer = 0
    }
    this.queryText = query
    void this.runSearch(query, recordQuery)
  }

  @Monitor('chrome.queryChangeSeq')
  private onChromeQueryChanged(): void {
    if (this.aliasBook && this.chrome.aliasLoading) this.aliases.cancel(this.chrome)
    this.consumeChromeQuery()
  }

  @Monitor('chrome.querySubmitSeq')
  private onChromeQuerySubmitted(): void {
    if (this.aliasBook && this.chrome.aliasLoading) this.aliases.cancel(this.chrome)
    this.consumeChromeQuery()
  }

  @Monitor('chrome.filterRequestSeq')
  private onChromeFilterRequest(): void {
    this.filterMenu.open(this.getUIContext(), this.chrome.filterAnchorId, (): KomaMenuGroup[] => {
      const kinds: CrossSearchSourceFilter[] = this.coverTarget !== undefined ? ['source', 'pinned'] : ['all', 'local', 'private', 'source', 'pinned']
      const items: KomaMenuAction[] = kinds.map((kind: CrossSearchSourceFilter): KomaMenuAction => ({
        label: s('search_filter_' + kind),
        selected: this.effectiveSourceFilter() === kind,
        isEnabled: !this.libraryQueryActive() || kind === 'local',
        action: (): void => { if (!this.libraryQueryActive()) this.setSourceFilter(kind) },
      }))
      const matchItems: KomaMenuAction[] = SEARCH_MATCH_MODES.map((mode: SearchMatchMode): KomaMenuAction => ({
        label: s(searchMatchModeLabelKey(mode)),
        selected: this.matchMode === mode,
        action: (): void => { this.setMatchMode(mode) },
      }))
      // Scope first, then how strictly a title must match the query.
      return [{ id: 'scope', items }, { id: 'match', items: matchItems }]
    }, (): void => { DiagnosticLogger.warn('search_page', 'filter_menu_open_failed', 'native_anchor') })
  }

  @Monitor('chrome.resultModeRequestSeq')
  private onChromeResultModeRequest(): void {
    this.filterMenu.open(this.getUIContext(), this.chrome.resultModeAnchorId, (): KomaMenuGroup[] => {
      return [{ id: 'results', items: [
        { label: s('search_results_all'), selected: !this.chrome.resultsOnly,
          action: (): void => { this.setResultMode(false) } },
        { label: s('search_results_only'), selected: this.chrome.resultsOnly,
          action: (): void => { this.setResultMode(true) } },
      ] }]
    }, (): void => { DiagnosticLogger.warn('search_page', 'result_mode_menu_open_failed', 'native_anchor') })
  }

  private loadResultMode(): void {
    const epoch = this.resultModeMutationEpoch
    const route = this.routeEpoch
    void this.historyStore?.loadResultsOnly().then((value: boolean): void => {
      if (this.ownsRoute(route) && epoch === this.resultModeMutationEpoch) this.chrome.resultsOnly = value
    }).catch((error: Error): void => { DiagnosticLogger.exception('search_page', 'result_filter_load_failed', error) })
  }

  private setResultMode(value: boolean): void {
    this.resultModeMutationEpoch++
    this.chrome.resultsOnly = value
    void this.historyStore?.saveResultsOnly(value).catch((error: Error): void => {
      DiagnosticLogger.exception('search_page', 'result_filter_save_failed', error)
    })
  }

  private loadMatchMode(): void {
    const epoch = this.matchModeMutationEpoch
    const route = this.routeEpoch
    void this.historyStore?.loadMatchMode().then((mode: SearchMatchMode): void => {
      if (!this.ownsRoute(route) || epoch !== this.matchModeMutationEpoch) return
      this.matchMode = mode
    }).catch((error: Error): void => {
      DiagnosticLogger.exception('search_page', 'match_mode_load_failed', error)
    }).finally(() => {
      if (!this.ownsRoute(route)) return
      this.matchModeLoaded = true
      this.consumeChromeQuery()
    })
  }

  private setMatchMode(mode: SearchMatchMode): void {
    if (!this.ownsRoute(this.routeEpoch)) return
    const normalized = normalizeSearchMatchMode(mode)
    this.matchModeMutationEpoch++
    const changed = this.matchMode !== normalized
    this.matchMode = normalized
    void this.historyStore?.saveMatchMode(normalized).catch((error: Error): void => {
      DiagnosticLogger.exception('search_page', 'match_mode_save_failed', error)
    })
    // A mode switch refines the current search without creating another history
    // entry. If preferences are still loading, consume the queued query once.
    if (changed && this.matchModeLoaded && this.hasMeaningfulSearchQuery()) {
      this.runImmediateQuery(this.queryText, false)
    }
  }

  private consumeChromeQuery(): void {
    if (!this.routeActive || !this.sourceFilterLoaded || !this.matchModeLoaded) {
      return
    }
    if (this.chrome.queryChangeSeq > this.handledQueryChangeSeq) {
      this.handledQueryChangeSeq = this.chrome.queryChangeSeq
      this.handleSearchTextChange(this.chrome.query)
    }
    if (this.chrome.querySubmitSeq > this.handledQuerySubmitSeq) {
      this.handledQuerySubmitSeq = this.chrome.querySubmitSeq
      this.handleSearchSubmit(this.chrome.query)
    }
  }

  private handleSearchTextChange(value: string): void {
    this.scheduleSearch(value)
  }

  private handleSearchSubmit(value: string): void {
    this.runImmediateQuery(value)
  }

  private setSourceFilter(sourceFilter: CrossSearchSourceFilter): void {
    if (!this.ownsRoute(this.routeEpoch)) {
      return
    }
    const mutationEpoch = this.sourceFilterMutationEpoch + 1
    this.sourceFilterMutationEpoch = mutationEpoch
    const changed = this.sourceFilter !== sourceFilter
    this.sourceFilter = sourceFilter
    if (this.coverTarget === undefined) this.saveSourceFilter(sourceFilter, mutationEpoch)
    if (changed && this.hasMeaningfulSearchQuery()) {
      if (this.searchTimer > 0) {
        clearTimeout(this.searchTimer)
        this.searchTimer = 0
      }
      void this.runSearch(this.queryText)
    }
  }

  private saveSourceFilter(sourceFilter: CrossSearchSourceFilter, mutationEpoch: number): void {
    const store = this.historyStore
    if (store === undefined) {
      return
    }
    const write = (): Promise<void> => {
      return store.saveSourceFilter(sourceFilter).then((): void => {})
    }
    const queued = this.sourceFilterWriteTail.then(write, write)
    this.sourceFilterWriteTail = queued.catch(() => {})
    const routeEpoch = this.routeEpoch
    void queued.catch(async (error: Error): Promise<void> => {
      if (!this.ownsRoute(routeEpoch) || mutationEpoch !== this.sourceFilterMutationEpoch) {
        return
      }
      DiagnosticLogger.error('search_page', 'source_filter_save_failed', '[Search] step=source_filter_save_failed code=' + safeSearchDiagnostic(error).code)
      try {
        const committed = await store.loadSourceFilter()
        if (!this.ownsRoute(routeEpoch) || mutationEpoch !== this.sourceFilterMutationEpoch) {
          return
        }
        const changed = this.sourceFilter !== committed
        this.sourceFilter = committed
        if (changed && this.hasMeaningfulSearchQuery()) {
          this.runImmediateQuery(this.queryText)
        }
      } catch (readError) {
        DiagnosticLogger.error('search_page', 'source_filter_reload_failed', '[Search] step=source_filter_reload_failed code=' + safeSearchDiagnostic(readError as Error).code)
      }
    })
  }

  private async openResult(item: CrossSearchResultItem): Promise<void> {
    const routeEpoch = this.routeEpoch
    const searchSerial = this.searchSerial
    const openSerial = ++this.resultOpenSerial
    const ownsOpen = (): boolean => this.ownsRoute(routeEpoch) && this.searchSerial === searchSerial &&
      this.resultOpenSerial === openSerial
    if (!ownsOpen()) return
    this.webDavOpenFailure = undefined
    this.webDavOpening = false
    if (this.migrationCatalog) {
      this.migrationCatalog.preview(this.selectionManga(item))
      return
    }
    if (this.coverTarget !== undefined) {
      if (item.sourceKind === 'wasm') this.previewCover(this.selectionManga(item))
      return
    }
    console.info(`[Search] step=open_result kind=${item.sourceKind}`)
    if (item.sourceKind === 'local' && item.localComicId !== undefined) {
      this.onOpenLibraryResult(item.localComicId)
      return
    }
    if (item.sourceKind === 'wasm' && item.sourceId !== undefined && item.sourceMangaId !== undefined) {
      RouterHelper.pushMangaDetail({
        mangaId: item.sourceMangaId,
        sourceId: item.sourceId,
        initialManga: {
          id: item.sourceMangaId,
          sourceId: item.sourceId,
          title: item.title,
          coverUrl: item.coverUri,
          url: item.sourceMangaUrl,
        },
      })
      return
    }
    if (item.sourceKind === 'komga') {
      const param: KomgaSeriesRouteParam = {
        expectedServerId: item.remoteServerId,
        seriesId: item.komgaSeriesId,
        seriesTitle: item.title,
      }
      this.onOpenKomgaResult(param)
      return
    }
    if (item.sourceKind === 'suwayomi' && item.suwayomiMangaId !== undefined) {
      // Global search only includes server favorites. A detail may remove
      // and re-add the item before Back. Keep its original relevance order
      // without re-querying all providers or losing their pending results.
      const original = this.sections.find((section: CrossSearchSection): boolean => section.sourceKind === 'suwayomi')
      const position = original?.items.findIndex((row: CrossSearchResultItem): boolean => row.id === item.id) ?? -1
      this.onOpenSuwayomiResult({ screen: 'manga', mangaId: item.suwayomiMangaId, title: item.title,
        expectedServerId: item.remoteServerId, onMangaChanged: (manga: SuwayomiManga): void => {
          if (!ownsOpen() || position < 0 || manga.id !== item.suwayomiMangaId) return
          this.sections = this.sections.map((section: CrossSearchSection): CrossSearchSection => {
            if (section.sourceKind !== 'suwayomi' || (section.state !== 'ready' && section.state !== 'empty')) return section
            const index = section.items.findIndex((row: CrossSearchResultItem): boolean => row.id === item.id)
            if ((index >= 0) === manga.inLibrary) return section
            const items = section.items.slice()
            if (manga.inLibrary) items.splice(position, 0, item)
            else items.splice(index, 1)
            return { id: section.id, title: section.title, sourceKind: section.sourceKind,
              state: items.length ? 'ready' : 'empty', items, resultCount: items.length,
              loading: false, diagnosticCode: '', errorText: '' }
          })
        } })
      return
    }
    if (item.sourceKind === 'kavita') {
      const param: KavitaBrowseRouteParam = {
        expectedServerId: item.remoteServerId,
        libraryId: item.kavitaLibraryId,
        seriesId: item.kavitaSeriesId,
        seriesTitle: item.title,
      }
      this.onOpenKavitaResult(param)
      return
    }
    if (item.sourceKind === 'opds') {
      const param: OpdsBrowseRouteParam = {
        expectedServerId: item.remoteServerId,
        feedUrl: item.opdsFeedUrl,
        searchQuery: item.opdsSearchQuery,
        publicationId: item.opdsPublicationId,
        feedTitle: item.opdsPublicationId ? undefined : item.title,
        publicationTitle: item.opdsPublicationId ? item.title : undefined,
      }
      this.onOpenOpdsResult(param)
      return
    }
    if (item.sourceKind === 'webdav') {
      // Collections can contain only subfolders, or both pictures and subfolders.
      // Let the user browse either, with the same read-all action as a normal visit.
      if (item.webDavIsCollection) {
        if (ownsOpen() && item.webDavPathSegments?.length && item.remoteServerId && item.webDavRootUrl) {
          this.onOpenWebDavResult({ expectedServerId: item.remoteServerId, expectedRootUrl: item.webDavRootUrl,
            pathSegments: item.webDavPathSegments })
        }
        return
      }
      const service = this.service
      if (service === undefined) {
        return
      }
      const loadingTimer = setTimeout((): void => {
        if (ownsOpen()) this.webDavOpening = true
      }, 220)
      try {
        const opened = await service.openWebDavReader(item, ownsOpen)
        if (opened && ownsOpen()) RouterHelper.pushReader(opened)
      } catch (error) {
        if (!ownsOpen()) return
        const e = error as Error
        const diagnostic = safeSearchDiagnostic(e, 'WebDAV')
        this.webDavOpenFailure = { titleKey: 'server_error_directory', message: item.title + '\n' + diagnostic.userText,
          retry: async (): Promise<void> => { if (ownsOpen()) await this.openResult(item) } }
        DiagnosticLogger.error('search_page', 'open_webdav_failed', '[Search] step=open_webdav_failed code=' + diagnostic.code)
      } finally {
        clearTimeout(loadingTimer)
        if (ownsOpen()) this.webDavOpening = false
      }
    }
  }

  private totalResultCount(): number {
    let count = 0
    this.visibleSearchSections().forEach((section: CrossSearchSection) => {
      count += section.items.length
    })
    return count
  }

  private sourceSectionTitle(section: CrossSearchSection): string {
    return section.id.startsWith('wasm:') ? sourceDisplayName(section.id.substring(5), section.title) : section.title
  }

  private sectionTitle(section: CrossSearchSection): string {
    const title = this.sourceSectionTitle(section)
    return section.resultCount === 0 ? title : `${title} · ${section.resultCount}`
  }

  // #484. The horizontal list has fixed-width cards. Measure the caption
  // in the current font before tightening spacing. Never shorten metadata.
  private countSubtitle(text: string): MangaGridSubtitle {
    const ui = this.getUIContext()
    const width = ui.vp2px(SEARCH_RESULT_CARD_WIDTH)
    const fits = (value: string): boolean => ui.getMeasureUtils().measureText({
      textContent: value, fontSize: `${ThemeConstants.FONT_SIZE_CAPTION}fp`,
    }) <= width
    if (fits(text)) return { text }
    // Keep spaces between English words and between a number and a Latin unit.
    const compact = text.replace(/\s*([·/])\s*/g, '$1').replace(/(\d)\s+(?=[^\x00-\x7F])/g, '$1')
    if (fits(compact)) return { text: compact }
    return { text: text.replace(/\s+[·/]\s+/, '\n'), maxLines: 2 }
  }

  private resultSubtitle(section: CrossSearchSection, item: CrossSearchResultItem): MangaGridSubtitle {
    const sectionName = this.sourceSectionTitle(section)
    const detail = item.subtitle.trim()
    const subtitle = detail === sectionName || detail === item.sourceLabel ? '' : detail
    // When a chapter name or author is the match, show that clue in the card
    // so a result with an unrelated title still makes sense.
    if (subtitle.length > 0 && (item.matchQuality === 'metadata_prefix' ||
      item.matchQuality === 'metadata_contains')) return { text: subtitle }
    const comic = item.sourceKind === 'local' && item.localComicId !== undefined
      ? this.libraryStore.getComicSummary(item.localComicId) : undefined
    // An extension on a server has no local runtime ID. The same cover
    // and title can belong to two sources with independent reading state.
    const serverSource = comic?.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE ?
      comic.sourceMetadata?.sourceName : item.suwayomiSourceName
    if (serverSource && serverSource !== sectionName && serverSource !== item.sourceLabel) return { text: serverSource }
    const sourceId = comic?.sourceRuntimeId
    const sourceName = sourceId === undefined ? '' : sourceDisplayName(sourceId, comic?.sourceMetadata?.sourceName)
    if (sourceName.length > 0 && sourceName !== sectionName) return { text: sourceName }
    return item.countSubtitle === true ? this.countSubtitle(subtitle) : { text: subtitle }
  }

  private sourceFilterLabel(): string {
    const sourceFilter = this.effectiveSourceFilter()
    if (sourceFilter === 'local') {
      return s('search_filter_local') + (this.librarySource === undefined ? '' : ' · ' + this.librarySource.name)
    }
    return s('search_filter_' + sourceFilter)
  }

  private libraryQueryActive(value: string = this.queryText): boolean {
    return this.serverShelf !== undefined || this.privateShelfAccess !== undefined || this.coverTarget === undefined && this.migrationSources === undefined &&
      (this.librarySource !== undefined || parseLibrarySearchQuery(value).libraryOnly)
  }

  private effectiveSourceFilter(value: string = this.queryText): CrossSearchSourceFilter {
    return this.libraryQueryActive(value) ? 'local' : this.sourceFilter
  }

  private hasMeaningfulSearchQuery(value: string = this.queryText): boolean {
    return this.librarySource !== undefined || isCrossSearchQueryMeaningful(value)
  }

  private historyLabel(entry: SearchHistoryEntry): string {
    return entry.query.length > 0 ? entry.query : entry.librarySource?.name ?? ''
  }

  @Builder
  private EmptyResults() {
    Column({ space: ThemeConstants.SPACE_MD }) {
      Text(!this.hasMeaningfulSearchQuery() ? s('search_empty_idle_title') : s('search_empty_results_title'))
        .fontSize(ThemeConstants.FONT_SIZE_BODY)
        .fontWeight(FontWeight.Medium)
        .fontColor(ThemeConstants.TEXT_PRIMARY)
      if ((!this.serverShelf && this.privateShelfAccess === undefined && this.effectiveSourceFilter() !== 'private') || this.hasMeaningfulSearchQuery()) {
        Text(!this.hasMeaningfulSearchQuery() ? s('search_empty_idle_message') :
          s(this.effectiveSourceFilter() === 'pinned' && this.sections.length === 0
            ? 'search_empty_pinned_message' : 'search_empty_results_message'))
          .fontSize(ThemeConstants.FONT_SIZE_META)
          .lineHeight(ThemeConstants.LINE_HEIGHT_BODY)
          .fontColor(ThemeConstants.TEXT_SECONDARY)
          .textAlign(TextAlign.Center)
      }
      // A strict mode can empty a section the source did return hits for, so
      // name the reason instead of implying the query has no results at all.
      if (this.hasMeaningfulSearchQuery() && this.matchMode !== DEFAULT_SEARCH_MATCH_MODE) {
        Text(s('search_match_no_results_hint'))
          .fontSize(ThemeConstants.FONT_SIZE_META)
          .lineHeight(ThemeConstants.LINE_HEIGHT_BODY)
          .fontColor(ThemeConstants.BRAND_PRIMARY)
          .textAlign(TextAlign.Center)
          .onClick(() => { this.setMatchMode(DEFAULT_SEARCH_MATCH_MODE) })
      }
    }
    .width('100%')
    .padding(ThemeConstants.SPACE_XL)
    .borderRadius(ThemeConstants.RADIUS_CARD)
    .backgroundColor(ThemeConstants.CARD)
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  private HistoryPanel() {
      if (this.historyLoadState === SearchHistoryLoadState.LOADING) {
        Row({ space: ThemeConstants.SPACE_SM }) {
          LoadingProgress()
            .width(ThemeConstants.SPACE_XL)
            .height(ThemeConstants.SPACE_XL)
            .color(ThemeConstants.BRAND_PRIMARY)
          Text(s('common_loading'))
            .fontSize(ThemeConstants.FONT_SIZE_META)
            .fontColor(ThemeConstants.TEXT_SECONDARY)
        }
        .width('100%')
        .padding(ThemeConstants.SPACE_LG)
        .borderRadius(ThemeConstants.RADIUS_CARD)
        .backgroundColor(ThemeConstants.CARD)
        .justifyContent(FlexAlign.Center)
      } else if (this.historyLoadState === SearchHistoryLoadState.FAILED) {
        Text(s('common_load_failed'))
          .width('100%')
          .fontSize(ThemeConstants.FONT_SIZE_META)
          .fontColor(ThemeConstants.TEXT_SECONDARY)
          .padding(ThemeConstants.SPACE_LG)
          .borderRadius(ThemeConstants.RADIUS_CARD)
          .backgroundColor(ThemeConstants.CARD)
          .textAlign(TextAlign.Center)
      } else if (this.recentHistory.length === 0) {
        Column() {
          Text(s(this.effectiveSourceFilter() === 'private' ? 'search_empty_idle_title' : 'search_empty_idle_message'))
            .fontSize(ThemeConstants.FONT_SIZE_BODY)
            .fontColor(ThemeConstants.TEXT_TERTIARY)
            .textAlign(TextAlign.Center)
        }
        .width('100%')
        .padding({ top: ThemeConstants.SPACE_XXL })
        .justifyContent(FlexAlign.Center)
      } else {
        Column({ space: ThemeConstants.SPACE_SM }) {
          Row() {
            Text(s('search_recent_title'))
              .fontSize(ThemeConstants.FONT_SIZE_BODY)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeConstants.TEXT_SECONDARY)
              .layoutWeight(1)
            Button({ type: ButtonType.Circle, stateEffect: true }) {
              SymbolGlyph($r('sys.symbol.trash'))
                .fontSize(ThemeConstants.FONT_SIZE_BODY)
                .fontColor([ThemeConstants.TEXT_SECONDARY])
            }
            .width(ThemeConstants.ACTION_CHIP_HEIGHT)
            .height(ThemeConstants.ACTION_CHIP_HEIGHT)
            .backgroundColor(Color.Transparent)
            .accessibilityText(s('common_clear'))
            .onClick(() => {
              this.confirmClearHistory()
            })
          }
          .width('100%')
          .padding({ left: 4, right: 4, bottom: ThemeConstants.SPACE_XS })

          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(this.recentHistory.slice(0, this.visibleHistoryCount), (entry: SearchHistoryEntry) => {
              Row({ space: ThemeConstants.SPACE_XS }) {
                Text(this.historyLabel(entry))
                  .fontSize(ThemeConstants.FONT_SIZE_BODY)
                  .fontColor(ThemeConstants.TEXT_PRIMARY)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .backgroundColor(ThemeConstants.CARD)
              .borderRadius(ThemeConstants.RADIUS_ROUND)
              .padding({
                left: ThemeConstants.SPACE_MD,
                right: ThemeConstants.SPACE_MD,
                top: ThemeConstants.SPACE_SM,
                bottom: ThemeConstants.SPACE_SM,
              })
              .margin({ right: ThemeConstants.SPACE_SM, bottom: ThemeConstants.SPACE_SM })
              .onClick(() => {
                this.runHistoryQuery(entry)
              })
              .gesture(
                LongPressGesture({ repeat: false, duration: 500 })
                  .onAction(() => {
                    this.removeHistoryEntry(entry)
                  })
              )
              .onVisibleAreaChange([0.01], (visible: boolean) => {
                if (!visible || this.recentHistory.length <= this.visibleHistoryCount) return
                const tail = this.recentHistory[this.visibleHistoryCount - 1]
                if (recentSearchRowKey(entry) === recentSearchRowKey(tail)) {
                  this.visibleHistoryCount += SEARCH_HISTORY_PAGE_SIZE
                }
              })
            }, (entry: SearchHistoryEntry) => recentSearchRowKey(entry))
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
  }

  @Builder
  private ActiveFilterBadge() {
    Row({ space: ThemeConstants.SPACE_XS }) {
      Text(s('search_filter_label') + ': ' + this.sourceFilterLabel())
        .fontSize(ThemeConstants.FONT_SIZE_META)
        .fontColor(ThemeConstants.BRAND_PRIMARY)
      SymbolGlyph($r('sys.symbol.xmark'))
        .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
        .fontColor([ThemeConstants.BRAND_PRIMARY])
    }
    .padding({
      left: ThemeConstants.SPACE_MD,
      right: ThemeConstants.SPACE_MD,
      top: ThemeConstants.SPACE_XS,
      bottom: ThemeConstants.SPACE_XS,
    })
    .borderRadius(ThemeConstants.RADIUS_ROUND)
    .backgroundColor(ThemeConstants.CARD)
    .onClick(() => {
      if (this.librarySource !== undefined) {
        this.librarySource = undefined
        this.runImmediateQuery(this.queryText)
      } else {
        this.setSourceFilter(this.coverTarget ? 'source' : 'all')
      }
    })
  }

  private formatHistoryTime(updatedAt: number): string {
    const date = new Date(updatedAt)
    const month = (date.getMonth() + 1).toString().padStart(2, '0')
    const day = date.getDate().toString().padStart(2, '0')
    const hour = date.getHours().toString().padStart(2, '0')
    const minute = date.getMinutes().toString().padStart(2, '0')
    return `${month}-${day} ${hour}:${minute}`
  }

  private failedPrivateSection(section: CrossSearchSection): boolean {
    if (this.migrationCatalog) return section.state === 'failed' || section.state === 'timeout'
    return !this.serverShelf && this.privateShelfAccess === undefined && this.migrationSources === undefined &&
      this.coverTarget === undefined && (section.state === 'failed' || section.state === 'timeout') &&
      (section.sourceKind === 'komga' || section.sourceKind === 'kavita' || section.sourceKind === 'suwayomi' ||
        section.sourceKind === 'webdav' || section.sourceKind === 'opds')
  }

  private async retryPrivateSection(section: CrossSearchSection): Promise<void> {
    const service = this.service
    const serial = this.searchSerial
    const epoch = this.routeEpoch
    const id = section.id
    if (!service || !this.ownsRoute(epoch) || !this.failedPrivateSection(section) || this.privateRetries.includes(id)) return
    if (section.sourceKind === 'webdav') this.webDavOpenFailure = undefined
    this.privateRetries = this.privateRetries.concat([id])
    try {
      const catalog = this.migrationCatalog
      const source = catalog ? this.migrationSources?.find((key: string): boolean => catalog.pending(key).id === id) : undefined
      if (catalog && !source) return
      const replacement = catalog && source ? await catalog.resolve(source, this.resultsQuery,
        (): boolean => this.ownsRoute(epoch) && serial === this.searchSerial) :
        (await service.searchPrivateSection(section.sourceKind, this.resultsQuery, this.resultsMatchMode)).section
      if (!this.ownsRoute(epoch) || serial !== this.searchSerial) return
      this.sections = this.sections.map((current: CrossSearchSection): CrossSearchSection =>
        current.id === id ? replacement : current)
    } catch (error) {
      DiagnosticLogger.error('search_page', 'private_retry_failed', safeSearchDiagnostic(error as Error).code)
    } finally {
      if (this.ownsRoute(epoch) && serial === this.searchSerial) {
        this.privateRetries = this.privateRetries.filter((key: string): boolean => key !== id)
      }
    }
  }

  private sectionStatusText(section: CrossSearchSection): string {
    if (section.errorText.length > 0) {
      return section.errorText
    }
    return searchStateUserText(section.state, section.diagnosticCode)
  }

  private resultCard(item: CrossSearchResultItem, _libraryRevision: number): SourceManga {
    // A local cover can be repaired on the detail route while these results
    // stay mounted. Read the current summary without rerunning the search.
    const stored = item.localComicId === undefined ? undefined : this.libraryStore.getComicSummary(item.localComicId)
    if (stored !== undefined) void this.libraryPageUpdates.workCoverRevision(stored.id, stored.sourceKind)
    return { id: item.id, sourceId: item.sourceId ?? '', title: item.title,
      coverUrl: stored === undefined ? item.coverUri : comicDisplayCover(stored), url: item.sourceMangaUrl }
  }

  private resultCoverOptions(item: CrossSearchResultItem): MangaGridCoverOptions {
    // Both shelf searches and the global local group contain phone favorites.
    // A Suwayomi thumbnail is relative to the owning server, even in that group.
    const comic = item.localComicId === undefined ? undefined : this.libraryStore.getComicSummary(item.localComicId)
    if (comic?.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE) {
      return { nativeImage: false, imageId: comic.remoteResourceId ?? item.id,
        sourceKind: comic.sourceKind, remoteServerId: comic.remoteServerId }
    }
    const remoteKind = item.sourceKind === 'kavita' ? ComicSourceKind.KAVITA_REMOTE :
      item.sourceKind === 'suwayomi' ? ComicSourceKind.SUWAYOMI_REMOTE :
      item.sourceKind === 'komga' ? ComicSourceKind.KOMGA_REMOTE :
      item.sourceKind === 'opds' ? ComicSourceKind.OPDS_REMOTE :
      item.sourceKind === 'webdav' ? ComicSourceKind.WEBDAV_REMOTE : undefined
    return {
      nativeImage: remoteKind === undefined &&
        (item.sourceKind !== 'wasm' || (item.sourceId?.trim() ?? '').length === 0),
      imageId: item.sourceKind === 'webdav' && item.coverUri ? webDavResourceHash(item.coverUri) :
        item.suwayomiMangaId !== undefined ? String(item.suwayomiMangaId) :
          item.kavitaSeriesId ?? item.sourceMangaId ?? item.id,
      folder: item.webDavIsCollection || (item.sourceKind === 'opds' && !item.opdsPublicationId),
      sourceKind: remoteKind,
      remoteServerId: item.remoteServerId,
    }
  }

  private openResultCard(section: CrossSearchSection, id: string): void {
    const item = section.items.find((value: CrossSearchResultItem): boolean => value.id === id)
    if (item !== undefined) void this.openResult(item)
  }

  @Builder
  private HorizontalResults(row: SearchResultRow) {
    // Reuse the migration tile. Virtualize both axes of regular search so a
    // large local result set admits covers only as its cards become visible.
    List({ space: ThemeConstants.SPACE_SM }) {
      Repeat<CrossSearchResultItem>(row.section.items)
        .each((result: RepeatItem<CrossSearchResultItem>) => {
          ListItem() {
            MangaGridItem({
              manga: this.resultCard(result.item, this.libraryRevision),
              reserveTitleSpace: true,
              subtitle: this.resultSubtitle(row.section, result.item),
              deferOffscreenCover: true,
              coverOptions: this.resultCoverOptions(result.item),
              // Repeat may recycle this node. Resolve a tap from the current
              // card identity, never from a closure bound to a previous item.
              onMangaTap: (manga: SourceManga): void => { this.openResultCard(row.section, manga.id) },
            })
          }
          .width(SEARCH_RESULT_CARD_WIDTH)
        })
        .key((item: CrossSearchResultItem): string => item.id)
        .virtualScroll()
    }
    .width('100%')
    .opacity(this.entrance.entering(row.section.id) ? 0 : 1)
    .translate({ y: this.entrance.entering(row.section.id) ? 8 : 0 })
    .listDirection(Axis.Horizontal)
    .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
    .onWillStartDragging((): void => { dismissInputOnDrag(this.getUIContext(), this.chrome) })
    .scrollBar(BarState.Off)
    .contentStartOffset(SEARCH_SIDE_INSET)
    .contentEndOffset(SEARCH_SIDE_INSET)
    .alignListItem(ListItemAlign.Start)
    .cachedCount(0)
  }

  @Builder
  private SectionHeader(row: SearchResultRow) {
    // LazyForEach reuses the header. Read the observable section at Text,
    // or the first count will survive a removal even as the cards update.
    Text(row.kind === 'header' ? this.sectionTitle(row.section) : this.sourceSectionTitle(row.section))
      .fontSize(ThemeConstants.FONT_SIZE_BODY)
      .fontWeight(FontWeight.Medium)
      .fontColor(ThemeConstants.TEXT_SECONDARY)
      .padding({ left: 4, right: 4, top: 4, bottom: 2 })
      .width('100%')
  }

  private canContinueSection(section: CrossSearchSection): boolean {
    if (this.migrationCatalog) return this.migrationCatalog.continuation(section) !== undefined
    if ((section.state !== 'ready' && section.hasMore !== true) ||
      section.sourceKind !== 'wasm' || !section.id.startsWith('wasm:')) return false
    const entry = appSourceRuntimeRegistry.lookup(section.id.substring('wasm:'.length)).entry
    return entry !== undefined && entry.enabled && entry.capabilities.includes('search')
  }

  private continuationSource(section: CrossSearchSection): SourceRuntimeRegistryInstalledSourceSummary | undefined {
    if (!this.canContinueSection(section)) return undefined
    const sourceId = section.id.substring('wasm:'.length)
    const source = appSourceRuntimeRegistry.installedSourceSummaryForId(sourceId)
    return source !== undefined && source.sourceId === sourceId && source.enabled && source.capabilities.includes('search')
      ? source : undefined
  }

  private openSectionResults(section: CrossSearchSection): void {
    if (this.migrationCatalog) {
      const id = this.migrationCatalog.continuation(section)
      if (id && this.resultsQuery) {
        this.migrationCatalog.openResults(id, this.resultsQuery, (manga: SourceManga): void => this.onMangaSelected(manga))
      }
      return
    }
    const source = this.continuationSource(section)
    if (source !== undefined && this.resultsQuery.length > 0) {
      RouterHelper.pushSourceSearch({ source: source }, this.resultsQuery,
        this.coverTarget !== undefined ? (manga: SourceManga): void => { this.previewCover(manga) } :
          this.migrationSources === undefined ? undefined : (manga: SourceManga): void => { this.onMangaSelected(manga) },
        this.resultsMatchMode)
    }
  }

  @Builder
  private MigrationResults(section: CrossSearchSection) {
    Scroll() {
      Row({ space: ThemeConstants.SPACE_MD }) {
        ForEach(section.items, (item: CrossSearchResultItem) => {
          Column() {
            MangaGridItem({ manga: this.selectionManga(item), reserveTitleSpace: true,
              coverOptions: this.migrationCatalog ? this.resultCoverOptions(item) : undefined,
              onMangaTap: (): void => { this.onMangaSelected(this.selectionManga(item)) } })
          }
          .width(ThemeConstants.SOURCE_GRID_MIN_COLUMN_WIDTH)
          .priorityGesture(LongPressGesture({ repeat: false }).onAction((): void => { void this.openResult(item) }))
        }, (item: CrossSearchResultItem) => item.id)
      }
      .alignItems(VerticalAlign.Top)
      .justifyContent(FlexAlign.Start)
      .constraintSize({ minWidth: '100%' })
      .padding(SEARCH_SIDE_PADDING)
    }
    .scrollable(ScrollDirection.Horizontal)
    .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
    .onWillStartDragging((): void => { dismissInputOnDrag(this.getUIContext(), this.chrome) })
    .scrollBar(BarState.Off)
    .width('100%')
  }

  private selectionManga(item: CrossSearchResultItem): SourceManga {
    return { id: item.sourceMangaId ?? '', sourceId: item.sourceId ?? '', title: item.title,
      coverUrl: item.coverUri, coverHeaders: item.coverHeaders, url: item.sourceMangaUrl,
      author: this.migrationCatalog ? item.subtitle : undefined }
  }

  @Builder
  private ResultsSectionHeader(row: SearchResultRow) {
    if (this.canContinueSection(row.section)) {
      Row() {
        Text(this.sectionTitle(row.section))
          .fontSize(ThemeConstants.FONT_SIZE_BODY)
          .fontWeight(FontWeight.Medium)
          .fontColor(ThemeConstants.TEXT_SECONDARY)
          .layoutWeight(1)
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(ThemeConstants.FONT_SIZE_BODY)
          .fontColor([ThemeConstants.TEXT_SECONDARY])
      }
      .padding({ left: 4, right: 4, top: 4, bottom: 2 })
      .width('100%')
      .onClick(() => {
        this.openSectionResults(row.section)
      })
    } else {
      this.SectionHeader(row)
    }
  }

  @Builder
  private SearchResultContent(row: SearchResultRow) {
    if (row.kind === 'header') {
      this.ResultsSectionHeader(row)
    } else if (row.kind === 'results') {
      if (row.section.sourceKind === 'webdav' && this.migrationSources === undefined) {
        Column() {
          if (this.webDavOpenFailure || this.webDavOpening) {
            PrivateLibraryState({ inline: true, loading: this.webDavOpening, failure: this.webDavOpenFailure })
          }
          this.HorizontalResults(row)
        }
        .width('100%')
      } else if (this.migrationSources === undefined) {
        this.HorizontalResults(row)
      } else {
        this.MigrationResults(row.section)
      }
    } else {
      Column({ space: ThemeConstants.SPACE_SM }) {
        if (row.section.items.length === 0) {
          this.SectionHeader(row)
        }
        if (row.section.state === 'running' || row.section.state === 'pending') {
          Row({ space: ThemeConstants.SPACE_MD }) {
            LoadingProgress()
              .width(ThemeConstants.SPACE_XL)
              .height(ThemeConstants.SPACE_XL)
              .color(ThemeConstants.BRAND_PRIMARY)
            Text(this.sectionStatusText(row.section))
              .fontSize(ThemeConstants.FONT_SIZE_META)
              .fontColor(ThemeConstants.TEXT_SECONDARY)
          }
          .width('100%')
          .padding(ThemeConstants.SPACE_LG)
          .borderRadius(ThemeConstants.RADIUS_CARD)
          .backgroundColor(ThemeConstants.CARD)
          .justifyContent(FlexAlign.Center)
        } else if (this.failedPrivateSection(row.section)) {
          PrivateLibraryState({ inline: true, loading: this.privateRetries.includes(row.section.id),
            failure: { titleKey: 'search_state_failed', message: this.sectionStatusText(row.section),
              retry: () => this.retryPrivateSection(row.section) } })
        } else {
          Text(this.sectionStatusText(row.section))
            .width('100%')
            .fontSize(ThemeConstants.FONT_SIZE_META)
            .fontColor(ThemeConstants.TEXT_SECONDARY)
            .padding(ThemeConstants.SPACE_LG)
            .borderRadius(ThemeConstants.RADIUS_CARD)
            .backgroundColor(ThemeConstants.CARD)
          if (row.section.authentication !== undefined) {
            KomaActionButton({ label: s('source_login'), kind: 'primary',
              action: () => { this.authenticateSection(row.section) } })
          }
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  private previewCover(manga: SourceManga): void {
    if (!this.routeActive || this.coverTarget === undefined || this.candidate !== undefined) return
    this.candidate = manga
    // A single-source continuation pops back here before the sheet can be presented.
    if (this.chrome.visible) this.previewShown = true
  }

  @Builder
  private CoverPreview() {
    if (this.coverTarget !== undefined && this.candidate !== undefined) {
      CoverSearchPreview({
        target: this.coverTarget, manga: this.candidate, active: this.previewShown && this.chrome.visible,
        onClose: (): void => { this.previewShown = false },
        apply: (uri: string): boolean => {
          if (!this.routeActive || !this.previewShown || !this.chrome.visible || !this.onApplyCover(uri)) return false
          this.coverCommitted = true
          this.previewShown = false
          return true
        },
      })
    }
  }

  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      // A second bindSheet on the web challenge host would replace its binding.
      Column() {}.width(0).height(0)
        .bindSheet($$this.previewShown, this.CoverPreview, komaModalSheetOptions({
          height: SheetSize.FIT_CONTENT, detents: [582, SheetSize.LARGE], detentSelection: 582,
          showClose: false, enableOutsideInteractive: false,
          onDisappear: (): void => {
            this.candidate = undefined
            if (this.coverCommitted) {
              this.coverCommitted = false
              this.onCoverCommitted()
            } else this.handleWebChallenges()
          },
        }))
      SourceAuthenticationSheetHost({ request: this.authentication, active: this.routeActive && this.chrome.formRouteActive })
      SecondaryListScaffold({
        titleSearch: this.chrome,
        scroller: this.chrome.scroller,
        listSpace: ThemeConstants.SPACE_MD,
        // Horizontal result rows own their end insets inside the scrollable
        // content. Inset other rows individually to keep the full viewport.
        horizontalPadding: 0,
        pinnedOverlayHeight: SEARCH_TITLE_BOTTOM_HEIGHT,
        bottomPadding: ThemeConstants.SPACE_XL,
        floatingTabTailPadding: !this.serverShelf && this.migrationSources === undefined ? ThemeConstants.FLOATING_TAB_BAR_CLEARANCE : 0,
        reserveTitleBar: true,
      }) {
          if (this.aliasBook && this.aliases.values.length > 0) {
            ListItem() { TitleAliasRail({ chrome: this.chrome, search: this.aliases }) }
              .padding(SEARCH_SIDE_PADDING).transition(controlTransition())
          }
          if (this.aliasBook && !this.loading && this.hasMeaningfulSearchQuery() &&
            this.resultRowCount === 0 && this.totalResultCount() === 0 && this.feedbackText.length === 0) {
            ListItem() {
              TitleAliasEmpty({ title: s('search_empty_results_title'), chrome: this.chrome,
                hint: this.matchMode !== DEFAULT_SEARCH_MATCH_MODE ? s('search_match_no_results_hint') : '',
                request: (): void => this.toggleAliases() })
            }.padding(SEARCH_SIDE_PADDING).transition(TransitionEffect.asymmetric(controlTransition(), TransitionEffect.IDENTITY))
          }
          if (this.serverShelf || this.privateShelfAccess !== undefined) {
            ListItem() {
              Text(s('search_filter_label') + ': ' + s(this.serverShelf ? 'suwayomi_library' : 'library_private_shelf'))
                .fontSize(ThemeConstants.FONT_SIZE_META)
                .fontColor(ThemeConstants.TEXT_SECONDARY)
            }
            .padding(SEARCH_SIDE_PADDING)
          } else if (this.migrationSources === undefined && (this.librarySource !== undefined || this.sourceFilter !== (this.coverTarget ? 'source' : 'all'))) {
            ListItem() {
              this.ActiveFilterBadge()
            }
            .padding(SEARCH_SIDE_PADDING)
          }
          if (this.feedbackText.length > 0) {
            ListItem() {
              Text(this.feedbackText)
                .width('100%')
                .fontSize(ThemeConstants.FONT_SIZE_BODY)
                .fontColor(ThemeConstants.DANGER)
                .padding(ThemeConstants.SPACE_LG)
                .borderRadius(ThemeConstants.RADIUS_CARD)
                .backgroundColor(ThemeConstants.CARD)
            }
            .padding(SEARCH_SIDE_PADDING)
          }
          if (!this.aliasBook && !this.loading && this.hasMeaningfulSearchQuery() && this.resultRowCount === 0 && this.totalResultCount() === 0 && this.feedbackText.length === 0) {
            ListItem() {
              this.EmptyResults()
            }
            .padding(SEARCH_SIDE_PADDING)
          }
          if (!this.loading && !this.hasMeaningfulSearchQuery() && this.feedbackText.length === 0) {
            ListItem() {
              if (!this.serverShelf && this.privateShelfAccess === undefined && this.coverTarget === undefined) this.HistoryPanel()
              else this.EmptyResults()
            }
            .padding(SEARCH_SIDE_PADDING)
          }
          if (this.chrome.resultsOnly && this.loading && this.resultRowCount === 0) {
            ListItem() {
              Row({ space: ThemeConstants.SPACE_MD }) {
                LoadingProgress().width(ThemeConstants.SPACE_XL).height(ThemeConstants.SPACE_XL)
                  .color(ThemeConstants.BRAND_PRIMARY)
                Text(s('search_state_running')).fontSize(ThemeConstants.FONT_SIZE_META)
                  .fontColor(ThemeConstants.TEXT_SECONDARY)
              }.width('100%').padding(ThemeConstants.SPACE_LG)
                .borderRadius(ThemeConstants.RADIUS_CARD).backgroundColor(ThemeConstants.CARD)
            }
            .padding(SEARCH_SIDE_PADDING)
          }
          LazyForEach(this.resultRows, (row: SearchResultRow) => {
            ListItem() { this.SearchResultContent(row) }
              .padding(row.kind === 'results' ? 0 : SEARCH_SIDE_PADDING)
          }, (row: SearchResultRow): string => row.key)
      }


    }
    .width('100%')
    .height('100%')
    .backgroundColor(ThemeConstants.BG_SUB)
    .bindSheet($$this.webChallengeShown, this.WebChallengeSheet, komaSheetOptions({
      detents: [SheetSize.LARGE], showClose: false,
      enableOutsideInteractive: false, enableFloatingDragBar: true,
      onDisappear: () => { this.finishWebChallengeDismiss() },
    }))
  }
}
