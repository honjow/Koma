import type { SourceSelectionFeed } from './MangaMigrationProvider'
import type { MangaGridCoverOptions } from '../components/MangaGridItem'
import { ComicSourceKind } from '../model/ComicModels'
import { AppStrings } from '../i18n/AppStrings'
import { SourceManga } from '../model/SourceModels'
import { sourceLibraryKey } from '../model/SourceLibraryProjection'
import { privateLibraryFailureMessage } from '../model/PrivateLibraryFeedback'
import { PrivateLibraryRequestError } from '../remote/PrivateLibraryRequest'
import { SuwayomiClient } from '../remote/SuwayomiClient'
import { SuwayomiFilter, SuwayomiFilterChange, SuwayomiListing, SuwayomiManga, SuwayomiSource, suwayomiCover } from '../remote/SuwayomiModels'
import { SourceBrowseRouteChromeState } from '../state/SourceRouteChromeState'
import { BrowseContentState, BrowseLoadIntent, BrowseViewModel, SourceListingDescriptor } from './BrowseViewModel'

export function serverSelectionCover(server: string, manga: SourceManga): MangaGridCoverOptions {
  return { nativeImage: false, imageId: manga.id, sourceKind: ComicSourceKind.SUWAYOMI_REMOTE, remoteServerId: server }
}

// Only the provider differs. SourceBrowsePage still owns the selector, grid,
// transitions, keyboard, pull-to-refresh, search delay and paging footer.
@ObservedV2
export class SuwayomiSourceFeed implements SourceSelectionFeed {
  readonly presentation: BrowseViewModel = new BrowseViewModel()
  readonly client: SuwayomiClient
  readonly source: SuwayomiSource
  readonly chrome: SourceBrowseRouteChromeState
  @Trace filters: SuwayomiFilterChange[] = []
  @Trace shelved: Set<string> = new Set()
  @Trace searching: boolean = false
  private listing: SourceListingDescriptor
  private browseKnown: boolean = false
  private searchKnown: boolean = false
  private epoch: number = 0
  firstVisible: number = 0
  private browseIndex: number = 0
  private browseY: number = 0
  private mounted: boolean = false
  animateResults: boolean = false
  private updates: Map<number, boolean> = new Map()
  private failedSearchPage: boolean = false
  // Extensions address fields by position, including headers and groups.
  // Remember which definitions the applied values came from. A new
  // request must never treat an old position as a new filter or option.
  private definitions?: SuwayomiFilter[]
  private revalidation?: Promise<void>

  openFilters(): SuwayomiFilter[] | undefined {
    return this.client.knownFilters(this.source.id)
  }

  validatingFilters(): Promise<void> | undefined {
    return this.revalidation
  }

  filterStillMatches(change: SuwayomiFilterChange, previous: SuwayomiFilter[] | undefined = this.definitions): boolean {
    const known = this.openFilters()
    if (!previous || previous === known) return true
    const old = previous[change.position]
    const next = known?.[change.position]
    if (!old || !next || old.name !== next.name || old.__typename !== next.__typename) return false
    const child = change.groupChange?.position
    if (child === undefined) return JSON.stringify(old) === JSON.stringify(next)
    return !!old.filters?.[child] && JSON.stringify(old.filters[child]) === JSON.stringify(next.filters?.[child])
  }

  async readFilters(): Promise<SuwayomiFilter[]> {
    return this.client.filters(this.source.id)
  }

  constructor(client: SuwayomiClient, source: SuwayomiSource, chrome: SourceBrowseRouteChromeState) {
    this.client = client
    this.source = source
    this.chrome = chrome
    this.listing = { id: 'POPULAR', kind: 'popular', name: 'Popular' }
    const listings: SourceListingDescriptor[] = [this.listing]
    if (source.supportsLatest) listings.push({ id: 'LATEST', kind: 'latest', name: 'Latest' })
    this.presentation.listings = listings
    this.presentation.selectedListingId = this.listing.id
    this.seed()
  }

  private seed(): void {
    const rows = this.client.preview(this.source.id, this.kind())
    this.browseKnown = rows !== undefined
    this.browseRows = rows?.mangas ?? []
    if (rows) this.publish(rows.mangas, rows.hasNextPage, 1)
    else {
      this.presentation.browseSections = []
      this.presentation.popularManga = []
      this.presentation.hasMoreBrowse = false
      this.presentation.browsePage = 1
      this.presentation.browseContentState = BrowseContentState.LOADING
    }
  }

  private selection: boolean = false

  hasFilters(): boolean { return this.filters.length > 0 }

  resetFilters(query: string): void { this.search(query, []) }

  attachSearch(query: string): void {
    this.selection = true
    this.mounted = true
    this.search(query)
    this.revalidateFilters()
  }

  cover(manga: SourceManga): MangaGridCoverOptions {
    return serverSelectionCover(this.client.serverId, manga)
  }

  attach(): void {
    this.mounted = true
    void this.load(false)
    this.revalidateFilters()
  }

  private revalidateFilters(): void {
    if (this.definitions === undefined && this.client.knownFilters(this.source.id) !== undefined) {
      // A failed revalidation leaves the previous controls (including a
      // confirmed empty result) available, just like a native source.
      this.revalidation = this.readFilters().then((): void => {}, (): void => {}).finally((): void => {
        this.revalidation = undefined
      })
    }
  }

  dispose(): void {
    this.mounted = false
    this.epoch++
  }

  private kind(): SuwayomiListing {
    return this.searching ? 'SEARCH' : this.listing.id === 'LATEST' ? 'LATEST' : 'POPULAR'
  }

  changeListing(listing: SourceListingDescriptor): void {
    if (listing.id === this.listing.id) return
    this.listing = listing
    this.filters = []
    this.chrome.filterCount = 0
    this.presentation.selectedListingId = listing.id
    this.seed()
    void this.load(false)
  }

  editing(): void {
    if (this.searching) {
      this.epoch++
      this.presentation.loadingSearch = false
      this.presentation.hasMoreSearch = false
    }
  }

  search(value: string, filters?: SuwayomiFilterChange[]): void {
    const query = value.trim()
    const previous = this.filters
    if (filters) {
      this.definitions = this.openFilters()
      this.filters = filters
    }
    this.chrome.filterCount = this.filters.length
    const model = this.presentation
    if (!query && !this.filters.length) {
      if (!this.searching) return
      this.epoch++
      this.searching = false
      model.setSearchScope('', false)
      model.searchResults = []
      model.loadingSearch = false
      model.hasMoreSearch = false
      model.searchErrorMessage = ''
      this.searchKnown = false
      this.chrome.listingOffsetRevision++
      if (!this.selection && !this.browseKnown) void this.load(false)
      return
    }
    // Grid estimates abs offsets from recently measured rows. The results
    // omit the full-width listing selector, so the same estimate does not
    // represent the same location after a search. Save a real visible cell.
    if (!this.searching) {
      this.browseIndex = Math.max(0, this.firstVisible)
      this.browseY = 0
      try {
        const cell = this.chrome.scroller.getItemRect(this.browseIndex)
        if (cell.height > 0) this.browseY = cell.y
      } catch (_error) {
        // Before the first layout there is no measured offset to restore.
      }
    }
    const replace = !this.searching || model.searchQuery !== query || previous !== this.filters
    this.searching = true
    model.setSearchScope(query, !query && this.filters.length > 0)
    model.loadingBrowse = false
    model.browseLoadIntent = BrowseLoadIntent.NONE
    if (replace) {
      model.searchResults = []
      model.searchPage = 1
      model.hasMoreSearch = false
      this.searchKnown = false
      this.chrome.listingOffsetRevision++
    }
    void this.load(false)
  }

  get restoredIndex(): number { return this.searching ? 0 : this.browseIndex }
  get restoredY(): number { return this.searching ? 0 : this.browseY }
  get emptySearchRefreshing(): boolean {
    return this.searchKnown && !this.presentation.searchResults.length && this.presentation.loadingSearch
  }

  changed(row: SuwayomiManga): void {
    if (!this.mounted) return
    this.updates.set(row.id, row.inLibrary)
    // Both result sets remain alive across searches. Paging either one
    // must not rebuild badges from pre-detail membership.
    for (const item of this.browseRows) if (item.id === row.id) item.inLibrary = row.inLibrary
    for (const item of this.searchRows) if (item.id === row.id) item.inLibrary = row.inLibrary
    const key = sourceLibraryKey(this.selection ? this.source.id : '', String(row.id))
    const next = new Set(this.shelved)
    if (row.inLibrary) next.add(key)
    else next.delete(key)
    this.shelved = next
  }

  private publish(rows: SuwayomiManga[], more: boolean, page: number): void {
    const model = this.presentation
    const marked = new Set(this.shelved)
    const works = rows.map((row: SuwayomiManga): SourceManga => {
      const id = String(row.id)
      const key = sourceLibraryKey(this.selection ? this.source.id : '', id)
      if (this.updates.get(row.id) ?? row.inLibrary) marked.add(key)
      else marked.delete(key)
      return { id, sourceId: this.selection ? this.source.id : '', title: row.title, author: row.author || row.artist, coverUrl: suwayomiCover(row.id) }
    })
    this.shelved = marked
    if (this.searching) {
      model.searchResults = works
      model.searchPage = page
      model.hasMoreSearch = more
      this.searchKnown = true
    } else {
      model.popularManga = works
      model.browsePage = page
      model.hasMoreBrowse = more
      model.browseSections = [{ listing: this.listing, manga: works, page, hasNextPage: more }]
      model.browseContentState = works.length ? BrowseContentState.CONTENT : BrowseContentState.EMPTY
      this.browseKnown = true
    }
  }

  private browseRows: SuwayomiManga[] = []
  private searchRows: SuwayomiManga[] = []

  retry(): void {
    void this.load(this.searching ? this.failedSearchPage : this.presentation.browseErrorIntent === BrowseLoadIntent.PAGINATION)
  }

  async load(more: boolean): Promise<void> {
    const vm = this.presentation
    const search = this.searching
    if (!this.mounted || more && (vm.loadingBrowse || vm.loadingSearch ||
      !(search ? vm.hasMoreSearch : vm.hasMoreBrowse))) return
    const ticket = ++this.epoch
    if (!more) this.updates.clear()
    const kind = this.kind()
    const loaded = search ? vm.searchPage : vm.browsePage
    const rows = more ? (search ? this.searchRows : this.browseRows).slice() : []
    const seen = new Set(rows.map((item): number => item.id))
    let page = more ? loaded + 1 : 1
    const intent = more ? BrowseLoadIntent.PAGINATION : this.browseKnown ? BrowseLoadIntent.REFRESH : BrowseLoadIntent.INITIAL
    if (search) this.failedSearchPage = false
    if (search) {
      vm.loadingSearch = true
      vm.searchErrorMessage = ''
    } else {
      vm.loadingBrowse = true
      vm.browseLoadIntent = intent
      vm.browseErrorIntent = BrowseLoadIntent.NONE
      vm.browseErrorMessage = ''
      if (!this.browseKnown) vm.browseContentState = BrowseContentState.LOADING
    }
    try {
      while (true) {
        if (search && this.filters.some((change): boolean => !this.filterStillMatches(change))) {
          this.failedSearchPage = more
          vm.searchErrorMessage = AppStrings.get('suwayomi_filters_changed')
          return
        }
        const result = await this.client.browse(this.source.id, kind, page, vm.searchQuery, search ? this.filters : [])
        if (ticket !== this.epoch) return
        const count = rows.length
        for (const row of result.mangas) {
          if (this.selection && row.sourceId !== this.source.id) throw new PrivateLibraryRequestError('response')
          if (seen.has(row.id)) continue
          seen.add(row.id)
          rows.push(row)
        }
        if (result.hasNextPage && count === rows.length) throw new PrivateLibraryRequestError('pagination')
        if (!result.hasNextPage || page >= loaded) {
          if (search) this.searchRows = rows
          else this.browseRows = rows
          this.animateResults = search ? !this.searchKnown : !this.browseKnown
          this.publish(rows, result.hasNextPage, page)
          return
        }
        page++
      }
    } catch (error) {
      if (ticket !== this.epoch) return
      if (search) this.failedSearchPage = more
      const message = privateLibraryFailureMessage(error as Error, 'Suwayomi')
      if (search) vm.searchErrorMessage = message
      else {
        vm.browseErrorMessage = message
        vm.browseErrorIntent = intent
        vm.browseContentState = BrowseContentState.ERROR
      }
    } finally {
      if (ticket === this.epoch) {
        vm.loadingBrowse = false
        vm.loadingSearch = false
        vm.browseLoadIntent = BrowseLoadIntent.NONE
      }
    }
  }
}
