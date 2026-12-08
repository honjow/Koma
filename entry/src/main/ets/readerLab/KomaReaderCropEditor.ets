import { ReaderCancellation, ReaderImageCropBounds } from '@reader-kit/core'
import { AppStrings } from '../i18n/AppStrings'
import { ThemeConstants } from '../theme/ThemeConstants'
import { komaToastOptions, komaShowToast } from '../theme/KomaPopupOptions'
import { ReaderTitleContent } from '../components/ReaderTitleContent'
import { KomaActionButton } from '../components/ui/KomaActionButton'
import { KomaIconButton } from '../components/ui/KomaIconButton'
import { KomaSelectionToolbar, KomaSelectionToolbarAction,
  SELECTION_TOOLBAR_CLEARANCE } from '../components/ui/KomaSelectionToolbar'
import { KomaReaderCropEdits, KomaReaderCropPreview, KomaReaderCropRule, KomaReaderManualCrop,
  readerCropMatchesPageShape } from '../model/ReaderManualCrop'

const HANDLE_SIZE = 36
// Match the existing ReaderChrome action targets for this temporary reading mode.
const READER_ACTION_SIZE: number = 44

class CropHandle {
  readonly x: number
  readonly y: number
  constructor(x: number, y: number) { this.x = x; this.y = y }
}

class CropPreviewFrame {
  readonly id: number
  readonly index: number
  readonly preview: KomaReaderCropPreview

  constructor(id: number, index: number, preview: KomaReaderCropPreview) {
    this.id = id
    this.index = index
    this.preview = preview
  }
}

const CROP_HANDLES: CropHandle[] = [new CropHandle(-1, -1), new CropHandle(0, -1), new CropHandle(1, -1),
  new CropHandle(-1, 0), new CropHandle(1, 0),
  new CropHandle(-1, 1), new CropHandle(0, 1), new CropHandle(1, 1)]

@ComponentV2
export struct KomaReaderCropEditor {
  @Require @Param pageIndex: number
  @Require @Param pageCount: number
  @Require @Param chapterId: string
  @Require @Param saved: KomaReaderManualCrop
  @Param chapterTitle: string = ''
  @Param canvasColor: ResourceColor = ThemeConstants.READER_BACKGROUND_BLACK
  @Param canvasInk: ResourceColor = Color.White
  @Param saving: boolean = false
  @Param topInset: number = 0
  @Param bottomInset: number = 0
  @Event loadPage: (index: number, cancellation: ReaderCancellation) => Promise<KomaReaderCropPreview> =
    async () => { throw new Error('reader_crop_preview_unavailable') }
  @Event onSave: (edits: KomaReaderCropEdits) => void = () => {}
  @Event onDraftChange: (dirty: boolean) => void = () => {}
  @Event onCancel: () => void = () => {}
  @Local private targetIndex: number = 0
  @Local private visibleFrame: CropPreviewFrame | null = null
  @Local private pendingFrame: CropPreviewFrame | null = null
  @Local private loading: boolean = false
  @Local private failed: boolean = false
  @Local private original: boolean = false
  @Local private draft: ReaderImageCropBounds = new ReaderImageCropBounds()
  @Local private dirty: boolean = false
  @Local private areaWidth: number = 0
  @Local private areaHeight: number = 0
  private dragStart: ReaderImageCropBounds = new ReaderImageCropBounds()
  private dragFrame: CropPreviewFrame | null = null
  private request: ReaderCancellation | null = null
  private frameId: number = 0
  private edits: KomaReaderCropEdits = new KomaReaderCropEdits()

  aboutToAppear(): void { this.showPage(this.pageIndex) }

  aboutToDisappear(): void {
    this.request?.cancel()
    this.request = null
    this.pendingFrame = null
  }

  private showPage(index: number): void {
    if (this.saving || index < 0 || index >= this.pageCount) return
    this.request?.cancel()
    this.request = null
    this.pendingFrame = null
    this.targetIndex = index
    this.failed = false
    if (this.visibleFrame?.index === index) {
      this.loading = false
      return
    }
    const request = new ReaderCancellation()
    this.request = request
    this.loading = true
    void this.loadPage(index, request).then((preview: KomaReaderCropPreview): void => {
      if (this.request === request) this.pendingFrame = new CropPreviewFrame(++this.frameId, index, preview)
    }).catch((): void => {
      if (this.request === request) this.failPreview()
    })
  }

  private showDecodedFrame(frame: CropPreviewFrame): void {
    if (this.pendingFrame !== frame) return
    // Keep the displayed image, page number and crop frame together until the next Image has pixels.
    this.readDraft(frame.preview)
    this.original = false
    this.visibleFrame = frame
    this.pendingFrame = null
    this.request = null
    this.loading = false
  }

  private failPreview(): void {
    this.request = null
    this.pendingFrame = null
    this.loading = false
    this.failed = true
  }

  @Computed private get previewFrames(): CropPreviewFrame[] {
    const frames: CropPreviewFrame[] = []
    if (this.visibleFrame !== null) frames.push(this.visibleFrame)
    if (this.pendingFrame !== null) frames.push(this.pendingFrame)
    return frames
  }

  private fitWidth(ratio: number): number {
    return Math.max(0, Math.min(this.areaWidth - HANDLE_SIZE, (this.areaHeight - HANDLE_SIZE) * ratio))
  }

  private fitHeight(ratio: number): number { return this.fitWidth(ratio) / ratio }

  @Computed private get imageRatio(): number {
    const preview = this.visibleFrame?.preview
    return preview === undefined ? 1 : preview.width / preview.height
  }

  @Computed private get imageWidth(): number { return this.fitWidth(this.imageRatio) }
  @Computed private get imageHeight(): number { return this.fitHeight(this.imageRatio) }

  private editable(): boolean {
    return !this.saving && !this.loading && this.visibleFrame !== null && !this.failed
  }

  private template(): KomaReaderCropRule | undefined {
    return this.edits.templateChanged ? this.edits.template : this.saved.template(this.chapterId)
  }

  private readDraft(preview: KomaReaderCropPreview): void {
    const page = this.edits.pages.has(preview.pageKey) ? this.edits.pages.get(preview.pageKey) :
      this.saved.pageRule(this.chapterId, preview.pageKey)
    const rule = page ?? this.template()
    this.draft = rule !== undefined && readerCropMatchesPageShape(rule.pageRatio, preview.width / preview.height)
      ? rule.bounds.copy() : new ReaderImageCropBounds()
  }

  private updateDirtyState(): void {
    const dirty = this.edits.changed()
    if (dirty === this.dirty) return
    this.dirty = dirty
    this.onDraftChange(dirty)
  }

  private recordPage(pageKey: string, rule: KomaReaderCropRule | null): void {
    const saved = this.saved.pageRule(this.chapterId, pageKey)
    if (rule === null ? saved === undefined : saved !== undefined && saved.sameBounds(rule.bounds) &&
      readerCropMatchesPageShape(saved.pageRatio, rule.pageRatio)) {
      this.edits.pages.delete(pageKey)
    } else {
      this.edits.pages.set(pageKey, rule)
    }
    this.updateDirtyState()
  }

  private updateFrame(bounds: ReaderImageCropBounds): void {
    const preview = this.visibleFrame?.preview
    if (preview === undefined || !this.editable()) return
    this.draft = bounds
    const ratio = preview.width / preview.height
    const template = this.template()
    const inherits = template !== undefined && readerCropMatchesPageShape(template.pageRatio, ratio)
    // Reset exempts this page from an applicable template. Otherwise it drops the page's override.
    const followsTemplate = inherits ? template?.sameBounds(bounds) === true : !bounds.applied()
    this.recordPage(preview.pageKey, followsTemplate ? null : new KomaReaderCropRule(bounds.copy(), ratio))
  }

  private stageChapter(): void {
    const preview = this.visibleFrame?.preview
    if (preview === undefined || !this.editable()) return
    const ratio = preview.width / preview.height
    const saved = this.saved.template(this.chapterId)
    this.edits.template = this.draft.applied() ? new KomaReaderCropRule(this.draft.copy(), ratio) : undefined
    this.edits.templateChanged = this.edits.template === undefined ? saved !== undefined :
      saved === undefined || !saved.sameBounds(this.draft) || saved.pageRatio !== ratio
    // Its crop is now inherited from the chapter. Any other page's own edit keeps priority.
    this.recordPage(preview.pageKey, null)
    this.readDraft(preview)
    if (this.dirty) {
      komaShowToast(this.getUIContext(), komaToastOptions({ message: AppStrings.get('reader_manual_crop_chapter_staged') }))
    }
  }

  private inset(value: number, opposite: number): number {
    // Keep enough image to manipulate the frame even when opposite handles meet.
    return Math.max(0, Math.min(0.49, 0.75 - opposite, value))
  }

  private drag(handle: CropHandle, event: GestureEvent): void {
    if (!this.editable() || this.dragFrame !== this.visibleFrame || this.imageWidth <= 0 || this.imageHeight <= 0) return
    const start = this.dragStart
    const dx = event.offsetX / this.imageWidth
    const dy = event.offsetY / this.imageHeight
    this.updateFrame(new ReaderImageCropBounds(
      handle.x < 0 ? this.inset(start.left + dx, start.right) : start.left,
      handle.y < 0 ? this.inset(start.top + dy, start.bottom) : start.top,
      handle.x > 0 ? this.inset(start.right - dx, start.left) : start.right,
      handle.y > 0 ? this.inset(start.bottom - dy, start.top) : start.bottom))
  }

  private frameX(handle: CropHandle): number {
    return handle.x < 0 ? this.draft.left : handle.x > 0 ? 1 - this.draft.right :
      (1 + this.draft.left - this.draft.right) / 2
  }

  private frameY(handle: CropHandle): number {
    return handle.y < 0 ? this.draft.top : handle.y > 0 ? 1 - this.draft.bottom :
      (1 + this.draft.top - this.draft.bottom) / 2
  }

  @Builder private CropFrame() {
    // Read the live draft in the node modifiers so the shading follows the handles during a drag.
    Row().width(this.imageWidth).height(this.draft.top * this.imageHeight)
      .position({ x: 0, y: 0 }).backgroundColor('#99000000').hitTestBehavior(HitTestMode.None)
    Row().width(this.imageWidth).height(this.draft.bottom * this.imageHeight)
      .position({ x: 0, y: (1 - this.draft.bottom) * this.imageHeight })
      .backgroundColor('#99000000').hitTestBehavior(HitTestMode.None)
    Row().width(this.draft.left * this.imageWidth).height((1 - this.draft.top - this.draft.bottom) * this.imageHeight)
      .position({ x: 0, y: this.draft.top * this.imageHeight })
      .backgroundColor('#99000000').hitTestBehavior(HitTestMode.None)
    Row().width(this.draft.right * this.imageWidth).height((1 - this.draft.top - this.draft.bottom) * this.imageHeight)
      .position({ x: (1 - this.draft.right) * this.imageWidth, y: this.draft.top * this.imageHeight })
      .backgroundColor('#99000000').hitTestBehavior(HitTestMode.None)
    Row().width((1 - this.draft.left - this.draft.right) * this.imageWidth)
      .height((1 - this.draft.top - this.draft.bottom) * this.imageHeight)
      .position({ x: this.draft.left * this.imageWidth, y: this.draft.top * this.imageHeight })
      .border({ width: 2, color: Color.White }).hitTestBehavior(HitTestMode.None)
  }

  @Builder private Handle(handle: CropHandle) {
    Row() {
      Row().width(12).height(12).borderRadius(6).backgroundColor(Color.White)
        .border({ width: 1, color: '#6B6B6B' }).hitTestBehavior(HitTestMode.None)
    }.justifyContent(FlexAlign.Center).width(HANDLE_SIZE).height(HANDLE_SIZE)
      .hitTestBehavior(HitTestMode.Block)
      .position({ x: this.frameX(handle) * this.imageWidth, y: this.frameY(handle) * this.imageHeight })
      .gesture(PanGesture({ fingers: 1, distance: 1 })
        .onActionStart((): void => {
          this.dragFrame = this.editable() ? this.visibleFrame : null
          this.dragStart = this.draft.copy()
        })
        .onActionUpdate((event: GestureEvent): void => { this.drag(handle, event) }))
  }

  @Builder private PreviewImage(frame: CropPreviewFrame) {
    // Reuse the decoded Image node when it becomes the visible frame.
    Image(frame.preview.uri)
      .width(this.fitWidth(frame.preview.width / frame.preview.height))
      .height(this.fitHeight(frame.preview.width / frame.preview.height))
      .objectFit(ImageFit.Contain)
      .opacity(this.visibleFrame === frame && !this.failed ? 1 : 0)
      .hitTestBehavior(HitTestMode.None)
      .onComplete((event): void => {
        if (event?.loadingStatus === 1) this.showDecodedFrame(frame)
      })
      .onError((): void => {
        if (this.pendingFrame === frame) this.failPreview()
      })
  }

  @Builder private CropOverlay() {
    Stack({ alignContent: Alignment.TopStart }) {
      Stack({ alignContent: Alignment.TopStart }) {
        this.CropFrame()
      }.width(this.imageWidth).height(this.imageHeight).position({ x: HANDLE_SIZE / 2, y: HANDLE_SIZE / 2 })
        .hitTestBehavior(HitTestMode.None)
      if (!this.saving) {
        ForEach(CROP_HANDLES, (handle: CropHandle): void => { this.Handle(handle) },
          (handle: CropHandle): string => `${handle.x}:${handle.y}`)
      }
    }.width(this.imageWidth + HANDLE_SIZE).height(this.imageHeight + HANDLE_SIZE)
  }

  private toolbarActions(): KomaSelectionToolbarAction[] {
    const originalLabel = AppStrings.get(this.original ? 'reader_manual_crop_show_frame' : 'reader_manual_crop_show_original')
    const actions: KomaSelectionToolbarAction[] = [{ id: 'reader-crop-original', label: originalLabel,
      accessibilityText: originalLabel, icon: this.original ? $r('sys.symbol.crop') : $r('sys.symbol.arrow_outward_and_rectangle'),
      enabled: this.editable(), onClick: (): void => { this.original = !this.original } }]
    if (this.pageCount > 1) {
      const chapter = AppStrings.get('reader_manual_crop_stage_chapter')
      actions.push({ id: 'reader-crop-stage-chapter', label: chapter, accessibilityText: chapter,
        icon: $r('sys.symbol.book'), enabled: this.editable(), onClick: (): void => { this.stageChapter() } })
    }
    const save = AppStrings.get('common_save')
    actions.push({ id: 'reader-crop-save', label: save, accessibilityText: save, icon: $r('sys.symbol.checkmark'),
      enabled: this.dirty && !this.saving, onClick: (): void => { this.onSave(this.edits.copy()) } })
    return actions
  }

  @Builder private ReaderHeader() {
    Row() {
      KomaIconButton({ icon: $r('sys.symbol.chevron_left'), accessibilityLabel: AppStrings.get('common_cancel'),
        controlSize: READER_ACTION_SIZE, accentColor: Color.White, isEnabled: !this.saving, action: this.onCancel })
        .id('reader-crop-cancel')
      ReaderTitleContent({ title: AppStrings.get('reader_manual_crop'), chapterTitle: this.chapterTitle,
        pageIndex: this.failed ? this.targetIndex : this.visibleFrame?.index ?? this.targetIndex, pageTotal: this.pageCount })
      KomaIconButton({ icon: $r('sys.symbol.chevron_left'), accessibilityLabel: AppStrings.get('reader_manual_crop_previous'),
        controlSize: READER_ACTION_SIZE, accentColor: Color.White,
        isEnabled: !this.saving && this.targetIndex > 0,
        action: (): void => { this.showPage(this.targetIndex - 1) } }).id('reader-crop-previous')
      KomaIconButton({ icon: $r('sys.symbol.chevron_right'), accessibilityLabel: AppStrings.get('reader_manual_crop_next'),
        controlSize: READER_ACTION_SIZE, accentColor: Color.White,
        isEnabled: !this.saving && this.targetIndex + 1 < this.pageCount,
        action: (): void => { this.showPage(this.targetIndex + 1) } }).id('reader-crop-next')
      KomaIconButton({ icon: $r('sys.symbol.arrow_counterclockwise'), accessibilityLabel: AppStrings.get('common_reset'),
        controlSize: READER_ACTION_SIZE, accentColor: Color.White, isEnabled: this.editable(),
        action: (): void => { this.original = false; this.updateFrame(new ReaderImageCropBounds()) } }).id('reader-crop-reset')
    }.width('100%').height(ThemeConstants.TITLE_BAR_HEIGHT)
      .padding({ left: ThemeConstants.SPACE_SM, right: ThemeConstants.SPACE_SM })
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column() {
        this.ReaderHeader()
        Stack() {
          ForEach(this.previewFrames, (frame: CropPreviewFrame): void => { this.PreviewImage(frame) },
            (frame: CropPreviewFrame): string => `${frame.id}`)
          if (this.failed) {
            Column({ space: ThemeConstants.SPACE_SM }) {
              Text(AppStrings.get('reader_page_load_failed')).fontColor(this.canvasInk)
              KomaActionButton({ kind: 'primary', label: AppStrings.get('common_retry'),
                action: (): void => { this.showPage(this.targetIndex) } })
            }
          } else if (this.visibleFrame === null) {
            LoadingProgress().width(ThemeConstants.LOADING_SIZE_LARGE).height(ThemeConstants.LOADING_SIZE_LARGE)
              .color(this.canvasInk)
          } else if (!this.original && this.imageWidth > 0 && this.imageHeight > 0) {
            this.CropOverlay()
          }
        }.width('100%').layoutWeight(1).backgroundColor(this.canvasColor)
          .onSizeChange((_old: SizeOptions, size: SizeOptions): void => {
            this.areaWidth = Number(size.width)
            this.areaHeight = Number(size.height)
          })
        Blank().height(SELECTION_TOOLBAR_CLEARANCE)
      }.width('100%').height('100%').padding({ top: this.topInset, bottom: this.bottomInset })
        .backgroundColor(ThemeConstants.READER_BACKGROUND_BLACK)
      // The same glass backplate can sit on light app surfaces or this dark reader footer.
      KomaSelectionToolbar({ actions: this.toolbarActions(), bottomInset: this.bottomInset,
        contentColor: ThemeConstants.READER_FOREGROUND_LIGHT,
        disabledContentColor: ThemeConstants.READER_PAGE_NUMBER_TEXT,
        fallbackSurfaceColor: ThemeConstants.READER_BACKGROUND_GRAY })
    }.width('100%').height('100%').id('koma-reader-manual-crop-editor')
  }
}
