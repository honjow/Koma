import { TextAiSettingsContent, TextModelServiceRow } from '../components/TextAiSettingsContent'
import { ChapterOrderSettingsContent } from '../components/ChapterOrderSettingsContent'
import { ReaderScaleRow } from '../components/ReaderScaleRow'
import { READER_INDICATOR_GROUP_TITLE, READER_INDICATOR_OPTIONS, ReaderIndicatorOption, ReaderIndicatorValues, readerIndicatorValues } from '../model/ReaderIndicatorSettings'
import { DEFAULT_DOWNLOAD_PAGE_CONCURRENCY, DOWNLOAD_PAGE_CONCURRENCY_MIN, DOWNLOAD_PAGE_CONCURRENCY_MAX,
  loadDownloadPageConcurrency, loadDownloadSaveAsCbz,
  saveDownloadPageConcurrency, saveDownloadSaveAsCbz } from '../model/DownloadFormatPreferences'
import { connectLayoutSafeArea, LayoutSafeAreaState } from '../state/LayoutSafeAreaState'
import { appHuaweiCloudSync } from '../deviceSync/HuaweiCloudSync'
import { connectIncognitoState, IncognitoState } from '../state/IncognitoState'
import { ContinuationState, connectContinuationState } from '../state/ContinuationState'
import { ContinuationPreferencesStore } from '../model/ContinuationPreferencesStore'
import { IncognitoPreferences, IncognitoPreferencesStore } from '../model/IncognitoPreferencesStore'
import { ImagePluginsRequest } from '../model/ImagePluginManagement'
import { ReaderDisplaySettingsContent } from '../components/ReaderDisplaySettingsContent'
import { ReaderDisplaySettings } from '../model/ReaderDisplaySettings'
import { komaSheetOptions, komaToastOptions, komaPromptDialogOptions, komaAlertOptions } from '../theme/KomaPopupOptions'
import { FormTitleActionState } from '../state/FormTitleActionState'
import { synchronizeBackgroundMaintenance } from '../model/BackgroundMaintenance'
import { LibraryAutomationSettingRow, LIBRARY_AUTOMATION_SETTING_KEYS } from '../components/LibraryAutomationSettingRow'
import {
  LibraryAutomationPreferences,
  LIBRARY_UPDATE_SOURCE_CONCURRENCY_MAX,
  LIBRARY_UPDATE_SOURCE_CONCURRENCY_MIN,
  defaultLibraryAutomationPreferences,
  normalizeLibraryUpdateSourceConcurrency,
} from '../model/LibraryAutomationPolicy'
import { AppearanceState, connectAppearanceState, isCustomAppearanceAccentColor, MangaDetailEntryMode,
  MangaDetailTransitionMode } from '../state/AppearanceState'
import { BOTTOM_BAR_DISPLAY_LABELS, BOTTOM_BAR_DISPLAY_OPTIONS, BottomBarDisplayMode } from '../model/BottomBarDisplayMode'
import { AppColorPicker } from '../components/AppColorPicker'
import { AppIconPicker, AppIconPreview } from '../components/AppIconPicker'
import { APP_ICON_OPTIONS, AppIconSettings, AppIconState, connectAppIconState } from '../model/AppIconSettings'
import { KomaModalScaffold, komaModalSheetOptions } from '../components/KomaModalScaffold'
import { MEMBERSHIP_ENABLED } from '../membership/MembershipBuild'
import { appMembership, MembershipService } from '../membership/MembershipService'
import { MembershipAccountCard } from '../membership/MembershipViews'
import { MembershipCenter, MEMBERSHIP_CENTER_HOME } from '../membership/MembershipCenter'
import { KomaManagedSheet, KomaSheetPresentation, createKomaSheetPresentation } from '../components/KomaManagedSheet'
import { KomaModalNavigation } from '../components/KomaModalNavigation'
import { LibraryAutomationPreferencesStore } from '../model/LibraryAutomationPreferencesStore'
import { CustomLibraryCategory, LibraryCategoryDefinition, LegacyLibraryCategory, LEGACY_LIBRARY_CATEGORIES } from '../model/ComicModels'
import { KomaAboutContent } from '../components/KomaAboutContent'
import { PRIVATE_LIBRARY_ICONS, PrivateLibraryIcon, PrivateLibraryKey } from '../components/PrivateLibraryIcons'
import { KomaTranslationSettingsContent } from '../components/KomaTranslationSettingsContent'
import { KomaTranslationCacheRow } from '../components/KomaTranslationCacheRow'
import { KomaPageCacheRow } from '../components/KomaPageCacheRow'
import { clearAllImageCaches, getAllImageCacheStats } from '../model/ImageCacheAggregateService'
import { KomaTranslationSourcesContent, ModelSourcesTitleAction } from '../components/KomaTranslationSourcesContent'
import { ReaderImageSettingsContent } from '../components/ReaderImageSettingsContent'
import { ReaderSuperResolutionModelsContent } from '../components/ReaderSuperResolutionModelsContent'
import { SettingSlider } from '../components/ui/SettingSlider'
import {
  WEBTOON_PERCENT_MAX, WEBTOON_WIDTH_MIN, WEBTOON_WIDTH_STEP, WEBTOON_TURN_DISTANCE_MIN, WEBTOON_TURN_DISTANCE_STEP,
} from '../model/ReaderWebtoonSettings'
import { readerModeSelection, readerDirectionSelection, normalizeReaderPreferences } from '../model/ReaderPreferencesStore'
import { ReaderPresetPanel, readerPresetCount } from '../components/ReaderPresetPanel'
import { ReaderDirectionMenuItems } from '../components/ReaderDirectionMenu'
import { ReaderDirectionChoice, readerControlDirection, readerControlDirectionSelection, readerControlDirectionLabelKey } from '../model/ReaderControlChoices'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { supportsReaderSmartKeyNavigation } from '../model/ReaderSmartKeyNavigation'
import { DiagnosticsSettingsContent } from './DiagnosticsSettingsContent'
import { OfflineDownloadService } from '../model/OfflineDownloadService'
import { bundleManager, common } from '@kit.AbilityKit'
import { ColorMetrics, FrameCallback, SymbolGlyphModifier } from '@kit.ArkUI'
import { SecondaryListScaffold } from '../components/SecondaryListScaffold'
import { KomaSearchField } from '../components/KomaSearchField'
import { ConciseListRow, ConciseSymbolLink } from '../components/ui/ConciseListRow'
import { GroupedListRowSurface, GroupedListSection, ListDivider, SectionHeader } from '../components/ui/GroupedListSection'
import { WidePairDivider, WidePairRow, usesWideTwoColumnLayout } from '../components/ui/WideTwoColumn'
import { ThemeConstants } from '../theme/ThemeConstants'
import { componentColor } from '../theme/OptionalColor'
import { ReadingDirection, isLinkedArchive } from '../model/ComicModels'
import {
  LibraryStore,
} from '../model/LibraryStore'
import { LibraryStorePersistenceService } from '../model/LibraryPersistence'
import {
  LibraryFilterPreferences,
  LibraryFilterPreferenceChanges,
  LibraryFilterStore,
  RandomReadingMode,
  DEFAULT_LIBRARY_FILTER_PREFERENCES,
  LIBRARY_LAYOUT_MODES,
  LIBRARY_VIEW_MODES,
  LibraryLayoutMode,
  LibraryListDensity,
  LibraryGridSpacing,
  LibraryLayoutMotion,
  LibraryViewMode,
  libraryLayoutModeLabelKey,
  libraryViewModeLabelKey,
} from '../model/LibraryFilterStore'
import type { LibraryUpdateTotals } from '../model/LibraryUpdateReport'
import { LibraryUpdateSettingsStatus, loadLibraryUpdateSettingsStatus } from '../model/LibraryUpdateSettingsStatus'
import {
  LocalLibraryFolderRescanActionResult,
  LocalLibraryRefreshService,
  LocalLibraryRefreshSummary,
  formatLocalLibraryFolderRescanActionResult,
  formatLocalLibraryRefreshDetail,
  formatLocalLibraryRefreshSummary,
} from '../model/LocalLibraryRefreshService'
import { canRescanLocalLibraryFolder } from '../model/LocalLibraryFolderAccessService'
import {
  LibraryUpdateJobStatus,
  libraryUpdateTotals,
  LibraryUpdateNotificationDispatchResult,
  clearLatestLibraryUpdateSummary,
  classifyLibraryUpdateSummary,
  getLibraryUpdateNotificationStatus,
  getLibraryUpdateJobStatus,
  getLibraryUpdateTotals,
  requestLibraryUpdateNotificationPermission,
  mergeLibraryUpdateStatus,
} from '../model/LibraryUpdateResultStore'
import {
  DEFAULT_LIBRARY_UPDATE_PREFERENCES,
  LibraryUpdateNotificationStatus,
  LibraryUpdatePreferences,
  LibraryUpdatePreferencesStore,
  getLibraryUpdateAutoCheckLabel,
  getLibraryUpdateIntervalLabel,
  getLibraryUpdateNextDueLabel,
  getLibraryUpdateNotificationStatusLabel,
  formatLibraryUpdateTimestamp,
  normalizeLibraryUpdateFailureCode,
  normalizeLibraryUpdateFailureCount,
} from '../model/LibraryUpdatePreferencesStore'
import {
  DEFAULT_OFFLINE_DOWNLOAD_QUEUE_PREFERENCES,
  OFFLINE_DOWNLOAD_SOURCE_CONCURRENCY_MIN, OFFLINE_DOWNLOAD_SOURCE_CONCURRENCY_MAX,
  OfflineDownloadQueueStore,
} from '../model/OfflineDownloadQueueStore'
import { ensureKomaContentStorageBase, komaContentStorageBase, komaRuntimeStorageKey } from '../model/KomaContentStorage'
import {
  OfflineDownloadNotificationStatus,
  cancelOfflineDownloadSummary,
  getOfflineDownloadNotificationStatus,
  openOfflineDownloadSystemSettings,
  requestOfflineDownloadNotificationPermission,
} from '../model/OfflineDownloadNotificationStore'
import { loadDownloadNotificationPreferences, saveDownloadNotificationEnabled } from '../model/DownloadNotificationPreferences'
import { RemoteServerStore } from '../model/RemoteServerStore'
import {
  APPEARANCE_ACCENT_PRESETS,
  AppearancePreferences,
  AppearancePreferencesStore,
  getAppearanceAccentColorLabel,
  getAppearanceAccentColorValue,
} from '../model/AppearancePreferencesStore'
import { DETAIL_READ_STYLE_LABELS, DETAIL_READ_OPACITY_MIN, DETAIL_READ_OPACITY_MAX,
  DETAIL_READ_OPACITY_STEP, MangaDetailReadStyle, AnimationSpeed, ANIMATION_SPEED_LABELS,
  MaterialLevel, MATERIAL_LEVEL_LABELS, ResumeMiniBarMode, RESUME_MINI_BAR_LABELS } from '../model/AppearancePreferenceValues'
import { MangaDetailReadPosition, MANGA_DETAIL_READ_POSITION_LABELS, effectiveMangaDetailReadPosition,
  supportsMangaDetailReadGrip } from '../model/MangaDetailReadPosition'
import {
  DEFAULT_TRACKER_PREFERENCES,
  TrackerPreferences,
  TrackerPreferencesStore,
  TrackerSyncPreferences,
  TrackerSyncPreferencesPatch,
  TrackerUpdateStrategy,
  getTrackerUpdateStrategyLabel,
} from '../model/TrackerModels'
import {
  ReaderRemoteImageCacheStats,
  DEFAULT_READER_REMOTE_IMAGE_CACHE_PREFERENCES,
  READER_REMOTE_IMAGE_CACHE_MAX_BYTES_OPTIONS,
  configureReaderRemoteImageCache,
  formatReaderRemoteImageCacheSize,
  ReaderRemoteImageCachePreferences,
  ReaderRemoteImageCachePreferencesStore,
} from '../model/ReaderPageSourceAdapter'
import {
  DEFAULT_READER_PREFERENCES,
  READER_AUTO_PAGE_SECONDS_OPTIONS,
  READER_PAGE_MODE_OPTIONS,
  READER_SCREEN_ORIENTATION_OPTIONS,
  READER_SPREAD_LAYOUT_OPTIONS,
  READER_BACKGROUND_OPTIONS,
  READER_IMAGE_SCALING_OPTIONS,
  READER_TAP_ZONE_PRESET_OPTIONS,
  READER_TAP_ZONE_INVERT_OPTIONS,
  READER_PAGE_GAP_OPTIONS,
  READER_CONTINUOUS_PAGE_GAP_OPTIONS,
  READER_WIDE_IMAGE_OPTIONS,
  readerTapZoneDisplayPreset,
  READER_PRELOAD_MIN_PAGES,
  READER_PRELOAD_MAX_PAGES,
  READER_DOUBLE_TAP_INTERVALS,
  clampReaderAutoPageSeconds,
  clampReaderPreloadPages,
  ReaderBackgroundMode,
  ReaderImageScalingQuality,
  ReaderPageGapMode,
  ReaderContinuousPageGapMode,
  ReaderPageMode,
  ReaderScreenOrientation,
  getReaderScreenOrientationLabel,
  ReaderPreferences,
  ReaderPreferencesStore,
  readerPreferencesFromRuntimeState,
  ReaderSpreadLayoutMode,
  ReaderTapZoneInvert,
  ReaderTapZonePreset,
  ReaderThemeMode,
  ReaderVolumeKeyBehavior,
  ReaderWideImageMode,
  getReaderBackgroundModeLabel,
  getReaderKeepScreenAwakeLabel,
  getReaderPageGapModeLabel,
  getReaderContinuousPageGapModeLabel,
  getReaderPageModeLabel,
  getReaderProgressControlsLabel,
  getReaderTapZoneInvertLabel,
  getReaderTapZonePresetLabel,
  getReaderThemeModeLabel,
  getReaderVolumeKeyBehaviorLabel,
  getReaderWideImageModeLabel,
  getReaderVolumeKeyNavigationLabel,
  getReadingDirectionLabel,
} from '../model/ReaderPreferencesStore'
import { appSourceRuntimeRegistry, SourceRuntimeRegistry } from '../sourceRuntime/SourceRuntimeRegistry'
import { AppStrings } from '../i18n/AppStrings'
import { LanguageSettings } from '../i18n/LanguageSettings'
import { connectLanguageState, LanguageState } from '../state/LanguageState'
import { RootNavigationState } from '../state/RootNavigationState'
import { connectReaderModeState, ReaderModeState } from '../state/ReaderModeState'
import { LibraryUpdateState, connectLibraryUpdateState } from '../state/LibraryUpdateState'
import { mutateLibraryUpdatePreferences, requestLibraryUpdateCheck } from '../model/LibraryUpdateCoordinator'
import { LibraryGridWidthSettings } from '../components/LibraryGridWidthSettings'

import { SOURCE_AUTO_HEALTH_INTERVAL_OPTIONS, SourceBrowsePreferencesStore } from '../model/SourceBrowsePreferencesStore'
import { connectSourceBrowseState, SourceBrowseState } from '../state/SourceBrowseState'

interface SettingsRow {
  key: string
  titleKey: string
  detailKey: string
  searchKey?: string
  leadingIcon?: Resource
  privateLibraryIcon?: PrivateLibraryIcon
}

function privateLibrarySetting(key: PrivateLibraryKey, titleKey: string, detailKey: string): SettingsRow {
  return { key, titleKey, detailKey, privateLibraryIcon: PRIVATE_LIBRARY_ICONS[key] }
}

interface SettingsSection {
  key: string
  titleKey: string
  rows: SettingsRow[]
}

export type SettingsPaneKey =
  'root' |
  'incognito' |
  'appearance' |
  'app-icon' |
  'library' |
  'grid-column-width' |
  'reader' |
  'services' |
  'downloads' |
  'tracking' |
  'backup' |
  'storage' |
  'about' |
  'advanced' |
  'translation' |
  'llm-sources' |
  'text-ai' |
  'chapter-order' |
  'reader-presets' |
  'enhancement-models' |
  'diagnostics'

type SettingsRootItemKey = SettingsPaneKey | 'download-management'

interface SettingsPaneItem {
  key: SettingsRootItemKey
  titleKey: string
  detailKey: string
  icon: Resource
  color: ResourceColor
}

interface SettingsPaneSection {
  key: string
  titleKey: string
  items: SettingsPaneItem[]
}

const SETTINGS_LIST_HORIZONTAL_PADDING: number = ThemeConstants.SPACE_MD
const SETTINGS_APP_ICON_PREVIEW_SIZE: number = 28
const SETTINGS_SERVICE_ICON_SIZE: number = 22
const SETTINGS_ROOT_QUICK_SECTION_COUNT: number = 2

// Index uses this name for the settings modal width. The shared threshold lives
// in WideTwoColumn so Browse and the source manager pair rows at the same width.
export function usesWideSettingsHome(windowWidthVp: number): boolean {
  return usesWideTwoColumnLayout(windowWidthVp)
}

interface SettingsSearchResult {
  key: string
  pane: SettingsPaneKey
  sectionTitle: string
  row: SettingsRow
}

interface SettingsSearchEntry {
  pane: SettingsPaneKey
  section: SettingsSection
  row: SettingsRow
  searchText: string
  detail: string
}

function s(name: string): string {
  return AppStrings.get(name)
}

// Rows that only apply to paged reading layouts; hidden when the current
// layout is webtoon/continuous scroll (see isReaderWebtoonLayout).
const READER_PAGED_ROW_KEYS: string[] = [
  'reader-page-gap',
  'reader-spread-layout',
  'reader_image_scale_type', 'reader_zoom_start',
  'reader-page-animation',
  'reader-auto-page',
  'reader-tap-zone-preset',
  'reader-tap-zone-invert',
  'reader-wide-image-mode',
]

function createSettingsSections(): SettingsSection[] {
  const appearanceRows: SettingsRow[] = [
    { key: 'theme', titleKey: 'settings_row_theme_title', detailKey: 'settings_row_theme_detail',
      leadingIcon: $r('sys.symbol.moon') },
    { key: 'theme-color', titleKey: 'settings_row_theme_color_title', detailKey: 'settings_row_theme_color_detail',
      leadingIcon: $r('sys.symbol.paintbrush') },
    { key: 'language', titleKey: 'settings_row_language_title', detailKey: 'settings_row_language_detail',
      leadingIcon: $r('sys.symbol.translate') },
    { key: 'animation-speed', titleKey: 'appearance_animation_speed', detailKey: 'appearance_animation_hint',
      leadingIcon: $r('sys.symbol.timer') },
    { key: 'material-level', titleKey: 'appearance_material_level', detailKey: '',
      leadingIcon: $r('sys.symbol.sun_max') },
    { key: 'detail-read-style', titleKey: 'appearance_read_style', detailKey: '',
      leadingIcon: $r('sys.symbol.play') },
    { key: 'detail-read-opacity', titleKey: 'appearance_read_opacity', detailKey: '',
      leadingIcon: $r('sys.symbol.drop') },
    { key: 'detail-read-position', titleKey: 'appearance_read_position', detailKey: 'appearance_read_position_hint',
      leadingIcon: $r('sys.symbol.arrow_left_arrow_right') },
    { key: 'detail-transition', titleKey: 'appearance_detail_transition', detailKey: 'appearance_detail_transition_hint',
      leadingIcon: $r('sys.symbol.rectangle_on_rectangle') },
    { key: 'detail-entry-mode', titleKey: 'appearance_detail_entry_mode', detailKey: 'appearance_detail_entry_mode_hint',
      leadingIcon: $r('sys.symbol.bolt') },
    { key: 'auto-hide-bottom-bar', titleKey: 'settings_bottom_bar_display', detailKey: 'settings_bottom_bar_display_hint',
      leadingIcon: $r('sys.symbol.smart_dock_hide') },
  ]
  if (AppIconSettings.supported()) {
    appearanceRows.splice(2, 0, { key: 'app-icon', titleKey: 'settings_app_icon_title', detailKey: 'settings_app_icon_detail',
      leadingIcon: $r('sys.symbol.square_grid_2x2') })
  }
  return [
    {
      key: 'appearance',
      titleKey: '',
      rows: appearanceRows,
    },
    {
      key: 'reader',
      titleKey: 'settings_section_reader',
      rows: [
        { key: 'reader-presets', titleKey: 'reader_presets', detailKey: 'reader_preset_save',
          leadingIcon: $r('sys.symbol.slider_horizontal_2_square') },
        { key: 'page-mode', titleKey: 'settings_row_page_mode_title', detailKey: 'settings_row_page_mode_detail',
          leadingIcon: $r('sys.symbol.doc_text_on_doc_text') },
        { key: 'reading-direction', titleKey: 'settings_row_reading_direction_title', detailKey: 'settings_row_reading_direction_detail',
          leadingIcon: $r('sys.symbol.arrow_left_arrow_right') },
        { key: 'reader-spread-layout', titleKey: 'reader_spread_layout_title', detailKey: 'reader_spread_layout_detail',
          leadingIcon: $r('sys.symbol.rectangle_split_2x1') },
        { key: 'reader-display-effects', titleKey: 'reader_display_title', detailKey: 'reader_display_detail',
          leadingIcon: $r('sys.symbol.slider_horizontal_2_square') },
        { key: 'reader-background', titleKey: 'settings_row_reader_background_title', detailKey: 'settings_row_reader_background_detail',
          leadingIcon: $r('sys.symbol.paintpalette') },
        { key: 'reader-image-scaling', titleKey: 'reader_image_scaling_quality_title', detailKey: 'reader_image_scaling_quality_detail',
          leadingIcon: $r('sys.symbol.picture') },
        ...READER_INDICATOR_OPTIONS.map((option: ReaderIndicatorOption): SettingsRow => ({
          key: option.rowKey, titleKey: option.titleKey, detailKey: option.detailKey, leadingIcon: option.leadingIcon,
        })),
        { key: 'reader-screen-orientation', titleKey: 'reader_screen_orientation_title', detailKey: 'reader_screen_orientation_detail',
          leadingIcon: $r('sys.symbol.rectangle_rotate') },
        { key: 'reader-fullscreen', titleKey: 'reader_fullscreen_title', detailKey: 'reader_fullscreen_detail',
          leadingIcon: $r('sys.symbol.viewfinder_square') },
        { key: 'reader-page-animation', titleKey: 'reader_page_turn_animation_title', detailKey: 'reader_page_turn_animation_detail',
          leadingIcon: $r('sys.symbol.rectangle_on_rectangle') },
        { key: 'reader-double-tap-zoom', titleKey: 'reader_double_tap_zoom_title', detailKey: 'reader_double_tap_zoom_detail',
          leadingIcon: $r('sys.symbol.magnifyingglass') },
        { key: 'reader-double-tap-interval', titleKey: 'reader_double_tap_interval_title', detailKey: 'reader_double_tap_interval_detail',
          leadingIcon: $r('sys.symbol.timer') },
        { key: 'reader-image-long-press-menu', titleKey: 'reader_image_long_press_menu_title',
          detailKey: 'reader_image_long_press_menu_detail', leadingIcon: $r('sys.symbol.picture') },
        { key: 'reader-auto-page', titleKey: 'reader_auto_page_title', detailKey: 'reader_auto_page_detail',
          leadingIcon: $r('sys.symbol.clock') },
        { key: 'reader-preload-pages', titleKey: 'reader_preload_pages_title', detailKey: '',
          leadingIcon: $r('sys.symbol.doc_text_on_doc_text') },
        { key: 'reader-preload-wifi-only', titleKey: 'reader_preload_wifi_title', detailKey: 'reader_preload_wifi_detail',
          leadingIcon: $r('sys.symbol.wifi') },
        { key: 'reader-keep-screen-awake', titleKey: 'settings_row_reader_keep_screen_awake_title', detailKey: 'settings_row_reader_keep_screen_awake_detail',
          leadingIcon: $r('sys.symbol.sun_max') },
        { key: 'reader-tap-zone-preset', titleKey: 'settings_row_reader_tap_zone_preset_title', detailKey: 'settings_row_reader_tap_zone_preset_detail',
          leadingIcon: $r('sys.symbol.square_grid_2x2') },
        { key: 'reader-tap-zone-invert', titleKey: 'settings_row_reader_tap_zone_invert_title', detailKey: 'settings_row_reader_tap_zone_invert_detail',
          leadingIcon: $r('sys.symbol.arrow_left_arrow_right') },
        { key: 'reader_image_scale_type', titleKey: 'reader_image_scale_type', detailKey: 'settings_reader_group_layout',
          leadingIcon: $r('sys.symbol.arrow_outward_and_rectangle') },
        { key: 'reader_zoom_start', titleKey: 'reader_zoom_start', detailKey: 'settings_reader_group_layout',
          leadingIcon: $r('sys.symbol.viewfinder_square') },
        { key: 'reader-webtoon-width', titleKey: 'reader_webtoon_width', detailKey: 'reader_webtoon_settings' },
        { key: 'reader-webtoon-turn-distance', titleKey: 'reader_webtoon_turn_distance', detailKey: 'reader_webtoon_settings' },
        { key: 'reader-page-gap', titleKey: 'settings_row_reader_page_gap_title', detailKey: 'settings_row_reader_page_gap_detail',
          leadingIcon: $r('sys.symbol.arrowtriangle_2_inward_square') },
        { key: 'reader-continuous-page-gap', titleKey: 'settings_row_reader_continuous_page_gap_title', detailKey: 'settings_row_reader_continuous_page_gap_detail',
          leadingIcon: $r('sys.symbol.arrowtriangle_2_inward_square') },
        { key: 'reader-wide-image-mode', titleKey: 'settings_row_reader_wide_image_mode_title', detailKey: 'settings_row_reader_wide_image_mode_detail',
          leadingIcon: $r('sys.symbol.rectangle_portrait_rotate') },
        { key: 'reader-volume-key-navigation', titleKey: 'settings_row_reader_volume_key_navigation_title', detailKey: 'settings_row_reader_volume_key_navigation_detail',
          leadingIcon: $r('sys.symbol.speaker_wave_2') },
        { key: 'reader-volume-key-behavior', titleKey: 'settings_row_reader_volume_key_behavior_title', detailKey: 'settings_row_reader_volume_key_behavior_detail',
          leadingIcon: $r('sys.symbol.arrow_up_and_down_square_portrait') },
        { key: 'reader-eye-gaze-page-turn', titleKey: 'settings_row_reader_eye_gaze_page_turn_title', detailKey: 'settings_row_reader_eye_gaze_page_turn_detail',
          leadingIcon: $r('sys.symbol.eye') },
        { key: 'reader-smart-key', titleKey: 'settings_row_reader_smart_key_title', detailKey: 'settings_row_reader_smart_key_detail',
          leadingIcon: $r('sys.symbol.home_button') },
        { key: 'image-plugins', titleKey: 'image_plugins_title', detailKey: 'image_plugins_manage_hint',
          leadingIcon: $r('sys.symbol.puzzle') },
        { key: 'reader-trim-margins', titleKey: 'settings_row_reader_trim_page_margins_title', detailKey: 'settings_row_reader_trim_page_margins_detail',
          leadingIcon: $r('sys.symbol.crop') },
        { key: 'reader-crop-strength', titleKey: 'reader_crop_strength_title', detailKey: 'settings_row_reader_trim_page_margins_detail',
          leadingIcon: $r('sys.symbol.slider_horizontal_2_square') },
        { key: 'reader-super-resolution', titleKey: 'settings_reader_super_resolution', detailKey: 'settings_reader_super_resolution_models',
          leadingIcon: $r('sys.symbol.star') },
        { key: 'reader-super-resolution-model', titleKey: 'settings_reader_super_resolution_model', detailKey: 'settings_reader_super_resolution_models',
          leadingIcon: $r('sys.symbol.archivebox') },
        { key: 'reader-super-resolution-max-height', titleKey: 'settings_reader_super_resolution_max_height', detailKey: 'settings_reader_super_resolution_max_height_hint',
          leadingIcon: $r('sys.symbol.arrow_up_and_down_square_portrait') },
        { key: 'reader-super-resolution-input-percent', titleKey: 'settings_reader_super_resolution_input_percent', detailKey: 'settings_reader_super_resolution_input_percent_hint',
          leadingIcon: $r('sys.symbol.arrow_up_and_down_square_portrait') },
        { key: 'reader-images', titleKey: 'settings_reader_group_image_enhancement', detailKey: 'settings_row_reader_trim_page_margins_title',
          leadingIcon: $r('sys.symbol.picture') },
        { key: 'enhancement-models', titleKey: 'settings_reader_super_resolution_models', detailKey: 'settings_reader_super_resolution_model',
          leadingIcon: $r('sys.symbol.arrow_down_to_line') },
        { key: 'reader-reset-defaults', titleKey: 'settings_row_reader_reset_defaults_title', detailKey: 'settings_row_reader_reset_defaults_detail',
          leadingIcon: $r('sys.symbol.arrow_counterclockwise') },
      ],
    },
    {
      key: 'data',
      titleKey: 'settings_section_data',
      rows: [
        privateLibrarySetting('komga', 'settings_row_komga_title', 'settings_row_komga_detail'),
        privateLibrarySetting('kavita', 'settings_row_kavita_title', 'settings_row_kavita_detail'),
        privateLibrarySetting('suwayomi', 'route_suwayomi_title', 'settings_row_suwayomi_detail'),
        privateLibrarySetting('opds', 'settings_row_opds_title', 'settings_row_opds_detail'),
        privateLibrarySetting('webdav', 'settings_row_webdav_title', 'settings_row_webdav_detail'),
        { key: 'library-auto-update', titleKey: 'settings_row_library_auto_update_title', detailKey: 'settings_row_library_auto_update_detail',
          leadingIcon: $r('sys.symbol.arrow_clockwise') },
        { key: 'library-update-interval', titleKey: 'settings_row_library_update_interval_title', detailKey: 'settings_row_library_update_interval_detail',
          leadingIcon: $r('sys.symbol.clock') },
        { key: 'library-background-update', titleKey: 'automation_background_update', detailKey: 'automation_background_update',
          leadingIcon: $r('sys.symbol.arrow_counterclockwise_clock') },
        { key: 'library-update-notifications', titleKey: 'settings_row_library_update_notifications_title', detailKey: 'settings_row_library_update_notifications_detail',
          leadingIcon: $r('sys.symbol.bell') },
        { key: 'library-update-range', titleKey: 'automation_update_range', detailKey: 'automation_update_range',
          leadingIcon: $r('sys.symbol.square_grid_2x2') },
        { key: 'library-update-work-info', titleKey: 'automation_refresh_work_info', detailKey: 'automation_refresh_work_info_detail',
          leadingIcon: $r('sys.symbol.doc_plaintext') },
        { key: 'library-update-skip', titleKey: 'automation_update_skip', detailKey: 'automation_update_skip',
          leadingIcon: $r('sys.symbol.arrow_right_to_line') },
        { key: 'library-update-source-concurrency',
          titleKey: 'settings_row_library_update_source_concurrency_title',
          detailKey: 'settings_row_library_update_source_concurrency_detail',
          leadingIcon: $r('sys.symbol.slider_horizontal_2_square') },
        { key: 'library-update-wifi-only', titleKey: 'automation_update_wifi', detailKey: 'automation_update_wifi',
          leadingIcon: $r('sys.symbol.wifi') },
        { key: 'library-update-charging-only', titleKey: 'automation_update_charging', detailKey: 'automation_update_charging',
          leadingIcon: $r('sys.symbol.bolt') },
        { key: 'download-auto-new', titleKey: 'automation_download_new', detailKey: 'automation_download_new',
          leadingIcon: $r('sys.symbol.arrow_down_to_line') },
        { key: 'download-auto-unread', titleKey: 'automation_download_unread', detailKey: 'automation_download_unread',
          leadingIcon: $r('sys.symbol.book') },
        { key: 'download-auto-range', titleKey: 'automation_download_range', detailKey: 'automation_download_range',
          leadingIcon: $r('sys.symbol.square_grid_2x2') },
        { key: 'download-read-cleanup', titleKey: 'automation_read_cleanup', detailKey: 'automation_read_cleanup',
          leadingIcon: $r('sys.symbol.trash') },
        { key: 'download-cleanup-exclude', titleKey: 'automation_cleanup_exclude', detailKey: 'automation_cleanup_exclude',
          leadingIcon: $r('sys.symbol.folder') },
        { key: 'library-update', titleKey: 'settings_row_library_update_title', detailKey: 'settings_row_library_update_detail',
          leadingIcon: $r('sys.symbol.arrow_clockwise') },
        { key: 'library-layout-mode', titleKey: 'library_layout_title', detailKey: 'library_layout_description',
          leadingIcon: $r('sys.symbol.rectangle_grid_1x2') },
        { key: 'library-random-reading', titleKey: 'library_random_reading',
          detailKey: '', leadingIcon: $r('sys.symbol.shuffle') },
        { key: 'library-view-mode', titleKey: 'settings_row_library_view_mode_title', detailKey: 'settings_row_library_view_mode_detail',
          leadingIcon: $r('sys.symbol.square_grid_2x2') },
        { key: 'list-density', titleKey: 'settings_row_list_density_title', detailKey: 'settings_row_list_density_detail',
          leadingIcon: $r('sys.symbol.list_square') },
        { key: 'grid-spacing', titleKey: 'settings_row_grid_spacing_title', detailKey: 'settings_row_grid_spacing_detail',
          leadingIcon: $r('sys.symbol.arrowtriangle_2_inward_square') },
        { key: 'grid-column-width', titleKey: 'settings_column_width', detailKey: 'settings_column_width_hint',
          leadingIcon: $r('sys.symbol.rectangle_split_2x1') },
        { key: 'layout-motion', titleKey: 'settings_layout_motion', detailKey: 'settings_layout_motion_hint',
          leadingIcon: $r('sys.symbol.rectangle_on_rectangle') },
        { key: 'library-badges', titleKey: 'settings_row_library_badges_title', detailKey: 'settings_row_library_badges_detail',
          leadingIcon: $r('sys.symbol.label') },
        { key: 'library-chapter-count', titleKey: 'settings_row_library_chapter_count_title',
          detailKey: 'settings_row_library_chapter_count_detail',
          leadingIcon: $r('sys.symbol.list_number') },
        { key: 'library-categories', titleKey: 'settings_row_library_categories_title',
          detailKey: '', searchKey: 'settings_row_library_categories_detail', leadingIcon: $r('sys.symbol.list_bullet') },
        { key: 'library-independent-private-shelf', titleKey: 'settings_row_library_independent_private_shelf',
          detailKey: 'settings_row_library_independent_private_shelf_detail', leadingIcon: $r('sys.symbol.lock') },
        { key: 'library-uncategorized', titleKey: 'settings_row_library_uncategorized_title',
          detailKey: 'settings_row_library_uncategorized_detail',
          leadingIcon: $r('sys.symbol.folder') },
        // 顶部卡片开关和底部迷你栏三档独立保存。旧名称只用于搜索，避免在行内重复分组标题。
        { key: 'library-continue-reading-card', titleKey: 'settings_row_library_continue_reading_card_title',
          detailKey: '', searchKey: 'settings_resume_card_search', leadingIcon: $r('sys.symbol.bookmark') },
        { key: 'show-resume-mini-bar', titleKey: 'settings_show_resume_mini_bar',
          detailKey: '', searchKey: 'settings_resume_mini_bar_search', leadingIcon: $r('sys.symbol.book') },
        { key: 'local-library-refresh', titleKey: 'settings_row_local_library_refresh_title', detailKey: 'settings_row_local_library_refresh_detail',
          leadingIcon: $r('sys.symbol.folder') },
        { key: 'source-hide-in-library', titleKey: 'source_hide_in_library', detailKey: 'source_hide_in_library_hint',
          leadingIcon: $r('sys.symbol.eye_slash') },
        { key: 'source-auto-health', titleKey: 'source_health_auto', detailKey: 'source_health_auto_hint',
          leadingIcon: $r('sys.symbol.arrow_clockwise') },
        { key: 'source-health-interval', titleKey: 'source_health_auto_interval', detailKey: 'source_health_auto_interval',
          leadingIcon: $r('sys.symbol.clock') },
        { key: 'sources', titleKey: 'route_source_package_manager_title', detailKey: 'settings_row_sources_detail',
          leadingIcon: $r('sys.symbol.compass_circle') },
        { key: 'download-notifications', titleKey: 'settings_row_download_notifications_title', detailKey: 'settings_row_download_notifications_detail',
          leadingIcon: $r('sys.symbol.bell') },
        { key: 'download-system-notification-settings', titleKey: 'settings_download_system_notification_title',
          detailKey: 'settings_download_system_notification_detail',
          leadingIcon: $r('sys.symbol.gearshape') },
        { key: 'download-concurrency', titleKey: 'settings_row_download_concurrency_title', detailKey: 'settings_row_download_concurrency_detail',
          leadingIcon: $r('sys.symbol.arrow_down_to_line') },
        { key: 'download-page-concurrency', titleKey: 'settings_download_page_concurrency_title',
          detailKey: 'settings_download_page_concurrency_detail',
          leadingIcon: $r('sys.symbol.picture') },
        { key: 'download-wifi-only', titleKey: 'settings_row_download_wifi_only_title', detailKey: 'settings_row_download_wifi_only_detail',
          leadingIcon: $r('sys.symbol.wifi') },
        { key: 'download-save-as-cbz', titleKey: 'settings_row_download_cbz_title', detailKey: 'settings_row_download_cbz_detail',
          leadingIcon: $r('sys.symbol.archivebox') },
        { key: 'tracker-auto-sync', titleKey: 'settings_row_tracker_auto_sync_title', detailKey: 'settings_row_tracker_auto_sync_detail',
          leadingIcon: $r('sys.symbol.arrow_clockwise') },
        { key: 'tracker-update-strategy', titleKey: 'settings_row_tracker_update_strategy_title', detailKey: 'settings_row_tracker_update_strategy_detail',
          leadingIcon: $r('sys.symbol.clock') },
        { key: 'backup-create', titleKey: 'backup_task_create', detailKey: 'backup_task_create_hint' },
        { key: 'backup-restore', titleKey: 'backup_restore_from_file', detailKey: 'backup_task_restore_hint' },
        { key: 'backup-files', titleKey: 'backup_task_files', detailKey: '' },
        { key: 'backup-automatic', titleKey: 'backup_auto_heading', detailKey: 'backup_auto_description' },
        { key: 'backup-content', titleKey: 'backup_included_data', detailKey: 'backup_fixed_content_description' },
        { key: 'device-sync', titleKey: 'device_sync_title', detailKey: 'device_sync_entry_detail' },
        { key: 'device-sync-webdav', titleKey: 'device_sync_webdav', detailKey: 'device_sync_entry_detail' },
        { key: 'device-sync-huawei', titleKey: 'device_sync_cloud_title', detailKey: 'device_sync_entry_detail' },
        { key: 'image-cache', titleKey: 'settings_row_image_cache_title', detailKey: 'settings_row_image_cache_detail',
          leadingIcon: $r('sys.symbol.picture') },
        { key: 'content-cache', titleKey: 'cache_content_title', detailKey: '',
          leadingIcon: $r('sys.symbol.doc_plaintext') },
        { key: 'translation-cache', titleKey: 'cache_comic_translation', detailKey: '',
          leadingIcon: $r('sys.symbol.translate') },
        { key: 'cache-limit', titleKey: 'settings_row_cache_limit_title', detailKey: 'settings_row_cache_limit_detail',
          leadingIcon: $r('sys.symbol.externaldrive') },
        { key: 'cache-auto-clean', titleKey: 'settings_row_cache_auto_clean_title', detailKey: 'settings_row_cache_auto_clean_detail',
          leadingIcon: $r('sys.symbol.trash') },
      ],
    },
    {
      key: 'advanced', titleKey: 'settings_pane_advanced_title',
      rows: [
        { key: 'double-back-to-exit', titleKey: 'navigation_back_guard', detailKey: '',
          leadingIcon: $r('sys.symbol.arrow_left') },
        { key: 'continuation-enabled', titleKey: 'settings_continuation_enabled_title', detailKey: 'settings_continuation_enabled_detail',
          leadingIcon: $r('sys.symbol.link') },
        { key: 'continuation-auto-install-source', titleKey: 'settings_continuation_auto_install_title', detailKey: 'settings_continuation_auto_install_detail',
          leadingIcon: $r('sys.symbol.arrow_down_to_line') },
        { key: 'diagnostics', titleKey: 'diagnostics_title', detailKey: 'diagnostics_detail',
          leadingIcon: $r('sys.symbol.doc_plaintext') },
      ],
    },
    {
      key: 'translation', titleKey: 'comic_translation_settings_title',
      rows: [
        { key: 'llm-sources', titleKey: 'llm_sources_title', detailKey: '',
          leadingIcon: $r('sys.symbol.cloud') },
        { key: 'text-ai', titleKey: 'text_ai_title', detailKey: '', searchKey: 'text_ai_search',
          leadingIcon: $r('sys.symbol.AI') },
        { key: 'chapter-order', titleKey: 'chapter_order_settings_title', detailKey: '',
          leadingIcon: $r('sys.symbol.list_bullet') },
        { key: 'translation', titleKey: 'comic_translation_settings_title', detailKey: 'settings_pane_translation_detail',
          leadingIcon: $r('sys.symbol.translate') },
      ],
    },
    {
      key: 'about',
      titleKey: 'settings_section_about',
      rows: [
        { key: 'version', titleKey: 'settings_row_version_title', detailKey: 'settings_row_version_detail' },
        { key: 'app-release', titleKey: 'about_check_update', detailKey: 'about_update_hint' },
        { key: 'community-group', titleKey: 'about_community_group', detailKey: 'about_community_group_search_detail' },
      ],
    },
  ]
}

// Root symbols describe the destination. Generic settings gears belong to
// Advanced; translation config is a service, while Reader keeps its live actions.
// Keep adjacent icon backgrounds distinct across section boundaries.
function createSettingsRootSections(): SettingsPaneSection[] {
  return [
    {
      key: 'privacy',
      titleKey: 'settings_section_privacy',
      items: [
        {
          key: 'incognito',
          titleKey: 'settings_row_incognito_title',
          detailKey: 'settings_row_incognito_detail',
          icon: $r('sys.symbol.eye_slash'),
          color: ThemeConstants.STATUS_MUTED,
        },
      ],
    },
    {
      key: 'download-management',
      titleKey: '',
      items: [
        {
          key: 'download-management',
          titleKey: 'settings_row_downloads_title',
          detailKey: 'settings_row_downloads_detail',
          icon: $r('sys.symbol.arrow_down_to_line'),
          color: ThemeConstants.STATUS_SUCCESS,
        },
      ],
    },
    {
      key: 'primary',
      titleKey: '',
      items: [
        {
          key: 'appearance',
          titleKey: 'settings_pane_appearance_title',
          detailKey: 'settings_pane_appearance_detail',
          icon: $r('sys.symbol.paintpalette'),
          color: ThemeConstants.STATUS_INFO,
        },
        {
          key: 'library',
          titleKey: 'settings_pane_library_title',
          detailKey: 'settings_pane_library_detail',
          icon: $r('sys.symbol.square_grid_2x2'),
          color: ThemeConstants.SOURCE_KAVITA_COLOR,
        },
        {
          key: 'reader',
          titleKey: 'settings_pane_reader_title',
          detailKey: 'settings_pane_reader_detail',
          icon: $r('sys.symbol.doc_plaintext'),
          color: ThemeConstants.STATUS_SUCCESS,
        },
        {
          key: 'services',
          titleKey: 'settings_pane_services_title',
          detailKey: 'settings_pane_services_detail',
          icon: $r('sys.symbol.link'),
          color: ThemeConstants.SOURCE_OPDS_COLOR,
        },
      ],
    },
    {
      key: 'management',
      titleKey: '',
      items: [
        {
          key: 'downloads',
          titleKey: 'settings_pane_downloads_title',
          detailKey: 'settings_pane_downloads_detail',
          icon: $r('sys.symbol.arrow_down_to_line'),
          color: ThemeConstants.STATUS_INFO,
        },
        {
          key: 'tracking',
          titleKey: 'settings_pane_tracking_title',
          detailKey: 'settings_pane_tracking_detail',
          icon: $r('sys.symbol.checkmark_circle'),
          color: ThemeConstants.STATUS_WARNING,
        },
        {
          key: 'backup',
          titleKey: 'settings_pane_backup_title',
          detailKey: 'settings_pane_backup_detail',
          icon: $r('sys.symbol.arrow_clockwise'),
          color: ThemeConstants.SOURCE_WEBDAV_COLOR,
        },
        {
          key: 'storage',
          titleKey: 'settings_pane_storage_title',
          detailKey: 'settings_pane_storage_detail',
          icon: $r('sys.symbol.externaldrive'),
          color: ThemeConstants.SOURCE_LOCAL_COLOR,
        },
        {
          key: 'advanced', titleKey: 'settings_pane_advanced_title', detailKey: 'settings_pane_advanced_detail',
          icon: $r('sys.symbol.gearshape'), color: ThemeConstants.STATUS_MUTED,
        },
        {
          key: 'about',
          titleKey: 'settings_pane_about_title',
          detailKey: 'settings_pane_about_detail',
          icon: $r('sys.symbol.info_circle'),
          color: ThemeConstants.STATUS_INFO,
        },
      ],
    },
  ]
}

let settingsSectionsCache: SettingsSection[] | undefined = undefined
let settingsRootSectionsCache: SettingsPaneSection[] | undefined = undefined

class SettingsSectionFrameCallback extends FrameCallback {
  private readonly appendSection: () => void

  constructor(appendSection: () => void) {
    super()
    this.appendSection = appendSection
  }

  onFrame(_frameTimeInNano: number): void {
    this.appendSection()
  }

  onIdle(_timeLeftInNano: number): void {}
}

function settingsSections(): SettingsSection[] {
  if (settingsSectionsCache === undefined) settingsSectionsCache = createSettingsSections()
  return settingsSectionsCache
}

function settingsRootSections(): SettingsPaneSection[] {
  if (settingsRootSectionsCache === undefined) settingsRootSectionsCache = createSettingsRootSections()
  return settingsRootSectionsCache
}

function safeSettingsErrorCode(error: Error): string {
  return normalizeLibraryUpdateFailureCode(error.name) ?? 'unknown'
}

export function settingsPaneTitle(pane: SettingsPaneKey): string {
  if (pane === 'app-icon') return s('settings_app_icon_title')
  if (pane === 'grid-column-width') return s('settings_column_width')
  if (pane === 'advanced') return s('settings_pane_advanced_title')
  if (pane === 'translation') return s('comic_translation_settings_title')
  if (pane === 'llm-sources') return s('llm_sources_title')
  if (pane === 'text-ai') return s('text_ai_title')
  if (pane === 'chapter-order') return s('chapter_order_settings_title')
  if (pane === 'reader-presets') return s('reader_presets')
  if (pane === 'enhancement-models') return s('settings_reader_super_resolution_models')
  if (pane === 'diagnostics') return s('diagnostics_title')
  if (pane === 'appearance') {
    return s('settings_pane_appearance_title')
  }
  if (pane === 'library') {
    return s('settings_pane_library_title')
  }
  if (pane === 'reader') {
    return s('settings_pane_reader_title')
  }
  if (pane === 'services') {
    return s('settings_pane_services_title')
  }
  if (pane === 'downloads') {
    return s('settings_pane_downloads_title')
  }
  if (pane === 'tracking') {
    return s('settings_pane_tracking_title')
  }
  if (pane === 'backup') {
    return s('settings_pane_backup_title')
  }
  if (pane === 'storage') {
    return s('settings_pane_storage_title')
  }
  if (pane === 'about') {
    return s('settings_pane_about_title')
  }
  return s(MEMBERSHIP_ENABLED ? 'membership_tab_more' : 'tab_settings')
}

@ComponentV2
export struct SettingsPage {
  @Param active: boolean = true
  @Param rootNavigation: RootNavigationState = new RootNavigationState()
  private searchToClear?: string
  private rebuildingCoveredRoot: boolean = false
  private rootHeights = new Map<string, number>()
  private rootHeightWidth: number = -1
  @Local private rootSectionCount: number = SETTINGS_ROOT_QUICK_SECTION_COUNT
  private rootSectionFrame?: SettingsSectionFrameCallback
  @Event onOpenMembershipAccount: () => void = () => {}
  @Local private membershipSheet: KomaSheetPresentation = createKomaSheetPresentation()
  @Local private membershipNavigation: KomaModalNavigation = new KomaModalNavigation()
  @Local private membership: MembershipService = appMembership
  @Param scroller: Scroller = new Scroller()
  @Event onRootScroll: (offset: number, state: ScrollState) => void = (_offset: number, _state: ScrollState) => {}
  @Local private appearanceState: AppearanceState = connectAppearanceState()
  @Local private detailReadGripAvailable: boolean = false
  @Local private appIconState: AppIconState = connectAppIconState()
  @Event onLibraryPreferencesChanged: () => void = () => {}
  @Event onOpenSettingsPane: (pane: SettingsPaneKey, rowKey?: string) => void = (_pane: SettingsPaneKey, _rowKey?: string) => {}
  @Param searchTarget: string = ''
  @Param embeddedTracking: boolean = false
  @Param inModal: boolean = false
  @Provider('koma.modal.groupedCards') private modalGroupedCards: boolean = false
  @Local private settingsSafeArea: LayoutSafeAreaState = connectLayoutSafeArea()
  @Local private incognito: IncognitoState = connectIncognitoState()
  @Local private sourceBrowseState: SourceBrowseState = connectSourceBrowseState()
  @Local private continuationState: ContinuationState = connectContinuationState()
  private positionedSearchTarget: boolean = false
  private searchGroupRequested: boolean = false
  private searchGroupFrame?: SettingsSectionFrameCallback = undefined
  @Event onOpenKomgaSettings: () => void = () => {}
  @Event onOpenSuwayomiSettings: () => void = () => {}
  @Event onOpenKavitaSettings: () => void = () => {}
  @Event onOpenOpdsSettings: () => void = () => {}
  @Event onOpenWebDavSettings: () => void = () => {}
  @Event onOpenImagePlugins: (request: ImagePluginsRequest) => void = () => {}
  @Event onOpenSourcePackageManager: () => void = () => {}
  @Event onOpenLibraryCategories: () => void = () => {}
  @Event onOpenDownloads: () => void = () => {}
  @Event onOpenCollapsingCategoriesLab: () => void = () => {}
  @Event onOpenImportRequested: () => void = () => {}
  @Event onRefreshLocalFolders: () => Promise<LocalLibraryFolderRescanActionResult | undefined> =
    async () => undefined
  @Param preferencesRestoreRevision: number = 0
  @Event onLibraryChanged: () => void = () => {}
  @Param libraryStore?: LibraryStore = undefined
  @Param libraryPersistenceService?: LibraryStorePersistenceService = undefined
  @Param sourceRegistry?: SourceRuntimeRegistry = undefined
  @Param enhancementModelsRevision: number = 0
  @Event onEnhancementModelsChanged: () => void = () => {}
  private imagePreferencesMutation: number = 0
  private searchPreferencesLoaded: boolean = false
  @Event onModelPage: (page: ModelSourcesTitleAction) => void = () => {}
  @Event onClosePane: () => void = () => {}
  @Local private readerPreferences: ReaderPreferences = DEFAULT_READER_PREFERENCES
  @Local private readerPreferencesReady: boolean = false
  @Local private readerPreferencesLoadFailed: boolean = false
  @Param pane: SettingsPaneKey = 'root'
  @Param formTitleAction: FormTitleActionState = new FormTitleActionState()
  @Param modelSourcesTitleAction: ModelSourcesTitleAction = new ModelSourcesTitleAction()
  @Local private pageMode: ReaderPageMode = 'single_page'
  @Local private readingDirection: ReadingDirection = ReadingDirection.LEFT_TO_RIGHT
  @Local private readerSpreadLayoutMode: ReaderSpreadLayoutMode = 'joined'
  @Local private themeMode: ReaderThemeMode = 'system'
  @Local private accentPickerShown: boolean = false
  @Local private accentPickerSaving: boolean = false
  @Local private draftAccentColor: string = ''
  @Local private readerBackgroundMode: ReaderBackgroundMode = 'black'
  @Local private readerImageScalingQuality: ReaderImageScalingQuality = 'medium'
  @Local private readerDisplaySheetShown: boolean = false
  @Local private readerIndicators: ReaderIndicatorValues = readerIndicatorValues(DEFAULT_READER_PREFERENCES)
  @Local private readerFullscreen: boolean = true
  @Local private readerPageTurnAnimation: boolean = true
  @Local private readerDoubleTapZoomEnabled: boolean = true
  @Local private readerImageLongPressMenuEnabled: boolean = true
  @Local private readerDoubleTapIntervalMs: number = DEFAULT_READER_PREFERENCES.doubleTapIntervalMs
  @Local private readerAutoPageSeconds: number = DEFAULT_READER_PREFERENCES.autoPageSeconds
  @Local private readerPreloadPages: number = DEFAULT_READER_PREFERENCES.preloadPages
  @Local private readerPreloadWifiOnly: boolean = false
  @Local private showReaderProgressControls: boolean = true
  @Local private keepReaderScreenAwake: boolean = true
  @Local private readerTapZonePreset: ReaderTapZonePreset = 'edge'
  @Local private readerTapZoneInvert: ReaderTapZoneInvert = 'none'
  @Local private readerPageGapMode: ReaderPageGapMode = 'normal'
  @Local private readerWideImageMode: ReaderWideImageMode = 'keep_single'
  @Local private readerVolumeKeyNavigationEnabled: boolean = false
  @Local private readerEyeGazePageTurnEnabled: boolean = false
  @Local private readerSmartKeyEnabled: boolean = true
  @Local private readerSmartKeyAvailable: boolean = false
  @Local private readerVolumeKeyBehavior: ReaderVolumeKeyBehavior = 'up_previous_down_next'
  @Local private language: LanguageState = connectLanguageState()
  @Local private readerModeState: ReaderModeState = connectReaderModeState()
  @Local private versionDetail: string = ''
  @Local private versionLoadFailed: boolean = false
  @Local private imageCacheStats?: ReaderRemoteImageCacheStats = undefined
  @Local private imageCacheState: string = 'unavailable'
  @Local private imageCacheMaxBytes: number = DEFAULT_READER_REMOTE_IMAGE_CACHE_PREFERENCES.maxBytes
  @Local private imageCacheAutoCleanEnabled: boolean = DEFAULT_READER_REMOTE_IMAGE_CACHE_PREFERENCES.autoCleanEnabled
  private manualLibraryUpdatePending: boolean = false
  private libraryUpdatePreferencesEpoch: number = 0
  @Local private libraryUpdateState: LibraryUpdateState = connectLibraryUpdateState()
  @Local private libraryUpdateSummary?: LibraryUpdateTotals = undefined
  @Local private libraryUpdateJobSnapshot?: LibraryUpdateJobStatus = undefined
  @Local private automationPolicy: LibraryAutomationPreferences = defaultLibraryAutomationPreferences()
  @Local private libraryUpdatePreferences: LibraryUpdatePreferences = DEFAULT_LIBRARY_UPDATE_PREFERENCES
  @Local private libraryUpdateNotificationStatus: LibraryUpdateNotificationStatus = 'unavailable'
  @Local private localLibraryRefreshBusy: boolean = false
  @Local private localLibraryRefreshSummary?: LocalLibraryRefreshSummary = undefined
  @Local private settingsSearchText: string = ''
  @Local private downloadSourceConcurrencyLimit: number =
    DEFAULT_OFFLINE_DOWNLOAD_QUEUE_PREFERENCES.foregroundConcurrencyLimit
  @Local private downloadSourceConcurrencyPending: number | undefined = undefined
  private downloadSourceConcurrencyEpoch: number = 0
  @Local private downloadPageConcurrency: number = DEFAULT_DOWNLOAD_PAGE_CONCURRENCY
  private downloadPageConcurrencyEpoch: number = 0
  @Local private downloadWifiOnly: boolean = false
  @Local private downloadNotificationStatus: OfflineDownloadNotificationStatus = 'unavailable'
  @Local private downloadSaveAsCbz: boolean = true
  private downloadCbzSettingEpoch: number = 0
  @Local private downloadNotificationsEnabled: boolean = true
  private downloadNotificationRefreshEpoch: number = 0
  private libraryFilterMutationRevision: number = 0
  private libraryFilterLoadEpoch: number = 0
  @Local private libraryViewMode: LibraryViewMode = 'grid'
  @Local private libraryLayoutMode: LibraryLayoutMode = DEFAULT_LIBRARY_FILTER_PREFERENCES.layoutMode
  @Local private libraryListDensity: LibraryListDensity = 'standard'
  @Local private libraryGridSpacing: LibraryGridSpacing = 'standard'
  @Local private libraryLayoutMotion: LibraryLayoutMotion = 'staggered'
  @Local private showLibraryBadges: boolean = DEFAULT_LIBRARY_FILTER_PREFERENCES.showBadges
  @Local private showLibraryChapterCount: boolean = false
  @Local private showLibraryUncategorized: boolean = DEFAULT_LIBRARY_FILTER_PREFERENCES.showUncategorized
  @Local private independentPrivateShelf: boolean = DEFAULT_LIBRARY_FILTER_PREFERENCES.independentPrivateShelf
  @Local private randomReadingMode: RandomReadingMode = DEFAULT_LIBRARY_FILTER_PREFERENCES.randomReadingMode
  @Local private showLibraryContinueReadingCard: boolean = true
  @Local private trackerAutoSyncEnabled: boolean = DEFAULT_TRACKER_PREFERENCES.autoSyncEnabled
  @Local private trackerUpdateStrategy: TrackerUpdateStrategy = DEFAULT_TRACKER_PREFERENCES.updateStrategy

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  private preferencesStore(): ReaderPreferencesStore {
    return new ReaderPreferencesStore(this.context())
  }

  private appearancePreferencesStore(): AppearancePreferencesStore {
    return new AppearancePreferencesStore(this.context())
  }

  private incognitoPreferencesStore(): IncognitoPreferencesStore {
    return new IncognitoPreferencesStore(this.context())
  }

  private libraryUpdatePreferencesStore(): LibraryUpdatePreferencesStore {
    return new LibraryUpdatePreferencesStore(this.context())
  }

  private offlineDownloadQueueStore(): OfflineDownloadQueueStore {
    const context = this.context()
    return new OfflineDownloadQueueStore(komaContentStorageBase(context), komaRuntimeStorageKey(context))
  }

  private libraryFilterStore(): LibraryFilterStore {
    return new LibraryFilterStore(this.context())
  }

  private trackerPreferencesStore(): TrackerPreferencesStore {
    return new TrackerPreferencesStore(this.context())
  }

  private t(name: string): string {
    const token = `${this.language.mode}:${this.language.effectiveLocale}`
    if (token === '__koma_missing_locale__') {
      return name
    }
    return AppStrings.get(name)
  }

  private rowTitle(row: SettingsRow): string {
    return this.t(row.titleKey)
  }

  private rowBaseDetail(row: SettingsRow): string {
    return row.detailKey.length > 0 ? this.t(row.detailKey) : ''
  }

  private libraryViewModeLabel(viewMode: LibraryViewMode): string {
    return this.t(libraryViewModeLabelKey(viewMode))
  }

  private libraryListDensityLabel(listDensity: LibraryListDensity): string {
    if (listDensity === 'compact') {
      return this.t('library_list_density_compact')
    }
    if (listDensity === 'comfortable') {
      return this.t('library_list_density_comfortable')
    }
    return this.t('common_standard')
  }

  private sectionTitle(section: SettingsSection): string {
    return this.t(section.titleKey)
  }

  private paneItemTitle(item: SettingsPaneItem): string {
    return this.t(item.titleKey)
  }

  private paneItemDetail(item: SettingsPaneItem): string {
    return this.t(item.detailKey)
  }

  private rowDetail(row: SettingsRow, baseDetail?: string): string {
    if (row.key === 'reader-presets') return readerPresetCount.label()
    if (row.key === 'reader-display-effects') return ''
    if (row.key === 'page-mode') {
      return getReaderPageModeLabel(this.horizontalPageMode())
    }
    if (row.key === 'reader-screen-orientation') {
      return getReaderScreenOrientationLabel(this.readerPreferences.screenOrientation)
    }
    if (row.key === 'reading-direction') {
      return s(readerControlDirectionLabelKey(readerControlDirection({ pageMode: this.pageMode, readingDirection: this.readingDirection })))
    }
    if (row.key === 'reader-spread-layout') {
      return this.readerSpreadLayoutMode === 'split'
        ? this.t('reader_spread_layout_split')
        : this.t('reader_spread_layout_joined')
    }
    if (row.key === 'theme') {
      return getReaderThemeModeLabel(this.themeMode)
    }
    if (row.key === 'theme-color') {
      return getAppearanceAccentColorLabel(this.appearanceState.accentColor)
    }
    if (row.key === 'detail-transition') return this.detailTransitionModeLabel(this.appearanceState.detailTransitionMode)
    if (row.key === 'animation-speed') return s(ANIMATION_SPEED_LABELS[this.appearanceState.animationSpeed])
    if (row.key === 'material-level') return s(MATERIAL_LEVEL_LABELS[this.appearanceState.materialLevel])
    if (row.key === 'detail-entry-mode') return this.detailEntryModeLabel(this.appearanceState.detailEntryMode)
    if (row.key === 'detail-read-style') return s(DETAIL_READ_STYLE_LABELS[this.appearanceState.detailReadStyle])
    if (row.key === 'detail-read-position') return s(MANGA_DETAIL_READ_POSITION_LABELS[this.effectiveDetailReadPosition()])
    if (row.key === 'auto-hide-bottom-bar') return s(BOTTOM_BAR_DISPLAY_LABELS[this.appearanceState.bottomBarDisplayMode])
    if (row.key === 'library-random-reading') return s(this.randomReadingMode === 'off' ? 'common_off' :
      this.randomReadingMode === 'detail' ? 'library_random_detail' : 'library_random_direct')
    if (row.key === 'show-resume-mini-bar') return s(RESUME_MINI_BAR_LABELS[this.appearanceState.resumeMiniBarMode])
    if (row.key === 'language') {
      return LanguageSettings.label(this.language.mode)
    }
    if (row.key === 'reader-background') {
      return getReaderBackgroundModeLabel(this.readerBackgroundMode)
    }
    if (row.key === 'reader-image-scaling') {
      return this.readerImageScalingQuality === 'low'
        ? this.t('reader_image_scaling_quality_low')
        : (this.readerImageScalingQuality === 'high' ? this.t('reader_image_scaling_quality_high') : this.t('reader_image_scaling_quality_medium'))
    }
    const indicator = READER_INDICATOR_OPTIONS.find((option: ReaderIndicatorOption): boolean => option.rowKey === row.key)
    if (indicator !== undefined) {
      return indicator.read(this.readerIndicators) ? this.t('common_on') : this.t('common_off')
    }
    if (row.key === 'reader-fullscreen') {
      return this.readerFullscreen ? this.t('common_on') : this.t('common_off')
    }
    if (row.key === 'reader-page-animation') {
      return this.readerPageTurnAnimation ? this.t('common_on') : this.t('common_off')
    }
    if (row.key === 'reader-double-tap-zoom') return this.readerDoubleTapZoomEnabled ? this.t('common_on') : this.t('common_off')
    if (row.key === 'reader-image-long-press-menu') return this.readerImageLongPressMenuEnabled ? this.t('common_on') : this.t('common_off')
    if (row.key === 'reader-double-tap-interval') return `${this.readerDoubleTapIntervalMs} ms`
    if (row.key === 'reader-auto-page') {
      return `${this.readerAutoPageSeconds}s`
    }
    if (row.key === 'reader-progress') {
      return getReaderProgressControlsLabel(this.showReaderProgressControls)
    }
    if (row.key === 'reader-keep-screen-awake') {
      return getReaderKeepScreenAwakeLabel(this.keepReaderScreenAwake)
    }
    if (row.key === 'reader-tap-zone-preset') {
      return getReaderTapZonePresetLabel(this.readerTapZonePreset)
    }
    if (row.key === 'reader-tap-zone-invert') {
      return getReaderTapZoneInvertLabel(this.readerTapZoneInvert)
    }
    if (row.key === 'reader-continuous-page-gap') {
      return getReaderContinuousPageGapModeLabel(this.readerPreferences.continuousPageGapMode)
    }
    if (row.key === 'reader-page-gap') {
      return getReaderPageGapModeLabel(this.readerPageGapMode)
    }
    if (row.key === 'reader-wide-image-mode') {
      return getReaderWideImageModeLabel(this.readerWideImageMode)
    }
    if (row.key === 'reader-volume-key-navigation') {
      return getReaderVolumeKeyNavigationLabel(this.readerVolumeKeyNavigationEnabled)
    }
    if (row.key === 'reader-eye-gaze-page-turn') {
      return getReaderVolumeKeyNavigationLabel(this.readerEyeGazePageTurnEnabled)
    }
    if (row.key === 'reader-volume-key-behavior') {
      return getReaderVolumeKeyBehaviorLabel(this.readerVolumeKeyBehavior)
    }
    if (row.key === 'download-wifi-only') {
      return this.downloadWifiOnly ? this.t('common_on') : this.t('common_off')
    }
    if (row.key === 'version') {
      return this.versionDetail.length > 0
        ? this.versionDetail
        : (this.versionLoadFailed ? this.t('settings_version_dev') : '')
    }
    if (row.key === 'sources') {
      // Count the same installed entries, including disabled sources, without
      // resolving and checking every package icon while laying out this row.
      const count = appSourceRuntimeRegistry.count()
      return count > 0 ? this.t('settings_sources_installed_count').replace('%s', `${count}`) : this.t('settings_sources_none')
    }
    if (row.key === 'image-cache') {
      return this.imageCacheDetailText()
    }
    if (row.key === 'cache-limit') {
      return formatReaderRemoteImageCacheSize(this.imageCacheMaxBytes)
    }
    if (row.key === 'cache-auto-clean') {
      return this.imageCacheAutoCleanEnabled ? this.t('common_on') : this.t('common_off')
    }
    if (row.key === 'library-auto-update') {
      return getLibraryUpdateAutoCheckLabel(this.libraryUpdatePreferences)
    }
    if (row.key === 'library-update-interval') {
      return this.settingRequiresPro(row.key) ? getLibraryUpdateIntervalLabel(this.libraryUpdatePreferences.intervalHours) :
        getLibraryUpdateAutoCheckLabel(this.libraryUpdatePreferences)
    }
    if (row.key === 'source-health-interval') return this.sourceHealthIntervalLabel(this.sourceBrowseState.autoHealthIntervalMinutes)
    if (row.key === 'library-update-notifications') {
      return getLibraryUpdateNotificationStatusLabel(this.libraryUpdateNotificationStatus)
    }
    if (row.key === 'library-update') {
      if (this.libraryUpdateState.busy) {
        return this.t('common_checking')
      }
      const checkedAt = this.getEffectiveLibraryUpdateSummary()?.checkedAt ??
        this.libraryUpdatePreferences.lastCheckedAt
      if (checkedAt === undefined) {
        return this.t('library_update_not_checked')
      }
      return `${this.t('common_last_checked')} ${this.formatTimestamp(checkedAt).slice(-5)}`
    }
    if (row.key === 'library-view-mode') {
      return this.libraryViewModeLabel(this.libraryViewMode)
    }
    if (row.key === 'library-layout-mode') return this.t(libraryLayoutModeLabelKey(this.libraryLayoutMode))
    if (row.key === 'list-density') {
      return this.libraryListDensityLabel(this.libraryListDensity)
    }
    if (row.key === 'grid-spacing') {
      return this.libraryListDensityLabel(this.libraryGridSpacing)
    }
    if (row.key === 'layout-motion') {
      if (this.libraryLayoutMotion === 'off') return this.t('common_off')
      return this.t(this.libraryLayoutMotion === 'synchronized' ? 'settings_motion_synchronized' : 'settings_motion_staggered')
    }
    if (row.key === 'local-library-refresh') {
      if (this.localLibraryRefreshBusy) {
        return this.t('common_checking')
      }
      return formatLocalLibraryRefreshSummary(this.localLibraryRefreshSummary)
    }
    if (row.key === 'tracker-auto-sync') {
      return this.trackerAutoSyncEnabled ? this.t('common_on') : this.t('common_off')
    }
    if (row.key === 'tracker-update-strategy') {
      return getTrackerUpdateStrategyLabel(this.trackerUpdateStrategy)
    }
    return baseDetail ?? this.rowBaseDetail(row)
  }

  private rowDetailMaxLines(row: SettingsRow): number {
    if (row.key === 'library-update' ||
      row.key === 'library-update-interval' ||
      row.key === 'local-library-refresh') {
      return 2
    }
    return 1
  }

  private paneSections(): SettingsSection[] {
    return this.paneSectionsFor(this.pane, false)
  }

  private paneSectionsFor(pane: SettingsPaneKey, forSearch: boolean = true): SettingsSection[] {
    if (pane === 'appearance') {
      return [
        { key: 'appearance-theme-language', titleKey: 'appearance_group_theme_language',
          rows: this.rowsByKeys(['theme', 'theme-color', 'app-icon', 'language']) },
        { key: 'appearance-interface', titleKey: 'appearance_group_interface',
          rows: this.rowsByKeys(['animation-speed', 'material-level', 'auto-hide-bottom-bar']) },
        { key: 'appearance-detail', titleKey: 'appearance_group_detail',
          rows: this.rowsByKeys(['detail-read-style', 'detail-read-opacity', 'detail-read-position', 'detail-transition', 'detail-entry-mode']) },
      ]
    }
    if (pane === 'library') {
      return [
        { key: 'library-organization', titleKey: 'library_action_categories',
          rows: this.rowsByKeys(['library-categories', 'library-independent-private-shelf', 'library-uncategorized']) },
        { key: 'library-resume', titleKey: 'library_continue_reading',
          rows: this.rowsByKeys(['library-continue-reading-card', 'show-resume-mini-bar']) },
        { key: 'library-card-layout', titleKey: 'settings_section_card_layout',
          rows: this.rowsByKeys(['library-layout-mode', 'library-view-mode', 'list-density', 'grid-spacing',
            'grid-column-width', 'layout-motion', 'library-random-reading']) },
        { key: 'library-card-info', titleKey: 'settings_section_card_info',
          rows: this.rowsByKeys(['library-badges', 'library-chapter-count']) },
        {
          key: 'library-automatic-updates',
          titleKey: 'settings_row_library_auto_update_title',
          rows: this.rowsByKeys([
            'library-auto-update',
            'library-update-interval',
            'library-background-update',
            'library-update-wifi-only',
            'library-update-charging-only',
          ]),
        },
        {
          key: 'library-updates',
          titleKey: 'settings_section_library_updates',
          rows: this.rowsByKeys([
            'library-update-notifications',
            'library-update-range',
            'library-update-work-info',
            'library-update-skip',
            'library-update-source-concurrency',
          ]),
        },
        {
          key: 'library-maintenance',
          titleKey: 'settings_section_library_maintenance',
          rows: this.rowsByKeys(['library-update', 'local-library-refresh']),
        },
      ]
    }
    if (pane === 'reader') {
      const groups: SettingsSection[] = [
        { key: 'reader-layout', titleKey: 'settings_reader_group_layout', rows: this.rowsByKeys([
          'reader-presets', 'page-mode', 'reading-direction', 'reader-spread-layout', 'reader-page-animation', 'reader-wide-image-mode', 'reader_image_scale_type', 'reader_zoom_start', 'reader-page-gap']) },
        { key: 'reader-webtoon', titleKey: 'reader_webtoon_settings', rows: this.rowsByKeys([
          'reader-webtoon-width', 'reader-webtoon-turn-distance', 'reader-continuous-page-gap']) },
        { key: 'reader-display', titleKey: 'settings_reader_group_display', rows: this.rowsByKeys([
          'reader-display-effects', 'reader-background', 'reader-image-scaling', 'reader-screen-orientation', 'reader-fullscreen', 'reader-keep-screen-awake']) },
        { key: 'reader-indicators', titleKey: READER_INDICATOR_GROUP_TITLE, rows: this.rowsByKeys(
          READER_INDICATOR_OPTIONS.map((option: ReaderIndicatorOption): string => option.rowKey)) },
        { key: 'reader-images', titleKey: 'settings_reader_group_image_enhancement', rows: this.rowsByKeys(['image-plugins', 'reader-trim-margins', 'reader-crop-strength', 'reader-images', 'reader-super-resolution', 'reader-super-resolution-model', 'reader-super-resolution-max-height', 'reader-super-resolution-input-percent', 'enhancement-models']) },
        { key: 'reader-operation', titleKey: 'settings_reader_group_navigation', rows: this.rowsByKeys([
          'reader-tap-zone-preset', 'reader-tap-zone-invert', 'reader-double-tap-zoom', 'reader-double-tap-interval',
          'reader-image-long-press-menu', 'reader-auto-page', 'reader-eye-gaze-page-turn', 'reader-volume-key-navigation', 'reader-volume-key-behavior', 'reader-smart-key']) },
        { key: 'reader-loading', titleKey: 'settings_reader_group_loading', rows: this.rowsByKeys(['reader-preload-pages', 'reader-preload-wifi-only']) },
        { key: 'reader-defaults', titleKey: 'settings_reader_group_defaults', rows: this.rowsByKeys(['reader-reset-defaults']) },
      ]
      if (!forSearch || !this.isReaderWebtoonLayout()) return groups
      return groups.map((section: SettingsSection): SettingsSection => ({ key: section.key, titleKey: section.titleKey,
        rows: section.rows.filter((row: SettingsRow): boolean => !READER_PAGED_ROW_KEYS.includes(row.key)) }))
    }
    if (pane === 'advanced') {
      return [
        {
          key: 'advanced',
          titleKey: 'settings_pane_advanced_title',
          rows: this.rowsByKeys(['double-back-to-exit', 'diagnostics']),
        },
        {
          key: 'continuation',
          titleKey: 'settings_section_continuation',
          rows: this.rowsByKeys(['continuation-enabled', 'continuation-auto-install-source']),
        },
      ]
    }
    if (pane === 'translation') return this.sectionsByKeys([pane])
    if (pane === 'services') {
      return [
        {
          key: 'private-libraries',
          titleKey: 'settings_section_private_libraries',
          rows: this.rowsByKeys(['komga', 'kavita', 'suwayomi', 'opds', 'webdav']),
        },
        {
          key: 'sources',
          titleKey: 'settings_section_sources',
          rows: this.rowsByKeys(['source-hide-in-library', 'source-auto-health', 'source-health-interval', 'sources']),
        },
        {
          key: 'translation',
          titleKey: 'text_ai_section',
          rows: this.rowsByKeys(['llm-sources', 'text-ai', 'chapter-order', 'translation']),
        },
      ]
    }
    if (pane === 'downloads') {
      return [
        {
          key: 'downloads',
          titleKey: 'settings_section_downloads',
          rows: this.rowsByKeys([
            'download-notifications',
            'download-system-notification-settings',
            'download-concurrency',
            'download-page-concurrency',
            'download-wifi-only',
            'download-save-as-cbz',
          ]),
        },
        { key: 'automatic-downloads', titleKey: 'automation_download_group', rows: this.rowsByKeys([
          'download-auto-new', 'download-auto-unread', 'download-auto-range']) },
        { key: 'read-download-cleanup', titleKey: 'automation_cleanup_group', rows: this.rowsByKeys([
          'download-read-cleanup', 'download-cleanup-exclude']) },
      ]
    }
    if (pane === 'tracking') {
      return [
        {
          key: 'tracking',
          titleKey: 'settings_section_tracking',
          rows: this.rowsByKeys([
            'tracker-auto-sync',
            'tracker-update-strategy',
          ]),
        },
      ]
    }
    if (pane === 'backup') {
      return [
        {
          key: 'backup',
          titleKey: 'settings_section_backup',
          rows: this.rowsByKeys([
            'backup-create', 'backup-restore', 'backup-files', 'backup-automatic', 'backup-content', 'device-sync', 'device-sync-webdav',
            ...(appHuaweiCloudSync.view.available ? ['device-sync-huawei'] : []),
          ]),
        },
      ]
    }
    if (pane === 'storage') {
      return [
        {
          key: 'storage',
          titleKey: 'settings_section_storage',
          rows: this.rowsByKeys([
            'image-cache',
            'content-cache',
            'translation-cache',
          ]),
        },
        {
          key: 'cache-settings',
          titleKey: 'settings_section_cache_settings',
          rows: this.rowsByKeys([
            'cache-limit',
            'cache-auto-clean',
          ]),
        },
      ]
    }
    if (pane === 'about') {
      return this.sectionsByKeys(['about'])
    }
    return []
  }

  private searchablePanes(): SettingsPaneKey[] {
    // Translation is indexed once at its visible Services location. Its config
    // pane remains the same route/owner and is not a second root destination.
    return ['appearance', 'library', 'reader', 'services', 'downloads', 'tracking', 'backup', 'storage', 'advanced', 'about']
  }

  @Computed
  private get normalizedSettingsSearchText(): string {
    return this.settingsSearchText.trim().toLowerCase()
  }

  @Computed
  private get settingsSearchActive(): boolean {
    return this.pane === 'root' && this.normalizedSettingsSearchText.length > 0
  }

  private horizontalPageMode(): ReaderPageMode {
    if (this.isReaderWebtoonLayout()) return 'single_page'
    return this.pageMode === 'double_page' || this.pageMode === 'auto_page' ? this.pageMode : 'single_page'
  }

  private isReaderWebtoonLayout(): boolean {
    return this.pageMode === 'continuous_scroll' || this.pageMode === 'horizontal_continuous_scroll' ||
      (this.readingDirection === ReadingDirection.WEBTOON && this.pageMode !== 'vertical_page')
  }

  // Preferences arrive independently. A changed value should not rebuild
  // all the sections and localized titles. An empty search needs neither.
  @Computed
  private get settingsSearchRows(): SettingsSearchEntry[] {
    if (!this.settingsSearchActive) return []
    const entries: SettingsSearchEntry[] = []
    for (const pane of this.searchablePanes()) {
      for (const section of this.paneSectionsFor(pane)) {
        for (const row of section.rows) {
          const detail = this.rowBaseDetail(row)
          const aliases = row.searchKey ? this.t(row.searchKey) + ' ' : ''
          entries.push({ pane, section, row, searchText: `${aliases}${this.rowTitle(row)} ${detail}`, detail })
        }
      }
    }
    return entries
  }

  @Computed
  private get settingsSearchResults(): SettingsSearchResult[] {
    const query = this.normalizedSettingsSearchText
    if (query.length === 0) {
      return []
    }
    const results: SettingsSearchResult[] = []
    settingsRootSections().forEach((section: SettingsPaneSection) => {
      section.items.forEach((item: SettingsPaneItem) => {
        if (!this.paneItemTitle(item).toLowerCase().includes(query) &&
          (item.key !== 'download-management' || !this.paneItemDetail(item).toLowerCase().includes(query))) return
        if (item.key === 'download-management') {
          results.push({ key: 'download-management', pane: 'root', sectionTitle: '',
            row: { key: 'download-management', titleKey: item.titleKey, detailKey: item.detailKey } })
        } else {
          results.push({ key: `category:${item.key}`, pane: item.key, sectionTitle: '',
            row: { key: 'settings-category', titleKey: item.titleKey, detailKey: item.detailKey } })
        }
      })
    })
    // Some details (notably the installed source count) are not observable.
    // Read the value on each query and keep the original phrase boundaries.
    for (const entry of this.settingsSearchRows) {
      const current = this.rowDetail(entry.row, entry.detail)
      if (!`${entry.searchText} ${current}`.toLowerCase().includes(query)) continue
      results.push({
        key: `${entry.pane}:${entry.section.key}:${entry.row.key}`,
        pane: entry.pane,
        sectionTitle: this.sectionTitle(entry.section),
        row: entry.row,
      })
    }
    return results
  }

  private paneTitle(pane: SettingsPaneKey): string {
    return this.t(pane === 'advanced' ? 'settings_pane_advanced_title' :
      pane === 'translation' ? 'comic_translation_settings_title' :
      pane === 'reader-presets' ? 'reader_presets' :
      pane === 'enhancement-models' ? 'settings_reader_super_resolution_models' :
      pane === 'diagnostics' ? 'diagnostics_title' : 'settings_pane_' + pane + '_title')
  }

  private searchResultSubtitle(result: SettingsSearchResult): string {
    // A switch already communicates its state visually.  Repeating “on/off”
    // in search results creates noisy, contradictory-looking settings rows.
    // Keep the result's location so the row can be found, but never turn a
    // current value into an explanatory subtitle here.
    if (result.row.key === 'device-sync-webdav' || result.row.key === 'device-sync-huawei') {
      return this.paneTitle('backup') + ' · ' + this.t('device_sync_title')
    }
    const pane = this.paneTitle(result.pane)
    const section = result.sectionTitle
    if (result.row.key === 'webdav' && section.length > 0 && section !== pane) return pane + ' · ' + section
    return section.length === 0 || pane === section ? pane : `${pane} / ${section}`
  }

  private sectionsByKeys(keys: string[]): SettingsSection[] {
    return settingsSections().filter((section: SettingsSection): boolean => keys.includes(section.key))
  }

  private rowsByKeys(keys: string[]): SettingsRow[] {
    const rows: SettingsRow[] = []
    settingsSections().forEach((section: SettingsSection) => {
      section.rows.forEach((row: SettingsRow) => {
        if (keys.includes(row.key) &&
          (row.key !== 'local-library-refresh' || canRescanLocalLibraryFolder()) &&
          (row.key !== 'reader-smart-key' || this.readerSmartKeyAvailable)) {
          rows.push(row)
        }
      })
    })
    return rows
  }

  private formatTimestamp(value: number): string {
    return formatLibraryUpdateTimestamp(value)
  }

  private getEffectiveLibraryUpdateSummary(): LibraryUpdateTotals | undefined {
    if (this.isLibraryUpdateSummaryStaleAfterFailure(this.libraryUpdateSummary) ||
      this.isLibraryUpdateSummaryBlockedByJob(this.libraryUpdateSummary, this.libraryUpdateJobSnapshot)) {
      return undefined
    }
    return this.libraryUpdateSummary
  }

  private isFailureLibraryUpdateJobSnapshot(snapshot: LibraryUpdateJobStatus | undefined): boolean {
    return snapshot !== undefined && (snapshot.state === 'failed' || snapshot.state === 'backed-off')
  }

  private isLibraryUpdateSummaryBlockedByJob(
    summary: LibraryUpdateTotals | undefined,
    snapshot: LibraryUpdateJobStatus | undefined,
  ): boolean {
    if (!this.isFailureLibraryUpdateJobSnapshot(snapshot)) {
      return false
    }
    if (summary === undefined) {
      return true
    }
    return (snapshot as LibraryUpdateJobStatus).updatedAt > summary.checkedAt
  }

  private effectiveLibraryUpdateSummary(
    summary: LibraryUpdateTotals | undefined,
    snapshot: LibraryUpdateJobStatus | undefined,
  ): LibraryUpdateTotals | undefined {
    if (this.isLibraryUpdateSummaryStaleAfterFailure(summary) ||
      this.isLibraryUpdateSummaryBlockedByJob(summary, snapshot)) {
      return undefined
    }
    return summary
  }

  private isLibraryUpdateSummaryStaleAfterFailure(summary: LibraryUpdateTotals | undefined): boolean {
    if (summary === undefined ||
      this.libraryUpdatePreferences.lastCheckedAt === undefined ||
      this.libraryUpdatePreferences.lastFailureCode === undefined ||
      normalizeLibraryUpdateFailureCount(this.libraryUpdatePreferences.failureCount) <= 0) {
      return false
    }
    return this.libraryUpdatePreferences.lastCheckedAt > summary.checkedAt
  }

  private clearStaleLibraryUpdateSummaryAfterFailure(): void {
    if (this.effectiveLibraryUpdateSummary(this.libraryUpdateSummary, this.libraryUpdateJobSnapshot) === undefined) {
      this.libraryUpdateSummary = undefined
    }
  }

  private loadPreferences(): void {
    void this.preferencesStore().load()
      .then((preferences: ReaderPreferences) => {
        this.applyReaderPreferences(preferences)
        console.info('[Settings] step=load_preferences')
      })
      .catch((error: Error) => {
        this.readerPreferencesLoadFailed = true
        DiagnosticLogger.warn('settings_page', 'load_preferences_failed', '[Settings] step=load_preferences_failed code=' + safeSettingsErrorCode(error))
      })
  }

  @Monitor('readerModeState.revision')
  onReaderModeStateChanged(): void {
    if (!this.readerModeState.hydrated) {
      return
    }
    // Settings has no global column pairing control; its source of truth is
    // the shared reader state and chapter pairing remains in Reader progress.
    this.applyReaderPreferences(readerPreferencesFromRuntimeState('odd_left', this.readerPreferences))
  }

  private saveImagePreferences(next: ReaderPreferences): void {
    const revision: number = ++this.imagePreferencesMutation
    const previous: ReaderPreferences = this.readerPreferences
    this.applyReaderPreferences(next)
    void this.preferencesStore().saveChanges(previous, next).then((saved: ReaderPreferences) => {
      if (revision === this.imagePreferencesMutation) this.applyReaderPreferences(saved)
    }).catch((error: Error) => {
      DiagnosticLogger.warn('settings_page', 'save_image_preferences_failed',
        '[Settings] step=save_image_preferences_failed code=' + safeSettingsErrorCode(error))
      if (revision === this.imagePreferencesMutation) this.loadPreferences()
    })
  }

  private loadAppearancePreferences(): void {
    void this.appearancePreferencesStore().load()
      .then((preferences: AppearancePreferences) => {
        console.info('[Settings] step=load_appearance_preferences accent=' + preferences.accentColor)
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'load_appearance_preferences_failed', '[Settings] step=load_appearance_preferences_failed code=' + safeSettingsErrorCode(error))
      })
  }

  private loadIncognitoPreferences(): void {
    void this.incognitoPreferencesStore().load()
      .then((preferences: IncognitoPreferences) => {
        console.info('[Settings] step=load_incognito_preferences enabled=' + preferences.enabled)
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'load_incognito_preferences_failed', '[Settings] step=load_incognito_preferences_failed code=' + safeSettingsErrorCode(error))
      })
  }

  private saveIncognitoEnabled(enabled: boolean): void {
    void this.incognitoPreferencesStore().saveEnabled(enabled)
      .then((preferences: IncognitoPreferences) => {
        console.info('[Settings] step=save_incognito enabled=' + preferences.enabled)
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'save_incognito_failed', '[Settings] step=save_incognito_failed code=' + safeSettingsErrorCode(error))
        this.loadIncognitoPreferences()
      })
  }

  private applyReaderPreferences(preferences: ReaderPreferences): void {
    this.readerPreferences = preferences
    this.readerPreferencesReady = true
    this.pageMode = preferences.pageMode
    this.readingDirection = preferences.readingDirection
    this.readerSpreadLayoutMode = preferences.spreadLayoutMode
    this.themeMode = preferences.themeMode
    this.readerBackgroundMode = preferences.backgroundMode
    this.readerImageScalingQuality = preferences.imageScalingQuality
    this.readerIndicators = readerIndicatorValues(preferences)
    this.readerFullscreen = preferences.fullscreen
    this.readerPageTurnAnimation = preferences.pageTurnAnimation
    this.readerDoubleTapZoomEnabled = preferences.doubleTapZoomEnabled
    this.readerImageLongPressMenuEnabled = preferences.imageLongPressMenuEnabled
    this.readerDoubleTapIntervalMs = preferences.doubleTapIntervalMs
    this.readerAutoPageSeconds = preferences.autoPageSeconds
    this.readerPreloadPages = preferences.preloadPages
    this.readerPreloadWifiOnly = preferences.preloadWifiOnly
    this.showReaderProgressControls = preferences.showProgressControls
    this.keepReaderScreenAwake = preferences.keepScreenAwake
    this.readerTapZonePreset = preferences.tapZonePreset
    this.readerTapZoneInvert = preferences.tapZoneInvert
    this.readerPageGapMode = preferences.pageGapMode
    this.readerWideImageMode = preferences.wideImageMode
    this.readerVolumeKeyNavigationEnabled = preferences.volumeKeyNavigationEnabled
    this.readerEyeGazePageTurnEnabled = preferences.eyeGazePageTurnEnabled
    this.readerSmartKeyEnabled = preferences.smartKeyPageTurnEnabled
    this.readerVolumeKeyBehavior = preferences.volumeKeyBehavior
  }

  @Monitor('libraryUpdateState.revision')
  private reloadCompletedLibraryUpdate(): void {
    this.loadLibraryUpdatePreferences()
    this.loadLatestLibraryUpdateSummary()
  }

  private loadLibraryUpdatePreferences(): void {
    const epoch = this.libraryUpdatePreferencesEpoch
    void mutateLibraryUpdatePreferences(() => this.libraryUpdatePreferencesStore().load(true))
      .then((preferences: LibraryUpdatePreferences) => {
        if (epoch !== this.libraryUpdatePreferencesEpoch) return
        this.libraryUpdatePreferences = preferences
        this.clearStaleLibraryUpdateSummaryAfterFailure()
        console.info('[Settings] step=load_library_update_preferences auto=' + preferences.autoCheckEnabled + ' intervalHours=' + preferences.intervalHours)
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'load_library_update_preferences_failed', '[Settings] step=load_library_update_preferences_failed code=' + safeSettingsErrorCode(error))
      })
  }

  private loadLibraryUpdateNotificationStatus(): void {
    void getLibraryUpdateNotificationStatus()
      .then((status: LibraryUpdateNotificationStatus) => {
        this.libraryUpdateNotificationStatus = status
        console.info('[Settings] step=load_library_update_notification_status status=' + status)
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'load_library_update_notification_status_failed', '[Settings] step=load_library_update_notification_status_failed code=' + safeSettingsErrorCode(error))
        this.libraryUpdateNotificationStatus = 'unavailable'
      })
  }

  private loadDownloadQueuePreferences(): void {
    const pageEpoch = this.downloadPageConcurrencyEpoch
    void loadDownloadPageConcurrency(this.context()).then((limit: number): void => {
      if (pageEpoch === this.downloadPageConcurrencyEpoch) this.downloadPageConcurrency = limit
    }).catch((error: Error): void => {
      DiagnosticLogger.exception('downloads', 'download_page_concurrency_load_failed', error)
    })
    const epoch = this.downloadCbzSettingEpoch
    void loadDownloadSaveAsCbz(this.context()).then((enabled: boolean): void => {
      if (epoch === this.downloadCbzSettingEpoch) this.downloadSaveAsCbz = enabled
    }).catch((error: Error): void => {
      DiagnosticLogger.exception('downloads', 'download_format_preferences_load_failed', error)
    })
    try {
      const preferences = this.offlineDownloadQueueStore().loadPreferences()
      this.downloadSourceConcurrencyLimit = preferences.foregroundConcurrencyLimit
      this.downloadWifiOnly = preferences.wifiOnly
    } catch (error) {
      DiagnosticLogger.warn('settings_page', 'load_download_queue_preferences_failed', '[Settings] step=load_download_queue_preferences_failed code=' + safeSettingsErrorCode(error as Error))
    }
  }

  private loadDownloadNotificationStatus(): void {
    void loadDownloadNotificationPreferences(this.context()).then((value): void => {
      this.downloadNotificationsEnabled = value.enabled
    }).catch((error: Error): void => { DiagnosticLogger.exception('downloads', 'notification_preferences_load_failed', error) })
    void getOfflineDownloadNotificationStatus()
      .then((status: OfflineDownloadNotificationStatus) => {
        this.downloadNotificationStatus = status
        console.info('[Settings] step=load_download_notification_status status=' + status)
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'load_download_notification_status_failed', '[Settings] step=load_download_notification_status_failed code=' + safeSettingsErrorCode(error))
        this.downloadNotificationStatus = 'unavailable'
      })
  }

  private loadLibraryFilterPreferences(): void {
    const revision = this.libraryFilterMutationRevision
    const epoch = ++this.libraryFilterLoadEpoch
    void this.libraryFilterStore().load()
      .then((preferences: LibraryFilterPreferences) => {
        if (revision !== this.libraryFilterMutationRevision || epoch !== this.libraryFilterLoadEpoch) return
        this.applyLibraryFilterPreferences(preferences)
        console.info('[Settings] step=load_library_filter_preferences sortBy=' + preferences.sortBy + ' viewMode=' + preferences.viewMode + ' listDensity=' + preferences.listDensity + ' showBadges=' + preferences.showBadges)
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'load_library_filter_preferences_failed', '[Settings] step=load_library_filter_preferences_failed code=' + safeSettingsErrorCode(error))
      })
  }

  private trackerPreferencesEpoch: number = 0

  private loadTrackerPreferences(): void {
    const epoch = this.trackerPreferencesEpoch
    void this.trackerPreferencesStore().loadSyncPreferences()
      .then((preferences: TrackerSyncPreferences) => {
        if (epoch !== this.trackerPreferencesEpoch) return
        this.trackerAutoSyncEnabled = preferences.autoSyncEnabled
        this.trackerUpdateStrategy = preferences.updateStrategy
        console.info('[Settings] step=load_tracker_preferences autoSync=' + preferences.autoSyncEnabled + ' strategy=' + preferences.updateStrategy)
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'load_tracker_preferences_failed', '[Settings] step=load_tracker_preferences_failed code=' + safeSettingsErrorCode(error))
      })
  }

  private libraryReportRequest: number = 0

  private loadLatestLibraryUpdateSummary(): void {
    const request = ++this.libraryReportRequest
    const latestJob = getLibraryUpdateJobStatus()
    this.libraryUpdateJobSnapshot = latestJob
    this.libraryUpdateSummary = this.effectiveLibraryUpdateSummary(getLibraryUpdateTotals(), latestJob)
    void loadLibraryUpdateSettingsStatus(this.context())
      .then((report: LibraryUpdateSettingsStatus) => {
        // A newer check can finish while the snapshot is being validated.
        if (request !== this.libraryReportRequest) return
        mergeLibraryUpdateStatus(report.job, report.summary)
        const effectiveJob = getLibraryUpdateJobStatus()
        this.libraryUpdateJobSnapshot = effectiveJob
        const effectiveSummary = getLibraryUpdateTotals()
        if (this.isLibraryUpdateSummaryBlockedByJob(effectiveSummary, effectiveJob)) {
          clearLatestLibraryUpdateSummary()
        }
        this.libraryUpdateSummary = this.effectiveLibraryUpdateSummary(effectiveSummary, effectiveJob)
        const total = this.libraryUpdateSummary === undefined ? 0 : this.libraryUpdateSummary.totalCount
        console.info('[Settings] step=load_library_update_results hasSummary=' + (this.libraryUpdateSummary !== undefined) + ' total=' + total)
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'load_library_update_results_failed', '[Settings] step=load_library_update_results_failed code=' + safeSettingsErrorCode(error))
      })
  }

  private runDueLibraryUpdateCheck(): void {
    this.checkLibraryUpdates('due')
  }

  private loadVersion(): void {
    try {
      const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT)
      this.versionDetail = `${info.versionName} (${info.versionCode})`
      this.versionLoadFailed = false
    } catch (error) {
      DiagnosticLogger.warn('settings_page', 'version_failed', '[Settings] step=version_failed code=' + safeSettingsErrorCode(error as Error))
      this.versionDetail = ''
      this.versionLoadFailed = true
    }
  }

  private ensureReaderRemoteImageCache(): boolean {
    try {
      const context = this.context()
      if (context.cacheDir === undefined || context.cacheDir.length === 0) {
        return false
      }
      configureReaderRemoteImageCache(context.cacheDir)
      return true
    } catch (error) {
      DiagnosticLogger.warn('settings_page', 'image_cache_configure_failed', '[Settings] step=image_cache_configure_failed code=' + safeSettingsErrorCode(error as Error))
      return false
    }
  }

  private updateImageCacheDetail(stats: ReaderRemoteImageCacheStats): void {
    this.imageCacheStats = stats
    this.imageCacheState = 'ready'
  }

  private imageCacheDetailText(): string {
    if (this.imageCacheState === 'load_failed') {
      return s('common_load_failed')
    }
    if (this.imageCacheState === 'unavailable') {
      return s('common_unavailable')
    }
    const stats = this.imageCacheStats
    if (stats === undefined) {
      return s('common_unavailable')
    }
    return `${formatReaderRemoteImageCacheSize(stats.totalBytes)} · ${stats.entryCount} ${s('common_items_unit')}`
  }

  private loadImageCacheStats(): void {
    if (!this.ensureReaderRemoteImageCache()) {
      this.imageCacheStats = undefined
      this.imageCacheState = 'unavailable'
      return
    }
    void getAllImageCacheStats(this.context())
      .then((stats: ReaderRemoteImageCacheStats) => {
        this.updateImageCacheDetail(stats)
        console.info('[Settings] step=image_cache_stats totalBytes=' + stats.totalBytes + ' entryCount=' + stats.entryCount)
      })
      .catch((error: Error) => {
        this.imageCacheStats = undefined
        this.imageCacheState = 'load_failed'
        DiagnosticLogger.warn('settings_page', 'image_cache_stats_failed', '[Settings] step=image_cache_stats_failed code=' + safeSettingsErrorCode(error))
      })
  }

  private loadImageCachePreferences(): void {
    void new ReaderRemoteImageCachePreferencesStore(this.context()).load()
      .then((preferences: ReaderRemoteImageCachePreferences) => {
        this.imageCacheMaxBytes = preferences.maxBytes
        this.imageCacheAutoCleanEnabled = preferences.autoCleanEnabled
        configureReaderRemoteImageCache(this.context().cacheDir, preferences.maxBytes, preferences.autoCleanEnabled)
        console.info('[Settings] step=load_image_cache_preferences maxBytes=' + preferences.maxBytes)
        this.loadImageCacheStats()
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'load_image_cache_preferences_failed', '[Settings] step=load_image_cache_preferences_failed code=' + safeSettingsErrorCode(error))
        this.loadImageCacheStats()
      })
  }

  private savePageMode(pageMode: ReaderPageMode): void {
    const choice = readerModeSelection({ pageMode: this.pageMode, readingDirection: this.readingDirection }, pageMode)
    this.pageMode = choice.pageMode
    this.readingDirection = choice.readingDirection
    void this.preferencesStore().savePageMode(pageMode)
      .then(() => {
        console.info('[Settings] step=save_page_mode value=' + pageMode)
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'save_page_mode_failed', '[Settings] step=save_page_mode_failed code=' + safeSettingsErrorCode(error))
      })
  }

  private saveReadingDirection(readingDirection: ReadingDirection): void {
    const choice = readerDirectionSelection({ pageMode: this.pageMode, readingDirection: this.readingDirection }, readingDirection)
    this.pageMode = choice.pageMode
    this.readingDirection = choice.readingDirection
    void this.preferencesStore().saveReadingDirection(readingDirection)
      .then(() => {
        console.info('[Settings] step=save_reading_direction value=' + readingDirection)
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'save_reading_direction_failed', '[Settings] step=save_reading_direction_failed code=' + safeSettingsErrorCode(error))
      })
  }

  private saveReadingMethod(direction: ReaderDirectionChoice): void {
    const choice = readerControlDirectionSelection({ pageMode: this.pageMode, readingDirection: this.readingDirection }, direction)
    this.pageMode = choice.pageMode
    this.readingDirection = choice.readingDirection
    void this.preferencesStore().saveDisplayChoice(choice).catch((error: Error) => {
      DiagnosticLogger.warn('settings_page', 'save_reading_direction_failed', safeSettingsErrorCode(error))
      this.loadPreferences()
    })
  }

  private saveReaderSpreadLayoutMode(spreadLayoutMode: ReaderSpreadLayoutMode): void {
    this.readerSpreadLayoutMode = spreadLayoutMode
    void this.preferencesStore().saveSpreadLayoutMode(spreadLayoutMode)
      .then(() => {
        console.info('[Settings] step=save_reader_spread_layout value=' + spreadLayoutMode)
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'save_reader_spread_layout_failed', '[Settings] step=save_reader_spread_layout_failed code=' + safeSettingsErrorCode(error))
      })
  }

  private saveThemeMode(themeMode: ReaderThemeMode): void {
    void this.preferencesStore().saveThemeMode(themeMode)
      .then((preferences: ReaderPreferences) => {
        this.themeMode = preferences.themeMode
        console.info('[Settings] step=save_theme value=' + themeMode)
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'save_theme_failed', '[Settings] step=save_theme_failed code=' + safeSettingsErrorCode(error))
        this.loadPreferences()
      })
  }

  private async saveAppearanceAccentColor(accentColor: string): Promise<boolean> {
    try {
      const saved = await this.appearancePreferencesStore().saveAccentColor(accentColor)
      console.info('[Settings] step=save_appearance_accent value=' + saved.accentColor)
      return true
    } catch (error) {
      DiagnosticLogger.warn('settings_page', 'save_appearance_accent_failed',
        '[Settings] step=save_appearance_accent_failed code=' + safeSettingsErrorCode(error as Error))
      this.showToast(s('settings_theme_color_save_failed'))
      return false
    }
  }

  private openAccentPicker(): void {
    if (this.accentPickerShown || this.accentPickerSaving) return
    const color = getAppearanceAccentColorValue(this.appearanceState.accentColor)
    if (typeof color === 'string') {
      this.draftAccentColor = color
    } else {
      try {
        const rgb = this.context().resourceManager.getColorByNameSync('koma_accent') & 0xFFFFFF
        this.draftAccentColor = '#' + rgb.toString(16).padStart(6, '0').toUpperCase()
      } catch (error) {
        DiagnosticLogger.warn('settings_page', 'load_appearance_accent_failed', safeSettingsErrorCode(error as Error))
        this.showToast(s('common_load_failed'))
        return
      }
    }
    this.accentPickerShown = true
  }

  private async confirmAccentPicker(): Promise<void> {
    if (this.accentPickerSaving) return
    this.accentPickerSaving = true
    const saved = await this.saveAppearanceAccentColor(this.draftAccentColor)
    if (saved) this.accentPickerShown = false
    this.accentPickerSaving = false
  }

  @Builder
  private AccentPickerSheet() {
    KomaModalScaffold({
      title: s('appearance_accent_custom'),
      confirmLabel: s('common_ok'),
      confirmEnabled: !this.accentPickerSaving,
      onClose: () => { this.accentPickerShown = false },
      onConfirm: () => { void this.confirmAccentPicker() },
    }) {
      ListItem() {
        AppColorPicker({
          title: s('settings_row_theme_color_title'),
          color: this.draftAccentColor,
          disabled: this.accentPickerSaving,
          colorChange: (color: string) => {
            if (!this.accentPickerShown || this.accentPickerSaving) return
            // Keep previews in this sheet. Publishing a draft would refresh global theme consumers on every slider tick.
            this.draftAccentColor = color
          },
          favoriteChange: (color: string, add: boolean) => {
            void this.appearancePreferencesStore().changeAccentFavorite(color, add).catch(() => {
              this.showToast(s('color_picker_favorites_save_failed'))
            })
          },
        })
      }
    }
  }

  private saveLanguageMode(mode: string): void {
    void LanguageSettings.setMode(this.context(), mode)
      .then(() => {
        console.info('[Settings] step=save_language value=' + mode)
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'save_language_failed', '[Settings] step=save_language_failed code=' + safeSettingsErrorCode(error))
        this.showToast(s('settings_language_save_failed'))
      })
  }

  private saveReaderBackgroundMode(backgroundMode: ReaderBackgroundMode): void {
    this.readerBackgroundMode = backgroundMode
    void this.preferencesStore().saveBackgroundMode(backgroundMode)
      .then(() => {
        console.info('[Settings] step=save_reader_background value=' + backgroundMode)
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'save_reader_background_failed', '[Settings] step=save_reader_background_failed code=' + safeSettingsErrorCode(error))
      })
  }

  private saveReaderImageScalingQuality(imageScalingQuality: ReaderImageScalingQuality): void {
    this.readerImageScalingQuality = imageScalingQuality
    void this.preferencesStore().saveImageScalingQuality(imageScalingQuality)
      .then(() => {
        console.info('[Settings] step=save_reader_image_scaling value=' + imageScalingQuality)
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'save_reader_image_scaling_failed', '[Settings] step=save_reader_image_scaling_failed code=' + safeSettingsErrorCode(error))
      })
  }

  private saveReaderIndicator(option: ReaderIndicatorOption, value: boolean): void {
    const updated = readerIndicatorValues(this.readerIndicators)
    option.write(updated, value)
    this.readerIndicators = updated
    void this.preferencesStore().saveIndicator(option, value).catch((error: Error): void => {
      DiagnosticLogger.warn('settings_page', 'save_reader_indicator_failed', 'code=' + safeSettingsErrorCode(error))
      this.loadPreferences()
    })
  }

  private saveReaderFullscreen(fullscreen: boolean): void {
    this.readerFullscreen = fullscreen
    void this.preferencesStore().saveFullscreen(fullscreen)
      .then(() => {
        console.info('[Settings] step=save_reader_fullscreen value=' + fullscreen)
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'save_reader_fullscreen_failed', '[Settings] step=save_reader_fullscreen_failed code=' + safeSettingsErrorCode(error))
      })
  }

  private saveReaderPageTurnAnimation(pageTurnAnimation: boolean): void {
    this.readerPageTurnAnimation = pageTurnAnimation
    void this.preferencesStore().savePageTurnAnimation(pageTurnAnimation)
      .then(() => {
        console.info('[Settings] step=save_reader_page_animation value=' + pageTurnAnimation)
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'save_reader_page_animation_failed', '[Settings] step=save_reader_page_animation_failed code=' + safeSettingsErrorCode(error))
      })
  }

  private saveReaderDoubleTapZoomEnabled(enabled: boolean): void {
    this.readerDoubleTapZoomEnabled = enabled
    void this.preferencesStore().saveDoubleTapZoomEnabled(enabled).catch((error: Error) => {
      DiagnosticLogger.warn('settings_page', 'save_reader_double_tap_zoom_failed', safeSettingsErrorCode(error))
    })
  }

  private saveReaderImageLongPressMenuEnabled(enabled: boolean): void {
    this.readerImageLongPressMenuEnabled = enabled
    void this.preferencesStore().saveImageLongPressMenuEnabled(enabled).catch((error: Error) => {
      DiagnosticLogger.warn('settings_page', 'save_reader_image_long_press_menu_failed', safeSettingsErrorCode(error))
    })
  }

  private saveReaderDoubleTapIntervalMs(interval: number): void {
    this.readerDoubleTapIntervalMs = interval
    void this.preferencesStore().saveDoubleTapIntervalMs(interval).catch((error: Error) => {
      DiagnosticLogger.warn('settings_page', 'save_reader_double_tap_interval_failed', safeSettingsErrorCode(error))
    })
  }

  private saveReaderAutoPageSeconds(autoPageSeconds: number): void {
    this.readerAutoPageSeconds = clampReaderAutoPageSeconds(autoPageSeconds)
    void this.preferencesStore().saveAutoPageSeconds(this.readerAutoPageSeconds)
      .then(() => {
        console.info('[Settings] step=save_reader_auto_page value=' + this.readerAutoPageSeconds)
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'save_reader_auto_page_failed', '[Settings] step=save_reader_auto_page_failed code=' + safeSettingsErrorCode(error))
      })
  }

  private saveReaderPreloadPages(preloadPages: number): void {
    this.readerPreloadPages = clampReaderPreloadPages(preloadPages)
    void this.preferencesStore().savePreloadPages(this.readerPreloadPages)
      .then(() => {
        console.info('[Settings] step=save_reader_preload_pages value=' + this.readerPreloadPages)
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'save_reader_preload_pages_failed', '[Settings] step=save_reader_preload_pages_failed code=' + safeSettingsErrorCode(error))
      })
  }

  private saveReaderPreloadWifiOnly(enabled: boolean): void {
    const next = normalizeReaderPreferences(this.readerPreferences)
    next.preloadWifiOnly = enabled
    this.saveImagePreferences(next)
  }

  private saveReaderProgressControls(showProgressControls: boolean): void {
    this.showReaderProgressControls = showProgressControls
    void this.preferencesStore().saveShowProgressControls(showProgressControls)
      .then(() => {
        console.info('[Settings] step=save_reader_progress value=' + showProgressControls)
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'save_reader_progress_failed', '[Settings] step=save_reader_progress_failed code=' + safeSettingsErrorCode(error))
      })
  }

  private saveReaderKeepScreenAwake(keepScreenAwake: boolean): void {
    this.keepReaderScreenAwake = keepScreenAwake
    void this.preferencesStore().saveKeepScreenAwake(keepScreenAwake)
      .then(() => {
        console.info('[Settings] step=save_reader_keep_screen_awake value=' + keepScreenAwake)
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'save_reader_keep_screen_awake_failed', '[Settings] step=save_reader_keep_screen_awake_failed code=' + safeSettingsErrorCode(error))
      })
  }

  private saveReaderTapZonePreset(tapZonePreset: ReaderTapZonePreset): void {
    if (readerTapZoneDisplayPreset(this.readerTapZonePreset) === tapZonePreset) return
    this.readerTapZonePreset = tapZonePreset
    void this.preferencesStore().saveTapZonePreset(tapZonePreset)
      .then(() => {
        console.info('[Settings] step=save_reader_tap_zone_preset value=' + tapZonePreset)
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'save_reader_tap_zone_preset_failed', '[Settings] step=save_reader_tap_zone_preset_failed code=' + safeSettingsErrorCode(error))
      })
  }

  private saveReaderTapZoneInvert(tapZoneInvert: ReaderTapZoneInvert): void {
    this.readerTapZoneInvert = tapZoneInvert
    void this.preferencesStore().saveTapZoneInvert(tapZoneInvert)
      .then(() => {
        console.info('[Settings] step=save_reader_tap_zone_invert value=' + tapZoneInvert)
      })
      .catch((error: Error) => {
        void error
        DiagnosticLogger.warn('settings_page', 'save_reader_tap_zone_invert_failed', '[Settings] step=save_reader_tap_zone_invert_failed code=' + safeSettingsErrorCode(error))
      })
  }

  private saveReaderContinuousPageGapMode(mode: ReaderContinuousPageGapMode): void {
    void this.preferencesStore().saveContinuousPageGapMode(mode).catch((error: Error): void => {
      DiagnosticLogger.warn('settings_page', 'save_reader_continuous_page_gap_failed',
        '[Settings] step=save_reader_continuous_page_gap_failed code=' + safeSettingsErrorCode(error))
    })
  }

  private saveReaderPageGapMode(pageGapMode: ReaderPageGapMode): void {
    this.readerPageGapMode = pageGapMode
    void this.preferencesStore().savePageGapMode(pageGapMode)
      .then(() => {
        console.info('[Settings] step=save_reader_page_gap value=' + pageGapMode)
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'save_reader_page_gap_failed', '[Settings] step=save_reader_page_gap_failed code=' + safeSettingsErrorCode(error))
      })
  }

  private saveReaderWideImageMode(wideImageMode: ReaderWideImageMode): void {
    this.readerWideImageMode = wideImageMode
    void this.preferencesStore().saveWideImageMode(wideImageMode)
      .then(() => {
        console.info('[Settings] step=save_reader_wide_image_mode value=' + wideImageMode)
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'save_reader_wide_image_mode_failed', '[Settings] step=save_reader_wide_image_mode_failed code=' + safeSettingsErrorCode(error))
      })
  }

  private saveReaderVolumeKeyNavigationEnabled(volumeKeyNavigationEnabled: boolean): void {
    this.readerVolumeKeyNavigationEnabled = volumeKeyNavigationEnabled
    void this.preferencesStore().saveVolumeKeyNavigationEnabled(volumeKeyNavigationEnabled)
      .then(() => {
        console.info('[Settings] step=save_reader_volume_key_navigation value=' + volumeKeyNavigationEnabled)
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'save_reader_volume_key_navigation_failed', '[Settings] step=save_reader_volume_key_navigation_failed code=' + safeSettingsErrorCode(error))
      })
  }

  private saveReaderEyeGazePageTurnEnabled(eyeGazePageTurnEnabled: boolean): void {
    this.readerEyeGazePageTurnEnabled = eyeGazePageTurnEnabled
    void this.preferencesStore().saveEyeGazePageTurnEnabled(eyeGazePageTurnEnabled)
      .then(() => {
        console.info('[Settings] step=save_reader_eye_gaze_page_turn value=' + eyeGazePageTurnEnabled)
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'save_reader_eye_gaze_page_turn_failed', '[Settings] step=save_reader_eye_gaze_page_turn_failed code=' + safeSettingsErrorCode(error))
      })
  }

  private saveReaderVolumeKeyBehavior(volumeKeyBehavior: ReaderVolumeKeyBehavior): void {
    this.readerVolumeKeyBehavior = volumeKeyBehavior
    void this.preferencesStore().saveVolumeKeyBehavior(volumeKeyBehavior)
      .then(() => {
        console.info('[Settings] step=save_reader_volume_key_behavior value=' + volumeKeyBehavior)
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'save_reader_volume_key_behavior_failed', '[Settings] step=save_reader_volume_key_behavior_failed code=' + safeSettingsErrorCode(error))
      })
  }

  private resetReaderPreferences(): void {
    const defaults = DEFAULT_READER_PREFERENCES
    void this.preferencesStore().save(defaults)
      .then((preferences: ReaderPreferences) => {
        this.applyReaderPreferences(preferences)
        console.info('[Settings] step=reset_reader_preferences')
        this.showToast(s('settings_reader_defaults_reset'))
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'reset_reader_preferences_failed', '[Settings] step=reset_reader_preferences_failed code=' + safeSettingsErrorCode(error))
        this.showToast(s('settings_reader_defaults_reset_failed'))
        this.loadPreferences()
      })
  }

  private clearImageCache(): void {
    if (!this.ensureReaderRemoteImageCache()) {
      this.showToast(s('settings_image_cache_unavailable'))
      return
    }
    console.info('[Settings] step=image_cache_clear_start')
    void clearAllImageCaches(this.context())
      .then((stats: ReaderRemoteImageCacheStats) => {
        this.updateImageCacheDetail(stats)
        console.info('[Settings] step=image_cache_clear_done totalBytes=' + stats.totalBytes + ' entryCount=' + stats.entryCount)
        this.showToast(s('settings_image_cache_cleared'))
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'image_cache_clear_failed', '[Settings] step=image_cache_clear_failed code=' + safeSettingsErrorCode(error))
        this.showToast(s('settings_image_cache_clear_failed'))
      })
  }

  private saveImageCacheLimit(maxBytes: number): void {
    this.imageCacheMaxBytes = maxBytes
    void new ReaderRemoteImageCachePreferencesStore(this.context()).saveMaxBytes(maxBytes)
      .then((preferences: ReaderRemoteImageCachePreferences) => {
        this.imageCacheMaxBytes = preferences.maxBytes
        this.imageCacheAutoCleanEnabled = preferences.autoCleanEnabled
        this.ensureReaderRemoteImageCache()
        this.loadImageCacheStats()
        console.info('[Settings] step=save_image_cache_limit maxBytes=' + preferences.maxBytes)
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'save_image_cache_limit_failed', '[Settings] step=save_image_cache_limit_failed code=' + safeSettingsErrorCode(error))
        this.showToast(s('settings_cache_limit_save_failed'))
      })
  }

  private saveImageCacheAutoCleanEnabled(enabled: boolean): void {
    this.imageCacheAutoCleanEnabled = enabled
    void new ReaderRemoteImageCachePreferencesStore(this.context()).saveAutoCleanEnabled(enabled)
      .then((preferences: ReaderRemoteImageCachePreferences) => {
        this.imageCacheMaxBytes = preferences.maxBytes
        this.imageCacheAutoCleanEnabled = preferences.autoCleanEnabled
        this.ensureReaderRemoteImageCache()
        this.loadImageCacheStats()
        console.info('[Settings] step=save_image_cache_auto_clean enabled=' + preferences.autoCleanEnabled)
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'save_image_cache_auto_clean_failed', '[Settings] step=save_image_cache_auto_clean_failed code=' + safeSettingsErrorCode(error))
        this.showToast(s('settings_cache_auto_clean_save_failed'))
      })
  }

  private showSourcesDialog(): void {
    console.info('[Settings] step=sources_manager_open')
    this.onOpenSourcePackageManager()
  }

  private automationCategories(): LibraryCategoryDefinition[] {
    const categories: LibraryCategoryDefinition[] = [{ id: 'uncategorized', name: s('library_category_uncategorized') }]
    this.libraryStore?.listCustomCategories().forEach((category: CustomLibraryCategory): void => {
      categories.push({ id: category.id, name: category.name })
    })
    const policy = this.automationPolicy
    const saved = new Set<string>([...policy.updateIncludedCategories, ...policy.updateExcludedCategories,
      ...policy.downloadIncludedCategories, ...policy.downloadExcludedCategories, ...policy.cleanupExcludedCategories])
    // An old rule can outlive its preset's books. Keep that rule editable.
    LEGACY_LIBRARY_CATEGORIES.forEach((legacy: LegacyLibraryCategory): void => {
      if (saved.has(legacy.id) && !categories.some((category: LibraryCategoryDefinition): boolean => category.id === legacy.id)) {
        categories.push({ id: legacy.id, name: s(legacy.nameKey) })
      }
    })
    return categories
  }

  private loadAutomationPolicy(): void {
    void new LibraryAutomationPreferencesStore(this.context()).load()
      .then((policy: LibraryAutomationPreferences): void => { this.automationPolicy = policy })
      .catch((error: Error): void => { DiagnosticLogger.exception('settings', 'automation_load_failed', error) })
  }

  private saveAutomationPolicy(change: (policy: LibraryAutomationPreferences) => void): void {
    void new LibraryAutomationPreferencesStore(this.context()).update(change)
      .then(async (policy: LibraryAutomationPreferences): Promise<void> => {
        this.automationPolicy = policy
        await synchronizeBackgroundMaintenance(this.context())
      })
      .catch((error: Error): void => {
        DiagnosticLogger.exception('settings', 'automation_save_failed', error)
        this.showToast(s('automation_save_failed'))
      })
  }

  private saveLibraryBackgroundUpdates(enabled: boolean): void {
    void mutateLibraryUpdatePreferences(() => this.libraryUpdatePreferencesStore().saveForegroundOnly(!enabled))
      .then((preferences: LibraryUpdatePreferences): void => { this.saveLibraryUpdatePreferences(preferences) })
      .catch((error: Error): void => {
        DiagnosticLogger.exception('settings', 'background_update_save_failed', error)
        this.showToast(s('automation_save_failed'))
      })
  }

  private saveLibraryUpdatePreferences(preferences: LibraryUpdatePreferences): void {
    this.libraryUpdatePreferences = preferences
    void synchronizeBackgroundMaintenance(this.context())
      .catch((error: Error): void => { DiagnosticLogger.exception('maintenance', 'schedule_failed', error) })
  }

  private copyLibraryUpdateSummaryState(source: LibraryUpdatePreferences, target: LibraryUpdatePreferences): void {
    if (source.lastSummaryText !== undefined) {
      target.lastSummaryText = source.lastSummaryText
    }
    if (source.lastSummaryTotalCount !== undefined) {
      target.lastSummaryTotalCount = source.lastSummaryTotalCount
    }
    if (source.lastSummaryNewChapterCount !== undefined) {
      target.lastSummaryNewChapterCount = source.lastSummaryNewChapterCount
    }
    if (source.lastSummaryUpdatedCount !== undefined) {
      target.lastSummaryUpdatedCount = source.lastSummaryUpdatedCount
    }
    if (source.lastSummarySkippedCount !== undefined) {
      target.lastSummarySkippedCount = source.lastSummarySkippedCount
    }
    if (source.lastSummaryFailedCount !== undefined) {
      target.lastSummaryFailedCount = source.lastSummaryFailedCount
    }
  }

  private setLibraryAutoUpdateEnabled(autoCheckEnabled: boolean): void {
    const epoch = ++this.libraryUpdatePreferencesEpoch
    void mutateLibraryUpdatePreferences(() => this.libraryUpdatePreferencesStore().saveAutoCheckEnabled(autoCheckEnabled))
      .then((preferences: LibraryUpdatePreferences) => {
        if (epoch !== this.libraryUpdatePreferencesEpoch) return
        this.saveLibraryUpdatePreferences(preferences)
        console.info('[Settings] step=save_library_auto_update value=' + preferences.autoCheckEnabled)
        if (preferences.autoCheckEnabled) {
          this.runDueLibraryUpdateCheck()
        }
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'save_library_auto_update_failed', '[Settings] step=save_library_auto_update_failed code=' + safeSettingsErrorCode(error))
        if (epoch === this.libraryUpdatePreferencesEpoch) this.loadLibraryUpdatePreferences()
        this.showToast(s('settings_library_auto_update_save_failed'))
      })
  }

  private saveLibraryUpdateInterval(intervalHours: number): void {
    const epoch = ++this.libraryUpdatePreferencesEpoch
    void mutateLibraryUpdatePreferences(() => this.libraryUpdatePreferencesStore().saveIntervalHours(intervalHours))
      .then((preferences: LibraryUpdatePreferences) => {
        if (epoch !== this.libraryUpdatePreferencesEpoch) return
        this.saveLibraryUpdatePreferences(preferences)
        console.info('[Settings] step=save_library_update_interval intervalHours=' + preferences.intervalHours)
        this.runDueLibraryUpdateCheck()
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'save_library_update_interval_failed', '[Settings] step=save_library_update_interval_failed code=' + safeSettingsErrorCode(error))
        if (epoch === this.libraryUpdatePreferencesEpoch) this.loadLibraryUpdatePreferences()
        this.showToast(s('settings_library_update_interval_save_failed'))
      })
  }

  private async saveDownloadSourceConcurrencyLimit(limit: number): Promise<void> {
    const epoch = ++this.downloadSourceConcurrencyEpoch
    this.downloadSourceConcurrencyPending = limit
    try {
      const context = this.context()
      const storageBase = await ensureKomaContentStorageBase(context)
      await OfflineDownloadService.ensureQueueInitialized(storageBase, komaRuntimeStorageKey(context))
      if (epoch !== this.downloadSourceConcurrencyEpoch) return
      this.downloadSourceConcurrencyLimit = this.offlineDownloadQueueStore().setSourceConcurrencyLimit(limit).foregroundConcurrencyLimit
      console.info('[Settings] step=save_download_concurrency limit=' + this.downloadSourceConcurrencyLimit)
    } catch (error) {
      DiagnosticLogger.warn('settings_page', 'save_download_concurrency_failed', '[Settings] step=save_download_concurrency_failed code=' + safeSettingsErrorCode(error as Error))
      if (epoch === this.downloadSourceConcurrencyEpoch) this.showToast(s('settings_download_concurrency_save_failed'))
    } finally {
      if (epoch === this.downloadSourceConcurrencyEpoch) this.downloadSourceConcurrencyPending = undefined
    }
  }

  private async setDownloadPageConcurrency(limit: number): Promise<void> {
    const epoch = ++this.downloadPageConcurrencyEpoch
    const previous = this.downloadPageConcurrency
    this.downloadPageConcurrency = limit
    try {
      await saveDownloadPageConcurrency(this.context(), limit)
      if (epoch === this.downloadPageConcurrencyEpoch) this.downloadPageConcurrency = limit
    } catch (error) {
      DiagnosticLogger.exception('downloads', 'download_page_concurrency_save_failed', error as Error)
      if (epoch === this.downloadPageConcurrencyEpoch) {
        this.downloadPageConcurrency = previous
        this.loadDownloadQueuePreferences()
        this.showToast(s('settings_download_concurrency_save_failed'))
      }
    }
  }

  private async saveDownloadWifiOnly(wifiOnly: boolean): Promise<void> {
    try {
      const context = this.context()
      const storageBase = await ensureKomaContentStorageBase(context)
      await OfflineDownloadService.ensureQueueInitialized(storageBase, komaRuntimeStorageKey(context))
      this.downloadWifiOnly = this.offlineDownloadQueueStore().setWifiOnly(wifiOnly).wifiOnly
      console.info('[Settings] step=save_download_wifi_only value=' + this.downloadWifiOnly)
    } catch (error) {
      DiagnosticLogger.warn('settings_page', 'save_download_wifi_only_failed', '[Settings] step=save_download_wifi_only_failed code=' + safeSettingsErrorCode(error as Error))
      this.showToast(s('settings_download_wifi_only_save_failed'))
    }
  }

  private setDownloadSaveAsCbz(enabled: boolean): void {
    const epoch = ++this.downloadCbzSettingEpoch
    this.downloadSaveAsCbz = enabled
    void saveDownloadSaveAsCbz(this.context(), enabled).catch((error: Error): void => {
      DiagnosticLogger.exception('downloads', 'download_format_preferences_save_failed', error)
      if (epoch !== this.downloadCbzSettingEpoch) return
      this.loadDownloadQueuePreferences()
      this.showToast(s('settings_download_cbz_save_failed'))
    })
  }

  private setDownloadNotifications(enabled: boolean): void {
    const previous = this.downloadNotificationsEnabled
    this.downloadNotificationsEnabled = enabled
    void saveDownloadNotificationEnabled(this.context(), enabled).then(async (): Promise<void> => {
      if (!enabled) await cancelOfflineDownloadSummary()
      if (enabled) {
        const status = await requestOfflineDownloadNotificationPermission(this.context())
        this.downloadNotificationStatus = status
        if (status !== 'enabled') this.showToast(s('settings_download_notification_disabled'))
      }
    }).catch((error: Error): void => {
      this.downloadNotificationsEnabled = previous
      DiagnosticLogger.exception('downloads', 'notification_preferences_save_failed', error)
      this.showToast(s('settings_download_notification_failed'))
    })
  }

  private openDownloadSystemNotificationSettings(): void {
    const epoch = ++this.downloadNotificationRefreshEpoch
    void openOfflineDownloadSystemSettings(this.context()).then((status: OfflineDownloadNotificationStatus): void => {
      if (epoch !== this.downloadNotificationRefreshEpoch) return
      this.downloadNotificationStatus = status
      this.refreshDownloadSystemNotificationStatus(epoch, 60)
    })
  }

  // The system API can resolve when its sheet opens, before the user changes
  // permission. Recheck only after this explicit action, for a bounded period.
  private refreshDownloadSystemNotificationStatus(epoch: number, remaining: number): void {
    if (remaining <= 0 || epoch !== this.downloadNotificationRefreshEpoch) return
    setTimeout((): void => {
      if (epoch !== this.downloadNotificationRefreshEpoch) return
      void getOfflineDownloadNotificationStatus().then((status: OfflineDownloadNotificationStatus): void => {
        if (epoch !== this.downloadNotificationRefreshEpoch) return
        this.downloadNotificationStatus = status
        this.refreshDownloadSystemNotificationStatus(epoch, remaining - 1)
      })
    }, 1000)
  }

  private saveLibraryViewMode(viewMode: LibraryViewMode): void {
    this.libraryViewMode = viewMode
    this.saveLibraryFilterChanges({ viewMode }, s('settings_library_view_mode_save_failed'))
  }

  private saveLibraryListDensity(listDensity: LibraryListDensity): void {
    this.libraryListDensity = listDensity
    this.saveLibraryFilterChanges({ listDensity }, s('library_category_display_save_failed'))
  }

  private saveLibraryGridSpacing(gridSpacing: LibraryGridSpacing): void {
    this.libraryGridSpacing = gridSpacing
    this.saveLibraryFilterChanges({ gridSpacing }, s('library_category_display_save_failed'))
  }

  private saveRandomReadingMode(randomReadingMode: RandomReadingMode): void {
    this.randomReadingMode = randomReadingMode
    this.saveLibraryFilterChanges({ randomReadingMode }, s('settings_random_reading_save_failed'))
  }

  private saveLayoutMotion(layoutMotion: LibraryLayoutMotion): void {
    this.libraryLayoutMotion = layoutMotion
    this.saveLibraryFilterChanges({ layoutMotion }, s('library_category_display_save_failed'))
  }

  private saveLibraryBadgesEnabled(enabled: boolean): void {
    this.showLibraryBadges = enabled
    this.saveLibraryFilterChanges({ showBadges: enabled }, s('settings_library_badges_save_failed'))
  }

  private saveTrackerChanges(patch: TrackerSyncPreferencesPatch): void {
    const epoch = ++this.trackerPreferencesEpoch
    void this.trackerPreferencesStore().saveSyncPreferenceChanges(patch)
      .then((preferences: TrackerPreferences) => {
        if (epoch !== this.trackerPreferencesEpoch) return
        this.trackerAutoSyncEnabled = preferences.autoSyncEnabled
        this.trackerUpdateStrategy = preferences.updateStrategy
        console.info('[Settings] step=save_tracker_preferences')
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'save_tracker_sync_failed', '[Settings] step=save_tracker_sync_failed code=' + safeSettingsErrorCode(error))
        if (epoch === this.trackerPreferencesEpoch) this.loadTrackerPreferences()
        this.showToast(s('settings_tracker_sync_save_failed'))
      })
  }

  private saveTrackerAutoSyncEnabled(enabled: boolean): void {
    this.trackerAutoSyncEnabled = enabled
    this.saveTrackerChanges({ autoSyncEnabled: enabled })
  }

  private saveTrackerUpdateStrategy(strategy: TrackerUpdateStrategy): void {
    this.trackerUpdateStrategy = strategy
    this.saveTrackerChanges({ updateStrategy: strategy })
  }

  private handleLibraryUpdateNotificationDispatch(result: LibraryUpdateNotificationDispatchResult, reason: string): void {
    if (result.delivered) {
      this.libraryUpdateNotificationStatus = 'enabled'
      return
    }
    if (result.code === 'disabled') {
      this.libraryUpdateNotificationStatus = 'unavailable'
      if (reason === 'manual') {
        this.showToast(s('settings_library_update_notification_disabled'))
      }
      return
    }
    if (result.code === 'publish_failed') {
      if (reason === 'manual') {
        this.showToast(s('settings_library_update_notification_failed'))
      }
      this.loadLibraryUpdateNotificationStatus()
    }
  }

  private requestLibraryUpdateNotifications(): void {
    void requestLibraryUpdateNotificationPermission(this.context())
      .then((status: LibraryUpdateNotificationStatus) => {
        this.libraryUpdateNotificationStatus = status
        this.showToast(status === 'enabled'
          ? s('settings_library_update_notification_enabled')
          : s('settings_library_update_notification_disabled'))
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'request_library_update_notifications_failed', '[Settings] step=request_library_update_notifications_failed code=' + safeSettingsErrorCode(error))
        this.libraryUpdateNotificationStatus = 'unavailable'
        this.showToast(s('settings_library_update_notification_failed'))
      })
  }

  private checkLibraryUpdates(reason: 'manual' | 'due' = 'manual'): void {
    if (reason === 'manual' && this.manualLibraryUpdatePending) return
    if (this.libraryStore === undefined || this.sourceRegistry === undefined) {
      if (reason === 'manual') {
        this.showToast(s('settings_library_update_unavailable'))
      }
      return
    }
    if (reason === 'manual') this.manualLibraryUpdatePending = true
    void requestLibraryUpdateCheck({
      context: this.context(),
      libraryStore: this.libraryStore,
      sourceRegistry: this.sourceRegistry,
      libraryPersistenceService: this.libraryPersistenceService,
      reason,
      complete: reason === 'manual',
    }).then((result) => {
      this.libraryUpdateJobSnapshot = getLibraryUpdateJobStatus()
      if (result.status === 'completed' || result.status === 'failed') {
        this.libraryUpdateSummary = result.summary === undefined ? undefined : libraryUpdateTotals(result.summary)
        this.onLibraryChanged()
      }
      if (result.notification !== undefined) {
        this.handleLibraryUpdateNotificationDispatch(result.notification, reason)
      }
      if (reason !== 'manual') {
        return
      }
      if (result.persistenceFailed) {
        this.showToast(s('settings_library_update_result_save_failed'))
      } else if (result.status === 'failed') {
        this.showToast(s('settings_library_update_failed'))
      } else if (result.status === 'unavailable') {
        this.showToast(s('settings_library_update_unavailable'))
      } else if (result.summary !== undefined) {
        const summary = result.summary
        const outcome = classifyLibraryUpdateSummary(summary)
        if (outcome === 'all-failed') {
          this.showToast(s('settings_library_update_failed'))
        } else if (outcome === 'partial-failure') {
          this.showToast(s('settings_library_update_partial_failure')
            .replace('%s', `${summary.updatedCount + summary.unchangedCount}`)
            .replace('%s', `${summary.failedCount}`))
        } else if (outcome === 'no-eligible') {
          this.showToast(s('settings_library_update_no_eligible'))
        } else {
          this.showToast(outcome === 'updated'
            ? s('settings_library_update_found_count').replace('%s', `${summary.updatedCount}`)
            : s('settings_library_update_up_to_date'))
        }
      }
    }).catch((error: Error) => {
      DiagnosticLogger.warn('settings_page', 'library_update_request_failed', '[Settings] step=library_update_request_failed code=' + safeSettingsErrorCode(error))
      if (reason === 'manual') {
        this.showToast(s('settings_library_update_unavailable'))
      }
    }).finally(() => {
      if (reason === 'manual') this.manualLibraryUpdatePending = false
    })
  }

  private async checkLocalLibraryRefresh(): Promise<void> {
    if (this.localLibraryRefreshBusy) {
      return
    }
    if (this.libraryStore === undefined) {
      this.showToast(s('settings_local_library_refresh_unavailable'))
      return
    }
    this.localLibraryRefreshBusy = true
    console.info('[Settings] step=local_library_refresh_start')
    try {
      const actionResult = await this.onRefreshLocalFolders()
      if (actionResult === undefined) {
        throw new Error('local_folder_rescan_unavailable')
      }
      const summary = await new LocalLibraryRefreshService(this.libraryStore,
        this.getUIContext().getHostContext() as common.UIAbilityContext).checkLocalLibraryRefresh()
      this.localLibraryRefreshSummary = summary
      console.info(
        '[Settings] step=local_library_refresh_done total=' + summary.totalCount +
          ' reselectRequired=' + summary.reselectRequiredCount +
          ' missingPages=' + summary.missingPageCount
      )
      if (actionResult.status === 'no_local_folders') {
        if (summary.totalCount === 0) {
          this.showToast(s('settings_local_library_refresh_none'))
        } else if (summary.reselectRequiredCount > 0) {
          this.showToast(s('settings_local_library_refresh_reselect'))
          this.showLocalLibraryRefreshResult(summary)
        } else {
          this.showToast(s('settings_local_library_refresh_clean'))
          this.showLocalLibraryRefreshResult(summary)
        }
      } else if (actionResult.status === 'failed') {
        this.showToast(s('settings_local_library_refresh_failed'))
      } else if (actionResult.reselectRequiredCount > 0) {
        this.showToast(s('settings_local_library_refresh_reselect'))
        this.showLocalLibraryFolderRescanResult(actionResult)
      } else if (summary.reselectRequiredCount > 0) {
        this.showToast(s('settings_local_library_refresh_reselect'))
        this.showLocalLibraryRefreshResult(summary)
      } else {
        this.showToast(s('settings_local_library_refresh_done'))
        this.showLocalLibraryFolderRescanResult(actionResult)
      }
    } catch (error) {
      const e = error as Error
      DiagnosticLogger.warn('settings_page', 'local_library_refresh_failed', '[Settings] step=local_library_refresh_failed code=' + safeSettingsErrorCode(e))
      this.showToast(s('settings_local_library_refresh_failed'))
    } finally {
      this.localLibraryRefreshBusy = false
    }
  }

  private showInfoDialog(title: string, message: string): void {
    try {
      void this.getUIContext().getPromptAction().showDialog(komaPromptDialogOptions({
        title,
        message,
        buttons: [
          { text: s('common_confirm'), color: $r('app.color.koma_accent') },
        ],
      })).catch((): void => { DiagnosticLogger.warn('settings_page', 'dialog_open_failed', 'reason=unavailable') })
    } catch (_error) {
      DiagnosticLogger.warn('settings_page', 'dialog_open_failed', 'reason=unavailable')
    }
  }

  private showLocalLibraryRefreshResult(summary: LocalLibraryRefreshSummary): void {
    const title = s('settings_row_local_library_refresh_title')
    const message = formatLocalLibraryRefreshDetail(summary)
    // A linked file must be reselected from that work to retain its progress.
    // A new archive import at a different path would create a second work.
    if (summary.results.some((item) => item.status === 'reselect_required' &&
      !isLinkedArchive(this.libraryStore?.getComicSummary(item.comicId)))) {
      this.getUIContext().showAlertDialog(komaAlertOptions({
        title,
        message,
        autoCancel: true,
        primaryButton: {
          value: s('common_cancel'),
          action: () => {},
        },
        secondaryButton: {
          value: s('route_import_title'),
          action: () => {
            this.onOpenImportRequested()
          },
        },
      }))
      return
    }
    this.showInfoDialog(title, message)
  }

  private showLocalLibraryFolderRescanResult(result: LocalLibraryFolderRescanActionResult): void {
    const title = s('settings_row_local_library_refresh_title')
    const message = formatLocalLibraryFolderRescanActionResult(result)
    if (result.reselectRequiredCount > 0) {
      this.getUIContext().showAlertDialog(komaAlertOptions({
        title,
        message,
        autoCancel: true,
        primaryButton: {
          value: s('common_cancel'),
          action: () => {},
        },
        secondaryButton: {
          value: s('route_import_title'),
          action: () => {
            this.onOpenImportRequested()
          },
        },
      }))
      return
    }
    this.showInfoDialog(title, message)
  }

  private showToast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast(komaToastOptions({ message: message }))
    } catch (_error) {
    }
  }

  private isSelectionRow(row: SettingsRow): boolean {
    return row.key === 'page-mode' ||
      row.key === 'reading-direction' ||
      row.key === 'theme' ||
      row.key === 'theme-color' || row.key === 'animation-speed' || row.key === 'material-level' ||
      row.key === 'detail-transition' || row.key === 'detail-entry-mode' ||
      row.key === 'detail-read-style' || row.key === 'detail-read-position' ||
      row.key === 'auto-hide-bottom-bar' || row.key === 'show-resume-mini-bar' ||
      row.key === 'language' ||
      row.key === 'reader-screen-orientation' ||
      row.key === 'reader-spread-layout' ||
      row.key === 'reader-background' ||
      row.key === 'reader-image-scaling' ||
      row.key === 'reader-auto-page' ||
      row.key === 'reader-double-tap-interval' ||
      row.key === 'reader-tap-zone-preset' ||
      row.key === 'reader-tap-zone-invert' ||
      row.key === 'reader-page-gap' ||
      row.key === 'reader-continuous-page-gap' ||
      row.key === 'reader-wide-image-mode' ||
      row.key === 'cache-limit' ||
      row.key === 'library-layout-mode' || row.key === 'library-view-mode' ||
      row.key === 'list-density' ||
      row.key === 'grid-spacing' ||
      row.key === 'library-random-reading' || row.key === 'layout-motion' ||
      row.key === 'library-update-interval' || row.key === 'source-health-interval' ||
      row.key === 'tracker-update-strategy'
  }

  private isSwitchRow(row: SettingsRow): boolean {
    return row.key === 'source-hide-in-library' || row.key === 'source-auto-health' || row.key === 'double-back-to-exit' ||
      row.key === 'continuation-enabled' || row.key === 'continuation-auto-install-source' ||
      row.key === 'library-background-update' || row.key === 'library-auto-update' ||
      row.key === 'library-badges' || row.key === 'library-chapter-count' || row.key === 'library-uncategorized' ||
      row.key === 'library-continue-reading-card' || row.key === 'library-independent-private-shelf' ||
      row.key === 'cache-auto-clean' ||
      row.key === 'download-wifi-only' || row.key === 'download-save-as-cbz' ||
      row.key === 'download-notifications' ||
      row.key === 'tracker-auto-sync' ||
      READER_INDICATOR_OPTIONS.some((option: ReaderIndicatorOption): boolean => option.rowKey === row.key) ||
      row.key === 'reader-fullscreen' ||
      row.key === 'reader-page-animation' ||
      row.key === 'reader-double-tap-zoom' ||
      row.key === 'reader-image-long-press-menu' ||
      row.key === 'reader-preload-wifi-only' ||
      row.key === 'reader-keep-screen-awake' ||
      row.key === 'reader-volume-key-navigation' ||
      row.key === 'reader-eye-gaze-page-turn' ||
      row.key === 'reader-smart-key' ||
      row.key === 'reader-volume-key-behavior'
  }

  private switchRowValue(row: SettingsRow): boolean {
    if (row.key === 'source-hide-in-library') return this.sourceBrowseState.hideInLibrary
    if (row.key === 'source-auto-health') return this.sourceBrowseState.autoHealthEnabled
    if (row.key === 'continuation-enabled') return this.continuationState.enabled
    if (row.key === 'continuation-auto-install-source') return this.continuationState.autoInstallMissingSource
    if (row.key === 'double-back-to-exit') return this.appearanceState.doubleBackToExit
    if (row.key === 'library-background-update') return !this.libraryUpdatePreferences.foregroundOnly
    if (row.key === 'library-auto-update') {
      return this.libraryUpdatePreferences.autoCheckEnabled
    }
    if (row.key === 'library-badges') {
      return this.showLibraryBadges
    }
    if (row.key === 'library-chapter-count') return this.showLibraryChapterCount
    if (row.key === 'library-uncategorized') return this.showLibraryUncategorized
    if (row.key === 'library-independent-private-shelf') return this.independentPrivateShelf
    if (row.key === 'library-continue-reading-card') return this.showLibraryContinueReadingCard
    if (row.key === 'cache-auto-clean') {
      return this.imageCacheAutoCleanEnabled
    }
    if (row.key === 'reader-progress') {
      return this.showReaderProgressControls
    }
    if (row.key === 'reader-keep-screen-awake') {
      return this.keepReaderScreenAwake
    }
    if (row.key === 'reader-volume-key-navigation') {
      return this.readerVolumeKeyNavigationEnabled
    }
    if (row.key === 'reader-eye-gaze-page-turn') {
      return this.readerEyeGazePageTurnEnabled
    }
    if (row.key === 'reader-smart-key') return this.readerSmartKeyEnabled
    if (row.key === 'reader-volume-key-behavior') return this.readerVolumeKeyBehavior === 'up_next_down_previous'
    if (row.key === 'download-wifi-only') {
      return this.downloadWifiOnly
    }
    if (row.key === 'download-save-as-cbz') return this.downloadSaveAsCbz
    if (row.key === 'download-notifications') return this.downloadNotificationsEnabled
    if (row.key === 'tracker-auto-sync') {
      return this.trackerAutoSyncEnabled
    }
    const indicator = READER_INDICATOR_OPTIONS.find((option: ReaderIndicatorOption): boolean => option.rowKey === row.key)
    if (indicator !== undefined) return indicator.read(this.readerIndicators)
    if (row.key === 'reader-fullscreen') {
      return this.readerFullscreen
    }
    if (row.key === 'reader-page-animation') {
      return this.readerPageTurnAnimation
    }
    if (row.key === 'reader-double-tap-zoom') return this.readerDoubleTapZoomEnabled
    if (row.key === 'reader-image-long-press-menu') return this.readerImageLongPressMenuEnabled
    if (row.key === 'reader-preload-wifi-only') return this.readerPreloadWifiOnly
    return false
  }

  private setSwitchRowValue(row: SettingsRow, value: boolean): void {
    const indicator = READER_INDICATOR_OPTIONS.find((option: ReaderIndicatorOption): boolean => option.rowKey === row.key)
    if (indicator !== undefined) {
      this.saveReaderIndicator(indicator, value)
      return
    }
    if (row.key === 'source-auto-health') {
      void new SourceBrowsePreferencesStore(this.context()).saveAutoHealthEnabled(value).catch((): void => {
        this.showToast(s('source_hide_in_library_save_failed'))
      })
      return
    }
    if (row.key === 'source-hide-in-library') {
      void new SourceBrowsePreferencesStore(this.context()).saveHideInLibrary(value).catch((error: Error): void => {
        DiagnosticLogger.exception('settings_page', 'save_source_hide_in_library_failed', error)
        this.showToast(s('source_hide_in_library_save_failed'))
      })
      return
    }
    if (row.key === 'continuation-enabled') {
      void new ContinuationPreferencesStore(this.context()).saveEnabled(value).catch((error: Error): void => {
        DiagnosticLogger.exception('settings_page', 'save_continuation_enabled_failed', error)
        this.showToast(s('settings_continuation_save_failed'))
      })
      return
    }
    if (row.key === 'continuation-auto-install-source') {
      void new ContinuationPreferencesStore(this.context()).saveAutoInstallMissingSource(value).catch((error: Error): void => {
        DiagnosticLogger.exception('settings_page', 'save_continuation_auto_install_failed', error)
        this.showToast(s('settings_continuation_save_failed'))
      })
      return
    }
    if (row.key === 'double-back-to-exit') {
      void this.appearancePreferencesStore().saveDoubleBackToExit(value).catch((error: Error): void => {
        DiagnosticLogger.exception('settings_page', 'save_double_back_to_exit_failed', error)
        this.showToast(s('navigation_back_guard_save_failed'))
      })
      return
    }
    // Keep the persisted enum shared with the reader; this is only its boolean projection.
    if (row.key === 'reader-volume-key-behavior') { this.saveReaderVolumeKeyBehavior(value ? 'up_next_down_previous' : 'up_previous_down_next'); return }
    if (row.key === 'reader-preload-wifi-only') { this.saveReaderPreloadWifiOnly(value); return }
    if (row.key === 'library-background-update') { this.saveLibraryBackgroundUpdates(value); return }
    if (row.key === 'library-auto-update') {
      this.setLibraryAutoUpdateEnabled(value)
    } else if (row.key === 'library-badges') {
      this.saveLibraryBadgesEnabled(value)
    } else if (row.key === 'library-chapter-count') {
      this.showLibraryChapterCount = value
      this.saveLibraryFilterChanges({ showChapterCount: value }, s('settings_library_chapter_count_save_failed'))
    } else if (row.key === 'library-uncategorized') {
      this.showLibraryUncategorized = value
      this.saveLibraryFilterChanges({ showUncategorized: value }, s('settings_library_uncategorized_save_failed'))
    } else if (row.key === 'library-independent-private-shelf') {
      this.independentPrivateShelf = value
      this.saveLibraryFilterChanges({ independentPrivateShelf: value }, s('settings_library_independent_private_shelf_save_failed'))
    } else if (row.key === 'library-continue-reading-card') {
      this.showLibraryContinueReadingCard = value
      this.saveLibraryFilterChanges({ showContinueReadingCard: value }, s('settings_library_continue_reading_card_save_failed'))
    } else if (row.key === 'cache-auto-clean') {
      this.saveImageCacheAutoCleanEnabled(value)
    } else if (row.key === 'reader-progress') {
      this.saveReaderProgressControls(value)
    } else if (row.key === 'reader-keep-screen-awake') {
      this.saveReaderKeepScreenAwake(value)
    } else if (row.key === 'reader-volume-key-navigation') {
      this.saveReaderVolumeKeyNavigationEnabled(value)
    } else if (row.key === 'reader-eye-gaze-page-turn') {
      this.saveReaderEyeGazePageTurnEnabled(value)
    } else if (row.key === 'reader-smart-key') {
      this.readerSmartKeyEnabled = value
      void this.preferencesStore().saveSmartKeyPageTurnEnabled(value).catch((error: Error): void => {
        DiagnosticLogger.warn('settings_page', 'save_reader_smart_key_failed', 'code=' + safeSettingsErrorCode(error))
        this.loadPreferences()
      })
    } else if (row.key === 'download-notifications') {
      this.setDownloadNotifications(value)
    } else if (row.key === 'download-save-as-cbz') {
      this.setDownloadSaveAsCbz(value)
    } else if (row.key === 'download-wifi-only') {
      this.saveDownloadWifiOnly(value)
    } else if (row.key === 'tracker-auto-sync') {
      this.saveTrackerAutoSyncEnabled(value)
    } else if (row.key === 'reader-fullscreen') {
      this.saveReaderFullscreen(value)
    } else if (row.key === 'reader-page-animation') {
      this.saveReaderPageTurnAnimation(value)
    } else if (row.key === 'reader-double-tap-zoom') {
      this.saveReaderDoubleTapZoomEnabled(value)
    } else if (row.key === 'reader-image-long-press-menu') {
      this.saveReaderImageLongPressMenuEnabled(value)
    }
  }

  private canOpenSelectionMenu(row: SettingsRow): boolean {
    return row.key !== 'library-update-interval' || this.libraryUpdatePreferences.autoCheckEnabled
  }

  private sourceHealthIntervalLabel(minutes: number): string {
    return minutes === 60 ? s('source_health_auto_one_hour') : AppStrings.format('source_health_auto_minutes', minutes)
  }

  @Builder
  private SelectionMenuItem(
    select: (action: () => void) => void,
    title: ResourceStr,
    checked: boolean,
    action: () => void,
    color?: ResourceColor,
  ) {
    MenuItem({
      content: title,
      // Accent color options use the leading glyph as a swatch.
      symbolStartIcon: color === undefined ? undefined : new SymbolGlyphModifier($r('sys.symbol.paintpalette_fill'))
        .fontSize(ThemeConstants.FONT_SIZE_H3).fontColor([color]),
      symbolEndIcon: checked ? new SymbolGlyphModifier($r('sys.symbol.checkmark')) : undefined,
    })
      .onClick(() => {
        select(action)
      })
  }

  @Builder
  private ThemeColorMenu(select: (action: () => void) => void) {
    Menu() {
      ForEach(APPEARANCE_ACCENT_PRESETS, (color: string) => {
        this.SelectionMenuItem(select, getAppearanceAccentColorLabel(color), this.appearanceState.accentColor === color,
          () => { void this.saveAppearanceAccentColor(color) }, getAppearanceAccentColorValue(color))
      }, (color: string) => color)
      this.SelectionMenuItem(select, s('appearance_accent_custom'), isCustomAppearanceAccentColor(this.appearanceState.accentColor),
        () => { this.openAccentPicker() }, isCustomAppearanceAccentColor(this.appearanceState.accentColor)
          ? getAppearanceAccentColorValue(this.appearanceState.accentColor) : $r('sys.color.font_tertiary'))
    }
  }

  @Builder
  private ThemeColorRow(row: SettingsRow) {
    Column() {
      ConciseListRow({
        title: this.rowTitle(row),
        leadingIcon: row.leadingIcon,
        trailingText: this.rowDetail(row),
        trailingSwatchColor: getAppearanceAccentColorValue(this.appearanceState.accentColor),
        trailingMaxLines: this.rowDetailMaxLines(row),
        trailingDropdown: true,
        showChevron: true,
        isEnabled: !this.accentPickerSaving,
        dropdownMenuEnabled: true,
        dropdownMenuBuilder: (select: (action: () => void) => void) => {
          this.ThemeColorMenu(select)
        },
      })
    }
    .width('100%')
    .bindSheet($$this.accentPickerShown, this.AccentPickerSheet(), komaModalSheetOptions({
      detents: [SheetSize.LARGE],
      enableOutsideInteractive: false,
    }))
  }

  private detailTransitionModeLabel(mode: string): string {
    return s(mode === MangaDetailTransitionMode.SYSTEM ? 'appearance_detail_transition_system'
      : mode === MangaDetailTransitionMode.COVER_EXPAND ? 'appearance_detail_transition_cover_expand'
      : 'appearance_detail_transition_seamless')
  }

  private async saveDetailTransitionMode(mode: string): Promise<void> {
    try {
      await this.appearancePreferencesStore().saveDetailTransitionMode(mode)
    } catch (error) {
      DiagnosticLogger.warn('settings_page', 'save_detail_transition_failed', safeSettingsErrorCode(error as Error))
      this.showToast(s('appearance_detail_transition_save_failed'))
    }
  }

  private detailEntryModeLabel(mode: string): string {
    if (mode === MangaDetailEntryMode.SMOOTH) return s('appearance_detail_entry_smooth')
    if (mode === MangaDetailEntryMode.STANDARD) return s('common_standard')
    return s('appearance_detail_entry_auto')
  }

  private async saveDetailEntryMode(mode: string): Promise<void> {
    try {
      await this.appearancePreferencesStore().saveDetailEntryMode(mode)
    } catch (error) {
      DiagnosticLogger.warn('settings_page', 'save_detail_entry_mode_failed', safeSettingsErrorCode(error as Error))
      this.showToast(s('appearance_detail_transition_save_failed'))
    }
  }

  private effectiveDetailReadPosition(): MangaDetailReadPosition {
    return effectiveMangaDetailReadPosition(this.appearanceState.detailReadPosition, this.detailReadGripAvailable)
  }

  private detailReadPositionOptions(): MangaDetailReadPosition[] {
    const positions: MangaDetailReadPosition[] = [MangaDetailReadPosition.HYBRID, MangaDetailReadPosition.FOLLOW_OPERATION,
      MangaDetailReadPosition.FIXED_LEFT, MangaDetailReadPosition.FIXED_RIGHT]
    if (this.detailReadGripAvailable) positions.unshift(MangaDetailReadPosition.SMART_GRIP)
    return positions
  }

  private async saveDetailReadPosition(position: MangaDetailReadPosition): Promise<void> {
    try {
      await this.appearancePreferencesStore().saveDetailReadPosition(position)
    } catch (error) {
      DiagnosticLogger.warn('settings_page', 'save_detail_read_position_failed', safeSettingsErrorCode(error as Error))
      this.showToast(s('appearance_read_position_save_failed'))
    }
  }

  @Builder
  private SettingsSelectionMenu(row: SettingsRow, select: (action: () => void) => void) {
    Menu() {
      if (row.key === 'detail-transition') {
        ForEach([MangaDetailTransitionMode.SYSTEM, MangaDetailTransitionMode.SEAMLESS, MangaDetailTransitionMode.COVER_EXPAND], (mode: string) => {
          this.SelectionMenuItem(select, this.detailTransitionModeLabel(mode), this.appearanceState.detailTransitionMode === mode,
            (): void => { void this.saveDetailTransitionMode(mode) })
        }, (mode: string): string => mode)
      } else if (row.key === 'animation-speed') {
        ForEach([AnimationSpeed.ELEGANT, AnimationSpeed.BALANCED, AnimationSpeed.FAST], (speed: AnimationSpeed) => {
          this.SelectionMenuItem(select, s(ANIMATION_SPEED_LABELS[speed]), this.appearanceState.animationSpeed === speed,
            (): void => {
              void this.appearancePreferencesStore().saveAnimationSpeed(speed).catch((error: Error): void => {
                DiagnosticLogger.exception('settings_page', 'save_animation_speed_failed', error)
                this.showToast(s('appearance_animation_save_failed'))
              })
            })
        }, (speed: AnimationSpeed): string => speed)
      } else if (row.key === 'material-level') {
        ForEach([MaterialLevel.ADAPTIVE, MaterialLevel.LIGHT, MaterialLevel.OFF], (level: MaterialLevel) => {
          this.SelectionMenuItem(select, s(MATERIAL_LEVEL_LABELS[level]), this.appearanceState.materialLevel === level,
            (): void => {
              void this.appearancePreferencesStore().saveMaterialLevel(level).catch((error: Error): void => {
                DiagnosticLogger.exception('settings_page', 'save_material_level_failed', error)
                this.showToast(s('appearance_material_save_failed'))
              })
            })
        }, (level: MaterialLevel): string => level)
      } else if (row.key === 'detail-entry-mode') {
        ForEach([MangaDetailEntryMode.AUTO, MangaDetailEntryMode.STANDARD, MangaDetailEntryMode.SMOOTH], (mode: string) => {
          this.SelectionMenuItem(select, this.detailEntryModeLabel(mode), this.appearanceState.detailEntryMode === mode,
            (): void => { void this.saveDetailEntryMode(mode) })
        }, (mode: string): string => mode)
      } else if (row.key === 'detail-read-style') {
        ForEach([MangaDetailReadStyle.TINTED, MangaDetailReadStyle.THEMED], (style: MangaDetailReadStyle) => {
          this.SelectionMenuItem(select, s(DETAIL_READ_STYLE_LABELS[style]), this.appearanceState.detailReadStyle === style,
            (): void => {
              void this.appearancePreferencesStore().saveDetailReadStyle(style).catch((error: Error): void => {
                DiagnosticLogger.exception('settings_page', 'save_detail_read_style_failed', error)
                this.showToast(s('appearance_read_style_save_failed'))
              })
            })
        }, (style: MangaDetailReadStyle): string => style)
      } else if (row.key === 'detail-read-position') {
        ForEach(this.detailReadPositionOptions(), (position: MangaDetailReadPosition) => {
          this.SelectionMenuItem(select, s(MANGA_DETAIL_READ_POSITION_LABELS[position]),
            this.effectiveDetailReadPosition() === position,
            (): void => { void this.saveDetailReadPosition(position) })
        }, (position: MangaDetailReadPosition): string => position)
      } else if (row.key === 'show-resume-mini-bar') {
        ForEach([ResumeMiniBarMode.EXPAND, ResumeMiniBarMode.READ, ResumeMiniBarMode.OFF], (mode: ResumeMiniBarMode) => {
          this.SelectionMenuItem(select, s(RESUME_MINI_BAR_LABELS[mode]), this.appearanceState.resumeMiniBarMode === mode,
            (): void => {
              void this.appearancePreferencesStore().saveResumeMiniBarMode(mode).catch((error: Error): void => {
                DiagnosticLogger.exception('settings_page', 'save_resume_mini_bar_failed', error)
                this.showToast(s('settings_show_resume_mini_bar_save_failed'))
              })
            })
        }, (mode: ResumeMiniBarMode): string => mode)
      } else if (row.key === 'auto-hide-bottom-bar') {
        ForEach(BOTTOM_BAR_DISPLAY_OPTIONS, (mode: BottomBarDisplayMode) => {
          this.SelectionMenuItem(select, s(BOTTOM_BAR_DISPLAY_LABELS[mode]), this.appearanceState.bottomBarDisplayMode === mode,
            (): void => {
              void this.appearancePreferencesStore().saveBottomBarDisplayMode(mode).catch((error: Error): void => {
                DiagnosticLogger.exception('settings_page', 'save_bottom_bar_display_failed', error)
                this.showToast(s('settings_bottom_bar_display_save_failed'))
              })
            })
        }, (mode: BottomBarDisplayMode): string => mode)
      } else if (row.key === 'page-mode') {
        ForEach(READER_PAGE_MODE_OPTIONS, (mode: ReaderPageMode) => {
          this.SelectionMenuItem(select, getReaderPageModeLabel(mode), this.horizontalPageMode() === mode,
            (): void => { this.savePageMode(mode) })
        }, (mode: ReaderPageMode): string => mode)
      } else if (row.key === 'reader-screen-orientation') {
        ForEach(READER_SCREEN_ORIENTATION_OPTIONS, (orientation: ReaderScreenOrientation) => {
          this.SelectionMenuItem(select, getReaderScreenOrientationLabel(orientation),
            this.readerPreferences.screenOrientation === orientation, (): void => {
              void this.preferencesStore().saveScreenOrientation(orientation)
                .then((saved: ReaderPreferences): void => { this.applyReaderPreferences(saved) })
                .catch((error: Error): void => {
                  DiagnosticLogger.warn('settings_page', 'save_reader_orientation_failed', safeSettingsErrorCode(error))
                })
            })
        }, (orientation: ReaderScreenOrientation): string => orientation)
      } else if (row.key === 'reading-direction') {
        ReaderDirectionMenuItems(readerControlDirection({ pageMode: this.pageMode, readingDirection: this.readingDirection }),
          (direction: ReaderDirectionChoice): void => { select(() => { this.saveReadingMethod(direction) }) })
      } else if (row.key === 'reader-spread-layout') {
        ForEach(READER_SPREAD_LAYOUT_OPTIONS, (mode: ReaderSpreadLayoutMode) => {
          this.SelectionMenuItem(select, s('reader_spread_layout_' + mode), this.readerSpreadLayoutMode === mode,
            (): void => { this.saveReaderSpreadLayoutMode(mode) })
        }, (mode: ReaderSpreadLayoutMode): string => mode)
      } else if (row.key === 'theme') {
        this.SelectionMenuItem(select, s('theme_system'), this.themeMode === 'system', () => { this.saveThemeMode('system') })
        this.SelectionMenuItem(select, s('theme_light'), this.themeMode === 'light', () => { this.saveThemeMode('light') })
        this.SelectionMenuItem(select, s('theme_dark'), this.themeMode === 'dark', () => { this.saveThemeMode('dark') })
      } else if (row.key === 'language') {
        this.SelectionMenuItem(select, s('language_system'), this.language.mode === LanguageSettings.MODE_SYSTEM, () => { this.saveLanguageMode(LanguageSettings.MODE_SYSTEM) })
        this.SelectionMenuItem(select, LanguageSettings.label(LanguageSettings.MODE_ZH_CN), this.language.mode === LanguageSettings.MODE_ZH_CN, () => { this.saveLanguageMode(LanguageSettings.MODE_ZH_CN) })
        this.SelectionMenuItem(select, LanguageSettings.label(LanguageSettings.MODE_ZH_HANT), this.language.mode === LanguageSettings.MODE_ZH_HANT, () => { this.saveLanguageMode(LanguageSettings.MODE_ZH_HANT) })
        this.SelectionMenuItem(select, LanguageSettings.label(LanguageSettings.MODE_EN_US), this.language.mode === LanguageSettings.MODE_EN_US, () => { this.saveLanguageMode(LanguageSettings.MODE_EN_US) })
        this.SelectionMenuItem(select, LanguageSettings.label(LanguageSettings.MODE_JA_JP), this.language.mode === LanguageSettings.MODE_JA_JP, () => { this.saveLanguageMode(LanguageSettings.MODE_JA_JP) })
        this.SelectionMenuItem(select, LanguageSettings.label(LanguageSettings.MODE_KO_KR), this.language.mode === LanguageSettings.MODE_KO_KR, () => { this.saveLanguageMode(LanguageSettings.MODE_KO_KR) })
      } else if (row.key === 'reader-background') {
        ForEach(READER_BACKGROUND_OPTIONS, (mode: ReaderBackgroundMode) => {
          this.SelectionMenuItem(select, getReaderBackgroundModeLabel(mode), this.readerBackgroundMode === mode,
            (): void => { this.saveReaderBackgroundMode(mode) })
        }, (mode: ReaderBackgroundMode): string => mode)
      } else if (row.key === 'reader-image-scaling') {
        ForEach(READER_IMAGE_SCALING_OPTIONS, (mode: ReaderImageScalingQuality) => {
          this.SelectionMenuItem(select, s('reader_image_scaling_quality_' + mode), this.readerImageScalingQuality === mode,
            (): void => { this.saveReaderImageScalingQuality(mode) })
        }, (mode: ReaderImageScalingQuality): string => mode)
      } else if (row.key === 'reader-auto-page') {
        ForEach(READER_AUTO_PAGE_SECONDS_OPTIONS, (seconds: number) => {
          this.SelectionMenuItem(select, `${seconds}s`, this.readerAutoPageSeconds === seconds, () => { this.saveReaderAutoPageSeconds(seconds) })
        }, (seconds: number) => `${seconds}`)
      } else if (row.key === 'reader-double-tap-interval') {
        ForEach(READER_DOUBLE_TAP_INTERVALS, (interval: number) => {
          this.SelectionMenuItem(select, `${interval} ms`, this.readerDoubleTapIntervalMs === interval, () => { this.saveReaderDoubleTapIntervalMs(interval) })
        }, (interval: number) => `${interval}`)
      } else if (row.key === 'reader-tap-zone-preset') {
        ForEach(READER_TAP_ZONE_PRESET_OPTIONS, (mode: ReaderTapZonePreset) => {
          this.SelectionMenuItem(select, getReaderTapZonePresetLabel(mode), readerTapZoneDisplayPreset(this.readerTapZonePreset) === mode,
            (): void => { this.saveReaderTapZonePreset(mode) })
        }, (mode: ReaderTapZonePreset): string => mode)
      } else if (row.key === 'reader-tap-zone-invert') {
        ForEach(READER_TAP_ZONE_INVERT_OPTIONS, (mode: ReaderTapZoneInvert) => {
          this.SelectionMenuItem(select, getReaderTapZoneInvertLabel(mode), this.readerTapZoneInvert === mode,
            (): void => { this.saveReaderTapZoneInvert(mode) })
        }, (mode: ReaderTapZoneInvert): string => mode)
      } else if (row.key === 'reader-page-gap') {
        ForEach(READER_PAGE_GAP_OPTIONS, (mode: ReaderPageGapMode) => {
          this.SelectionMenuItem(select, getReaderPageGapModeLabel(mode), this.readerPageGapMode === mode,
            (): void => { this.saveReaderPageGapMode(mode) })
        }, (mode: ReaderPageGapMode): string => mode)
      } else if (row.key === 'reader-continuous-page-gap') {
        ForEach(READER_CONTINUOUS_PAGE_GAP_OPTIONS, (mode: ReaderContinuousPageGapMode) => {
          this.SelectionMenuItem(select, getReaderContinuousPageGapModeLabel(mode), this.readerPreferences.continuousPageGapMode === mode,
            (): void => { this.saveReaderContinuousPageGapMode(mode) })
        }, (mode: ReaderContinuousPageGapMode): string => mode)
      } else if (row.key === 'reader-wide-image-mode') {
        ForEach(READER_WIDE_IMAGE_OPTIONS, (mode: ReaderWideImageMode) => {
          this.SelectionMenuItem(select, getReaderWideImageModeLabel(mode), this.readerWideImageMode === mode,
            (): void => { this.saveReaderWideImageMode(mode) })
        }, (mode: ReaderWideImageMode): string => mode)
      } else if (row.key === 'cache-limit') {
        ForEach(READER_REMOTE_IMAGE_CACHE_MAX_BYTES_OPTIONS, (maxBytes: number) => {
          this.SelectionMenuItem(select, formatReaderRemoteImageCacheSize(maxBytes), this.imageCacheMaxBytes === maxBytes, () => {
            this.saveImageCacheLimit(maxBytes)
          })
        }, (maxBytes: number) => `${maxBytes}`)
      } else if (row.key === 'library-layout-mode') {
        ForEach(LIBRARY_LAYOUT_MODES, (mode: LibraryLayoutMode) => {
          this.SelectionMenuItem(select, s(libraryLayoutModeLabelKey(mode)), this.libraryLayoutMode === mode,
            () => { this.saveLibraryFilterChanges({ layoutMode: mode }, s('library_layout_save_failed')) })
        }, (mode: LibraryLayoutMode) => mode)
      } else if (row.key === 'library-view-mode') {
        ForEach(LIBRARY_VIEW_MODES, (mode: LibraryViewMode) => {
          this.SelectionMenuItem(select, s(libraryViewModeLabelKey(mode)), this.libraryViewMode === mode,
            () => { this.saveLibraryViewMode(mode) })
        }, (mode: LibraryViewMode) => mode)
      } else if (row.key === 'list-density') {
        this.SelectionMenuItem(select, s('library_list_density_compact'), this.libraryListDensity === 'compact', () => { this.saveLibraryListDensity('compact') })
        this.SelectionMenuItem(select, s('common_standard'), this.libraryListDensity === 'standard', () => { this.saveLibraryListDensity('standard') })
        this.SelectionMenuItem(select, s('library_list_density_comfortable'), this.libraryListDensity === 'comfortable', () => { this.saveLibraryListDensity('comfortable') })
      } else if (row.key === 'grid-spacing') {
        this.SelectionMenuItem(select, s('library_list_density_compact'), this.libraryGridSpacing === 'compact', () => { this.saveLibraryGridSpacing('compact') })
        this.SelectionMenuItem(select, s('common_standard'), this.libraryGridSpacing === 'standard', () => { this.saveLibraryGridSpacing('standard') })
        this.SelectionMenuItem(select, s('library_list_density_comfortable'), this.libraryGridSpacing === 'comfortable', () => { this.saveLibraryGridSpacing('comfortable') })
      } else if (row.key === 'library-random-reading') {
        this.SelectionMenuItem(select, s('library_random_direct'), this.randomReadingMode === 'read',
          () => { this.saveRandomReadingMode('read') })
        this.SelectionMenuItem(select, s('library_random_detail'), this.randomReadingMode === 'detail',
          () => { this.saveRandomReadingMode('detail') })
        this.SelectionMenuItem(select, s('common_off'), this.randomReadingMode === 'off',
          () => { this.saveRandomReadingMode('off') })
      } else if (row.key === 'layout-motion') {
        this.SelectionMenuItem(select, s('settings_motion_staggered'), this.libraryLayoutMotion === 'staggered',
          () => { this.saveLayoutMotion('staggered') })
        this.SelectionMenuItem(select, s('settings_motion_synchronized'), this.libraryLayoutMotion === 'synchronized',
          () => { this.saveLayoutMotion('synchronized') })
        this.SelectionMenuItem(select, s('common_off'), this.libraryLayoutMotion === 'off',
          () => { this.saveLayoutMotion('off') })
      } else if (row.key === 'library-update-interval') {
        this.SelectionMenuItem(select, s('library_update_interval_12h'), this.libraryUpdatePreferences.intervalHours === 12, () => { this.saveLibraryUpdateInterval(12) })
        this.SelectionMenuItem(select, s('library_update_interval_24h'), this.libraryUpdatePreferences.intervalHours === 24, () => { this.saveLibraryUpdateInterval(24) })
        this.SelectionMenuItem(select, s('library_update_interval_48h'), this.libraryUpdatePreferences.intervalHours === 48, () => { this.saveLibraryUpdateInterval(48) })
      } else if (row.key === 'source-health-interval') {
        ForEach(SOURCE_AUTO_HEALTH_INTERVAL_OPTIONS, (minutes: number) => {
          this.SelectionMenuItem(select, this.sourceHealthIntervalLabel(minutes), this.sourceBrowseState.autoHealthIntervalMinutes === minutes,
            (): void => {
              void new SourceBrowsePreferencesStore(this.context()).saveAutoHealthInterval(minutes).catch((): void => {
                this.showToast(s('source_hide_in_library_save_failed'))
              })
            })
        }, (minutes: number): string => String(minutes))
      } else if (row.key === 'tracker-update-strategy') {
        this.SelectionMenuItem(select, s('tracker_update_strategy_chapter_complete'), this.trackerUpdateStrategy === 'on_chapter_complete', () => { this.saveTrackerUpdateStrategy('on_chapter_complete') })
        this.SelectionMenuItem(select, s('tracker_update_strategy_reader_close'), this.trackerUpdateStrategy === 'on_reader_close', () => { this.saveTrackerUpdateStrategy('on_reader_close') })
        this.SelectionMenuItem(select, s('tracker_update_strategy_manual'), this.trackerUpdateStrategy === 'manual', () => { this.saveTrackerUpdateStrategy('manual') })
      }
    }
  }

  private showImageCacheConfirm(): void {
    this.getUIContext().showAlertDialog(komaAlertOptions({
      message: `${s('settings_image_cache_confirm')}\n${this.imageCacheDetailText()}`,
      primaryButton: {
        value: s('common_cancel'),
        action: () => {},
      },
      secondaryButton: {
        value: s('settings_image_cache_clear'),
        fontColor: Color.Red,
        action: () => {
          this.clearImageCache()
        },
      },
    }))
  }

  private handleRowClick(row: SettingsRow): void {
    if (row.key === 'library-categories') {
      this.onOpenLibraryCategories()
    } else if (row.key === 'grid-column-width') {
      this.onOpenSettingsPane('grid-column-width')
    } else if (row.key === 'app-icon' && AppIconSettings.supported()) {
      this.onOpenSettingsPane('app-icon')
    } else if (row.key === 'download-system-notification-settings') {
      this.openDownloadSystemNotificationSettings()
    } else if (row.key === 'komga') {
      this.onOpenKomgaSettings()
    } else if (row.key === 'suwayomi') {
      this.onOpenSuwayomiSettings()
    } else if (row.key === 'kavita') {
      this.onOpenKavitaSettings()
    } else if (row.key === 'opds') {
      this.onOpenOpdsSettings()
    } else if (row.key === 'webdav') {
      this.onOpenWebDavSettings()
    } else if (this.isSelectionRow(row)) {
      if (!this.canOpenSelectionMenu(row)) {
        this.showToast(s('settings_library_update_enable_first'))
      }
    } else if (row.key === 'image-cache') {
      this.showImageCacheConfirm()
    } else if (row.key === 'sources') {
      this.showSourcesDialog()
    } else if (row.key === 'library-auto-update') {
      this.setLibraryAutoUpdateEnabled(!this.libraryUpdatePreferences.autoCheckEnabled)
    } else if (row.key === 'library-update-notifications') {
      this.requestLibraryUpdateNotifications()
    } else if (row.key === 'library-update') {
      this.checkLibraryUpdates()
    } else if (row.key === 'local-library-refresh') {
      void this.checkLocalLibraryRefresh()
    } else if (row.key === 'reader-presets') {
      this.onOpenSettingsPane('reader-presets')
    } else if (row.key === 'reader-display-effects') {
      this.readerDisplaySheetShown = true
    } else if (row.key === 'reader-reset-defaults') {
      this.resetReaderPreferences()
    } else if (row.key === 'version' || row.key === 'app-release') {
      this.onOpenSettingsPane('about')
    } else if (row.key === 'chapter-order' || row.key === 'text-ai') {
      this.onOpenSettingsPane(row.key)
    } else if (row.key === 'translation' || row.key === 'llm-sources') {
      // Both settings entries use the same model registry and the existing access policy.
      this.onOpenSettingsPane(row.key)
    } else if (row.key === 'enhancement-models') {
      this.onOpenSettingsPane('enhancement-models')
    } else if (row.key === 'image-plugins') {
      this.onOpenImagePlugins(new ImagePluginsRequest(this.readerPreferences, false,
        (next: ReaderPreferences): void => { this.saveImagePreferences(next) }))
    } else if (row.key === 'reader-images') {
      this.onOpenSettingsPane('reader')
    } else if (row.key === 'diagnostics') {
      this.onOpenSettingsPane('diagnostics')
    }
  }

  private isVipSetting(key: string): boolean {
    return MEMBERSHIP_ENABLED && (key === 'library-auto-update' || key === 'library-background-update' ||
      key === 'library-update-interval' || key === 'library-update-wifi-only' || key === 'library-update-charging-only' ||
      key === 'download-auto-new' || key === 'download-auto-unread' || key === 'download-auto-range' ||
      key === 'continuation-enabled' || key === 'continuation-auto-install-source' || key === 'reader-smart-key' ||
      key === 'translation' || key === 'llm-sources')
  }

  private settingRequiresPro(key: string): boolean {
    return this.isVipSetting(key) && !this.membership.hasProAccess()
  }

  private showsVipSettingBadge(key: string): boolean {
    return this.isVipSetting(key) && this.membership.shouldShowVipBadges()
  }

  @Builder
  private SectionRow(row: SettingsRow) {
    if (row.key === 'reader_image_scale_type' || row.key === 'reader_zoom_start') {
      ReaderScaleRow({ setting: row.key, leadingIcon: row.leadingIcon, preferences: this.readerPreferences,
        onChange: (next: ReaderPreferences): void => { this.saveImagePreferences(next) } })
    } else if (row.key === 'reader-webtoon-width' || row.key === 'reader-webtoon-turn-distance') {
      SettingSlider({ sliderId: row.titleKey + '-slider', title: this.rowTitle(row),
        header: 'plain', max: WEBTOON_PERCENT_MAX, unit: '%',
        value: row.key === 'reader-webtoon-width' ? this.readerPreferences.webtoonWidth : this.readerPreferences.webtoonTurnDistance,
        min: row.key === 'reader-webtoon-width' ? WEBTOON_WIDTH_MIN : WEBTOON_TURN_DISTANCE_MIN,
        step: row.key === 'reader-webtoon-width' ? WEBTOON_WIDTH_STEP : WEBTOON_TURN_DISTANCE_STEP,
        onCommit: (value: number): void => {
          const next = normalizeReaderPreferences(this.readerPreferences)
          if (row.key === 'reader-webtoon-width') next.webtoonWidth = value
          else next.webtoonTurnDistance = value
          this.saveImagePreferences(next)
        } })
    } else if (row.key === 'detail-read-opacity') {
      SettingSlider({ sliderId: row.key + '-slider', title: this.rowTitle(row),
        header: 'aligned-list', leadingIcon: row.leadingIcon, unit: '%',
        isEnabled: this.appearanceState.detailReadStyle === MangaDetailReadStyle.THEMED,
        value: this.appearanceState.detailReadOpacity, min: DETAIL_READ_OPACITY_MIN,
        max: DETAIL_READ_OPACITY_MAX, step: DETAIL_READ_OPACITY_STEP,
        onCommit: (percent: number): void => {
          void this.appearancePreferencesStore().saveDetailReadOpacity(percent).catch((error: Error): void => {
            DiagnosticLogger.exception('settings_page', 'save_detail_read_opacity_failed', error)
            this.showToast(s('appearance_read_style_save_failed'))
          })
        } })
    } else if (row.key === 'reader-preload-pages') {
      SettingSlider({ sliderId: row.key + '-slider', title: this.rowTitle(row),
        header: 'aligned-list', leadingIcon: row.leadingIcon, value: this.readerPreloadPages,
        min: READER_PRELOAD_MIN_PAGES, max: READER_PRELOAD_MAX_PAGES,
        onCommit: (value: number): void => { this.saveReaderPreloadPages(value) } })
    } else if (row.key === 'library-update-source-concurrency') {
      SettingSlider({ sliderId: row.key + '-slider', title: this.rowTitle(row), subtitle: this.rowBaseDetail(row),
        leadingIcon: row.leadingIcon,
        value: normalizeLibraryUpdateSourceConcurrency(this.automationPolicy.updatePerSourceConcurrency),
        min: LIBRARY_UPDATE_SOURCE_CONCURRENCY_MIN, max: LIBRARY_UPDATE_SOURCE_CONCURRENCY_MAX,
        onCommit: (value: number): void => {
          this.saveAutomationPolicy((policy: LibraryAutomationPreferences): void => {
            policy.updatePerSourceConcurrency = normalizeLibraryUpdateSourceConcurrency(value)
          })
        } })
    } else if (row.key === 'download-concurrency') {
      SettingSlider({ sliderId: row.key + '-slider', title: this.rowTitle(row), subtitle: this.rowBaseDetail(row),
        leadingIcon: row.leadingIcon, value: this.downloadSourceConcurrencyPending ?? this.downloadSourceConcurrencyLimit,
        min: OFFLINE_DOWNLOAD_SOURCE_CONCURRENCY_MIN, max: OFFLINE_DOWNLOAD_SOURCE_CONCURRENCY_MAX,
        onCommit: (value: number) => { void this.saveDownloadSourceConcurrencyLimit(value) } })
    } else if (row.key === 'download-page-concurrency') {
      SettingSlider({ sliderId: row.key + '-slider', title: this.rowTitle(row), subtitle: this.rowBaseDetail(row),
        leadingIcon: row.leadingIcon, value: this.downloadPageConcurrency,
        min: DOWNLOAD_PAGE_CONCURRENCY_MIN, max: DOWNLOAD_PAGE_CONCURRENCY_MAX,
        onCommit: (value: number) => { void this.setDownloadPageConcurrency(value) } })
    } else if (row.key === 'app-icon') {
      ConciseListRow({ title: this.rowTitle(row),
        leadingIcon: row.leadingIcon,
        action: () => { this.handleRowClick(row) },
        titlePreviewBuilder: () => { this.AppIconRowPreview() },
      })
    } else if (row.key === 'grid-column-width' || row.key === 'download-system-notification-settings') {
      ConciseListRow({ title: this.rowTitle(row),
        leadingIcon: row.leadingIcon, subtitle: this.rowBaseDetail(row), subtitleMaxLines: 2,
        showChevron: true, action: () => { this.handleRowClick(row) } })
    } else if (row.key === 'text-ai' || row.key === 'chapter-order') {
      TextModelServiceRow({ chapter: row.key === 'chapter-order', title: this.rowTitle(row), leadingIcon: row.leadingIcon,
        action: () => { this.handleRowClick(row) } })
    } else if (row.key === 'translation-cache') {
      KomaTranslationCacheRow({ leadingIcon: row.leadingIcon })
    } else if (row.key === 'content-cache') {
      KomaPageCacheRow({ leadingIcon: row.leadingIcon })
    } else if (LIBRARY_AUTOMATION_SETTING_KEYS.includes(row.key)) {
      LibraryAutomationSettingRow({ rowKey: row.key, title: this.rowTitle(row), leadingIcon: row.leadingIcon, policy: this.automationPolicy,
        categories: this.automationCategories(), showVipBadge: this.showsVipSettingBadge(row.key),
        locked: this.settingRequiresPro(row.key), onLocked: () => { this.showToast(s('membership_pro_required')) },
        onChange: (change: (policy: LibraryAutomationPreferences) => void) => {
          if (this.settingRequiresPro(row.key)) this.showToast(s('membership_pro_required'))
          else this.saveAutomationPolicy(change)
        } })
    } else if (this.isSwitchRow(row)) {
      ConciseListRow({
        title: this.rowTitle(row),
        showVipBadge: this.showsVipSettingBadge(row.key),
        leadingIcon: row.leadingIcon,
        // The switch itself is the state affordance. Repeating “on/off” in
        // the subtitle adds noise and hides the setting's actual purpose.
        subtitle: row.key === 'download-notifications' && this.downloadNotificationsEnabled && this.downloadNotificationStatus === 'disabled'
          ? s('settings_download_notification_system_hint') :
          row.key === 'download-notifications' ? s('settings_row_download_notifications_detail') :
          row.key === 'reader-image-long-press-menu' || row.key === 'source-auto-health' ||
          row.key === 'continuation-enabled' || row.key === 'continuation-auto-install-source' ||
          row.key === 'library-chapter-count' ||
          row.key === 'library-uncategorized' || row.key === 'library-independent-private-shelf' ? this.rowBaseDetail(row) :
          row.key === 'library-background-update' && !this.libraryUpdatePreferences.autoCheckEnabled
            ? s('library_background_update_paused') : '',
        showChevron: false,
        hasSwitch: true,
        // 未开通会员时展示实际关闭状态，保存的偏好供权益恢复后继续使用。
        checked: !this.settingRequiresPro(row.key) && this.switchRowValue(row),
        switchReadOnly: this.settingRequiresPro(row.key),
        action: this.settingRequiresPro(row.key) ? () => { this.showToast(s('membership_pro_required')) } : undefined,
        // 权益锁定的开关仍需可见可点，父项依赖只在有权设置时生效。
        isEnabled: this.settingRequiresPro(row.key) ||
          ((row.key !== 'reader-volume-key-behavior' || this.readerVolumeKeyNavigationEnabled) &&
            (row.key !== 'library-background-update' || this.libraryUpdatePreferences.autoCheckEnabled) &&
            (row.key !== 'continuation-auto-install-source' || this.continuationState.enabled)),
        switchAction: (isOn: boolean) => {
          if (this.settingRequiresPro(row.key)) this.showToast(s('membership_pro_required'))
          else this.setSwitchRowValue(row, isOn)
        },
      })
    } else if (row.key === 'theme-color') {
      this.ThemeColorRow(row)
    } else if (this.isSelectionRow(row) && (this.canOpenSelectionMenu(row) || this.settingRequiresPro(row.key))) {
        ConciseListRow({
          title: this.rowTitle(row),
          showVipBadge: this.showsVipSettingBadge(row.key),
          leadingIcon: row.leadingIcon,
          subtitle: row.key === 'library-update-interval' ?
            (this.settingRequiresPro(row.key) ? '' : getLibraryUpdateNextDueLabel(this.libraryUpdatePreferences))
            : row.key === 'reader-tap-zone-preset' && this.readerTapZonePreset === 'menu_only' ? s('reader_tap_zone_menu_only_detail')
            : row.key === 'animation-speed' || row.key === 'detail-transition' || row.key === 'detail-entry-mode' || row.key === 'detail-read-position' ||
              row.key === 'auto-hide-bottom-bar' || row.key === 'reader-page-gap'
              ? this.rowBaseDetail(row) : '',
          subtitleMaxLines: row.key === 'reader-page-gap' ? 5 : 2,
          trailingText: this.rowDetail(row),
          trailingMaxLines: this.rowDetailMaxLines(row),
          trailingDropdown: true,
          showChevron: true,
          isEnabled: row.key !== 'page-mode' || !this.isReaderWebtoonLayout(),
          dropdownMenuEnabled: !this.settingRequiresPro(row.key),
          action: this.settingRequiresPro(row.key) ? () => { this.showToast(s('membership_pro_required')) } : undefined,
          dropdownMenuBuilder: (select: (action: () => void) => void) => {
            this.SettingsSelectionMenu(row, select)
          },
        })
    } else if (this.isSelectionRow(row)) {
      ConciseListRow({
        title: this.rowTitle(row),
        showVipBadge: this.showsVipSettingBadge(row.key),
        leadingIcon: row.leadingIcon,
        trailingText: this.rowDetail(row),
          trailingMaxLines: this.rowDetailMaxLines(row),
        showChevron: false,
        action: () => {
          if (this.settingRequiresPro(row.key)) this.showToast(s('membership_pro_required'))
          else this.handleRowClick(row)
        },
      })
    } else {
      ConciseListRow({
        title: this.rowTitle(row),
        leadingIcon: row.leadingIcon,
        // Keep service marks in the same 22 vp slot as the outline symbols.
        hasSourceIdentityPrefix: row.privateLibraryIcon !== undefined,
        sourceIdentityResource: row.privateLibraryIcon?.resource,
        sourceIdentityFallbackColor: row.privateLibraryIcon?.color ?? Color.Transparent,
        sourceIdentityIconSize: SETTINGS_SERVICE_ICON_SIZE,
        sourceIdentityInset: (row.privateLibraryIcon?.inset ?? 0) * SETTINGS_SERVICE_ICON_SIZE / ThemeConstants.SOURCE_LIST_ICON_SIZE,
        prefixPaddingLeft: ThemeConstants.SPACE_MD,
        trailingText: this.rowDetail(row),
        trailingMaxLines: this.rowDetailMaxLines(row),
        showVipBadge: this.showsVipSettingBadge(row.key),
        showChevron: row.key !== 'image-cache',
        action: () => {
          this.handleRowClick(row)
        },
      })
    }
  }

  @Builder
  private AppIconRowPreview() {
    if (this.appIconState.activeOption() !== undefined) {
      AppIconPreview({ option: this.appIconState.activeOption()!, iconSize: SETTINGS_APP_ICON_PREVIEW_SIZE })
    }
  }

  @Monitor('rootNavigation.visible')
  private finishSearchNavigation(): void {
    // The navigation bar can hide before the outgoing page has left the
    // screen. A quick reversal can also skip the fully hidden state.
    if (!this.rootNavigation.visible) return
    this.clearCoveredSearch()
    if (this.rebuildingCoveredRoot) {
      this.rebuildingCoveredRoot = false
      this.rootSectionFrame = undefined
      this.rootSectionCount = settingsRootSections().length
    }
  }

  private clearCoveredSearch(covered: boolean = false): void {
    const query = this.searchToClear
    this.searchToClear = undefined
    if (query !== undefined && query === this.settingsSearchText) {
      // Keep the exact previous extent behind a full-screen destination.
      // Shortening a scrolled list would clamp the offset on return.
      if (covered && this.active && (this.scroller.currentOffset().yOffset === 0 ||
        (this.rootHeightWidth === this.settingsSafeArea.windowWidthVp &&
          settingsRootSections().slice(SETTINGS_ROOT_QUICK_SECTION_COUNT)
            .every((section: SettingsPaneSection): boolean => this.rootHeights.has(section.key))))) {
        this.rebuildingCoveredRoot = true
        this.rootSectionCount = SETTINGS_ROOT_QUICK_SECTION_COUNT
        this.scheduleRootSection()
      }
      this.settingsSearchText = ''
    }
  }

  private openSearchResult(result: SettingsSearchResult): void {
    this.getUIContext().getFocusController().clearFocus()
    if ((result.row.key === 'translation' || result.row.key === 'llm-sources') &&
      this.settingRequiresPro(result.row.key)) {
      this.showToast(s('membership_pro_required'))
      return
    }
    const navigationRows: string[] = ['komga', 'kavita', 'suwayomi', 'opds', 'webdav', 'sources',
      'translation', 'llm-sources', 'text-ai', 'chapter-order', 'reader-presets', 'enhancement-models', 'diagnostics',
      'image-plugins', 'grid-column-width', 'library-categories', 'app-icon']
    // When a full-screen pane covers search, don't flash the root menu and
    // build both lists on the same frame. Wide sheets keep the root visible.
    // Backup and the two WebDAV destinations share a search return path.
    this.searchToClear = undefined
    if ((result.pane === 'reader' || result.pane === 'library') &&
      !this.rootSettingsUsesTwoColumns && !navigationRows.includes(result.row.key)) {
      this.searchToClear = this.settingsSearchText
    } else if (result.pane !== 'backup' && result.row.key !== 'webdav') {
      this.settingsSearchText = ''
    }
    // Search may navigate directly, but must never run a command or change a preference.
    if (result.row.key === 'download-management') {
      this.openRootItem('download-management')
      return
    }
    if (result.row.key === 'settings-category') {
      this.onOpenSettingsPane(result.pane)
      return
    }
    if (result.pane === 'backup') {
      this.onOpenSettingsPane('backup', result.row.key)
      return
    }
    if (navigationRows.includes(result.row.key)) {
      this.handleRowClick(result.row)
    } else {
      this.onOpenSettingsPane(result.pane, result.row.key)
    }
  }

  private positionSearchResult(area: Area): void {
    const y = Number(area.globalPosition.y)
    if (this.positionedSearchTarget || Number(area.height) <= 0 || !Number.isFinite(y)) return
    this.positionedSearchTarget = true
    const top = this.inModal ? 0 : this.settingsSafeArea.topAvoidHeight + ThemeConstants.TITLE_BAR_HEIGHT
    this.scroller.scrollBy(0, y - top - ThemeConstants.SPACE_SM)
  }

  @Builder
  private SearchResultRow(result: SettingsSearchResult) {
    if (result.row.key === 'settings-category' && result.pane === 'incognito') {
      ConciseListRow({
        title: this.rowTitle(result.row),
        subtitle: this.rowBaseDetail(result.row),
        subtitleMaxLines: 2,
        showChevron: false,
        hasSwitch: true,
        checked: this.incognito.enabled,
        switchAction: (isOn: boolean) => {
          this.settingsSearchText = ''
          this.saveIncognitoEnabled(isOn)
        },
      })
    } else {
      ConciseListRow({
        title: this.rowTitle(result.row),
        showVipBadge: this.showsVipSettingBadge(result.row.key),
        subtitle: result.row.key === 'settings-category' || result.row.key === 'download-management'
          ? this.rowBaseDetail(result.row) : this.searchResultSubtitle(result),
        subtitleMaxLines: 2,
        showChevron: true,
        action: () => { this.openSearchResult(result) },
      })
    }
  }

  private openRootItem(key: SettingsRootItemKey): void {
    if (key === 'download-management') {
      this.onOpenDownloads()
    } else {
      this.onOpenSettingsPane(key)
    }
  }

  @Builder
  private RootPaneRow(item: SettingsPaneItem) {
    if (item.key === 'incognito') {
      ConciseListRow({
        title: this.paneItemTitle(item),
        subtitle: this.paneItemDetail(item),
        leadingIcon: item.icon,
        leadingIconBackgroundColor: item.color,
        showChevron: false,
        hasSwitch: true,
        checked: this.incognito.enabled,
        switchAction: (isOn: boolean) => {
          this.saveIncognitoEnabled(isOn)
        },
      })
    } else {
      ConciseSymbolLink({
        title: this.paneItemTitle(item),
        subtitle: this.paneItemDetail(item),
        icon: item.icon,
        fill: item.color,
        action: () => {
          this.getUIContext().getFocusController().clearFocus()
          this.openRootItem(item.key)
        },
      })
    }
  }

  @Builder
  private RootItemPair(first: SettingsPaneItem, second: SettingsPaneItem | undefined) {
    WidePairRow({
      twoColumns: this.rootSettingsUsesTwoColumns,
      singleDivider: second !== undefined,
      trailingCellSurface: ThemeConstants.CARD,
      first: () => { this.RootPaneRow(first) },
      second: () => {
        if (second !== undefined) {
          this.RootPaneRow(second)
        }
      },
    })
  }

  @Computed
  get rootSettingsUsesTwoColumns(): boolean {
    // The root tab fills the main window. Use its published width before the
    // list's first layout so an intermediate full-width row is never built.
    return usesWideSettingsHome(this.settingsSafeArea.windowWidthVp)
  }

  @Builder
  private RootSection(section: SettingsPaneSection) {
    GroupedListSection() {
      if (section.items.length > 1) {
        ForEach(section.items.filter((_item: SettingsPaneItem, index: number) => index % 2 === 0),
          (item: SettingsPaneItem, row: number) => {
            this.RootItemPair(item, section.items[row * 2 + 1])
            if (row * 2 + 2 < section.items.length) {
              WidePairDivider({ twoColumns: this.rootSettingsUsesTwoColumns,
                rightMargin: this.rootSettingsUsesTwoColumns ? ThemeConstants.SPACE_LG : 0 })
            }
          }, (item: SettingsPaneItem) => item.key)
      } else {
        ForEach(section.items, (item: SettingsPaneItem, index: number) => {
          this.RootPaneRow(item)
          if (index < section.items.length - 1) {
            ListDivider()
          }
        }, (item: SettingsPaneItem) => item.key)
      }
    }
  }

  private quickActionSurfaceColor(visible: boolean): ResourceColor {
    if (visible) return ThemeConstants.CARD
    // The window also interpolates background colors during rotation. Fade
    // to the same RGB so a joining light card does not pass through grey.
    const card = componentColor(ThemeConstants.CARD, this.getUIContext())
    return ColorMetrics.rgba(card.red, card.green, card.blue, 0).color
  }

  @Builder
  private RootQuickAction(item: SettingsPaneItem) {
    GroupedListSection({ inset: this.rootSettingsUsesTwoColumns ? 0 : ThemeConstants.LIST_SECTION_INSET,
      radius: this.rootSettingsUsesTwoColumns ? ThemeConstants.GROUPED_LIST_INNER_RADIUS : ThemeConstants.RADIUS_CARD,
      surfaceColor: this.quickActionSurfaceColor(!this.rootSettingsUsesTwoColumns) }) {
      this.RootPaneRow(item)
    }
  }

  @Builder
  private RootQuickActions(first: SettingsPaneItem, second: SettingsPaneItem) {
    // The backplate joins on wide windows while the switch and download row
    // keep their own node and input state through the window's rotation.
    GroupedListSection({ inset: this.rootSettingsUsesTwoColumns ? ThemeConstants.LIST_SECTION_INSET : 0,
      radius: this.rootSettingsUsesTwoColumns ? ThemeConstants.RADIUS_CARD : 0,
      surfaceColor: this.quickActionSurfaceColor(this.rootSettingsUsesTwoColumns) }) {
      WidePairRow({ twoColumns: this.rootSettingsUsesTwoColumns, singleGap: ThemeConstants.SPACE_LG,
        first: () => { this.RootQuickAction(first) }, second: () => { this.RootQuickAction(second) } })
    }
  }

  @Builder
  private RootSettings(sections: SettingsPaneSection[]) {
    ListItem() {
      this.RootQuickActions(sections[0].items[0], sections[1].items[0])
    }
    .onAppear(() => { this.scheduleRootSection() })
    ForEach(sections.slice(SETTINGS_ROOT_QUICK_SECTION_COUNT,
      this.rebuildingCoveredRoot ? sections.length : this.rootSectionCount), (section: SettingsPaneSection, index: number) => {
      ListItem() {
        if (index + SETTINGS_ROOT_QUICK_SECTION_COUNT < this.rootSectionCount) {
          this.RootSection(section)
        } else {
          Column().width('100%').height(this.rootHeights.get(section.key) ?? 0)
        }
      }
      .onSizeChange((_before: SizeOptions, size: SizeOptions) => {
        if (index + SETTINGS_ROOT_QUICK_SECTION_COUNT >= this.rootSectionCount || !(Number(size.height) > 0)) return
        const width = this.settingsSafeArea.windowWidthVp
        if (width !== this.rootHeightWidth) {
          this.rootHeights.clear()
          this.rootHeightWidth = width
        }
        this.rootHeights.set(section.key, Number(size.height))
      })
    }, (section: SettingsPaneSection) => section.key)
  }

  @Monitor('active')
  private scheduleRootSection(): void {
    if (!this.active || this.pane !== 'root' || this.rootSectionFrame !== undefined ||
      this.rootSectionCount >= settingsRootSections().length) return
    // The quick actions keep their own list item. Append a card after each layout frame,
    // independent of scroll input, so a swipe does not trigger the remaining setup.
    const frame = new SettingsSectionFrameCallback(() => {
      if (this.rootSectionFrame !== frame) return
      this.rootSectionFrame = undefined
      if (!this.active || this.pane !== 'root') return
      this.rootSectionCount++
      this.scheduleRootSection()
    })
    this.rootSectionFrame = frame
    this.getUIContext().postFrameCallback(frame)
  }

  @Builder
  private MembershipSheet() {
    if (MEMBERSHIP_ENABLED) {
      MembershipCenter({
        navigation: this.membershipNavigation,
        appIcon: this.appIconState.activeOption() ?? APP_ICON_OPTIONS[0],
        onClose: () => { this.membershipSheet.requestClose() },
      })
    }
  }

  @Builder
  private ReaderDisplaySheet() {
    ReaderDisplaySettingsContent({ settings: this.readerPreferences.displaySettings,
      onChange: (settings: ReaderDisplaySettings): void => {
        const next = normalizeReaderPreferences(this.readerPreferences)
        next.displaySettings = settings
        this.saveImagePreferences(next)
      }, onClose: (): void => { this.readerDisplaySheetShown = false } })
  }

  @Builder
  private PaneSection(section: SettingsSection) {
    if (section.key === 'reader-images') {
      if (this.readerPreferencesReady) {
        ReaderImageSettingsContent({ preferences: this.readerPreferences, modelsRevision: this.enhancementModelsRevision,
          searchTarget: this.searchTarget,
          onSearchTargetArea: (area: Area) => { this.positionSearchResult(area) },
          onPreferencesChange: (next: ReaderPreferences) => { this.saveImagePreferences(next) },
          onOpenPlugins: (): void => { this.onOpenImagePlugins(new ImagePluginsRequest(this.readerPreferences, false,
            (next: ReaderPreferences): void => { this.saveImagePreferences(next) })) },
          onOpenModels: () => { this.onOpenSettingsPane('enhancement-models') } })
      }
    } else {
      this.Section(section)
    }
  }

  @Builder
  private PaneSettings() {
    Column({ space: ThemeConstants.SPACE_LG }) {
      ForEach(this.paneSections(), (section: SettingsSection) => {
        this.PaneSection(section)
      }, (section: SettingsSection) => `${section.key}-${section.rows.length}`)
    }
    .width('100%')
  }

  private visiblePaneSections(): SettingsSection[] {
    return this.paneSections().filter((section: SettingsSection): boolean =>
      section.key !== 'reader-images' || this.readerPreferencesReady)
  }

  private positionPaneSearchGroup(onAttach: boolean = false): void {
    if (this.pane !== 'reader' && this.pane !== 'library') return
    if (this.searchTarget.length === 0 || this.positionedSearchTarget || this.searchGroupRequested) return
    const sectionIndex = this.visiblePaneSections().findIndex((section: SettingsSection): boolean =>
      section.rows.some((row: SettingsRow): boolean => row.key === this.searchTarget))
    if (sectionIndex < 0) return
    this.searchGroupRequested = true
    // SecondaryListScaffold supplies the title reserve as the first item.
    // Start layout at the target card. The row's measured area still decides
    // its final alignment. A device-specific setting can arrive after attach.
    if (onAttach) {
      this.scroller.scrollToIndex(sectionIndex + 1, false, ScrollAlign.START)
      return
    }
    const frame = new SettingsSectionFrameCallback((): void => {
      if (this.searchGroupFrame !== frame || this.positionedSearchTarget) return
      this.searchGroupFrame = undefined
      this.scroller.scrollToIndex(sectionIndex + 1, false, ScrollAlign.START)
    })
    this.searchGroupFrame = frame
    this.getUIContext().postFrameCallback(frame)
  }

  @Builder
  private SettingsPaneItems() {
    // Keep the existing cards and spacing. Giving the List each card separately lets ArkUI
    // measure the visible groups and prepare adjacent cards while idle.
    Repeat<SettingsSection>(this.visiblePaneSections())
      .each((section: RepeatItem<SettingsSection>) => {
        ListItem() {
          this.PaneSection(section.item)
        }
        .onAppear(() => { this.positionPaneSearchGroup() })
      })
      .key((section: SettingsSection) => `${section.key}-${section.rows.length}`)
      .virtualScroll()
  }

  @Builder
  private SearchTitle() {
    Column() {
      SectionHeader({ title: s('settings_section_search_results') })
    }
    .width('100%')
    .padding({ bottom: ThemeConstants.SPACE_XS })
  }

  @Builder
  private SearchResults() {
    if (this.settingsSearchResults.length === 0) {
      ListItem() {
        GroupedListSection({ title: s('settings_section_search_results') }) {
          ConciseListRow({
            title: s('settings_search_empty_title'),
            subtitle: this.settingsSearchText,
            showChevron: false,
          })
        }
      }
    } else {
      // The keyboard can leave only a few matches visible. Keep the full
      // result order without mounting every HDS row for every keystroke.
      ListItemGroup({ header: this.SearchTitle() }) {
        Repeat<SettingsSearchResult>(this.settingsSearchResults)
          .each((result: RepeatItem<SettingsSearchResult>) => {
            ListItem() {
              GroupedListRowSurface({ first: result.index === 0,
                last: result.index === this.settingsSearchResults.length - 1 }) {
                this.SearchResultRow(result.item)
                if (result.index < this.settingsSearchResults.length - 1) { ListDivider() }
              }
            }
            // A fractional divider can overlap its neighbor by a device
            // pixel. Keep that edge in front without moving the next title.
            .zIndex(this.settingsSearchResults.length - result.index)
          })
          .key((result: SettingsSearchResult) => result.key)
          .virtualScroll({ reusable: false })
      }
    }
  }

  // The virtual list retains visible cards when the direction changes. Filter inside
  // the card so switching back from continuous reading also restores paged controls.
  private sectionRows(section: SettingsSection): SettingsRow[] {
    if ((section.key === 'reader-layout' || section.key === 'reader-operation') && this.isReaderWebtoonLayout()) {
      return section.rows.filter((row: SettingsRow): boolean => !READER_PAGED_ROW_KEYS.includes(row.key))
    }
    return section.rows
  }

  @Builder
  private Section(section: SettingsSection) {
    Column({ space: ThemeConstants.SPACE_XS }) {
      GroupedListSection({ title: section.titleKey.length > 0 ? this.sectionTitle(section) : undefined,
        inModal: this.modalGroupedCards }) {
        ForEach(this.sectionRows(section), (row: SettingsRow, index: number) => {
          if (row.key === this.searchTarget) {
            Column() { this.SectionRow(row) }
              .width('100%')
              .onAreaChange((_old: Area, area: Area) => { this.positionSearchResult(area) })
          } else {
            this.SectionRow(row)
          }
          if (index < this.sectionRows(section).length - 1) {
            ListDivider()
          }
        }, (row: SettingsRow) => row.key)
      }
    }
    .width('100%')
  }

  @Builder
  private SettingsContent() {
    if (this.pane === 'app-icon' && AppIconSettings.supported()) {
      AppIconPicker({ inModal: this.inModal })
    } else if (this.pane === 'diagnostics') {
      DiagnosticsSettingsContent({ onOpenCollapsingCategoriesLab: this.onOpenCollapsingCategoriesLab })
    } else if (this.pane === 'grid-column-width') {
      LibraryGridWidthSettings()
    } else if (this.pane === 'translation') {
      KomaTranslationSettingsContent({ inModal: this.inModal, onClose: () => { this.onClosePane() },
        titleAction: this.formTitleAction,
        onModelPage: this.onModelPage, onOpenSources: () => { this.onOpenSettingsPane('llm-sources') } })
    } else if (this.pane === 'text-ai') {
      TextAiSettingsContent({ inModal: this.inModal, onModelPage: this.onModelPage,
        onOpenSources: () => { this.onOpenSettingsPane('llm-sources') } })
    } else if (this.pane === 'chapter-order') {
      ChapterOrderSettingsContent({ inModal: this.inModal, onModelPage: this.onModelPage,
        onOpenTextAi: () => { this.onOpenSettingsPane('text-ai') },
        onOpenSources: () => { this.onOpenSettingsPane('llm-sources') } })
    } else if (this.pane === 'llm-sources') {
      KomaTranslationSourcesContent({ inModal: this.inModal, titleAction: this.modelSourcesTitleAction,
        pushPage: this.onModelPage, popPage: this.onClosePane })
    } else if (this.pane === 'enhancement-models') {
      if (this.readerPreferencesReady) {
        ReaderSuperResolutionModelsContent({ preferences: this.readerPreferences, modelsChanged: () => { this.onEnhancementModelsChanged() },
          onPreferencesChange: (next: ReaderPreferences) => { this.saveImagePreferences(next) } })
      }
    } else if (this.pane === 'about') {
      KomaAboutContent()
    } else {
      this.PaneSettings()
    }
  }

  @Builder
  private SettingsSearchField() {
    KomaSearchField({
      value: this.settingsSearchText,
      placeholder: s('settings_search_placeholder'),
      change: (value: string) => {
        this.settingsSearchText = value
      },
      submit: (value: string) => {
        this.settingsSearchText = value
      },
    })
      .width('100%')
  }

  @Monitor('preferencesRestoreRevision')
  private onPreferencesRestored(): void {
    this.searchPreferencesLoaded = false
    this.loadPanePreferences()
    this.loadSearchPreferences()
  }

  @Monitor('settingsSearchText')
  private loadSearchPreferences(): void {
    if (!this.settingsSearchActive || this.searchPreferencesLoaded) return
    this.searchPreferencesLoaded = true
    this.loadPreferences()
    this.loadAppearancePreferences()
    void new SourceBrowsePreferencesStore(this.context()).load().catch(() => {})
    this.loadLibraryUpdatePreferences()
    this.loadAutomationPolicy()
    this.loadDownloadQueuePreferences()
    this.loadLibraryFilterPreferences()
    this.loadTrackerPreferences()
    this.loadImageCachePreferences()
    this.loadVersion()
  }

  private loadPanePreferences(): void {
    if (this.pane === 'reader') {
      void this.preferencesStore().layoutPresets().then(items => {
        readerPresetCount.value = items.length
      }).catch((): void => { readerPresetCount.value = -1 })
    }
    if (this.pane === 'services') void new SourceBrowsePreferencesStore(this.context()).load().catch(() => {})
    if (this.pane === 'library' || this.pane === 'downloads') this.loadAutomationPolicy()
    if (this.pane === 'reader' || this.pane === 'enhancement-models' || this.pane === 'appearance') this.loadPreferences()
    if (this.pane === 'appearance') {
      this.detailReadGripAvailable = supportsMangaDetailReadGrip()
      this.loadAppearancePreferences()
      void AppIconSettings.refresh()
    }
    if (this.pane === 'library') {
      this.loadLatestLibraryUpdateSummary()
      this.loadLibraryUpdatePreferences()
      this.loadLibraryUpdateNotificationStatus()
      this.loadLibraryFilterPreferences()
    }
    if (this.pane === 'downloads') {
      this.loadDownloadQueuePreferences()
      this.loadDownloadNotificationStatus()
    }
    if (this.pane === 'tracking') this.loadTrackerPreferences()
    if (this.pane === 'storage') this.loadImageCachePreferences()
    if (this.pane === 'about') this.loadVersion()
    if (this.pane === 'root') this.loadIncognitoPreferences()
  }

  private applyLibraryFilterPreferences(preferences: LibraryFilterPreferences): void {
    this.libraryLayoutMode = preferences.layoutMode
    this.libraryViewMode = preferences.viewMode
    this.libraryListDensity = preferences.listDensity
    this.libraryGridSpacing = preferences.gridSpacing
    this.libraryLayoutMotion = preferences.layoutMotion
    this.showLibraryBadges = preferences.showBadges
    this.showLibraryChapterCount = preferences.showChapterCount
    this.showLibraryUncategorized = preferences.showUncategorized
    this.independentPrivateShelf = preferences.independentPrivateShelf
    this.randomReadingMode = preferences.randomReadingMode
    this.showLibraryContinueReadingCard = preferences.showContinueReadingCard
  }

  private saveLibraryFilterChanges(changes: LibraryFilterPreferenceChanges, failedMessage: string): void {
    const revision = ++this.libraryFilterMutationRevision
    void this.libraryFilterStore().update(changes)
      .then((preferences: LibraryFilterPreferences) => {
        if (revision === this.libraryFilterMutationRevision) this.applyLibraryFilterPreferences(preferences)
        this.onLibraryPreferencesChanged()
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings_page', 'save_library_filter_failed', '[Settings] step=save_library_filter_failed code=' + safeSettingsErrorCode(error))
        this.showToast(failedMessage)
        this.loadLibraryFilterPreferences()
      })
  }

  aboutToAppear(): void {
    if (MEMBERSHIP_ENABLED && this.pane === 'root') {
      void AppIconSettings.refresh()
      void appMembership.start(this.context())
    }
    this.modalGroupedCards = this.inModal
    this.loadPanePreferences()
    // Only the reader settings and the root search can expose this row.
    // Probing other panes would perform synchronous IPC per input device.
    if (this.pane === 'reader' || this.pane === 'root') {
      void supportsReaderSmartKeyNavigation().then((available: boolean): void => {
        this.readerSmartKeyAvailable = available
      })
    }
  }

  aboutToDisappear(): void {
    this.libraryReportRequest++
    this.rootSectionFrame = undefined
    this.searchGroupFrame = undefined
    this.downloadNotificationRefreshEpoch++
  }

  build() {
    if (this.embeddedTracking) {
      this.PaneSettings()
    } else if (this.pane === 'reader-presets') {
      ReaderPresetPanel({ management: true, scroller: this.scroller, inModal: this.inModal })
    } else if (this.pane === 'llm-sources' && this.modelSourcesTitleAction.page === 'models') {
      KomaTranslationSourcesContent({ inModal: this.inModal, titleAction: this.modelSourcesTitleAction,
        modelScroller: this.scroller, pushPage: this.onModelPage, popPage: this.onClosePane })
    } else if (this.pane !== 'reader' || this.searchTarget.length === 0 ||
      this.readerPreferencesReady || this.readerPreferencesLoadFailed) {
      // The image group can move the search destination. Attach the List
      // when the order is known, without delaying an ordinary reader entry.
      Column() {
        SecondaryListScaffold({
          scroller: this.scroller,
          onListAttach: () => { this.positionPaneSearchGroup(true) },
          onDidScroll: this.onRootScroll,
          listSpace: ThemeConstants.SPACE_LG,
          horizontalPadding: this.pane === 'grid-column-width' ? 0 : SETTINGS_LIST_HORIZONTAL_PADDING,
          inModal: this.inModal,
          bottomPadding: ThemeConstants.SPACE_XL,
          floatingTabTailPadding: this.pane === 'root' ? ThemeConstants.FLOATING_TAB_BAR_CLEARANCE : 0,
        }) {
          if (this.pane === 'root') {
            ListItem() {
              this.SettingsSearchField()
            }
            if (MEMBERSHIP_ENABLED && !this.settingsSearchActive) {
              ListItem() {
                Stack() {
                  MembershipAccountCard({
                    active: this.active,
                    appIcon: this.appIconState.activeOption() ?? APP_ICON_OPTIONS[0],
                    onAccount: () => { this.onOpenMembershipAccount() },
                    onMembership: () => {
                      if (!this.membershipSheet.canOpen) return
                      void appMembership.loadCatalog(this.context())
                      this.membershipNavigation.open({ name: MEMBERSHIP_CENTER_HOME, param: new Scroller() })
                      this.membershipSheet.open()
                    },
                  })
                  KomaManagedSheet({
                    presentation: this.membershipSheet,
                    navigation: this.membershipNavigation,
                    anchorSize: 1,
                    options: {
                      detents: [SheetSize.LARGE],
                      enableOutsideInteractive: false,
                      scrollSizeMode: ScrollSizeMode.CONTINUOUS,
                      enableFloatingDragBar: true,
                    },
                    onClosed: () => { this.membershipNavigation.reset() },
                  }) {
                    this.MembershipSheet()
                  }
                }
              }
            }
          }
          if (this.settingsSearchActive) {
            this.SearchResults()
          } else if (this.pane === 'root') {
            this.RootSettings(settingsRootSections())
          } else if (this.pane === 'reader' || this.pane === 'library') {
            this.SettingsPaneItems()
          } else {
            ListItem() {
              this.SettingsContent()
            }
          }
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.inModal ? Color.Transparent : ThemeConstants.BG_SUB)
      .onVisibleAreaChange([0], (visible: boolean, ratio: number) => {
        if (!visible && ratio === 0 && this.pane === 'root') this.clearCoveredSearch(true)
      })
      .bindSheet($$this.readerDisplaySheetShown, this.ReaderDisplaySheet, komaSheetOptions({
        detents: [SheetSize.MEDIUM, SheetSize.LARGE], showClose: false, enableOutsideInteractive: false,
        scrollSizeMode: ScrollSizeMode.CONTINUOUS, enableFloatingDragBar: true,
      }))
    }
  }
}
