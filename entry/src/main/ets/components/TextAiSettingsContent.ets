import { common } from '@kit.AbilityKit'
import { SymbolGlyphModifier } from '@kit.ArkUI'
import { AppStrings } from '../i18n/AppStrings'
import { KomaTranslationSettings, KomaTranslationSettingsState,
  connectKomaTranslationSettings } from '../readerTranslation/KomaTranslationSettings'
import { ChapterOrderBinding, ChapterOrderSettings } from '../readerTranslation/services/ChapterOrderSettings'
import { DetailTranslateScope, TextAiLanguage, TextAiSettings } from '../readerTranslation/services/TextAiSettings'
import { komaAlertOptions } from '../theme/KomaPopupOptions'
import { ThemeConstants } from '../theme/ThemeConstants'
import { ChapterOrderSettingsContent, TextBindingChanges, textBindingChanges } from './ChapterOrderSettingsContent'
import { ModelSourcesTitleAction } from './KomaTranslationSourcesContent'
import { ConciseListRow } from './ui/ConciseListRow'
import { GroupedListSection, ListDivider } from './ui/GroupedListSection'

@ComponentV2
export struct TextModelServiceRow {
  @Param chapter: boolean = false
  @Param title: string = ''
  @Param leadingIcon: Resource | undefined = undefined
  @Event action: () => void = () => {}
  @Local private registry: KomaTranslationSettingsState = connectKomaTranslationSettings()
  @Local private changes: TextBindingChanges = textBindingChanges
  @Local private label: string = ''
  private epoch: number = 0

  aboutToAppear(): void { void this.refresh() }
  aboutToDisappear(): void { this.epoch++ }

  @Monitor('registry.revision', 'changes.revision')
  private changed(): void { void this.refresh() }

  private async refresh(): Promise<void> {
    const epoch = ++this.epoch
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      const registry = await KomaTranslationSettings.load(context)
      if (epoch !== this.epoch) return
      const binding: ChapterOrderBinding = this.chapter ? ChapterOrderSettings.load(context) :
        ChapterOrderSettings.fromText(TextAiSettings.load(context))
      const source = registry.llmSources.find(item => item.profile.sourceProfileId === binding.sourceProfileId)
      this.label = this.chapter && binding.useDefaultTextModel ?
        AppStrings.get('text_ai_follow_short') : source && binding.modelId ?
        source.profile.displayName + ' · ' + binding.modelId : AppStrings.get('llm_binding_not_configured')
    } catch (_error) {
      if (epoch === this.epoch) this.label = AppStrings.get('text_ai_load_failed')
    }
  }

  build() {
    ConciseListRow({ title: this.title, leadingIcon: this.leadingIcon, subtitle: this.label, action: this.action })
  }
}

const LANGUAGES: TextAiLanguage[] = ['app', 'zh-Hans', 'zh-Hant', 'en', 'ja']
const SCOPES: DetailTranslateScope[] = ['synopsis_and_tags', 'synopsis_only']

// SettingsPage owns the SecondaryListScaffold and passes its Scroller to the route title bar.
@ComponentV2
export struct TextAiSettingsContent {
  @Param inModal: boolean = false
  @Event onModelPage: (page: ModelSourcesTitleAction) => void = () => {}
  @Event onOpenSources: () => void = () => {}
  @Local private language: TextAiLanguage = 'app'
  @Local private scope: DetailTranslateScope = 'synopsis_and_tags'
  @Local private failure: string = ''

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  aboutToAppear(): void { this.reload() }

  private reload(): void {
    try {
      const prefs = TextAiSettings.load(this.context())
      this.language = prefs.targetLanguage
      this.scope = prefs.detailTranslateScope
      this.failure = ''
    } catch (_error) {
      this.failure = 'text_ai_load_failed'
    }
  }

  private save(language: TextAiLanguage, scope: DetailTranslateScope): void {
    if (language === this.language && scope === this.scope) return
    try {
      const prefs = TextAiSettings.load(this.context())
      prefs.targetLanguage = language
      prefs.detailTranslateScope = scope
      TextAiSettings.save(this.context(), prefs)
      this.language = language
      this.scope = scope
      this.failure = ''
    } catch (_error) {
      this.failure = 'text_ai_save_failed'
    }
  }

  private languageLabel(value: TextAiLanguage): string {
    if (value === 'app') return AppStrings.get('text_ai_app_language')
    if (value === 'zh-Hans') return '简体中文'
    if (value === 'zh-Hant') return '繁體中文'
    return value === 'en' ? 'English' : '日本語'
  }

  private scopeLabel(value: DetailTranslateScope): string {
    return AppStrings.get(value === 'synopsis_only' ? 'text_ai_synopsis' : 'text_ai_both')
  }

  private privacy(): void {
    this.getUIContext().showAlertDialog(komaAlertOptions({
      title: AppStrings.get('text_ai_privacy'), message: AppStrings.get('text_ai_privacy_body'), autoCancel: true,
      confirm: { value: AppStrings.get('common_confirm'), action: () => {} },
    }))
  }

  @Builder
  private Languages(select: (action: () => void) => void) {
    Menu() {
      ForEach(LANGUAGES, (value: TextAiLanguage) => {
        MenuItem({ content: this.languageLabel(value),
          symbolEndIcon: value === this.language ? new SymbolGlyphModifier($r('sys.symbol.checkmark')) : undefined })
          .onClick(() => select(() => { this.save(value, this.scope) }))
      })
    }
  }

  @Builder
  private Scopes(select: (action: () => void) => void) {
    Menu() {
      ForEach(SCOPES, (value: DetailTranslateScope) => {
        MenuItem({ content: this.scopeLabel(value),
          symbolEndIcon: value === this.scope ? new SymbolGlyphModifier($r('sys.symbol.checkmark')) : undefined })
          .onClick(() => select(() => { this.save(this.language, value) }))
      })
    }
  }

  build() {
    Column({ space: ThemeConstants.SPACE_LG }) {
      ChapterOrderSettingsContent({ defaultModel: true, inModal: this.inModal,
        onModelPage: this.onModelPage, onOpenSources: this.onOpenSources })
      GroupedListSection({ title: AppStrings.get('text_ai_detail_comments'), inModal: this.inModal }) {
        ConciseListRow({ title: AppStrings.get('text_ai_language'), leadingIcon: $r('sys.symbol.translate'),
          trailingText: this.languageLabel(this.language), trailingDropdown: true, dropdownMenuEnabled: true,
          dropdownMenuBuilder: (select: (action: () => void) => void) => { this.Languages(select) } })
        ListDivider()
        ConciseListRow({ title: AppStrings.get('text_ai_scope'), leadingIcon: $r('sys.symbol.list_bullet'),
          subtitle: AppStrings.get('text_ai_tag_search'), trailingText: this.scopeLabel(this.scope),
          trailingDropdown: true, dropdownMenuEnabled: true,
          dropdownMenuBuilder: (select: (action: () => void) => void) => { this.Scopes(select) } })
        ListDivider()
        ConciseListRow({ title: AppStrings.get('text_ai_privacy'), subtitle: AppStrings.get('text_ai_privacy_hint'),
          leadingIcon: $r('sys.symbol.info_circle'), action: () => { this.privacy() } })
        if (this.failure) {
          ListDivider()
          ConciseListRow({ title: AppStrings.get(this.failure), wrapTitle: true, showChevron: false,
            action: () => { this.reload() } })
        }
      }
    }.width('100%')
  }
}
