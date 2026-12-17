import { HostedCategories, CategorySnapshot, LibraryCategoryManagementChrome } from '../model/HostedCategories'
import { PullRefreshListScaffold } from '../components/PullRefreshListScaffold'
import { PrivateLibraryState, PrivateLibraryStatus } from '../components/PrivateLibraryState'
import { common } from '@kit.AbilityKit'
import { CustomContentDialogV2 } from '@kit.ArkUI'
import { fileUri } from '@kit.CoreFileKit'
import { komaMenuOptions, komaToastOptions, komaModalCardSurface, komaCustomDialogOptions,
  komaAlertOptions } from '../theme/KomaPopupOptions'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import {
  Comic,
  CustomLibraryCategory,
  LIBRARY_CATEGORY_NAME_MAX_LENGTH,
} from '../model/ComicModels'
import { LibraryStore } from '../model/LibraryStore'
import {
  LibraryStorePersistenceService,
  createCustomCategoryAndPersistLibraryStore,
  deleteCustomCategoryAndPersistLibraryStore,
  moveCustomCategoryAndPersistLibraryStore,
  moveSmartCategoryAndPersistLibraryStore,
  renameCustomCategoryAndPersistLibraryStore,
  setCustomCategoryPrivacyAndPersistLibraryStore,
} from '../model/LibraryPersistence'
import { LibrarySmartCategory } from '../model/LibrarySmartCategory'
import { SecondaryListScaffold } from '../components/SecondaryListScaffold'
import { ConciseListRow } from '../components/ui/ConciseListRow'
import { GroupedListSection, ListDivider, SectionHeader } from '../components/ui/GroupedListSection'
import { KomaTextInputDialog } from '../components/ui/KomaTextInputDialog'
import { KomaDialogActionRow } from '../components/ui/KomaTextInputDialog'
import { pickFolderUris } from '../import/LocalImportCoordinator'
import { localLibraryFolderRootKey } from '../model/LocalLibraryFolderContract'
import { activateLocalLibraryFolderAccess, persistLocalLibraryFolderAccess } from '../model/LocalLibraryFolderAccessService'
import { LocalLibraryFolderRescanActionResult } from '../model/LocalLibraryRefreshService'
import type { LocalFolderCategoryLink } from '../model/LibraryRdbStorage'
import { ThemeConstants } from '../theme/ThemeConstants'
import { AppStrings } from '../i18n/AppStrings'
import { LibrarySmartCategoryEditorController, LibrarySmartCategorySection } from '../components/LibrarySmartCategorySection'
import { connectLanguageState, LanguageState } from '../state/LanguageState'
import { connectLibraryPrivacyState, LibraryPrivacyAuthResult, LibraryPrivacyState, libraryPrivacyAuthMessage } from '../state/LibraryPrivacyState'

const SMART_CATEGORY_ACTION_GLYPH_SIZE: number = 20

function s(name: string): string {
  return AppStrings.get(name)
}

@ComponentV2
export struct LibraryCategoryManagementPage {
  @Param chrome: LibraryCategoryManagementChrome = new LibraryCategoryManagementChrome()
  @Param inModal: boolean = false
  @Param hosted?: HostedCategories = undefined
  @Local private ready: boolean = false
  @Local private counts: Map<string, number> = new Map()
  @Local private status: PrivateLibraryStatus = new PrivateLibraryStatus('Suwayomi')
  @Param libraryStore?: LibraryStore = undefined
  @Param libraryRevision: number = 0
  @Param libraryPersistenceService?: LibraryStorePersistenceService = undefined
  @Event onLibraryChanged: (membershipChanged?: boolean) => void = () => {}
  @Event onRescanLocalFolder: (rootUri: string) => Promise<LocalLibraryFolderRescanActionResult | undefined> = async () => undefined
  @Local private categories: CustomLibraryCategory[] = []
  @Local private smartCategories: LibrarySmartCategory[] = []
  @Local private folderLinks: LocalFolderCategoryLink[] = []
  @Local private folderLinkMessage: string = ''
  @Local private folderLinkBusy: boolean = false
  @Local private folderNeedsAccess: boolean = false
  private folderLinkDialogId: number = -1
  private folderLinkRequest: number = 0
  @Local private draftName: string = ''
  @Local private draftError: string = ''
  private categoryDialogId: number = -1
  private categoryDialogOpening: boolean = false
  private pageVisible: boolean = false
  @Local private editingCategoryId: string = ''
  @Local private languageState: LanguageState = connectLanguageState()
  @Local private privacy: LibraryPrivacyState = connectLibraryPrivacyState()
  private smartCategoryEditor: LibrarySmartCategoryEditorController = new LibrarySmartCategoryEditorController()

  private acceptSnapshot(snapshot: CategorySnapshot): void {
    this.categories = snapshot.rows
    this.counts = snapshot.counts
    this.ready = true
    this.status.failure = undefined
  }

  private async loadHosted(operation?: () => Promise<CategorySnapshot>, dialog: boolean = false,
    success: string = ''): Promise<void> {
    const host = this.hosted
    if (!host || this.chrome.busy || !this.pageVisible) return
    this.chrome.busy = true
    const before = this.categories
    try {
      const snapshot = await (operation ? operation() : host.read())
      if (!this.pageVisible) return
      this.acceptSnapshot(snapshot)
      if (dialog) this.closeCategoryDialog()
      if (success) this.showToast(s(success))
      if (operation) this.onLibraryChanged()
    } catch (error) {
      if (!this.pageVisible) return
      if (dialog) {
        this.draftError = this.categoryMutationErrorMessage(error as Error)
      } else {
        if (operation) {
          this.categories = before
          try { this.acceptSnapshot(await host.read()) } catch (_readError) { this.categories = before }
        }
        if (!this.pageVisible) return
        if (this.ready) this.showToast(s(operation ? 'suwayomi_change_failed' : 'common_load_failed'))
        else this.status.fail('common_load_failed', () => this.loadHosted(), error as Error)
      }
    } finally {
      this.chrome.busy = false
    }
  }

  @Monitor('libraryRevision')
  private refreshCategories(): void {
    if (this.hosted) return
    // Keep the last consistent snapshot if folder associations cannot be read.
    let links: LocalFolderCategoryLink[]
    try {
      links = this.libraryPersistenceService?.databaseForEdits()?.localFolderCategoryLinks() ?? []
    } catch (error) {
      console.warn('[Library] step=folder_links_read_failed', error)
      this.showToast(s('library_category_management_unavailable'))
      return
    }
    this.categories = this.libraryStore === undefined ? [] : this.libraryStore.listCustomCategories()
    this.smartCategories = this.libraryStore === undefined ? [] : this.libraryStore.listSmartCategories()
    this.folderLinks = links
  }

  private linkForCategory(id: string): LocalFolderCategoryLink | undefined {
    return this.folderLinks.find(link => link.categoryId === id)
  }

  private async openFolderLink(category: CustomLibraryCategory, link: LocalFolderCategoryLink): Promise<void> {
    if (this.folderLinkDialogId >= 0 || this.folderLinkBusy) return
    if (category.isPrivate === true && !await this.verifyPrivacyChange()) return
    if (!this.pageVisible) return
    const request = ++this.folderLinkRequest
    this.folderLinkBusy = true
    this.folderNeedsAccess = false
    this.folderLinkMessage = s('library_folder_link_access_checking')
    const prompt = this.getUIContext().getPromptAction()
    let path = link.rootUri
    try { path = new fileUri.FileUri(path).path } catch (_error) {}
    try {
      const id = await prompt.openCustomDialog(komaCustomDialogOptions({ alignment: DialogAlignment.Center,
        builder: (): void => { this.FolderLinkDialog(category.name, link.rootUri, path, request) },
        onDidDisappear: (): void => { if (request === this.folderLinkRequest) this.resetFolderLinkDialog() },
      }))
      if (!this.pageVisible || request !== this.folderLinkRequest) {
        prompt.closeCustomDialog(id)
        return
      }
      this.folderLinkDialogId = id
      const access = await activateLocalLibraryFolderAccess(link.rootUri)
      if (request !== this.folderLinkRequest) return
      this.folderNeedsAccess = access.status !== 'activated' && access.status !== 'persisted'
      this.folderLinkMessage = s(this.folderNeedsAccess ? 'library_folder_link_access_required' : 'library_folder_link_access_ready')
    } catch (_error) {
      if (request === this.folderLinkRequest) this.folderLinkMessage = s('library_category_management_unavailable')
    } finally {
      if (request === this.folderLinkRequest) this.folderLinkBusy = false
    }
  }

  private resetFolderLinkDialog(): void {
    this.folderLinkRequest += 1
    this.folderLinkDialogId = -1
    this.folderLinkBusy = false
  }

  private closeFolderLinkDialog(): void {
    const id = this.folderLinkDialogId
    this.resetFolderLinkDialog()
    if (id < 0) return
    try {
      this.getUIContext().getPromptAction().closeCustomDialog(id)
    } catch (error) {
      console.warn('[Koma] closeCustomDialog failed', error)
    }
  }

  private async runFolderLinkAction(rootUri: string, request: number): Promise<void> {
    if (this.folderLinkBusy) return
    this.folderLinkBusy = true
    try {
      if (this.folderNeedsAccess) {
        const context = this.getUIContext().getHostContext() as common.UIAbilityContext
        const selected = (await pickFolderUris(context, 1))[0]
        if (request !== this.folderLinkRequest || selected === undefined) return
        if (localLibraryFolderRootKey(selected) !== localLibraryFolderRootKey(rootUri)) {
          this.folderLinkMessage = s('library_folder_link_pick_original')
          return
        }
        const access = await persistLocalLibraryFolderAccess(selected)
        if (request !== this.folderLinkRequest) return
        if (access.status !== 'activated' && access.status !== 'persisted') {
          this.folderLinkMessage = s('library_folder_link_access_required')
          return
        }
        this.folderNeedsAccess = false
      }
      this.folderLinkMessage = s('import_feedback_busy')
      const result = await this.onRescanLocalFolder(rootUri)
      if (request !== this.folderLinkRequest) return
      if (result?.status === 'updated' || result?.status === 'unchanged') {
        this.folderLinkMessage = result.status === 'updated' || result.rejectedEntryCount > 0 ?
          AppStrings.format('import_feedback_folder_rescan_done', result.addedCount, result.changedCount,
            result.metadataChangedCount, result.missingCount, result.rejectedEntryCount) :
          s('import_feedback_folder_rescan_unchanged')
      } else {
        this.folderNeedsAccess = result?.status === 'reselect_required'
        this.folderLinkMessage = s(this.folderNeedsAccess ? 'library_folder_link_access_required' : 'import_feedback_folder_unavailable')
      }
    } catch (_error) {
      if (request === this.folderLinkRequest) this.folderLinkMessage = s('import_feedback_folder_unavailable')
    } finally {
      if (request === this.folderLinkRequest) this.folderLinkBusy = false
    }
  }

  @Builder
  private FolderLinkContent(path: string, rootUri: string, request: number) {
    Column({ space: ThemeConstants.SPACE_SM }) {
      Text(path).width('100%').fontColor(ThemeConstants.TEXT_PRIMARY).wordBreak(WordBreak.BREAK_ALL)
      Text(this.folderLinkMessage).width('100%').fontColor(ThemeConstants.TEXT_SECONDARY)
      KomaDialogActionRow({
        busy: this.folderLinkBusy,
        confirmLabel: s(this.folderNeedsAccess ? 'library_folder_link_reauthorize' : 'library_folder_link_rescan'),
        confirm: (): void => { void this.runFolderLinkAction(rootUri, request) },
        cancel: (): void => { this.closeFolderLinkDialog() },
      })
    }.width('100%')
  }

  @Builder
  private FolderLinkDialog(name: string, rootUri: string, path: string, request: number) {
    CustomContentDialogV2({ primaryTitle: AppStrings.format('library_folder_link_title', name),
      contentBuilder: (): void => { this.FolderLinkContent(path, rootUri, request) } })
  }

  private showToast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast(komaToastOptions({ message: message }))
    } catch (_error) {
    }
  }

  private categoryMutationErrorMessage(error: Error): string {
    const message = error.message
    const allowedValidationMessages: string[] = [
      s('library_category_error_missing'),
      s('library_category_error_name_empty'),
      AppStrings.format('library_category_error_name_too_long', LIBRARY_CATEGORY_NAME_MAX_LENGTH),
      s('library_category_error_name_duplicate'),
    ]
    if (allowedValidationMessages.includes(message)) {
      return message
    }
    if (this.hosted) {
      if (message === s('library_category_save_failed') || message === s('suwayomi_category_read_failed')) {
        return message
      }
      return s('suwayomi_category_unconfirmed')
    }
    DiagnosticLogger.warn('library_category_management_page', 'mutation_failed', '[LibraryCategory] step=mutation_failed reason=category_persist')
    return s('library_category_save_failed')
  }

  @Monitor('chrome.createRequest')
  private onCreateRequested(): void {
    this.openCategoryDialog()
  }

  private openCategoryDialog(category?: CustomLibraryCategory): void {
    if (this.categoryDialogId >= 0 || this.categoryDialogOpening || this.chrome.busy) return
    this.categoryDialogOpening = true
    this.editingCategoryId = category?.id ?? ''
    this.draftName = category?.name ?? ''
    this.draftError = ''
    const prompt = this.getUIContext().getPromptAction()
    void prompt.openCustomDialog(komaCustomDialogOptions({
      builder: (): void => { this.CategoryDialog() },
      alignment: DialogAlignment.Center,
      autoCancel: true,
      onDidDisappear: (): void => { this.categoryDialogId = -1 },
    })).then((id: number): void => {
      this.categoryDialogId = id
      if (!this.pageVisible) this.closeCategoryDialog()
    }).catch((): void => {
      this.showToast(s('library_category_management_unavailable'))
    }).finally((): void => { this.categoryDialogOpening = false })
  }

  private closeCategoryDialog(): void {
    if (this.categoryDialogId < 0) return
    const id = this.categoryDialogId
    this.categoryDialogId = -1
    try {
      this.getUIContext().getPromptAction().closeCustomDialog(id)
    } catch (error) {
      console.warn('[Koma] closeCustomDialog failed', error)
    }
  }

  private saveCategoryDialog(): void {
    const host = this.hosted
    if (host) {
      const name = this.draftName.trim()
      const key = this.editingCategoryId
      if (name) void this.loadHosted(() => host.save(name, key), true,
        key ? 'library_category_renamed' : 'library_category_created')
      return
    }
    if (this.libraryStore === undefined || this.libraryPersistenceService === undefined) {
      this.draftError = s('library_category_management_unavailable')
      return
    }
    try {
      const creating = this.editingCategoryId.length === 0
      if (creating) {
        createCustomCategoryAndPersistLibraryStore(this.libraryStore, this.libraryPersistenceService, this.draftName)
      } else {
        renameCustomCategoryAndPersistLibraryStore(this.libraryStore, this.libraryPersistenceService,
          this.editingCategoryId, this.draftName)
      }
      this.closeCategoryDialog()
      this.refreshCategories()
      this.onLibraryChanged()
      this.showToast(s(creating ? 'library_category_created' : 'library_category_renamed'))
    } catch (error) {
      const e = error as Error
      this.draftError = this.categoryMutationErrorMessage(e)
    }
  }

  private confirmDelete(category: CustomLibraryCategory): void {
    this.getUIContext().showAlertDialog(komaAlertOptions({
      title: s('library_category_delete_title') + (this.hosted ? ' · ' + category.name : ''),
      message: this.hosted ? s('suwayomi_delete_category') : s('library_category_delete_message').replace('%s', category.name),
      autoCancel: true,
      primaryButton: {
        value: s('common_cancel'),
        action: () => {},
      },
      secondaryButton: {
        value: s('library_category_action_delete'),
        fontColor: $r('app.color.koma_danger'),
        action: () => {
          void this.deleteAfterPrivacyCheck(category.id)
        },
      },
    }))
  }

  private async verifyPrivacyChange(): Promise<boolean> {
    const result = await this.privacy.verify(this.getUIContext().getHostContext() as common.UIAbilityContext)
    const message = libraryPrivacyAuthMessage(result)
    if (message.length > 0 && this.pageVisible) this.showToast(message)
    return this.pageVisible && result === LibraryPrivacyAuthResult.SUCCESS
  }

  private async deleteAfterPrivacyCheck(id: string): Promise<void> {
    const host = this.hosted
    if (host) {
      await this.loadHosted(() => host.remove(id), false, 'library_category_deleted')
      return
    }
    const current = this.libraryStore?.listCustomCategories().find((item: CustomLibraryCategory): boolean => item.id === id)
    if (current?.isPrivate === true && !await this.verifyPrivacyChange()) return
    if (this.pageVisible) this.persistDelete(id)
  }

  private confirmPrivacyChange(category: CustomLibraryCategory): void {
    const enabled = category.isPrivate !== true
    const title = s(enabled ? 'library_privacy_set' : 'library_privacy_unset')
    this.getUIContext().showAlertDialog(komaAlertOptions({ title,
      message: enabled ? '' : s('library_privacy_disable_message'),
      primaryButton: { value: s('common_cancel'), action: () => {} },
      secondaryButton: { value: s('common_confirm'), action: () => { void this.persistPrivacyChange(category.id, enabled) } },
    }))
  }

  private async persistPrivacyChange(id: string, enabled: boolean): Promise<void> {
    if (!await this.verifyPrivacyChange()) return
    const store = this.libraryStore
    const persistence = this.libraryPersistenceService
    if (store === undefined || persistence === undefined) return
    try {
      if (setCustomCategoryPrivacyAndPersistLibraryStore(store, persistence, id, enabled)) {
        this.refreshCategories()
        this.onLibraryChanged()
      }
    } catch (error) {
      this.showToast(this.categoryMutationErrorMessage(error as Error))
    }
  }

  private persistDelete(categoryId: string): void {
    if (this.libraryStore === undefined || this.libraryPersistenceService === undefined) {
      this.showToast(s('library_category_management_unavailable'))
      return
    }
    try {
      if (deleteCustomCategoryAndPersistLibraryStore(this.libraryStore, this.libraryPersistenceService, categoryId)) {
        this.refreshCategories()
        this.onLibraryChanged(true)
        this.showToast(s('library_category_deleted'))
      }
    } catch (error) {
      const e = error as Error
      this.showToast(this.categoryMutationErrorMessage(e))
    }
  }

  private persistMove(from: number, to: number): void {
    const category = this.categories[from]
    const destination = this.categories[to]
    if (category === undefined || destination === undefined || from === to) return
    const host = this.hosted
    if (host) {
      if (this.chrome.busy) return
      // ArkUI expects a synchronous reorder from onMove. Restore the previous
      // order on failure, then reconcile against the actual server order.
      void this.loadHosted(() => host.move(category.id, destination.id))
      const next = this.categories.slice()
      next.splice(to, 0, next.splice(from, 1)[0])
      this.categories = next
      return
    }
    if (this.libraryStore === undefined || this.libraryPersistenceService === undefined) {
      this.showToast(s('library_category_management_unavailable'))
      return
    }
    try {
      if (moveCustomCategoryAndPersistLibraryStore(this.libraryStore, this.libraryPersistenceService, category.id, destination.id)) {
        this.refreshCategories()
        this.onLibraryChanged()
      }
    } catch (error) {
      this.refreshCategories()
      this.showToast(this.categoryMutationErrorMessage(error as Error))
    }
  }

  private smartCategoryIndex(categoryId: string): number {
    return this.smartCategories.findIndex((item: LibrarySmartCategory): boolean => item.id === categoryId)
  }

  private moveSmartByOffset(categoryId: string, offset: number): void {
    const index = this.smartCategoryIndex(categoryId)
    if (index < 0 || index + offset < 0 || index + offset >= this.smartCategories.length) return
    this.persistSmartMove(index, index + offset)
  }

  private persistSmartMove(from: number, to: number): void {
    const category = this.smartCategories[from]
    const destination = this.smartCategories[to]
    if (category === undefined || destination === undefined || from === to) return
    if (this.libraryStore === undefined || this.libraryPersistenceService === undefined) {
      this.showToast(s('library_category_management_unavailable'))
      return
    }
    try {
      if (moveSmartCategoryAndPersistLibraryStore(this.libraryStore, this.libraryPersistenceService, category.id, destination.id)) {
        this.refreshCategories()
        this.onLibraryChanged()
      }
    } catch (error) {
      this.refreshCategories()
      this.showToast(this.categoryMutationErrorMessage(error as Error))
    }
  }

  @Computed
  private get categoryUsageCounts(): Map<string, number> {
    // Category rows must not rescan the complete library once per row during
    // every build. Rebuild this projection only when the page refreshes its
    // categories or the shelf changes.
    void this.categories
    if (this.hosted) return this.counts
    return this.libraryStore?.listCategoryUsageCounts() ?? new Map<string, number>()
  }

  private categoryUsageCount(categoryId: string): number {
    return this.categoryUsageCounts.get(categoryId) ?? 0
  }

  @Builder
  private CategoryActionMenu(category: CustomLibraryCategory) {
    Menu() {
      if (this.linkForCategory(category.id) !== undefined) {
        MenuItem({ content: s('library_folder_link_info') }).onClick((): void => {
          const link = this.linkForCategory(category.id)
          if (link !== undefined) void this.openFolderLink(category, link)
        })
      }
      MenuItem({ content: s('library_category_action_rename') })
        .onClick((): void => { this.openCategoryDialog(category) })
      if (!this.hosted) {
        MenuItem({ content: s(category.isPrivate !== true ? 'library_privacy_set' : 'library_privacy_unset'),
          startIcon: $r('sys.symbol.lock') })
          .onClick((): void => { this.confirmPrivacyChange(category) })
      }
      MenuItem({ content: s('library_category_action_delete') })
        .contentFontColor(ThemeConstants.DANGER)
        .onClick((): void => { this.confirmDelete(category) })
    }
  }

  @Builder
  private CategoryActions(category: CustomLibraryCategory) {
    Row({ space: ThemeConstants.SPACE_SM }) {
      Button({ type: ButtonType.Circle, stateEffect: true }) {
        SymbolGlyph($r('sys.symbol.ellipsis_circle'))
          .fontSize(SMART_CATEGORY_ACTION_GLYPH_SIZE)
          .fontColor([ThemeConstants.TEXT_SECONDARY])
      }
      .id('library-category-actions-' + category.id)
      .enabled(!this.chrome.busy)
      .width(40)
      .height(40)
      .backgroundColor(Color.Transparent)
      .accessibilityText(s('common_more_actions'))
      .bindMenu(this.CategoryActionMenu(category), komaMenuOptions({ placement: Placement.BottomRight }))

      if (this.categories.length > 1) {
        SymbolGlyph($r('sys.symbol.line_3_horizontal'))
          .fontSize(20)
          .fontColor([ThemeConstants.TEXT_SECONDARY])
          .accessibilityText(s('library_category_drag_to_sort'))
      }
    }
  }

  @Builder
  private CategoryDialog() {
    KomaTextInputDialog({
      title: s(this.editingCategoryId.length === 0 ? 'library_category_create_section' : 'library_category_action_rename'),
      label: s('library_category_name_label'),
      placeholder: this.hosted ? s('library_category_name_label') : AppStrings.format('library_category_name_placeholder', LIBRARY_CATEGORY_NAME_MAX_LENGTH),
      value: this.draftName,
      error: this.draftError,
      confirmLabel: s(this.editingCategoryId.length === 0 ? 'library_category_action_create' : 'common_save'),
      busy: this.chrome.busy,
      confirmEnabled: this.draftName.trim().length > 0 && !this.chrome.busy,
      change: (value: string): void => {
        this.draftName = value
        this.draftError = ''
      },
      confirm: (): void => { this.saveCategoryDialog() },
      cancel: (): void => { this.closeCategoryDialog() },
    })
  }

  @Builder
  private CategoryRow(category: CustomLibraryCategory) {
    ConciseListRow({
      title: category.name,
      wrapTitle: true,
      leadingIcon: category.isPrivate === true ? $r('sys.symbol.lock') : undefined,
      subtitle: this.categorySubtitle(category),
      showChevron: false,
      surfaceRadius: ThemeConstants.GROUPED_LIST_INNER_RADIUS,
      suffixBuilderParam: (): void => { this.CategoryActions(category) },
    })
  }

  private categorySubtitle(category: CustomLibraryCategory): string {
    if (category.isPrivate === true && this.privacy.visibleCategoryId !== category.id) return ''
    if (this.hosted && !this.categoryUsageCounts.has(category.id)) return ''
    const count = AppStrings.format('library_count_books', this.categoryUsageCount(category.id))
    return this.linkForCategory(category.id) === undefined ? count : AppStrings.format('library_folder_link_subtitle', count)
  }

  private isFirstCategory(category: CustomLibraryCategory): boolean {
    return this.categories[0]?.id === category.id
  }

  private isLastCategory(category: CustomLibraryCategory): boolean {
    return this.categories[this.categories.length - 1]?.id === category.id
  }

  private isFirstSmartCategory(category: LibrarySmartCategory): boolean {
    return this.smartCategories[0]?.id === category.id
  }

  @Builder
  private SmartCategoryActionMenu(group: LibrarySmartCategory) {
    Menu() {
      MenuItem({ content: s('library_smart_edit') })
        .onClick((): void => { this.smartCategoryEditor.openEdit(group) })
      MenuItem({ content: s('library_category_action_move_up') })
        .enabled(this.smartCategoryIndex(group.id) > 0)
        .onClick((): void => { this.moveSmartByOffset(group.id, -1) })
      MenuItem({ content: s('library_category_action_move_down') })
        .enabled(this.smartCategoryIndex(group.id) >= 0 && this.smartCategoryIndex(group.id) < this.smartCategories.length - 1)
        .onClick((): void => { this.moveSmartByOffset(group.id, 1) })
      MenuItem({ content: s('common_delete') })
        .contentFontColor(ThemeConstants.DANGER)
        .onClick((): void => { this.smartCategoryEditor.requestDelete(group) })
    }
  }

  @Builder
  private SmartCategoryActions(group: LibrarySmartCategory) {
    Row({ space: ThemeConstants.SPACE_SM }) {
      Button({ type: ButtonType.Circle, stateEffect: true }) {
        SymbolGlyph($r('sys.symbol.ellipsis_circle')).fontSize(20).fontColor([ThemeConstants.TEXT_SECONDARY])
      }
      .id('library-smart-category-actions-' + group.id)
      .width(ThemeConstants.BUTTON_HEIGHT)
      .height(ThemeConstants.BUTTON_HEIGHT)
      .backgroundColor(Color.Transparent)
      .accessibilityText(s('common_more_actions'))
      .bindMenu(this.SmartCategoryActionMenu(group), komaMenuOptions({ placement: Placement.BottomRight }))

      if (this.smartCategories.length > 1) {
        SymbolGlyph($r('sys.symbol.line_3_horizontal'))
          .fontSize(SMART_CATEGORY_ACTION_GLYPH_SIZE)
          .fontColor([ThemeConstants.TEXT_SECONDARY])
          .accessibilityText(s('library_category_drag_to_sort'))
      }
    }
  }

  @Builder
  private SmartCategoryRow(group: LibrarySmartCategory) {
    ConciseListRow({
      title: group.name,
      wrapTitle: true,
      subtitle: AppStrings.format('library_smart_rules_count', group.filters.length),
      showChevron: false,
      surfaceRadius: ThemeConstants.GROUPED_LIST_INNER_RADIUS,
      suffixBuilderParam: (): void => { this.SmartCategoryActions(group) },
    })
  }

  aboutToAppear(): void {
    this.pageVisible = true
    if (this.hosted) {
      const preview = this.hosted.preview()
      if (preview) this.acceptSnapshot(preview)
      void this.loadHosted()
    } else this.refreshCategories()
  }

  aboutToDisappear(): void {
    this.closeFolderLinkDialog()
    this.pageVisible = false
    this.closeCategoryDialog()
  }

  @Builder
  private ManualRows() {
    if (this.categories.length === 0) {
      ListItem() {
        GroupedListSection({ inModal: this.inModal }) {
          ConciseListRow({ title: s('library_category_empty_title'), showChevron: false })
        }
      }
    } else {
      // Native onMove needs direct ListItem children. Keep keys stable across a drag.
      // Rebuild the row and its bound menu when the name or privacy changes.
      ForEach(this.categories, (category: CustomLibraryCategory) => {
        ListItem() {
          Column() {
            this.CategoryRow(category)
            if (!this.isLastCategory(category)) ListDivider()
          }
          .padding({ left: ThemeConstants.LIST_SECTION_INSET, right: ThemeConstants.LIST_SECTION_INSET,
            top: this.isFirstCategory(category) ? ThemeConstants.LIST_SECTION_INSET : 0,
            bottom: this.isLastCategory(category) ? ThemeConstants.LIST_SECTION_INSET : 0 })
        }
        .backgroundColor(this.inModal ? komaModalCardSurface() : ThemeConstants.CARD)
        .borderRadius({
          topLeft: this.isFirstCategory(category) ? ThemeConstants.RADIUS_CARD : 0,
          topRight: this.isFirstCategory(category) ? ThemeConstants.RADIUS_CARD : 0,
          bottomLeft: this.isLastCategory(category) ? ThemeConstants.RADIUS_CARD : 0,
          bottomRight: this.isLastCategory(category) ? ThemeConstants.RADIUS_CARD : 0,
        })
      }, (category: CustomLibraryCategory): string => category.id + ':' + category.name + ':' +
        (category.isPrivate === true ? 'private' : 'public'))
        .onMove((from: number, to: number): void => { this.persistMove(from, to) })
    }
  }

  build() {
    if (this.hosted) {
      PullRefreshListScaffold({ scroller: this.chrome.scroller, listSpace: 0, onRefresh: (): Promise<void> => this.loadHosted() }) {
        if (this.ready) {
          this.ManualRows()
        } else {
          ListItem() {
            PrivateLibraryState({ inline: true, loading: !this.status.failure, failure: this.status.failure,
              icon: $r('sys.symbol.folder'), onRetry: (): void => { void this.status.retry() } })
          }
        }
      }
    } else {
      Column() {
        SecondaryListScaffold({
          inModal: this.inModal,
          listSpace: 0,
          bottomPadding: ThemeConstants.SPACE_XL,
        }) {
          this.ManualRows()
          ListItem() {
            SectionHeader({ title: s('library_smart_title') })
          }
          .margin({ top: ThemeConstants.SPACE_LG, bottom: ThemeConstants.SPACE_XS })
          if (this.smartCategories.length > 0) {
            // Keep drag keys free of sortOrder/updatedAt so reordering does not recreate rows mid-gesture.
            ForEach(this.smartCategories, (group: LibrarySmartCategory) => {
              ListItem() {
                Column() {
                  this.SmartCategoryRow(group)
                  ListDivider()
                }
                .padding({ left: ThemeConstants.LIST_SECTION_INSET, right: ThemeConstants.LIST_SECTION_INSET,
                  top: this.isFirstSmartCategory(group) ? ThemeConstants.LIST_SECTION_INSET : 0 })
              }
              .backgroundColor(this.inModal ? komaModalCardSurface() : ThemeConstants.CARD)
              .borderRadius({
                topLeft: this.isFirstSmartCategory(group) ? ThemeConstants.RADIUS_CARD : 0,
                topRight: this.isFirstSmartCategory(group) ? ThemeConstants.RADIUS_CARD : 0,
                bottomLeft: 0,
                bottomRight: 0,
              })
            }, (group: LibrarySmartCategory): string => group.id + ':' + group.name + ':' + JSON.stringify(group.filters))
              .onMove((from: number, to: number): void => { this.persistSmartMove(from, to) })
          }
          ListItem() {
            Column() {
              ConciseListRow({
                title: s('library_smart_create'),
                leadingIcon: $r('sys.symbol.plus'),
                surfaceRadius: ThemeConstants.GROUPED_LIST_INNER_RADIUS,
                action: (): void => { this.smartCategoryEditor.openCreate() },
              })
            }
            .padding({ left: ThemeConstants.LIST_SECTION_INSET, right: ThemeConstants.LIST_SECTION_INSET,
              top: this.smartCategories.length === 0 ? ThemeConstants.LIST_SECTION_INSET : 0,
              bottom: ThemeConstants.LIST_SECTION_INSET })
          }
          .backgroundColor(this.inModal ? komaModalCardSurface() : ThemeConstants.CARD)
          .borderRadius({
            topLeft: this.smartCategories.length === 0 ? ThemeConstants.RADIUS_CARD : 0,
            topRight: this.smartCategories.length === 0 ? ThemeConstants.RADIUS_CARD : 0,
            bottomLeft: ThemeConstants.RADIUS_CARD,
            bottomRight: ThemeConstants.RADIUS_CARD,
          })
        }
        LibrarySmartCategorySection({
          controller: this.smartCategoryEditor,
          libraryStore: this.libraryStore,
          persistence: this.libraryPersistenceService,
          onChanged: (): void => {
            this.refreshCategories()
            this.onLibraryChanged()
          },
        })
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.inModal ? Color.Transparent : ThemeConstants.BG_SUB)
    }
  }
}
