import { komaToastOptions } from '../theme/KomaPopupOptions'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { common } from '@kit.AbilityKit'
import { SecondaryListScaffold } from '../components/SecondaryListScaffold'
import { KomaActionButton } from '../components/ui/KomaActionButton'
import { PrivateLibraryRoute } from '../state/PrivateLibraryDisplay'
import { PrivateLibraryCatalog, PrivateLibraryItem } from '../components/PrivateLibraryCatalog'
import { PrivateLibraryState, PrivateLibraryStatus } from '../components/PrivateLibraryState'
import { PrivateLibraryRequestError } from '../remote/PrivateLibraryRequest'
import { CachedCoverImage } from '../components/CachedCoverImage'
import { ConciseListRow } from '../components/ui/ConciseListRow'
import { RemoteServerStore, KavitaServerRecord } from '../model/RemoteServerStore'
import {
  createKavitaChapterId,
  createKavitaComicId,
  KavitaChapterDto,
  KavitaChapterInfoDto,
  KavitaFileDimensionDto,
  KavitaLibraryDto,
  KavitaSeriesDto,
  KavitaVolumeDto,
  mapKavitaChapterToChapter,
  mapKavitaPageToPage,
  mapKavitaSeriesToComic,
} from '../remote/KavitaModels'
import { ThemeConstants } from '../theme/ThemeConstants'
import { AppStrings } from '../i18n/AppStrings'
import { connectLanguageState, LanguageState } from '../state/LanguageState'
import { LibraryStore } from '../model/LibraryStore'
import type { RemoteReadHistoryEntry } from '../model/RemoteReaderSession'
import { privateFootprint } from '../model/PrivateLibraryWork'
import {
  LibraryStorePersistenceService,
  upsertComicAndPersistLibraryStore,
} from '../model/LibraryPersistence'
import { rememberPrivateHistoryCover } from '../model/CoverImageCacheService'
import { createSeededLibraryStore } from '../model/MockLibraryData'
import {
  Chapter,
  Comic,
  ComicSourceKind,
  Page,
} from '../model/ComicModels'

function s(name: string): string {
  return AppStrings.get(name)
}

const KAVITA_SERIES_PAGE_SIZE: number = 50

interface KavitaChapterRow {
  key: string
  volume: KavitaVolumeDto
  chapter?: KavitaChapterDto
}

export interface KavitaBrowseRouteParam extends PrivateLibraryRoute {
  libraryName?: string
  series?: KavitaSeriesDto
  libraryId?: number
  seriesId?: string
  seriesTitle?: string
  expectedServerId?: string
  resumeChapterId?: string
}

@ComponentV2
export struct KavitaBrowsePage {
  @Local private languageState: LanguageState = connectLanguageState()
  @Local private libraries: KavitaLibraryDto[] = []
  @Local private selectedSeries: KavitaSeriesDto | undefined = undefined
  @Local private series: KavitaSeriesDto[] = []
  @Local private chapterRows: KavitaChapterRow[] = []
  @Local private loading: boolean = true
  @Local private status: PrivateLibraryStatus = new PrivateLibraryStatus('Kavita')
  @Local private seriesLoadingMore: boolean = false
  @Local private seriesHasMore: boolean = true
  private seriesPage: number = 0
  @Local private openingChapterId: string = ''
  @Local private addingSelectedSeries: boolean = false
  @Local private favoriteRevision: number = 0
  private pageEpoch: number = 0
  private readerEpoch: number = 0
  @Event onNavigate: (next: KavitaBrowseRouteParam) => void = () => {}
  @Param params: KavitaBrowseRouteParam = {}
  @Param libraryStore: LibraryStore = createSeededLibraryStore()
  @Param libraryPersistenceService?: LibraryStorePersistenceService = undefined
  @Event onLibraryChanged: () => void = () => {}
  @Event onOpenReader: (comic: Comic, chapterId: string, history?: RemoteReadHistoryEntry) => void = () => {}
  private record?: KavitaServerRecord

  private store(): RemoteServerStore {
    return new RemoteServerStore(this.getUIContext().getHostContext() as common.UIAbilityContext)
  }

  aboutToAppear(): void {
    void this.loadInitial()
  }

  aboutToDisappear(): void {
    this.pageEpoch++
    this.readerEpoch++
    this.status.failure = undefined
  }

  private async loadInitial(): Promise<void> {
    const epoch = ++this.pageEpoch
    this.loading = true
    this.status.failure = undefined
    let stage = 'server_error_settings'
    try {
      const store = this.store()
      const record = await store.loadKavita()
      if (epoch !== this.pageEpoch) return
      if (!record || (this.params.expectedServerId && this.params.expectedServerId !== record.server.id)) {
        this.status.fail(stage, () => this.loadInitial(), undefined,
          record ? 'remote_history_server_mismatch' : 'kavita_browse_not_configured')
        return
      }
      this.record = record
      const client = store.createKavitaClient(record)
      if (this.params.seriesId) {
        // A search result or reading history may be far beyond page one.
        // Resolve only this ID, without mounting a phantom library above it.
        stage = 'kavita_volumes_load_failed'
        const id = Number(this.params.seriesId)
        if (!Number.isSafeInteger(id) || id <= 0) throw new PrivateLibraryRequestError('response')
        const series = this.params.series ?? (await client.getSeriesByIds([id])).find(
          (row: KavitaSeriesDto): boolean => row.id === id)
        if (epoch !== this.pageEpoch) return
        if (!series || series.id !== id || (this.params.libraryId !== undefined && series.libraryId !== undefined &&
          series.libraryId !== this.params.libraryId)) {
          this.status.fail(stage, () => this.loadInitial(), undefined, 'server_missing_work')
          return
        }
        const volumes = await client.listVolumes(series.id)
        if (epoch !== this.pageEpoch) return
        this.selectedSeries = series
        // History can open a chapter in this same turn. An @Computed based on
        // newly assigned volumes still exposes the previous render here.
        this.chapterRows = this.rowsForVolumes(volumes)
        if (!this.params.resumeChapterId) {
          this.params.display?.present(privateFootprint(createKavitaComicId(record.server.id, series.id),
            this.seriesTitle(series), { libraryId: this.params.libraryId ?? series.libraryId }))
        }
        if (this.params.resumeChapterId) {
          const chapter = this.knownChapters().find((item: KavitaChapterDto): boolean =>
            createKavitaChapterId(record.server.id, item.id) === this.params.resumeChapterId)
          if (chapter) await this.openChapter(chapter)
          else this.status.fail('kavita_chapter_open_failed', () => this.loadInitial(), undefined, 'server_missing_work')
        }
      } else if (this.params.libraryId !== undefined) {
        await this.loadMoreSeries()
      } else {
        stage = 'kavita_browse_load_failed'
        const libraries = await client.listLibraries()
        if (epoch === this.pageEpoch) this.libraries = libraries
      }
    } catch (error) {
      if (epoch === this.pageEpoch) this.status.fail(stage, () => this.loadInitial(), error as Error)
    } finally {
      if (epoch === this.pageEpoch) this.loading = false
    }
  }

  private async loadMoreSeries(): Promise<void> {
    const record = this.record
    const libraryId = this.params.libraryId
    if (!record || libraryId === undefined || this.seriesLoadingMore || !this.seriesHasMore) return
    const epoch = this.pageEpoch
    const page = this.seriesPage + 1
    this.seriesLoadingMore = true
    try {
      const rows = await this.store().createKavitaClient(record).listSeries(libraryId, page, KAVITA_SERIES_PAGE_SIZE)
      if (epoch !== this.pageEpoch) return
      const ids = new Set<number>(this.series.map((series: KavitaSeriesDto): number => series.id))
      const added = rows.filter((series: KavitaSeriesDto): boolean => {
        if (ids.has(series.id)) return false
        ids.add(series.id)
        return true
      })
      if (rows.length > 0 && added.length === 0) throw new PrivateLibraryRequestError('pagination')
      this.series = this.series.concat(added)
      this.seriesPage = page
      this.seriesHasMore = rows.length >= KAVITA_SERIES_PAGE_SIZE
    } catch (error) {
      if (epoch === this.pageEpoch) {
        this.status.fail('kavita_series_load_failed', () => this.loadMoreSeries(), error as Error, '', page > 1)
      }
    } finally {
      if (epoch === this.pageEpoch) this.seriesLoadingMore = false
    }
  }

  private seriesTitle(item: KavitaSeriesDto): string {
    if (item.localizedName) {
      return item.localizedName
    }
    return item.name
  }

  private seriesDetail(item: KavitaSeriesDto): string {
    const pages = item.pages === undefined ? 0 : item.pages
    const read = item.pagesRead === undefined ? 0 : item.pagesRead
    return s('kavita_series_pages_progress').replace('%s', `${read}`).replace('%s', `${pages}`)
  }

  private volumeTitle(item: KavitaVolumeDto): string {
    if (item.name && /^[0-9]+(\.[0-9]+)?$/.test(item.name)) {
      return s('kavita_volume_number_title').replace('%s', item.name)
    }
    if (item.name) {
      return item.name
    }
    if (item.number !== undefined) {
      return s('kavita_volume_number_title').replace('%s', `${item.number}`)
    }
    return s('kavita_volume_unknown_title')
  }

  private volumeDetail(item: KavitaVolumeDto): string {
    const chapters = item.chapters === undefined ? 0 : item.chapters.length
    const pages = item.pages === undefined ? 0 : item.pages
    return s('kavita_volume_detail').replace('%s', `${chapters}`).replace('%s', `${pages}`)
  }

  private chapterTitle(item: KavitaChapterDto): string {
    if (item.titleName) {
      return item.titleName
    }
    if (item.title && /^[0-9]+(\.[0-9]+)?$/.test(item.title)) {
      return s('kavita_chapter_range_title').replace('%s', item.title)
    }
    if (item.title) {
      return item.title
    }
    if (item.range) {
      return s('kavita_chapter_range_title').replace('%s', item.range)
    }
    return s('kavita_chapter_unknown_title')
  }

  private chapterDetail(item: KavitaChapterDto): string {
    const pages = item.pages === undefined ? 0 : item.pages
    const read = item.pagesRead === undefined ? 0 : item.pagesRead
    return s('kavita_series_pages_progress').replace('%s', `${read}`).replace('%s', `${pages}`)
  }

  private rowsForVolumes(volumes: KavitaVolumeDto[]): KavitaChapterRow[] {
    const rows: KavitaChapterRow[] = []
    const seen = new Set<number>()
    volumes.forEach((volume: KavitaVolumeDto): void => {
      rows.push({ key: 'volume:' + volume.id, volume })
      volume.chapters?.forEach((chapter: KavitaChapterDto): void => {
        if (seen.has(chapter.id)) return
        seen.add(chapter.id)
        rows.push({ key: 'chapter:' + chapter.id, volume, chapter })
      })
    })
    return rows
  }

  private knownChapters(): KavitaChapterDto[] {
    return this.chapterRows.filter((row: KavitaChapterRow): boolean => row.chapter !== undefined)
      .map((row: KavitaChapterRow): KavitaChapterDto => row.chapter!)
  }

  private buildChapterPages(record: KavitaServerRecord, chapter: KavitaChapterDto, comicId: string, mappedChapterId: string, info?: KavitaChapterInfoDto): Page[] {
    const client = this.store().createKavitaClient(record)
    const pageCount = info?.pages === undefined ? chapter.pages === undefined ? 0 : chapter.pages : info.pages
    const pages: Page[] = []
    const dimensions: KavitaFileDimensionDto[] = info?.pageDimensions ?? []
    const byNumber = new Map<number, KavitaFileDimensionDto>()
    dimensions.forEach((item: KavitaFileDimensionDto) => {
      if (item.pageNumber !== undefined) byNumber.set(item.pageNumber, item)
    })
    const base = byNumber.has(0) ? 0 : 1
    for (let index = 0; index < pageCount; index += 1) {
      pages.push(mapKavitaPageToPage(
        record.server.id,
        chapter.id,
        comicId,
        mappedChapterId,
        index,
        client.buildReaderImageUrl(chapter.id, index),
        byNumber.get(index + base) ?? dimensions[index],
      ))
    }
    return pages
  }

  private createSeriesComic(record: KavitaServerRecord, series: KavitaSeriesDto, sourceChapters: KavitaChapterDto[]): Comic | undefined {
    const comicId = createKavitaComicId(record.server.id, series.id)
    const chapters: Chapter[] = []
    sourceChapters.forEach((chapter: KavitaChapterDto) => {
      const mappedChapterId = createKavitaChapterId(record.server.id, chapter.id)
      const pages = this.buildChapterPages(record, chapter, comicId, mappedChapterId)
      if (pages.length > 0) {
        chapters.push(mapKavitaChapterToChapter(record.server.id, chapter, comicId, pages))
      }
    })
    const sortedChapters = chapters.sort((left: Chapter, right: Chapter): number => left.index - right.index)
    if (sortedChapters.length === 0) {
      return undefined
    }
    const comic = mapKavitaSeriesToComic(record.server.id, series, sortedChapters[0])
    comic.chapters = sortedChapters
    comic.chapterCount = sortedChapters.length
    comic.pageCount = sortedChapters.reduce((total: number, chapter: Chapter): number => total + chapter.pageCount, 0)
    return comic
  }

  private createReaderComic(record: KavitaServerRecord, series: KavitaSeriesDto, selectedChapter: KavitaChapterDto, info: KavitaChapterInfoDto): Comic | undefined {
    const knownChapters = this.knownChapters()
    const sourceChapters = knownChapters.length === 0 ? [selectedChapter] : knownChapters
    const comicId = createKavitaComicId(record.server.id, series.id)
    const chapters: Chapter[] = []
    sourceChapters.forEach((chapter: KavitaChapterDto) => {
      const mappedChapterId = createKavitaChapterId(record.server.id, chapter.id)
      const chapterInfo = chapter.id === selectedChapter.id ? info : undefined
      const pages = this.buildChapterPages(record, chapter, comicId, mappedChapterId, chapterInfo)
      chapters.push(mapKavitaChapterToChapter(record.server.id, chapter, comicId, pages, chapterInfo))
    })
    const selectedMappedChapter = chapters.find((chapter: Chapter): boolean => chapter.id === createKavitaChapterId(record.server.id, selectedChapter.id))
    if (selectedMappedChapter === undefined || selectedMappedChapter.pageCount <= 0) {
      return undefined
    }
    const comic = mapKavitaSeriesToComic(record.server.id, series, selectedMappedChapter, info)
    comic.chapters = chapters.sort((left: Chapter, right: Chapter): number => left.index - right.index)
    comic.chapterCount = comic.chapters.length
    comic.pageCount = comic.chapters.reduce((total: number, chapter: Chapter): number => total + chapter.pageCount, 0)
    return comic
  }

  private isSelectedSeriesInLibrary(): boolean {
    const record = this.record
    const series = this.selectedSeries
    if (record === undefined || series === undefined || this.favoriteRevision < 0) {
      return false
    }
    return this.libraryStore.findByRemote(record.server.id, `${series.id}`) !== undefined
  }

  private async addSelectedSeriesToLibrary(): Promise<void> {
    const record = this.record
    const series = this.selectedSeries
    if (record === undefined || series === undefined || this.addingSelectedSeries) {
      return
    }
    if (this.libraryStore.findByRemote(record.server.id, `${series.id}`) !== undefined) {
      this.showToast(s('common_already_in_library'))
      return
    }
    const pageEpoch = this.pageEpoch
    this.addingSelectedSeries = true
    try {
      console.info(`[Favorite] step=kavita_add_start server=${record.server.id} resource=${series.id}`)
      const chapters = this.knownChapters()
      const comic = this.createSeriesComic(record, series, chapters)
      if (comic === undefined) {
        this.showToast(s('common_no_images_to_add'))
        DiagnosticLogger.warn('kavita_browse_page', 'kavita_add_failed', '[Favorite] step=kavita_add_failed code=kavita_no_pages')
        return
      }
      if (this.libraryPersistenceService === undefined) {
        this.libraryStore.upsertComic(comic)
      } else {
        upsertComicAndPersistLibraryStore(this.libraryStore, this.libraryPersistenceService, comic)
      }
      if (pageEpoch === this.pageEpoch) this.favoriteRevision += 1
      this.onLibraryChanged()
      this.showToast(s('common_added_to_library'))
      console.info(`[Favorite] step=kavita_add_ok chapters=${comic.chapterCount} pages=${comic.pageCount}`)
    } catch (error) {
      this.status.fail('common_add_to_library_failed', () => this.addSelectedSeriesToLibrary(), error as Error)
    } finally {
      if (pageEpoch === this.pageEpoch) this.addingSelectedSeries = false
    }
  }

  private async openChapter(chapter: KavitaChapterDto): Promise<void> {
    const record = this.record
    const series = this.selectedSeries
    if (record === undefined || series === undefined || this.openingChapterId.length > 0) {
      return
    }
    const pageEpoch = this.pageEpoch
    const readerEpoch = ++this.readerEpoch
    this.openingChapterId = `${chapter.id}`
    try {
      const client = this.store().createKavitaClient(record)
      console.info(`[Kavita] step=load_chapter_info_start chapter=${chapter.id}`)
      const info = await client.getChapterInfo(chapter.id)
      if (pageEpoch !== this.pageEpoch || readerEpoch !== this.readerEpoch) return
      const comic = this.createReaderComic(record, series, chapter, info)
      if (comic === undefined) {
        this.status.fail('kavita_chapter_open_failed', () => this.openChapter(chapter), undefined, 'server_no_pages')
        DiagnosticLogger.warn('kavita_browse_page', 'open_chapter_failed', '[Kavita] step=open_chapter_failed code=kavita_no_pages')
        return
      }
      const saved = this.libraryStore.getComic(comic.id)
      // Reading owns only this catalog snapshot. Explicit favorite/update
      // actions own Library writes; preserve the saved user's other fields.
      const readerComic: Comic = saved === undefined ? comic : {
        id: saved.id,
        title: saved.title,
        subtitle: saved.subtitle,
        author: saved.author,
        categoryIds: saved.categoryIds?.slice(),
        sourceKind: saved.sourceKind,
        sourcePath: saved.sourcePath,
        sourceRuntimeId: saved.sourceRuntimeId,
        remoteServerId: saved.remoteServerId,
        remoteResourceId: saved.remoteResourceId,
        coverUri: saved.coverUri,
        localMetadata: saved.localMetadata,
        localImportOrigin: saved.localImportOrigin,
        sortTitle: saved.sortTitle,
        preferredDirection: saved.preferredDirection,
        chapters: comic.chapters,
        chapterCount: comic.chapterCount,
        pageCount: comic.pageCount,
        createdAt: saved.createdAt,
        updatedAt: saved.updatedAt,
        lastImportedAt: saved.lastImportedAt,
      }
      const chapterId = createKavitaChapterId(record.server.id, chapter.id)
      let history: RemoteReadHistoryEntry | undefined = undefined
      const libraryId = this.params.libraryId ?? series.libraryId
      if (libraryId !== undefined) {
        const context = this.getUIContext().getHostContext() as common.UIAbilityContext
        history = {
          kind: 'kavita', comicId: readerComic.id, chapterId, serverId: record.server.id,
          resourceId: `${series.id}`, title: readerComic.title, chapterTitle: this.chapterTitle(chapter), libraryId,
        }
        if (series.coverImage) {
          rememberPrivateHistoryCover(context, String(series.id), {
            sourceKind: ComicSourceKind.KAVITA_REMOTE, remoteServerId: record.server.id,
            identity: String(series.id), uri: series.coverImage,
          }, record.server.baseUrl)
        }
      }
      this.onOpenReader(readerComic, chapterId, history)
      console.info(`[Kavita] step=open_chapter_ok chapters=${comic.chapterCount} pages=${comic.pageCount}`)
    } catch (error) {
      if (pageEpoch !== this.pageEpoch || readerEpoch !== this.readerEpoch) return
      this.status.fail('kavita_chapter_open_failed', () => this.openChapter(chapter), error as Error)
    } finally {
      if (pageEpoch === this.pageEpoch && readerEpoch === this.readerEpoch) this.openingChapterId = ''
    }
  }

  private showToast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast(komaToastOptions({ message: message }))
    } catch (_err) {
    }
  }

  @Computed
  private get seriesItems(): PrivateLibraryItem[] {
    return this.series.map((item: KavitaSeriesDto, index: number): PrivateLibraryItem => {
      return { key: 'series:' + item.id, index, kind: 'work', title: this.seriesTitle(item),
        subtitle: this.seriesDetail(item), imageId: String(item.id),
        cover: item.coverImage || ('api/Image/series-cover?seriesId=' + item.id) }
    })
  }

  @Builder
  private Libraries() {
    if (this.libraries.length === 0) {
      PrivateLibraryState({ title: s('kavita_browse_empty_title'), message: s('kavita_browse_empty_message') })
    } else {
      SecondaryListScaffold() {
        ForEach(this.libraries, (library: KavitaLibraryDto) => {
          ListItem() {
            ConciseListRow({ title: library.name, leadingIcon: $r('sys.symbol.books_vertical_fill'), wrapTitle: true,
              action: () => { this.onNavigate({ libraryId: library.id, libraryName: library.name,
                expectedServerId: this.record?.server.id }) } })
          }
        }, (library: KavitaLibraryDto): string => String(library.id))
      }
    }
  }

  @Builder
  private VolumeHeader(volume: KavitaVolumeDto) {
    Row({ space: ThemeConstants.SPACE_MD }) {
      Stack() {
        SymbolGlyph($r('sys.symbol.book')).fontColor([ThemeConstants.TEXT_TERTIARY])
        CachedCoverImage({ sourceKind: ComicSourceKind.KAVITA_REMOTE, remoteServerId: this.record?.server.id,
          coverOwnerId: 'volume:' + volume.id, sourceImageId: 'volume:' + volume.id,
          uri: 'api/Image/volume-cover?volumeId=' + volume.id })
      }
      .width(ThemeConstants.LIST_COVER_WIDTH)
      .height(ThemeConstants.LIST_COVER_HEIGHT)
      .borderRadius(ThemeConstants.RADIUS_COVER)
      .backgroundColor(ThemeConstants.COVER_PLACEHOLDER)
      .clip(true)
      Column({ space: ThemeConstants.SPACE_XS }) {
        Text(this.volumeTitle(volume))
          .fontSize(ThemeConstants.FONT_SIZE_H3)
          .fontWeight(FontWeight.Medium)
          .fontColor(ThemeConstants.TEXT_PRIMARY)
        Text(this.volumeDetail(volume))
          .fontSize(ThemeConstants.FONT_SIZE_META)
          .fontColor(ThemeConstants.TEXT_SECONDARY)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding({ top: ThemeConstants.SPACE_MD, bottom: ThemeConstants.SPACE_SM })
  }

  @Builder
  private Chapters() {
    if (this.chapterRows.length === 0) {
      PrivateLibraryState({ title: s('kavita_volumes_empty_title'), message: s('kavita_volumes_empty_message') })
    } else {
      SecondaryListScaffold() {
        ListItem() {
          KomaActionButton({
            label: this.isSelectedSeriesInLibrary() ? s('common_in_library') : s('common_add_to_library'),
            kind: this.isSelectedSeriesInLibrary() ? 'primary' : 'secondary',
            fullWidth: true, isEnabled: !this.addingSelectedSeries && !this.openingChapterId,
            action: () => { void this.addSelectedSeriesToLibrary() },
          })
        }
        Repeat<KavitaChapterRow>(this.chapterRows)
          .each((row: RepeatItem<KavitaChapterRow>) => {
            ListItem() {
              if (row.item.chapter) {
                ConciseListRow({ title: this.chapterTitle(row.item.chapter), wrapTitle: true,
                  subtitle: this.chapterDetail(row.item.chapter),
                  trailingText: this.openingChapterId === String(row.item.chapter.id) ? s('common_loading') : '',
                  action: () => { if (row.item.chapter) void this.openChapter(row.item.chapter) } })
              } else {
                this.VolumeHeader(row.item.volume)
              }
            }
          })
          .key((row: KavitaChapterRow): string => row.key)
          .virtualScroll()
      }
    }
  }

  build() {
    if (this.loading || this.status.blocking()) {
      PrivateLibraryState({ failure: this.status.failure, loading: this.loading || this.status.retrying,
        onRetry: () => { void this.status.retry() } })
    } else if (this.selectedSeries) {
      this.Chapters()
    } else if (this.params.libraryId !== undefined) {
      PrivateLibraryCatalog({ display: this.params.display, serverId: this.record?.server.id,
        sourceKind: ComicSourceKind.KAVITA_REMOTE, items: this.seriesItems, hasMore: this.seriesHasMore,
        loadingMore: this.seriesLoadingMore, emptyTitle: s('kavita_series_empty_title'),
        emptyMessage: s('kavita_series_empty_message'), failure: this.status.failure,
        onRetry: () => { void this.status.retry() }, onMore: () => { void this.loadMoreSeries() },
        onOpen: (item: PrivateLibraryItem) => {
          const series = this.series[item.index]
          this.onNavigate({ series, seriesId: String(series.id), libraryId: this.params.libraryId,
            seriesTitle: item.title, expectedServerId: this.record?.server.id })
        },
      })
    } else {
      this.Libraries()
    }
  }
}
