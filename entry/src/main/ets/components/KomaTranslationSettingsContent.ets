import { util } from '@kit.ArkTS'
import { common, Want } from '@kit.AbilityKit'
import { SymbolGlyphModifier } from '@kit.ArkUI'
import { AppStrings } from '../i18n/AppStrings'
import { appMembership } from '../membership/MembershipService'
import { ThemeConstants } from '../theme/ThemeConstants'
import { FormTitleActionState } from '../state/FormTitleActionState'
import { komaSheetOptions, komaToastOptions, komaAlertOptions, komaCustomDialogOptions } from '../theme/KomaPopupOptions'
import { KomaModalScaffold, komaModalSheetOptions } from './KomaModalScaffold'
import { MarkdownContent } from './MarkdownContent'
import { COMIC_VISUAL_ROUTE_KOHARU } from '../readerTranslation/settings/KoharuServerEndpoint'
import { KoharuWholePageRenderBackend } from '../readerTranslation/services/KoharuWholePageRenderBackend'
import { ConciseListRow } from './ui/ConciseListRow'
import { GroupedListSection, ListDivider } from './ui/GroupedListSection'
import { KomaFormTextField } from './ui/KomaFormTextField'
import { KomaTextInputDialog } from './ui/KomaTextInputDialog'
import { KomaEmptyState } from './ui/KomaEmptyState'
import { openKomaBlockingLoading } from './ui/KomaBlockingLoading'
import { KomaTranslationConfiguration, MAX_COMIC_TRANSLATION_CONFIGURATIONS, MAX_COMIC_TRANSLATION_CONFIGURATION_NAME,
  KomaTranslationSettings, KomaTranslationSettingsSnapshot, KomaTranslationSettingsState,
  connectKomaTranslationSettings } from '../readerTranslation/KomaTranslationSettings'
import { ComicTranslationModelService } from '../readerTranslation/services/ComicTranslationModelService'
import { ToriiFontCatalog, ToriiFontOption, ToriiTranslatorModel, ToriiTranslatorModelCatalog } from '../readerTranslation/settings/ComicVisualProviderSettings'
import { ToriiCreditsService, ToriiCreditsSnapshot } from '../readerTranslation/services/ToriiCreditsService'
import { MangaTranslatorUiSidecarConfig } from '../readerTranslation/services/MangaTranslatorUiSidecarBackend'
import { MangaTranslatorUiSidecarConnectionService } from '../readerTranslation/services/MangaTranslatorUiSidecarConnectionService'
import { KomaTranslationLlmSource } from '../readerTranslation/KomaTranslationLlmSource'
import { supportsMangaTranslation, LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL } from '../readerTranslation/model/LlmSourceProfile'
import { CodexOAuthTokenCodec } from '../readerTranslation/services/CodexOAuthTokenCodec'
import { ComicTranslationModelCatalogService } from '../readerTranslation/services/ComicTranslationModelCatalogService'
import { ToriiWholePageLiveEvaluationService, ToriiWholePageLiveEvaluationReport } from '../readerTranslation/services/ToriiWholePageLiveEvaluationService'
import { ComicTranslationLiveEvaluationService, ComicTranslationLiveEvaluationReport } from '../readerTranslation/services/ComicTranslationLiveEvaluationService'
import { KomaTranslationEvaluationContent } from './KomaTranslationEvaluationContent'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'

const KOMA_GUIDE_URL: string = 'https://github.com/honjow/Koma/blob/master/docs/'
const MANGA_TRANSLATOR_GUIDE: string = 'manga-translation-self-hosted.md'
const KOHARU_GUIDE: string = 'manga-translation-koharu.md'

function t(key: string): string { return AppStrings.get(key) }

/** The destination owns the draft. Opening the shared service list never submits it. */
@ComponentV2
export struct KomaTranslationSettingsContent {
  @Param inModal: boolean = false
  @Param titleAction: FormTitleActionState = new FormTitleActionState()
  @Event onClose: () => void = () => {}
  @Event onOpenSources: () => void = () => {}
  @Local private draft: KomaTranslationSettingsSnapshot = new KomaTranslationSettingsSnapshot()
  @Local private translationState: KomaTranslationSettingsState = connectKomaTranslationSettings()
  @Local private ready: boolean = false
  @Local private loadFailed: boolean = false
  @Local private saving: boolean = false
  @Local private modelInstalled: boolean = false
  @Local private modelStatusLoading: boolean = false
  @Local private modelDownloading: boolean = false
  @Local private toriiCredits: ToriiCreditsSnapshot | null = null
  @Local private creditsRefreshing: boolean = false
  @Local private connectionRunning: boolean = false
  @Local private connectionMessage: string = ''
  @Local private koharuChecking: boolean = false
  @Local private koharuConnectionMessage: string = ''
  @Local private guideShown: boolean = false
  @Local private guideFile: string = MANGA_TRANSLATOR_GUIDE
  @Local private guideMarkdown: string = ''
  @Local private modelOptions: string[] = []
  @Local private fetchingModels: boolean = false
  @Local private evaluationRunning: boolean = false
  @Local private evaluationReport: ComicTranslationLiveEvaluationReport | null = null
  @Local private toriiEvaluationReport: ToriiWholePageLiveEvaluationReport = new ToriiWholePageLiveEvaluationReport()
  @Local private evaluationShown: boolean = false
  @Local private configurationNameDraft: string = ''
  private creatingConfiguration: boolean = false
  private configurationDialogId: number = -1
  private configurationDialogOpening: boolean = false
  private modelStatusLoaded: boolean = false
  private active: boolean = false
  private lifetime: number = 0
  private handledSaveRequest: number = 0
  private savedConfigurationIdentity: string = ''
  private connectedCodexSources: Set<string> = new Set<string>()

  aboutToAppear(): void {
    this.active = true
    const lifetime = ++this.lifetime
    void this.load(lifetime)
  }

  aboutToDisappear(): void {
    this.active = false
    this.titleAction.enabled = false
    this.lifetime += 1
    this.closeConfigurationDialog()
  }

  @Monitor('ready', 'saving')
  private publishSaveAvailability(): void { this.titleAction.enabled = this.active && this.ready && !this.saving }

  @Monitor('titleAction.requestSeq')
  private handleSaveRequest(): void {
    if (this.titleAction.requestSeq <= this.handledSaveRequest) return
    this.handledSaveRequest = this.titleAction.requestSeq
    if (this.active && this.ready && !this.saving) void this.save()
  }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  @Monitor('translationState.revision')
  private sourceProfilesChanged(): void {
    if (this.active && this.ready) void this.reloadSourceProfiles(this.lifetime)
  }

  private async reloadSourceProfiles(lifetime: number): Promise<void> {
    try {
      const current = await KomaTranslationSettings.load(this.context())
      if (!this.active || lifetime !== this.lifetime || current.revision !== this.translationState.revision) return
      const previousSource = this.draft.textSource()?.profile
      const next = this.draft.copy()
      this.connectedCodexSources.clear()
      current.llmSources.forEach((source: KomaTranslationLlmSource) => {
        if (CodexOAuthTokenCodec.parse(source.codexTokens) !== null) this.connectedCodexSources.add(source.profile.sourceProfileId)
        source.codexTokens = ''
      })
      next.revision = current.revision
      next.llmSources = current.llmSources
      const nextSource = next.textSource()?.profile
      if (previousSource?.sourceRevision !== nextSource?.sourceRevision) this.modelOptions = []
      this.draft = next
    } catch (_error) { if (this.active && lifetime === this.lifetime) this.toast('reader_translation_settings_load_failed') }
  }

  private async load(lifetime: number): Promise<void> {
    this.loadFailed = false
    try {
      const value = await KomaTranslationSettings.load(this.context())
      if (!this.active || lifetime !== this.lifetime) return
      this.connectedCodexSources.clear()
      value.llmSources.forEach((source: KomaTranslationLlmSource) => {
        if (CodexOAuthTokenCodec.parse(source.codexTokens) !== null) {
          this.connectedCodexSources.add(source.profile.sourceProfileId)
        }
        source.codexTokens = ''
      })
      this.savedConfigurationIdentity = value.configurationIdentity()
      this.draft = value
      this.ready = true
      if (value.route === 'torii_whole_page') void this.loadToriiCredits(lifetime, value.toriiApiKey)
      void this.loadModelStatus(lifetime)
    } catch (_error) {
      if (this.active && lifetime === this.lifetime) this.loadFailed = true
    }
  }

  private async loadModelStatus(lifetime: number): Promise<void> {
    if (this.draft.route !== 'local' || this.modelStatusLoaded || this.modelStatusLoading) return
    this.modelStatusLoading = true
    try {
      const installed = await ComicTranslationModelService.isInstalled(this.context())
      if (this.active && lifetime === this.lifetime) {
        this.modelInstalled = installed
        this.modelStatusLoaded = true
      }
    } catch (_error) {
      if (this.active && lifetime === this.lifetime) this.toast('reader_translation_settings_load_failed')
    } finally {
      if (this.active && lifetime === this.lifetime) this.modelStatusLoading = false
    }
  }

  private async loadToriiCredits(lifetime: number, key: string): Promise<void> {
    if (key.length === 0) return
    try {
      const cached = await ToriiCreditsService.cached(this.context(), key)
      if (!this.active || lifetime !== this.lifetime || this.draft.route !== 'torii_whole_page' ||
        this.draft.toriiApiKey !== key) return
      this.toriiCredits = cached
      void this.refreshCredits()
    } catch (_error) {
      if (this.active && lifetime === this.lifetime) this.toast('comic_torii_credits_failed')
    }
  }

  private toast(key: string): void {
    try {
      this.getUIContext().getPromptAction().showToast(komaToastOptions({ message: t(key) }))
    } catch (_error) {
      // Presenting feedback cannot turn a completed model installation into a failure.
      DiagnosticLogger.warn('comic-translation', 'toast_failed', 'reason=unavailable')
    }
  }

  private draftTextConfigured(): boolean {
    const source = this.draft.textSource()
    if (source?.profile.sourceType !== LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL) return this.draft.textConfigured()
    return supportsMangaTranslation(source.profile, this.draft.multimodal) && this.draft.apiModel.length > 0 &&
      this.connectedCodexSources.has(source.profile.sourceProfileId)
  }

  private edit(key: string, value: string): void {
    if (this.saving) return
    const next = this.draft.copy()
    if (key === 'api-url') next.apiBaseUrl = value.trim()
    if (key === 'api-key') next.apiKey = value.trim()
    if (key === 'model') next.apiModel = value.trim()
    if (key === 'sidecar-url') next.sidecarUrl = value.trim()
    if (key === 'username') next.sidecarUsername = value.trim()
    if (key === 'password') next.sidecarPassword = value
    if (key === 'koharu-url') next.koharuUrl = value.trim()
    if (key === 'koharu-token') next.koharuToken = value.trim()
    if (key === 'koharu-url' || key === 'koharu-token' || key === 'route') this.koharuConnectionMessage = ''
    if (key === 'torii-key') { next.toriiApiKey = value.trim(); this.toriiCredits = null }
    if (key === 'route') next.route = value
    if (key === 'source-language') next.sourceLanguage = value
    if (key === 'target-language') next.targetLanguage = value
    if (key === 'torii-model') next.toriiModel = value
    if (key === 'torii-font') next.toriiFont = value
    if (key === 'reasoning') next.reasoningEffort = value
    if (key === 'detection') next.detectionProfile = value
    if (key === 'inpainting') next.inpaintingProfile = value
    if (key === 'target-language') next.toriiFont = ToriiFontCatalog.effectiveFontId(next.toriiFont, value)
    if (key === 'sidecar-url' || key === 'username' || key === 'password' || key === 'detection' || key === 'inpainting') this.connectionMessage = ''
    this.draft = next
    if (key === 'route') void this.loadModelStatus(this.lifetime)
    this.evaluationReport = null
    this.toriiEvaluationReport = new ToriiWholePageLiveEvaluationReport()
  }

  private manageModels(): void {
    if (!this.ready || this.modelDownloading || this.modelStatusLoading) return
    this.getUIContext().showAlertDialog(komaAlertOptions({
      title: t(this.modelInstalled ? 'comic_local_detector_remove_title' : 'comic_local_detector_install_title'),
      message: t(this.modelInstalled ? 'comic_local_detector_remove_message' : 'comic_local_detector_install_message'),
      primaryButton: { value: t('common_cancel'), action: () => {} },
      secondaryButton: {
        value: t(this.modelInstalled ? 'comic_local_detector_remove' : 'comic_local_detector_install'),
        action: () => {
          if (this.modelInstalled) {
            ComicTranslationModelService.remove(this.context())
            this.modelInstalled = false
            this.toast('comic_local_detector_removed')
          } else void this.downloadModels()
        },
      },
    }))
  }

  private async refreshCredits(): Promise<void> {
    if (!this.ready || this.creditsRefreshing || this.draft.toriiApiKey.length === 0) return
    const lifetime = this.lifetime
    const key = this.draft.toriiApiKey
    this.creditsRefreshing = true
    try {
      const result = await ToriiCreditsService.fetch(key)
      if (this.active && lifetime === this.lifetime && key === this.draft.toriiApiKey) {
        this.toriiCredits = result
        await ToriiCreditsService.saveCached(this.context(), key, result)
      }
    } catch (error) {
      DiagnosticLogger.warn('comic-translation', 'torii_credits_failed', (error as Error).message)
      if (this.active && lifetime === this.lifetime && key === this.draft.toriiApiKey) this.toast('comic_torii_credits_failed')
    } finally {
      if (this.active && lifetime === this.lifetime) this.creditsRefreshing = false
    }
  }

  private openEvaluation(): void {
    if (this.evaluationRunning || !this.ready || this.saving) return
    if (!appMembership.hasProAccess()) {
      this.toast('membership_pro_required')
      return
    }
    if (this.draft.route === 'torii_whole_page' && this.toriiEvaluationReport.passed()) {
      this.evaluationShown = true
      return
    }
    this.getUIContext().showAlertDialog(komaAlertOptions({
      title: t('comic_translation_live_evaluation_title'), message: t('comic_translation_live_evaluation_confirm'),
      primaryButton: { value: t('common_cancel'), action: () => {} },
      secondaryButton: { value: t('comic_translation_evaluation_save_and_run'), action: () => { void this.runEvaluation() } },
    }))
  }

  private async runEvaluation(): Promise<void> {
    if (this.evaluationRunning || this.saving) return
    if (!appMembership.hasProAccess()) {
      this.toast('membership_pro_required')
      return
    }
    const lifetime = this.lifetime
    const route = this.draft.route
    this.evaluationRunning = true
    try {
      await this.commitDraftWithFeedback()
      const identity = this.savedConfigurationIdentity
      if (!this.active || lifetime !== this.lifetime) return
      if (route === 'torii_whole_page') {
        const report = await ToriiWholePageLiveEvaluationService.run(this.context())
        if (!this.active || lifetime !== this.lifetime || this.draft.configurationIdentity() !== identity) return
        this.toriiEvaluationReport = report
        if (report.passed()) this.evaluationShown = true
        else this.getUIContext().showAlertDialog(komaAlertOptions({ title: t('comic_torii_live_evaluation_failed_short'),
          message: report.errorDetail || report.errorCode,
          primaryButton: { value: t('common_ok'), action: () => {} } }))
        void this.refreshCredits()
      } else {
        const report = await ComicTranslationLiveEvaluationService.run(this.context())
        if (!this.active || lifetime !== this.lifetime || this.draft.configurationIdentity() !== identity) return
        this.evaluationReport = report
        this.toast(report.passed() ? 'comic_translation_live_evaluation_passed' : 'comic_translation_live_evaluation_not_passed')
      }
    } catch (_error) {
      if (this.active && lifetime === this.lifetime) {
        this.toast(appMembership.hasProAccess() ? 'comic_translation_live_evaluation_not_passed' : 'membership_pro_required')
      }
    } finally {
      if (this.active && lifetime === this.lifetime) this.evaluationRunning = false
    }
  }

  private evaluationSubtitle(): string {
    if (this.evaluationRunning) return t('comic_translation_live_evaluation_running')
    if (this.evaluationReport === null) return t('comic_translation_live_evaluation_hint')
    const report = this.evaluationReport
    const count = `${report.completedPages()}/2`
    return report.errorCode.length > 0 ? AppStrings.format('comic_translation_live_evaluation_failed', report.errorCode, count) :
      AppStrings.format('comic_translation_live_evaluation_result', count, `${report.matchedBlocks()}/${report.expectedBlocks()}`,
        `${(report.totalImageBytes / 1024).toFixed(0)} KB`, `${(report.elapsedMs() / 1000).toFixed(1)} s`)
  }

  @Builder
  private EvaluationSheet() {
    KomaTranslationEvaluationContent({ report: this.toriiEvaluationReport, onClose: () => { this.evaluationShown = false } })
  }

  private async checkConnection(): Promise<void> {
    if (this.connectionRunning || this.draft.sidecarUrl.length === 0) return
    const lifetime = this.lifetime
    const draft = this.draft.copy()
    const config = new MangaTranslatorUiSidecarConfig()
    config.baseUrl = draft.sidecarUrl
    config.username = draft.sidecarUsername
    config.password = draft.sidecarPassword
    config.applyProfile('auto', draft.detectionProfile, draft.inpaintingProfile)
    this.connectionRunning = true
    this.connectionMessage = t('comic_render_service_check_running')
    try {
      await MangaTranslatorUiSidecarConnectionService.check(config)
      if (this.active && lifetime === this.lifetime && draft.sidecarUrl === this.draft.sidecarUrl &&
        draft.sidecarUsername === this.draft.sidecarUsername && draft.sidecarPassword === this.draft.sidecarPassword) {
        this.connectionMessage = t('comic_render_service_check_success')
      }
    } catch (error) {
      if (this.active && lifetime === this.lifetime) this.connectionMessage =
        AppStrings.format('comic_render_service_check_failed', (error as Error).message)
    } finally {
      if (this.active && lifetime === this.lifetime) this.connectionRunning = false
    }
  }

  private async persistDraft(): Promise<void> {
    const value = this.draft.copy()
    value.configurationName = value.configurationName.trim()
    await KomaTranslationSettings.saveConfiguration(this.context(), value, this.savedConfigurationIdentity)
    this.savedConfigurationIdentity = value.configurationIdentity()
  }

  // Only a confirmed save needs to hold the form. The dialog owns that brief
  // interaction lock so the rows and the scrolled title material stay intact.
  private async commitDraftWithFeedback(): Promise<void> {
    this.saving = true
    const close = await openKomaBlockingLoading(this.getUIContext(), t('comic_translation_configuration_saving'))
    try {
      await this.persistDraft()
    } finally {
      close()
      this.saving = false
    }
  }

  private configurationTitle(configuration: KomaTranslationConfiguration): string {
    return configuration.configurationName.trim() || t('comic_translation_configuration_default')
  }

  private configurations(): KomaTranslationConfiguration[] {
    return [this.draft.configuration(), ...this.draft.otherConfigurations]
  }

  private changeDraftConfiguration(next: KomaTranslationSettingsSnapshot): void {
    this.draft = next
    this.modelOptions = []
    this.connectionMessage = ''
    this.koharuConnectionMessage = ''
    this.toriiCredits = null
    this.evaluationReport = null
    this.toriiEvaluationReport = new ToriiWholePageLiveEvaluationReport()
    void this.loadModelStatus(this.lifetime)
  }

  private selectConfiguration(id: string): void {
    if (!this.ready || this.saving) return
    const next = this.draft.copy()
    if (next.selectConfiguration(id)) this.changeDraftConfiguration(next)
  }

  private openConfigurationDialog(create: boolean): void {
    if (!this.ready || this.saving || this.configurationDialogId >= 0 || this.configurationDialogOpening ||
      (create && this.draft.otherConfigurations.length + 1 >= MAX_COMIC_TRANSLATION_CONFIGURATIONS)) return
    this.configurationDialogOpening = true
    this.creatingConfiguration = create
    this.configurationNameDraft = create ? '' : this.configurationTitle(this.draft)
    const prompt = this.getUIContext().getPromptAction()
    void prompt.openCustomDialog(komaCustomDialogOptions({
      builder: (): void => { this.ConfigurationNameDialog() },
      alignment: DialogAlignment.Center,
      onDidDisappear: (): void => { this.configurationDialogId = -1 },
    })).then((id: number): void => {
      this.configurationDialogId = id
      if (!this.active) this.closeConfigurationDialog()
    }).catch((): void => { this.toast('reader_translation_settings_load_failed') })
      .finally((): void => { this.configurationDialogOpening = false })
  }

  private closeConfigurationDialog(): void {
    if (this.configurationDialogId >= 0) {
      this.getUIContext().getPromptAction().closeCustomDialog(this.configurationDialogId)
    }
  }

  private confirmConfigurationName(): void {
    const name = this.configurationNameDraft.trim()
    if (!this.ready || this.saving || name.length === 0 || this.configurationDialogId < 0) return
    const next = this.draft.copy()
    if (this.creatingConfiguration) {
      if (next.otherConfigurations.length + 1 >= MAX_COMIC_TRANSLATION_CONFIGURATIONS) return
      next.otherConfigurations.push(next.configuration())
      const configuration = new KomaTranslationConfiguration()
      configuration.configurationId = util.generateRandomUUID(true)
      configuration.configurationName = name
      configuration.targetLanguage = next.targetLanguage
      next.applyConfiguration(configuration)
      this.changeDraftConfiguration(next)
    } else if (this.configurationTitle(this.draft) !== name) {
      next.configurationName = name
      this.draft = next
    }
    this.closeConfigurationDialog()
  }

  @Builder
  private ConfigurationNameDialog() {
    KomaTextInputDialog({
      title: t(this.creatingConfiguration ? 'comic_translation_configuration_add' : 'comic_translation_configuration_rename'),
      label: t('comic_translation_configuration_name'),
      value: this.configurationNameDraft,
      confirmLabel: t('common_ok'),
      confirmEnabled: this.configurationNameDraft.trim().length > 0,
      change: (value: string): void => {
        this.configurationNameDraft = value.replace(/[\r\n\t]/g, '').slice(0, MAX_COMIC_TRANSLATION_CONFIGURATION_NAME)
      },
      confirm: (): void => { this.confirmConfigurationName() },
      cancel: (): void => { this.closeConfigurationDialog() },
    })
  }

  private confirmDeleteConfiguration(): void {
    if (!this.ready || this.saving || this.draft.otherConfigurations.length === 0) return
    const id = this.draft.configurationId
    this.getUIContext().showAlertDialog(komaAlertOptions({
      title: t('comic_translation_configuration_delete'),
      message: AppStrings.format('comic_translation_configuration_delete_message', this.configurationTitle(this.draft)),
      primaryButton: { value: t('common_cancel'), action: () => {} },
      secondaryButton: { value: t('common_delete'), action: (): void => {
        if (this.draft.configurationId !== id || this.draft.otherConfigurations.length === 0) return
        const next = this.draft.copy()
        next.applyConfiguration(next.otherConfigurations[0])
        next.otherConfigurations.splice(0, 1)
        this.changeDraftConfiguration(next)
      } },
    }))
  }

  @Builder
  private ConfigurationMenu(select: (action: () => void) => void) {
    Menu() {
      ForEach(this.configurations(), (configuration: KomaTranslationConfiguration) => {
        MenuItem({ content: this.configurationTitle(configuration) + ' · ' + this.routeLabel(configuration.route),
          symbolEndIcon: this.draft.configurationId === configuration.configurationId ?
            new SymbolGlyphModifier($r('sys.symbol.checkmark')) : undefined })
          .onClick(() => { select(() => { this.selectConfiguration(configuration.configurationId) }) })
      }, (configuration: KomaTranslationConfiguration): string => configuration.configurationId)
    }
  }

  private async save(): Promise<void> {
    if (!this.ready || this.saving) return
    const lifetime = this.lifetime
    try {
      await this.commitDraftWithFeedback()
      if (this.active && this.lifetime === lifetime) this.onClose()
    } catch (_error) {
      if (this.active && this.lifetime === lifetime) this.toast('reader_translation_settings_save_failed')
    }
  }

  private openSources(): void {
    if (this.active && this.ready && !this.saving) this.onOpenSources()
  }

  private selectSource(id: string): void {
    if (this.draft.sourceProfileId === id) return
    const next = this.draft.copy()
    next.sourceProfileId = id
    next.apiModel = ''
    this.draft = next
    this.modelOptions = []
  }

  private compatibleSources(): KomaTranslationLlmSource[] {
    return this.draft.llmSources.filter((source: KomaTranslationLlmSource): boolean =>
      supportsMangaTranslation(source.profile, this.draft.multimodal))
  }

  private async fetchModels(): Promise<void> {
    if (!this.ready || this.fetchingModels || this.draft.sourceProfileId.length === 0) return
    this.fetchingModels = true
    const sourceId = this.draft.sourceProfileId
    const lifetime = this.lifetime
    try {
      const options = await ComicTranslationModelCatalogService.fetchSource(this.context(), sourceId)
      if (this.active && lifetime === this.lifetime && sourceId === this.draft.sourceProfileId) {
        this.modelOptions = options
        if (options.length === 0) this.toast('comment_translation_models_empty')
      }
    } catch (_error) {
      if (this.active && lifetime === this.lifetime) this.toast('reader_translation_model_catalog_failed')
    } finally { if (this.active && lifetime === this.lifetime) this.fetchingModels = false }
  }

  @Builder
  private SourceMenu(select: (action: () => void) => void) {
    Menu() {
      ForEach(this.compatibleSources(), (source: KomaTranslationLlmSource) => {
        MenuItem({ content: source.profile.displayName, symbolEndIcon: this.draft.sourceProfileId === source.profile.sourceProfileId
          ? new SymbolGlyphModifier($r('sys.symbol.checkmark')) : undefined })
          .onClick(() => { select(() => { this.selectSource(source.profile.sourceProfileId) }) })
      }, (source: KomaTranslationLlmSource): string => source.profile.sourceProfileId)
    }
  }

  @Builder
  private ModelMenu(select: (action: () => void) => void) {
    Menu() {
      ForEach(this.modelOptions, (model: string) => {
        MenuItem({ content: model, symbolEndIcon: this.draft.apiModel === model
          ? new SymbolGlyphModifier($r('sys.symbol.checkmark')) : undefined })
          .onClick(() => { select(() => { this.edit('model', model) }) })
      }, (model: string): string => model)
    }
  }

  private async downloadModels(): Promise<void> {
    if (!this.ready || this.modelDownloading || this.modelInstalled) return
    const lifetime = this.lifetime
    this.modelDownloading = true
    try {
      await ComicTranslationModelService.install(this.context())
      if (this.active && this.lifetime === lifetime) {
        this.modelInstalled = await ComicTranslationModelService.isInstalled(this.context())
        this.toast('comic_local_detector_install_success')
      }
    } catch (_error) {
      if (this.active && this.lifetime === lifetime) this.toast('reader_translation_model_download_failed')
    } finally {
      if (this.active && this.lifetime === lifetime) this.modelDownloading = false
    }
  }

  private async openGuide(file: string): Promise<void> {
    this.guideFile = file
    this.guideMarkdown = ''
    this.guideShown = true
    try {
      const bytes = await this.context().resourceManager.getRawFileContent('help/' + file)
      if (this.active && this.guideShown && this.guideFile === file) {
        this.guideMarkdown = util.TextDecoder.create('utf-8').decodeToString(bytes)
      }
    } catch (_error) {
      if (this.active && this.guideShown && this.guideFile === file) this.toast('comic_render_service_guide_failed')
    }
  }

  private openGuideUrl(url: string): void {
    const want: Want = { action: 'ohos.want.action.viewData', uri: url }
    this.context().startAbility(want).catch(() => { this.toast('comic_render_service_guide_failed') })
  }

  @Builder
  private GuideSheet() {
    KomaModalScaffold({ title: t('comic_render_service_guide_title'),
      onClose: (): void => { this.guideShown = false } }) {
      ListItem() {
        GroupedListSection({ inModal: true }) {
          ConciseListRow({ title: t('comic_render_service_guide_online'),
            leadingIcon: $r('sys.symbol.link'),
            action: (): void => { this.openGuideUrl(KOMA_GUIDE_URL + this.guideFile) } })
        }
      }
      if (this.guideMarkdown.length > 0) {
        ListItem() {
          MarkdownContent({ markdown: this.guideMarkdown, onLinkClick: (url: string): void => { this.openGuideUrl(url) } })
            .width('100%')
            .padding({ top: ThemeConstants.SPACE_SM, bottom: ThemeConstants.SPACE_MD })
        }
      }
    }
  }

  private async checkKoharu(): Promise<void> {
    if (this.koharuChecking || this.draft.koharuUrl.length === 0) return
    const lifetime = this.lifetime
    const address = this.draft.koharuUrl
    const token = this.draft.koharuToken
    this.koharuChecking = true
    this.koharuConnectionMessage = t('comic_koharu_checking')
    try {
      await new KoharuWholePageRenderBackend(this.context(), address, token, -1).checkConnection()
      if (this.koharuDraftCurrent(lifetime, address, token)) {
        this.koharuConnectionMessage = t('comic_koharu_check_success')
      }
    } catch (error) {
      if (this.koharuDraftCurrent(lifetime, address, token)) {
        this.koharuConnectionMessage = AppStrings.format('comic_render_service_check_failed', (error as Error).message)
      }
    } finally {
      if (this.active && this.lifetime === lifetime) this.koharuChecking = false
    }
  }

  private koharuDraftCurrent(lifetime: number, address: string, token: string): boolean {
    return this.active && this.lifetime === lifetime && this.draft.route === COMIC_VISUAL_ROUTE_KOHARU &&
      this.draft.koharuUrl === address && this.draft.koharuToken === token
  }

  private routeLabel(route: string): string {
    if (route === 'self_hosted') return t('comic_visual_route_self_hosted')
    if (route === 'torii_whole_page') return t('comic_visual_route_torii')
    if (route === COMIC_VISUAL_ROUTE_KOHARU) return t('comic_visual_route_koharu')
    return t('comic_visual_route_local')
  }

  private languageLabel(language: string): string {
    return t('reader_translation_language_' + language.replace('-', '_'))
  }

  @Builder
  private RouteMenu(select: (action: () => void) => void) {
    Menu() {
      ForEach(['local', 'self_hosted', 'torii_whole_page', COMIC_VISUAL_ROUTE_KOHARU], (route: string) => {
        MenuItem({ content: this.routeLabel(route),
          symbolEndIcon: this.draft.route === route ? new SymbolGlyphModifier($r('sys.symbol.checkmark')) : undefined })
          .onClick(() => { select(() => { this.edit('route', route) }) })
      })
    }
  }

  @Builder
  private LanguageMenu(source: boolean, select: (action: () => void) => void) {
    Menu() {
      ForEach(source ? ['auto', 'zh-CN', 'zh-TW', 'en', 'ja', 'ko', 'fr', 'de', 'es', 'pt', 'ru'] :
        ['zh-CN', 'zh-TW', 'en', 'ja', 'ko', 'fr', 'de', 'es', 'pt', 'ru'], (language: string) => {
        MenuItem({ content: this.languageLabel(language), symbolEndIcon:
          (source ? this.draft.sourceLanguage : this.draft.targetLanguage) === language
            ? new SymbolGlyphModifier($r('sys.symbol.checkmark')) : undefined })
          .onClick(() => { select(() => { this.edit(source ? 'source-language' : 'target-language', language) }) })
      })
    }
  }

  @Builder
  private ToriiModelMenu(select: (action: () => void) => void) {
    Menu() {
      ForEach(ToriiTranslatorModelCatalog.all(), (model: ToriiTranslatorModel) => {
        MenuItem({ content: `${model.displayName} · ${model.baseCredits}+`, symbolEndIcon: this.draft.toriiModel === model.modelId
          ? new SymbolGlyphModifier($r('sys.symbol.checkmark')) : undefined })
          .onClick(() => { select(() => { this.edit('torii-model', model.modelId) }) })
      }, (model: ToriiTranslatorModel): string => model.modelId)
    }
  }

  @Builder
  private ToriiFontMenu(select: (action: () => void) => void) {
    Menu() {
      ForEach(ToriiFontCatalog.forTargetLanguage(this.draft.targetLanguage), (font: ToriiFontOption) => {
        MenuItem({ content: font.displayName, symbolEndIcon: this.draft.toriiFont === font.fontId
          ? new SymbolGlyphModifier($r('sys.symbol.checkmark')) : undefined })
          .onClick(() => { select(() => { this.edit('torii-font', font.fontId) }) })
      }, (font: ToriiFontOption): string => font.fontId)
    }
  }

  @Builder
  private ProfileMenu(field: string, select: (action: () => void) => void) {
    Menu() {
      ForEach(field === 'detection' ? ['high_recall', 'balanced'] : ['quality', 'fast'], (value: string) => {
        MenuItem({ content: t('comic_render_service_' + (field === 'detection' ? 'detection_' : 'inpainting_') + value),
          symbolEndIcon: (field === 'detection' ? this.draft.detectionProfile : this.draft.inpaintingProfile) === value
            ? new SymbolGlyphModifier($r('sys.symbol.checkmark')) : undefined })
          .onClick(() => { select(() => { this.edit(field, value) }) })
      })
    }
  }

  @Builder
  private ReasoningMenu(select: (action: () => void) => void) {
    Menu() {
      ForEach(['', 'none', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max'], (effort: string) => {
        MenuItem({ content: effort.length === 0 ? t('llm_reasoning_effort_model_default') : effort,
          symbolEndIcon: this.draft.reasoningEffort === effort ? new SymbolGlyphModifier($r('sys.symbol.checkmark')) : undefined })
          .onClick(() => { select(() => { this.edit('reasoning', effort) }) })
      })
    }
  }

  @Builder
  private Configurations() {
    GroupedListSection({ inModal: this.inModal, title: t('comic_translation_configurations') }) {
      ConciseListRow({ title: t('comic_translation_configuration_use'),
        leadingIcon: $r('sys.symbol.slider_horizontal_2_square'),
        subtitle: t('comic_translation_configuration_use_hint'),
        trailingText: this.configurationTitle(this.draft),
        trailingDropdown: this.draft.otherConfigurations.length > 0,
        dropdownMenuEnabled: this.draft.otherConfigurations.length > 0, showChevron: false,
        dropdownMenuBuilder: (select: (action: () => void) => void) => { this.ConfigurationMenu(select) } })
      if (this.draft.otherConfigurations.length + 1 < MAX_COMIC_TRANSLATION_CONFIGURATIONS) {
        ListDivider()
        ConciseListRow({ title: t('comic_translation_configuration_add'), leadingIcon: $r('sys.symbol.plus'),
          showChevron: false, action: (): void => { this.openConfigurationDialog(true) } })
      }
      ListDivider()
      ConciseListRow({ title: t('comic_translation_configuration_rename'), leadingIcon: $r('sys.symbol.textformat'),
        showChevron: false, action: (): void => { this.openConfigurationDialog(false) } })
      if (this.draft.otherConfigurations.length > 0) {
        ListDivider()
        ConciseListRow({ title: t('comic_translation_configuration_delete'), leadingIcon: $r('sys.symbol.trash'),
          showChevron: false, action: (): void => { this.confirmDeleteConfiguration() } })
      }
    }
  }

  @Builder
  private RouteAndLanguages() {
    GroupedListSection({ inModal: this.inModal, title: t('comic_translation_group_language') }) {
      ConciseListRow({ title: t('comic_visual_route'), leadingIcon: $r('sys.symbol.point_bottomleft_forward_to_point_topright_scurvepath'),
        trailingText: this.routeLabel(this.draft.route),
        trailingDropdown: true, dropdownMenuEnabled: true,
        dropdownMenuBuilder: (select: (action: () => void) => void) => { this.RouteMenu(select) } })
      if (this.draft.route !== COMIC_VISUAL_ROUTE_KOHARU) {
        ListDivider()
        ConciseListRow({ title: t('reader_translation_source_language'), leadingIcon: $r('sys.symbol.translate'), trailingText: this.languageLabel(this.draft.sourceLanguage),
          trailingDropdown: true, dropdownMenuEnabled: true,
          dropdownMenuBuilder: (select: (action: () => void) => void) => { this.LanguageMenu(true, select) } })
      }
      ListDivider()
      ConciseListRow({ title: t('reader_translation_target_language'), leadingIcon: $r('sys.symbol.textformat'), trailingText: this.languageLabel(this.draft.targetLanguage),
        trailingDropdown: true, dropdownMenuEnabled: true,
        dropdownMenuBuilder: (select: (action: () => void) => void) => { this.LanguageMenu(false, select) } })
    }
  }

  @Builder
  private ModelBinding() {
    GroupedListSection({ inModal: this.inModal, title: t('llm_sources_title') }) {
      if (this.compatibleSources().length > 0) {
        ConciseListRow({ title: t('llm_binding_select_source'), leadingIcon: $r('sys.symbol.link'),
          trailingText: this.draft.textSource()?.profile.displayName ?? t('llm_binding_not_configured'),
          trailingDropdown: true, dropdownMenuEnabled: true,
          dropdownMenuBuilder: (select: (action: () => void) => void) => { this.SourceMenu(select) } })
        ListDivider()
      }
      ConciseListRow({ title: t('llm_binding_manage_sources'), leadingIcon: $r('sys.symbol.gearshape'),
        subtitle: this.draft.llmSources.length === 0 ? t('llm_sources_empty') : '',
        action: (): void => { this.openSources() } })
      if (this.draft.textSource() !== null) {
        ListDivider()
        if (this.modelOptions.length === 0) {
          KomaFormTextField({ label: t('llm_binding_model'), value: this.draft.apiModel,
            change: (value: string) => { this.edit('model', value) } })
            .padding(ThemeConstants.SPACE_MD)
        } else {
          ConciseListRow({ title: t('llm_binding_model'), leadingIcon: $r('sys.symbol.archivebox'),
            trailingText: this.draft.apiModel, trailingDropdown: true, dropdownMenuEnabled: true,
            dropdownMenuBuilder: (select: (action: () => void) => void) => { this.ModelMenu(select) } })
        }
        if (this.draft.textSource()?.profile.capabilities.modelCatalog) {
          ListDivider()
          ConciseListRow({ title: t('llm_source_catalog'), leadingIcon: $r('sys.symbol.list_square'),
            trailingText: this.fetchingModels ? t('comment_translation_fetch_models_loading') : '',
            showChevron: false, action: (): void => { void this.fetchModels() } })
        }
        ListDivider()
        ConciseListRow({ title: t('llm_reasoning_effort'), leadingIcon: $r('sys.symbol.slider_horizontal_2_square'),
          subtitle: t('llm_reasoning_effort_hint'),
          trailingText: this.draft.reasoningEffort || t('llm_reasoning_effort_model_default'),
          trailingDropdown: true, dropdownMenuEnabled: true,
          dropdownMenuBuilder: (select: (action: () => void) => void) => { this.ReasoningMenu(select) } })
      }
      ListDivider()
      ConciseListRow({ title: t('comic_translation_multimodal_assist'), leadingIcon: $r('sys.symbol.picture'),
        subtitle: t('comic_translation_multimodal_assist_notice'), hasSwitch: true, showChevron: false,
        subtitleMaxLines: 4,
        checked: this.draft.multimodal, switchAction: (value: boolean) => {
          const source = this.draft.textSource()
          if (value && source !== null && !supportsMangaTranslation(source.profile, true)) {
            this.toast('comic_translation_multimodal_source_unsupported')
            return
          }
          const next = this.draft.copy()
          next.multimodal = value
          this.draft = next
        } })
    }
  }

  @Builder
  private DetectorSettings() {
    GroupedListSection({ inModal: this.inModal }) {
      ConciseListRow({ title: t('comic_local_detector_model'), leadingIcon: $r('sys.symbol.viewfinder_square'),
        subtitle: t('comic_local_detector_notice'),
        trailingText: this.modelDownloading ? t('comic_local_detector_downloading') :
          this.modelInstalled ? t('settings_reader_super_resolution_system_ready') : '',
        actionButtonText: t(this.modelInstalled ? 'comic_local_detector_remove' : 'comic_local_detector_install'),
        actionButtonEnabled: !this.modelDownloading && !this.modelStatusLoading,
        actionButtonAction: (): void => { this.manageModels() }, showChevron: false })
    }
  }

  @Builder
  private SidecarSettings() {
    GroupedListSection({ inModal: this.inModal, title: t('comic_render_service_title') }) {
      ConciseListRow({ title: t('comic_render_service_guide'), subtitle: t('comic_render_service_guide_hint'),
        subtitleMaxLines: 5, leadingIcon: $r('sys.symbol.link'),
        action: (): void => { void this.openGuide(MANGA_TRANSLATOR_GUIDE) } })
      ListDivider()
      Column({ space: ThemeConstants.SPACE_MD }) {
        KomaFormTextField({ label: t('comic_render_service_url'), value: this.draft.sidecarUrl,
          placeholder: 'http://192.168.1.100:8000',
          change: (value: string) => { this.edit('sidecar-url', value) } })
        KomaFormTextField({ label: t('comic_render_service_username'), value: this.draft.sidecarUsername,
          change: (value: string) => { this.edit('username', value) } })
        KomaFormTextField({ label: t('comic_render_service_password'), value: this.draft.sidecarPassword, isPassword: true,
          change: (value: string) => { this.edit('password', value) } })
      }.padding(ThemeConstants.SPACE_MD)
      ListDivider()
      ConciseListRow({ title: t('comic_render_service_detection'),
        trailingText: t('comic_render_service_detection_' + this.draft.detectionProfile),
        trailingDropdown: true, dropdownMenuEnabled: true,
        dropdownMenuBuilder: (select: (action: () => void) => void) => { this.ProfileMenu('detection', select) } })
      ListDivider()
      ConciseListRow({ title: t('comic_render_service_inpainting'),
        trailingText: t('comic_render_service_inpainting_' + this.draft.inpaintingProfile),
        trailingDropdown: true, dropdownMenuEnabled: true,
        dropdownMenuBuilder: (select: (action: () => void) => void) => { this.ProfileMenu('inpainting', select) } })
      ListDivider()
      ConciseListRow({ title: t('comic_render_service_check'),
        subtitle: this.connectionMessage || t('comic_render_service_check_hint'), subtitleMaxLines: 3,
        isEnabled: !this.connectionRunning && this.draft.sidecarUrl.length > 0,
        showChevron: false, action: (): void => { void this.checkConnection() } })
    }
  }

  @Builder
  private KoharuSettings() {
    GroupedListSection({ inModal: this.inModal, title: t('comic_visual_route_koharu') }) {
      ConciseListRow({ title: t('comic_koharu_guide'), subtitle: t('comic_koharu_guide_hint'),
        subtitleMaxLines: 5, leadingIcon: $r('sys.symbol.link'),
        action: (): void => { void this.openGuide(KOHARU_GUIDE) } })
      ListDivider()
      Column({ space: ThemeConstants.SPACE_MD }) {
        KomaFormTextField({ label: t('comic_render_service_url'), value: this.draft.koharuUrl,
          placeholder: 'http://192.168.1.100:8080',
          change: (value: string) => { this.edit('koharu-url', value) } })
        KomaFormTextField({ label: t('comic_koharu_token'), value: this.draft.koharuToken, isPassword: true,
          change: (value: string) => { this.edit('koharu-token', value) } })
      }.padding(ThemeConstants.SPACE_MD)
      ListDivider()
      ConciseListRow({ title: t('comic_render_service_check'),
        subtitle: this.koharuConnectionMessage || t('comic_koharu_check_hint'), subtitleMaxLines: 3,
        isEnabled: !this.koharuChecking && this.draft.koharuUrl.length > 0,
        showChevron: false, action: (): void => { void this.checkKoharu() } })
    }
  }

  @Builder
  private ToriiSettings() {
    GroupedListSection({ inModal: this.inModal, title: t('comic_visual_route_torii') }) {
      KomaFormTextField({ label: t('comic_torii_api_key'), value: this.draft.toriiApiKey, isPassword: true,
        change: (value: string) => { this.edit('torii-key', value) } })
        .padding(ThemeConstants.SPACE_MD)
      ListDivider()
      ConciseListRow({ title: t('comic_torii_model'),
        trailingText: ToriiTranslatorModelCatalog.find(this.draft.toriiModel)?.displayName ?? this.draft.toriiModel,
        trailingDropdown: true, dropdownMenuEnabled: true,
        dropdownMenuBuilder: (select: (action: () => void) => void) => { this.ToriiModelMenu(select) } })
      ListDivider()
      ConciseListRow({ title: t('comic_torii_font'), trailingText: ToriiFontCatalog.displayName(this.draft.toriiFont),
        trailingDropdown: true, dropdownMenuEnabled: true,
        dropdownMenuBuilder: (select: (action: () => void) => void) => { this.ToriiFontMenu(select) } })
      ListDivider()
      ConciseListRow({ title: t('comic_torii_available_credits'),
        trailingText: this.toriiCredits === null ? '' : this.toriiCredits.credits.toFixed(2).replace(/\.00$/, ''),
        isEnabled: !this.creditsRefreshing && this.draft.toriiApiKey.length > 0,
        showChevron: false, action: (): void => { void this.refreshCredits() } })
    }
  }

  @Builder
  private ProviderEvaluation() {
    GroupedListSection({ inModal: this.inModal }) {
      ConciseListRow({ title: t('comic_translation_live_evaluation_title'), leadingIcon: $r('sys.symbol.checkmark_circle'), subtitle: this.evaluationSubtitle(), subtitleMaxLines: 3,
        trailingText: this.draft.route === 'torii_whole_page' ?
          t(this.toriiEvaluationReport.passed() ? 'comic_torii_live_evaluation_view' : 'comic_torii_live_evaluation_pages') : '',
        showChevron: false, action: () => { this.openEvaluation() } })
    }
  }

  build() {
    Column({ space: ThemeConstants.SPACE_LG }) {
      if (this.loadFailed) {
        KomaEmptyState({ title: t('reader_translation_settings_load_failed'), actionLabel: t('common_retry'),
          showAction: true, action: (): void => { void this.load(this.lifetime) } })
      } else if (!this.ready) {
        LoadingProgress().width(28).height(28).margin({ top: ThemeConstants.SPACE_XL })
      } else {
        this.Configurations()
        this.RouteAndLanguages()
        if (this.draft.route === 'local' || this.draft.route === 'self_hosted') {
          this.ModelBinding()
        }
        if (this.draft.route === 'local') {
          this.DetectorSettings()
        } else if (this.draft.route === 'self_hosted') {
          this.SidecarSettings()
        } else if (this.draft.route === COMIC_VISUAL_ROUTE_KOHARU) {
          this.KoharuSettings()
        } else if (this.draft.route === 'torii_whole_page') {
          this.ToriiSettings()
        }
        if ((this.draft.route === 'local' && this.draftTextConfigured()) ||
          (this.draft.route === 'torii_whole_page' && this.draft.toriiApiKey.length > 0)) {
          this.ProviderEvaluation()
        }
      }
    }
    .width('100%')
    .bindSheet($$this.evaluationShown, this.EvaluationSheet(), komaSheetOptions({ height: SheetSize.LARGE, showClose: false }))
    .bindSheet($$this.guideShown, this.GuideSheet(), komaModalSheetOptions({ height: SheetSize.LARGE, showClose: false }))
  }
}
