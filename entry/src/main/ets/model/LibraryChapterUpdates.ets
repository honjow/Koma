import { Comic } from './ComicModels'
import type { LibraryUpdateSummary } from './LibraryUpdateReport'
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

export class LibraryChapterSelectionCheck {
  index: number = 0
  readonly retained = new Set<string>()
  all: boolean = true
}

// Owned by one confirmation request. Browsing can keep advancing the
// list while this scan checks older, potentially repeated discoveries.
export class LibraryChapterTargets {
  index: number = 0
  remaining: number = -1
  readonly rows: LibraryChapterUpdateRow[] = []
}

/** A page owns this cursor for one combination of shelf, privacy, records
 * and read state. Browse only as far as needed, without limiting Select All. */
export class LibraryChapterUpdateList {
  private offset: number = 0
  private preparedCount: number = 0
  private readonly matches: LibraryChapterUpdateRow[] = []
  private keyOf?: (row: LibraryChapterUpdateRow) => string
  // Keep the exact keys already made for Select All, in occurrence order.
  // The set alone can't map a partial edit back to duplicate discoveries.
  private readonly indexedKeys: string[] = []
  private eligibleKeys = new Set<string>()
  private eligibleOffset: number = 0
  private eligibleCount?: number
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
    this.matches.push(...this.resolve(batch))
    this.offset += batch.length
  }

  /** @throws 解析失败时不能把本批记录当作已移除。 */
  private resolve(batch: LibraryChapterUpdate[]): LibraryChapterUpdateRow[] {
    const rows = this.library.chapterUpdateRows(batch, this.visible, this.liveTitles, this.missingBooks)
    if (this.unreadOnly) this.reader?.prepareUpdateChapterStates(rows)
    return this.unreadOnly ? rows.filter((row: LibraryChapterUpdateRow): boolean =>
      !this.reader?.isChapterRead(row.comicId, row.chapterId)) : rows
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

  /** @throws 目标读取失败时不返回部分结果。 */
  selectedRows(keys: Set<string>, keyOf: (record: LibraryChapterUpdate) => string): LibraryChapterUpdateRow[] {
    const scan = new LibraryChapterTargets()
    let result = this.nextSelectedRows(keys, keyOf, scan)
    while (result === undefined) result = this.nextSelectedRows(keys, keyOf, scan)
    return result
  }

  // Only a verified snapshot can rule out later copies of a selected
  // chapter. Scan a bounded prefix or one batch of remaining references.
  /** @throws 目标读取失败时放弃本次确认，不能使用已收集的部分记录。 */
  nextSelectedRows(keys: Set<string>, keyOf: (record: LibraryChapterUpdate) => string,
    scan: LibraryChapterTargets): LibraryChapterUpdateRow[] | undefined {
    if (keys.size === 0) return []
    if (this.eligibleKeys === keys && this.keyOf === keyOf &&
      this.indexedKeys.length === this.matches.length && this.offset === this.records.length) return this.matches.slice()
    const unique = orderedUnique && this.records === cachedUpdates
    if (scan.remaining < 0) {
      const indexed = this.keyOf === keyOf ? this.indexedKeys.length : 0
      const end = Math.min(this.matches.length, scan.index + 100)
      for (; scan.index < end; scan.index++) {
        const i = scan.index
        const row = this.matches[i]
        if (keys.has(i < indexed ? this.indexedKeys[i] : keyOf(row))) scan.rows.push(row)
        if (unique && scan.rows.length === keys.size) return scan.rows
      }
      if (scan.index < this.matches.length) return undefined
      // Freeze the boundary once. Later scrolling must not count the same
      // discovery both as a newly visible row and as an unresolved reference.
      scan.remaining = this.offset
    } else {
      const end = Math.min(this.records.length, scan.remaining + 100)
      const selected: LibraryChapterUpdate[] = []
      for (; scan.remaining < end; scan.remaining++) {
        const record = this.records[scan.remaining]
        if (keys.has(keyOf(record))) selected.push(record)
      }
      if (selected.length > 0) scan.rows.push(...this.resolve(selected))
      if (unique && scan.rows.length === keys.size) return scan.rows
    }
    return scan.remaining === this.records.length ? scan.rows : undefined
  }

  // Advance at most one batch, including when scrolling already resolved the
  // entire history. A manual edit may take ownership of the last published
  // set. Refill the next one from the same ordered keys, without rereading rows.
  /** @throws 未完成的批次可在下次全选时重试。 */
  nextSelectionKeys(keyOf: (row: LibraryChapterUpdateRow) => string): Set<string> | undefined {
    if (this.keyOf !== keyOf) {
      this.keyOf = keyOf
      this.indexedKeys.length = 0
      this.eligibleKeys = new Set<string>()
      this.eligibleOffset = 0
      this.eligibleCount = undefined
    }
    if (this.eligibleOffset === this.matches.length && this.offset < this.records.length) this.readNext()
    const end = Math.min(this.eligibleOffset + 100, this.matches.length)
    while (this.eligibleOffset < end) {
      const i = this.eligibleOffset
      if (i === this.indexedKeys.length) this.indexedKeys.push(keyOf(this.matches[i]))
      this.eligibleKeys.add(this.indexedKeys[i])
      this.eligibleOffset++
    }
    if (this.offset < this.records.length || this.eligibleOffset < this.matches.length) return undefined
    this.eligibleCount = this.eligibleKeys.size
    return this.eligibleKeys
  }

  // The row must belong to this cursor, including after a refresh. Retain
  // the distinct count separately because old imports may contain repeats.
  beginSelectionEdit(keys: Set<string>, keyOf: (row: LibraryChapterUpdateRow) => string,
    key: string): number | undefined {
    if (this.keyOf !== keyOf || this.eligibleCount === undefined ||
      (!this.eligibleKeys.has(key) && !this.indexedKeys.includes(key))) return undefined
    if (keys === this.eligibleKeys) {
      this.eligibleKeys = new Set<string>()
      this.eligibleOffset = 0
    }
    return this.eligibleCount
  }

  // Legacy imports can contain multiple discoveries of the same chapter.
  // Test membership, not row counts. Stop as soon as all selected keys and
  // one unselected chapter are accounted for, without reading further pages.
  /** @throws 下一批读取失败时由页面保留原选择。 */
  nextSelection(keys: Set<string>, keyOf: (row: LibraryChapterUpdateRow) => string,
    check: LibraryChapterSelectionCheck): LibraryChapterUpdateSelection | undefined {
    const indexed = this.keyOf === keyOf && this.eligibleOffset === this.matches.length ? this.eligibleCount : undefined
    if (indexed !== undefined && keys === this.eligibleKeys) return { retained: keys, all: keys.size > 0 }
    if (indexed !== undefined && keys.size <= 100) {
      for (const key of keys) {
        if (this.eligibleKeys.has(key)) check.retained.add(key)
      }
      return { retained: check.retained, all: check.retained.size > 0 && check.retained.size === indexed }
    }
    // A refresh may remove the last selected chapter. Finding that out
    // must not load every remaining batch in a single monitor callback.
    if (check.index === this.matches.length && this.offset < this.records.length) this.readNext()
    const end = Math.min(check.index + 100, this.matches.length)
    while (check.index < end) {
      const i = check.index
      const key = this.keyOf === keyOf && i < this.indexedKeys.length ? this.indexedKeys[i] : keyOf(this.matches[i])
      check.index++
      if (keys.has(key)) check.retained.add(key)
      else check.all = false
      if (!check.all && check.retained.size === keys.size) return { retained: keys, all: false }
    }
    if (check.index < this.matches.length || this.offset < this.records.length) return undefined
    return { retained: check.retained, all: check.all && check.retained.size > 0 }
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
