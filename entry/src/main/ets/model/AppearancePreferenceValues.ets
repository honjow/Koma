export const APPEARANCE_PREFERENCES_STORE_NAME: string = 'koma_appearance_preferences_v1'
export const DETAIL_TRANSITION_MODE_KEY: string = 'appearance.detailTransitionMode'
export const DETAIL_ENTRY_MODE_KEY: string = 'appearance.detailEntryMode'
export const DETAIL_READ_POSITION_KEY: string = 'appearance.detailReadPosition'
export const ACCENT_COLOR_KEY: string = 'appearance.accentColor'
export const ACCENT_FAVORITES_KEY: string = 'appearance.accentColorFavorites'
export const AUTO_HIDE_BOTTOM_BAR_KEY: string = 'appearance.autoHideBottomBar'
export const BOTTOM_BAR_DISPLAY_MODE_KEY: string = 'appearance.bottomBarDisplayMode'
export const SHOW_RESUME_MINI_BAR_KEY: string = 'appearance.showResumeMiniBar'
export const DOUBLE_BACK_TO_EXIT_KEY: string = 'navigation.backGuardEnabled'

export enum MangaDetailTransitionMode {
  SYSTEM = 'system',
  SEAMLESS = 'seamless',
  COVER_EXPAND = 'coverExpand',
}

export enum MangaDetailEntryMode {
  AUTO = 'auto',
  STANDARD = 'standard',
  SMOOTH = 'smooth',
}

export enum MangaDetailReadPosition {
  SMART_GRIP = 'smartGrip',
  FOLLOW_OPERATION = 'followOperation',
  FIXED_LEFT = 'fixedLeft',
  FIXED_RIGHT = 'fixedRight',
}

export function isMangaDetailReadPosition(value: Object): boolean {
  return value === MangaDetailReadPosition.SMART_GRIP || value === MangaDetailReadPosition.FOLLOW_OPERATION ||
    value === MangaDetailReadPosition.FIXED_LEFT || value === MangaDetailReadPosition.FIXED_RIGHT
}
