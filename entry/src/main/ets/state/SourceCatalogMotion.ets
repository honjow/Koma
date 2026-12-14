import { UIContext } from '@kit.ArkUI'
import { SourceCatalogItem, SourceCatalogListData } from '../model/SourceCatalogListData'
import { connectLibraryCoverLayout } from './LibraryCoverLayoutState'
import { LayoutCell, LibraryGridMotion } from './LibraryGridMotion'
import { LibraryContentMotion } from './LibraryMotion'
import { SourceCatalogListStyle } from './SourceCatalogFilterState'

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
    this.motion.reorder(ui, {
      scroller: this.scroller(), itemCount: count === 0 ? 0 : count + 1, motion: connectLibraryCoverLayout().layoutMotion,
      exitDelay,
      cellIdsAt: (index: number): LayoutCell[] => this.measuredCells(index),
      removeRetained: (removed: Set<string>, first: number, last: number): void => {
        const end = Math.min(rows.length, last)
        for (let i = Math.max(0, end - (last - first + 1)); i < end && removed.size > 0; i++) {
          this.cells(rows[i]).forEach((key: string): void => { removed.delete(key) })
        }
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
