import { CustomContentDialogV2 } from '@kit.ArkUI'
import { AppStrings } from '../i18n/AppStrings'
import { ThemeConstants } from '../theme/ThemeConstants'
import { KomaDialogActionRow } from './ui/KomaTextInputDialog'

@ComponentV2
export struct LocalFolderImportDialog {
  @Require @Param folderName: string
  @Require @Param workCount: number
  @Require @Param categoryName: string
  @Require @Param linked: boolean
  @Event onConfirm: (createCategory: boolean) => void = () => {}
  @Event onCancel: () => void = () => {}
  @Local private createCategory: boolean = true

  @Builder
  private Content() {
    Column({ space: ThemeConstants.SPACE_SM }) {
      Text(AppStrings.format('import_folder_confirm_found', this.workCount))
        .width('100%').fontColor(ThemeConstants.TEXT_PRIMARY)
      Text(AppStrings.get('import_folder_confirm_originals'))
        .width('100%').fontColor(ThemeConstants.TEXT_SECONDARY)
      if (this.linked) {
        Text(AppStrings.format('import_folder_confirm_linked', this.categoryName))
          .width('100%').fontColor(ThemeConstants.TEXT_PRIMARY)
      } else {
        Row({ space: ThemeConstants.SPACE_XS }) {
          Checkbox({ name: 'create-local-folder-category' })
            .id('import-folder-create-category').select(this.createCategory)
            .accessibilityText(AppStrings.format('import_folder_confirm_category', this.categoryName))
            .onChange((selected: boolean): void => { this.createCategory = selected })
          Text(AppStrings.format('import_folder_confirm_category', this.categoryName))
            .layoutWeight(1).fontColor(ThemeConstants.TEXT_PRIMARY)
            .onClick((): void => { this.createCategory = !this.createCategory })
        }.width('100%')
      }
      KomaDialogActionRow({
        confirmLabel: this.linked ? AppStrings.get('library_folder_link_rescan') :
          AppStrings.format('import_folder_confirm_add', this.workCount),
        confirm: (): void => { this.onConfirm(!this.linked && this.createCategory) },
        cancel: this.onCancel,
      })
    }.width('100%')
  }

  build() {
    CustomContentDialogV2({ primaryTitle: AppStrings.format('import_folder_confirm_title', this.folderName),
      contentBuilder: (): void => { this.Content() } })
  }
}
