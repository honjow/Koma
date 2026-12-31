import { ReaderIndicatorOption, ReaderIndicatorValues } from './ReaderIndicatorSettings'
import { signalDeviceSyncBookMode, signalDeviceSyncChange } from '../deviceSync/DeviceSyncSignals'
import { BannerFilterMode, normalizeBannerFilter, normalizeBannerOverrides } from './ImageBannerRules'
import { ReaderDisplaySettings, normalizeReaderDisplaySettings, parseReaderDisplaySettings, rebaseReaderDisplaySettings } from './ReaderDisplaySettings'
import { BackupRestoreActivity } from './BackupRestoreActivity'
import { common, ConfigurationConstant } from '@kit.AbilityKit'
import { decodePreferenceRecordMap, readerBannerRecords, readerBookRecords, readerEntryFormatRecords, readerPresetRecords, readerFavoriteRecords, readerGlobalRecords,
  readerManualCropRecords, readerModeRecords } from './MigratedPreferenceRecords'
import { KomaReaderCropEdits, KomaReaderManualCrop } from './ReaderManualCrop'
import { openUserDataDatabase } from './UserDataDatabase'
import { UserRecordValues, writeUserRecords } from './UserKeyedRecords'
import { AppStrings } from '../i18n/AppStrings'
import { ReaderSeriesFormat, ReadingDirection } from './ComicModels'
import { DEFAULT_READER_PRELOAD_PAGES, READER_SUPER_RESOLUTION_AUTO_INPUT, ReaderSuperResolutionModel,
  ReaderModeSnapshot, ReaderModeStateBridge } from '../state/ReaderModeState'
import { connectAppearanceState } from '../state/AppearanceState'
import {
  PRESET_LAYOUT_KEYS, PRESET_NAME_LIMIT, BOOK_READER_DISPLAY_FIELDS, BOOK_READER_MODE_FIELDS, BOOK_READER_PREFERENCE_FIELDS, isDeviceLocalReaderPageMode,
  READER_SHARED_KEYS, ReaderBookModeRow, readReaderBookModes, writeReaderBookModes,
} from './ReaderPreferenceColumns'

import {
  DEFAULT_WEBTOON_WIDTH, DEFAULT_WEBTOON_TURN_DISTANCE,
  normalizeWebtoonWidth, normalizeWebtoonTurnDistance,
} from './ReaderWebtoonSettings'

export { normalizeBannerOverrides } from './ImageBannerRules'

export type ReaderPageMode = 'single_page' | 'double_page' | 'auto_page' | 'continuous_scroll' |
  'horizontal_continuous_scroll' | 'vertical_page'
export type ReaderScreenOrientation = 'system' | 'portrait' | 'landscape'
export type ReaderThemeMode = 'system' | 'light' | 'dark'
/** Matches NextE's persisted reader background contract. */
export type ReaderBackgroundMode = 'black' | 'gray' | 'white' | 'auto'
export type ReaderImageFitMode = 'contain' | 'fit_width' | 'fit_height'
export type ReaderImageScalingQuality = 'low' | 'medium' | 'high'
export type ReaderPageGapMode = 'none' | 'compact' | 'normal' | 'wide'
export type ReaderContinuousPageGapMode = 'none' | 'compact' | 'normal' | 'wide'
export type ReaderTapZonePreset = 'edge' | 'wide_edges' | 'right_left' | 'l_shaped' | 'kindle' | 'menu_only'
export type ReaderTapZoneInvert = 'none' | 'horizontal' | 'vertical' | 'both'
export type ReaderVolumeKeyBehavior = 'up_previous_down_next' | 'up_next_down_previous'
export type ReaderWideImageMode = 'keep_single' | 'split_wide_pages' | 'rotate_wide_pages'
export type ReaderSpreadLayoutMode = 'joined' | 'split'
export type ReaderColumnMode = 'odd_left' | 'even_left'
// Retain the serialized field solely to read backups made before the old reader was removed.
export type ReaderImplementation = 'shared'

// Menu order is shared by global defaults and per-work settings.
export const READER_PAGE_MODE_OPTIONS: ReaderPageMode[] = ['single_page', 'double_page', 'auto_page']
export const READER_SCREEN_ORIENTATION_OPTIONS: ReaderScreenOrientation[] = ['system', 'portrait', 'landscape']
export const READER_SPREAD_LAYOUT_OPTIONS: ReaderSpreadLayoutMode[] = ['joined', 'split']
export const READER_BACKGROUND_OPTIONS: ReaderBackgroundMode[] = ['black', 'gray', 'white', 'auto']
export const READER_IMAGE_SCALING_OPTIONS: ReaderImageScalingQuality[] = ['low', 'medium', 'high']
export const READER_TAP_ZONE_PRESET_OPTIONS: ReaderTapZonePreset[] = ['right_left', 'l_shaped', 'kindle', 'edge', 'menu_only']
export const READER_TAP_ZONE_INVERT_OPTIONS: ReaderTapZoneInvert[] = ['none', 'horizontal', 'vertical', 'both']
export const READER_PAGE_GAP_OPTIONS: ReaderPageGapMode[] = ['none', 'compact', 'normal', 'wide']
export const READER_CONTINUOUS_PAGE_GAP_OPTIONS: ReaderContinuousPageGapMode[] = ['none', 'compact', 'normal', 'wide']
export const READER_WIDE_IMAGE_OPTIONS: ReaderWideImageMode[] = ['keep_single', 'split_wide_pages', 'rotate_wide_pages']

export interface ReaderPreferences extends ReaderIndicatorValues {
  bannerFilter?: BannerFilterMode
  /** Runtime-only book choice; global preferences never persist this field. */
  bannerFilterOverride?: string
  displaySettings: ReaderDisplaySettings
  pageMode: ReaderPageMode
  readingDirection: ReadingDirection
  themeMode: ReaderThemeMode
  backgroundMode: ReaderBackgroundMode
  showProgressControls: boolean
  keepScreenAwake: boolean
  fullscreen: boolean
  screenOrientation: ReaderScreenOrientation
  imageFitMode: ReaderImageFitMode
  imageScalingQuality: ReaderImageScalingQuality
  pageTurnAnimation: boolean
  doubleTapZoomEnabled: boolean
  imageLongPressMenuEnabled: boolean
  doubleTapIntervalMs: number
  autoPageSeconds: number
  preloadPages: number
  preloadWifiOnly: boolean
  spreadLayoutMode: ReaderSpreadLayoutMode
  columnMode: ReaderColumnMode
  tapZonePreset: ReaderTapZonePreset
  tapZoneInvert: ReaderTapZoneInvert
  pageGapMode: ReaderPageGapMode
  continuousPageGapMode: ReaderContinuousPageGapMode
  webtoonWidth: number
  imageScaleType: number
  zoomStart: number
  webtoonTurnDistance: number
  trimPageMarginsEnabled: boolean
  cropStrength: string
  superResolutionEnabled: boolean
  superResolutionModel: string
  superResolutionBackend: string
  superResolutionMaxHeight: number
  superResolutionInputPercent: number
  wideImageMode: ReaderWideImageMode
  volumeKeyNavigationEnabled: boolean
  eyeGazePageTurnEnabled: boolean
  smartKeyPageTurnEnabled: boolean
  volumeKeyBehavior: ReaderVolumeKeyBehavior
  readerImplementation: ReaderImplementation
}

export const SERIES_OVERRIDES_KEY: string = 'reader.seriesOverrides.v1'
/**
 * RDR-005 narrow per-series override. Deliberately a DIFFERENT key and a
 * DIFFERENT shape from the legacy `SERIES_OVERRIDES_KEY` whole-preference
 * snapshots: only the two settings a reader legitimately wants per book, so a
 * per-book choice can never silently shadow the global defaults of the other
 * twenty settings. The legacy payload stays readable for backup/migration and
 * is still not consumed at runtime.
 */
export const SERIES_MODE_OVERRIDES_KEY: string = 'reader.seriesModeOverrides.v1'

export interface ReaderSeriesModeOverride {
  pageMode: ReaderPageMode
  readingDirection: ReadingDirection
}

/** Keep the sync wire enum readable by older installs. Each device keeps its local layout. */
function readerModeForDeviceSync(mode: ReaderPageMode): ReaderPageMode {
  return isDeviceLocalReaderPageMode(mode) ? 'single_page' : mode
}

/** Explicit commands reconcile legacy WEBTOON without rewriting stored data on load.
 * Horizontal direction remains dormant while a vertical mode owns movement. */
export function readerModeSelection(current: ReaderSeriesModeOverride, pageMode: ReaderPageMode): ReaderSeriesModeOverride {
  return {
    pageMode,
    readingDirection: pageMode !== 'continuous_scroll' && current.readingDirection === ReadingDirection.WEBTOON
      ? ReadingDirection.LEFT_TO_RIGHT : current.readingDirection,
  }
}

export function readerDirectionSelection(current: ReaderSeriesModeOverride, readingDirection: ReadingDirection): ReaderSeriesModeOverride {
  return {
    pageMode: readingDirection === ReadingDirection.WEBTOON ? 'continuous_scroll' : current.pageMode,
    readingDirection,
  }
}

/** Only the approved portable reader fields are exposed to device sync. */
export interface ReaderDeviceSyncPreferences {
  mode: ReaderSeriesModeOverride
  pageTurnAnimation: boolean
  showPageNumber: boolean
  imageFitMode: ReaderImageFitMode
  books: Record<string, ReaderSeriesModeOverride>
  unsetFields?: string[]
}

// Only a local journal can retain the actual page layout and the presence
// of each column. The wire maps auto and horizontal layouts to single_page.
export interface ReaderJournalPreferences extends ReaderDeviceSyncPreferences {
  missingKeys?: string[]
}

// The first-open result is a device-local hint, separate from explicit work settings.
export type ReaderEntryFormat = ReaderSeriesFormat | 'default' | 'measured_webtoon'

export function readerPreferencesAllowFormatDetection(preferences: ReaderPreferences): boolean {
  return preferences.pageMode !== 'continuous_scroll' && preferences.pageMode !== 'horizontal_continuous_scroll' &&
    preferences.readingDirection !== ReadingDirection.WEBTOON
}

export const DEFAULT_READER_PREFERENCES: ReaderPreferences = {
  displaySettings: new ReaderDisplaySettings(),
  pageMode: 'single_page',
  readingDirection: ReadingDirection.LEFT_TO_RIGHT,
  themeMode: 'system',
  backgroundMode: 'black',
  showProgressControls: true,
  keepScreenAwake: true,
  fullscreen: true,
  screenOrientation: 'system',
  imageFitMode: 'fit_width',
  imageScalingQuality: 'medium',
  showPageNumber: true,
  showEnhancementIndicator: true,
  showReaderClock: false,
  showReaderBattery: false,
  pageTurnAnimation: true,
  doubleTapZoomEnabled: true,
  imageLongPressMenuEnabled: true,
  doubleTapIntervalMs: 300,
  autoPageSeconds: 3,
  preloadPages: DEFAULT_READER_PRELOAD_PAGES,
  preloadWifiOnly: false,
  spreadLayoutMode: 'joined',
  columnMode: 'odd_left',
  // NextE's default RIGHT_LEFT layout is the neutral three-zone contract;
  // legacy edge layouts remain available as explicit user choices.
  tapZonePreset: 'right_left',
  tapZoneInvert: 'none',
  pageGapMode: 'normal',
  continuousPageGapMode: 'none',
  webtoonWidth: DEFAULT_WEBTOON_WIDTH,
  imageScaleType: 1,
  zoomStart: 1,
  webtoonTurnDistance: DEFAULT_WEBTOON_TURN_DISTANCE,
  trimPageMarginsEnabled: false,
  cropStrength: 'standard',
  superResolutionEnabled: false,
  superResolutionModel: 'none',
  superResolutionBackend: 'auto',
  superResolutionMaxHeight: 2000,
  superResolutionInputPercent: READER_SUPER_RESOLUTION_AUTO_INPUT,
  wideImageMode: 'keep_single',
  volumeKeyNavigationEnabled: false,
  eyeGazePageTurnEnabled: false,
  smartKeyPageTurnEnabled: true,
  volumeKeyBehavior: 'up_previous_down_next',
  readerImplementation: 'shared',
}

// ArkTS does not support Object.values on this enum; keep this set in sync with ReaderSuperResolutionModel.
const READER_MODEL_IDS: Set<string> = new Set<string>([
  ReaderSuperResolutionModel.NONE,
  ReaderSuperResolutionModel.SYSTEM_CORE_VISION,
  ReaderSuperResolutionModel.QUICKSRNET_MEDIUM_2X,
  ReaderSuperResolutionModel.WAIFU2X_FAST_NOISE2,
  ReaderSuperResolutionModel.WAIFU2X_CUNET_NOISE2,
  ReaderSuperResolutionModel.REAL_CUGAN_SE,
  ReaderSuperResolutionModel.REAL_CUGAN_PRO,
  ReaderSuperResolutionModel.REAL_CUGAN_NOSE,
  ReaderSuperResolutionModel.MANGAJANAI_8,
  ReaderSuperResolutionModel.MANGAJANAI_12,
  ReaderSuperResolutionModel.ESPCN_X2,
  ReaderSuperResolutionModel.WAIFU2X_PHOTO_NOISE0_2X,
  ReaderSuperResolutionModel.WAIFU2X_ART_NOISE0_2X,
  ReaderSuperResolutionModel.WAIFU2X_CUNET_NOISE0_2X,
  ReaderSuperResolutionModel.REAL_CUGAN_SE_2X_CONSERVATIVE,
  ReaderSuperResolutionModel.REAL_ESRGAN_X2PLUS,
  ReaderSuperResolutionModel.REAL_ESRGAN_ANIMEVIDEO_V3_X2,
])

/** Accept stored IDs independently of this device’s installed models. */
export function normalizeReaderSuperResolutionModel(value: string): string {
  return READER_MODEL_IDS.has(value) ? value : ReaderSuperResolutionModel.NONE
}

export function normalizeReaderSuperResolutionInputPercent(value: number): number {
  // A stored 100% is the original-size choice, including preferences saved by older versions.
  return value === 70 || value === 80 || value === 90 || value === 100 ? value : READER_SUPER_RESOLUTION_AUTO_INPUT
}

export function normalizeReaderSuperResolutionMaxHeight(value: number): number {
  return Number.isFinite(value) ? Math.max(64, Math.min(2000, Math.round(value))) : 2000
}

/** Adopted NextE strengths; unknown/old preferences retain the standard default. */
export function normalizeReaderCropStrength(value: string): string {
  return value === 'conservative' || value === 'strong' ? value : 'standard'
}

export function getReaderCropStrengthLabel(value: string): string {
  return AppStrings.get('reader_crop_strength_' + normalizeReaderCropStrength(value))
}

export function normalizeReaderPageMode(value: string): ReaderPageMode {
  if (value === 'auto_page' || value === 'double_page' || value === 'continuous_scroll' ||
    value === 'horizontal_continuous_scroll' || value === 'vertical_page') {
    return value
  }
  return 'single_page'
}

export function normalizeReaderThemeMode(value: string): ReaderThemeMode {
  if (value === 'light' || value === 'dark') {
    return value
  }
  return 'system'
}

export function normalizeReaderBackgroundMode(value: string): ReaderBackgroundMode {
  if (value === 'gray' || value === 'white' || value === 'auto') {
    return value
  }
  // Migrate the pre-alignment Koma names without changing the visual intent.
  if (value === 'paper') {
    return 'gray'
  }
  if (value === 'light') {
    return 'white'
  }
  return 'black'
}

export function normalizeReaderImageFitMode(value: string): ReaderImageFitMode {
  if (value === 'fit_width' || value === 'fit_height') {
    return value
  }
  return 'contain'
}

export function normalizeReaderImageScalingQuality(value: string): ReaderImageScalingQuality {
  if (value === 'low' || value === 'high') {
    return value
  }
  return 'medium'
}

export function normalizeReaderSpreadLayoutMode(value: string): ReaderSpreadLayoutMode {
  return value === 'split' ? 'split' : 'joined'
}

export function normalizeReaderColumnMode(value: string): ReaderColumnMode {
  return value === 'even_left' ? 'even_left' : 'odd_left'
}

// The auto-page menu selects presets. Previously saved values still accept every integer in range.
const READER_AUTO_PAGE_MIN_SECONDS: number = 1
const READER_AUTO_PAGE_MAX_SECONDS: number = 60
export const READER_AUTO_PAGE_SECONDS_OPTIONS: number[] = [
  READER_AUTO_PAGE_MIN_SECONDS, 2, 3, 5, 8, 10, 15, 30, READER_AUTO_PAGE_MAX_SECONDS,
]
// Keep the slider within reader-kit's transport budget. Its native image window has a separate cap.
export const READER_PRELOAD_MIN_PAGES: number = 0
export const READER_PRELOAD_MAX_PAGES: number = 10

export function clampReaderAutoPageSeconds(value: number): number {
  return Math.max(READER_AUTO_PAGE_MIN_SECONDS, Math.min(READER_AUTO_PAGE_MAX_SECONDS, Math.round(value)))
}

export function normalizeReaderAutoPageSeconds(value: number): number {
  return Number.isFinite(value) ? clampReaderAutoPageSeconds(value) : DEFAULT_READER_PREFERENCES.autoPageSeconds
}

/** Native double-tap defaults to 300 ms; shorter choices reduce single-tap latency. */
export const READER_DOUBLE_TAP_INTERVALS: number[] = [150, 200, 250, 300, 400, 500]
// Mihon pager values are 1-based. Missing or invalid choices inherit the original fit.
function pageOption(value: Object | undefined, count: number, fallback: number = 1): number {
  return typeof value === 'number' && Number.isInteger(value) && value >= 1 && value <= count ? value : fallback
}

export function normalizeReaderDoubleTapIntervalMs(value: number): number {
  return READER_DOUBLE_TAP_INTERVALS.includes(value) ? value : DEFAULT_READER_PREFERENCES.doubleTapIntervalMs
}

export function clampReaderPreloadPages(value: number): number {
  return Math.max(READER_PRELOAD_MIN_PAGES, Math.min(READER_PRELOAD_MAX_PAGES, Math.round(value)))
}

export function normalizeReaderPreloadPages(value: number): number {
  return Number.isFinite(value) ? clampReaderPreloadPages(value) : DEFAULT_READER_PREFERENCES.preloadPages
}

export function normalizeReaderPageGapMode(value: string): ReaderPageGapMode {
  if (value === 'none' || value === 'compact' || value === 'wide') {
    return value
  }
  return 'normal'
}

// Keep the existing paged scale and fallback even when both menus share labels.
export function pagedPageGapVp(mode: string): number {
  if (mode === 'none') return 0
  if (mode === 'compact') return 2
  if (mode === 'wide') return 18
  return 8
}

export function normalizeReaderContinuousPageGapMode(value: string): ReaderContinuousPageGapMode {
  return value === 'compact' || value === 'normal' || value === 'wide' ? value : 'none'
}

// Keep the original seamless strip default independent of paged spacing.
export function continuousPageGapVp(mode: string): number {
  if (mode === 'compact') return 4
  if (mode === 'normal') return 10
  if (mode === 'wide') return 18
  return 0
}

export function normalizeReaderTapZonePreset(value: string): ReaderTapZonePreset {
  if (value === 'edge' || value === 'wide_edges' || value === 'right_left' || value === 'l_shaped' ||
    value === 'kindle' || value === 'menu_only') {
    return value
  }
  return 'right_left'
}

export function normalizeReaderTapZoneInvert(value: string): ReaderTapZoneInvert {
  if (value === 'horizontal' || value === 'vertical' || value === 'both') {
    return value
  }
  return 'none'
}

export function normalizeReaderVolumeKeyBehavior(value: string): ReaderVolumeKeyBehavior {
  if (value === 'up_next_down_previous') {
    return value
  }
  return 'up_previous_down_next'
}

export function normalizeReaderWideImageMode(value: string): ReaderWideImageMode {
  if (value === 'split_wide_pages' || value === 'rotate_wide_pages') {
    return value
  }
  return 'keep_single'
}

export function normalizeReaderPreferences(value: ReaderPreferences): ReaderPreferences {
  return {
    pageMode: normalizeReaderPageMode(value.pageMode),
    readingDirection: value.readingDirection === ReadingDirection.RIGHT_TO_LEFT
      ? ReadingDirection.RIGHT_TO_LEFT
      : (value.readingDirection === ReadingDirection.WEBTOON
        ? ReadingDirection.WEBTOON
        : ReadingDirection.LEFT_TO_RIGHT),
    themeMode: normalizeReaderThemeMode(value.themeMode),
    backgroundMode: normalizeReaderBackgroundMode(value.backgroundMode),
    showProgressControls: value.showProgressControls !== false,
    keepScreenAwake: value.keepScreenAwake !== false,
    fullscreen: value.fullscreen !== false,
    screenOrientation: normalizeReaderScreenOrientation(value.screenOrientation),
    imageFitMode: normalizeReaderImageFitMode(value.imageFitMode),
    imageScalingQuality: normalizeReaderImageScalingQuality(value.imageScalingQuality),
    showPageNumber: value.showPageNumber !== false,
    showEnhancementIndicator: value.showEnhancementIndicator !== false,
    showReaderClock: value.showReaderClock === true,
    showReaderBattery: value.showReaderBattery === true,
    pageTurnAnimation: value.pageTurnAnimation !== false,
    doubleTapZoomEnabled: value.doubleTapZoomEnabled !== false,
    imageLongPressMenuEnabled: value.imageLongPressMenuEnabled !== false,
    doubleTapIntervalMs: normalizeReaderDoubleTapIntervalMs(value.doubleTapIntervalMs),
    autoPageSeconds: normalizeReaderAutoPageSeconds(value.autoPageSeconds),
    preloadPages: normalizeReaderPreloadPages(value.preloadPages),
    preloadWifiOnly: value.preloadWifiOnly === true,
    displaySettings: normalizeReaderDisplaySettings(value.displaySettings),
    spreadLayoutMode: normalizeReaderSpreadLayoutMode(value.spreadLayoutMode),
    columnMode: normalizeReaderColumnMode(value.columnMode),
    tapZonePreset: normalizeReaderTapZonePreset(value.tapZonePreset),
    tapZoneInvert: normalizeReaderTapZoneInvert(value.tapZoneInvert),
    pageGapMode: normalizeReaderPageGapMode(value.pageGapMode),
    continuousPageGapMode: normalizeReaderContinuousPageGapMode(value.continuousPageGapMode),
    webtoonWidth: normalizeWebtoonWidth(value.webtoonWidth),
    imageScaleType: pageOption(value.imageScaleType, 6),
    zoomStart: pageOption(value.zoomStart, 4),
    webtoonTurnDistance: normalizeWebtoonTurnDistance(value.webtoonTurnDistance),
    bannerFilter: normalizeBannerFilter(value.bannerFilter),
    bannerFilterOverride: value.bannerFilterOverride,
    trimPageMarginsEnabled: value.trimPageMarginsEnabled === true,
    cropStrength: normalizeReaderCropStrength(value.cropStrength),
    superResolutionEnabled: value.superResolutionEnabled === true,
    superResolutionModel: normalizeReaderSuperResolutionModel(value.superResolutionModel),
    superResolutionBackend: (value.superResolutionBackend === 'cpu' || value.superResolutionBackend === 'vulkan') ? value.superResolutionBackend : 'auto',
    superResolutionMaxHeight: normalizeReaderSuperResolutionMaxHeight(value.superResolutionMaxHeight),
    superResolutionInputPercent: normalizeReaderSuperResolutionInputPercent(value.superResolutionInputPercent),
    readerImplementation: 'shared',
    wideImageMode: normalizeReaderWideImageMode(value.wideImageMode),
    volumeKeyNavigationEnabled: value.volumeKeyNavigationEnabled === true,
    eyeGazePageTurnEnabled: value.eyeGazePageTurnEnabled === true,
    smartKeyPageTurnEnabled: value.smartKeyPageTurnEnabled !== false,
    volumeKeyBehavior: normalizeReaderVolumeKeyBehavior(value.volumeKeyBehavior),
  }
}

/**
 * Convert the shared runtime state into the persisted contract.  Pairing is
 * deliberately injected from the current ReaderSessionStore rather than read
 * from global preferences, matching NextE's per-gallery column mode.
 */
export function readerPreferencesFromRuntimeState(columnMode: ReaderColumnMode, previous?: ReaderPreferences): ReaderPreferences {
  const runtime = ReaderModeStateBridge.snapshot(columnMode)
  return normalizeReaderPreferences({
    bannerFilter: previous?.bannerFilter, bannerFilterOverride: previous?.bannerFilterOverride,
    pageMode: normalizeReaderPageMode(runtime.pageMode),
    readingDirection: normalizeReaderDirection(runtime.readingDirection, ReadingDirection.LEFT_TO_RIGHT),
    themeMode: normalizeReaderThemeMode(runtime.themeMode),
    backgroundMode: normalizeReaderBackgroundMode(runtime.backgroundMode),
    showProgressControls: runtime.showProgressControls,
    keepScreenAwake: runtime.keepScreenAwake,
    fullscreen: runtime.fullscreen,
    screenOrientation: normalizeReaderScreenOrientation(runtime.screenOrientation),
    imageFitMode: normalizeReaderImageFitMode(runtime.imageFitMode),
    imageScalingQuality: normalizeReaderImageScalingQuality(runtime.imageScalingQuality),
    showPageNumber: runtime.showPageNumber,
    showEnhancementIndicator: runtime.showEnhancementIndicator,
    showReaderClock: runtime.showReaderClock,
    showReaderBattery: runtime.showReaderBattery,
    pageTurnAnimation: runtime.pageTurnAnimation,
    doubleTapZoomEnabled: runtime.doubleTapZoomEnabled,
    imageLongPressMenuEnabled: runtime.imageLongPressMenuEnabled,
    doubleTapIntervalMs: normalizeReaderDoubleTapIntervalMs(runtime.doubleTapIntervalMs),
    autoPageSeconds: normalizeReaderAutoPageSeconds(runtime.autoPageSeconds),
    preloadPages: normalizeReaderPreloadPages(runtime.preloadPages),
    preloadWifiOnly: runtime.preloadWifiOnly,
    displaySettings: normalizeReaderDisplaySettings(runtime.displaySettings),
    spreadLayoutMode: normalizeReaderSpreadLayoutMode(runtime.spreadLayoutMode),
    columnMode: normalizeReaderColumnMode(runtime.columnMode),
    tapZonePreset: normalizeReaderTapZonePreset(runtime.tapZonePreset),
    tapZoneInvert: normalizeReaderTapZoneInvert(runtime.tapZoneInvert),
    pageGapMode: normalizeReaderPageGapMode(runtime.pageGapMode),
    continuousPageGapMode: normalizeReaderContinuousPageGapMode(runtime.continuousPageGapMode),
    webtoonWidth: runtime.webtoonWidth,
    imageScaleType: runtime.imageScaleType,
    zoomStart: runtime.zoomStart,
    webtoonTurnDistance: runtime.webtoonTurnDistance,
    trimPageMarginsEnabled: runtime.trimPageMarginsEnabled,
    cropStrength: normalizeReaderCropStrength(runtime.cropStrength),
    superResolutionEnabled: runtime.superResolutionEnabled === true,
    superResolutionModel: normalizeReaderSuperResolutionModel(runtime.superResolutionModel),
    superResolutionBackend: (runtime.superResolutionBackend === 'cpu' || runtime.superResolutionBackend === 'vulkan') ? runtime.superResolutionBackend : 'auto',
    superResolutionMaxHeight: normalizeReaderSuperResolutionMaxHeight(runtime.superResolutionMaxHeight),
    superResolutionInputPercent: normalizeReaderSuperResolutionInputPercent(runtime.superResolutionInputPercent),
    readerImplementation: 'shared',
    wideImageMode: normalizeReaderWideImageMode(runtime.wideImageMode),
    volumeKeyNavigationEnabled: runtime.volumeKeyNavigationEnabled,
    eyeGazePageTurnEnabled: runtime.eyeGazePageTurnEnabled === true,
    smartKeyPageTurnEnabled: runtime.smartKeyPageTurnEnabled,
    volumeKeyBehavior: normalizeReaderVolumeKeyBehavior(runtime.volumeKeyBehavior),
  })
}

/** @throws 窗口主题应用失败时拒绝当前加载，不发布与窗口不一致的阅读模式。 */
function publishReaderModeState(preferences: ReaderPreferences): void {
  applyPublishedTheme(preferences.themeMode)
  ReaderModeStateBridge.publish(new ReaderModeSnapshot(
    preferences.pageMode,
    preferences.readingDirection,
    preferences.themeMode,
    preferences.backgroundMode,
    preferences.showProgressControls,
    preferences.keepScreenAwake,
    preferences.fullscreen,
    preferences.imageFitMode,
    preferences.imageScalingQuality,
    preferences.showPageNumber,
    preferences.pageTurnAnimation,
    preferences.autoPageSeconds,
    preferences.preloadPages,
    preferences.spreadLayoutMode,
    preferences.tapZonePreset,
    preferences.tapZoneInvert,
    preferences.pageGapMode,
    preferences.continuousPageGapMode,
    preferences.trimPageMarginsEnabled,
    preferences.wideImageMode,
    preferences.volumeKeyNavigationEnabled,
    preferences.eyeGazePageTurnEnabled,
    preferences.smartKeyPageTurnEnabled,
    preferences.volumeKeyBehavior,
    preferences.columnMode,
    preferences.cropStrength,
    preferences.superResolutionEnabled,
    preferences.superResolutionModel,
    preferences.superResolutionBackend,
    preferences.superResolutionMaxHeight,
    preferences.doubleTapZoomEnabled,
    preferences.doubleTapIntervalMs,
    preferences.preloadWifiOnly,
    preferences.displaySettings,
    preferences.screenOrientation,
    preferences.webtoonWidth,
    preferences.webtoonTurnDistance,
    preferences.superResolutionInputPercent,
    preferences.showEnhancementIndicator,
    preferences.showReaderClock,
    preferences.showReaderBattery,
    preferences.imageScaleType,
    preferences.zoomStart,
    preferences.imageLongPressMenuEnabled,
  ))
}

function normalizeReaderDirection(value: string, fallback: ReadingDirection): ReadingDirection {
  if (value === ReadingDirection.RIGHT_TO_LEFT) {
    return ReadingDirection.RIGHT_TO_LEFT
  }
  if (value === ReadingDirection.WEBTOON) {
    return ReadingDirection.WEBTOON
  }
  if (value === ReadingDirection.LEFT_TO_RIGHT) {
    return ReadingDirection.LEFT_TO_RIGHT
  }
  return fallback
}

function stringField(record: Record<string, Object>, key: string, fallback: string): string {
  const value = record[key]
  return typeof value === 'string' ? value : fallback
}

function booleanField(record: Record<string, Object>, key: string, fallback: boolean): boolean {
  const value = record[key]
  return typeof value === 'boolean' ? value : fallback
}

function preferencesFromRecord(record: Record<string, Object>, fallback: ReaderPreferences): ReaderPreferences {
  return normalizeReaderPreferences({
    pageMode: normalizeReaderPageMode(stringField(record, 'pageMode', fallback.pageMode)),
    readingDirection: normalizeReaderDirection(stringField(record, 'readingDirection', fallback.readingDirection), fallback.readingDirection),
    themeMode: normalizeReaderThemeMode(stringField(record, 'themeMode', fallback.themeMode)),
    backgroundMode: normalizeReaderBackgroundMode(stringField(record, 'backgroundMode', fallback.backgroundMode)),
    showProgressControls: booleanField(record, 'showProgressControls', fallback.showProgressControls),
    keepScreenAwake: booleanField(record, 'keepScreenAwake', fallback.keepScreenAwake),
    fullscreen: booleanField(record, 'fullscreen', fallback.fullscreen),
    screenOrientation: normalizeReaderScreenOrientation(stringField(record, 'screenOrientation', fallback.screenOrientation)),
    imageFitMode: normalizeReaderImageFitMode(stringField(record, 'imageFitMode', fallback.imageFitMode)),
    imageScalingQuality: normalizeReaderImageScalingQuality(stringField(record, 'imageScalingQuality', fallback.imageScalingQuality)),
    showPageNumber: booleanField(record, 'showPageNumber', fallback.showPageNumber),
    showEnhancementIndicator: booleanField(record, 'showEnhancementIndicator', fallback.showEnhancementIndicator),
    showReaderClock: booleanField(record, 'showReaderClock', fallback.showReaderClock),
    showReaderBattery: booleanField(record, 'showReaderBattery', fallback.showReaderBattery),
    pageTurnAnimation: booleanField(record, 'pageTurnAnimation', fallback.pageTurnAnimation),
    doubleTapZoomEnabled: booleanField(record, 'doubleTapZoomEnabled', fallback.doubleTapZoomEnabled),
    imageLongPressMenuEnabled: booleanField(record, 'imageLongPressMenuEnabled', fallback.imageLongPressMenuEnabled),
    doubleTapIntervalMs: normalizeReaderDoubleTapIntervalMs(Number(record['doubleTapIntervalMs'] ?? fallback.doubleTapIntervalMs)),
    autoPageSeconds: normalizeReaderAutoPageSeconds(Number(record['autoPageSeconds'] ?? fallback.autoPageSeconds)),
    preloadPages: normalizeReaderPreloadPages(Number(record['preloadPages'] ?? fallback.preloadPages)),
    preloadWifiOnly: booleanField(record, 'preloadWifiOnly', fallback.preloadWifiOnly),
    displaySettings: normalizeReaderDisplaySettings(record['displaySettings'] as ReaderDisplaySettings ?? fallback.displaySettings),
    spreadLayoutMode: normalizeReaderSpreadLayoutMode(stringField(record, 'spreadLayoutMode', fallback.spreadLayoutMode)),
    columnMode: normalizeReaderColumnMode(stringField(record, 'columnMode', fallback.columnMode)),
    tapZonePreset: normalizeReaderTapZonePreset(stringField(record, 'tapZonePreset', fallback.tapZonePreset)),
    tapZoneInvert: normalizeReaderTapZoneInvert(stringField(record, 'tapZoneInvert', fallback.tapZoneInvert)),
    pageGapMode: normalizeReaderPageGapMode(stringField(record, 'pageGapMode', fallback.pageGapMode)),
    continuousPageGapMode: normalizeReaderContinuousPageGapMode(stringField(record, 'continuousPageGapMode', fallback.continuousPageGapMode)),
    webtoonWidth: typeof record['webtoonWidth'] === 'number' ? record['webtoonWidth'] as number : fallback.webtoonWidth,
    imageScaleType: pageOption(record['imageScaleType'], 6, fallback.imageScaleType),
    zoomStart: pageOption(record['zoomStart'], 4, fallback.zoomStart),
    webtoonTurnDistance: typeof record['webtoonTurnDistance'] === 'number'
      ? record['webtoonTurnDistance'] as number : fallback.webtoonTurnDistance,
    bannerFilter: normalizeBannerFilter(record['bannerFilter']),
    trimPageMarginsEnabled: booleanField(record, 'trimPageMarginsEnabled', fallback.trimPageMarginsEnabled),
    cropStrength: normalizeReaderCropStrength(stringField(record, 'cropStrength', fallback.cropStrength)),
    superResolutionEnabled: booleanField(record, 'superResolutionEnabled', fallback.superResolutionEnabled) === true,
    superResolutionModel: normalizeReaderSuperResolutionModel(stringField(record, 'superResolutionModel', fallback.superResolutionModel)),
    superResolutionBackend: (stringField(record, 'superResolutionBackend', fallback.superResolutionBackend) === 'cpu' || stringField(record, 'superResolutionBackend', fallback.superResolutionBackend) === 'vulkan') ? stringField(record, 'superResolutionBackend', fallback.superResolutionBackend) : 'auto',
    superResolutionMaxHeight: normalizeReaderSuperResolutionMaxHeight(Number(record['superResolutionMaxHeight'] ?? fallback.superResolutionMaxHeight)),
    superResolutionInputPercent: normalizeReaderSuperResolutionInputPercent(Number(record['superResolutionInputPercent'] ?? fallback.superResolutionInputPercent)),
    readerImplementation: normalizeReaderImplementation(
      stringField(record, 'readerImplementation', fallback.readerImplementation)),
    wideImageMode: normalizeReaderWideImageMode(stringField(record, 'wideImageMode', fallback.wideImageMode)),
    volumeKeyNavigationEnabled: booleanField(record, 'volumeKeyNavigationEnabled', fallback.volumeKeyNavigationEnabled),
    eyeGazePageTurnEnabled: booleanField(record, 'eyeGazePageTurnEnabled', fallback.eyeGazePageTurnEnabled) === true,
    smartKeyPageTurnEnabled: booleanField(record, 'smartKeyPageTurnEnabled', fallback.smartKeyPageTurnEnabled),
    volumeKeyBehavior: normalizeReaderVolumeKeyBehavior(stringField(record, 'volumeKeyBehavior', fallback.volumeKeyBehavior)),
  })
}

/**
 * Normalize the versioned per-series preference payload before it can affect
 * the live reader. Corrupt rows and empty comic identifiers are discarded.
 */
export function normalizeReaderSeriesPreferenceOverrides(value: string): Record<string, ReaderPreferences> {
  if (value.length === 0) {
    return {}
  }
  let parsed: Object
  try {
    parsed = JSON.parse(value) as Object
  } catch (_error) {
    return {}
  }
  if (typeof parsed !== 'object' || Array.isArray(parsed)) {
    return {}
  }
  const source = parsed as Record<string, Object>
  const normalized: Record<string, ReaderPreferences> = {}
  Object.keys(source).forEach((comicId: string) => {
    const key = comicId.trim()
    const raw = source[comicId]
    if (key.length === 0 || raw === undefined || raw === null || typeof raw !== 'object' || Array.isArray(raw)) {
      return
    }
    normalized[key] = preferencesFromRecord(raw as Record<string, Object>, DEFAULT_READER_PREFERENCES)
  })
  return normalized
}

/**
 * RDR-005 normalize the narrow per-series override payload: only pageMode and
 * readingDirection are accepted, so an old or hand-edited payload can never
 * drag a whole preference snapshot back into the live reader. Corrupt rows and
 * empty comic identifiers are discarded, matching the legacy normalizer.
 */
export function normalizeReaderSeriesModeOverrides(value: string): Record<string, ReaderSeriesModeOverride> {
  if (value.length === 0) {
    return {}
  }
  let parsed: Object
  try {
    parsed = JSON.parse(value) as Object
  } catch (_error) {
    return {}
  }
  if (typeof parsed !== 'object' || parsed === null || Array.isArray(parsed)) {
    return {}
  }
  const source = parsed as Record<string, Object>
  const normalized: Record<string, ReaderSeriesModeOverride> = {}
  Object.keys(source).forEach((comicId: string) => {
    const key = comicId.trim()
    const raw = source[comicId]
    if (key.length === 0 || raw === undefined || raw === null || typeof raw !== 'object' || Array.isArray(raw)) {
      return
    }
    const record = raw as Record<string, Object>
    const pageMode = record.pageMode
    const readingDirection = record.readingDirection
    if (typeof pageMode !== 'string' || typeof readingDirection !== 'string') {
      return
    }
    normalized[key] = {
      pageMode: normalizeReaderPageMode(pageMode),
      readingDirection: normalizeReaderDirection(readingDirection, DEFAULT_READER_PREFERENCES.readingDirection),
    }
  })
  return normalized
}

/** RDR-005 apply a comic's narrow override on top of the global defaults. */
export function applyReaderSeriesModeOverride(
  preferences: ReaderPreferences,
  override: ReaderSeriesModeOverride | undefined,
): ReaderPreferences {
  if (override === undefined) {
    return preferences
  }
  return {
    readerImplementation: preferences.readerImplementation,
    pageMode: override.pageMode,
    readingDirection: override.readingDirection,
    themeMode: preferences.themeMode,
    backgroundMode: preferences.backgroundMode,
    showProgressControls: preferences.showProgressControls,
    keepScreenAwake: preferences.keepScreenAwake,
    fullscreen: preferences.fullscreen,
    screenOrientation: preferences.screenOrientation,
    imageFitMode: preferences.imageFitMode,
    imageScalingQuality: preferences.imageScalingQuality,
    showPageNumber: preferences.showPageNumber,
    showEnhancementIndicator: preferences.showEnhancementIndicator,
    showReaderClock: preferences.showReaderClock,
    showReaderBattery: preferences.showReaderBattery,
    pageTurnAnimation: preferences.pageTurnAnimation,
    doubleTapZoomEnabled: preferences.doubleTapZoomEnabled,
    imageLongPressMenuEnabled: preferences.imageLongPressMenuEnabled,
    doubleTapIntervalMs: preferences.doubleTapIntervalMs,
    autoPageSeconds: preferences.autoPageSeconds,
    preloadPages: preferences.preloadPages,
    preloadWifiOnly: preferences.preloadWifiOnly,
    displaySettings: normalizeReaderDisplaySettings(preferences.displaySettings),
    spreadLayoutMode: preferences.spreadLayoutMode,
    columnMode: preferences.columnMode,
    tapZonePreset: preferences.tapZonePreset,
    tapZoneInvert: preferences.tapZoneInvert,
    pageGapMode: preferences.pageGapMode,
    continuousPageGapMode: preferences.continuousPageGapMode,
    webtoonWidth: preferences.webtoonWidth,
    imageScaleType: preferences.imageScaleType,
    zoomStart: preferences.zoomStart,
    webtoonTurnDistance: preferences.webtoonTurnDistance,
    bannerFilter: normalizeBannerFilter(preferences.bannerFilter),
    bannerFilterOverride: preferences.bannerFilterOverride,
    trimPageMarginsEnabled: preferences.trimPageMarginsEnabled,
    cropStrength: preferences.cropStrength,
    superResolutionEnabled: preferences.superResolutionEnabled,
    superResolutionModel: preferences.superResolutionModel,
    superResolutionBackend: preferences.superResolutionBackend,
    superResolutionMaxHeight: preferences.superResolutionMaxHeight,
    superResolutionInputPercent: preferences.superResolutionInputPercent,
    wideImageMode: preferences.wideImageMode,
    volumeKeyNavigationEnabled: preferences.volumeKeyNavigationEnabled,
    eyeGazePageTurnEnabled: preferences.eyeGazePageTurnEnabled,
    smartKeyPageTurnEnabled: preferences.smartKeyPageTurnEnabled,
    volumeKeyBehavior: preferences.volumeKeyBehavior,
  }
}

export function normalizeReaderScreenOrientation(value: string): ReaderScreenOrientation {
  return value === 'portrait' || value === 'landscape' ? value : 'system'
}

export function getReaderScreenOrientationLabel(value: ReaderScreenOrientation): string {
  return AppStrings.get('reader_screen_orientation_' + value)
}

export function getReaderPageModeLabel(mode: ReaderPageMode): string {
  if (mode === 'auto_page') return AppStrings.get('reader_page_mode_auto')
  if (mode === 'double_page') {
    return AppStrings.get('reader_page_mode_double')
  }
  if (mode === 'continuous_scroll') {
    return AppStrings.get('reader_page_mode_continuous')
  }
  if (mode === 'vertical_page') {
    return AppStrings.get('reader_page_mode_vertical_page')
  }
  return AppStrings.get('reader_page_mode_single')
}

export function getReadingDirectionLabel(direction: ReadingDirection): string {
  if (direction === ReadingDirection.RIGHT_TO_LEFT) {
    return AppStrings.get('reader_direction_rtl')
  }
  if (direction === ReadingDirection.WEBTOON) {
    return AppStrings.get('reader_direction_vertical')
  }
  return AppStrings.get('reader_direction_ltr')
}

export function getReaderThemeModeLabel(mode: ReaderThemeMode): string {
  if (mode === 'light') {
    return AppStrings.get('theme_light')
  }
  if (mode === 'dark') {
    return AppStrings.get('theme_dark')
  }
  return AppStrings.get('theme_system')
}

export function getReaderBackgroundModeLabel(mode: ReaderBackgroundMode): string {
  if (mode === 'gray') {
    return AppStrings.get('reader_background_gray')
  }
  if (mode === 'white') {
    return AppStrings.get('reader_background_white')
  }
  if (mode === 'auto') {
    return AppStrings.get('reader_background_auto')
  }
  return AppStrings.get('reader_background_black')
}

export function getReaderImageFitModeLabel(mode: ReaderImageFitMode): string {
  if (mode === 'fit_width') {
    return AppStrings.get('reader_image_fit_width')
  }
  if (mode === 'fit_height') {
    return AppStrings.get('reader_image_fit_height')
  }
  return AppStrings.get('reader_image_fit_screen')
}

export function getReaderPageGapModeLabel(mode: ReaderPageGapMode): string {
  if (mode === 'none') return AppStrings.get('reader_continuous_page_gap_none')
  if (mode === 'compact') {
    return AppStrings.get('reader_page_gap_compact')
  }
  if (mode === 'wide') {
    return AppStrings.get('reader_page_gap_wide')
  }
  return AppStrings.get('common_standard')
}

export function getReaderContinuousPageGapModeLabel(mode: ReaderContinuousPageGapMode): string {
  return getReaderPageGapModeLabel(mode)
}

/** Older saved wide-edge presets use the same geometry and selection as Edge. */
export function readerTapZoneDisplayPreset(mode: ReaderTapZonePreset): ReaderTapZonePreset {
  return mode === 'wide_edges' ? 'edge' : mode
}

export function getReaderTapZonePresetLabel(mode: ReaderTapZonePreset): string {
  if (mode === 'menu_only') {
    return AppStrings.get('reader_tap_zone_menu_only')
  }
  if (mode === 'right_left') {
    return AppStrings.get('reader_tap_zone_right_left')
  }
  if (mode === 'l_shaped') {
    return AppStrings.get('reader_tap_zone_l_shaped')
  }
  if (mode === 'kindle') {
    return AppStrings.get('reader_tap_zone_kindle')
  }
  return AppStrings.get('reader_tap_zone_edge')
}

export function getReaderTapZoneInvertLabel(mode: ReaderTapZoneInvert): string {
  if (mode === 'horizontal') {
    return AppStrings.get('reader_tap_zone_invert_horizontal')
  }
  if (mode === 'vertical') {
    return AppStrings.get('reader_tap_zone_invert_vertical')
  }
  if (mode === 'both') {
    return AppStrings.get('reader_tap_zone_invert_both')
  }
  return AppStrings.get('reader_tap_zone_invert_none')
}

export function getReaderVolumeKeyBehaviorLabel(behavior: ReaderVolumeKeyBehavior): string {
  if (behavior === 'up_next_down_previous') {
    return AppStrings.get('reader_volume_keys_up_next')
  }
  return AppStrings.get('reader_volume_keys_down_next')
}

export function getReaderWideImageModeLabel(mode: ReaderWideImageMode): string {
  if (mode === 'split_wide_pages') {
    return AppStrings.get('reader_wide_mode_split')
  }
  if (mode === 'rotate_wide_pages') {
    return AppStrings.get('reader_wide_mode_rotate')
  }
  return AppStrings.get('reader_wide_mode_keep_single')
}

export function getReaderKeepScreenAwakeLabel(enabled: boolean): string {
  return enabled ? AppStrings.get('common_on') : AppStrings.get('common_off')
}

export function getReaderProgressControlsLabel(enabled: boolean): string {
  return enabled ? AppStrings.get('common_on') : AppStrings.get('common_off')
}

export function getReaderTrimPageMarginsLabel(enabled: boolean): string {
  return enabled ? AppStrings.get('common_on') : AppStrings.get('common_off')
}

export function getReaderVolumeKeyNavigationLabel(enabled: boolean): string {
  return enabled ? AppStrings.get('common_on') : AppStrings.get('common_off')
}

// ApplicationContext.setColorMode requires a successfully loaded window.
let themeContext: common.UIAbilityContext | undefined = undefined
let appliedThemeMode: ReaderThemeMode | undefined = undefined

export function bindReaderThemeWindow(context: common.UIAbilityContext): void {
  themeContext = context
  appliedThemeMode = undefined
}

export function unbindReaderThemeWindow(): void {
  themeContext = undefined
  appliedThemeMode = undefined
}

/** @throws 系统拒绝切换主题时向加载或写入事务传播，保留上次成功应用的模式。 */
function applyPublishedTheme(mode: ReaderThemeMode): void {
  if (themeContext === undefined || appliedThemeMode === mode) return
  const colorMode = mode === 'dark' ? ConfigurationConstant.ColorMode.COLOR_MODE_DARK
    : mode === 'light' ? ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT
    : ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET
  themeContext.getApplicationContext().setColorMode(colorMode)
  // Explicit app mode changes do not invoke UIAbility.onConfigurationUpdate.
  connectAppearanceState().colorMode = colorMode
  appliedThemeMode = mode
}

/** Apply only the fields changed by one UI action to the latest committed preferences. */
export function rebaseReaderPreferenceChanges(base: ReaderPreferences, previous: ReaderPreferences,
  next: ReaderPreferences): ReaderPreferences {
  const rebased = normalizeReaderPreferences(base)
  rebased.displaySettings = rebaseReaderDisplaySettings(base.displaySettings, previous.displaySettings, next.displaySettings)
  if (previous.pageMode !== next.pageMode) rebased.pageMode = next.pageMode
  if (previous.readingDirection !== next.readingDirection) rebased.readingDirection = next.readingDirection
  if (previous.themeMode !== next.themeMode) rebased.themeMode = next.themeMode
  if (previous.backgroundMode !== next.backgroundMode) rebased.backgroundMode = next.backgroundMode
  if (previous.showProgressControls !== next.showProgressControls) rebased.showProgressControls = next.showProgressControls
  if (previous.keepScreenAwake !== next.keepScreenAwake) rebased.keepScreenAwake = next.keepScreenAwake
  if (previous.fullscreen !== next.fullscreen) rebased.fullscreen = next.fullscreen
  if (previous.screenOrientation !== next.screenOrientation) rebased.screenOrientation = next.screenOrientation
  if (previous.imageFitMode !== next.imageFitMode) rebased.imageFitMode = next.imageFitMode
  if (previous.imageScalingQuality !== next.imageScalingQuality) rebased.imageScalingQuality = next.imageScalingQuality
  if (previous.showPageNumber !== next.showPageNumber) rebased.showPageNumber = next.showPageNumber
  if (previous.showEnhancementIndicator !== next.showEnhancementIndicator) rebased.showEnhancementIndicator = next.showEnhancementIndicator
  if (previous.showReaderClock !== next.showReaderClock) rebased.showReaderClock = next.showReaderClock
  if (previous.showReaderBattery !== next.showReaderBattery) rebased.showReaderBattery = next.showReaderBattery
  if (previous.pageTurnAnimation !== next.pageTurnAnimation) rebased.pageTurnAnimation = next.pageTurnAnimation
  if (previous.doubleTapZoomEnabled !== next.doubleTapZoomEnabled) rebased.doubleTapZoomEnabled = next.doubleTapZoomEnabled
  if (previous.imageLongPressMenuEnabled !== next.imageLongPressMenuEnabled) rebased.imageLongPressMenuEnabled = next.imageLongPressMenuEnabled
  if (previous.doubleTapIntervalMs !== next.doubleTapIntervalMs) rebased.doubleTapIntervalMs = next.doubleTapIntervalMs
  if (previous.autoPageSeconds !== next.autoPageSeconds) rebased.autoPageSeconds = next.autoPageSeconds
  if (previous.preloadPages !== next.preloadPages) rebased.preloadPages = next.preloadPages
  if (previous.preloadWifiOnly !== next.preloadWifiOnly) rebased.preloadWifiOnly = next.preloadWifiOnly
  if (previous.spreadLayoutMode !== next.spreadLayoutMode) rebased.spreadLayoutMode = next.spreadLayoutMode
  if (previous.columnMode !== next.columnMode) rebased.columnMode = next.columnMode
  if (previous.tapZonePreset !== next.tapZonePreset) rebased.tapZonePreset = next.tapZonePreset
  if (previous.tapZoneInvert !== next.tapZoneInvert) rebased.tapZoneInvert = next.tapZoneInvert
  if (previous.pageGapMode !== next.pageGapMode) rebased.pageGapMode = next.pageGapMode
  if (previous.continuousPageGapMode !== next.continuousPageGapMode) rebased.continuousPageGapMode = next.continuousPageGapMode
  if (previous.webtoonWidth !== next.webtoonWidth) rebased.webtoonWidth = next.webtoonWidth
  if (previous.imageScaleType !== next.imageScaleType) rebased.imageScaleType = next.imageScaleType
  if (previous.zoomStart !== next.zoomStart) rebased.zoomStart = next.zoomStart
  if (previous.webtoonTurnDistance !== next.webtoonTurnDistance) rebased.webtoonTurnDistance = next.webtoonTurnDistance
  if (previous.bannerFilter !== next.bannerFilter) rebased.bannerFilter = next.bannerFilter
  if (previous.bannerFilterOverride !== next.bannerFilterOverride) rebased.bannerFilterOverride = next.bannerFilterOverride
  if (previous.trimPageMarginsEnabled !== next.trimPageMarginsEnabled) rebased.trimPageMarginsEnabled = next.trimPageMarginsEnabled
  if (previous.cropStrength !== next.cropStrength) rebased.cropStrength = next.cropStrength
  if (previous.superResolutionEnabled !== next.superResolutionEnabled) rebased.superResolutionEnabled = next.superResolutionEnabled
  if (previous.superResolutionModel !== next.superResolutionModel) rebased.superResolutionModel = next.superResolutionModel
  if (previous.superResolutionBackend !== next.superResolutionBackend) rebased.superResolutionBackend = next.superResolutionBackend
  if (previous.superResolutionMaxHeight !== next.superResolutionMaxHeight) rebased.superResolutionMaxHeight = next.superResolutionMaxHeight
  if (previous.superResolutionInputPercent !== next.superResolutionInputPercent) rebased.superResolutionInputPercent = next.superResolutionInputPercent
  if (previous.wideImageMode !== next.wideImageMode) rebased.wideImageMode = next.wideImageMode
  if (previous.volumeKeyNavigationEnabled !== next.volumeKeyNavigationEnabled) rebased.volumeKeyNavigationEnabled = next.volumeKeyNavigationEnabled
  if (previous.eyeGazePageTurnEnabled !== next.eyeGazePageTurnEnabled) rebased.eyeGazePageTurnEnabled = next.eyeGazePageTurnEnabled
  if (previous.smartKeyPageTurnEnabled !== next.smartKeyPageTurnEnabled) rebased.smartKeyPageTurnEnabled = next.smartKeyPageTurnEnabled
  if (previous.volumeKeyBehavior !== next.volumeKeyBehavior) rebased.volumeKeyBehavior = next.volumeKeyBehavior
  if (previous.readerImplementation !== next.readerImplementation) rebased.readerImplementation = next.readerImplementation
  return normalizeReaderPreferences(rebased)
}

// One ordering owner per persisted app resource, shared by every Store instance.
const readerPreferenceOperations: Map<string, Promise<void>> = new Map()

export class ReaderLayoutPreset {
  id: string
  name: string
  sortOrder: number
  createdAt: number
  updatedAt: number
  layout: Record<string, Object> = {}

  constructor(id: string, name: string, order: number, created: number, updated: number, source: Record<string, Object>) {
    this.id = id
    this.name = name
    this.sortOrder = order
    this.createdAt = created
    this.updatedAt = updated
    for (const key of PRESET_LAYOUT_KEYS) this.layout[key] = source[key]
  }

  // Templates have no back-reference. Always copy into the current book, retaining its other controls.
  applyTo(current: ReaderPreferences): ReaderPreferences {
    const next = normalizeReaderPreferences(current)
    const values = next as Object as Record<string, Object>
    for (const key of PRESET_LAYOUT_KEYS) values[key] = this.layout[key]
    return next
  }

  encode(): string {
    const values: Record<string, Object> = {}
    values['name'] = this.name
    values['sortOrder'] = this.sortOrder
    values['createdAt'] = this.createdAt
    values['updatedAt'] = this.updatedAt
    for (const key of PRESET_LAYOUT_KEYS) values[key] = this.layout[key]
    return JSON.stringify(values)
  }
}

function sortedPresets(rows: UserRecordValues | undefined): ReaderLayoutPreset[] {
  const items: ReaderLayoutPreset[] = []
  rows?.forEach((raw: string, id: string): void => {
    const row = JSON.parse(raw) as Record<string, Object>
    items.push(new ReaderLayoutPreset(id, row['name'] as string, row['sortOrder'] as number,
      row['createdAt'] as number, row['updatedAt'] as number, row))
  })
  return items.sort((a, b) => a.sortOrder - b.sortOrder)
}

function presetName(input: string): string {
  const name = input.trim()
  if (!name || name.length > PRESET_NAME_LIMIT || /[\r\n\0]/.test(name)) throw new Error('invalid_preset_name')
  return name
}

export class ReaderPreferencesStore {
  private context: common.UIAbilityContext

  constructor(context: common.UIAbilityContext) {
    this.context = context
  }

  private ordered<T>(operation: () => Promise<T>): Promise<T> {
    const key = this.context.filesDir
    const preceding = readerPreferenceOperations.get(key) ?? Promise.resolve()
    const result = preceding.then(operation).catch((error: Error): T => {
      console.warn('[ReaderPreferences] ordered operation failed')
      throw error
    })
    readerPreferenceOperations.set(key, result.then(() => {}, () => {}))
    return result
  }

  private mutate(operation: () => Promise<ReaderPreferences>): Promise<ReaderPreferences> {
    // Count queued writers too: restore must not enter ahead of an admitted edit.
    return BackupRestoreActivity.runWrite(() => this.ordered(operation)).then((value: ReaderPreferences): ReaderPreferences => {
      signalDeviceSyncChange('reader-settings')
      return value
    })
  }

  private mutatePreferences(change: (next: ReaderPreferences) => void): Promise<ReaderPreferences> {
    return this.mutate(async (): Promise<ReaderPreferences> => {
      const next = await this.readPreferences()
      change(next)
      return this.persistPreferences(next)
    })
  }

  async load(): Promise<ReaderPreferences> {
    return this.ordered(async (): Promise<ReaderPreferences> => {
      const current = await this.readPreferences()
      publishReaderModeState(current)
      return current
    })
  }

  captureDeviceSyncPreferences(): Promise<ReaderDeviceSyncPreferences> {
    return this.captureSyncPreferences(true)
  }

  captureLocalSyncPreferences(): Promise<ReaderJournalPreferences> {
    return this.captureSyncPreferences(false)
  }

  private captureSyncPreferences(portable: boolean): Promise<ReaderJournalPreferences> {
    return this.ordered(async (): Promise<ReaderJournalPreferences> => {
      // All shared fields and their presence come from one ordered read. A
      // background round doesn't need the local gesture, rendering or SR settings.
      const values = await this.readGlobalValues()
      const defaults = DEFAULT_READER_PREFERENCES
      const pageMode = normalizeReaderPageMode((values['reader.pageMode'] ?? defaults.pageMode) as string)
      const readingDirection = normalizeReaderDirection(
        (values['reader.readingDirection'] ?? defaults.readingDirection) as string, defaults.readingDirection)
      const unsetFields: string[] = []
      if (values['reader.pageMode'] === undefined && values['reader.readingDirection'] === undefined) unsetFields.push('mode')
      if (values['reader.pageTurnAnimation'] === undefined) unsetFields.push('animation')
      if (values['reader.showPageNumber'] === undefined) unsetFields.push('page-number')
      if (values['reader.imageFitMode'] === undefined) unsetFields.push('image-fit')
      const books = await this.readSeriesModeOverrides()
      if (portable) {
        for (const id of Object.keys(books)) books[id].pageMode = readerModeForDeviceSync(books[id].pageMode)
      }
      const result: ReaderJournalPreferences = {
        mode: { pageMode: portable ? readerModeForDeviceSync(pageMode) : pageMode, readingDirection },
        pageTurnAnimation: (values['reader.pageTurnAnimation'] ?? defaults.pageTurnAnimation) !== false,
        showPageNumber: (values['reader.showPageNumber'] ?? defaults.showPageNumber) !== false,
        imageFitMode: normalizeReaderImageFitMode((values['reader.imageFitMode'] ?? defaults.imageFitMode) as string),
        books,
        unsetFields,
      }
      if (!portable) result.missingKeys = READER_SHARED_KEYS.filter((key: string): boolean => values[key] === undefined)
      return result
    })
  }

  applyDeviceSyncPreferences(state: ReaderJournalPreferences): Promise<ReaderPreferences> {
    // Called only inside the device sync commit fence. In contrast with the
    // local UI command an explicit book override is kept even if it equals
    // the current global preference on this device.
    return this.ordered(async (): Promise<ReaderPreferences> => {
      const current = await this.readPreferences()
      if (readerModeForDeviceSync(current.pageMode) !== state.mode.pageMode) {
        current.pageMode = state.mode.pageMode
      }
      current.readingDirection = state.mode.readingDirection
      current.pageTurnAnimation = state.pageTurnAnimation
      current.showPageNumber = state.showPageNumber
      current.imageFitMode = state.imageFitMode
      // Only the sync fields belong to this edit. Publishing all ordinary
      // defaults here would change missing keys and local rendering options.
      const database = await openUserDataDatabase(this.context)
      const global = await readerGlobalRecords.prepare(this.context)
      const modes = await readerModeRecords.prepare(this.context)
      const normalized = normalizeReaderPreferences(current)
      const values: UserRecordValues = new Map()
      values.set('reader.pageMode', JSON.stringify(normalized.pageMode))
      values.set('reader.readingDirection', JSON.stringify(normalized.readingDirection))
      values.set('reader.pageTurnAnimation', JSON.stringify(normalized.pageTurnAnimation))
      values.set('reader.showPageNumber', JSON.stringify(normalized.showPageNumber))
      values.set('reader.imageFitMode', JSON.stringify(normalized.imageFitMode))
      writeUserRecords(database, (): void => {
        const saved = global.entries()
        values.forEach((value: string, key: string): void => {
          const next = state.missingKeys?.includes(key) ? undefined : value
          if (saved?.get(key) !== next) global.putInTransaction(key, next)
        })
        // Compare in the same transaction. Only actual changes need the
        // portable-owner check or a write, including a change of direction.
        const existing = new Map<string, ReaderBookModeRow>()
        const local = new Map<string, string>()
        for (const row of readReaderBookModes(database)) {
          existing.set(row.comicId, row)
          if (row.pageMode !== undefined && row.readingDirection !== undefined) {
            local.set(row.comicId.trim(), row.pageMode)
          }
        }
        const changes: ReaderBookModeRow[] = []
        for (const id of Object.keys(state.books)) {
          const incoming = state.books[id]
          const layout = local.get(id)
          const pageMode = incoming.pageMode === 'single_page' && layout !== undefined && isDeviceLocalReaderPageMode(layout) ?
            layout : incoming.pageMode
          const old = existing.get(id)
          existing.delete(id)
          if (old !== undefined && old.pageMode === pageMode && old.readingDirection === incoming.readingDirection) continue
          changes.push({ comicId: id, pageMode, readingDirection: incoming.readingDirection })
        }
        modes.ensureCollectionInTransaction()
        writeReaderBookModes(database, Array.from(existing.keys()), changes)
      })
      return normalized
    })
  }

  /** @throws 全局记录读取或解析失败时拒绝当前操作，不能用默认值覆盖已保存的偏好。 */
  private async readGlobalValues(): Promise<Record<string, Object>> {
    const values: Record<string, Object> = {}
    const records = await readerGlobalRecords.prepare(this.context)
    records.entries()?.forEach((value: string, key: string): void => {
      values[key] = JSON.parse(value) as Object
    })
    return values
  }

  /** @throws 读取失败时向有序读写队列传播，后续操作仍可重新读取。 */
  private async readPreferences(): Promise<ReaderPreferences> {
    const values = await this.readGlobalValues()
    const field = (key: string, fallback: Object): Object => values[key] ?? fallback
    const pageMode = field('reader.pageMode', DEFAULT_READER_PREFERENCES.pageMode) as string
    const readingDirection = field('reader.readingDirection', DEFAULT_READER_PREFERENCES.readingDirection) as string
    const themeMode = field('reader.themeMode', DEFAULT_READER_PREFERENCES.themeMode) as string
    const backgroundMode = field('reader.backgroundMode', DEFAULT_READER_PREFERENCES.backgroundMode) as string
    const showProgressControls = field('reader.showProgressControls', DEFAULT_READER_PREFERENCES.showProgressControls) as boolean
    const keepScreenAwake = field('reader.keepScreenAwake', DEFAULT_READER_PREFERENCES.keepScreenAwake) as boolean
    const screenOrientation = field('reader.screenOrientation', 'system') as string
    const fullscreen = field('reader.fullscreen', DEFAULT_READER_PREFERENCES.fullscreen) as boolean
    const imageFitMode = field('reader.imageFitMode', DEFAULT_READER_PREFERENCES.imageFitMode) as string
    const imageScalingQuality = field('reader.imageScalingQuality', DEFAULT_READER_PREFERENCES.imageScalingQuality) as string
    const showPageNumber = field('reader.showPageNumber', DEFAULT_READER_PREFERENCES.showPageNumber) as boolean
    const pageTurnAnimation = field('reader.pageTurnAnimation', DEFAULT_READER_PREFERENCES.pageTurnAnimation) as boolean
    const doubleTapZoomEnabled = field('reader.doubleTapZoomEnabled', DEFAULT_READER_PREFERENCES.doubleTapZoomEnabled) as boolean
    const imageLongPressMenuEnabled = field('reader.imageLongPressMenuEnabled', DEFAULT_READER_PREFERENCES.imageLongPressMenuEnabled) as boolean
    const doubleTapIntervalMs = field('reader.doubleTapIntervalMs', DEFAULT_READER_PREFERENCES.doubleTapIntervalMs) as number
    const autoPageSeconds = field('reader.autoPageSeconds', DEFAULT_READER_PREFERENCES.autoPageSeconds) as number
    const preloadPages = field('reader.preloadPages', DEFAULT_READER_PREFERENCES.preloadPages) as number
    const preloadWifiOnly = field('reader.preloadWifiOnly', false) as boolean
    const displaySettings = parseReaderDisplaySettings(field('reader.displaySettings', '{}') as string)
    const spreadLayoutMode = field('reader.spreadLayoutMode', DEFAULT_READER_PREFERENCES.spreadLayoutMode) as string
    const columnMode = field('reader.columnMode', DEFAULT_READER_PREFERENCES.columnMode) as string
    const tapZonePreset = field('reader.tapZonePreset', DEFAULT_READER_PREFERENCES.tapZonePreset) as string
    const tapZoneInvert = field('reader.tapZoneInvert', DEFAULT_READER_PREFERENCES.tapZoneInvert) as string
    const pageGapMode = field('reader.pageGapMode', DEFAULT_READER_PREFERENCES.pageGapMode) as string
    const continuousPageGapMode = field('reader.continuousPageGapMode', DEFAULT_READER_PREFERENCES.continuousPageGapMode) as string
    const bannerFilter = normalizeBannerFilter(field('reader.bannerFilter', 'source') as string)
    const trimPageMarginsEnabled = field('reader.trimPageMarginsEnabled', DEFAULT_READER_PREFERENCES.trimPageMarginsEnabled) as boolean
    const cropStrength = field('reader.cropStrength', DEFAULT_READER_PREFERENCES.cropStrength) as string
    const superResolutionEnabled = field('reader.superResolutionEnabled', DEFAULT_READER_PREFERENCES.superResolutionEnabled) as boolean
    const superResolutionModel = field('reader.superResolutionModel', DEFAULT_READER_PREFERENCES.superResolutionModel) as string
    const superResolutionBackend = field('reader.superResolutionBackend', DEFAULT_READER_PREFERENCES.superResolutionBackend) as string
    const superResolutionMaxHeight = field('reader.superResolutionMaxHeight', DEFAULT_READER_PREFERENCES.superResolutionMaxHeight) as number
    const superResolutionInputPercent = field('reader.superResolutionInputPercent', DEFAULT_READER_PREFERENCES.superResolutionInputPercent) as number
    const readerImplementation = field('reader.readerImplementation', DEFAULT_READER_PREFERENCES.readerImplementation) as string
    const wideImageMode = field('reader.wideImageMode', DEFAULT_READER_PREFERENCES.wideImageMode) as string
    const volumeKeyNavigationEnabled = field('reader.volumeKeyNavigationEnabled', DEFAULT_READER_PREFERENCES.volumeKeyNavigationEnabled) as boolean
    const eyeGazePageTurnEnabled = field('reader.eyeGazePageTurnEnabled', DEFAULT_READER_PREFERENCES.eyeGazePageTurnEnabled) as boolean
    const smartKeyPageTurnEnabled = field('reader.smartKeyPageTurnEnabled', DEFAULT_READER_PREFERENCES.smartKeyPageTurnEnabled) as boolean
    const volumeKeyBehavior = field('reader.volumeKeyBehavior', DEFAULT_READER_PREFERENCES.volumeKeyBehavior) as string
    const normalized = normalizeReaderPreferences({
      pageMode: normalizeReaderPageMode(pageMode),
      readingDirection: readingDirection === ReadingDirection.RIGHT_TO_LEFT
        ? ReadingDirection.RIGHT_TO_LEFT
        : (readingDirection === ReadingDirection.WEBTOON
          ? ReadingDirection.WEBTOON
          : ReadingDirection.LEFT_TO_RIGHT),
      themeMode: normalizeReaderThemeMode(themeMode),
      backgroundMode: normalizeReaderBackgroundMode(backgroundMode),
      showProgressControls,
      keepScreenAwake,
      fullscreen,
      screenOrientation: normalizeReaderScreenOrientation(screenOrientation),
      imageFitMode: normalizeReaderImageFitMode(imageFitMode),
      imageScalingQuality: normalizeReaderImageScalingQuality(imageScalingQuality),
      showPageNumber,
      showEnhancementIndicator: field('reader.showEnhancementIndicator', true) !== false,
      showReaderClock: field('reader.showReaderClock', false) === true,
      showReaderBattery: field('reader.showReaderBattery', false) === true,
      pageTurnAnimation,
      doubleTapZoomEnabled,
      imageLongPressMenuEnabled,
      doubleTapIntervalMs: normalizeReaderDoubleTapIntervalMs(doubleTapIntervalMs),
      autoPageSeconds: normalizeReaderAutoPageSeconds(autoPageSeconds),
      preloadPages: normalizeReaderPreloadPages(preloadPages),
      preloadWifiOnly: preloadWifiOnly === true,
      displaySettings,
      spreadLayoutMode: normalizeReaderSpreadLayoutMode(spreadLayoutMode),
      columnMode: normalizeReaderColumnMode(columnMode),
      tapZonePreset: normalizeReaderTapZonePreset(tapZonePreset),
      tapZoneInvert: normalizeReaderTapZoneInvert(tapZoneInvert),
      pageGapMode: normalizeReaderPageGapMode(pageGapMode),
      continuousPageGapMode: normalizeReaderContinuousPageGapMode(continuousPageGapMode),
      webtoonWidth: normalizeWebtoonWidth(field('reader.webtoonWidth', DEFAULT_WEBTOON_WIDTH) as number),
      imageScaleType: pageOption(field('reader.imageScaleType', 1), 6),
      zoomStart: pageOption(field('reader.zoomStart', 1), 4),
      webtoonTurnDistance: normalizeWebtoonTurnDistance(field('reader.webtoonTurnDistance', DEFAULT_WEBTOON_TURN_DISTANCE) as number),
      bannerFilter,
      trimPageMarginsEnabled,
      cropStrength: normalizeReaderCropStrength(cropStrength),
      superResolutionEnabled: superResolutionEnabled === true,
      superResolutionModel: normalizeReaderSuperResolutionModel(superResolutionModel),
      superResolutionBackend: (superResolutionBackend === 'cpu' || superResolutionBackend === 'vulkan') ? superResolutionBackend : 'auto',
      superResolutionMaxHeight: normalizeReaderSuperResolutionMaxHeight(superResolutionMaxHeight),
      superResolutionInputPercent: normalizeReaderSuperResolutionInputPercent(superResolutionInputPercent),
      readerImplementation: normalizeReaderImplementation(readerImplementation),
      wideImageMode: normalizeReaderWideImageMode(wideImageMode),
      volumeKeyNavigationEnabled,
      eyeGazePageTurnEnabled,
      smartKeyPageTurnEnabled,
      volumeKeyBehavior: normalizeReaderVolumeKeyBehavior(volumeKeyBehavior),
    })
    return normalized
  }

  private formatDefaults(base: ReaderPreferences, format?: ReaderEntryFormat): ReaderPreferences {
    const next = normalizeReaderPreferences(base)
    const defaultPageMode = base.pageMode === DEFAULT_READER_PREFERENCES.pageMode
    const defaultDirection = base.readingDirection === DEFAULT_READER_PREFERENCES.readingDirection
    if (readerPreferencesAllowFormatDetection(base) &&
      (format === 'measured_webtoon' || (format === 'webtoon' && defaultPageMode))) {
      // A horizontal direction can remain dormant while a known strip opens continuously.
      next.pageMode = 'continuous_scroll'
      if (format === 'webtoon' && defaultDirection) next.readingDirection = ReadingDirection.WEBTOON
    } else if (format === 'manga' && defaultPageMode && defaultDirection) {
      next.readingDirection = ReadingDirection.RIGHT_TO_LEFT
    }
    return next
  }

  private effectiveForComic(base: ReaderPreferences, mode: ReaderSeriesModeOverride | undefined,
    fields: Record<string, Object>, banner: BannerFilterMode | undefined, format?: ReaderEntryFormat): ReaderPreferences {
    // Legacy and incoming mode pairs remain authoritative. Only a matching
    // local projection carries information about which half still inherits.
    const useInheritance = mode !== undefined && fields['projectedMode'] === mode.pageMode &&
      fields['projectedDirection'] === mode.readingDirection
    const defaults = mode === undefined ? this.formatDefaults(base, format) : base
    const next = preferencesFromRecord(fields, defaults)
    next.bannerFilter = base.bannerFilter
    next.bannerFilterOverride = banner ?? 'global'
    if (mode !== undefined) {
      next.pageMode = useInheritance && fields['inheritMode'] === true ? base.pageMode : mode.pageMode
      next.readingDirection = useInheritance && fields['inheritDirection'] === true ? base.readingDirection :
        mode.readingDirection
    }
    const display = normalizeReaderDisplaySettings(base.displaySettings) as Object as Record<string, Object>
    for (const field of BOOK_READER_DISPLAY_FIELDS) {
      const value = fields[field.key]
      if (typeof value === field.type) display[field.key] = value
    }
    next.displaySettings = normalizeReaderDisplaySettings(display as Object as ReaderDisplaySettings)
    return next
  }

  /** @throws 偏好读取或解析抛错时向阅读入口或图片处理流程传播。 */
  async loadForComic(comicId: string, format?: ReaderEntryFormat): Promise<ReaderPreferences> {
    return this.ordered(async (): Promise<ReaderPreferences> => {
      const key = comicId.trim()
      const base = await this.readPreferences()
      const mode = await this.readSeriesModeOverride(key)
      const fields = await this.readBookFields(key)
      const banner = await this.readBannerOverride(key)
      return this.effectiveForComic(base, mode, fields, banner, format)
    })
  }

  async loadEntryFormatForComic(comicId: string): Promise<ReaderEntryFormat | undefined> {
    return this.ordered(async (): Promise<ReaderEntryFormat | undefined> => {
      const raw = (await readerEntryFormatRecords.prepare(this.context)).get(comicId.trim())
      if (raw === '"default"') return 'default'
      if (raw === '"manga"') return 'manga'
      if (raw === '"webtoon"') return 'webtoon'
      return raw === '"measured_webtoon"' ? 'measured_webtoon' : undefined
    })
  }

  /** Keep the first decision when entry requests overlap. */
  async rememberEntryFormatForComic(comicId: string, format: ReaderEntryFormat): Promise<void> {
    const key = comicId.trim()
    if (key.length === 0) return
    return BackupRestoreActivity.runWrite(() => this.ordered(async (): Promise<void> => {
      const records = await readerEntryFormatRecords.prepare(this.context)
      if (records.get(key) === undefined) records.put(key, JSON.stringify(format))
    }))
  }

  async layoutPresets(): Promise<ReaderLayoutPreset[]> {
    return this.ordered(async (): Promise<ReaderLayoutPreset[]> =>
      sortedPresets((await readerPresetRecords.prepare(this.context)).entries()))
  }

  private editPresets(change: (items: ReaderLayoutPreset[], now: number) => void): Promise<ReaderLayoutPreset[]> {
    return BackupRestoreActivity.runWrite(() => this.ordered(async (): Promise<ReaderLayoutPreset[]> => {
      const records = await readerPresetRecords.prepare(this.context)
      const items = sortedPresets(records.entries())
      const now = Date.now()
      change(items, now)
      const rows: UserRecordValues = new Map()
      items.forEach((item: ReaderLayoutPreset, index: number): void => {
        if (item.sortOrder !== index) {
          item.sortOrder = index
          item.updatedAt = now
        }
        rows.set(item.id, item.encode())
      })
      records.replace(rows)
      return items
    }))
  }

  createPreset(name: string, current: ReaderPreferences): Promise<ReaderLayoutPreset[]> {
    const snapshot = normalizeReaderPreferences(current)
    return this.editPresets((items, now): void => {
      let id = 'layout-' + now
      while (items.some(item => item.id === id)) id = 'layout-' + now + '-' + Math.floor(Math.random() * 1000000000)
      items.push(new ReaderLayoutPreset(id, presetName(name), items.length, now, now,
        snapshot as Object as Record<string, Object>))
    })
  }

  renamePreset(id: string, name: string): Promise<ReaderLayoutPreset[]> {
    return this.editPresets((items, now): void => {
      const item = items.find(row => row.id === id)
      if (item === undefined) throw new Error('missing_reader_preset')
      item.name = presetName(name)
      item.updatedAt = now
    })
  }

  deletePreset(id: string): Promise<ReaderLayoutPreset[]> {
    return this.editPresets((items): void => {
      const index = items.findIndex(row => row.id === id)
      if (index >= 0) items.splice(index, 1)
    })
  }

  movePreset(id: string, to: number): Promise<ReaderLayoutPreset[]> {
    return this.editPresets((items): void => {
      const from = items.findIndex(row => row.id === id)
      if (from < 0 || !Number.isInteger(to) || to < 0 || to >= items.length) throw new Error('invalid_preset_move')
      items.splice(to, 0, items.splice(from, 1)[0])
    })
  }

  async favoriteSettingKeys(): Promise<string[]> {
    return this.ordered(async (): Promise<string[]> => {
      const records = await readerFavoriteRecords.prepare(this.context)
      return Array.from(records.entries()?.keys() ?? [])
    })
  }

  /** @throws 收藏设置保存失败时向调用入口传播。 */
  async toggleFavoriteSetting(key: string): Promise<string[]> {
    return BackupRestoreActivity.runWrite(() => this.ordered(async (): Promise<string[]> => {
      const records = await readerFavoriteRecords.prepare(this.context)
      records.put(key, records.get(key) === undefined ? 'true' : undefined)
      return Array.from(records.entries()?.keys() ?? [])
    }))
  }

  /** Full replacement is intentional only for reset/import, not a reader UI edit. */
  async save(preferences: ReaderPreferences): Promise<ReaderPreferences> {
    const requested = normalizeReaderPreferences(preferences)
    return this.mutate(() => this.persistPreferences(requested))
  }

  async saveChanges(previous: ReaderPreferences, next: ReaderPreferences): Promise<ReaderPreferences> {
    const before = normalizeReaderPreferences(previous)
    const requested = normalizeReaderPreferences(next)
    return this.mutate(async (): Promise<ReaderPreferences> => {
      const current = await this.readPreferences()
      return this.persistPreferences(rebaseReaderPreferenceChanges(current, before, requested))
    })
  }

  async saveForBackupRestore(preferences: ReaderPreferences): Promise<ReaderPreferences> {
    if (!BackupRestoreActivity.isRestoring()) throw new Error('backup_restore_not_active')
    const requested = normalizeReaderPreferences(preferences)
    return this.ordered(() => this.persistPreferences(requested))
  }

  /** @throws 旧主题读取、系统切换或数据库提交失败时拒绝本次编辑，不发送同步信号。 */
  private async persistPreferences(preferences: ReaderPreferences, publish: boolean = true,
    bannerOverrides?: string): Promise<ReaderPreferences> {
    const normalized = normalizeReaderPreferences(preferences)
    const database = await openUserDataDatabase(this.context)
    const global = await readerGlobalRecords.prepare(this.context)
    const banners = bannerOverrides !== undefined ? await readerBannerRecords.prepare(this.context) : undefined
    const values: UserRecordValues = new Map()
    values.set('reader.bannerFilter', JSON.stringify(normalizeBannerFilter(normalized.bannerFilter)))
    values.set('reader.pageMode', JSON.stringify(normalized.pageMode))
    values.set('reader.readingDirection', JSON.stringify(normalized.readingDirection))
    values.set('reader.themeMode', JSON.stringify(normalized.themeMode))
    values.set('reader.backgroundMode', JSON.stringify(normalized.backgroundMode))
    values.set('reader.showProgressControls', JSON.stringify(normalized.showProgressControls))
    values.set('reader.keepScreenAwake', JSON.stringify(normalized.keepScreenAwake))
    values.set('reader.fullscreen', JSON.stringify(normalized.fullscreen))
    values.set('reader.screenOrientation', JSON.stringify(normalized.screenOrientation))
    values.set('reader.imageFitMode', JSON.stringify(normalized.imageFitMode))
    values.set('reader.imageScalingQuality', JSON.stringify(normalized.imageScalingQuality))
    values.set('reader.showPageNumber', JSON.stringify(normalized.showPageNumber))
    values.set('reader.showEnhancementIndicator', JSON.stringify(normalized.showEnhancementIndicator))
    values.set('reader.showReaderClock', JSON.stringify(normalized.showReaderClock))
    values.set('reader.showReaderBattery', JSON.stringify(normalized.showReaderBattery))
    values.set('reader.pageTurnAnimation', JSON.stringify(normalized.pageTurnAnimation))
    values.set('reader.doubleTapZoomEnabled', JSON.stringify(normalized.doubleTapZoomEnabled))
    values.set('reader.imageLongPressMenuEnabled', JSON.stringify(normalized.imageLongPressMenuEnabled))
    values.set('reader.doubleTapIntervalMs', JSON.stringify(normalized.doubleTapIntervalMs))
    values.set('reader.autoPageSeconds', JSON.stringify(normalized.autoPageSeconds))
    values.set('reader.preloadPages', JSON.stringify(normalized.preloadPages))
    values.set('reader.preloadWifiOnly', JSON.stringify(normalized.preloadWifiOnly))
    values.set('reader.displaySettings', JSON.stringify(JSON.stringify(normalized.displaySettings)))
    values.set('reader.spreadLayoutMode', JSON.stringify(normalized.spreadLayoutMode))
    values.set('reader.columnMode', JSON.stringify(normalized.columnMode))
    values.set('reader.tapZonePreset', JSON.stringify(normalized.tapZonePreset))
    values.set('reader.tapZoneInvert', JSON.stringify(normalized.tapZoneInvert))
    values.set('reader.pageGapMode', JSON.stringify(normalized.pageGapMode))
    values.set('reader.continuousPageGapMode', JSON.stringify(normalized.continuousPageGapMode))
    values.set('reader.webtoonWidth', JSON.stringify(normalized.webtoonWidth))
    values.set('reader.imageScaleType', JSON.stringify(normalized.imageScaleType))
    values.set('reader.zoomStart', JSON.stringify(normalized.zoomStart))
    values.set('reader.webtoonTurnDistance', JSON.stringify(normalized.webtoonTurnDistance))
    values.set('reader.trimPageMarginsEnabled', JSON.stringify(normalized.trimPageMarginsEnabled))
    values.set('reader.cropStrength', JSON.stringify(normalized.cropStrength))
    values.set('reader.superResolutionEnabled', JSON.stringify(normalized.superResolutionEnabled))
    values.set('reader.superResolutionModel', JSON.stringify(normalized.superResolutionModel))
    values.set('reader.superResolutionBackend', JSON.stringify(normalized.superResolutionBackend))
    values.set('reader.superResolutionMaxHeight', JSON.stringify(normalized.superResolutionMaxHeight))
    values.set('reader.superResolutionInputPercent', JSON.stringify(normalized.superResolutionInputPercent))
    values.set('reader.readerImplementation', JSON.stringify(normalized.readerImplementation))
    values.set('reader.wideImageMode', JSON.stringify(normalized.wideImageMode))
    values.set('reader.volumeKeyNavigationEnabled', JSON.stringify(normalized.volumeKeyNavigationEnabled))
    values.set('reader.eyeGazePageTurnEnabled', JSON.stringify(normalized.eyeGazePageTurnEnabled))
    values.set('reader.smartKeyPageTurnEnabled', JSON.stringify(normalized.smartKeyPageTurnEnabled))
    values.set('reader.volumeKeyBehavior', JSON.stringify(normalized.volumeKeyBehavior))
    const previousTheme = appliedThemeMode
    const savedTheme = global.get('reader.themeMode')
    // A platform theme failure rejects the whole edit. If the database commit
    // fails after applying the theme, put the window back before admitting a later edit.
    try {
      writeUserRecords(database, (): void => {
        global.mergeInTransaction(values)
        if (bannerOverrides !== undefined) banners?.replaceInTransaction(decodePreferenceRecordMap(bannerOverrides))
        applyPublishedTheme(normalized.themeMode)
      })
    } catch (error) {
      if (appliedThemeMode !== previousTheme) {
        applyPublishedTheme(previousTheme ?? normalizeReaderThemeMode(savedTheme === undefined ? 'system' : JSON.parse(savedTheme) as string))
      }
      throw error as Error
    }
    if (publish) publishReaderModeState(normalized)
    return normalized
  }

  /** @throws 作品偏好读取或解析失败时向调用方传播。 */
  private async readBookFields(key: string): Promise<Record<string, Object>> {
    const raw = (await readerBookRecords.prepare(this.context)).get(key)
    return raw === undefined ? {} : JSON.parse(raw) as Record<string, Object>
  }

  /** Keep untouched values inherited. A single edit touches only this book's rows.
   * @throws 偏好读取或写入抛错时由阅读器保存流程处理。 */
  async saveChangesForComic(comicId: string, previous: ReaderPreferences,
    next: ReaderPreferences, format?: ReaderEntryFormat, explicitFields?: string[]): Promise<ReaderPreferences> {
    // A preset pins even equal values. In whitelist mode never persist an unrelated stale UI difference.
    const explicit = explicitFields?.filter(key => PRESET_LAYOUT_KEYS.includes(key))
    const before = normalizeReaderPreferences(previous)
    const requested = normalizeReaderPreferences(next)
    const key = comicId.trim()
    if (key.length === 0) throw new Error('reader_book_identity_required')
    return BackupRestoreActivity.runWrite(() => this.ordered(async (): Promise<ReaderPreferences> => {
      const database = await openUserDataDatabase(this.context)
      const books = await readerBookRecords.prepare(this.context)
      const modes = await readerModeRecords.prepare(this.context)
      const banners = await readerBannerRecords.prepare(this.context)
      const base = await this.readPreferences()
      const existingMode = await this.readSeriesModeOverride(key)
      const existingBanner = await this.readBannerOverride(key)
      let fields = await this.readBookFields(key)
      const oldFields = JSON.stringify(fields)
      const beforeValues = before as Object as Record<string, Object>
      const nextValues = requested as Object as Record<string, Object>
      for (const field of BOOK_READER_PREFERENCE_FIELDS) {
        if (explicit ? explicit.includes(field.key) : beforeValues[field.key] !== nextValues[field.key]) {
          fields[field.key] = nextValues[field.key]
        }
      }
      const beforeDisplay = before.displaySettings as Object as Record<string, Object>
      const nextDisplay = requested.displaySettings as Object as Record<string, Object>
      for (const field of BOOK_READER_DISPLAY_FIELDS) {
        if (!explicit && beforeDisplay[field.key] !== nextDisplay[field.key]) fields[field.key] = nextDisplay[field.key]
      }
      const changedMode = explicit ? explicit.includes('pageMode') : before.pageMode !== requested.pageMode
      const changedDirection = explicit ? explicit.includes('readingDirection') :
        before.readingDirection !== requested.readingDirection
      const changedLayout = changedMode || changedDirection
      const changedBanner = !explicit && before.bannerFilterOverride !== requested.bannerFilterOverride
      let mode = existingMode
      if (changedLayout) {
        const matchesProjection = existingMode !== undefined && fields['projectedMode'] === existingMode.pageMode &&
          fields['projectedDirection'] === existingMode.readingDirection
        const inheritMode = !changedMode && (existingMode === undefined ||
          (matchesProjection && fields['inheritMode'] === true))
        const inheritDirection = !changedDirection && (existingMode === undefined ||
          (matchesProjection && fields['inheritDirection'] === true))
        mode = {
          pageMode: changedMode ? requested.pageMode : (inheritMode ? base.pageMode : existingMode?.pageMode ?? base.pageMode),
          readingDirection: changedDirection ? requested.readingDirection :
            (inheritDirection ? base.readingDirection : existingMode?.readingDirection ?? base.readingDirection),
        }
        if (inheritMode || inheritDirection) {
          fields['projectedMode'] = mode.pageMode
          fields['projectedDirection'] = mode.readingDirection
          fields['inheritMode'] = inheritMode
          fields['inheritDirection'] = inheritDirection
        } else {
          const preferenceFields: Record<string, Object> = {}
          const modeKeys = BOOK_READER_MODE_FIELDS.map(item => item.key)
          for (const field of Object.keys(fields)) {
            if (!modeKeys.includes(field)) preferenceFields[field] = fields[field]
          }
          fields = preferenceFields
        }
      }
      const banner = changedBanner
        ? (requested.bannerFilterOverride === 'global' || requested.bannerFilterOverride === undefined
          ? undefined : normalizeBannerFilter(requested.bannerFilterOverride))
        : existingBanner
      const newFields = JSON.stringify(fields)
      if (newFields !== oldFields || changedLayout || changedBanner) {
        writeUserRecords(database, (): void => {
          if (newFields !== oldFields) books.putInTransaction(key, Object.keys(fields).length > 0 ? newFields : undefined)
          if (changedLayout && mode !== undefined) modes.putInTransaction(key, JSON.stringify(mode))
          if (changedBanner) banners.putInTransaction(key, banner === undefined ? undefined : JSON.stringify(banner))
        })
      }
      if (changedLayout && mode !== undefined) {
        signalDeviceSyncBookMode({ comicId: key, mode: readerModeForDeviceSync(mode.pageMode),
          direction: mode.readingDirection })
      }
      const effective = this.effectiveForComic(base, mode, fields, banner, format)
      effective.columnMode = requested.columnMode
      return effective
    }))
  }

  async hasBookOverride(comicId: string): Promise<boolean> {
    const key = comicId.trim()
    return this.ordered(async (): Promise<boolean> => {
      return (await readerModeRecords.prepare(this.context)).get(key) !== undefined ||
        (await readerBookRecords.prepare(this.context)).get(key) !== undefined ||
        (await readerBannerRecords.prepare(this.context)).get(key) !== undefined ||
        (await readerManualCropRecords.prepare(this.context)).get(key) !== undefined
    })
  }

  loadManualCropForComic(comicId: string): Promise<KomaReaderManualCrop> {
    return this.ordered(async (): Promise<KomaReaderManualCrop> => {
      const records = await readerManualCropRecords.prepare(this.context)
      return KomaReaderManualCrop.parse(records.get(comicId.trim()))
    })
  }

  /** @throws 裁边设置保存失败时向调用入口传播。 */
  saveManualCropForComic(comicId: string, chapterId: string, edits: KomaReaderCropEdits): Promise<KomaReaderManualCrop> {
    const key = comicId.trim()
    if (key.length === 0 || chapterId.length === 0) return Promise.reject(new Error('reader_crop_identity_required'))
    return BackupRestoreActivity.runWrite(() => this.ordered(async (): Promise<KomaReaderManualCrop> => {
      const records = await readerManualCropRecords.prepare(this.context)
      // Rebase just the edited page keys and chapter template on the saved work.
      const crop = KomaReaderManualCrop.parse(records.get(key))
      crop.apply(chapterId, edits)
      records.put(key, crop.serializePreference())
      return crop
    }))
  }

  /** @throws 作品模式读取失败时由阅读器初始化处理，不当作无覆盖。 */
  async hasBookModeOverride(comicId: string): Promise<boolean> {
    return this.ordered(async (): Promise<boolean> => (await this.readSeriesModeOverride(comicId.trim())) !== undefined)
  }

  /** Removing the book's choices returns it to current defaults, including the usual format hint. */
  async clearSeriesOverride(comicId: string, format?: ReaderEntryFormat): Promise<ReaderPreferences> {
    const key = comicId.trim()
    if (key.length === 0) throw new Error('reader_book_identity_required')
    return BackupRestoreActivity.runWrite(() => this.ordered(async (): Promise<ReaderPreferences> => {
      const database = await openUserDataDatabase(this.context)
      const modes = await readerModeRecords.prepare(this.context)
      const books = await readerBookRecords.prepare(this.context)
      const banners = await readerBannerRecords.prepare(this.context)
      const hadMode = modes.get(key) !== undefined
      const crops = await readerManualCropRecords.prepare(this.context)
      const base = await this.readPreferences()
      writeUserRecords(database, (): void => {
        books.putInTransaction(key, undefined)
        modes.putInTransaction(key, undefined)
        banners.putInTransaction(key, undefined)
        crops.putInTransaction(key, undefined)
      })
      if (hadMode) signalDeviceSyncBookMode({ comicId: key })
      return this.effectiveForComic(base, undefined, {}, undefined, format)
    }))
  }

  /** @throws 作品模式读取或解析失败时向调用方传播。 */
  private async readSeriesModeOverride(key: string): Promise<ReaderSeriesModeOverride | undefined> {
    const raw = (await readerModeRecords.prepare(this.context)).get(key)
    return raw === undefined ? undefined : normalizeReaderSeriesModeOverrides(
      '{' + JSON.stringify(key) + ':' + raw + '}')[key]
  }

  /** @throws 读不完整时中止快照，不发布无独立模式的默认状态。 */
  private async readSeriesModeOverrides(): Promise<Record<string, ReaderSeriesModeOverride>> {
    await readerModeRecords.prepare(this.context)
    const database = await openUserDataDatabase(this.context)
    const books: Record<string, ReaderSeriesModeOverride> = {}
    for (const row of readReaderBookModes(database)) {
      const key = row.comicId.trim()
      if (key.length === 0 || row.pageMode === undefined || row.readingDirection === undefined) continue
      books[key] = {
        pageMode: normalizeReaderPageMode(row.pageMode),
        readingDirection: normalizeReaderDirection(row.readingDirection, DEFAULT_READER_PREFERENCES.readingDirection),
      }
    }
    return books
  }

  /** @throws 读取失败时中止加载或迁移，不能将故障解释为作品未设置覆盖。 */
  private async readBannerOverride(key: string): Promise<BannerFilterMode | undefined> {
    const raw = (await readerBannerRecords.prepare(this.context)).get(key)
    return raw === undefined ? undefined : normalizeBannerOverrides('{' + JSON.stringify(key) + ':' + raw + '}')[key]
  }

  private async readBannerOverrides(): Promise<Record<string, BannerFilterMode>> {
    return normalizeBannerOverrides(await readerBannerRecords.readBackupValue(this.context) ?? '')
  }
  async exportBannerOverrides(): Promise<Record<string, BannerFilterMode>> {
    return this.ordered(() => this.readBannerOverrides())
  }
  async restoreBannerOverrides(value: Record<string, BannerFilterMode>): Promise<void> {
    const normalized = normalizeBannerOverrides(JSON.stringify(value))
    await this.ordered(async (): Promise<void> => {
      await this.persistPreferences(await this.readPreferences(), false, JSON.stringify(normalized))
    })
  }
  async copyBannerOverride(source: string, target: string, removeSource: boolean): Promise<void> {
    await this.mutate(async (): Promise<ReaderPreferences> => {
      const sourceMode = await this.readBannerOverride(source)
      const targetMode = await this.readBannerOverride(target)
      const database = await openUserDataDatabase(this.context)
      const records = await readerBannerRecords.prepare(this.context)
      const current = await this.readPreferences()
      writeUserRecords(database, (): void => {
        if (removeSource) records.putInTransaction(source, undefined)
        if (target.length > 0 && (targetMode === undefined || (removeSource && target === source)) && sourceMode !== undefined) {
          records.putInTransaction(target, JSON.stringify(sourceMode))
        }
      })
      return current
    })
  }

  async savePageMode(pageMode: ReaderPageMode): Promise<ReaderPreferences> {
    return this.mutatePreferences((next: ReaderPreferences): void => {
      const choice = readerModeSelection({ pageMode: next.pageMode, readingDirection: next.readingDirection }, pageMode)
      next.pageMode = choice.pageMode
      next.readingDirection = choice.readingDirection
    })
  }

  /** A direction-menu command publishes its mode and direction together through the existing writer. */
  async saveDisplayChoice(choice: ReaderSeriesModeOverride): Promise<ReaderPreferences> {
    return this.mutatePreferences((next: ReaderPreferences): void => {
      next.pageMode = choice.pageMode
      next.readingDirection = choice.readingDirection
    })
  }

  async saveReadingDirection(readingDirection: ReadingDirection): Promise<ReaderPreferences> {
    return this.mutatePreferences((next: ReaderPreferences): void => {
      const choice = readerDirectionSelection({ pageMode: next.pageMode, readingDirection: next.readingDirection }, readingDirection)
      next.pageMode = choice.pageMode
      next.readingDirection = choice.readingDirection
    })
  }

  async saveSpreadLayoutMode(spreadLayoutMode: ReaderSpreadLayoutMode): Promise<ReaderPreferences> {
    return this.mutatePreferences((next: ReaderPreferences): void => {
      next.spreadLayoutMode = normalizeReaderSpreadLayoutMode(spreadLayoutMode)
    })
  }

  async saveThemeMode(themeMode: ReaderThemeMode): Promise<ReaderPreferences> {
    return this.mutatePreferences((next: ReaderPreferences): void => {
      next.themeMode = themeMode
    })
  }

  async saveBackgroundMode(backgroundMode: ReaderBackgroundMode): Promise<ReaderPreferences> {
    return this.mutatePreferences((next: ReaderPreferences): void => {
      next.backgroundMode = backgroundMode
    })
  }

  async saveImageScalingQuality(imageScalingQuality: ReaderImageScalingQuality): Promise<ReaderPreferences> {
    return this.mutatePreferences((next: ReaderPreferences): void => {
      next.imageScalingQuality = normalizeReaderImageScalingQuality(imageScalingQuality)
    })
  }

  async saveIndicator(option: ReaderIndicatorOption, value: boolean): Promise<ReaderPreferences> {
    return this.mutatePreferences((next: ReaderPreferences): void => {
      option.write(next, value)
    })
  }

  async saveScreenOrientation(orientation: ReaderScreenOrientation): Promise<ReaderPreferences> {
    return this.mutatePreferences((next: ReaderPreferences): void => { next.screenOrientation = orientation })
  }

  async saveFullscreen(fullscreen: boolean): Promise<ReaderPreferences> {
    return this.mutatePreferences((next: ReaderPreferences): void => {
      next.fullscreen = fullscreen
    })
  }

  async savePageTurnAnimation(pageTurnAnimation: boolean): Promise<ReaderPreferences> {
    return this.mutatePreferences((next: ReaderPreferences): void => {
      next.pageTurnAnimation = pageTurnAnimation
    })
  }

  async saveDoubleTapZoomEnabled(enabled: boolean): Promise<ReaderPreferences> {
    return this.mutatePreferences((next: ReaderPreferences): void => { next.doubleTapZoomEnabled = enabled })
  }

  async saveImageLongPressMenuEnabled(enabled: boolean): Promise<ReaderPreferences> {
    return this.mutatePreferences((next: ReaderPreferences): void => { next.imageLongPressMenuEnabled = enabled })
  }

  async saveDoubleTapIntervalMs(interval: number): Promise<ReaderPreferences> {
    return this.mutatePreferences((next: ReaderPreferences): void => {
      next.doubleTapIntervalMs = normalizeReaderDoubleTapIntervalMs(interval)
    })
  }

  async saveAutoPageSeconds(autoPageSeconds: number): Promise<ReaderPreferences> {
    return this.mutatePreferences((next: ReaderPreferences): void => {
      next.autoPageSeconds = normalizeReaderAutoPageSeconds(autoPageSeconds)
    })
  }

  async savePreloadPages(preloadPages: number): Promise<ReaderPreferences> {
    return this.mutatePreferences((next: ReaderPreferences): void => {
      next.preloadPages = normalizeReaderPreloadPages(preloadPages)
    })
  }

  async savePreloadWifiOnly(enabled: boolean): Promise<ReaderPreferences> {
    return this.mutatePreferences((next: ReaderPreferences): void => { next.preloadWifiOnly = enabled })
  }

  async saveShowProgressControls(showProgressControls: boolean): Promise<ReaderPreferences> {
    return this.mutatePreferences((next: ReaderPreferences): void => {
      next.showProgressControls = showProgressControls
    })
  }

  async saveKeepScreenAwake(keepScreenAwake: boolean): Promise<ReaderPreferences> {
    return this.mutatePreferences((next: ReaderPreferences): void => {
      next.keepScreenAwake = keepScreenAwake
    })
  }

  async saveImageFitMode(imageFitMode: ReaderImageFitMode): Promise<ReaderPreferences> {
    return this.mutatePreferences((next: ReaderPreferences): void => {
      next.imageFitMode = imageFitMode
    })
  }

  async saveTapZonePreset(tapZonePreset: ReaderTapZonePreset): Promise<ReaderPreferences> {
    return this.mutatePreferences((next: ReaderPreferences): void => {
      next.tapZonePreset = tapZonePreset
    })
  }

  async saveTapZoneInvert(tapZoneInvert: ReaderTapZoneInvert): Promise<ReaderPreferences> {
    return this.mutatePreferences((next: ReaderPreferences): void => {
      next.tapZoneInvert = tapZoneInvert
    })
  }

  async savePageGapMode(pageGapMode: ReaderPageGapMode): Promise<ReaderPreferences> {
    return this.mutatePreferences((next: ReaderPreferences): void => {
      next.pageGapMode = pageGapMode
    })
  }

  async saveContinuousPageGapMode(continuousPageGapMode: ReaderContinuousPageGapMode): Promise<ReaderPreferences> {
    return this.mutatePreferences((next: ReaderPreferences): void => {
      next.continuousPageGapMode = continuousPageGapMode
    })
  }

  async saveTrimPageMarginsEnabled(trimPageMarginsEnabled: boolean): Promise<ReaderPreferences> {
    return this.mutatePreferences((next: ReaderPreferences): void => {
      next.trimPageMarginsEnabled = trimPageMarginsEnabled
    })
  }

  async saveWideImageMode(wideImageMode: ReaderWideImageMode): Promise<ReaderPreferences> {
    return this.mutatePreferences((next: ReaderPreferences): void => {
      next.wideImageMode = wideImageMode
    })
  }

  async saveVolumeKeyNavigationEnabled(volumeKeyNavigationEnabled: boolean): Promise<ReaderPreferences> {
    return this.mutatePreferences((next: ReaderPreferences): void => {
      next.volumeKeyNavigationEnabled = volumeKeyNavigationEnabled
    })
  }

  async saveEyeGazePageTurnEnabled(eyeGazePageTurnEnabled: boolean): Promise<ReaderPreferences> {
    return this.mutatePreferences((next: ReaderPreferences): void => {
      next.eyeGazePageTurnEnabled = eyeGazePageTurnEnabled
    })
  }

  async saveSmartKeyPageTurnEnabled(enabled: boolean): Promise<ReaderPreferences> {
    return this.mutatePreferences((next: ReaderPreferences): void => { next.smartKeyPageTurnEnabled = enabled })
  }

  async saveVolumeKeyBehavior(volumeKeyBehavior: ReaderVolumeKeyBehavior): Promise<ReaderPreferences> {
    return this.mutatePreferences((next: ReaderPreferences): void => {
      next.volumeKeyBehavior = volumeKeyBehavior
    })
  }


}

function normalizeReaderImplementation(_value: string): ReaderImplementation {
  return 'shared'
}
