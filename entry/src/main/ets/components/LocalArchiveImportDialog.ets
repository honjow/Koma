import { CustomContentDialogV2 } from '@kit.ArkUI'
import { AppStrings } from '../i18n/AppStrings'
import { ThemeConstants } from '../theme/ThemeConstants'
import { KomaDialogActionRow } from './ui/KomaTextInputDialog'

@ComponentV2
export struct LocalArchiveImportDialog {
  @Require @Param count: number
  @Event complete: (readOriginal?: boolean) => void = () => {}
  @Local private original: boolean = false

  @Builder
  private Choice(link: boolean, label: string, hint: string) {
    Row({ space: ThemeConstants.SPACE_XS }) {
      Radio({ value: link ? 'original' : 'copy', group: 'archive-import' })
        .id(link ? 'archive-import-original' : 'archive-import-copy')
        .checked(this.original === link)
        .accessibilityText(AppStrings.get(label))
        .onChange((checked: boolean): void => { if (checked) this.original = link })
      Column({ space: ThemeConstants.SPACE_XS }) {
        Text(AppStrings.get(label)).width('100%').fontColor(ThemeConstants.TEXT_PRIMARY)
        Text(AppStrings.get(hint)).width('100%').fontColor(ThemeConstants.TEXT_SECONDARY)
      }.layoutWeight(1).onClick((): void => { this.original = link })
    }.width('100%')
  }

  @Builder
  private Content() {
    Column({ space: ThemeConstants.SPACE_SM }) {
      this.Choice(false, 'archive_import_copy', 'archive_import_copy_hint')
      this.Choice(true, 'archive_import_original', 'archive_import_original_hint')
      KomaDialogActionRow({
        confirmLabel: AppStrings.format('archive_import_count', this.count),
        confirm: (): void => { this.complete(this.original) },
        cancel: (): void => { this.complete() },
      })
    }.width('100%')
  }

  build() {
    CustomContentDialogV2({ primaryTitle: AppStrings.get('archive_import_mode'),
      contentBuilder: (): void => { this.Content() } })
  }
}
