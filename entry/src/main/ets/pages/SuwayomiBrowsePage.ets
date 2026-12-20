import type { SuwayomiMigrationOrigin, SuwayomiMigrationRequest } from '../model/SuwayomiMigrationService'
import { ReaderCardEntry } from '../state/ReaderEntrySurface'
import { LibraryCategoryManagementPage } from './LibraryCategoryManagementPage'
import { SuwayomiCategories } from '../model/SuwayomiCategories'
import { LibraryPage, LibraryTitleBarPresentation } from './LibraryPage'
import { SuwayomiShelf } from '../model/SuwayomiShelf'
import type { ReaderShelfScope } from '../model/ReaderNextBook'
import { createLibraryContinueReadingCard } from '../model/MockLibraryData'
import { RouterHelper } from '../common/RouterHelper'
import { SecondaryShelfChrome } from '../state/SecondaryShelfChrome'
import { SuwayomiManga, suwayomiId, validSuwayomiUrl } from '../remote/SuwayomiModels'
import { privateLibraryFailureMessage } from '../model/PrivateLibraryFeedback'
import { komaShowToast, komaToastOptions } from '../theme/KomaPopupOptions'
import { SuwayomiDownloads } from './SuwayomiDownloads'
import { SuwayomiUpdates } from './SuwayomiUpdates'
import { AppStrings } from '../i18n/AppStrings'
import { common } from '@kit.AbilityKit'
import { PrivateLibraryState, PrivateLibraryStatus } from '../components/PrivateLibraryState'
import { RemoteServerStore } from '../model/RemoteServerStore'
import { PrivateLibraryRequestError } from '../remote/PrivateLibraryRequest'
import { SuwayomiClient } from '../remote/SuwayomiClient'
import { SuwayomiRoute, SuwayomiVisibility } from '../state/SuwayomiNavigation'
import { SourceBrowsePage } from './SourceBrowsePage'
import { SourceManga } from '../model/SourceModels'
import { SuwayomiSourceFeed } from '../viewmodel/SuwayomiSourceFeed'
import { SuwayomiManagement } from './SuwayomiManagement'
import { SuwayomiSourceCatalog } from './SuwayomiSourceCatalog'

// A destination owns only the provider binding. HDS hosts the same title,
// switcher and actions as Koma's catalogues. The first frame is the library.
@ComponentV2
export struct SuwayomiBrowsePage {
  @Require @Param params: SuwayomiRoute
  @Param routeVisibility: SuwayomiVisibility = new SuwayomiVisibility()
  @Event onRepair: () => void = () => {}
  @Local private repairConnection: boolean = false
  @Event onRead: (comic: string, chapter: string, entry: ReaderCardEntry) => void = () => {}
  @Event onRandomReading: (server: string, comic: string, scope: ReaderShelfScope) => void = () => {}
  @Event onMigrationRequested: (request: SuwayomiMigrationRequest) => void = () => {}
  @Event onNavigate: (target: SuwayomiRoute) => void = () => {}
  @Local private client?: SuwayomiClient
  @Local private status: PrivateLibraryStatus = new PrivateLibraryStatus('Suwayomi')
  @Local private shelf?: SuwayomiShelf
  @Local private feed?: SuwayomiSourceFeed
  @Local private categoryProvider?: SuwayomiCategories
  private epoch: number = 0
  private request: number = 0

  aboutToAppear(): void {
    const client = RemoteServerStore.currentSuwayomiSession(this.params.expectedServerId)
    if (client) this.attach(client)
    else void this.connect()
  }

  aboutToDisappear(): void {
    this.request++
    this.epoch++
  }

  private attach(client: SuwayomiClient): void {
    this.client = client
    if (this.params.screen === 'source' && this.params.source) {
      this.feed = new SuwayomiSourceFeed(client, this.params.source, this.routeVisibility.browse)
    }
    if (this.params.screen === 'categories') this.categoryProvider = new SuwayomiCategories(client)
    if (!this.routeVisibility.shelf) return
    this.shelf = SuwayomiShelf.forSession(client, this.getUIContext().getHostContext() as common.UIAbilityContext)
    void this.refresh()
  }

  @Monitor('routeVisibility.visits')
  private revisited(): void {
    if (this.shelf && this.routeVisibility.visits > 1) void this.refresh(true)
  }

  private failed(error: Error, retry: () => Promise<void>): void {
    // Retrying a rejected login with the same credential loops. Timeouts,
    // permission errors and failed lookups keep the usual in-place Retry.
    const reason = error as PrivateLibraryRequestError
    this.repairConnection = !!this.routeVisibility.shelf &&
      (reason.kind === 'credentials' || (reason.kind === 'http' && reason.code === 401))
    this.status.fail('common_load_failed', retry, error)
  }

  private async refresh(force: boolean = false): Promise<void> {
    const shelf = this.shelf
    if (!shelf) return
    const request = ++this.request
    try {
      await shelf.refresh(force)
      if (request === this.request) {
        this.status.failure = undefined
        this.repairConnection = false
      }
    } catch (error) {
      if (request !== this.request) return
      // A rejected login needs the same configuration path with or
      // without a frame. Keep a usable shelf mounted during recovery.
      this.failed(error as Error, () => this.refresh(true))
      if (shelf.frame && this.routeVisibility.shown) {
        komaShowToast(this.getUIContext(), komaToastOptions({
          message: privateLibraryFailureMessage(error as Error, 'Suwayomi') }))
      }
    }
  }

  private async connect(): Promise<void> {
    const epoch = ++this.epoch
    try {
      const store = new RemoteServerStore(this.getUIContext().getHostContext() as common.UIAbilityContext)
      const record = await store.loadSuwayomi()
      if (epoch !== this.epoch) return
      if (!record || (this.params.expectedServerId && this.params.expectedServerId !== record.server.id)) {
        throw new PrivateLibraryRequestError('credentials')
      }
      if (!validSuwayomiUrl(record.server.baseUrl)) {
        this.repairConnection = !!this.routeVisibility.shelf
        this.status.fail('common_load_failed', () => this.connect(), undefined, 'suwayomi_invalid_url')
        return
      }
      this.attach(store.createSuwayomiClient(record))
    } catch (error) {
      if (epoch === this.epoch) this.failed(error as Error, () => this.connect())
    }
  }

  private openWork(key: string, resume: boolean = false, scope?: ReaderShelfScope): void {
    const shelf = this.shelf
    if (!shelf?.frame || !shelf.sourceIds.has(key)) return
    const serverId = shelf.client.serverId
    const card = shelf.frame.store.getComicSummary(key)
    this.onNavigate({ screen: 'manga', expectedServerId: serverId, mangaId: suwayomiId(key, serverId, 'manga'),
      title: card?.title, author: card?.author, shelfScope: scope,
      resumeChapterId: resume ? shelf.frame.sessions.getProgress(key)?.chapterId : undefined,
      onMangaChanged: (row: SuwayomiManga): void => {
        void shelf.acceptDetail(row).catch((): void => {
          // The visible route owns the retry and reports the refresh error.
          if (this.routeVisibility.shown && this.shelf === shelf) void this.refresh()
        })
      } })
  }

  private visit(screen: 'sources' | 'extensions' | 'downloads' | 'updates' | 'categories', title: string): void {
    this.onNavigate({ screen, expectedServerId: this.client?.serverId, title: AppStrings.get(title) })
  }

  @Builder
  private Shelf(shelf: SuwayomiShelf, chrome: SecondaryShelfChrome) {
    // A Builder argument captures the value passed when its branch mounts.
    // Read the traced snapshot here so a swap updates both stores, resume
    // cards and revision in the same existing LibraryPage instance.
    LibraryPage({
      host: shelf, libraryStore: shelf.frame!.store, readerSessionStore: shelf.frame!.sessions,
      onMigrationRequested: (ids: string[]): void => {
        if (!shelf.frame || this.shelf !== shelf || shelf.progress || !ids.length) return
        const origins: SuwayomiMigrationOrigin[] = []
        for (const key of ids) {
          const comic = shelf.frame.store.getComicSummary(key)
          const sourceId = shelf.sourceIds.get(key)
          if (!comic || !sourceId) {
            komaShowToast(this.getUIContext(), komaToastOptions({ message: AppStrings.get('migration_source_changed') }))
            return
          }
          origins.push({ comic, sourceId })
        }
        this.onMigrationRequested({ client: shelf.client, origins })
      },
      serverRepairAvailable: this.repairConnection, onRepairServer: (): void => { this.onRepair() },
      libraryRevision: shelf.revision, readerProgressRevision: shelf.revision, modernHeader: chrome.header,
      modernSurfaceId: chrome.transitionSurfaceId,
      libraryScroller: chrome.scroller, rootNavigation: chrome.navigation,
      continueReadingCard: shelf.frame!.cards[0] ?? createLibraryContinueReadingCard([]),
      modernContinueReadingCards: shelf.frame!.cards,
      onTitleBarChange: (titleBar: LibraryTitleBarPresentation): void => { chrome.titleBar = titleBar },
      onOpenMangaDetail: (key: string, scope: ReaderShelfScope): void => { this.openWork(key, false, scope) },
      onRandomReading: (key: string, scope: ReaderShelfScope): void => {
        if (this.shelf === shelf && shelf.sourceIds.has(key)) this.onRandomReading(shelf.client.serverId, key, scope)
      },
      onContinueReading: (key: string): void => { this.openWork(key, true) },
      onRefresh: (): Promise<void> => this.refresh(true),
      onSearchRequested: (): void => { RouterHelper.openSearch({ serverShelf: shelf, sourceFilter: 'local' }) },
      onOpenSourcesRequested: (): void => { this.visit('sources', 'suwayomi_sources_tab') },
      onOpenExtensionsRequested: (): void => { this.visit('extensions', 'suwayomi_extensions') },
      onOpenCategoriesRequested: (): void => { this.visit('categories', 'suwayomi_categories') },
      onOpenDownloadsRequested: (): void => { this.visit('downloads', 'suwayomi_downloads') },
      onOpenUpdatesRequested: (): void => { this.visit('updates', 'suwayomi_updates') },
      onRemoveComicRequested: async (key: string): Promise<boolean> => (await shelf.remove([key])) === 1,
      onRemoveComicsRequested: (keys: string[]): Promise<number> => shelf.remove(keys),
    })
  }

  build() {
    if (!this.client || (this.routeVisibility.shelf && !this.shelf?.frame)) {
      PrivateLibraryState({ icon: $r('sys.symbol.books_vertical_fill'),
        failure: this.repairConnection ? undefined : this.status.failure,
        title: AppStrings.get('common_load_failed'), message: this.status.failure?.message ?? '',
        emptyActionLabel: this.repairConnection ? AppStrings.get('tab_settings') : '',
        onEmptyAction: (): void => { this.onRepair() },
        loading: !this.status.failure, onRetry: (): void => { void this.status.retry() } })
    } else if (this.routeVisibility.shelf && this.shelf?.frame) {
      this.Shelf(this.shelf, this.routeVisibility.shelf)
    } else if (this.params.screen === 'extensions' || this.params.screen === 'sources') {
      SuwayomiSourceCatalog({ client: this.client, route: this.routeVisibility,
        extensions: this.params.screen === 'extensions', onNavigate: this.onNavigate })
    } else if (this.feed) {
      SourceBrowsePage({ chrome: this.routeVisibility.browse, viewModel: this.feed.presentation, feed: this.feed,
        onMangaTap: (manga: SourceManga): void => {
          this.onNavigate({ screen: 'manga', mangaId: Number(manga.id), title: manga.title,
            author: manga.author, source: this.feed?.source,
            expectedServerId: this.client?.serverId,
            onMangaChanged: (row: SuwayomiManga): void => { this.feed?.changed(row) } })
        },
      })
    } else if (this.categoryProvider) {
      LibraryCategoryManagementPage({ chrome: this.routeVisibility.categories, hosted: this.categoryProvider })
    } else if (this.params.screen === 'downloads') {
      SuwayomiDownloads({ client: this.client, routeVisibility: this.routeVisibility, onNavigate: this.onNavigate })
    } else if (this.params.screen === 'updates') {
      SuwayomiUpdates({ client: this.client, chrome: this.routeVisibility.updates, onRead: this.onRead, routeVisibility: this.routeVisibility, onNavigate: this.onNavigate })
    } else {
      SuwayomiManagement({ client: this.client, routeVisibility: this.routeVisibility })
    }
  }
}
