import { komaSheetOptions, komaToastOptions } from '../theme/KomaPopupOptions'
import { SourceCatalogFiltersContent } from '../components/SourceCatalogFiltersContent'
import { komaModalSheetOptions } from '../components/KomaModalScaffold'
import { PinnedSourceOrderSheet } from '../components/PinnedSourceOrderSheet'
import { appSourceCatalogFilters, SourceCatalogFilterState } from '../state/SourceCatalogFilterState'
import { SourceCatalogPageChrome } from '../state/SourceCatalogPageChrome'
import { SourceCatalogListRow } from '../model/SourceCatalogListData'
import { SourceCatalogRows, SourceCatalogStyle } from '../state/SourceCatalogMotion'
import { groupSourcesByLanguage, SourceLanguageGroup, sourceCatalogLanguage, sourceCatalogRating,
  sourceMatchesCatalogFilters, sourceMatchesCatalogSearch } from '../model/SourceCatalogPresentation'
import { BrowseRootSection } from '../state/SourceBrowseState'
import { sourceLanguageName } from '../sourceRuntime/SourceLanguagePresentation'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { appSourceHealthBatch, catalogHealthCheckOrder } from '../model/SourceHealthCheck'
import { compareSourceNames } from '../sourceRuntime/SourceListOrder'
import { resolveSourceLocalizedName } from '../sourceRuntime/SourceLocalizedNames'
import { sourceDisplayDescription, sourceDisplayName } from '../sourceRuntime/SourceRuntimeAppRegistry'
import { PullRefreshListScaffold } from '../components/PullRefreshListScaffold'
import { SourceListItem } from '../components/SourceListItem'
import { KomaEmptyState } from '../components/ui/KomaEmptyState'
import { SEARCH_TITLE_BOTTOM_HEIGHT } from '../components/SearchTitleField'
import { GroupedListRowSurface, GroupedListSection, SectionHeader } from '../components/ui/GroupedListSection'
import { ListDisclosureContent, ListDisclosureMotion } from '../components/ui/ListDisclosureContent'
import { WIDE_PAIR_SIZE, WidePairDivider, WidePairRow, usesWideTwoColumnLayout } from '../components/ui/WideTwoColumn'
import { connectLayoutSafeArea, LayoutSafeAreaState } from '../state/LayoutSafeAreaState'
import { ThemeConstants } from '../theme/ThemeConstants'
import { BrowseSourceCatalog } from '../viewmodel/BrowseSourceCatalog'
import { BrowseViewModel } from '../viewmodel/BrowseViewModel'
import { appSourcePackageManagerCache } from '../viewmodel/SourcePackageManagerCache'
import { SourceRuntimeRegistry, SourceRuntimeCatalogItem, SourceRuntimeRegistryInstalledSourceSummary } from '../sourceRuntime/SourceRuntimeRegistry'
import { appSourceRuntimeRegistry } from '../sourceRuntime/SourceRuntimeAppRegistry'
import { RouterHelper } from '../common/RouterHelper'
import { RouteName } from '../common/Constants'
import { common } from '@kit.AbilityKit'
import { RemoteServerAvailability, RemoteServerStore } from '../model/RemoteServerStore'
import { LibraryStore } from '../model/LibraryStore'
import { LibraryStorePersistenceService } from '../model/LibraryPersistence'
import { createSeededLibraryStore } from '../model/MockLibraryData'
import { AppStrings } from '../i18n/AppStrings'
import { connectLanguageState, LanguageState } from '../state/LanguageState'
import { connectSourceRuntimeState, SourceRuntimeState } from '../state/SourceRuntimeState'
import { RootNavigationState } from '../state/RootNavigationState'
import { reloadInstalledSourcePackages } from '../sourceRuntime/SourceRuntimeAppRegistry'

function s(name: string): string {
  return AppStrings.get(name)
}

export type PrivateBrowseSourceKey = 'komga' | 'kavita' | 'suwayomi' | 'webdav' | 'opds'

// Each virtual row can contain two cards. Refill the wider buffer while
// idle; during an active fling only prepare the next row on either side.
const BROWSE_SOURCE_ROW_CACHE: CacheCountInfo = { minCount: 1, maxCount: 5 }
// The first viewport and its nearest rows arrive a row at a time. Once the
// viewport is filled, ArkUI can prefetch the virtual tail on its normal policy.
const BROWSE_ENTRY_ROW_LIMIT: number = 12
// TabContent may not deliver an ArkUI frame callback while still becoming
// visible. Pace the initial publications independently of that handoff.
const BROWSE_ENTRY_ROW_INTERVAL_MS: number = 16
type BrowseShortcut = 'recent' | 'pinned'

// Recent is a second shortcut to the same source. Pinning moves the ordinary
// entry between sections without moving that independent shortcut.
function browseSourceKey(id: string, shortcut?: BrowseShortcut): string {
  return shortcut === 'recent' ? 'recent:' + id : id
}

interface PrivateBrowseSourceEntry {
  key: PrivateBrowseSourceKey
  title: string
  badge: ResourceStr
  detail: ResourceStr
  identityIcon: Resource
  color: ResourceColor
  configured: boolean
  needsRepair: boolean
}

interface BrowseCatalogOrder {
  sources: SourceRuntimeCatalogItem[]
  displayNames: Map<string, string>
}

interface BrowseLanguageRow {
  key: string
  language: string
  count: number
  sources: SourceRuntimeCatalogItem[]
  index: number
  first: boolean
  last: boolean
  leadingSpace: number
  disclosureRows?: BrowseLanguageRow[]
  shortcut?: BrowseShortcut
}

@ComponentV2
export struct BrowsePage {
  @Param chrome: SourceCatalogPageChrome = new SourceCatalogPageChrome()
  @Param rootSection: BrowseRootSection = 'libraries'
  @Local private catalogFilters: SourceCatalogFilterState = appSourceCatalogFilters
  @Local private languageMotion: ListDisclosureMotion = new ListDisclosureMotion()
  @Local private filtersShown: boolean = false
  @Local private pinnedOrderShown: boolean = false
  @Local private browseSafeArea: LayoutSafeAreaState = connectLayoutSafeArea()
  private readonly catalogListData = new SourceCatalogRows<BrowseLanguageRow>(() => this.browseScroller,
    (row: BrowseLanguageRow): string[] => row.sources.map((source: SourceRuntimeCatalogItem): string =>
      browseSourceKey(source.sourceId, row.shortcut)))
  private readonly catalogStyle = new SourceCatalogStyle()
  private catalogPending: boolean = false

  @Local private catalogFirstRows: number = 0
  @Local private catalogEntryComplete: boolean = false
  private catalogEntryTimer: number = -1
  private catalogPageMounted: boolean = false

  @Monitor('catalogRows', 'rootSection')
  private publishLanguageRows(): void {
    if (!this.catalogEntryComplete && this.catalogFirstRows === 0) {
      this.scheduleCatalogRow()
      return
    }
    if (this.catalogEntryComplete && this.rootSection === 'sources' && this.catalogPageMounted &&
      this.active && this.catalogCovered()) {
      // pushPath records a visit before Navigation reports the hidden bar.
      // Preserve the old shortcuts until the return, not the old store order.
      this.catalogPending = true
      return
    }
    const rows = this.catalogRows
    this.catalogPending = false
    if (this.catalogEntryComplete && this.active && this.catalogPageMounted && this.rootSection === 'sources' &&
      this.languageMotion.section === undefined && this.languageMotion.iconHandoffSection === undefined) {
      this.catalogListData.publish(this.getUIContext(), rows)
    } else {
      this.catalogListData.replace(this.catalogEntryComplete ? rows : rows.slice(0, this.catalogFirstRows))
    }
    this.scheduleCatalogRow()
  }

  private catalogCovered(): boolean {
    if (!this.rootNavigation.visible) return true
    const names = RouterHelper.getAppPathStack()?.getAllPathName()
    return names?.includes(RouteName.SOURCE_BROWSE) === true || names?.includes(RouteName.SOURCE_SEARCH) === true
  }

  private scheduleCatalogRow(): void {
    if (!this.catalogPageMounted || this.rootSection !== 'sources' ||
      this.catalogEntryComplete || this.catalogEntryTimer >= 0) return
    this.catalogEntryTimer = setTimeout((): void => {
      this.catalogEntryTimer = -1
      if (!this.catalogPageMounted || this.rootSection !== 'sources') return
      if (this.catalogFirstRows >= Math.min(this.catalogRows.length, BROWSE_ENTRY_ROW_LIMIT)) {
        this.catalogEntryComplete = true
        this.catalogListData.replace(this.catalogRows)
        return
      } else {
        this.catalogFirstRows++
      }
      this.publishLanguageRows()
    }, BROWSE_ENTRY_ROW_INTERVAL_MS)
  }

  @Monitor('catalogFilters.listStyle')
  private onSourceListStyleChanged(): void {
    this.languageMotion.invalidateRowHeights()
    this.catalogStyle.set(this.getUIContext(), this.catalogFilters.listStyle, (): boolean =>
      this.catalogPageMounted && this.active && this.rootNavigation.visible && this.rootSection === 'sources')
  }

  @Computed
  private get usesWideSourceRows(): boolean {
    // The page fills the main window and shares the settings home's width gate.
    return usesWideTwoColumnLayout(this.browseSafeArea.windowWidthVp)
  }

  private runtimeSourceSignature(source: SourceRuntimeCatalogItem): string[] {
    // The app registry supplied the exact names used to sort these rows.
    // An injected registry still uses the live app label, as SourceListItem does.
    const name = this.sourceRegistry === appSourceRuntimeRegistry ?
      this.orderedCatalog.displayNames.get(source.sourceId) : undefined
    return [source.sourceId, source.version, name ?? sourceDisplayName(source.sourceId, source.displayName)]
  }

  private privateSourceSignature(entry: PrivateBrowseSourceEntry): string[] {
    return [entry.key, entry.title, String(entry.detail), String(entry.badge), String(entry.configured)]
  }

  @Monitor('chrome.requestId')
  private onCatalogAction(): void {
    if (!this.active || !this.rootNavigation.visible) return
    if (this.chrome.action === 'filters') this.filtersShown = true
    if (this.chrome.action === 'healthCheck') {
      appSourceHealthBatch.toggle(catalogHealthCheckOrder(this.enabledRuntimeSources, this.catalogFilters.pinnedSourceIds,
        (language: string): boolean => this.catalogFilters.languageGroupExpanded(language, this.chrome.search.query) === false))
    }
  }

  @Computed
  private get catalogLanguages(): string[] {
    return Array.from(new Set(this.installedSources.map((source: SourceRuntimeCatalogItem): string =>
      sourceCatalogLanguage(source.language)))).sort()
  }

  @Computed
  private get hasAdultSources(): boolean {
    return this.installedSources.some((source: SourceRuntimeCatalogItem): boolean =>
      source.enabled && sourceCatalogRating(source.nsfw, source.contentRating) === 'adult')
  }

  @Computed
  private get sourcesByLanguage(): Record<string, SourceRuntimeCatalogItem[]> {
    const result: Record<string, SourceRuntimeCatalogItem[]> = {}
    const pinned = new Set(this.catalogFilters.pinnedSourceIds)
    groupSourcesByLanguage(this.enabledRuntimeSources.filter((source: SourceRuntimeCatalogItem): boolean =>
      !pinned.has(source.sourceId)),
      (source: SourceRuntimeCatalogItem): string => source.language)
      .forEach((group: SourceLanguageGroup<SourceRuntimeCatalogItem>): void => {
        result[group.language] = group.items
      })
    return result
  }

  @Computed
  private get enabledRuntimeSourcesById(): Map<string, SourceRuntimeCatalogItem> {
    const byId = new Map<string, SourceRuntimeCatalogItem>()
    this.enabledRuntimeSources.forEach((source: SourceRuntimeCatalogItem): void => {
      byId.set(source.sourceId, source)
    })
    return byId
  }

  private runtimeSourcesInOrder(ids: string[]): SourceRuntimeCatalogItem[] {
    const sources: SourceRuntimeCatalogItem[] = []
    const byId = this.enabledRuntimeSourcesById
    ids.forEach((id: string): void => {
      const source = byId.get(id)
      if (source !== undefined) sources.push(source)
    })
    return sources
  }

  @Computed
  private get pinnedRuntimeSources(): SourceRuntimeCatalogItem[] {
    return this.runtimeSourcesInOrder(this.catalogFilters.pinnedSourceIds)
  }

  @Computed
  private get recentRuntimeSources(): SourceRuntimeCatalogItem[] {
    // This shortcut group shares the live catalog filters. Pins and language
    // groups continue to own their existing rows regardless of the last visit.
    return this.runtimeSourcesInOrder(this.catalogFilters.recentSourceIds)
  }

  private toggleSourcePin(id: string): void {
    // Let the HDS click return before changing the row. The same catalog
    // publication owns pin, unpin, manual order and a failed write's rollback.
    setTimeout((): void => {
      if (!this.active || !this.rootNavigation.visible || !this.catalogFilters.loaded) return
      const pinned = !this.catalogFilters.pinnedSourceIds.includes(id)
      void this.catalogFilters.setSourcePinned(id, pinned).catch((): void => {
        if (this.active && this.rootNavigation.visible) {
          this.getUIContext().getPromptAction().showToast(komaToastOptions({ message: s('browse_source_pin_save_failed') }))
        }
      })
    }, 0)
  }

  @Computed
  private get languageRows(): BrowseLanguageRow[] {
    if (this.rootSection !== 'sources') return []
    const rows: BrowseLanguageRow[] = []
    const hasLeadingSection = this.recentRuntimeSources.length > 0 || this.pinnedRuntimeSources.length > 0
    Object.keys(this.sourcesByLanguage).forEach((language: string): void => {
      const sources = this.sourcesByLanguage[language]
      const visibleCount = this.languageMotion.rowLimit(language,
        this.catalogFilters.languageGroupExpanded(language, this.chrome.search.query) !== false,
        Math.ceil(sources.length / WIDE_PAIR_SIZE))
      const disclosureRows: BrowseLanguageRow[] | undefined = this.languageMotion.section === language ? [] : undefined
      rows.push({ key: 'language:' + language, language, count: sources.length, sources: [],
        index: 0, first: false, last: false,
        leadingSpace: hasLeadingSection || rows.length > 0 ? ThemeConstants.SPACE_SM : 0,
        disclosureRows })
      const cardRows = disclosureRows ?? rows
      for (let index = 0; index < visibleCount; index++) {
        const start = index * WIDE_PAIR_SIZE
        const pair = sources.slice(start, start + WIDE_PAIR_SIZE)
        cardRows.push({ key: language + ':' + this.pairRowKey(pair,
          (source: SourceRuntimeCatalogItem): string[] => this.runtimeSourceSignature(source)),
          language, count: sources.length, sources: pair, index,
          first: index === 0, last: start + WIDE_PAIR_SIZE >= sources.length,
          leadingSpace: index === 0 ? ThemeConstants.SPACE_XS : 0 })
      }
    })
    return rows
  }

  @Computed
  private get catalogRows(): BrowseLanguageRow[] {
    if (this.rootSection !== 'sources') return []
    const rows: BrowseLanguageRow[] = []
    this.appendShortcutRows(rows, 'recent', this.recentRowGroups)
    this.appendShortcutRows(rows, 'pinned', this.pinnedRowGroups)
    return rows.concat(this.languageRows)
  }

  private appendShortcutRows(target: BrowseLanguageRow[], shortcut: BrowseShortcut,
    pairs: SourceRuntimeCatalogItem[][]): void {
    if (pairs.length === 0) return
    target.push({ key: shortcut + ':heading', shortcut, language: '', count: 0, sources: [], index: 0,
      first: false, last: false, leadingSpace: target.length === 0 ? 0 : ThemeConstants.SPACE_SM })
    pairs.forEach((pair: SourceRuntimeCatalogItem[], index: number): void => {
      target.push({ key: shortcut + ':' + this.pairRowKey(pair,
        (source: SourceRuntimeCatalogItem): string[] => this.runtimeSourceSignature(source)),
        shortcut, language: '', count: 0, sources: pair, index, first: index === 0,
        last: index === pairs.length - 1, leadingSpace: index === 0 ? ThemeConstants.SPACE_XS : 0 })
    })
  }

  private toggleLanguageGroup(language: string, count: number, headerBottom?: number): void {
    const expanded = this.catalogFilters.languageGroupExpanded(language, this.chrome.search.query)
    if (expanded === undefined) return
    this.languageMotion.run(this.getUIContext(), language, expanded,
      Math.ceil(count / WIDE_PAIR_SIZE), headerBottom, this.usesWideSourceRows ? 1 : WIDE_PAIR_SIZE)
    void this.catalogFilters.toggleLanguageGroup(language).catch((): void => {
      DiagnosticLogger.warn('browse', 'save_language_disclosure', 'Could not save language group state')
    })
  }

  @Builder
  private CatalogFilters() {
    SourceCatalogFiltersContent({ filters: this.catalogFilters, languages: this.catalogLanguages,
      hasAdultSources: this.hasAdultSources,
      onClose: (): void => { this.filtersShown = false } })
  }

  @Local private languageState: LanguageState = connectLanguageState()
  @Local private sourceRuntimeState: SourceRuntimeState = connectSourceRuntimeState()
  private readonly sourceCatalog: BrowseSourceCatalog = new BrowseSourceCatalog()
  // Counts and rows observe one new array per revision, including uninstall.
  @Local private installedSources: SourceRuntimeCatalogItem[] = []
  @Local private komgaAvailability: RemoteServerAvailability = 'missing'
  @Local private suwayomiAvailability: RemoteServerAvailability = 'missing'
  @Local private kavitaAvailability: RemoteServerAvailability = 'missing'
  @Local private opdsAvailability: RemoteServerAvailability = 'missing'
  @Local private webDavAvailability: RemoteServerAvailability = 'missing'
  @Param browseScroller: Scroller = new Scroller()
  @Event onRootScroll: (offset: number, state: ScrollState) => void = (_offset: number, _state: ScrollState) => {}
  @Param active: boolean = false
  @Param rootNavigation: RootNavigationState = new RootNavigationState()
  private displayedSourceRevision: number = -1
  private availabilityEpoch: number = 0
  @Param sourceRegistry: SourceRuntimeRegistry = appSourceRuntimeRegistry
  @Param libraryStore: LibraryStore = createSeededLibraryStore()
  @Param libraryPersistenceService?: LibraryStorePersistenceService = undefined
  @Event onLibraryChanged: () => void = () => {}
  @Event onOpenReader: (comicId: string, chapterId?: string) => void = () => {}
  @Event onOpenSourcePackageManager: () => void = () => {}
  @Event onOpenKomgaBrowse: () => void = () => {}
  @Event onOpenSuwayomiBrowse: () => void = () => {}
  @Event onOpenKavitaBrowse: () => void = () => {}
  @Event onOpenOpdsBrowse: () => void = () => {}
  @Event onOpenWebDavBrowse: () => void = () => {}
  @Event onConfigurePrivateSource: (key: PrivateBrowseSourceKey) => void = (_key: PrivateBrowseSourceKey) => {}

  private openSource(source: SourceRuntimeRegistryInstalledSourceSummary): void {
    RouterHelper.pushSourceBrowse({ source: source })
  }

  private openSourceSearch(source: SourceRuntimeRegistryInstalledSourceSummary): void {
    RouterHelper.pushSourceSearch({ source: source })
  }

  private openKomga(): void {
    this.onOpenKomgaBrowse()
  }

  private openKavita(): void {
    this.onOpenKavitaBrowse()
  }

  private openWebDav(): void {
    this.onOpenWebDavBrowse()
  }

  private openOpds(): void {
    this.onOpenOpdsBrowse()
  }

  @Computed
  private get privateSourceEntries(): PrivateBrowseSourceEntry[] {
    const entries: PrivateBrowseSourceEntry[] = [
      {
        key: 'komga',
        identityIcon: $r('app.media.private_komga'),
        title: s('route_komga_title'),
        badge: s('browse_komga_tag'),
        detail: s(this.komgaAvailability === 'repair' ? 'server_needs_repair' : 'browse_komga_detail'),
        color: ThemeConstants.SOURCE_KOMGA_COLOR,
        configured: this.komgaAvailability !== 'missing',
        needsRepair: this.komgaAvailability === 'repair',
      },
      {
        key: 'kavita',
        identityIcon: $r('app.media.private_kavita'),
        title: s('route_kavita_title'),
        badge: s('browse_kavita_tag'),
        detail: s(this.kavitaAvailability === 'repair' ? 'server_needs_repair' : 'browse_kavita_detail'),
        color: ThemeConstants.SOURCE_KAVITA_COLOR,
        configured: this.kavitaAvailability !== 'missing',
        needsRepair: this.kavitaAvailability === 'repair',
      },
      {
        key: 'suwayomi',
        identityIcon: $r('app.media.private_suwayomi'),
        title: s('route_suwayomi_title'),
        badge: s('browse_kavita_tag'),
        detail: s(this.suwayomiAvailability === 'repair' ? 'server_needs_repair' : 'browse_suwayomi_detail'),
        color: ThemeConstants.STATUS_INFO,
        configured: this.suwayomiAvailability !== 'missing',
        needsRepair: this.suwayomiAvailability === 'repair',
      },
      {
        key: 'webdav',
        identityIcon: $r('app.media.private_webdav'),
        title: s('route_webdav_title'),
        badge: s('browse_webdav_tag'),
        detail: s(this.webDavAvailability === 'repair' ? 'server_needs_repair' : 'browse_webdav_detail'),
        color: ThemeConstants.SOURCE_WEBDAV_COLOR,
        configured: this.webDavAvailability !== 'missing',
        needsRepair: this.webDavAvailability === 'repair',
      },
      {
        key: 'opds',
        identityIcon: $r('app.media.private_opds'),
        title: s('route_opds_title'),
        badge: s('browse_opds_tag'),
        detail: s(this.opdsAvailability === 'repair' ? 'server_needs_repair' : 'browse_opds_detail'),
        color: ThemeConstants.SOURCE_OPDS_COLOR,
        configured: this.opdsAvailability !== 'missing',
        needsRepair: this.opdsAvailability === 'repair',
      },
    ]
    return entries
  }

  private openPrivateSource(key: PrivateBrowseSourceKey): void {
    if (key === 'komga') {
      this.openKomga()
      return
    }
    if (key === 'kavita') {
      this.openKavita()
      return
    }
    if (key === 'suwayomi') {
      this.onOpenSuwayomiBrowse()
      return
    }
    if (key === 'webdav') {
      this.openWebDav()
      return
    }
    this.openOpds()
  }

  // Rows, their dividers and the heading share one derived order. Sorting in
  // each row's builder repeats the whole list's work during every refresh.
  @Computed
  private get orderedCatalog(): BrowseCatalogOrder {
    const locale = this.languageState.effectiveLocale
    const filters = this.catalogFilters.filtersForCatalog(this.hasAdultSources)
    const sources = this.installedSources.filter((source: SourceRuntimeCatalogItem): boolean => source.enabled &&
      sourceMatchesCatalogFilters(source.language, source.nsfw, source.contentRating, filters))
    // Name resolution and collation depend on the installed revision, locale
    // and catalog filters. Typing a search or opening a group changes none of
    // those. Keep the order on this page only and never sort the owner array.
    const displayNames = new Map<string, string>()
    sources.forEach((source: SourceRuntimeCatalogItem): void => {
      displayNames.set(source.sourceId, resolveSourceLocalizedName(source.displayName, source.localizedNames, locale, source.presentation))
    })
    if (sources.length > 1) {
      const collator = new Intl.Collator('zh-CN')
      sources.sort((left: SourceRuntimeCatalogItem, right: SourceRuntimeCatalogItem): number =>
        compareSourceNames(displayNames.get(left.sourceId) ?? left.displayName, left.sourceId,
          displayNames.get(right.sourceId) ?? right.displayName, right.sourceId, collator))
    }
    return { sources, displayNames }
  }

  @Computed
  private get enabledRuntimeSources(): SourceRuntimeCatalogItem[] {
    const order = this.orderedCatalog
    const query = this.chrome.search.query
    if (query.trim().length === 0) return order.sources
    return order.sources.filter((source: SourceRuntimeCatalogItem): boolean =>
      sourceMatchesCatalogSearch(query, order.displayNames.get(source.sourceId) ?? source.displayName,
        source.displayName, source.localizedNames, source.sourceId, source.presentation))
  }

  @Builder
  private EmptySources() {
    KomaEmptyState({
      icon: $r('sys.symbol.compass'),
      title: s(this.chrome.search.query.trim().length > 0 ? 'source_catalog_search_no_matches' :
        this.installedSources.some((source: SourceRuntimeCatalogItem): boolean => source.enabled) ?
          'source_catalog_no_matches' : 'browse_empty_title'),
      message: s(this.chrome.search.query.trim().length > 0 ? 'source_catalog_search_hint' :
        this.installedSources.some((source: SourceRuntimeCatalogItem): boolean => source.enabled) ?
          'source_catalog_no_matches_hint' : 'browse_empty_message'),
      showAction: false,
    })
  }

  @Builder
  private PrivateSourceRow(entry: PrivateBrowseSourceEntry) {
    SourceListItem({
      title: entry.title,
      subtitle: entry.detail,
      badge: entry.badge,
      accentColor: entry.color,
      identityIcon: entry.identityIcon,
      identityInset: entry.key === 'opds' || entry.key === 'webdav' ? 5 : 0,
      showSearchButton: false,
      onActivate: () => {
        if (entry.configured && !entry.needsRepair) this.openPrivateSource(entry.key)
        else this.onConfigurePrivateSource(entry.key)
      },
    })
  }

  @Builder
  private PrivateSourceListItems(configured: boolean) {
    ListItem() {
      GroupedListSection({ title: s(configured ? 'browse_private_sources_heading' : 'browse_private_add_heading') }) {
        this.PrivateSourceRows(configured)
      }
    }
    .padding({ top: this.privateRowGroups.length > 0 && !configured ? ThemeConstants.SPACE_SM : 0 })
  }

  @Builder
  private PrivateLibraryListItems() {
    if (this.privateRowGroups.length === 0) {
      ListItem() {
        KomaEmptyState({ icon: $r('sys.symbol.books_vertical_fill'), title: s('browse_private_setup_title'),
          message: s('browse_private_setup_detail') })
      }
    } else {
      this.PrivateSourceListItems(true)
    }
    if (this.addPrivateRowGroups.length > 0) this.PrivateSourceListItems(false)
  }

  @Builder
  private RuntimeSourceRow(source: SourceRuntimeRegistryInstalledSourceSummary | undefined, key: string,
    disclosureLanguage?: string) {
    if (source !== undefined) {
      SourceListItem({ source, subtitle: `v${source.version}`, languageBadge: '',
        detailed: this.catalogStyle.detailed,
        description: this.catalogStyle.detailed ?
          sourceDisplayDescription(source.sourceId, source.description ?? '').trim() : '',
        accentColor: ThemeConstants.SOURCE_WASM_COLOR, showSearchButton: false, showPinButton: this.catalogFilters.loaded,
        pinned: this.catalogFilters.pinnedSourceIds.includes(source.sourceId),
        // Warm icons can still miss ArkUI's decoded cache when virtual rows are
        // recreated. Keep decoding off the UI thread during ordinary scrolling.
        allowSynchronousIconReload: this.catalogListData.motion.transferringCell(key) ||
          (disclosureLanguage !== undefined && this.languageMotion.iconHandoffSection === disclosureLanguage),
        onSourceTap: (selected: SourceRuntimeRegistryInstalledSourceSummary): void => { this.openSource(selected) },
        onPinToggle: (id: string): void => { this.toggleSourcePin(id) } })
    }
  }

  // Row source for each merged group. The builders below take no data
  // argument on purpose: @Builder parameters pass by value, so a computed array
  // handed in as an argument keeps rendering its first-frame rows and pins,
  // removals and filter updates never reach the list.
  @Computed
  private get pinnedRowGroups(): SourceRuntimeCatalogItem[][] {
    return this.pairRows(this.pinnedRuntimeSources)
  }

  @Computed
  private get recentRowGroups(): SourceRuntimeCatalogItem[][] {
    return this.pairRows(this.recentRuntimeSources)
  }

  @Computed
  private get privateRowGroups(): PrivateBrowseSourceEntry[][] {
    return this.pairRows(this.privateSourceEntries.filter((entry: PrivateBrowseSourceEntry): boolean => entry.configured))
  }

  @Computed
  private get addPrivateRowGroups(): PrivateBrowseSourceEntry[][] {
    return this.pairRows(this.privateSourceEntries.filter((entry: PrivateBrowseSourceEntry): boolean => !entry.configured))
  }

  private pairRows<T>(items: T[]): T[][] {
    const rows: T[][] = []
    for (let index = 0; index < items.length; index += WIDE_PAIR_SIZE) {
      rows.push(items.slice(index, index + WIDE_PAIR_SIZE))
    }
    return rows
  }

  @Builder
  private RuntimeSourceCell(item: SourceRuntimeCatalogItem, row: BrowseLanguageRow, slot: number) {
    Column() {
      this.RuntimeSourceRow(this.sourceCatalog.row(this.sourceRegistry, item.sourceId),
        browseSourceKey(item.sourceId, row.shortcut),
        row.shortcut === undefined ? row.language : undefined)
    }
    .width('100%')
    .id(this.catalogListData.id(slot, browseSourceKey(item.sourceId, row.shortcut)))
    .backgroundColor(this.catalogListData.motion.movingItems() ? ThemeConstants.CARD : Color.Transparent)
    .attributeModifier(this.catalogListData.cell(browseSourceKey(item.sourceId, row.shortcut)))
  }

  @Builder
  private RuntimeSourcePair(row: BrowseLanguageRow, slot: number) {
    WidePairRow({
      twoColumns: this.usesWideSourceRows,
      topAligned: this.catalogStyle.detailed,
      firstInFront: this.catalogListData.firstInFront(row),
      singleDivider: row.sources.length > 1,
      dividerLeftMargin: ThemeConstants.SPACE_XL,
      trailingCellSurface: this.catalogListData.motion.movingItems() ? Color.Transparent : ThemeConstants.CARD,
      first: () => { this.RuntimeSourceCell(row.sources[0], row, slot) },
      second: () => {
        if (row.sources.length > 1) this.RuntimeSourceCell(row.sources[1], row, slot)
      },
    })
  }

  @Builder
  private PrivateSourceRows(configured: boolean) {
    ForEach(configured ? this.privateRowGroups : this.addPrivateRowGroups, (row: PrivateBrowseSourceEntry[], index: number) => {
      WidePairRow({
        twoColumns: this.usesWideSourceRows,
        singleDivider: row.length > 1,
        dividerLeftMargin: ThemeConstants.SPACE_XL,
        trailingCellSurface: ThemeConstants.CARD,
        first: () => { this.PrivateSourceRow(row[0]) },
        second: () => {
          if (row.length > 1) this.PrivateSourceRow(row[1])
        },
      })
      if (index + 1 < (configured ? this.privateRowGroups.length : this.addPrivateRowGroups.length)) {
        WidePairDivider({ twoColumns: this.usesWideSourceRows, leftMargin: ThemeConstants.SPACE_XL })
      }
    }, (row: PrivateBrowseSourceEntry[]) => this.pairRowKey(
      row, (entry: PrivateBrowseSourceEntry): string[] => this.privateSourceSignature(entry)))
  }

  // One key per merged row covering both members, so a change in either cell
  // rebuilds that row the way the single-column keys already do.
  private pairRowKey<T>(row: T[], signature: (item: T) => string[]): string {
    return JSON.stringify(row.map((item: T): string[] => signature(item)))
  }

  @Builder
  private ShortcutHeading(row: SourceCatalogListRow<BrowseLanguageRow>) {
    if (row.item.shortcut === 'recent') {
      SectionHeader({ title: s('browse_recent_sources_heading') })
    } else {
      Column() {
        SectionHeader({ title: s('browse_pinned_sources_heading'),
        actionLabel: this.pinnedRuntimeSources.length > 1 && this.catalogFilters.loaded ? s('library_layout_sort') : undefined,
          action: (): void => { this.pinnedOrderShown = true } })
      }
      .width('100%')
      .bindSheet($$this.pinnedOrderShown, this.PinnedOrderSheet, komaModalSheetOptions({
        detents: [SheetSize.MEDIUM, SheetSize.LARGE], showClose: false, scrollSizeMode: ScrollSizeMode.CONTINUOUS,
      }))
    }
  }

  // Only the open sheet needs all pinned icons, including its offscreen rows.
  private pinnedOrderSources(): SourceRuntimeRegistryInstalledSourceSummary[] {
    const rows: SourceRuntimeRegistryInstalledSourceSummary[] = []
    for (const item of this.pinnedRuntimeSources) {
      const source = this.sourceCatalog.row(this.sourceRegistry, item.sourceId)
      if (source !== undefined) rows.push(source)
    }
    return rows
  }

  @Builder
  private PinnedOrderSheet() {
    PinnedSourceOrderSheet({
      sources: this.pinnedOrderSources(),
      onSave: (order: string[]): Promise<void> => this.catalogFilters.reorderPinnedSources(order),
      onClose: (): void => { this.pinnedOrderShown = false },
    })
  }

  @Builder
  private LanguageCardRow(row: RepeatItem<BrowseLanguageRow> | SourceCatalogListRow<BrowseLanguageRow>, slot: number = 0) {
    Column() {
      GroupedListRowSurface({ first: row.item.first, last: row.item.last,
        movingCells: this.catalogListData.motion.movingItems() }) {
        this.RuntimeSourcePair(row.item, slot)
        if (!row.item.last) {
          WidePairDivider({ twoColumns: this.usesWideSourceRows, leftMargin: ThemeConstants.SPACE_XL })
        }
      }
    }
    .width('100%')
    .padding({ top: row.item.leadingSpace })
    .transition(TransitionEffect.OPACITY)
    .onSizeChange((_oldSize: SizeOptions, size: SizeOptions): void => {
      if (row.item.shortcut === undefined) {
        this.languageMotion.rememberHeight(row.item.language, row.item.index, Number(size.height))
      }
    })
  }

  @Builder
  private LanguageDisclosureRows(row: SourceCatalogListRow<BrowseLanguageRow>) {
    Repeat<BrowseLanguageRow>(row.item.disclosureRows ?? [])
      .each((card: RepeatItem<BrowseLanguageRow>) => { this.LanguageCardRow(card) })
      .key((card: BrowseLanguageRow): string => card.key)
  }

  @Builder
  private RuntimeSourceListItems() {
    // Let the outer List own row prefetch. A surrounding ListItemGroup can
    // repeatedly create and evict the same offscreen children.
    LazyForEach(this.catalogListData.data, (row: SourceCatalogListRow<BrowseLanguageRow>) => {
      ListItem() {
        if (row.item.sources.length === 0) {
          Column() {
            if (row.item.shortcut !== undefined) {
              this.ShortcutHeading(row)
            } else {
              SectionHeader({ title: `${sourceLanguageName(row.item.language) || s('source_catalog_language_unknown')} (${row.item.count})`,
                expanded: this.catalogFilters.languageGroupExpanded(row.item.language, this.chrome.search.query),
                onToggle: (bottom?: number): void => { this.toggleLanguageGroup(row.item.language, row.item.count, bottom) } })
              if (row.item.disclosureRows !== undefined) {
                ListDisclosureContent({ progress: this.languageMotion.progress, heightBudget: this.languageMotion.heightBudget,
                  content: () => { this.LanguageDisclosureRows(row) } })
                  .width('100%')
                  .clip(true)
              }
            }
          }
          .width('100%')
          .padding({ top: row.item.leadingSpace })
          .id(this.catalogListData.id(row.slot, row.key))
          .attributeModifier(this.catalogListData.cell(row.key))
        } else {
          this.LanguageCardRow(row, row.slot)
        }
      }
      .transition(TransitionEffect.OPACITY)
      .zIndex(this.catalogListData.priority(row.item))
    }, (row: SourceCatalogListRow<BrowseLanguageRow>): string => String(row.slot))
  }

  // The page owns the published row array so one state write updates the
  // groups, their counts and their rows together.
  private reloadInstalledSources(): void {
    this.installedSources = this.sourceCatalog.reload(this.sourceRegistry)
  }

  aboutToAppear(): void {
    // EntryAbility validates installed packages before the root page opens.
    // The initial catalog and subsequent revisions share that live registry.
    this.catalogPageMounted = true
    this.catalogStyle.reset(this.catalogFilters.listStyle)
    this.reloadInstalledSources()
    this.publishLanguageRows()
    this.displayedSourceRevision = this.sourceRuntimeState.revision
    this.loadRemoteAvailability()
  }

  aboutToDisappear(): void {
    this.availabilityEpoch += 1
    this.catalogPageMounted = false
    this.catalogListData.motion.reset()
    this.catalogStyle.reset(this.catalogFilters.listStyle)
    if (this.catalogEntryTimer >= 0) clearTimeout(this.catalogEntryTimer)
    this.catalogEntryTimer = -1
  }

  // One visibility listener for the retained tab. Registering this exact pair
  // twice left private libraries stale after returning from server settings.
  @Monitor('active', 'rootNavigation.visible')
  private onActiveChanged(): void {
    this.scheduleCatalogRow()
    if (this.active && this.rootNavigation.visible) {
      void this.loadRemoteAvailability()
      this.refreshInstalledSourceSummaries()
      if (this.catalogPending) this.publishLanguageRows()
    }
  }

  @Monitor('sourceRuntimeState.revision')
  private onSourceRevisionChanged(): void {
    // A commit that changes the installed set must reach this page even when it
    // is never covered: the source manager can be pushed on top of an already
    // active Browse tab, so `active` and `rootNavigation.visible` keep their
    // values and a monitor that waits for those to change would never run.
    // Only a hidden page defers: its rows are rebuilt when it becomes visible,
    // which is the same visible-state entry below.
    if (!this.active || !this.rootNavigation.visible) return
    this.refreshInstalledSourceSummaries()
  }

  private refreshInstalledSourceSummaries(): void {
    // Registry publishers have already committed the live mutation. Reloading
    // every WASM here repeats disk work inside the reactive UI update.
    // A retained Browse page is also hidden under the manager. Keep its current
    // rows there; consume the newest revision once it is visible again instead
    // of rebuilding all summaries inside each package's completion callback.
    if (!this.active || !this.rootNavigation.visible ||
      this.displayedSourceRevision === this.sourceRuntimeState.revision) return
    this.reloadInstalledSources()
    this.displayedSourceRevision = this.sourceRuntimeState.revision
  }

  private async loadRemoteAvailability(reportFailure: boolean = false): Promise<void> {
    const epoch = ++this.availabilityEpoch
    const store = new RemoteServerStore(this.getUIContext().getHostContext() as common.UIAbilityContext)
    const states = await Promise.all([
      store.availability('komga'), store.availability('kavita'), store.availability('opds'), store.availability('webdav'),
      store.availability('suwayomi'),
    ])
    if (epoch !== this.availabilityEpoch) return
    this.komgaAvailability = states[0]
    this.kavitaAvailability = states[1]
    this.opdsAvailability = states[2]
    this.webDavAvailability = states[3]
    this.suwayomiAvailability = states[4]
    if (reportFailure && states.includes('repair')) throw new Error('availability_load_failed')
  }

  private async refreshSources(): Promise<void> {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    const sourceRevision = this.sourceRuntimeState.revision
    if (this.displayedSourceRevision !== sourceRevision) {
      const sourceMetadataReloaded = reloadInstalledSourcePackages(context)
      this.reloadInstalledSources()
      this.displayedSourceRevision = sourceRevision
      if (!sourceMetadataReloaded) {
        throw new Error('source_metadata_reload_failed')
      }
    }
    await appSourcePackageManagerCache.prepare(context, connectLanguageState().effectiveLocale)
    await appSourcePackageManagerCache.check(context)
  }

  build() {
    Stack() {
    PullRefreshListScaffold({
      scroller: this.browseScroller,
      inertialSpring: true,
      onDidScroll: this.onRootScroll,
      onScrollIndex: (start: number): void => { this.catalogListData.firstVisible = start },
      onListAreaChange: (area: Area): void => { this.languageMotion.setViewport(area) },
      pinnedOverlayHeight: this.chrome.inlineSections ? 0 : SEARCH_TITLE_BOTTOM_HEIGHT,
      listSpace: 0,
      rowCache: BROWSE_SOURCE_ROW_CACHE,
      retainLayoutRows: this.catalogStyle.retaining,
      contentBoundarySpacing: ThemeConstants.SPACE_SM,
      bottomPadding: ThemeConstants.SPACE_XL,
      floatingTabTailPadding: ThemeConstants.FLOATING_TAB_BAR_CLEARANCE,
      onRefresh: async () => {
        if (this.rootSection === 'libraries') await this.loadRemoteAvailability(true)
        else await this.refreshSources()
      },
    }) {
      if (this.rootSection === 'libraries') {
        this.PrivateLibraryListItems()
      } else if (!this.catalogEntryComplete && this.catalogFirstRows === 0) {
        ListItem() {
          Row() {
            LoadingProgress()
              .width(ThemeConstants.LOADING_SIZE_LARGE)
              .height(ThemeConstants.LOADING_SIZE_LARGE)
              .color(ThemeConstants.BRAND_PRIMARY)
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
        }
        .onAppear((): void => { this.scheduleCatalogRow() })
      } else if (this.catalogListData.empty) {
        ListItem() {
          this.EmptySources()
        }
      } else {
        this.RuntimeSourceListItems()
      }
    }
    }
    .width('100%').height('100%')
    .bindSheet($$this.filtersShown, this.CatalogFilters, komaSheetOptions({
      detents: [SheetSize.MEDIUM, SheetSize.LARGE], showClose: false, enableFloatingDragBar: true,
      scrollSizeMode: ScrollSizeMode.CONTINUOUS,
      onDisappear: (): void => { this.filtersShown = false },
    }))
  }
}

export function createBrowseViewModel(registry: SourceRuntimeRegistry = new SourceRuntimeRegistry()): BrowseViewModel {
  return new BrowseViewModel(registry)
}
