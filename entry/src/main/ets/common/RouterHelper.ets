import type { TitleAliasInput } from '../readerTranslation/services/TitleAliasAiService'
import type { MangaMigrationProvider, MigrationCatalog, SourceSelectionFeed } from '../viewmodel/MangaMigrationProvider'
import type { ReaderShelfScope } from '../model/ReaderNextBook'
import type { ReaderSessionConfig } from '../model/ReaderSessionStore'
import type { SuwayomiShelf } from '../model/SuwayomiShelf'
import { connectMangaDetailTransition } from '../state/MangaDetailTransitionState'
import { SourceCatalogPageChrome } from '../state/SourceCatalogPageChrome'
import { RouteName } from './Constants'
import { SourceRuntimeRegistryInstalledSourceSummary } from '../sourceRuntime/SourceRuntimeRegistry'
import type { Comic } from '../model/ComicModels'
import { SourceManga } from '../model/SourceModels'
import { MangaDetailRouteChromeState } from '../state/MangaDetailRouteChromeState'
import { DEFAULT_SEARCH_MATCH_MODE, SearchMatchMode } from '../model/SearchMatchMode'
import { SourceBrowseRouteChromeState, SourceSearchRouteChromeState } from '../state/SourceRouteChromeState'
import { SearchRouteChromeState } from '../state/SearchRouteChromeState'
import { MangaMigrationRouteChromeState } from '../state/MangaMigrationRouteChromeState'
import { MigrationMatchOptions } from '../model/MangaMigrationPreferencesStore'
import { LibrarySearchSource } from '../model/LibrarySearchQuery'
import { DownloadsChrome } from '../state/DownloadsChrome'
import { LibraryUpdatesChrome } from '../state/LibraryUpdatesChrome'
import { CrossSearchSection, CrossSearchSourceFilter } from '../model/CrossSearchService'
import { appSourceCatalogFilters } from '../state/SourceCatalogFilterState'
import { connectIncognitoState } from '../state/IncognitoState'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import type { SuwayomiRoute } from '../state/SuwayomiNavigation'
import { UIContext } from '@kit.ArkUI'
import { AppStrings } from '../i18n/AppStrings'
import { komaAlertOptions } from '../theme/KomaPopupOptions'

export interface MangaDetailRouteParam {
  shelfScope?: ReaderShelfScope
  suwayomi?: SuwayomiRoute
  /** 本次卡片导航的运行时身份；不属于作品信息或持久化数据。 */
  transitionToken?: number
  returnSearchFocus?: MangaDetailSearchReturn
  mangaId: string
  sourceId?: string
  /** Persisted display name used only to explain a missing source on the detail route. */
  sourceName?: string
  initialManga?: SourceManga
  mihonImportId?: string
  chrome?: MangaDetailRouteChromeState
}

export interface MangaDetailSearchReturn {
  source: SourceBrowseRouteChromeState
  fieldId: string
}

export interface SourceWebSessionRouteParam {
  sourceId: string
  sessionId: string
  allowClearanceRetry?: boolean
  requiresDocumentReadiness?: boolean
  requestHandle?: string
}

export interface MangaWebRouteParam {
  url: string
  title: string
  allowPageLink?: (url: string) => boolean
  sourceId?: string
  sourceSession?: SourceWebSessionRouteParam
  onSessionCompleted?: () => void
}

export interface SourcePackageManagerRouteParam {
  settingsSourceId: string
  recoverySourceId?: string
  recoverySourceName?: string
  onSourceRecovered?: () => Promise<void>
  onSettingsSaved?: () => void
  chrome?: SourceCatalogPageChrome
}

export interface SearchRouteParam {
  coverTarget?: Comic
  applyCover?: (uri: string) => boolean
  privateShelf?: boolean
  serverShelf?: SuwayomiShelf
  query?: string
  sourceFilter?: CrossSearchSourceFilter
  initialMatchMode?: SearchMatchMode
  automaticallyOpenWebChallenge?: boolean
  librarySource?: LibrarySearchSource
  chrome?: SearchRouteChromeState
}

export interface SourceRouteParam {
  source: SourceRuntimeRegistryInstalledSourceSummary
}

export interface SourceBrowseRouteParam {
  source: SourceRuntimeRegistryInstalledSourceSummary
  chrome: SourceBrowseRouteChromeState
}

export interface SourceSearchRouteParam {
  source?: SourceRuntimeRegistryInstalledSourceSummary
  feed?: SourceSelectionFeed
  onPreview?: (manga: SourceManga) => void
  chrome: SourceSearchRouteChromeState
  onMangaSelected?: (manga: SourceManga) => void
}

export interface SourceRelatedRouteParam {
  manga: SourceManga[]
}

export interface MangaMigrationRouteParam {
  provider: MangaMigrationProvider
  comicIds: string[]
  fromDetail: boolean
  fromMihon?: boolean
  committing?: boolean
  selectedSources?: string[]
  matchOptions?: MigrationMatchOptions
  chrome?: MangaMigrationRouteChromeState
}

export interface MangaMigrationSearchRouteParam {
  aliasBook?: TitleAliasInput
  languageCode?: string
  onOpenTextAi: () => void
  catalog?: MigrationCatalog
  chrome: SearchRouteChromeState
  sourceIds: string[]
  fromMihon: boolean
  onChooseSources: () => void
  onShelfResults: (query: string) => CrossSearchSection | undefined
  onMangaSelected: (manga: SourceManga) => void
}

export class RouterHelper {
  private static appPathStack: NavPathStack | undefined = undefined
  private static pendingLaunchRoute: string | undefined = undefined
  /**
   * Reader sessions opened from a remote browse page are prepared by that
   * page before it asks the app to navigate.  Keep routing ownership in the
   * root host so those sessions receive the same lifecycle as library Reader
   * opens instead of bypassing Index state.
   */
  private static readerOpener: ((session?: ReaderSessionConfig) => void) | undefined = undefined

  static setAppPathStack(stack: NavPathStack): void {
    RouterHelper.appPathStack = stack
  }

  static setReaderOpener(opener: (session?: ReaderSessionConfig) => void): void {
    RouterHelper.readerOpener = opener
  }

  static getAppPathStack(): NavPathStack | undefined {
    return RouterHelper.appPathStack
  }

  static openLaunchRoute(routeName: string): void {
    if (routeName === RouteName.READER) {
      RouterHelper.pushReader()
      return
    }
    const stack = RouterHelper.appPathStack
    if (stack === undefined) {
      RouterHelper.pendingLaunchRoute = routeName
      return
    }
    let param: Object | undefined = undefined
    if (routeName === RouteName.SOURCE_PACKAGE_MANAGER) {
      param = { settingsSourceId: '', chrome: new SourceCatalogPageChrome() } as SourcePackageManagerRouteParam
    } else if (routeName === RouteName.SOURCE_SUBSCRIPTIONS) {
      param = new SourceCatalogPageChrome()
    } else if (routeName === RouteName.DOWNLOADS) {
      param = new DownloadsChrome()
    } else if (routeName === RouteName.LIBRARY_UPDATES) {
      const names = stack.getAllPathName()
      if (names[names.length - 1] === RouteName.LIBRARY_UPDATES) return
      param = new LibraryUpdatesChrome()
    }
    stack.pushPath({ name: routeName, param })
  }

  static consumePendingLaunchRoute(): void {
    const routeName = RouterHelper.pendingLaunchRoute
    if (routeName === undefined) {
      return
    }
    RouterHelper.pendingLaunchRoute = undefined
    RouterHelper.openLaunchRoute(routeName)
  }

  static pushReader(session?: ReaderSessionConfig): void {
    const opener = RouterHelper.readerOpener
    if (opener !== undefined) {
      opener(session)
      return
    }
    const stack = RouterHelper.appPathStack
    if (stack === undefined) {
      RouterHelper.pendingLaunchRoute = RouteName.READER
      return
    }
    stack.pushPath({ name: RouteName.READER })
  }

  static pushImport(): void {
    const stack = RouterHelper.appPathStack
    if (stack === undefined) {
      return
    }
    stack.pushPath({ name: RouteName.IMPORT })
  }

  static pushLibraryUpdates(): void {
    RouterHelper.openLaunchRoute(RouteName.LIBRARY_UPDATES)
  }

  static pushDownloads(): void {
    RouterHelper.openLaunchRoute(RouteName.DOWNLOADS)
  }

  static pushSourcePackageManager(): void {
    RouterHelper.openLaunchRoute(RouteName.SOURCE_PACKAGE_MANAGER)
  }

  static pushSourceSettings(sourceId: string, onSettingsSaved?: () => void): void {
    const param: SourcePackageManagerRouteParam = { settingsSourceId: sourceId, onSettingsSaved }
    RouterHelper.appPathStack?.pushPath({ name: RouteName.SOURCE_PACKAGE_MANAGER, param })
  }

  static pushTrackerSettings(): void {
    RouterHelper.openLaunchRoute(RouteName.TRACKER_SETTINGS)
  }

  static pushMangaWeb(param: MangaWebRouteParam): void {
    RouterHelper.appPathStack?.pushPath({ name: RouteName.MANGA_WEB, param })
  }

  static pushMangaDetail(param: MangaDetailRouteParam, newInstance: boolean = false): void {
    const stack = RouterHelper.appPathStack
    if (stack === undefined) {
      return
    }
    RouterHelper.ensureMangaDetailRouteChrome(param)
    param.transitionToken = param.transitionToken ?? connectMangaDetailTransition().pendingToken()
    if (newInstance) {
      stack.pushPath({ name: RouteName.MANGA_DETAIL, param: param }, { launchMode: LaunchMode.NEW_INSTANCE })
    } else {
      stack.pushPath({ name: RouteName.MANGA_DETAIL, param: param })
    }
  }

  static ensureMangaDetailRouteChrome(param: MangaDetailRouteParam): MangaDetailRouteChromeState {
    const existing = param.chrome
    if (existing !== undefined) {
      return existing
    }
    const chrome = new MangaDetailRouteChromeState()
    param.chrome = chrome
    return chrome
  }

  static pushSourceBrowse(param: SourceRouteParam): void {
    const stack = RouterHelper.appPathStack
    if (stack === undefined) {
      return
    }
    const routeParam: SourceBrowseRouteParam = {
      source: param.source,
      chrome: new SourceBrowseRouteChromeState(param.source.displayName, param.source.sourceId),
    }
    stack.pushPath({ name: RouteName.SOURCE_BROWSE, param: routeParam })
    RouterHelper.recordSourceUse(param.source)
  }

  static pushSourceSearch(param: SourceRouteParam, initialQuery: string = '',
    onMangaSelected?: (manga: SourceManga) => void, matchMode: SearchMatchMode = DEFAULT_SEARCH_MATCH_MODE): void {
    const stack = RouterHelper.appPathStack
    if (stack === undefined) {
      return
    }
    const routeParam: SourceSearchRouteParam = {
      source: param.source,
      chrome: new SourceSearchRouteChromeState(param.source.displayName, initialQuery, param.source.sourceId, matchMode),
      onMangaSelected,
    }
    stack.pushPath({ name: RouteName.SOURCE_SEARCH, param: routeParam })
    RouterHelper.recordSourceUse(param.source)
  }

  static pushSelectionSearch(id: string, title: string, query: string, feed: SourceSelectionFeed,
    onMangaSelected: (manga: SourceManga) => void, onPreview: (manga: SourceManga) => void): void {
    const param: SourceSearchRouteParam = { feed, onMangaSelected, onPreview,
      chrome: new SourceSearchRouteChromeState(title, query, id) }
    RouterHelper.appPathStack?.pushPath({ name: RouteName.SOURCE_SEARCH, param })
  }

  private static recordSourceUse(source: SourceRuntimeRegistryInstalledSourceSummary): void {
    // Only an explicit source route updates recency. Global queries can fan out
    // to many sources, and incognito must leave the existing order untouched.
    if (!source.enabled || connectIncognitoState().isEnabledForSource(source.sourceId)) return
    void appSourceCatalogFilters.recordSourceUse(source.sourceId).catch((): void => {
      DiagnosticLogger.warn('source_catalog', 'recent_source_save_failed', 'phase=preferences')
    })
  }

  static pushSourceRelated(manga: SourceManga[]): void {
    if (manga.length === 0) return
    const param: SourceRelatedRouteParam = { manga }
    RouterHelper.appPathStack?.pushPath({ name: RouteName.SOURCE_RELATED, param }, { launchMode: LaunchMode.NEW_INSTANCE })
  }

  static ensureSearchRouteChrome(param: SearchRouteParam): SearchRouteChromeState {
    const existing = param.chrome
    if (existing !== undefined) {
      return existing
    }
    const query = param.query?.trim() ?? ''
    const startsWithResults = query.length > 0 || param.librarySource !== undefined
    const chrome = new SearchRouteChromeState(!startsWithResults)
    if (startsWithResults) {
      chrome.updateQuery(query)
      chrome.submitQuery(query)
    }
    param.chrome = chrome
    return chrome
  }

  static ensureMigrationRouteChrome(param: MangaMigrationRouteParam): MangaMigrationRouteChromeState {
    if (param.chrome === undefined) param.chrome = new MangaMigrationRouteChromeState()
    return param.chrome
  }

  static openSearch(param: SearchRouteParam): void {
    const stack = RouterHelper.appPathStack
    if (stack === undefined) {
      return
    }
    RouterHelper.ensureSearchRouteChrome(param)
    stack.pushPath({ name: RouteName.SEARCH, param: param })
  }

  static openMissingSourceRecovery(sourceId: string, name: string, onSourceRecovered?: () => Promise<void>): void {
    const recovery: SourcePackageManagerRouteParam = {
      settingsSourceId: '', recoverySourceId: sourceId, recoverySourceName: name, onSourceRecovered, chrome: new SourceCatalogPageChrome(),
    }
    RouterHelper.appPathStack?.pushPath({ name: RouteName.SOURCE_PACKAGE_MANAGER, param: recovery })
  }

  static promptMissingSourceRecovery(context: UIContext, sourceId: string, name: string, hasSavedLocation: boolean,
    onSourceRecovered?: () => Promise<void>): void {
    context.showAlertDialog(komaAlertOptions({
      title: AppStrings.get('device_sync_missing_source').replace('%s', name),
      message: hasSavedLocation ? AppStrings.get('device_sync_saved_location') : '',
      primaryButton: { value: AppStrings.get('common_cancel'), action: (): void => {} },
      secondaryButton: { value: AppStrings.get('device_sync_find_source'), action: (): void => {
        RouterHelper.openMissingSourceRecovery(sourceId, name, onSourceRecovered)
      } },
    }))
  }

  static pop(): void {
    const stack = RouterHelper.appPathStack
    if (stack === undefined) {
      return
    }
    stack.pop(false)
  }
}
