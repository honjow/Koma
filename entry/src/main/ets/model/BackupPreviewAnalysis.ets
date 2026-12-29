import type { BackupPersonalItem } from './BackupSelection'
import { checkedParts, SELECTIVE_SCHEMA } from './BackupSelection'
import { BACKUP_ENCRYPTED_CONTENT_SCHEMA_VERSION } from './BackupEncryptionService'
import { checkedApplicationSettingsBackup, countApplicationSettings } from './ApplicationSettingsBackupSchema'
import { normalizeBannerOverrides, validateImageRuleConfiguration } from './ImageBannerRules'
import {
  PersistedLibraryStoreDocument,
  validateLibraryStoreDocument,
} from './LibraryPersistence'
import type { ReaderPreferences } from './ReaderPreferencesStore'
import { ComicTrackerMapping, normalizeComicTrackerMappings } from './TrackerModels'
import { OfflineDownloadStatus } from './OfflineDownloadStore'
import {
  DEFAULT_OFFLINE_DOWNLOAD_QUEUE_PREFERENCES,
  normalizeDownloadSourceConcurrency,
  OFFLINE_DOWNLOAD_QUEUE_SCHEMA_VERSION,
  OfflineDownloadQueueEntry,
  OfflineDownloadQueuePreferences,
  normalizeOfflineDownloadFailureReasonCode,
} from './OfflineDownloadQueueStore'
import { BackupJsonStringChunks, parseBackupPreviewObject } from './BackupDocumentJson'
import type { BackupEncryptionMetadata, BackupImportPreview, BackupTrackerSyncPreferences, KomaBackupDocument } from './BackupService'

export const BACKUP_SCHEMA_VERSION: number = 3
export const BACKUP_ENCRYPTED_SCHEMA_VERSION: number = BACKUP_ENCRYPTED_CONTENT_SCHEMA_VERSION
export const BACKUP_SCHEMA_VERSION_V2: number = 2
export const BACKUP_SCHEMA_VERSION_V1: number = 1
export const BACKUP_ACCEPTED_SCHEMA_VERSIONS: number[] = [
  BACKUP_SCHEMA_VERSION_V1,
  BACKUP_SCHEMA_VERSION_V2,
  BACKUP_SCHEMA_VERSION,
  SELECTIVE_SCHEMA,
]

export const BACKUP_ENCRYPTION_STATE: string = 'unencrypted'

export function asJsonObject(value: Object, label: string): Record<string, Object> {
  if (value === null || Array.isArray(value) || typeof value !== 'object') {
    throw new Error(`Invalid backup ${label}`)
  }
  return value as Record<string, Object>
}

function arrayFieldCount(source: Record<string, Object>, key: string): number {
  const value = source[key]
  if (!Array.isArray(value)) {
    return 0
  }
  return value.length
}

function stringFieldSet(source: Record<string, Object>, arrayKey: string, fieldKey: string): Set<string> {
  const value = source[arrayKey]
  const ids = new Set<string>()
  if (!Array.isArray(value)) {
    return ids
  }
  const rows = value as Object[]
  rows.forEach((row: Object) => {
    if (row === null || Array.isArray(row) || typeof row !== 'object') {
      return
    }
    const id = (row as Record<string, Object>)[fieldKey]
    if (typeof id === 'string' && id.length > 0) {
      ids.add(id)
    }
  })
  return ids
}

function countLibraryCategories(libraryStore: Record<string, Object>): number {
  const customCategories = libraryStore['customCategories']
  const comics = libraryStore['comics']
  if (Array.isArray(customCategories)) {
    return customCategories.length
  }
  if (!Array.isArray(comics)) {
    return 0
  }
  const categories = new Set<string>()
  comics.forEach((item: Object) => {
    if (item === null || Array.isArray(item) || typeof item !== 'object') {
      return
    }
    const row = item as Record<string, Object>
    const categoryIds = row['categoryIds']
    if (!Array.isArray(categoryIds)) {
      return
    }
    categoryIds.forEach((categoryId: Object) => {
      if (typeof categoryId === 'string' && categoryId.trim().length > 0) {
        categories.add(categoryId.trim())
      }
    })
  })
  return categories.size
}

function countReaderPreferences(settings: ReaderPreferences | undefined): number {
  if (settings === undefined || settings === null || Array.isArray(settings) || typeof settings !== 'object') {
    return 0
  }
  return Object.keys(settings).length
}

function countBackupTrackerSyncPreferences(preferencesValue: BackupTrackerSyncPreferences | undefined): number {
  return preferencesValue === undefined ? 0 : 2
}

function normalizeBackupString(value: Object | undefined): string | undefined {
  return typeof value === 'string' && value.trim().length > 0 ? value : undefined
}

function normalizeBackupCount(value: Object | undefined): number {
  return typeof value === 'number' && Number.isFinite(value) ? Math.max(0, Math.floor(value)) : 0
}

function normalizeBackupDownloadStatus(value: Object | undefined): OfflineDownloadStatus {
  if (value === OfflineDownloadStatus.DOWNLOADED) {
    return OfflineDownloadStatus.DOWNLOADED
  }
  if (value === OfflineDownloadStatus.PARTIAL) {
    return OfflineDownloadStatus.PARTIAL
  }
  if (value === OfflineDownloadStatus.FAILED) {
    return OfflineDownloadStatus.FAILED
  }
  if (value === OfflineDownloadStatus.BLOCKED) {
    return OfflineDownloadStatus.BLOCKED
  }
  return OfflineDownloadStatus.QUEUED
}

export function normalizeBackupDownloadQueuePayload(payload: string): string {
  const document = asJsonObject(JSON.parse(payload) as Object, 'download queue')
  if (document['schemaVersion'] !== OFFLINE_DOWNLOAD_QUEUE_SCHEMA_VERSION || !Array.isArray(document['entries'])) {
    throw new Error('Invalid backup download queue')
  }
  const preferencesRecord = document['preferences'] === undefined ? undefined :
    asJsonObject(document['preferences'] as Object, 'download queue preferences')
  const preferences: OfflineDownloadQueuePreferences = {
    foregroundConcurrencyLimit: preferencesRecord === undefined ?
      DEFAULT_OFFLINE_DOWNLOAD_QUEUE_PREFERENCES.foregroundConcurrencyLimit :
      normalizeDownloadSourceConcurrency(normalizeBackupCount(preferencesRecord['foregroundConcurrencyLimit'])),
    isPaused: preferencesRecord === undefined ?
      DEFAULT_OFFLINE_DOWNLOAD_QUEUE_PREFERENCES.isPaused :
      preferencesRecord['isPaused'] === true,
    wifiOnly: preferencesRecord === undefined ?
      DEFAULT_OFFLINE_DOWNLOAD_QUEUE_PREFERENCES.wifiOnly :
      preferencesRecord['wifiOnly'] === true,
  }
  const entries = (document['entries'] as Object[]).map((item: Object): OfflineDownloadQueueEntry => {
    const row = asJsonObject(item, 'download queue entry')
    const comicId = normalizeBackupString(row['comicId'])
    const chapterId = normalizeBackupString(row['chapterId'])
    if (comicId === undefined || chapterId === undefined) {
      throw new Error('Invalid backup download queue entry')
    }
    const entry: OfflineDownloadQueueEntry = {
      comicId,
      chapterId,
      status: normalizeBackupDownloadStatus(row['status']),
      pausedByUser: row['pausedByUser'] === true ? true : undefined,
      pageCount: normalizeBackupCount(row['pageCount']),
      downloadedPageCount: normalizeBackupCount(row['downloadedPageCount']),
      updatedAt: normalizeBackupCount(row['updatedAt']),
      sourceId: normalizeBackupString(row['sourceId']),
      sourceMangaId: normalizeBackupString(row['sourceMangaId']),
      sourceMangaUrl: normalizeBackupString(row['sourceMangaUrl']),
      sourceName: normalizeBackupString(row['sourceName']),
    }
    const comicTitle = normalizeBackupString(row['comicTitle'])
    if (comicTitle !== undefined) {
      entry.comicTitle = comicTitle
    }
    const chapterTitle = normalizeBackupString(row['chapterTitle'])
    if (chapterTitle !== undefined) {
      entry.chapterTitle = chapterTitle
    }
    const failureReasonCode = normalizeOfflineDownloadFailureReasonCode(normalizeBackupString(row['failureReasonCode']))
    if (failureReasonCode !== undefined) {
      entry.failureReasonCode = failureReasonCode
    }
    return entry
  })
  return JSON.stringify({
    schemaVersion: OFFLINE_DOWNLOAD_QUEUE_SCHEMA_VERSION,
    preferences,
    entries,
  })
}

function countBackupDownloadQueueEntries(payload: string | undefined): number {
  if (payload === undefined || payload.length === 0) {
    return 0
  }
  const document = asJsonObject(JSON.parse(normalizeBackupDownloadQueuePayload(payload)) as Object, 'download queue')
  return Array.isArray(document['entries']) ? document['entries'].length : 0
}

function countBackupTrackerMappings(mappings: ComicTrackerMapping[] | undefined): number {
  if (mappings === undefined || !Array.isArray(mappings)) {
    return 0
  }
  return normalizeComicTrackerMappings(mappings).length
}

export function normalizeBackupExportedAt(exportedAt: number | undefined): number {
  return exportedAt === undefined || !Number.isFinite(exportedAt) || exportedAt <= 0 ? 0 : Math.floor(exportedAt)
}

function backupEncryptionTextKey(encryption: BackupEncryptionMetadata | undefined): string {
  if (encryption !== undefined && encryption.state === BACKUP_ENCRYPTION_STATE && encryption.algorithm === 'none') {
    return 'backup_encryption_unencrypted_json'
  }
  return 'backup_encryption_unencrypted_legacy'
}

export function isAcceptedPlaintextSchemaVersion(schemaVersion: number): boolean {
  return schemaVersion === SELECTIVE_SCHEMA || schemaVersion === BACKUP_SCHEMA_VERSION ||
    schemaVersion === BACKUP_SCHEMA_VERSION_V2 ||
    schemaVersion === BACKUP_SCHEMA_VERSION_V1
}

export function isAcceptedDecryptedSchemaVersion(schemaVersion: number): boolean {
  return isAcceptedPlaintextSchemaVersion(schemaVersion) || schemaVersion === BACKUP_ENCRYPTED_SCHEMA_VERSION
}

export interface AnalyzedBackupPreview {
  comicIds: string[]
  progressComicIds: string[]
  personalIds?: string[]
  encryptionTextKey: string
  preview: BackupImportPreview
}

export async function analyzeBackupPreview(fields: Record<string, Object>,
  allowEncryptedContentSchema: boolean, yieldOnUi: boolean = !allowEncryptedContentSchema,
  sourcePackageCount?: number): Promise<AnalyzedBackupPreview> {
  const document = fields as Object as KomaBackupDocument
  if (document.imageRules !== undefined) validateImageRuleConfiguration(document.imageRules)
  if (document.bannerFilters !== undefined) normalizeBannerOverrides(JSON.stringify(document.bannerFilters))
  const accepted = allowEncryptedContentSchema ?
    isAcceptedDecryptedSchemaVersion(document.schemaVersion) :
    isAcceptedPlaintextSchemaVersion(document.schemaVersion)
  if (!accepted) {
    throw new Error(typeof document.schemaVersion === 'number' ? 'backup_version_unsupported' : 'backup_content_invalid')
  }
  if (document.schemaVersion === SELECTIVE_SCHEMA) checkedParts(document.parts ?? [])
  const libraryText = fields['libraryStore']
  const progressText = fields['readingProgress']
  if (!(libraryText instanceof BackupJsonStringChunks) || !(progressText instanceof BackupJsonStringChunks)) {
    throw new Error('Invalid backup payload')
  }
  const libraryStore = await parseBackupPreviewObject(libraryText, yieldOnUi)
  validateLibraryStoreDocument(libraryStore as Object as PersistedLibraryStoreDocument)
  const readingProgress = await parseBackupPreviewObject(progressText, yieldOnUi)
  return {
    comicIds: Array.from(stringFieldSet(libraryStore, 'comics', 'id')),
    personalIds: document.personalItems?.map((item: BackupPersonalItem): string => item.id),
    progressComicIds: Array.from(stringFieldSet(readingProgress, 'progress', 'comicId')),
    encryptionTextKey: allowEncryptedContentSchema ? '' : backupEncryptionTextKey(document.encryption),
    preview: {
      hasAiConfiguration: document.aiConfiguration !== undefined,
      hasChapterOrders: document.chapterOrders !== undefined,
      hasFootprints: document.footprints !== undefined,
      parts: document.parts,
      schemaVersion: document.schemaVersion,
      exportedAt: normalizeBackupExportedAt(document.exportedAt),
      exportedAtText: '',
      encryptionText: '',
      encrypted: false,
      decrypted: true,
      algorithm: 'none',
      kdfId: '',
      libraryItemCount: arrayFieldCount(libraryStore, 'comics'),
      progressCount: arrayFieldCount(readingProgress, 'progress'),
      currentLibraryItemCount: 0,
      currentProgressCount: 0,
      libraryAddCount: 0,
      libraryConflictCount: 0,
      progressAddCount: 0,
      progressConflictCount: 0,
      settingsCount: countReaderPreferences(document.settings) + countBackupTrackerSyncPreferences(document.trackerSyncPreferences) +
        countApplicationSettings(checkedApplicationSettingsBackup(document.applicationSettings)),
      categoryCount: countLibraryCategories(libraryStore),
      downloadQueueCount: countBackupDownloadQueueEntries(document.downloadQueue),
      trackerMappingCount: countBackupTrackerMappings(document.trackerMappings),
      sourcePackageCount: sourcePackageCount ?? (Array.isArray(document.sourcePackages) ? document.sourcePackages.length : 0),
      sourceSettingsCount: (document.sourceSettings === undefined ? 0 : Object.keys(document.sourceSettings).length) +
        (document.sourceFilterPreferences === undefined ? 0 : Object.keys(document.sourceFilterPreferences).length),
      hasDownloadQueueCount: document.downloadQueue !== undefined,
      hasTrackerMappingCount: document.trackerMappings !== undefined,
    },
  }
}
