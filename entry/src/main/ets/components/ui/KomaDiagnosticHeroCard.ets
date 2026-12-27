import { CachedCoverImage } from '../CachedCoverImage'
import { ListDivider } from './GroupedListSection'
import { ThemeConstants } from '../../theme/ThemeConstants'
import { ComicSourceKind } from '../../model/ComicModels'

export interface KomaDiagnosticCover {
  uri: string
  ownerId: string
  sourceId: string
  sourceImageId: string
  sourceMangaUrl: string
  sourceKind?: ComicSourceKind
  remoteServerId: string
}

export interface KomaDiagnosticMetric {
  id: string
  label: string
  count: number
  ink: ResourceColor
  fill: ResourceColor
}

@ComponentV2
export struct KomaDiagnosticHeroCard {
  @Param title: string = ''
  @Param subtitle: string = ''
  @Param cover?: KomaDiagnosticCover = undefined
  @Param health: string = ''
  @Param healthInk: ResourceColor = ThemeConstants.ORGANIZE_SUCCESS
  @Param healthFill: ResourceColor = ThemeConstants.ORGANIZE_SUCCESS_FILL
  @Param metrics: KomaDiagnosticMetric[] = []
  @Param loading: boolean = false
  @Param model: string = ''
  @Event onMetric: (id: string) => void = () => {}

  @Builder
  private Cover() {
    Stack() {
      SymbolGlyph($r('sys.symbol.book')).fontSize(20).fontColor([ThemeConstants.TEXT_TERTIARY])
      if (this.cover?.uri) {
        CachedCoverImage({ uri: this.cover.uri, coverOwnerId: this.cover.ownerId,
          sourceRuntimeId: this.cover.sourceId, sourceImageId: this.cover.sourceImageId,
          sourceMangaUrl: this.cover.sourceMangaUrl, sourceKind: this.cover.sourceKind,
          remoteServerId: this.cover.remoteServerId, decodeMaxEdge: 192 })
      }
    }
    .width(44).height(60).clip(true).borderRadius(ThemeConstants.RADIUS_THUMB)
    .backgroundColor(ThemeConstants.COVER_PLACEHOLDER)
  }

  build() {
    Column({ space: ThemeConstants.SPACE_MD }) {
      Row({ space: ThemeConstants.SPACE_MD }) {
        if (this.cover !== undefined) this.Cover()
        Column({ space: ThemeConstants.SPACE_XS }) {
          Text(this.title).fontSize(ThemeConstants.FONT_SIZE_TITLE).fontWeight(FontWeight.Medium)
            .fontColor(ThemeConstants.TEXT_PRIMARY).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.subtitle).fontSize(ThemeConstants.FONT_SIZE_CAPTION).fontColor(ThemeConstants.TEXT_SECONDARY)
          Text(this.health).fontSize(ThemeConstants.FONT_SIZE_TAG).fontWeight(FontWeight.Medium)
            .fontColor(this.healthInk).backgroundColor(this.healthFill).borderRadius(ThemeConstants.RADIUS_ROUND)
            .padding({ left: ThemeConstants.SPACE_SM, right: ThemeConstants.SPACE_SM, top: 3, bottom: 3 })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%')
      Row({ space: ThemeConstants.SPACE_XS }) {
        ForEach(this.metrics, (metric: KomaDiagnosticMetric) => {
          Button({ type: ButtonType.Normal, stateEffect: metric.count > 0 }) {
            Column({ space: 3 }) {
              Text(String(metric.count)).fontSize(ThemeConstants.FONT_SIZE_H2).fontWeight(FontWeight.Medium)
                .fontFamily('monospace')
                .fontColor(metric.count > 0 ? metric.ink : ThemeConstants.TEXT_TERTIARY)
              Text(metric.label).fontSize(ThemeConstants.FONT_SIZE_TAG).textAlign(TextAlign.Center)
                .fontColor(metric.count > 0 ? metric.ink : ThemeConstants.TEXT_SECONDARY).maxLines(2)
            }
          }
          .layoutWeight(1).height(62).padding({ left: 2, right: 2 })
          .borderRadius(ThemeConstants.RADIUS_THUMB)
          .backgroundColor(metric.count > 0 ? metric.fill : ThemeConstants.BG_SUB)
          .accessibilityText(metric.label + ' ' + metric.count)
          .id('chapter-order-metric-' + metric.id)
          .onClick(() => { if (metric.count > 0) this.onMetric(metric.id) })
        }, (metric: KomaDiagnosticMetric): string => metric.id + '/' + metric.count)
      }.width('100%')
      if (this.loading || this.model) {
        ListDivider()
        Row({ space: ThemeConstants.SPACE_XS }) {
          if (this.loading) {
            LoadingProgress().width(20).height(20).color(ThemeConstants.BRAND_PRIMARY)
          } else {
            SymbolGlyph($r('sys.symbol.AI')).fontSize(14).fontColor([ThemeConstants.TEXT_SECONDARY])
            Text(this.model).layoutWeight(1).fontSize(ThemeConstants.FONT_SIZE_CAPTION)
              .fontColor(ThemeConstants.TEXT_SECONDARY).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }
        .width('100%').justifyContent(this.loading ? FlexAlign.Center : FlexAlign.Start)
        .id('chapter-order-model-row')
      }
    }
    .width('100%').alignItems(HorizontalAlign.Start).padding(ThemeConstants.SPACE_MD)
    .borderRadius(ThemeConstants.RADIUS_CARD).backgroundColor(ThemeConstants.CARD)
  }
}
