import { appReaderSessionStore } from '../model/ReaderSessionStore'
import { actionableUpdates, collectUpdateSelection, SuwayomiUpdateTarget } from '../model/SuwayomiUpdateSelection'
import { SuwayomiSync } from '../model/SuwayomiSync'
import { privateLibraryFailureMessage, ServerReadBatch, suwayomiDownloadFailureMessage } from '../model/PrivateLibraryFeedback'
import { common } from '@kit.AbilityKit'
import { KomaManagedSheet, KomaSheetPresentation, createKomaSheetPresentation } from '../components/KomaManagedSheet'
import { KomaModalScaffold } from '../components/KomaModalScaffold'
import { ChapterUpdateList, ChapterUpdateViewport, confirmUpdateChapters, updateReportCard } from './LibraryUpdatesPage'
import { ReaderCardEntry } from '../state/ReaderEntrySurface'
import { LibraryChapterUpdate, LibraryChapterUpdateRow } from '../model/LibraryChapterUpdates'
import { ChapterDisplayRow, ChapterUpdateGroups, updateRowKey } from '../model/LibraryUpdatePresentation'
import { LibraryUpdatesChrome } from '../state/LibraryUpdatesChrome'
import { ReadingRecordSurface, ReadingRecordTransition } from '../navigation/ReadingRecordTransition'
import { comicTransitionCoverSource } from '../state/MangaDetailTransitionCoverSource'
import { PrivateLibraryRequestError } from '../remote/PrivateLibraryRequest'
import { ComicSourceKind, Comic, ReadingDirection } from '../model/ComicModels'
import { connectLanguageState, LanguageState } from '../state/LanguageState'
import { SuwayomiCategory, SuwayomiCategoryUpdate, SuwayomiRelease, SuwayomiUpdates as UpdateState, SuwayomiMangaUpdate, suwayomiCover,
  suwayomiChapterId, suwayomiComicId, suwayomiId } from '../remote/SuwayomiModels'
import { PrivateLibraryState, PrivateLibraryStatus } from '../components/PrivateLibraryState'
import { ConciseListRow } from '../components/ui/ConciseListRow'
import { groupedListRowRadius, GroupedListSection, ListDivider } from '../components/ui/GroupedListSection'
import { AppStrings } from '../i18n/AppStrings'
import { SuwayomiClient } from '../remote/SuwayomiClient'
import { SuwayomiRoute, SuwayomiVisibility } from '../state/SuwayomiNavigation'
import { komaAlertOptions, komaShowToast, komaToastOptions } from '../theme/KomaPopupOptions'
import { ThemeConstants } from '../theme/ThemeConstants'

function s(key: string): string {
  return AppStrings.get(key)
}

function releaseRow(server: string, chapter: SuwayomiRelease): LibraryChapterUpdateRow {
  const comicId = suwayomiComicId(server, chapter.manga.id)
  const discoveredAt = Number(chapter.fetchedAt) * 1000
  // The update card gets the same summary as the shelf. A tap resolves the
  // actual current catalogue before entering the selected chapter.
  const comic: Comic = {
    id: comicId, title: chapter.manga.title, sortTitle: chapter.manga.title,
    sourceKind: ComicSourceKind.SUWAYOMI_REMOTE, remoteServerId: server, remoteResourceId: String(chapter.manga.id),
    sourceMetadata: { sourceName: chapter.manga.source?.name ?? 'Suwayomi' },
    sourcePath: comicId, coverUri: suwayomiCover(chapter.manga.id),
    preferredDirection: ReadingDirection.RIGHT_TO_LEFT, chapterCatalogDeferred: true,
    chapters: [], chapterCount: 0, pageCount: 0, createdAt: discoveredAt, updatedAt: discoveredAt, lastImportedAt: discoveredAt,
  }
  return { comicId, comic, chapterId: suwayomiChapterId(server, chapter.id), chapterTitle: chapter.name, discoveredAt }
}

@ComponentV2
export struct SuwayomiUpdates {
  @Require @Param chrome: LibraryUpdatesChrome
  @Require @Param routeVisibility: SuwayomiVisibility
  @Require @Param client: SuwayomiClient
  @Event onRead: (comic: string, chapter: string, entry: ReaderCardEntry) => void = () => {}
  @Event onNavigate: (route: SuwayomiRoute) => void = () => {}
  @Local private language: LanguageState = connectLanguageState()
  @Local private status: PrivateLibraryStatus = new PrivateLibraryStatus('Suwayomi')
  @Local private loading: boolean = true
  @Local private updates?: UpdateState
  private chapters: SuwayomiRelease[] = []
  private groups: ChapterUpdateGroups = new ChapterUpdateGroups()
  private readonly chapterIds = new Set<number>()
  private nextReleaseOffset: number = 0
  // The viewport can shrink on refresh. Selection owns the actual chapter
  // identities independently of mounted cards or fetched presentation rows.
  private targets = new Map<string, LibraryChapterUpdate>()
  private totalReleases: number = 0
  private shiftedWindow: boolean = false
  @Local private categories: SuwayomiCategory[] = []
  @Local private more: boolean = false
  @Local private loadingMore: boolean = false
  @Local private chooseCategory: boolean = false
  @Local private sheet: KomaSheetPresentation = createKomaSheetPresentation()
  @Local private viewport: ChapterUpdateViewport = new ChapterUpdateViewport()
  private live: boolean = false
  private timer: number = -1
  private epoch: number = 0

  aboutToAppear(): void {
    this.viewport.scroller = this.chrome.scroller
    this.live = true
    this.categories = this.client.knownCategories ?? []
    this.routeVisibility.hasUpdateCategories = this.client.knownCategories === undefined || this.categories.length > 0
    this.updates = this.client.knownUpdates
    this.routeVisibility.running = this.updates?.jobsInfo.isRunning ?? false
    if (this.client.knownReleases) {
      this.totalReleases = this.client.knownReleases.totalCount
      this.chapters = this.client.knownReleases.nodes.slice()
      this.nextReleaseOffset = this.chapters.length
      this.more = this.client.knownReleases.pageInfo?.hasNextPage ?? false
      this.loading = false
      this.displayRows()
    }
    void this.reload()
  }

  aboutToDisappear(): void {
    this.live = false
    this.viewport.motion.reset()
    this.epoch++
    this.stopTimer()
  }

  private stopTimer(): void {
    if (this.timer !== -1) clearTimeout(this.timer)
    this.timer = -1
  }

  @Monitor('routeVisibility.shown')
  private onShown(): void {
    if (!this.routeVisibility.shown) {
      this.stopTimer()
      this.cancelCollection()
    }
    else if (this.routeVisibility.visits > 1) void this.reload()
    else this.watch()
  }

  @Monitor('chrome.selecting')
  private selectionChanged(): void {
    if (this.chrome.selecting) this.stopTimer()
    else {
      this.cancelCollection()
      this.targets.clear()
      this.chrome.allSelected = false
      this.watch()
    }
  }

  private cancelCollection(): void {
    if (!this.routeVisibility.selectionProgress) return
    this.epoch++
    this.routeVisibility.selectionProgress = ''
    this.chrome.busy = false
  }

  private watch(): void {
    if (!this.live || !this.routeVisibility.shown || !this.routeVisibility.running || this.chrome.selecting || this.chrome.busy ||
      this.timer !== -1 || !this.routeVisibility.updateStateKnown || this.routeVisibility.busy || this.loadingMore) return
    this.timer = setTimeout((): void => {
      this.timer = -1
      if (this.live && this.routeVisibility.shown && !this.chrome.selecting) void this.reload(true)
    }, 2000)
  }

  @Monitor('routeVisibility.actionId')
  private request(): void {
    if (!this.live || !this.routeVisibility.shown || this.routeVisibility.busy || this.chrome.busy) return
    if (this.routeVisibility.action === 'toggleUnread') {
      void this.reload(false, undefined, !this.chrome.unreadOnly)
      return
    }
    if (!this.routeVisibility.updateStateKnown) return
    if (this.routeVisibility.action === 'start') {
      const stop = this.routeVisibility.running
      void this.reload(false, () => this.client.updateLibrary(stop))
    } else if (this.routeVisibility.action === 'selectCategory' && !this.routeVisibility.running) {
      void this.showCategories()
    }
  }

  // Categories are needed only by this action. A category-list outage must
  // not hide the update log or disable Stop on a running job.
  private async showCategories(): Promise<void> {
    if (!this.live || !this.routeVisibility.shown || this.routeVisibility.running || this.routeVisibility.busy) return
    this.routeVisibility.busy = true
    try {
      const categories = await this.client.categories()
      if (!this.live || !this.routeVisibility.shown || this.routeVisibility.running) return
      this.categories = categories
      this.routeVisibility.hasUpdateCategories = categories.length > 0
      if (!categories.length) return
      this.chooseCategory = true
      this.sheet.open()
    } catch (error) {
      if (this.live) this.status.fail('common_load_failed', () => this.showCategories(), error as Error)
    } finally {
      this.routeVisibility.busy = false
    }
  }

  private start(category: number): void {
    this.sheet.requestClose()
    void this.reload(false, () => this.client.updateLibrary(false, category))
  }

  // Refresh and polling are read-only. Only the explicit title action may start a job.
  private async reload(poll: boolean = false, command?: () => Promise<void>,
    unread: boolean = this.chrome.unreadOnly, retryPage: boolean = false): Promise<void> {
    if (!this.live || this.routeVisibility.busy || this.chrome.busy) return
    this.stopTimer()
    const ticket = ++this.epoch
    if (!poll) this.routeVisibility.busy = true
    // status.retry clears its failure before calling us. Preserve the
    // measured footer until the replacement page and its successor arrive.
    const refill = this.more && (retryPage || !!this.status.failure?.nextPage) && unread === this.chrome.unreadOnly
    this.loadingMore = refill
    let statusReceived = false
    try {
      const wasRunning = this.routeVisibility.running
      let commandError: Error | undefined
      if (command) {
        try { await command() } catch (error) { commandError = error as Error }
      }
      const status = await this.client.updates()
      if (ticket !== this.epoch) return
      statusReceived = true
      this.updates = status
      this.routeVisibility.running = status.jobsInfo.isRunning
      this.routeVisibility.updateStateKnown = true
      if (commandError && wasRunning === status.jobsInfo.isRunning && this.routeVisibility.shown) {
        const denied = PrivateLibraryRequestError.isAccessDenied(commandError)
        const message = denied ? privateLibraryFailureMessage(commandError, 'Suwayomi') : s('suwayomi_change_failed')
        komaShowToast(this.getUIContext(), komaToastOptions({ message }))
      }
      // A list failure must not stop a known running job's progress updates.
      // Keep its exact retry (filter, page or category list) until invoked.
      if (poll && this.status.failure) return
      if (!poll || !status.jobsInfo.isRunning && !this.chrome.selecting) {
        // A full selection can cover far more chapters than the viewport.
        // Refresh only through the visible range and one look-ahead page.
        // If a failed continuation is replaced by the same 50 rows, removing
        // its footer shifts the last row and the list is already at its end.
        // Refill beyond that boundary before publishing the recovered window.
        const limit = this.chapters.length + (this.more ? 50 : 0)
        const wanted = refill ? limit : Math.min(limit, Math.max(50, this.viewport.firstVisible + 50))
        const result: SuwayomiRelease[] = []
        const unique = new Set<number>()
        const groups = new ChapterUpdateGroups()
        const format = this.dateFormat()
        let offset = 0
        let more = true
        let total = -1
        do {
          const page = await this.client.releases(offset, unread, wanted > 50 ? 200 : 50, result[offset - 1]?.id)
          if (ticket !== this.epoch) return
          if (total < 0) total = page.totalCount
          if (total !== page.totalCount) throw new PrivateLibraryRequestError('pagination')
          this.includeReleases(page.nodes, unique)
          more = page.pageInfo?.hasNextPage === true
          offset += page.nodes.length
          result.push(...page.nodes)
          this.appendRows(groups, page.nodes, format)
        } while (more && result.length < wanted)
        // Do not silently select new arrivals or forget checked rows that
        // are outside this page. Recheck membership before publishing.
        if (this.chrome.selecting && this.targets.size) {
          const current = (): boolean => ticket === this.epoch && this.chrome.selecting
          const retained = await collectUpdateSelection(this.client, unread, current, () => {}, this.targets)
          if (ticket !== this.epoch) return
          if (retained && current()) this.replaceTargets(retained, total)
        }
        // An unchanged prefix is an append. Reorder defers the new rows
        // until after the footer has collapsed, shifting the old last row.
        const extending = refill && result.length > this.chapters.length &&
          this.chapters.every((row: SuwayomiRelease, index: number): boolean => result[index].id === row.id)
        this.shiftedWindow = false
        this.totalReleases = total
        this.chapters = result
        this.nextReleaseOffset = offset
        this.groups = groups
        this.chapterIds.clear()
        for (const id of Array.from(unique)) this.chapterIds.add(id)
        this.more = more
        this.loading = false
        this.status.failure = undefined
        if (this.chrome.unreadOnly !== unread) {
          this.chrome.unreadOnly = unread
          if (this.routeVisibility.shown) komaShowToast(this.getUIContext(), komaToastOptions({
            message: s(unread ? 'library_updates_showing_unread' : 'library_updates_showing_all') }))
        }
        this.publishRows(extending)
      }
      this.status.failure = undefined
    } catch (error) {
      if (ticket === this.epoch) {
        if (error instanceof PrivateLibraryRequestError && error.kind === 'pagination') this.shiftedWindow = true
        if (!statusReceived) this.routeVisibility.updateStateKnown = false
        // Retry the requested view, never a possibly committed update job.
        this.status.fail(command && !statusReceived ? 'suwayomi_change_failed' : 'common_load_failed',
          () => this.reload(false, undefined, unread, refill), error as Error, '', refill)
      }
    } finally {
      if (ticket === this.epoch) {
        this.loadingMore = false
        this.routeVisibility.busy = false
        this.watch()
      }
    }
  }

  private async loadMore(): Promise<void> {
    if (!this.live || !this.more || this.chrome.busy || this.routeVisibility.busy || this.loadingMore || this.status.failure) return
    this.stopTimer()
    const ticket = ++this.epoch
    this.loadingMore = true
    try {
      const page = await this.client.releases(this.nextReleaseOffset, this.chrome.unreadOnly, 50,
        this.chapters[this.nextReleaseOffset - 1]?.id)
      if (ticket !== this.epoch) return
      if (page.totalCount !== this.totalReleases) {
        this.loadingMore = false
        await this.reload(false, undefined, this.chrome.unreadOnly, true)
        return
      }
      this.includeReleases(page.nodes, this.chapterIds)
      this.nextReleaseOffset += page.nodes.length
      this.appendRows(this.groups, page.nodes, this.dateFormat())
      this.chapters.push(...page.nodes)
      this.more = page.pageInfo?.hasNextPage ?? false
      this.publishRows(true)
    } catch (error) {
      if (ticket === this.epoch) {
        // A shifted boundary needs a fresh window, not the same stale
        // offset. Never loop if the server keeps changing during a refresh.
        const shifted = error instanceof PrivateLibraryRequestError && error.kind === 'pagination'
        if (shifted) this.shiftedWindow = true
        this.status.fail('common_load_failed', () => shifted ?
          this.reload(false, undefined, this.chrome.unreadOnly, true) : this.loadMore(), error as Error, '', true)
      }
    } finally {
      if (ticket === this.epoch) {
        this.loadingMore = false
        this.watch()
      }
    }
  }

  private includeReleases(rows: SuwayomiRelease[], ids: Set<number>): void {
    // The client has validated this page in isolation. Check its entire
    // intersection with earlier pages before mutating the live ID set.
    if (rows.some((row: SuwayomiRelease): boolean => ids.has(row.id))) throw new PrivateLibraryRequestError('pagination')
    for (const row of rows) ids.add(row.id)
  }

  private dateFormat(): Intl.DateTimeFormat {
    return new Intl.DateTimeFormat(this.language.effectiveLocale, { year: 'numeric', month: 'long', day: 'numeric' })
  }

  private appendRows(groups: ChapterUpdateGroups, chapters: SuwayomiRelease[], format: Intl.DateTimeFormat): void {
    const read = new Set<string>()
    const rows = chapters.map((chapter: SuwayomiRelease): LibraryChapterUpdateRow => {
      const row = releaseRow(this.client.serverId, chapter)
      if (chapter.isRead) read.add(row.chapterId)
      return row
    })
    groups.append(rows, format, (row: LibraryChapterUpdateRow): boolean => read.has(row.chapterId))
  }

  @Monitor('language.effectiveLocale')
  private displayRows(): void {
    if (!this.live) return
    this.groups = new ChapterUpdateGroups()
    this.chapterIds.clear()
    for (const row of this.chapters) this.chapterIds.add(row.id)
    this.appendRows(this.groups, this.chapters, this.dateFormat())
    this.publishRows(false)
  }

  @Computed private get showStatus(): boolean {
    return !!this.updates && (this.updates.jobsInfo.isRunning || this.updates.mangaUpdates.length > 0 || this.updates.categoryUpdates.length > 0 ||
      this.updates.jobsInfo.totalJobs > 0 || this.updates.jobsInfo.skippedMangasCount > 0)
  }

  @Computed private get rowStart(): number {
    return 1 + (this.showStatus ? 1 : 0) + (this.status.failure && !this.status.failure.nextPage ? 1 : 0)
  }

  private publishRows(append: boolean): void {
    const animate = this.viewport.rows.length > 0 && !append && !this.chrome.covered
    this.viewport.publish(this.getUIContext(), this.groups.rows(), this.rowStart, animate)
  }

  private updateLabel(status: string): string {
    if (status === 'PENDING') return s('downloads_status_queued')
    if (status === 'RUNNING' || status === 'UPDATING') return s('source_pkg_action_updating')
    if (status === 'SKIPPED') return s('library_unit_skipped')
    if (status === 'FAILED' || status === 'ERROR') return s('downloads_status_failed')
    if (status === 'CANCELLED' || status === 'CANCELED') return s('manga_status_cancelled')
    return s(this.finished(status) ? 'library_read_state_completed' : 'manga_status_unknown')
  }

  private finished(status: string): boolean {
    return status === 'COMPLETE' || status === 'SUCCESS' || status === 'FINISHED' || status === 'COMPLETED'
  }

  private overview(status: UpdateState): string {
    const jobs = status.jobsInfo
    const failed = status.mangaUpdates.filter((item: SuwayomiMangaUpdate): boolean => item.status === 'FAILED' || item.status === 'ERROR').length
    if (jobs.isRunning) return jobs.finishedJobs + ' / ' + jobs.totalJobs
    const completed = status.mangaUpdates.filter((row: SuwayomiMangaUpdate): boolean => this.finished(row.status)).length
    return AppStrings.format('suwayomi_update_result', completed, failed, jobs.skippedMangasCount)
  }

  private open(id: number, title: string): void {
    this.onNavigate({ screen: 'manga', title, mangaId: id, expectedServerId: this.client.serverId })
  }

  private openRecord(line: ChapterDisplayRow, cover: boolean): void {
    const row = line.row
    if (!row || this.chrome.selecting || this.chrome.busy || !this.routeVisibility.shown) return
    const key = line.key
    const current = (): ReadingRecordSurface | undefined => {
      if (this.chrome.selecting) return undefined
      const found = this.viewport.rows.find((item: ChapterDisplayRow): boolean => item.key === key)
      return found ? { record: found, radius: groupedListRowRadius(!!found.first, !!found.last) } : undefined
    }
    const transition = new ReadingRecordTransition(this.getUIContext(), this.chrome.transitionSurfaceId, key, current)
    if (cover) {
      transition.detail(comicTransitionCoverSource(row.comic, 320),
        (): void => this.open(Number(row.comic.remoteResourceId), row.comic.title))
    } else this.onRead(row.comicId, row.chapterId, transition.reader(this.chrome))
  }

  private replaceTargets(targets: Map<string, SuwayomiUpdateTarget>, total: number): void {
    this.targets = targets
    this.chrome.selectedKeys = new Set(Array.from(targets.keys()))
    this.chrome.allSelected = total > 0 && targets.size === total
  }

  private toggle(row: LibraryChapterUpdateRow): void {
    if (this.chrome.busy || this.routeVisibility.busy) return
    const key = updateRowKey(row)
    if (!this.chrome.selecting) {
      this.targets.clear()
      this.targets.set(key, row)
      this.chrome.enterSelection(key, this.getUIContext())
    } else {
      if (!this.targets.delete(key)) this.targets.set(key, row)
      this.chrome.selectedKeys = new Set(Array.from(this.targets.keys()))
    }
    this.chrome.allSelected = this.totalReleases > 0 && this.targets.size === this.totalReleases
  }

  @Monitor('chrome.requestRevision')
  private selectionAction(): void {
    if (!this.live || !this.routeVisibility.shown || this.chrome.busy || this.routeVisibility.busy || !this.chrome.selecting) return
    const all = this.chrome.action === 'toggleAll'
    if (all && this.chrome.allSelected) {
      this.replaceTargets(new Map<string, SuwayomiUpdateTarget>(), 0)
      return
    }
    void this.prepareSelection(all, this.chrome.action === 'download')
  }

  // Title actions can be requested anywhere. Never put their only failure
  // message at the list's distant end. Retry only the read-only preview.
  private retrySelection(all: boolean, download: boolean): void {
    this.getUIContext().showAlertDialog(komaAlertOptions({
      title: s('common_load_failed'), message: s('suwayomi_selection_changed'), autoCancel: true,
      primaryButton: { value: s('common_cancel'), action: (): void => {} },
      secondaryButton: { value: s('common_retry'), fontColor: ThemeConstants.BRAND_PRIMARY, action: (): void => {
        if (!this.live || !this.routeVisibility.shown || !this.chrome.selecting ||
          this.routeVisibility.busy || this.chrome.busy) return
        void this.prepareSelection(all, download)
      } },
    }))
  }

  private async prepareSelection(all: boolean, download: boolean): Promise<void> {
    // Do not label an obsolete list "all selected". A transport failure
    // alone still allows selecting the rows that were already loaded.
    if (this.shiftedWindow) {
      await this.reload()
      if (!this.live || !this.routeVisibility.shown || !this.chrome.selecting ||
        this.routeVisibility.busy || this.chrome.busy) return
      if (this.shiftedWindow) {
        this.retrySelection(all, download)
        return
      }
    }
    this.chrome.busy = true
    this.stopTimer()
    const ticket = ++this.epoch
    this.loadingMore = false
    this.routeVisibility.selectionProgress = s('common_loading')
    const current = (): boolean => this.live && this.routeVisibility.shown && this.chrome.selecting && ticket === this.epoch
    let scopeChanged = false
    try {
      const checked = await collectUpdateSelection(this.client, this.chrome.unreadOnly, current,
        (done: number, total: number): void => { this.routeVisibility.selectionProgress = done + ' / ' + total },
        all ? undefined : this.targets)
      if (!checked || !current()) return
      if (all) {
        const server = this.client.serverId
        if (checked.size !== this.totalReleases || this.chapters.some((chapter: SuwayomiRelease): boolean =>
          !checked.has(updateRowKey(releaseRow(server, chapter))))) throw new PrivateLibraryRequestError('pagination')
        this.replaceTargets(checked, checked.size)
        return
      }
      // A book can leave the library (or a chapter the unread scope) while
      // selected. Never confirm a smaller batch against obsolete visible rows.
      if (checked.size !== this.targets.size) {
        this.replaceTargets(checked, this.totalReleases)
        scopeChanged = true
        return
      }
      const pending = new Map<string, boolean>()
      let queued: Set<string> | undefined
      const server = this.client.serverId
      if (download) {
        const tasks = await this.client.queue()
        if (!current()) return
        queued = new Set(tasks.queue.map((item): string => suwayomiChapterId(server, item.chapter.id)))
      } else {
        const context = this.getUIContext().getHostContext() as common.UIAbilityContext
        for (const item of appReaderSessionStore(context.filesDir).pendingSuwayomi(server)) {
          if (item.read !== undefined) pending.set(item.chapterId, item.read)
        }
      }
      this.replaceTargets(checked, this.totalReleases)
      const rows = actionableUpdates(Array.from(checked.values()), pending, queued)
      if (!rows.length) {
        komaShowToast(this.getUIContext(), komaToastOptions({
          message: s(download ? 'suwayomi_no_pending_downloads' : 'manga_detail_no_markable_chapters') }))
        return
      }
      confirmUpdateChapters(this.getUIContext(), s(download ? 'suwayomi_server_download' : 'chapter_list_menu_mark_read'),
        download, rows.length, (): void => { void this.applySelection(rows, download) }, checked.size)
    } catch (error) {
      if (current() && error instanceof PrivateLibraryRequestError && error.kind === 'pagination') {
        this.shiftedWindow = true
        this.retrySelection(all, download)
      } else if (current()) komaShowToast(this.getUIContext(), komaToastOptions({ message: s('common_load_failed') }))
    } finally {
      if (ticket === this.epoch) {
        this.routeVisibility.selectionProgress = ''
        this.chrome.busy = false
        if (scopeChanged && current()) {
          komaShowToast(this.getUIContext(), komaToastOptions({ message: s('suwayomi_selection_removed') }))
          await this.reload()
        } else this.watch()
      }
    }
  }

  private async applySelection(rows: LibraryChapterUpdate[], download: boolean): Promise<void> {
    if (!this.live || this.chrome.busy || !this.routeVisibility.shown || !this.chrome.selecting) return
    this.chrome.busy = true
    this.stopTimer()
    let batch: ServerReadBatch | undefined
    try {
      const groups = new Map<number, number[]>()
      for (const row of rows) {
        const id = suwayomiId(row.comicId, this.client.serverId, 'manga')
        const chapters = groups.get(id) ?? []
        chapters.push(suwayomiId(row.chapterId, this.client.serverId, 'chapter'))
        groups.set(id, chapters)
      }
      if (!download) batch = new ServerReadBatch(groups.size)
      let count = 0
      for (const id of Array.from(groups.keys())) {
        if (!this.live) return
        const selected = groups.get(id)!
        if (batch) {
          const sync = new SuwayomiSync(this.getUIContext().getHostContext() as common.UIAbilityContext)
          count += await batch.track(sync.markRead(this.client, id, true, selected,
            (): boolean => this.live && this.routeVisibility.shown))
        } else count += await this.client.enqueueMissing(id, selected, (): boolean => this.live)
      }
      if (!this.live) return
      if (count) this.chrome.exitSelection(this.getUIContext())
      const message = count ? AppStrings.format(download ? 'library_download_enqueued' : 'manga_detail_marked_count_read', String(count)) :
        s(download ? 'suwayomi_no_pending_downloads' : 'manga_detail_no_markable_chapters')
      komaShowToast(this.getUIContext(), komaToastOptions({ message }))
    } catch (error) {
      if (this.live && this.routeVisibility.shown) komaShowToast(this.getUIContext(), komaToastOptions({
        message: batch ? batch.failure() : suwayomiDownloadFailureMessage(error as Error) }))
    } finally {
      this.chrome.busy = false
      if (this.live) await this.reload()
    }
  }

  @Builder
  private Sheet() {
    KomaModalScaffold({ title: s(this.chooseCategory ? 'suwayomi_update_category' : 'suwayomi_status'),
      onClose: (): void => { this.sheet.requestClose() } }) {
      if (this.chooseCategory) {
        ListItem() {
          GroupedListSection({ inModal: true }) {
            ForEach(this.categories, (category: SuwayomiCategory, index: number) => {
              if (index > 0) ListDivider()
              ConciseListRow({ title: category.isDefaultCategory ? s('library_category_uncategorized') : category.name, wrapTitle: true,
                leadingIcon: $r('sys.symbol.folder'), showChevron: false, action: (): void => { this.start(category.id) } })
            }, (category: SuwayomiCategory): string => String(category.id))
          }
        }
      } else {
        if (this.updates?.categoryUpdates.length) {
          ListItem() {
            GroupedListSection({ title: s('library_action_categories'), inModal: true }) {
              ForEach(this.updates.categoryUpdates, (item: SuwayomiCategoryUpdate, index: number) => {
                if (index > 0) ListDivider()
                ConciseListRow({ title: item.category.isDefaultCategory ? s('library_category_uncategorized') : item.category.name,
                  wrapTitle: true,
                  // r2373 retains UPDATING to describe the included categories even
                  // after all jobs stop. It has no per-category COMPLETE result.
                  subtitle: item.status === 'UPDATING' && !this.updates?.jobsInfo.isRunning ? '' : this.updateLabel(item.status),
                  leadingIcon: $r('sys.symbol.folder'), showChevron: false })
              }, (item: SuwayomiCategoryUpdate): string =>
                item.category.id + ':' + item.category.name + ':' + item.status + ':' + String(this.updates?.jobsInfo.isRunning))
            }
          }
        }
        Repeat<SuwayomiMangaUpdate>(this.updates?.mangaUpdates ?? [])
          .each((row: RepeatItem<SuwayomiMangaUpdate>) => {
            ListItem() {
              updateReportCard({ title: row.item.manga.title, subtitle: this.updateLabel(row.item.status),
                open: (): void => { this.sheet.requestClose(); this.open(row.item.manga.id, row.item.manga.title) } })
            }
          }).key((item: SuwayomiMangaUpdate): string => String(item.manga.id)).virtualScroll()
      }
    }
  }

  @Builder
  private Notices() {
    if (!this.status.failure?.nextPage && (this.loading || this.status.failure)) {
      ListItem() {
        PrivateLibraryState({ inline: true, loading: !this.status.failure, failure: this.status.failure,
          onRetry: (): void => { void this.status.retry() } })
      }
    }
    if (this.showStatus && this.updates) {
      ListItem() {
        GroupedListSection() {
          ConciseListRow({ title: s(this.updates.jobsInfo.isRunning ? 'source_pkg_action_updating' : 'suwayomi_status'),
            subtitle: this.overview(this.updates),
            showChevron: this.updates.mangaUpdates.length > 0 || this.updates.categoryUpdates.length > 0,
            action: (): void => {
              if (this.updates?.mangaUpdates.length || this.updates?.categoryUpdates.length) this.sheet.open()
            } })
          if (this.updates.jobsInfo.isRunning) {
            Progress({ value: this.updates.jobsInfo.finishedJobs, total: Math.max(1, this.updates.jobsInfo.totalJobs),
              type: ProgressType.Linear }).width('100%').color(ThemeConstants.BRAND_PRIMARY)
              .padding({ left: ThemeConstants.SPACE_LG, right: ThemeConstants.SPACE_LG, bottom: ThemeConstants.SPACE_MD })
          }
        }
      }
    }
  }

  @Builder
  private Empty() {
    if (!this.loading && !this.viewport.rows.length && !this.status.failure) {
      ListItem() {
        PrivateLibraryState({ inline: true, icon: $r('sys.symbol.bell'), title: s(this.chrome.unreadOnly ? 'library_updates_unread_empty' : 'library_updates_empty'),
          message: this.chrome.unreadOnly ? '' : s('suwayomi_updates_empty_hint') })
      }
    }
  }

  @Builder
  private Footer() {
    if (this.loadingMore || this.status.failure?.nextPage) {
      ListItem() {
        PrivateLibraryState({ inline: true, pageFooter: true, loading: this.loadingMore, failure: this.status.failure,
          onRetry: (): void => { void this.status.retry() } })
      }
    }
  }

  build() {
    Stack() {
      ChapterUpdateList({
        viewport: this.viewport, rowStart: this.rowStart, chrome: this.chrome,
        onRefresh: (): Promise<void> => this.reload(),
        onReachEnd: (): void => { if (this.more) void this.loadMore() },
        onOpen: (line: ChapterDisplayRow, cover: boolean): void => { this.openRecord(line, cover) },
        onSelect: (row: LibraryChapterUpdateRow): void => { this.toggle(row) },
        notices: (): void => { this.Notices() }, empty: (): void => { this.Empty() }, footer: (): void => { this.Footer() },
      })
      KomaManagedSheet({ presentation: this.sheet, onClosed: (): void => { this.chooseCategory = false } }) {
        this.Sheet()
      }
    }.width('100%').height('100%')
  }
}
