import type { Chapter, Comic } from './ComicModels'
import type { ReaderSessionStore } from './ReaderSessionStore'

/** Aidoku's per-chapter reading session: foreground time and unique pages in that session.
 * Position/history timestamps are not durations. Old history therefore starts with no sessions.
 * These facts stay with the original book when copying/migrating to another source.
 */
export interface ReadingSessionRecord {
  comicId: string
  chapterId: string
  startedAt: number
  endedAt: number
  pagesRead: number
}

export type ReadingStatisticsPeriod = 'all' | 'month' | 'year'
export interface ReadingDayStatistics { day: string; durationMs: number; pagesRead: number }
export interface ReadingStatistics {
  durationMs: number
  pagesRead: number
  booksRead: number
  currentStreak: number
  longestStreak: number
  days: ReadingDayStatistics[]
}
export interface ReadingLibraryStatistics {
  books: number
  startedBooks: number
  completedBooks: number
  chapters: number
  readChapters: number
  downloadedChapters: number
}

export function readingDayKey(timestamp: number): string {
  const date = new Date(timestamp)
  return `${date.getFullYear()}-${`${date.getMonth() + 1}`.padStart(2, '0')}-${`${date.getDate()}`.padStart(2, '0')}`
}

function dayOrdinal(key: string): number {
  const parts = key.split('-').map((value: string): number => Number(value))
  return Date.UTC(parts[0], parts[1] - 1, parts[2]) / 86400000
}

// Only daily totals and distinct book counts leave the database worker.
// A book can occur in several months of a year, so counts cannot be summed.
export interface ReadingSessionIndex {
  days: ReadingDayStatistics[]
  books: Record<string, number>
  lastDay: number
  lastRun: number
  longestStreak: number
}

export class ReadingSessionAccumulator {
  private readonly days = new Map<string, ReadingDayStatistics>()
  private readonly books = new Map<string, Set<string>>()

  add(comicId: string, startedAt: number, endedAt: number, pagesRead: number): void {
    const key = readingDayKey(endedAt)
    const day = this.days.get(key) ?? { day: key, durationMs: 0, pagesRead: 0 }
    day.durationMs += Math.max(0, endedAt - startedAt)
    day.pagesRead += pagesRead
    this.days.set(key, day)
    this.countBook('all', comicId)
    this.countBook(key.slice(0, -3), comicId)
    this.countBook(key.slice(0, -6), comicId)
  }

  private countBook(period: string, comicId: string): void {
    let ids = this.books.get(period)
    if (ids === undefined) {
      ids = new Set<string>()
      this.books.set(period, ids)
    }
    ids.add(comicId)
  }

  finish(): ReadingSessionIndex {
    const books: Record<string, number> = {}
    this.books.forEach((ids: Set<string>, key: string): void => { books[key] = ids.size })
    const days = Array.from(this.days.values()).sort((a: ReadingDayStatistics, b: ReadingDayStatistics): number =>
      a.day.localeCompare(b.day))
    // Streaks always span the full history, including the days outside the selected period.
    let longest = 0, run = 0, previous = -1
    for (const day of days) {
      const ordinal = dayOrdinal(day.day)
      run = ordinal === previous + 1 ? run + 1 : 1
      longest = Math.max(longest, run)
      previous = ordinal
    }
    return { days, books, lastDay: previous, lastRun: run, longestStreak: longest }
  }
}

export function readingPeriodStatistics(index: ReadingSessionIndex, period: ReadingStatisticsPeriod,
  selected: number, now: number = Date.now()): ReadingStatistics {
  const key = period === 'all' ? 'all' : readingDayKey(selected).slice(0, period === 'month' ? -3 : -6)
  const days = period === 'all' ? index.days : index.days.filter((day: ReadingDayStatistics): boolean =>
    day.day.startsWith(key + '-'))
  let durationMs = 0, pagesRead = 0
  for (const day of days) {
    durationMs += day.durationMs
    pagesRead += day.pagesRead
  }
  const today = dayOrdinal(readingDayKey(now))
  const current = index.lastDay === today || index.lastDay === today - 1 ? index.lastRun : 0
  return { durationMs, pagesRead, booksRead: index.books[key] ?? 0, currentStreak: current,
    longestStreak: index.longestStreak, days }
}

export function indexReadingSessions(records: ReadingSessionRecord[]): ReadingSessionIndex {
  const accumulator = new ReadingSessionAccumulator()
  for (const row of records) accumulator.add(row.comicId, row.startedAt, row.endedAt, row.pagesRead)
  return accumulator.finish()
}

export function summarizeReadingSessions(records: ReadingSessionRecord[], period: ReadingStatisticsPeriod,
  selected: number, now: number = Date.now()): ReadingStatistics {
  return readingPeriodStatistics(indexReadingSessions(records), period, selected, now)
}

export function summarizeReadingLibrary(comics: Comic[], store: ReaderSessionStore,
  downloaded: Set<string>, readChapterIds?: (comicId: string) => string[]): ReadingLibraryStatistics {
  const result: ReadingLibraryStatistics = { books: comics.length, startedBooks: 0, completedBooks: 0,
    chapters: 0, readChapters: 0, downloadedChapters: 0 }
  for (const comic of comics) {
    let read = 0
    const ids = readChapterIds?.(comic.id) ?? comic.chapters.map((chapter: Chapter): string => chapter.id)
    const isRead = store.chapterReadLookup(comic.id, ids.length)
    const chapterIds = new Set<string>()
    for (const chapterId of ids) {
      if (chapterIds.has(chapterId)) continue
      chapterIds.add(chapterId)
      if (isRead(chapterId)) read++
      if (downloaded.has(JSON.stringify([comic.id, chapterId]))) result.downloadedChapters++
    }
    result.chapters += chapterIds.size
    result.readChapters += read
    if (read > 0 || store.getProgress(comic.id) !== undefined) result.startedBooks++
    if (chapterIds.size > 0 && read === chapterIds.size) result.completedBooks++
  }
  return result
}

/** Zero-activity days remain visible instead of compressing gaps in the reading calendar. */
export function readingCalendarDays(stats: ReadingStatistics, period: ReadingStatisticsPeriod,
  selected: number, now: number = Date.now()): ReadingDayStatistics[] {
  const date = new Date(period === 'all' ? now : selected)
  const start = period === 'all' ? new Date(date.getFullYear(), date.getMonth(), date.getDate() - 364) :
    period === 'month' ? new Date(date.getFullYear(), date.getMonth(), 1) : new Date(date.getFullYear(), 0, 1)
  const end = period === 'all' ? new Date(date.getFullYear(), date.getMonth(), date.getDate() + 1) :
    period === 'month' ? new Date(date.getFullYear(), date.getMonth() + 1, 1) : new Date(date.getFullYear() + 1, 0, 1)
  const byDay = new Map<string, ReadingDayStatistics>()
  stats.days.forEach((value: ReadingDayStatistics): void => { byDay.set(value.day, value) })
  const days: ReadingDayStatistics[] = []
  for (let day = new Date(start); day < end; day.setDate(day.getDate() + 1)) {
    const key = readingDayKey(day.getTime())
    days.push(byDay.get(key) ?? { day: key, durationMs: 0, pagesRead: 0 })
  }
  return days
}

/** One recorder per root Reader owner; a preload never reports a visible position here. */
export class ReadingSessionRecorder {
  private active: boolean = false
  private current: ReadingSessionRecord | undefined
  private pages: Set<number> = new Set<number>()
  private currentPages: number[] = []
  private save: (record: ReadingSessionRecord) => void
  private clock: () => number
  constructor(save: (record: ReadingSessionRecord) => void,
    clock: () => number = (): number => Date.now()) { this.save = save; this.clock = clock }

  setActive(active: boolean): void {
    if (this.active === active) return
    if (!active) this.commit()
    this.active = active
    if (active && this.current !== undefined) this.begin(this.current.comicId, this.current.chapterId, this.currentPages)
  }

  observe(comicId: string, chapterId: string, page: number): void {
    this.observePages(comicId, chapterId, [page])
  }

  observePages(comicId: string, chapterId: string, pages: number[]): void {
    if (!this.active || pages.length === 0) return
    if (this.current?.comicId !== comicId || this.current.chapterId !== chapterId) {
      this.commit()
      this.begin(comicId, chapterId, pages)
    }
    this.currentPages = pages.slice()
    pages.forEach((page: number): void => { this.pages.add(page) })
  }

  close(): void { this.commit(); this.current = undefined; this.active = false }
  reset(): void { this.current = undefined; this.pages.clear(); this.active = false }

  private begin(comicId: string, chapterId: string, pages: number[]): void {
    const now = this.clock()
    this.current = { comicId, chapterId, startedAt: now, endedAt: now, pagesRead: 0 }
    this.pages = new Set<number>(pages)
    this.currentPages = pages.slice()
  }

  private commit(): void {
    const current = this.current
    if (current === undefined || !this.active || this.pages.size === 0) return
    const endedAt = this.clock()
    if (endedAt > current.startedAt) this.save({ comicId: current.comicId, chapterId: current.chapterId,
      startedAt: current.startedAt, endedAt, pagesRead: this.pages.size })
    this.pages.clear()
  }
}
