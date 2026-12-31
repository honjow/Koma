import { appDateTime } from '../i18n/AppDateTime'
import { savedBackupParts } from './ApplicationSettingsBackupSchema'
import { BACKUP_PARTS, backupParts, SELECTIVE_SCHEMA, contentForParts, checkedParts, STANDARD_PARTS, BackupLocalChoices, BackupPersonalItem, filterBackupMetadata,
  mergePersonal, mergeReading, includesAllReading, needsReadingSnapshot, needsShelfSnapshot, needsSuwayomiIdentities,
  SuwayomiBackupIds } from './BackupSelection'
import { exportBackupTask } from './BackupExportWorker'
import { APPEARANCE_PREFERENCES_STORE_NAME, RESUME_MINI_BAR_MODE_KEY,
  ResumeMiniBarMode, readResumeMiniBarMode } from './AppearancePreferenceValues'
import { ChapterOrderDocument, chapterOrderLocalStore } from './ChapterOrderLocalStore'
import { removeBookmarkImages } from './PageBookmarkFiles'
import { BackupPageBookmark, BackupFootprint, privateBookmarkWorks, restoreFootprints, validatePageBookmarks,
  restorePageBookmarks } from './BusinessBackupExport'
import { BackupUndo } from './BackupUndo'
import { KomaTranslationSettings } from '../readerTranslation/KomaTranslationSettings'
import { BackupAiConfiguration, BackupSensitiveData, exportAiConfiguration, exportBackupSensitiveData,
  restoreAiBindings, restoreBackupSensitiveData } from './BackupSensitiveData'
import { liveLibraryWorkIds, liveLocalFolderRoots } from './LibraryPersistence'
import { liveReadingProgressIds } from './ReaderSessionStore'
import { signalDeviceSyncRestoreFinish, signalDeviceSyncRestoreStart } from '../deviceSync/DeviceSyncSignals'
import { ImageRuleStore } from './ImageRuleStore'
import { ImageRuleConfiguration, BannerFilterMode } from './ImageBannerRules'
import { BACKUP_BACKGROUND_RESULT, BackgroundBackupResult } from './BackgroundMaintenanceContract'
import type { ComicCoverBackup } from './ComicCoverBackupExport'
import { prepareRestoredComicCovers } from './ComicPersonalization'
import { localLibraryFolderRootUrisFromComics } from './LocalLibraryFolderContract'
import { InMemoryLibraryStore } from './LibraryStore'
import { hydrateLibraryStoreFromJson } from './LibraryPersistence'
import {
  automaticBackupDirectorySetting,
  automaticBackupDirectoryUri,
  SYSTEM_BACKUP_DIRECTORY,
  releaseAutomaticBackupDirectory,
  writeAutomaticBackupToDirectory,
} from './BackupAutomaticDirectory'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { SourceIndexService } from '../sourceRuntime/SourceIndexService'
import { saveSourceSubscriptionPreferences } from '../sourceRuntime/SourceSubscriptionStorage'
import { appSourcePackageManagerCache } from '../viewmodel/SourcePackageManagerCache'
import { ApplicationSettingsBackup, checkedApplicationSettingsBackup, exportApplicationSettings,
  importApplicationSettings, reloadApplicationSettingsRuntime } from './ApplicationSettingsBackup'
import { MihonImportService, MihonImportSelection } from './MihonImportService'
import { common } from '@kit.AbilityKit'
import { BusinessError } from '@kit.BasicServicesKit'
import { taskpool, util } from '@kit.ArkTS'
import { preferences } from '@kit.ArkData'
import { fileIo as fs, ListFileOptions, picker } from '@kit.CoreFileKit'
import { AppStrings } from '../i18n/AppStrings'
import { BackupRestoreActivity, BackupRestoreWriteObserver } from './BackupRestoreActivity'
import { BACKUP_FILE_EXTENSION, BACKUP_FILE_HEADER_BYTES, BackupFileSummary, backupFileExtension, backupTextFromBytes,
  collectBackupText, decodeBackupFile, isIndexedBackupFile,
  publishBackupFile, readBackupBytes, readBackupFileHeader, readBackupFileText, readBackupRestorePayload, writeBackupBytes } from './BackupFileFormat'
import { beginAutomationRestore, finishAutomationRestore, resetGeneratedAutomationWork } from './AutomationStateEpoch'
import { connectAppForegroundState } from '../state/AppForegroundState'
import { SourceRuntimeStateBridge } from '../state/SourceRuntimeState'
import { RemoteServerStore, REMOTE_SERVER_STORE_NAME, REMOTE_SERVER_ENDPOINT_IDENTITIES_KEY,
  KOMGA_SERVER_KEY, KAVITA_SERVER_KEY, SUWAYOMI_SERVER_KEY,
  WEBDAV_SERVER_KEY, OPDS_SERVER_KEY,
  parseRemoteServerEndpointIdentities, rememberRemoteServerEndpointIdentity, restoredSuwayomiIdentities,
  RemoteServerEndpointIdentity, RestoredSuwayomiIdentities } from './RemoteServerStore'
import { BackupRestoreCheckpoint } from './BackupRestoreCheckpoint'
import {
  LIBRARY_STORE_PERSISTENCE_SCHEMA_VERSION,
  PersistedLibraryStoreDocument, PersistedComic, readLibraryBackupDocument,
  validateLibraryStoreDocument,
  writeLiveLibrarySnapshot,
} from './LibraryPersistence'
import {
  READER_PROGRESS_PERSISTENCE_SCHEMA_VERSION,
  ReaderSessionDocumentSnapshot, readReaderBackupDocument,
  appReaderSessionStore,
  parseReaderBackupSnapshot,
  writeLiveReaderSnapshot,
} from './ReaderSessionStore'
import {
  DEFAULT_READER_PREFERENCES,
  ReaderPreferences,
  ReaderPreferencesStore,
} from './ReaderPreferencesStore'
import {
  SourcePackageBackupEntry,
  prepareSourcePackagesFromBackup,
  PreparedSourcePackageRestore,
  restoreInstalledSourcePackagesAfterBackup,
} from '../sourceRuntime/SourceRuntimeAppRegistry'
import {
  SourceSettingsRecord,
  appSourceSettingsStore,
  configureSourceSettingsStore,
} from '../sourceRuntime/SourceSettingsStore'
import { appSourceSettingObservationStore } from '../sourceRuntime/SourceSettingObservationStore'
import { SourceSettingObservationSources, checkedSourceSettingObservationSources } from '../sourceRuntime/SourceSettingObservations'
import {
  SourceFilterPreferenceSourceRecord,
  appSourceFilterPreferencesStore,
  configureSourceFilterPreferencesStore,
} from '../sourceRuntime/SourceFilterPreferencesStore'
import {
  BACKUP_ENCRYPTION_ALGORITHM,
  BACKUP_ENCRYPTED_KIND,
  BACKUP_ENCRYPTED_KIND_V1,
  BACKUP_KDF_ID,
  BACKUP_PASSPHRASE_MIN_LENGTH,
  BackupEncryptedEnvelopeV1,
  BackupEncryptedPublicPreview,
  BackupEncryptionService,
  encryptedBackupPublicPreview,
  previewEncryptedBackupEnvelope,
  previewWrittenEncryptedBackupPrefix,
} from './BackupEncryptionService'
import { OfflineDownloadQueueStore } from './OfflineDownloadQueueStore'
import { OfflineDownloadRuntime } from './OfflineDownloadRuntime'
import { ensureKomaContentStorageBase, komaContentStorageBase } from './KomaContentStorage'
import { automaticBackupFailureCode, automaticLocalBackupFileName, checkLocalBackupDirectoryWritable, ensureLocalBackupDirectory,
  pruneLocalBackupHistory, resolvedLocalBackupDirectory } from './BackupLocalStorage'
import { LEGACY_BACKUP_CLOUD_DIRECTORY, cloudBackupPath, publishCloudBackup } from './BackupCloudStorage'
import { appMembership } from '../membership/MembershipService'
import { readAutomaticBackupPassphrase, saveAutomaticBackupPassphrase } from './BackupAutomaticEncryption'
import { analyzeBackupFilePreviewTask, analyzeDecryptedBackupPreviewTask, BackupFilePreviewDetails } from './BackupPreviewWorker'
import {
  BACKUP_SCHEMA_VERSION,
  BACKUP_ENCRYPTED_SCHEMA_VERSION,
  BACKUP_SCHEMA_VERSION_V2,
  BACKUP_ENCRYPTION_STATE,
  AnalyzedBackupPreview,
  analyzeBackupPreview,
  asJsonObject,
  isAcceptedPlaintextSchemaVersion,
  isAcceptedDecryptedSchemaVersion,
  normalizeBackupExportedAt,
  normalizeBackupDownloadQueuePayload,
} from './BackupPreviewAnalysis'
import { BackupJsonStringChunks, parseBackupDocumentJson } from './BackupDocumentJson'
import { readBackupRestoreJson } from './LegacyBackupPreview'
import { readLegacyBackupPreviewTask } from './LegacyBackupPreviewWorker'
import { BackupRestoreAttachments, BackupRestoredAssetDirectories } from './BackupRestoreAttachments'
import { IndexedBackupReference, readIndexedBackupDocument, readIndexedBackupPreview, readIndexedBackupReference,
  writeIndexedBackup } from './BackupIndexedFile'
import {
  LocalLibraryMetadataBackupEntry,
  restoreLocalLibraryMetadataBackupEntries,
} from './LocalLibraryMetadataService'
import {
  DEFAULT_TRACKER_PREFERENCES,
  TrackerPreferencesStore,
  TRACKER_AUTO_SYNC_ENABLED_KEY,
  TRACKER_PREFERENCES_STORE_NAME,
  TRACKER_UPDATE_STRATEGY_KEY,
  ComicTrackerMapping,
  TrackerUpdateStrategy,
  normalizeComicTrackerMappings,
  normalizeTrackerUpdateStrategy,
} from './TrackerModels'

export {
  BACKUP_SCHEMA_VERSION,
  BACKUP_ENCRYPTED_SCHEMA_VERSION,
  BACKUP_SCHEMA_VERSION_V1,
  BACKUP_SCHEMA_VERSION_V2,
  BACKUP_ACCEPTED_SCHEMA_VERSIONS,
  BACKUP_ENCRYPTION_STATE,
} from './BackupPreviewAnalysis'

/** @throws 恢复队列核对失败时向备份恢复任务传播。 */
@Concurrent
function reconcileRestoredDownloadQueue(filesDir: string, runtimeKey: string, payload: string): string | undefined {
  return new OfflineDownloadQueueStore(filesDir, runtimeKey).reconcileSnapshotText(payload)
}

export const BACKUP_INCLUDED_DOMAINS: string[] = [
  'library',
  'progress',
  'remote servers',
  'source packages and sanitized source settings',
  'reader and settings preferences',
  'download queue metadata',
  'tracker comic mappings',
]
export const BACKUP_LOCAL_DIR_NAME: string = 'backups'
export const BACKUP_AUTOMATIC_INTERVAL_HOUR_OPTIONS: number[] = [24, 72, 168]
export const BACKUP_AUTOMATIC_RETENTION_COUNT_OPTIONS: number[] = [3, 5, 10]
const BACKUP_AUTOMATIC_PREFS_STORE_NAME: string = 'koma_backup_automatic_v1'
const BACKUP_CONTENT_PREFS_STORE_NAME: string = 'koma_backup_content_v1'
const BACKUP_AUTOMATIC_DIRECTORY_MODES_KEY: string = 'backup.automatic.directoryOwnedModes'
const BACKUP_AUTOMATIC_DIRECTORY_KEY: string = 'backup.automatic.directoryUri'
const BACKUP_AUTOMATIC_CLOUD_KEY: string = 'backup.automatic.cloudEnabled'
const BACKUP_AUTOMATIC_DEFAULT_PATH_APPLIED_KEY: string = 'backup.automatic.defaultPathApplied'
const BACKUP_AUTOMATIC_BACKGROUND_KEY: string = 'backup.automatic.backgroundEnabled'
const BACKUP_AUTOMATIC_ENABLED_KEY: string = 'backup.automatic.enabled'
const BACKUP_AUTOMATIC_INTERVAL_HOURS_KEY: string = 'backup.automatic.intervalHours'
const BACKUP_AUTOMATIC_RETENTION_COUNT_KEY: string = 'backup.automatic.retentionCount'
const BACKUP_AUTOMATIC_LAST_RUN_AT_KEY: string = 'backup.automatic.lastRunAt'
const BACKUP_AUTOMATIC_LAST_FAILURE_CODE_KEY: string = 'backup.automatic.lastFailureCode'
const BACKUP_FOREGROUND_ATTEMPT_KEY: string = 'backup.automatic.foregroundAttemptAt'
const BACKUP_CONTENT_INCLUDE_SETTINGS_KEY: string = 'backup.content.includeSettings'
const BACKUP_CONTENT_INCLUDE_DOWNLOAD_QUEUE_KEY: string = 'backup.content.includeDownloadQueue'
const BACKUP_CONTENT_INCLUDE_TRACKER_MAPPINGS_KEY: string = 'backup.content.includeTrackerMappings'

interface RemoteServerBackupDocument {
  endpointIdentities?: string
  komgaServer: string
  komgaCredential: string
  suwayomiServer?: string
  kavitaServer: string
  kavitaCredential: string
  webDavServer: string
  webDavCredential: string
  opdsServer: string
  opdsCredential: string
}

export interface BackupEncryptionMetadata {
  state: string
  algorithm: string
}

export interface KomaBackupDocument {
  parts?: string[]
  schemaVersion: number
  exportedAt: number
  encryption: BackupEncryptionMetadata
  sensitiveData?: BackupSensitiveData
  footprints?: BackupFootprint[]
  pageBookmarks?: BackupPageBookmark[]
  chapterOrders?: ChapterOrderDocument
  aiConfiguration?: BackupAiConfiguration
  libraryStore: string
  customCovers?: ComicCoverBackup[]
  enhancedCovers?: ComicCoverBackup[]
  localLibraryMetadata?: LocalLibraryMetadataBackupEntry[]
  readingProgress: string
  personalItems?: BackupPersonalItem[]
  localChoices?: BackupLocalChoices
  remoteServers?: RemoteServerBackupDocument
  suwayomiIdentities?: RemoteServerEndpointIdentity[]
  sourcePackages?: SourcePackageBackupEntry[]
  sourceSettings?: Record<string, SourceSettingsRecord>
  sourceSettingObservations?: SourceSettingObservationSources
  sourceFilterPreferences?: Record<string, SourceFilterPreferenceSourceRecord>
  imageRules?: ImageRuleConfiguration
  bannerFilters?: Record<string, BannerFilterMode>
  settings?: ReaderPreferences
  applicationSettings?: ApplicationSettingsBackup
  sourceIndexUrl?: string
  downloadQueue?: string
  trackerMappings?: ComicTrackerMapping[]
  trackerSyncPreferences?: BackupTrackerSyncPreferences
}

export interface BackupTrackerSyncPreferences {
  autoSyncEnabled: boolean
  updateStrategy: TrackerUpdateStrategy
}

export interface BackupLocalFilePreview extends BackupFileSummary {
  exportedAtText: string
}

interface PendingBackupEncoding {
  encoded: Promise<ArrayBuffer | string>
  exportedAt: number
}

interface EncodedBackup {
  bytes: ArrayBuffer
  preview: BackupLocalFilePreview
}

interface BackupFileHeader {
  kind?: string
  schemaVersion?: number
  exportedAt?: number
  libraryStore?: string
  readingProgress?: string
}

export interface BackupImportPreview extends BackupLocalFilePreview {
  hasAiConfiguration?: boolean
  hasChapterOrders?: boolean
  hasFootprints?: boolean
  parts?: string[]
  matchedPersonal?: number
  skippedPersonal?: number
  schemaVersion: number
  encryptionText: string
  decrypted: boolean
  algorithm: string
  kdfId: string
  libraryItemCount: number
  progressCount: number
  currentLibraryItemCount: number
  currentProgressCount: number
  libraryAddCount: number
  libraryConflictCount: number
  progressAddCount: number
  progressConflictCount: number
  settingsCount: number
  categoryCount: number
  downloadQueueCount: number
  trackerMappingCount: number
  sourcePackageCount: number
  sourceSettingsCount: number
  hasDownloadQueueCount: boolean
  hasTrackerMappingCount: boolean
}

type BackupRestoreJson = string | BackupJsonStringChunks
const BACKUP_FILE_NO_SPACE = 13900025

class SelectedBackupFile {
  readonly path: string
  readonly fingerprint: string
  readonly length: number
  readonly encryptedPrefix?: string

  constructor(path: string, fingerprint: string, length: number, encryptedPrefix?: string) {
    this.path = path
    this.fingerprint = fingerprint
    this.length = length
    this.encryptedPrefix = encryptedPrefix
  }
}

class AuthenticatedBackupContent {
  readonly bytes: ArrayBuffer
  readonly length: number

  constructor(bytes: ArrayBuffer) {
    this.bytes = bytes
    this.length = bytes.byteLength
  }
}

export type BackupRestorePayload = BackupRestoreJson | SelectedBackupFile | AuthenticatedBackupContent | IndexedBackupReference
export type BackupExportPhase = 'picker' | 'writing'
type BackupExportObserver = (phase: BackupExportPhase) => Promise<void>

export interface BackupImportSelectionPreview {
  payload: BackupRestorePayload
  preview: BackupImportPreview
}

interface BackupBytesPreview {
  payload: string
  preview: BackupImportPreview
}

export interface BackupRestoreCompletion {
  refreshFailed: boolean
  cleanupFailed: boolean
}

export interface BackupFileSelection {
  koma?: BackupImportSelectionPreview
  mihon?: MihonImportSelection
}

export interface BackupLocalFileRecord {
  fileName: string
  displayName: string
  sizeBytes: number
  preview: BackupLocalFilePreview
}

interface CachedLocalBackupFile {
  fingerprint: string
  record: BackupLocalFileRecord
}

@ObservedV2
export class BackupManagementState {
  // Undefined is an unread directory. A successful empty list is also a snapshot.
  @Trace records?: BackupLocalFileRecord[] = undefined
  @Trace failed: boolean = false
  automaticPreferences?: BackupAutomaticPreferences = undefined
  contentPreferences?: BackupContentPreferences = undefined
  files: Map<string, CachedLocalBackupFile> = new Map()
  refreshSequence: number = 0
}

const backupManagementStates: Map<string, BackupManagementState> = new Map()
const pendingLocalBackupPaths: Set<string> = new Set()
const BACKUP_FILE_NOT_FOUND: number = 13900002

export interface BackupAutomaticPreferences {
  directoryOwnedModes?: number
  directoryUri?: string
  cloudEnabled?: boolean
  backgroundEnabled?: boolean
  enabled: boolean
  intervalHours: number
  retentionCount: number
  lastRunAt: number
  lastFailureCode: string
}

export interface BackupContentPreferences {
  parts?: string[]
  includeSettings: boolean
  includeDownloadQueue: boolean
  includeTrackerMappings: boolean
}

export interface BackupAutomaticPreferencesPatch {
  directoryOwnedModes?: number
  directoryUri?: string
  cloudEnabled?: boolean
  backgroundEnabled?: boolean
  enabled?: boolean
  intervalHours?: number
  retentionCount?: number
}

export interface BackupAutomaticRunResult {
  ran: boolean
  deletedCount: number
  preferences: BackupAutomaticPreferences
  created?: BackupLocalFileRecord
  skippedReason?: string
  failureCode?: string
  warningCode?: string
}

// Defaults apply only to missing preference keys; saved choices must continue to win.
export const DEFAULT_BACKUP_AUTOMATIC_PREFERENCES: BackupAutomaticPreferences = {
  directoryUri: '', directoryOwnedModes: 0, cloudEnabled: false, backgroundEnabled: true,
  enabled: true,
  intervalHours: 24,
  retentionCount: 5,
  lastRunAt: 0,
  lastFailureCode: '',
}

export const DEFAULT_BACKUP_CONTENT_PREFERENCES: BackupContentPreferences = {
  includeSettings: true,
  includeDownloadQueue: true,
  includeTrackerMappings: true,
}

let automaticBackupInFlight: Promise<BackupAutomaticRunResult> | undefined = undefined
let automaticBackupInFlightReason: 'due' | 'manual' | undefined = undefined
let backupPreferenceOperation: Promise<void> = Promise.resolve()

function queueBackupPreferences<T>(operation: () => Promise<T>): Promise<T> {
  const result = backupPreferenceOperation.then(operation)
  backupPreferenceOperation = result.then(() => {}, () => {})
  return result
}

export function backupIncludedDomainLabels(preferencesValue: BackupContentPreferences = DEFAULT_BACKUP_CONTENT_PREFERENCES): string[] {
  return backupParts(preferencesValue).map((key: string): string => AppStrings.get('backup_part_' + key))
}

export function backupManagementStorageNote(): string {
  return AppStrings.get('backup_storage_note')
}

export function backupEncryptionStatusLabel(): string {
  return AppStrings.get('backup_encryption_status_available')
}

export function backupEncryptionPlanLabel(): string {
  return AppStrings.get('backup_encryption_plan')
}

export function backupUnencryptedExportWarning(): string {
  return AppStrings.get('backup_unencrypted_warning')
}

export function backupEncryptedExportSuccess(): string {
  return AppStrings.get('backup_encrypted_export_success')
}

export function backupPassphraseHelpText(): string {
  return AppStrings.format('backup_passphrase_help', BACKUP_PASSPHRASE_MIN_LENGTH)
}

export function backupImportPreviewNote(): string {
  return AppStrings.get('backup_import_preview_note')
}

export function backupImportConflictPolicy(): string {
  return AppStrings.get('backup_import_conflict_policy')
}

function joinBackupPath(parent: string, child: string): string {
  const left = parent.replace(/\\/g, '/').replace(/\/+$/, '')
  const right = child.replace(/\\/g, '/').replace(/^\/+/, '')
  if (left.length === 0) {
    return right
  }
  return `${left}/${right}`
}

/** @throws 目录检查或创建失败时向备份操作传播。 */
function ensureDir(path: string): void {
  if (!fs.accessSync(path)) {
    fs.mkdirSync(path, true)
  }
}

function backupFileSizeText(sizeBytes: number): string {
  const size = Math.max(0, Math.floor(sizeBytes))
  if (size >= 1024 * 1024) {
    return `${Math.round(size / (1024 * 1024))} MB`
  }
  if (size >= 1024) {
    return `${Math.round(size / 1024)} KB`
  }
  return `${size} B`
}

export function backupLocalFileDetailText(record: BackupLocalFileRecord, dateText: string = record.preview.exportedAtText): string {
  const size = backupFileSizeText(record.sizeBytes)
  return dateText.length > 0 ? AppStrings.format('backup_local_file_detail', dateText, size) : size
}

export function backupAutomaticIntervalLabel(intervalHours: number): string {
  if (intervalHours === 24) {
    return AppStrings.get('backup_auto_interval_24h')
  }
  if (intervalHours === 72) {
    return AppStrings.get('backup_auto_interval_72h')
  }
  if (intervalHours === 168) {
    return AppStrings.get('backup_auto_interval_168h')
  }
  return AppStrings.format('backup_auto_interval_hours', intervalHours)
}

export function backupAutomaticRetentionLabel(retentionCount: number): string {
  return AppStrings.format('backup_auto_retention_count', retentionCount)
}

export function backupAutomaticLastRunText(preferencesValue: BackupAutomaticPreferences): string {
  if (preferencesValue.lastRunAt <= 0) {
    return AppStrings.get('backup_auto_last_run_never')
  }
  return formatBackupExportedAt(preferencesValue.lastRunAt)
}

export function backupAutomaticLastFailureText(preferencesValue: BackupAutomaticPreferences): string {
  if (preferencesValue.lastFailureCode.length === 0) {
    return AppStrings.get('backup_auto_no_failure')
  }
  if (preferencesValue.lastFailureCode === 'backup_auto_external_copy_failed') {
    if (automaticBackupDirectorySetting(preferencesValue.directoryUri ?? '') === SYSTEM_BACKUP_DIRECTORY) {
      return AppStrings.get('backup_auto_local_saved_download_failed')
    }
    return AppStrings.get('backup_auto_local_saved_external_failed')
  }
  if (preferencesValue.lastFailureCode === 'backup_auto_cloud_copy_failed') {
    return AppStrings.get('backup_auto_local_saved_cloud_failed')
  }
  if (preferencesValue.lastFailureCode === 'backup_auto_cloud_and_external_copy_failed') {
    return AppStrings.get('backup_auto_local_saved_cloud_and_external_failed')
  }
  if (preferencesValue.lastFailureCode === 'backup_auto_followup_failed') {
    return AppStrings.get('backup_auto_local_saved_followup_failed')
  }
  if (automaticBackupFailureCode(preferencesValue.lastFailureCode) !== 'backup_auto_export_failed') {
    return AppStrings.get(preferencesValue.lastFailureCode)
  }
  return AppStrings.get('backup_auto_run_failed_message')
}

function normalizeLocalBackupName(value: string, fallback: string): string {
  const normalized = value.trim().replace(/\s+/g, '-').replace(/[^a-zA-Z0-9._-]/g, '-').replace(/-+/g, '-')
  if (normalized.length === 0 || normalized === '.' || normalized === '..') {
    return fallback
  }
  return normalized
}

function normalizeLocalBackupFileName(value: string, fallback: string, extension: string): string {
  const normalized = normalizeLocalBackupName(value, fallback)
  return normalized.slice(0, normalized.length - backupFileExtension(normalized).length) + extension
}

function isLocalBackupFileName(fileName: string): boolean {
  return fileName.length > 0 &&
    !fileName.includes('/') &&
    !fileName.includes('\\') &&
    backupFileExtension(fileName).length > 0
}

function normalizeBackupAutomaticIntervalHours(value: number): number {
  const normalized = Number.isFinite(value) ? Math.floor(value) : DEFAULT_BACKUP_AUTOMATIC_PREFERENCES.intervalHours
  return BACKUP_AUTOMATIC_INTERVAL_HOUR_OPTIONS.indexOf(normalized) >= 0 ?
    normalized :
    DEFAULT_BACKUP_AUTOMATIC_PREFERENCES.intervalHours
}

function normalizeBackupAutomaticRetentionCount(value: number): number {
  const normalized = Number.isFinite(value) ? Math.floor(value) : DEFAULT_BACKUP_AUTOMATIC_PREFERENCES.retentionCount
  return BACKUP_AUTOMATIC_RETENTION_COUNT_OPTIONS.indexOf(normalized) >= 0 ?
    normalized :
    DEFAULT_BACKUP_AUTOMATIC_PREFERENCES.retentionCount
}

function normalizeBackupAutomaticLastRunAt(value: number): number {
  return Number.isFinite(value) && value > 0 ? Math.floor(value) : 0
}

function normalizeBackupAutomaticPreferences(value: BackupAutomaticPreferences): BackupAutomaticPreferences {
  const directoryUri = value.directoryUri?.trim() ?? ''
  const legacyCloud = directoryUri === LEGACY_BACKUP_CLOUD_DIRECTORY
  return {
    directoryOwnedModes: legacyCloud || automaticBackupDirectorySetting(directoryUri) === SYSTEM_BACKUP_DIRECTORY ?
      0 : value.directoryOwnedModes ?? 0,
    directoryUri: legacyCloud ? '' : directoryUri,
    cloudEnabled: value.cloudEnabled ?? legacyCloud,
    backgroundEnabled: value.backgroundEnabled === true,
    enabled: value.enabled === true,
    intervalHours: normalizeBackupAutomaticIntervalHours(value.intervalHours),
    retentionCount: normalizeBackupAutomaticRetentionCount(value.retentionCount),
    lastRunAt: normalizeBackupAutomaticLastRunAt(value.lastRunAt),
    lastFailureCode: value.lastFailureCode.trim(),
  }
}

function normalizeBackupContentPreferences(value: BackupContentPreferences): BackupContentPreferences {
  if (value.parts !== undefined) return contentForParts(value.parts)
  return {
    includeSettings: value.includeSettings !== false,
    includeDownloadQueue: value.includeDownloadQueue !== false,
    includeTrackerMappings: value.includeTrackerMappings !== false,
  }
}

function emptyLibraryStorePayload(): string {
  return JSON.stringify({
    schemaVersion: LIBRARY_STORE_PERSISTENCE_SCHEMA_VERSION,
    comics: [],
  })
}

function emptyReaderProgressPayload(): string {
  return JSON.stringify({
    schemaVersion: READER_PROGRESS_PERSISTENCE_SCHEMA_VERSION,
    progress: [],
    modes: [],
  })
}

function overlapCount(left: Set<string>, right: Set<string>): number {
  let count = 0
  left.forEach((id: string) => {
    if (right.has(id)) {
      count += 1
    }
  })
  return count
}

function missingInRightCount(left: Set<string>, right: Set<string>): number {
  let count = 0
  left.forEach((id: string) => {
    if (!right.has(id)) {
      count += 1
    }
  })
  return count
}

function normalizeBackupTrackerSyncPreferences(
  preferencesValue: BackupTrackerSyncPreferences | undefined,
): BackupTrackerSyncPreferences | undefined {
  if (preferencesValue === undefined) {
    return undefined
  }
  return {
    autoSyncEnabled: preferencesValue.autoSyncEnabled === true,
    updateStrategy: normalizeTrackerUpdateStrategy(preferencesValue.updateStrategy),
  }
}

function formatBackupExportedAt(exportedAt: number | undefined): string {
  if (exportedAt === undefined || !Number.isFinite(exportedAt) || exportedAt <= 0) {
    return AppStrings.get('backup_preview_not_provided')
  }
  return appDateTime(exportedAt, true)
}

function emptyEncryptedCountsPreview(publicPreview: BackupEncryptedPublicPreview): BackupImportPreview {
  return {
    schemaVersion: publicPreview.contentSchemaVersion,
    exportedAt: normalizeBackupExportedAt(publicPreview.exportedAt),
    exportedAtText: publicPreview.exportedAtText,
    encryptionText: AppStrings.get('backup_encryption_encrypted_preview_needed'),
    encrypted: true,
    decrypted: false,
    algorithm: publicPreview.algorithm,
    kdfId: publicPreview.kdfId,
    libraryItemCount: 0,
    progressCount: 0,
    currentLibraryItemCount: 0,
    currentProgressCount: 0,
    libraryAddCount: 0,
    libraryConflictCount: 0,
    progressAddCount: 0,
    progressConflictCount: 0,
    settingsCount: 0,
    categoryCount: 0,
    downloadQueueCount: 0,
    trackerMappingCount: 0,
    sourcePackageCount: 0,
    sourceSettingsCount: 0,
    hasDownloadQueueCount: false,
    hasTrackerMappingCount: false,
  }
}

interface PreparedBackupRestore {
  document: KomaBackupDocument
  library: PersistedLibraryStoreDocument
  reader: ReaderSessionDocumentSnapshot
}

/** Normalize before live writes. Pass the parsed shelf and reading data to
 * their writers without rebuilding and parsing another portable snapshot.
 * @throws 备份内容或远程身份校验失败时在写入前中止恢复。 */
async function prepareBackupRestoreDocument(json: BackupRestoreJson, allowEncryptedContentSchema: boolean): Promise<PreparedBackupRestore> {
  const document = await parseBackupDocumentJson(json) as Object as KomaBackupDocument
  const accepted = allowEncryptedContentSchema ?
    isAcceptedDecryptedSchemaVersion(document.schemaVersion) :
    isAcceptedPlaintextSchemaVersion(document.schemaVersion)
  if (!accepted) throw new Error('backup_version_unsupported')
  if (document.schemaVersion === SELECTIVE_SCHEMA) {
    const declared = checkedParts(document.parts ?? [])
    if (document.personalItems !== undefined) {
      if (declared.includes('shelf') || !Array.isArray(document.personalItems)) throw new Error('backup_content_invalid')
      const seen = new Set<string>()
      for (const item of document.personalItems) {
        if (!item || typeof item.id !== 'string' || !item.id.trim() || seen.has(item.id) ||
          (item.personalNotes !== undefined && typeof item.personalNotes !== 'string') ||
          (item.customCoverUri !== undefined && item.customCoverUri !== 'attachment') ||
          (item.enhancedCoverUri !== undefined && item.enhancedCoverUri !== 'attachment') ||
          (item.enhancedCoverModel !== undefined && typeof item.enhancedCoverModel !== 'string')) {
          throw new Error('backup_content_invalid')
        }
        seen.add(item.id)
      }
    }
  } else if (document.parts !== undefined || document.personalItems !== undefined || document.localChoices !== undefined) {
    throw new Error('backup_content_invalid')
  }
  if (typeof document.libraryStore !== 'string' || typeof document.readingProgress !== 'string') {
    throw new Error('Invalid backup payload')
  }
  const library = JSON.parse(document.libraryStore) as PersistedLibraryStoreDocument
  restoreLocalLibraryMetadataBackupEntries(library as Object as Record<string, Object>, document.localLibraryMetadata)
  validateLibraryStoreDocument(library)
  if (document.pageBookmarks !== undefined) validatePageBookmarks(document.pageBookmarks)
  // These are device-local pending replacements, not portable shelf records.
  library.syncShelfMoves = undefined
  document.libraryStore = ''
  document.localLibraryMetadata = undefined
  const reader = parseReaderBackupSnapshot(document.readingProgress)
  document.readingProgress = ''

  if (document.suwayomiIdentities !== undefined) {
    if (document.remoteServers !== undefined || !needsSuwayomiIdentities(document.parts)) {
      throw new Error('backup_content_invalid')
    }
    const rows = parseRemoteServerEndpointIdentities(JSON.stringify(document.suwayomiIdentities))
    if (rows.some((row: RemoteServerEndpointIdentity): boolean => row.kind !== 'suwayomi' ||
      !row.id.startsWith('suwayomi-') || row.id.includes(':') || Object.keys(row).length !== 3)) {
      throw new Error('backup_content_invalid')
    }
  }
  if (document.remoteServers !== undefined && document.remoteServers !== null) {
    const remote = asJsonObject(document.remoteServers as Object, 'remote servers')
    const keys: string[] = [
      'komgaServer', 'komgaCredential', 'kavitaServer', 'kavitaCredential', 'suwayomiServer',
      'webDavServer', 'webDavCredential', 'opdsServer', 'opdsCredential', 'endpointIdentities',
    ]
    keys.forEach((key: string): void => {
      if (remote[key] !== undefined && typeof remote[key] !== 'string') throw new Error('Invalid backup remote servers')
    })
    if (typeof document.remoteServers.endpointIdentities === 'string' && document.remoteServers.endpointIdentities.length > 0) {
      const identities = parseRemoteServerEndpointIdentities(document.remoteServers.endpointIdentities)
      rememberRemoteServerEndpointIdentity(identities, 'komga', document.remoteServers.komgaServer ?? '')
      rememberRemoteServerEndpointIdentity(identities, 'suwayomi', document.remoteServers.suwayomiServer ?? '')
      rememberRemoteServerEndpointIdentity(identities, 'kavita', document.remoteServers.kavitaServer ?? '')
      rememberRemoteServerEndpointIdentity(identities, 'webdav', document.remoteServers.webDavServer ?? '')
      rememberRemoteServerEndpointIdentity(identities, 'opds', document.remoteServers.opdsServer ?? '')
    }
  }
  if (document.schemaVersion >= BACKUP_SCHEMA_VERSION) {
    if (document.sourceSettings !== undefined) {
      const sources = asJsonObject(document.sourceSettings as Object, 'source settings')
      Object.keys(sources).forEach((sourceId: string): void => {
        if (sources[sourceId] !== null) asJsonObject(sources[sourceId], 'source settings record')
      })
    }
    if (document.sourceSettingObservations !== undefined) {
      document.sourceSettingObservations = checkedSourceSettingObservationSources(document.sourceSettingObservations)
    }
    if (document.sourceFilterPreferences !== undefined) {
      asJsonObject(document.sourceFilterPreferences as Object, 'source filter preferences')
    }
    if (document.sourceIndexUrl !== undefined && typeof document.sourceIndexUrl !== 'string') {
      throw new Error('Invalid backup source index URL')
    }
    if (document.downloadQueue !== undefined && document.downloadQueue !== '') {
      if (typeof document.downloadQueue !== 'string') throw new Error('Invalid backup download queue')
      document.downloadQueue = normalizeBackupDownloadQueuePayload(document.downloadQueue)
    }
    if (document.trackerMappings !== undefined) {
      if (!Array.isArray(document.trackerMappings)) throw new Error('Invalid backup tracker mappings')
      document.trackerMappings = normalizeComicTrackerMappings(document.trackerMappings)
    }
    if (document.trackerSyncPreferences !== undefined) {
      asJsonObject(document.trackerSyncPreferences as Object, 'tracker sync preferences')
      document.trackerSyncPreferences = normalizeBackupTrackerSyncPreferences(document.trackerSyncPreferences)
    }
  }
  if (document.schemaVersion >= BACKUP_SCHEMA_VERSION_V2) {
    if (document.sourcePackages !== undefined && !Array.isArray(document.sourcePackages)) {
      throw new Error('Invalid backup source packages')
    }
    if (document.settings !== undefined) {
      const settings = asJsonObject(document.settings as Object, 'reader settings')
      const defaults = DEFAULT_READER_PREFERENCES as Object as Record<string, Object>
      Object.keys(defaults).forEach((key: string): void => {
        if (settings[key] !== undefined && typeof settings[key] !== typeof defaults[key]) {
          throw new Error('Invalid backup reader settings')
        }
      })
    }
  }
  document.applicationSettings = checkedApplicationSettingsBackup(document.applicationSettings)
  return { document, library, reader }
}

export class BackupService {
  private context: common.UIAbilityContext

  constructor(context: common.UIAbilityContext) {
    this.context = context
    configureSourceSettingsStore(context)
    configureSourceFilterPreferencesStore(context)
  }

  /** Apply the original default once. An explicit local or external choice always wins. */
  async ensureDefaultAutomaticBackupDirectory(): Promise<boolean> {
    return queueBackupPreferences(async (): Promise<boolean> => {
      if (BackupRestoreActivity.isRestoring()) return false
      const store = await this.automaticPreferences()
      const applied = await store.get(BACKUP_AUTOMATIC_DEFAULT_PATH_APPLIED_KEY, false) as boolean
      const current = (await store.get(BACKUP_AUTOMATIC_DIRECTORY_KEY, '') as string).trim()
      const useDefault = !applied && current.length === 0
      const setting = automaticBackupDirectorySetting(current)
      if (applied && setting === current) return false
      if (useDefault || setting === SYSTEM_BACKUP_DIRECTORY) {
        await store.put(BACKUP_AUTOMATIC_DIRECTORY_KEY, SYSTEM_BACKUP_DIRECTORY)
        await store.put(BACKUP_AUTOMATIC_DIRECTORY_MODES_KEY, 0)
      }
      if (!applied) await store.put(BACKUP_AUTOMATIC_DEFAULT_PATH_APPLIED_KEY, true)
      await store.flush()
      return useDefault
    })
  }

  async export(content?: BackupContentPreferences): Promise<string> {
    return BackupRestoreActivity.runWrite(async (): Promise<string> => {
      const document = await this.buildBackupMetadata(BACKUP_SCHEMA_VERSION, content)
      return await this.exportFromSnapshot(document, undefined, true) as string
    })
  }

  async exportBackgroundTemplate(): Promise<string> {
    // Capture only UI-owned Preferences here; the Extension reads the current library
    // and encodes packages itself, keeping the large export off the UI lifecycle.
    return BackupRestoreActivity.runWrite(async (): Promise<string> =>
      JSON.stringify(await this.buildBackupMetadata(BACKUP_SCHEMA_VERSION)))
  }

  private async encodeEncryptedBackup(passphrase: string, content?: BackupContentPreferences): Promise<EncodedBackup> {
    if (passphrase.length < BACKUP_PASSPHRASE_MIN_LENGTH) throw new Error('backup_passphrase_too_short')
    return this.encodeNewBackup(content, passphrase)
  }

  /** @throws 备份生成或本地文件写入失败时向调用方传播。 */
  async exportLocal(content?: BackupContentPreferences): Promise<BackupLocalFileRecord> {
    await checkLocalBackupDirectoryWritable(await ensureLocalBackupDirectory(this.context))
    const backup = await this.encodePlainBackup(content)
    const fileName = `koma-backup-${Date.now()}${BACKUP_FILE_EXTENSION}`
    const record = await this.writeLocalBackup(fileName, backup.bytes, backup.preview)
    DiagnosticLogger.info('backup', 'local_export', '[Backup] step=local_export')
    return record
  }

  /** @throws 备份加密或本地文件写入失败时向调用方传播。 */
  async exportEncryptedLocal(passphrase: string, content?: BackupContentPreferences): Promise<BackupLocalFileRecord> {
    await checkLocalBackupDirectoryWritable(await ensureLocalBackupDirectory(this.context))
    const backup = await this.encodeEncryptedBackup(passphrase, content)
    const fileName = `koma-backup-${Date.now()}${BACKUP_FILE_EXTENSION}`
    const record = await this.writeLocalBackup(fileName, backup.bytes, backup.preview)
    DiagnosticLogger.info('backup', 'local_export_encrypted', '[Backup] step=local_export_encrypted')
    return record
  }

  async loadAutomaticPreferences(forBackground: boolean = false): Promise<BackupAutomaticPreferences> {
    return queueBackupPreferences(async (): Promise<BackupAutomaticPreferences> => {
      const value = await this.readAutomaticPreferences()
      if (!BackupRestoreActivity.isRestoring()) this.managementState().automaticPreferences = value
      if (!forBackground) return value
      const schedule = normalizeBackupAutomaticPreferences(value)
      schedule.directoryUri = automaticBackupDirectorySetting(value.directoryUri ?? '')
      return schedule
    })
  }

  async automaticEncryptionConfigured(): Promise<boolean> {
    return await readAutomaticBackupPassphrase() !== undefined
  }

  async saveAutomaticEncryption(passphrase?: string): Promise<void> {
    return await queueBackupPreferences(() => BackupRestoreActivity.runWrite(() => saveAutomaticBackupPassphrase(passphrase)))
  }

  /** @throws 读取备份偏好或后台结果失败时向调用者传播。 */
  private async readAutomaticPreferences(): Promise<BackupAutomaticPreferences> {
    const store = await this.automaticPreferences()
    const enabled = await store.get(BACKUP_AUTOMATIC_ENABLED_KEY, DEFAULT_BACKUP_AUTOMATIC_PREFERENCES.enabled) as boolean
    const intervalHours = await store.get(BACKUP_AUTOMATIC_INTERVAL_HOURS_KEY, DEFAULT_BACKUP_AUTOMATIC_PREFERENCES.intervalHours) as number
    const retentionCount = await store.get(BACKUP_AUTOMATIC_RETENTION_COUNT_KEY, DEFAULT_BACKUP_AUTOMATIC_PREFERENCES.retentionCount) as number
    let lastRunAt = await store.get(BACKUP_AUTOMATIC_LAST_RUN_AT_KEY, DEFAULT_BACKUP_AUTOMATIC_PREFERENCES.lastRunAt) as number
    let lastFailureCode = await store.get(BACKUP_AUTOMATIC_LAST_FAILURE_CODE_KEY, DEFAULT_BACKUP_AUTOMATIC_PREFERENCES.lastFailureCode) as string
    const backgroundResultPath = `${this.context.filesDir}/${BACKUP_BACKGROUND_RESULT}`
    if (fs.accessSync(backgroundResultPath)) {
      const background = JSON.parse(fs.readTextSync(backgroundResultPath)) as BackgroundBackupResult
      if (background.at > lastRunAt) lastFailureCode = background.failureCode
      lastRunAt = Math.max(lastRunAt, background.lastRunAt)
    }
    const directoryOwnedModes = await store.get(BACKUP_AUTOMATIC_DIRECTORY_MODES_KEY, 0) as number
    const directoryUri = automaticBackupDirectoryUri(await store.get(BACKUP_AUTOMATIC_DIRECTORY_KEY, '') as string)
    const cloudEnabled = await store.get(BACKUP_AUTOMATIC_CLOUD_KEY, directoryUri === LEGACY_BACKUP_CLOUD_DIRECTORY) as boolean
    const backgroundEnabled = await store.get(BACKUP_AUTOMATIC_BACKGROUND_KEY,
      DEFAULT_BACKUP_AUTOMATIC_PREFERENCES.backgroundEnabled === true) as boolean
    return normalizeBackupAutomaticPreferences({
      directoryUri, directoryOwnedModes, cloudEnabled, backgroundEnabled,
      enabled,
      intervalHours,
      retentionCount,
      lastRunAt,
      lastFailureCode,
    })
  }

  async saveAutomaticPreferences(patch: BackupAutomaticPreferencesPatch): Promise<BackupAutomaticPreferences> {
    return queueBackupPreferences(() => BackupRestoreActivity.runWrite(async (): Promise<BackupAutomaticPreferences> => {
      if (patch.cloudEnabled === true && !appMembership.hasProAccess()) throw new Error('membership_pro_required')
      const current = await this.readAutomaticPreferences()
      const directoryChanged = patch.directoryUri !== undefined && patch.directoryUri !== current.directoryUri
      const next = normalizeBackupAutomaticPreferences({
        directoryUri: patch.directoryUri ?? current.directoryUri,
        directoryOwnedModes: patch.directoryUri === undefined || patch.directoryUri === current.directoryUri
          ? (current.directoryOwnedModes ?? 0) | (patch.directoryOwnedModes ?? 0) : patch.directoryOwnedModes ?? 0,
        cloudEnabled: patch.cloudEnabled ?? current.cloudEnabled,
        backgroundEnabled: patch.backgroundEnabled ?? current.backgroundEnabled,
        enabled: patch.enabled ?? current.enabled,
        intervalHours: patch.intervalHours ?? current.intervalHours,
        retentionCount: patch.retentionCount ?? current.retentionCount,
        lastRunAt: current.lastRunAt,
        // A failure from the previous directory no longer describes the newly selected target.
        lastFailureCode: directoryChanged ? '' : current.lastFailureCode,
      })
      try { await this.persistAutomaticPreferences(next) }
      catch (error) {
        if (next.directoryUri && next.directoryUri !== current.directoryUri && next.directoryOwnedModes) {
          try { await this.releaseOwnedBackupDirectory(next.directoryUri, next.directoryOwnedModes) }
          catch (releaseError) { DiagnosticLogger.exception('backup', 'directory_release_failed', releaseError as Error) }
        }
        throw error as Error
      }
      if (current.directoryUri && current.directoryUri !== next.directoryUri && current.directoryOwnedModes) {
        try {
          await this.releaseOwnedBackupDirectory(current.directoryUri, current.directoryOwnedModes)
        } catch (error) { DiagnosticLogger.exception('backup', 'directory_release_failed', error as Error) }
      }
      return next
    }))
  }

  /** @throws 目录权限释放或核验失败时向偏好保存流程传播。 */
  private async releaseOwnedBackupDirectory(uri: string, ownedModes: number): Promise<void> {
    await releaseAutomaticBackupDirectory(uri, ownedModes, liveLocalFolderRoots(this.context.filesDir))
  }

  /** @throws 保存或回滚自动备份偏好失败时向调用者传播。 */
  private async persistAutomaticPreferences(preferencesValue: BackupAutomaticPreferences): Promise<void> {
    const normalized = normalizeBackupAutomaticPreferences(preferencesValue)
    const store = await this.automaticPreferences()
    const keys: string[] = [BACKUP_AUTOMATIC_DIRECTORY_MODES_KEY, BACKUP_AUTOMATIC_DIRECTORY_KEY, BACKUP_AUTOMATIC_CLOUD_KEY,
      BACKUP_AUTOMATIC_BACKGROUND_KEY, BACKUP_AUTOMATIC_ENABLED_KEY, BACKUP_AUTOMATIC_INTERVAL_HOURS_KEY,
      BACKUP_AUTOMATIC_RETENTION_COUNT_KEY, BACKUP_AUTOMATIC_LAST_RUN_AT_KEY, BACKUP_AUTOMATIC_LAST_FAILURE_CODE_KEY]
    const values: preferences.ValueType[] = [normalized.directoryOwnedModes ?? 0,
      automaticBackupDirectorySetting(normalized.directoryUri ?? ''), normalized.cloudEnabled === true,
      normalized.backgroundEnabled === true, normalized.enabled, normalized.intervalHours,
      normalized.retentionCount, normalized.lastRunAt, normalized.lastFailureCode]
    try {
      await this.writeBackupPreferenceValues(store, keys, values, 'backup_automatic_preferences_rollback_failed')
    } catch (error) {
      if ((error as Error).message === 'backup_automatic_preferences_rollback_failed') {
        this.managementState().automaticPreferences = undefined
      }
      throw error as Error
    }
    this.managementState().automaticPreferences = normalized
  }

  private async writeBackupPreferenceValues(store: preferences.Preferences, keys: string[],
    values: preferences.ValueType[], rollbackFailure: string): Promise<void> {
    const existed: boolean[] = keys.map((key: string): boolean => store.hasSync(key))
    const previous: preferences.ValueType[] = keys.map((key: string): preferences.ValueType => store.getSync(key, ''))
    try {
      for (let i = 0; i < keys.length; i++) await store.put(keys[i], values[i])
      await store.flush()
    } catch (error) {
      let rollbackFailed = false
      // Keep trying independent fields but do not flush a partial restoration.
      for (let i = 0; i < keys.length; i++) {
        try {
          if (existed[i]) store.putSync(keys[i], previous[i])
          else store.deleteSync(keys[i])
        } catch (_rollbackError) {
          rollbackFailed = true
        }
      }
      if (rollbackFailed) throw new Error(rollbackFailure)
      try {
        await store.flush()
      } catch (_rollbackError) {
        throw new Error(rollbackFailure)
      }
      throw error as Error
    }
  }

  async loadContentPreferences(): Promise<BackupContentPreferences> {
    return queueBackupPreferences(async (): Promise<BackupContentPreferences> => {
      const value = await this.readContentPreferences()
      if (!BackupRestoreActivity.isRestoring()) this.managementState().contentPreferences = value
      return value
    })
  }

  /** @throws 读取备份内容偏好失败时向调用者传播。 */
  private async readContentPreferences(): Promise<BackupContentPreferences> {
    const store = await this.contentPreferences()
    const includeSettings =
      await store.get(BACKUP_CONTENT_INCLUDE_SETTINGS_KEY, DEFAULT_BACKUP_CONTENT_PREFERENCES.includeSettings) as boolean
    const includeDownloadQueue =
      await store.get(BACKUP_CONTENT_INCLUDE_DOWNLOAD_QUEUE_KEY, DEFAULT_BACKUP_CONTENT_PREFERENCES.includeDownloadQueue) as boolean
    const includeTrackerMappings =
      await store.get(BACKUP_CONTENT_INCLUDE_TRACKER_MAPPINGS_KEY, DEFAULT_BACKUP_CONTENT_PREFERENCES.includeTrackerMappings) as boolean
    const parts = savedBackupParts(await store.get('backup.content.parts', '') as string)
      .filter((key: string): boolean => BACKUP_PARTS.includes(key))
    return normalizeBackupContentPreferences({
      parts: parts.length ? checkedParts(parts) : undefined,
      includeSettings,
      includeDownloadQueue,
      includeTrackerMappings,
    })
  }

  async saveContentPreferences(preferencesValue: BackupContentPreferences): Promise<void> {
    return queueBackupPreferences(() => BackupRestoreActivity.runWrite(async (): Promise<void> => {
      const normalized = normalizeBackupContentPreferences(preferencesValue)
      const store = await this.contentPreferences()
      const keys: string[] = [BACKUP_CONTENT_INCLUDE_SETTINGS_KEY, BACKUP_CONTENT_INCLUDE_DOWNLOAD_QUEUE_KEY,
        BACKUP_CONTENT_INCLUDE_TRACKER_MAPPINGS_KEY, 'backup.content.parts']
      const values: preferences.ValueType[] = [normalized.includeSettings, normalized.includeDownloadQueue,
        normalized.includeTrackerMappings, normalized.parts?.join(',') ?? '']
      try {
        await this.writeBackupPreferenceValues(store, keys, values, 'backup_content_preferences_rollback_failed')
      } catch (error) {
        if ((error as Error).message === 'backup_content_preferences_rollback_failed') {
          this.managementState().contentPreferences = undefined
        }
        throw error as Error
      }
      this.managementState().contentPreferences = normalized
    }))
  }

  async runAutomaticLocalBackupIfDue(now: number = Date.now(), requireForeground: boolean = false,
    canStart?: () => boolean): Promise<BackupAutomaticRunResult> {
    return this.requestAutomaticLocalBackup('due', now, requireForeground, canStart)
  }

  async runAutomaticLocalBackupNow(now: number = Date.now()): Promise<BackupAutomaticRunResult> {
    return this.requestAutomaticLocalBackup('manual', now, false)
  }

  private requestAutomaticLocalBackup(
    reason: 'due' | 'manual', now: number, requireForeground: boolean, canStart?: () => boolean,
  ): Promise<BackupAutomaticRunResult> {
    const active = automaticBackupInFlight
    const activeReason = automaticBackupInFlightReason
    if (active !== undefined) {
      if (reason === 'manual') {
        return active.then((result: BackupAutomaticRunResult): Promise<BackupAutomaticRunResult> | BackupAutomaticRunResult => {
          const skippedDue = activeReason === 'due' && !result.ran && result.failureCode === undefined
          return skippedDue ? this.requestAutomaticLocalBackup(reason, now, requireForeground) : result
        })
      }
      return active
    }
    automaticBackupInFlightReason = reason
    // Reserve the slot before preference IO; restore admission covers export, pruning and status commit.
    const operation = Promise.resolve().then(() => BackupRestoreActivity.runWrite(() =>
      this.runAdmittedAutomaticLocalBackup(reason, now, requireForeground, canStart)))
    automaticBackupInFlight = operation.finally(() => {
      automaticBackupInFlight = undefined
      automaticBackupInFlightReason = undefined
    })
    return automaticBackupInFlight
  }

  private async runAdmittedAutomaticLocalBackup(
    reason: 'due' | 'manual', now: number, requireForeground: boolean, canStart?: () => boolean,
  ): Promise<BackupAutomaticRunResult> {
    const preferencesValue = await this.loadAutomaticPreferences()
    if (reason === 'due' && !preferencesValue.enabled) {
      return {
        ran: false,
        deletedCount: 0,
        preferences: preferencesValue,
        skippedReason: 'disabled',
      }
    }
    const intervalMs = preferencesValue.intervalHours * 60 * 60 * 1000
    if (reason === 'due' && preferencesValue.lastRunAt > 0 && now - preferencesValue.lastRunAt < intervalMs) {
      return {
        ran: false,
        deletedCount: 0,
        preferences: preferencesValue,
        skippedReason: 'not_due',
      }
    }
    if (reason === 'due' && requireForeground && !connectAppForegroundState().active) {
      return { ran: false, deletedCount: 0, preferences: preferencesValue, skippedReason: 'background' }
    }
    if (reason === 'due' && canStart !== undefined && !canStart()) {
      return { ran: false, deletedCount: 0, preferences: preferencesValue, skippedReason: 'reader_active' }
    }
    if (reason === 'due' && requireForeground) {
      return this.runGuardedForegroundBackup(now, intervalMs, preferencesValue, canStart)
    }
    DiagnosticLogger.info('backup', 'auto_started', '[Backup] step=auto_started reason=' + reason)
    return this.runAutomaticLocalBackupWithPreferences(now)
  }

  private async runGuardedForegroundBackup(now: number, intervalMs: number, preferencesValue: BackupAutomaticPreferences,
    canStart?: () => boolean): Promise<BackupAutomaticRunResult> {
    const admitted = await queueBackupPreferences(async (): Promise<boolean> => {
      const store = await this.automaticPreferences()
      const previous = normalizeBackupAutomaticLastRunAt(await store.get(BACKUP_FOREGROUND_ATTEMPT_KEY, 0) as number)
      // A process can die during encoding before either the success or failure handler runs.
      // Do not launch the same due backup on every reopen. An explicit retry and scheduled backup are independent.
      if (previous > 0 && now >= previous && now - previous < intervalMs) return false
      await this.writeBackupPreferenceValues(store, [BACKUP_FOREGROUND_ATTEMPT_KEY], [now],
        'backup_foreground_attempt_write_failed')
      return true
    })
    if (!admitted) return { ran: false, deletedCount: 0, preferences: preferencesValue, skippedReason: 'interrupted_attempt' }
    try {
      if (!connectAppForegroundState().active) {
        return { ran: false, deletedCount: 0, preferences: preferencesValue, skippedReason: 'background' }
      }
      if (canStart !== undefined && !canStart()) {
        return { ran: false, deletedCount: 0, preferences: preferencesValue, skippedReason: 'reader_active' }
      }
      DiagnosticLogger.info('backup', 'auto_started', '[Backup] step=auto_started reason=due')
      return await this.runAutomaticLocalBackupWithPreferences(now)
    } finally {
      try {
        await queueBackupPreferences(async (): Promise<void> => {
          const store = await this.automaticPreferences()
          await this.writeBackupPreferenceValues(store, [BACKUP_FOREGROUND_ATTEMPT_KEY], [0],
            'backup_foreground_attempt_clear_failed')
        })
      } catch (error) {
        DiagnosticLogger.exception('backup', 'foreground_attempt_clear_failed', error as Error)
      }
    }
  }

  /** @throws 备份目录访问或清理失败时向调用方传播。 */
  async pruneLocalBackups(retentionCount: number): Promise<number> {
    const keepCount = normalizeBackupAutomaticRetentionCount(retentionCount)
    const directory = await ensureLocalBackupDirectory(this.context)
    return pruneLocalBackupHistory(directory, keepCount)
  }

  managementState(): BackupManagementState {
    // The public root resolves asynchronously; the page keeps the same state owner across that transition.
    const directory = this.context.filesDir
    let state = backupManagementStates.get(directory)
    if (state === undefined) {
      state = new BackupManagementState()
      backupManagementStates.set(directory, state)
    }
    return state
  }

  async refreshLocalBackupList(): Promise<void> {
    const state = this.managementState()
    const sequence = ++state.refreshSequence
    try {
      await ensureLocalBackupDirectory(this.context)
      const files = new Map<string, CachedLocalBackupFile>()
      let unreadable = false
      for (const fileName of await this.localBackupFileNames()) {
        if (sequence !== state.refreshSequence) return
        try {
          const file = await this.scanLocalBackupFile(fileName, state.files.get(fileName))
          if (file !== undefined) files.set(fileName, file)
        } catch (error) {
          // Public storage may contain a damaged or unrelated JSON file. Keep other backups usable.
          unreadable = true
          DiagnosticLogger.exception('backup_management_page', 'local_file_scan_failed', error as Error)
          const cached = state.files.get(fileName)
          if (cached !== undefined) files.set(fileName, cached)
        }
      }
      if (sequence !== state.refreshSequence) return
      const records = this.sortLocalBackupRecords(Array.from(files.values()).map(
        (file: CachedLocalBackupFile): BackupLocalFileRecord => file.record))
      const previous = state.records
      state.files = files
      if (previous === undefined || records.length !== previous.length ||
        records.some((record: BackupLocalFileRecord, index: number): boolean => record !== previous[index])) {
        state.records = records
      }
      state.failed = unreadable
    } catch (_error) {
      if (sequence !== state.refreshSequence) return
      // A failed scan must leave the last readable rows available for retry.
      state.failed = true
      DiagnosticLogger.error('backup_management_page', 'local_list_failed', '[BackupManagement] step=local_list_failed code=backup_local_list_failed')
    }
  }

  private async scanLocalBackupFile(fileName: string, cached?: CachedLocalBackupFile): Promise<CachedLocalBackupFile | undefined> {
    const path = this.localBackupPath(fileName)
    try {
      const stat = await fs.stat(path)
      const fingerprint = `${stat.ino}:${stat.size}:${stat.mtimeNs ?? stat.mtime}:${stat.ctimeNs ?? stat.ctime}`
      if (cached?.fingerprint === fingerprint) return cached
      return { fingerprint, record: this.localBackupRecord(fileName, stat.size, await this.previewBackupFile(path)) }
    } catch (error) {
      if ((error as BusinessError).code === BACKUP_FILE_NOT_FOUND) return undefined
      throw error as Error
    }
  }

  /** @throws 备份目录创建或列举失败时向调用者传播。 */
  private async localBackupFileNames(): Promise<string[]> {
    const directory = this.localBackupsDir()
    ensureDir(directory)
    const options: ListFileOptions = { recursion: false, listNum: 0 }
    return (await fs.listFile(directory, options))
      .map((name: string): string => name.replace(/\\/g, '/').replace(/^\/+/, '').replace(/\/+$/, ''))
      .filter((name: string): boolean => isLocalBackupFileName(name))
  }

  /** @throws 备份目录列举失败时向调用方传播；单个不可读的旧文件不阻断列表。 */
  async listLocalBackups(): Promise<BackupLocalFileRecord[]> {
    await ensureLocalBackupDirectory(this.context)
    const fileNames = await this.localBackupFileNames()
    const records: BackupLocalFileRecord[] = []
    for (let index = 0; index < fileNames.length; index += 1) {
      // Retention must not fail because one unrelated legacy file is unreadable.
      const record = await this.readLocalBackupRecordAsync(fileNames[index])
      if (record !== undefined) {
        records.push(record)
      }
    }
    return this.sortLocalBackupRecords(records)
  }

  private sortLocalBackupRecords(records: BackupLocalFileRecord[]): BackupLocalFileRecord[] {
    return records.sort((left: BackupLocalFileRecord, right: BackupLocalFileRecord): number => {
      const exportedDiff = right.preview.exportedAt - left.preview.exportedAt
      return exportedDiff !== 0 ? exportedDiff : right.fileName.localeCompare(left.fileName)
    })
  }

  /** @throws 名称无效、重命名或读回失败时向调用者传播。 */
  async renameLocalBackup(fileName: string, displayName: string): Promise<BackupLocalFileRecord> {
    await ensureLocalBackupDirectory(this.context)
    const sourceName = this.requireLocalBackupFileName(fileName)
    const extension = backupFileExtension(sourceName)
    const targetName = this.uniqueLocalBackupFileName(normalizeLocalBackupFileName(displayName, sourceName, extension), sourceName)
    const sourcePath = this.localBackupPath(sourceName)
    const targetPath = this.localBackupPath(targetName)
    if (targetName !== sourceName) {
      fs.moveFileSync(sourcePath, targetPath, 0)
    }
    const record = await this.readLocalBackupRecordAsync(targetName)
    if (record === undefined) {
      throw new Error('backup_local_rename_failed')
    }
    DiagnosticLogger.info('backup', 'local_rename', '[Backup] step=local_rename')
    return record
  }

  /** @throws 名称无效或备份文件删除失败时向调用者传播。 */
  async deleteLocalBackup(fileName: string): Promise<void> {
    await ensureLocalBackupDirectory(this.context)
    const safeName = this.requireLocalBackupFileName(fileName)
    const path = this.localBackupPath(safeName)
    if (fs.accessSync(path)) {
      fs.unlinkSync(path)
    }
    DiagnosticLogger.info('backup', 'local_delete', '[Backup] step=local_delete')
  }

  /** @throws 备份名称、读取或预览失败时向调用方传播。 */
  async selectLocalBackup(fileName: string): Promise<BackupImportSelectionPreview> {
    await ensureLocalBackupDirectory(this.context)
    const safeName = this.requireLocalBackupFileName(fileName)
    const selection = await this.decodeBackupPath(this.localBackupPath(safeName))
    DiagnosticLogger.info('backup', 'local_select', '[Backup] step=local_select')
    return selection
  }

  /** @throws 云备份读取或预览失败时向调用方传播。 */
  async selectCloudBackup(fileName: string): Promise<BackupImportSelectionPreview> {
    return this.decodeBackupPath(cloudBackupPath(this.context, fileName))
  }

  /** @throws 业务数据或设置读取失败时向备份生成流程传播。 */
  private async buildBackupMetadata(schemaVersion: number, content?: BackupContentPreferences): Promise<KomaBackupDocument> {
    const contentPreferences = content === undefined ? await this.loadContentPreferences() :
      normalizeBackupContentPreferences(content)
    const keys = backupParts(contentPreferences)
    if (needsReadingSnapshot(keys) && appReaderSessionStore(this.context.filesDir).flush() === false) {
      throw new Error('reader_progress_save_failed')
    }
    const partial = keys.join() !== STANDARD_PARTS.join()
    if (keys.includes('chapterOrders')) chapterOrderLocalStore.ensureDirectory(this.context.filesDir)
    const sourceSettingObservations = keys.includes('sources') ? await appSourceSettingObservationStore.exportAll() : undefined
    const document: KomaBackupDocument = {
      schemaVersion: partial ? SELECTIVE_SCHEMA : schemaVersion,
      parts: partial ? keys : undefined,
      exportedAt: Date.now(),
      encryption: {
        state: BACKUP_ENCRYPTION_STATE,
        algorithm: 'none',
      },
      libraryStore: emptyLibraryStorePayload(),
      readingProgress: emptyReaderProgressPayload(),
      chapterOrders: keys.includes('chapterOrders') ? chapterOrderLocalStore.exportForBackup() : undefined,
      aiConfiguration: keys.includes('ai') ? await exportAiConfiguration(this.context) : undefined,
      remoteServers: keys.includes('servers') ? await this.exportRemoteServers() : undefined,
      sourceSettings: keys.includes('sources') ? appSourceSettingsStore.exportAll() : undefined,
      sourceSettingObservations,
      sourceFilterPreferences: keys.includes('filters') ? appSourceFilterPreferencesStore.exportAll() : undefined,
    }
    if (keys.includes('plugins')) document.imageRules = await ImageRuleStore.forContext(this.context).exportSnapshot()
    if (keys.includes('banners')) document.bannerFilters = await new ReaderPreferencesStore(this.context).exportBannerOverrides()

    if (contentPreferences.includeSettings) {
      if (keys.includes('reader')) document.settings = await new ReaderPreferencesStore(this.context).load()
      document.applicationSettings = await exportApplicationSettings(this.context)
      if (keys.includes('subscriptions')) document.sourceIndexUrl = await this.exportSourceIndexUrl()
      if (keys.includes('tracking')) document.trackerSyncPreferences = await this.exportTrackerSyncPreferences()
    }
    // The empty marker carries the inclusion choice until the worker takes a persisted snapshot.
    if (contentPreferences.includeDownloadQueue) document.downloadQueue = ''
    if (contentPreferences.includeTrackerMappings) {
      document.trackerMappings = await this.exportTrackerMappings()
    }
    if (keys.includes('local')) {
      const appearance = await preferences.getPreferences(this.context, APPEARANCE_PREFERENCES_STORE_NAME)
      const browse = await preferences.getPreferences(this.context, 'koma_source_browse_preferences_v1')
      const mode = await readResumeMiniBarMode(appearance)
      document.localChoices = { miniBar: mode !== ResumeMiniBarMode.OFF, miniBarDirect: mode === ResumeMiniBarMode.READ,
        section: await browse.get('sourceBrowse.rootSection', 'libraries') === 'sources' ? 'sources' : 'libraries' }
    }
    if (partial) filterBackupMetadata(document, keys)
    return document
  }

  async import(json: BackupRestorePayload, isCurrent?: () => boolean, observe?: BackupRestoreWriteObserver, selected?: string[]): Promise<BackupRestoreCompletion> {
    return await this.importDocument(json, false, isCurrent, observe, selected)
  }

  async importDecrypted(json: BackupRestorePayload, isCurrent?: () => boolean,
    observe?: BackupRestoreWriteObserver, selected?: string[]): Promise<BackupRestoreCompletion> {
    return await this.importDocument(json, true, isCurrent, observe, selected)
  }

  /** The restore is durable after commit. Report subsequent reload and cleanup errors independently. */
  private async importDocument(json: BackupRestorePayload, allowEncryptedContentSchema: boolean,
    isCurrent?: () => boolean, observe?: BackupRestoreWriteObserver, selected?: string[]): Promise<BackupRestoreCompletion> {
    const attachments = new BackupRestoreAttachments(this.context.cacheDir)
    try {
      return await this.restoreSelectedDocument(json, allowEncryptedContentSchema, attachments, isCurrent, observe, selected)
    } finally {
      try { await attachments.discard() } catch (error) {
        DiagnosticLogger.exception('backup', 'restore_attachment_cleanup_failed', error as Error)
      }
    }
  }

  private async restoreSelectedDocument(json: BackupRestorePayload, allowEncryptedContentSchema: boolean,
    attachments: BackupRestoreAttachments, isCurrent?: () => boolean,
    observe?: BackupRestoreWriteObserver, selected?: string[]): Promise<BackupRestoreCompletion> {
    let prepared: PreparedBackupRestore
    try {
      console.info('[BackupRecovery] step=validating_document')
      prepared = await prepareBackupRestoreDocument(await this.resolveSelectedBackup(json, attachments), allowEncryptedContentSchema)
      console.info('[BackupRecovery] step=document_validated')
    } catch (error) {
      DiagnosticLogger.exception('backup', 'restore_validation_failed', error as Error)
      if ((error as Error).message === 'backup_version_unsupported') throw error as Error
      if ((error as BusinessError).code === BACKUP_FILE_NO_SPACE) throw new Error('backup_restore_storage_full')
      throw new Error('backup_content_invalid')
    }
    const document = prepared.document
    const available = document.parts ?? STANDARD_PARTS
    const keys = selected === undefined ? available : checkedParts(selected)
    if (keys.some((key: string): boolean => !available.includes(key))) throw new Error('backup_content_invalid')
    const partial = document.parts !== undefined || selected !== undefined
    // An unselected configuration is never written. Its identity ledger, if
    // present, still identifies the owner of selected books and downloads.
    const fileServers = document.remoteServers
    if (partial) filterBackupMetadata(document, keys)
    // The confirmation remains valid only while the same restore preview is open.
    if (!await BackupRestoreActivity.beginRestoreWhenIdle(isCurrent, observe)) throw new Error('backup_restore_cancelled')
    let sourcePlan: PreparedSourcePackageRestore | undefined
    const undo = new BackupUndo()
    let checkpoint: BackupRestoreCheckpoint | undefined
    let obsoleteThumbnails: string[] = []
    let committed = false
    let refreshFailed = false
    let cleanupFailed = false
    let sourcesChanged = false
    let stage = 'restore_prepare_failed'
    try {
      appSourceSettingObservationStore.invalidateCachedDocument()
      // Retire in-flight results before restoring durable subscription choices.
      // Keep construction inside cleanup: its cache directory may fail to open.
      new SourceIndexService(this.context).invalidateForBackupRestore()
      appSourcePackageManagerCache.invalidate()
      await signalDeviceSyncRestoreStart()
      beginAutomationRestore(this.context)
      const sessionStore = appReaderSessionStore(this.context.filesDir)
      // Include already pending progress and canonical queue storage in the original state.
      if (sessionStore.flush() === false) throw new Error('reader_progress_save_failed')
      if (document.downloadQueue !== undefined || document.applicationSettings?.downloadPreferences !== undefined) {
        const storageBase = await ensureKomaContentStorageBase(this.context)
        new OfflineDownloadQueueStore(storageBase, this.context.filesDir).migratePublicQueue()
      }
      const assetRunId = util.generateRandomUUID()
      const assets = new BackupRestoredAssetDirectories(this.context.filesDir, assetRunId)
      checkpoint = await BackupRestoreCheckpoint.prepare(this.context, false, assetRunId)
      const privateBefore = keys.includes('bookmarks') && document.pageBookmarks !== undefined ?
        await privateBookmarkWorks(this.context) : undefined
      if (document.schemaVersion >= BACKUP_SCHEMA_VERSION_V2 && document.sourcePackages !== undefined) {
        const sourcePreparation = await prepareSourcePackagesFromBackup(this.context, document.sourcePackages,
          attachments.items<SourcePackageBackupEntry>('sourcePackages'), assets.sources)
        if (!sourcePreparation.ok || sourcePreparation.plan === undefined) {
          throw new Error('Invalid backup source packages: ' + (sourcePreparation.reasonCode ?? 'restore_failed'))
        }
        sourcePlan = sourcePreparation.plan
      }
      console.info('[BackupRecovery] step=sources_staged')
      const dir = this.context.filesDir
      const personal: BackupPersonalItem[] = document.personalItems ?? prepared.library.comics as BackupPersonalItem[]
      const withServers = keys.includes('servers')
      const ownership = (fileServers || document.suwayomiIdentities) && (withServers || needsSuwayomiIdentities(keys)) ?
        await this.serverIdentitiesForRestore(fileServers, withServers, document.suwayomiIdentities) : undefined
      const translate = ownership && (ownership.replacements.size || ownership.conflicts.size || ownership.unlinked?.length) ?
        new SuwayomiBackupIds(ownership) : undefined
      const needsLocal = partial && (keys.includes('shelf') ?
        ['notes', 'covers', 'enhanced'].some((key: string): boolean => !keys.includes(key)) :
        needsShelfSnapshot(keys))
      const local = needsLocal ? readLibraryBackupDocument(dir) ?? JSON.parse(emptyLibraryStorePayload()) as PersistedLibraryStoreDocument : undefined
      const byId = new Map<string, PersistedComic>()
      local?.comics.forEach((row: PersistedComic): void => { byId.set(row.id, row) })
      const covers = keys.includes('covers')
      const enhanced = keys.includes('enhanced')
      if (covers || enhanced) {
        if (!Array.isArray(personal)) throw new Error('backup_content_invalid')
        for (const item of personal) {
          if (!covers && item.customCoverUri) {
            item.coverUri = undefined
            item.customCoverUri = undefined
          }
          if (!enhanced) item.enhancedCoverUri = undefined
        }
        // Streaming attachments still refer to the IDs in the original file.
        const matching = keys.includes('shelf') ? undefined : new Set<string>(Array.from(byId.keys()))
        if (matching && translate) {
          for (const item of personal) {
            if (byId.has(translate.key(item.id, false))) matching.add(item.id)
          }
        }
        await prepareRestoredComicCovers(assets.covers, personal,
          covers ? document.customCovers : undefined, enhanced ? document.enhancedCovers : undefined,
          covers ? attachments.items<ComicCoverBackup>('customCovers') : undefined,
          enhanced ? attachments.items<ComicCoverBackup>('enhancedCovers') : undefined,
          matching)
      }
      console.info('[BackupRecovery] step=covers_staged')
      stage = 'restore_write_failed'
      // Check ownership before writing a single book or merging local
      // bookmarks into the incoming snapshot. The checkpoint includes this
      // preference store if a later shelf or reader write fails.
      translate?.apply(document, prepared.library, prepared.reader, keys, keys.includes('shelf') ? undefined : byId)
      if (withServers && document.remoteServers !== undefined) {
        await this.importRemoteServers(document.remoteServers, ownership)
      } else if (translate && ownership?.unlinked?.length) {
        const added = translate.selected(ownership.unlinked)
        if (added.length) {
          const localIds = parseRemoteServerEndpointIdentities(ownership.endpointIdentities)
          const store = await preferences.getPreferences(this.context, REMOTE_SERVER_STORE_NAME)
          await store.put(REMOTE_SERVER_ENDPOINT_IDENTITIES_KEY, JSON.stringify(localIds.concat(added)))
          await store.flush()
        }
      }
      if (!partial) {
        writeLiveLibrarySnapshot(dir, prepared.library)
        writeLiveReaderSnapshot(dir, prepared.reader, ['progress', 'bookmarks'])
      } else {
        // Resolve matches only after acquiring the restore gate. The preview may be minutes old.
        if (!needsLocal && keys.includes('shelf')) {
          writeLiveLibrarySnapshot(dir, prepared.library)
        } else if (local !== undefined) {
          if (keys.includes('shelf')) {
            const preserve = ['notes', 'covers', 'enhanced'].filter((key: string): boolean => !keys.includes(key))
            for (const row of prepared.library.comics) {
              if (!covers) {
                if (row.sourceCoverUri || row.customCoverUri || row.coverUri === 'attachment') row.coverUri = row.sourceCoverUri
                row.customCoverUri = undefined
                row.sourceCoverUri = undefined
              }
              if (!enhanced) {
                row.enhancedCoverUri = undefined
                row.enhancedCoverModel = undefined
              }
              if (!keys.includes('notes')) row.personalNotes = undefined
              const original = byId.get(row.id)
              if (original) mergePersonal(row, original as BackupPersonalItem, preserve)
            }
            writeLiveLibrarySnapshot(dir, prepared.library)
          } else {
            let matched = false
            for (const item of personal) {
              const target = byId.get(item.id)
              if (!target) continue
              mergePersonal(target, item, keys)
              matched = true
            }
            if (matched) writeLiveLibrarySnapshot(dir, local)
          }
        }
        if (needsReadingSnapshot(keys)) {
          const current = includesAllReading(keys) ?
            prepared.reader : readReaderBackupDocument(dir) ?? parseReaderBackupSnapshot(emptyReaderProgressPayload())
          writeLiveReaderSnapshot(dir, mergeReading(current, prepared.reader, keys), keys)
        }
      }
      stage = 'restore_local_failed'
      if (document.localChoices !== undefined && keys.includes('local')) {
        const choices = document.localChoices
        if (typeof choices.miniBar !== 'boolean' || !['sources', 'libraries'].includes(choices.section) ||
          (choices.miniBarDirect !== undefined && typeof choices.miniBarDirect !== 'boolean')) throw new Error('backup_content_invalid')
        const appearance = await preferences.getPreferences(this.context, APPEARANCE_PREFERENCES_STORE_NAME)
        const browse = await preferences.getPreferences(this.context, 'koma_source_browse_preferences_v1')
        const mode = !choices.miniBar ? ResumeMiniBarMode.OFF :
          choices.miniBarDirect ? ResumeMiniBarMode.READ : ResumeMiniBarMode.EXPAND
        await appearance.put(RESUME_MINI_BAR_MODE_KEY, mode)
        await appearance.flush()
        await browse.put('sourceBrowse.rootSection', choices.section)
        await browse.flush()
      }
      stage = 'restore_settings_failed'
      if (document.schemaVersion >= BACKUP_SCHEMA_VERSION) {
        this.importSourceSettings(document.sourceSettings)
        if (document.sourceSettingObservations !== undefined) {
          await appSourceSettingObservationStore.importDuringRestore(document.sourceSettingObservations)
        }
        this.importSourceFilterPreferences(document.sourceFilterPreferences)
        await this.importSourceIndexUrl(document.sourceIndexUrl)
        await this.importDownloadQueue(document.downloadQueue)
        await this.importTrackerMappings(document.trackerMappings)
        await this.importTrackerSyncPreferences(document.trackerSyncPreferences)
      }
      if (document.schemaVersion >= BACKUP_SCHEMA_VERSION_V2) {
        if (sourcePlan !== undefined) {
          const restored = await sourcePlan.commit(true)
          if (!restored.ok) throw new Error('Backup source registry commit failed')
          sourcesChanged = restored.restoredCount > 0
        }
        await this.importSettings(document.settings)
        if (document.imageRules !== undefined) await ImageRuleStore.forContext(this.context).restore(document.imageRules)
        if (document.bannerFilters !== undefined) await new ReaderPreferencesStore(this.context).restoreBannerOverrides(document.bannerFilters)
        await importApplicationSettings(this.context, document.applicationSettings)
      }
      stage = 'restore_chapter_orders_failed'
      if (keys.includes('chapterOrders') && document.chapterOrders !== undefined) {
        chapterOrderLocalStore.ensureDirectory(this.context.filesDir)
        chapterOrderLocalStore.restoreFromBackup(document.chapterOrders)
      }
      if (keys.includes('bookmarks') && document.pageBookmarks !== undefined) {
        stage = 'restore_page_bookmarks_failed'
        obsoleteThumbnails = await restorePageBookmarks(this.context, document.pageBookmarks, privateBefore)
      }
      stage = 'restore_footprints_failed'
      if (keys.includes('footprints') && document.footprints !== undefined) await restoreFootprints(this.context, document.footprints)
      stage = 'restore_automation_failed'
      if (!partial || keys.includes('shelf') || keys.includes('library')) await resetGeneratedAutomationWork(this.context)
      // Rebuild disabled-address guards before opening the restore gate. A
      // successful restore must never expose a transient enabled subscription.
      await this.reloadSubscriptionRuntimeAfterRestore()
      const sensitive = allowEncryptedContentSchema === true && document.sensitiveData !== undefined &&
        keys.includes('credentials') ? document.sensitiveData : undefined
      stage = 'restore_ai_failed'
      if (keys.includes('ai') && document.aiConfiguration !== undefined) {
        restoreAiBindings(this.context, document.aiConfiguration)
        if (sensitive?.translation === undefined) {
          await KomaTranslationSettings.restoreFromBackup(this.context, document.aiConfiguration.translation, undo, true)
        }
      }
      stage = 'restore_credentials_failed'
      if (sensitive !== undefined) await restoreBackupSensitiveData(this.context, sensitive, undo, translate, sourcePlan)
      stage = 'restore_commit_failed'
      checkpoint.commit()
      committed = true
      removeBookmarkImages(this.context.filesDir, obsoleteThumbnails)
      await undo.finish()
      const state = this.managementState()
      state.automaticPreferences = undefined
      state.contentPreferences = undefined
      DiagnosticLogger.info('backup', 'import_json', '[Backup] step=import_json')
      sessionStore.reload()
      if (sourcesChanged) SourceRuntimeStateBridge.notifyChanged()
    } catch (error) {
      if (committed) {
        refreshFailed = true
        DiagnosticLogger.exception('backup', 'restore_reload_failed', error as Error)
      } else {
        DiagnosticLogger.exception('backup', stage, error as Error)
      }
      if (!committed && checkpoint !== undefined) {
        try {
          const credentialsRestored = await undo.rollback()
          await checkpoint.rollback()
          if (document.chapterOrders !== undefined) chapterOrderLocalStore.invalidateAfterRollback()
          if (!credentialsRestored) throw new Error('backup_credential_rollback_failed')
          await ImageRuleStore.forContext(this.context).reload()
          appReaderSessionStore(this.context.filesDir).reload()
          if (!restoreInstalledSourcePackagesAfterBackup(this.context)) {
            throw new Error('backup_registry_recovery_failed')
          }
          await new ReaderPreferencesStore(this.context).load()
          await this.reloadSubscriptionRuntimeAfterRestore()
          await reloadApplicationSettingsRuntime(this.context)
          checkpoint.completeRollback()
        } catch (_recoveryError) {
          BackupRestoreActivity.blockUntilRestart()
          DiagnosticLogger.error('backup', 'rollback_failed', '[BackupRecovery] step=rollback_failed code=backup_recovery_pending')
          // Keep PREPARED and prevent this Ability from consuming mixed state.
          await this.context.terminateSelf().catch((error: Error): void => {
            DiagnosticLogger.exception('backup', 'restore_restart_failed', error)
          })
          throw new Error('backup_recovery_pending')
        }
      }
      if (!committed) throw error as Error
    } finally {
      try {
        try {
          await sourcePlan?.discard()
        } finally {
          finishAutomationRestore(this.context)
        }
      } catch (error) {
        cleanupFailed = true
        DiagnosticLogger.exception('backup', 'restore_cleanup_failed', error as Error)
      } finally {
        try {
          await signalDeviceSyncRestoreFinish(committed)
        } catch (error) {
          if (committed) refreshFailed = true
          DiagnosticLogger.exception('backup', 'restore_resume_sync_failed', error as Error)
        } finally {
          BackupRestoreActivity.finishRestore()
        }
      }
    }
    try {
      if (document.downloadQueue !== undefined && document.downloadQueue.length > 0) {
        OfflineDownloadRuntime.publish(this.context.filesDir)
      }
      await reloadApplicationSettingsRuntime(this.context)
    } catch (error) {
      refreshFailed = true
      DiagnosticLogger.exception('backup', 'restore_reload_failed', error as Error)
    }
    return { refreshFailed, cleanupFailed }
  }

  private async reloadSubscriptionRuntimeAfterRestore(): Promise<void> {
    await new SourceIndexService(this.context).reloadAfterBackupRestore()
    appSourcePackageManagerCache.invalidate()
  }

  async preview(json: BackupRestoreJson): Promise<BackupImportPreview> {
    const fields = await parseBackupDocumentJson(json, true, true)
    if (fields['kind'] === BACKUP_ENCRYPTED_KIND || fields['kind'] === BACKUP_ENCRYPTED_KIND_V1) {
      return emptyEncryptedCountsPreview(encryptedBackupPublicPreview(fields as Object as BackupEncryptedEnvelopeV1))
    }
    return this.completeBackupPreview(await analyzeBackupPreview(fields, false))
  }

  /** @throws 备份读取、格式验证或预览失败时向调用者传播。 */
  private async decodeBackupPath(path: string): Promise<BackupImportSelectionPreview> {
    const prefix = await readBackupBytes(path, 4096)
    const header = readBackupFileHeader(prefix)
    if (header !== undefined && isIndexedBackupFile(prefix)) {
      const reference = await readIndexedBackupReference(path)
      if (reference.header.encrypted) {
        return { payload: reference, preview: emptyEncryptedCountsPreview({
          kind: BACKUP_ENCRYPTED_KIND, envelopeVersion: 2, contentSchemaVersion: BACKUP_ENCRYPTED_SCHEMA_VERSION,
          exportedAt: reference.header.exportedAt, exportedAtText: formatBackupExportedAt(reference.header.exportedAt),
          algorithm: BACKUP_ENCRYPTION_ALGORITHM, kdfId: BACKUP_KDF_ID,
        }) }
      }
      const selected = await readIndexedBackupPreview(reference)
      return { payload: reference, preview: this.completeBackupPreview(selected.details) }
    }
    if (header?.encrypted === true) {
      const metadata = previewWrittenEncryptedBackupPrefix(prefix, header.exportedAt)
      if (metadata !== undefined) {
        return { payload: new SelectedBackupFile(path, '', prefix.byteLength, metadata.envelopePrefix),
          preview: emptyEncryptedCountsPreview(metadata.preview) }
      }
    }
    // Large JSON entries can block the UI watchdog even when read in chunks.
    // Only counts and identities return from TaskPool. Keep the verified
    // file reference for the later password or explicit restore action.
    const task = new taskpool.Task(analyzeBackupFilePreviewTask, path)
    const selected = await taskpool.execute(task) as BackupFilePreviewDetails
    const preview = selected.encrypted === undefined ? this.completeBackupPreview(selected.plain!) :
      emptyEncryptedCountsPreview(selected.encrypted)
    if (selected.encrypted !== undefined) preview.exportedAtText = formatBackupExportedAt(preview.exportedAt)
    return { payload: new SelectedBackupFile(path, selected.fingerprint, selected.size), preview }
  }

  /** @throws 所选备份读取、验证或解码失败时向恢复流程传播。 */
  private async resolveSelectedBackup(payload: BackupRestorePayload, attachments?: BackupRestoreAttachments): Promise<BackupRestoreJson> {
    if (payload instanceof IndexedBackupReference) return await readIndexedBackupDocument(payload, attachments)
    if (payload instanceof AuthenticatedBackupContent) {
      const next = backupTextFromBytes(payload.bytes)
      return attachments === undefined ? await collectBackupText(next) : await readBackupRestoreJson(next, attachments)
    }
    if (!(payload instanceof SelectedBackupFile)) return payload
    const selected = attachments !== undefined && payload.encryptedPrefix === undefined ?
      await readBackupFileText(payload.path, (next: () => Promise<string | undefined>): Promise<BackupJsonStringChunks> =>
        readBackupRestoreJson(next, attachments), 1024 * 1024) : await readBackupRestorePayload(payload.path)
    if (payload.encryptedPrefix !== undefined) {
      // The shown tag commits to the ciphertext. A replaced payload with the
      // same prefix still has to authenticate against that exact tag.
      if (selected.payload.slice(0, payload.encryptedPrefix.length) !== payload.encryptedPrefix) {
        throw new Error('backup_content_invalid')
      }
    } else if (payload.fingerprint !== selected.fingerprint) throw new Error('backup_content_invalid')
    return selected.payload
  }

  /** @throws 备份解码或预览失败时向调用者传播。 */
  private async decodeBackupSelection(bytes: ArrayBuffer): Promise<BackupBytesPreview> {
    const payload = await decodeBackupFile(bytes)
    const header = readBackupFileHeader(bytes)
    const preview = header?.encrypted === true
      ? emptyEncryptedCountsPreview(previewEncryptedBackupEnvelope(payload))
      : await this.preview(payload)
    return { payload, preview }
  }

  private async previewDecrypted(plaintext: ArrayBuffer): Promise<BackupImportPreview> {
    try {
      // Transfer the preview buffer. Cloning a large backup through TaskPool's serializer fails.
      // Keep the original authenticated bytes for the explicit Restore action.
      const previewBytes = plaintext.slice(0)
      const task = new taskpool.Task(analyzeDecryptedBackupPreviewTask, previewBytes)
      task.setTransferList([previewBytes])
      const details = await taskpool.execute(task) as AnalyzedBackupPreview
      return this.completeBackupPreview(details)
    } catch (error) {
      const code = (error as Error).message
      if (code === 'backup_version_unsupported' || code === 'backup_current_data_read_failed') throw error as Error
      throw new Error('backup_content_invalid')
    }
  }

  private completeBackupPreview(details: AnalyzedBackupPreview): BackupImportPreview {
    let currentComicIds: Set<string>
    let currentProgressComicIds: Set<string>
    try {
      currentComicIds = new Set<string>(liveLibraryWorkIds(this.context.filesDir))
      currentProgressComicIds = new Set<string>(liveReadingProgressIds(this.context.filesDir))
    } catch (_error) { throw new Error('backup_current_data_read_failed') }
    const backupComicIds = new Set<string>(details.comicIds)
    const backupProgressComicIds = new Set<string>(details.progressComicIds)
    const preview = details.preview
    if (preview.schemaVersion === SELECTIVE_SCHEMA) preview.parts = checkedParts(preview.parts ?? [])
    else if (preview.parts !== undefined) throw new Error('backup_content_invalid')
    if (details.personalIds !== undefined) {
      if (!Array.isArray(details.personalIds) || details.personalIds.some((id: string): boolean => typeof id !== 'string')) {
        throw new Error('backup_content_invalid')
      }
      const ids = new Set<string>(details.personalIds)
      preview.matchedPersonal = overlapCount(ids, currentComicIds)
      preview.skippedPersonal = ids.size - preview.matchedPersonal
    }
    preview.exportedAtText = formatBackupExportedAt(preview.exportedAt)
    if (details.encryptionTextKey.length > 0) preview.encryptionText = AppStrings.get(details.encryptionTextKey)
    preview.currentLibraryItemCount = currentComicIds.size
    preview.currentProgressCount = currentProgressComicIds.size
    preview.libraryAddCount = missingInRightCount(backupComicIds, currentComicIds)
    preview.libraryConflictCount = overlapCount(backupComicIds, currentComicIds)
    preview.progressAddCount = missingInRightCount(backupProgressComicIds, currentProgressComicIds)
    preview.progressConflictCount = overlapCount(backupProgressComicIds, currentProgressComicIds)
    return preview
  }

  /** @throws 备份读取、解密或预览失败时向调用方传播。 */
  async decryptPreview(json: BackupRestorePayload, passphrase: string): Promise<BackupImportSelectionPreview> {
    if (json instanceof IndexedBackupReference) {
      const selected = await readIndexedBackupPreview(json, passphrase)
      const preview = this.completeBackupPreview(selected.details)
      return this.decryptedSelection(selected.reference, preview, BACKUP_ENCRYPTION_ALGORITHM, BACKUP_KDF_ID)
    }
    const decrypted = await new BackupEncryptionService().decrypt(await this.resolveSelectedBackup(json), passphrase)
    const preview = await this.previewDecrypted(decrypted.plaintext)
    return this.decryptedSelection(new AuthenticatedBackupContent(decrypted.plaintext), preview, decrypted.algorithm, decrypted.kdfId)
  }

  private decryptedSelection(payload: BackupRestorePayload, preview: BackupImportPreview, algorithm: string,
    kdfId: string): BackupImportSelectionPreview {
    return {
      payload,
      preview: {
        hasAiConfiguration: preview.hasAiConfiguration,
        hasChapterOrders: preview.hasChapterOrders,
        hasFootprints: preview.hasFootprints,
        parts: preview.parts,
        matchedPersonal: preview.matchedPersonal,
        skippedPersonal: preview.skippedPersonal,
        schemaVersion: preview.schemaVersion,
        exportedAt: preview.exportedAt,
        exportedAtText: preview.exportedAtText,
        algorithm,
        kdfId,
        libraryItemCount: preview.libraryItemCount,
        progressCount: preview.progressCount,
        currentLibraryItemCount: preview.currentLibraryItemCount,
        currentProgressCount: preview.currentProgressCount,
        libraryAddCount: preview.libraryAddCount,
        libraryConflictCount: preview.libraryConflictCount,
        progressAddCount: preview.progressAddCount,
        progressConflictCount: preview.progressConflictCount,
        settingsCount: preview.settingsCount,
        categoryCount: preview.categoryCount,
        downloadQueueCount: preview.downloadQueueCount,
        trackerMappingCount: preview.trackerMappingCount,
        sourcePackageCount: preview.sourcePackageCount,
        sourceSettingsCount: preview.sourceSettingsCount,
        hasDownloadQueueCount: preview.hasDownloadQueueCount,
        hasTrackerMappingCount: preview.hasTrackerMappingCount,
        encrypted: true,
        decrypted: true,
        encryptionText: AppStrings.get('backup_encryption_encrypted_verified'),
      },
    }
  }

  /** @throws 备份生成或保存失败时向调用方传播；用户取消选择返回空值。 */
  async exportToPicker(content?: BackupContentPreferences, observe?: BackupExportObserver): Promise<string | undefined> {
    const backup = await this.encodePlainBackup(content)
    return this.saveBackupToPicker(backup.bytes,
      `koma-backup-${Date.now()}${BACKUP_FILE_EXTENSION}`, false, observe)
  }

  private async encodePlainBackup(content?: BackupContentPreferences): Promise<EncodedBackup> {
    return this.encodeNewBackup(content)
  }

  private async encodeNewBackup(content?: BackupContentPreferences, passphrase?: string): Promise<EncodedBackup> {
    const encrypted = passphrase !== undefined
    const snapshot = await BackupRestoreActivity.runWrite(async (): Promise<PendingBackupEncoding> => {
      const document = await this.buildBackupMetadata(encrypted ? BACKUP_ENCRYPTED_SCHEMA_VERSION : BACKUP_SCHEMA_VERSION, content)
      if (encrypted && (!document.parts || document.parts.includes('credentials'))) document.sensitiveData = await exportBackupSensitiveData(this.context)
      let captured: () => void = (): void => {}
      const snapshotReady = new Promise<void>((resolve: () => void): void => { captured = resolve })
      const encoded = this.exportFromSnapshot(document, passphrase, false, captured)
      // Also release on terminal errors before snapshot capture, or when the
      // receive callback does not arrive before the task has completed.
      void encoded.then(captured, captured)
      await snapshotReady
      return { encoded, exportedAt: document.exportedAt }
    })
    const bytes = await snapshot.encoded as ArrayBuffer
    return { bytes, preview: { exportedAt: snapshot.exportedAt,
      exportedAtText: formatBackupExportedAt(snapshot.exportedAt), encrypted } }
  }

  /** @throws 导出任务读取或编码失败时向调用者传播。 */
  private async exportFromSnapshot(document: KomaBackupDocument, passphrase?: string,
    plainJson: boolean = false, captured?: () => void): Promise<ArrayBuffer | string> {
    const candidates = needsSuwayomiIdentities(document.parts) ?
      await new RemoteServerStore(this.context).exportSuwayomiIdentities() : []
    const task = new taskpool.Task(exportBackupTask, this.context, komaContentStorageBase(this.context),
      JSON.stringify(document), passphrase ?? '', plainJson, captured !== undefined, candidates)
    if (captured !== undefined) task.onReceiveData((phase: string): void => {
      if (phase === 'snapshot_ready') captured()
    })
    return await taskpool.execute(task, taskpool.Priority.LOW) as ArrayBuffer | string
  }

  /** @throws 备份读取、加密或保存失败时向页面传播；取消选择则返回 undefined。 */
  async exportLocalCopyToPicker(fileName: string, passphrase?: string, observe?: BackupExportObserver): Promise<string | undefined> {
    await ensureLocalBackupDirectory(this.context)
    const safeName = this.requireLocalBackupFileName(fileName)
    const path = this.localBackupPath(safeName)
    const bytes = await readBackupBytes(path)
    const baseName = safeName.slice(0, -backupFileExtension(safeName).length)
    if (isIndexedBackupFile(bytes)) {
      const reference = await readIndexedBackupReference(path)
      if (passphrase === undefined) {
        return this.saveBackupToPicker(bytes, baseName + BACKUP_FILE_EXTENSION, reference.header.encrypted, observe)
      }
      if (reference.header.encrypted) throw new Error('backup_already_encrypted')
      const original = await readIndexedBackupDocument(reference)
      const document = await parseBackupDocumentJson(original)
      const encrypted = await writeIndexedBackup(document, reference.header.exportedAt, passphrase)
      return this.saveBackupToPicker(encrypted, baseName + BACKUP_FILE_EXTENSION, true, observe)
    }
    const selection = await this.decodeBackupSelection(bytes)
    if (passphrase === undefined) {
      const header = readBackupFileHeader(bytes)
      const extension = header !== undefined ? BACKUP_FILE_EXTENSION : (selection.preview.encrypted ? '.koma-backup' : '.json')
      return this.saveBackupToPicker(bytes, baseName + extension, selection.preview.encrypted, observe)
    }
    if (selection.preview.encrypted) throw new Error('backup_already_encrypted')
    // The selected snapshot supplies the data, including its original schema.
    const backup = await new BackupEncryptionService().encryptFile(selection.payload, passphrase)
    return this.saveBackupToPicker(backup.bytes, baseName + BACKUP_FILE_EXTENSION, true, observe)
  }

  /** @throws 保存位置选择或备份写入失败时向调用者传播。 */
  private async saveBackupToPicker(bytes: ArrayBuffer, fileName: string, encrypted: boolean,
    observe?: BackupExportObserver): Promise<string | undefined> {
    const options = new picker.DocumentSaveOptions()
    options.newFileNames = [fileName]
    options.fileSuffixChoices = [AppStrings.format('backup_file_choice', backupFileExtension(fileName))]
    const documentPicker = new picker.DocumentViewPicker(this.context)
    await observe?.('picker')
    const result = await documentPicker.save(options)
    const step = encrypted ? 'export_encrypted' : 'export'
    if (result.length === 0) {
      DiagnosticLogger.info('backup', step + '_cancel', '[Backup] step=' + step + '_cancel')
      return undefined
    }
    await observe?.('writing')
    await writeBackupBytes(result[0], bytes)
    DiagnosticLogger.info('backup', step + '_save', '[Backup] step=' + step + '_save')
    return result[0]
  }

  /** @throws 本地备份准备或写入失败时向调用者传播。 */
  private async writeLocalBackup(fileName: string, bytes: ArrayBuffer,
    preview: BackupLocalFilePreview): Promise<BackupLocalFileRecord> {
    ensureDir(this.localBackupsDir())
    const targetName = this.uniqueLocalBackupFileName(fileName)
    const targetPath = this.localBackupPath(targetName)
    pendingLocalBackupPaths.add(targetPath)
    try {
      await publishBackupFile(targetPath, bytes)
    } finally {
      pendingLocalBackupPaths.delete(targetPath)
    }
    return this.localBackupRecord(targetName, bytes.byteLength, preview)
  }

  /** @throws 备份读取或预览解析失败时向调用者传播。 */
  private async previewBackupFile(path: string): Promise<BackupLocalFilePreview> {
    const header = readBackupFileHeader(await readBackupBytes(path, BACKUP_FILE_HEADER_BYTES))
    if (header !== undefined) {
      return { exportedAt: header.exportedAt, exportedAtText: formatBackupExportedAt(header.exportedAt),
        encrypted: header.encrypted }
    }
    // Only the path and the bounded preview cross threads. The legacy file stays off the UI thread.
    const task = new taskpool.Task(readLegacyBackupPreviewTask, path)
    return this.localBackupFilePreview(await taskpool.execute(task, taskpool.Priority.LOW) as string)
  }

  private localBackupFilePreview(payload: string): BackupLocalFilePreview {
    const header = JSON.parse(payload) as BackupFileHeader
    if (header.kind === BACKUP_ENCRYPTED_KIND || header.kind === BACKUP_ENCRYPTED_KIND_V1) {
      const encrypted = previewEncryptedBackupEnvelope(payload)
      return { exportedAt: encrypted.exportedAt, exportedAtText: encrypted.exportedAtText, encrypted: true }
    }
    if (!isAcceptedPlaintextSchemaVersion(header.schemaVersion ?? 0) ||
      typeof header.libraryStore !== 'string' || typeof header.readingProgress !== 'string') {
      throw new Error('Invalid backup payload')
    }
    return { exportedAt: normalizeBackupExportedAt(header.exportedAt),
      exportedAtText: formatBackupExportedAt(header.exportedAt), encrypted: false }
  }

  private localBackupRecord(fileName: string, sizeBytes: number, preview: BackupLocalFilePreview): BackupLocalFileRecord {
    return {
      fileName,
      displayName: fileName.slice(0, fileName.length - backupFileExtension(fileName).length),
      sizeBytes,
      preview,
    }
  }

  /** @throws 路径检查失败或严格读取模式下的预览失败时向调用者传播。 */
  private async readLocalBackupRecordAsync(fileName: string,
    strictRead: boolean = false): Promise<BackupLocalFileRecord | undefined> {
    const safeName = this.requireLocalBackupFileName(fileName)
    const path = this.localBackupPath(safeName)
    if (!(await fs.access(path))) {
      return undefined
    }
    try {
      const stat = await fs.stat(path)
      return this.localBackupRecord(safeName, stat.size, await this.previewBackupFile(path))
    } catch (_error) {
      if (strictRead) {
        throw new Error('backup_local_read_failed')
      }
      return undefined
    }
  }

  private requireLocalBackupFileName(fileName: string): string {
    const normalized = fileName.replace(/\\/g, '/').replace(/^\/+/, '').replace(/\/+$/, '')
    if (!isLocalBackupFileName(normalized)) {
      throw new Error('backup_local_file_invalid')
    }
    return normalized
  }

  /** @throws 名称无效或路径检查失败时向调用者传播。 */
  private uniqueLocalBackupFileName(fileName: string, existingName?: string): string {
    const safeName = this.requireLocalBackupFileName(fileName)
    const extension = backupFileExtension(safeName)
    const baseName = safeName.substring(0, safeName.length - extension.length)
    let candidate = safeName
    let index = 2
    while (candidate !== existingName &&
      (pendingLocalBackupPaths.has(this.localBackupPath(candidate)) || fs.accessSync(this.localBackupPath(candidate)))) {
      candidate = `${baseName}-${index}${extension}`
      index += 1
    }
    return candidate
  }

  /** @throws 备份加密或保存失败时向调用方传播；用户取消选择返回空值。 */
  async exportEncryptedToPicker(passphrase: string, content?: BackupContentPreferences,
    observe?: BackupExportObserver): Promise<string | undefined> {
    const backup = await this.encodeEncryptedBackup(passphrase, content)
    return this.saveBackupToPicker(backup.bytes,
      `koma-backup-${Date.now()}${BACKUP_FILE_EXTENSION}`, true, observe)
  }

  /** @throws 备份选择、预览或恢复失败时向调用方传播。 */
  async importFromPicker(): Promise<boolean> {
    const selection = await this.selectImportPreviewFromPicker()
    if (selection?.koma === undefined) return false
    await this.import(selection.koma.payload)
    DiagnosticLogger.info('backup', 'import_select', '[Backup] step=import_select')
    return true
  }

  /** @throws 文件选择、读取或预览失败时向调用者传播。 */
  async selectImportPreviewFromPicker(beforeRead?: () => Promise<void>): Promise<BackupFileSelection | undefined> {
    const options = new picker.DocumentSelectOptions()
    options.maxSelectNumber = 1
    const documentPicker = new picker.DocumentViewPicker(this.context)
    const result = await documentPicker.select(options)
    if (result.length === 0) {
      DiagnosticLogger.info('backup', 'preview_cancel', '[Backup] step=preview_cancel')
      return undefined
    }
    await beforeRead?.()
    const prefix = new Uint8Array(await readBackupBytes(result[0], BACKUP_FILE_HEADER_BYTES))
    if (prefix[0] === 0x1f && prefix[1] === 0x8b) {
      return { mihon: await MihonImportService.preview(await readBackupBytes(result[0])) }
    }
    const selection = await this.decodeBackupPath(result[0])
    DiagnosticLogger.info('backup', 'preview_select', '[Backup] step=preview_select')
    return { koma: selection }
  }

  private localBackupsDir(): string {
    return resolvedLocalBackupDirectory(this.context)
  }

  private localBackupPath(fileName: string): string {
    return joinBackupPath(this.localBackupsDir(), this.requireLocalBackupFileName(fileName))
  }

  private async exportRemoteServers(): Promise<RemoteServerBackupDocument> {
    const snapshot = await new RemoteServerStore(this.context).exportConfiguration()
    return {
      endpointIdentities: snapshot.endpointIdentities,
      komgaServer: snapshot.komgaServer,
      komgaCredential: '',
      suwayomiServer: snapshot.suwayomiServer,
      kavitaServer: snapshot.kavitaServer,
      kavitaCredential: '',
      webDavServer: snapshot.webDavServer,
      webDavCredential: '',
      opdsServer: snapshot.opdsServer,
      opdsCredential: '',
    }
  }

  /** @throws 本地身份读取失败或两份文件将同一编号用于不同账号时中止恢复。 */
  private async serverIdentitiesForRestore(backup: RemoteServerBackupDocument | undefined,
    importingServers: boolean, portable?: RemoteServerEndpointIdentity[]): Promise<RestoredSuwayomiIdentities> {
    const store = await preferences.getPreferences(this.context, REMOTE_SERVER_STORE_NAME)
    return restoredSuwayomiIdentities(await store.get(REMOTE_SERVER_ENDPOINT_IDENTITIES_KEY, '') as string,
      await store.get(SUWAYOMI_SERVER_KEY, '') as string, backup?.endpointIdentities ?? (portable ? JSON.stringify(portable) : ''),
      backup?.suwayomiServer ?? '', importingServers)
  }

  /** @throws 远程服务配置写入或持久化失败时向备份恢复流程传播。 */
  private async importRemoteServers(remoteServers: RemoteServerBackupDocument, ownership?: RestoredSuwayomiIdentities): Promise<void> {
    const store = await preferences.getPreferences(this.context, REMOTE_SERVER_STORE_NAME)
    const backup = remoteServers ?? {
      komgaServer: '',
      komgaCredential: '',
      kavitaServer: '',
      kavitaCredential: '',
      webDavServer: '',
      webDavCredential: '',
      opdsServer: '',
      opdsCredential: '',
    }
    // Keep legacy credential preferences private. New logins live in AssetStore
    // and the login scope prevents reusing a legacy key on another endpoint.
    const resolved = ownership ?? await this.serverIdentitiesForRestore(backup, true)
    await this.putOrDelete(store, REMOTE_SERVER_ENDPOINT_IDENTITIES_KEY, resolved.endpointIdentities)
    await this.putOrDelete(store, KOMGA_SERVER_KEY, backup.komgaServer)
    await this.putOrDelete(store, SUWAYOMI_SERVER_KEY, resolved.suwayomiServer)
    await this.putOrDelete(store, KAVITA_SERVER_KEY, backup.kavitaServer)
    await this.putOrDelete(store, WEBDAV_SERVER_KEY, backup.webDavServer)
    await this.putOrDelete(store, OPDS_SERVER_KEY, backup.opdsServer)
    await store.flush()
    RemoteServerStore.closeSuwayomiSession()
  }


  private async importSettings(settings: ReaderPreferences | undefined): Promise<void> {
    if (settings === undefined) {
      return
    }
    const nextSettings: ReaderPreferences = {
      readerImplementation: settings.readerImplementation ?? DEFAULT_READER_PREFERENCES.readerImplementation,
      pageMode: settings.pageMode ?? DEFAULT_READER_PREFERENCES.pageMode,
      readingDirection: settings.readingDirection ?? DEFAULT_READER_PREFERENCES.readingDirection,
      themeMode: settings.themeMode ?? DEFAULT_READER_PREFERENCES.themeMode,
      backgroundMode: settings.backgroundMode ?? DEFAULT_READER_PREFERENCES.backgroundMode,
      showProgressControls: settings.showProgressControls ?? DEFAULT_READER_PREFERENCES.showProgressControls,
      keepScreenAwake: settings.keepScreenAwake ?? DEFAULT_READER_PREFERENCES.keepScreenAwake,
      fullscreen: settings.fullscreen ?? DEFAULT_READER_PREFERENCES.fullscreen,
      screenOrientation: settings.screenOrientation ?? DEFAULT_READER_PREFERENCES.screenOrientation,
      imageFitMode: settings.imageFitMode ?? DEFAULT_READER_PREFERENCES.imageFitMode,
      imageScalingQuality: settings.imageScalingQuality ?? DEFAULT_READER_PREFERENCES.imageScalingQuality,
      showPageNumber: settings.showPageNumber ?? DEFAULT_READER_PREFERENCES.showPageNumber,
      showEnhancementIndicator: settings.showEnhancementIndicator ?? DEFAULT_READER_PREFERENCES.showEnhancementIndicator,
      showReaderClock: settings.showReaderClock ?? DEFAULT_READER_PREFERENCES.showReaderClock,
      showReaderBattery: settings.showReaderBattery ?? DEFAULT_READER_PREFERENCES.showReaderBattery,
      pageTurnAnimation: settings.pageTurnAnimation ?? DEFAULT_READER_PREFERENCES.pageTurnAnimation,
      doubleTapZoomEnabled: settings.doubleTapZoomEnabled ?? DEFAULT_READER_PREFERENCES.doubleTapZoomEnabled,
      imageLongPressMenuEnabled: settings.imageLongPressMenuEnabled ?? DEFAULT_READER_PREFERENCES.imageLongPressMenuEnabled,
      doubleTapIntervalMs: settings.doubleTapIntervalMs ?? DEFAULT_READER_PREFERENCES.doubleTapIntervalMs,
      autoPageSeconds: settings.autoPageSeconds ?? DEFAULT_READER_PREFERENCES.autoPageSeconds,
      preloadPages: settings.preloadPages ?? DEFAULT_READER_PREFERENCES.preloadPages,
      preloadWifiOnly: settings.preloadWifiOnly ?? DEFAULT_READER_PREFERENCES.preloadWifiOnly,
      displaySettings: settings.displaySettings ?? DEFAULT_READER_PREFERENCES.displaySettings,
      spreadLayoutMode: settings.spreadLayoutMode ?? DEFAULT_READER_PREFERENCES.spreadLayoutMode,
      columnMode: settings.columnMode ?? DEFAULT_READER_PREFERENCES.columnMode,
      tapZonePreset: settings.tapZonePreset ?? DEFAULT_READER_PREFERENCES.tapZonePreset,
      tapZoneInvert: settings.tapZoneInvert ?? DEFAULT_READER_PREFERENCES.tapZoneInvert,
      pageGapMode: settings.pageGapMode ?? DEFAULT_READER_PREFERENCES.pageGapMode,
      continuousPageGapMode: settings.continuousPageGapMode ?? DEFAULT_READER_PREFERENCES.continuousPageGapMode,
      webtoonWidth: settings.webtoonWidth ?? DEFAULT_READER_PREFERENCES.webtoonWidth,
      imageScaleType: settings.imageScaleType ?? DEFAULT_READER_PREFERENCES.imageScaleType,
      zoomStart: settings.zoomStart ?? DEFAULT_READER_PREFERENCES.zoomStart,
      webtoonTurnDistance: settings.webtoonTurnDistance ?? DEFAULT_READER_PREFERENCES.webtoonTurnDistance,
      bannerFilter: settings.bannerFilter,
      trimPageMarginsEnabled: settings.trimPageMarginsEnabled ?? DEFAULT_READER_PREFERENCES.trimPageMarginsEnabled,
      cropStrength: settings.cropStrength ?? DEFAULT_READER_PREFERENCES.cropStrength,
      superResolutionEnabled: settings.superResolutionEnabled ?? DEFAULT_READER_PREFERENCES.superResolutionEnabled,
      superResolutionModel: settings.superResolutionModel ?? DEFAULT_READER_PREFERENCES.superResolutionModel,
      superResolutionBackend: settings.superResolutionBackend ?? DEFAULT_READER_PREFERENCES.superResolutionBackend,
      superResolutionMaxHeight: settings.superResolutionMaxHeight ?? DEFAULT_READER_PREFERENCES.superResolutionMaxHeight,
      superResolutionInputPercent: settings.superResolutionInputPercent ?? DEFAULT_READER_PREFERENCES.superResolutionInputPercent,
      wideImageMode: settings.wideImageMode ?? DEFAULT_READER_PREFERENCES.wideImageMode,
      volumeKeyNavigationEnabled: settings.volumeKeyNavigationEnabled ?? DEFAULT_READER_PREFERENCES.volumeKeyNavigationEnabled,
      eyeGazePageTurnEnabled: settings.eyeGazePageTurnEnabled ?? DEFAULT_READER_PREFERENCES.eyeGazePageTurnEnabled,
      smartKeyPageTurnEnabled: settings.smartKeyPageTurnEnabled ?? DEFAULT_READER_PREFERENCES.smartKeyPageTurnEnabled,
      volumeKeyBehavior: settings.volumeKeyBehavior ?? DEFAULT_READER_PREFERENCES.volumeKeyBehavior,
    }
    await new ReaderPreferencesStore(this.context).saveForBackupRestore(nextSettings)
  }

  private importSourceSettings(sourceSettings: Record<string, SourceSettingsRecord> | undefined): void {
    if (sourceSettings === undefined) {
      return
    }
    if (sourceSettings === null || Array.isArray(sourceSettings) || typeof sourceSettings !== 'object') {
      throw new Error('Invalid backup source settings')
    }
    appSourceSettingsStore.importAll(sourceSettings)
  }

  private importSourceFilterPreferences(sourceFilterPreferences: Record<string, SourceFilterPreferenceSourceRecord> | undefined): void {
    if (sourceFilterPreferences === undefined) {
      return
    }
    if (sourceFilterPreferences === null || Array.isArray(sourceFilterPreferences) || typeof sourceFilterPreferences !== 'object') {
      throw new Error('Invalid backup source filter preferences')
    }
    appSourceFilterPreferencesStore.importAll(sourceFilterPreferences)
  }

  /** @throws 偏好写入或删除失败时向调用者传播。 */
  private async putOrDelete(store: preferences.Preferences, key: string, value: string | undefined): Promise<void> {
    if (value === undefined || value.length === 0) {
      await store.delete(key)
      return
    }
    await store.put(key, value)
  }

  /** @throws 打开自动备份偏好失败时向调用者传播。 */
  private async automaticPreferences(): Promise<preferences.Preferences> {
    return preferences.getPreferences(this.context, BACKUP_AUTOMATIC_PREFS_STORE_NAME)
  }

  /** @throws 打开备份内容偏好失败时向调用者传播。 */
  private async contentPreferences(): Promise<preferences.Preferences> {
    return preferences.getPreferences(this.context, BACKUP_CONTENT_PREFS_STORE_NAME)
  }

  private async runAutomaticLocalBackupWithPreferences(
    now: number,
  ): Promise<BackupAutomaticRunResult> {
    let created: BackupLocalFileRecord | undefined = undefined
    let deletedCount = 0
    try {
      const passphrase = await readAutomaticBackupPassphrase()
      await checkLocalBackupDirectoryWritable(await ensureLocalBackupDirectory(this.context))
      const backup = passphrase === undefined ? await this.encodePlainBackup() : await this.encodeEncryptedBackup(passphrase)
      // A settings edit during export must survive. Only the completion fields belong to this job.
      let warningCode: string | undefined = undefined
      const nextPreferences = await queueBackupPreferences(async (): Promise<BackupAutomaticPreferences> => {
        const current = await this.readAutomaticPreferences()
        if (await readAutomaticBackupPassphrase() !== passphrase) throw new Error('backup_auto_passphrase_changed')
        const name = automaticLocalBackupFileName(backup.preview.encrypted, now)
        created = await this.writeLocalBackup(name, backup.bytes, backup.preview)
        if (current.directoryUri) {
          try {
            await writeAutomaticBackupToDirectory(current.directoryUri,
              backup.bytes, current.retentionCount, now)
          } catch (error) {
            // The local backup is already durable. An unavailable external copy is a warning,
            // not a failed export of the backup the user can see.
            warningCode = 'backup_auto_external_copy_failed'
            DiagnosticLogger.exception('backup', 'automatic_external_copy_failed', error as Error)
          }
        }
        if (current.cloudEnabled === true && appMembership.hasProAccess()) {
          try {
            await publishCloudBackup(this.context, this.localBackupPath(created.fileName), backup.preview.exportedAt,
              backup.preview.encrypted, current.retentionCount, (): boolean => appMembership.hasProAccess())
          } catch (error) {
            warningCode = warningCode === undefined ? 'backup_auto_cloud_copy_failed' : 'backup_auto_cloud_and_external_copy_failed'
            DiagnosticLogger.exception('backup', 'automatic_cloud_copy_failed', error as Error)
          }
        }
        try {
          deletedCount = await this.pruneLocalBackups(current.retentionCount)
        } catch (error) {
          // The public backup has already been written. Retaining extra local files is better than a false failure.
          DiagnosticLogger.exception('backup', 'local_retention_failed', error as Error)
        }
        current.lastRunAt = normalizeBackupAutomaticLastRunAt(now)
        current.lastFailureCode = warningCode ?? ''
        await this.persistAutomaticPreferences(current)
        return current
      })
      DiagnosticLogger.info('backup', 'auto_export', `[Backup] step=auto_export deleted=${deletedCount}`)
      return {
        ran: true,
        created,
        deletedCount,
        preferences: nextPreferences,
        warningCode,
      }
    } catch (error) {
      if (created !== undefined) {
        let preferencesValue = DEFAULT_BACKUP_AUTOMATIC_PREFERENCES
        try {
          preferencesValue = await queueBackupPreferences(async (): Promise<BackupAutomaticPreferences> => {
            const current = await this.readAutomaticPreferences()
            current.lastRunAt = normalizeBackupAutomaticLastRunAt(now)
            current.lastFailureCode = 'backup_auto_followup_failed'
            await this.persistAutomaticPreferences(current)
            return current
          })
        } catch (_preferenceError) {}
        DiagnosticLogger.exception('backup', 'automatic_followup_failed', error as Error)
        return {
          ran: true,
          created,
          deletedCount,
          preferences: preferencesValue,
          warningCode: 'backup_auto_followup_failed',
        }
      }
      const failureCode = automaticBackupFailureCode((error as Error).message)
      const nextPreferences = await queueBackupPreferences(async (): Promise<BackupAutomaticPreferences> => {
        const current = await this.readAutomaticPreferences()
        current.lastFailureCode = failureCode
        await this.persistAutomaticPreferences(current)
        return current
      })
      DiagnosticLogger.exception('backup', 'auto_export_failed', error as Error)
      return {
        ran: false,
        deletedCount: 0,
        preferences: nextPreferences,
        skippedReason: 'failed',
        failureCode,
      }
    }
  }

  private async exportSourceIndexUrl(): Promise<string | undefined> {
    const url = await new SourceIndexService(this.context).loadSavedUrl()
    return url.length > 0 ? url : undefined
  }

  /** @throws 书源订阅地址保存失败时向备份恢复流程传播。 */
  private async importSourceIndexUrl(url: string | undefined): Promise<void> {
    if (url === undefined || url.trim().length === 0) {
      return
    }
    await saveSourceSubscriptionPreferences(this.context, { url: url.trim() }, true, false)
  }

  private async exportTrackerMappings(): Promise<ComicTrackerMapping[]> {
    return (await new TrackerPreferencesStore(this.context).load()).comicMappings
  }

  private async importTrackerMappings(mappings: ComicTrackerMapping[] | undefined): Promise<void> {
    if (mappings === undefined) {
      return
    }
    if (!Array.isArray(mappings)) {
      throw new Error('Invalid backup tracker mappings')
    }
    await new TrackerPreferencesStore(this.context).saveComicMappingsForBackupRestore(mappings)
  }

  private async exportTrackerSyncPreferences(): Promise<BackupTrackerSyncPreferences> {
    const current = await new TrackerPreferencesStore(this.context).load()
    return { autoSyncEnabled: current.autoSyncEnabled, updateStrategy: current.updateStrategy }
  }

  /** @throws 跟踪同步偏好写入或持久化失败时向恢复流程传播。 */
  private async importTrackerSyncPreferences(preferencesValue: BackupTrackerSyncPreferences | undefined): Promise<void> {
    const normalized = normalizeBackupTrackerSyncPreferences(preferencesValue)
    if (normalized === undefined) {
      return
    }
    const store = await preferences.getPreferences(this.context, TRACKER_PREFERENCES_STORE_NAME)
    await store.put(TRACKER_AUTO_SYNC_ENABLED_KEY, normalized.autoSyncEnabled)
    await store.put(TRACKER_UPDATE_STRATEGY_KEY, normalized.updateStrategy)
    await store.flush()
  }

  /** @throws 下载队列恢复或校对失败时向恢复流程传播。 */
  private async importDownloadQueue(downloadQueue: string | undefined): Promise<void> {
    if (downloadQueue === undefined || downloadQueue.length === 0) {
      return
    }
    const filesDir = komaContentStorageBase(this.context)
    const runtimeKey = this.context.filesDir
    const task = new taskpool.Task(reconcileRestoredDownloadQueue, filesDir, runtimeKey, downloadQueue)
    const checked = await taskpool.execute(task) as string | undefined
    new OfflineDownloadQueueStore(filesDir, runtimeKey).restoreSnapshotText(checked ?? downloadQueue)
  }
}
