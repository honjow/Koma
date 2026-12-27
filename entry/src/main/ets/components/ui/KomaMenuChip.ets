import { ThemeConstants } from '../../theme/ThemeConstants'

@ComponentV2
export struct KomaMenuChip {
  @Param label: string = ''
  @Param active: boolean = false
  @Param maxWidth: number = 220
  @Param placeholder: boolean = false
  @Param showIndicator: boolean = true
  @Param leadingIcon: Resource | undefined = undefined
  @Param leadingIconSize: number = ThemeConstants.FONT_SIZE_META
  @Param leadingIconWeight: FontWeight = FontWeight.Normal
  @Param tintedWhenActive: boolean = false
  @Param controlHeight: number = ThemeConstants.ACTION_CHIP_HEIGHT
  @Param contentColor: ResourceColor | undefined = undefined
  @Param fillColor: ResourceColor | undefined = undefined

  build() {
    Row({ space: ThemeConstants.SPACE_XS }) {
      if (this.leadingIcon !== undefined) {
        SymbolGlyph(this.leadingIcon)
          .fontSize(this.leadingIconSize)
          .fontWeight(this.leadingIconWeight)
          .fontColor([this.placeholder ? Color.Transparent :
            (this.active ? ThemeConstants.BRAND_PRIMARY : ThemeConstants.TEXT_PRIMARY)])
          .accessibilityLevel('no')
      }
      Text(this.label)
        .fontSize(ThemeConstants.FONT_SIZE_META)
        .lineHeight(18)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.placeholder ? Color.Transparent :
          (this.contentColor ?? (this.active ? ThemeConstants.BRAND_PRIMARY : ThemeConstants.TEXT_PRIMARY)))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.showIndicator) {
        SymbolGlyph($r('sys.symbol.arrowtriangle_down_fill'))
          .fontSize(9)
          .fontColor([this.placeholder ? Color.Transparent :
            (this.active ? ThemeConstants.BRAND_PRIMARY : ThemeConstants.TEXT_TERTIARY)])
      }
    }
    .height(this.controlHeight)
    .constraintSize({ maxWidth: this.maxWidth })
    .padding({ left: ThemeConstants.SPACE_SM, right: ThemeConstants.SPACE_SM })
    // List-header menus share the capsule outline; height and menu behavior belong to the existing control and callers.
    .borderRadius(ThemeConstants.RADIUS_ROUND)
    .backgroundColor(this.placeholder ? ThemeConstants.DIVIDER :
      (this.fillColor ?? (this.active && this.tintedWhenActive ?
        ThemeConstants.SOFT_TINT : $r('sys.color.comp_background_tertiary'))))
    .alignItems(VerticalAlign.Center)
    .justifyContent(FlexAlign.Center)
  }
}
