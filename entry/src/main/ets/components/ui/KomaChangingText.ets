import { AnimatorResult, RectShape, TextModifier } from '@kit.ArkUI'
import { appMotion } from '../../state/AppMotion'
import { connectLibraryCoverLayout } from '../../state/LibraryCoverLayoutState'
import { LibraryContentMotion } from '../../state/LibraryMotion'
import { komaTagStyle } from '../../theme/KomaChipSize'
import { ThemeConstants } from '../../theme/ThemeConstants'

// Use only on the changing part of an already mounted control. Native menus,
// toggles and drag callbacks have their own clocks.
export const CONTROL_CHANGE_MS = 200

export function controlFeedback(): AnimateParam {
  return { duration: connectLibraryCoverLayout().layoutMotion === 'off' ? 0 :
    appMotion().duration(CONTROL_CHANGE_MS), curve: Curve.EaseInOut }
}

// A disabled layout must also suppress the implicit transition on inserted nodes.
export function controlTransition(): TransitionEffect {
  const feedback = controlFeedback()
  return feedback.duration === 0 ? TransitionEffect.IDENTITY : TransitionEffect.OPACITY.animation(feedback)
}

// Chapter choices reverse their contrast. Interpolating both colours (or
// crossfading two entire faces) makes the letters disappear halfway through.
// Only identical captions can share ComicCoverComparison's split edge.
// The parent always uses the live action label for input and speech.
@ComponentV2
export struct ChapterChoiceText {
  @Require @Param label: string
  @Param activeLabel: string = ''
  @Require @Param selected: boolean
  @Require @Param idleInk: ResourceColor
  @Require @Param idleFill: ResourceColor
  @Param breakWords: boolean = false
  @Param buttonHeight: number = 0
  @Param buttonInset: number = 0
  @Local private progress: number = 0
  @Local private faceWidth: number = 0
  @Local private faceHeight: number = 0
  private idlePx: number = 0
  private activePx: number = 0
  private animator?: AnimatorResult

  aboutToAppear(): void { this.progress = this.selected ? 1 : 0 }

  private stop(): void {
    const previous = this.animator
    this.animator = undefined
    previous?.cancel()
  }

  aboutToDisappear(): void { this.stop() }

  @Monitor('selected')
  private change(): void {
    this.stop()
    const end = this.selected ? 1 : 0
    const distance = Math.abs(end - this.progress)
    if (distance === 0 || this.faceWidth <= 0 || this.faceHeight <= 0 ||
      connectLibraryCoverLayout().layoutMotion === 'off') {
      this.progress = end
      return
    }
    const ui = this.getUIContext()
    if (this.buttonHeight > 0 && (this.progress === 0 || this.progress === 1)) {
      // Keep the mounted endpoint's real width. Measure the other localized
      // word once, then reuse both endpoints if the action reverses in flight.
      const next = ui.getMeasureUtils().measureText({ textContent: this.selected ? this.activeLabel : this.label,
        fontSize: `${ThemeConstants.FONT_SIZE_BODY}fp`, fontWeight: FontWeight.Medium })
      const nextPx = Math.round(next + 2 * ui.vp2px(this.buttonInset))
      const currentPx = Math.round(ui.vp2px(this.faceWidth))
      this.idlePx = this.selected ? currentPx : nextPx
      this.activePx = this.selected ? nextPx : currentPx
    }
    const animator = ui.createAnimator({
      duration: Math.max(1, appMotion().duration(CONTROL_CHANGE_MS * distance)),
      easing: 'ease-in-out', delay: 0, fill: 'forwards', direction: 'normal', iterations: 1,
      begin: this.progress, end,
    })
    this.animator = animator
    animator.onFrame = (value: number): void => {
      if (this.animator === animator) this.progress = value
    }
    animator.onFinish = (): void => {
      if (this.animator !== animator) return
      this.animator = undefined
      this.progress = end
    }
    animator.play()
  }

  private buttonWidth(): number | undefined {
    if (this.buttonHeight === 0 || this.progress <= 0 || this.progress >= 1) return undefined
    return this.getUIContext().px2vp(Math.round(this.idlePx + (this.activePx - this.idlePx) * this.progress))
  }

  private split(active: boolean): RectShape | undefined {
    if (this.progress <= 0 || this.progress >= 1) return undefined
    const ui = this.getUIContext()
    const pixels = ui.vp2px(this.faceWidth)
    const edge = ui.px2vp(Math.max(1, Math.min(Math.floor(pixels) - 1, Math.round(pixels * this.progress))))
    return new RectShape({ width: active ? edge : Math.max(0, this.faceWidth - edge),
      height: this.faceHeight }).offset({ x: active ? 0 : edge, y: 0 })
  }

  private tagStyle(): TextModifier {
    const style = komaTagStyle()
    if (this.breakWords) style.wordBreak(WordBreak.BREAK_WORD)
    return style
  }

  @Builder
  private Face(active: boolean) {
    Row() {
      Text(this.label)
        .attributeModifier(this.tagStyle())
        .fontColor(active ? $r('app.color.koma_action_on_accent') : this.idleInk)
        .backgroundColor(active ? ThemeConstants.BRAND_PRIMARY : this.idleFill)
    }
    .visibility((active ? this.progress > 0 : this.progress < 1) ? Visibility.Visible : Visibility.Hidden)
    .clipShape(this.split(active))
  }

  // Cutting two different words at a moving edge can spell “完量”. Blend
  // only the fills. One uncut word and its ink change at zero opacity.
  // Width and both fades follow the same position even on a rapid reversal.
  @Builder
  private BatchContent() {
    Stack() {
      Row()
        .width(this.buttonWidth() ?? 0).height(this.buttonHeight)
        .borderRadius(this.buttonHeight / 2)
        .backgroundColor(ThemeConstants.BRAND_PRIMARY).opacity(this.progress)
      Text(this.progress < 0.5 ? this.label : this.activeLabel)
        .fontSize(ThemeConstants.FONT_SIZE_BODY).fontWeight(FontWeight.Medium)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(0)
        .fontColor(this.progress < 0.5 ? this.idleInk : $r('app.color.koma_action_on_accent'))
        .height(this.buttonHeight).width(this.buttonWidth()).textAlign(TextAlign.Center)
        .padding(this.buttonWidth() === undefined ? { left: this.buttonInset, right: this.buttonInset } : 0)
        .opacity(Math.abs(1 - 2 * this.progress))
    }
    .backgroundColor(this.progress >= 1 ? ThemeConstants.BRAND_PRIMARY : this.idleFill)
    .borderRadius(this.buttonHeight / 2)
  }

  build() {
    Stack() {
      if (this.buttonHeight > 0) {
        this.BatchContent()
      } else {
        this.Face(false)
        this.Face(true)
      }
    }
    .onSizeChange((_old: SizeOptions, size: SizeOptions): void => {
      this.faceWidth = Number(size.width)
      this.faceHeight = Number(size.height)
    })
    .accessibilityLevel('no-hide-descendants')
    .hitTestBehavior(HitTestMode.None)
  }
}

@ComponentV2
export struct KomaChangingText {
  @Require @Param value: string
  @Require @Param textSize: number
  @Require @Param ink: ResourceColor
  @Param weight: FontWeight = FontWeight.Normal
  @Param lines: number | undefined = 1
  @Param leading: Length | undefined = undefined
  @Param family: string | undefined = undefined
  @Param counter: boolean = false
  @Local private shown: string = ''
  @Local private alpha: number = 1
  private readonly motion: LibraryContentMotion = new LibraryContentMotion()
  private leaving: boolean = false

  aboutToAppear(): void {
    this.leaving = false
    this.shown = this.value
    this.alpha = 1
  }

  aboutToDisappear(): void { this.motion.cancel() }

  @Monitor('value')
  private updateText(): void {
    const ui = this.getUIContext()
    if (this.counter) {
      this.motion.update(ui, CONTROL_CHANGE_MS, (): boolean => this.shown !== this.value,
        (): void => { this.shown = this.value })
      return
    }
    if (connectLibraryCoverLayout().layoutMotion === 'off') {
      this.motion.cancel()
      this.leaving = false
      this.shown = this.value
      this.alpha = 1
      return
    }
    // Long labels cannot share a line during a crossfade. Keep one native Text
    // and the latest accessible name. A third value can reuse a pending exit.
    const reveal = (): void => {
      this.leaving = false
      this.motion.update(ui, CONTROL_CHANGE_MS / 2, (): boolean => true, (): void => { this.alpha = 1 })
    }
    if (this.shown === this.value) {
      reveal()
      return
    }
    if (this.leaving) return
    this.leaving = true
    this.motion.update(ui, CONTROL_CHANGE_MS / 2, (): boolean => true, (): void => {
      this.alpha = 0
    }, (): void => {
      this.shown = this.value
      reveal()
    })
  }

  build() {
    Stack({ alignContent: Alignment.Start }) {
      if (this.counter) {
        ForEach([this.shown], (label: string): void => {
          Text(label)
            .fontSize(this.textSize).fontWeight(this.weight).fontFamily(this.family).lineHeight(this.leading)
            .fontColor(this.ink)
            .maxLines(this.lines)
            .textOverflow({ overflow: this.lines === undefined ? TextOverflow.Clip : TextOverflow.Ellipsis })
            .transition(TransitionEffect.OPACITY)
            .accessibilityLevel('no')
        }, (label: string): string => label)
      } else {
        Text(this.shown)
          .fontSize(this.textSize).fontWeight(this.weight).fontFamily(this.family).lineHeight(this.leading)
          .fontColor(this.ink).opacity(this.alpha)
          .maxLines(this.lines)
          .textOverflow({ overflow: this.lines === undefined ? TextOverflow.Clip : TextOverflow.Ellipsis })
          .accessibilityLevel('no')
      }
    }
    .accessibilityGroup(true)
    .accessibilityText(this.value)
  }
}
