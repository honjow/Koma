import { komaGlass, komaBlurDisabled } from '../../theme/KomaMaterial'
import { uiMaterial } from '@kit.ArkUI'
import { deviceInfo } from '@kit.BasicServicesKit'
import { LibraryContentMotion } from '../../state/LibraryMotion'
import { controlTransition } from './KomaChangingText'
import { KomaRollingNumber } from './KomaRollingNumber'
import { ThemeConstants } from '../../theme/ThemeConstants'

const TOOLBAR_TRANSITION_MS = 180
const ACTION_WIDTH = 58
const SINGLE_ACTION_WIDTH = 112
const LABEL_GAP = 2
const COUNT_WIDTH = 68

export const SELECTION_TOOLBAR_CLEARANCE = ThemeConstants.TITLE_BAR_HEIGHT + ThemeConstants.SPACE_SM

export interface KomaSelectionToolbarAction {
  id: string
  icon: Resource
  label: string
  accessibilityText: string
  enabled: boolean
  onClick: () => void
  primary?: boolean
}

@ComponentV2
export struct KomaSelectionToolbar {
  @Param actions: KomaSelectionToolbarAction[] = []
  @Param progressText: string = ''
  @Param countText: string = ''
  // The optional visual pair shares one localized accessibility announcement.
  @Param countValue: string = ''
  @Param countCaption: string = ''
  // Sheet controls share the gallery's feedback clock, including motion off.
  @Param sheetFeedback: boolean = false
  @Param bottomInset: number = 0
  @Param contentColor: ResourceColor = ThemeConstants.TEXT_PRIMARY
  @Param disabledContentColor: ResourceColor = ThemeConstants.TEXT_TERTIARY
  @Param fallbackSurfaceColor?: ResourceColor = undefined

  @Local private drawnCount: string = ''
  @Local private drawnCaption: string = ''
  private readonly countMotion: LibraryContentMotion = new LibraryContentMotion()

  private publishCount(): void {
    this.drawnCount = this.countValue
    this.drawnCaption = this.countCaption
  }

  aboutToAppear(): void { this.publishCount() }
  aboutToDisappear(): void { this.countMotion.cancel() }

  @Monitor('countValue', 'countCaption')
  private updateCount(): void {
    this.countMotion.update(this.getUIContext(), 200, (): boolean => this.drawnCount !== '',
      (): void => { this.publishCount() })
  }

  @Computed
  private get barWidth(): number {
    const controlWidth = this.actions.length === 1 ? SINGLE_ACTION_WIDTH :
      this.actions.length * ACTION_WIDTH + ThemeConstants.SPACE_SM * 2
    return controlWidth + (this.countText && !this.progressText ? COUNT_WIDTH : 0)
  }

  @Computed
  private get actionsById(): Map<string, KomaSelectionToolbarAction> {
    const actions = new Map<string, KomaSelectionToolbarAction>()
    this.actions.forEach((action: KomaSelectionToolbarAction): void => { actions.set(action.id, action) })
    return actions
  }

  private bottomMargin(): number {
    return this.bottomInset + ThemeConstants.SPACE_SM
  }

  @Computed
  private get material(): uiMaterial.Material | undefined {
    if (deviceInfo.apiAvailable('26.0.0')) {
      return komaGlass({ style: uiMaterial.ImmersiveStyle.THIN, interactive: true, lightEffect: { color: Color.White } })
    }
    return undefined
  }

  private floatingStyle(): FloatingTabBarStyle {
    const width = this.barWidth
    return {
      barWidth: { smallBarWidth: width, mediumBarWidth: width, largeBarWidth: width },
      barBottomMargin: this.bottomMargin(),
      // The toolbar needs the native backplate without a tab-content fade.
      maskColor: Color.Transparent,
      systemMaterial: this.material,
    }
  }

  private toolbarTouchRegion(): Rectangle {
    const height = ThemeConstants.TITLE_BAR_HEIGHT
    return {
      x: `calc(50% - ${this.barWidth / 2}vp)`,
      y: `calc(100% - ${this.bottomMargin() + height}vp)`,
      width: this.barWidth,
      height,
    }
  }

  private actionColor(id: string): ResourceColor {
    const action = this.actionsById.get(id)
    if (!action?.enabled) return this.disabledContentColor
    return action.primary ? ThemeConstants.BRAND_PRIMARY : this.contentColor
  }

  @Builder
  private Action(id: string) {
    if (this.actionsById.has(id)) {
      Button({ type: ButtonType.Capsule, stateEffect: false }) {
        Column({ space: LABEL_GAP }) {
          SymbolGlyph(this.actionsById.get(id)!.icon).fontSize(ThemeConstants.FONT_SIZE_H2)
            .fontColor([this.actionColor(id)])
          Text(this.actionsById.get(id)!.label)
            .fontSize(this.countText ? ThemeConstants.FONT_SIZE_TINY : ThemeConstants.FONT_SIZE_TAG)
            .fontColor(this.actionColor(id))
            .textAlign(TextAlign.Center)
            .maxLines(this.countText ? 2 : 1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }.justifyContent(FlexAlign.Center)
      }
      .id(this.actionsById.get(id)!.id)
      .width(this.actions.length === 1 ? SINGLE_ACTION_WIDTH - ThemeConstants.SPACE_SM * 2 : ACTION_WIDTH)
      .height(ThemeConstants.TITLE_BAR_HEIGHT)
      .padding({ left: ThemeConstants.SPACE_XS, right: ThemeConstants.SPACE_XS })
      .buttonStyle(ButtonStyleMode.NORMAL)
      .backgroundColor(Color.Transparent)
      .accessibilityText(this.actionsById.get(id)!.accessibilityText)
      .enabled(this.actionsById.get(id)!.enabled)
      .onClick((): void => { this.actionsById.get(id)!.onClick() })
    }
  }

  @Builder
  private Controls() {
    Row() {
      if (this.progressText.length > 0) {
        Row({ space: ThemeConstants.SPACE_XS }) {
          LoadingProgress().width(ThemeConstants.FONT_SIZE_TITLE).height(ThemeConstants.FONT_SIZE_TITLE)
          Text(this.progressText)
            .fontSize(ThemeConstants.FONT_SIZE_BODY)
            .fontColor(this.contentColor)
        }
        .height(ThemeConstants.BUTTON_HEIGHT)
        .padding({ left: ThemeConstants.SPACE_SM, right: ThemeConstants.SPACE_SM })
      } else {
        if (this.countValue && this.countCaption) {
          Column({ space: LABEL_GAP }) {
            // Keep the adjacent glyph's line box. Long values still fit as
            // a single native text run instead of shrinking each digit.
            Stack() {
              if (this.countFits()) {
                KomaRollingNumber({ digits: this.drawnCount, color: this.contentColor,
                  digitSize: ThemeConstants.FONT_SIZE_H2, weight: FontWeight.Medium, inheritTiming: true })
              } else {
                ForEach([this.drawnCount], (count: string): void => {
                  Text(count).width('100%').textAlign(TextAlign.Center).maxLines(1)
                    .height(`${ThemeConstants.FONT_SIZE_H2}fp`).lineHeight(`${ThemeConstants.FONT_SIZE_H2}fp`)
                    .textVerticalAlign(TextVerticalAlign.CENTER)
                    .minFontSize(ThemeConstants.FONT_SIZE_BODY).maxFontSize(ThemeConstants.FONT_SIZE_H2)
                    .fontSize(ThemeConstants.FONT_SIZE_H2).fontWeight(FontWeight.Medium).fontColor(this.contentColor)
                    .transition(TransitionEffect.OPACITY)
                }, (count: string): string => count)
              }
            }.height(`${ThemeConstants.FONT_SIZE_H2}fp`).width('100%').clip(true).accessibilityLevel('no-hide-descendants')
            Stack() {
              ForEach([this.drawnCaption], (caption: string): void => {
                Text(caption)
                  .width('100%').textAlign(TextAlign.Center).maxLines(2)
                  .fontSize(ThemeConstants.FONT_SIZE_TINY).fontColor(ThemeConstants.TEXT_SECONDARY)
                  .textOverflow({ overflow: TextOverflow.Ellipsis }).transition(TransitionEffect.OPACITY)
              }, (caption: string): string => caption)
            }.accessibilityLevel('no-hide-descendants')
          }
          .width(COUNT_WIDTH).height(ThemeConstants.TITLE_BAR_HEIGHT)
          .justifyContent(FlexAlign.Center)
          .padding({ left: ThemeConstants.SPACE_XS, right: ThemeConstants.SPACE_XS })
          .accessibilityGroup(true)
          .accessibilityLevel('yes')
          .accessibilityText(this.countText)
        } else if (this.countText) {
          Text(this.countText).width(COUNT_WIDTH).maxLines(2).textAlign(TextAlign.Center)
            .padding({ left: ThemeConstants.SPACE_XS, right: ThemeConstants.SPACE_XS })
            .fontSize(ThemeConstants.FONT_SIZE_TAG).fontColor(ThemeConstants.TEXT_SECONDARY)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        // Read live action state by the same identity as the retained node.
        // Adding or removing a preceding action must not change its callback.
        ForEach(this.actions, (action: KomaSelectionToolbarAction) => { this.Action(action.id) },
          (action: KomaSelectionToolbarAction): string => action.id)
      }
    }
    .width(this.barWidth)
    .height(ThemeConstants.TITLE_BAR_HEIGHT)
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  private Toolbar(immersive: boolean) {
    Stack({ alignContent: Alignment.Bottom }) {
      if (immersive) {
        if (deviceInfo.apiAvailable('26.0.0')) {
          // The full-size native host paints the shadow and handles material
          // feedback. Only the pill underneath stops touches reaching the list.
          Row() {}
            .width(this.barWidth)
            .height(ThemeConstants.TITLE_BAR_HEIGHT)
            .margin({ bottom: this.bottomMargin() })
            .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY)
            .onTouch((event: TouchEvent): void => { event.stopPropagation() })
          Tabs({ barPosition: BarPosition.End }) {
            TabContent() {}.tabBar(this.Controls())
          }
          .width('100%')
          .height('100%')
          .scrollable(false)
          .barHeight(ThemeConstants.TITLE_BAR_HEIGHT)
          .barOverlap(true)
          .barFloatingStyle(this.floatingStyle())
          .responseRegion(this.toolbarTouchRegion())
          .hitTestBehavior(HitTestMode.Transparent)
        }
      } else {
        Row() {
          Row() { this.Controls() }
          .borderRadius(ThemeConstants.RADIUS_ROUND)
          .backgroundBlurStyle(komaBlurDisabled() ? BlurStyle.NONE : BlurStyle.COMPONENT_THICK)
          .backgroundColor(this.fallbackSurfaceColor ?? (komaBlurDisabled() ? ThemeConstants.FLOATING_FILL : undefined))
          .shadow(ShadowStyle.OUTER_DEFAULT_MD)
        }
        .width(this.barWidth)
        .margin({ bottom: this.bottomMargin() })
        // Include the pill's empty padding in its input surface.
        .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY)
        .onTouch((event: TouchEvent): void => { event.stopPropagation() })
      }
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.Transparent)
    .transition(this.sheetFeedback ? controlTransition() : TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: ThemeConstants.SPACE_SM }))
      .animation({ duration: TOOLBAR_TRANSITION_MS, curve: Curve.EaseOut }))
  }

  private countFits(): boolean {
    const ui = this.getUIContext()
    const width = ui.getMeasureUtils().measureText({ textContent: this.drawnCount,
      fontSize: `${ThemeConstants.FONT_SIZE_H2}fp`, fontWeight: FontWeight.Medium })
    return ui.px2vp(width) <= COUNT_WIDTH - 2 * ThemeConstants.SPACE_XS
  }

  private canUseImmersiveMaterial(): boolean {
    if (deviceInfo.apiAvailable('26.0.0')) return uiMaterial.isImmersiveMaterialSupported()
    return false
  }

  build() {
    this.Toolbar(!komaBlurDisabled() && this.canUseImmersiveMaterial())
  }
}
