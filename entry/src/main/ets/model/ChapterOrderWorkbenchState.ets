import { AppStrings } from '../i18n/AppStrings'
import type { ChapterOrganizationDraft } from './ChapterOrderLocalStore'
import { ChapterCategory, ChapterEdition, ChapterOrganizationOverride, canRestoreSourceChapterContinuation } from './ReaderChapterSequence'
import {
  ChapterOrderSnapshot, ChapterOrderSnapshotEntry, chapterOrganization, chapterOrganizationMap,
  chapterOrganizationRecord, classifyChapterTitle, defaultSkipAutoContinue,
  mergeChapterOrganizationOverride, normalizeChapterOrganizationOverrides,
} from './ChapterOrderTidy'

// A stable native drag key keeps the mounted row. Its displayed position
// belongs to observable row state because the builder's index is captured.
@ObservedV2
export class ChapterOrderRow {
  readonly entry: ChapterOrderSnapshotEntry
  @Trace position: number = 0
  @Trace edition: ChapterEdition = 'serial'
  @Trace category: ChapterCategory = 'main'
  @Trace skipAutoContinue: boolean = false
  @Trace sourceManualOnly: boolean = false

  constructor(entry: ChapterOrderSnapshotEntry) {
    this.entry = entry
    this.setOrganization()
  }

  setOrganization(override?: ChapterOrganizationOverride): void {
    const effective = chapterOrganization(this.entry, override)
    if (this.edition !== effective.edition) this.edition = effective.edition
    if (this.category !== effective.category) this.category = effective.category
    if (this.skipAutoContinue !== effective.skipAutoContinue) this.skipAutoContinue = effective.skipAutoContinue
    const sourceManualOnly = this.entry.continuationEligible === false &&
      !(override?.skipAutoContinue === false && effective.category === 'main' &&
        canRestoreSourceChapterContinuation(this.entry.readingGroup, this.entry.readingOrder))
    if (this.sourceManualOnly !== sourceManualOnly) this.sourceManualOnly = sourceManualOnly
  }
}

export type ChapterOrderFilter = 'all' | 'anomaly' | 'serial' | 'tankobon' | 'other_cat'

export function filterChapterOrderRows(rows: ChapterOrderRow[], filter: ChapterOrderFilter,
  anomalyIds: string[] = []): ChapterOrderRow[] {
  if (filter === 'all') return rows
  if (filter === 'anomaly') {
    const anomalies = new Set<string>(anomalyIds)
    return rows.filter((row: ChapterOrderRow): boolean => anomalies.has(row.entry.id))
  }
  if (filter === 'other_cat') return rows.filter((row: ChapterOrderRow): boolean => row.category !== 'main')
  return rows.filter((row: ChapterOrderRow): boolean => row.edition === filter)
}

export interface ChapterOrderMetricFindings {
  jump: string[]
  edition: string[]
  noise: string[]
  category: string[]
}

export function chapterEditionLabel(edition: ChapterEdition): string {
  return AppStrings.get('chapter_organize_edition_' + edition)
}

export function chapterCategoryLabel(category: ChapterCategory): string {
  return AppStrings.get('chapter_organize_category_' + category)
}

/** The workbench counts unresolved chapters. It compares consecutive numbered
 * serial main chapters within each source group, skipping intervening extras. */
export function chapterOrderMetricFindings(snapshot: ChapterOrderSnapshot,
  draft: ChapterOrganizationDraft): ChapterOrderMetricFindings {
  const result: ChapterOrderMetricFindings = { jump: [], edition: [], noise: [], category: [] }
  const entries = new Map<string, ChapterOrderSnapshotEntry>()
  snapshot.entries.forEach((entry: ChapterOrderSnapshotEntry): void => { entries.set(entry.id, entry) })
  const overrides = chapterOrganizationMap(draft.overrides)
  const previousByGroup = new Map<string, number>()
  for (const id of draft.orderedIds) {
    const entry = entries.get(id)
    if (entry === undefined) continue
    const override = overrides.get(id)
    const effective = chapterOrganization(entry, override)
    const signal = classifyChapterTitle(entry.title)
    if (effective.edition === 'serial' && signal.edition === 'tankobon') result.edition.push(id)
    if (effective.category === 'main' && defaultSkipAutoContinue(signal.category) && !effective.skipAutoContinue) {
      result.noise.push(id)
    }
    if (effective.category === 'main' && signal.category !== 'main' &&
      !defaultSkipAutoContinue(signal.category)) result.category.push(id)
    if (effective.edition !== 'serial' || effective.category !== 'main' || effective.skipAutoContinue ||
      signal.edition !== 'serial' || signal.category !== 'main') continue
    const number = signal.number ?? entry.chapterNumber
    if (number === undefined || !Number.isFinite(number) || !entry.readingGroup) continue
    const previous = previousByGroup.get(entry.readingGroup)
    if (previous !== undefined && number < previous) result.jump.push(id)
    previousByGroup.set(entry.readingGroup, number)
  }
  return result
}

/** Manual choices stay above suggestions when the user changes adoption.
 * Replays begin from the analysis snapshot, so unchecking restores that base. */
export function mergeChapterDraftOverrides(base: Record<string, ChapterOrganizationOverride>,
  suggestions: Record<string, ChapterOrganizationOverride>,
  manual: Map<string, ChapterOrganizationOverride>): Record<string, ChapterOrganizationOverride> {
  const result = chapterOrganizationMap(base)
  chapterOrganizationMap(suggestions).forEach((value: ChapterOrganizationOverride, id: string): void => {
    result.set(id, mergeChapterOrganizationOverride(result.get(id), value))
  })
  manual.forEach((value: ChapterOrganizationOverride, id: string): void => {
    result.set(id, mergeChapterOrganizationOverride(result.get(id), value))
  })
  return chapterOrganizationRecord(result)
}

/** Apply selected fields while retaining other decisions in the draft. An
 * omitted change clears the selection's overrides back to title defaults. */
export function applyChapterOrganizationOverrides(snapshot: ChapterOrderSnapshot,
  overrides: Record<string, ChapterOrganizationOverride>, ids: string[],
  changes?: ChapterOrganizationOverride): Record<string, ChapterOrganizationOverride> {
  const selected = new Set<string>(ids)
  const values = chapterOrganizationMap(overrides)
  const result = new Map<string, ChapterOrganizationOverride>()
  for (const id of snapshot.originalIds) {
    const previous = values.get(id)
    if (selected.has(id)) {
      if (changes !== undefined) result.set(id, mergeChapterOrganizationOverride(previous, changes))
    } else if (previous !== undefined) {
      result.set(id, mergeChapterOrganizationOverride(previous))
    }
  }
  return chapterOrganizationRecord(result)
}

export interface ChapterOrderDraftDiff {
  dirtyCount: number
  reorderedIds: string[]
  editionChangedIds: string[]
  categoryChangedIds: string[]
  skipChangedIds: string[]
}

export function summarizeChapterOrganizationDraft(snapshot: ChapterOrderSnapshot, baseline: ChapterOrganizationDraft,
  draft: ChapterOrganizationDraft): ChapterOrderDraftDiff {
  const before = chapterOrganizationMap(normalizeChapterOrganizationOverrides(snapshot, baseline.overrides))
  const after = chapterOrganizationMap(normalizeChapterOrganizationOverrides(snapshot, draft.overrides))
  const positions = new Map<string, number>()
  baseline.orderedIds.forEach((id: string, index: number): void => { positions.set(id, index) })
  const reorderedIds = draft.orderedIds.filter((id: string, index: number): boolean => positions.get(id) !== index)
  const editionChangedIds: string[] = []
  const categoryChangedIds: string[] = []
  const skipChangedIds: string[] = []
  for (const entry of snapshot.entries) {
    const previous = before.get(entry.id)
    const updated = after.get(entry.id)
    const previousEffective = chapterOrganization(entry, previous)
    const updatedEffective = chapterOrganization(entry, updated)
    if (previousEffective.edition !== updatedEffective.edition) editionChangedIds.push(entry.id)
    if (previousEffective.category !== updatedEffective.category) categoryChangedIds.push(entry.id)
    if (previousEffective.skipAutoContinue !== updatedEffective.skipAutoContinue ||
      (entry.continuationEligible === false && previous?.skipAutoContinue !== updated?.skipAutoContinue)) {
      skipChangedIds.push(entry.id)
    }
  }
  const dirtyCount = new Set<string>(reorderedIds.concat(editionChangedIds, categoryChangedIds, skipChangedIds)).size
  return { dirtyCount, reorderedIds, editionChangedIds, categoryChangedIds, skipChangedIds }
}

export interface ChapterOrderManualMove {
  id: string
  anchor: string
  after: boolean
}

export function canDragChapterOrder(canEdit: boolean, query: string): boolean {
  return canEdit && query.trim().length === 0
}

// Native onMove uses indices relative to the rendering block. The scaffold
// spacers and guidance rows are siblings outside that block.
export function chapterOrderDragRow(rows: ChapterOrderRow[], from: number, to: number): ChapterOrderRow | undefined {
  if (!Number.isInteger(from) || !Number.isInteger(to) || from < 0 || to < 0 ||
    from >= rows.length || to >= rows.length || from === to) return undefined
  return rows[from]
}

export function canMoveChapterOrder(rows: ChapterOrderRow[], from: number, to: number): boolean {
  if (from < 0 || to < 0 || from >= rows.length || to >= rows.length) return false
  const entry = rows[from].entry
  // Permit display-only sorting within a run, including manual-only chapters.
  // Crossing any group or continuation boundary would shift that run's slots.
  for (let index = Math.min(from, to); index <= Math.max(from, to); index++) {
    const neighbor = rows[index].entry
    if (neighbor.readingGroup !== entry.readingGroup ||
      neighbor.continuationEligible !== entry.continuationEligible) return false
  }
  return true
}

export function replayChapterOrderMoves(ids: string[], moves: ChapterOrderManualMove[]): string[] {
  const draft = ids.slice()
  for (const move of moves) {
    const from = draft.indexOf(move.id)
    if (from < 0) continue
    const id = draft.splice(from, 1)[0]
    const anchor = draft.indexOf(move.anchor)
    draft.splice(anchor < 0 ? from : anchor + (move.after ? 1 : 0), 0, id)
  }
  return draft
}

export function positionChapterOrderRows(ids: string[], slots: Map<string, ChapterOrderRow>): ChapterOrderRow[] {
  return ids.map((id: string, index: number): ChapterOrderRow => {
    const row = slots.get(id)!
    if (row.position !== index) row.position = index
    return row
  })
}

/** Only chapter rows participate in the native drag block, even when filtered. */
export class ChapterOrderRowSource implements IDataSource {
  private rows: ChapterOrderRow[] = []
  private listeners: Set<DataChangeListener> = new Set()

  totalCount(): number { return this.rows.length }
  getData(index: number): ChapterOrderRow { return this.rows[index] }

  registerDataChangeListener(listener: DataChangeListener): void { this.listeners.add(listener) }
  unregisterDataChangeListener(listener: DataChangeListener): void { this.listeners.delete(listener) }

  replace(rows: ChapterOrderRow[], nativeMoved: boolean = false): void {
    this.rows = rows
    // During onMove ArkUI has already moved its cached nodes and expects a
    // synchronous source update. Other changes must notify the lazy renderer.
    if (!nativeMoved) this.reload()
  }

  reload(): void {
    this.listeners.forEach((listener: DataChangeListener): void => { listener.onDataReloaded() })
  }
}

export function chapterOrderPositionLabel(before: number, after: number): string {
  return before === after ? AppStrings.format('chapter_order_position_unchanged', after) :
    AppStrings.format('chapter_order_position_change', before, after)
}
