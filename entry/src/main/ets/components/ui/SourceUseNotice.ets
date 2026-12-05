import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { promptAction } from '@kit.ArkUI'
import { AppStrings } from '../../i18n/AppStrings'
import { komaDialogMaterial, komaToastOptions } from '../../theme/KomaPopupOptions'

export type SourceUseNoticeAction = 'import' | 'subscription'

const STORE_NAME = 'koma_source_use_notice_v1'
const CONFIRMED_ACTIONS = 'sourceUseNotice.confirmedActions'
let confirmationPending = false

export async function showSourceUseNotice(ui: UIContext, confirmation: boolean = false): Promise<boolean> {
  const options: promptAction.ShowDialogOptions = {
    title: AppStrings.get('source_use_notice_title'),
    message: AppStrings.get('source_use_notice_message'),
    systemMaterial: komaDialogMaterial(),
    buttons: confirmation ? [
      { text: AppStrings.get('common_cancel'), color: $r('sys.color.font_secondary') },
      { text: AppStrings.get('source_use_notice_continue'), color: $r('app.color.koma_accent') },
    ] : [
      { text: AppStrings.get('common_confirm'), color: $r('app.color.koma_accent') },
    ],
  }
  try {
    const result = await ui.getPromptAction().showDialog(options)
    return confirmation && result.index === 1
  } catch (_error) {
    return false
  }
}

export async function requireSourceUseNotice(ui: UIContext, context: common.UIAbilityContext,
  action: SourceUseNoticeAction): Promise<boolean> {
  if (confirmationPending) return false
  confirmationPending = true
  try {
    const store = await preferences.getPreferences(context, STORE_NAME)
    const saved = await store.get(CONFIRMED_ACTIONS, 0)
    const confirmed = typeof saved === 'number' ? saved : 0
    const flag = action === 'import' ? 1 : 2
    if ((confirmed & flag) !== 0) return true
    if (!await showSourceUseNotice(ui, true)) return false
    await store.put(CONFIRMED_ACTIONS, confirmed | flag)
    try {
      await store.flush()
    } catch (error) {
      await store.put(CONFIRMED_ACTIONS, confirmed)
      throw error as Error
    }
    return true
  } catch (_error) {
    try {
      ui.getPromptAction().showToast(komaToastOptions({ message: AppStrings.get('source_use_notice_save_failed') }))
    } catch (_toastError) {
    }
    return false
  } finally {
    confirmationPending = false
  }
}
