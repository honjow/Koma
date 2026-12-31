import { ReaderDisplaySettings, normalizeReaderDisplaySettings } from '../model/ReaderDisplaySettings'
import { AppStorageV2 } from '@kit.ArkUI'
import { DEFAULT_WEBTOON_WIDTH, DEFAULT_WEBTOON_TURN_DISTANCE } from '../model/ReaderWebtoonSettings'

/** Same executable model identities as NextE; model installation stays host-owned. */
export enum ReaderSuperResolutionModel {
  NONE = 'none',
  SYSTEM_CORE_VISION = 'systemCoreVision',
  QUICKSRNET_MEDIUM_2X = 'quickSrNetMedium2x',
  WAIFU2X_FAST_NOISE2 = 'waifu2x-fast-upconv7-noise2',
  WAIFU2X_CUNET_NOISE2 = 'waifu2x-cunet-noise2',
  REAL_CUGAN_SE = 'realcugan-se-no-denoise',
  REAL_CUGAN_PRO = 'realcugan-pro-no-denoise',
  REAL_CUGAN_NOSE = 'realcugan-nose-no-denoise',
  MANGAJANAI_8 = 'mangajanai-8-176x240',
  MANGAJANAI_12 = 'mangajanai-12-176x240',
  ESPCN_X2 = 'espcn2x',
  WAIFU2X_PHOTO_NOISE0_2X = 'waifu2xPhotoNoise0_2x',
  WAIFU2X_ART_NOISE0_2X = 'waifu2xArtNoise0_2x',
  WAIFU2X_CUNET_NOISE0_2X = 'waifu2xCunetNoise0_2x',
  REAL_CUGAN_SE_2X_CONSERVATIVE = 'realCuganSe2xConservative',
  REAL_ESRGAN_X2PLUS = 'realEsrganX2plus',
  REAL_ESRGAN_ANIMEVIDEO_V3_X2 = 'realEsrganAnimeVideoV3_2x',
}

export enum ReaderSuperResolutionBackend {
  AUTO = 'auto',
  VULKAN = 'vulkan',
  CPU = 'cpu',
}

export const DEFAULT_READER_PRELOAD_PAGES: number = 4

export const READER_SUPER_RESOLUTION_AUTO_INPUT: number = -1
export const READER_SUPER_RESOLUTION_MAX_SOURCE_HEIGHT: number = 2000

/**
 * The process-wide reader interaction state.
 *
 * This is intentionally separate from `ReaderPreferencesStore`: the store is
 * the durable boundary, while this class is the one runtime owner observed by
 * a live Reader and the Settings destination.  It mirrors NextE's
 * `ReadModeState` without putting page-pair parity here; `columnMode` is a
 * chapter-progress concern and is supplied by the active Reader session.
 */
export class ReaderModeSnapshot {
  displaySettings: ReaderDisplaySettings
  pageMode: string
  readingDirection: string
  themeMode: string
  backgroundMode: string
  showProgressControls: boolean
  keepScreenAwake: boolean
  fullscreen: boolean
  screenOrientation: string
  imageFitMode: string
  imageScalingQuality: string
  showPageNumber: boolean
  showEnhancementIndicator: boolean
  showReaderClock: boolean
  showReaderBattery: boolean
  pageTurnAnimation: boolean
  doubleTapZoomEnabled: boolean
  imageLongPressMenuEnabled: boolean
  doubleTapIntervalMs: number
  autoPageSeconds: number
  preloadPages: number
  preloadWifiOnly: boolean
  spreadLayoutMode: string
  tapZonePreset: string
  tapZoneInvert: string
  pageGapMode: string
  continuousPageGapMode: string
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
  wideImageMode: string
  volumeKeyNavigationEnabled: boolean
  eyeGazePageTurnEnabled: boolean
  smartKeyPageTurnEnabled: boolean
  volumeKeyBehavior: string
  columnMode: string

  constructor(
    pageMode: string,
    readingDirection: string,
    themeMode: string,
    backgroundMode: string,
    showProgressControls: boolean,
    keepScreenAwake: boolean,
    fullscreen: boolean,
    imageFitMode: string,
    imageScalingQuality: string,
    showPageNumber: boolean,
    pageTurnAnimation: boolean,
    autoPageSeconds: number,
    preloadPages: number,
    spreadLayoutMode: string,
    tapZonePreset: string,
    tapZoneInvert: string,
    pageGapMode: string,
    continuousPageGapMode: string,
    trimPageMarginsEnabled: boolean,
    wideImageMode: string,
    volumeKeyNavigationEnabled: boolean,
    eyeGazePageTurnEnabled: boolean,
    smartKeyPageTurnEnabled: boolean,
    volumeKeyBehavior: string,
    columnMode: string,
    cropStrength: string = 'standard',
    superResolutionEnabled: boolean = false,
    superResolutionModel: string = 'none',
    superResolutionBackend: string = 'auto',
    superResolutionMaxHeight: number = 2000,
    doubleTapZoomEnabled: boolean = true,
    doubleTapIntervalMs: number = 300,
    preloadWifiOnly: boolean = false,
    displaySettings: ReaderDisplaySettings = new ReaderDisplaySettings(),
    screenOrientation: string = 'system',
    webtoonWidth: number = DEFAULT_WEBTOON_WIDTH,
    webtoonTurnDistance: number = DEFAULT_WEBTOON_TURN_DISTANCE,
    superResolutionInputPercent: number = READER_SUPER_RESOLUTION_AUTO_INPUT,
    showEnhancementIndicator: boolean = true,
    showReaderClock: boolean = false,
    showReaderBattery: boolean = false,
    imageScaleType: number = 1,
    zoomStart: number = 1,
    imageLongPressMenuEnabled: boolean = true,
  ) {
    this.pageMode = pageMode
    this.readingDirection = readingDirection
    this.themeMode = themeMode
    this.backgroundMode = backgroundMode
    this.showProgressControls = showProgressControls
    this.keepScreenAwake = keepScreenAwake
    this.fullscreen = fullscreen
    this.screenOrientation = screenOrientation
    this.imageFitMode = imageFitMode
    this.imageScalingQuality = imageScalingQuality
    this.showPageNumber = showPageNumber
    this.showEnhancementIndicator = showEnhancementIndicator
    this.showReaderClock = showReaderClock
    this.showReaderBattery = showReaderBattery
    this.pageTurnAnimation = pageTurnAnimation
    this.doubleTapZoomEnabled = doubleTapZoomEnabled
    this.imageLongPressMenuEnabled = imageLongPressMenuEnabled
    this.doubleTapIntervalMs = doubleTapIntervalMs
    this.autoPageSeconds = autoPageSeconds
    this.preloadPages = preloadPages
    this.preloadWifiOnly = preloadWifiOnly
    this.displaySettings = normalizeReaderDisplaySettings(displaySettings)
    this.spreadLayoutMode = spreadLayoutMode
    this.tapZonePreset = tapZonePreset
    this.tapZoneInvert = tapZoneInvert
    this.pageGapMode = pageGapMode
    this.continuousPageGapMode = continuousPageGapMode
    this.webtoonWidth = webtoonWidth
    this.imageScaleType = imageScaleType
    this.zoomStart = zoomStart
    this.webtoonTurnDistance = webtoonTurnDistance
    this.trimPageMarginsEnabled = trimPageMarginsEnabled
    this.cropStrength = cropStrength
    this.superResolutionEnabled = superResolutionEnabled
    this.superResolutionModel = superResolutionModel
    this.superResolutionBackend = superResolutionBackend
    this.superResolutionMaxHeight = superResolutionMaxHeight
    this.superResolutionInputPercent = superResolutionInputPercent
    this.wideImageMode = wideImageMode
    this.volumeKeyNavigationEnabled = volumeKeyNavigationEnabled
    this.eyeGazePageTurnEnabled = eyeGazePageTurnEnabled
    this.smartKeyPageTurnEnabled = smartKeyPageTurnEnabled
    this.volumeKeyBehavior = volumeKeyBehavior
    this.columnMode = columnMode
  }
}

@ObservedV2
export class ReaderModeState {
  // Reader settings navigation belongs to the running app, separate from reading preferences.
  @Trace settingsSheetTab: number = 0
  @Trace displaySettings: ReaderDisplaySettings = new ReaderDisplaySettings()
  @Trace pageMode: string = 'single_page'
  @Trace readingDirection: string = 'ltr'
  @Trace themeMode: string = 'system'
  @Trace backgroundMode: string = 'black'
  @Trace showProgressControls: boolean = true
  @Trace keepScreenAwake: boolean = true
  @Trace fullscreen: boolean = true
  @Trace screenOrientation: string = 'system'
  @Trace imageFitMode: string = 'fit_width'
  @Trace imageScalingQuality: string = 'medium'
  @Trace showPageNumber: boolean = true
  @Trace showEnhancementIndicator: boolean = true
  @Trace showReaderClock: boolean = false
  @Trace showReaderBattery: boolean = false
  @Trace pageTurnAnimation: boolean = true
  @Trace doubleTapZoomEnabled: boolean = true
  @Trace imageLongPressMenuEnabled: boolean = true
  @Trace doubleTapIntervalMs: number = 300
  @Trace autoPageSeconds: number = 3
  @Trace preloadPages: number = DEFAULT_READER_PRELOAD_PAGES
  @Trace preloadWifiOnly: boolean = false
  @Trace spreadLayoutMode: string = 'joined'
  @Trace tapZonePreset: string = 'right_left'
  @Trace tapZoneInvert: string = 'none'
  @Trace pageGapMode: string = 'normal'
  @Trace continuousPageGapMode: string = 'none'
  @Trace webtoonWidth: number = DEFAULT_WEBTOON_WIDTH
  @Trace imageScaleType: number = 1
  @Trace zoomStart: number = 1
  @Trace webtoonTurnDistance: number = DEFAULT_WEBTOON_TURN_DISTANCE
  @Trace trimPageMarginsEnabled: boolean = false
  @Trace cropStrength: string = 'standard'
  @Trace superResolutionEnabled: boolean = false
  @Trace superResolutionModel: string = 'none'
  @Trace superResolutionBackend: string = 'auto'
  @Trace superResolutionMaxHeight: number = 2000
  @Trace superResolutionInputPercent: number = READER_SUPER_RESOLUTION_AUTO_INPUT
  @Trace wideImageMode: string = 'keep_single'
  @Trace volumeKeyNavigationEnabled: boolean = false
  @Trace eyeGazePageTurnEnabled: boolean = false
  @Trace smartKeyPageTurnEnabled: boolean = true
  @Trace volumeKeyBehavior: string = 'up_previous_down_next'
  @Trace hydrated: boolean = false
  /** A single monitor target for consumers that need to apply a full snapshot. */
  @Trace revision: number = 0
}

const READER_MODE_STATE_KEY: string = 'koma:readerMode'

export function connectReaderModeState(): ReaderModeState {
  return AppStorageV2.connect(ReaderModeState, READER_MODE_STATE_KEY, () => new ReaderModeState())!
}

/**
 * Keeps mutation at the ReaderPreferencesStore boundary.  UI never writes
 * this state directly, avoiding races between the reader sheet and Settings.
 */
export class ReaderModeStateBridge {
  static publish(next: ReaderModeSnapshot): void {
    const state = connectReaderModeState()
    const changed = !state.hydrated ||
      state.pageMode !== next.pageMode ||
      state.readingDirection !== next.readingDirection ||
      state.themeMode !== next.themeMode ||
      state.backgroundMode !== next.backgroundMode ||
      state.showProgressControls !== next.showProgressControls ||
      state.keepScreenAwake !== next.keepScreenAwake ||
      state.fullscreen !== next.fullscreen ||
      state.screenOrientation !== next.screenOrientation ||
      state.imageFitMode !== next.imageFitMode ||
      state.imageScalingQuality !== next.imageScalingQuality ||
      state.showPageNumber !== next.showPageNumber ||
      state.showEnhancementIndicator !== next.showEnhancementIndicator ||
      state.showReaderClock !== next.showReaderClock ||
      state.showReaderBattery !== next.showReaderBattery ||
      state.pageTurnAnimation !== next.pageTurnAnimation ||
      state.doubleTapZoomEnabled !== next.doubleTapZoomEnabled ||
      state.imageLongPressMenuEnabled !== next.imageLongPressMenuEnabled ||
      state.doubleTapIntervalMs !== next.doubleTapIntervalMs ||
      state.autoPageSeconds !== next.autoPageSeconds ||
      state.preloadPages !== next.preloadPages ||
      state.preloadWifiOnly !== next.preloadWifiOnly ||
      JSON.stringify(state.displaySettings) !== JSON.stringify(next.displaySettings) ||
      state.spreadLayoutMode !== next.spreadLayoutMode ||
      state.tapZonePreset !== next.tapZonePreset ||
      state.tapZoneInvert !== next.tapZoneInvert ||
      state.pageGapMode !== next.pageGapMode ||
      state.continuousPageGapMode !== next.continuousPageGapMode ||
      state.webtoonWidth !== next.webtoonWidth ||
      state.imageScaleType !== next.imageScaleType ||
      state.zoomStart !== next.zoomStart ||
      state.webtoonTurnDistance !== next.webtoonTurnDistance ||
      state.trimPageMarginsEnabled !== next.trimPageMarginsEnabled ||
      state.cropStrength !== next.cropStrength ||
      state.superResolutionEnabled !== next.superResolutionEnabled ||
      state.superResolutionModel !== next.superResolutionModel ||
      state.superResolutionBackend !== next.superResolutionBackend ||
      state.superResolutionMaxHeight !== next.superResolutionMaxHeight ||
      state.superResolutionInputPercent !== next.superResolutionInputPercent ||
      state.wideImageMode !== next.wideImageMode ||
      state.volumeKeyNavigationEnabled !== next.volumeKeyNavigationEnabled ||
      state.eyeGazePageTurnEnabled !== next.eyeGazePageTurnEnabled ||
      state.smartKeyPageTurnEnabled !== next.smartKeyPageTurnEnabled ||
      state.volumeKeyBehavior !== next.volumeKeyBehavior

    state.pageMode = next.pageMode
    state.readingDirection = next.readingDirection
    state.themeMode = next.themeMode
    state.backgroundMode = next.backgroundMode
    state.showProgressControls = next.showProgressControls
    state.keepScreenAwake = next.keepScreenAwake
    state.fullscreen = next.fullscreen
    state.screenOrientation = next.screenOrientation
    state.imageFitMode = next.imageFitMode
    state.imageScalingQuality = next.imageScalingQuality
    state.showPageNumber = next.showPageNumber
    state.showEnhancementIndicator = next.showEnhancementIndicator
    state.showReaderClock = next.showReaderClock
    state.showReaderBattery = next.showReaderBattery
    state.pageTurnAnimation = next.pageTurnAnimation
    state.doubleTapZoomEnabled = next.doubleTapZoomEnabled
    state.imageLongPressMenuEnabled = next.imageLongPressMenuEnabled
    state.doubleTapIntervalMs = next.doubleTapIntervalMs
    state.autoPageSeconds = next.autoPageSeconds
    state.preloadPages = next.preloadPages
    state.preloadWifiOnly = next.preloadWifiOnly
    state.displaySettings = normalizeReaderDisplaySettings(next.displaySettings)
    state.spreadLayoutMode = next.spreadLayoutMode
    state.tapZonePreset = next.tapZonePreset
    state.tapZoneInvert = next.tapZoneInvert
    state.pageGapMode = next.pageGapMode
    state.continuousPageGapMode = next.continuousPageGapMode
    state.webtoonWidth = next.webtoonWidth
    state.imageScaleType = next.imageScaleType
    state.zoomStart = next.zoomStart
    state.webtoonTurnDistance = next.webtoonTurnDistance
    state.trimPageMarginsEnabled = next.trimPageMarginsEnabled
    state.cropStrength = next.cropStrength
    state.superResolutionEnabled = next.superResolutionEnabled
    state.superResolutionModel = next.superResolutionModel
    state.superResolutionBackend = next.superResolutionBackend
    state.superResolutionMaxHeight = next.superResolutionMaxHeight
    state.superResolutionInputPercent = next.superResolutionInputPercent
    state.wideImageMode = next.wideImageMode
    state.volumeKeyNavigationEnabled = next.volumeKeyNavigationEnabled
    state.eyeGazePageTurnEnabled = next.eyeGazePageTurnEnabled
    state.smartKeyPageTurnEnabled = next.smartKeyPageTurnEnabled
    state.volumeKeyBehavior = next.volumeKeyBehavior
    state.hydrated = true
    if (changed) {
      state.revision += 1
    }
  }

  static snapshot(columnMode: string): ReaderModeSnapshot {
    const state = connectReaderModeState()
    return new ReaderModeSnapshot(
      state.pageMode,
      state.readingDirection,
      state.themeMode,
      state.backgroundMode,
      state.showProgressControls,
      state.keepScreenAwake,
      state.fullscreen,
      state.imageFitMode,
      state.imageScalingQuality,
      state.showPageNumber,
      state.pageTurnAnimation,
      state.autoPageSeconds,
      state.preloadPages,
      state.spreadLayoutMode,
      state.tapZonePreset,
      state.tapZoneInvert,
      state.pageGapMode,
      state.continuousPageGapMode,
      state.trimPageMarginsEnabled,
      state.wideImageMode,
      state.volumeKeyNavigationEnabled,
      state.eyeGazePageTurnEnabled,
      state.smartKeyPageTurnEnabled,
      state.volumeKeyBehavior,
      columnMode,
      state.cropStrength,
      state.superResolutionEnabled,
      state.superResolutionModel,
      state.superResolutionBackend,
      state.superResolutionMaxHeight,
      state.doubleTapZoomEnabled,
      state.doubleTapIntervalMs,
      state.preloadWifiOnly,
      state.displaySettings,
      state.screenOrientation,
      state.webtoonWidth,
      state.webtoonTurnDistance,
      state.superResolutionInputPercent,
      state.showEnhancementIndicator,
      state.showReaderClock,
      state.showReaderBattery,
      state.imageScaleType,
      state.zoomStart,
      state.imageLongPressMenuEnabled,
    )
  }
}
