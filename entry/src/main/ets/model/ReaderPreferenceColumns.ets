import type { relationalStore } from '@kit.ArkData'
import { booleanValue, LocalColumnValue, LocalDataRows, textColumn } from './LocalDataRows'
import { ReaderDisplaySettings, ReaderFilterBlendMode, ReaderPaperTexturePreset,
  parseReaderDisplaySettings } from './ReaderDisplaySettings'

export const READER_GLOBAL_DOMAIN = 'preferences/koma_reader_preferences_v1/'
const DISPLAY_KEY = 'reader.displaySettings'

interface ReaderPreferenceField {
  key: string
  column: string
  type: string
}

const fields: ReaderPreferenceField[] = [
  { key: 'reader.pageMode', column: 'page_mode', type: 'string' },
  { key: 'reader.readingDirection', column: 'reading_direction', type: 'string' },
  { key: 'reader.themeMode', column: 'theme_mode', type: 'string' },
  { key: 'reader.backgroundMode', column: 'background_mode', type: 'string' },
  { key: 'reader.showProgressControls', column: 'show_progress_controls', type: 'boolean' },
  { key: 'reader.keepScreenAwake', column: 'keep_screen_awake', type: 'boolean' },
  { key: 'reader.screenOrientation', column: 'screen_orientation', type: 'string' },
  { key: 'reader.fullscreen', column: 'fullscreen', type: 'boolean' },
  { key: 'reader.imageFitMode', column: 'image_fit_mode', type: 'string' },
  { key: 'reader.imageScalingQuality', column: 'image_scaling_quality', type: 'string' },
  { key: 'reader.showPageNumber', column: 'show_page_number', type: 'boolean' },
  { key: 'reader.showEnhancementIndicator', column: 'show_enhancement_indicator', type: 'boolean' },
  { key: 'reader.showReaderClock', column: 'show_reader_clock', type: 'boolean' },
  { key: 'reader.showReaderBattery', column: 'show_reader_battery', type: 'boolean' },
  { key: 'reader.pageTurnAnimation', column: 'page_turn_animation', type: 'boolean' },
  { key: 'reader.doubleTapZoomEnabled', column: 'double_tap_zoom_enabled', type: 'boolean' },
  { key: 'reader.imageLongPressMenuEnabled', column: 'image_long_press_menu_enabled', type: 'boolean' },
  { key: 'reader.doubleTapIntervalMs', column: 'double_tap_interval_ms', type: 'number' },
  { key: 'reader.autoPageSeconds', column: 'auto_page_seconds', type: 'number' },
  { key: 'reader.preloadPages', column: 'preload_pages', type: 'number' },
  { key: 'reader.preloadWifiOnly', column: 'preload_wifi_only', type: 'boolean' },
  { key: 'reader.spreadLayoutMode', column: 'spread_layout_mode', type: 'string' },
  { key: 'reader.columnMode', column: 'column_mode', type: 'string' },
  { key: 'reader.tapZonePreset', column: 'tap_zone_preset', type: 'string' },
  { key: 'reader.tapZoneInvert', column: 'tap_zone_invert', type: 'string' },
  { key: 'reader.pageGapMode', column: 'page_gap_mode', type: 'string' },
  { key: 'reader.continuousPageGapMode', column: 'continuous_page_gap_mode', type: 'string' },
  { key: 'reader.webtoonWidth', column: 'webtoon_width', type: 'number' },
  { key: 'reader.imageScaleType', column: 'image_scale_type', type: 'number' },
  { key: 'reader.zoomStart', column: 'zoom_start', type: 'number' },
  { key: 'reader.webtoonTurnDistance', column: 'webtoon_turn_distance', type: 'number' },
  { key: 'reader.bannerFilter', column: 'banner_filter', type: 'string' },
  { key: 'reader.trimPageMarginsEnabled', column: 'trim_page_margins_enabled', type: 'boolean' },
  { key: 'reader.cropStrength', column: 'crop_strength', type: 'string' },
  { key: 'reader.superResolutionEnabled', column: 'super_resolution_enabled', type: 'boolean' },
  { key: 'reader.superResolutionModel', column: 'super_resolution_model', type: 'string' },
  { key: 'reader.superResolutionBackend', column: 'super_resolution_backend', type: 'string' },
  { key: 'reader.superResolutionMaxHeight', column: 'super_resolution_max_height', type: 'number' },
  { key: 'reader.superResolutionInputPercent', column: 'super_resolution_input_percent', type: 'number' },
  { key: 'reader.readerImplementation', column: 'reader_implementation', type: 'string' },
  { key: 'reader.wideImageMode', column: 'wide_image_mode', type: 'string' },
  { key: 'reader.volumeKeyNavigationEnabled', column: 'volume_key_navigation_enabled', type: 'boolean' },
  { key: 'reader.eyeGazePageTurnEnabled', column: 'eye_gaze_page_turn_enabled', type: 'boolean' },
  { key: 'reader.smartKeyPageTurnEnabled', column: 'smart_key_page_turn_enabled', type: 'boolean' },
  { key: 'reader.volumeKeyBehavior', column: 'volume_key_behavior', type: 'string' },
]

const PAPER_TEXTURE_FIELDS: ReaderPreferenceField[] = [
  { key: 'paperTexture', column: 'display_paper_texture', type: 'string' },
  { key: 'paperTextureStrength', column: 'display_paper_texture_strength', type: 'number' },
]

export const READER_PRESETS_KEY = 'reader.layoutPresets.v1'
export const PRESET_NAME_LIMIT = 32
// Only these values travel from a template to a book. New reader options stay inherited by default.
export const PRESET_LAYOUT_KEYS: string[] = ['pageMode', 'readingDirection', 'spreadLayoutMode', 'wideImageMode',
  'imageScaleType', 'zoomStart', 'pageGapMode', 'continuousPageGapMode', 'webtoonWidth',
  'trimPageMarginsEnabled', 'cropStrength']
export const PRESET_FIELDS: ReaderPreferenceField[] = [
  { key: 'name', column: 'name', type: 'string' },
  { key: 'sortOrder', column: 'sort_order', type: 'number' },
  { key: 'createdAt', column: 'created_at', type: 'number' },
  { key: 'updatedAt', column: 'updated_at', type: 'number' },
]
for (const key of PRESET_LAYOUT_KEYS) {
  const source = fields.find((item: ReaderPreferenceField): boolean => item.key === 'reader.' + key)
  if (source === undefined) throw new Error('missing_reader_layout_column')
  PRESET_FIELDS.push({ key, column: source.column, type: source.type })
}
export const CREATE_READER_PRESETS = 'CREATE TABLE IF NOT EXISTS reader_layout_presets (' +
  'id TEXT PRIMARY KEY NOT NULL, ' + PRESET_FIELDS.map((item: ReaderPreferenceField): string =>
    item.column + ' ' + sqlType(item.type) + ' NOT NULL').join(', ') + ')'

export const READER_FAVORITE_SETTINGS_KEY = 'reader.favoriteSettings.v1'
export const BOOK_READER_PREFERENCES_KEY = 'reader.bookOverrides.v1'
export const BOOK_READER_PREFERENCE_FIELDS: ReaderPreferenceField[] = fields.filter(
  (field: ReaderPreferenceField): boolean => !['reader.pageMode', 'reader.readingDirection', 'reader.columnMode',
    'reader.themeMode', 'reader.bannerFilter', 'reader.readerImplementation'].includes(field.key))
  .map((field: ReaderPreferenceField): ReaderPreferenceField => ({
    key: field.key.substring('reader.'.length), column: field.column, type: field.type,
  }))

// Display controls inherit independently, including the individual filter sliders.
export const BOOK_READER_DISPLAY_FIELDS: ReaderPreferenceField[] = [
  { key: 'brightnessEnabled', column: 'display_brightness_enabled', type: 'boolean' },
  { key: 'brightness', column: 'display_brightness', type: 'number' },
  { key: 'hdrBrightnessEnabled', column: 'display_hdr_brightness_enabled', type: 'boolean' },
  { key: 'filterEnabled', column: 'display_filter_enabled', type: 'boolean' },
  { key: 'red', column: 'display_red', type: 'number' },
  { key: 'green', column: 'display_green', type: 'number' },
  { key: 'blue', column: 'display_blue', type: 'number' },
  { key: 'alpha', column: 'display_alpha', type: 'number' },
  { key: 'blendMode', column: 'display_blend_mode', type: 'string' },
  { key: 'grayscale', column: 'display_grayscale', type: 'boolean' },
  { key: 'inverted', column: 'display_inverted', type: 'boolean' },
  ...PAPER_TEXTURE_FIELDS,
]
const DISPLAY_COLUMNS = BOOK_READER_DISPLAY_FIELDS.map((field: ReaderPreferenceField): string => field.column)

// The wire/book mode table still holds the old pair. Keep the exact pair that
// was projected for a local partial choice so a different incoming pair wins.
export const BOOK_READER_MODE_FIELDS: ReaderPreferenceField[] = [
  { key: 'projectedMode', column: 'projected_mode', type: 'string' },
  { key: 'projectedDirection', column: 'projected_direction', type: 'string' },
  { key: 'inheritMode', column: 'inherit_mode', type: 'boolean' },
  { key: 'inheritDirection', column: 'inherit_direction', type: 'boolean' },
]

export const BOOK_READER_FIELDS = BOOK_READER_PREFERENCE_FIELDS.concat(BOOK_READER_DISPLAY_FIELDS, BOOK_READER_MODE_FIELDS)
export const CREATE_BOOK_READER_PREFERENCES = 'CREATE TABLE IF NOT EXISTS book_reader_preferences (' +
  'comic_id TEXT PRIMARY KEY NOT NULL, ' + BOOK_READER_FIELDS.map((field: ReaderPreferenceField): string =>
    field.column + ' ' + sqlType(field.type)).join(', ') + ')'

/** @throws 读取或扩展偏好表失败时向迁移事务所有者传播。 */
export async function addLocalReaderPreferenceColumns(transaction: relationalStore.Transaction): Promise<void> {
  const addedFields = fields.filter((field: ReaderPreferenceField): boolean =>
    field.key === 'reader.imageLongPressMenuEnabled' || field.key === 'reader.continuousPageGapMode' ||
    field.key === 'reader.webtoonWidth' || field.key === 'reader.webtoonTurnDistance' ||
    field.key === 'reader.imageScaleType' || field.key === 'reader.zoomStart' ||
    field.key === 'reader.superResolutionInputPercent' ||
    field.key === 'reader.showEnhancementIndicator' || field.key === 'reader.showReaderClock' ||
    field.key === 'reader.showReaderBattery')
    .concat(PAPER_TEXTURE_FIELDS)
  for (const table of ['reader_preferences', 'book_reader_preferences']) {
    const existing = new Set<string>()
    const columns = await transaction.querySql('PRAGMA table_info(' + table + ')')
    try {
      while (columns.goToNextRow()) existing.add(columns.getString(1))
    } finally {
      columns.close()
    }
    // NULL leaves the previous defaults and per-field work inheritance intact.
    for (const field of addedFields) {
      if (!existing.has(field.column)) {
        await transaction.execute('ALTER TABLE ' + table + ' ADD COLUMN ' + field.column + ' ' + sqlType(field.type))
      }
    }
  }
}

function sqlType(type: string): string {
  if (type === 'number') return 'REAL'
  return type === 'boolean' ? 'INTEGER' : 'TEXT'
}

export const READER_SHARED_KEYS: string[] = ['reader.pageMode', 'reader.readingDirection', 'reader.imageFitMode',
  'reader.showPageNumber', 'reader.pageTurnAnimation']
const SHARED_FIELDS = fields.filter((field: ReaderPreferenceField): boolean => READER_SHARED_KEYS.includes(field.key))
const LOCAL_FIELDS = fields.filter((field: ReaderPreferenceField): boolean =>
  !READER_SHARED_KEYS.includes(field.key) || field.key === 'reader.pageMode')

export function isDeviceLocalReaderPageMode(mode: Object | null | undefined): boolean {
  return mode === 'auto_page' || mode === 'horizontal_continuous_scroll'
}

export interface ReaderBookModeRow {
  comicId: string
  pageMode?: string
  readingDirection?: string
}

function bookModeTable(name: string): LocalDataRows<ReaderBookModeRow> {
  return new LocalDataRows<ReaderBookModeRow>(name, ['comic_id'], ['page_mode', 'reading_direction'],
    'storage_order, comic_id',
    (mode: ReaderBookModeRow): LocalColumnValue[] => [mode.comicId, mode.pageMode ?? null, mode.readingDirection ?? null],
    (row: relationalStore.ResultSet): ReaderBookModeRow => {
      return { comicId: row.getString(0), pageMode: textColumn(row, 1), readingDirection: textColumn(row, 2) }
    })
}

/** @throws 本机与共享模式必须一起读完整，不能用半份记录覆盖数据库。 */
export function readReaderBookModes(store: relationalStore.RdbStore): ReaderBookModeRow[] {
  return bookModeTable('book_reader_modes_all').readComplete(store)
}

interface BookModeLocation {
  eligible: boolean
  shared: boolean
  local: boolean
}

/** Resolve the same shelf/history/chapter evidence as a single-book edit.
 * Read both current locations, including any overlap from cloud recovery.
 * @throws 身份或分表位置读取不完整时中止，不能将缺少的结果当作本机书。 */
function bookModeLocations(store: relationalStore.RdbStore, rows: ReaderBookModeRow[]): Map<string, BookModeLocation> {
  const ids = rows.map((row: ReaderBookModeRow): string => row.comicId)
  const slots = '(?)' + ', (?)'.repeat(ids.length - 1)
  const result = store.querySqlSync('WITH requested(comic_id) AS (VALUES ' + slots + ') SELECT r.comic_id, ' +
    'EXISTS (SELECT 1 FROM shelf_works WHERE comic_id = r.comic_id) OR ' +
    'EXISTS (SELECT 1 FROM reader_source_history WHERE comic_id = r.comic_id) OR ' +
    'EXISTS (SELECT 1 FROM reader_chapter_states WHERE comic_id = r.comic_id), ' +
    'EXISTS (SELECT 1 FROM book_reader_modes WHERE comic_id = r.comic_id), ' +
    'EXISTS (SELECT 1 FROM book_reader_modes_local WHERE comic_id = r.comic_id) FROM requested r', ids)
  const matches = new Map<string, BookModeLocation>()
  try {
    while (result.goToNextRow()) {
      matches.set(result.getString(0), { eligible: result.getLong(1) !== 0, shared: result.getLong(2) !== 0,
        local: result.getLong(3) !== 0 })
    }
    if (matches.size !== ids.length || result.rowCount !== ids.length) throw new Error('incomplete_local_rows')
  } finally {
    result.close()
  }
  return matches
}


/** @throws 删除失败时由设置事务回滚。 */
function removeBookModes(store: relationalStore.RdbStore, table: string, ids: string[]): void {
  if (ids.length === 0) return
  const slots = '?' + ', ?'.repeat(ids.length - 1)
  store.executeSync('DELETE FROM ' + table + ' WHERE comic_id IN (' + slots + ')', ids)
}

/** Keep the order of moves between tables: storage_order is the rowid in
 * each table. Grouping all local writes ahead of all shared writes could
 * change the next assigned rowid after a move deletes a table's last row.
 * @throws 变更中任意查询或写入失败时，和全局设置一起回滚。 */
export function writeReaderBookModes(store: relationalStore.RdbStore, removed: string[], changes: ReaderBookModeRow[]): void {
  for (let start = 0; start < removed.length; start += 900) {
    const ids = removed.slice(start, start + 900)
    removeBookModes(store, 'book_reader_modes', ids)
    removeBookModes(store, 'book_reader_modes_local', ids)
  }
  if (changes.length === 0) return
  const shared = bookModeTable('book_reader_modes')
  const local = bookModeTable('book_reader_modes_local')
  for (let start = 0; start < changes.length; start += 300) {
    const batch = changes.slice(start, start + 300)
    const locations = bookModeLocations(store, batch)
    const sharedRows: ReaderBookModeRow[] = []
    const localRows: ReaderBookModeRow[] = []
    const removeShared: string[] = []
    const removeLocal: string[] = []
    const flush = (): void => {
      shared.putMany(store, sharedRows)
      local.putMany(store, localRows)
      removeBookModes(store, 'book_reader_modes', removeShared)
      removeBookModes(store, 'book_reader_modes_local', removeLocal)
      sharedRows.length = 0
      localRows.length = 0
      removeShared.length = 0
      removeLocal.length = 0
    }
    for (const row of batch) {
      const location = locations.get(row.comicId)
      if (location === undefined) throw new Error('incomplete_local_rows')
      if (location.eligible && !isDeviceLocalReaderPageMode(row.pageMode)) {
        if (!location.shared && removeShared.length > 0) flush()
        sharedRows.push(row)
        if (location.local) removeLocal.push(row.comicId)
      } else {
        if (!location.local && removeLocal.length > 0) flush()
        localRows.push(row)
        if (location.shared) removeShared.push(row.comicId)
      }
    }
    flush()
  }
}

// The shared table keeps the older clients' page modes. New layouts that
// project to single-page are kept in the device table.
export const CREATE_READER_PREFERENCES = 'CREATE TABLE IF NOT EXISTS reader_preferences (' +
  'id INTEGER PRIMARY KEY CHECK (id = 1), ' +
  LOCAL_FIELDS.map((field: ReaderPreferenceField): string => field.column + ' ' + sqlType(field.type)).join(', ') + ', ' +
  BOOK_READER_DISPLAY_FIELDS.map((field: ReaderPreferenceField): string =>
    field.column + (field.type === 'string' ? ' TEXT' : ' INTEGER'))
    .join(', ') + ')'

export const CREATE_READER_SHARED_PREFERENCES = 'CREATE TABLE IF NOT EXISTS reader_shared_preferences (' +
  'id INTEGER PRIMARY KEY, ' +
  SHARED_FIELDS.map((field: ReaderPreferenceField): string => field.column + ' ' + sqlType(field.type)).join(', ') + ')'

export interface ReaderPreferenceWrite {
  sql: string
  values: LocalColumnValue[]
}

function upsert(columns: string[], table: string = 'reader_preferences'): string {
  return 'INSERT INTO ' + table + ' (id, ' + columns.join(', ') + ') VALUES (1, ' +
    columns.map((): string => '?').join(', ') + ') ON CONFLICT(id) DO UPDATE SET ' +
    columns.map((column: string): string => column + '=excluded.' + column).join(', ')
}

export function readerPreferenceWrites(key: string, raw?: string): ReaderPreferenceWrite[] | undefined {
  if (key !== DISPLAY_KEY) {
    const field = fields.find((item: ReaderPreferenceField): boolean => item.key === key)
    if (field === undefined) return undefined
    const parsed = raw === undefined ? null : JSON.parse(raw) as Object
    let value: LocalColumnValue = null
    if (field.type === 'boolean' && typeof parsed === 'boolean') value = booleanValue(parsed)
    if (field.type === 'number' && typeof parsed === 'number') value = parsed
    if (field.type === 'string' && typeof parsed === 'string') value = parsed
    if (!READER_SHARED_KEYS.includes(key)) return [{ sql: upsert([field.column]), values: [value] }]
    const sharedSql = upsert([field.column], 'reader_shared_preferences')
    if (key !== 'reader.pageMode') return [{ sql: sharedSql, values: [value] }]
    const local = isDeviceLocalReaderPageMode(value)
    return [
      { sql: upsert([field.column]), values: [local ? value : null] },
      { sql: sharedSql, values: [local ? 'single_page' : value] },
    ]
  }
  if (raw === undefined) return [{ sql: upsert(DISPLAY_COLUMNS), values: DISPLAY_COLUMNS.map((): LocalColumnValue => null) }]
  // The Preferences and backup formats supply display settings as an encoded string.
  const display = parseReaderDisplaySettings(JSON.parse(raw) as string)
  return [{ sql: upsert(DISPLAY_COLUMNS), values: [
    booleanValue(display.brightnessEnabled), display.brightness, booleanValue(display.hdrBrightnessEnabled),
    booleanValue(display.filterEnabled), display.red, display.green, display.blue, display.alpha, display.blendMode,
    booleanValue(display.grayscale), booleanValue(display.inverted), display.paperTexture, display.paperTextureStrength,
  ] }]
}

/** @throws 查询、读取或关闭游标失败时向调用者传播，不把失败视为默认偏好。 */
export function readReaderPreferenceColumns(store: relationalStore.RdbStore, key?: string): Map<string, string> {
  const values = new Map<string, string>()
  const selected = key === undefined ? fields : fields.filter((field: ReaderPreferenceField): boolean => field.key === key)
  const readDisplay = key === undefined || key === DISPLAY_KEY
  const columns = selected.map((field: ReaderPreferenceField): string => {
    if (field.key === 'reader.pageMode') return 'COALESCE(l.page_mode, s.page_mode)'
    return (READER_SHARED_KEYS.includes(field.key) ? 's.' : 'l.') + field.column
  })
  if (readDisplay) columns.push(...DISPLAY_COLUMNS.map((column: string): string => 'l.' + column))
  if (columns.length === 0) return values
  const row = store.querySqlSync('SELECT ' + columns.join(', ') + ' FROM (SELECT 1 AS id) p ' +
    'LEFT JOIN reader_preferences l ON l.id = p.id LEFT JOIN reader_shared_preferences s ON s.id = p.id')
  try {
    if (!row.goToNextRow()) return values
    selected.forEach((field: ReaderPreferenceField, index: number): void => {
      if (row.isColumnNull(index)) return
      if (field.type === 'boolean') values.set(field.key, row.getLong(index) === 0 ? 'false' : 'true')
      else if (field.type === 'number') values.set(field.key, JSON.stringify(row.getDouble(index)))
      else values.set(field.key, JSON.stringify(row.getString(index)))
    })
    const offset = selected.length
    if (readDisplay && !row.isColumnNull(offset)) {
      const display = new ReaderDisplaySettings()
      display.brightnessEnabled = row.getLong(offset) !== 0
      display.brightness = row.getLong(offset + 1)
      display.hdrBrightnessEnabled = row.getLong(offset + 2) !== 0
      display.filterEnabled = row.getLong(offset + 3) !== 0
      display.red = row.getLong(offset + 4)
      display.green = row.getLong(offset + 5)
      display.blue = row.getLong(offset + 6)
      display.alpha = row.getLong(offset + 7)
      display.blendMode = row.getString(offset + 8) as ReaderFilterBlendMode
      display.grayscale = row.getLong(offset + 9) !== 0
      display.inverted = row.getLong(offset + 10) !== 0
      if (!row.isColumnNull(offset + 11)) display.paperTexture = row.getString(offset + 11) as ReaderPaperTexturePreset
      if (!row.isColumnNull(offset + 12)) display.paperTextureStrength = row.getLong(offset + 12)
      values.set(DISPLAY_KEY, JSON.stringify(JSON.stringify(display)))
    }
    return values
  } finally { row.close() }
}

/** @throws 查询或迁移阅读偏好失败时向事务所有者传播。 */
export async function migrateSharedReaderPreferences(transaction: relationalStore.Transaction): Promise<void> {
  const result = await transaction.querySql('PRAGMA table_info(reader_preferences)')
  let previousLayout = false
  try {
    while (result.goToNextRow()) {
      if (result.getString(1) === 'reading_direction') previousLayout = true
    }
  } finally { result.close() }
  if (!previousLayout) return
  const columns = SHARED_FIELDS.map((field: ReaderPreferenceField): string => field.column)
  const previous = columns.map((column: string): string => column === 'page_mode' ?
    "CASE WHEN page_mode = 'auto_page' THEN 'single_page' ELSE page_mode END" : column)
  // A legacy row with only device settings must not create an empty cloud
  // record that can win over the other device's existing reading settings.
  await transaction.execute('INSERT INTO reader_shared_preferences (id, ' + columns.join(', ') + ') SELECT id, ' +
    previous.join(', ') + ' FROM reader_preferences WHERE ' + columns.map(column => column + ' IS NOT NULL').join(' OR '))
  await transaction.execute("UPDATE reader_preferences SET page_mode = NULL WHERE page_mode <> 'auto_page'")
  for (const column of columns) {
    if (column !== 'page_mode') await transaction.execute('ALTER TABLE reader_preferences DROP COLUMN ' + column)
  }
}

/** Convert version 5 reader settings inside the rename transaction. */
/** @throws 读取或复制阅读偏好失败时向迁移事务所有者传播。 */
export async function copyReaderPreferenceColumns(transaction: relationalStore.Transaction): Promise<void> {
  const result = await transaction.querySql('SELECT preference_id, value_kind, value_text, value_number, value_boolean ' +
    'FROM typed_local_preferences WHERE domain = ?', [READER_GLOBAL_DOMAIN])
  const writes = new Map<string, ReaderPreferenceWrite[]>()
  try {
    while (result.goToNextRow()) {
      const key = result.getString(0)
      const kind = result.getString(1)
      const encoded = kind === 'string' ? JSON.stringify(result.getString(2)) :
        (kind === 'number' ? JSON.stringify(result.getDouble(3)) :
          (kind === 'boolean' ? JSON.stringify(result.getLong(4) !== 0) : undefined))
      const write = readerPreferenceWrites(key, encoded)
      if (write !== undefined) writes.set(key, write)
    }
  } finally { result.close() }
  for (const key of writes.keys()) {
    const operations = writes.get(key) ?? []
    for (const write of operations) await transaction.execute(write.sql, write.values)
    await transaction.execute('DELETE FROM typed_local_preferences WHERE domain = ? AND preference_id = ?',
      [READER_GLOBAL_DOMAIN, key])
  }
}
