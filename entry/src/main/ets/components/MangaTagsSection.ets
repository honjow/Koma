import { AppStrings } from '../i18n/AppStrings'
import { connectLanguageState, LanguageState } from '../state/LanguageState'
import { KomaChipSize, komaTagStyle } from '../theme/KomaChipSize'
import { ThemeConstants } from '../theme/ThemeConstants'
import { MangaDetailSectionTitle } from './MangaDetailHeader'

function s(name: string): string {
  return AppStrings.get(name)
}

@ComponentV2
export struct MangaTagsSection {
  @Param tags: string[] = []
  @Local private languageState: LanguageState = connectLanguageState()
  @Event onTagClick: (tag: string) => void = (_tag: string) => {}

  private hasTags(): boolean {
    return this.tags.length > 0
  }

  build() {
    Column({ space: ThemeConstants.SPACE_MD }) {
      MangaDetailSectionTitle(s('common_tags'))

      if (this.hasTags()) {
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.tags, (tag: string) => {
            Text(tag)
              .attributeModifier(komaTagStyle())
              .fontColor(ThemeConstants.BRAND_PRIMARY)
              .backgroundColor(ThemeConstants.SOFT_TINT)
              .margin({ right: KomaChipSize.TAG_GAP, bottom: ThemeConstants.SPACE_SM })
              .onClick(() => {
                this.onTagClick(tag)
              })
          }, (tag: string) => tag)
        }
        .width('100%')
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
