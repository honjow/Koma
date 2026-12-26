import { AppStrings } from '../i18n/AppStrings'
import { ChapterOrderSnapshotEntry } from './ChapterOrderTidy'

// A stable native drag key keeps the mounted row. Its displayed position
// belongs to observable row state because the builder's index is captured.
@ObservedV2
export class ChapterOrderRow {
  readonly entry: ChapterOrderSnapshotEntry
  @Trace position: number = 0

  constructor(entry: ChapterOrderSnapshotEntry) {
    this.entry = entry
  }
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
