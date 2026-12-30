import { CustomContentDialogV2, LengthMetrics } from '@kit.ArkUI'
import { AppStrings } from '../../i18n/AppStrings'
import { ThemeConstants } from '../../theme/ThemeConstants'
import { KomaFormTextField } from './KomaFormTextField'

// AdvancedDialogV2Button always closes after the callback. Forms that validate
// or await an operation let the caller control dismissal with native Buttons.
@ComponentV2
export struct KomaDialogActionRow {
  @Param busy: boolean = false
  @Param confirmEnabled: boolean = true
  @Param confirmLabel: string = ''
  @Event confirm: () => void = () => {}
  @Event cancel: () => void = () => {}

  build() {
    Row({ space: ThemeConstants.SPACE_SM }) {
      Button(AppStrings.get('common_cancel')).buttonStyle(ButtonStyleMode.TEXTUAL)
        .layoutWeight(1).enabled(!this.busy).onClick(() => { this.cancel() })
      Divider().vertical(true).height(24)
      Button(this.confirmLabel).buttonStyle(ButtonStyleMode.TEXTUAL)
        .layoutWeight(1).enabled(this.confirmEnabled && !this.busy)
        .onClick(() => { this.confirm() })
    }.width('100%').padding({ top: ThemeConstants.SPACE_SM })
  }
}

// The stacked variant keeps the system dialog's title, content insets and
// three native text buttons. It shares the form row's dismissal contract:
// an asynchronous action must finish before its caller closes the dialog.
@ComponentV2
export struct KomaDialogWithPendingActions {
  @Require @Param title: string
  @BuilderParam actions: () => void = this.emptyBody
  @BuilderParam body: () => void = this.emptyBody

  @Builder
  private emptyBody() {}

  @Builder
  private content() {
    Column({ space: ThemeConstants.SPACE_SM }) {
      Column() {
        this.body()
      }.width('100%').padding({ left: ThemeConstants.SPACE_SM, right: ThemeConstants.SPACE_SM })
      Column({ space: ThemeConstants.SPACE_XS }) {
        this.actions()
      }.width('100%')
    }.width('100%')
  }

  build() {
    CustomContentDialogV2({
      primaryTitle: this.title,
      contentAreaPadding: { start: LengthMetrics.vp(ThemeConstants.SPACE_LG), end: LengthMetrics.vp(ThemeConstants.SPACE_LG),
        top: LengthMetrics.vp(0), bottom: LengthMetrics.vp(ThemeConstants.SPACE_SM) },
      contentBuilder: () => { this.content() },
    })
  }
}

@ComponentV2
export struct KomaDialogTextAction {
  // 文字操作显式跟随应用主题，调用方可弱化次操作。
  @Param fontColor: ResourceColor = ThemeConstants.BRAND_PRIMARY
  @Param fontWeight: FontWeight = FontWeight.Medium
  @Require @Param label: string
  @Param isEnabled: boolean = true
  @Event action: () => void = () => {}

  build() {
    Button(this.label)
      .buttonStyle(ButtonStyleMode.TEXTUAL)
      .fontColor(this.fontColor).fontWeight(this.fontWeight)
      .width('100%')
      .constraintSize({ minHeight: ThemeConstants.BUTTON_HEIGHT })
      .enabled(this.isEnabled)
      .onClick(() => { this.action() })
  }
}

@ComponentV2
export struct KomaTextInputDialog {
  @Param title: string = ''
  @Param label: string = ''
  @Param wrapLabel: boolean = false
  @Param placeholder: string = ''
  @Param value: string = ''
  @Param secondaryLabel: string = ''
  @Param secondaryPlaceholder: string = ''
  @Param secondaryValue: string = ''
  @Param error: string = ''
  @Param busy: boolean = false
  @Param confirmEnabled: boolean = true
  @Param confirmLabel: string = ''
  @Event change: (value: string) => void = () => {}
  @Event secondaryChange: (value: string) => void = () => {}
  @Event confirm: () => void = () => {}
  @Event cancel: () => void = () => {}

  @Builder
  private Field() {
    Column({ space: ThemeConstants.SPACE_SM }) {
      KomaFormTextField({ label: this.label, wrapLabel: this.wrapLabel, placeholder: this.placeholder, value: this.value,
        isEnabled: !this.busy, change: this.change,
        submit: (): void => { if (this.confirmEnabled && !this.busy) this.confirm() } })
      if (this.secondaryLabel.length > 0) {
        KomaFormTextField({ label: this.secondaryLabel, placeholder: this.secondaryPlaceholder,
          value: this.secondaryValue, isEnabled: !this.busy, change: this.secondaryChange,
          submit: (): void => { if (this.confirmEnabled && !this.busy) this.confirm() } })
      }
      Row({ space: ThemeConstants.SPACE_SM }) {
        Text(this.error).layoutWeight(1).fontSize(ThemeConstants.FONT_SIZE_META).fontColor(ThemeConstants.TEXT_SECONDARY)
        LoadingProgress().width(24).height(24).color(ThemeConstants.BRAND_PRIMARY)
          .visibility(this.busy ? Visibility.Visible : Visibility.Hidden)
      }.width('100%').constraintSize({ minHeight: 24 })
      KomaDialogActionRow({ busy: this.busy, confirmEnabled: this.confirmEnabled, confirmLabel: this.confirmLabel,
        cancel: this.cancel, confirm: this.confirm })
    }.width('100%')
  }

  build() {
    CustomContentDialogV2({ primaryTitle: this.title, contentBuilder: (): void => { this.Field() } })
  }
}
