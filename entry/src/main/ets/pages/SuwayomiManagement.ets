import { SuwayomiSourceRow, suwayomiLanguage } from '../components/SuwayomiSourceRow'
import { PrivateLibraryState, PrivateLibraryStatus } from '../components/PrivateLibraryState'
import { SecondaryListScaffold } from '../components/SecondaryListScaffold'
import { ConciseListRow } from '../components/ui/ConciseListRow'
import { KomaSearchField } from '../components/KomaSearchField'
import { GroupedListRowSurface, GroupedListSection, ListDivider } from '../components/ui/GroupedListSection'
import { KomaIconButton } from '../components/ui/KomaIconButton'
import { KomaActionButton } from '../components/ui/KomaActionButton'
import { KomaFormTextField } from '../components/ui/KomaFormTextField'
import { KomaMenuAction, KomaMenuController, KomaMenuGroup } from '../components/ui/KomaMenuController'
import { KomaSegmentedControl } from '../components/ui/KomaSegmentedControl'
import { AppStrings } from '../i18n/AppStrings'
import { privateLibraryOrigin } from '../remote/PrivateLibraryRequest'
import { SuwayomiClient, SuwayomiQueueAction } from '../remote/SuwayomiClient'
import { SuwayomiCategory, SuwayomiDownload, SuwayomiExtension, SuwayomiExtensionAction, SuwayomiManga, SuwayomiMangaUpdate,
  SuwayomiQueue, SuwayomiUpdates } from '../remote/SuwayomiModels'
import { SuwayomiRoute, SuwayomiVisibility } from '../state/SuwayomiNavigation'
import { komaAlertOptions, komaToastOptions } from '../theme/KomaPopupOptions'
import { ThemeConstants } from '../theme/ThemeConstants'

function s(key: string): string {
  return AppStrings.get(key)
}

@ComponentV2
export struct SuwayomiManagement {
  @Require @Param params: SuwayomiRoute
  @Require @Param routeVisibility: SuwayomiVisibility
  @Require @Param client: SuwayomiClient
  @Event onNavigate: (route: SuwayomiRoute) => void = () => {}
  @Local private status: PrivateLibraryStatus = new PrivateLibraryStatus('Suwayomi')
  @Local private loading: boolean = true
  @Local private busy: boolean = false
  @Local private categories: SuwayomiCategory[] = []
  @Local private extensions: SuwayomiExtension[] = []
  @Local private available: boolean = false
  @Local private query: string = ''
  @Local private editing?: number
  @Local private name: string = ''
  @Local private downloads: SuwayomiQueue = { state: 'STOPPED', queue: [] }
  @Local private updates?: SuwayomiUpdates
  @Local private membership?: SuwayomiManga
  private readonly scroller: Scroller = new Scroller()
  private readonly menu = new KomaMenuController()
  private epoch: number = 0
  private timer: number = -1
  private mounted: boolean = false

  aboutToAppear(): void {
    this.mounted = true
    void this.load()
  }

  aboutToDisappear(): void {
    this.mounted = false
    this.epoch++
    this.stop()
  }

  @Monitor('routeVisibility.shown')
  private onShown(): void {
    if (!this.routeVisibility.shown) {
      this.stop()
    } else if (this.routeVisibility.visits > 1 && !this.busy && !this.loading) {
      void this.load()
    } else this.watch()
  }

  private stop(): void {
    this.menu.close()
    if (this.timer >= 0) clearTimeout(this.timer)
    this.timer = -1
  }

  private watch(): void {
    if (!this.routeVisibility.shown || !this.mounted || this.timer >= 0 || this.loading || this.busy || this.status.failure) return
    if (this.params.screen === 'downloads' ? !this.downloads.queue.length : !this.updates?.jobsInfo.isRunning) return
    this.timer = setTimeout((): void => {
      this.timer = -1
      if (this.routeVisibility.shown && this.mounted && !this.busy) void this.load(false, true)
    }, 2000)
  }

  private toast(key: string): void {
    try {
      this.getUIContext().getPromptAction().showToast(komaToastOptions({ message: s(key) }))
    } catch (_error) {}
  }

  private confirm(title: string, message: string, action: () => void, destructive: boolean = true): void {
    this.getUIContext().showAlertDialog(komaAlertOptions({ title, message, autoCancel: true,
      primaryButton: { value: s('common_cancel'), action: () => {} },
      secondaryButton: { value: s('common_confirm'), fontColor: destructive ? ThemeConstants.DANGER : ThemeConstants.BRAND_PRIMARY,
        action } }))
  }

  private async load(refresh: boolean = false, poll: boolean = false): Promise<void> {
    if (this.busy) return
    const ticket = ++this.epoch
    if (!poll) this.busy = true
    this.status.failure = undefined
    try {
      if (this.params.screen === 'extensions') {
        const extensions = await this.client.extensions(refresh)
        if (ticket === this.epoch) this.extensions = extensions
      } else if (this.params.screen === 'downloads') {
        const queue = await this.client.queue()
        if (ticket === this.epoch) this.downloads = queue
      } else {
        if (!poll) {
          const categories = await this.client.categories()
          if (ticket !== this.epoch) return
          this.categories = categories
        }
        if (this.params.screen === 'membership' && this.params.mangaId) {
          const work = await this.client.manga(this.params.mangaId)
          if (ticket !== this.epoch) return
          this.membership = work
          this.params.onMangaChanged?.(work)
        }
        if (this.params.screen === 'updates') {
          const updates = await this.client.updates()
          if (ticket === this.epoch) this.updates = updates
        }
      }
    } catch (error) {
      if (ticket === this.epoch) this.status.fail('common_load_failed', () => this.load(refresh), error as Error)
    } finally {
      if (ticket === this.epoch) {
        this.loading = false
        this.busy = false
        this.watch()
      }
    }
  }

  private async mutate(run: () => Promise<void>): Promise<void> {
    if (this.busy || !this.mounted) return
    this.stop()
    const ticket = ++this.epoch
    this.busy = true
    try {
      await run()
      if (ticket !== this.epoch) return
      this.busy = false
      await this.load()
    } catch (error) {
      if (ticket !== this.epoch) return
      this.busy = false
      // Always re-read the authoritative state. Never repeat an install or
      // delete after a response was lost, even if the user taps Retry.
      this.status.fail('suwayomi_change_failed', () => this.load(), error as Error)
    }
  }

  @Computed
  private get selectedExtensions(): SuwayomiExtension[] {
    const term = this.query.trim().toLowerCase()
    return this.extensions.filter((item: SuwayomiExtension): boolean => item.isInstalled !== this.available &&
      (!term || (item.name + ' ' + item.lang + ' ' + suwayomiLanguage(item.lang) + ' ' + item.pkgName).toLowerCase().includes(term)))
      .sort((a: SuwayomiExtension, b: SuwayomiExtension): number =>
        Number(b.hasUpdate) - Number(a.hasUpdate) || a.name.localeCompare(b.name))
  }

  private showExtensionActions(item: SuwayomiExtension): void {
    if (this.busy) return
    if (!item.isInstalled || !item.hasUpdate) {
      this.changeExtension(item, this.extensionAction(item))
      return
    }
    this.menu.open(this.getUIContext(), 'suwayomi-ext-' + item.pkgName, (): KomaMenuGroup[] => [{
      id: 'extension', items: [
        { label: this.extensionLabel('update'), action: (): void => { this.changeExtension(item, 'update') } },
        { label: this.extensionLabel('uninstall'), action: (): void => { this.changeExtension(item, 'uninstall') } },
      ],
    }], (): void => { this.toast('suwayomi_change_failed') })
  }

  private extensionAction(item: SuwayomiExtension): SuwayomiExtensionAction {
    return !item.isInstalled ? 'install' : (item.hasUpdate ? 'update' : 'uninstall')
  }

  private extensionLabel(action: SuwayomiExtensionAction): string {
    return s(action === 'install' ? 'source_pkg_install' :
      (action === 'update' ? 'source_pkg_action_update' : 'suwayomi_uninstall'))
  }

  private changeExtension(item: SuwayomiExtension, action: SuwayomiExtensionAction): void {
    const title = this.extensionLabel(action) + ' · ' + item.name
    // A repository index may contain a private path or access token. Show
    // only its origin, falling back to the package ID if the store is gone.
    const origin = privateLibraryOrigin(item.storeIndexUrl ?? '')
      .replace(/^https:\/\/(.+):443$/, 'https://$1').replace(/^http:\/\/(.+):80$/, 'http://$1')
    // With hasUpdate=true the API still reports the installed version.
    // It does not supply the target version until the update succeeds.
    const version = (action === 'update' ? s('source_pkg_installed') + ' ' : '') + 'v' + item.versionName
    const message = (origin || item.pkgName) + (action === 'update' ? '\n' : ' · ') + version + '\n\n' +
      s(action === 'uninstall' ? 'suwayomi_uninstall_confirm' : 'suwayomi_install_confirm')
    this.confirm(title, message, (): void => {
      void this.mutate(async (): Promise<void> => {
        await this.client.changeExtension(item.pkgName, action)
        if (action === 'install') this.available = false
      })
    }, action === 'uninstall')
  }

  private editCategory(): void {
    const name = this.name.trim()
    if (!name) return
    void this.mutate(async (): Promise<void> => {
      await this.client.editCategory(name, this.editing)
      this.name = ''
      this.editing = undefined
    })
  }

  private removeCategory(item: SuwayomiCategory): void {
    this.confirm(s('common_delete') + ' · ' + item.name, s('suwayomi_delete_category'), (): void => {
      void this.mutate(async (): Promise<void> => {
        await this.client.deleteCategory(item.id)
        if (this.editing === item.id) {
          this.name = ''
          this.editing = undefined
        }
      })
    })
  }

  private queue(action: SuwayomiQueueAction, chapter?: number, toBottom: boolean = false): void {
    void this.mutate(async (): Promise<void> => {
      const current = await this.client.queue()
      const task = current.queue.find((item: SuwayomiDownload): boolean => item.chapter.id === chapter)
      if (!current.queue.length || (chapter !== undefined && !task)) return
      if (action === 'startDownloader' && current.state === 'STARTED') return
      if (action === 'stopDownloader' && current.state === 'STOPPED') return
      if (action === 'enqueueChapterDownload' && task?.state !== 'ERROR') return
      if (action === 'reorderChapterDownload') {
        const to = toBottom ? current.queue.length - 1 : 0
        if (task?.position !== to) await this.client.queue(action, chapter, to)
      } else await this.client.queue(action, chapter)
    })
  }

  private openWork(id: number, title: string): void {
    this.onNavigate({ screen: 'manga', title, mangaId: id, expectedServerId: this.client.serverId })
  }

  private queueGroups(item: SuwayomiDownload): KomaMenuGroup[] {
    const id = item.chapter.id
    const items: KomaMenuAction[] = []
    if (item.state === 'ERROR') {
      items.push({ label: s('common_retry'), action: (): void => { this.queue('enqueueChapterDownload', id) } })
    }
    if (item.position > 0) {
      items.push({ label: s('downloads_move_top'), action: (): void => { this.queue('reorderChapterDownload', id) } })
    }
    if (item.position < this.downloads.queue.length - 1) {
      items.push({ label: s('downloads_move_bottom'), action: (): void => { this.queue('reorderChapterDownload', id, true) } })
    }
    items.push({ label: s('downloads_cancel_task'), action: (): void => {
      this.confirm(s('downloads_cancel_task'), item.manga.title + ' · ' + item.chapter.name,
        (): void => { this.queue('dequeueChapterDownload', id) })
    } })
    return [{ id: 'queue', items }]
  }

  private queueMenu(item: SuwayomiDownload): void {
    if (this.busy) return
    this.menu.open(this.getUIContext(), 'suwayomi-task-' + item.chapter.id, () => this.queueGroups(item),
      () => { this.toast('suwayomi_change_failed') })
  }

  // Suwayomi keeps entries QUEUED when the whole downloader is stopped.
  // The server task order must remain visible even across different books.
  private taskPaused(item: SuwayomiDownload): boolean {
    return this.downloads.state === 'STOPPED' && (item.state === 'QUEUED' || item.state === 'DOWNLOADING')
  }

  private taskIcon(item: SuwayomiDownload): Resource {
    if (this.taskPaused(item)) return $r('sys.symbol.pause')
    if (item.state === 'ERROR') return $r('sys.symbol.exclamationmark_triangle')
    if (item.state === 'FINISHED') return $r('sys.symbol.checkmark_circle')
    if (item.state === 'DOWNLOADING') return $r('sys.symbol.arrow_down_to_line')
    return $r('sys.symbol.clock')
  }

  private taskColor(item: SuwayomiDownload): ResourceColor {
    if (this.taskPaused(item)) return ThemeConstants.STATUS_MUTED
    if (item.state === 'ERROR') return ThemeConstants.STATUS_DANGER
    if (item.state === 'FINISHED') return ThemeConstants.STATUS_SUCCESS
    if (item.state === 'DOWNLOADING') return ThemeConstants.BRAND_PRIMARY
    return ThemeConstants.STATUS_MUTED
  }

  private progressLabel(item: SuwayomiDownload): string {
    const progress = ' ' + Math.round(item.progress * 100) + '%'
    if (this.taskPaused(item)) return s('downloads_status_paused') + (item.progress > 0 ? progress : '')
    if (item.state === 'ERROR') return s('downloads_status_failed')
    if (item.state === 'FINISHED') return s('downloads_status_downloaded')
    if (item.state === 'DOWNLOADING') return s('downloads_status_downloading') + progress
    return s('downloads_status_queued')
  }

  private updateLabel(status: string): string {
    if (status === 'PENDING') return s('downloads_status_queued')
    if (status === 'RUNNING') return s('source_pkg_action_updating')
    if (status === 'SKIPPED') return s('library_unit_skipped')
    return s(status === 'FAILED' ? 'downloads_status_failed' : 'library_read_state_completed')
  }

  @Computed
  private get customCategories(): SuwayomiCategory[] {
    return this.categories.filter((item: SuwayomiCategory): boolean => !item.isDefaultCategory)
  }

  private included(id: number): boolean {
    return this.membership?.categories?.nodes.some((item: SuwayomiCategory): boolean => item.id === id) === true
  }

  private toggleCategory(id: number): void {
    const manga = this.membership
    if (!manga?.inLibrary) return
    const next = !this.included(id)
    void this.mutate(async (): Promise<void> => {
      const result = await this.client.setCategory(manga.id, id, next)
      this.membership = result
      this.params.onMangaChanged?.(result)
    })
  }

  @Builder
  private Refresh() {
    if (this.busy) {
      LoadingProgress().width(ThemeConstants.BUTTON_HEIGHT).height(ThemeConstants.BUTTON_HEIGHT)
        .color(ThemeConstants.BRAND_PRIMARY)
    } else {
      KomaIconButton({ icon: $r('sys.symbol.arrow_clockwise'), accessibilityLabel: s('tracker_action_refresh'),
        kind: 'secondary', controlSize: ThemeConstants.BUTTON_HEIGHT,
        action: (): void => { void this.load(true) } })
    }
  }

  @Builder
  private Extensions() {
    ListItem() {
      Column({ space: ThemeConstants.SPACE_MD }) {
        Row({ space: ThemeConstants.SPACE_SM }) {
          KomaSegmentedControl({ labels: [s('source_pkg_tab_installed'), s('source_pkg_tab_available')],
            selectedIndex: this.available ? 1 : 0, select: (index: number): void => { this.available = index === 1 } })
            .layoutWeight(1)
          this.Refresh()
        }.width('100%')
        KomaSearchField({ placeholder: s('source_search_placeholder'),
          value: this.query, change: (value: string): void => { this.query = value } })
      }.width('100%').padding({ bottom: ThemeConstants.SPACE_SM })
    }
    if (this.selectedExtensions.length === 0) {
      ListItem() {
        PrivateLibraryState({ inline: true,
          title: s(this.query.trim() ? 'suwayomi_no_matches' : (this.available ? 'suwayomi_no_available' : 'suwayomi_no_installed')),
          message: this.query.trim() || (this.available && this.extensions.length > 0) ? '' :
            s(this.available ? 'suwayomi_extensions_hint' : 'suwayomi_install_hint').replace('%s', s('source_pkg_tab_available')) })
      }
    }
    if (this.selectedExtensions.length > 0) {
      ListItemGroup({ space: 0 }) {
        Repeat<SuwayomiExtension>(this.selectedExtensions)
          .each((row: RepeatItem<SuwayomiExtension>) => {
            ListItem() {
              GroupedListRowSurface({ first: row.index === 0, last: row.index === this.selectedExtensions.length - 1 }) {
                SuwayomiSourceRow({ server: this.client.serverId, icon: row.item.iconUrl, title: row.item.name,
                  subtitle: 'v' + row.item.versionName + ' · ' + suwayomiLanguage(row.item.lang) +
                    (row.item.isObsolete ? ' · ' + s('suwayomi_obsolete') : ''),
                  adult: row.item.contentWarning === 'NSFW', busy: this.busy,
                  button: this.extensionLabel(this.extensionAction(row.item)),
                  action: (): void => { this.showExtensionActions(row.item) } })
                  .id('suwayomi-ext-' + row.item.pkgName)
              }
            }
          })
          .key((row: SuwayomiExtension): string => row.pkgName)
          .virtualScroll()
      }
      .divider({ strokeWidth: 0.5, color: ThemeConstants.DIVIDER,
        startMargin: ThemeConstants.LIST_SECTION_INSET + ThemeConstants.SPACE_LG, endMargin: ThemeConstants.LIST_SECTION_INSET })
    }
  }

  @Builder
  private Categories() {
    ListItem() {
      GroupedListSection({ title: s(this.editing === undefined ? 'library_category_create_section' :
        'library_category_action_rename'), inset: ThemeConstants.SPACE_LG }) {
        Column({ space: ThemeConstants.SPACE_MD }) {
          KomaFormTextField({ label: s('library_category_name_label'), value: this.name, isEnabled: !this.busy,
            change: (name: string): void => { this.name = name }, submit: (): void => { this.editCategory() } })
          Row({ space: ThemeConstants.SPACE_SM }) {
            if (this.editing !== undefined) {
              KomaActionButton({ label: s('common_cancel'), isEnabled: !this.busy, kind: 'secondary', fill: true,
                action: (): void => { this.editing = undefined; this.name = '' } })
            }
            KomaActionButton({ label: s(this.editing === undefined ? 'library_category_create_section' : 'common_save'),
              isEnabled: !!this.name.trim() && !this.busy, kind: 'primary', fill: true,
              action: (): void => { this.editCategory() } })
          }.width('100%')
        }.width('100%')
      }
    }
    if (this.customCategories.length > 0) {
      ListItem() {
        GroupedListSection({ title: s('suwayomi_membership') }) {
          ForEach(this.customCategories, (category: SuwayomiCategory, index: number) => {
            if (index > 0) ListDivider()
            ConciseListRow({ title: category.name, leadingIcon: $r('sys.symbol.folder'), wrapTitle: true,
              trailingText: s('library_category_action_rename'), showChevron: false, isEnabled: !this.busy,
              action: (): void => {
                this.editing = category.id
                this.name = category.name
                this.scroller.scrollEdge(Edge.Top)
              }, trailingIcon: $r('sys.symbol.trash'), trailingIconLabel: s('common_delete'),
              trailingIconAction: (): void => { this.removeCategory(category) } })
          }, (category: SuwayomiCategory): string => category.id + ':' + category.name)
        }
      }
    }
  }

  @Builder
  private Membership() {
    ListItem() {
      GroupedListSection({ title: this.membership?.title ?? '' }) {
        ForEach(this.customCategories, (category: SuwayomiCategory) => {
          ConciseListRow({ title: category.name, wrapTitle: true, selectionChecked: this.included(category.id),
            showChevron: false, isEnabled: !this.busy && this.membership?.inLibrary === true,
            action: (): void => { this.toggleCategory(category.id) } })
          ListDivider()
        }, (category: SuwayomiCategory): string => category.id + ':' + category.name)
        ConciseListRow({ title: s('suwayomi_categories'), leadingIcon: $r('sys.symbol.list_bullet'),
          action: (): void => { this.onNavigate({ screen: 'categories', title: s('suwayomi_categories'),
            expectedServerId: this.client.serverId }) } })
      }
    }
  }

  @Builder
  private DownloadChapterRow(row: RepeatItem<SuwayomiDownload>) {
    Row({ space: ThemeConstants.SPACE_SM }) {
      Row({ space: ThemeConstants.SPACE_MD }) {
        SymbolGlyph(this.taskIcon(row.item))
          .fontSize(ThemeConstants.FONT_SIZE_H3)
          .fontColor([this.taskColor(row.item)])
        Column({ space: ThemeConstants.SPACE_XS }) {
          Text(row.item.manga.title)
            .fontSize(ThemeConstants.FONT_SIZE_BODY)
            .fontWeight(FontWeight.Medium)
            .fontColor(ThemeConstants.TEXT_PRIMARY)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(row.item.chapter.name + ' · ' + this.progressLabel(row.item))
            .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
            .fontColor(this.taskColor(row.item))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (row.item.state === 'DOWNLOADING' || row.item.progress > 0) {
            Progress({ value: row.item.progress * 100, total: 100, type: ProgressType.Linear })
              .width('100%').height(3)
              .color(this.taskColor(row.item))
              .backgroundColor(ThemeConstants.SOFT_TINT)
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .layoutWeight(1)
      .alignItems(VerticalAlign.Center)
      .onClick((): void => { this.openWork(row.item.manga.id, row.item.manga.title) })
      KomaIconButton({ icon: $r('sys.symbol.ellipsis_circle'), kind: 'ghost', controlSize: ThemeConstants.TOUCH_TARGET_SM,
        accessibilityLabel: s('common_more_actions'), iconSize: ThemeConstants.FONT_SIZE_H3,
        accentColor: ThemeConstants.TEXT_SECONDARY, isEnabled: !this.busy,
        action: (): void => { this.queueMenu(row.item) } })
        .id('suwayomi-task-' + row.item.chapter.id)
    }
    .width('100%')
    .padding({ left: ThemeConstants.SPACE_LG, right: ThemeConstants.SPACE_LG,
      top: ThemeConstants.SPACE_MD, bottom: ThemeConstants.SPACE_MD })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  private Downloads() {
    ListItem() {
      Row({ space: ThemeConstants.SPACE_SM }) {
        if (this.downloads.queue.length > 0) {
          KomaActionButton({ label: s(this.downloads.state === 'STARTED' ? 'downloads_action_pause_queue' :
            'downloads_action_start_queue'), kind: 'secondary', isEnabled: !this.busy, fill: true,
            icon: this.downloads.state === 'STARTED' ? $r('sys.symbol.pause') : $r('sys.symbol.play'),
            action: (): void => { this.queue(this.downloads.state === 'STARTED' ? 'stopDownloader' : 'startDownloader') } })
          KomaIconButton({ icon: $r('sys.symbol.trash'), accessibilityLabel: s('suwayomi_clear'), kind: 'secondary',
            controlSize: ThemeConstants.BUTTON_HEIGHT, isEnabled: !this.busy, action: (): void => {
              this.confirm(s('suwayomi_clear'), s('suwayomi_clear_confirm'), (): void => { this.queue('clearDownloader') })
            } })
        }
        this.Refresh()
      }.width('100%').justifyContent(FlexAlign.End).padding({ bottom: ThemeConstants.SPACE_SM })
    }
    if (!this.downloads.queue.length) {
      ListItem() {
        PrivateLibraryState({ inline: true, title: s('suwayomi_no_tasks'), message: s('suwayomi_downloads_hint') })
      }
    }
    if (this.downloads.queue.length > 0) {
      ListItemGroup({ space: 0 }) {
        Repeat<SuwayomiDownload>(this.downloads.queue)
          .each((row: RepeatItem<SuwayomiDownload>) => {
            ListItem() {
              GroupedListRowSurface({ first: row.index === 0, last: row.index === this.downloads.queue.length - 1 }) {
                this.DownloadChapterRow(row)
              }
            }
          })
          .key((row: SuwayomiDownload): string => String(row.chapter.id))
          .virtualScroll()
      }
      .divider({ strokeWidth: 0.5, color: ThemeConstants.DIVIDER,
        startMargin: ThemeConstants.LIST_SECTION_INSET + ThemeConstants.SPACE_LG, endMargin: ThemeConstants.LIST_SECTION_INSET })
    }
  }

  @Builder
  private Updates() {
    ListItem() {
      GroupedListSection() {
        ConciseListRow({ title: s(this.updates!.jobsInfo.isRunning ? 'source_pkg_action_updating' : 'suwayomi_status'),
          subtitle: this.updates!.jobsInfo.finishedJobs + ' / ' + this.updates!.jobsInfo.totalJobs +
            ' · ' + s('library_unit_skipped') + ' ' + this.updates!.jobsInfo.skippedMangasCount,
          showChevron: false, trailingIcon: $r('sys.symbol.arrow_clockwise'), trailingIconLabel: s('tracker_action_refresh'),
          trailingIconAction: (): void => { void this.load(true) } })
        ListDivider()
        Row() {
          KomaActionButton({ label: s(this.updates!.jobsInfo.isRunning ? 'suwayomi_stop' : 'suwayomi_update_all'),
            fullWidth: true, isEnabled: !this.busy, kind: 'primary', action: (): void => {
              const stop = this.updates!.jobsInfo.isRunning
              void this.mutate(() => this.client.updateLibrary(stop))
            } })
        }.width('100%').padding(ThemeConstants.SPACE_MD)
      }
    }
    if (!this.updates!.jobsInfo.isRunning && this.categories.length > 0) {
      ListItem() {
        GroupedListSection({ title: s('suwayomi_membership') }) {
          ForEach(this.categories, (category: SuwayomiCategory, index: number) => {
            if (index > 0) ListDivider()
            ConciseListRow({ title: category.isDefaultCategory ? s('library_category_uncategorized') : category.name,
              leadingIcon: $r('sys.symbol.folder'), wrapTitle: true, showChevron: false,
              actionButtonText: s('source_pkg_action_update'), actionButtonEnabled: !this.busy,
              actionButtonAction: (): void => { void this.mutate(() => this.client.updateLibrary(false, category.id)) } })
          }, (category: SuwayomiCategory): string => category.id + ':' + category.name)
        }
      }
    }
    if (this.updates!.mangaUpdates.length > 0) {
      ListItemGroup({ space: 0 }) {
        Repeat<SuwayomiMangaUpdate>(this.updates!.mangaUpdates)
          .each((row: RepeatItem<SuwayomiMangaUpdate>) => {
            ListItem() {
              GroupedListRowSurface({ first: row.index === 0, last: row.index === this.updates!.mangaUpdates.length - 1 }) {
                ConciseListRow({ title: row.item.manga.title, wrapTitle: true, subtitle: this.updateLabel(row.item.status),
                  action: (): void => { this.openWork(row.item.manga.id, row.item.manga.title) } })
              }
            }
          })
          .key((row: SuwayomiMangaUpdate): string => String(row.manga.id))
          .virtualScroll()
      }
      .divider({ strokeWidth: 0.5, color: ThemeConstants.DIVIDER,
        startMargin: ThemeConstants.LIST_SECTION_INSET + ThemeConstants.SPACE_LG, endMargin: ThemeConstants.LIST_SECTION_INSET })
    }
  }

  build() {
    if (this.loading || this.status.blocking()) {
      PrivateLibraryState({ loading: this.loading || this.status.retrying, failure: this.status.failure,
        onRetry: (): void => { void this.status.retry() } })
    } else {
      SecondaryListScaffold({ scroller: this.scroller }) {
        if (this.params.screen === 'categories') {
          this.Categories()
        } else if (this.params.screen === 'membership') {
          this.Membership()
        } else if (this.params.screen === 'extensions') {
          this.Extensions()
        } else if (this.params.screen === 'downloads') {
          this.Downloads()
        } else if (this.updates) {
          this.Updates()
        }
      }
    }
  }
}
