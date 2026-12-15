import type { BackupContentPreferences, KomaBackupDocument } from './BackupService'
import type { PersistedLibraryStoreDocument, PersistedComic } from './LibraryPersistence'
import type { ChapterReadingState, ReaderSessionDocument, ReaderSessionDocumentSnapshot } from './ReaderSessionStore'
import type { ApplicationSettingValue, ApplicationSettingsBackup, ApplicationPreferenceBackup } from './ApplicationSettingsBackupSchema'

// File identifiers are stable across locales. Missing choices on old installations inherit the three old switches.
export const SELECTIVE_SCHEMA = 5
export const BACKUP_GROUPS: string[][] = [
  ['shelf', 'progress', 'history', 'sessions', 'bookmarks', 'notes'],
  ['covers', 'enhanced', 'books', 'crop', 'chapters', 'banners'],
  ['packages', 'sources', 'filters', 'subscriptions', 'plugins'],
  ['app', 'reader', 'favorites', 'appearance', 'library', 'downloads', 'schedule', 'local'],
  ['servers', 'tracker', 'tracking', 'queue', 'credentials']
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

export function includesAllReading(keys: string[]): boolean {
  return READING_PARTS.every((key: string): boolean => keys.includes(key))
}

export function backupParts(value: BackupContentPreferences): string[] {
  if (value.parts !== undefined) return checkedParts(value.parts)
  return STANDARD_PARTS.filter((key: string): boolean => key === 'queue' ? value.includeDownloadQueue :
    key === 'tracker' ? value.includeTrackerMappings : !SETTINGS.includes(key) || value.includeSettings)
}

export function checkedParts(keys: string[]): string[] {
  if (!Array.isArray(keys) || !keys.some((key: string): boolean => key !== 'credentials') || keys.some((key: string): boolean => !BACKUP_PARTS.includes(key)) ||
    new Set<string>(keys).size !== keys.length) throw new Error('backup_content_invalid')
  return BACKUP_PARTS.filter((key: string): boolean => keys.includes(key))
}

export function contentForParts(keys: string[]): BackupContentPreferences {
  return { parts: checkedParts(keys), includeSettings: keys.some((key: string): boolean => SETTINGS.includes(key)),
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

export interface BackupLocalChoices {
  // Keep the visibility flag readable by earlier versions of selective backup.
  miniBar: boolean
  miniBarDirect?: boolean
  section: string
}

function settingPart(name: string, key: string): string {
  switch (name) {
    case 'koma_reader_preferences_v1':
      return key === 'reader.manualCrop.v1' ? 'crop' : key === 'reader.favoriteSettings.v1' ? 'favorites' : 'books'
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
export function projectBackup(doc: KomaBackupDocument, shelf: PersistedLibraryStoreDocument): void {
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
