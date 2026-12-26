import { common } from '@kit.AbilityKit'
import { SymbolGlyphModifier } from '@kit.ArkUI'
import { AppStrings } from '../i18n/AppStrings'
import {
  KomaTranslationSettings, KomaTranslationSettingsState, connectKomaTranslationSettings,
} from '../readerTranslation/KomaTranslationSettings'
import { KomaTranslationLlmSource } from '../readerTranslation/KomaTranslationLlmSource'
import { ChapterOrderBinding, ChapterOrderSettings } from '../readerTranslation/services/ChapterOrderSettings'
import { supportsChapterOrderModel } from '../readerTranslation/services/ChapterOrderModelService'
import { ModelSourcesTitleAction } from './KomaTranslationSourcesContent'
import { ConciseListRow } from './ui/ConciseListRow'
import { GroupedListSection, ListDivider } from './ui/GroupedListSection'

@ComponentV2
export struct ChapterOrderSettingsContent {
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

  @Monitor('registry.revision')
  private registryChanged(): void { void this.reload() }

  private async reload(): Promise<void> {
    const epoch = ++this.epoch
    try {
      const context = this.context()
      const registry = await KomaTranslationSettings.load(context)
      if (epoch !== this.epoch) return
      this.binding = ChapterOrderSettings.load(context)
      this.sources = registry.llmSources.filter((item: KomaTranslationLlmSource): boolean =>
        supportsChapterOrderModel(item.profile))
      this.failure = ''
      this.ready = true
    } catch (_error) {
      if (epoch !== this.epoch) return
      this.failure = 'chapter_order_settings_load_failed'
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
      ChapterOrderSettings.save(this.context(), next)
      this.binding = next
      this.failure = ''
      return true
    } catch (_error) {
      this.failure = 'chapter_order_settings_save_failed'
      return false
    }
  }

  private openModels(): void {
    const source = this.source
    if (!this.ready || !source?.profile.capabilities.modelCatalog || ChapterOrderSettings.sourceProblem(source)) return
    const id = source.profile.sourceProfileId
    const revision = source.profile.sourceRevision
    const page = new ModelSourcesTitleAction()
    page.page = 'models'
    page.titleKey = 'llm_pick_model'
    page.catalogOnly = true
    page.draft = () => source
    page.selectedModel = this.binding.modelId
    page.chooseModel = (modelId: string): boolean => {
      const current = this.source
      return !!current && current.profile.sourceProfileId === id && current.profile.sourceRevision === revision &&
        !ChapterOrderSettings.modelProblem(current, modelId) &&
        this.save(ChapterOrderSettings.selection(current, modelId))
    }
    this.onModelPage(page)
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
          .onClick(() => select(() => {
            if (this.binding.sourceProfileId !== item.profile.sourceProfileId) {
              this.save({ sourceProfileId: item.profile.sourceProfileId, modelId: '' })
            }
          }))
      }, (item: KomaTranslationLlmSource): string => item.profile.sourceProfileId)
    }
  }

  build() {
    GroupedListSection({ inModal: this.inModal }) {
      if (this.ready && this.sources.length > 0) {
        ConciseListRow({ title: AppStrings.get('llm_binding_select_source'), leadingIcon: $r('sys.symbol.link'),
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
      ListDivider()
      ConciseListRow({ title: AppStrings.get('llm_binding_manage_sources'), leadingIcon: $r('sys.symbol.gearshape'),
        action: this.onOpenSources })
      if (this.failure) {
        ListDivider()
        ConciseListRow({ title: AppStrings.get(this.failure), wrapTitle: true, showChevron: false,
          action: () => { void this.reload() } })
      }
    }
  }
}
