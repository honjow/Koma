import { common } from '@kit.AbilityKit'
import { taskpool } from '@kit.ArkTS'
import { fileIo as fs, hash } from '@kit.CoreFileKit'
import { activateKomaPublicStorageGrant, ensureKomaContentStorageBase, hasKomaPublicContentStorage,
  komaContentStorageUri } from './KomaContentStorage'
import { BACKUP_FILE_EXTENSION, BACKUP_FILE_HEADER_BYTES, backupFileExtension, readBackupBytes, readBackupFileHeader } from './BackupFileFormat'
import { readLegacyBackupPreviewTask } from './LegacyBackupPreviewWorker'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'

const activeDirectories = new Map<string, string>()
const pendingDirectories = new Map<string, Promise<string>>()
interface MigratedBackup { path: string; digest: string }

function backupName(name: string): boolean {
  return name.length > 0 && !name.includes('/') && !name.includes('\\') &&
    backupFileExtension(name).length > 0
}

interface LocalBackupRetentionCandidate {
  name: string
  createdAt: number
}

export function automaticLocalBackupFileName(encrypted: boolean, timestamp: number): string {
  return encrypted ? `koma-auto-${timestamp}-${Date.now()}${BACKUP_FILE_EXTENSION}` :
    `koma-backup-${timestamp}${BACKUP_FILE_EXTENSION}`
}

/** The dedicated automatic name admits encrypted automatic snapshots to the
 * same retention count. Manually encrypted, renamed and unreadable files stay protected.
 * @throws 列举目录失败时向调用者传播；单个文件检查或删除失败会记录并继续。 */
export async function pruneLocalBackupHistory(directory: string, keepCount: number): Promise<number> {
  const candidates: LocalBackupRetentionCandidate[] = []
  for (const name of await fs.listFile(directory)) {
    const automatic = /^koma-auto-(\d+)-\d+\.(komabk)$/.exec(name)
    const match = automatic ?? /^koma-backup-(\d+)\.(json|komabk)$/.exec(name)
    if (match === null) continue
    const path = directory + '/' + name
    try {
      const header = readBackupFileHeader(await readBackupBytes(path, BACKUP_FILE_HEADER_BYTES))
      if (header !== undefined) {
        if (header.encrypted && automatic === null) continue
      } else {
        if (match[2] !== 'json') continue
        const task = new taskpool.Task(readLegacyBackupPreviewTask, path)
        const legacy = JSON.parse(await taskpool.execute(task, taskpool.Priority.LOW) as string) as Record<string, Object>
        if (legacy['kind'] !== undefined || typeof legacy['libraryStore'] !== 'string' ||
          typeof legacy['readingProgress'] !== 'string') continue
      }
      candidates.push({ name, createdAt: Number(match[1]) })
    } catch (error) {
      DiagnosticLogger.exception('backup', 'retention_scan_failed', error as Error)
    }
  }
  candidates.sort((left, right): number => right.createdAt - left.createdAt || right.name.localeCompare(left.name))
  let deletedCount = 0
  for (const candidate of candidates.slice(keepCount)) {
    const path = directory + '/' + candidate.name
    try {
      if (await fs.access(path)) {
        await fs.unlink(path)
        deletedCount++
      }
    } catch (error) {
      DiagnosticLogger.exception('backup', 'retention_delete_failed', error as Error)
    }
  }
  return deletedCount
}

/** Copy and verify every legacy file before removing any original. A failure before
 * cleanup leaves the private directory intact; cleanup can stop after partial removal.
 * @throws 目录、复制或校验失败时向调用者传播；所有副本校验后才开始移除原件。 */
export async function migrateLocalBackups(privateBase: string, publicBase: string): Promise<string> {
  const source = `${privateBase}/backups`
  const target = `${publicBase}/backups`
  if (privateBase === publicBase || !await fs.access(source)) return target
  if (!await fs.access(target)) {
    try { await fs.mkdir(target, true) } catch (error) {
      if (!await fs.access(target) || !(await fs.stat(target)).isDirectory()) throw error as Error
    }
  }
  const names = (await fs.listFile(source)).filter(backupName)
  const copied: MigratedBackup[] = []
  for (const name of names) {
    const original = `${source}/${name}`
    if (!(await fs.stat(original)).isFile()) continue
    const originalHash = await hash.hash(original, 'sha256')
    const extension = backupFileExtension(name)
    const stem = name.substring(0, name.length - extension.length)
    let destination = `${target}/${name}`
    let suffix = 2
    while (await fs.access(destination)) {
      if (await hash.hash(destination, 'sha256') === originalHash) break
      destination = `${target}/${stem}-${suffix++}${extension}`
    }
    if (!await fs.access(destination)) {
      const temporary = `${destination}.migrating`
      await fs.copyFile(original, temporary)
      const handle = await fs.open(temporary, fs.OpenMode.READ_WRITE)
      try { await fs.fsync(handle.fd) } finally { await fs.close(handle) }
      if (await hash.hash(temporary, 'sha256') !== originalHash) throw new Error('backup_migration_copy_mismatch')
      await fs.rename(temporary, destination)
    }
    copied.push({ path: original, digest: originalHash })
  }
  for (const original of copied) {
    if (await hash.hash(original.path, 'sha256') !== original.digest) throw new Error('backup_migration_source_changed')
  }
  for (const original of copied) await fs.unlink(original.path)
  return target
}

/** Use the system-provided public app root. A failed migration never switches
 * the backup list to a partial destination. */
export function ensureLocalBackupDirectory(context: common.UIAbilityContext): Promise<string> {
  const key = context.filesDir
  const active = activeDirectories.get(key)
  if (active !== undefined) return Promise.resolve(active)
  const pending = pendingDirectories.get(key)
  if (pending !== undefined) return pending
  const operation = (async (): Promise<string> => {
    const base = await ensureKomaContentStorageBase(context)
    // Do not mistake a temporary loss of the migrated public root for an empty backup list.
    if (base === key && hasKomaPublicContentStorage(context)) throw new Error('backup_public_storage_unavailable')
    if (base !== key) await activateKomaPublicStorageGrant(komaContentStorageUri())
    const directory = await migrateLocalBackups(key, base)
    activeDirectories.set(key, directory)
    return directory
  })()
  pendingDirectories.set(key, operation)
  void operation.finally((): void => { pendingDirectories.delete(key) }).catch((): void => {})
  return operation
}

export function resolvedLocalBackupDirectory(context: common.Context): string {
  return activeDirectories.get(context.filesDir) ?? `${context.filesDir}/backups`
}

/** A readable existing directory can lose write access independently. Keep its
 * records readable and check writes before allocating a backup snapshot.
 * @throws 无法检查目录或已有目录不可写时，向本地备份任务传播。 */
export async function checkLocalBackupDirectoryWritable(directory: string): Promise<void> {
  if (await fs.access(directory) && !await fs.access(directory, fs.AccessModeType.WRITE)) {
    throw new Error('backup_local_directory_not_writable')
  }
}
