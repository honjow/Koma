import { writeAppTextFile } from '../model/AppFileTextPersistence'
import { SourcePreferencePersistence, SOURCE_SETTINGS_PATH } from './SourcePreferencePersistence'
import { common } from '@kit.AbilityKit'
import { fileIo as fs } from '@kit.CoreFileKit'
import { SourceRuntimeCallResponse } from './NativeSourceRuntime'
import { runRegisteredSourceRequestById, runRegisteredSourceRequestByIdAsync } from './SourceRuntimeService'
import { SourceRuntimeRegistry } from './SourceRuntimeRegistry'
import { appSourceSettingObservationStore } from './SourceSettingObservationStore'
import { SourceSettingObservations } from './SourceSettingObservations'
import { sourceRuntimeLocaleRevision } from './SourceRuntimeEnvironment'
import { SettingsFieldValue, SettingsFieldValues, SettingsFieldOption, SettingsFieldValidation,
  SettingsFieldDescriptor } from '../model/SettingsFormFields'

export type SourceSettingValue = SettingsFieldValue
export type SourceSettingsRecord = SettingsFieldValues
export type SourceSettingOption = SettingsFieldOption
export type SourceSettingValidation = SettingsFieldValidation
interface SourceSettingVisibility { settingId: string; values: string[] }
export interface SourceSettingDescriptor extends SettingsFieldDescriptor {
  visibleWhen?: SourceSettingVisibility
}

export function sourceSettingIsVisible(descriptor: SourceSettingDescriptor, draft: SourceSettingsRecord): boolean {
  const visibility = descriptor.visibleWhen
  if (visibility === undefined) return true
  const current = draft[visibility.settingId]
  return typeof current === 'string' && visibility.values.includes(current)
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
  if (CREDENTIAL_SETTING_KINDS.includes(kind)) {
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

// Kotlin/JVM toIntOrNull uses UTF-16 decimal digits, not trimmed text or
// JavaScript's ASCII/float coercion. WNACG's adopted save rule is Int >= 1;
// preserve the text itself and keep its getter's default separate from saving.
function isPositiveIntegerSetting(value: string): boolean {
  const zeros: number[] = [0x30, 0x660, 0x6f0, 0x7c0, 0x966, 0x9e6, 0xa66, 0xae6, 0xb66, 0xbe6,
    0xc66, 0xce6, 0xd66, 0xde6, 0xe50, 0xed0, 0xf20, 0x1040, 0x1090, 0x17e0, 0x1810, 0x1946,
    0x19d0, 0x1a80, 0x1a90, 0x1b50, 0x1bb0, 0x1c40, 0x1c50, 0xa620, 0xa8d0, 0xa900, 0xa9d0,
    0xa9f0, 0xaa50, 0xabf0, 0xff10]
  let index = value.startsWith('+') ? 1 : 0
  if (index === value.length) return false
  let number = 0
  for (; index < value.length; index += 1) {
    const code = value.charCodeAt(index)
    const zero = zeros.find((start: number): boolean => code >= start && code < start + 10)
    if (zero === undefined) return false
    number = number * 10 + code - zero
    if (number > 2147483647) return false
  }
  return number >= 1
}

/** Text validators are synchronous; Java regex uses the native async worker in the sheet. */
export function sourceSettingValidationError(
  descriptor: SourceSettingDescriptor, value: SourceSettingValue | undefined,
): string | undefined {
  if (descriptor.validation?.kind === 'non_blank' && value !== undefined) {
    return typeof value === 'string' && value.trim().length > 0 ? undefined : descriptor.validation.message
  }
  if (descriptor.validation?.kind === 'positive_integer' && value !== undefined) {
    return typeof value === 'string' && isPositiveIntegerSetting(value) ? undefined : descriptor.validation.message
  }
  if (descriptor.validation?.kind !== 'uuid_list' || value === undefined) return undefined
  if (typeof value !== 'string') return descriptor.validation.message
  if (value.trim().length === 0) return undefined
  const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/
  return value.split(',').every((part: string): boolean => uuid.test(part.trim())) ? undefined : descriptor.validation.message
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
      return this.filterSafeValues(this.loadForSource(sourceId), [])
    } catch (_error) {
      // This optional context must not turn a saved-file read failure into a
      // schema failure. The existing form owns that read error and keeps its entry.
      // Absence differs from a successfully read empty record; never migrate on read.
      return undefined
    }
  }

  saveForSource(sourceId: string, values: SourceSettingsRecord, descriptors: SourceSettingDescriptor[] = []): void {
    const normalizedSourceId = sourceId.trim()
    if (normalizedSourceId.length === 0 || !this.isConfigured()) {
      return
    }
    for (const descriptor of descriptors) {
      if (descriptor.supported && sourceSettingValidationError(descriptor, values[descriptor.id]) !== undefined) {
        // Reject the entire edit before any write; never silently drop a bad field.
        throw new Error('source_settings_invalid_value')
      }
    }
    const safeValues = this.filterSafeValues(values, descriptors)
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
    Object.keys(current.sources).forEach((id: string): void => { copy[id] = copySettingsRecord(current.sources[id]) })
    return copy
  }

  importAll(sources: Record<string, SourceSettingsRecord> | undefined): void {
    if (sources === undefined || !this.isConfigured()) {
      return
    }
    const sanitized: Record<string, SourceSettingsRecord> = {}
    Object.keys(sources).forEach((sourceId: string) => {
      sanitized[sourceId] = this.filterSafeValues(sources[sourceId] ?? {}, [])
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

export function fetchSourceSettingDescriptors(registry: SourceRuntimeRegistry, sourceId: string): SourceSettingDescriptor[] {
  const source = registry.lookup(sourceId).entry
  if (source === undefined || !source.capabilities.includes('settings')) return []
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
  return normalizeSourceSettingDescriptors(summary.response)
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
  const data = response.data as RuntimeRecord | undefined
  const rawSettings = data?.['settings'] ?? data?.['items']
  return { ready: Array.isArray(rawSettings), descriptors: normalizeSourceSettingDescriptors(response) }
}

export async function fetchSourceSettingDescriptorsAsync(registry: SourceRuntimeRegistry, sourceId: string): Promise<SourceSettingDescriptor[]> {
  return (await loadSourceSettingsDescriptorsAsync(registry, sourceId)).descriptors
}
