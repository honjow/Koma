import { batteryInfo, commonEventManager } from '@kit.BasicServicesKit'
import { display } from '@kit.ArkUI'
import { i18n } from '@kit.LocalizationKit'
import { ReaderStatusText, READER_STATUS_INK, READER_STATUS_OUTLINE } from '@reader-kit/ui'
import { connectLayoutSafeArea, LayoutSafeAreaState } from '../state/LayoutSafeAreaState'
import { bottomRightCornerClearance, screenCornerRadii } from '../utils/ScreenCorners'

// Match the page number and the corner labels at the Koma reader entry.
export const KOMA_READER_STATUS_FONT_SIZE = 12
const CORNER_INSET_VP: number = 8
const INDICATOR_HEIGHT_VP: number = 16
const INDICATOR_GAP_VP: number = 6
const BATTERY_LABEL_GAP_VP: number = 3
const MINUTE_MS: number = 60_000
const BATTERY_ICON_WIDTH_VP = 15
const BATTERY_ICON_HEIGHT_VP = 10
const BATTERY_ICON_VIEWPORT_WIDTH = '12px'
const BATTERY_ICON_VIEWPORT_HEIGHT = '8px'
const BATTERY_OUTLINE_WIDTH = '0.6px'
// The case, the cutout through the case, the fill and the positive terminal.
const BATTERY_ICON_PATH = 'M2 1.1 H9.1 Q10.3 1.1 10.3 2.3 V5.7 Q10.3 6.9 9.1 6.9 H2 ' +
  'Q0.8 6.9 0.8 5.7 V2.3 Q0.8 1.1 2 1.1 Z ' +
  'M2 2 Q1.7 2 1.7 2.3 V5.7 Q1.7 6 2 6 H9.1 Q9.4 6 9.4 5.7 V2.3 Q9.4 2 9.1 2 Z ' +
  'M2.6 2.8 H8.5 V5.2 H2.6 Z M11.1 2.8 H11.5 V5.2 H11.1 Z'

/** Mounted only while the host's reading chrome and system status bar are hidden. */
@ComponentV2
export struct ReaderCornerIndicators {
  @Require @Param showClock: boolean
  @Require @Param showBattery: boolean
  @Local private readonly safeArea: LayoutSafeAreaState = connectLayoutSafeArea()
  @Local private timeText: string = ''
  @Local private charge: number = -1
  @Local private cornerRadius: number = 0
  private timer: number = -1
  private batteryRevision: number = 0
  private batterySubscription?: commonEventManager.CommonEventSubscriber
  private readonly displayChanged = (): void => { this.refreshCorner() }

  aboutToAppear(): void {
    this.refreshCorner()
    try { display.on('change', this.displayChanged) } catch (_) {}
    this.refreshClock()
    this.refreshBatterySubscription()
  }

  aboutToDisappear(): void {
    clearTimeout(this.timer)
    this.stopBatterySubscription()
    try { display.off('change', this.displayChanged) } catch (_) {}
  }

  @Monitor('safeArea.windowSizeVp')
  private refreshCorner(): void {
    const radii = screenCornerRadii(this.getUIContext())
    this.cornerRadius = typeof radii === 'number' ? radii : Number(radii.bottomRight)
  }

  @Monitor('showClock')
  private refreshClock(): void {
    clearTimeout(this.timer)
    if (!this.showClock) return
    const now = new Date()
    this.timeText = new Intl.DateTimeFormat(undefined, {
      hour: '2-digit', minute: '2-digit', hour12: !i18n.System.is24HourClock(),
    }).format(now)
    this.timer = setTimeout((): void => { this.refreshClock() }, MINUTE_MS - now.getTime() % MINUTE_MS)
  }

  @Monitor('showBattery')
  private refreshBatterySubscription(): void {
    this.stopBatterySubscription()
    if (this.showBattery) void this.watchBattery(this.batteryRevision)
  }

  private updateBattery(): void {
    try {
      const level = batteryInfo.batterySOC
      if (level >= 0 && level <= 100) this.charge = level
    } catch (_) {
      // A transient read failure leaves the last known value on screen.
    }
  }

  private async watchBattery(revision: number): Promise<void> {
    try {
      this.updateBattery()
      const subscriber = await commonEventManager.createSubscriber({
        events: [commonEventManager.Support.COMMON_EVENT_BATTERY_CHANGED],
      })
      await commonEventManager.subscribeToEvent(subscriber, (): void => {
        if (this.batteryRevision === revision) this.updateBattery()
      })
      if (this.batteryRevision === revision) this.batterySubscription = subscriber
      else commonEventManager.unsubscribe(subscriber)
    } catch (_) {
      // Keep a valid initial reading if the event service is unavailable.
    }
  }

  private stopBatterySubscription(): void {
    this.batteryRevision += 1
    const subscriber = this.batterySubscription
    this.batterySubscription = undefined
    if (subscriber !== undefined) {
      try { commonEventManager.unsubscribe(subscriber) } catch (_) {}
    }
  }

  private bottomInset(): number {
    return this.safeArea.bottomAvoidHeight + CORNER_INSET_VP
  }

  private rightInset(): number {
    const window = this.safeArea.cutoutLayout?.window
    const bottom = this.bottomInset()
    const cutoutInset = this.safeArea.sidePadding(CORNER_INSET_VP, window === undefined ? undefined : {
      left: window.left, width: window.width, height: INDICATOR_HEIGHT_VP,
      top: window.top + window.height - bottom - INDICATOR_HEIGHT_VP,
    }, false).right
    return Math.max(cutoutInset, CORNER_INSET_VP + bottomRightCornerClearance(this.cornerRadius, bottom))
  }

  @Builder
  private BatteryIcon() {
    Shape() {
      Path().commands(BATTERY_ICON_PATH)
    }
    // Path commands and stroke share pixel units inside the viewport, then scale to the vp layout.
    .viewPort({ x: 0, y: 0, width: BATTERY_ICON_VIEWPORT_WIDTH, height: BATTERY_ICON_VIEWPORT_HEIGHT })
    .width(BATTERY_ICON_WIDTH_VP)
    .height(BATTERY_ICON_HEIGHT_VP)
    .fill(READER_STATUS_INK)
    .stroke(READER_STATUS_OUTLINE)
    .strokeWidth(BATTERY_OUTLINE_WIDTH)
  }

  build() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Row({ space: INDICATOR_GAP_VP }) {
        if (this.showClock) {
          ReaderStatusText({ value: this.timeText, fontSize: KOMA_READER_STATUS_FONT_SIZE,
            textId: 'koma-reader-clock-text' })
        }
        if (this.showBattery && this.charge >= 0) {
          Row({ space: BATTERY_LABEL_GAP_VP }) {
            this.BatteryIcon()
            ReaderStatusText({ value: `${this.charge}%`, fontSize: KOMA_READER_STATUS_FONT_SIZE,
              textId: 'koma-reader-battery-text' })
          }
          .id('koma-reader-battery')
          .hitTestBehavior(HitTestMode.None)
        }
      }
      .id('koma-reader-corner-indicators')
      .height(INDICATOR_HEIGHT_VP)
      .margin({ right: this.rightInset(), bottom: this.bottomInset() })
      .hitTestBehavior(HitTestMode.None)
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.None)
  }
}
