import { KomaModalScaffold, komaModalSheetOptions } from './KomaModalScaffold'
import { ConciseListRow } from './ui/ConciseListRow'
import { GroupedListSection, ListDivider } from './ui/GroupedListSection'
import { AppStrings } from '../i18n/AppStrings'
import { ThemeConstants } from '../theme/ThemeConstants'
import { ShelfCategoryEdits } from '../model/HostedShelf'
import { Comic, CustomLibraryCategory, normalizeCategoryIds } from '../model/ComicModels'

type CategoryCheckState = 'none' | 'mixed' | 'all'

export interface LibraryCategoryChoice {
  id: string
  name: string
  initial: CategoryCheckState
}

// Navigation to management can rename/add/remove categories while a draft
// is open. Carry only explicit changes, never an old copy of the memberships.
export class CategoryPickerDraft implements ShelfCategoryEdits {
  private edits: Map<string, CategoryCheckState> = new Map()
  private unsubmitted: Set<string> = new Set()
  private submitted: Set<string> = new Set()
  private submittedMixed: Set<string> = new Set()

  private originals: Map<string, Map<string, boolean>> = new Map()

  rememberChange(comicId: string, category: string, previous: boolean): void {
    let books = this.originals.get(category)
    if (!books) {
      books = new Map<string, boolean>()
      this.originals.set(category, books)
    }
    if (!books.has(comicId)) books.set(comicId, previous)
  }

  mixedRestorations(comicId: string): Map<string, boolean> {
    const wanted = new Map<string, boolean>()
    this.edits.forEach((state: CategoryCheckState, category: string): void => {
      if (state !== 'mixed') return
      const previous = this.originals.get(category)?.get(comicId)
      if (previous !== undefined) wanted.set(category, previous)
    })
    return wanted
  }

  submitting(edits: Map<string, CategoryCheckState>, choices: LibraryCategoryChoice[]): void {
    this.save(edits)
    this.unsubmitted.clear()
    // Until readback, even reverting to the original check can be an
    // explicit compensating change for a partially committed batch.
    this.submitted = new Set(edits.keys())
    // Partial receipts can make an originally mixed selection look uniform.
    // Keep the way back to the dash until all the original books were read.
    for (const choice of choices) {
      if (choice.initial === 'mixed' && edits.has(choice.id)) this.submittedMixed.add(choice.id)
    }
  }

  awaitingRead(id: string): boolean { return this.submitted.has(id) }

  canRevertMixed(id: string): boolean { return this.submittedMixed.has(id) && this.awaitingRead(id) }

  save(edits: Map<string, CategoryCheckState>): void {
    // A Web edit can temporarily agree with a check while the user is in
    // category management. Only a submission can consume that check. Tapping
    // another row must neither forget it nor revive a confirmed change.
    for (const id of this.edits.keys()) {
      if (!edits.has(id)) this.unsubmitted.delete(id)
    }
    edits.forEach((state: CategoryCheckState, id: string): void => {
      if (state === 'mixed') this.unsubmitted.delete(id)
      else if (this.edits.get(id) !== state) this.unsubmitted.add(id)
    })
    this.edits = new Map(edits)
  }

  // Remounting the same picker or publishing a partial batch is not a
  // readback. Only the owner knows when all memberships were read again.
  membershipsConfirmed(comics: Comic[] = []): void {
    this.submitted.clear()
    this.submittedMixed.clear()
    // A second save can itself have been partial. A mixed aggregate cannot
    // tell whether the particular books the user reverted are back in place.
    for (const id of Array.from(this.originals.keys())) {
      const books = this.originals.get(id)!
      // Keep only the changes still present. A readback can arrive between
      // two taps in the same draft. It must not turn a partial write into
      // the baseline, nor claim a later edit on a book we never changed.
      let members = 0
      for (const comic of comics) {
        const present = (comic.categoryIds ?? []).includes(id)
        if (present) members++
        if (books.get(comic.id) === present) books.delete(comic.id)
      }
      if (!books.size) this.originals.delete(id)
      else if (members > 0 && members < comics.length) this.submitted.add(id)
    }
  }

  restore(choices: LibraryCategoryChoice[]): Map<string, CategoryCheckState> {
    const pending = new Map<string, CategoryCheckState>()
    for (const choice of choices) {
      const value = this.edits.get(choice.id)
      if (!value) continue
      if (value !== choice.initial || this.unsubmitted.has(choice.id) || this.awaitingRead(choice.id)) {
        pending.set(choice.id, value)
      } else {
        // This part of the batch was confirmed. A later Web change must
        // not turn it back into an edit when another row is retried.
        this.edits.delete(choice.id)
        this.originals.delete(choice.id)
      }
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
  // Only a single editable favorite supplies the destination-specific row.
  // The phone and server own separate confirmations. Batch pickers omit both.
  @Param removalLabel: string = ''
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
    const mixed = choice.initial === 'mixed' || this.draft?.canRevertMixed(choice.id)
    const next = current === 'all' ? 'none' : current === 'none' && mixed ? 'mixed' : 'all'
    const checks = new Map<string, CategoryCheckState>(this.checks)
    if (next === choice.initial && !this.draft?.awaitingRead(choice.id)) checks.delete(choice.id)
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
    this.draft?.submitting(this.checks, this.choices)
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
      if (this.removalLabel) {
        ListItem() {
          GroupedListSection({ inModal: true }) {
            ConciseListRow({ title: this.removalLabel, showChevron: false, destructive: true,
              isEnabled: !this.saving, action: (): void => { if (!this.saving) this.onRequestRemoval?.() } })
          }
        }
      }
    }
  }
}
