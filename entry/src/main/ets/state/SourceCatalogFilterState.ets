import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { BackupRestoreActivity } from '../model/BackupRestoreActivity'
import { catalogFilterRecords, sourceBrowseLayoutRecords, readBrowseFields, writeBrowseFields } from '../model/MigratedPreferenceRecords'
import { SourceCatalogFilters, SourceCatalogRating, sourceCatalogLanguage } from '../model/SourceCatalogPresentation'

const STORE: string = 'koma_source_catalog_filters_v1'
const RECENT_SOURCE_IDS_KEY: string = 'browse.recentSourceIds'
const COLLAPSED_LANGUAGES_KEY: string = 'catalog.collapsedLanguages'
const LIST_STYLE_FIELD: string = 'listStyle'
const AVAILABLE_LANGUAGE_PREFIX: string = 'available/'
const RECENT_SOURCE_LIMIT: number = 2

interface SourceCatalogPresentationPreferences extends SourceCatalogFilters {
  pinnedSourceIds?: string[]
  listStyle?: SourceCatalogListStyle
}

export type SourceCatalogListStyle = 'compact' | 'detailed'
const DEFAULT_LIST_STYLE: SourceCatalogListStyle = 'detailed'

function normalizedFilters(value: SourceCatalogPresentationPreferences): SourceCatalogPresentationPreferences {
  const languages = value.languages === undefined ? undefined :
    Array.from(new Set(value.languages.filter((language: string): boolean => typeof language === 'string')
      .map(sourceCatalogLanguage)))
  // A saved rating is a list selection. Only the explicit visibility switch can opt in to adult sources.
  const showAdult = value.showAdult === true
  const rating: SourceCatalogRating = ['safe', 'suggestive', 'unknown'].includes(value.rating) ||
    (showAdult && value.rating === 'adult') ? value.rating : 'all'
  const pinnedSourceIds = Array.isArray(value.pinnedSourceIds)
    ? Array.from(new Set(value.pinnedSourceIds.filter((id: string): boolean => typeof id === 'string' && id.length > 0)))
    : []
  const listStyle = value.listStyle === 'compact' || value.listStyle === 'detailed' ? value.listStyle : DEFAULT_LIST_STYLE
  return { languages, rating, showAdult, pinnedSourceIds, listStyle }
}

function readRecentSourceIds(payload: string): string[] {
  try {
    const ids = JSON.parse(payload) as string[]
    if (Array.isArray(ids)) {
      return Array.from(new Set(ids.filter((id: string): boolean => typeof id === 'string' && id.length > 0)))
        .slice(0, RECENT_SOURCE_LIMIT)
    }
  } catch (_error) {
    // An unusable shortcut list must not prevent loading filters or pins.
  }
  return []
}

function readCollapsedLanguages(payload: string): string[] {
  try {
    const languages = JSON.parse(payload) as string[]
    if (Array.isArray(languages)) {
      return Array.from(new Set(languages.filter((language: string): boolean => typeof language === 'string')
        .map((key: string): string => key.startsWith(AVAILABLE_LANGUAGE_PREFIX)
          ? languageGroupKey(key.slice(AVAILABLE_LANGUAGE_PREFIX.length), true) : languageGroupKey(key, false))))
    }
  } catch (_error) {
    // An unusable collapse preference must not prevent loading filters or pins.
  }
  return []
}

function languageGroupKey(language: string, available: boolean): string {
  const code = sourceCatalogLanguage(language)
  return available ? AVAILABLE_LANGUAGE_PREFIX + code : code
}

// One portable display preference owner for Browse and the package catalog.
// Browse and cross-source search share the saved pin order. Search chooses its own scope.
@ObservedV2
export class SourceCatalogFilterState {
  @Trace languages: string[] | undefined = undefined
  @Trace rating: SourceCatalogRating = 'all'
  @Trace showAdult: boolean = false
  @Trace listStyle: SourceCatalogListStyle = DEFAULT_LIST_STYLE
  @Trace pinnedSourceIds: string[] = []
  @Trace recentSourceIds: string[] = []
  @Trace collapsedLanguages: string[] = []
  @Trace loaded: boolean = false
  // A server catalogue can expose languages absent from the phone.
  // Its choices must never replace local package filters, pins or history.
  private readonly deviceScope: string
  constructor(deviceScope: string = '') {
    this.deviceScope = deviceScope
  }
  private ready?: Promise<void>
  private context?: common.Context
  private writes: Promise<void> = Promise.resolve()
  private generation: number = 0
  private edit: number = 0
  private collapseEdit: number = 0
  private styleEdit: number = 0
  private persistedListStyle: SourceCatalogListStyle = DEFAULT_LIST_STYLE
  private persistedCollapsedLanguages: string[] = []
  private persisted: SourceCatalogPresentationPreferences = { rating: 'all' }

  prepare(context: common.Context): Promise<void> {
    this.context = context
    if (this.ready === undefined) {
      const generation = this.generation
      const edit = this.edit
      const styleEdit = this.styleEdit
      const loading = preferences.getPreferences(context, STORE).then(async (store: preferences.Preferences): Promise<void> => {
        // An extension ID belongs to one configured account. Store its
        // device-only view choices with that account's browse layouts, not
        // among the phone source preferences exported by application backup.
        const scoped = this.deviceScope ? await sourceBrowseLayoutRecords.prepare(context) : undefined
        const value = normalizedFilters(scoped ?
          readBrowseFields<SourceCatalogPresentationPreferences>(scoped.entries(), this.deviceScope + 'display/') :
          JSON.parse(await catalogFilterRecords.readBackupValue(context) ?? '{}') as SourceCatalogPresentationPreferences)
        const recent = readRecentSourceIds(scoped ? scoped.get(this.deviceScope + RECENT_SOURCE_IDS_KEY) ?? '[]' :
          await store.get(RECENT_SOURCE_IDS_KEY, '[]') as string)
        const collapsed = readCollapsedLanguages(scoped ? scoped.get(this.deviceScope + COLLAPSED_LANGUAGES_KEY) ?? '[]' :
          await store.get(COLLAPSED_LANGUAGES_KEY, '[]') as string)
        if (generation === this.generation) {
          this.persisted = value
          if (edit === this.edit) this.publish(value)
          this.persistedListStyle = value.listStyle ?? DEFAULT_LIST_STYLE
          if (styleEdit === this.styleEdit) this.listStyle = this.persistedListStyle
          this.recentSourceIds = recent
          this.persistedCollapsedLanguages = collapsed
          this.collapsedLanguages = collapsed
          this.loaded = true
        }
      }).catch((error: Error): void => {
        if (generation === this.generation) this.ready = undefined
        throw error
      })
      this.ready = loading
    }
    return this.ready
  }

  invalidate(): void { this.generation += 1; this.ready = undefined; this.loaded = false }

  private publish(value: SourceCatalogPresentationPreferences): void {
    this.languages = value.languages
    this.rating = value.rating
    this.showAdult = value.showAdult === true
    this.pinnedSourceIds = value.pinnedSourceIds ?? []
  }

  // A saved work retains its source label even when its catalogue is
  // hidden. Only the explicit age-rating switch gates direct navigation.
  canOpenCatalog(warning: string): boolean {
    return warning !== 'NSFW' || (this.loaded && this.showAdult)
  }

  get active(): boolean { return this.languages !== undefined || this.rating !== 'all' }

  get filters(): SourceCatalogFilters {
    return { languages: this.languages, rating: this.rating, showAdult: this.showAdult }
  }

  filtersForCatalog(hasAdultSources: boolean): SourceCatalogFilters {
    const filters = this.filters
    // Keep a saved rating available when returning to a catalog that offers it.
    if (!hasAdultSources && filters.rating === 'adult') filters.rating = 'all'
    return filters
  }

  setListStyle(style: SourceCatalogListStyle): Promise<void> {
    const context = this.context
    if (context === undefined) return Promise.reject(new Error('source_filter_not_ready'))
    if (!this.loaded) return this.prepare(context).then(() => this.setListStyle(style))
    if (style === this.listStyle) return Promise.resolve()
    const generation = this.generation
    const edit = ++this.styleEdit
    this.listStyle = style
    // Write only the display field. Concurrent pin and filter edits keep their own rows.
    const run = this.writes.then(() => BackupRestoreActivity.runWrite(async (): Promise<void> => {
      if (generation !== this.generation) return
      const updates = new Map<string, string>()
      updates.set(LIST_STYLE_FIELD, JSON.stringify(style))
      if (this.deviceScope) await this.writeScoped(context, this.persisted, style)
      else await catalogFilterRecords.updateEntries(context, updates, [])
      if (generation === this.generation) this.persistedListStyle = style
    })).catch((error: Error): void => {
      if (generation === this.generation && edit === this.styleEdit) this.listStyle = this.persistedListStyle
      throw error
    })
    this.writes = run.catch((): void => {})
    return run
  }

  // Search temporarily shows matching rows in collapsed groups. The saved
  // disclosure state is device-local and does not change the catalog filter.
  languageGroupExpanded(language: string, query: string, available: boolean = false): boolean | undefined {
    if (!this.loaded || query.trim().length > 0) return undefined
    return !this.collapsedLanguages.includes(languageGroupKey(language, available))
  }

  toggleLanguageGroup(language: string, available: boolean = false): Promise<void> {
    const context = this.context
    if (!this.loaded || context === undefined) return Promise.resolve()
    const generation = this.generation
    const edit = ++this.collapseEdit
    const key = languageGroupKey(language, available)
    const next = this.collapsedLanguages.includes(key) ?
      this.collapsedLanguages.filter((code: string): boolean => code !== key) : this.collapsedLanguages.concat(key)
    this.collapsedLanguages = next
    const run = this.writes.then(async (): Promise<void> => {
      await BackupRestoreActivity.runWrite(async (): Promise<void> => {
        if (generation !== this.generation) return
        if (this.deviceScope) {
          const records = await sourceBrowseLayoutRecords.prepare(context)
          records.put(this.deviceScope + COLLAPSED_LANGUAGES_KEY, JSON.stringify(next))
        } else {
          const store = await preferences.getPreferences(context, STORE)
          await store.put(COLLAPSED_LANGUAGES_KEY, JSON.stringify(next))
          try {
            await store.flush()
          } catch (error) {
            await store.put(COLLAPSED_LANGUAGES_KEY, JSON.stringify(this.persistedCollapsedLanguages))
            await store.flush()
            throw error as Error
          }
        }
        if (generation === this.generation) this.persistedCollapsedLanguages = next
      })
    }).catch((error: Error): void => {
      // A later tap may already have published a newer state.
      if (generation === this.generation && edit === this.collapseEdit) {
        this.collapsedLanguages = this.persistedCollapsedLanguages
      }
      throw error
    })
    this.writes = run.catch((): void => {})
    return run
  }

  // HDS switches also report model-driven changes. A partial selection turns
  // the All switch off; that echo must not become a request to clear the list.
  setAllLanguages(enabled: boolean): Promise<void> {
    if (enabled === (this.languages === undefined)) return Promise.resolve()
    return this.save({ languages: enabled ? undefined : [], rating: this.rating })
  }

  setLanguage(language: string, enabled: boolean, available: string[]): Promise<void> {
    const code = sourceCatalogLanguage(language)
    if (enabled === (this.languages === undefined || this.languages.includes(code))) return Promise.resolve()
    const selected = (this.languages ?? available).filter((value: string): boolean => value !== code)
    if (enabled) selected.push(code)
    return this.save({ languages: available.every((value: string): boolean => selected.includes(value))
      ? undefined : selected, rating: this.rating })
  }

  save(value: SourceCatalogFilters): Promise<void> {
    if (!this.loaded && this.context !== undefined) {
      return this.prepare(this.context).then(() => this.save(value))
    }
    return this.savePresentation({ languages: value.languages, rating: value.rating,
      showAdult: value.showAdult ?? this.showAdult, pinnedSourceIds: this.pinnedSourceIds })
  }

  setShowAdult(value: boolean): Promise<void> {
    if (!this.loaded && this.context !== undefined) {
      return this.prepare(this.context).then(() => this.setShowAdult(value))
    }
    if (value === this.showAdult) return Promise.resolve()
    return this.save({ languages: this.languages, rating: this.rating, showAdult: value })
  }

  setSourcePinned(id: string, pinned: boolean): Promise<void> {
    if (!this.loaded && this.context !== undefined) {
      return this.prepare(this.context).then(() => this.setSourcePinned(id, pinned))
    }
    if (id.length === 0 || this.pinnedSourceIds.includes(id) === pinned) return Promise.resolve()
    const next = this.pinnedSourceIds.filter((key: string): boolean => key !== id)
    if (pinned) next.unshift(id)
    return this.savePresentation({ languages: this.languages, rating: this.rating, showAdult: this.showAdult,
      pinnedSourceIds: next }, id, pinned)
  }

  reorderPinnedSources(order: string[]): Promise<void> {
    const context = this.context
    if (context === undefined) return Promise.reject(new Error('source_filter_not_ready'))
    const generation = this.generation
    const selected = new Set<string>(order)
    const preparation = this.prepare(context)
    const run = this.writes.then(async (): Promise<void> => {
      await preparation
      await BackupRestoreActivity.runWrite(async (): Promise<void> => {
        const before = this.persisted.pinnedSourceIds ?? []
        if (generation !== this.generation || selected.size !== order.length ||
          order.some((id: string): boolean => !before.includes(id))) throw new Error('source_pins_changed')
        let index = 0
        // A filtered Browse list can hide pins. Reorder only the displayed slots.
        const next = before.map((id: string): string => selected.has(id) ? order[index++] : id)
        if (next.every((id: string, position: number): boolean => id === before[position])) return
        if (this.deviceScope) {
          await this.writeScoped(context, { languages: this.persisted.languages, rating: this.persisted.rating,
            showAdult: this.persisted.showAdult, pinnedSourceIds: next }, this.persistedListStyle)
        } else {
          const updates = new Map<string, string>()
          next.forEach((id: string, position: number): void => { updates.set('pin/' + id, String(position)) })
          await catalogFilterRecords.updateEntries(context, updates)
        }
        if (generation === this.generation) {
          this.persisted.pinnedSourceIds = next
          const visibleOrder = order.filter((id: string): boolean => this.pinnedSourceIds.includes(id))
          let visibleIndex = 0
          this.pinnedSourceIds = this.pinnedSourceIds.map((id: string): string =>
            selected.has(id) ? visibleOrder[visibleIndex++] : id)
        }
      })
    })
    this.writes = run.catch((): void => {})
    return run
  }

  // Shortcut order lives on this device, separately from portable pins and filters.
  recordSourceUse(id: string): Promise<void> {
    const context = this.context
    if (id.length === 0 || context === undefined) return Promise.resolve()
    const generation = this.generation
    const preparation = this.prepare(context)
    const run = this.writes.then(async (): Promise<void> => {
      await preparation
      if (generation !== this.generation || this.recentSourceIds[0] === id) return
      await BackupRestoreActivity.runWrite(async (): Promise<void> => {
        if (generation !== this.generation) return
        const next = this.recentSourceIds.filter((sourceId: string): boolean => sourceId !== id)
        next.unshift(id)
        const recent = next.slice(0, RECENT_SOURCE_LIMIT)
        if (this.deviceScope) {
          const records = await sourceBrowseLayoutRecords.prepare(context)
          records.put(this.deviceScope + RECENT_SOURCE_IDS_KEY, JSON.stringify(recent))
        } else {
          const store = await preferences.getPreferences(context, STORE)
          const previous = await store.get(RECENT_SOURCE_IDS_KEY, '[]') as string
          try { await store.put(RECENT_SOURCE_IDS_KEY, JSON.stringify(recent)); await store.flush() }
          catch (error) {
            await store.put(RECENT_SOURCE_IDS_KEY, previous); await store.flush()
            throw error as Error
          }
        }
        if (generation === this.generation) this.recentSourceIds = recent
      })
    })
    this.writes = run.catch((): void => {})
    return run
  }

  /** @throws 将读写失败传给顺序写入队列，恢复最近一次提交的图源筛选。 */
  private async writeScoped(context: common.Context, value: SourceCatalogPresentationPreferences, style: SourceCatalogListStyle): Promise<void> {
    const records = await sourceBrowseLayoutRecords.prepare(context)
    const fields: SourceCatalogPresentationPreferences = { languages: value.languages, rating: value.rating,
      showAdult: value.showAdult, pinnedSourceIds: value.pinnedSourceIds, listStyle: style }
    writeBrowseFields(records, this.deviceScope + 'display/', fields, value.languages === undefined ? ['languages'] : [])
  }

  private savePresentation(value: SourceCatalogPresentationPreferences, changedPinId?: string, changedPinState?: boolean): Promise<void> {
    const next = normalizedFilters(value)
    const context = this.context
    if (context === undefined) return Promise.reject(new Error('source_filter_not_ready'))
    const generation = this.generation
    const preparation = this.prepare(context)
    const edit = ++this.edit
    // Publish the selection immediately: consecutive language taps must build on
    // the preceding tap, rather than overwrite an in-flight disk write.
    this.publish(next)
    const run = this.writes.then(async (): Promise<void> => {
      await preparation
      if (generation !== this.generation) return
      return BackupRestoreActivity.runWrite(async (): Promise<void> => {
        if (generation !== this.generation) return
        if (this.deviceScope) {
          await this.writeScoped(context, next, this.persistedListStyle)
        } else if (typeof catalogFilterRecords.updateEntries === 'function') {
          const updates = new Map<string, string>()
          const deleted: string[] = []
          if (changedPinId !== undefined) {
            if (changedPinState === true) {
              let minOrder = 0
              const rows = (await catalogFilterRecords.prepare(context)).entries()
              rows?.forEach((order: string, key: string): void => {
                if (key.startsWith('pin/') && Number.isFinite(Number(order))) minOrder = Math.min(minOrder, Number(order))
              })
              updates.set('pin/' + changedPinId, String(minOrder - 1))
              updates.set('pinnedSourceIds', '[]')
            } else {
              deleted.push('pin/' + changedPinId)
            }
          } else {
            updates.set('rating', JSON.stringify(next.rating))
            updates.set('showAdult', JSON.stringify(next.showAdult === true))
            if (next.languages === undefined) deleted.push('languages')
            else updates.set('languages', JSON.stringify(next.languages))
          }
          await catalogFilterRecords.updateEntries(context, updates, deleted)
        } else {
          await catalogFilterRecords.restoreBackupValue(context, JSON.stringify({
            languages: next.languages, rating: next.rating, showAdult: next.showAdult, pinnedSourceIds: next.pinnedSourceIds,
            listStyle: this.persistedListStyle,
          }))
        }
        if (generation !== this.generation) return
        if (changedPinId !== undefined) {
          const pins = (this.persisted.pinnedSourceIds ?? []).filter((id: string): boolean => id !== changedPinId)
          if (changedPinState === true) pins.unshift(changedPinId)
          this.persisted.pinnedSourceIds = pins
        } else {
          this.persisted.languages = next.languages
          this.persisted.rating = next.rating
          this.persisted.showAdult = next.showAdult
        }
        if (edit === this.edit) this.publish(this.persisted)
      })
    }).catch((error: Error): void => {
      if (generation === this.generation && edit === this.edit) this.publish(this.persisted)
      throw error
    })
    this.writes = run.catch((): void => {})
    return run
  }
}

export const appSourceCatalogFilters: SourceCatalogFilterState = new SourceCatalogFilterState()

const scopedFilters = new Map<string, SourceCatalogFilterState>()
export function serverFilters(scope: string): SourceCatalogFilterState {
  let filters = scopedFilters.get(scope)
  if (!filters) {
    filters = new SourceCatalogFilterState('catalog:' + scope + '.')
    scopedFilters.set(scope, filters)
  }
  return filters
}
