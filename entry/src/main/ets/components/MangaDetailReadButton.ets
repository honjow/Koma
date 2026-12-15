import { komaGlass, komaBlurDisabled } from '../theme/KomaMaterial'
import { AnimatorResult, ColorMetrics, RectShape, UIContext, uiMaterial } from '@kit.ArkUI'
import { deviceInfo } from '@kit.BasicServicesKit'
import { DETAIL_READ_OPACITY_DEFAULT, MangaDetailReadStyle } from '../model/AppearancePreferenceValues'
import { MangaDetailReadPlacement, MangaDetailReadPosition, mangaDetailReadPlacement } from '../model/MangaDetailReadPosition'
import { connectAppearanceState } from '../state/AppearanceState'
import { MangaDetailRouteChromeState } from '../state/MangaDetailRouteChromeState'
import { ReadButtonBounds } from '../state/ReaderEntrySurface'
import { ThemeConstants } from '../theme/ThemeConstants'

const READ_BUTTON_HEIGHT = 54
const READ_BUTTON_MAX_WIDTH = 326
const READ_BUTTON_EXPANSION_HEADROOM = 12
const READ_BUTTON_MAX_COMPRESSION = 6
const READ_BUTTON_LABEL_OUTER_INSET = Math.ceil(READ_BUTTON_HEIGHT / 2 * 0.8)
const READ_BUTTON_TINT_OPACITY = 0.05
export const DETAIL_READ_BUTTON_CLEARANCE = READ_BUTTON_HEIGHT + ThemeConstants.SPACE_SM
const SCROLL_DIRECTION_DEADBAND = 8
const SCROLL_MORPH_DISTANCE = 58
const DRAG_FRACTION_BEFORE_SETTLE = 0.68
const CHANGE_HAND_MS = 340
const FOLLOW_OPERATION_GAP_MS = 260
const FOLLOW_OPERATION_MIN_DRAG = 12
const FOLLOW_OPERATION_VERTICAL_DOMINANCE = 1.2
const FOLLOW_OPERATION_CENTER_RATIO = 0.28
const HAND_CHANGE_EASING = 'cubic-bezier(0.20,0.66,0.27,1)'
const BACK_OUT_OVERSHOOT = 1.70158
const BACK_OUT_PEAK = 4 * Math.pow(BACK_OUT_OVERSHOOT, 3) / (27 * Math.pow(BACK_OUT_OVERSHOOT + 1, 2))
// In the HDS reference recording the cover overshoots by 13 px opening
// and 27 px closing on a 542 px trip. Use ratios for differently sized labels.
const OPEN_SETTLE_MS = 560
const CLOSE_SETTLE_MS = 600
const OPEN_RECOIL_RATIO = 0.024
const CLOSE_RECOIL_RATIO = 0.05

function clampProgress(value: number): number {
  return Math.max(0, Math.min(1, value))
}

interface ReadButtonPose {
  openness: number
  strain: number
}

interface ReadButtonTouchStart {
  x: number
  y: number
}

interface ReadButtonFrame {
  left: number
  width: number
  contentX: number
  contentWidth: number
  contentClipWidth: number
  contentOpacity: number
  iconX: number
}

// Only the floating button observes these per-frame values. The chapter list
// remains mounted at the same size and never reads the animation progress.
@ObservedV2
export class MangaDetailReadMotion {
  @Trace pose: ReadButtonPose = { openness: 1, strain: 0 }
  @Trace edge: number = 1
  private scrollSource: ScrollSource = ScrollSource.EDGE_EFFECT
  private direction: number = 0
  private directionDistance: number = 0
  private dragStart: ReadButtonPose = { openness: 1, strain: 0 }
  private settleAnimator?: AnimatorResult
  private settleTarget?: number
  private edgeAnimator?: AnimatorResult
  private operationStart?: ReadButtonTouchStart
  private lastOperationEdgeChangeAt = 0

  beginScroll(): void {
    this.direction = 0
    this.directionDistance = 0
  }

  willScroll(source: ScrollSource): void {
    this.scrollSource = source
  }

  followScroll(movement: number, offset: number, ui: UIContext): void {
    const direct = this.scrollSource === ScrollSource.DRAG ||
      this.scrollSource === ScrollSource.OTHER_USER_INPUT || this.scrollSource === ScrollSource.SCROLL_BAR
    const inertia = this.scrollSource === ScrollSource.FLING || this.scrollSource === ScrollSource.SCROLL_BAR_FLING
    if ((!direct && !inertia) || movement === 0) return

    const direction = Math.sign(movement)
    // Inertia can extend a user's gesture, but its rebound is not a new gesture.
    if (inertia && this.direction !== 0 && direction !== this.direction) return
    if (direction !== this.direction) {
      this.direction = direction
      this.directionDistance = 0
    }
    const previousDistance = Math.max(0, this.directionDistance - SCROLL_DIRECTION_DEADBAND)
    this.directionDistance += Math.abs(movement)
    const distance = Math.max(0, this.directionDistance - SCROLL_DIRECTION_DEADBAND)
    const atTop = offset <= 0 && direction < 0
    const target = atTop || direction < 0 ? 1 : 0
    if (this.settleTarget === target ||
      (this.pose.openness === target && this.pose.strain === 0 && this.settleAnimator === undefined)) return

    if (atTop || distance >= SCROLL_MORPH_DISTANCE) {
      // A long swipe should still have a settle tail, even while the list
      // continues moving. Start from the current frame before reaching the bound.
      this.settleTo(ui, target)
      return
    }
    if (distance <= 0) return
    if (previousDistance === 0) {
      this.dragStart = this.pose
      this.cancelSettle()
    }
    const travel = distance / SCROLL_MORPH_DISTANCE
    this.pose = {
      openness: this.dragStart.openness + (target - this.dragStart.openness) * DRAG_FRACTION_BEFORE_SETTLE * travel,
      strain: this.dragStart.strain * (1 - travel),
    }
  }

  settle(ui: UIContext): void {
    // The drag keeps some distance for settling, while release still
    // chooses its destination from the full gesture travel.
    const openness = this.pose.openness
    const projection = this.directionDistance > SCROLL_DIRECTION_DEADBAND && openness > 0 && openness < 1
      ? this.dragStart.openness + (openness - this.dragStart.openness) / DRAG_FRACTION_BEFORE_SETTLE : openness
    this.scrollSource = ScrollSource.EDGE_EFFECT
    this.direction = 0
    this.directionDistance = 0
    if (this.settleAnimator !== undefined) return
    this.settleTo(ui, projection >= 0.5 ? 1 : 0)
  }

  private settleTo(ui: UIContext, end: number): void {
    this.cancelSettle()
    const start = this.pose
    if (start.openness === end && start.strain === 0) return
    // Penner's BackOut as implemented in d3-ease (src/back.js). The one
    // turning point lets the whole control recoil once, then come to rest.
    const direction = Math.sign(end - start.openness)
    const duration = end === 1 ? OPEN_SETTLE_MS : CLOSE_SETTLE_MS
    const recoilRatio = end === 1 ? OPEN_RECOIL_RATIO : CLOSE_RECOIL_RATIO
    const animator = this.createAnimator(ui, 0, 1, duration, 'linear')
    this.settleTarget = end
    this.settleAnimator = animator
    animator.onFrame = (time: number): void => {
      if (this.settleAnimator !== animator) return
      const t = time - 1
      const phase = 1 + t * t * ((t + 1) * BACK_OUT_OVERSHOOT + t)
      const progress = clampProgress(phase)
      this.pose = {
        openness: start.openness + (end - start.openness) * progress,
        strain: start.strain * (1 - progress) + direction * recoilRatio * (phase - progress) / BACK_OUT_PEAK,
      }
    }
    animator.onFinish = (): void => {
      if (this.settleAnimator !== animator) return
      this.pose = { openness: end, strain: 0 }
      this.settleAnimator = undefined
      this.settleTarget = undefined
    }
    animator.play()
  }

  changeEdge(ui: UIContext, end: number): void {
    if (end === this.edge && this.edgeAnimator === undefined) return
    const previous = this.edgeAnimator
    this.edgeAnimator = undefined
    previous?.cancel()
    const animator = this.createAnimator(ui, this.edge, end, CHANGE_HAND_MS, HAND_CHANGE_EASING)
    this.edgeAnimator = animator
    animator.onFrame = (value: number): void => {
      if (this.edgeAnimator === animator) this.edge = value
    }
    animator.onFinish = (): void => {
      if (this.edgeAnimator !== animator) return
      this.edge = end
      this.edgeAnimator = undefined
    }
    animator.play()
  }

  followOperation(event: TouchEvent, width: number, ui: UIContext): void {
    if (event.touches.length !== 1 || event.type === TouchType.Up || event.type === TouchType.Cancel) {
      this.operationStart = undefined
      return
    }
    const point = event.touches[0]
    if (event.type === TouchType.Down) {
      this.operationStart = { x: point.windowX, y: point.windowY }
      return
    }
    const start = this.operationStart
    if (event.type !== TouchType.Move || start === undefined || width <= 0) return
    const dy = Math.abs(point.windowY - start.y)
    if (dy < FOLLOW_OPERATION_MIN_DRAG || dy < Math.abs(point.windowX - start.x) * FOLLOW_OPERATION_VERTICAL_DOMINANCE) return
    // Match NextE: resolve one side from the start of a vertical drag. The
    // centre band, taps and horizontal gestures leave the button in place.
    this.operationStart = undefined
    const fromCenter = start.x / width - 0.5
    if (Math.abs(fromCenter) <= FOLLOW_OPERATION_CENTER_RATIO / 2) return
    const edge = fromCenter < 0 ? 0 : 1
    const now = Date.now()
    if (now - this.lastOperationEdgeChangeAt < FOLLOW_OPERATION_GAP_MS) return
    mangaDetailReadPlacement.rememberOperationEdge(edge)
    if (Math.round(this.edge) === edge) return
    this.lastOperationEdgeChangeAt = now
    this.changeEdge(ui, edge)
  }

  snapEdge(edge: number): void {
    const previous = this.edgeAnimator
    this.edgeAnimator = undefined
    previous?.cancel()
    this.operationStart = undefined
    this.edge = edge
  }

  suspend(): void {
    this.scrollSource = ScrollSource.EDGE_EFFECT
    this.cancelSettle()
    this.snapEdge(Math.round(this.edge))
    this.pose = { openness: Math.round(this.pose.openness), strain: 0 }
  }

  private cancelSettle(): void {
    const previous = this.settleAnimator
    this.settleAnimator = undefined
    this.settleTarget = undefined
    previous?.cancel()
  }

  private createAnimator(ui: UIContext, begin: number, end: number, duration: number, easing: string): AnimatorResult {
    return ui.createAnimator({
      duration, easing, delay: 0, fill: 'forwards',
      direction: 'normal', iterations: 1, begin, end,
    })
  }
}

// Prefer white on mid-tone accents, including the first two picker favorites.
// In light mode, keep white at 60% red / 50% pink and switch one step below.
const READ_BUTTON_MAX_WHITE_LUMINANCE: number = 0.43

function linearBlendedChannel(foreground: number, background: number, opacity: number): number {
  const srgb = (foreground * opacity + background * (1 - opacity)) / 255
  return srgb <= 0.04045 ? srgb / 12.92 : Math.pow((srgb + 0.055) / 1.055, 2.4)
}

function supportsReadButtonGlass(): boolean {
  if (deviceInfo.apiAvailable('26.0.0')) return uiMaterial.isImmersiveMaterialSupported()
  return false
}

function readButtonNeedsTintUnderlay(): boolean {
  if (deviceInfo.apiAvailable('26.0.0')) {
    return uiMaterial.getGlobalMaterialLevel() === uiMaterial.MaterialLevel.SMOOTH
  }
  return false
}

@ComponentV2
export struct MangaDetailReadButton {
  @Param themeOpacity: number = DETAIL_READ_OPACITY_DEFAULT
  @Param readStyle: MangaDetailReadStyle = MangaDetailReadStyle.TINTED
  @Param motionState: MangaDetailReadMotion = new MangaDetailReadMotion()
  @Param alignmentMode: MangaDetailReadPosition = MangaDetailReadPosition.SMART_GRIP
  @Param label: string = ''
  @Param chapter: string = ''
  @Param page: string = ''
  @Param loading: boolean = false
  @Require @Param chrome: MangaDetailRouteChromeState
  @Param canRead: boolean = false
  @Param viewportWidth: number = 0
  @Param leftInset: number = 0
  @Param rightInset: number = 0
  @Param bottomInset: number = 0
  @Event onRead: () => void = () => {}
  private readonly supportsGlass = supportsReadButtonGlass()
  private readonly tintUnderlay = this.supportsGlass && readButtonNeedsTintUnderlay()

  @Computed
  private get immersive(): boolean {
    return this.supportsGlass && !komaBlurDisabled()
  }
  @Local private readPlacement: MangaDetailReadPlacement = mangaDetailReadPlacement
  private observedGripEdge?: number

  // The glass tab uses a padded inner slot. Publish the actual outer
  // capsule geometry, including the current grip edge and scroll morph.
  private readBounds = (): ReadButtonBounds => ({
    artworkId: 'manga-detail-floating-read', tint: this.glassTint, left: this.frame.left, bottom: this.bottomInset + ThemeConstants.SPACE_SM,
    width: this.frame.width, height: READ_BUTTON_HEIGHT,
  })

  aboutToAppear(): void {
    this.chrome.readButtonBounds = this.readBounds
    this.applyReadPosition()
  }

  @Monitor('alignmentMode')
  private applyReadPosition(): void {
    this.observedGripEdge = this.readPlacement.gripEdge
    this.motionState.snapEdge(this.readPlacement.initialEdge(this.alignmentMode))
  }

  @Monitor('readPlacement.gripEdge')
  private onGripEdgeChanged(): void {
    const next = this.readPlacement.gripEdge
    if (this.alignmentMode !== MangaDetailReadPosition.SMART_GRIP || next === undefined || next === this.observedGripEdge) return
    // An initial sensor value resolves placement. Only subsequent changes are
    // hand switches, and those can animate after the detail is already open.
    if (this.observedGripEdge === undefined) {
      this.motionState.snapEdge(next)
    } else {
      this.motionState.changeEdge(this.getUIContext(), next)
    }
    this.observedGripEdge = next
  }

  aboutToDisappear(): void {
    if (this.chrome.readButtonBounds === this.readBounds) this.chrome.readButtonBounds = undefined
    this.motionState.suspend()
  }

  @Computed
  private get preferredExpandedWidth(): number {
    // Like an extended FAB, size the open control from its content. Measure
    // the two final lines once per text change, independently of the morph.
    const ui = this.getUIContext()
    const measure = ui.getMeasureUtils()
    const title = measure.measureText({ textContent: this.label,
      fontSize: `${ThemeConstants.FONT_SIZE_BODY}fp`, fontWeight: FontWeight.Medium, maxLines: 1 })
    const chapter = this.chapter.length === 0 ? 0 : measure.measureText({ textContent: this.chapter,
      fontSize: `${ThemeConstants.FONT_SIZE_CAPTION}fp`, maxLines: 1 })
    const page = this.page.length === 0 ? 0 : measure.measureText({ textContent: this.page,
      fontSize: `${ThemeConstants.FONT_SIZE_CAPTION}fp`, maxLines: 1 })
    const lineGap = this.page.length > 0 ? ThemeConstants.SPACE_XS : 0
    const labelWidth = Math.max(ui.px2vp(title), ui.px2vp(chapter + page) + lineGap)
    return Math.min(READ_BUTTON_MAX_WIDTH, READ_BUTTON_HEIGHT + READ_BUTTON_LABEL_OUTER_INSET + Math.ceil(labelWidth))
  }

  @Computed
  private get frame(): ReadButtonFrame {
    const pose = this.motionState.pose
    const edge = this.motionState.edge
    const availableWidth = Math.max(READ_BUTTON_HEIGHT, this.viewportWidth - this.leftInset - this.rightInset)
    const expandedWidth = Math.min(this.preferredExpandedWidth,
      Math.max(READ_BUTTON_HEIGHT, availableWidth - READ_BUTTON_EXPANSION_HEADROOM))
    const travel = expandedWidth - READ_BUTTON_HEIGHT
    const baseWidth = READ_BUTTON_HEIGHT + travel * pose.openness
    const recoil = travel * pose.strain
    const width = Math.max(READ_BUTTON_HEIGHT - READ_BUTTON_MAX_COMPRESSION, Math.min(availableWidth, baseWidth + recoil))
    const shift = (1 - 2 * edge) * recoil
    const iconX = (width - READ_BUTTON_HEIGHT) * edge + shift
    // At the anchored end the icon travels one recoil distance. The label
    // follows the moving edge plus that displacement, as in the HDS sample.
    const contentX = (edge >= 0.5 ? READ_BUTTON_LABEL_OUTER_INSET : READ_BUTTON_HEIGHT) + shift * (2 - edge)
    const contentWidth = Math.max(0, expandedWidth - READ_BUTTON_HEIGHT - READ_BUTTON_LABEL_OUTER_INSET)
    // Reveal the label from its leading edge at a stable line width and
    // baseline. Its viewport stops at the icon as the capsule closes.
    const contentEnd = edge >= 0.5 ? iconX : width - READ_BUTTON_LABEL_OUTER_INSET + Math.max(0, recoil)
    const contentClipWidth = Math.max(0, Math.min(contentWidth, contentEnd - contentX))
    const reveal = clampProgress((pose.openness - 0.34) / 0.57)
    return {
      left: this.leftInset + (availableWidth - width) * edge,
      width,
      contentX,
      contentWidth,
      contentClipWidth,
      contentOpacity: reveal * reveal * (3 - 2 * reveal) * Math.abs(2 * edge - 1),
      iconX,
    }
  }

  @Computed
  private get themed(): boolean {
    return this.readStyle === MangaDetailReadStyle.THEMED
  }

  @Computed
  private get themedForeground(): ResourceColor {
    // Estimate the glass over the chapter card. Keep the foreground stable
    // while scrolling, but refresh for app/system color mode and opacity.
    void connectAppearanceState().colorMode
    const tint = ColorMetrics.resourceColor(ThemeConstants.BRAND_PRIMARY)
    const card = ColorMetrics.resourceColor(ThemeConstants.CARD)
    const alpha = this.themeOpacity / 100
    const luminance = 0.2126 * linearBlendedChannel(tint.red, card.red, alpha) +
      0.7152 * linearBlendedChannel(tint.green, card.green, alpha) +
      0.0722 * linearBlendedChannel(tint.blue, card.blue, alpha)
    return luminance <= READ_BUTTON_MAX_WHITE_LUMINANCE ? Color.White : Color.Black
  }

  @Computed
  private get actionColor(): ResourceColor {
    if (this.themed) return this.themedForeground
    return this.loading ? $r('sys.color.font_primary') : ThemeConstants.BRAND_PRIMARY
  }

  @Computed
  private get progressColor(): ResourceColor {
    return this.themed ? this.themedForeground : $r('sys.color.font_secondary')
  }

  @Computed
  private get glassTint(): ResourceColor {
    void connectAppearanceState().colorMode
    const accent = ColorMetrics.resourceColor(ThemeConstants.BRAND_PRIMARY)
    // Only the themed surface uses the stored percentage. Tinted keeps its original 5%.
    const opacity = this.themed ? this.themeOpacity / 100 : READ_BUTTON_TINT_OPACITY
    const tint = ColorMetrics.rgba(accent.red, accent.green, accent.blue, opacity)
    // Replace just the missing glass under the tint, never precompose against an opaque card.
    return komaBlurDisabled() ? ColorMetrics.resourceColor(ThemeConstants.FLOATING_FILL).blendColor(tint).color : tint.color
  }

  @Computed
  private get material(): uiMaterial.Material | undefined {
    if (deviceInfo.apiAvailable('26.0.0')) {
      if (this.immersive) {
        return komaGlass({
          style: uiMaterial.ImmersiveStyle.THIN, interactive: true, colorInvert: !this.themed,
          // Smooth needs an underlay for the light tint. Keep the stronger
          // color on the material itself; never fade the label or play icon.
          materialColor: this.tintUnderlay && !this.themed ? undefined : this.glassTint,
          lightEffect: { color: Color.White },
        })
      }
    }
    return undefined
  }

  private floatingStyle(): FloatingTabBarStyle {
    const width = this.frame.width
    return {
      barWidth: { smallBarWidth: width, mediumBarWidth: width, largeBarWidth: width },
      barBottomMargin: this.bottomInset + ThemeConstants.SPACE_SM,
      maskColor: Color.Transparent,
      systemMaterial: this.material,
    }
  }

  private touchRegion(): Rectangle {
    return {
      x: `calc(50% - ${this.frame.width / 2}vp)`,
      y: `calc(100% - ${this.bottomInset + DETAIL_READ_BUTTON_CLEARANCE}vp)`,
      width: this.frame.width,
      height: READ_BUTTON_HEIGHT,
    }
  }

  @Builder
  private ReadingLabel() {
    Column({ space: ThemeConstants.SPACE_XS }) {
      Text(this.label)
        .fontSize(ThemeConstants.FONT_SIZE_BODY)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.actionColor)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.chapter.length > 0 || this.page.length > 0) {
        Row({ space: ThemeConstants.SPACE_XS }) {
          Text(this.chapter)
            .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
            .fontColor(this.progressColor)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .constraintSize({ minWidth: 0 })
            .flexShrink(1)
          if (this.page.length > 0) {
            Text(this.page)
              .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
              .fontColor(this.progressColor)
              .maxLines(1)
              .flexShrink(0)
          }
        }
        .width('100%')
      }
    }
    .width(this.frame.contentWidth)
    .height('100%')
    .alignItems(HorizontalAlign.Start)
    .justifyContent(FlexAlign.Center)
    .position({ x: this.frame.contentX, y: 0 })
    .clipShape(new RectShape({ width: this.frame.contentClipWidth, height: READ_BUTTON_HEIGHT }))
    .opacity(this.frame.contentOpacity)
    .accessibilityLevel('no-hide-descendants')
  }

  @Builder
  private ReadControl() {
    Button({ type: ButtonType.Capsule, stateEffect: !this.immersive }) {
      Stack({ alignContent: Alignment.TopStart }) {
        this.ReadingLabel()
        Row() {
          if (this.loading) {
            LoadingProgress().width(ThemeConstants.FONT_SIZE_HEADING).height(ThemeConstants.FONT_SIZE_HEADING)
              .color(this.actionColor)
          } else {
            SymbolGlyph($r('sys.symbol.play_fill'))
              .fontSize(ThemeConstants.FONT_SIZE_H2)
              .fontColor([this.actionColor])
          }
        }
        .width(READ_BUTTON_HEIGHT)
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .position({ x: this.frame.iconX, y: 0 })
        .accessibilityLevel('no-hide-descendants')
      }
      .width('100%')
      .height('100%')
      .clip(true)
    }
    .id('manga-detail-floating-read')
    .width(this.frame.width)
    // The floating TabBar measures its builder inside a padded slot. Its
    // available height centers both content rows under the glass insets.
    .height('100%')
    .padding(0)
    .buttonStyle(ButtonStyleMode.NORMAL)
    .backgroundColor(Color.Transparent)
    .borderRadius(READ_BUTTON_HEIGHT / 2)
    .enabled(this.canRead && !this.loading)
    .accessibilityText(this.label + (this.chapter.length > 0 ? `, ${this.chapter}` : '') +
      (this.page.length > 0 ? `, ${this.page}` : ''))
    .onClick((): void => { this.onRead() })
  }

  @Builder
  private FloatingControl() {
    if (deviceInfo.apiAvailable('26.0.0')) {
      if (this.immersive) {
        // ArkUI enables immersive light in a bottom TabBar. As in
        // KomaSelectionToolbar, give it room to draw the material shadow,
        // while limiting both its input and the blocker to the visible pill.
        Row() {}
          .width(this.frame.width)
          .height(READ_BUTTON_HEIGHT)
          .borderRadius(READ_BUTTON_HEIGHT / 2)
          .backgroundColor(this.tintUnderlay && !this.themed ? this.glassTint : Color.Transparent)
          .position({ left: this.frame.left, bottom: this.bottomInset + ThemeConstants.SPACE_SM })
          .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY)
          .onTouch((event: TouchEvent): void => { event.stopPropagation() })
        Tabs({ barPosition: BarPosition.End }) {
          TabContent() {}.tabBar(this.ReadControl())
        }
        .width(Math.max(this.viewportWidth, this.frame.width))
        .height('100%')
        .position({ left: this.frame.left + (this.frame.width - Math.max(this.viewportWidth, this.frame.width)) / 2,
          bottom: 0 })
        .scrollable(false)
        .barHeight(READ_BUTTON_HEIGHT)
        .barOverlap(true)
        .barFloatingStyle(this.floatingStyle())
        .responseRegion(this.touchRegion())
        .hitTestBehavior(HitTestMode.Transparent)
      }
    }
    if (!this.immersive) {
      Stack() { this.ReadControl() }
        .width(this.frame.width)
        .height(READ_BUTTON_HEIGHT)
        .borderRadius(READ_BUTTON_HEIGHT / 2)
        .backgroundBlurStyle(komaBlurDisabled() ? BlurStyle.NONE : BlurStyle.COMPONENT_THICK)
        .backgroundColor(komaBlurDisabled() || this.themed ? this.glassTint : ThemeConstants.MODAL_CARD)
        .shadow(ShadowStyle.OUTER_DEFAULT_MD)
        .position({ left: this.frame.left, bottom: this.bottomInset + ThemeConstants.SPACE_SM })
        .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY)
        .onTouch((event: TouchEvent): void => { event.stopPropagation() })
    }
  }

  build() {
    Stack() { this.FloatingControl() }
      .opacity(this.chrome.readButtonInTransition ? 0 : 1)
      .width('100%')
      .height('100%')
      .hitTestBehavior(HitTestMode.Transparent)
  }
}
