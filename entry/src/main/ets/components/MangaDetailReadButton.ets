import { komaGlass, komaBlurDisabled } from '../theme/KomaMaterial'
import { AnimatorResult, ColorMetrics, UIContext, uiMaterial } from '@kit.ArkUI'
import { deviceInfo, systemDateTime } from '@kit.BasicServicesKit'
import { DETAIL_READ_OPACITY_DEFAULT, MangaDetailReadStyle } from '../model/AppearancePreferenceValues'
import { MangaDetailReadPlacement, DEFAULT_DETAIL_READ_POSITION, MangaDetailReadPosition, mangaDetailReadPlacement } from '../model/MangaDetailReadPosition'
import { connectAppearanceState } from '../state/AppearanceState'
import { MangaDetailRouteChromeState } from '../state/MangaDetailRouteChromeState'
import { ReadButtonBounds } from '../state/ReaderEntrySurface'
import { ThemeConstants } from '../theme/ThemeConstants'

const READ_BUTTON_HEIGHT = 54
const READ_BUTTON_MAX_WIDTH = 326
const READ_BUTTON_EXPANSION_HEADROOM = 12
const READ_BUTTON_MAX_COMPRESSION = 6
const READ_BUTTON_LABEL_OUTER_INSET = Math.ceil(READ_BUTTON_HEIGHT / 2 * 0.8)
const READ_BUTTON_LABEL_FEATHER = 12
const READ_BUTTON_TINT_OPACITY = 0.12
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
const BACK_OUT_BOUNDARY = 1 / (1 + BACK_OUT_OVERSHOOT)
const LANDING_START = 0.24 // About 80% of the original settle approach.
const OPEN_SETTLE_MS = 560
const CLOSE_SETTLE_MS = 600
// Peak recoil relative to the closed-to-open width in the HDS reference.
const OPEN_RECOIL_RATIO = 0.024
const CLOSE_RECOIL_RATIO = 0.05
const RECOIL_REFERENCE_SPEED = 280 // vp/s
const SCROLL_SAMPLE_GAP_MS = 80
const SCROLL_SAMPLE_INTERVAL_MS = 16

function clampProgress(value: number): number {
  return Math.max(0, Math.min(1, value))
}

function readLabelMask(width: number, start: number, end: number): [ResourceColor, number][] | undefined {
  if (end <= start || (start === 0 && end === width)) return undefined
  const visibleWidth = end - start
  const leading = Math.min(start, READ_BUTTON_LABEL_FEATHER, visibleWidth / 2)
  const remaining = clampProgress((width - end) / READ_BUTTON_LABEL_FEATHER)
  const trailing = Math.min(visibleWidth - leading,
    READ_BUTTON_LABEL_FEATHER * remaining * remaining * (3 - 2 * remaining))
  const clear = '#00FFFFFF'
  const opaque = '#FFFFFFFF'
  const stops: [ResourceColor, number][] = []
  if (leading > 0) {
    stops.push([clear, 0], [clear, start / width])
  }
  const leadingEnd = start + leading
  stops.push([opaque, leadingEnd / width])
  if (trailing > 0) {
    stops.push([opaque, Math.max(leadingEnd, end - trailing) / width], [clear, end / width], [clear, 1])
  } else {
    stops.push([opaque, 1])
  }
  return stops
}

interface ReadButtonPose {
  openness: number
  strain: number
}

function backOut(time: number): number {
  const t = time - 1
  return 1 + t * t * ((1 + BACK_OUT_OVERSHOOT) * time - 1)
}

function backOutSlope(time: number): number {
  const t = time - 1
  return 2 * t * ((1 + BACK_OUT_OVERSHOOT) * time - 1) + t * t * (1 + BACK_OUT_OVERSHOOT)
}

class ReadButtonSettle {
  readonly duration: number
  private readonly start: ReadButtonPose
  private readonly end: number
  private readonly direction: number
  private readonly distance: number
  private readonly lead: number
  private readonly landingDistance: number
  private readonly landingSlope: number
  private arrivalSlope: number = 0
  private recoilDistance: number = 0
  private transferDistance: number = 0

  constructor(start: ReadButtonPose, end: number) {
    this.start = start
    this.end = end
    this.duration = end === 1 ? OPEN_SETTLE_MS : CLOSE_SETTLE_MS
    this.direction = Math.sign(end - start.openness)
    this.distance = Math.abs(end - start.openness)
    this.lead = this.distance * backOut(LANDING_START)
    this.landingDistance = this.distance - this.lead
    const landingTime = BACK_OUT_BOUNDARY - LANDING_START
    this.landingSlope = this.distance * backOutSlope(LANDING_START) * landingTime
  }

  setLandingSpeed(scrollSpeed: number): void {
    const landingTime = BACK_OUT_BOUNDARY - LANDING_START
    const recoilTime = 1 - BACK_OUT_BOUNDARY
    const recoilLimit = this.end === 1 ? OPEN_RECOIL_RATIO : CLOSE_RECOIL_RATIO
    const speedSquared = scrollSpeed * scrollSpeed
    const energy = speedSquared / (speedSquared + RECOIL_REFERENCE_SPEED * RECOIL_REFERENCE_SPEED)
    // Bound the Hermite end tangent to keep the last part of the approach monotone.
    this.arrivalSlope = Math.min(3 * this.landingDistance / landingTime, recoilLimit * 27 / (4 * recoilTime) * energy)
    this.recoilDistance = this.arrivalSlope * recoilTime
    this.transferDistance = this.recoilDistance * 4 / 81
  }

  sample(time: number): ReadButtonPose {
    if (this.distance === 0 || this.direction * this.start.strain > this.distance / 2) {
      // A short reverse during a rebound can leave more strain than width
      // travel. Return both together so releasing cannot cross and re-hit the bound.
      const remaining = 1 - time
      const weight = remaining * remaining * (1 + 2 * time)
      return { openness: this.end + (this.start.openness - this.end) * weight, strain: this.start.strain * weight }
    }
    let travel: number
    let settlingStrain = 0
    let returning = false
    if (time < LANDING_START) {
      travel = this.distance * backOut(time)
    } else if (time < BACK_OUT_BOUNDARY) {
      const span = BACK_OUT_BOUNDARY - LANDING_START
      const t = (time - LANDING_START) / span
      const remaining = 1 - t
      // Keep the original approach position and slope at the entry to the landing.
      travel = this.lead + this.landingDistance * t * t * (3 - 2 * t) +
        t * remaining * (this.landingSlope * remaining - this.arrivalSlope * span * t)
    } else {
      const t = (time - BACK_OUT_BOUNDARY) / (1 - BACK_OUT_BOUNDARY)
      const remaining = 1 - t
      // x(t) has the arriving velocity, one peak at t=1/3, and comes to rest at zero.
      travel = this.distance + this.recoilDistance * t * remaining * remaining
      returning = t >= 1 / 3
    }
    const over = travel - this.distance
    const band = this.transferDistance
    if (returning || over >= band) {
      settlingStrain = Math.max(0, over)
    } else if (over > -band) {
      // Transfer velocity from capsule width to icon/strain across the bound.
      // A quadratic blend has slopes 0 and 1 at its ends and preserves total width.
      settlingStrain = (over + band) * (over + band) / (4 * band)
    }
    const undisplaced = Math.min(1, Math.max(0, travel / this.distance))
    const residual = this.start.strain * (1 - undisplaced) * (1 - undisplaced)
    return {
      openness: clampProgress(this.start.openness + this.direction * (travel - settlingStrain)),
      strain: residual + this.direction * settlingStrain,
    }
  }
}

interface ReadButtonTouchStart {
  x: number
  y: number
}

interface ReadButtonFrame {
  availableWidth: number
  width: number
  shift: number
  contentX: number
  contentWidth: number
  contentMask?: [ResourceColor, number][]
  contentOpacity: number
  iconX: number
}

interface ReadButtonPixelFrame {
  left: number
  width: number
  tabsWidth: number
  tabsLeft: number
  tabsInset: number
  iconX: number
  iconWidth: number
  contentX: number
}

function readButtonPx(value: number): PX {
  // Keep exact pixels at the ArkUI boundary. A px -> vp -> px round trip can
  // undershoot an integer and make the layout engine floor to the prior pixel.
  return `${value}px`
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
  private scrollSampleAt: number = -1
  private scrollSpeed: number = 0
  private dragStart: ReadButtonPose = { openness: 1, strain: 0 }
  private settleAnimator?: AnimatorResult
  private settleTarget?: number
  private settleReleaseSpeed?: number
  private edgeAnimator?: AnimatorResult
  private operationStart?: ReadButtonTouchStart
  private lastOperationEdgeChangeAt = 0

  beginScroll(): void {
    this.direction = 0
    this.directionDistance = 0
    this.scrollSampleAt = -1
    this.scrollSpeed = 0
    this.settleReleaseSpeed = undefined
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
    const now = systemDateTime.getUptime(systemDateTime.TimeType.ACTIVE)
    const elapsed = now - this.scrollSampleAt
    const sameDirection = this.scrollSampleAt >= 0 && direction === this.direction
    const interval = sameDirection ? Math.max(4, Math.min(SCROLL_SAMPLE_GAP_MS, elapsed)) : SCROLL_SAMPLE_INTERVAL_MS
    const sampleSpeed = movement * 1000 / interval
    const historyWeight = sameDirection ? Math.exp(-interval / 20) : 0
    this.scrollSpeed = sampleSpeed + (this.scrollSpeed - sampleSpeed) * historyWeight
    this.scrollSampleAt = now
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
      this.settleTo(ui, target, atTop ? this.recentSpeed(target) : undefined)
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
    const end = projection >= 0.5 ? 1 : 0
    const releaseSpeed = this.recentSpeed(end)
    this.scrollSource = ScrollSource.EDGE_EFFECT
    this.direction = 0
    this.directionDistance = 0
    const activeTarget = this.settleTarget
    if (activeTarget !== undefined) {
      this.settleReleaseSpeed = this.settleReleaseSpeed ?? this.recentSpeed(activeTarget)
      return
    }
    this.settleTo(ui, end, releaseSpeed)
  }

  private recentSpeed(end: number): number {
    if (Math.sign(this.scrollSpeed) !== (end === 1 ? -1 : 1)) return 0
    const age = systemDateTime.getUptime(systemDateTime.TimeType.ACTIVE) - this.scrollSampleAt
    const freshness = clampProgress((SCROLL_SAMPLE_GAP_MS - age) / (SCROLL_SAMPLE_GAP_MS - SCROLL_SAMPLE_INTERVAL_MS))
    return Math.abs(this.scrollSpeed) * freshness * freshness
  }

  private settleTo(ui: UIContext, end: number, releaseSpeed?: number): void {
    this.cancelSettle()
    const start = this.pose
    if (start.openness === end && start.strain === 0) return
    const settle = new ReadButtonSettle(start, end)
    const animator = this.createAnimator(ui, 0, 1, settle.duration, 'linear')
    this.settleTarget = end
    this.settleAnimator = animator
    let landingStarted = false
    animator.onFrame = (time: number): void => {
      if (this.settleAnimator !== animator) return
      // When threshold travel starts the approach early, keep sampling through
      // its original lead. Only commit to the velocity when the landing begins.
      if (!landingStarted && time >= LANDING_START) {
        settle.setLandingSpeed(releaseSpeed ?? this.settleReleaseSpeed ?? this.recentSpeed(end))
        landingStarted = true
      }
      this.pose = settle.sample(time)
    }
    animator.onFinish = (): void => {
      if (this.settleAnimator !== animator) return
      this.pose = { openness: end, strain: 0 }
      this.settleAnimator = undefined
      this.settleTarget = undefined
      this.settleReleaseSpeed = undefined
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

  followOperation(event: TouchEvent, width: number): void {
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
    if (mangaDetailReadPlacement.automaticEdge !== edge && Math.round(this.edge) !== edge) {
      this.lastOperationEdgeChangeAt = now
    }
    mangaDetailReadPlacement.rememberOperationEdge(edge)
  }

  snapEdge(edge: number): void {
    const previous = this.edgeAnimator
    this.edgeAnimator = undefined
    previous?.cancel()
    this.operationStart = undefined
    this.edge = edge
  }

  suspend(): void {
    this.beginScroll()
    this.scrollSource = ScrollSource.EDGE_EFFECT
    this.cancelSettle()
    this.snapEdge(Math.round(this.edge))
    this.pose = { openness: Math.round(this.pose.openness), strain: 0 }
  }

  private cancelSettle(): void {
    const previous = this.settleAnimator
    this.settleAnimator = undefined
    this.settleTarget = undefined
    this.settleReleaseSpeed = undefined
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
  @Param alignmentMode: MangaDetailReadPosition = DEFAULT_DETAIL_READ_POSITION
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
  private observedAutomaticEdge?: number

  // The glass tab uses a padded inner slot. Publish the actual outer
  // capsule geometry, including the current grip edge and scroll morph.
  private readBounds = (): ReadButtonBounds => ({
    artworkId: 'manga-detail-floating-read', tint: this.glassTint,
    left: this.getUIContext().px2vp(this.pixelFrame.left), bottom: this.bottomInset + ThemeConstants.SPACE_SM,
    width: this.getUIContext().px2vp(this.pixelFrame.width), height: READ_BUTTON_HEIGHT,
  })

  aboutToAppear(): void {
    this.chrome.readButtonBounds = this.readBounds
    this.applyReadPosition()
  }

  @Monitor('alignmentMode')
  private applyReadPosition(): void {
    this.motionState.snapEdge(this.readPlacement.initialEdge(this.alignmentMode))
    this.observedAutomaticEdge = this.readPlacement.automaticEdge
  }

  @Monitor('readPlacement.automaticEdge')
  private onAutomaticEdgeChanged(): void {
    const next = this.readPlacement.automaticEdge
    if (this.alignmentMode === MangaDetailReadPosition.FIXED_LEFT ||
      this.alignmentMode === MangaDetailReadPosition.FIXED_RIGHT ||
      next === undefined || next === this.observedAutomaticEdge) return
    this.motionState.changeEdge(this.getUIContext(), next)
    this.observedAutomaticEdge = next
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
    const compression = READ_BUTTON_HEIGHT - baseWidth - recoil
    // Ease into the existing compression limit without clipping the tip's velocity.
    const knee = READ_BUTTON_MAX_COMPRESSION / 2
    const width = compression <= knee ? Math.min(availableWidth, baseWidth + recoil)
      : READ_BUTTON_HEIGHT - (READ_BUTTON_MAX_COMPRESSION - knee * knee / compression)
    const shift = (1 - 2 * edge) * recoil
    const iconX = (width - READ_BUTTON_HEIGHT) * edge + shift
    // At the anchored end the icon travels one recoil distance. The label
    // follows the moving edge plus that displacement, as in the HDS sample.
    const contentX = (edge >= 0.5 ? READ_BUTTON_LABEL_OUTER_INSET : READ_BUTTON_HEIGHT) + shift * (2 - edge)
    const contentWidth = Math.max(0, expandedWidth - READ_BUTTON_HEIGHT - READ_BUTTON_LABEL_OUTER_INSET)
    // Reveal the label from its leading edge at a stable line width and
    // baseline. Its viewport stops at the icon as the capsule closes.
    const contentEnd = edge >= 0.5 ? iconX : width - READ_BUTTON_LABEL_OUTER_INSET + Math.max(0, recoil)
    const clipWidth = Math.max(0, Math.min(contentWidth, contentEnd - contentX))
    // The matching recoil offsets can cancel to within a few floating-point
    // units. Keep a fully open label out of offscreen rendering for that recoil.
    const contentClipWidth = contentWidth - clipWidth <= 4 * Number.EPSILON * expandedWidth ? contentWidth : clipWidth
    // Trim only the leading-edge overlap caused by a change of hands.
    // The fixed-left rebound keeps the original position and alpha of the first glyph.
    const handTravel = (width - READ_BUTTON_HEIGHT) * edge
    const contentClipStart = edge >= 0.5 ? 0
      : Math.max(0, Math.min(handTravel, iconX + READ_BUTTON_HEIGHT - contentX))
    const reveal = clampProgress((pose.openness - 0.34) / 0.57)
    const contentOpacity = contentClipWidth > contentClipStart
      ? reveal * reveal * (3 - 2 * reveal) * Math.abs(2 * edge - 1) : 0
    return {
      availableWidth,
      width,
      shift,
      contentX,
      contentWidth,
      contentMask: contentOpacity > 0 ? readLabelMask(contentWidth, contentClipStart, contentClipWidth) : undefined,
      contentOpacity,
      iconX,
    }
  }

  @Computed
  private get pixelFrame(): ReadButtonPixelFrame {
    const ui = this.getUIContext()
    const frame = this.frame
    const edge = this.motionState.edge
    const width = Math.round(ui.vp2px(frame.width))
    const first = Math.round(ui.vp2px(this.leftInset))
    const last = Math.round(ui.vp2px(this.leftInset + frame.availableWidth))
    const iconWidth = Math.round(ui.vp2px(READ_BUTTON_HEIGHT))
    const left = Math.round(first + (last - first - width) * edge)
    // Anchor the icon in window pixels before deriving its capsule-local X.
    // This makes the approach independent of the animated width at either end.
    const iconLeft = Math.round(first + (last - first - iconWidth) * edge + ui.vp2px(frame.shift))
    const viewport = Math.max(Math.round(ui.vp2px(this.viewportWidth)), width)
    // The native floating bar centers inside Tabs. Both centering offsets
    // must be integral, while the visible capsule still moves in 1 px steps.
    const tabsWidth = viewport + (viewport - width) % 2
    const tabsInset = (tabsWidth - width) / 2
    return {
      left, width, tabsWidth, tabsInset, tabsLeft: left - tabsInset,
      iconX: iconLeft - left, iconWidth, contentX: Math.round(ui.vp2px(frame.contentX)),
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
    // Only the themed surface uses the stored percentage. The tinted surface uses a fixed 12%.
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
    const width = readButtonPx(this.pixelFrame.width)
    return {
      barWidth: { smallBarWidth: width, mediumBarWidth: width, largeBarWidth: width },
      barBottomMargin: this.bottomInset + ThemeConstants.SPACE_SM,
      maskColor: Color.Transparent,
      systemMaterial: this.material,
    }
  }

  private touchRegion(): Rectangle {
    return {
      x: readButtonPx(this.pixelFrame.tabsInset),
      y: `calc(100% - ${this.bottomInset + DETAIL_READ_BUTTON_CLEARANCE}vp)`,
      width: readButtonPx(this.pixelFrame.width),
      height: READ_BUTTON_HEIGHT,
    }
  }

  @Builder
  private ReadingLabelLines() {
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
  }

  @Builder
  private ReadingLabel() {
    Stack({ alignContent: Alignment.TopStart }) {
      this.ReadingLabelLines()
      if (this.frame.contentMask !== undefined) {
        Stack()
          .width('100%')
          .height('100%')
          .position({ x: 0, y: 0 })
          .linearGradient({ direction: GradientDirection.Right, colors: this.frame.contentMask })
          .blendMode(BlendMode.DST_IN, BlendApplyType.FAST)
          .hitTestBehavior(HitTestMode.None)
      }
    }
    .width(this.frame.contentWidth)
    .height('100%')
    .position({ x: readButtonPx(this.pixelFrame.contentX), y: 0 })
    .clip(true)
    // Isolate label pixels from the icon and the glass backdrop. At full width
    // the original text draws directly, including the last glyph or ellipsis.
    .blendMode(this.frame.contentMask === undefined ? BlendMode.NONE : BlendMode.SRC_OVER, BlendApplyType.OFFSCREEN)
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
        .width(readButtonPx(this.pixelFrame.iconWidth))
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .position({ x: readButtonPx(this.pixelFrame.iconX), y: 0 })
        .accessibilityLevel('no-hide-descendants')
      }
      .width('100%')
      .height('100%')
      .clip(true)
    }
    .id('manga-detail-floating-read')
    .width(readButtonPx(this.pixelFrame.width))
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
          .width(readButtonPx(this.pixelFrame.width))
          .height(READ_BUTTON_HEIGHT)
          .borderRadius(READ_BUTTON_HEIGHT / 2)
          .backgroundColor(this.tintUnderlay && !this.themed ? this.glassTint : Color.Transparent)
          .position({ left: readButtonPx(this.pixelFrame.left), bottom: this.bottomInset + ThemeConstants.SPACE_SM })
          .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY)
          .onTouch((event: TouchEvent): void => { event.stopPropagation() })
        Tabs({ barPosition: BarPosition.End }) {
          TabContent() {}.tabBar(this.ReadControl())
        }
        .width(readButtonPx(this.pixelFrame.tabsWidth))
        .height('100%')
        .position({ left: readButtonPx(this.pixelFrame.tabsLeft), bottom: 0 })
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
        .width(readButtonPx(this.pixelFrame.width))
        .height(READ_BUTTON_HEIGHT)
        .borderRadius(READ_BUTTON_HEIGHT / 2)
        .backgroundBlurStyle(komaBlurDisabled() ? BlurStyle.NONE : BlurStyle.COMPONENT_THICK)
        .backgroundColor(komaBlurDisabled() || this.themed ? this.glassTint : ThemeConstants.MODAL_CARD)
        .shadow(ShadowStyle.OUTER_DEFAULT_MD)
        .position({ left: readButtonPx(this.pixelFrame.left), bottom: this.bottomInset + ThemeConstants.SPACE_SM })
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
