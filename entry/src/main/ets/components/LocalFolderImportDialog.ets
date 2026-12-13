import { CustomContentDialogV2 } from '@kit.ArkUI'
import { AppStrings } from '../i18n/AppStrings'
import type { LocalFolderRemovedWork } from '../model/LibraryPersistence'
import { ThemeConstants } from '../theme/ThemeConstants'
import { KomaDialogActionRow } from './ui/KomaTextInputDialog'

export interface LocalFolderImportChoice {
  createCategory: boolean
  restorePaths: string[]
}

@ComponentV2
export struct LocalFolderImportDialog {
  @Require @Param folderName: string
  @Require @Param workCount: number
  @Require @Param categoryName: string
  @Require @Param linked: boolean
  @Require @Param removedWorks: LocalFolderRemovedWork[]
  @Event onConfirm: (choice: LocalFolderImportChoice) => void = () => {}
  @Event onCancel: () => void = () => {}
  @Local private createCategory: boolean = true
  @Local private selected: Set<string> = new Set<string>()

  private selectWork(path: string, checked: boolean): void {
    if (this.selected.has(path) === checked) return
    const next = new Set<string>(this.selected)
    if (checked) next.add(path)
    else next.delete(path)
    this.selected = next
  }

  @Builder
  private RemovedWorks() {
    Text(AppStrings.get('import_folder_confirm_removed'))
      .width('100%').fontColor(ThemeConstants.TEXT_PRIMARY)
    List() {
      Repeat<LocalFolderRemovedWork>(this.removedWorks)
        .each((row: RepeatItem<LocalFolderRemovedWork>) => {
          ListItem() {
            Row({ space: ThemeConstants.SPACE_XS }) {
              Checkbox()
                .select(this.selected.has(row.item.relativePath))
                .accessibilityText(row.item.title)
                .onChange((checked: boolean): void => { this.selectWork(row.item.relativePath, checked) })
              Text(row.item.title)
                .layoutWeight(1).fontColor(ThemeConstants.TEXT_PRIMARY)
                .onClick((): void => { this.selectWork(row.item.relativePath, !this.selected.has(row.item.relativePath)) })
            }.width('100%').constraintSize({ minHeight: 44 })
          }
        })
        .key((work: LocalFolderRemovedWork): string => work.relativePath)
        .virtualScroll()
    }.width('100%').constraintSize({ maxHeight: 192 })
  }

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
        if (this.removedWorks.length > 0) {
          this.RemovedWorks()
        }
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
        confirmLabel: this.linked ? AppStrings.get(this.removedWorks.length > 0 ? 'common_confirm' : 'library_folder_link_rescan') :
          AppStrings.format('import_folder_confirm_add', this.workCount),
        confirm: (): void => {
          this.onConfirm({ createCategory: !this.linked && this.createCategory, restorePaths: Array.from(this.selected) })
        },
        cancel: this.onCancel,
      })
    }.width('100%')
  }

  build() {
    CustomContentDialogV2({ primaryTitle: AppStrings.format('import_folder_confirm_title', this.folderName),
      contentBuilder: (): void => { this.Content() } })
  }
}
