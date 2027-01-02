import { FormInputFocus } from '../../state/ScrollInputFocus'
import { ThemeConstants } from '../../theme/ThemeConstants'

class FormInputPaddingModifier implements AttributeModifier<TextInputAttribute> {
  private contentPadding: Padding | undefined

  constructor(contentPadding: Padding | undefined) {
    this.contentPadding = contentPadding
  }

  applyNormalAttribute(instance: TextInputAttribute): void {
    // Leave ArkUI's native padding untouched unless the caller opts in.
    if (this.contentPadding !== undefined) instance.padding(this.contentPadding)
  }
}

@ComponentV2
export struct KomaFormTextField {
  @Consumer('koma.formInputFocus') private formFocus?: FormInputFocus = undefined
  @Param dialogFocus?: FormInputFocus = undefined
  @Param label: ResourceStr = ''
  // Inline controls share a baseline. Keep their name on the input without a second label row.
  @Param inlineLabel: string | undefined = undefined
  // Source settings opt in; other forms retain their existing single-line label.
  @Param wrapLabel: boolean = false
  @Param placeholder: ResourceStr = ''
  @Param contentPadding: Padding | undefined = undefined
  @Param value: string = ''
  @Param inputId: string | undefined = undefined
  @Param isPassword: boolean = false
  // Login forms mark the account field so the system password vault can pair it
  // with the password field for autofill suggestions and credential save prompts.
  @Param isUsername: boolean = false
  @Param isEnabled: boolean = true
  @Param automaticInputFill: boolean = true
  // Only forms with field validation opt in to the native error state.
  @Param validationError: string | undefined = undefined
  @Event change: (value: string) => void = (_value: string) => {}
  @Event submit?: () => void
  @Event onInputBlur?: () => void
  @Event onInputFocus?: () => void

  build() {
    Column({ space: ThemeConstants.SPACE_XS }) {
      if (this.inlineLabel === undefined) {
        Text(this.label)
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontWeight(FontWeight.Regular)
          .fontColor($r('sys.color.font_secondary'))
          .maxLines(this.wrapLabel ? 2147483647 : 1)
          .textOverflow({ overflow: this.wrapLabel ? TextOverflow.Clip : TextOverflow.Ellipsis })
          .width('100%')
      }

      TextInput({ placeholder: this.placeholder, text: this.value })
        .id(this.inputId)
        .accessibilityDescription(this.inlineLabel ?? '')
        .type(this.isUsername ? InputType.USER_NAME : this.isPassword ? InputType.Password : InputType.Normal)
        .showPassword(false)
        .height(ThemeConstants.BUTTON_HEIGHT)
        .attributeModifier(new FormInputPaddingModifier(this.contentPadding))
        .fontSize(ThemeConstants.FONT_SIZE_BODY)
        .fontColor($r('sys.color.font_primary'))
        .placeholderFont({ size: ThemeConstants.FONT_SIZE_BODY })
        .placeholderColor($r('sys.color.font_tertiary'))
        .backgroundColor($r('sys.color.ohos_id_color_button_normal'))
        .borderRadius(ThemeConstants.LIST_ROW_RADIUS)
        .enabled(this.isEnabled)
        .enableAutoFill(this.automaticInputFill)
        .showError(this.validationError)
        .onFocus(() => {
          (this.dialogFocus ?? this.formFocus)?.focus(this)
          this.onInputFocus?.()
        })
        .onBlur(() => {
          (this.dialogFocus ?? this.formFocus)?.blur(this)
          this.onInputBlur?.()
        })
        .onDisAppear(() => { (this.dialogFocus ?? this.formFocus)?.blur(this) })
        .onChange((next: string) => {
          this.change(next)
        })
        .onSubmit(() => {
          if (this.submit) {
            this.submit()
          }
        })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}
