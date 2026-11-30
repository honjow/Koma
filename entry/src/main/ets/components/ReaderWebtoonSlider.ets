import { AppStrings } from '../i18n/AppStrings'
import { WEBTOON_PERCENT_MAX } from '../model/ReaderWebtoonSettings'
import { ThemeConstants } from '../theme/ThemeConstants'

@ComponentV2
export struct ReaderWebtoonSlider {
  @Require @Param titleKey: string
  @Require @Param value: number
  @Require @Param min: number
  @Require @Param step: number
  @Event onCommit: (value: number) => void = () => {}
  @Local private preview: number | undefined = undefined

  build() {
    Column({ space: ThemeConstants.SPACE_XS }) {
      Row() {
        Text(AppStrings.get(this.titleKey))
          .fontSize(ThemeConstants.FONT_SIZE_BODY)
          .fontColor(ThemeConstants.TEXT_PRIMARY)
          .layoutWeight(1)
        Text(`${this.preview ?? this.value}%`)
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontColor(ThemeConstants.TEXT_SECONDARY)
      }
      .width('100%')
      // ArkUI owns the moving thumb and its native interpolation. Keep the
      // draft out of the bound Slider value and out of reader geometry.
      Slider({ value: this.value, min: this.min, max: WEBTOON_PERCENT_MAX, step: this.step, style: SliderStyle.InSet })
        .width('100%')
        .id(this.titleKey + '-slider')
        .accessibilityText(AppStrings.get(this.titleKey))
        .showSteps(true)
        .enableHapticFeedback(true)
        .selectedColor(ThemeConstants.BRAND_PRIMARY)
        .sliderInteractionMode(SliderInteraction.SLIDE_AND_CLICK_UP)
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
    .padding({ left: ThemeConstants.SPACE_LG, right: ThemeConstants.SPACE_LG,
      top: ThemeConstants.SPACE_MD, bottom: ThemeConstants.SPACE_XS })
  }
}
