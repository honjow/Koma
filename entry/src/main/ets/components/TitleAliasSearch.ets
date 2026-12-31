import { common } from '@kit.AbilityKit'
import { LengthMetrics, SymbolGlyphModifier, UIContext } from '@kit.ArkUI'
import { HdsNavigationMenuItemOptions } from '@kit.UIDesignKit'
import { AppStrings } from '../i18n/AppStrings'
import { aliasLanguageKey, TitleAliases, TitleAliasAiService, TitleAliasInput, rankAliasesForTarget } from '../readerTranslation/services/TitleAliasAiService'
import { SearchRouteChromeState } from '../state/SearchRouteChromeState'
import { KomaChipSize } from '../theme/KomaChipSize'
import { ThemeConstants } from '../theme/ThemeConstants'
import { komaShowToast, komaToastOptions } from '../theme/KomaPopupOptions'
import { textAiFailure } from './TextAiActions'
import { controlFeedback } from './ui/KomaChangingText'
import { KomaEmptyState } from './ui/KomaEmptyState'
import { KomaMenuChip } from './ui/KomaMenuChip'

export function aliasAction(chrome: SearchRouteChromeState, enabled: boolean): HdsNavigationMenuItemOptions {
  return { content: {
    label: AppStrings.get(chrome.aliasLoading ? 'common_cancel' : chrome.aliasActive ? 'common_collapse' : 'text_ai_alias_generate'),
    icon: chrome.aliasLoading || chrome.aliasActive ?
      new SymbolGlyphModifier($r('sys.symbol.AI')).fontColor([ThemeConstants.BRAND_PRIMARY]) : $r('sys.symbol.AI'),
    isEnabled: enabled, action: (): void => { chrome.aliasRequestSeq++ },
  } }
}

// Sessions belong to the search, never to a list cell. The persistent service cache is
// shared between platforms. Only a previous explicit request can enable local reranking.
@ObservedV2
export class TitleAliasSearch {
  @Trace values: string[] = []
  @Trace private result?: TitleAliases
  private title: string = ''
  private author?: string
  private serial: number = 0
  private abort?: () => void

  language(alias: string): string {
    const key = this.result ? aliasLanguageKey(this.result, alias) : ''
    return key ? AppStrings.get(key) : ''
  }

  cancel(chrome: SearchRouteChromeState): void {
    this.serial++
    this.abort?.()
    this.abort = undefined
    chrome.aliasLoading = false
  }

  reset(chrome: SearchRouteChromeState): void {
    this.cancel(chrome)
    this.values = []
    chrome.aliasActive = false
    this.result = undefined
  }

  restore(book: TitleAliasInput, hint: string, chrome: SearchRouteChromeState): boolean {
    if (!this.result || this.title !== book.title || this.author !== book.author) {
      this.reset(chrome)
      return false
    }
    this.values = rankAliasesForTarget(this.result, hint)
    chrome.aliasActive = this.values.length > 0
    return chrome.aliasActive
  }

  async toggle(ui: UIContext, book: TitleAliasInput, hint: string, chrome: SearchRouteChromeState,
    visible: () => boolean, settings: () => void): Promise<void> {
    if (!visible()) return
    if (chrome.aliasLoading || this.values.length) {
      ui.animateTo(controlFeedback(), (): void => { this.reset(chrome) })
      return
    }
    const token = ++this.serial
    const query = chrome.query
    const change = chrome.queryChangeSeq
    const submit = chrome.querySubmitSeq
    const current = (): boolean => token === this.serial && visible() && chrome.query === query &&
      chrome.queryChangeSeq === change && chrome.querySubmitSeq === submit
    ui.animateTo(controlFeedback(), (): void => { chrome.aliasLoading = true })
    try {
      const result = await TitleAliasAiService.generate(ui.getHostContext() as common.UIAbilityContext, book, hint, {
        current, registerCancel: (cancel: () => void): void => { this.abort = cancel },
      })
      if (!current()) return
      this.result = result
      this.title = book.title
      this.author = book.author
      ui.animateTo(controlFeedback(), (): void => {
        chrome.aliasLoading = false
        if (this.restore(book, hint, chrome)) chrome.submitQuery(this.values[0])
        else komaShowToast(ui, komaToastOptions({ message: AppStrings.get('text_ai_alias_empty') }))
      })
    } catch (error) {
      if (current()) textAiFailure(ui, error as Error, (): void => { if (current()) settings() })
    } finally {
      if (this.serial === token) {
        this.abort = undefined
        ui.animateTo(controlFeedback(), (): void => { chrome.aliasLoading = false })
      }
    }
  }
}

@ComponentV2
export struct TitleAliasRail {
  @Require @Param chrome: SearchRouteChromeState
  @Require @Param search: TitleAliasSearch

  build() {
    Scroll() {
      Row({ space: KomaChipSize.COMPACT_GAP }) {
        ForEach(this.search.values, (alias: string) => {
          Row() {
            KomaMenuChip({ prefixLabel: this.search.language(alias), label: alias, tintedWhenActive: true, active: this.chrome.query === alias, showIndicator: false,
              controlHeight: KomaChipSize.COMPACT_HEIGHT, motionPrefix: alias })
          }.height(KomaChipSize.COMPACT_RAIL_HIT_HEIGHT)
            .accessibilityText(this.search.language(alias) + ' ' + alias).accessibilitySelected(this.chrome.query === alias)
            .accessibilityRole(AccessibilityRoleType.BUTTON)
            .onClick((): void => {
              if (!this.search.values.includes(alias)) return
              this.getUIContext().animateTo(controlFeedback(), (): void => { this.chrome.submitQuery(alias) })
            })
        }, (alias: string): string => alias)
      }
    }.width('100%').align(Alignment.Start)
      .scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
      .fadingEdge(true, { fadingEdgeLength: LengthMetrics.vp(16) })
  }
}


@ComponentV2
export struct TitleAliasEmpty {
  @Require @Param title: string
  @Require @Param chrome: SearchRouteChromeState
  @Param hint: string = ''
  @Event request: () => void = () => {}

  build() {
    KomaEmptyState({ centered: true, icon: $r('sys.symbol.magnifyingglass'), title: this.title,
      message: AppStrings.get(this.chrome.aliasActive ? 'text_ai_alias_try_another' : 'text_ai_alias_hint') +
        (this.hint ? '\n' + this.hint : ''),
      showAction: !this.chrome.aliasActive,
      actionLabel: AppStrings.get(this.chrome.aliasLoading ? 'common_cancel' : 'text_ai_alias_search'),
      action: this.request })
      .padding({ top: ThemeConstants.SPACE_XL, bottom: ThemeConstants.SPACE_LG })
  }
}
