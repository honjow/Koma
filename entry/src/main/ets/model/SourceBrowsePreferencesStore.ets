import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { BrowseRootSection, connectSourceBrowseState, DEFAULT_SOURCE_AUTO_HEALTH_ENABLED,
  DEFAULT_SOURCE_AUTO_HEALTH_INTERVAL_MINUTES } from '../state/SourceBrowseState'
import { BackupRestoreActivity } from './BackupRestoreActivity'

export const SOURCE_BROWSE_PREFERENCES = 'koma_source_browse_preferences_v1'
export const SOURCE_BROWSE_HIDE_IN_LIBRARY = 'sourceBrowse.hideInLibrary'
export const SOURCE_AUTO_HEALTH_ENABLED = 'sourceBrowse.autoHealthEnabled'
export const SOURCE_AUTO_HEALTH_INTERVAL = 'sourceBrowse.autoHealthIntervalMinutes'
const BROWSE_ROOT_SECTION = 'sourceBrowse.rootSection'
export const SOURCE_AUTO_HEALTH_INTERVAL_OPTIONS: number[] = [15, 30, 60]
const operations: Map<string, Promise<void>> = new Map()

/** A global user choice, independent of each source's device-local grid/list layout. */
export class SourceBrowsePreferencesStore {
  private context: common.UIAbilityContext
  constructor(context: common.UIAbilityContext) { this.context = context }

  private ordered<T>(operation: () => Promise<T>): Promise<T> {
    const key = this.context.filesDir
    const result = (operations.get(key) ?? Promise.resolve()).then(operation)
    operations.set(key, result.then(() => {}, () => {}))
    return result
  }

  async load(): Promise<void> {
    return this.ordered(async (): Promise<void> => {
      const store = await preferences.getPreferences(this.context, SOURCE_BROWSE_PREFERENCES)
      const state = connectSourceBrowseState()
      state.hideInLibrary = await store.get(SOURCE_BROWSE_HIDE_IN_LIBRARY, false) === true
      state.autoHealthEnabled = await store.get(SOURCE_AUTO_HEALTH_ENABLED, DEFAULT_SOURCE_AUTO_HEALTH_ENABLED) === true
      const minutes = await store.get(SOURCE_AUTO_HEALTH_INTERVAL, DEFAULT_SOURCE_AUTO_HEALTH_INTERVAL_MINUTES)
      state.autoHealthIntervalMinutes = typeof minutes === 'number' && SOURCE_AUTO_HEALTH_INTERVAL_OPTIONS.includes(minutes) ?
        minutes : DEFAULT_SOURCE_AUTO_HEALTH_INTERVAL_MINUTES
      state.rootSection = await store.get(BROWSE_ROOT_SECTION, 'libraries') === 'sources' ? 'sources' : 'libraries'
    })
  }

  async saveHideInLibrary(value: boolean): Promise<void> {
    return this.save(SOURCE_BROWSE_HIDE_IN_LIBRARY, value, (): void => { connectSourceBrowseState().hideInLibrary = value })
  }

  async saveAutoHealthEnabled(value: boolean): Promise<void> {
    return this.save(SOURCE_AUTO_HEALTH_ENABLED, value, (): void => { connectSourceBrowseState().autoHealthEnabled = value })
  }

  async saveAutoHealthInterval(value: number): Promise<void> {
    if (!SOURCE_AUTO_HEALTH_INTERVAL_OPTIONS.includes(value)) return
    return this.save(SOURCE_AUTO_HEALTH_INTERVAL, value, (): void => { connectSourceBrowseState().autoHealthIntervalMinutes = value })
  }

  async saveRootSection(section: BrowseRootSection): Promise<void> {
    return this.save(BROWSE_ROOT_SECTION, section, (): void => { connectSourceBrowseState().rootSection = section })
  }

  private save(key: string, value: boolean | number | string, publish: () => void): Promise<void> {
    return BackupRestoreActivity.runWrite(() => this.ordered(async (): Promise<void> => {
      const store = await preferences.getPreferences(this.context, SOURCE_BROWSE_PREFERENCES)
      const existed = await store.has(key)
      const previous = await store.get(key, value)
      try {
        await store.put(key, value)
        await store.flush()
      } catch (error) {
        if (existed) await store.put(key, previous)
        else await store.delete(key)
        await store.flush()
        throw error as Error
      }
      publish()
    }))
  }
}
