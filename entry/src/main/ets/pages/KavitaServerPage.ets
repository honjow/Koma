import { privateLibraryDiagnostic, privateLibraryFailureMessage, privateLibraryFormFailed } from '../model/PrivateLibraryFeedback'
import { komaToastOptions } from '../theme/KomaPopupOptions'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { common } from '@kit.AbilityKit'
import { SecondaryListScaffold } from '../components/SecondaryListScaffold'
import { GroupedListSection } from '../components/ui/GroupedListSection'
import { KomaActionButton } from '../components/ui/KomaActionButton'
import { KomaFormTextField } from '../components/ui/KomaFormTextField'
import { openKomaBlockingLoading } from '../components/ui/KomaBlockingLoading'
import { RemoteServerStore, KavitaServerRecord, remoteServerDraftErrorKey } from '../model/RemoteServerStore'
import { ThemeConstants } from '../theme/ThemeConstants'
import { AppStrings } from '../i18n/AppStrings'
import { connectLanguageState, LanguageState } from '../state/LanguageState'

function s(name: string): string {
  return AppStrings.get(name)
}

@ComponentV2
export struct KavitaServerPage {
  @Param inModal: boolean = false
  @Provider('koma.modal.groupedCards') private modalGroupedCards: boolean = false
  @Local private languageState: LanguageState = connectLanguageState()
  @Local private baseUrl: string = ''
  @Local private apiKey: string = ''
  @Local private testing: boolean = false
  @Local private loading: boolean = true
  @Local private removing: boolean = false
  @Local private hasSavedConfig: boolean = false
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
      this.hasSavedConfig = await store.hasSavedConfiguration('kavita')
      const saved = await store.loadKavitaSettings()
      if (saved === undefined) {
        if (this.hasSavedConfig) {
          this.setStatus('server_status_load_failed')
        }
        return
      }
      this.baseUrl = saved.server.baseUrl
      if (!saved.credential) {
        this.apiKey = ''
        this.setStatus('server_status_key_unavailable', [s('kavita_label_api_key')])
        return
      }
      this.apiKey = saved.credential.apiKey
      console.info('[Kavita] step=settings_load configured=true')
    } catch (error) {
      void error
      this.setStatus('server_status_load_failed')
      DiagnosticLogger.error('kavita_server_page', 'settings_load_error', '[Kavita] step=settings_load_error reason=settings_load')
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
      let record: KavitaServerRecord
      try {
        record = await store.saveKavita({
          baseUrl: this.baseUrl,
          apiKey: this.apiKey,
        })
        this.hasSavedConfig = true
      } catch (error) {
        const key = remoteServerDraftErrorKey(error as Object)
        this.setStatus(key.length > 0 ? key : 'server_status_save_failed')
        return
      }
      this.setStatus('server_status_testing')
      console.info('[Kavita] step=test_connection_start')
      try {
        const libraries = await store.createKavitaClient(record).listLibraries()

        this.setStatus('kavita_status_success', [`${libraries.length}`])
        this.showToast(s('kavita_toast_success'))
        console.info(`[Kavita] step=test_connection_ok libraries=${libraries.length}`)
      } catch (error) {
        this.setStatus('kavita_status_failed', [s('server_error_libraries'), privateLibraryFailureMessage(error as Error, 'Kavita')])
        DiagnosticLogger.error('kavita_server_page', 'test_connection_failed', `[Kavita] step=server_error_libraries reason=${privateLibraryDiagnostic(error as Error)}`)
        this.showToast(s('kavita_toast_failed'))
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
      await this.store().clearKavita()
      this.baseUrl = ''
      this.apiKey = ''
      this.hasSavedConfig = false
      this.setStatus('kavita_status_removed')
      this.showToast(s('kavita_toast_removed'))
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

  @Builder
  private FormCard() {
    GroupedListSection({ inset: ThemeConstants.SPACE_LG }) {
      Column({ space: ThemeConstants.SPACE_LG }) {
        KomaFormTextField({ label: s('common_server_url'), placeholder: 'https://kavita.example.com', value: this.baseUrl, change: (value: string) => {
          if (!this.formBusy() && value !== this.baseUrl) {
            this.baseUrl = value
            this.draftEdited()
          }
        } })

        KomaFormTextField({ label: s('kavita_label_api_key'), placeholder: s('kavita_placeholder_api_key'), value: this.apiKey, isPassword: true, change: (value: string) => {
          if (!this.formBusy() && value !== this.apiKey) {
            this.apiKey = value
            this.draftEdited()
          }
        } })
        Text(s('kavita_api_key_help'))
          .width('100%')
          .fontSize(ThemeConstants.FONT_SIZE_META)
          .lineHeight(ThemeConstants.LINE_HEIGHT_BODY)
          .fontColor(ThemeConstants.TEXT_SECONDARY)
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
