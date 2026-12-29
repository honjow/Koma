import { common } from '@kit.AbilityKit'
import { pasteboard } from '@kit.BasicServicesKit'
import { SymbolGlyphModifier } from '@kit.ArkUI'
import { HdsNavigationMenuItemOptions } from '@kit.UIDesignKit'
import { CommentAiTask, CommentTranslationQueue, CommentTranslationSession, appendCommentText, commentKey, commentBatch } from '../readerTranslation/services/CommentTranslationSession'
import { CommentText, CommentTranslation, DiscussionPoints, SourceCommentsAiService } from '../readerTranslation/services/SourceCommentsAiService'
import { TextAiRequestOptions } from '../readerTranslation/services/TextAiRequest'
import { TextAiSettings } from '../readerTranslation/services/TextAiSettings'
import { connectLibraryCoverLayout, LibraryCoverLayoutState } from '../state/LibraryCoverLayoutState'
import { controlFeedback } from './ui/KomaChangingText'
import { TextAiContentMotion, textAiFailure } from './TextAiActions'
import { KomaManagedSheet, KomaSheetPresentation, createKomaSheetPresentation } from './KomaManagedSheet'
import { connectLanguageState, LanguageState } from '../state/LanguageState'
import { AppStrings } from '../i18n/AppStrings'
import { SourceRuntimeError, sourceFailureText } from '../model/SourceRuntimeError'
import { SourceComment, SourceCommentsPage, SourceCommentsTarget } from '../sourceRuntime/SourceCommentsContract'
import { loadSourceComments } from '../sourceRuntime/SourceCommentsService'
import { SourceRuntimeRegistry } from '../sourceRuntime/SourceRuntimeRegistry'
import { komaModalCardSurface, komaMenuOptions, komaShowToast, komaToastOptions } from '../theme/KomaPopupOptions'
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

// Scope the resize to mounted text. A newly loaded or recycled row starts at
// its current value, without replaying previous batches during a fling.
@ComponentV2
struct CommentBody {
  @Param spoiler: boolean = false
  @Require @Param value: string
  @Local private shown: string = ''
  @Local private motion: TextAiContentMotion = new TextAiContentMotion()
  @Local private layout: LibraryCoverLayoutState = connectLibraryCoverLayout()
  private visible: boolean = false

  private settle(): void {
    this.motion.reset()
    this.shown = this.value
  }

  aboutToAppear(): void { this.settle() }

  aboutToDisappear(): void {
    this.visible = false
    this.motion.reset()
  }

  @Monitor('value', 'layout.layoutMotion')
  private updateBody(): void {
    if (!this.visible || this.layout.layoutMotion === 'off') {
      this.settle()
      return
    }
    this.motion.change(this.getUIContext(), this.shown !== this.value, (): void => { this.shown = this.value })
  }

  build() {
    Text(this.shown)
      .fontSize(this.spoiler ? 12 : ThemeConstants.FONT_SIZE_BODY)
      .lineHeight(this.spoiler ? 17 : undefined)
      .fontColor(this.spoiler ? ThemeConstants.ORGANIZE_WARNING : ThemeConstants.TEXT_PRIMARY)
      .width('100%').opacity(this.motion.alpha).clip(true).accessibilityText(this.value)
      .onVisibleAreaChange([0.01], (visible: boolean): void => {
        this.visible = visible
        if (!visible) this.settle()
      })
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


  @Event onSettings: () => void = () => {}
  @Local private translated: CommentTranslationSession = new CommentTranslationSession()
  @Local private translating: boolean = false
  @Local private summarizing: boolean = false
  @Local private summary?: DiscussionPoints
  @Local private collapsed: boolean = false
  @Local private spoilers: boolean = false
  @Local private attribution: string = ''
  @Local private singleId: string = ''
  private list: Scroller = new Scroller()
  private visibleIds: Set<string> = new Set()
  private discussion: CommentAiTask = new CommentAiTask()
  private queue: CommentTranslationQueue = new CommentTranslationQueue({
    visible: (): boolean => this.alive && this.isVisible() && this.target === this.activeTarget,
    rows: (): CommentText[] => this.visibleTexts(true),
    translate: (rows: CommentText[], options: TextAiRequestOptions): Promise<CommentTranslation[]> => {
      const target = this.target
      return SourceCommentsAiService.translate(this.getUIContext().getHostContext() as common.UIAbilityContext,
        { sourceId: target.sourceId, mangaId: target.mangaId, chapterId: target.chapterId ?? '' }, rows, options)
    },
    publish: (view: CommentTranslationSession, busy: boolean, id: string): void => {
      // Never defer the queue snapshot, replace LazyForEach keys or scroll for
      // translation. Only discussion actions own a return to the top.
      const publish = (): void => {
        this.translated = view
        this.translating = busy
        this.singleId = id
      }
      if (this.alive && this.isVisible() && this.visibleIds.size > 0) {
        this.getUIContext().animateTo(controlFeedback(), publish)
      } else {
        publish()
      }
    },
    failure: (error: Error): void => textAiFailure(this.getUIContext(), error, this.onSettings),
  })
  private activeTarget?: SourceCommentsTarget

  private visibleTexts(prioritizeViewport: boolean = false): CommentText[] {
    const visible: CommentText[] = []
    const remaining: CommentText[] = []
    for (let i = 0; i < this.commentCount; i++) {
      const row = this.rows.getData(i)
      const result = prioritizeViewport && !this.visibleIds.has(row.comment.id) ? remaining : visible
      appendCommentText(result, row.comment)
      if (row.thread?.expanded) {
        for (const reply of row.thread.items) appendCommentText(result, reply, row.comment.id)
      }
    }
    return visible.concat(remaining)
  }

  private toggleSummary(): void {
    if (this.collapsed) this.list.scrollEdge(Edge.Top)
    this.getUIContext().animateTo(controlFeedback(), (): void => {
      this.spoilers = false
      this.collapsed = !this.collapsed
    })
  }

  private async runSummary(): Promise<void> {
    if (!this.alive || !this.isVisible() || this.summarizing) return
    if (this.summary) {
      this.toggleSummary()
      return
    }
    const target = this.target
    const options = this.discussion.begin((): boolean => this.alive && this.isVisible() && this.target === target)
    this.getUIContext().animateTo(controlFeedback(), (): void => { this.summarizing = true })
    try {
      const rows = this.visibleTexts()
      if (rows.length < 3) throw new Error('text_ai_too_few')
      const subset = commentBatch(rows, 50, 24000)
      if (subset.length < 3) throw new Error('text_ai_invalid_input')
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      const model = TextAiSettings.load(context).modelId.split('/').pop() ?? ''
      const points = await SourceCommentsAiService.summarize(context,
        subset.map((row: CommentText): string => row.content), options)
      if (!options.current!()) return
      // Position the existing loading item first, outside the resize transaction.
      this.list.scrollEdge(Edge.Top)
      this.getUIContext().animateTo(controlFeedback(), (): void => {
        this.attribution = AppStrings.format('text_ai_based_on', subset.length) + ' · ' + model
        this.spoilers = false
        this.collapsed = false
        this.summarizing = false
        this.summary = points
      })
    } catch (error) {
      if (options.current!()) textAiFailure(this.getUIContext(), error as Error, this.onSettings)
    } finally {
      // A hidden sheet may remain mounted. Drop busy state even when the
      // request can no longer publish its result, without animating a hidden UI.
      if (this.summarizing) {
        if (options.current!()) {
          this.getUIContext().animateTo(controlFeedback(), (): void => { this.summarizing = false })
        } else {
          this.summarizing = false
        }
      }
      this.discussion.finish()
    }
  }

  private actions(): HdsNavigationMenuItemOptions[] {
    const active = this.translated.showing
    const label = !this.translated.batch ? 'text_ai_translate_page' :
      active ? 'text_ai_original' : 'text_ai_translated'
    return [
      { content: { label: s(label), icon: active ?
        new SymbolGlyphModifier($r('sys.symbol.translate')).fontColor([ThemeConstants.BRAND_PRIMARY]) :
        $r('sys.symbol.translate'), isEnabled: this.commentCount > 0,
        action: (): void => { void this.queue.toggleAll() } } },
      { content: { label: s('text_ai_summary'), icon: this.summary && !this.collapsed ?
        new SymbolGlyphModifier($r('sys.symbol.AI')).fontColor([ThemeConstants.BRAND_PRIMARY]) :
        $r('sys.symbol.AI'), isEnabled: !this.summarizing, action: (): void => { void this.runSummary() } } },
    ]
  }

  private copyComment(text: string): void {
    try {
      pasteboard.getSystemPasteboard().setDataSync(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text))
      komaShowToast(this.getUIContext(), komaToastOptions({ message: s('text_ai_copied') }))
    } catch (_error) {
      textAiFailure(this.getUIContext(), new Error('text_ai_copy_failed'), this.onSettings)
    }
  }

  @Builder
  private CommentMenu(comment: SourceComment, id: string) {
    Menu() {
      MenuItem({ content: s(!this.translated.has(id) ? 'text_ai_translate_comment' :
        this.translated.visible(id) ? 'text_ai_original' : 'text_ai_translated') })
        .enabled(!this.translating || this.translated.has(id))
        .onClick(() => { void this.queue.single(id) })
      MenuItem({ content: s('text_ai_copy') })
        .onClick(() => this.copyComment(this.translated.text(id, comment.content)))
    }
  }

  @Builder
  private SummaryLines(label: string, lines: string[], warning: boolean) {
    if (lines.length) {
      Row({ space: 7 }) {
        Column() {}.width(5).height(5).borderRadius(ThemeConstants.RADIUS_ROUND).margin({ top: 7 })
          .backgroundColor(warning ? ThemeConstants.ORGANIZE_WARNING : ThemeConstants.BRAND_PRIMARY)
        Text() {
          Span(label + '  ').fontWeight(FontWeight.Medium)
          Span(lines.join('\n'))
        }.fontSize(13).lineHeight(19).fontColor(ThemeConstants.TEXT_PRIMARY).layoutWeight(1)
      }.width('100%').alignItems(VerticalAlign.Top)
    }
  }

  @Builder
  private Discussion(points: DiscussionPoints) {
    Column({ space: 8 }) {
      Row({ space: 6 }) {
        SymbolGlyph($r('sys.symbol.AI')).fontSize(15).fontColor([ThemeConstants.BRAND_PRIMARY])
        Text(s('text_ai_points')).fontSize(14).fontWeight(FontWeight.Bold)
          .fontColor(ThemeConstants.BRAND_PRIMARY).layoutWeight(1)
        Text(s(this.collapsed ? 'common_expand' : 'common_collapse')).fontSize(12)
          .fontColor(ThemeConstants.TEXT_SECONDARY).onClick(() => this.toggleSummary())
      }.width('100%')
      if (!this.collapsed) {
        Column({ space: 8 }) {
          Text(points.sentiment).fontSize(13).lineHeight(19).fontWeight(FontWeight.Medium)
            .fontColor(ThemeConstants.TEXT_PRIMARY)
          this.SummaryLines(s('text_ai_highlights'), points.highlights, false)
          this.SummaryLines(s('text_ai_cautions'), points.cautions, true)
          if (points.spoilerMentions.length) {
            CommentBody({ spoiler: true, value: this.spoilers ? points.spoilerMentions.join('\n') :
              AppStrings.format('text_ai_reveal', points.spoilerMentions.length) })
              .width('100%').padding({ left: 10, right: 10, top: 8, bottom: 8 })
              .borderRadius(12).clip(true)
              .backgroundColor(ThemeConstants.ORGANIZE_WARNING_FILL)
              .transition(TransitionEffect.OPACITY)
              .onClick(() => {
                this.getUIContext().animateTo(controlFeedback(), (): void => { this.spoilers = !this.spoilers })
              })
          }
          Row({ space: 8 }) {
            Text(this.attribution).fontSize(11).fontColor(ThemeConstants.TEXT_SECONDARY).layoutWeight(1)
            Text(s('common_close')).fontSize(12).fontColor(ThemeConstants.TEXT_SECONDARY)
              .onClick(() => {
                this.getUIContext().animateTo(controlFeedback(), (): void => {
                  this.summary = undefined
                  this.spoilers = false
                })
              })
          }.width('100%')
        }.width('100%').alignItems(HorizontalAlign.Start).clip(true).transition(TransitionEffect.OPACITY)
      }
    }
    .width('100%').alignItems(HorizontalAlign.Start).padding(14)
    .backgroundColor(komaModalCardSurface()).borderRadius(ThemeConstants.RADIUS_CARD)
    .border({ width: 1, color: ThemeConstants.SOFT_TINT, radius: ThemeConstants.RADIUS_CARD })
    .clip(true).transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: -6 })))
  }

  aboutToAppear(): void {
    this.activeTarget = this.target
    this.alive = true
    void this.loadPage()
  }

  aboutToDisappear(): void {
    this.alive = false
    this.queue.stop()
    this.discussion.stop()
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
      void this.queue.resume()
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
    } else if (thread.expanded) {
      void this.queue.resume()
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
      if (!current()) return
      thread.append(page, cursor)
      if (thread.expanded) void this.queue.resume()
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
  private CommentContent(comment: SourceComment, id: string) {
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
      CommentBody({ value: comment.deleted === true ? s('source_comments_deleted') :
        this.translated.text(id, comment.content) })
      if ((this.translating && this.singleId === id) || this.translated.has(id)) {
        Row() {
          Stack({ alignContent: Alignment.Start }) {
            if (this.translating && this.singleId === id) {
              LoadingProgress().width(13).height(13).color(ThemeConstants.BRAND_PRIMARY)
                .transition(TransitionEffect.OPACITY)
            } else {
              Text(s(this.translated.visible(id) ? 'text_ai_original' : 'text_ai_translated'))
                .fontColor(ThemeConstants.BRAND_PRIMARY).fontSize(ThemeConstants.FONT_SIZE_CAPTION)
                .transition(TransitionEffect.OPACITY)
                .onClick(() => { void this.queue.single(id) })
            }
          }.height(20)
        }.width('100%').height(20).alignItems(VerticalAlign.Center).transition(TransitionEffect.OPACITY)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .bindMenu(this.CommentMenu(comment, id), komaMenuOptions())
    .enabled(!comment.deleted && comment.content.trim().length > 0)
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
          this.CommentContent(reply, commentKey(reply, comment.id))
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
      this.CommentContent(row.comment, commentKey(row.comment))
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
      additionalActions: this.actions(),
      scroller: this.list,
      onClose: this.onClose,
    }) {
      if (this.summary || this.summarizing) {
        ListItem() {
          Stack({ alignContent: Alignment.TopStart }) {
            if (this.summary) {
              this.Discussion(this.summary)
            } else {
              Row() { this.LoadingRow(s('text_ai_summary')) }.width('100%').transition(TransitionEffect.OPACITY)
            }
          }.width('100%').clip(true)
        }.transition(TransitionEffect.OPACITY)
      }
      LazyForEach(this.rows, (row: CommentRow) => {
        ListItem() {
          this.CommentCard(row)
        }
        .onVisibleAreaChange([0.01], (visible: boolean) => {
          if (visible) this.visibleIds.add(row.comment.id)
          else this.visibleIds.delete(row.comment.id)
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

// Both work and reader comments defer routing until the native sheet has actually disappeared.
@ComponentV2
export struct SourceCommentsHost {
  @Param shown: boolean = false
  @Param registry: SourceRuntimeRegistry = new SourceRuntimeRegistry()
  @Param target?: SourceCommentsTarget = undefined
  @Event isVisible: () => boolean = () => true
  @Event onClose: () => void = () => {}
  @Event onOpenTextAi: () => void = () => {}
  @Local private presentation: KomaSheetPresentation = createKomaSheetPresentation()
  private settingsPending: boolean = false

  aboutToAppear(): void { this.syncSheet() }

  @Monitor('shown')
  private syncSheet(): void {
    if (this.shown && this.target) this.presentation.open()
    else {
      this.settingsPending = false
      this.presentation.requestClose()
    }
  }

  build() {
    KomaManagedSheet({ presentation: this.presentation, anchorSize: 0,
      options: { height: SheetSize.LARGE, detents: [SheetSize.MEDIUM, SheetSize.LARGE],
        showClose: false, enableFloatingDragBar: true, enableOutsideInteractive: false,
        scrollSizeMode: ScrollSizeMode.CONTINUOUS },
      onClosed: (): void => {
        const route = this.settingsPending && this.isVisible()
        this.settingsPending = false
        this.onClose()
        if (route) this.onOpenTextAi()
      } }) {
      if (this.target) {
        SourceCommentsSheet({ registry: this.registry, target: this.target,
          isVisible: (): boolean => this.presentation.isOpen && this.isVisible(),
          onClose: (): void => this.presentation.requestClose(),
          onSettings: (): void => {
            if (!this.presentation.isOpen || !this.isVisible()) return
            this.settingsPending = true
            this.presentation.requestClose()
          } })
      }
    }
  }
}
