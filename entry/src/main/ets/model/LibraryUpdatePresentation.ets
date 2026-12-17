import type { LibraryChapterUpdate, LibraryChapterUpdateList, LibraryChapterUpdateRow as ChapterUpdateRow } from './LibraryChapterUpdates'
import type { ReaderSessionStore } from './ReaderSessionStore'
import { AppStrings } from '../i18n/AppStrings'
import { sourceDisplayName } from '../sourceRuntime/SourceRuntimeAppRegistry'
import { Comic, ComicSourceKind } from './ComicModels'
import { isSuwayomiUpdateFailure } from './LibraryUpdateReport'

export function libraryUpdateComicTitle(comic: Comic | undefined): string {
  const title = comic?.title.trim() ?? ''
  return title.length > 0 ? title : AppStrings.get('library_update_results_unavailable_comic')
}

function libraryUpdateComicSourceName(comic: Comic | undefined): string {
  const sourceId = comic?.sourceRuntimeId?.trim() ?? ''
  if (sourceId.length > 0) {
    // Resolve the exact library work's source. Older records may only have an
    // opaque result key, while the work can still retain its public source name.
    const savedName = comic?.sourceMetadata?.sourceName?.trim() ?? ''
    const fallback = savedName.length > 0 && savedName !== sourceId
      ? savedName : AppStrings.get('library_source_package')
    return sourceDisplayName(sourceId, fallback).trim() || fallback
  }
  switch (comic?.sourceKind) {
    case ComicSourceKind.LOCAL_ARCHIVE:
    case ComicSourceKind.LOCAL_FOLDER: return AppStrings.get('library_source_local')
    case ComicSourceKind.PRIVATE_LIBRARY: return AppStrings.get('library_source_private')
    case ComicSourceKind.KOMGA_REMOTE: return AppStrings.get('route_komga_title')
    case ComicSourceKind.SUWAYOMI_REMOTE: return AppStrings.get('route_suwayomi_title')
    case ComicSourceKind.KAVITA_REMOTE: return AppStrings.get('route_kavita_title')
    case ComicSourceKind.OPDS_REMOTE: return AppStrings.get('route_opds_title')
    case ComicSourceKind.WEBDAV_REMOTE: return AppStrings.get('route_webdav_title')
    default: return ''
  }
}

export function libraryUpdateRowSubtitle(comic: Comic | undefined, detail: string): string {
  const source = libraryUpdateComicSourceName(comic)
  if (source.length === 0) return detail
  return detail.trim().length > 0 ? `${source} · ${detail}` : source
}

export function libraryUpdateFailureText(code: string): string {
  if (isSuwayomiUpdateFailure(code)) return AppStrings.get(code)
  switch (code) {
    case 'timeout': return AppStrings.get('library_update_failure_timeout')
    case 'network_error': return AppStrings.get('source_pkg_reason_network_error')
    case 'auth_error': return AppStrings.get('library_update_failure_auth')
    case 'source_runtime_error': return AppStrings.get('library_update_failure_source')
    case 'storage_error': return AppStrings.get('library_update_failure_storage')
    default: return AppStrings.get('library_update_failure_unknown')
  }
}

export function updateRowKey(row: LibraryChapterUpdate): string {
  return JSON.stringify([row.comicId, row.chapterId])
}

export interface ChapterDisplayRow {
  row?: ChapterUpdateRow
  key: string
  heading?: string
  first?: boolean
  last?: boolean
  read?: boolean
}

// A cursor only appends. A new shelf, reading revision, filter or history
// replaces the cursor. Legacy discoveries can still revisit an earlier day
// or repeat the same chapter, including across a page boundary.
export class ChapterUpdateGroups {
  private list?: LibraryChapterUpdateList
  private locale: string = ''
  private zone: string = ''
  private format?: Intl.DateTimeFormat
  private size: number = 0
  private readonly days = new Map<string, ChapterDisplayRow[]>()
  private readonly occurrences = new Map<string, number>()
  private readonly ordered: ChapterDisplayRow[] = []
  private tail?: ChapterDisplayRow[]

  // Rebuilding a deep page after a reading change must also yield. A bulk
  // selection may already have resolved every row before the next scroll.
  /** @throws 本批读取失败时由页面保留原列表及重试位置。 */
  prepare(list: LibraryChapterUpdateList, limit: number, reader: ReaderSessionStore | undefined,
    locale: string, continuing: boolean = false): boolean {
    const ready = list.preparePage(limit)
    // Keep one native formatter for the slices of a page. visiblePage always
    // checks the current time zone again before publishing the new snapshot.
    const retained = continuing && this.list === list && this.locale === locale ? this.format : undefined
    const format = retained ?? new Intl.DateTimeFormat(locale, { year: 'numeric', month: 'long', day: 'numeric' })
    const zone = retained ? this.zone : format.resolvedOptions().timeZone
    this.format = format
    if (this.list !== list || limit < this.size || this.locale !== locale || this.zone !== zone) {
      this.days.clear()
      this.occurrences.clear()
      this.ordered.length = 0
      this.tail = undefined
      this.size = 0
      this.list = list
      this.locale = locale
      this.zone = zone
    }
    const end = list.preparedSize(limit)
    if (this.size === end) return ready
    this.append(list.preparedRows(this.size, Math.min(this.size + 100, end)), format,
      (row: ChapterUpdateRow): boolean | undefined => reader?.isChapterRead(row.comic.id, row.chapterId))
    return ready && this.size === end
  }

  // Hosted lists have their own read flags and paging cursor, but day titles,
  // edges and occurrence keys follow the same rules as local discoveries.
  append(rows: ChapterUpdateRow[], format: Intl.DateTimeFormat,
    isRead: (row: ChapterUpdateRow) => boolean | undefined): void {
    const labels = new Map<number, string>()
    for (const row of rows) {
      let day = labels.get(row.discoveredAt)
      if (day === undefined) {
        day = format.format(new Date(row.discoveredAt))
        labels.set(row.discoveredAt, day)
      }
      // The discovery date and read badge can both change while this is
      // still the same chapter. Legacy duplicate discoveries keep their
      // occurrence suffix across slices and days.
      const read = isRead(row)
      const base = updateRowKey(row)
      const occurrence = this.occurrences.get(base) ?? 0
      this.occurrences.set(base, occurrence + 1)
      const length = this.size + this.days.size
      let group = this.days.get(day)
      if (group === undefined) {
        // The heading stays at its own position when another discovery
        // becomes the first row. It must never travel with the old first row.
        const header: ChapterDisplayRow = { key: 'day:' + day, heading: day }
        group = [header]
        this.days.set(day, group)
        this.tail = group
        if (this.ordered.length === length) this.ordered.push(header)
      } else {
        // Repeat may still display the previous snapshot. Replace only
        // the old tail instead of mutating its rounded edge in place.
        const last = group[group.length - 1]
        const closed: ChapterDisplayRow = { row: last.row, key: last.key, first: last.first, last: false, read: last.read }
        group[group.length - 1] = closed
        if (group === this.tail && this.ordered.length === length) this.ordered[length - 1] = closed
      }
      const item: ChapterDisplayRow = { row, key: base + ':' + occurrence, first: group.length === 1, last: true, read }
      group.push(item)
      if (group === this.tail && this.ordered.length === this.size + this.days.size) this.ordered.push(item)
      this.size++
    }
  }

  rows(): ChapterDisplayRow[] {
    // Only a return to an earlier day invalidates the append order. Repeat
    // must keep its own array until the next page is ready, including on error.
    if (this.ordered.length !== this.size + this.days.size) {
      this.ordered.length = 0
      for (const group of this.days.values()) {
        for (const item of group) this.ordered.push(item)
      }
    }
    return this.ordered.slice()
  }
}
