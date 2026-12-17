import { komaToastOptions } from '../theme/KomaPopupOptions'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { common } from '@kit.AbilityKit'
import { RouterHelper } from '../common/RouterHelper'
import { SecondaryListScaffold } from '../components/SecondaryListScaffold'
import { PrivateLibraryRoute } from '../state/PrivateLibraryDisplay'
import { PrivateLibraryCatalog, PrivateLibraryItem } from '../components/PrivateLibraryCatalog'
import { PrivateLibraryState, PrivateLibraryStatus } from '../components/PrivateLibraryState'
import { PrivateLibraryRequestError } from '../remote/PrivateLibraryRequest'
import { CachedCoverImage } from '../components/CachedCoverImage'
import { KomaActionButton } from '../components/ui/KomaActionButton'
import {
  Chapter,
  Comic,
  ComicSourceKind,
  Page,
  ReadingDirection,
  normalizeSortKey,
} from '../model/ComicModels'
import { LibraryStore } from '../model/LibraryStore'
import {
  LibraryStorePersistenceService,
  upsertComicAndPersistLibraryStore,
} from '../model/LibraryPersistence'
import { privateFootprint } from '../model/PrivateLibraryWork'
import { createSeededLibraryStore } from '../model/MockLibraryData'
import { createReaderSessionConfigFromComic } from '../model/ReaderSessionStore'
import { rememberPrivateHistoryCover } from '../model/CoverImageCacheService'
import { RemoteReadHistoryEntry, opdsHistoryLocator, opdsHistoryPublicationKey, resolveOpdsHistoryFeed, opdsSearchHistoryLocator, canRequestOpdsHistoryUrl, OpdsHistoryLocator } from '../model/RemoteReaderSession'
import { OpdsServerRecord, RemoteServerStore } from '../model/RemoteServerStore'
import {
  opdsCover,
  resolveOpdsHref,
  OpdsClient,
} from '../remote/OpdsParser'
import {
  OpdsBookDto,
  OpdsCatalogDto,
  OpdsImageDto,
  OpdsLink,
  OpdsLinkKind,
  OpdsParseResult,
} from '../remote/OpdsModels'
import { ThemeConstants } from '../theme/ThemeConstants'
import { AppStrings } from '../i18n/AppStrings'
import { connectLanguageState, LanguageState } from '../state/LanguageState'

function s(name: string): string {
  return AppStrings.get(name)
}

export interface OpdsBrowseRouteParam extends PrivateLibraryRoute {
  feedTitle?: string
  publicationTitle?: string
  publication?: OpdsBookDto
  expectedServerId?: string
  feedUrl?: string
  navigationSteps?: string[]
  searchQuery?: string
  publicationId?: string
  remoteHistory?: RemoteReadHistoryEntry
  historyDetailOnly?: boolean
}

@ComponentV2
export struct OpdsBrowsePage {
  @Local private languageState: LanguageState = connectLanguageState()
  @Local private currentUrl: string = ''
  @Local private next: string = ''
  @Local private loadingMore: boolean = false
  private visited: Set<string> = new Set<string>()
  private publicationFeeds: string[] = []
  private navigationFeeds: string[] = []
  @Local private navigation: OpdsCatalogDto[] = []
  @Local private publications: OpdsBookDto[] = []
  @Local private selectedPublication: OpdsBookDto | undefined = undefined
  @Local private selectedImages: OpdsImageDto[] = []
  @Local private loading: boolean = true
  @Local private status: PrivateLibraryStatus = new PrivateLibraryStatus('OPDS')
  @Event onNavigate: (next: OpdsBrowseRouteParam) => void = () => {}
  @Local private favoriteRevision: number = 0
  private record?: OpdsServerRecord
  private pageEpoch: number = 0
  @Param params: OpdsBrowseRouteParam = {}
  @Param libraryStore: LibraryStore = createSeededLibraryStore()
  @Param libraryPersistenceService?: LibraryStorePersistenceService = undefined
  @Event onLibraryChanged: () => void = () => {}

  private store(): RemoteServerStore {
    return new RemoteServerStore(this.getUIContext().getHostContext() as common.UIAbilityContext)
  }

  aboutToAppear(): void {
    void this.loadInitial()
  }

  aboutToDisappear(): void {
    this.pageEpoch++
    this.status.failure = undefined
  }

  private async loadInitial(): Promise<void> {
    const epoch = ++this.pageEpoch
    this.loading = true
    this.status.failure = undefined
    let stage = 'server_error_settings'
    try {
      const record = await this.store().loadOpds()
      if (epoch !== this.pageEpoch) return
      const history = this.params.remoteHistory
      if (!record || (history && history.serverId !== record.server.id) ||
        (this.params.expectedServerId && this.params.expectedServerId !== record.server.id)) {
        this.status.fail(stage, () => this.loadInitial(), undefined,
          record ? 'remote_history_server_mismatch' : 'opds_config_required')
        return
      }
      this.record = record
      stage = 'server_error_catalog'
      this.currentUrl = this.initialCatalogUrl(record.server.rootUrl)
      // A normal tap already knows the publication. Only a cold deep link
      // must look it up in the catalog again.
      let selected = this.params.publication
      if (!selected) {
        const client = this.store().createOpdsClient(record)
        const owns = (): boolean => epoch === this.pageEpoch
        const catalog = history?.opdsSearchQuery !== undefined ?
          await this.findSearchHistoryCatalog(client, record.server.rootUrl, history, owns) :
          await this.loadCatalog(client, record.server.rootUrl, history?.opdsNavigation, owns)
        if (epoch !== this.pageEpoch) return
        this.currentUrl = catalog.feedUrl
        if (!history && !this.params.publicationId) {
          this.applyCatalog(catalog, false)
          return
        }
        selected = catalog.publications.find((item: OpdsBookDto): boolean => history ?
          opdsHistoryPublicationKey(item.id) === history.resourceId : item.id === this.params.publicationId)
        if (!selected) {
          this.status.fail('opds_error_publication', () => this.loadInitial(), undefined, 'server_missing_work')
          return
        }
      }
      await this.openPublication(selected)
    } catch (error) {
      if (epoch === this.pageEpoch) this.status.fail(stage, () => this.loadInitial(), error as Error)
    } finally {
      if (epoch === this.pageEpoch) this.loading = false
    }
  }

  private async loadMore(): Promise<void> {
    if (!this.record || !this.next || this.loadingMore || this.status.failure) return
    const epoch = this.pageEpoch
    this.loadingMore = true
    try {
      if (this.visited.has(this.next)) throw new PrivateLibraryRequestError('pagination')
      const catalog = await this.store().createOpdsClient(this.record).fetchCatalog(this.next)
      if (epoch === this.pageEpoch) this.applyCatalog(catalog, true)
    } catch (error) {
      if (epoch === this.pageEpoch) {
        this.status.fail('server_error_catalog', () => this.loadMore(), error as Error, '', true)
      }
    } finally {
      if (epoch === this.pageEpoch) this.loadingMore = false
    }
  }

  // Volatile navigation and pagination links cannot be stored. Follow only
  // the recorded choices in a fresh catalog, then match the full publication
  // digest. No scan of other folders, no link supplied by a saved row.
  private async loadCatalog(client: OpdsClient, root: string, steps: string[] | undefined,
    owns: () => boolean): Promise<OpdsParseResult> {
    let catalog = await client.fetchCatalog(this.currentUrl)
    if (!steps) return catalog
    const seen = new Set<string>()
    for (const step of steps) {
      if (!owns()) throw new Error('OPDS request cancelled')
      seen.add(catalog.feedUrl)
      const matches = step === 'next' ?
        catalog.links.filter((link: OpdsLink): boolean => link.kind === OpdsLinkKind.NEXT).map((link: OpdsLink): string => link.href) :
        catalog.navigation.filter((item: OpdsCatalogDto): boolean =>
          opdsHistoryPublicationKey(item.id) === step).map((item: OpdsCatalogDto): string => item.href)
      if (matches.length !== 1) throw new PrivateLibraryRequestError('response')
      const next = resolveOpdsHref(catalog.feedUrl, matches[0])
      if (seen.has(next) || !canRequestOpdsHistoryUrl(root, next)) throw new PrivateLibraryRequestError('pagination')
      catalog = await client.fetchCatalog(next)
    }
    return catalog
  }

  /** @throws 搜索分页或历史身份计算失败时交由目录加载流程报告。 */
  private async findSearchHistoryCatalog(
    client: OpdsClient, rootUrl: string, history: RemoteReadHistoryEntry, ownsRequest: () => boolean,
  ): Promise<OpdsParseResult> {
    const query = history.opdsSearchQuery
    if (query === undefined) throw new Error('Missing OPDS search intent')
    const root = await client.fetchCatalog(rootUrl)
    if (!ownsRequest()) throw new Error('OPDS request cancelled')
    const searchUrl = await client.searchUrl(root, query)
    if (!ownsRequest()) throw new Error('OPDS request cancelled')
    if (!canRequestOpdsHistoryUrl(rootUrl, searchUrl)) throw new Error('Invalid OPDS search endpoint')
    let catalog = await client.fetchCatalog(searchUrl)
    const visited = new Set<string>()
    while (true) {
      if (!ownsRequest()) throw new Error('OPDS request cancelled')
      visited.add(catalog.feedUrl)
      if (catalog.publications.some((publication: OpdsBookDto): boolean =>
        opdsHistoryPublicationKey(publication.id) === history.resourceId)) return catalog
      const next = catalog.links.find((link: OpdsLink): boolean => link.rel?.toLocaleLowerCase() === 'next')
      if (next === undefined) throw new Error('OPDS history publication unavailable')
      const nextUrl = resolveOpdsHref(catalog.feedUrl, next.href)
      if (visited.has(nextUrl) || !canRequestOpdsHistoryUrl(rootUrl, nextUrl)) throw new Error('Invalid OPDS history pagination')
      catalog = await client.fetchCatalog(nextUrl)
    }
  }

  /** @throws 历史身份计算失败时中止阅读入口。 */
  private readerHistoryLocator(publication: OpdsBookDto): OpdsHistoryLocator | undefined {
    const record = this.record
    if (record === undefined) return undefined
    const locator = opdsHistoryLocator(record.server.rootUrl, this.currentUrl)
    if (locator !== undefined) return locator
    const history = this.params?.remoteHistory
    const query = history !== undefined && history.resourceId === opdsHistoryPublicationKey(publication.id)
      ? history.opdsSearchQuery : this.currentUrl === this.params?.feedUrl && publication.id === this.params?.publicationId
        ? this.params?.searchQuery : undefined
    if (query !== undefined) return opdsSearchHistoryLocator(record.server.rootUrl, this.currentUrl, query)
    const steps = history?.opdsNavigation ?? this.params?.navigationSteps
    return steps?.length && canRequestOpdsHistoryUrl(record.server.rootUrl, this.currentUrl) ?
      { opdsNavigation: steps } : undefined
  }

  private applyCatalog(catalog: OpdsParseResult, append: boolean): void {
    if (!append) {
      this.visited.clear()
      this.publicationFeeds = []
      this.navigationFeeds = []
      this.navigation = []
      this.publications = []
    }
    const feeds = new Set<string>(this.navigation.map((item: OpdsCatalogDto): string => item.href))
    const ids = new Set<string>(this.publications.map((item: OpdsBookDto): string => item.id))
    const links = catalog.navigation.filter((item: OpdsCatalogDto): boolean => {
      if (feeds.has(item.href) || item.href === catalog.feedUrl) return false
      feeds.add(item.href)
      return true
    })
    const works = catalog.publications.filter((item: OpdsBookDto): boolean => {
      if (ids.has(item.id)) return false
      ids.add(item.id)
      return true
    })
    const next = catalog.links.find((link: OpdsLink): boolean => link.kind === OpdsLinkKind.NEXT)?.href ?? ''
    if (append && !links.length && !works.length && next) throw new PrivateLibraryRequestError('pagination')
    this.visited.add(catalog.feedUrl)
    this.navigation = this.navigation.concat(links)
    links.forEach(() => { this.navigationFeeds.push(catalog.feedUrl) })
    this.publications = this.publications.concat(works)
    works.forEach(() => { this.publicationFeeds.push(catalog.feedUrl) })
    this.next = next
  }

  private initialCatalogUrl(rootUrl: string): string {
    const history = this.params?.remoteHistory
    if (history !== undefined) {
      const feed = resolveOpdsHistoryFeed(rootUrl, history)
      if (feed === undefined) throw new Error('Invalid OPDS history locator')
      return feed
    }
    const feedUrl = this.params?.feedUrl
    if (feedUrl === undefined || feedUrl.trim().length === 0) {
      return rootUrl
    }
    return feedUrl
  }

  private stepsTo(feed: string, folder?: OpdsCatalogDto): string[] | undefined {
    const steps = this.params.navigationSteps?.slice() ?? (this.params.feedUrl ? undefined : [])
    const page = Array.from(this.visited).indexOf(feed)
    if (!steps || page < 0) return undefined
    for (let index = 0; index < page; index++) steps.push('next')
    if (folder) {
      if (this.navigation.some((other: OpdsCatalogDto, index: number): boolean =>
        other.id === folder.id && other.href !== folder.href && this.navigationFeeds[index] === feed)) return undefined
      try {
        steps.push(opdsHistoryPublicationKey(folder.id))
      } catch (error) {
        DiagnosticLogger.exception('opds_browse_page', 'history_step_failed', error)
        return undefined
      }
    }
    return steps
  }

  private visit(item: PrivateLibraryItem): void {
    const expectedServerId = this.record?.server.id
    if (item.kind === 'folder') {
      const link = this.navigation[item.index]
      this.onNavigate({ feedTitle: item.title, feedUrl: link.href, expectedServerId,
        navigationSteps: this.stepsTo(this.navigationFeeds[item.index], link) })
    } else {
      const publication = this.publications[item.index]
      this.onNavigate({ expectedServerId, publication, publicationId: publication.id, publicationTitle: item.title,
        feedUrl: this.publicationFeeds[item.index], navigationSteps: this.stepsTo(this.publicationFeeds[item.index]) })
    }
  }

  private async openPublication(publication: OpdsBookDto): Promise<void> {
    const record = this.record
    if (!record) return
    const epoch = this.pageEpoch
    this.selectedPublication = publication
    try {
      const pages = await this.store().createOpdsClient(record).readingPages(publication)
      if (epoch !== this.pageEpoch) return
      this.selectedImages = pages
      const history = this.params.remoteHistory
      if (!history || this.params.historyDetailOnly) {
        const entry = this.publicationHistory(record, publication)
        const comicId = `opds:${record.server.id}:comic:${this.shortHash(publication.id)}`
        this.params.display?.present(privateFootprint(comicId, publication.title, { publication: entry }))
        this.rememberArtwork(comicId, record, publication)
      }
      if (history && !this.params.historyDetailOnly) {
        const chapterId = this.publicationChapter(record, publication)
        if (chapterId === history.chapterId && pages.length > 0) this.openReader()
        else this.status.fail('opds_error_publication', () => this.loadInitial(), undefined,
          pages.length === 0 ? 'opds_no_readable_urls' : 'server_missing_work')
      }
    } catch (error) {
      if (epoch === this.pageEpoch) {
        this.status.fail('opds_error_publication', () => this.openPublication(publication), error as Error)
      }
    }
  }

  private openReader(): void {
    const record = this.record
    const publication = this.selectedPublication
    if (!record || !publication) return
    try {
      const comic = this.createSelectedPublicationComic()
      if (comic) this.startReading(record, publication, comic)
    } catch (error) {
      this.status.fail('opds_error_publication', async () => { this.openReader() }, error as Error)
    }
  }

  /** @throws 无法核对出版物身份时交由详情加载、阅读或收藏入口处理。 */
  private publicationChapter(record: OpdsServerRecord, publication: OpdsBookDto): string {
    const history = this.params?.remoteHistory
    const prefix = 'opds:' + record.server.id + ':chapter:'
    // A signed search can yield a different feed URL for the same book.
    // Keep the chapter key a reader has actually used after re-identification.
    if (history && history.serverId === record.server.id &&
      history.comicId === 'opds:' + record.server.id + ':comic:' + this.shortHash(publication.id) &&
      history.resourceId === opdsHistoryPublicationKey(publication.id) &&
      history.chapterId.startsWith(prefix) && /^[0-9a-f]{8}$/.test(history.chapterId.slice(prefix.length))) {
      return history.chapterId
    }
    const locator = this.readerHistoryLocator(publication)
    return prefix + this.shortHash(publication.id + (locator?.opdsSearchQuery || locator?.opdsNavigation ? '' : this.currentUrl))
  }

  /** @throws 无法计算作品身份时由当前的详情加载或阅读操作处理。 */
  private publicationHistory(record: OpdsServerRecord, publication: OpdsBookDto): RemoteReadHistoryEntry | undefined {
    const locator = this.readerHistoryLocator(publication)
    if (!locator) return undefined
    const comicId = `opds:${record.server.id}:comic:${this.shortHash(publication.id)}`
    const chapterId = this.publicationChapter(record, publication)
    return { kind: 'opds', comicId, chapterId, serverId: record.server.id,
      resourceId: opdsHistoryPublicationKey(publication.id), title: publication.title, chapterTitle: publication.title,
      opdsRootFeed: locator.opdsRootFeed, opdsFeedPath: locator.opdsFeedPath, opdsSearchQuery: locator.opdsSearchQuery,
      opdsNavigation: locator.opdsNavigation }
  }

  private rememberArtwork(comicId: string, record: OpdsServerRecord, publication: OpdsBookDto): void {
    const artwork = opdsCover(publication)
    if (artwork) rememberPrivateHistoryCover(this.getUIContext().getHostContext() as common.UIAbilityContext,
      comicId, { uri: artwork, identity: this.shortHash(publication.id),
        sourceKind: ComicSourceKind.OPDS_REMOTE, remoteServerId: record.server.id })
  }

  /** @throws 阅读历史准备失败时由按钮操作报告。 */
  private startReading(record: OpdsServerRecord, publication: OpdsBookDto, comic: Comic): void {
    const chapter = comic.chapters[0]
    const config = createReaderSessionConfigFromComic(comic, chapter.id)
    config.remoteHistory = this.publicationHistory(record, publication)
    this.rememberArtwork(comic.id, record, publication)
    console.info(`[OPDS] step=open_reader images=${chapter.pageCount}`)
    RouterHelper.pushReader(config)
  }

  private isSelectedPublicationFavorited(): boolean {
    const record = this.record
    const publication = this.selectedPublication
    if (record === undefined || publication === undefined || this.favoriteRevision < 0) {
      return false
    }
    return this.libraryStore.findByRemote(record.server.id, publication.id) !== undefined
  }

  /** @throws 无法核对出版物身份时不打开阅读器或写入书架。 */
  private createSelectedPublicationComic(): Comic | undefined {
    const record = this.record
    const publication = this.selectedPublication
    if (record === undefined || publication === undefined || this.selectedImages.length === 0) {
      return undefined
    }
    const now = Date.now()
    const comicId = `opds:${record.server.id}:comic:${this.shortHash(publication.id)}`
    const chapterId = this.publicationChapter(record, publication)
    const pages = this.selectedImages.map((image: OpdsImageDto, index: number): Page => {
      const name = image.title === undefined || image.title.length === 0 ? `page-${index + 1}` : image.title
      return {
        id: `${chapterId}:page:${index + 1}`,
        comicId,
        chapterId,
        index,
        fileName: name,
        uri: image.href,
        sortKey: normalizeSortKey(name),
      }
    })
    const chapter: Chapter = {
      id: chapterId,
      comicId,
      title: publication.title,
      index: 0,
      sourcePath: this.currentUrl,
      sortKey: normalizeSortKey(publication.title),
      pages,
      pageCount: pages.length,
      createdAt: now,
      updatedAt: now,
    }
    return {
      id: comicId,
      title: publication.title,
      subtitle: publication.summary,
      author: publication.author,
      sourceKind: ComicSourceKind.OPDS_REMOTE,
      sourcePath: this.currentUrl,
      remoteServerId: record.server.id,
      remoteResourceId: publication.id,
      coverUri: opdsCover(publication) ?? pages[0].uri,
      sortTitle: normalizeSortKey(publication.title),
      preferredDirection: ReadingDirection.RIGHT_TO_LEFT,
      chapters: [chapter],
      chapterCount: 1,
      pageCount: pages.length,
      createdAt: now,
      updatedAt: now,
      lastImportedAt: now,
    }
  }

  private addSelectedPublicationToLibrary(): void {
    const record = this.record
    const publication = this.selectedPublication
    if (record === undefined || publication === undefined) {
      return
    }
    if (this.libraryStore.findByRemote(record.server.id, publication.id) !== undefined) {
      this.showToast(s('common_already_in_library'))
      return
    }
    try {
      const comic = this.createSelectedPublicationComic()
      if (comic === undefined) {
        this.showToast(s('common_no_images_to_add'))
        return
      }
      if (this.libraryPersistenceService === undefined) {
        this.libraryStore.upsertComic(comic)
      } else {
        upsertComicAndPersistLibraryStore(this.libraryStore, this.libraryPersistenceService, comic)
      }
      this.favoriteRevision += 1
      this.onLibraryChanged()
      this.showToast(s('common_added_to_library'))
      console.info(`[Favorite] step=opds_add_ok pages=${comic.pageCount}`)
    } catch (error) {
      this.status.fail('common_add_to_library_failed', async () => { this.addSelectedPublicationToLibrary() }, error as Error)
      this.showToast(s('common_add_to_library_failed'))
      DiagnosticLogger.error('opds_browse_page', 'opds_add_failed', '[Favorite] step=opds_add_failed code=opds_add_failed')
    }
  }

  private showToast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast(komaToastOptions({ message: message }))
    } catch (_err) {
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

  @Computed
  private get entries(): PrivateLibraryItem[] {
    const rows = this.navigation.map((item: OpdsCatalogDto, index: number): PrivateLibraryItem => {
      return { key: 'directory:' + index, index, kind: 'folder',
        title: item.title === item.href || /^https?:\/\//i.test(item.title) ? s('opds_catalog_label') : item.title }
    })
    this.publications.forEach((item: OpdsBookDto, index: number) => {
      rows.push({ key: 'book:' + index, index, kind: 'work', title: item.title, author: item.author,
        cover: opdsCover(item), imageId: this.shortHash(item.id),
        subtitle: item.pageCount ? s('komga_pages_count').replace('%s', String(item.pageCount)) : '' })
    })
    return rows
  }

  @Builder
  private Detail(publication: OpdsBookDto) {
    SecondaryListScaffold() {
      ListItem() {
        Column({ space: ThemeConstants.SPACE_MD }) {
          if (opdsCover(publication)) {
            Stack() {
              SymbolGlyph($r('sys.symbol.book')).fontColor([ThemeConstants.TEXT_TERTIARY])
              CachedCoverImage({ uri: opdsCover(publication), sourceKind: ComicSourceKind.OPDS_REMOTE,
                coverOwnerId: this.shortHash(publication.id), remoteServerId: this.record?.server.id,
                sourceImageId: this.shortHash(publication.id) })
            }
            .width(ThemeConstants.LIST_COVER_WIDTH * 2)
            .height(ThemeConstants.LIST_COVER_HEIGHT * 2)
            .borderRadius(ThemeConstants.RADIUS_COVER)
            .backgroundColor(ThemeConstants.COVER_PLACEHOLDER)
            .clip(true)
          }
          if (publication.author) {
            Text(publication.author)
              .fontSize(ThemeConstants.FONT_SIZE_BODY)
              .fontColor(ThemeConstants.TEXT_SECONDARY)
              .textAlign(TextAlign.Center)
          }
          if (this.selectedImages.length > 0) {
            KomaActionButton({
              label: s('opds_action_read_images').replace('%s', String(this.selectedImages.length)),
              kind: 'primary', fullWidth: true, action: () => { this.openReader() },
            })
            KomaActionButton({
              label: this.isSelectedPublicationFavorited() ? s('common_in_library') : s('common_add_to_library'),
              kind: 'secondary', fullWidth: true, action: () => { this.addSelectedPublicationToLibrary() },
            })
          } else {
            Text(s(publication.acquisitionLinks.length > 0 ? 'opds_file_only' : 'opds_no_readable_urls'))
              .fontSize(ThemeConstants.FONT_SIZE_BODY)
              .fontColor(ThemeConstants.TEXT_SECONDARY)
              .textAlign(TextAlign.Center)
          }
          if (publication.summary) {
            Text(publication.summary)
              .width('100%')
              .fontSize(ThemeConstants.FONT_SIZE_BODY)
              .fontColor(ThemeConstants.TEXT_PRIMARY)
          }
        }
        .width('100%')
        .padding(ThemeConstants.SPACE_LG)
        .borderRadius(ThemeConstants.RADIUS_CARD)
        .backgroundColor(ThemeConstants.CARD)
      }
    }
  }

  build() {
    if (this.loading || this.status.blocking()) {
      PrivateLibraryState({ failure: this.status.failure, loading: this.loading || this.status.retrying,
        onRetry: () => { void this.status.retry() } })
    } else if (this.selectedPublication) {
      this.Detail(this.selectedPublication)
    } else if (!this.entries.length && !this.next) {
      PrivateLibraryState({ title: s('opds_empty_catalog') })
    } else {
      PrivateLibraryCatalog({ display: this.params.display, serverId: this.record?.server.id,
        sourceKind: ComicSourceKind.OPDS_REMOTE, items: this.entries, hasMore: !!this.next,
        loadingMore: this.loadingMore, failure: this.status.failure, emptyTitle: s('opds_empty_catalog'),
        onRetry: () => { void this.status.retry() }, onMore: () => { void this.loadMore() },
        onOpen: (item: PrivateLibraryItem) => { this.visit(item) },
      })
    }
  }
}
