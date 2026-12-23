import type { preferences } from '@kit.ArkData'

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
const SHOW_RESUME_MINI_BAR_KEY: string = 'appearance.showResumeMiniBar'
export const RESUME_MINI_BAR_MODE_KEY: string = 'appearance.resumeMiniBarMode'
export const DOUBLE_BACK_TO_EXIT_KEY: string = 'navigation.backGuardEnabled'

export enum ResumeMiniBarMode {
  EXPAND = 'expand',
  READ = 'read',
  OFF = 'off',
}

export const RESUME_MINI_BAR_LABELS: Record<ResumeMiniBarMode, string> = {
  [ResumeMiniBarMode.EXPAND]: 'settings_mini_bar_expand',
  [ResumeMiniBarMode.READ]: 'settings_mini_bar_read',
  [ResumeMiniBarMode.OFF]: 'common_off',
}

/**
 * The original visibility switch is a fallback for upgrades. The saved mode
 * takes precedence even when the switch still contains a different value.
 * @throws 读取失败交给外观加载或备份流程处理，避免将默认值写进备份。
 */
export async function readResumeMiniBarMode(store: preferences.Preferences): Promise<ResumeMiniBarMode> {
  const value = await store.get(RESUME_MINI_BAR_MODE_KEY, '')
  if (value === ResumeMiniBarMode.EXPAND || value === ResumeMiniBarMode.READ || value === ResumeMiniBarMode.OFF) {
    return value as ResumeMiniBarMode
  }
  return await store.get(SHOW_RESUME_MINI_BAR_KEY, true) === false ? ResumeMiniBarMode.OFF : ResumeMiniBarMode.EXPAND
}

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

export function savedMaterialLevel(value: Object): MaterialLevel | undefined {
  if (value === MaterialLevel.ADAPTIVE) return MaterialLevel.ADAPTIVE
  if (value === MaterialLevel.LIGHT) return MaterialLevel.LIGHT
  if (value === MaterialLevel.OFF) return MaterialLevel.OFF
  return undefined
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
  HYBRID = 'hybrid',
  SMART_GRIP = 'smartGrip',
  FOLLOW_OPERATION = 'followOperation',
  FIXED_LEFT = 'fixedLeft',
  FIXED_RIGHT = 'fixedRight',
}

export const DEFAULT_DETAIL_READ_POSITION: MangaDetailReadPosition = MangaDetailReadPosition.HYBRID

export function isMangaDetailReadPosition(value: Object): boolean {
  return value === MangaDetailReadPosition.HYBRID ||
    value === MangaDetailReadPosition.SMART_GRIP || value === MangaDetailReadPosition.FOLLOW_OPERATION ||
    value === MangaDetailReadPosition.FIXED_LEFT || value === MangaDetailReadPosition.FIXED_RIGHT
}
