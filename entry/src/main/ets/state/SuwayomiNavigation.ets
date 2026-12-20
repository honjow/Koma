import type { Comic } from '../model/ComicModels'
import type { ReaderShelfScope } from '../model/ReaderNextBook'
import { LibraryUpdatesChrome } from './LibraryUpdatesChrome'
import { LibraryCategoryManagementChrome } from '../model/HostedCategories'
import { SecondaryShelfChrome } from './SecondaryShelfChrome'
import { AppStrings } from '../i18n/AppStrings'
import { SourceBrowseRouteChromeState } from './SourceRouteChromeState'
import { SourceCatalogPageChrome, SourceCatalogTabs } from './SourceCatalogPageChrome'
import { PrivateLibraryRoute } from './PrivateLibraryDisplay'
import { SuwayomiManga, SuwayomiSource } from '../remote/SuwayomiModels'

export type SuwayomiScreen = 'home' | 'manga' | 'categories' | 'sources' | 'source' |
  'extensions' | 'stores' | 'downloads' | 'updates'

export type SuwayomiAction = 'create' | 'start' | 'clear' | 'filters' | 'selectCategory' | 'toggleUnread'

@ObservedV2
export class SuwayomiVisibility {
  readonly updates: LibraryUpdatesChrome = new LibraryUpdatesChrome()
  readonly categories: LibraryCategoryManagementChrome = new LibraryCategoryManagementChrome()
  readonly shelf?: SecondaryShelfChrome
  @Trace shown: boolean = false
  @Trace visits: number = 0
  @Trace catalog: SourceCatalogPageChrome = new SourceCatalogPageChrome()
  @Trace browse: SourceBrowseRouteChromeState = new SourceBrowseRouteChromeState()
  @Trace actionId: number = 0
  @Trace busy: boolean = false
  @Trace running: boolean = false
  @Trace hasQueue: boolean = false
  @Trace hasBatchResult: boolean = false
  @Trace updateStateKnown: boolean = false
  @Trace hasUpdateCategories: boolean = false
  @Trace selectionProgress: string = ''
  action: SuwayomiAction = 'filters'

  constructor(target?: SuwayomiRoute) {
    if (!target) return
    const screen = target.screen ?? 'home'
    if (screen === 'home') this.shelf = new SecondaryShelfChrome()
    if (screen === 'source') {
      this.browse = new SourceBrowseRouteChromeState(target.title ?? '',
        'suwayomi:' + target.expectedServerId + ':' + target.source?.id)
    }
    if (screen === 'extensions') {
      const tabs = new SourceCatalogTabs()
      tabs.title = target.title || AppStrings.get('suwayomi_extensions')
      tabs.labels = [AppStrings.get('source_pkg_tab_installed'), AppStrings.get('source_pkg_tab_available')]
      tabs.selected = target.available ? 1 : 0
      tabs.placeholder = AppStrings.get('suwayomi_search_extensions')
      this.catalog.tabs = tabs
    }
  }

  request(action: SuwayomiAction): void {
    if (!this.shown) return
    this.action = action
    this.actionId++
  }

  show(): void {
    if (this.shelf) this.shelf.navigation.visible = true
    this.updates.covered = false
    this.shown = true
    this.visits++
  }

  hide(): void {
    if (this.shelf) this.shelf.navigation.visible = false
    this.updates.covered = true
    this.shown = false
  }
}

export interface SuwayomiRoute extends PrivateLibraryRoute {
  screen?: SuwayomiScreen
  visibility?: SuwayomiVisibility
  title?: string
  author?: string
  initialCard?: () => Comic | undefined
  expectedServerId?: string
  available?: boolean
  mangaId?: number
  resumeChapterId?: string
  shelfScope?: ReaderShelfScope
  source?: SuwayomiSource
  onMangaChanged?: (manga: SuwayomiManga) => void
}
