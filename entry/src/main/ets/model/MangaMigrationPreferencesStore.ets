import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { BackupRestoreActivity } from './BackupRestoreActivity'

const STORE: string = 'koma_manga_migration_v1'
const KEY: string = 'migration.selectedSources'
const OPTIONS_KEY: string = 'migration.matchOptions'
// Server extension IDs and selections are local to one authenticated
// connection. Keep the original two portable keys strictly native.
const SERVER_KEY: string = 'migration.suwayomi'

interface ServerChoices {
  sources?: string[]
  options?: MigrationMatchOptions
}

type ServerPreferences = Record<string, ServerChoices>
let writes: Promise<void> = Promise.resolve()

export interface MigrationMatchOptions {
  deepSearch: boolean
  prioritizeChapters: boolean
}

export function normalizedMigrationSourceIds(value: string[]): string[] {
  return value.filter((id: string, index: number): boolean =>
    typeof id === 'string' && id.trim().length > 0 && value.indexOf(id) === index)
}

/** Remember source IDs and their chosen order, independently of any migration transaction. */
export class MangaMigrationPreferencesStore {
  private context: common.Context
  private readonly scope: string

  constructor(context: common.Context, scope: string = '') {
    this.context = context
    this.scope = scope
  }

  private async readServer(store: preferences.Preferences): Promise<ServerPreferences> {
    // Device-local settings errors are not evidence of a server outage.
    try {
      const data = JSON.parse(await store.get(SERVER_KEY, '{}') as string) as ServerPreferences
      if (!data || typeof data !== 'object' || Array.isArray(data)) throw new Error('invalid_preferences')
      return data
    } catch (_) {
      throw new Error('migration_preferences_load_failed')
    }
  }

  /** @throws 迁移书源选择读取或解析失败时向迁移入口传播。 */
  async load(): Promise<string[]> {
    await writes
    const store = await preferences.getPreferences(this.context, STORE)
    const value = this.scope ? (await this.readServer(store))[this.scope]?.sources :
      JSON.parse(await store.get(KEY, '[]') as string) as string[]
    return Array.isArray(value) ? normalizedMigrationSourceIds(value) : []
  }

  save(sourceIds: string[]): Promise<void> {
    const sources = normalizedMigrationSourceIds(sourceIds)
    return this.scope ? this.saveServer({ sources }) : this.write(KEY, JSON.stringify(sources))
  }

  /** @throws 迁移匹配选项读取或解析失败时向迁移入口传播。 */
  async loadOptions(): Promise<MigrationMatchOptions> {
    await writes
    const store = await preferences.getPreferences(this.context, STORE)
    const value = this.scope ? (await this.readServer(store))[this.scope]?.options :
      JSON.parse(await store.get(OPTIONS_KEY, '{}') as string) as MigrationMatchOptions
    return { deepSearch: value?.deepSearch === true, prioritizeChapters: value?.prioritizeChapters === true }
  }

  saveOptions(options: MigrationMatchOptions): Promise<void> {
    return this.scope ? this.saveServer({ options }) : this.write(OPTIONS_KEY, JSON.stringify(options))
  }

  private saveServer(changes: ServerChoices): Promise<void> {
    return this.write(SERVER_KEY, '', changes)
  }

  private write(key: string, value: string, changes?: ServerChoices): Promise<void> {
    const run = writes.then(() => BackupRestoreActivity.runWrite(async (): Promise<void> => {
      const store = await preferences.getPreferences(this.context, STORE)
      const previous = await store.get(key, key === KEY ? '[]' : '{}') as string
      let next = value
      if (changes) {
        const scopes = JSON.parse(previous) as ServerPreferences
        const current: ServerChoices = scopes[this.scope] ?? {}
        if (changes.sources) current.sources = changes.sources
        if (changes.options) current.options = changes.options
        scopes[this.scope] = current
        next = JSON.stringify(scopes)
      }
      try { await store.put(key, next); await store.flush() }
      catch (error) { await store.put(key, previous); await store.flush(); throw error as Error }
    }))
    writes = run.catch(() => {})
    return run
  }
}
