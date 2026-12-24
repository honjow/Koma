import { DownloadChapterRow, DownloadQueueHeader } from '../components/DownloadQueueHeader'
import { KomaMenuChip } from '../components/ui/KomaMenuChip'
import { SuwayomiClient, SuwayomiQueueAction, SuwayomiQueueChangeError } from '../remote/SuwayomiClient'
import { SuwayomiCompletedPage, SuwayomiDownload, SuwayomiQueue } from '../remote/SuwayomiModels'
import { PrivateLibraryState, PrivateLibraryStatus } from '../components/PrivateLibraryState'
import { PullRefreshListScaffold } from '../components/PullRefreshListScaffold'
import { GroupedListRowSurface, ListDivider, SectionHeader } from '../components/ui/GroupedListSection'
import { LIST_DISCLOSURE_MS, ListDisclosureContent, ListDisclosureMotion } from '../components/ui/ListDisclosureContent'
import { KomaIconButton } from '../components/ui/KomaIconButton'
import { KomaMenuAction, KomaMenuController, KomaMenuGroup } from '../components/ui/KomaMenuController'
import { AppStrings } from '../i18n/AppStrings'
import { SuwayomiRoute, SuwayomiVisibility } from '../state/SuwayomiNavigation'
import { komaAlertOptions, komaToastOptions } from '../theme/KomaPopupOptions'
import { ThemeConstants } from '../theme/ThemeConstants'

function s(key: string): string {
  return AppStrings.get(key)
}

// One card per work. A group keeps the server's own order inside itself: live
// tasks arrive sorted by global position, downloaded chapters by chapter ID.
interface SuwayomiWorkGroup {
  key: string
  mangaId: number
  title: string
  finished: boolean
  rows: SuwayomiDownload[]
  failed: number
  active?: SuwayomiDownload
  firstPosition: number
  lastPosition: number
}

enum SuwayomiRowKind {
  GROUP,
  CHAPTER,
}

interface SuwayomiListRow {
  key: string
  kind: SuwayomiRowKind
  finished: boolean
  first: boolean
  last: boolean
  sectionHeader?: string
  sectionTop: boolean
  topGap: boolean
  group?: SuwayomiWorkGroup
  row?: SuwayomiDownload
  disclosureRows?: SuwayomiListRow[]
}

// Only bounds how many rows a disclosure animation may mount before the
// viewport is filled; a chapter row never renders shorter than this.
const SERVER_DISCLOSURE_ROW_HEIGHT: number = ThemeConstants.FONT_SIZE_H3 + 2 * ThemeConstants.SPACE_MD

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
  @Local private expandedGroups: Set<string> = new Set<string>()
  @Local private collapsedGroups: Set<string> = new Set<string>()
  @Local private disclosure: ListDisclosureMotion = new ListDisclosureMotion(SERVER_DISCLOSURE_ROW_HEIGHT)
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
    this.disclosure.finish()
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

  private buildGroups(rows: SuwayomiDownload[], finished: boolean): SuwayomiWorkGroup[] {
    const groups: SuwayomiWorkGroup[] = []
    const byManga: Map<number, SuwayomiWorkGroup> = new Map<number, SuwayomiWorkGroup>()
    for (const row of rows) {
      let group = byManga.get(row.manga.id)
      if (group === undefined) {
        group = { key: (finished ? 'finished:' : 'tasks:') + row.manga.id, mangaId: row.manga.id,
          title: row.manga.title, finished, rows: [], failed: 0, active: undefined, firstPosition: -1,
          lastPosition: -1 }
        groups.push(group)
        byManga.set(row.manga.id, group)
      }
      group.rows.push(row)
      if (row.state === 'ERROR') group.failed++
      if (row.position >= 0) {
        if (group.firstPosition < 0 || row.position < group.firstPosition) group.firstPosition = row.position
        if (row.position > group.lastPosition) group.lastPosition = row.position
      }
      if (!finished && group.active === undefined && row.state === 'DOWNLOADING') group.active = row
    }
    return groups
  }

  @Computed
  private get liveGroups(): SuwayomiWorkGroup[] {
    return this.buildGroups(this.tasks.filter((row: SuwayomiDownload): boolean => row.state !== 'FINISHED'), false)
  }

  @Computed
  private get finishedGroups(): SuwayomiWorkGroup[] {
    return this.buildGroups(this.tasks.filter((row: SuwayomiDownload): boolean => row.state === 'FINISHED'), true)
  }

  // Group identity survives filters and pagination: a work that keeps loading
  // chapters grows the group that first showed it instead of starting a new one.
  @Computed
  private get groupsByKey(): Map<string, SuwayomiWorkGroup> {
    const result: Map<string, SuwayomiWorkGroup> = new Map<string, SuwayomiWorkGroup>()
    for (const group of this.liveGroups) result.set(group.key, group)
    for (const group of this.finishedGroups) result.set(group.key, group)
    return result
  }

  private isExpanded(group: SuwayomiWorkGroup): boolean {
    // Live tasks default to open so the server order stays readable; downloaded
    // chapters default to closed because that list keeps growing every page.
    return group.finished ? this.expandedGroups.has(group.key) : !this.collapsedGroups.has(group.key)
  }

  private toggleGroup(group: SuwayomiWorkGroup, headerBottom: number): void {
    const key = group.key
    // Let the native click return before the list relayouts.
    setTimeout((): void => {
      if (!this.mounted || !this.routeVisibility.shown) return
      const current = this.groupsByKey.get(key)
      if (current === undefined) return
      const wasExpanded = this.isExpanded(current)
      this.disclosure.run(this.getUIContext(), key, wasExpanded, current.rows.length, headerBottom, 1)
      if (current.finished) {
        const next = new Set<string>(this.expandedGroups)
        if (wasExpanded) next.delete(key)
        else next.add(key)
        this.expandedGroups = next
      } else {
        const next = new Set<string>(this.collapsedGroups)
        if (wasExpanded) next.add(key)
        else next.delete(key)
        this.collapsedGroups = next
      }
    }, 0)
  }

  private appendGroupRows(rows: SuwayomiListRow[], group: SuwayomiWorkGroup, sectionFirst: boolean): void {
    const expanded = this.isExpanded(group)
    const isDisclosing = this.disclosure.section === group.key
    const header: SuwayomiListRow = {
      key: group.key, kind: SuwayomiRowKind.GROUP, finished: group.finished, first: true,
      last: !expanded || isDisclosing,
      sectionHeader: sectionFirst ? (group.finished ? 'downloads_local_section' : 'downloads_tasks_section') : undefined,
      sectionTop: sectionFirst && rows.length > 0, topGap: !sectionFirst, group,
      disclosureRows: isDisclosing ? [] : undefined,
    }
    rows.push(header)
    const body = header.disclosureRows ?? rows
    const limit = this.disclosure.rowLimit(group.key, expanded, group.rows.length)
    for (let index = 0; index < limit; index++) {
      body.push({ key: group.key + ':' + group.rows[index].chapter.id, kind: SuwayomiRowKind.CHAPTER,
        finished: group.finished, first: false, last: index === group.rows.length - 1, sectionHeader: undefined,
        sectionTop: false, topGap: false, group: undefined, row: group.rows[index], disclosureRows: undefined })
    }
  }

  @Computed
  private get listRows(): SuwayomiListRow[] {
    const rows: SuwayomiListRow[] = []
    const live = this.liveGroups
    for (let index = 0; index < live.length; index++) this.appendGroupRows(rows, live[index], index === 0)
    const done = this.finishedGroups
    for (let index = 0; index < done.length; index++) this.appendGroupRows(rows, done[index], index === 0)
    return rows
  }

  private groupSubtitle(group: SuwayomiWorkGroup): string {
    const labels: string[] = [AppStrings.format('downloads_chapters_count', group.rows.length)]
    if (group.finished) return labels.join(' · ')
    if (group.firstPosition >= 0) {
      labels.push(AppStrings.format('suwayomi_queue_range', group.firstPosition + 1, group.lastPosition + 1))
    }
    if (group.failed > 0) labels.push(AppStrings.format('downloads_overview_attention', group.failed))
    // The headline stays the same while the body opens or closes, so the card
    // does not reflow twice during the animation. Status comes before the
    // chapter name: a source may name a chapter with the whole work title, and
    // the second line must not run out on the percentage instead of the name.
    const shown = group.active ?? group.rows[0]
    if (shown !== undefined) labels.push(this.progressLabel(shown))
    if (shown !== undefined) labels.push(shown.chapter.name)
    return labels.join(' · ')
  }

  private chapterSubtitle(item: SuwayomiDownload): string {
    const status = this.progressLabel(item)
    return item.position >= 0 ? '#' + (item.position + 1) + ' · ' + status : status
  }

  private groupIds(group: SuwayomiWorkGroup, failedOnly: boolean): number[] {
    return group.rows
      .filter((row: SuwayomiDownload): boolean => !failedOnly || row.state === 'ERROR')
      .map((row: SuwayomiDownload): number => row.chapter.id)
  }

  private groupActions(group: SuwayomiWorkGroup): KomaMenuGroup[] {
    const items: KomaMenuAction[] = [{ label: s('downloads_view_work'),
      action: (): void => { this.openWork(group.mangaId, group.title) } }]
    items.push({ label: s('downloads_retry_group'), action: (): void => {
      const current = this.groupsByKey.get(group.key)
      if (current === undefined) return
      const ids = this.groupIds(current, true)
      if (ids.length > 0) this.groupChange('retry', current, ids)
    } })
    items.push({ label: s('downloads_cancel_group'), action: (): void => {
      const current = this.groupsByKey.get(group.key)
      if (current === undefined) return
      const ids = this.groupIds(current, false)
      if (ids.length === 0) return
      this.confirm(s('downloads_cancel_group'), AppStrings.format('suwayomi_cancel_group_confirm', ids.length),
        (): void => { this.groupChange('cancel', current, ids) })
    } })
    return [{ id: 'group', items }]
  }

  private groupMenu(group: SuwayomiWorkGroup): void {
    if (this.busy || group.finished) return
    this.menu.open(this.getUIContext(), 'suwayomi-group-' + group.key, (): KomaMenuGroup[] => this.groupActions(group),
      (): void => { this.toast('suwayomi_change_failed') })
  }

  private groupChange(action: 'retry' | 'cancel', group: SuwayomiWorkGroup, ids: number[]): void {
    void this.load(false, (): Promise<SuwayomiQueue> => this.client.changeQueueGroup(action, group.mangaId, ids,
      (): boolean => this.mounted && this.routeVisibility.shown))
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

  @Monitor('filter')
  private onFilterChanged(): void {
    // A bounded disclosure body belongs to the projection it was opened on.
    this.disclosure.finish()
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
  private ServerChapterRow(row: RepeatItem<SuwayomiListRow>) {
    DownloadChapterRow({
      // The work title lives in the group header, so the row keeps the whole
      // width for the chapter and its status.
      title: row.item.row!.chapter.name,
      subtitle: this.chapterSubtitle(row.item.row!),
      detailLines: 1,
      icon: this.taskIcon(row.item.row!),
      color: this.taskColor(row.item.row!),
      progress: row.item.row!.state !== 'FINISHED' && (row.item.row!.state === 'DOWNLOADING' ||
        row.item.row!.progress > 0) ? row.item.row!.progress * 100 : -1,
      open: (): void => { this.openWork(row.item.row!.manga.id, row.item.row!.manga.title) },
    }) {
      if (row.item.row!.state !== 'FINISHED') {
        KomaIconButton({ icon: $r('sys.symbol.ellipsis_circle'), kind: 'ghost', controlSize: ThemeConstants.TOUCH_TARGET_SM,
          accessibilityLabel: s('common_more_actions'), iconSize: ThemeConstants.FONT_SIZE_H3,
          accentColor: ThemeConstants.TEXT_SECONDARY, isEnabled: !this.busy,
          action: (): void => { this.queueMenu(row.item.row!) } })
          .id('suwayomi-task-' + row.item.row!.chapter.id)
      }
    }
  }

  @Builder
  private ServerGroupHeader(row: RepeatItem<SuwayomiListRow>) {
    Row({ space: ThemeConstants.SPACE_SM }) {
      Column({ space: ThemeConstants.SPACE_XS }) {
        Text(row.item.group!.title)
          .fontSize(ThemeConstants.FONT_SIZE_TITLE)
          .fontWeight(FontWeight.Medium)
          .fontColor(ThemeConstants.TEXT_PRIMARY)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.groupSubtitle(row.item.group!))
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontColor(row.item.group!.failed > 0 ? ThemeConstants.STATUS_DANGER : ThemeConstants.TEXT_SECONDARY)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      SymbolGlyph($r('sys.symbol.chevron_down'))
        .fontSize(ThemeConstants.FONT_SIZE_H3)
        .fontColor([ThemeConstants.TEXT_SECONDARY])
        .rotate({ angle: this.isExpanded(row.item.group!) ? 180 : 0 })
        .animation({ duration: LIST_DISCLOSURE_MS, curve: Curve.EaseInOut })
    }
    .layoutWeight(1)
    .alignItems(VerticalAlign.Center)
    .onClick((event: ClickEvent) => {
      const area = event.target.area
      this.toggleGroup(row.item.group!, Number(area.globalPosition.y) + Number(area.height))
    })
  }

  @Builder
  private ServerGroupRow(row: RepeatItem<SuwayomiListRow>) {
    Column() {
      Row({ space: ThemeConstants.SPACE_SM }) {
        this.ServerGroupHeader(row)
        if (!row.item.finished) {
          KomaIconButton({ icon: $r('sys.symbol.ellipsis_circle'), kind: 'ghost', controlSize: ThemeConstants.TOUCH_TARGET_SM,
            accessibilityLabel: s('common_more_actions'), iconSize: ThemeConstants.FONT_SIZE_H3,
            accentColor: ThemeConstants.TEXT_SECONDARY, isEnabled: !this.busy,
            action: (): void => { this.groupMenu(row.item.group!) } })
            .id('suwayomi-group-' + row.item.group!.key)
        }
      }
      .width('100%')
      .padding({ left: ThemeConstants.SPACE_LG, right: ThemeConstants.SPACE_LG,
        top: ThemeConstants.SPACE_MD, bottom: ThemeConstants.SPACE_MD })
      .alignItems(VerticalAlign.Center)
      if (row.item.disclosureRows !== undefined) {
        ListDisclosureContent({ progress: this.disclosure.progress, heightBudget: this.disclosure.heightBudget,
          content: () => { this.DisclosingChapters(row) } })
          .width('100%')
          .clip(true)
          .hitTestBehavior(HitTestMode.None)
      }
    }
    .width('100%')
  }

  @Builder
  private DisclosingChapters(row: RepeatItem<SuwayomiListRow>) {
    Repeat<SuwayomiListRow>(row.item.disclosureRows ?? [])
      .each((chapter: RepeatItem<SuwayomiListRow>) => {
        Column() {
          ListDivider()
          this.ServerChapterRow(chapter)
        }
        .width('100%')
      })
      .key((chapter: SuwayomiListRow): string => chapter.key)
  }

  @Builder
  private ServerListRow(row: RepeatItem<SuwayomiListRow>) {
    ListItem() {
      Column({ space: ThemeConstants.SPACE_XS }) {
        if (row.item.sectionHeader !== undefined) {
          SectionHeader({ title: s(row.item.sectionHeader) })
            .margin({ top: row.item.sectionTop ? ThemeConstants.SPACE_MD : 0 })
        }
        GroupedListRowSurface({ first: row.item.first, last: row.item.last }) {
          if (row.item.kind === SuwayomiRowKind.GROUP) {
            this.ServerGroupRow(row)
          } else {
            ListDivider()
            this.ServerChapterRow(row)
          }
        }
      }
      .width('100%')
      .padding({ top: row.item.topGap ? ThemeConstants.SPACE_MD : 0 })
    }
  }

  build() {
    PullRefreshListScaffold({ scroller: this.routeVisibility.catalog.scroller,
      onRefresh: (): Promise<void> => this.load(),
      onReachEnd: (): void => { if (!this.completionStatus.failure) void this.more() },
      onListAreaChange: (area: Area): void => { this.disclosure.setViewport(area) } }) {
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
          // Keep the RepeatItem wrapper through the builders so a recycled node
          // reads the current work, chapter and menu target. One range owns the
          // full scroll extent; nested repeats only exist during an animation.
          Repeat<SuwayomiListRow>(this.listRows)
            .each((row: RepeatItem<SuwayomiListRow>) => { this.ServerListRow(row) })
            .key((row: SuwayomiListRow): string => row.key)
            .virtualScroll({ totalCount: this.listRows.length })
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
