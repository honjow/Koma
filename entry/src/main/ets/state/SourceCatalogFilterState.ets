import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { AppStrings } from '../i18n/AppStrings'
import { BackupRestoreActivity } from '../model/BackupRestoreActivity'
import { catalogFilterRecords, sourceBrowseLayoutRecords, readBrowseFields } from '../model/MigratedPreferenceRecords'
import { CatalogLanguageChoice, SourceCatalogFilters, SourceCatalogRating, sourceCatalogLanguage,
  sourceCatalogLanguageSelected } from '../model/SourceCatalogPresentation'

const STORE: string = 'koma_source_catalog_filters_v1'
const RECENT_SOURCE_IDS_KEY: string = 'browse.recentSourceIds'
const SHOW_RECENT_SOURCES_KEY: string = 'browse.showRecentSources'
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

function languageList(values?: string[]): string[] | undefined {
  if (!Array.isArray(values)) return undefined
  return Array.from(new Set(values.filter((language: string): boolean => typeof language === 'string')
    .map(sourceCatalogLanguage)))
}

function normalizedFilters(value: SourceCatalogPresentationPreferences): SourceCatalogPresentationPreferences {
  const languages = languageList(value.languages)
  // A saved rating is a list selection. Only the explicit visibility switch can opt in to adult sources.
  const showAdult = value.showAdult === true
  const rating: SourceCatalogRating = ['safe', 'suggestive', 'unknown'].includes(value.rating) ||
    (showAdult && value.rating === 'adult') ? value.rating : 'all'
  const pinnedSourceIds = Array.isArray(value.pinnedSourceIds)
    ? Array.from(new Set(value.pinnedSourceIds.filter((id: string): boolean => typeof id === 'string' && id.length > 0)))
    : []
  const listStyle = value.listStyle === 'compact' || value.listStyle === 'detailed' ? value.listStyle : DEFAULT_LIST_STYLE
  const included = languageList(value.includedLanguages)
  const excluded = languageList(value.excludedLanguages)
  return { languages, allowAllLanguages: languages === undefined && value.allowAllLanguages === true,
    includedLanguages: languages === undefined && included?.length ? included : undefined,
    excludedLanguages: languages === undefined && excluded?.length ? excluded : undefined,
    rating, showAdult, pinnedSourceIds, listStyle }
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
  // Legacy All deleted the language list, making it indistinguishable
  // from first use. Only a new explicit All opts into future languages.
  @Trace private choice: CatalogLanguageChoice = {}
  @Trace rating: SourceCatalogRating = 'all'
  @Trace showAdult: boolean = false
  @Trace listStyle: SourceCatalogListStyle = DEFAULT_LIST_STYLE
  @Trace pinnedSourceIds: string[] = []
  @Trace recentSourceIds: string[] = []
  @Trace showRecentSources: boolean = true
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
  private recentVisibilityEdit: number = 0
  private persistedShowRecentSources: boolean = true
  private persistedListStyle: SourceCatalogListStyle = DEFAULT_LIST_STYLE
  private persistedCollapsedLanguages: string[] = []
  private persisted: SourceCatalogPresentationPreferences = { rating: 'all' }

  prepare(context: common.Context): Promise<void> {
    this.context = context
    if (this.ready === undefined) {
      const generation = this.generation
      const edit = this.edit
      const styleEdit = this.styleEdit
      // A reload after invalidation must not read a pending put before its flush or rollback.
      const loading = this.writes.then(async (): Promise<void> => {
        const store = await preferences.getPreferences(context, STORE)
        // An extension ID belongs to one configured account. Store its
        // device-only view choices with that account's browse layouts, not
        // among the phone source preferences exported by application backup.
        const scoped = this.deviceScope ? await sourceBrowseLayoutRecords.prepare(context) : undefined
        const value = normalizedFilters(scoped ?
          readBrowseFields<SourceCatalogPresentationPreferences>(scoped.entries(), this.deviceScope + 'display/') :
          JSON.parse(await catalogFilterRecords.readBackupValue(context) ?? '{}') as SourceCatalogPresentationPreferences)
        const showRecent = scoped !== undefined || await store.get(SHOW_RECENT_SOURCES_KEY, true) !== false
        const recent = readRecentSourceIds(scoped ? scoped.get(this.deviceScope + RECENT_SOURCE_IDS_KEY) ?? '[]' :
          await store.get(RECENT_SOURCE_IDS_KEY, '[]') as string)
        const collapsed = readCollapsedLanguages(scoped ? scoped.get(this.deviceScope + COLLAPSED_LANGUAGES_KEY) ?? '[]' :
          await store.get(COLLAPSED_LANGUAGES_KEY, '[]') as string)
        if (generation === this.generation) {
          this.persisted = value
          if (edit === this.edit) this.publish(value)
          this.persistedListStyle = value.listStyle ?? DEFAULT_LIST_STYLE
          if (styleEdit === this.styleEdit) this.listStyle = this.persistedListStyle
          this.persistedShowRecentSources = showRecent
          this.showRecentSources = showRecent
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
    this.choice = { allowAllLanguages: value.allowAllLanguages, includedLanguages: value.includedLanguages,
      excludedLanguages: value.excludedLanguages }
    this.rating = value.rating
    this.showAdult = value.showAdult === true
    this.pinnedSourceIds = value.pinnedSourceIds ?? []
  }

  // A saved work retains its source label even when its catalogue is
  // hidden. Only the explicit age-rating switch gates direct navigation.
  canOpenCatalog(warning: string): boolean {
    return warning !== 'NSFW' || (this.loaded && this.showAdult)
  }

  get allLanguages(): boolean { return this.choice.allowAllLanguages === true && !this.choice.excludedLanguages?.length }
  get active(): boolean { return !this.allLanguages || this.rating !== 'all' }

  get filters(): SourceCatalogFilters {
    // Resolve at use time so a later catalog and an app language switch
    // both see the right family. Never persist the first visible catalog.
    const defaultLanguage = this.languages === undefined && !this.choice.allowAllLanguages ?
      sourceCatalogLanguage(AppStrings.effectiveLocale()).split('-')[0] : undefined
    return { languages: this.languages, defaultLanguage, allowAllLanguages: this.choice.allowAllLanguages,
      includedLanguages: this.choice.includedLanguages, excludedLanguages: this.choice.excludedLanguages,
      rating: this.rating, showAdult: this.showAdult }
  }

  languageSelected(language: string): boolean {
    return sourceCatalogLanguageSelected(language, this.filters)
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
      if (this.deviceScope) {
        const records = await sourceBrowseLayoutRecords.prepare(context)
        records.put(this.deviceScope + 'display/' + LIST_STYLE_FIELD, JSON.stringify(style))
      } else await catalogFilterRecords.updateEntries(context, updates, [])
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
    if (!this.loaded && this.context !== undefined) {
      return this.prepare(this.context).then(() => this.setAllLanguages(enabled))
    }
    if (enabled && this.allLanguages) return Promise.resolve()
    if (!enabled && !this.allLanguages && (this.languages !== undefined ||
      this.choice.includedLanguages || this.choice.excludedLanguages)) return Promise.resolve()
    return this.save({ languages: enabled ? undefined : [], rating: this.rating }, { allowAllLanguages: enabled })
  }

  setLanguage(language: string, enabled: boolean): Promise<void> {
    if (!this.loaded && this.context !== undefined) {
      return this.prepare(this.context).then(() => this.setLanguage(language, enabled))
    }
    const code = sourceCatalogLanguage(language)
    const filters = this.filters
    if (enabled === sourceCatalogLanguageSelected(code, filters)) return Promise.resolve()
    if (this.languages !== undefined) {
      const selected = this.languages.filter((value: string): boolean => value !== code)
      if (enabled) selected.push(code)
      return this.save({ languages: selected, rating: this.rating })
    }
    // The installed list can contain just Local and Chinese. Expanding its
    // switches into a full allow-list would erase unseen English offers.
    const included = (this.choice.includedLanguages ?? []).filter((item: string): boolean => item !== code)
    const excluded = (this.choice.excludedLanguages ?? []).filter((item: string): boolean => item !== code)
    const initial = sourceCatalogLanguageSelected(code, { defaultLanguage: filters.defaultLanguage, rating: 'all' })
    if (enabled !== initial) (enabled ? included : excluded).push(code)
    return this.save({ rating: this.rating }, { allowAllLanguages: this.choice.allowAllLanguages,
      includedLanguages: included, excludedLanguages: excluded })
  }

  setRating(rating: SourceCatalogRating): Promise<void> {
    if (!this.loaded && this.context !== undefined) {
      return this.prepare(this.context).then(() => this.setRating(rating))
    }
    return this.save({ languages: this.languages, rating })
  }

  save(value: SourceCatalogFilters, choice: CatalogLanguageChoice = this.choice): Promise<void> {
    if (!this.loaded && this.context !== undefined) {
      return this.prepare(this.context).then(() => this.save(value, choice))
    }
    return this.savePresentation({ languages: value.languages, allowAllLanguages: choice.allowAllLanguages,
      includedLanguages: choice.includedLanguages, excludedLanguages: choice.excludedLanguages, rating: value.rating,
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
    return this.savePresentation({ languages: this.languages, allowAllLanguages: this.choice.allowAllLanguages,
      includedLanguages: this.choice.includedLanguages, excludedLanguages: this.choice.excludedLanguages,
      rating: this.rating, showAdult: this.showAdult, pinnedSourceIds: next }, id, pinned)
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
          await this.writeScopedPins(context, next)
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

  // Only Browse hides shortcuts. Neither the visit order nor the portable catalog filters change.
  setShowRecentSources(enabled: boolean): Promise<void> {
    const context = this.context
    if (this.deviceScope || context === undefined) return Promise.reject(new Error('source_filter_not_ready'))
    if (!this.loaded) return this.prepare(context).then(() => this.setShowRecentSources(enabled))
    if (enabled === this.showRecentSources) return Promise.resolve()
    const generation = this.generation
    const edit = ++this.recentVisibilityEdit
    this.showRecentSources = enabled
    const run = this.writes.then(() => BackupRestoreActivity.runWrite(async (): Promise<void> => {
      if (generation !== this.generation) return
      const store = await preferences.getPreferences(context, STORE)
      const existed = await store.has(SHOW_RECENT_SOURCES_KEY)
      try {
        await store.put(SHOW_RECENT_SOURCES_KEY, enabled)
        await store.flush()
      } catch (error) {
        if (existed) await store.put(SHOW_RECENT_SOURCES_KEY, this.persistedShowRecentSources)
        else await store.delete(SHOW_RECENT_SOURCES_KEY)
        await store.flush()
        throw error as Error
      }
      if (generation === this.generation) this.persistedShowRecentSources = enabled
    })).catch((error: Error): void => {
      if (generation === this.generation && edit === this.recentVisibilityEdit) {
        this.showRecentSources = this.persistedShowRecentSources
      }
      throw error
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

  // Persist pins independently. Otherwise a queued pin could commit a
  // language choice whose own transaction just failed.
  /** @throws 置顶写入失败时由保存队列恢复上次成功的选择，排序失败时保留原顺序。 */
  private async writeScopedPins(context: common.Context, pins: string[]): Promise<void> {
    const records = await sourceBrowseLayoutRecords.prepare(context)
    records.put(this.deviceScope + 'display/pinnedSourceIds', JSON.stringify(pins))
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
        const pins = (this.persisted.pinnedSourceIds ?? []).filter((id: string): boolean => id !== changedPinId)
        if (changedPinId !== undefined && changedPinState === true) pins.unshift(changedPinId)
        if (this.deviceScope && changedPinId !== undefined) {
          await this.writeScopedPins(context, pins)
        } else if (this.deviceScope || typeof catalogFilterRecords.updateEntries === 'function') {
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
            if (next.allowAllLanguages) updates.set('allowAllLanguages', 'true')
            else deleted.push('allowAllLanguages')
            if (next.includedLanguages) updates.set('includedLanguages', JSON.stringify(next.includedLanguages))
            else deleted.push('includedLanguages')
            if (next.excludedLanguages) updates.set('excludedLanguages', JSON.stringify(next.excludedLanguages))
            else deleted.push('excludedLanguages')
          }
          if (this.deviceScope) {
            const records = await sourceBrowseLayoutRecords.prepare(context)
            const prefix = this.deviceScope + 'display/'
            const scoped = new Map<string, string>()
            updates.forEach((v: string, k: string): void => { scoped.set(prefix + k, v) })
            records.putEntries(scoped, deleted.map((key: string): string => prefix + key))
          } else await catalogFilterRecords.updateEntries(context, updates, deleted)
        } else {
          await catalogFilterRecords.restoreBackupValue(context, JSON.stringify({
            languages: next.languages, allowAllLanguages: next.allowAllLanguages,
            includedLanguages: next.includedLanguages, excludedLanguages: next.excludedLanguages, rating: next.rating,
            showAdult: next.showAdult, pinnedSourceIds: next.pinnedSourceIds,
            listStyle: this.persistedListStyle,
          }))
        }
        if (generation !== this.generation) return
        if (changedPinId !== undefined) {
          this.persisted.pinnedSourceIds = pins
        } else {
          this.persisted.languages = next.languages
          this.persisted.allowAllLanguages = next.allowAllLanguages
          this.persisted.includedLanguages = next.includedLanguages
          this.persisted.excludedLanguages = next.excludedLanguages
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
