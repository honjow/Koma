import { AppStorageV2 } from '@kit.ArkUI'
import { AnimationSpeed, MaterialLevel, ResumeMiniBarMode, DETAIL_READ_OPACITY_DEFAULT, MangaDetailEntryMode, MangaDetailTransitionMode,
  MangaDetailReadStyle, DEFAULT_DETAIL_READ_POSITION, MangaDetailReadPosition } from '../model/AppearancePreferenceValues'
import { BottomBarDisplayMode, DEFAULT_BOTTOM_BAR_DISPLAY_MODE } from '../model/BottomBarDisplayMode'

export { MangaDetailEntryMode, MangaDetailTransitionMode } from '../model/AppearancePreferenceValues'

export const MAX_APPEARANCE_COLOR_FAVORITES: number = 36
export const DEFAULT_APPEARANCE_COLOR_FAVORITES: string[] = [
  '#F44336', '#E91E63', '#9C27B0', '#673AB7', '#3F51B5', '#2196F3', '#03A9F4', '#00BCD4', '#009688',
  '#4CAF50', '#8BC34A', '#CDDC39', '#FFEB3B', '#FFC107', '#FF9800', '#FF5722', '#795548', '#607D8B', '#9E9E9E',
]

export function normalizeAppearanceDetailEntryMode(mode: string): MangaDetailEntryMode {
  if (mode === MangaDetailEntryMode.STANDARD) return MangaDetailEntryMode.STANDARD
  if (mode === MangaDetailEntryMode.SMOOTH) return MangaDetailEntryMode.SMOOTH
  return MangaDetailEntryMode.AUTO
}

const KIRIN_STANDARD_DETAIL_ENTRY_MIN: number = 9020

export function automaticDetailEntryUsesSkeleton(chipType: string, lowerPerformanceClass: boolean): boolean {
  // Huawei reports the chip name on supported devices. Apply the user's
  // Kirin cutoff only to recognizable models, and use the OS class otherwise.
  const kirin = /^(?:(?:hisilicon\s*)?(?:kirin|麒麟)[\s_-]*)?([789]\d{3})(?:[a-z][a-z0-9]*)?$/i.exec(chipType.trim())
  return kirin ? Number(kirin[1]) < KIRIN_STANDARD_DETAIL_ENTRY_MIN : lowerPerformanceClass
}

// CURRENT_STATUS #359: the user chose cover expansion as the default.
// Explicit saved choices still win; do not migrate them to the new default.
export const DEFAULT_DETAIL_TRANSITION_MODE: string = MangaDetailTransitionMode.COVER_EXPAND

export function normalizeAppearanceDetailTransitionMode(mode: string): string {
  return mode === MangaDetailTransitionMode.SYSTEM || mode === MangaDetailTransitionMode.SEAMLESS ||
    mode === MangaDetailTransitionMode.COVER_EXPAND ? mode : DEFAULT_DETAIL_TRANSITION_MODE
}

@ObservedV2
export class AppearanceState {
  @Trace detailTransitionMode: string = DEFAULT_DETAIL_TRANSITION_MODE
  @Trace animationSpeed: AnimationSpeed = AnimationSpeed.BALANCED
  // A hand-picked Adaptive must survive a device preset of Off and a settings reload.
  @Trace materialLevelOverride: MaterialLevel | undefined = undefined
  @Trace materialLevelPreset: MaterialLevel = MaterialLevel.ADAPTIVE
  get materialLevel(): MaterialLevel {
    return this.materialLevelOverride ?? this.materialLevelPreset
  }
  @Trace detailEntryMode: MangaDetailEntryMode = MangaDetailEntryMode.AUTO
  @Trace detailReadStyle: MangaDetailReadStyle = MangaDetailReadStyle.TINTED
  @Trace detailReadOpacity: number = DETAIL_READ_OPACITY_DEFAULT
  @Trace detailReadPosition: MangaDetailReadPosition = DEFAULT_DETAIL_READ_POSITION
  // The theme shared by the app is published by the preferences store after a successful save.
  @Trace accentColor: string = 'emerald'
  @Trace accentColorFavorites: string[] = DEFAULT_APPEARANCE_COLOR_FAVORITES.slice()
  @Trace bottomBarDisplayMode: BottomBarDisplayMode = DEFAULT_BOTTOM_BAR_DISPLAY_MODE
  @Trace resumeMiniBarMode: ResumeMiniBarMode = ResumeMiniBarMode.EXPAND
  @Trace doubleBackToExit: boolean = true
  @Trace colorMode: number = -1
}

export function connectAppearanceState(): AppearanceState {
  return AppStorageV2.connect(AppearanceState, 'koma:appearance', () => new AppearanceState())!
}

export function isCustomAppearanceAccentColor(value: string): boolean {
  return /^#[0-9a-fA-F]{6}$/.test(value)
}

// Existing presets keep their stored IDs. Emerald resolves to the host's light/dark resource.
export function appearanceAccentValue(value: string, emerald: ResourceStr): ResourceStr {
  if (value === 'ocean') return '#3268B8'
  if (value === 'rose') return '#B8466A'
  if (value === 'amber') return '#A66A1F'
  if (value === 'mono') return '#6C706C'
  if (isCustomAppearanceAccentColor(value)) return value
  return emerald
}
