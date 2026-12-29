import { AppStrings } from '../i18n/AppStrings'
import { connectLanguageState, LanguageState } from '../state/LanguageState'
import { KomaChipSize, komaTagStyle } from '../theme/KomaChipSize'
import { ThemeConstants } from '../theme/ThemeConstants'
import { TextAiHeading, TextAiRefresh } from './TextAiActions'
import { DetailTranslationView, detailTag } from '../readerTranslation/services/DetailTranslationSession'

function s(name: string): string {
  return AppStrings.get(name)
}

@ComponentV2
export struct MangaTagsSection {
  @Param useHeading: boolean = false
  @Param tags: string[] = []
  @Param contentAlpha: number = 1
  @Param displayedTranslation?: DetailTranslationView = undefined
  @Param translation?: DetailTranslationView = undefined
  @Event onTranslate: (refresh: boolean) => void = () => {}
  @Local private languageState: LanguageState = connectLanguageState()
  @Event onTagClick: (tag: string) => void = (_tag: string) => {}

  private hasTags(): boolean {
    return this.tags.length > 0
  }

  @Computed
  get labelKey(): string {
    return JSON.stringify(this.tags.map((tag: string): string => detailTag(tag, this.displayedTranslation).label))
  }

  build() {
    Column({ space: ThemeConstants.SPACE_MD }) {
      TextAiHeading({ title: s('common_tags'), view: this.useHeading ? this.translation : undefined,
        action: () => this.onTranslate(false) })

      if (this.hasTags()) {
        // Preserving chip positions across a wrap makes neighbours cross during
        // resize. Rebuild the wrap at zero alpha and animate only its outer bounds.
        Stack({ alignContent: Alignment.TopStart }) {
          ForEach([this.labelKey], (_key: string) => {
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(this.tags, (tag: string) => {
                Text(detailTag(tag, this.displayedTranslation).label)
                  .attributeModifier(komaTagStyle())
                  .fontColor(ThemeConstants.BRAND_PRIMARY)
                  .backgroundColor(ThemeConstants.SOFT_TINT)
                  .margin({ right: KomaChipSize.TAG_GAP, bottom: ThemeConstants.SPACE_SM })
                  .onClick(() => {
                    this.onTagClick(tag)
                  })
              }, (tag: string, index: number) => JSON.stringify([String(index), tag]))
            }
            .width('100%').transition(TransitionEffect.IDENTITY)
          }, (key: string): string => key)
        }.width('100%').opacity(this.contentAlpha).clip(true)
        if (this.useHeading && this.translation?.showing) {
          Row() {
            Blank()
            TextAiRefresh(() => this.onTranslate(true))
          }.width('100%').height(ThemeConstants.ACTION_CHIP_HEIGHT).alignItems(VerticalAlign.Center)
            .transition(TransitionEffect.OPACITY)
        }
      } else {
        Text(s('manga_detail_tags_empty'))
          .width('100%')
          .fontSize(ThemeConstants.FONT_SIZE_BODY)
          .fontColor(ThemeConstants.TEXT_SECONDARY)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}
