import {
  applySyncEdit, emptySyncFact, mergeSyncFacts, syncObserves, syncVisibleHeads, syncVisibleValue, SyncEdit,
  SyncEditKind, SyncFact, SyncGroup, SyncVersion,
} from './DeviceSyncFacts'
import {
  CATEGORY_SYNC_PREFIX, checkSyncGroupFact, hasNewerCompleteRemoteReading, SyncChapterCatalog, SyncPositionValue,
  SyncRecentValue, syncBucketKey, syncGroupVisibleValue, syncKey, syncKeyParts, syncNumberedCategoryName,
  syncReadingProgressFromValues, syncSharedCategoryId,
  SYNC_READING_DATASET, SYNC_SHELF_CATALOG_DATASET, SYNC_SMART_CATEGORIES_DATASET, SYNC_READER_SETTINGS_DATASET, SYNC_SUBSCRIPTIONS_DATASET,
  SYNC_SEARCH_DATASET, SYNC_FOOTPRINT_DATASET, syncShelfMove, syncShelfMoveDestination,
} from './DeviceSyncData'
import {
  buildSyncDataset, newSyncManifest, syncDatasetBytes, SyncDatasetRef, SyncManifest, SyncObject, SYNC_MAX_ROUND_BYTES,
} from './DeviceSyncWire'
import { SyncGroupState, SyncLocalSnapshot, SyncLocalValue, SyncOwnerRevision, SyncPendingEdit,
  SyncRestoreEdit } from './DeviceSyncStorage'
import { SyncApplyGroup } from './DeviceSyncOwner'
import { sameSyncStateValue } from './DeviceSyncStateDelta'

export interface SyncMergeChoice {
  group: SyncGroup
  key: string
  useLocal: boolean
  useBeforeRestore?: boolean
}

export interface PreparedGroup {
  coverUnavailable?: boolean
  id: SyncGroup
  local: SyncLocalSnapshot
  remote: SyncFact[]
  previous?: SyncGroupState
  requiresPreview: boolean
  resetBaseline: boolean
  removed: string[]
  published?: SyncFact[]
  migrating?: SyncFact[]
  degraded?: boolean
}

export interface ProposedSync {
  writtenDatasets?: string[]
  manifest: SyncManifest
  objects: SyncObject[]
  groups: SyncGroupState[]
  staged: SyncGroupState[]
  remaining: SyncGroupState[]
  applies: SyncApplyGroup[]
  revisions: SyncOwnerRevision[]
  counter: number
  initialCounter: number
  publish: boolean
}

const PLAN_CHUNK_CHARS = 64 * 1024
const PLAN_TRANSFER_ROWS = 64

interface PackedPlanGroup {
  id: SyncGroup
  facts: string[]
  baseline: string[]
  pending: string[]
  deferred?: string[]
  deferredRoots?: string[]
}

interface PackedPlanApply {
  group: SyncGroup
  changes: string[]
}

export interface PackedPlanInput {
  header: string
  removed: string[]
  readingHistoryKeys?: string[]
  protectedKeys?: string[]
  restoreEdits?: string[]
  labels?: string[]
  deferred?: string[]
  deferredRoots?: string[]
  values: string[]
  remote: string[]
  published?: string[]
  migrating?: string[]
  previousFacts?: string[]
  previousBaseline?: string[]
  previousPending?: string[]
}

export async function packInputRows<T>(rows: T[],
  yieldIfNeeded: () => Promise<void> | undefined): Promise<string[]> {
  const result: string[] = []
  for (let start = 0; start < rows.length; start += PLAN_TRANSFER_ROWS) {
    const pause = yieldIfNeeded()
    if (pause !== undefined) await pause
    result.push(JSON.stringify(rows.slice(start, start + PLAN_TRANSFER_ROWS)))
  }
  return result
}

function unpackInputRows<T>(chunks: string[]): T[] {
  const rows: T[] = []
  for (const chunk of chunks) {
    for (const row of JSON.parse(chunk) as T[]) rows.push(row)
  }
  return rows
}

async function packPreviewLabels(labels: Record<string, string>,
  yieldIfNeeded: () => Promise<void> | undefined): Promise<string[]> {
  const keys = Object.keys(labels)
  const chunks: string[] = []
  for (let start = 0; start < keys.length; start += PLAN_TRANSFER_ROWS) {
    const pause = yieldIfNeeded()
    if (pause !== undefined) await pause
    const rows: SyncLocalValue[] = []
    for (let i = start; i < Math.min(start + PLAN_TRANSFER_ROWS, keys.length); i++) {
      rows.push({ key: keys[i], value: labels[keys[i]] })
    }
    chunks.push(JSON.stringify(rows))
  }
  return chunks
}

// Group metadata can be as large as the facts, especially after a restore.
// Keep the header bounded and preserve absent vs. empty deferred roots: only
// the former ask the planner to infer dependencies from an older connection.
export async function packSyncPlanInput(groups: PreparedGroup[],
  yieldIfNeeded: () => Promise<void> | undefined, mode: 'complete' | 'preview' | 'commit' = 'complete'): Promise<PackedPlanInput[]> {
  const result: PackedPlanInput[] = []
  for (const row of groups) {
    const pause = yieldIfNeeded()
    if (pause !== undefined) await pause
    const previous = row.previous
    const local = row.local
    const header: PreparedGroup = {
      id: row.id, coverUnavailable: row.coverUnavailable, degraded: row.degraded,
      requiresPreview: row.requiresPreview, resetBaseline: row.resetBaseline, removed: [],
      remote: [], previous: previous === undefined ? undefined : {
        id: previous.id, facts: [], baseline: [], pending: [],
      },
      // A preview has neither a publisher nor a durable receipt. The
      // original groups retain the owner revisions for confirmation.
      local: { values: [], revision: mode === 'preview' ? '' : local.revision, skipped: local.skipped,
        readingOutsideScope: local.readingOutsideScope, retainedDeletionKeys: local.retainedDeletionKeys,
        defaultKeys: local.defaultKeys, unsetKeys: local.unsetKeys },
    }
    result.push({
      header: JSON.stringify(header), removed: await packInputRows(row.removed, yieldIfNeeded),
      readingHistoryKeys: local.readingHistoryKeys === undefined ? undefined : await packInputRows(local.readingHistoryKeys, yieldIfNeeded),
      protectedKeys: local.protectedKeys === undefined ? undefined : await packInputRows(local.protectedKeys, yieldIfNeeded),
      restoreEdits: local.restoreEdits === undefined ? undefined : await packInputRows(local.restoreEdits, yieldIfNeeded),
      labels: mode === 'commit' || local.labels === undefined ? undefined : await packPreviewLabels(local.labels, yieldIfNeeded),
      deferred: previous?.deferred === undefined ? undefined : await packInputRows(previous.deferred, yieldIfNeeded),
      deferredRoots: previous?.deferredRoots === undefined ? undefined : await packInputRows(previous.deferredRoots, yieldIfNeeded),
      values: await packInputRows(local.values, yieldIfNeeded),
      remote: await packInputRows(row.remote, yieldIfNeeded),
      published: mode === 'preview' || row.published === undefined ? undefined : await packInputRows(row.published, yieldIfNeeded),
      migrating: mode === 'preview' || row.migrating === undefined ? undefined : await packInputRows(row.migrating, yieldIfNeeded),
      previousFacts: previous === undefined ? undefined : await packInputRows(previous.facts, yieldIfNeeded),
      previousBaseline: previous === undefined ? undefined : await packInputRows(previous.baseline, yieldIfNeeded),
      previousPending: previous === undefined ? undefined : await packInputRows(previous.pending, yieldIfNeeded),
    })
  }
  return result
}

export function unpackSyncPlanInput(groups: PackedPlanInput[]): PreparedGroup[] {
  return groups.map((packed: PackedPlanInput): PreparedGroup => {
    const row = JSON.parse(packed.header) as PreparedGroup
    row.removed = unpackInputRows<string>(packed.removed)
    if (packed.readingHistoryKeys !== undefined) row.local.readingHistoryKeys = unpackInputRows<string>(packed.readingHistoryKeys)
    if (packed.protectedKeys !== undefined) row.local.protectedKeys = unpackInputRows<string>(packed.protectedKeys)
    if (packed.restoreEdits !== undefined) row.local.restoreEdits = unpackInputRows<SyncRestoreEdit>(packed.restoreEdits)
    if (packed.labels !== undefined) {
      const labels: Record<string, string> = {}
      for (const chunk of packed.labels) {
        for (const label of JSON.parse(chunk) as SyncLocalValue[]) labels[label.key] = label.value
      }
      row.local.labels = labels
    }
    row.local.values = unpackInputRows<SyncLocalValue>(packed.values)
    row.remote = unpackInputRows<SyncFact>(packed.remote)
    if (packed.published !== undefined) row.published = unpackInputRows<SyncFact>(packed.published)
    if (packed.migrating !== undefined) row.migrating = unpackInputRows<SyncFact>(packed.migrating)
    if (row.previous !== undefined) {
      if (packed.deferred !== undefined) row.previous.deferred = unpackInputRows<string>(packed.deferred)
      if (packed.deferredRoots !== undefined) row.previous.deferredRoots = unpackInputRows<string>(packed.deferredRoots)
      row.previous.facts = unpackInputRows<SyncFact>(packed.previousFacts ?? [])
      row.previous.baseline = unpackInputRows<SyncLocalValue>(packed.previousBaseline ?? [])
      row.previous.pending = unpackInputRows<SyncPendingEdit>(packed.previousPending ?? [])
    }
    return row
  })
}

export interface PackedSyncPlan {
  manifest: string
  objects: SyncObject[]
  groups: PackedPlanGroup[]
  staged: PackedPlanGroup[]
  remainingPending: string[][]
  applies: PackedPlanApply[]
  revisions: string
  counter: number
  initialCounter: number
  publish: boolean
  writtenDatasets?: string[]
  reusedRows: number
}

interface PlanRow {
  key: string
}

function packPlanRows<T extends PlanRow>(rows: T[], previous?: T[], onReuse?: () => void): string[] {
  const chunks: string[] = []
  const index = new Map<string, number>()
  previous?.forEach((row: T, offset: number): void => { index.set(row.key, offset) })
  let part: string[] = []
  let chars = 2
  for (const row of rows) {
    const offset = index.get(row.key)
    let item: string
    if (offset !== undefined && sameSyncStateValue(previous?.[offset], row)) {
      item = offset.toString()
      if (onReuse !== undefined) onReuse()
    } else {
      item = JSON.stringify(row)
    }
    if (part.length > 0 && (part.length >= PLAN_TRANSFER_ROWS || chars + item.length > PLAN_CHUNK_CHARS)) {
      chunks.push('[' + part.join(',') + ']')
      part = []
      chars = 2
    }
    part.push(item)
    chars += item.length + 1
  }
  if (part.length > 0) chunks.push('[' + part.join(',') + ']')
  return chunks
}

function packPlanGroup(group: SyncGroupState, previous: SyncGroupState | undefined, onReuse: () => void): PackedPlanGroup {
  return { id: group.id, facts: packPlanRows(group.facts, previous?.facts, onReuse),
    baseline: packPlanRows(group.baseline, previous?.baseline, onReuse),
    pending: packPlanRows(group.pending, previous?.pending, onReuse),
    deferred: group.deferred, deferredRoots: group.deferredRoots }
}

/** Send unchanged rows by index into the exact snapshot this worker received.
 * The caller reuses those immutable rows, so journaling skips the deep comparison.
 * This representation is confined to the TaskPool round trip. */
export function packSyncPlan(plan: ProposedSync, prepared: PreparedGroup[]): PackedSyncPlan {
  const previous = new Map<SyncGroup, SyncGroupState>()
  for (const entry of prepared) {
    if (entry.previous !== undefined) previous.set(entry.id, entry.previous)
  }
  let reusedRows = 0
  const reuse = (): void => { reusedRows++ }
  return {
    manifest: JSON.stringify(plan.manifest), objects: plan.objects,
    groups: plan.groups.map((group: SyncGroupState): PackedPlanGroup => packPlanGroup(group, previous.get(group.id), reuse)),
    staged: plan.staged.map((group: SyncGroupState): PackedPlanGroup => packPlanGroup(group, previous.get(group.id), reuse)),
    remainingPending: plan.remaining.map((group: SyncGroupState): string[] =>
      packPlanRows(group.pending, previous.get(group.id)?.pending, reuse)),
    applies: plan.applies.map((apply: SyncApplyGroup): PackedPlanApply =>
      ({ group: apply.group, changes: packPlanRows(apply.changes) })),
    revisions: JSON.stringify(plan.revisions), counter: plan.counter, initialCounter: plan.initialCounter,
    publish: plan.publish, writtenDatasets: plan.writtenDatasets, reusedRows,
  }
}

export async function unpackPlanRows<T>(chunks: string[], yieldIfNeeded: () => Promise<void> | undefined,
  previous?: T[]): Promise<T[]> {
  const result: T[] = []
  let sameOrder = previous !== undefined
  for (const chunk of chunks) {
    const pause = yieldIfNeeded()
    if (pause !== undefined) await pause
    for (const row of JSON.parse(chunk) as (T | number)[]) {
      if (typeof row !== 'number') {
        result.push(row as T)
        sameOrder = false
      } else {
        const retained = previous?.[row]
        if (retained === undefined) throw new Error('sync_invalid_plan')
        if (row !== result.length) sameOrder = false
        result.push(retained)
      }
    }
  }
  // A whole unchanged list also skips the journal's key and order indexing.
  if (sameOrder && previous !== undefined && result.length === previous.length) return previous
  return result
}

async function unpackPlanGroup(group: PackedPlanGroup,
  yieldIfNeeded: () => Promise<void> | undefined, previous?: SyncGroupState): Promise<SyncGroupState> {
  return { id: group.id, facts: await unpackPlanRows<SyncFact>(group.facts, yieldIfNeeded, previous?.facts),
    baseline: await unpackPlanRows<SyncLocalValue>(group.baseline, yieldIfNeeded, previous?.baseline),
    pending: await unpackPlanRows<SyncPendingEdit>(group.pending, yieldIfNeeded, previous?.pending),
    deferred: group.deferred, deferredRoots: group.deferredRoots }
}

export async function unpackSyncPlan(packed: PackedSyncPlan, prepared: PreparedGroup[],
  yieldIfNeeded: () => Promise<void> | undefined): Promise<ProposedSync> {
  const groups: SyncGroupState[] = []
  const staged: SyncGroupState[] = []
  const remaining: SyncGroupState[] = []
  const applies: SyncApplyGroup[] = []
  for (const group of packed.groups) {
    const previous = prepared.find((entry: PreparedGroup): boolean => entry.id === group.id)?.previous
    const decoded = await unpackPlanGroup(group, yieldIfNeeded, previous)
    const pending = await unpackPlanRows<SyncPendingEdit>(packed.remainingPending[groups.length], yieldIfNeeded,
      previous?.pending)
    groups.push(decoded)
    remaining.push({ id: decoded.id, facts: decoded.facts, baseline: decoded.baseline,
      pending, deferred: decoded.deferred, deferredRoots: decoded.deferredRoots })
  }
  for (const group of packed.staged) {
    const previous = prepared.find((entry: PreparedGroup): boolean => entry.id === group.id)?.previous
    staged.push(await unpackPlanGroup(group, yieldIfNeeded, previous))
  }
  for (const row of packed.applies) {
    applies.push({ group: row.group, changes: await unpackPlanRows<SyncLocalValue>(row.changes, yieldIfNeeded) })
  }
  const pause = yieldIfNeeded()
  if (pause !== undefined) await pause
  return {
    manifest: JSON.parse(packed.manifest) as SyncManifest, objects: packed.objects,
    groups, staged, remaining, applies, revisions: JSON.parse(packed.revisions) as SyncOwnerRevision[],
    counter: packed.counter, initialCounter: packed.initialCounter,
    publish: packed.publish, writtenDatasets: packed.writtenDatasets,
  }
}

export interface SyncPlanTransport {
  writer?: boolean
  shared?: boolean
  ownWritable?: boolean
  own?: SyncManifest
  hotReadingBucket?: string
}

export function writeDatasetId(group: SyncGroup): string {
  if (group === 'reading') return SYNC_READING_DATASET
  if (group === 'shelf') return SYNC_SHELF_CATALOG_DATASET
  if (group === 'reader-settings') return SYNC_READER_SETTINGS_DATASET
  if (group === 'footprints') return SYNC_FOOTPRINT_DATASET
  return group === 'source-subscriptions' ? SYNC_SUBSCRIPTIONS_DATASET : SYNC_SEARCH_DATASET
}

export function coverDatasetId(group: SyncGroup): string {
  // Older readers validate keys strictly in the existing datasets.
  return group === 'shelf' || group === 'reading' ? group + '-cover-records' : ''
}

export function writeDatasetIds(group: SyncGroup): string[] {
  const cover = coverDatasetId(group)
  const ids = cover === '' ? [writeDatasetId(group)] : [writeDatasetId(group), cover]
  // Older writers still read and update the normal shelf datasets.
  if (group === 'shelf') ids.push(SYNC_SMART_CATEGORIES_DATASET)
  return ids
}

export function writeDatasetForKey(group: SyncGroup, key: string): string {
  if (group === 'shelf' && key.startsWith('["smart-category",')) return SYNC_SMART_CATEGORIES_DATASET
  return isCoverKey(key) ? coverDatasetId(group) : writeDatasetId(group)
}

export function isCoverKey(key: string): boolean {
  return key.startsWith('["cover",')
}

export function byLocalValue(values: SyncLocalValue[]): Map<string, string> {
  const map = new Map<string, string>()
  values.forEach((row: SyncLocalValue): void => { map.set(row.key, row.value) })
  return map
}

export function localValueRows(values: Map<string, string>): SyncLocalValue[] {
  const rows: SyncLocalValue[] = []
  values.forEach((value: string, key: string): void => { rows.push({ key, value }) })
  return rows
}

export function bySyncFact(facts: SyncFact[]): Map<string, SyncFact> {
  const map = new Map<string, SyncFact>()
  facts.forEach((fact: SyncFact): void => { map.set(fact.key, fact) })
  return map
}

function groupChoices(choices: SyncMergeChoice[], group: SyncGroup): Map<string, SyncMergeChoice> {
  const selected = new Map<string, SyncMergeChoice>()
  for (const choice of choices) {
    if (choice.group === group && !selected.has(choice.key)) selected.set(choice.key, choice)
  }
  return selected
}

interface NumberedSyncCategory {
  name: string
  index: string
  replica: string
}

function restoredCategoryNameRepairs(records: SyncFact[], held: (key: string) => boolean): SyncLocalValue[] {
  const definitions = new Map<string, SyncEdit>()
  const numbered = new Map<string, NumberedSyncCategory>()
  const replicas = new Set<string>()
  for (const record of records) {
    if (!record.key.startsWith('["category",') || held(record.key)) continue
    const heads = syncVisibleHeads(record)
    if (heads.length !== 1) continue
    const definition = heads[0]
    definitions.set(syncKeyParts(record.key)[1], definition)
    const name = JSON.parse(definition.value) as string
    const suffix = / \(([2-9]|[1-9][0-9]+)\)$/.exec(name)
    // A subsequent rename is a real edit. Old backup copies published their
    // numbered names on the first set of a newly derived wire identity.
    if (suffix === null || definition.observed.length > 0) continue
    numbered.set(record.key, { name, index: suffix[1], replica: definition.version.replica })
    replicas.add(definition.version.replica)
  }
  const repairs: SyncLocalValue[] = []
  for (const replica of replicas) {
    definitions.forEach((definition: SyncEdit, id: string): void => {
      const key = syncKey(['category', syncSharedCategoryId(replica, CATEGORY_SYNC_PREFIX + id)])
      const copy = numbered.get(key)
      if (copy?.replica !== replica) return
      // Recover only a copy whose old local ID embeds the original wire ID.
      // The number in a name alone cannot identify an automatic rename.
      const original = JSON.parse(definition.value) as string
      if (copy.name === syncNumberedCategoryName(original, copy.index)) {
        repairs.push({ key, value: definition.value })
      }
    })
  }
  return repairs
}

export function restorableEdits(local: SyncLocalSnapshot, protectedKeys: Set<string>): SyncRestoreEdit[] {
  const all = local.restoreEdits ?? []
  if (all.length === 0 || protectedKeys.size === 0) return all
  // A protected page protects the entire pre-restore action, including its recent record.
  const blocked = new Set<string>()
  for (const edit of all) {
    if (edit.bundle !== undefined && protectedKeys.has(edit.key)) blocked.add(edit.bundle)
  }
  return all.filter((edit: SyncRestoreEdit): boolean => !protectedKeys.has(edit.key) &&
    (edit.bundle === undefined || !blocked.has(edit.bundle)))
}

export function priorConflictRoots(group: PreparedGroup): string[] {
  const previous = group.previous
  if (previous === undefined) return []
  if (previous.deferredRoots !== undefined) return previous.deferredRoots
  const legacy = previous.deferred ?? []
  if (legacy.length < 2) return legacy
  const dependencies = new SyncConflictIndex(legacy)
  const baseline = byLocalValue(previous.baseline)
  const facts = bySyncFact(previous.facts)
  // Older profiles persisted both differences and their expanded dependencies.
  // A dependent key without a different value on both sides was never a choice.
  return legacy.filter((key: string): boolean => {
    if (!dependencies.related(key).some((root: string): boolean => root !== key)) return true
    const local = baseline.get(key)
    const fact = facts.get(key)
    const remote = fact === undefined ? undefined : syncGroupVisibleValue(group.id, fact)
    return local !== undefined && remote !== undefined && local !== remote
  })
}

// Use the reading timestamp for ordinary progress, including when enabling this
// scope. A deliberate backup restore still has its own review and recovery.
export function usesReadingTime(group: PreparedGroup, key: string): boolean {
  if (group.id !== 'reading' || group.resetBaseline) return false
  const kind = syncKeyParts(key)[0]
  return kind === 'position' || kind === 'recent'
}

function sameReadingLocation(kind: string, left: string, right: string): boolean {
  if (kind === 'position') return (JSON.parse(left) as SyncPositionValue).page === (JSON.parse(right) as SyncPositionValue).page
  const a = JSON.parse(left) as SyncRecentValue
  const b = JSON.parse(right) as SyncRecentValue
  return a.chapter === b.chapter && (a.savedPage === undefined || b.savedPage === undefined || a.savedPage === b.savedPage)
}

function addRecentPositionKeys(keys: Set<string>, recent?: SyncFact): void {
  if (recent === undefined) return
  const parts = syncKeyParts(recent.key)
  for (const head of syncVisibleHeads(recent)) {
    if (head.value === '') continue
    const value = JSON.parse(head.value) as SyncRecentValue
    keys.add(syncKey(['position', parts[1], parts[2], value.chapter]))
  }
}

function holdReadingConflict(held: Set<string>, key: string, local: Map<string, SyncFact>, remote: Map<string, SyncFact>): void {
  held.add(key)
  const parts = syncKeyParts(key)
  const recentKey = syncKey(['recent', parts[1], parts[2]])
  const linkedPositions = new Set<string>()
  addRecentPositionKeys(linkedPositions, local.get(recentKey))
  addRecentPositionKeys(linkedPositions, remote.get(recentKey))
  if (parts[0] === 'recent' || linkedPositions.has(key)) {
    held.add(recentKey)
    linkedPositions.forEach((position: string): void => { held.add(position) })
  }
}

// One review can contain thousands of independent recent/position pairs.
// Keep the original root order (and multiplicity) when several choices affect
// the same member. An order record depends on every unresolved category.
export class SyncConflictIndex {
  private readonly roots: string[]
  private readonly byKey: Map<string, number[]> = new Map<string, number[]>()
  private readonly categories: string[] = []

  constructor(roots: string[]) {
    this.roots = roots
    roots.forEach((root: string, index: number): void => {
      const parts = syncKeyParts(root)
      if (parts[0] !== 'book' && parts[0] !== 'category' && parts[0] !== 'recent') return
      if (parts[0] === 'category') this.categories.push(root)
      const key = parts[0] === 'category' ? syncKey(['category', parts[1]]) : syncKey([parts[0], parts[1], parts[2]])
      const indices = this.byKey.get(key)
      if (indices === undefined) this.byKey.set(key, [index])
      else indices.push(index)
    })
  }

  related(key: string): string[] {
    if (this.byKey.size === 0) return []
    const parts = syncKeyParts(key)
    if (parts[0] === 'order') return this.categories.slice()
    let indices: number[] = []
    if (parts[0] === 'member') {
      indices = (this.byKey.get(syncKey(['book', parts[1], parts[2]])) ?? [])
        .concat(this.byKey.get(syncKey(['category', parts[3]])) ?? [])
    } else if (parts[0] === 'category-privacy') {
      indices = this.byKey.get(syncKey(['category', parts[1]])) ?? []
    }
    if (parts.length === 4) indices = indices.concat(this.byKey.get(syncKey(['recent', parts[1], parts[2]])) ?? [])
    if (indices.length > 1) indices.sort((a: number, b: number): number => a - b)
    return indices.map((index: number): string => this.roots[index])
  }
}

export function isShelfBook(group: SyncGroup, key: string): boolean {
  return group === 'shelf' && syncKeyParts(key)[0] === 'book'
}

export function shelfMoveValue(group: SyncGroup, key: string, value: string | undefined): boolean {
  return isShelfBook(group, key) && syncShelfMove(value) !== undefined
}

export function sameShelfBook(group: SyncGroup, key: string, left: string | undefined, right: string | undefined): boolean {
  return isShelfBook(group, key) && left !== undefined && right !== undefined &&
    syncShelfMove(left) === undefined && syncShelfMove(right) === undefined
}

export function replaceGroup(groups: SyncGroupState[], next: SyncGroupState): SyncGroupState[] {
  return groups.filter((group: SyncGroupState): boolean => group.id !== next.id).concat(next)
}

export function hasLegacyRetainedDeletion(local: SyncLocalSnapshot, previous: SyncGroupState | undefined, key: string): boolean {
  if (previous === undefined || !local.retainedDeletionKeys?.includes(key) ||
    previous.baseline.some((item: SyncLocalValue): boolean => item.key === key)) return false
  const fact = previous.facts.find((item: SyncFact): boolean => item.key === key)
  return fact !== undefined && syncVisibleValue(fact) === undefined
}

export function planDeviceSync(prepared: PreparedGroup[], existing: SyncManifest | undefined, choices: SyncMergeChoice[],
  space: string, projectOnly: boolean, replica: string, initialCounter: number, transport?: SyncPlanTransport,
  reusablePreviewGroups?: SyncGroup[]): ProposedSync {
  const writer = transport?.writer === true
  const base = (writer ? transport?.own : existing) ?? newSyncManifest(space)
  let counter = initialCounter
  const groups: SyncGroupState[] = []
  const staged: SyncGroupState[] = []
  const remaining: SyncGroupState[] = []
  const objects: SyncObject[] = []
  const applies: SyncApplyGroup[] = []
  const revisions: SyncOwnerRevision[] = []
  let datasets = base.datasets.slice()
  let alternatives = base.alternatives?.slice() ?? []
  for (const row of prepared) {
    const groupCounter = counter
    const protectedKeys = new Set<string>(row.local.protectedKeys ?? [])
    if (row.degraded === true) {
      const changes: SyncLocalValue[] = []
      const facts = row.remote.filter((fact: SyncFact): boolean => {
        if (protectedKeys.has(fact.key)) return false
        const value = syncGroupVisibleValue(row.id, fact)
        if (value !== undefined && shelfMoveValue(row.id, fact.key, value)) return false
        if (value !== undefined) changes.push({ key: fact.key, value })
        // Keep observed deletion dots for a future complete round, without
        // applying deletions or writing any recovered data back to WebDAV.
        return true
      })
      const group: SyncGroupState = { id: row.id, facts, baseline: row.local.values.slice(), pending: [] }
      groups.push(group)
      remaining.push(group)
      applies.push({ group: row.id, changes })
      revisions.push({ group: row.id, revision: row.local.revision })
      continue
    }
    const remote = bySyncFact(row.remote)
    const local = byLocalValue(row.local.values)
    const prior = byLocalValue(row.previous?.baseline ?? [])
    const edits = bySyncFact(row.resetBaseline ? [] : row.previous?.facts ?? [])
    const pending = row.resetBaseline ? [] : row.previous?.pending.slice() ?? []
    const pendingBefore = pending.length
    // Keep every version in order for publication and receipts. Build the
    // membership index only if this group needs it, including edits staged
    // earlier in the same plan, then extend it on every append.
    let pendingKeys: Set<string> | undefined = undefined
    const touchedKeys = (): Set<string> => {
      if (pendingKeys === undefined) {
        pendingKeys = new Set<string>()
        for (const item of pending) pendingKeys.add(item.key)
      }
      return pendingKeys
    }
    const selected = groupChoices(choices, row.id)
    const previousRoots = priorConflictRoots(row)
    // Old review flags are not permission gates for already selected data.
    // The facts retain both candidates and owner protection still applies.
    const automaticMerge = !row.requiresPreview && choices.length === 0
    const reviewRoots = automaticMerge ? previousRoots.filter((key: string): boolean => protectedKeys.has(key)) : previousRoots
    const reviewKeys = new Set<string>(reviewRoots)
    const deferred = new Set<string>(reviewRoots.filter((key: string): boolean =>
      (protectedKeys.has(key) || !local.has(key)) && !selected.has(key)))
    const restoreEdits = restorableEdits(row.local, protectedKeys)
    const selectedBundles = new Set<string>()
    for (const edit of restoreEdits) {
      if (edit.bundle !== undefined && selected.get(edit.key)?.useBeforeRestore === true) {
        selectedBundles.add(edit.bundle)
      }
    }
    const restoring = restoreEdits.filter((edit: SyncRestoreEdit): boolean =>
      selected.get(edit.key)?.useBeforeRestore === true || (edit.bundle !== undefined && selectedBundles.has(edit.bundle)))
    const adopted = new Set<string>(restoring.map((edit: SyncRestoreEdit): string => edit.key))
    local.forEach((value: string, key: string): void => {
      if (isCoverKey(key) || key.startsWith('["category-privacy",') || protectedKeys.has(key) || adopted.has(key)) return
      const remoteFact = remote.get(key)
      const theirs = remoteFact === undefined ? undefined : syncGroupVisibleValue(row.id, remoteFact)
      if (!usesReadingTime(row, key) && !sameShelfBook(row.id, key, value, theirs) &&
        ((row.requiresPreview && remoteFact !== undefined) || reviewKeys.has(key)) &&
        theirs !== undefined && theirs !== value && !shelfMoveValue(row.id, key, theirs) &&
        !selected.has(key)) deferred.add(key)
    })
    const editFact = (key: string, kind: SyncEditKind, value: string, remoteFact?: SyncFact, observed?: SyncVersion[],
      sharedVersion?: SyncVersion): void => {
      let fact = edits.get(key) ?? emptySyncFact(key)
      if (remoteFact !== undefined) fact = mergeSyncFacts([fact], [remoteFact])[0]
      const version: SyncVersion = sharedVersion ?? { replica: replica, sequence: ++counter }
      const edit: SyncEdit = { version, observed: observed ?? fact.seen, kind, value }
      const updated = applySyncEdit(fact, edit)
      checkSyncGroupFact(row.id, updated)
      edits.set(key, updated)
      pending.push({ key, version })
      pendingKeys?.add(key)
      if (value === '') prior.delete(key)
      else prior.set(key, value)
    }
    const bundleVersions = new Map<string, SyncVersion>()
    if (automaticMerge) {
      previousRoots.forEach((key: string): void => {
        const value = local.get(key)
        const fact = edits.get(key)
        // V2 review could hold an owner's value before giving it a dot.
        // Preserve that value as a concurrent candidate before releasing
        // the old review. Do not claim it saw a remote deletion or edit.
        if (value !== undefined && !protectedKeys.has(key) && value !== syncVisibleValue(fact ?? emptySyncFact(key)) &&
          !fact?.values.some((candidate: SyncEdit): boolean => candidate.value === value)) {
          editFact(key, 'set', value, undefined, [])
        }
      })
    }
    restoring.forEach((edit: SyncRestoreEdit): void => {
      deferred.delete(edit.key)
      let version = edit.bundle === undefined ? undefined : bundleVersions.get(edit.bundle)
      if (edit.bundle !== undefined && version === undefined) {
        version = { replica: replica, sequence: ++counter }
        bundleVersions.set(edit.bundle, version)
      }
      editFact(edit.key, edit.kind, edit.value, remote.get(edit.key),
        edit.kind === 'clear-observed' ? edit.observed : undefined, version)
      if (edit.followUp !== undefined) editFact(edit.key, 'set', edit.followUp)
    })
    // A bundle can resolve a previously held root. Only index the remaining
    // roots after applying all restore choices. Live reading holds stay separate.
    const heldReadingKeys = new Set<string>()
    const dependencies = !automaticMerge && deferred.size > 0 ? new SyncConflictIndex(Array.from(deferred)) : undefined
    const related = new Map<string, boolean>()
    const isDeferred = (key: string): boolean => {
      if (deferred.has(key) || heldReadingKeys.has(key)) return true
      if (dependencies === undefined) return false
      const cached = related.get(key)
      if (cached !== undefined) return cached
      const match = dependencies.related(key).length > 0
      related.set(key, match)
      return match
    }
    local.forEach((value: string, key: string): void => {
      if (isDeferred(key) || protectedKeys.has(key) || adopted.has(key)) return
      const remoteFact = remote.get(key)
      const theirs = remoteFact === undefined ? undefined : syncGroupVisibleValue(row.id, remoteFact)
      const recorded = edits.get(key)
      if (isCoverKey(key)) {
        if (row.coverUnavailable !== true && remoteFact === undefined && recorded === undefined) editFact(key, 'set', value)
        return
      }
      // A first connection offers no unprotect action. Keep the protected
      // value on either device until an explicit, observed edit removes it.
      if (row.requiresPreview && key.startsWith('["category-privacy",') && theirs !== undefined) {
        if (value === 'true' && theirs !== value) editFact(key, 'set', value, remoteFact)
        return
      }
      // A fresh device's built-in defaults are not new edits. Once it has
      // a baseline, returning to the default is a normal, shareable change.
      if (automaticMerge && theirs !== undefined && recorded === undefined && !prior.has(key) &&
        row.local.defaultKeys?.includes(key) === true) return
      const automaticReading = theirs !== undefined && usesReadingTime(row, key)
      const needsDecision = !automaticReading && (row.requiresPreview || reviewKeys.has(key)) &&
        remoteFact !== undefined && theirs !== value && !sameShelfBook(row.id, key, value, theirs)
      const choice = selected.get(key)
      // A completed older receipt could omit a fixed setting's baseline.
      // Its already-observed tombstone is not evidence of a new local edit.
      if (!row.resetBaseline && theirs === undefined && hasLegacyRetainedDeletion(row.local, row.previous, key) &&
        choice?.useLocal !== true) return
      if (needsDecision && theirs === undefined && row.local.retainedDeletionKeys?.includes(key) && choice?.useLocal !== true) return
      // The review shows the same default as an ordinary removal, but a
      // received move must keep its dependency and its original version.
      if (needsDecision && choice?.useLocal !== true && shelfMoveValue(row.id, key, theirs)) return
      if (needsDecision && (choice?.useLocal === false || (theirs === undefined && choice === undefined))) {
        if (theirs !== undefined || remoteFact !== undefined) {
          editFact(key, theirs === undefined ? 'delete' : 'set', theirs ?? '', remoteFact)
        }
        return
      }
      if ((needsDecision && choice?.useLocal !== true) || (row.requiresPreview && theirs === value) ||
        (choice?.useLocal !== true && sameShelfBook(row.id, key, value,
          theirs ?? (recorded === undefined ? undefined : syncGroupVisibleValue(row.id, recorded))))) return
      if ((!row.requiresPreview || automaticReading) && choice?.useLocal !== true) {
        if (row.id === 'reading') {
          const existing = recorded === undefined ? remoteFact : remoteFact === undefined ? recorded :
            mergeSyncFacts([recorded], [remoteFact])[0]
          if (existing !== undefined) {
            const currentValue = syncVisibleValue(existing)
            // Older clients could save a newer position without staging it
            // for sync. Keep a distinct local save even if device clocks
            // disagree. An unchanged receive projection is not a local save.
            const kind = syncKeyParts(key)[0]
            if ((kind !== 'position' && kind !== 'recent') || currentValue === undefined || prior.get(key) === value ||
              touchedKeys().has(key) ||
              existing.barriers.length > 0 || existing.cleared.length > 0 ||
              existing.values.some((candidate: SyncEdit): boolean => candidate.value === value)) return
            // Opening the same page can update local history without producing
            // a reader capture. That timestamp alone cannot create a branch.
            const baseline = prior.get(key)
            if (transport?.shared === true && baseline !== undefined && sameReadingLocation(kind, baseline, value)) return
            const localDate = (JSON.parse(value) as SyncRecentValue).date
            if (localDate === undefined || localDate <= 0) return
            // The local save could only have observed the previous local
            // baseline, not records first seen in this round.
            editFact(key, 'set', value, remoteFact, recorded?.seen ?? [])
            return
          }
        } else if (prior.get(key) === value ||
          (!shelfMoveValue(row.id, key, value) && shelfMoveValue(row.id, key,
            recorded === undefined ? theirs : syncGroupVisibleValue(row.id, recorded)))) return
      }
      const kind: SyncEditKind = shelfMoveValue(row.id, key, value) ? 'reset' : 'set'
      editFact(key, kind, value, row.requiresPreview || choice?.useLocal === true ? remoteFact : undefined)
    })
    // A catalog block key includes the catalog digest. Without this pass every
    // catalog refresh leaves the previous block set in the writer's facts,
    // so a daily-updated shelf keeps re-uploading and re-reading old catalogs.
    if (row.id === 'shelf') {
      const currentCatalogDigests = new Map<string, string>()
      row.local.values.forEach((item: SyncLocalValue): void => {
        const parts = syncKeyParts(item.key)
        if (parts[0] !== 'chapter-catalog') return
        const header = JSON.parse(item.value) as SyncChapterCatalog
        currentCatalogDigests.set(syncKey([parts[1], parts[2]]), header.digest)
      })
      Array.from(edits.keys()).forEach((key: string): void => {
        const parts = syncKeyParts(key)
        if (parts[0] !== 'chapter-catalog-block') return
        const current = currentCatalogDigests.get(syncKey([parts[1], parts[2]]))
        if (current === undefined || parts[3] === current || isDeferred(key) || protectedKeys.has(key)) return
        const fact = edits.get(key)
        if (fact === undefined || syncVisibleValue(fact) === undefined) return
        editFact(key, 'delete', '')
      })
    }
    row.removed.forEach((key: string): void => {
      if (row.id === 'shelf') {
        const parts = syncKeyParts(key)
        if (parts[0] === 'book' || parts[0] === 'member') {
          const book = syncKey(['book', parts[1], parts[2]])
          const oldBook = edits.get(book)
          const newBook = remote.get(book)
          const candidates = mergeSyncFacts(oldBook === undefined ? [] : [oldBook], newBook === undefined ? [] : [newBook])
          if (candidates.length > 0 && shelfMoveValue(row.id, book, syncGroupVisibleValue(row.id, candidates[0]))) return
        }
      }
      if (!isDeferred(key) && !protectedKeys.has(key) && !local.has(key) && syncVisibleValue(edits.get(key) ?? emptySyncFact(key)) !== undefined) {
        editFact(key, 'delete', '')
      }
    })
    if (transport?.shared === true && automaticMerge && row.id === 'reading') {
      // Keep the independent positions until resolved. A conflict in an old
      // chapter must not stop sending progress for another chapter.
      for (const item of pending) {
        if (!usesReadingTime(row, item.key)) continue
        const localFact = edits.get(item.key)
        const remoteFact = remote.get(item.key)
        if (localFact === undefined || remoteFact === undefined) continue
        const localEdit = syncVisibleHeads(localFact).find((head: SyncEdit): boolean =>
          head.version.replica === item.version.replica && head.version.sequence === item.version.sequence)
        if (localEdit === undefined) continue
        const parts = syncKeyParts(item.key)
        const kind = parts[0]
        const concurrent = syncVisibleHeads(remoteFact).some((head: SyncEdit): boolean =>
          !syncObserves(localEdit.observed, head.version) && !syncObserves(head.observed, localEdit.version) &&
          (head.version.replica !== localEdit.version.replica || head.version.sequence !== localEdit.version.sequence) &&
          !sameReadingLocation(kind, localEdit.value, head.value))
        if (concurrent) holdReadingConflict(heldReadingKeys, item.key, edits, remote)
      }
    }
    if (pending.length !== pendingBefore) {
      staged.push({ id: row.id, facts: Array.from(edits.values()), baseline: localValueRows(prior),
        pending: pending.slice(), deferred: row.previous?.deferred, deferredRoots: row.previous?.deferredRoots })
    }
    let facts = mergeSyncFacts(Array.from(edits.values()), row.remote)
    if (row.id === 'shelf') {
      const repairs = restoredCategoryNameRepairs(facts, (key: string): boolean =>
        isDeferred(key) || protectedKeys.has(key) || selected.get(key)?.useLocal === true)
      if (repairs.length > 0) {
        const merged = bySyncFact(facts)
        for (const repair of repairs) editFact(repair.key, 'set', repair.value, merged.get(repair.key))
        facts = mergeSyncFacts(Array.from(edits.values()), row.remote)
      }
    }
    const divergentReadingKeys = new Set<string>()
    if (transport?.shared === true && automaticMerge && row.id === 'reading') {
      for (const fact of facts) {
        if (!usesReadingTime(row, fact.key)) continue
        const saved = local.get(fact.key)
        if (saved === undefined) continue
        const heads = syncVisibleHeads(fact)
        if (heads.length < 2) continue
        const kind = syncKeyParts(fact.key)[0]
        if (heads.some((head: SyncEdit): boolean => sameReadingLocation(kind, head.value, saved)) &&
          heads.some((head: SyncEdit): boolean => !sameReadingLocation(kind, head.value, saved))) {
          holdReadingConflict(divergentReadingKeys, fact.key, edits, remote)
        }
      }
      const conflicted = new Set<string>(Array.from(heldReadingKeys).concat(Array.from(divergentReadingKeys)).map(syncBucketKey))
      if (conflicted.size > 0) {
        const merged = bySyncFact(facts)
        let resolved = false
        for (const bucket of conflicted) {
          const id = syncKeyParts(bucket)
          const saved = syncReadingProgressFromValues(id[0], id[1], (key: string): string | undefined => local.get(key))
          const published = syncReadingProgressFromValues(id[0], id[1], (key: string): string | undefined => {
            const fact = remote.get(key)
            return fact === undefined ? undefined : syncGroupVisibleValue('reading', fact)
          })
          if (saved === undefined || published?.position === undefined) continue
          const recentKey = syncKey(['recent', id[0], id[1]])
          const positionKey = syncKey(['position', id[0], id[1], published.chapter])
          if (!heldReadingKeys.has(recentKey) && !heldReadingKeys.has(positionKey) &&
            !divergentReadingKeys.has(recentKey) && !divergentReadingKeys.has(positionKey)) continue
          const oldPosition = local.get(positionKey)
          const savedTarget = oldPosition === undefined ? undefined : JSON.parse(oldPosition) as SyncPositionValue
          if (protectedKeys.has(recentKey) || protectedKeys.has(positionKey) || deferred.has(recentKey) || deferred.has(positionKey) ||
            !hasNewerCompleteRemoteReading(saved, published, savedTarget)) continue
          // Resolve the same two records as an explicit resume choice. The
          // new version observes both sides and releases their original outbox dots.
          const version: SyncVersion = { replica, sequence: ++counter }
          editFact(recentKey, 'set', JSON.stringify(published.recent), merged.get(recentKey), undefined, version)
          editFact(positionKey, 'set', JSON.stringify(published.position), merged.get(positionKey), undefined, version)
          heldReadingKeys.delete(recentKey)
          heldReadingKeys.delete(positionKey)
          divergentReadingKeys.delete(recentKey)
          divergentReadingKeys.delete(positionKey)
          resolved = true
        }
        if (resolved) facts = mergeSyncFacts(Array.from(edits.values()), row.remote)
      }
    }
    const accepted = bySyncFact(facts)
    const visible = (key: string): string | undefined => {
      const fact = accepted.get(key)
      return fact === undefined || isDeferred(key) || protectedKeys.has(key) ? undefined : syncGroupVisibleValue(row.id, fact)
    }
    const changes: SyncLocalValue[] = []
    const baseline = row.local.values.slice()
    if (row.id === 'shelf') {
      // Keep the last complete definition while waiting for its cloud rules.
      // Once the definition itself is deleted, the next round can send that deletion.
      for (const item of row.previous?.baseline ?? []) {
        if (protectedKeys.has(item.key) && !local.has(item.key) && syncKeyParts(item.key)[0] === 'smart-category') {
          baseline.push(item)
        }
      }
    }
    facts.forEach((fact: SyncFact): void => {
      const value = syncGroupVisibleValue(row.id, fact)
      if (isCoverKey(fact.key) && (value === undefined || local.has(fact.key))) return
      if (value !== undefined && divergentReadingKeys.has(fact.key)) return
      if (!isDeferred(fact.key) && !protectedKeys.has(fact.key) && value !== local.get(fact.key)) {
        if (row.id === 'shelf') {
          const parts = syncKeyParts(fact.key)
          if (parts[0] === 'member' && syncShelfMove(visible(syncKey(['book', parts[1], parts[2]]))) !== undefined) return
          if (shelfMoveValue(row.id, fact.key, value)) {
            if (!local.has(fact.key)) return
            const target = syncShelfMoveDestination(fact.key, visible, (key: string): boolean =>
              accepted.has(key) && !isDeferred(key) && !protectedKeys.has(key))
            if (target === undefined) return
            changes.push({ key: fact.key, value: JSON.stringify(target) })
            return
          }
        }
        // Keep the real owner value and its baseline. Dropping only the UI
        // count would still delete the receipt baseline and resurrect this
        // old setting on the next ordinary sync.
        if (value === undefined && row.local.retainedDeletionKeys?.includes(fact.key)) return
        changes.push({ key: fact.key, value: value ?? '' })
      }
    })
    let outgoing = facts.filter((fact: SyncFact): boolean => !isDeferred(fact.key) && !protectedKeys.has(fact.key))
      .concat(row.remote.filter((fact: SyncFact): boolean => isDeferred(fact.key) || protectedKeys.has(fact.key)))
    if (writer) {
      const touched = touchedKeys()
      const owned = bySyncFact(mergeSyncFacts(row.published ?? [], row.migrating ?? []))
      outgoing.forEach((fact: SyncFact): void => {
        // The causal vector and heads must travel together for a touched key.
        // Receiving another writer's data alone never republishes its facts.
        if (touched.has(fact.key) && !isDeferred(fact.key) && !protectedKeys.has(fact.key)) owned.set(fact.key, fact)
      })
      outgoing = Array.from(owned.values())
    }
    const published = bySyncFact(outgoing)
    const unpublished = pending.filter((item: SyncPendingEdit): boolean => {
      if (row.coverUnavailable === true && isCoverKey(item.key)) return true
      const fact = published.get(item.key)
      return fact === undefined || !syncObserves(fact.seen, item.version)
    })
    if (!projectOnly) {
      const recordsByDataset = new Map<string, SyncFact[]>()
      for (const fact of outgoing) {
        const datasetId = writeDatasetForKey(row.id, fact.key)
        const records = recordsByDataset.get(datasetId)
        if (records === undefined) recordsByDataset.set(datasetId, [fact])
        else records.push(fact)
      }
      for (const datasetId of writeDatasetIds(row.id)) {
        const ref = datasets.find((dataset: SyncDatasetRef): boolean => dataset.id === datasetId)
        const covers = datasetId === coverDatasetId(row.id)
        if (covers && row.coverUnavailable === true) continue
        const records = recordsByDataset.get(datasetId) ?? []
        const hotBucket = datasetId === SYNC_READING_DATASET ? transport?.hotReadingBucket : undefined
        const built = buildSyncDataset(datasetId, records, base.epoch, ref, syncBucketKey, transport?.shared === true, hotBucket)
        alternatives = alternatives.filter((entry: SyncDatasetRef): boolean => entry.id !== datasetId)
        if (built.ref.shards.length > 0 || ref !== undefined) {
          datasets = datasets.filter((dataset: SyncDatasetRef): boolean => dataset.id !== datasetId).concat(built.ref)
        }
        objects.push(...built.objects)
      }
    }
    const allDeferred = Array.from(new Set<string>(Array.from(deferred)
      .concat(facts.filter((fact: SyncFact): boolean => isDeferred(fact.key)).map((fact: SyncFact): string => fact.key))))
    const deferredRoots = Array.from(deferred)
    groups.push({ id: row.id, facts, baseline, pending, deferred: allDeferred, deferredRoots })
    remaining.push({ id: row.id, facts, baseline, pending: unpublished, deferred: allDeferred, deferredRoots })
    let applicable = changes
    if (row.local.readingHistoryKeys !== undefined && changes.some((change: SyncLocalValue): boolean => isCoverKey(change.key))) {
      const applied = byLocalValue(changes)
      const histories = new Set<string>(row.local.readingHistoryKeys)
      applicable = changes.filter((change: SyncLocalValue): boolean => {
        if (!isCoverKey(change.key)) return true
        // A cover is applied to a history entry. Keep the shared cover available
        // for a future entry without counting or writing it on every round.
        const parts = syncKeyParts(change.key)
        const recent = syncKey(['recent', parts[1], parts[2]])
        const next = applied.get(recent)
        return next === undefined ? histories.has(recent) : next !== ''
      })
    }
    applies.push({ group: row.id, changes: applicable })
    revisions.push({ group: row.id, revision: row.local.revision })
    // Only a preview without choices can seed reuse. An untouched group
    // must neither consume a version (including late category repairs) nor
    // depend on automatic handling of previous roots or built-in defaults.
    if (reusablePreviewGroups !== undefined && projectOnly && transport === undefined && choices.length === 0 &&
      groupCounter === counter && (row.requiresPreview ||
      (previousRoots.length === 0 && (row.local.defaultKeys?.length ?? 0) === 0))) {
      reusablePreviewGroups.push(row.id)
    }
  }
  const outputBytes = datasets.filter((dataset: SyncDatasetRef): boolean =>
    prepared.some((group: PreparedGroup): boolean => writeDatasetIds(group.id).includes(dataset.id) &&
      (group.coverUnavailable !== true || coverDatasetId(group.id) !== dataset.id)))
    .reduce((total: number, dataset: SyncDatasetRef): number => total + syncDatasetBytes(dataset), 0)
  if (outputBytes > SYNC_MAX_ROUND_BYTES) throw new Error('sync_round_too_large')
  datasets.sort((a: SyncDatasetRef, b: SyncDatasetRef): number => a.id < b.id ? -1 : a.id === b.id ? 0 : 1)
  const publish = transport?.ownWritable !== false && (existing === undefined || JSON.stringify(datasets) !== JSON.stringify(base.datasets) ||
    JSON.stringify(alternatives) !== JSON.stringify(base.alternatives ?? []))
  if (transport?.ownWritable === false) {
    objects.splice(0)
    remaining.splice(0, remaining.length, ...groups)
  }
  const manifest: SyncManifest = publish ? { format: base.format, schema: base.schema, minWriter: base.minWriter,
    space: base.space, revision: base.revision + 1, epoch: base.epoch, maintenance: base.maintenance,
    datasets, previous: writer || transport?.shared === true ? [] : base.datasets, alternatives,
    legacyMigration: base.legacyMigration } : writer ? existing ?? base : base
  // V3 republishes the writer's unchanged refs verbatim. Verify new refs
  // here, so known damage in an unrelated old group cannot block a repair.
  const writtenDatasets = writer ? datasets.filter((ref: SyncDatasetRef): boolean =>
    !base.datasets.some((old: SyncDatasetRef): boolean => JSON.stringify(old) === JSON.stringify(ref)))
    .map((ref: SyncDatasetRef): string => ref.id) : undefined
  return { manifest, objects, groups, staged, remaining, applies, revisions, counter, initialCounter,
    publish, writtenDatasets }
}
