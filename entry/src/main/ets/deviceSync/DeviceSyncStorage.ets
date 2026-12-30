import { fileIo as fs } from '@kit.CoreFileKit'
import { asset } from '@kit.AssetStoreKit'
import { BusinessError } from '@kit.BasicServicesKit'
import { taskpool, util } from '@kit.ArkTS'
import { hiTraceMeter } from '@kit.PerformanceAnalysisKit'
import syncCheckpoint, { SyncCheckpointOutline } from 'libkoma_sync_checkpoint.so'
import { writeAppTextFile, writeAppTextParts } from '../model/AppFileTextPersistence'
import { isSyncReplica, SyncEditKind, SyncFact, SyncGroup, SyncVersion } from './DeviceSyncFacts'
import { canonicalSyncDirectory, SyncConnectionDraft } from './DeviceSyncWebDav'
import type { BackupUndo } from '../model/BackupUndo'
import { syncDigest, syncUtf8 } from './DeviceSyncWire'
import { DeviceSyncSliceBudget, syncMetricUptime } from './DeviceSyncMetrics'
import { SyncReadingActionCapture, SyncReadingCapture } from './DeviceSyncSignals'
import { applySyncStateDelta, createSyncStateDelta, SyncStateDelta } from './DeviceSyncStateDelta'
import { deferCheckpointRows, encodedSyncRows, isDeferredSyncRows, readSyncRowBatches, readSyncRows,
  SyncCheckpointPayload } from './DeviceSyncDeferredRows'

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
  // A captured page has no owner apply. Fence recovery against a newer set
  // of local edits before replacing any of its receipt groups.
  pageDeltaCounter?: number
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
  // A cloud-only success receipt belongs to exactly one full configuration.
  cloudReceiptGeneration?: string
  publicationWriter?: string
  counter: number
  // Shared service policy on this device. Connection selections are kept in
  // old receipts so in-flight and pre-upgrade publications can be recovered.
  syncContents?: SyncGroup[]
  footprintSelectionKnown?: boolean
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
  // Archived headers stay live. Read their groups through syncArchiveGroups.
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
// Replaying records is bounded independently of the size of the original library.
const SYNC_STATE_JOURNAL_RECORDS = 64
const SYNC_STATE_JOURNAL_CHARS = 2 * 1024 * 1024
const SYNC_STATE_DELTA_CHARS = 256 * 1024

interface SyncStateCheckpoint extends SyncLocalDocument {
  journalGeneration?: string
}

// Old connections are a recovery source. Keep their headers searchable on the
// live state and keep the group JSON opaque until someone selects that archive.
// Both the checkpoint and the journal still store the original groups array.
const archivedGroupBodies: WeakMap<Object, string | (() => Promise<string>)> =
  new WeakMap<Object, string | (() => Promise<string>)>()

interface StoredSyncCheckpointOutline extends SyncCheckpointOutline {
  schema: number
  identity: string
  tail: string
}

const SYNC_CHECKPOINT_OUTLINE_SCHEMA = 1
const SYNC_CHECKPOINT_TAIL_BYTES = 128

function isSyncLocalDocument(loaded: SyncLocalDocument): boolean {
  return !!loaded && loaded.schema === 1 && isSyncReplica(loaded.replica) &&
    Number.isSafeInteger(loaded.counter) && loaded.counter >= 0 && Array.isArray(loaded.probes) &&
    (loaded.syncContents === undefined || Array.isArray(loaded.syncContents))
}

@Concurrent
function readCheckpointOutline(fd: number): SyncCheckpointOutline | undefined {
  return syncCheckpoint.checkpointOutline(fd)
}

@Concurrent
function parseCompatibilityCheckpoint(raw: string): SyncStateCheckpoint {
  return JSON.parse(raw) as SyncStateCheckpoint
}

function checkpointPayload(fd: number): SyncCheckpointPayload {
  return {
    read: (start: number, end: number): string => {
      const text = syncCheckpoint.readCheckpointRange(fd, start, end - start)
      if (text === undefined) throw new Error('sync_local_state_invalid')
      return text
    },
    readAsync: async (start: number, end: number): Promise<string> => {
      const bytes = new Uint8Array(end - start)
      let received = 0
      while (received < bytes.length) {
        const chunk = received === 0 ? bytes.buffer : new ArrayBuffer(bytes.length - received)
        const count = await fs.read(fd, chunk, { offset: start + received, length: chunk.byteLength })
        if (count <= 0) throw new Error('sync_local_state_invalid')
        if (received !== 0) bytes.set(new Uint8Array(chunk, 0, count), received)
        received += count
      }
      return util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(bytes)
    },
  }
}

function decodeSyncCheckpoint(outline: SyncCheckpointOutline, payload: SyncCheckpointPayload): SyncStateCheckpoint {
  const ranges = outline.ranges
  let archiveChars = 0
  let groupChars = 0
  for (const range of ranges) {
    if (range[0] === 1) archiveChars += range[2] - range[1]
    else groupChars += range[2] - range[1]
  }
  const parsedAt = syncMetricUptime()
  const header = outline.header
  const checkpoint = JSON.parse(header) as SyncStateCheckpoint
  hiTraceMeter.traceByValue('KomaSyncCheckpointArchiveGroupBytes', archiveChars)
  hiTraceMeter.traceByValue('KomaSyncCheckpointParseMs', syncMetricUptime() - parsedAt)
  hiTraceMeter.traceByValue('KomaSyncCheckpointHeaderChars', header.length)
  hiTraceMeter.traceByValue('KomaSyncCheckpointDeferredGroupBytes', groupChars)
  if (ranges.length === 0) return checkpoint

  const rangeOf = (rows: Object[] | undefined, archive: boolean): number[] | undefined => {
    if (!Array.isArray(rows) || rows.length !== 1 || typeof rows[0] !== 'number') return undefined
    const range = ranges[rows[0] as number]
    return range !== undefined && (range[0] === 1) === archive ? range : undefined
  }
  const attach = (groups: SyncGroupState[]): void => {
    if (!Array.isArray(groups)) return
    for (const group of groups) {
      const facts = rangeOf(group?.facts, false)
      const baseline = rangeOf(group?.baseline, false)
      if (facts !== undefined) group.facts = deferCheckpointRows(payload, facts) as SyncFact[]
      if (baseline !== undefined) group.baseline = deferCheckpointRows(payload, baseline) as SyncLocalValue[]
    }
  }
  const attachIntent = (intent?: SyncCommitIntent): void => {
    if (intent?.connection !== undefined) attach(intent.connection.groups)
    if (intent?.staged !== undefined) attach(intent.staged)
  }
  if (checkpoint?.active !== undefined) attach(checkpoint.active.groups)
  attachIntent(checkpoint?.intent)
  checkpoint?.replanIntents?.forEach(attachIntent)
  checkpoint?.archivedIntents?.forEach(attachIntent)
  checkpoint?.stagedRecovery?.forEach((record: SyncStagedRecovery): void => { attach(record.groups) })
  checkpoint?.archives?.forEach((archive: SyncSavedConnection): void => {
    const range = rangeOf(archive?.groups, true)
    if (range === undefined) return
    archivedGroupBodies.set(archive, (): Promise<string> => payload.readAsync(range[1], range[2]))
    archive.groups = []
  })
  return checkpoint
}

/** Synchronous readers of a specific business group, such as a checkpoint
 * captured by the reader, recover only the array that they use. */
export function syncGroupFacts(group?: SyncGroupState): SyncFact[] {
  if (group === undefined) return []
  group.facts = readSyncRows(group.facts) as SyncFact[]
  return group.facts
}

export function syncGroupBaseline(group: SyncGroupState): SyncLocalValue[] {
  group.baseline = readSyncRows(group.baseline) as SyncLocalValue[]
  return group.baseline
}

// Observing a chapter needs the reset barriers but never the comparison
// baseline. Keep the ordinary warm path synchronous. Publish a cold read
// only after every batch succeeds, and only to the snapshot it belongs to.
export function prepareSyncFacts(group: SyncGroupState | undefined, budget: DeviceSyncSliceBudget): Promise<void> | undefined {
  if (group === undefined || !isDeferredSyncRows(group.facts)) return undefined
  const source = group.facts
  return readSyncRowBatches(source, budget).then((rows: Object[]): void => {
    if (group.facts === source) group.facts = rows as SyncFact[]
  })
}

export async function prepareSyncGroup(group: SyncGroupState | undefined, budget: DeviceSyncSliceBudget): Promise<void> {
  if (group === undefined || (!isDeferredSyncRows(group.facts) && !isDeferredSyncRows(group.baseline))) return
  const started = syncMetricUptime()
  await prepareSyncFacts(group, budget)
  group.baseline = await readSyncRowBatches(group.baseline, budget) as SyncLocalValue[]
  hiTraceMeter.traceByValue('KomaSyncDeferredGroupMs', syncMetricUptime() - started)
  hiTraceMeter.traceByValue('KomaSyncDeferredGroupDecodePeakMs', budget.payloadPeak())
  hiTraceMeter.traceByValue('KomaSyncDeferredGroupMotionWaitMs', budget.payloadMotionWaitMs)
}

export async function prepareSyncIntent(intent: SyncCommitIntent, budget: DeviceSyncSliceBudget): Promise<void> {
  for (const group of intent.connection.groups) await prepareSyncGroup(group, budget)
  for (const group of intent.staged ?? []) await prepareSyncGroup(group, budget)
  intent.applies = await readSyncRowBatches(intent.applies, budget) as SyncStoredApplyGroup[]
}

@Concurrent
function parseArchivedGroups(body: string): SyncGroupState[] {
  return JSON.parse(body) as SyncGroupState[]
}

/** @throws 归档读取或解析失败时中止计划或回执准备，不能用空分组替换已有基线。 */
export async function syncArchiveGroups(archive?: SyncSavedConnection): Promise<SyncGroupState[]> {
  const body = archive === undefined ? undefined : archivedGroupBodies.get(archive)
  if (body === undefined) return archive?.groups ?? []
  const text = typeof body === 'string' ? body : await body()
  return taskpool.execute(parseArchivedGroups, text) as Promise<SyncGroupState[]>
}

/** @throws 已保存连接展开失败时向预览或同步轮次传播。 */
export async function openSyncArchive(archive?: SyncSavedConnection): Promise<SyncSavedConnection | undefined> {
  if (archive === undefined) return undefined
  const opened = copySyncConnection(archive)
  opened.groups = await syncArchiveGroups(archive)
  return opened
}

function retainEncodedArchives(state: SyncLocalDocument): void {
  if (!Array.isArray(state.archives)) return
  for (const archive of state.archives) {
    if (Array.isArray(archive?.groups) && archive.groups.length > 0 && !archivedGroupBodies.has(archive)) {
      if (archive.groups.some((group: SyncGroupState): boolean =>
        isDeferredSyncRows(group.facts) || isDeferredSyncRows(group.baseline))) continue
      archivedGroupBodies.set(archive, JSON.stringify(archive.groups))
      archive.groups = []
    }
  }
}

interface SyncStateJournalRecord {
  generation: string
  sequence: number
  change: SyncStateDelta
}

interface CloudSuccessReceipt {
  generation: string
  lastSuccess: number
}

interface SyncStateJournalPosition {
  generation: string
  sequence: number
  chars: number
}

interface SyncStateWrite {
  base?: SyncLocalDocument
  target?: string
  cursor?: SyncStateJournalPosition
}

class SyncStateDeltaBudgetExceeded extends Error {}

const SYNC_STATE_RECORD_FIELDS = new Set<string>(['active', 'intent', 'connection'])
const SYNC_STATE_RECORD_LISTS = new Set<string>([
  'groups', 'archives', 'archivedIntents', 'replanIntents', 'stagedRecovery', 'staged', 'applies',
])
const SYNC_DELTA_TRACE_FIELDS = new Set<string>([
  'active', 'intent', 'connection', 'groups', 'staged', 'facts', 'baseline', 'pending',
  'archives', 'archivedIntents', 'replanIntents', 'stagedRecovery', 'applies',
])
const SYNC_DELTA_TRACE_ARRAYS = new Set<string>(['changed', 'value', 'order', 'positions', 'removed'])

// One owner file can contain the entire sync projection twice. A preferences
// image may contain thousands of book keys. Encode each image once off-thread
// instead of sending individual key/value fragments back and forth.
@Concurrent
function encodeOwnerImage(image: Object): string {
  return JSON.stringify(image)
}

/** Keep the ordinary JSON document and its property/row order. Split only its
 * known containers so facts and retained intents cannot block one UI turn. */
class SyncStateJson {
  readonly parts: string[] = []
  private readonly budget: DeviceSyncSliceBudget
  private readonly limit?: number
  private readonly journal?: Object
  startedIndex: number = -1
  private chars: number = 0
  limitField: string = 'metadata'

  constructor(budget: DeviceSyncSliceBudget, limit?: number, journal?: Object) {
    this.budget = budget
    this.limit = limit
    this.journal = journal
  }

  append(...parts: string[]): void {
    for (const part of parts) {
      this.chars += part.length
      if (this.limit !== undefined && this.chars > this.limit) throw new SyncStateDeltaBudgetExceeded()
      this.parts.push(part)
    }
  }

  /** @throws 无法编码文件或记录时放弃本次准备。 */
  async writeRecord(record: Object, owner: string = 'metadata'): Promise<void> {
    const fields = record as Record<string, Object | undefined>
    this.append('{')
    let separator = ''
    for (const name of Object.keys(fields)) {
      const value = fields[name]
      if (value === undefined) continue
      this.limitField = this.limit !== undefined && SYNC_DELTA_TRACE_FIELDS.has(name) ? name : owner
      if (this.limit !== undefined && Array.isArray(value) && SYNC_DELTA_TRACE_ARRAYS.has(name)) {
        this.limitField += '.' + name
      }
      const pause = this.budget.yieldIfNeeded()
      if (pause !== undefined) await pause
      this.append(separator, JSON.stringify(name), ':')
      separator = ','
      if (record === this.journal && name === 'filesStarted') this.startedIndex = this.parts.length
      const archived = name === 'groups' ? archivedGroupBodies.get(record) : undefined
      if (archived !== undefined) {
        this.append(typeof archived === 'string' ? archived : await archived())
      } else if (record === this.journal && ((name === 'files' && Array.isArray(value) && value.length > 0) ||
        name === 'previousPreferences' || name === 'nextPreferences')) {
        this.append(await taskpool.execute(encodeOwnerImage, value) as string)
      } else if (Array.isArray(value)) {
        const original = value as Object[]
        const encoded = encodedSyncRows(original)
        if (encoded !== undefined) {
          this.append(await encoded)
        } else {
          const rows = await readSyncRowBatches(original, this.budget)
          await this.writeArray(rows, SYNC_STATE_RECORD_LISTS.has(name) || (this.journal !== undefined && name === 'scope') ||
            (this.limit !== undefined && rows[0] !== null && typeof rows[0] === 'object'), this.limitField)
        }
      } else if (value !== null && typeof value === 'object' &&
        (this.journal !== undefined || this.limit !== undefined || SYNC_STATE_RECORD_FIELDS.has(name))) {
        await this.writeRecord(value, this.limitField)
      } else {
        if (this.limit !== undefined && typeof value === 'string' && value.length > this.limit) {
          throw new SyncStateDeltaBudgetExceeded()
        }
        this.append(JSON.stringify(value))
      }
    }
    this.append('}')
  }

  /** @throws 子记录编码失败时放弃整个文档。 */
  private async writeArray(rows: Object[], nested: boolean, owner: string): Promise<void> {
    this.append('[')
    const step = nested ? 1 : SYNC_STATE_BATCH_ROWS
    for (let start = 0; start < rows.length; start += step) {
      this.limitField = owner
      const pause = this.budget.yieldIfNeeded()
      if (pause !== undefined) await pause
      if (start > 0) this.append(',')
      const item = rows[start]
      if (nested && item !== null && typeof item === 'object' && !Array.isArray(item)) {
        await this.writeRecord(item, owner)
      } else {
        const part = JSON.stringify(rows.slice(start, start + step))
        this.append(part.slice(1, -1))
      }
    }
    this.append(']')
  }
}

@Concurrent
function stageSyncState(path: string, parts: string[]): string {
  try {
    writeAppTextParts(path, parts)
    return ''
  } catch (error) {
    return (error as Error).message || 'sync_local_state_write_failed'
  }
}

/** @throws 暂存任务执行或写入失败时向状态提交准备流程传播。 */
export async function writeSyncParts(path: string, parts: string[]): Promise<void> {
  const error = await taskpool.execute(stageSyncState, path, parts) as string
  if (error.length > 0) throw new Error(error)
}

/** Encode both journal images once. Only the top-level flag changes. Text
 * embedded in an owner image may itself contain the same field name.
 * @throws 日志编码、复核或首次写入失败时禁止开始本地提交。 */
export async function prepareSyncOwnerJournal(path: string, journal: Object, guard: () => void): Promise<string[]> {
  const body = new SyncStateJson(new DeviceSyncSliceBudget(guard), undefined, journal)
  await body.writeRecord(journal)
  if (body.parts[body.startedIndex] !== 'false') throw new Error('sync_local_journal_invalid')
  guard()
  await writeSyncParts(path, body.parts)
  body.parts[body.startedIndex] = 'true'
  return body.parts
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
  private readonly incremental: boolean
  private current?: SyncLocalDocument
  private durable?: SyncLocalDocument
  private cursor?: SyncStateJournalPosition
  private preparing?: Promise<void>
  private checkpointFile?: fs.File
  private preparationError?: Error
  private backgroundWrite: Promise<void> = Promise.resolve()
  private receiptPreparing = false

  constructor(filesDir: string, cloud: boolean = false) {
    this.path = filesDir + (cloud ? '/huawei-sync-state.v1.json' : '/device-sync-state.v1.json')
    this.incremental = !cloud
  }

  async prepare(): Promise<void> {
    if (this.current !== undefined || !this.incremental) return
    if (this.preparing === undefined) this.preparing = this.prepareWebDavCheckpoint()
    await this.preparing
  }

  private async prepareWebDavCheckpoint(): Promise<void> {
    const started = syncMetricUptime()
    try {
      if (!fs.accessSync(this.path)) {
        this.createEmptyState()
        return
      }
      // The file remains pinned to this generation while lazily held rows are
      // referenced. Later compaction can atomically replace the live pathname.
      const file = await fs.open(this.path, fs.OpenMode.READ_ONLY)
      this.checkpointFile = file
      const state = await fs.stat(file.fd)
      const identity = [state.ino.toString(), state.size.toString(), state.mtime.toString(), state.ctime.toString()].join('/')
      const outlinePath = this.path + '.outline'
      const payload = checkpointPayload(file.fd)
      const tail = payload.read(Math.max(0, state.size - SYNC_CHECKPOINT_TAIL_BYTES), state.size)
      const cached = await this.readOutlineCache(outlinePath, identity, tail, state.size)
      const outline = cached ?? await (taskpool.execute(readCheckpointOutline, file.fd) as Promise<SyncCheckpointOutline | undefined>)
        .catch((): undefined => undefined)
      hiTraceMeter.traceByValue('KomaSyncCheckpointOutlineHit', cached === undefined ? 0 : 1)
      hiTraceMeter.traceByValue('KomaSyncCheckpointCompatibilityRead', outline === undefined ? 1 : 0)
      hiTraceMeter.traceByValue('KomaSyncCheckpointFileBytes', state.size)
      hiTraceMeter.traceByValue('KomaSyncCheckpointReadFileMs', syncMetricUptime() - started)
      const checkpoint = outline === undefined ?
        await taskpool.execute(parseCompatibilityCheckpoint, await fs.readText(this.path, { encoding: 'utf-8' })) as SyncStateCheckpoint :
        decodeSyncCheckpoint(outline, payload)
      if (outline === undefined || outline.ranges.length === 0) await this.releaseCheckpointFile()
      if (cached === undefined && outline !== undefined && outline.ranges.length > 0) {
        const index: StoredSyncCheckpointOutline = { header: outline.header, ranges: outline.ranges,
          schema: SYNC_CHECKPOINT_OUTLINE_SCHEMA, identity, tail }
        // The index is derived from the immutable base and is safe to recreate.
        await writeSyncParts(outlinePath, [JSON.stringify(index)]).catch((): void => {})
      }
      const loaded = checkpoint?.journalGeneration === undefined ? checkpoint : await this.replay(checkpoint)
      this.acceptLoadedState(loaded)
      hiTraceMeter.traceByValue('KomaDeviceSyncStateLoadMs', syncMetricUptime() - started)
    } catch (error) {
      await this.releaseCheckpointFile()
      this.preparationError = error as Error
      throw error as Error
    }
  }

  private async readOutlineCache(path: string, identity: string, tail: string,
    size: number): Promise<StoredSyncCheckpointOutline | undefined> {
    try {
      if (!fs.accessSync(path)) return undefined
      const cached = JSON.parse(await fs.readText(path, { encoding: 'utf-8' })) as StoredSyncCheckpointOutline
      if (cached?.schema !== SYNC_CHECKPOINT_OUTLINE_SCHEMA || cached.identity !== identity || cached.tail !== tail ||
        typeof cached.header !== 'string' || !Array.isArray(cached.ranges)) return undefined
      let previousEnd = 0
      for (const range of cached.ranges) {
        if (!Array.isArray(range) || range.length < 3 || range.length % 2 !== 1 ||
          (range[0] !== 0 && range[0] !== 1) || range[1] < previousEnd || range[2] > size ||
          range[1] >= range[2] || !range.every((value: number): boolean => Number.isSafeInteger(value))) return undefined
        let batchEnd = range[1]
        for (let index = 3; index < range.length; index += 2) {
          if (range[index] < batchEnd || range[index] >= range[index + 1] ||
            range[index + 1] >= range[2]) return undefined
          batchEnd = range[index + 1]
        }
        previousEnd = range[2]
      }
      if (!isSyncLocalDocument(JSON.parse(cached.header) as SyncLocalDocument)) return undefined
      // New files include a generation at the end. Older files also bind the
      // derived index to the exact file identity and a short content sample.
      return cached
    } catch (_error) { return undefined }
  }

  async releaseCheckpointFile(): Promise<void> {
    const file = this.checkpointFile
    this.checkpointFile = undefined
    if (file !== undefined) await fs.close(file).catch((): void => {})
  }

  // A restore never creates a remote space, moves a cursor or enables sync.
  // Only rotate a matching credential. A fresh installation gets a disabled
  // draft for review, using a new device-local reference.
  async restoreBackupCredentials(active: SyncConnectionDraft | undefined, pending: SyncConnectionDraft | undefined,
    undo: BackupUndo): Promise<void> {
    const state = this.load()
    const drafts: SyncConnectionDraft[] = []
    for (const value of [pending, active]) {
      if (value === undefined) continue
      if (!value || typeof value.directory !== 'string' || typeof value.username !== 'string' ||
        typeof value.password !== 'string') throw new Error('backup_content_invalid')
      drafts.push(checkedSyncDraft(value))
    }
    const used = new Set<string>()
    let staged = false
    for (const draft of drafts) {
      const endpointIdentity = syncDigest(JSON.stringify([draft.directory, draft.username]))
      const current = [state.pendingConfiguration, state.active].find((row: SyncSavedConfiguration | SyncSavedConnection | undefined): boolean =>
        row?.endpointIdentity === endpointIdentity && !used.has(row.credential))
      if (current) {
        const ref = current.credential
        const previous = await optionalSyncCredential(ref)
        if (previous && (previous.directory !== draft.directory || previous.username !== draft.username)) {
          throw new Error('backup_content_invalid')
        }
        undo.add((): Promise<void> => previous ? writeSyncCredential(ref, previous) : clearSyncCredential(ref))
        await writeSyncCredential(ref, draft, undo)
        used.add(ref)
      } else if (!staged && !state.pendingConfiguration && !state.active) {
        const credential = util.generateRandomUUID()
        // Never delete the secret while a failed rollback still references it.
        undo.add(async (): Promise<void> => {
          await this.updateInBackground((next: SyncLocalDocument): boolean => {
            if (next.pendingConfiguration?.credential !== credential) return false
            next.pendingConfiguration = undefined
            return true
          }, (): void => {})
          await clearSyncCredential(credential)
        })
        await writeSyncCredential(credential, draft, undo)
        await this.updateInBackground((next: SyncLocalDocument): boolean => {
          if (next.active || next.pendingConfiguration) throw new Error('sync_connection_changed')
          next.pendingConfiguration = { credential, endpointIdentity, selected: next.syncContents?.slice() ?? [],
            enabled: false, automatic: false }
          return true
        }, (): void => {})
        staged = true
      }
    }
  }

  load(): SyncLocalDocument {
    if (this.current !== undefined) return this.current
    // A WebDAV consumer is never allowed to fall back to a synchronous disk
    // load. Startup and backup credential export await prepare explicitly.
    if (this.incremental) {
      throw this.preparationError ?? new Error('sync_local_state_not_prepared')
    }
    // Only absence can create a replica. Do not expose raw JSON or sandbox paths in sync errors.
    let raw: string
    try {
      if (!fs.accessSync(this.path)) return this.createEmptyState()
      raw = fs.readTextSync(this.path, { encoding: 'utf-8' })
    } catch (_error) {
      console.error('[Sync] step=local_state_read_failed')
      throw new Error('sync_local_state_invalid')
    }
    let document: SyncLocalDocument
    try {
      document = JSON.parse(raw) as SyncLocalDocument
    } catch (_error) {
      console.error('[Sync] step=local_state_parse_failed')
      throw new Error('sync_local_state_invalid')
    }
    this.readCloudSuccess(document)
    return this.acceptLoadedState(document)
  }

  private readCloudSuccess(document: SyncLocalDocument): void {
    const generation = document?.cloudReceiptGeneration
    const active = document?.active
    if (generation === undefined || !isSyncReplica(generation) || active?.enabled !== true) return
    const path = this.path + '.success'
    try {
      if (!fs.accessSync(path)) return
      const receipt = JSON.parse(fs.readTextSync(path, { encoding: 'utf-8' })) as CloudSuccessReceipt
      if (receipt.generation !== generation) return
      if (!Number.isSafeInteger(receipt.lastSuccess) || receipt.lastSuccess <= 0) throw new Error('sync_local_state_invalid')
      active.lastSuccess = receipt.lastSuccess
      active.lastError = ''
    } catch (_error) {
      // Only a display timestamp is missing. Preserve the full configuration
      // and its last known time, including recovery data from older clients.
      console.warn('[Sync] step=cloud_success_read_failed')
    }
  }

  private createEmptyState(): SyncLocalDocument {
    const created: SyncLocalDocument = { schema: 1, replica: util.generateRandomUUID(), counter: 0, probes: [] }
    this.current = created
    return created
  }

  private acceptLoadedState(loaded: SyncLocalDocument): SyncLocalDocument {
    if (!isSyncLocalDocument(loaded)) {
      throw new Error('sync_local_state_invalid')
    }
    if (this.incremental) retainEncodedArchives(loaded)
    this.durable = loaded
    this.current = loaded
    return loaded
  }

  private journalPath(sequence: number): string {
    return this.path + '.delta-' + sequence
  }

  /** @throws 日志读取或校验失败时向同步状态加载流程传播。 */
  private async replay(checkpoint: SyncStateCheckpoint): Promise<SyncLocalDocument> {
    const started = syncMetricUptime()
    const generation = checkpoint.journalGeneration ?? ''
    if (!isSyncReplica(generation)) throw new Error('sync_local_state_invalid')
    checkpoint.journalGeneration = undefined
    let loaded: SyncLocalDocument = checkpoint
    let sequence = 0
    let chars = 0
    while (sequence < SYNC_STATE_JOURNAL_RECORDS) {
      const path = this.journalPath(sequence + 1)
      if (!fs.accessSync(path)) break
      const raw = await fs.readText(path, { encoding: 'utf-8' })
      const record = JSON.parse(raw) as SyncStateJournalRecord
      // Checkpoint replacement commits the new generation by itself. Older
      // slots left by a crash must never replay over it.
      if (record.generation !== generation) break
      chars += raw.length
      if (record.sequence !== sequence + 1 || chars > SYNC_STATE_JOURNAL_CHARS || record.change === undefined) {
        throw new Error('sync_local_state_invalid')
      }
      loaded = applySyncStateDelta(loaded, record.change)
      sequence++
    }
    this.cursor = { generation, sequence, chars }
    hiTraceMeter.traceByValue('KomaDeviceSyncStateReplayMs', syncMetricUptime() - started)
    hiTraceMeter.traceByValue('KomaDeviceSyncStateReplayRecords', sequence)
    return loaded
  }

  /** Huawei Cloud owns a different document and does not use the WebDAV journal. */
  updateCloud(change: (state: SyncLocalDocument) => void): void {
    if (this.incremental) throw new Error('sync_local_state_invalid')
    const state = this.copy(this.load())
    change(state)
    state.cloudReceiptGeneration = util.generateRandomUUID()
    writeAppTextFile(this.path, JSON.stringify(state))
    this.durable = state
    this.current = state
  }

  /** @throws 成功时间暂存失败或本轮失效时禁止发布。 */
  async prepareCloudSuccess(time: number, guard: () => void): Promise<SyncPreparedReceipt> {
    if (this.incremental || !Number.isSafeInteger(time) || time <= 0) throw new Error('sync_local_state_invalid')
    return this.stageReceipt((state: SyncLocalDocument): void => {
      if (state.active?.enabled !== true) throw new Error('sync_local_changed')
      state.active.lastSuccess = time
      state.active.lastError = ''
    }, guard, true)
  }

  /** Make control updates visible immediately, then persist from the latest
   * durable state so an intervening receipt includes any queued changes. */
  updateDeferred(change: (state: SyncLocalDocument) => void): void {
    const state = this.copy(this.load())
    change(state)
    this.current = state
    const write = this.backgroundWrite.then((): Promise<void> => this.flushDeferredTarget(state))
    this.backgroundWrite = write.catch((): void => {})
  }

  /** @throws 延迟暂存或发布失败时向后台写入队列传播，由队列按既有策略处理。 */
  private async flushDeferredTarget(target: SyncLocalDocument): Promise<void> {
    if (this.current !== target) return
    const stagedPath = this.path + '.background'
    try {
      const prepared = await this.stageWrite(stagedPath, target, target, (): void => {})
      if (prepared === undefined || this.current !== target || this.durable !== prepared.base) return
      this.publishWrite(stagedPath, prepared, target)
    } finally {
      await this.discardStage(stagedPath)
    }
  }

  /** Prepare the receipt before the owner enters its synchronous file phase.
   * Only publishing it after the owner writes can authorize journal recovery.
   * @throws 收据暂存失败时向同步事务传播，不能发布不完整收据。 */
  prepareReceipt(change: (state: SyncLocalDocument) => void | Promise<void>,
    guard: () => void): Promise<SyncPreparedReceipt> {
    return this.stageReceipt(change, guard, false)
  }

  /** @throws 暂存或有效性核对失败时丢弃本轮临时文件，保留上次已提交状态。 */
  private async stageReceipt(change: (state: SyncLocalDocument) => void | Promise<void>,
    guard: () => void, cloudSuccessOnly: boolean): Promise<SyncPreparedReceipt> {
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
      const changed = change(next)
      if (changed !== undefined) await changed
      const prepared = cloudSuccessOnly ? await this.stageCloudSuccess(path, original, next, guard) :
        await this.stageWrite(path, original, next, guard)
      if (prepared === undefined) throw new Error('sync_local_changed')
      const check = (): void => {
        guard()
        if (!open || published || this.current !== original || this.durable !== prepared.base) throw new Error('sync_local_changed')
      }
      hiTraceMeter.traceByValue('KomaDeviceSyncReceiptPrepareMs', syncMetricUptime() - started)
      const receipt: SyncPreparedReceipt = {
        check, dispose,
        publish: (): void => {
          const commitStarted = syncMetricUptime()
          check()
          this.publishWrite(path, prepared, next)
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

  /** A pre-RDB document may contain millions of characters of history. Bind it
   * once, then replace only the timestamp. Never use this path for owner commits.
   * @throws 暂存失败时交由收据准备流程清理。 */
  private async stageCloudSuccess(path: string, original: SyncLocalDocument, next: SyncLocalDocument,
    guard: () => void): Promise<SyncStateWrite | undefined> {
    const generation = original.cloudReceiptGeneration
    if (generation === undefined || !isSyncReplica(generation)) {
      next.cloudReceiptGeneration = util.generateRandomUUID()
      return this.stageWrite(path, original, next, guard)
    }
    if (next.active === undefined) throw new Error('sync_local_changed')
    const base = this.durable
    next.cloudReceiptGeneration = generation
    const receipt: CloudSuccessReceipt = { generation, lastSuccess: next.active.lastSuccess }
    const body = JSON.stringify(receipt)
    await writeSyncParts(path, [body])
    guard()
    if (this.current !== original || this.durable !== base) return undefined
    hiTraceMeter.traceByValue('KomaDeviceSyncCloudReceiptChars', body.length)
    return { base, target: this.path + '.success' }
  }

  /** Stage a durable update. Only the same live and durable bases may publish it. */
  updateInBackground(change: (state: SyncLocalDocument) => boolean | Promise<boolean>, guard: () => void,
    readingReceipt: boolean = false): Promise<void> {
    const write = this.backgroundWrite.then((): Promise<void> => this.stageUpdate(change, guard, readingReceipt))
    this.backgroundWrite = write.catch((): void => {})
    return write
  }

  /** @throws 状态暂存、校验或提交失败时向后台更新调用方传播，并尝试清理暂存。 */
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
        const base = this.durable
        const delta = !this.incremental && readingReceipt ? readingDelta(original, next) : undefined
        let prepared: SyncStateWrite | undefined
        if (delta !== undefined) {
          if (await taskpool.execute(stageReadingDelta, stagedPath, this.path, delta) === true) {
            prepared = { base, target: this.path }
          }
          guard()
          if (this.current !== original || this.durable !== base) continue
        }
        if (prepared === undefined) prepared = await this.stageWrite(stagedPath, original, next, guard)
        guard()
        if (prepared === undefined || this.current !== original || this.durable !== prepared.base) continue
        // A synchronous rename is the short commit boundary. A normal local
        // write can win while staging but cannot interleave with this switch.
        this.publishWrite(stagedPath, prepared, next)
        return
      }
      throw new Error('sync_local_changed')
    } finally {
      await this.discardStage(stagedPath)
    }
  }

  /** @throws 状态编码或暂存失败时向提交准备流程传播。 */
  private async stageWrite(path: string, original: SyncLocalDocument, next: SyncLocalDocument,
    guard: () => void): Promise<SyncStateWrite | undefined> {
    const base = this.durable
    const cursor = this.cursor
    if (this.incremental && base !== undefined && cursor !== undefined && cursor.sequence < SYNC_STATE_JOURNAL_RECORDS) {
      const budget = new DeviceSyncSliceBudget(guard)
      const change = await createSyncStateDelta(base, next, budget)
      hiTraceMeter.traceByValue('KomaDeviceSyncStateCompareSliceMs', budget.peak())
      if (budget.motionYields > 0) hiTraceMeter.traceByValue('KomaDeviceSyncStateCompareMotionYields', budget.motionYields)
      guard()
      if (this.current !== original || this.durable !== base) return undefined
      if (change === undefined) return { base, cursor }
      const sequence = cursor.sequence + 1
      const record: SyncStateJournalRecord = { generation: cursor.generation, sequence, change }
      const limit = Math.min(SYNC_STATE_DELTA_CHARS, SYNC_STATE_JOURNAL_CHARS - cursor.chars)
      const body = new SyncStateJson(budget, limit)
      try {
        await body.writeRecord(record)
        guard()
        if (this.current !== original || this.durable !== base) return undefined
        const deltaChars = body.parts.reduce((count: number, part: string): number => count + part.length, 0)
        await writeSyncParts(path, body.parts)
        guard()
        if (this.current !== original || this.durable !== base) return undefined
        hiTraceMeter.traceByValue('KomaDeviceSyncStateDeltaChars', deltaChars)
        hiTraceMeter.traceByValue('KomaDeviceSyncStateDeltaMs', syncMetricUptime() - budget.started)
        return { base, target: this.journalPath(sequence), cursor: { generation: cursor.generation, sequence, chars: cursor.chars + deltaChars } }
      } catch (error) {
        if (!(error instanceof SyncStateDeltaBudgetExceeded)) throw error as Error
        hiTraceMeter.traceByValue('KomaDeviceSyncStateDeltaLimit:' + body.limitField, limit)
      }
    }
    const reset = this.incremental ? this.newCheckpointPosition() : undefined
    if (reset !== undefined && cursor === undefined) hiTraceMeter.traceByValue('KomaDeviceSyncStateCheckpointInitial', 1)
    if (!(await this.stageDocument(path, original, next, guard, reset?.generation)) || this.durable !== base) return undefined
    return { base, target: this.path, cursor: reset }
  }

  private newCheckpointPosition(): SyncStateJournalPosition {
    return { generation: util.generateRandomUUID(), sequence: 0, chars: 0 }
  }

  /** @throws 暂存文件发布失败时向事务或后台更新调用方传播，不更新内存提交状态。 */
  private publishWrite(path: string, prepared: SyncStateWrite, next: SyncLocalDocument): void {
    if (prepared.target !== undefined) fs.renameSync(path, prepared.target)
    if (this.incremental) retainEncodedArchives(next)
    this.cursor = prepared.cursor
    this.durable = next
    this.current = next
  }

  /** @throws 状态编码或暂存失败时向提交准备流程传播。 */
  private async stageDocument(path: string, original: SyncLocalDocument, next: SyncLocalDocument,
    guard: () => void, generation?: string): Promise<boolean> {
    const budget = new DeviceSyncSliceBudget(guard)
    const body = new SyncStateJson(budget)
    await body.writeRecord(next)
    if (generation !== undefined) body.parts.splice(body.parts.length - 1, 0, ',"journalGeneration":', JSON.stringify(generation))
    guard()
    if (this.current !== original) return false
    hiTraceMeter.traceByValue('KomaDeviceSyncStateEncodeChars',
      body.parts.reduce((count: number, part: string): number => count + part.length, 0))
    hiTraceMeter.traceByValue('KomaDeviceSyncStateEncodeSliceMs', budget.peak())
    if (budget.motionYields > 0) hiTraceMeter.traceByValue('KomaDeviceSyncStateEncodeMotionYields', budget.motionYields)
    hiTraceMeter.traceByValue('KomaDeviceSyncStateEncodeMs', syncMetricUptime() - budget.started)
    await writeSyncParts(path, body.parts)
    guard()
    return this.current === original
  }

  private async discardStage(path: string): Promise<void> {
    try { await fs.unlink(path) } catch (_error) {}
  }

  private copy(current: SyncLocalDocument): SyncLocalDocument {
    // A full replacement folds in the latest cloud time. Only the timestamp
    // path above can reuse the old generation, never a settings or owner write.
    return { schema: current.schema, replica: current.replica,
      publicationWriter: current.publicationWriter, counter: current.counter,
      syncContents: current.syncContents?.slice(), footprintSelectionKnown: current.footprintSelectionKnown,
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

export async function writeSyncCredential(ref: string, draft: SyncConnectionDraft, undo?: BackupUndo): Promise<void> {
  const payload = syncUtf8(JSON.stringify(checkedSyncDraft(draft)))
  const query = credentialQuery(ref)
  query.set(asset.Tag.SECRET, payload)
  query.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED)
  query.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE)
  try {
    await asset.add(query)
  } catch (error) {
    if (undo) throw undo.assetFailure('sync_credential_write_failed', error as Error)
    throw new Error('sync_credential_write_failed')
  }
}

export async function readSyncCredential(ref: string): Promise<SyncConnectionDraft> {
  const value = await optionalSyncCredential(ref)
  if (value === undefined) throw new Error('sync_credential_read_failed')
  return value
}

async function optionalSyncCredential(ref: string): Promise<SyncConnectionDraft | undefined> {
  try {
    const query = credentialQuery(ref)
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL)
    query.set(asset.Tag.RETURN_LIMIT, 1)
    const rows = await asset.query(query)
    const payload = rows[0]?.get(asset.Tag.SECRET) as Uint8Array | undefined
    if (!rows.length) return undefined
    if (payload === undefined) throw new Error('sync_credential_missing')
    const json = util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(payload)
    return checkedSyncDraft(JSON.parse(json) as SyncConnectionDraft)
  } catch (_error) {
    if ((_error as BusinessError).code === 24000002) return undefined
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
