import { PrivateLibraryCatalog, PrivateLibraryItem } from '../components/PrivateLibraryCatalog'
import { PrivateLibraryStatus } from '../components/PrivateLibraryState'
import { KomaActionButton } from '../components/ui/KomaActionButton'
import { KomaSearchField } from '../components/KomaSearchField'
import { KOMA_SEGMENT_ITEM_MIN_HEIGHT, KomaSegmentedControl } from '../components/ui/KomaSegmentedControl'
import { AppStrings } from '../i18n/AppStrings'
import { ComicSourceKind } from '../model/ComicModels'
import { PrivateLibraryRequestError } from '../remote/PrivateLibraryRequest'
import { SuwayomiClient } from '../remote/SuwayomiClient'
import { suwayomiCover, SuwayomiManga, SuwayomiFilterChange, SuwayomiListing } from '../remote/SuwayomiModels'
import { SuwayomiFilters } from './SuwayomiFilters'
import { sourceFilterSheetOptions } from '../components/SourceFilterSheetOptions'
import { komaSheetOptions } from '../theme/KomaPopupOptions'
import { SuwayomiRoute, SuwayomiVisibility } from '../state/SuwayomiNavigation'
import { ThemeConstants } from '../theme/ThemeConstants'

function s(key: string): string {
  return AppStrings.get(key)
}

@ComponentV2
export struct SuwayomiCatalog {
  @Require @Param params: SuwayomiRoute
  @Require @Param routeVisibility: SuwayomiVisibility
  @Require @Param client: SuwayomiClient
  @Event onNavigate: (route: SuwayomiRoute) => void = () => {}
  @Local private query: string = ''
  @Local private listing: SuwayomiListing = 'POPULAR'
  @Local private changes: SuwayomiFilterChange[] = []
  @Local private items: PrivateLibraryItem[] = []
  @Local private more: boolean = false
  @Local private loading: boolean = false
  @Local private status: PrivateLibraryStatus = new PrivateLibraryStatus('Suwayomi')
  private epoch: number = 0
  private page: number = 0
  private readonly pendingRemovals: Set<string> = new Set<string>()
  @Local private submitted: string = ''
  @Local private filtersShown: boolean = false

  aboutToAppear(): void {
    void this.load(true)
  }

  aboutToDisappear(): void {
    this.epoch++
  }

  private async load(reset: boolean): Promise<void> {
    if (!reset && (this.loading || !this.more)) return
    const ticket = ++this.epoch
    const page = reset ? 1 : this.page + 1
    this.status.failure = undefined
    this.loading = true
    if (reset) {
      this.page = 0
      this.items = []
      this.more = false
    }
    try {
      const source = this.params.source
      const result = source ? await this.client.browse(source.id, this.listing, page, this.submitted, this.changes) :
        await this.client.library(page, this.params.categoryId, this.submitted, this.items.length)
      if (this.epoch !== ticket) return
      const seen = new Set<string>(this.items.map((item: PrivateLibraryItem): string => item.key))
      const appended: PrivateLibraryItem[] = []
      for (const manga of result.mangas) {
        const key = String(manga.id)
        if (seen.has(key)) continue
        seen.add(key)
        appended.push(this.card(manga, this.items.length + appended.length))
      }
      if (!appended.length && result.hasNextPage) throw new PrivateLibraryRequestError('pagination')
      this.items = this.items.concat(appended)
      this.more = result.hasNextPage
      this.page = page
    } catch (error) {
      if (this.epoch === ticket) this.status.fail('common_load_failed', () => this.load(reset), error as Error, '', true)
    } finally {
      if (this.epoch === ticket) {
        this.loading = false
        this.applyMembership()
      }
    }
  }

  private card(manga: SuwayomiManga, index: number): PrivateLibraryItem {
    return { key: String(manga.id), index, title: manga.title, kind: 'work', author: manga.author || manga.artist,
      imageId: String(manga.id), cover: suwayomiCover(manga.id) }
  }

  private showListing(type: SuwayomiListing): void {
    this.getUIContext().getFocusController().clearFocus()
    this.listing = type
    this.submitted = type === 'SEARCH' ? this.query.trim() : ''
    if (type !== 'SEARCH') this.query = ''
    void this.load(true)
  }

  @Builder
  private FiltersSheet() {
    if (this.params.source) {
      SuwayomiFilters({
        client: this.client, sourceId: this.params.source.id, initial: this.changes,
        onClose: (): void => { this.filtersShown = false },
        onApply: (changes: SuwayomiFilterChange[]): void => {
          this.filtersShown = false
          this.changes = changes
          this.showListing('SEARCH')
        },
      })
    }
  }

  // The membership page may uncheck and recheck the same category before
  // returning. Keep the original card and position until the catalogue is
  // shown again. A late result received after returning is applied directly.
  private changed(manga: SuwayomiManga): void {
    if (this.params.source) return
    const category = this.params.categoryId
    const groups = manga.categories?.nodes
    if (manga.inLibrary && category !== undefined && !groups) return
    const belongs = manga.inLibrary && (category === undefined || (category === 0 ? !groups?.length :
      groups?.some((entry): boolean => entry.id === category)))
    const key = String(manga.id)
    if (belongs) this.pendingRemovals.delete(key)
    else this.pendingRemovals.add(key)
    this.applyMembership()
  }

  @Monitor('routeVisibility.shown')
  private applyMembership(): void {
    if (!this.routeVisibility.shown || this.loading || !this.pendingRemovals.size) return
    // The next page offset uses the remaining card count.
    const next = this.items.filter((item: PrivateLibraryItem): boolean => !this.pendingRemovals.has(item.key))
    this.pendingRemovals.clear()
    if (next.length === this.items.length) return
    next.forEach((item: PrivateLibraryItem, index: number): void => { item.index = index })
    this.items = next
    if (!next.length && this.more && !this.loading) void this.load(false)
  }

  @Builder
  private Search() {
    Column({ space: ThemeConstants.SPACE_MD }) {
      KomaSearchField({ placeholder: this.params.source?.name.trim() ?
        s('source_search_placeholder') + ' · ' + this.params.source.name.trim() : s('source_search_placeholder'),
        value: this.query,
        showSearchButton: true, searchButtonText: s('tab_search'),
        change: (term: string): void => {
          this.query = term
          if (!this.params.source && !term && this.submitted) this.showListing('POPULAR')
        },
        submit: (term: string): void => {
          this.query = term
          this.showListing('SEARCH')
        } })
      if (this.params.source) {
        Row({ space: ThemeConstants.SPACE_MD }) {
          KomaSegmentedControl({
            labels: this.params.source.supportsLatest ? [s('common_popular'), s('common_latest'), s('tab_search')] :
              [s('common_popular'), s('tab_search')],
            selectedIndex: this.listing === 'POPULAR' ? 0 : (this.listing === 'LATEST' ? 1 :
              (this.params.source.supportsLatest ? 2 : 1)),
            select: (index: number): void => {
              this.showListing(index === 0 ? 'POPULAR' : (index === 1 && this.params.source?.supportsLatest ? 'LATEST' : 'SEARCH'))
            } })
            .layoutWeight(1)
          // Match the native thumb, not the padded track. The button radius
          // follows its height and the whole original control remains tappable.
          KomaActionButton({ label: s('common_filter') + (this.changes.length ? ' · ' + this.changes.length : ''),
            controlHeight: KOMA_SEGMENT_ITEM_MIN_HEIGHT,
            hitRegion: { x: 0, y: -ThemeConstants.SPACE_XS, width: '100%', height: ThemeConstants.BUTTON_HEIGHT },
            kind: this.changes.length && this.listing === 'SEARCH' ? 'primary' : 'secondary', compact: true,
            action: (): void => {
              this.getUIContext().getFocusController().clearFocus()
              this.filtersShown = true
            } })
        }.width('100%')
        .bindSheet($$this.filtersShown, this.FiltersSheet,
          komaSheetOptions(sourceFilterSheetOptions((): void => { this.filtersShown = false })))
      }
    }.width('100%')
  }

  build() {
    PrivateLibraryCatalog({ display: this.params.display, serverId: this.client.serverId,
      sourceKind: ComicSourceKind.SUWAYOMI_REMOTE, items: this.items, hasMore: this.more, loadingMore: this.loading,
      failure: this.status.failure, emptyTitle: s('suwayomi_no_matches'),
      onRetry: (): void => { void this.status.retry() }, onMore: (): void => { void this.load(false) },
      onOpen: (item: PrivateLibraryItem): void => {
        this.onNavigate({ screen: 'manga', mangaId: Number(item.key), title: item.title,
          expectedServerId: this.client.serverId, onMangaChanged: (row: SuwayomiManga): void => { this.changed(row) } })
      },
    }) {
      this.Search()
    }
  }
}
