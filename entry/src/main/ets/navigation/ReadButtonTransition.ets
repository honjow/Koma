import { image } from '@kit.ImageKit'
import { MANGA_DETAIL_SOURCE_SURFACE_SCALE, MANGA_DETAIL_SOURCE_SURFACE_DIMMED_BRIGHTNESS } from '../state/MangaDetailTransitionState'
import { UIContext, UIUtils, curves } from '@kit.ArkUI'
import { connectLayoutSafeArea } from '../state/LayoutSafeAreaState'
import { screenCornerRadii } from '../utils/ScreenCorners'
import { MangaDetailRouteChromeState } from '../state/MangaDetailRouteChromeState'
import {
  mangaDetailBrightnessAnimation, MANGA_DETAIL_OPEN_DURATION_MS, MANGA_DETAIL_CLOSE_DURATION_MS,
  MANGA_DETAIL_OPEN_CURVE, MANGA_DETAIL_CLOSE_CURVE,
} from './MangaDetailTransitionCoordinator'

interface ReadAnchor {
  tint: ResourceColor
  x: number
  y: number
  width: number
  height: number
  viewportWidth: number
  viewportHeight: number
  screenRadius: number | BorderRadiuses
}

// One push owns both legs. Clip a full-size reader so the page layout and
// reading position never follow the aspect ratio of the opening capsule.
@ObservedV2
export class ReadButtonTransition {
  readonly chrome: MangaDetailRouteChromeState
  @Trace private anchor: ReadAnchor
  @Trace active: boolean = true
  @Trace opacity: number = 0
  @Trace labelOpacity: number = 1
  @Trace label?: image.PixelMap = undefined
  get tint(): ResourceColor { return this.anchor.tint }
  get labelWidth(): number { return this.anchor.width }
  get labelHeight(): number { return this.anchor.height }

  // The button artwork and the reader share the exact same window.
  // Let the ink stretch with the plate before the portrait page takes over.
  get labelScaleX(): number { return Math.min(3, this.frameWidth / this.anchor.width) }
  get labelScaleY(): number { return Math.min(this.labelScaleX * 1.3, this.frameHeight / this.anchor.height) }

  // Capture just the transparent label and icon, never the old rounded plate.
  private captureLabel(ui: UIContext): void {
    try {
      this.label = ui.getComponentSnapshot().getSync('manga-detail-floating-read')
    } catch (_error) {
      this.label = undefined
    }
  }
  @Trace private x: number = 0
  @Trace private y: number = 0
  @Trace radius: number | BorderRadiuses = 0

  private constructor(chrome: MangaDetailRouteChromeState, anchor: ReadAnchor) {
    this.chrome = chrome
    this.anchor = anchor
    this.radius = Math.min(anchor.width, anchor.height) / 2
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

  private waitingForPreview: boolean = false
  private resumeHandoff?: () => void
  private previewTimer: number = -1

  expectPreview(): void {
    // Keep the local image eligible for a first draw behind the plate.
    this.waitingForPreview = true
    this.opacity = 0.001
  }

  previewReady(): void {
    this.waitingForPreview = false
    if (this.previewTimer >= 0) clearTimeout(this.previewTimer)
    this.previewTimer = -1
    const resume = this.resumeHandoff
    this.resumeHandoff = undefined
    resume?.()
  }

  // Start by scaling the actual button in its own aspect ratio. As it
  // unfolds, the longer axis catches up. On return reserve the latter half
  // for the stretched plate instead of fading a tiny button in at the end.
  private morph(ui: UIContext, opening: boolean, duration: number, curve: curves.ICurve, finish: () => void): void {
    const a = this.anchor
    const screen = a.screenRadius
    const start = Math.min(a.width, a.height) / 2
    const dx = Math.max(0, Math.min(a.x, a.viewportWidth - a.x - a.width))
    const dy = Math.max(0, Math.min(a.y, a.viewportHeight - a.y - a.height))
    const growX = a.viewportWidth / a.width - 1
    const growY = a.viewportHeight / a.height - 1
    const ratio = Math.min(growX, growY) / Math.max(0.001, growX, growY)
    const frames: KeyframeState[] = []
    for (let elapsed = 0; elapsed < duration; elapsed += 20) {
      const step = Math.min(20, duration - elapsed)
      const time = (elapsed + step) / duration
      // A small button needs more time in the early part of the card
      // curve. Spend that time stretching the source while the file decodes.
      const phase = opening ? Math.pow(time, 1.6) : time
      const travel = Math.min(1, Math.max(0, curve.interpolate(phase)))
      const progress = opening ? travel : Math.sqrt(1 - travel)
      const long = progress * (ratio + (1 - ratio) * progress * progress)
      const x = growX > growY ? long : progress
      const y = growY > growX ? long : progress
      // Radius growth must fit the travel of the near edges. Using a
      // fraction of the growing short side cuts back into the grip corner.
      const mix = opening ? time : 1 - time
      const clearance = Math.min(dx, dy)
      const corner = (end: number): number =>
        start + Math.min(dx * x, dy * y) + (end - start - clearance) * mix
      const radii: number | BorderRadiuses = typeof screen === 'number' ? corner(screen) : {
        topLeft: corner(Number(screen.topLeft)), topRight: corner(Number(screen.topRight)),
        bottomLeft: corner(Number(screen.bottomLeft)), bottomRight: corner(Number(screen.bottomRight)),
      }
      const fade = Math.max(0, Math.min(1, (progress - 0.30) / (opening ? 0.44 : 0.36)))
      frames.push({ duration: step, curve: Curve.Linear, event: (): void => {
        this.x = x
        this.y = y
        this.radius = radii
        this.labelOpacity = 1 - fade
        this.opacity = this.waitingForPreview ? 0.001 : fade
      } })
    }
    // Stretch immediately, but do not fade the label into an undecoded
    // file. A failed or stalled read hands off to normal reader loading.
    if (opening && this.waitingForPreview) {
      const lead = frames.splice(0, 6)
      ui.keyframeAnimateTo({ onFinish: (): void => {
        const resume = (): void => {
          if (this.active) ui.keyframeAnimateTo({ onFinish: finish }, frames)
        }
        if (!this.waitingForPreview) { resume(); return }
        this.resumeHandoff = resume
        this.previewTimer = setTimeout((): void => this.previewReady(), 200)
      } }, lead)
    } else {
      ui.keyframeAnimateTo({ onFinish: finish }, frames)
    }
  }

  private static measure(ui: UIContext, chrome: MangaDetailRouteChromeState): ReadAnchor | undefined {
    const pill = chrome.readButtonBounds?.()
    if (pill === undefined) return undefined
    const viewport = connectLayoutSafeArea().windowSizeVp
    const y = viewport.height - pill.bottom - pill.height
    if (!(pill.width > 0 && pill.height > 0 && pill.left >= 0 && y >= 0 &&
      pill.left + pill.width <= viewport.width + 1 && pill.bottom >= 0)) return undefined
    return { tint: pill.tint, x: pill.left, y, width: pill.width, height: pill.height,
      viewportWidth: viewport.width, viewportHeight: viewport.height, screenRadius: screenCornerRadii(ui) }
  }

  static capture(ui: UIContext, chrome: MangaDetailRouteChromeState): ReadButtonTransition | undefined {
    const anchor = ReadButtonTransition.measure(ui, chrome)
    if (!anchor) return undefined
    const flight = new ReadButtonTransition(chrome, anchor)
    flight.captureLabel(ui)
    return flight
  }

  transition(ui: UIContext, opening: boolean, afterLayout: (run: () => void) => void): NavigationAnimatedTransition {
    let ended = false
    return {
      timeout: 2500,
      transition: (proxy: NavigationTransitionProxy): void => {
        const animate = (): void => {
          if (ended) return
          if (!opening) {
            // Re-mount only the button before onShown. Its own placement policy
            // resolves the latest grip, insets and title width after reading.
            const target = ReadButtonTransition.measure(ui, this.chrome)
            if (target === undefined) { proxy.finishTransition(); return }
            this.captureLabel(ui)
            UIUtils.applySync((): void => {
              this.chrome.readerBackdropScale = MANGA_DETAIL_SOURCE_SURFACE_SCALE
              this.chrome.readerBackdropBrightness = MANGA_DETAIL_SOURCE_SURFACE_DIMMED_BRIGHTNESS
              this.anchor = target
              this.radius = target.screenRadius
              this.labelOpacity = 0
              this.active = true
            })
          }
          ui.animateTo(mangaDetailBrightnessAnimation(opening), (): void => {
            this.chrome.readerBackdropBrightness = opening ? MANGA_DETAIL_SOURCE_SURFACE_DIMMED_BRIGHTNESS : 1
          })
          const duration = opening ? MANGA_DETAIL_OPEN_DURATION_MS : MANGA_DETAIL_CLOSE_DURATION_MS
          const curve = opening ? MANGA_DETAIL_OPEN_CURVE : MANGA_DETAIL_CLOSE_CURVE
          this.morph(ui, opening, duration, curve, (): void => { if (!ended) proxy.finishTransition() })
          ui.animateTo({ duration, curve }, (): void => {
            this.chrome.readerBackdropScale = opening ? MANGA_DETAIL_SOURCE_SURFACE_SCALE : 1
          })
        }
        this.chrome.readButtonInTransition = true
        if (opening) animate()
        else afterLayout(animate)
      },
      onTransitionEnd: (success: boolean): void => {
        ended = true
        this.resumeHandoff = undefined
        this.previewReady()
        this.chrome.readerBackdropScale = 1
        this.chrome.readerBackdropBrightness = 1
        this.chrome.readButtonInTransition = false
        const label = this.label
        this.label = undefined
        label?.release().catch((_error: Error): void => {})
        this.labelOpacity = 1
        if (opening || !success) {
          this.opacity = 1
          this.x = 1
          this.y = 1
          this.active = false
        }
      },
    }
  }
}
