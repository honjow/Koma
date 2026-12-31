import { komaToastOptions } from '../theme/KomaPopupOptions'
import { vibrator } from '@kit.SensorServiceKit'
import { AppStrings } from '../i18n/AppStrings'
import { ThemeConstants } from '../theme/ThemeConstants'

const PULL_START_DRAG_VP: number = 4
const PULL_ARM_VP: number = 10
const PULL_RESISTANCE_FACTOR: number = 0.8
const DEFAULT_PULL_REFRESH_THRESHOLD: number = 80
const REFRESH_HOLD_OFFSET: number = 56
const PULL_INDICATOR_SIZE: number = 28
const PULL_LOADING_SIZE_SMALL: number = 24
const HAPTIC_HD_INTENSITY: number = 80
const HAPTIC_FALLBACK_DURATION: number = 30
const DIRECTION_LOCK_VP: number = 6
const VERTICAL_DIRECTION_RATIO: number = 1.5
const PROGRAMMATIC_PULL_ANIM_DURATION: number = 300
const PULL_ANIM_DURATION: number = 400
const PULL_ANIM_STATE_RESET_MS: number = 420
const PULL_ANIM_DONE_DELAY_MS: number = 200

@ObservedV2
export class PullRefreshController {
  @Trace nativeSpringEnabled: boolean = true
  @Trace refreshOwnsEdge: boolean = false
  private topRefreshAction: () => void = () => {}

  setTopRefreshAction(action: () => void): void {
    this.topRefreshAction = action
  }

  triggerTopRefresh(): void {
    this.topRefreshAction()
  }
}

// This is Koma's local equivalent of NextE's pull container. The pull gesture
// owns the same Scroller as its List so the indicator, content offset and
// edge-state all share one coordinate system.
@ComponentV2
export struct PullRefresh {
  @BuilderParam content: () => void
  @Param scroller: Scroller = new Scroller()
  @Param controller: PullRefreshController = new PullRefreshController()
  @Event onRefresh: () => Promise<void> = async () => {}
  @Event onBottomRefresh: () => Promise<void> = async () => {}
  @Param canStartBottomRefresh: () => boolean = () => false
  @Event onScrollEnableChange: (enabled: boolean) => void = (_enabled: boolean) => {}
  // 短内容可能先由刷新容器接管，原生 List/Grid 不再收到拖动开始。
  // 仅在手动接管的瞬间通知，程序刷新同样会禁滚，不能据此判断用户拖动。
  @Event onPullStart?: () => void
  @Event onTopPullOffsetChange?: (offset: number) => void
  @Param indicatorTop: number = 0
  @Param threshold: number = DEFAULT_PULL_REFRESH_THRESHOLD
  @Param bottomIndicatorBottom: number = ThemeConstants.SPACE_XL

  @Local private pullOffset: number = 0
  @Local private bottomPullOffset: number = 0
  @Local private refreshState: number = 0
  @Local private bottomRefreshState: number = 0
  @Local private containerHeight: number = 0
  // The mount state is independent of the load lifecycle. It lets the spinner
  // fade with the collapsing pull gap instead of vanishing on the rebound.
  @Local private topIndicatorMounted: boolean = false
  @Local private bottomIndicatorMounted: boolean = false
  // Retraction ends the visual hold; the original refresh still owns the
  // request until it finishes, even after the indicator has unmounted.
  private topRefreshInFlight: boolean = false
  private returnTouchId: number = -1
  private returnTouchStartX: number = 0
  private returnTouchStartY: number = 0
  private hapticFired: boolean = false
  private touchStartX: number = 0
  private touchStartY: number = 0
  private touchStartPullOffset: number = 0
  private touchStartBottomPullOffset: number = 0
  private topEdgeDragStartY: number = 0
  private bottomEdgeDragStartY: number = 0
  private isTracking: boolean = false
  private isBottomTracking: boolean = false
  private isHorizontalGesture: boolean = false
  private mounted: boolean = false
  private activeTouchIds: Set<number> = new Set<number>()

  aboutToAppear(): void {
    this.mounted = true
    this.controller.setTopRefreshAction(() => {
      this.triggerProgrammaticTopRefresh()
    })
  }

  aboutToDisappear(): void {
    this.mounted = false
    this.activeTouchIds.clear()
    this.returnTouchId = -1
    this.controller.refreshOwnsEdge = false
    this.controller.nativeSpringEnabled = true
    if (this.pullOffset > 0) this.onTopPullOffsetChange?.(0)
  }

  private updateNativeSpring(): void {
    // Refresh owns the edge while a finger is down or its offset is settling.
    // Released list momentum needs the native spring on both edges (#147).
    if (this.mounted) {
      const ownsEdge = this.topIndicatorMounted || this.bottomIndicatorMounted
      this.controller.refreshOwnsEdge = ownsEdge
      this.controller.nativeSpringEnabled = this.activeTouchIds.size === 0 && !ownsEdge
    }
  }

  private trackNativeSpringTouch(event: TouchEvent): void {
    if (event.type === TouchType.Down) {
      event.touches.forEach((touch: TouchObject): void => { this.activeTouchIds.add(touch.id) })
    } else if (event.type === TouchType.Up && event.changedTouches.length > 0) {
      event.changedTouches.forEach((touch: TouchObject): void => { this.activeTouchIds.delete(touch.id) })
    } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      this.activeTouchIds.clear()
    } else {
      return
    }
    this.updateNativeSpring()
  }

  private setTopPullOffset(offset: number): void {
    if (this.pullOffset === offset) return
    this.pullOffset = offset
    // Publish inside the same animation as the content so a stationary
    // backdrop follows the pull, refresh hold and rebound together.
    if (this.mounted) this.onTopPullOffsetChange?.(offset)
  }

  private trackTopRefreshReturn(event: TouchEvent): void {
    if (this.refreshState < 2 || this.pullOffset <= 0 ||
      event.type === TouchType.Up || event.type === TouchType.Cancel || event.touches.length !== 1) {
      this.returnTouchId = -1
      return
    }

    const touch = event.touches[0]
    if (event.type === TouchType.Down) {
      this.returnTouchId = touch.id
      this.returnTouchStartX = touch.windowX
      this.returnTouchStartY = touch.windowY
      return
    }
    if (event.type !== TouchType.Move || this.returnTouchId !== touch.id) {
      return
    }

    const distanceX = Math.abs(touch.windowX - this.returnTouchStartX)
    const deltaY = touch.windowY - this.returnTouchStartY
    if (distanceX > DIRECTION_LOCK_VP && distanceX > Math.abs(deltaY)) {
      this.returnTouchId = -1
    } else if (deltaY < -PULL_ARM_VP && -deltaY > distanceX * VERTICAL_DIRECTION_RATIO) {
      this.returnTouchId = -1
      // Restore the viewport and its clip edge together while native scrolling
      // continues to receive this gesture.
      this.bounceBack(0)
    }
  }

  private isListAtTop(): boolean {
    try {
      return this.scroller.currentOffset().yOffset <= 0
    } catch (_error) {
      return false
    }
  }

  private isListAtBottom(): boolean {
    try {
      return this.scroller.isAtEnd()
    } catch (_error) {
      return false
    }
  }

  private bounceBack(target: number = 0): void {
    this.onScrollEnableChange(true)
    this.getUIContext().animateTo(
      { duration: PULL_ANIM_DURATION, curve: Curve.EaseOut },
      () => {
        this.setTopPullOffset(target)
      },
    )
    if (target === 0) {
      setTimeout(() => {
        if (this.mounted && this.pullOffset <= 0) {
          this.refreshState = 0
          this.hapticFired = false
          this.topIndicatorMounted = false
          this.updateNativeSpring()
        }
      }, PULL_ANIM_STATE_RESET_MS)
    }
  }

  private bounceBottomBack(target: number = 0): void {
    this.onScrollEnableChange(true)
    this.getUIContext().animateTo(
      { duration: PULL_ANIM_DURATION, curve: Curve.EaseOut },
      () => {
        this.bottomPullOffset = target
      },
    )
    if (target === 0) {
      setTimeout(() => {
        if (this.bottomPullOffset <= 0) {
          this.bottomRefreshState = 0
          this.hapticFired = false
          this.bottomIndicatorMounted = false
          this.updateNativeSpring()
        }
      }, PULL_ANIM_STATE_RESET_MS)
    }
  }

  private onPullEnd(): void {
    if (this.pullOffset >= this.threshold && this.refreshState !== 2) {
      this.onScrollEnableChange(true)
      this.getUIContext().animateTo(
        { duration: PULL_ANIM_DURATION, curve: Curve.EaseOut },
        () => {
          this.setTopPullOffset(REFRESH_HOLD_OFFSET)
        },
      )
      this.refreshState = 2
      void this.doRefresh()
    } else if (this.pullOffset > 0) {
      this.bounceBack(0)
    }
  }

  private triggerProgrammaticTopRefresh(): void {
    if (this.topRefreshInFlight || this.refreshState >= 2 || this.topIndicatorMounted ||
      this.pullOffset > 0 || this.bottomPullOffset > 0) {
      return
    }
    try {
      if (!this.isListAtTop()) {
        this.scroller.scrollTo({ xOffset: 0, yOffset: 0 })
      }
    } catch (_error) {}
    this.onScrollEnableChange(false)
    this.topIndicatorMounted = true
    this.updateNativeSpring()
    this.getUIContext().animateTo(
      { duration: PROGRAMMATIC_PULL_ANIM_DURATION, curve: Curve.EaseOut },
      () => {
        this.setTopPullOffset(this.threshold)
      },
    )
    setTimeout(() => {
      this.refreshState = 1
      this.triggerHaptic()
      this.onPullEnd()
    }, PROGRAMMATIC_PULL_ANIM_DURATION)
  }

  private onBottomPullEnd(): void {
    if (this.bottomPullOffset >= this.threshold && this.bottomRefreshState !== 2) {
      this.onScrollEnableChange(true)
      this.getUIContext().animateTo(
        { duration: PULL_ANIM_DURATION, curve: Curve.EaseOut },
        () => {
          this.bottomPullOffset = REFRESH_HOLD_OFFSET
        },
      )
      this.bottomRefreshState = 2
      void this.doBottomRefresh()
    } else if (this.bottomPullOffset > 0) {
      this.bounceBottomBack(0)
    }
  }

  private async doRefresh(): Promise<void> {
    this.topRefreshInFlight = true
    try {
      await this.onRefresh()
    } catch (_error) {
      this.notifyRefreshFailed()
    } finally {
      this.topRefreshInFlight = false
      if (this.mounted && this.pullOffset > 0) {
        this.refreshState = 3
        setTimeout(() => {
          if (this.mounted && this.refreshState === 3 && this.pullOffset > 0) {
            this.bounceBack(0)
          }
        }, PULL_ANIM_DONE_DELAY_MS)
      }
    }
  }

  private async doBottomRefresh(): Promise<void> {
    try {
      await this.onBottomRefresh()
    } catch (_error) {
      this.notifyRefreshFailed()
    } finally {
      this.bottomRefreshState = 3
      setTimeout(() => this.bounceBottomBack(0), PULL_ANIM_DONE_DELAY_MS)
    }
  }

  private notifyRefreshFailed(): void {
    try {
      this.getUIContext().getPromptAction().showToast(komaToastOptions({ message: AppStrings.get('common_load_failed') }))
    } catch (_error) {}
  }

  private triggerHaptic(): void {
    if (this.hapticFired) {
      return
    }
    this.hapticFired = true
    try {
      if (vibrator.isHdHapticSupported()) {
        vibrator.startVibration(
          {
            type: 'preset',
            effectId: 'haptic.effect.soft',
            count: 1,
            intensity: HAPTIC_HD_INTENSITY,
          },
          { usage: 'physicalFeedback' },
        )
      } else {
        vibrator.startVibration(
          { type: 'time', duration: HAPTIC_FALLBACK_DURATION },
          { usage: 'physicalFeedback' },
        )
      }
    } catch (_error) {}
  }

  private resetTouchState(): void {
    this.isTracking = false
    this.isBottomTracking = false
    this.isHorizontalGesture = false
    this.topEdgeDragStartY = 0
    this.bottomEdgeDragStartY = 0
  }

  private areaLength(value: Length | undefined): number {
    if (typeof value === 'number') {
      return value
    }
    if (typeof value === 'string') {
      const parsed = Number.parseFloat(value)
      return Number.isNaN(parsed) ? 0 : parsed
    }
    return 0
  }

  private indicatorOpacity(gap: number, indicatorSize: number): number {
    const range = REFRESH_HOLD_OFFSET - indicatorSize
    if (range <= 0) {
      return gap >= indicatorSize ? 1 : 0
    }
    return Math.min(Math.max((gap - indicatorSize) / range, 0), 1)
  }

  private bottomIndicatorY(): number {
    return Math.max(
      0,
      this.containerHeight -
        this.bottomIndicatorBottom -
        this.bottomPullOffset / 2 -
        REFRESH_HOLD_OFFSET / 2 +
        ThemeConstants.SPACE_SM,
    )
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      Column() {
        this.content()
      }
      .offset({ y: this.pullOffset - this.bottomPullOffset })
      .onTouch((event: TouchEvent) => {
        this.trackNativeSpringTouch(event)
        if (this.topRefreshInFlight || this.refreshState >= 2 || this.bottomRefreshState >= 2) {
          return
        }

        if (event.type === TouchType.Down) {
          const touch = event.touches[0]
          if (touch === undefined) {
            return
          }
          this.touchStartX = touch.x
          this.touchStartY = touch.y
          this.touchStartPullOffset = this.pullOffset
          this.touchStartBottomPullOffset = this.bottomPullOffset
          this.resetTouchState()
          return
        }

        if (event.type === TouchType.Move) {
          const touch = event.touches[0]
          if (touch === undefined) {
            return
          }
          const deltaX = touch.x - this.touchStartX
          const deltaY = touch.y - this.touchStartY
          if (this.isHorizontalGesture) {
            return
          }
          if (!this.isTracking && !this.isBottomTracking) {
            if (Math.abs(deltaX) > DIRECTION_LOCK_VP && Math.abs(deltaX) > Math.abs(deltaY)) {
              this.isHorizontalGesture = true
              return
            }
            const verticalDominant = Math.abs(deltaY) > Math.abs(deltaX) * VERTICAL_DIRECTION_RATIO
            if (verticalDominant && deltaY > PULL_ARM_VP && this.isListAtTop()) {
              this.isTracking = true
              this.topEdgeDragStartY = touch.y - PULL_START_DRAG_VP
              this.touchStartPullOffset = 0
              this.onPullStart?.()
              this.onScrollEnableChange(false)
            } else if (
              verticalDominant &&
              deltaY < -PULL_ARM_VP &&
              this.isListAtBottom() &&
              this.canStartBottomRefresh()
            ) {
              this.isBottomTracking = true
              this.bottomEdgeDragStartY = touch.y + PULL_START_DRAG_VP
              this.touchStartBottomPullOffset = 0
              this.onPullStart?.()
              this.onScrollEnableChange(false)
            } else {
              return
            }
          }
          if (this.isTracking) {
            const topPullDelta = touch.y - this.topEdgeDragStartY
            this.setTopPullOffset(Math.max(0, this.touchStartPullOffset + topPullDelta * PULL_RESISTANCE_FACTOR))
            if (this.pullOffset > 0 && !this.topIndicatorMounted) {
              this.topIndicatorMounted = true
              this.updateNativeSpring()
            }
            if (this.pullOffset >= this.threshold) {
              this.refreshState = 1
              this.triggerHaptic()
            } else {
              this.refreshState = 0
            }
          } else if (this.isBottomTracking) {
            const bottomPullDelta = this.bottomEdgeDragStartY - touch.y
            this.bottomPullOffset = Math.max(
              0,
              this.touchStartBottomPullOffset + bottomPullDelta * PULL_RESISTANCE_FACTOR,
            )
            if (this.bottomPullOffset > 0 && !this.bottomIndicatorMounted) {
              this.bottomIndicatorMounted = true
              this.updateNativeSpring()
            }
            if (this.bottomPullOffset >= this.threshold) {
              this.bottomRefreshState = 1
              this.triggerHaptic()
            } else {
              this.bottomRefreshState = 0
            }
          }
        }

        if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
          if (this.isTracking && this.pullOffset > 0) {
            this.onPullEnd()
          } else if (this.isBottomTracking && this.bottomPullOffset > 0) {
            this.onBottomPullEnd()
          } else {
            this.topIndicatorMounted = false
            this.bottomIndicatorMounted = false
            this.updateNativeSpring()
          }
          this.onScrollEnableChange(true)
          this.resetTouchState()
        }
      })

      if (this.topIndicatorMounted) {
        Column() {
          Row() {
            LoadingProgress()
              .width(PULL_INDICATOR_SIZE)
              .height(PULL_INDICATOR_SIZE)
          }
          .width('100%')
          .height(REFRESH_HOLD_OFFSET)
          .justifyContent(FlexAlign.Center)
          .opacity(this.indicatorOpacity(this.pullOffset, PULL_INDICATOR_SIZE))
        }
        .position({ y: this.indicatorTop + this.pullOffset / 2 })
        .hitTestBehavior(HitTestMode.None)
      }

      if (this.bottomIndicatorMounted) {
        Row({ space: ThemeConstants.SPACE_SM }) {
          LoadingProgress()
            .width(PULL_LOADING_SIZE_SMALL)
            .height(PULL_LOADING_SIZE_SMALL)
            .color(ThemeConstants.TEXT_SECONDARY)
        }
        .width('100%')
        .height(REFRESH_HOLD_OFFSET)
        .justifyContent(FlexAlign.Center)
        .opacity(this.indicatorOpacity(this.bottomPullOffset, PULL_LOADING_SIZE_SMALL))
        .position({ y: this.bottomIndicatorY() })
        .hitTestBehavior(HitTestMode.None)
      }
    }
    .width('100%')
    .height('100%')
    .clip(false)
    .onTouch((event: TouchEvent) => this.trackTopRefreshReturn(event))
    .onAreaChange((_oldValue: Area, newValue: Area) => {
      this.containerHeight = this.areaLength(newValue.height)
    })
  }
}
