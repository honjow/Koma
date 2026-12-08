import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { BackupRestoreActivity } from './BackupRestoreActivity'

export const DOWNLOAD_FORMAT_PREFERENCES_STORE_NAME: string = 'koma_download_format_v1'
export const DOWNLOAD_SAVE_AS_CBZ_KEY: string = 'download.saveAsCbz'
export const DOWNLOAD_PAGE_CONCURRENCY_KEY: string = 'download.pageConcurrency'
export const DOWNLOAD_PAGE_CONCURRENCY_MIN: number = 1
export const DOWNLOAD_PAGE_CONCURRENCY_MAX: number = 15
export const DEFAULT_DOWNLOAD_PAGE_CONCURRENCY: number = DOWNLOAD_PAGE_CONCURRENCY_MIN
const writes = new Map<string, Promise<void>>()

export function isDownloadPageConcurrency(value: number): boolean {
  return Number.isInteger(value) && value >= DOWNLOAD_PAGE_CONCURRENCY_MIN && value <= DOWNLOAD_PAGE_CONCURRENCY_MAX
}

/** @throws 下载格式偏好读取失败时向下载或设置流程传播。 */
export async function loadDownloadSaveAsCbz(context: common.Context): Promise<boolean> {
  await writes.get(context.filesDir)?.catch((): void => {})
  const store = await preferences.getPreferences(context, DOWNLOAD_FORMAT_PREFERENCES_STORE_NAME)
  return (await store.get(DOWNLOAD_SAVE_AS_CBZ_KEY, true)) === true
}

export async function saveDownloadSaveAsCbz(context: common.Context, enabled: boolean): Promise<void> {
  await saveDownloadPreference(context, DOWNLOAD_SAVE_AS_CBZ_KEY, enabled, true)
}

/** @throws 下载并发偏好读取失败时向下载或设置流程传播。 */
export async function loadDownloadPageConcurrency(context: common.Context): Promise<number> {
  await writes.get(context.filesDir)?.catch((): void => {})
  const store = await preferences.getPreferences(context, DOWNLOAD_FORMAT_PREFERENCES_STORE_NAME)
  const limit = await store.get(DOWNLOAD_PAGE_CONCURRENCY_KEY, DEFAULT_DOWNLOAD_PAGE_CONCURRENCY)
  // Older installations retain sequential downloads until the user opts in.
  return typeof limit === 'number' && isDownloadPageConcurrency(limit) ? limit : DEFAULT_DOWNLOAD_PAGE_CONCURRENCY
}

export async function saveDownloadPageConcurrency(context: common.Context, limit: number): Promise<void> {
  if (!isDownloadPageConcurrency(limit)) throw new Error('download_page_concurrency_invalid')
  await saveDownloadPreference(context, DOWNLOAD_PAGE_CONCURRENCY_KEY, limit, DEFAULT_DOWNLOAD_PAGE_CONCURRENCY)
}

async function saveDownloadPreference(context: common.Context, key: string, value: boolean | number,
  defaultValue: boolean | number): Promise<void> {
  const previous = writes.get(context.filesDir) ?? Promise.resolve()
  const write = previous.catch((): void => {}).then(async (): Promise<void> => {
    await BackupRestoreActivity.runWrite(async (): Promise<void> => {
      const store = await preferences.getPreferences(context, DOWNLOAD_FORMAT_PREFERENCES_STORE_NAME)
      const existed = await store.has(key)
      const original = await store.get(key, defaultValue)
      try {
        await store.put(key, value)
        await store.flush()
      } catch (error) {
        if (existed) await store.put(key, original)
        else await store.delete(key)
        throw error as Error
      }
    })
  })
  writes.set(context.filesDir, write)
  try { await write } finally {
    if (writes.get(context.filesDir) === write) writes.delete(context.filesDir)
  }
}
