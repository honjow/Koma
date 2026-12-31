import { FormInputFocus, ScrollSearch } from '../state/ScrollInputFocus'
import { KomaControlMaterial, komaControlMaterial, komaGlass, komaBlurDisabled } from '../theme/KomaMaterial'
import { ThemeConstants } from '../theme/ThemeConstants'
import { uiMaterial } from '@kit.ArkUI'
import { deviceInfo } from '@kit.BasicServicesKit'

let komaSearchFieldSeq: number = 0

@ComponentV2
export struct KomaSearchField {
  @Param value: string = ''
  @Local private fieldText: string = ''
  @Param placeholder: ResourceStr = ''
  @Consumer('koma.formInputFocus') private formFocus?: FormInputFocus = undefined
  @Param titleSearch?: ScrollSearch = undefined
  @Param autoFocus: boolean = false
  @Param showSearchButton: boolean = false
  @Param searchButtonText: ResourceStr = ''
  @Param useSystemMaterial: boolean = false
  @Event change: (value: string) => void = (_value: string) => {}
  @Event submit: (value: string) => void = (_value: string) => {}
  @Event focusChange: (fieldId: string, focused: boolean) => void = (_fieldId: string, _focused: boolean) => {}
  private fieldId: string = `komaSearchField-${komaSearchFieldSeq++}`
  private focusTimer: number = -1
  private mounted: boolean = false

  aboutToAppear(): void {
    this.mounted = true
    this.fieldText = this.value
    this.onAutoFocusChange()
  }

  aboutToDisappear(): void {
    this.mounted = false
    this.updateFocus(false)
    this.cancelSearchFocus()
  }

  @Monitor('autoFocus')
  private onAutoFocusChange(): void {
    this.cancelSearchFocus()
    if (!this.mounted || !this.autoFocus) return
    // Keep the original wait for the expanding field. Its window may close
    // before ArkUI delivers the component's disappearance callback.
    const dragRevision = this.titleSearch?.dragRevision
    const timer: number = setTimeout((): void => {
      if (this.focusTimer !== timer) return
      this.focusTimer = -1
      if (!this.mounted || !this.autoFocus || dragRevision !== this.titleSearch?.dragRevision) return
      try {
        this.getUIContext().getFocusController().requestFocus(this.fieldId)
      } catch (_) {
        // A detached window has no focus target.
      }
    }, 80)
    this.focusTimer = timer
  }

  private cancelSearchFocus(): void {
    if (this.focusTimer === -1) return
    clearTimeout(this.focusTimer)
    this.focusTimer = -1
  }

  private updateFocus(focused: boolean): void {
    if (!this.titleSearch) {
      if (focused) this.formFocus?.focus(this)
      else this.formFocus?.blur(this)
    }
    this.focusChange(this.fieldId, focused)
  }

  @Monitor('value')
  private onExternalValueChange(): void {
    if (this.value !== this.fieldText) {
      this.fieldText = this.value
    }
  }

  @Computed
  private get useGlass(): boolean {
    return this.useSystemMaterial && deviceInfo.apiAvailable('26.0.0') && !komaBlurDisabled()
  }

  @Computed
  private get fieldMaterial(): KomaControlMaterial {
    if (!this.useGlass) return komaControlMaterial()
    if (deviceInfo.apiAvailable('26.0.0')) {
      return new KomaControlMaterial(komaGlass({
        style: uiMaterial.ImmersiveStyle.ULTRA_THIN,
        colorInvert: true,
        applyShadow: true,
        interactive: true,
      }))
    }
    return komaControlMaterial()
  }

  private fieldColor(): ResourceColor {
    if (this.useGlass) return Color.Transparent
    return this.useSystemMaterial && komaBlurDisabled() ? ThemeConstants.FLOATING_FILL : ThemeConstants.CARD
  }

  build() {
    Search({ value: this.fieldText, placeholder: this.placeholder })
      .id(this.fieldId)
      .onFocus((): void => { this.updateFocus(true) })
      .onBlur((): void => { this.updateFocus(false) })
      .width('100%')
      .height(ThemeConstants.INPUT_HEIGHT)
      .placeholderColor(ThemeConstants.TEXT_SECONDARY)
      .textFont({ size: ThemeConstants.FONT_SIZE_BODY, weight: FontWeight.Regular })
      .backgroundColor(this.fieldColor())
      .attributeModifier(this.fieldMaterial)
      .searchButton(this.showSearchButton ? this.searchButtonText : '', { fontColor: ThemeConstants.BRAND_PRIMARY })
      .onChange((value: string) => {
        this.fieldText = value
        this.change(value)
      })
      .onSubmit((value: string) => {
        this.fieldText = value
        this.submit(value)
      })
  }
}
