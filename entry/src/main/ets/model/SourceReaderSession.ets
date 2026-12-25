import { chapterOrderLocalStore } from './ChapterOrderLocalStore'
import { ComicId, ReaderSeriesFormat } from './ComicModels'
import {
  ReaderChapterDescriptor, ReaderChapterOrder, ReaderChapterPolicy, chapterMetadataPending, cloneReaderChapterDescriptor,
  filterChapterMetadata, needsSourceCatalogChronology, readerChapterNavigation,
} from './ReaderChapterSequence'
import type { SourceChapterOrder } from '../sourceRuntime/SourceChapterOrder'

/**
 * A source Reader launch is deliberately not a Library `Comic`.  The request
 * contains only the stable source identity and the chapter list already known
 * by the detail page; page descriptors are resolved fresh for every open.
 */
export interface SourceReaderSessionRequest {
  comicId: ComicId
  sourceId: string
  mangaId: string
  mangaUrl?: string
  title: string
  coverUri?: string
  sourceName?: string
  readingFormat?: ReaderSeriesFormat
  chapterId: string
  chapterIds: string[]
  chapterTitles?: string[]
  chapters?: ReaderChapterDescriptor[]
  chaptersResolved?: boolean
}

/**
 * Persisted alongside Reader progress so a source item can reopen from
 * History without becoming a shelf record.  Do not persist page URLs: source
 * page descriptors can contain short-lived URLs or request headers.
 */
export interface SourceReadHistoryEntry {
  comicId: ComicId
  sourceId: string
  mangaId: string
  mangaUrl?: string
  title: string
  coverUri?: string
  sourceName?: string
  readingFormat?: ReaderSeriesFormat
  chapterId: string
  chapterTitle?: string
}

function normalizedText(value: string | undefined): string | undefined {
  if (value === undefined) {
    return undefined
  }
  const normalized = value.trim()
  return normalized.length > 0 ? normalized : undefined
}

function chapterTitleForRequest(request: SourceReaderSessionRequest): string | undefined {
  const index = request.chapterIds.indexOf(request.chapterId)
  if (index < 0) {
    return undefined
  }
  return normalizedText(request.chapterTitles?.[index])
}

// Detail hands off a detached catalog. The Reader can share that version
// while preparing/committing units and replaces all arrays on refresh.
// History and other callers still snapshot unowned input by default.
export type SourceReaderCatalogMode = 'snapshot' | 'published'

export function cloneSourceReaderSessionRequest(request: SourceReaderSessionRequest,
  catalog: SourceReaderCatalogMode = 'snapshot'): SourceReaderSessionRequest {
  const next: SourceReaderSessionRequest = {
    comicId: request.comicId,
    sourceId: request.sourceId,
    mangaId: request.mangaId,
    title: request.title,
    readingFormat: request.readingFormat,
    chapterId: request.chapterId,
    chapterIds: catalog === 'published' ? request.chapterIds : request.chapterIds.slice(),
    chapters: catalog === 'published' ? request.chapters :
      request.chapters?.map((chapter: ReaderChapterDescriptor): ReaderChapterDescriptor => cloneReaderChapterDescriptor(chapter)),
    chaptersResolved: request.chaptersResolved,
  }
  const mangaUrl = normalizedText(request.mangaUrl)
  if (mangaUrl !== undefined) {
    next.mangaUrl = mangaUrl
  }
  const coverUri = normalizedText(request.coverUri)
  if (coverUri !== undefined) {
    next.coverUri = coverUri
  }
  const sourceName = normalizedText(request.sourceName)
  if (sourceName !== undefined) {
    next.sourceName = sourceName
  }
  if (request.chapterTitles !== undefined) {
    next.chapterTitles = catalog === 'published' ? request.chapterTitles : request.chapterTitles.slice()
  }
  return next
}

export function sourceReaderSessionRequestForChapter(
  request: SourceReaderSessionRequest,
  chapterId: string,
  catalog: SourceReaderCatalogMode = 'snapshot',
): SourceReaderSessionRequest | undefined {
  const normalizedChapterId = chapterId.trim()
  if (normalizedChapterId.length === 0 || !request.chapterIds.includes(normalizedChapterId)) {
    return undefined
  }
  const next = cloneSourceReaderSessionRequest(request, catalog)
  next.chapterId = normalizedChapterId
  return next
}

interface SourceReaderCatalog {
  chapterIds: string[]
  chapterTitles: string[]
  chapterTitle: string
  continuationChapterIds?: string[]
  pending: boolean
}

interface PreparedSourceCatalog {
  policy: ReaderChapterPolicy
  order?: SourceChapterOrder
  confirmedOrder?: ReaderChapterOrder
  catalog: SourceReaderCatalog
}

// openSourceReader owns one immutable request. Its empty-page route and
// later page result can share the calculation, never page URLs or auth.
// A different unit or a refreshed catalog publishes a new request.
const entryCatalogs = new WeakMap<SourceReaderSessionRequest, PreparedSourceCatalog>()

export function publishedSourceReaderCatalog(request: SourceReaderSessionRequest,
  order: SourceChapterOrder | undefined, policy: ReaderChapterPolicy, awaitingPages: boolean,
  confirmedOrder?: ReaderChapterOrder): SourceReaderCatalog {
  const complete = request.chaptersResolved === true && request.chapters !== undefined
  const candidate = complete && request.chapters !== undefined && policy.sort === undefined
    ? (confirmedOrder ?? chapterOrderLocalStore.resolve({ sourceId: request.sourceId, workId: request.comicId,
      chapters: request.chapters, scope: 'complete', sourceOrder: order })) : undefined
  const active = candidate?.sourceId === request.sourceId && candidate?.workId === request.comicId ? candidate : undefined
  const previous = entryCatalogs.get(request)
  if (previous !== undefined) entryCatalogs.delete(request)
  if (previous !== undefined && previous.order === order && previous.confirmedOrder === active &&
    previous.policy.languageFilter === policy.languageFilter && previous.policy.groupFilter === policy.groupFilter &&
    previous.policy.sort?.basis === policy.sort?.basis && previous.policy.sort?.locale === policy.sort?.locale &&
    (policy.sort?.basis !== 'name' || policy.sort.locale !== undefined)) {
    return previous.catalog
  }

  const selected = request.chapterIds.indexOf(request.chapterId)
  const ids = selected >= 0 ? request.chapterIds : request.chapterIds.concat([request.chapterId])
  const title = request.chapterTitles?.[selected >= 0 ? selected : request.chapterIds.length] ?? ''
  // Repeated source IDs historically use the last descriptor but the first
  // selected title. A partial catalog still gets the exact requested entry.
  const metadata = new Map<string, ReaderChapterDescriptor>()
  request.chapters?.forEach((row: ReaderChapterDescriptor): void => { metadata.set(row.id, row) })
  const chapters = ids.map((id: string, index: number): ReaderChapterDescriptor => {
    const row = metadata.get(id)
    if (row !== undefined) return row
    const known = request.chapterTitles?.[index] ?? ''
    return { id, title: id === request.chapterId && !known.trim() ? title : known }
  })
  const current = metadata.get(request.chapterId)
  const navigation = readerChapterNavigation(filterChapterMetadata(chapters, policy, request.chapterId),
    complete ? request.chapterId : undefined, order, policy.sort, active)
  const catalog: SourceReaderCatalog = {
    chapterIds: navigation.chapterIds,
    chapterTitles: navigation.picker.map((chapter: ReaderChapterDescriptor): string => chapter.title),
    chapterTitle: title,
    continuationChapterIds: navigation.continuationChapterIds,
    pending: needsSourceCatalogChronology(current) || chapterMetadataPending(current, policy),
  }
  if (awaitingPages) entryCatalogs.set(request, { policy, order, confirmedOrder: active, catalog })
  return catalog
}

export function sourceReadHistoryEntryFromRequest(
  request: SourceReaderSessionRequest,
): SourceReadHistoryEntry {
  const entry: SourceReadHistoryEntry = {
    comicId: request.comicId,
    sourceId: request.sourceId,
    mangaId: request.mangaId,
    title: request.title,
    readingFormat: request.readingFormat,
    chapterId: request.chapterId,
  }
  const mangaUrl = normalizedText(request.mangaUrl)
  if (mangaUrl !== undefined) {
    entry.mangaUrl = mangaUrl
  }
  const coverUri = normalizedText(request.coverUri)
  if (coverUri !== undefined) {
    entry.coverUri = coverUri
  }
  const sourceName = normalizedText(request.sourceName)
  if (sourceName !== undefined) {
    entry.sourceName = sourceName
  }
  const chapterTitle = chapterTitleForRequest(request)
  if (chapterTitle !== undefined) {
    entry.chapterTitle = chapterTitle
  }
  return entry
}

export function sourceReaderSessionRequestFromHistory(
  entry: SourceReadHistoryEntry,
): SourceReaderSessionRequest | undefined {
  const sourceId = entry.sourceId.trim()
  const mangaId = entry.mangaId.trim()
  const title = entry.title.trim()
  const chapterId = entry.chapterId.trim()
  if (sourceId.length === 0 || mangaId.length === 0 || title.length === 0 || chapterId.length === 0) {
    return undefined
  }
  const request: SourceReaderSessionRequest = {
    comicId: entry.comicId,
    sourceId,
    mangaId,
    title,
    readingFormat: entry.readingFormat,
    chapterId,
    chapterIds: [chapterId],
    chaptersResolved: false,
  }
  const mangaUrl = normalizedText(entry.mangaUrl)
  if (mangaUrl !== undefined) {
    request.mangaUrl = mangaUrl
  }
  const coverUri = normalizedText(entry.coverUri)
  if (coverUri !== undefined) {
    request.coverUri = coverUri
  }
  const sourceName = normalizedText(entry.sourceName)
  if (sourceName !== undefined) {
    request.sourceName = sourceName
  }
  const chapterTitle = normalizedText(entry.chapterTitle)
  if (chapterTitle !== undefined) {
    request.chapterTitles = [chapterTitle]
  }
  return request
}

export function mergeSourceReaderResumeRequest(
  latest: SourceReaderSessionRequest,
  fallback?: SourceReaderSessionRequest,
): SourceReaderSessionRequest {
  const merged = cloneSourceReaderSessionRequest(latest)
  if (fallback === undefined) {
    return merged
  }
  if (merged.mangaUrl === undefined && fallback.mangaUrl !== undefined) merged.mangaUrl = fallback.mangaUrl
  if (merged.coverUri === undefined && fallback.coverUri !== undefined) merged.coverUri = fallback.coverUri
  if (merged.sourceName === undefined && fallback.sourceName !== undefined) merged.sourceName = fallback.sourceName
  if (merged.readingFormat === undefined && fallback.readingFormat !== undefined) merged.readingFormat = fallback.readingFormat
  if (merged.chapterId === fallback.chapterId && fallback.chapterIds?.includes(merged.chapterId) &&
    fallback.chapterIds.length >= merged.chapterIds.length) {
    merged.chapterIds = fallback.chapterIds.slice()
    merged.chapterTitles = fallback.chapterTitles?.slice()
    if (fallback.chaptersResolved && fallback.chapters !== undefined) {
      merged.chapters = fallback.chapters.slice()
      merged.chaptersResolved = true
    }
  }
  return merged
}
