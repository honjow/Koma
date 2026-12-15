import { DOWNLOAD_CBZ_INSUFFICIENT_SPACE, listLooseDownloadChapters } from '../model/OfflineDownloadCbz'
import { ChapterArchiveActions, chapterArchiveFailureText } from '../model/ChapterArchiveExport'
import { komaMenuOptions, komaToastOptions, komaDialogMaterial } from '../theme/KomaPopupOptions'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { common } from '@kit.AbilityKit'
import { SymbolGlyphModifier, UIUtils } from '@kit.ArkUI'
import { appMotion } from '../state/AppMotion'
import { connectLibraryCoverLayout } from '../state/LibraryCoverLayoutState'
import { LibraryGridMotion } from '../state/LibraryGridMotion'
import { CachedCoverImage } from '../components/CachedCoverImage'
import { SecondaryListScaffold } from '../components/SecondaryListScaffold'
import { KomaActionButton } from '../components/ui/KomaActionButton'
import { KomaEmptyState } from '../components/ui/KomaEmptyState'
import { KomaIconButton } from '../components/ui/KomaIconButton'
import { KomaMenuChip } from '../components/ui/KomaMenuChip'
import { SectionHeader } from '../components/ui/GroupedListSection'
import { LIST_DISCLOSURE_MS, ListDisclosureContent, ListDisclosureMotion } from '../components/ui/ListDisclosureContent'
import { ThemeConstants } from '../theme/ThemeConstants'
import { LibraryStore } from '../model/LibraryStore'
import { downloadBlockedReason, OfflineDownloadService, OfflineDownloadWaitReason, publicSourceWorkUri } from '../model/OfflineDownloadService'
import { DownloadsChrome } from '../state/DownloadsChrome'
import { connectDownloadCbzConversionQueue, DownloadCbzConversionQueue } from '../state/DownloadCbzConversionQueue'
import { connectLayoutSafeArea, LayoutSafeAreaState } from '../state/LayoutSafeAreaState'
import { appSourceRuntimeRegistry, sourceDisplayName } from '../sourceRuntime/SourceRuntimeAppRegistry'
import { sourceRuntimeEntryEnabled } from '../sourceRuntime/SourceRuntimeRegistry'
import { Chapter, Comic } from '../model/ComicModels'
import { OfflineDownloadPageProgress, OfflineDownloadRuntime } from '../model/OfflineDownloadRuntime'
import {
  OfflineDownloadManifestValidation,
  OfflineDownloadedChapterStatus,
  OfflineDownloadStatus,
  OfflineDownloadStore,
} from '../model/OfflineDownloadStore'
import { validateStoredDownloadManifestAsync } from '../model/OfflineDownloadManifestWorker'
import {
  DEFAULT_OFFLINE_DOWNLOAD_QUEUE_PREFERENCES,
  hasOfflineDownloadSourceIdentity,
  OfflineDownloadQueueEntry,
  OfflineDownloadQueuePreferences,
  OfflineDownloadQueueRecoverySummary,
  OfflineDownloadQueueSnapshot,
  OfflineDownloadQueueSummary,
  OfflineDownloadQueueStore,
  OfflineDownloadTaskId,
  summarizeOfflineDownloadQueue,
  isOfflineDownloadTaskPending,
  isOfflineDownloadTaskRetryable,
  offlineDownloadTaskKey,
} from '../model/OfflineDownloadQueueStore'
import {
  ensureKomaContentStorageBase,
  komaContentStorageBase,
  komaRuntimeStorageKey,
} from '../model/KomaContentStorage'
import { AppStrings } from '../i18n/AppStrings'
import { connectLanguageState, LanguageState } from '../state/LanguageState'
import { RouterHelper, SourcePackageManagerRouteParam } from '../common/RouterHelper'
import { RouteName } from '../common/Constants'
import { SourceCatalogPageChrome } from '../state/SourceCatalogPageChrome'
import { WorkArchiveSheet } from '../components/WorkArchiveSheet'
import { komaModalSheetOptions } from '../components/KomaModalScaffold'

function s(name: string): string {
  return AppStrings.get(name)
}

const DOWNLOAD_LIST_TRANSITION_MS: number = 220
const DOWNLOAD_CARD_COVER_INSET: number = ThemeConstants.SPACE_SM
const DOWNLOAD_PRESENTED_COVER_LIMIT: number = 128
const CBZ_CONVERSION_PROGRESS_HEIGHT: number = 3
// The shortest chapter row still has its status icon and two vertical insets.
const DOWNLOAD_DISCLOSURE_MIN_ROW_HEIGHT: number = ThemeConstants.FONT_SIZE_H3 + 2 * ThemeConstants.SPACE_MD

function filterRowTransition(): TransitionEffect {
  // A removed row must release its pixels before another row appears in the same slot.
  return TransitionEffect.asymmetric(TransitionEffect.OPACITY, TransitionEffect.IDENTITY)
}

enum DownloadQueueFilter {
  ALL = 'all',
  QUEUED = 'queued',
  DOWNLOADING = 'downloading',
  FAILED = 'failed',
  BLOCKED = 'blocked',
  DOWNLOADED = 'downloaded',
}

interface DownloadComicGroup {
  comicId: string
  title: string
  entries: OfflineDownloadQueueEntry[]
}

enum DownloadListRowKind {
  SECTION,
  GROUP,
  CHAPTER,
}

interface DownloadListRow {
  key: string
  kind: DownloadListRowKind
  completed: boolean
  first: boolean
  last: boolean
  group?: DownloadComicGroup
  chapterKey?: string
  chapterEntry?: OfflineDownloadQueueEntry
  disclosureRows?: DownloadListRow[]
}

interface DownloadMenuAction {
  titleKey: string
  action: () => void
  enabled?: boolean
}

interface DownloadMenuSnapshot {
  request: number
  actions: DownloadMenuAction[]
}

@ObservedV2
class DownloadChapterRowState {
  @Trace downloaded: number = 0
  @Trace entry?: OfflineDownloadQueueEntry = undefined
}

@ComponentV2
struct DownloadCardCover {
  @Param comicId: string = ''
  @Param comic?: Comic = undefined
  @Param completed: boolean = false
  @Param wasPresented: (key: string) => boolean = (_key: string): boolean => false
  @Event onPresented: (key: string) => void = (_key: string): void => {}

  @Builder
  private Cover(key: string) {
    CachedCoverImage({
      uri: this.comic?.coverUri ?? '',
      coverOwnerId: this.comicId,
      downloadedComicId: this.completed ? this.comicId : '',
      objectFit: ImageFit.Cover,
      sourceRuntimeId: this.comic?.sourceRuntimeId ?? '',
      sourceImageId: this.comic?.remoteResourceId ?? this.comicId,
      sourceKind: this.comic?.sourceKind,
      remoteServerId: this.comic?.remoteServerId ?? '',
      sourceMangaUrl: this.comic?.sourcePath ?? '',
      decodeMaxEdge: 192,
      immediateAppearance: this.wasPresented(key),
      onReady: (): void => { this.onPresented(key) },
    })
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      SymbolGlyph($r('sys.symbol.book'))
        .fontSize(ThemeConstants.FONT_SIZE_H2)
        .fontColor([ThemeConstants.TEXT_TERTIARY])
      if (this.completed || (this.comic?.coverUri ?? '').length > 0) {
        this.Cover(`${this.completed}:${this.comicId}:${this.comic?.coverUri ?? ''}`)
      }
    }
    .width(ThemeConstants.LIST_COVER_WIDTH + ThemeConstants.SPACE_MD)
    .height(ThemeConstants.LIST_COVER_HEIGHT + ThemeConstants.SPACE_LG)
    // Both cards use equal top, left, and bottom insets for the cover.
    .borderRadius(ThemeConstants.RADIUS_CARD - DOWNLOAD_CARD_COVER_INSET)
    .clip(true)
    .backgroundColor(ThemeConstants.COVER_PLACEHOLDER)
  }
}

@ComponentV2
export struct DownloadsPage {
  @Param libraryStore?: LibraryStore = undefined
  @Param chrome: DownloadsChrome = new DownloadsChrome()
  @Local private expandedGroups: Set<string> = new Set<string>()
  @Local private collapsedSections: Set<string> = new Set<string>()
  @Local private disclosure: ListDisclosureMotion = new ListDisclosureMotion(DOWNLOAD_DISCLOSURE_MIN_ROW_HEIGHT)
  private readonly presentedCovers: Set<string> = new Set<string>()
  @Local private archiveShown: boolean = false
  @Local private archiveGroup?: DownloadComicGroup = undefined
  @Local private selection: Set<string> = new Set<string>()
  @Local private waitReason: OfflineDownloadWaitReason | undefined = undefined
  @Local private languageState: LanguageState = connectLanguageState()
  @Local private entries: OfflineDownloadQueueEntry[] = []
  @Local private preferences: OfflineDownloadQueuePreferences = {
    foregroundConcurrencyLimit: DEFAULT_OFFLINE_DOWNLOAD_QUEUE_PREFERENCES.foregroundConcurrencyLimit,
    isPaused: DEFAULT_OFFLINE_DOWNLOAD_QUEUE_PREFERENCES.isPaused,
    wifiOnly: DEFAULT_OFFLINE_DOWNLOAD_QUEUE_PREFERENCES.wifiOnly,
  }
  @Local private busyKey: string = ''
  @Local private filter: DownloadQueueFilter = DownloadQueueFilter.ALL
  @Local private recoveryText: string = ''
  @Local private actionMenuKey: string = ''
  @Local private downloadMenuSnapshots: Map<string, DownloadMenuSnapshot> = new Map<string, DownloadMenuSnapshot>()
  @Local private cbzQueue: DownloadCbzConversionQueue = connectDownloadCbzConversionQueue()
  @Local private safeArea: LayoutSafeAreaState = connectLayoutSafeArea()
  @Local private cbzStatusHeight: number = 0
  private actionMenuRequest: number = 0
  private unsubscribeQueue: (() => void) | undefined = undefined
  private queueVisible: boolean = false
  private openDownloadRequest: number = 0
  private queueRefreshTimer: number = -1
  private pendingDeletes: number = 0
  private readonly scroller: ListScroller = new ListScroller()
  private readonly rowMotion: LibraryGridMotion = new LibraryGridMotion()
  private firstVisible: number = 0
  private projectedEntries: OfflineDownloadQueueEntry[] = []
  private queueScrolling: boolean = false
  private queueRefreshPending: boolean = false
  private fullQueueRefreshPending: boolean = false
  private readonly pendingQueueTasks = new Map<string, OfflineDownloadTaskId>()
  private readonly queueRowIndexes = new Map<string, number>()
  private readonly chapterRows = new Map<string, DownloadChapterRowState>()
  @Event onOpenReader: (comicId: string, chapterId: string, validation?: OfflineDownloadManifestValidation) => void =
    (_comicId: string, _chapterId: string) => {}

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  private queueStore(): OfflineDownloadQueueStore {
    const context = this.context()
    return new OfflineDownloadQueueStore(komaContentStorageBase(context), komaRuntimeStorageKey(context))
  }

  private async initializeQueue(): Promise<void> {
    try {
      const context = this.context()
      const storageBase = await ensureKomaContentStorageBase(context)
      await OfflineDownloadService.ensureQueueInitialized(storageBase, komaRuntimeStorageKey(context))
      if (this.queueVisible) {
        this.loadQueue()
      }
    } catch (error) {
      const e = error as Error
      DiagnosticLogger.warn('downloads_page', 'deferred_reconcile_failed', DiagnosticLogger.errorSummary(e))
    } finally {
      if (this.busyKey === 'initialize') {
        this.busyKey = ''
        this.syncChrome()
      }
    }
  }

  private loadQueue(afterRemoval: boolean = false): void {
    try {
      this.clearQueueRefresh()
      const store = this.queueStore()
      const snapshot: OfflineDownloadQueueSnapshot = store.loadSnapshot()
      const currentKeys = new Set<string>()
      this.queueRowIndexes.clear()
      for (let index = 0; index < snapshot.entries.length; index += 1) {
        const entry = snapshot.entries[index]
        const key = this.rowKey(entry)
        currentKeys.add(key)
        this.queueRowIndexes.set(key, index)
        this.updateQueueRow(key, entry)
      }
      for (const key of this.chapterRows.keys()) {
        if (!currentKeys.has(key)) this.chapterRows.delete(key)
      }
      const entries = snapshot.entries.map((entry: OfflineDownloadQueueEntry): OfflineDownloadQueueEntry =>
        this.chapterRows.get(this.rowKey(entry))?.entry ?? entry)
      this.preferences = snapshot.preferences
      this.waitReason = downloadBlockedReason(snapshot.preferences)
      if (entries.length !== this.projectedEntries.length ||
        entries.some((entry: OfflineDownloadQueueEntry, index: number): boolean => entry !== this.projectedEntries[index])) {
        const removing = afterRemoval && entries.length < this.projectedEntries.length
        this.projectedEntries = entries
        if (removing && this.queueVisible && !this.queueScrolling) {
          this.showRemainingDownloads(entries)
          return
        }
        this.entries = entries
      }
      this.syncChrome()
    } catch (_error) {
      DiagnosticLogger.warn('downloads_page', 'load_queue_failed', '[Downloads] step=load_queue_failed code=queue_read_failed')
    }
  }

  private showRemainingDownloads(entries: OfflineDownloadQueueEntry[]): void {
    const motion = connectLibraryCoverLayout().layoutMotion
    const publish = (): void => {
      if (this.projectedEntries !== entries) return
      this.entries = entries
      this.syncChrome()
    }
    if (motion === 'off') {
      publish()
      return
    }
    if (!entries.some((entry: OfflineDownloadQueueEntry): boolean => this.matchesFilter(entry, this.filter))) {
      this.getUIContext().animateTo({ duration: appMotion().duration(DOWNLOAD_LIST_TRANSITION_MS),
        curve: Curve.FastOutSlowIn }, (): void => { UIUtils.applySync(publish) })
      return
    }
    // A newly visible work can reuse the removed header. Only rows that
    // still have the same key may inherit a measured origin.
    this.rowMotion.reorder(this.getUIContext(), {
      scroller: this.scroller,
      listGroup: (): number => this.busyKey === 'rescan' ? 3 : 2,
      itemCount: this.downloadListRows.length,
      motion,
      comicIdAt: (index: number): string | undefined => this.downloadListRows[index]?.key,
    }, this.firstVisible, (): number => {
      UIUtils.applySync(publish)
      return this.downloadListRows.length
    })
  }

  private updateQueueRow(key: string, entry: OfflineDownloadQueueEntry): OfflineDownloadQueueEntry {
    const row = this.chapterRowState(key)
    if (row.entry === undefined || JSON.stringify(row.entry) !== JSON.stringify(entry)) row.entry = entry
    row.downloaded = entry.status === OfflineDownloadStatus.DOWNLOADING
      ? OfflineDownloadRuntime.pageProgress(this.context().filesDir, entry.comicId, entry.chapterId)
        ?? entry.downloadedPageCount : entry.downloadedPageCount
    return row.entry ?? entry
  }

  private refreshQueueTasks(): void {
    const keys = Array.from(this.pendingQueueTasks.values())
    if (this.fullQueueRefreshPending) { this.loadQueue(); return }
    this.clearQueueRefresh()
    if (keys.length === 0) return
    try {
      const rows = this.queueStore().loadTasks(keys)
      if (rows.length !== keys.length) { this.loadQueue(); return }
      let next: OfflineDownloadQueueEntry[] | undefined
      for (const entry of rows) {
        const key = this.rowKey(entry)
        const index = this.queueRowIndexes.get(key)
        if (index === undefined) { this.loadQueue(); return }
        const row = this.updateQueueRow(key, entry)
        if (row === this.projectedEntries[index]) continue
        next = next ?? this.projectedEntries.slice()
        next[index] = row
      }
      if (next !== undefined) {
        this.projectedEntries = next
        this.entries = next
        this.syncChrome()
      }
    } catch (_error) { this.loadQueue() }
  }

  private clearQueueRefresh(): void {
    if (this.queueRefreshTimer >= 0) clearTimeout(this.queueRefreshTimer)
    this.queueRefreshTimer = -1
    this.queueRefreshPending = false
    this.fullQueueRefreshPending = false
    this.pendingQueueTasks.clear()
  }

  private rowKey(entry: OfflineDownloadQueueEntry): string {
    return offlineDownloadTaskKey(entry)
  }

  private chapterArchives: ChapterArchiveActions = new ChapterArchiveActions()
  @Local private chapterExportBusy: boolean = false

  private async exportChapter(key: string, share: boolean): Promise<void> {
    const entry = this.entryForKey(key)
    if (entry === undefined || this.chapterExportBusy) return
    if (this.cbzQueue.isConverting(entry.comicId, entry.chapterId)) {
      this.showToast(s('downloads_convert_cbz_export_wait'))
      return
    }
    this.chapterExportBusy = true
    try {
      await this.chapterArchives.perform(this.context(), entry.comicId, entry.chapterId,
        entry.comicTitle ?? this.libraryStore?.getComic(entry.comicId)?.title ?? '', entry.chapterTitle ?? entry.chapterId,
        share, () => this.queueVisible)
    } catch (error) {
      DiagnosticLogger.exception('downloads', 'archive_export_failed', error as Error)
      if (this.queueVisible) this.showToast(chapterArchiveFailureText(error as Error))
    } finally { this.chapterExportBusy = false }
  }

  private confirmConvertChapter(key: string): void {
    const entry = this.entryForKey(key)
    if (entry === undefined || !this.canRead(entry) || this.cbzQueue.isScheduled(this.context(), entry.comicId, entry.chapterId)) return
    const title = entry.comicTitle ?? this.libraryStore?.getComic(entry.comicId)?.title ?? this.rowTitle(entry)
    this.confirmConvertDownloads(entry.comicId, title, [entry.chapterId], false)
  }

  private confirmConvertDownloads(comicId: string, title: string, chapterIds: string[], group: boolean): void {
    if (chapterIds.length === 0) return
    this.getUIContext().showAlertDialog({
      systemMaterial: komaDialogMaterial(), title: s(group ? 'downloads_convert_cbz_group' : 'downloads_convert_cbz'),
      message: group ? s('downloads_convert_cbz_group_confirm').replace('%s', String(chapterIds.length)) :
        s('downloads_convert_cbz_confirm'),
      autoCancel: true,
      primaryButton: { value: s('common_cancel'), action: () => {} },
      secondaryButton: { value: s('common_confirm'), action: () => {
        this.closeActionMenu()
        const accepted = this.cbzQueue.enqueue(this.context(), comicId, title, chapterIds)
        this.showToast(accepted > 0 ? s('downloads_convert_cbz_queued').replace('%s', String(accepted)) :
          s('downloads_convert_cbz_already_queued'))
      } },
    })
  }

  private entryForKey(key: string): OfflineDownloadQueueEntry | undefined {
    return this.chapterRows.get(key)?.entry
  }

  private displayedChapterEntry(row: DownloadListRow): OfflineDownloadQueueEntry {
    // ArkUI can update a mounted row while the queue is removing its key.
    // Finish its render from the projected entry, while actions use the live queue.
    return this.entryForKey(row.chapterKey!) ?? row.chapterEntry!
  }

  private canShowChapterActions(key: string): boolean {
    const entry = this.entryForKey(key)
    return entry !== undefined && !entry.canceling
  }

  private moveDownload(key: string, toTop: boolean, wholeComic: boolean): void {
    const entry = this.entryForKey(key)
    if (entry === undefined) return
    try {
      this.queueStore().move(entry.comicId, entry.chapterId, toTop, wholeComic)
      this.loadQueue()
    } catch (error) {
      DiagnosticLogger.exception('downloads', 'queue_reorder_failed', error as Error)
      this.showToast(s('downloads_reorder_failed'))
    }
  }

  private visibleEntries(): OfflineDownloadQueueEntry[] {
    return this.entries.filter((entry: OfflineDownloadQueueEntry): boolean => this.matchesFilter(entry, this.filter))
  }

  @Computed
  private get visibleEntryList(): OfflineDownloadQueueEntry[] {
    return this.visibleEntries()
  }

  private matchesFilter(entry: OfflineDownloadQueueEntry, filter: DownloadQueueFilter): boolean {
    if (filter === DownloadQueueFilter.ALL) {
      return true
    }
    if (filter === DownloadQueueFilter.FAILED) {
      return entry.status === OfflineDownloadStatus.FAILED ||
        (entry.status === OfflineDownloadStatus.PARTIAL && !isOfflineDownloadTaskPending(entry))
    }
    if (filter === DownloadQueueFilter.DOWNLOADED) {
      return entry.status === OfflineDownloadStatus.DOWNLOADED
    }
    if (filter === DownloadQueueFilter.BLOCKED) {
      return entry.status === OfflineDownloadStatus.BLOCKED
    }
    if (filter === DownloadQueueFilter.DOWNLOADING) {
      return entry.status === OfflineDownloadStatus.DOWNLOADING
    }
    return isOfflineDownloadTaskPending(entry) && entry.status !== OfflineDownloadStatus.DOWNLOADING
  }

  private shouldShowFilter(filter: DownloadQueueFilter): boolean {
    return filter === DownloadQueueFilter.ALL || filter === this.filter ||
      this.entries.some((entry: OfflineDownloadQueueEntry): boolean => this.matchesFilter(entry, filter))
  }

  private groupedEntries(completed: boolean): DownloadComicGroup[] {
    const groups: DownloadComicGroup[] = []
    const groupsByComicId: Map<string, DownloadComicGroup> = new Map()
    this.visibleEntryList.filter((entry: OfflineDownloadQueueEntry): boolean =>
      this.canRead(entry) === completed).forEach((entry: OfflineDownloadQueueEntry): void => {
      const existing = groupsByComicId.get(entry.comicId)
      if (existing !== undefined) {
        existing.entries.push(entry)
        return
      }
      const group: DownloadComicGroup = {
        comicId: entry.comicId,
        title: entry.comicTitle !== undefined && entry.comicTitle.trim().length > 0
          ? entry.comicTitle
          : (this.libraryStore?.getComic(entry.comicId)?.title ?? entry.comicId),
        entries: [entry],
      }
      groups.push(group)
      groupsByComicId.set(entry.comicId, group)
    })
    return groups
  }

  @Computed
  private get activeDownloadGroups(): DownloadComicGroup[] {
    return this.groupedEntries(false)
  }

  @Computed
  private get completedDownloadGroups(): DownloadComicGroup[] {
    return this.groupedEntries(true)
  }

  private filterLabel(): string {
    if (this.filter === DownloadQueueFilter.QUEUED) {
      return s('downloads_filter_queued')
    }
    if (this.filter === DownloadQueueFilter.DOWNLOADING) {
      return s('downloads_filter_downloading')
    }
    if (this.filter === DownloadQueueFilter.FAILED) {
      return s('downloads_filter_failed')
    }
    if (this.filter === DownloadQueueFilter.BLOCKED) {
      return s('downloads_filter_blocked')
    }
    if (this.filter === DownloadQueueFilter.DOWNLOADED) {
      return s('downloads_filter_downloaded')
    }
    return s('common_all')
  }

  private setFilter(filter: DownloadQueueFilter): void {
    this.animateListChange((): void => {
      if (this.filter === filter) return
      this.disclosure.finish()
      this.filter = filter
      this.syncChrome()
    })
  }

  private animateListChange(update: () => void): void {
    // Do not relayout rows while their native menu click is still being delivered.
    setTimeout((): void => {
      if (!this.queueVisible) return
      this.getUIContext().animateTo({ duration: DOWNLOAD_LIST_TRANSITION_MS, curve: Curve.FastOutSlowIn }, update)
    }, 0)
  }

  private hasActiveFilter(): boolean {
    return this.filter !== DownloadQueueFilter.ALL
  }

  private resetFilter(): void {
    this.setFilter(DownloadQueueFilter.ALL)
  }

  private rowTitle(entry: OfflineDownloadQueueEntry): string {
    if (entry.chapterTitle !== undefined && entry.chapterTitle.length > 0) {
      return entry.chapterTitle
    }
    return entry.chapterId
  }

  private downloadedPages(entry: OfflineDownloadQueueEntry): number {
    return this.chapterRows.get(this.rowKey(entry))?.downloaded ?? entry.downloadedPageCount
  }

  private chapterRowState(key: string): DownloadChapterRowState {
    let state = this.chapterRows.get(key)
    if (state === undefined) {
      state = new DownloadChapterRowState()
      this.chapterRows.set(key, state)
    }
    return state
  }

  private updateLiveProgress(progress: OfflineDownloadPageProgress): void {
    const key = offlineDownloadTaskKey({ comicId: progress.comicId, chapterId: progress.chapterId })
    this.chapterRowState(key).downloaded = progress.downloadedPageCount
  }

  private rowSubtitle(entry: OfflineDownloadQueueEntry): string {
    const progress = s('downloads_page_progress')
      .replace('%s', `${this.downloadedPages(entry)}`)
      .replace('%s', `${entry.pageCount}`)
    if (entry.pageCount <= 0) return this.formatEntryStatus(entry)
    if (entry.status === OfflineDownloadStatus.DOWNLOADED) {
      return progress
    }
    return `${progress} · ${this.formatEntryStatus(entry)}`
  }

  private rowDetailSubtitle(entry: OfflineDownloadQueueEntry): string {
    const blocked = this.blockedHelpText(entry)
    if (blocked.length === 0) {
      return this.rowSubtitle(entry)
    }
    return `${this.rowSubtitle(entry)}\n${blocked}`
  }

  private taskNeedsAttention(entry: OfflineDownloadQueueEntry): boolean {
    return !entry.canceling && !this.canRead(entry) && !isOfflineDownloadTaskPending(entry)
  }

  private taskPrerequisite(entry: OfflineDownloadQueueEntry): string {
    if (!this.taskNeedsAttention(entry)) return ''
    const comic = this.libraryStore?.getComic(entry.comicId)
    if (!hasOfflineDownloadSourceIdentity(entry)) {
      if (comic === undefined) return 'comic_missing'
      if (!comic.chapters.some((chapter: Chapter): boolean => chapter.id === entry.chapterId)) return 'chapter_missing'
    }
    const sourceId = comic?.sourceRuntimeId ?? entry.sourceId
    if (sourceId !== undefined) {
      const source = appSourceRuntimeRegistry.lookup(sourceId).entry
      if (source === undefined) return 'source_not_installed'
      if (!sourceRuntimeEntryEnabled(source)) return 'source_disabled'
    }
    return ''
  }

  private taskFailureReason(entry: OfflineDownloadQueueEntry): string {
    const prerequisite = this.taskPrerequisite(entry)
    if (prerequisite.length > 0) return prerequisite
    const reason = entry.failureReasonCode ?? ''
    if (reason === 'comic_missing' || reason === 'chapter_missing' ||
      reason === 'source_not_installed' || reason === 'source_disabled') return ''
    return reason
  }

  private blockedHelpText(entry: OfflineDownloadQueueEntry): string {
    const reason = this.taskFailureReason(entry)
    if (reason === DOWNLOAD_CBZ_INSUFFICIENT_SPACE) return s('downloads_cbz_insufficient_space')
    if (reason === 'download_publish_failed') return s('downloads_publish_failed')
    if (reason === 'download_directory_denied') return s('downloads_directory_denied')
    if (reason === 'download_directory_unavailable') return s('downloads_directory_unavailable')
    if (reason === 'pages_missing') {
      return s('downloads_blocked_pages_missing')
    }
    if (reason === 'source_pages_failed') {
      return s('downloads_blocked_source_pages_failed')
    }
    if (reason === 'source_lookup_failed') {
      return s('downloads_blocked_source_lookup_failed')
    }
    if (reason === 'source_disabled') {
      return s('downloads_blocked_source_disabled')
    }
    if (reason === 'cancel_cleanup_failed') return s('downloads_cancel_cleanup_failed')
    if (reason === 'source_login_required') return s('downloads_source_login_required')
    if (reason === 'source_not_installed') {
      return s('downloads_blocked_source_not_installed')
    }
    if (reason === 'chapter_missing') {
      return s('downloads_blocked_chapter_missing')
    }
    if (reason === 'comic_missing') {
      return s('downloads_blocked_comic_missing')
    }
    if (entry.status === OfflineDownloadStatus.BLOCKED && !isOfflineDownloadTaskRetryable(entry)) {
      return s('downloads_blocked_unretryable')
    }
    return ''
  }

  private formatStatus(status: OfflineDownloadStatus): string {
    if (status === OfflineDownloadStatus.QUEUED) {
      return s('downloads_status_queued')
    }
    if (status === OfflineDownloadStatus.DOWNLOADING) {
      return s('downloads_status_downloading')
    }
    if (status === OfflineDownloadStatus.DOWNLOADED) {
      return s('downloads_status_downloaded')
    }
    if (status === OfflineDownloadStatus.PARTIAL) {
      return s('downloads_status_partial')
    }
    if (status === OfflineDownloadStatus.FAILED) {
      return s('downloads_status_failed')
    }
    if (status === OfflineDownloadStatus.BLOCKED) {
      return s('downloads_status_blocked')
    }
    return s('downloads_status_failed')
  }

  private isPausedDownload(entry: OfflineDownloadQueueEntry): boolean {
    return isOfflineDownloadTaskPending(entry) && (entry.pausedByUser === true || this.preferences.isPaused)
  }

  private formatEntryStatus(entry: OfflineDownloadQueueEntry): string {
    if (entry.canceling) return s('downloads_status_canceling')
    if (this.isPausedDownload(entry)) return s('downloads_status_paused')
    if (isOfflineDownloadTaskPending(entry)) {
      if (this.waitReason === 'offline') return s('downloads_status_waiting_network')
      if (this.waitReason === 'wifi_only') return s('downloads_status_waiting_wifi')
      if (entry.status !== OfflineDownloadStatus.DOWNLOADING) return s('downloads_status_queued')
    }
    return this.formatStatus(entry.status)
  }

  private queueOverviewTitle(): string {
    const count = this.entries.filter((entry: OfflineDownloadQueueEntry): boolean => !this.canRead(entry)).length
    return count > 0 ? s('downloads_tasks_count').replace('%s', String(count)) : s('downloads_tasks_section')
  }

  private queueOverviewSubtitle(): string {
    const summary = summarizeOfflineDownloadQueue(this.entries)
    const runnable = this.entries.filter((entry: OfflineDownloadQueueEntry): boolean =>
      isOfflineDownloadTaskPending(entry) && !entry.pausedByUser)
    const paused = this.entries.filter((entry: OfflineDownloadQueueEntry): boolean => this.isPausedDownload(entry)).length
    if (runnable.length > 0 && this.waitReason === 'offline') return s('downloads_status_waiting_network')
    if (runnable.length > 0 && this.waitReason === 'wifi_only') return s('downloads_status_waiting_wifi')
    if (runnable.length > 0 && !this.preferences.isPaused && summary.downloadingCount > 0) {
      const next = runnable.find((entry: OfflineDownloadQueueEntry): boolean =>
        entry.automatic === true && entry.status !== OfflineDownloadStatus.DOWNLOADING)
      if (next !== undefined) return s('downloads_overview_next').replace('%s', this.rowTitle(next))
      return s('downloads_overview_downloading').replace('%s', String(summary.downloadingCount))
    }
    if (paused > 0 && (runnable.length === 0 || this.preferences.isPaused)) {
      return s('downloads_overview_paused').replace('%s', String(paused))
    }
    if (runnable.length > 0) return s('downloads_overview_queued').replace('%s', String(runnable.length))
    const attention = this.cleanupEntries(false).length
    if (attention > 0) return s('downloads_overview_attention').replace('%s', String(attention))
    return this.entries.some((entry: OfflineDownloadQueueEntry): boolean => entry.canceling === true) ?
      s('downloads_status_canceling') : s('downloads_no_pending_tasks')
  }

  @Computed
  private get queueOverviewText(): string[] {
    return [this.queueOverviewTitle(), this.queueOverviewSubtitle()]
  }

  private groupSource(group: DownloadComicGroup): string {
    const comic = this.libraryStore?.getComic(group.comicId)
    const label = comic?.sourceMetadata?.sourceName ?? group.entries[0]?.sourceName ?? ''
    const sourceId = comic?.sourceRuntimeId ?? group.entries[0]?.sourceId
    return sourceId === undefined ? label : sourceDisplayName(sourceId, label)
  }

  private groupSubtitle(group: DownloadComicGroup, completed: boolean): string {
    const entries = this.visibleGroupEntries(group.comicId, completed)
    const active = entries.find((entry: OfflineDownloadQueueEntry): boolean =>
      entry.status === OfflineDownloadStatus.DOWNLOADING && !entry.canceling)
    const source = this.groupSource(group)
    const count = s('downloads_chapters_count').replace('%s', String(entries.length))
    const labels: string[] = source.length > 0 ? [source, count] : [count]
    if (!completed && entries.length > 0) {
      const entry = active ?? entries[0]
      const prerequisite = this.taskPrerequisite(entry)
      labels.push(active !== undefined ? this.rowTitle(entry) + ' · ' + this.rowSubtitle(entry) :
        prerequisite === 'comic_missing' ? s('downloads_group_comic_missing') : this.formatEntryStatus(entry))
    }
    return labels.join(' · ')
  }

  private primaryQueueActionLabel(): string {
    if (this.busyKey === 'initialize') return ''
    const pending = this.entries.filter((entry: OfflineDownloadQueueEntry): boolean =>
      isOfflineDownloadTaskPending(entry) && !entry.pausedByUser)
    if (this.preferences.isPaused) return 'downloads_action_resume_queue'
    if (pending.length === 0) return ''
    return pending.some((entry: OfflineDownloadQueueEntry): boolean =>
      entry.automatic === true || entry.status === OfflineDownloadStatus.DOWNLOADING) ?
      'downloads_action_pause_all' : 'downloads_action_start_queue'
  }

  private handlePrimaryQueueAction(): void {
    if (!OfflineDownloadRuntime.isInitialized(this.context().filesDir) || this.busyKey.length > 0) return
    if (this.primaryQueueActionLabel() === 'downloads_action_pause_all') {
      this.pauseQueuedDownloads()
    } else if (this.primaryQueueActionLabel().length > 0) {
      void this.startPendingDownloads()
    }
  }

  private canRetry(entry: OfflineDownloadQueueEntry): boolean {
    return isOfflineDownloadTaskRetryable(entry) && this.taskPrerequisite(entry).length === 0
  }

  private canCancel(entry: OfflineDownloadQueueEntry): boolean {
    return !entry.canceling && !this.canRead(entry)
  }

  private canPause(entry: OfflineDownloadQueueEntry): boolean {
    return isOfflineDownloadTaskPending(entry) && !entry.pausedByUser
  }

  private canResume(entry: OfflineDownloadQueueEntry): boolean {
    return isOfflineDownloadTaskPending(entry) && entry.pausedByUser === true
  }

  private canMove(entry: OfflineDownloadQueueEntry): boolean {
    return isOfflineDownloadTaskPending(entry) && entry.status !== OfflineDownloadStatus.DOWNLOADING
  }

  private syncChrome(): void {
    const chrome = this.chrome
    const visible = this.visibleEntries()
    const selected = visible.filter((entry: OfflineDownloadQueueEntry): boolean => this.selection.has(this.rowKey(entry)))
    chrome.queueAction = this.primaryQueueActionLabel()
    chrome.hasTasks = this.entries.some((entry: OfflineDownloadQueueEntry): boolean => this.canCancel(entry))
    chrome.hasRetryable = this.entries.some((entry: OfflineDownloadQueueEntry): boolean => this.canRetry(entry))
    chrome.hasFailures = this.cleanupEntries(false).length > 0
    chrome.hasDownloaded = this.entries.some((entry: OfflineDownloadQueueEntry): boolean => this.canRead(entry))
    chrome.hasVisible = visible.length > 0
    chrome.selectedCount = selected.length
    chrome.allSelected = visible.length > 0 && visible.length === selected.length
    chrome.canPauseSelected = selected.some((entry: OfflineDownloadQueueEntry): boolean => this.canPause(entry))
    chrome.canResumeSelected = selected.some((entry: OfflineDownloadQueueEntry): boolean => this.canResume(entry))
    chrome.canCancelSelected = selected.some((entry: OfflineDownloadQueueEntry): boolean => this.canCancel(entry))
    chrome.canRetrySelected = selected.some((entry: OfflineDownloadQueueEntry): boolean => this.canRetry(entry))
    chrome.canDeleteSelected = selected.some((entry: OfflineDownloadQueueEntry): boolean => this.canRead(entry))
  }

  private toggleSelected(key: string): void {
    const keys = new Set<string>(this.selection)
    if (keys.has(key)) keys.delete(key)
    else keys.add(key)
    this.selection = keys
    this.syncChrome()
  }

  @Monitor('chrome.requestRevision')
  private onTitleCommand(): void {
    if (this.busyKey === 'initialize') return
    const selected = this.visibleEntries().filter((entry: OfflineDownloadQueueEntry): boolean =>
      this.selection.has(this.rowKey(entry)))
    switch (this.chrome.command) {
      case 'queue': this.handlePrimaryQueueAction(); break
      case 'cancelAll': this.confirmCancel(this.entries, s('downloads_cancel_all_tasks')); break
      case 'retryAll': this.retryDownloads(this.entries); break
      case 'clearFailed':
        this.confirmCancel(this.cleanupEntries(false), s('downloads_clear_failed'), s('downloads_clear_failed_confirm'))
        break
      case 'deleteDownloaded': this.confirmDelete(this.cleanupEntries(true), s('downloads_delete_all')); break
      case 'rescan': this.rescanDownloads(); break
      case 'select': this.chrome.selecting = true; break
      case 'exitSelection':
        this.chrome.selecting = false
        this.selection = new Set<string>()
        this.syncChrome()
        break
      case 'toggleAll':
        this.selection = new Set<string>(this.chrome.allSelected ? [] :
          this.visibleEntries().map((entry: OfflineDownloadQueueEntry): string => this.rowKey(entry)))
        this.syncChrome()
        break
      case 'pauseSelected': this.setPaused(selected, true); break
      case 'resumeSelected': this.setPaused(selected, false); break
      case 'cancelSelected': this.confirmCancel(selected, s('downloads_cancel_selected')); break
      case 'retrySelected': this.retryDownloads(selected); break
      case 'deleteSelected': this.confirmDelete(selected, s('downloads_delete_selected')); break
    }
  }

  private canRead(entry: OfflineDownloadQueueEntry): boolean {
    return entry.status === OfflineDownloadStatus.DOWNLOADED
  }

  private cleanupEntries(completed: boolean): OfflineDownloadQueueEntry[] {
    return this.entries.filter((entry: OfflineDownloadQueueEntry): boolean =>
      completed ? this.canRead(entry) : this.canCancel(entry) && !isOfflineDownloadTaskPending(entry))
  }

  private openDownloadEntry(entry: OfflineDownloadQueueEntry): void {
    const comic = this.libraryStore?.getComic(entry.comicId)
    if (comic === undefined) {
      if (hasOfflineDownloadSourceIdentity(entry)) {
        const sourceId = entry.sourceId!
        const mangaId = entry.sourceMangaId!
        RouterHelper.pushMangaDetail({ mangaId, sourceId, sourceName: entry.sourceName,
          initialManga: { id: mangaId, sourceId, title: entry.comicTitle ?? '',
            url: publicSourceWorkUri(sourceId, entry.sourceMangaUrl) } })
        return
      }
      this.showToast(s('downloads_toast_entry_unavailable'))
      return
    }
    const sourceId = comic.sourceRuntimeId?.trim()
    const sourceMangaId = comic.remoteResourceId?.trim()
    if (sourceId !== undefined && sourceId.length > 0 && sourceMangaId !== undefined && sourceMangaId.length > 0) {
      RouterHelper.pushMangaDetail({
        mangaId: sourceMangaId,
        sourceId,
        initialManga: {
          id: sourceMangaId,
          sourceId,
          title: comic.title,
          coverUrl: comic.coverUri,
          url: comic.sourcePath,
        },
      })
      return
    }
    RouterHelper.pushMangaDetail({ mangaId: entry.comicId })
  }

  private async openDownloadedChapter(entry: OfflineDownloadQueueEntry): Promise<void> {
    if (!this.canRead(entry)) return
    const request = ++this.openDownloadRequest
    const context = this.context()
    const queue = this.queueStore()
    try {
      const validation = await validateStoredDownloadManifestAsync(komaContentStorageBase(context),
        komaRuntimeStorageKey(context), entry.comicId, entry.chapterId, { validateContentHash: false })
      queue.recordChapterAvailability(entry, validation)
      if (!this.queueVisible || request !== this.openDownloadRequest) return
      if (validation.status === OfflineDownloadedChapterStatus.DOWNLOADED && validation.availablePageCount > 0) {
        const current = queue.loadTask(entry)
        if (current !== undefined && current.requestId === entry.requestId && current.updatedAt === entry.updatedAt &&
          this.canRead(current)) {
          this.onOpenReader(entry.comicId, entry.chapterId, validation)
          return
        }
      }
    } catch (error) {
      DiagnosticLogger.exception('downloads_page', 'read_manifest_validation_failed', error as Error)
    }
    if (this.queueVisible && request === this.openDownloadRequest) this.showToast(s('downloads_toast_entry_unavailable'))
  }

  private retryDownloads(entries: OfflineDownloadQueueEntry[]): void {
    try {
      const count = this.queueStore().retryTasks(entries.filter((entry: OfflineDownloadQueueEntry): boolean => this.canRetry(entry)))
      this.loadQueue()
      this.showToast(count === 0 ? s('downloads_toast_no_retryable') :
        this.waitReason === 'paused' ? s('downloads_status_paused') :
          this.waitReason === 'offline' ? s('downloads_status_waiting_network') :
            this.waitReason === 'wifi_only' ? s('downloads_status_waiting_wifi') :
              s('library_download_enqueued').replace('%s', String(count)))
    } catch (error) {
      DiagnosticLogger.exception('downloads_page', 'retry_enqueue_failed', error as Error)
      this.showToast(s('downloads_toast_retry_failed'))
    }
  }

  private setPaused(targets: OfflineDownloadQueueEntry[], paused: boolean): void {
    try {
      this.queueStore().setTasksPaused(targets, paused)
      this.loadQueue()
    } catch (error) {
      DiagnosticLogger.exception('downloads_page', 'queue_pause_scope_failed', error as Error)
      this.showToast(s('downloads_control_failed'))
    }
  }

  private confirmCancel(entries: OfflineDownloadQueueEntry[], title: string,
    message: string = s('downloads_cancel_tasks_confirm')): void {
    const targets = entries.filter((entry: OfflineDownloadQueueEntry): boolean => this.canCancel(entry))
    if (targets.length === 0) return
    this.getUIContext().showAlertDialog({ systemMaterial: komaDialogMaterial(), title,
      message: message.replace('%s', String(targets.length)), autoCancel: true,
      primaryButton: { value: s('common_cancel'), action: () => {} },
      secondaryButton: { value: s('common_confirm'), fontColor: ThemeConstants.DANGER,
        action: () => { void this.cancelTasks(targets) } },
    })
  }

  private async cancelTasks(targets: OfflineDownloadQueueEntry[]): Promise<void> {
    try {
      const pending = this.queueStore().cancelTasks(targets)
      this.loadQueue()
      const removed = await pending
      this.loadQueue(true)
      this.showToast(s('downloads_tasks_canceled_count').replace('%s', String(removed)))
    } catch (error) {
      DiagnosticLogger.exception('downloads_page', 'queue_cancel_failed', error as Error)
      this.showToast(s('downloads_control_failed'))
    }
  }

  private pauseQueuedDownloads(): void {
    try {
      this.preferences = this.queueStore().pauseAllQueuedWork()
      this.loadQueue()
      this.showToast(s('downloads_status_paused'))
    } catch (_error) {
      DiagnosticLogger.warn('downloads_page', 'pause_queue_failed', '[Downloads] step=pause_queue_failed code=queue_commit_failed')
    }
  }

  private async startPendingDownloads(): Promise<void> {
    this.busyKey = 'resume'
    try {
      await OfflineDownloadRuntime.waitForPausedExecutions(this.context().filesDir)
      const queue = this.queueStore()
      queue.startStagedWork()
      this.preferences = queue.resumeAllQueuedWork()
      this.loadQueue()
      // Resume is a structural queue change; wake the automatic execution owner.
      OfflineDownloadRuntime.publish(this.context().filesDir)
    } catch (error) {
      DiagnosticLogger.exception('downloads_page', 'queue_resume_failed', error as Error)
      this.showToast(s('downloads_toast_resume_failed'))
    } finally {
      this.busyKey = ''
    }
  }

  private formatRecoverySummary(summary: OfflineDownloadQueueRecoverySummary): string {
    return s('downloads_toast_rescan_done')
      .replace('%s', `${summary.scannedCount}`)
      .replace('%s', `${summary.restoredCount}`)
      .replace('%s', `${summary.updatedCount}`)
      .replace('%s', `${summary.failedCount + summary.partialCount}`)
  }

  private rescanDownloads(): void {
    if (this.busyKey.length > 0) {
      return
    }
    this.busyKey = 'rescan'
    void this.runRescanDownloads()
  }

  private async runRescanDownloads(): Promise<void> {
    try {
      const summary = await this.queueStore().recoverFromManifests()
      this.loadQueue()
      this.recoveryText = this.formatRecoverySummary(summary)
      this.showToast(this.recoveryText)
    } catch (error) {
      void error
      DiagnosticLogger.warn('downloads_page', 'rescan_failed', '[Downloads] step=rescan_failed failed=true reason=manifest_rescan')
      this.showToast(s('downloads_toast_rescan_failed'))
    } finally {
      this.busyKey = ''
    }
  }

  private confirmDelete(entries: OfflineDownloadQueueEntry[], title: string): void {
    const targets = entries.filter((entry: OfflineDownloadQueueEntry): boolean => this.canRead(entry))
    if (targets.length === 0) return
    this.getUIContext().showAlertDialog({ systemMaterial: komaDialogMaterial(), title,
      message: s('downloads_delete_completed_confirm').replace('%s', String(targets.length)), autoCancel: true,
      primaryButton: { value: s('common_cancel'), action: () => {} },
      secondaryButton: { value: s('common_confirm'), fontColor: ThemeConstants.DANGER,
        action: () => { void this.deleteDownloads(targets) } },
    })
  }

  private async deleteDownloads(targets: OfflineDownloadQueueEntry[]): Promise<void> {
    this.pendingDeletes++
    try {
      const store = this.queueStore()
      const allowed = new Set<string>(store.loadTasks(targets).filter((entry: OfflineDownloadQueueEntry): boolean =>
        this.canRead(entry)).map((entry: OfflineDownloadQueueEntry): string => this.rowKey(entry)))
      for (const entry of targets) {
        if (allowed.has(this.rowKey(entry))) await store.deleteChapterDownload(entry.comicId, entry.chapterId)
      }
      this.showToast(s('downloads_toast_removed'))
    } catch (error) {
      DiagnosticLogger.exception('downloads_page', 'batch_remove_failed', error as Error)
      this.showToast(s('downloads_toast_cleanup_failed'))
    } finally {
      if (--this.pendingDeletes === 0 && this.queueVisible) this.loadQueue(true)
    }
  }

  private showToast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast(komaToastOptions({ message: message }))
    } catch (_error) {
    }
  }

  private entryStatusIcon(entry: OfflineDownloadQueueEntry): Resource {
    if (this.isPausedDownload(entry)) {
      return $r('sys.symbol.pause')
    }
    if (entry.status === OfflineDownloadStatus.DOWNLOADED) {
      return $r('sys.symbol.checkmark_circle')
    }
    if (entry.status === OfflineDownloadStatus.DOWNLOADING) {
      return $r('sys.symbol.arrow_down_to_line')
    }
    if (entry.status === OfflineDownloadStatus.QUEUED) {
      return $r('sys.symbol.clock')
    }
    return $r('sys.symbol.exclamationmark_triangle')
  }

  private entryStatusColor(entry: OfflineDownloadQueueEntry): ResourceColor {
    if (this.isPausedDownload(entry)) {
      return ThemeConstants.STATUS_MUTED
    }
    if (entry.status === OfflineDownloadStatus.DOWNLOADED) {
      return ThemeConstants.STATUS_SUCCESS
    }
    if (entry.status === OfflineDownloadStatus.DOWNLOADING) {
      return ThemeConstants.BRAND_PRIMARY
    }
    if (entry.status === OfflineDownloadStatus.QUEUED) {
      return ThemeConstants.STATUS_MUTED
    }
    if (entry.status === OfflineDownloadStatus.FAILED || entry.status === OfflineDownloadStatus.BLOCKED) {
      return ThemeConstants.STATUS_DANGER
    }
    return ThemeConstants.STATUS_WARNING
  }

  private entryProgressValue(entry: OfflineDownloadQueueEntry): number {
    if (entry.pageCount <= 0) {
      return 0
    }
    return Math.max(0, Math.min(100, this.downloadedPages(entry) / entry.pageCount * 100))
  }

  private shouldShowEntryProgress(entry: OfflineDownloadQueueEntry): boolean {
    return entry.status === OfflineDownloadStatus.DOWNLOADING ||
      entry.status === OfflineDownloadStatus.PARTIAL ||
      (entry.status === OfflineDownloadStatus.FAILED && entry.downloadedPageCount > 0)
  }

  private openDownloadRow(entry: OfflineDownloadQueueEntry): void {
    if (this.chrome.selecting) {
      this.toggleSelected(this.rowKey(entry))
      return
    }
    if (this.canRead(entry)) {
      void this.openDownloadedChapter(entry)
      return
    }
    this.showChapterActions(entry)
  }

  private closeActionMenu(): void {
    this.actionMenuRequest += 1
    this.actionMenuKey = ''
  }

  private downloadMenuOptions(key: string): MenuOptions {
    const request = this.downloadMenuSnapshots.get(key)?.request
    return komaMenuOptions({ placement: Placement.BottomRight, onDisappear: () => {
      if (request === undefined || this.downloadMenuSnapshots.get(key)?.request !== request) return
      if (this.actionMenuKey === key) this.closeActionMenu()
      this.downloadMenuSnapshots.delete(key)
    } })
  }

  private async showDownloadActions(key: string, comicId: string = '', chapterIds: string[] = [],
    buildActions?: (looseChapters: string[]) => DownloadMenuAction[]): Promise<void> {
    const request = ++this.actionMenuRequest
    let looseChapters: string[] = []
    if (chapterIds.length > 0) {
      try {
        const context = this.context()
        looseChapters = await listLooseDownloadChapters(komaContentStorageBase(context),
          komaRuntimeStorageKey(context), comicId, chapterIds)
        looseChapters = looseChapters.filter((chapterId: string): boolean =>
          !this.cbzQueue.isScheduled(context, comicId, chapterId))
      } catch (error) {
        DiagnosticLogger.exception('downloads', 'download_format_lookup_failed', error as Error)
      }
    }
    if (!this.queueVisible || request !== this.actionMenuRequest) return
    if (buildActions !== undefined) {
      const actions = buildActions(looseChapters)
      if (actions.length === 0) return
      this.downloadMenuSnapshots.set(key, { request, actions })
    }
    this.actionMenuKey = key
  }

  private showChapterActions(entry: OfflineDownloadQueueEntry): void {
    const key = this.rowKey(entry)
    void this.showDownloadActions(`row:${key}`, entry.comicId, this.canRead(entry) ? [entry.chapterId] : [],
      (looseChapters: string[]) => this.chapterMenuActions(key, looseChapters))
  }

  @Builder
  private DownloadActionsMenu(key: string) {
    Menu() {
      // These options belong to this opening, even if a command immediately changes the queue.
      ForEach(this.downloadMenuSnapshots.get(key)?.actions ?? [], (item: DownloadMenuAction) => {
        MenuItem({ content: s(item.titleKey) }).enabled(item.enabled ?? true).onClick(() => {
          if (this.actionMenuKey !== key) return
          this.closeActionMenu()
          item.action()
        })
      }, (item: DownloadMenuAction) => item.titleKey)
    }
  }

  @Builder
  private FilterMenu() {
    Menu() {
      MenuItem({
        content: s('common_all'),
        symbolEndIcon: this.filter === DownloadQueueFilter.ALL
          ? new SymbolGlyphModifier($r('sys.symbol.checkmark'))
          : undefined,
      }).onClick(() => {
        this.setFilter(DownloadQueueFilter.ALL)
      })
      if (this.shouldShowFilter(DownloadQueueFilter.DOWNLOADING)) {
        MenuItem({
          content: s('downloads_filter_downloading'),
          symbolEndIcon: this.filter === DownloadQueueFilter.DOWNLOADING
            ? new SymbolGlyphModifier($r('sys.symbol.checkmark'))
            : undefined,
        }).onClick(() => {
          this.setFilter(DownloadQueueFilter.DOWNLOADING)
        })
      }
      if (this.shouldShowFilter(DownloadQueueFilter.QUEUED)) {
        MenuItem({
          content: s('downloads_filter_queued'),
          symbolEndIcon: this.filter === DownloadQueueFilter.QUEUED
            ? new SymbolGlyphModifier($r('sys.symbol.checkmark'))
            : undefined,
        }).onClick(() => {
          this.setFilter(DownloadQueueFilter.QUEUED)
        })
      }
      if (this.shouldShowFilter(DownloadQueueFilter.DOWNLOADED)) {
        MenuItem({
          content: s('downloads_filter_downloaded'),
          symbolEndIcon: this.filter === DownloadQueueFilter.DOWNLOADED
            ? new SymbolGlyphModifier($r('sys.symbol.checkmark'))
            : undefined,
        }).onClick(() => {
          this.setFilter(DownloadQueueFilter.DOWNLOADED)
        })
      }
      if (this.shouldShowFilter(DownloadQueueFilter.FAILED)) {
        MenuItem({
          content: s('downloads_filter_failed'),
          symbolEndIcon: this.filter === DownloadQueueFilter.FAILED
            ? new SymbolGlyphModifier($r('sys.symbol.checkmark'))
            : undefined,
        }).onClick(() => {
          this.setFilter(DownloadQueueFilter.FAILED)
        })
      }
      if (this.shouldShowFilter(DownloadQueueFilter.BLOCKED)) {
        MenuItem({
          content: s('downloads_filter_blocked'),
          symbolEndIcon: this.filter === DownloadQueueFilter.BLOCKED
            ? new SymbolGlyphModifier($r('sys.symbol.checkmark'))
            : undefined,
        }).onClick(() => {
          this.setFilter(DownloadQueueFilter.BLOCKED)
        })
      }
    }
  }

  aboutToAppear(): void {
    this.queueVisible = true
    this.unsubscribeQueue?.()
    this.unsubscribeQueue = OfflineDownloadRuntime.subscribe(this.context().filesDir, (signal, progress, comicId, chapterId) => {
      // The page count only changes the active row and its group subtitle.
      // Updating the queue snapshot here would invalidate every grouped row.
      if (signal === 'progress' && progress !== undefined) this.updateLiveProgress(progress)
      else {
        if (comicId !== undefined && chapterId !== undefined) {
          const task: OfflineDownloadTaskId = { comicId, chapterId }
          this.pendingQueueTasks.set(offlineDownloadTaskKey(task), task)
        } else this.fullQueueRefreshPending = true
        this.scheduleQueueRefresh()
      }
    })
    this.loadQueue()
    if (!OfflineDownloadRuntime.isInitialized(this.context().filesDir)) {
      this.busyKey = 'initialize'
    }
    void this.initializeQueue()
  }

  aboutToDisappear(): void {
    this.queueVisible = false
    this.rowMotion.reset()
    this.disclosure.finish()
    this.closeActionMenu()
    this.downloadMenuSnapshots.clear()
    this.openDownloadRequest += 1
    this.chapterRows.clear()
    this.queueRowIndexes.clear()
    this.projectedEntries = []
    this.queueScrolling = false
    this.clearQueueRefresh()
    this.unsubscribeQueue?.()
    this.unsubscribeQueue = undefined
  }

  private scheduleQueueRefresh(): void {
    if (!this.queueVisible || this.queueRefreshTimer >= 0) return
    this.queueRefreshPending = true
    if (this.queueScrolling) return
    this.queueRefreshTimer = setTimeout((): void => {
      this.queueRefreshTimer = -1
      // Chapter files disappear one at a time. The batch finally publishes
      // the actual remaining queue once, including after a partial failure.
      if (!this.queueVisible || this.queueScrolling || this.pendingDeletes > 0) return
      this.refreshQueueTasks()
    }, 200)
  }

  @Builder
  private CbzConversionStatus() {
    if (this.cbzQueue.status !== undefined) {
      Row({ space: ThemeConstants.SPACE_MD }) {
        if (this.cbzQueue.status.running) {
          DownloadCardCover({
            comicId: this.cbzQueue.status.comicId,
            comic: this.libraryStore?.getComic(this.cbzQueue.status.comicId),
            completed: true,
          })
        }
        Column({ space: ThemeConstants.SPACE_XS }) {
          Row({ space: ThemeConstants.SPACE_SM }) {
            Text(s(this.cbzQueue.status.running ?
              (this.cbzQueue.status.migrating ? 'downloads_cbz_migration_processing' : 'downloads_convert_cbz_processing') :
              'downloads_convert_cbz_finished'))
              .fontSize(ThemeConstants.FONT_SIZE_BODY)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeConstants.TEXT_PRIMARY)
              .layoutWeight(1)
            if (!this.cbzQueue.status.running) {
              KomaIconButton({
                accessibilityLabel: s('common_close'),
                icon: $r('sys.symbol.xmark'),
                controlSize: ThemeConstants.TOUCH_TARGET_SM,
                iconSize: ThemeConstants.FONT_SIZE_BODY,
                action: () => { this.cbzQueue.dismissResult() },
              })
            }
          }
          .width('100%')
          if (this.cbzQueue.status.running) {
            Text(this.cbzQueue.status.title)
              .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
              .fontColor(ThemeConstants.TEXT_SECONDARY)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(s('downloads_convert_cbz_progress').replace('%s', String(this.cbzQueue.status.processed))
              .replace('%s', String(this.cbzQueue.status.total)) + (this.cbzQueue.status.waiting === 0 ? '' :
              ' · ' + s('downloads_convert_cbz_waiting').replace('%s', String(this.cbzQueue.status.waiting))))
              .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
              .fontColor(ThemeConstants.TEXT_SECONDARY)
            Progress({ value: this.cbzQueue.status.processed, total: this.cbzQueue.status.total,
              type: ProgressType.Linear })
              .width('100%')
              .height(CBZ_CONVERSION_PROGRESS_HEIGHT)
              .color(ThemeConstants.BRAND_PRIMARY)
              .backgroundColor(ThemeConstants.SOFT_TINT)
          } else {
            Text(s('downloads_convert_cbz_group_result').replace('%s', String(this.cbzQueue.status.converted))
              .replace('%s', String(this.cbzQueue.status.failed)))
              .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
              .fontColor(ThemeConstants.TEXT_SECONDARY)
          }
          if (this.cbzQueue.status.insufficientSpace > 0) {
            Text(s('downloads_cbz_insufficient_space'))
              .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
              .fontColor(ThemeConstants.TEXT_SECONDARY)
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .padding(this.cbzQueue.status.running ? {
        left: DOWNLOAD_CARD_COVER_INSET, right: ThemeConstants.SPACE_MD,
        top: DOWNLOAD_CARD_COVER_INSET, bottom: DOWNLOAD_CARD_COVER_INSET,
      } : { left: ThemeConstants.SPACE_MD, right: ThemeConstants.SPACE_MD,
        top: ThemeConstants.SPACE_MD, bottom: ThemeConstants.SPACE_MD })
      .backgroundColor(ThemeConstants.CARD)
      .borderRadius(ThemeConstants.RADIUS_CARD)
      .shadow(ShadowStyle.OUTER_DEFAULT_MD)
      .id('downloads-cbz-conversion-status')
      .onAreaChange((_previous: Area, area: Area): void => {
        this.cbzStatusHeight = Number(area.height)
      })
    }
  }

  @Builder
  private QueueHeader() {
    Column({ space: ThemeConstants.SPACE_MD }) {
      Row({ space: ThemeConstants.SPACE_MD }) {
        Stack({ alignContent: Alignment.Center }) {
          SymbolGlyph($r('sys.symbol.arrow_down_to_line'))
            .fontSize(ThemeConstants.FONT_SIZE_H2)
            .fontColor([ThemeConstants.BRAND_PRIMARY])
        }
        .width(48)
        .height(48)
        .borderRadius(ThemeConstants.RADIUS_ROUND)
        .backgroundColor(ThemeConstants.SOFT_TINT)

        Column({ space: ThemeConstants.SPACE_XS }) {
          Text(this.queueOverviewText[0])
            .fontSize(ThemeConstants.FONT_SIZE_TITLE)
            .fontWeight(FontWeight.Medium)
            .fontColor(ThemeConstants.TEXT_PRIMARY)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.queueOverviewText[1])
            .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
            .fontColor(ThemeConstants.TEXT_SECONDARY)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

      }
      .width('100%')
      .padding(ThemeConstants.SPACE_LG)
      .borderRadius(ThemeConstants.RADIUS_CARD)
      .backgroundColor(ThemeConstants.CARD)

      Row({ space: ThemeConstants.SPACE_SM }) {
        KomaMenuChip({
          label: s('downloads_filter_chip').replace('%s', this.filterLabel()),
          active: this.hasActiveFilter(),
        })
          .onClick(() => {
            void this.showDownloadActions('filter')
          })
          .bindMenu(this.actionMenuKey === 'filter', this.FilterMenu(), komaMenuOptions({
            placement: Placement.BottomLeft,
            onDisappear: () => {
              if (this.actionMenuKey === 'filter') {
                this.closeActionMenu()
              }
            },
          }))
      }
      .width('100%')
    }
    .width('100%')
  }

  @Builder
  private EmptyState(filtered: boolean = false) {
    KomaEmptyState({
      title: filtered ? s('downloads_filtered_empty_title') : s('downloads_empty_title'),
      message: filtered ? s('downloads_filtered_empty_message') : s('downloads_empty_message'),
      actionLabel: s('common_reset'),
      showAction: filtered,
      action: () => {
        this.resetFilter()
      },
    })
  }

  private recoveryLabel(entry: OfflineDownloadQueueEntry): string {
    const comic = this.libraryStore?.getComic(entry.comicId)
    if ((comic?.sourceRuntimeId ?? entry.sourceId) === undefined) return ''
    const reason = this.taskFailureReason(entry)
    if (reason === 'source_not_installed' || reason === 'source_lookup_failed') {
      return 'device_sync_find_source'
    }
    if (reason === 'source_disabled' || reason === 'source_login_required') {
      return 'downloads_source_settings'
    }
    return ''
  }

  private recoverSource(entry: OfflineDownloadQueueEntry): void {
    const comic = this.libraryStore?.getComic(entry.comicId)
    const sourceId = comic?.sourceRuntimeId ?? entry.sourceId
    if (sourceId === undefined) return
    if (this.recoveryLabel(entry) === 'device_sync_find_source') {
      const param: SourcePackageManagerRouteParam = { settingsSourceId: '', recoverySourceId: sourceId,
        recoverySourceName: sourceDisplayName(sourceId, comic?.sourceMetadata?.sourceName ?? entry.sourceName ?? sourceId),
        chrome: new SourceCatalogPageChrome() }
      RouterHelper.getAppPathStack()?.pushPath({ name: RouteName.SOURCE_PACKAGE_MANAGER, param })
    } else {
      RouterHelper.pushSourceSettings(sourceId)
    }
  }

  private chapterMenuActions(key: string, looseChapters: string[]): DownloadMenuAction[] {
    const entry = this.entryForKey(key)
    const actions: DownloadMenuAction[] = []
    if (entry === undefined) return actions
    if (this.libraryStore?.getComic(entry.comicId) !== undefined || hasOfflineDownloadSourceIdentity(entry)) {
      actions.push({ titleKey: 'downloads_view_work', action: () => { this.openDownloadEntry(entry) } })
    }
    const recovery = this.recoveryLabel(entry)
    if (recovery.length > 0) {
      actions.push({ titleKey: recovery, action: () => { this.recoverSource(entry) } })
    }
    if (this.canPause(entry)) {
      actions.push({ titleKey: 'downloads_pause_chapter', action: () => { this.setPaused([entry], true) } })
    }
    if (this.canResume(entry)) {
      actions.push({ titleKey: 'downloads_resume_chapter', action: () => { this.setPaused([entry], false) } })
    }
    if (this.canMove(entry)) {
      actions.push({ titleKey: 'downloads_move_top', action: () => { this.moveDownload(key, true, false) } })
      actions.push({ titleKey: 'downloads_move_bottom', action: () => { this.moveDownload(key, false, false) } })
    }
    if (this.canRetry(entry)) {
      actions.push({ titleKey: 'downloads_retry_chapter', action: () => { this.retryDownloads([entry]) } })
    }
    if (this.canRead(entry)) {
      actions.push({ titleKey: 'chapter_export_cbz', enabled: !this.chapterExportBusy,
        action: () => { void this.exportChapter(key, false) } })
      actions.push({ titleKey: 'chapter_share_cbz', enabled: !this.chapterExportBusy,
        action: () => { void this.exportChapter(key, true) } })
      if (looseChapters.includes(entry.chapterId)) {
        actions.push({ titleKey: 'downloads_convert_cbz', action: () => { this.confirmConvertChapter(key) } })
      }
      actions.push({ titleKey: 'downloads_delete_completed',
        action: () => { this.confirmDelete([entry], s('downloads_delete_completed')) } })
    } else if (this.canCancel(entry)) {
      actions.push({ titleKey: 'downloads_cancel_task',
        action: () => { this.confirmCancel([entry], s('downloads_cancel_task')) } })
    }
    return actions
  }

  @Computed
  private get comicEntries(): Map<string, OfflineDownloadQueueEntry[]> {
    const groups = new Map<string, OfflineDownloadQueueEntry[]>()
    for (const entry of this.entries) {
      const existing = groups.get(entry.comicId)
      if (existing === undefined) groups.set(entry.comicId, [entry])
      else existing.push(entry)
    }
    return groups
  }

  private fullGroup(comicId: string, completed: boolean): OfflineDownloadQueueEntry[] {
    return (this.comicEntries.get(comicId) ?? []).filter((entry: OfflineDownloadQueueEntry): boolean =>
      this.canRead(entry) === completed)
  }

  @Computed
  private get visibleGroupsByKey(): Map<string, DownloadComicGroup> {
    const result = new Map<string, DownloadComicGroup>()
    for (const group of this.activeDownloadGroups) result.set(this.groupKey(group, false), group)
    for (const group of this.completedDownloadGroups) result.set(this.groupKey(group, true), group)
    return result
  }

  private visibleGroupEntries(comicId: string, completed: boolean): OfflineDownloadQueueEntry[] {
    // Groups retain identity across filter changes; read the current projection.
    return this.visibleGroupsByKey.get((completed ? 'local:' : 'tasks:') + comicId)?.entries ?? []
  }

  private groupKey(group: DownloadComicGroup, completed: boolean): string {
    return (completed ? 'local:' : 'tasks:') + group.comicId
  }

  private toggleGroup(group: DownloadComicGroup, completed: boolean, openOnly: boolean = false,
    headerBottom?: number): void {
    const key = this.groupKey(group, completed)
    // Let a native click or menu item finish dispatching before the list changes.
    setTimeout((): void => {
      const current = this.visibleGroupsByKey.get(key)
      if (!this.queueVisible || current === undefined || this.collapsedSections.has(this.sectionKey(completed))) return
      const wasExpanded = this.expandedGroups.has(key)
      if (openOnly && wasExpanded) return
      this.disclosure.run(this.getUIContext(), key, wasExpanded, current.entries.length, headerBottom, 1)
      const expanded = new Set<string>(this.expandedGroups)
      if (wasExpanded) expanded.delete(key)
      else expanded.add(key)
      this.expandedGroups = expanded
    }, 0)
  }

  private sectionKey(completed: boolean): string {
    return completed ? 'local-section' : 'task-section'
  }

  private toggleSection(completed: boolean, headerBottom?: number): void {
    const groups = completed ? this.completedDownloadGroups : this.activeDownloadGroups
    if (!this.queueVisible || groups.length === 0) return
    const key = this.sectionKey(completed)
    const wasExpanded = !this.collapsedSections.has(key)
    let count = groups.length
    for (const group of groups) {
      if (this.expandedGroups.has(this.groupKey(group, completed))) count += group.entries.length
    }
    this.disclosure.run(this.getUIContext(), key, wasExpanded, count, headerBottom, 1)
    const collapsed = new Set<string>(this.collapsedSections)
    if (wasExpanded) collapsed.add(key)
    else collapsed.delete(key)
    this.collapsedSections = collapsed
  }

  private groupCanPause(group: DownloadComicGroup): boolean {
    return this.fullGroup(group.comicId, false).some((entry: OfflineDownloadQueueEntry): boolean => this.canPause(entry))
  }

  private groupCanResume(group: DownloadComicGroup): boolean {
    return this.fullGroup(group.comicId, false).some((entry: OfflineDownloadQueueEntry): boolean => this.canResume(entry))
  }

  private groupCanMove(group: DownloadComicGroup): boolean {
    return this.fullGroup(group.comicId, false).some((entry: OfflineDownloadQueueEntry): boolean => this.canMove(entry))
  }

  private groupCanRetry(group: DownloadComicGroup): boolean {
    return this.fullGroup(group.comicId, false).some((entry: OfflineDownloadQueueEntry): boolean => this.canRetry(entry))
  }

  private groupCanCancel(group: DownloadComicGroup): boolean {
    return this.fullGroup(group.comicId, false).some((entry: OfflineDownloadQueueEntry): boolean => this.canCancel(entry))
  }

  private groupRecoveryEntry(group: DownloadComicGroup): OfflineDownloadQueueEntry | undefined {
    return this.fullGroup(group.comicId, false).find((entry: OfflineDownloadQueueEntry): boolean =>
      this.taskNeedsAttention(entry) && this.recoveryLabel(entry).length > 0)
  }

  private groupCanExplain(group: DownloadComicGroup): boolean {
    return this.visibleGroupEntries(group.comicId, false).some((entry: OfflineDownloadQueueEntry): boolean =>
      this.taskNeedsAttention(entry) && !this.canRetry(entry))
  }

  private openGroupWork(group: DownloadComicGroup, completed: boolean): void {
    const entry = this.fullGroup(group.comicId, completed)[0]
    if (entry !== undefined) this.openDownloadEntry(entry)
  }

  private moveGroup(group: DownloadComicGroup, toTop: boolean): void {
    const entry = this.fullGroup(group.comicId, false).find((item: OfflineDownloadQueueEntry): boolean =>
      this.canMove(item))
    if (entry !== undefined) this.moveDownload(this.rowKey(entry), toTop, true)
  }

  private openWorkArchive(group: DownloadComicGroup): void {
    if (this.cbzQueue.isConverting(group.comicId)) {
      this.showToast(s('downloads_convert_cbz_export_wait'))
      return
    }
    this.archiveGroup = { comicId: group.comicId, title: group.title, entries: this.fullGroup(group.comicId, true) }
    this.archiveShown = this.archiveGroup.entries.length > 0
  }

  @Builder
  private ArchiveSheet() {
    if (this.archiveGroup !== undefined) {
      WorkArchiveSheet({ comicId: this.archiveGroup.comicId, comicTitle: this.archiveGroup.title,
        entries: this.archiveGroup.entries, comic: this.libraryStore?.getComic(this.archiveGroup.comicId),
        onClose: () => { this.archiveShown = false } })
    }
  }

  private groupMenuActions(group: DownloadComicGroup, completed: boolean, looseChapters: string[]): DownloadMenuAction[] {
    const comicId = group.comicId
    const actions: DownloadMenuAction[] = []
    if (this.libraryStore?.getComic(comicId) !== undefined || group.entries.some(hasOfflineDownloadSourceIdentity)) {
      actions.push({ titleKey: 'downloads_view_work', action: () => { this.openGroupWork(group, completed) } })
    }
    if (completed) {
      actions.push({ titleKey: 'chapter_export_cbz', action: () => { this.openWorkArchive(group) } })
      if (looseChapters.length > 0) {
        actions.push({ titleKey: 'downloads_convert_cbz_group',
          action: () => { this.confirmConvertDownloads(comicId, group.title, looseChapters, true) } })
      }
      actions.push({ titleKey: 'downloads_delete_group',
        action: () => { this.confirmDelete(this.fullGroup(comicId, true), s('downloads_delete_group')) } })
      return actions
    }

    const recovery = this.groupRecoveryEntry(group)
    if (recovery !== undefined) {
      actions.push({ titleKey: this.recoveryLabel(recovery), action: () => {
        const current = this.groupRecoveryEntry(group)
        if (current !== undefined) this.recoverSource(current)
      } })
    }
    if (this.groupCanExplain(group) && !this.expandedGroups.has(this.groupKey(group, completed))) {
      actions.push({ titleKey: 'downloads_group_view_reason', action: () => { this.toggleGroup(group, completed, true) } })
    }
    if (this.groupCanPause(group)) {
      actions.push({ titleKey: 'downloads_pause_group', action: () => { this.setPaused(this.fullGroup(comicId, false), true) } })
    }
    if (this.groupCanResume(group)) {
      actions.push({ titleKey: 'downloads_resume_group', action: () => { this.setPaused(this.fullGroup(comicId, false), false) } })
    }
    if (this.groupCanRetry(group)) {
      actions.push({ titleKey: 'downloads_retry_group', action: () => { this.retryDownloads(this.fullGroup(comicId, false)) } })
    }
    if (this.groupCanMove(group)) {
      actions.push({ titleKey: 'downloads_move_top', action: () => { this.moveGroup(group, true) } })
      actions.push({ titleKey: 'downloads_move_bottom', action: () => { this.moveGroup(group, false) } })
    }
    if (this.groupCanCancel(group)) {
      actions.push({ titleKey: 'downloads_cancel_group',
        action: () => { this.confirmCancel(this.fullGroup(comicId, false), s('downloads_cancel_group')) } })
    }
    return actions
  }

  @Builder
  private DownloadStatusIcon(row: RepeatItem<DownloadListRow>) {
    if (this.entryForKey(row.item.chapterKey!) !== undefined) {
      SymbolGlyph(this.entryStatusIcon(this.displayedChapterEntry(row.item)))
        .fontSize(ThemeConstants.FONT_SIZE_H3)
        .fontColor([this.entryStatusColor(this.displayedChapterEntry(row.item))])
    }
  }

  @Builder
  private DownloadChapterRow(row: RepeatItem<DownloadListRow>) {
    if (this.entryForKey(row.item.chapterKey!) !== undefined) {
      Row({ space: ThemeConstants.SPACE_SM }) {
        Row({ space: ThemeConstants.SPACE_MD }) {
          this.DownloadStatusIcon(row)

          Column({ space: ThemeConstants.SPACE_XS }) {
            Text(this.rowTitle(this.displayedChapterEntry(row.item)))
              .fontSize(ThemeConstants.FONT_SIZE_BODY)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeConstants.TEXT_PRIMARY)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(this.rowDetailSubtitle(this.displayedChapterEntry(row.item)))
              .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
              .fontColor(this.entryStatusColor(this.displayedChapterEntry(row.item)))
              .maxLines(this.blockedHelpText(this.displayedChapterEntry(row.item)).length > 0 ? 2 : 1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            if (this.shouldShowEntryProgress(this.displayedChapterEntry(row.item))) {
              Progress({ value: this.entryProgressValue(this.displayedChapterEntry(row.item)), total: 100, type: ProgressType.Linear })
                .width('100%')
                .height(3)
                .color(this.entryStatusColor(this.displayedChapterEntry(row.item)))
                .backgroundColor(ThemeConstants.SOFT_TINT)
            }
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
        }
        .layoutWeight(1)
        .alignItems(VerticalAlign.Center)
        .onClick(() => {
          const entry = this.entryForKey(row.item.chapterKey!)
          if (entry !== undefined) {
            this.openDownloadRow(entry)
          }
        })

        if (this.chrome.selecting) {
          SymbolGlyph(this.selection.has(row.item.chapterKey!) ? $r('sys.symbol.checkmark_circle_fill') : $r('sys.symbol.circle'))
            .fontSize(ThemeConstants.FONT_SIZE_H3)
            .fontColor([this.selection.has(row.item.chapterKey!) ? ThemeConstants.BRAND_PRIMARY : ThemeConstants.TEXT_TERTIARY])
            .onClick(() => { this.toggleSelected(row.item.chapterKey!) })
        } else if (this.canShowChapterActions(row.item.chapterKey!)) {
          KomaIconButton({
            icon: $r('sys.symbol.ellipsis_circle'),
            kind: 'ghost',
            controlSize: ThemeConstants.TOUCH_TARGET_SM,
            iconSize: ThemeConstants.FONT_SIZE_H3,
            accentColor: ThemeConstants.TEXT_SECONDARY,
            action: () => {
              const entry = this.entryForKey(row.item.chapterKey!)
              if (entry === undefined) return
              this.showChapterActions(entry)
            },
          })
            .bindMenu(this.actionMenuKey === `row:${row.item.chapterKey!}`,
              this.DownloadActionsMenu(`row:${row.item.chapterKey!}`), this.downloadMenuOptions(`row:${row.item.chapterKey!}`))
        }
      }
      .width('100%')
      .padding({
        left: ThemeConstants.SPACE_LG,
        right: ThemeConstants.SPACE_LG,
        top: ThemeConstants.SPACE_MD,
        bottom: ThemeConstants.SPACE_MD,
      })
      .alignItems(VerticalAlign.Center)
    }
  }

  private rememberPresentedCover(key: string): void {
    this.presentedCovers.delete(key)
    this.presentedCovers.add(key)
    if (this.presentedCovers.size > DOWNLOAD_PRESENTED_COVER_LIMIT) {
      const oldest = this.presentedCovers.values().next()
      if (!oldest.done) this.presentedCovers.delete(oldest.value)
    }
  }

  @Builder
  private DownloadGroupHeader(row: RepeatItem<DownloadListRow>) {
    Row({ space: ThemeConstants.SPACE_SM }) {
      Row({ space: ThemeConstants.SPACE_MD }) {
        DownloadCardCover({
          comicId: row.item.group!.comicId,
          comic: this.libraryStore?.getComic(row.item.group!.comicId),
          completed: row.item.completed,
          // The clipped animation and the virtual list mount separate cover nodes.
          // Remember thumbnails they have already painted even if the handoff takes extra frames.
          wasPresented: (key: string): boolean => this.presentedCovers.has(key),
          onPresented: (key: string): void => { this.rememberPresentedCover(key) },
        })
        Column({ space: ThemeConstants.SPACE_XS }) {
          Text(row.item.group!.title)
            .fontSize(ThemeConstants.FONT_SIZE_TITLE)
            .fontWeight(FontWeight.Medium)
            .fontColor(ThemeConstants.TEXT_PRIMARY)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.groupSubtitle(row.item.group!, row.item.completed))
            .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
            .fontColor(ThemeConstants.TEXT_SECONDARY)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        SymbolGlyph($r('sys.symbol.chevron_down'))
          .fontSize(ThemeConstants.FONT_SIZE_H3)
          .fontColor([ThemeConstants.TEXT_SECONDARY])
          .rotate({ angle: this.expandedGroups.has(this.groupKey(row.item.group!, row.item.completed)) ? 180 : 0 })
          .animation({ duration: LIST_DISCLOSURE_MS, curve: Curve.EaseInOut })
      }
      .layoutWeight(1)
      .alignItems(VerticalAlign.Center)
      .onClick((event: ClickEvent) => {
        const area = event.target.area
        const bottom = Number(area.globalPosition.y) + Number(area.height) + DOWNLOAD_CARD_COVER_INSET
        this.toggleGroup(row.item.group!, row.item.completed, false, bottom)
      })
      if (!this.chrome.selecting && (row.item.completed || this.groupCanCancel(row.item.group!))) {
        KomaIconButton({
          icon: $r('sys.symbol.ellipsis_circle'),
          kind: 'ghost',
          controlSize: ThemeConstants.TOUCH_TARGET_SM,
          iconSize: ThemeConstants.FONT_SIZE_H3,
          action: () => {
            const group = row.item.group!
            const completed = row.item.completed
            const chapterIds = completed ? this.fullGroup(group.comicId, true)
              .map((entry: OfflineDownloadQueueEntry): string => entry.chapterId) : []
            void this.showDownloadActions(this.groupKey(group, completed), group.comicId, chapterIds,
              (looseChapters: string[]) => this.groupMenuActions(group, completed, looseChapters))
          },
        })
          .bindMenu(this.actionMenuKey === this.groupKey(row.item.group!, row.item.completed),
            this.DownloadActionsMenu(this.groupKey(row.item.group!, row.item.completed)),
            this.downloadMenuOptions(this.groupKey(row.item.group!, row.item.completed)))
      }
    }
    .width('100%')
    // Equal insets keep the cover's left corners concentric with the card.
    .padding({ left: DOWNLOAD_CARD_COVER_INSET, right: ThemeConstants.SPACE_LG,
      top: DOWNLOAD_CARD_COVER_INSET, bottom: DOWNLOAD_CARD_COVER_INSET })
    .alignItems(VerticalAlign.Center)
  }

  private appendDownloadRows(rows: DownloadListRow[], groups: DownloadComicGroup[], completed: boolean): void {
    if (groups.length === 0) return
    const key = this.sectionKey(completed)
    const isDisclosing = this.disclosure.section === key
    const section: DownloadListRow = {
      key,
      kind: DownloadListRowKind.SECTION,
      completed,
      first: rows.length === 0,
      last: false,
      disclosureRows: isDisclosing ? [] : undefined,
    }
    rows.push(section)
    const limit = this.disclosure.rowLimit(key, !this.collapsedSections.has(key), Number.MAX_SAFE_INTEGER)
    const body = section.disclosureRows ?? rows
    const start = body.length
    for (const group of groups) {
      const remaining = limit - (body.length - start)
      if (remaining <= 0) break
      this.appendDownloadGroupRows(body, group, completed, remaining - 1)
    }
  }

  private appendDownloadGroupRows(rows: DownloadListRow[], group: DownloadComicGroup, completed: boolean,
    chapterLimit: number): void {
    const key = this.groupKey(group, completed)
    const expanded = this.expandedGroups.has(key)
    const isDisclosing = this.disclosure.section === key
    const work: DownloadListRow = {
      key,
      kind: DownloadListRowKind.GROUP,
      group,
      completed,
      first: true,
      last: !expanded || isDisclosing,
      disclosureRows: isDisclosing ? [] : undefined,
    }
    rows.push(work)
    const body = work.disclosureRows ?? rows
    const count = this.disclosure.rowLimit(key, expanded, Math.min(group.entries.length, chapterLimit))
    for (let index = 0; index < count; index += 1) {
      const chapterKey = this.rowKey(group.entries[index])
      body.push({
        key: key + ':' + chapterKey,
        kind: DownloadListRowKind.CHAPTER,
        completed,
        chapterKey,
        chapterEntry: group.entries[index],
        first: index === 0,
        last: index === group.entries.length - 1,
      })
    }
  }

  @Computed
  private get downloadListRows(): DownloadListRow[] {
    const rows: DownloadListRow[] = []
    this.appendDownloadRows(rows, this.activeDownloadGroups, false)
    this.appendDownloadRows(rows, this.completedDownloadGroups, true)
    return rows
  }

  @Builder
  private DownloadChapterCard(row: RepeatItem<DownloadListRow>) {
    Column() {
      if (row.item.first) {
        Divider()
          .strokeWidth(0.5)
          .color(ThemeConstants.DIVIDER)
          .margin({ left: ThemeConstants.SPACE_LG, right: ThemeConstants.SPACE_LG })
      }
      this.DownloadChapterRow(row)
    }
    .width('100%')
    .backgroundColor(ThemeConstants.CARD)
    .borderRadius({
      bottomLeft: row.item.last ? ThemeConstants.RADIUS_CARD : 0,
      bottomRight: row.item.last ? ThemeConstants.RADIUS_CARD : 0,
    })
    .clip(true)
  }

  @Builder
  private DownloadWorkOrChapter(row: RepeatItem<DownloadListRow>) {
    if (row.item.kind === DownloadListRowKind.GROUP && row.item.group !== undefined) {
      Column() {
        Column() {
          this.DownloadGroupHeader(row)
          if (row.item.disclosureRows !== undefined) {
            ListDisclosureContent({ progress: this.disclosure.progress, heightBudget: this.disclosure.heightBudget,
              content: () => { this.DisclosingChapters(row) } })
              .width('100%')
              .clip(true)
              .hitTestBehavior(HitTestMode.None)
          }
        }
        .width('100%')
        .backgroundColor(ThemeConstants.CARD)
        .borderRadius({
          topLeft: ThemeConstants.RADIUS_CARD, topRight: ThemeConstants.RADIUS_CARD,
          bottomLeft: row.item.last ? ThemeConstants.RADIUS_CARD : 0,
          bottomRight: row.item.last ? ThemeConstants.RADIUS_CARD : 0,
        })
        .clip(true)
      }
      .width('100%')
      .padding({ top: ThemeConstants.SPACE_MD })
    } else if (row.item.chapterKey !== undefined) {
      this.DownloadChapterCard(row)
    }
  }

  @Builder
  private DisclosingChapters(row: RepeatItem<DownloadListRow>) {
    Repeat<DownloadListRow>(row.item.disclosureRows ?? [])
      .each((chapter: RepeatItem<DownloadListRow>) => { this.DownloadChapterCard(chapter) })
      .key((chapter: DownloadListRow): string => chapter.key)
  }

  @Builder
  private DisclosingSection(row: RepeatItem<DownloadListRow>) {
    Repeat<DownloadListRow>(row.item.disclosureRows ?? [])
      .each((item: RepeatItem<DownloadListRow>) => { this.DownloadWorkOrChapter(item) })
      .key((item: DownloadListRow): string => item.key)
  }

  @Builder
  private DownloadSectionHeader(row: RepeatItem<DownloadListRow>) {
    Column() {
      SectionHeader({ title: s(row.item.completed ? 'downloads_local_section' : 'downloads_tasks_section'),
        expanded: !this.collapsedSections.has(row.item.key),
        onToggle: (bottom?: number): void => { this.toggleSection(row.item.completed, bottom) } })
      if (row.item.disclosureRows !== undefined) {
        ListDisclosureContent({ progress: this.disclosure.progress, heightBudget: this.disclosure.heightBudget,
          content: () => { this.DisclosingSection(row) } })
        .width('100%')
        .clip(true)
        .hitTestBehavior(HitTestMode.None)
      }
    }
    .width('100%')
    .padding({ top: row.item.first ? 0 : ThemeConstants.SPACE_MD })
  }

  @Builder
  private DownloadListItem(row: RepeatItem<DownloadListRow>) {
    ListItem() {
      if (row.item.kind === DownloadListRowKind.SECTION) {
        this.DownloadSectionHeader(row)
      } else {
        this.DownloadWorkOrChapter(row)
      }
    }
    .width('100%')
    .attributeModifier(this.rowMotion.item(this.scroller, row.index))
    .zIndex(this.rowMotion.itemZIndex(this.scroller, row.index))
    .transition(TransitionEffect.IDENTITY)
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      SecondaryListScaffold({
        scroller: this.scroller,
        onVisibleContentChange: (start: VisibleListContentInfo): void => { this.firstVisible = start.itemIndexInGroup ?? 0 },
        listSpace: ThemeConstants.SPACE_MD,
        bottomPadding: ThemeConstants.SPACE_XL + (this.cbzQueue.status === undefined ? 0 :
          this.cbzStatusHeight + ThemeConstants.SPACE_MD),
        onScrollStart: () => { this.queueScrolling = true },
        onScrollStop: () => {
          this.queueScrolling = false
          if (this.queueRefreshPending) this.scheduleQueueRefresh()
        },
      }) {
        if (this.busyKey === 'rescan') {
          ListItem() {
            Row({ space: ThemeConstants.SPACE_SM }) {
              LoadingProgress().width(20).height(20).color(ThemeConstants.BRAND_PRIMARY)
              Text(s('downloads_rescan_in_progress'))
                .fontSize(ThemeConstants.FONT_SIZE_META)
                .fontColor(ThemeConstants.TEXT_SECONDARY)
            }.width('100%').padding(ThemeConstants.SPACE_MD)
          }
        }
        if (this.entries.length === 0) {
          ListItem() {
            this.EmptyState()
          }.transition(filterRowTransition())
        } else {
          ListItem() {
            this.QueueHeader()
          }
          if (this.visibleEntryList.length === 0) {
            ListItem() {
              this.EmptyState(this.hasActiveFilter())
            }.transition(filterRowTransition())
          }
          if (this.downloadListRows.length > 0) {
            ListItemGroup({ space: 0 }) {
              // Keep the RepeatItem wrapper through the builders so a recycled
              // node reads the current work, chapter, and menu target.
              // One range owns the full scroll extent. Nested repeats in several
              // groups can retain stale end offsets after a task changes section.
              Repeat<DownloadListRow>(this.downloadListRows)
                .each((row: RepeatItem<DownloadListRow>) => { this.DownloadListItem(row) })
                .key((row: DownloadListRow): string => row.key)
                .virtualScroll({ totalCount: this.downloadListRows.length })
            }
          }
        }
      }
      if (this.cbzQueue.status !== undefined) {
        Column() {
          this.CbzConversionStatus()
        }
        .width('100%')
        .padding({ left: ThemeConstants.SPACE_MD, right: ThemeConstants.SPACE_MD,
          bottom: this.safeArea.bottomAvoidHeight + ThemeConstants.SPACE_MD })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(ThemeConstants.BG_SUB)
    .onAreaChange((_old: Area, area: Area): void => { this.disclosure.setViewport(area) })
    .bindSheet($$this.archiveShown, this.ArchiveSheet, komaModalSheetOptions({
      height: SheetSize.MEDIUM, detents: [SheetSize.MEDIUM, SheetSize.LARGE],
      showClose: false, enableOutsideInteractive: false, scrollSizeMode: ScrollSizeMode.CONTINUOUS,
    }))
  }
}
