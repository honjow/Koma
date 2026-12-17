import { DownloadChapterRow, DownloadQueueHeader } from '../components/DownloadQueueHeader'
import { KomaMenuChip } from '../components/ui/KomaMenuChip'
import { SuwayomiClient, SuwayomiQueueAction, SuwayomiQueueChangeError } from '../remote/SuwayomiClient'
import { SuwayomiCompletedPage, SuwayomiDownload, SuwayomiQueue } from '../remote/SuwayomiModels'
import { PrivateLibraryState, PrivateLibraryStatus } from '../components/PrivateLibraryState'
import { PullRefreshListScaffold } from '../components/PullRefreshListScaffold'
import { GroupedListRowSurface, ListDivider, SectionHeader } from '../components/ui/GroupedListSection'
import { KomaIconButton } from '../components/ui/KomaIconButton'
import { KomaMenuAction, KomaMenuController, KomaMenuGroup } from '../components/ui/KomaMenuController'
import { AppStrings } from '../i18n/AppStrings'
import { SuwayomiRoute, SuwayomiVisibility } from '../state/SuwayomiNavigation'
import { komaAlertOptions, komaToastOptions } from '../theme/KomaPopupOptions'
import { ThemeConstants } from '../theme/ThemeConstants'

function s(key: string): string {
  return AppStrings.get(key)
}

@ComponentV2
export struct SuwayomiDownloads {
  @Require @Param routeVisibility: SuwayomiVisibility
  @Require @Param client: SuwayomiClient
  @Event onNavigate: (route: SuwayomiRoute) => void = () => {}
  @Local private status: PrivateLibraryStatus = new PrivateLibraryStatus('Suwayomi')
  @Local private loading: boolean = true
  @Local private busy: boolean = false
  @Local private downloads: SuwayomiQueue = { state: 'STOPPED', queue: [] }
  @Local private completed?: SuwayomiCompletedPage
  @Local private moreBusy: boolean = false
  @Local private completionStatus: PrivateLibraryStatus = new PrivateLibraryStatus('Suwayomi')
  @Local private filter: string = 'common_all'
  private readonly menu = new KomaMenuController()
  private epoch: number = 0
  private timer: number = -1
  private mounted: boolean = false

  aboutToAppear(): void {
    this.mounted = true
    this.completed = this.client.knownCompleted
    const known = this.client.knownQueue
    if (known && (known.queue.length || this.completed)) this.apply(known)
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

  @Monitor('routeVisibility.actionId')
  private requested(): void {
    if (!this.routeVisibility.shown || this.busy) return
    if (this.routeVisibility.action === 'clear') {
      const ids = new Set(this.downloads.queue.map((item): number => item.chapter.id))
      this.confirm(s('suwayomi_clear'), s('suwayomi_clear_confirm'),
        (): void => { this.queue('clearDownloader', undefined, false, ids) })
    } else if (this.routeVisibility.action === 'start') {
      this.queue(this.downloads.state === 'STARTED' ? 'stopDownloader' : 'startDownloader')
    }
  }

  private apply(queue: SuwayomiQueue): void {
    this.downloads = queue
    this.loading = false
    this.routeVisibility.hasQueue = queue.queue.length > 0
    this.routeVisibility.running = queue.state === 'STARTED'
  }

  private watch(): void {
    if (!this.routeVisibility.shown || !this.mounted || this.timer >= 0 || this.busy ||
      this.status.failure || !this.downloads.queue.length) return
    this.timer = setTimeout((): void => {
      this.timer = -1
      if (this.moreBusy) this.watch()
      else if (this.routeVisibility.shown && this.mounted && !this.busy) void this.load(true)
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

  private async load(poll: boolean = false, run?: () => Promise<SuwayomiQueue>): Promise<void> {
    if (this.busy || !this.mounted) return
    const ticket = ++this.epoch
    this.moreBusy = false
    if (!poll) {
      this.stop()
      this.busy = true
      this.routeVisibility.busy = true
    }
    try {
      const queue = run ? await run() : await this.client.queue()
      if (ticket !== this.epoch) return
      // A failed history read must not hide a working downloader or offer
      // to replay a queue write. Publish live work immediately. On the last
      // task keep its row until its completion or removal is confirmed.
      if (queue.queue.length) this.apply(queue)
      this.status.failure = undefined
      await this.readCompleted(ticket, poll || run ? 'poll' : 'refresh')
      if (ticket === this.epoch && !queue.queue.length) this.apply(queue)
    } catch (error) {
      if (ticket === this.epoch) {
        if (run && this.client.knownQueue) this.apply(this.client.knownQueue)
        // Retry always reads. A failed preflight has not sent a command.
        if (error instanceof SuwayomiQueueChangeError) {
          this.status.fail(error.message === 'queue_incomplete' ? 'suwayomi_queue_incomplete' : 'suwayomi_change_failed',
            () => this.load(), error.reason, 'suwayomi_queue_review')
        } else this.status.fail('common_load_failed', () => this.load(), error as Error)
      }
    } finally {
      if (ticket === this.epoch) {
        this.busy = false
        this.routeVisibility.busy = false
        this.watch()
      }
    }
  }

  private async readCompleted(ticket: number, mode: 'refresh' | 'poll' | 'more'): Promise<void> {
    try {
      const page = await this.client.completedDownloads(mode)
      if (ticket !== this.epoch) return
      this.completed = page
      if (!this.completionStatus.failure?.nextPage || mode !== 'poll') this.completionStatus.failure = undefined
    } catch (error) {
      if (ticket !== this.epoch || (mode === 'poll' && this.completionStatus.failure?.nextPage)) return
      this.completionStatus.fail('common_load_failed', () => mode === 'more' ? this.more() : this.load(),
        error as Error, '', mode === 'more')
    }
  }

  // Keep a failed completion page attached to its own cursor. A filter
  // showing only live tasks has no such page or retry action.
  @Computed private get showsCompleted(): boolean {
    return this.filter === 'common_all' || this.filter === 'downloads_filter_downloaded'
  }

  private async more(): Promise<void> {
    if (this.busy || this.moreBusy || !this.mounted || !this.completed?.before || !this.showsCompleted) return
    this.stop()
    const ticket = ++this.epoch
    this.moreBusy = true
    try {
      await this.readCompleted(ticket, 'more')
    } finally {
      if (ticket === this.epoch) {
        this.moreBusy = false
        this.watch()
      }
    }
  }

  private queue(action: SuwayomiQueueAction, chapter?: number, toBottom: boolean = false, confirmed?: Set<number>): void {
    void this.load(false, () => this.client.changeQueue(action, (): boolean =>
      this.mounted && this.routeVisibility.shown, chapter, toBottom, confirmed))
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
    if (this.busy || item.state === 'FINISHED') return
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
    if (item.state === 'DOWNLOADING') return ThemeConstants.SERVER_DOWNLOAD_ICON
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

  private stateOf(item: SuwayomiDownload): string {
    if (this.taskPaused(item)) return 'downloads_status_paused'
    if (item.state === 'ERROR') return 'downloads_filter_failed'
    if (item.state === 'FINISHED') return 'downloads_filter_downloaded'
    if (item.state === 'DOWNLOADING') return 'downloads_filter_downloading'
    return 'downloads_filter_queued'
  }

  @Computed
  private get finished(): SuwayomiDownload[] {
    const live = new Set(this.downloads.queue.map((row: SuwayomiDownload): number => row.chapter.id))
    return (this.completed?.rows ?? []).filter((row: SuwayomiDownload): boolean => !live.has(row.chapter.id))
  }

  @Computed
  private get tasks(): SuwayomiDownload[] {
    if (this.filter === 'common_all') return this.downloads.queue.concat(this.finished)
    if (this.filter === 'downloads_filter_downloaded') return this.finished
    return this.downloads.queue.filter((item: SuwayomiDownload): boolean => this.stateOf(item) === this.filter)
  }

  private firstInSection(index: number): boolean {
    return index === 0 || (this.filter === 'common_all' && index === this.downloads.queue.length)
  }

  private count(key: string): number {
    if (key === 'downloads_filter_downloaded') return this.finished.length
    return this.downloads.queue.filter((item: SuwayomiDownload): boolean => this.stateOf(item) === key).length
  }

  @Computed
  private get overview(): string[] {
    const active = this.count('downloads_filter_downloading')
    const paused = this.count('downloads_status_paused')
    const queued = this.count('downloads_filter_queued')
    const failed = this.count('downloads_filter_failed')
    if (!this.downloads.queue.length) return [s('suwayomi_no_tasks'), AppStrings.format('downloads_tasks_count', 0)]
    const title = active ? AppStrings.format('downloads_overview_downloading', active) :
      paused ? AppStrings.format('downloads_overview_paused', paused) :
        queued ? AppStrings.format('downloads_overview_queued', queued) :
          failed ? AppStrings.format('downloads_overview_attention', failed) : s('downloads_filter_downloaded')
    return [title, AppStrings.format('suwayomi_queue_summary', this.downloads.queue.length, queued + paused, failed)]
  }

  private showFilters(): void {
    const items: KomaMenuAction[] = []
    for (const key of ['common_all', 'downloads_filter_downloading', 'downloads_filter_queued', 'downloads_status_paused',
      'downloads_filter_downloaded', 'downloads_filter_failed']) {
      if (key === 'common_all' || this.filter === key || this.count(key)) {
        items.push({ label: s(key), selected: this.filter === key, action: (): void => { this.filter = key } })
      }
    }
    const groups: KomaMenuGroup[] = [{ id: 'filter', items }]
    this.menu.open(this.getUIContext(), 'suwayomi-task-filter', () => groups, () => this.toast('common_load_failed'))
  }

  @Builder
  private ServerChapterRow(row: RepeatItem<SuwayomiDownload>) {
    DownloadChapterRow({
      title: row.item.manga.title,
      subtitle: row.item.chapter.name + ' · ' + this.progressLabel(row.item),
      detailLines: 2,
      icon: this.taskIcon(row.item),
      color: this.taskColor(row.item),
      progress: row.item.state !== 'FINISHED' && (row.item.state === 'DOWNLOADING' ||
        row.item.progress > 0) ? row.item.progress * 100 : -1,
      open: (): void => { this.openWork(row.item.manga.id, row.item.manga.title) },
    }) {
      if (row.item.state !== 'FINISHED') {
        KomaIconButton({ icon: $r('sys.symbol.ellipsis_circle'), kind: 'ghost', controlSize: ThemeConstants.TOUCH_TARGET_SM,
          accessibilityLabel: s('common_more_actions'), iconSize: ThemeConstants.FONT_SIZE_H3,
          accentColor: ThemeConstants.TEXT_SECONDARY, isEnabled: !this.busy,
          action: (): void => { this.queueMenu(row.item) } })
          .id('suwayomi-task-' + row.item.chapter.id)
      }
    }
  }

  build() {
    PullRefreshListScaffold({ scroller: this.routeVisibility.catalog.scroller,
      onRefresh: (): Promise<void> => this.load(),
      onReachEnd: (): void => { if (!this.completionStatus.failure) void this.more() } }) {
      if (this.status.failure || this.loading) {
        ListItem() {
          PrivateLibraryState({ inline: true, loading: !this.status.failure, failure: this.status.failure,
            onRetry: (): void => { void this.status.retry() } })
        }
      }
      if (!this.loading && !this.status.failure && !this.completionStatus.failure && this.filter === 'common_all' &&
        !this.downloads.queue.length && !this.finished.length) {
        ListItem() {
          PrivateLibraryState({ inline: true, icon: ThemeConstants.SERVER_DOWNLOAD_ICON,
            title: s('suwayomi_no_tasks'), message: s('suwayomi_downloads_hint') })
        }
      } else if (this.downloads.queue.length || this.finished.length ||
        (!this.loading && !this.status.failure && this.filter !== 'common_all')) {
        ListItem() {
          DownloadQueueHeader({ summary: this.overview, icon: ThemeConstants.SERVER_DOWNLOAD_ICON }) {
            Row() {
              KomaMenuChip({ label: AppStrings.format('downloads_filter_chip', s(this.filter)),
                active: this.filter !== 'common_all' })
                .id('suwayomi-task-filter').onClick((): void => { this.showFilters() })
            }.width('100%')
          }
        }
        if (!this.tasks.length && (!this.showsCompleted || !this.completionStatus.failure)) {
          ListItem() {
            PrivateLibraryState({ inline: true, icon: $r('sys.symbol.funnel'), title: s('downloads_filtered_empty_title'),
              message: s('downloads_filtered_empty_message'), emptyActionLabel: s('common_reset'),
              onEmptyAction: (): void => { this.filter = 'common_all' } })
          }
        }
        ListItemGroup({ space: 0 }) {
          Repeat<SuwayomiDownload>(this.tasks)
            .each((row: RepeatItem<SuwayomiDownload>) => {
              ListItem() {
                Column({ space: ThemeConstants.SPACE_XS }) {
                  if (this.firstInSection(row.index)) {
                    SectionHeader({ title: s(row.item.state === 'FINISHED' ? 'downloads_local_section' : 'downloads_tasks_section') })
                      .margin({ top: row.index ? ThemeConstants.SPACE_MD : 0 })
                  }
                  GroupedListRowSurface({ first: this.firstInSection(row.index),
                    last: row.index === this.tasks.length - 1 || this.firstInSection(row.index + 1) }) {
                    if (!this.firstInSection(row.index)) {
                      ListDivider()
                    }
                    this.ServerChapterRow(row)
                  }
                }.width('100%')
              }
            })
            .key((row: SuwayomiDownload): string => String(row.chapter.id))
            .virtualScroll({ totalCount: this.tasks.length })
        }
      }
      if (this.showsCompleted && (this.moreBusy || this.completionStatus.failure)) {
        ListItem() {
          PrivateLibraryState({ inline: true, pageFooter: true, loading: this.moreBusy, failure: this.completionStatus.failure,
            onRetry: (): void => { if (this.showsCompleted && !this.busy && !this.moreBusy) void this.completionStatus.retry() } })
        }
      }
    }
  }
}
