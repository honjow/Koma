import {
  BADGE_INSET, badgeBackdropWidth, libraryCategoryBadge, libraryUnreadBadgeBackdrop, libraryUnreadBadgeOptions,
} from './LibraryUnreadBadge'
import { CachedCoverImage, cachedCoverFailureKey } from './CachedCoverImage'
import { ThemeConstants } from '../theme/ThemeConstants'
import { cardLayoutPart, LibraryGridMotion } from '../state/LibraryGridMotion'
import { ComicCoverInfo } from '../model/ComicModels'
export { ComicCoverInfo } from '../model/ComicModels'

export const COMIC_COVER_ASPECT_RATIO: number = 0.68
const LIBRARY_GRID_FALLBACK_SYMBOL_SIZE: number = 42

export const COVER_TITLE_FONT_SIZE: number = 12
const COVER_TITLE_LINE_HEIGHT: number = 16
export const COVER_SUBTITLE_FONT_SIZE: number = 11
const COVER_TITLE_FADE_HEIGHT: number = 16
// Match the transparent-to-60% black scrim of NextE's compact waterfall.
const COVER_TITLE_SCRIM: ResourceColor = '#99000000'
const COMPACT_COVER_TITLE_SHADOW_RADIUS: number = 2
const COMPACT_COVER_TITLE_SHADOW_OFFSET: number = 1
const COMPACT_COVER_TITLE_SHADOW_COLOR: ResourceColor = '#99000000'
const GRID_COVER_TITLE_LINE_HEIGHT: number = 18

@Extend(Column)
function captionShade(radius: number) {
  .borderRadius({ bottomLeft: radius, bottomRight: radius })
  .linearGradient({
    direction: GradientDirection.Bottom,
    colors: [[Color.Transparent, 0], [COVER_TITLE_SCRIM, 1]],
  })
}

interface LeavingCaption {
  height: number
  visible: boolean
}

// White text still needs the old contrast while the new text color takes
// over. Reuse the previous caption's measured fraction of the same image.
@Builder
export function leavingCaptionShade($$: LeavingCaption) {
  if ($$.height > 0) {
    Column() {
      // The outgoing shade is already clipped by the animated image surface.
      Column().width('100%').height($$.height + '%').captionShade(0)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.End)
    .opacity($$.visible ? 1 : 0)
    .hitTestBehavior(HitTestMode.None)
  }
}

@ComponentV2
export struct ComicCoverCard {
  @Param transitionCardId: string = ''
  @Param layoutCoverId: string = ''
  @Param layoutMotion?: LibraryGridMotion = undefined
  @Param hideCoverForTransition: boolean = false
  @Param comic: ComicCoverInfo = {
    id: '',
    title: '',
    subtitle: '',
    coverColor: ThemeConstants.SOURCE_LOCAL_COLOR,
    accentColor: ThemeConstants.SOURCE_OPDS_COLOR
  }
  @Param title: string = ''
  @Param subtitle: string | undefined = undefined
  @Param titleOnCover: boolean = false
  @Param coverColor: string = ''
  @Param accentColor: string = ''
  @Param categoryLabels: string[] = []
  @Param showCategoryLabels: boolean = true
  @Param hasTopRightControl: boolean = false
  @Param selected: boolean = false
  @Param unreadBadgeCount: number | undefined = undefined
  @Param reuseAcrossWorks: boolean = false
  @Param cacheUnreadBackdrop: boolean = false
  @Param coverDecodeMaxEdge: number = 320
  @Local private categoryMarqueeStarted: boolean = false
  private categoryMarqueeStartTimer: number = -1

  aboutToDisappear(): void {
    this.cancelCategoryMarqueeStart()
  }

  private cancelCategoryMarqueeStart(): void {
    if (this.categoryMarqueeStartTimer !== -1) {
      clearTimeout(this.categoryMarqueeStartTimer)
      this.categoryMarqueeStartTimer = -1
    }
    this.categoryMarqueeStarted = false
  }

  private scheduleCategoryMarqueeStart(): void {
    this.cancelCategoryMarqueeStart()
    this.categoryMarqueeStartTimer = setTimeout((): void => {
      this.categoryMarqueeStartTimer = -1
      this.categoryMarqueeStarted = true
    }, 1000)
  }

  private displayTitle(): string {
    return this.title.length > 0 ? this.title : this.comic.title
  }

  private partId(part: string): string {
    return this.layoutCoverId ? this.layoutCoverId + ':' + part : ''
  }

  private useCoverText(): boolean {
    return this.layoutMotion?.captionOnCover(this.layoutCoverId, this.titleOnCover) ?? this.titleOnCover
  }

  private displaySubtitle(): string {
    return this.subtitle ?? this.comic.subtitle
  }

  private displayCoverColor(): string {
    return this.coverColor.length > 0 ? this.coverColor : this.comic.coverColor
  }

  private displayAccentColor(): string {
    return this.accentColor.length > 0 ? this.accentColor : this.comic.accentColor
  }

  private displayCategoryLabels(): string[] {
    return this.categoryLabels.length > 0 ? this.categoryLabels : (this.comic.categoryLabels ?? [])
  }

  private categoryBadgeLeftInset(): number {
    const unread = this.unreadBadgeCount ?? this.comic.unreadChapterCount ?? 0
    if (this.hasTopRightControl || unread <= 0) return BADGE_INSET
    // Leave room for the native badge's actual digit width on the same row.
    return 2 * BADGE_INSET + badgeBackdropWidth(unread, this.getUIContext())
  }

  private displayCoverUri(): string {
    return this.comic.coverUri ?? ''
  }

  private displaySourceRuntimeId(): string {
    return this.comic.sourceRuntimeId ?? ''
  }

  private displaySourceImageId(): string {
    return this.comic.sourceImageId ?? this.comic.id
  }

  private shouldDisplayCoverImage(): boolean {
    const coverUri = this.displayCoverUri()
    return coverUri.length > 0
  }

  private coverFailureKey(): string {
    if (!this.shouldDisplayCoverImage()) return ''
    return cachedCoverFailureKey(
      this.displayCoverUri(),
      this.displaySourceRuntimeId(),
      this.displaySourceImageId(),
      this.comic.sourceKind,
      this.comic.remoteServerId,
      this.comic.sourceMangaUrl,
    )
  }

  @Builder
  private CoverImage() {
    CachedCoverImage({
      uri: this.displayCoverUri(),
      coverOwnerId: this.reuseAcrossWorks ? this.comic.id : '',
      objectFit: ImageFit.Cover,
      decodeMaxEdge: this.coverDecodeMaxEdge,
      extractMainColor: true,
      mainColorVisible: (this.unreadBadgeCount ?? this.comic.unreadChapterCount ?? 0) > 0,
      unreadBackdropCount: this.cacheUnreadBackdrop && !this.selected
        ? (this.unreadBadgeCount ?? this.comic.unreadChapterCount ?? 0) : undefined,
      sourceRuntimeId: this.displaySourceRuntimeId(),
      sourceImageId: this.displaySourceImageId(),
      sourceKind: this.comic.sourceKind,
      remoteServerId: this.comic.remoteServerId ?? '',
      sourceMangaUrl: this.comic.sourceMangaUrl ?? '',
    })
      .id(this.transitionCardId.length > 0 ? `${this.transitionCardId}-cover` : '')
  }

  @Builder
  private CoverCaption() {
    Column() {
      // The content measures its own scrim. Both have the same final bounds,
      // but a changing wrap or cover size must never stretch the letters.
      Stack({ alignContent: Alignment.BottomStart }) {
        Column()
          .width('100%')
          .height(LayoutPolicy.matchParent)
          .id(this.partId('scrim'))
          .attributeModifier(cardLayoutPart(this.layoutMotion, this.layoutCoverId, 'scrim'))
          .captionShade(ThemeConstants.RADIUS_COVER * (this.layoutMotion?.radiusScale(this.layoutCoverId, 'scrim') ?? 1))
        Column({ space: ThemeConstants.SPACE_XS }) {
          Text(this.displayTitle())
            .id(this.partId('title'))
            .attributeModifier(cardLayoutPart(this.layoutMotion, this.layoutCoverId, 'title'))
            .width('100%')
            .fontSize(COVER_TITLE_FONT_SIZE)
            .lineHeight(COVER_TITLE_LINE_HEIGHT)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.useCoverText() ? Color.White : ThemeConstants.TEXT_PRIMARY)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .textShadow({ radius: COMPACT_COVER_TITLE_SHADOW_RADIUS, offsetY: COMPACT_COVER_TITLE_SHADOW_OFFSET,
              color: COMPACT_COVER_TITLE_SHADOW_COLOR })
          if (this.displaySubtitle().length > 0) {
            Text(this.displaySubtitle())
              .id(this.partId('chapters'))
              .attributeModifier(cardLayoutPart(this.layoutMotion, this.layoutCoverId, 'chapters'))
              .width('100%')
              .fontSize(COVER_SUBTITLE_FONT_SIZE)
              .fontColor(this.useCoverText() ? '#D9FFFFFF' : ThemeConstants.TEXT_SECONDARY)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }
        .width('100%')
        .padding({ top: COVER_TITLE_FADE_HEIGHT, left: ThemeConstants.SPACE_SM,
          right: ThemeConstants.SPACE_SM, bottom: ThemeConstants.SPACE_SM })
      }.width('100%').height(LayoutPolicy.wrapContent)
    }
    .width('100%')
    .aspectRatio(COMIC_COVER_ASPECT_RATIO)
    .justifyContent(FlexAlign.End)
    .hitTestBehavior(HitTestMode.None)
  }

  @Builder
  private CoverCategoryBadge() {
    Row() {
      libraryCategoryBadge({ label: this.displayCategoryLabels().join(' · '),
        layoutId: this.partId('categories'), onCover: this.useCoverText(),
        pose: cardLayoutPart(this.layoutMotion, this.layoutCoverId, 'categories'),
        context: this.getUIContext(), marqueeStarted: this.categoryMarqueeStarted })
    }
    .width('100%')
    .justifyContent(FlexAlign.End)
    .padding({ left: this.categoryBadgeLeftInset(), right: BADGE_INSET })
    // Leave the full corner control's touch target clear when a badge is visible.
    .position({ left: 0, top: this.hasTopRightControl ?
      ThemeConstants.TOUCH_TARGET_SM + BADGE_INSET : BADGE_INSET })
    .onAppear(() => this.scheduleCategoryMarqueeStart())
    .hitTestBehavior(HitTestMode.None)
  }

  @Builder
  private CoverSurface() {
    Stack({ alignContent: Alignment.Center }) {
      SymbolGlyph($r('sys.symbol.book'))
        .fontSize(LIBRARY_GRID_FALLBACK_SYMBOL_SIZE)
        .fontColor([ThemeConstants.TEXT_TERTIARY])

      if (this.shouldDisplayCoverImage()) {
        this.CoverImage()
      }

      if (this.selected) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor(ThemeConstants.SELECTED_OVERLAY)
      }
      if (!this.titleOnCover && this.layoutMotion) {
        leavingCaptionShade({ height: this.layoutMotion.leavingShadeHeight(this.layoutCoverId),
          visible: this.useCoverText() })
      }
    }
    .width('100%')
    .aspectRatio(COMIC_COVER_ASPECT_RATIO)
    .id(this.partId('cover'))
    .attributeModifier(cardLayoutPart(this.layoutMotion, this.layoutCoverId, 'image'))
    // Keep the placeholder in the same surface as the image fade.
    .backgroundColor(ThemeConstants.COVER_PLACEHOLDER)
    .borderRadius(ThemeConstants.RADIUS_COVER * (this.layoutMotion?.radiusScale(this.layoutCoverId) ?? 1))
    .clip(true)
    .shadow({ radius: ThemeConstants.GRID_COVER_SHADOW_RADIUS, color: ThemeConstants.SHADOW_CARD,
      offsetY: ThemeConstants.GRID_COVER_SHADOW_OFFSET_Y })
  }

  build() {
    Column({ space: ThemeConstants.SPACE_SM }) {
      Badge(libraryUnreadBadgeOptions(this.getUIContext(), this.unreadBadgeCount ?? this.comic.unreadChapterCount,
        this.displayAccentColor(), this.cacheUnreadBackdrop ? this.coverFailureKey() : undefined)) {
        Stack({ alignContent: Alignment.TopStart }) {
          this.CoverSurface()
          // Move these with the badge, outside the scaled image. Composing a
          // scale and its animated inverse only cancels at the two endpoints.
          if (this.titleOnCover) {
            this.CoverCaption()
            if (this.showCategoryLabels && this.displayCategoryLabels().length > 0) this.CoverCategoryBadge()
          }
          if (!this.cacheUnreadBackdrop || this.selected || !this.shouldDisplayCoverImage()) {
            libraryUnreadBadgeBackdrop({ count: this.unreadBadgeCount ?? this.comic.unreadChapterCount,
              context: this.getUIContext(), coverKey: this.coverFailureKey(),
              fallback: this.cacheUnreadBackdrop ? undefined : this.displayAccentColor() })
          }
        }.width('100%')
      }
      .width('100%')
      // In the regular grid, the caption belongs to the stationary shelf surface.
      .id(this.titleOnCover ? '' : this.transitionCardId)
      .attributeModifier(cardLayoutPart(this.layoutMotion, this.layoutCoverId, 'cover'))
      .opacity(this.hideCoverForTransition ? 0 : 1)

      if (!this.titleOnCover) {
        Text(this.displayTitle())
          .id(this.partId('title'))
          .attributeModifier(cardLayoutPart(this.layoutMotion, this.layoutCoverId, 'title'))
          .width('100%')
          .fontSize(ThemeConstants.FONT_SIZE_BODY)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.useCoverText() ? Color.White : ThemeConstants.TEXT_PRIMARY)
          .maxLines(2)
          .lineHeight(GRID_COVER_TITLE_LINE_HEIGHT)
          .textOverflow({ overflow: TextOverflow.Ellipsis })

        if (this.displaySubtitle().length > 0) {
          Text(this.displaySubtitle())
            .id(this.partId('chapters'))
            .attributeModifier(cardLayoutPart(this.layoutMotion, this.layoutCoverId, 'chapters'))
            .width('100%')
            .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
            .fontColor(this.useCoverText() ? '#D9FFFFFF' : ThemeConstants.TEXT_SECONDARY)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }

      if (!this.titleOnCover && this.showCategoryLabels && this.displayCategoryLabels().length > 0) {
        Row({ space: 6 }) {
          ForEach(this.displayCategoryLabels(), (categoryLabel: string) => {
            Text(categoryLabel)
              .height(20)
              .padding({ left: 8, right: 8 })
              .borderRadius(ThemeConstants.RADIUS_CHIP)
              .fontSize(ThemeConstants.FONT_SIZE_TAG)
              .fontColor(this.useCoverText() ? ThemeConstants.TEXT_ON_BRAND : ThemeConstants.BRAND_PRIMARY)
              .backgroundColor(this.useCoverText() ? ThemeConstants.BRAND_PRIMARY : ThemeConstants.SOFT_TINT)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.MARQUEE })
              .marqueeOptions({ start: this.categoryMarqueeStarted, step: 0.5, loop: -1, delay: 1000, fromStart: true, fadeout: false })
              .onAppear(() => this.scheduleCategoryMarqueeStart())
          }, (categoryLabel: string) => categoryLabel)
        }
        .width('100%')
        .id(this.partId('categories'))
        .attributeModifier(cardLayoutPart(this.layoutMotion, this.layoutCoverId, 'categories'))
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}
