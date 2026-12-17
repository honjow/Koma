import type { ReaderSessionConfig, ReaderSessionStore } from './ReaderSessionStore'
import { taskpool } from '@kit.ArkTS'
import { normalizedTitleMatchQuality, normalizeSearchText } from './CrossSearchText'
import { matchWebDavTitles, WebDavTitleMatch } from './WebDavSearchTask'
import { appSourceCatalogFilters } from '../state/SourceCatalogFilterState'
import { sourceCatalogRating } from './SourceCatalogPresentation'
import {
  DEFAULT_SEARCH_MATCH_MODE,
  searchTitleMatcher,
  SearchMatchMode,
} from './SearchMatchMode'
import { LocalLibrarySearchDocument, LocalLibrarySearchMatch, searchLocalLibraryTask } from './LocalLibrarySearchTask'
import { isPrivateLibraryComic, privateLibraryCategoryIds, showLibraryComic } from './LibraryPrivacyVisibility'
import { LibrarySearchSource, parseLibrarySearchQuery, libraryQueryNeedsReadState } from './LibrarySearchQuery'
import { comicSmartSourceKey } from './LibrarySmartCategory'
import { SourceWebChallengeGate, SourceWebChallengeReceipt } from '../sourceRuntime/SourceWebChallengeGate'
import { newSourceRuntimeOperationGuardId } from '../sourceRuntime/SourceRuntimeOperationGuard'
import { clearSourceRejectedRequest, selectSourceRejectedRequest } from '../sourceRuntime/SourceRuntimeHttpTransport'
import { appSourceSettingsStore } from '../sourceRuntime/SourceSettingsStore'
import { SourceRuntimeError } from './SourceRuntimeError'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { common } from '@kit.AbilityKit'
import {
  Chapter,
  Comic,
  ComicSourceKind,
  comicDisplayAuthor,
  isDeferredFolderArchiveChapter,
} from './ComicModels'
import { LibraryStore } from './LibraryStore'
import { webDavReading, webDavComic, webDavItemTitle } from './WebDavReading'
import { appReaderSessionStore } from './ReaderSessionStore'
import { RemoteServerStore } from './RemoteServerStore'
import { SourceCoverHeaders, SourceManga } from './SourceModels'
import { BrowseViewModel } from '../viewmodel/BrowseViewModel'
import { KomgaSeriesDto } from '../remote/KomgaModels'
import { suwayomiComicId, suwayomiCover } from '../remote/SuwayomiModels'
import {
  KavitaSearchResultDto,
  KavitaSeriesDto,
} from '../remote/KavitaModels'
import {
  opdsCover,
  resolveOpdsHref,
} from '../remote/OpdsParser'
import {
  OpdsBookDto,
  OpdsCatalogDto,
  OpdsLink,
  OpdsParseResult,
} from '../remote/OpdsModels'
import { DavComicCandidateKind, DavResource } from '../remote/WebDavModels'
import { WebDavClient } from '../remote/WebDavClient'
import { appSourceRuntimeRegistry, sourceDisplayName } from '../sourceRuntime/SourceRuntimeAppRegistry'
import { SourceRuntimeSearchSource } from '../sourceRuntime/SourceRuntimeRegistry'
import {
  CrossSearchSectionState,
  SearchDiagnostic,
  safeSearchDiagnostic,
  searchStateUserText,
} from './SearchStateMapper'
import { AppStrings } from '../i18n/AppStrings'

export type CrossSearchSourceKind = 'local' | 'komga' | 'kavita' | 'suwayomi' | 'opds' | 'webdav' | 'wasm'
export type CrossSearchSourceFilter = 'all' | 'local' | 'private' | 'source' | 'pinned'
export type CrossSearchMatchQuality = 'title_exact' | 'title_prefix' | 'title_contains' | 'metadata_prefix' | 'metadata_contains' | 'weak'

export interface CrossSearchResultItem {
  id: string
  title: string
  subtitle: string
  countSubtitle?: boolean
  sourceKind: CrossSearchSourceKind
  sourceLabel: string
  remoteServerId?: string
  coverUri?: string
  coverHeaders?: SourceCoverHeaders
  localComicId?: string
  sourceId?: string
  sourceMangaId?: string
  sourceMangaUrl?: string
  komgaSeriesId?: string
  kavitaLibraryId?: number
  kavitaSeriesId?: string
  suwayomiMangaId?: number
  suwayomiSourceName?: string
  opdsFeedUrl?: string
  opdsSearchQuery?: string
  opdsPublicationId?: string
  webDavRootUrl?: string
  webDavHref?: string
  webDavPathSegments?: string[]
  webDavIsCollection?: boolean
  matchQuality?: CrossSearchMatchQuality
  matchScore?: number
}

export interface CrossSearchSection {
  id: string
  title: string
  sourceKind: CrossSearchSourceKind
  loading: boolean
  state: CrossSearchSectionState
  resultCount: number
  diagnosticCode: string
  errorText: string
  items: CrossSearchResultItem[]
  hasMore?: boolean
  webChallenge?: SourceWebChallengeReceipt
  authentication?: SourceWebChallengeReceipt
}

interface SourceSearchOutcome {
  section: CrossSearchSection
}

interface PagedSearchRun {
  cancelled: boolean
  matchMode: SearchMatchMode
  webChallengeCurrent?: () => boolean
}

interface WebDavSearchRun {
  cancelled: boolean
  matchMode: SearchMatchMode
  resources: DavResource[]
  serverId?: string
  client?: WebDavClient
  diagnostic?: SearchDiagnostic
}

const KOMGA_PAGE_SIZE: number = 20
const SOURCE_PAGE_SIZE: number = 20

export function normalizeCrossSearchText(value: string): string { return normalizeSearchText(value) }

export function isCrossSearchQueryMeaningful(value: string): boolean {
  return normalizeCrossSearchText(value).length > 0
}

export class CrossSearchService {
  private context: common.UIAbilityContext
  private remoteStore: RemoteServerStore
  private sourceViewModel: BrowseViewModel
  private libraryStore: LibraryStore
  private shelfReader?: ReaderSessionStore
  private pagedSearchRuns: PagedSearchRun[] = []
  private webChallengeGates: Map<string, SourceWebChallengeGate> = new Map<string, SourceWebChallengeGate>()
  private webChallengeHandles: Map<string, string> = new Map<string, string>()
  private webDavSearchRun?: WebDavSearchRun = undefined

  constructor(context: common.UIAbilityContext, libraryStore: LibraryStore, shelfReader?: ReaderSessionStore) {
    this.shelfReader = shelfReader
    this.context = context
    this.libraryStore = libraryStore
    this.remoteStore = new RemoteServerStore(context)
    this.sourceViewModel = new BrowseViewModel(appSourceRuntimeRegistry)
  }

  async search(
    query: string,
    sourceFilter: CrossSearchSourceFilter = 'all',
    onSectionResolved: ((section: CrossSearchSection) => void) | undefined = undefined,
    webChallengeCurrent: (() => boolean) | undefined = undefined,
    sourceIds: string[] | undefined = undefined,
    librarySource: LibrarySearchSource | undefined = undefined,
    onSourcePlan?: (sourceIds: string[]) => void,
    matchMode: SearchMatchMode = DEFAULT_SEARCH_MATCH_MODE,
    pinnedIds: string[] = [],
    privateShelfAccess?: () => boolean,
  ): Promise<CrossSearchSection[]> {
    this.cancelPendingSearch()
    const normalizedQuery = query.trim()
    if (normalizedQuery.length === 0 && librarySource === undefined) {
      return []
    }
    if (librarySource === undefined && !isCrossSearchQueryMeaningful(normalizedQuery)) {
      return []
    }
    const trace = DiagnosticLogger.begin('search', 'query', 'length=' + normalizedQuery.length + ' filter=' + sourceFilter)
    // Library predicates never become literal queries sent to online providers.
    // Migration's provider-only search keeps its existing query contract.
    if (privateShelfAccess !== undefined ||
      (sourceIds === undefined && (librarySource !== undefined || parseLibrarySearchQuery(normalizedQuery).libraryOnly))) {
      try {
        const outcome = await this.searchLocal(normalizedQuery, librarySource, matchMode, privateShelfAccess)
        if (privateShelfAccess !== undefined && !privateShelfAccess()) return []
        onSectionResolved?.(outcome.section)
        trace.finish('completed', 'scope=library')
        return [outcome.section]
      } catch (error) { trace.fail(error as Error); throw error as Error }
    }
    const tasks: Promise<SourceSearchOutcome>[] = []
    if (this.sourceMatchesFilter('local', sourceFilter)) {
      // Local matching runs in the worker pool and can wait behind other work.
      // A network deadline must not discard its eventual, valid library result.
      tasks.push(this.searchLocal(normalizedQuery, undefined, matchMode).catch((error: Error): SourceSearchOutcome => {
        return { section: this.errorSection('local', this.shelfTitle(), 'local', safeSearchDiagnostic(error)) }
      }))
    }
    const privateKinds: CrossSearchSourceKind[] = ['komga', 'kavita', 'suwayomi', 'opds', 'webdav']
    for (const kind of privateKinds) {
      if (this.sourceMatchesFilter(kind, sourceFilter)) {
        tasks.push(this.searchPrivateSection(kind, normalizedQuery, matchMode, onSectionResolved))
      }
    }

    const sourceRun: PagedSearchRun = { cancelled: false, webChallengeCurrent, matchMode }
    this.pagedSearchRuns.push(sourceRun)
    const sourcePlan = this.sourceMatchesFilter('wasm', sourceFilter) ?
      this.selectedSourceSummaries(sourceIds, pinnedIds, sourceFilter === 'pinned') : []
    onSourcePlan?.(sourcePlan.map((source: SourceRuntimeSearchSource): string => source.sourceId))
    const sourceTasks: Promise<SourceSearchOutcome>[] =
      sourcePlan.map((source: SourceRuntimeSearchSource) => {
        // Use the same execution and HTTP deadlines as source-internal search.
        return this.searchWasmSource(source, normalizedQuery, sourceRun, onSectionResolved)
      })
    const reportedTasks = tasks.concat(sourceTasks).map((task: Promise<SourceSearchOutcome>) => {
      return task.then((outcome: SourceSearchOutcome): SourceSearchOutcome => {
        if (onSectionResolved !== undefined) {
          onSectionResolved(outcome.section)
        }
        return outcome
      })
    })
    let outcomes: SourceSearchOutcome[]
    try { outcomes = await Promise.all(reportedTasks) }
    catch (error) { trace.fail(error as Error); throw error as Error }
    const sections = outcomes.map((outcome: SourceSearchOutcome): CrossSearchSection => outcome.section)
    trace.finish('completed', 'sections=' + sections.length + ' results=' + sections.reduce((sum: number, section: CrossSearchSection) => sum + section.resultCount, 0))
    return sections
  }

  // A retry belongs to one provider. It must neither cancel the other providers
  // nor dispatch a local predicate or private-shelf search to a server.
  async searchPrivateSection(kind: CrossSearchSourceKind, query: string, matchMode: SearchMatchMode,
    onConfigured?: (section: CrossSearchSection) => void): Promise<SourceSearchOutcome> {
    if (!isCrossSearchQueryMeaningful(query) || parseLibrarySearchQuery(query).libraryOnly) {
      throw new Error('invalid_private_search')
    }
    if (kind === 'webdav') {
      const run: WebDavSearchRun = { cancelled: false, resources: [], matchMode }
      this.webDavSearchRun = run
      try {
        return await this.searchWebDav(query, run, onConfigured)
      } finally {
        if (this.webDavSearchRun === run) this.webDavSearchRun = undefined
      }
    }
    const run: PagedSearchRun = { cancelled: false, matchMode }
    this.pagedSearchRuns.push(run)
    try {
      if (kind === 'komga') return await this.searchKomga(query, run, onConfigured)
      if (kind === 'suwayomi') return await this.searchSuwayomi(query, run, onConfigured)
      if (kind === 'kavita') return await this.searchKavita(query, run, onConfigured)
      if (kind === 'opds') return await this.searchOpds(query, run, onConfigured)
      throw new Error('invalid_private_provider')
    } finally {
      const index = this.pagedSearchRuns.indexOf(run)
      if (index >= 0) this.pagedSearchRuns.splice(index, 1)
    }
  }

  cancelPendingSearch(): void {
    this.cancelWebChallenges()
    this.pagedSearchRuns.forEach((run: PagedSearchRun) => { run.cancelled = true })
    this.pagedSearchRuns = []
    // Mark queued source calls obsolete before they enter WAMR, and stop
    // directory traversal before it can issue any further PROPFIND calls.
    if (this.webDavSearchRun !== undefined) this.webDavSearchRun.cancelled = true
    this.webDavSearchRun = undefined
  }

  // Global search owns one gate per source. Clearing keeps its sequence, so a
  // retired query cannot collide with a later receipt for that same source.
  cancelWebChallenges(): void {
    this.webChallengeGates.forEach((gate: SourceWebChallengeGate) => { gate.clear() })
    this.webChallengeHandles.forEach((handle: string, sourceId: string) => {
      clearSourceRejectedRequest(sourceId, handle)
    })
    this.webChallengeHandles.clear()
  }

  claimWebChallenge(receipt: SourceWebChallengeReceipt, visible: boolean): boolean {
    return this.webChallengeGates.get(receipt.sourceId)?.claim(receipt.id, visible) ?? false
  }

  canRetryWebChallenge(receipt: SourceWebChallengeReceipt, visible: boolean): boolean {
    return visible && (this.webChallengeGates.get(receipt.sourceId)?.isCurrentClaim(receipt.id) ?? false)
  }

  releaseAuthentication(receipt: SourceWebChallengeReceipt): SourceWebChallengeReceipt | undefined {
    return this.webChallengeGates.get(receipt.sourceId)?.releaseLogin(receipt.id) ?? undefined
  }

  cancelWebChallenge(receipt: SourceWebChallengeReceipt): void {
    const cancelled = this.webChallengeGates.get(receipt.sourceId)?.cancel(receipt.id) ?? false
    if (cancelled && receipt.requestHandle !== undefined) {
      clearSourceRejectedRequest(receipt.sourceId, receipt.requestHandle)
      if (this.webChallengeHandles.get(receipt.sourceId) === receipt.requestHandle) this.webChallengeHandles.delete(receipt.sourceId)
    }
  }

  async completeWebChallenge(receipt: SourceWebChallengeReceipt, visible: boolean): Promise<boolean> {
    try {
      return await this.webChallengeGates.get(receipt.sourceId)?.complete(receipt.id, visible) ?? false
    } finally {
      if (receipt.requestHandle !== undefined) {
        clearSourceRejectedRequest(receipt.sourceId, receipt.requestHandle)
        if (this.webChallengeHandles.get(receipt.sourceId) === receipt.requestHandle) this.webChallengeHandles.delete(receipt.sourceId)
      }
    }
  }

  private sourceWebChallengeGuard(source: SourceRuntimeSearchSource, run: PagedSearchRun): () => boolean {
    const entry = appSourceRuntimeRegistry.lookup(source.sourceId).entry
    const settingsRevision = appSourceSettingsStore.revisionForSource(source.sourceId)
    return (): boolean => !run.cancelled && entry !== undefined && entry.enabled &&
      appSourceRuntimeRegistry.lookup(source.sourceId).entry === entry &&
      appSourceSettingsStore.revisionForSource(source.sourceId) === settingsRevision &&
      (run.webChallengeCurrent?.() ?? true)
  }

  private ensureWebDavSearchActive(run: WebDavSearchRun): void {
    if (run.cancelled) throw new Error('search_cancelled')
  }

  private selectedSourceSummaries(sourceIds: string[] | undefined, pinnedIds: string[],
    pinnedOnly: boolean): SourceRuntimeSearchSource[] {
    const requested = sourceIds ?? (pinnedOnly ? pinnedIds : undefined)
    const allInstalled = appSourceRuntimeRegistry.listInstalledSearchSources(
      requested === undefined ? undefined : new Set<string>(requested))
    // Discovery follows the opt-in. Explicit source IDs still belong to migration or replay.
    const installed = sourceIds === undefined && !appSourceCatalogFilters.showAdult ?
      allInstalled.filter((source: SourceRuntimeSearchSource): boolean =>
        sourceCatalogRating(source.nsfw, source.contentRating) !== 'adult') : allInstalled
    const priority = sourceIds ?? pinnedIds
    if (sourceIds === undefined && priority.length === 0 && !pinnedOnly) return installed
    const byId = new Map<string, SourceRuntimeSearchSource>()
    installed.forEach((source: SourceRuntimeSearchSource): void => { byId.set(source.sourceId, source) })
    const ordered: SourceRuntimeSearchSource[] = []
    for (const id of priority) {
      const source = byId.get(id)
      if (source !== undefined) {
        ordered.push(source)
        byId.delete(id)
      }
    }
    // Explicit IDs belong to migration or replay. Normal search promotes pins
    // in the same plan used by pending rows and final results.
    return sourceIds === undefined && !pinnedOnly ? ordered.concat(Array.from(byId.values())) : ordered
  }

  // The server shelf uses the same local search worker as the phone shelf.
  // Its pending, failed and ready sections must all identify the same scope.
  private shelfTitle(): string {
    return AppStrings.get(this.shelfReader ? 'suwayomi_library' : 'tab_library')
  }

  pendingSections(sourceFilter: CrossSearchSourceFilter = 'all', sourceIds?: string[],
    pinnedIds: string[] = []): CrossSearchSection[] {
    const sections: CrossSearchSection[] = []
    if (this.sourceMatchesFilter('local', sourceFilter)) {
      sections.push(this.stateSection('local', this.shelfTitle(), 'local', 'running'))
    }
    if (this.sourceMatchesFilter('komga', sourceFilter)) {
      sections.push(this.stateSection('komga', AppStrings.get('route_komga_title'), 'komga', 'running', 'configuration_loading'))
    }
    if (this.sourceMatchesFilter('kavita', sourceFilter)) {
      sections.push(this.stateSection('kavita', AppStrings.get('route_kavita_title'), 'kavita', 'running', 'configuration_loading'))
    }
    if (this.sourceMatchesFilter('suwayomi', sourceFilter)) {
      sections.push(this.stateSection('suwayomi', AppStrings.get('route_suwayomi_title'), 'suwayomi', 'running', 'configuration_loading'))
    }
    if (this.sourceMatchesFilter('opds', sourceFilter)) {
      sections.push(this.stateSection('opds', AppStrings.get('route_opds_title'), 'opds', 'running', 'configuration_loading'))
    }
    if (this.sourceMatchesFilter('webdav', sourceFilter)) {
      sections.push(this.stateSection('webdav', AppStrings.get('route_webdav_title'), 'webdav', 'running', 'configuration_loading'))
    }
    if (this.sourceMatchesFilter('wasm', sourceFilter)) {
      this.selectedSourceSummaries(sourceIds, pinnedIds, sourceFilter === 'pinned')
        .forEach((source: SourceRuntimeSearchSource) => {
          sections.push(this.sourceSupportsSearch(source) ?
            this.stateSection(`wasm:${source.sourceId}`, source.displayName, 'wasm', 'running') :
            this.stateSection(`wasm:${source.sourceId}`, source.displayName, 'wasm', 'unsupported', 'search_not_supported'))
        })
    }
    return sections
  }

  private sourceMatchesFilter(sourceKind: CrossSearchSourceKind, sourceFilter: CrossSearchSourceFilter): boolean {
    if (sourceFilter === 'all') {
      return true
    }
    if (sourceFilter === 'local') {
      return sourceKind === 'local'
    }
    if (sourceFilter === 'source' || sourceFilter === 'pinned') {
      return sourceKind === 'wasm'
    }
    return sourceKind === 'komga' || sourceKind === 'kavita' || sourceKind === 'suwayomi' || sourceKind === 'opds' || sourceKind === 'webdav'
  }

  /** @throws 单图请求失败由搜索页展示并重试当前图片。失效的点击不会打开阅读器。 */
  async openWebDavReader(item: CrossSearchResultItem, ownsOpen: () => boolean): Promise<ReaderSessionConfig | undefined> {
    if (item.sourceKind !== 'webdav' || item.webDavIsCollection || !item.webDavHref || !item.webDavPathSegments) {
      return undefined
    }
    const record = await this.remoteStore.loadWebDav()
    if (!ownsOpen()) return undefined
    if (record === undefined) {
      throw new Error('webdav_config_required')
    }
    const client = this.remoteStore.createWebDavClient(record)
    if (record.server.id !== item.remoteServerId || client.buildUrl([]) !== item.webDavRootUrl) {
      throw new Error('remote_server_changed')
    }
    const pathSegments = item.webDavPathSegments
    const resources = await client.propfind(pathSegments, 1)
    if (!ownsOpen()) return undefined
    const current = await this.remoteStore.loadWebDav()
    if (!ownsOpen()) return undefined
    if (current === undefined || current.server.id !== item.remoteServerId ||
      this.remoteStore.createWebDavClient(current).buildUrl([]) !== item.webDavRootUrl) {
      throw new Error('remote_server_changed')
    }
    const image = resources.find((resource: DavResource): boolean => !resource.isCollection &&
      resource.href === item.webDavHref && resource.candidateKind === DavComicCandidateKind.IMAGE_FILE)
    if (!image) throw new Error('webdav_image_missing')
    const comic = webDavComic(record.server.id, client, pathSegments, item.title, [image], true)
    const config = webDavReading(this.context, comic, client, pathSegments, true)
    DiagnosticLogger.info('search', 'open_webdav_reader', '[Search] step=open_webdav_reader pages=1')
    return config
  }

  /** @throws 本地搜索任务失败时交由搜索结果的错误分支报告。 */
  private async searchLocal(query: string, source: LibrarySearchSource | undefined,
    matchMode: SearchMatchMode, privateShelfAccess?: () => boolean): Promise<SourceSearchOutcome> {
    const libraryStore = this.libraryStore
    const startedAt = Date.now()
    const privateIds = privateLibraryCategoryIds(libraryStore.listCustomCategories())
    const label = privateShelfAccess === undefined ? this.shelfTitle() : AppStrings.get('library_private_shelf')
    if (privateShelfAccess !== undefined && !privateShelfAccess()) {
      return { section: this.section('local', label, 'local', []) }
    }
    // Read only the actual privacy memberships and deduplicate shared works.
    const privateWorks = new Map<string, Comic>()
    if (privateShelfAccess !== undefined) {
      for (const id of privateIds) {
        for (const comic of libraryStore.listShelfSummaries(id)) privateWorks.set(comic.id, comic)
      }
    }
    const candidates = privateShelfAccess === undefined ? libraryStore.listComicSummaries(false) :
      Array.from(privateWorks.values())
    const comics = candidates.filter((comic: Comic): boolean =>
      !libraryStore.isLocalFolderWorkMissing(comic.id) &&
      (privateShelfAccess === undefined ? showLibraryComic(comic, privateIds) : isPrivateLibraryComic(comic, privateIds)))
    const plan = parseLibrarySearchQuery(query)
    const needsReadState = libraryQueryNeedsReadState(plan.root)
    const documents: LocalLibrarySearchDocument[] = comics.map((comic: Comic): LocalLibrarySearchDocument => ({
      id: comic.id, title: comic.title, sortTitle: comic.sortTitle, createdAt: comic.createdAt,
      subtitle: comic.subtitle, author: comicDisplayAuthor(comic), chapterCount: comic.chapterCount,
      pageCount: comic.pageCount, chapterTitles: comic.chapters.map((chapter: Chapter): string => chapter.title),
      // A deferred archive's zero is a placeholder. Searching never opens
      // the document or hydrates a catalog to compute a display count.
      pagesPending: comic.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE
        ? comic.chapterCatalogDeferred === true && comic.pageCount === 0
        : comic.sourceKind === ComicSourceKind.LOCAL_FOLDER && comic.chapterCount > 0 &&
          comic.localImportOrigin?.kind !== 'images' &&
          (comic.pageCount === 0 || comic.chapters.some(isDeferredFolderArchiveChapter)),
      sourceKey: comicSmartSourceKey(comic),
      sourceNames: [comic.sourceMetadata?.sourceName ?? '', comic.sourceRuntimeId === undefined ? '' :
        sourceDisplayName(comic.sourceRuntimeId, comic.sourceMetadata?.sourceName ?? '')],
      artist: comic.sourceMetadata?.artist, tags: comic.sourceMetadata?.tags, notes: comic.personalNotes,
      unreadCount: needsReadState ? (this.shelfReader ?? appReaderSessionStore(this.context.filesDir)).unreadChapterCount(comic) : undefined,
    }))
    DiagnosticLogger.info('search', 'local_prepared', `durationMs=${Date.now() - startedAt} comics=${documents.length}`)
    const matches = await taskpool.execute(searchLocalLibraryTask, documents, query,
      AppStrings.get('search_local_subtitle'), source, matchMode,
      AppStrings.get('search_local_pending_pages')) as LocalLibrarySearchMatch[]
    if (privateShelfAccess !== undefined && !privateShelfAccess()) {
      return { section: this.section('local', label, 'local', []) }
    }
    const byId = new Map<string, Comic>()
    comics.forEach((comic: Comic): void => { byId.set(comic.id, comic) })
    const currentPrivateIds = privateLibraryCategoryIds(libraryStore.listCustomCategories())
    const visible = matches.filter((match: LocalLibrarySearchMatch): boolean => {
      const comic = libraryStore.getComicSummary(match.comicId)
      // The background search may finish after the user removed this record.
      // Privacy alone cannot prove existence: an unclassified work is public.
      return comic !== undefined && !libraryStore.isLocalFolderWorkMissing(match.comicId) &&
        (privateShelfAccess === undefined ? showLibraryComic(comic, currentPrivateIds) : isPrivateLibraryComic(comic, currentPrivateIds))
    })
    const items = this.sortSearchResultItems(plan.rankingText, visible.map((match: LocalLibrarySearchMatch): CrossSearchResultItem => {
      const comic = byId.get(match.comicId)!
      return { id: `local:${comic.id}`, title: comic.title, subtitle: match.subtitle,
        sourceKind: 'local', sourceLabel: label, countSubtitle: match.countSubtitle,
        coverUri: comic.coverUri, localComicId: comic.id }
    }))
    DiagnosticLogger.info('search', 'local_done', `[Search] step=local_done count=${items.length}`)
    return { section: this.section('local', label, 'local', items) }
  }

  private async searchKomga(query: string, run: PagedSearchRun, onConfigured?: (section: CrossSearchSection) => void): Promise<SourceSearchOutcome> {
    try {
      const record = await this.remoteStore.loadKomga()
      if (record === undefined) {
        return { section: this.stateSection('komga', AppStrings.get('route_komga_title'), 'komga', 'unsupported', 'not_configured') }
      }
      onConfigured?.(this.stateSection('komga', AppStrings.get('route_komga_title'), 'komga', 'running'))
      const client = this.remoteStore.createKomgaClient(record)
      const seriesRows: KomgaSeriesDto[] = []
      const seen = new Set<string>()
      let page = 0
      while (true) {
        if (run.cancelled) throw new Error('search_cancelled')
        const response = await client.listSeries({ page, size: KOMGA_PAGE_SIZE, search: query, sort: ['metadata.titleSort,asc'] })
        if (run.cancelled) throw new Error('search_cancelled')
        let added = 0
        response.content.forEach((series: KomgaSeriesDto) => {
          if (!seen.has(series.id)) {
            seen.add(series.id)
            seriesRows.push(series)
            added += 1
          }
        })
        const more = response.last === false || (response.totalPages !== undefined && page + 1 < response.totalPages)
        const last = response.last === true || (response.totalPages !== undefined && page + 1 >= response.totalPages)
        if (added === 0 && (response.content.length > 0 || more)) throw new Error('Komga search pagination made no progress')
        if (last || (!more && response.content.length < KOMGA_PAGE_SIZE)) break
        page += 1
      }
      const items = this.sortSearchResultItems(query, seriesRows.map((series: KomgaSeriesDto): CrossSearchResultItem => {
        const title = this.komgaSeriesTitle(series)
        return {
          id: `komga:${record.server.id}:${series.id}`,
          title,
          subtitle: series.booksCount === undefined ? '' : AppStrings.get('komga_books_count').replace('%s', String(series.booksCount)),
          coverUri: client.seriesThumbnail(series.id),
          remoteServerId: record.server.id,
          sourceKind: 'komga',
          sourceLabel: AppStrings.get('route_komga_title'),
          komgaSeriesId: series.id,
        }
      }), run.matchMode)
      DiagnosticLogger.info('search', 'komga_done', `[Search] step=komga_done count=${items.length}`)
      return { section: this.section('komga', AppStrings.get('route_komga_title'), 'komga', items) }
    } catch (error) {
      const e = error as Error
      const diagnostic = safeSearchDiagnostic(e, 'Komga')
      DiagnosticLogger.error('cross_search_service', 'komga_failed', '[Search] step=komga_failed code=' + diagnostic.code)
      return { section: this.errorSection('komga', AppStrings.get('route_komga_title'), 'komga', diagnostic) }
    }
  }

  // A global search only queries the user's library. Sending the term to
  // installed extensions is an explicit action in that source's own screen.
  private async searchSuwayomi(query: string, run: PagedSearchRun,
    onConfigured?: (section: CrossSearchSection) => void): Promise<SourceSearchOutcome> {
    const label = AppStrings.get('route_suwayomi_title')
    try {
      const record = await this.remoteStore.loadSuwayomi()
      if (run.cancelled) throw new Error('search_cancelled')
      if (!record) return { section: this.stateSection('suwayomi', label, 'suwayomi', 'unsupported', 'not_configured') }
      onConfigured?.(this.stateSection('suwayomi', label, 'suwayomi', 'running'))
      const client = this.remoteStore.createSuwayomiClient(record)
      const matches: CrossSearchResultItem[] = []
      const seen = new Set<number>()
      let tail: number | undefined
      let total = -1
      for (let page = 1; ; page++) {
        const result = await client.library(page, undefined, query, seen.size, tail)
        if (run.cancelled) throw new Error('search_cancelled')
        if (total < 0) total = result.totalCount
        if (total !== result.totalCount) throw new Error('pagination')
        for (const row of result.mangas) {
          if (seen.has(row.id)) throw new Error('pagination')
          tail = row.id
          seen.add(row.id)
          matches.push({ id: suwayomiComicId(client.serverId, row.id), title: row.title,
            subtitle: row.author || row.artist || label, sourceKind: 'suwayomi', sourceLabel: label,
            remoteServerId: client.serverId, coverUri: suwayomiCover(row.id), suwayomiMangaId: row.id,
            suwayomiSourceName: row.source?.name })
        }
        if (!result.hasNextPage) break
        if (!result.mangas.length) throw new Error('pagination')
      }
      if (seen.size !== total) throw new Error('pagination')
      return { section: this.section('suwayomi', label, 'suwayomi', this.sortSearchResultItems(query, matches, run.matchMode)) }
    } catch (error) {
      return { section: this.errorSection('suwayomi', label, 'suwayomi', safeSearchDiagnostic(error as Error, 'Suwayomi')) }
    }
  }

  private async searchKavita(query: string, run: PagedSearchRun, onConfigured?: (section: CrossSearchSection) => void): Promise<SourceSearchOutcome> {
    try {
      const record = await this.remoteStore.loadKavita()
      if (run.cancelled) throw new Error('search_cancelled')
      if (record === undefined) {
        return { section: this.stateSection('kavita', AppStrings.get('route_kavita_title'), 'kavita', 'unsupported', 'not_configured') }
      }
      onConfigured?.(this.stateSection('kavita', AppStrings.get('route_kavita_title'), 'kavita', 'running'))
      const client = this.remoteStore.createKavitaClient(record)
      const matches = await client.searchSeries(query)
      if (run.cancelled) throw new Error('search_cancelled')
      const rows = await client.getSeriesByIds(matches.map((match: KavitaSearchResultDto): number => match.seriesId))
      if (run.cancelled) throw new Error('search_cancelled')
      const matchedItems: CrossSearchResultItem[] = []
      matches.forEach((match: KavitaSearchResultDto) => {
        const series = rows.find((row: KavitaSeriesDto): boolean => row.id === match.seriesId)
        // Hydration rechecks access; a removed series must not become a fabricated result.
        if (series === undefined) {
          return
        }
        matchedItems.push({
          id: `kavita:${record.server.id}:${match.libraryId}:${series.id}`,
          title: this.kavitaSeriesTitle(series),
          subtitle: this.kavitaSeriesSubtitle(series, match.libraryName),
          sourceKind: 'kavita',
          sourceLabel: AppStrings.get('route_kavita_title'),
          remoteServerId: record.server.id,
          coverUri: series.coverImage,
          kavitaLibraryId: match.libraryId,
          kavitaSeriesId: `${series.id}`,
        })
      })
      const items = this.sortSearchResultItems(query, matchedItems, run.matchMode)
      DiagnosticLogger.info('search', 'kavita_done', `[Search] step=kavita_done candidates=${matches.length} count=${items.length}`)
      return { section: this.section('kavita', AppStrings.get('route_kavita_title'), 'kavita', items) }
    } catch (error) {
      const e = error as Error
      const diagnostic = safeSearchDiagnostic(e, 'Kavita')
      DiagnosticLogger.error('cross_search_service', 'kavita_failed', '[Search] step=kavita_failed code=' + diagnostic.code)
      return { section: this.errorSection('kavita', AppStrings.get('route_kavita_title'), 'kavita', diagnostic) }
    }
  }

  private async searchOpds(query: string, run: PagedSearchRun, onConfigured?: (section: CrossSearchSection) => void): Promise<SourceSearchOutcome> {
    try {
      const record = await this.remoteStore.loadOpds()
      if (record === undefined) {
        return { section: this.stateSection('opds', AppStrings.get('route_opds_title'), 'opds', 'unsupported', 'not_configured') }
      }
      onConfigured?.(this.stateSection('opds', AppStrings.get('route_opds_title'), 'opds', 'running'))
      const client = this.remoteStore.createOpdsClient(record)
      if (run.cancelled) throw new Error('search_cancelled')
      const root = await client.fetchCatalog()
      if (run.cancelled) throw new Error('search_cancelled')
      const searchUrl = await client.searchUrl(root, query)
      if (run.cancelled) throw new Error('search_cancelled')
      let catalog = searchUrl.length === 0 ? root : await client.fetchCatalog(searchUrl)
      const items: CrossSearchResultItem[] = []
      const visited = new Set<string>()
      while (true) {
        if (run.cancelled) throw new Error('search_cancelled')
        visited.add(catalog.feedUrl)
        this.filterOpdsPublications(catalog, query, run.matchMode, searchUrl.length > 0).forEach((item: CrossSearchResultItem) => {
          item.remoteServerId = record.server.id
          items.push(item)
        })
        const next = catalog.links.find((link: OpdsLink): boolean => link.rel?.toLocaleLowerCase() === 'next')
        if (next === undefined) break
        const url = resolveOpdsHref(catalog.feedUrl, next.href)
        if (visited.has(url)) throw new Error('OPDS search pagination cycle')
        if (run.cancelled) throw new Error('search_cancelled')
        catalog = await client.fetchCatalog(url)
      }
      DiagnosticLogger.info('search', 'opds_done', `[Search] step=opds_done count=${items.length}`)
      return { section: this.section('opds', AppStrings.get('route_opds_title'), 'opds', items) }
    } catch (error) {
      const e = error as Error
      const diagnostic = safeSearchDiagnostic(e, 'OPDS')
      DiagnosticLogger.error('cross_search_service', 'opds_failed', '[Search] step=opds_failed code=' + diagnostic.code)
      return { section: this.errorSection('opds', AppStrings.get('route_opds_title'), 'opds', diagnostic) }
    }
  }

  private async searchWebDav(query: string, run: WebDavSearchRun, onConfigured?: (section: CrossSearchSection) => void): Promise<SourceSearchOutcome> {
    try {
      const record = await this.remoteStore.loadWebDav()
      this.ensureWebDavSearchActive(run)
      if (record === undefined) {
        return { section: this.stateSection('webdav', AppStrings.get('route_webdav_title'), 'webdav', 'unsupported', 'not_configured') }
      }
      onConfigured?.(this.stateSection('webdav', AppStrings.get('route_webdav_title'), 'webdav', 'running'))
      const client = this.remoteStore.createWebDavClient(record)
      run.client = client
      run.serverId = record.server.id
      const rootResources = await client.propfind([], 1)
      this.ensureWebDavSearchActive(run)
      const uniqueRoot: Map<string, DavResource> = new Map()
      rootResources.forEach((resource: DavResource) => {
        const key = this.normalizeUrl(resource.href)
        if (!uniqueRoot.has(key)) uniqueRoot.set(key, resource)
      })
      run.resources = Array.from(uniqueRoot.values())
      await this.collectWebDavSearchResources(client, rootResources, run)
      this.ensureWebDavSearchActive(run)
    } catch (error) {
      if (!run.cancelled) {
        run.diagnostic = safeSearchDiagnostic(error as Error, 'WebDAV')
        DiagnosticLogger.error('cross_search_service', 'webdav_failed', '[Search] step=webdav_failed code=' + run.diagnostic.code)
      }
    }
    return { section: await this.webDavSearchSection(query, run) }
  }

  private async webDavSearchSection(query: string, run: WebDavSearchRun): Promise<CrossSearchSection> {
    const client = run.client
    const sourceLabel = AppStrings.get('route_webdav_title')
    let items: CrossSearchResultItem[] = []
    if (client !== undefined && !run.cancelled) {
      const rootUrl = client.buildUrl([])
      const rootKey = this.normalizeUrl(rootUrl)
      const candidates = run.resources.filter((resource: DavResource): boolean =>
        this.normalizeUrl(resource.href) !== rootKey &&
        (resource.libraryPath ?? this.webDavRelativeSegments(client, resource.href)).length > 0 &&
        (resource.isCollection || resource.candidateKind === DavComicCandidateKind.IMAGE_FILE))
      const titles = candidates.map((resource: DavResource): string => this.davResourceName(resource))
      if (candidates.length > 0) {
        try {
          const matches = await taskpool.execute(matchWebDavTitles, titles, query, run.matchMode) as WebDavTitleMatch[]
          this.ensureWebDavSearchActive(run)
          const folderLabel = AppStrings.get('search_webdav_folder')
          const imageLabel = AppStrings.get('search_webdav_image')
          items = matches.map((match: WebDavTitleMatch): CrossSearchResultItem => {
            const resource = candidates[match.index]
            const path = resource.libraryPath ?? this.webDavRelativeSegments(client, resource.href)
            return {
              id: `webdav:${resource.libraryHash ?? this.shortHash(resource.href)}:${match.index}`,
              coverUri: resource.isCollection ? undefined : resource.href,
              title: titles[match.index],
              subtitle: resource.isCollection ? folderLabel : imageLabel,
              sourceKind: 'webdav',
              sourceLabel,
              remoteServerId: run.serverId,
              webDavRootUrl: rootUrl,
              webDavHref: resource.href,
              webDavPathSegments: resource.isCollection ? path : path.slice(0, -1),
              webDavIsCollection: resource.isCollection,
              matchQuality: match.quality,
              matchScore: match.score,
            }
          })
        } catch (error) {
          if (!run.cancelled) {
            run.diagnostic = safeSearchDiagnostic(error as Error, 'WebDAV')
            DiagnosticLogger.exception('cross_search_service', 'webdav_match_failed', error as Error)
          }
        }
      }
    }
    if (run.cancelled) return this.section('webdav', sourceLabel, 'webdav', [])
    const section = run.diagnostic !== undefined ?
      this.errorSection('webdav', sourceLabel, 'webdav', run.diagnostic) :
      this.section('webdav', sourceLabel, 'webdav', items)
    section.items = items
    section.resultCount = items.length
    DiagnosticLogger.info('search', 'webdav_done', `[Search] step=webdav_done count=${items.length} state=${section.state}`)
    return section
  }

  private async searchWasmSource(
    source: SourceRuntimeSearchSource,
    query: string,
    run: PagedSearchRun,
    onSectionResolved: ((section: CrossSearchSection) => void) | undefined = undefined,
    automaticRecovery: boolean = false,
    operationGuardId: string | undefined = undefined,
  ): Promise<SourceSearchOutcome> {
    const current = this.sourceWebChallengeGuard(source, run)
    // Reuse this operation's ID for its one verification retry so the
    // transport can distinguish it from an identical concurrent search.
    const guardId = operationGuardId ?? newSourceRuntimeOperationGuardId()
    let keepRejectedRequest = false
    try {
      if (!this.sourceSupportsSearch(source)) {
        return { section: this.stateSection(`wasm:${source.sourceId}`, source.displayName, 'wasm', 'unsupported', 'search_not_supported') }
      }
      const result = await this.sourceViewModel.searchSource(source, query, 1, '',
        (): boolean => !run.cancelled && (!automaticRecovery || current()), guardId)
      const items = this.sortSearchResultItems(query, result.manga.map((manga: SourceManga): CrossSearchResultItem => {
        return {
          id: `wasm:${manga.sourceId}:${manga.id}`,
          title: manga.title,
          subtitle: manga.author ?? source.displayName,
          sourceKind: 'wasm',
          sourceLabel: source.displayName,
          coverUri: manga.coverUrl,
          coverHeaders: manga.coverHeaders,
          sourceId: manga.sourceId,
          sourceMangaId: manga.id,
          sourceMangaUrl: manga.url,
        }
      }), run.matchMode).slice(0, SOURCE_PAGE_SIZE)
      DiagnosticLogger.info('search', 'wasm_done', `[Search] step=wasm_done source=${source.sourceId} count=${items.length}`)
      const section = this.section(`wasm:${source.sourceId}`, source.displayName, 'wasm', items)
      // Keep the existing continuation link even if title matching hides the
      // whole first page. Global search still requests only one page per source.
      if (run.matchMode !== 'loose' && result.hasNextPage) section.hasMore = true
      return { section }
    } catch (error) {
      const e = error as Error
      const diagnostic = safeSearchDiagnostic(e)
      DiagnosticLogger.error('cross_search_service', 'wasm_failed', `[Search] step=wasm_failed source=${source.sourceId} code=${diagnostic.code}`)
      const section = this.errorSection(`wasm:${source.sourceId}`, source.displayName, 'wasm', diagnostic)
      const login = e instanceof SourceRuntimeError && source.authentication !== undefined &&
        (e.diagnostic.code === 'auth_required' || e.diagnostic.reason === 'auth_required') &&
        (e.diagnostic.status === 0 || e.diagnostic.status === 401)
      const eligible = !automaticRecovery && e instanceof SourceRuntimeError && (login ||
        ((e.diagnostic.kind === 'challenge' || (e.diagnostic.code === 'auth_required' && source.authentication === undefined)) &&
          (source.webSessionOrigins ?? []).length > 0))
      if (eligible && current()) {
        // The source may echo an ID from its actual failed HTTP response. The
        // transport validates it against this operation's host-owned records.
        selectSourceRejectedRequest(source.sourceId, guardId,
          e instanceof SourceRuntimeError ? e.challengeRequestId : undefined)
        let gate = this.webChallengeGates.get(source.sourceId)
        if (gate === undefined) {
          gate = new SourceWebChallengeGate()
          this.webChallengeGates.set(source.sourceId, gate)
        }
        const previousHandle = this.webChallengeHandles.get(source.sourceId)
        if (previousHandle !== undefined && previousHandle !== guardId) clearSourceRejectedRequest(source.sourceId, previousHandle)
        const receipt = gate.issue(source.sourceId, 'search', true, current, async (): Promise<void> => {
          onSectionResolved?.(this.stateSection(`wasm:${source.sourceId}`, source.displayName, 'wasm', 'running'))
          const recovered = await this.searchWasmSource(source, query, run, onSectionResolved, true, guardId)
          if (current()) onSectionResolved?.(recovered.section)
          else if (!run.cancelled) onSectionResolved?.(section)
        }, e.diagnostic.kind === 'challenge', guardId) ?? undefined
        if (login) section.authentication = receipt
        else section.webChallenge = receipt
        if (receipt !== undefined) {
          this.webChallengeHandles.set(source.sourceId, guardId)
          keepRejectedRequest = true
        }
      }
      return { section }
    } finally {
      if (!keepRejectedRequest) clearSourceRejectedRequest(source.sourceId, guardId)
    }
  }

  private async collectWebDavSearchResources(client: WebDavClient, rootResources: DavResource[], run: WebDavSearchRun): Promise<void> {
    const folders: string[][] = []
    const queued: Set<string> = new Set([this.normalizeUrl(client.buildUrl([]))])
    const known: Set<string> = new Set(rootResources.map((resource: DavResource): string => this.normalizeUrl(resource.href)))
    const enqueue = (resource: DavResource): void => {
      if (!resource.isCollection) return
      const pathSegments = resource.libraryPath ?? this.webDavRelativeSegments(client, resource.href)
      // A self/outside-root/unparseable href must not turn into a new root scan.
      if (pathSegments.length === 0) return
      const key = this.normalizeUrl(client.buildUrl(pathSegments))
      if (queued.has(key)) return
      queued.add(key)
      folders.push(pathSegments)
    }
    rootResources.forEach(enqueue)
    for (let index = 0; index < folders.length; index += 1) {
      this.ensureWebDavSearchActive(run)
      const pathSegments = folders[index]
      try {
        const children = await client.propfind(pathSegments, 1)
        this.ensureWebDavSearchActive(run)
        const currentKey = this.normalizeUrl(client.buildUrl(pathSegments))
        children.forEach((child: DavResource) => {
          const key = this.normalizeUrl(child.href)
          if (key === currentKey) return
          if (!known.has(key)) {
            known.add(key)
            run.resources.push(child)
          }
          enqueue(child)
        })
      } catch (error) {
        this.ensureWebDavSearchActive(run)
        const diagnostic = safeSearchDiagnostic(error as Error, 'WebDAV')
        if (run.diagnostic === undefined) run.diagnostic = diagnostic
        DiagnosticLogger.error('cross_search_service', 'webdav_child_scan_failed', '[Search] step=webdav_child_scan_failed code=' + diagnostic.code)
      }
    }
  }

  private filterOpdsPublications(catalog: OpdsParseResult, query: string,
    mode: SearchMatchMode, searched: boolean): CrossSearchResultItem[] {
    const normalizedQuery = this.normalizeSearchText(query)
    const compactQuery = this.compactSearchText(query)
    const items = catalog.publications.filter((publication: OpdsBookDto): boolean => {
      return this.textMatchesQuery(publication.title, normalizedQuery, compactQuery) ||
        (publication.author !== undefined && this.textMatchesQuery(publication.author, normalizedQuery, compactQuery)) ||
        (publication.summary !== undefined && this.textMatchesQuery(publication.summary, normalizedQuery, compactQuery))
    }).map((publication: OpdsBookDto): CrossSearchResultItem => {
      return {
        id: `opds:${this.shortHash(catalog.feedUrl)}:${this.shortHash(publication.id)}`,
        title: publication.title,
        subtitle: publication.author ?? (publication.pageCount === undefined
          ? AppStrings.get('route_opds_title')
          : AppStrings.get('search_opds_image_count').replace('%s', `${publication.pageCount}`)),
        sourceKind: 'opds',
        sourceLabel: AppStrings.get('route_opds_title'),
        coverUri: opdsCover(publication),
        opdsFeedUrl: catalog.feedUrl,
        opdsSearchQuery: query,
        opdsPublicationId: publication.id,
      }
    })
    // Some OPDS 1.2 searches return matching series as navigation links.
    // Open that feed directly rather than crawling every series for its books.
    if (searched) {
      catalog.navigation.forEach((entry: OpdsCatalogDto): void => {
        if (!this.textMatchesQuery(entry.title, normalizedQuery, compactQuery)) return
        items.push({ id: 'opds:feed:' + this.shortHash(entry.href), title: entry.title,
          subtitle: AppStrings.get('opds_catalog_label'), sourceKind: 'opds',
          sourceLabel: AppStrings.get('route_opds_title'), opdsFeedUrl: entry.href })
      })
    }
    return this.sortSearchResultItems(query, items, mode)
  }

  private normalizeUrl(value: string): string {
    let normalized = value
    while (normalized.endsWith('/')) {
      normalized = normalized.substring(0, normalized.length - 1)
    }
    return normalized
  }

  private webDavRelativeSegments(client: WebDavClient, href: string): string[] {
    return client.relativeSegments(href) ?? []
  }

  private davResourceName(resource: DavResource): string {
    return webDavItemTitle(resource)
  }

  private sortSearchResultItems(query: string, items: CrossSearchResultItem[],
    mode: SearchMatchMode = DEFAULT_SEARCH_MATCH_MODE): CrossSearchResultItem[] {
    const normalizedQuery = this.normalizeSearchText(query)
    // Source/metadata-only queries have no title phrase to rank against. Keep
    // the worker's stable order and do not invent a title-match label for them.
    if (normalizedQuery.length === 0) return items
    const compactQuery = this.compactSearchText(query)
    const matchesTitle = searchTitleMatcher(mode, query)
    const candidates = mode === 'loose' ? items :
      items.filter((item: CrossSearchResultItem): boolean => matchesTitle(item.title))
    // Each batch belongs to a single source. Keep the shelf worker's natural
    // title order within each score, including duplicate titles.
    const keepTitleOrder = items[0]?.sourceKind === 'local'
    return candidates.map((item: CrossSearchResultItem): CrossSearchResultItem => {
      return this.searchResultWithMatchQuality(item, normalizedQuery, compactQuery)
    }).sort((left: CrossSearchResultItem, right: CrossSearchResultItem): number => {
      const scoreDiff = (left.matchScore ?? 9) - (right.matchScore ?? 9)
      if (scoreDiff !== 0 || keepTitleOrder) return scoreDiff
      return left.title.localeCompare(right.title)
    })
  }

  private searchResultWithMatchQuality(
    item: CrossSearchResultItem,
    normalizedQuery: string,
    compactQuery: string,
  ): CrossSearchResultItem {
    const matchQuality = this.searchResultMatchQuality(item, normalizedQuery, compactQuery)
    return {
      id: item.id,
      title: item.title,
      subtitle: item.subtitle,
      countSubtitle: item.countSubtitle,
      sourceKind: item.sourceKind,
      sourceLabel: item.sourceLabel,
      remoteServerId: item.remoteServerId,
      coverUri: item.coverUri,
      coverHeaders: item.coverHeaders,
      localComicId: item.localComicId,
      sourceId: item.sourceId,
      sourceMangaId: item.sourceMangaId,
      sourceMangaUrl: item.sourceMangaUrl,
      komgaSeriesId: item.komgaSeriesId,
      kavitaLibraryId: item.kavitaLibraryId,
      kavitaSeriesId: item.kavitaSeriesId,
      suwayomiMangaId: item.suwayomiMangaId,
      suwayomiSourceName: item.suwayomiSourceName,
      opdsFeedUrl: item.opdsFeedUrl,
      opdsSearchQuery: item.opdsSearchQuery,
      opdsPublicationId: item.opdsPublicationId,
      webDavRootUrl: item.webDavRootUrl,
      webDavHref: item.webDavHref,
      webDavPathSegments: item.webDavPathSegments,
      webDavIsCollection: item.webDavIsCollection,
      matchQuality,
      matchScore: this.searchResultScoreForQuality(matchQuality),
    }
  }

  private searchResultMatchQuality(item: CrossSearchResultItem, normalizedQuery: string, compactQuery: string): CrossSearchMatchQuality {
    const titleQuality = normalizedTitleMatchQuality(this.normalizeSearchText(item.title), normalizedQuery, compactQuery)
    if (titleQuality !== undefined) return titleQuality
    const subtitle = this.normalizeSearchText(item.subtitle)
    const subtitleCompact = subtitle.replace(/ /g, '')
    if (subtitle.startsWith(normalizedQuery) || subtitleCompact.startsWith(compactQuery)) {
      return 'metadata_prefix'
    }
    if (subtitle.indexOf(normalizedQuery) >= 0 || subtitleCompact.indexOf(compactQuery) >= 0) {
      return 'metadata_contains'
    }
    return 'weak'
  }

  private searchResultScoreForQuality(matchQuality: CrossSearchMatchQuality): number {
    if (matchQuality === 'title_exact') {
      return 0
    }
    if (matchQuality === 'title_prefix') {
      return 1
    }
    if (matchQuality === 'title_contains') {
      return 2
    }
    if (matchQuality === 'metadata_prefix') {
      return 3
    }
    if (matchQuality === 'metadata_contains') {
      return 4
    }
    return 9
  }

  private textMatchesQuery(value: string, normalizedQuery: string, compactQuery: string): boolean {
    const normalized = this.normalizeSearchText(value)
    if (normalized.indexOf(normalizedQuery) >= 0) {
      return true
    }
    return normalized.replace(/ /g, '').indexOf(compactQuery) >= 0
  }

  private compactSearchText(value: string): string {
    return this.normalizeSearchText(value).replace(/ /g, '')
  }

  private normalizeSearchText(value: string): string {
    return normalizeCrossSearchText(value)
  }

  private komgaSeriesTitle(item: KomgaSeriesDto): string {
    if (item.metadata?.title !== undefined && item.metadata.title.length > 0) {
      return item.metadata.title
    }
    return item.name
  }

  private kavitaSeriesTitle(item: KavitaSeriesDto): string {
    if (item.localizedName !== undefined && item.localizedName.length > 0) {
      return item.localizedName
    }
    return item.name
  }

  private kavitaSeriesSubtitle(item: KavitaSeriesDto, libraryName: string): string {
    const pages = item.pages === undefined ? 0 : item.pages
    const read = item.pagesRead === undefined ? 0 : item.pagesRead
    // Kavita 0.9.1.4 reported 0 on series-by-ids for a series whose library
    // view reported 2/12. Avoid a false unread count or a per-result lookup.
    if (read <= 0 || pages < read) return libraryName
    return `${libraryName} · ${AppStrings.get('kavita_series_pages_progress').replace('%s', `${read}`).replace('%s', `${pages}`)}`
  }

  private section(id: string, title: string, kind: CrossSearchSourceKind, items: CrossSearchResultItem[]): CrossSearchSection {
    return {
      id,
      title,
      sourceKind: kind,
      loading: false,
      state: items.length === 0 ? 'empty' : 'ready',
      resultCount: items.length,
      diagnosticCode: '',
      errorText: '',
      items,
    }
  }

  private stateSection(
    id: string,
    title: string,
    kind: CrossSearchSourceKind,
    state: CrossSearchSectionState,
    diagnosticCode: string = '',
  ): CrossSearchSection {
    return {
      id,
      title,
      sourceKind: kind,
      loading: state === 'pending' || state === 'running',
      state,
      resultCount: 0,
      diagnosticCode,
      errorText: searchStateUserText(state, diagnosticCode),
      items: [],
    }
  }

  private errorSection(id: string, title: string, kind: CrossSearchSourceKind, diagnostic: SearchDiagnostic): CrossSearchSection {
    return {
      id,
      title,
      sourceKind: kind,
      loading: false,
      state: diagnostic.code === 'timeout' ? 'timeout' : 'failed',
      resultCount: 0,
      diagnosticCode: diagnostic.code,
      errorText: diagnostic.userText,
      items: [],
    }
  }

  private shortHash(value: string): string {
    let hash = 2166136261
    for (let index = 0; index < value.length; index += 1) {
      hash = (hash ^ value.charCodeAt(index)) >>> 0
      hash = Math.imul(hash, 16777619) >>> 0
    }
    return hash.toString(16).padStart(8, '0').slice(-8)
  }

  private sourceSupportsSearch(source: SourceRuntimeSearchSource): boolean {
    return source.enabled && source.capabilities.indexOf('search') >= 0
  }
}
