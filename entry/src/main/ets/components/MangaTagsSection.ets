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
  @Param translation?: DetailTranslationView = undefined
  @Event onTranslate: (refresh: boolean) => void = () => {}
  @Local private languageState: LanguageState = connectLanguageState()
  @Event onTagClick: (tag: string) => void = (_tag: string) => {}

  private hasTags(): boolean {
    return this.tags.length > 0
  }

  build() {
    Column({ space: ThemeConstants.SPACE_MD }) {
      TextAiHeading({ title: s('common_tags'), view: this.useHeading ? this.translation : undefined,
        action: () => this.onTranslate(false) })

      if (this.hasTags()) {
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.tags, (tag: string) => {
            Text(detailTag(tag, this.translation).label)
              .attributeModifier(komaTagStyle())
              .fontColor(ThemeConstants.BRAND_PRIMARY)
              .backgroundColor(ThemeConstants.SOFT_TINT)
              .margin({ right: KomaChipSize.TAG_GAP, bottom: ThemeConstants.SPACE_SM })
              .onClick(() => {
                this.onTagClick(detailTag(tag, this.translation).original)
              })
          }, (tag: string, index: number) => JSON.stringify([String(index), tag]))
        }
        .width('100%')
        if (this.useHeading && this.translation?.showing) {
          Row() {
            Blank()
            TextAiRefresh(() => this.onTranslate(true))
          }.width('100%')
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
