import { image } from '@kit.ImageKit'
import { MANGA_DETAIL_SOURCE_SURFACE_SCALE, MANGA_DETAIL_SOURCE_SURFACE_DIMMED_BRIGHTNESS } from '../state/MangaDetailTransitionState'
import { AnimatorResult, UIContext, UIUtils, curves } from '@kit.ArkUI'
import { connectLayoutSafeArea } from '../state/LayoutSafeAreaState'
import { screenCornerRadii } from '../utils/ScreenCorners'
import { ReaderCardEntry, ReaderEntrySurface } from '../state/ReaderEntrySurface'
import { beginAppMotion } from '../state/RootScrollActivity'
import {
  mangaDetailBrightnessAt, detailMotionDuration,
  MANGA_DETAIL_OPEN_CURVE, MANGA_DETAIL_CLOSE_CURVE,
} from './MangaDetailTransitionCoordinator'

interface ReadAnchor {
  artworkId: string
  fillsFrame: boolean
  tint: ResourceColor
  x: number
  y: number
  width: number
  height: number
  viewportWidth: number
  viewportHeight: number
  radius: number | BorderRadiuses
  screenRadius: number | BorderRadiuses
}

function corners(radius: number | BorderRadiuses): BorderRadiuses {
  return typeof radius === 'number' ?
    { topLeft: radius, topRight: radius, bottomLeft: radius, bottomRight: radius } : radius
}

// One push owns both legs. Clip a full-size reader so the page layout and
// reading position never follow the aspect ratio of the opening capsule.
@ObservedV2
export class ReadButtonTransition {
  readonly chrome: ReaderEntrySurface
  @Trace private anchor: ReadAnchor
  @Trace active: boolean = true
  @Trace opacity: number = 0
  @Trace labelOpacity: number = 1
  @Trace label?: image.PixelMap = undefined
  private transitionId: number = 0
  private openingAnimator?: AnimatorResult
  private openingTime: number = 0

  private stopOpening(): void {
    const animator = this.openingAnimator
    this.openingAnimator = undefined
    animator?.cancel()
  }
  get card(): boolean { return this.chrome instanceof ReaderCardEntry }
  // The circular MiniBar keeps the button's geometry, but like a card it
  // paints the whole window. Re-evaluate on POP if HDS changed the slot.
  get fillsFrame(): boolean { return this.anchor.fillsFrame }
  get tint(): ResourceColor { return this.anchor.tint }
  get labelWidth(): number { return this.anchor.width }
  get labelHeight(): number { return this.anchor.height }

  // The button artwork and the reader share the exact same window.
  // Let the ink stretch with the plate before the portrait page takes over.
  get labelScaleX(): number { return Math.min(3, this.frameWidth / this.anchor.width) }
  get labelScaleY(): number { return Math.min(this.labelScaleX * 1.3, this.frameHeight / this.anchor.height) }

  // A pill supplies transparent ink. A card owns its whole painted face.
  private captureLabel(ui: UIContext, anchor: ReadAnchor): void {
    try {
      this.label = ui.getComponentSnapshot().getSync(anchor.artworkId)
    } catch (_error) {
      this.label = undefined
    }
  }
  @Trace private x: number = 0
  @Trace private y: number = 0
  @Trace radius: number | BorderRadiuses = 0

  private constructor(chrome: ReaderEntrySurface, anchor: ReadAnchor) {
    this.chrome = chrome
    this.anchor = anchor
    this.radius = anchor.radius
  }

  get viewportWidth(): number | undefined { return this.active ? this.anchor.viewportWidth : undefined }
  get viewportHeight(): number | undefined { return this.active ? this.anchor.viewportHeight : undefined }
  private get frameWidth(): number { return this.anchor.width + (this.anchor.viewportWidth - this.anchor.width) * this.x }
  private get frameHeight(): number { return this.anchor.height + (this.anchor.viewportHeight - this.anchor.height) * this.y }
  get width(): number | undefined { return this.active ? this.frameWidth : undefined }
  get height(): number | undefined { return this.active ? this.frameHeight : undefined }
  get offsetX(): number {
    return (1 - this.x) * (this.anchor.x + (this.anchor.width - this.anchor.viewportWidth) / 2)
  }
  get offsetY(): number {
    return (1 - this.y) * (this.anchor.y + (this.anchor.height - this.anchor.viewportHeight) / 2)
  }
  get contentScale(): number {
    return Math.max(this.frameWidth / this.anchor.viewportWidth, this.frameHeight / this.anchor.viewportHeight)
  }

  // Start by scaling the actual button in its own aspect ratio. As it
  // unfolds, the longer axis catches up. On return reserve the latter half
  // for the stretched plate instead of fading a tiny button in at the end.
  private morph(ui: UIContext, opening: boolean, duration: number, curve: curves.ICurve, finish: () => void,
    reversing: boolean, hasPreview: boolean): void {
    const a = this.anchor
    const card = this.card
    const screen = a.screenRadius
    const source = a.radius
    const start = corners(source)
    const end = corners(screen)
    const dx = Math.max(0, Math.min(a.x, a.viewportWidth - a.x - a.width))
    const dy = Math.max(0, Math.min(a.y, a.viewportHeight - a.y - a.height))
    const growX = a.viewportWidth / a.width - 1
    const growY = a.viewportHeight / a.height - 1
    const ratio = Math.min(growX, growY) / Math.max(0.001, growX, growY)
    const circle = a.width === a.height && source === a.width / 2
    const screenSide = Math.min(a.viewportWidth, a.viewportHeight)
    // PUSH must expose the last presented pose. Native keyframe events
    // publish their final targets up front, even while the button is small.
    const from = reversing ? Math.max(this.x, this.y) : 1
    const fromTime = reversing ? this.openingTime : 1
    const fromOpacity = reversing ? this.opacity : 1
    const brightness = mangaDetailBrightnessAt(opening, this.chrome.readerBackdropBrightness)
    const pose = (time: number): (() => void) => {
      const phase = opening ? Math.pow(time, 1.6) : time
      const travel = Math.min(1, Math.max(0, curve.interpolate(phase)))
      const remaining = Math.sqrt(1 - travel)
      const progress = opening ? travel : from * remaining
      const light = brightness(opening ? progress : 1 - remaining)
      // A card already has a full face. Both edges move together while
      // the artwork fills the clip at its own aspect ratio. Only the
      // button needs the longer axis to catch up after its initial stretch.
      const long = card ? progress : progress * (ratio + (1 - ratio) * progress * progress)
      const x = growX > growY ? long : progress
      const y = growY > growX ? long : progress
      const mix = opening ? time : fromTime * (1 - time)
      const clearance = Math.min(dx, dy)
      const corner = (first: number, last: number): number => {
        // The short side follows progress on both legs. Interpolate the
        // fraction it rounds off: a nearly fixed radius squares a circle
        // as soon as the first few frames double its diameter.
        if (circle) {
          const side = a.width + (screenSide - a.width) * progress
          return side * (0.5 + (last / screenSide - 0.5) * progress)
        }
        if (card) return first + (last - first) * progress
        // A wide pill must keep its grip corner within the near edges.
        return first + Math.min(dx * x, dy * y) + (last - first - clearance) * mix
      }
      const radii: number | BorderRadiuses = typeof source === 'number' && typeof screen === 'number' ?
        corner(source, screen) : {
          topLeft: corner(Number(start.topLeft), Number(end.topLeft)),
          topRight: corner(Number(start.topRight), Number(end.topRight)),
          bottomLeft: corner(Number(start.bottomLeft), Number(end.bottomLeft)),
          bottomRight: corner(Number(start.bottomRight), Number(end.bottomRight)),
        }
      const fadeSpan = opening ? 0.44 : Math.max(0.001, Math.min(0.36, from - 0.30))
      // A same-page preview decodes asynchronously. Use the button's
      // existing handoff window for it, including interrupted openings.
      // A loading canvas can blend from the start. Neither delays the route.
      const fade = card && !(hasPreview && (opening || reversing)) ? Math.min(1, progress / 0.45) :
        fromOpacity * Math.max(0, Math.min(1, (progress - 0.30) / fadeSpan))
      return (): void => {
        // #359: keep the backdrop and the foreground in this same frame.
        // A separate animateTo would finish dimming at just 11% expansion.
        this.chrome.readerBackdropScale = 1 + (MANGA_DETAIL_SOURCE_SURFACE_SCALE - 1) * progress
        this.chrome.readerBackdropBrightness = light
        this.x = x
        this.y = y
        this.radius = radii
        this.labelOpacity = 1 - fade
        this.opacity = fade
      }
    }
    if (opening) {
      const animator = ui.createAnimator({ duration, easing: 'linear', delay: 0, fill: 'forwards',
        direction: 'normal', iterations: 1, begin: 0, end: 1 })
      this.openingAnimator = animator
      // A POP can interrupt the PUSH before its final frame. Release the
      // old proxy without letting it overwrite the pose where we reversed.
      animator.onCancel = finish
      animator.onFrame = (time: number): void => {
        if (this.openingAnimator !== animator) return
        this.openingTime = time
        pose(time)()
      }
      animator.onFinish = (): void => {
        if (this.openingAnimator !== animator) return
        this.openingAnimator = undefined
        this.openingTime = 1
        pose(1)()
        finish()
      }
      animator.play()
      return
    }
    const frames: KeyframeState[] = []
    for (let elapsed = 0; elapsed < duration; elapsed += 20) {
      const step = Math.min(20, duration - elapsed)
      frames.push({ duration: step, curve: Curve.Linear, event: pose((elapsed + step) / duration) })
    }
    // Page availability never pauses the navigation clock.
    ui.keyframeAnimateTo({ onFinish: finish }, frames)
  }

  private static measure(ui: UIContext, chrome: ReaderEntrySurface): ReadAnchor | undefined {
    const pill = chrome.readButtonBounds?.()
    if (pill === undefined) return undefined
    const viewport = connectLayoutSafeArea().windowSizeVp
    const y = viewport.height - pill.bottom - pill.height
    if (!(pill.width > 0 && pill.height > 0 && pill.left >= 0 && y >= 0 &&
      pill.left + pill.width <= viewport.width + 1 && pill.bottom >= 0)) return undefined
    return { artworkId: pill.artworkId, fillsFrame: chrome instanceof ReaderCardEntry || pill.fillsFrame === true,
      tint: pill.tint, x: pill.left, y, width: pill.width, height: pill.height,
      radius: pill.radius ?? Math.min(pill.width, pill.height) / 2,
      viewportWidth: viewport.width, viewportHeight: viewport.height, screenRadius: screenCornerRadii(ui) }
  }

  static capture(ui: UIContext, chrome: ReaderEntrySurface): ReadButtonTransition | undefined {
    const anchor = ReadButtonTransition.measure(ui, chrome)
    if (!anchor) return undefined
    const flight = new ReadButtonTransition(chrome, anchor)
    flight.captureLabel(ui, anchor)
    if (flight.card && !flight.label) return undefined
    return flight
  }

  transition(ui: UIContext, opening: boolean, afterLayout: (run: () => void) => void,
    hasPreview: boolean = false): NavigationAnimatedTransition {
    // Back can start a POP before Navigation delivers the PUSH completion.
    // Only the newest leg may change the clip, backdrop or captured artwork.
    const id = ++this.transitionId
    const reversing = !opening && this.active && this.chrome.readButtonInTransition
    const duration = detailMotionDuration(opening)
    let releaseMotion: (() => void) | undefined
    let ended = false
    const current = (): boolean => !ended && id === this.transitionId
    return {
      timeout: 2500,
      transition: (proxy: NavigationTransitionProxy): void => {
        if (!current()) return
        releaseMotion = beginAppMotion(duration + 200)
        if (reversing) this.stopOpening()
        const animate = (): void => {
          if (!current()) return
          if (!opening && !reversing) {
            // Resolve after the covered page has published the latest reading
            // position. Do not reuse a slot now occupied by another work.
            const target = ReadButtonTransition.measure(ui, this.chrome)
            if (target === undefined) { proxy.finishTransition(); return }
            this.captureLabel(ui, target)
            if (this.card && !this.label) { proxy.finishTransition(); return }
            UIUtils.applySync((): void => {
              this.chrome.readerBackdropScale = MANGA_DETAIL_SOURCE_SURFACE_SCALE
              this.chrome.readerBackdropBrightness = MANGA_DETAIL_SOURCE_SURFACE_DIMMED_BRIGHTNESS
              this.anchor = target
              this.radius = target.screenRadius
              this.labelOpacity = 0
              this.active = true
            })
          }
          // A reversed PUSH still owns a Navigation proxy. Acknowledge its
          // completion, but let only the newest leg restore the source.
          const finish = (): void => { if (!ended) proxy.finishTransition() }
          const curve = opening ? MANGA_DETAIL_OPEN_CURVE : MANGA_DETAIL_CLOSE_CURVE
          this.morph(ui, opening, duration, curve, finish, reversing, hasPreview)
        }
        this.chrome.readButtonInTransition = true
        if (opening || reversing) animate()
        else afterLayout(animate)
      },
      onTransitionEnd: (success: boolean): void => {
        releaseMotion?.()
        if (ended) return
        ended = true
        if (id !== this.transitionId) return
        this.stopOpening()
        this.chrome.readerBackdropScale = 1
        this.chrome.readerBackdropBrightness = 1
        this.chrome.readButtonInTransition = false
        const label = this.label
        this.label = undefined
        label?.release().catch((_error: Error): void => {})
        this.labelOpacity = 1
        if (opening === success) {
          this.opacity = 1
          this.x = 1
          this.y = 1
          this.active = false
        }
      },
    }
  }
}
