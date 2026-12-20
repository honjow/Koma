import { connectMangaDetailTransition, MangaDetailTransitionState } from '../state/MangaDetailTransitionState'
import { LengthMetrics } from '@kit.ArkUI'
import { CachedCoverImage, cachedCoverFailureKey, coverDecodeEdgeForDisplay } from './CachedCoverImage'
import { AppStrings } from '../i18n/AppStrings'
import { connectLanguageState, LanguageState } from '../state/LanguageState'
import { MangaDetail } from '../model/MangaDetailModels'
import { MangaStatusBadge } from './MangaStatusBadge'
import { ComicSourceKind } from '../model/ComicModels'
import { ThemeConstants } from '../theme/ThemeConstants'
import { formatMangaCreatorList } from './MangaCreatorText'

const DETAIL_COVER_WIDTH: number = 104
const DETAIL_EXISTING_COVER_PLACEHOLDER_SYMBOL_SIZE: number = 42
const DETAIL_MISSING_COVER_SYMBOL_SIZE: number = 48
const DETAIL_COVER_SHADOW_RADIUS: number = 10
const DETAIL_COVER_SHADOW_OFFSET_Y: number = 4

const DETAIL_COVER_HEIGHT = 148
const DETAIL_TITLE_PREFERRED_LINES = 2
const DETAIL_TITLE_MIN_FONT_SIZE = 20

function s(name: string): string {
  return AppStrings.get(name)
}

@Builder
export function MangaDetailSectionTitle(title: string) {
  Text(title)
    .width('100%')
    .fontSize(ThemeConstants.FONT_SIZE_H3)
    .fontWeight(FontWeight.Bold)
    .fontColor(ThemeConstants.TEXT_PRIMARY)
}

@ComponentV2
struct MangaDetailHeaderText {
  @Param titleText: string = ''
  @BuilderParam content: () => void
  private measuredTitleHeight: number = 0

  onMeasureSize(_self: GeometryInfo, children: Measurable[], constraint: ConstraintSizeOptions): SizeResult {
    // Title and metadata can detach between ArkUI measure and placement.
    this.measuredTitleHeight = 0
    const titleNode = children[0]
    const metadataNode = children[1]
    if (titleNode === undefined) {
      return { width: Number(constraint.minWidth) || 0, height: Number(constraint.minHeight) || 0 }
    }
    if (metadataNode === undefined) {
      const size = titleNode.measure(constraint)
      this.measuredTitleHeight = size.height
      return size
    }
    const metadata = metadataNode.measure({ maxWidth: constraint.maxWidth, maxHeight: constraint.maxHeight })
    const remaining = DETAIL_COVER_HEIGHT - metadata.height - ThemeConstants.SPACE_SM
    const ui = this.getUIContext()
    const measure = ui.getMeasureUtils()
    const titleHeightAt = (fontSize: number, maxLines?: number): number => {
      const size = measure.measureTextSize({ textContent: this.titleText, constraintWidth: constraint.maxWidth,
        fontSize, fontWeight: FontWeight.Bold, maxLines })
      return ui.px2vp(Number(size.height))
    }
    const fullHeightAtMinimum = titleHeightAt(DETAIL_TITLE_MIN_FONT_SIZE)
    const twoLineHeightAtMinimum = titleHeightAt(DETAIL_TITLE_MIN_FONT_SIZE, DETAIL_TITLE_PREFERRED_LINES)
    // Prefer two lines only when the complete title can fit within the readable
    // font range. Otherwise consider every line the cover's remaining space allows.
    const budget = fullHeightAtMinimum <= twoLineHeightAtMinimum
      ? Math.min(remaining, titleHeightAt(ThemeConstants.FONT_SIZE_H2, DETAIL_TITLE_PREFERRED_LINES))
      : remaining
    // With no room left, the full title at the font-size floor sets the smallest
    // usable height. The page can scroll to reveal the rest of a very long title.
    const title = titleNode.measure({
      maxWidth: constraint.maxWidth,
      maxHeight: Math.max(budget, Math.ceil(fullHeightAtMinimum)),
    })
    this.measuredTitleHeight = title.height
    return { width: Math.max(title.width, metadata.width),
      height: title.height + ThemeConstants.SPACE_SM + metadata.height }
  }

  onPlaceChildren(_self: GeometryInfo, children: Layoutable[], _constraint: ConstraintSizeOptions): void {
    if (children[0] === undefined) return
    children[0].layout({ x: 0, y: 0 })
    children[1]?.layout({ x: 0, y: this.measuredTitleHeight + ThemeConstants.SPACE_SM })
  }

  build() {
    this.content()
  }
}

@ComponentV2
export struct MangaDetailHeader {
  @Param transitionCoverId: string = ''
  @Local private detailTransition: MangaDetailTransitionState = connectMangaDetailTransition()
  @Param manga: MangaDetail = {
    id: '',
    title: '',
    chapterCount: 0,
    isInLibrary: false,
  }
  @Param showChapterCount: boolean = true
  @Param reserveChapterCountSpace: boolean = false
  @Param sourceKind: ComicSourceKind | undefined = undefined
  @Param remoteServerId: string = ''
  @Param sourceUnavailable: boolean = false
  @Param hasRemoteSource: boolean = false
  @Event onSourceClick: () => void = () => {}
  @Event onTitleClick?: () => void
  @Event onCreatorClick: (name: string) => void = (_name: string) => {}
  @Local private languageState: LanguageState = connectLanguageState()
  @Local private failedCoverUrl: string = ''

  private hasCover(): boolean {
    const coverUrl = this.manga.coverUrl ?? ''
    return coverUrl.length > 0 && this.failedCoverUrl !== this.coverFailureKey()
  }

  private coverFailureKey(): string {
    return cachedCoverFailureKey(
      this.manga.coverUrl,
      this.manga.sourceId ?? '',
      this.manga.sourceImageId ?? this.manga.id,
      this.sourceKind,
      this.remoteServerId,
      this.manga.url,
    )
  }

  private displayTitle(): string {
    return this.manga.title.length > 0 ? this.manga.title : s('manga_detail_title_fallback')
  }

  private authorName(): string {
    return this.manga.author?.trim() ?? ''
  }

  private distinctArtistName(): string {
    const artist = this.manga.artist?.trim() ?? ''
    return artist === this.authorName() ? '' : artist
  }

  @Builder
  private Cover() {
    Stack({ alignContent: Alignment.Center }) {
      SymbolGlyph($r('sys.symbol.book'))
        .fontSize(this.hasCover() ? DETAIL_EXISTING_COVER_PLACEHOLDER_SYMBOL_SIZE : DETAIL_MISSING_COVER_SYMBOL_SIZE)
        .fontColor([this.hasCover() ? ThemeConstants.TEXT_TERTIARY : ThemeConstants.TEXT_ON_BRAND])
      if ((this.manga.coverUrl ?? '').length > 0) {
        CachedCoverImage({
          uri: this.manga.coverUrl ?? '',
          decodeMaxEdge: coverDecodeEdgeForDisplay(this.getUIContext(), DETAIL_COVER_HEIGHT),
          objectFit: ImageFit.Cover,
          sourceRuntimeId: this.manga.sourceId ?? '',
          sourceImageId: this.manga.sourceImageId ?? this.manga.id,
          sourceKind: this.sourceKind,
          remoteServerId: this.remoteServerId,
          sourceMangaUrl: this.manga.url ?? '',
          onError: () => {
            this.failedCoverUrl = this.coverFailureKey()
          },
          onReady: () => { this.failedCoverUrl = '' },
        })
      }
    }
    .id(this.transitionCoverId)
    .width(DETAIL_COVER_WIDTH)
    .height(DETAIL_COVER_HEIGHT)
    .backgroundColor(this.hasCover() ? ThemeConstants.COVER_PLACEHOLDER : ThemeConstants.BRAND_PRIMARY)
    .borderRadius(ThemeConstants.RADIUS_THUMB)
    .clip(true)
    .shadow({ radius: DETAIL_COVER_SHADOW_RADIUS, color: ThemeConstants.SHADOW_CARD, offsetY: DETAIL_COVER_SHADOW_OFFSET_Y })
    // CURRENT_STATUS #359: the flight owns the only visible cover. Keep this
    // node mounted for its landing geometry and cached image, but hide its
    // entire paint (including placeholder, fallback glyph and shadow) so the
    // detail background shows through until the flying cover lands.
    .opacity(this.transitionCoverId.length > 0 &&
      this.detailTransition.targetCoverComponentId === this.transitionCoverId && this.detailTransition.coverMaskVisible() ? 0 : 1)
  }

  @Builder
  private Title() {
    Text(this.displayTitle())
      .minFontSize(DETAIL_TITLE_MIN_FONT_SIZE)
      .maxFontSize(ThemeConstants.FONT_SIZE_H2)
      .fontWeight(FontWeight.Bold)
      .fontColor(ThemeConstants.TEXT_PRIMARY)
      .heightAdaptivePolicy(TextHeightAdaptivePolicy.LAYOUT_CONSTRAINT_FIRST)
      .copyOption(this.manga.title.length > 0 ? CopyOptions.LocalDevice : CopyOptions.None)
      .onClick(() => { this.onTitleClick?.() })
  }

  @Builder
  private Metadata() {
    Column({ space: ThemeConstants.SPACE_SM }) {
      Text() {
        // Keep one text flow so the existing wrapping and ellipsis apply
        // across both fields, while each span submits only its own metadata.
        if (this.authorName().length > 0) {
          Span(formatMangaCreatorList(this.authorName()))
            .onClick(() => { this.onCreatorClick(this.authorName()) })
        }
        if (this.distinctArtistName().length > 0) {
          if (this.authorName().length > 0) {
            Span(' / ')
          }
          Span(formatMangaCreatorList(this.distinctArtistName()))
            .onClick(() => { this.onCreatorClick(this.distinctArtistName()) })
        } else if (this.authorName().length === 0) {
          Span(s('manga_detail_creator_unknown'))
        }
      }
        .fontSize(ThemeConstants.FONT_SIZE_BODY)
        .lineHeight(ThemeConstants.LINE_HEIGHT_BODY)
        .fontColor(ThemeConstants.TEXT_SECONDARY)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      Flex({ wrap: FlexWrap.Wrap, space: {
        main: LengthMetrics.vp(ThemeConstants.SPACE_SM),
        cross: LengthMetrics.vp(ThemeConstants.SPACE_SM),
      } }) {
        MangaStatusBadge({ status: this.manga.status ?? 'unknown' })

        if (this.manga.sourceName !== undefined && this.manga.sourceName.length > 0) {
          Row({ space: ThemeConstants.SPACE_XS }) {
            Text(this.manga.sourceName)
              .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeConstants.BRAND_PRIMARY)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            if (this.sourceUnavailable) {
              SymbolGlyph($r('sys.symbol.exclamationmark_triangle_fill'))
                .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
                .fontColor([ThemeConstants.DANGER])
            }
          }
            .constraintSize({ maxWidth: '100%' })
            .padding({ left: ThemeConstants.SPACE_MD, right: ThemeConstants.SPACE_MD, top: ThemeConstants.SPACE_XS, bottom: ThemeConstants.SPACE_XS })
            .borderRadius(ThemeConstants.RADIUS_ROUND)
            .backgroundColor(ThemeConstants.SOFT_TINT)
            .onClick((): void => { if (this.manga.sourceId || this.hasRemoteSource) this.onSourceClick() })
        }
      }
      .width('100%')

      if (this.showChapterCount || this.reserveChapterCountSpace) {
        Text(s('manga_detail_chapter_count').replace('%s', `${this.manga.chapterCount}`))
          .fontSize(ThemeConstants.FONT_SIZE_META)
          .fontColor(ThemeConstants.TEXT_SECONDARY)
          // Match the localized line's layout while the chapter count is pending.
          .visibility(this.showChapterCount ? Visibility.Visible : Visibility.Hidden)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private Info() {
    this.Title()
    this.Metadata()
  }

  build() {
    Row({ space: ThemeConstants.SPACE_MD }) {
      this.Cover()
      MangaDetailHeaderText({ titleText: this.displayTitle(), content: () => { this.Info() } })
        .layoutWeight(1)
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
  }
}
