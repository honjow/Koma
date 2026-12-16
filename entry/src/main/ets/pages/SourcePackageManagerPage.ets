import { sourceSettingsDescriptorsCurrent } from '../sourceRuntime/SourceSettingsStore'
import { SourceCatalogFiltersContent } from '../components/SourceCatalogFiltersContent'
import { SourcePackageChangelog } from '../components/SourcePackageChangelog'
import { SourceHealthCheckContent } from '../components/SourceHealthCheckContent'
import { appSourceHealthBatch, prepareSourceHealth, SourceHealthBatch, sourceHealthCheck } from '../model/SourceHealthCheck'
import { hasSourceReleaseNotes } from '../sourceRuntime/SourceReleaseChangelog'
import { PullRefreshListScaffold } from '../components/PullRefreshListScaffold'
import { KomaEmptyState } from '../components/ui/KomaEmptyState'
import { appSourceCatalogFilters, SourceCatalogFilterState } from '../state/SourceCatalogFilterState'
import { SourceCatalogPageChrome } from '../state/SourceCatalogPageChrome'
import { SourceCatalogListRow } from '../model/SourceCatalogListData'
import { SourceCatalogRows, SourceCatalogStyle } from '../state/SourceCatalogMotion'
import { connectSourcePackageBatch, SourcePackageBatchAction, SourcePackageBatchFailure,
  SourcePackageBatchState } from '../state/SourcePackageBatchState'
import { SOURCE_MANAGER_SECTIONS_HEIGHT } from '../components/SourceCatalogSections'
import { ImagePluginsPage } from './ImagePluginsPage'
import { groupSourcesByLanguage, sourceCatalogLanguage, sourceCatalogRating, SourceLanguageGroup,
  sourceMatchesCatalogFilters, sourceMatchesCatalogSearch } from '../model/SourceCatalogPresentation'
import { appSourcePackageLocalImport, SourcePackageLocalImport } from '../sourceRuntime/SourcePackageLocalImport'
import { requireSourceUseNotice } from '../components/ui/SourceUseNotice'
import { SourcePackageManagerCache, appSourcePackageManagerCache, SourcePackageUpdateStatus, SourcePackageUpdateCandidate, SourcePackageUpdateState } from '../viewmodel/SourcePackageManagerCache'
import { komaToastOptions, komaModalCardSurface, komaAlertOptions } from '../theme/KomaPopupOptions'
import { sourceLanguageName } from '../sourceRuntime/SourceLanguagePresentation'
import { SourceSettingsSheetContent as SourceSettingsForm, sourceSettingsDraft } from '../components/SourceSettingsSheetContent'
import { sourceHasAuthentication } from '../sourceRuntime/SourceAuthenticationService'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { IncognitoPreferencesStore } from '../model/IncognitoPreferencesStore'
import { connectIncognitoState, IncognitoState } from '../state/IncognitoState'
import { compareSourceNames } from '../sourceRuntime/SourceListOrder'
import { sourceDisplayName } from '../sourceRuntime/SourceRuntimeAppRegistry'
import { SourcePresentation, resolveSourcePresentationText } from '../sourceRuntime/SourcePresentation'
import { resolveSourceLocalizedName } from '../sourceRuntime/SourceLocalizedNames'
import { common } from '@kit.AbilityKit'
import { uniformTypeDescriptor as utd } from '@kit.ArkData'
import { systemShare } from '@kit.ShareKit'
import { canShareInstalledSourcePackage, prepareInstalledSourcePackageShare } from '../sourceRuntime/SourcePackageShare'
import { HdsNavDestination, HdsNavDestinationTitleMode } from '@kit.UIDesignKit'
import { KomaModalContent, KomaModalScaffold, komaModalCloseAction, komaModalTitleBarOptions } from '../components/KomaModalScaffold'
import { KomaModalNavigation, KomaModalNavigationScaffold } from '../components/KomaModalNavigation'
import { KomaManagedSheet, KomaSheetPresentation, createKomaSheetPresentation } from '../components/KomaManagedSheet'
import { SourcePackageListItem } from '../components/SourcePackageListItem'
import { ConciseListRow, SourceIdentityIconState } from '../components/ui/ConciseListRow'
import { GroupedListRowSurface, GroupedListSection, ListDivider, SectionHeader } from '../components/ui/GroupedListSection'
import { ListDisclosureContent, ListDisclosureMotion } from '../components/ui/ListDisclosureContent'
import { WIDE_PAIR_SIZE, WidePairDivider, WidePairRow, usesWideTwoColumnLayout } from '../components/ui/WideTwoColumn'
import { connectLayoutSafeArea, LayoutSafeAreaState } from '../state/LayoutSafeAreaState'
import { KomaActionButton } from '../components/ui/KomaActionButton'
import { KomaSelectionToolbar, KomaSelectionToolbarAction, SELECTION_TOOLBAR_CLEARANCE } from '../components/ui/KomaSelectionToolbar'
import { playLongPressHaptic } from '../utils/LongPressHaptic'
import { KomaFormTextField } from '../components/ui/KomaFormTextField'
import { AppStrings } from '../i18n/AppStrings'
import { connectLanguageState, LanguageState } from '../state/LanguageState'
import { ThemeConstants } from '../theme/ThemeConstants'
import { RouterHelper } from '../common/RouterHelper'
import { RouteName } from '../common/Constants'
import { openSourceWebSession } from '../sourceRuntime/SourceWebSessionNavigation'
import { appSourceWebSessionStore } from '../sourceRuntime/SourceWebSessionStore'
import {
  InstalledSourcePackage,
  appSourceRuntimeRegistry,
  listInstalled,
  getInstalledSourcePackage,
  isSourcePackageMinAppVersionSatisfied,
  remove,
  runSmokeAsync,
  setEnabled,
  setSourcesEnabled,
} from '../sourceRuntime/SourceRuntimeAppRegistry'
import { runRegisteredSourceRequestByIdAsync } from '../sourceRuntime/SourceRuntimeService'
import {
  SourceSettingDescriptor,
  SourceSettingsRecord,
  appSourceSettingsStore,
  configureSourceSettingsStore,
  fetchSourceSettingDescriptorsAsync,
  loadSourceSettingsDescriptorsAsync,
} from '../sourceRuntime/SourceSettingsStore'
import {
  SourceIndexEntry,
  SourceIndexFetchResult,
  SourceIndexInstallResult,
  SourceIndexRepository,
  SourceIndexService,
  SourcePackageInstallTasks,
  appSourcePackageInstallTasks,
} from '../sourceRuntime/SourceIndexService'
import { resolveIndexDocumentUrl } from '../sourceRuntime/SourceIndexMetadata'
import {
  installedSourceTrustSummary,
  SourcePackageTrustSummary,
  sourceIndexCandidateTrustSummary,
  sourcePackageTrustBoundaryNotice,
} from '../sourceRuntime/SourcePackageTrustPolicy'
import { SourceRuntimeRegistryInstalledSourceSummary } from '../sourceRuntime/SourceRuntimeRegistry'

const BATCH_DELETE_PREVIEW_LIMIT = 3

function t(name: string): string {
  return AppStrings.get(name)
}

function tf(name: string, ...args: Array<string | number>): string {
  return AppStrings.format(name, ...args)
}

const SOURCE_DETAILS_HOME = 'SourceDetailsHome'
const CATALOG_SOURCE_INFO_HOME = 'CatalogSourceInfoHome'
const SOURCE_DETAILS_ICON_SIZE: number = 48
const SOURCE_CHANGELOG = 'SourceChangelog'
const SOURCE_HEALTH = 'SourceHealth'

type SourceSettingsValidationState = 'unknown' | 'running' | 'pass' | 'fail'
type SourceManagerPendingAction = 'none' | 'open_browse' | 'open_search' | 'open_web' | 'share_package' | 'confirm_remove'

interface SourcePackageListGroups {
  updates: SourcePackageUpdateCandidate[]
  installed: InstalledSourcePackage[]
}

interface SourceManagerCard {
  id: string
  installed?: InstalledSourcePackage
  update?: SourcePackageUpdateCandidate
  offer?: SourceIndexEntry
}

interface SourceManagerCardParams {
  card: SourceManagerCard
  disclosureSection?: string
}

interface SourceManagerRow {
  key: string
  title?: string
  updateHeader?: boolean
  language?: string
  section: string
  count: number
  index: number
  cards: SourceManagerCard[]
  leadingSpace: number
  first: boolean
  last: boolean
  disclosureRows?: SourceManagerRow[]
  sourceIds?: string[]
}

function managerSourceKeys(row: SourceManagerRow): string[] {
  return row.cards.map((card: SourceManagerCard): string => card.id)
}

interface SourceSettingsValidationStatus {
  sourceId: string
  status: SourceSettingsValidationState
  savedCount: number
  reasonCode?: string
}

interface SourceSettingsValidationArgs {}

interface SourceSettingsValidationHostHints {
  network: boolean
}

interface SourceSettingsValidationRequest {
  type: string
  version: number
  requestId: string
  operation: string
  sourceId: string
  args: SourceSettingsValidationArgs
  settings: SourceSettingsRecord
  hostHints: SourceSettingsValidationHostHints
}

interface SourceDetailsContentParams {
  source: InstalledSourcePackage
  changelog?: SourcePackageUpdateCandidate
}

interface CatalogSourceInfoDestination {
  entry: SourceIndexEntry
  scroller: Scroller
}

interface CatalogSourceInfoParams {
  entry: SourceIndexEntry
  showDescription?: boolean
  disclosureSection?: string
}

interface SourceDiagnosticsSettingCounts {
  total: number
  editable: number
  sensitive: number
  saved: number
}

@ComponentV2
export struct SourcePackageManagerPage {
  @Param inModal: boolean = false
  @Event onOpenSubscriptions: () => void = (): void => { RouterHelper.openLaunchRoute(RouteName.SOURCE_SUBSCRIPTIONS) }
  @Event onCloseSettingsRoute: () => void = (): void => { RouterHelper.pop() }
  @Event onOpenSourceCatalog: (action: () => void) => void = (action: () => void): void => { action() }
  @Param chrome: SourceCatalogPageChrome = new SourceCatalogPageChrome()
  @Local private catalogFilters: SourceCatalogFilterState = appSourceCatalogFilters
  @Local private languageMotion: ListDisclosureMotion = new ListDisclosureMotion()
  @Local private localImport: SourcePackageLocalImport = appSourcePackageLocalImport
  @Local private catalogFiltersSheet: KomaSheetPresentation = createKomaSheetPresentation()
  @Local private managerSafeArea: LayoutSafeAreaState = connectLayoutSafeArea()
  @Local private batch: SourcePackageBatchState = connectSourcePackageBatch()
  @Local private batchResultSheet: KomaSheetPresentation = createKomaSheetPresentation()
  @Local private healthBatch: SourceHealthBatch = appSourceHealthBatch
  private retryBatchAfterDismiss: boolean = false

  @Monitor('catalogFilters.listStyle')
  private onSourceListStyleChanged(): void {
    this.languageMotion.invalidateRowHeights()
    this.catalogStyle.set(this.getUIContext(), this.catalogFilters.listStyle, (): boolean =>
      this.settingsRouteActive && this.chrome.section !== 'plugins')
  }

  @Computed
  private get usesWideSourceRows(): boolean {
    // Share the settings home's width gate so a wide window merges source rows
    // and a narrow window (or the settings sheet default width) keeps one per row.
    return usesWideTwoColumnLayout(this.managerSafeArea.windowWidthVp)
  }

  @Consumer('koma.modal.groupedCards') private modalGroupedCards: boolean = false

  @Monitor('chrome.requestId')
  private onCatalogAction(): void {
    if (!this.settingsRouteActive || this.initialSettingsSourceId.length > 0 || this.chrome.section === 'plugins') return
    if (this.chrome.action === 'filters') this.catalogFiltersSheet.open()
    else if (this.chrome.action === 'select') this.beginSourceSelection()
    else if (this.chrome.action === 'selectAll') this.toggleSourceSelection(this.selectableSourceIds)
    else if (this.chrome.action === 'batchResult') this.presentBatchResult()
    else void this.importPackage()
  }

  @Monitor('chrome.search.queryChangeSeq', 'chrome.search.querySubmitSeq')
  private revealCatalogSearchResults(): void {
    if (!this.chrome.searchExpanded || this.chrome.search.query.trim().length === 0) return
    // A short result set must be visible even when the retained list was
    // scrolled past its first group before search opened.
    const scroller = this.chrome.section === 'available' ? this.chrome.availableScroller : this.chrome.scroller
    scroller.scrollEdge(Edge.Top)
  }

  private get catalogLanguages(): string[] {
    const languages = this.packages.map((source: InstalledSourcePackage): string => sourceCatalogLanguage(source.lang))
      .concat(this.indexEntries.map((entry: SourceIndexEntry): string => sourceCatalogLanguage(entry.lang)))
    return Array.from(new Set(languages)).sort()
  }

  @Computed
  private get hasAdultSources(): boolean {
    return this.packages.some((source: InstalledSourcePackage): boolean =>
      sourceCatalogRating(source.nsfw, source.contentRating) === 'adult') ||
      this.indexEntries.some((entry: SourceIndexEntry): boolean =>
        sourceCatalogRating(entry.nsfw, entry.contentRating) === 'adult')
  }

  @Builder
  private CatalogFiltersContent() {
    SourceCatalogFiltersContent({ filters: this.catalogFilters, languages: this.catalogLanguages,
      hasAdultSources: this.hasAdultSources,
      onClose: (): void => { this.catalogFiltersSheet.requestClose() } })
  }

  @Param initialSettingsSourceId: string = ''
  @Param recoverySourceId: string = ''
  @Param recoverySourceName: string = ''
  @Event onSourceRecovered: (sourceId: string) => void = () => {}
  @Event onSettingsSaved: () => void = () => {}
  @Event onBeforeRemove: (sourceId: string, sourceName: string) => void = () => {}
  @Event onBeforeBatchRemove: (sourceNames: Map<string, string>) => void = () => {}
  private settingsRouteActive: boolean = false
  private displayCacheRevision: number = 0
  @Local private managerCache: SourcePackageManagerCache = appSourcePackageManagerCache
  @Local private packages: InstalledSourcePackage[] = []
  @Local private busy: boolean = false
  @Local private importingLocalArchive: boolean = false
  @Local private statusText: string = ''
  @Local private settingsSourceId: string = ''
  @Local private settingsSourceName: string = ''
  @Local private settingDescriptors: SourceSettingDescriptor[] = []
  @Local private settingDraft: SourceSettingsRecord = {}
  @Local private incognito: IncognitoState = connectIncognitoState()
  @Local private sourceIndexUrl: string = ''
  private sourceIndexUrlEdited: boolean = false
  @Local private sourceIndexRepositories: SourceIndexRepository[] = []
  @Local private sourceIndexFailures: Record<string, string> = {}
  @Local private indexEntries: SourceIndexEntry[] = []
  @Local private indexIconStates: Record<string, SourceIdentityIconState> = {}
  @Local private indexFetchBusy: boolean = false
  @Local private indexInstallBusy: boolean = false
  @Local private packageInstallTasks: SourcePackageInstallTasks = appSourcePackageInstallTasks
  @Local private indexStatusText: string = ''
  @Local private packageUpdateStatuses: SourcePackageUpdateStatus[] = []
  @Local private updateCheckBusy: boolean = false
  @Local private updateInstallSourceId: string = ''
  @Local private settingsAvailability: Record<string, string> = {}
  @Local private settingsValidationStatuses: SourceSettingsValidationStatus[] = []
  @Local private settingsValidationSourceId: string = ''
  @Local private savedSettingCounts: Record<string, number> = {}
  @Local private savedSettingsReadFailed: boolean = false
  @Local private sourceSheet: KomaSheetPresentation = createKomaSheetPresentation()
  @Local private sourceSheetSourceId: string = ''
  @Local private sourceSheetRetainedSource: InstalledSourcePackage | undefined = undefined
  @Local private installedDetailsIcon: SourceIdentityIconState = new SourceIdentityIconState()
  @Local private sourceSheetUpdateOffer: SourcePackageUpdateCandidate | undefined = undefined
  @Local private catalogSourceSheet: KomaSheetPresentation = createKomaSheetPresentation()
  @Local private installedSourceNavigation: KomaModalNavigation = new KomaModalNavigation()
  @Local private catalogSourceNavigation: KomaModalNavigation = new KomaModalNavigation()
  @Local private sourceSettingsSheet: KomaSheetPresentation = createKomaSheetPresentation()
  private settingsAuthenticationChanged: boolean = false
  @Local private settingsDescriptorSnapshot: Record<string, SourceSettingDescriptor[]> = {}
  private settingsReloadRevision: number = 0
  private settingsSourceReloads: Record<string, number> = {}
  private savedIndexLoadRevision: number = 0
  private indexLoadRevision: number = 0
  private indexDisplayRevision: number = 0
  private displayedIndexUrl: string = ''
  @Local private pendingSourceSheetAction: SourceManagerPendingAction = 'none'
  @Local private pendingSourceSheetSourceId: string = ''
  @Local private languageState: LanguageState = connectLanguageState()
  private sourceIndexService: SourceIndexService = new SourceIndexService(this.context())
  @Local private sharingSourceId: string = ''
  private packageShareController?: systemShare.ShareController
  private readonly installedListData = new SourceCatalogRows<SourceManagerRow>(() => this.chrome.scroller, managerSourceKeys)
  private readonly availableListData = new SourceCatalogRows<SourceManagerRow>(() => this.chrome.availableScroller, managerSourceKeys)
  private readonly catalogStyle = new SourceCatalogStyle()

  private managerList(available: boolean): SourceCatalogRows<SourceManagerRow> {
    return available ? this.availableListData : this.installedListData
  }

  private handingOffIcon(available: boolean, id: string, section?: string): boolean {
    // A known URI can still require disk decoding during ordinary scrolling.
    return this.managerList(available).motion.transferringCell(id) ||
      (section !== undefined && this.languageMotion.iconHandoffSection === section)
  }

  private publishManagerRows(available: boolean, rows: SourceManagerRow[]): void {
    const list = this.managerList(available)
    // Never restart a language disclosure, move the retained background
    // tab or replay initial index hydration as a user reorder.
    if (this.settingsRouteActive && this.chrome.section === (available ? 'available' : 'sources') &&
      this.recoverySourceId.length === 0 && this.initialSettingsSourceId.length === 0 &&
      !this.chrome.selecting && this.languageMotion.section === undefined &&
      this.languageMotion.iconHandoffSection === undefined && (!list.empty || this.chrome.searchExpanded)) {
      // An offer leaves Available only after the committed package is in the
      // installed projection. Keep its existing button readable for one beat.
      // Filtering, queue progress and failed installs do not wait.
      list.publish(this.getUIContext(), rows, available ? (removed: Set<string>): number =>
        Array.from(removed).some((id: string): boolean => this.isSourceInstalled(id)) ? 280 : 0 : undefined)
    } else {
      list.replace(rows)
    }
  }

  @Monitor('installedManagerRows')
  private publishInstalledRows(): void {
    this.publishManagerRows(false, this.installedManagerRows)
  }

  // @Computed also runs before its consumer is mounted. Subscribe to the
  // full offer list only after the first visit, then retain it across tabs
  // so a return keeps the current scroll position and selection.
  @Computed
  private get visitedAvailableRows(): SourceManagerRow[] {
    return this.chrome.availableVisited ? this.availableManagerRows : []
  }

  @Monitor('visitedAvailableRows')
  private publishAvailableRows(): void {
    this.publishManagerRows(true, this.visitedAvailableRows)
  }

  aboutToAppear(): void {
    this.catalogStyle.reset(this.catalogFilters.listStyle)
    configureSourceSettingsStore(this.context())
    void prepareSourceHealth(this.context())
    if (this.initialSettingsSourceId.length > 0) this.reload()
    else {
      this.sourceIndexUrlEdited = false
      this.restoreDisplayCache()
    }
    this.publishInstalledRows()
    this.publishAvailableRows()
    this.settingsRouteActive = true
    if (this.initialSettingsSourceId.length > 0) void this.openRequestedSourceSettings()
  }

  private async openRequestedSourceSettings(): Promise<void> {
    const source = this.installedPackage(this.initialSettingsSourceId)
    if (source === undefined) return
    let schemaReady = false
    try {
      const result = await loadSourceSettingsDescriptorsAsync(appSourceRuntimeRegistry, source.id)
      if (!this.settingsRouteActive || !sourceSettingsDescriptorsCurrent(result)) return
      if (!result.ready) throw new Error('source_settings_unavailable')
      if (result.descriptors.length === 0 && !sourceHasAuthentication(source.id)) return
      schemaReady = true
      this.openSettings(source, result.descriptors)
      this.sourceSettingsSheet.open()
    } catch (_error) {
      if (schemaReady) {
        this.savedSettingsReadFailed = true
        this.showToast(t('source_pkg_reason_settings_read_failed'))
      } else {
        DiagnosticLogger.warn('source_settings', 'schema_unavailable', 'reason=source_settings_unavailable')
      }
    }
  }

  aboutToDisappear(): void {
    if (this.chrome.selecting) this.chrome.exitSourceSelection()
    if (this.initialSettingsSourceId.length === 0) this.retainDisplayCache()
    this.settingsRouteActive = false
    this.catalogStyle.reset(this.catalogFilters.listStyle)
    this.installedListData.motion.reset()
    this.availableListData.motion.reset()
    this.indexLoadRevision += 1
    this.indexDisplayRevision += 1
    this.savedIndexLoadRevision += 1
    this.settingsReloadRevision += 1
  }

  private retainDisplayCache(retireCheck: boolean = false): void {
    this.managerCache.capture(this.displayCacheRevision, retireCheck, this.packages, this.sourceIndexUrl, this.sourceIndexRepositories, this.indexEntries,
      this.indexIconStates, this.displayedIndexUrl, this.sourceIndexFailures, this.packageUpdateStatuses,
      this.statusText, this.indexStatusText)
  }

  @Monitor('managerCache.revision')
  private backgroundIndexChanged(): void {
    if (this.settingsRouteActive && this.initialSettingsSourceId.length === 0) this.restoreDisplayCache()
  }

  private restoreDisplayCache(): void {
    const cached = this.managerCache
    this.displayCacheRevision = cached.revision
    if (this.packages !== cached.packages) this.packages = cached.packages
    if (!this.sourceIndexUrlEdited && this.sourceIndexUrl !== cached.sourceIndexUrl) this.sourceIndexUrl = cached.sourceIndexUrl
    if (!this.settingsRouteActive || JSON.stringify(this.sourceIndexRepositories) !== JSON.stringify(cached.sourceIndexRepositories)) {
      this.sourceIndexRepositories = cached.sourceIndexRepositories
    }
    if (this.indexEntries !== cached.indexEntries) {
      // Already prepared and sorted before navigation. First paint performs no
      // disk read, index parse, icon-cache walk or metadata reconstruction.
      this.indexEntries = cached.indexEntries
      this.indexIconStates = cached.indexIconStates
      this.displayedIndexUrl = cached.displayedIndexUrl
    }
    // Even a "latest" result can hold the full remote entry. The retained
    // cache publishes replacement rows and keeps unchanged status objects
    // across capture. Never serialize their metadata while entering a page.
    const statuses = cached.packageUpdateStatuses
    if (!this.settingsRouteActive || this.packageUpdateStatuses.length !== statuses.length ||
      this.packageUpdateStatuses.some((item: SourcePackageUpdateStatus, index: number): boolean => item !== statuses[index])) {
      this.packageUpdateStatuses = statuses
    }
    if (!this.settingsRouteActive || JSON.stringify(this.sourceIndexFailures) !== JSON.stringify(cached.sourceIndexFailures)) {
      this.sourceIndexFailures = cached.sourceIndexFailures
    }
    this.statusText = cached.statusText
    this.indexStatusText = cached.indexStatusText
  }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  private sortedIndexEntries(entries: SourceIndexEntry[]): SourceIndexEntry[] {
    const locale = this.languageState.effectiveLocale
    const names = new Map<string, string>()
    entries.forEach((entry: SourceIndexEntry): void => {
      names.set(entry.id, resolveSourceLocalizedName(entry.name, entry.localizedNames, locale, entry.presentation))
    })
    const collator = new Intl.Collator('zh-CN')
    return entries.slice().sort((left: SourceIndexEntry, right: SourceIndexEntry): number =>
      compareSourceNames(names.get(left.id) ?? left.name, left.id, names.get(right.id) ?? right.name, right.id, collator))
  }

  private setSourceIndexUrl(value: string): void {
    if (value === this.sourceIndexUrl) return
    this.managerCache.retireCheck()
    this.sourceIndexUrlEdited = true
    this.savedIndexLoadRevision += 1
    this.indexLoadRevision += 1
    this.indexDisplayRevision += 1
    this.sourceIndexUrl = value
    this.indexFetchBusy = false
    this.indexEntries = []
    this.indexIconStates = {}
    this.displayedIndexUrl = ''
    this.indexStatusText = ''
  }

  private showIndexEntries(indexUrl: string, entries: SourceIndexEntry[], revision: number): void {
    if (revision !== this.indexLoadRevision) return
    // Refresh the same repository without taking displayed artwork away.
    // A changed package still loads its versioned icon and replaces the old URI
    // only when that replacement is ready. Switching repositories clears it.
    const previous = this.indexIconStates ?? {}
    const sameRepository = this.displayedIndexUrl === indexUrl
    const icons: Record<string, SourceIdentityIconState> = {}
    entries.forEach((entry: SourceIndexEntry): void => {
      icons[entry.id] = (sameRepository ? previous[entry.id] : undefined) ?? new SourceIdentityIconState()
    })
    if (!sameRepository || Object.keys(previous).length !== entries.length ||
      entries.some((entry: SourceIndexEntry): boolean => previous[entry.id] !== icons[entry.id])) {
      this.indexIconStates = icons
    }
    this.displayedIndexUrl = indexUrl
    const previousEntries = new Map<string, SourceIndexEntry>()
    if (sameRepository) this.indexEntries.forEach((entry: SourceIndexEntry): void => { previousEntries.set(entry.id, entry) })
    const nextEntries = this.sortedIndexEntries(sameRepository ? entries.map((entry: SourceIndexEntry): SourceIndexEntry => {
      const old = previousEntries.get(entry.id)
      return old !== undefined && JSON.stringify(old) === JSON.stringify(entry) ? old : entry
    }) : entries)
    if (nextEntries.length !== this.indexEntries.length || nextEntries.some((entry: SourceIndexEntry, index: number): boolean => entry !== this.indexEntries[index])) this.indexEntries = nextEntries
    this.indexStatusText = tf('source_pkg_index_loaded', entries.length)
    const iconRevision = ++this.indexDisplayRevision
    const installed = this.installedPackagesById
    const offers = entries.filter((entry: SourceIndexEntry): boolean => !installed.has(entry.id))
    const displayed = this.indexEntries
    const iconsById = new Map<string, SourceIndexEntry>()
    displayed.forEach((entry: SourceIndexEntry): void => { iconsById.set(entry.id, entry) })
    void this.sourceIndexService.loadIndexIcons(indexUrl, offers, (ready: SourceIndexEntry): void => {
      if (iconRevision !== this.indexDisplayRevision) return
      // One lookup per icon in the same list. A replaced list or duplicate
      // ID still needs the original live version and artwork check.
      const item = displayed === this.indexEntries ? iconsById.get(ready.id) : undefined
      if ((item === undefined || item.version !== ready.version || item.icon !== ready.icon) &&
        !this.indexEntries.some((entry: SourceIndexEntry): boolean =>
          entry.id === ready.id && entry.version === ready.version && entry.icon === ready.icon)) return
      // Keep media observation inside the prefix; do not update the HDS text row.
      const icon = this.indexIconStates[ready.id]
      if (icon !== undefined) icon.uri = ready.iconUri ?? ''
    }, (): boolean => iconRevision === this.indexDisplayRevision).catch((_error: Error): void => {
      DiagnosticLogger.warn('source_package_manager_page', 'icons_incomplete', 'Index entries remain available')
    })
  }

  private reload(): void {
    const locale = this.languageState.effectiveLocale
    const installed = listInstalled()
    const displayNames = new Map<string, string>()
    installed.forEach((item: InstalledSourcePackage): void => {
      displayNames.set(item.id, resolveSourceLocalizedName(item.name, item.localizedNames, locale, item.presentation))
    })
    const collator = new Intl.Collator('zh-CN')
    this.packages = installed.slice().sort((left: InstalledSourcePackage, right: InstalledSourcePackage): number =>
      compareSourceNames(displayNames.get(left.id) ?? left.name, left.id,
        displayNames.get(right.id) ?? right.name, right.id, collator))
    this.refreshSavedSettingsCounts()
    const sheetSource = this.sourceSheetSource()
    if (sheetSource !== undefined) {
      this.sourceSheetRetainedSource = sheetSource
      this.installedDetailsIcon.uri = sheetSource.icon ?? ''
    }
    const revision = ++this.settingsReloadRevision
    const packages = this.packages.slice()
    const validationStatuses: SourceSettingsValidationStatus[] = []
    this.packages.forEach((source: InstalledSourcePackage) => {
      const existing = this.settingsValidationStatuses.find((status: SourceSettingsValidationStatus): boolean => status.sourceId === source.id)
      if (existing !== undefined) {
        validationStatuses.push(existing)
      } else {
        validationStatuses.push({
          sourceId: source.id,
          status: 'unknown',
          savedCount: this.savedSettingsCount(source.id),
        })
      }
    })
    this.settingsValidationStatuses = validationStatuses
    void this.reloadSettingsDescriptors(packages, revision)
    if (this.settingsRouteActive && this.initialSettingsSourceId.length === 0) this.retainDisplayCache(true)
  }

  private settingsAvailabilityText(descriptors: SourceSettingDescriptor[]): string {
    if (descriptors.length === 0) return t('source_pkg_settings_none')
    const editable = descriptors.filter((descriptor: SourceSettingDescriptor): boolean => descriptor.supported && !descriptor.sensitive).length
    return tf('source_pkg_settings_editable', editable, descriptors.length)
  }

  private async reloadSettingsDescriptors(packages: InstalledSourcePackage[], revision: number): Promise<void> {
    const sourceRevisions: Record<string, number> = {}
    packages.forEach((source: InstalledSourcePackage): void => {
      sourceRevisions[source.id] = this.settingsSourceReloads[source.id] ?? 0
    })
    const loaded: Record<string, SourceSettingDescriptor[]> = {}
    for (const source of packages) {
      const result = await loadSourceSettingsDescriptorsAsync(appSourceRuntimeRegistry, source.id)
      if (revision !== this.settingsReloadRevision || !sourceSettingsDescriptorsCurrent(result)) return
      if (result.ready) loaded[source.id] = result.descriptors
    }
    const snapshot: Record<string, SourceSettingDescriptor[]> = {}
    const availability: Record<string, string> = {}
    this.packages.forEach((source: InstalledSourcePackage): void => {
      // An install may complete while the initial page load is still in flight.
      // Never overwrite that source's newer schema with the old load's result.
      const unchanged = packages.includes(source) &&
        sourceRevisions[source.id] === (this.settingsSourceReloads[source.id] ?? 0)
      const descriptors = (unchanged ? loaded[source.id] : undefined) ?? this.settingsDescriptorSnapshot[source.id]
      if (descriptors !== undefined) {
        snapshot[source.id] = descriptors
        availability[source.id] = this.settingsAvailabilityText(descriptors)
      }
    })
    this.settingsDescriptorSnapshot = snapshot
    this.settingsAvailability = availability
  }

  private refreshInstalledPackage(sourceId: string): InstalledSourcePackage | undefined {
    const projectionStartedAt = Date.now()
    const source = getInstalledSourcePackage(sourceId)
    if (source === undefined) return undefined
    // Preserve every unaffected row's input identity; only this package changed.
    const packages = this.packages.filter((item: InstalledSourcePackage): boolean => item.id !== sourceId)
    packages.push(source)
    // These DTOs already carry the registry names. Read the page's locale once;
    // connecting global state again inside every comparison adds work per row.
    const locale = this.languageState.effectiveLocale
    // CPU224 also sampled localized-name validation inside sort comparisons.
    // Resolve once for this refresh only; keep the original comparator and DTO
    // identities. Do not retain this map across locale or package changes.
    const displayNames = new Map<string, string>()
    packages.forEach((item: InstalledSourcePackage): void => {
      displayNames.set(item.id, resolveSourceLocalizedName(item.name, item.localizedNames, locale, item.presentation))
    })
    const collator = new Intl.Collator('zh-CN')
    this.packages = packages.sort((left: InstalledSourcePackage, right: InstalledSourcePackage): number =>
      compareSourceNames(displayNames.get(left.id) ?? left.name, left.id,
        displayNames.get(right.id) ?? right.name, right.id, collator))
    if (this.sourceSheetSourceId === sourceId) this.sourceSheetRetainedSource = source
    try {
      const count = Object.keys(appSourceSettingsStore.loadForSource(sourceId)).length
      const counts: Record<string, number> = {}
      Object.keys(this.savedSettingCounts).forEach((id: string): void => { counts[id] = this.savedSettingCounts[id] })
      counts[sourceId] = count
      this.savedSettingCounts = counts
      if (!this.settingsValidationStatuses.some((item: SourceSettingsValidationStatus): boolean => item.sourceId === sourceId)) {
        const status: SourceSettingsValidationStatus = { sourceId, status: 'unknown', savedCount: count }
        this.settingsValidationStatuses = this.settingsValidationStatuses.concat(status)
      }
    } catch (_error) {
      this.savedSettingsReadFailed = true
    }
    const sourceRevision = (this.settingsSourceReloads[sourceId] ?? 0) + 1
    this.settingsSourceReloads[sourceId] = sourceRevision
    this.publishSourceSettings(sourceId)
    void this.reloadInstalledPackageSettings(source, this.settingsReloadRevision, sourceRevision)
    DiagnosticLogger.info('source_package', 'row_projection', 'durationMs=' +
      Math.max(0, Date.now() - projectionStartedAt) + ' packageCount=' + this.packages.length)
    // The Computed index still describes the previous frame in this task.
    // Business completion needs this operation's DTO, not that render cache.
    if (this.settingsRouteActive && this.initialSettingsSourceId.length === 0) this.retainDisplayCache(true)
    else this.managerCache.recordInstalledPackage(source)
    if (source.enabled && sourceId === this.recoverySourceId) this.onSourceRecovered(sourceId)
    return source
  }

  private async reloadInstalledPackageSettings(source: InstalledSourcePackage, revision: number, sourceRevision: number): Promise<void> {
    const result = await loadSourceSettingsDescriptorsAsync(appSourceRuntimeRegistry, source.id)
    if (revision !== this.settingsReloadRevision || sourceRevision !== this.settingsSourceReloads[source.id] ||
      !this.packages.includes(source) || !result.ready || !sourceSettingsDescriptorsCurrent(result)) return
    this.publishSourceSettings(source.id, result.descriptors)
  }

  private publishSourceSettings(sourceId: string, descriptors?: SourceSettingDescriptor[]): void {
    const snapshot: Record<string, SourceSettingDescriptor[]> = {}
    const availability: Record<string, string> = {}
    Object.keys(this.settingsDescriptorSnapshot).forEach((id: string): void => {
      if (id !== sourceId) snapshot[id] = this.settingsDescriptorSnapshot[id]
    })
    Object.keys(this.settingsAvailability).forEach((id: string): void => {
      if (id !== sourceId) availability[id] = this.settingsAvailability[id]
    })
    if (descriptors !== undefined) {
      snapshot[sourceId] = descriptors
      availability[sourceId] = this.settingsAvailabilityText(descriptors)
    }
    this.settingsDescriptorSnapshot = snapshot
    this.settingsAvailability = availability
  }


  private indexDisplayName(entry: SourceIndexEntry): string {
    return resolveSourceLocalizedName(entry.name, entry.localizedNames, this.languageState.effectiveLocale, entry.presentation)
  }

  @Computed
  private get installedPackagesById(): Map<string, InstalledSourcePackage> {
    const installed: Map<string, InstalledSourcePackage> = new Map()
    this.packages.forEach((source: InstalledSourcePackage): void => {
      if (!installed.has(source.id)) installed.set(source.id, source)
    })
    return installed
  }

  private installedPackage(entryId: string): InstalledSourcePackage | undefined {
    return this.installedPackagesById.get(entryId)
  }

  private sourceSummary(source: InstalledSourcePackage): SourceRuntimeRegistryInstalledSourceSummary {
    const current = appSourceRuntimeRegistry.installedSourceSummaryForId(source.id)
    if (current !== undefined && current.sourceId === source.id) return current
    const importStatus = source.status === 'staged' ? 'staged' : 'imported'
    return {
      sourceId: source.id,
      displayName: source.name,
      localizedNames: source.localizedNames,
      version: source.version,
      wasmByteCount: 0,
      importStatus,
      networkEnabled: false,
      httpEnabled: false,
      enabled: source.enabled,
      language: source.lang,
      nsfw: source.nsfw,
      status: importStatus,
      capabilities: source.capabilities,
      icon: source.icon,
    }
  }

  private sourceSupportsSearch(source: InstalledSourcePackage): boolean {
    return source.capabilities.includes('search')
  }

  private openSourceBrowse(source: InstalledSourcePackage): void {
    if (!source.enabled) {
      return
    }
    this.onOpenSourceCatalog((): void => { RouterHelper.pushSourceBrowse({ source: this.sourceSummary(source) }) })
  }

  private openSourceSearch(source: InstalledSourcePackage): void {
    if (!source.enabled || !this.sourceSupportsSearch(source)) {
      return
    }
    this.onOpenSourceCatalog((): void => { RouterHelper.pushSourceSearch({ source: this.sourceSummary(source) }) })
  }

  private sourceSheetSource(): InstalledSourcePackage | undefined {
    return this.packages.find((source: InstalledSourcePackage): boolean => source.id === this.sourceSheetSourceId)
  }

  private openSourceSheet(source: InstalledSourcePackage, offer?: SourcePackageUpdateCandidate): void {
    if (!this.sourceSheet.canOpen) return
    // A details sheet needs only the selected source's saved settings.
    this.refreshSavedSettingsCounts(source.id)
    this.pendingSourceSheetAction = 'none'
    this.pendingSourceSheetSourceId = ''
    this.sourceSheetRetainedSource = source
    this.installedDetailsIcon = new SourceIdentityIconState()
    this.installedDetailsIcon.uri = source.icon ?? ''
    this.sourceSheetUpdateOffer = offer
    this.sourceSheetSourceId = source.id
    this.installedSourceNavigation.open({ name: SOURCE_DETAILS_HOME, param: new Scroller() })
    this.sourceSheet.open()
    const revision = (this.settingsSourceReloads[source.id] ?? 0) + 1
    this.settingsSourceReloads[source.id] = revision
    void this.reloadInstalledPackageSettings(source, this.settingsReloadRevision, revision)
  }

  private openIndexSheet(): void {
    this.onOpenSubscriptions()
  }

  private requestSourceSheetDismiss(action: SourceManagerPendingAction = 'none', source?: InstalledSourcePackage): void {
    if (!this.sourceSheet.isOpen) return
    this.pendingSourceSheetAction = action
    this.pendingSourceSheetSourceId = source?.id ?? ''
    this.sourceSheet.requestClose()
  }

  private finishSourceSheetDismissal(): void {
    const action = this.pendingSourceSheetAction
    const sourceId = this.pendingSourceSheetSourceId
    this.pendingSourceSheetAction = 'none'
    this.pendingSourceSheetSourceId = ''
    this.sourceSheetSourceId = ''
    this.sourceSheetUpdateOffer = undefined
    this.installedSourceNavigation.reset()
    const source = this.packages.find((item: InstalledSourcePackage): boolean => item.id === sourceId)
    if (action === 'open_browse' && source !== undefined) {
      this.openSourceBrowse(source)
    } else if (action === 'open_search' && source !== undefined) {
      this.openSourceSearch(source)
    } else if (action === 'open_web' && source !== undefined) {
      if (!openSourceWebSession(source.id, sourceDisplayName(source.id, source.name), () => { this.reload() })) {
        this.showToast(t('source_web_not_allowed'))
      }
    } else if (action === 'confirm_remove' && source !== undefined) {
      this.confirmRemovePackage(source)
    } else if (action === 'share_package' && source !== undefined) {
      void this.sharePackage(source.id)
    }
  }

  private async sharePackage(sourceId: string): Promise<void> {
    if (this.sharingSourceId.length > 0) return
    this.sharingSourceId = sourceId
    let controller: systemShare.ShareController | undefined = undefined
    const dismissed = (): void => {
      controller?.off('dismiss', dismissed)
      if (this.packageShareController === controller) {
        this.packageShareController = undefined
        this.sharingSourceId = ''
      }
    }
    try {
      const exported = await prepareInstalledSourcePackageShare(this.context(), sourceId)
      if (!this.settingsRouteActive) {
        this.sharingSourceId = ''
        return
      }
      controller = new systemShare.ShareController(new systemShare.SharedData({
        utd: utd.UniformDataType.FILE, title: exported.fileName, uri: exported.uri,
      }))
      this.packageShareController = controller
      controller.on('dismiss', dismissed)
      await controller.show(this.context(), {
        selectionMode: systemShare.SelectionMode.SINGLE,
        previewMode: systemShare.SharePreviewMode.DEFAULT,
      })
    } catch (_error) {
      controller?.off('dismiss', dismissed)
      this.packageShareController = undefined
      this.sharingSourceId = ''
      DiagnosticLogger.warn('source_package', 'share_failed', 'result=failed')
      if (this.settingsRouteActive) this.showToast(t('source_pkg_share_failed'))
    }
  }

  private openSourceBrowseFromSheet(source: InstalledSourcePackage): void {
    this.requestSourceSheetDismiss('open_browse', source)
  }

  private openSourceSearchFromSheet(source: InstalledSourcePackage): void {
    this.requestSourceSheetDismiss('open_search', source)
  }

  private async openSourceSettingsFromSheet(source: InstalledSourcePackage): Promise<void> {
    if (!this.sourceSettingsSheet.canOpen) return
    let schemaReady = false
    try {
      const result = await loadSourceSettingsDescriptorsAsync(appSourceRuntimeRegistry, source.id)
      if (!this.sourceSheet.isOpen || !this.sourceSettingsSheet.canOpen || this.sourceSheetSourceId !== source.id ||
        !sourceSettingsDescriptorsCurrent(result)) return
      if (!result.ready) throw new Error('source_settings_unavailable')
      if (result.descriptors.length === 0 && !sourceHasAuthentication(source.id)) {
        const snapshot: Record<string, SourceSettingDescriptor[]> = {}
        Object.keys(this.settingsDescriptorSnapshot).forEach((id: string): void => {
          snapshot[id] = this.settingsDescriptorSnapshot[id]
        })
        snapshot[source.id] = []
        this.settingsDescriptorSnapshot = snapshot
        return
      }
      schemaReady = true
      this.openSettings(source, result.descriptors)
      this.pendingSourceSheetAction = 'none'
      this.pendingSourceSheetSourceId = ''
      this.sourceSettingsSheet.open()
    } catch (_error) {
      // A schema failure belongs to this source, never the shared saved file.
      if (schemaReady) {
        this.savedSettingsReadFailed = true
        this.showToast(t('source_pkg_reason_settings_read_failed'))
      } else {
        DiagnosticLogger.warn('source_settings', 'schema_unavailable', 'reason=source_settings_unavailable')
      }
    }
  }

  private finishSourceSettingsSheetDismissal(): void {
    this.closeSettings()
    if (this.settingsRouteActive && this.settingsAuthenticationChanged) this.onSettingsSaved()
    this.settingsAuthenticationChanged = false
    if (this.settingsRouteActive && this.initialSettingsSourceId.length > 0) this.onCloseSettingsRoute()
  }

  private isSourceInstalled(entryId: string): boolean {
    return this.installedPackage(entryId) !== undefined
  }

  private compareVersion(left: string, right: string): number {
    const leftParts = left.split('.')
    const rightParts = right.split('.')
    const count = Math.max(leftParts.length, rightParts.length)
    for (let index = 0; index < count; index += 1) {
      const leftValue = Number.parseInt(leftParts[index] ?? '0')
      const rightValue = Number.parseInt(rightParts[index] ?? '0')
      if (Number.isNaN(leftValue) || Number.isNaN(rightValue)) {
        return left === right ? 0 : left.localeCompare(right)
      }
      if (leftValue !== rightValue) {
        return leftValue > rightValue ? 1 : -1
      }
    }
    return 0
  }

  private entryDeclaresPackageIcon(entry: SourceIndexEntry): boolean {
    return entry.icon.trim().length > 0
  }

  private needsPackageIdentityIconRepair(source: InstalledSourcePackage, entry: SourceIndexEntry): boolean {
    return this.entryDeclaresPackageIcon(entry) && (source.icon?.trim().length ?? 0) === 0
  }

  private updateAvailableFor(source: InstalledSourcePackage, entry: SourceIndexEntry): boolean {
    return this.compareVersion(entry.version, source.version) > 0 || this.needsPackageIdentityIconRepair(source, entry)
  }

  private hasUpdate(entry: SourceIndexEntry): boolean {
    const installed = this.installedPackage(entry.id)
    if (installed === undefined || entry.version.length === 0 || installed.version.length === 0) {
      return false
    }
    return this.updateAvailableFor(installed, entry)
  }

  // Keep the shared filters outside each row's parameter evaluation. Otherwise
  // a count label subscribes to every nested package read in the cross-list scan.
  private get missingIndexPackages(): SourceIndexEntry[] {
    return this.indexEntries.filter((entry: SourceIndexEntry): boolean => this.installedPackage(entry.id) === undefined)
  }

  @Computed
  private get updatableIndexPackages(): SourceIndexEntry[] {
    return this.indexEntries.filter((entry: SourceIndexEntry): boolean => this.hasUpdate(entry))
  }

  private missingIndexEntries(): SourceIndexEntry[] {
    return this.missingIndexPackages
  }

  private updatableIndexEntries(): SourceIndexEntry[] {
    return this.updatableIndexPackages
  }

  private availablePackageUpdates(): SourcePackageUpdateCandidate[] {
    const filters = this.catalogFilters.filtersForCatalog(this.hasAdultSources)
    const candidates: SourcePackageUpdateCandidate[] = []
    const candidateIndexById = new Map<string, number>()
    this.updatableIndexEntries().forEach((entry: SourceIndexEntry): void => {
      candidateIndexById.set(entry.id, candidates.length)
      candidates.push({ entry, indexUrl: entry.repositoryUrl ?? this.sourceIndexUrl.trim() })
    })
    this.packageUpdateStatuses.forEach((status: SourcePackageUpdateStatus): void => {
      const entry = status.remoteEntry
      if (status.status !== 'update' || entry === undefined || status.remoteIndexUrl === undefined) return
      const installed = this.installedPackage(status.sourceId)
      if (installed === undefined || !this.updateAvailableFor(installed, entry)) return
      const index = candidateIndexById.get(entry.id) ?? -1
      const candidate: SourcePackageUpdateCandidate = { entry, indexUrl: status.remoteIndexUrl }
      if (index < 0) {
        candidateIndexById.set(entry.id, candidates.length)
        candidates.push(candidate)
      }
      else if (this.compareVersion(entry.version, candidates[index].entry.version) > 0 ||
        (this.compareVersion(entry.version, candidates[index].entry.version) === 0 &&
          this.entryDeclaresPackageIcon(entry) && !this.entryDeclaresPackageIcon(candidates[index].entry))) {
        candidates[index] = candidate
      }
    })
    // Match the installed-row projection: validate localized metadata once per
    // entry, while preserving the current locale, comparator and source-ID tie.
    const visible = candidates.filter((candidate: SourcePackageUpdateCandidate): boolean => {
      const entry = candidate.entry
      return sourceMatchesCatalogFilters(entry.lang, entry.nsfw, entry.contentRating, filters)
    })
    const locale = this.languageState.effectiveLocale
    const displayNames = new Map<string, string>()
    visible.forEach((candidate: SourcePackageUpdateCandidate): void => {
      const entry = candidate.entry
      displayNames.set(entry.id, resolveSourceLocalizedName(entry.name, entry.localizedNames, locale, entry.presentation))
    })
    const collator = new Intl.Collator('zh-CN')
    return visible.sort((left: SourcePackageUpdateCandidate, right: SourcePackageUpdateCandidate): number =>
      compareSourceNames(displayNames.get(left.entry.id) ?? left.entry.name, left.entry.id,
        displayNames.get(right.entry.id) ?? right.entry.name, right.entry.id, collator))
  }

  private packageListGroups(): SourcePackageListGroups {
    const filters = this.catalogFilters.filtersForCatalog(this.hasAdultSources)
    const locale = this.languageState.effectiveLocale
    const query = this.chrome.search.query.trim()
    const installedQuery = this.chrome.section === 'sources' ? query : ''
    const matchesName = (value: string, id: string, name: string, localizedNames?: Record<string, string>,
      presentation?: SourcePresentation): boolean =>
      value.length === 0 || sourceMatchesCatalogSearch(value, resolveSourceLocalizedName(name, localizedNames, locale, presentation),
        name, localizedNames, id, presentation)
    const allUpdates = this.availablePackageUpdates()
    const updating = new Set<string>(allUpdates.map((candidate: SourcePackageUpdateCandidate): string => candidate.entry.id))
    const updates = allUpdates.filter((candidate: SourcePackageUpdateCandidate): boolean => {
      const entry = candidate.entry
      const installed = this.installedPackage(entry.id)
      return matchesName(installedQuery, entry.id, entry.name, entry.localizedNames, entry.presentation) || (installed !== undefined &&
        matchesName(installedQuery, installed.id, installed.name, installed.localizedNames, installed.presentation))
    })
    return { updates,
      installed: this.packages.filter((source: InstalledSourcePackage): boolean => !updating.has(source.id) &&
        sourceMatchesCatalogFilters(source.lang, source.nsfw, source.contentRating, filters) &&
        matchesName(installedQuery, source.id, source.name, source.localizedNames, source.presentation)) }
  }

  @Computed
  private get listGroups(): SourcePackageListGroups {
    return this.packageListGroups()
  }

  // The unvisited Available tab does not project or mount its rows.
  private get availableLanguageGroups(): SourceLanguageGroup<SourceIndexEntry>[] {
    const filters = this.catalogFilters.filtersForCatalog(this.hasAdultSources)
    const query = this.chrome.section === 'available' ? this.chrome.search.query.trim() : ''
    const locale = this.languageState.effectiveLocale
    const entries = this.missingIndexEntries().filter((entry: SourceIndexEntry): boolean =>
      sourceMatchesCatalogFilters(entry.lang, entry.nsfw, entry.contentRating, filters) &&
      (query.length === 0 || sourceMatchesCatalogSearch(query,
        resolveSourceLocalizedName(entry.name, entry.localizedNames, locale, entry.presentation),
        entry.name, entry.localizedNames, entry.id, entry.presentation)))
    return groupSourcesByLanguage(entries, (entry: SourceIndexEntry): string => entry.lang)
  }

  private get availableManagerRows(): SourceManagerRow[] {
    const rows: SourceManagerRow[] = []
    this.availableLanguageGroups.forEach((group: SourceLanguageGroup<SourceIndexEntry>): void => {
      const cards = group.items.map((offer: SourceIndexEntry): SourceManagerCard => ({ id: offer.id, offer }))
      this.appendManagerRows(rows, 'available:' + group.language, cards,
        sourceLanguageName(group.language) || t('source_catalog_language_unknown'), false, group.language, true)
    })
    return rows
  }

  @Computed
  private get installedManagerRows(): SourceManagerRow[] {
    const rows: SourceManagerRow[] = []
    const updates: SourceManagerCard[] = []
    this.listGroups.updates.forEach((update: SourcePackageUpdateCandidate): void => {
      const installed = this.installedPackage(update.entry.id)
      if (installed !== undefined) updates.push({ id: installed.id, installed, update })
    })
    this.appendManagerRows(rows, 'updates', updates, t('source_pkg_update_available'), true)
    // Reuse Browse's language buckets. The input already uses the same
    // localized-name order, and actionable updates stay in their own section.
    this.installedLanguageGroups.forEach((group: SourceLanguageGroup<InstalledSourcePackage>): void => {
      const cards = group.items.map((installed: InstalledSourcePackage): SourceManagerCard => ({ id: installed.id, installed }))
      this.appendManagerRows(rows, 'installed:' + group.language, cards,
        sourceLanguageName(group.language) || t('source_catalog_language_unknown'), false, group.language)
    })
    return rows
  }

  @Computed
  private get installedLanguageGroups(): SourceLanguageGroup<InstalledSourcePackage>[] {
    return groupSourcesByLanguage(this.listGroups.installed, (source: InstalledSourcePackage): string => source.lang)
  }

  private managerLanguageExpanded(language: string, available: boolean): boolean | undefined {
    const query = this.chrome.section === (available ? 'available' : 'sources') ? this.chrome.search.query : ''
    return this.catalogFilters.languageGroupExpanded(language, query, available)
  }

  private toggleManagerLanguage(section: string, language: string, available: boolean, count: number, headerBottom?: number): void {
    const expanded = this.managerLanguageExpanded(language, available)
    if (expanded === undefined) return
    this.languageMotion.run(this.getUIContext(), section, expanded,
      Math.ceil(count / WIDE_PAIR_SIZE), headerBottom, this.usesWideSourceRows ? 1 : WIDE_PAIR_SIZE)
    void this.catalogFilters.toggleLanguageGroup(language, available).catch((): void => {
      DiagnosticLogger.warn('source_package_manager_page', 'save_language_disclosure', 'Could not save language group state')
    })
  }

  private appendManagerRows(rows: SourceManagerRow[], section: string, cards: SourceManagerCard[],
    title: string, updateHeader: boolean = false, language?: string, available: boolean = false): void {
    if (cards.length === 0) return
    const sectionSpace = rows.length === 0 ? 0 : ThemeConstants.SPACE_MD
    const disclosureRows: SourceManagerRow[] | undefined = this.languageMotion.section === section ? [] : undefined
    rows.push({ key: section + ':header', section, title, updateHeader, language,
      count: cards.length, index: 0, cards: [], leadingSpace: sectionSpace, first: false, last: false, disclosureRows,
      sourceIds: language === undefined ? undefined : cards.map((card: SourceManagerCard): string => card.id) })
    const cardRows = disclosureRows ?? rows
    const count = Math.ceil(cards.length / WIDE_PAIR_SIZE)
    const visibleCount = language === undefined ? count : this.languageMotion.rowLimit(section,
      this.managerLanguageExpanded(language, available) !== false, count)
    for (let index = 0; index < visibleCount; index++) {
      const pair = cards.slice(index * WIDE_PAIR_SIZE, (index + 1) * WIDE_PAIR_SIZE)
      const first = index === 0
      cardRows.push({ key: section + ':' + pair.map((card: SourceManagerCard): string => card.id).join('|'),
        section, language, count: cards.length, index,
        cards: pair, first, last: index + 1 >= count,
        leadingSpace: first ? ThemeConstants.SPACE_XS : 0 })
    }
  }

  @Computed
  private get selectableSourceCards(): SourceManagerCard[] {
    // A collapsed language still participates in select-all. Build that
    // projection only for selection, independently of mounted list rows.
    if (!this.chrome.selecting) return []
    if (this.chrome.section === 'available') {
      const cards: SourceManagerCard[] = []
      this.availableLanguageGroups.forEach((group: SourceLanguageGroup<SourceIndexEntry>): void => {
        group.items.forEach((offer: SourceIndexEntry): void => { cards.push({ id: offer.id, offer }) })
      })
      return cards
    }
    if (this.chrome.section !== 'sources') return []
    const cards = this.listGroups.installed.map((installed: InstalledSourcePackage): SourceManagerCard => ({
      id: installed.id, installed,
    }))
    this.listGroups.updates.forEach((update: SourcePackageUpdateCandidate): void => {
      const installed = this.installedPackage(update.entry.id)
      if (installed !== undefined) cards.push({ id: installed.id, installed, update })
    })
    return cards
  }

  @Computed
  private get selectableSourceIds(): string[] {
    return this.selectableSourceCards.map((card: SourceManagerCard): string => card.id)
  }

  @Monitor('selectableSourceIds', 'chrome.selecting', 'chrome.selectedSourceIds')
  private reconcileSourceSelection(): void {
    if (!this.chrome.selecting) return
    const ids = this.selectableSourceIds
    const selected = this.chrome.selectedSourceIds
    const kept = ids.filter((id: string): boolean => selected.has(id))
    if (kept.length !== selected.size) this.chrome.selectedSourceIds = new Set(kept)
    this.chrome.allSourcesSelected = kept.length > 0 && kept.length === ids.length
  }

  private beginSourceSelection(id?: string): void {
    if (this.recoverySourceId.length > 0 || this.initialSettingsSourceId.length > 0 ||
      this.chrome.section === 'plugins' || this.batch.action !== undefined) return
    if (!this.chrome.selecting) {
      this.chrome.selecting = true
      if (id !== undefined) {
        this.chrome.selectedSourceIds = new Set([id])
        playLongPressHaptic()
      }
    }
  }

  private allSourceIdsSelected(ids: string[]): boolean {
    return ids.length > 0 && ids.every((id: string): boolean => this.chrome.selectedSourceIds.has(id))
  }

  private toggleSourceSelection(ids: string[]): void {
    if (!this.chrome.selecting || this.batch.action !== undefined || ids.length === 0) return
    const selected = new Set(this.chrome.selectedSourceIds)
    const clear = this.allSourceIdsSelected(ids)
    ids.forEach((id: string): void => {
      if (clear) selected.delete(id)
      else selected.add(id)
    })
    this.chrome.selectedSourceIds = selected
  }

  private isBatchEligible(card: SourceManagerCard, action: SourcePackageBatchAction): boolean {
    if (this.packageInstallPending(card.id)) return false
    if (action === 'install') {
      return card.offer !== undefined && isSourcePackageMinAppVersionSatisfied(card.offer.minAppVersion)
    }
    if (card.installed === undefined) return false
    if (action === 'update') {
      return card.update !== undefined && isSourcePackageMinAppVersionSatisfied(card.update.entry.minAppVersion)
    }
    if (action === 'enable') return !card.installed.enabled
    if (action === 'disable') return card.installed.enabled
    return true
  }

  private selectedBatchTargets(action: SourcePackageBatchAction): SourceManagerCard[] {
    return this.selectableSourceCards.filter((card: SourceManagerCard): boolean =>
      this.chrome.selectedSourceIds.has(card.id) && this.isBatchEligible(card, action))
  }

  private batchActionLabel(action: SourcePackageBatchAction): string {
    switch (action) {
      case 'install': return t('source_pkg_install')
      case 'update': return t('source_pkg_action_update')
      case 'enable': return t('source_pkg_enable')
      case 'disable': return t('source_pkg_disable')
      case 'delete': return t('source_pkg_delete')
    }
  }

  private batchTargetName(card: SourceManagerCard): string {
    return card.offer !== undefined ? this.indexDisplayName(card.offer) :
      sourceDisplayName(card.id, card.installed?.name ?? card.id)
  }

  private requestSelectedBatch(action: SourcePackageBatchAction): void {
    if (this.batch.action !== undefined || this.busy || this.localImport.busy) return
    const targets = this.selectedBatchTargets(action)
    if (targets.length === 0) return
    this.requestBatch(action, targets, this.chrome.selectedSourceIds.size)
  }

  private requestBatch(action: SourcePackageBatchAction, targets: SourceManagerCard[], selected: number): void {
    if (action !== 'delete') {
      void this.runSourceBatch(action, targets, selected)
      return
    }
    const preview = targets.slice(0, BATCH_DELETE_PREVIEW_LIMIT)
      .map((card: SourceManagerCard): string => this.batchTargetName(card)).join('\n')
    const remaining = targets.length - BATCH_DELETE_PREVIEW_LIMIT
    const names = remaining > 0 ? preview + '\n' + tf('source_pkg_batch_more_sources', remaining) : preview
    this.getUIContext().showAlertDialog(komaAlertOptions({
      title: tf('source_pkg_batch_delete_title', targets.length),
      message: names + '\n\n' + t('source_pkg_batch_delete_message'),
      primaryButton: { value: t('common_cancel'), action: () => {} },
      secondaryButton: { value: t('source_pkg_delete'), fontColor: ThemeConstants.DANGER,
        action: () => { void this.runSourceBatch('delete', targets, selected) } },
    }))
  }

  private presentBatchResult(): void {
    const result = this.batch.result
    if (result === undefined) return
    if (result.failures.length > 0 || result.refreshFailed) {
      this.batchResultSheet.open()
      return
    }
    const message = tf('source_pkg_batch_success_' + result.action, result.succeeded)
    this.showToast(result.skipped > 0 ? message + ' · ' + tf('source_pkg_batch_skipped', result.skipped) : message)
  }

  private retrySourceBatch(): void {
    const result = this.batch.result
    if (result === undefined || this.batch.action !== undefined || this.busy || this.localImport.busy) return
    const ids = new Set(result.failures.map((failure: SourcePackageBatchFailure): string => failure.id))
    const targets: SourceManagerCard[] = []
    if (result.action === 'install') {
      this.indexEntries.forEach((offer: SourceIndexEntry): void => {
        if (ids.has(offer.id)) targets.push({ id: offer.id, offer })
      })
    } else {
      const updates = new Map<string, SourcePackageUpdateCandidate>()
      if (result.action === 'update') {
        this.availablePackageUpdates().forEach((update: SourcePackageUpdateCandidate): void => {
          if (ids.has(update.entry.id)) updates.set(update.entry.id, update)
        })
      }
      ids.forEach((id: string): void => {
        const installed = getInstalledSourcePackage(id)
        if (installed !== undefined) targets.push({ id, installed, update: updates.get(id) })
      })
    }
    const eligible = targets.filter((card: SourceManagerCard): boolean => this.isBatchEligible(card, result.action))
    if (eligible.length > 0) this.requestBatch(result.action, eligible, ids.size)
    else this.showToast(t('source_pkg_batch_no_targets'))
  }

  private async runSourceBatch(action: SourcePackageBatchAction, targets: SourceManagerCard[], selected: number): Promise<void> {
    if (this.batch.action !== undefined || this.busy || this.localImport.busy) return
    this.batch.completed = 0
    this.batch.total = targets.length
    this.batch.action = action
    this.chrome.exitSourceSelection()
    const failures: SourcePackageBatchFailure[] = []
    const changed: InstalledSourcePackage[] = []
    const removed: string[] = []
    let succeeded = 0
    let refreshFailed = false
    const fail = (card: SourceManagerCard, reason: string): void => {
      failures.push({ id: card.id, name: this.batchTargetName(card), reason })
    }
    const current = targets.filter((card: SourceManagerCard): boolean => {
      if (this.packageInstallPending(card.id)) return false
      const live = getInstalledSourcePackage(card.id)
      if (action === 'install') return live === undefined
      if (live === undefined) return false
      if (action === 'update') return card.update !== undefined && this.updateAvailableFor(live, card.update.entry)
      if (action === 'enable' || action === 'disable') return live.enabled !== (action === 'enable')
      return true
    })
    this.batch.completed = targets.length - current.length
    try {
      if (action === 'enable' || action === 'disable') {
        const result = setSourcesEnabled(this.context(), current.map((card: SourceManagerCard): string => card.id),
          action === 'enable')
        const ids = new Set(result.changed)
        const failed = new Set(result.failed)
        current.forEach((card: SourceManagerCard): void => {
          if (failed.has(card.id)) fail(card, t('source_pkg_unavailable'))
          if (ids.has(card.id)) {
            succeeded++
            const live = getInstalledSourcePackage(card.id)
            if (live !== undefined) changed.push(live)
            else refreshFailed = true
          }
        })
      } else if (action === 'delete') {
        const names = new Map<string, string>()
        current.forEach((card: SourceManagerCard): void => { names.set(card.id, this.batchTargetName(card)) })
        if (names.size > 0) this.onBeforeBatchRemove(names)
        for (const card of current) {
          try {
            if (await remove(this.context(), card.id)) {
              succeeded++
              removed.push(card.id)
            }
          } catch (_error) {
            fail(card, this.sourceReasonText('unknown'))
          } finally {
            this.batch.completed++
          }
        }
      } else {
        // The existing queue caps preparation at two and deduplicates IDs.
        // A failed item is recorded independently; it cannot stop later items.
        await Promise.all(current.map(async (card: SourceManagerCard): Promise<void> => {
          try {
            const entry = card.offer ?? card.update!.entry
            const url = entry.repositoryUrl ?? card.update?.indexUrl ?? this.sourceIndexUrl.trim()
            const result = await this.sourceIndexService.installPackage(url, entry, true)
            if (result.actualEntry !== undefined) this.adoptRecoveredInstall(result, entry)
            if (result.ok) {
              succeeded++
              const live = getInstalledSourcePackage(card.id)
              if (live !== undefined) changed.push(live)
              refreshFailed = refreshFailed || live === undefined || result.install?.refreshFailed === true
            } else {
              fail(card, this.sourceReasonText(result.reasonCode, result.requiredAppVersion))
            }
          } catch (error) {
            fail(card, this.sourceReasonText(this.packageInstallFailureReason(error as Error)))
          } finally {
            this.batch.completed++
          }
        }))
      }
    } catch (_error) {
      current.forEach((card: SourceManagerCard): void => { fail(card, this.sourceReasonText('unknown')) })
    } finally {
      this.batch.completed = targets.length
      this.batch.result = { action, succeeded, skipped: selected - succeeded - failures.length, failures, refreshFailed }
      this.batch.action = undefined
    }
    this.managerCache.recordPackageChanges(changed, removed)
    if (this.settingsRouteActive) {
      this.restoreDisplayCache()
      if (this.chrome.section !== 'plugins') this.presentBatchResult()
    }
  }

  // These are read by the manual update controls. Eager computation also
  // re-counts the entire catalog on pages without the installed header.
  private get checkedUpdateStatuses(): SourcePackageUpdateStatus[] {
    const filters = this.catalogFilters.filtersForCatalog(this.hasAdultSources)
    return this.packageUpdateStatuses.filter((status: SourcePackageUpdateStatus): boolean => {
      const entry = status.remoteEntry
      const installed = this.installedPackage(status.sourceId)
      return status.status === 'update' && entry !== undefined && status.remoteIndexUrl !== undefined &&
        installed !== undefined && this.updateAvailableFor(installed, entry) &&
        sourceMatchesCatalogFilters(entry.lang, entry.nsfw, entry.contentRating, filters)
    })
  }

  private get displayedStatusText(): string {
    void this.managerCache.revision
    return this.managerCache.visibleCheckSummary(this.statusText, this.catalogFilters.filtersForCatalog(this.hasAdultSources))
  }

  private sourceIndexBatchBusy(): boolean {
    return this.indexInstallBusy || this.indexFetchBusy || this.busy || this.updateCheckBusy || this.batch.action !== undefined ||
      this.packageInstallTasks.pendingIds.length > 0 || this.updateInstallSourceId.length > 0
  }

  private packageActivityText(): string {
    const runningId = this.packageInstallTasks.runningId
    if (runningId.length > 0) {
      const installed = this.installedPackage(runningId)
      if (installed !== undefined) {
        return tf('source_pkg_update_running', sourceDisplayName(installed.id, installed.name))
      }
      const entry = this.indexEntries.find((item: SourceIndexEntry): boolean => item.id === runningId)
      if (entry !== undefined) return tf('source_pkg_install_running', this.indexDisplayName(entry))
    }
    return this.displayedStatusText.length > 0 ? this.displayedStatusText : t('source_pkg_manual_check_notice')
  }

  private sourceIndexSummaryText(): string {
    const url = this.sourceIndexUrl.trim()
    return url.length > 0 ? url : t('source_pkg_boundary_notice')
  }

  private updateStatus(sourceId: string): SourcePackageUpdateStatus {
    const status = this.packageUpdateStatuses.find((item: SourcePackageUpdateStatus): boolean => item.sourceId === sourceId)
    if (status !== undefined) {
      return status
    }
    return { sourceId, status: 'unknown' }
  }

  private refreshDiagnostics(source: InstalledSourcePackage): void {
    console.info('[SourceRuntimeDiagnostics] step=refresh id=' + source.id)
    this.reload()
  }

  private setUpdateStatus(nextStatus: SourcePackageUpdateStatus): void {
    const next: SourcePackageUpdateStatus[] = []
    let replaced = false
    this.packageUpdateStatuses.forEach((item: SourcePackageUpdateStatus) => {
      if (item.sourceId === nextStatus.sourceId) {
        next.push(nextStatus)
        replaced = true
      } else {
        next.push(item)
      }
    })
    if (!replaced) {
      next.push(nextStatus)
    }
    this.packageUpdateStatuses = next
  }

  private clearUpdateStatus(sourceId: string): void {
    this.packageUpdateStatuses = this.packageUpdateStatuses.filter((item: SourcePackageUpdateStatus): boolean => item.sourceId !== sourceId)
  }

  private refreshSavedSettingsCounts(sourceId?: string): void {
    try {
      const counts: Record<string, number> = {}
      if (sourceId === undefined) {
        const saved = appSourceSettingsStore.exportAll()
        Object.keys(saved).forEach((id: string): void => { counts[id] = Object.keys(saved[id]).length })
      } else {
        Object.keys(this.savedSettingCounts).forEach((id: string): void => { counts[id] = this.savedSettingCounts[id] })
        counts[sourceId] = Object.keys(appSourceSettingsStore.loadForSource(sourceId)).length
      }
      this.savedSettingCounts = counts
      this.savedSettingsReadFailed = false
    } catch (_error) {
      // Keep file IO out of Builders and never present a failed read as zero.
      this.savedSettingsReadFailed = true
    }
  }

  private savedSettingsCount(sourceId: string): number {
    return this.savedSettingCounts[sourceId] ?? 0
  }

  private diagnosticsSettingCounts(sourceId: string): SourceDiagnosticsSettingCounts {
    const descriptors = this.settingsDescriptorSnapshot[sourceId] ?? []
    const counts: SourceDiagnosticsSettingCounts = {
      total: descriptors.length,
      editable: descriptors.filter((descriptor: SourceSettingDescriptor): boolean => descriptor.supported && !descriptor.sensitive).length,
      sensitive: descriptors.filter((descriptor: SourceSettingDescriptor): boolean => descriptor.sensitive).length,
      saved: this.savedSettingsCount(sourceId),
    }
    return counts
  }

  private settingsValidationStatus(sourceId: string): SourceSettingsValidationStatus {
    const status = this.settingsValidationStatuses.find((item: SourceSettingsValidationStatus): boolean => item.sourceId === sourceId)
    if (status !== undefined) {
      return status
    }
    return {
      sourceId,
      status: 'unknown',
      savedCount: this.savedSettingsCount(sourceId),
    }
  }

  private setSettingsValidationStatus(nextStatus: SourceSettingsValidationStatus): void {
    const next: SourceSettingsValidationStatus[] = []
    let replaced = false
    this.settingsValidationStatuses.forEach((item: SourceSettingsValidationStatus) => {
      if (item.sourceId === nextStatus.sourceId) {
        next.push(nextStatus)
        replaced = true
      } else {
        next.push(item)
      }
    })
    if (!replaced) {
      next.push(nextStatus)
    }
    this.settingsValidationStatuses = next
  }

  private clearSettingsValidationStatus(sourceId: string): void {
    this.settingsValidationStatuses = this.settingsValidationStatuses.filter((item: SourceSettingsValidationStatus): boolean => item.sourceId !== sourceId)
  }

  private updateStatusText(source: InstalledSourcePackage): string {
    const status = this.updateStatus(source.id)
    switch (status.status) {
      case 'checking':
        return t('source_pkg_update_status_checking')
      case 'latest':
        return tf('source_pkg_update_status_latest', status.localVersion ?? source.version)
      case 'update':
        return tf('source_pkg_update_status_available', status.localVersion ?? source.version, status.remoteVersion ?? '')
      case 'missing':
        return t('source_pkg_update_status_missing')
      case 'incomplete':
        return ''
      case 'failed':
        return tf('source_pkg_update_status_failed', this.sourceRedactedReasonText(status.reasonCode))
      case 'unknown':
      default:
        return t('source_pkg_update_status_unknown')
    }
  }

  private updateStatusColor(source: InstalledSourcePackage): ResourceColor {
    const status = this.updateStatus(source.id)
    switch (status.status) {
      case 'update':
        return $r('app.color.koma_accent')
      case 'failed':
        return $r('app.color.koma_danger')
      case 'checking':
      case 'latest':
      case 'missing':
      case 'unknown':
      default:
        return $r('app.color.koma_text_secondary')
    }
  }

  private packageInstallPending(sourceId: string): boolean {
    return this.packageInstallTasks.stateFor(sourceId).phase !== 'idle'
  }

  private packageActionLabel(sourceId: string, update: boolean): string {
    // Aggregate queue fields belong to the activity summary. A row observes
    // only its stable per-source projection, so another install cannot dirty it.
    const phase = this.packageInstallTasks.stateFor(sourceId).phase
    if (phase !== 'idle') {
      return phase === 'running'
        ? t(update ? 'source_pkg_action_updating' : 'source_pkg_installing') : t('source_pkg_action_queued')
    }
    return t(update ? 'source_pkg_action_update' : 'source_pkg_install')
  }

  // The install queue still owns each task. Collect only the outcomes of
  // updates started here so that a batch reports once after its last task.
  private async updateAllAvailablePackages(): Promise<void> {
    if (this.busy || this.batch.action !== undefined) return
    const updates: Promise<boolean | 'refresh_failed' | undefined>[] = []
    for (const candidate of this.availablePackageUpdates()) {
      const source = this.installedPackage(candidate.entry.id)
      if (source !== undefined && !this.packageInstallPending(source.id)) {
        updates.push(this.updateInstalledPackage(source, candidate, false))
      }
    }
    if (updates.length === 0) return

    const outcomes = await Promise.all(updates)
    let updated = 0
    let failed = 0
    let refreshFailed = false
    for (const outcome of outcomes) {
      if (outcome === true || outcome === 'refresh_failed') updated += 1
      if (outcome === 'refresh_failed') refreshFailed = true
      if (outcome === false) failed += 1
    }
    this.statusText = tf('source_pkg_batch_update_done', updated, failed, outcomes.length - updated - failed)
    if (refreshFailed) this.statusText += ' · ' + t('source_pkg_committed_refresh_failed')
    this.showToast(this.statusText)
  }

  private updateActionLabel(sourceId: string): string {
    return this.packageActionLabel(sourceId, true)
  }

  private updateEntry(sourceId: string): SourceIndexEntry | undefined {
    const status = this.updateStatus(sourceId)
    return status.status === 'update' ? status.remoteEntry : undefined
  }

  private updateIndexUrl(sourceId: string): string {
    const status = this.updateStatus(sourceId)
    return status.status === 'update' && status.remoteIndexUrl !== undefined ? status.remoteIndexUrl : ''
  }

  private changelogCandidate(entry: SourceIndexEntry | undefined, indexUrl: string): SourcePackageUpdateCandidate | undefined {
    if (entry?.changelog === undefined || !hasSourceReleaseNotes(entry.changelog, entry.version)) return undefined
    const url = entry.repositoryUrl ?? indexUrl.trim()
    return url.length > 0 ? { entry, indexUrl: url } : undefined
  }

  private installedChangelogCandidate(sourceId: string): SourcePackageUpdateCandidate | undefined {
    // The update card and its log refer to the same subscription and release.
    // Other installed sources can still read the history from the catalog.
    const offer = this.sourceSheetUpdateOffer
    if (offer !== undefined) return this.changelogCandidate(offer.entry, offer.indexUrl)
    const status = this.updateStatus(sourceId)
    if (status.status === 'update' && status.remoteEntry !== undefined) {
      return this.changelogCandidate(status.remoteEntry, status.remoteIndexUrl ?? '')
    }
    const entry = this.indexEntries.find((item: SourceIndexEntry): boolean => item.id === sourceId)
    if (entry !== undefined) return this.changelogCandidate(entry, this.sourceIndexUrl)
    return this.changelogCandidate(status.remoteEntry, status.remoteIndexUrl ?? '')
  }

  private sourceIndexUrlsForUpdate(activeUrl: string): string[] {
    const urls: string[] = []
    const normalizedActiveUrl = activeUrl.trim()
    if (normalizedActiveUrl.length > 0) {
      urls.push(normalizedActiveUrl)
    }
    this.sourceIndexRepositories.forEach((repository: SourceIndexRepository) => {
      const repositoryUrl = repository.url.trim()
      if (repositoryUrl.length > 0 && urls.indexOf(repositoryUrl) < 0) {
        urls.push(repositoryUrl)
      }
    })
    return urls
  }

  private sourceIndexFailureReason(error: Object): string {
    return (error as Error)?.message?.startsWith('source_index_preferences_') ? 'unknown' : 'network_error'
  }

  private packageInstallFailureReason(error: Error): string {
    return error.message?.startsWith('source_index_preferences_') ? 'subscription_read_failed' : 'unknown'
  }

  private refreshCommittedPackage(sourceId?: string, publish?: (source: InstalledSourcePackage) => void): boolean {
    try {
      if (sourceId === undefined) {
        this.reload()
      } else {
        const source = this.refreshInstalledPackage(sourceId)
        if (source === undefined) return false
        publish?.(source)
      }
      return true
    } catch (error) {
      DiagnosticLogger.exception('source_package_manager_page', 'install_refresh_failed', error as Error)
      return false
    }
  }

  private adoptRecoveredInstall(result: SourceIndexInstallResult, selected: SourceIndexEntry): boolean {
    const entry = result.actualEntry
    const indexUrl = result.actualIndexUrl
    if (entry === undefined || indexUrl === undefined ||
      !this.managerCache.recordInstallSelection(entry, selected, indexUrl)) return false
    this.indexEntries = this.indexEntries.map((item: SourceIndexEntry): SourceIndexEntry =>
      item.id === selected.id && resolveIndexDocumentUrl(item.repositoryUrl ?? this.displayedIndexUrl) === indexUrl &&
      item.version === selected.version && item.pkg === selected.pkg && item.sha256 === selected.sha256 ? entry : item)
    return true
  }

  private setSavedIndexFailure(indexUrl: string, reason?: string): void {
    if (this.sourceIndexFailures[indexUrl] === reason) return
    const next: Record<string, string> = {}
    Object.keys(this.sourceIndexFailures).forEach((key: string): void => {
      if (key !== indexUrl) next[key] = this.sourceIndexFailures[key]
    })
    if (reason !== undefined) next[indexUrl] = reason
    this.sourceIndexFailures = next
  }

  private savedIndexSubtitle(repository: SourceIndexRepository): string {
    const current = repository.url === this.sourceIndexUrl.trim() ? t('source_pkg_current_index') : ''
    const reason = this.sourceIndexFailures[repository.url]
    if (reason === undefined) return current
    const failure = tf('source_pkg_check_failed', this.sourceRedactedReasonText(reason))
    return current.length > 0 ? current + ' · ' + failure : failure
  }

  private async currentIndexUrlOrPrompt(notify: boolean = true): Promise<string> {
    let url = this.sourceIndexUrl.trim()
    if (url.length === 0) {
      try {
        const saved = await this.sourceIndexService.loadSavedUrl()
        if (saved.length > 0) {
          this.setSourceIndexUrl(saved)
          url = saved
        }
      } catch (_error) {
        this.indexStatusText = tf('source_pkg_index_load_failed', this.sourceReasonText('unknown'))
        this.statusText = this.indexStatusText
        if (notify) this.showToast(this.indexStatusText)
        return ''
      }
    }
    if (url.length === 0) {
      this.statusText = t('source_pkg_prompt_index_url')
      this.indexStatusText = t('source_pkg_prompt_index_url')
      if (notify) this.showToast(t('source_pkg_prompt_index_url'))
    }
    return url
  }

  private async checkInstalledUpdates(): Promise<void> {
    if (this.updateCheckBusy || this.indexFetchBusy) return
    const url = await this.currentIndexUrlOrPrompt()
    if (url.length === 0) return
    this.retainDisplayCache(true)
    this.updateCheckBusy = true
    this.statusText = t('source_pkg_check_updates_running')
    try {
      await this.managerCache.check(this.context(), url)
      if (this.settingsRouteActive) {
        if (this.sourceIndexUrl.trim() === url && this.managerCache.sourceIndexUrl === url) this.sourceIndexUrlEdited = false
        this.restoreDisplayCache()
      }
    } finally {
      this.updateCheckBusy = false
    }
  }

  private async updateInstalledPackage(source: InstalledSourcePackage, candidate?: SourcePackageUpdateCandidate,
    notify: boolean = true): Promise<boolean | 'refresh_failed' | undefined> {
    if (this.packageInstallPending(source.id) || this.packageInstallAdmissionBlocked()) {
      return undefined
    }
    const selectedEntry = candidate?.entry ?? this.updateEntry(source.id)
    if (selectedEntry === undefined) {
      return undefined
    }
    let entry: SourceIndexEntry = selectedEntry
    let url = candidate?.indexUrl ?? this.updateIndexUrl(source.id)
    if (url.length === 0) {
      url = await this.currentIndexUrlOrPrompt(notify)
    }
    if (url.length === 0) {
      return undefined
    }
    console.info('[SourcePackageUpdate] step=install_requested id=' + source.id)
    try {
      const result: SourceIndexInstallResult = await this.sourceIndexService.installPackage(entry.repositoryUrl ?? url, entry, true)
      if (result.actualEntry !== undefined && this.adoptRecoveredInstall(result, entry)) {
        entry = result.actualEntry
        url = result.actualIndexUrl ?? url
      }
      if (result.ok) {
        const refreshed = this.refreshCommittedPackage(source.id, (installed: InstalledSourcePackage): void => this.setUpdateStatus({
          sourceId: source.id,
          status: 'latest',
          remoteEntry: entry,
          remoteIndexUrl: url,
          remoteVersion: entry.version,
          localVersion: installed.version,
        })) && result.install?.refreshFailed !== true
        this.statusText = refreshed ? tf('source_pkg_update_done', sourceDisplayName(source.id, source.name)) :
          t('source_pkg_committed_refresh_failed')
        if (notify) this.showToast(refreshed ? t('source_pkg_toast_updated') : this.statusText)
        console.info('[SourcePackageUpdate] step=install_done id=' + source.id)
        return refreshed ? true : 'refresh_failed'
      } else {
        this.setUpdateStatus({
          sourceId: source.id,
          status: 'failed',
          remoteEntry: entry,
          remoteIndexUrl: url,
          remoteVersion: entry.version,
          localVersion: source.version,
          reasonCode: result.reasonCode,
          requiredAppVersion: result.requiredAppVersion,
        })
        const reason = this.sourceRedactedReasonText(result.reasonCode, result.requiredAppVersion)
        this.statusText = tf('source_pkg_update_failed', reason)
        if (notify) this.showToast(this.statusText)
        DiagnosticLogger.error('source_package_manager_page', 'install_failed', '[SourcePackageUpdate] step=install_failed id=' + source.id + ' reason=' + (result.reasonCode ?? 'unknown'))
        return false
      }
    } catch (error) {
      const reason = this.packageInstallFailureReason(error as Error)
      this.setUpdateStatus({
        sourceId: source.id,
        status: 'failed',
        remoteEntry: entry,
        remoteIndexUrl: url,
        remoteVersion: entry.version,
        localVersion: source.version,
        reasonCode: reason,
      })
      this.statusText = tf('source_pkg_update_failed', this.sourceRedactedReasonText(reason))
      if (notify) this.showToast(this.statusText)
      DiagnosticLogger.error('source_package_manager_page', 'install_failed', '[SourcePackageUpdate] step=install_failed id=' + source.id + ' reason=' + reason)
      return false
    }
  }

  private indexVersionText(entry: SourceIndexEntry): string {
    const installed = this.installedPackage(entry.id)
    if (installed === undefined || this.compareVersion(installed.version, entry.version) === 0) {
      return 'v' + entry.version
    }
    return tf('source_pkg_index_version_installed', installed.version, entry.version)
  }

  private sourceReasonText(reasonCode: string | undefined, requiredAppVersion?: string): string {
    const code = reasonCode ?? 'unknown'
    switch (code) {
      case 'subscription_unavailable':
        return t('source_subscription_unavailable')
      case 'invalid_url':
        return t('source_pkg_reason_invalid_url')
      case 'network_error':
        return t('source_pkg_reason_network_error')
      case 'http_error':
        return t('source_pkg_reason_http_error')
      case 'download_timeout':
        return t('source_pkg_reason_download_timeout')
      case 'package_too_large':
        return t('source_pkg_reason_package_too_large')
      case 'subscription_read_failed':
        return t('source_catalog_subscription_read_failed')
      case 'invalid_index_format':
        return t('source_pkg_reason_invalid_index_format')
      case 'invalid_json':
        return t('source_pkg_reason_invalid_json')
      case 'invalid_pkg_url':
        return t('source_pkg_reason_invalid_pkg_url')
      case 'app_version_unsupported':
        return requiredAppVersion ? tf('source_pkg_reason_min_app_version', requiredAppVersion)
          : t('source_pkg_reason_app_version_unsupported')
      case 'invalid_response':
        return t('source_pkg_reason_invalid_response')
      case 'empty_package':
        return t('source_pkg_reason_empty_package')
      case 'checksum_mismatch':
        return t('source_pkg_reason_checksum_mismatch')
      case 'network_not_allowed':
        return t('source_pkg_reason_network_not_allowed')
      case 'unsafe_archive_entry':
        return t('source_pkg_reason_unsafe_archive_entry')
      case 'invalid_archive':
        return t('source_pkg_reason_invalid_archive')
      case 'missing_icon':
        return t('source_pkg_reason_missing_icon')
      case 'invalid_icon':
        return t('source_pkg_reason_invalid_icon')
      case 'missing_manifest':
        return t('source_pkg_reason_missing_manifest')
      case 'missing_wasm':
        return t('source_pkg_reason_missing_wasm')
      case 'manifest_invalid':
        return t('source_pkg_reason_manifest_invalid')
      case 'validation_failed':
        return t('source_pkg_reason_validation_failed')
      case 'register_failed':
        return t('source_pkg_reason_register_failed')
      case 'import_failed':
        return t('source_pkg_reason_import_failed')
      case 'duplicate_source_id':
        return t('source_pkg_reason_duplicate_source_id')
      case 'missing_source_id':
        return t('source_pkg_reason_missing_source_id')
      case 'source_id_not_registered':
        return t('source_pkg_reason_source_id_not_registered')
      case 'source_disabled':
        return t('source_pkg_reason_source_disabled')
      case 'source_id_mismatch':
        return t('source_pkg_reason_source_id_mismatch')
      case 'malformed_json':
        return t('source_pkg_reason_malformed_json')
      case 'missing_or_invalid_operation':
        return t('source_pkg_reason_missing_or_invalid_operation')
      case 'request_too_large':
        return t('source_pkg_reason_request_too_large')
      case 'result_too_large':
        return t('source_pkg_reason_result_too_large')
      case 'malformed_result':
        return t('source_pkg_reason_malformed_result')
      case 'cancelled':
        return t('source_pkg_reason_cancelled')
      case 'timeout':
        return t('source_pkg_reason_timeout')
      case 'smoke_failed':
        return t('source_pkg_reason_smoke_failed')
      case 'missing_response':
        return t('source_pkg_reason_missing_response')
      case 'runtime_response_not_ok':
        return t('source_pkg_reason_runtime_response_not_ok')
      case 'settings_read_failed':
        return t('source_pkg_reason_settings_read_failed')
      case 'settings_validation_failed':
        return t('source_pkg_reason_runtime_response_not_ok')
      case 'ok':
        return t('source_pkg_reason_ok')
      case 'unknown':
        return t('source_pkg_reason_unknown')
      default:
        return tf('source_pkg_reason_code', code)
    }
  }

  private sourceRedactedReasonText(reasonCode: string | undefined, requiredAppVersion?: string): string {
    const code = reasonCode ?? 'unknown'
    switch (code) {
      case 'invalid_url':
      case 'network_error':
      case 'http_error':
      case 'download_timeout':
      case 'package_too_large':
      case 'subscription_read_failed':
      case 'subscription_unavailable':
      case 'invalid_index_format':
      case 'invalid_json':
      case 'invalid_pkg_url':
      case 'app_version_unsupported':
      case 'invalid_response':
      case 'empty_package':
      case 'checksum_mismatch':
      case 'network_not_allowed':
      case 'unsafe_archive_entry':
      case 'invalid_archive':
      case 'invalid_icon':
      case 'missing_manifest':
      case 'missing_wasm':
      case 'manifest_invalid':
      case 'validation_failed':
      case 'register_failed':
      case 'import_failed':
      case 'duplicate_source_id':
      case 'missing_source_id':
      case 'source_id_not_registered':
      case 'source_id_mismatch':
      case 'malformed_json':
      case 'missing_or_invalid_operation':
      case 'request_too_large':
      case 'result_too_large':
      case 'malformed_result':
      case 'cancelled':
      case 'timeout':
      case 'smoke_failed':
      case 'missing_response':
      case 'runtime_response_not_ok':
      case 'settings_validation_failed':
      case 'settings_read_failed':
      case 'ok':
      case 'unknown':
        return this.sourceReasonText(code, requiredAppVersion)
      default:
        return t('source_pkg_reason_redacted')
    }
  }

  private showToast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast(komaToastOptions({ message }))
    } catch (_err) {
    }
  }

  private async importPackage(): Promise<void> {
    if (this.busy || this.localImport.busy || this.batch.action !== undefined) {
      return
    }
    this.importingLocalArchive = true
    this.busy = true
    try {
      if (!await requireSourceUseNotice(this.getUIContext(), this.context(), 'import') || !this.settingsRouteActive) return
      this.statusText = t('source_pkg_import_running')
      const results = await this.localImport.run(this.context())
      if (results.length === 0) { this.statusText = ''; return }
      if (results.length > 1) {
        const succeeded = results.filter(item => item.ok).length
        const failure = results.find(item => !item.ok)
        this.statusText = tf('source_pkg_batch_summary', succeeded, results.length - succeeded, 0)
        if (failure !== undefined) {
          this.statusText += ' · ' + this.sourceReasonText(failure.reasonCode, failure.requiredAppVersion)
        }
        this.reload()
        this.showToast(this.statusText)
        return
      }
      const result = results[0]
      if (result.ok) {
        // A successful archive import changes one package, just like an index install.
        const refreshed = this.refreshCommittedPackage(result.id) && result.refreshFailed !== true
        this.statusText = t(refreshed ? 'source_pkg_import_done' : 'source_pkg_committed_refresh_failed')
        this.showToast(refreshed ? t('source_pkg_toast_imported') : this.statusText)
      } else {
        const reason = this.sourceReasonText(result.reasonCode, result.requiredAppVersion)
        this.statusText = tf('source_pkg_import_failed', reason)
        this.showToast(this.statusText)
        this.reload()
      }
    } catch (_error) {
      this.statusText = tf('source_pkg_import_failed', this.sourceReasonText('import_failed'))
      this.showToast(t('source_pkg_toast_import_failed'))
      this.reload()
    } finally {
      this.busy = false
      this.importingLocalArchive = false
    }
  }

  private packageInstallAdmissionBlocked(): boolean {
    // Local imports use an exclusive barrier in the shared install scheduler. Keep destructive actions
    // and duplicate pickers blocked, without toggling every unrelated row's
    // suffix and rebuilding its HDS prefix when one archive finishes.
    return (this.busy && !this.importingLocalArchive) || this.batch.action !== undefined
  }

  private async fetchIndex(): Promise<void> {
    this.savedIndexLoadRevision += 1
    if (this.indexFetchBusy) {
      return
    }
    const url = this.sourceIndexUrl.trim()
    if (url.length === 0) {
      this.indexStatusText = t('source_pkg_prompt_index_url')
      return
    }
    this.managerCache.retireCheck()
    const revision = ++this.indexLoadRevision
    this.indexFetchBusy = true
    this.indexStatusText = t('source_pkg_index_loading')
    try {
      await this.sourceIndexService.saveUrl(url)
      this.managerCache.rememberSavedIndex(url)
      const repositories = await this.sourceIndexService.loadSavedRepositories()
      this.managerCache.rememberSavedIndex(url, repositories)
      if (revision !== this.indexLoadRevision) return
      this.sourceIndexUrlEdited = false
      this.sourceIndexRepositories = repositories
      const result: SourceIndexFetchResult = await this.sourceIndexService.fetchIndex(url)
      if (revision !== this.indexLoadRevision) return
      if (result.ok) {
        this.setSavedIndexFailure(url)
        this.showIndexEntries(url, result.entries, revision)
      } else {
        if (this.sourceIndexFailures[url] !== undefined) {
          this.setSavedIndexFailure(url, result.reasonCode ?? 'network_error')
        }
        this.indexStatusText = tf('source_pkg_index_load_failed', this.sourceReasonText(result.reasonCode))
      }
    } catch (_error) {
      if (revision !== this.indexLoadRevision) return
      if (this.sourceIndexFailures[url] !== undefined) {
        this.setSavedIndexFailure(url, this.sourceIndexFailureReason(_error))
      }
      this.indexStatusText = tf('source_pkg_index_load_failed', this.sourceReasonText(this.sourceIndexFailureReason(_error)))
    } finally {
      if (revision === this.indexLoadRevision) this.indexFetchBusy = false
    }
  }

  private selectSavedIndex(repository: SourceIndexRepository): void {
    this.setSourceIndexUrl(repository.url)
    void this.fetchIndex()
  }

  private removeSavedIndex(repository: SourceIndexRepository): void {
    this.managerCache.retireCheck()
    this.savedIndexLoadRevision += 1
    void this.sourceIndexService.removeSavedRepository(repository.url)
      .then(async (repositories: SourceIndexRepository[]): Promise<void> => {
        const savedUrl = await this.sourceIndexService.loadSavedUrl()
        this.managerCache.rememberSavedIndex(savedUrl)
        this.managerCache.rememberSavedIndex(savedUrl, repositories)
        this.setSavedIndexFailure(repository.url)
        this.sourceIndexRepositories = repositories
        if (this.sourceIndexUrl.trim() === repository.url && repositories.length > 0) {
          this.setSourceIndexUrl(repositories[0].url)
        }
        if (repositories.length === 0 && this.sourceIndexUrl.trim() === repository.url) {
          this.setSourceIndexUrl('')
        }
      })
      .catch((_error: Error) => {
        this.showToast(t('source_pkg_saved_index_remove_failed'))
      })
  }

  private async installIndexEntry(entry: SourceIndexEntry, replaceExisting: boolean = false): Promise<void> {
    if (this.packageInstallPending(entry.id) || this.packageInstallAdmissionBlocked()) {
      return
    }
    const existing = this.installedPackage(entry.id)
    if (existing !== undefined && !replaceExisting) {
      this.showToast(t('source_pkg_toast_already_installed'))
      return
    }
    this.indexStatusText = replaceExisting ? tf('source_pkg_update_running', this.indexDisplayName(entry)) : tf('source_pkg_install_running', this.indexDisplayName(entry))
    try {
      const result: SourceIndexInstallResult = await this.sourceIndexService.installPackage(
        entry.repositoryUrl ?? this.sourceIndexUrl.trim(),
        entry,
        true,
      )
      if (result.actualEntry !== undefined && this.adoptRecoveredInstall(result, entry)) {
        entry = result.actualEntry
      }
      if (result.ok) {
        const refreshed = this.refreshCommittedPackage(entry.id) && result.install?.refreshFailed !== true
        this.indexStatusText = refreshed ? (replaceExisting ? tf('source_pkg_update_done', this.indexDisplayName(entry)) :
          tf('source_pkg_install_done', this.indexDisplayName(entry))) : t('source_pkg_committed_refresh_failed')
        this.showToast(refreshed ? t(replaceExisting ? 'source_pkg_toast_updated' : 'source_pkg_toast_install_success') : this.indexStatusText)
      } else {
        const reason = this.sourceReasonText(result.reasonCode, result.requiredAppVersion)
        this.indexStatusText = replaceExisting
          ? tf('source_pkg_update_failed', reason)
          : tf('source_pkg_install_failed', reason)
        this.showToast(this.indexStatusText)
      }
    } catch (error) {
      const reason = this.sourceReasonText(this.packageInstallFailureReason(error as Error))
      this.indexStatusText = replaceExisting
        ? tf('source_pkg_update_failed', reason)
        : tf('source_pkg_install_failed', reason)
      this.showToast(this.indexStatusText)
    }
  }

  private async installIndexEntryBatch(entries: SourceIndexEntry[], replaceExisting: boolean): Promise<void> {
    this.savedIndexLoadRevision += 1
    if (this.sourceIndexBatchBusy()) {
      return
    }
    const url = this.sourceIndexUrl.trim()
    if (url.length === 0) {
      this.indexStatusText = t('source_pkg_prompt_index_url')
      this.showToast(t('source_pkg_prompt_index_url'))
      return
    }
    if (entries.length === 0) {
      this.showToast(replaceExisting ? t('source_pkg_batch_no_updates') : t('source_pkg_batch_no_missing'))
      return
    }
    this.indexInstallBusy = true
    let successCount = 0
    let failedCount = 0
    let skippedCount = 0
    let requiredAppVersion = ''
    let refreshFailed = false
    let subscriptionSaved = false
    const failureReasons = new Set<string>()
    this.indexStatusText = replaceExisting
      ? tf('source_pkg_batch_update_running', entries.length)
      : tf('source_pkg_batch_install_running', entries.length)
    console.info('[SourcePackageBatch] step=start mode=' + (replaceExisting ? 'update' : 'install') + ' count=' + entries.length)
    try {
      await this.sourceIndexService.saveUrl(url)
      subscriptionSaved = true
      this.managerCache.rememberSavedIndex(url)
      if (this.sourceIndexUrl.trim() === url) this.sourceIndexUrlEdited = false
      for (let index = 0; index < entries.length; index += 1) {
        let entry = entries[index]
        const existing = this.installedPackage(entry.id)
        if (existing !== undefined && !replaceExisting) {
          skippedCount += 1
          continue
        }
        if (replaceExisting && (existing === undefined || !this.updateAvailableFor(existing, entry))) {
          skippedCount += 1
          continue
        }
        this.indexStatusText = replaceExisting
          ? tf('source_pkg_batch_update_progress', index + 1, entries.length)
          : tf('source_pkg_batch_install_progress', index + 1, entries.length)
        const result: SourceIndexInstallResult = await this.sourceIndexService.installPackage(entry.repositoryUrl ?? url, entry, true)
        if (result.actualEntry !== undefined && this.adoptRecoveredInstall(result, entry)) {
          entry = result.actualEntry
        }
        if (result.ok) {
          successCount += 1
          const refreshed = this.refreshCommittedPackage(entry.id, (installed: InstalledSourcePackage): void => {
            if (!replaceExisting) return
            this.setUpdateStatus({
              sourceId: entry.id,
              status: 'latest',
              remoteEntry: entry,
              remoteIndexUrl: entry.repositoryUrl ?? url,
              remoteVersion: entry.version,
              localVersion: installed.version,
            })
          })
          refreshFailed = !refreshed || result.install?.refreshFailed === true || refreshFailed
        } else {
          failedCount += 1
          failureReasons.add(this.sourceReasonText(result.reasonCode, result.requiredAppVersion))
          if (result.requiredAppVersion !== undefined) {
            requiredAppVersion = this.highestFailedAppVersion(requiredAppVersion, result)
          }
          if (replaceExisting) {
            this.setUpdateStatus({
              sourceId: entry.id,
              status: 'failed',
              remoteEntry: entry,
              remoteIndexUrl: entry.repositoryUrl ?? url,
              remoteVersion: entry.version,
              localVersion: existing?.version ?? '',
              reasonCode: result.reasonCode,
              requiredAppVersion: result.requiredAppVersion,
            })
          }
        }
      }
      this.indexStatusText = replaceExisting
        ? tf('source_pkg_batch_update_done', successCount, failedCount, skippedCount)
        : tf('source_pkg_batch_install_done', successCount, failedCount, skippedCount)
      if (failureReasons.size > 0) this.indexStatusText += ' · ' + Array.from(failureReasons).join(' · ')
      if (requiredAppVersion.length > 0) {
        this.indexStatusText += ' · ' + tf('source_pkg_batch_min_app_version', requiredAppVersion)
      }
      if (!this.refreshCommittedPackage() && successCount > 0) refreshFailed = true
      if (refreshFailed) this.indexStatusText += ' · ' + t('source_pkg_committed_refresh_failed')
      this.showToast(refreshFailed || failureReasons.size > 0 ? this.indexStatusText :
        t(replaceExisting ? 'source_pkg_batch_update_toast' : 'source_pkg_batch_install_toast'))
      console.info('[SourcePackageBatch] step=done mode=' + (replaceExisting ? 'update' : 'install') +
        ' success=' + successCount + ' failed=' + failedCount + ' skipped=' + skippedCount)
    } catch (error) {
      const reason = subscriptionSaved ? this.sourceReasonText(this.packageInstallFailureReason(error as Error)) :
        t('source_catalog_subscription_save_failed')
      this.indexStatusText = successCount > 0 ? tf('source_pkg_batch_interrupted', successCount, reason) :
        tf(replaceExisting ? 'source_pkg_batch_update_failed' : 'source_pkg_batch_install_failed', reason)
      this.showToast(this.indexStatusText)
      DiagnosticLogger.exception('source_package_manager_page', 'batch_interrupted', error as Error)
    } finally {
      this.indexInstallBusy = false
    }
  }

  private highestFailedAppVersion(current: string, result: SourceIndexInstallResult): string {
    const version = result.requiredAppVersion
    return result.reasonCode === 'app_version_unsupported' && version !== undefined && version.length > 0 &&
      (current.length === 0 || this.compareVersion(version, current) > 0) ? version : current
  }

  private installMissingIndexEntries(): void {
    void this.installIndexEntryBatch(this.missingIndexEntries(), false)
  }

  private updateUpdatableIndexEntries(): void {
    void this.installIndexEntryBatch(this.updatableIndexEntries(), true)
  }

  private async updateCheckedPackages(): Promise<void> {
    if (this.sourceIndexBatchBusy()) {
      return
    }
    const statuses = this.checkedUpdateStatuses
    if (statuses.length === 0) {
      this.showToast(t('source_pkg_batch_no_updates'))
      return
    }
    this.indexInstallBusy = true
    this.updateInstallSourceId = '__batch__'
    let successCount = 0
    let failedCount = 0
    let skippedCount = 0
    let requiredAppVersion = ''
    let refreshFailed = false
    const failureReasons = new Set<string>()
    this.statusText = tf('source_pkg_batch_update_running', statuses.length)
    console.info('[SourcePackageUpdateBatch] step=start count=' + statuses.length)
    try {
      for (let index = 0; index < statuses.length; index += 1) {
        const status = statuses[index]
        const selectedEntry = status.remoteEntry
        let url = status.remoteIndexUrl ?? ''
        const source = this.installedPackage(status.sourceId)
        if (selectedEntry === undefined || url.length === 0 || source === undefined || !this.updateAvailableFor(source, selectedEntry)) {
          skippedCount += 1
          continue
        }
        let entry: SourceIndexEntry = selectedEntry
        this.statusText = tf('source_pkg_batch_update_progress', index + 1, statuses.length)
        const result: SourceIndexInstallResult = await this.sourceIndexService.installPackage(entry.repositoryUrl ?? url, entry, true)
        if (result.actualEntry !== undefined && this.adoptRecoveredInstall(result, entry)) {
          entry = result.actualEntry
          url = result.actualIndexUrl ?? url
        }
        if (result.ok) {
          successCount += 1
          // As in a single update, publish only this committed package here.
          // Reconcile the full batch at the end; a render cache can still
          // describe the previous frame when recording the installed version.
          const refreshed = this.refreshCommittedPackage(status.sourceId, (installed: InstalledSourcePackage): void => this.setUpdateStatus({
            sourceId: status.sourceId,
            status: 'latest',
            remoteEntry: entry,
            remoteIndexUrl: url,
            remoteVersion: entry.version,
            localVersion: installed.version,
          }))
          refreshFailed = !refreshed || result.install?.refreshFailed === true || refreshFailed
        } else {
          failedCount += 1
          failureReasons.add(this.sourceReasonText(result.reasonCode, result.requiredAppVersion))
          if (result.requiredAppVersion !== undefined) {
            requiredAppVersion = this.highestFailedAppVersion(requiredAppVersion, result)
          }
          this.setUpdateStatus({
            sourceId: status.sourceId,
            status: 'failed',
            remoteEntry: entry,
            remoteIndexUrl: url,
            remoteVersion: entry.version,
            localVersion: source.version,
            reasonCode: result.reasonCode,
            requiredAppVersion: result.requiredAppVersion,
          })
        }
      }
      this.statusText = tf('source_pkg_batch_update_done', successCount, failedCount, skippedCount)
      if (failureReasons.size > 0) this.statusText += ' · ' + Array.from(failureReasons).join(' · ')
      if (requiredAppVersion.length > 0) {
        this.statusText += ' · ' + tf('source_pkg_batch_min_app_version', requiredAppVersion)
      }
      if (!this.refreshCommittedPackage() && successCount > 0) refreshFailed = true
      if (refreshFailed) this.statusText += ' · ' + t('source_pkg_committed_refresh_failed')
      this.showToast(refreshFailed || failureReasons.size > 0 ? this.statusText : t('source_pkg_batch_update_toast'))
      console.info('[SourcePackageUpdateBatch] step=done success=' + successCount + ' failed=' + failedCount + ' skipped=' + skippedCount)
    } catch (error) {
      const reason = this.sourceReasonText(this.packageInstallFailureReason(error as Error))
      this.statusText = successCount > 0 ? tf('source_pkg_batch_interrupted', successCount, reason) :
        tf('source_pkg_batch_update_failed', reason)
      this.showToast(this.statusText)
      DiagnosticLogger.exception('source_package_manager_page', 'batch_interrupted', error as Error)
    } finally {
      this.updateInstallSourceId = ''
      this.indexInstallBusy = false
    }
  }

  private togglePackage(id: string): void {
    if (this.batch.action !== undefined) return
    const source = this.packages.find((item: InstalledSourcePackage): boolean => item.id === id)
    if (source === undefined) {
      this.statusText = t('source_pkg_unavailable')
      return
    }
    const enabled = !source.enabled
    if (setEnabled(this.context(), source.id, enabled)) {
      this.statusText = enabled ? t('source_pkg_enabled') : t('source_pkg_disabled')
      this.reload()
    } else {
      this.statusText = t('source_pkg_unavailable')
    }
  }

  private async removePackage(source: InstalledSourcePackage): Promise<void> {
    if (this.busy || this.localImport.busy || this.batch.action !== undefined) {
      return
    }
    this.busy = true
    try {
      const removed = await remove(this.context(), source.id,
        () => { this.onBeforeRemove(source.id, sourceDisplayName(source.id, source.name)) })
      this.statusText = removed ? t('source_pkg_removed') : t('source_pkg_unavailable')
      if (removed) {
        this.clearUpdateStatus(source.id)
        this.clearSettingsValidationStatus(source.id)
      }
      this.reload()
    } catch (_error) {
      this.statusText = tf('source_pkg_remove_failed', this.sourceReasonText('unknown'))
    } finally {
      this.busy = false
    }
  }

  private confirmRemovePackage(source: InstalledSourcePackage): void {
    if (this.busy || this.localImport.busy || this.batch.action !== undefined) {
      return
    }
    this.getUIContext().showAlertDialog(komaAlertOptions({
      title: t('source_pkg_remove_title'),
      message: tf('source_pkg_remove_message', sourceDisplayName(source.id, source.name)),
      autoCancel: true,
      primaryButton: {
        value: t('common_cancel'),
        action: () => {},
      },
      secondaryButton: {
        value: t('source_pkg_delete'),
        fontColor: ThemeConstants.DANGER,
        action: () => {
          void this.removePackage(source)
        },
      },
    }))
  }

  private async smokePackage(source: InstalledSourcePackage): Promise<void> {
    const result = await runSmokeAsync(source.id)
    if (result.ok) {
      this.statusText = t('source_pkg_smoke_pass')
      this.showToast(t('source_pkg_smoke_pass'))
    } else {
      this.statusText = tf('source_pkg_smoke_fail', this.sourceReasonText(result.reasonCode))
      this.showToast(t('source_pkg_smoke_fail_toast'))
    }
    this.reload()
  }

  private validateSettingsActionLabel(sourceId: string): string {
    return this.settingsValidationSourceId === sourceId ? t('source_pkg_settings_validation_running') : t('source_pkg_settings_validation_action')
  }

  private settingsValidationText(source: InstalledSourcePackage): string {
    if (this.savedSettingsReadFailed) return t('source_pkg_reason_settings_read_failed')
    const status = this.settingsValidationStatus(source.id)
    const savedText = tf('source_pkg_settings_saved_count', status.savedCount)
    switch (status.status) {
      case 'running':
        return t('source_pkg_settings_validation_status_running') + savedText
      case 'pass':
        return t('source_pkg_settings_validation_status_pass') + savedText
      case 'fail':
        return tf('source_pkg_settings_validation_status_fail', this.sourceReasonText(status.reasonCode)) + savedText
      case 'unknown':
      default:
        return t('source_pkg_settings_validation_status_unknown') + savedText
    }
  }

  private async validateSettings(source: InstalledSourcePackage): Promise<void> {
    if (this.settingsValidationSourceId.length > 0) {
      return
    }
    let savedCount = this.savedSettingsCount(source.id)
    let settingsLoaded = false
    try {
      const savedSettings = appSourceSettingsStore.loadForSource(source.id)
      savedCount = Object.keys(savedSettings).length
      settingsLoaded = true
      this.savedSettingsReadFailed = false
      console.info('[SourceSettingsValidation] step=start id=' + source.id + ' saved=' + savedCount)
      this.settingsValidationSourceId = source.id
      this.setSettingsValidationStatus({
        sourceId: source.id,
        status: 'running',
        savedCount,
      })
      const args: SourceSettingsValidationArgs = {}
      const hostHints: SourceSettingsValidationHostHints = { network: false }
      const request: SourceSettingsValidationRequest = {
        type: 'request',
        version: 1,
        requestId: 'settings-validation-' + source.id + '-' + Date.now().toString(),
        operation: 'get_settings',
        sourceId: source.id,
        args,
        settings: savedSettings,
        hostHints,
      }
      const result = await runRegisteredSourceRequestByIdAsync(appSourceRuntimeRegistry, source.id, JSON.stringify(request))
      if (result.response !== undefined && result.response.ok === true) {
        this.setSettingsValidationStatus({
          sourceId: source.id,
          status: 'pass',
          savedCount,
        })
        this.statusText = t('source_pkg_settings_validation_toast_pass')
        this.showToast(t('source_pkg_settings_validation_toast_pass'))
        console.info('[SourceSettingsValidation] step=done id=' + source.id + ' ok=true saved=' + savedCount)
        return
      }
      const reason = result.reasonCode ?? result.response?.reasonCode ?? (result.response === undefined ? 'missing_response' : 'runtime_response_not_ok')
      this.setSettingsValidationStatus({
        sourceId: source.id,
        status: 'fail',
        savedCount,
        reasonCode: reason,
      })
      this.statusText = this.sourceReasonText(reason)
      this.showToast(this.statusText)
      DiagnosticLogger.error('source_package_manager_page', 'done', '[SourceSettingsValidation] step=done id=' + source.id + ' ok=false reason=' + reason + ' saved=' + savedCount)
    } catch (_error) {
      if (!settingsLoaded) this.savedSettingsReadFailed = true
      const reason = settingsLoaded ? 'runtime_response_not_ok' : 'settings_read_failed'
      this.setSettingsValidationStatus({
        sourceId: source.id,
        status: 'fail',
        savedCount,
        reasonCode: reason,
      })
      this.statusText = this.sourceReasonText(reason)
      this.showToast(this.statusText)
      DiagnosticLogger.error('source_package_manager_page', 'done', '[SourceSettingsValidation] step=done id=' + source.id + ' ok=false reason=' + reason + ' saved=' + savedCount)
    } finally {
      this.settingsValidationSourceId = ''
    }
  }

  private openSettings(source: InstalledSourcePackage, descriptors: SourceSettingDescriptor[]): void {
    const saved = appSourceSettingsStore.loadForSource(source.id)
    this.savedSettingsReadFailed = false
    this.settingsAuthenticationChanged = false
    this.settingsSourceId = source.id
    this.settingsSourceName = source.name
    this.settingDescriptors = descriptors
    this.settingDraft = sourceSettingsDraft(descriptors, saved)
  }

  private closeSettings(): void {
    this.settingsSourceId = ''
    this.settingsSourceName = ''
    this.settingDescriptors = []
    this.settingDraft = {}
  }

  private sourceSettingsSaved(cleared: boolean): void {
    this.settingsAuthenticationChanged = false
    this.setSettingsValidationStatus({
      sourceId: this.settingsSourceId,
      status: 'unknown',
      savedCount: this.savedSettingsCount(this.settingsSourceId),
    })
    this.reload()
    this.statusText = t(cleared ? 'source_pkg_settings_cleared' : 'source_pkg_settings_saved')
    this.onSettingsSaved()
  }

  private capabilityLabel(capability: string): string {
    if (capability.startsWith('hostImports:')) {
      return tf('source_pkg_capability_host_imports', capability.replace('hostImports:', ''))
    }
    switch (capability) {
      case 'search':
        return t('source_pkg_capability_search')
      case 'detail':
        return t('source_pkg_capability_detail')
      case 'chapters':
        return t('source_pkg_capability_chapters')
      case 'pages':
        return t('source_pkg_capability_pages')
      case 'sourceInfo':
        return t('source_pkg_capability_source_info')
      case 'listings':
        return t('source_pkg_capability_listings')
      case 'mangaList':
        return t('source_pkg_capability_manga_list')
      case 'home':
        return t('source_pkg_capability_home')
      case 'filters':
        return t('source_pkg_capability_filters')
      case 'settings':
        return t('source_pkg_capability_settings')
      case 'imageRequest':
        return t('source_pkg_capability_image_request')
      case 'network':
        return t('source_pkg_capability_network')
      default:
        return capability
    }
  }

  private capsText(source: InstalledSourcePackage): string {
    return this.capabilitySummaryText(source.capabilities)
  }

  private capabilitySummaryText(capabilities: string[]): string {
    if (capabilities.length === 0) {
      return t('source_pkg_capability_none')
    }
    const labels: string[] = []
    capabilities.forEach((capability: string) => {
      labels.push(this.capabilityLabel(capability))
    })
    return t('source_pkg_capability_prefix') + labels.join(' / ')
  }

  private installedTrustSummary(source: InstalledSourcePackage): SourcePackageTrustSummary {
    return installedSourceTrustSummary(source, this.capabilitySummaryText(source.capabilities).replace(t('source_pkg_capability_prefix'), ''))
  }

  private sourceIndexTrustSummary(entry: SourceIndexEntry): SourcePackageTrustSummary {
    return sourceIndexCandidateTrustSummary(entry, this.hasUpdate(entry))
  }

  private trustMetaText(summary: SourcePackageTrustSummary): string {
    return summary.provenanceLabel + ' · ' + summary.verificationLabel + ' · ' + summary.identityLabel
  }

  private installedTrustMetaText(source: InstalledSourcePackage): string {
    return this.trustMetaText(this.installedTrustSummary(source))
  }

  private installedTrustCapabilityText(source: InstalledSourcePackage): string {
    return this.installedTrustSummary(source).capabilitySummaryLabel
  }

  private sourceIndexTrustMetaText(entry: SourceIndexEntry): string {
    return this.trustMetaText(this.sourceIndexTrustSummary(entry))
  }

  private sourceIndexTrustCapabilityText(entry: SourceIndexEntry): string {
    return this.sourceIndexTrustSummary(entry).capabilitySummaryLabel
  }

  private sourceContentRatingLabel(source: InstalledSourcePackage | SourceIndexEntry): string {
    if (source.nsfw) {
      return '18+'
    }
    const rating = source.contentRating.trim().toLowerCase()
    if (rating === 'safe') {
      return t('source_pkg_rating_all_ages')
    }
    if (rating === 'suggestive') {
      return t('source_pkg_rating_suggestive')
    }
    if (rating.length === 0 || rating === 'unknown') {
      return t('source_pkg_rating_unknown')
    }
    return source.contentRating
  }

  private sourceMetaText(source: InstalledSourcePackage): string {
    const parts: string[] = ['v' + source.version]
    if (source.lang.length > 0) {
      parts.push(sourceLanguageName(source.lang))
    }
    parts.push(this.sourceContentRatingLabel(source))
    parts.push(this.installedTrustSummary(source).provenanceLabel)
    return parts.join(' · ')
  }

  private packageListMetaText(source: InstalledSourcePackage | undefined): string {
    if (source === undefined) {
      return ''
    }
    const parts: string[] = ['v' + source.version]
    if (source.lang.length > 0) {
      parts.push(sourceLanguageName(source.lang))
    }
    // A partial index check is reported by its check summary/address. Ordinary
    // package rows keep identity metadata; confirmed updates retain their action.
    return parts.join(' · ')
  }

  private packagePresentationText(source: InstalledSourcePackage | SourceIndexEntry, role: string, literal: string): string {
    return resolveSourcePresentationText(literal, source.presentation, role, this.languageState.effectiveLocale)
  }

  private packageListDescription(source: InstalledSourcePackage | SourceIndexEntry): string {
    return this.packagePresentationText(source, 'description', source.description).trim()
  }

  private sourceSettingsText(source: InstalledSourcePackage): string {
    return this.settingsAvailability[source.id] ?? t('source_pkg_settings_unchecked')
  }

  private diagnosticsSourceMetaText(source: InstalledSourcePackage): string {
    return 'id: ' + source.id + ' · name: ' + source.name + ' · enabled: ' + (source.enabled ? 'true' : 'false') + ' · imported: ' + (source.status === 'imported' ? 'true' : 'false')
  }

  private diagnosticsVersionText(source: InstalledSourcePackage): string {
    return tf(
      'source_pkg_diagnostics_version',
      source.version,
      source.lang.length > 0 ? sourceLanguageName(source.lang) : t('common_unavailable'),
      this.sourceContentRatingLabel(source),
    )
  }

  private diagnosticsSmokeText(source: InstalledSourcePackage): string {
    const reason = source.lastDiagnosticMessage.length > 0 ? this.sourceReasonText(source.lastDiagnosticMessage) : t('source_pkg_not_run')
    return tf('source_pkg_diagnostics_smoke', source.smokeStatus, reason)
  }

  private diagnosticsUpdateReasonText(status: SourcePackageUpdateStatus): string {
    switch (status.status) {
      case 'checking':
        return t('source_pkg_checking')
      case 'latest':
      case 'update':
        return this.sourceReasonText(status.reasonCode ?? 'ok')
      case 'missing':
        return t('source_pkg_update_status_missing_brief')
      case 'incomplete':
        return t('source_pkg_update_status_incomplete')
      case 'failed':
        return this.sourceRedactedReasonText(status.reasonCode, status.requiredAppVersion)
      case 'unknown':
      default:
        return t('source_pkg_not_checked')
    }
  }

  private diagnosticsUpdateText(source: InstalledSourcePackage): string {
    const status = this.updateStatus(source.id)
    const localVersion = status.localVersion ?? source.version
    const remoteVersion = status.remoteVersion ?? t('common_unavailable')
    return tf('source_pkg_diagnostics_update', status.status, localVersion, remoteVersion, this.diagnosticsUpdateReasonText(status))
  }

  private diagnosticsSettingsText(source: InstalledSourcePackage): string {
    if (this.savedSettingsReadFailed) return t('source_pkg_reason_settings_read_failed')
    const counts = this.diagnosticsSettingCounts(source.id)
    return tf('source_pkg_diagnostics_settings', counts.total, counts.editable, counts.sensitive, counts.saved)
  }

  private diagnosticsSettingsValidationText(source: InstalledSourcePackage): string {
    if (this.savedSettingsReadFailed) return t('source_pkg_reason_settings_read_failed')
    const status = this.settingsValidationStatus(source.id)
    const reason = status.status === 'fail'
      ? this.sourceReasonText(status.reasonCode)
      : (status.status === 'running'
        ? t('source_pkg_settings_validation_running')
        : (status.status === 'pass' ? t('source_pkg_reason_ok') : t('source_pkg_not_run')))
    return tf('source_pkg_diagnostics_validation', status.status, status.savedCount, reason)
  }

  private diagnosticsTrustText(source: InstalledSourcePackage): string {
    const summary = this.installedTrustSummary(source)
    return tf('source_pkg_diagnostics_trust', summary.provenanceLabel + ' · ' + summary.verificationLabel + ' · ' + summary.identityLabel)
  }

  private packageSmokeText(source: InstalledSourcePackage): string {
    const reason = source.lastDiagnosticMessage.length > 0 ? this.sourceReasonText(source.lastDiagnosticMessage) : ''
    if (reason.length > 0) {
      return tf('source_pkg_diagnostics_smoke', source.smokeStatus, reason)
    }
    return t('source_pkg_smoke_label') + source.smokeStatus
  }

  @Builder
  private IndexUrlCard() {
    ConciseListRow({
      title: t('source_pkg_index_url_heading'),
      subtitle: this.sourceIndexSummaryText(),
      subtitleMaxLines: 1,
      leadingIcon: $r('sys.symbol.compass'),
      leadingIconBackgroundColor: ThemeConstants.SOURCE_WASM_COLOR,
      action: () => {
        this.openIndexSheet()
      },
    })
  }

  private offerInstalled(entry: SourceIndexEntry): boolean {
    return this.isSourceInstalled(entry.id) && (this.recoverySourceId.length === 0 || !this.hasUpdate(entry))
  }

  @Builder
  private RemoteIndexCard(params: CatalogSourceInfoParams) {
    ConciseListRow({
      title: this.indexDisplayName(params.entry),
      description: params.showDescription ? this.packageListDescription(params.entry) : '',
      fullWidthSourceSummary: params.showDescription,
      subtitle: this.indexVersionText(params.entry) + (sourceLanguageName(params.entry.lang).length > 0 ? ' · ' + sourceLanguageName(params.entry.lang) : ''),
      subtitleMaxLines: 1,
      selectionChecked: this.chrome.selecting ? this.chrome.selectedSourceIds.has(params.entry.id) : undefined,
      subtitleContentRating: params.entry.nsfw,
      hasSourceIdentityPrefix: true,
      sourceIdentityIconUri: this.indexIconStates[params.entry.id]?.uri ?? '',
      decodeSourceIdentityLocally: true,
      allowSynchronousSourceIconReload: this.handingOffIcon(true, params.entry.id, params.disclosureSection),
      sourceIdentityIconDecodeScope: this.indexIconStates[params.entry.id]?.decodeScope ?? 0,
      sourceIdentityIconReloadRevision: this.indexIconStates[params.entry.id]?.reloadRevision ?? 0,
      onSourceIdentityIconNeeded: (): void => { void this.loadCatalogSourceIcon(params.entry, false) },
      showSourceIdentityPlaceholderWhileLoading: true,
      sourceIdentityFallbackColor: ThemeConstants.SOURCE_WASM_COLOR,
      prefixPaddingLeft: ThemeConstants.SPACE_MD,
      prefixPaddingRight: ThemeConstants.SPACE_SM,
      showChevron: false,
      action: (): void => {
        if (this.recoverySourceId.length === 0 && this.isSourceInstalled(params.entry.id)) return
        if (this.chrome.selecting) {
          this.toggleSourceSelection([params.entry.id])
          return
        }
        // Read the selected catalog record directly. Opening the sheet does
        // not download or load the source package.
        if (!this.catalogSourceSheet.canOpen) return
        this.getUIContext().getFocusController().clearFocus()
        const destination: CatalogSourceInfoDestination = { entry: params.entry, scroller: new Scroller() }
        this.catalogSourceNavigation.open({ name: CATALOG_SOURCE_INFO_HOME, param: destination })
        this.catalogSourceSheet.open()
      },
      actionButtonText: this.offerInstalled(params.entry) ? '' :
        this.packageActionLabel(params.entry.id, this.hasUpdate(params.entry)),
      actionButtonEnabled: !this.packageInstallAdmissionBlocked() && !this.packageInstallPending(params.entry.id),
      actionButtonBusy: this.packageInstallPending(params.entry.id),
      actionButtonProgress: this.packageInstallTasks.stateFor(params.entry.id).downloadProgress,
      actionButtonAction: () => {
        void this.installIndexEntry(params.entry, this.hasUpdate(params.entry))
      },
      trailingText: this.offerInstalled(params.entry) ? t('source_pkg_installed') : '',
    })
  }

  @Builder
  private CatalogSourceInfoFields(params: CatalogSourceInfoParams) {
    ListItem() {
      GroupedListSection({ inModal: true, title: t('source_pkg_information_section') }) {
        this.SourceDescription(this.packageListDescription(params.entry), 2147483647,
          this.indexIconStates[params.entry.id], (): void => { void this.loadCatalogSourceIcon(params.entry, true) },
          (): void => { void this.loadCatalogSourceIcon(params.entry, false) })
        ListDivider()
        if (this.packagePresentationText(params.entry, 'author', params.entry.author).trim().length > 0) {
          ConciseListRow({
            title: t('source_pkg_author'),
            subtitle: this.packagePresentationText(params.entry, 'author', params.entry.author),
            showChevron: false,
          })
          ListDivider()
        }
        ConciseListRow({
          title: t('source_pkg_content_rating'),
          subtitle: this.sourceContentRatingLabel(params.entry),
          showChevron: false,
        })
        if (params.entry.minAppVersion.length > 0) {
          ListDivider()
          ConciseListRow({
            title: t('source_pkg_min_app_version'),
            subtitle: params.entry.minAppVersion,
            showChevron: false,
          })
        }
        this.SourceChangelogEntry(this.catalogSourceNavigation,
          this.changelogCandidate(params.entry, this.sourceIndexUrl), true)
      }
    }
  }

  private async loadCatalogSourceIcon(entry: SourceIndexEntry, forceReload: boolean): Promise<void> {
    const icon = this.indexIconStates[entry.id]
    if (icon === undefined || icon.loading) return
    const repositoryUrl = entry.repositoryUrl ?? this.displayedIndexUrl
    const requestKey = `${repositoryUrl}\n${entry.version}\n${entry.icon}`
    // A visible row can resolve its own cache miss without waiting for the
    // background catalog pass. Retry failures only from the explicit control.
    if (!forceReload && icon.automaticRequestKey === requestKey) return
    if (!forceReload) icon.automaticRequestKey = requestKey
    icon.loading = true
    try {
      const uri = await this.sourceIndexService.loadIndexIcon(repositoryUrl, entry, forceReload)
      if (!this.settingsRouteActive || this.indexIconStates[entry.id] !== icon ||
        !this.indexEntries.some((current: SourceIndexEntry): boolean => current.id === entry.id &&
          current.version === entry.version && current.icon === entry.icon && current.repositoryUrl === entry.repositoryUrl)) return
      if (uri.length === 0) {
        if (forceReload && this.catalogSourceSheet.isOpen) this.showToast(t('common_load_failed'))
        return
      }
      icon.uri = uri
      icon.reloadRevision += 1
      if (forceReload) DiagnosticLogger.info('source_package_manager_page', 'icon_reloaded', `source=${entry.id}`)
    } finally {
      icon.loading = false
    }
  }

  private reloadInstalledSourceIcon(source: InstalledSourcePackage): void {
    this.installedDetailsIcon.uri = (this.sourceSheetSource() ?? source).icon ?? ''
    this.installedDetailsIcon.reloadRevision += 1
    if (this.installedDetailsIcon.uri.length === 0) this.showToast(t('common_load_failed'))
  }

  @Builder
  private SourceDescription(description: string, maxLines: number, icon: SourceIdentityIconState | undefined,
    reload: () => void, request: () => void) {
    ConciseListRow({
      title: t('common_description'),
      subtitle: description,
      subtitleMaxLines: maxLines,
      showChevron: false,
      hasSourceIdentityPrefix: true,
      sourceIdentityIconUri: icon?.uri ?? '',
      decodeSourceIdentityLocally: true,
      allowSynchronousSourceIconReload: false,
      sourceIdentityIconDecodeScope: icon?.decodeScope ?? 0,
      sourceIdentityIconReloadRevision: icon?.reloadRevision ?? 0,
      sourceIdentityIconSize: SOURCE_DETAILS_ICON_SIZE,
      sourceIdentityIconReloadable: true,
      showSourceIdentityPlaceholderWhileLoading: true,
      onSourceIdentityIconReload: reload,
      onSourceIdentityIconNeeded: request,
    })
  }

  @Builder
  private CatalogSourceSheetDestination(name: string, param: Object) {
    if (name === CATALOG_SOURCE_INFO_HOME) {
      this.CatalogSourceHome(param as CatalogSourceInfoDestination)
    } else if (name === SOURCE_CHANGELOG) {
      this.SourceChangelogDestination(this.catalogSourceNavigation, param as SourcePackageUpdateCandidate,
        (): void => { this.catalogSourceSheet.requestClose() })
    }
  }

  @Builder
  private CatalogSourceHome(destination: CatalogSourceInfoDestination) {
    HdsNavDestination() {
      this.SourceInfoList(destination.scroller, destination.entry)
    }
    .titleBar(komaModalTitleBarOptions(this.indexDisplayName(destination.entry),
      [komaModalCloseAction((): void => { this.catalogSourceSheet.requestClose() })],
      this.indexVersionText(destination.entry) + ' · ' +
        (sourceLanguageName(destination.entry.lang) || t('source_catalog_language_unknown'))))
    .titleMode(HdsNavDestinationTitleMode.MODAL)
    .hideBackButton(true)
    .bindToScrollable([destination.scroller])
    .backgroundColor(Color.Transparent)
    .translate({ x: this.catalogSourceNavigation.offset(CATALOG_SOURCE_INFO_HOME, destination) })
  }

  @Builder
  private CatalogSourceInfoSheet() {
    KomaModalNavigationScaffold({
      navigation: this.catalogSourceNavigation,
      destination: (name: string, param: Object): void => { this.CatalogSourceSheetDestination(name, param) },
    })
  }

  @Builder
  private InstalledHeaderCard() {
    Column({ space: ThemeConstants.SPACE_MD }) {
      Row({ space: ThemeConstants.SPACE_MD }) {
        Column({ space: ThemeConstants.SPACE_XS }) {
          Text(t('source_pkg_installed_heading'))
            .fontSize(ThemeConstants.FONT_SIZE_H3)
            .fontWeight(FontWeight.Bold)
            .fontColor(ThemeConstants.TEXT_PRIMARY)
          Text(tf('source_pkg_source_count', this.packages.length))
            .fontSize(ThemeConstants.FONT_SIZE_META)
            .fontColor(ThemeConstants.TEXT_SECONDARY)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        KomaActionButton({
          label: this.updateCheckBusy ? t('source_pkg_checking') : t('source_pkg_check_updates'),
          kind: 'primary',
          compact: true,
          controlHeight: ThemeConstants.FILTER_CHIP_HEIGHT,
          isEnabled: !this.updateCheckBusy && !this.indexFetchBusy,
          action: () => {
            this.checkInstalledUpdates()
          },
        })

        if (this.checkedUpdateStatuses.length > 0) {
          KomaActionButton({
            label: tf('source_pkg_batch_update_available', this.checkedUpdateStatuses.length),
            kind: 'secondary',
            compact: true,
            controlHeight: ThemeConstants.FILTER_CHIP_HEIGHT,
            isEnabled: !this.sourceIndexBatchBusy(),
            action: () => {
              this.updateCheckedPackages()
            },
          })
        }
      }
      .width('100%')

      if (this.displayedStatusText.length > 0) {
        Text(this.displayedStatusText)
          .width('100%')
          .fontSize(ThemeConstants.FONT_SIZE_META)
          .lineHeight(ThemeConstants.LINE_HEIGHT_BODY)
          .fontColor(ThemeConstants.TEXT_SECONDARY)
      }

      Text(t('source_pkg_manual_check_notice'))
        .width('100%')
        .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
        .lineHeight(18)
        .fontColor(ThemeConstants.TEXT_SECONDARY)
    }
    .width('100%')
    .padding(ThemeConstants.SPACE_LG)
    .borderRadius(ThemeConstants.RADIUS_CARD)
    .backgroundColor(ThemeConstants.CARD)
  }

  @Builder
  private EmptyCard() {
    Column({ space: ThemeConstants.SPACE_SM }) {
      Text(t('source_pkg_empty_title'))
        .fontSize(ThemeConstants.FONT_SIZE_TITLE)
        .fontWeight(FontWeight.Medium)
        .fontColor(ThemeConstants.TEXT_PRIMARY)
      Text(t('source_pkg_empty_message'))
        .fontSize(ThemeConstants.FONT_SIZE_META)
        .fontColor(ThemeConstants.TEXT_SECONDARY)
    }
    .width('100%')
    .padding(ThemeConstants.SPACE_XL)
    .borderRadius(ThemeConstants.RADIUS_CARD)
    .backgroundColor(ThemeConstants.CARD)
  }

  @Builder
  private PackageCard(params: SourceManagerCardParams) {
    SourcePackageListItem({
      source: params.card.installed!,
      allowSynchronousIconReload: this.handingOffIcon(false, params.card.id, params.disclosureSection),
      detailed: this.catalogStyle.detailed,
      // An update row describes the same offer as its version and update action.
      description: this.catalogStyle.detailed ?
        this.packageListDescription(params.card.update?.entry ?? params.card.installed!) : '',
      selectionChecked: this.chrome.selecting ? this.chrome.selectedSourceIds.has(params.card.id) : undefined,
      subtitle: params.card.update === undefined ? this.packageListMetaText(params.card.installed!)
        : this.indexVersionText(params.card.update.entry) + (sourceLanguageName(params.card.update.entry.lang).length > 0 ? ' · ' + sourceLanguageName(params.card.update.entry.lang) : ''),
      updateAvailable: params.card.update !== undefined,
      updateLabel: params.card.update !== undefined ? this.updateActionLabel(params.card.id) : '',
      updateEnabled: params.card.update === undefined || (!this.packageInstallAdmissionBlocked() && !this.packageInstallPending(params.card.id)),
      updateBusy: params.card.update !== undefined && this.packageInstallPending(params.card.id),
      updateProgress: params.card.update === undefined ? 0 : this.packageInstallTasks.stateFor(params.card.id).downloadProgress,
      remoteNsfw: params.card.update?.entry.nsfw ?? false,
      onUpdate: (selected: InstalledSourcePackage): void => {
        if (params.card.update !== undefined) void this.updateInstalledPackage(selected, params.card.update)
      },
      onOpen: (selected: InstalledSourcePackage): void => {
        if (this.chrome.selecting) this.toggleSourceSelection([selected.id])
        else this.openSourceSheet(selected, params.card.update)
      },
    })
  }

  private saveSourceIncognito(sourceId: string, enabled: boolean): void {
    void new IncognitoPreferencesStore(this.context()).saveSourceEnabled(sourceId, enabled)
      .catch((_error: Error): void => {
        this.showToast(t('source_incognito_save_failed'))
      })
  }

  @Builder
  private SourceChangelogEntry(navigation: KomaModalNavigation, candidate: SourcePackageUpdateCandidate | undefined,
    showDivider: boolean) {
    if (candidate !== undefined) {
      if (showDivider) ListDivider()
      ConciseListRow({
        title: t('source_pkg_changelog'),
        action: (): void => {
          if (navigation.stack.size() === 1) navigation.stack.pushPath({ name: SOURCE_CHANGELOG, param: candidate })
        },
      })
    }
  }

  @Builder
  private SourceChangelogDestination(navigation: KomaModalNavigation, candidate: SourcePackageUpdateCandidate,
    onClose: () => void) {
    HdsNavDestination() {
      KomaModalContent() {
        SourcePackageChangelog({
          sourceId: candidate.entry.id,
          indexUrl: candidate.indexUrl,
          reference: candidate.entry.changelog!,
          targetVersion: candidate.entry.version,
        })
      }
    }
    .titleBar(komaModalTitleBarOptions(t('source_pkg_changelog'), [komaModalCloseAction(onClose)],
      this.indexDisplayName(candidate.entry)))
    .titleMode(HdsNavDestinationTitleMode.MODAL)
    .backgroundColor(Color.Transparent)
    .translate({ x: navigation.offset(SOURCE_CHANGELOG, candidate) })
  }

  @Builder
  private SourceDetailsContent(params: SourceDetailsContentParams) {
    Column({ space: ThemeConstants.SPACE_LG }) {
      GroupedListSection({ inModal: true }) {
        ConciseListRow({
          title: t('settings_row_incognito_title'),
          subtitle: t('settings_row_incognito_detail'),
          leadingIcon: $r('sys.symbol.eye_slash'),
          showChevron: false,
          hasSwitch: true,
          checked: this.incognito.isSourceEnabled(params.source.id),
          switchAction: (enabled: boolean): void => {
            this.saveSourceIncognito(params.source.id, enabled)
          },
        })
        ListDivider()
        ConciseListRow({
          title: t('tab_browse'),
          subtitle: params.source.enabled ? '' : t('source_pkg_disabled'),
          leadingIcon: $r('sys.symbol.compass'),
          isEnabled: params.source.enabled,
          action: () => {
            this.openSourceBrowseFromSheet(params.source)
          },
        })
        ListDivider()
        ConciseListRow({
          title: t('tab_search'),
          subtitle: this.sourceSupportsSearch(params.source) ? '' : t('source_pkg_unsupported'),
          leadingIcon: $r('sys.symbol.magnifyingglass'),
          isEnabled: params.source.enabled && this.sourceSupportsSearch(params.source),
          action: () => {
            this.openSourceSearchFromSheet(params.source)
          },
        })
        ListDivider()
        ConciseListRow({
          title: t('source_health_title'),
          leadingIcon: $r('sys.symbol.waveform_path_ecg_magnifyingglass'),
          action: (): void => {
            if (this.installedSourceNavigation.stack.size() === 1) {
              this.installedSourceNavigation.stack.pushPath({ name: SOURCE_HEALTH, param: new Scroller() })
            }
          },
        })
        if ((this.settingsDescriptorSnapshot[params.source.id]?.length ?? 0) > 0 || sourceHasAuthentication(params.source.id)) {
          ListDivider()
          ConciseListRow({
            title: t('source_pkg_settings'),
            trailingText: (this.settingsDescriptorSnapshot[params.source.id]?.length ?? 0) > 0
              ? this.sourceSettingsText(params.source) : '',
            leadingIcon: $r('sys.symbol.gearshape'),
            action: () => {
              this.openSourceSettingsFromSheet(params.source)
            },
          })
        }
        if ((appSourceRuntimeRegistry.lookup(params.source.id).entry?.webSessionOrigins ?? []).length > 0) {
          ListDivider()
          ConciseListRow({
            title: t('source_web_open'),
            leadingIcon: $r('sys.symbol.website'),
            isEnabled: params.source.enabled,
            action: () => { this.requestSourceSheetDismiss('open_web', params.source) },
          })
          if (appSourceWebSessionStore.status(params.source.id).state === 'available') {
            ListDivider()
            ConciseListRow({
              title: t('source_web_disconnect'),
              leadingIcon: $r('sys.symbol.xmark'),
              action: () => {
                try {
                  appSourceWebSessionStore.revoke(params.source.id)
                  this.reload()
                  this.showToast(t('source_web_disconnected'))
                } catch (_error) {
                  this.showToast(t('source_web_disconnect_failed'))
                }
              },
            })
          }
        }
      }

      GroupedListSection({ inModal: true, title: t('source_pkg_information_section') }) {
        this.SourceDescription(this.packageListDescription(params.source), 3, this.installedDetailsIcon,
          (): void => { this.reloadInstalledSourceIcon(params.source) }, (): void => {})
        if (this.packagePresentationText(params.source, 'author', params.source.author).length > 0 ||
          params.source.contentRating.length > 0 || params.source.minAppVersion.length > 0) {
          ListDivider()
        }
        if (this.packagePresentationText(params.source, 'author', params.source.author).length > 0) {
          ConciseListRow({
            title: t('source_pkg_author'),
            subtitle: this.packagePresentationText(params.source, 'author', params.source.author),
            showChevron: false,
          })
          if (params.source.contentRating.length > 0 || params.source.minAppVersion.length > 0) {
            ListDivider()
          }
        }
        if (params.source.contentRating.length > 0) {
          ConciseListRow({
            title: t('source_pkg_content_rating'),
            subtitle: this.sourceContentRatingLabel(params.source),
            showChevron: false,
          })
          if (params.source.minAppVersion.length > 0) {
            ListDivider()
          }
        }
        if (params.source.minAppVersion.length > 0) {
          ConciseListRow({
            title: t('source_pkg_min_app_version'),
            subtitle: params.source.minAppVersion,
            showChevron: false,
          })
        }
        this.SourceChangelogEntry(this.installedSourceNavigation, params.changelog, true)
      }

      GroupedListSection({ inModal: true, title: t('source_pkg_management_section') }) {
        if (canShareInstalledSourcePackage(params.source.id)) {
          ConciseListRow({
            title: t('source_pkg_share'),
            leadingIcon: $r('sys.symbol.share'),
            showChevron: false,
            isEnabled: this.sharingSourceId.length === 0,
            action: () => { this.requestSourceSheetDismiss('share_package', params.source) },
          })
          ListDivider()
        }
        if (this.updateEntry(params.source.id) !== undefined) {
          ConciseListRow({
            title: this.updateActionLabel(params.source.id),
            subtitle: this.updateStatusText(params.source),
            leadingIcon: $r('sys.symbol.arrow_clockwise'),
            isEnabled: !this.busy && !this.packageInstallPending(params.source.id),
            action: () => {
              this.updateInstalledPackage(params.source)
            },
          })
          ListDivider()
        }
        ConciseListRow({
          title: params.source.enabled ? t('source_pkg_disable') : t('source_pkg_enable'),
          leadingIcon: params.source.enabled ? $r('sys.symbol.pause') : $r('sys.symbol.play'),
          action: () => {
            this.togglePackage(params.source.id)
          },
        })
        ListDivider()
        ConciseListRow({
          title: t('source_pkg_delete'),
          destructive: true,
          leadingIcon: $r('sys.symbol.trash'),
          action: () => {
            this.requestSourceSheetDismiss('confirm_remove', params.source)
          },
        })
      }
      Blank().height(ThemeConstants.SPACE_XL)
    }
    .width('100%')
    .padding({ top: ThemeConstants.SPACE_LG, bottom: ThemeConstants.SPACE_LG })
  }

  @Builder
  private SourceInfoList(scroller: Scroller, entry?: SourceIndexEntry) {
    KomaModalContent() {
      List({ space: ThemeConstants.SPACE_SM, scroller }) {
        if (entry !== undefined) {
          this.CatalogSourceInfoFields({ entry })
        } else if ((this.sourceSheetSource() ?? this.sourceSheetRetainedSource) !== undefined) {
          ListItem() {
            this.SourceDetailsContent({ source: this.sourceSheetSource() ?? this.sourceSheetRetainedSource!,
              changelog: this.installedChangelogCandidate(this.sourceSheetSourceId) })
          }
        }
        ListItem() {
          Column() {
            Blank().height(this.managerSafeArea.bottomAvoidHeight + ThemeConstants.SPACE_MD)
          }
          .width('100%')
        }
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .clip(false)
      .cachedCount(3, true)
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
      .nestedScroll({ scrollForward: NestedScrollMode.SELF_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
    }
  }

  @Builder
  private SourceDetailsHome(scroller: Scroller) {
    HdsNavDestination() {
      this.SourceInfoList(scroller)
    }
    .titleBar(komaModalTitleBarOptions(
      sourceDisplayName(this.sourceSheetRetainedSource!.id, this.sourceSheetRetainedSource!.name),
      [komaModalCloseAction((): void => { this.requestSourceSheetDismiss() })],
      this.sourceMetaText(this.sourceSheetSource() ?? this.sourceSheetRetainedSource!)))
    .titleMode(HdsNavDestinationTitleMode.MODAL)
    .hideBackButton(true)
    .bindToScrollable([scroller])
    .backgroundColor(Color.Transparent)
    .translate({ x: this.installedSourceNavigation.offset(SOURCE_DETAILS_HOME, scroller) })
  }

  @Builder
  private SourceDetailsDestination(name: string, param: Object) {
    if (name === SOURCE_DETAILS_HOME) {
      this.SourceDetailsHome(param as Scroller)
    } else if (name === SOURCE_CHANGELOG) {
      this.SourceChangelogDestination(this.installedSourceNavigation, param as SourcePackageUpdateCandidate,
        (): void => { this.requestSourceSheetDismiss() })
    } else if (name === SOURCE_HEALTH) {
      this.SourceHealthDestination(param as Scroller)
    }
  }

  @Builder
  private SourceHealthDestination(scroller: Scroller) {
    HdsNavDestination() {
      SourceHealthCheckContent({ check: sourceHealthCheck(this.sourceSheetRetainedSource!.id), scroller,
        sourceEnabled: this.sourceSheetSource()?.enabled ?? false })
    }
    .titleBar(komaModalTitleBarOptions(t('source_health_title'),
      [komaModalCloseAction((): void => { this.requestSourceSheetDismiss() })],
      sourceDisplayName(this.sourceSheetRetainedSource!.id, this.sourceSheetRetainedSource!.name)))
    .titleMode(HdsNavDestinationTitleMode.MODAL)
    .bindToScrollable([scroller])
    .backgroundColor(Color.Transparent)
    .translate({ x: this.installedSourceNavigation.offset(SOURCE_HEALTH, scroller) })
  }

  @Builder
  private SourceDetailsSheetContent() {
    KomaModalNavigationScaffold({
      navigation: this.installedSourceNavigation,
      destination: (name: string, param: Object): void => { this.SourceDetailsDestination(name, param) },
    })
  }

  @Builder
  private SourceSettingsSheetContent() {
    SourceSettingsForm({
      settingsSourceId: this.settingsSourceId,
      settingsSourceName: this.settingsSourceName,
      settingDescriptors: this.settingDescriptors,
      initialDraft: this.settingDraft,
      authenticationAvailable: sourceHasAuthentication(this.settingsSourceId),
      active: this.sourceSettingsSheet.isOpen,
      onSaved: (cleared: boolean) => { this.sourceSettingsSaved(cleared) },
      onAuthenticationChanged: () => { this.settingsAuthenticationChanged = true },
      onClose: (): void => { this.sourceSettingsSheet.requestClose() },
    })
  }

  @Builder
  private SourceDiagnosticsSheetContent(source: InstalledSourcePackage) {
    Scroll() {
      Column({ space: ThemeConstants.SPACE_MD }) {
      this.DiagnosticsPanel(source)

      Row({ space: ThemeConstants.SPACE_SM }) {
        KomaActionButton({
          label: t('source_pkg_refresh_diagnostics'),
          kind: 'secondary',
          compact: true,
          action: () => {
            this.refreshDiagnostics(source)
          },
        })
          .layoutWeight(1)
        KomaActionButton({
          label: this.validateSettingsActionLabel(source.id),
          kind: 'secondary',
          compact: true,
          isEnabled: this.settingsValidationSourceId.length === 0,
          action: () => {
            this.validateSettings(source)
          },
        })
          .layoutWeight(1)
        KomaActionButton({
          label: 'Smoke',
          kind: 'secondary',
          compact: true,
          action: () => {
            this.smokePackage(source)
          },
        })
          .layoutWeight(1)
      }
      .width('100%')
      Blank().height(ThemeConstants.SPACE_XL)
      }
      .width('100%')
      .padding(ThemeConstants.SPACE_LG)
    }
    .scrollBar(BarState.Off)
    .width('100%')
    .height('100%')
    .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
  }

  @Builder
  private DiagnosticsPanel(source: InstalledSourcePackage) {
    Column({ space: ThemeConstants.SPACE_MD }) {
      Row({ space: ThemeConstants.SPACE_MD }) {
        Text(t('source_pkg_diagnostics_title'))
          .fontSize(ThemeConstants.FONT_SIZE_BODY)
          .fontWeight(FontWeight.Medium)
          .fontColor(ThemeConstants.TEXT_PRIMARY)
          .layoutWeight(1)

        KomaActionButton({
          label: t('source_pkg_refresh_diagnostics'),
          kind: 'secondary',
          compact: true,
          controlHeight: ThemeConstants.ACTION_CHIP_HEIGHT,
          action: () => {
            this.refreshDiagnostics(source)
          },
        })
      }
      .width('100%')

      Text(this.diagnosticsSourceMetaText(source))
        .width('100%')
        .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
        .fontColor(ThemeConstants.TEXT_SECONDARY)
      Text(this.diagnosticsVersionText(source))
        .width('100%')
        .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
        .fontColor(ThemeConstants.TEXT_SECONDARY)
      Text(this.diagnosticsTrustText(source))
        .width('100%')
        .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
        .fontColor(ThemeConstants.TEXT_SECONDARY)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(this.capsText(source))
        .width('100%')
        .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
        .fontColor(ThemeConstants.TEXT_SECONDARY)
        .maxLines(3)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(this.diagnosticsSmokeText(source))
        .width('100%')
        .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
        .fontColor(ThemeConstants.TEXT_SECONDARY)
      Text(this.diagnosticsUpdateText(source))
        .width('100%')
        .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
        .fontColor(ThemeConstants.TEXT_SECONDARY)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(this.diagnosticsSettingsText(source))
        .width('100%')
        .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
        .fontColor(ThemeConstants.TEXT_SECONDARY)
      Text(this.diagnosticsSettingsValidationText(source))
        .width('100%')
        .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
        .fontColor(ThemeConstants.TEXT_SECONDARY)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .padding(ThemeConstants.SPACE_MD)
    .border({ width: 1, color: ThemeConstants.DIVIDER })
    .borderRadius(ThemeConstants.RADIUS_CHIP)
    .backgroundColor(ThemeConstants.SOFT_TINT)
  }

  @Builder
  private ManagerCard(params: SourceManagerCardParams, slot: number) {
    Column() {
      if (params.card.offer !== undefined) {
        this.RemoteIndexCard({ entry: params.card.offer!, showDescription: this.catalogStyle.detailed,
          disclosureSection: params.disclosureSection })
      } else {
        this.PackageCard({ card: params.card, disclosureSection: params.disclosureSection })
      }
    }
    .width('100%')
    .id(this.managerList(params.card.offer !== undefined).id(slot, params.card.id))
    .backgroundColor(this.managerList(params.card.offer !== undefined).motion.movingItems() ?
      (this.inModal || this.modalGroupedCards ? komaModalCardSurface() : ThemeConstants.CARD) : Color.Transparent)
    .attributeModifier(this.managerList(params.card.offer !== undefined).cell(params.card.id))
    .gesture(LongPressGesture({ repeat: false }).onAction((): void => {
      if (params.card.offer !== undefined && this.isSourceInstalled(params.card.id)) return
      this.beginSourceSelection(params.card.id)
    }))
  }

  @Builder
  private ManagerCardSurface(row: RepeatItem<SourceManagerRow> | SourceCatalogListRow<SourceManagerRow>, slot: number = 0) {
    Column() {
      GroupedListRowSurface({ first: row.item.first, last: row.item.last,
        movingCells: this.managerList(row.item.cards[0].offer !== undefined).motion.movingItems(),
        surfaceColor: this.inModal || this.modalGroupedCards ? komaModalCardSurface() : ThemeConstants.CARD }) {
        WidePairRow({
          twoColumns: this.usesWideSourceRows,
          topAligned: this.catalogStyle.detailed,
          firstInFront: this.managerList(row.item.cards[0].offer !== undefined).firstInFront(row.item),
          singleDivider: row.item.cards.length > 1,
          trailingCellSurface: this.inModal || this.modalGroupedCards ||
            this.managerList(row.item.cards[0].offer !== undefined).motion.movingItems() ? Color.Transparent : ThemeConstants.CARD,
          first: () => { this.ManagerCard({ card: row.item.cards[0], disclosureSection: row.item.section }, slot) },
          second: () => {
            if (row.item.cards.length > 1) this.ManagerCard({ card: row.item.cards[1], disclosureSection: row.item.section }, slot)
          },
        })
        if (!row.item.last) { WidePairDivider({ twoColumns: this.usesWideSourceRows }) }
      }
    }
    .width('100%')
    .padding({ top: row.item.leadingSpace })
    .transition(TransitionEffect.OPACITY)
    .onSizeChange((_oldSize: SizeOptions, size: SizeOptions): void => {
      if (row.item.language !== undefined) {
        this.languageMotion.rememberHeight(row.item.section, row.item.index, Number(size.height))
      }
    })
  }

  @Builder
  private ManagerDisclosureRows(row: SourceCatalogListRow<SourceManagerRow>) {
    Repeat<SourceManagerRow>(row.item.disclosureRows ?? [])
      .each((card: RepeatItem<SourceManagerRow>) => { this.ManagerCardSurface(card) })
      .key((card: SourceManagerRow): string => card.key)
  }

  @Builder
  private ManagerListRow(row: SourceCatalogListRow<SourceManagerRow>, available: boolean) {
    ListItem() {
      if (row.item.title !== undefined) {
        Column() {
          Row() {
            SectionHeader({ title: `${row.item.title!} (${row.item.count})`,
              actionLabel: row.item.updateHeader && !this.chrome.selecting ? t('source_pkg_update_all') : undefined,
              action: (): void => { void this.updateAllAvailablePackages() },
              expanded: row.item.language === undefined ? undefined : this.managerLanguageExpanded(row.item.language, available),
              onToggle: (bottom?: number): void => {
                const language = row.item.language
                if (language !== undefined) this.toggleManagerLanguage(row.item.section, language, available, row.item.count, bottom)
              } })
              .layoutWeight(1)
            if (this.chrome.selecting && row.item.sourceIds !== undefined) {
              Checkbox()
                .select(this.allSourceIdsSelected(row.item.sourceIds!))
                .selectedColor(ThemeConstants.BRAND_PRIMARY)
                .accessibilityText(row.item.title!)
                // ArkUI also emits onChange for declarative select updates.
                // Only user input may toggle the group, including after select-all.
                .onClick((): void => { this.toggleSourceSelection(row.item.sourceIds!) })
            }
          }
          .width('100%')
          // Grow the existing header item. Inserting virtual rows up front can
          // evict following groups before the first card has been revealed.
          if (row.item.disclosureRows !== undefined) {
            ListDisclosureContent({ progress: this.languageMotion.progress, heightBudget: this.languageMotion.heightBudget,
              content: () => { this.ManagerDisclosureRows(row) } })
            .width('100%')
            .clip(true)
          }
        }
        .width('100%')
        .padding({ top: row.item.leadingSpace })
        .id(this.managerList(available).id(row.slot, row.key))
        .attributeModifier(this.managerList(available).cell(row.key))
      } else {
        this.ManagerCardSurface(row, row.slot)
      }
    }
    .transition(TransitionEffect.OPACITY)
    .zIndex(this.managerList(available).priority(row.item))
  }

  @Builder
  private ManagerRows(available: boolean) {
    // The outer List keeps the layout cache for each tab. A ListItemGroup here
    // repeatedly rebuilds the same offscreen rows during predicted layout.
    LazyForEach(this.managerList(available).data,
      (row: SourceCatalogListRow<SourceManagerRow>) => { this.ManagerListRow(row, available) },
      (row: SourceCatalogListRow<SourceManagerRow>): string => String(row.slot))
  }

  @Computed
  private get recoveryEntries(): SourceIndexEntry[] {
    if (this.recoverySourceId.length === 0) return []
    return this.indexEntries.filter((entry: SourceIndexEntry): boolean => entry.id === this.recoverySourceId)
  }

  @Builder
  private RecoverySourceGroup() {
    ListItem() {
      GroupedListSection({ inModal: this.inModal, title: this.recoverySourceName || this.recoverySourceId }) {
        ConciseListRow({ title: this.recoverySourceId,
          subtitle: t('device_sync_source_identity_hint'), showChevron: false })
        if (this.installedPackage(this.recoverySourceId)?.enabled === false) {
          ListDivider()
          ConciseListRow({ title: t('device_sync_enable_source'), action: (): void => {
            if (setEnabled(this.context(), this.recoverySourceId, true)) this.refreshInstalledPackage(this.recoverySourceId)
          } })
        } else if (this.recoveryEntries.length > 0) {
          ForEach(this.recoveryEntries, (entry: SourceIndexEntry) => {
            ListDivider()
            this.RemoteIndexCard({ entry })
          }, (entry: SourceIndexEntry): string => entry.id + '|' + (entry.repositoryUrl ?? ''))
        } else {
          ListDivider()
          ConciseListRow({
            title: t(Object.keys(this.sourceIndexFailures).length > 0 ?
              'device_sync_error_catalog_unavailable' : 'device_sync_no_catalog_match'),
            subtitle: t('device_sync_try_catalog'), isEnabled: !this.indexFetchBusy,
            action: (): void => { void this.checkInstalledUpdates() },
          })
        }
        ListDivider()
        ConciseListRow({ title: t('device_sync_import_source'),
          isEnabled: !this.importingLocalArchive, action: (): void => { void this.importPackage() } })
      }
    }
  }

  @Builder
  private EmptyPackageList(available: boolean) {
    ListItem() {
      if (available && this.missingIndexPackages.length === 0 &&
        (this.managerCache.updateCheckBusy || this.updateCheckBusy || this.indexFetchBusy)) {
        Text(t('source_pkg_index_loading'))
          .fontSize(ThemeConstants.FONT_SIZE_META)
          .fontColor(ThemeConstants.TEXT_SECONDARY)
          .width('100%')
          .textAlign(TextAlign.Center)
          .padding(ThemeConstants.SPACE_LG)
      } else if (available && this.missingIndexPackages.length === 0 &&
        Object.keys(this.sourceIndexFailures).length > 0) {
        KomaEmptyState({ icon: $r('sys.symbol.arrow_clockwise'), title: t('device_sync_error_catalog_unavailable'),
          message: t('device_sync_try_catalog'), showAction: false })
      } else if (this.chrome.section === (available ? 'available' : 'sources') && this.chrome.search.query.trim().length > 0) {
        KomaEmptyState({ icon: $r('sys.symbol.magnifyingglass'), title: t('source_catalog_search_no_matches'),
          message: t('source_catalog_search_hint'), showAction: false })
      } else if ((this.catalogFilters.active || !this.catalogFilters.showAdult) &&
        (available ? this.missingIndexPackages.length > 0 : this.packages.length > 0)) {
        KomaEmptyState({ icon: $r('sys.symbol.funnel'), title: t('source_catalog_no_matches'),
          message: t('source_catalog_no_matches_hint'), showAction: false })
      } else if (available) {
        KomaEmptyState({ icon: $r('sys.symbol.arrow_down_circle'), title: t('source_pkg_available_empty'),
          message: t('source_pkg_available_empty_hint'), showAction: false })
      } else {
        this.EmptyCard()
      }
    }
  }

  @Builder
  private SourcePackageList(available: boolean) {
    PullRefreshListScaffold({
      horizontalPadding: this.inModal ? 0 : ThemeConstants.SPACE_MD,
      reserveTitleBar: !this.inModal,
      reserveSystemSafeArea: !this.inModal,
      surfaceColor: this.inModal ? Color.Transparent : ThemeConstants.BG_SUB,
      scroller: available ? this.chrome.availableScroller : this.chrome.scroller,
      retainLayoutRows: this.catalogStyle.retaining && this.chrome.section === (available ? 'available' : 'sources'),
      onScrollIndex: (start: number): void => { this.managerList(available).firstVisible = start },
      onListAreaChange: (area: Area): void => {
        if (this.chrome.section === (available ? 'available' : 'sources')) this.languageMotion.setViewport(area)
      },
      pinnedOverlayHeight: this.initialSettingsSourceId.length === 0 && !this.chrome.inlineSections ? SOURCE_MANAGER_SECTIONS_HEIGHT : 0,
      listSpace: 0,
      contentBoundarySpacing: ThemeConstants.SPACE_MD,
      bottomPadding: ThemeConstants.SPACE_XL + (this.showsBatchBar() ? SELECTION_TOOLBAR_CLEARANCE : 0),
      onRefresh: async (): Promise<void> => { await this.checkInstalledUpdates() },
    }) {
      if (this.recoverySourceId.length > 0) {
        this.RecoverySourceGroup()
      } else if (!this.managerList(available).empty) {
        this.ManagerRows(available)
      } else {
        this.EmptyPackageList(available)
      }
    }
  }

  private showsBatchBar(): boolean {
    return this.recoverySourceId.length === 0 && this.initialSettingsSourceId.length === 0 &&
      this.chrome.section !== 'plugins' && (this.chrome.selecting || this.batch.action !== undefined)
  }

  private batchToolbarAction(action: SourcePackageBatchAction, icon: Resource): KomaSelectionToolbarAction {
    const label = this.batchActionLabel(action)
    const count = this.chrome.selecting ? this.selectedBatchTargets(action).length : 0
    return { id: 'source-manager-batch-' + action, icon, label,
      accessibilityText: tf('source_pkg_batch_action_count', label, count),
      enabled: count > 0 && !this.busy && !this.localImport.busy,
      onClick: (): void => { this.requestSelectedBatch(action) } }
  }

  private selectedHealthSources(): SourceManagerCard[] {
    return this.selectableSourceCards.filter((card: SourceManagerCard): boolean =>
      this.chrome.selectedSourceIds.has(card.id) && card.installed?.enabled === true && !this.packageInstallPending(card.id))
  }

  private healthToolbarAction(): KomaSelectionToolbarAction {
    const count = this.chrome.selecting ? this.selectedHealthSources().length : 0
    const running = this.healthBatch.running
    const label = t(running ? 'source_health_stop' : 'source_health_action')
    return { id: 'source-manager-batch-health', icon: running ? $r('sys.symbol.xmark') : $r('sys.symbol.magnifyingglass'),
      label, accessibilityText: running ? label : tf('source_pkg_batch_action_count', t('source_health_title'), count),
      enabled: running || (count > 0 && !this.busy && !this.localImport.busy && this.batch.action === undefined),
      onClick: (): void => { this.healthBatch.toggle(this.selectedHealthSources().map((card): string => card.id)) } }
  }

  @Computed
  private get batchToolbarActions(): KomaSelectionToolbarAction[] {
    if (!this.showsBatchBar()) return []
    return this.chrome.section === 'available'
      ? [this.batchToolbarAction('install', $r('sys.symbol.arrow_down_to_line'))]
      : [
        this.healthToolbarAction(),
        this.batchToolbarAction('update', $r('sys.symbol.arrow_clockwise')),
        this.batchToolbarAction('enable', $r('sys.symbol.checkmark_circle')),
        this.batchToolbarAction('disable', $r('sys.symbol.nosign')),
        this.batchToolbarAction('delete', $r('sys.symbol.trash')),
      ]
  }

  @Computed
  private get batchProgressText(): string {
    return this.batch.action === undefined ? '' : tf('source_pkg_batch_progress', this.batchActionLabel(this.batch.action),
      this.batch.completed, this.batch.total)
  }

  @Builder
  private BatchResultSheet() {
    if (this.batch.result !== undefined) {
      KomaModalScaffold({
        title: t('source_pkg_batch_result'),
        subtitle: tf('source_pkg_batch_summary', this.batch.result!.succeeded,
          this.batch.result!.failures.length, this.batch.result!.skipped),
        onClose: (): void => { this.batchResultSheet.requestClose() },
      }) {
        if (this.batch.result!.refreshFailed) {
          ListItem() {
            Text(t('source_pkg_committed_refresh_failed'))
              .fontSize(ThemeConstants.FONT_SIZE_BODY)
              .fontColor(ThemeConstants.TEXT_SECONDARY)
          }
        }
        if (this.batch.result!.failures.length > 0) {
          ListItem() {
            Button(t('source_pkg_batch_retry_failed'))
              .enabled(this.batch.action === undefined)
              .onClick((): void => {
                if (!this.batchResultSheet.isOpen) return
                this.retryBatchAfterDismiss = true
                this.batchResultSheet.requestClose()
              })
          }
          ForEach(this.batch.result!.failures, (failure: SourcePackageBatchFailure) => {
            ListItem() {
              ConciseListRow({ title: failure.name, subtitle: failure.reason, showChevron: false })
            }
          }, (failure: SourcePackageBatchFailure): string => failure.id)
        }
      }
    }
  }

  build() {
    if (this.languageState.effectiveLocale.length >= 0) {
      Stack({ alignContent: Alignment.Bottom }) {
        Column() {
          this.SourcePackageList(false)
        }
        .visibility(this.chrome.section === 'sources' ? Visibility.Visible : Visibility.Hidden)
        // Retain each list's scroll position after its first visit.
        if (this.chrome.availableVisited && this.initialSettingsSourceId.length === 0 && this.recoverySourceId.length === 0) {
          Column() {
            this.SourcePackageList(true)
          }
          .visibility(this.chrome.section === 'available' ? Visibility.Visible : Visibility.Hidden)
        }
        if (this.chrome.pluginsVisited && this.initialSettingsSourceId.length === 0) {
          ImagePluginsPage({ pinnedOverlayHeight: this.chrome.inlineSections ? 0 : SOURCE_MANAGER_SECTIONS_HEIGHT, embedded: this.inModal })
            .visibility(this.chrome.section === 'plugins' ? Visibility.Visible : Visibility.Hidden)
        }
        if (this.showsBatchBar()) {
          KomaSelectionToolbar({ actions: this.batchToolbarActions, progressText: this.batchProgressText,
            bottomInset: this.inModal ? 0 : this.managerSafeArea.bottomAvoidHeight })
        }
        KomaManagedSheet({ presentation: this.batchResultSheet,
          options: { detents: [SheetSize.MEDIUM, SheetSize.LARGE], scrollSizeMode: ScrollSizeMode.CONTINUOUS,
            enableFloatingDragBar: true },
          onClosed: (): void => {
            const retry = this.retryBatchAfterDismiss
            this.retryBatchAfterDismiss = false
            if (retry && this.settingsRouteActive) this.retrySourceBatch()
          } }) {
          this.BatchResultSheet()
        }
        Column() {
        }
        .width('100%')
        .height('100%')
        .hitTestBehavior(HitTestMode.None)
        KomaManagedSheet({ presentation: this.catalogFiltersSheet,
          keyboardAvoidMode: SheetKeyboardAvoidMode.TRANSLATE_AND_SCROLL }) {
          this.CatalogFiltersContent()
        }
        KomaManagedSheet({ presentation: this.sourceSheet, navigation: this.installedSourceNavigation,
          onClosed: (): void => { this.finishSourceSheetDismissal() } }) {
          this.SourceDetailsSheetContent()
        }
        KomaManagedSheet({ presentation: this.catalogSourceSheet, navigation: this.catalogSourceNavigation,
          onClosed: (): void => { this.catalogSourceNavigation.reset() } }) {
          this.CatalogSourceInfoSheet()
        }
        KomaManagedSheet({ presentation: this.sourceSettingsSheet,
          keyboardAvoidMode: SheetKeyboardAvoidMode.TRANSLATE_AND_SCROLL,
          onClosed: (): void => { this.finishSourceSettingsSheetDismissal() } }) {
          this.SourceSettingsSheetContent()
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.inModal ? Color.Transparent : ThemeConstants.BG_SUB)
    }
  }
}
