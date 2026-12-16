import { common } from '@kit.AbilityKit'
import { fileIo as fs, fileShare, fileUri, picker } from '@kit.CoreFileKit'
import { BusinessError } from '@kit.BasicServicesKit'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { BACKUP_FILE_EXTENSION, publishBackupFile } from './BackupFileFormat'
import { komaContentStorageUri } from './KomaContentStorage'

// '' explicitly selects local history. DOWNLOAD represents the system folder
// for scheduled copies. Only a separately selected folder needs a stored URI.
export const SYSTEM_BACKUP_DIRECTORY: string = 'DOWNLOAD'

function isSystemDownload(uri: string): boolean {
  return uri.replace(/\/+$/, '') === komaContentStorageUri()
}

export function automaticBackupDirectorySetting(uri: string): string {
  return isSystemDownload(uri) ? SYSTEM_BACKUP_DIRECTORY : uri
}

export function automaticBackupDirectoryUri(setting: string): string {
  return setting === SYSTEM_BACKUP_DIRECTORY || isSystemDownload(setting) ? komaContentStorageUri() : setting
}

async function activateBackupDirectory(uri: string): Promise<void> {
  if (isSystemDownload(uri)) return
  const policies: fileShare.PolicyInfo[] = [{ uri, operationMode:
    fileShare.OperationMode.READ_MODE | fileShare.OperationMode.WRITE_MODE }]
  try {
    await fileShare.activatePermission(policies)
    return
  } catch (_error) {}
  // Some user-selected providers allow writes without explicit activation.
  if (!await probeBackupDirectory(uri)) {
    throw new Error('backup_directory_permission_revoked')
  }
}

async function probeBackupDirectory(uri: string): Promise<boolean> {
  const directory = `${new fileUri.FileUri(uri).path}/Koma-Backups`
  const probe = `${directory}/.koma-write-probe-${Date.now()}`
  try {
    if (!await fs.access(directory)) await fs.mkdir(directory)
    const file = await fs.open(probe, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC)
    try {
      await fs.write(file.fd, 'koma', { encoding: 'utf-8' })
      await fs.fsync(file.fd)
    } finally {
      await fs.close(file)
    }
    await fs.unlink(probe)
    return true
  } catch (_error) {
    try { if (await fs.access(probe)) await fs.unlink(probe) } catch (_cleanupError) {}
    return false
  }
}

export interface AutomaticBackupDirectorySelection { uri: string; ownedModes: number }

function policyList(uri: string, modes: number): fileShare.PolicyInfo[] {
  const policies: fileShare.PolicyInfo[] = []
  if ((modes & fileShare.OperationMode.READ_MODE) !== 0) {
    policies.push({ uri, operationMode: fileShare.OperationMode.READ_MODE })
  }
  if ((modes & fileShare.OperationMode.WRITE_MODE) !== 0) {
    policies.push({ uri, operationMode: fileShare.OperationMode.WRITE_MODE })
  }
  return policies
}

/** @throws 选择或授权失败时向界面传播；仅释放本次新获取的权限。 */
export async function selectAutomaticBackupDirectory(context: common.UIAbilityContext): Promise<AutomaticBackupDirectorySelection | undefined> {
  const result = await new picker.DocumentViewPicker(context).select({
    maxSelectNumber: 1, selectMode: picker.DocumentSelectMode.FOLDER,
  })
  if (result.length === 0) return undefined
  const uri = result[0]
  if (isSystemDownload(uri)) return { uri: komaContentStorageUri(), ownedModes: 0 }
  const read: fileShare.PolicyInfo = { uri, operationMode: fileShare.OperationMode.READ_MODE }
  const write: fileShare.PolicyInfo = { uri, operationMode: fileShare.OperationMode.WRITE_MODE }
  const previous = await fileShare.checkPersistentPermission([read, write])
  const newlyPersistedModes = (previous[0] ? 0 : fileShare.OperationMode.READ_MODE) |
    (previous[1] ? 0 : fileShare.OperationMode.WRITE_MODE)
  let acquiredModes = 0
  try {
    for (const policy of policyList(uri, newlyPersistedModes)) {
      await fileShare.persistPermission([policy])
      acquiredModes |= policy.operationMode
    }
    // A fresh picker selection adopts the grant even when it was already persisted. Otherwise
    // switching away would forget the grant and the next selection would treat it as foreign.
    const effective = await fileShare.checkPersistentPermission([read, write])
    const ownedModes = (effective[0] ? fileShare.OperationMode.READ_MODE : 0) |
      (effective[1] ? fileShare.OperationMode.WRITE_MODE : 0)
    await activateBackupDirectory(uri)
    return { uri, ownedModes }
  } catch (error) {
    // Never revoke a grant that existed before this selection.
    if (acquiredModes !== 0) await releaseAutomaticBackupDirectory(uri, acquiredModes, [])
    throw error as Error
  }
}

/** @throws 权限撤销或核验失败时向调用者传播，系统已释放的权限除外。 */
export async function releaseAutomaticBackupDirectory(uri: string, ownedModes: number, retainedReadRoots: string[]): Promise<void> {
  if (isSystemDownload(uri)) return
  const directory = uri.replace(/\/+$/, '')
  const prefix = directory + '/'
  const keepRead = retainedReadRoots.some((root: string): boolean => root === uri || root.startsWith(prefix))
  const release = keepRead ? ownedModes & ~fileShare.OperationMode.READ_MODE : ownedModes
  if (release !== 0) {
    for (const policy of policyList(uri, release)) {
      const policies: fileShare.PolicyInfo[] = [policy]
      try {
        await fileShare.revokePermission(policies)
      } catch (error) {
        const businessError = error as BusinessError<fileShare.PolicyErrorResult[]>
        DiagnosticLogger.warn('backup', 'directory_release_error_detail',
          'code=' + businessError.code + ' data=' + JSON.stringify(businessError.data ?? []))
        // For a directory the system can report 13900001 per mode even though the directory-level
        // check still reports another mode. Treat this mode as absent and keep the directory switch usable.
        if (businessError.code !== 13900001) throw error as Error
        DiagnosticLogger.info('backup', 'directory_grant_already_released',
          'mode=' + policy.operationMode)
        continue
      }
      if ((await fileShare.checkPersistentPermission(policies))[0]) {
        throw new Error('backup_directory_permission_release_failed')
      }
      DiagnosticLogger.info('backup', 'directory_grant_released', 'mode=' + policy.operationMode)
    }
  }
}

/**
 * Only Koma's dedicated auto-backup files participate in retention; other selected-directory files are untouched.
 * @throws Directory activation or backup publication failure reaches the caller; retention cleanup is best effort.
 */
export async function writeAutomaticBackupToDirectory(
  setting: string, payload: ArrayBuffer, retention: number, at: number = Date.now(),
): Promise<string> {
  const uri = automaticBackupDirectoryUri(setting)
  await activateBackupDirectory(uri)
  const directory = `${new fileUri.FileUri(uri).path}/Koma-Backups`
  if (!await fs.access(directory)) await fs.mkdir(directory)
  const path = `${directory}/koma-auto-${at}-${Date.now()}${BACKUP_FILE_EXTENSION}`
  await publishBackupFile(path, payload)
  try {
    const names = (await fs.listFile(directory)).filter((name: string): boolean =>
      /^koma-auto-\d+-\d+\.(json|komabk)$/.test(name)).sort().reverse()
    for (const name of names.slice(retention)) await fs.unlink(`${directory}/${name}`)
  } catch (error) {
    // The new backup is already durable. A retention cleanup failure must not turn it into a false failure.
    DiagnosticLogger.exception('backup', 'automatic_retention_failed', error as Error)
  }
  return path
}
