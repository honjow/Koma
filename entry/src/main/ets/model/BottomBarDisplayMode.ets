export enum BottomBarDisplayMode {
  ALWAYS_SHOW = 'alwaysShow',
  HIDE_ON_SCROLL = 'hideOnScroll',
  ADAPTIVE = 'adaptive',
}

export const DEFAULT_BOTTOM_BAR_DISPLAY_MODE = BottomBarDisplayMode.ADAPTIVE

export const BOTTOM_BAR_DISPLAY_OPTIONS: BottomBarDisplayMode[] = [
  BottomBarDisplayMode.ALWAYS_SHOW, BottomBarDisplayMode.HIDE_ON_SCROLL, BottomBarDisplayMode.ADAPTIVE,
]

export const BOTTOM_BAR_DISPLAY_LABELS: Record<BottomBarDisplayMode, string> = {
  [BottomBarDisplayMode.ALWAYS_SHOW]: 'settings_bottom_bar_always_show',
  [BottomBarDisplayMode.HIDE_ON_SCROLL]: 'settings_bottom_bar_hide_on_scroll',
  [BottomBarDisplayMode.ADAPTIVE]: 'settings_bottom_bar_adaptive',
}

const LARGE_WINDOW_SHORT_EDGE_VP = 600
const SMALL_WINDOW_LONG_EDGE_VP = 480
const COMPACT_WINDOW_LONG_EDGE_VP = 690
const COMPACT_WINDOW_ASPECT_RATIO = 1.55

export function isBottomBarDisplayMode(value: Object): boolean {
  return value === BottomBarDisplayMode.ALWAYS_SHOW || value === BottomBarDisplayMode.HIDE_ON_SCROLL ||
    value === BottomBarDisplayMode.ADAPTIVE
}

export function resolveBottomBarDisplayMode(value: Object, legacyAutoHide: Object): BottomBarDisplayMode {
  if (isBottomBarDisplayMode(value)) return value as BottomBarDisplayMode
  // An absent legacy key uses the new default. An explicitly saved switch
  // keeps its original scroll behaviour, including after backup restore.
  if (legacyAutoHide === true) return BottomBarDisplayMode.HIDE_ON_SCROLL
  if (legacyAutoHide === false) return BottomBarDisplayMode.ALWAYS_SHOW
  return DEFAULT_BOTTOM_BAR_DISPLAY_MODE
}

export function shouldHideBottomBarOnScroll(mode: BottomBarDisplayMode, widthVp: number, heightVp: number): boolean {
  if (mode === BottomBarDisplayMode.HIDE_ON_SCROLL) return true
  if (mode !== BottomBarDisplayMode.ADAPTIVE || !Number.isFinite(widthVp) || !Number.isFinite(heightVp) ||
    widthVp <= 0 || heightVp <= 0) return false
  // Compare both edges of the app window in vp. In particular, the Pura X Max
  // outer screen is shorter and squarer than the Pura X inner screen, while
  // its own inner screen has ample room even after rotating.
  const shortEdge = Math.min(widthVp, heightVp)
  const longEdge = Math.max(widthVp, heightVp)
  return shortEdge < LARGE_WINDOW_SHORT_EDGE_VP && (longEdge < SMALL_WINDOW_LONG_EDGE_VP ||
    (longEdge < COMPACT_WINDOW_LONG_EDGE_VP && longEdge / shortEdge < COMPACT_WINDOW_ASPECT_RATIO))
}
