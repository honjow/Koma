import { LlmModelRoutes } from '../readerTranslation/model/LlmModelRoutes'
import { ComponentContent, LoadingDialogV2 } from '@kit.ArkUI'
import { BottomBuilderShowType } from '@kit.UIDesignKit'
import { ModelProviderUsage } from './ModelProviderUsage'
import { normalizeQuotaErrorCode } from './ModelProviderTime'
import { resolveOpenAiEndpoint } from '../readerTranslation/network/OpenAiEndpoint'
import { LlmQuotaCache, QuotaSnapshot } from '../readerTranslation/services/LlmQuotaCache'
import { LlmQuota, QuotaLine } from '../readerTranslation/services/LlmQuota'
import { appDateTime } from '../i18n/AppDateTime'
import { CheckReceipt, LlmCheckHistory } from '../readerTranslation/services/LlmCheckHistory'
import { LlmConnectionCheck } from '../readerTranslation/services/LlmConnectionCheck'
import { common, Want } from '@kit.AbilityKit'
import { pasteboard } from '@kit.BasicServicesKit'
import { AppStrings } from '../i18n/AppStrings'
import { ThemeConstants } from '../theme/ThemeConstants'
import { KomaTranslationSettings, KomaTranslationSettingsSnapshot } from '../readerTranslation/KomaTranslationSettings'
import { KomaTranslationLlmSource } from '../readerTranslation/KomaTranslationLlmSource'
import { generateLlmSourceProfileId, LLM_SOURCE_TYPE_OPENAI_COMPATIBLE,
  LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL } from '../readerTranslation/model/LlmSourceProfile'
import { CodexOAuthDeviceSession } from '../readerTranslation/model/CodexOAuth'
import { findLlmProviderPreset, LLM_PROVIDER_PRESETS, LlmProviderPreset } from '../readerTranslation/model/LlmProviderPresets'
import { ComicTranslationModelCatalogService, DefaultComicModelCatalogHttpTransport } from '../readerTranslation/services/ComicTranslationModelCatalogService'
import { LlmSourceProfileContract, MAX_LLM_MODEL_ID_CHARS } from '../readerTranslation/services/LlmSourceProfileContract'
import { LlmSourceSecretStore } from '../readerTranslation/services/LlmSourceSecretStore'
import { ExperimentalCodexOAuthService } from '../readerTranslation/services/ExperimentalCodexOAuthService'
import { CodexUsageHttpError, ComicTranslationCodexUsageService, CodexUsageSnapshot,
  CodexUsageWindow } from '../readerTranslation/services/ComicTranslationCodexUsageService'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { komaToastOptions, komaAlertOptions } from '../theme/KomaPopupOptions'
import { ConciseListRow } from './ui/ConciseListRow'
import { PullRefreshListScaffold } from './PullRefreshListScaffold'
import { SEARCH_TITLE_BOTTOM_HEIGHT, ProviderSearchTitleFieldContentBuilder } from './SearchTitleField'
import { SearchRouteChromeState } from '../state/SearchRouteChromeState'
import { GroupedListSection, GroupedListRowSurface, ListDivider } from './ui/GroupedListSection'
import { KomaFormTextField } from './ui/KomaFormTextField'
import { KomaActionButton } from './ui/KomaActionButton'
import { KomaModalScaffold, komaModalSheetOptions } from './KomaModalScaffold'
import { KomaIconButton } from './ui/KomaIconButton'
import { KomaEmptyState } from './ui/KomaEmptyState'
import { openKomaBlockingLoading } from './ui/KomaBlockingLoading'

function t(key: string): string { return AppStrings.get(key) }

export const MODEL_SOURCE_ADD_BUTTON_ID: string = 'model-source-add'

@ObservedV2
export class ModelSourcesTitleAction {
  @Trace enabled: boolean = false
  @Trace requestId: number = 0
  // Each destination owns its actions. Keep credentials out of serialized route data.
  readonly search: SearchRouteChromeState = new SearchRouteChromeState(false)
  receipts: CheckReceipt[] = []
  rememberCheck: (receipt: CheckReceipt) => void = () => {}
  // The same real search route can return a choice to a consumer. It
  // never writes that choice into the supplier or toggles model availability.
  chooseModel?: (model: string) => boolean
  selectedModel: string = ''
  catalogOnly: boolean = false
  requireImage: boolean = false
  cached: string[] | undefined = undefined
  remember: (models: string[]) => void = () => {}
  page: string = 'registry'
  titleKey: string = 'llm_sources_title'
  draft: () => KomaTranslationLlmSource | null = () => null
  refresh: () => void = () => {}
  updateDisabled: (ids: string[]) => void = () => {}

}

/** A shared service registry. It does not own the translation configuration draft. */
@ComponentV2
export struct KomaTranslationSourcesContent {
  @Event pushPage: (page: ModelSourcesTitleAction) => void = () => {}
  @Event popPage: () => void = () => {}
  @Param modelScroller: Scroller = new Scroller()
  @Param inModal: boolean = false
  @Param titleAction: ModelSourcesTitleAction = new ModelSourcesTitleAction()
  @Local private settings: KomaTranslationSettingsSnapshot = new KomaTranslationSettingsSnapshot()
  @Local private loadFailed: boolean = false
  @Local private editing: KomaTranslationLlmSource = new KomaTranslationLlmSource()
  @Local private editorShown: boolean = false
  @Local private ready: boolean = false
  @Local private busy: boolean = false
  @Local private savedConnection: boolean = false
  private savedGlmGeneral: boolean = false
  private nameEdited: boolean = false
  @Local private providerPending: boolean = false
  @Local private providerSheet: boolean = false
  private readonly providerSearch: SearchRouteChromeState = new SearchRouteChromeState(false)
  private providerSearchContent?: ComponentContent<SearchRouteChromeState>
  @Local private catalogLoading: boolean = false
  @Local private catalogModels: string[] = []
  @Computed
  get modelQuery(): string { return this.titleAction.search.query }

  @Monitor('modelQuery')
  private positionModelResults(): void {
    if (this.active && this.titleAction.page === 'models') this.modelScroller.scrollEdge(Edge.Top)
  }
  @Local private catalogStatus: string = ''
  @Local private receipts: CheckReceipt[] = []
  private savedCheckIdentity: string = ''
  private probes: Map<string, LlmConnectionCheck> = new Map()
  @Local private checking: string[] = []
  @Local private quotaRequest: string = ''
  @Local private quotaSnapshot: QuotaSnapshot | undefined = undefined
  @Local private quotaError: string = ''
  private savedQuotaIdentity: string = ''
  @Local private quotaDirty: boolean = false
  private pasteTimer: number = -1
  private sessionCatalog: string[] | undefined = undefined
  private loadingTimer: number = -1
  @Local private showSpinner: boolean = false
  private catalogGeneration: number = 0
  @Local private codexConnected: boolean = false
  @Local private codexAccountId: string = ''
  @Local private codexLoginBusy: boolean = false
  @Local private codexUserCode: string = ''
  @Local private codexVerificationUrl: string = ''
  @Local private codexUsage: CodexUsageSnapshot | null = null
  @Local private codexUsageRefreshing: boolean = false
  private codexRequest?: Promise<string>
  private active: boolean = false
  private editorLifetime: number = 0

  @Builder
  private OperationLoading(message: ResourceStr) {
    LoadingDialogV2({ content: message })
  }

  aboutToAppear(): void {
    this.active = true
    if (this.titleAction.page === 'registry') {
      void this.load()
      return
    }
    this.open(this.titleAction.draft())
    if (this.titleAction.page === 'models') {
      void this.fetchCatalog(false, this.titleAction.cached)
    }
    else void this.load()
    this.updateTitleAction()
  }

  // Child routes edit only a draft. The editor is the sole save point.
  private openEditor(source: KomaTranslationLlmSource | null): void {
    if (!this.ready || this.busy) return
    const page = new ModelSourcesTitleAction()
    page.page = 'connection'
    page.titleKey = source ? 'llm_source_detail_title' : 'llm_source_add'
    page.draft = () => source
    page.refresh = () => { if (this.active) void this.load() }
    this.pushPage(page)
  }

  private openModels(): void {
    if (this.busy) return
    const lifetime = this.editorLifetime
    const page = new ModelSourcesTitleAction()
    this.stopProbe()
    page.page = 'models'
    page.titleKey = 'llm_model_available'
    // Reuse only within this editor and credential lifetime.
    page.cached = this.sessionCatalog
    page.receipts = this.receipts
    page.rememberCheck = (receipt: CheckReceipt) => {
      if (this.active && this.editorLifetime === lifetime && this.catalogGeneration === generation) {
        this.recordCheck(receipt)
      }
    }
    const generation = this.catalogGeneration
    page.remember = (models: string[]) => {
      if (this.active && this.editorLifetime === lifetime && this.catalogGeneration === generation) {
        this.sessionCatalog = models.length > 0 ? models.slice() : undefined
      }
    }
    page.draft = () => this.editing
    page.updateDisabled = (ids: string[]) => {
      if (!this.active || this.editorLifetime !== lifetime) return
      const draft = this.editing.copy()
      draft.profile.disabledModelIds = ids.slice()
      this.editing = draft
    }
    this.pushPage(page)
  }

  aboutToDisappear(): void {
    this.providerSearchContent?.dispose()
    this.providerSearchContent = undefined
    this.stopProbe()
    clearTimeout(this.loadingTimer)
    this.active = false
    this.resetQuota()
    this.titleAction.enabled = false
    this.catalogGeneration++
    this.editorLifetime += 1
  }

  @Monitor('catalogLoading', 'ready', 'busy', 'editorShown', 'editing', 'providerPending', 'codexLoginBusy')
  private updateTitleAction(): void {
    if (this.titleAction.page === 'models') {
      this.titleAction.enabled = this.active && !this.catalogLoading
      return
    }
    this.titleAction.enabled = this.active && this.ready && (this.titleAction.page === 'registry' ?
      !this.busy : this.titleAction.page === 'connection' && this.canSave() && this.validDraft())
  }

  private validDraft(): boolean {
    const profile = this.editing.copy().profile
    profile.displayName = profile.displayName.trim() || this.presetName()
    try {
      LlmSourceProfileContract.validateProfile(profile)
      if (!this.isCodexSource()) resolveOpenAiEndpoint(profile.baseUrl, '/models')
      return true
    } catch (_) {
      return false
    }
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

  private open(source: KomaTranslationLlmSource | null): void {
    if (this.busy) return
    this.providerPending = source === null
    this.savedConnection = source !== null
    this.savedGlmGeneral = source?.profile.glmGeneral === true
    this.nameEdited = false
    this.editorLifetime += 1
    this.codexConnected = false
    this.codexAccountId = ''
    this.codexUserCode = ''
    this.codexVerificationUrl = ''
    this.codexUsage = null
    this.codexRequest = undefined
    this.codexLoginBusy = false
    this.codexUsageRefreshing = false
    this.editing = source === null ? new KomaTranslationLlmSource() : source.copy()
    if (source === null) {
      this.editing.profile.sourceProfileId = generateLlmSourceProfileId()
      this.editing.profile.sourceRevision = 1
      this.editing.profile.createdAt = Date.now()
      this.editing.profile.updatedAt = this.editing.profile.createdAt
    }
    this.resetCatalog()
    this.savedCheckIdentity = source && this.titleAction.page === 'connection' ? LlmCheckHistory.identity(source) : ''
    this.receipts = this.titleAction.page === 'models' ? this.titleAction.receipts :
      (source ? LlmCheckHistory.read(this.context(), source) : [])
    this.editorShown = true
    if (this.titleAction.page === 'connection' && source && this.hasQuota()) {
      this.savedQuotaIdentity = LlmQuotaCache.identity(this.editing)
      this.quotaDirty = true
      void this.refreshQuota()
    }
    if (this.isCodexSource() && this.titleAction.page === 'connection') void this.loadCodexAccount(this.editorLifetime)
  }

  // Presets own the endpoint, never the connection ID or user label.
  // Switching providers must not send credentials or stale catalog results to another host.
  private chooseProvider(preset?: LlmProviderPreset, codex: boolean = false): void {
    if (this.busy || this.codexLoginBusy) return
    this.getUIContext().getFocusController().clearFocus()
    const current = this.editing.profile
    if (!this.providerPending && this.isCodexSource() === codex && current.providerPresetId === (preset?.id ?? '')) return
    const next = new KomaTranslationLlmSource()
    next.profile.sourceProfileId = current.sourceProfileId
    next.profile.createdAt = current.createdAt
    next.profile.updatedAt = current.updatedAt
    next.profile.sourceRevision = current.sourceRevision
    next.profile.disabledModelIds = current.disabledModelIds.slice()
    next.profile.displayName = !this.nameEdited && current.displayName === this.presetName() ? '' : current.displayName
    next.profile.sourceType = codex ? LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL : LLM_SOURCE_TYPE_OPENAI_COMPATIBLE
    next.profile.providerPresetId = preset?.id ?? ''
    // A temporary provider change in an existing draft must not upgrade a legacy connection.
    if (preset?.id === 'glm-cn' && (!this.savedConnection || this.savedGlmGeneral)) next.profile.glmGeneral = true
    next.profile.baseUrl = preset?.baseUrl ?? ''
    next.profile.capabilities.responses = preset?.responses ?? codex
    next.profile.capabilities.imageInput = preset?.imageInput ?? codex
    next.profile.capabilities.modelCatalog = preset?.modelCatalog ?? true
    next.profile.capabilities.chatCompletions = !codex
    next.profile.capabilities.usage = codex
    this.editorLifetime++
    this.resetQuota()
    this.resetCatalog()
    this.receipts = []
    this.editing = next
    this.providerPending = false
    this.codexConnected = false
    this.codexAccountId = ''
    this.codexUsage = null
    this.codexRequest = undefined
    this.codexUsageRefreshing = false
    if (codex) void this.loadCodexAccount(this.editorLifetime)
  }

  private isCodexSource(): boolean {
    return this.editing.profile.sourceType === LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL
  }

  private closeEditor(): void {
    this.stopProbe()
    this.editorShown = false
    this.titleAction.refresh()
    this.popPage()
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
      // Each explicit login/logout commits one revision. Advance only our own write,
      // never adopt a concurrent edit from the registry (even after switching providers).
      this.editing.profile.sourceRevision++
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
      if (this.editorCurrent(id, lifetime)) {
        this.editing.profile.sourceRevision++
        this.stopProbe()
        this.resetQuota()
        this.codexRequest = undefined
        this.codexUsageRefreshing = false
        this.codexConnected = false
        this.codexAccountId = ''
        this.receipts = []
        this.codexUsage = null
      }
      LlmCheckHistory.clear(this.context(), id)
      await LlmQuotaCache.write(this.context(), id)
      await ComicTranslationCodexUsageService.clearCachedSource(this.context(), id)
      if (!this.editorCurrent(id, lifetime)) return
      await this.load()
      this.toast('comic_translation_codex_logout_success')
    } catch (_error) { if (this.editorCurrent(id, lifetime)) this.toast('comic_translation_codex_logout_failed') }
  }

  // Checking a session can join a live usage request, never a cached snapshot.
  private refreshCodexUsage(): Promise<string> {
    if (!this.codexConnected || !this.codexAccountId) return Promise.resolve('login')
    if (this.codexRequest) return this.codexRequest
    const request = this.requestCodexUsage().finally((): void => {
      if (this.codexRequest === request) {
        this.codexRequest = undefined
        this.codexUsageRefreshing = false
      }
    })
    this.codexRequest = request
    return request
  }

  private async requestCodexUsage(): Promise<string> {
    const id = this.editing.profile.sourceProfileId
    const accountId = this.codexAccountId
    const lifetime = this.editorLifetime
    this.codexUsageRefreshing = true
    try {
      const value = await ComicTranslationCodexUsageService.fetchSource(this.context(), id)
      if (!this.editorCurrent(id, lifetime) || this.codexAccountId !== accountId) return 'invalid'
      this.quotaError = ''
      this.codexUsage = value
      // Local cache failures cannot invalidate a live authenticated response.
      void ComicTranslationCodexUsageService.saveCachedSource(this.context(), id, accountId, value).catch(() => {
        DiagnosticLogger.warn('llm-source', 'codex_usage_cache_failed', 'reason=unavailable')
      })
      return 'account'
    } catch (error) {
      if (this.editorCurrent(id, lifetime) && this.codexAccountId === accountId) {
        const status = error instanceof CodexUsageHttpError ? error.statusCode : 0
        this.quotaError = status === 401 ? 'auth' : (status === 429 ? 'rate' : (status === 403 ? 'denied' : 'unavailable'))
      }
      DiagnosticLogger.warn('llm-source', 'codex_usage_background_failed', 'reason=unavailable')
      return 'login'
    }
  }

  @Computed
  get codexMeters(): QuotaLine[] {
    const snapshot = this.codexUsage
    const lines: QuotaLine[] = []
    const add = (label: string, item: CodexUsageWindow | null): void => {
      if (item === null) return
      const remaining = Math.max(0, Math.min(100, Math.round(100 - item.usedPercent)))
      lines.push({ label: label, value: remaining + '%', reset: item.resetsAtMs })
    }
    if (snapshot) {
      add('5h', snapshot.fiveHour)
      add('week', snapshot.weekly)
      for (const item of [snapshot.primary, snapshot.secondary]) {
        if (item && item.windowSeconds !== snapshot.fiveHour?.windowSeconds &&
          item.windowSeconds !== snapshot.weekly?.windowSeconds) add('plan', item)
      }
    }
    return lines
  }

  private edit(field: string, value: string): void {
    const source = this.editing.copy()
    if (field === 'name') {
      this.nameEdited = true
      source.profile.displayName = value
    }
    if (field === 'url') source.profile.baseUrl = value.trim()
    if (field === 'key') {
      source.apiKey = value.trim()
      if (source.apiKey !== this.editing.apiKey) {
        this.resetQuota()
        this.quotaDirty = true
        // Whole-key paste can leave the keyboard open. Do not send typed prefixes.
        if (source.apiKey.length >= 16 && source.apiKey.length - this.editing.apiKey.length >= 16) {
          this.pasteTimer = setTimeout(() => { void this.refreshQuota() }, 500)
        }
      }
    }
    if (source.profile.baseUrl !== this.editing.profile.baseUrl || source.apiKey !== this.editing.apiKey) {
      this.resetCatalog()
      this.receipts = []
    }
    this.editing = source
  }

  private capability(field: string, value: boolean): void {
    this.stopProbe()
    const source = this.editing.copy()
    if (field === 'chat') source.profile.capabilities.chatCompletions = value
    // Both Chat and Responses can carry images. Changing the protocol must
    // never silently opt a custom connection in or out of image uploads.
    if (field === 'responses') source.profile.capabilities.responses = value
    if (field === 'image-input') source.profile.capabilities.imageInput = value
    if (field === 'catalog') {
      this.resetCatalog()
      source.profile.capabilities.modelCatalog = value
    }
    if (source.profile.capabilities.requestIdentity() !== this.editing.profile.capabilities.requestIdentity()) {
      this.receipts = []
    }
    this.editing = source
  }

  private async saveSource(close: boolean = true): Promise<boolean> {
    if (!this.canSave() || !this.validDraft()) return false
    const id = this.editing.profile.sourceProfileId
    const lifetime = this.editorLifetime
    const source = this.editing.copy()
    const receipts = this.receipts
    const revision = this.savedConnection ? source.profile.sourceRevision : 0
    // Resolve the optional connection name from this draft before the editor can change.
    source.profile.displayName = source.profile.displayName.trim() || this.presetName()
    this.stopProbe()
    this.busy = true
    const closeLoading = await openKomaBlockingLoading(this.getUIContext(), () => { this.OperationLoading(t('comic_translation_configuration_saving')) })
    try {
      const next = await KomaTranslationSettings.load(this.context())
      const index = next.llmSources.findIndex((item: KomaTranslationLlmSource): boolean =>
        item.profile.sourceProfileId === source.profile.sourceProfileId)
      source.profile.updatedAt = Date.now()
      source.profile.sourceRevision = revision + 1
      if (index < 0) next.llmSources.push(source)
      else next.llmSources[index] = source
      await KomaTranslationSettings.saveSources(this.context(), next, { id, revision })
      LlmCheckHistory.save(this.context(), source, receipts)
      if (this.editorCurrent(id, lifetime)) {
        this.savedConnection = true
        this.editing.profile.sourceRevision = source.profile.sourceRevision
        this.savedGlmGeneral = source.profile.glmGeneral === true
        this.savedCheckIdentity = LlmCheckHistory.identity(source)
      }
      const identity = source.apiKey && LlmQuota.supported(source.profile.providerPresetId) ? LlmQuotaCache.identity(source) : ''
      if (identity !== this.savedQuotaIdentity) {
        if (this.editorCurrent(id, lifetime)) this.savedQuotaIdentity = identity
        LlmQuotaCache.saveConnection(this.context(), source, identity, this.quotaSnapshot)
        if (identity && !this.quotaSnapshot && !this.quotaRequest && !this.quotaError) {
          // Saving before the paste debounce completes must still prime the saved connection.
          void LlmQuotaCache.refresh(this.context(), source, new LlmQuota(), true).catch(() => {})
        }
      }
      await this.load()
      if (this.editorCurrent(id, lifetime)) {
        if (close) this.closeEditor()
        else this.titleAction?.refresh()
      }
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
    const revision = this.editing.profile.sourceRevision
    this.stopProbe()
    this.busy = true
    const closeLoading = await openKomaBlockingLoading(this.getUIContext(), () => { this.OperationLoading(t('server_status_removing')) })
    try {
      const next = await KomaTranslationSettings.load(this.context())
      next.llmSources = next.llmSources.filter((source: KomaTranslationLlmSource): boolean =>
        source.profile.sourceProfileId !== id)
      // As in NextE, keep the missing binding explicit. Never silently use the first remaining source.
      await KomaTranslationSettings.saveSources(this.context(), next, { id, revision })
      if (this.editorCurrent(id, lifetime)) this.resetQuota()
      LlmCheckHistory.clear(this.context(), id)
      await LlmQuotaCache.write(this.context(), id)
      await ComicTranslationCodexUsageService.clearCachedSource(this.context(), id)
      await this.load()
      if (this.editorCurrent(id, lifetime)) this.closeEditor()
    } catch (_error) { if (this.editorCurrent(id, lifetime)) this.toast('reader_translation_settings_save_failed') }
    finally {
      closeLoading()
      if (this.active) this.busy = false
    }
  }

  private providerName(preset: LlmProviderPreset): string {
    if (preset.id === 'glm-cn') return t('llm_provider_glm_cn')
    if (preset.id === 'zai') return t('llm_provider_zai')
    return preset.name
  }

  private providers(gateway: boolean): LlmProviderPreset[] {
    const query = this.providerSearch.query.trim().toLowerCase()
    return LLM_PROVIDER_PRESETS.filter((preset: LlmProviderPreset): boolean => {
      const aliases = preset.id === 'glm-cn' || preset.id === 'zai' ? ' glm 智谱 智譜 zhipu' :
        (preset.id === 'siliconflow' ? ' 硅基流动 矽基流動' : '')
      return (preset.gateway === true) === gateway &&
        (this.providerName(preset) + ' ' + preset.id + aliases).toLowerCase().includes(query)
    })
  }

  private presetName(): string {
    if (this.isCodexSource()) return t('llm_source_type_codex')
    const preset = findLlmProviderPreset(this.editing.profile.providerPresetId)
    return preset ? this.providerName(preset) : ''
  }

  private isPreset(): boolean {
    return this.editing.profile.providerPresetId.length > 0
  }

  private canSave(): boolean {
    return !this.providerPending && !this.busy && !this.codexLoginBusy &&
      (!this.isPreset() || this.editing.apiKey.trim().length > 0)
  }

  private providerIcon(id: string): Resource | undefined {
    if (id === 'openai') return $r('app.media.llm_openai')
    if (id === 'deepseek') return $r('app.media.llm_deepseek')
    if (id === 'glm-cn') return $r('app.media.llm_glm_cn')
    if (id === 'zai') return $r('app.media.llm_zai')
    if (id === 'kimi') return $r('app.media.llm_kimi')
    if (id === 'gemini') return $r('app.media.llm_gemini')
    if (id === 'command-code') return $r('app.media.llm_command_code')
    if (id === 'opencode-go') return $r('app.media.llm_opencode_go')
    if (id === 'openrouter') return $r('app.media.llm_openrouter')
    if (id === 'siliconflow') return $r('app.media.llm_siliconflow')
    if (id === 'codex') return $r('app.media.llm_codex')
    return undefined
  }

  // Match ConciseListRow.IconPrefix. HDS masks its cover image slot even
  // at zero radius, clipping the corners of Z.ai and the dot on Kimi.
  @Builder
  private ProviderMark(id: string) {
    if (this.providerIcon(id) !== undefined) {
      Image(this.providerIcon(id)).width(22).height(22).objectFit(ImageFit.Contain)
    } else {
      SymbolGlyph($r('sys.symbol.cloud')).fontSize(22).fontColor([$r('sys.color.font_secondary')])
    }
  }

  // The picker owns only a temporary search. Editing and model management
  // stay on their settings routes, including when a selection is cancelled.
  private pick(preset?: LlmProviderPreset, codex: boolean = false): void {
    this.providerSheet = false
    this.chooseProvider(preset, codex)
  }

  private matchesProvider(key: string): boolean {
    return t(key).toLowerCase().includes(this.providerSearch.query.trim().toLowerCase())
  }

  private selectedProvider(id: string): boolean {
    return !this.providerPending &&
      (this.isCodexSource() ? id === 'codex' : this.editing.profile.providerPresetId === id)
  }

  @Builder
  private ProviderRow(id: string, title: string, preset?: LlmProviderPreset) {
    ConciseListRow({ title: title, prefixPaddingLeft: ThemeConstants.SPACE_MD,
      prefixBuilderParam: () => { this.ProviderMark(id) }, showChevron: false,
      trailingIcon: this.selectedProvider(id) ? $r('sys.symbol.checkmark') : undefined,
      trailingIconColor: ThemeConstants.BRAND_PRIMARY,
      trailingIconAction: () => { this.pick(preset, id === 'codex') },
      action: () => { this.pick(preset, id === 'codex') } })
  }

  @Builder
  private ProviderSection(gateway: boolean) {
    if (this.providers(gateway).length > 0) {
      ListItem() {
        GroupedListSection({ inModal: true, title: t(gateway ? 'llm_provider_gateways' : 'llm_provider_direct') }) {
          ForEach(this.providers(gateway), (item: LlmProviderPreset, index: number) => {
            if (index > 0) ListDivider()
            this.ProviderRow(item.id, this.providerName(item), item)
          }, (item: LlmProviderPreset): string => item.id)
        }
      }
    }
  }

  @Builder
  private ProviderPicker() {
    KomaModalScaffold({ title: t('llm_provider_choose'), onClose: () => { this.providerSheet = false },
      titleSearch: this.providerSearch, keepScrollInContent: true,
      titleBottom: { builder: () => {}, builderComponent: this.providerSearchContent,
        height: SEARCH_TITLE_BOTTOM_HEIGHT, showType: BottomBuilderShowType.DIRECTLY_SHOW } }) {
      this.ProviderSection(false)
      this.ProviderSection(true)
      if (this.matchesProvider('llm_source_custom') || this.matchesProvider('llm_source_type_codex')) {
        ListItem() {
          GroupedListSection({ inModal: true }) {
            if (this.matchesProvider('llm_source_custom')) {
              this.ProviderRow('', t('llm_source_custom'))
            }
            if (this.matchesProvider('llm_source_type_codex')) {
              if (this.matchesProvider('llm_source_custom')) ListDivider()
              this.ProviderRow('codex', t('llm_source_type_codex'))
            }
          }
        }
      } else if (!this.providers(false).length && !this.providers(true).length) {
        ListItem() {
          KomaEmptyState({ title: t('search_empty_results_title') })
        }
      }
    }
  }

  @Builder
  private KeyField() {
    Row({ space: ThemeConstants.SPACE_SM }) {
      KomaFormTextField({ label: t('llm_source_api_key'), value: this.editing.apiKey, isPassword: true, automaticInputFill: false,
        onInputBlur: () => { void this.refreshQuota() }, submit: () => { void this.refreshQuota() },
        change: (value: string) => { if (!this.busy) this.edit('key', value) } }).layoutWeight(1)
      KomaIconButton({ accessibilityLabel: this.probeLabel(), loading: this.checking.includes(''),
        icon: this.connectionIcon(), controlSize: ThemeConstants.BUTTON_HEIGHT,
        action: () => { this.inspectConnection() } }).id('connection-check')
    }.width('100%').alignItems(VerticalAlign.Bottom)
  }

  private resetCatalog(): void {
    this.stopProbe()
    this.catalogGeneration++
    this.catalogLoading = false
    this.sessionCatalog = undefined
    clearTimeout(this.loadingTimer)
    this.showSpinner = false
    this.catalogModels = []
    if (this.titleAction?.page === 'models') this.titleAction.search.updateQuery('')
    this.catalogStatus = ''
  }

  private pendingCatalog?: Promise<void>

  private fetchCatalog(pull: boolean = false, cached?: string[]): Promise<void> {
    if (this.pendingCatalog) return this.pendingCatalog
    const request = this.readCatalog(pull, cached).finally((): void => { this.pendingCatalog = undefined })
    this.pendingCatalog = request
    return request
  }

  private async readCatalog(pull: boolean, cached?: string[]): Promise<void> {
    if (!this.editing.profile.capabilities.modelCatalog) { this.catalogStatus = 'llm_manual_id'; return }
    const generation = ++this.catalogGeneration
    const lifetime = this.editorLifetime
    const id = this.editing.profile.sourceProfileId
    this.catalogStatus = ''
    this.catalogLoading = true
    if (!pull && this.catalogModels.length === 0) this.loadingTimer = setTimeout(() => {
      if (this.active && this.catalogGeneration === generation && this.catalogLoading) this.showSpinner = true
    }, 250)
    try {
      // Reused and newly fetched lists need the same credential scope and
      // capability checks. A failed identity lookup must offer a real retry.
      KomaTranslationSettings.bindModelCatalog(this.editing)
      const source = this.editing.copy()
      const models = cached !== undefined ? cached.slice() : this.isCodexSource() ?
        await ComicTranslationModelCatalogService.fetchSource(this.context(), id) :
        await ComicTranslationModelCatalogService.fetchApi(source, new DefaultComicModelCatalogHttpTransport(), this.context())
      if (this.editorCurrent(id, lifetime) && generation === this.catalogGeneration) {
        this.catalogModels = models
        this.titleAction.remember(models)
        if (!models.length) this.catalogStatus = 'comment_translation_models_empty'
        else if (!this.titleAction.chooseModel && !this.isCodexSource() &&
          !models.some((model: string) => LlmModelRoutes.api(source.profile, model).length > 0)) {
          this.catalogStatus = 'llm_no_model_api'
        } else if (this.titleAction.chooseModel && !models.some((model: string) => !this.choiceProblem(model))) {
          const remaining = models.filter((model: string) => !source.profile.modelDisabled(model))
          this.catalogStatus = !remaining.length ? 'llm_model_blocked' :
            (remaining.some((model: string) => this.choiceProblem(model) === 'llm_no_vision_models') ?
              'llm_no_vision_models' : 'llm_no_model_api')
        }
      }
    } catch (_error) {
      if (this.editorCurrent(id, lifetime) && generation === this.catalogGeneration) {
        // Disabled IDs can be the only rows while discovery is offline. Keep
        // the failure so re-enabling the last one reveals the normal retry.
        this.catalogStatus = 'reader_translation_model_catalog_failed'
        if (this.visibleModels.length) this.toast(this.catalogStatus)
      }
    } finally {
      if (generation === this.catalogGeneration) {
        clearTimeout(this.loadingTimer)
        this.showSpinner = false
        this.catalogLoading = false
      }
    }
  }

  // Read reactive state in the builder itself. A list passed as a value
  // parameter would keep the empty snapshot from before the response.
  @Computed
  get visibleModels(): string[] {
    const query = this.modelQuery.trim().toLowerCase()
    if (this.titleAction.chooseModel) {
      return this.catalogModels.filter((id: string) => !this.choiceProblem(id) && id.toLowerCase().includes(query))
    }
    // Keep blocked IDs accessible even if discovery fails or the model was delisted.
    const items = this.catalogModels.concat(this.editing.profile.disabledModelIds.filter(
      (id: string): boolean => !this.catalogModels.includes(id)))
    return items.filter((id: string): boolean => id.toLowerCase().includes(query) &&
      (this.isCodexSource() || this.editing.profile.modelDisabled(id) ||
        LlmModelRoutes.api(this.editing.profile, id).length > 0))
  }

  private choiceProblem(id: string): string {
    const p = this.editing.profile
    if (p.modelDisabled(id)) return 'llm_model_blocked'
    if (this.isCodexSource()) return ''
    if (!LlmModelRoutes.api(p, id)) return 'llm_no_model_api'
    if (this.titleAction.requireImage && !LlmModelRoutes.acceptsImage(p, id)) return 'llm_no_vision_models'
    return ''
  }

  @Builder
  private Choice(id: string) {
    if (this.choiceProblem(id)) {
      ConciseListRow({ title: t(this.choiceProblem(id)), wrapTitle: true, showChevron: false })
    } else {
      ConciseListRow({ title: id, wrapTitle: true, showChevron: false,
        trailingIcon: this.titleAction.selectedModel === id ? $r('sys.symbol.checkmark') : undefined,
        action: () => {
          if ((!this.titleAction.catalogOnly || this.catalogModels.includes(id)) &&
            this.titleAction.chooseModel?.(id)) this.popPage()
        } })
    }
  }

  private setModelEnabled(id: string, enabled: boolean): void {
    if (this.busy || id.length === 0) return
    const disabled = this.editing.profile.modelDisabled(id)
    if (disabled !== enabled) return
    if (!enabled) this.stopProbe(id)
    const source = this.editing.copy()
    if (enabled) source.profile.disabledModelIds = source.profile.disabledModelIds.filter(
      (model: string): boolean => model !== id)
    else source.profile.disabledModelIds.push(id)
    this.editing = source
    this.titleAction.updateDisabled(source.profile.disabledModelIds)
  }

  private hasQuota(): boolean {
    return this.editing.apiKey.trim().length > 0 && LlmQuota.supported(this.editing.profile.providerPresetId)
  }

  private resetQuota(): void {
    clearTimeout(this.pasteTimer)
    if (this.quotaRequest) LlmQuotaCache.discardDraft(this.quotaRequest)
    this.quotaRequest = ''
    this.quotaDirty = false
    this.quotaSnapshot = undefined
    this.quotaError = ''
  }

  // As with Codex, render the last known snapshot first. Never send a key on each keystroke.
  private async refreshQuota(manual: boolean = false): Promise<void> {
    if (!this.active || this.quotaRequest || (!manual && !this.quotaDirty) ||
      !this.hasQuota() || this.titleAction.page !== 'connection') return
    this.quotaDirty = false
    const source = this.editing.copy()
    const id = source.profile.sourceProfileId
    const identity = LlmQuotaCache.identity(source)
    if (this.quotaSnapshot?.identity !== identity) {
      this.quotaSnapshot = LlmQuotaCache.read(this.context(), id, identity)
    }
    const lifetime = this.editorLifetime
    this.quotaRequest = identity
    try {
      const snapshot = await LlmQuotaCache.refresh(this.context(), source, new LlmQuota(),
        identity === this.savedQuotaIdentity)
      if (!this.editorCurrent(id, lifetime) || this.quotaRequest !== identity) return
      this.quotaSnapshot = snapshot
      this.quotaError = ''
    } catch (e) {
      if (!this.editorCurrent(id, lifetime) || this.quotaRequest !== identity) return
      const reason = (e as Error).message
      this.quotaError = normalizeQuotaErrorCode(reason) || 'unavailable'
    } finally {
      if (this.quotaRequest === identity) this.quotaRequest = ''
    }
  }

  // A child route never commits its draft. Only a test against an already
  // saved identity may update local history before the editor is saved.
  private recordCheck(receipt: CheckReceipt): void {
    this.receipts = LlmCheckHistory.record(this.receipts, receipt)
    if (this.titleAction.page === 'models') this.titleAction.rememberCheck(receipt)
    else if (this.savedCheckIdentity && this.savedCheckIdentity === LlmCheckHistory.identity(this.editing)) {
      LlmCheckHistory.save(this.context(), this.editing, this.receipts)
    }
  }

  private receipt(model: string): CheckReceipt | undefined {
    return this.receipts.find((item: CheckReceipt): boolean => item.model === model)
  }

  private checkText(result: string): string {
    if (result === 'emptylist') return t('comment_translation_models_empty')
    if (result === 'public') return t(this.editing.apiKey.trim() ? 'llm_check_public' : 'llm_check_catalog')
    return t('llm_check_' + result)
  }

  private checkSummary(model: string): string {
    const item = this.receipt(model)
    if (!item) return t('llm_check_pending')
    return this.checkText(item.result) +
      (item.elapsed >= 0 ? ' · ' + item.elapsed + ' ms' : '')
  }

  private connectionIcon(): Resource {
    const status = this.receipt('')?.result
    if (!status) return $r('sys.symbol.waveform_path_ecg_magnifyingglass')
    if (status === 'public') return $r('sys.symbol.info_circle')
    if (status === 'verified' || status === 'account') return $r('sys.symbol.checkmark_circle')
    return $r('sys.symbol.exclamationmark_circle')
  }

  private inspectConnection(): void {
    if (this.probes.has('')) return
    const receipt = this.receipt('')
    if (!receipt) { void this.checkConnection(); return }
    const lifetime = this.editorLifetime
    this.getUIContext().showAlertDialog(komaAlertOptions({
      title: t('llm_check_last'),
      message: this.checkSummary('') + '\n' + appDateTime(receipt.at),
      primaryButton: { value: t('common_close'), action: () => {} },
      secondaryButton: { value: t('llm_check_again'), action: () => {
        if (this.active && this.editorLifetime === lifetime && this.receipt('') === receipt) void this.checkConnection()
      } },
    }))
  }

  private probeLabel(): string {
    if (this.checking.includes('')) return t('server_status_testing')
    if (this.receipt('')) return t('llm_check_last') + ' · ' + this.checkSummary('')
    if (this.isCodexSource() || !this.editing.profile.capabilities.modelCatalog) return t('llm_check_action')
    return t(this.isPreset() || this.editing.apiKey.trim() ? 'llm_check_key' : 'llm_check_directory')
  }

  private stopProbe(model?: string): void {
    if (model !== undefined) {
      this.probes.get(model)?.cancel()
      this.probes.delete(model)
    } else {
      this.probes.forEach((check: LlmConnectionCheck) => { check.cancel() })
      this.probes.clear()
    }
    this.checking = Array.from(this.probes.keys())
  }

  // Each probe owns only its own glyph. No modal and no page-wide busy state.
  private async checkConnection(model: string = ''): Promise<void> {
    if (this.probes.has(model) || this.busy || this.providerPending || (model && this.editing.profile.modelDisabled(model))) return
    if (this.isPreset() && !this.editing.apiKey.trim()) { this.toast('llm_check_missing'); return }
    if (!this.isCodexSource() && !this.editing.profile.baseUrl.trim()) { this.toast('llm_check_invalid'); return }
    const check = new LlmConnectionCheck()
    this.probes.set(model, check)
    this.checking = Array.from(this.probes.keys())
    const source = this.editing.copy()
    const lifetime = this.editorLifetime
    const start = Date.now()
    let result = 'network'
    try {
      if (this.isCodexSource()) {
        result = await this.refreshCodexUsage()
      } else {
        result = await check.run(source, model)
      }
    } catch (_) {
      result = 'network'
    } finally {
      if (this.probes.get(model) === check) {
        this.probes.delete(model)
        this.checking = Array.from(this.probes.keys())
        if (this.editorCurrent(source.profile.sourceProfileId, lifetime)) {
          const elapsed = Date.now() - start
          if (!['invalid', 'missing', 'manual'].includes(result)) {
            this.recordCheck({ model: model, result: result, at: Date.now(), elapsed: Math.max(0, elapsed) })
          }
          this.showToast((model ? model + ' · ' : '') + this.checkText(result))
        }
      }
    }
  }

  private confirmTrial(model: string): void {
    if (this.probes.has(model) || this.editing.profile.modelDisabled(model) || this.isCodexSource()) return
    if (this.isPreset() && !this.editing.apiKey.trim()) { this.toast('llm_check_missing'); return }
    const draft = this.editing
    const lifetime = this.editorLifetime
    this.getUIContext().showAlertDialog(komaAlertOptions({
      title: t('llm_check_trial'),
      message: (this.receipt(model) ? t('llm_check_last') + ' · ' + appDateTime(this.receipt(model)!.at) +
        '\n' + this.checkSummary(model) + '\n\n' : '') + AppStrings.format('llm_check_prompt', model),
      primaryButton: { value: t('common_cancel'), action: () => {} },
      secondaryButton: { value: t('llm_check_trial'), action: () => {
        if (this.editing === draft && this.editorCurrent(draft.profile.sourceProfileId, lifetime)) {
          void this.checkConnection(model)
        }
      } },
    }))
  }

  @Builder
  private TrialButton(model: string) {
    if (!this.isCodexSource() && LlmModelRoutes.api(this.editing.profile, model).length > 0) {
      KomaIconButton({ loading: this.checking.includes(model), accessibilityLabel: t('llm_check_trial') + ' ' + model + ' · ' + this.checkSummary(model),
        icon: !this.receipt(model) ? $r('sys.symbol.waveform_path_ecg_magnifyingglass') :
          (this.receipt(model)?.result === 'model' ? $r('sys.symbol.checkmark_circle') : $r('sys.symbol.exclamationmark_circle')),
        isEnabled: !this.editing.profile.modelDisabled(model),
        action: () => { this.confirmTrial(model) } })
    }
  }

  @Builder
  private ModelAccess() {
    // The HDS title owns search. Pull-to-refresh and virtual rows share its route scroller.
    PullRefreshListScaffold({ titleSearch: this.titleAction.search, scroller: this.modelScroller, listSpace: ThemeConstants.SPACE_MD,
      reserveSystemSafeArea: !this.inModal,
      surfaceColor: this.inModal ? Color.Transparent : ThemeConstants.BG_SUB,
      pinnedOverlayHeight: SEARCH_TITLE_BOTTOM_HEIGHT,
      onRefresh: (): Promise<void> => this.fetchCatalog(true) }) {
      if (this.showSpinner && this.visibleModels.length === 0) {
        ListItem() {
          Row() {
            LoadingProgress().width(32).height(32)
          }.width('100%').height('60%').justifyContent(FlexAlign.Center)
        }
      }
      if (this.catalogStatus.length > 0 && !this.modelQuery.trim() && !this.visibleModels.length) {
        ListItem() {
          KomaEmptyState({ title: t(this.catalogStatus),
            actionLabel: t('common_retry'),
            showAction: this.catalogStatus === 'reader_translation_model_catalog_failed',
            action: () => { void this.fetchCatalog() } })
        }
      }
      if (this.visibleModels.length > 0) {
        ListItemGroup() {
          Repeat<string>(this.visibleModels)
            .each((model: RepeatItem<string>) => {
              ListItem() {
                GroupedListRowSurface({ first: model.index === 0, last: model.index === this.visibleModels.length - 1 }) {
                  if (this.titleAction.chooseModel) {
                    this.Choice(model.item)
                  } else {
                    ConciseListRow({ title: model.item, wrapTitle: true, hasSwitch: true, showChevron: false,
                      titlePreviewBuilder: () => { this.TrialButton(model.item) },
                      checked: !this.editing.profile.modelDisabled(model.item),
                      switchAction: (value: boolean) => { this.setModelEnabled(model.item, value) } })
                  }
                  if (model.index < this.visibleModels.length - 1) { ListDivider() }
                }
              }
            })
            .key((id: string) => id)
            .virtualScroll({ reusable: false })
        }
      } else if (!this.catalogLoading && this.titleAction.catalogOnly && this.modelQuery.trim().length > 0) {
        ListItem() {
          KomaEmptyState({ title: t(this.catalogStatus || 'search_empty_results_title'),
            actionLabel: t('common_retry'), showAction: this.catalogStatus === 'reader_translation_model_catalog_failed',
            action: () => { void this.fetchCatalog() } })
        }
      } else if (!this.catalogLoading && !this.titleAction.catalogOnly &&
        LlmSourceProfileContract.canonicalText(this.modelQuery, MAX_LLM_MODEL_ID_CHARS).length > 0) {
        ListItem() {
          GroupedListSection({ inModal: this.inModal }) {
            if (this.titleAction.chooseModel) {
              this.Choice(this.modelQuery.trim())
            } else {
              ConciseListRow({ title: this.modelQuery.trim(), wrapTitle: true, showChevron: false,
                titlePreviewBuilder: () => { this.TrialButton(this.modelQuery.trim()) },
                hasSwitch: true, checked: true, switchAction: (enabled: boolean) => {
                  this.setModelEnabled(this.modelQuery.trim(), enabled)
                } })
            }
          }
        }
      }
    }
  }

  // 行尾槽只转调 @Builder，确保 ArkUI 负责实例化按钮并更新加载状态。
  @Builder
  private CodexConnectionCheckButton() {
    KomaIconButton({ loading: this.checking.includes(''), accessibilityLabel: this.probeLabel(),
      icon: this.connectionIcon(), action: () => { this.inspectConnection() } })
  }

  @Builder
  private ConnectionFields() {
    Column({ space: ThemeConstants.SPACE_LG }) {
      GroupedListSection({ inModal: this.inModal }) {
        ConciseListRow({ title: t('llm_provider_label'),
          prefixPaddingLeft: ThemeConstants.SPACE_MD,
          prefixBuilderParam: () => {
            this.ProviderMark(this.isCodexSource() ? 'codex' : this.editing.profile.providerPresetId)
          },
          trailingText: this.providerPending ? t('llm_provider_choose') : (this.presetName() || t('llm_source_custom')),
          isEnabled: !this.busy && !this.codexLoginBusy && !this.codexConnected,
          action: () => {
            this.getUIContext().getFocusController().clearFocus()
            if (!this.providerSearchContent || this.providerSearchContent.isDisposed()) {
              this.providerSearchContent = new ComponentContent<SearchRouteChromeState>(this.getUIContext(),
                wrapBuilder<[SearchRouteChromeState]>(ProviderSearchTitleFieldContentBuilder), this.providerSearch)
            }
            this.providerSearch.updateQuery('')
            this.providerSheet = true
          } })
      }
      GroupedListSection({ inModal: this.inModal }) {
        Column({ space: ThemeConstants.SPACE_MD }) {
          KomaFormTextField({ label: t('llm_source_name'), value: this.editing.profile.displayName,
            placeholder: this.presetName(),
            change: (value: string) => { if (!this.busy) this.edit('name', value) } })
          if (!this.providerPending && !this.isCodexSource()) {
            if (!this.isPreset()) {
              KomaFormTextField({ label: t('llm_source_base_url'), value: this.editing.profile.baseUrl,
                change: (value: string) => { if (!this.busy) this.edit('url', value) } })
            }
            this.KeyField()
          }
        }.padding(ThemeConstants.SPACE_MD)
      }
      if (!this.providerPending && !this.isPreset()) {
        if (this.isCodexSource()) {
          GroupedListSection({ inModal: this.inModal }) {
            ConciseListRow({ title: t(this.codexConnected ? 'llm_source_codex_account' : 'comic_translation_codex_login'),
              subtitle: this.codexStatusSubtitle(), wrapTitle: true, subtitleMaxLines: 2147483647,
              leadingIcon: $r('sys.symbol.person'), showChevron: false,
              trailingText: this.codexConnected ? t('comic_translation_codex_connected') :
                (this.codexLoginBusy && this.codexUserCode.length > 0 ? t('llm_source_codex_copy_code') : ''),
              isEnabled: !this.busy, action: () => { this.codexAccountAction() } })
          }
          Text(t('comic_translation_codex_experimental_hint'))
            .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
            .fontColor(ThemeConstants.TEXT_SECONDARY)
            .width('100%')
        } else {
          GroupedListSection({ inModal: this.inModal, title: t('llm_supported_apis') }) {
            ConciseListRow({ title: 'Chat Completions', wrapTitle: true, hasSwitch: true, showChevron: false,
              checked: this.editing.profile.capabilities.chatCompletions,
              switchAction: (value: boolean) => { if (!this.busy) this.capability('chat', value) } })
            ListDivider()
            ConciseListRow({ title: 'Responses', wrapTitle: true, hasSwitch: true, showChevron: false,
              checked: this.editing.profile.capabilities.responses,
              switchAction: (value: boolean) => { if (!this.busy) this.capability('responses', value) } })
            ListDivider()
            ConciseListRow({ title: t('llm_source_support_manga'), wrapTitle: true, hasSwitch: true, showChevron: false,
              checked: this.editing.profile.capabilities.imageInput,
              switchAction: (value: boolean) => { if (!this.busy) this.capability('image-input', value) } })
            ListDivider()
            ConciseListRow({ title: t('llm_source_support_catalog'), wrapTitle: true, hasSwitch: true, showChevron: false,
              checked: this.editing.profile.capabilities.modelCatalog,
              switchAction: (value: boolean) => { if (!this.busy) this.capability('catalog', value) } })
          }
        }
      }
      if ((!this.isCodexSource() && this.editing.profile.baseUrl.length > 0) || this.codexConnected) {
        GroupedListSection({ inModal: this.inModal }) {
          if (this.isCodexSource()) {
            ConciseListRow({ title: t('llm_check_action'), showChevron: false,
              suffixBuilderParam: () => { this.CodexConnectionCheckButton() },
              action: () => { this.inspectConnection() } })
            ListDivider()
          }
          ConciseListRow({ title: t('llm_model_available'), leadingIcon: $r('sys.symbol.list_square'),
            isEnabled: !this.busy, action: () => { this.openModels() } })
        }
      }
      if (this.isCodexSource() && this.codexConnected && this.codexAccountId.length > 0) {
        ModelProviderUsage({ inModal: this.inModal, lines: this.codexMeters,
          refreshing: this.codexUsageRefreshing, refresh: () => { void this.refreshCodexUsage() }, plan: this.codexUsage?.planType ?? '',
          updatedAt: this.codexUsage?.fetchedAtMs ?? 0, errorCode: this.quotaError ||
            (this.codexUsage && !this.codexMeters.length ? 'unavailable' : '') })
      } else if (this.hasQuota() && !this.quotaDirty) {
        ModelProviderUsage({ inModal: this.inModal, lines: this.quotaSnapshot?.lines ?? [],
          refreshing: this.quotaRequest.length > 0, refresh: () => { void this.refreshQuota(true) },
          updatedAt: this.quotaSnapshot?.at ?? 0, errorCode: this.quotaError })
      }
      if (this.savedConnection) {
        KomaActionButton({ label: t('common_delete'), fullWidth: true, isEnabled: !this.busy && !this.codexLoginBusy,
          action: () => { this.confirmDelete() } })
      }
    }.padding({ top: ThemeConstants.SPACE_LG, bottom: ThemeConstants.SPACE_LG })
      .bindSheet($$this.providerSheet, this.ProviderPicker, komaModalSheetOptions({
        height: SheetSize.LARGE, showClose: false,
      }))
  }

  @Monitor('titleAction.requestId')
  private addConnection(): void {
    if (!this.titleAction.enabled) return
    if (this.titleAction.page === 'models') return
    if (this.titleAction.page === 'connection') void this.saveSource()
    else this.openEditor(null)
  }

  @Builder
  private Registry() {
    Column({ space: ThemeConstants.SPACE_LG }) {
      if (this.settings.llmSources.length > 0) {
        GroupedListSection({ inModal: this.inModal }) {
          ForEach(this.settings.llmSources, (source: KomaTranslationLlmSource, index: number) => {
            if (index > 0) ListDivider()
            ConciseListRow({ title: source.profile.displayName, wrapTitle: true,
              prefixPaddingLeft: ThemeConstants.SPACE_MD,
              prefixBuilderParam: () => {
                this.ProviderMark(source.profile.sourceType === LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL ?
                  'codex' : source.profile.providerPresetId)
              },
              action: () => { this.openEditor(source) } })
          }, (source: KomaTranslationLlmSource): string => source.profile.sourceProfileId + '/' + source.profile.sourceRevision.toString())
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
  }

  build() {
    if (this.titleAction.page === 'models') {
      this.ModelAccess()
    } else if (this.titleAction.page === 'connection') {
      this.ConnectionFields()
    } else {
      this.Registry()
    }
  }
}
