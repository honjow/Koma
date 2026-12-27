import { SymbolGlyphModifier } from '@kit.ArkUI'
import { AppStrings } from '../i18n/AppStrings'
import { LLM_REASONING_EFFORTS } from '../readerTranslation/model/LlmSourceProfile'
import { ConciseListRow } from './ui/ConciseListRow'

@ComponentV2
export struct LlmReasoningEffortRow {
  @Param value: string = ''
  @Event onSelect: (effort: string) => void = () => {}

  private label(effort: string): string {
    return effort || AppStrings.get('llm_reasoning_effort_model_default')
  }

  @Builder
  private ReasoningMenu(select: (action: () => void) => void) {
    Menu() {
      ForEach(LLM_REASONING_EFFORTS, (effort: string) => {
        MenuItem({ content: this.label(effort),
          symbolEndIcon: this.value === effort ? new SymbolGlyphModifier($r('sys.symbol.checkmark')) : undefined })
          .onClick(() => { select(() => { this.onSelect(effort) }) })
      })
    }
  }

  build() {
    ConciseListRow({ title: AppStrings.get('llm_reasoning_effort'),
      leadingIcon: $r('sys.symbol.slider_horizontal_2_square'), trailingText: this.label(this.value),
      trailingDropdown: true, dropdownMenuEnabled: true,
      dropdownMenuBuilder: (select: (action: () => void) => void) => { this.ReasoningMenu(select) } })
  }
}
