import { readingDayKey } from './ReadingStatistics'

// A private catalogue is not an installed source. This namespace is only
// used by the on-device timeline and never denotes a syncable source ID.
export const PRIVATE_FOOTPRINT_PREFIX: string = 'private:'

/** Only a visible detail or an actual foreground reading interval can create a
 * footprint. The work identity never includes a page, a path, or a title. */
export interface FootprintWork {
  comicId: string
  sourceId: string
  mangaId: string
  title: string
  sourceName: string
  coverUri: string
}

// A WebDAV single image is its own work but may be inside a private
// album. Prefix its local locator with the album id on a separate line so
// the SQL visibility and deletion checks can use the same membership.
export function footprintParent(work: FootprintWork): string {
  if (work.sourceId !== PRIVATE_FOOTPRINT_PREFIX + 'webdav') return ''
  const end = work.mangaId.indexOf('\n')
  return end > 0 ? work.mangaId.slice(0, end) : ''
}

export interface FootprintEvent extends FootprintWork {
  id: string
  visitId: string
  origin: string
  form: string
  marketName?: string
  startedAt: number
  endedAt: number
  chapter: string
}

export interface FootprintSource {
  id: string
  name: string
}

export interface FootprintVisit {
  key: string
  event: FootprintEvent
  ids: string[]
  first: number
  last: number
  duration: number
  concurrent: boolean
}

export interface FootprintDay {
  key: string
  date: number
  books: number
  duration: number
  visits: FootprintVisit[]
}

export interface FootprintPage {
  days: FootprintDay[]
  before: number
  more: boolean
}

// Use the displayed minute, not a rolling timeout: 14:19:59 and 14:20:00
// are different entries. Keep repeated local clock hours on DST days distinct.
export function footprintMinute(time: number): number {
  return time - (time % 60000)
}

export function footprintDayStart(time: number): number {
  const date = new Date(time)
  date.setHours(0, 0, 0, 0)
  return date.getTime()
}

export interface FootprintColumn {
  date: number
  books: number
}

export interface FootprintWeek {
  dates: FootprintColumn[]
  books: number
  duration: number
  peak: number
}

// A calendar week here means today plus six local dates. Subtracting
// 24-hour spans would repeat or skip dates at a daylight-saving boundary.
export function footprintWeekStart(today: number): number {
  const start = new Date(footprintDayStart(today))
  start.setDate(start.getDate() - 6)
  return start.getTime()
}

export function footprintWeek(days: FootprintDay[], now: number): FootprintWeek {
  const cursor = new Date(footprintWeekStart(now))
  const dates: FootprintColumn[] = []
  const books = new Set<string>()
  let duration = 0
  let peak = 0
  for (let index = 0; index < 7; index++) {
    const date = cursor.getTime()
    const day = days.find((item: FootprintDay): boolean => item.date === date)
    dates.push({ date, books: day?.books ?? 0 })
    if (day) {
      peak = Math.max(peak, day.books)
      duration += day.duration
      for (const visit of day.visits) books.add(visit.event.comicId)
    }
    cursor.setDate(cursor.getDate() + 1)
  }
  return { dates, books: books.size, duration, peak }
}

// Rows arrive ordered by start time. A browse is a point, not idle reading
// time. Sum the union of intervals, keeping each device visible on its line.
class ReadingTime {
  private until: number = 0
  duration: number = 0

  add(row: FootprintEvent): void {
    this.duration += Math.max(0, row.endedAt - Math.max(this.until, row.startedAt))
    this.until = Math.max(this.until, row.endedAt)
  }
}

interface ActiveVisit {
  until: number
  visit: FootprintVisit
}

// Old clients and sync replicas can supply multiple point events. Group
// pure browses only after complete visits are known. Keep the first position
// and every event id so deleting that row cannot uncover another copy.
function collapseBrowses(visits: Map<string, FootprintVisit>): FootprintVisit[] {
  const result: FootprintVisit[] = []
  const recent = new Map<string, FootprintVisit>()
  visits.forEach((visit: FootprintVisit): void => {
    if (visit.duration === 0) {
      const key = JSON.stringify([visit.event.origin, visit.event.comicId])
      const prior = recent.get(key)
      if (prior && footprintMinute(visit.first) === footprintMinute(prior.first)) {
        for (const id of visit.ids) prior.ids.push(id)
        return
      }
      recent.set(key, visit)
    }
    result.push(visit)
  })
  return result
}

function dayTimeline(key: string, events: FootprintEvent[]): FootprintDay {
  const books = new Set<string>()
  const time = new ReadingTime()
  const visits = new Map<string, FootprintVisit>()
  const times = new Map<string, ReadingTime>()
  const active = new Map<string, ActiveVisit>()
  for (const row of events) {
    const visitKey = JSON.stringify([key, row.origin, row.comicId, row.visitId])
    const reading = row.endedAt > row.startedAt
    const visit: FootprintVisit = visits.get(visitKey) ?? {
      key: visitKey, event: row, ids: [], first: row.startedAt, last: row.endedAt, duration: 0, concurrent: false
    }
    books.add(row.comicId)
    visit.ids.push(row.id)
    visit.last = Math.max(visit.last, row.endedAt)
    if (reading) {
      time.add(row)
      const length = times.get(visitKey) ?? new ReadingTime()
      length.add(row)
      times.set(visitKey, length)
      visit.duration = length.duration
      if (row.endedAt >= visit.event.endedAt) visit.event = row
      active.forEach((other: ActiveVisit, origin: string): void => {
        if (other.until <= row.startedAt) active.delete(origin)
        else if (origin !== row.origin) {
          visit.concurrent = true
          other.visit.concurrent = true
        }
      })
      if ((active.get(row.origin)?.until ?? 0) <= row.endedAt) {
        active.set(row.origin, { until: row.endedAt, visit })
      }
    }
    visits.set(visitKey, visit)
  }
  return { key, date: footprintDayStart(events[0].startedAt), books: books.size, duration: time.duration,
    visits: collapseBrowses(visits).sort((a: FootprintVisit, b: FootprintVisit): number =>
      b.last - a.last || b.first - a.first || a.key.localeCompare(b.key)) }
}

/** Page whole dates. Reading visits, including a revisit from an older
 * timeline entry, stay distinct even if their wall clocks coincide. */
export function footprintTimeline(rows: FootprintEvent[]): FootprintDay[] {
  const grouped = new Map<string, FootprintEvent[]>()
  for (const row of rows) {
    const key = readingDayKey(row.startedAt)
    const day = grouped.get(key)
    if (day === undefined) grouped.set(key, [row])
    else day.push(row)
  }
  const days: FootprintDay[] = []
  grouped.forEach((items: FootprintEvent[], key: string): void => {
    items.sort((a: FootprintEvent, b: FootprintEvent): number => a.startedAt - b.startedAt || a.endedAt - b.endedAt)
    days.push(dayTimeline(key, items))
  })
  return days.sort((a: FootprintDay, b: FootprintDay): number => b.date - a.date)
}
