import { komaToastOptions } from '../theme/KomaPopupOptions'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { common } from '@kit.AbilityKit'
import { SecondaryListScaffold } from '../components/SecondaryListScaffold'
import { GroupedListSection } from '../components/ui/GroupedListSection'
import { KomaActionButton } from '../components/ui/KomaActionButton'
import { KomaFormTextField } from '../components/ui/KomaFormTextField'
import { openKomaBlockingLoading } from '../components/ui/KomaBlockingLoading'
import { KomaSegmentedControl } from '../components/ui/KomaSegmentedControl'
import { RemoteServerStore, KomgaServerRecord, remoteServerDraftErrorKey } from '../model/RemoteServerStore'
import { privateLibraryDiagnostic, privateLibraryFailureMessage, privateLibraryFormFailed } from '../model/PrivateLibraryFeedback'
import { komgaBrowseRequest } from '../remote/KomgaClient'
import { KomgaAuthKind } from '../remote/KomgaModels'
import { ThemeConstants } from '../theme/ThemeConstants'
import { AppStrings } from '../i18n/AppStrings'
import { connectLanguageState, LanguageState } from '../state/LanguageState'

function s(name: string): string {
  return AppStrings.get(name)
}

@ComponentV2
export struct KomgaServerPage {
  @Param inModal: boolean = false
  @Provider('koma.modal.groupedCards') private modalGroupedCards: boolean = false
  @Local private languageState: LanguageState = connectLanguageState()
  @Local private baseUrl: string = ''
  @Local private authKind: KomgaAuthKind = KomgaAuthKind.BASIC
  @Local private apiKey: string = ''
  @Local private username: string = ''
  @Local private password: string = ''
  @Local private testing: boolean = false
  @Local private loading: boolean = true
  @Local private removing: boolean = false
  @Local private hasSavedConfig: boolean = false
  @Local private hasSavedBasicCredential: boolean = false
  @Local private statusKey: string = ''
  @Local private statusArgs: string[] = []

  private store(): RemoteServerStore {
    return new RemoteServerStore(this.getUIContext().getHostContext() as common.UIAbilityContext)
  }

  aboutToAppear(): void {
    this.modalGroupedCards = this.inModal
    this.loadSaved()
  }

  private async loadSaved(): Promise<void> {
    this.loading = true
    try {
      const store = this.store()
      this.hasSavedConfig = await store.hasSavedConfiguration('komga')
      const saved = await store.loadKomga()
      if (saved === undefined) {
        if (this.hasSavedConfig) {
          this.setStatus('server_status_load_failed')
        }
        return
      }
      this.baseUrl = saved.server.baseUrl
      this.authKind = saved.server.authKind
      this.apiKey = saved.credential?.apiKey === undefined ? '' : saved.credential.apiKey
      this.hasSavedBasicCredential = saved.server.authKind === KomgaAuthKind.BASIC &&
        saved.credential?.basicToken !== undefined && saved.credential.basicToken.length > 0
      if (this.authKind === KomgaAuthKind.BASIC && !this.hasSavedBasicCredential) {
        this.setStatus('server_error_reenter_credentials')
      } else if (this.authKind === KomgaAuthKind.API_KEY && !this.apiKey) {
        this.setStatus('server_status_key_unavailable', [s('komga_label_api_key')])
      }
      console.info('[Komga] step=settings_load configured=true')
    } catch (error) {
      void error
      this.setStatus('server_status_load_failed')
      DiagnosticLogger.error('komga_server_page', 'settings_load_error', '[Komga] step=settings_load_error reason=settings_load')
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
    if (this.formBusy()) {
      return
    }
    this.testing = true
    this.setStatus('')
    const closeLoading = await openKomaBlockingLoading(this.getUIContext(), s('server_status_testing'))
    try {
      const store = this.store()
      let record: KomgaServerRecord
      try {
        record = await store.saveKomga({
          baseUrl: this.baseUrl,
          authKind: this.authKind,
          apiKey: this.apiKey,
          username: this.username,
          password: this.password,
          preserveSavedCredentials: true,
        })
        this.hasSavedConfig = true
        this.hasSavedBasicCredential = record.server.authKind === KomgaAuthKind.BASIC
      } catch (error) {
        const key = remoteServerDraftErrorKey(error as Object)
        this.setStatus(key.length > 0 ? key : 'server_status_save_failed')
        return
      }
      this.setStatus('server_status_testing')
      console.info('[Komga] step=test_connection_start')
      let stage = 'server_error_libraries'
      try {
        const client = store.createKomgaClient(record)
        const libraries = await client.listLibraries()
        stage = 'komga_error_series'
        await client.listSeries(komgaBrowseRequest())
        this.setStatus('komga_status_success', [`${libraries.length}`])
        this.showToast(s('komga_toast_success'))
        console.info(`[Komga] step=test_connection_ok libraries=${libraries.length}`)
      } catch (error) {
        this.setStatus('komga_status_failed', [s(stage), privateLibraryFailureMessage(error as Error, 'Komga')])
        DiagnosticLogger.error('komga_server_page', 'test_connection_failed',
          `[Komga] step=${stage} reason=${privateLibraryDiagnostic(error as Error)}`)
        this.showToast(s(stage))
      }
    } finally {
      closeLoading()
      this.testing = false
    }
  }

  private async clearServer(): Promise<void> {
    if (this.formBusy() || !this.hasSavedConfig) {
      return
    }
    this.removing = true
    const closeLoading = await openKomaBlockingLoading(this.getUIContext(), s('server_status_removing'))
    try {
      await this.store().clearKomga()
      this.baseUrl = ''
      this.apiKey = ''
      this.username = ''
      this.password = ''
      this.hasSavedConfig = false
      this.hasSavedBasicCredential = false
      this.setStatus('komga_status_removed')
      this.showToast(s('komga_toast_removed'))
    } catch (error) {
      void error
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

  private authIndex(): number {
    if (this.authKind === KomgaAuthKind.API_KEY) {
      return 1
    }
    if (this.authKind === KomgaAuthKind.NONE) {
      return 2
    }
    return 0
  }

  private setAuthIndex(index: number): void {
    if (this.formBusy()) {
      return
    }
    this.draftEdited()
    if (index === 1) {
      this.authKind = KomgaAuthKind.API_KEY
    } else if (index === 2) {
      this.authKind = KomgaAuthKind.NONE
    } else {
      this.authKind = KomgaAuthKind.BASIC
    }
  }

  @Builder
  private FormCard() {
    GroupedListSection({ inset: ThemeConstants.SPACE_LG }) {
      Column({ space: ThemeConstants.SPACE_LG }) {
        KomaFormTextField({ label: s('common_server_url'), placeholder: 'https://demo.komga.org', value: this.baseUrl, change: (value: string) => {
          if (!this.formBusy() && value !== this.baseUrl) {
            this.baseUrl = value
            this.draftEdited()
          }
        } })

        KomaSegmentedControl({
          labels: [s('komga_auth_basic'), s('komga_auth_api_key'), s('komga_auth_none')],
          selectedIndex: this.authIndex(),
          select: (index: number) => {
            this.setAuthIndex(index)
          },
        })

        if (this.authKind === KomgaAuthKind.API_KEY) {
          KomaFormTextField({ label: s('komga_label_api_key'), placeholder: 'X-API-Key', value: this.apiKey, isPassword: true, change: (value: string) => {
            if (!this.formBusy() && value !== this.apiKey) {
              this.apiKey = value
              this.draftEdited()
            }
          } })
        } else if (this.authKind === KomgaAuthKind.BASIC) {
          KomaFormTextField({ label: s('common_username'), placeholder: this.hasSavedBasicCredential ? s('server_saved_credential_placeholder') : s('common_username'), value: this.username, change: (value: string) => {
            if (!this.formBusy() && value !== this.username) {
              this.username = value
              this.draftEdited()
            }
          } })
          KomaFormTextField({ label: s('common_password'), placeholder: this.hasSavedBasicCredential ? s('server_saved_credential_placeholder') : s('common_password'), value: this.password, isPassword: true, change: (value: string) => {
            if (!this.formBusy() && value !== this.password) {
              this.password = value
              this.draftEdited()
            }
          } })
          if (this.hasSavedBasicCredential) {
            Text(s('server_saved_credentials_hint'))
              .width('100%')
              .fontSize(ThemeConstants.FONT_SIZE_META)
              .lineHeight(ThemeConstants.LINE_HEIGHT_BODY)
              .fontColor(ThemeConstants.TEXT_SECONDARY)
          }
        }
      }
      .width('100%')
    }
  }

  @Builder
  private FormActions() {
    Column({ space: ThemeConstants.SPACE_MD }) {
      KomaActionButton({
        label: this.testing ? s('common_testing') : s('server_action_save_and_test'),
        kind: 'primary',
        fullWidth: true,
        isEnabled: !this.formBusy(),
        action: () => {
          this.saveAndTest()
        },
      })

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
          isEnabled: !this.formBusy(),
          kind: 'ghost',
          fullWidth: true,
          accentColor: ThemeConstants.DANGER,
          controlHeight: ThemeConstants.ACTION_CHIP_HEIGHT,
          action: () => {
            this.clearServer()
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
