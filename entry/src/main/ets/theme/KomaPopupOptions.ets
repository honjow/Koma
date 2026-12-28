import { komaGlass, komaBlurDisabled, komaPopupBlurStyle } from './KomaMaterial'
import { promptAction, UIContext, uiAppearance, uiMaterial } from '@kit.ArkUI'
import { deviceInfo } from '@kit.BasicServicesKit'
import { ConfigurationConstant } from '@kit.AbilityKit'
import { ThemeConstants } from './ThemeConstants'
import { connectAppearanceState } from '../state/AppearanceState'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'

// Use the same surface policy for bound and imperative popups. Callers keep
// ownership of geometry, keyboard avoidance, dismissal and every action.
function popupMaterial(isSheet: boolean = false): SystemUiMaterial | undefined {
  // Enum arguments are evaluated before a helper's guard. Keep every access
  // to the API-26 namespace inside the direct guard so API-23 startup retains its original surface.
  if (deviceInfo.apiAvailable('26.0.0')) {
    const style = isSheet ? uiMaterial.ImmersiveStyle.ULTRA_THICK : uiMaterial.ImmersiveStyle.THICK
    return komaGlass({ style: style })
  }
  return undefined
}

function komaSheetOwnsBackground(): boolean {
  return deviceInfo.apiAvailable('26.0.0') || komaPopupBlurStyle() !== undefined
}

// Tint only the card fill, so text and icons keep their normal contrast.
export function komaModalCardSurface(): ResourceColor {
  return komaSheetOwnsBackground() ? ThemeConstants.MODAL_CARD : ThemeConstants.CARD
}

type KomaPopupOptions = ContextMenuOptions | AlertDialogParam | promptAction.CustomDialogOptions |
  promptAction.DialogOptions | promptAction.ShowDialogOptions | TextPickerDialogOptionsExt | DatePickerDialogOptions

// Material.empty only removes the inherited immersive surface. It does not
// select ArkUI's fallback blur or tint. Specify both for OFF, and never leave
// the old tint over a regular blur if a retained binding reuses its options.
function applyPopupSurface(options: KomaPopupOptions | SheetOptions,
  adaptive: 'standard' | 'sheet' | 'native'): BlurStyle | undefined {
  const blur = komaPopupBlurStyle()
  if (deviceInfo.apiAvailable('26.0.0')) {
    if (blur !== undefined) options.systemMaterial = uiMaterial.Material.empty
    else options.systemMaterial = adaptive === 'native' ? undefined : popupMaterial(adaptive === 'sheet')
  }
  if (blur === BlurStyle.NONE) options.backgroundColor = options.backgroundColor ?? ThemeConstants.POPUP_FILL
  else if (options.backgroundColor === ThemeConstants.POPUP_FILL) options.backgroundColor = undefined
  return blur
}

function applyPopupMaterial(options: KomaPopupOptions): void {
  options.backgroundBlurStyle = applyPopupSurface(options, 'standard')
}

export function komaMenuOptions(options: MenuOptions = {}): MenuOptions {
  applyPopupMaterial(options)
  return options
}

export function komaContextMenuOptions(options: ContextMenuOptions = {}): ContextMenuOptions {
  applyPopupMaterial(options)
  return options
}

export interface KomaSheetOptions extends SheetOptions {
  onWillDismiss?: undefined
  shouldDismiss?: undefined
  onWillSpringBackWhenDismiss?: undefined
}

/** Ordinary sheets use native dismissal. Any dismissal policy belongs in KomaManagedSheet. */
export function komaSheetOptions(options: KomaSheetOptions): SheetOptions {
  // App sheets have a close action in the shared modal title bar. A second
  // native close button overlaps it on wide windows and uses a different surface.
  options.showClose = false
  // bindSheet supplies an opaque default backplate on some phones. Let the
  // regular blur sample the page, and release that override on a reused binding.
  if (options.blurStyle === BlurStyle.COMPONENT_REGULAR && options.backgroundColor === Color.Transparent) {
    options.backgroundColor = undefined
  }
  options.blurStyle = applyPopupSurface(options, 'sheet')
  if (options.blurStyle === BlurStyle.COMPONENT_REGULAR) {
    options.backgroundColor = options.backgroundColor ?? Color.Transparent
  }
  return options
}

// Native Toasts share the same material owner as the other system popups.
// Keep each caller's text, timing, placement and async API unchanged.
export function komaToastOptions(options: promptAction.ShowToastOptions): promptAction.ShowToastOptions {
  if (deviceInfo.apiAvailable('26.0.0')) options.systemMaterial = popupMaterial()
  return options
}

/** A failed system prompt must not turn an already handled operation into another failure. */
export function komaShowToast(context: UIContext, options: promptAction.ShowToastOptions): void {
  try {
    context.getPromptAction().showToast(options)
  } catch (_error) {
    DiagnosticLogger.warn('ui', 'toast_failed', 'reason=unavailable')
  }
}

// Alert, selection and custom-content dialogs keep their native API/shape.
// Their caller supplies this shared surface instead of a separate local style.
// Two-button confirmations use primaryButton for cancel (left), secondaryButton
// for the confirmed action (right), matching the existing input-dialog order.
type KomaAlertOptions = AlertDialogParamWithConfirm | AlertDialogParamWithButtons | AlertDialogParamWithOptions

export function komaAlertOptions(options: KomaAlertOptions): KomaAlertOptions {
  applyPopupMaterial(options)
  return options
}

export function komaCustomDialogOptions(options: promptAction.CustomDialogOptions): promptAction.CustomDialogOptions {
  applyPopupMaterial(options)
  return options
}

// These two dialogs originally used the system default in adaptive mode.
// The reader owns its image details, single action and dismissal callback.
export function applyKomaInformationDialogSurface(options: AlertDialogParam): void {
  options.backgroundBlurStyle = applyPopupSurface(options, 'native')
}

export function komaLoadingDialogOptions(options: promptAction.CustomDialogOptions): promptAction.CustomDialogOptions {
  applyKomaLoadingDialogSurface(options)
  return options
}

export function applyKomaLoadingDialogSurface(options: promptAction.CustomDialogOptions | promptAction.DialogOptions): void {
  options.backgroundBlurStyle = applyPopupSurface(options, 'native')
}

export function komaPromptDialogOptions(options: promptAction.ShowDialogOptions): promptAction.ShowDialogOptions {
  applyPopupMaterial(options)
  return options
}

export function komaTextPickerOptions(options: TextPickerDialogOptionsExt): TextPickerDialogOptionsExt {
  applyPopupMaterial(options)
  return options
}

export function komaDatePickerOptions(options: DatePickerDialogOptions): DatePickerDialogOptions {
  applyPopupMaterial(options)
  return options
}

// bindSheet owns both the glass and the unblurred tint. A second fill would hide them.
export function komaModalContentBackground(fallback: ResourceColor): ResourceColor {
  return komaSheetOwnsBackground() ? Color.Transparent : fallback
}

function readerMenuDark(): boolean {
  const mode = connectAppearanceState().colorMode
  if (mode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK) return true
  if (mode === ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT) return false
  return uiAppearance.getDarkMode() === uiAppearance.DarkMode.ALWAYS_DARK
}

function applyReaderMenuColor(options: ContextMenuOptions): void {
  if (!deviceInfo.apiAvailable('26.0.0')) return
  // Adaptive material is anchored to the target's actual theme. For ordinary
  // frosting, apply the same theme explicitly to the component blur.
  options.colorMode = AnchoredColorMode.FOLLOW_TARGET
  if (options.backgroundBlurStyle === BlurStyle.COMPONENT_REGULAR) {
    try {
      options.backgroundBlurStyleOptions = { colorMode: readerMenuDark() ? ThemeColorMode.DARK : ThemeColorMode.LIGHT }
    } catch (_error) {
      DiagnosticLogger.warn('reader', 'menu_appearance_failed', 'reason=unavailable')
    }
  }
}

export function komaReaderMenuOptions(options: MenuOptions = {}): MenuOptions {
  komaMenuOptions(options)
  applyReaderMenuColor(options)
  return options
}

export function komaReaderContextMenuOptions(options: ContextMenuOptions = {}): ContextMenuOptions {
  komaContextMenuOptions(options)
  applyReaderMenuColor(options)
  return options
}

// Resolve outside the popup theme. The unblurred branch already shares Koma's
// foreground and fill resources. With follow-system selected, keep the native
// system fallback for glass.
export function komaReaderMenuTextColor(): ResourceColor {
  if (komaBlurDisabled()) return ThemeConstants.TEXT_PRIMARY
  try {
    return readerMenuDark() ? '#F1F3F1' : '#181A18'
  } catch (_error) {
    DiagnosticLogger.warn('reader', 'menu_appearance_failed', 'reason=unavailable')
    // Match the controls' existing initial color when system appearance cannot be read.
    return $r('sys.color.font_primary')
  }
}
