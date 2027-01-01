import { sourceHostFeatures } from './SourceHostFeatures'
import { SETTINGS_V2, copySetting, decodeRichSettings, declaresRichSettings, publicSettingKey, publicSettingValue,
  settingInput, settingCondition, sourceSettingValidationError, sameSetting, tokenValue, settingsExportPresent, validRichValue } from './SourceSettingsV2'
import { writeAppTextFile } from '../model/AppFileTextPersistence'
import { SourcePreferencePersistence, SOURCE_SETTINGS_PATH } from './SourcePreferencePersistence'
import { common } from '@kit.AbilityKit'
import { fileIo as fs } from '@kit.CoreFileKit'
import { NativeSourceRuntime, SourceRuntimeCallResponse } from './NativeSourceRuntime'
import { runRegisteredSourceRequestById, runRegisteredSourceRequestByIdAsync } from './SourceRuntimeService'
import { SourceRuntimeRegistry } from './SourceRuntimeRegistry'
import { appSourceSettingObservationStore } from './SourceSettingObservationStore'
import { SourceSettingObservations } from './SourceSettingObservations'
import { sourceRuntimeLocaleRevision } from './SourceRuntimeEnvironment'
import { SettingsFieldValue, SettingsFieldValues, SettingsFieldOption, SettingsFieldValidation,
  SettingsCondition, SettingsFieldDescriptor } from '../model/SettingsFormFields'

export { sourceSettingValidationError } from './SourceSettingsV2'
export type SourceSettingValue = SettingsFieldValue
export type SourceSettingsRecord = SettingsFieldValues
export type SourceSettingOption = SettingsFieldOption
export type SourceSettingValidation = SettingsFieldValidation
type SourceSettingVisibility = SettingsCondition
export type SourceSettingDescriptor = SettingsFieldDescriptor

export function sourceSettingIsVisible(descriptor: SourceSettingDescriptor, draft: SourceSettingsRecord,
  authenticated: boolean = false): boolean {
  return settingCondition(descriptor.visibleWhen, draft, authenticated)
}

export interface SourceSettingsDescriptorResult {
  ready: boolean
  descriptors: SourceSettingDescriptor[]
  localeRevision?: string
}

export function sourceSettingsDescriptorsCurrent(result: SourceSettingsDescriptorResult): boolean {
  return result.localeRevision === undefined || result.localeRevision === sourceRuntimeLocaleRevision()
}

/** A language refresh may replace text, never current control semantics or saved/draft values. */
export function sourceSettingDisplayDescriptors(current: SourceSettingDescriptor[],
  translated: SourceSettingDescriptor[]): SourceSettingDescriptor[] {
  return current.map((descriptor: SourceSettingDescriptor): SourceSettingDescriptor => {
    const text = translated.find((item: SourceSettingDescriptor): boolean => item.id === descriptor.id)
    if (text === undefined) return descriptor
    return {
      settingsVersion: descriptor.settingsVersion, unit: text.unit ?? descriptor.unit, storageFormat: descriptor.storageFormat,
      caseSensitive: descriptor.caseSensitive, itemValidator: descriptor.itemValidator, delimiter: descriptor.delimiter,
      suggestions: descriptor.suggestions, enabledWhen: descriptor.enabledWhen, disabledReason: text.disabledReason ?? descriptor.disabledReason,
      recomputeOnChange: descriptor.recomputeOnChange,
      id: descriptor.id, kind: descriptor.kind, label: text.label, description: text.description,
      validation: descriptor.validation === undefined ? undefined : {
        kind: descriptor.validation.kind,
        message: text.validation?.kind === descriptor.validation.kind ? text.validation.message : descriptor.validation.message,
      },
      defaultValue: descriptor.defaultValue, minValue: descriptor.minValue, maxValue: descriptor.maxValue,
      step: descriptor.step, children: descriptor.children, loginRefKey: descriptor.loginRefKey,
      supported: descriptor.supported, sensitive: descriptor.sensitive, visibleWhen: descriptor.visibleWhen,
      options: descriptor.options?.map((option: SourceSettingOption): SourceSettingOption =>
        ({ id: option.id, label: text.options?.find((item: SourceSettingOption): boolean => item.id === option.id)?.label ?? option.label })),
    }
  })
}

interface SourceSettingsDocument {
  schemaVersion: number
  sources: Record<string, SourceSettingsRecord>
}

interface SourceSettingsRequestArgs {
  settingObservations?: SourceSettingObservations
  settingValues?: SourceSettingsRecord
}

interface SourceSettingsRequestSettings {}

interface SourceSettingsRequestHostHints {
  network: boolean
}

interface SourceSettingsRequest {
  type: string
  version: number
  requestId: string
  operation: string
  sourceId: string
  args: SourceSettingsRequestArgs
  settings: SourceSettingsRequestSettings
  hostHints: SourceSettingsRequestHostHints
}

type RuntimeValue = Object | string | number | boolean | null
type RuntimeRecord = Record<string, RuntimeValue>

const SOURCE_SETTINGS_SCHEMA_VERSION: number = 1
const SOURCE_SETTINGS_ROOT_NAME: string = 'source-runtime'
const SOURCE_SETTINGS_FILE_NAME: string = 'source-settings.json'
const SAFE_SETTING_KINDS: string[] = ['string', 'boolean', 'select', 'multiselect', 'range']
const CREDENTIAL_SETTING_KINDS: string[] = ['loginRef', 'credentialsRef', 'sessionRef', 'credential', 'credentials', 'password', 'token', 'cookie']
const SECRET_ID_MARKERS: string[] = ['password', 'token', 'cookie', 'authorization', 'api_key', 'apikey', 'secret', 'credential', 'session']

function joinSourceSettingsPath(parent: string, child: string): string {
  const left = parent.replace(/\\/g, '/').replace(/\/+$/, '')
  const right = child.replace(/\\/g, '/').replace(/^\/+/, '')
  return left.length === 0 ? right : `${left}/${right}`
}

function ensureDirSync(path: string): void {
  try {
    if (!fs.accessSync(path)) fs.mkdirSync(path, true)
  } catch (error) {
    console.error('[SourceStorage] step=settings_directory_failed')
    throw error as Error
  }
}

function emptyDocument(): SourceSettingsDocument {
  return {
    schemaVersion: SOURCE_SETTINGS_SCHEMA_VERSION,
    sources: {},
  }
}

function copySettingsRecord(values: SourceSettingsRecord): SourceSettingsRecord {
  const copy: SourceSettingsRecord = {}
  Object.keys(values).forEach((key: string): void => {
    const value = values[key]
    copy[key] = Array.isArray(value) ? value.slice() : value
  })
  return copy
}

function isRuntimeRecord(value: RuntimeValue | undefined): boolean {
  return value !== undefined && value !== null && typeof value === 'object' && !Array.isArray(value)
}

function optionalString(value: RuntimeValue | undefined): string | undefined {
  if (typeof value !== 'string' || value.trim().length === 0) {
    return undefined
  }
  return value
}

function optionalNumber(value: RuntimeValue | undefined): number | undefined {
  return typeof value === 'number' && Number.isFinite(value) ? value : undefined
}

function displayLabel(record: RuntimeRecord, fallback: string): string {
  return optionalString(record['label']) ?? optionalString(record['name']) ?? optionalString(record['title']) ?? fallback
}

function normalizeSourceSettingKind(kind: string): string {
  if (kind === 'toggle') {
    return 'boolean'
  }
  if (kind === 'text') {
    return 'string'
  }
  return kind
}

function descriptorIsCredentialLike(id: string, kind: string): boolean {
  if (!publicSettingKey(id) || CREDENTIAL_SETTING_KINDS.includes(kind)) {
    return true
  }
  const normalized = id.toLocaleLowerCase().replace(/[-.]/g, '_')
  return SECRET_ID_MARKERS.some((marker: string): boolean => normalized.indexOf(marker) >= 0)
}

function safeSettingValue(value: RuntimeValue | undefined): SourceSettingValue | undefined {
  if (typeof value === 'string' || typeof value === 'boolean') {
    return value
  }
  if (typeof value === 'number' && Number.isFinite(value)) {
    return value
  }
  if (Array.isArray(value)) {
    const values: string[] = []
    value.forEach((item: RuntimeValue) => {
      if (typeof item === 'string') {
        values.push(item)
      }
    })
    return values
  }
  return undefined
}

function normalizedDefaultValue(value: RuntimeValue | undefined, kind: string): SourceSettingValue | undefined {
  if (kind === 'boolean' && typeof value === 'string') {
    const normalized = value.toLocaleLowerCase()
    if (normalized === 'true') {
      return true
    }
    if (normalized === 'false') {
      return false
    }
  }
  return safeSettingValue(value)
}

function settingOptionIds(descriptor: SourceSettingDescriptor): string[] {
  return (descriptor.options ?? []).map((option: SourceSettingOption): string => option.id)
}

function normalizeSettingValidation(value: RuntimeValue | undefined, kind: string): SourceSettingValidation | undefined {
  if (!isRuntimeRecord(value) || kind !== 'string') return undefined
  const record = value as RuntimeRecord
  const validationKind = optionalString(record['kind'])
  const message = optionalString(record['message'])
  if ((validationKind !== 'uuid_list' && validationKind !== 'java_regex' && validationKind !== 'positive_integer' &&
    validationKind !== 'non_blank') ||
    message === undefined) return undefined
  return { kind: validationKind, message }
}

function normalizeSettingVisibility(value: RuntimeValue | undefined, owner: string): SourceSettingVisibility | undefined {
  if (!isRuntimeRecord(value)) return undefined
  const record = value as RuntimeRecord
  const settingId = optionalString(record['settingId'])
  const values = record['values']
  if (settingId === undefined || settingId === owner || !Array.isArray(values) || values.length === 0 ||
    values.some((item: RuntimeValue): boolean => typeof item !== 'string')) return undefined
  return { settingId, values: values as string[] }
}

function normalizedRangeValue(value: SourceSettingValue, descriptor: SourceSettingDescriptor): number | undefined {
  if (typeof value !== 'number' || !Number.isFinite(value)) {
    return undefined
  }
  let normalized = value
  if (descriptor.minValue !== undefined) {
    normalized = Math.max(descriptor.minValue, normalized)
  }
  if (descriptor.maxValue !== undefined) {
    normalized = Math.min(descriptor.maxValue, normalized)
  }
  return normalized
}

function sanitizeDescriptorSettingValue(
  value: SourceSettingValue,
  descriptor: SourceSettingDescriptor
): SourceSettingValue | undefined {
  if (descriptor.kind === 'boolean') {
    return typeof value === 'boolean' ? value : undefined
  }
  if (descriptor.kind === 'string') {
    return typeof value === 'string' ? value : undefined
  }
  if (descriptor.kind === 'select') {
    if (typeof value !== 'string') {
      return undefined
    }
    const optionIds = settingOptionIds(descriptor)
    return optionIds.length === 0 || optionIds.includes(value) ? value : undefined
  }
  if (descriptor.kind === 'multiselect') {
    if (!Array.isArray(value)) {
      return undefined
    }
    const optionIds = settingOptionIds(descriptor)
    const selected: string[] = []
    value.forEach((item: string) => {
      if ((optionIds.length === 0 || optionIds.includes(item)) && !selected.includes(item)) {
        selected.push(item)
      }
    })
    return selected
  }
  if (descriptor.kind === 'range') {
    return normalizedRangeValue(value, descriptor)
  }
  return undefined
}

function normalizeOptions(value: RuntimeValue | undefined): SourceSettingOption[] | undefined {
  if (!Array.isArray(value)) {
    return undefined
  }
  const options: SourceSettingOption[] = []
  value.forEach((raw: RuntimeValue) => {
    if (!isRuntimeRecord(raw)) {
      return
    }
    const record = raw as RuntimeRecord
    const explicit = record['id'] ?? record['value']
    const id = explicit === '' && displayLabel(record, '').length > 0
      ? '' : optionalString(record['id']) ?? optionalString(record['value'])
    if (id === undefined) {
      return
    }
    options.push({
      id,
      label: displayLabel(record, id),
    })
  })
  return options.length === 0 ? undefined : options
}

function normalizeChildren(value: RuntimeValue | undefined): string[] | undefined {
  if (!Array.isArray(value)) {
    return undefined
  }
  const children: string[] = []
  value.forEach((raw: RuntimeValue) => {
    if (typeof raw === 'string' && raw.trim().length > 0) {
      children.push(raw)
      return
    }
    if (isRuntimeRecord(raw)) {
      const childId = optionalString((raw as RuntimeRecord)['id'])
      if (childId !== undefined) {
        children.push(childId)
      }
    }
  })
  return children.length === 0 ? undefined : children
}

export function normalizeSourceSettingDescriptors(response: SourceRuntimeCallResponse | undefined): SourceSettingDescriptor[] {
  if (response === undefined || response.ok !== true) {
    return []
  }
  const data = response.data as RuntimeRecord | undefined
  if (data === undefined || !isRuntimeRecord(data)) return []
  if (data['settingsVersion'] !== undefined) {
    try { return decodeRichSettings(data) } catch (_error) { return [] }
  }
  const rawSettings = data?.['settings'] ?? data?.['items']
  if (!Array.isArray(rawSettings)) {
    return []
  }
  const descriptors: SourceSettingDescriptor[] = []
  rawSettings.forEach((raw: RuntimeValue) => {
    if (!isRuntimeRecord(raw)) {
      return
    }
    const record = raw as RuntimeRecord
    const id = optionalString(record['id'])
    const rawKind = optionalString(record['kind'])
    if (id === undefined || rawKind === undefined) {
      return
    }
    const kind = normalizeSourceSettingKind(rawKind)
    const sensitive = descriptorIsCredentialLike(id, kind)
    const validation = normalizeSettingValidation(record['validation'], kind)
    const descriptor: SourceSettingDescriptor = {
      id,
      label: displayLabel(record, id),
      kind,
      description: optionalString(record['description']),
      defaultValue: normalizedDefaultValue(record['default'], kind),
      minValue: optionalNumber(record['min']),
      maxValue: optionalNumber(record['max']),
      step: optionalNumber(record['step']),
      options: normalizeOptions(record['options']),
      children: normalizeChildren(record['children']),
      loginRefKey: optionalString(record['loginRefKey']) ?? optionalString(record['login_ref_key']),
      supported: SAFE_SETTING_KINDS.includes(kind) && !sensitive,
      sensitive,
    }
    if (validation !== undefined) descriptor.validation = validation
    const visibility = normalizeSettingVisibility(record['visibleWhen'], id)
    if (visibility !== undefined) descriptor.visibleWhen = visibility
    descriptors.push(descriptor)
  })
  descriptors.forEach((descriptor: SourceSettingDescriptor): void => {
    const visibility = descriptor.visibleWhen
    if (visibility !== undefined && !descriptors.some((control: SourceSettingDescriptor): boolean =>
      control.id === visibility.settingId && control.kind === 'select' && control.supported)) {
      descriptor.visibleWhen = undefined
    }
  })
  return descriptors
}

export const sourceSettingsPersistence = new SourcePreferencePersistence<SourceSettingsRecord>(SOURCE_SETTINGS_PATH)

export class SourceSettingsStore {
  private storagePath: string = ''
  private scopeRevision: number = 0
  private readonly sourceRevisions: Map<string, number> = new Map<string, number>()
  private readonly databaseValues: Map<string, SourceSettingsRecord> = new Map<string, SourceSettingsRecord>()
  private document: SourceSettingsDocument | undefined = undefined

  configure(context: common.Context): void {
    appSourceSettingObservationStore.configure(context.filesDir)
    const root = joinSourceSettingsPath(context.filesDir, SOURCE_SETTINGS_ROOT_NAME)
    const nextPath = joinSourceSettingsPath(root, SOURCE_SETTINGS_FILE_NAME)
    if (this.storagePath === nextPath) return
    ensureDirSync(root)
    if (this.storagePath !== nextPath) {
      this.invalidateCachedDocument()
    }
    this.storagePath = nextPath
  }

  /** @throws 旧书源设置读取或迁移失败时向初始化流程传播。 */
  async prepareDatabase(context: common.Context, migrate: boolean): Promise<void> {
    this.configure(context)
    await sourceSettingsPersistence.open(context)
    if (migrate && sourceSettingsPersistence.database(this.storagePath) === undefined) {
      const legacy = fs.accessSync(this.storagePath) ? this.readDocument().sources : undefined
      sourceSettingsPersistence.migrate(this.storagePath, legacy)
      this.invalidateCachedDocument()
    }
  }

  /** Current-process validity only; no settings values or credentials enter cache identity. */
  revisionForSource(sourceId: string): string {
    return `${this.scopeRevision}:${this.sourceRevisions.get(sourceId.trim()) ?? 0}`
  }

  private sourceCommitted(sourceId: string): void {
    this.databaseValues.delete(sourceId)
    this.sourceRevisions.set(sourceId, (this.sourceRevisions.get(sourceId) ?? 0) + 1)
  }

  /** A package install/update also invalidates source-derived plans even when
   * the stored settings values are unchanged. */
  sourcePackageChanged(sourceId: string): void {
    const normalizedSourceId = sourceId.trim()
    if (normalizedSourceId.length === 0) return
    this.sourceCommitted(normalizedSourceId)
  }

  isConfigured(): boolean {
    return this.storagePath.length > 0
  }

  /** All production writes use this owner. Raw transaction rollback must invalidate
   * it too. Readers get copies; a failed commit never publishes a newer snapshot.
   * Reopening Manager or requesting another page must not re-read/parse the file.
   */
  invalidateCachedDocument(): void {
    this.document = undefined
    this.databaseValues.clear()
    this.scopeRevision += 1
    this.sourceRevisions.clear()
  }

  loadForSource(sourceId: string): SourceSettingsRecord {
    return this.filterSafeValues(this.savedRecord(sourceId), [])
  }

  /** A blocked old header must require explicit replacement without exposing the secret. */
  editorValues(sourceId: string, descriptors: SourceSettingDescriptor[]): SourceSettingsRecord {
    const raw = this.savedRecord(sourceId)
    const result = this.filterSafeValues(raw, [])
    for (const field of descriptors) {
      if (field.kind === 'key_value_list' && raw[field.id] !== undefined && !validRichValue(field, raw[field.id])) {
        result[field.id] = ''
      }
    }
    return result
  }

  private savedRecord(sourceId: string): SourceSettingsRecord {
    const normalizedSourceId = sourceId.trim()
    if (normalizedSourceId.length === 0 || !this.isConfigured()) {
      return {}
    }
    // Covers and pages from one source use the same committed values. Reuse
    // the RDB result before checking migration or rereading its typed rows.
    const cached = this.databaseValues.get(normalizedSourceId)
    if (cached !== undefined) return copySettingsRecord(cached)
    const database = sourceSettingsPersistence.database(this.storagePath)
    if (database === undefined) return copySettingsRecord(this.readDocument().sources[normalizedSourceId] ?? {})
    const values = sourceSettingsPersistence.readSource(database, normalizedSourceId) ?? {}
    this.databaseValues.set(normalizedSourceId, values)
    return copySettingsRecord(values)
  }

  descriptorValuesForSource(sourceId: string): SourceSettingsRecord | undefined {
    if (!this.isConfigured() || sourceId.trim().length === 0) return undefined
    try {
      return this.loadForSource(sourceId)
    } catch (_error) {
      // This optional context must not turn a saved-file read failure into a
      // schema failure. The existing form owns that read error and keeps its entry.
      // Absence differs from a successfully read empty record; never migrate on read.
      return undefined
    }
  }

  saveForSource(sourceId: string, values: SourceSettingsRecord, descriptors: SourceSettingDescriptor[] = [],
    initial?: SourceSettingsRecord, revision?: string): void {
    const normalizedSourceId = sourceId.trim()
    if (normalizedSourceId.length === 0 || !this.isConfigured()) {
      return
    }
    if (revision !== undefined && revision !== this.revisionForSource(normalizedSourceId)) {
      throw new Error('source_settings_stale')
    }
    const rich = descriptors.some((field: SourceSettingDescriptor): boolean => field.settingsVersion === 2)
    const saved = this.savedRecord(normalizedSourceId)
    const safeValues: SourceSettingsRecord = {}
    if (descriptors.length > 0) {
      const prior = this.filterSafeValues(saved, [])
      const excluded = new Set<string>()
      for (const field of descriptors) {
        // A read-only node cannot write a value or erase an older input with the same ID.
        if (field.sensitive) excluded.add(field.id)
      }
      Object.keys(prior).forEach((key: string): void => {
        if (!excluded.has(key)) safeValues[key] = prior[key]
      })
    }
    for (const descriptor of descriptors) {
      const id = descriptor.id
      if (!settingInput(descriptor)) continue
      const value = values[id]
      const original = initial?.[id] ?? saved[id] ?? descriptor.defaultValue
      const unchanged = sameSetting(value, original)
      if (rich && unchanged && descriptor.kind !== 'key_value_list' && descriptor.validation === undefined) continue
      if (sourceSettingValidationError(descriptor, value) !== undefined ||
        (value !== undefined && !publicSettingValue(value))) throw new Error('source_settings_invalid_value')
      if (rich && !unchanged) safeValues[id] = copySetting(value)
    }
    if (!rich) {
      const updates = this.filterSafeValues(values, descriptors)
      Object.keys(updates).forEach((key: string): void => { safeValues[key] = updates[key] })
    }
    const database = sourceSettingsPersistence.database(this.storagePath)
    if (database !== undefined) {
      database.put(normalizedSourceId, safeValues)
      this.sourceCommitted(normalizedSourceId)
      return
    }
    const current = this.readDocument()
    const sources: Record<string, SourceSettingsRecord> = {}
    Object.keys(current.sources).forEach((id: string): void => { sources[id] = current.sources[id] })
    sources[normalizedSourceId] = safeValues
    this.writeDocument({ schemaVersion: current.schemaVersion, sources })
    this.sourceCommitted(normalizedSourceId)
  }

  removeSource(sourceId: string): void {
    const normalizedSourceId = sourceId.trim()
    if (normalizedSourceId.length === 0 || !this.isConfigured()) {
      return
    }
    const database = sourceSettingsPersistence.database(this.storagePath)
    if (database !== undefined) {
      database.put(normalizedSourceId, undefined)
      this.sourceCommitted(normalizedSourceId)
      return
    }
    const document = this.readDocument()
    const nextSources: Record<string, SourceSettingsRecord> = {}
    Object.keys(document.sources).forEach((key: string) => {
      if (key !== normalizedSourceId) {
        nextSources[key] = document.sources[key]
      }
    })
    this.writeDocument({ schemaVersion: document.schemaVersion, sources: nextSources })
    this.sourceCommitted(normalizedSourceId)
  }

  exportAll(): Record<string, SourceSettingsRecord> {
    const current = this.readDocument()
    const copy: Record<string, SourceSettingsRecord> = {}
    Object.keys(current.sources).forEach((id: string): void => { copy[id] = this.filterSafeValues(current.sources[id], []) })
    return copy
  }

  importAll(sources: Record<string, SourceSettingsRecord> | undefined): void {
    if (sources === undefined || !this.isConfigured()) {
      return
    }
    // Restore overlays only the supplied keys. Explicit removal and checkpoint
    // rollback use separate paths and must still replace their exact records.
    const sanitized = this.exportAll()
    const known = new Set<string>(Object.keys(sanitized))
    Object.keys(sources).forEach((sourceId: string) => {
      const record = sources[sourceId]
      if (!/^[a-zA-Z0-9][a-zA-Z0-9._-]{0,191}$/.test(sourceId) || ['constructor', 'prototype'].includes(sourceId) ||
        record === null || Array.isArray(record) || typeof record !== 'object') throw new Error('source_settings_invalid')
      const existing: SourceSettingsRecord = known.has(sourceId) ? sanitized[sourceId] : {}
      const incoming = this.filterSafeValues(record, [])
      Object.keys(incoming).forEach((key: string): void => { existing[key] = incoming[key] })
      sanitized[sourceId] = existing
    })
    this.writeDocument({
      schemaVersion: SOURCE_SETTINGS_SCHEMA_VERSION,
      sources: sanitized,
    })
    this.databaseValues.clear()
    this.scopeRevision += 1
    this.sourceRevisions.clear()
  }

  private filterSafeValues(values: SourceSettingsRecord, descriptors: SourceSettingDescriptor[]): SourceSettingsRecord {
    const descriptorById: Record<string, SourceSettingDescriptor> = {}
    descriptors.forEach((descriptor: SourceSettingDescriptor) => {
      descriptorById[descriptor.id] = descriptor
    })
    const safeValues: SourceSettingsRecord = {}
    Object.keys(values).forEach((key: string) => {
      if (!publicSettingKey(key) || !publicSettingValue(values[key])) return
      const descriptor = descriptorById[key]
      if (descriptor !== undefined && (!descriptor.supported || descriptor.sensitive)) {
        return
      }
      if (descriptor === undefined && descriptorIsCredentialLike(key, '')) {
        return
      }
      const value = values[key]
      const safe = safeSettingValue(value as RuntimeValue)
      if (safe === undefined) {
        return
      }
      if (descriptor !== undefined) {
        const sanitized = sanitizeDescriptorSettingValue(safe, descriptor)
        if (sanitized !== undefined) {
          safeValues[key] = sanitized
        }
        return
      }
      safeValues[key] = safe
    })
    return safeValues
  }

  private readDocument(): SourceSettingsDocument {
    if (!this.isConfigured()) {
      return emptyDocument()
    }
    const database = sourceSettingsPersistence.database(this.storagePath)
    if (database !== undefined) {
      return { schemaVersion: SOURCE_SETTINGS_SCHEMA_VERSION, sources: sourceSettingsPersistence.readAll(database) ?? {} }
    }
    if (this.document !== undefined) return this.document
    try {
      if (!fs.accessSync(this.storagePath)) {
        this.document = emptyDocument()
        return this.document
      }
      const document = JSON.parse(fs.readTextSync(this.storagePath, { encoding: 'utf-8' })) as SourceSettingsDocument
      if (document === null || typeof document !== 'object' || Array.isArray(document) ||
        document.schemaVersion !== SOURCE_SETTINGS_SCHEMA_VERSION || document.sources === undefined ||
        document.sources === null || Array.isArray(document.sources) || typeof document.sources !== 'object') {
        throw new Error('source_settings_invalid')
      }
      Object.keys(document.sources).forEach((sourceId: string) => {
        const values = document.sources[sourceId]
        if (values === undefined || values === null || typeof values !== 'object' || Array.isArray(values)) {
          throw new Error('source_settings_invalid')
        }
        Object.keys(values).forEach((key: string) => {
          const value = values[key]
          const valid = typeof value === 'string' || typeof value === 'boolean' ||
            (typeof value === 'number' && Number.isFinite(value)) ||
            (Array.isArray(value) && value.every((item: RuntimeValue): boolean => typeof item === 'string'))
          if (!valid) throw new Error('source_settings_invalid')
        })
      })
      this.document = document
      return document
    } catch (_error) {
      throw new Error('source_settings_invalid')
    }
  }

  private writeDocument(document: SourceSettingsDocument): void {
    if (!this.isConfigured()) {
      return
    }
    const database = sourceSettingsPersistence.database(this.storagePath)
    if (database !== undefined) {
      sourceSettingsPersistence.replace(database, document.sources)
    } else {
      writeAppTextFile(this.storagePath, JSON.stringify(document))
      this.document = document
    }
  }
}

export const appSourceSettingsStore: SourceSettingsStore = new SourceSettingsStore()

export function configureSourceSettingsStore(context: common.Context): void {
  appSourceSettingsStore.configure(context)
}

// The same host feature set is attached to get_settings by SourceHostFeatures.
// A package declaration alone cannot upgrade an old host's flat response.
function negotiatedSettingsV2(required?: string[], optional?: string[]): boolean {
  return declaresRichSettings(required, optional) && sourceHostFeatures().includes(SETTINGS_V2)
}

function checkedSettingsResponse(response: SourceRuntimeCallResponse, rich: boolean,
  responseOk?: boolean): SourceSettingsDescriptorResult {
  const data = response.data as RuntimeRecord | undefined
  const fields: SourceSettingDescriptor[] = responseOk === false ? [] : normalizeSourceSettingDescriptors(response)
  if (responseOk === false || data === undefined || !isRuntimeRecord(data) || (rich ?
    data['settingsVersion'] !== 2 || fields.length === 0 :
    data['settingsVersion'] !== undefined || !Array.isArray(data['settings'] ?? data['items']))) {
    console.warn('[Source] source_settings_invalid_schema')
    return { ready: false, descriptors: [] }
  }
  return { ready: true, descriptors: fields }
}

export function fetchSourceSettingDescriptors(registry: SourceRuntimeRegistry, sourceId: string): SourceSettingDescriptor[] {
  const source = registry.lookup(sourceId).entry
  if (source === undefined || !source.capabilities.includes('settings')) return []
  const rich = negotiatedSettingsV2(source.requiredHostFeatures, source.optionalHostFeatures)
  if (rich && !settingsExportPresent(source.wasmBytes)) {
    console.warn('[Source] source_settings_export_missing')
    return []
  }
  const args: SourceSettingsRequestArgs = { settingObservations: appSourceSettingObservationStore.snapshotForSource(sourceId) }
  args.settingValues = appSourceSettingsStore.descriptorValuesForSource(sourceId)
  const settings: SourceSettingsRequestSettings = {}
  const hostHints: SourceSettingsRequestHostHints = { network: false }
  const request: SourceSettingsRequest = {
    type: 'request',
    version: 1,
    requestId: `settings-${sourceId}-${Date.now()}`,
    operation: 'get_settings',
    sourceId,
    args,
    settings,
    hostHints,
  }
  const summary = runRegisteredSourceRequestById(registry, sourceId, JSON.stringify(request))
  if (!summary.response?.ok) return []
  const fields = checkedSettingsResponse(summary.response, rich, summary.responseOk).descriptors
  if (rich && fields.some((f: SourceSettingDescriptor): boolean => f.validation?.kind === 'java_regex')) return []
  return fields
}

export async function loadSourceSettingsDescriptorsAsync(registry: SourceRuntimeRegistry, sourceId: string): Promise<SourceSettingsDescriptorResult> {
  const localeRevision = sourceRuntimeLocaleRevision()
  const result = await loadSourceSettingsDescriptorsForLocale(registry, sourceId)
  return { ready: result.ready, descriptors: result.descriptors, localeRevision }
}

async function loadSourceSettingsDescriptorsForLocale(registry: SourceRuntimeRegistry, sourceId: string): Promise<SourceSettingsDescriptorResult> {
  const source = registry.lookup(sourceId).entry
  if (source === undefined) return { ready: false, descriptors: [] }
  // A source which declares no settings is not a failed settings operation.
  // Never call its absent export or advertise an optimistic settings entry.
  if (!source.capabilities.includes('settings')) return { ready: true, descriptors: [] }
  const rich = negotiatedSettingsV2(source.requiredHostFeatures, source.optionalHostFeatures)
  if (rich && !settingsExportPresent(source.wasmBytes)) {
    console.warn('[Source] source_settings_export_missing')
    return { ready: true, descriptors: [] }
  }
  const revision = appSourceSettingsStore.revisionForSource(sourceId)
  const args: SourceSettingsRequestArgs = {}
  try {
    args.settingObservations = await appSourceSettingObservationStore.loadForSource(sourceId)
  } catch (_error) {
    // Derived public candidates are optional. An unreadable observation file
    // must not hide unrelated, otherwise working source settings.
  }
  if (registry.lookup(sourceId).entry !== source) return { ready: false, descriptors: [] }
  args.settingValues = appSourceSettingsStore.descriptorValuesForSource(sourceId)
  const settings: SourceSettingsRequestSettings = {}
  const hostHints: SourceSettingsRequestHostHints = { network: false }
  const request: SourceSettingsRequest = {
    type: 'request',
    version: 1,
    requestId: `settings-${sourceId}-${Date.now()}`,
    operation: 'get_settings',
    sourceId,
    args,
    settings,
    hostHints,
  }
  const summary = await runRegisteredSourceRequestByIdAsync(registry, sourceId, JSON.stringify(request))
  const response = summary.response
  if (response === undefined) return { ready: false, descriptors: [] }
  if (!response.ok) {
    const code = response.error?.['code'] ?? response.reasonCode
    return { ready: code === 'unsupported_operation' || code === 'unsupported' || code === 'not_implemented' || code === 'not_supported', descriptors: [] }
  }
  const checked = checkedSettingsResponse(response, rich, summary.responseOk)
  if (!checked.ready) return checked
  const descriptors = checked.descriptors
  if (rich) {
    for (const field of descriptors) {
      if (field.kind === 'token_list') {
        field.suggestions = args.settingObservations?.[field.id]?.filter((item: string): boolean =>
          tokenValue(field, [item]) !== undefined && publicSettingValue(item)).slice(0, 128)
      }
      if (field.validation?.kind === 'java_regex' && field.defaultValue !== '') {
        try {
          const result = await NativeSourceRuntime.javaRegex(field.defaultValue as string, [])
          if (!result.ok || !result.data.valid) return { ready: false, descriptors: [] }
        } catch (_error) { return { ready: false, descriptors: [] } }
      }
    }
  }
  if (registry.lookup(sourceId).entry !== source || appSourceSettingsStore.revisionForSource(sourceId) !== revision) {
    return { ready: false, descriptors: [] }
  }
  return checked
}

export async function fetchSourceSettingDescriptorsAsync(registry: SourceRuntimeRegistry, sourceId: string): Promise<SourceSettingDescriptor[]> {
  return (await loadSourceSettingsDescriptorsAsync(registry, sourceId)).descriptors
}
