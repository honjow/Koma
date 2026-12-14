import { syncVisibleValue, SyncFact, SyncGroup } from './DeviceSyncFacts'
import { SyncRecentValue, SyncWorkLabel, syncGroupVisibleValue, syncKey, syncKeyParts } from './DeviceSyncData'
import { SyncManifest } from './DeviceSyncWire'
import { SyncGroupState, SyncLocalValue, SyncRestoreEdit } from './DeviceSyncStorage'
import { SyncApplyGroup } from './DeviceSyncOwner'
import {
  byLocalValue, bySyncFact, hasLegacyRetainedDeletion, isCoverKey, isShelfBook, packInputRows,
  planDeviceSync, PreparedGroup, priorConflictRoots, restorableEdits, sameShelfBook, shelfMoveValue,
  SyncConflictIndex, SyncMergeChoice, unpackPlanRows, usesReadingTime,
} from './DeviceSyncPlanner'

export interface SyncMergeConflict {
  group: SyncGroup
  key: string
  local: string
  remote: string
  deleted: boolean
  label?: string
  retainLocalOnDelete?: boolean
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

export interface SyncPreviewOptions {
  token: string
  fresh: boolean
  manifest?: SyncManifest
  space: string
  replica: string
  counter: number
}

// Keep tiny reviews on the direct path. Include both sides of a previous
// connection, even when this round has no new local rows or remote edits.
export function largeSyncPreview(groups: PreparedGroup[]): boolean {
  let size = 0
  for (const row of groups) {
    size += row.local.values.length + row.remote.length + row.removed.length +
      (row.previous?.facts.length ?? 0) + (row.previous?.baseline.length ?? 0) +
      (row.previous?.pending.length ?? 0) + (row.local.restoreEdits?.length ?? 0)
  }
  return size > 128
}

function summarize(groups: PreparedGroup[], fresh: boolean, token: string): SyncPreview {
  const conflicts: SyncMergeConflict[] = []
  const beforeRestore: SyncMergeConflict[] = []
  const categories: string[] = []
  const summaries = groups.map((entry: PreparedGroup): SyncPreviewGroup => {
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
    // The actual plan below owns every count and removal. Only unresolved
    // choices need the additional dependency links shown by the review.
    if (unresolved.length > 0) {
      remote.forEach((fact: SyncFact, key: string): void => {
        if (isCoverKey(key) || protectedKeys.has(key) || local.has(key)) return
        const value = syncGroupVisibleValue(entry.id, fact)
        if (value !== undefined && !shelfMoveValue(entry.id, key, value)) effects.push({ key, value: 'download' })
      })
      const roots = new Set<string>(unresolved)
      const dependencies = new SyncConflictIndex(unresolved)
      effects.forEach((effect: SyncLocalValue): void => {
        if (roots.has(effect.key)) return
        const choices = dependencies.related(effect.key)
        if (choices.length > 0) dependent.push({ action: effect.value as 'upload' | 'download' | 'remove', choices })
      })
    }
    return { group: entry.id, upload: 0, download: 0, remove: 0, skipped: entry.local.skipped,
      readingOutsideScope: entry.local.readingOutsideScope, dependent }
  })
  return { token, groups: summaries, conflicts, removals: [], freshConnection: fresh, categories, beforeRestore,
    earlierUnconfirmed: 0 }
}

/** Preview and confirmation share the same planner. This projection does
 * not encode shards, reserve versions, stage writes or require credentials. */
export function buildSyncPreview(prepared: PreparedGroup[], options: SyncPreviewOptions,
  choices: SyncMergeChoice[], existing?: SyncPreview, reusable?: SyncGroup[]): SyncPreview {
  const preview = existing ?? summarize(prepared, options.fresh, options.token)
  const plan = planDeviceSync(prepared, options.manifest, choices, options.space, true, options.replica, options.counter,
    undefined, reusable)
  const removals: SyncPreviewRemoval[] = []
  const groups = preview.groups.map((summary: SyncPreviewGroup): SyncPreviewGroup => {
    const input = prepared.find((item: PreparedGroup): boolean => item.id === summary.group)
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
      if (fact === prior || (prior !== undefined && JSON.stringify(fact) === JSON.stringify(prior))) return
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
  return applyPreviewCounts(preview, groups, removals)
}

// The choices can change every group's counts and removals. Conflicts,
// dependencies, restore candidates and destination belong to the same
// immutable review. None of those lists needs another round trip.
export function previewCountsHeader(preview: SyncPreview): SyncPreview {
  const groups = preview.groups.map((group: SyncPreviewGroup): SyncPreviewGroup => {
    return { group: group.group, upload: group.upload, download: group.download, remove: group.remove,
      skipped: group.skipped, readingOutsideScope: group.readingOutsideScope, deferred: group.deferred,
      retained: group.retained, dependent: [] }
  })
  return { token: preview.token, freshConnection: preview.freshConnection, groups,
    conflicts: [], removals: [], categories: [], beforeRestore: [], earlierUnconfirmed: 0 }
}

export function applyPreviewCounts(preview: SyncPreview, groups: SyncPreviewGroup[],
  removals: SyncPreviewRemoval[]): SyncPreview {
  if (preview.groups.length !== groups.length) throw new Error('sync_invalid_plan')
  for (let index = 0; index < groups.length; index++) {
    const original = preview.groups[index]
    if (groups[index].group !== original.group) throw new Error('sync_invalid_plan')
    if (groups[index] !== original) groups[index].dependent = original.dependent
  }
  return { token: preview.token, destination: preview.destination, groups, removals, conflicts: preview.conflicts,
    freshConnection: preview.freshConnection, categories: preview.categories,
    beforeRestore: preview.beforeRestore, earlierUnconfirmed: preview.earlierUnconfirmed,
    migration: preview.migration }
}

// The worker owns the newly computed preview. Keep the header small even
// if every record is a conflict or depends on a deferred category decision.
export interface PackedSyncPreview {
  header: SyncPreview
  conflicts: string[]
  beforeRestore: string[]
  categories: string[]
  removals: string[]
  dependent: string[][]
}

export async function packSyncPreview(preview: SyncPreview): Promise<PackedSyncPreview> {
  const background = (): Promise<void> | undefined => undefined
  const dependent: string[][] = []
  for (const group of preview.groups) {
    dependent.push(await packInputRows(group.dependent, background))
    group.dependent = []
  }
  const packed: PackedSyncPreview = {
    header: preview, dependent,
    conflicts: await packInputRows(preview.conflicts, background),
    beforeRestore: await packInputRows(preview.beforeRestore, background),
    categories: await packInputRows(preview.categories, background),
    removals: await packInputRows(preview.removals, background),
  }
  preview.conflicts = []
  preview.beforeRestore = []
  preview.categories = []
  preview.removals = []
  return packed
}

export async function unpackSyncPreview(packed: PackedSyncPreview,
  pause: () => Promise<void> | undefined): Promise<SyncPreview> {
  const preview = packed.header
  for (let index = 0; index < preview.groups.length; index++) {
    preview.groups[index].dependent = await unpackPlanRows<SyncPreviewEffect>(packed.dependent[index], pause)
  }
  preview.conflicts = await unpackPlanRows<SyncMergeConflict>(packed.conflicts, pause)
  preview.beforeRestore = await unpackPlanRows<SyncMergeConflict>(packed.beforeRestore, pause)
  preview.categories = await unpackPlanRows<string>(packed.categories, pause)
  preview.removals = await unpackPlanRows<SyncPreviewRemoval>(packed.removals, pause)
  return preview
}
