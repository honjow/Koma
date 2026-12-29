import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { BackupRestoreActivity } from './BackupRestoreActivity'

const STORE_NAME: string = 'koma_cover_enhancement_preferences_v1'
export const LAST_COVER_ENHANCEMENT_MODEL_KEY: string = 'coverEnhancement.lastModel'

// Portable picker memory: intentionally separate from both the reader's global
// model and a comic's applied enhancedCoverModel. Only an explicit menu choice updates it.
let sessionLastModel: string | undefined = undefined
let editSequence: number = 0
let writes: Promise<void> = Promise.resolve()

export function invalidateCoverEnhancementModel(): void {
  sessionLastModel = undefined
  editSequence++
}

export function resolveInitialCoverModel(availableIds: string[], lastSelected: string, comicModel: string | undefined,
  defaultModel: string): string {
  if (lastSelected.length > 0 && availableIds.includes(lastSelected)) return lastSelected
  if (comicModel !== undefined && availableIds.includes(comicModel)) return comicModel
  return defaultModel
}

export async function loadLastCoverEnhancementModel(context: common.Context): Promise<string> {
  await writes
  if (sessionLastModel !== undefined) return sessionLastModel
  try {
    const store = await preferences.getPreferences(context, STORE_NAME)
    const value = await store.get(LAST_COVER_ENHANCEMENT_MODEL_KEY, '')
    return typeof value === 'string' ? value : ''
  } catch (_error) {
    return ''
  }
}

/** @throws 持久化失败时向调用方传播，并回滚本次会话内的未落盘选择。 */
export function rememberCoverEnhancementModel(context: common.Context, model: string): Promise<void> {
  if (model.length === 0) return Promise.resolve()
  const sequence: number = ++editSequence
  sessionLastModel = model
  const run: Promise<void> = writes.then((): Promise<void> =>
    BackupRestoreActivity.runWrite(async (): Promise<void> => {
      const store = await preferences.getPreferences(context, STORE_NAME)
      const existed = await store.has(LAST_COVER_ENHANCEMENT_MODEL_KEY)
      const previous = await store.get(LAST_COVER_ENHANCEMENT_MODEL_KEY, '')
      try {
        await store.put(LAST_COVER_ENHANCEMENT_MODEL_KEY, model)
        await store.flush()
      } catch (error) {
        if (sequence === editSequence) {
          sessionLastModel = existed && typeof previous === 'string' ? previous : undefined
        }
        try {
          if (existed) await store.put(LAST_COVER_ENHANCEMENT_MODEL_KEY, previous)
          else await store.delete(LAST_COVER_ENHANCEMENT_MODEL_KEY)
          await store.flush()
        } catch (_rollbackError) {
          // Keep reporting the original persistence failure.
        }
        throw error as Error
      }
    }))
  writes = run.catch((): void => {})
  return run
}
