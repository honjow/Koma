import { resumeCoverPlaceholder, resumeLabel } from './ResumeCardContent'
import { ComicId } from '../model/ComicModels'
import { ContinueReadingCardViewModel } from '../model/MockLibraryData'
import { AppStrings } from '../i18n/AppStrings'
import { ThemeConstants } from '../theme/ThemeConstants'
import { CachedCoverImage, coverDecodeEdgeForDisplay } from './CachedCoverImage'
import { KomaIconButton } from './ui/KomaIconButton'

const COVER_SIZE = 44
const RING_STROKE = 2
const RING_GAP = 1
const RING_SIZE = COVER_SIZE + (RING_GAP + RING_STROKE) * 2
// The native floating bar is 56 vp tall. Match each outer inset to the
// vertical gap of the circular control at that end.
const FLOATING_BAR_HEIGHT = 56
const EXPANDED_COVER_LEFT_INSET = (FLOATING_BAR_HEIGHT - COVER_SIZE) / 2
const EXPANDED_PLAY_RIGHT_INSET = (FLOATING_BAR_HEIGHT - ThemeConstants.TOUCH_TARGET_SM) / 2

export const MINI_BAR_ID = 'library-resume-minibar'
export const MINI_BAR_COVER_ID = 'library-resume-minibar-cover'
export const MINI_BAR_ARTWORK_ID = 'library-resume-minibar-artwork'

export type ResumeMiniBarDestination = 'detail' | 'reader'

export interface ResumeMiniBarContentParams {
  info?: ContinueReadingCardViewModel
  expanded: boolean
  direct: boolean
  onOpen: (comicId: ComicId, destination: ResumeMiniBarDestination) => void
}

@Builder
export function buildResumeMiniBarContent(params: ResumeMiniBarContentParams) {
  if (params.info !== undefined) {
    // The reader's material covers the live slot while expanding. Leave
    // the native content mounted and visible for the final handoff.
    LibraryResumeMiniBar({ info: params.info, expanded: params.expanded, direct: params.direct, onOpen: params.onOpen })
  }
}

@ComponentV2
export struct LibraryResumeMiniBar {
  @Param @Require info: ContinueReadingCardViewModel
  @Param expanded: boolean = false
  @Param direct: boolean = false
  @Event onOpen: (comicId: ComicId, destination: ResumeMiniBarDestination) => void =
    (_comicId: ComicId, _destination: ResumeMiniBarDestination) => {}

  @Builder
  private CoverArtwork() {
    Stack({ alignContent: Alignment.Center }) {
      resumeCoverPlaceholder()
      if (this.info.coverUri !== undefined && this.info.coverUri.length > 0) {
        ForEach([this.info], (card: ContinueReadingCardViewModel) => {
          CachedCoverImage({
            uri: card.coverUri ?? '',
            coverOwnerId: card.comicId,
            objectFit: ImageFit.Cover,
            sourceRuntimeId: card.sourceRuntimeId ?? '',
            sourceImageId: card.sourceImageId ?? card.comicId,
            sourceKind: card.sourceKind,
            remoteServerId: card.remoteServerId ?? '',
            sourceMangaUrl: card.sourceMangaUrl ?? '',
            decodeMaxEdge: coverDecodeEdgeForDisplay(this.getUIContext(), COVER_SIZE, 160),
          })
            .transition(TransitionEffect.OPACITY)
        }, (card: ContinueReadingCardViewModel): string => card.comicId + ':' + (card.coverUri ?? ''))
      }
    }
    .width(COVER_SIZE)
    .height(COVER_SIZE)
    // Capture the unmasked square. The reader window owns the only moving
    // outline. Capturing the circle bakes transparent corners into the image.
    .id(MINI_BAR_ARTWORK_ID)
  }

  @Builder
  private Cover() {
    Stack() {
      Stack() {
        this.CoverArtwork()
        // Keep the same image mounted through collapse, expand and tab changes.
        if (this.expanded) {
          Button({ type: ButtonType.Circle }) {}
            .width(COVER_SIZE)
            .height(COVER_SIZE)
            .backgroundColor(Color.Transparent)
            .accessibilityText(`${AppStrings.get('downloads_action_open_manga')} ${this.info.title}`)
            .onClick((): void => { this.onOpen(this.info.comicId, 'detail') })
        }
      }
      .borderRadius(COVER_SIZE / 2)
      .clip(true)
      // Use the existing margin inside the native 56 vp slot. The ring
      // belongs to the control, outside the cover captured for navigation.
      Progress({ value: this.info.progress, total: 100, type: ProgressType.Ring })
        .width(RING_SIZE).height(RING_SIZE)
        .style({ strokeWidth: RING_STROKE })
        .color(ThemeConstants.BRAND_PRIMARY)
        .backgroundColor(ThemeConstants.SOFT_TINT)
        .hitTestBehavior(HitTestMode.None)
        .accessibilityLevel('no')
    }
    .width(COVER_SIZE)
    .height(COVER_SIZE)
    .id(MINI_BAR_COVER_ID)
    .accessibilityText(this.expanded || this.direct ? '' : this.info.title)
    // In expand mode the native HdsTabs slot handles collapsed taps.
    .hitTestBehavior(this.expanded ? HitTestMode.Default : HitTestMode.None)
  }

  build() {
    Row({ space: ThemeConstants.SPACE_XS }) {
      this.Cover()
      if (this.expanded) {
        Column({ space: 2 }) {
          resumeLabel({ text: this.info.title, size: ThemeConstants.FONT_SIZE_META, color: ThemeConstants.TEXT_PRIMARY,
            weight: FontWeight.Medium })
          resumeLabel({ text: this.info.detail, size: ThemeConstants.FONT_SIZE_TINY, color: ThemeConstants.TEXT_SECONDARY })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        // Let the native MiniBar provide the surface and keep the button's press feedback.
        KomaIconButton({
          icon: $r('sys.symbol.play_fill'),
          accessibilityLabel: AppStrings.get('library_continue_reading'),
          kind: 'ghost',
          controlSize: ThemeConstants.TOUCH_TARGET_SM,
          iconOffset: { x: 2, y: 0 },
          action: () => { this.onOpen(this.info.comicId, 'reader') },
        })
        .id('library-resume-minibar-open')
      }
    }
    .width('100%')
    .height('100%')
    .padding(this.expanded ? { left: EXPANDED_COVER_LEFT_INSET, right: EXPANDED_PLAY_RIGHT_INSET } : 0)
    .justifyContent(this.expanded ? FlexAlign.Start : FlexAlign.Center)
    .id(MINI_BAR_ID)
    // Use the native slot's full hit area. An overlay, even with no button,
    // would mask the expanded cover and play controls.
    .accessibilityText(this.direct ? `${AppStrings.get('library_continue_reading')} ${this.info.title}` : undefined)
    .onClick(this.direct ? (): void => { this.onOpen(this.info.comicId, 'reader') } : undefined)
  }
}
