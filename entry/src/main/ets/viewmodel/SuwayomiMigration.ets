import type { SuwayomiRoute } from '../state/SuwayomiNavigation'
import { common } from '@kit.AbilityKit'
import { RouterHelper } from '../common/RouterHelper'
import type { MangaGridCoverOptions } from '../components/MangaGridItem'
import { loadServerSourceIcon, retainServerIcon, serverSourceIcon, suwayomiLanguage } from '../components/SuwayomiSourceRow'
import { AppStrings } from '../i18n/AppStrings'
import { Comic, ComicSourceKind } from '../model/ComicModels'
import type { CrossSearchResultItem, CrossSearchSection } from '../model/CrossSearchService'
import { MangaMigrationPreferencesStore } from '../model/MangaMigrationPreferencesStore'
import { privateLibraryFailureMessage } from '../model/PrivateLibraryFeedback'
import { RemoteServerStore } from '../model/RemoteServerStore'
import { sourceCatalogLanguage } from '../model/SourceCatalogPresentation'
import type { MangaMigrationOptions } from '../model/SourceMangaMigration'
import type { SourceManga, SourceMangaList } from '../model/SourceModels'
import { SuwayomiMigrationOrigin, SuwayomiMigrationRequest, SuwayomiMigrationService } from '../model/SuwayomiMigrationService'
import { SuwayomiSync } from '../model/SuwayomiSync'
import { PrivateLibraryRequestError } from '../remote/PrivateLibraryRequest'
import type { SuwayomiClient } from '../remote/SuwayomiClient'
import { SuwayomiManga, SuwayomiSource, suwayomiComicId, suwayomiCover, suwayomiId } from '../remote/SuwayomiModels'
import { serverFilters } from '../state/SourceCatalogFilterState'
import { SourceBrowseRouteChromeState } from '../state/SourceRouteChromeState'
import { MangaMigrationProvider, MigrationCandidate, MigrationCatalog, MigrationResult, MigrationSource } from './MangaMigrationProvider'
import { serverSelectionCover, SuwayomiSourceFeed } from './SuwayomiSourceFeed'

const PREFIX: string = 'migration:suwayomi:'

export class SuwayomiMigration implements MangaMigrationProvider, MigrationCatalog {
  readonly preferences: MangaMigrationPreferencesStore
  readonly originals: Comic[] = []
  sources: MigrationSource[] = []
  private readonly context: common.UIAbilityContext
  readonly distinctDestinations: boolean = true
  readonly retrySelectedTarget: boolean = true
  readonly catalog: MigrationCatalog = this
  private readonly client: SuwayomiClient
  private readonly origins: Map<string, SuwayomiMigrationOrigin> = new Map()
  private readonly installed: Map<string, SuwayomiSource> = new Map()
  private readonly sync: SuwayomiSync
  private readonly service: SuwayomiMigrationService
  private readonly open: (route: SuwayomiRoute, completed: boolean) => void

  private constructor(context: common.UIAbilityContext, request: SuwayomiMigrationRequest, sources: SuwayomiSource[],
    open: (route: SuwayomiRoute, completed: boolean) => void) {
    this.context = context
    this.client = request.client
    this.open = open
    this.sync = new SuwayomiSync(context)
    const server = this.client.serverId
    this.preferences = new MangaMigrationPreferencesStore(context, server)
    for (const origin of request.origins) {
      const comic = origin.comic
      if (comic.sourceKind !== ComicSourceKind.SUWAYOMI_REMOTE || comic.remoteServerId !== server ||
        String(suwayomiId(comic.id, server, 'manga')) !== comic.remoteResourceId ||
        !origin.sourceId || this.origins.has(comic.id)) throw new Error('migration_source_changed')
      this.origins.set(comic.id, origin)
      this.originals.push(comic)
    }
    this.service = new SuwayomiMigrationService(this.client, (id: string, warning: string): boolean =>
      this.active(id) && serverFilters(server).canOpenCatalog(warning))
    this.setSources(sources)
  }

  private setSources(sources: SuwayomiSource[]): void {
    const server = this.client.serverId
    const filters = serverFilters(server)
    const previous = new Map(this.installed)
    this.installed.clear()
    this.sources = []
    for (const row of sources) {
      if (!row.id || !row.name || !filters.canOpenCatalog(row.contentWarning) || this.installed.has(row.id)) continue
      this.installed.set(row.id, row)
      retainServerIcon(previous.get(row.id), row)
      const artwork = serverSourceIcon(row)
      this.sources.push({ sourceId: row.id, displayName: row.name, label: (): string => this.sourceName(row.id, row.name),
        adult: row.contentWarning === 'NSFW',
        languageCode: row.lang,
        language: suwayomiLanguage(sourceCatalogLanguage(row.lang === 'multi' ? 'all' : row.lang)),
        artwork, loadIcon: (): void => { void loadServerSourceIcon(this.context, server, row.iconUrl, artwork) } })
    }
  }

  async loadSources(): Promise<MigrationSource[]> {
    const rows = await this.client.sources()
    if (RemoteServerStore.currentSuwayomiSession(this.client.serverId) !== this.client) throw new Error('migration_source_changed')
    this.setSources(rows)
    return this.sources
  }

  static async create(context: common.UIAbilityContext, request: SuwayomiMigrationRequest,
    open: (route: SuwayomiRoute, completed: boolean) => void): Promise<SuwayomiMigration> {
    const client = request.client
    await serverFilters(client.serverId).prepare(context)
    if (RemoteServerStore.currentSuwayomiSession(client.serverId) !== client) throw new Error('migration_source_changed')
    return new SuwayomiMigration(context, request, client.knownSources ?? [], open)
  }

  private active(id: string): boolean {
    const source = this.installed.get(id)
    return RemoteServerStore.currentSuwayomiSession(this.client.serverId) === this.client &&
      !!source && serverFilters(this.client.serverId).canOpenCatalog(source.contentWarning)
  }

  sourceId(comic: Comic): string { return this.origins.get(comic.id)?.sourceId ?? '' }

  sourceName(id: string, fallback: string): string {
    const source = this.installed.get(id)
    if (source?.lang === 'localsourcelang') return AppStrings.get('library_source_local')
    return source?.name ?? (fallback.trim() || 'Suwayomi')
  }

  cover(manga: SourceManga): MangaGridCoverOptions {
    return serverSelectionCover(this.client.serverId, manga)
  }

  confirmationScope(): string { return AppStrings.get('suwayomi_library') }

  unmatchedNotice(count: number): string {
    return AppStrings.get('migration_unmatched_progress').replace('%s', String(count))
  }

  canRetryWithoutProgress(error: Error): boolean {
    return error.message === 'migration_chapter_mismatch'
  }

  failure(error: Error): string | undefined {
    if (error.message === 'category_unconfirmed') return AppStrings.get('suwayomi_category_unconfirmed')
    if (error.message === 'category_not_saved') return AppStrings.get('library_category_save_failed')
    if (error.message === 'migration_add_failed') return AppStrings.get('suwayomi_add_failed')
    if (error.message === 'favorite_not_changed') return AppStrings.get('suwayomi_remove_failed')
    if (error.message === 'sync_local_busy') return AppStrings.get('migration_sync_busy')
    if (error.message === 'migration_chapter_mismatch') return AppStrings.get('migration_chapter_mismatch')
    if (error instanceof PrivateLibraryRequestError) return privateLibraryFailureMessage(error as Error, 'Suwayomi')
    return undefined
  }

  preview(manga: SourceManga, feed?: SuwayomiSourceFeed): void {
    const id = Number(manga.id)
    if (!Number.isSafeInteger(id) || id <= 0 || RemoteServerStore.currentSuwayomiSession(this.client.serverId) !== this.client) return
    if (this.active(manga.sourceId) || this.origins.has(suwayomiComicId(this.client.serverId, id))) {
      this.open({ screen: 'manga', expectedServerId: this.client.serverId, mangaId: id,
        title: manga.title, author: manga.author, source: this.installed.get(manga.sourceId),
        onMangaChanged: (row: SuwayomiManga): void => { feed?.changed(row) } }, false)
    }
  }

  completed(key: string): void {
    if (RemoteServerStore.currentSuwayomiSession(this.client.serverId) === this.client) {
      this.open({ screen: 'manga', expectedServerId: this.client.serverId,
        mangaId: suwayomiId(key, this.client.serverId, 'manga') }, true)
    }
  }

  async search(sourceId: string, query: string, current: () => boolean): Promise<SourceMangaList> {
    if (!current() || !this.active(sourceId)) throw new Error('migration_source_changed')
    const result = await this.client.browse(sourceId, 'SEARCH', 1, query)
    if (!current() || !this.active(sourceId)) throw new Error('migration_source_changed')
    if (result.hasNextPage && !result.mangas.length) throw new PrivateLibraryRequestError('pagination')
    const manga = result.mangas.map((row: SuwayomiManga): SourceManga => {
      if (row.sourceId !== sourceId) throw new PrivateLibraryRequestError('response')
      return { id: String(row.id), sourceId, title: row.title, author: row.author || row.artist, coverUrl: suwayomiCover(row.id) }
    })
    return { manga, hasNextPage: result.hasNextPage }
  }

  async prepare(comic: Comic, manga: SourceManga, current: () => boolean): Promise<MigrationCandidate> {
    const origin = this.origins.get(comic.id)
    const id = Number(manga.id)
    if (!origin || !Number.isSafeInteger(id) || id <= 0 || String(id) !== manga.id) throw new Error('migration_source_changed')
    // A batch cannot use any of its own originals as a destination.
    if (this.origins.has(suwayomiComicId(this.client.serverId, id))) throw new Error('migration_same_manga')
    const sourceId = manga.sourceId
    const selection = await this.service.prepare(origin, id, sourceId, (): void => {
      if (!current() || !this.active(sourceId)) throw new Error('migration_source_changed')
    }, this.originals.length === 1)
    return { comic: selection.comic, original: selection.original,
      commit: async (options: MangaMigrationOptions, active: () => boolean): Promise<MigrationResult> => {
        const targetComicId = selection.comic.id
        const unmatchedReadCount = await this.sync.migrate<number>(this.client, comic.id, targetComicId,
          (): boolean => active() && this.active(sourceId),
          (check: () => void): Promise<number> => selection.apply(options, check))
        return { targetComicId, unmatchedReadCount }
      } }
  }

  pending(id: string): CrossSearchSection {
    return { id: PREFIX + id, title: this.sourceName(id, ''), sourceKind: 'suwayomi', loading: true,
      state: 'running', resultCount: 0, diagnosticCode: '', errorText: '', items: [] }
  }

  async resolve(id: string, query: string, current: () => boolean): Promise<CrossSearchSection> {
    const section = this.pending(id)
    try {
      const result = await this.search(id, query, current)
      section.items = result.manga.map((manga: SourceManga): CrossSearchResultItem => ({
        id: section.id + ':' + manga.id, title: manga.title, subtitle: manga.author ?? '',
        sourceKind: 'suwayomi', sourceLabel: section.title, remoteServerId: this.client.serverId,
        coverUri: manga.coverUrl, sourceId: id, sourceMangaId: manga.id, suwayomiMangaId: Number(manga.id),
      }))
      section.hasMore = result.hasNextPage
      section.state = section.items.length ? 'ready' : 'empty'
      section.resultCount = section.items.length
    } catch (error) {
      section.state = 'failed'
      section.errorText = this.failure(error as Error) ?? AppStrings.get('migration_source_changed')
    }
    section.loading = false
    return section
  }

  continuation(section: CrossSearchSection): string | undefined {
    if (!section.id.startsWith(PREFIX) || section.state !== 'ready') return undefined
    const id = section.id.slice(PREFIX.length)
    return this.active(id) ? id : undefined
  }

  openResults(id: string, query: string, select: (manga: SourceManga) => void): void {
    const source = this.installed.get(id)
    if (!source || !this.active(id)) return
    const feed = new SuwayomiSourceFeed(this.client, source, new SourceBrowseRouteChromeState(source.name, id))
    RouterHelper.pushSelectionSearch(id, this.sourceName(id, source.name), query, feed, select, (manga: SourceManga): void => this.preview(manga, feed))
  }
}
