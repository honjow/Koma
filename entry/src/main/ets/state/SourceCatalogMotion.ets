import { LengthMetrics, UIContext } from '@kit.ArkUI'
import { SourceCatalogItem, SourceCatalogListData } from '../model/SourceCatalogListData'
import { connectLibraryCoverLayout } from './LibraryCoverLayoutState'
import { LayoutCell, LibraryGridFrame, LibraryGridMotion } from './LibraryGridMotion'
import { LibraryContentMotion } from './LibraryMotion'
import { SourceCatalogListStyle } from './SourceCatalogFilterState'

// A list of search matches and its originating catalogue have different
// full-width rows. Scroll estimates computed on one cannot restore the other.
// Wait for the originating rows to be published. Include the cell's offset
// in the first seek so a partially visible row never flashes at the top.
export function restoreCatalogCell(ui: UIContext, scroller: Scroller, index: number, y: number,
  current: () => boolean): void {
  ui.postFrameCallback(new LibraryGridFrame((): void => {
    if (!current()) return
    scroller.scrollToIndex(index, false, ScrollAlign.START, { extraOffset: LengthMetrics.vp(-y) })
    if (index === 0 && Math.abs(y) < 0.25) return
    ui.postFrameCallback(new LibraryGridFrame((): void => {
      if (!current()) return
      try {
        const cell = scroller.getItemRect(index)
        if (cell.height > 0 && Math.abs(cell.y - y) > 0.25) scroller.scrollBy(0, cell.y - y)
      } catch (_error) {
        // Keep the first seek when the surface is reattached between frames.
      }
    }))
  }))
}

// Native List indexes include PullRefreshListScaffold's leading spacer.
// Both widths have the same paired LazyForEach slots. Removing a single
// source can change every following pair, without changing the source.
@ObservedV2
export class SourceCatalogRows<T extends SourceCatalogItem> {
  readonly data = new SourceCatalogListData<T>()
  readonly motion = new LibraryGridMotion()
  @Trace empty: boolean = true
  firstVisible: number = 1
  private readonly sources: (row: T) => string[]
  private readonly scroller: () => Scroller

  constructor(scroller: () => Scroller, sources: (row: T) => string[]) {
    this.scroller = scroller
    this.sources = sources
  }

  id(slot: number, key: string): string { return 'catalog-' + slot + ':' + key }

  cell(key: string): AttributeModifier<CommonAttribute> {
    return this.motion.item(this.scroller(), key)
  }

  private cells(row: T): string[] {
    const ids = this.sources(row)
    return ids.length === 0 ? [row.key] : ids
  }

  private measuredCells(index: number): LayoutCell[] {
    if (index < 1) return []
    const row = this.data.getData(index - 1)
    return this.cells(row.item).map((key: string): LayoutCell => ({ key, nodeId: this.id(row.slot, key) }))
  }

  priority(row: T): number {
    if (!this.motion.movingItems()) return 0
    let front = 0
    for (const key of this.cells(row)) front = Math.max(front, this.motion.itemZIndex(this.scroller(), key))
    return front
  }

  firstInFront(row: T): boolean {
    if (!this.motion.movingItems()) return false
    const keys = this.cells(row)
    return keys.length > 1 && this.motion.itemZIndex(this.scroller(), keys[0]) > this.motion.itemZIndex(this.scroller(), keys[1])
  }

  replace(rows: T[]): void {
    this.motion.reset()
    this.commit(rows)
  }

  private commit(rows: T[]): number {
    this.empty = rows.length === 0
    this.data.replace(rows)
    return this.empty ? 0 : rows.length + 1
  }

  publish(ui: UIContext, rows: T[], exitDelay?: (removed: Set<string>) => number): void {
    const count = this.data.totalCount()
    if (count === rows.length && rows.every((row: T, index: number): boolean =>
      row.key === this.data.getData(index).key)) {
      this.motion.cancelReorder()
      this.commit(rows)
      return
    }
    let sharedSource = false
    this.motion.reorder(ui, {
      scroller: this.scroller(), itemCount: count === 0 ? 0 : count + 1, motion: connectLibraryCoverLayout().layoutMotion,
      exitDelay,
      cellIdsAt: (index: number): LayoutCell[] => this.measuredCells(index),
      removeRetained: (removed: Set<string>, first: number, last: number): void => {
        // Headings occupy native List slots too. A screen of several short
        // groups can turn into one long group. Counting its old headings
        // as new pairs would mistake an offscreen source for a shared row.
        let entriesLeft = removed.size
        for (let i = first; i <= last; i++) {
          const old = this.data.getData(i - 1).item
          if (removed.has(old.key) && this.sources(old).length === 0) entriesLeft--
        }
        const end = Math.min(rows.length, last)
        for (let i = Math.max(0, end - (last - first + 1)); i < end && removed.size > 0; i++) {
          const entries = this.sources(rows[i])
          if (entries.length === 0) removed.delete(rows[i].key)
          for (const key of entries) {
            if (removed.delete(key) && entriesLeft > 0) sharedSource = true
            entriesLeft--
          }
        }
      },
      replaceRange: (removed: Set<string>): boolean => {
        // With no common source, waiting for every old row to disappear
        // leaves only blank group surfaces. Include the empty result here:
        // further keystrokes must not restart the last match's exit.
        return !sharedSource && !exitDelay?.(removed)
      },
    }, Math.max(1, this.firstVisible), (): number => this.commit(rows))
  }
}

// Animate the display value only. Filter persistence, rollback and the
// detailed/compact preference shared across screens remain synchronous.
@ObservedV2
export class SourceCatalogStyle {
  @Trace detailed: boolean = true
  @Trace retaining: boolean = false
  private readonly motion = new LibraryContentMotion()

  set(ui: UIContext, style: SourceCatalogListStyle, visible: () => boolean): void {
    // Let both heights participate in layout before the first frame. Release
    // only on completion of the newest change, including a quick reversal.
    this.retaining = visible() && connectLibraryCoverLayout().layoutMotion !== 'off'
    this.motion.update(ui, 260, visible, (): void => { this.detailed = style === 'detailed' },
      (): void => { this.retaining = false })
  }

  reset(style: SourceCatalogListStyle): void {
    this.motion.cancel()
    this.retaining = false
    this.detailed = style === 'detailed'
  }
}
