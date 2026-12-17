import { ThemeConstants } from '../theme/ThemeConstants'

// The provider owns counts and status filters. Their position and surface are common to both queues.
@ComponentV2
export struct DownloadQueueHeader {
  @Param @Require summary: string[]
  @Param icon: Resource = $r('sys.symbol.arrow_down_to_line')
  @BuilderParam @Require controls: () => void

  build() {
    Column({ space: ThemeConstants.SPACE_MD }) {
      Row({ space: ThemeConstants.SPACE_MD }) {
        Stack({ alignContent: Alignment.Center }) {
          SymbolGlyph(this.icon)
            .fontSize(ThemeConstants.FONT_SIZE_H2)
            .fontColor([ThemeConstants.BRAND_PRIMARY])
        }
        .width(48)
        .height(48)
        .borderRadius(ThemeConstants.RADIUS_ROUND)
        .backgroundColor(ThemeConstants.SOFT_TINT)

        Column({ space: ThemeConstants.SPACE_XS }) {
          Text(this.summary[0])
            .fontSize(ThemeConstants.FONT_SIZE_TITLE)
            .fontWeight(FontWeight.Medium)
            .fontColor(ThemeConstants.TEXT_PRIMARY)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.summary[1])
            .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
            .fontColor(ThemeConstants.TEXT_SECONDARY)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

      }
      .width('100%')
      .padding(ThemeConstants.SPACE_LG)
      .borderRadius(ThemeConstants.RADIUS_CARD)
      .backgroundColor(ThemeConstants.CARD)

      this.controls()
    }
    .width('100%')
  }
}

// Individual downloads are identified by the owning queue. Keep selection,
// menu anchoring and navigation in the parent so a recycled row always uses
// the current chapter and never dispatches to another downloader.
@ComponentV2
export struct DownloadChapterRow {
  @Param @Require title: string
  @Param @Require subtitle: string
  @Param @Require icon: Resource
  @Param @Require color: ResourceColor
  @Param detailLines: number = 1
  @Param progress: number = -1
  @Event open: () => void = () => {}
  @BuilderParam @Require controls: () => void

  build() {
    Row({ space: ThemeConstants.SPACE_SM }) {
      Row({ space: ThemeConstants.SPACE_MD }) {
        SymbolGlyph(this.icon)
          .fontSize(ThemeConstants.FONT_SIZE_H3)
          .fontColor([this.color])
        Column({ space: ThemeConstants.SPACE_XS }) {
          Text(this.title)
            .fontSize(ThemeConstants.FONT_SIZE_BODY)
            .fontWeight(FontWeight.Medium)
            .fontColor(ThemeConstants.TEXT_PRIMARY)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.subtitle)
            .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
            .fontColor(this.color)
            .maxLines(this.detailLines)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.progress >= 0) {
            Progress({ value: this.progress, total: 100, type: ProgressType.Linear })
              .width('100%')
              .height(3)
              .color(this.color)
              .backgroundColor(ThemeConstants.SOFT_TINT)
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .layoutWeight(1)
      .alignItems(VerticalAlign.Center)
      .onClick((): void => { this.open() })

      this.controls()
    }
    .width('100%')
    .padding({
      left: ThemeConstants.SPACE_LG,
      right: ThemeConstants.SPACE_LG,
      top: ThemeConstants.SPACE_MD,
      bottom: ThemeConstants.SPACE_MD,
    })
    .alignItems(VerticalAlign.Center)
  }
}
