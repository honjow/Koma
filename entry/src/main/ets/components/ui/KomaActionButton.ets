import { ChapterChoiceText, CONTROL_CHANGE_MS, KomaChangingText } from './KomaChangingText'
import { LibraryContentMotion } from '../../state/LibraryMotion'
import { komaMenuOptions } from '../../theme/KomaPopupOptions'
import { ThemeConstants } from '../../theme/ThemeConstants'

export type KomaActionButtonKind = 'primary' | 'secondary' | 'danger' | 'ghost'

// Native Button stays disabled; its custom content avoids the platform's
// additional disabled alpha being multiplied into our disabled palette.
class KomaDisabledActionContent implements ContentModifier<ButtonConfiguration> {
  label: ResourceStr
  icon: Resource | undefined
  trailingContent: Resource | string | undefined
  controlHeight: number
  horizontalPadding: number
  expand: boolean
  foreground: ResourceColor
  background: ResourceColor
  borderColor: ResourceColor
  borderWidth: number

  constructor(
    label: ResourceStr, icon: Resource | undefined, trailingContent: Resource | string | undefined, controlHeight: number,
    horizontalPadding: number, expand: boolean, foreground: ResourceColor,
    background: ResourceColor, borderColor: ResourceColor, borderWidth: number,
  ) {
    this.label = label
    this.icon = icon
    this.trailingContent = trailingContent
    this.controlHeight = controlHeight
    this.horizontalPadding = horizontalPadding
    this.expand = expand
    this.foreground = foreground
    this.background = background
    this.borderColor = borderColor
    this.borderWidth = borderWidth
  }

  applyContent(): WrappedBuilder<[ButtonConfiguration]> {
    return wrapBuilder(disabledActionContent)
  }
}

@Builder
function disabledActionContent(configuration: ButtonConfiguration) {
  Row({ space: (configuration.contentModifier as KomaDisabledActionContent).trailingContent === undefined ?
    ThemeConstants.SPACE_SM : ThemeConstants.SPACE_XS }) {
    if ((configuration.contentModifier as KomaDisabledActionContent).icon !== undefined) {
      SymbolGlyph((configuration.contentModifier as KomaDisabledActionContent).icon)
        .fontSize(ThemeConstants.FONT_SIZE_HEADING)
        .fontColor([(configuration.contentModifier as KomaDisabledActionContent).foreground])
    }
    Text((configuration.contentModifier as KomaDisabledActionContent).label)
      .fontSize(ThemeConstants.FONT_SIZE_BODY)
      .fontWeight(FontWeight.Medium)
      .fontColor((configuration.contentModifier as KomaDisabledActionContent).foreground)
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
      .flexShrink((configuration.contentModifier as KomaDisabledActionContent).trailingContent === undefined ? 0 : 1)
    actionButtonTrailingContent((configuration.contentModifier as KomaDisabledActionContent).trailingContent,
      (configuration.contentModifier as KomaDisabledActionContent).foreground)
  }
  .width((configuration.contentModifier as KomaDisabledActionContent).expand ? '100%' : undefined)
  .height((configuration.contentModifier as KomaDisabledActionContent).controlHeight)
  .justifyContent(FlexAlign.Center)
  .alignItems(VerticalAlign.Center)
  .padding({
    left: (configuration.contentModifier as KomaDisabledActionContent).horizontalPadding,
    right: (configuration.contentModifier as KomaDisabledActionContent).horizontalPadding,
  })
  .backgroundColor((configuration.contentModifier as KomaDisabledActionContent).background)
  .border({
    width: (configuration.contentModifier as KomaDisabledActionContent).borderWidth,
    color: (configuration.contentModifier as KomaDisabledActionContent).borderColor,
  })
  .borderRadius((configuration.contentModifier as KomaDisabledActionContent).controlHeight / 2)
}

@Builder
function actionButtonTrailingContent(content: Resource | string | undefined, foreground: ResourceColor) {
  if (typeof content === 'string') {
    Text(content)
      .fontSize(ThemeConstants.FONT_SIZE_TITLE)
      .fontWeight(FontWeight.Medium)
      .fontColor(foreground)
      .flexShrink(0)
      .accessibilityLevel('no')
  } else if (content !== undefined) {
    SymbolGlyph(content)
      .fontSize(ThemeConstants.FONT_SIZE_HEADING)
      .fontColor([foreground])
      .flexShrink(0)
      .accessibilityLevel('no')
  }
}

export interface ChapterBatchLabels {
  idle: string
  active: string
}

@ComponentV2
export struct KomaActionButton {
  @Param componentId: string = ''
  @Param label: ResourceStr = ''
  @Param kind: KomaActionButtonKind = 'secondary'
  @Param isEnabled: boolean = true
  @Param fill: boolean = false
  @Param fullWidth: boolean = false
  @Param busy: boolean = false
  @Param controlHeight: number = ThemeConstants.BUTTON_HEIGHT
  @Param hitRegion: Rectangle | undefined = undefined
  @Param icon: Resource | undefined = undefined
  @Param trailingContent: Resource | string | undefined = undefined
  @Param horizontalPadding: number | undefined = undefined
  @Param accessibilityLabel: string | undefined = undefined
  @Param maxWidth: Length | undefined = undefined
  @BuilderParam menuBuilder?: () => void
  @Param accentColor: ResourceColor | undefined = undefined
  @Param contentColor: ResourceColor | undefined = undefined
  @Param fillColor: ResourceColor | undefined = undefined
  @Param strokeColor: ResourceColor | undefined = undefined
  @Param compact: boolean = false
  @Param animateContent: boolean = false
  @Param chapterBatch: ChapterBatchLabels | undefined = undefined
  @Event action: () => void = () => {}
  @Local private ink?: ResourceColor
  @Local private fillInk?: ResourceColor
  private readonly feedback: LibraryContentMotion = new LibraryContentMotion()

  aboutToAppear(): void {
    if (this.animateContent) this.paintButton()
  }

  aboutToDisappear(): void { this.feedback.cancel() }

  private paintButton(): void {
    this.ink = this.buttonForegroundColor()
    this.fillInk = this.buttonBackgroundColor()
  }

  @Monitor('kind', 'contentColor', 'isEnabled')
  private changeButton(): void {
    if (this.animateContent) {
      this.feedback.update(this.getUIContext(), CONTROL_CHANGE_MS, (): boolean => this.isEnabled,
        (): void => { this.paintButton() })
    }
  }

  private buttonForegroundColor(): ResourceColor {
    if (!this.isEnabled) {
      return $r('sys.color.font_secondary')
    }
    if (this.contentColor !== undefined) {
      return this.contentColor
    }
    if (this.kind === 'primary' && this.accentColor === undefined && this.fillColor === undefined) {
      return $r('app.color.koma_action_on_accent')
    }
    if (this.kind === 'primary' || this.kind === 'danger') {
      return ThemeConstants.TEXT_ON_BRAND
    }
    if (this.kind === 'ghost') {
      return this.accentColor ?? ThemeConstants.BRAND_PRIMARY
    }
    return this.accentColor ?? ThemeConstants.BRAND_PRIMARY
  }

  private buttonBackgroundColor(): ResourceColor {
    if (!this.isEnabled) {
      return this.kind === 'ghost' ? Color.Transparent : $r('sys.color.ohos_id_color_button_normal')
    }
    if (this.fillColor !== undefined) {
      return this.fillColor
    }
    if (this.kind === 'primary') {
      return this.accentColor ?? ThemeConstants.BRAND_PRIMARY
    }
    if (this.kind === 'danger') {
      return ThemeConstants.DANGER
    }
    if (this.kind === 'ghost') {
      return Color.Transparent
    }
    return $r('sys.color.ohos_id_color_button_normal')
  }

  private buttonBorderColor(): ResourceColor {
    if (this.strokeColor !== undefined) {
      return this.strokeColor
    }
    return Color.Transparent
  }

  private buttonBorderWidth(): number {
    return this.strokeColor === undefined ? 0 : 1
  }

  private buttonCornerRadius(): number {
    return this.controlHeight / 2
  }

  private buttonHorizontalPadding(): number {
    return this.horizontalPadding ?? (this.compact ? ThemeConstants.SPACE_MD : ThemeConstants.SPACE_LG)
  }

  private disabledContent(): KomaDisabledActionContent | undefined {
    if (this.isEnabled && !this.busy) {
      return undefined
    }
    return new KomaDisabledActionContent(this.label, this.icon, this.trailingContent, this.controlHeight,
      this.buttonHorizontalPadding(), this.fullWidth || this.fill,
      this.buttonForegroundColor(), this.buttonBackgroundColor(),
      this.buttonBorderColor(), this.buttonBorderWidth())
  }

  @Builder
  private ButtonContent() {
    Row({ space: this.trailingContent === undefined ? ThemeConstants.SPACE_SM : ThemeConstants.SPACE_XS }) {
      if (this.icon !== undefined) {
        SymbolGlyph(this.icon)
          .fontSize(ThemeConstants.FONT_SIZE_HEADING)
          .fontColor([this.ink ?? this.buttonForegroundColor()])
      }
      if (this.animateContent && typeof this.label === 'string') {
        KomaChangingText({ value: this.label, textSize: ThemeConstants.FONT_SIZE_BODY, weight: FontWeight.Medium,
          ink: this.ink ?? this.buttonForegroundColor() }).flexShrink(0)
      } else {
        Text(this.label)
          .fontSize(ThemeConstants.FONT_SIZE_BODY)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.buttonForegroundColor())
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .flexShrink(this.trailingContent === undefined ? 0 : 1)
      }
      if (typeof this.trailingContent === 'string') {
        Text(this.trailingContent)
          .fontSize(ThemeConstants.FONT_SIZE_TITLE)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.buttonForegroundColor())
          .flexShrink(0)
          .accessibilityLevel('no')
      } else if (this.trailingContent !== undefined) {
        SymbolGlyph(this.trailingContent)
          .fontSize(ThemeConstants.FONT_SIZE_HEADING)
          .fontColor([this.buttonForegroundColor()])
          .flexShrink(0)
          .accessibilityLevel('no')
      }
    }
    .height(this.controlHeight)
    .justifyContent(FlexAlign.Center)
    .alignItems(VerticalAlign.Center)
    .padding({ left: this.buttonHorizontalPadding(), right: this.buttonHorizontalPadding() })
  }

  @Builder
  private MenuContent() {
    if (this.menuBuilder) {
      this.menuBuilder()
    }
  }

  build() {
    if (this.menuBuilder !== undefined) {
      // Let the native anchor own dismissal. A selection can refresh this
      // button before the exit animation ends, while a show flag is still true.
      Button({ type: ButtonType.Normal, stateEffect: true }) {
        if (this.isEnabled && !this.busy) {
          this.ButtonContent()
        }
      }
        .width(this.fullWidth ? '100%' : undefined)
        .height(this.controlHeight)
        .responseRegion(this.hitRegion)
        .id(this.componentId)
        .layoutWeight(this.fill ? 1 : 0)
        .backgroundColor(this.isEnabled && !this.busy ? this.buttonBackgroundColor() : undefined)
        .border({ width: this.buttonBorderWidth(), color: this.buttonBorderColor() })
        .borderRadius(this.buttonCornerRadius())
        .opacity(1)
        .enabled(this.isEnabled && !this.busy)
        .contentModifier(this.disabledContent())
        .constraintSize({ maxWidth: this.maxWidth })
        .accessibilityText(this.accessibilityLabel)
        .bindMenu(this.MenuContent(), komaMenuOptions())
    } else {
      Button({ type: ButtonType.Normal, stateEffect: true }) {
        if (this.isEnabled && !this.busy) {
          if (this.chapterBatch !== undefined) {
            ChapterChoiceText({ label: this.chapterBatch.idle, activeLabel: this.chapterBatch.active,
              selected: this.kind === 'primary',
              idleInk: ThemeConstants.BRAND_PRIMARY, idleFill: $r('sys.color.ohos_id_color_button_normal'),
              buttonHeight: this.controlHeight, buttonInset: this.buttonHorizontalPadding() })
          } else {
            this.ButtonContent()
          }
        }
      }
        .width(this.fullWidth ? '100%' : undefined)
        .height(this.controlHeight)
        .responseRegion(this.hitRegion)
        .id(this.componentId)
        .layoutWeight(this.fill ? 1 : 0)
        .backgroundColor(this.isEnabled && !this.busy ?
          (this.chapterBatch ? Color.Transparent : (this.fillInk ?? this.buttonBackgroundColor())) : undefined)
        .border({ width: this.buttonBorderWidth(), color: this.buttonBorderColor() })
        .borderRadius(this.buttonCornerRadius())
        .opacity(1)
        .enabled(this.isEnabled && !this.busy)
        .contentModifier(this.disabledContent())
        .constraintSize({ maxWidth: this.maxWidth })
        .accessibilityText(this.accessibilityLabel)
        .onClick(() => { this.action() })
    }
  }
}
