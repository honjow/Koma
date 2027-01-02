import type { SettingsFieldDescriptor as Field, SettingsFieldValue as Value, SettingsFieldValues as Values,
  SettingsCondition, SettingsFieldOption, SettingsFieldValidation } from '../model/SettingsFormFields'

export const SETTINGS_V2 = 'source_settings_v2'
const ID = /^[a-zA-Z][a-zA-Z0-9_.-]{0,63}$/
const NUMBER_KINDS = ['number', 'slider', 'stepper', 'range']
const READ_ONLY = ['section', 'subpage', 'notice', 'status_card']
const KEYS = ['accept', 'accept-language', 'cache-control']
export function settingInput(field: Field): boolean {
  return field.supported && !field.sensitive && !READ_ONLY.includes(field.kind)
}
export function sameSetting(a?: Value, b?: Value): boolean {
  return JSON.stringify(a) === JSON.stringify(b)
}
export function copySetting(value: Value): Value {
  return Array.isArray(value) ? value.slice() : value
}
export function publicSettingKey(key: string): boolean {
  const normalized = key.toLowerCase().replace(/[^a-z0-9]/g, '')
  return !/password|passwd|passcode|pwd|cookie|authorization|^auth$|^authkey$|^authcode$|bearer|token|apikey|accesskey|privatekey|signature|secret|credential|session|^userid$|^host$|^origin$|^proxyauth|^constructor$|^prototype$|^proto$/.test(normalized)
}
export function publicSettingText(text: string): boolean {
  let decoded = text
  for (let i = 0; i < 3 && /%[a-f0-9]{2}/i.test(decoded); i++) {
    decoded = decoded.replace(/%([a-f0-9]{2})/gi, (_match: string, hex: string): string => String.fromCharCode(parseInt(hex, 16)))
  }
  if (/(?:^|[\s?#&;,{"/])[\w.-]*(?:passw(?:or)?d|passcode|pwd|signature|session|token|api[-_.]?key|credential|secret|auth(?!or(?!ization))|cookie|bearer|access[-_.]?key|private[-_.]?key)[\w.-]*["']?\s*[:=]/i.test(decoded)) return false
  return !/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]|(?:bearer|basic)\s+\S+|(?:cookie|authorization|password|token|api[-_ ]?key|secret|credential|session|host|origin)\s*[:=]|https?:\/\/[^/\s]*@|https?:\/\/\S*[?#]\S*(?:key|sign|auth|pass|access|ticket|code)=/i.test(decoded)
}
function shortText(value: string, limit: number): boolean {
  return typeof value === 'string' && value.trim().length > 0 && value.length <= limit && publicSettingText(value)
}
function list(value: Object, max: number): boolean {
  return Array.isArray(value) && value.length <= max && value.every((item: Object): boolean => typeof item === 'string') &&
    new Set<string>(value as string[]).size === value.length
}
export function validSettingUrl(value: string): boolean {
  if (typeof value !== 'string' || value.length > 2048 || !publicSettingText(value)) return false
  const match = /^https:\/\/([a-z0-9.-]+)(?::([0-9]{1,5}))?(?:\/[a-z0-9._~!$&'()*+,;=:/-]*)?$/i.exec(value)
  if (match === null || /\s/.test(value) || match[1].length > 253) return false
  if (match[2] !== undefined && (Number(match[2]) < 1 || Number(match[2]) > 65535)) return false
  return match[1].split('.').every((label: string): boolean => /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/i.test(label))
}
export function settingPair(key: string, value: string): string | undefined {
  const name = key.trim().toLowerCase()
  if (!KEYS.includes(name) || !/^[a-zA-Z0-9-]+$/.test(key) || !shortText(value, 128) ||
    !/^[a-zA-Z0-9 *+.,;=/_-]+$/.test(value) || /[\r\n]/.test(value)) return undefined
  for (const part of value.split(',')) {
    const item = part.trim()
    if (name === 'accept' && !/^(?:\*\/\*|[a-z0-9.+-]+\/(?:\*|[a-z0-9.+-]+))(?:\s*;\s*q=(?:0(?:\.\d{1,3})?|1(?:\.0{1,3})?))?$/i.test(item)) return undefined
    if (name === 'accept-language' && !/^(?:\*|[a-z]{1,8}(?:-[a-z0-9]{1,8})*)(?:\s*;\s*q=(?:0(?:\.\d{1,3})?|1(?:\.0{1,3})?))?$/i.test(item)) return undefined
    if (name === 'cache-control' && !/^(?:no-cache|no-store|no-transform|only-if-cached|(?:max-age|min-fresh|max-stale)=[0-9]{1,9})$/i.test(item)) return undefined
  }
  return 'k1:' + name + '=' + value
}
export function validPairs(values: string[]): boolean {
  const keys = new Set<string>()
  if (values.length > KEYS.length) return false
  for (const item of values) {
    if (typeof item !== 'string' || !item.startsWith('k1:')) return false
    const split = item.indexOf('=')
    const key = item.slice(3, split)
    if (split < 4 || keys.has(key) || settingPair(key, item.slice(split + 1)) !== item) return false
    keys.add(key)
  }
  return true
}
// Unknown legacy records may survive round trips, but never treat an untrusted header as a preference.
export function publicSettingValue(value: Value): boolean {
  if (typeof value === 'string') return publicSettingText(value) && !/^k\d+:/i.test(value)
  if (!Array.isArray(value)) return typeof value === 'boolean' || Number.isFinite(value)
  if (!value.every((item: string): boolean => typeof item === 'string' && publicSettingText(item))) return false
  return !value.some((item: string): boolean => /^k\d+:/i.test(item)) || validPairs(value)
}
export function tokensFor(field: Field, value: Value): string[] {
  if (Array.isArray(value)) return value.slice()
  return typeof value === 'string' && value.length ? value.split(field.delimiter ?? ',') : []
}
export function isTextTokenList(field: Field): boolean {
  return field.kind === 'token_list' && field.itemValidator === 'text'
}

// Only explicit submission splits input. Preserve spaces, punctuation and invalid
// entries for tokenValue to check as one batch. Stored values and suggestions are already tokens.
export function appendTokenInput(field: Field, rows: string[], input: string): Value | undefined {
  if (!isTextTokenList(field)) return tokenValue(field, rows.concat([input]))
  // Clipboard text may end in line breaks. Strip them before converting delimiters
  // so a trailing delimiter still creates an invalid empty item.
  const normalized = input.replace(/\r\n?/g, '\n')
  let end = normalized.length
  while (end > 0 && normalized.charCodeAt(end - 1) === 10) end -= 1
  const lines = normalized.slice(0, end)
  const items = field.delimiter === undefined ? lines : lines.split(field.delimiter).join('\n')
  return tokenValue(field, rows.concat(items.split('\n')))
}

export function tokenValue(field: Field, tokens: string[]): Value | undefined {
  const result: string[] = []
  const seen = new Set<string>()
  for (const item of tokens) {
    if (!shortText(item, 128) || /[\r\n\t]/.test(item) || item.trim() !== item ||
      (field.delimiter !== undefined && item.includes(field.delimiter)) ||
      (field.itemValidator === 'identifier' && !/^[a-zA-Z0-9_.-]+$/.test(item))) return undefined
    const key = field.caseSensitive ? item : item.toLowerCase()
    if (!seen.has(key)) result.push(item)
    seen.add(key)
  }
  if (result.length > 128) return undefined
  return field.storageFormat === 'array' ? result : result.join(field.delimiter)
}

export function priorityId(row: string): string {
  return row.replace(/^p1:[+-]/, '')
}
export function priorityRows(field: Field, value: Value, reset: boolean = false): string[] {
  const rows: string[] = Array.isArray(value) ? value : []
  const defaults = field.defaultValue as string[]
  const result: string[] = []
  const seen = new Set<string>()
  for (const row of (reset ? defaults.concat(rows) : rows.concat(defaults))) {
    const id = priorityId(row)
    if (!seen.has(id)) result.push(row.startsWith('p1:') ? row : 'p1:+' + id)
    seen.add(id)
  }
  return result
}
// Never normalize an opaque list into a partial draft. Legacy bare IDs are
// lossless only if they stay unique and still fit after appending missing options.
export function priorityReset(field: Field, value: Value): string[] | undefined {
  if (!Array.isArray(value) || value.length > 128 ||
    !value.every((row: string): boolean => ID.test(priorityId(row))) ||
    new Set<string>(value.map(priorityId)).size !== value.length) return undefined
  const reset = priorityRows(field, value, true)
  return validRichValue(field, reset) ? reset : undefined
}
function aligned(n: number, min: number, step: number): boolean {
  const steps = (n - min) / step
  return Math.abs(steps - Math.round(steps)) <= 1e-8
}
export function validRichValue(field: Field, value?: Value): boolean {
  if (value === undefined || !publicSettingValue(value)) return false
  const kind = field.kind
  const ids = (field.options ?? []).map((option: SettingsFieldOption): string => option.id)
  if (NUMBER_KINDS.includes(kind)) {
    return typeof value === 'number' && value >= field.minValue! && value <= field.maxValue! &&
      aligned(value, field.minValue!, field.step!)
  }
  if (kind === 'boolean') return typeof value === 'boolean'
  if (kind === 'string') return typeof value === 'string' && value.length <= 2048
  if (kind === 'select') return typeof value === 'string' && ids.includes(value)
  if (kind === 'url') return typeof value === 'string' && validSettingUrl(value)
  if (kind === 'token_list') return sameSetting(tokenValue(field, tokensFor(field, value)), value)
  if (!Array.isArray(value) || !list(value, 128)) return false
  if (kind === 'multiselect') return value.every((id: string): boolean => ids.includes(id))
  if (kind === 'key_value_list') return validPairs(value)
  if (kind === 'priority_list') {
    const order = value.map(priorityId)
    return list(order, 128) && order.every((id: string): boolean => ID.test(id)) &&
      ids.every((id: string): boolean => order.includes(id)) &&
      value.every((row: string): boolean => /^p1:[+-]/.test(row))
  }
  return false
}

interface WireOption extends SettingsFieldOption { displayLabel?: string }
interface WireField extends Field { default?: Value; options?: WireOption[] }
interface WireSchema { settingsVersion: number; settings: WireField[] }

function check(ok: boolean): void {
  if (!ok) throw new Error('source_settings_invalid_schema')
}
function object(value: Object): boolean {
  return value !== null && typeof value === 'object' && !Array.isArray(value)
}
function numberBound(n: number): boolean {
  return Number.isFinite(n) && Math.abs(n) <= 100000000
}
function decodeField(w: WireField): Field {
  check(object(w) && typeof w.id === 'string' && ID.test(w.id) && publicSettingKey(w.id) &&
    shortText(w.label, 128) && typeof w.kind === 'string' && (w.sensitive === undefined || w.sensitive === false))
  const f: Field = { id: w.id, kind: w.kind, label: w.label, description: w.description, supported: true, sensitive: false,
    settingsVersion: 2, disabledReason: w.disabledReason, visibleWhen: w.visibleWhen, enabledWhen: w.enabledWhen,
    recomputeOnChange: w.recomputeOnChange }
  check((w.description === undefined || shortText(w.description, 512)) &&
    (w.disabledReason === undefined || shortText(w.disabledReason, 512)))
  const container = ['section', 'subpage'].includes(f.kind)
  check(container ? w.children !== undefined && list(w.children, 64) && w.children.length > 0 : w.children === undefined)
  f.children = w.children
  if (w.options !== undefined) {
    check(['select', 'multiselect', 'priority_list', 'token_list', 'url'].includes(f.kind) &&
      Array.isArray(w.options) && w.options.length > 0 && w.options.length <= 128)
    const seen = new Set<string>()
    f.options = w.options.map((item: WireOption): SettingsFieldOption => {
      check(object(item) && !seen.has(item.id) && ((item.id === '' && f.kind === 'select') ||
        shortText(item.id, f.kind === 'url' ? 2048 : 128)))
      const label = item.displayLabel ?? item.label
      check(shortText(label, 128) && (f.kind !== 'url' || validSettingUrl(item.id)))
      seen.add(item.id)
      return { id: item.id, label }
    })
  }
  if (['select', 'multiselect', 'priority_list'].includes(f.kind)) check(f.options !== undefined)
  if (w.validation !== undefined) {
    const v: SettingsFieldValidation = w.validation
    check(f.kind === 'string' && object(v) && shortText(v.message, 512) &&
      ['uuid_list', 'java_regex', 'positive_integer', 'non_blank'].includes(v.kind))
    f.validation = { kind: v.kind, message: v.message }
  }
  if (NUMBER_KINDS.includes(f.kind)) {
    const min = w.minValue!
    const max = w.maxValue!
    const step = w.step!
    check(numberBound(min) && numberBound(max) && numberBound(step) && min < max && step > 0 &&
      step <= max - min && (max - min) / step <= 100000 && aligned(max, min, step) &&
      (w.unit === undefined || shortText(w.unit, 16)))
    f.minValue = min
    f.maxValue = max
    f.step = step
    f.unit = w.unit
  }
  if (f.kind === 'token_list') {
    check(typeof w.caseSensitive === 'boolean' && (w.itemValidator === 'identifier' || w.itemValidator === 'text') &&
      (w.storageFormat === 'array' ? w.delimiter === undefined :
        w.storageFormat === 'delimited_string' && typeof w.delimiter === 'string' && /^[,;|、，；]$/.test(w.delimiter)))
    f.storageFormat = w.storageFormat
    f.delimiter = w.delimiter
    f.caseSensitive = w.caseSensitive
    f.itemValidator = w.itemValidator
    for (const option of f.options ?? []) check(tokenValue(f, [option.id]) !== undefined)
  }
  if (settingInput(f)) {
    check(sourceSettingValidationError(f, w.default) === undefined)
    f.defaultValue = copySetting(w.default!)
    if (f.kind === 'priority_list') check((f.defaultValue as string[]).length === f.options!.length)
  } else check(w.default === undefined)
  return f
}
function conditionEdges(condition: SettingsCondition, fields: Map<string, Field>): string[] {
  check(object(condition))
  const count = [condition.authenticated !== undefined, condition.values !== undefined,
    condition.contains !== undefined, condition.equals !== undefined].filter((v: boolean): boolean => v).length
  check(count === 1)
  if (condition.authenticated !== undefined) {
    check(typeof condition.authenticated === 'boolean' && condition.settingId === undefined)
    return []
  }
  const control = fields.get(condition.settingId!)
  check(control !== undefined)
  const ids = (control!.options ?? []).map((item: SettingsFieldOption): string => item.id)
  if (condition.values !== undefined) {
    check(control!.kind === 'select' && list(condition.values, 128) && condition.values.length > 0 &&
      condition.values.every((v: string): boolean => ids.includes(v)))
  } else if (condition.contains !== undefined) check(control!.kind === 'multiselect' && ids.includes(condition.contains))
  else check(control!.kind === 'boolean' && typeof condition.equals === 'boolean')
  return [control!.id]
}
function boundedGraph(edges: Map<string, string[]>, maxDepth: number): void {
  const visiting = new Set<string>()
  const depths = new Map<string, number>()
  const visit = (id: string, level: number): number => {
    check(level <= maxDepth && !visiting.has(id) && edges.has(id))
    const cached = depths.get(id)
    if (cached !== undefined) return cached
    visiting.add(id)
    let depth = 1
    for (const next of edges.get(id)!) depth = Math.max(depth, 1 + visit(next, level + 1))
    check(depth <= maxDepth)
    visiting.delete(id)
    depths.set(id, depth)
    return depth
  }
  edges.forEach((_links: string[], id: string): void => { visit(id, 1) })
}
export function decodeRichSettings(data: Object): Field[] {
  const wire = data as WireSchema
  check(wire.settingsVersion === 2 && Array.isArray(wire.settings) && wire.settings.length > 0 &&
    wire.settings.length <= 128 && JSON.stringify(data).length <= 131072)
  const fields = new Map<string, Field>()
  const parents = new Map<string, string[]>()
  const deps = new Map<string, string[]>()
  const result = wire.settings.map((w: WireField): Field => {
    const field = decodeField(w)
    check(!fields.has(field.id))
    fields.set(field.id, field)
    parents.set(field.id, [])
    return field
  })
  for (const field of result) {
    for (const child of field.children ?? []) {
      check(parents.get(child)?.length === 0)
      parents.set(child, [field.id])
    }
  }
  boundedGraph(parents, 6)
  for (const field of result) {
    const inputs = field.recomputeOnChange ?? []
    check(field.recomputeOnChange !== null && list(inputs, 16))
    for (const id of inputs) check(fields.has(id) && settingInput(fields.get(id)!))
    const links = inputs.concat(parents.get(field.id)!)
    if (field.visibleWhen !== undefined) links.push(...conditionEdges(field.visibleWhen, fields))
    if (field.enabledWhen !== undefined) links.push(...conditionEdges(field.enabledWhen, fields))
    deps.set(field.id, links)
  }
  boundedGraph(deps, 16)
  return result
}
export function settingCondition(c: SettingsCondition | undefined, draft: Values, authenticated: boolean): boolean {
  if (c === undefined) return true
  if (c.authenticated !== undefined) return c.authenticated === authenticated
  const value = draft[c.settingId!]
  if (c.contains !== undefined) return Array.isArray(value) && value.includes(c.contains)
  if (c.values !== undefined) return typeof value === 'string' && c.values.includes(value)
  return value === c.equals
}

export function formChildren(fields: Field[], owner?: Field): Field[] {
  const ids = new Set<string>()
  if (owner === undefined) {
    for (const field of fields) for (const id of field.children ?? []) ids.add(id)
    return fields.filter((f: Field): boolean => !ids.has(f.id))
  }
  const byId = new Map<string, Field>()
  for (const f of fields) byId.set(f.id, f)
  return (owner.children ?? []).map((id: string): Field => byId.get(id)!)
}

export function declaresRichSettings(required?: string[], optional?: string[]): boolean {
  return required?.includes(SETTINGS_V2) === true || optional?.includes(SETTINGS_V2) === true
}

// Read only the bounded export section. Do not search the code or data sections for a symbol.
export function settingsExportPresent(bytes: Uint8Array): boolean {
  if (!bytes || bytes.length < 8 || bytes[0] !== 0 || bytes[1] !== 97 || bytes[2] !== 115 || bytes[3] !== 109 ||
    bytes[4] !== 1 || bytes[5] !== 0 || bytes[6] !== 0 || bytes[7] !== 0) return false
  let pos = 8
  const read = (): number => {
    let n = 0
    for (let shift = 0; shift < 35 && pos < bytes.length; shift += 7) {
      const b = bytes[pos++]
      n += (b & 127) * Math.pow(2, shift)
      if (b < 128 && n <= 4294967295) return n
    }
    throw new Error('invalid_wasm')
  }
  try {
    while (pos < bytes.length) {
      const type = bytes[pos++]
      const size = read()
      const end = pos + size
      if (end > bytes.length) return false
      if (type === 7) {
        const count = read()
        const name = 'koma_source_get_settings'
        let found = false
        for (let i = 0; i < count && i < 65536; i++) {
          const length = read()
          if (pos + length >= end) return false
          let match = length === name.length
          for (let j = 0; match && j < length; j++) match = bytes[pos + j] === name.charCodeAt(j)
          pos += length
          const kind = bytes[pos++]
          read()
          if (match && kind === 0) found = true
        }
        return found && pos === end && count <= 65536
      }
      pos = end
    }
  } catch (_error) { return false }
  return false
}

export function checkedSettingsManifest(capabilities?: Object): boolean {
  if (capabilities === undefined) return true
  if (!object(capabilities)) return false
  const record = capabilities as Record<string, Object>
  if (record['network'] !== undefined && typeof record['network'] !== 'boolean') return false
  if (record['settings'] !== undefined && record['settings'] !== true) return false
  const operations = record['operations']
  if (operations === undefined) return true
  if (!list(operations, 128)) return false
  const names = operations as string[]
  return names.every((name: string): boolean => /^[a-zA-Z][a-zA-Z0-9_]{0,95}$/.test(name)) &&
    names.filter((name: string): boolean => name === 'settings' || name === 'get_settings').length === 1
}

// Preserve Kotlin/JVM toIntOrNull semantics, including non-ASCII decimal digits.
// Parsing is only for validation. Store the exact original text.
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
  descriptor: Field, value: Value | undefined,
): string | undefined {
  if (descriptor.settingsVersion === 2 && settingInput(descriptor) && !validRichValue(descriptor, value)) {
    return 'source_settings_invalid_value'
  }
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


export function sourceSettingsDraft(descriptors: Field[], saved: Values): Values {
  const draft: Values = {}
  descriptors.forEach((descriptor: Field) => {
    if (!settingInput(descriptor)) return
    const value = saved[descriptor.id]
    if (value !== undefined) draft[descriptor.id] = copySetting(value)
    else if (descriptor.defaultValue !== undefined) draft[descriptor.id] = copySetting(descriptor.defaultValue)
  })
  return draft
}

// Compute each requested summary once from this immutable draft. Display only
// option labels and counts, never arbitrary free text, URLs or request headers.
export function sourceSettingSummaries(fields: Field[], draft: Values): Record<string, string> {
  const inputs = new Map<string, Field>()
  for (const field of fields) inputs.set(field.id, field)
  const result: Record<string, string> = {}
  for (const field of fields) {
    if (!field.recomputeOnChange?.length) continue
    const labels: string[] = []
    for (const id of field.recomputeOnChange) {
      const input = inputs.get(id)
      if (input === undefined) continue
      const value = draft[id]
      if (input.kind === 'boolean') {
        if (value === true) labels.push(input.label)
      } else if (input.kind === 'select' || input.kind === 'multiselect') {
        for (const option of input.options ?? []) {
          if (value === option.id || (Array.isArray(value) && value.includes(option.id))) labels.push(option.label)
          if (labels.length >= 8) break
        }
      } else if (input.kind === 'token_list') {
        labels.push(input.label + ' · ' + tokensFor(input, value).length)
      } else if (Array.isArray(value)) {
        labels.push(input.label + ' · ' + value.length)
      } else if (typeof value === 'number' && validRichValue(input, value)) {
        labels.push(input.label + ' · ' + String(value) + (input.unit ?? ''))
      }
      if (labels.length >= 8) break
    }
    result[field.id] = labels.join(' · ').slice(0, 512)
  }
  return result
}
