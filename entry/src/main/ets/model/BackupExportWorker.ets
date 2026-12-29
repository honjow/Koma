import { projectBackup } from './BackupSelection'
import type { RemoteServerEndpointIdentity } from './RemoteServerStore'
import { common } from '@kit.AbilityKit'
import { taskpool } from '@kit.ArkTS'
import type { KomaBackupDocument } from './BackupService'
import { readComicCoversForBackup } from './ComicCoverBackupExport'
import { PersistedLibraryStoreDocument } from './LibraryPersistence'
import { exportLocalLibraryMetadataBackupEntries } from './LocalLibraryMetadataService'
import { writeIndexedBackup } from './BackupIndexedFile'
import { exportSourcePackageSnapshot } from '../sourceRuntime/SourcePackageBackupExport'
import { SourceRuntimeRegistry } from '../sourceRuntime/SourceRuntimeRegistry'
import { SOURCE_REGISTRY_PATH } from '../sourceRuntime/SourceRegistryDatabase'
import { captureBusinessBackup } from './BackupBusinessSnapshot'

/** Keep full RDB reads, package encoding and compression in the same worker.
 * Read committed source membership and assets here instead of transferring the live WASM buffers.
 * @throws 快照读取、事务结束、素材导出或编码失败时向备份任务调用者传播。 */
@Concurrent
export async function exportBackupTask(context: common.UIAbilityContext, contentBase: string, settingsJson: string,
  passphrase: string, plainJson: boolean, reportSnapshotReady: boolean = false,
  candidates?: RemoteServerEndpointIdentity[]): Promise<ArrayBuffer | string> {
  const document = JSON.parse(settingsJson) as KomaBackupDocument
  const metadataPath = `${context.filesDir}/${SOURCE_REGISTRY_PATH}`
  const sourceMetadata = await captureBusinessBackup(context, contentBase, document)
  const shelf = JSON.parse(document.libraryStore) as PersistedLibraryStoreDocument
  if (!document.parts || document.parts.includes('covers')) document.customCovers = readComicCoversForBackup(context.filesDir, shelf.comics, false)
  if (!document.parts || document.parts.includes('enhanced')) document.enhancedCovers = readComicCoversForBackup(context.filesDir, shelf.comics, true)
  if (!document.parts || document.parts.includes('packages')) {
    const sourceRegistry = SourceRuntimeRegistry.reloadFromMetadata(metadataPath, sourceMetadata)
    if (!sourceRegistry.ok && sourceRegistry.reasonCode !== 'metadata_missing') throw new Error('backup_source_snapshot_unavailable')
    document.sourcePackages = exportSourcePackageSnapshot(sourceRegistry.registry.list())
  }
  if (!document.parts || document.parts.includes('shelf')) {
    document.localLibraryMetadata = exportLocalLibraryMetadataBackupEntries(document.libraryStore)
  }
  if (document.parts) projectBackup(document, shelf, candidates)
  // From here on the worker owns all rows and asset bytes. Restore can
  // replace live files while this snapshot is being compressed or encrypted.
  if (reportSnapshotReady) taskpool.Task.sendData('snapshot_ready')
  return plainJson ? JSON.stringify(document) :
    await writeIndexedBackup(document as Object as Record<string, Object>, document.exportedAt, passphrase || undefined)
}
