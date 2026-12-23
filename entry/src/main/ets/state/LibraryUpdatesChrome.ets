import { SelectionControls } from './LibraryMotion'

export type LibraryUpdatesAction = 'toggleAll' | 'download' | 'markRead'

@ObservedV2
export class LibraryUpdatesChrome {
  private static nextId: number = 0
  readonly transitionSurfaceId: string = `library-updates-${LibraryUpdatesChrome.nextId++}`
  readonly scroller: ListScroller = new ListScroller()
  covered: boolean = false
  @Trace unreadOnly: boolean = false
  @Trace selecting: boolean = false
  readonly selectionControls = new SelectionControls()
  @Trace selectedKeys: Set<string> = new Set<string>()
  @Trace allSelected: boolean = false
  @Trace busy: boolean = false
  @Trace requestRevision: number = 0
  action: LibraryUpdatesAction = 'toggleAll'

  enterSelection(key: string, ui: UIContext): void {
    this.selectedKeys = new Set([key])
    this.setSelectionMode(true, ui)
  }

  exitSelection(ui?: UIContext): void {
    this.setSelectionMode(false, ui)
    this.selectedKeys = new Set<string>()
  }

  private setSelectionMode(enabled: boolean, ui?: UIContext): void {
    if (this.selecting === enabled) return
    this.selecting = enabled
    this.selectionControls.show(enabled, this.selectedKeys, ui)
  }

  request(action: LibraryUpdatesAction): void {
    this.action = action
    this.requestRevision += 1
  }
}
