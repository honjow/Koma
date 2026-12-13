import { common } from '@kit.AbilityKit'
import { UIUtils } from '@kit.ArkUI'
import { AppStrings } from '../i18n/AppStrings'
import { Comic, ComicSourceKind } from '../model/ComicModels'
import { LibraryStore } from '../model/LibraryStore'
import { privateLibraryCategoryIds, showLibraryComic, visibleLibraryUpdateResults } from '../model/LibraryPrivacyVisibility'
import { ChapterReadMutation, ReaderSessionStore } from '../model/ReaderSessionStore'
import { OfflineDownloadChapterBatch, OfflineDownloadQueueStore } from '../model/OfflineDownloadQueueStore'
import { OfflineDownloadService } from '../model/OfflineDownloadService'
import { ensureKomaContentStorageBase, komaRuntimeStorageKey } from '../model/KomaContentStorage'
import { LibraryUpdatesChrome } from '../state/LibraryUpdatesChrome'
import { komaDialogMaterial, komaToastOptions } from '../theme/KomaPopupOptions'
import { LibraryChapterSelectionCheck, LibraryChapterTargets, LibraryChapterUpdate, LibraryChapterUpdateList, LibraryChapterUpdateRow as ChapterUpdateRow,
  cachedLibraryChapterUpdates, initialLibraryChapterUpdates } from '../model/LibraryChapterUpdates'
import { LibraryUpdateFailureDetails,
  LibraryUpdateResultStore } from '../model/LibraryUpdateResultStore'
import { LibraryUpdateComicResult } from '../model/LibraryUpdateService'
import { libraryUpdateComicTitle, libraryUpdateFailureText, libraryUpdateRowSubtitle } from '../model/LibraryUpdatePresentation'
import { connectLibraryUpdateState, LibraryUpdateState } from '../state/LibraryUpdateState'
import { connectLanguageState, LanguageState } from '../state/LanguageState'
import { PullRefreshListScaffold } from '../components/PullRefreshListScaffold'
import { PullRefreshController } from '../components/PullRefresh'
import { GroupedListRowSurface, GroupedListSection, ListDivider, SectionHeader } from '../components/ui/GroupedListSection'
import { ConciseListRow } from '../components/ui/ConciseListRow'
import { KomaEmptyState } from '../components/ui/KomaEmptyState'
import { KomaModalScaffold, komaModalSheetOptions } from '../components/KomaModalScaffold'
import { CachedCoverImage } from '../components/CachedCoverImage'
import { ThemeConstants } from '../theme/ThemeConstants'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'

// Preserve PullRefreshListScaffold's space between complete sections. A
// calendar day can have hundreds of rows and must not be one layout task.
const UPDATE_SECTION_SPACE = ThemeConstants.SPACE_SM - 2
// A chain of zero-delay timers ran 62 batches without a single vsync on
// Mate 60 Pro. Both paging and selection must yield to drawing and input.
const UPDATE_YIELD_MS = 1
const UPDATE_SLICE_MS = 3

interface ChapterDisplayRow {
  row: ChapterUpdateRow
  key: string
  heading?: string
  last: boolean
}

// A cursor only appends. A new shelf, reading revision, filter or history
// replaces the cursor. Legacy discoveries can still revisit an earlier day
// or repeat the same chapter, including across a page boundary.
class ChapterUpdateGroups {
  private list?: LibraryChapterUpdateList
  private locale: string = ''
  private zone: string = ''
  private format?: Intl.DateTimeFormat
  private size: number = 0
  private readonly days = new Map<string, ChapterDisplayRow[]>()
  private readonly occurrences = new Map<string, number>()
  private readonly ordered: ChapterDisplayRow[] = []
  private tail?: ChapterDisplayRow[]

  // Rebuilding a deep page after a reading change must also yield. A bulk
  // selection may already have resolved every row before the next scroll.
  /** @throws 本批读取失败时由页面保留原列表及重试位置。 */
  prepare(list: LibraryChapterUpdateList, limit: number, reader: ReaderSessionStore | undefined,
    locale: string, continuing: boolean = false): boolean {
    const ready = list.preparePage(limit)
    // Keep one native formatter for the slices of a page. visiblePage always
    // checks the current time zone again before publishing the new snapshot.
    const retained = continuing && this.list === list && this.locale === locale ? this.format : undefined
    const format = retained ?? new Intl.DateTimeFormat(locale, { year: 'numeric', month: 'long', day: 'numeric' })
    const zone = retained ? this.zone : format.resolvedOptions().timeZone
    this.format = format
    if (this.list !== list || limit < this.size || this.locale !== locale || this.zone !== zone) {
      this.days.clear()
      this.occurrences.clear()
      this.ordered.length = 0
      this.tail = undefined
      this.size = 0
      this.list = list
      this.locale = locale
      this.zone = zone
    }
    const end = list.preparedSize(limit)
    if (this.size === end) return ready
    const labels = new Map<number, string>()
    for (const row of list.preparedRows(this.size, Math.min(this.size + 100, end))) {
      let day = labels.get(row.discoveredAt)
      if (day === undefined) {
        day = format.format(new Date(row.discoveredAt))
        labels.set(row.discoveredAt, day)
      }
      const base = JSON.stringify([day, row.comic.id, row.chapterId, row.comic.title, row.chapterTitle,
        row.comic.coverUri, reader?.isChapterRead(row.comic.id, row.chapterId)])
      const occurrence = this.occurrences.get(base) ?? 0
      this.occurrences.set(base, occurrence + 1)
      let group = this.days.get(day)
      if (group === undefined) {
        group = []
        this.days.set(day, group)
        this.tail = group
      } else {
        // Repeat may still display the previous snapshot. Replace only
        // the old tail instead of mutating its rounded edge in place.
        const last = group[group.length - 1]
        const closed: ChapterDisplayRow = { row: last.row, key: last.key, heading: last.heading, last: false }
        group[group.length - 1] = closed
        if (group === this.tail && this.ordered.length === this.size) this.ordered[this.size - 1] = closed
      }
      const item: ChapterDisplayRow = { row, key: base + ':' + occurrence, heading: group.length === 0 ? day : undefined, last: true }
      group.push(item)
      if (group === this.tail && this.ordered.length === this.size) this.ordered.push(item)
      this.size++
    }
    return ready && this.size === end
  }

  rows(): ChapterDisplayRow[] {
    // Only a return to an earlier day invalidates the append order. Repeat
    // must keep its own array until the next page is ready, including on error.
    if (this.ordered.length !== this.size) {
      this.ordered.length = 0
      for (const group of this.days.values()) {
        for (const item of group) this.ordered.push(item)
      }
    }
    return this.ordered.slice()
  }
}

interface ChapterUpdatePage {
  rows: ChapterDisplayRow[]
  pending: boolean
}

function updateRowKey(row: LibraryChapterUpdate): string {
  return JSON.stringify([row.comicId, row.chapterId])
}

function canDownloadUpdate(row: ChapterUpdateRow): boolean {
  return row.comic.sourceKind !== ComicSourceKind.LOCAL_ARCHIVE && row.comic.sourceKind !== ComicSourceKind.LOCAL_FOLDER
}

function noticeTransition(): TransitionEffect {
  // Fade before the next row reaches the outgoing label.
  return TransitionEffect.asymmetric(TransitionEffect.IDENTITY,
    TransitionEffect.opacity(0).animation({ duration: 85, curve: Curve.EaseOut }))
}

@ComponentV2
export struct LibraryUpdatesPage {
  @Param @Require libraryStore: LibraryStore
  @Param @Require chrome: LibraryUpdatesChrome
  @Param libraryRevision: number = 0
  @Param readerSessionStore?: ReaderSessionStore = undefined
  @Param readerProgressRevision: number = 0
  @Event onOpenReader: (comicId: string, chapterId: string) => void = () => {}
  @Event onOpenComic: (comicId: string) => void = () => {}
  @Event onRefresh: () => Promise<void> = async () => {}
  @Event onReadingStateChanged: (comicIds: string[]) => void = () => {}
  @Param refreshController: PullRefreshController = new PullRefreshController()
  @Local private refreshing: boolean = false
  @Local private updateState: LibraryUpdateState = connectLibraryUpdateState()
  @Local private language: LanguageState = connectLanguageState()
  @Local private records: LibraryChapterUpdate[] = initialLibraryChapterUpdates()
  @Local private loading: boolean = cachedLibraryChapterUpdates() === undefined
  @Local private error: boolean = false
  @Local private failures: LibraryUpdateFailureDetails = { results: [] }
  @Local private openedFailures: LibraryUpdateFailureDetails = { results: [] }
  @Local private failuresShown: boolean = false
  @Local private showingSkipped: boolean = false
  @Local private clearedFailureAt: number = -1
  @Local private clearedSkipAt: number = -1
  @Local private visibleLimit: number = 80
  @Local private pageRevision: number = 0
  @Local private listRetry: number = 0
  private readonly groups = new ChapterUpdateGroups()
  private pageTimer: number = -1
  private failedPage?: LibraryChapterUpdateList
  private loadRevision: number = 0
  private pendingAction: number = -1
  private selectionTimer: number = -1
  private checkTimer: number = -1
  private checkedList?: LibraryChapterUpdateList
  private checkedKeys?: Set<string>

  aboutToAppear(): void {
    this.reload()
    this.resumePage()
  }
  aboutToDisappear(): void {
    this.loadRevision += 1
    this.cancelPage()
    this.cancelSelectionCheck()
    this.cancelPendingSelection()
  }

  @Monitor('updateState.revision')
  private reload(): void {
    const revision = ++this.loadRevision
    const store = new LibraryUpdateResultStore(this.getUIContext().getHostContext() as common.UIAbilityContext)
    void store.loadChapterUpdates()
      .then((records: LibraryChapterUpdate[]): void => {
        if (revision !== this.loadRevision) return
        this.records = records; this.loading = false; this.error = false
      }).catch((): void => {
        if (revision !== this.loadRevision) return
        this.pendingAction = -1
        if (this.loading) this.records = []
        this.loading = false; this.error = true
      })
    void store.loadFailureDetails().then((failures: LibraryUpdateFailureDetails): void => {
      if (revision === this.loadRevision) this.failures = failures
    }).catch((error: Error): void => {
      DiagnosticLogger.exception('library_updates', 'notice_load_failed', error)
    })
  }

  @Computed
  private get privateCategoryIds(): Set<string> {
    void this.libraryRevision
    return privateLibraryCategoryIds(this.libraryStore.listCustomCategories())
  }

  @Computed
  private get visibleFailures(): LibraryUpdateComicResult[] {
    return visibleLibraryUpdateResults(this.failures.results, this.libraryStore, this.privateCategoryIds)
  }

  @Computed
  private get visibleSkipped(): LibraryUpdateComicResult[] {
    return visibleLibraryUpdateResults(this.failures.skipped ?? [], this.libraryStore, this.privateCategoryIds)
  }

  @Computed
  private get visibleOpenedResults(): LibraryUpdateComicResult[] {
    return visibleLibraryUpdateResults(this.openedFailures.results, this.libraryStore, this.privateCategoryIds)
  }

  @Computed
  private get updateList(): LibraryChapterUpdateList {
    void this.libraryRevision
    void this.readerProgressRevision
    void this.listRetry
    const privateIds = this.privateCategoryIds
    return new LibraryChapterUpdateList(UIUtils.getTarget(this.records), this.libraryStore, this.readerSessionStore,
      (comic: Comic): boolean => showLibraryComic(comic, privateIds), this.chrome.unreadOnly)
  }

  @Computed
  private get visiblePage(): ChapterUpdatePage | undefined {
    void this.pageRevision
    const list = this.updateList
    if (this.failedPage === list) return undefined
    try {
      const ready = this.groups.prepare(list, this.visibleLimit, this.readerSessionStore, this.language.effectiveLocale)
      return { rows: this.groups.rows(), pending: !ready }
    } catch (error) {
      DiagnosticLogger.exception('library_updates', 'chapter_rows_failed', error as Error)
      return undefined
    }
  }

  @Computed
  private get displayRows(): ChapterDisplayRow[] {
    return this.visiblePage?.rows ?? []
  }

  @Computed
  private get loadFailed(): boolean {
    return this.error || this.visiblePage === undefined
  }

  private cancelPage(): void {
    if (this.pageTimer !== -1) clearTimeout(this.pageTimer)
    this.pageTimer = -1
  }

  @Monitor('visiblePage')
  private resumePage(): void {
    this.cancelPage()
    if (this.failedPage !== this.updateList) this.failedPage = undefined
    if (this.visiblePage?.pending) this.queuePage(this.updateList, this.visibleLimit)
  }

  private queuePage(list: LibraryChapterUpdateList, limit: number): void {
    this.pageTimer = setTimeout((): void => {
      this.pageTimer = -1
      if (list === this.updateList) this.finishPage(list, limit)
    }, UPDATE_YIELD_MS)
  }

  // Keep the first batch on screen while looking for the rest. Do not
  // republish the list for each skipped batch or briefly claim it is empty.
  private finishPage(list: LibraryChapterUpdateList, limit: number): void {
    const deadline = Date.now() + UPDATE_SLICE_MS
    try {
      do {
        if (this.groups.prepare(list, limit, this.readerSessionStore, this.language.effectiveLocale, true)) {
          if (limit === this.visibleLimit) this.pageRevision++
          else {
            const count = list.preparedSize(limit)
            if (count > this.visibleLimit) this.visibleLimit = count
          }
          return
        }
      } while (Date.now() < deadline)
    } catch (error) {
      DiagnosticLogger.exception('library_updates', 'chapter_rows_failed', error as Error)
      // A failed extension keeps the existing rows and its retry position.
      if (limit === this.visibleLimit) {
        this.failedPage = list
        this.pageRevision++
      }
      return
    }
    this.queuePage(list, limit)
  }

  private extendList(): void {
    if (this.pageTimer !== -1 || this.visiblePage?.pending !== false) return
    this.finishPage(this.updateList, this.visibleLimit + 80)
  }

  @Monitor('displayRows', 'chrome.selectedKeys', 'loading')
  private reconcileSelection(): void {
    const keys = UIUtils.getTarget(this.chrome.selectedKeys)
    // Scrolling extends the same cursor. A completed check has already
    // accounted for every selected key, including those outside the viewport.
    if (this.checkedKeys === keys && this.checkedList === this.updateList && !this.loading) return
    this.cancelSelectionCheck()
    if (keys.size === 0) {
      this.chrome.allSelected = false
      return
    }
    if (this.loading || this.visiblePage?.pending !== false) return
    this.checkedList = this.updateList
    this.checkedKeys = keys
    this.checkSelection(this.updateList, keys, new LibraryChapterSelectionCheck())
  }

  private cancelSelectionCheck(): void {
    if (this.checkTimer !== -1) clearTimeout(this.checkTimer)
    this.checkTimer = -1
    this.checkedList = undefined
    this.checkedKeys = undefined
  }

  private checkSelection(list: LibraryChapterUpdateList, keys: Set<string>, check: LibraryChapterSelectionCheck): void {
    const deadline = Date.now() + UPDATE_SLICE_MS
    try {
      do {
        const selection = list.nextSelection(keys, updateRowKey, check)
        if (selection !== undefined) {
          if (selection.retained.size !== keys.size) {
            this.checkedKeys = selection.retained
            this.chrome.selectedKeys = selection.retained
          }
          this.chrome.allSelected = selection.all
          if (this.pendingAction !== -1) this.finishPendingAction()
          return
        }
      } while (Date.now() < deadline)
    } catch (error) {
      this.cancelSelectionCheck()
      this.pendingAction = -1
      DiagnosticLogger.exception('library_updates', 'chapter_rows_failed', error as Error)
      return
    }
    this.checkTimer = setTimeout((): void => {
      this.checkTimer = -1
      if (this.chrome.selecting && this.updateList === list && UIUtils.getTarget(this.chrome.selectedKeys) === keys) {
        this.checkSelection(list, keys, check)
      }
    }, UPDATE_YIELD_MS)
  }

  private toggleSelection(row: ChapterUpdateRow): void {
    if (this.chrome.busy) return
    // An in-flight scan must not continue against a set edited in place.
    if (this.selectionTimer !== -1 || this.chrome.action !== 'download') this.cancelPendingSelection()
    this.chrome.selecting = true
    const current = UIUtils.getTarget(this.chrome.selectedKeys)
    const key = updateRowKey(row)
    // Only a verified, idle selection may be edited in place. Use the
    // observed Set so both the count and all rows sharing the key update.
    if (this.checkTimer === -1 && this.checkedKeys === current && this.checkedList === this.updateList) {
      const count = this.updateList.beginSelectionEdit(current, updateRowKey, key)
      if (count !== undefined) {
        const selected = this.chrome.selectedKeys
        if (!selected.delete(key)) selected.add(key)
        this.chrome.allSelected = selected.size > 0 && selected.size === count
        return
      }
    }
    const keys = new Set(current)
    if (keys.has(key)) keys.delete(key)
    else keys.add(key)
    this.chrome.selectedKeys = keys
  }

  @Monitor('loading', 'chrome.selecting')
  private finishPendingAction(): void {
    if (!this.chrome.selecting) {
      this.cancelPendingSelection()
      return
    }
    if (this.loading || this.checkTimer !== -1) return
    const revision = this.pendingAction
    this.pendingAction = -1
    if (revision === this.chrome.requestRevision && !this.error) this.handleAction()
  }

  private cancelPendingSelection(): void {
    this.pendingAction = -1
    if (this.selectionTimer !== -1) clearTimeout(this.selectionTimer)
    this.selectionTimer = -1
  }

  // Neither Select All nor counting unread targets acquires the download
  // queue's busy state. Scrolling extends the same cursor. Back, edits and a
  // new command must never leave a late selection or a stale dialog behind.
  private deferSelectionAction(list: LibraryChapterUpdateList, resume: () => void): void {
    const revision = this.chrome.requestRevision
    const keys = UIUtils.getTarget(this.chrome.selectedKeys)
    this.selectionTimer = setTimeout((): void => {
      this.selectionTimer = -1
      if (this.chrome.selecting && !this.chrome.busy && this.chrome.requestRevision === revision &&
        UIUtils.getTarget(this.chrome.selectedKeys) === keys && this.updateList === list) resume()
    }, UPDATE_YIELD_MS)
  }

  private selectAll(list: LibraryChapterUpdateList): void {
    const deadline = Date.now() + UPDATE_SLICE_MS
    try {
      do {
        const keys = list.nextSelectionKeys(updateRowKey)
        if (keys !== undefined) {
          this.chrome.selectedKeys = keys
          return
        }
      } while (Date.now() < deadline)
    } catch (error) {
      DiagnosticLogger.exception('library_updates', 'chapter_rows_failed', error as Error)
      return
    }
    this.deferSelectionAction(list, (): void => this.selectAll(list))
  }

  @Monitor('chrome.requestRevision')
  private handleAction(): void {
    this.cancelPendingSelection()
    if (!this.chrome.selecting || this.chrome.busy) return
    // The first page can be visible before the history arrives. A batch
    // command must still operate on the complete, currently eligible set.
    if (this.loading || this.checkTimer !== -1) {
      this.pendingAction = this.chrome.requestRevision
      return
    }
    if (this.chrome.action === 'toggleAll') {
      if (this.chrome.allSelected) this.chrome.selectedKeys = new Set<string>()
      else this.selectAll(this.updateList)
      return
    }
    this.prepareTargets(this.updateList, new LibraryChapterTargets(), this.chrome.action === 'download')
  }

  private prepareTargets(list: LibraryChapterUpdateList, scan: LibraryChapterTargets, downloading: boolean): void {
    const deadline = Date.now() + UPDATE_SLICE_MS
    const keys = UIUtils.getTarget(this.chrome.selectedKeys)
    let selected: ChapterUpdateRow[] | undefined
    try {
      do {
        selected = list.nextSelectedRows(keys, updateRowKey, scan)
      } while (selected === undefined && Date.now() < deadline)
    } catch (error) {
      DiagnosticLogger.exception('library_updates', 'chapter_rows_failed', error as Error)
      return
    }
    if (selected === undefined) {
      this.deferSelectionAction(list, (): void => this.prepareTargets(list, scan, downloading))
    } else if (selected.length > 0) {
      this.filterTargets(list, selected, downloading, 0, [])
    }
  }

  // Publish one exact count. Confirmation still rechecks the current catalog
  // and reading state before committing any changes.
  private filterTargets(list: LibraryChapterUpdateList, selected: ChapterUpdateRow[], downloading: boolean,
    offset: number, targets: ChapterUpdateRow[]): void {
    const deadline = Date.now() + UPDATE_SLICE_MS
    let next = offset
    try {
      do {
        const batch = selected.slice(next, next + 100)
        if (!downloading) this.readerSessionStore?.prepareUpdateChapterStates(batch)
        for (const row of batch) {
          if (downloading ? canDownloadUpdate(row) : !this.readerSessionStore?.isChapterRead(row.comic.id, row.chapterId)) {
            targets.push(row)
          }
        }
        next += batch.length
      } while (next < selected.length && Date.now() < deadline)
    } catch (error) {
      DiagnosticLogger.exception('library_updates', 'chapter_rows_failed', error as Error)
      return
    }
    if (next === selected.length) this.confirmTargets(downloading, targets)
    else this.deferSelectionAction(list, (): void => this.filterTargets(list, selected, downloading, next, targets))
  }

  private confirmTargets(downloading: boolean, targets: ChapterUpdateRow[]): void {
    if (targets.length === 0) {
      this.toast(downloading ? 'manga_detail_no_matching_chapters' : 'manga_detail_no_markable_chapters')
      return
    }
    this.getUIContext().showAlertDialog({ systemMaterial: komaDialogMaterial(), autoCancel: true,
      title: AppStrings.get(downloading ? 'manga_detail_action_download_chapter' : 'chapter_list_menu_mark_read'),
      message: AppStrings.get(downloading ? 'downloads_confirm_chapters' : 'manga_detail_mark_selected_read_confirm')
        .replace('%s', `${targets.length}`),
      primaryButton: { value: AppStrings.get('common_cancel'), action: () => {} },
      secondaryButton: { value: AppStrings.get('common_confirm'), action: () => {
        if (downloading) void this.downloadSelected(targets)
        else void this.markSelectedRead(targets)
      } },
    })
  }

  private toast(key: string, count?: number): void {
    const message = AppStrings.get(key)
    try {
      this.getUIContext().getPromptAction().showToast(komaToastOptions({
        message: count === undefined ? message : message.replace('%s', `${count}`),
      }))
    } catch (_error) {
      // Presentation failure must not turn a committed queue operation into a failed one.
      DiagnosticLogger.warn('library_updates', 'toast_failed', 'reason=unavailable')
    }
  }

  private async markSelectedRead(targets: ChapterUpdateRow[]): Promise<void> {
    if (this.chrome.busy) return
    const reader = this.readerSessionStore
    const libraryRevision = this.libraryRevision
    const readingRevision = this.readerProgressRevision
    const current = (): boolean => this.libraryRevision === libraryRevision &&
      this.readerProgressRevision === readingRevision && this.readerSessionStore === reader
    const mutations: ChapterReadMutation[] = []
    const affected = new Set<string>()
    const live = new Map<Comic, Map<string, string>>()
    const missing = new Set<string>()
    const large = targets.length > 100
    if (large) this.chrome.busy = true
    let changed = 0
    try {
      let deadline = Date.now() + UPDATE_SLICE_MS
      for (let offset = 0; offset < targets.length; offset += 100) {
        const rows = this.libraryStore.chapterUpdateRows(targets.slice(offset, offset + 100), (): boolean => true,
          live, missing)
        reader?.prepareUpdateChapterStates(rows)
        for (const row of rows) {
          if (reader?.isChapterRead(row.comicId, row.chapterId)) continue
          mutations.push({ comicId: row.comic.id, chapterId: row.chapterId, isRead: true })
          affected.add(row.comic.id)
        }
        if (offset + 100 < targets.length && Date.now() >= deadline) {
          await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, UPDATE_YIELD_MS) })
          if (!current()) throw new Error('reader_batch_stale')
          deadline = Date.now() + UPDATE_SLICE_MS
        }
      }
      if (mutations.length === 0) {
        this.toast('manga_detail_no_markable_chapters')
        return
      }
      const result = large ? await reader?.commitSelectedRead(mutations, current) : reader?.commitChapterReadStates(mutations)
      if (result?.committed !== true) {
        this.toast('reader_progress_save_failed')
        return
      }
      changed = result.changedCount
    } catch (error) {
      DiagnosticLogger.exception('library_updates', 'chapter_recheck_failed', error as Error)
      this.toast('reader_progress_save_failed')
      return
    } finally {
      if (large) this.chrome.busy = false
    }
    this.chrome.exitSelection()
    this.onReadingStateChanged(Array.from(affected))
    this.toast('manga_detail_marked_count_read', changed)
  }

  private async downloadSelected(targets: ChapterUpdateRow[]): Promise<void> {
    if (this.chrome.busy) return
    this.chrome.busy = true
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      const root = await ensureKomaContentStorageBase(context)
      const key = komaRuntimeStorageKey(context)
      await OfflineDownloadService.ensureQueueInitialized(root, key)
      const chaptersByComic = new Map<string, string[]>()
      targets.forEach((row: ChapterUpdateRow): void => {
        const ids = chaptersByComic.get(row.comic.id) ?? []
        ids.push(row.chapterId)
        chaptersByComic.set(row.comic.id, ids)
      })
      const queue = new OfflineDownloadQueueStore(root, key)
      const batches: OfflineDownloadChapterBatch[] = []
      chaptersByComic.forEach((chapterIds: string[], comicId: string): void => {
        const comic = this.libraryStore.getComic(comicId)
        if (comic !== undefined) batches.push({ comic, chapterIds })
      })
      const count = queue.requestChapterBatches(batches)
      if (count === 0) {
        this.toast('manga_detail_no_matching_chapters')
        return
      }
      this.chrome.exitSelection()
      this.toast('library_download_enqueued', count)
    } catch (error) {
      DiagnosticLogger.exception('library_updates', 'batch_download_failed', error as Error)
      this.toast('library_download_enqueue_failed')
    } finally {
      this.chrome.busy = false
    }
  }

  @Builder
  private Cover(row: ChapterUpdateRow) {
    Button({ type: ButtonType.Normal }) {
      CachedCoverImage({ uri: row.comic.coverUri ?? '', sourceRuntimeId: row.comic.sourceRuntimeId ?? '',
        sourceImageId: row.comic.remoteResourceId ?? row.comic.id, sourceMangaUrl: row.comic.sourcePath,
        sourceKind: row.comic.sourceKind, remoteServerId: row.comic.remoteServerId ?? '' })
        .width(44).height(60).borderRadius(ThemeConstants.RADIUS_COVER).clip(true)
    }.backgroundColor(Color.Transparent)
      // Match the grouped card's 12vp cover inset on both axes: the group
      // supplies 4vp, and the native row prefix already supplies 8vp at left.
      .margin({ top: ThemeConstants.SPACE_SM, bottom: ThemeConstants.SPACE_SM })
      .onClick(() => {
        if (this.chrome.selecting) this.toggleSelection(row)
        else this.onOpenComic(row.comic.id)
      })
  }

  @Builder
  private UpdateRow(row: ChapterUpdateRow) {
    ConciseListRow({ title: row.comic.title, subtitle: libraryUpdateRowSubtitle(row.comic, row.chapterTitle),
      trailingText: !this.chrome.selecting && this.readerSessionStore?.isChapterRead(row.comic.id, row.chapterId)
        ? AppStrings.get('chapter_list_filter_read') : '', showChevron: false,
      prefixBuilderParam: () => { this.Cover(row) },
      // Pass the live value so the existing row can update its native suffix in place.
      selectionChecked: this.chrome.selecting ? this.chrome.selectedKeys.has(updateRowKey(row)) : undefined,
      action: (): void => {
        if (this.chrome.selecting) this.toggleSelection(row)
        else this.onOpenReader(row.comic.id, row.chapterId)
      },
    })
    .priorityGesture(LongPressGesture({ duration: 350 }).onAction(() => {
      if (!this.chrome.selecting) this.toggleSelection(row)
    }))
  }

  @Builder
  private UpdateReportRow(comic: Comic | undefined, message: string) {
    ConciseListRow({ title: libraryUpdateComicTitle(comic),
      subtitle: libraryUpdateRowSubtitle(comic, this.showingSkipped ? message : libraryUpdateFailureText(message)),
      showChevron: false })
  }

  private async clearNotice(): Promise<void> {
    const opened = this.openedFailures
    const skipped = this.showingSkipped
    const reportAt = opened.reportAt
    if (reportAt === undefined) return
    const store = new LibraryUpdateResultStore(this.getUIContext().getHostContext() as common.UIAbilityContext)
    try {
      await store.dismissNotice(reportAt, skipped)
      if (this.openedFailures === opened && this.showingSkipped === skipped) this.failuresShown = false
      if (this.failures.reportAt !== reportAt) return
      // Keep the outgoing count intact until the row fades, including when the last notice is removed.
      this.getUIContext().animateTo({ duration: 220, curve: Curve.FastOutSlowIn }, (): void => {
        if (skipped) this.clearedSkipAt = reportAt
        else this.clearedFailureAt = reportAt
      })
    } catch (error) {
      DiagnosticLogger.exception('library_updates', 'notice_clear_failed', error as Error)
      this.toast('library_update_clear_failed')
    }
  }

  @Builder
  private FailureSheet() {
    KomaModalScaffold({ title: AppStrings.get(this.showingSkipped ? 'library_update_skipped_details' : 'library_update_failure_details'),
      additionalActions: [{ content: { label: AppStrings.get('common_clear'), icon: $r('sys.symbol.trash'),
        isEnabled: true, action: (): void => { void this.clearNotice() } } }],
      onClose: (): void => { this.failuresShown = false } }) {
      if (this.openedFailures.checkFailureCode !== undefined) {
        ListItem() {
          GroupedListSection({ inModal: true }) {
            ConciseListRow({ title: libraryUpdateFailureText(this.openedFailures.checkFailureCode!),
              showChevron: false })
          }
        }
      } else {
        Repeat<LibraryUpdateComicResult>(this.visibleOpenedResults)
          .each((row: RepeatItem<LibraryUpdateComicResult>) => {
            ListItem() {
              GroupedListSection({ inModal: true }) {
                this.UpdateReportRow(this.libraryStore.getComicSummary(row.item.comicId), row.item.message)
              }
            }
          })
          .key((row: LibraryUpdateComicResult): string => row.comicId)
          .virtualScroll()
      }
    }
  }

  build() {
    if (this.language.effectiveLocale.length > 0 && this.readerProgressRevision >= 0) {
      Column() {
        PullRefreshListScaffold({ controller: this.refreshController, onRefresh: async (): Promise<void> => {
          this.refreshing = true
          try { await this.onRefresh(); this.reload() } finally { this.refreshing = false }
        },
          onReachEnd: (): void => { this.extendList() },
          listSpace: 0, contentBoundarySpacing: UPDATE_SECTION_SPACE,
          bottomPadding: ThemeConstants.SPACE_XL }) {
          if (this.updateState.busy && !this.refreshing) {
            ListItem() {
              Row({ space: ThemeConstants.SPACE_SM }) {
                Text(AppStrings.get('library_updates_checking')).fontColor(ThemeConstants.TEXT_SECONDARY)
              }.padding(ThemeConstants.SPACE_MD)
            }.margin({ bottom: UPDATE_SECTION_SPACE })
          }
          // Keep the reports in the list when selection changes so the pressed row stays in place.
          if (this.clearedFailureAt !== this.failures.reportAt &&
            (this.visibleFailures.length > 0 || this.failures.checkFailureCode !== undefined)) {
            ListItem() {
              GroupedListSection() {
                ConciseListRow({ title: this.visibleFailures.length > 0
                    ? AppStrings.format('library_update_failures_count', this.visibleFailures.length)
                    : AppStrings.get('library_updates_check_failed'),
                  action: (): void => {
                    this.showingSkipped = false
                    this.openedFailures = this.failures
                    this.failuresShown = true
                  } })
              }
            }.margin({ bottom: UPDATE_SECTION_SPACE }).transition(noticeTransition())
          }
          if (this.clearedSkipAt !== this.failures.reportAt && this.visibleSkipped.length > 0) {
            ListItem() {
              GroupedListSection() {
                ConciseListRow({ title: AppStrings.format('library_update_skipped_count', this.visibleSkipped.length),
                  action: (): void => {
                    this.showingSkipped = true
                    this.openedFailures = { reportAt: this.failures.reportAt, results: this.visibleSkipped }
                    this.failuresShown = true
                  } })
              }
            }.margin({ bottom: UPDATE_SECTION_SPACE }).transition(noticeTransition())
          }
          // Refresh updates the saved snapshot in the background. Its activity
          // must not replace either existing rows or the confirmed empty state.
          if (this.displayRows.length === 0) {
            ListItem() {
              if (this.loading || this.visiblePage?.pending) {
                LoadingProgress().width(32).height(32).color(ThemeConstants.BRAND_PRIMARY)
                  .visibility(this.refreshing ? Visibility.Hidden : Visibility.Visible)
              }
              else {
                KomaEmptyState({ icon: $r('sys.symbol.bell'),
                  title: AppStrings.get(this.loadFailed ? 'library_updates_load_failed' :
                    this.chrome.unreadOnly ? 'library_updates_unread_empty' : 'library_updates_empty'),
                  message: this.chrome.unreadOnly && !this.loadFailed ? '' : AppStrings.get('library_updates_empty_hint'),
                  showAction: this.loadFailed, actionLabel: AppStrings.get('common_retry'),
                  action: (): void => { this.listRetry++; this.reload() } })
              }
            }
          } else {
            Repeat<ChapterDisplayRow>(this.displayRows)
              .each((item: RepeatItem<ChapterDisplayRow>) => {
                ListItem() {
                  Column({ space: ThemeConstants.SPACE_XS }) {
                    if (item.item.heading !== undefined) { SectionHeader({ title: item.item.heading }) }
                    GroupedListRowSurface({ first: item.item.heading !== undefined, last: item.item.last }) {
                      // Adjacent ListItems can overlap by a physical pixel
                      // after rounding. Draw the divider on the later surface.
                      if (item.item.heading === undefined) { ListDivider() }
                      this.UpdateRow(item.item.row)
                    }
                  }
                  .width('100%')
                  .alignItems(HorizontalAlign.Start)
                  .padding({ top: item.item.heading !== undefined && item.index > 0 ? UPDATE_SECTION_SPACE : 0 })
                }
              })
              .key((item: ChapterDisplayRow): string => item.key)
              .virtualScroll({ reusable: false })
          }
        }
      }
      .width('100%')
      .height('100%')
      .bindSheet($$this.failuresShown, this.FailureSheet, komaModalSheetOptions({
        height: SheetSize.MEDIUM, detents: [SheetSize.MEDIUM, SheetSize.LARGE], showClose: false,
        enableOutsideInteractive: false, scrollSizeMode: ScrollSizeMode.CONTINUOUS,
      }))
    }
  }
}
