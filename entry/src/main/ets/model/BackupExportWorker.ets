import { common } from '@kit.AbilityKit'
import { relationalStore } from '@kit.ArkData'
import { taskpool } from '@kit.ArkTS'
import type { KomaBackupDocument } from './BackupService'
import { exportLibraryBackup, exportReaderBackup, serializeReaderSessionForBackup } from './BusinessBackupExport'
import { readComicCoversForBackup } from './ComicPersonalization'
import { libraryStoreBackupPayload, PersistedLibraryStoreDocument } from './LibraryPersistence'
import { LibraryRdbStorage } from './LibraryRdbStorage'
import { ReaderRdbStorage } from './ReaderRdbStorage'
import { normalizeReaderSessionBackupPayload } from './ReaderSessionStore'
import { exportOfflineQueueSnapshot } from './OfflineDownloadQueueStore'
import { normalizeBackupDownloadQueuePayload } from './BackupPreviewAnalysis'
import { exportLocalLibraryMetadataBackupEntries } from './LocalLibraryMetadataService'
import { openUserDataSnapshotDatabase } from './UserDataDatabase'
import { writeIndexedBackup } from './BackupIndexedFile'
import { exportInstalledSourcePackages } from '../sourceRuntime/SourceRuntimeAppRegistry'
import { SourceRuntimeRegistry, SourceRuntimeRegistryPersistedMetadata } from '../sourceRuntime/SourceRuntimeRegistry'
import { readSourceRegistrySnapshot, SOURCE_REGISTRY_PATH } from '../sourceRuntime/SourceRegistryDatabase'

/** Keep full RDB reads, package encoding and compression in the same worker.
 * Read committed source membership and assets here instead of transferring the live WASM buffers.
 * @throws 快照读取、事务结束、素材导出或编码失败时向备份任务调用者传播。 */
@Concurrent
export async function exportBackupTask(context: common.UIAbilityContext, contentBase: string, settingsJson: string,
  passphrase: string, plainJson: boolean, reportSnapshotReady: boolean = false): Promise<ArrayBuffer | string> {
  const document = JSON.parse(settingsJson) as KomaBackupDocument
  const metadataPath = `${context.filesDir}/${SOURCE_REGISTRY_PATH}`
  let sourceMetadata: SourceRuntimeRegistryPersistedMetadata | undefined
  const database = await openUserDataSnapshotDatabase(context)
  try {
    const snapshot = await database.createTransaction({ transactionType: relationalStore.TransactionType.DEFERRED })
    try {
      const library = new LibraryRdbStorage(database)
      const reader = new ReaderRdbStorage(database)
      if (library.migrated(snapshot)) {
        const shelf = library.read(snapshot)
        if (shelf !== undefined) {
          // Pending replacements belong to the current sync space, as in the legacy file export.
          shelf.syncShelfMoves = undefined
          document.libraryStore = JSON.stringify(shelf)
        }
      } else {
        document.libraryStore = libraryStoreBackupPayload(exportLibraryBackup(context.filesDir) ?? document.libraryStore)
      }
      const readingJson = reader.migrated(snapshot) ? serializeReaderSessionForBackup(reader.readForBackup(snapshot)) :
        exportReaderBackup(context.filesDir)
      document.readingProgress = normalizeReaderSessionBackupPayload(readingJson ?? document.readingProgress)
      if (document.downloadQueue !== undefined) {
        const queue = exportOfflineQueueSnapshot(database, snapshot, context.filesDir, contentBase)
        document.downloadQueue = queue ? normalizeBackupDownloadQueuePayload(queue) : undefined
      }
      sourceMetadata = readSourceRegistrySnapshot(snapshot, metadataPath)
    } finally {
      await snapshot.rollback()
    }
  } finally {
    await database.close()
  }
  const shelf = JSON.parse(document.libraryStore) as PersistedLibraryStoreDocument
  document.customCovers = readComicCoversForBackup(context.filesDir, shelf.comics, false)
  document.enhancedCovers = readComicCoversForBackup(context.filesDir, shelf.comics, true)
  const sourceRegistry = SourceRuntimeRegistry.reloadFromMetadata(metadataPath, sourceMetadata)
  if (!sourceRegistry.ok && sourceRegistry.reasonCode !== 'metadata_missing') throw new Error('backup_source_snapshot_unavailable')
  document.sourcePackages = exportInstalledSourcePackages(sourceRegistry.registry.list())
  document.localLibraryMetadata = exportLocalLibraryMetadataBackupEntries(document.libraryStore)
  // From here on the worker owns all rows and asset bytes. Restore can
  // replace live files while this snapshot is being compressed or encrypted.
  if (reportSnapshotReady) taskpool.Task.sendData('snapshot_ready')
  return plainJson ? JSON.stringify(document) :
    await writeIndexedBackup(document as Object as Record<string, Object>, document.exportedAt, passphrase || undefined)
}
