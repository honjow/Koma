import { ThemeConstants } from '../../theme/ThemeConstants'
import { ListDivider } from './GroupedListSection'

// Settings home introduced the width-gated row pairing: the main window width
// minus the list's symmetric horizontal padding. Browse source entries and the
// source manager lists share this threshold and pair builder so a wide window
// merges rows in the same places. Narrow windows keep the original one-row-per
// item layout; change the threshold only together with the settings home.
export const WIDE_TWO_COLUMN_MIN_WIDTH: number = 560
export const WIDE_PAIR_SIZE: number = 2

export function usesWideTwoColumnLayout(windowWidthVp: number): boolean {
  return windowWidthVp - 2 * ThemeConstants.SPACE_MD >= WIDE_TWO_COLUMN_MIN_WIDTH
}

// Keep both cells under the same layout node when the window crosses the
// width threshold. GridRow can then move the existing cells during rotation.
// A source move between groups can still replace the pair. Suppress opacity
// on that root so an outgoing pair does not paint over its replacement.
@ComponentV2
export struct WidePairRow {
  @Param twoColumns: boolean = true
  @Param topAligned: boolean = false
  @Param singleGap: number = 0
  @Param singleDivider: boolean = false
  @Param dividerLeftMargin: number = ThemeConstants.SPACE_LG
  @Param dividerRightMargin: number = 0
  @Param trailingCellSurface: ResourceColor = Color.Transparent
  @Param firstInFront: boolean = false
  @BuilderParam first: () => void
  @BuilderParam second: () => void

  build() {
    GridRow({ columns: WIDE_PAIR_SIZE, gutter: { x: ThemeConstants.SPACE_SM, y: this.twoColumns ? 0 : this.singleGap } }) {
      GridCol({ span: this.twoColumns ? 1 : WIDE_PAIR_SIZE }) {
        Column() {
          this.first()
          if (!this.twoColumns && this.singleDivider) {
            ListDivider({ leftMargin: this.dividerLeftMargin, rightMargin: this.dividerRightMargin })
          }
        }
        .width('100%')
      }
      .zIndex(this.firstInFront ? 1 : 0)

      GridCol({ span: this.twoColumns ? 1 : WIDE_PAIR_SIZE }) {
        Column() { this.second() }.width('100%')
      }
      // The moving cell passes over the first cell before reaching its other
      // column. Reuse the opaque card color so text cannot draw through it.
      .backgroundColor(this.trailingCellSurface)
    }
    .width('100%')
    .alignItems(this.topAligned ? ItemAlign.Start : ItemAlign.Center)
    .transition(TransitionEffect.IDENTITY)
  }
}

// The divider between two merged rows follows each column and leaves the
// center gutter untouched.
@ComponentV2
export struct WidePairDivider {
  @Param twoColumns: boolean = true
  @Param leftMargin: number = ThemeConstants.SPACE_LG
  @Param rightMargin: number = 0

  build() {
    if (this.twoColumns) {
      Row({ space: ThemeConstants.SPACE_SM }) {
        Column() {
          ListDivider({ leftMargin: this.leftMargin, rightMargin: this.rightMargin })
        }
        .layoutWeight(1)

        Column() {
          ListDivider({ leftMargin: this.leftMargin, rightMargin: this.rightMargin })
        }
        .layoutWeight(1)
      }
      .width('100%')
      .transition(TransitionEffect.IDENTITY)
    } else {
      ListDivider({ leftMargin: this.leftMargin, rightMargin: this.rightMargin })
    }
  }
}
