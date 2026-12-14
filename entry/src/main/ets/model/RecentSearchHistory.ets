import type { CrossSearchSourceFilter } from './CrossSearchService'
import {
  addSearchHistoryEntry, recentSearchHistoryKey, recentSearchPrefix, searchHistoryEntryKey, searchHistoryRange, SearchHistoryRange,
  SearchHistoryEntry, SearchHistoryScope,
} from './SearchHistoryRows'

// Only normalized, newest-first rows cross this boundary. The physical key
// deduplicates one saved search, while a long press owns the entire visible
// word in its range. A named shelf shortcut still has its own key.
export interface RecentSearchBlock {
  rows: string
  keys: string[]
  chips: string[]
  oldest: number
}

const BLOCK_SIZE = 64

export function packRecentSearches(entries: SearchHistoryEntry[],
  entryKeys?: Map<SearchHistoryEntry, string>): RecentSearchBlock[] {
  const blocks: RecentSearchBlock[] = []
  for (let start = 0; start < entries.length; start += BLOCK_SIZE) {
    const rows = entries.slice(start, start + BLOCK_SIZE)
    const block: RecentSearchBlock = {
      rows: JSON.stringify(rows), keys: [], chips: [], oldest: rows[rows.length - 1].updatedAt,
    }
    for (const entry of rows) {
      block.keys.push(entryKeys?.get(entry) ?? searchHistoryEntryKey(entry.query, entry))
      block.chips.push(recentSearchHistoryKey(entry.query, entry))
    }
    blocks.push(block)
  }
  return blocks
}

// ForEach can retain a chip callback across a quiet reload. Match its
// displayed value and scope to a current row, never the lookahead item.
export function recentSearchRowKey(entry: SearchHistoryEntry): string {
  return JSON.stringify([entry.updatedAt, entry.query, entry.sourceFilter, entry.syncSourceSet,
    entry.librarySource?.key, entry.librarySource?.name])
}

export function visibleSearchEntry(entries: SearchHistoryEntry[], count: number,
  observed: SearchHistoryEntry): SearchHistoryEntry | undefined {
  const key = recentSearchRowKey(observed)
  for (let i = 0; i < count && i < entries.length; i++) {
    const entry = entries[i]
    if (entry === observed || (entry.updatedAt === observed.updatedAt && recentSearchRowKey(entry) === key)) return entry
  }
  return undefined
}

class RecentSearchCursor {
  next: number = 0
  readonly visible: SearchHistoryEntry[] = []
  readonly seen: Set<string> = new Set()
}

/** Publish this as a single value. Expanding a range keeps the already shown
 * objects, and repeated typing never projects thousands of hidden queries. */
export class RecentSearchHistory {
  readonly length: number
  private readonly blocks: RecentSearchBlock[]
  private readonly cursors: Map<SearchHistoryRange, RecentSearchCursor> = new Map()
  private readonly decoded: Map<RecentSearchBlock, SearchHistoryEntry[]> = new Map()

  constructor(blocks: RecentSearchBlock[] = []) {
    this.blocks = blocks
    let size = 0
    for (const block of blocks) size += block.keys.length
    this.length = size
  }

  private entries(block: RecentSearchBlock): SearchHistoryEntry[] {
    let rows = this.decoded.get(block)
    if (rows === undefined) {
      rows = JSON.parse(block.rows) as SearchHistoryEntry[]
      this.decoded.set(block, rows)
    }
    return rows
  }

  all(): SearchHistoryEntry[] {
    const rows: SearchHistoryEntry[] = []
    for (const block of this.blocks) rows.push(...this.entries(block))
    return rows
  }

  recent(filter: CrossSearchSourceFilter, limit: number): SearchHistoryEntry[] {
    const range = searchHistoryRange({ sourceFilter: filter })
    const prefix = recentSearchPrefix(range)
    let cursor = this.cursors.get(range)
    if (cursor === undefined) {
      cursor = new RecentSearchCursor()
      this.cursors.set(range, cursor)
    }
    while (cursor.visible.length < limit && cursor.next < this.blocks.length) {
      const block = this.blocks[cursor.next++]
      for (let i = 0; i < block.chips.length; i++) {
        if (!block.chips[i].startsWith(prefix) || cursor.seen.has(block.chips[i])) continue
        cursor.seen.add(block.chips[i])
        cursor.visible.push(this.entries(block)[i])
      }
    }
    return cursor.visible.slice(0, limit)
  }

  record(query: string, updatedAt: number, scope: SearchHistoryScope): RecentSearchHistory {
    const entry = addSearchHistoryEntry([], query, updatedAt, scope)[0]
    return entry === undefined ? this : this.edit(entry, true)
  }

  remove(entry: SearchHistoryEntry): RecentSearchHistory {
    return this.edit(entry, false)
  }

  // Reflect edits immediately, before the ordered database operation returns.
  // Only the old location and sorted destination need their objects rebuilt.
  private edit(entry: SearchHistoryEntry, adding: boolean): RecentSearchHistory {
    const key = adding ? searchHistoryEntryKey(entry.query, entry) : recentSearchHistoryKey(entry.query, entry)
    const blocks: RecentSearchBlock[] = []
    let pending = adding
    for (const block of this.blocks) {
      const keys = adding ? block.keys : block.chips
      const insert = pending && block.oldest <= entry.updatedAt
      if (!insert && !keys.includes(key)) {
        blocks.push(block)
        continue
      }
      const rows = this.entries(block).filter((_row: SearchHistoryEntry, i: number): boolean => keys[i] !== key)
      if (insert) {
        // A new query precedes existing entries for the same millisecond.
        const at = rows.findIndex((row: SearchHistoryEntry): boolean => row.updatedAt <= entry.updatedAt)
        rows.splice(at < 0 ? rows.length : at, 0, entry)
        pending = false
      }
      blocks.push(...packRecentSearches(rows))
    }
    if (pending) blocks.push(...packRecentSearches([entry]))
    return new RecentSearchHistory(blocks)
  }
}
