import { LlmTextError } from '../readerTranslation/services/LlmTextError'
import { UIContext } from '@kit.ArkUI'
import { AppStrings } from '../i18n/AppStrings'
import { LibraryContentMotion } from '../state/LibraryMotion'
import { CONTROL_CHANGE_MS, controlFeedback } from './ui/KomaChangingText'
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
    'text_ai_scope_empty', 'text_ai_copy_failed', 'text_ai_budget_exceeded']
  komaShowToast(ui, komaToastOptions({ message: AppStrings.get(known.includes(key) ? key : 'text_ai_failed') }))
}

// One exit for the synopsis and all wrapping tags. Comment rows own their own
// instance. LibraryContentMotion invalidates both queued frames and stale finishes.
@ObservedV2
export class TextAiContentMotion {
  @Trace alpha: number = 1
  private readonly motion: LibraryContentMotion = new LibraryContentMotion()

  reset(): void {
    this.motion.cancel()
    this.alpha = 1
  }

  change(ui: UIContext, changed: boolean, swap: () => void): void {
    if (!controlFeedback().duration) {
      this.reset()
      swap()
      return
    }
    if (!changed) {
      // A reverse tap before the transparent frame keeps the original subtree.
      this.motion.cancel()
      ui.animateTo(controlFeedback(), (): void => { swap(); this.alpha = 1 })
      return
    }
    this.motion.update(ui, CONTROL_CHANGE_MS / 2, (): boolean => true, (): void => {
      this.alpha = 0
    }, (): void => {
      // Only the new layout participates in the resize. Never crossfade two
      // selectable texts or two sets of Markdown link handlers.
      ui.animateTo(controlFeedback(), swap)
      this.motion.update(ui, CONTROL_CHANGE_MS / 2, (): boolean => true, (): void => { this.alpha = 1 })
    })
  }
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
          loading: this.view.loading, animateLoading: true, isEnabled: true,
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
    .fontColor(ThemeConstants.TEXT_SECONDARY).height(ThemeConstants.ACTION_CHIP_HEIGHT)
    .responseRegion({ x: 0, y: (ThemeConstants.ACTION_CHIP_HEIGHT - ThemeConstants.TOUCH_TARGET_SM) / 2,
      width: '100%', height: ThemeConstants.TOUCH_TARGET_SM })
    .transition(TransitionEffect.OPACITY)
    .onClick(action)
}
