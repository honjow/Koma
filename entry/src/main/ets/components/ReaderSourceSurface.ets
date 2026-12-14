import { ColorMetrics, UIContext } from '@kit.ArkUI'
import { ReaderEntrySurface } from '../state/ReaderEntrySurface'
import { connectMangaDetailTransition, MangaDetailTransitionState } from '../state/MangaDetailTransitionState'
import { componentColor } from '../theme/OptionalColor'
import { ThemeConstants } from '../theme/ThemeConstants'

// #359 and #491. The fixed window and the shrinking page are one backdrop.
// Tint only their background, never the incoming detail or reader.
export function sourceBackdropColor(ui: UIContext, brightness: number): ResourceColor {
  if (brightness === 1) return ThemeConstants.BG_SUB
  return componentColor(ThemeConstants.BG_SUB, ui)
    .blendColor(ColorMetrics.rgba(0, 0, 0, 1 - brightness)).color
}

@ComponentV2
export struct ReaderSourceSurface {
  @Param entry?: ReaderEntrySurface = undefined
  @Param detailSurfaceId: string = ''
  @Local private detail: MangaDetailTransitionState = connectMangaDetailTransition()
  @BuilderParam content: () => void

  @Computed
  private get backdropScale(): number {
    return this.entry?.readerBackdropScale ??
      (this.detailSurfaceId ? this.detail.seamlessSourceScale(this.detailSurfaceId) : 1)
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Stack({ alignContent: Alignment.TopStart }) {
        this.content()
      }
      .width('100%').height('100%')
      // PullRefresh permits the next ListItem to draw beyond the viewport.
      // Keep that unshaded strip out of the rim as the page recedes.
      .clip(this.entry !== undefined)
      .scale({ x: this.backdropScale, y: this.backdropScale })
      .brightness(this.entry?.readerBackdropBrightness ??
        (this.detailSurfaceId ? this.detail.seamlessSourceBrightness(this.detailSurfaceId) : 1))
      .opacity(this.detailSurfaceId && this.detail.seamlessOpeningUsesSourceSnapshot(this.detailSurfaceId) ? 0 : 1)
    }
    .width('100%').height('100%')
    .backgroundColor(this.entry ? sourceBackdropColor(this.getUIContext(), this.entry.readerBackdropBrightness) :
      Color.Transparent)
  }
}
