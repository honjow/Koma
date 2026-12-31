import { FormInputFocus } from '../state/ScrollInputFocus'
import { LengthMetrics } from '@kit.ArkUI'
import { AppStrings } from '../i18n/AppStrings'
import { ChapterCategory, ChapterEdition, ChapterOrganizationOverride, defaultSkipAutoContinue } from '../model/ReaderChapterSequence'
import { chapterCategoryLabel, chapterEditionLabel } from '../model/ChapterOrderWorkbenchState'
import { KomaChipSize } from '../theme/KomaChipSize'
import { ThemeConstants } from '../theme/ThemeConstants'
import { KomaModalScaffold } from './KomaModalScaffold'
import { GroupedListSection, SectionHeader } from './ui/GroupedListSection'
import { ChapterChoiceText, controlFeedback } from './ui/KomaChangingText'
import { KomaSegmentedControl } from './ui/KomaSegmentedControl'

const EDITIONS: ChapterEdition[] = ['serial', 'tankobon', 'other']
const CATEGORIES: ChapterCategory[] = ['main', 'prequel', 'extra', 'volume_extra', 'preview', 'notice', 'celebration']

export interface ChapterOrganizeEdit {
  id: string
  title: string
  edition: ChapterEdition
  category: ChapterCategory
  skip: boolean
  sourceManualOnly: boolean
  position: number
  total: number
}

function t(key: string): string { return AppStrings.get(key) }

@ComponentV2
export struct ChapterOrganizeEditSheet {
  private readonly positionFocus: FormInputFocus = new FormInputFocus()
  @Require @Param chapter: ChapterOrganizeEdit
  @Event onClose: () => void = () => {}
  @Event onSave: (changes: ChapterOrganizationOverride, position?: number) => string = () => ''
  @Local private edition: number = 0
  @Local private category: ChapterCategory = 'main'
  @Local private skip: boolean = false
  @Local private draftPosition: string = ''
  @Local private error: string = ''
  private skipTouched: boolean = false

  aboutToAppear(): void {
    this.edition = EDITIONS.indexOf(this.chapter.edition)
    this.category = this.chapter.category
    this.skip = this.chapter.skip
    this.draftPosition = String(this.chapter.position)
  }

  private setCategory(category: ChapterCategory): void {
    if (this.category === category) return
    this.category = category
    if (defaultSkipAutoContinue(category)) this.skip = true
    else if (category === 'main') this.skip = false
  }

  private save(): void {
    const value = this.draftPosition.trim()
    const position = Number(value)
    if (!/^\d+$/.test(value) || position < 1 || position > this.chapter.total) {
      this.error = AppStrings.format('chapter_order_position_range', this.chapter.total)
      return
    }
    const changes: ChapterOrganizationOverride = {}
    if (EDITIONS[this.edition] !== this.chapter.edition) changes.edition = EDITIONS[this.edition]
    if (this.category !== this.chapter.category) changes.category = this.category
    // For a source-locked main chapter, an explicit false is the user's
    // permission to rejoin the original source group if the source order permits it.
    if (this.skip !== this.chapter.skip || changes.category !== undefined ||
      (this.skipTouched && this.chapter.sourceManualOnly)) changes.skipAutoContinue = this.skip
    // An AI result may have moved this row while the sheet was open.
    const target = position === this.chapter.position ? undefined : position - 1
    this.error = this.onSave(changes, target)
    if (!this.error) this.onClose()
  }

  @Builder
  private Hint(value: string, color: ResourceColor = ThemeConstants.TEXT_SECONDARY) {
    Text(value).fontSize(ThemeConstants.FONT_SIZE_CAPTION).fontColor(color)
  }

  build() {
    KomaModalScaffold({ contentFocus: this.positionFocus, title: this.chapter.title, confirmLabel: t('chapter_organize_save_draft'),
      confirmPlacement: 'footer', onClose: () => { this.onClose() }, onConfirm: () => { this.save() } }) {
      ListItem() {
        Column({ space: ThemeConstants.SPACE_MD }) {
          Column({ space: ThemeConstants.SPACE_XS }) {
            SectionHeader({ title: t('chapter_organize_edition_heading') })
            KomaSegmentedControl({ labels: EDITIONS.map((edition: ChapterEdition): string => chapterEditionLabel(edition)),
              selectedIndex: this.edition, select: (index: number) => { this.edition = index } })
          }.width('100%').alignItems(HorizontalAlign.Start)
          Column({ space: ThemeConstants.SPACE_XS }) {
            SectionHeader({ title: t('chapter_organize_category_heading') })
            Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center, space: {
              main: LengthMetrics.vp(KomaChipSize.TAG_GAP), cross: LengthMetrics.vp(ThemeConstants.SPACE_XS),
            } }) {
              ForEach(CATEGORIES, (category: ChapterCategory) => {
                Row() {
                  ChapterChoiceText({ label: chapterCategoryLabel(category), selected: this.category === category,
                    breakWords: true, idleInk: ThemeConstants.BRAND_PRIMARY,
                    idleFill: $r('sys.color.ohos_id_color_button_normal') })
                }
                // The row owns its entire hit area, including any extra height needed by wrapped labels.
                .constraintSize({ minHeight: ThemeConstants.TOUCH_TARGET_SM, maxWidth: '100%' })
                .alignItems(VerticalAlign.Center)
                .id('chapter-organize-category-' + category)
                .focusable(true)
                .accessibilityText(chapterCategoryLabel(category))
                .accessibilityRole(AccessibilityRoleType.BUTTON)
                .accessibilitySelected(this.category === category)
                .onClick(() => { this.setCategory(category) })
              }, (category: ChapterCategory): string => category)
            }.width('100%')
          }.width('100%').alignItems(HorizontalAlign.Start)
          GroupedListSection() {
            Row({ space: ThemeConstants.SPACE_SM }) {
              Column({ space: ThemeConstants.SPACE_XS }) {
                Text(t('chapter_organize_skip_heading')).fontSize(ThemeConstants.FONT_SIZE_META)
                  .fontWeight(FontWeight.Medium).fontColor(ThemeConstants.TEXT_PRIMARY)
                this.Hint(t('chapter_organize_skip_hint'))
              }.layoutWeight(1).alignItems(HorizontalAlign.Start)
              Toggle({ type: ToggleType.Switch, isOn: this.skip })
                .id('chapter-organize-skip')
                .selectedColor(ThemeConstants.BRAND_PRIMARY)
                .accessibilityText(t('chapter_organize_skip_heading'))
                .onChange((value: boolean) => { this.skip = value; this.skipTouched = true })
            }.width('100%').padding(ThemeConstants.SPACE_MD)
          }
          GroupedListSection() {
            Row({ space: ThemeConstants.SPACE_SM }) {
              Column({ space: ThemeConstants.SPACE_XS }) {
                Text(t('chapter_order_move_position')).fontSize(ThemeConstants.FONT_SIZE_META)
                  .fontWeight(FontWeight.Medium).fontColor(ThemeConstants.TEXT_PRIMARY)
                this.Hint(AppStrings.format('chapter_order_position_range', this.chapter.total))
              }.layoutWeight(1).alignItems(HorizontalAlign.Start)
              TextInput({ text: this.draftPosition }).type(InputType.Number).width(72)
                .id('chapter-organize-position')
                .onFocus((): void => { this.positionFocus.focus(this) })
                .onBlur((): void => { this.positionFocus.blur(this) })
                .onDisAppear((): void => { this.positionFocus.blur(this) })
                .accessibilityText(t('chapter_order_move_position'))
                .onChange((value: string) => { this.draftPosition = value; this.error = '' })
            }.width('100%').padding(ThemeConstants.SPACE_MD)
          }
          if (this.error) {
            Text(this.error).fontSize(ThemeConstants.FONT_SIZE_CAPTION).fontColor(ThemeConstants.DANGER)
              .transition(TransitionEffect.OPACITY.animation(controlFeedback()))
          }
        }.width('100%').alignItems(HorizontalAlign.Start)
      }
    }
  }
}
