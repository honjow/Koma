import { ThemeConstants } from '../../theme/ThemeConstants'

export type KomaIconButtonKind = 'primary' | 'secondary' | 'danger' | 'ghost'

@ComponentV2
export struct KomaIconButton {
  @Param accessibilityLabel: string = ''
  @Param icon: Resource = $r('sys.symbol.gearshape')
  // A local check may replace its glyph, never its hit area or siblings.
  @Param loading: boolean = false
  @Param animateLoading: boolean = false
  @Param replaceIcon: boolean = false
  @Param kind: KomaIconButtonKind = 'ghost'
  @Param isEnabled: boolean = true
  @Param controlSize: number = ThemeConstants.ACTION_CHIP_HEIGHT
  @Param iconSize: number = ThemeConstants.FONT_SIZE_H2
  @Param iconWeight: FontWeight = FontWeight.Normal
  @Param accentColor: ResourceColor | undefined = undefined
  @Param iconOffset: Position = { x: 0, y: 0 }
  @Event action: () => void = () => {}

  private buttonForegroundColor(): ResourceColor {
    if (!this.isEnabled) {
      return ThemeConstants.TEXT_TERTIARY
    }
    if (this.kind === 'primary' || this.kind === 'danger') {
      return ThemeConstants.TEXT_ON_BRAND
    }
    return this.accentColor ?? ThemeConstants.TEXT_PRIMARY
  }

  private buttonBackgroundColor(): ResourceColor {
    if (this.kind === 'primary') {
      return this.accentColor ?? ThemeConstants.BRAND_PRIMARY
    }
    if (this.kind === 'danger') {
      return ThemeConstants.DANGER
    }
    if (this.kind === 'secondary') {
      return $r('sys.color.ohos_id_color_button_normal')
    }
    return Color.Transparent
  }

  build() {
    Button({ type: ButtonType.Circle, stateEffect: true }) {
      if (this.animateLoading) {
        // The owner publishes loading and accent in the same feedback transaction.
        // Keep probe buttons and replaceIcon callers on their existing clocks.
        Stack() {
          if (this.loading) {
            LoadingProgress().width(this.iconSize).height(this.iconSize).color(this.buttonForegroundColor())
              .transition(TransitionEffect.OPACITY)
          } else {
            SymbolGlyph(this.icon).fontSize(this.iconSize).fontWeight(this.iconWeight)
              .fontColor([this.buttonForegroundColor()]).offset(this.iconOffset)
              .transition(TransitionEffect.OPACITY)
          }
        }.width(this.controlSize).height(this.controlSize)
      } else if (this.loading) {
        LoadingProgress().width(this.iconSize).height(this.iconSize).color(this.buttonForegroundColor())
      } else if (this.replaceIcon) {
        // Only the glyph participates in the owner's feedback transaction.
        // Preserve the native button, its hit area and accessibility focus.
        Stack() {
          ForEach([this.icon], (glyph: Resource) => {
            SymbolGlyph(glyph)
              .fontSize(this.iconSize)
              .fontWeight(this.iconWeight)
              .fontColor([this.buttonForegroundColor()])
              .offset(this.iconOffset)
              .transition(TransitionEffect.OPACITY)
          }, (glyph: Resource): string => glyph.id.toString())
        }
      } else {
        SymbolGlyph(this.icon)
          .fontSize(this.iconSize)
          .fontWeight(this.iconWeight)
          .fontColor([this.buttonForegroundColor()])
          .offset(this.iconOffset)
      }
    }
    .width(this.controlSize)
    .height(this.controlSize)
    .backgroundColor(this.buttonBackgroundColor())
    .accessibilityText(this.accessibilityLabel)
    .enabled(this.isEnabled)
    .opacity(this.isEnabled ? 1 : 0.45)
    .onClick(() => {
      this.action()
    })
  }
}
