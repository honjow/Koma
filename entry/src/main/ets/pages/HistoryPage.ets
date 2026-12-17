import { komaToastOptions, komaAlertOptions } from '../theme/KomaPopupOptions'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { common } from '@kit.AbilityKit'
import { UIUtils } from '@kit.ArkUI'
import { MANGA_DETAIL_ROOT_TABS_ID } from '../navigation/MangaDetailTransitionCoordinator'
import { ReadingRecordSurface, ReadingRecordTransition, recordCardId } from '../navigation/ReadingRecordTransition'
import { connectMangaDetailTransition, MangaDetailTransitionState } from '../state/MangaDetailTransitionState'
import { MangaDetailTransitionCoverSource } from '../state/MangaDetailTransitionCoverSource'
import { ReaderCardEntry } from '../state/ReaderEntrySurface'
import { connectLibraryPrivacyState, LibraryPrivacyState } from '../state/LibraryPrivacyState'
import { privateLibraryCategoryIds, showLibraryComic, visibleLibraryMembership } from '../model/LibraryPrivacyVisibility'
import { CachedCoverImage, cachedCoverFailureKey, coverDecodeEdgeForDisplay } from '../components/CachedCoverImage'
import { connectLibraryCoverLayout, LibraryCoverLayoutState } from '../state/LibraryCoverLayoutState'
import { LibraryGridMotion } from '../state/LibraryGridMotion'
import { SecondaryListScaffold } from '../components/SecondaryListScaffold'
import { PullRefresh } from '../components/PullRefresh'
import { KomaActionButton } from '../components/ui/KomaActionButton'
import { KomaEmptyState } from '../components/ui/KomaEmptyState'
import { connectRemoteProgressSyncState, RemoteProgressSyncState } from '../state/RemoteProgressSyncState'
import { ThemeConstants } from '../theme/ThemeConstants'
import {
  ComicId,
  ComicSourceKind,
  comicDisplayCover,
  comicToLibraryItem,
  LibraryItem,
  ReadingProgress,
} from '../model/ComicModels'
import { LibraryStore } from '../model/LibraryStore'
import { loadHistoryPositions, loadHistoryWorks } from '../model/UserDataSnapshot'
import { HistoryLocalPositions, HistoryPositionRequest } from '../model/HistoryLocalPositions'
import { createSeededLibraryStore } from '../model/MockLibraryData'
import {
  appReaderSessionStore,
  HistoryRemoval,
  ReadingPresentationChange,
  ReaderSessionStore,
} from '../model/ReaderSessionStore'
import {
  SourceReadHistoryEntry,
  SourceReaderSessionRequest,
  sourceReaderSessionRequestFromHistory,
} from '../model/SourceReaderSession'
import { AppStrings } from '../i18n/AppStrings'
import { privateHistoryAlbum, privateLibraryName, privateWorkCover } from '../model/PrivateLibraryWork'
import { RemoteReadHistoryEntry } from '../model/RemoteReaderSession'
import { connectLanguageState, LanguageState } from '../state/LanguageState'
import { connectLayoutSafeArea, LayoutSafeAreaState } from '../state/LayoutSafeAreaState'
import { RootNavigationState } from '../state/RootNavigationState'
import { AppForegroundState, connectAppForegroundState } from '../state/AppForegroundState'
import { LibraryPageUpdateState } from '../state/LibraryPageUpdateState'
import { sourceDisplayName } from '../sourceRuntime/SourceRuntimeAppRegistry'

const MS_PER_MINUTE: number = 60 * 1000
const MS_PER_HOUR: number = 60 * MS_PER_MINUTE
const MS_PER_DAY: number = 24 * MS_PER_HOUR
const MS_PER_WEEK: number = 7 * MS_PER_DAY
const MS_PER_MONTH: number = 30 * MS_PER_DAY
const MS_PER_YEAR: number = 365 * MS_PER_DAY

const HISTORY_COVER_HEIGHT = 88
// The scaffold's top inset and HistoryHeader each occupy one native ListItem.
const HISTORY_FIRST_ROW = 2
// Keep short edits local. A large sync can move the entire history, far
// beyond the number of positional arguments a single splice can accept.
const HISTORY_MAX_SPLICE_ITEMS = 256

function s(name: string): string {
  return AppStrings.get(name)
}

type HistoryGroupKey = 'today' | 'yesterday' | 'last_7_days' | 'older'

interface HistorySection {
  key: HistoryGroupKey
  items: HistoryItem[]
}

interface HistorySectionLabel {
  title: string
  count: number
}

@ObservedV2
class HistoryRowContent {
  @Trace section?: HistorySectionLabel = undefined
  @Trace item?: HistoryItem = undefined
}

// Repeat needs a stable key for every slot, but it only reads the contents
// of mounted rows. Defer reactive state until that first read, then keep the
// same observation target through edits, date changes and reordering.
class HistoryListRow {
  readonly key: string
  private pending?: HistoryItem = undefined
  private observed?: HistoryRowContent = undefined

  constructor(key: string, item?: HistoryItem) {
    this.key = key
    this.pending = item
  }

  private content(): HistoryRowContent {
    if (this.observed === undefined) {
      this.observed = new HistoryRowContent()
      this.observed.item = this.pending
      this.pending = undefined
    }
    return this.observed
  }

  get section(): HistorySectionLabel | undefined {
    return this.content().section
  }

  set section(label: HistorySectionLabel | undefined) {
    this.content().section = label
  }

  get item(): HistoryItem | undefined {
    return this.content().item
  }

  update(item: HistoryItem): void {
    if (this.observed === undefined) this.pending = item
    else if (this.observed.item !== item) this.observed.item = item
  }
}

/**
 * History can project a normal shelf item or an un-shelved source reading
 * session.  This is a view model only; a source entry never pretends to be a
 * `Comic` in LibraryStore.
 */
interface HistoryItem {
  id: string
  comicId: ComicId
  title: string
  coverUri?: string
  sourceRuntimeId?: string
  sourceName: string
  sourceImageId?: string
  sourceMangaUrl?: string
  sourceKind?: ComicSourceKind
  remoteServerId?: string
  chapterCount: number
  pageCount: number
  lastReadAt?: number
  progress?: ReadingProgress
  sourceHistory?: SourceReadHistoryEntry
  remoteHistory?: RemoteReadHistoryEntry
}

// Resolve localized package metadata once per refresh. When a package
// is missing, two works from the same source can have different saved names.
class HistorySourceNames {
  private readonly names = new Map<string, Map<string, string>>()

  resolve(sourceId?: string, savedName?: string, historyName?: string): string {
    if (!sourceId) return ''
    const name = savedName?.trim() ?? ''
    const history = historyName?.trim() ?? ''
    const fallback = name && name !== sourceId ? name : history === sourceId ? '' : history
    let variants = this.names.get(sourceId)
    if (variants === undefined) {
      variants = new Map<string, string>()
      this.names.set(sourceId, variants)
    }
    const cached = variants.get(fallback)
    if (cached !== undefined) return cached
    const label = sourceDisplayName(sourceId, fallback)
    variants.set(fallback, label)
    return label
  }
}

@ComponentV2
export struct HistoryPage {
  @Param scroller: Scroller = new Scroller()
  @Event onRootScroll: (offset: number, state: ScrollState) => void = (_offset: number, _state: ScrollState) => {}
  @Param libraryStore: LibraryStore = createSeededLibraryStore()
  @Param libraryPageUpdates: LibraryPageUpdateState = new LibraryPageUpdateState()
  @Param libraryRevision: number = 0
  @Param active: boolean = false
  @Param returningFromReader: boolean = false
  @Param rootNavigation: RootNavigationState = new RootNavigationState()
  @Param readerSessionStore?: ReaderSessionStore = undefined
  @Param readerProgressRevision: number = 0
  @Param readingPresentationChange?: ReadingPresentationChange = undefined
  @Local private languageState: LanguageState = connectLanguageState()
  @Local private foreground: AppForegroundState = connectAppForegroundState()
  @Local private relativeNow: number = Date.now()
  private clockTimer: number = -1
  private mounted: boolean = false
  @Local private safeArea: LayoutSafeAreaState = connectLayoutSafeArea()
  @Local private remoteProgress: RemoteProgressSyncState = connectRemoteProgressSyncState()
  @Local private scrollEnabled: boolean = true
  @Local private coverLayout: LibraryCoverLayoutState = connectLibraryCoverLayout()
  private readonly rowMotion: LibraryGridMotion = new LibraryGridMotion()
  private firstVisible: number = 0
  // A label refresh can redraw a public subset while the tab is hidden.
  // Only a complete read establishes that a private category was loaded.
  private loadedPrivacyScope: string = ''
  private displayedPrivacyScope: string = ''
  private publishedDay?: number = undefined
  private publishedLocale: string = ''
  private historyItems: HistoryItem[] = []
  @Local private historyRows: HistoryListRow[] = []
  private pendingRows?: HistoryListRow[]
  @Local private historyReady: boolean = false
  private historyPreparation?: Promise<void>
  private presentedReadingRevision: number = -1
  private presentedLibraryRevision: number = -1
  private historyLookups = new WeakMap<LibraryStore, Set<ComicId>>()
  @Local private privacy: LibraryPrivacyState = connectLibraryPrivacyState()
  @Local private detailTransition: MangaDetailTransitionState = connectMangaDetailTransition()
  @Local private failedCoverUris: Set<string> = new Set<string>()
  @Event onOpenDetail: (comicId: ComicId, source?: SourceReadHistoryEntry, remote?: RemoteReadHistoryEntry) => void = () => {}
  @Event onOpenReader: (comicId: ComicId, chapterId: string | undefined, entry: ReaderCardEntry) => void = () => {}
  @Event onOpenSourceReader: (request: SourceReaderSessionRequest, entry: ReaderCardEntry) => void = () => {}
  @Event onOpenRemoteReader: (entry: RemoteReadHistoryEntry) => void = () => {}
  @Event onReadingStateChanged: (comicIds: string[]) => void = () => {}
  @Event onRefresh: () => Promise<void> = async () => {}

  @Monitor('active', 'rootNavigation.visible')
  private onActiveChanged(): void {
    if (this.active && this.rootNavigation.visible) {
      const scope = this.privacy.visibleCategoryId
      if (this.historyReady && this.currentMissingBooks() !== undefined &&
        (scope.length === 0 || scope === this.loadedPrivacyScope)) {
        const previous = this.historyItems
        this.onReaderProgressRevisionChanged()
        if (this.historyItems === previous) this.publishHistoryRows()
      } else this.reloadHistory('tab_active')
    } else {
      this.pendingRows = undefined
      this.rowMotion.cancelReorder()
    }
  }

  @Monitor('remoteProgress.syncRevision')
  private onRemoteProgressSyncRevChanged(): void {
    if (!this.active || !this.rootNavigation.visible) return
    void this.remoteProgress.syncRevision
    this.reloadHistory('bootstrap_sync')
  }

  @Monitor('readerProgressRevision')
  private onReaderProgressRevisionChanged(): void {
    // The last read can move Yesterday's row to Today before the reader
    // measures its return. Only the owning tab publishes behind this POP.
    if (!this.active || (!this.rootNavigation.visible && !this.returningFromReader) ||
      this.presentedReadingRevision === this.readerProgressRevision) return
    const change = this.readingPresentationChange
    if (change?.revision === this.readerProgressRevision && this.presentedReadingRevision + 1 === change.revision &&
      this.currentMissingBooks() !== undefined && this.loadedPrivacyScope === this.privacy.visibleCategoryId) {
      this.applyReadingChanges(change.comicIds)
      this.presentedReadingRevision = this.readerProgressRevision
    } else this.reloadHistory('reader_progress')
  }

  @Monitor('libraryRevision', 'privacy.categoryId', 'privacy.unlocked')
  private onVisibilityChanged(): void {
    if (this.active && this.rootNavigation.visible) this.reloadHistory('visibility_changed')
    else if (this.displayedPrivacyScope !== this.privacy.visibleCategoryId) this.restrictHistoryBeforeRead()
  }

  @Monitor('privacy.presenting')
  private onPresentationChanged(): void {
    if (this.displayedPrivacyScope !== this.privacy.visibleCategoryId) this.onVisibilityChanged()
  }

  @Computed
  private get privateCategoryIds(): Set<string> {
    void this.libraryRevision
    return privateLibraryCategoryIds(this.libraryStore.listCustomCategories())
  }

  private canShowHistory(comicId: ComicId, visibleCategoryId: string, missing?: Set<ComicId>): boolean {
    const categories = this.privateCategoryIds
    if (!showLibraryComic(this.libraryStore.getComicSummary(comicId, missing), categories, visibleCategoryId)) return false
    if (!categories.size || !comicId.startsWith('webdav:') || !comicId.includes(':comic:image:')) return true
    const album = privateHistoryAlbum(this.readerSessionStore?.getRemoteHistory(comicId), this.libraryStore, categories, visibleCategoryId)
    return !album || showLibraryComic(this.libraryStore.getComicSummary(album, missing), categories, visibleCategoryId)
  }

  private currentMissingBooks(): Set<ComicId> | undefined {
    return this.presentedLibraryRevision === this.libraryRevision ? this.historyLookups.get(this.libraryStore) : undefined
  }

  // A source or remote entry need not be shelved. Only the same history
  // snapshot can skip looking up a missing book. Always check live changes.
  private visibleHistory(items: HistoryItem[], unlocked: string = this.privacy.visibleCategoryId): HistoryItem[] {
    const categories = this.privateCategoryIds
    if (categories.size === 0 || items.length === 0) return items
    const missing = this.currentMissingBooks()
    const library = this.libraryStore
    if (missing === undefined) {
      const ids = items.map((item: HistoryItem): string => item.comicId)
      const parents = new Map<ComicId, ComicId>()
      for (const item of items) {
        const album = privateHistoryAlbum(item.remoteHistory, library, categories, unlocked)
        if (album) {
          parents.set(item.comicId, album)
          ids.push(album)
        }
      }
      const hidden = library.matchingMembershipIds(ids,
        (ids: string[] | undefined): boolean => !visibleLibraryMembership(ids, categories, unlocked))
      return items.filter((item: HistoryItem): boolean =>
        !hidden.has(item.comicId) && !hidden.has(parents.get(item.comicId) ?? ''))
    }
    return items.filter((item: HistoryItem): boolean => {
      const album = privateHistoryAlbum(item.remoteHistory, library, categories, unlocked)
      return showLibraryComic(library.getComicSummary(item.comicId, missing), categories, unlocked) &&
        (!album || showLibraryComic(library.getComicSummary(album, missing), categories, unlocked))
    })
  }

  private createReaderSessionStore(): ReaderSessionStore | undefined {
    if (this.readerSessionStore !== undefined) {
      return this.readerSessionStore
    }
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      if (context === undefined || context.filesDir === undefined || context.filesDir.length === 0) {
        console.info('[History] step=session_store_unavailable reason=context')
        return undefined
      }
      return appReaderSessionStore(context.filesDir)
    } catch (error) {
      void error
      console.info('[History] step=session_store_unavailable reason=context')
      return undefined
    }
  }

  // Revoke access before waiting for any book or local page query, including
  // one already in flight. Only the refreshed list can expand the scope.
  private restrictHistoryBeforeRead(): void {
    if (!this.historyReady) return
    const revoke = this.displayedPrivacyScope.length > 0 &&
      this.displayedPrivacyScope !== this.privacy.visibleCategoryId
    if (!revoke && (this.currentMissingBooks() !== undefined || this.privateCategoryIds.size === 0)) return
    const scope = revoke ? '' : this.displayedPrivacyScope
    let visible: HistoryItem[] = []
    try {
      visible = this.visibleHistory(this.historyItems, scope)
    } catch (error) {
      // An unavailable membership is not proof that a row is public.
      this.historyReady = false
      DiagnosticLogger.exception('history', 'verify_visibility_failed', error as Error)
    }
    // If a reorder was cancelled, the rendered rows can still include a
    // removed work even when every item of the new list is public.
    if (!revoke && this.historyReady && this.publishedDay !== undefined && visible.length === this.historyItems.length) return
    this.updateHistoryRows(visible, this.todayStartMs(), scope)
  }

  private reloadHistory(reason: string): void {
    this.restrictHistoryBeforeRead()
    if (this.historyPreparation !== undefined) return
    const sessionStore = this.createReaderSessionStore()
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    const library = this.libraryStore
    const revision = this.libraryRevision
    const current = (): boolean => this.libraryStore === library && this.libraryRevision === revision
    const missing = this.currentMissingBooks() ?? new Set<ComicId>()
    const local = new HistoryLocalPositions((checks: HistoryPositionRequest[]) => loadHistoryPositions(context, checks))
    const prepareWorks = (): Promise<void> | undefined => sessionStore === undefined || !current() ? undefined :
      library.prepareHistorySummaries(sessionStore, missing, (ids: ComicId[]) => loadHistoryWorks(context, ids), current, local)
    const positions = sessionStore?.prepareHistory(context)
    const preparation = positions === undefined ? prepareWorks() : positions.then(prepareWorks)
    if (preparation === undefined) {
      this.publishHistory(reason, sessionStore, missing)
      return
    }
    this.historyPreparation = preparation
    // Retain visible rows during snapshot preparation. A still-loading cold
    // history is not an empty history and must not replace its saved state.
    void preparation.catch((error: Error): void => {
      DiagnosticLogger.exception('history', 'prepare_snapshot_failed', error)
    }).then((): void => {
      if (this.historyPreparation !== preparation) return
      this.historyPreparation = undefined
      // Re-read live progress after the worker completes. A later turn may
      // have added a position or replaced the entire shelf in the meantime.
      if (!current()) {
        this.reloadHistory('shelf_replaced')
        return
      }
      this.publishHistory(reason, this.createReaderSessionStore(), missing, local)
    })
  }

  private publishHistory(reason: string, sessionStore?: ReaderSessionStore, missing: Set<ComicId> = new Set<ComicId>(),
    local?: HistoryLocalPositions): void {
    console.info(`[History] step=load_start reason=${reason}`)
    const sourceEntries = sessionStore?.listSourceHistory() ?? []
    const sourceByComic = new Map<ComicId, SourceReadHistoryEntry>()
    sourceEntries.forEach((entry: SourceReadHistoryEntry): void => { sourceByComic.set(entry.comicId, entry) })
    const progressByComicId: Map<ComicId, ReadingProgress> = new Map<ComicId, ReadingProgress>()
    if (sessionStore !== undefined) {
      sessionStore.listProgress().forEach((progress: ReadingProgress): void => {
        progressByComicId.set(progress.comicId, progress)
      })
    }
    const library = this.libraryStore
    const names = new HistorySourceNames()
    const items: HistoryItem[] = []
    for (const item of library.listReadLibraryItems(progressByComicId, missing, local)) {
      const savedName = item.sourceRuntimeId ? library.getComicSummary(item.comicId)?.sourceMetadata?.sourceName : undefined
      items.push(this.libraryHistoryItem(item, names, savedName, sourceByComic.get(item.comicId)))
      progressByComicId.delete(item.comicId)
    }
    // Only shelf entries consume a position. The same unshelved position
    // can still project both a source record and a matching remote record.
    const shelfCount = items.length
    if (sessionStore !== undefined && progressByComicId.size > 0) {
      sourceEntries.forEach((entry: SourceReadHistoryEntry): void => {
        const progress = progressByComicId.get(entry.comicId)
        if (progress !== undefined) {
          items.push(this.sourceHistoryItem(sessionStore, entry, progress, names))
        }
      })
      sessionStore.listRemoteHistory().forEach((entry: RemoteReadHistoryEntry): void => {
        const progress = progressByComicId.get(entry.comicId)
        if (progress !== undefined && progress.chapterId === entry.chapterId) {
          items.push(this.remoteHistoryItem(entry, progress))
        }
      })
    }
    if (items.length > shelfCount) {
      items.sort((a: HistoryItem, b: HistoryItem): number => (b.lastReadAt ?? 0) - (a.lastReadAt ?? 0))
    }
    // History keeps every visible saved position; Repeat virtualizes the rendered rows.
    this.presentedReadingRevision = this.readerProgressRevision
    this.presentedLibraryRevision = this.libraryRevision
    this.historyLookups = new WeakMap<LibraryStore, Set<ComicId>>()
    this.historyLookups.set(this.libraryStore, missing)
    this.loadedPrivacyScope = this.privacy.visibleCategoryId
    this.publishHistoryItems(items)
    this.historyReady = true
    console.info(`[History] step=load_done count=${this.historyItems.length}`)
  }

  private applyReadingChanges(comicIds: ComicId[]): void {
    const store = this.createReaderSessionStore()
    if (store === undefined || comicIds.length === 0) return
    const changed = new Set(comicIds)
    const missing = this.currentMissingBooks() ?? new Set<ComicId>()
    this.libraryStore.loadWorkSummaries(Array.from(changed), missing)
    const dates = new Set<number | undefined>()
    const updates: HistoryItem[] = []
    const names = new HistorySourceNames()
    for (const id of changed) {
      const updated = this.historyItemsForWork(store, id, missing, names)
      // Preserve the original library/source/remote tie order on exact dates.
      if (updated.some((item: HistoryItem): boolean => dates.has(item.lastReadAt))) {
        this.reloadHistory('history_date_tie')
        return
      }
      for (const item of updated) {
        dates.add(item.lastReadAt)
        updates.push(item)
      }
    }
    // Compare each retained date once, even after a large sync. Two entries
    // for the same changed work retain their source-before-remote order.
    const next: HistoryItem[] = []
    for (const item of this.historyItems) {
      if (changed.has(item.comicId)) continue
      if (dates.has(item.lastReadAt)) {
        this.reloadHistory('history_date_tie')
        return
      }
      next.push(item)
    }
    for (const item of updates) next.push(item)
    this.publishHistoryItems(next.sort((a: HistoryItem, b: HistoryItem): number =>
      (b.lastReadAt ?? 0) - (a.lastReadAt ?? 0)))
  }

  private historyItemsForWork(store: ReaderSessionStore, id: ComicId, missing: Set<ComicId>,
    names: HistorySourceNames): HistoryItem[] {
    const progress = store.getProgress(id)
    if (progress === undefined) return []
    const comic = this.libraryStore.getComicSummary(id, missing)
    if (!showLibraryComic(comic, this.privateCategoryIds, this.privacy.visibleCategoryId)) return []
    const history = store.getSourceHistory(id)
    if (comic !== undefined) {
      return [this.libraryHistoryItem(comicToLibraryItem(comic, progress), names, comic.sourceMetadata?.sourceName, history)]
    }
    const rows: HistoryItem[] = []
    if (history !== undefined) rows.push(this.sourceHistoryItem(store, history, progress, names))
    const remote = store.getRemoteHistory(id)
    const album = privateHistoryAlbum(remote, this.libraryStore, this.privateCategoryIds, this.privacy.visibleCategoryId)
    if (remote?.chapterId === progress.chapterId && (!album ||
      showLibraryComic(this.libraryStore.getComicSummary(album, missing), this.privateCategoryIds, this.privacy.visibleCategoryId))) {
      rows.push(this.remoteHistoryItem(remote, progress))
    }
    return rows
  }

  private remoteHistoryItem(entry: RemoteReadHistoryEntry, progress: ReadingProgress): HistoryItem {
    const cover = privateWorkCover(entry.kind, entry.serverId, entry.resourceId, entry.comicId)
    return { id: `remote-history:${entry.comicId}`, comicId: entry.comicId, sourceKind: cover.sourceKind,
      coverUri: cover.coverUri, sourceImageId: cover.sourceImageId, title: entry.title,
      sourceName: privateLibraryName(cover.sourceKind), remoteServerId: entry.serverId, chapterCount: 1,
      pageCount: progress.totalPages, lastReadAt: progress.updatedAt, progress, remoteHistory: entry }
  }

  private libraryHistoryItem(item: LibraryItem, names: HistorySourceNames, savedName?: string,
    history?: SourceReadHistoryEntry): HistoryItem {
    return {
      id: item.id,
      comicId: item.comicId,
      title: item.title,
      coverUri: item.coverUri || history?.coverUri,
      sourceRuntimeId: item.sourceRuntimeId,
      sourceName: privateLibraryName(item.sourceKind) || names.resolve(item.sourceRuntimeId, savedName,
        history?.sourceId === item.sourceRuntimeId ? history?.sourceName : undefined),
      sourceMangaUrl: item.sourcePath,
      sourceImageId: item.sourceImageId,
      sourceKind: item.sourceKind,
      remoteServerId: item.remoteServerId,
      chapterCount: item.chapterCount,
      pageCount: item.pageCount,
      lastReadAt: item.lastReadAt,
      progress: item.progress,
    }
  }

  private sourceHistoryItem(store: ReaderSessionStore, saved: SourceReadHistoryEntry, progress: ReadingProgress,
    names: HistorySourceNames): HistoryItem {
    // Both reader APIs returned a copy. Only a stale chapter needs the
    // resume reconciliation that also drops an obsolete chapter title.
    const entry = saved.chapterId === progress.chapterId ? saved : store.getSourceHistoryForResume(saved.comicId) ?? saved
    return {
      id: `source-history:${entry.comicId}`,
      comicId: entry.comicId,
      title: entry.title,
      coverUri: entry.coverUri,
      sourceRuntimeId: entry.sourceId,
      sourceName: names.resolve(entry.sourceId, entry.sourceName),
      sourceMangaUrl: entry.mangaUrl,
      sourceImageId: entry.mangaId,
      chapterCount: 1,
      pageCount: progress.totalPages,
      lastReadAt: progress.updatedAt,
      progress,
      sourceHistory: entry,
    }
  }

  // The history can reuse every row when navigating back from footprints.
  // Invalidate the time text independently, without querying or reordering
  // the books. A change of calendar day also needs new group headings.
  @Monitor('active', 'rootNavigation.visible', 'foreground.active')
  private updateClock(): void {
    if (this.clockTimer !== -1) {
      clearInterval(this.clockTimer)
      this.clockTimer = -1
    }
    if (!this.mounted || !this.active || !this.rootNavigation.visible || !this.foreground.active) return
    this.refreshTime()
    this.clockTimer = setInterval((): void => { this.refreshTime() }, MS_PER_MINUTE)
  }

  private refreshTime(): void {
    this.relativeNow = Date.now()
    if (this.publishedDay !== undefined && this.publishedDay !== this.todayStartMs()) this.publishHistoryRows()
  }

  private relativeTime(timestampMs: number | undefined, now: number): string {
    if (timestampMs === undefined || timestampMs <= 0) {
      return ''
    }
    const diff = Math.max(0, now - timestampMs)
    if (diff < MS_PER_MINUTE) {
      return s('history_relative_just_now')
    }
    if (diff < MS_PER_HOUR) {
      return s('history_relative_minutes_ago').replace('%s', `${Math.floor(diff / MS_PER_MINUTE)}`)
    }
    if (diff < MS_PER_DAY) {
      return s('history_relative_hours_ago').replace('%s', `${Math.floor(diff / MS_PER_HOUR)}`)
    }
    if (diff < MS_PER_MONTH) {
      return s('history_relative_days_ago').replace('%s', `${Math.floor(diff / MS_PER_DAY)}`)
    }
    if (diff < MS_PER_YEAR) {
      return s('history_relative_months_ago').replace('%s', `${Math.floor(diff / MS_PER_MONTH)}`)
    }
    return s('history_relative_years_ago').replace('%s', `${Math.floor(diff / MS_PER_YEAR)}`)
  }

  private coverColor(item: HistoryItem): string {
    let hash = 0
    for (let index = 0; index < item.comicId.length; index += 1) {
      hash = (hash + item.comicId.charCodeAt(index)) % ThemeConstants.COVER_PALETTE.length
    }
    return ThemeConstants.COVER_PALETTE[hash]
  }

  private chapterText(item: HistoryItem): string {
    if (item.progress === undefined) {
      return s('history_chapter_count').replace('%s', `${item.chapterCount}`)
    }
    const sourceChapterTitle = (item.sourceHistory?.chapterTitle ?? item.remoteHistory?.chapterTitle)?.trim()
    if (sourceChapterTitle !== undefined && sourceChapterTitle.length > 0) {
      return sourceChapterTitle
    }
    if (item.sourceHistory !== undefined || item.remoteHistory !== undefined) {
      return s('history_chapter_read')
    }
    const chapterTitle = this.libraryStore.readComicChapterTitle(item.comicId, item.progress.chapterId)?.trim()
    if (chapterTitle !== undefined && chapterTitle.length > 0) {
      return chapterTitle
    }
    if (item.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE) {
      const saved = this.readerSessionStore?.getRemoteHistory(item.comicId)
      if (saved?.chapterId === item.progress.chapterId && saved.chapterTitle?.trim()) return saved.chapterTitle.trim()
    }
    return item.progress.chapterId.length > 0
      ? s('history_chapter_read')
      : s('history_chapter_count').replace('%s', `${item.chapterCount}`)
  }

  private progressText(item: HistoryItem): string {
    if (item.progress === undefined) {
      return s('history_page_chapter_count')
        .replace('%s', `${item.pageCount}`)
        .replace('%s', `${item.chapterCount}`)
    }
    const page = item.progress.pageIndex + 1
    const total = item.progress.totalPages > 0 ? item.progress.totalPages : item.sourceHistory !== undefined ? 0 : item.pageCount
    // A migrated position knows the corresponding chapter before the new
    // edition's images are loaded. Do not present that unknown size as "1 / 0".
    if (total <= 0) return this.chapterText(item)
    return s('history_page_progress')
      .replace('%s', `${page}`)
      .replace('%s', `${total}`)
      .replace('%s', this.chapterText(item))
  }

  private recordTransition(item: HistoryItem): ReadingRecordTransition {
    const id = item.id
    const comicId = item.comicId
    return new ReadingRecordTransition(this.getUIContext(), MANGA_DETAIL_ROOT_TABS_ID, 'item:' + id,
      (): ReadingRecordSurface | undefined => {
        if (!this.active || !this.historyReady || !this.privacy.presenting ||
          !this.canShowHistory(comicId, this.privacy.visibleCategoryId)) return undefined
        const match = this.historyItems.find((current: HistoryItem): boolean => current.id === id && current.comicId === comicId)
        return match ? { record: match, radius: ThemeConstants.RADIUS_CARD } : undefined
      })
  }

  private openHistoryDetail(item: HistoryItem): void {
    if (!this.canShowHistory(item.comicId, this.privacy.visibleCategoryId)) return
    const navigate = (): void => this.onOpenDetail(item.comicId, item.sourceHistory, item.remoteHistory)
    // These destinations resolve a server or an import before they can
    // choose a route. Never lend an in-flight detail token to that route.
    if (item.remoteHistory || item.comicId.startsWith('mihon:')) {
      navigate()
      return
    }
    const cover = new MangaDetailTransitionCoverSource()
    cover.uri = this.historyCoverUri(item) ?? ''
    cover.sourceRuntimeId = item.sourceRuntimeId ?? ''
    cover.sourceImageId = this.sourceImageIdForItem(item)
    cover.sourceKind = item.sourceKind
    cover.remoteServerId = item.remoteServerId ?? ''
    cover.sourceMangaUrl = item.sourceMangaUrl ?? ''
    cover.decodeMaxEdge = coverDecodeEdgeForDisplay(this.getUIContext(), HISTORY_COVER_HEIGHT, 192)
    this.recordTransition(item).detail(cover, navigate)
  }

  private openHistoryItem(item: HistoryItem): void {
    if (!this.canShowHistory(item.comicId, this.privacy.visibleCategoryId)) return
    const chapterId = item.progress === undefined ? undefined : item.progress.chapterId
    console.info(`[History] step=open_resume comic=${item.comicId} chapter=${chapterId ?? ''} page=${item.progress?.pageIndex ?? 0}`)
    if (item.remoteHistory !== undefined) {
      this.onOpenRemoteReader(item.remoteHistory)
      return
    }
    if (item.sourceHistory !== undefined) {
      const request = sourceReaderSessionRequestFromHistory(item.sourceHistory)
      if (request !== undefined) {
        this.onOpenSourceReader(request, this.recordTransition(item).reader())
      }
      return
    }
    this.onOpenReader(item.comicId, chapterId, this.recordTransition(item).reader())
  }

  private removeHistoryItem(item: HistoryItem, mode: HistoryRemoval): void {
    if (!this.canShowHistory(item.comicId, this.privacy.visibleCategoryId)) return
    const sessionStore = this.createReaderSessionStore()
    if (sessionStore === undefined) {
      return
    }
    if (!sessionStore.removeHistoryEntries([item.comicId], false, mode)) {
      this.showHistorySaveFailed()
      return
    }
    // Index publishes this committed work to history and the shelf together.
    // Locally filtering as well would schedule two removals of the same slot.
    this.onReadingStateChanged([item.comicId])
    console.info('[History] step=remove_item')
  }

  private confirmRemoveHistoryItem(item: HistoryItem): void {
    this.showHistoryActions(item.title, false, (mode: HistoryRemoval): void => {
      this.removeHistoryItem(item, mode)
    }, item.comicId.startsWith('suwayomi:'))
  }

  private showHistoryActions(target: string, bulk: boolean, apply: (mode: HistoryRemoval) => void,
    includesSuwayomi: boolean): void {
    this.getUIContext().showAlertDialog(komaAlertOptions({
      title: target,
      message: s('history_remove_message'),
      buttonDirection: DialogButtonDirection.VERTICAL,
      buttons: [
        { value: s(bulk ? 'history_remove_all' : 'history_remove_title'), action: () => { apply('dismiss') } },
        { value: s('history_erase'), fontColor: ThemeConstants.DANGER,
          action: () => { this.confirmEraseHistory(target, apply, includesSuwayomi) } },
        { value: s('common_cancel'), action: () => {} },
      ],
    }))
  }

  private confirmEraseHistory(target: string, apply: (mode: HistoryRemoval) => void, includesSuwayomi: boolean): void {
    this.getUIContext().showAlertDialog(komaAlertOptions({
      title: s('history_erase_title'),
      message: target + '\n' + s('history_erase_message') +
        (includesSuwayomi ? '\n' + s('suwayomi_history_erase_note') : ''),
      autoCancel: true,
      primaryButton: {
        value: s('common_cancel'),
        action: () => {},
      },
      secondaryButton: {
        value: s('common_clear'),
        fontColor: ThemeConstants.DANGER,
        action: () => {
          apply('erase')
        },
      },
    }))
  }

  private clearHistory(confirmed: Set<ComicId>, mode: HistoryRemoval): void {
    const sessionStore = this.createReaderSessionStore()
    if (sessionStore === undefined) {
      return
    }
    let comicIds: ComicId[]
    try {
      // Recheck the confirmed public works. Never widen the selection to
      // arrivals during the dialog, hidden history or time-only records.
      const ids = sessionStore.listAllHistoryComicIds().filter((id: ComicId): boolean => confirmed.has(id))
      const missing = new Set<ComicId>()
      this.libraryStore.loadWorkSummaries(ids, missing)
      comicIds = ids.filter((id: ComicId): boolean => this.canShowHistory(id, '', missing))
    } catch (_error) {
      this.showHistorySaveFailed()
      return
    }
    if (comicIds.length === 0) return
    if (!sessionStore.removeHistoryEntries(comicIds, true, mode)) {
      this.showHistorySaveFailed()
      return
    }
    this.onReadingStateChanged(comicIds)
    console.info('[History] step=clear')
  }

  private showHistorySaveFailed(): void {
    try {
      this.getUIContext().getPromptAction().showToast(komaToastOptions({ message: s('reader_progress_save_failed') }))
    } catch (_error) {
    }
    DiagnosticLogger.warn('history_page', 'remove_failed', '[History] step=remove_failed reason=persistence')
  }

  private confirmClearHistory(): void {
    const confirmed = new Set<ComicId>(this.visibleHistory(this.historyItems, '')
      .map((item: HistoryItem): ComicId => item.comicId))
    if (confirmed.size === 0) return
    this.showHistoryActions(s('history_clear_title').replace('%s', String(confirmed.size)), true, (mode: HistoryRemoval): void => {
      this.clearHistory(confirmed, mode)
    }, Array.from(confirmed).some((key: ComicId): boolean => key.startsWith('suwayomi:')))
  }

  private todayStartMs(): number {
    const now = new Date()
    return new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime()
  }

  private historyGroupKey(timestampMs: number | undefined, todayStart: number): HistoryGroupKey {
    if (timestampMs === undefined || timestampMs <= 0) {
      return 'older'
    }
    if (timestampMs >= todayStart) {
      return 'today'
    }
    if (timestampMs >= todayStart - MS_PER_DAY) {
      return 'yesterday'
    }
    if (timestampMs >= todayStart - MS_PER_WEEK) {
      return 'last_7_days'
    }
    return 'older'
  }

  private historyGroupTitle(key: HistoryGroupKey): string {
    if (key === 'today') {
      return s('history_group_today')
    }
    if (key === 'yesterday') {
      return s('history_group_yesterday')
    }
    if (key === 'last_7_days') {
      return s('history_group_last_7_days')
    }
    return s('history_group_older')
  }

  private historySections(visible: HistoryItem[], todayStart: number): HistorySection[] {
    const sectionKeys: HistoryGroupKey[] = ['today', 'yesterday', 'last_7_days', 'older']
    const groups: Record<string, HistoryItem[]> = {}
    for (const key of sectionKeys) groups[key] = []
    for (const item of visible) {
      groups[this.historyGroupKey(item.lastReadAt, todayStart)].push(item)
    }
    const sections: HistorySection[] = []
    for (const key of sectionKeys) {
      if (groups[key].length > 0) sections.push({ key, items: groups[key] })
    }
    return sections
  }

  private publishHistoryItems(items: HistoryItem[]): void {
    if (this.loadedPrivacyScope !== this.privacy.visibleCategoryId) this.loadedPrivacyScope = ''
    this.historyItems = this.visibleHistory(items)
    this.updateHistoryRows(this.historyItems)
  }

  @Monitor('languageState.effectiveLocale')
  private publishHistoryRows(): void {
    // A tab return can reuse the rendered order, but must still recheck
    // live memberships. A filtered subset is never proof of a complete list.
    if (!this.historyReady) return
    const scope = this.privacy.visibleCategoryId
    if (scope.length > 0 && this.loadedPrivacyScope !== scope) {
      this.onVisibilityChanged()
      return
    }
    const visible = this.visibleHistory(this.historyItems)
    const day = this.todayStartMs()
    if (this.publishedDay === day && this.publishedLocale === this.languageState.effectiveLocale &&
      this.displayedPrivacyScope === this.privacy.visibleCategoryId && visible.length === this.historyItems.length) return
    this.updateHistoryRows(visible, day)
  }

  private updateHistoryRows(visible: HistoryItem[], day: number = this.todayStartMs(), restrictedScope?: string): void {
    // A reorder scheduled for the next frame can be cancelled on leaving
    // this tab. Only a committed list can skip work on the next activation.
    this.publishedDay = undefined
    const locale = this.languageState.effectiveLocale
    const committed = (): void => {
      if (visible.length === this.historyItems.length) {
        this.publishedDay = day
        this.publishedLocale = locale
      }
    }
    // A lock or unlock replaces visibility immediately. Never keep old
    // private rows alive for a frame to animate a change of scope.
    const scope = restrictedScope ?? this.privacy.visibleCategoryId
    const scopeChanged = restrictedScope !== undefined || scope !== this.displayedPrivacyScope
    this.displayedPrivacyScope = scope
    // Only read the raw slots during this synchronous diff. Publish through
    // @Local and resolve motion anchors against the live list, even on retry.
    const current = UIUtils.getTarget(this.historyRows)
    const existing = new Map<string, HistoryListRow>()
    for (const row of current) existing.set(row.key, row)
    const rows: HistoryListRow[] = []
    this.historySections(visible, day).forEach((section: HistorySection): void => {
      const key = `group:${section.key}`
      const header = existing.get(key) ?? new HistoryListRow(key)
      const title = this.historyGroupTitle(section.key)
      const count = section.items.length
      // A reused label must not retain the previous day's entire item array.
      if (header.section?.title !== title || header.section.count !== count) {
        header.section = { title, count }
      }
      rows.push(header)
      for (const item of section.items) {
        const key = `item:${item.id}`
        const row = current.length > 0 ? existing.get(key) : undefined
        if (row === undefined) rows.push(new HistoryListRow(key, item))
        else {
          row.update(item)
          rows.push(row)
        }
      }
    })
    // Repeat observes row fields independently. Change list slots only when
    // records really move or date headers enter or leave the list.
    let start = 0
    while (start < current.length && start < rows.length && current[start] === rows[start]) start++
    let oldEnd = current.length
    let newEnd = rows.length
    while (oldEnd > start && newEnd > start && current[oldEnd - 1] === rows[newEnd - 1]) {
      oldEnd--
      newEnd--
    }
    if (oldEnd === start && newEnd === start) {
      this.pendingRows = undefined
      this.rowMotion.cancelReorder()
      committed()
      return
    }
    // A sync receipt and a local edit can both diff the same displayed slots
    // before ArkUI publishes either layout. Only the latest order may splice.
    this.pendingRows = rows
    const publish = (): number => {
      if (this.pendingRows !== rows) return HISTORY_FIRST_ROW + this.historyRows.length
      this.pendingRows = undefined
      if (newEnd - start > HISTORY_MAX_SPLICE_ITEMS ||
        (start === 0 && oldEnd === this.historyRows.length && newEnd === rows.length)) {
        this.historyRows = rows
      } else {
        this.historyRows.splice(start, oldEnd - start, ...rows.slice(start, newEnd))
      }
      committed()
      return HISTORY_FIRST_ROW + rows.length
    }
    if (!this.historyReady || !this.active || !this.rootNavigation.visible || scopeChanged || rows.length === 0) {
      this.rowMotion.cancelReorder()
      publish()
      return
    }
    // Group labels move with their dates. A record keeps its own key when
    // moving from Yesterday to Today, even when its previous label vanishes.
    this.rowMotion.reorder(this.getUIContext(), {
      scroller: this.scroller,
      itemCount: this.historyRows.length === 0 ? 0 : HISTORY_FIRST_ROW + this.historyRows.length,
      motion: this.coverLayout.layoutMotion,
      comicIdAt: (index: number): string | undefined => this.historyRows[index - HISTORY_FIRST_ROW]?.key,
    }, Math.max(HISTORY_FIRST_ROW, this.firstVisible), publish)
  }

  private coverFailureKey(item: HistoryItem, uri: string): string {
    return cachedCoverFailureKey(uri, item.sourceRuntimeId, this.sourceImageIdForItem(item),
      item.sourceKind, item.remoteServerId, item.sourceMangaUrl)
  }

  private shouldShowCoverUri(item: HistoryItem): boolean {
    const uri = this.historyCoverUri(item)
    return !!uri && !this.failedCoverUris.has(this.coverFailureKey(item, uri))
  }

  // Keep failures scoped to the exact request, across recycled rows. A ready
  // image only clears that request and need not touch the catalog on a clean page.
  private setCoverFailure(item: HistoryItem, failed: boolean): void {
    if (!failed && this.failedCoverUris.size === 0) return
    const uri = this.historyCoverUri(item)
    if (!uri) return
    const key = this.coverFailureKey(item, uri)
    if (failed) this.failedCoverUris.add(key)
    else this.failedCoverUris.delete(key)
  }

  private sourceImageIdForItem(item: HistoryItem): string {
    return item.sourceImageId ?? item.comicId
  }

  @Builder
  private EmptyHistory() {
    KomaEmptyState({
      icon: $r('sys.symbol.clock'),
      title: s('history_empty_title'),
      message: s('history_empty_message'),
      showAction: false,
    })
  }

  private historyCoverUri(item: HistoryItem): string | undefined {
    if (item.sourceKind !== ComicSourceKind.LOCAL_ARCHIVE && item.sourceKind !== ComicSourceKind.LOCAL_FOLDER) return item.coverUri
    void this.libraryPageUpdates.workCoverRevision(item.comicId, item.sourceKind)
    const comic = this.libraryStore.getComicSummary(item.comicId)
    return comic === undefined ? item.coverUri : comicDisplayCover(comic) || item.coverUri
  }

  @Builder
  private Cover(row: RepeatItem<HistoryListRow>) {
    Stack({ alignContent: Alignment.Center }) {
      if (!this.shouldShowCoverUri(row.item.item!)) {
        if (row.item.item!.remoteHistory || row.item.item!.sourceKind === ComicSourceKind.KOMGA_REMOTE ||
          row.item.item!.sourceKind === ComicSourceKind.KAVITA_REMOTE ||
          row.item.item!.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE ||
          row.item.item!.sourceKind === ComicSourceKind.OPDS_REMOTE ||
          row.item.item!.sourceKind === ComicSourceKind.WEBDAV_REMOTE) {
          SymbolGlyph($r('sys.symbol.book'))
            .fontSize(ThemeConstants.FONT_SIZE_H1)
            .fontColor([ThemeConstants.TEXT_ON_BRAND])
        } else {
          Text('K')
            .fontSize(ThemeConstants.FONT_SIZE_H1)
            .fontWeight(FontWeight.Bold)
            .fontColor(ThemeConstants.TEXT_ON_BRAND)
        }
      }
      if ((this.historyCoverUri(row.item.item!) ?? '').length > 0) {
        CachedCoverImage({
          // Repeat may bind this slot to another work before its image loads.
          // Never let the last bitmap cover the new work's placeholder on failure.
          coverOwnerId: row.item.item!.comicId,
          uri: this.historyCoverUri(row.item.item!) ?? '',
          objectFit: ImageFit.Cover,
          sourceRuntimeId: row.item.item!.sourceRuntimeId ?? '',
          sourceImageId: this.sourceImageIdForItem(row.item.item!),
          sourceKind: row.item.item!.sourceKind,
          remoteServerId: row.item.item!.remoteServerId ?? '',
          sourceMangaUrl: row.item.item!.sourceMangaUrl ?? '',
          decodeMaxEdge: coverDecodeEdgeForDisplay(this.getUIContext(), HISTORY_COVER_HEIGHT, 192),
          onReady: () => { this.setCoverFailure(row.item.item!, false) },
          onError: () => { this.setCoverFailure(row.item.item!, true) },
        })
      }
    }
    .width(64)
    .height(HISTORY_COVER_HEIGHT)
    .borderRadius(ThemeConstants.RADIUS_CARD - ThemeConstants.SPACE_MD)
    .clip(true)
    .backgroundColor(this.coverColor(row.item.item!))
  }

  @Builder
  private HistoryGroupHeader(row: RepeatItem<HistoryListRow>) {
    Row() {
      Text(row.item.section!.title)
        .fontSize(ThemeConstants.FONT_SIZE_META)
        .fontWeight(FontWeight.Medium)
        .fontColor(ThemeConstants.TEXT_SECONDARY)
        .layoutWeight(1)
      Text(s('library_count_books').replace('%s', `${row.item.section!.count}`))
        .fontSize(ThemeConstants.FONT_SIZE_META)
        .fontColor(ThemeConstants.TEXT_SECONDARY)
    }
    .width('100%')
    .padding({ left: ThemeConstants.SPACE_XS, right: ThemeConstants.SPACE_XS })
  }

  @Builder
  private HistoryMetadata(row: RepeatItem<HistoryListRow>) {
    // Let a long source name shrink first so the existing time stays on this line.
    Row() {
      if (row.item.item!.sourceName.length > 0) {
        Text(row.item.item!.sourceName)
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontColor(ThemeConstants.TEXT_SECONDARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .flexShrink(1)
      }
      if ((row.item.item!.lastReadAt ?? 0) > 0) {
        Text((row.item.item!.sourceName.length > 0 ? ' · ' : '') + this.relativeTime(row.item.item!.lastReadAt, this.relativeNow))
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontColor(ThemeConstants.TEXT_SECONDARY)
          .maxLines(1)
          .flexShrink(0)
      }
    }
    .layoutWeight(1)
  }

  @Builder
  private HistoryRow(row: RepeatItem<HistoryListRow>) {
    Row({ space: ThemeConstants.SPACE_LG }) {
      Row() {
        this.Cover(row)
      }
        .id(recordCardId(MANGA_DETAIL_ROOT_TABS_ID, row.item.key) + '-cover')
        .onClick(() => { this.openHistoryDetail(row.item.item!) })

      Column({ space: ThemeConstants.SPACE_SM }) {
        Text(row.item.item!.title)
          .fontSize(ThemeConstants.FONT_SIZE_TITLE)
          .fontWeight(FontWeight.Medium)
          .fontColor(ThemeConstants.TEXT_PRIMARY)
          .width('100%')

        Text(this.progressText(row.item.item!))
          .fontSize(ThemeConstants.FONT_SIZE_META)
          .fontColor(ThemeConstants.TEXT_SECONDARY)
          .width('100%')

        Progress({
          value: Math.round((row.item.item!.progress?.progressRatio ?? 0) * 100),
          total: 100,
          type: ProgressType.Linear,
        })
          .height(4)
          .color(ThemeConstants.BRAND_PRIMARY)
          .backgroundColor(ThemeConstants.SOFT_TINT)

        Row() {
          this.HistoryMetadata(row)
          // This glyph and its native hit area are fixed for every row. Keep
          // KomaIconButton's ghost appearance without a dynamic icon owner.
          Button({ type: ButtonType.Circle, stateEffect: true }) {
            SymbolGlyph($r('sys.symbol.trash'))
              .fontSize(ThemeConstants.FONT_SIZE_HEADING)
              .fontWeight(FontWeight.Normal)
              .fontColor([ThemeConstants.TEXT_SECONDARY])
              .offset({ x: 0, y: 0 })
          }
          .width(24)
          .height(24)
          .backgroundColor(Color.Transparent)
          .accessibilityText('')
          .enabled(true)
          .opacity(1)
          .onClick(() => { this.confirmRemoveHistoryItem(row.item.item!) })
        }
        .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding({
      left: ThemeConstants.SPACE_MD,
      right: ThemeConstants.SPACE_MD,
      top: ThemeConstants.SPACE_MD,
      bottom: ThemeConstants.SPACE_MD,
    })
    .borderRadius(ThemeConstants.RADIUS_CARD)
    .backgroundColor(ThemeConstants.CARD)
    .alignItems(VerticalAlign.Center)
    .id(recordCardId(MANGA_DETAIL_ROOT_TABS_ID, row.item.key))
    .opacity(this.detailTransition.hidesSource(recordCardId(MANGA_DETAIL_ROOT_TABS_ID, row.item.key)) ? 0 : 1)
    .onClick(() => { this.openHistoryItem(row.item.item!) })
  }

  @Builder
  private HistoryHeader() {
    Row() {
      Text(s('history_recent_title'))
        .fontSize(ThemeConstants.FONT_SIZE_TITLE)
        .fontWeight(FontWeight.Medium)
        .fontColor(ThemeConstants.TEXT_PRIMARY)
        .layoutWeight(1)
      KomaActionButton({
        label: s('common_clear'),
        kind: 'ghost',
        compact: true,
        controlHeight: ThemeConstants.ACTION_CHIP_HEIGHT,
        action: () => {
          this.confirmClearHistory()
        },
      })
    }
    .width('100%')
  }

  aboutToAppear(): void {
    this.mounted = true
    this.updateClock()
    this.reloadHistory('appear')
  }

  aboutToDisappear(): void {
    this.mounted = false
    this.updateClock()
    this.pendingRows = undefined
    this.rowMotion.reset()
    this.historyPreparation = undefined
  }

  @Builder
  private HistoryList() {
    SecondaryListScaffold({
      scroller: this.scroller,
      onDidScroll: this.onRootScroll,
      onVisibleContentChange: (start: VisibleListContentInfo): void => { this.firstVisible = start.index },
      scrollEnabled: this.scrollEnabled,
      alwaysEnableEdgeSpring: false,
      listSpace: ThemeConstants.SPACE_MD,
      bottomPadding: ThemeConstants.SPACE_XL,
      floatingTabTailPadding: ThemeConstants.FLOATING_TAB_BAR_CLEARANCE,
    }) {
      if (this.historyReady && this.historyRows.length === 0) {
        ListItem() {
          this.EmptyHistory()
        }
      } else if (this.historyRows.length > 0) {
        ListItem() {
          this.HistoryHeader()
        }
        // Keep date headers and records at the same List level so one changed
        // record can move between dates without remounting its entire group.
        Repeat<HistoryListRow>(this.historyRows)
          .each((row: RepeatItem<HistoryListRow>) => {
            ListItem() {
              if (row.item.section !== undefined) {
                this.HistoryGroupHeader(row)
              } else {
                this.HistoryRow(row)
              }
            }
            .attributeModifier(this.rowMotion.item(this.scroller, HISTORY_FIRST_ROW + row.index))
            .zIndex(this.rowMotion.itemZIndex(this.scroller, HISTORY_FIRST_ROW + row.index))
          })
          .key((row: HistoryListRow): string => row.key)
          .virtualScroll()
      }
    }
  }

  build() {
    Column() {
      PullRefresh({
        scroller: this.scroller,
        indicatorTop: this.safeArea.topAvoidHeight + ThemeConstants.TITLE_BAR_HEIGHT / 2,
        onRefresh: async (): Promise<void> => {
          try {
            await this.onRefresh()
          } finally {
            this.relativeNow = Date.now()
            this.reloadHistory('pull_refresh')
          }
        },
        onScrollEnableChange: (enabled: boolean): void => { this.scrollEnabled = enabled },
      }) {
        this.HistoryList()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(ThemeConstants.BG_SUB)
  }
}
