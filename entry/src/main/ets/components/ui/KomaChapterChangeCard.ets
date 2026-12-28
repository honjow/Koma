import { AppStrings } from '../../i18n/AppStrings'
import { ThemeConstants } from '../../theme/ThemeConstants'
import { controlFeedback } from './KomaChangingText'
import { KomaActionButton } from './KomaActionButton'
import { ChapterOrderMovedItem, ChapterOrderPreviewMove, ChapterOrderSnapshotEntry } from '../../model/ChapterOrderTidy'

export type KomaChapterChangeTone = 'move' | 'noise' | 'edition' | 'category'

export interface KomaChapterClassificationRow {
  id: string
  title: string
  transitions: string[]
}

export interface KomaChapterChangeView {
  index: number
  tone: KomaChapterChangeTone
  label: string
  title: string
  reason: string
  doubt: string
  targetId: string
  selected: boolean
  move?: ChapterOrderPreviewMove
  classifications: KomaChapterClassificationRow[]
  noChange: boolean
}

function t(key: string): string { return AppStrings.get(key) }

@ComponentV2
export struct KomaChapterChangeCard {
  @Require @Param change: KomaChapterChangeView
  @Param isEnabled: boolean = true
  @Event onSelect: (selected: boolean) => void = () => {}
  @Event onLocate: () => void = () => {}
  @Local private expanded: boolean = false

  private ink(): ResourceColor {
    if (this.change.tone === 'noise') return ThemeConstants.ORGANIZE_WARNING
    if (this.change.tone === 'edition') return ThemeConstants.ORGANIZE_INFO
    if (this.change.tone === 'category') return ThemeConstants.ORGANIZE_CATEGORY
    return ThemeConstants.BRAND_PRIMARY
  }

  private tint(): ResourceColor {
    if (this.change.tone === 'noise') return ThemeConstants.ORGANIZE_WARNING_FILL
    if (this.change.tone === 'edition') return ThemeConstants.ORGANIZE_INFO_FILL
    if (this.change.tone === 'category') return ThemeConstants.ORGANIZE_CATEGORY_FILL
    return ThemeConstants.SOFT_TINT
  }

  @Builder
  private Label(value: string, ink: ResourceColor, fill: ResourceColor) {
    Text(value).fontSize(ThemeConstants.FONT_SIZE_TAG).fontWeight(FontWeight.Medium)
      .fontColor(ink).backgroundColor(fill).borderRadius(ThemeConstants.RADIUS_ROUND)
      .padding({ left: ThemeConstants.SPACE_SM, right: ThemeConstants.SPACE_SM, top: 3, bottom: 3 })
  }

  @Builder
  private Note(value: string, ink: ResourceColor = ThemeConstants.TEXT_SECONDARY) {
    Text(value).fontSize(ThemeConstants.FONT_SIZE_CAPTION).fontColor(ink)
      .lineHeight(ThemeConstants.LINE_HEIGHT_CAPTION + 2).maxLines(2)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
  }

  @Builder
  private ContextRow(entry: ChapterOrderSnapshotEntry, index: number, shift: number = 0) {
    Row({ space: ThemeConstants.SPACE_SM }) {
      Text('#' + String(index + 1)).fontSize(ThemeConstants.FONT_SIZE_TAG).fontFamily('monospace')
        .fontColor(ThemeConstants.TEXT_TERTIARY)
      Text(entry.title).layoutWeight(1).fontSize(ThemeConstants.FONT_SIZE_CAPTION)
        .fontColor(ThemeConstants.TEXT_SECONDARY).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      if (shift !== 0) {
        Text((shift > 0 ? '+' : '') + String(shift)).fontSize(ThemeConstants.FONT_SIZE_TAG)
          .fontColor(ThemeConstants.TEXT_TERTIARY)
      }
    }.width('100%').padding(ThemeConstants.SPACE_SM)
  }

  private shift(move: ChapterOrderPreviewMove, id: string): number {
    const item = move.shifted.find((entry: ChapterOrderMovedItem): boolean => entry.id === id)
    return item === undefined ? 0 : item.newIndex - item.oldIndex
  }

  @Builder
  private MoveRow(item: ChapterOrderMovedItem, focal: boolean) {
    Row({ space: ThemeConstants.SPACE_SM }) {
      Text(item.title).layoutWeight(1).fontSize(ThemeConstants.FONT_SIZE_META)
        .fontWeight(focal ? FontWeight.Medium : FontWeight.Regular)
        .fontColor(focal ? ThemeConstants.TEXT_PRIMARY : ThemeConstants.TEXT_SECONDARY)
        .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      this.Label(String(item.oldIndex + 1) + ' → ' + String(item.newIndex + 1),
        focal ? this.ink() : ThemeConstants.TEXT_SECONDARY, focal ? this.tint() : ThemeConstants.CARD)
    }
    .width('100%').padding(ThemeConstants.SPACE_SM)
    .backgroundColor(focal ? this.tint() : Color.Transparent)
    .borderWidth({ left: focal ? 3 : 0 }).borderColor(this.ink())
  }

  @Builder
  private MovePreview(move: ChapterOrderPreviewMove) {
    Column() {
      if (move.contextPrev !== undefined) {
        this.ContextRow(move.contextPrev, move.newIndex - 1, this.shift(move, move.contextPrev.id))
      }
      ForEach(move.moved, (item: ChapterOrderMovedItem) => { this.MoveRow(item, true) },
        (item: ChapterOrderMovedItem): string => item.id + '/' + item.oldIndex + '/' + item.newIndex)
      if (move.contextNext !== undefined) {
        this.ContextRow(move.contextNext, move.newIndex + move.moved.length, this.shift(move, move.contextNext.id))
      }
      if (move.shifted.length > 0) {
        Button({ type: ButtonType.Normal }) {
          Row({ space: ThemeConstants.SPACE_XS }) {
            Text(AppStrings.format('chapter_order_passive_shift', move.shifted.length))
              .fontSize(ThemeConstants.FONT_SIZE_CAPTION).fontColor(ThemeConstants.TEXT_SECONDARY).layoutWeight(1)
            SymbolGlyph($r('sys.symbol.arrowtriangle_down_fill')).fontSize(9)
              .fontColor([ThemeConstants.TEXT_SECONDARY]).rotate({ angle: this.expanded ? 180 : 0 })
          }.width('100%')
        }
        .id('chapter-order-expand-shifts-' + this.change.index)
        .width('100%').padding(ThemeConstants.SPACE_SM).backgroundColor($r('sys.color.comp_background_tertiary'))
        .borderRadius(0)
        .accessibilityDescription(t(this.expanded ? 'common_collapse' : 'common_expand'))
        .onClick(() => {
          this.getUIContext().animateTo(controlFeedback(), (): void => { this.expanded = !this.expanded })
        })
        if (this.expanded) {
          ForEach(move.shifted, (item: ChapterOrderMovedItem) => { this.MoveRow(item, false) },
            (item: ChapterOrderMovedItem): string => item.id + '/' + item.oldIndex + '/' + item.newIndex)
        }
      }
    }.width('100%').borderRadius(ThemeConstants.RADIUS_THUMB).clip(true).backgroundColor(ThemeConstants.BG_SUB)
  }

  @Builder
  private ClassifyPreview() {
    Column({ space: ThemeConstants.SPACE_XS }) {
      ForEach(this.change.classifications, (row: KomaChapterClassificationRow) => {
        Row({ space: ThemeConstants.SPACE_XS }) {
          Text(row.title).layoutWeight(1).fontSize(ThemeConstants.FONT_SIZE_META).maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).fontColor(ThemeConstants.TEXT_PRIMARY)
          Column({ space: 3 }) {
            ForEach(row.transitions, (transition: string) => { this.Label(transition, this.ink(), this.tint()) })
          }.constraintSize({ maxWidth: '56%' }).alignItems(HorizontalAlign.End)
        }.width('100%').padding(ThemeConstants.SPACE_SM)
      }, (row: KomaChapterClassificationRow): string => row.id)
    }.width('100%').borderRadius(ThemeConstants.RADIUS_THUMB).backgroundColor(ThemeConstants.BG_SUB)
  }

  build() {
    Column({ space: ThemeConstants.SPACE_SM }) {
      Row({ space: ThemeConstants.SPACE_SM }) {
        this.Label(this.change.label, this.ink(), this.tint())
        Text(this.change.title).layoutWeight(1).maxLines(3)
          .fontSize(ThemeConstants.FONT_SIZE_BODY).fontWeight(FontWeight.Medium).fontColor(ThemeConstants.TEXT_PRIMARY)
        Checkbox({ name: 'chapter-order-adopt-' + this.change.index })
          .id('chapter-order-adopt-' + this.change.index)
          .select(this.change.selected).selectedColor(ThemeConstants.BRAND_PRIMARY)
          .width(24).height(24).margin(0).enabled(this.isEnabled)
          .accessibilityText(t('chapter_order_adopt') + ' · ' + this.change.title)
          .onChange((selected: boolean) => { this.onSelect(selected) })
      }.width('100%')
      if (this.change.move !== undefined) this.MovePreview(this.change.move)
      else if (this.change.classifications.length > 0) this.ClassifyPreview()
      if (this.change.noChange) this.Note(t('chapter_order_selected_no_change'))
      if (this.change.reason) this.Note(this.change.reason)
      if (this.change.doubt) {
        Text(AppStrings.format('chapter_order_doubt', this.change.doubt))
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION).lineHeight(ThemeConstants.LINE_HEIGHT_CAPTION + 2)
          .fontColor(ThemeConstants.TEXT_TERTIARY).wordBreak(WordBreak.BREAK_WORD)
      }
      Row() {
        KomaActionButton({ componentId: 'chapter-order-locate-' + this.change.index,
          label: t('chapter_order_locate'), kind: 'ghost', compact: true, contentColor: ThemeConstants.BRAND_PRIMARY,
          action: () => { this.onLocate() } })
      }.width('100%').justifyContent(FlexAlign.End)
    }
    .width('100%').alignItems(HorizontalAlign.Start).padding(ThemeConstants.SPACE_MD)
    .borderRadius(ThemeConstants.RADIUS_CARD).backgroundColor(ThemeConstants.CARD)
  }
}
