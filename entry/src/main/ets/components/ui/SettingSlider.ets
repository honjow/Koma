import { komaControlMaterial } from '../../theme/KomaMaterial'
import { ThemeConstants } from '../../theme/ThemeConstants'
import { ConciseListRow } from './ConciseListRow'

type SettingSliderHeader = 'list' | 'aligned-list' | 'plain'

// SliderStyle.InSet adds this to explicit horizontal padding.
const INSET_SLIDER_TRACK_MARGIN: number = 6
// HDS already insets the native text suffix by 8 vp inside its row.
const HDS_TEXT_SUFFIX_MARGIN: number = ThemeConstants.SPACE_SM
const DISABLED_SLIDER_OPACITY: number = 0.4

@ComponentV2
export struct SettingSlider {
  @Require @Param sliderId: string
  @Require @Param title: string
  @Param subtitle: string = ''
  @Param leadingIcon: Resource | undefined = undefined
  @Param header: SettingSliderHeader = 'list'
  @Param unit: string = ''
  @Param isEnabled: boolean = true
  @Param step: number = 1
  @Require @Param value: number
  @Require @Param min: number
  @Require @Param max: number
  @Event onCommit: (value: number) => void = () => {}
  @Local private preview: number | undefined = undefined

  @Computed
  private get valueText(): string {
    return `${this.preview ?? this.value}${this.unit}`
  }

  @Builder
  private ValueText() {
    Text(this.valueText)
      .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
      .fontColor(ThemeConstants.TEXT_SECONDARY)
  }

  @Builder
  private Header() {
    if (this.header === 'plain') {
      Row() {
        Text(this.title)
          .fontSize($r('sys.float.Body_L'))
          .fontColor(ThemeConstants.TEXT_PRIMARY)
          .layoutWeight(1)
        Row() { this.ValueText() }
          .padding({ right: INSET_SLIDER_TRACK_MARGIN })
      }
      .width('100%')
    } else {
      ConciseListRow({
        title: this.title, subtitle: this.subtitle, leadingIcon: this.leadingIcon, showChevron: false,
        trailingText: this.valueText,
        trailingTextPaddingRight: this.header === 'aligned-list' ?
          ThemeConstants.SPACE_LG + INSET_SLIDER_TRACK_MARGIN - HDS_TEXT_SUFFIX_MARGIN : 0,
      })
    }
  }

  build() {
    Column({ space: this.header === 'plain' ? ThemeConstants.SPACE_XS : 0 }) {
      this.Header()

      // The native thumb handles movement. Only completed gestures update the stored preference.
      Slider({ value: this.value, min: this.min, max: this.max, step: this.step, style: SliderStyle.InSet })
        .attributeModifier(komaControlMaterial())
        .width('100%')
        .id(this.sliderId)
        .enabled(this.isEnabled)
        .accessibilityText(this.title)
        .showSteps(true)
        .enableHapticFeedback(true)
        .selectedColor(ThemeConstants.BRAND_PRIMARY)
        .sliderInteractionMode(SliderInteraction.SLIDE_AND_CLICK_UP)
        .padding({
          left: this.header === 'plain' ? 0 : ThemeConstants.SPACE_LG,
          right: this.header === 'plain' ? 0 : ThemeConstants.SPACE_LG,
          bottom: this.header === 'plain' ? 0 : ThemeConstants.SPACE_XS,
        })
        .onChange((value: number, mode: SliderChangeMode): void => {
          if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
            this.preview = undefined
            if (value !== this.value) this.onCommit(value)
          } else {
            this.preview = value
          }
        })
        .onTouch((event: TouchEvent): void => {
          if (event.type === TouchType.Cancel) this.preview = undefined
        })
    }
    .width('100%')
    .opacity(this.isEnabled ? 1 : DISABLED_SLIDER_OPACITY)
    .padding(this.header === 'plain' ? {
      left: ThemeConstants.SPACE_LG, right: ThemeConstants.SPACE_LG,
      top: ThemeConstants.SPACE_MD, bottom: ThemeConstants.SPACE_XS,
    } : {})
  }
}
