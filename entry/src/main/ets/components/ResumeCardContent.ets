import { ThemeConstants } from '../theme/ThemeConstants'

@Builder
export function resumeCoverPlaceholder() {
  Stack() {
    SymbolGlyph($r('sys.symbol.book'))
      .fontSize(ThemeConstants.FONT_SIZE_BODY)
      .fontColor([ThemeConstants.TEXT_TERTIARY])
  }
  .width('100%').height('100%')
  .backgroundColor(ThemeConstants.COVER_PLACEHOLDER)
}

interface ResumeLabel {
  text: string
  size: number
  color: ResourceColor
  lines?: number
  weight?: FontWeight
}

// Replace only the text that changed. The cover and its native slot stay mounted.
@Builder
export function resumeLabel($$: ResumeLabel) {
  ForEach([$$.text], (label: string) => {
    Text(label).fontSize($$.size).fontColor($$.color).fontWeight($$.weight ?? FontWeight.Normal)
      .maxLines($$.lines ?? 1).textOverflow({ overflow: TextOverflow.Ellipsis })
      .transition(TransitionEffect.OPACITY)
  }, (label: string): string => label)
}
