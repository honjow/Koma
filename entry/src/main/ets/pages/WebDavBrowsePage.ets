import { komaToastOptions } from '../theme/KomaPopupOptions'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { common } from '@kit.AbilityKit'
import { RouterHelper } from '../common/RouterHelper'
import { PrivateLibraryRoute } from '../state/PrivateLibraryDisplay'
import { PrivateLibraryCatalog, PrivateLibraryItem } from '../components/PrivateLibraryCatalog'
import { PrivateLibraryState, PrivateLibraryStatus } from '../components/PrivateLibraryState'
import { formatRemoteImageCacheSize } from '../model/RemoteImageCacheStore'
import { KomaActionButton } from '../components/ui/KomaActionButton'
import { Comic, ComicSourceKind } from '../model/ComicModels'
import { webDavResourceHash } from '../model/WebDavNames'
import { privateFootprint } from '../model/PrivateLibraryWork'
import { webDavReading, webDavComic, webDavItemTitle } from '../model/WebDavReading'
import { LibraryStore } from '../model/LibraryStore'
import {
  LibraryStorePersistenceService,
  upsertComicAndPersistLibraryStore,
} from '../model/LibraryPersistence'
import { createSeededLibraryStore } from '../model/MockLibraryData'
import { validRemoteHistorySegments } from '../model/RemoteReaderSession'
import { RemoteServerStore, WebDavServerRecord } from '../model/RemoteServerStore'
import { DavResource } from '../remote/WebDavModels'
import { WebDavClient } from '../remote/WebDavClient'
import { ThemeConstants } from '../theme/ThemeConstants'
import { AppStrings } from '../i18n/AppStrings'
import { connectLanguageState, LanguageState } from '../state/LanguageState'

function s(name: string): string {
  return AppStrings.get(name)
}

export interface WebDavBrowseRouteParam extends PrivateLibraryRoute {
  expectedServerId?: string
  expectedRootUrl?: string
  expectedDirectoryKey?: string
  expectedImageChapter?: string
  pathSegments?: string[]
  resumeChapterId?: string
}

@ComponentV2
export struct WebDavBrowsePage {
  @Param params: WebDavBrowseRouteParam = {}
  @Local private languageState: LanguageState = connectLanguageState()
  @Local private pathSegments: string[] = []
  @Local private folders: DavResource[] = []
  @Local private images: DavResource[] = []
  @Local private loading: boolean = true
  @Local private status: PrivateLibraryStatus = new PrivateLibraryStatus('WebDAV')
  @Event onNavigate: (next: WebDavBrowseRouteParam) => void = () => {}
  @Local private favoriteRevision: number = 0
  private record?: WebDavServerRecord
  private pageEpoch: number = 0
  @Param libraryStore: LibraryStore = createSeededLibraryStore()
  @Param libraryPersistenceService?: LibraryStorePersistenceService = undefined
  @Event onLibraryChanged: () => void = () => {}

  private store(): RemoteServerStore {
    return new RemoteServerStore(this.getUIContext().getHostContext() as common.UIAbilityContext)
  }

  private client(): WebDavClient | undefined {
    if (this.record === undefined) {
      return undefined
    }
    return this.store().createWebDavClient(this.record)
  }

  aboutToAppear(): void {
    this.loadInitial()
  }

  aboutToDisappear(): void {
    this.pageEpoch += 1
    this.status.failure = undefined
  }

  private async loadInitial(): Promise<void> {
    const epoch = ++this.pageEpoch
    this.loading = true
    this.status.failure = undefined
    let stage = 'server_error_settings'
    try {
      const saved = await this.store().loadWebDav()
      if (epoch !== this.pageEpoch) return
      const path = this.params.pathSegments ?? []
      if (!saved || (this.params.expectedServerId && this.params.expectedServerId !== saved.server.id) ||
        !Array.isArray(path) || !validRemoteHistorySegments(path)) {
        this.status.fail(stage, () => this.loadInitial(), undefined,
          saved ? 'remote_history_server_mismatch' : 'webdav_config_required')
        return
      }
      const client = this.store().createWebDavClient(saved)
      // A server ID can survive a change of root directory. Verify the
      // recorded parent before sending even the directory request.
      const directoryKey = webDavResourceHash(client.buildUrl(path))
      if ((this.params.expectedRootUrl !== undefined && client.buildUrl() !== this.params.expectedRootUrl) ||
        (this.params.expectedDirectoryKey !== undefined && directoryKey !== this.params.expectedDirectoryKey)) {
        this.status.fail(stage, () => this.loadInitial(), undefined, 'remote_history_server_mismatch')
        return
      }
      this.record = saved
      stage = 'server_error_directory'
      const directory = await client.readDirectory(path)
      if (epoch !== this.pageEpoch) return
      this.pathSegments = path.slice()
      this.folders = directory.folders
      this.images = directory.images
      if (this.params.expectedDirectoryKey && this.images.length === 0) {
        this.status.fail(stage, () => this.loadInitial(), undefined, 'server_missing_work')
        return
      }
      // A history cover opens the parent directory. Confirm that this is
      // still the parent of the recorded image before publishing a visit.
      if (this.params.expectedImageChapter && !this.imageForChapter(client, saved.server.id, this.params.expectedImageChapter)) {
        this.status.fail(stage, () => this.loadInitial(), undefined, 'server_missing_work')
        return
      }
      if (this.images.length > 0 && !this.params.resumeChapterId) {
        const comicId = 'webdav:' + saved.server.id + ':comic:' + directoryKey
        this.params.display?.present(privateFootprint(comicId, this.currentTitle(), { pathSegments: path, directoryKey }))
      }
      if (this.params.resumeChapterId) {
        const chapterId = this.params.resumeChapterId
        const prefix = `webdav:${saved.server.id}:chapter:`
        if (prefix + webDavResourceHash(client.buildUrl(path)) === chapterId && this.images.length > 0) {
          this.openReader()
        } else {
          const image = this.imageForChapter(client, saved.server.id, chapterId)
          if (image) this.openReader(image)
          else this.status.fail('server_error_directory', () => this.loadInitial(), undefined, 'server_missing_work')
        }
      }
    } catch (error) {
      if (epoch === this.pageEpoch) this.status.fail(stage, () => this.loadInitial(), error as Error)
    } finally {
      if (epoch === this.pageEpoch) this.loading = false
    }
  }

  private imageForChapter(client: WebDavClient, serverId: string, chapterId: string): DavResource | undefined {
    return this.images.find((item: DavResource): boolean => {
      const segments = client.relativeSegments(item.href)
      return !!segments && 'webdav:' + serverId + ':chapter:image:' + webDavResourceHash(client.buildUrl(segments)) === chapterId
    })
  }

  private visit(item: PrivateLibraryItem): void {
    if (item.kind === 'image') {
      this.openReader(this.images[item.index])
      return
    }
    const next = this.client()?.relativeSegments(this.folders[item.index].href)
    if (!next || next.length !== this.pathSegments.length + 1) return
    this.onNavigate({ pathSegments: next, expectedServerId: this.record?.server.id, expectedRootUrl: this.client()?.buildUrl() })
  }

  private openReader(selectedImage?: DavResource): void {
    const client = this.client()
    const record = this.record
    if (client === undefined || record === undefined || this.images.length === 0) {
      return
    }
    const images = selectedImage === undefined ? this.images : [selectedImage]
    const title = selectedImage === undefined ? this.currentTitle() : webDavItemTitle(selectedImage)
    const singleImage = selectedImage !== undefined
    const comic = webDavComic(record.server.id, client, this.pathSegments, title, images, singleImage)
    const config = webDavReading(this.getUIContext().getHostContext() as common.UIAbilityContext,
      comic, client, this.pathSegments, singleImage)
    console.info(`[WebDAV] step=open_reader pages=${images.length}`)
    RouterHelper.pushReader(config)
  }

  private currentDirectoryUrl(): string {
    const client = this.client()
    return client === undefined ? '' : client.buildUrl(this.pathSegments)
  }

  private currentResourceId(): string {
    return this.currentDirectoryUrl()
  }

  private isCurrentDirectoryFavorited(): boolean {
    const record = this.record
    if (record === undefined || this.favoriteRevision < 0) {
      return false
    }
    return this.libraryStore.findByRemote(record.server.id, this.currentResourceId()) !== undefined
  }

  private createCurrentDirectoryComic(): Comic | undefined {
    const client = this.client()
    const record = this.record
    if (client === undefined || record === undefined || this.images.length === 0) {
      return undefined
    }
    return webDavComic(record.server.id, client, this.pathSegments, this.currentTitle(), this.images, false)
  }

  private addCurrentDirectoryToLibrary(): void {
    const record = this.record
    if (record === undefined) {
      return
    }
    const resourceId = this.currentResourceId()
    if (this.libraryStore.findByRemote(record.server.id, resourceId) !== undefined) {
      this.showToast(s('common_already_in_library'))
      return
    }
    const comic = this.createCurrentDirectoryComic()
    if (comic === undefined) {
      this.showToast(s('common_no_images_to_add'))
      return
    }
    try {
      console.info(`[Favorite] step=webdav_add_start server=${record.server.id} resourceHash=${webDavResourceHash(resourceId)}`)
      if (this.libraryPersistenceService === undefined) {
        this.libraryStore.upsertComic(comic)
      } else {
        upsertComicAndPersistLibraryStore(this.libraryStore, this.libraryPersistenceService, comic)
      }
      this.favoriteRevision += 1
      this.onLibraryChanged()
      this.showToast(s('common_added_to_library'))
      console.info(`[Favorite] step=webdav_add_ok pages=${comic.pageCount}`)
    } catch (error) {
      this.status.fail('common_add_to_library_failed', async () => { this.addCurrentDirectoryToLibrary() }, error as Error)
      this.showToast(s('common_add_to_library_failed'))
      DiagnosticLogger.error('web_dav_browse_page', 'webdav_add_failed', '[Favorite] step=webdav_add_failed code=webdav_add_failed')
    }
  }

  private showToast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast(komaToastOptions({ message: message }))
    } catch (_err) {
    }
  }

  private currentTitle(): string {
    if (this.pathSegments.length === 0) {
      return s('route_webdav_title')
    }
    return this.pathSegments[this.pathSegments.length - 1]
  }

  @Computed
  private get entries(): PrivateLibraryItem[] {
    const rows = this.folders.map((item: DavResource, index: number): PrivateLibraryItem => {
      return { key: 'folder:' + index, index, kind: 'folder', title: webDavItemTitle(item) }
    })
    this.images.forEach((item: DavResource, index: number) => {
      const imageId = item.libraryHash ?? webDavResourceHash(item.href)
      rows.push({ key: 'image:' + imageId + ':' + index, index, kind: 'image', title: webDavItemTitle(item),
        subtitle: item.contentLength === undefined ? '' : formatRemoteImageCacheSize(item.contentLength),
        cover: item.href, imageId })
    })
    return rows
  }

  @Builder
  private Actions() {
    if (this.images.length > 0) {
      Column({ space: ThemeConstants.SPACE_SM }) {
        KomaActionButton({
          label: s('webdav_action_read_pages').replace('%s', String(this.images.length)), kind: 'primary',
          fullWidth: true, action: () => { this.openReader() },
        })
        KomaActionButton({
          label: this.isCurrentDirectoryFavorited() ? s('common_in_library') : s('webdav_action_add_directory'),
          kind: this.isCurrentDirectoryFavorited() ? 'primary' : 'secondary',
          fullWidth: true, action: () => { this.addCurrentDirectoryToLibrary() },
        })
      }
      .width('100%')
    } else {
      Blank().height(0)
    }
  }

  build() {
    if (this.loading || this.status.blocking()) {
      PrivateLibraryState({ failure: this.status.failure, loading: this.loading || this.status.retrying,
        onRetry: () => { void this.status.retry() } })
    } else if (this.entries.length === 0) {
      PrivateLibraryState({ title: s('webdav_empty_directory') })
    } else {
      PrivateLibraryCatalog({ display: this.params.display, serverId: this.record?.server.id,
        sourceKind: ComicSourceKind.WEBDAV_REMOTE, items: this.entries,
        onOpen: (item: PrivateLibraryItem) => { this.visit(item) },
      }) {
        this.Actions()
      }
    }
  }
}
