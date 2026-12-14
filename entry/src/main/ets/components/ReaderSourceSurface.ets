import { ColorMetrics, UIContext } from '@kit.ArkUI'
import { ReaderEntrySurface } from '../state/ReaderEntrySurface'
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
  @BuilderParam content: () => void

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Stack({ alignContent: Alignment.TopStart }) {
        this.content()
      }
      .width('100%').height('100%')
      .scale({ x: this.entry?.readerBackdropScale ?? 1, y: this.entry?.readerBackdropScale ?? 1 })
      .brightness(this.entry?.readerBackdropBrightness ?? 1)
    }
    .width('100%').height('100%')
    .backgroundColor(this.entry ? sourceBackdropColor(this.getUIContext(), this.entry.readerBackdropBrightness) :
      Color.Transparent)
  }
}
