import { komaToastOptions } from '../theme/KomaPopupOptions'
import { common } from '@kit.AbilityKit'
import { RouterHelper } from '../common/RouterHelper'
import { PrivateLibraryDisplay, PrivateLibraryRoute } from '../state/PrivateLibraryDisplay'
import { PrivateLibraryCatalog, PrivateLibraryItem } from '../components/PrivateLibraryCatalog'
import { PrivateLibraryState, PrivateLibraryStatus } from '../components/PrivateLibraryState'
import { PrivateLibraryRequestError } from '../remote/PrivateLibraryRequest'
import { KomaActionButton } from '../components/ui/KomaActionButton'
import { Chapter, Comic, ComicSourceKind } from '../model/ComicModels'
import { LibraryStore } from '../model/LibraryStore'
import {
  LibraryStorePersistenceService,
  upsertComicAndPersistLibraryStore,
} from '../model/LibraryPersistence'
import { createSeededLibraryStore } from '../model/MockLibraryData'
import { MOCK_LIBRARY_READER_SESSION } from '../model/MockLibraryData'
import { ReaderSessionConfig, appReaderSessionStore, createReaderSessionConfigFromComic } from '../model/ReaderSessionStore'
import { RemoteServerStore, KomgaServerRecord } from '../model/RemoteServerStore'
import { KOMGA_BROWSE_PAGE_SIZE, KomgaClient, komgaBrowseRequest } from '../remote/KomgaClient'
import {
  KomgaBookDto,
  KomgaLibraryDto,
  KomgaPageDto,
  KomgaPageImageKind,
  KomgaSeriesDto,
  createKomgaComicId,
  mapKomgaBookToChapter,
  mapKomgaPageToPage,
  mapKomgaSeriesToComic,
} from '../remote/KomgaModels'
import { ThemeConstants } from '../theme/ThemeConstants'
import { AppStrings } from '../i18n/AppStrings'
import { connectLanguageState, LanguageState } from '../state/LanguageState'

function s(name: string): string {
  return AppStrings.get(name)
}

export interface KomgaSeriesRouteParam extends PrivateLibraryRoute {
  series?: KomgaSeriesDto
  libraryId?: string
  seriesId?: string
  seriesTitle?: string
  expectedServerId?: string
  resumeChapterId?: string
}

@ComponentV2
export struct KomgaSeriesPage {
  @Param params: KomgaSeriesRouteParam = {}
  @Local private languageState: LanguageState = connectLanguageState()
  @Event onNavigate: (next: KomgaSeriesRouteParam) => void = () => {}
  @Local private status: PrivateLibraryStatus = new PrivateLibraryStatus('Komga')
  @Local private opening: boolean = false
  @Local private adding: boolean = false
  @Local private libraries: KomgaLibraryDto[] = []
  @Local private selectedLibraryId: string = ''
  @Local private series: KomgaSeriesDto[] = []
  @Local private selectedSeries: KomgaSeriesDto | undefined = undefined
  @Local private books: KomgaBookDto[] = []
  @Local private loading: boolean = true
  @Local private loadingMore: boolean = false
  @Local private page: number = 0
  @Local private hasMore: boolean = true
  @Local private favoriteRevision: number = 0
  private record?: KomgaServerRecord
  private client?: KomgaClient
  private pageEpoch: number = 0
  private catalogEpoch: number = 0
  private booksEpoch: number = 0
  private readerEpoch: number = 0
  @Param libraryStore: LibraryStore = createSeededLibraryStore()
  @Param libraryPersistenceService?: LibraryStorePersistenceService = undefined
  @Event onLibraryChanged: () => void = () => {}

  private store(): RemoteServerStore {
    return new RemoteServerStore(this.getUIContext().getHostContext() as common.UIAbilityContext)
  }

  aboutToAppear(): void {
    this.loadInitial()
  }

  aboutToDisappear(): void {
    this.pageEpoch += 1
    this.catalogEpoch += 1
    this.booksEpoch += 1
    this.readerEpoch += 1
    this.client = undefined
    this.status.failure = undefined
  }

  private async loadInitial(): Promise<void> {
    const pageEpoch = ++this.pageEpoch
    this.loading = true
    this.status.failure = undefined
    let stage = 'komga_error_settings'
    try {
      const store = this.store()
      const saved = await store.loadKomga()
      if (pageEpoch !== this.pageEpoch) return
      if (saved === undefined) {
        this.status.fail(stage, () => this.loadInitial(), undefined, 'komga_config_required')
        return
      }
      if (this.params?.expectedServerId !== undefined && this.params.expectedServerId !== saved.server.id) {
        this.status.fail(stage, () => this.loadInitial(), undefined, 'remote_history_server_mismatch')
        return
      }
      this.record = saved
      const client = store.createKomgaClient(saved)
      this.client = client
      const seriesId = this.params?.seriesId
      if (seriesId) {
        const series: KomgaSeriesDto = this.params.series ?? { id: seriesId, name: this.params.seriesTitle || seriesId }
        await this.openSeries(series, this.params.resumeChapterId)
        return
      }
      stage = 'server_error_libraries'
      console.info('[Komga] step=load_libraries_start')
      const libraries = await client.listLibraries()
      if (pageEpoch !== this.pageEpoch) return
      this.libraries = libraries
      this.selectedLibraryId = this.params?.libraryId ?? ''
      console.info(`[Komga] step=load_libraries_ok libraries=${this.libraries.length}`)
      await this.reloadSeries()
    } catch (error) {
      if (pageEpoch !== this.pageEpoch) return
      if (stage === 'komga_error_settings') {
        this.status.fail(stage, () => this.loadInitial(), undefined, 'server_status_load_failed')
      } else {
        this.status.fail(stage, () => this.loadInitial(), error as Error)
      }
    } finally {
      if (pageEpoch === this.pageEpoch) this.loading = false
    }
  }

  private async reloadSeries(): Promise<void> {
    this.catalogEpoch += 1
    this.booksEpoch += 1
    this.readerEpoch += 1
    this.loadingMore = false
    this.status.failure = undefined
    this.page = 0
    this.hasMore = true
    this.series = []
    this.selectedSeries = undefined
    this.books = []
    await this.loadMoreSeries()
  }

  private async loadMoreSeries(): Promise<void> {
    if (this.loadingMore || !this.hasMore) {
      return
    }
    const client = this.client
    if (client === undefined) {
      return
    }
    const pageEpoch = this.pageEpoch
    const catalogEpoch = this.catalogEpoch
    const page = this.page
    this.loadingMore = true
    try {
      console.info(`[Komga] step=load_series_start page=${this.page}`)
      const response = await client.listSeries(komgaBrowseRequest(page, this.selectedLibraryId))
      if (pageEpoch !== this.pageEpoch || catalogEpoch !== this.catalogEpoch) return
      const seen = new Set<string>(this.series.map((item: KomgaSeriesDto): string => item.id))
      const added = response.content.filter((item: KomgaSeriesDto): boolean => {
        if (seen.has(item.id)) return false
        seen.add(item.id)
        return true
      })
      if (added.length === 0 && (response.content.length > 0 || response.last === false)) {
        throw new PrivateLibraryRequestError('pagination')
      }
      this.series = this.series.concat(added)
      this.hasMore = response.last === undefined ? response.content.length >= KOMGA_BROWSE_PAGE_SIZE : !response.last
      this.page = page + 1
      console.info(`[Komga] step=load_series_ok count=${response.content.length} total=${this.series.length}`)
    } catch (error) {
      if (pageEpoch !== this.pageEpoch || catalogEpoch !== this.catalogEpoch) return
      this.status.fail('komga_error_series', () => this.loadMoreSeries(), error as Error, '', page > 0)
      return
    } finally {
      if (pageEpoch === this.pageEpoch && catalogEpoch === this.catalogEpoch) this.loadingMore = false
    }
  }

  private async openSeries(series: KomgaSeriesDto, resumeChapterId: string = ''): Promise<void> {
    const client = this.client
    if (client === undefined) {
      return
    }
    const pageEpoch = this.pageEpoch
    const booksEpoch = ++this.booksEpoch
    this.readerEpoch += 1
    this.selectedSeries = series
    this.books = []
    this.status.failure = undefined
    try {
      console.info(`[Komga] step=load_books_start series=${series.id}`)
      const books = await client.listBooksForSeries(series.id)
      if (pageEpoch !== this.pageEpoch || booksEpoch !== this.booksEpoch) return
      this.books = books
      console.info(`[Komga] step=load_books_ok books=${this.books.length}`)
    } catch (error) {
      if (pageEpoch !== this.pageEpoch || booksEpoch !== this.booksEpoch) return
      this.status.fail('komga_error_books', () => this.openSeries(series, resumeChapterId), error as Error)
      return
    }
    if (resumeChapterId.length > 0 && this.record !== undefined) {
      const book = this.books.find((item: KomgaBookDto): boolean =>
        `komga:${this.record?.server.id}:book:${item.id}` === resumeChapterId)
      if (book !== undefined) {
        await this.openBook(book)
      } else {
        this.status.fail('komga_error_books', () => this.openSeries(series, resumeChapterId), undefined, 'komga_hint_resume')
      }
    }
  }

  private visit(item: PrivateLibraryItem): void {
    if (this.selectedSeries) {
      if (!this.opening && !this.adding) void this.openBook(this.books[item.index])
      return
    }
    const series = this.series[item.index]
    this.onNavigate({ expectedServerId: this.record?.server.id, libraryId: this.selectedLibraryId,
      seriesId: series.id, seriesTitle: this.seriesTitle(series), series })
  }

  private async openBook(book: KomgaBookDto): Promise<void> {
    const client = this.client
    const record = this.record
    const series = this.selectedSeries
    if (client === undefined || record === undefined || series === undefined) {
      return
    }
    const pageEpoch = this.pageEpoch
    this.opening = true
    const readerEpoch = ++this.readerEpoch
    try {
      console.info(`[Komga] step=load_pages_start book=${book.id}`)
      const pageDtos = await client.listBookPages(book.id)
      if (pageEpoch !== this.pageEpoch || readerEpoch !== this.readerEpoch) return
      if (pageDtos.length === 0) {
        this.status.fail('komga_error_pages', () => this.openBook(book), undefined, 'server_no_pages')
        return
      }
      const comicId = createKomgaComicId(record.server.id, series.id)
      const chapterId = `komga:${record.server.id}:book:${book.id}`
      const pages = pageDtos.map((page: KomgaPageDto) => {
        const mapped = mapKomgaPageToPage(record.server.id, book.id, comicId, chapterId, page)
        mapped.uri = client.getPageImageUrl(book.id, page.number, KomgaPageImageKind.STREAM)
        return mapped
      })
      const chapter: Chapter = mapKomgaBookToChapter(record.server.id, book, comicId, pages, 0)
      const comic: Comic = mapKomgaSeriesToComic(record.server.id, series, [chapter])
      const firstPage = pageDtos[0]
      if (firstPage !== undefined) {
        comic.coverUri = client.getPageImageUrl(book.id, firstPage.number, KomgaPageImageKind.THUMBNAIL)
      }
      const config = createReaderSessionConfigFromComic(comic, chapter.id)
      appReaderSessionStore((this.getUIContext().getHostContext() as common.UIAbilityContext).filesDir).saveRemoteHistory({
        kind: 'komga', comicId, chapterId: chapter.id, serverId: record.server.id,
        resourceId: series.id, title: comic.title, chapterTitle: chapter.title,
      })
      this.installReaderSession(config)
      console.info(`[Komga] step=open_reader book=${book.id} pages=${pages.length}`)
      RouterHelper.pushReader()
    } catch (error) {
      if (pageEpoch !== this.pageEpoch || readerEpoch !== this.readerEpoch) return
      this.status.fail('komga_error_pages', () => this.openBook(book), error as Error)
    } finally {
      if (pageEpoch === this.pageEpoch && readerEpoch === this.readerEpoch) this.opening = false
    }
  }

  private isSelectedSeriesFavorited(): boolean {
    const record = this.record
    const series = this.selectedSeries
    if (record === undefined || series === undefined || this.favoriteRevision < 0) {
      return false
    }
    return this.libraryStore.findByRemote(record.server.id, series.id) !== undefined
  }

  private async addSelectedSeriesToLibrary(): Promise<void> {
    const client = this.client
    const record = this.record
    const series = this.selectedSeries
    if (client === undefined || record === undefined || series === undefined) {
      return
    }
    if (this.adding || this.opening || this.books.length === 0) return
    if (this.libraryStore.findByRemote(record.server.id, series.id) !== undefined) {
      this.showToast(s('common_already_in_library'))
      return
    }
    const pageEpoch = this.pageEpoch
    const booksEpoch = this.booksEpoch
    this.adding = true
    try {
      console.info(`[Favorite] step=komga_add_start server=${record.server.id} resource=${series.id}`)
      const bookRows = this.books
      const comicId = createKomgaComicId(record.server.id, series.id)
      const chapters: Chapter[] = []
      for (let index = 0; index < bookRows.length; index += 1) {
        const book = bookRows[index]
        const chapterId = `komga:${record.server.id}:book:${book.id}`
        const pageDtos = await client.listBookPages(book.id)
        if (pageEpoch !== this.pageEpoch || booksEpoch !== this.booksEpoch) return
        const pages = pageDtos.map((page: KomgaPageDto) => {
          const mapped = mapKomgaPageToPage(record.server.id, book.id, comicId, chapterId, page)
          mapped.uri = client.getPageImageUrl(book.id, page.number, KomgaPageImageKind.STREAM)
          return mapped
        })
        chapters.push(mapKomgaBookToChapter(record.server.id, book, comicId, pages, index))
      }
      const comic = mapKomgaSeriesToComic(record.server.id, series, chapters)
      comic.coverUri = client.seriesThumbnail(series.id)
      if (this.libraryPersistenceService === undefined) {
        this.libraryStore.upsertComic(comic)
      } else {
        upsertComicAndPersistLibraryStore(this.libraryStore, this.libraryPersistenceService, comic)
      }
      if (pageEpoch === this.pageEpoch) this.favoriteRevision += 1
      this.onLibraryChanged()
      this.showToast(s('common_added_to_library'))
      console.info(`[Favorite] step=komga_add_ok chapters=${chapters.length} pages=${comic.pageCount}`)
    } catch (error) {
      if (pageEpoch !== this.pageEpoch || booksEpoch !== this.booksEpoch) return
      this.status.fail('common_add_to_library_failed', () => this.addSelectedSeriesToLibrary(), error as Error)
      this.showToast(s('common_add_to_library_failed'))
    } finally {
      if (pageEpoch === this.pageEpoch) this.adding = false
    }
  }

  private showToast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast(komaToastOptions({ message: message }))
    } catch (_err) {
    }
  }

  private installReaderSession(config: ReaderSessionConfig): void {
    MOCK_LIBRARY_READER_SESSION.comicId = config.comicId
    MOCK_LIBRARY_READER_SESSION.chapterId = config.chapterId
    MOCK_LIBRARY_READER_SESSION.chapterIds = config.chapterIds
    MOCK_LIBRARY_READER_SESSION.chapterTitles = config.chapterTitles
    MOCK_LIBRARY_READER_SESSION.title = config.title
    MOCK_LIBRARY_READER_SESSION.chapterTitle = config.chapterTitle
    MOCK_LIBRARY_READER_SESSION.totalPages = config.totalPages
    MOCK_LIBRARY_READER_SESSION.pageUris = config.pageUris
    MOCK_LIBRARY_READER_SESSION.pageIds = config.pageIds
    MOCK_LIBRARY_READER_SESSION.pageWidths = config.pageWidths
    MOCK_LIBRARY_READER_SESSION.pageHeights = config.pageHeights
    MOCK_LIBRARY_READER_SESSION.sourceRuntimeId = config.sourceRuntimeId
    MOCK_LIBRARY_READER_SESSION.sourceMangaUrl = config.sourceMangaUrl
    MOCK_LIBRARY_READER_SESSION.sourceKind = config.sourceKind
    MOCK_LIBRARY_READER_SESSION.remoteServerId = config.remoteServerId
  }

  private seriesTitle(item: KomgaSeriesDto): string {
    if (typeof item.metadata?.title === 'string' && item.metadata.title.length > 0) {
      return item.metadata.title
    }
    return item.name
  }

  private bookTitle(item: KomgaBookDto): string {
    if (typeof item.metadata?.title === 'string' && item.metadata.title.length > 0) {
      return item.metadata.title
    }
    return item.name
  }

  @Builder
  private LibraryFilter() {
    Column({ space: ThemeConstants.SPACE_MD }) {
      Text(s('komga_section_libraries'))
        .fontSize(ThemeConstants.FONT_SIZE_META)
        .fontWeight(FontWeight.Medium)
        .fontColor(ThemeConstants.BRAND_PRIMARY)
        .width('100%')
      Flex({ wrap: FlexWrap.Wrap }) {
        KomaActionButton({
          label: s('common_all'),
          kind: this.selectedLibraryId.length === 0 ? 'primary' : 'ghost',
          compact: true,
          controlHeight: ThemeConstants.FILTER_CHIP_HEIGHT,
          action: () => {
            if (this.selectedLibraryId.length === 0) return
            this.selectedLibraryId = ''
            this.reloadSeries()
          },
        })
          .margin({ right: ThemeConstants.SPACE_SM, bottom: ThemeConstants.SPACE_SM })
        ForEach(this.libraries, (library: KomgaLibraryDto) => {
          KomaActionButton({
            label: library.name,
            kind: this.selectedLibraryId === library.id ? 'primary' : 'ghost',
            compact: true,
            controlHeight: ThemeConstants.FILTER_CHIP_HEIGHT,
            action: () => {
              if (this.selectedLibraryId === library.id) return
              this.selectedLibraryId = library.id
              this.reloadSeries()
            },
          })
            .margin({ right: ThemeConstants.SPACE_SM, bottom: ThemeConstants.SPACE_SM })
        }, (library: KomgaLibraryDto) => library.id)
      }
      .width('100%')
    }
    .width('100%')
    .padding(ThemeConstants.SPACE_LG)
    .borderRadius(ThemeConstants.RADIUS_CARD)
    .backgroundColor(ThemeConstants.CARD)
  }

  @Computed
  private get entries(): PrivateLibraryItem[] {
    if (this.selectedSeries) {
      return this.books.map((book: KomgaBookDto, index: number): PrivateLibraryItem => {
        const pages = book.media?.pagesCount
        return { key: 'book:' + book.id, kind: 'work', index, title: this.bookTitle(book),
          subtitle: pages === undefined ? '' : s('komga_pages_count').replace('%s', String(pages)),
          cover: this.client?.bookThumbnail(book.id) }
      })
    }
    return this.series.map((item: KomgaSeriesDto, index: number): PrivateLibraryItem => {
      return { key: 'series:' + item.id, kind: 'work', index, title: this.seriesTitle(item),
        subtitle: item.booksCount === undefined ? '' : s('komga_books_count').replace('%s', String(item.booksCount)),
        cover: this.client?.seriesThumbnail(item.id) }
    })
  }

  @Builder
  private SeriesActions() {
    Column({ space: ThemeConstants.SPACE_MD }) {
      if (this.selectedSeries?.metadata?.summary) {
        Text(this.selectedSeries.metadata.summary)
          .width('100%')
          .fontSize(ThemeConstants.FONT_SIZE_BODY)
          .fontColor(ThemeConstants.TEXT_SECONDARY)
      }
      KomaActionButton({
        label: this.adding || this.opening ? s('common_loading') :
          this.isSelectedSeriesFavorited() ? s('common_in_library') : s('common_add_to_library'),
        kind: this.isSelectedSeriesFavorited() ? 'primary' : 'secondary',
        isEnabled: !this.adding && !this.opening && this.books.length > 0,
        fullWidth: true,
        action: () => { void this.addSelectedSeriesToLibrary() },
      })
    }
    .width('100%')
  }

  build() {
    if (this.loading || this.status.blocking()) {
      PrivateLibraryState({ loading: this.loading || this.status.retrying, failure: this.status.failure,
        onRetry: () => { void this.status.retry() } })
    } else {
      PrivateLibraryCatalog({
        display: this.params.display, serverId: this.record?.server.id, sourceKind: ComicSourceKind.KOMGA_REMOTE,
        items: this.entries, emptyTitle: s(this.selectedSeries ? 'komga_books_empty' : 'kavita_series_empty_title'),
        loadingMore: this.loadingMore, failure: this.status.failure,
        hasMore: !this.selectedSeries && this.hasMore,
        onOpen: (item: PrivateLibraryItem) => { this.visit(item) },
        onMore: () => { void this.loadMoreSeries() }, onRetry: () => { void this.status.retry() },
      }) {
        if (this.selectedSeries) {
          this.SeriesActions()
        } else {
          this.LibraryFilter()
        }
      }
    }
  }
}
