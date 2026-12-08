import { common } from '@kit.AbilityKit'
import { util } from '@kit.ArkTS'
import { fileIo as fs } from '@kit.CoreFileKit'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { BACKUP_FILE_EXTENSION } from './BackupFileFormat'

// Earlier builds stored the cloud opt-in in the directory preference.
export const LEGACY_BACKUP_CLOUD_DIRECTORY: string = 'koma:cloud-backups'

export interface BackupCloudRecord {
  fileName: string
  exportedAt: number
  encrypted: boolean
  uploaded: boolean
}

const cloudBackupName = /^koma-auto-(\d{13})-[\da-f]{8}(?:-[\da-f]{4}){3}-[\da-f]{12}-([ep])\.komabk$/

function cloudBackupDirectory(context: common.Context): string {
  const root = context.cloudFileDir
  if (!root) throw new Error('backup_cloud_directory_unavailable')
  return `${root}/KomaBackups`
}

export function cloudBackupPath(context: common.Context, fileName: string): string {
  if (!cloudBackupName.test(fileName)) throw new Error('backup_cloud_invalid_file_name')
  return `${cloudBackupDirectory(context)}/${fileName}`
}

/** @throws 云目录访问或列举失败时向备份列表传播；单个并发消失的条目按原规则跳过。 */
export async function listCloudBackups(context: common.Context): Promise<BackupCloudRecord[]> {
  const directory = cloudBackupDirectory(context)
  if (!await fs.access(directory)) return []
  const records: BackupCloudRecord[] = []
  for (const fileName of await fs.listFile(directory)) {
    const match = cloudBackupName.exec(fileName)
    if (match === null) continue
    try {
      const stat = await fs.stat(`${directory}/${fileName}`)
      if (stat.isFile()) {
        records.push({ fileName, exportedAt: Number(match[1]), encrypted: match[2] === 'e',
          uploaded: stat.location === 2 || stat.location === 3 })
      }
    } catch (error) {
      // A concurrent system sync can remove an entry between directory listing and stat.
      DiagnosticLogger.exception('backup', 'cloud_backup_stat_failed', error as Error)
    }
  }
  records.sort((left, right): number => right.exportedAt - left.exportedAt || right.fileName.localeCompare(left.fileName))
  return records
}

/** @throws 云目录准备或副本发布失败时向备份流程传播；保留策略清理失败仅记录。 */
export async function publishCloudBackup(context: common.Context, localPath: string, exportedAt: number,
  encrypted: boolean, keepCount: number, canPublish: () => boolean): Promise<void> {
  if (!canPublish()) return
  const directory = cloudBackupDirectory(context)
  if (!await fs.access(directory)) {
    try { await fs.mkdir(directory) } catch (error) {
      if (!(await fs.stat(directory)).isDirectory()) throw error as Error
    }
  }
  const fileName = `koma-auto-${exportedAt}-${util.generateRandomUUID(true)}-${encrypted ? 'e' : 'p'}${BACKUP_FILE_EXTENSION}`
  const target = cloudBackupPath(context, fileName)
  const temporary = `${target}.tmp`
  try {
    await fs.copyFile(localPath, temporary)
    if (!canPublish()) {
      await fs.unlink(temporary)
      return
    }
    // The system uploads the cloud directory. Only complete files enter Koma's restore list.
    await fs.rename(temporary, target)
  } catch (error) {
    try { await fs.unlink(temporary) } catch (_error) {}
    throw error as Error
  }

  try {
    // Pending local copies must not displace backups already available on another device.
    const uploaded = (await listCloudBackups(context)).filter((record: BackupCloudRecord): boolean => record.uploaded)
    for (const record of uploaded.slice(keepCount)) {
      await fs.unlink(`${directory}/${record.fileName}`)
    }
  } catch (error) {
    DiagnosticLogger.exception('backup', 'cloud_backup_retention_failed', error as Error)
  }
}
