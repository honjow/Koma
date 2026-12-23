import { CachedCoverImage } from '../components/CachedCoverImage'
import { common } from '@kit.AbilityKit'
import { AnimatorResult, ColorMetrics, UIUtils } from '@kit.ArkUI'
import { AppStrings } from '../i18n/AppStrings'
import { Comic, ComicSourceKind } from '../model/ComicModels'
import { LibraryStore } from '../model/LibraryStore'
import { privateLibraryCategoryIds, showLibraryComic, visibleLibraryUpdateResults } from '../model/LibraryPrivacyVisibility'
import { ChapterReadMutation, ReaderSessionStore } from '../model/ReaderSessionStore'
import { OfflineDownloadChapterBatch, OfflineDownloadQueueStore } from '../model/OfflineDownloadQueueStore'
import { OfflineDownloadService } from '../model/OfflineDownloadService'
import { ensureKomaContentStorageBase, komaRuntimeStorageKey } from '../model/KomaContentStorage'
import { LibraryUpdatesChrome } from '../state/LibraryUpdatesChrome'
import { ReadingRecordSurface, ReadingRecordTransition, recordCardId } from '../navigation/ReadingRecordTransition'
import { connectMangaDetailTransition, MangaDetailTransitionState } from '../state/MangaDetailTransitionState'
import { comicTransitionCoverSource } from '../state/MangaDetailTransitionCoverSource'
import { ReaderCardEntry } from '../state/ReaderEntrySurface'
import { appMotion } from '../state/AppMotion'
import { connectLibraryCoverLayout } from '../state/LibraryCoverLayoutState'
import { LibraryGridMotion, removeRetainedKeys } from '../state/LibraryGridMotion'
import { komaToastOptions, komaAlertOptions } from '../theme/KomaPopupOptions'
import { LibraryChapterSelectionCheck, LibraryChapterTargets, LibraryChapterUpdate, LibraryChapterUpdateList, LibraryChapterUpdateRow as ChapterUpdateRow,
  cachedLibraryChapterUpdates, initialLibraryChapterUpdates } from '../model/LibraryChapterUpdates'
import { LibraryUpdateFailureDetails,
  LibraryUpdateResultStore } from '../model/LibraryUpdateResultStore'
import { loadLibraryUpdateNotices } from '../model/LibraryUpdateSettingsStatus'
import { LibraryUpdateComicResult } from '../model/LibraryUpdateService'
import { ChapterDisplayRow, ChapterUpdateGroups, libraryUpdateComicTitle, libraryUpdateFailureText,
  libraryUpdateRowSubtitle, updateRowKey } from '../model/LibraryUpdatePresentation'
import { connectLibraryUpdateState, LibraryUpdateState } from '../state/LibraryUpdateState'
import { connectLanguageState, LanguageState } from '../state/LanguageState'
import { PullRefreshListScaffold } from '../components/PullRefreshListScaffold'
import { PullRefreshController } from '../components/PullRefresh'
import { groupedListRowRadius, GroupedListRowSurface, GroupedListSection, ListDivider, SectionHeader } from '../components/ui/GroupedListSection'
import { ConciseListRow } from '../components/ui/ConciseListRow'
import { KomaEmptyState } from '../components/ui/KomaEmptyState'
import { KomaModalScaffold, komaModalSheetOptions } from '../components/KomaModalScaffold'
import { UpdateChapterCover } from '../components/UpdateChapterCover'
import { ThemeConstants } from '../theme/ThemeConstants'
import { componentColor } from '../theme/OptionalColor'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'

// Preserve PullRefreshListScaffold's space between complete sections. A
// calendar day can have hundreds of rows and must not be one layout task.
const UPDATE_SECTION_SPACE = ThemeConstants.SPACE_SM - 2
// A chain of zero-delay timers ran 62 batches without a single vsync on
// Mate 60 Pro. Both paging and selection must yield to drawing and input.
const UPDATE_YIELD_MS = 1
const UPDATE_SLICE_MS = 3

interface ChapterUpdatePage {
  rows: ChapterDisplayRow[]
  pending: boolean
}

function canDownloadUpdate(row: ChapterUpdateRow): boolean {
  return row.comic.sourceKind !== ComicSourceKind.LOCAL_ARCHIVE && row.comic.sourceKind !== ComicSourceKind.LOCAL_FOLDER
}

function noticeTransition(): TransitionEffect {
  // Fade before the next row reaches the outgoing label.
  return TransitionEffect.asymmetric(TransitionEffect.IDENTITY,
    TransitionEffect.opacity(0).animation({ duration: 85, curve: Curve.EaseOut }))
}

export interface UpdateReportCardParams {
  title: string
  subtitle: string
  open?: () => void
}

// The modal's List owns spacing between independent work cards. A
// partially rounded row would only be valid inside a contiguous group.
@Builder
export function updateReportCard($$: UpdateReportCardParams) {
  GroupedListSection({ inModal: true }) {
    ConciseListRow({ title: $$.title, subtitle: $$.subtitle, showChevron: $$.open !== undefined, action: $$.open })
  }
}

// Selection and action counts differ when chapters are already read,
// downloaded or queued. The title names the destination; this message
// refers only to the chapters the confirmed command will affect.
export function confirmUpdateChapters(ui: UIContext, title: string, download: boolean, count: number,
  confirm: () => void, serverSelection: number = 0): void {
  // A rechecked server selection can contain completed, queued or read
  // chapters. Distinguish the selection in the title from the actionable subset.
  const message = serverSelection > count ?
    AppStrings.format(download ? 'suwayomi_download_subset' : 'suwayomi_read_subset', serverSelection, count) :
    AppStrings.format(download ? 'downloads_confirm_chapters' : 'manga_detail_mark_selected_read_confirm', String(count))
  ui.showAlertDialog(komaAlertOptions({ autoCancel: true, title, message,
    primaryButton: { value: AppStrings.get('common_cancel'), action: () => {} },
    secondaryButton: { value: AppStrings.get('common_confirm'), action: confirm },
  }))
}

// The two providers submit rows and the actual number of preceding notices.
// Sharing the item identities, retained cells and reordering code keeps a deep
// position anchored to a chapter when the unread filter or badges change.
@ObservedV2
export class ChapterUpdateViewport {
  scroller: ListScroller = new ListScroller()
  readonly motion: LibraryGridMotion = new LibraryGridMotion()
  firstVisible: number = 0
  @Trace rows: ChapterDisplayRow[] = []

  publish(ui: UIContext, next: ChapterDisplayRow[], first: number, animate: boolean,
    published?: () => void): void {
    const replace = (): number => {
      this.rows = next
      published?.()
      return first + next.length
    }
    if (!animate) {
      this.motion.cancelReorder()
      replace()
      return
    }
    this.motion.reorder(ui, {
      scroller: this.scroller,
      itemCount: this.rows.length === 0 ? 0 : first + this.rows.length,
      motion: connectLibraryCoverLayout().layoutMotion,
      comicIdAt: (index: number): string | undefined => this.rows[index - first]?.key,
      removeRetained: removeRetainedKeys(next, (item: ChapterDisplayRow): string => item.key, first),
    }, Math.max(first, this.firstVisible), replace)
  }
}

@ComponentV2
export struct ChapterUpdateList {
  @Require @Param chrome: LibraryUpdatesChrome
  @Require @Param viewport: ChapterUpdateViewport
  @Require @Param rowStart: number
  @Param controller: PullRefreshController = new PullRefreshController()
  @Local private detailTransition: MangaDetailTransitionState = connectMangaDetailTransition()
  @Event onRefresh: () => Promise<void> = async () => {}
  @Event onReachEnd: () => void = () => {}
  @Event onOpen: (line: ChapterDisplayRow, cover: boolean) => void = () => {}
  @Event onSelect: (row: ChapterUpdateRow) => void = () => {}
  @BuilderParam @Require notices: () => void
  @BuilderParam @Require empty: () => void
  @BuilderParam footer?: () => void

  build() {
    PullRefreshListScaffold({ controller: this.controller, onRefresh: (): Promise<void> => this.onRefresh(),
      scroller: this.viewport.scroller,
      onScrollIndex: (start: number): void => { this.viewport.firstVisible = start },
      onReachEnd: (): void => { this.onReachEnd() },
      listSpace: 0, contentBoundarySpacing: UPDATE_SECTION_SPACE,
      bottomPadding: ThemeConstants.SPACE_XL }) {
      this.notices()
      if (this.viewport.rows.length === 0) {
        this.empty()
      } else {
        Repeat<ChapterDisplayRow>(this.viewport.rows)
          .each((item: RepeatItem<ChapterDisplayRow>) => {
            ListItem() {
              if (item.item.heading !== undefined) {
                SectionHeader({ title: item.item.heading })
                  .padding({ top: item.index > 0 ? UPDATE_SECTION_SPACE : 0, bottom: ThemeConstants.SPACE_XS })
              } else if (item.item.row !== undefined) {
                GroupedListRowSurface({ first: item.item.first === true, last: item.item.last === true }) {
                  // Adjacent ListItems can overlap by a physical pixel
                  // after rounding. Draw the divider on the later surface.
                  if (!item.item.first) { ListDivider() }
                  ChapterUpdateCard({
                    row: item.item.row!, read: item.item.read === true, chrome: this.chrome,
                    coverId: recordCardId(this.chrome.transitionSurfaceId, item.item.key) + '-cover',
                    onOpen: (cover: boolean): void => { this.onOpen(item.item, cover) },
                    toggleSelection: (row: ChapterUpdateRow): void => { this.onSelect(row) },
                  })
                }
              }
            }
            .id(recordCardId(this.chrome.transitionSurfaceId, item.item.key))
            .opacity(this.detailTransition.hidesSource(recordCardId(this.chrome.transitionSurfaceId,
              item.item.key)) ? 0 : 1)
            .attributeModifier(this.viewport.motion.item(this.viewport.scroller, this.rowStart + item.index))
            .zIndex(this.viewport.motion.itemZIndex(this.viewport.scroller, this.rowStart + item.index))
          })
          .key((item: ChapterDisplayRow): string => item.key)
          .virtualScroll({ reusable: false })
      }
      if (this.footer) { this.footer() }
    }
  }
}

@ComponentV2
export struct LibraryUpdatesPage {
  @Param @Require libraryStore: LibraryStore
  @Param @Require chrome: LibraryUpdatesChrome
  @Param libraryRevision: number = 0
  @Param readerSessionStore?: ReaderSessionStore = undefined
  @Param readerProgressRevision: number = 0
  @Event onOpenReader: (comicId: string, chapterId: string, entry: ReaderCardEntry) => void = () => {}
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
  @Local private viewport: ChapterUpdateViewport = new ChapterUpdateViewport()
  private renderedList?: LibraryChapterUpdateList
  private renderedRevision: number = -1
  private pageTimer: number = -1
  private failedPage?: LibraryChapterUpdateList
  private loadRevision: number = 0
  private pendingAction: number = -1
  private selectionTimer: number = -1
  private checkTimer: number = -1
  private checkedList?: LibraryChapterUpdateList
  private checkedKeys?: Set<string>

  aboutToAppear(): void {
    this.viewport.scroller = this.chrome.scroller
    this.reload()
    this.resumePage()
    this.displayPage()
  }
  aboutToDisappear(): void {
    this.viewport.motion.reset()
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
    void loadLibraryUpdateNotices(store).then((failures: LibraryUpdateFailureDetails): void => {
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
  private get showFailureNotice(): boolean {
    return this.clearedFailureAt !== this.failures.reportAt &&
      (this.visibleFailures.length > 0 || this.failures.checkFailureCode !== undefined)
  }

  @Computed
  private get showSkippedNotice(): boolean {
    return this.clearedSkipAt !== this.failures.reportAt && this.visibleSkipped.length > 0
  }

  @Computed
  private get rowStart(): number {
    // PullRefreshListScaffold has one leading reserve. Reports own their
    // existing transition and never participate in chapter reordering.
    return 1 + (this.updateState.busy && !this.refreshing ? 1 : 0) +
      (this.showFailureNotice ? 1 : 0) + (this.showSkippedNotice ? 1 : 0)
  }

  @Monitor('displayRows')
  private displayPage(): void {
    const list = this.updateList
    const next = UIUtils.getTarget(this.displayRows)
    const first = this.rowStart
    const replace = this.renderedRevision !== this.libraryRevision || this.renderedList === list ||
      this.loading || this.loadFailed
    // Don't collapse a deep list into its first preparation slice while
    // changing filters or rebuilding the badges after a read.
    if (!replace && this.visiblePage?.pending) {
      this.viewport.motion.cancelReorder()
      return
    }
    this.viewport.publish(this.getUIContext(), next, first, !replace && !this.chrome.covered, (): void => {
      this.renderedList = list
      this.renderedRevision = this.libraryRevision
    })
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

  private openRecord(item: ChapterDisplayRow, cover: boolean): void {
    const row = item.row
    if (!row || this.chrome.selecting) return
    const key = item.key
    const comicId = row.comic.id
    const chapterId = row.chapterId
    const current = (): ReadingRecordSurface | undefined => {
      if (this.chrome.selecting || this.failuresShown) return undefined
      const comic = this.libraryStore.getComicSummary(comicId)
      if (!comic || !showLibraryComic(comic, this.privateCategoryIds)) return undefined
      // The unread filter can remove a row before its virtual slot is recycled.
      const match = UIUtils.getTarget(this.displayRows).find((it: ChapterDisplayRow): boolean =>
        it.key === key && it.row?.comic.id === comicId && it.row.chapterId === chapterId)
      return match ? { record: match, radius: groupedListRowRadius(!!match.first, !!match.last) } : undefined
    }
    const transition = new ReadingRecordTransition(this.getUIContext(), this.chrome.transitionSurfaceId, key, current)
    if (cover) {
      const navigate = (): void => this.onOpenComic(comicId)
      if (comicId.startsWith('mihon:')) navigate()
      else {
        const source = comicTransitionCoverSource(row.comic, 320)
        source.uri = row.comic.coverUri ?? ''
        transition.detail(source, navigate)
      }
    } else this.onOpenReader(comicId, chapterId, transition.reader(this.chrome))
  }

  private toggleSelection(row: ChapterUpdateRow): void {
    if (this.chrome.busy) return
    // An in-flight scan must not continue against a set edited in place.
    if (this.selectionTimer !== -1 || this.chrome.action !== 'download') this.cancelPendingSelection()
    if (!this.chrome.selecting) {
      this.chrome.enterSelection(updateRowKey(row), this.getUIContext())
      return
    }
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
    confirmUpdateChapters(this.getUIContext(),
      AppStrings.get(downloading ? 'manga_detail_action_download_chapter' : 'chapter_list_menu_mark_read'),
      downloading, targets.length, (): void => {
        if (downloading) void this.downloadSelected(targets)
        else void this.markSelectedRead(targets)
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
    this.chrome.exitSelection(this.getUIContext())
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
      this.chrome.exitSelection(this.getUIContext())
      this.toast('library_download_enqueued', count)
    } catch (error) {
      DiagnosticLogger.exception('library_updates', 'batch_download_failed', error as Error)
      this.toast('library_download_enqueue_failed')
    } finally {
      this.chrome.busy = false
    }
  }

  @Builder
  private UpdateReportRow(comic: Comic | undefined, message: string) {
    updateReportCard({ title: libraryUpdateComicTitle(comic),
      subtitle: libraryUpdateRowSubtitle(comic, this.showingSkipped ? message : libraryUpdateFailureText(message)) })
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
      this.getUIContext().animateTo({ duration: 220, curve: Curve.FastOutSlowIn }, (): void => {
        // After await, mark the V2 layout change inside this animation. Leave the
        // report intact so the fading row still shows its original count.
        UIUtils.applySync((): void => {
          if (skipped) this.clearedSkipAt = reportAt
          else this.clearedFailureAt = reportAt
        })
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
              this.UpdateReportRow(this.libraryStore.getComicSummary(row.item.comicId), row.item.message)
            }
          })
          .key((row: LibraryUpdateComicResult): string => row.comicId)
          .virtualScroll()
      }
    }
  }

  @Builder
  private Notices() {
    if (this.updateState.busy && !this.refreshing) {
      ListItem() {
        Row({ space: ThemeConstants.SPACE_SM }) {
          Text(AppStrings.get('library_updates_checking')).fontColor(ThemeConstants.TEXT_SECONDARY)
        }.padding(ThemeConstants.SPACE_MD)
      }.margin({ bottom: UPDATE_SECTION_SPACE })
    }
    // Keep the reports in the list when selection changes so the pressed row stays in place.
    if (this.showFailureNotice) {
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
    if (this.showSkippedNotice) {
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
  }

  @Builder
  private Empty() {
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
  }

  build() {
    if (this.language.effectiveLocale.length > 0 && this.readerProgressRevision >= 0) {
      Column() {
        ChapterUpdateList({
          chrome: this.chrome, viewport: this.viewport, rowStart: this.rowStart, controller: this.refreshController,
          onRefresh: async (): Promise<void> => {
            this.refreshing = true
            try { await this.onRefresh(); this.reload() } finally { this.refreshing = false }
          },
          onReachEnd: (): void => { this.extendList() },
          onOpen: (line: ChapterDisplayRow, cover: boolean): void => { this.openRecord(line, cover) },
          onSelect: (row: ChapterUpdateRow): void => { this.toggleSelection(row) },
          notices: (): void => { this.Notices() },
          empty: (): void => { this.Empty() },
        })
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

// A retained chapter can change its title, cover or read state. Bind
// current values to the native row instead of capturing the first snapshot.
@ComponentV2
struct ChapterUpdateCard {
  @Param @Require row: ChapterUpdateRow
  @Param @Require chrome: LibraryUpdatesChrome
  @Param read: boolean = false
  @Param @Require coverId: string
  @Event onOpen: (cover: boolean) => void = () => {}
  @Event toggleSelection: (row: ChapterUpdateRow) => void = () => {}
  @Local private readAlpha: number = 0
  private fade?: AnimatorResult

  aboutToAppear(): void {
    this.readAlpha = this.read ? 1 : 0
  }

  aboutToDisappear(): void {
    this.cancelFade()
  }

  private cancelFade(): void {
    const fade = this.fade
    this.fade = undefined
    fade?.cancel()
  }

  // HDS applies its newly mounted SuffixText color immediately even inside
  // animateTo. Drive only that label's alpha, keeping native title width,
  // accessibility and insets. Initial display and scrolling never start it.
  @Monitor('read')
  private changeBadge(): void {
    this.cancelFade()
    const end = this.read ? 1 : 0
    if (this.readAlpha === end || this.chrome.selecting || connectLibraryCoverLayout().layoutMotion === 'off') {
      this.readAlpha = end
      return
    }
    const fade = this.getUIContext().createAnimator({
      duration: appMotion().duration(160), easing: 'ease-out', delay: 0, fill: 'forwards',
      direction: 'normal', iterations: 1, begin: this.readAlpha, end,
    })
    this.fade = fade
    fade.onFrame = (alpha: number): void => {
      if (this.fade === fade) this.readAlpha = alpha
    }
    fade.onFinish = (): void => {
      if (this.fade !== fade) return
      this.fade = undefined
      this.readAlpha = end
    }
    fade.play()
  }

  private badgeColor(): ResourceColor | undefined {
    if (this.readAlpha >= 1) return undefined
    if (this.readAlpha <= 0) return Color.Transparent
    const color = componentColor($r('sys.color.font_secondary'), this.getUIContext())
    return ColorMetrics.rgba(color.red, color.green, color.blue, this.readAlpha * color.alpha / 255).color
  }

  @Builder
  private Cover() {
    UpdateChapterCover({ uri: this.row.comic.coverUri ?? '', runtimeId: this.row.comic.sourceRuntimeId ?? '',
      imageId: this.row.comic.remoteResourceId ?? this.row.comic.id, path: this.row.comic.sourcePath,
      kind: this.row.comic.sourceKind, serverId: this.row.comic.remoteServerId ?? '', coverId: this.coverId,
      onOpen: (): void => {
        if (this.chrome.selecting) this.toggleSelection(this.row)
        else this.onOpen(true)
      } })
  }

  build() {
    ConciseListRow({ title: this.row.comic.title,
      subtitle: libraryUpdateRowSubtitle(this.row.comic, this.row.chapterTitle),
      trailingText: this.read || this.readAlpha > 0
        ? AppStrings.get('chapter_list_filter_read') : '', showChevron: false,
      trailingTextColor: this.badgeColor(),
      prefixBuilderParam: () => { this.Cover() },
      selectionReplacesText: true,
      selectionChecked: this.chrome.selectionControls.visible ?
        this.chrome.selectionControls.checked(updateRowKey(this.row), this.chrome.selectedKeys) : undefined,
      action: (): void => {
        if (this.chrome.selecting) this.toggleSelection(this.row)
        else this.onOpen(false)
      },
    })
    .priorityGesture(LongPressGesture({ duration: 350 }).onAction(() => {
      if (!this.chrome.selecting) this.toggleSelection(this.row)
    }))
  }
}
