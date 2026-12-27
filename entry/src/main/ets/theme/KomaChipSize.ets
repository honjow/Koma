import { TextModifier, UIContext } from '@kit.ArkUI'
import { ThemeConstants } from './ThemeConstants'

export class KomaChipSize {
  // Compact filters share a visible height and gap. The rail and removable
  // conditions keep their own text styles and hit areas.
  static readonly COMPACT_HEIGHT: number = 26
  static readonly COMPACT_GAP: number = ThemeConstants.SPACE_XS
  static readonly COMPACT_RAIL_HIT_HEIGHT: number = ThemeConstants.ACTION_CHIP_HEIGHT
  static readonly COMPACT_REMOVABLE_START_PADDING: number = 10
  static readonly COMPACT_STRIP_HIT_HEIGHT: number = ThemeConstants.TOUCH_TARGET_SM
  static readonly COMPACT_STRIP_HIT_EXTENSION: number =
    (KomaChipSize.COMPACT_STRIP_HIT_HEIGHT - KomaChipSize.COMPACT_HEIGHT) / 2

  // Work tags define the visible standard with natural text height. Filter
  // choices and chapter categories reserve their touch area in layout and
  // count spacing only between options, including on the last row.
  static readonly TAG_FONT_SIZE: number = ThemeConstants.FONT_SIZE_META
  static readonly TAG_FONT_WEIGHT: FontWeight = FontWeight.Medium
  static readonly TAG_HORIZONTAL_PADDING: number = ThemeConstants.SPACE_MD
  static readonly TAG_VERTICAL_PADDING: number = 7
  static readonly TAG_GAP: number = ThemeConstants.SPACE_SM

  // Chapter toolbars keep their existing icon and text styling.
  static readonly TOOLBAR_HEIGHT: number = ThemeConstants.ACTION_CHIP_HEIGHT
}

export function komaTagStyle(): TextModifier {
  return new TextModifier()
    .fontSize(KomaChipSize.TAG_FONT_SIZE)
    .fontWeight(KomaChipSize.TAG_FONT_WEIGHT)
    .padding({ left: KomaChipSize.TAG_HORIZONTAL_PADDING, right: KomaChipSize.TAG_HORIZONTAL_PADDING,
      top: KomaChipSize.TAG_VERTICAL_PADDING, bottom: KomaChipSize.TAG_VERTICAL_PADDING })
    .borderRadius(ThemeConstants.RADIUS_ROUND)
}

export function komaTagWidth(ui: UIContext, label: string): number {
  const textWidth = ui.getMeasureUtils().measureText({ textContent: label,
    fontSize: `${KomaChipSize.TAG_FONT_SIZE}fp`, fontWeight: KomaChipSize.TAG_FONT_WEIGHT })
  return Math.ceil(ui.px2vp(textWidth)) + 2 * KomaChipSize.TAG_HORIZONTAL_PADDING
}
