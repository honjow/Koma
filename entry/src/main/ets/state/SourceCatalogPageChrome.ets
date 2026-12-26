import { SearchRouteChromeState } from './SearchRouteChromeState'

export type SourceCatalogPageAction = 'filters' | 'addSubscription' | 'import' | 'select' | 'selectAll' | 'batchResult' | 'healthCheck'
export type SourceCatalogSection = 'sources' | 'available' | 'plugins'

// A hosted catalogue supplies its own labels and counts, while retaining
// the manager's HDS layout, segment animation, focus and search handoff.
@ObservedV2
export class SourceCatalogTabs {
  @Trace labels: string[] = []
  @Trace selected: number = 0
  @Trace counts: number[] = []
  // A hosted page with icon-only HDS actions can specify its widest menu for both tabs.
  @Trace iconMenuSlots: number = -1
  @Trace placeholder: string = ''
  @Trace title: string = ''
}

@ObservedV2
export class SourceCatalogPageChrome {
  readonly scroller: Scroller = new Scroller()
  readonly availableScroller: Scroller = new Scroller()

  // Both managers need both scrollers bound while the keyboard moves and
  // the search field replaces the title segments, including the hidden pane.
  get managerScrollers(): Scroller[] { return [this.scroller, this.availableScroller] }
  get hideManagerTitle(): boolean { return this.searchExpanded && !this.selecting }

  @Trace tabs?: SourceCatalogTabs = undefined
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
  enterSourceSelection(id?: string): void {
    if (this.selecting) return
    this.selecting = true
    if (id !== undefined) this.selectedSourceIds = new Set([id])
  }

  keepVisibleSelection(ids: string[]): void {
    if (!this.selecting) return
    const kept = ids.filter((id: string): boolean => this.selectedSourceIds.has(id))
    if (kept.length !== this.selectedSourceIds.size) this.selectedSourceIds = new Set(kept)
    this.allSourcesSelected = kept.length > 0 && kept.length === ids.length
  }

  allSelected(ids: string[]): boolean {
    return ids.length > 0 && ids.every((id: string): boolean => this.selectedSourceIds.has(id))
  }

  toggleSelection(ids: string[]): void {
    if (!this.selecting || !ids.length) return
    const selected = new Set(this.selectedSourceIds)
    const clear = this.allSelected(ids)
    ids.forEach((id: string): void => {
      if (clear) selected.delete(id)
      else selected.add(id)
    })
    this.selectedSourceIds = selected
  }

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
