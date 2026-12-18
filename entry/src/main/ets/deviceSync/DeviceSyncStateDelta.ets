import { DeviceSyncSliceBudget, syncMetricUptime } from './DeviceSyncMetrics'
import type { SyncFact, SyncGroup } from './DeviceSyncFacts'
import type { SyncCommitIntent, SyncLocalDocument, SyncLocalValue, SyncSavedConnection, SyncStoredApplyGroup } from './DeviceSyncStorage'
import { deferSyncRows, isDeferredSyncRows, readSyncRows, readSyncRowBatches } from './DeviceSyncDeferredRows'

type StateRecord = Record<string, Object | undefined>
type StateBase = 'active' | 'active-groups' | 'intent-connection'

interface StateRowDelta {
  key: string
  change: SyncStateDelta
}

interface StateRowPlacement {
  key: string
  index: number
}

interface StateRowsDelta {
  keyField: string
  occurrenceKeys?: boolean
  changed: StateRowDelta[]
  removed: string[]
  order?: string[]
  positions?: number[]
  insertions?: StateRowPlacement[]
}

type StateAppliedValue = number | SyncLocalValue

interface StateIntentApplications {
  group: SyncGroup
  changes: StateAppliedValue[]
}

export interface SyncStateDelta {
  from?: StateBase
  remove?: boolean
  value?: Object
  fields?: Record<string, SyncStateDelta>
  rows?: StateRowsDelta
  applications?: StateIntentApplications[]
}

function asRecord(value?: Object): StateRecord {
  return (value ?? {}) as StateRecord
}

function baseValue(state: SyncLocalDocument, from: StateBase): Object | undefined {
  switch (from) {
    case 'active': return state.active
    case 'active-groups': return state.active?.groups
    case 'intent-connection': return state.intent?.connection
  }
}

function sameSpace(a?: Object, b?: Object): boolean {
  const left = asRecord(a), right = asRecord(b)
  return left.space !== undefined && left.space === right.space && left.endpointIdentity === right.endpointIdentity
}

// rememberRemote can advance just the head after a late page turn invalidates
// the planned local apply. The connection copy shares the original groups.
// Diffing against the unadopted plan would encode the entire local baseline.
function keepsActiveGroups(active: SyncSavedConnection | undefined, next: Object): boolean {
  const before = active?.groups
  const after = (next as SyncSavedConnection).groups
  return before !== undefined && before.length === after?.length &&
    before.every((group: Object, index: number): boolean => group === after[index])
}

export function sameSyncStateValue(a?: Object, b?: Object): boolean {
  if (a === b) return true
  if (a === undefined || b === undefined || a === null || b === null ||
    typeof a !== 'object' || typeof b !== 'object') return false
  if (Array.isArray(a)) {
    if (!Array.isArray(b) || a.length !== b.length) return false
    if (isDeferredSyncRows(a as Object[]) || isDeferredSyncRows(b as Object[])) return false
    return a.every((item: Object, index: number): boolean => sameSyncStateValue(item, b[index]))
  }
  if (Array.isArray(b)) return false
  const left = asRecord(a), right = asRecord(b)
  let defined = 0
  for (const key of Object.keys(left)) {
    const value = left[key]
    if (value === undefined) continue
    if (!sameSyncStateValue(value, right[key])) return false
    defined++
  }
  for (const key of Object.keys(right)) {
    if (right[key] !== undefined) defined--
  }
  return defined === 0
}

interface KeyedSyncRow {
  key: string
}

const POINT_EDIT_LIMIT = 64

// A checkpoint can have many successive point edits. Move a private index
// along that chain instead of rebuilding a map for every journal record.
// Take it off the old array before updating it: a different branch replayed
// from that array must still start at its own offsets and occurrence counts.
const replayOffsets = new WeakMap<Object[], Map<string, number>>()
const replayCounts = new WeakMap<Object[], Map<string, number>>()

function takeReplayIndex(cache: WeakMap<Object[], Map<string, number>>, rows: Object[]): Map<string, number> | undefined {
  const index = cache.get(rows)
  if (index !== undefined) cache.delete(rows)
  return index
}

// Facts and baselines are immutable snapshots. Share offsets only when every
// slot kept its key. A journal hint belongs to one exact source/result pair,
// never to a version number or just a group id (writes may race or retry).
const rowOffsets = new WeakMap<Object[], Map<string, number>>()
const rowChanges = new WeakMap<Object[], WeakMap<Object[], SyncStateDelta>>()

// The reader checks the same position and recent-history barriers on every
// displayed page. Reuse a prepared index only for unique keys. Old duplicate
// keys still observe the first match, whereas an edit uses the last one.
// A cold read should neither build a full index nor retain an old connection.
const recentOffsets = new WeakMap<Object[], Map<string, number>>()

export function firstSyncRow<T extends KeyedSyncRow>(rows: T[], key: string): T | undefined {
  const offsets = rowOffsets.get(rows)
  if (offsets !== undefined && offsets.size === rows.length) {
    const index = offsets.get(key)
    return index === undefined ? undefined : rows[index]
  }
  if (rows.length < 64) return rows.find((row: T): boolean => row.key === key)
  let recent = recentOffsets.get(rows)
  if (recent === undefined) {
    recent = new Map<string, number>()
    recentOffsets.set(rows, recent)
  }
  let index = recent.get(key)
  if (index === undefined) {
    index = rows.findIndex((row: T): boolean => row.key === key)
    if (recent.size >= 8) recent.clear()
    recent.set(key, index)
  }
  return index < 0 ? undefined : rows[index]
}

export async function prepareSyncEditIndex<T extends KeyedSyncRow>(rows: T[], budget: DeviceSyncSliceBudget): Promise<void> {
  if (rowOffsets.has(rows)) return
  const replay = takeReplayIndex(replayOffsets, rows)
  if (replay !== undefined) {
    rowOffsets.set(rows, replay)
    return
  }
  const offsets = new Map<string, number>()
  for (let i = 0; i < rows.length; i++) {
    const pause = budget.yieldIfNeeded()
    if (pause !== undefined) await pause
    offsets.set(rows[i].key, i)
  }
  rowOffsets.set(rows, offsets)
}

// A page turn usually replaces only a position and a recent record. Hold
// those edits separately so validation can fail without changing the source.
export class SyncEditRows<T extends KeyedSyncRow> {
  private readonly rows: T[]
  private readonly offsets: Map<string, number>
  private readonly edits: Map<string, T> = new Map<string, T>()
  private expanded?: Map<string, T>

  constructor(rows: T[]) {
    this.rows = rows
    let offsets = rowOffsets.get(rows)
    if (offsets === undefined) {
      offsets = new Map<string, number>()
      for (let i = 0; i < rows.length; i++) offsets.set(rows[i].key, i)
      rowOffsets.set(rows, offsets)
    }
    this.offsets = offsets
    // Older duplicate rows keep their first slot and last value on an edit.
    if (offsets.size !== rows.length) this.expand()
  }

  private expand(): Map<string, T> {
    if (this.expanded !== undefined) return this.expanded
    const ordered = new Map<string, T>()
    for (const row of this.rows) ordered.set(row.key, row)
    for (const row of this.edits.values()) ordered.set(row.key, row)
    this.expanded = ordered
    return ordered
  }

  get(key: string): T | undefined {
    if (this.expanded !== undefined) return this.expanded.get(key)
    const row = this.edits.get(key)
    if (row !== undefined) return row
    const index = this.offsets.get(key)
    return index === undefined ? undefined : this.rows[index]
  }

  set(row: T): void {
    if (this.expanded !== undefined) this.expanded.set(row.key, row)
    else this.edits.set(row.key, row)
  }

  delete(key: string): void {
    // Removing and re-adding an old key changes its position. Leave all
    // reordering and legacy duplicate comparisons to the general journal.
    if (this.expanded !== undefined || this.offsets.has(key)) this.expand().delete(key)
    else this.edits.delete(key)
  }

  finish(): T[] {
    if (this.expanded !== undefined) return Array.from(this.expanded.values())
    if (this.edits.size === 0) return this.rows
    const next = this.rows.slice()
    const changed: StateRowDelta[] = []
    const added: StateRowDelta[] = []
    for (const row of this.edits.values()) {
      const index = this.offsets.get(row.key)
      if (index === undefined) next.push(row)
      else next[index] = row
      // Larger batches use the normal budgeted comparison.
      if (this.edits.size > POINT_EDIT_LIMIT) continue
      if (index === undefined) added.push({ key: row.key, change: { value: row } })
      else if (!sameSyncStateValue(this.rows[index], row)) changed.push({ key: row.key, change: { value: row } })
    }
    if (next.length === this.rows.length) rowOffsets.set(next, this.offsets)
    if (this.edits.size > POINT_EDIT_LIMIT) return next
    if (changed.length === 0 && added.length === 0) return this.rows
    changed.sort((a: StateRowDelta, b: StateRowDelta): number => this.offsets.get(a.key)! - this.offsets.get(b.key)!)
    const results = rowChanges.get(this.rows) ?? new WeakMap<Object[], SyncStateDelta>()
    results.set(next, { rows: { keyField: 'key', changed: changed.concat(added), removed: [] } })
    rowChanges.set(this.rows, results)
    return next
  }
}

function keyFieldFor(field: string): string {
  if (field === 'facts' || field === 'baseline' || field === 'readingReceipts') return 'key'
  if (field === 'groups' || field === 'staged') return 'id'
  return ''
}

function indexedKey(key: string, counts: Map<string, number> | undefined): string {
  if (counts === undefined) return key
  const occurrence = counts.get(key) ?? 0
  counts.set(key, occurrence + 1)
  return occurrence + ':' + key
}

async function indexRows(rows: Object[], field: string, budget: DeviceSyncSliceBudget,
  occurrenceKeys: boolean = false): Promise<Map<string, Object> | undefined> {
  const result = new Map<string, Object>()
  const counts = occurrenceKeys ? new Map<string, number>() : undefined
  for (const row of rows) {
    const pause = budget.yieldIfNeeded()
    if (pause !== undefined) await pause
    const value = asRecord(row)[field]
    if (typeof value !== 'string') return undefined
    const key = indexedKey(value, counts)
    if (result.has(key)) return undefined
    result.set(key, row)
  }
  return result
}

async function rowsDelta(oldRows: Object[], nextRows: Object[], field: string, root: SyncLocalDocument,
  budget: DeviceSyncSliceBudget): Promise<SyncStateDelta | undefined> {
  const keyField = keyFieldFor(field)
  if (field === 'facts' || field === 'baseline') {
    const direct = rowChanges.get(oldRows)?.get(nextRows)
    if (direct !== undefined) return direct
  }
  let old = await indexRows(oldRows, keyField, budget)
  let next = await indexRows(nextRows, keyField, budget)
  const occurrenceKeys = field === 'baseline' && (old === undefined || next === undefined)
  // A legacy baseline can contain more than one row for the same identity.
  // Keep all occurrences and their order because callers can use either end.
  if (occurrenceKeys) {
    old = await indexRows(oldRows, keyField, budget, true)
    next = await indexRows(nextRows, keyField, budget, true)
  }
  if (old === undefined || next === undefined) return sameSyncStateValue(oldRows, nextRows) ? undefined : { value: nextRows }
  const changed: StateRowDelta[] = []
  const order = Array.from(next.keys())
  const removed: string[] = []
  const retained: string[] = []
  for (const key of old.keys()) {
    const pause = budget.yieldIfNeeded()
    if (pause !== undefined) await pause
    if (next.has(key)) retained.push(key)
    else removed.push(key)
  }
  const added: StateRowPlacement[] = []
  let retainedIndex = 0
  let reordered = false
  for (let index = 0; index < order.length; index++) {
    const pause = budget.yieldIfNeeded()
    if (pause !== undefined) await pause
    const key = order[index]
    const previous = old.get(key)
    const value = next.get(key)
    if (previous === undefined) added.push({ key, index })
    else if (retained[retainedIndex++] !== key) reordered = true
    const change: SyncStateDelta | undefined = keyField === 'id' ? await valueDelta(previous, value, 'group', root, budget) :
      (sameSyncStateValue(previous, value) ? undefined : { value })
    if (change !== undefined) changed.push({ key, change })
  }
  if (!reordered && changed.length === 0 && removed.length === 0) return undefined
  // Adding a new chapter to sorted facts must not write the keys of every
  // existing chapter. Record only insertion positions if old rows kept order.
  const insertions = !reordered && added.some((row: StateRowPlacement, index: number): boolean =>
    row.index !== retained.length + index) ? added : undefined
  let positions: number[] | undefined
  if (reordered) {
    const ordinals = new Map<string, number>()
    retained.forEach((key: string, index: number): void => { ordinals.set(key, index) })
    added.forEach((row: StateRowPlacement, index: number): void => { ordinals.set(row.key, retained.length + index) })
    positions = order.map((key: string): number => ordinals.get(key) as number)
  }
  return { rows: { keyField, occurrenceKeys: occurrenceKeys ? true : undefined, changed, removed, positions, insertions } }
}

// Keep the exact plan, including transformed values. When its value is
// already in the persisted connection, refer to that fact within this plan.
async function packApplications(intent: SyncCommitIntent, budget: DeviceSyncSliceBudget): Promise<StateIntentApplications[]> {
  const result: StateIntentApplications[] = []
  for (const entry of intent.applies) {
    const persisted = intent.connection.groups.find(group => group.id === entry.group)?.facts ?? []
    const facts = await readSyncRowBatches(persisted, budget) as SyncFact[]
    const indices = new Map<string, number>()
    for (let index = 0; index < facts.length; index++) {
      const pause = budget.yieldIfNeeded()
      if (pause !== undefined) await pause
      indices.set(facts[index].key, index)
    }
    const changes: StateAppliedValue[] = []
    for (const change of entry.changes) {
      const pause = budget.yieldIfNeeded()
      if (pause !== undefined) await pause
      const index = indices.get(change.key)
      if (index === undefined) changes.push(change)
      else if (change.value === '') changes.push(-(index + 1))
      else changes.push(facts[index].values[0]?.value === change.value ? index : change)
    }
    result.push({ group: entry.group, changes })
  }
  return result
}

function unpackApplications(applications: StateIntentApplications[], connection: SyncSavedConnection): SyncStoredApplyGroup[] {
  return applications.map((entry: StateIntentApplications): SyncStoredApplyGroup => {
    const facts = readSyncRows(connection.groups.find(group => group.id === entry.group)?.facts ?? []) as SyncFact[]
    const changes = entry.changes.map((change: StateAppliedValue): SyncLocalValue => {
      if (typeof change !== 'number') return change
      // A negative reference encodes a deletion while keeping the key.
      const fact = facts[change < 0 ? -change - 1 : change]
      const value = change < 0 ? '' : fact?.values[0]?.value
      if (fact === undefined || value === undefined) throw new Error('sync_local_state_invalid')
      return { key: fact.key, value }
    })
    return { group: entry.group, changes }
  })
}

// Pending operations are ordered and may repeat a key many times. Use the
// existing occurrence-key journal only for a proven append, so older readers
// replay the identical queue. Acknowledgements and replacements use the full
// array as before.
async function pendingAppendDelta(previous: Object[], next: Object[],
  budget: DeviceSyncSliceBudget): Promise<SyncStateDelta | undefined> {
  const added = next.length - previous.length
  if (previous.length < POINT_EDIT_LIMIT || added < 1 || added > POINT_EDIT_LIMIT) return undefined
  const counts = new Map<string, number>()
  for (let i = previous.length; i < next.length; i++) {
    const key = asRecord(next[i]).key
    if (typeof key !== 'string') return undefined
    counts.set(key, 0)
  }
  for (let i = 0; i < previous.length; i++) {
    if (i % POINT_EDIT_LIMIT === 0) {
      const pause = budget.yieldIfNeeded()
      if (pause !== undefined) await pause
    }
    if (previous[i] !== next[i]) return undefined
    const key = asRecord(previous[i]).key
    if (typeof key !== 'string') return undefined
    const count = counts.get(key)
    if (count !== undefined) counts.set(key, count + 1)
  }
  const changed: StateRowDelta[] = []
  for (let i = previous.length; i < next.length; i++) {
    const value = next[i]
    changed.push({ key: indexedKey(asRecord(value).key as string, counts), change: { value } })
  }
  return { rows: { keyField: 'key', occurrenceKeys: true, changed, removed: [] } }
}

async function valueDelta(previous: Object | undefined, next: Object | undefined, field: string,
  root: SyncLocalDocument, budget: DeviceSyncSliceBudget): Promise<SyncStateDelta | undefined> {
  if (previous === next) return undefined
  if (next === undefined) return { remove: true }
  let from: StateBase | undefined
  // A plan's recovery connection usually describes the same data as the
  // active connection. Persist the differences while keeping both snapshots.
  if (field === 'connection' && previous === undefined && sameSpace(root.active, next)) from = 'active'
  if (field === 'staged' && previous === undefined && root.active !== undefined) from = 'active-groups'
  if (field === 'active' && root.intent !== undefined && sameSpace(root.intent.connection, next) &&
    root.intent.connection.manifestHash === asRecord(next).manifestHash &&
    root.active?.manifestHash !== root.intent.connection.manifestHash &&
    !keepsActiveGroups(root.active, next)) from = 'intent-connection'
  if (from !== undefined) previous = baseValue(root, from)
  if (field === 'pending' && Array.isArray(previous) && Array.isArray(next)) {
    const append = await pendingAppendDelta(previous as Object[], next as Object[], budget)
    if (append !== undefined) return append
  }
  let change: SyncStateDelta | undefined
  if (Array.isArray(previous) && Array.isArray(next) && keyFieldFor(field) !== '') {
    if (previous !== next) {
      const before = await readSyncRowBatches(previous as Object[], budget)
      const after = await readSyncRowBatches(next as Object[], budget)
      change = await rowsDelta(before, after, field, root, budget)
    }
  } else if (field === 'root' || field === 'active' || field === 'intent' || field === 'connection' || field === 'group') {
    const current = asRecord(previous), desired = asRecord(next)
    const fields: Record<string, SyncStateDelta> = {}
    const keys = new Set<string>(Object.keys(current).concat(Object.keys(desired)))
    let applications: StateIntentApplications[] | undefined
    for (const key of keys) {
      if (field === 'intent' && key === 'applies' && Array.isArray(desired[key])) {
        if (current[key] !== desired[key] && !sameSyncStateValue(current[key], desired[key])) {
          applications = await packApplications(next as SyncCommitIntent, budget)
        }
        continue
      }
      const part = await valueDelta(current[key], desired[key], key, root, budget)
      if (part !== undefined) fields[key] = part
    }
    if (previous === undefined || Object.keys(fields).length > 0 || applications !== undefined) {
      change = { fields, applications }
    }
  } else if (!sameSyncStateValue(previous, next)) {
    change = { value: next }
  }
  if (from !== undefined) {
    if (change === undefined) return { from }
    change.from = from
  }
  return change
}

export function createSyncStateDelta(previous: SyncLocalDocument, next: SyncLocalDocument,
  budget: DeviceSyncSliceBudget): Promise<SyncStateDelta | undefined> {
  return valueDelta(previous, next, 'root', previous, budget)
}

function rowOrder(values: Map<string, Object>, edits: StateRowsDelta): string[] {
  if (edits.order !== undefined) return edits.order
  const natural = Array.from(values.keys())
  if (edits.positions !== undefined) {
    return edits.positions.map((index: number): string => natural[index])
  }
  const insertions = edits.insertions
  if (insertions === undefined) return natural
  const added = new Set<string>(insertions.map((entry: StateRowPlacement): string => entry.key))
  const retained = natural.filter((key: string): boolean => !added.has(key))
  const order: string[] = []
  let insertion = 0
  let previous = 0
  for (let index = 0; index < values.size; index++) {
    if (insertions[insertion]?.index === index) order.push(insertions[insertion++].key)
    else order.push(retained[previous++])
  }
  if (insertion !== insertions.length || previous !== retained.length) throw new Error('sync_local_state_invalid')
  return order
}

function replayPointEdits(previous: Object[], edits: StateRowsDelta): Object[] | undefined {
  if (edits.keyField !== 'key' || edits.removed.length > 0 || edits.insertions !== undefined ||
    edits.positions !== undefined || edits.order !== undefined || edits.changed.length > POINT_EDIT_LIMIT) return undefined
  const cache = edits.occurrenceKeys ? replayCounts : replayOffsets
  let index = takeReplayIndex(cache, previous)
  if (index === undefined) {
    index = new Map<string, number>()
    for (let i = 0; i < previous.length; i++) {
      const key = asRecord(previous[i]).key
      if (typeof key !== 'string') return undefined
      if (edits.occurrenceKeys) index.set(key, (index.get(key) ?? 0) + 1)
      else index.set(key, i)
    }
    if (!edits.occurrenceKeys && index.size !== previous.length) return undefined
  }
  const next = previous.slice()
  for (const entry of edits.changed) {
    const value = entry.change.value
    if (value === undefined || entry.change.remove) return undefined
    const key = asRecord(value).key
    if (typeof key !== 'string') return undefined
    if (edits.occurrenceKeys) {
      // Only an exact suffix can bypass general duplicate-row replay.
      if (indexedKey(key, index) !== entry.key) return undefined
      next.push(value)
    } else {
      if (key !== entry.key) return undefined
      const offset = index.get(key)
      if (offset === undefined) {
        index.set(key, next.length)
        next.push(value)
      } else next[offset] = value
    }
  }
  cache.set(next, index)
  return next
}

function applyRows(previous: Object[], edits: StateRowsDelta, root: SyncLocalDocument): Object[] {
  const direct = replayPointEdits(previous, edits)
  if (direct !== undefined) return direct
  const values = new Map<string, Object>()
  const counts = edits.occurrenceKeys ? new Map<string, number>() : undefined
  for (const row of previous) {
    values.set(indexedKey(asRecord(row)[edits.keyField] as string, counts), row)
  }
  for (const key of edits.removed) values.delete(key)
  for (const entry of edits.changed) {
    const row = applyValue(values.get(entry.key), entry.change, root)
    const key = edits.occurrenceKeys ? entry.key.slice(entry.key.indexOf(':') + 1) : entry.key
    if (row === undefined || asRecord(row)[edits.keyField] !== key) throw new Error('sync_local_state_invalid')
    values.set(entry.key, row)
  }
  const order = rowOrder(values, edits)
  if (order.length !== values.size ||
    ((edits.order !== undefined || edits.positions !== undefined) && new Set<string>(order).size !== values.size)) {
    throw new Error('sync_local_state_invalid')
  }
  return order.map((key: string): Object => {
    const row = values.get(key)
    if (row === undefined) throw new Error('sync_local_state_invalid')
    return row
  })
}

function applyValue(previous: Object | undefined, change: SyncStateDelta, root: SyncLocalDocument): Object | undefined {
  if (change.from !== undefined) previous = baseValue(root, change.from)
  if (change.remove) return undefined
  if (change.value !== undefined) return change.value
  if (change.rows !== undefined) {
    if (!Array.isArray(previous)) throw new Error('sync_local_state_invalid')
    const edits = change.rows
    const rows = previous as Object[]
    if (!isDeferredSyncRows(rows)) return applyRows(rows, edits, root)
    return deferSyncRows((): Object[] => applyRows(readSyncRows(rows), edits, root),
      async (budget: DeviceSyncSliceBudget): Promise<Object[]> => {
        const base = await readSyncRowBatches(rows, budget)
        const pause = budget.yieldIfNeeded()
        if (pause !== undefined) await pause
        const available = budget.beforePayload()
        if (available !== undefined) await available
        const started = syncMetricUptime()
        const result = applyRows(base, edits, root)
        budget.measurePayload(started)
        return result
      })
  }
  if (change.fields !== undefined) {
    const current = asRecord(previous), result: StateRecord = {}
    const fields = change.fields
    for (const key of new Set<string>(Object.keys(current).concat(Object.keys(fields)))) {
      const value = fields[key] === undefined ? current[key] : applyValue(current[key], fields[key], root)
      if (value !== undefined) result[key] = value
    }
    if (change.applications !== undefined) {
      const applications = change.applications
      const connection = result.connection as SyncSavedConnection
      result.applies = connection.groups.some(group => isDeferredSyncRows(group.facts)) ?
        deferSyncRows((): Object[] => unpackApplications(applications, connection),
          async (budget: DeviceSyncSliceBudget): Promise<Object[]> => {
            for (const group of connection.groups) await readSyncRowBatches(group.facts, budget)
            const available = budget.beforePayload()
            if (available !== undefined) await available
            const started = syncMetricUptime()
            const unpacked = unpackApplications(applications, connection)
            budget.measurePayload(started)
            return unpacked
          }) : unpackApplications(applications, connection)
    }
    return result
  }
  return previous
}

export function applySyncStateDelta(previous: SyncLocalDocument, change: SyncStateDelta): SyncLocalDocument {
  return applyValue(previous, change, previous) as SyncLocalDocument
}
