import { AppStorageV2 } from '@kit.ArkUI'
import { ContentSidePadding, CutoutRect, WindowCutoutLayout, contentSidePadding } from '../utils/ContentCutout'

interface TopCutout {
  left: number
  right: number
  bottom: number
}

interface LayoutWindowSizeVp {
  width: number
  height: number
}

@ObservedV2
export class LayoutSafeAreaState {
  @Trace topAvoidHeight: number = 0
  @Trace systemTopAvoidHeight: number = 0
  @Trace bottomAvoidHeight: number = 0
  @Trace keyboardHeight: number = 0
  @Trace windowSizeVp: LayoutWindowSizeVp = { width: 0, height: 0 }
  // Window coordinates in vp. Publish the edges together on rotation, fold and resize.
  @Trace topCutout: TopCutout = { left: 0, right: 0, bottom: 0 }
  @Trace cutoutLayout: WindowCutoutLayout | undefined = undefined

  get windowWidthVp(): number {
    return this.windowSizeVp.width
  }

  sidePadding(base: number, viewport?: CutoutRect, consumesSystemBars: boolean = true,
    bottomBarClearance: number = 0): ContentSidePadding {
    return this.cutoutLayout === undefined ? { left: base, right: base } :
      contentSidePadding(this.cutoutLayout, base, viewport, consumesSystemBars, bottomBarClearance)
  }

  /** Existing grid helpers subtract their usual symmetric inset separately. */
  gridWidth(width: number, base: number, bottomBarClearance: number = 0): number {
    const sides = this.sidePadding(base, undefined, true, bottomBarClearance)
    return Math.max(0, width - (sides.left - base) - (sides.right - base))
  }
}

const LAYOUT_SAFE_AREA_V2_KEY: string = 'v2:layoutSafeArea'

export function connectLayoutSafeArea(): LayoutSafeAreaState {
  return AppStorageV2.connect(LayoutSafeAreaState, LAYOUT_SAFE_AREA_V2_KEY, () => new LayoutSafeAreaState())!
}

export class LayoutSafeAreaBridge {
  static publishCutoutLayout(value: WindowCutoutLayout | undefined): void {
    const state = connectLayoutSafeArea()
    if (JSON.stringify(state.cutoutLayout) !== JSON.stringify(value)) state.cutoutLayout = value
  }

  static publishWindowSize(widthVp: number, heightVp: number): void {
    if (!Number.isFinite(widthVp) || !Number.isFinite(heightVp) || widthVp <= 0 || heightVp <= 0) return
    const state = connectLayoutSafeArea()
    const current = state.windowSizeVp
    // Publish one snapshot so rotation never combines an old height with a new width.
    if (current.width !== widthVp || current.height !== heightVp) state.windowSizeVp = { width: widthVp, height: heightVp }
  }

  static publishInsets(topAvoidHeight: number, bottomAvoidHeight: number, systemTopAvoidHeight: number = topAvoidHeight): void {
    const state = connectLayoutSafeArea()
    if (state.topAvoidHeight !== topAvoidHeight) {
      state.topAvoidHeight = topAvoidHeight
    }
    if (state.systemTopAvoidHeight !== systemTopAvoidHeight) {
      state.systemTopAvoidHeight = systemTopAvoidHeight
    }
    if (state.bottomAvoidHeight !== bottomAvoidHeight) {
      state.bottomAvoidHeight = bottomAvoidHeight
    }
  }

  static publishKeyboardHeight(keyboardHeight: number): void {
    const state = connectLayoutSafeArea()
    if (state.keyboardHeight !== keyboardHeight) {
      state.keyboardHeight = keyboardHeight
    }
  }

  static publishTopCutout(left: number, right: number, bottom: number): void {
    const state = connectLayoutSafeArea()
    const current = state.topCutout
    if (current.left !== left || current.right !== right || current.bottom !== bottom) {
      state.topCutout = { left, right, bottom }
    }
  }
}
