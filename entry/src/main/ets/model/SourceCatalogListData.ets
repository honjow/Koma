export interface SourceCatalogItem {
  key: string
  // Keep positions and motion keyed by identity. A replaced package must
  // also retire a predicted LazyForEach cell holding the previous DTO.
  contentRevision?: string
}

let nextSlot: number = 0

@ObservedV2
export class SourceCatalogListRow<T extends SourceCatalogItem> {
  readonly key: string
  // A source id alone resolves to its outgoing pair during replacement.
  // Use this same slot for LazyForEach and measurement. When a removed pair
  // comes back, a cached node bound to its retired slot must not win again.
  readonly slot: number = ++nextSlot
  @Trace item: T

  constructor(item: T) {
    this.key = item.key
    this.item = item
  }
}

// LazyForEach's predicted rows can keep their native nodes under the same key.
// The observable slot also preserves live updates to an already mounted card.
export class SourceCatalogListData<T extends SourceCatalogItem> implements IDataSource {
  private rows: SourceCatalogListRow<T>[] = []
  private listeners: Set<DataChangeListener> = new Set()

  totalCount(): number { return this.rows.length }
  getData(index: number): SourceCatalogListRow<T> { return this.rows[index] }

  registerDataChangeListener(listener: DataChangeListener): void {
    this.listeners.add(listener)
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    this.listeners.delete(listener)
  }

  replace(items: T[]): void {
    const previous = this.rows
    const slots = new Map<string, SourceCatalogListRow<T>>()
    previous.forEach((row: SourceCatalogListRow<T>): void => { slots.set(row.key, row) })
    this.rows = items.map((item: T): SourceCatalogListRow<T> => {
      const slot = slots.get(item.key)
      if (slot === undefined || slot.item.contentRevision !== item.contentRevision) return new SourceCatalogListRow<T>(item)
      slot.item = item
      return slot
    })

    let first = 0
    while (first < previous.length && first < this.rows.length && previous[first] === this.rows[first]) {
      first++
    }
    if (first === previous.length && first === this.rows.length) return

    let oldEnd = previous.length
    let newEnd = this.rows.length
    while (oldEnd > first && newEnd > first && previous[oldEnd - 1] === this.rows[newEnd - 1]) {
      oldEnd--
      newEnd--
    }
    // Preserve the visible anchor on a language section's single insert/remove.
    let operation: DataOperation = { type: DataOperationType.RELOAD }
    if (oldEnd === first) {
      operation = { type: DataOperationType.ADD, index: first, count: newEnd - first }
    } else if (newEnd === first) {
      operation = { type: DataOperationType.DELETE, index: first, count: oldEnd - first }
    }
    this.listeners.forEach((listener: DataChangeListener): void => { listener.onDatasetChange([operation]) })
  }
}
