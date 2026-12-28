import { appMotion } from '../../state/AppMotion'
import { connectLibraryCoverLayout, LibraryCoverLayoutState } from '../../state/LibraryCoverLayoutState'

export const LIBRARY_COUNT_DURATION = 440

// Keep the decimal places stable (119 → 19 keeps both digits). The caller
// changes the value and its neighbouring labels in one layout transaction.
// NumericTextTransition runs on its own faster clock on device.
@ComponentV2
export struct KomaRollingNumber {
  @Require @Param digits: string
  @Require @Param color: ResourceColor
  @Require @Param digitSize: number
  @Param leading: Length | undefined = undefined
  // A freshly mounted ratio already inherits its parent's transition.
  // Never start an independent delayed digit entrance on bind or reuse.
  @Param inheritTiming: boolean = false
  @Param minSize: number | undefined = undefined
  @Param weight: FontWeight = FontWeight.Normal
  @Local private layout: LibraryCoverLayoutState = connectLibraryCoverLayout()
  private readonly digitRoll = TransitionEffect.asymmetric(
    TransitionEffect.translate({ y: '-100%' }), TransitionEffect.translate({ y: '100%' }))

  private leadingDigitTransition(): TransitionEffect {
    if (this.layout.layoutMotion === 'off') return TransitionEffect.IDENTITY
    if (this.inheritTiming) return TransitionEffect.OPACITY
    // Leading digits leave while their space is still available and enter
    // once the other digits have made room. Never squash or crop a glyph.
    const half = appMotion().duration(LIBRARY_COUNT_DURATION / 2)
    return TransitionEffect.asymmetric(
      TransitionEffect.OPACITY.animation({ duration: half, delay: half, curve: Curve.EaseIn }),
      TransitionEffect.OPACITY.animation({ duration: half, curve: Curve.EaseOut }))
  }

  private places(): number[] {
    return Array.from(this.digits, (_digit: string, index: number): number => this.digits.length - index - 1)
  }

  build() {
    Row() {
      ForEach(this.places(), (place: number) => {
        Stack() {
          ForEach([this.digits.charAt(this.digits.length - place - 1)], (digit: string) => {
            Text(digit)
              .fontSize(this.digitSize).fontWeight(this.weight).lineHeight(this.leading)
              .minFontSize(this.minSize).maxFontSize(this.minSize === undefined ? undefined : this.digitSize)
              .fontColor(this.color).maxLines(1)
              .transition(this.layout.layoutMotion === 'off' ? TransitionEffect.IDENTITY : this.digitRoll)
          }, (digit: string): string => digit)
        }
        .clip(true)
        .transition(this.leadingDigitTransition())
      }, (place: number): string => place.toString())
    }
  }
}
