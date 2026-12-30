import type { SuwayomiWork } from '../model/SuwayomiWork'
import { ReaderEntrySurface } from './ReaderEntrySurface'
import { ChapterListPresentation } from '../components/ChapterListSection'
import { MangaChapterItem } from '../model/MangaDetailModels'

/**
 * Route-local page-management commands for one manga detail destination.
 *
 * The root HdsNavDestination owns its title bar while MangaDetailPage owns
 * the commands. Keep the bridge on this NavPath parameter so one detail route
 * never drives the title bar of another route still retained in the stack.
 */
export enum MangaDetailTitleAction {
  OPEN_PAGE_BOOKMARKS = 'open_page_bookmarks',
  SELECT_CHAPTERS = 'select_chapters',
  REVIEW_CHAPTER_ORDER = 'review_chapter_order',
  SELECT_ALL_CHAPTERS = 'select_all_chapters',
  DOWNLOAD_SELECTED_CHAPTERS = 'download_selected_chapters',
  MARK_SELECTED_CHAPTERS_READ = 'mark_selected_chapters_read',
  MARK_SELECTED_CHAPTERS_UNREAD = 'mark_selected_chapters_unread',
  DOWNLOAD_INCOMPLETE = 'download_incomplete',
  RETRY_FAILED_DOWNLOADS = 'retry_failed_downloads',
  RELOAD_SOURCE = 'reload_source',
  SERVER_LIBRARY = 'server_library',
  SERVER_CATEGORIES = 'server_categories',
  SERVER_QUEUE = 'server_queue',
  SERVER_DOWNLOAD_SELECTED = 'server_download_selected',
  OPEN_RELATED = 'open_related',
  OPEN_WEBVIEW = 'open_webview',
  SHARE_LINK = 'share_link',
  OPEN_BROWSER = 'open_browser',
  CHECK_LOCAL_LIBRARY_REFRESH = 'check_local_library_refresh',
  EXPORT_ORIGINAL = 'export_original',
  SHARE_ORIGINAL = 'share_original',
  RELINK_ORIGINAL = 'relink_original',
  EDIT_LOCAL_METADATA = 'edit_local_metadata',
  MIGRATE = 'migrate',
  EDIT_NOTES = 'edit_notes',
  EDIT_UPDATE_POLICY = 'edit_update_policy',
  SEARCH_COVER = 'search_cover',
  CHANGE_COVER = 'change_cover',
  ENHANCE_COVER = 'enhance_cover',
  RESTORE_COVER = 'restore_cover',
}

interface MangaDetailMenuBounds {
  width: number
  height: number
  right: number
  top: number
}

@ObservedV2
export class MangaDetailRouteChromeState extends ReaderEntrySurface {
  private static nextMenuId: number = 0
  readonly menuAnchorId: string = `manga-detail-more-${MangaDetailRouteChromeState.nextMenuId++}`
  readonly menuSurfaceId: string = `${this.menuAnchorId}-surface`
  readonly menuPositionId: string = `${this.menuAnchorId}-position`
  @Trace menuBounds: MangaDetailMenuBounds = { width: 0, height: 0, right: 0, top: 0 }
  // One visible destination owns one visit even when the Reader, a sheet or
  // a nested detail covers and reveals it several times.
  footprintVisit?: string
  readonly detailScroller: ListScroller = new ListScroller()
  readonly chapterScroller: ListScroller = new ListScroller()
  // The page monitors nested selection state to keep chapter actions in sync.
  @Trace chapterPresentation: ChapterListPresentation = new ChapterListPresentation()
  @Trace displayedChapters: MangaChapterItem[] = []
  @Trace pageBookmarkCount: number = 0
  @Trace pageBookmarkWork: string = ''
  @Trace chapterDownloadAvailable: boolean = false
  @Trace chapterOrderReviewAvailable: boolean = false
  @Trace selectedChapterDownloadEnabled: boolean = false
  @Trace visible: boolean = false
  // 系统密码保险箱只遮盖当前路由。保留已打开的表单，仍由 visible 控制新验证。
  @Trace formRouteActive: boolean = false

  setRouteVisibility(shown: boolean, covered: boolean = false): void {
    if (!covered) this.formRouteActive = shown
    this.visible = shown
  }

  @Trace resolvedTitle: string = ''
  @Trace showTitle: boolean = false
  @Trace pageActionsAvailable: boolean = false
  @Trace sourceReloadAvailable: boolean = false
  @Trace suwayomi?: SuwayomiWork
  @Trace relatedMangaAvailable: boolean = false
  @Trace webActionsAvailable: boolean = false
  @Trace linkShareBusy: boolean = false
  @Trace localRefreshAvailable: boolean = false
  @Trace originalFileAvailable: boolean = false
  @Trace linkedOriginal: boolean = false
  @Trace archiveBusy: boolean = false
  @Trace localMetadataAvailable: boolean = false
  @Trace migrationAvailable: boolean = false
  @Trace personalDataAvailable: boolean = false
  @Trace updatePolicyAvailable: boolean = false
  @Trace coverActionsAvailable: boolean = false
  @Trace coverEnhancementAvailable: boolean = false
  @Trace customCoverAvailable: boolean = false
  @Trace personalizationBusy: boolean = false
  @Trace localRefreshBusy: boolean = false
  @Trace requestedAction: MangaDetailTitleAction = MangaDetailTitleAction.RELOAD_SOURCE
  @Trace actionRequestSeq: number = 0

  @Computed
  get hasDisplayedChapters(): boolean {
    return this.displayedChapters.length > 0
  }

  allFilteredChaptersSelected(): boolean {
    return this.hasDisplayedChapters &&
      this.displayedChapters.every((chapter: MangaChapterItem): boolean =>
        this.chapterPresentation.selectedChapterIds.has(chapter.id))
  }

  toggleFilteredChapterSelection(): void {
    if (!this.chapterPresentation.selectionMode || !this.hasDisplayedChapters) return
    this.chapterPresentation.selectedChapterIds = this.allFilteredChaptersSelected() ?
      new Set<string>() : new Set<string>(this.displayedChapters.map((chapter: MangaChapterItem): string => chapter.id))
  }

  requestAction(action: MangaDetailTitleAction): void {
    this.requestedAction = action
    this.actionRequestSeq = this.actionRequestSeq + 1
  }
}
