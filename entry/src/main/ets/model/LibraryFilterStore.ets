import { BackupRestoreActivity } from './BackupRestoreActivity'
import { LIBRARY_UNCATEGORIZED_ID } from './ComicModels'
import { connectLibraryCoverLayout } from '../state/LibraryCoverLayoutState'
import { clampLibraryGridColumnWidth } from '../utils/LibraryCoverLayout'
import { LibraryGridPreferences, LibraryGridSpacing, LibraryLayoutMotion, legacyLibraryGridPreferences,
  normalizedLibraryGridSpacing, normalizedLibraryLayoutMotion } from './LibraryGridPreferences'
import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import {
  LibraryReadStateFilter,
  LibrarySortBy,
  LibrarySortDirection,
  isLibrarySortBy,
  librarySortDirection,
  LibraryCategoryFilter,
  LibraryStore,
} from './LibraryStore'

export { LibraryGridSpacing, LibraryLayoutMotion } from './LibraryGridPreferences'

export type LibraryServerSourceFilter = string
export type LibraryRuntimeSourceFilter = string
export type LibrarySourceFilter = 'all' | 'local' | 'private' | 'komga' | 'kavita' | 'suwayomi' | 'opds' | 'webdav' | 'source_package' | LibraryServerSourceFilter | LibraryRuntimeSourceFilter
export type LibraryAvailabilityFilter = 'all' | 'downloaded' | 'fully_downloaded' | 'partially_downloaded' | 'not_downloaded'
export type LibraryMetadataStatusFilter = 'all' | 'ongoing' | 'completed' | 'hiatus' | 'cancelled' | 'unknown'
export type RandomReadingMode = 'read' | 'detail' | 'off'
export type LibraryViewMode = 'grid' | 'cover_grid' | 'list'
export const LIBRARY_VIEW_MODES: LibraryViewMode[] = ['grid', 'cover_grid', 'list']

export type LibraryLayoutMode = 'simple' | 'modern'
export const LIBRARY_LAYOUT_MODES: LibraryLayoutMode[] = ['simple', 'modern']

export function libraryLayoutModeLabelKey(mode: LibraryLayoutMode): string {
  return mode === 'modern' ? 'library_layout_modern' : 'library_layout_simple'
}

export function libraryViewModeLabelKey(mode: LibraryViewMode): string {
  if (mode === 'cover_grid') return 'library_view_mode_cover_grid'
  return mode === 'list' ? 'library_view_mode_list' : 'library_view_mode_grid'
}

export type LibraryListDensity = 'compact' | 'standard' | 'comfortable'

export interface LibrarySortSelection {
  sortBy: LibrarySortBy
  sortDirection: LibrarySortDirection
}

export interface LibraryDefaultSortPreference extends LibrarySortSelection {
  sortConfigured: boolean
}

export interface LibraryFilterPreferences extends LibraryDefaultSortPreference {
  layoutMode: LibraryLayoutMode
  viewMode: LibraryViewMode
  listDensity: LibraryListDensity
  gridSpacing: LibraryGridSpacing
  layoutMotion: LibraryLayoutMotion
  showBadges: boolean
  showChapterCount: boolean
  showUncategorized: boolean
  independentPrivateShelf: boolean
  randomReadingMode: RandomReadingMode
  showContinueReadingCard: boolean
  source: LibrarySourceFilter
  readState: LibraryReadStateFilter
  category: LibraryCategoryFilter
  availability: LibraryAvailabilityFilter
  metadataStatus: LibraryMetadataStatusFilter
}

export interface LibraryFilterPreferenceChanges {
  layoutMode?: LibraryLayoutMode
  sortBy?: LibrarySortBy
  sortDirection?: LibrarySortDirection
  viewMode?: LibraryViewMode
  listDensity?: LibraryListDensity
  gridSpacing?: LibraryGridSpacing
  layoutMotion?: LibraryLayoutMotion
  gridColumnWidth?: number
  showBadges?: boolean
  showChapterCount?: boolean
  showUncategorized?: boolean
  independentPrivateShelf?: boolean
  randomReadingMode?: RandomReadingMode
  showContinueReadingCard?: boolean
  source?: LibrarySourceFilter
  readState?: LibraryReadStateFilter
  category?: LibraryCategoryFilter
  availability?: LibraryAvailabilityFilter
  metadataStatus?: LibraryMetadataStatusFilter
}

interface LibraryFilterWrite {
  key: string
  value: preferences.ValueType
}

interface LibraryFilterPreviousValue extends LibraryFilterWrite {
  existed: boolean
}

// The preferences cache and its flush belong to one owner across page/Store instances.
const libraryFilterOperations: Map<string, Promise<void>> = new Map()

const LIBRARY_FILTER_STORE_NAME: string = 'koma_library_filter_preferences'
const LIBRARY_SORT_KEY: string = 'library.sort'
const LIBRARY_SORT_DIRECTION_KEY: string = 'library.sortDirection'
const LIBRARY_SORT_CONFIGURED_KEY: string = 'library.sortConfigured'
const LIBRARY_VIEW_MODE_KEY: string = 'library.viewMode'
const LIBRARY_LAYOUT_MODE_KEY: string = 'library.layoutMode'
const LIBRARY_LIST_DENSITY_KEY: string = 'library.listDensity'
const LIBRARY_GRID_SPACING_KEY: string = 'library.gridSpacing'
const LIBRARY_LAYOUT_MOTION_KEY: string = 'library.layoutMotion'
const LIBRARY_GRID_COLUMN_WIDTH_KEY: string = 'library.gridColumnWidth'
const LIBRARY_SHOW_BADGES_KEY: string = 'library.showBadges'
const LIBRARY_SHOW_CHAPTER_COUNT_KEY: string = 'library.showChapterCount'
const LIBRARY_SHOW_UNCATEGORIZED_KEY: string = 'library.showUncategorized'
const LIBRARY_INDEPENDENT_PRIVATE_SHELF_KEY: string = 'library.independentPrivateShelf'
const RANDOM_READING_KEY: string = 'library.randomReadingMode'
const LIBRARY_SHOW_CONTINUE_READING_CARD_KEY: string = 'library.showContinueReadingCard'
const LIBRARY_FILTER_SOURCE_KEY: string = 'library.filter.source'
const LIBRARY_FILTER_READ_STATE_KEY: string = 'library.filter.readState'
const LIBRARY_FILTER_CATEGORY_KEY: string = 'library.filter.category'
const LIBRARY_FILTER_AVAILABILITY_KEY: string = 'library.filter.availability'
const LIBRARY_FILTER_METADATA_STATUS_KEY: string = 'library.filter.metadataStatus'

// Defaults apply when there is no saved choice. Keep explicit layouts and badge settings on upgrade and restore.
export const DEFAULT_LIBRARY_FILTER_PREFERENCES: LibraryFilterPreferences = {
  sortBy: 'lastRead',
  sortDirection: 'desc',
  sortConfigured: false,
  layoutMode: 'modern',
  viewMode: 'grid',
  listDensity: 'standard',
  gridSpacing: 'standard',
  layoutMotion: 'staggered',
  showBadges: false,
  showChapterCount: false,
  showUncategorized: true,
  independentPrivateShelf: false,
  randomReadingMode: 'read',
  showContinueReadingCard: true,
  source: 'all',
  readState: 'all',
  category: 'all',
  availability: 'all',
  metadataStatus: 'all',
}

export function effectiveLibraryDefaultSort(value: LibraryDefaultSortPreference, library?: LibraryStore): LibrarySortSelection {
  // The old "All" category could store its own sort. Keep the visible sort of
  // existing libraries until the user explicitly sets a new shelf default.
  const legacy = value.sortConfigured ? undefined : library?.getCategoryDisplayStrategy('all')
  if (legacy !== undefined && legacy.followsDefaultSort !== true) {
    return { sortBy: legacy.sortBy, sortDirection: librarySortDirection(legacy.sortBy, legacy.sortDirection) }
  }
  return { sortBy: value.sortBy, sortDirection: value.sortDirection }
}

function normalizeSortBy(value: string): LibrarySortBy {
  return isLibrarySortBy(value) ? value as LibrarySortBy : 'lastRead'
}

function normalizeViewMode(value: string): LibraryViewMode {
  return LIBRARY_VIEW_MODES.find((mode: LibraryViewMode): boolean => mode === value) ?? 'grid'
}

function normalizeListDensity(value: string): LibraryListDensity {
  if (value === 'compact' || value === 'comfortable') {
    return value
  }
  return 'standard'
}

function normalizeGridColumnWidth(value: number): number {
  return Number.isFinite(value) && value > 0 ? clampLibraryGridColumnWidth(value) : 0
}

function normalizeShowBadges(value: boolean): boolean {
  return value === true
}

export function libraryServerSourceFilter(serverId: string): LibraryServerSourceFilter {
  return `server:${serverId.trim()}`
}

export function libraryRuntimeSourceFilter(sourceId: string): LibraryRuntimeSourceFilter {
  return `source:${sourceId.trim()}`
}

export function libraryServerIdFromSourceFilter(value: string): string | undefined {
  if (!value.startsWith('server:')) {
    return undefined
  }
  const serverId = value.slice('server:'.length).trim()
  return serverId.length === 0 ? undefined : serverId
}

export function libraryRuntimeIdFromSourceFilter(value: string): string | undefined {
  if (!value.startsWith('source:')) {
    return undefined
  }
  const sourceId = value.slice('source:'.length).trim()
  return sourceId.length === 0 ? undefined : sourceId
}

function normalizeSource(value: string): LibrarySourceFilter {
  if (value === 'wasm') {
    return 'source_package'
  }
  const serverId = libraryServerIdFromSourceFilter(value)
  if (serverId !== undefined) {
    return libraryServerSourceFilter(serverId)
  }
  const sourceId = libraryRuntimeIdFromSourceFilter(value)
  if (sourceId !== undefined) {
    return libraryRuntimeSourceFilter(sourceId)
  }
  if (
    value === 'local' ||
    value === 'private' ||
    value === 'komga' ||
    value === 'kavita' ||
    value === 'suwayomi' ||
    value === 'opds' ||
    value === 'webdav' ||
    value === 'source_package'
  ) {
    return value
  }
  return 'all'
}

function normalizeReadState(value: string): LibraryReadStateFilter {
  if (value === 'unread' || value === 'reading' || value === 'completed') {
    return value
  }
  return 'all'
}

function normalizeCategory(value: string, showUncategorized: boolean): LibraryCategoryFilter {
  const category = value.trim()
  if (category.length === 0 || (!showUncategorized && category === LIBRARY_UNCATEGORIZED_ID)) return 'all'
  return category
}

/** @throws 偏好读取失败时向调用者传播。 */
function readShowUncategorized(store: preferences.Preferences): boolean {
  return store.getSync(LIBRARY_SHOW_UNCATEGORIZED_KEY, DEFAULT_LIBRARY_FILTER_PREFERENCES.showUncategorized) !== false
}

function normalizeAvailability(value: string): LibraryAvailabilityFilter {
  if (value === 'downloaded' ||
    value === 'fully_downloaded' ||
    value === 'partially_downloaded' ||
    value === 'not_downloaded') {
    return value
  }
  return 'all'
}

function normalizeMetadataStatus(value: string): LibraryMetadataStatusFilter {
  if (value === 'ongoing' || value === 'completed' || value === 'hiatus' || value === 'cancelled' || value === 'unknown') {
    return value
  }
  return 'all'
}

export class LibraryFilterStore {
  private context: common.UIAbilityContext

  constructor(context: common.UIAbilityContext) {
    this.context = context
  }

  private ordered<T>(operation: () => Promise<T>): Promise<T> {
    const key = this.context.filesDir
    const previous = libraryFilterOperations.get(key) ?? Promise.resolve()
    const result = previous.then(operation)
    const settled = result.then((): void => {}, (): void => {})
    libraryFilterOperations.set(key, settled)
    void settled.then((): void => {
      if (libraryFilterOperations.get(key) === settled) libraryFilterOperations.delete(key)
    })
    return result
  }

  load(): Promise<LibraryFilterPreferences> {
    return this.ordered(async (): Promise<LibraryFilterPreferences> => {
      const store = await this.preferences()
      const migration = this.gridMigrationWrites(store)
      // Restore reload may read its already durable rollback snapshot while
      // ordinary writes are blocked. Project the legacy shape until next load.
      if (migration.length > 0 && !BackupRestoreActivity.isRestoring()) {
        await BackupRestoreActivity.runWrite(() => this.commitWrites(store, migration))
      }
      return this.readSnapshot(store)
    })
  }

  /** @throws 待读写入或偏好读取失败时向调用者传播，首帧调用方保留异步恢复。 */
  loadSync(): LibraryFilterPreferences {
    // The initial page already has an asynchronous recovery path. Do not expose
    // another writer's uncommitted Preferences cache while it awaits flush.
    if (libraryFilterOperations.has(this.context.filesDir)) throw new Error('library_filter_pending_write')
    const store = preferences.getPreferencesSync(this.context, { name: LIBRARY_FILTER_STORE_NAME })
    return this.readSnapshot(store)
  }

  /** @throws 偏好快照读取失败时向调用者传播。 */
  private readSnapshot(store: preferences.Preferences): LibraryFilterPreferences {
    const sortBy = normalizeSortBy(store.getSync(LIBRARY_SORT_KEY, DEFAULT_LIBRARY_FILTER_PREFERENCES.sortBy) as string)
    const sortDirection = librarySortDirection(sortBy, store.getSync(LIBRARY_SORT_DIRECTION_KEY, '') as string)
    const layoutMode = store.getSync(LIBRARY_LAYOUT_MODE_KEY, DEFAULT_LIBRARY_FILTER_PREFERENCES.layoutMode)
    const viewMode = store.getSync(LIBRARY_VIEW_MODE_KEY, DEFAULT_LIBRARY_FILTER_PREFERENCES.viewMode) as string
    const listDensity = store.getSync(LIBRARY_LIST_DENSITY_KEY, DEFAULT_LIBRARY_FILTER_PREFERENCES.listDensity) as string
    const showBadges = store.getSync(LIBRARY_SHOW_BADGES_KEY, DEFAULT_LIBRARY_FILTER_PREFERENCES.showBadges) as boolean
    const source = store.getSync(LIBRARY_FILTER_SOURCE_KEY, DEFAULT_LIBRARY_FILTER_PREFERENCES.source) as string
    const readState = store.getSync(LIBRARY_FILTER_READ_STATE_KEY, DEFAULT_LIBRARY_FILTER_PREFERENCES.readState) as string
    const category = store.getSync(LIBRARY_FILTER_CATEGORY_KEY, DEFAULT_LIBRARY_FILTER_PREFERENCES.category) as string
    const showUncategorized = readShowUncategorized(store)
    const randomMode = store.getSync(RANDOM_READING_KEY, 'read')

    const availability = store.getSync(LIBRARY_FILTER_AVAILABILITY_KEY, DEFAULT_LIBRARY_FILTER_PREFERENCES.availability) as string
    const metadataStatus = store.getSync(LIBRARY_FILTER_METADATA_STATUS_KEY, DEFAULT_LIBRARY_FILTER_PREFERENCES.metadataStatus) as string
    const density = normalizeListDensity(listDensity)
    // A synchronous first frame can project the old appearance without writing
    // an unflushed cache. Startup load()/the first update persist the same seed.
    const grid = this.gridSnapshot(store)
    const layout = connectLibraryCoverLayout()
    layout.gridSpacing = grid.gridSpacing
    layout.layoutMotion = normalizedLibraryLayoutMotion(store.getSync(LIBRARY_LAYOUT_MOTION_KEY,
      DEFAULT_LIBRARY_FILTER_PREFERENCES.layoutMotion) as string)
    layout.gridColumnWidth = grid.gridColumnWidth
    return {
      sortBy,
      sortDirection,
      sortConfigured: store.getSync(LIBRARY_SORT_CONFIGURED_KEY, false) === true,
      layoutMode: layoutMode === 'simple' || layoutMode === 'modern' ?
        layoutMode : DEFAULT_LIBRARY_FILTER_PREFERENCES.layoutMode,
      viewMode: normalizeViewMode(viewMode),
      listDensity: density,
      gridSpacing: grid.gridSpacing,
      layoutMotion: layout.layoutMotion,
      showBadges: normalizeShowBadges(showBadges),
      showChapterCount: store.getSync(LIBRARY_SHOW_CHAPTER_COUNT_KEY, DEFAULT_LIBRARY_FILTER_PREFERENCES.showChapterCount) === true,
      showUncategorized,
      independentPrivateShelf: store.getSync(LIBRARY_INDEPENDENT_PRIVATE_SHELF_KEY,
        DEFAULT_LIBRARY_FILTER_PREFERENCES.independentPrivateShelf) === true,
      randomReadingMode: randomMode === 'detail' || randomMode === 'off' ? randomMode : 'read',
      showContinueReadingCard: store.getSync(LIBRARY_SHOW_CONTINUE_READING_CARD_KEY,
        DEFAULT_LIBRARY_FILTER_PREFERENCES.showContinueReadingCard) !== false,
      source: normalizeSource(source),
      readState: normalizeReadState(readState),
      category: normalizeCategory(category, showUncategorized),
      availability: normalizeAvailability(availability),
      metadataStatus: normalizeMetadataStatus(metadataStatus),
    }
  }

  update(changes: LibraryFilterPreferenceChanges): Promise<LibraryFilterPreferences> {
    // Capture the caller's field intent before waiting behind another writer.
    const writes: LibraryFilterWrite[] = []
    if (changes.sortBy !== undefined) {
      writes.push({ key: LIBRARY_SORT_KEY, value: normalizeSortBy(changes.sortBy) })
      writes.push({ key: LIBRARY_SORT_CONFIGURED_KEY, value: true })
    }
    if (changes.sortDirection !== undefined) writes.push({ key: LIBRARY_SORT_DIRECTION_KEY, value: changes.sortDirection })
    if (changes.viewMode !== undefined) writes.push({ key: LIBRARY_VIEW_MODE_KEY, value: normalizeViewMode(changes.viewMode) })
    if (changes.layoutMode !== undefined) writes.push({ key: LIBRARY_LAYOUT_MODE_KEY, value: changes.layoutMode })
    if (changes.listDensity !== undefined) writes.push({ key: LIBRARY_LIST_DENSITY_KEY, value: normalizeListDensity(changes.listDensity) })
    if (changes.gridSpacing !== undefined) writes.push({ key: LIBRARY_GRID_SPACING_KEY, value: normalizedLibraryGridSpacing(changes.gridSpacing) })
    if (changes.layoutMotion !== undefined) {
      writes.push({ key: LIBRARY_LAYOUT_MOTION_KEY, value: normalizedLibraryLayoutMotion(changes.layoutMotion) })
    }
    if (changes.gridColumnWidth !== undefined) writes.push({ key: LIBRARY_GRID_COLUMN_WIDTH_KEY, value: normalizeGridColumnWidth(changes.gridColumnWidth) })
    if (changes.showBadges !== undefined) writes.push({ key: LIBRARY_SHOW_BADGES_KEY, value: normalizeShowBadges(changes.showBadges) })
    if (changes.showChapterCount !== undefined) {
      writes.push({ key: LIBRARY_SHOW_CHAPTER_COUNT_KEY, value: changes.showChapterCount })
    }
    const showUncategorized = changes.showUncategorized
    const requestedCategory = changes.category
    if (showUncategorized !== undefined) writes.push({ key: LIBRARY_SHOW_UNCATEGORIZED_KEY, value: showUncategorized })
    if (changes.independentPrivateShelf !== undefined) {
      writes.push({ key: LIBRARY_INDEPENDENT_PRIVATE_SHELF_KEY, value: changes.independentPrivateShelf })
    }
    if (changes.randomReadingMode !== undefined) {
      writes.push({ key: RANDOM_READING_KEY, value: changes.randomReadingMode })
    }
    if (changes.showContinueReadingCard !== undefined) {
      writes.push({ key: LIBRARY_SHOW_CONTINUE_READING_CARD_KEY, value: changes.showContinueReadingCard })
    }
    if (changes.source !== undefined) writes.push({ key: LIBRARY_FILTER_SOURCE_KEY, value: normalizeSource(changes.source) })
    if (changes.readState !== undefined) writes.push({ key: LIBRARY_FILTER_READ_STATE_KEY, value: normalizeReadState(changes.readState) })
    if (changes.availability !== undefined) writes.push({ key: LIBRARY_FILTER_AVAILABILITY_KEY, value: normalizeAvailability(changes.availability) })
    if (changes.metadataStatus !== undefined) writes.push({ key: LIBRARY_FILTER_METADATA_STATUS_KEY, value: normalizeMetadataStatus(changes.metadataStatus) })
    return BackupRestoreActivity.runWrite(() => this.ordered(async (): Promise<LibraryFilterPreferences> => {
      const store = await this.preferences()
      const savedCategory = store.getSync(LIBRARY_FILTER_CATEGORY_KEY, DEFAULT_LIBRARY_FILTER_PREFERENCES.category) as string
      if (requestedCategory !== undefined || (showUncategorized === false && savedCategory === LIBRARY_UNCATEGORIZED_ID)) {
        // Hide and leave the fixed view in the same preferences write.
        const category = normalizeCategory(requestedCategory ?? savedCategory, showUncategorized ?? readShowUncategorized(store))
        writes.push({ key: LIBRARY_FILTER_CATEGORY_KEY, value: category })
      }
      // Seed from the persisted OLD list value even when update precedes load.
      // Caller intent wins after migration; unrelated preferences stay untouched.
      await this.commitWrites(store, this.gridMigrationWrites(store).concat(writes))
      return this.readSnapshot(store)
    }))
  }

  /** @throws 网格偏好读取失败时向调用者传播。 */
  private gridSnapshot(store: preferences.Preferences): LibraryGridPreferences {
    const width = normalizeGridColumnWidth(store.getSync(LIBRARY_GRID_COLUMN_WIDTH_KEY, 0) as number)
    if (store.hasSync(LIBRARY_GRID_SPACING_KEY)) {
      return { gridSpacing: normalizedLibraryGridSpacing(store.getSync(LIBRARY_GRID_SPACING_KEY, 'standard') as string),
        gridColumnWidth: width }
    }
    return legacyLibraryGridPreferences(store.getSync(LIBRARY_LIST_DENSITY_KEY, 'standard') as string, width)
  }

  /** @throws 偏好迁移所需读取失败时向调用者传播。 */
  private gridMigrationWrites(store: preferences.Preferences): LibraryFilterWrite[] {
    if (store.hasSync(LIBRARY_GRID_SPACING_KEY)) return []
    const grid = this.gridSnapshot(store)
    const writes: LibraryFilterWrite[] = [{ key: LIBRARY_GRID_SPACING_KEY, value: grid.gridSpacing }]
    if (grid.gridColumnWidth > 0 && normalizeGridColumnWidth(store.getSync(LIBRARY_GRID_COLUMN_WIDTH_KEY, 0) as number) === 0) {
      writes.push({ key: LIBRARY_GRID_COLUMN_WIDTH_KEY, value: grid.gridColumnWidth })
    }
    return writes
  }

  private async commitWrites(store: preferences.Preferences, writes: LibraryFilterWrite[]): Promise<void> {
    const previous: LibraryFilterPreviousValue[] = writes.map((write: LibraryFilterWrite): LibraryFilterPreviousValue => {
      return { key: write.key, value: store.getSync(write.key, ''), existed: store.hasSync(write.key) }
    })
    try {
      for (const write of writes) await store.put(write.key, write.value)
      await store.flush()
    } catch (error) {
      let rollbackFailed = false
      // Try every saved field; never flush a partially restored preference set.
      for (const saved of previous) {
        try {
          if (saved.existed) store.putSync(saved.key, saved.value)
          else store.deleteSync(saved.key)
        } catch (_rollbackError) {
          rollbackFailed = true
        }
      }
      if (rollbackFailed) throw new Error('library_filter_rollback_failed')
      try {
        await store.flush()
      } catch (_rollbackError) {
        throw new Error('library_filter_rollback_failed')
      }
      throw error as Error
    }
  }

  /** @throws 打开书架筛选偏好失败时向调用者传播。 */
  private async preferences(): Promise<preferences.Preferences> {
    return preferences.getPreferences(this.context, LIBRARY_FILTER_STORE_NAME)
  }
}
