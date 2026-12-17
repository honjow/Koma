import { KomaTextInputDialog } from '../components/ui/KomaTextInputDialog'
import { komaCustomDialogOptions } from '../theme/KomaPopupOptions'
import { privateLibraryFailureMessage } from '../model/PrivateLibraryFeedback'
import { serverRepositoryLabel } from '../model/SuwayomiExtensions'
import { sameSuwayomiStore, SuwayomiExtensionStore, validSuwayomiStoreUrl } from '../remote/SuwayomiModels'
import { PrivateLibraryState, PrivateLibraryStatus } from '../components/PrivateLibraryState'
import { PullRefreshListScaffold } from '../components/PullRefreshListScaffold'
import { SubscriptionRow } from '../components/SubscriptionRow'
import { GroupedListSection, ListDivider } from '../components/ui/GroupedListSection'
import { pasteboard } from '@kit.BasicServicesKit'
import { KomaMenuController, KomaMenuGroup } from '../components/ui/KomaMenuController'
import { AppStrings } from '../i18n/AppStrings'
import { SuwayomiClient } from '../remote/SuwayomiClient'
import { SuwayomiVisibility } from '../state/SuwayomiNavigation'
import { komaAlertOptions, komaToastOptions } from '../theme/KomaPopupOptions'
import { ThemeConstants } from '../theme/ThemeConstants'

function s(key: string): string {
  return AppStrings.get(key)
}

@ComponentV2
export struct SuwayomiManagement {
  @Require @Param routeVisibility: SuwayomiVisibility
  @Require @Param client: SuwayomiClient
  @Local private status: PrivateLibraryStatus = new PrivateLibraryStatus('Suwayomi')
  @Local private ready: boolean = false
  @Local private stores: SuwayomiExtensionStore[] = []
  @Local private draft: string = ''
  @Local private draftError: string = ''
  @Local private saving: boolean = false
  private readonly menu = new KomaMenuController()
  private live: boolean = false
  private submitted: string = ''
  private acceptedUrl: string = ''
  private editingUrl?: string
  private dialog: number = -1
  private dialogOpening: boolean = false

  aboutToAppear(): void {
    this.live = true
    if (this.client.knownStores) {
      this.stores = this.client.knownStores
      this.ready = true
    }
    void this.reload()
  }

  aboutToDisappear(): void {
    this.live = false
    this.menu.close()
    this.closeDialog()
  }

  @Monitor('routeVisibility.actionId')
  private onRequest(): void {
    if (this.routeVisibility.shown && this.routeVisibility.action === 'create') this.edit()
  }

  private async read(): Promise<void> {
    const rows = await this.client.extensionStores()
    if (!this.live) return
    this.stores = rows
    this.ready = true
    this.status.failure = undefined
  }

  // A missing mutation reply is ambiguous. Retry always reads before offering another change.
  private async reload(remove?: string): Promise<void> {
    if (this.routeVisibility.busy || !this.live) return
    this.menu.close()
    let sent = false
    this.routeVisibility.busy = true
    try {
      await this.read()
      if (remove && this.live && this.routeVisibility.shown && this.hasUrl(remove)) {
        // Even when a response is lost, the next action is always a read.
        // A successful reply also needs to match the actual repository list.
        sent = true
        try { await this.client.changeStore(remove, false) } catch (_error) {}
        if (!this.live) return
        await this.read()
        if (!this.live) return
        if (this.hasUrl(remove)) {
          this.status.fail('suwayomi_stores', () => this.reload(), undefined, 'suwayomi_store_remove_failed')
          return
        }
      }
    } catch (error) {
      if (this.live) {
        this.status.fail(sent ? 'suwayomi_change_failed' : 'common_load_failed', () => this.reload(), error as Error)
      }
    } finally {
      if (this.live) this.routeVisibility.busy = false
    }
  }

  private toast(key: string): void {
    try {
      this.getUIContext().getPromptAction().showToast(komaToastOptions({ message: s(key) }))
    } catch (_error) {}
  }

  private confirm(title: string, message: string, action: () => void, destructive: boolean = true): void {
    this.getUIContext().showAlertDialog(komaAlertOptions({ title, message, autoCancel: true,
      primaryButton: { value: s('common_cancel'), action: () => {} },
      secondaryButton: { value: s('common_confirm'), fontColor: destructive ? ThemeConstants.DANGER : ThemeConstants.BRAND_PRIMARY,
        action } }))
  }

  private edit(url?: string): void {
    // Like the subscription editor, creation accepts a draft even if the
    // first list request failed. saveStore must still read before writing.
    if (this.dialogOpening || this.dialog >= 0 || this.saving || this.routeVisibility.busy) return
    this.submitted = ''
    this.acceptedUrl = ''
    this.editingUrl = url
    this.draft = url ?? ''
    this.draftError = ''
    this.dialogOpening = true
    const prompt = this.getUIContext().getPromptAction()
    void prompt.openCustomDialog(komaCustomDialogOptions({
      builder: (): void => { this.Editor() }, alignment: DialogAlignment.Center, autoCancel: true,
      onDidDisappear: (): void => { this.dialog = -1 },
    })).then((id: number): void => {
      this.dialog = id
      if (!this.live) this.closeDialog()
    }).catch((): void => { this.toast('common_load_failed') })
      .finally((): void => { this.dialogOpening = false })
  }

  private closeDialog(): void {
    if (this.dialog < 0) return
    const id = this.dialog
    this.dialog = -1
    try { this.getUIContext().getPromptAction().closeCustomDialog(id) } catch (_error) {}
  }

  private hasUrl(url: string): boolean {
    const address = this.submitted === url && this.acceptedUrl ? this.acceptedUrl : this.client.storeAddress(url)
    return this.stores.some((row: SuwayomiExtensionStore): boolean => sameSuwayomiStore(row.indexUrl, address))
  }

  // A descriptor can redirect the server to a different index. If the add
  // receipt was lost, a new, unrelated-looking URL is not proof of either
  // failure or success. Recheck on retry without adding twice or deleting
  // the original URL. A changed draft starts a new, separately checked add.
  private unresolvedAdd(url: string): boolean {
    return this.client.unresolvedStoreAdd(url)
  }

  private async saveStore(url: string): Promise<boolean> {
    if (!validSuwayomiStoreUrl(url)) {
      this.draftError = s('source_pkg_reason_invalid_url')
      return false
    }
    const before = this.editingUrl
    if (before && sameSuwayomiStore(url, before)) return true
    // Read before writing, including retries after a lost reply. If this
    // lookup fails we know the current attempt sent no mutation.
    try {
      await this.read()
    } catch (error) {
      if (this.live) this.draftError = s('suwayomi_store_read_failed') + ' · ' +
        privateLibraryFailureMessage(error as Error, 'Suwayomi')
      return false
    }
    if (!this.live || !this.routeVisibility.shown) return false
    if (this.unresolvedAdd(url)) {
      this.draftError = s('suwayomi_store_unconfirmed')
      return false
    }
    if (this.hasUrl(url) && url !== this.submitted) {
      this.draftError = s('suwayomi_store_duplicate')
      return false
    }
    // This API has add/remove only. Never remove the previous repository until
    // the replacement has been confirmed. Unrelated subscriptions stay untouched.
    if (!this.hasUrl(url)) {
      this.submitted = url
      this.acceptedUrl = ''
      const accepted = await this.client.changeStore(url, true)
      // The returned URL, not the display name, identifies a canonical
      // repository. Never use a different existing one as the replacement.
      if (this.hasUrl(accepted) && !sameSuwayomiStore(url, accepted)) {
        this.submitted = ''
        this.draftError = s('suwayomi_store_duplicate')
        return false
      }
      this.acceptedUrl = accepted
      await this.read()
    }
    if (!this.live || !this.hasUrl(url)) return false
    if (before && sameSuwayomiStore(before, this.acceptedUrl)) return true
    if (before && this.hasUrl(before)) {
      if (!this.routeVisibility.shown) return false
      await this.client.changeStore(before, false)
      await this.read()
    }
    return this.hasUrl(url) && (!before || !this.hasUrl(before))
  }

  // A successful read distinguishes an absent repository from an edit
  // that added the replacement but failed to remove the previous URL.
  private storeResultError(value: string): string {
    if (this.unresolvedAdd(value)) return s('suwayomi_store_unconfirmed')
    if (this.hasUrl(value)) return s('suwayomi_store_partial')
    // A complete read has ruled out this add. If another client later
    // adds the same index, it is a duplicate, not our unfinished edit.
    // Keep the draft, but do not let retry remove the old repository.
    if (this.submitted === value) {
      this.submitted = ''
      this.acceptedUrl = ''
    }
    return s('suwayomi_store_add_failed')
  }

  private async save(): Promise<void> {
    const value = this.draft.trim()
    if (!value || this.saving || this.routeVisibility.busy || !this.live) return
    this.saving = true
    this.routeVisibility.busy = true
    this.draftError = ''
    try {
      const confirmed = await this.saveStore(value)
      if (!this.live) return
      if (confirmed) this.closeDialog()
      else if (!this.draftError) this.draftError = this.storeResultError(value)
    } catch (_error) {
      if (!this.live) return
      try {
        await this.read()
        if (!this.live) return
        const saved = this.hasUrl(value) && (!this.editingUrl || !this.hasUrl(this.editingUrl))
        if (saved) this.closeDialog()
        else this.draftError = this.storeResultError(value)
      } catch (_readError) {
        // Keep the draft. A subsequent Save first checks whether the server
        // already added the requested URL or removed the old one.
        if (this.live) this.draftError = s('suwayomi_store_unconfirmed')
      }
    } finally {
      if (this.live) {
        this.routeVisibility.busy = false
        this.saving = false
      }
    }
  }

  private copy(url: string): void {
    void pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, url))
      .then((): void => { this.toast('source_subscription_copied') })
      .catch((): void => { this.toast('source_subscription_copy_failed') })
  }

  private storeMenu(row: SuwayomiExtensionStore, index: number): void {
    const groups: KomaMenuGroup[] = [{ id: 'edit', items: [
      { label: s('source_subscription_edit'), action: (): void => { this.edit(row.indexUrl) } },
      { label: s('source_subscription_copy'), action: (): void => { this.copy(row.indexUrl) } }
    ] }, { id: 'remove', items: [
      { label: s('source_subscription_remove'), action: (): void => {
        this.confirm(s('source_subscription_remove') + ' · ' + (serverRepositoryLabel(row).title || s('suwayomi_stores')),
          s('suwayomi_store_remove'), (): void => { void this.reload(row.indexUrl) })
      } }
    ] }]
    this.menu.open(this.getUIContext(), 'server-store-' + index, () => groups, () => this.toast('common_load_failed'))
  }

  @Builder
  private Editor() {
    KomaTextInputDialog({
      title: s(this.editingUrl ? 'source_subscription_edit' : 'suwayomi_store_add'),
      label: s('source_pkg_index_url_label'), placeholder: s('suwayomi_store_placeholder'),
      value: this.draft, error: this.draftError, busy: this.saving,
      confirmLabel: s(this.editingUrl ? 'common_save' : 'source_pkg_add_subscription'),
      confirmEnabled: this.draft.trim().length > 0 && !this.saving,
      change: (value: string): void => { this.draft = value; this.draftError = '' },
      confirm: (): void => { void this.save() },
      cancel: (): void => { this.closeDialog() },
    })
  }

  @Builder
  private Stores() {
    ListItem() {
      GroupedListSection({ title: s('suwayomi_stores') }) {
        ForEach(this.stores, (row: SuwayomiExtensionStore, index: number) => {
          SubscriptionRow({ title: serverRepositoryLabel(row).title || s('suwayomi_stores'),
            anchor: 'server-store-' + index, busy: this.routeVisibility.busy,
            subtitle: serverRepositoryLabel(row).subtitle,
            edit: (): void => { this.edit(row.indexUrl) }, more: (): void => { this.storeMenu(row, index) } })
          if (index !== this.stores.length - 1) ListDivider()
        }, (row: SuwayomiExtensionStore, index: number): string => index + ':' + row.name + ':' + row.indexUrl)
      }
    }
  }

  build() {
    PullRefreshListScaffold({ scroller: this.routeVisibility.catalog.scroller, listSpace: 0, onRefresh: (): Promise<void> => this.reload() }) {
      if (this.status.failure || !this.ready) {
        ListItem() {
          PrivateLibraryState({ inline: true, loading: !this.status.failure, failure: this.status.failure,
            onRetry: (): void => { void this.status.retry() } })
        }
      }
      if (this.ready && (!this.status.failure || this.stores.length > 0)) {
        if (this.stores.length === 0) {
          ListItem() {
            PrivateLibraryState({ inline: true, icon: $r('sys.symbol.link'),
              title: s('suwayomi_stores_empty'),
              emptyActionLabel: s('suwayomi_store_add'),
              onEmptyAction: (): void => { this.edit() } })
          }
        } else {
          this.Stores()
        }
      }
    }
  }
}
