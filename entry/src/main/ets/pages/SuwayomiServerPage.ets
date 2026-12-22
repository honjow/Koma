import { SuwayomiShelf } from '../model/SuwayomiShelf'
import { komaAlertOptions, komaToastOptions } from '../theme/KomaPopupOptions'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { common } from '@kit.AbilityKit'
import { SecondaryListScaffold } from '../components/SecondaryListScaffold'
import { GroupedListSection, ListDivider } from '../components/ui/GroupedListSection'
import { KomaActionButton } from '../components/ui/KomaActionButton'
import { KomaFormTextField } from '../components/ui/KomaFormTextField'
import { openKomaBlockingLoading } from '../components/ui/KomaBlockingLoading'
import { KomaMenuListRow } from '../components/ui/KomaMenuListRow'
import { RemoteServerStore, remoteServerDraftErrorKey } from '../model/RemoteServerStore'
import { privateLibraryDiagnostic, privateLibraryFailureMessage, privateLibraryFormFailed } from '../model/PrivateLibraryFeedback'
import { SuwayomiAuth, SuwayomiRecord, normalizeSuwayomiUrl } from '../remote/SuwayomiModels'
import { SuwayomiSync } from '../model/SuwayomiSync'
import { ThemeConstants } from '../theme/ThemeConstants'
import { AppStrings } from '../i18n/AppStrings'
import { connectLanguageState, LanguageState } from '../state/LanguageState'

function s(name: string): string {
  return AppStrings.get(name)
}

@ComponentV2
export struct SuwayomiServerPage {
  @Param inModal: boolean = false
  @Provider('koma.modal.groupedCards') private modalGroupedCards: boolean = false
  @Local private languageState: LanguageState = connectLanguageState()
  @Local private baseUrl: string = ''
  @Local private authMenuOpen: boolean = false
  @Local private authKind: SuwayomiAuth = 'basic'
  @Local private username: string = ''
  @Local private password: string = ''
  @Local private testing: boolean = false
  @Local private loading: boolean = true
  @Local private removing: boolean = false
  @Local private hasSavedConfig: boolean = false
  @Local private savedBase: string = ''
  @Local private savedAuth: SuwayomiAuth = 'none'
  @Local private statusKey: string = ''
  @Local private statusArgs: string[] = []

  private store(): RemoteServerStore {
    return new RemoteServerStore(this.getUIContext().getHostContext() as common.UIAbilityContext)
  }

  aboutToAppear(): void {
    this.modalGroupedCards = this.inModal
    this.loadSaved()
  }

  @Computed
  private get hasSavedCredential(): boolean {
    return this.savedAuth !== 'none' && this.savedAuth === this.authKind &&
      normalizeSuwayomiUrl(this.baseUrl) === this.savedBase
  }

  private async loadSaved(): Promise<void> {
    try {
      const store = this.store()
      this.hasSavedConfig = await store.hasSavedConfiguration('suwayomi')
      const saved = await store.loadSuwayomi()
      if (!saved) {
        if (this.hasSavedConfig) this.setStatus('server_status_load_failed')
        return
      }
      this.baseUrl = saved.server.baseUrl
      this.authKind = saved.server.authKind
      if (saved.credential) {
        this.savedBase = this.baseUrl
        this.savedAuth = this.authKind
      } else if (this.authKind !== 'none') this.setStatus('server_error_reenter_credentials')
    } catch (_error) {
      this.setStatus('server_status_load_failed')
    } finally {
      this.loading = false
    }
  }

  private formBusy(): boolean {
    return this.loading || this.testing || this.removing
  }

  private draftEdited(): void {
    this.setStatus('')
  }

  private async saveAndTest(): Promise<void> {
    if (this.formBusy()) return
    this.getUIContext().getFocusController().clearFocus()
    this.testing = true
    const closeLoading = await openKomaBlockingLoading(this.getUIContext(), s('server_status_testing'))
    try {
      const store = this.store()
      let record: SuwayomiRecord
      try {
        record = await store.saveSuwayomi(this.baseUrl, this.authKind, this.username, this.password)
      } catch (error) {
        this.setStatus(remoteServerDraftErrorKey(error as Object) || 'server_status_save_failed')
        return
      }
      try {
        const client = store.createSuwayomiClient(record)
        const revision = client.libraryRevision
        const categories = await client.categories()
        const batch = await client.shelfBatch(0)
        // A successful connection warms the same session the shelf will use.
        // Never block this form on hydrating the user's entire library.
        const context = this.getUIContext().getHostContext() as common.UIAbilityContext
        void SuwayomiShelf.forSession(client, context).refresh(true, { revision, categories, batch }).catch((error: Error): void => {
          DiagnosticLogger.warn('suwayomi', 'prepare_shelf', privateLibraryDiagnostic(error))
        })
        this.setStatus('suwayomi_connected', [String(categories.length)])
        this.showToast(this.statusText())
        void new SuwayomiSync(this.getUIContext().getHostContext() as common.UIAbilityContext).sendPending()
      } catch (error) {
        this.setStatus('suwayomi_connection_failed', [privateLibraryFailureMessage(error as Error, 'Suwayomi')])
        DiagnosticLogger.error('suwayomi', 'test_failed', privateLibraryDiagnostic(error as Error))
      } finally {
        // Inserting the saved-login hint during the request moves the pressed
        // button. Publish it once, together with the result and Remove action.
        this.savedBase = record.server.baseUrl
        this.savedAuth = record.server.authKind
        this.username = ''
        this.password = ''
        this.hasSavedConfig = true
      }
    } finally {
      closeLoading()
      this.testing = false
    }
  }

  private async clearServer(): Promise<void> {
    if (this.formBusy() || !this.hasSavedConfig) return
    this.removing = true
    const closeLoading = await openKomaBlockingLoading(this.getUIContext(), s('server_status_removing'))
    try {
      await this.store().clearSuwayomi()
      this.baseUrl = ''
      this.username = ''
      this.password = ''
      this.hasSavedConfig = false
      this.savedBase = ''
      this.savedAuth = 'none'
      this.setStatus('suwayomi_removed')
      this.showToast(this.statusText())
    } catch (_error) {
      this.setStatus('server_status_remove_failed')
    } finally {
      closeLoading()
      this.removing = false
    }
  }

  private setStatus(key: string, args: string[] = []): void {
    this.statusKey = key
    this.statusArgs = args
  }

  private statusText(): string {
    if (this.statusKey.length === 0) {
      return ''
    }
    let message = s(this.statusKey)
    this.statusArgs.forEach((arg: string) => {
      message = message.replace('%s', arg)
    })
    return message
  }

  private showToast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast(komaToastOptions({ message }))
    } catch (_err) {
    }
  }

  private authLabel(kind: SuwayomiAuth): string {
    if (kind === 'simple') return s('suwayomi_simple')
    if (kind === 'login') return s('suwayomi_login')
    return s(kind === 'basic' ? 'komga_auth_basic' : 'komga_auth_none')
  }

  private serverMode(kind: SuwayomiAuth): string {
    if (kind === 'simple') return 'SIMPLE_LOGIN'
    if (kind === 'login') return 'UI_LOGIN'
    return kind === 'basic' ? 'BASIC_AUTH' : 'NONE'
  }

  @Builder
  private AuthMenu() {
    Menu() {
      ForEach(['basic', 'login', 'simple', 'none'], (kind: SuwayomiAuth) => {
        MenuItem({ content: this.authLabel(kind) + ' · ' + this.serverMode(kind) })
          .selected(this.authKind === kind)
          .selectIcon(true)
          .onClick((): void => {
            this.authMenuOpen = false
            if (this.formBusy() || this.authKind === kind) return
            this.authKind = kind
            this.draftEdited()
          })
      })
    }
  }

  @Builder
  private FormCard() {
    GroupedListSection() {
      Column() {
        KomaFormTextField({ label: s('common_server_url'), placeholder: 'https://suwayomi.example.org', value: this.baseUrl, change: (value: string) => {
          if (!this.formBusy() && value !== this.baseUrl) {
            this.baseUrl = value
            this.draftEdited()
          }
        } })
      }.width('100%').padding(ThemeConstants.SPACE_LG)
      ListDivider()
      KomaMenuListRow({
        title: s('suwayomi_authentication'), subtitle: this.serverMode(this.authKind),
        trailingText: this.authLabel(this.authKind), trailingDropdown: true, showChevron: false,
        isMenuOpen: this.authMenuOpen,
        action: (): void => {
          this.getUIContext().getFocusController().clearFocus()
          if (!this.formBusy()) this.authMenuOpen = !this.authMenuOpen
        },
        onDismiss: (): void => { this.authMenuOpen = false },
        menuBuilderParam: (): void => { this.AuthMenu() },
      })
      if (this.authKind !== 'none') {
        ListDivider()
        Column({ space: ThemeConstants.SPACE_LG }) {
          KomaFormTextField({ label: s('common_username'), isUsername: true, placeholder: this.hasSavedCredential ? s('server_saved_credential_placeholder') : s('common_username'), value: this.username, change: (value: string) => {
            if (!this.formBusy() && value !== this.username) {
              this.username = value
              this.draftEdited()
            }
          } })
          KomaFormTextField({ label: s('common_password'), placeholder: this.hasSavedCredential ? s('server_saved_credential_placeholder') : s('common_password'), value: this.password, isPassword: true, change: (value: string) => {
            if (!this.formBusy() && value !== this.password) {
              this.password = value
              this.draftEdited()
            }
          } })
          if (this.hasSavedCredential) {
            Text(s('server_saved_credentials_hint'))
              .width('100%')
              .fontSize(ThemeConstants.FONT_SIZE_META)
              .lineHeight(ThemeConstants.LINE_HEIGHT_BODY)
              .fontColor(ThemeConstants.TEXT_SECONDARY)
          }
        }.width('100%').padding(ThemeConstants.SPACE_LG)
      }
    }
  }

  @Builder
  private FormActions() {
    Column({ space: ThemeConstants.SPACE_MD }) {
      Stack({ alignContent: Alignment.End }) {
        KomaActionButton({
          label: s('server_action_save_and_test'),
          kind: 'primary',
          fullWidth: true,
          isEnabled: !this.loading && !this.removing,
          action: (): void => { void this.saveAndTest() },
        })
        if (this.testing) {
          LoadingProgress()
            .width(ThemeConstants.FONT_SIZE_BODY)
            .height(ThemeConstants.FONT_SIZE_BODY)
            .color(Color.White)
            .margin({ right: ThemeConstants.SPACE_LG })
            .accessibilityText(s('server_status_testing'))
        }
      }.width('100%')

      // Keep the last result and the form mounted throughout a repeat test.
      // Disabling every native field and button swaps their renderers twice.
      if (this.statusText().length > 0) {
        Text(this.statusText())
          .width('100%')
          .textAlign(privateLibraryFormFailed(this.statusKey) ? TextAlign.Center : TextAlign.Start)
          .fontSize(ThemeConstants.FONT_SIZE_META)
          .lineHeight(ThemeConstants.LINE_HEIGHT_BODY)
          .fontColor(ThemeConstants.TEXT_SECONDARY)
      }

      if (this.hasSavedConfig) {
        KomaActionButton({
          label: s('server_action_remove_config'),
          isEnabled: !this.loading && !this.removing,
          kind: 'ghost',
          fullWidth: true,
          accentColor: ThemeConstants.DANGER,
          controlHeight: ThemeConstants.ACTION_CHIP_HEIGHT,
          action: () => {
            if (this.formBusy()) return
            this.getUIContext().showAlertDialog(komaAlertOptions({
              title: s('server_action_remove_config'), message: s('suwayomi_clear_config'), autoCancel: true,
              primaryButton: { value: s('common_cancel'), action: (): void => {} },
              secondaryButton: { value: s('server_action_remove_config'), fontColor: ThemeConstants.DANGER,
                action: (): void => { void this.clearServer() } },
            }))
          },
        })
      }
    }
    .width('100%')
    .padding({ left: ThemeConstants.SPACE_LG, right: ThemeConstants.SPACE_LG })
  }

  build() {
    Column() {
      SecondaryListScaffold({
        inModal: this.inModal,
        listSpace: ThemeConstants.SPACE_LG,
        bottomPadding: ThemeConstants.SPACE_XL,
        includeKeyboardPadding: true,
      }) {
        if (this.loading) {
          ListItem() {
            Row() {
              LoadingProgress().width(28).height(28)
            }
            .width('100%')
            .justifyContent(FlexAlign.Center)
            .padding({ top: ThemeConstants.SPACE_XL })
          }
        } else {
          ListItem() {
            this.FormCard()
          }
          ListItem() {
            this.FormActions()
          }
        }
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.inModal ? Color.Transparent : ThemeConstants.BG_SUB)
  }
}
