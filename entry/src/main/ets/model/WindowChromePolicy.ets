export const COMPACT_CHROME_HEIGHT_VP: number = 500
const LARGE_WINDOW_SHORT_EDGE_VP: number = 600
const COMPACT_WINDOW_LONG_EDGE_VP: number = 690
const COMPACT_WINDOW_ASPECT_RATIO: number = 1.55

export interface DynamicHideTitleBarFlags {
  hideTitleArea: boolean
  hideBottomBuilder: boolean
  hideStatusBar: boolean
}

/**
 * Shared window-size check for compact chrome hiding.
 *
 * Short windows (including rotated phones and outer cover screens) auto-hide
 * both adaptive bottom bars and stacked top chrome. Tall narrow phones and
 * spacious inner/tablet windows keep chrome visible.
 */
export function isCompactChromeWindow(widthVp: number, heightVp: number): boolean {
  if (!Number.isFinite(widthVp) || !Number.isFinite(heightVp) || widthVp <= 0 || heightVp <= 0) return false
  if (heightVp < COMPACT_CHROME_HEIGHT_VP) return true
  // Keep square-ish compact outer screens (e.g. Pura X Max portrait 459x672).
  const shortEdge = Math.min(widthVp, heightVp)
  const longEdge = Math.max(widthVp, heightVp)
  return shortEdge < LARGE_WINDOW_SHORT_EDGE_VP && longEdge < COMPACT_WINDOW_LONG_EDGE_VP &&
    longEdge / shortEdge < COMPACT_WINDOW_ASPECT_RATIO
}

/**
 * Resolves HDS dynamicHideTitleBar flags independently from bottom-bar user preference.
 * When `blocked` is true (e.g. selection mode or focused search input), compact hiding
 * yields so active controls never disappear underneath the user.
 */
export function resolveDynamicHideTitleBarFlags(widthVp: number, heightVp: number,
  baseHideTitleArea: boolean = false, baseHideBottomBuilder: boolean = false,
  blocked: boolean = false): DynamicHideTitleBarFlags {
  const compact = !blocked && isCompactChromeWindow(widthVp, heightVp)
  return {
    hideTitleArea: baseHideTitleArea || compact,
    hideBottomBuilder: baseHideBottomBuilder || compact,
    hideStatusBar: false,
  }
}
