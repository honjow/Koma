import { SOURCE_AUTO_HEALTH_ENABLED, SOURCE_AUTO_HEALTH_INTERVAL, SOURCE_AUTO_HEALTH_INTERVAL_OPTIONS,
  SOURCE_BROWSE_HIDE_IN_LIBRARY, SOURCE_BROWSE_PREFERENCES } from './SourceBrowsePreferenceValues'
import { APPEARANCE_PREFERENCES_STORE_NAME, ACCENT_COLOR_KEY, ACCENT_FAVORITES_KEY, AUTO_HIDE_BOTTOM_BAR_KEY,
  ANIMATION_SPEED_KEY, isAnimationSpeed, BOTTOM_BAR_DISPLAY_MODE_KEY, DOUBLE_BACK_TO_EXIT_KEY, DETAIL_TRANSITION_MODE_KEY, DETAIL_ENTRY_MODE_KEY,
  DETAIL_READ_POSITION_KEY, DETAIL_READ_STYLE_KEY, DETAIL_READ_OPACITY_KEY, isDetailReadOpacity,
  MangaDetailEntryMode, MangaDetailTransitionMode, MangaDetailReadStyle, isMangaDetailReadPosition } from './AppearancePreferenceValues'
import { isBottomBarDisplayMode } from './BottomBarDisplayMode'
import { SEARCH_MATCH_MODES, SearchMatchMode } from './SearchMatchMode'
import { DOWNLOAD_FORMAT_PREFERENCES_STORE_NAME, DOWNLOAD_SAVE_AS_CBZ_KEY,
  DOWNLOAD_PAGE_CONCURRENCY_KEY, isDownloadPageConcurrency } from './DownloadFormatPreferences'
import { decodePreferenceRecordMap, migratedBackupPreference, readerManualCropRecords } from './MigratedPreferenceRecords'
import { PRESET_FIELDS, PRESET_NAME_LIMIT, READER_PRESETS_KEY, BOOK_READER_PREFERENCES_KEY, READER_FAVORITE_SETTINGS_KEY } from './ReaderPreferenceColumns'
import { isValidHttpUrl, normalizeIndexUrl, parseSavedSourceIndexRepositories, SourceIndexRepository } from '../sourceRuntime/SourceIndexMetadata'

export type ApplicationSettingValue = string | number | boolean
export interface ApplicationPreferenceBackup {
  name: string
  values: Record<string, ApplicationSettingValue>
  clearedKeys?: string[]
}
export interface BackupDownloadPreferences {
  foregroundConcurrencyLimit: number
  wifiOnly: boolean
}
export interface ApplicationSettingsBackup {
  schemaVersion: number
  preferences: ApplicationPreferenceBackup[]
  downloadPreferences?: BackupDownloadPreferences
}

// Portable user choices only. Runtime history, credentials, permissions, cache
// contents and download pause/work state are not application preferences.
export const PORTABLE_FIELDS: Record<string, string[]> = {
  'koma_source_catalog_filters_v1': ['catalog.filters', 'browse.showRecentSources', 'catalog.collapsedLanguages'],
  'koma_source_browse_destination_v1': [''],
  'koma_manga_synopsis_v1': [''],
  'koma_membership_preferences': ['hide_vip_badges'],
  'koma_cover_enhancement_preferences_v1': ['coverEnhancement.lastModel'],
  'koma_chapter_list_preferences_v1': ['chapterList.overrides.v1'],
  'koma_library_automation_v1': ['automation.policy'],
  'koma_app_preferences_v1': ['app.language'],
  'koma_source_browse_preferences_v1': [SOURCE_BROWSE_HIDE_IN_LIBRARY, SOURCE_AUTO_HEALTH_ENABLED, SOURCE_AUTO_HEALTH_INTERVAL],
  'koma_continuation_preferences_v1': ['continuation.enabled', 'continuation.autoInstallMissingSource'],
  // Keep accepting the alert style in older backups. The system now owns sound and vibration.
  'koma_download_format_v1': [DOWNLOAD_SAVE_AS_CBZ_KEY, DOWNLOAD_PAGE_CONCURRENCY_KEY],
  'koma_download_notifications_v1': ['download.notifications.enabled', 'download.notifications.sound'],
  'koma_appearance_preferences_v1': [
    ACCENT_COLOR_KEY, ACCENT_FAVORITES_KEY, AUTO_HIDE_BOTTOM_BAR_KEY, BOTTOM_BAR_DISPLAY_MODE_KEY, DOUBLE_BACK_TO_EXIT_KEY,
    ANIMATION_SPEED_KEY, DETAIL_TRANSITION_MODE_KEY, DETAIL_ENTRY_MODE_KEY, DETAIL_READ_POSITION_KEY, DETAIL_READ_STYLE_KEY, DETAIL_READ_OPACITY_KEY,
  ],
  'koma_library_filter_preferences': [
    'library.sort', 'library.sortDirection', 'library.sortConfigured', 'library.viewMode', 'library.layoutMode', 'library.listDensity',
    'library.gridSpacing', 'library.layoutMotion', 'library.showBadges', 'library.showChapterCount', 'library.showUncategorized',
    'library.independentPrivateShelf',
    'library.showContinueReadingCard', 'library.randomReadingMode',
    'library.filter.source', 'library.filter.readState', 'library.filter.category',
    'library.filter.availability', 'library.filter.metadataStatus', 'library.gridColumnWidth',
  ],
  'koma_library_update_preferences_v1': [
    'libraryUpdate.autoCheckEnabled', 'libraryUpdate.intervalHours', 'libraryUpdate.foregroundOnly',
  ],
  'koma_reader_remote_image_cache_v1': [
    'readerRemoteImageCache.maxBytes', 'readerRemoteImageCache.autoCleanEnabled',
  ],
  'koma_backup_automatic_v1': [
    'backup.automatic.enabled', 'backup.automatic.intervalHours', 'backup.automatic.retentionCount', 'backup.automatic.backgroundEnabled',
  ],
  'koma_backup_content_v1': [
    'backup.content.includeSettings', 'backup.content.includeDownloadQueue', 'backup.content.includeTrackerMappings', 'backup.content.parts',
  ],
  // Global ReaderPreferences stay in the existing settings field.
  'koma_reader_preferences_v1': ['reader.seriesModeOverrides.v1', BOOK_READER_PREFERENCES_KEY,
    readerManualCropRecords.key, READER_FAVORITE_SETTINGS_KEY, READER_PRESETS_KEY],
  'koma_manga_migration_v1': ['migration.selectedSources', 'migration.matchOptions', 'migration.suwayomi'],
  'koma_source_package_manager_v1': ['source_index.repositories.v1', 'source_index.url'],
  'koma_search_history_v1': ['search.source.filter', 'search.results.only', 'search.match.mode'],
}
export const APPLICATION_SETTINGS_BACKUP_STORES: string[] = Object.keys(PORTABLE_FIELDS)

// The owner persists the part array as CSV. Validate its shape without
// rejecting identifiers from a newer app; only known parts can be executed.
export function savedBackupParts(value: string): string[] {
  if (!value) return []
  const items = value.split(',')
  if (items.length > 256 || items.some((key: string): boolean => !/^[A-Za-z][A-Za-z0-9_-]{0,79}$/.test(key)) ||
    new Set<string>(items).size !== items.length) throw new Error('backup_application_settings_invalid')
  return items
}

function validateStringList(raw: Object): void {
  if (!Array.isArray(raw) || (raw as string[]).some((item: string): boolean =>
    typeof item !== 'string' || !item.trim() || /[\r\n\0]/.test(item)) ||
    new Set<string>(raw as string[]).size !== raw.length) throw new Error('backup_application_settings_invalid')
}

function validateServerMigration(value: ApplicationSettingValue): void {
  if (typeof value !== 'string') throw new Error('backup_application_settings_invalid')
  const entries = JSON.parse(value) as Record<string, Record<string, Object>>
  if (!entries || typeof entries !== 'object' || Array.isArray(entries)) throw new Error('backup_application_settings_invalid')
  for (const id of Object.keys(entries)) {
    const row = entries[id]
    if (!id.startsWith('suwayomi-') || !row || typeof row !== 'object' || Array.isArray(row) ||
      Object.keys(row).some((key: string): boolean => !['sources', 'options'].includes(key))) {
      throw new Error('backup_application_settings_invalid')
    }
    if (row['sources'] !== undefined) validateStringList(row['sources'])
    if (row['options'] !== undefined) {
      checkPortableValue('koma_manga_migration_v1', 'migration.matchOptions', JSON.stringify(row['options']))
    }
  }
}

function checkPortableValue(name: string, key: string, value: ApplicationSettingValue): void {
  if (key === 'backup.content.parts') {
    if (typeof value !== 'string') throw new Error('backup_application_settings_invalid')
    savedBackupParts(value)
  } else if (key === 'browse.showRecentSources' || key === 'hide_vip_badges') {
    if (typeof value !== 'boolean') throw new Error('backup_application_settings_invalid')
  } else if (key === 'catalog.collapsedLanguages') {
    if (typeof value !== 'string') throw new Error('backup_application_settings_invalid')
    validateStringList(JSON.parse(value) as Object)
  } else if (key === 'coverEnhancement.lastModel') {
    if (typeof value !== 'string' || !value.trim() || value.length > 256 || /[\r\n\0]/.test(value)) {
      throw new Error('backup_application_settings_invalid')
    }
  } else if (key === 'migration.suwayomi') {
    validateServerMigration(value)
  } else if (name === 'koma_source_browse_destination_v1' || name === 'koma_manga_synopsis_v1') {
    decodePreferenceRecordMap(value)?.forEach((raw: string, id: string): void => {
      const item = JSON.parse(raw) as Object
      if (!id.trim() || ['__proto__', 'constructor', 'prototype'].includes(id) ||
        (name === 'koma_manga_synopsis_v1' ? typeof item !== 'boolean' :
          typeof item !== 'string' || item.length > 2048 || /[\r\n\0]/.test(item))) throw new Error('backup_application_settings_invalid')
    })
  } else if (name === DOWNLOAD_FORMAT_PREFERENCES_STORE_NAME && key === DOWNLOAD_PAGE_CONCURRENCY_KEY) {
    if (typeof value !== 'number' || !isDownloadPageConcurrency(value)) {
      throw new Error('backup_application_settings_invalid')
    }
  } else if (name === SOURCE_BROWSE_PREFERENCES && key === SOURCE_AUTO_HEALTH_INTERVAL) {
    if (typeof value !== 'number' || !SOURCE_AUTO_HEALTH_INTERVAL_OPTIONS.includes(value)) {
      throw new Error('backup_application_settings_invalid')
    }
  } else if (name === SOURCE_BROWSE_PREFERENCES || name === 'koma_continuation_preferences_v1' ||
    name === DOWNLOAD_FORMAT_PREFERENCES_STORE_NAME) {
    if (typeof value !== 'boolean') throw new Error('backup_application_settings_invalid')
  } else if (name === readerManualCropRecords.name && key === READER_PRESETS_KEY) {
    const presets = decodePreferenceRecordMap(value)
    const orders = new Set<number>()
    presets?.forEach((raw: string, id: string): void => {
      const item = JSON.parse(raw) as Record<string, Object>
      if (!/^layout-[a-z0-9-]{1,80}$/.test(id) || !item || Object.keys(item).length !== PRESET_FIELDS.length ||
        PRESET_FIELDS.some(field => typeof item[field.key] !== field.type)) throw new Error('backup_application_settings_invalid')
      const nameValue = item['name'] as string
      const order = item['sortOrder'] as number
      const width = item['webtoonWidth'] as number
      const scale = item['imageScaleType'] as number
      const zoom = item['zoomStart'] as number
      if (!nameValue || nameValue.trim() !== nameValue || nameValue.length > PRESET_NAME_LIMIT || /[\r\n\0]/.test(nameValue) ||
        !Number.isSafeInteger(order) || order < 0 || order >= (presets?.size ?? 0) || orders.has(order) ||
        !Number.isSafeInteger(item['createdAt'] as number) || !Number.isSafeInteger(item['updatedAt'] as number) ||
        !['single_page', 'double_page', 'auto_page', 'continuous_scroll', 'horizontal_continuous_scroll',
          'vertical_page'].includes(item['pageMode'] as string) ||
        !['left_to_right', 'right_to_left', 'webtoon'].includes(item['readingDirection'] as string) ||
        !['split', 'joined'].includes(item['spreadLayoutMode'] as string) ||
        !['keep_single', 'split_wide_pages', 'rotate_wide_pages'].includes(item['wideImageMode'] as string) ||
        !['none', 'compact', 'normal', 'wide'].includes(item['pageGapMode'] as string) ||
        !['none', 'compact', 'normal', 'wide'].includes(item['continuousPageGapMode'] as string) ||
        !['standard', 'conservative', 'strong'].includes(item['cropStrength'] as string) ||
        width < 20 || width > 100 || width % 10 !== 0 || !Number.isInteger(scale) || scale < 1 || scale > 6 ||
        !Number.isInteger(zoom) || zoom < 1 || zoom > 4) throw new Error('backup_application_settings_invalid')
      orders.add(order)
    })
  } else if (name === readerManualCropRecords.name && key === readerManualCropRecords.key) {
    for (const raw of decodePreferenceRecordMap(value)?.values() ?? []) {
      const serialized = JSON.parse(raw) as Object
      if (typeof serialized !== 'string' || !Array.isArray(JSON.parse(serialized) as Object)) {
        throw new Error('backup_application_settings_invalid')
      }
    }
  } else if (migratedBackupPreference(name, key) !== undefined) {
    decodePreferenceRecordMap(value)
  } else if (name === 'koma_library_filter_preferences' && key === 'library.gridColumnWidth') {
    if (typeof value !== 'number' || value < 0) throw new Error('backup_application_settings_invalid')
  } else if (name === 'koma_library_filter_preferences' && key === 'library.gridSpacing') {
    if (value !== 'compact' && value !== 'standard' && value !== 'comfortable') throw new Error('backup_application_settings_invalid')
  } else if (name === 'koma_library_filter_preferences' && key === 'library.randomReadingMode') {
    if (value !== 'read' && value !== 'detail' && value !== 'off') throw new Error('backup_application_settings_invalid')
  } else if (name === 'koma_library_filter_preferences' && key === 'library.layoutMotion') {
    if (value !== 'staggered' && value !== 'synchronized' && value !== 'off') throw new Error('backup_application_settings_invalid')
  } else if (name === 'koma_download_notifications_v1') {
    if (key === 'download.notifications.enabled' && typeof value !== 'boolean') throw new Error('backup_application_settings_invalid')
    if (key === 'download.notifications.sound' && (typeof value !== 'string' ||
      !['silent', 'sound', 'vibrate', 'sound_vibrate'].includes(value))) throw new Error('backup_application_settings_invalid')
  } else if (name === APPEARANCE_PREFERENCES_STORE_NAME && key === DETAIL_TRANSITION_MODE_KEY) {
    if (value !== MangaDetailTransitionMode.SYSTEM && value !== MangaDetailTransitionMode.SEAMLESS &&
      value !== MangaDetailTransitionMode.COVER_EXPAND) throw new Error('backup_application_settings_invalid')
  } else if (name === APPEARANCE_PREFERENCES_STORE_NAME && key === ANIMATION_SPEED_KEY) {
    if (!isAnimationSpeed(value)) throw new Error('backup_application_settings_invalid')
  } else if (name === APPEARANCE_PREFERENCES_STORE_NAME && key === DETAIL_ENTRY_MODE_KEY) {
    if (value !== MangaDetailEntryMode.AUTO && value !== MangaDetailEntryMode.STANDARD &&
      value !== MangaDetailEntryMode.SMOOTH) throw new Error('backup_application_settings_invalid')
  } else if (name === APPEARANCE_PREFERENCES_STORE_NAME && key === DETAIL_READ_STYLE_KEY) {
    if (value !== MangaDetailReadStyle.TINTED && value !== MangaDetailReadStyle.THEMED) {
      throw new Error('backup_application_settings_invalid')
    }
  } else if (name === APPEARANCE_PREFERENCES_STORE_NAME && key === DETAIL_READ_OPACITY_KEY) {
    if (!isDetailReadOpacity(value)) throw new Error('backup_application_settings_invalid')
  } else if (name === APPEARANCE_PREFERENCES_STORE_NAME && key === DETAIL_READ_POSITION_KEY) {
    if (!isMangaDetailReadPosition(value)) throw new Error('backup_application_settings_invalid')
  } else if (name === APPEARANCE_PREFERENCES_STORE_NAME && key === BOTTOM_BAR_DISPLAY_MODE_KEY) {
    if (!isBottomBarDisplayMode(value)) throw new Error('backup_application_settings_invalid')
  } else if (name === APPEARANCE_PREFERENCES_STORE_NAME &&
    (key === AUTO_HIDE_BOTTOM_BAR_KEY || key === DOUBLE_BACK_TO_EXIT_KEY)) {
    if (typeof value !== 'boolean') throw new Error('backup_application_settings_invalid')
  } else if (name === 'koma_manga_migration_v1') {
    if (typeof value !== 'string') throw new Error('backup_application_settings_invalid')
    const parsed = JSON.parse(value) as Object
    if (key === 'migration.selectedSources') {
      if (!Array.isArray(parsed) || (parsed as Object[]).some((item: Object): boolean =>
        typeof item !== 'string' || item.trim().length === 0)) throw new Error('backup_application_settings_invalid')
    } else {
      if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) throw new Error('backup_application_settings_invalid')
      const options = parsed as Record<string, Object>
      if (Object.keys(options).some((option: string): boolean =>
        !['deepSearch', 'prioritizeChapters'].includes(option) || typeof options[option] !== 'boolean')) {
        throw new Error('backup_application_settings_invalid')
      }
    }
  } else if (name === 'koma_search_history_v1') {
    if (key === 'search.match.mode') {
      if (!SEARCH_MATCH_MODES.includes(value as SearchMatchMode)) throw new Error('backup_application_settings_invalid')
    } else if (typeof value !== 'string' || !(key === 'search.results.only' ? ['true', 'false'] :
      ['all', 'local', 'private', 'source', 'wasm']).includes(value)) throw new Error('backup_application_settings_invalid')
  } else if (name === 'koma_source_package_manager_v1') {
    if (typeof value !== 'string') throw new Error('backup_application_settings_invalid')
    if (key === 'source_index.repositories.v1') {
      if (!Array.isArray(JSON.parse(value))) throw new Error('backup_application_settings_invalid')
      parseSavedSourceIndexRepositories(value, '')
    } else if (value !== '' && !isValidHttpUrl(value)) throw new Error('backup_application_settings_invalid')
  }
}

export function checkedApplicationSettingsBackup(
  value: ApplicationSettingsBackup | undefined,
): ApplicationSettingsBackup | undefined {
  if (value === undefined) return undefined
  if (value === null || (value.schemaVersion !== 1 && value.schemaVersion !== 2) || !Array.isArray(value.preferences)) {
    throw new Error('backup_application_settings_invalid')
  }
  const seen = new Set<string>()
  for (let index = 0; index < value.preferences.length; index += 1) {
    const snapshot = value.preferences[index]
    const fields = snapshot === null ? undefined : PORTABLE_FIELDS[snapshot.name]
    if (!Array.isArray(fields) || seen.has(snapshot.name) || snapshot.values === null ||
      typeof snapshot.values !== 'object' || Array.isArray(snapshot.values)) {
      throw new Error('backup_application_settings_invalid')
    }
    seen.add(snapshot.name)
    const keys = Object.keys(snapshot.values)
    if (value.schemaVersion === 2) {
      if (!Array.isArray(snapshot.clearedKeys) || snapshot.clearedKeys.some((key: string, index: number): boolean =>
        !fields.includes(key) || keys.includes(key) || snapshot.clearedKeys?.indexOf(key) !== index)) {
        throw new Error('backup_application_settings_invalid')
      }
    } else if (snapshot.clearedKeys !== undefined) {
      throw new Error('backup_application_settings_invalid')
    }
    for (let fieldIndex = 0; fieldIndex < keys.length; fieldIndex += 1) {
      const key = keys[fieldIndex]
      const item = snapshot.values[key]
      if (!fields.includes(key) || (typeof item !== 'string' && typeof item !== 'boolean' &&
        !(typeof item === 'number' && Number.isFinite(item)))) {
        throw new Error('backup_application_settings_invalid')
      }
      try { checkPortableValue(snapshot.name, key, item) }
      catch (_error) { throw new Error('backup_application_settings_invalid') }
    }
    if (value.schemaVersion === 2 && snapshot.name === 'koma_source_package_manager_v1') {
      if (!(keys.includes('source_index.repositories.v1') || snapshot.clearedKeys?.includes('source_index.repositories.v1')) ||
        !(keys.includes('source_index.url') || snapshot.clearedKeys?.includes('source_index.url'))) {
        throw new Error('backup_application_settings_invalid')
      }
      const list = parseSavedSourceIndexRepositories(snapshot.values['source_index.repositories.v1'] ?? '[]', '')
      const primary = snapshot.values['source_index.url']
      if (typeof primary === 'string' && primary !== '' &&
        !list.some((item: SourceIndexRepository): boolean => item.url === normalizeIndexUrl(primary))) throw new Error('backup_application_settings_invalid')
    }
  }
  const download = value.downloadPreferences
  if (download !== undefined && (download === null ||
    typeof download.foregroundConcurrencyLimit !== 'number' ||
    !Number.isFinite(download.foregroundConcurrencyLimit) || typeof download.wifiOnly !== 'boolean')) {
    throw new Error('backup_application_settings_invalid')
  }
  return value
}

export function countApplicationSettings(value: ApplicationSettingsBackup | undefined): number {
  if (value === undefined) return 0
  return value.preferences.reduce((count: number, snapshot: ApplicationPreferenceBackup): number =>
    count + Object.keys(snapshot.values).length + (snapshot.clearedKeys?.length ?? 0),
    value.downloadPreferences === undefined ? 0 : 2)
}
