import { Comic } from './ComicModels'
import { LibraryUpdateSummary } from './LibraryUpdateService'
import { newlyAddedChapterIds } from './LibraryAutomationPolicy'
import type { LibraryStore } from './LibraryStore'
import type { ReaderSessionStore } from './ReaderSessionStore'

export interface LibraryChapterUpdate {
  comicId: string
  chapterId: string
  discoveredAt: number
}

export interface LibraryChapterUpdateRow extends LibraryChapterUpdate {
  comic: Comic
  chapterTitle: string
}

/** A page owns this cursor for one combination of shelf, privacy, records
 * and read state. Browse only as far as needed, without limiting Select All. */
export class LibraryChapterUpdateList {
  private offset: number = 0
  private readonly matches: LibraryChapterUpdateRow[] = []
  private readonly liveTitles = new Map<Comic, Map<string, string>>()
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
  take(limit: number = this.records.length): LibraryChapterUpdateRow[] {
    while (this.matches.length < limit && this.offset < this.records.length) {
      const batch = this.records.slice(this.offset, this.offset + 100)
      const rows = this.library.chapterUpdateRows(batch, this.visible, this.liveTitles)
      this.reader?.prepareUpdateChapterStates(rows)
      const accepted = this.unreadOnly ? rows.filter((row: LibraryChapterUpdateRow): boolean =>
        !this.reader?.isChapterRead(row.comicId, row.chapterId)) : rows
      this.matches.push(...accepted)
      this.offset += batch.length
    }
    return this.matches.slice(0, limit)
  }
}

let cachedUpdates: LibraryChapterUpdate[] | undefined = undefined
let cachedUpdateTimes: Map<string, number> | undefined = undefined
let cacheEpoch: number = 0
export function cachedLibraryChapterUpdates(): LibraryChapterUpdate[] | undefined { return cachedUpdates }
export function libraryChapterUpdatesEpoch(): number { return cacheEpoch }
export function setCachedLibraryChapterUpdates(value: LibraryChapterUpdate[] | undefined): void {
  if (value === undefined) cacheEpoch += 1
  cachedUpdates = value
  cachedUpdateTimes = undefined
}

// Derive the shelf key from the same persisted discoveries as the Updates page.
// Reuse the index across shelf projections until the owner publishes new records.
export function cachedLibraryChapterUpdateTimes(): Map<string, number> | undefined {
  if (cachedUpdates === undefined) return undefined
  if (cachedUpdateTimes === undefined) {
    const times = new Map<string, number>()
    for (const record of cachedUpdates) {
      if (record.discoveredAt > (times.get(record.comicId) ?? 0)) times.set(record.comicId, record.discoveredAt)
    }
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
  const records = new Map<string, LibraryChapterUpdate>()
  previous.concat(received).forEach((record: LibraryChapterUpdate): void => {
    const key = JSON.stringify([record.comicId, record.chapterId])
    if (!records.has(key)) records.set(key, record)
  })
  return Array.from(records.values()).sort((left: LibraryChapterUpdate, right: LibraryChapterUpdate): number =>
    right.discoveredAt - left.discoveredAt)
}
