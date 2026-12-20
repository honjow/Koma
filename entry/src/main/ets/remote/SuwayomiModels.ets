import { Chapter, Comic, ComicSourceKind, copyChapter, copyComicPersonalFields, copyComicShell, Page, ReadingDirection,
  setCompleteSourceChapterCatalog } from '../model/ComicModels'
import { privateLibraryHttpUrl, privateLibraryOrigin, PrivateLibraryRequestError } from './PrivateLibraryRequest'

export type SuwayomiAuth = 'none' | 'basic' | 'login' | 'simple'
export interface SuwayomiServer {
  id: string
  baseUrl: string
  authKind: SuwayomiAuth
  credentialRef?: string
  accountKey?: string
}
export interface SuwayomiCredential {
  credentialRef: string
  serverId: string
  baseUrl: string
  authKind: SuwayomiAuth
  username: string
  password: string
}
export interface SuwayomiRecord {
  server: SuwayomiServer
  credential?: SuwayomiCredential
}

export interface SuwayomiCategory {
  id: number
  name: string
  isDefaultCategory: boolean
  order?: number
  mangas?: SuwayomiCount
}
export interface SuwayomiCount { totalCount: number }
// Suwayomi's Local source files already live under the server's local
// directory. Its downloader immediately discards this source's jobs. Never
// confuse those originals with deletable downloads or the phone's CBZs.
export const SUWAYOMI_LOCAL_SOURCE_ID: string = '0'

export interface SuwayomiManga {
  sourceId?: string
  source?: SuwayomiSource
  // Extension-provided public work page. Keep this on the session frame only.
  realUrl?: string | null
  id: number
  title: string
  inLibrary: boolean
  author?: string
  artist?: string
  description?: string
  genre?: string[]
  thumbnailUrl?: string
  status?: string
  categories?: SuwayomiNodes<SuwayomiCategory>
  chapters?: SuwayomiCount
}
// Shelf summaries are not complete catalogues. A missing lastReadChapter or
// source is legal after a server-side purge or removal of an extension.
export interface SuwayomiShelfPosition {
  id: number
  name: string
  lastPageRead: number
  pageCount: number
  lastReadAt: string
  isRead: boolean
}
export interface SuwayomiShelfDate {
  uploadDate?: string
  fetchedAt?: string
}
export interface SuwayomiShelfWork extends SuwayomiManga {
  sourceId: string
  inLibraryAt: string
  chapters: SuwayomiCount
  downloadCount: number
  unreadCount: number
  latestUploadedChapter?: SuwayomiShelfDate
  latestFetchedChapter?: SuwayomiShelfDate
  lastReadChapter?: SuwayomiShelfPosition
}
export interface SuwayomiShelfBatch extends SuwayomiNodes<SuwayomiShelfWork> {
  totalCount: number
}
export interface SuwayomiChapter {
  id: number
  mangaId: number
  name: string
  sourceOrder: number
  chapterNumber: number
  scanlator?: string
  uploadDate: string
  pageCount: number
  lastPageRead: number
  lastReadAt: string
  isRead: boolean
  isBookmarked: boolean
  isDownloaded: boolean
}
export interface SuwayomiChapterPatch {
  isRead?: boolean
  isBookmarked?: boolean
  lastPageRead?: number
}
export interface SuwayomiDetails {
  manga: SuwayomiManga
  chapters: SuwayomiChapter[]
}
export interface SuwayomiPagePlan {
  chapter: SuwayomiChapter
  pages: string[]
}
export interface SuwayomiNodes<T> {
  nodes: T[]
  pageInfo?: SuwayomiPageInfo
}
export interface SuwayomiPageInfo {
  hasNextPage: boolean
}
export interface SuwayomiResults {
  mangas: SuwayomiManga[]
  hasNextPage: boolean
}
export type SuwayomiListing = 'SEARCH' | 'POPULAR' | 'LATEST'
export interface SuwayomiSource {
  // GraphQL LongString values can exceed Number.MAX_SAFE_INTEGER.
  id: string
  name: string
  lang: string
  iconUrl: string
  contentWarning: string
  supportsLatest: boolean
  filters?: SuwayomiFilter[]
}
export interface SuwayomiSort {
  index: number
  ascending: boolean
}
export type SuwayomiTriState = 'IGNORE' | 'INCLUDE' | 'EXCLUDE'
export interface SuwayomiFilter {
  __typename: string
  name: string
  values?: string[]
  filters?: SuwayomiFilter[]
  text?: string
  check?: boolean
  tri?: SuwayomiTriState
  selected?: number
  sort?: SuwayomiSort
}
export interface SuwayomiFilterChange {
  position: number
  textState?: string
  checkBoxState?: boolean
  triState?: SuwayomiTriState
  selectState?: number
  sortState?: SuwayomiSort
  groupChange?: SuwayomiFilterChange
}
// Suwayomi resolves a legacy index.min.json to repo.json when the
// repository supplies that descriptor. Protobuf indices and signed query
// strings are separate identities. A common origin alone is never enough.
export function suwayomiStoreKey(url: string): string {
  const legacy = '/index.min.json'
  return url.endsWith(legacy) ? url.slice(0, -legacy.length) + '/repo.json' : url
}

export function sameSuwayomiStore(left: string, right: string): boolean {
  return suwayomiStoreKey(left) === suwayomiStoreKey(right)
}

export interface SuwayomiExtensionStore {
  indexUrl: string
  extensionListUrl?: string
  isLegacy?: boolean
  name: string
}

export interface SuwayomiExtension {
  pkgName: string
  name: string
  lang: string
  iconUrl: string
  contentWarning: string
  isInstalled: boolean
  hasUpdate: boolean
  isObsolete: boolean
  versionName: string
  versionCodeLong: string
  storeIndexUrl?: string
  source?: SuwayomiNodes<SuwayomiSource>
  extensionStore?: SuwayomiExtensionStore
}
export type SuwayomiExtensionAction = 'install' | 'update' | 'uninstall'

// A withdrawn offer can leave hasUpdate set on the installed package
// (Suwayomi 2.4.2373). Keep the installed source and its uninstall action.
export function suwayomiUpdateAvailable(entry: SuwayomiExtension): boolean {
  return entry.isInstalled && entry.hasUpdate && !entry.isObsolete
}

export interface SuwayomiDownload {
  position: number
  state: string
  progress: number
  tries: number
  chapter: SuwayomiDownloadChapter
  manga: SuwayomiDownloadManga
}
export interface SuwayomiDownloadChapter {
  id: number
  name: string
}
interface SuwayomiReleaseSource { name: string }
export interface SuwayomiDownloadManga {
  source?: SuwayomiReleaseSource
  id: number
  title: string
}
export interface SuwayomiQueue {
  state: string
  queue: SuwayomiDownload[]
}
export interface SuwayomiCompletedPage {
  rows: SuwayomiDownload[]
  before?: number
}
export interface SuwayomiRelease {
  id: number
  name: string
  fetchedAt: string
  isRead: boolean
  manga: SuwayomiDownloadManga
}
export interface SuwayomiReleasePage extends SuwayomiNodes<SuwayomiRelease> {
  totalCount: number
}
export interface SuwayomiMangaSource {
  sourceId: string
}
export interface SuwayomiReleaseKey {
  id: number
  manga: SuwayomiMangaSource
  isDownloaded: boolean
  mangaId: number
  fetchedAt: string
  isRead: boolean
}

export interface SuwayomiReleaseKeys extends SuwayomiNodes<SuwayomiReleaseKey> {
  totalCount: number
}

export interface SuwayomiCategoryUpdate {
  category: SuwayomiCategory
  status: string
}

export interface SuwayomiJobs {
  isRunning: boolean
  finishedJobs: number
  totalJobs: number
  skippedMangasCount: number
}
export interface SuwayomiUpdates {
  jobsInfo: SuwayomiJobs
  categoryUpdates: SuwayomiCategoryUpdate[]
  mangaUpdates: SuwayomiMangaUpdate[]
}
export interface SuwayomiMangaUpdate {
  manga: SuwayomiDownloadManga
  status: string
}

export function normalizeSuwayomiUrl(input: string): string {
  return privateLibraryHttpUrl(input.trim().replace(/\/+$/, '').replace(/\/api\/graphql$/, ''))
}

// Older builds accepted an out-of-range numeric port. Let the owner read
// and correct such a saved draft, without connecting or saving it again.
export function readableSuwayomiUrl(base: string): boolean {
  return privateLibraryOrigin(base).length > 0 && !/[\s\\?#\u0000-\u001f]/.test(base) &&
    !/(?:^|\/)\.{1,2}(?:\/|$)/.test(base) && !/%(?:2f|2e|5c)/i.test(base)
}

function validSuwayomiPort(url: string): boolean {
  // The normalized origin always ends with the effective port, including IPv6.
  const origin = privateLibraryOrigin(url)
  const port = Number(origin.slice(origin.lastIndexOf(':') + 1))
  return port > 0 && port <= 65535
}

export function validSuwayomiUrl(base: string): boolean {
  return readableSuwayomiUrl(base) && validSuwayomiPort(base)
}

export function validSuwayomiStoreUrl(url: string): boolean {
  return /^https?:\/\/[^\s/\?#@]+\/[^\s#]+$/i.test(url) && validSuwayomiPort(url)
}

export function suwayomiComicId(server: string, id: number): string {
  return `suwayomi:${server}:manga:${id}`
}

// A chapter's sourceOrder (and the index in a page URL) can change when a
// source inserts a chapter. Only the server's chapter ID owns reading state.
export function suwayomiChapterId(server: string, id: number): string {
  return `suwayomi:${server}:chapter:${id}`
}

export function suwayomiId(key: string, server: string, kind: 'chapter' | 'manga'): number {
  const prefix = `suwayomi:${server}:${kind}:`
  const suffix = key.slice(prefix.length)
  if (!key.startsWith(prefix) || !/^[1-9]\d*$/.test(suffix) || !Number.isSafeInteger(Number(suffix))) {
    throw new PrivateLibraryRequestError('response')
  }
  return Number(suffix)
}

export function suwayomiCover(id: number): string {
  return `api/v1/manga/${id}/thumbnail`
}

// Some extensions return empty genre entries between real labels. Drop
// those entries before either shelf previews or full details render chips.
export function suwayomiTags(genre?: string[]): string[] | undefined {
  return genre?.filter((tag: string): boolean => typeof tag === 'string' && tag.trim().length > 0)
}

export interface SuwayomiDownloadIdentity {
  serverId: string
  mangaId: number
}

// Both identifiers survive removal from the phone shelf. Never infer the
// origin from the connection currently selected or from a chapter index.
export function suwayomiDownloadIdentity(comicId: string, chapterId: string): SuwayomiDownloadIdentity | undefined {
  const match = /^suwayomi:(suwayomi-[a-zA-Z0-9-]+):manga:([1-9]\d*)$/.exec(comicId)
  if (!match || !Number.isSafeInteger(Number(match[2]))) return undefined
  const prefix = 'suwayomi:' + match[1] + ':chapter:'
  const suffix = chapterId.slice(prefix.length)
  if (!chapterId.startsWith(prefix) || !/^[1-9]\d*$/.test(suffix) || !Number.isSafeInteger(Number(suffix))) return undefined
  return { serverId: match[1], mangaId: Number(match[2]) }
}

interface SuwayomiPhoneChapter {
  comicId: string
  comicTitle?: string
  chapterId: string
  chapterTitle?: string
  pageCount: number
  updatedAt: number
  sourceName?: string
}

// Download metadata is only a local subset. Do not declare it a complete
// server catalogue, infer a membership, or insert it into either shelf.
export function suwayomiDownloadedComic(id: string, entries: SuwayomiPhoneChapter[]): Comic | undefined {
  const rows = entries.filter((row: SuwayomiPhoneChapter): boolean =>
    row.comicId === id && row.pageCount > 0 && !!suwayomiDownloadIdentity(id, row.chapterId))
  const first = rows[0]
  if (!first) return undefined
  const identity = suwayomiDownloadIdentity(id, first.chapterId)
  if (!identity) return undefined
  const title = first.comicTitle?.trim() || 'Suwayomi'
  const chapters = rows.map((row: SuwayomiPhoneChapter, index: number): Chapter => {
    return { comicId: id, id: row.chapterId, title: row.chapterTitle?.trim() || row.chapterId, index,
      sourcePath: row.chapterId, sortKey: '', pages: [], pageCount: row.pageCount,
      createdAt: row.updatedAt, updatedAt: row.updatedAt }
  })
  return { id, title, sortTitle: title, sourceKind: ComicSourceKind.SUWAYOMI_REMOTE,
    remoteServerId: identity.serverId, remoteResourceId: String(identity.mangaId), sourcePath: id,
    coverUri: suwayomiCover(identity.mangaId), sourceMetadata: { sourceName: first.sourceName || 'Suwayomi' },
    preferredDirection: ReadingDirection.RIGHT_TO_LEFT, chapters, chapterCount: chapters.length,
    pageCount: chapters.reduce((sum: number, chapter: Chapter): number => sum + chapter.pageCount, 0),
    createdAt: first.updatedAt, updatedAt: first.updatedAt, lastImportedAt: first.updatedAt }
}

export function suwayomiComic(server: string, details: SuwayomiDetails, saved?: Comic): Comic {
  const manga = details.manga
  const comicId = suwayomiComicId(server, manga.id)
  const now = Date.now()
  if (saved && (saved.id !== comicId || saved.remoteServerId !== server || saved.sourceKind !== ComicSourceKind.SUWAYOMI_REMOTE ||
    saved.remoteResourceId !== String(manga.id))) throw new PrivateLibraryRequestError('response')
  const chapters = details.chapters.slice().sort((a: SuwayomiChapter, b: SuwayomiChapter): number =>
    a.sourceOrder - b.sourceOrder || a.id - b.id).map((row: SuwayomiChapter, index: number): Chapter => {
      const key = suwayomiChapterId(server, row.id)
      // -1 is a normal unfetched chapter. Page lists belong to a live open or
      // download, never the stored catalogue (the API path includes a mutable index).
      return { comicId, id: key, title: row.name, index, sortKey: String(row.sourceOrder),
        sourcePath: key, chapterNumber: row.chapterNumber, scanlator: row.scanlator || undefined,
        dateUpload: Number(row.uploadDate) > 0 ? Number(row.uploadDate) : undefined,
        pages: [], pageCount: Math.max(0, row.pageCount), createdAt: now, updatedAt: now }
    })
  const comic: Comic = {
    id: comicId, title: saved?.title ?? manga.title, sortTitle: saved?.sortTitle ?? manga.title,
    author: manga.author || manga.artist || undefined, subtitle: manga.description || undefined,
    sourceKind: ComicSourceKind.SUWAYOMI_REMOTE, remoteServerId: server, remoteResourceId: String(manga.id),
    sourcePath: comicId, coverUri: suwayomiCover(manga.id), categoryIds: saved?.categoryIds?.slice(),
    sourceMetadata: { sourceName: manga.source?.name || 'Suwayomi', artist: manga.artist || undefined, tags: suwayomiTags(manga.genre),
      status: manga.status === 'ON_HIATUS' ? 'hiatus' : manga.status?.toLowerCase() },
    preferredDirection: saved?.preferredDirection ?? ReadingDirection.RIGHT_TO_LEFT,
    chapters, chapterCount: chapters.length, updateSchedule: saved?.updateSchedule,
    pageCount: chapters.reduce((sum: number, chapter: Chapter): number => sum + chapter.pageCount, 0),
    createdAt: saved?.createdAt ?? now, updatedAt: now, lastImportedAt: saved?.lastImportedAt ?? now,
  }
  setCompleteSourceChapterCatalog(comic, chapters.map((row: Chapter): string => row.id), now)
  if (saved) copyComicPersonalFields(saved, comic)
  return comic
}

// A refreshed server catalogue can drop a release while a phone download
// still refers to it. Keep the original key and leave it out of the server
// snapshot, so it never acquires the actions of a different release.
export function retainSuwayomiChapters(next: Comic, saved: Comic,
  references?: () => Set<string> | undefined): void {
  const current = new Set<string>(next.chapters.map((item: Chapter): string => item.id))
  const missing = saved.chapters.filter((item: Chapter): boolean => !current.has(item.id))
  if (!missing.length) return
  const keep = references?.()
  for (const item of missing) {
    // Persistence keeps every historical identity. A display projection
    // needs positive evidence of a completed copy even if queue I/O failed.
    if (references && !keep?.has(item.id)) continue
    const chapter = copyChapter(item)
    chapter.index = next.chapters.length
    next.chapters.push(chapter)
    next.pageCount += chapter.pageCount
  }
}

// A shelf keeps rows referenced by progress, bookmarks and unfinished jobs.
// Its last confirmed catalogue (including []) and finished offline copies,
// not those extra rows, form the chapter sequence for detail and Reader.
export function suwayomiSavedCatalogue(saved: Comic, downloads: () => Set<string> | undefined): Comic {
  const shared = saved.sourceMetadata?.sharedChapterIds
  if (shared === undefined || saved.sourceKind !== ComicSourceKind.SUWAYOMI_REMOTE) return saved
  const current = new Set(shared)
  if (saved.chapters.every((row: Chapter): boolean => current.has(row.id))) return saved
  const local = downloads()
  const visible = saved.chapters.filter((row: Chapter): boolean => current.has(row.id) || local?.has(row.id) === true)
  if (visible.length === saved.chapters.length) return saved
  const comic = copyComicShell(saved)
  comic.chapters = visible.map((row: Chapter, index: number): Chapter => {
    const chapter = copyChapter(row)
    chapter.index = index
    return chapter
  })
  comic.pageCount = comic.chapters.reduce((sum: number, row: Chapter): number => sum + row.pageCount, 0)
  return comic
}

// Saving one new release must not acknowledge the rest of the server's
// updates. The next shelf check still compares with the last full catalogue.
export function suwayomiShelfForDownload(saved: Comic, detail: Comic, keys: string[]): Comic {
  if (saved.id !== detail.id || saved.remoteServerId !== detail.remoteServerId ||
    saved.sourceKind !== ComicSourceKind.SUWAYOMI_REMOTE || saved.remoteResourceId !== detail.remoteResourceId) {
    throw new PrivateLibraryRequestError('response')
  }
  const missing = new Set<string>(keys)
  for (const chapter of saved.chapters) missing.delete(chapter.id)
  if (!missing.size) return saved
  const next = copyComicShell(saved, 'shallow')
  if (next.sourceMetadata?.sharedChapterIds === undefined) {
    setCompleteSourceChapterCatalog(next, saved.chapters.map((row: Chapter): string => row.id), saved.updatedAt)
  }
  for (const chapter of detail.chapters) {
    if (!missing.delete(chapter.id)) continue
    const copy = copyChapter(chapter)
    copy.index = next.chapters.length
    next.chapters.push(copy)
    next.pageCount += copy.pageCount
  }
  if (missing.size) throw new PrivateLibraryRequestError('response')
  next.updatedAt = Date.now()
  return next
}

export function suwayomiPages(comic: Comic, key: string, plan: SuwayomiPagePlan): Page[] {
  const server = comic.remoteServerId ?? ''
  const id = suwayomiId(comic.id, server, 'manga')
  if (!server || plan.chapter.id !== suwayomiId(key, server, 'chapter') || plan.chapter.mangaId !== id) {
    throw new PrivateLibraryRequestError('response')
  }
  if (!Array.isArray(plan.pages) || !plan.pages.length || plan.pages.length !== plan.chapter.pageCount) {
    throw new PrivateLibraryRequestError('chapter_pages')
  }
  // A source can reorder chapters. The REST index is stable only within
  // this page plan, and cannot be compared to the GraphQL chapter ID.
  let chapterIndex: string | undefined = undefined
  return plan.pages.map((path: string, index: number): Page => {
    const match = /^\/api\/v1\/manga\/(\d+)\/chapter\/(\d+)\/page\/(\d+)$/.exec(path)
    if (!match || Number(match[1]) !== id || Number(match[3]) !== index ||
      (chapterIndex !== undefined && match[2] !== chapterIndex)) throw new PrivateLibraryRequestError('response')
    chapterIndex = match[2]
    return { comicId: comic.id, chapterId: key, id: `${key}:page:${index}`, uri: path.slice(1),
      fileName: String(index + 1), sortKey: String(index), index }
  })
}
