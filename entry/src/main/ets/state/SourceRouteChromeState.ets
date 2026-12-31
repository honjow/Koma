import { DEFAULT_SEARCH_MATCH_MODE, SearchMatchMode } from '../model/SearchMatchMode'
import { SourceBrowseLayout } from '../model/SourceBrowseLayoutPreferences'
import { ScrollSearch } from './ScrollInputFocus'

/**
 * Route-local command state shared by the root HDS title bar and one source page.
 *
 * Source Browse/Search live under the root HdsNavigation, so their pages cannot
 * configure the destination title bar directly. Keep each route's commands in
 * its NavPath param instead of creating a process-wide command bus.
 */
@ObservedV2
export class SourceBrowseRouteChromeState implements ScrollSearch {
  private static nextMenuId: number = 0
  readonly sourceName: string
  readonly sourceId: string
  readonly menuAnchorId: string = `source-browse-more-${SourceBrowseRouteChromeState.nextMenuId++}`
  readonly transitionSurfaceId: string = `${this.menuAnchorId}-destination`
  readonly scroller: Scroller = new Scroller()
  @Trace layout: SourceBrowseLayout = 'grid'
  // Only a completed menu save should animate. Restoring the route's saved
  // layout before its first render still assigns layout directly.
  onLayoutSelected?: (layout: SourceBrowseLayout) => void
  @Trace visible: boolean = false
  @Trace formRouteActive: boolean = false
  @Trace filterCount: number = 0
  @Trace listingOffsetRevision: number = 0
  @Trace clearListingRevision: number = 0

  clearListingSearch(): void {
    this.query = ''
    this.clearListingRevision++
  }
  @Trace filtersAvailable: boolean = false
  @Trace webSessionAvailable: boolean = false
  @Trace webLoginAvailable: boolean = false
  @Trace authenticationAvailable: boolean = false
  @Trace authenticationRequestSeq: number = 0
  @Trace settingsAvailable: boolean = false
  @Trace settingsRequestSeq: number = 0
  @Trace filterRequestSeq: number = 0
  @Trace refreshRequestSeq: number = 0
  private refreshPending: boolean = false

  markRefreshNeeded(): void {
    // A verification sheet may leave this destination visible throughout.
    if (this.visible) this.refreshRequestSeq += 1
    else this.refreshPending = true
  }

  hide(covered: boolean = false): void {
    // A system content cover (Password Vault) overlays the same destination.
    // Keep its mounted form until the destination itself is left.
    if (!covered) this.formRouteActive = false
    this.visible = false
  }

  resume(): void {
    this.formRouteActive = true
    this.visible = true
    if (!this.refreshPending) return
    this.refreshPending = false
    this.refreshRequestSeq += 1
  }

  @Trace query: string = ''
  @Trace queryChangeSeq: number = 0
  @Trace querySubmitSeq: number = 0
  @Trace focusedSearchFieldId: string = ''
  dragRevision: number = 0
  get searchFocused(): boolean { return this.focusedSearchFieldId.length > 0 }

  constructor(sourceName: string = '', sourceId: string = '') {
    this.sourceName = sourceName
    this.sourceId = sourceId
  }

  requestAuthentication(): void { this.authenticationRequestSeq += 1 }

  requestSettings(): void { this.settingsRequestSeq += 1 }

  requestFilters(): void {
    this.filterRequestSeq = this.filterRequestSeq + 1
  }

  updateQuery(value: string): void {
    this.query = value
    this.queryChangeSeq = this.queryChangeSeq + 1
  }

  submitQuery(value: string): void {
    this.query = value
    this.querySubmitSeq = this.querySubmitSeq + 1
  }

}

@ObservedV2
export class SourceSearchRouteChromeState implements ScrollSearch {
  readonly scroller: Scroller = new Scroller()
  readonly sourceName: string
  readonly sourceId: string
  readonly initialQuery: string
  readonly matchMode: SearchMatchMode
  @Trace visible: boolean = false
  @Trace formRouteActive: boolean = false
  @Trace focusedSearchFieldId: string = ''
  dragRevision: number = 0
  get searchFocused(): boolean { return this.focusedSearchFieldId.length > 0 }
  @Trace filtersAvailable: boolean = false
  @Trace webSessionAvailable: boolean = false
  @Trace webLoginAvailable: boolean = false
  @Trace authenticationAvailable: boolean = false
  @Trace authenticationRequestSeq: number = 0
  @Trace settingsAvailable: boolean = false
  @Trace settingsRequestSeq: number = 0
  @Trace filterRequestSeq: number = 0
  @Trace refreshRequestSeq: number = 0
  private refreshPending: boolean = false

  markRefreshNeeded(): void {
    if (this.visible) this.refreshRequestSeq += 1
    else this.refreshPending = true
  }

  hide(covered: boolean = false): void {
    if (!covered) this.formRouteActive = false
    this.visible = false
  }

  resume(): void {
    this.formRouteActive = true
    this.visible = true
    if (!this.refreshPending) return
    this.refreshPending = false
    this.refreshRequestSeq += 1
  }

  @Trace query: string = ''
  @Trace queryChangeSeq: number = 0
  @Trace querySubmitSeq: number = 0

  constructor(sourceName: string = '', initialQuery: string = '', sourceId: string = '',
    matchMode: SearchMatchMode = DEFAULT_SEARCH_MATCH_MODE) {
    this.sourceName = sourceName
    this.sourceId = sourceId
    this.initialQuery = initialQuery.trim()
    this.matchMode = matchMode
    this.query = this.initialQuery
  }

  requestAuthentication(): void { this.authenticationRequestSeq += 1 }

  requestSettings(): void { this.settingsRequestSeq += 1 }

  requestFilters(): void {
    this.filterRequestSeq = this.filterRequestSeq + 1
  }

  updateQuery(value: string): void {
    this.query = value
    this.queryChangeSeq = this.queryChangeSeq + 1
  }

  submitQuery(value: string): void {
    this.query = value
    this.querySubmitSeq = this.querySubmitSeq + 1
  }
}
