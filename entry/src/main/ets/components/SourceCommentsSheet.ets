import { connectLanguageState, LanguageState } from '../state/LanguageState'
import { AppStrings } from '../i18n/AppStrings'
import { SourceRuntimeError, sourceFailureText } from '../model/SourceRuntimeError'
import { SourceComment, SourceCommentsPage, SourceCommentsTarget } from '../sourceRuntime/SourceCommentsContract'
import { loadSourceComments } from '../sourceRuntime/SourceCommentsService'
import { SourceRuntimeRegistry } from '../sourceRuntime/SourceRuntimeRegistry'
import { komaModalCardSurface } from '../theme/KomaPopupOptions'
import { ThemeConstants } from '../theme/ThemeConstants'
import { KomaModalScaffold } from './KomaModalScaffold'
import { KomaActionButton } from './ui/KomaActionButton'
import { KomaEmptyState } from './ui/KomaEmptyState'

function s(name: string): string { return AppStrings.get(name) }

@ObservedV2
class CommentThread {
  @Trace expanded: boolean = false
  @Trace items: SourceComment[] = []
  @Trace loading: boolean = false
  @Trace errorText: string = ''
  @Trace nextCursor?: string = undefined
  loaded: boolean = false
  private loadedCursors: Set<string> = new Set()
  private ids: Set<string> = new Set()

  append(page: SourceCommentsPage, cursor?: string): void {
    if (cursor !== undefined) this.loadedCursors.add(cursor)
    this.nextCursor = page.nextCursor !== undefined && !this.loadedCursors.has(page.nextCursor)
      ? page.nextCursor : undefined
    const added: SourceComment[] = []
    for (const item of page.items) {
      if (this.ids.has(item.id)) continue
      this.ids.add(item.id)
      added.push(item)
    }
    if (added.length > 0) this.items = this.items.concat(added)
    this.loaded = true
  }
}

class CommentRow {
  readonly comment: SourceComment
  readonly thread?: CommentThread

  constructor(comment: SourceComment) {
    this.comment = comment
    if ((comment.replyCount ?? 0) > 0) this.thread = new CommentThread()
  }
}

// Append only the new rows. Keeping the list's mounted rows and its scroll
// anchor matters when paging from the last visible comment.
class CommentRows implements IDataSource {
  private rows: CommentRow[] = []
  private ids: Set<string> = new Set()
  private listeners: DataChangeListener[] = []

  totalCount(): number { return this.rows.length }
  getData(index: number): CommentRow { return this.rows[index] }
  lastId(): string | undefined { return this.rows[this.rows.length - 1]?.comment.id }

  registerDataChangeListener(listener: DataChangeListener): void {
    if (!this.listeners.includes(listener)) this.listeners.push(listener)
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    this.listeners = this.listeners.filter((current: DataChangeListener): boolean => current !== listener)
  }

  append(items: SourceComment[]): void {
    const index = this.rows.length
    for (const item of items) {
      if (this.ids.has(item.id)) continue
      this.ids.add(item.id)
      this.rows.push(new CommentRow(item))
    }
    const count = this.rows.length - index
    if (count === 0) return
    const operation: DataOperation = { type: DataOperationType.ADD, index, count }
    this.listeners.forEach((listener: DataChangeListener): void => { listener.onDatasetChange([operation]) })
  }
}

@ComponentV2
export struct SourceCommentsSheet {
  @Param registry: SourceRuntimeRegistry = new SourceRuntimeRegistry()
  @Param target: SourceCommentsTarget = { sourceId: '', mangaId: '', subtitle: '' }
  @Event onClose: () => void = () => {}
  @Event isVisible: () => boolean = () => true
  private rows: CommentRows = new CommentRows()
  @Local private commentCount: number = 0
  @Local private loading: boolean = true
  @Local private errorText: string = ''
  @Local private language: LanguageState = connectLanguageState()
  private nextCursor?: string
  private started: boolean = false
  private alive: boolean = false
  private loadedCursors: Set<string> = new Set()

  aboutToAppear(): void {
    this.alive = true
    void this.loadPage()
  }

  aboutToDisappear(): void {
    this.alive = false
  }

  private async loadPage(): Promise<void> {
    if (!this.alive || (this.started && (this.loading || (this.nextCursor === undefined && this.errorText.length === 0)))) return
    const cursor = this.nextCursor
    const target = this.target
    const current = (): boolean => this.alive && this.target === target && this.isVisible()
    this.started = true
    this.loading = true
    this.errorText = ''
    try {
      const page = await loadSourceComments(this.registry, target, cursor, current)
      if (!current()) return
      if (cursor !== undefined) this.loadedCursors.add(cursor)
      this.nextCursor = page.nextCursor !== undefined && !this.loadedCursors.has(page.nextCursor)
        ? page.nextCursor : undefined
      this.rows.append(page.items)
      this.commentCount = this.rows.totalCount()
    } catch (error) {
      if (!current()) return
      const fallback = s('source_comments_load_failed')
      this.errorText = error instanceof SourceRuntimeError ? sourceFailureText(error.diagnostic, fallback) : fallback
    } finally {
      if (current()) this.loading = false
    }
  }

  private toggleReplies(parentId: string, thread: CommentThread): void {
    thread.expanded = !thread.expanded
    if (thread.expanded && !thread.loaded && thread.errorText.length === 0) {
      void this.loadReplies(parentId, thread)
    }
  }

  private async loadReplies(parentId: string, thread: CommentThread): Promise<void> {
    if (!this.alive || !thread.expanded || thread.loading || (thread.loaded && thread.nextCursor === undefined)) return
    const cursor = thread.nextCursor
    const target = this.target
    // A collapsed thread retains its results for reopening in this sheet.
    // The sheet's lifetime and SourceCommentsService still guard stale responses.
    const current = (): boolean => this.alive && this.target === target && this.isVisible()
    thread.loading = true
    thread.errorText = ''
    try {
      const page = await loadSourceComments(this.registry, target, cursor, current, parentId)
      if (current()) thread.append(page, cursor)
    } catch (error) {
      if (!current()) return
      const fallback = s('source_comments_replies_load_failed')
      thread.errorText = error instanceof SourceRuntimeError ? sourceFailureText(error.diagnostic, fallback) : fallback
    } finally {
      if (current()) thread.loading = false
    }
  }

  private displayDate(value: string): string {
    if (!value.includes('T')) return value
    const time = Date.parse(value)
    if (!Number.isFinite(time)) return value
    return new Intl.DateTimeFormat(this.language.effectiveLocale,
      { year: 'numeric', month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' }).format(new Date(time))
  }

  @Builder
  private CommentContent(comment: SourceComment) {
    Column({ space: ThemeConstants.SPACE_SM }) {
      Row({ space: ThemeConstants.SPACE_SM }) {
        Text(comment.author || s('source_comments_unknown_author'))
          .fontSize(ThemeConstants.FONT_SIZE_BODY)
          .fontColor(ThemeConstants.TEXT_PRIMARY)
          .fontWeight(FontWeight.Medium)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        if (comment.createdAt) {
          Text(this.displayDate(comment.createdAt))
            .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
            .fontColor(ThemeConstants.TEXT_SECONDARY)
        }
      }
      .width('100%')
      Text(comment.deleted === true ? s('source_comments_deleted') : comment.content)
        .fontSize(ThemeConstants.FONT_SIZE_BODY)
        .fontColor(ThemeConstants.TEXT_PRIMARY)
        .width('100%')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private LoadingRow(label: string) {
    Row() {
      LoadingProgress().width(24).height(24).color(ThemeConstants.BRAND_PRIMARY)
    }
    .width('100%')
    .height(ThemeConstants.TOUCH_TARGET_SM)
    .justifyContent(FlexAlign.Center)
    .accessibilityText(label)
  }

  @Builder
  private CommentReplies(comment: SourceComment, thread: CommentThread) {
    KomaActionButton({
      label: thread.expanded ? s('source_comments_hide_replies') :
        AppStrings.format('source_comments_view_replies', comment.replyCount ?? 0),
      kind: 'ghost', compact: true, action: () => { this.toggleReplies(comment.id, thread) },
    })
    if (thread.expanded) {
      Column({ space: ThemeConstants.SPACE_LG }) {
        ForEach(thread.items, (reply: SourceComment) => {
          this.CommentContent(reply)
        }, (reply: SourceComment): string => reply.id)
        if (thread.loading) {
          this.LoadingRow(s('source_comments_loading_replies'))
        } else if (thread.errorText.length > 0) {
          Text(thread.errorText).fontSize(ThemeConstants.FONT_SIZE_BODY).fontColor(ThemeConstants.TEXT_SECONDARY)
          KomaActionButton({ label: s('common_retry'), kind: 'secondary', compact: true,
            action: () => { void this.loadReplies(comment.id, thread) } })
        } else if (thread.nextCursor !== undefined) {
          KomaActionButton({ label: s('common_load_more'), kind: 'ghost', compact: true,
            action: () => { void this.loadReplies(comment.id, thread) } })
        } else if (thread.loaded && thread.items.length === 0) {
          Text(s('source_comments_no_replies')).fontSize(ThemeConstants.FONT_SIZE_BODY)
            .fontColor(ThemeConstants.TEXT_SECONDARY)
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding({ left: ThemeConstants.SPACE_LG })
    }
  }

  @Builder
  private CommentCard(row: CommentRow) {
    Column({ space: ThemeConstants.SPACE_SM }) {
      this.CommentContent(row.comment)
      if (row.thread !== undefined) {
        this.CommentReplies(row.comment, row.thread)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(ThemeConstants.SPACE_LG)
    .borderRadius(ThemeConstants.RADIUS_CARD)
    .backgroundColor(komaModalCardSurface())
  }

  build() {
    KomaModalScaffold({
      title: s(this.target.chapterId === undefined ? 'source_comments_manga' : 'source_comments_chapter'),
      subtitle: this.target.subtitle,
      onClose: this.onClose,
    }) {
      LazyForEach(this.rows, (row: CommentRow) => {
        ListItem() {
          this.CommentCard(row)
        }
        .onVisibleAreaChange([0.01], (visible: boolean) => {
          if (visible && this.errorText.length === 0 && row.comment.id === this.rows.lastId() &&
            this.nextCursor !== undefined) void this.loadPage()
        })
      }, (row: CommentRow): string => row.comment.id)
      if (this.loading) {
        ListItem() {
          this.LoadingRow(s('source_comments_loading'))
        }
      } else if (this.errorText.length > 0) {
        ListItem() {
          Column({ space: ThemeConstants.SPACE_SM }) {
            Text(this.errorText).fontSize(ThemeConstants.FONT_SIZE_BODY).fontColor(ThemeConstants.TEXT_SECONDARY)
            KomaActionButton({ label: s('common_retry'), kind: 'secondary', action: () => { void this.loadPage() } })
          }
          .width('100%')
          .padding(ThemeConstants.SPACE_LG)
        }
      } else if (this.commentCount === 0) {
        ListItem() {
          KomaEmptyState({ title: s('source_comments_empty') })
        }
      }
    }
  }
}
