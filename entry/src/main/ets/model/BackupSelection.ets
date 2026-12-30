import type { BackupContentPreferences, KomaBackupDocument } from './BackupService'
import type { PersistedLibraryStoreDocument, PersistedComic } from './LibraryPersistence'
import type { ChapterReadingState, ReaderSessionDocument, ReaderSessionDocumentSnapshot } from './ReaderSessionStore'
import type { ApplicationSettingValue, ApplicationSettingsBackup, ApplicationPreferenceBackup } from './ApplicationSettingsBackupSchema'
import type { RemoteServerEndpointIdentity, RestoredSuwayomiIdentities } from './RemoteServerStore'
import type { OfflineDownloadQueueSnapshot } from './OfflineDownloadQueueStore'
import type { ReadingProgress } from './ComicModels'
import type { CropChapterRecord } from './ReaderManualCrop'

// File identifiers are stable across locales. Missing choices on old installations inherit the three old switches.
export const SELECTIVE_SCHEMA = 5
export const BACKUP_GROUPS: string[][] = [
  ['shelf', 'progress', 'history', 'footprints', 'sessions', 'bookmarks', 'notes'],
  ['covers', 'enhanced', 'books', 'crop', 'chapters', 'chapterOrders', 'banners'],
  ['packages', 'sources', 'filters', 'subscriptions', 'plugins'],
  ['app', 'reader', 'favorites', 'appearance', 'library', 'downloads', 'schedule', 'local'],
  ['servers', 'tracker', 'tracking', 'queue', 'ai', 'credentials']
]
export const BACKUP_PARTS: string[] = BACKUP_GROUPS.reduce((all: string[], group: string[]): string[] => all.concat(group), [])
const SETTINGS = ['books', 'crop', 'chapters', 'subscriptions', 'app', 'reader', 'favorites', 'appearance',
  'library', 'downloads', 'schedule', 'tracking']
export const STANDARD_PARTS = BACKUP_PARTS.filter((key: string): boolean => key !== 'local')

const SHELF_PARTS: string[] = ['shelf', 'notes', 'covers', 'enhanced']
const READING_PARTS: string[] = ['progress', 'history', 'sessions', 'bookmarks']

export function needsShelfSnapshot(keys?: string[]): boolean {
  return keys === undefined || SHELF_PARTS.some((key: string): boolean => keys.includes(key))
}

export function needsReadingSnapshot(keys?: string[]): boolean {
  return keys === undefined || READING_PARTS.some((key: string): boolean => keys.includes(key))
}

export function needsSuwayomiIdentities(keys?: string[]): boolean {
  return keys !== undefined && !keys.includes('servers') && (needsShelfSnapshot(keys) ||
    needsReadingSnapshot(keys) || keys.some((key: string): boolean =>
      ['queue', 'tracker', 'books', 'banners', 'crop', 'chapters', 'chapterOrders', 'footprints', 'credentials', 'app'].includes(key)))
}

export function includesAllReading(keys: string[]): boolean {
  return READING_PARTS.every((key: string): boolean => keys.includes(key))
}

export function backupParts(value: BackupContentPreferences): string[] {
  if (value.parts !== undefined) return checkedParts(value.parts)
  return STANDARD_PARTS.filter((key: string): boolean => key === 'queue' ? value.includeDownloadQueue :
    key === 'tracker' ? value.includeTrackerMappings : !SETTINGS.includes(key) || value.includeSettings)
}

export function checkedParts(keys: string[]): string[] {
  if (!Array.isArray(keys) || !keys.length || keys.some((key: string): boolean => !BACKUP_PARTS.includes(key)) ||
    new Set<string>(keys).size !== keys.length) throw new Error('backup_content_invalid')
  return BACKUP_PARTS.filter((key: string): boolean => keys.includes(key))
}

export function contentForParts(keys: string[]): BackupContentPreferences {
  return { parts: checkedParts(keys), includeSettings: keys.includes('sources') || keys.some((key: string): boolean => SETTINGS.includes(key)),
    includeDownloadQueue: keys.includes('queue'), includeTrackerMappings: keys.includes('tracker') }
}

export interface BackupPersonalItem {
  id: string
  personalNotes?: string
  customCoverUri?: string
  enhancedCoverUri?: string
  enhancedCoverModel?: string
  coverUri?: string
}

// Translate only identity fields from the selected snapshot. Local chapter
// progress, pending uploads and download files stay under their original keys.
// A title, note, URI or unselected backup part must never be rewritten.
export class SuwayomiBackupIds {
  private readonly identities?: RestoredSuwayomiIdentities
  private readonly used = new Set<string>()

  constructor(identities?: RestoredSuwayomiIdentities) {
    this.identities = identities
  }

  selected(rows: RemoteServerEndpointIdentity[]): RemoteServerEndpointIdentity[] {
    return rows.filter((row: RemoteServerEndpointIdentity): boolean => row.kind === 'suwayomi' && this.used.has(row.id))
  }

  server(id: string, record: boolean = true): string {
    if (this.identities?.conflicts.has(id)) throw new Error('Conflicting restored remote identity')
    const next = this.identities?.replacements.get(id) ?? id
    if (record) this.used.add(next)
    return next
  }

  key(value: string, record: boolean = true): string {
    if (!value.startsWith('suwayomi:')) return value
    const end = value.indexOf(':', 'suwayomi:'.length)
    if (end < 0) return value
    const old = value.slice('suwayomi:'.length, end)
    const next = this.server(old, record)
    return next === old ? value : 'suwayomi:' + next + value.slice(end)
  }

  private position(row: ReadingProgress): void {
    row.comicId = this.key(row.comicId)
    row.chapterId = this.key(row.chapterId)
    if (row.pageId) row.pageId = this.key(row.pageId)
  }

  private shelf(row: PersistedComic): void {
    if (!row.id.startsWith('suwayomi:')) return
    row.id = this.key(row.id)
    if (!this.identities) return
    row.sourcePath = this.key(row.sourcePath)
    if (row.remoteServerId) row.remoteServerId = this.server(row.remoteServerId)
    const meta = row.sourceMetadata
    if (meta?.sharedChapterIds) meta.sharedChapterIds = meta.sharedChapterIds.map((id: string): string => this.key(id))
    if (meta?.excludedChapterIds) meta.excludedChapterIds = meta.excludedChapterIds.map((id: string): string => this.key(id))
    for (const chapter of row.chapters) {
      chapter.id = this.key(chapter.id)
      chapter.comicId = this.key(chapter.comicId)
      chapter.sourcePath = this.key(chapter.sourcePath)
      for (const page of chapter.pages) {
        page.id = this.key(page.id)
        page.comicId = this.key(page.comicId)
        page.chapterId = this.key(page.chapterId)
      }
    }
  }

  private preferences<T>(values: Record<string, T>): Record<string, T> {
    if (!this.identities) {
      for (const key of Object.keys(values)) this.key(key)
      return values
    }
    let changed = false
    const mapped: Record<string, T> = {}
    const seen = new Set<string>()
    for (const old of Object.keys(values)) {
      const next = this.key(old)
      if (seen.has(next)) throw new Error('Conflicting restored book preferences')
      seen.add(next)
      if (next !== old) changed = true
      mapped[next] = values[old]
    }
    return changed ? mapped : values
  }

  // The work key alone is insufficient. A manual crop stores a serialized
  // chapter template and individual page keys inside that preference.
  private cropRules(values: Record<string, Object>): void {
    for (const book of Object.keys(values)) {
      const value = values[book]
      if (typeof value !== 'string' || this.key(book) === book) continue
      const chapters = JSON.parse(value) as CropChapterRecord[]
      for (const chapter of chapters) {
        if (!chapter || typeof chapter.id !== 'string' || !Array.isArray(chapter.pages)) continue
        chapter.id = this.key(chapter.id)
        for (const page of chapter.pages) {
          if (page && typeof page.id === 'string') page.id = this.key(page.id)
        }
      }
      values[book] = JSON.stringify(chapters)
    }
  }

  // Export and import walk the same typed references, never a substring of a
  // title, URL or note. On restore call after staging covers (original keys)
  // and before mergeReading mixes device-local rows into the selected data.
  apply(doc: KomaBackupDocument, library: PersistedLibraryStoreDocument, reader: ReaderSessionDocumentSnapshot,
    keys: string[], localBooks?: Map<string, PersistedComic>): void {
    if (keys.includes('shelf')) {
      for (const row of library.comics) this.shelf(row)
    }
    if (needsShelfSnapshot(keys)) {
      const items = doc.personalItems ?? (!keys.includes('shelf') && this.identities ? library.comics : [])
      for (const item of items) {
        item.id = this.key(item.id, !localBooks || localBooks.has(this.key(item.id, false)))
      }
    }
    if (keys.includes('bookmarks')) {
      for (const mark of doc.pageBookmarks ?? []) {
        mark.comicId = this.key(mark.comicId)
        mark.chapterId = this.key(mark.chapterId)
        mark.pageKey = this.key(mark.pageKey)
      }
    }
    if (keys.includes('footprints')) {
      for (const event of doc.footprints ?? []) {
        event.comicId = this.key(event.comicId)
        event.sourceId = this.key(event.sourceId)
        event.mangaId = this.key(event.mangaId)
      }
    }
    if (keys.includes('chapterOrders')) {
      for (const order of doc.chapterOrders?.orders ?? []) {
        order.sourceId = this.key(order.sourceId)
        order.workId = this.key(order.workId)
        if (order.orderedIds) order.orderedIds = order.orderedIds.map((id: string): string => this.key(id))
        if (order.overrides) order.overrides = this.preferences(order.overrides)
        for (const op of order.proposal?.operations ?? []) {
          if (op.ids) op.ids = op.ids.map((id: string): string => this.key(id))
          if (op.after) op.after = this.key(op.after)
          if (op.titleRef) op.titleRef = this.key(op.titleRef)
          if (op.assumesSameContentAs) op.assumesSameContentAs = this.key(op.assumesSameContentAs)
        }
      }
    }
    const progress = keys.includes('progress')
    if (progress) {
      for (const row of reader.progress) this.position(row)
    }
    if (progress || keys.includes('bookmarks')) {
      for (const row of reader.chapters) {
        if (!progress && !row.bookmarked) continue
        row.comicId = this.key(row.comicId)
        row.chapterId = this.key(row.chapterId)
        if (progress && row.position) this.position(row.position)
      }
    }
    if (keys.includes('history')) {
      for (const entry of reader.remoteHistory ?? []) {
        if (entry.kind !== 'suwayomi') continue
        entry.serverId = this.server(entry.serverId)
        entry.comicId = this.key(entry.comicId)
        entry.chapterId = this.key(entry.chapterId)
      }
    }
    if (keys.includes('sessions')) {
      for (const session of reader.readingSessions ?? []) {
        session.comicId = this.key(session.comicId)
        session.chapterId = this.key(session.chapterId)
      }
    }
    // The following sections have already been restricted by filterBackupMetadata.
    if (doc.downloadQueue) {
      const queue = JSON.parse(doc.downloadQueue) as OfflineDownloadQueueSnapshot
      for (const entry of queue.entries) {
        entry.comicId = this.key(entry.comicId)
        entry.chapterId = this.key(entry.chapterId)
      }
      if (this.identities) doc.downloadQueue = JSON.stringify(queue)
    }
    for (const mapping of doc.trackerMappings ?? []) mapping.comicId = this.key(mapping.comicId)
    if (doc.bannerFilters) doc.bannerFilters = this.preferences(doc.bannerFilters)
    for (const item of doc.applicationSettings?.preferences ?? []) {
      if (!['koma_reader_preferences_v1', 'koma_chapter_list_preferences_v1', 'koma_manga_migration_v1',
        'koma_manga_synopsis_v1', 'koma_source_browse_destination_v1'].includes(item.name)) continue
      if (item.name === 'koma_manga_migration_v1' && typeof item.values['migration.suwayomi'] === 'string') {
        const original = JSON.parse(item.values['migration.suwayomi'] as string) as Record<string, Object>
        const mapped: Record<string, Object> = {}
        for (const id of Object.keys(original)) mapped[this.server(id)] = original[id]
        item.values['migration.suwayomi'] = JSON.stringify(mapped)
      }
      for (const field of Object.keys(item.values)) {
        if (!['books', 'crop', 'chapters', 'sources'].includes(settingPart(item.name, field))) continue
        const value = item.values[field]
        if (typeof value !== 'string' || !value.includes('suwayomi:')) continue
        const values = JSON.parse(value) as Record<string, Object>
        if (this.identities && field === 'reader.manualCrop.v1') this.cropRules(values)
        const mapped = this.preferences(values)
        if (mapped !== values) item.values[field] = JSON.stringify(mapped)
      }
    }
  }
}

export interface BackupLocalChoices {
  // Keep the visibility flag readable by earlier versions of selective backup.
  miniBar: boolean
  miniBarDirect?: boolean
  section: string
}

function settingPart(name: string, key: string): string {
  switch (name) {
    case 'koma_reader_preferences_v1':
      if (key === 'reader.layoutPresets.v1') return 'reader'
      return key === 'reader.manualCrop.v1' ? 'crop' : key === 'reader.favoriteSettings.v1' ? 'favorites' : 'books'
    case 'koma_source_browse_destination_v1': return 'sources'
    case 'koma_manga_synopsis_v1': return 'books'
    case 'koma_chapter_list_preferences_v1': return 'chapters'
    case 'koma_source_package_manager_v1': return 'subscriptions'
    case 'koma_appearance_preferences_v1': return 'appearance'
    case 'koma_library_filter_preferences':
    case 'koma_library_update_preferences_v1':
    case 'koma_library_automation_v1': return 'library'
    case 'koma_download_notifications_v1':
    case 'koma_download_format_v1': return 'downloads'
    case 'koma_backup_content_v1':
    case 'koma_backup_automatic_v1': return 'schedule'
    case 'koma_reader_remote_image_cache_v1': return 'reader'
    default: return 'app'
  }
}

// Filter explicit resets as well as values. Omission must never delete the destination preference.
function filterSettings(data: ApplicationSettingsBackup, keys: string[]): void {
  data.preferences = data.preferences.filter((item: ApplicationPreferenceBackup): boolean => {
    const selected: Record<string, ApplicationSettingValue> = {}
    for (const key of Object.keys(item.values)) {
      if (keys.includes(settingPart(item.name, key))) selected[key] = item.values[key]
    }
    item.values = selected
    item.clearedKeys = item.clearedKeys?.filter((key: string): boolean => keys.includes(settingPart(item.name, key)))
    return Object.keys(item.values).length > 0 || (item.clearedKeys?.length ?? 0) > 0
  })
  if (!keys.includes('downloads')) data.downloadPreferences = undefined
}

export function filterBackupMetadata(doc: KomaBackupDocument, keys: string[]): void {
  if (!keys.includes('packages')) doc.sourcePackages = undefined
  if (!keys.includes('sources')) {
    doc.sourceSettings = undefined
    doc.sourceSettingObservations = undefined
  }
  if (!keys.includes('filters')) doc.sourceFilterPreferences = undefined
  if (!keys.includes('plugins')) doc.imageRules = undefined
  if (!keys.includes('banners')) doc.bannerFilters = undefined
  if (!keys.includes('reader')) doc.settings = undefined
  if (!keys.includes('subscriptions')) doc.sourceIndexUrl = undefined
  if (!keys.includes('tracking')) doc.trackerSyncPreferences = undefined
  if (!keys.includes('tracker')) doc.trackerMappings = undefined
  if (!keys.includes('queue')) doc.downloadQueue = undefined
  if (!keys.includes('local')) doc.localChoices = undefined
  if (!keys.includes('servers')) doc.remoteServers = undefined
  if (!keys.includes('chapterOrders')) doc.chapterOrders = undefined
  if (!keys.includes('footprints')) doc.footprints = undefined
  if (!keys.includes('bookmarks')) doc.pageBookmarks = undefined
  if (!keys.includes('ai')) doc.aiConfiguration = undefined
  if (!keys.includes('credentials')) doc.sensitiveData = undefined
  if (doc.applicationSettings !== undefined) {
    filterSettings(doc.applicationSettings, keys)
    if (!doc.applicationSettings.preferences.length && !doc.applicationSettings.downloadPreferences) doc.applicationSettings = undefined
  }
}

function bookmarkOnly(row: ChapterReadingState): ChapterReadingState {
  return { comicId: row.comicId, chapterId: row.chapterId, isRead: false, bookmarked: true, updatedAt: row.updatedAt }
}

// Run in both export workers after the durable snapshot and before encoding. A personal-only file
// contains stable IDs, never the catalog, chapter URLs or original device file paths.
export function projectBackup(doc: KomaBackupDocument, shelf: PersistedLibraryStoreDocument,
  candidates?: RemoteServerEndpointIdentity[]): void {
  if (doc.parts === undefined) return
  const keys = checkedParts(doc.parts)
  filterBackupMetadata(doc, keys)
  const personal: BackupPersonalItem[] = []
  for (const comic of shelf.comics) {
    if (!keys.includes('notes')) comic.personalNotes = undefined
    if (comic.customCoverUri) {
      if (!keys.includes('covers')) {
        comic.coverUri = comic.sourceCoverUri
        comic.customCoverUri = undefined
        comic.sourceCoverUri = undefined
      } else {
        comic.customCoverUri = 'attachment'
        comic.coverUri = 'attachment'
      }
    }
    if (!keys.includes('enhanced')) {
      comic.enhancedCoverUri = undefined
      comic.enhancedCoverModel = undefined
    } else if (comic.enhancedCoverUri) comic.enhancedCoverUri = 'attachment'
    if (!keys.includes('shelf') && (comic.personalNotes || comic.customCoverUri || comic.enhancedCoverUri)) {
      personal.push({ id: comic.id, personalNotes: comic.personalNotes, customCoverUri: comic.customCoverUri,
        enhancedCoverUri: comic.enhancedCoverUri, enhancedCoverModel: comic.enhancedCoverModel })
    }
  }
  if (!keys.includes('shelf')) {
    const empty: PersistedLibraryStoreDocument = { schemaVersion: shelf.schemaVersion, comics: [] }
    doc.libraryStore = JSON.stringify(empty)
    doc.localLibraryMetadata = undefined
    if (personal.length) doc.personalItems = personal
  } else doc.libraryStore = JSON.stringify(shelf)
  const reader = JSON.parse(doc.readingProgress) as ReaderSessionDocument
  reader.syncActions = undefined
  reader.syncPositions = undefined
  if (!keys.includes('sessions')) reader.readingSessions = undefined
  if (!keys.includes('history')) {
    reader.sourceHistory = undefined
    reader.remoteHistory = undefined
  }
  if (!keys.includes('progress')) {
    reader.progress = []
    reader.chapters = keys.includes('bookmarks') ?
      reader.chapters?.filter((row: ChapterReadingState): boolean => row.bookmarked === true).map(bookmarkOnly) : []
  } else if (!keys.includes('bookmarks')) {
    reader.chapters?.forEach((row: ChapterReadingState): void => { row.bookmarked = undefined })
  }
  doc.readingProgress = JSON.stringify(reader)
  doc.suwayomiIdentities = undefined
  if (candidates?.length && needsSuwayomiIdentities(keys)) {
    const ids = new SuwayomiBackupIds()
    const snapshot: ReaderSessionDocumentSnapshot = { progress: reader.progress, chapters: reader.chapters ?? [],
      remoteHistory: reader.remoteHistory, sourceHistory: reader.sourceHistory ?? [], readingSessions: reader.readingSessions }
    ids.apply(doc, shelf, snapshot, keys)
    if (keys.includes('credentials') && doc.sensitiveData?.remoteServers?.suwayomi) {
      ids.server(doc.sensitiveData.remoteServers.suwayomi.server.id)
    }
    const selected = ids.selected(candidates)
    if (selected.length) doc.suwayomiIdentities = selected
  }
}

export function mergeReading(current: ReaderSessionDocumentSnapshot, incoming: ReaderSessionDocumentSnapshot,
  keys: string[]): ReaderSessionDocumentSnapshot {
  if (includesAllReading(keys)) return incoming
  const progress = keys.includes('progress') ? incoming : current
  const history = keys.includes('history') ? incoming : current
  const bookmarks = keys.includes('bookmarks') ? incoming : current
  if (progress !== bookmarks) {
    const pending = new Map<string, ChapterReadingState>()
    for (const row of bookmarks.chapters) {
      if (row.bookmarked) pending.set(JSON.stringify([row.comicId, row.chapterId]), row)
    }
    for (const row of progress.chapters) {
      const marked = pending.delete(JSON.stringify([row.comicId, row.chapterId]))
      row.bookmarked = marked || (progress === current && row.bookmarked === true)
    }
    pending.forEach((row: ChapterReadingState): void => { progress.chapters.push(bookmarkOnly(row)) })
  }
  progress.sourceHistory = history.sourceHistory
  progress.remoteHistory = history.remoteHistory
  progress.readingSessions = keys.includes('sessions') ? incoming.readingSessions : current.readingSessions
  return progress
}

export function mergePersonal(target: PersistedComic, source: BackupPersonalItem, keys: string[]): void {
  if (keys.includes('notes') && source.personalNotes !== undefined) target.personalNotes = source.personalNotes
  if (keys.includes('covers') && source.customCoverUri) {
    if (!target.customCoverUri) target.sourceCoverUri = target.coverUri
    target.customCoverUri = source.customCoverUri
    target.coverUri = source.customCoverUri
  }
  if (keys.includes('enhanced') && source.enhancedCoverUri) {
    target.enhancedCoverUri = source.enhancedCoverUri
    target.enhancedCoverModel = source.enhancedCoverModel
  }
}
