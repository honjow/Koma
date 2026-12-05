import { fileIo as fs } from '@kit.CoreFileKit'
import { asset } from '@kit.AssetStoreKit'
import { BusinessError } from '@kit.BasicServicesKit'
import { taskpool, util } from '@kit.ArkTS'
import { hiTraceMeter } from '@kit.PerformanceAnalysisKit'
import { writeAppTextFile } from '../model/AppFileTextPersistence'
import { isSyncReplica, SyncEditKind, SyncFact, SyncGroup, SyncVersion } from './DeviceSyncFacts'
import { canonicalSyncDirectory, SyncConnectionDraft } from './DeviceSyncWebDav'
import { syncUtf8 } from './DeviceSyncWire'
import { DeviceSyncSliceBudget, syncMetricUptime } from './DeviceSyncMetrics'
import { SyncReadingActionCapture, SyncReadingCapture } from './DeviceSyncSignals'

export interface SyncLocalValue {
  key: string
  value: string
}

export interface SyncLocalSnapshot {
  values: SyncLocalValue[]
  revision: string
  skipped: number
  // Shelf deletions must be proved against the same rows as this snapshot.
  removedShelfKeys?: string[]
  readingOutsideScope?: number
  // Covers can only land on an existing or newly applied history entry.
  readingHistoryKeys?: string[]
  protectedKeys?: string[]
  // Fixed host settings keep their actual local value when their shared record
  // is deleted. This does not protect normal edits or an explicit re-upload.
  retainedDeletionKeys?: string[]
  defaultKeys?: string[]
  unsetKeys?: string[]
  restoreEdits?: SyncRestoreEdit[]
  labels?: Record<string, string>
}

export interface SyncRestoreEdit {
  key: string
  value: string
  kind: SyncEditKind
  observed?: SyncVersion[]
  bundle?: string
  followUp?: string
  label?: string
}

export interface SyncReadingReceipt {
  key: string
  id: string
  version?: SyncVersion
}

export interface SyncReadingRestoreCandidate {
  space: string
  positions: SyncReadingCapture[]
  actions: SyncReadingActionCapture[]
}

export interface SyncBlockedReading {
  title: string
  capture: SyncReadingCapture
}

export interface SyncPendingEdit {
  key: string
  version: SyncVersion
}

export interface SyncGroupState {
  id: SyncGroup
  facts: SyncFact[]
  baseline: SyncLocalValue[]
  pending: SyncPendingEdit[]
  deferred?: string[]
  deferredRoots?: string[]
}

export interface SyncSavedConnection {
  credential: string
  endpointIdentity: string
  space: string
  revision: number
  manifestHash: string
  frontier?: string[]
  selected: SyncGroup[]
  automatic: boolean
  // WebDAV service state, never an application-wide switch for future providers.
  enabled?: boolean
  reviewRequired: boolean
  requiresExplicitReview?: boolean
  restoreReview?: boolean
  lastSuccess: number
  lastError: string
  groups: SyncGroupState[]
}

// Configuration is durable before any space or data merge is authorized. Do
// not manufacture a SyncSavedConnection with a fake space/frontier for a form.
export interface SyncSavedConfiguration {
  credential: string
  endpointIdentity: string
  selected: SyncGroup[]
  automatic: boolean
  enabled: boolean
}

export interface SyncStoredApplyGroup {
  group: SyncGroup
  changes: SyncLocalValue[]
}

export interface SyncCommitIntent {
  connection: SyncSavedConnection
  expected: string
  shared?: boolean
  sent: boolean
  detached?: boolean
  groupRevisions: SyncOwnerRevision[]
  applies: SyncStoredApplyGroup[]
  commit?: string
  commitBody?: string
  writtenDatasets?: string[]
  // Local observations before remote merge, for safe re-planning after an
  // interrupted publication. Older persisted intents may not have this field.
  staged?: SyncGroupState[]
}

export const DATABASE_READING_REVISION_PREFIX = 'reading-rdb:'

export interface SyncOwnerRevision {
  group: SyncGroup
  revision: string
}

export interface SyncProbeRecord {
  credential: string
  id: string
  collection?: number
  includesHead?: boolean
}

// Local observations from a publication that never reached its send boundary.
// They are not a remote receipt and must not activate a connection.
export interface SyncStagedRecovery {
  endpointIdentity: string
  space: string
  groups: SyncGroupState[]
}

export interface SyncLocalDocument {
  schema: number
  replica: string
  publicationWriter?: string
  counter: number
  // Shared service policy on this device. Connection selections are kept in
  // old receipts so in-flight and pre-upgrade publications can be recovered.
  syncContents?: SyncGroup[]
  active?: SyncSavedConnection
  pendingConfiguration?: SyncSavedConfiguration
  intent?: SyncCommitIntent
  stagedRecovery?: SyncStagedRecovery[]
  // Sent v4 attempts being replaced; their identity must survive restart until
  // a later head from the same writer is durable.
  replanIntents?: SyncCommitIntent[]
  archivePending?: SyncArchivePending[]
  archiveSeen?: SyncArchiveSeen[]
  localReceipt?: string
  probes: SyncProbeRecord[]
  archives?: SyncSavedConnection[]
  archivedIntents?: SyncCommitIntent[]
  retiredCredentials?: string[]
  readingReceipts?: SyncReadingReceipt[]
  readingRestoreCandidates?: SyncReadingRestoreCandidate[]
  blockedReadings?: SyncBlockedReading[]
}

export interface SyncArchivePending {
  endpointIdentity: string
  space: string
  path: string
  startedAt: number
  checks?: number
  nextCheckAt?: number
  awaitingListing?: boolean
}

export interface SyncArchiveSeen {
  endpointIdentity: string
  space: string
  kind: string
}

export interface SyncPreparedReceipt {
  check: () => void
  publish: () => void
  dispose: () => Promise<void>
}

export function copySyncConnection(value: SyncSavedConnection): SyncSavedConnection {
  return { credential: value.credential, endpointIdentity: value.endpointIdentity, space: value.space, revision: value.revision,
    manifestHash: value.manifestHash, frontier: value.frontier?.slice(), selected: value.selected.slice(), automatic: value.automatic,
    enabled: value.enabled,
    reviewRequired: value.reviewRequired, requiresExplicitReview: value.requiresExplicitReview,
    restoreReview: value.restoreReview, lastSuccess: value.lastSuccess, lastError: value.lastError,
    groups: value.groups.slice() }
}

interface SyncStorageReadingDelta {
  space: string
  counter: number
  facts: SyncFact[]
  baseline: SyncLocalValue[]
  removedBaseline: string[]
  pending: SyncPendingEdit[]
  receipt: SyncReadingReceipt
}

function readingDelta(before: SyncLocalDocument, after: SyncLocalDocument): SyncStorageReadingDelta | undefined {
  const active = after.active
  const previous = before.active?.groups.find((row: SyncGroupState): boolean => row.id === 'reading')
  const next = active?.groups.find((row: SyncGroupState): boolean => row.id === 'reading')
  const receipt = after.readingReceipts?.[after.readingReceipts.length - 1]
  if (active === undefined || previous === undefined || next === undefined || receipt === undefined) return undefined
  const pending = next.pending.slice(previous.pending.length)
  const edited = new Set<string>(pending.map((row: SyncPendingEdit): string => row.key))
  const baseline = next.baseline.filter((row: SyncLocalValue): boolean => edited.has(row.key))
  const retained = new Set<string>(baseline.map((row: SyncLocalValue): string => row.key))
  return {
    space: active.space, counter: after.counter, pending, baseline, receipt,
    facts: next.facts.filter((row: SyncFact): boolean => edited.has(row.key)),
    removedBaseline: Array.from(edited).filter((key: string): boolean => !retained.has(key)),
  }
}

const SYNC_STATE_BATCH_ROWS = 64
const SYNC_STATE_RECORD_FIELDS = new Set<string>(['active', 'intent', 'connection'])
const SYNC_STATE_RECORD_LISTS = new Set<string>([
  'groups', 'archives', 'archivedIntents', 'replanIntents', 'stagedRecovery', 'staged', 'applies',
])

/** Keep the ordinary JSON document and its property/row order. Split only its
 * known containers so facts and retained intents cannot block one UI turn. */
class SyncStateJson {
  readonly parts: string[] = []
  private readonly budget: DeviceSyncSliceBudget

  constructor(budget: DeviceSyncSliceBudget) {
    this.budget = budget
  }

  async writeRecord(record: Object): Promise<void> {
    const fields = record as Record<string, Object | undefined>
    this.parts.push('{')
    let separator = ''
    for (const name of Object.keys(fields)) {
      const value = fields[name]
      if (value === undefined) continue
      const pause = this.budget.yieldIfNeeded()
      if (pause !== undefined) await pause
      this.parts.push(separator, JSON.stringify(name), ':')
      separator = ','
      if (Array.isArray(value)) {
        await this.writeArray(value, SYNC_STATE_RECORD_LISTS.has(name))
      } else if (value !== null && typeof value === 'object' && SYNC_STATE_RECORD_FIELDS.has(name)) {
        await this.writeRecord(value)
      } else {
        this.parts.push(JSON.stringify(value))
      }
    }
    this.parts.push('}')
  }

  private async writeArray(rows: Object[], nested: boolean): Promise<void> {
    this.parts.push('[')
    const step = nested ? 1 : SYNC_STATE_BATCH_ROWS
    for (let start = 0; start < rows.length; start += step) {
      const pause = this.budget.yieldIfNeeded()
      if (pause !== undefined) await pause
      if (start > 0) this.parts.push(',')
      const item = rows[start]
      if (nested && item !== null && typeof item === 'object' && !Array.isArray(item)) {
        await this.writeRecord(item)
      } else {
        const part = JSON.stringify(rows.slice(start, start + step))
        this.parts.push(part.slice(1, -1))
      }
    }
    this.parts.push(']')
  }
}

@Concurrent
function stageSyncState(path: string, parts: string[]): string {
  try {
    writeAppTextFile(path, parts.join(''))
    return ''
  } catch (error) {
    return (error as Error).message || 'sync_local_state_write_failed'
  }
}

/** A reading receipt is derived from the same committed base as its sync facts. */
@Concurrent
function stageReadingDelta(path: string, basePath: string, delta: SyncStorageReadingDelta): boolean {
  let state: SyncLocalDocument
  try {
    if (!fs.accessSync(basePath)) return false
    state = JSON.parse(fs.readTextSync(basePath, { encoding: 'utf-8' })) as SyncLocalDocument
  } catch (_error) {
    return false
  }
  const active = state?.active
  if (state?.schema !== 1 || active === undefined || active.space !== delta.space || !Array.isArray(active.groups)) {
    return false
  }
  if (delta.pending.length > 0) {
    const group = active.groups.find((row: SyncGroupState): boolean => row.id === 'reading')
    if (group === undefined || state.counter + 1 !== delta.counter ||
      !Array.isArray(group.facts) || !Array.isArray(group.baseline) || !Array.isArray(group.pending)) return false
    const facts = new Map<string, SyncFact>()
    group.facts.forEach((row: SyncFact): void => { facts.set(row.key, row) })
    delta.facts.forEach((row: SyncFact): void => { facts.set(row.key, row) })
    const baseline = new Map<string, SyncLocalValue>()
    group.baseline.forEach((row: SyncLocalValue): void => { baseline.set(row.key, row) })
    delta.baseline.forEach((row: SyncLocalValue): void => { baseline.set(row.key, row) })
    delta.removedBaseline.forEach((key: string): void => { baseline.delete(key) })
    group.facts = Array.from(facts.values())
    group.baseline = Array.from(baseline.values())
    group.pending = group.pending.concat(delta.pending)
    active.groups = active.groups.filter((row: SyncGroupState): boolean => row.id !== 'reading').concat(group)
    state.counter = delta.counter
  } else if (state.counter !== delta.counter) return false
  if (state.readingReceipts !== undefined && !Array.isArray(state.readingReceipts)) return false
  state.readingReceipts = (state.readingReceipts ?? []).filter((row: SyncReadingReceipt): boolean =>
    row.key !== delta.receipt.key).concat(delta.receipt)
  writeAppTextFile(path, JSON.stringify(state))
  return true
}

export class DeviceSyncStorage {
  private readonly path: string
  private current?: SyncLocalDocument
  private backgroundWrite: Promise<void> = Promise.resolve()
  private receiptPreparing = false

  constructor(filesDir: string, cloud: boolean = false) {
    this.path = filesDir + (cloud ? '/huawei-sync-state.v1.json' : '/device-sync-state.v1.json')
  }

  load(): SyncLocalDocument {
    if (this.current !== undefined) return this.current
    if (!fs.accessSync(this.path)) {
      const created: SyncLocalDocument = { schema: 1, replica: util.generateRandomUUID(), counter: 0, probes: [] }
      this.current = created
      return created
    }
    const loaded = JSON.parse(fs.readTextSync(this.path, { encoding: 'utf-8' })) as SyncLocalDocument
    if (!loaded || loaded.schema !== 1 || !isSyncReplica(loaded.replica) ||
      !Number.isSafeInteger(loaded.counter) || loaded.counter < 0 || !Array.isArray(loaded.probes) ||
      (loaded.syncContents !== undefined && !Array.isArray(loaded.syncContents))) {
      throw new Error('sync_local_state_invalid')
    }
    this.current = loaded
    return loaded
  }

  update(change: (state: SyncLocalDocument) => void): void {
    const state = this.copy(this.load())
    change(state)
    this.save(state)
  }

  /** Publish lightweight control/sync state updates immediately in memory while
   * deferring full-document JSON encoding and atomic disk replacement off the UI thread. */
  updateDeferred(change: (state: SyncLocalDocument) => void): void {
    const state = this.copy(this.load())
    change(state)
    this.current = state
    const write = this.backgroundWrite.then((): Promise<void> => this.flushDeferredTarget(state))
    this.backgroundWrite = write.catch((): void => {})
  }

  private async flushDeferredTarget(target: SyncLocalDocument): Promise<void> {
    if (this.current !== target) return
    const stagedPath = this.path + '.background'
    try {
      if (!(await this.stageDocument(stagedPath, target, target, (): void => {}))) return
      if (this.current !== target) return
      fs.renameSync(stagedPath, this.path)
    } finally {
      await this.discardStage(stagedPath)
    }
  }

  /** Prepare the receipt before the owner enters its synchronous file phase.
   * Only publishing it after the owner writes can authorize journal recovery. */
  async prepareReceipt(change: (state: SyncLocalDocument) => void,
    guard: () => void): Promise<SyncPreparedReceipt> {
    if (this.receiptPreparing) throw new Error('sync_local_busy')
    this.receiptPreparing = true
    const path = this.path + '.receipt'
    let open = true
    let published = false
    const dispose = async (): Promise<void> => {
      if (!open) return
      open = false
      try {
        if (!published) await this.discardStage(path)
      } finally {
        this.receiptPreparing = false
      }
    }
    const started = syncMetricUptime()
    try {
      guard()
      const original = this.load()
      const next = this.copy(original)
      change(next)
      if (!(await this.stageDocument(path, original, next, guard))) throw new Error('sync_local_changed')
      const check = (): void => {
        guard()
        if (!open || published || this.current !== original) throw new Error('sync_local_changed')
      }
      hiTraceMeter.traceByValue('KomaDeviceSyncReceiptPrepareMs', syncMetricUptime() - started)
      const receipt: SyncPreparedReceipt = {
        check, dispose,
        publish: (): void => {
          const commitStarted = syncMetricUptime()
          check()
          fs.renameSync(path, this.path)
          this.current = next
          published = true
          hiTraceMeter.traceByValue('KomaDeviceSyncReceiptSaveMs', syncMetricUptime() - commitStarted)
        },
      }
      return receipt
    } catch (error) {
      await dispose()
      throw error as Error
    }
  }

  /** Stage a complete file off the UI thread. Only the current state may replace the durable cursor. */
  updateInBackground(change: (state: SyncLocalDocument) => boolean | Promise<boolean>, guard: () => void,
    readingReceipt: boolean = false): Promise<void> {
    const write = this.backgroundWrite.then((): Promise<void> => this.stageUpdate(change, guard, readingReceipt))
    this.backgroundWrite = write.catch((): void => {})
    return write
  }

  private async stageUpdate(change: (state: SyncLocalDocument) => boolean | Promise<boolean>, guard: () => void,
    readingReceipt: boolean): Promise<void> {
    const stagedPath = this.path + '.background'
    try {
      for (let attempt = 0; attempt < 6; attempt++) {
        guard()
        const original = this.load()
        const next = this.copy(original)
        const result = change(next)
        if (typeof result === 'boolean') {
          if (!result) return
        } else {
          const changed = await result
          guard()
          // An intervening local edit can invalidate the worker's input.
          if (this.current !== original) continue
          if (!changed) return
        }
        const delta = readingReceipt ? readingDelta(original, next) : undefined
        let prepared = false
        if (delta !== undefined) {
          prepared = await taskpool.execute(stageReadingDelta, stagedPath, this.path, delta) === true
          guard()
          if (this.current !== original) continue
        }
        if (!prepared && !(await this.stageDocument(stagedPath, original, next, guard))) continue
        guard()
        if (this.current !== original) continue
        // A synchronous rename is the short commit boundary. A normal local
        // write can win while staging but cannot interleave with this switch.
        fs.renameSync(stagedPath, this.path)
        this.current = next
        return
      }
      throw new Error('sync_local_changed')
    } finally {
      await this.discardStage(stagedPath)
    }
  }

  private async stageDocument(path: string, original: SyncLocalDocument, next: SyncLocalDocument,
    guard: () => void): Promise<boolean> {
    const budget = new DeviceSyncSliceBudget(guard)
    const body = new SyncStateJson(budget)
    await body.writeRecord(next)
    guard()
    if (this.current !== original) return false
    hiTraceMeter.traceByValue('KomaDeviceSyncStateEncodeChars',
      body.parts.reduce((count: number, part: string): number => count + part.length, 0))
    hiTraceMeter.traceByValue('KomaDeviceSyncStateEncodeSliceMs', budget.peak())
    if (budget.motionYields > 0) hiTraceMeter.traceByValue('KomaDeviceSyncStateEncodeMotionYields', budget.motionYields)
    hiTraceMeter.traceByValue('KomaDeviceSyncStateEncodeMs', syncMetricUptime() - budget.started)
    const error = await taskpool.execute(stageSyncState, path, body.parts) as string
    if (error.length > 0) throw new Error(error)
    guard()
    return this.current === original
  }

  private async discardStage(path: string): Promise<void> {
    try { await fs.unlink(path) } catch (_error) {}
  }

  private copy(current: SyncLocalDocument): SyncLocalDocument {
    return { schema: current.schema, replica: current.replica,
      publicationWriter: current.publicationWriter, counter: current.counter,
      syncContents: current.syncContents?.slice(),
      active: current.active === undefined ? undefined : copySyncConnection(current.active),
      pendingConfiguration: current.pendingConfiguration === undefined ? undefined : {
        credential: current.pendingConfiguration.credential, endpointIdentity: current.pendingConfiguration.endpointIdentity,
        selected: current.pendingConfiguration.selected.slice(), automatic: current.pendingConfiguration.automatic,
        enabled: current.pendingConfiguration.enabled },
      intent: current.intent, stagedRecovery: current.stagedRecovery?.slice(), replanIntents: current.replanIntents?.slice(),
      archivePending: current.archivePending?.map((row: SyncArchivePending): SyncArchivePending => ({
        endpointIdentity: row.endpointIdentity, space: row.space, path: row.path, startedAt: row.startedAt,
        checks: row.checks, nextCheckAt: row.nextCheckAt, awaitingListing: row.awaitingListing })),
      archiveSeen: current.archiveSeen?.map((row: SyncArchiveSeen): SyncArchiveSeen => ({
        endpointIdentity: row.endpointIdentity, space: row.space, kind: row.kind })),
      probes: current.probes.slice(), localReceipt: current.localReceipt,
      archives: current.archives?.slice(), archivedIntents: current.archivedIntents?.slice(),
      retiredCredentials: current.retiredCredentials?.slice(), readingReceipts: current.readingReceipts?.slice(),
      readingRestoreCandidates: current.readingRestoreCandidates?.slice(), blockedReadings: current.blockedReadings?.slice() }
  }

  save(value: SyncLocalDocument): void {
    writeAppTextFile(this.path, JSON.stringify(value))
    this.current = value
  }
}

function credentialQuery(ref: string): asset.AssetMap {
  if (!isSyncReplica(ref)) throw new Error('sync_invalid_credential')
  const query: asset.AssetMap = new Map()
  query.set(asset.Tag.ALIAS, syncUtf8('koma.device-sync.v1.' + ref))
  return query
}

export function checkedSyncDraft(draft: SyncConnectionDraft): SyncConnectionDraft {
  const directory = canonicalSyncDirectory(draft.directory)
  const username = draft.username.trim()
  if (username.includes(':') || /[\r\n\u0000]/.test(username) || (username.length === 0 && draft.password.length > 0)) {
    throw new Error('sync_invalid_username')
  }
  const result: SyncConnectionDraft = { directory, username, password: draft.password }
  if (syncUtf8(JSON.stringify(result)).byteLength > 1024) throw new Error('sync_credentials_too_long')
  return result
}

export async function writeSyncCredential(ref: string, draft: SyncConnectionDraft): Promise<void> {
  const payload = syncUtf8(JSON.stringify(checkedSyncDraft(draft)))
  const query = credentialQuery(ref)
  query.set(asset.Tag.SECRET, payload)
  query.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED)
  query.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE)
  try {
    await asset.add(query)
  } catch (_error) {
    throw new Error('sync_credential_write_failed')
  }
}

export async function readSyncCredential(ref: string): Promise<SyncConnectionDraft> {
  try {
    const query = credentialQuery(ref)
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL)
    query.set(asset.Tag.RETURN_LIMIT, 1)
    const rows = await asset.query(query)
    const payload = rows[0]?.get(asset.Tag.SECRET) as Uint8Array | undefined
    if (payload === undefined) throw new Error('sync_credential_missing')
    const json = util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(payload)
    return checkedSyncDraft(JSON.parse(json) as SyncConnectionDraft)
  } catch (_error) {
    throw new Error('sync_credential_read_failed')
  }
}

export async function clearSyncCredential(ref: string): Promise<void> {
  try {
    await asset.remove(credentialQuery(ref))
  } catch (error) {
    if ((error as BusinessError).code !== 24000002) throw new Error('sync_credential_remove_failed')
  }
}
