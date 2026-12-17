import { RootNavigationState } from './RootNavigationState'
import { LibraryModernHeaderState } from '../components/LibraryModernHeader'
import type { LibraryTitleBarPresentation } from '../pages/LibraryPage'

// Each pushed shelf owns its scroll, selection and navigation state. Its data
// scope (private, remote) is decided by LibraryPage's caller.
@ObservedV2
export class SecondaryShelfChrome {
  private static nextId: number = 0
  readonly transitionSurfaceId: string = `secondary-shelf-${SecondaryShelfChrome.nextId++}`
  readonly scroller: ListScroller = new ListScroller()
  readonly navigation: RootNavigationState = new RootNavigationState()
  readonly header: LibraryModernHeaderState = new LibraryModernHeaderState()
  @Trace titleBar: LibraryTitleBarPresentation = {
    selectionMode: false, batchDownloadBusy: false, selectedCount: 0, menuItems: [], cancelSelection: () => {},
  }
}
