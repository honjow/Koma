import { AppStrings } from '../i18n/AppStrings'
import { ThemeConstants } from '../theme/ThemeConstants'
import { komaMenuOptions } from '../theme/KomaPopupOptions'

// Both runtime and private source browsing use this grid header. A pageable
// listing's loaded card count is never presented as a total.
@ComponentV2
export struct SourceListingSelector {
  @Require @Param label: string
  @Param count?: number = undefined
  @Param selectable: boolean = true
  @Param opened: boolean = false
  @BuilderParam menu: () => void
  @Event open: () => void = () => {}
  @Event dismiss: () => void = () => {}

  build() {
    Row() {
      if (this.selectable) {
        Button({ type: ButtonType.Normal, stateEffect: true }) {
          Row({ space: ThemeConstants.SPACE_XS }) {
            Text(this.label)
              .fontSize(ThemeConstants.FONT_SIZE_H3)
              .fontWeight(FontWeight.Bold)
              .fontColor(ThemeConstants.TEXT_PRIMARY)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            SymbolGlyph($r('sys.symbol.arrowtriangle_down_fill'))
              .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
              .fontColor([ThemeConstants.TEXT_TERTIARY])
          }
          .alignItems(VerticalAlign.Center)
        }
        .backgroundColor(Color.Transparent)
        .padding(0)
        .borderRadius(0)
        .bindMenu(this.opened, this.menu(), komaMenuOptions({
          placement: Placement.BottomLeft,
          onDisappear: () => {
            this.dismiss()
          },
        }))
        .accessibilityText(this.label)
        .onClick(() => {
          this.open()
        })
      } else {
        Text(this.label)
          .fontSize(ThemeConstants.FONT_SIZE_H3)
          .fontWeight(FontWeight.Bold)
          .fontColor(ThemeConstants.TEXT_PRIMARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      Blank()
      if (this.count !== undefined) {
        Text(AppStrings.get('library_count_books').replace('%s', `${this.count}`))
          .fontSize(ThemeConstants.FONT_SIZE_META)
          .fontColor(ThemeConstants.TEXT_SECONDARY)
      }
    }
    .width('100%')
  }
}
