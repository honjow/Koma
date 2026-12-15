import { komaEmptyMaterial, komaGlass, komaBlurDisabled } from '../../theme/KomaMaterial'
import { ColorMetrics, LengthMetrics, SegmentButtonV2ItemOptions, SegmentButtonV2Items, TabSegmentButtonV2,
  uiMaterial } from '@kit.ArkUI'
import { deviceInfo } from '@kit.BasicServicesKit'
import { AppearanceState, connectAppearanceState } from '../../state/AppearanceState'
import { ThemeConstants } from '../../theme/ThemeConstants'
import { optionalColor } from '../../theme/OptionalColor'

// The native item default assumes a smaller inset. Budget the 4 vp inset
// inside the existing 40 vp backplate and still allow larger text to grow.
export const KOMA_SEGMENT_ITEM_MIN_HEIGHT: number = ThemeConstants.BUTTON_HEIGHT - 2 * ThemeConstants.SPACE_XS

export function komaSegmentSelectedBackground(): ColorMetrics | undefined {
  return optionalColor($r('app.color.koma_segment_selected'))
}

@ComponentV2
export struct KomaSegmentedControl {
  @Param labels: string[] = []
  @Param selectedIndex: number = 0
  @Param controlHeight: number = ThemeConstants.BUTTON_HEIGHT
  @Param immersiveTitle: boolean = false
  // Body controls can opt into native drag selection without adopting title material.
  @Param nativeDragSelection: boolean = false
  @Event select: (index: number) => void = (_index: number) => {}
  @Local private appearanceState: AppearanceState = connectAppearanceState()

  @Computed
  private get titleMaterial(): uiMaterial.Material | undefined {
    if (komaBlurDisabled()) return komaEmptyMaterial()
    if (!this.immersiveTitle) return undefined
    if (deviceInfo.apiAvailable('26.0.0')) {
      if (uiMaterial.isImmersiveMaterialSupported()) {
        return komaGlass({
          style: uiMaterial.ImmersiveStyle.ULTRA_THIN,
          colorInvert: true,
          interactive: true,
          lightEffect: { color: $r('sys.color.interactive_click') },
        })
      }
    }
    return undefined
  }

  private items(): SegmentButtonV2Items {
    const itemOptions: SegmentButtonV2ItemOptions[] = []
    this.labels.forEach((label: string) => {
      const item: SegmentButtonV2ItemOptions = { text: label }
      itemOptions.push(item)
    })
    return new SegmentButtonV2Items(itemOptions)
  }

  @Builder
  private Segment() {
    TabSegmentButtonV2({
      items: this.items(),
      selectedIndex: this.selectedIndex,
      // The material already settles the drag. Use the system's default selection animation there.
      enableStateAnimation: komaBlurDisabled() || this.titleMaterial === undefined,
      itemFontSize: LengthMetrics.vp(ThemeConstants.FONT_SIZE_BODY),
      itemSelectedFontSize: LengthMetrics.vp(ThemeConstants.FONT_SIZE_BODY),
      itemFontWeight: FontWeight.Medium,
      itemSelectedFontWeight: FontWeight.Medium,
      itemSelectedFontColor: optionalColor(ThemeConstants.BRAND_PRIMARY),
      itemSelectedBackgroundColor: komaSegmentSelectedBackground(),
      buttonPadding: LengthMetrics.vp(ThemeConstants.SPACE_XS),
      itemMinHeight: LengthMetrics.vp(KOMA_SEGMENT_ITEM_MIN_HEIGHT),
      itemPadding: {
        top: LengthMetrics.vp(ThemeConstants.SPACE_XS),
        bottom: LengthMetrics.vp(ThemeConstants.SPACE_XS),
        start: LengthMetrics.vp(ThemeConstants.SPACE_MD),
        end: LengthMetrics.vp(ThemeConstants.SPACE_MD),
      },
      // Flush page selection separately so the native thumb keeps its next tap animation after a drag.
      $selectedIndex: this.immersiveTitle || this.nativeDragSelection ? (index: number): void => {
        this.getUIContext().animateToImmediately({ duration: 0 }, (): void => { this.select(index) })
      } : undefined,
      // Keep click and reselect callbacks for existing click-only consumers.
      onItemClicked: this.immersiveTitle || this.nativeDragSelection ? undefined : (index: number): void => { this.select(index) },
      backgroundSystemMaterial: this.titleMaterial,
    })
      .width('100%')
      .constraintSize({ minHeight: this.controlHeight })
      .padding({
        left: ThemeConstants.SPACE_XS,
        right: ThemeConstants.SPACE_XS,
        top: ThemeConstants.SPACE_XS,
        bottom: ThemeConstants.SPACE_XS,
      })
  }

  build() {
    // HDS can keep this title slot mounted across theme changes. Recreate
    // only the native segment so its cached ColorMetrics use the new palette.
    ForEach([this.appearanceState.colorMode], (_mode: number) => {
      this.Segment()
    }, (mode: number): string => mode.toString())
  }
}
