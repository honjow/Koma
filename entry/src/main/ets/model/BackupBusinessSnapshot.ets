import { needsReadingSnapshot, needsShelfSnapshot } from './BackupSelection'
import { common } from '@kit.AbilityKit'
import { relationalStore } from '@kit.ArkData'
import type { KomaBackupDocument } from './BackupService'
import { exportPageBookmarks, exportFootprints, exportLibraryBackup, exportReaderBackup, serializeReaderSessionForBackup } from './BusinessBackupExport'
import { libraryStoreBackupPayload } from './LibraryPersistence'
import { LibraryRdbStorage } from './LibraryRdbStorage'
import { ReaderRdbStorage } from './ReaderRdbStorage'
import { normalizeReaderSessionBackupPayload } from './ReaderSessionStore'
import { exportOfflineQueueSnapshot } from './OfflineDownloadQueueStore'
import { normalizeBackupDownloadQueuePayload } from './BackupPreviewAnalysis'
import { openUserDataSnapshotDatabase } from './UserDataDatabase'
import { SourceRuntimeRegistryPersistedMetadata } from '../sourceRuntime/SourceRuntimeRegistry'
import { readSourceRegistrySnapshot, SOURCE_REGISTRY_PATH } from '../sourceRuntime/SourceRegistryDatabase'

/** @throws 后台与前台须从一个事务读取书库、阅读、足迹和队列，失败时放弃整个快照。 */
export async function captureBusinessBackup(context: common.Context, contentBase: string,
  document: KomaBackupDocument): Promise<SourceRuntimeRegistryPersistedMetadata | undefined> {
  const metadataPath = `${context.filesDir}/${SOURCE_REGISTRY_PATH}`
  let sourceMetadata: SourceRuntimeRegistryPersistedMetadata | undefined
  const database = await openUserDataSnapshotDatabase(context)
  try {
    const snapshot = await database.createTransaction({ transactionType: relationalStore.TransactionType.DEFERRED })
    try {
      if (needsShelfSnapshot(document.parts)) {
        const library = new LibraryRdbStorage(database)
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
      }
      if (!document.parts || document.parts.includes('footprints')) document.footprints = exportFootprints(snapshot)
      if (!document.parts || document.parts.includes('bookmarks')) document.pageBookmarks = exportPageBookmarks(snapshot)
      if (needsReadingSnapshot(document.parts)) {
        const reader = new ReaderRdbStorage(database)
        const readingJson = reader.migrated(snapshot) ? serializeReaderSessionForBackup(reader.readForBackup(snapshot)) :
          exportReaderBackup(context.filesDir)
        document.readingProgress = normalizeReaderSessionBackupPayload(readingJson ?? document.readingProgress)
      }
      if (document.downloadQueue !== undefined) {
        const queue = exportOfflineQueueSnapshot(database, snapshot, context.filesDir, contentBase)
        document.downloadQueue = queue ? normalizeBackupDownloadQueuePayload(queue) : undefined
      }
      if (!document.parts || document.parts.includes('packages')) sourceMetadata = readSourceRegistrySnapshot(snapshot, metadataPath)
    } finally {
      await snapshot.rollback()
    }
  } finally {
    await database.close()
  }
  return sourceMetadata
}
