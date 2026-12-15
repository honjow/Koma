export const APPEARANCE_PREFERENCES_STORE_NAME: string = 'koma_appearance_preferences_v1'
export const ANIMATION_SPEED_KEY: string = 'appearance.animationSpeed'
// A rendering budget belongs to this device. Keep it out of portable appearance settings.
export const MATERIAL_LEVEL_KEY: string = 'appearance.materialLevel'
export const DETAIL_TRANSITION_MODE_KEY: string = 'appearance.detailTransitionMode'
export const DETAIL_ENTRY_MODE_KEY: string = 'appearance.detailEntryMode'
export const DETAIL_READ_STYLE_KEY: string = 'appearance.detailReadStyle'
export const DETAIL_READ_OPACITY_KEY: string = 'appearance.detailReadOpacity'
export const DETAIL_READ_OPACITY_DEFAULT: number = 60
export const DETAIL_READ_OPACITY_MIN: number = 30
export const DETAIL_READ_OPACITY_MAX: number = 100
export const DETAIL_READ_OPACITY_STEP: number = 10
export const DETAIL_READ_POSITION_KEY: string = 'appearance.detailReadPosition'
export const ACCENT_COLOR_KEY: string = 'appearance.accentColor'
export const ACCENT_FAVORITES_KEY: string = 'appearance.accentColorFavorites'
export const AUTO_HIDE_BOTTOM_BAR_KEY: string = 'appearance.autoHideBottomBar'
export const BOTTOM_BAR_DISPLAY_MODE_KEY: string = 'appearance.bottomBarDisplayMode'
export const SHOW_RESUME_MINI_BAR_KEY: string = 'appearance.showResumeMiniBar'
export const DOUBLE_BACK_TO_EXIT_KEY: string = 'navigation.backGuardEnabled'

export enum MaterialLevel {
  ADAPTIVE = 'adaptive',
  LIGHT = 'light',
  OFF = 'off',
}

export const MATERIAL_LEVEL_LABELS: Record<MaterialLevel, string> = {
  [MaterialLevel.ADAPTIVE]: 'appearance_material_adaptive',
  [MaterialLevel.LIGHT]: 'appearance_material_light',
  [MaterialLevel.OFF]: 'appearance_material_off',
}

export function normalizeMaterialLevel(value: Object): MaterialLevel {
  if (value === MaterialLevel.LIGHT) return MaterialLevel.LIGHT
  if (value === MaterialLevel.OFF) return MaterialLevel.OFF
  return MaterialLevel.ADAPTIVE
}

export enum AnimationSpeed {
  ELEGANT = 'elegant',
  BALANCED = 'balanced',
  FAST = 'fast',
}

export const ANIMATION_SPEED_LABELS: Record<AnimationSpeed, string> = {
  [AnimationSpeed.ELEGANT]: 'appearance_animation_elegant',
  [AnimationSpeed.BALANCED]: 'appearance_animation_balanced',
  [AnimationSpeed.FAST]: 'appearance_animation_fast',
}

export function isAnimationSpeed(value: Object): boolean {
  return value === AnimationSpeed.ELEGANT || value === AnimationSpeed.BALANCED || value === AnimationSpeed.FAST
}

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

export enum MangaDetailReadStyle {
  TINTED = 'tinted',
  THEMED = 'themed',
}

export const DETAIL_READ_STYLE_LABELS: Record<MangaDetailReadStyle, string> = {
  [MangaDetailReadStyle.TINTED]: 'appearance_read_style_tinted',
  [MangaDetailReadStyle.THEMED]: 'appearance_read_style_themed',
}

export function isDetailReadOpacity(value: Object): boolean {
  return typeof value === 'number' && value >= DETAIL_READ_OPACITY_MIN && value <= DETAIL_READ_OPACITY_MAX &&
    (value - DETAIL_READ_OPACITY_MIN) % DETAIL_READ_OPACITY_STEP === 0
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
