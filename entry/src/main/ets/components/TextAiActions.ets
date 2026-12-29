import { LlmTextError } from '../readerTranslation/services/LlmTextError'
import { UIContext } from '@kit.ArkUI'
import { AppStrings } from '../i18n/AppStrings'
import { KomaIconButton } from './ui/KomaIconButton'
import { komaAlertOptions, komaShowToast, komaToastOptions } from '../theme/KomaPopupOptions'
import { ThemeConstants } from '../theme/ThemeConstants'
import { DetailTranslationView } from '../readerTranslation/services/DetailTranslationSession'
import { MangaDetailSectionTitle } from './MangaDetailHeader'

export function textAiFailure(ui: UIContext, error: Error, openSettings: () => void): void {
  const key = error.message
  const invalid = error instanceof LlmTextError && error.codes.some((code: string): boolean =>
    ['http_401', 'http_403', 'http_404', 'missingCredential', 'invalidModel', 'modelDisabled',
      'unsupportedSource'].includes(code))
  if (invalid || ['llm_binding_not_configured', 'llm_pick_connection_first', 'llm_no_model_api', 'llm_model_blocked',
    'chapter_order_connection_credentials', 'chapter_order_binding_changed', 'text_ai_invalid_binding'].includes(key)) {
    ui.showAlertDialog(komaAlertOptions({
      title: AppStrings.get('text_ai_setup_title'), message: AppStrings.get('text_ai_setup_hint'),
      primaryButton: { value: AppStrings.get('common_cancel'), action: () => {} },
      secondaryButton: { value: AppStrings.get('text_ai_setup_go'), action: openSettings },
    }))
    return
  }
  const known = ['text_ai_load_failed', 'text_ai_changed', 'text_ai_too_few', 'text_ai_invalid_input', 'text_ai_invalid_response',
    'text_ai_scope_empty', 'text_ai_copy_failed']
  komaShowToast(ui, komaToastOptions({ message: AppStrings.get(known.includes(key) ? key : 'text_ai_failed') }))
}

@ComponentV2
export struct TextAiHeading {
  @Param title: string = ''
  @Param view?: DetailTranslationView = undefined
  @Event action: () => void = () => {}

  build() {
    Row({ space: 10 }) {
      Column() { MangaDetailSectionTitle(this.title) }.layoutWeight(1)
      if (this.view) {
        KomaIconButton({
          icon: $r('sys.symbol.translate'), kind: 'secondary',
          controlSize: ThemeConstants.ACTION_CHIP_HEIGHT, iconSize: 16, iconWeight: FontWeight.Medium,
          loading: this.view.loading, isEnabled: true,
          accentColor: (this.view.loading || this.view.showing) ? ThemeConstants.BRAND_PRIMARY : undefined,
          accessibilityLabel: AppStrings.get(this.view.loading ? 'text_ai_cancel' : this.view.showing ?
            'text_ai_original' : this.view.result ? 'text_ai_translated' : 'text_ai_translate'),
          action: this.action,
        })
      }
    }.width('100%').alignItems(VerticalAlign.Center)
  }
}

@Builder
export function TextAiRefresh(action: () => void) {
  Text(AppStrings.get('text_ai_refresh')).fontSize(ThemeConstants.FONT_SIZE_CAPTION)
    .fontColor(ThemeConstants.TEXT_SECONDARY).height(ThemeConstants.TOUCH_TARGET_SM).onClick(action)
}
