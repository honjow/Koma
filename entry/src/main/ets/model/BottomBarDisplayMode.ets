import { isCompactChromeWindow } from './WindowChromePolicy'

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
  if (mode !== BottomBarDisplayMode.ADAPTIVE) return false
  return isCompactChromeWindow(widthVp, heightVp)
}
