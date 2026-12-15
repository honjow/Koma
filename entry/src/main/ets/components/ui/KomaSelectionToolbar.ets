import { komaGlass, komaBlurDisabled } from '../../theme/KomaMaterial'
import { uiMaterial } from '@kit.ArkUI'
import { deviceInfo } from '@kit.BasicServicesKit'
import { ThemeConstants } from '../../theme/ThemeConstants'

const TOOLBAR_TRANSITION_MS = 180
const ACTION_WIDTH = 58
const SINGLE_ACTION_WIDTH = 112
const LABEL_GAP = 2

export const SELECTION_TOOLBAR_CLEARANCE = ThemeConstants.TITLE_BAR_HEIGHT + ThemeConstants.SPACE_SM

export interface KomaSelectionToolbarAction {
  id: string
  icon: Resource
  label: string
  accessibilityText: string
  enabled: boolean
  onClick: () => void
}

@ComponentV2
export struct KomaSelectionToolbar {
  @Param actions: KomaSelectionToolbarAction[] = []
  @Param progressText: string = ''
  @Param bottomInset: number = 0
  @Param contentColor: ResourceColor = ThemeConstants.TEXT_PRIMARY
  @Param disabledContentColor: ResourceColor = ThemeConstants.TEXT_TERTIARY
  @Param fallbackSurfaceColor?: ResourceColor = undefined

  @Computed
  private get barWidth(): number {
    return this.actions.length === 1 ? SINGLE_ACTION_WIDTH :
      this.actions.length * ACTION_WIDTH + ThemeConstants.SPACE_SM * 2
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

  @Builder
  private Action(index: number) {
    Button({ type: ButtonType.Capsule, stateEffect: false }) {
      Column({ space: LABEL_GAP }) {
        SymbolGlyph(this.actions[index].icon).fontSize(ThemeConstants.FONT_SIZE_H2)
          .fontColor([this.actions[index].enabled ? this.contentColor : this.disabledContentColor])
        Text(this.actions[index].label)
          .fontSize(ThemeConstants.FONT_SIZE_TAG)
          .fontColor(this.actions[index].enabled ? this.contentColor : this.disabledContentColor)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }.justifyContent(FlexAlign.Center)
    }
    .id(this.actions[index].id)
    .width(this.actions.length === 1 ? SINGLE_ACTION_WIDTH - ThemeConstants.SPACE_SM * 2 : ACTION_WIDTH)
    .height(ThemeConstants.TITLE_BAR_HEIGHT)
    .padding({ left: ThemeConstants.SPACE_XS, right: ThemeConstants.SPACE_XS })
    .buttonStyle(ButtonStyleMode.NORMAL)
    .backgroundColor(Color.Transparent)
    .accessibilityText(this.actions[index].accessibilityText)
    .enabled(this.actions[index].enabled)
    .onClick((): void => { this.actions[index].onClick() })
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
        // Keep the native buttons mounted. Read their live parameters by
        // index so a selected-count change does not leave a captured snapshot.
        ForEach(this.actions, (_action: KomaSelectionToolbarAction, index: number) => { this.Action(index) },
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
    .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: ThemeConstants.SPACE_SM }))
      .animation({ duration: TOOLBAR_TRANSITION_MS, curve: Curve.EaseOut }))
  }

  private canUseImmersiveMaterial(): boolean {
    if (deviceInfo.apiAvailable('26.0.0')) return uiMaterial.isImmersiveMaterialSupported()
    return false
  }

  build() {
    this.Toolbar(!komaBlurDisabled() && this.canUseImmersiveMaterial())
  }
}
