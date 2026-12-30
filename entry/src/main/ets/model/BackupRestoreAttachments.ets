import { fileIo as fs } from '@kit.CoreFileKit'
import type { BusinessError } from '@kit.BasicServicesKit'
import type { BackupAttachmentSink } from './LegacyBackupPreview'
import { util } from '@kit.ArkTS'

const RESTORE_CACHE_DIRECTORY = 'backup-restore-attachments'

/** A prepared checkpoint owns these directories before any asset is created.
 * After COMMITTED they are live assets and must survive checkpoint cleanup. */
export class BackupRestoredAssetDirectories {
  readonly sources: string
  readonly covers: string

  constructor(filesDir: string, id: string) {
    if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(id)) {
      throw new Error('backup_checkpoint_invalid_assets')
    }
    this.sources = `${filesDir}/source-runtime/packages/restore-${id}`
    this.covers = `${filesDir}/comic-custom-covers/restore-${id}`
  }

  /** @throws 恢复素材目录检查或清理失败时向调用者传播。 */
  async discard(): Promise<void> {
    for (const directory of [this.sources, this.covers]) {
      if (await fs.access(directory)) await fs.rmdir(directory)
    }
  }
}

export class BackupRestoreItems<T> {
  readonly count: number
  private readonly paths: string[]

  constructor(paths: string[]) {
    this.paths = paths
    this.count = paths.length
  }

  /** @throws 备份附件读取或解析失败时向恢复流程传播。 */
  async read(index: number): Promise<T> {
    return JSON.parse(await fs.readText(this.paths[index])) as T
  }
}

/** Keep raw attachments in the app cache until the selected file passes its
 * integrity check. The restore still validates every item before live writes. */
export class BackupRestoreAttachments implements BackupAttachmentSink {
  private readonly cacheDir: string
  private readonly paths = new Map<string, string[]>()
  private directory?: string
  private nextId = 0

  constructor(cacheDir: string) {
    this.cacheDir = cacheDir
  }

  reset(field: string): void {
    this.paths.delete(field)
  }

  /** @throws 附件暂存或文件关闭失败时向恢复流程传播。 */
  async write(field: string, chunks: string[]): Promise<void> {
    if (this.directory === undefined) {
      const parent = `${this.cacheDir}/${RESTORE_CACHE_DIRECTORY}`
      // discard() removes only our selection. A second restore can therefore
      // see EEXIST even with recursive mkdir. mkdtemp still requires a directory.
      if (!await fs.access(parent)) {
        try { await fs.mkdir(parent, true) } catch (error) {
          if ((error as BusinessError).code !== 13900015) throw error as Error
        }
      }
      this.directory = await fs.mkdtemp(`${parent}/selection-XXXXXX`)
    }
    const path = `${this.directory}/${this.nextId++}.json`
    const file = await fs.open(path, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC)
    try {
      const encoder = new util.TextEncoder()
      for (const chunk of chunks) {
        if (chunk.length === 0) continue
        const bytes = encoder.encodeInto(chunk)
        // These files are disposable on interruption. Only the existing
        // durable restore checkpoint can make the transaction visible.
        if (await fs.write(file.fd, bytes.buffer as ArrayBuffer) !== bytes.byteLength) {
          throw new Error('backup_file_write_incomplete')
        }
      }
    } finally {
      await fs.close(file)
    }
    let paths = this.paths.get(field)
    if (paths === undefined) {
      paths = []
      this.paths.set(field, paths)
    }
    paths.push(path)
  }

  items<T>(field: string): BackupRestoreItems<T> | undefined {
    const paths = this.paths.get(field)
    return paths === undefined ? undefined : new BackupRestoreItems<T>(paths)
  }

  /** @throws 附件暂存目录清理失败时向调用者传播。 */
  async discard(): Promise<void> {
    if (this.directory !== undefined) await fs.rmdir(this.directory)
  }

  /** @throws 中断附件目录检查或清理失败时向调用者传播。 */
  static async discardInterrupted(cacheDir: string): Promise<void> {
    const parent = `${cacheDir}/${RESTORE_CACHE_DIRECTORY}`
    if (await fs.access(parent)) await fs.rmdir(parent)
  }
}
