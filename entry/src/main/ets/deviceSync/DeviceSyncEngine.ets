import { taskpool, util } from '@kit.ArkTS'
import { hiTraceMeter } from '@kit.PerformanceAnalysisKit'
import {
  applySyncEdit, emptySyncFact, mergeSyncFacts, syncObserves, syncVisibleHeads, syncVisibleValue, SyncEdit,
  SyncEditKind, SyncFact, SyncGroup, SyncVersion, SYNC_GROUPS,
} from './DeviceSyncFacts'
import { checkSyncGroupFact, hasNewerCompleteRemoteReading, SyncPositionValue, SyncReadingWorkProgress,
  syncReadingProgressFromValues, syncReadingWorkProgress,
  SyncRecentValue, SyncWorkLabel,
  syncBucketKey, syncBusinessKey, syncGroupVisibleValue, syncKey, syncKeyParts, SYNC_SHELF_DATASET,
  SYNC_SMART_CATEGORIES_DATASET, syncShelfMove } from './DeviceSyncData'
import {
  copySyncManifest, decodeSyncShard, sharedSyncRootBucket, sharedSyncShardContains, syncDatasetBytes, syncDigest, syncRootBucket,
  syncShardPath, syncDatasetBranches, SyncDataset, SyncDatasetRef, SyncManifest, SyncObject, SyncShardRef, SYNC_MAX_ROUND_BYTES,
  SYNC_READING_HOT_SHARD_BYTES,
} from './DeviceSyncWire'
import {
  DATABASE_READING_REVISION_PREFIX, DeviceSyncStorage, SyncArchivePending, SyncArchiveSeen, SyncBlockedReading, SyncCommitIntent, SyncGroupState, SyncLocalDocument, SyncLocalSnapshot, SyncLocalValue, SyncOwnerRevision,
  SyncPendingEdit, SyncPreparedReceipt, SyncProbeRecord, SyncReadingReceipt, SyncReadingRestoreCandidate, SyncRestoreEdit, SyncSavedConfiguration, SyncSavedConnection, SyncStagedRecovery, checkedSyncDraft, copySyncConnection,
  readSyncCredential, writeSyncCredential, clearSyncCredential, openSyncArchive, syncArchiveGroups,
  prepareSyncGroup, prepareSyncIntent, syncGroupFacts, syncGroupBaseline,
} from './DeviceSyncStorage'
import { DeviceSyncWebDav, SyncConnectionDraft, SyncRemoteManifest, SyncRequestGuard } from './DeviceSyncWebDav'
import { DeviceSyncMetrics, DeviceSyncSliceBudget, SyncRoundMetrics, syncMetricUptime } from './DeviceSyncMetrics'
import { SyncShardCachePort } from './DeviceSyncShardCache'
import { prepareSyncEditIndex, SyncEditRows } from './DeviceSyncStateDelta'
import { DeviceSyncOwner, SyncApplyGroup } from './DeviceSyncOwner'
import { rewritePageDeltaShard } from './DeviceSyncPageDelta'
import {
  byLocalValue, bySyncFact, coverDatasetId, hasLegacyRetainedDeletion, SyncConflictIndex,
  isCoverKey, isShelfBook, localValueRows, packSyncPlan, packSyncPlanInput, planDeviceSync, unpackSyncPlan, unpackSyncPlanInput,
  PackedPlanInput, PackedSyncPlan, PreparedGroup, priorConflictRoots, ProposedSync, replaceGroup, restorableEdits, sameShelfBook, shelfMoveValue,
  SyncMergeChoice, SyncPlanTransport, usesReadingTime, writeDatasetForKey, writeDatasetId, writeDatasetIds,
} from './DeviceSyncPlanner'

export { SyncMergeChoice } from './DeviceSyncPlanner'

interface SyncReplanPublication {
  manifest?: SyncManifest
}

interface SyncRoundLog {
  mode: string
  metrics: SyncRoundMetrics
}

export interface SyncPageDelta {
  versions: SyncVersion[]
  isCurrent: () => boolean
}

// Reconcile owner data periodically even in an uninterrupted reading session.
const SYNC_PAGE_DELTA_RECONCILE_MS = 120000
// Repeated confirmed writes make the one-off uploads worthwhile.
const SYNC_READING_HOT_SHARD_WRITES = 3

function pageDeltaFallback(reason: string): undefined {
  hiTraceMeter.traceByValue('KomaDeviceSyncPageDeltaFallback:' + reason, 1)
  return undefined
}

export interface DeviceSyncLocalEdit {
  key: string
  kind: SyncEditKind
  value: string
  observed?: SyncVersion[]
}

interface SyncLocalEditChange {
  apply: (state: SyncLocalDocument) => void
  version?: SyncVersion
}

@Concurrent
function validateRecordedReadingFacts(facts: SyncFact[]): boolean {
  for (const fact of facts) checkSyncGroupFact('reading', fact)
  return true
}

@Concurrent
function buildPageDeltaShard(dataset: string, shard: SyncShardRef, rows: SyncFact[],
  updates: SyncFact[], epoch: number): SyncDataset | undefined {
  return rewritePageDeltaShard(dataset, shard, rows, updates, epoch)
}

export interface SyncMergeConflict {
  group: SyncGroup
  key: string
  local: string
  remote: string
  deleted: boolean
  label?: string
  retainLocalOnDelete?: boolean
}

export interface SyncReadingWorkConflict {
  source: string
  work: string
  local: SyncReadingWorkProgress
  remote: SyncReadingWorkProgress
  facts: SyncFact[]
  snapshotRevision?: string
  snapshotLocal?: SyncReadingWorkProgress
}

export interface SyncReadingWorkResult {
  applied: boolean
  conflict?: SyncReadingWorkConflict
}

export interface SyncPreviewGroup {
  group: SyncGroup
  upload: number
  download: number
  remove: number
  skipped: number
  readingOutsideScope?: number
  deferred?: number
  retained?: number
  dependent: SyncPreviewEffect[]
}

export interface SyncPreviewEffect {
  action: 'upload' | 'download' | 'remove'
  choices: string[]
}

export interface SyncPreviewRemoval {
  group: SyncGroup
  key: string
  value: string
  label?: string
  choices: string[]
  target?: 'local' | 'remote'
}

export interface SyncReviewPermit {
  generation: number
  review: number
}

export interface SyncPreview {
  token: string
  destination?: string
  groups: SyncPreviewGroup[]
  conflicts: SyncMergeConflict[]
  removals: SyncPreviewRemoval[]
  freshConnection: boolean
  categories: string[]
  beforeRestore: SyncMergeConflict[]
  earlierUnconfirmed: number
  migration?: boolean
}

export class SyncGroupError extends Error {
  readonly group: SyncGroup

  constructor(group: SyncGroup, message: string) {
    super(message)
    this.group = group
  }
}

interface PreparedSync {
  preview: SyncPreview
  generation: number
  counter: number
  draft: SyncConnectionDraft
  connection?: SyncSavedConnection
  remote: SyncRemoteManifest
  selected: SyncGroup[]
  groups: PreparedGroup[]
  reviewGeneration: number
  activate: boolean
  credential?: string
  writer: string
}

interface DatasetCache {
  path: string
  data: SyncFact[]
  bytes: number
}

interface DatasetShardResult {
  cache?: DatasetCache
  error?: Error
}

interface CheckedPlan {
  plan?: PackedSyncPlan
  error?: string
}

@Concurrent
function prepareSyncPlan(input: PackedPlanInput[], existing: SyncManifest | undefined, choices: SyncMergeChoice[],
  space: string, replica: string, counter: number, transport: SyncPlanTransport): CheckedPlan {
  try {
    const prepared = unpackSyncPlanInput(input)
    const plan = packSyncPlan(planDeviceSync(prepared, existing, choices, space, false, replica, counter, transport), prepared)
    let chunks = 0
    for (const group of plan.groups) chunks += group.facts.length + group.baseline.length
    hiTraceMeter.traceByValue('KomaDeviceSyncPlanPackedChunks', chunks)
    if (plan.reusedRows > 0) hiTraceMeter.traceByValue('KomaDeviceSyncPlanReusedRows', plan.reusedRows)
    return { plan }
  } catch (error) {
    return { error: (error as Error).message }
  }
}

interface CheckedShard {
  data?: SyncFact[]
  error?: string
}

const DEFAULT_GROUPS: SyncGroup[] = ['shelf', 'reading']

function groupDatasets(manifest: SyncManifest | undefined, group: SyncGroup): SyncDatasetRef[] {
  const refs = syncDatasetBranches(manifest, writeDatasetId(group))
  // Older clients still read their own dataset IDs. Never write records that
  // they cannot decode into those datasets.
  return refs.concat(syncDatasetBranches(manifest, group),
    group === 'shelf' ? syncDatasetBranches(manifest, SYNC_SHELF_DATASET)
      .concat(syncDatasetBranches(manifest, SYNC_SMART_CATEGORIES_DATASET)) : [])
}

function selectedDatasetIds(groups: SyncGroup[]): string[] {
  const ids: string[] = groups.slice()
  groups.forEach((group: SyncGroup): void => { ids.push(...writeDatasetIds(group)) })
  if (groups.includes('shelf')) ids.push(SYNC_SHELF_DATASET)
  return ids
}

function businessFact(group: SyncGroup, fact: SyncFact): SyncFact {
  if (group !== 'source-subscriptions') return fact
  const key = syncBusinessKey(group, fact.key)
  return key === fact.key ? fact : { key, seen: fact.seen, values: fact.values, barriers: fact.barriers, cleared: fact.cleared }
}

@Concurrent
function validateSyncShard(group: SyncGroup, datasetId: string, ref: SyncShardRef, body: string, cover: boolean): CheckedShard {
  try {
    const data = decodeSyncShard(datasetId, ref, body, syncBucketKey)
    for (const fact of data) {
      if (fact.key.startsWith('["cover",') !== cover) throw new Error('sync_update_required')
      if (fact.key.startsWith('["smart-category",') !== (datasetId === SYNC_SMART_CATEGORIES_DATASET)) {
        throw new Error('sync_update_required')
      }
      checkSyncGroupFact(group, fact, datasetId === 'shelf')
    }
    return { data }
  } catch (error) {
    return { error: (error as Error).message }
  }
}

function businessGroup(row: SyncGroupState | undefined): SyncGroupState | undefined {
  if (row === undefined || (row.id !== 'source-subscriptions' && row.id !== 'search-history')) return row
  return { id: row.id, facts: mergeSyncFacts([], row.facts.map((fact: SyncFact): SyncFact => businessFact(row.id, fact))),
    baseline: row.baseline.map((item: SyncLocalValue): SyncLocalValue =>
      ({ key: syncBusinessKey(row.id, item.key), value: item.value })),
    pending: row.pending.map((item: SyncPendingEdit): SyncPendingEdit =>
      ({ key: syncBusinessKey(row.id, item.key), version: item.version })),
    deferred: row.deferred?.map((key: string): string => syncBusinessKey(row.id, key)),
    deferredRoots: row.deferredRoots?.map((key: string): string => syncBusinessKey(row.id, key)) }
}

function mergeStagedGroup(previous: SyncGroupState | undefined, staged: SyncGroupState): SyncGroupState {
  if (previous === undefined) return staged
  const pending = previous.pending.slice()
  staged.pending.forEach((item: SyncPendingEdit): void => {
    if (!pending.some((entry: SyncPendingEdit): boolean => entry.key === item.key &&
      entry.version.replica === item.version.replica && entry.version.sequence === item.version.sequence)) pending.push(item)
  })
  // Preserve the confirmed receipt itself, but use the staged observation for
  // planning its pending keys so the same local change does not get a new dot.
  let baseline = syncGroupBaseline(previous).slice()
  staged.pending.forEach((item: SyncPendingEdit): void => {
    const newer = previous.pending.some((entry: SyncPendingEdit): boolean => entry.key === item.key &&
      entry.version.replica === item.version.replica && entry.version.sequence > item.version.sequence)
    if (newer) return
    baseline = baseline.filter((entry: SyncLocalValue): boolean => entry.key !== item.key)
    const value = syncGroupBaseline(staged).find((entry: SyncLocalValue): boolean => entry.key === item.key)
    if (value !== undefined) baseline.push(value)
  })
  return { id: previous.id, facts: mergeSyncFacts(syncGroupFacts(previous), syncGroupFacts(staged)), baseline,
    pending, deferred: previous.deferred, deferredRoots: previous.deferredRoots }
}

function selectedGroups(groups: SyncGroup[]): SyncGroup[] {
  return SYNC_GROUPS.filter((group: SyncGroup): boolean => groups.includes(group))
}

export function syncRequiresExplicitReview(value: SyncSavedConnection | undefined): boolean {
  if (value === undefined || !value.reviewRequired) return false
  if (value.requiresExplicitReview !== undefined) return value.requiresExplicitReview
  return value.restoreReview === true || value.lastError === 'sync_remote_committed_locally_changed' ||
    !value.groups.some((row: SyncGroupState): boolean => (row.deferred?.length ?? 0) > 0)
}

function indexReceiptMember(byBook: Map<string, string[]>, key: string): void {
  if (!key.startsWith('["member",')) return
  const parts = syncKeyParts(key)
  const book = syncKey(['book', parts[1], parts[2]])
  const members = byBook.get(book)
  if (members === undefined) byBook.set(book, [key])
  else members.push(key)
}

export function applyReceiptBaselines(groups: SyncGroupState[], applies: SyncApplyGroup[]): SyncGroupState[] {
  return groups.map((group: SyncGroupState): SyncGroupState => {
    const changes = applies.find((value: SyncApplyGroup): boolean => value.group === group.id)?.changes
    if (changes === undefined || changes.length === 0) return group
    const baseline = byLocalValue(group.baseline)
    let byBook: Map<string, string[]> | undefined = undefined
    for (const change of changes) {
      if (shelfMoveValue(group.id, change.key, change.value)) {
        // A received move is never a local favorite. Even if the owner keeps
        // it because of a local note, this receipt cannot turn its later
        // absence into a separate delete of a newer remote re-add.
        baseline.delete(change.key)
        // Build once at the first move. Later re-additions must survive until
        // another move of this book, in exactly the order the owner applied.
        if (byBook === undefined) {
          byBook = new Map<string, string[]>()
          for (const key of baseline.keys()) indexReceiptMember(byBook, key)
        }
        for (const key of byBook.get(change.key) ?? []) baseline.delete(key)
        byBook.delete(change.key)
        continue
      }
      if (change.value === '') baseline.delete(change.key)
      else {
        if (byBook !== undefined && !baseline.has(change.key)) indexReceiptMember(byBook, change.key)
        baseline.set(change.key, change.value)
      }
    }
    return { id: group.id, facts: group.facts, pending: group.pending, baseline: localValueRows(baseline),
      deferred: group.deferred, deferredRoots: group.deferredRoots }
  })
}

function endpointIdentity(draft: SyncConnectionDraft): string {
  return syncDigest(JSON.stringify([draft.directory, draft.username]))
}

function sameConnection(a: SyncConnectionDraft, b: SyncConnectionDraft): boolean {
  return a.directory === b.directory && a.username === b.username
}

function preserveStaged(state: SyncLocalDocument, intent: SyncCommitIntent): void {
  const records = state.stagedRecovery?.slice() ?? []
  const index = records.findIndex((entry: SyncStagedRecovery): boolean => entry.endpointIdentity === intent.connection.endpointIdentity &&
    entry.space === intent.connection.space)
  const groups = index < 0 ? [] : records[index].groups.slice()
  let staged = intent.staged
  if (staged === undefined && intent.sent) {
    // An early v4 prototype persisted only the proposed groups. Recover just
    // facts carrying local pending dots; never promote its whole remote merge
    // to an applied local receipt.
    staged = intent.connection.groups.filter((group: SyncGroupState): boolean => group.pending.length > 0)
      .map((group: SyncGroupState): SyncGroupState => {
        const pendingKeys = new Set<string>()
        const facts = syncGroupFacts(group)
        group.pending.forEach((item: SyncPendingEdit): void => {
          const fact = facts.find((entry: SyncFact): boolean => entry.key === item.key)
          if (fact === undefined || !syncObserves(fact.seen, item.version)) throw new Error('sync_recovery_required')
          pendingKeys.add(item.key)
        })
        return { id: group.id, facts: facts.filter((fact: SyncFact): boolean => pendingKeys.has(fact.key)),
          baseline: syncGroupBaseline(group).filter((item: SyncLocalValue): boolean => pendingKeys.has(item.key)),
          pending: group.pending.slice() }
      })
  }
  staged?.forEach((group: SyncGroupState): void => {
    const position = groups.findIndex((entry: SyncGroupState): boolean => entry.id === group.id)
    const merged = mergeStagedGroup(position < 0 ? undefined : groups[position], group)
    if (position < 0) groups.push(merged)
    else groups[position] = merged
  })
  if (groups.length > 0) {
    const record: SyncStagedRecovery = { endpointIdentity: intent.connection.endpointIdentity, space: intent.connection.space, groups }
    if (index < 0) records.push(record)
    else records[index] = record
  }
  state.stagedRecovery = records
}

function detachedIntent(intent: SyncCommitIntent, state: SyncLocalDocument): SyncCommitIntent {
  if (!intent.sent || intent.shared === true) preserveStaged(state, intent)
  const writer = state.publicationWriter ?? state.replica
  const waitingFence = state.replanIntents?.some((entry: SyncCommitIntent): boolean =>
    entry.commit?.startsWith('v4/' + writer + '/') === true) === true
  if (waitingFence && intent.sent && intent.commitBody !== undefined &&
    intent.commit?.startsWith('v4/' + writer + '/') === true) {
    // A writer with an outstanding exclusion must supersede every potentially
    // late attempt before it can be rotated safely.
    preserveStaged(state, intent)
    state.replanIntents = (state.replanIntents ?? []).filter((entry: SyncCommitIntent): boolean =>
      entry.commit !== intent.commit || entry.commitBody !== intent.commitBody).concat(intent)
  } else if (intent.sent && (intent.commit?.startsWith(writer + '/') || intent.commit?.startsWith('v4/' + writer + '/'))) {
    // A revoked scope seals an in-flight writer. The old PUT may still arrive.
    // A new writer keeps it independently visible and never reuses its sequence.
    state.publicationWriter = util.generateRandomUUID()
  }
  return { connection: intent.connection, expected: intent.expected, sent: intent.sent, detached: true, shared: intent.shared,
    groupRevisions: intent.groupRevisions, applies: intent.applies, commit: intent.commit, commitBody: intent.commitBody,
    writtenDatasets: intent.writtenDatasets, staged: intent.staged, pageDeltaCounter: intent.pageDeltaCounter }
}

export class DeviceSyncEngine {
  private readonly storage: DeviceSyncStorage
  private readonly owner: DeviceSyncOwner
  private readonly shardCache?: SyncShardCachePort
  private generation: number = 0
  private reviewGeneration: number = 0
  private probeGeneration: number = 0
  private readonly runningProbes: Set<string> = new Set<string>()
  private prepared?: PreparedSync
  private running?: Promise<void>
  private focusRunning?: Promise<SyncReadingWorkResult>
  lastRoundReadingPending?: boolean
  private appliedRemoteTag: string = ''
  private reconciledSharedHash: string = ''
  private reconciledSharedAt: number = 0
  private reconciledGeneration: number = -1
  private reconciledReadingPending: SyncPendingEdit[] = []
  lastRoundWasPageDelta: boolean = false
  private readingShardWriteScope: string = ''
  private readonly readingShardWrites = new Map<string, number>()
  private cache: Map<string, DatasetCache> = new Map()
  private cacheSize: number = 0
  private restoreInProgress: boolean = false
  private retiringLegacy: boolean = false
  private roundMetrics?: DeviceSyncMetrics
  private tested?: SyncConnectionDraft
  private restoreBefore?: SyncSavedConnection
  private restoreBeforeIntent?: SyncCommitIntent
  private restoreBeforeConfiguration?: SyncSavedConfiguration
  private readonly groupEpochs: Map<SyncGroup, number> = new Map()

  constructor(storage: DeviceSyncStorage, owner: DeviceSyncOwner, shardCache?: SyncShardCachePort) {
    this.storage = storage
    this.owner = owner
    this.shardCache = shardCache
  }

  active(): SyncSavedConnection | undefined {
    return this.storage.load().active
  }

  configuration(): SyncSavedConfiguration | SyncSavedConnection | undefined {
    const state = this.storage.load()
    // A pre-redesign first merge may have a durable accepted intent but no
    // active receipt yet. Keep its existing recovery permission, not a new form.
    return state.pendingConfiguration ?? state.active ??
      (state.intent !== undefined && !state.intent.detached ? state.intent.connection : undefined)
  }

  hasUnresolvedCommit(): boolean {
    const intent = this.storage.load().intent
    return intent !== undefined && !intent.detached
  }

  selection(): SyncGroup[] {
    const groups = this.storage.load().syncContents ?? this.configuration()?.selected ?? DEFAULT_GROUPS
    return selectedGroups(groups)
  }

  async connectionDraft(): Promise<SyncConnectionDraft | undefined> {
    const configuration = this.configuration()
    return configuration === undefined ? undefined : readSyncCredential(configuration.credential)
  }

  private guard(expected: number): SyncRequestGuard {
    return (): void => {
      if (this.generation !== expected || this.restoreInProgress) throw new Error('sync_connection_changed')
    }
  }

  isEnabled(): boolean { return this.configuration()?.enabled !== false }

  private requireEnabled(): void {
    if (!this.isEnabled()) throw new Error('sync_service_disabled')
  }

  private transferGuard(expected: number): SyncRequestGuard {
    const generationGuard = this.guard(expected)
    return (): void => { generationGuard(); this.requireEnabled() }
  }

  requestGuard(): SyncRequestGuard { return this.transferGuard(this.generation) }

  private updateStateDeferred(change: (state: SyncLocalDocument) => void): void {
    this.storage.updateDeferred(change)
  }

  // UI error ownership only: this guard grants no permission to send requests.
  stateGuard(): SyncRequestGuard { return this.guard(this.generation) }

  setEnabled(value: boolean): void {
    const pending = this.storage.load().pendingConfiguration
    if (pending !== undefined) {
      if (pending.enabled === value) return
      this.updateStateDeferred((state: SyncLocalDocument): void => {
        if (state.pendingConfiguration !== undefined) state.pendingConfiguration.enabled = value
      })
      this.generation++
      this.prepared = undefined
      return
    }
    if (this.active() === undefined) {
      const configuration = this.configuration()
      if (configuration === undefined || this.isEnabled() === value) return
      this.updateStateDeferred((state: SyncLocalDocument): void => {
        state.pendingConfiguration = { credential: configuration.credential, endpointIdentity: configuration.endpointIdentity,
          selected: configuration.selected.slice(), automatic: configuration.automatic, enabled: value }
      })
      this.generation++
      this.prepared = undefined
      return
    }
    if (this.isEnabled() === value) return
    this.updateStateDeferred((state: SyncLocalDocument): void => {
      if (state.active !== undefined) state.active.enabled = value
    })
    // Stop transfer callbacks, not local observation: paused deletes and unread
    // actions keep their original scope and cannot resurrect after resuming.
    this.generation++
    this.prepared = undefined
  }

  private configurationDraft(raw: SyncConnectionDraft): SyncConnectionDraft {
    const draft = checkedSyncDraft(raw)
    if (draft.directory !== 'https://dav.jianguoyun.com/dav') return draft
    // Apply the default only to a new root draft. Existing connection identities
    // and cleanup credentials keep their original directory.
    const endpoint = endpointIdentity(draft)
    if (this.configuration()?.endpointIdentity === endpoint ||
      this.storage.load().archives?.some((item: SyncSavedConnection): boolean => item.endpointIdentity === endpoint)) {
      return draft
    }
    draft.directory += '/Koma'
    return checkedSyncDraft(draft)
  }

  /** @throws 远端连接或探测失败时向调用入口传播。 */
  async testConnection(raw: SyncConnectionDraft, _input: SyncGroup[] = []): Promise<boolean> {
    const draft = this.configurationDraft(raw)
    this.tested = undefined
    const generationGuard = this.guard(this.generation)
    const probe = ++this.probeGeneration
    const guard = (): void => {
      generationGuard()
      if (this.probeGeneration !== probe) throw new Error('sync_connection_changed')
    }
    const credential = util.generateRandomUUID()
    const id = util.generateRandomUUID()
    const endpoint = endpointIdentity(draft)
    const active = this.active()
    const connection = active?.endpointIdentity === endpoint ? active :
      this.storage.load().archives?.find((entry: SyncSavedConnection): boolean => entry.endpointIdentity === endpoint)
    const provider = new DeviceSyncWebDav(draft, connection?.frontier, connection?.space, this.publicationWriter())
    this.runningProbes.add(credential)
    try {
      const cleaned = await provider.probe(id, guard, async (): Promise<void> => {
        // Keep recovery information only once the temporary files may be written.
        await this.storage.updateInBackground((state: SyncLocalDocument): boolean => {
          state.probes.push({ credential, id, collection: 5, includesHead: true })
          return true
        }, guard)
        await writeSyncCredential(credential, draft)
      })
      if (cleaned) {
        try { await this.retireProbe(credential) } catch (_error) {}
      }
      guard()
      this.tested = draft
    } finally {
      this.runningProbes.delete(credential)
    }
    // A connection test authorizes only the synthetic probe, even when these
    // credentials match an unacknowledged data commit. Recover that exact
    // commit only through an explicit sync/review action or enabled scheduling.
    return false
  }

  cancelConnectionTest(): void { this.probeGeneration++; this.tested = undefined }

  /** @throws 连接验证或配置保存失败时向调用入口传播。 */
  async saveConfiguration(raw: SyncConnectionDraft): Promise<void> {
    const draft = this.configurationDraft(raw)
    const guard = this.guard(this.generation)
    if (this.tested === undefined || !sameConnection(this.tested, draft) || this.tested.password !== draft.password) {
      await this.testConnection(draft)
    }
    guard()
    const credential = util.generateRandomUUID()
    this.rememberRetired(credential)
    try {
      await writeSyncCredential(credential, draft)
      guard()
      const endpoint = endpointIdentity(draft)
      const previous = this.configuration()
      const previousCredential = previous?.credential
      const selected = this.selection()
      await this.storage.updateInBackground((state: SyncLocalDocument): boolean => {
        state.syncContents = selected.slice()
        if (previous?.endpointIdentity === endpoint) {
          if (state.pendingConfiguration !== undefined) state.pendingConfiguration.credential = credential
          else if (state.active !== undefined) state.active.credential = credential
          else {
            state.pendingConfiguration = { credential, endpointIdentity: endpoint, selected: previous.selected.slice(),
              automatic: previous.automatic, enabled: previous.enabled !== false }
          }
        } else {
          if (state.active !== undefined) {
            const archive = copySyncConnection(state.active)
            archive.credential = ''
            archive.automatic = false
            state.archives = (state.archives ?? []).filter((item: SyncSavedConnection): boolean =>
              item.endpointIdentity !== archive.endpointIdentity).concat(archive)
          }
          state.active = undefined
          if (state.intent !== undefined) state.intent = detachedIntent(state.intent, state)
          state.pendingConfiguration = { credential, endpointIdentity: endpoint, selected: selected.slice(),
            automatic: true, enabled: false }
        }
        state.retiredCredentials = state.retiredCredentials?.filter((ref: string): boolean => ref !== credential)
        if (previousCredential !== undefined && previousCredential !== credential) {
          state.retiredCredentials = (state.retiredCredentials ?? []).concat(previousCredential)
        }
        return true
      }, guard)
      // Validation and AssetStore preparation precede this commit point. Only
      // successful persistence replaces the endpoint and invalidates old work.
      this.generation++
      this.prepared = undefined
      this.cache.clear()
      this.cacheSize = 0
      SYNC_GROUPS.forEach((group: SyncGroup): void => { this.groupEpochs.set(group, (this.groupEpochs.get(group) ?? 0) + 1) })
      if (previousCredential !== undefined) await this.removeUnusedCredential(previousCredential).catch((): void => {})
    } catch (error) {
      await this.removeUnusedCredential(credential).catch((): void => {})
      throw error as Error
    }
  }

  beginReview(): SyncReviewPermit { return { generation: this.generation, review: ++this.reviewGeneration } }

  reviewRequestGuard(permit: SyncReviewPermit): SyncRequestGuard {
    return this.reviewGuard(permit.generation, permit.review, true)
  }

  /** @throws 配置读取或同步预览准备失败时向调用入口传播。 */
  async prepareSaved(input: SyncGroup[], permit: SyncReviewPermit = this.beginReview()): Promise<SyncPreview> {
    // Bind cancellation before AssetStore can yield. A Back during this read
    // must not let the late continuation manufacture a new review permission.
    const guard = this.reviewRequestGuard(permit)
    guard()
    const draft = await this.connectionDraft()
    guard()
    if (draft === undefined) throw new Error('sync_not_configured')
    return this.prepare(draft, input, true, permit.review)
  }

  private reviewGuard(generation: number, review: number, activate: boolean): SyncRequestGuard {
    const guard = activate ? this.guard(generation) : this.transferGuard(generation)
    return (): void => {
      guard()
      if (this.reviewGeneration !== review) throw new Error('sync_preview_changed')
    }
  }

  async cleanProbes(): Promise<void> {
    if (!this.isEnabled()) return
    const guard = this.guard(this.generation)
    const retired = this.storage.load().retiredCredentials ?? []
    for (const ref of retired) {
      try {
        await this.removeUnusedCredential(ref)
      } catch (_error) {
      }
    }
    for (const row of this.storage.load().probes) {
      if (this.runningProbes.has(row.credential)) continue
      try {
        const provider = new DeviceSyncWebDav(await readSyncCredential(row.credential))
        await provider.cleanProbe(row.id, guard, row.collection !== 2 && row.collection !== 5, row.collection, row.includesHead === true)
        await this.retireProbe(row.credential)
      } catch (_error) {
      }
    }
  }

  private async retireProbe(credential: string): Promise<void> {
    await clearSyncCredential(credential)
    this.updateStateDeferred((state: SyncLocalDocument): void => {
      state.probes = state.probes.filter((row: SyncProbeRecord): boolean => row.credential !== credential)
    })
  }

  /** @throws 未完成提交恢复或预览准备失败时向调用入口传播。 */
  async prepare(raw: SyncConnectionDraft, input: SyncGroup[], savedReview: boolean = false, reviewPermit?: number): Promise<SyncPreview> {
    if (reviewPermit !== undefined && reviewPermit !== this.reviewGeneration) throw new Error('sync_preview_changed')
    this.prepared = undefined
    const draft = this.configurationDraft(raw)
    const review = reviewPermit ?? ++this.reviewGeneration
    const outstanding = this.storage.load().intent
    if (savedReview && this.isEnabled() && outstanding !== undefined && !outstanding.detached &&
      outstanding.connection.endpointIdentity === endpointIdentity(draft)) {
      // A review must not overwrite a sent attempt which may still arrive.
      // A paused service stays read-only until the user confirms activation.
      await this.recoverIntent(savedReview, this.reviewGuard(this.generation, review, true))
      if (reviewPermit !== undefined && reviewPermit !== this.reviewGeneration) throw new Error('sync_preview_changed')
    }
    const configuration = this.configuration()
    const activate = savedReview && configuration?.endpointIdentity === endpointIdentity(draft) &&
      (this.storage.load().pendingConfiguration !== undefined || syncRequiresExplicitReview(this.active()))
    if (!activate) this.requireEnabled()
    const selected = selectedGroups(input)
    if (selected.length === 0) throw new Error('sync_select_contents')
    const generation = this.generation
    const counter = this.storage.load().counter
    const guard = this.reviewGuard(generation, review, activate)
    const connection = this.active()
    const saved = connection === undefined ? undefined : await this.connectionDraft()
    const archived = this.storage.load().archives?.find((entry: SyncSavedConnection): boolean =>
      entry.endpointIdentity === endpointIdentity(draft))
    const matching = connection !== undefined && saved !== undefined && sameConnection(draft, saved) ? connection : undefined
    const existingHeader = matching ?? archived
    if (!(savedReview && configuration?.endpointIdentity === endpointIdentity(draft)) &&
      (existingHeader === undefined || existingHeader.credential === '') && (this.tested === undefined || !sameConnection(draft, this.tested) ||
      draft.password !== this.tested.password)) throw new Error('sync_test_required')
    const existing = matching ?? await openSyncArchive(archived)
    guard()
    const writer = (!savedReview || !this.isEnabled()) && outstanding?.sent === true && !outstanding.detached &&
      outstanding.commit?.startsWith('v4/' + this.publicationWriter() + '/') === true ?
      util.generateRandomUUID() : this.publicationWriter()
    if (writer !== this.publicationWriter() && (this.storage.load().replanIntents ?? []).some((entry: SyncCommitIntent): boolean =>
      entry.commit?.startsWith('v4/' + this.publicationWriter() + '/') === true)) throw new Error('sync_remote_result_unknown')
    const provider = new DeviceSyncWebDav(draft, existing?.frontier, existing?.space, writer)
    this.configureReplans(provider, endpointIdentity(draft))
    let remote: SyncRemoteManifest | undefined
    let groups: PreparedGroup[] = []
    for (let attempt = 0; attempt < 3; attempt++) {
      try {
        const candidate = await provider.readSyncState(guard)
        this.checkHighWater(existing, candidate)
        if (candidate.manifest?.maintenance === true) throw new Error('sync_maintenance_running')
        const loaded = await this.prepareGroups(provider, selected, existing, candidate.manifest, guard, true, candidate,
          false, undefined, endpointIdentity(draft))
        remote = candidate
        groups = loaded
        break
      } catch (error) {
        guard()
        if ((error as Error).message !== 'sync_remote_changed') throw error as Error
      }
    }
    if (remote === undefined) throw new Error('sync_remote_changed')
    const preview = this.summarize(groups, existing === undefined)
    preview.destination = draft.directory + (draft.username ? '\n' + draft.username : '')
    preview.migration = remote.legacyHash !== undefined || (existing !== undefined && existing.frontier === undefined)
    if (remote.manifest !== undefined) {
      preview.earlierUnconfirmed = this.unconfirmedFromEarlierConnection(
        endpointIdentity(draft), remote.manifest.space, groups)
    }
    guard()
    if (this.storage.load().counter !== counter) throw new Error('sync_preview_changed')
    const prepared: PreparedSync = { preview, generation, counter, draft, connection: existing, remote, selected, groups,
      reviewGeneration: review, activate, writer,
      credential: savedReview && configuration?.endpointIdentity === endpointIdentity(draft) ? configuration.credential : undefined }
    prepared.preview = this.projectPreview(prepared, [])
    this.prepared = prepared
    return prepared.preview
  }

  previewChoices(token: string, choices: SyncMergeChoice[]): SyncPreview {
    const prepared = this.prepared
    if (prepared === undefined || prepared.preview.token !== token || this.storage.load().counter !== prepared.counter) {
      throw new Error('sync_preview_changed')
    }
    this.reviewGuard(prepared.generation, prepared.reviewGeneration, prepared.activate)()
    prepared.preview = this.projectPreview(prepared, choices)
    return prepared.preview
  }

  private projectPreview(prepared: PreparedSync, choices: SyncMergeChoice[]): SyncPreview {
    // Read the same in-memory merge plan used by confirm. This projection skips
    // shard encoding/hashing and never allocates durable operation versions.
    const space = prepared.remote.manifest?.space ?? prepared.connection?.space ??
      new DeviceSyncWebDav(prepared.draft).spaceId()
    const state = this.storage.load()
    const plan = planDeviceSync(prepared.groups, prepared.remote.manifest, choices, space, true, state.replica, state.counter)
    const removals: SyncPreviewRemoval[] = []
    const groups = prepared.preview.groups.map((summary: SyncPreviewGroup): SyncPreviewGroup => {
      const input = prepared.groups.find((item: PreparedGroup): boolean => item.id === summary.group)
      const output = plan.groups.find((item: SyncGroupState): boolean => item.id === summary.group)
      if (input === undefined || output === undefined) return summary
      const remote = bySyncFact(input.remote)
      const local = byLocalValue(input.local.values)
      const before = byLocalValue(input.previous?.baseline ?? [])
      let upload = 0
      let download = 0
      let remove = 0
      let retained = 0
      const removed = (key: string, value: string, target: 'local' | 'remote'): void => {
        let label = input.local.labels?.[key]
        const parts = syncKeyParts(key)
        if (label === undefined && ['position', 'read', 'bookmark'].includes(parts[0])) {
          const recentKey = syncKey(['recent', parts[1], parts[2]])
          const recent = local.get(recentKey) ?? before.get(recentKey)
          if (recent !== undefined) {
            const metadata = JSON.parse(recent) as SyncRecentValue
            label = metadata.title + ' · ' + (metadata.chapter === parts[3] ? metadata.chapterTitle || parts[3] : parts[3])
          }
        }
        removals.push({ group: input.id, key, value, label, choices: [], target })
        remove++
      }
      const deferred = new Set<string>(output.deferred ?? [])
      const protectedKeys = new Set<string>(input.local.protectedKeys ?? [])
      output.facts.forEach((fact: SyncFact): void => {
        if (deferred.has(fact.key) || protectedKeys.has(fact.key)) return
        if (syncVisibleValue(fact) === undefined && local.has(fact.key) &&
          input.local.retainedDeletionKeys?.includes(fact.key)) retained++
        const prior = remote.get(fact.key)
        if (JSON.stringify(fact) === JSON.stringify(prior)) return
        const value = syncGroupVisibleValue(input.id, fact)
        const remoteValue = prior === undefined ? undefined : syncGroupVisibleValue(input.id, prior)
        if ((value === undefined || shelfMoveValue(input.id, fact.key, value)) &&
          remoteValue !== undefined && !shelfMoveValue(input.id, fact.key, remoteValue)) removed(fact.key, remoteValue, 'remote')
        else if (value !== undefined) upload++
      })
      const apply = plan.applies.find((item: SyncApplyGroup): boolean => item.group === input.id)
      apply?.changes.forEach((change: SyncLocalValue): void => {
        if (change.value === '' || shelfMoveValue(input.id, change.key, change.value)) {
          removed(change.key, local.get(change.key) ?? before.get(change.key) ?? '', 'local')
        }
        else download++
      })
      return { group: summary.group, upload, download, remove, skipped: summary.skipped,
        readingOutsideScope: summary.readingOutsideScope,
        deferred: output.deferredRoots?.length ?? 0, retained, dependent: summary.dependent }
    })
    return { token: prepared.preview.token, destination: prepared.preview.destination, groups, removals, conflicts: prepared.preview.conflicts,
      freshConnection: prepared.preview.freshConnection, categories: prepared.preview.categories,
      beforeRestore: prepared.preview.beforeRestore, earlierUnconfirmed: prepared.preview.earlierUnconfirmed,
      migration: prepared.preview.migration }
  }

  discardPreview(token?: string): void {
    if (token === undefined || this.prepared?.preview.token === token) {
      this.prepared = undefined
      this.reviewGeneration++
    }
  }

  confirm(token: string, choices: SyncMergeChoice[]): Promise<void> {
    if (this.running !== undefined || this.focusRunning !== undefined) return Promise.reject(new Error('sync_already_running'))
    const prepared = this.prepared
    this.prepared = undefined
    if (prepared === undefined || prepared.preview.token !== token) return Promise.reject(new Error('sync_preview_changed'))
    // ArkUI observes the selection array and its items. Capture plain values
    // at confirmation so TaskPool can serialize them after the remote checks.
    const confirmedChoices: SyncMergeChoice[] = []
    for (const choice of choices) {
      confirmedChoices.push({ group: choice.group, key: choice.key, useLocal: choice.useLocal,
        useBeforeRestore: choice.useBeforeRestore })
    }
    return this.start((): Promise<void> => this.confirmPrepared(prepared, confirmedChoices))
  }

  /** @throws 远端状态读取或合并确认失败时向同步流程传播。 */
  private async confirmPrepared(prepared: PreparedSync, choices: SyncMergeChoice[]): Promise<void> {
    if (!prepared.activate) this.requireEnabled()
    const guard = this.reviewGuard(prepared.generation, prepared.reviewGeneration, prepared.activate)
    const provider = new DeviceSyncWebDav(prepared.draft, prepared.connection?.frontier, prepared.connection?.space, prepared.writer)
    this.configureReplans(provider, endpointIdentity(prepared.draft))
    const current = await provider.readSyncState(guard, prepared.remote.etag)
    if (current.etag !== prepared.remote.etag || current.hash !== prepared.remote.hash) {
      throw new Error('sync_preview_changed')
    }
    await this.assertRevisions(prepared.groups.map((row: PreparedGroup): SyncOwnerRevision => ({ group: row.id, revision: row.local.revision })))
    guard()
    const credential = prepared.credential ?? util.generateRandomUUID()
    if (prepared.credential === undefined) {
      this.rememberRetired(credential)
      await writeSyncCredential(credential, prepared.draft)
    }
    try {
      guard()
      if (this.storage.load().counter !== prepared.counter) throw new Error('sync_preview_changed')
      if (prepared.writer !== this.publicationWriter()) {
        await this.storage.updateInBackground((state: SyncLocalDocument): boolean => {
          if (state.intent === undefined || !state.intent.sent || state.intent.detached ||
            !state.intent.commit?.startsWith('v4/' + (state.publicationWriter ?? state.replica) + '/')) {
            throw new Error('sync_preview_changed')
          }
          state.intent = detachedIntent(state.intent, state)
          state.publicationWriter = prepared.writer
          return true
        }, guard)
      }
      const proposal = await this.preparePlan(prepared.groups, current, choices, provider.spaceId(), guard,
        endpointIdentity(prepared.draft))
      if (!current.writer && current.legacyHash !== undefined && !proposal.publish) {
        proposal.publish = true
        proposal.manifest.revision++
      }
      await this.execute(provider, prepared.connection, credential, prepared.selected, current, proposal, guard, true,
        endpointIdentity(prepared.draft), prepared.groups, prepared.activate)
      this.retireLegacy(prepared.draft, proposal.manifest, guard)
    } catch (error) {
      await this.removeUnusedCredential(credential)
      throw error as Error
    }
  }

  syncNow(probeOnly: boolean = false, pageDelta?: SyncPageDelta): Promise<void> {
    if (this.running !== undefined) return this.running
    if (this.focusRunning !== undefined) return this.focusRunning.then((): Promise<void> => this.syncNow(probeOnly))
    return this.start((): Promise<void> => this.runActive(probeOnly, pageDelta))
  }

  private start(work: () => Promise<void>): Promise<void> {
    const pending = work().finally((): void => { this.running = undefined })
    this.running = pending
    return pending
  }

  private async runActive(probeOnly: boolean, pageDelta?: SyncPageDelta): Promise<void> {
    const metrics = new DeviceSyncMetrics(syncMetricUptime())
    this.roundMetrics = metrics
    try { await this.runActiveCore(probeOnly, pageDelta) } catch (error) {
      this.appliedRemoteTag = ''
      throw error as Error
    } finally {
      this.roundMetrics = undefined
      try {
        const report: SyncRoundLog = { mode: this.lastRoundWasPageDelta ? 'page-delta' : probeOnly ? 'probe' : 'full',
          metrics: metrics.snapshot(syncMetricUptime()) }
        console.info('[KomaSyncRound] ' + JSON.stringify(report))
      } catch (_error) {}
    }
  }

  private remoteTag(configured: SyncSavedConfiguration | SyncSavedConnection, remote: SyncRemoteManifest,
    counter: number): string {
    return JSON.stringify([this.generation, configured.endpointIdentity, configured.selected, remote.etag, remote.hash, counter])
  }

  /** @throws 未完成提交恢复或同步轮次执行失败时向轮次控制流程传播。 */
  private async runActiveCore(probeOnly: boolean, pageDelta?: SyncPageDelta): Promise<void> {
    this.lastRoundReadingPending = undefined
    this.lastRoundWasPageDelta = false
    this.requireEnabled()
    if (this.storage.load().intent !== undefined) {
      this.reconciledSharedHash = ''
      this.appliedRemoteTag = ''
    }
    await this.recoverIntent()
    const configured = this.configuration()
    if (configured === undefined || configured.selected.length === 0) throw new Error('sync_select_contents')
    const active = this.active()
    if (active?.restoreReview === true && syncRequiresExplicitReview(active)) throw new Error('sync_review_required')
    const guard = this.transferGuard(this.generation)
    const connection = active ?? await openSyncArchive(this.storage.load().archives?.find((item: SyncSavedConnection): boolean =>
      item.endpointIdentity === configured.endpointIdentity))
    guard()
    const draft = await readSyncCredential(configured.credential)
    guard()
    const provider = new DeviceSyncWebDav(draft, connection?.frontier, connection?.space, this.publicationWriter())
    this.configureReplans(provider, configured.endpointIdentity)
    try {
      for (let attempt = 0; attempt < 3; attempt++) {
        if (attempt > 0) {
          await this.recoverIntent()
          this.configureReplans(provider, configured.endpointIdentity)
        }
        let remote: SyncRemoteManifest
        try {
          remote = await provider.readSyncState(guard)
        } catch (error) {
          guard()
          if ((error as Error).message === 'sync_remote_changed') continue
          throw error as Error
        }
        const writeScope = `${this.generation}/${remote.manifest?.space}/${remote.manifest?.epoch}`
        if (this.readingShardWriteScope !== writeScope) {
          this.readingShardWriteScope = writeScope
          this.readingShardWrites.clear()
        }
        const reconciledHead = remote.hash === this.reconciledSharedHash && this.reconciledGeneration === this.generation
        const appliedTag = this.remoteTag(configured, remote, this.storage.load().counter)
        if (probeOnly && active !== undefined && !remote.warning) {
          const matches = appliedTag === this.appliedRemoteTag
          let pending = 0
          let heldReading = 0
          for (const group of active.groups) {
            if (!configured.selected.includes(group.id)) continue
            pending += group.pending.length
            if (matches && remote.sharedHeads !== undefined && group.id === 'reading' && group.pending.length > 0) {
              // The successful plan held these reading conflicts. Repeating
              // the same merge cannot resolve them until an input changes.
              const held = new Set<string>(group.deferred ?? [])
              heldReading += group.pending.filter((edit: SyncPendingEdit): boolean => held.has(edit.key)).length
            }
          }
          if (matches && pending === heldReading) {
            if (remote.manifest !== undefined) this.retireLegacy(draft, remote.manifest, guard)
            if (remote.sharedHeads !== undefined) provider.scheduleSharedCollection(guard)
            this.scheduleSharedRepair(provider, remote, configured.selected, guard)
            hiTraceMeter.traceByValue('KomaDeviceSyncUnchangedProbe', 1)
            if (heldReading > 0) hiTraceMeter.traceByValue('KomaDeviceSyncProbeHeldReadingEdits', heldReading)
            return
          }
          hiTraceMeter.traceByValue('KomaDeviceSyncProbePendingEdits', pending)
          hiTraceMeter.traceByValue('KomaDeviceSyncProbeHeldReadingEdits', heldReading)
          hiTraceMeter.traceByValue('KomaDeviceSyncProbeReceiptMatched', matches ? 1 : 0)
        }
        this.checkHighWater(this.active(), remote)
        if (attempt === 0 && pageDelta !== undefined) {
          try {
            const delta = await this.preparePageDelta(provider, remote, pageDelta, guard)
            if (delta !== undefined) {
              const receipt = await this.execute(provider, this.active(), configured.credential, configured.selected, remote,
                delta, guard, false, configured.endpointIdentity, [], false, delta.counter)
              for (const object of delta.objects) {
                const ref = object.ref
                if (ref.bytes > SYNC_READING_HOT_SHARD_BYTES) {
                  this.readingShardWrites.set(ref.bucket, (this.readingShardWrites.get(ref.bucket) ?? 0) + 1)
                }
              }
              this.lastRoundWasPageDelta = true
              this.reconciledSharedHash = this.active()?.manifestHash ?? ''
              this.appliedRemoteTag = ''
              this.scheduleSharedRepair(provider, receipt, configured.selected, guard)
              this.retireLegacy(draft, delta.manifest, guard)
              return
            }
          } catch (error) {
            const reason = (error as Error).message
            if (reason !== 'sync_remote_changed' && reason !== 'sync_local_changed' && reason !== 'sync_preview_changed') {
              throw error as Error
            }
            this.reconciledSharedHash = ''
            continue
          }
        }
        this.reconciledSharedHash = ''
        if (remote.manifest?.maintenance === true) {
          remote = await this.finishMaintenance(provider, remote, guard)
        }
        this.checkHighWater(this.active(), remote)
        await this.rememberRemote(provider.spaceId(), remote, guard)
        if (active !== undefined) this.scheduleSharedRepair(provider, remote, configured.selected, guard)
        if (remote.manifest?.maintenance === true) throw new Error('sync_maintenance_running')
        const counter = this.storage.load().counter
        const groupErrors: SyncGroupError[] = []
        let groups: PreparedGroup[]
        try {
          groups = await this.prepareGroups(provider, configured.selected, this.active() ?? connection,
            remote.manifest, guard, true, remote, true, groupErrors, configured.endpointIdentity)
        } catch (error) {
          guard()
          if ((error as Error).message === 'sync_remote_changed') continue
          throw error as Error
        }
        if (counter !== this.storage.load().counter) continue
        const hot = reconciledHead && pageDelta !== undefined && remote.sharedHeads?.length === 1 &&
          !remote.warning && groupErrors.length === 0 && groups.some((row: PreparedGroup): boolean =>
            row.id === 'reading' && row.degraded !== true) ? this.takeHotReadingShard(remote.manifest) : undefined
        let proposal = await this.preparePlan(groups, remote, [], provider.spaceId(), guard, configured.endpointIdentity, hot?.bucket)
        if (counter !== this.storage.load().counter) continue
        const rejected = new Set<SyncGroup>()
        for (const apply of proposal.applies) {
          try { await this.owner.validateChanges?.(apply) } catch (error) {
            guard()
            rejected.add(apply.group)
            groupErrors.push(new SyncGroupError(apply.group, (error as Error).message))
          }
        }
        if (rejected.size > 0) {
          groups = groups.filter((row: PreparedGroup): boolean => !rejected.has(row.id))
          proposal = await this.preparePlan(groups, remote, [], provider.spaceId(), guard, configured.endpointIdentity)
          if (counter !== this.storage.load().counter) continue
        }
        // A group waiting on a local write must not hide another group's failure.
        const groupError = groupErrors.find((error: SyncGroupError): boolean => error.message !== 'sync_local_busy') ?? groupErrors[0]
        if (groups.length === 0 && groupError !== undefined) throw groupError
        try {
          const publishStarted = syncMetricUptime()
          const receipt = await this.execute(provider, this.active() ?? connection, configured.credential, configured.selected, remote,
            proposal, guard, false, configured.endpointIdentity, [], active === undefined)
          guard()
          if (hot !== undefined && rejected.size === 0) {
            const prefix = hot.bucket + (hot.bucket.split('-').length === 2 ? '-' : '')
            const split = proposal.objects.filter((object: SyncObject): boolean => object.dataset === writeDatasetId('reading') &&
              object.ref.bucket !== hot.bucket && object.ref.bucket.startsWith(prefix))
            if (split.length > 1) {
              hiTraceMeter.traceByValue('KomaDeviceSyncReadingSplitSourceBytes', hot.bytes)
              hiTraceMeter.traceByValue('KomaDeviceSyncReadingSplitObjects', split.length)
              hiTraceMeter.traceByValue('KomaDeviceSyncReadingSplitUploadBytes',
                split.reduce((bytes: number, object: SyncObject): number => bytes + object.ref.bytes, 0))
              hiTraceMeter.traceByValue('KomaDeviceSyncReadingSplitCommitMs', syncMetricUptime() - publishStarted)
            }
          }
          if (remote.warning) throw new Error(remote.warning)
          if (groupError !== undefined) throw new SyncGroupError(groupError.group, 'sync_partial:' + groupError.message)
          const changed = appliedTag !== this.appliedRemoteTag
          // The shared write verified its exact head and committed the owner
          // receipt. A later probe still reads the remote head before reusing
          // it. Concurrent heads and changes to the local owner need a full round.
          const coverUnavailable = groups.some((group: PreparedGroup): boolean => group.coverUnavailable === true)
          if (coverUnavailable) hiTraceMeter.traceByValue('KomaDeviceSyncProbeCoverUnavailable', 1)
          this.appliedRemoteTag = coverUnavailable ||
            (proposal.publish && receipt.sharedHeads === undefined) ? '' : this.remoteTag(configured, receipt, proposal.counter)
          if (remote.sharedHeads !== undefined && groups.every((group: PreparedGroup): boolean =>
            group.coverUnavailable !== true && group.degraded !== true)) {
            const reconciled = this.active()
            this.reconciledSharedHash = reconciled?.manifestHash ?? ''
            this.reconciledSharedAt = syncMetricUptime()
            this.reconciledGeneration = this.generation
            this.reconciledReadingPending = reconciled?.groups.find((row: SyncGroupState): boolean => row.id === 'reading')?.pending ?? []
          }
          this.retireLegacy(draft, proposal.manifest, guard)
          if (remote.sharedHeads !== undefined) provider.scheduleSharedCollection(guard, changed)
          return
        } catch (error) {
          const code = (error as Error).message
          if (code !== 'sync_remote_changed' && (code !== 'sync_local_changed' || attempt === 2)) throw error as Error
        }
      }
      throw new Error('sync_remote_changed')
    } catch (error) {
      guard()
      const active = this.active()
      if (active !== undefined) {
        try {
          await this.storage.updateInBackground((state: SyncLocalDocument): boolean => {
            if (state.active === undefined || state.active.lastError === (error as Error).message) return false
            state.active.lastError = (error as Error).message
            return true
          }, guard)
        } catch (_statusWriteError) {
          // A storage failure can also prevent saving this status. Report the
          // original sync failure and leave the pending intent available.
          guard()
        }
      }
      throw error as Error
    }
  }

  private takeHotReadingShard(manifest: SyncManifest | undefined): SyncShardRef | undefined {
    const refs = groupDatasets(manifest, 'reading')
    if (refs.length !== 1 || refs[0].id !== writeDatasetId('reading')) return undefined
    const ref = refs[0].shards.find((entry: SyncShardRef): boolean => entry.immutable !== undefined &&
      entry.bytes > SYNC_READING_HOT_SHARD_BYTES && (this.readingShardWrites.get(entry.bucket) ?? 0) >= SYNC_READING_HOT_SHARD_WRITES)
    // After a failed attempt, ordinary page writes can proceed before trying
    // another split. A failed optimization must not gate future publications.
    if (ref !== undefined) this.readingShardWrites.delete(ref.bucket)
    return ref
  }

  /** @throws 增量计划准备或校验失败时交由同步轮次处理，不发布不完整计划。 */
  private async preparePageDelta(provider: DeviceSyncWebDav, remote: SyncRemoteManifest,
    request: SyncPageDelta, guard: SyncRequestGuard): Promise<ProposedSync | undefined> {
    if (request.versions.length === 0) return undefined
    const manifest = remote.manifest
    const state = this.storage.load()
    const active = state.active
    // Trust only a complete, healthy v5 reconciliation from this process.
    // The live head check still runs on every round and publication.
    if (manifest === undefined || manifest.maintenance || remote.warning || remote.sharedHeads?.length !== 1) {
      return pageDeltaFallback('head')
    }
    if (remote.hash !== this.reconciledSharedHash || this.reconciledGeneration !== this.generation ||
      syncMetricUptime() - this.reconciledSharedAt >= SYNC_PAGE_DELTA_RECONCILE_MS) return pageDeltaFallback('reconcile')
    if (active === undefined || active.manifestHash !== remote.hash || active.lastError || syncRequiresExplicitReview(active)) {
      return pageDeltaFallback('connection')
    }
    if (active.restoreReview || state.intent !== undefined || state.pendingConfiguration !== undefined ||
      state.stagedRecovery?.some((entry: SyncStagedRecovery): boolean => entry.space === active.space) ||
      state.readingRestoreCandidates?.some((entry: SyncReadingRestoreCandidate): boolean => entry.space === active.space)) {
      return pageDeltaFallback('recovery')
    }
    if (!request.isCurrent() || request.versions.length !== 1) return pageDeltaFallback('capture')
    const reading = active.groups.find((row: SyncGroupState): boolean => row.id === 'reading')
    if (reading === undefined ||
      active.groups.some((row: SyncGroupState): boolean => row.id !== 'reading' && row.pending.length > 0)) {
      return pageDeltaFallback('pending')
    }
    const version = request.versions[0]
    const currentCapture = (entry: SyncPendingEdit): boolean =>
      entry.version.replica === version.replica && entry.version.sequence === version.sequence
    const edits = reading.pending.filter(currentCapture)
    const position = edits.find((entry: SyncPendingEdit): boolean => entry.key.startsWith('["position",'))
    const recent = edits.find((entry: SyncPendingEdit): boolean => entry.key.startsWith('["recent",'))
    if (edits.length !== 2 || position === undefined || recent === undefined ||
      syncBucketKey(position.key) !== syncBucketKey(recent.key)) return pageDeltaFallback('edit')
    await prepareSyncGroup(reading, new DeviceSyncSliceBudget(guard))
    guard()
    if (this.storage.load() !== state) return pageDeltaFallback('capture')
    const pending = reading.pending.filter((entry: SyncPendingEdit): boolean => !currentCapture(entry))
    const editedKey = (key: string): boolean => key === position.key || key === recent.key
    // The full planner can hold one older chapter independently of the
    // current position. The leaf rewrite also proves that neither version of
    // the shared recent record points at that older chapter.
    if (pending.some((entry: SyncPendingEdit): boolean => editedKey(entry.key) ||
      !this.reconciledReadingPending.some((old: SyncPendingEdit): boolean => old.key === entry.key &&
        old.version.replica === entry.version.replica && old.version.sequence === entry.version.sequence))) {
      return pageDeltaFallback('pending-edit')
    }
    if (reading.deferred?.some(editedKey)) return pageDeltaFallback('conflict-key')
    if (state.blockedReadings?.some((entry: SyncBlockedReading): boolean => entry.capture.space === active.space &&
      syncKey(['position', entry.capture.source, entry.capture.work, entry.capture.chapterId]) === position.key)) {
      return pageDeltaFallback('blocked-capture')
    }
    const refs = groupDatasets(manifest, 'reading')
    const dataset = refs[0]
    if (refs.length !== 1 || dataset.id !== writeDatasetId('reading') || dataset.schema !== 1 ||
      dataset.shards.some((ref: SyncShardRef): boolean => ref.immutable === undefined)) return pageDeltaFallback('dataset')
    const affected = new Map<string, SyncFact[]>()
    for (const entry of edits) {
      const fact = reading.facts.find((value: SyncFact): boolean => value.key === entry.key)
      const matching = dataset.shards.filter((ref: SyncShardRef): boolean =>
        sharedSyncShardContains(dataset.id, ref, entry.key, syncBucketKey))
      if (fact === undefined || matching.length !== 1 || fact.barriers.length > 0 || fact.cleared.length > 0 ||
        !syncVisibleHeads(fact).some((head: SyncEdit): boolean =>
          head.version.replica === version.replica && head.version.sequence === version.sequence)) return pageDeltaFallback('fact')
      const bucket = matching[0].bucket
      const updates = affected.get(bucket) ?? []
      updates.push(fact)
      affected.set(bucket, updates)
    }
    const objects: SyncObject[] = []
    const shards: SyncShardRef[] = []
    let rowsRead = 0
    provider.beginShardReadRound()
    for (const ref of dataset.shards) {
      const updates = affected.get(ref.bucket)
      if (updates === undefined) {
        shards.push(ref)
        continue
      }
      let rows: SyncFact[]
      try {
        rows = await this.loadDataset(provider, { id: dataset.id, schema: dataset.schema, shards: [ref] }, guard, 'reading')
      } catch (error) {
        guard()
        if (this.damagedGroup(error as Error)) return pageDeltaFallback('damaged-shard')
        throw error as Error
      }
      rowsRead += rows.length
      const patched = await taskpool.execute(buildPageDeltaShard, dataset.id, ref, rows, updates, manifest.epoch) as SyncDataset | undefined
      guard()
      if (patched === undefined || patched.objects.length === 0) return pageDeltaFallback('shard-merge')
      shards.push(...patched.ref.shards)
      objects.push(...patched.objects)
    }
    const current = this.storage.load()
    if (!request.isCurrent() || current.counter !== state.counter || current.active?.groups.find(
      (row: SyncGroupState): boolean => row.id === 'reading') !== reading) return pageDeltaFallback('local-race')
    const next = copySyncManifest(manifest)
    next.revision++
    next.datasets = manifest.datasets.map((ref: SyncDatasetRef): SyncDatasetRef =>
      ref === dataset ? { id: ref.id, schema: ref.schema, shards } : ref)
    // These captured edits are already durable in the owner. The regular
    // intent and receipt protocol acknowledges them without rewriting owner rows.
    const remaining: SyncGroupState = { id: reading.id, facts: reading.facts, baseline: reading.baseline,
      pending, deferred: reading.deferred, deferredRoots: reading.deferredRoots }
    hiTraceMeter.traceByValue('KomaDeviceSyncPageDeltaRows', rowsRead)
    hiTraceMeter.traceByValue('KomaDeviceSyncPageDeltaShards', affected.size)
    hiTraceMeter.traceByValue('KomaDeviceSyncPageDeltaUploadBytes',
      objects.reduce((bytes: number, object: SyncObject): number => bytes + object.ref.bytes, 0))
    return { manifest: next, objects, groups: [reading], remaining: [remaining], staged: [], applies: [], revisions: [],
      initialCounter: state.counter, counter: state.counter, publish: true }
  }


  async syncReadingWork(source: string, work: string, saved?: SyncReadingWorkProgress,
    requestGuard?: SyncRequestGuard): Promise<SyncReadingWorkResult> {
    if (this.running !== undefined || this.focusRunning !== undefined) throw new Error('sync_already_running')
    this.requireEnabled()
    const active = this.active()
    if (active === undefined || !active.selected.includes('reading') || active.enabled === false ||
      (active.restoreReview === true && syncRequiresExplicitReview(active))) return { applied: false }
    const generation = this.generation
    const transfer = this.transferGuard(generation)
    const guard = (): void => { transfer(); requestGuard?.() }
    const pending = this.runReadingWork(source, work, guard, saved).finally((): void => { this.focusRunning = undefined })
    this.focusRunning = pending
    return pending
  }

  private async runReadingWork(source: string, work: string, guard: SyncRequestGuard,
    saved?: SyncReadingWorkProgress): Promise<SyncReadingWorkResult> {
    let remoteFacts: SyncFact[] | undefined
    for (let attempt = 0; attempt < 3; attempt++) {
      try {
        remoteFacts = await this.readReadingWorkFocus(source, work, guard)
        break
      } catch (error) {
        guard()
        if ((error as Error).message !== 'sync_remote_changed') throw error as Error
      }
    }
    if (remoteFacts === undefined) throw new Error('sync_remote_changed')
    if (remoteFacts.length === 0) return { applied: false }
    const current = this.active()?.groups.find((group: SyncGroupState): boolean => group.id === 'reading')
    await prepareSyncGroup(current, new DeviceSyncSliceBudget(guard))
    guard()
    const localFacts = current?.facts ?? []
    const workKey = syncKey([source, work])
    const pending = (current?.pending ?? []).filter((item: SyncPendingEdit): boolean => {
      const parts = syncKeyParts(item.key)
      return (parts[0] === 'recent' || parts[0] === 'position') && parts[1] === source && parts[2] === work
    })
    const localWork = localFacts.filter((fact: SyncFact): boolean => syncBucketKey(fact.key) === workKey)
      .map((fact: SyncFact): SyncFact => {
        const visible = syncVisibleHeads(fact)
        const pendingHeads = visible.filter((head: SyncEdit): boolean => pending.some((item: SyncPendingEdit): boolean =>
          item.key === fact.key && item.version.replica === head.version.replica && item.version.sequence === head.version.sequence))
        const saved = visible.length > 1 ? current?.baseline.find((item: SyncLocalValue): boolean => item.key === fact.key)?.value :
          undefined
        const heads = pendingHeads.length > 0 ? pendingHeads : visible.filter((head: SyncEdit): boolean => head.value === saved)
        return heads.length === 0 ? fact : { key: fact.key, values: heads, seen: fact.seen,
          barriers: fact.barriers, cleared: fact.cleared }
      })
    // The device may have a newer saved position while its last published
    // recent record is still held or pointed at a different chapter.
    const local = saved ?? syncReadingWorkProgress(localWork, source, work)
    let remote = syncReadingWorkProgress(remoteFacts, source, work)
    if (remote === undefined) return { applied: false }
    if (local === undefined) {
      await this.applyReadingFocus(remoteFacts, guard)
      return { applied: true }
    }
    const localRecent = localFacts.find((fact: SyncFact): boolean => fact.key === syncKey(['recent', source, work]))
    const remoteRecent = remoteFacts.find((fact: SyncFact): boolean => fact.key === syncKey(['recent', source, work]))
    const localPosition = localFacts.find((fact: SyncFact): boolean =>
      fact.key === syncKey(['position', source, work, local.chapter]))
    const remotePositionKey = syncKey(['position', source, work, remote.chapter])
    const remotePosition = remoteFacts.find((fact: SyncFact): boolean => fact.key === remotePositionKey)
    const localTargetPosition = localWork.find((fact: SyncFact): boolean => fact.key === remotePositionKey)
    const savedTargetValue = localTargetPosition === undefined ? undefined :
      syncGroupVisibleValue('reading', localTargetPosition)
    const savedTarget = savedTargetValue === undefined ? undefined : JSON.parse(savedTargetValue) as SyncPositionValue
    // Use the actual remote records for automatic selection. The alternate
    // below only supplies a displayable position for an explicit choice.
    if ((local.chapter !== remote.chapter || local.page !== remote.page) &&
      hasNewerCompleteRemoteReading(local, remote, savedTarget)) {
      await this.applyReadingChoice({ source, work, local, remote, facts: remoteFacts }, true, guard)
      return { applied: true }
    }
    const concurrent = (localRecent !== undefined && syncVisibleHeads(localRecent).length > 1) ||
      (remoteRecent !== undefined && syncVisibleHeads(remoteRecent).length > 1) ||
      (localPosition !== undefined && syncVisibleHeads(localPosition).length > 1) ||
      (remotePosition !== undefined && syncVisibleHeads(remotePosition).length > 1)
    if (concurrent && remoteRecent !== undefined && local.chapter === remote.chapter && local.page === remote.page) {
      remote = this.otherReadingBranch(remoteRecent, remoteFacts, source, work, local) ?? remote
    }
    const remoteUnseen = remoteRecent !== undefined && remoteRecent.values.some((edit: SyncEdit): boolean =>
      localRecent === undefined || !syncObserves(localRecent.seen, edit.version))
    const differs = local.chapter !== remote.chapter || local.page !== remote.page
    // The remote is allowed to advance a device that has not read here since.
    // Once local time wins, a differing position is ambiguous: it may be a
    // deliberate reread or a stale save made before this remote was pulled.
    if (differs && (pending.length > 0 || concurrent || (local.date >= remote.date && (remoteUnseen || saved !== undefined)))) {
      const space = this.active()?.space
      let snapshotRevision: string | undefined
      let snapshotLocal: SyncReadingWorkProgress | undefined
      if (space !== undefined) {
        const snapshot = await this.owner.snapshot('reading', true, guard, space, false)
        const snapshotValues = byLocalValue(snapshot.values)
        snapshotRevision = snapshot.revision
        snapshotLocal = syncReadingProgressFromValues(source, work,
          (key: string): string | undefined => snapshotValues.get(key))
      }
      return { applied: false, conflict: { source, work, local, remote, facts: remoteFacts,
        snapshotRevision, snapshotLocal } }
    }
    if (differs) {
      await this.applyReadingFocus(remoteFacts, guard)
      return { applied: true }
    }
    // Same visible position: retain the remote dots so the next local save
    // observes both sides instead of creating another stale conflict.
    guard()
    this.mergeReadingFocusFacts(remoteFacts)
    return { applied: false }
  }

  private otherReadingBranch(recentFact: SyncFact, facts: SyncFact[], source: string, work: string,
    local: SyncReadingWorkProgress): SyncReadingWorkProgress | undefined {
    const heads = syncVisibleHeads(recentFact)
    let alternate: SyncReadingWorkProgress | undefined
    for (const head of heads) {
      const recent = JSON.parse(head.value) as SyncRecentValue
      const key = syncKey(['position', source, work, recent.chapter])
      const fact = facts.find((candidate: SyncFact): boolean => candidate.key === key)
      if (fact === undefined) continue
      for (const page of syncVisibleHeads(fact)) {
        const position = JSON.parse(page.value) as SyncPositionValue
        if (heads.length > 1 && recent.savedPage !== undefined && recent.savedPage !== position.page) continue
        if (recent.chapter === local.chapter && position.page === local.page) continue
        const date = position.date ?? recent.date
        if (alternate !== undefined && date <= alternate.date) continue
        const resume: SyncRecentValue = { title: recent.title, sourceName: recent.sourceName,
          sourceVersion: recent.sourceVersion, chapter: recent.chapter, chapterTitle: recent.chapterTitle,
          date, savedPage: position.page, workUrl: recent.workUrl }
        alternate = { recent: resume, position, chapter: recent.chapter,
          page: position.page, total: position.total, date }
      }
    }
    return alternate
  }

  /** @throws 阅读数据集读取失败时向同步流程传播。 */
  private async readReadingWorkFocus(source: string, work: string, guard: SyncRequestGuard): Promise<SyncFact[]> {
    const active = this.active()
    if (active === undefined) return []
    const provider = new DeviceSyncWebDav(await readSyncCredential(active.credential),
      active.frontier, active.space, this.publicationWriter())
    this.configureReplans(provider, active.endpointIdentity)
    const remote = await provider.readSyncState(guard)
    provider.beginShardReadRound()
    if (remote.manifest === undefined) return []
    if (remote.manifest.maintenance === true) return []
    const root = syncRootBucket(syncKey([source, work]))
    let facts: SyncFact[] = []
    for (const ref of groupDatasets(remote.manifest, 'reading')) {
      const sharedRoot = sharedSyncRootBucket(ref.id, syncKey([source, work]))
      const shards = ref.shards.filter((shard: SyncShardRef): boolean => {
        const bucket = shard.slot === undefined ? root : sharedRoot
        return shard.bucket === bucket || shard.bucket.startsWith(bucket + '-')
      })
      if (shards.length === 0) continue
      const focused: SyncDatasetRef = { id: ref.id, schema: ref.schema, shards }
      facts = mergeSyncFacts(facts, await this.loadDataset(provider, focused, guard, 'reading'))
    }
    const result: SyncFact[] = []
    const keys = new Set<string>()
    facts.forEach((fact: SyncFact): void => {
      const parts = syncKeyParts(fact.key)
      if (keys.has(fact.key) || parts.length < 3 || parts[1] !== source || parts[2] !== work ||
        (parts[0] !== 'recent' && parts[0] !== 'position' && parts[0] !== 'read' && parts[0] !== 'bookmark')) return
      keys.add(fact.key)
      result.push(fact)
    })
    return result
  }

  /** Keep both causal candidates without changing the local projection. */
  mergeReadingFocusFacts(facts: SyncFact[]): void {
    if (facts.length === 0) return
    const space = this.active()?.space
    this.updateStateDeferred((state: SyncLocalDocument): void => {
      const active = state.active
      if (active === undefined || active.space !== space) return
      const current = active.groups.find((group: SyncGroupState): boolean => group.id === 'reading')
      if (current === undefined) return
      active.groups = replaceGroup(active.groups, { id: 'reading', facts: mergeSyncFacts(syncGroupFacts(current), facts),
        baseline: current.baseline, pending: current.pending, deferred: current.deferred, deferredRoots: current.deferredRoots })
    })
  }

  async resolveReadingWork(conflict: SyncReadingWorkConflict, useRemote: boolean, guard: SyncRequestGuard): Promise<void> {
    if (this.running !== undefined || this.focusRunning !== undefined) throw new Error('sync_already_running')
    await this.start((): Promise<void> => this.applyReadingChoice(conflict, useRemote, guard))
  }

  private async applyReadingChoice(conflict: SyncReadingWorkConflict, useRemote: boolean, guard: SyncRequestGuard): Promise<void> {
    const chosen = useRemote ? conflict.remote : conflict.local
    const edits: DeviceSyncLocalEdit[] = [{ key: syncKey(['recent', conflict.source, conflict.work]),
      kind: 'set', value: JSON.stringify(chosen.recent) }]
    if (chosen.position !== undefined) {
      edits.push({ key: syncKey(['position', conflict.source, conflict.work, chosen.chapter]),
        kind: 'set', value: JSON.stringify(chosen.position) })
    }
    await this.applyReadingFocus(conflict.facts, guard, edits, conflict.local, conflict.snapshotRevision,
      conflict.snapshotLocal)
  }

  /** Apply the chosen location and record the resolving edit in the same receipt. */
  private async applyReadingFocus(facts: SyncFact[], guard: SyncRequestGuard,
    choice: DeviceSyncLocalEdit[] = [], expectedLocal?: SyncReadingWorkProgress,
    expectedRevision?: string, expectedSnapshot?: SyncReadingWorkProgress): Promise<void> {
    guard()
    if (facts.length === 0) return
    const active = this.active()
    if (active === undefined) return
    const current = active.groups.find((group: SyncGroupState): boolean => group.id === 'reading')
    if (current === undefined) return
    await prepareSyncGroup(current, new DeviceSyncSliceBudget(guard))
    guard()
    if (this.active()?.groups.find((group: SyncGroupState): boolean => group.id === 'reading') !== current) {
      throw new Error('sync_local_changed')
    }
    const merged = mergeSyncFacts(current.facts, facts)
    const local = await this.owner.snapshot('reading', true, guard, active.space, false)
    const localValues = byLocalValue(local.values)
    if (expectedLocal !== undefined && (expectedRevision === undefined || local.revision !== expectedRevision)) {
      const anchor = expectedSnapshot ?? expectedLocal
      const parts = syncKeyParts(choice[0].key)
      const now = syncReadingProgressFromValues(parts[1], parts[2], (key: string): string | undefined => localValues.get(key))
      if (now === undefined || now.chapter !== anchor.chapter || now.page !== anchor.page ||
        now.date > anchor.date) throw new Error('sync_local_changed')
    }
    const focusKeys = new Set<string>(facts.map((fact: SyncFact): string => fact.key))
    const changes: SyncLocalValue[] = []
    if (choice.length > 0) {
      choice.forEach((edit: DeviceSyncLocalEdit): void => {
        // Even when the projected recent value already matches, its source
        // history row may still point to a stale chapter.
        if (syncKeyParts(edit.key)[0] === 'recent' || edit.value !== localValues.get(edit.key)) {
          changes.push({ key: edit.key, value: edit.value })
        }
      })
    } else {
      merged.forEach((fact: SyncFact): void => {
        if (!focusKeys.has(fact.key) || local.protectedKeys?.includes(fact.key) === true) return
        const value = syncGroupVisibleValue('reading', fact)
        if (value !== localValues.get(fact.key)) changes.push({ key: fact.key, value: value ?? '' })
      })
    }
    if (changes.length === 0 && choice.length === 0) {
      guard()
      this.mergeReadingFocusFacts(facts)
      return
    }
    const nextValues = byLocalValue(local.values)
    changes.forEach((change: SyncLocalValue): void => {
      if (change.value === '') nextValues.delete(change.key)
      else nextValues.set(change.key, change.value)
    })
    const nextGroup: SyncGroupState = { id: 'reading', facts: merged, baseline: localValueRows(nextValues),
      pending: current.pending, deferred: current.deferred, deferredRoots: current.deferredRoots }
    await this.owner.commit([{ group: 'reading', changes }], [{ group: 'reading', revision: local.revision }],
      (id: string): Promise<SyncPreparedReceipt> => {
        return this.storage.prepareReceipt((state: SyncLocalDocument): void => {
          if (state.active === undefined || state.active.space !== active.space) throw new Error('sync_connection_changed')
          state.active.groups = replaceGroup(state.active.groups, nextGroup)
          this.prepareEdits(state, 'reading', choice)?.apply(state)
          state.localReceipt = id
        }, guard)
      })
  }

  private checkHighWater(connection: SyncSavedConnection | undefined, remote: SyncRemoteManifest): void {
    if (connection === undefined || connection.revision === 0) return
    if (remote.sharedHash !== undefined && remote.manifest?.space === connection.space) {
      if (remote.manifest.revision < connection.revision) throw new Error('sync_space_changed')
      return
    }
    if (remote.journal) {
      // The provider directly GETs durable frontier witnesses. Concurrent DAG heads
      // may have equal/decreasing scalar revisions; those are not rollback evidence.
      if (connection.frontier !== undefined) return
      if (remote.legacyRevision === undefined) return // An explicit migration preview follows.
      if (remote.legacySpace !== connection.space || remote.legacyRevision < connection.revision ||
        (remote.legacyRevision === connection.revision && remote.legacyHash !== connection.manifestHash)) {
        throw new Error('sync_space_changed')
      }
      return
    }
    const manifest = remote.manifest
    if (manifest === undefined || manifest.space !== connection.space || manifest.revision < connection.revision ||
      (manifest.revision === connection.revision && remote.hash !== connection.manifestHash)) {
      throw new Error('sync_space_changed')
    }
  }

  /** @throws 远端数据集或旧归档读取失败时向同步轮次传播。 */
  private async loadDataset(provider: DeviceSyncWebDav, dataset: SyncDatasetRef,
    guard: SyncRequestGuard, id: SyncGroup): Promise<SyncFact[]> {
    if (dataset.schema !== 1) throw new Error('sync_update_required')
    const rows: SyncFact[] = []
    const keys = new Set<string>()
    const missing: SyncShardRef[] = []
    // The objects are immutable; bounded parallel reads reduce network waits.
    // Drain each batch before returning an error so recovery cannot race reads
    // from the failed attempt. Merge in manifest order, including duplicate checks.
    const parallelReads = 4
    for (let start = 0; start < dataset.shards.length; start += parallelReads) {
      const pending: Promise<DatasetShardResult>[] = []
      const batch = dataset.shards.slice(start, start + parallelReads)
      for (const ref of batch) pending.push(this.loadCachedDatasetShard(provider, dataset.id, ref, guard, id))
      const results = await Promise.all(pending)
      guard()
      for (const result of results) {
        if (result.error !== undefined) throw result.error
        const loaded = result.cache
        if (loaded === undefined) { missing.push(batch[results.indexOf(result)]); continue }
        // Another guarded read may have populated the same immutable shard.
        const cache = this.rememberDatasetShard(loaded)
        for (const fact of cache.data) {
          if (keys.has(fact.key)) throw new Error('sync_duplicate_fact')
          keys.add(fact.key)
          rows.push(businessFact(id, fact))
        }
      }
    }
    if (missing.length > 0) {
      const prefetched = await provider.prefetchPublicationObjects(missing, guard)
      const remaining = missing.filter((ref: SyncShardRef): boolean => !prefetched.has(syncShardPath(ref)))
      const legacy = await provider.prefetchLegacyObjects(remaining, guard)
      legacy.forEach((body: string, path: string): void => { prefetched.set(path, body) })
      guard()
      for (let start = 0; start < missing.length; start += parallelReads) {
        const pending: Promise<DatasetShardResult>[] = []
        for (const ref of missing.slice(start, start + parallelReads)) {
          pending.push(this.loadRemoteDatasetShard(provider, dataset.id, ref, guard, id, prefetched))
        }
        const results = await Promise.all(pending)
        guard()
        for (const result of results) {
          if (result.error !== undefined) throw result.error
          const loaded = result.cache
          if (loaded === undefined) throw new Error('sync_shard_damaged')
          const cache = this.rememberDatasetShard(loaded)
          for (const fact of cache.data) {
            if (keys.has(fact.key)) throw new Error('sync_duplicate_fact')
            keys.add(fact.key)
            rows.push(businessFact(id, fact))
          }
        }
      }
    }
    return mergeSyncFacts([], rows)
  }

  private rememberDatasetShard(loaded: DatasetCache): DatasetCache {
    const cached = this.cache.get(loaded.path)
    if (cached !== undefined) return cached
    this.cache.set(loaded.path, loaded)
    this.cacheSize += loaded.bytes
    // Map iteration preserves the previous FIFO eviction order.
    for (const oldest of this.cache.values()) {
      if (this.cacheSize <= 8 * 1024 * 1024 || this.cache.size <= 1) break
      this.cache.delete(oldest.path)
      this.cacheSize -= oldest.bytes
    }
    return loaded
  }

  private async loadCachedDatasetShard(provider: DeviceSyncWebDav, datasetId: string, ref: SyncShardRef,
    guard: SyncRequestGuard, id: SyncGroup): Promise<DatasetShardResult> {
    try {
      guard()
      const scope = provider.cacheScope()
      const path = scope + ':' + id + ':' + datasetId + ':' + ref.bucket + ':' + ref.bytes + ':' + syncShardPath(ref)
      const cache = this.cache.get(path)
      if (cache !== undefined) return { cache }
      if (this.shardCache !== undefined) {
        let stored: string | undefined
        try { stored = await this.shardCache.read(scope, id, datasetId, ref) } catch (_error) {}
        guard()
        if (stored !== undefined) {
          const checked = await taskpool.execute(validateSyncShard, id, datasetId, ref, stored,
            datasetId === coverDatasetId(id)) as CheckedShard
          guard()
          if (checked.data !== undefined) return { cache: { path, data: checked.data, bytes: ref.bytes } }
        }
      }
      return {}
    } catch (error) { return { error: error as Error } }
  }

  private async loadRemoteDatasetShard(provider: DeviceSyncWebDav, datasetId: string, ref: SyncShardRef,
    guard: SyncRequestGuard, id: SyncGroup, prefetched: Map<string, string>): Promise<DatasetShardResult> {
    try {
      guard()
      const scope = provider.cacheScope()
      const path = scope + ':' + id + ':' + datasetId + ':' + ref.bucket + ':' + ref.bytes + ':' + syncShardPath(ref)
      const prefetchedBody = prefetched.get(syncShardPath(ref))
      const body = prefetchedBody ?? await (ref.slot === undefined ? provider.readObject(ref, guard) :
        provider.readSharedObject(datasetId, ref, guard))
      const checked = await taskpool.execute(validateSyncShard, id, datasetId, ref, body,
        datasetId === coverDatasetId(id)) as CheckedShard
      guard()
      if (checked.data === undefined) throw new Error(checked.error ?? 'sync_shard_damaged')
      if (prefetchedBody !== undefined) provider.confirmPrefetchedObject(ref)
      if (this.shardCache !== undefined) {
        try { await this.shardCache.write(scope, id, datasetId, ref, body) } catch (_error) {}
        guard()
      }
      return { cache: { path, data: checked.data, bytes: ref.bytes } }
    } catch (error) {
      return { error: error as Error }
    }
  }

  private damagedGroup(error: Error): boolean {
    return error.message === 'sync_shard_missing' || error.message === 'sync_shard_damaged' ||
      error.message === 'sync_pack_not_found' || error.message === 'sync_pack_incomplete' ||
      error.message === 'sync_legacy_archive_unavailable' || error.message === 'sync_legacy_archive_incomplete'
  }

  private scheduleSharedRepair(provider: DeviceSyncWebDav, remote: SyncRemoteManifest, selected: SyncGroup[],
    guard: SyncRequestGuard): void {
    const cache = this.shardCache
    const manifest = remote.manifest
    if (cache === undefined || manifest === undefined || remote.sharedHeads === undefined) return
    const groups = new Map<string, SyncGroup>()
    for (const group of selected) {
      for (const dataset of groupDatasets(manifest, group)) groups.set(dataset.id, group)
      const cover = coverDatasetId(group)
      if (cover !== '') groups.set(cover, group)
    }
    provider.scheduleSharedRepair(remote, Array.from(groups.keys()), guard,
      async (id: string, ref: SyncShardRef): Promise<string | undefined> => {
        const group = groups.get(id)
        if (group === undefined) return undefined
        try { return await cache.read(provider.cacheScope(), group, id, ref) } catch (_error) { return undefined }
      })
  }

  /** @throws 远端数据集读取失败时向同步流程传播。 */
  private async loadGroup(provider: DeviceSyncWebDav, refs: SyncDatasetRef[], id: SyncGroup,
    guard: SyncRequestGuard): Promise<SyncFact[]> {
    let facts: SyncFact[] = []
    for (const ref of refs) {
      const branch = await this.loadDataset(provider, ref, guard, id)
      facts = facts.length === 0 ? branch : mergeSyncFacts(facts, branch)
    }
    return facts
  }

  private async prepareGroups(provider: DeviceSyncWebDav, selected: SyncGroup[], connection: SyncSavedConnection | undefined,
    manifest: SyncManifest | undefined, guard: SyncRequestGuard, verifyPublic: boolean, transport?: SyncRemoteManifest,
    automatic: boolean = false, groupErrors?: SyncGroupError[], endpoint: string = ''): Promise<PreparedGroup[]> {
    provider.beginShardReadRound()
    let budget = SYNC_MAX_ROUND_BYTES
    const decode = new DeviceSyncSliceBudget(guard, automatic)
    const groups: PreparedGroup[] = []
    for (const id of selected) {
      const load = (refs: SyncDatasetRef[]): Promise<SyncFact[]> => {
        const bytes = refs.reduce((size: number, ref: SyncDatasetRef): number => size + syncDatasetBytes(ref), 0)
        if (bytes > budget) throw new Error('sync_round_too_large')
        budget -= bytes
        return this.loadGroup(provider, refs, id, guard)
      }
      try {
        const refs = groupDatasets(manifest, id)
        const persisted = connection?.groups.find((row: SyncGroupState): boolean => row.id === id)
        await prepareSyncGroup(persisted, decode)
        guard()
        let previous = businessGroup(persisted)
        const staged = this.storage.load().stagedRecovery?.find((row: SyncStagedRecovery): boolean =>
          row.endpointIdentity === endpoint && row.space === provider.spaceId())?.groups.find((row: SyncGroupState): boolean => row.id === id)
        if (staged !== undefined) {
          await prepareSyncGroup(staged, decode)
          guard()
          previous = mergeStagedGroup(previous, businessGroup(staged) as SyncGroupState)
        }
        const intent = this.storage.load().intent
        if (intent !== undefined && !intent.sent && !intent.detached && intent.connection.endpointIdentity === endpoint &&
          intent.connection.space === provider.spaceId()) {
          const pending = intent.staged?.find((row: SyncGroupState): boolean => row.id === id)
          if (pending !== undefined) {
            await prepareSyncGroup(pending, decode)
            guard()
            previous = mergeStagedGroup(previous, businessGroup(pending) as SyncGroupState)
          }
        }
        const requiresPreview = !automatic && (previous === undefined || connection?.credential === '' ||
          syncRequiresExplicitReview(connection) || !connection?.selected.includes(id))
        const priorShelfKeys = id === 'shelf' && !requiresPreview ?
          previous?.baseline.map((value: SyncLocalValue): string => value.key) : undefined
        const local = await this.owner.snapshot(id, verifyPublic, guard, manifest?.space ?? connection?.space ?? '',
          !automatic, undefined, priorShelfKeys)
        let remote: SyncFact[]
        try { remote = await load(refs) } catch (error) {
          const failure = error as Error
          if (!automatic || groupErrors === undefined || !this.damagedGroup(failure) ||
            transport?.writerHeads === undefined) throw failure
          groupErrors.push(new SyncGroupError(id, failure.message))
          // A receiver that has already applied this group keeps its durable
          // projection and pending edits. Only a fresh group needs a preview
          // of the last complete publication.
          if (previous !== undefined || local.values.some((item: SyncLocalValue): boolean =>
            local.unsetKeys?.includes(item.key) !== true)) continue
          let fallback = await load(groupDatasets(transport.old, id))
          let complete = true
          for (const writer of transport.writerHeads) {
            let contribution: SyncFact[] = []
            const currentRefs = groupDatasets(writer.manifest, id)
            try { contribution = await load(currentRefs) } catch (broken) {
              if (!this.damagedGroup(broken as Error)) throw broken as Error
              const tried = new Set<string>([JSON.stringify(currentRefs)])
              complete = await provider.readEarlierWriterGroup(writer, guard, async (candidate: SyncManifest): Promise<boolean> => {
                const older = groupDatasets(candidate, id)
                const signature = JSON.stringify(older)
                if (older.length === 0 || tried.has(signature)) return false
                tried.add(signature)
                try { contribution = await load(older); return true } catch (damage) {
                  if (!this.damagedGroup(damage as Error)) throw damage as Error
                  return false
                }
              })
              if (!complete) break
            }
            fallback = mergeSyncFacts(fallback, contribution)
          }
          guard()
          if (complete) groups.push({ id, local, remote: fallback, requiresPreview: false, resetBaseline: false,
            removed: [], degraded: true })
          continue
        }
        let removed = local.removedShelfKeys ?? []
        if (!requiresPreview && previous !== undefined && id === 'source-subscriptions') {
          const current = new Set<string>(local.values.map((value: SyncLocalValue): string => value.key))
          removed = previous.baseline.filter((item: SyncLocalValue): boolean => !current.has(item.key))
            .map((item: SyncLocalValue): string => item.key)
        }
        const ownRefs = (transport?.own?.datasets ?? []).filter((dataset: SyncDatasetRef): boolean =>
          writeDatasetIds(id).includes(dataset.id) && dataset.id !== coverDatasetId(id))
        let published = await this.loadGroup(provider, ownRefs, id, guard)
        let migrating: SyncFact[] = []
        for (const ref of groupDatasets(transport?.old, id)) {
          migrating = mergeSyncFacts(migrating, await this.loadDataset(provider, ref, guard, id))
        }
        let coverUnavailable = false
        const coverId = coverDatasetId(id)
        if (coverId !== '') {
          // Artwork is optional. An unreadable cover shard cannot interrupt
          // reading progress or shelf changes, or erase the writer's old ref.
          const savedBudget = budget
          try {
            const cover = await load(syncDatasetBranches(manifest, coverId))
            const ownCover = await this.loadGroup(provider, syncDatasetBranches(transport?.own, coverId), id, guard)
            const oldCover = await this.loadGroup(provider, syncDatasetBranches(transport?.old, coverId), id, guard)
            remote = mergeSyncFacts(remote, cover)
            published = mergeSyncFacts(published, ownCover)
            migrating = mergeSyncFacts(migrating, oldCover)
          } catch (_error) {
            guard()
            budget = savedBudget
            coverUnavailable = true
          }
        }
        guard()
        groups.push({ id, local, remote, previous, requiresPreview, resetBaseline: connection?.restoreReview === true,
          removed, published, migrating, coverUnavailable })
      } catch (error) {
        guard()
        // A reader racing retired remote snapshots must restart the whole
        // round against freshly discovered heads, not apply a partial group.
        if ((error as Error).message === 'sync_remote_changed') throw error as Error
        if (groupErrors === undefined) throw error as Error
        groupErrors.push(new SyncGroupError(id, (error as Error).message))
      }
    }
    return groups
  }

  private summarize(groups: PreparedGroup[], fresh: boolean): SyncPreview {
    const conflicts: SyncMergeConflict[] = []
    const beforeRestore: SyncMergeConflict[] = []
    const categories: string[] = []
    const removals: SyncPreviewRemoval[] = []
    const summaries = groups.map((entry: PreparedGroup): SyncPreviewGroup => {
      let upload = 0
      let download = 0
      let remove = 0
      const dependent: SyncPreviewEffect[] = []
      const effects: SyncLocalValue[] = []
      const local = byLocalValue(entry.local.values)
      const remote = bySyncFact(entry.remote)
      const previous = priorConflictRoots(entry)
      const reviewKeys = new Set<string>(previous)
      const protectedKeys = new Set<string>(entry.local.protectedKeys ?? [])
      const unresolved = previous.filter((key: string): boolean => !local.has(key) || protectedKeys.has(key))
      restorableEdits(entry.local, protectedKeys).forEach((edit: SyncRestoreEdit): void => {
        if ((edit.bundle === undefined || syncKeyParts(edit.key)[0] === 'position') &&
          (edit.kind !== 'set' || edit.value !== local.get(edit.key))) {
          beforeRestore.push({ group: entry.id, key: edit.key, local: edit.followUp ?? edit.value,
            remote: local.get(edit.key) ?? '', deleted: edit.kind === 'delete' || edit.kind === 'clear-observed',
            label: edit.label ?? entry.local.labels?.[edit.key] })
        }
      })
      local.forEach((value: string, key: string): void => {
        if (isCoverKey(key) || protectedKeys.has(key)) return
        const fact = remote.get(key)
        if (key.startsWith('["category",')) categories.push(JSON.parse(value) as string)
        if (fact === undefined) {
          effects.push({ key, value: 'upload' })
          return
        }
        const theirs = syncGroupVisibleValue(entry.id, fact)
        if (theirs === value || sameShelfBook(entry.id, key, value, theirs)) return
        if (entry.requiresPreview && key.startsWith('["category-privacy",') && theirs !== undefined) {
          effects.push({ key, value: value === 'true' ? 'upload' : 'download' })
          return
        }
        const moving = shelfMoveValue(entry.id, key, theirs)
        const retainedDeletion = theirs === undefined && entry.local.retainedDeletionKeys?.includes(key) === true
        const unchangedRetainedValue = retainedDeletion && (entry.previous?.baseline.some((item: SyncLocalValue): boolean =>
          item.key === key && item.value === value) === true || hasLegacyRetainedDeletion(entry.local, entry.previous, key))
        const automaticReading = theirs !== undefined && usesReadingTime(entry, key)
        if (!automaticReading && (entry.requiresPreview || reviewKeys.has(key) || unchangedRetainedValue)) {
          const label = entry.local.labels?.[key] ?? (theirs !== undefined && !moving && isShelfBook(entry.id, key) ?
            (JSON.parse(theirs) as SyncWorkLabel).title : undefined)
          conflicts.push({ group: entry.id, key, local: value,
            remote: moving ? '' : theirs ?? '', deleted: moving || theirs === undefined, label,
            retainLocalOnDelete: retainedDeletion })
          if (theirs !== undefined && !moving) unresolved.push(key)
          return
        }
        effects.push({ key, value: moving || theirs === undefined ? 'remove' : 'download' })
      })
      remote.forEach((fact: SyncFact, key: string): void => {
        if (isCoverKey(key)) return
        const value = syncGroupVisibleValue(entry.id, fact)
        if (!protectedKeys.has(key) && !local.has(key) && value !== undefined &&
          !shelfMoveValue(entry.id, key, value)) {
          effects.push({ key, value: 'download' })
        }
      })
      const roots = new Set<string>(unresolved)
      const dependencies = new SyncConflictIndex(unresolved)
      effects.forEach((effect: SyncLocalValue): void => {
        if (roots.has(effect.key)) return
        const choices = dependencies.related(effect.key)
        if (effect.value === 'remove') {
          removals.push({ group: entry.id, key: effect.key, value: local.get(effect.key) ?? '',
            label: entry.local.labels?.[effect.key], choices })
        }
        if (choices.length > 0) {
          dependent.push({ action: effect.value as 'upload' | 'download' | 'remove', choices })
        } else if (effect.value === 'upload') upload++
        else if (effect.value === 'download') download++
        else remove++
      })
      return { group: entry.id, upload, download, remove, skipped: entry.local.skipped,
        readingOutsideScope: entry.local.readingOutsideScope, dependent }
    })
    return { token: util.generateRandomUUID(), groups: summaries, conflicts, removals, freshConnection: fresh, categories, beforeRestore,
      earlierUnconfirmed: 0 }
  }

  private unconfirmedFromEarlierConnection(endpoint: string, space: string, groups: PreparedGroup[]): number {
    const state = this.storage.load()
    const earlier = (state.archivedIntents ?? []).slice()
    if (state.intent?.sent) earlier.push(state.intent)
    const remoteByGroup = new Map<SyncGroup, Map<string, SyncFact>>()
    groups.forEach((row: PreparedGroup): void => { remoteByGroup.set(row.id, bySyncFact(row.remote)) })
    let count = 0
    for (const intent of earlier) {
      if (intent.connection.endpointIdentity !== endpoint || intent.connection.space !== space) continue
      for (const group of intent.connection.groups) {
        const remote = remoteByGroup.get(group.id)
        for (const pending of group.pending) {
          const found = remote?.get(pending.key)
          if (found === undefined || !syncObserves(found.seen, pending.version)) count++
        }
      }
    }
    return count
  }

  /** @throws 同步计划生成或校验失败时交由当前同步轮次处理。 */
  private async preparePlan(groups: PreparedGroup[], remote: SyncRemoteManifest, choices: SyncMergeChoice[],
    space: string, guard: SyncRequestGuard, endpoint: string, hotReadingBucket?: string): Promise<ProposedSync> {
    const state = this.storage.load()
    const replans = (remote.sharedHash === undefined ? state.replanIntents ?? [] : []).filter((intent: SyncCommitIntent): boolean =>
      intent.connection.endpointIdentity === endpoint && intent.connection.space === space)
    let own = remote.own
    if (replans.length > 0) {
      // Keep unselected and unknown datasets opaque, even when the failed
      // publication has to be superseded by a later same-writer revision.
      const newest = replans.reduce((a: SyncCommitIntent, b: SyncCommitIntent): SyncCommitIntent =>
        a.connection.revision >= b.connection.revision ? a : b)
      const original = (JSON.parse(newest.commitBody ?? '{}') as SyncReplanPublication).manifest
      if (original === undefined) throw new Error('sync_remote_result_unknown')
      if (own === undefined || own.revision <= original.revision) {
        const base = copySyncManifest(own ?? original)
        const selected = selectedDatasetIds(groups.map((group: PreparedGroup): SyncGroup => group.id))
        const overlay = (current: SyncDatasetRef[], saved: SyncDatasetRef[]): SyncDatasetRef[] =>
          current.filter((ref: SyncDatasetRef): boolean => selected.includes(ref.id) ||
            !saved.some((entry: SyncDatasetRef): boolean => entry.id === ref.id))
            .concat(saved.filter((ref: SyncDatasetRef): boolean => !selected.includes(ref.id)))
        base.datasets = overlay(own?.datasets ?? [], original.datasets)
        base.alternatives = overlay(own?.alternatives ?? [], original.alternatives ?? [])
        own = base
      }
    }
    const transport: SyncPlanTransport = { writer: remote.writer, shared: remote.sharedHash !== undefined,
      ownWritable: remote.sharedHash === undefined ? remote.ownWritable : undefined, own, hotReadingBucket }
    // A full sync can arrive during a fling. Yield between row chunks on both
    // sides of TaskPool and recheck the connection before resuming preparation.
    const encode = new DeviceSyncSliceBudget(guard)
    // Labels are for the explicit preview. The commit plan uses only protocol values and keys.
    const input = await packSyncPlanInput(groups, () => encode.yieldIfNeeded(), false)
    guard()
    hiTraceMeter.traceByValue('KomaDeviceSyncPlanInputEncodeSliceMs', encode.peak())
    if (encode.motionYields > 0) hiTraceMeter.traceByValue('KomaDeviceSyncPlanInputMotionYields', encode.motionYields)
    hiTraceMeter.traceByValue('KomaDeviceSyncPlanInputEncodeMs', syncMetricUptime() - encode.started)
    const checked = await taskpool.execute(prepareSyncPlan, input, remote.manifest, choices,
      space, state.replica, state.counter, transport) as CheckedPlan
    guard()
    if (checked.plan === undefined) throw new Error(checked.error ?? 'sync_invalid_plan')
    const decode = new DeviceSyncSliceBudget(guard)
    const plan = await unpackSyncPlan(checked.plan, groups, () => decode.yieldIfNeeded())
    guard()
    hiTraceMeter.traceByValue('KomaDeviceSyncPlanDecodeSliceMs', decode.peak())
    hiTraceMeter.traceByValue('KomaDeviceSyncPlanDecodeYields', decode.yields)
    if (decode.motionYields > 0) hiTraceMeter.traceByValue('KomaDeviceSyncPlanDecodeMotionYields', decode.motionYields)
    hiTraceMeter.traceByValue('KomaDeviceSyncPlanDecodeMs', syncMetricUptime() - decode.started)
    if (replans.length > 0) {
      if (!remote.writer || remote.ownWritable === false) throw new Error('sync_remote_result_unknown')
      const floor = replans.reduce((value: number, intent: SyncCommitIntent): number =>
        Math.max(value, intent.connection.revision), 0)
      plan.manifest = copySyncManifest(plan.manifest)
      plan.manifest.revision = Math.max(plan.manifest.revision, floor + 1)
      plan.publish = true
    }
    return plan
  }

  private configureReplans(provider: DeviceSyncWebDav, endpoint: string): void {
    this.configureArchiveWitness(provider, endpoint)
    for (const intent of this.storage.load().replanIntents ?? []) {
      if (intent.connection.endpointIdentity !== endpoint || intent.connection.space !== provider.spaceId()) continue
      if (intent.commit === undefined || intent.commitBody === undefined) throw new Error('sync_remote_result_unknown')
      provider.excludeV4Publication(intent.commit, intent.commitBody)
    }
  }

  private configureArchiveWitness(provider: DeviceSyncWebDav, endpoint: string): void {
    provider.setRoundMetrics(this.roundMetrics)
    const space = provider.spaceId()
    provider.configureArchiveWitness(
      (kind: string): boolean => (this.storage.load().archiveSeen ?? []).some((row: SyncArchiveSeen): boolean =>
        row.endpointIdentity === endpoint && row.space === space && row.kind === kind),
      async (kind: string, guard: SyncRequestGuard): Promise<void> => {
        await this.storage.updateInBackground((state: SyncLocalDocument): boolean => {
          const rows = state.archiveSeen ?? []
          if (rows.some((row: SyncArchiveSeen): boolean =>
            row.endpointIdentity === endpoint && row.space === space && row.kind === kind)) return false
          state.archiveSeen = rows.concat({ endpointIdentity: endpoint, space, kind })
          return true
        }, guard)
      })
  }

  private async assertRevisions(revisions: SyncOwnerRevision[]): Promise<SyncLocalSnapshot[]> {
    const snapshots: SyncLocalSnapshot[] = []
    for (const item of revisions) {
      const includeReadingLabels = item.group === 'reading' && !item.revision.startsWith(DATABASE_READING_REVISION_PREFIX)
      const snapshot = await this.owner.snapshot(item.group, false, undefined, undefined, includeReadingLabels, item.revision)
      if (snapshot.revision !== item.revision) throw new Error('sync_preview_changed')
      snapshots.push(snapshot)
    }
    return snapshots
  }

  /** @throws 同步校验、发布或本地提交失败时交由当前同步轮次处理。 */
  private async execute(provider: DeviceSyncWebDav, prior: SyncSavedConnection | undefined, credential: string,
    selected: SyncGroup[], remote: SyncRemoteManifest, proposal: ProposedSync, guard: SyncRequestGuard,
    manualPreview: boolean, endpoint: string, reviewedGroups: PreparedGroup[] = [], activate: boolean = false,
    pageDeltaCounter?: number): Promise<SyncRemoteManifest> {
    const shared = remote.sharedHash !== undefined
    if (shared && remote.sharedHeads === undefined) {
      // A partial legacy view must not become the authoritative index:
      // subsequent rounds would stop discovering the omitted old heads.
      if (remote.warning) throw new Error(remote.warning)
      proposal.manifest = copySyncManifest(proposal.manifest)
      if (!proposal.publish) proposal.manifest.revision++
      await provider.prepareSharedMigration(proposal.manifest, proposal.objects, guard)
      if (remote.sharedHash === '' && remote.manifest !== undefined) {
        proposal.manifest.legacyMigration = { frontier: remote.frontier ?? [], legacyHash: remote.legacyHash }
      }
      proposal.publish = true
    }
    let groups = prior?.groups.slice() ?? []
    proposal.groups.forEach((row: SyncGroupState): void => { groups = replaceGroup(groups, row) })
    const connection: SyncSavedConnection = {
      credential, endpointIdentity: endpoint, space: proposal.manifest.space, revision: proposal.manifest.revision,
      manifestHash: proposal.publish ? syncDigest(JSON.stringify(proposal.manifest)) : remote.hash,
      frontier: remote.frontier?.slice(),
      selected, automatic: prior?.automatic ?? false, reviewRequired: groups.some((group: SyncGroupState): boolean =>
        selected.includes(group.id) && (group.deferred?.length ?? 0) > 0),
      requiresExplicitReview: false, lastSuccess: prior?.lastSuccess ?? 0, lastError: '', groups,
      enabled: activate ? true : prior?.enabled ?? true,
    }
    // An automatic shared pull already has the exact receipt it will apply.
    // Persist the recoverable intent once, before touching the local owner.
    // Uploads and explicit previews still record their separate send boundary.
    const receivedSharedSnapshot = shared && !proposal.publish && !manualPreview &&
      remote.manifest?.space === connection.space && remote.manifest.revision >= connection.revision &&
      remote.hash === connection.manifestHash
    guard()
    // Freeze exact v4 object locations before persisting the publication intent;
    // preparation only reads existing objects and performs no remote writes.
    if (!shared && proposal.publish && remote.journal && remote.writer) {
      const repairs = await provider.preparePublication(proposal.manifest, proposal.objects,
        proposal.writtenDatasets ?? selectedDatasetIds(selected), guard,
        async (datasetId: string, ref: SyncShardRef): Promise<string | undefined> => {
          if (this.shardCache === undefined) return undefined
          for (const group of selected) {
            if (!groupDatasets(proposal.manifest, group).some((dataset: SyncDatasetRef): boolean => dataset.id === datasetId)) continue
            let body: string | undefined
            try { body = await this.shardCache.read(provider.cacheScope(), group, datasetId, ref) } catch (_error) {}
            guard()
            if (body === undefined) continue
            const checked = await taskpool.execute(validateSyncShard, group, datasetId, ref, body,
              datasetId === coverDatasetId(group)) as CheckedShard
            guard()
            if (checked.data !== undefined) return body
          }
          return undefined
        })
      proposal.objects.push(...repairs)
      guard()
    }
    // Locally produced shards are just as useful for later repair as shards
    // received from another device. Cache only after the same full validation;
    // this cache never serves as proof that a remote object still exists.
    if (this.shardCache !== undefined) {
      for (const object of proposal.objects) {
        for (const group of shared ? SYNC_GROUPS : selected) {
          const dataset = groupDatasets(proposal.manifest, group)
            .concat(syncDatasetBranches(proposal.manifest, coverDatasetId(group)))
            .find((entry: SyncDatasetRef): boolean => (object.dataset === undefined || entry.id === object.dataset) &&
              entry.shards.some((ref: SyncShardRef): boolean => syncShardPath(ref) === syncShardPath(object.ref)))
          if (dataset === undefined) continue
          const checked = await taskpool.execute(validateSyncShard, group, dataset.id, object.ref, object.body,
            dataset.id === coverDatasetId(group)) as CheckedShard
          guard()
          if (checked.data === undefined) throw new Error('sync_shard_damaged')
          try { await this.shardCache.write(provider.cacheScope(), group, dataset.id, object.ref, object.body) } catch (_error) {}
          guard()
          break
        }
      }
    }
    const writtenDatasets = shared ?
      Array.from(new Set<string>(proposal.objects.map((object: SyncObject): string => object.dataset ?? ''))) :
      proposal.writtenDatasets
    await this.storage.updateInBackground((state: SyncLocalDocument): boolean => {
      if (state.counter !== proposal.initialCounter) throw new Error('sync_preview_changed')
      state.counter = proposal.counter
      if (!manualPreview && state.active?.space === connection.space) {
        const active = state.active
        // Persist local observations separately from the proposed remote merge.
        // A conditional rejection or process exit must retain the original dots.
        proposal.staged.forEach((group: SyncGroupState): void => {
          active.groups = replaceGroup(active.groups, group)
        })
      }
      const detached = state.intent
      if (detached !== undefined && !detached.sent) preserveStaged(state, detached)
      if (detached !== undefined && (detached.sent || detached.detached || detached.connection.endpointIdentity !== endpoint)) {
        const archived: SyncCommitIntent = { connection: copySyncConnection(detached.connection),
          expected: detached.expected, sent: detached.sent, detached: true,
          groupRevisions: detached.groupRevisions, applies: detached.applies, commit: detached.commit, commitBody: detached.commitBody,
          writtenDatasets: detached.writtenDatasets, staged: detached.staged, shared: detached.shared,
          pageDeltaCounter: detached.pageDeltaCounter }
        archived.connection.credential = ''
        state.archivedIntents = (state.archivedIntents ?? []).filter((item: SyncCommitIntent): boolean =>
          item.connection.endpointIdentity !== detached.connection.endpointIdentity ||
          item.connection.space !== detached.connection.space ||
          item.connection.manifestHash !== detached.connection.manifestHash).concat(archived)
      }
      if (detached !== undefined && detached.connection.credential !== credential) {
        const ref = detached.connection.credential
        if (ref && !state.retiredCredentials?.includes(ref)) state.retiredCredentials = (state.retiredCredentials ?? []).concat(ref)
      }
      const commit = !shared && proposal.publish && remote.journal ?
        provider.commitName(proposal.manifest, remote.frontier ?? [], proposal.objects) : undefined
      const commitBody = commit === undefined ? undefined : provider.commitBody(proposal.manifest, remote.frontier ?? [], proposal.objects)
      state.intent = { connection, expected: remote.etag, sent: receivedSharedSnapshot, shared, groupRevisions: proposal.revisions,
        applies: proposal.applies, commit, commitBody, writtenDatasets, staged: proposal.staged, pageDeltaCounter }
      if (activate) {
        if (state.pendingConfiguration?.endpointIdentity === endpoint) state.pendingConfiguration.enabled = true
        if (state.active?.endpointIdentity === endpoint) state.active.enabled = true
      }
      state.retiredCredentials = state.retiredCredentials?.filter((ref: string): boolean => ref !== credential)
      return true
    }, guard)
    if (receivedSharedSnapshot) hiTraceMeter.traceByValue('KomaDeviceSyncPullReceiptCoalesced', 1)
    let singles = proposal.objects
    if (!shared && proposal.publish && remote.journal && remote.writer) {
      const expectedCommit = this.storage.load().intent?.commit
      const checkIntent = (state: SyncLocalDocument): void => {
        if (state.intent === undefined || state.intent.sent || state.intent.commit !== expectedCommit ||
          state.intent.connection.endpointIdentity !== endpoint || state.intent.connection.space !== connection.space) {
          throw new Error('sync_local_changed')
        }
      }
      singles = await provider.writePlannedPacks(guard, async (path: string): Promise<void> => {
        await this.storage.updateInBackground((state: SyncLocalDocument): boolean => {
          checkIntent(state)
          const rows = state.archivePending ?? []
          if (rows.some((row: SyncArchivePending): boolean => row.endpointIdentity === endpoint &&
            row.space === connection.space && row.path === path)) throw new Error('sync_replan_required')
          state.archivePending = rows.concat({ endpointIdentity: endpoint, space: connection.space, path, startedAt: Date.now() })
          return true
        }, guard)
      }, async (path: string): Promise<void> => {
        await this.storage.updateInBackground((state: SyncLocalDocument): boolean => {
          checkIntent(state)
          const rows = state.archivePending ?? []
          state.archivePending = rows.filter((row: SyncArchivePending): boolean => row.endpointIdentity !== endpoint ||
            row.space !== connection.space || row.path !== path)
          return state.archivePending.length !== rows.length
        }, guard)
      })
      guard()
    }
    if (!shared) for (const object of singles) await provider.storeObject(object, guard)
    if (manualPreview) await this.assertRevisions(proposal.revisions)
    let sent = false
    const beforeSend = async (): Promise<void> => {
      await this.storage.updateInBackground((state: SyncLocalDocument): boolean => {
        const intent = state.intent
        if (intent === undefined) throw new Error('sync_connection_changed')
        state.intent = { connection: intent.connection, expected: intent.expected, sent: true,
          detached: intent.detached, shared: intent.shared, groupRevisions: intent.groupRevisions, applies: intent.applies,
          commit: intent.commit, commitBody: intent.commitBody, writtenDatasets: intent.writtenDatasets, staged: intent.staged,
          pageDeltaCounter: intent.pageDeltaCounter }
        return true
      }, guard)
      guard()
      sent = true
    }
    let receipt: SyncRemoteManifest
    try {
      if (shared) {
        receipt = proposal.publish ? await provider.publishShared(proposal.manifest, proposal.objects, remote.sharedHash ?? '',
          guard, beforeSend) : manualPreview ? await provider.readSyncState(guard, remote.etag) : remote
      } else {
        if (proposal.publish && !(await provider.publish(proposal.manifest, remote.etag, guard, beforeSend,
          proposal.writtenDatasets ?? selectedDatasetIds(selected)))) {
          await this.storage.updateInBackground((state: SyncLocalDocument): boolean => {
            if (state.intent === undefined) return false
            if (!state.intent.sent) preserveStaged(state, state.intent)
            state.intent = undefined
            return true
          }, guard)
          throw new Error(manualPreview ? 'sync_preview_changed' : 'sync_remote_changed')
        }
        const commit = this.storage.load().intent?.commit
        receipt = proposal.publish && commit !== undefined ?
          (await provider.readCommit(commit, guard)) ?? { etag: '', hash: '' } :
          remote.writer && !manualPreview ? remote : await provider.readManifest(guard, proposal.publish ? '' : remote.etag)
      }
    } catch (error) {
      const code = (error as Error).message
      // The durable intent has crossed the PUT boundary. An interrupted
      // transport cannot distinguish rejection from a committed manifest.
      if (proposal.publish && sent && (code === 'sync_network_failed' || code === 'sync_server_unavailable' ||
        code === 'sync_network_timeout' || code.startsWith('sync_server_http_5'))) {
        throw new Error('sync_remote_result_unknown')
      }
      throw error as Error
    }
    if (!proposal.publish && receipt.etag !== remote.etag) throw new Error('sync_preview_changed')
    if (receipt.manifest === undefined || receipt.manifest.space !== connection.space ||
      receipt.manifest.revision < connection.revision) throw new Error('sync_remote_result_unknown')
    if (receipt.hash !== connection.manifestHash) {
      await this.acknowledge(provider, connection, receipt, guard)
      throw new Error('sync_remote_changed')
    }
    connection.frontier = this.receiptFrontier(connection.frontier, receipt)
    // A download-only plan also needs durable recovery once its exact remote
    // receipt is verified. It must not disappear if the local owner write fails.
    if (!proposal.publish && !receivedSharedSnapshot) await beforeSend()
    const previousCredential = this.active()?.credential
    await this.owner.commit(proposal.applies, proposal.revisions, (localReceipt: string): Promise<SyncPreparedReceipt> => {
      guard()
      if (this.storage.load().counter !== proposal.counter) throw new Error('sync_local_changed')
      const committed = applyReceiptBaselines(proposal.remaining, proposal.applies)
      return this.storage.prepareReceipt(async (state: SyncLocalDocument): Promise<void> => {
        await this.finishLocalReceipt(state, connection, committed, localReceipt,
          proposal.publish && state.intent?.commit?.startsWith('v4/' + this.publicationWriter() + '/') === true)
        // Only the exact remote dots of the old, same-space plan prove that
        // it was accepted or superseded. A new merge does not stand in for it.
        state.archivedIntents = state.archivedIntents?.filter((entry: SyncCommitIntent): boolean => {
          if (entry.connection.endpointIdentity !== endpoint || entry.connection.space !== connection.space) return true
          return entry.connection.groups.some((group: SyncGroupState): boolean => {
            const current = reviewedGroups.find((row: PreparedGroup): boolean => row.id === group.id)
            return group.pending.some((item: SyncPendingEdit): boolean => {
              const fact = current?.remote.find((row: SyncFact): boolean => row.key === item.key)
              return fact === undefined || !syncObserves(fact.seen, item.version)
            })
          })
        })
      }, guard)
    })
    this.lastRoundReadingPending = proposal.remaining.some((group: SyncGroupState): boolean =>
      group.id === 'reading' && group.pending.length > 0)
    if (previousCredential !== undefined && previousCredential !== credential) {
      await this.removeUnusedCredential(previousCredential).catch((): void => {})
    }
    return receipt
  }

  /** @throws 旧连接归档不可读时拒绝准备回执，不能确认尚未合并的分组。 */
  private async finishLocalReceipt(state: SyncLocalDocument, connection: SyncSavedConnection,
    committed: SyncGroupState[], localReceipt: string, fencedReplans: boolean = false): Promise<void> {
    const replaced = state.active
    const pending = state.pendingConfiguration
    state.intent = undefined
    if (fencedReplans) {
      state.replanIntents = state.replanIntents?.filter((intent: SyncCommitIntent): boolean =>
        intent.connection.endpointIdentity !== connection.endpointIdentity || intent.connection.space !== connection.space ||
        intent.connection.revision >= connection.revision)
    }
    state.stagedRecovery = state.stagedRecovery?.map((entry: SyncStagedRecovery): SyncStagedRecovery => {
      if (entry.endpointIdentity !== connection.endpointIdentity || entry.space !== connection.space) return entry
      return { endpointIdentity: entry.endpointIdentity, space: entry.space,
        groups: entry.groups.filter((group: SyncGroupState): boolean => !committed.some((item: SyncGroupState): boolean => item.id === group.id)) }
    }).filter((entry: SyncStagedRecovery): boolean => entry.groups.length > 0)
    state.localReceipt = localReceipt
    if (replaced !== undefined && replaced.endpointIdentity !== connection.endpointIdentity) {
      const archived = copySyncConnection(replaced)
      archived.credential = ''
      archived.automatic = false
      state.archives = (state.archives ?? []).filter((entry: SyncSavedConnection): boolean =>
        entry.endpointIdentity !== archived.endpointIdentity).concat(archived)
    }
    const active = copySyncConnection(connection)
    if (pending?.endpointIdentity === connection.endpointIdentity) {
      active.enabled = pending.enabled
      active.automatic = pending.automatic
      active.credential = pending.credential
      active.selected = pending.selected.slice()
    } else if (replaced?.endpointIdentity === connection.endpointIdentity) {
      active.enabled = replaced.enabled ?? true
      active.automatic = replaced.automatic
      active.credential = replaced.credential
    }
    state.syncContents = selectedGroups(state.syncContents ?? active.selected)
    active.selected = state.syncContents.slice()
    const previousGroups = replaced?.space === connection.space ? replaced.groups :
      await syncArchiveGroups(state.archives?.find((item: SyncSavedConnection): boolean =>
        item.endpointIdentity === connection.endpointIdentity && item.space === connection.space))
    active.groups = previousGroups.slice()
    committed.forEach((group: SyncGroupState): void => { active.groups = replaceGroup(active.groups, group) })
    active.lastSuccess = Date.now()
    state.active = active
    if (pending?.endpointIdentity === connection.endpointIdentity) state.pendingConfiguration = undefined
    if (active.credential !== connection.credential) {
      state.retiredCredentials = (state.retiredCredentials ?? []).concat(connection.credential)
    }
    if (replaced !== undefined && replaced.credential !== connection.credential) {
      state.retiredCredentials = (state.retiredCredentials ?? []).concat(replaced.credential)
    }
    state.archives = state.archives?.filter((entry: SyncSavedConnection): boolean => entry.endpointIdentity !== connection.endpointIdentity)
  }

  private receiptFrontier(previous: string[] | undefined, receipt: SyncRemoteManifest): string[] | undefined {
    const paths = receipt.frontier?.slice()
    if (receipt.writer !== true || paths?.length !== 1 || !paths[0].includes('/')) return paths
    const parts = paths[0].split('/')
    const prefix = parts[0] === 'v4' ? parts.slice(0, 2).join('/') + '/' : parts[0] + '/'
    return (previous ?? []).filter((path: string): boolean => !path.startsWith(prefix)).concat(paths).sort()
  }

  private publicationWriter(): string {
    const state = this.storage.load()
    return state.publicationWriter ?? state.replica
  }

  /** @throws 远端数据集读取或确认失败时向同步流程传播。 */
  private async acknowledge(provider: DeviceSyncWebDav, connection: SyncSavedConnection, remote: SyncRemoteManifest,
    guard: SyncRequestGuard): Promise<void> {
    if (remote.manifest === undefined || remote.manifest.space !== connection.space) return
    const intent = this.storage.load().intent
    if (intent === undefined) return
    const groups: SyncGroupState[] = []
    let budget = SYNC_MAX_ROUND_BYTES
    const written = intent.writtenDatasets
    for (const group of connection.groups) {
      if (!connection.selected.includes(group.id)) continue
      if (written !== undefined && !writeDatasetIds(group.id).some((id: string): boolean => written.includes(id))) {
        groups.push(group)
        continue
      }
      const coverId = coverDatasetId(group.id)
      const refs = groupDatasets(remote.manifest, group.id).concat(syncDatasetBranches(remote.manifest, coverId))
        .filter((ref: SyncDatasetRef): boolean => (written === undefined || written.includes(ref.id)) &&
          group.pending.some((row: SyncPendingEdit): boolean => {
            const dataset = writeDatasetForKey(group.id, row.key)
            return dataset === ref.id || (dataset === writeDatasetId(group.id) &&
              (ref.id === group.id || ref.id === SYNC_SHELF_DATASET))
          }))
      if (refs.length === 0 || group.pending.length === 0) {
        groups.push(group)
        continue
      }
      let received: SyncFact[] = []
      for (const ref of refs) {
        budget -= syncDatasetBytes(ref)
        if (budget < 0) throw new Error('sync_round_too_large')
        received = mergeSyncFacts(received, await this.loadDataset(provider, ref, guard, group.id))
      }
      const facts = bySyncFact(received)
      const pending = group.pending.filter((row: SyncPendingEdit): boolean => {
        const remoteFact = facts.get(row.key)
        return remoteFact === undefined || !syncObserves(remoteFact.seen, row.version)
      })
      groups.push({ id: group.id, facts: group.facts, baseline: group.baseline, pending,
        deferred: group.deferred, deferredRoots: group.deferredRoots })
    }
    // Persist the acknowledgement before applying it locally. Reuse the
    // journal so this step does not rewrite the checkpoint in a UI callback.
    await this.storage.updateInBackground((state: SyncLocalDocument): boolean => {
      if (state.intent !== intent) throw new Error('sync_local_changed')
      const confirmed = copySyncConnection(connection)
      confirmed.groups = groups
      state.intent = { connection: confirmed, expected: state.intent.expected, sent: state.intent.sent, detached: state.intent.detached,
        groupRevisions: state.intent.groupRevisions, applies: state.intent.applies, commit: state.intent.commit, commitBody: state.intent.commitBody,
        writtenDatasets: state.intent.writtenDatasets, staged: state.intent.staged, shared: state.intent.shared,
        pageDeltaCounter: state.intent.pageDeltaCounter }
      return true
    }, guard)
  }

  /** @throws 维护清理或发布失败时交由当前同步轮次处理。 */
  private async finishMaintenance(provider: DeviceSyncWebDav, remote: SyncRemoteManifest,
    guard: SyncRequestGuard): Promise<SyncRemoteManifest> {
    const current = remote.manifest
    if (current === undefined || !current.maintenance) return remote
    if (current.datasets.concat(current.previous).some((dataset: SyncDatasetRef): boolean =>
      dataset.schema !== 1 || !selectedDatasetIds(SYNC_GROUPS).includes(dataset.id))) throw new Error('sync_update_required')
    const candidates = await provider.sweepable(current, guard)
    for (const path of candidates) await provider.removeUnreferenced(path, guard)
    const next: SyncManifest = { format: current.format, schema: current.schema, minWriter: current.minWriter,
      space: current.space, revision: current.revision + 1, epoch: current.epoch, maintenance: false,
      datasets: current.datasets, previous: current.previous }
    await provider.publish(next, remote.etag, guard)
    return provider.readManifest(guard)
  }

  private retireLegacy(draft: SyncConnectionDraft, manifest: SyncManifest, guard: SyncRequestGuard): void {
    if (manifest.legacyMigration === undefined || this.retiringLegacy) return
    const provider = new DeviceSyncWebDav(draft, [], manifest.space, this.publicationWriter())
    this.retiringLegacy = true
    void provider.retireMigratedLegacy(guard).catch((error: Error): void => {
      console.warn('[KomaSync] Legacy cleanup remains pending: ' + error.message)
    }).finally((): void => { this.retiringLegacy = false })
  }

  private rememberRetired(ref: string): void {
    if (this.storage.load().retiredCredentials?.includes(ref)) return
    this.updateStateDeferred((state: SyncLocalDocument): void => {
      state.retiredCredentials = (state.retiredCredentials ?? []).concat(ref)
    })
  }

  private async removeUnusedCredential(ref: string): Promise<void> {
    const state = this.storage.load()
    if (state.pendingConfiguration?.credential === ref || state.active?.credential === ref ||
      (state.intent?.connection.credential === ref && !state.intent.detached) ||
      state.probes.some((row: SyncProbeRecord): boolean => row.credential === ref)) return
    await clearSyncCredential(ref)
    this.updateStateDeferred((value: SyncLocalDocument): void => {
      value.retiredCredentials = value.retiredCredentials?.filter((item: string): boolean => item !== ref)
    })
  }

  setAutomatic(value: boolean): void {
    const current = this.storage.load()
    if (current.pendingConfiguration !== undefined) {
      this.updateStateDeferred((state: SyncLocalDocument): void => {
        if (state.pendingConfiguration !== undefined) state.pendingConfiguration.automatic = value
      })
      return
    }
    if (current.active === undefined || current.active.automatic === value) return
    this.updateStateDeferred((state: SyncLocalDocument): void => { if (state.active !== undefined) state.active.automatic = value })
  }

  setSelection(input: SyncGroup[]): void {
    const current = this.storage.load()
    const selected = selectedGroups(input)
    const before = this.selection()
    if (selected.join(',') === before.join(',')) return
    const configuration = this.configuration()
    this.updateStateDeferred((state: SyncLocalDocument): void => {
      state.syncContents = selected.slice()
      if (configuration !== undefined) this.adjustIntentSelection(state, configuration.endpointIdentity, selected)
      const pending = state.pendingConfiguration
      if (pending !== undefined) {
        pending.selected = selected.slice()
        return
      }
      const active = state.active
      if (active === undefined) {
        if (configuration !== undefined) {
          state.pendingConfiguration = { credential: configuration.credential, endpointIdentity: configuration.endpointIdentity,
            selected: selected.slice(), automatic: configuration.automatic, enabled: configuration.enabled !== false }
        }
        return
      }
      const explicit = syncRequiresExplicitReview(active)
      active.selected = selected.slice()
      if (!explicit) {
        active.reviewRequired = active.groups.some((group: SyncGroupState): boolean =>
          selected.includes(group.id) && (group.deferred?.length ?? 0) > 0)
      }
    })
    this.generation++
    this.reviewGeneration++
    this.prepared = undefined
    before.forEach((group: SyncGroup): void => {
      if (!selected.includes(group)) this.groupEpochs.set(group, (this.groupEpochs.get(group) ?? 0) + 1)
    })
  }

  private adjustIntentSelection(state: SyncLocalDocument, endpoint: string, selected: SyncGroup[]): void {
    const intent = state.intent
    if (intent === undefined || intent.detached || intent.connection.endpointIdentity !== endpoint) return
    if (intent.connection.selected.some((id: SyncGroup): boolean => !selected.includes(id))) {
      state.intent = detachedIntent(intent, state)
    } else {
      // An earlier published round may finish, but must not overwrite a newer scope choice.
      const connection = copySyncConnection(intent.connection)
      connection.selected = selected.slice()
      state.intent = { connection, expected: intent.expected, sent: intent.sent, detached: intent.detached,
        commit: intent.commit, commitBody: intent.commitBody, applies: intent.applies, groupRevisions: intent.groupRevisions,
        writtenDatasets: intent.writtenDatasets, staged: intent.staged, shared: intent.shared,
        pageDeltaCounter: intent.pageDeltaCounter }
    }
  }

  groupScope(group: SyncGroup): string {
    const active = this.active()
    if (active === undefined || !active.selected.includes(group) || this.restoreInProgress) return ''
    return active.space + ':' + group + ':' + (this.groupEpochs.get(group) ?? 0)
  }

  knownGroupKeys(group: SyncGroup): string[] {
    return syncGroupFacts(this.active()?.groups.find((entry: SyncGroupState): boolean => entry.id === group))
      .map((fact: SyncFact): string => fact.key)
  }

  readingScope(): string {
    return this.groupScope('reading')
  }

  cleared(group: SyncGroup, key: string): SyncVersion[] {
    return syncGroupFacts(this.active()?.groups.find((entry: SyncGroupState): boolean => entry.id === group))
      .find((fact: SyncFact): boolean => fact.key === key)?.cleared.slice() ?? []
  }

  hasUnseenBarrier(group: SyncGroup, key: string, observed: SyncVersion[], cleared: SyncVersion[] = []): boolean {
    const fact = syncGroupFacts(this.active()?.groups.find((entry: SyncGroupState): boolean => entry.id === group))
      .find((entry: SyncFact): boolean => entry.key === key)
    return fact?.barriers.some((edit: SyncEdit): boolean => !syncObserves(observed, edit.version)) === true ||
      fact?.cleared.some((version: SyncVersion): boolean => !syncObserves(cleared, version)) === true
  }

  observed(group: SyncGroup, key: string): SyncVersion[] {
    return syncGroupFacts(this.active()?.groups.find((entry: SyncGroupState): boolean => entry.id === group))
      .find((fact: SyncFact): boolean => fact.key === key)?.seen.slice() ?? []
  }

  // One synchronous capture only. Local books can produce no sync keys at
  // all. Leave the checkpoint deferred until the first eligible key, and
  // never keep this index across a write, connection change or await.
  batchObservations(group: SyncGroup): (key: string) => SyncVersion[] {
    let index: Map<string, SyncFact> | undefined = undefined
    return (key: string): SyncVersion[] => {
      if (index === undefined) {
        const facts = syncGroupFacts(this.active()?.groups.find((entry: SyncGroupState): boolean => entry.id === group))
        index = new Map<string, SyncFact>()
        for (const item of facts) {
          if (!index.has(item.key)) index.set(item.key, item)
        }
      }
      return index.get(key)?.seen.slice() ?? []
    }
  }

  knownReadingValue(key: string): string | undefined {
    const fact = syncGroupFacts(this.active()?.groups.find((group: SyncGroupState): boolean => group.id === 'reading'))
      .find((item: SyncFact): boolean => item.key === key)
    return fact === undefined ? undefined : syncGroupVisibleValue('reading', fact)
  }

  hasShelfMove(key: string): boolean {
    return syncGroupFacts(this.active()?.groups.find((group: SyncGroupState): boolean => group.id === 'shelf'))
      .find((fact: SyncFact): boolean => fact.key === key)
      ?.barriers.some((edit: SyncEdit): boolean => syncShelfMove(edit.value) !== undefined) === true
  }

  async assertReadingUnprotected(keys: string[]): Promise<void> {
    const local = await this.owner.snapshot('reading', false, undefined, undefined, false)
    if (keys.some((key: string): boolean => local.protectedKeys?.includes(key) === true)) {
      throw new Error('sync_reading_local_change_pending')
    }
  }

  readingWritePending(version: SyncVersion | undefined): boolean {
    if (version === undefined) return false
    return this.active()?.groups.find((row: SyncGroupState): boolean => row.id === 'reading')
      ?.pending.some((row: SyncPendingEdit): boolean => row.version.replica === version.replica &&
        row.version.sequence === version.sequence) ?? false
  }

  recordEdits(group: SyncGroup, actions: DeviceSyncLocalEdit[], receipt?: SyncReadingReceipt): SyncVersion | undefined {
    const change = this.prepareEdits(this.storage.load(), group, actions, receipt)
    if (change === undefined) return undefined
    this.updateStateDeferred(change.apply)
    return change.version
  }

  async recordReadingEdits(actions: DeviceSyncLocalEdit[], receipt: SyncReadingReceipt, guard: () => void): Promise<SyncVersion | undefined> {
    let version: SyncVersion | undefined
    await this.storage.updateInBackground(async (state: SyncLocalDocument): Promise<boolean> => {
      const group = state.active?.groups.find((row: SyncGroupState): boolean => row.id === 'reading')
      const budget = new DeviceSyncSliceBudget(guard)
      await prepareSyncGroup(group, budget)
      if (group !== undefined && actions.length > 0) {
        await prepareSyncEditIndex(group.facts, budget)
        await prepareSyncEditIndex(group.baseline, budget)
      }
      guard()
      const toValidate: SyncFact[] = []
      const change = this.prepareEdits(state, 'reading', actions, receipt, toValidate)
      version = change?.version
      if (change === undefined) return false
      // Validate exactly the resulting facts before applying the edit or its receipt.
      if (toValidate.length > 0) await taskpool.execute(validateRecordedReadingFacts, toValidate)
      change.apply(state)
      return true
    }, guard, true)
    return version
  }

  private prepareEdits(current: SyncLocalDocument, group: SyncGroup, actions: DeviceSyncLocalEdit[],
    receipt?: SyncReadingReceipt, toValidate?: SyncFact[]): SyncLocalEditChange | undefined {
    const active = current.active
    if (active === undefined || !active.selected.includes(group) ||
      (active.restoreReview === true && syncRequiresExplicitReview(active)) || this.restoreInProgress) return
    const previous = active.groups.find((item: SyncGroupState): boolean => item.id === group)
    if (previous === undefined || (actions.length === 0 && receipt === undefined) ||
      current.readingReceipts?.some((item: SyncReadingReceipt): boolean => item.key === receipt?.key && item.id === receipt?.id)) return
    const facts = new SyncEditRows<SyncFact>(actions.length === 0 ? [] : syncGroupFacts(previous))
    const baseline = new SyncEditRows<SyncLocalValue>(actions.length === 0 ? [] : syncGroupBaseline(previous))
    const pending: SyncPendingEdit[] = []
    const version: SyncVersion = { replica: current.replica, sequence: current.counter + 1 }
    actions.forEach((action: DeviceSyncLocalEdit): void => {
      const old = facts.get(action.key) ?? emptySyncFact(action.key)
      if (action.kind === 'set' && syncVisibleValue(old) === action.value && syncVisibleHeads(old).length <= 1) return
      const updated = applySyncEdit(old, { version, observed: action.observed ?? old.seen, kind: action.kind, value: action.value })
      if (toValidate === undefined) checkSyncGroupFact(group, updated)
      else toValidate.push(updated)
      facts.set(updated)
      pending.push({ key: action.key, version })
      if (action.value === '') baseline.delete(action.key)
      else baseline.set({ key: action.key, value: action.value })
    })
    const changed = pending.length > 0
    if (!changed && receipt === undefined) return
    const next: SyncGroupState | undefined = changed ? {
      id: previous.id, facts: facts.finish(), pending: previous.pending.concat(pending), baseline: baseline.finish(),
      deferred: previous.deferred, deferredRoots: previous.deferredRoots,
    } : undefined
    const apply = (state: SyncLocalDocument): void => {
      if (next !== undefined) {
        state.counter = version.sequence
        if (state.active !== undefined) state.active.groups = replaceGroup(active.groups, next)
      }
      if (receipt !== undefined) {
        state.readingReceipts = (state.readingReceipts ?? []).filter((item: SyncReadingReceipt): boolean =>
          item.key !== receipt.key).concat({ key: receipt.key, id: receipt.id, version: changed ? version : undefined })
      }
    }
    return { apply, version: changed ? version : undefined }
  }

  recoverOnForeground(): Promise<void> {
    if (!this.isEnabled()) return Promise.resolve()
    if (this.running !== undefined) return this.running.then((): void => {})
    if (this.focusRunning !== undefined) return this.focusRunning.then((): Promise<void> => this.recoverOnForeground())
    return this.start(async (): Promise<void> => {
      await this.cleanProbes()
      await this.recoverIntent()
    })
  }

  private async rememberRemote(space: string, remote: SyncRemoteManifest, guard: SyncRequestGuard,
    clearIntent: boolean = false): Promise<void> {
    const manifest = remote.manifest
    const newFrontier = remote.frontier
    await this.storage.updateInBackground((state: SyncLocalDocument): boolean => {
      const active = state.active
      let changed = false
      if (manifest !== undefined && manifest.space === space && active?.space === space &&
        (remote.journal || active.revision < manifest.revision)) {
        const oldFrontier = active.frontier
        const sameFrontier = oldFrontier === undefined ? newFrontier === undefined :
          newFrontier !== undefined && oldFrontier.length === newFrontier.length &&
          oldFrontier.every((path: string, index: number): boolean => path === newFrontier[index])
        if (active.revision !== manifest.revision || active.manifestHash !== remote.hash || !sameFrontier) {
          active.revision = manifest.revision
          active.manifestHash = remote.hash
          active.frontier = newFrontier?.slice()
          changed = true
        }
      }
      if (clearIntent && state.intent !== undefined) {
        state.intent = undefined
        changed = true
      }
      return changed
    }, guard)
  }

  /** @throws 未完成提交的读取、重试或验证失败时向同步轮次传播。 */
  private async recoverIntent(allowDisabled: boolean = false, requestGuard?: SyncRequestGuard): Promise<void> {
    if (!this.isEnabled() && !allowDisabled) return
    const starting = this.storage.load()
    const intent = starting.intent
    if (intent === undefined || intent.detached || this.restoreInProgress) return
    const generationGuard = allowDisabled ? this.guard(this.generation) : this.transferGuard(this.generation)
    const guard = (): void => { generationGuard(); requestGuard?.() }
    const decode = new DeviceSyncSliceBudget(guard, true)
    const staged = starting.stagedRecovery?.find((entry: SyncStagedRecovery): boolean =>
      entry.endpointIdentity === intent.connection.endpointIdentity && entry.space === intent.connection.space)
    if (staged !== undefined) {
      for (const group of staged.groups) await prepareSyncGroup(group, decode)
      for (const group of intent.staged ?? []) await prepareSyncGroup(group, decode)
    }
    if (!intent.sent) {
      // Old clients did not save staged observations. Since this intent never
      // crossed the send boundary, re-snapshot the owner on the next plan;
      // do not adopt its proposed remote merge or rewind the local counter.
      await this.storage.updateInBackground((state: SyncLocalDocument): boolean => {
        if (state.intent === undefined || state.intent.sent || state.intent.commit !== intent.commit ||
          state.intent.expected !== intent.expected || state.intent.connection.space !== intent.connection.space ||
          state.intent.connection.endpointIdentity !== intent.connection.endpointIdentity) throw new Error('sync_local_changed')
        preserveStaged(state, intent)
        state.intent = undefined
        return true
      }, guard)
      this.rememberRetired(intent.connection.credential)
      return
    }
    await prepareSyncIntent(intent, decode)
    guard()
    if (this.storage.load().intent !== intent) throw new Error('sync_local_changed')
    const active = this.active()
    const connection = intent.connection
    // An explicit disable seals its intent when changing selection. An old
    // active selection alone can also mean that enabling a group was interrupted.
    const configured = this.configuration()
    const credential = configured?.endpointIdentity === connection.endpointIdentity ? configured.credential : connection.credential
    const provider = new DeviceSyncWebDav(await readSyncCredential(credential), connection.frontier, connection.space, this.publicationWriter())
    this.configureArchiveWitness(provider, connection.endpointIdentity)
    let receipt: SyncRemoteManifest | undefined
    try {
      if (intent.shared !== true && (await provider.readSharedHead(guard)).manifest !== undefined) {
        // Older pending edits are merged into the shared snapshot on this
        // device. Replaying their old publication would recreate the old tree.
        guard()
        await this.storage.updateInBackground((state: SyncLocalDocument): boolean => {
          if (state.intent !== intent) throw new Error('sync_local_changed')
          preserveStaged(state, intent)
          state.intent = undefined
          return true
        }, guard)
        return
      }
      receipt = intent.shared === true ? await provider.readSyncState(guard) :
        intent.commit !== undefined ? await provider.readCommit(intent.commit, guard) :
        connection.frontier !== undefined ? await provider.readManifest(guard) : await provider.readLegacyManifest(guard)
      if (receipt !== undefined && intent.commit?.startsWith('v4/') === true && intent.commitBody !== undefined) {
        await provider.verifyV4Publication(intent.commit, intent.commitBody,
          intent.writtenDatasets ?? selectedDatasetIds(connection.selected), guard)
      }
      if (receipt === undefined && intent.commitBody !== undefined) {
      // An absent reply may mean the original PUT never arrived. Replaying the
      // exact immutable bytes is safe even if that original request arrives late.
        receipt = await provider.retryCommit(intent.commitBody, guard,
          intent.writtenDatasets ?? selectedDatasetIds(connection.selected), intent.commit)
      }
    } catch (error) {
        if ((error as Error).message !== 'sync_replan_required' ||
          intent.commit === undefined || intent.commitBody === undefined ||
          !intent.commit.startsWith('v4/' + this.publicationWriter() + '/')) throw error as Error
        guard()
        // Keep the exact old publication as an exclusion fence until a newer
        // same-writer head is confirmed, including across another restart.
        provider.excludeV4Publication(intent.commit, intent.commitBody)
        await this.storage.updateInBackground((state: SyncLocalDocument): boolean => {
          if (state.intent?.commit !== intent.commit || state.intent?.commitBody !== intent.commitBody) {
            throw new Error('sync_local_changed')
          }
          preserveStaged(state, intent)
          const remaining = (state.replanIntents ?? []).filter((entry: SyncCommitIntent): boolean =>
            entry.commit !== intent.commit || entry.commitBody !== intent.commitBody)
          state.replanIntents = remaining.concat(intent)
          state.intent = undefined
          return true
        }, guard)
        return
    }
    if (receipt === undefined) throw new Error('sync_remote_result_unknown')
    if (intent.shared === true && receipt.hash !== connection.manifestHash) {
      // The previous shared index is still readable after a partial write.
      // Replan from current remote data and the original local edits.
      guard()
      await this.storage.updateInBackground((state: SyncLocalDocument): boolean => {
        if (state.intent !== intent) throw new Error('sync_local_changed')
        preserveStaged(state, intent)
        state.intent = undefined
        return true
      }, guard)
      return
    }
    if (active?.space === connection.space && intent.commit === undefined) this.checkHighWater(active, receipt)
    if (receipt.hash !== connection.manifestHash && receipt.etag === intent.expected) {
      // A process can stop between persisting the sending intent and issuing
      // its conditional request. The original head still admits a fresh plan.
      await this.storage.updateInBackground((state: SyncLocalDocument): boolean => {
        if (state.intent !== intent) throw new Error('sync_local_changed')
        preserveStaged(state, intent)
        state.intent = undefined
        return true
      }, guard)
      await this.removeUnusedCredential(connection.credential)
      return
    }
    if (receipt.manifest === undefined || receipt.manifest.space !== connection.space ||
      receipt.manifest.revision < connection.revision) throw new Error('sync_remote_result_unknown')
    if (receipt.hash !== connection.manifestHash) {
      await this.acknowledge(provider, connection, receipt, guard)
      const state = this.storage.load()
      if (state.intent === undefined) return
      const acknowledged = state.intent
      const pending = acknowledged.connection.groups
      await this.storage.updateInBackground((value: SyncLocalDocument): boolean => {
        if (value.intent !== acknowledged) throw new Error('sync_local_changed')
        value.intent = undefined
        if (value.active?.space !== connection.space) {
          const recovered = copySyncConnection(connection)
          recovered.groups = pending
          recovered.reviewRequired = true
          recovered.requiresExplicitReview = true
          recovered.lastError = 'sync_remote_committed_locally_changed'
          value.active = recovered
        } else {
          pending.forEach((group: SyncGroupState): void => {
            const currentGroup = value.active?.groups.find((entry: SyncGroupState): boolean => entry.id === group.id)
            if (currentGroup === undefined || value.active === undefined) return
            const combined: SyncGroupState = { id: group.id, facts: mergeSyncFacts(syncGroupFacts(currentGroup), group.facts),
              baseline: currentGroup.baseline, pending: currentGroup.pending.concat(group.pending), deferred: currentGroup.deferred,
              deferredRoots: currentGroup.deferredRoots }
            value.active.groups = replaceGroup(value.active.groups, combined)
          })
        }
        return true
      }, guard)
      return
    }
    if (intent.shared === true && (intent.writtenDatasets?.length ?? 0) > 0) {
      const manifest = receipt.manifest
      await provider.verifySharedWrite(receipt, intent.writtenDatasets ?? [], guard,
        async (id: string, ref: SyncShardRef): Promise<string | undefined> => {
          const group = SYNC_GROUPS.find((entry: SyncGroup): boolean =>
            groupDatasets(manifest, entry).some((dataset: SyncDatasetRef): boolean => dataset.id === id) ||
              coverDatasetId(entry) === id)
          if (group === undefined || this.shardCache === undefined) return undefined
          return this.shardCache.read(provider.cacheScope(), group, id, ref)
        })
    }
    let snapshots: SyncLocalSnapshot[] = []
    try {
      if (intent.pageDeltaCounter !== undefined && intent.pageDeltaCounter !== starting.counter) {
        throw new Error('sync_local_changed')
      }
      snapshots = await this.assertRevisions(intent.groupRevisions)
    } catch (_error) {
      guard()
      if ((receipt.writer || intent.shared === true) && active?.space === connection.space && !syncRequiresExplicitReview(active)) {
        // A new reading save can race the old local apply. The exact remote
        // publication is already durable. The next plan reads it and applies
        // against the latest owner snapshots, keeping any later local dots.
        receipt.frontier = this.receiptFrontier(active.frontier, receipt)
        await this.rememberRemote(connection.space, receipt, guard, true)
        return
      }
      await this.storage.updateInBackground((state: SyncLocalDocument): boolean => {
        if (state.intent !== intent) throw new Error('sync_local_changed')
        state.intent = undefined
        if (state.active?.space !== connection.space) state.active = copySyncConnection(connection)
        if (state.active !== undefined) {
          state.active.reviewRequired = true
          state.active.requiresExplicitReview = true
          state.active.lastError = 'sync_remote_committed_locally_changed'
        }
        return true
      }, guard)
      throw new Error('sync_review_required')
    }
    await this.acknowledge(provider, connection, receipt, guard)
    connection.frontier = this.receiptFrontier(connection.frontier, receipt)
    const accepted = this.storage.load().intent?.connection.groups ?? connection.groups
    // Older persisted intents could contain an empty apply for a fixed host
    // setting. Keep their exact remote commit, but use the same checked owner
    // snapshot for both the local apply and its receipt baseline.
    const applies = intent.applies.map((group: SyncApplyGroup): SyncApplyGroup => {
      const index = intent.groupRevisions.findIndex((item: SyncOwnerRevision): boolean => item.group === group.group)
      const retained = snapshots[index]?.retainedDeletionKeys ?? []
      return { group: group.group, changes: group.changes.filter((change: SyncLocalValue): boolean =>
        change.value !== '' || !retained.includes(change.key)) }
    })
    const committed = applyReceiptBaselines(accepted, applies)
    await this.owner.commit(applies, intent.groupRevisions, (localReceipt: string): Promise<SyncPreparedReceipt> => {
      guard()
      if (this.storage.load().counter !== starting.counter) throw new Error('sync_local_changed')
      return this.storage.prepareReceipt(async (state: SyncLocalDocument): Promise<void> => {
        await this.finishLocalReceipt(state, connection, committed, localReceipt,
          intent.commit?.startsWith('v4/' + this.publicationWriter() + '/') === true)
      }, guard)
    })
  }

  async disconnect(): Promise<void> {
    const current = this.storage.load()
    const selected = this.selection()
    this.generation++
    const guard = this.guard(this.generation)
    this.prepared = undefined
    this.tested = undefined
    SYNC_GROUPS.forEach((group: SyncGroup): void => { this.groupEpochs.set(group, (this.groupEpochs.get(group) ?? 0) + 1) })
    this.cache.clear()
    this.cacheSize = 0
    const active = current.active
    const pendingCredential = current.pendingConfiguration?.credential
    const probeCredentials = current.probes.map((probe: SyncProbeRecord): string => probe.credential)
    if (pendingCredential !== undefined) probeCredentials.push(pendingCredential)
    if (current.intent?.connection.credential) probeCredentials.push(current.intent.connection.credential)
    probeCredentials.push(...(current.retiredCredentials ?? []))
    // Explicitly forgetting this service also withdraws its probe credentials.
    // Remote files are retained; a different service owns its own state/store.
    await this.storage.updateInBackground((state: SyncLocalDocument): boolean => {
      state.syncContents = selected.slice()
      state.probes = []
      state.pendingConfiguration = undefined
      if (state.intent !== undefined) state.intent = detachedIntent(state.intent, state)
      state.retiredCredentials = Array.from(new Set<string>((state.retiredCredentials ?? []).concat(probeCredentials)))
      return true
    }, guard)
    if (active === undefined) {
      for (const ref of probeCredentials) await this.removeUnusedCredential(ref)
      return
    }
    const archive = copySyncConnection(active)
    archive.credential = ''
    archive.automatic = false
    await this.storage.updateInBackground((state: SyncLocalDocument): boolean => {
      state.active = undefined
      state.archives = (state.archives ?? []).filter((item: SyncSavedConnection): boolean =>
        item.endpointIdentity !== archive.endpointIdentity).concat(archive)
      state.retiredCredentials = (state.retiredCredentials ?? []).concat(active.credential)
      if (state.intent !== undefined) state.intent = detachedIntent(state.intent, state)
      return true
    }, guard)
    await this.removeUnusedCredential(active.credential)
    for (const ref of probeCredentials) await this.removeUnusedCredential(ref)
  }

  async beginRestore(catalogMerge: boolean = false): Promise<void> {
    this.generation++
    this.prepared = undefined
    this.restoreInProgress = true
    SYNC_GROUPS.forEach((group: SyncGroup): void => { this.groupEpochs.set(group, (this.groupEpochs.get(group) ?? 0) + 1) })
    // A catalog merge shares the local commit lock and preserves the sync
    // baseline and pending intents. Its journal rolls back only the local data.
    if (catalogMerge) return
    const current = this.storage.load()
    this.restoreBefore = current.active
    this.restoreBeforeIntent = current.intent
    this.restoreBeforeConfiguration = current.pendingConfiguration
    if (this.restoreBefore !== undefined || this.restoreBeforeIntent !== undefined || this.restoreBeforeConfiguration !== undefined) {
      const guard = this.restoreGuard(this.generation)
      await this.storage.updateInBackground((state: SyncLocalDocument): boolean => {
        if (state.pendingConfiguration !== undefined) state.pendingConfiguration.enabled = false
        if (state.active !== undefined) {
          state.active.reviewRequired = true
          state.active.requiresExplicitReview = true
          state.active.restoreReview = true
        }
        if (state.intent !== undefined) state.intent = detachedIntent(state.intent, state)
        return true
      }, guard)
    }
  }

  private restoreGuard(expected: number): SyncRequestGuard {
    return (): void => {
      if (this.generation !== expected || !this.restoreInProgress) throw new Error('sync_connection_changed')
    }
  }

  async finishRestore(committed: boolean): Promise<void> {
    const prior = this.restoreBefore
    const priorIntent = this.restoreBeforeIntent
    const priorConfiguration = this.restoreBeforeConfiguration
    this.restoreBefore = undefined
    this.restoreBeforeIntent = undefined
    this.restoreBeforeConfiguration = undefined
    try {
      if (committed || (prior === undefined && priorIntent === undefined && priorConfiguration === undefined)) return
      const guard = this.restoreGuard(this.generation)
      await this.storage.updateInBackground((state: SyncLocalDocument): boolean => {
        if (priorConfiguration !== undefined) state.pendingConfiguration = priorConfiguration
        if (prior !== undefined && state.active?.space === prior.space) {
          state.active.reviewRequired = prior.reviewRequired
          state.active.requiresExplicitReview = prior.requiresExplicitReview
          state.active.restoreReview = prior.restoreReview
        }
        if (priorIntent !== undefined && state.intent?.connection.manifestHash === priorIntent.connection.manifestHash) {
          state.intent = priorIntent
        }
        return true
      }, guard)
    } finally {
      this.restoreInProgress = false
    }
  }
}
