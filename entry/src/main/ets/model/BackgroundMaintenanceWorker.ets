import { needsReadingSnapshot, needsShelfSnapshot, needsSuwayomiIdentities, projectBackup } from './BackupSelection'
import type { PersistedLibraryStoreDocument } from './LibraryPersistence'
import { exportLibraryBackup, exportReaderBackup } from './BusinessBackupExport'
import { common, appManager } from '@kit.AbilityKit'
import { exportComicCovers } from './ComicCoverBackupExport'
import { fileIo as fs } from '@kit.CoreFileKit'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { Comic } from './ComicModels'
import { InMemoryLibraryStore } from './LibraryStore'
import { AppFilesLibraryStorePersistenceAdapter, LibraryStorePersistenceService, prepareLiveLibraryStorage } from './LibraryPersistence'
import { appReaderSessionStore, prepareLiveReaderStorage } from './ReaderSessionStore'
import { PUBLIC_CONTENT_QUEUE_PRIVATE_PATH, prepareOfflineQueueDatabase, readOfflineQueueDatabaseSnapshot, readableOfflineDownloadQueuePath,
  usesOfflineQueueDatabase } from './OfflineDownloadQueueStore'
import { KOMA_BUNDLE_NAME } from '../common/Constants'
import { automationEpoch, currentAutomationEpoch } from './AutomationStateEpoch'
import { protectedSourceChapterIds } from './SourceChapterIdentityGuard'
import { libraryUpdateSkipReason, resolveLibraryUpdateSourceConcurrency } from './LibraryAutomationPolicy'
import { automaticUpdateConditionsSatisfied } from './AutomaticUpdateConditions'
import { MembershipService } from '../membership/MembershipService'
import { isActivePro } from '../membership/MembershipAccess'
import { LibraryUpdateService, summarizeResults } from './LibraryUpdateService'
import { publishLibraryUpdateNotification } from './LibraryUpdateResultStore'
import { writeAutomaticBackupToDirectory } from './BackupAutomaticDirectory'
import { publishBackupFile } from './BackupFileFormat'
import { readAutomaticBackupPassphrase } from './BackupAutomaticEncryption'
import { BACKUP_ENCRYPTED_CONTENT_SCHEMA_VERSION } from './BackupEncryptionService'
import { exportBackupSensitiveData } from './BackupSensitiveData'
import { writeIndexedBackup } from './BackupIndexedFile'
import { writeAppTextFile } from './AppFileTextPersistence'
import { komaContentStorageBase } from './KomaContentStorage'
import { automaticBackupFailureCode, automaticLocalBackupFileName, checkLocalBackupDirectoryWritable, migrateLocalBackups,
  pruneLocalBackupHistory } from './BackupLocalStorage'
import { LEGACY_BACKUP_CLOUD_DIRECTORY, publishCloudBackup } from './BackupCloudStorage'
import { RemoteServerStore, KomgaServerRecord, KavitaServerRecord, WebDavServerRecord, OpdsServerRecord } from './RemoteServerStore'
import { SourceRuntimeRegistry } from '../sourceRuntime/SourceRuntimeRegistry'
import { exportInstalledSourcePackages } from '../sourceRuntime/SourceRuntimeAppRegistry'
import { exportLocalLibraryMetadataBackupEntries } from './LocalLibraryMetadataService'
import { normalizeBackupDownloadQueuePayload } from './BackupPreviewAnalysis'
import type { KomaBackupDocument } from './BackupService'
import { LIBRARY_BACKGROUND_WORK_ID, BACKUP_BACKGROUND_WORK_ID, MAINTENANCE_CONFIG_FILE,
  BACKUP_SNAPSHOT, JOURNAL_DIR, UPDATE_CURSOR, BackgroundServerSnapshot, BackgroundMaintenanceConfiguration,
  BackgroundLibraryChange, BackgroundLibraryJournal, BackgroundUpdateCursor,
  BACKUP_BACKGROUND_RESULT, BackgroundBackupResult } from './BackgroundMaintenanceContract'

/** @throws 配置读取或解析失败时向后台任务传播。 */
function readConfiguration(context: common.Context): BackgroundMaintenanceConfiguration | undefined {
  const path = `${context.filesDir}/${MAINTENANCE_CONFIG_FILE}`
  return fs.accessSync(path) ? JSON.parse(fs.readTextSync(path)) as BackgroundMaintenanceConfiguration : undefined
}

/** @throws 进程状态读取失败时向后台任务传播，不将失败视为应用不在前台。 */
export async function foregroundKomaIsRunning(): Promise<boolean> {
  const processes = await appManager.getRunningProcessInformation()
  return processes.some((process: appManager.ProcessInformation): boolean => process.processName === KOMA_BUNDLE_NAME &&
    (process.state === appManager.ProcessState.STATE_FOREGROUND || process.state === appManager.ProcessState.STATE_ACTIVE))
}

class SnapshotRemoteServerStore extends RemoteServerStore {
  private snapshot: BackgroundServerSnapshot
  constructor(context: common.Context, snapshot: BackgroundServerSnapshot) { super(context); this.snapshot = snapshot }
  async loadKomga(): Promise<KomgaServerRecord | undefined> { return this.snapshot.komga }
  async loadKavita(): Promise<KavitaServerRecord | undefined> { return this.snapshot.kavita }
  async loadWebDav(): Promise<WebDavServerRecord | undefined> { return this.snapshot.webdav }
  async loadOpds(): Promise<OpdsServerRecord | undefined> { return this.snapshot.opds }
}

/** @throws 后台检查、数据读取或维护操作失败时由维护 Ability 的失败路径记录。 */
export async function executeBackgroundMaintenance(context: common.Context, workId: number,
  registry: SourceRuntimeRegistry, cancelled: () => boolean): Promise<void> {
  const epoch = automationEpoch(context)
  if (epoch.restoring) return
  const stopped = (): boolean => cancelled() || !currentAutomationEpoch(context, epoch.generation)
  const config = readConfiguration(context)
  if (config === undefined) {
    DiagnosticLogger.warn('maintenance', 'configuration_missing', 'files_dir=' + context.filesDir)
    return
  }
  if (await foregroundKomaIsRunning()) {
    DiagnosticLogger.info('maintenance', 'foreground_skip', '')
    return
  }
  const contentBase = komaContentStorageBase(context)
  // A maintenance launch only reads the selected storage. The UI owns migration and recovery.
  await prepareLiveLibraryStorage(context, false)
  await prepareLiveReaderStorage(context, false)
  await prepareOfflineQueueDatabase(context)
  if (workId === BACKUP_BACKGROUND_WORK_ID) {
    if (!config.backup.enabled || !config.backup.backgroundEnabled || stopped()) return
    const resultPath = `${context.filesDir}/${BACKUP_BACKGROUND_RESULT}`
    const previous: BackgroundBackupResult = await fs.access(resultPath)
      ? JSON.parse(await fs.readText(resultPath)) as BackgroundBackupResult : { at: 0, lastRunAt: 0, failureCode: '' }
    if (Date.now() - Math.max(config.backup.lastRunAt, previous.lastRunAt) < config.backup.intervalHours * 3600000) return
    const snapshot = `${context.filesDir}/${BACKUP_SNAPSHOT}`
    if (!await fs.access(snapshot)) return
    // Snapshot refresh failures must be reported without advancing the last successful backup.
    try {
      const document = JSON.parse(await fs.readText(snapshot)) as KomaBackupDocument
      // Settings/credentials are captured by their UI owner. Refresh domains that may keep changing
      // after background entry (in-flight updates/downloads) from their atomic persisted documents.
      const librarySnapshot = needsShelfSnapshot(document.parts) ? exportLibraryBackup(context.filesDir) : undefined
      if (librarySnapshot !== undefined) document.libraryStore = librarySnapshot
      const readingSnapshot = needsReadingSnapshot(document.parts) ? exportReaderBackup(context.filesDir) : undefined
      if (readingSnapshot !== undefined) document.readingProgress = readingSnapshot
      if (document.downloadQueue !== undefined) {
        const relativeQueue = PUBLIC_CONTENT_QUEUE_PRIVATE_PATH
        if (usesOfflineQueueDatabase(context.filesDir, relativeQueue)) {
          const queue = readOfflineQueueDatabaseSnapshot(context.filesDir, relativeQueue)
          if (queue !== undefined) document.downloadQueue = normalizeBackupDownloadQueuePayload(queue)
        } else {
          const queuePath = readableOfflineDownloadQueuePath(contentBase, context.filesDir)
          if (await fs.access(queuePath)) document.downloadQueue = normalizeBackupDownloadQueuePayload(await fs.readText(queuePath))
        }
        if (document.downloadQueue === '') document.downloadQueue = undefined
      }
      if (!document.parts || document.parts.includes('packages')) document.sourcePackages = exportInstalledSourcePackages()
      if (!document.parts || document.parts.includes('covers')) document.customCovers = await exportComicCovers(context, document.libraryStore as string)
      if (!document.parts || document.parts.includes('enhanced')) document.enhancedCovers = await exportComicCovers(context, document.libraryStore as string, true)
      if (!document.parts || document.parts.includes('shelf')) {
        document.localLibraryMetadata = exportLocalLibraryMetadataBackupEntries(document.libraryStore as string)
      }
      if (document.parts) {
        const candidates = needsSuwayomiIdentities(document.parts) ?
          await new RemoteServerStore(context).exportSuwayomiIdentities() : []
        projectBackup(document, JSON.parse(document.libraryStore) as PersistedLibraryStoreDocument, candidates)
      }
      const exportedAt = Date.now()
      document.exportedAt = exportedAt
      if (stopped()) return
      // This snapshot is refreshed at background entry after progress commits. It is not an invented fresh export.
      const legacyCloud = config.backup.directoryUri === LEGACY_BACKUP_CLOUD_DIRECTORY
      const externalDirectory = legacyCloud ? '' : config.backup.directoryUri
      if (!externalDirectory) {
        if (contentBase === context.filesDir) {
          throw new Error('backup_public_storage_unavailable')
        }
        await checkLocalBackupDirectoryWritable(`${contentBase}/backups`)
      }
      const passphrase = await readAutomaticBackupPassphrase()
      if (passphrase !== undefined) {
        if (!document.parts) document.schemaVersion = BACKUP_ENCRYPTED_CONTENT_SCHEMA_VERSION
        if (!document.parts || document.parts.includes('credentials')) document.sensitiveData = await exportBackupSensitiveData(context)
      }
      const payload = await writeIndexedBackup(document as Object as Record<string, Object>, exportedAt, passphrase)
      if (stopped() || await foregroundKomaIsRunning()) return
      if (await readAutomaticBackupPassphrase() !== passphrase) throw new Error('backup_auto_passphrase_changed')
      let warningCode = ''
      let localPath: string
      if (externalDirectory) {
        localPath = await writeAutomaticBackupToDirectory(externalDirectory, payload, config.backup.retentionCount, exportedAt)
      } else {
        const directory = await migrateLocalBackups(context.filesDir, contentBase)
        if (!await fs.access(directory)) await fs.mkdir(directory)
        localPath = `${directory}/${automaticLocalBackupFileName(passphrase !== undefined, exportedAt)}`
        await publishBackupFile(localPath, payload)
        try {
          await pruneLocalBackupHistory(directory, config.backup.retentionCount)
        } catch (error) {
          DiagnosticLogger.exception('maintenance', 'background_backup_retention_failed', error as Error)
        }
      }
      if ((config.backup.cloudEnabled ?? legacyCloud) && !stopped()) {
        try {
          const expiresAt = await MembershipService.backgroundProExpiry()
          const canPublish = (): boolean => {
            if (stopped() || !isActivePro(true, expiresAt)) return false
            const current = readConfiguration(context)?.backup
            return current?.enabled === true && current.backgroundEnabled === true &&
              (current.cloudEnabled ?? current.directoryUri === LEGACY_BACKUP_CLOUD_DIRECTORY)
          }
          if (canPublish()) {
            await publishCloudBackup(context, localPath, exportedAt, passphrase !== undefined,
              config.backup.retentionCount, canPublish)
          }
        } catch (error) {
          warningCode = 'backup_auto_cloud_copy_failed'
          DiagnosticLogger.exception('maintenance', 'background_backup_cloud_copy_failed', error as Error)
        }
      }
      const result: BackgroundBackupResult = { at: Date.now(), lastRunAt: Date.now(), failureCode: warningCode }
      writeAppTextFile(resultPath, JSON.stringify(result))
    } catch (error) {
      const failureCode = automaticBackupFailureCode((error as Error).message)
      const failed: BackgroundBackupResult = { at: Date.now(), lastRunAt: previous.lastRunAt, failureCode }
      writeAppTextFile(resultPath, JSON.stringify(failed))
      throw error as Error
    }
    DiagnosticLogger.info('maintenance', 'background_backup_saved', '[Maintenance] background_backup_saved')
    return
  }
  if (workId !== LIBRARY_BACKGROUND_WORK_ID || !config.updates.autoCheckEnabled || config.updates.foregroundOnly ||
    !automaticUpdateConditionsSatisfied(config.policy) || stopped()) return
  const proExpiresAt = await MembershipService.backgroundProExpiry()
  const mayContinue = (): boolean => !stopped() && isActivePro(true, proExpiresAt)
  if (!mayContinue()) return
  const library = new InMemoryLibraryStore()
  new LibraryStorePersistenceService(library, new AppFilesLibraryStorePersistenceAdapter(context.filesDir)).restoreForLaunch('all')
  const reader = appReaderSessionStore(context.filesDir)
  const service = new LibraryUpdateService(library, registry, undefined, new SnapshotRemoteServerStore(context, config.servers),
    (comic: Comic): Set<string> | undefined => protectedSourceChapterIds(comic, contentBase, reader,
      registry.lookup(comic.sourceRuntimeId ?? '').entry?.websitePolicy?.chapterIdentity, context.filesDir),
    (comic: Comic): string | undefined => libraryUpdateSkipReason(comic, reader, config.policy),
    config.policy.refreshWorkInfo === true,
    (sourceId: string): number => resolveLibraryUpdateSourceConcurrency(config.policy, sourceId),
    context.filesDir)
  const cursorPath = `${context.filesDir}/${UPDATE_CURSOR}`
  const savedCursor: BackgroundUpdateCursor | undefined = await fs.access(cursorPath)
    ? JSON.parse(await fs.readText(cursorPath)) as BackgroundUpdateCursor : undefined
  const cursor: BackgroundUpdateCursor = savedCursor?.generation === epoch.generation ? savedCursor :
    { generation: epoch.generation, remaining: library.listComicSummaries().map((comic: Comic): string => comic.id), results: [], startedAt: Date.now() }
  const directory = `${context.filesDir}/${JOURNAL_DIR}`
  if (!await fs.access(directory)) await fs.mkdir(directory)
  const deadline = Date.now() + 105000
  try {
    while (cursor.remaining.length > 0 && mayContinue() && Date.now() < deadline) {
      const id = cursor.remaining[0]
      const summary = library.getComicSummary(id)
      const comic = summary !== undefined && libraryUpdateSkipReason(summary, reader, config.policy) === undefined ?
        library.getComic(id) : summary
      if (comic !== undefined) {
        const before = JSON.parse(JSON.stringify(comic)) as Comic
        const result = await service.checkComic(comic)
        if (!mayContinue()) return
        const summary = summarizeResults(Date.now(), [result])
        const after = library.getComic(id)
        const changes: BackgroundLibraryChange[] = after !== undefined && (result.status === 'updated' || result.metadataChanged)
          ? [{ before, after }] : []
        const journal: BackgroundLibraryJournal = { generation: epoch.generation, summary, changes }
        writeAppTextFile(`${directory}/${cursor.startedAt}-${cursor.results.length}.json`, JSON.stringify(journal))
        cursor.results.push(result)
      }
      cursor.remaining.shift()
      writeAppTextFile(cursorPath, JSON.stringify(cursor))
    }
  } finally {
    service.flushPublicationStatusCache()
  }
  if (cursor.remaining.length === 0) {
    await publishLibraryUpdateNotification(summarizeResults(Date.now(), cursor.results))
    await fs.unlink(cursorPath)
  }
}
