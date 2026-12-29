import { common } from '@kit.AbilityKit'
import { SymbolGlyphModifier } from '@kit.ArkUI'
import { AppStrings } from '../i18n/AppStrings'
import {
  KomaTranslationSettings, KomaTranslationSettingsState, connectKomaTranslationSettings,
} from '../readerTranslation/KomaTranslationSettings'
import { KomaTranslationLlmSource } from '../readerTranslation/KomaTranslationLlmSource'
import { ChapterOrderBinding, ChapterOrderSettings } from '../readerTranslation/services/ChapterOrderSettings'
import {
  CHAPTER_ORDER_CONNECT_TIMEOUT_MS, CHAPTER_ORDER_MAX_INPUT_CHARS,
  CHAPTER_ORDER_MAX_RESPONSE_BYTES, CHAPTER_ORDER_MAX_RESPONSE_CHARS, CHAPTER_ORDER_MAX_TEXT_CHARS,
  CHAPTER_ORDER_READ_TIMEOUT_MS, supportsChapterOrderModel,
} from '../readerTranslation/services/ChapterOrderModelService'
import { CHAPTER_ORDER_MAX_OPERATIONS } from '../model/ChapterOrderTidy'
import { komaAlertOptions } from '../theme/KomaPopupOptions'
import { ModelSourcesTitleAction } from './KomaTranslationSourcesContent'
import { ConciseListRow } from './ui/ConciseListRow'
import { LlmReasoningEffortRow } from './LlmReasoningEffortRow'
import { GroupedListSection, ListDivider } from './ui/GroupedListSection'
import { TextAiSettings } from '../readerTranslation/services/TextAiSettings'

@ObservedV2
export class TextBindingChanges {
  @Trace revision: number = 0
}

export const textBindingChanges = new TextBindingChanges()

// The two settings routes share one picker, including disabled models and catalog ownership checks.
@ComponentV2
export struct ChapterOrderSettingsContent {
  @Param defaultModel: boolean = false
  @Event onOpenTextAi: () => void = () => {}
  @Local private changes: TextBindingChanges = textBindingChanges
  @Local private inherited: ChapterOrderBinding = { sourceProfileId: '', modelId: '' }
  @Param inModal: boolean = false
  @Event onModelPage: (page: ModelSourcesTitleAction) => void = () => {}
  @Event onOpenSources: () => void = () => {}
  @Local private registry: KomaTranslationSettingsState = connectKomaTranslationSettings()
  @Local private sources: KomaTranslationLlmSource[] = []
  @Local private binding: ChapterOrderBinding = { sourceProfileId: '', modelId: '' }
  @Local private ready: boolean = false
  @Local private failure: string = ''
  private epoch: number = 0

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  aboutToAppear(): void { void this.reload() }
  aboutToDisappear(): void { this.epoch++ }

  @Monitor('registry.revision', 'changes.revision')
  private registryChanged(): void { void this.reload() }

  private async reload(): Promise<void> {
    const epoch = ++this.epoch
    try {
      const context = this.context()
      const registry = await KomaTranslationSettings.load(context)
      if (epoch !== this.epoch) return
      this.binding = this.defaultModel ? ChapterOrderSettings.fromText(TextAiSettings.load(context)) :
        ChapterOrderSettings.load(context)
      if (this.binding.useDefaultTextModel) this.inherited = ChapterOrderSettings.resolveEffectiveBinding(context)
      this.sources = registry.llmSources.filter((item: KomaTranslationLlmSource): boolean =>
        supportsChapterOrderModel(item.profile))
      this.failure = ''
      this.ready = true
    } catch (_error) {
      if (epoch !== this.epoch) return
      this.failure = this.defaultModel ? 'text_ai_load_failed' : 'chapter_order_settings_load_failed'
      this.ready = false
    }
  }

  @Computed
  private get source(): KomaTranslationLlmSource | undefined {
    return this.sources.find((item: KomaTranslationLlmSource): boolean =>
      item.profile.sourceProfileId === this.binding.sourceProfileId)
  }

  @Computed
  private get modelHint(): string {
    if (!this.source) return ''
    if (!this.source.profile.capabilities.modelCatalog) return AppStrings.get('chapter_order_no_catalog')
    const problem = ChapterOrderSettings.bindingProblem(this.source, this.binding)
    return problem && problem !== 'llm_binding_not_configured' ? AppStrings.get(problem) : ''
  }

  private save(next: ChapterOrderBinding): boolean {
    if (!this.ready) return false
    try {
      if (this.defaultModel) {
        const prefs = TextAiSettings.load(this.context())
        TextAiSettings.save(this.context(), { sourceProfileId: next.sourceProfileId, modelId: next.modelId,
          sourceRevision: next.sourceRevision, routeHint: next.routeHint, reasoningEffort: next.reasoningEffort,
          targetLanguage: prefs.targetLanguage, detailTranslateScope: prefs.detailTranslateScope })
      } else {
        next.useDefaultTextModel = next.useDefaultTextModel ?? false
        if (next.useDefaultTextModel) this.inherited = ChapterOrderSettings.fromText(TextAiSettings.load(this.context()))
        ChapterOrderSettings.save(this.context(), next)
      }
      this.changes.revision++
      this.binding = next
      this.failure = ''
      return true
    } catch (_error) {
      this.failure = this.defaultModel ? 'text_ai_save_failed' : 'chapter_order_settings_save_failed'
      return false
    }
  }

  private selectConnection(id: string): void {
    if (this.binding.sourceProfileId === id) return
    this.save({ sourceProfileId: id, modelId: '', reasoningEffort: this.binding.reasoningEffort })
  }

  private selectReasoningEffort(value: string): void {
    const current = this.binding
    if ((current.reasoningEffort ?? '') === value) return
    this.save({ sourceProfileId: current.sourceProfileId, modelId: current.modelId,
      sourceRevision: current.sourceRevision, routeHint: current.routeHint, reasoningEffort: value || undefined })
  }

  private openModels(): void {
    const source = this.source
    if (!this.ready || !source?.profile.capabilities.modelCatalog || ChapterOrderSettings.sourceProblem(source)) return
    const id = source.profile.sourceProfileId
    const revision = source.profile.sourceRevision
    const selectionRevision = ChapterOrderSettings.revision
    const page = new ModelSourcesTitleAction()
    page.page = 'models'
    page.titleKey = 'llm_pick_model'
    page.catalogOnly = true
    page.draft = () => source
    page.selectedModel = this.binding.modelId
    page.chooseModel = (modelId: string): boolean => {
      const current = this.source
      return selectionRevision === ChapterOrderSettings.revision && !this.binding.useDefaultTextModel &&
        !!current && current.profile.sourceProfileId === id && current.profile.sourceRevision === revision &&
        !ChapterOrderSettings.modelProblem(current, modelId) &&
        this.save(ChapterOrderSettings.selection(current, modelId, this.binding.reasoningEffort))
    }
    this.onModelPage(page)
  }

  private showRequestLimits(): void {
    const timeAndSize = AppStrings.format('chapter_order_request_limits_receive',
      CHAPTER_ORDER_CONNECT_TIMEOUT_MS / 1000, CHAPTER_ORDER_READ_TIMEOUT_MS / 1000,
      CHAPTER_ORDER_MAX_RESPONSE_BYTES / (1024 * 1024), CHAPTER_ORDER_MAX_RESPONSE_CHARS)
    const catalog = AppStrings.format('chapter_order_request_limits_catalog', CHAPTER_ORDER_MAX_INPUT_CHARS,
      CHAPTER_ORDER_MAX_OPERATIONS, CHAPTER_ORDER_MAX_TEXT_CHARS)
    this.getUIContext().showAlertDialog(komaAlertOptions({
      title: AppStrings.get('chapter_order_request_limits'),
      message: [AppStrings.get('chapter_order_request_limits_reasoning'), timeAndSize, catalog].join('\n\n'),
      autoCancel: true,
      confirm: { value: AppStrings.get('common_confirm'), action: () => {} },
    }))
  }

  @Builder
  private Connections(select: (action: () => void) => void) {
    Menu() {
      ForEach(this.sources, (item: KomaTranslationLlmSource) => {
        MenuItem({
          content: item.profile.displayName,
          labelInfo: AppStrings.get(ChapterOrderSettings.sourceProblem(item) || 'chapter_order_connection_ready'),
          symbolEndIcon: this.binding.sourceProfileId === item.profile.sourceProfileId
            ? new SymbolGlyphModifier($r('sys.symbol.checkmark')) : undefined,
        })
          .onClick(() => select(() => { this.selectConnection(item.profile.sourceProfileId) }))
      }, (item: KomaTranslationLlmSource): string => item.profile.sourceProfileId)
    }
  }

  @Builder
  private BindingRows() {
    if (this.ready && this.sources.length > 0) {
      ConciseListRow({ title: AppStrings.get('llm_binding_select_source'), leadingIcon: $r('sys.symbol.link'),
        subtitle: this.defaultModel ? AppStrings.get('text_ai_shared') : '',
        trailingText: this.source?.profile.displayName ?? AppStrings.get('llm_binding_not_configured'),
        trailingDropdown: true, dropdownMenuEnabled: true,
        dropdownMenuBuilder: (select: (action: () => void) => void) => { this.Connections(select) } })
    } else {
      ConciseListRow({ title: AppStrings.get('llm_binding_select_source'), leadingIcon: $r('sys.symbol.link'),
        subtitle: this.ready ? AppStrings.get('chapter_order_models_unavailable') : '',
        action: this.ready ? this.onOpenSources : undefined, showChevron: this.ready })
    }
    ListDivider()
    ConciseListRow({ title: AppStrings.get('llm_pick_model'), leadingIcon: $r('sys.symbol.archivebox'),
      trailingText: this.source ? this.binding.modelId || AppStrings.get('llm_binding_not_configured') :
        AppStrings.get('llm_pick_connection_first'),
      subtitle: this.modelHint, subtitleMaxLines: 4,
      showChevron: this.source?.profile.capabilities.modelCatalog === true,
      action: () => { this.openModels() } })
    if (this.ready && (this.defaultModel || this.source !== undefined)) {
      ListDivider()
      LlmReasoningEffortRow({ value: this.binding.reasoningEffort ?? '',
        onSelect: (effort: string): void => { this.selectReasoningEffort(effort) } })
    }
  }

  private setInheritance(follow: boolean): void {
    const current = this.binding
    if (current.useDefaultTextModel === follow) return
    // Only change the mode. Switching back must recover the independent model and its own reasoning effort.
    this.save({ sourceProfileId: current.sourceProfileId, modelId: current.modelId, routeHint: current.routeHint,
      sourceRevision: current.sourceRevision, reasoningEffort: current.reasoningEffort, useDefaultTextModel: follow })
  }

  @Builder
  private Modes(select: (action: () => void) => void) {
    Menu() {
      ForEach([true, false], (follow: boolean) => {
        MenuItem({ content: AppStrings.get(follow ? 'text_ai_follow' : 'text_ai_custom'),
          symbolEndIcon: this.binding.useDefaultTextModel === follow ?
            new SymbolGlyphModifier($r('sys.symbol.checkmark')) : undefined })
          .onClick(() => select(() => { this.setInheritance(follow) }))
      })
    }
  }

  private inheritedLabel(): string {
    const source = this.sources.find(item => item.profile.sourceProfileId === this.inherited.sourceProfileId)
    return source && this.inherited.modelId ? source.profile.displayName + ' · ' + this.inherited.modelId :
      AppStrings.get('llm_binding_not_configured')
  }

  build() {
    GroupedListSection({ inModal: this.inModal,
      title: this.defaultModel ? AppStrings.get('text_ai_default') : undefined }) {
      if (!this.defaultModel && this.ready) {
        ConciseListRow({ title: AppStrings.get('text_ai_model_source'), leadingIcon: $r('sys.symbol.AI'),
          trailingText: AppStrings.get(this.binding.useDefaultTextModel ? 'text_ai_follow' : 'text_ai_custom'),
          trailingDropdown: true, dropdownMenuEnabled: true,
          dropdownMenuBuilder: (select: (action: () => void) => void) => { this.Modes(select) } })
        ListDivider()
      }
      if (this.binding.useDefaultTextModel) {
        ConciseListRow({ title: AppStrings.get('text_ai_title'), subtitle: this.inheritedLabel(),
          leadingIcon: $r('sys.symbol.link'), action: this.onOpenTextAi })
      } else {
        this.BindingRows()
      }
      if (!this.defaultModel) {
        ListDivider()
        ConciseListRow({ title: AppStrings.get('chapter_order_request_limits'),
          subtitle: AppStrings.get('chapter_order_request_limits_summary'),
          leadingIcon: $r('sys.symbol.info_circle'), action: () => { this.showRequestLimits() } })
      }
      if (!this.binding.useDefaultTextModel) {
        ListDivider()
        ConciseListRow({ title: AppStrings.get(this.defaultModel ? 'text_ai_manage' : 'llm_binding_manage_sources'),
          leadingIcon: $r('sys.symbol.gearshape'), action: this.onOpenSources })
      }
      if (this.failure) {
        ListDivider()
        ConciseListRow({ title: AppStrings.get(this.failure), wrapTitle: true, showChevron: false,
          action: () => { void this.reload() } })
      }
    }
  }
}
