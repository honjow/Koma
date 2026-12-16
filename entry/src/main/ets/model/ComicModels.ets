import { SourceTextOverlay } from './SourceTextOverlay'
import { SourceRequiredImageDecode } from './SourceRequiredImageDecode'
import { SourceTextPage, SourceTextPageRequest } from './SourceTextPageDescriptor'
import { LocalLibraryStoredMetadata } from './LocalLibraryMetadataService'
import { ComicUpdateSchedule } from './ComicReleaseSchedule'

export type ComicId = string
export type ChapterId = string
export type PageId = string

// Transient indexes only. The length keeps arbitrary pairs unambiguous
// without serializing a JSON array for every chapter. Never persist this key.
export function chapterStateKey(comicId: ComicId, chapterId: ChapterId): string {
  return `${comicId.length}:${comicId}${chapterId}`
}

// Published catalogs replace their arrays when the order changes. Remember
// one first match per live array and re-read that row for current metadata.
export function findObservedChapter<T>(
  chapters: T[], chapterId: ChapterId, slots: WeakMap<T[], number>, idOf: (row: T) => ChapterId,
): T | undefined {
  const last = slots.get(chapters)
  if (last !== undefined && last < chapters.length && idOf(chapters[last]) === chapterId) return chapters[last]
  const slot = chapters.findIndex((row: T): boolean => idOf(row) === chapterId)
  if (slot < 0) return undefined
  slots.set(chapters, slot)
  return chapters[slot]
}

export enum LibraryItemKind {
  LOCAL_COMIC = 'local_comic',
}

export enum ComicSourceKind {
  LOCAL_ARCHIVE = 'local_archive',
  LOCAL_FOLDER = 'local_folder',
  PRIVATE_LIBRARY = 'private_library',
  KOMGA_REMOTE = 'komga_remote',
  KAVITA_REMOTE = 'kavita_remote',
  SUWAYOMI_REMOTE = 'suwayomi_remote',
  OPDS_REMOTE = 'opds_remote',
  WEBDAV_REMOTE = 'webdav_remote',
}

export enum ReadingDirection {
  LEFT_TO_RIGHT = 'left_to_right',
  RIGHT_TO_LEFT = 'right_to_left',
  WEBTOON = 'webtoon',
}

export type ReaderSeriesFormat = 'manga' | 'webtoon'

/** Format tags describe the work, independently of the source or translation language. */
export function readerFormatFromTags(tags?: string[]): ReaderSeriesFormat | undefined {
  const labels = tags?.map((tag: string): string => tag.trim().toLowerCase().replace(/[\s_-]+/g, ' ')) ?? []
  if (labels.some((tag: string): boolean => ['webtoon', 'long strip', '条漫', '條漫', '縦読み', 'タテ読み', '웹툰'].includes(tag))) {
    return 'webtoon'
  }
  return labels.some((tag: string): boolean => ['manga', '日漫', '日本漫画', '日本漫畫'].includes(tag)) ? 'manga' : undefined
}

export interface Page {
  id: PageId
  comicId: ComicId
  chapterId: ChapterId
  index: number
  fileName: string
  uri: string
  sortKey: string
  width?: number
  height?: number
  byteSize?: number
  /** Rebuildable public source text; the cached PNG is never the sole copy. */
  sourceText?: SourceTextPage
  sourceTextRequest?: SourceTextPageRequest
  sourceTextOverlay?: SourceTextOverlay
  /** Required source decode is separate from optional image processing rules. */
  requiredImageDecode?: SourceRequiredImageDecode
}

export interface Chapter {
  id: ChapterId
  comicId: ComicId
  title: string
  index: number
  chapterNumber?: number
  volumeNumber?: string
  readingOrder?: number
  readingGroup?: string
  readingVariantGroup?: string
  readingVariantSequence?: string
  continuationEligible?: boolean
  scanlator?: string
  language?: string
  dateUpload?: number
  sourcePath: string
  sortKey: string
  pages: Page[]
  /** Source settings snapshot used for this page plan; absent legacy plans use empty settings. */
  sourceSettingsFingerprint?: string
  pageCount: number
  createdAt: number
  updatedAt: number
}

/** Folder scans identify archive chapters before indexing their pages. Keep this
 * extension set aligned with the formats accepted by ImageSortUtils. */
export function isDeferredFolderArchiveChapter(chapter: Chapter): boolean {
  return isDeferredFolderArchive(chapter.pageCount, chapter.sourcePath)
}

export function isDeferredFolderArchive(pageCount: number, path: string): boolean {
  return pageCount === 0 && /\.(?:cbz|zip|rar|cbr|7z|cb7|tar|cbt|epub|pdf)$/i.test(path)
}

export interface LocalImportOrigin {
  kind: 'archive' | 'images'
  sourceUris: string[]
  /** Absent for every managed copy, including existing imports. A picker URI
   * alone has always been recorded for deduplication and grants no access. */
  linkedArchiveHash?: string
  linkedArchiveVersion?: string
  /** Revision of the EPUB reading-order projection, independent of the original file. */
  epubOrderRevision?: number
}

export function isLinkedArchive(comic: Comic | undefined): boolean {
  return comic?.sourceKind === ComicSourceKind.LOCAL_ARCHIVE && comic.localImportOrigin?.kind === 'archive' &&
    comic.localImportOrigin.linkedArchiveHash !== undefined
}

export function copyLocalImportOrigin(origin: LocalImportOrigin): LocalImportOrigin {
  if ((origin.kind !== 'archive' && origin.kind !== 'images') ||
    !Array.isArray(origin.sourceUris) || origin.sourceUris.length === 0 ||
    origin.sourceUris.some((uri: string): boolean => typeof uri !== 'string' || uri.length === 0) ||
    (origin.kind === 'archive' && origin.sourceUris.length !== 1)) {
    throw new Error('Invalid local import origin')
  }
  const copy: LocalImportOrigin = { kind: origin.kind, sourceUris: origin.sourceUris.slice() }
  if (origin.linkedArchiveHash !== undefined) {
    if (origin.kind !== 'archive' || !/^[a-f0-9]{64}$/.test(origin.linkedArchiveHash)) {
      throw new Error('Invalid linked archive identity')
    }
    copy.linkedArchiveHash = origin.linkedArchiveHash
    copy.linkedArchiveVersion = origin.linkedArchiveVersion
  }
  if (origin.epubOrderRevision !== undefined) copy.epubOrderRevision = origin.epubOrderRevision
  return copy
}

/** Collected source detail, owned by the library alongside its chapter table.
 * No page URLs, source settings or session credentials belong in this snapshot.
 */
export interface SourceMangaMetadata {
  /** Public fallback identity survives uninstall and portable backup restore. */
  sourceName?: string
  contentRating?: string
  artist?: string
  status?: string
  tags?: string[]
  webUrl?: string
  excludedChapterIds?: string[]
  settingsFingerprint?: string
  /** Ordered, complete chapter identities; available before this device fetches pages. */
  sharedChapterIds?: string[]
  chapterCatalogUpdatedAt?: number
}

export function copySourceMangaMetadata(value: SourceMangaMetadata): SourceMangaMetadata {
  return {
    sourceName: value.sourceName,
    contentRating: value.contentRating,
    artist: value.artist,
    status: value.status,
    tags: value.tags?.slice(),
    webUrl: value.webUrl,
    excludedChapterIds: value.excludedChapterIds?.slice(),
    settingsFingerprint: value.settingsFingerprint,
    sharedChapterIds: value.sharedChapterIds?.slice(),
    chapterCatalogUpdatedAt: value.chapterCatalogUpdatedAt,
  }
}

export function setCompleteSourceChapterCatalog(comic: Comic, ids: string[], observedAt: number): boolean {
  const distinct = Array.from(new Set<string>(ids))
  const old = comic.sourceMetadata?.sharedChapterIds
  if (old !== undefined && old.length === distinct.length && old.every((id: string, index: number): boolean => id === distinct[index])) {
    if (comic.chapterCount === distinct.length) return false
    // A cloud favorite can already have this catalog while its local summary
    // still has the placeholder count. Repair the summary without re-dating the catalog.
    comic.chapterCount = distinct.length
    return true
  }
  comic.sourceMetadata = comic.sourceMetadata ?? {}
  comic.sourceMetadata.sharedChapterIds = distinct
  comic.sourceMetadata.chapterCatalogUpdatedAt = observedAt
  comic.chapterCount = distinct.length
  return true
}

export interface LibraryTitle {
  id: ComicId
  title: string
  sortTitle: string
  createdAt: number
}

export interface Comic extends LibraryTitle {
  subtitle?: string
  author?: string
  categoryIds?: string[]
  sourceKind: ComicSourceKind
  sourcePath: string
  sourceRuntimeId?: string
  remoteServerId?: string
  remoteResourceId?: string
  coverUri?: string
  personalNotes?: string
  customCoverUri?: string
  sourceCoverUri?: string
  enhancedCoverUri?: string
  enhancedCoverModel?: string
  updateSchedule?: ComicUpdateSchedule
  localMetadata?: LocalLibraryStoredMetadata
  localImportOrigin?: LocalImportOrigin
  sourceMetadata?: SourceMangaMetadata
  preferredDirection: ReadingDirection
  /** Runtime shelf summary. The catalog is fetched by work or chapter ID. */
  chapterCatalogDeferred?: boolean
  chapters: Chapter[]
  chapterCount: number
  pageCount: number
  updatedAt: number
  lastImportedAt: number
}

/** User choices survive source refreshes and category/metadata projections. */
export function copyComicPersonalFields(source: Comic, target: Comic): void {
  target.personalNotes = source.personalNotes
  target.customCoverUri = source.customCoverUri
  target.sourceCoverUri = source.sourceCoverUri
  if (source.customCoverUri) target.coverUri = source.customCoverUri
  // #362: enhancement is derived from the effective base image, not a
  // source-independent user cover. Retain it only while that base survives.
  const sameBase = source.coverUri === target.coverUri
  target.enhancedCoverUri = sameBase ? source.enhancedCoverUri : undefined
  target.enhancedCoverModel = sameBase ? source.enhancedCoverModel : undefined
}

/** Display-only override. Source requests, downloads and sync still read the base cover. */
export function comicDisplayCover(comic: Comic): string | undefined {
  return comic.enhancedCoverUri ?? comic.coverUri
}

export function assignComicSourceCover(comic: Comic, coverUri: string): void {
  if (!comic.customCoverUri && comic.coverUri !== coverUri &&
    (comic.enhancedCoverUri !== undefined || comic.enhancedCoverModel !== undefined)) {
    comic.enhancedCoverUri = undefined
    comic.enhancedCoverModel = undefined
  }
  if (comic.customCoverUri) { comic.sourceCoverUri = coverUri; comic.coverUri = comic.customCoverUri }
  else comic.coverUri = coverUri
}

export function copyComicUpdateSchedule(source: Comic, target: Comic): void {
  target.updateSchedule = source.updateSchedule === undefined ? undefined : {
    intervalDays: source.updateSchedule.intervalDays, nextCheckAt: source.updateSchedule.nextCheckAt,
  }
}

export function copyChapter(chapter: Chapter, copyPageArray: boolean = false): Chapter {
  return {
    id: chapter.id,
    comicId: chapter.comicId,
    title: chapter.title,
    index: chapter.index,
    chapterNumber: chapter.chapterNumber,
    volumeNumber: chapter.volumeNumber,
    readingOrder: chapter.readingOrder,
    readingGroup: chapter.readingGroup,
    readingVariantGroup: chapter.readingVariantGroup,
    readingVariantSequence: chapter.readingVariantSequence,
    continuationEligible: chapter.continuationEligible,
    scanlator: chapter.scanlator,
    language: chapter.language,
    dateUpload: chapter.dateUpload,
    sourcePath: chapter.sourcePath,
    sortKey: chapter.sortKey,
    pages: copyPageArray ? chapter.pages.slice() : chapter.pages,
    sourceSettingsFingerprint: chapter.sourceSettingsFingerprint,
    pageCount: chapter.pageCount,
    createdAt: chapter.createdAt,
    updatedAt: chapter.updatedAt,
  }
}

export function copyComicShell(
  comic: Comic,
  chapterMode: 'reuse' | 'shallow' | 'clone_chapters' = 'reuse'
): Comic {
  const localMeta: LocalLibraryStoredMetadata | undefined = comic.localMetadata === undefined ? undefined : {
    titleOverride: comic.localMetadata.titleOverride,
    authors: comic.localMetadata.authors?.slice(),
    status: comic.localMetadata.status,
    coverOverridePath: comic.localMetadata.coverOverridePath,
  }
  const next: Comic = {
    id: comic.id,
    title: comic.title,
    subtitle: comic.subtitle,
    author: comic.author,
    categoryIds: comic.categoryIds?.slice(),
    sourceKind: comic.sourceKind,
    sourcePath: comic.sourcePath,
    sourceRuntimeId: comic.sourceRuntimeId,
    remoteServerId: comic.remoteServerId,
    remoteResourceId: comic.remoteResourceId,
    coverUri: comic.coverUri,
    personalNotes: comic.personalNotes,
    customCoverUri: comic.customCoverUri,
    sourceCoverUri: comic.sourceCoverUri,
    enhancedCoverUri: comic.enhancedCoverUri,
    enhancedCoverModel: comic.enhancedCoverModel,
    localMetadata: localMeta,
    localImportOrigin: comic.localImportOrigin === undefined ? undefined : copyLocalImportOrigin(comic.localImportOrigin),
    sourceMetadata: comic.sourceMetadata === undefined ? undefined : copySourceMangaMetadata(comic.sourceMetadata),
    sortTitle: comic.sortTitle,
    preferredDirection: comic.preferredDirection,
    chapterCatalogDeferred: comic.chapterCatalogDeferred,
    chapters: chapterMode === 'reuse' ? comic.chapters :
      chapterMode === 'shallow' ? comic.chapters.slice() :
        comic.chapters.map((chapter: Chapter): Chapter => copyChapter(chapter, false)),
    chapterCount: comic.chapterCount,
    pageCount: comic.pageCount,
    createdAt: comic.createdAt,
    updatedAt: comic.updatedAt,
    lastImportedAt: comic.lastImportedAt,
  }
  copyComicUpdateSchedule(comic, next)
  return next
}

export function sameComicIdentity(baseline: Comic, current: Comic): boolean {
  return baseline.id === current.id && baseline.createdAt === current.createdAt &&
    baseline.sourceKind === current.sourceKind && baseline.sourcePath === current.sourcePath &&
    baseline.sourceRuntimeId === current.sourceRuntimeId && baseline.remoteServerId === current.remoteServerId &&
    baseline.remoteResourceId === current.remoteResourceId
}

export const LIBRARY_CATEGORY_FAVORITE_ID: string = 'favorite'
export const LIBRARY_CATEGORY_READ_LATER_ID: string = 'read_later'
export const CUSTOM_LIBRARY_CATEGORY_ID_PREFIX: string = 'custom_'
export const LIBRARY_CATEGORY_NAME_MAX_LENGTH: number = 40

export interface LibraryCategoryDefinition {
  id: string
  name: string
  sortOrder?: number
  createdAt?: number
  updatedAt?: number
  builtIn?: boolean
}

// These identifiers survive old library files, backup rules and WebDAV membership keys.
export interface LegacyLibraryCategory {
  id: string
  nameKey: string
}

export const LEGACY_LIBRARY_CATEGORIES: LegacyLibraryCategory[] = [
  { id: LIBRARY_CATEGORY_FAVORITE_ID, nameKey: 'library_category_favorite' },
  { id: LIBRARY_CATEGORY_READ_LATER_ID, nameKey: 'library_category_read_later' },
]

// A fixed shelf view for works without any category membership.
export const LIBRARY_UNCATEGORIZED_ID: string = 'uncategorized'

export interface CustomLibraryCategory {
  id: string
  name: string
  sortOrder: number
  createdAt: number
  updatedAt: number
  // Undefined means an older or never-private category. False is an explicit change.
  isPrivate?: boolean
}

export function normalizeLibraryCategoryName(name: string): string {
  return name.trim().replace(/\s+/g, ' ')
}

// Most shelf labels need no casing. Avoid resolving the system locale for
// each one, but keep locale-sensitive keys (including dotted I) for cased input.
function libraryLowerCase(value: string): string {
  return value.toLowerCase() === value ? value : value.toLocaleLowerCase()
}

export function libraryCategoryNameKey(name: string): string {
  return libraryLowerCase(normalizeLibraryCategoryName(name))
}

export function isManualLibraryCategoryId(categoryId: string): boolean {
  return /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(categoryId) ||
    categoryId.startsWith(CUSTOM_LIBRARY_CATEGORY_ID_PREFIX) ||
    categoryId === LIBRARY_CATEGORY_FAVORITE_ID || categoryId === LIBRARY_CATEGORY_READ_LATER_ID
}

export interface ReadingProgress {
  comicId: ComicId
  chapterId: ChapterId
  pageId?: PageId
  pageIndex: number
  totalPages: number
  progressRatio: number
  completed: boolean
  updatedAt: number
  /**
   * Double-page pairing is a reading-position concern in NextE, not a global
   * preference.  Keep it optional so older progress files and remote records
   * remain readable while a chapter-specific value can be restored locally.
   */
  columnMode?: 'odd_left' | 'even_left'
}

export interface LibraryItem {
  id: string
  kind: LibraryItemKind
  comicId: ComicId
  title: string
  coverUri?: string
  sourceRuntimeId?: string
  sourceImageId?: string
  sourceKind: ComicSourceKind
  remoteServerId?: string
  sourcePath: string
  chapterCount: number
  pageCount: number
  addedAt: number
  updatedAt: number
  lastReadAt?: number
  progress?: ReadingProgress
}

export function normalizeSortKey(value: string): string {
  return libraryLowerCase(value.trim())
}

/** A filename with a blank stem is still a valid local book. */
export function localImportTitle(title: string, path: string): string {
  if (title.trim().length > 0) return title
  const fileName = path.replace(/\\/g, '/').split('/').pop() ?? ''
  let decodedName = fileName
  if (path.startsWith('file://')) {
    try { decodedName = decodeURIComponent(fileName) } catch (_error) {}
  }
  return decodedName.trim() || 'Untitled'
}

/** Only derive a display/search fallback. Stored metadata and the editable
 * title keep their original values, including for already imported books. */
export function comicDisplayAuthor(comic: Comic): string | undefined {
  if (comic.author?.trim()) return comic.author
  if (comic.sourceKind !== ComicSourceKind.LOCAL_ARCHIVE && comic.sourceKind !== ComicSourceKind.LOCAL_FOLDER) {
    return undefined
  }
  if (comic.localImportOrigin?.kind === 'images') return undefined
  const originalPath = comic.localImportOrigin?.sourceUris[0] ?? comic.sourcePath
  const fileName = localImportTitle('', originalPath)
  if (/[\u0000-\u001f\u007f-\u009f\ufffd]/.test(fileName)) return undefined
  const credit = fileName.match(/^[\[［]([^\[\]［］]+)[\]］]\s*[^.\s]/)?.[1].trim()
  if (!credit) return undefined
  const namedAuthor = credit.match(/^[^()（）]+[（(]([^()（）]+)[）)]$/)?.[1].trim()
  if (/[()（）]/.test(credit)) return namedAuthor || undefined
  return credit
}

export function normalizeCategoryIds(categoryIds?: string[]): string[] {
  if (categoryIds === undefined) {
    return []
  }
  const nextIds: string[] = []
  categoryIds.forEach((categoryId: string) => {
    const normalized = categoryId.trim()
    if (normalized.length > 0 && !nextIds.includes(normalized)) {
      nextIds.push(normalized)
    }
  })
  return nextIds
}

export function withComicCategoryIds(comic: Comic, categoryIds?: string[]): Comic {
  const normalizedCategoryIds = normalizeCategoryIds(categoryIds)
  const nextComic: Comic = {
    id: comic.id,
    title: comic.title,
    sourceKind: comic.sourceKind,
    sourcePath: comic.sourcePath,
    sortTitle: comic.sortTitle,
    preferredDirection: comic.preferredDirection,
    chapterCatalogDeferred: comic.chapterCatalogDeferred,
    chapters: comic.chapters,
    chapterCount: comic.chapterCount,
    pageCount: comic.pageCount,
    createdAt: comic.createdAt,
    updatedAt: Date.now(),
    lastImportedAt: comic.lastImportedAt,
  }
  if (comic.subtitle !== undefined) {
    nextComic.subtitle = comic.subtitle
  }
  if (comic.author !== undefined) {
    nextComic.author = comic.author
  }
  if (comic.sourceRuntimeId !== undefined) {
    nextComic.sourceRuntimeId = comic.sourceRuntimeId
  }
  if (comic.remoteServerId !== undefined) {
    nextComic.remoteServerId = comic.remoteServerId
  }
  if (comic.remoteResourceId !== undefined) {
    nextComic.remoteResourceId = comic.remoteResourceId
  }
  if (comic.coverUri !== undefined) {
    nextComic.coverUri = comic.coverUri
  }
  if (comic.localImportOrigin !== undefined) {
    nextComic.localImportOrigin = copyLocalImportOrigin(comic.localImportOrigin)
  }
  if (comic.localMetadata !== undefined) {
    nextComic.localMetadata = comic.localMetadata
  }
  if (comic.sourceMetadata !== undefined) {
    nextComic.sourceMetadata = copySourceMangaMetadata(comic.sourceMetadata)
  }
  if (normalizedCategoryIds.length > 0) {
    nextComic.categoryIds = normalizedCategoryIds
  } else {
    nextComic.categoryIds = undefined
  }
  copyComicPersonalFields(comic, nextComic)
  copyComicUpdateSchedule(comic, nextComic)
  return nextComic
}

export function withComicAddedCategoryId(comic: Comic, categoryId: string): Comic {
  const categoryIds = normalizeCategoryIds(comic.categoryIds)
  const normalizedCategoryId = categoryId.trim()
  if (normalizedCategoryId.length === 0 || categoryIds.includes(normalizedCategoryId)) {
    return withComicCategoryIds(comic, categoryIds)
  }
  categoryIds.push(normalizedCategoryId)
  return withComicCategoryIds(comic, categoryIds)
}

export function withComicRemovedCategoryId(comic: Comic, categoryId: string): Comic {
  const normalizedCategoryId = categoryId.trim()
  const categoryIds = normalizeCategoryIds(comic.categoryIds).filter((item: string): boolean => {
    return item !== normalizedCategoryId
  })
  return withComicCategoryIds(comic, categoryIds)
}

export function clampPageIndex(pageIndex: number, totalPages: number): number {
  if (totalPages <= 0) {
    return 0
  }
  if (pageIndex < 0) {
    return 0
  }
  if (pageIndex >= totalPages) {
    return totalPages - 1
  }
  return Math.floor(pageIndex)
}

export function calculateProgressRatio(pageIndex: number, totalPages: number): number {
  if (totalPages <= 0) {
    return 0
  }
  return (clampPageIndex(pageIndex, totalPages) + 1) / totalPages
}

export function createReadingProgress(comicId: ComicId, chapterId: ChapterId, totalPages: number): ReadingProgress {
  const now = Date.now()
  return {
    comicId,
    chapterId,
    pageIndex: 0,
    totalPages,
    progressRatio: totalPages > 0 ? 1 / totalPages : 0,
    completed: totalPages === 0,
    updatedAt: now,
  }
}

export function updateReadingProgress(
  previous: ReadingProgress,
  pageIndex: number,
  pageId?: PageId,
  totalPages?: number
): ReadingProgress {
  const resolvedTotalPages = totalPages === undefined ? previous.totalPages : totalPages
  const resolvedPageIndex = clampPageIndex(pageIndex, resolvedTotalPages)
  return {
    comicId: previous.comicId,
    chapterId: previous.chapterId,
    pageId,
    pageIndex: resolvedPageIndex,
    totalPages: resolvedTotalPages,
    progressRatio: calculateProgressRatio(resolvedPageIndex, resolvedTotalPages),
    completed: resolvedTotalPages <= 0 || resolvedPageIndex >= resolvedTotalPages - 1,
    updatedAt: Date.now(),
    columnMode: previous.columnMode,
  }
}

export function readingProgressPageIndex(
  progress: ReadingProgress,
  totalPages: number,
  pageIds?: PageId[],
): number {
  const fallback = clampPageIndex(progress.pageIndex, totalPages)
  if (progress.pageId === undefined || pageIds === undefined || pageIds[fallback] === progress.pageId) {
    return fallback
  }
  const pageIndex = pageIds.indexOf(progress.pageId)
  return pageIndex >= 0 && pageIndex < totalPages ? pageIndex : fallback
}

// Local imports can lose a chapter on reimport. A folder can also change
// page order without changing the saved chapter ID.
export function needsStoredProgressLookup(comic: Comic): boolean {
  return comic.chapterCatalogDeferred === true &&
    (comic.localImportOrigin !== undefined || comic.sourceKind === ComicSourceKind.LOCAL_FOLDER)
}

export function needsCurrentPageOrder(comic: Comic): boolean {
  return comic.sourceKind === ComicSourceKind.LOCAL_FOLDER ||
    (comic.sourceKind === ComicSourceKind.LOCAL_ARCHIVE && comic.localImportOrigin?.epubOrderRevision === 1)
}

export function currentComicReadingProgress(comic: Comic, progress?: ReadingProgress,
  catalog?: Chapter[]): ReadingProgress | undefined {
  // The shelf supplies progress normalized against the saved chapter when
  // necessary. Its work summary represents an unread catalog, not an empty one.
  if (comic.chapterCatalogDeferred === true && catalog === undefined) return progress
  const chapters = catalog ?? comic.chapters
  if (comic.localImportOrigin !== undefined && progress !== undefined &&
    !chapters.some((chapter: Chapter): boolean => chapter.id === progress.chapterId)) {
    return undefined
  }
  if (progress === undefined || !needsCurrentPageOrder(comic)) return progress
  const chapter = chapters.find((item: Chapter): boolean => item.id === progress.chapterId)
  if (chapter === undefined) {
    return progress
  }
  // A folder archive is indexed when opened; an empty scan is not a zero-page
  // update and must not erase the reader's saved page or completion state.
  if (chapter.pages.length === 0 && isDeferredFolderArchiveChapter(chapter)) return progress
  const totalPages = chapter.pages.length
  let match = -1
  if (progress.pageId !== undefined) {
    const preferred = clampPageIndex(progress.pageIndex, totalPages)
    match = chapter.pages[preferred]?.id === progress.pageId ? preferred :
      chapter.pages.findIndex((page: Page): boolean => page.id === progress.pageId)
  }
  return readingProgressInPageOrder(progress, totalPages, match)
}

// Both the live catalog and the stored projection keep the saved slot if its
// ID still matches, otherwise the first occurrence, then the clamped index.
export function readingProgressInPageOrder(progress: ReadingProgress, totalPages: number, match: number): ReadingProgress {
  if (totalPages === progress.totalPages &&
    (progress.pageId === undefined || (match >= 0 && match === progress.pageIndex))) return progress
  const pageIndex = match >= 0 && match < totalPages ? match : clampPageIndex(progress.pageIndex, totalPages)
  return {
    comicId: progress.comicId,
    chapterId: progress.chapterId,
    pageId: progress.pageId,
    pageIndex,
    totalPages,
    progressRatio: calculateProgressRatio(pageIndex, totalPages),
    completed: progress.completed,
    updatedAt: progress.updatedAt,
    columnMode: progress.columnMode,
  }
}

export function comicToLibraryItem(comic: Comic, progress?: ReadingProgress): LibraryItem {
  return {
    id: comic.id,
    kind: LibraryItemKind.LOCAL_COMIC,
    comicId: comic.id,
    title: comic.title,
    coverUri: comicDisplayCover(comic),
    sourceRuntimeId: comic.sourceRuntimeId,
    sourceImageId: comic.remoteResourceId ?? comic.id,
    sourceKind: comic.sourceKind,
    remoteServerId: comic.remoteServerId,
    sourcePath: comic.sourcePath,
    chapterCount: comic.chapterCount,
    pageCount: comic.pageCount,
    addedAt: comic.createdAt,
    updatedAt: comic.updatedAt,
    lastReadAt: progress === undefined ? undefined : progress.updatedAt,
    progress: currentComicReadingProgress(comic, progress),
  }
}

export interface ComicCoverInfo {
  id: ComicId
  title: string
  subtitle: string
  unreadChapterCount?: number
  coverColor: string
  accentColor: string
  pageCount?: number
  coverUri?: string
  sourceRuntimeId?: string
  sourceImageId?: string
  sourceMangaUrl?: string
  sourceKind?: ComicSourceKind
  remoteServerId?: string
  categoryLabels?: string[]
}

export function serializeComic(comic: Comic): string {
  return JSON.stringify(comic)
}

export function deserializeComic(payload: string): Comic {
  const comic = JSON.parse(payload) as Comic
  const categoryIds = normalizeCategoryIds(comic.categoryIds)
  if (categoryIds.length > 0) {
    comic.categoryIds = categoryIds
  } else {
    comic.categoryIds = undefined
  }
  return comic
}

export function serializeReadingProgress(progress: ReadingProgress): string {
  return JSON.stringify(progress)
}

export function deserializeReadingProgress(payload: string): ReadingProgress {
  return JSON.parse(payload) as ReadingProgress
}
