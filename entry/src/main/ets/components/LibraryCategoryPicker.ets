import { KomaModalScaffold, komaModalSheetOptions } from './KomaModalScaffold'
import { ConciseListRow } from './ui/ConciseListRow'
import { GroupedListSection, ListDivider } from './ui/GroupedListSection'
import { AppStrings } from '../i18n/AppStrings'
import { ThemeConstants } from '../theme/ThemeConstants'
import { Comic, CustomLibraryCategory, normalizeCategoryIds } from '../model/ComicModels'

type CategoryCheckState = 'none' | 'mixed' | 'all'

export interface LibraryCategoryChoice {
  id: string
  name: string
  initial: CategoryCheckState
}

// Navigation to management can rename/add/remove categories while a draft
// is open. Carry only explicit changes, never an old copy of the memberships.
export class CategoryPickerDraft {
  private edits: Map<string, CategoryCheckState> = new Map()
  private submitted: Set<string> = new Set()

  submitting(edits: Map<string, CategoryCheckState>): void {
    this.save(edits)
    // Until readback, even reverting to the original check can be an
    // explicit compensating change for a partially committed batch.
    this.submitted = new Set(edits.keys())
  }

  awaitingRead(id: string): boolean { return this.submitted.has(id) }

  save(edits: Map<string, CategoryCheckState>): void {
    this.edits = new Map(edits)
  }

  restore(choices: LibraryCategoryChoice[]): Map<string, CategoryCheckState> {
    this.submitted.clear()
    const pending = new Map<string, CategoryCheckState>()
    for (const choice of choices) {
      const value = this.edits.get(choice.id)
      if (value && value !== choice.initial) pending.set(choice.id, value)
    }
    return pending
  }
}

// Only manual categories are editable. No checked categories means uncategorized,
// including when the user clears the last membership of an existing favorite.
export function libraryCategoryChoices(categories: CustomLibraryCategory[], comics: Comic[]): LibraryCategoryChoice[] {
  const memberships = comics.map((comic: Comic): string[] => normalizeCategoryIds(comic.categoryIds))
  return categories.map((category: CustomLibraryCategory): LibraryCategoryChoice => {
    const count = memberships.filter((ids: string[]): boolean => ids.includes(category.id)).length
    return { id: category.id, name: category.name, initial: count === 0 ? 'none' : count === comics.length ? 'all' : 'mixed' }
  })
}

export function libraryCategoryPickerSheetOptions(): SheetOptions {
  return komaModalSheetOptions({
    height: SheetSize.MEDIUM, detents: [SheetSize.MEDIUM, SheetSize.LARGE],
    showClose: false, enableOutsideInteractive: false, scrollSizeMode: ScrollSizeMode.CONTINUOUS,
  })
}

@ComponentV2
export struct LibraryCategoryPicker {
  @Param title: ResourceStr = ''
  @Param confirmLabel: ResourceStr = ''
  @Param managementLabel: string = ''
  @Param saving: boolean = false
  @Param draft?: CategoryPickerDraft = undefined
  @Param choices: LibraryCategoryChoice[] = []
  // A new favorite can be saved to the shelf with no manual memberships.
  // Batch edits confirm only explicit changes and retain untouched mixed rows.
  @Param confirmWithoutChanges: boolean = false
  @Event onConfirm: (added: string[], removed: string[]) => void = (_added: string[], _removed: string[]) => {}
  @Event onClose: () => void = () => {}
  @Event onManageCategories: () => void = () => {}
  // ArkUI can supply a no-op @Event when the caller omits the callback.
  // Only the phone's editable favorite owns its removal confirmation.
  @Param canRemoveFavorite: boolean = false
  @Event onRequestRemoval?: () => void
  @Local private checks: Map<string, CategoryCheckState> = new Map<string, CategoryCheckState>()

  aboutToAppear(): void {
    if (this.draft) this.checks = this.draft.restore(this.choices)
  }

  @Monitor('choices')
  private membershipsRead(): void {
    if (this.draft) this.checks = this.draft.restore(this.choices)
  }

  private manage(): void {
    if (this.saving) return
    this.draft?.save(this.checks)
    this.onManageCategories()
  }

  private categoryCheck(choice: LibraryCategoryChoice): CategoryCheckState {
    return this.checks.get(choice.id) ?? choice.initial
  }

  private toggleCategoryCheck(choice: LibraryCategoryChoice): void {
    if (this.saving) return
    const current = this.categoryCheck(choice)
    const next = current === 'all' ? 'none' : current === 'none' && choice.initial === 'mixed' ? 'mixed' : 'all'
    const checks = new Map<string, CategoryCheckState>(this.checks)
    if (next === choice.initial && (!this.draft?.awaitingRead(choice.id) || next === 'mixed')) checks.delete(choice.id)
    else checks.set(choice.id, next)
    this.checks = checks
    this.draft?.save(checks)
  }

  private confirm(): void {
    const added: string[] = []
    const removed: string[] = []
    this.checks.forEach((state: CategoryCheckState, id: string): void => {
      if (state === 'all') added.push(id)
      else if (state === 'none') removed.push(id)
    })
    this.draft?.submitting(this.checks)
    this.onConfirm(added, removed)
  }

  build() {
    KomaModalScaffold({
      title: this.title,
      confirmLabel: this.choices.length > 0 ? this.confirmLabel : undefined,
      confirmEnabled: !this.saving && (this.confirmWithoutChanges || this.checks.size > 0),
      onConfirm: (): void => { this.confirm() },
      onClose: (): void => { this.onClose() },
    }) {
      ListItem() {
        GroupedListSection({ inModal: true }) {
          if (this.choices.length === 0) {
            ConciseListRow({ title: this.managementLabel || AppStrings.get('settings_row_library_categories_title'),
              leadingIcon: $r('sys.symbol.plus'), action: (): void => { this.manage() } })
          } else {
            ForEach(this.choices, (choice: LibraryCategoryChoice, index: number) => {
              ConciseListRow({
                title: choice.name,
                wrapTitle: true,
                showChevron: false,
                trailingIcon: this.categoryCheck(choice) === 'all' ? $r('sys.symbol.checkmark') :
                  this.categoryCheck(choice) === 'mixed' ? $r('sys.symbol.minus') : undefined,
                trailingIconColor: ThemeConstants.BRAND_PRIMARY,
                trailingIconLabel: AppStrings.get(this.categoryCheck(choice) === 'mixed' ?
                  'library_category_partial_selection' : 'library_category_selection_checked'),
                trailingIconAction: (): void => { this.toggleCategoryCheck(choice) },
                action: (): void => { this.toggleCategoryCheck(choice) },
              })
              if (index < this.choices.length - 1) ListDivider()
            }, (choice: LibraryCategoryChoice): string => choice.id + ':' + choice.initial + ':' + choice.name)
          }
        }
      }
      if (this.choices.length && this.managementLabel) {
        ListItem() {
          GroupedListSection({ inModal: true }) {
            ConciseListRow({ title: this.managementLabel, leadingIcon: $r('sys.symbol.folder'),
              isEnabled: !this.saving, action: (): void => { this.manage() } })
          }
        }
      }
      if (this.canRemoveFavorite) {
        ListItem() {
          GroupedListSection({ inModal: true }) {
            ConciseListRow({ title: AppStrings.get('library_action_remove_from_library'),
              showChevron: false, destructive: true, action: (): void => { this.onRequestRemoval?.() } })
          }
        }
      }
    }
  }
}
