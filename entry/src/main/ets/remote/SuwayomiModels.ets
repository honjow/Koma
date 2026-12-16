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
}
export interface SuwayomiManga {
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
  storeIndexUrl?: string
}
export type SuwayomiExtensionAction = 'install' | 'update' | 'uninstall'
export interface SuwayomiDownload {
  position: number
  state: string
  progress: number
  tries: number
  chapter: SuwayomiDownloadChapter
  manga: SuwayomiDownloadManga
}
interface SuwayomiDownloadChapter {
  id: number
  name: string
}
interface SuwayomiDownloadManga {
  id: number
  title: string
}
export interface SuwayomiQueue {
  state: string
  queue: SuwayomiDownload[]
}
export interface SuwayomiJobs {
  isRunning: boolean
  finishedJobs: number
  totalJobs: number
  skippedMangasCount: number
}
export interface SuwayomiUpdates {
  jobsInfo: SuwayomiJobs
  mangaUpdates: SuwayomiMangaUpdate[]
}
export interface SuwayomiMangaUpdate {
  manga: SuwayomiDownloadManga
  status: string
}

export function normalizeSuwayomiUrl(input: string): string {
  return privateLibraryHttpUrl(input.trim().replace(/\/+$/, '').replace(/\/api\/graphql$/, ''))
}

export function validSuwayomiUrl(base: string): boolean {
  return privateLibraryOrigin(base).length > 0 && !/[\s\\?#\u0000-\u001f]/.test(base) &&
    !/(?:^|\/)\.{1,2}(?:\/|$)/.test(base) && !/%(?:2f|2e|5c)/i.test(base)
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
    sourceMetadata: { sourceName: 'Suwayomi', artist: manga.artist || undefined, tags: manga.genre,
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
    if (keep && !keep.has(item.id)) continue
    const chapter = copyChapter(item)
    chapter.index = next.chapters.length
    next.chapters.push(chapter)
    next.pageCount += chapter.pageCount
  }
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
  if (!server || plan.chapter.id !== suwayomiId(key, server, 'chapter') || plan.chapter.mangaId !== id ||
    !Array.isArray(plan.pages) || !plan.pages.length || plan.pages.length !== plan.chapter.pageCount) {
    throw new PrivateLibraryRequestError('response')
  }
  return plan.pages.map((path: string, index: number): Page => {
    const match = /^\/api\/v1\/manga\/(\d+)\/chapter\/(\d+)\/page\/(\d+)$/.exec(path)
    if (!match || Number(match[1]) !== id || Number(match[3]) !== index) throw new PrivateLibraryRequestError('response')
    return { comicId: comic.id, chapterId: key, id: `${key}:page:${index}`, uri: path.slice(1),
      fileName: String(index + 1), sortKey: String(index), index }
  })
}
