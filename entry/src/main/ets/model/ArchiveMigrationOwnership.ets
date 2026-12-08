import { fileIo as fs } from '@kit.CoreFileKit'
import { BusinessError } from '@kit.BasicServicesKit'

const WOULD_BLOCK: number = 13900034
const TRY_AGAIN: number = 13900010
let liveOwner: fs.File | undefined

/** @throws 除锁已占用外的打开、加锁或关闭错误必须交给迁移调用方。 */
function tryLock(filesDir: string, name: string): fs.File | undefined {
  const file = fs.openSync(`${filesDir}/.${name}.lock`, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE)
  try {
    file.tryLock(true)
    return file
  } catch (error) {
    fs.closeSync(file)
    // On device the nonblocking kernel lock can report EAGAIN instead of EWOULDBLOCK.
    const code = (error as BusinessError).code
    if (code !== WOULD_BLOCK && code !== TRY_AGAIN) throw error as Error
    return undefined
  }
}

// A suspended UI can still hold old page paths and in-memory catalogs. Its
// ownership lasts for the process lifetime. The kernel releases it on death.
/** @throws 所有权锁错误阻止启动流程使用可能正在迁移的目录。 */
export async function claimLiveArchiveStorage(filesDir: string): Promise<void> {
  while (liveOwner === undefined) {
    liveOwner = tryLock(filesDir, 'archive-migration-ui')
    if (liveOwner === undefined) await waitForArchiveStorage()
  }
  while (true) {
    const writer = tryLock(filesDir, 'archive-migration-writer')
    if (writer !== undefined) {
      fs.closeSync(writer)
      return
    }
    await waitForArchiveStorage()
  }
}

function waitForArchiveStorage(): Promise<void> {
  return new Promise<void>((resolve: () => void): void => { setTimeout(resolve, 50) })
}

/** @throws 无法确认锁状态时中止迁移，不能当作没有前台持有者。 */
export function archiveMigrationHasLiveOwner(filesDir: string): boolean {
  const probe = tryLock(filesDir, 'archive-migration-ui')
  if (probe === undefined) return true
  fs.closeSync(probe)
  return false
}

/** @throws 所有权探测或锁释放失败时中止迁移。 */
export function tryArchiveMigrationWriter(filesDir: string): fs.File | undefined {
  const file = tryLock(filesDir, 'archive-migration-writer')
  if (file === undefined) return undefined
  try {
    if (!archiveMigrationHasLiveOwner(filesDir)) return file
  } catch (error) {
    fs.closeSync(file)
    throw error as Error
  }
  fs.closeSync(file)
  return undefined
}

/** @throws 无法检查准备锁时向后台迁移流程传播。 */
export function tryArchivePreparation(filesDir: string): fs.File | undefined {
  return tryLock(filesDir, 'archive-migration-prepare')
}
