import { Comic } from './ComicModels'
import { LibraryUpdateSummary } from './LibraryUpdateService'
import { newlyAddedChapterIds } from './LibraryAutomationPolicy'
import type { LibraryStore } from './LibraryStore'
import type { ReaderSessionStore } from './ReaderSessionStore'

export interface LibraryChapterUpdateTime {
  comicId: string
  discoveredAt: number
}

export interface LibraryChapterUpdate extends LibraryChapterUpdateTime {
  chapterId: string
}

export interface LibraryChapterUpdateRow extends LibraryChapterUpdate {
  comic: Comic
  chapterTitle: string
}

export interface LibraryChapterUpdateSelection {
  retained: Set<string>
  all: boolean
}

/** A page owns this cursor for one combination of shelf, privacy, records
 * and read state. Browse only as far as needed, without limiting Select All. */
export class LibraryChapterUpdateList {
  private offset: number = 0
  private preparedCount: number = 0
  private readonly matches: LibraryChapterUpdateRow[] = []
  private keyOf?: (row: LibraryChapterUpdateRow) => string
  private indexedRows: number = 0
  private eligibleKeys = new Set<string>()
  private readonly liveTitles = new Map<Comic, Map<string, string>>()
  // An old discovery can outlive its book by thousands of entries. Only
  // remember a confirmed miss for this shelf revision and this cursor.
  private readonly missingBooks = new Set<string>()
  private readonly records: LibraryChapterUpdate[]
  private readonly library: LibraryStore
  private readonly reader?: ReaderSessionStore
  private readonly visible: (comic: Comic) => boolean
  private readonly unreadOnly: boolean

  constructor(records: LibraryChapterUpdate[], library: LibraryStore, reader: ReaderSessionStore | undefined,
    visible: (comic: Comic) => boolean, unreadOnly: boolean) {
    this.records = records
    this.library = library
    this.reader = reader
    this.visible = visible
    this.unreadOnly = unreadOnly
  }

  /** @throws 查询失败时不越过本批，保留重试位置。 */
  private readNext(): void {
    const batch = this.records.slice(this.offset, this.offset + 100)
    const rows = this.library.chapterUpdateRows(batch, this.visible, this.liveTitles, this.missingBooks)
    if (this.unreadOnly) this.reader?.prepareUpdateChapterStates(rows)
    const accepted = this.unreadOnly ? rows.filter((row: LibraryChapterUpdateRow): boolean =>
      !this.reader?.isChapterRead(row.comicId, row.chapterId)) : rows
    this.matches.push(...accepted)
    this.offset += batch.length
  }

  /** @throws 阅读状态失败时不越过没有准备好的行。 */
  private prepareBadges(end: number): void {
    if (this.unreadOnly || end <= this.preparedCount) return
    this.reader?.prepareUpdateChapterStates(this.matches.slice(this.preparedCount, end))
    this.preparedCount = end
  }

  // A run of deleted or already-read chapters may span the entire history.
  // Limit both filtering and read badges to one batch, even when a prior
  // selection already resolved thousands of titles.
  /** @throws 筛选或读取失败时保留已确认的前缀。 */
  preparePage(limit: number): boolean {
    if (this.matches.length < limit && this.offset < this.records.length) this.readNext()
    const end = Math.min(limit, this.matches.length)
    this.prepareBadges(Math.min(end, this.preparedCount + 100))
    return this.preparedSize(limit) === end && (end === limit || this.offset === this.records.length)
  }

  preparedSize(limit: number): number {
    return Math.min(limit, this.unreadOnly ? this.matches.length : this.preparedCount)
  }

  // The display projection also runs in slices. Don't copy the entire
  // prefix or advance a failed badge read just to format the next batch.
  preparedRows(start: number, limit: number): LibraryChapterUpdateRow[] {
    return this.matches.slice(start, this.preparedSize(limit))
  }

  // An unbounded batch command only needs eligible chapters. Mark Read
  // checks its own targets separately.
  /** @throws 筛选或读取失败时保留已确认的前缀。 */
  take(limit?: number): LibraryChapterUpdateRow[] {
    const count = limit ?? this.records.length
    while (this.matches.length < count && this.offset < this.records.length) this.readNext()
    const end = Math.min(count, this.matches.length)
    if (limit !== undefined) this.prepareBadges(end)
    return this.matches.slice(0, end)
  }

  // A small selection is normally already in the displayed prefix. Only a
  // verified snapshot can rule out later copies of a selected chapter. For
  // older data check the remaining references in order, without fetching
  // unrelated titles or treating the preview as the whole history.
  /** @throws 目标读取失败时不以部分结果弹出确认框。 */
  selectedRows(keys: Set<string>, keyOf: (record: LibraryChapterUpdate) => string): LibraryChapterUpdateRow[] {
    if (keys.size === 0) return []
    if (this.eligibleKeys === keys && this.keyOf === keyOf &&
      this.indexedRows === this.matches.length && this.offset === this.records.length) return this.matches.slice()
    const selected: LibraryChapterUpdateRow[] = []
    const unique = orderedUnique && this.records === cachedUpdates
    for (const row of this.matches) {
      if (keys.has(keyOf(row))) selected.push(row)
      if (unique && selected.length === keys.size) return selected
    }
    if (this.offset === this.records.length) return selected
    const remaining: LibraryChapterUpdate[] = []
    for (let i = this.offset; i < this.records.length; i++) {
      const record = this.records[i]
      if (keys.has(keyOf(record))) remaining.push(record)
    }
    if (remaining.length === 0) return selected
    const tail = new LibraryChapterUpdateList(remaining, this.library, this.reader, this.visible, this.unreadOnly)
    return selected.concat(tail.take())
  }

  // Advance at most one batch, including when scrolling already resolved the
  // entire history. Only a complete set may be published. The page replaces
  // its selection on edits, so the finished index remains reusable.
  /** @throws 未完成的批次可在下次全选时重试。 */
  nextSelectionKeys(keyOf: (row: LibraryChapterUpdateRow) => string): Set<string> | undefined {
    if (this.keyOf !== keyOf) {
      this.keyOf = keyOf
      this.indexedRows = 0
      this.eligibleKeys = new Set<string>()
    }
    if (this.indexedRows === this.matches.length && this.offset < this.records.length) this.readNext()
    const end = Math.min(this.indexedRows + 100, this.matches.length)
    while (this.indexedRows < end) {
      this.eligibleKeys.add(keyOf(this.matches[this.indexedRows]))
      this.indexedRows++
    }
    if (this.offset < this.records.length || this.indexedRows < this.matches.length) return undefined
    return this.eligibleKeys
  }

  // Legacy imports can contain multiple discoveries of the same chapter.
  // Test membership, not row counts. Stop as soon as all selected keys and
  // one unselected chapter are accounted for, without reading further pages.
  /** @throws 下一批读取失败时由页面保留原选择。 */
  selection(keys: Set<string>, keyOf: (row: LibraryChapterUpdateRow) => string): LibraryChapterUpdateSelection {
    const retained = new Set<string>()
    if (this.keyOf === keyOf && this.offset === this.records.length && this.indexedRows === this.matches.length) {
      if (keys === this.eligibleKeys) return { retained: keys, all: keys.size > 0 }
      for (const key of keys) {
        if (this.eligibleKeys.has(key)) retained.add(key)
      }
      return { retained, all: retained.size > 0 && retained.size === this.eligibleKeys.size }
    }
    let all = true
    let index = 0
    while (index < this.matches.length || this.offset < this.records.length) {
      if (index === this.matches.length) {
        this.readNext()
        continue
      }
      const key = keyOf(this.matches[index++])
      if (keys.has(key)) retained.add(key)
      else all = false
      if (!all && retained.size === keys.size) break
    }
    return { retained, all: all && retained.size > 0 }
  }
}

let cachedUpdates: LibraryChapterUpdate[] | undefined = undefined
let orderedUnique: boolean = false
let cachedPreview: LibraryChapterUpdate[] | undefined = undefined
let cachedUpdateTimes: Map<string, number> | undefined = undefined
let cacheEpoch: number = 0
export function cachedLibraryChapterUpdates(): LibraryChapterUpdate[] | undefined { return cachedUpdates }
// Only the page's initial display may use a prefix. Never let it satisfy
// mark-as-seen, a batch operation, or a request for the complete history.
export function initialLibraryChapterUpdates(): LibraryChapterUpdate[] { return cachedUpdates ?? cachedPreview ?? [] }
export function libraryChapterUpdatesEpoch(): number { return cacheEpoch }
export function setCachedLibraryChapterUpdates(value: LibraryChapterUpdate[] | undefined, verified: boolean = false): void {
  if (value === undefined) cacheEpoch += 1
  cachedUpdates = value
  orderedUnique = verified
  cachedPreview = undefined
  if (value === undefined || !verified) cachedUpdateTimes = undefined
}

function updateTimes(times: Map<string, number>, records: LibraryChapterUpdateTime[]): void {
  for (const record of records) {
    if (record.discoveredAt > (times.get(record.comicId) ?? 0)) times.set(record.comicId, record.discoveredAt)
  }
}

export function cacheLibraryChapterUpdateTimes(records: LibraryChapterUpdateTime[], preview?: LibraryChapterUpdate[]): void {
  if (cachedUpdates !== undefined || cachedUpdateTimes !== undefined) return
  const times = new Map<string, number>()
  updateTimes(times, records)
  cachedUpdateTimes = times
  cachedPreview = preview
}

// A write while the page is opening invalidates its pending snapshot, even
// when the shelf only holds the per-work maxima. Do not lose the sort keys.
export function publishInsertedChapterUpdates(records: LibraryChapterUpdate[]): void {
  if (records.length === 0) return
  if (cachedUpdates !== undefined) {
    // The transaction returned only new keys in descending order. Preserve
    // previous-first ties and legacy duplicates via the original merge policy.
    if (!orderedUnique || (cachedUpdates.length > 0 &&
      records[records.length - 1].discoveredAt <= cachedUpdates[0].discoveredAt)) {
      setCachedLibraryChapterUpdates(mergeLibraryChapterUpdates(cachedUpdates, records))
      return
    }
    cachedUpdates = records.concat(cachedUpdates)
  } else {
    cacheEpoch++
  }
  if (cachedPreview !== undefined) {
    cachedPreview = records.concat(cachedPreview).slice(0, cachedPreview.length)
  }
  if (cachedUpdateTimes !== undefined) {
    const next = new Map<string, number>(cachedUpdateTimes)
    updateTimes(next, records)
    cachedUpdateTimes = next
  }
}

// Derive the shelf key from the same persisted discoveries as the Updates page.
// Reuse the index across shelf projections until the owner publishes new records.
export function cachedLibraryChapterUpdateTimes(): Map<string, number> | undefined {
  if (cachedUpdateTimes === undefined && cachedUpdates !== undefined) {
    const times = new Map<string, number>()
    updateTimes(times, cachedUpdates)
    cachedUpdateTimes = times
  }
  return cachedUpdateTimes
}

// Reuse the update pipeline's exact pre-update chapter IDs, also used by auto
// download. Display order, count differences and upload dates cannot prove a new chapter.
export function collectLibraryChapterUpdates(comics: Comic[], summary: LibraryUpdateSummary,
  previous: Map<string, Set<string>>): LibraryChapterUpdate[] {
  const byId = new Map<string, Comic>()
  comics.forEach((comic: Comic): void => { byId.set(comic.id, comic) })
  const updates: LibraryChapterUpdate[] = []
  for (const result of summary.results) {
    if (result.status !== 'updated') continue
    const comic = byId.get(result.comicId)
    const baseline = previous.get(result.comicId)
    if (comic === undefined || baseline === undefined) continue
    newlyAddedChapterIds(baseline, comic).forEach((chapterId: string): void => {
      updates.push({ comicId: comic.id, chapterId, discoveredAt: summary.checkedAt })
    })
  }
  return updates
}

export function committedLibraryChapterUpdates(summary: LibraryUpdateSummary): LibraryChapterUpdate[] {
  const updates: LibraryChapterUpdate[] = []
  for (const result of summary.results) {
    for (const chapterId of result.addedChapterIds ?? []) {
      updates.push({ comicId: result.comicId, chapterId, discoveredAt: summary.checkedAt })
    }
  }
  return updates
}

export function mergeLibraryChapterUpdates(previous: LibraryChapterUpdate[], received: LibraryChapterUpdate[]): LibraryChapterUpdate[] {
  const records: LibraryChapterUpdate[] = []
  const seen = new Map<string, Set<string>>()
  for (const source of [previous, received]) {
    for (const record of source) {
      let chapters = seen.get(record.comicId)
      if (chapters === undefined) {
        chapters = new Set<string>()
        seen.set(record.comicId, chapters)
      }
      if (chapters.has(record.chapterId)) continue
      chapters.add(record.chapterId)
      records.push(record)
    }
  }
  return records.sort((left: LibraryChapterUpdate, right: LibraryChapterUpdate): number => right.discoveredAt - left.discoveredAt)
}
