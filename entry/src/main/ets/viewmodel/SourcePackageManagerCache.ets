import { mergeSourceIndexCatalog } from '../sourceRuntime/SourceIndexCatalog'
import { SourceIndexMetadataCacheRecord, resolveIndexDocumentUrl } from '../sourceRuntime/SourceIndexMetadata'
import { common } from '@kit.AbilityKit'
import { taskpool } from '@kit.ArkTS'
import { InstalledSourcePackage, isSourcePackageCompatible, listInstalled } from '../sourceRuntime/SourceRuntimeAppRegistry'
import { SourceIndexEntry, SourceIndexRepository, SourceIndexService, SourceIndexFetchResult } from '../sourceRuntime/SourceIndexService'
import { orderSourceIndexLabelsTask, SourceIndexOrderLabel } from '../sourceRuntime/SourceIndexMetadataWorker'
import { compareSourceNames } from '../sourceRuntime/SourceListOrder'
import { resolveSourceLocalizedName } from '../sourceRuntime/SourceLocalizedNames'
import { SourcePresentation } from '../sourceRuntime/SourcePresentation'
import { SourceIdentityIconState } from '../components/ui/ConciseListRow'
import { AppStrings } from '../i18n/AppStrings'
import { connectSourceRuntimeState } from '../state/SourceRuntimeState'
import { SourceCatalogFilters, sourceCatalogRating, sourceMatchesCatalogFilters } from '../model/SourceCatalogPresentation'

function t(name: string): string { return AppStrings.get(name) }
function tf(name: string, ...args: Array<string | number>): string { return AppStrings.format(name, ...args) }
const SOURCE_INDEX_COMPARE_SLICE_MS: number = 4

function sameSourceTranslations(left?: Record<string, string>, right?: Record<string, string>): boolean {
  if (left === right) return true
  if (left === undefined || right === undefined) return false
  const tags = Object.keys(left)
  return tags.length === Object.keys(right).length && tags.every((tag: string): boolean => left[tag] === right[tag])
}

function sameSourcePresentation(left?: SourcePresentation, right?: SourcePresentation): boolean {
  if (left === right) return true
  if (left === undefined || right === undefined || left.version !== right.version ||
    left.defaultLocale !== right.defaultLocale) return false
  const roles = Object.keys(left.texts)
  return roles.length === Object.keys(right.texts).length && roles.every((role: string): boolean =>
    sameSourceTranslations(left.texts[role], right.texts[role]))
}

// Parsed index entries carry both display metadata and installation identity.
// Compare scalar fields directly so an automatic check does not encode every
// complete row twice on the UI thread just to retain unchanged row references.
function sameSourceIndexEntry(left: SourceIndexEntry, right: SourceIndexEntry): boolean {
  return left === right || (
    left.id === right.id && left.repositoryUrl === right.repositoryUrl &&
    left.version === right.version && left.minAppVersion === right.minAppVersion &&
    JSON.stringify(left.requiredHostFeatures) === JSON.stringify(right.requiredHostFeatures) &&
    JSON.stringify(left.optionalHostFeatures) === JSON.stringify(right.optionalHostFeatures) &&
    left.pkg === right.pkg && left.sha256 === right.sha256 &&
    left.icon === right.icon && left.iconUri === right.iconUri &&
    left.changelog?.path === right.changelog?.path && left.changelog?.sha256 === right.changelog?.sha256 &&
    left.changelog?.latestVersion === right.changelog?.latestVersion &&
    left.name === right.name && left.lang === right.lang && left.nsfw === right.nsfw &&
    left.homepage === right.homepage && left.author === right.author &&
    left.description === right.description && left.contentRating === right.contentRating &&
    left.mihonSourceIds?.join(',') === right.mihonSourceIds?.join(',') &&
    sameSourceTranslations(left.localizedNames, right.localizedNames) &&
    sameSourcePresentation(left.presentation, right.presentation)
  )
}

export type SourcePackageUpdateState = 'unknown' | 'checking' | 'latest' | 'update' | 'missing' | 'failed' | 'incomplete'

export interface SourcePackageUpdateStatus {
  sourceId: string
  status: SourcePackageUpdateState
  remoteEntry?: SourceIndexEntry
  remoteIndexUrl?: string
  remoteVersion?: string
  localVersion?: string
  reasonCode?: string
  requiredAppVersion?: string
}

export interface SourcePackageUpdateCandidate {
  entry: SourceIndexEntry
  indexUrl: string
}


// This process owner survives destination creation. Hydrate before pushing the
// route, keep last content while revalidating, and never turn a revisit into a
// new empty/loading list. It is a display cache, never registry authority.
@ObservedV2
export class SourcePackageManagerCache {
  @Trace revision: number = 0
  // The registry, manual changes and the page all replace the published
  // array. Invalidate here, including same-size replacement and restore.
  // Badge and summary readers must never reuse an ID from an older list.
  private packageRows: InstalledSourcePackage[] = []
  private packageIndex: Map<string, InstalledSourcePackage> | undefined = undefined

  get packages(): InstalledSourcePackage[] {
    return this.packageRows
  }

  set packages(rows: InstalledSourcePackage[]) {
    if (this.packageRows === rows) return
    this.packageRows = rows
    this.packageIndex = undefined
  }

  sourceIndexUrl: string = ''
  sourceIndexRepositories: SourceIndexRepository[] = []
  indexEntries: SourceIndexEntry[] = []
  indexIconStates: Record<string, SourceIdentityIconState> = {}
  displayedIndexUrl: string = ''
  sourceIndexFailures: Record<string, string> = {}
  packageUpdateStatuses: SourcePackageUpdateStatus[] = []
  statusText: string = ''
  indexStatusText: string = ''
  updateCheckBusy: boolean = false
  private indexLoadRevision: number = 0
  private scope: string = ''
  private generation: number = 0
  private locale: string = ''
  private installedRevision: number = -1
  private ready: Promise<void> | undefined = undefined
  private automaticStarted: boolean = false
  private checkTail: Promise<void> = Promise.resolve()
  private pendingCheck: Promise<void> | undefined = undefined
  private pendingCheckKey: string = ''
  private checkedSavedUrl: string | undefined = undefined
  private removedSavedIndexes: Set<string> = new Set()
  private checkSummaryKind: 'complete' | 'incomplete' | '' = ''
  private checkSummaryText: string = ''

  // Counts are projections of persisted repository metadata and the current
  // registry, not a second source of truth that can outlive an installed ID.
  get updateCount(): number {
    return this.countUpdates()
  }

  visibleUpdateCount(filters: SourceCatalogFilters): number {
    const hasAdultSources = filters.rating !== 'adult' ||
      this.packages.some((source: InstalledSourcePackage): boolean =>
        sourceCatalogRating(source.nsfw, source.contentRating) === 'adult') ||
      this.indexEntries.some((entry: SourceIndexEntry): boolean =>
        sourceCatalogRating(entry.nsfw, entry.contentRating) === 'adult')
    return this.countUpdates(hasAdultSources ? filters :
      { languages: filters.languages, defaultLanguage: filters.defaultLanguage, allowAllLanguages: filters.allowAllLanguages,
        includedLanguages: filters.includedLanguages, excludedLanguages: filters.excludedLanguages,
        rating: 'all', showAdult: filters.showAdult })
  }

  visibleCheckSummary(statusText: string, filters: SourceCatalogFilters): string {
    if (this.checkSummaryKind.length === 0 || statusText !== this.checkSummaryText) return statusText
    const updates = this.countUpdates(filters)
    if (this.checkSummaryKind === 'incomplete') return tf('source_pkg_check_incomplete', updates)
    let latest = 0
    let missing = 0
    this.packageUpdateStatuses.forEach((status: SourcePackageUpdateStatus): void => {
      if (status.status !== 'latest' && status.status !== 'missing') return
      const source = this.installedPackage(status.sourceId)
      if (source === undefined || !sourceMatchesCatalogFilters(source.lang, source.nsfw, source.contentRating, filters)) return
      if (status.status === 'latest') latest += 1
      else missing += 1
    })
    return tf('source_pkg_check_complete', updates, latest, missing)
  }

  private countUpdates(filters?: SourceCatalogFilters): number {
    return this.checkedUpdateStatuses().filter((status: SourcePackageUpdateStatus): boolean => {
      const source = this.installedPackage(status.sourceId)
      const entry = status.remoteEntry
      return source !== undefined && entry !== undefined && this.updateAvailableFor(source, entry) &&
        (filters === undefined || sourceMatchesCatalogFilters(entry.lang, entry.nsfw, entry.contentRating, filters))
    }).length
  }

  private reconcileUpdates(statuses: SourcePackageUpdateStatus[]): SourcePackageUpdateStatus[] {
    const result: SourcePackageUpdateStatus[] = []
    statuses.forEach((status: SourcePackageUpdateStatus): void => {
      const source = this.installedPackage(status.sourceId)
      if (source === undefined) return
      if (status.status === 'update' && status.remoteEntry !== undefined &&
        !this.updateAvailableFor(source, status.remoteEntry)) {
        result.push({ sourceId: status.sourceId, status: 'latest', localVersion: source.version,
          remoteEntry: status.remoteEntry, remoteIndexUrl: status.remoteIndexUrl,
          remoteVersion: status.remoteVersion, reasonCode: status.reasonCode })
      } else if (status.status !== 'update' || status.remoteEntry !== undefined) {
        result.push(status)
      }
    })
    return result
  }

  private retainUpdatesOnFailure(reasonCode: string): SourcePackageUpdateStatus[] {
    const retained = new Map<string, SourcePackageUpdateStatus>()
    this.reconcileUpdates(this.packageUpdateStatuses).forEach((status: SourcePackageUpdateStatus): void => {
      if (status.status === 'update' && !retained.has(status.sourceId)) retained.set(status.sourceId, status)
    })
    return this.packages.map((source: InstalledSourcePackage): SourcePackageUpdateStatus =>
      retained.get(source.id) ??
      { sourceId: source.id, status: 'failed', localVersion: source.version, reasonCode })
  }

  // Explicit repository edits retire running and queued work, while retaining
  // the last committed display. A text-field draft is never persistence.
  retireCheck(): void {
    this.generation += 1
    this.indexLoadRevision += 1
  }

  rememberSavedIndex(url: string, repositories?: SourceIndexRepository[]): void {
    // A later repositories read must not restore an older active URL after a
    // newer save has completed. Only the save completion owns the active URL.
    if (repositories !== undefined) {
      if (url === this.sourceIndexUrl) {
        const oldUrls = this.sourceIndexUrlsForUpdate(url)
        const repositoriesChanged = JSON.stringify(this.sourceIndexRepositories) !== JSON.stringify(repositories)
        this.sourceIndexRepositories = repositories
        const savedUrls = this.sourceIndexUrlsForUpdate(url)
        oldUrls.forEach((old: string): void => {
          if (savedUrls.indexOf(old) < 0) this.removedSavedIndexes.add(old)
        })
        savedUrls.forEach((saved: string): void => { this.removedSavedIndexes.delete(saved) })
        const statuses = this.packageUpdateStatuses.filter((status: SourcePackageUpdateStatus): boolean =>
          status.remoteIndexUrl === undefined || !this.removedSavedIndexes.has(status.remoteIndexUrl.trim()))
        const statusesChanged = statuses.length !== this.packageUpdateStatuses.length
        if (statusesChanged) {
          this.packageUpdateStatuses = statuses
        }
        // Repository DTOs intentionally are not @Trace. Publish through the
        // shared revision, including name-only edits and background metadata.
        if (repositoriesChanged || statusesChanged) this.revision += 1
      }
      return
    }
    if (url !== this.sourceIndexUrl) {
      this.sourceIndexUrl = url

    }
  }

  invalidate(): void {
    this.retireCheck()
    this.ready = undefined
    this.automaticStarted = false
    this.scope = ''
    this.installedRevision = -1
  }

  async prepare(context: common.UIAbilityContext, locale: string): Promise<void> {
    if (this.scope !== context.filesDir) {
      this.invalidate()
      this.scope = context.filesDir
      this.packages = []
      this.indexEntries = []
      this.indexIconStates = {}
      this.sourceIndexFailures = {}
      this.packageUpdateStatuses = []
      this.removedSavedIndexes.clear()
      this.checkSummaryKind = ''
      this.checkSummaryText = ''
      this.statusText = ''
    }
    const revision = connectSourceRuntimeState().revision
    // Registry imports, replacements, removals and enablement publish this
    // revision. A warm navigation can reuse the same localized projection.
    if (this.installedRevision !== revision || this.locale !== locale) {
      this.prepareInstalledPackages(locale)
      this.installedRevision = revision
    }
    const localeChanged = this.locale !== locale
    this.locale = locale
    if (localeChanged && this.indexEntries.length > 0) this.showIndexEntries(this.displayedIndexUrl, this.indexEntries, this.indexLoadRevision)
    if (this.ready === undefined) this.ready = this.hydrate(context)
    await this.ready
  }

  private prepareInstalledPackages(locale: string): void {
    const current = listInstalled()
    const names = new Map<string, string>()
    current.forEach((source: InstalledSourcePackage): void => {
      names.set(source.id, resolveSourceLocalizedName(source.name, source.localizedNames, locale, source.presentation))
    })
    const previous = new Map<string, InstalledSourcePackage>()
    this.packages.forEach((source: InstalledSourcePackage): void => { previous.set(source.id, source) })
    const collator = new Intl.Collator('zh-CN')
    const packages = current.map((source: InstalledSourcePackage): InstalledSourcePackage => {
      const old = previous.get(source.id)
      return old !== undefined && JSON.stringify(old) === JSON.stringify(source) ? old : source
    }).sort((left: InstalledSourcePackage, right: InstalledSourcePackage): number =>
      compareSourceNames(names.get(left.id) ?? left.name, left.id, names.get(right.id) ?? right.name, right.id, collator))
    if (packages.length !== this.packages.length || packages.some((source: InstalledSourcePackage, index: number): boolean => source !== this.packages[index])) {
      this.packages = packages
      this.packageUpdateStatuses = this.reconcileUpdates(this.packageUpdateStatuses)
      this.revision += 1
    }
  }

  private async hydrate(context: common.UIAbilityContext): Promise<void> {
    const service = new SourceIndexService(context)
    const revision = this.indexLoadRevision
    const scope = this.scope
    try {
      const url = await service.loadSavedUrl()
      const repositories = await service.loadSavedRepositories()
      const cached = await service.loadCachedIndex(url)
      if (revision !== this.indexLoadRevision || scope !== this.scope) return
      this.sourceIndexUrl = url
      this.sourceIndexRepositories = repositories
      const records: SourceIndexMetadataCacheRecord[] = []
      const urls = this.sourceIndexUrlsForUpdate(url)
      for (let index = 0; index < urls.length; index += 1) {
        const indexUrl = urls[index]
        const entries = indexUrl === url ? cached : await service.loadCachedIndex(indexUrl)
        if (revision !== this.indexLoadRevision || scope !== this.scope) return
        if (entries !== undefined) records.push({ url: indexUrl, entries })
      }
      const entries = mergeSourceIndexCatalog(records,
        (left: string, right: string): number => this.compareVersion(left, right),
        (entry: SourceIndexEntry): boolean => isSourcePackageCompatible(entry.minAppVersion, entry.requiredHostFeatures))
      const sorted = await this.orderIndexEntries(entries)
      if (revision !== this.indexLoadRevision || scope !== this.scope) return
      // Installs can finish during sorting. Reconcile against the live package
      // versions when publishing the update badges and repository candidates.
      const cachedUpdates: Record<string, SourcePackageUpdateStatus> = {}
      const installed = new Map(this.packages.map((source: InstalledSourcePackage): [string, InstalledSourcePackage] =>
        [source.id, source]))
      this.packageUpdateStatuses.forEach((status: SourcePackageUpdateStatus): void => {
        if (status.status === 'update' && status.remoteIndexUrl !== undefined && urls.includes(status.remoteIndexUrl)) {
          cachedUpdates[status.sourceId] = status
        }
      })
      for (const record of records) {
        record.entries.forEach((entry: SourceIndexEntry): void => {
          const source = installed.get(entry.id)
          const previous = cachedUpdates[entry.id]
          if (source !== undefined && this.canUpdateFrom(source, entry) &&
            (previous === undefined || this.compareVersion(entry.version, previous.remoteVersion ?? '') > 0)) {
            cachedUpdates[entry.id] = { sourceId: entry.id, status: 'update', remoteEntry: entry,
              remoteIndexUrl: record.url, remoteVersion: entry.version, localVersion: source.version }
          }
        })
      }
      this.packageUpdateStatuses = Object.keys(cachedUpdates).map((id: string): SourcePackageUpdateStatus => cachedUpdates[id])
      this.revision += 1
      this.showIndexEntries(url, sorted ?? entries, revision, sorted !== undefined)
    } catch (_error) {
      this.indexStatusText = tf('source_pkg_index_load_failed', t('source_pkg_reason_unknown'))
    }
  }

  private async orderIndexEntries(entries: SourceIndexEntry[]): Promise<SourceIndexEntry[] | undefined> {
    if (entries.length === 0) return entries
    const locale = this.locale
    const labels = entries.map((entry: SourceIndexEntry): SourceIndexOrderLabel => {
      // Only the name role can affect order. Descriptions and other translated
      // text can be large, and TaskPool serializes arguments on this thread.
      const presentation = entry.presentation
      const names = presentation?.texts['name']
      let namePresentation: SourcePresentation | undefined
      if (presentation !== undefined && names !== undefined) {
        const texts: Record<string, Record<string, string>> = {}
        texts['name'] = names
        namePresentation = { version: presentation.version, defaultLocale: presentation.defaultLocale, texts }
      }
      return { id: entry.id, name: entry.name, localizedNames: names === undefined ? entry.localizedNames : undefined,
        presentation: namePresentation }
    })
    try {
      const order = await taskpool.execute(orderSourceIndexLabelsTask, labels, locale) as number[]
      return locale === this.locale ? order.map((index: number): SourceIndexEntry => entries[index]) : undefined
    } catch (_error) {
      return undefined
    }
  }

  async reloadSavedCatalog(context: common.UIAbilityContext, warmOnline: boolean = false): Promise<void> {
    this.retireCheck()
    await this.hydrate(context)
    if (warmOnline) void this.warmCatalogIcons(context, this.indexLoadRevision).catch((): void => {})
  }

  private async warmCatalogIcons(context: common.UIAbilityContext, revision: number,
    candidates: SourceIndexEntry[] = this.indexEntries): Promise<void> {
    const service = new SourceIndexService(context)
    const entries = this.indexEntries
    const installed = new Set(this.packages.map((source: InstalledSourcePackage): string => source.id))
    const offers = new Map<string, SourceIndexEntry[]>()
    for (const entry of candidates) {
      if (installed.has(entry.id)) continue
      const url = entry.repositoryUrl ?? this.sourceIndexUrl
      const rows = offers.get(url)
      if (rows === undefined) offers.set(url, [entry])
      else rows.push(entry)
    }
    for (const url of offers.keys()) {
      if (revision !== this.indexLoadRevision) return
      await service.loadIndexIcons(url, offers.get(url) ?? [],
        (entry: SourceIndexEntry): void => {
          if (revision !== this.indexLoadRevision || entries !== this.indexEntries) return
          const icon = this.indexIconStates[entry.id]
          if (icon !== undefined) icon.uri = entry.iconUri ?? ''
        }, (): boolean => revision === this.indexLoadRevision && entries === this.indexEntries)
    }
  }

  async prepareMihonCatalog(context: common.UIAbilityContext, locale: string): Promise<void> {
    await this.prepare(context, locale)
    if (this.indexEntries.length === 0 && this.sourceIndexUrlsForUpdate(this.sourceIndexUrl).length > 0) {
      this.revalidateInBackground(context)
      await this.pendingCheck
    }
  }

  revalidateInBackground(context: common.UIAbilityContext): void {
    if (this.automaticStarted) return
    this.automaticStarted = true
    void this.check(context, undefined, false)
  }

  // An installation may finish after the manager route has disappeared. Merge
  // only its actual registry result so a stale page cannot undo other installs.
  recordInstalledPackage(source: InstalledSourcePackage): void {
    const previous = this.installedPackage(source.id)
    if (previous !== undefined && JSON.stringify(previous) === JSON.stringify(source)) return
    this.recordPackageChanges([source], [])
  }

  recordPackageChanges(changed: InstalledSourcePackage[], removed: string[]): void {
    if (changed.length === 0 && removed.length === 0) return
    const affected = new Set(removed.concat(changed.map((source: InstalledSourcePackage): string => source.id)))
    const packages = this.packages.filter((source: InstalledSourcePackage): boolean => !affected.has(source.id))
    packages.push(...changed)
    const locale = this.locale
    const names = new Map<string, string>()
    packages.forEach((item: InstalledSourcePackage): void => {
      names.set(item.id, resolveSourceLocalizedName(item.name, item.localizedNames, locale, item.presentation))
    })
    const collator = new Intl.Collator('zh-CN')
    packages.sort((left: InstalledSourcePackage, right: InstalledSourcePackage): number =>
      compareSourceNames(names.get(left.id) ?? left.name, left.id, names.get(right.id) ?? right.name, right.id, collator))
    this.packages = packages
    this.packageUpdateStatuses = this.reconcileUpdates(this.packageUpdateStatuses)
    if (this.checkSummaryKind.length > 0 && this.statusText === this.checkSummaryText) {
      const latest = this.packageUpdateStatuses.filter((status: SourcePackageUpdateStatus): boolean => status.status === 'latest').length
      const missing = this.packageUpdateStatuses.filter((status: SourcePackageUpdateStatus): boolean => status.status === 'missing').length
      this.checkSummaryText = this.checkSummaryKind === 'incomplete'
        ? tf('source_pkg_check_incomplete', this.updateCount)
        : tf('source_pkg_check_complete', this.updateCount, latest, missing)
      this.statusText = this.checkSummaryText
    }
    this.revision += 1
  }

  recordInstallSelection(entry: SourceIndexEntry, selected: SourceIndexEntry, indexUrl: string): boolean {
    if (entry.id !== selected.id || this.removedSavedIndexes.has(indexUrl) ||
      !this.sourceIndexRepositories.some((item: SourceIndexRepository): boolean =>
        !item.disabled && resolveIndexDocumentUrl(item.url) === indexUrl)) return false
    // Publish the recovered offer, not the old button closure. A concurrently
    // replaced catalog row keeps its newer selection instead of being restored.
    const matches = (item: SourceIndexEntry): boolean => item.id === selected.id &&
      resolveIndexDocumentUrl(item.repositoryUrl ?? this.displayedIndexUrl) === indexUrl &&
      item.version === selected.version && item.pkg === selected.pkg && item.sha256 === selected.sha256
    const previous = this.indexEntries.find((item: SourceIndexEntry): boolean => item.id === selected.id)
    if (previous !== undefined && !matches(previous)) return false
    this.indexEntries = this.indexEntries.map((item: SourceIndexEntry): SourceIndexEntry => matches(item) ? entry : item)
    this.packageUpdateStatuses = this.packageUpdateStatuses.map((status: SourcePackageUpdateStatus): SourcePackageUpdateStatus =>
      status.remoteEntry !== undefined && matches(status.remoteEntry) ?
        { sourceId: status.sourceId, status: status.status, remoteEntry: entry, remoteIndexUrl: indexUrl,
          remoteVersion: entry.version, localVersion: status.localVersion, reasonCode: status.reasonCode,
          requiredAppVersion: status.requiredAppVersion } : status)
    this.retireCheck()
    this.revision += 1
    return true
  }

  capture(expectedRevision: number, retireCheck: boolean, packages: InstalledSourcePackage[], url: string, repositories: SourceIndexRepository[], entries: SourceIndexEntry[],
    icons: Record<string, SourceIdentityIconState>, displayedUrl: string, failures: Record<string, string>,
    statuses: SourcePackageUpdateStatus[], status: string, indexStatus: string): void {
    // Retire an older background publication when this page has performed a
    // newer explicit action. Saving view state does not start another request.
    if (!retireCheck && expectedRevision !== this.revision) return
    if (retireCheck) this.retireCheck()
    const previousPackages = this.packages
    const previousEntries = this.indexEntries
    const previousStatuses = this.packageUpdateStatuses
    this.packages = packages
    // Page disappearance may retain installed rows/status, but an unsubmitted
    // URL must not replace the saved repository or its usable index/icon cache.
    if (url === this.sourceIndexUrl) {
      this.sourceIndexRepositories = repositories
      this.indexEntries = entries
      this.indexIconStates = icons
      this.displayedIndexUrl = displayedUrl
      this.indexStatusText = indexStatus
    }
    this.sourceIndexFailures = failures
    this.packageUpdateStatuses = this.reconcileUpdates(statuses).filter((item: SourcePackageUpdateStatus): boolean =>
      item.remoteIndexUrl === undefined || !this.removedSavedIndexes.has(item.remoteIndexUrl.trim()))
    if (status !== this.checkSummaryText) {
      this.checkSummaryKind = ''
      this.checkSummaryText = ''
    }
    this.statusText = status
    if (previousPackages !== this.packages || previousEntries !== this.indexEntries ||
      previousStatuses.length !== this.packageUpdateStatuses.length ||
      previousStatuses.some((status: SourcePackageUpdateStatus, index: number): boolean =>
        status !== this.packageUpdateStatuses[index])) this.revision += 1
  }

  private previousIndexEntries(url: string): Map<string, SourceIndexEntry> {
    const previous = new Map<string, SourceIndexEntry>()
    if (url === this.displayedIndexUrl) this.indexEntries.forEach((entry: SourceIndexEntry): void => { previous.set(entry.id, entry) })
    return previous
  }

  private retainIndexEntry(previous: Map<string, SourceIndexEntry>, entry: SourceIndexEntry): SourceIndexEntry {
    const old = previous.get(entry.id)
    return old !== undefined && sameSourceIndexEntry(old, entry) ? old : entry
  }

  private showIndexEntries(url: string, entries: SourceIndexEntry[], revision: number, sorted: boolean = false): void {
    if (revision !== this.indexLoadRevision) return
    const previous = this.previousIndexEntries(url)
    this.publishIndexEntries(url, entries.map((entry: SourceIndexEntry): SourceIndexEntry =>
      this.retainIndexEntry(previous, entry)), sorted)
  }

  private async showCheckedIndexEntries(url: string, entries: SourceIndexEntry[], revision: number,
    isCurrent: () => boolean, sorted: boolean): Promise<void> {
    const previous = this.previousIndexEntries(url)
    const next: SourceIndexEntry[] = []
    let sliceStarted = Date.now()
    for (let index = 0; index < entries.length; index += 1) {
      next.push(this.retainIndexEntry(previous, entries[index]))
      if (index + 1 === entries.length || Date.now() - sliceStarted < SOURCE_INDEX_COMPARE_SLICE_MS) continue
      // Chained zero-delay timers can monopolize one native event-loop turn.
      // Keep the previous catalog until the still-current result is complete.
      await new Promise<void>((resolve: () => void) => { setTimeout(resolve, 1) })
      if (revision !== this.indexLoadRevision || !isCurrent()) return
      sliceStarted = Date.now()
    }
    this.publishIndexEntries(url, next, sorted)
  }

  private publishIndexEntries(url: string, next: SourceIndexEntry[], sorted: boolean): void {
    if (!sorted) {
      const names = new Map<string, string>()
      next.forEach((entry: SourceIndexEntry): void => {
        names.set(entry.id, resolveSourceLocalizedName(entry.name, entry.localizedNames, this.locale, entry.presentation))
      })
      const collator = new Intl.Collator('zh-CN')
      next.sort((left: SourceIndexEntry, right: SourceIndexEntry): number =>
        compareSourceNames(names.get(left.id) ?? left.name, left.id, names.get(right.id) ?? right.name, right.id, collator))
    }
    if (Object.keys(this.indexIconStates).length !== next.length ||
      next.some((entry: SourceIndexEntry): boolean => this.indexIconStates[entry.id] === undefined)) {
      const icons: Record<string, SourceIdentityIconState> = {}
      next.forEach((entry: SourceIndexEntry): void => {
        icons[entry.id] = this.indexIconStates[entry.id] ?? new SourceIdentityIconState()
      })
      this.indexIconStates = icons
    }
    if (next.length !== this.indexEntries.length || next.some((entry: SourceIndexEntry, index: number): boolean => entry !== this.indexEntries[index])) this.indexEntries = next
    this.displayedIndexUrl = url
    this.indexStatusText = tf('source_pkg_index_loaded', next.length)
  }

  private installedPackage(sourceId: string): InstalledSourcePackage | undefined {
    if (this.packageIndex === undefined) {
      const index = new Map<string, InstalledSourcePackage>()
      for (const source of this.packages) {
        if (!index.has(source.id)) index.set(source.id, source)
      }
      this.packageIndex = index
    }
    return this.packageIndex.get(sourceId)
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

  private canUpdateFrom(source: InstalledSourcePackage, entry: SourceIndexEntry): boolean {
    return isSourcePackageCompatible(entry.minAppVersion, entry.requiredHostFeatures) && this.updateAvailableFor(source, entry)
  }

  private checkedUpdateStatuses(): SourcePackageUpdateStatus[] {
    return this.packageUpdateStatuses.filter((status: SourcePackageUpdateStatus): boolean => {
      return status.status === 'update' && status.remoteEntry !== undefined && status.remoteIndexUrl !== undefined &&
        this.installedPackage(status.sourceId) !== undefined
    })
  }

  private sourceIndexUrlsForUpdate(activeUrl: string): string[] {
    const urls: string[] = []
    const normalizedActiveUrl = activeUrl.trim()
    if (normalizedActiveUrl.length > 0 && !this.sourceIndexRepositories.some((item: SourceIndexRepository): boolean =>
      item.url === normalizedActiveUrl && item.disabled === true)) {
      urls.push(normalizedActiveUrl)
    }
    this.sourceIndexRepositories.forEach((repository: SourceIndexRepository) => {
      const repositoryUrl = repository.url.trim()
      if (!repository.disabled && repositoryUrl.length > 0 && urls.indexOf(repositoryUrl) < 0) {
        urls.push(repositoryUrl)
      }
    })
    return urls
  }

  private sourceIndexFailureReason(error: Object): string {
    return (error as Error)?.message?.startsWith('source_index_preferences_') ? 'unknown' : 'network_error'
  }

  private sourceRedactedReasonText(reasonCode: string | undefined): string {
    const code = reasonCode ?? 'unknown'
    switch (code) {
      case 'invalid_url':
      case 'network_error':
      case 'http_error':
      case 'invalid_index_format':
      case 'invalid_json':
      case 'invalid_pkg_url':
      case 'app_version_unsupported':
      case 'invalid_response':
      case 'empty_package':
      case 'checksum_mismatch':
      case 'network_not_allowed':
      case 'unsafe_archive_entry':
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
        return this.sourceReasonText(code)
      default:
        return t('source_pkg_reason_redacted')
    }
  }

  private sourceReasonText(reasonCode: string | undefined): string {
    const code = reasonCode ?? 'unknown'
    switch (code) {
      case 'invalid_url':
        return t('source_pkg_reason_invalid_url')
      case 'network_error':
        return t('source_pkg_reason_network_error')
      case 'http_error':
        return t('source_pkg_reason_http_error')
      case 'invalid_index_format':
        return t('source_pkg_reason_invalid_index_format')
      case 'invalid_json':
        return t('source_pkg_reason_invalid_json')
      case 'invalid_pkg_url':
        return t('source_pkg_reason_invalid_pkg_url')
      case 'app_version_unsupported':
        return t('source_pkg_reason_app_version_unsupported')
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

  check(context: common.UIAbilityContext, requestedUrl?: string, warmAllIcons: boolean = true): Promise<void> {
    const generation = this.generation
    const key = `${generation}\n${requestedUrl !== undefined}\n${requestedUrl ?? this.sourceIndexUrl}\n${warmAllIcons}`
    if (this.pendingCheck !== undefined && this.pendingCheckKey === key) return this.pendingCheck
    const result = this.checkTail.then((): Promise<void> => generation === this.generation
      ? this.refresh(context, requestedUrl, warmAllIcons) : Promise.resolve())
    this.checkTail = result.catch((): void => {})
    this.pendingCheck = result
    this.pendingCheckKey = key
    void result.finally((): void => {
      if (this.pendingCheck === result) {
        this.pendingCheck = undefined
        this.pendingCheckKey = ''
      }
    }).catch((): void => {})
    return result
  }

  private async refresh(context: common.UIAbilityContext, requestedUrl?: string, warmAllIcons: boolean = true): Promise<void> {
    const revision = ++this.indexLoadRevision
    const packages = this.packages
    // Collect into a detached draft. No partially fetched repository or status
    // may escape into the first paint, or change a live list between responses.
    const draft = new SourcePackageManagerCache()
    draft.packages = packages
    draft.sourceIndexUrl = requestedUrl ?? this.sourceIndexUrl
    draft.sourceIndexRepositories = this.sourceIndexRepositories
    draft.indexEntries = this.indexEntries
    draft.indexIconStates = this.indexIconStates
    draft.displayedIndexUrl = this.displayedIndexUrl
    draft.packageUpdateStatuses = this.packageUpdateStatuses
    draft.locale = this.locale
    await draft.collectCheck(context, requestedUrl !== undefined,
      (): boolean => revision === this.indexLoadRevision && packages === this.packages)
    if (revision !== this.indexLoadRevision || packages !== this.packages) return
    let changed = false
    if (draft.checkedSavedUrl !== undefined && this.sourceIndexUrl !== draft.checkedSavedUrl) {
      this.sourceIndexUrl = draft.checkedSavedUrl
      changed = true
    }
    if (draft.checkedSavedUrl !== undefined) this.removedSavedIndexes.delete(draft.checkedSavedUrl.trim())
    if (draft.indexEntries !== this.indexEntries) {
      if (draft.locale !== this.locale) {
        draft.locale = this.locale
        draft.showIndexEntries(draft.displayedIndexUrl, draft.indexEntries, draft.indexLoadRevision)
      }
      this.indexEntries = draft.indexEntries
      this.indexIconStates = draft.indexIconStates
      this.displayedIndexUrl = draft.displayedIndexUrl
      changed = true
    }
    if (JSON.stringify(draft.packageUpdateStatuses) !== JSON.stringify(this.packageUpdateStatuses)) {
      this.packageUpdateStatuses = draft.packageUpdateStatuses
      changed = true
    }
    if (JSON.stringify(draft.sourceIndexFailures) !== JSON.stringify(this.sourceIndexFailures)) {
      this.sourceIndexFailures = draft.sourceIndexFailures
      changed = true
    }
    this.sourceIndexRepositories = draft.sourceIndexRepositories
    if (this.statusText !== draft.statusText || this.indexStatusText !== draft.indexStatusText) changed = true
    this.statusText = draft.statusText
    this.checkSummaryKind = draft.checkSummaryKind
    this.checkSummaryText = draft.checkSummaryText
    this.indexStatusText = draft.indexStatusText
    if (changed) this.revision += 1
    // Startup checks publish metadata and update badges. Only catalog rows or
    // their detail sheets request artwork; refreshing an already requested row
    // still replaces an old version and retries a failed load.
    const icons = warmAllIcons ? this.indexEntries : this.indexEntries.filter((entry: SourceIndexEntry): boolean => {
      const state = this.indexIconStates[entry.id]
      return state !== undefined && state.automaticRequestKey.length > 0 &&
        (state.uri.length === 0 || state.automaticRequestKey !==
          `${entry.repositoryUrl ?? this.sourceIndexUrl}\n${entry.version}\n${entry.icon}`)
    })
    if (icons.length > 0) void this.warmCatalogIcons(context, revision, icons).catch((): void => {})
  }

  private async collectCheck(context: common.UIAbilityContext, saveRequestedUrl: boolean,
    isCurrent: () => boolean): Promise<void> {
    if (this.updateCheckBusy) {
      return
    }
    const url = this.sourceIndexUrl.trim()
    if (url.length === 0) {
      return
    }
    const revision = ++this.indexLoadRevision
    const packages = this.packages
    const service = new SourceIndexService(context)
    const count = this.packages.length
    console.info('[SourcePackageUpdate] step=check_start count=' + count)
    this.updateCheckBusy = true
    // The summary owns the in-flight indicator. Keep the last known per-source
    // results (and their groups) until this check has a replacement result.
    try {
      // Background and ordinary refreshes use the committed subscription.
      // Only an explicit URL choice changes its saved activity and order.
      if (saveRequestedUrl) {
        await service.saveUrl(url)
        this.checkedSavedUrl = url
      }
      const repositories = await service.loadSavedRepositories()
      if (revision !== this.indexLoadRevision || !isCurrent()) return
      this.sourceIndexRepositories = repositories
      const updateIndexUrls = this.sourceIndexUrlsForUpdate(url)
      if (updateIndexUrls.length === 0) {
        this.showIndexEntries(url, [], revision)
        this.packageUpdateStatuses = []
        this.sourceIndexFailures = {}
        this.statusText = t('source_subscription_none_enabled')
        this.checkSummaryKind = ''
        return
      }
      const candidates: Record<string, SourcePackageUpdateCandidate> = {}
      const records: SourceIndexMetadataCacheRecord[] = []
      const successfulRecords: SourceIndexMetadataCacheRecord[] = []
      const indexFailures: Record<string, string> = {}
      let loadedIndexCount = 0
      let failedIndexCount = 0
      let firstFailureReason = 'network_error'
      for (let index = 0; index < updateIndexUrls.length; index += 1) {
        const indexUrl = updateIndexUrls[index]
        const result: SourceIndexFetchResult = await service.fetchIndex(indexUrl)
        if (revision !== this.indexLoadRevision || packages !== this.packages || !isCurrent()) return
        if (!result.ok) {
          failedIndexCount += 1
          firstFailureReason = result.reasonCode ?? firstFailureReason
          indexFailures[indexUrl] = result.reasonCode ?? 'network_error'
          const cached = await service.loadCachedIndex(indexUrl)
          if (revision !== this.indexLoadRevision || !isCurrent()) return
          records.push({ url: indexUrl, entries: cached ?? this.indexEntries.filter((entry: SourceIndexEntry): boolean =>
            (entry.repositoryUrl ?? this.displayedIndexUrl) === indexUrl) })
          continue
        }
        loadedIndexCount += 1
        const record: SourceIndexMetadataCacheRecord = { url: indexUrl, entries: result.entries }
        records.push(record)
        successfulRecords.push(record)
      }
      if (failedIndexCount > 0) {
        records.sort((a: SourceIndexMetadataCacheRecord, b: SourceIndexMetadataCacheRecord): number =>
          Number(indexFailures[a.url] !== undefined) - Number(indexFailures[b.url] !== undefined))
      }
      const entries = mergeSourceIndexCatalog(records,
        (left: string, right: string): number => this.compareVersion(left, right),
        (entry: SourceIndexEntry): boolean => isSourcePackageCompatible(entry.minAppVersion, entry.requiredHostFeatures))
      const sorted = await this.orderIndexEntries(entries)
      if (revision !== this.indexLoadRevision || packages !== this.packages || !isCurrent()) return
      await this.showCheckedIndexEntries(url, sorted ?? entries, revision, isCurrent, sorted !== undefined)
      if (revision !== this.indexLoadRevision || packages !== this.packages || !isCurrent()) return
      if (loadedIndexCount === 0) {
        this.sourceIndexFailures = indexFailures
        // No repository answered, so previously known updates remain usable.
        this.packageUpdateStatuses = this.retainUpdatesOnFailure(firstFailureReason)
        this.statusText = tf('source_pkg_check_failed', this.sourceRedactedReasonText(firstFailureReason))
        console.info('[SourcePackageUpdate] step=check_done retained_updates=' + this.updateCount +
          ' failed=' + this.packageUpdateStatuses.filter((status: SourcePackageUpdateStatus): boolean => status.status === 'failed').length)
        return
      }
      // Reuse the displayed catalog when every endpoint answered. On partial
      // failure cached rows can stay visible, but cannot become fresh updates.
      const available = failedIndexCount === 0 ? entries : mergeSourceIndexCatalog(successfulRecords,
        (left: string, right: string): number => this.compareVersion(left, right),
        (entry: SourceIndexEntry): boolean => isSourcePackageCompatible(entry.minAppVersion, entry.requiredHostFeatures))
      available.forEach((entry: SourceIndexEntry): void => {
        if (entry.repositoryUrl !== undefined) candidates[entry.id] = { entry, indexUrl: entry.repositoryUrl }
      })

      let updateCount = 0
      let latestCount = 0
      let missingCount = 0
      const nextStatuses: SourcePackageUpdateStatus[] = []
      const retainedUpdates: Record<string, SourcePackageUpdateCandidate> = {}
      if (failedIndexCount > 0) {
        this.checkedUpdateStatuses().forEach((status: SourcePackageUpdateStatus): void => {
          retainedUpdates[status.sourceId] = {
            entry: status.remoteEntry as SourceIndexEntry,
            indexUrl: status.remoteIndexUrl as string,
          }
        })
      }
      this.packages.forEach((source: InstalledSourcePackage) => {
        let candidate = candidates[source.id]
        const retained = retainedUpdates[source.id]
        if (retained !== undefined && this.canUpdateFrom(source, retained.entry) &&
          (candidate === undefined || this.compareVersion(retained.entry.version, candidate.entry.version) > 0)) {
          candidate = retained
        }
        const entry = candidate?.entry
        if (entry !== undefined && entry.version.length > 0 && source.version.length > 0 &&
          this.canUpdateFrom(source, entry)) {
          updateCount += 1
          nextStatuses.push({
            sourceId: source.id,
            status: 'update',
            remoteEntry: entry,
            remoteIndexUrl: candidate?.indexUrl,
            remoteVersion: entry.version,
            localVersion: source.version,
          })
          return
        }
        // A failed repository may contain a newer version or the missing ID.
        // The adopted partial-check contract retains positive updates only;
        // it cannot establish either negative conclusion across all indexes.
        if (failedIndexCount > 0) {
          nextStatuses.push({ sourceId: source.id, status: 'incomplete', localVersion: source.version })
          return
        }
        if (entry === undefined) {
          missingCount += 1
          nextStatuses.push({ sourceId: source.id, status: 'missing', localVersion: source.version })
          return
        }
        latestCount += 1
        nextStatuses.push({
          sourceId: source.id,
          status: 'latest',
          remoteEntry: entry,
          remoteIndexUrl: candidate?.indexUrl,
          remoteVersion: entry.version,
          localVersion: source.version,
        })
      })
      this.packageUpdateStatuses = nextStatuses
      this.sourceIndexFailures = failedIndexCount > 0 ? indexFailures : {}
      this.statusText = failedIndexCount > 0
        ? tf('source_pkg_check_incomplete', updateCount)
        : tf('source_pkg_check_complete', updateCount, latestCount, missingCount)
      this.checkSummaryKind = failedIndexCount > 0 ? 'incomplete' : 'complete'
      this.checkSummaryText = this.statusText
      console.info('[SourcePackageUpdate] step=check_done update=' + updateCount + ' latest=' + latestCount + ' missing=' + missingCount +
        ' failed_indexes=' + failedIndexCount)
    } catch (_error) {
      if (revision !== this.indexLoadRevision || !isCurrent()) return
      this.packageUpdateStatuses = this.retainUpdatesOnFailure(this.sourceIndexFailureReason(_error))
      this.statusText = tf('source_pkg_check_failed', this.sourceRedactedReasonText(this.sourceIndexFailureReason(_error)))
      console.info('[SourcePackageUpdate] step=check_done retained_updates=' + this.updateCount +
        ' failed=' + this.packageUpdateStatuses.filter((status: SourcePackageUpdateStatus): boolean => status.status === 'failed').length)
    } finally {
      this.updateCheckBusy = false
      if (revision === this.indexLoadRevision) this.revision += 1
    }
  }
}

export const appSourcePackageManagerCache: SourcePackageManagerCache = new SourcePackageManagerCache()
