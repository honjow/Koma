import { SearchRouteChromeState } from './SearchRouteChromeState'

export type SourceCatalogPageAction = 'filters' | 'addSubscription' | 'import' | 'select' | 'selectAll' | 'batchResult' | 'healthCheck'
export type SourceCatalogSection = 'sources' | 'available' | 'plugins'

@ObservedV2
export class SourceCatalogPageChrome {
  readonly scroller: Scroller = new Scroller()
  readonly availableScroller: Scroller = new Scroller()
  @Trace section: SourceCatalogSection = 'sources'
  @Trace availableVisited: boolean = false
  @Trace pluginsVisited: boolean = false
  @Trace requestId: number = 0
  @Trace inlineSections: boolean = false
  @Trace searchExpanded: boolean = false
  @Trace selecting: boolean = false
  @Trace selectedSourceIds: Set<string> = new Set<string>()
  @Trace allSourcesSelected: boolean = false
  // The page monitors nested query revisions to reveal search results from the top.
  @Trace search: SearchRouteChromeState = new SearchRouteChromeState(false)
  action: SourceCatalogPageAction = 'filters'
  selectSection(section: SourceCatalogSection): void {
    if (section === this.section) return
    this.exitSourceSelection()
    this.closeSearch()
    this.section = section
    if (section === 'available') this.availableVisited = true
    if (section === 'plugins') this.pluginsVisited = true
  }
  openSearch(): void { this.searchExpanded = true }
  closeSearch(): void { this.search.updateQuery(''); this.searchExpanded = false }
  exitSourceSelection(): void {
    if (!this.selecting) return
    this.selecting = false
    this.selectedSourceIds = new Set<string>()
    this.allSourcesSelected = false
  }
  request(action: SourceCatalogPageAction): void {
    this.action = action
    this.requestId += 1
  }
}
