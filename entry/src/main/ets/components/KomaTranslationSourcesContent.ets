import { common, Want } from '@kit.AbilityKit'
import { pasteboard } from '@kit.BasicServicesKit'
import { AppStrings } from '../i18n/AppStrings'
import { ThemeConstants } from '../theme/ThemeConstants'
import { KomaTranslationSettings, KomaTranslationSettingsSnapshot } from '../readerTranslation/KomaTranslationSettings'
import { KomaTranslationLlmSource } from '../readerTranslation/KomaTranslationLlmSource'
import { generateLlmSourceProfileId, LLM_SOURCE_TYPE_OPENAI_COMPATIBLE,
  LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL } from '../readerTranslation/model/LlmSourceProfile'
import { CodexOAuthDeviceSession } from '../readerTranslation/model/CodexOAuth'
import { LlmSourceSecretStore } from '../readerTranslation/services/LlmSourceSecretStore'
import { ExperimentalCodexOAuthService } from '../readerTranslation/services/ExperimentalCodexOAuthService'
import { ComicTranslationCodexUsageService, CodexUsageSnapshot,
  CodexUsageWindow } from '../readerTranslation/services/ComicTranslationCodexUsageService'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { komaSheetOptions, komaToastOptions, komaAlertOptions } from '../theme/KomaPopupOptions'
import { ConciseListRow } from './ui/ConciseListRow'
import { GroupedListSection, ListDivider } from './ui/GroupedListSection'
import { KomaFormTextField } from './ui/KomaFormTextField'
import { KomaActionButton } from './ui/KomaActionButton'
import { KomaMenuController } from './ui/KomaMenuController'
import { KomaModalScaffold } from './KomaModalScaffold'
import { KomaEmptyState } from './ui/KomaEmptyState'
import { openKomaBlockingLoading } from './ui/KomaBlockingLoading'

function t(key: string): string { return AppStrings.get(key) }

export const MODEL_SOURCE_ADD_BUTTON_ID: string = 'model-source-add'

@ObservedV2
export class ModelSourcesTitleAction {
  @Trace enabled: boolean = false
  @Trace requestId: number = 0
}

/** A shared service registry. It does not own the translation configuration draft. */
@ComponentV2
export struct KomaTranslationSourcesContent {
  @Param inModal: boolean = false
  @Param titleAction: ModelSourcesTitleAction = new ModelSourcesTitleAction()
  @Local private settings: KomaTranslationSettingsSnapshot = new KomaTranslationSettingsSnapshot()
  @Local private loadFailed: boolean = false
  @Local private editing: KomaTranslationLlmSource = new KomaTranslationLlmSource()
  @Local private editorShown: boolean = false
  @Local private ready: boolean = false
  @Local private busy: boolean = false
  private addMenu: KomaMenuController = new KomaMenuController()
  @Local private codexConnected: boolean = false
  @Local private codexAccountId: string = ''
  @Local private codexLoginBusy: boolean = false
  @Local private codexUserCode: string = ''
  @Local private codexVerificationUrl: string = ''
  @Local private codexUsage: CodexUsageSnapshot | null = null
  @Local private codexUsageRefreshing: boolean = false
  private active: boolean = false
  private editorLifetime: number = 0

  aboutToAppear(): void { this.active = true; void this.load() }
  aboutToDisappear(): void {
    this.active = false
    this.titleAction.enabled = false
    this.addMenu.close()
    this.editorLifetime += 1
  }

  @Monitor('ready', 'busy', 'editorShown')
  private updateTitleAction(): void {
    this.titleAction.enabled = this.active && this.ready && !this.busy && !this.editorShown
  }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  private async load(): Promise<void> {
    this.loadFailed = false
    try {
      const value = await KomaTranslationSettings.load(this.context())
      value.llmSources.forEach((source: KomaTranslationLlmSource) => { source.codexTokens = '' })
      if (this.active) { this.settings = value; this.ready = true }
    } catch (_error) {
      if (!this.active) return
      if (this.ready) this.toast('reader_translation_settings_load_failed')
      else this.loadFailed = true
    }
  }

  private toast(key: string): void {
    this.showToast(t(key))
  }

  private showToast(message: ResourceStr): void {
    try {
      this.getUIContext().getPromptAction().showToast(komaToastOptions({ message }))
    } catch (_error) {
      // A failed platform prompt must not interrupt an already completed authorization.
      DiagnosticLogger.warn('llm-source', 'toast_failed', 'reason=unavailable')
    }
  }

  private open(source: KomaTranslationLlmSource | null, sourceType: string = LLM_SOURCE_TYPE_OPENAI_COMPATIBLE): void {
    if (this.busy) return
    this.editorLifetime += 1
    this.codexConnected = false
    this.codexAccountId = ''
    this.codexUserCode = ''
    this.codexVerificationUrl = ''
    this.codexUsage = null
    this.codexLoginBusy = false
    this.codexUsageRefreshing = false
    this.editing = source === null ? new KomaTranslationLlmSource() : source.copy()
    if (source === null) {
      this.editing.profile.sourceProfileId = generateLlmSourceProfileId()
      this.editing.profile.sourceType = sourceType
      this.editing.profile.displayName = t(sourceType === LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL ?
        'llm_source_type_codex' : 'llm_source_type_api')
      this.editing.profile.baseUrl = sourceType === LLM_SOURCE_TYPE_OPENAI_COMPATIBLE ? 'https://api.openai.com' : ''
      this.editing.profile.sourceRevision = 1
      this.editing.profile.createdAt = Date.now()
      this.editing.profile.updatedAt = this.editing.profile.createdAt
      this.editing.profile.capabilities.responses = true
      this.editing.profile.capabilities.imageInput = true
      this.editing.profile.capabilities.modelCatalog = true
      this.editing.profile.capabilities.chatCompletions = sourceType === LLM_SOURCE_TYPE_OPENAI_COMPATIBLE
      this.editing.profile.capabilities.usage = sourceType === LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL
    }
    this.editorShown = true
    if (this.isCodexSource()) void this.loadCodexAccount(this.editorLifetime)
  }

  private isCodexSource(): boolean {
    return this.editing.profile.sourceType === LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL
  }

  private closeEditor(): void {
    this.editorShown = false
    this.editorLifetime += 1
  }

  private editorCurrent(id: string, lifetime: number): boolean {
    return this.active && this.editorShown && this.editing.profile.sourceProfileId === id &&
      this.editorLifetime === lifetime
  }

  private async loadCodexAccount(lifetime: number): Promise<void> {
    const id = this.editing.profile.sourceProfileId
    try {
      const tokens = await LlmSourceSecretStore.readCodexTokens(this.context(), id)
      if (!this.editorCurrent(id, lifetime)) return
      this.codexConnected = tokens !== null
      this.codexAccountId = tokens?.accountId ?? ''
      if (tokens === null) return
      const cached = await ComicTranslationCodexUsageService.cachedSource(this.context(), id, tokens.accountId)
      if (!this.editorCurrent(id, lifetime)) return
      this.codexUsage = cached
      void this.refreshCodexUsage()
    } catch (error) {
      DiagnosticLogger.warn('llm-source', 'codex_account_load_failed', (error as Error).message)
    }
  }

  private codexStatusSubtitle(): string {
    if (this.codexLoginBusy) return this.codexUserCode.length > 0 ?
      AppStrings.format('comic_translation_codex_code', this.codexUserCode) : t('comic_translation_codex_requesting')
    return this.codexConnected ? (this.codexAccountId || t('comic_translation_codex_connected')) :
      t('comic_translation_codex_login_hint')
  }

  private copyCodexUserCode(): void {
    if (this.codexUserCode.length === 0) return
    try {
      pasteboard.getSystemPasteboard().setDataSync(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.codexUserCode))
      this.toast('llm_source_codex_code_copied')
    } catch (_error) { this.toast('llm_source_codex_code_copy_failed') }
  }

  private openCodexLoginPage(): void {
    if (this.codexVerificationUrl.length === 0) return
    const want: Want = { action: 'ohos.want.action.viewData', uri: this.codexVerificationUrl }
    this.context().startAbility(want).catch(() => { this.toast('comic_translation_codex_open_failed') })
  }

  private async startCodexLogin(): Promise<void> {
    if (this.busy || this.codexLoginBusy) return
    const id = this.editing.profile.sourceProfileId
    const lifetime = this.editorLifetime
    if (!await this.saveSource(false) || !this.editorCurrent(id, lifetime)) return
    this.codexLoginBusy = true
    try {
      const session: CodexOAuthDeviceSession = await ExperimentalCodexOAuthService.requestDeviceCode()
      if (!this.editorCurrent(id, lifetime)) return
      this.codexUserCode = session.userCode
      this.codexVerificationUrl = session.verificationUrl
      this.openCodexLoginPage()
      await ExperimentalCodexOAuthService.completeSourceDeviceLogin(this.context(), id, session)
      if (!this.editorCurrent(id, lifetime)) return
      this.toast('comic_translation_codex_login_success')
      await this.load()
      await this.loadCodexAccount(lifetime)
    } catch (error) {
      DiagnosticLogger.warn('llm-source', 'codex_login_failed', (error as Error).message)
      if (this.editorCurrent(id, lifetime)) this.showToast(
        AppStrings.format('comic_translation_codex_login_failed', DiagnosticLogger.errorSummary(error as Error)))
    } finally {
      if (this.editorCurrent(id, lifetime)) {
        this.codexLoginBusy = false
        this.codexUserCode = ''
        this.codexVerificationUrl = ''
      }
    }
  }

  private codexAccountAction(): void {
    if (this.codexLoginBusy) { this.copyCodexUserCode(); return }
    if (!this.codexConnected) { void this.startCodexLogin(); return }
    this.getUIContext().showAlertDialog(komaAlertOptions({
      title: t('comic_translation_codex_logout'), message: t('llm_source_codex_logout_confirm'),
      primaryButton: { value: t('common_cancel'), action: () => {} },
      secondaryButton: { value: t('comic_translation_codex_logout'), action: () => { void this.logoutCodex() } },
    }))
  }

  private async logoutCodex(): Promise<void> {
    const id = this.editing.profile.sourceProfileId
    const lifetime = this.editorLifetime
    try {
      await LlmSourceSecretStore.clearCodexTokens(this.context(), id)
      await ComicTranslationCodexUsageService.clearCachedSource(this.context(), id)
      if (!this.editorCurrent(id, lifetime)) return
      this.codexConnected = false
      this.codexAccountId = ''
      this.codexUsage = null
      await this.load()
      this.toast('comic_translation_codex_logout_success')
    } catch (_error) { if (this.editorCurrent(id, lifetime)) this.toast('comic_translation_codex_logout_failed') }
  }

  private async refreshCodexUsage(): Promise<void> {
    if (!this.codexConnected || this.codexAccountId.length === 0 || this.codexUsageRefreshing) return
    const id = this.editing.profile.sourceProfileId
    const accountId = this.codexAccountId
    const lifetime = this.editorLifetime
    this.codexUsageRefreshing = true
    try {
      const value = await ComicTranslationCodexUsageService.fetchSource(this.context(), id)
      if (!this.editorCurrent(id, lifetime) || this.codexAccountId !== accountId) return
      this.codexUsage = value
      await ComicTranslationCodexUsageService.saveCachedSource(this.context(), id, accountId, value)
    } catch (error) {
      DiagnosticLogger.warn('llm-source', 'codex_usage_background_failed', (error as Error).message)
    } finally { if (this.editorCurrent(id, lifetime)) this.codexUsageRefreshing = false }
  }

  private usageText(): string {
    const values: string[] = []
    if (this.codexUsage?.fiveHour) values.push(this.usageWindowText('5H', this.codexUsage.fiveHour))
    if (this.codexUsage?.weekly) values.push(this.usageWindowText('7D', this.codexUsage.weekly))
    return values.join(' · ')
  }

  private usageWindowText(label: string, window: CodexUsageWindow): string {
    return `${label} ${Math.max(0, Math.min(100, Math.round(100 - window.usedPercent)))}%`
  }

  private edit(field: string, value: string): void {
    const source = this.editing.copy()
    if (field === 'name') source.profile.displayName = value
    if (field === 'url') source.profile.baseUrl = value.trim()
    if (field === 'key') source.apiKey = value.trim()
    this.editing = source
  }

  private capability(field: string, value: boolean): void {
    const source = this.editing.copy()
    if (field === 'responses') {
      source.profile.capabilities.responses = value
      source.profile.capabilities.imageInput = value
    }
    if (field === 'image-input') source.profile.capabilities.imageInput = value
    if (field === 'catalog') source.profile.capabilities.modelCatalog = value
    this.editing = source
  }

  private async saveSource(close: boolean = true): Promise<boolean> {
    if (this.busy) return false
    const id = this.editing.profile.sourceProfileId
    const lifetime = this.editorLifetime
    const source = this.editing.copy()
    this.busy = true
    const closeLoading = await openKomaBlockingLoading(this.getUIContext(), t('comic_translation_configuration_saving'))
    try {
      const next = await KomaTranslationSettings.load(this.context())
      source.profile.displayName = source.profile.displayName.trim()
      const index = next.llmSources.findIndex((item: KomaTranslationLlmSource): boolean =>
        item.profile.sourceProfileId === source.profile.sourceProfileId)
      source.profile.updatedAt = Date.now()
      source.profile.sourceRevision = index < 0 ? 1 : next.llmSources[index].profile.sourceRevision + 1
      if (index < 0) next.llmSources.push(source)
      else next.llmSources[index] = source
      await KomaTranslationSettings.saveSources(this.context(), next)
      await this.load()
      if (close && this.editorCurrent(id, lifetime)) this.closeEditor()
      return true
    } catch (_error) { if (this.editorCurrent(id, lifetime)) this.toast('reader_translation_settings_save_failed'); return false }
    finally {
      closeLoading()
      if (this.active) this.busy = false
    }
  }

  private confirmDelete(): void {
    this.getUIContext().showAlertDialog(komaAlertOptions({
      title: t('llm_source_delete'), message: this.settings.referencesSource(this.editing.profile.sourceProfileId) ?
        AppStrings.format('llm_source_delete_referenced', t('comic_translation_settings_title')) : t('llm_source_delete_confirm'),
      primaryButton: { value: t('common_cancel'), action: () => {} },
      secondaryButton: { value: t('common_delete'), action: () => { void this.deleteSource() } },
    }))
  }

  private async deleteSource(): Promise<void> {
    if (this.busy) return
    const id = this.editing.profile.sourceProfileId
    const lifetime = this.editorLifetime
    this.busy = true
    const closeLoading = await openKomaBlockingLoading(this.getUIContext(), t('server_status_removing'))
    try {
      const next = await KomaTranslationSettings.load(this.context())
      next.llmSources = next.llmSources.filter((source: KomaTranslationLlmSource): boolean =>
        source.profile.sourceProfileId !== id)
      // As in NextE, keep the missing binding explicit. Never silently use the first remaining source.
      await KomaTranslationSettings.saveSources(this.context(), next)
      await ComicTranslationCodexUsageService.clearCachedSource(this.context(), id)
      await this.load()
      if (this.editorCurrent(id, lifetime)) this.closeEditor()
    } catch (_error) { if (this.editorCurrent(id, lifetime)) this.toast('reader_translation_settings_save_failed') }
    finally {
      closeLoading()
      if (this.active) this.busy = false
    }
  }

  @Builder
  private Editor() {
    KomaModalScaffold({ title: t('llm_source_detail_title'),
      confirmLabel: t('common_save'), confirmEnabled: !this.busy && !this.codexLoginBusy,
      onConfirm: (): void => { void this.saveSource() }, onClose: () => { this.closeEditor() } }) {
      Column({ space: ThemeConstants.SPACE_LG }) {
        GroupedListSection({ inModal: true }) {
          ConciseListRow({ title: t('llm_source_type'), showChevron: false,
            leadingIcon: this.isCodexSource() ? $r('sys.symbol.person') : $r('sys.symbol.cloud'),
            trailingText: t(this.isCodexSource() ? 'llm_source_type_codex' : 'llm_source_type_api') })
          ListDivider()
          Column({ space: ThemeConstants.SPACE_MD }) {
            KomaFormTextField({ label: t('llm_source_name'), value: this.editing.profile.displayName,
              change: (value: string) => { if (!this.busy) this.edit('name', value) } })
            if (!this.isCodexSource()) {
              KomaFormTextField({ label: t('llm_source_base_url'), value: this.editing.profile.baseUrl,
                change: (value: string) => { if (!this.busy) this.edit('url', value) } })
              KomaFormTextField({ label: t('llm_source_api_key'), value: this.editing.apiKey, isPassword: true,
                change: (value: string) => { if (!this.busy) this.edit('key', value) } })
            }
          }.padding(ThemeConstants.SPACE_MD)
        }
        if (this.isCodexSource()) {
          GroupedListSection({ inModal: true }) {
            ConciseListRow({ title: t(this.codexConnected ? 'llm_source_codex_account' : 'comic_translation_codex_login'),
              subtitle: this.codexStatusSubtitle(), wrapTitle: true, subtitleMaxLines: 2147483647,
              leadingIcon: $r('sys.symbol.person'), showChevron: false,
              trailingText: this.codexConnected ? t('comic_translation_codex_connected') :
                (this.codexLoginBusy && this.codexUserCode.length > 0 ? t('llm_source_codex_copy_code') : ''),
              isEnabled: !this.busy, action: () => { this.codexAccountAction() } })
            if (this.usageText().length > 0) {
              ListDivider()
              ConciseListRow({ title: t('comic_translation_codex_usage'), subtitle: this.usageText(),
                trailingText: this.codexUsage?.planType ?? '', showChevron: false,
                action: () => { void this.refreshCodexUsage() } })
            }
          }
          Text(t('comic_translation_codex_experimental_hint'))
            .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
            .fontColor(ThemeConstants.TEXT_SECONDARY)
            .width('100%')
        } else {
          GroupedListSection({ inModal: true, title: t('llm_sources_title') }) {
            ConciseListRow({ title: t('llm_source_support_manga'), hasSwitch: true, showChevron: false,
              checked: this.editing.profile.capabilities.responses,
              switchAction: (value: boolean) => { if (!this.busy) this.capability('responses', value) } })
            ListDivider()
            ConciseListRow({ title: t('llm_source_support_catalog'), hasSwitch: true, showChevron: false,
              checked: this.editing.profile.capabilities.modelCatalog,
              switchAction: (value: boolean) => { if (!this.busy) this.capability('catalog', value) } })
          }
          Text(t('llm_source_support_manga_hint'))
            .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
            .fontColor(ThemeConstants.TEXT_SECONDARY)
            .width('100%')
        }
        if (this.settings.llmSources.some((source: KomaTranslationLlmSource): boolean =>
          source.profile.sourceProfileId === this.editing.profile.sourceProfileId)) {
          KomaActionButton({ label: t('common_delete'), fullWidth: true, isEnabled: !this.busy && !this.codexLoginBusy,
            action: () => { this.confirmDelete() } })
        }
      }.padding({ top: ThemeConstants.SPACE_LG, bottom: ThemeConstants.SPACE_LG })
    }
  }

  @Monitor('titleAction.requestId')
  private openAddMenu(): void {
    if (!this.titleAction.enabled) return
    this.addMenu.open(this.getUIContext(), MODEL_SOURCE_ADD_BUTTON_ID, () => [{
      id: 'model-source-types',
      items: [
        { label: t('llm_source_type_api'), action: () => { this.open(null, LLM_SOURCE_TYPE_OPENAI_COMPATIBLE) } },
        { label: t('llm_source_type_codex'), action: () => { this.open(null, LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL) } },
      ],
    }], () => { DiagnosticLogger.warn('llm-source', 'add_menu_failed', 'title_action_unavailable') })
  }

  build() {
    Column({ space: ThemeConstants.SPACE_LG }) {
      if (this.settings.llmSources.length > 0) {
        GroupedListSection({ inModal: this.inModal }) {
          ForEach(this.settings.llmSources, (source: KomaTranslationLlmSource, index: number) => {
            if (index > 0) ListDivider()
            ConciseListRow({ title: source.profile.displayName,
              subtitle: source.profile.sourceType === LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL ?
                t('llm_source_type_codex') : source.profile.baseUrl,
              action: () => { this.open(source) } })
          }, (source: KomaTranslationLlmSource): string => source.profile.sourceProfileId)
        }
      } else if (this.ready) {
        KomaEmptyState({ icon: $r('sys.symbol.cloud'), title: t('llm_sources_empty') })
      } else if (this.loadFailed) {
        KomaEmptyState({ title: t('reader_translation_settings_load_failed'), actionLabel: t('common_retry'),
          showAction: true, action: (): void => { void this.load() } })
      } else {
        LoadingProgress().width(28).height(28).margin({ top: ThemeConstants.SPACE_XL })
      }
    }
    .width('100%')
    .bindSheet($$this.editorShown, this.Editor(), komaSheetOptions({ height: SheetSize.LARGE, showClose: false }))
  }
}
