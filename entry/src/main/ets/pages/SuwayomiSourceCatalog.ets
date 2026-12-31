import { SEARCH_TITLE_BOTTOM_HEIGHT } from '../components/SearchTitleField'
import { packageBatchToast, SourcePackageBatchSheet } from '../components/SourcePackageBatchSheet'
import { SourcePackageInfoSection } from '../components/SourcePackageInfoSection'
import { KomaSelectionToolbar, KomaSelectionToolbarAction, SELECTION_TOOLBAR_CLEARANCE } from '../components/ui/KomaSelectionToolbar'
import { SourcePackageBatchFailure, SourcePackageBatchResult, SourcePackageBatchState } from '../state/SourcePackageBatchState'
import { applyServerPackages, pendingServerPackages, ServerPackageNames, serverRepositoryLabel,
  verifyServerPackages } from '../model/SuwayomiExtensions'
import { confirmServerPackage, serverPackageNames } from '../components/SuwayomiExtensionAction'
import { playLongPressHaptic } from '../utils/LongPressHaptic'
import { OrderedSource, PinnedSourceOrderSheet } from '../components/PinnedSourceOrderSheet'
import { common } from '@kit.AbilityKit'
import { KomaManagedSheet, KomaSheetPresentation, createKomaSheetPresentation } from '../components/KomaManagedSheet'
import { KomaModalScaffold } from '../components/KomaModalScaffold'
import { PrivateLibraryState, PrivateLibraryStatus } from '../components/PrivateLibraryState'
import { SourceCatalogFiltersContent, sourceCatalogRatingLabel } from '../components/SourceCatalogFiltersContent'
import { SOURCE_MANAGER_SECTIONS_HEIGHT } from '../components/SourceCatalogSections'
import { SourceManagerCard, SourceManagerCardParams, SourceManagerList, SourceManagerRow,
  appendCatalogSection, managerSourceKeys } from '../components/SourceManagerList'
import { retainExtensionIcon, retainServerIcon, serverSourceIcon, SuwayomiSourceRow, suwayomiLanguage } from '../components/SuwayomiSourceRow'
import { ConciseListRow } from '../components/ui/ConciseListRow'
import { GroupedListSection, ListDivider } from '../components/ui/GroupedListSection'
import { KomaEmptyState } from '../components/ui/KomaEmptyState'
import { ListDisclosureMotion } from '../components/ui/ListDisclosureContent'
import { WIDE_PAIR_SIZE, usesWideTwoColumnLayout } from '../components/ui/WideTwoColumn'
import { AppStrings } from '../i18n/AppStrings'
import { groupSourcesByLanguage, sourceCatalogLanguage, sourceMatchesCatalogFilters,
  sourceMatchesCatalogSearch, SourceCatalogRating, SourceLanguageGroup } from '../model/SourceCatalogPresentation'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { SuwayomiClient } from '../remote/SuwayomiClient'
import { SuwayomiExtension, SuwayomiExtensionAction, SuwayomiSource, suwayomiUpdateAvailable } from '../remote/SuwayomiModels'
import { connectLayoutSafeArea, LayoutSafeAreaState } from '../state/LayoutSafeAreaState'
import { serverFilters, SourceCatalogFilterState } from '../state/SourceCatalogFilterState'
import { LibraryGridFrame } from '../state/LibraryGridMotion'
import { restoreCatalogCell, SourceCatalogRows, SourceCatalogStyle } from '../state/SourceCatalogMotion'
import { SuwayomiRoute, SuwayomiVisibility } from '../state/SuwayomiNavigation'
import { komaAlertOptions, komaToastOptions } from '../theme/KomaPopupOptions'
import { ThemeConstants } from '../theme/ThemeConstants'

function s(key: string): string { return AppStrings.get(key) }

// A mounted pair may keep its original card argument when the section
// and both IDs stay put. Refresh the observable entry behind that ID so
// its version, icon and action all advance together without remounting.
@ObservedV2
class ServerCard implements SourceManagerCard {
  readonly id: string
  @Trace source?: SuwayomiSource = undefined
  @Trace extension?: SuwayomiExtension = undefined

  constructor(id: string) { this.id = id }

  get remote(): SuwayomiSource | SuwayomiExtension { return this.extension ?? this.source! }
}

// Only a completed catalog read can classify an unmet target. When the
// read itself fails, keep the pending operation and offer verification only.
function packageFailureKey(action: SuwayomiExtensionAction): string {
  if (action === 'install') return 'suwayomi_install_incomplete'
  if (action === 'update') return 'suwayomi_update_incomplete'
  return 'suwayomi_uninstall_incomplete'
}

function serverLanguage(lang: string): string {
  return sourceCatalogLanguage(lang === 'multi' ? 'all' : lang)
}

function ratingOf(value: string): SourceCatalogRating {
  if (value === 'SAFE') return 'safe'
  if (value === 'NSFW') return 'adult'
  // Reuse the intermediate selection slot with the server's exact label.
  if (value === 'MIXED') return 'suggestive'
  return 'unknown'
}

function ratingText(rating: SourceCatalogRating): string {
  return rating === 'suggestive' ? s('suwayomi_rating_mixed') : sourceCatalogRatingLabel(rating)
}

// Share presentation with the native manager, not its local package registry.
// A server package may have the same ID as a phone package.
@ComponentV2
export struct SuwayomiSourceCatalog {
  @Require @Param client: SuwayomiClient
  @Require @Param route: SuwayomiVisibility
  @Param extensions: boolean = false
  @Event onNavigate: (target: SuwayomiRoute) => void = () => {}
  @Local private status: PrivateLibraryStatus = new PrivateLibraryStatus('Suwayomi')
  @Local private loading: boolean = true
  // Only a package operation or its verification blocks the action buttons.
  // A foreground read keeps the last verified rows usable while it runs.
  @Local private busy: boolean = false
  private reading?: Promise<void>
  private readMode: 'query' | 'queued' | 'refresh' = 'query'
  @Local private pending: string = ''
  @Local private awaiting: Set<string> = new Set<string>()
  @Local private cards: ServerCard[] = []
  @Local private filters: SourceCatalogFilterState = new SourceCatalogFilterState()
  @Local private filterSheet: KomaSheetPresentation = createKomaSheetPresentation()
  @Local private infoSheet: KomaSheetPresentation = createKomaSheetPresentation()
  @Local private pinSheet: KomaSheetPresentation = createKomaSheetPresentation()
  @Local private info?: SuwayomiExtension
  @Local private infoError: boolean = false
  @Local private batch: SourcePackageBatchState = new SourcePackageBatchState()
  @Local private batchSheet: KomaSheetPresentation = createKomaSheetPresentation()
  private failedPackages: SuwayomiExtension[] = []
  private failedNames?: ServerPackageNames
  private retryBatch: boolean = false
  private reloadAfterReturn: boolean = false
  private infoTicket: number = 0
  private afterHide?: () => void
  private searchAnchorKey: string = ''
  private searchAnchorId: string = ''
  private searchAnchorY: number = 0
  private anchorCaptured: boolean = false
  private anchorTicket: number = 0
  private searchActive: boolean = false
  @Local private disclosure: ListDisclosureMotion = new ListDisclosureMotion()
  @Local private layout: LayoutSafeAreaState = connectLayoutSafeArea()
  @Local private visitedAvailable: boolean = false
  private readonly styleState = new SourceCatalogStyle()
  private readonly installed = new SourceCatalogRows<SourceManagerRow>(() => this.route.catalog.scroller, managerSourceKeys)
  private readonly offers = new SourceCatalogRows<SourceManagerRow>(() => this.route.catalog.availableScroller, managerSourceKeys)
  private epoch: number = 0
  private live: boolean = false

  @Computed private get available(): boolean { return this.extensions && this.route.catalog.tabs?.selected === 1 }
  @Computed private get wide(): boolean { return usesWideTwoColumnLayout(this.layout.windowWidthVp) }

  aboutToAppear(): void {
    this.live = true
    this.visitedAvailable = this.available
    const scope = this.client.serverId
    this.filters = serverFilters(scope)
    this.styleState.reset(this.filters.listStyle)
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    void this.filters.prepare(context).catch((): void => { if (this.live) this.toast('source_catalog_filter_save_failed') })
    if (this.extensions) {
      const check = pendingServerPackages(this.client)
      if (check) this.awaiting = new Set(check.offers.map((row: SuwayomiExtension): string => row.pkgName))
      const rows = check?.catalog ?? this.client.knownExtensions ?? check?.offers
      if (rows) this.setExtensions(rows)
    }
    if (!this.extensions && this.client.knownSources) this.setSources(this.client.knownSources)
    this.publishCount()
    this.installed.replace(this.installedRows)
    this.offers.replace(this.offerRows)
    void this.load()
  }

  aboutToDisappear(): void {
    this.live = false
    this.afterHide = undefined
    this.infoTicket++
    this.epoch++
    this.reading = undefined
    this.disclosure.finish()
    this.styleState.reset(this.filters.listStyle)
    this.installed.motion.reset()
    this.offers.motion.reset()
  }

  @Monitor('route.visits')
  private returned(): void {
    if (!this.live || !this.route.shown || this.route.visits < 2) return
    if (this.busy || this.reading) this.reloadAfterReturn = true
    else void this.load()
  }

  @Computed
  private get selectableIds(): string[] {
    if (!this.extensions) return []
    return this.filtered(this.available).filter((row: ServerCard): boolean => !this.awaiting.has(row.id))
      .map((row: ServerCard): string => row.id)
  }

  @Monitor('selectableIds', 'route.catalog.selecting', 'route.catalog.selectedSourceIds')
  private keepSelection(): void { this.route.catalog.keepVisibleSelection(this.selectableIds) }

  @Monitor('route.catalog.requestId')
  private managerAction(): void {
    if (!this.live || !this.route.shown || !this.extensions) return
    const chrome = this.route.catalog
    if (chrome.action === 'select' && !this.busy) chrome.enterSourceSelection()
    else if (chrome.action === 'selectAll' && !this.busy) chrome.toggleSelection(this.selectableIds)
    else if (chrome.action === 'batchResult') this.presentBatchResult()
  }

  @Monitor('route.actionId')
  private action(): void {
    if (this.route.action === 'filters') {
      this.afterKeyboard((): void => { this.filterSheet.open() })
    }
  }

  @Monitor('available')
  private switched(): void {
    this.disclosure.finish()
    this.anchorTicket++
    this.anchorCaptured = false
    this.searchActive = false
    this.route.catalog.exitSourceSelection()
    if (this.available) this.visitedAvailable = true
  }

  @Monitor('route.catalog.search.queryChangeSeq', 'route.catalog.search.querySubmitSeq', 'route.catalog.searchExpanded')
  private rewind(): void {
    if (!this.live) return
    const chrome = this.route.catalog
    const available = this.available
    const list = available ? this.offers : this.installed
    const scroller = available ? chrome.availableScroller : chrome.scroller
    const ticket = ++this.anchorTicket
    if (chrome.searchExpanded && !this.anchorCaptured) {
      const index = Math.max(0, list.firstVisible)
      const item = index >= 1 && index <= list.data.totalCount() ? list.data.getData(index - 1).item : undefined
      this.searchAnchorKey = item?.key ?? ''
      this.searchAnchorId = item?.cards[0]?.id ?? ''
      this.searchAnchorY = 0
      try {
        const rect = scroller.getItemRect(item ? index : 0)
        if (rect.height > 0) this.searchAnchorY = rect.y
      } catch (_error) {
        // A just-mounted list can only restore the item, not its offset.
      }
      this.anchorCaptured = true
    }
    if (chrome.searchExpanded && chrome.search.query.trim()) {
      this.searchActive = true
      scroller.scrollEdge(Edge.Top)
      return
    }
    if (!chrome.searchExpanded) this.anchorCaptured = false
    if (!this.searchActive) return
    this.searchActive = false
    this.anchorCaptured = false
    // Finish the results animation before seeking. A pending reorder would
    // otherwise first seek inside a one-row result and replace it afterwards.
    const rows = this.rows(available)
    list.replace(rows)
    let index = rows.findIndex((row: SourceManagerRow): boolean => row.key === this.searchAnchorKey)
    if (index < 0 && this.searchAnchorId) {
      index = rows.findIndex((row: SourceManagerRow): boolean => row.cards.some(
        (card: SourceManagerCard): boolean => card.id === this.searchAnchorId))
    }
    restoreCatalogCell(this.getUIContext(), scroller, index + 1, index < 0 && this.searchAnchorKey ? 0 : this.searchAnchorY,
      (): boolean => this.live && this.route.shown && available === this.available && ticket === this.anchorTicket)
  }

  @Monitor('filters.listStyle')
  private style(): void {
    this.disclosure.invalidateRowHeights()
    this.styleState.set(this.getUIContext(), this.filters.listStyle, (): boolean => this.route.shown)
  }

  private currentCards(): Map<string, ServerCard> {
    const previous = new Map<string, ServerCard>()
    for (const card of this.cards) previous.set(card.id, card)
    return previous
  }

  private setExtensions(rows: SuwayomiExtension[]): void {
    const previous = this.currentCards()
    this.cards = rows.map((entry: SuwayomiExtension): ServerCard => {
      const card = previous.get(entry.pkgName) ?? new ServerCard(entry.pkgName)
      retainExtensionIcon(card.extension, entry)
      card.extension = entry
      return card
    })
    this.loading = false
  }

  private setSources(rows: SuwayomiSource[]): void {
    const previous = this.currentCards()
    this.cards = rows.map((entry: SuwayomiSource): ServerCard => {
      const card = previous.get(entry.id) ?? new ServerCard(entry.id)
      retainServerIcon(card.source, entry)
      card.source = entry
      return card
    })
    this.loading = false
  }

  private async load(refresh: boolean = false): Promise<void> {
    if (this.busy || !this.live) return
    if (this.reading) {
      // A pull requests fresh offers from the repositories. An ordinary
      // foreground query cannot satisfy it, but two pulls can share a fetch.
      if (refresh && this.readMode === 'query') this.readMode = 'queued'
      return this.reading
    }
    this.reloadAfterReturn = false
    if (this.extensions && pendingServerPackages(this.client)) {
      await this.checkResult(false)
      return
    }
    const ticket = ++this.epoch
    this.readMode = !this.extensions || refresh || this.client.extensionRefreshDue ? 'refresh' : 'query'
    this.reading = this.readCatalog(refresh, ticket)
    try {
      await this.reading
    } finally {
      if (ticket === this.epoch) {
        this.loading = false
        this.reading = undefined
        if (!this.busy && this.live && this.route.shown && this.reloadAfterReturn) void this.load()
      }
    }
  }

  private async readCatalog(refresh: boolean, ticket: number): Promise<void> {
    try {
      if (this.extensions) {
        const rows = await this.client.extensions(refresh)
        if (ticket === this.epoch) this.setExtensions(rows)
      } else {
        const rows = await this.client.sources()
        if (ticket === this.epoch) this.setSources(rows)
      }
      if (ticket === this.epoch) this.status.failure = undefined
    } catch (error) {
      if (ticket === this.epoch) {
        this.status.fail('common_load_failed', () => this.load(refresh), error as Error)
        if (this.cards.length > 0) this.toast('common_load_failed')
      }
    }
    // Keep a pull accepted during the query inside the same promise, so a
    // subsequent confirmation waits for both reads before checking the offer.
    if (this.readMode === 'queued' && ticket === this.epoch && this.live && this.route.shown) {
      this.readMode = 'refresh'
      this.reloadAfterReturn = false
      await this.readCatalog(true, ticket)
    }
  }

  private toast(key: string): void {
    this.showToast(s(key))
  }

  private showToast(message: string): void {
    try { this.getUIContext().getPromptAction().showToast(komaToastOptions({ message })) } catch (_error) {}
  }

  private presentBatchResult(): void {
    if (!this.batch.result) return
    const message = packageBatchToast(this.batch.result, true)
    if (message) this.showToast(message)
    else this.batchSheet.open()
  }

  private query(available: boolean): string {
    return this.available === available ? this.route.catalog.search.query.trim() : ''
  }

  @Computed private get languages(): string[] {
    return Array.from(new Set(this.cards.map((card: ServerCard): string => serverLanguage(card.remote.lang)))).sort()
  }

  @Computed private get hasAdult(): boolean {
    return this.cards.some((card: ServerCard): boolean => card.remote.contentWarning === 'NSFW')
  }

  @Computed
  private get ratingChoices(): SourceCatalogRating[] {
    const choices: SourceCatalogRating[] = ['all', 'safe']
    if (this.cards.some((row: ServerCard): boolean => row.remote.contentWarning === 'MIXED') ||
      this.filters.rating === 'suggestive') choices.push('suggestive')
    if (this.hasAdult && this.filters.showAdult) choices.push('adult')
    if (this.cards.some((row: ServerCard): boolean => ratingOf(row.remote.contentWarning) === 'unknown') ||
      this.filters.rating === 'unknown') choices.push('unknown')
    return choices
  }

  private canUpdate(row: ServerCard): boolean {
    return row.extension !== undefined && suwayomiUpdateAvailable(row.extension) && !this.awaiting.has(row.id)
  }

  @Computed
  private get updateCount(): number {
    return this.extensions ? this.filtered(false, '').filter((row: ServerCard): boolean =>
      this.canUpdate(row)).length : 0
  }

  @Monitor('updateCount')
  private publishCount(): void {
    const tabs = this.route.catalog.tabs
    if (this.extensions && tabs && tabs.counts[0] !== this.updateCount) tabs.counts = [this.updateCount, 0]
  }

  private filtered(available: boolean, term: string = this.query(available)): ServerCard[] {
    const filters = this.filters.filtersForCatalog(this.hasAdult)
    return this.cards.filter((card: ServerCard): boolean => {
      if (card.extension && (card.extension.isInstalled === available || (available && card.extension.isObsolete))) return false
      const row = card.remote
      const language = serverLanguage(row.lang)
      if (!sourceMatchesCatalogFilters(language, row.contentWarning === 'NSFW', ratingOf(row.contentWarning), filters)) return false
      return !term || sourceMatchesCatalogSearch(term, row.lang === 'localsourcelang' ? s('library_source_local') :
        row.name, row.name, undefined, card.id) ||
        (row.lang + ' ' + suwayomiLanguage(language)).toLowerCase().includes(term.toLowerCase())
    }).sort((a: ServerCard, b: ServerCard): number => a.remote.name.localeCompare(b.remote.name))
  }

  private rows(available: boolean): SourceManagerRow[] {
    const rows: SourceManagerRow[] = []
    const cards = this.filtered(available)
    const search = this.query(available)
    if (!this.extensions && !search) {
      const byId = new Map<string, ServerCard>()
      cards.forEach((card: ServerCard): void => { byId.set(card.id, card) })
      const shortcuts = (ids: string[]): ServerCard[] => ids.filter((id: string): boolean => byId.has(id))
        .map((id: string): ServerCard => byId.get(id)!)
      appendCatalogSection(rows, 'recent', shortcuts(this.filters.recentSourceIds),
        s('browse_recent_sources_heading'), this.disclosure, undefined)
      appendCatalogSection(rows, 'pinned', shortcuts(this.filters.pinnedSourceIds),
        s('browse_pinned_sources_heading'), this.disclosure, undefined)
    }
    if (this.extensions && !available) {
      appendCatalogSection(rows, 'updates', cards.filter((card: ServerCard): boolean => this.canUpdate(card)),
        s('source_pkg_update_available'), this.disclosure, undefined, undefined, true)
    }
    const grouped = cards.filter((card: ServerCard): boolean => this.extensions ?
      !this.canUpdate(card) || available : !!search || !this.filters.pinnedSourceIds.includes(card.id))
    groupSourcesByLanguage(grouped, (card: ServerCard): string => serverLanguage(card.remote.lang))
      .forEach((group: SourceLanguageGroup<ServerCard>): void => {
        appendCatalogSection(rows, (available ? 'available:' : 'installed:') + group.language, group.items,
          suwayomiLanguage(group.language), this.disclosure,
          this.filters.languageGroupExpanded(group.language, search, available), group.language)
      })
    // Keep the displayed language count inclusive, but a read-only
    // package cannot take part in either half of a group toggle.
    if (this.awaiting.size) {
      for (const row of rows) {
        if (!row.sourceIds) continue
        const selectable = row.sourceIds.filter((id: string): boolean => !this.awaiting.has(id))
        row.sourceIds = selectable.length ? selectable : undefined
      }
    }
    return rows
  }

  @Computed private get installedRows(): SourceManagerRow[] { return this.rows(false) }
  @Computed private get offerRows(): SourceManagerRow[] { return this.visitedAvailable ? this.rows(true) : [] }

  private publish(list: SourceCatalogRows<SourceManagerRow>, rows: SourceManagerRow[], visible: boolean): void {
    if (!this.live) return
    if (!list.empty && visible && this.route.shown && this.disclosure.section === undefined &&
      this.disclosure.iconHandoffSection === undefined) list.publish(this.getUIContext(), rows)
    else list.replace(rows)
  }

  @Monitor('installedRows')
  private publishInstalled(): void { this.publish(this.installed, this.installedRows, !this.available) }
  @Monitor('offerRows')
  private publishOffers(): void { this.publish(this.offers, this.offerRows, this.available) }

  private toggle(section: string, language: string, count: number, bottom?: number): void {
    const expanded = this.filters.languageGroupExpanded(language, this.query(this.available), this.available)
    if (expanded === undefined) return
    this.disclosure.run(this.getUIContext(), section, expanded, Math.ceil(count / WIDE_PAIR_SIZE),
      bottom, this.wide ? 1 : WIDE_PAIR_SIZE)
    void this.filters.toggleLanguageGroup(language, this.available).catch((): void => { this.toast('source_catalog_filter_save_failed') })
  }

  private openSource(item: SuwayomiSource): void {
    if (!this.filters.canOpenCatalog(item.contentWarning)) return
    void this.filters.recordSourceUse(item.id).catch((): void => {})
    this.onNavigate({ screen: 'source', source: item, title: item.name, expectedServerId: this.client.serverId })
  }

  private manage(): void {
    this.onNavigate({ screen: this.extensions ? 'stores' : 'extensions',
      title: s(this.extensions ? 'suwayomi_stores' : 'suwayomi_extensions'), expectedServerId: this.client.serverId })
  }

  @Computed
  private get pinned(): OrderedSource[] {
    if (this.extensions || this.query(false)) return []
    const byId = new Map<string, ServerCard>()
    for (const card of this.filtered(false)) byId.set(card.id, card)
    const rows: OrderedSource[] = []
    for (const id of this.filters.pinnedSourceIds) {
      const item = byId.get(id)
      if (item) rows.push({ sourceId: id, displayName: item.remote.lang === 'localsourcelang' ?
        s('library_source_local') : item.remote.name })
    }
    return rows
  }

  // The system positions a dialog using the current keyboard inset. A
  // synchronous show after clearFocus creates a second, visible movement.
  // Wait for this window to finish shrinking the inset, not a fixed delay.
  private afterKeyboard(open: (restore: () => void) => void): void {
    if (!this.live || !this.route.shown || this.afterHide) return
    const ui = this.getUIContext()
    const chrome = this.route.catalog
    const field = chrome.search.searchFieldId
    if (this.layout.keyboardHeight <= 0) {
      open(() => {})
      return
    }
    const section = this.available
    const query = chrome.search.queryChangeSeq
    const current = (): boolean => this.live && this.route.shown && section === this.available &&
      chrome.search.queryChangeSeq === query
    this.afterHide = (): void => {
      if (!current()) return
      open((): void => {
        if (!field || !chrome.searchExpanded) return
        ui.postFrameCallback(new LibraryGridFrame((): void => {
          if (current() && chrome.searchExpanded) ui.getFocusController().requestFocus(field)
        }))
      })
    }
    ui.getFocusController().clearFocus()
  }

  @Monitor('layout.keyboardHeight', 'route.shown')
  private onKeyboardChanged(): void {
    if (!this.route.shown) this.afterHide = undefined
    if (!this.afterHide || this.layout.keyboardHeight > 0) return
    this.getUIContext().postFrameCallback(new LibraryGridFrame((): void => {
      const open = this.afterHide
      this.afterHide = undefined
      if (this.layout.keyboardHeight <= 0) open?.()
    }))
  }

  private showInfo(entry: SuwayomiExtension): void {
    this.afterKeyboard((): void => {
      this.info = entry
      this.infoSheet.open()
      void this.loadInfo(entry)
    })
  }

  private async loadInfo(entry: SuwayomiExtension): Promise<void> {
    const ticket = ++this.infoTicket
    this.infoError = false
    try {
      const current = await this.client.extension(entry.pkgName)
      if (ticket === this.infoTicket && this.info?.pkgName === current.pkgName) {
        retainExtensionIcon(entry, current)
        this.info = current
      }
    } catch (_error) {
      if (ticket === this.infoTicket) this.infoError = true
    }
  }

  private eligible(action: SuwayomiExtensionAction, all: boolean = false): SuwayomiExtension[] {
    const targets: SuwayomiExtension[] = []
    for (const row of this.filtered(this.available)) {
      if (!row.extension || this.awaiting.has(row.id) || (!all && !this.route.catalog.selectedSourceIds.has(row.id))) continue
      if (action === 'uninstall' ? row.extension.isInstalled : this.extensionAction(row.extension) === action) {
        targets.push(row.extension)
      }
    }
    return targets
  }

  private packageNames(rows: SuwayomiExtension[]): ServerPackageNames {
    const catalog = pendingServerPackages(this.client)?.catalog ?? this.client.knownExtensions ??
      this.cards.map((row: ServerCard): SuwayomiExtension => row.extension!)
    return serverPackageNames(catalog, rows)
  }

  private confirmBatch(action: SuwayomiExtensionAction, rows: SuwayomiExtension[], retryNames?: ServerPackageNames,
    toolbarId?: string): void {
    if (this.busy || !this.live || !rows.length) return
    if (this.showOutstanding()) return
    // A long press can leave focus at the root. Without a return target,
    // cancel may reopen Search and push the toolbar up by a keyboard height.
    // An active keyboard still follows afterKeyboard's search restoration.
    if (toolbarId && this.route.catalog.searchExpanded && this.layout.keyboardHeight <= 0) {
      try {
        this.getUIContext().getFocusController().requestFocus(toolbarId)
      } catch (_error) {
        DiagnosticLogger.warn('suwayomi', 'extension_toolbar_focus', 'target unavailable')
      }
    }
    const title = AppStrings.format('source_pkg_batch_action_count', this.extensionLabel(action), rows.length)
    const names = retryNames ?? this.packageNames(rows)
    const scope = rows.map((item: SuwayomiExtension): string =>
      names.scope(item, serverRepositoryLabel(item.extensionStore, item.storeIndexUrl).title))
    const message = (action === 'update' ? AppStrings.format('suwayomi_batch_confirm', rows.length) :
      s(action === 'uninstall' ? 'suwayomi_uninstall_confirm' : 'suwayomi_install_confirm')) + '\n\n' + scope.join('\n')
    this.afterKeyboard((restore: () => void): void => {
      this.getUIContext().showAlertDialog(komaAlertOptions({ title, message, autoCancel: true, cancel: restore,
        primaryButton: { value: s('common_cancel'), action: restore },
        secondaryButton: { value: this.extensionLabel(action),
          fontColor: action === 'uninstall' ? ThemeConstants.DANGER : ThemeConstants.BRAND_PRIMARY,
          action: (): void => { void this.apply(rows, action, true, names) } } }))
    })
  }

  private batchAction(action: SuwayomiExtensionAction, icon: Resource): KomaSelectionToolbarAction {
    const targets = this.eligible(action)
    const label = this.extensionLabel(action)
    const id = 'server-extension-' + action
    return { id, icon, label,
      accessibilityText: AppStrings.format('source_pkg_batch_action_count', label, targets.length),
      enabled: !this.busy && targets.length > 0, onClick: (): void => { this.confirmBatch(action, targets, undefined, id) } }
  }

  @Computed private get actions(): KomaSelectionToolbarAction[] {
    if (!this.route.catalog.selecting) return []
    if (this.available) return [this.batchAction('install', $r('sys.symbol.arrow_down_to_line'))]
    return [this.batchAction('update', $r('sys.symbol.arrow_clockwise')),
      this.batchAction('uninstall', $r('sys.symbol.trash'))]
  }

  private previousAction(): SuwayomiExtensionAction {
    const state = this.batch.result?.action
    return state === 'install' ? 'install' : state === 'delete' ? 'uninstall' : 'update'
  }

  @Computed private get progress(): string {
    if (!this.batch.action) return ''
    const label = this.extensionLabel(this.batch.action === 'install' ? 'install' :
      this.batch.action === 'delete' ? 'uninstall' : 'update')
    return AppStrings.format('source_pkg_batch_progress', label, this.batch.completed, this.batch.total)
  }

  private showOutstanding(): boolean {
    if (!pendingServerPackages(this.client)) return false
    if (this.batch.result?.awaitingCheck) this.batchSheet.open()
    else void this.checkResult(true)
    return true
  }

  private async checkResult(present: boolean): Promise<void> {
    const check = pendingServerPackages(this.client)
    if (check) await this.apply(check.offers, check.action, true, check.names ?? this.packageNames(check.offers), true, present)
    else await this.load()
  }

  private async apply(rows: SuwayomiExtension[], action: SuwayomiExtensionAction, batch: boolean, names: ServerPackageNames,
    verifyOnly: boolean = false, present: boolean = true): Promise<void> {
    if (this.busy || !this.live || (!verifyOnly && (!this.route.shown || this.showOutstanding()))) return
    this.busy = true
    try {
      // Confirmation can arrive while the app is resuming. Reserve the
      // write now, then let the older read finish before the package-specific
      // preflight. Its response must never replace the mutation receipt.
      if (this.reading) {
        await this.reading
        if (!this.live || (!verifyOnly && !this.route.shown)) return
      }
      if (!verifyOnly) {
        this.failedPackages = []
        this.failedNames = undefined
        this.batch.result = undefined
        this.route.hasBatchResult = false
      }
      if (batch && !verifyOnly) {
        this.route.catalog.exitSourceSelection()
        this.batch.action = action === 'uninstall' ? 'delete' : action
        this.batch.completed = 0
        this.batch.total = rows.length
      }
      const result = verifyOnly ? await verifyServerPackages(this.client) :
        await applyServerPackages(this.client, rows, action, (): boolean => this.live && this.route.shown,
        (id: string, done: number): void => {
          this.pending = id
          if (batch) this.batch.completed = done
        }, names)
      if (!this.live) return
      this.awaiting = new Set<string>()
      this.setExtensions(result.packages)
      this.status.failure = undefined
      const receipt: SourcePackageBatchResult = { action: action === 'uninstall' ? 'delete' : action, skipped: result.skipped,
        singleName: rows.length === 1 ? names.full(rows[0]) : undefined,
        succeeded: rows.length - result.failed.length - result.skipped, refreshFailed: false,
        failures: result.failed.map((item: SuwayomiExtension): SourcePackageBatchFailure => {
          return { id: item.pkgName, name: names.full(item), wrapName: names.full(item) !== item.name,
            reason: s(packageFailureKey(action)) }
        }) }
      if (!batch) {
        // The only hit can disappear from an active search after install.
        // Use the manager's normal receipt without closing search or moving
        // tabs. A skipped item or an unverified write is not a new success.
        if (!present || !this.route.shown) return
        if (result.failed.length) this.showToast(names.failure(s(packageFailureKey(action)), result.failed))
        else if (receipt.succeeded > 0) this.showToast(packageBatchToast(receipt, true))
        return
      }
      this.failedPackages = result.failed
      this.failedNames = result.failed.length ? names : undefined
      this.batch.result = receipt
      this.route.hasBatchResult = true
      if (present && this.route.shown) this.presentBatchResult()
    } catch (error) {
      if (!this.live) return
      this.loading = false
      const check = pendingServerPackages(this.client)
      if (check) {
        const pendingNames = check.names ?? names
        this.status.fail('suwayomi_pending_packages', () => this.checkResult(true), error as Error)
        this.awaiting = new Set(check.offers.map((row: SuwayomiExtension): string => row.pkgName))
        this.failedPackages = []
        this.batch.result = { action: check.action === 'uninstall' ? 'delete' : check.action,
          singleName: check.offers.length === 1 ? pendingNames.full(check.offers[0]) : undefined,
          skipped: 0, succeeded: 0, failures: [], refreshFailed: false,
          awaitingCheck: check.offers.map((item: SuwayomiExtension): SourcePackageBatchFailure => {
            return { id: item.pkgName, name: pendingNames.full(item), wrapName: pendingNames.full(item) !== item.name,
              reason: s('suwayomi_await_package') }
          }) }
        this.route.hasBatchResult = true
        if (present && this.route.shown) this.presentBatchResult()
        else this.toast('suwayomi_pending_packages')
      } else if (this.route.shown && present) {
        this.showToast(names.failure(s(packageFailureKey(action)), rows))
      }
    } finally {
      this.pending = ''
      this.busy = false
      if (batch) this.batch.action = undefined
      if (this.live && this.route.shown && this.reloadAfterReturn) void this.load()
    }
  }

  private extensionAction(item: SuwayomiExtension): SuwayomiExtensionAction {
    return !item.isInstalled ? 'install' : (suwayomiUpdateAvailable(item) ? 'update' : 'uninstall')
  }

  private extensionLabel(action: SuwayomiExtensionAction): string {
    return s(action === 'install' ? 'source_pkg_install' :
      (action === 'update' ? 'source_pkg_action_update' : 'suwayomi_uninstall'))
  }

  private changeExtension(item: SuwayomiExtension, action: SuwayomiExtensionAction): void {
    if (this.showOutstanding()) return
    const names = this.packageNames([item])
    this.afterKeyboard((restore: () => void): void => {
      confirmServerPackage(this.getUIContext(), item, names, action, this.extensionLabel(action), restore,
        (): void => { void this.apply([item], action, false, names) })
    })
  }

  @Builder
  private Card(row: ServerCard, slot: number, available: boolean) {
    Column() {
      if (row.extension) {
        SuwayomiSourceRow({ server: this.client.serverId, icon: row.remote.iconUrl, artwork: serverSourceIcon(row.remote),
          title: row.remote.name,
          subtitle: 'v' + row.extension.versionName + ' · ' + suwayomiLanguage(serverLanguage(row.remote.lang)),
          adult: row.remote.contentWarning === 'NSFW', detailed: this.styleState.detailed,
          description: row.extension.isObsolete ? s('suwayomi_obsolete') : '',
          selectionChecked: this.route.catalog.selecting && !this.awaiting.has(row.id) ?
            this.route.catalog.selectedSourceIds.has(row.id) : undefined,
          button: this.awaiting.has(row.id) ? s('suwayomi_verify_packages') : !row.extension.isInstalled || this.canUpdate(row) ?
            (row.id === this.pending ? s(row.extension.isInstalled ? 'source_pkg_action_updating' : 'source_pkg_installing') :
              this.extensionLabel(this.extensionAction(row.extension))) : '',
          busy: this.busy, pending: row.id === this.pending,
          action: (): void => {
            if (this.awaiting.has(row.id)) void this.checkResult(true)
            else this.changeExtension(row.extension!, this.extensionAction(row.extension!))
          },
          open: (): void => {
            if (this.route.catalog.selecting && !this.awaiting.has(row.id)) this.route.catalog.toggleSelection([row.id])
            else this.showInfo(row.extension!)
          } })
      } else if (row.source) {
        SuwayomiSourceRow({ server: this.client.serverId, icon: row.remote.iconUrl, artwork: serverSourceIcon(row.remote),
          title: row.remote.lang === 'localsourcelang' ? s('library_source_local') : row.remote.name,
          subtitle: suwayomiLanguage(serverLanguage(row.remote.lang)), adult: row.remote.contentWarning === 'NSFW',
          pinned: this.filters.pinnedSourceIds.includes(row.id), detailed: this.styleState.detailed,
          pin: (): void => {
            void this.filters.setSourcePinned(row.id, !this.filters.pinnedSourceIds.includes(row.id))
              .catch((): void => { this.toast('browse_source_pin_save_failed') })
          }, open: (): void => { this.openSource(row.source!) } })
      }
    }
    .width('100%')
    .id((available ? this.offers : this.installed).id(slot, row.id))
    // SourceManagerList opens the row clip while cells move across groups.
    // Carry the same card surface as the native manager with the moving cell.
    .backgroundColor((available ? this.offers : this.installed).motion.movingItems() ? ThemeConstants.CARD : Color.Transparent)
    .attributeModifier((available ? this.offers : this.installed).cell(row.id))
    .gesture(LongPressGesture({ repeat: false }).onAction((): void => {
      if (!this.extensions || this.busy || this.route.catalog.selecting || this.awaiting.has(row.id)) return
      this.route.catalog.enterSourceSelection(row.id)
      playLongPressHaptic()
    }))
  }

  @Builder
  private Empty(available: boolean) {
    ListItem() {
      if (this.status.failure && this.awaiting.size) {
        PrivateLibraryState({ inline: true, icon: $r('sys.symbol.arrow_clockwise'),
          title: s('suwayomi_pending_packages'), message: this.status.failure.message,
          emptyActionLabel: s('suwayomi_verify_packages'), onEmptyAction: (): void => { void this.status.retry() } })
      } else if (this.loading || this.status.failure) {
        PrivateLibraryState({ inline: true, loading: this.loading, failure: this.status.failure,
          icon: $r('sys.symbol.arrow_clockwise'), onRetry: (): void => { void this.status.retry() } })
      } else if (this.query(available)) {
        KomaEmptyState({ icon: $r('sys.symbol.magnifyingglass'), title: s(this.extensions ? 'suwayomi_no_matches' : 'source_catalog_search_no_matches'),
          message: s('source_catalog_search_hint') })
      } else if (this.cards.some((card: ServerCard): boolean => !card.extension || card.extension.isInstalled !== available)) {
        KomaEmptyState({ icon: $r('sys.symbol.funnel'), title: s(this.extensions ? 'suwayomi_no_matches' : 'source_catalog_no_matches'),
          message: s('source_catalog_no_matches_hint'), showAction: true, actionLabel: s('common_filter'),
          action: (): void => { this.filterSheet.open() } })
      } else {
        KomaEmptyState({ icon: $r('sys.symbol.arrow_down_circle'),
          title: s(!this.extensions ? 'suwayomi_no_sources' : available ? 'suwayomi_no_available' : 'suwayomi_no_installed'),
          showAction: true,
          actionLabel: s(!this.extensions ? 'suwayomi_extensions' : available ? 'suwayomi_stores' : 'source_pkg_tab_available'),
          action: (): void => {
            if (this.extensions && !available && this.route.catalog.tabs) {
              this.route.catalog.closeSearch()
              this.route.catalog.tabs.selected = 1
            } else this.manage()
          } })
      }
    }
  }

  @Builder
  private List(available: boolean) {
    SourceManagerList({ list: available ? this.offers : this.installed, languageMotion: this.disclosure,
      titleSearch: this.route.catalog.search,
      scroller: available ? this.route.catalog.availableScroller : this.route.catalog.scroller,
      styleState: this.styleState, twoColumns: this.wide, visible: available === this.available,
      pinnedOverlayHeight: this.extensions ? (this.route.catalog.inlineSections ? 0 : SOURCE_MANAGER_SECTIONS_HEIGHT) :
        (this.route.catalog.searchExpanded ? SEARCH_TITLE_BOTTOM_HEIGHT : 0),
      firstActionLabel: !this.extensions ? s('suwayomi_extensions') : available ? s('suwayomi_stores') : undefined,
      sortablePins: this.pinned.length > 1, sortPins: (): void => { this.pinSheet.open() },
      selecting: this.route.catalog.selecting,
      bottomPadding: ThemeConstants.SPACE_XL + (this.route.catalog.selecting || this.batch.action ? SELECTION_TOOLBAR_CLEARANCE : 0),
      selected: (ids: string[]): boolean => this.route.catalog.allSelected(ids),
      select: (ids: string[]): void => { this.route.catalog.toggleSelection(ids) },
      updateAll: (): void => { this.confirmBatch('update', this.eligible('update', true)) },
      firstAction: (): void => { this.manage() }, onRefresh: (): Promise<void> => this.load(true),
      expanded: (language: string): boolean | undefined => this.filters.languageGroupExpanded(language, this.query(available), available),
      toggle: (section: string, language: string, count: number, bottom?: number): void => {
        this.toggle(section, language, count, bottom)
      },
      card: (params: SourceManagerCardParams, slot: number): void => { this.Card(params.card as ServerCard, slot, available) },
      fallback: (): void => { this.Empty(available) } })
      .visibility(available === this.available ? Visibility.Visible : Visibility.Hidden)
  }

  @Computed
  private get infoSources(): SuwayomiSource[] {
    const rows = this.info?.source?.nodes ?? []
    const filters = this.filters.filtersForCatalog(rows.some((row): boolean => row.contentWarning === 'NSFW'))
    return rows.filter((row: SuwayomiSource): boolean => sourceMatchesCatalogFilters(serverLanguage(row.lang),
      row.contentWarning === 'NSFW', ratingOf(row.contentWarning), filters))
  }

  // BuilderParam closures must dispatch to an ArkUI builder. Calling a
  // component constructor from the JS callback crashes when the sheet mounts.
  @Builder
  private InfoIdentity(entry: SuwayomiExtension) {
    // Allow a soft wrap between package segments in this subtitle only.
    // The server, selection and receipt must keep the literal package ID.
    SuwayomiSourceRow({ server: this.client.serverId, icon: entry.iconUrl, artwork: serverSourceIcon(entry), identityOnly: true,
      title: entry.name, subtitle: entry.pkgName.replace(/\./g, '.\u200b') })
  }

  @Builder
  private InfoRepository(entry: SuwayomiExtension) {
    if (entry.storeIndexUrl) {
      ListDivider()
      ConciseListRow({ title: serverRepositoryLabel(entry.extensionStore, entry.storeIndexUrl).title || s('suwayomi_stores'),
        subtitle: serverRepositoryLabel(entry.extensionStore, entry.storeIndexUrl).subtitle,
        action: (): void => { this.infoSheet.requestClose(); this.manage() } })
    }
  }

  @Builder
  private Info(entry: SuwayomiExtension) {
    KomaModalScaffold({ title: entry.name, onClose: (): void => { this.infoSheet.requestClose() },
      subtitle: 'v' + entry.versionName + ' · ' + suwayomiLanguage(serverLanguage(entry.lang)) +
        (entry.isObsolete ? ' · ' + s('suwayomi_obsolete') : '') }) {
      ListItem() {
        SourcePackageInfoSection({
          rating: ratingText(ratingOf(entry.contentWarning)),
          identity: (): void => { this.InfoIdentity(entry) },
          additional: (): void => { this.InfoRepository(entry) },
        })
      }
      if (this.infoError) {
        ListItem() {
          GroupedListSection({ inModal: true }) {
            ConciseListRow({ title: s('common_load_failed'), actionButtonText: s('common_retry'),
              actionButtonAction: (): void => { void this.loadInfo(entry) }, showChevron: false })
          }
        }
      } else if (entry.isInstalled && this.infoSources.length) {
        ListItem() {
          GroupedListSection({ inModal: true, title: s('suwayomi_sources') }) {
            ForEach(this.infoSources, (source: SuwayomiSource, index: number) => {
              if (index > 0) ListDivider()
              ConciseListRow({ title: source.name, subtitle: suwayomiLanguage(serverLanguage(source.lang)),
                subtitleContentRating: source.contentWarning === 'NSFW',
                action: (): void => { this.infoSheet.requestClose(); this.openSource(source) } })
            }, (source: SuwayomiSource): string => source.id)
          }
        }
      }
      ListItem() {
        GroupedListSection({ inModal: true }) {
          if (this.awaiting.has(entry.pkgName)) {
            ConciseListRow({ title: s('suwayomi_verify_packages'), showChevron: false, isEnabled: !this.busy,
              action: (): void => { this.infoSheet.requestClose(); void this.checkResult(true) } })
          } else if ((!entry.isInstalled && !entry.isObsolete) || suwayomiUpdateAvailable(entry)) {
            ConciseListRow({ title: this.extensionLabel(this.extensionAction(entry)), showChevron: false, isEnabled: !this.busy,
              action: (): void => { this.infoSheet.requestClose(); this.changeExtension(entry, this.extensionAction(entry)) } })
          }
          if (entry.isInstalled && !this.awaiting.has(entry.pkgName)) {
            if (suwayomiUpdateAvailable(entry)) ListDivider()
            ConciseListRow({ title: s('suwayomi_uninstall'), showChevron: false, isEnabled: !this.busy,
              primaryColor: ThemeConstants.DANGER,
              action: (): void => { this.infoSheet.requestClose(); this.changeExtension(entry, 'uninstall') } })
          }
        }
      }
    }
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      this.List(false)
      if (this.visitedAvailable) this.List(true)
      if (this.extensions && (this.route.catalog.selecting || this.batch.action !== undefined)) {
        KomaSelectionToolbar({ actions: this.actions, progressText: this.progress, bottomInset: this.layout.bottomAvoidHeight })
      }
      KomaManagedSheet({ presentation: this.batchSheet, onClosed: (): void => {
        if (!this.retryBatch) return
        this.retryBatch = false
        if (this.batch.result?.awaitingCheck) void this.checkResult(true)
        else this.confirmBatch(this.previousAction(), this.failedPackages, this.failedNames)
      } }) {
        SourcePackageBatchSheet({ batch: this.batch,
          title: this.batch.result?.singleName ?
            this.extensionLabel(this.previousAction()) + ' · ' + this.batch.result.singleName : '',
          close: (): void => { this.batchSheet.requestClose() },
          retry: (): void => {
            if (!this.batchSheet.isOpen) return
            this.retryBatch = true
            this.batchSheet.requestClose()
          } })
      }
      KomaManagedSheet({ presentation: this.filterSheet, keyboardAvoidMode: SheetKeyboardAvoidMode.TRANSLATE_AND_SCROLL }) {
        SourceCatalogFiltersContent({ filters: this.filters, languages: this.languages, hasAdultSources: this.hasAdult,
          showAllLanguages: true, ratingChoices: this.ratingChoices, ratingLabel: ratingText,
          languageLabel: (code: string): string => suwayomiLanguage(code),
          onClose: (): void => { this.filterSheet.requestClose() } })
      }
      KomaManagedSheet({ presentation: this.pinSheet }) {
        PinnedSourceOrderSheet({ remoteSources: this.pinned,
          onSave: (order: string[]): Promise<void> => this.filters.reorderPinnedSources(order),
          onClose: (): void => { this.pinSheet.requestClose() } })
      }
      KomaManagedSheet({ presentation: this.infoSheet, onClosed: (): void => { this.infoTicket++; this.info = undefined } }) {
        if (this.info) this.Info(this.info)
      }
    }.width('100%').height('100%')
  }
}
