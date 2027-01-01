import { taskpool } from '@kit.ArkTS'
import { common } from '@kit.AbilityKit'
import { fileIo as fs } from '@kit.CoreFileKit'
import { BackupRestoreActivity } from '../model/BackupRestoreActivity'
import { SourcePreferencePersistence } from './SourcePreferencePersistence'
import { readSourceSettingObservationFile, writeSourceSettingObservationFile } from './SourceSettingObservationFile'
import { SourceSettingObservations, SourceSettingObservationSources,
  checkedSourceSettingObservations, checkedSourceSettingObservationSources,
  mergedSourceSettingObservations } from './SourceSettingObservations'

export const SOURCE_OBSERVATIONS_PATH = 'source-runtime/source-setting-observations.json'
export const sourceObservationPersistence = new SourcePreferencePersistence<SourceSettingObservations>(SOURCE_OBSERVATIONS_PATH)

/** One process owner and serial commit queue for learned public option values.
 * Historical document decoding happens in TaskPool. Current observations update one source.
 * No registry notification or selected-settings revision changes on observation.
 */
export class SourceSettingObservationStore {
  private path: string = ''
  private scope: number = 0
  private revisions: Map<string, number> = new Map<string, number>()
  private removing: Set<string> = new Set<string>()
  private document: SourceSettingObservationSources | undefined = undefined
  private loadedSources: Set<string> = new Set<string>()
  private allSourcesLoaded: boolean = false
  private readFailed: boolean = false
  private pending: Promise<void> = Promise.resolve()

  configure(filesDir: string): void {
    const path = filesDir + '/' + SOURCE_OBSERVATIONS_PATH
    if (path === this.path) return
    this.path = path
    this.invalidateCachedDocument()
  }

  /** @throws 旧观察数据读取或数据库迁移失败时向初始化流程传播。 */
  async prepareDatabase(context: common.Context, migrate: boolean): Promise<void> {
    this.configure(context.filesDir)
    await sourceObservationPersistence.open(context)
    if (migrate && sourceObservationPersistence.database(this.path) === undefined) {
      const legacy = fs.accessSync(this.path)
        ? await taskpool.execute(readSourceSettingObservationFile, this.path) as SourceSettingObservationSources : undefined
      sourceObservationPersistence.migrate(this.path, legacy)
      this.invalidateCachedDocument()
    }
  }

  invalidateCachedDocument(): void {
    this.scope += 1
    this.document = undefined
    this.loadedSources.clear()
    this.allSourcesLoaded = false
    this.readFailed = false
    this.revisions.clear()
    this.suggestions.clear()
  }

  // V2 candidates are advisory and ephemeral. Existing ABI observations alone
  // retain their original RDB and backup semantics.
  private suggestions: Map<string, SourceSettingObservations> = new Map<string, SourceSettingObservations>()

  tokenForSource(sourceId: string): string {
    return `${this.scope}:${this.revisions.get(sourceId) ?? 0}`
  }

  private enqueue<T>(action: () => Promise<T>): Promise<T> {
    const result = this.pending.then(action)
    this.pending = result.then((): void => {}, (): void => {})
    return result
  }

  private async readDocument(): Promise<SourceSettingObservationSources> {
    if (this.allSourcesLoaded && this.document !== undefined) return this.document
    if (this.readFailed) throw new Error('source_setting_observations_invalid')
    if (this.path.length === 0) return {}
    const scope = this.scope
    let sources: SourceSettingObservationSources
    try {
      const records = sourceObservationPersistence.database(this.path)
      sources = records === undefined
        ? await taskpool.execute(readSourceSettingObservationFile, this.path) as SourceSettingObservationSources
        : sourceObservationPersistence.readAll(records) ?? {}
    } catch (error) {
      if (scope === this.scope) this.readFailed = true
      throw error as Error
    }
    if (scope !== this.scope) throw new Error('source_setting_observations_stale')
    this.document = sources
    this.allSourcesLoaded = true
    return this.document
  }

  private async readSourceDocument(sourceId: string): Promise<SourceSettingObservationSources> {
    if (this.allSourcesLoaded && this.document !== undefined) return this.document
    if (this.readFailed) throw new Error('source_setting_observations_invalid')
    if (this.path.length === 0) return {}
    if (this.loadedSources.has(sourceId) && this.document !== undefined) return this.document
    const records = sourceObservationPersistence.database(this.path)
    if (records === undefined) return this.readDocument()
    const scope = this.scope
    let row: SourceSettingObservations | undefined
    try {
      row = sourceObservationPersistence.readSource(records, sourceId)
    } catch (error) {
      if (scope === this.scope) this.readFailed = true
      throw error as Error
    }
    if (scope !== this.scope) throw new Error('source_setting_observations_stale')
    const current = this.document ?? {}
    if (row !== undefined) current[sourceId] = row
    this.document = current
    this.loadedSources.add(sourceId)
    return current
  }

  /** @throws 观察数据写入失败时向保存、恢复或移除流程传播。 */
  private async writeDocument(sources: SourceSettingObservationSources, sourceId?: string): Promise<void> {
    if (this.path.length === 0) throw new Error('source_setting_observations_unconfigured')
    const scope = this.scope
    const records = sourceObservationPersistence.database(this.path)
    if (records === undefined) await taskpool.execute(writeSourceSettingObservationFile, this.path, sources)
    else if (sourceId === undefined) {
      sourceObservationPersistence.replace(records, sources)
      this.allSourcesLoaded = true
    } else {
      const value = sources[sourceId]
      records.put(sourceId, value)
      this.loadedSources.add(sourceId)
    }
    if (scope !== this.scope) throw new Error('source_setting_observations_stale')
    this.document = sources
  }

  snapshotForSource(sourceId: string): SourceSettingObservations {
    const values: SourceSettingObservations = this.document?.[sourceId] ?? {}
    const local = this.suggestions.get(sourceId)
    return checkedSourceSettingObservations(local === undefined ? values : mergedSourceSettingObservations(values, local))
  }

  loadForSource(sourceId: string): Promise<SourceSettingObservations> {
    return this.enqueue(async (): Promise<SourceSettingObservations> => {
      await this.readSourceDocument(sourceId)
      return this.snapshotForSource(sourceId)
    })
  }

  observe(sourceId: string, values: Object, token: string, isCurrent: () => boolean, localOnly: boolean = false): Promise<void> {
    const incoming = checkedSourceSettingObservations(values)
    const current = (): boolean => this.path.length > 0 && !this.removing.has(sourceId) &&
      !BackupRestoreActivity.isRestoring() && token === this.tokenForSource(sourceId) && isCurrent()
    return this.enqueue(async (): Promise<void> => {
      if (!current()) return
      if (localOnly) {
        if (!this.suggestions.has(sourceId) && this.suggestions.size >= 256) return
        this.suggestions.set(sourceId, mergedSourceSettingObservations(this.suggestions.get(sourceId) ?? {}, incoming))
        return
      }
      await BackupRestoreActivity.runWrite(async (): Promise<void> => {
        const document = await this.readSourceDocument(sourceId)
        if (!current()) return
        const old = document[sourceId] ?? {}
        const next = mergedSourceSettingObservations(old, incoming)
        if (JSON.stringify(old) === JSON.stringify(next)) return
        // Every published record is immutable and every reader receives a copy.
        // Keep other sources' record identities; don't clone/serialize the whole
        // file in a directory callback. Validation/encoding belongs to Worker.
        const sources: SourceSettingObservationSources = {}
        Object.keys(document).forEach((id: string): void => { sources[id] = document[id] })
        sources[sourceId] = next
        await this.writeDocument(sources, sourceId)
      })
    })
  }

  exportAll(): Promise<SourceSettingObservationSources> {
    return this.enqueue(async (): Promise<SourceSettingObservationSources> =>
      checkedSourceSettingObservationSources(await this.readDocument()))
  }

  /** BackupRestoreActivity owns restore admission and checkpoint rollback. */
  importDuringRestore(sources: SourceSettingObservationSources): Promise<void> {
    const checked = checkedSourceSettingObservationSources(sources)
    this.invalidateCachedDocument()
    return this.enqueue(async (): Promise<void> => { await this.writeDocument(checked) })
  }

  /** Registry removal owns the outer restore writer. Serialize with observations,
   * invalidate in-flight catalogs before awaiting, and restore on registry failure.
   */
  withSourceRemoved<T>(sourceId: string, mutation: () => Promise<T>): Promise<T> {
    this.removing.add(sourceId)
    this.revisions.set(sourceId, (this.revisions.get(sourceId) ?? 0) + 1)
    return this.enqueue(async (): Promise<T> => {
      try {
        const original = await this.readSourceDocument(sourceId)
        const next: SourceSettingObservationSources = {}
        Object.keys(original).forEach((id: string): void => { if (id !== sourceId) next[id] = original[id] })
        if (original[sourceId] !== undefined) await this.writeDocument(next, sourceId)
        try {
          const result = await mutation()
          this.suggestions.delete(sourceId)
          return result
        } catch (error) {
          if (original[sourceId] !== undefined) await this.writeDocument(original, sourceId)
          throw error as Error
        }
      } finally {
        this.removing.delete(sourceId)
      }
    })
  }
}

export const appSourceSettingObservationStore: SourceSettingObservationStore = new SourceSettingObservationStore()
