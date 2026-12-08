import { chapterSortKey, enrichSourceChapterMetadata } from './SourceChapterMetadata'
import { reconcileSourceChapterIdentity } from './SourceChapterIdentity'
import { BackupRestoreActivity } from './BackupRestoreActivity'
import { estimateComicUpdateSchedule } from './ComicReleaseSchedule'
import { newlyAddedChapterIds } from './LibraryAutomationPolicy'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import {
  Chapter,
  Comic,
  ComicSourceKind,
  Page,
  normalizeSortKey,
  copyComicShell,
  copySourceMangaMetadata,
  copyComicPersonalFields,
  assignComicSourceCover,
  copyComicUpdateSchedule,
  setCompleteSourceChapterCatalog,
  sameComicIdentity,
} from './ComicModels'
import { LibraryStore } from './LibraryStore'
import { LibraryStorePersistenceService } from './LibraryPersistence'
import { MangaChapterItem, MangaDetail, MangaStatus } from './MangaDetailModels'
import { resolveSourceChapterList } from './SourceChapterListResolver'
import { fetchSourceMangaDetail, SourceMangaDetailResponse } from './SourceMangaDetailRequest'
import { appSourceSettingsStore } from '../sourceRuntime/SourceSettingsStore'
import {
  SourceRuntimeRegistry,
  SourceRuntimeRegistryEntry,
  sourceRuntimeEntryEnabled,
} from '../sourceRuntime/SourceRuntimeRegistry'
import { AppStrings } from '../i18n/AppStrings'
import {
  KomgaBookDto,
  KomgaPageDto,
  KomgaPageImageKind,
  createKomgaChapterId,
  mapKomgaBookToChapter,
  mapKomgaPageToPage,
} from '../remote/KomgaModels'
import { KomgaClient } from '../remote/KomgaClient'
import {
  KavitaChapterDto,
  KavitaVolumeDto,
  createKavitaChapterId,
  mapKavitaChapterToChapter,
  mapKavitaPageToPage,
} from '../remote/KavitaModels'
import {
  mapOpdsPublicationToImages,
} from '../remote/OpdsParser'
import {
  OpdsBookDto,
  OpdsImageDto,
  OpdsLink,
  OpdsLinkKind,
} from '../remote/OpdsModels'
import {
  readWebDavUrlPath,
} from '../remote/WebDavClient'
import {
  DavComicCandidateKind,
  DavResource,
} from '../remote/WebDavModels'
import { RemoteServerStore } from './RemoteServerStore'
import { compareNaturalPath } from '../import/ImageSortUtils'
import {
  LocalLibraryRefreshComicResult,
  LocalLibraryRefreshService,
} from './LocalLibraryRefreshService'

export { enrichSourceChapterMetadata } from './SourceChapterMetadata'

export type LibraryUpdateResultStatus = 'unchanged' | 'updated' | 'skipped' | 'failed'
export type LibraryUpdateProviderKind = 'source_runtime' | 'local' | 'komga' | 'kavita' | 'opds' | 'webdav' | 'private_library' | 'unsupported'

export interface LibraryUpdateComicResult {
  comicId: string
  providerKind: LibraryUpdateProviderKind
  sourceKey: string
  status: LibraryUpdateResultStatus
  previousChapterCount: number
  newChapterCount: number
  addedChapterCount?: number
  /** Newly saved chapter IDs, populated by the foreground batch after commit. */
  addedChapterIds?: string[]
  message: string
  metadataChanged?: boolean
}

export interface LibraryUpdateProviderSummary {
  providerKind: LibraryUpdateProviderKind
  sourceKey: string
  totalCount: number
  updatedCount: number
  unchangedCount: number
  skippedCount: number
  failedCount: number
  newChapterCount: number
  failureCodes: string[]
}

export interface LibraryUpdateSummary {
  checkedAt: number
  totalCount: number
  updatedCount: number
  unchangedCount: number
  skippedCount: number
  failedCount: number
  providerSummaries: LibraryUpdateProviderSummary[]
  results: LibraryUpdateComicResult[]
}

// Leave capacity in the shared source worker pool for interactive requests.
const LIBRARY_UPDATE_PROVIDER_CONCURRENCY: number = 5

interface LibraryPublicationCheck {
  mangaId: string
  mangaUrl: string
  settingsRevision: string
  status: MangaStatus
  checkedAt: number
}

const LIBRARY_PUBLICATION_REUSE_MS: number = 5 * 60 * 1000
const LIBRARY_PUBLICATION_REUSE_LIMIT: number = 4096
// A network-confirmed status can avoid a second detail request on a quick repeat.
// Never cache the detail payload or its chapter context across checks.
const recentPublicationChecks = new WeakMap<SourceRuntimeRegistryEntry, Map<string, LibraryPublicationCheck>>()

function sourceMangaIdFromComic(comic: Comic): string | undefined {
  const sourceRuntimeId = comic.sourceRuntimeId
  if (sourceRuntimeId === undefined || sourceRuntimeId.trim().length === 0) {
    return undefined
  }
  const remoteResourceId = comic.remoteResourceId?.trim()
  if (remoteResourceId !== undefined && remoteResourceId.length > 0) {
    return remoteResourceId
  }
  const prefix = `${sourceRuntimeId}:`
  if (comic.id.startsWith(prefix) && comic.id.length > prefix.length) {
    return comic.id.substring(prefix.length)
  }
  return undefined
}

export function mergeSourceChapters(comic: Comic, remoteChapters: MangaChapterItem[], now: number): Chapter[] {
  const existingById = new Map<string, Chapter>()
  comic.chapters.forEach((chapter: Chapter) => {
    existingById.set(chapter.id, chapter)
  })
  const remoteIds = new Set<string>()
  const uniqueRemoteChapters = remoteChapters.filter((chapter: MangaChapterItem): boolean => {
    if (remoteIds.has(chapter.id)) {
      return false
    }
    remoteIds.add(chapter.id)
    return true
  })
  const merged = uniqueRemoteChapters.map((remote: MangaChapterItem, index: number): Chapter => {
    const existing = existingById.get(remote.id)
    if (existing !== undefined) {
      return {
        id: existing.id,
        comicId: comic.id,
        title: remote.title.length > 0 ? remote.title : existing.title,
        index,
        chapterNumber: remote.chapterNumber,
        volumeNumber: remote.volumeNumber,
        readingOrder: remote.readingOrder,
        readingGroup: remote.readingGroup,
        readingVariantGroup: remote.readingVariantGroup,
        readingVariantSequence: remote.readingVariantSequence,
        continuationEligible: remote.continuationEligible,
        scanlator: remote.scanlator ?? existing.scanlator,
        language: remote.language,
        dateUpload: remote.dateUpload ?? existing.dateUpload,
        sourcePath: existing.sourcePath,
        sortKey: chapterSortKey(remote, index),
        pages: existing.pages,
        sourceSettingsFingerprint: existing.sourceSettingsFingerprint,
        pageCount: existing.pageCount,
        createdAt: existing.createdAt,
        updatedAt: now,
      }
    }
    return {
      id: remote.id,
      comicId: comic.id,
      title: remote.title.length > 0
        ? remote.title
        : AppStrings.get('library_update_chapter_fallback_title').replace('%s', `${index + 1}`),
      index,
      chapterNumber: remote.chapterNumber,
      volumeNumber: remote.volumeNumber,
      readingOrder: remote.readingOrder,
      readingGroup: remote.readingGroup,
      readingVariantGroup: remote.readingVariantGroup,
      readingVariantSequence: remote.readingVariantSequence,
      continuationEligible: remote.continuationEligible,
      scanlator: remote.scanlator,
      language: remote.language,
      dateUpload: remote.dateUpload,
      sourcePath: `${comic.sourcePath}#${remote.id}`,
      sortKey: chapterSortKey(remote, index),
      pages: [],
      pageCount: 0,
      createdAt: now,
      updatedAt: now,
    }
  })
  comic.chapters.forEach((chapter: Chapter): void => {
    if (!remoteIds.has(chapter.id)) {
      merged.push(chapter)
    }
  })
  return merged
}

function updatedComicWithChapters(comic: Comic, chapters: Chapter[], now: number): Comic {
  const nextComic: Comic = {
    id: comic.id,
    title: comic.title,
    sourceKind: comic.sourceKind,
    sourcePath: comic.sourcePath,
    sortTitle: normalizeSortKey(comic.title),
    preferredDirection: comic.preferredDirection,
    chapters,
    chapterCount: chapters.length,
    pageCount: chapters.reduce((total: number, chapter: Chapter): number => total + chapter.pageCount, 0),
    createdAt: comic.createdAt,
    updatedAt: now,
    lastImportedAt: comic.lastImportedAt,
  }
  if (comic.subtitle !== undefined) {
    nextComic.subtitle = comic.subtitle
  }
  if (comic.author !== undefined) {
    nextComic.author = comic.author
  }
  if (comic.categoryIds !== undefined) {
    nextComic.categoryIds = comic.categoryIds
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
    nextComic.localImportOrigin = comic.localImportOrigin
  }
  if (comic.localMetadata !== undefined) {
    nextComic.localMetadata = comic.localMetadata
  }
  if (comic.sourceMetadata !== undefined) {
    nextComic.sourceMetadata = copySourceMangaMetadata(comic.sourceMetadata)
  }
  copyComicPersonalFields(comic, nextComic)
  copyComicUpdateSchedule(comic, nextComic)
  return nextComic
}

/** Status is needed by shelf filters and update rules, regardless of the optional work-info refresh. */
function applySourcePublicationMetadata(comic: Comic, detail: MangaDetail | undefined, refreshWorkInfo: boolean): boolean {
  if (detail === undefined) return false
  const status = detail.status
  const cover = detail.coverUrl?.trim() ?? ''
  const statusChanged = status !== undefined && status !== MangaStatus.UNKNOWN && comic.sourceMetadata?.status !== status
  if (statusChanged) {
    if (comic.sourceMetadata === undefined) comic.sourceMetadata = {}
    comic.sourceMetadata.status = status
  }
  if (!refreshWorkInfo) return statusChanged
  // Empty or omitted fields never erase a usable snapshot. A custom cover stays in front.
  const coverChanged = /^https?:\/\//i.test(cover) && (comic.customCoverUri ? comic.sourceCoverUri : comic.coverUri) !== cover
  if (coverChanged) assignComicSourceCover(comic, cover)
  const author = detail.author || comic.author
  const description = detail.description || comic.subtitle
  const artist = detail.artist || comic.sourceMetadata?.artist
  const contentRating = detail.contentRating || comic.sourceMetadata?.contentRating
  const tags = detail.tags?.length ? detail.tags : comic.sourceMetadata?.tags
  const infoChanged = author !== comic.author || description !== comic.subtitle || artist !== comic.sourceMetadata?.artist ||
    contentRating !== comic.sourceMetadata?.contentRating || JSON.stringify(tags) !== JSON.stringify(comic.sourceMetadata?.tags)
  if (infoChanged) {
    comic.author = author
    comic.subtitle = description
    if (artist !== undefined || contentRating !== undefined || tags !== undefined) {
      if (comic.sourceMetadata === undefined) comic.sourceMetadata = {}
      comic.sourceMetadata.artist = artist
      comic.sourceMetadata.contentRating = contentRating
      comic.sourceMetadata.tags = tags?.slice()
    }
  }
  return statusChanged || coverChanged || infoChanged
}

function updatedComicWithCoverUri(comic: Comic, chapters: Chapter[], now: number, coverUri?: string): Comic {
  const nextComic = updatedComicWithChapters(comic, chapters, now)
  if ((nextComic.coverUri === undefined || nextComic.coverUri.trim().length === 0) &&
    coverUri !== undefined && coverUri.trim().length > 0) {
    nextComic.coverUri = coverUri
  }
  return nextComic
}

// A cover repair is metadata-only. Keep the original chapter array and its
// persisted counts intact instead of rebuilding a comic through the chapter
// refresh path, which could repair unrelated historical inconsistencies.
function updatedComicWithOnlyCoverUri(comic: Comic, coverUri: string, now: number): Comic {
  const nextComic: Comic = {
    id: comic.id,
    title: comic.title,
    sourceKind: comic.sourceKind,
    sourcePath: comic.sourcePath,
    sortTitle: comic.sortTitle,
    preferredDirection: comic.preferredDirection,
    chapters: comic.chapters,
    chapterCount: comic.chapterCount,
    pageCount: comic.pageCount,
    createdAt: comic.createdAt,
    updatedAt: now,
    lastImportedAt: comic.lastImportedAt,
    coverUri,
  }
  if (comic.subtitle !== undefined) {
    nextComic.subtitle = comic.subtitle
  }
  if (comic.author !== undefined) {
    nextComic.author = comic.author
  }
  if (comic.categoryIds !== undefined) {
    nextComic.categoryIds = comic.categoryIds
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
  if (comic.localImportOrigin !== undefined) {
    nextComic.localImportOrigin = comic.localImportOrigin
  }
  if (comic.localMetadata !== undefined) {
    nextComic.localMetadata = comic.localMetadata
  }
  if (comic.sourceMetadata !== undefined) {
    nextComic.sourceMetadata = copySourceMangaMetadata(comic.sourceMetadata)
  }
  copyComicPersonalFields(comic, nextComic)
  copyComicUpdateSchedule(comic, nextComic)
  assignComicSourceCover(nextComic, coverUri)
  return nextComic
}

export function summarizeResults(checkedAt: number, results: LibraryUpdateComicResult[]): LibraryUpdateSummary {
  const providerSummaries = summarizeLibraryUpdateProviders(results)
  return {
    checkedAt,
    totalCount: results.length,
    updatedCount: results.filter((result: LibraryUpdateComicResult): boolean => result.status === 'updated').length,
    unchangedCount: results.filter((result: LibraryUpdateComicResult): boolean => result.status === 'unchanged').length,
    skippedCount: results.filter((result: LibraryUpdateComicResult): boolean => result.status === 'skipped').length,
    failedCount: results.filter((result: LibraryUpdateComicResult): boolean => result.status === 'failed').length,
    providerSummaries,
    results,
  }
}

export function countLibraryUpdateNewChapters(summary: LibraryUpdateSummary): number {
  return summary.results.reduce((total: number, result: LibraryUpdateComicResult): number => {
    if (result.status !== 'updated') {
      return total
    }
    const added = result.addedChapterCount
    return total + (added !== undefined && Number.isFinite(added) && added >= 0
      ? Math.floor(added)
      : Math.max(result.newChapterCount - result.previousChapterCount, 0))
  }, 0)
}

export function summarizeLibraryUpdateProviders(results: LibraryUpdateComicResult[]): LibraryUpdateProviderSummary[] {
  const summaries: LibraryUpdateProviderSummary[] = []
  results.forEach((result: LibraryUpdateComicResult) => {
    let summary = summaries.find((item: LibraryUpdateProviderSummary): boolean =>
      item.providerKind === result.providerKind && item.sourceKey === result.sourceKey)
    if (summary === undefined) {
      summary = {
        providerKind: result.providerKind,
        sourceKey: result.sourceKey,
        totalCount: 0,
        updatedCount: 0,
        unchangedCount: 0,
        skippedCount: 0,
        failedCount: 0,
        newChapterCount: 0,
        failureCodes: [],
      }
      summaries.push(summary)
    }
    summary.totalCount += 1
    if (result.status === 'updated') {
      summary.updatedCount += 1
      const added = result.addedChapterCount
      summary.newChapterCount += added !== undefined && Number.isFinite(added) && added >= 0
        ? Math.floor(added)
        : Math.max(result.newChapterCount - result.previousChapterCount, 0)
    } else if (result.status === 'unchanged') {
      summary.unchangedCount += 1
    } else if (result.status === 'skipped') {
      summary.skippedCount += 1
    } else {
      summary.failedCount += 1
      const code = safeLibraryUpdateFailureCode(result.message)
      if (!summary.failureCodes.includes(code)) {
        summary.failureCodes.push(code)
      }
    }
  })
  return summaries
}

export function formatLibraryUpdateSummary(summary?: LibraryUpdateSummary): string {
  if (summary === undefined) {
    return AppStrings.get('library_update_not_checked')
  }
  return `${summary.totalCount} ${AppStrings.get('library_unit_books')} · ` +
    `${countLibraryUpdateNewChapters(summary)} ${AppStrings.get('library_unit_new_chapters')} · ` +
    `${summary.updatedCount} ${AppStrings.get('library_unit_updated')} · ` +
    `${summary.skippedCount} ${AppStrings.get('library_unit_skipped')} · ` +
    `${summary.failedCount} ${AppStrings.get('library_unit_failed')}`
}

function safeLibraryUpdateFailureCode(value: string | undefined): string {
  if (value === undefined) {
    return 'source_runtime_error'
  }
  const trimmed = value.trim().toLocaleLowerCase()
  if (trimmed.length === 0) {
    return 'source_runtime_error'
  }
  if (/timeout|timed\s*out|deadline|etimedout/.test(trimmed)) {
    return 'timeout'
  }
  if (/storage|database|disk|quota|file|cache|path|directory|(^|\s)\/[^\s]+|(^|\s)[a-z]:[\\/]|enoent|eacces/.test(trimmed)) {
    return 'storage_error'
  }
  if (/auth|unauthori[sz]ed|forbidden|permission|login|credential|tok(?:en)?|api[_\s-]?key|secret|401|403/.test(trimmed)) {
    return 'auth_error'
  }
  if (/network|fetch|http|https|dns|socket|connection|econn|enotfound|eai_again|ssl|tls|remote/.test(trimmed)) {
    return 'network_error'
  }
  if (/source|runtime|wasm|provider|plugin|script|exception|unavailable/.test(trimmed)) {
    return 'source_runtime_error'
  }
  return 'unknown'
}

function safeLibraryUpdateSourceKey(value: string | undefined): string {
  if (value === undefined || value.trim().length === 0) {
    return 'source:unknown'
  }
  let hash = 2166136261
  for (let index = 0; index < value.length; index += 1) {
    hash ^= value.charCodeAt(index)
    hash = Math.imul(hash, 16777619)
  }
  return `source:${(hash >>> 0).toString(36)}`
}

function createLibraryUpdateStableHash(value: string): string {
  let hash = 2166136261
  for (let index = 0; index < value.length; index += 1) {
    hash ^= value.charCodeAt(index)
    hash = Math.imul(hash, 16777619)
  }
  return (hash >>> 0).toString(36)
}

function providerKindForComic(comic: Comic): LibraryUpdateProviderKind {
  if (comic.sourceRuntimeId !== undefined && comic.sourceRuntimeId.trim().length > 0) {
    return 'source_runtime'
  }
  if (comic.sourceKind === ComicSourceKind.LOCAL_ARCHIVE || comic.sourceKind === ComicSourceKind.LOCAL_FOLDER) {
    return 'local'
  }
  if (comic.sourceKind === ComicSourceKind.KOMGA_REMOTE) {
    return 'komga'
  }
  if (comic.sourceKind === ComicSourceKind.KAVITA_REMOTE) {
    return 'kavita'
  }
  if (comic.sourceKind === ComicSourceKind.OPDS_REMOTE) {
    return 'opds'
  }
  if (comic.sourceKind === ComicSourceKind.WEBDAV_REMOTE) {
    return 'webdav'
  }
  if (comic.sourceKind === ComicSourceKind.PRIVATE_LIBRARY) {
    return 'private_library'
  }
  return 'unsupported'
}

function sourceKeyForComic(comic: Comic): string {
  if (comic.sourceRuntimeId !== undefined && comic.sourceRuntimeId.trim().length > 0) {
    return safeLibraryUpdateSourceKey(comic.sourceRuntimeId)
  }
  if (comic.remoteServerId !== undefined && comic.remoteServerId.trim().length > 0) {
    return safeLibraryUpdateSourceKey(comic.remoteServerId)
  }
  return providerKindForComic(comic)
}

type StageLibraryUpdate = (updated: Comic, base: Comic) => void

interface PreparedLibraryUpdate {
  before: Comic
  after: Comic
}

function applyPreparedLibraryUpdate(change: PreparedLibraryUpdate, live: Comic | undefined): Comic | undefined {
  const base = change.before
  const next = change.after
  if (live === base) return next
  if (live === undefined || !sameComicIdentity(base, live) || live.chapters !== base.chapters ||
    JSON.stringify(live.sourceMetadata) !== JSON.stringify(base.sourceMetadata)) return undefined
  // A title, category, note or custom-cover edit may have landed while another
  // source was running. Apply the fetched catalog to the current work shell.
  const merged = copyComicShell(live)
  merged.chapters = next.chapters
  merged.chapterCount = next.chapterCount
  merged.pageCount = next.pageCount
  merged.sourceMetadata = next.sourceMetadata
  merged.updateSchedule = next.updateSchedule
  if (live.author === base.author) merged.author = next.author
  if (live.subtitle === base.subtitle) merged.subtitle = next.subtitle
  const sourceCover = next.customCoverUri ? next.sourceCoverUri : next.coverUri
  const baseCover = base.customCoverUri ? base.sourceCoverUri : base.coverUri
  const liveCover = live.customCoverUri ? live.sourceCoverUri : live.coverUri
  if (sourceCover !== undefined && sourceCover !== baseCover && liveCover === baseCover) {
    assignComicSourceCover(merged, sourceCover)
  }
  merged.updatedAt = Math.max(live.updatedAt, next.updatedAt)
  return merged
}

export class LibraryUpdateService {
  private libraryStore: LibraryStore
  private sourceRegistry: SourceRuntimeRegistry
  private persistenceService?: LibraryStorePersistenceService
  private remoteServerStore?: RemoteServerStore
  private protectedChapterIds?: (comic: Comic) => Set<string> | undefined
  private skipComic?: (comic: Comic) => string | undefined
  private refreshWorkInfo: boolean

  constructor(
    libraryStore: LibraryStore,
    sourceRegistry: SourceRuntimeRegistry,
    persistenceService?: LibraryStorePersistenceService,
    remoteServerStore?: RemoteServerStore,
    protectedChapterIds?: (comic: Comic) => Set<string> | undefined,
    skipComic?: (comic: Comic) => string | undefined,
    refreshWorkInfo: boolean = false,
  ) {
    this.libraryStore = libraryStore
    this.sourceRegistry = sourceRegistry
    this.persistenceService = persistenceService
    this.remoteServerStore = remoteServerStore
    this.protectedChapterIds = protectedChapterIds
    this.skipComic = skipComic
    this.refreshWorkInfo = refreshWorkInfo
  }

  async checkLibraryUpdates(workIds?: Set<string>): Promise<LibraryUpdateSummary> {
    const restoreRevision = BackupRestoreActivity.revision()
    const checkedAt = Date.now()
    const comics: Comic[] = workIds === undefined ? this.libraryStore.listComicSummaries() : []
    if (workIds !== undefined) {
      for (const id of workIds) {
        const comic = this.libraryStore.getComicSummary(id)
        if (comic !== undefined) comics.push(comic)
      }
    }
    const results: LibraryUpdateComicResult[] = []
    const modified = new Map<number, PreparedLibraryUpdate>()
    console.info(`[LibraryUpdate] step=start total=${comics.length}`)

    // The runtime admits one operation per source. Group whole book checks
    // so one busy source cannot occupy the batch's other slots. Remote
    // libraries share one configured server per provider, including legacy IDs.
    const byProvider = new Map<string, number[]>()
    comics.forEach((comic: Comic, index: number): void => {
      const provider = providerKindForComic(comic)
      const key = provider === 'source_runtime' ? `source:${comic.sourceRuntimeId}` : provider
      const group = byProvider.get(key)
      if (group === undefined) byProvider.set(key, [index])
      else group.push(index)
    })
    const groups = Array.from(byProvider.values()).sort((left: number[], right: number[]): number =>
      right.length - left.length)
    let nextGroup = 0
    let interrupted = false
    const worker = async (): Promise<void> => {
      try {
        while (!interrupted && nextGroup < groups.length) {
          const group = groups[nextGroup++]
          for (const index of group) {
            if (interrupted || restoreRevision !== BackupRestoreActivity.revision() || BackupRestoreActivity.isRestoring()) return
            const comic = comics[index]
            const before = this.skipComic?.(comic) !== undefined ? comic : this.libraryStore.getComic(comic.id)
            if (before === undefined || !sameComicIdentity(comic, before)) {
              // A queued book may have left the shelf or moved to another source.
              results[index] = this.skippedResult(comic, comic.chapterCount, AppStrings.get('library_update_no_new_chapters'))
              continue
            }
            results[index] = await this.checkComic(before, (after: Comic, base: Comic): void => {
              modified.set(index, { before: base, after })
            })
          }
        }
      } catch (error) {
        interrupted = true
        throw error as Error
      }
    }
    const workers: Promise<void>[] = []
    for (let index = 0; index < LIBRARY_UPDATE_PROVIDER_CONCURRENCY && index < groups.length; index += 1) {
      workers.push(worker())
    }
    // Network workers only prepare proposals. An unexpected failure leaves
    // the live shelf intact even if other requests have already answered.
    const completed = await Promise.allSettled(workers)
    const failure = completed.find(result => result.status === 'rejected')
    if (failure?.status === 'rejected') throw failure.reason as Error
    await BackupRestoreActivity.runWrite(async (): Promise<void> => {
      if (restoreRevision !== BackupRestoreActivity.revision()) throw new Error('library_update_restore_interrupted')
      const applied: Comic[] = []
      modified.forEach((change: PreparedLibraryUpdate, index: number): void => {
        const current = this.libraryStore.getComic(change.before.id)
        const next = applyPreparedLibraryUpdate(change, current)
        if (next === undefined) {
          results[index] = this.skippedResult(change.before, change.before.chapterCount,
            AppStrings.get('library_update_no_new_chapters'))
          return
        }
        const result = results[index]
        if (result.status === 'updated' && change.before.chapters !== change.after.chapters) {
          const previousIds = new Set<string>(change.before.chapters.map((chapter: Chapter): string => chapter.id))
          result.addedChapterIds = newlyAddedChapterIds(previousIds, change.after)
        }
        applied.push(next)
      })
      if (applied.length > 0) this.persistenceService?.persistExistingWorks(applied)
      applied.forEach((comic: Comic): void => { this.libraryStore.upsertComic(comic) })
    })
    const summary = summarizeResults(checkedAt, results)
    console.info(`[LibraryUpdate] step=done total=${summary.totalCount} updated=${summary.updatedCount} unchanged=${summary.unchangedCount} skipped=${summary.skippedCount} failed=${summary.failedCount}`)
    return summary
  }

  async checkComic(comic: Comic, stage?: StageLibraryUpdate): Promise<LibraryUpdateComicResult> {
    let proposal: PreparedLibraryUpdate | undefined
    const prepare = (after: Comic, before: Comic): void => { proposal = { before, after } }
    const result = await this.checkComicContent(comic, prepare)
    if ((result.status === 'updated' || result.status === 'unchanged') &&
      comic.sourceKind !== ComicSourceKind.LOCAL_ARCHIVE && comic.sourceKind !== ComicSourceKind.LOCAL_FOLDER) {
      const current = proposal?.after ?? this.libraryStore.getComic(comic.id)
      if (current !== undefined && sameComicIdentity(comic, current)) {
        const schedule = estimateComicUpdateSchedule(current.chapters, Date.now(), current.updateSchedule,
          result.status === 'updated')
        if (schedule.nextCheckAt !== current.updateSchedule?.nextCheckAt ||
          schedule.intervalDays !== current.updateSchedule?.intervalDays) {
          const next = copyComicShell(current)
          next.updateSchedule = schedule
          prepare(next, proposal?.before ?? current)
          result.metadataChanged = true
        }
      }
    }
    if (proposal !== undefined) {
      if (stage !== undefined) stage(proposal.after, proposal.before)
      else this.libraryStore.upsertComic(proposal.after)
    }
    return result
  }

  private async checkComicContent(comic: Comic, stage: StageLibraryUpdate): Promise<LibraryUpdateComicResult> {
    const previousChapterCount = comic.chapters.length > 0 ? comic.chapters.length : comic.chapterCount
    const skipReason = this.skipComic?.(comic)
    if (skipReason !== undefined) {
      return this.skippedResult(comic, previousChapterCount, AppStrings.get(skipReason))
    }
    if (comic.sourceRuntimeId !== undefined && comic.sourceRuntimeId.trim().length > 0) {
      return this.checkSourceRuntimeComic(comic, previousChapterCount, stage)
    }
    if (comic.sourceKind === ComicSourceKind.LOCAL_ARCHIVE || comic.sourceKind === ComicSourceKind.LOCAL_FOLDER) {
      return this.checkLocalLibraryComic(comic, previousChapterCount)
    }
    if (comic.sourceKind === ComicSourceKind.KOMGA_REMOTE) {
      return this.checkKomgaComic(comic, previousChapterCount, stage)
    }
    if (comic.sourceKind === ComicSourceKind.KAVITA_REMOTE) {
      return this.checkKavitaComic(comic, previousChapterCount, stage)
    }
    if (comic.sourceKind === ComicSourceKind.OPDS_REMOTE) {
      return this.checkOpdsComic(comic, previousChapterCount, stage)
    }
    if (comic.sourceKind === ComicSourceKind.WEBDAV_REMOTE) {
      return this.checkWebDavComic(comic, previousChapterCount, stage)
    }
    if (comic.sourceKind === ComicSourceKind.PRIVATE_LIBRARY) {
      return this.skippedResult(comic, previousChapterCount, AppStrings.get('library_update_skip_remote_library_unsupported'))
    }
    return this.skippedResult(comic, previousChapterCount, AppStrings.get('library_update_skip_source_kind_unsupported'))
  }

  private checkLocalLibraryComic(comic: Comic, previousChapterCount: number): LibraryUpdateComicResult {
    const result: LocalLibraryRefreshComicResult =
      new LocalLibraryRefreshService(this.libraryStore).checkLocalComicRefresh(comic)
    if (result.status === 'unchanged') {
      return {
        comicId: comic.id,
        providerKind: providerKindForComic(comic),
        sourceKey: sourceKeyForComic(comic),
        status: 'unchanged',
        previousChapterCount,
        newChapterCount: previousChapterCount,
        message: result.message,
      }
    }
    return this.skippedResult(comic, previousChapterCount, result.message)
  }

  private async checkSourceRuntimeComic(comic: Comic, previousChapterCount: number,
    stage: StageLibraryUpdate): Promise<LibraryUpdateComicResult> {
    const sourceRuntimeId = comic.sourceRuntimeId as string
    const mangaId = sourceMangaIdFromComic(comic)
    if (mangaId === undefined) {
      return this.skippedResult(comic, previousChapterCount, AppStrings.get('library_update_skip_missing_source_manga_id'))
    }
    const lookup = this.sourceRegistry.lookup(sourceRuntimeId)
    if (!lookup.ok || lookup.entry === undefined) {
      return {
        comicId: comic.id,
        providerKind: providerKindForComic(comic),
        sourceKey: sourceKeyForComic(comic),
        status: 'failed',
        previousChapterCount,
        newChapterCount: previousChapterCount,
        message: safeLibraryUpdateFailureCode(lookup.reasonCode ?? 'source_unavailable'),
      }
    }
    if (!sourceRuntimeEntryEnabled(lookup.entry)) {
      return {
        comicId: comic.id,
        providerKind: providerKindForComic(comic),
        sourceKey: sourceKeyForComic(comic),
        status: 'skipped',
        previousChapterCount,
        newChapterCount: previousChapterCount,
        message: safeLibraryUpdateFailureCode('source_disabled'),
      }
    }
    try {
      const entry = lookup.entry
      const settingsRevision = appSourceSettingsStore.revisionForSource(entry.sourceId)
      const isCurrent = (): boolean => this.sourceRegistry.lookup(sourceRuntimeId).entry === entry &&
        sourceRuntimeEntryEnabled(entry) && appSourceSettingsStore.revisionForSource(entry.sourceId) === settingsRevision
      // A source may already have the chapter catalog in its detail response.
      const work = await this.fetchSourceRuntimeDetail(entry, mangaId, comic, settingsRevision)
      if (!isCurrent()) throw new Error('source_chapters_cancelled')
      const fetchedChapters = await this.fetchSourceRuntimeChapters(entry, mangaId, comic.sourcePath, isCurrent, work?.chapterContext)
      if (!isCurrent()) throw new Error('source_chapters_cancelled')
      const detail = work?.detail
      // A network check can overlap a removal or a user edit. Merge into the
      // live shelf entry and never recreate a removed or migrated favorite.
      const liveComic = this.libraryStore.getComic(comic.id)
      if (liveComic === undefined || !sameComicIdentity(comic, liveComic)) {
        return this.skippedResult(comic, previousChapterCount, AppStrings.get('library_update_no_new_chapters'))
      }
      const identity = reconcileSourceChapterIdentity(liveComic, mangaId, fetchedChapters,
        () => this.protectedChapterIds?.(liveComic), entry.websitePolicy?.chapterIdentity)
      const remoteChapters = identity.chapters
      const identityChanged = identity.removedDuplicateIds.length > 0
      const currentComic = identityChanged ? copyComicShell(liveComic, 'shallow') : liveComic
      if (identityChanged) {
        currentComic.chapters = identity.storedChapters
        currentComic.chapterCount = identity.storedChapters.length
        currentComic.updatedAt = Date.now()
      }
      const remoteIds = remoteChapters.map((chapter: MangaChapterItem): string => chapter.id)
      const previousCatalog = currentComic.sourceMetadata?.sharedChapterIds
      const localIds = new Set(previousCatalog ?? currentComic.chapters.map((chapter: Chapter): string => chapter.id))
      const firstCatalog = previousCatalog === undefined && currentComic.chapters.length === 0
      const addedChapterCount = new Set<string>(remoteIds.filter(
        (chapterId: string): boolean => !localIds.has(chapterId))).size
      if (addedChapterCount === 0 || firstCatalog) {
        const nextComic = copyComicShell(currentComic, 'clone_chapters')
        const now = Date.now()
        const storedIds = new Set<string>(nextComic.chapters.map((chapter: Chapter): string => chapter.id))
        const directoryMissing = remoteIds.some((id: string): boolean => !storedIds.has(id))
        if (directoryMissing) nextComic.chapters = mergeSourceChapters(currentComic, remoteChapters, now)
        const catalogChanged = setCompleteSourceChapterCatalog(nextComic, remoteIds, now)
        const publicationChanged = applySourcePublicationMetadata(nextComic, detail, this.refreshWorkInfo)
        if (publicationChanged) nextComic.updatedAt = now
        const metadataChanged = enrichSourceChapterMetadata(nextComic, remoteChapters) || catalogChanged ||
          identityChanged || directoryMissing || publicationChanged
        if (metadataChanged) {
          stage(nextComic, liveComic)
        }
        return {
          comicId: comic.id,
          providerKind: providerKindForComic(comic),
          sourceKey: sourceKeyForComic(comic),
          status: 'unchanged',
          metadataChanged,
          previousChapterCount,
          newChapterCount: nextComic.chapterCount,
          message: AppStrings.get('library_update_no_new_chapters'),
        }
      }
      const now = Date.now()
      const mergedChapters = mergeSourceChapters(currentComic, remoteChapters, now)
      const updated = updatedComicWithChapters(currentComic, mergedChapters, now)
      setCompleteSourceChapterCatalog(updated, remoteIds, now)
      applySourcePublicationMetadata(updated, detail, this.refreshWorkInfo)
      stage(updated, liveComic)
      return {
        comicId: comic.id,
        providerKind: providerKindForComic(comic),
        sourceKey: sourceKeyForComic(comic),
        status: 'updated',
        previousChapterCount,
        newChapterCount: mergedChapters.length,
        addedChapterCount,
        message: AppStrings.get('library_update_found_new_chapters')
          .replace('%s', `${addedChapterCount}`),
      }
    } catch (error) {
      const e = error as Error
      return {
        comicId: comic.id,
        providerKind: providerKindForComic(comic),
        sourceKey: sourceKeyForComic(comic),
        status: 'failed',
        previousChapterCount,
        newChapterCount: previousChapterCount,
        message: safeLibraryUpdateFailureCode(e.message),
      }
    }
  }

  private async fetchSourceRuntimeDetail(entry: SourceRuntimeRegistryEntry, mangaId: string,
    comic: Comic, settingsRevision: string): Promise<SourceMangaDetailResponse | undefined> {
    const checks = recentPublicationChecks.get(entry)
    const cached = checks?.get(comic.id)
    const canReuseStatus = !this.refreshWorkInfo && entry.authentication === undefined
    if (canReuseStatus && cached !== undefined && cached.mangaId === mangaId &&
      cached.mangaUrl === comic.sourcePath && cached.settingsRevision === settingsRevision &&
      cached.status === comic.sourceMetadata?.status) {
      const age = Date.now() - cached.checkedAt
      if (age >= 0 && age < LIBRARY_PUBLICATION_REUSE_MS) return undefined
    }
    try {
      const settings = appSourceSettingsStore.loadForSource(entry.sourceId)
      const work = await fetchSourceMangaDetail(entry, mangaId, comic.sourcePath, settings, 'library-update')
      const status = work.detail.status
      if (entry.authentication === undefined && status !== undefined && status !== MangaStatus.UNKNOWN &&
        appSourceSettingsStore.revisionForSource(entry.sourceId) === settingsRevision) {
        const currentChecks = recentPublicationChecks.get(entry) ?? new Map<string, LibraryPublicationCheck>()
        currentChecks.delete(comic.id)
        if (currentChecks.size >= LIBRARY_PUBLICATION_REUSE_LIMIT) {
          const oldest = currentChecks.keys().next()
          if (!oldest.done) currentChecks.delete(oldest.value)
        }
        currentChecks.set(comic.id, { mangaId, mangaUrl: comic.sourcePath, settingsRevision,
          status, checkedAt: Date.now() })
        recentPublicationChecks.set(entry, currentChecks)
      }
      return work
    } catch (_error) {
      // A failed optional detail request must not block valid chapter updates.
      DiagnosticLogger.debug('library_update', 'source_detail_unavailable', 'metadata_preserved=true')
      return undefined
    }
  }

  /** @throws 章节请求失败或目录不完整时向更新流程传播。 */
  private async fetchSourceRuntimeChapters(entry: SourceRuntimeRegistryEntry, mangaId: string, mangaUrl: string,
    isCurrent: () => boolean, chapterContext?: Record<string, Object>): Promise<MangaChapterItem[]> {
    const catalog = await resolveSourceChapterList(entry, mangaId, mangaUrl, isCurrent, chapterContext)
    if (!catalog.resolved) {
      throw new Error(catalog.reasonCode ?? 'source_chapters_incomplete')
    }
    return catalog.chapters
  }

  private async checkKomgaComic(comic: Comic, previousChapterCount: number,
    stage: StageLibraryUpdate): Promise<LibraryUpdateComicResult> {
    const remoteServerStore = this.remoteServerStore
    if (remoteServerStore === undefined) {
      return this.skippedResult(comic, previousChapterCount, AppStrings.get('library_update_skip_remote_library_unsupported'))
    }
    const seriesId = this.komgaSeriesIdForComic(comic)
    if (seriesId === undefined) {
      return this.skippedResult(comic, previousChapterCount, AppStrings.get('library_update_skip_missing_remote_resource_id'))
    }
    try {
      const record = await remoteServerStore.loadKomga()
      if (record === undefined || (comic.remoteServerId !== undefined && record.server.id !== comic.remoteServerId)) {
        return {
          comicId: comic.id,
          providerKind: providerKindForComic(comic),
          sourceKey: sourceKeyForComic(comic),
          status: 'failed',
          previousChapterCount,
          newChapterCount: previousChapterCount,
          message: safeLibraryUpdateFailureCode('server_unavailable'),
        }
      }
      const client = remoteServerStore.createKomgaClient(record)
      const books = await client.listBooksForSeries(seriesId)
      const remoteIds = books.map((book: KomgaBookDto): string => createKomgaChapterId(record.server.id, book.id))
      const localIds = comic.chapters.map((chapter: Chapter): string => chapter.id)
      const hasNewId = remoteIds.some((chapterId: string): boolean => !localIds.includes(chapterId))
      if (books.length <= previousChapterCount && !hasNewId) {
        const coverUri = await this.resolveKomgaCoverBackfillUri(comic, books, client)
        if (coverUri !== undefined) {
          stage(updatedComicWithOnlyCoverUri(comic, coverUri, Date.now()), comic)
          return {
            comicId: comic.id,
            providerKind: providerKindForComic(comic),
            sourceKey: sourceKeyForComic(comic),
            status: 'updated',
            previousChapterCount,
            newChapterCount: previousChapterCount,
            message: AppStrings.get('library_update_no_new_chapters'),
          }
        }
        return {
          comicId: comic.id,
          providerKind: providerKindForComic(comic),
          sourceKey: sourceKeyForComic(comic),
          status: 'unchanged',
          previousChapterCount,
          newChapterCount: previousChapterCount,
          message: AppStrings.get('library_update_no_new_chapters'),
        }
      }
      const now = Date.now()
      const chapters: Chapter[] = []
      let coverUri: string | undefined = undefined
      for (let index = 0; index < books.length; index += 1) {
        const book = books[index]
        const chapterId = createKomgaChapterId(record.server.id, book.id)
        const existing = comic.chapters.find((chapter: Chapter): boolean => chapter.id === chapterId)
        if (existing !== undefined && existing.pages.length > 0) {
          chapters.push(mapKomgaBookToChapter(record.server.id, book, comic.id, existing.pages, index, now))
          continue
        }
        const pageDtos = await client.listBookPages(book.id)
        if (coverUri === undefined && pageDtos.length > 0) {
          coverUri = client.getPageImageUrl(book.id, pageDtos[0].number, KomgaPageImageKind.THUMBNAIL)
        }
        const pages = pageDtos.map((page: KomgaPageDto) => {
          const mapped = mapKomgaPageToPage(record.server.id, book.id, comic.id, chapterId, page)
          mapped.uri = client.getPageImageUrl(book.id, page.number, KomgaPageImageKind.STREAM)
          return mapped
        })
        chapters.push(mapKomgaBookToChapter(record.server.id, book, comic.id, pages, index, now))
      }
      stage(updatedComicWithCoverUri(comic, chapters, now, coverUri), comic)
      return {
        comicId: comic.id,
        providerKind: providerKindForComic(comic),
        sourceKey: sourceKeyForComic(comic),
        status: 'updated',
        previousChapterCount,
        newChapterCount: chapters.length,
        message: AppStrings.get('library_update_found_new_chapters')
          .replace('%s', `${Math.max(chapters.length - previousChapterCount, 0)}`),
      }
    } catch (error) {
      const e = error as Error
      return {
        comicId: comic.id,
        providerKind: providerKindForComic(comic),
        sourceKey: sourceKeyForComic(comic),
        status: 'failed',
        previousChapterCount,
        newChapterCount: previousChapterCount,
        message: safeLibraryUpdateFailureCode(e.message),
      }
    }
  }

  private async resolveKomgaCoverBackfillUri(
    comic: Comic,
    books: KomgaBookDto[],
    client: KomgaClient,
  ): Promise<string | undefined> {
    if ((comic.coverUri?.trim() ?? '').length > 0) {
      return undefined
    }
    const remoteServerId = comic.remoteServerId
    if (remoteServerId === undefined || remoteServerId.trim().length === 0) {
      return undefined
    }
    for (let index = 0; index < books.length; index += 1) {
      const book = books[index]
      const chapterId = createKomgaChapterId(remoteServerId, book.id)
      const existing = comic.chapters.find((chapter: Chapter): boolean => chapter.id === chapterId)
      if (existing !== undefined && existing.pages.length > 0) {
        let firstPageIndex = existing.pages[0].index
        for (let pageIndex = 1; pageIndex < existing.pages.length; pageIndex += 1) {
          firstPageIndex = Math.min(firstPageIndex, existing.pages[pageIndex].index)
        }
        return client.getPageImageUrl(book.id, Math.max(0, firstPageIndex) + 1, KomgaPageImageKind.THUMBNAIL)
      }
      const pages = await client.listBookPages(book.id)
      if (pages.length > 0) {
        return client.getPageImageUrl(book.id, pages[0].number, KomgaPageImageKind.THUMBNAIL)
      }
    }
    return undefined
  }

  private komgaSeriesIdForComic(comic: Comic): string | undefined {
    if (comic.remoteResourceId !== undefined && comic.remoteResourceId.trim().length > 0) {
      return comic.remoteResourceId
    }
    const marker = ':series:'
    const markerIndex = comic.id.indexOf(marker)
    if (markerIndex >= 0 && comic.id.length > markerIndex + marker.length) {
      return comic.id.substring(markerIndex + marker.length)
    }
    return undefined
  }

  private kavitaSeriesIdForComic(comic: Comic): number | undefined {
    let raw = ''
    if (comic.remoteResourceId !== undefined && comic.remoteResourceId.trim().length > 0) {
      raw = comic.remoteResourceId
    } else {
      const marker = ':series:'
      const markerIndex = comic.id.indexOf(marker)
      if (markerIndex >= 0 && comic.id.length > markerIndex + marker.length) {
        raw = comic.id.substring(markerIndex + marker.length)
      }
    }
    const parsed = Number.parseInt(raw, 10)
    if (!Number.isFinite(parsed) || parsed <= 0) {
      return undefined
    }
    return parsed
  }

  private kavitaVolumeChapters(volumes: KavitaVolumeDto[]): KavitaChapterDto[] {
    const chapters: KavitaChapterDto[] = []
    volumes.forEach((volume: KavitaVolumeDto) => {
      if (volume.chapters !== undefined) {
        volume.chapters.forEach((chapter: KavitaChapterDto) => {
          if (chapters.find((item: KavitaChapterDto): boolean => item.id === chapter.id) === undefined) {
            chapters.push(chapter)
          }
        })
      }
    })
    return chapters.sort((left: KavitaChapterDto, right: KavitaChapterDto): number => {
      const leftIndex = left.sortOrder === undefined ? left.minNumber === undefined ? left.id : left.minNumber : left.sortOrder
      const rightIndex = right.sortOrder === undefined ? right.minNumber === undefined ? right.id : right.minNumber : right.sortOrder
      return leftIndex - rightIndex
    })
  }

  private async checkKavitaComic(comic: Comic, previousChapterCount: number,
    stage: StageLibraryUpdate): Promise<LibraryUpdateComicResult> {
    const remoteServerStore = this.remoteServerStore
    if (remoteServerStore === undefined) {
      return this.skippedResult(comic, previousChapterCount, AppStrings.get('library_update_skip_remote_library_unsupported'))
    }
    const seriesId = this.kavitaSeriesIdForComic(comic)
    if (seriesId === undefined) {
      return this.skippedResult(comic, previousChapterCount, AppStrings.get('library_update_skip_missing_remote_resource_id'))
    }
    try {
      const record = await remoteServerStore.loadKavita()
      if (record === undefined || (comic.remoteServerId !== undefined && record.server.id !== comic.remoteServerId)) {
        return {
          comicId: comic.id,
          providerKind: providerKindForComic(comic),
          sourceKey: sourceKeyForComic(comic),
          status: 'failed',
          previousChapterCount,
          newChapterCount: previousChapterCount,
          message: safeLibraryUpdateFailureCode('server_unavailable'),
        }
      }
      const client = remoteServerStore.createKavitaClient(record)
      const chapterDtos = this.kavitaVolumeChapters(await client.listVolumes(seriesId))
      const remoteIds = chapterDtos.map((chapter: KavitaChapterDto): string => createKavitaChapterId(record.server.id, chapter.id))
      const localIds = comic.chapters.map((chapter: Chapter): string => chapter.id)
      const hasNewId = remoteIds.some((chapterId: string): boolean => !localIds.includes(chapterId))
      if (chapterDtos.length <= previousChapterCount && !hasNewId) {
        return {
          comicId: comic.id,
          providerKind: providerKindForComic(comic),
          sourceKey: sourceKeyForComic(comic),
          status: 'unchanged',
          previousChapterCount,
          newChapterCount: previousChapterCount,
          message: AppStrings.get('library_update_no_new_chapters'),
        }
      }
      const now = Date.now()
      const chapters: Chapter[] = []
      for (let index = 0; index < chapterDtos.length; index += 1) {
        const chapterDto = chapterDtos[index]
        const chapterId = createKavitaChapterId(record.server.id, chapterDto.id)
        const existing = comic.chapters.find((chapter: Chapter): boolean => chapter.id === chapterId)
        if (existing !== undefined && existing.pages.length > 0) {
          chapters.push(mapKavitaChapterToChapter(record.server.id, chapterDto, comic.id, existing.pages, undefined, now))
          continue
        }
        const pageCount = chapterDto.pages === undefined ? 0 : chapterDto.pages
        const pages: Page[] = []
        for (let pageIndex = 0; pageIndex < pageCount; pageIndex += 1) {
          pages.push(mapKavitaPageToPage(
            record.server.id,
            chapterDto.id,
            comic.id,
            chapterId,
            pageIndex,
            client.buildReaderImageUrl(chapterDto.id, pageIndex),
          ))
        }
        chapters.push(mapKavitaChapterToChapter(record.server.id, chapterDto, comic.id, pages, undefined, now))
      }
      stage(updatedComicWithChapters(comic, chapters, now), comic)
      return {
        comicId: comic.id,
        providerKind: providerKindForComic(comic),
        sourceKey: sourceKeyForComic(comic),
        status: 'updated',
        previousChapterCount,
        newChapterCount: chapters.length,
        message: AppStrings.get('library_update_found_new_chapters')
          .replace('%s', `${Math.max(chapters.length - previousChapterCount, 0)}`),
      }
    } catch (error) {
      const e = error as Error
      return {
        comicId: comic.id,
        providerKind: providerKindForComic(comic),
        sourceKey: sourceKeyForComic(comic),
        status: 'failed',
        previousChapterCount,
        newChapterCount: previousChapterCount,
        message: safeLibraryUpdateFailureCode(e.message),
      }
    }
  }

  private async checkOpdsComic(comic: Comic, previousChapterCount: number,
    stage: StageLibraryUpdate): Promise<LibraryUpdateComicResult> {
    const remoteServerStore = this.remoteServerStore
    if (remoteServerStore === undefined) {
      return this.skippedResult(comic, previousChapterCount, AppStrings.get('library_update_skip_remote_library_unsupported'))
    }
    if (comic.remoteResourceId === undefined || comic.remoteResourceId.trim().length === 0) {
      return this.skippedResult(comic, previousChapterCount, AppStrings.get('library_update_skip_missing_remote_resource_id'))
    }
    try {
      const record = await remoteServerStore.loadOpds()
      if (record === undefined || (comic.remoteServerId !== undefined && record.server.id !== comic.remoteServerId)) {
        return {
          comicId: comic.id,
          providerKind: providerKindForComic(comic),
          sourceKey: sourceKeyForComic(comic),
          status: 'failed',
          previousChapterCount,
          newChapterCount: previousChapterCount,
          message: safeLibraryUpdateFailureCode('server_unavailable'),
        }
      }
      const client = remoteServerStore.createOpdsClient(record)
      const catalog = await client.fetchCatalog(comic.sourcePath)
      const publication = catalog.publications.find((item: OpdsBookDto): boolean => item.id === comic.remoteResourceId)
      if (publication === undefined) {
        return this.skippedResult(comic, previousChapterCount, AppStrings.get('library_update_skip_missing_remote_resource_id'))
      }
      let images = mapOpdsPublicationToImages(publication)
      const manifestLink = this.findOpdsManifestLink(publication)
      if (manifestLink !== undefined) {
        const manifestImages = await client.fetchPublicationImages(manifestLink.href)
        if (manifestImages.length > 0) {
          images = manifestImages
        }
      }
      if (images.length === 0) {
        return this.skippedResult(comic, previousChapterCount, AppStrings.get('opds_no_direct_images'))
      }
      const existingChapter = comic.chapters.length > 0 ? comic.chapters[0] : undefined
      const chapterId = existingChapter?.id ?? `opds:${record.server.id}:chapter:${createLibraryUpdateStableHash(publication.id + catalog.feedUrl)}`
      const pages = images.map((image: OpdsImageDto, index: number): Page => {
        const name = image.title === undefined || image.title.length === 0 ? `page-${index + 1}` : image.title
        return {
          id: `${chapterId}:page:${index + 1}`,
          comicId: comic.id,
          chapterId,
          index,
          fileName: name,
          uri: image.href,
          sortKey: normalizeSortKey(name),
        }
      })
      const now = Date.now()
      const chapter: Chapter = {
        id: chapterId,
        comicId: comic.id,
        title: publication.title,
        index: 0,
        sourcePath: catalog.feedUrl,
        sortKey: normalizeSortKey(publication.title),
        pages,
        pageCount: pages.length,
        createdAt: existingChapter?.createdAt ?? now,
        updatedAt: now,
      }
      if (existingChapter !== undefined &&
        existingChapter.pageCount === pages.length &&
        existingChapter.title === publication.title &&
        existingChapter.pages.every((page: Page, index: number): boolean => page.uri === pages[index]?.uri)) {
        return {
          comicId: comic.id,
          providerKind: providerKindForComic(comic),
          sourceKey: sourceKeyForComic(comic),
          status: 'unchanged',
          previousChapterCount,
          newChapterCount: previousChapterCount,
          message: AppStrings.get('library_update_no_new_chapters'),
        }
      }
      stage(updatedComicWithChapters(comic, [chapter], now), comic)
      return {
        comicId: comic.id,
        providerKind: providerKindForComic(comic),
        sourceKey: sourceKeyForComic(comic),
        status: 'updated',
        previousChapterCount,
        newChapterCount: 1,
        message: AppStrings.get('library_update_found_new_chapters')
          .replace('%s', `${Math.max(1 - previousChapterCount, 0)}`),
      }
    } catch (error) {
      const e = error as Error
      return {
        comicId: comic.id,
        providerKind: providerKindForComic(comic),
        sourceKey: sourceKeyForComic(comic),
        status: 'failed',
        previousChapterCount,
        newChapterCount: previousChapterCount,
        message: safeLibraryUpdateFailureCode(e.message),
      }
    }
  }

  private findOpdsManifestLink(publication: OpdsBookDto): OpdsLink | undefined {
    return publication.links.find((link: OpdsLink): boolean => {
      const type = link.type === undefined ? '' : link.type.toLocaleLowerCase()
      return link.kind === OpdsLinkKind.SELF &&
        (type.indexOf('json') >= 0 || type.indexOf('divina') >= 0 || type.indexOf('webpub') >= 0)
    })
  }

  private async checkWebDavComic(comic: Comic, previousChapterCount: number,
    stage: StageLibraryUpdate): Promise<LibraryUpdateComicResult> {
    const remoteServerStore = this.remoteServerStore
    if (remoteServerStore === undefined) {
      return this.skippedResult(comic, previousChapterCount, AppStrings.get('library_update_skip_remote_library_unsupported'))
    }
    if (comic.remoteResourceId === undefined || comic.remoteResourceId.trim().length === 0) {
      return this.skippedResult(comic, previousChapterCount, AppStrings.get('library_update_skip_missing_remote_resource_id'))
    }
    try {
      const record = await remoteServerStore.loadWebDav()
      if (record === undefined || (comic.remoteServerId !== undefined && record.server.id !== comic.remoteServerId)) {
        return {
          comicId: comic.id,
          providerKind: providerKindForComic(comic),
          sourceKey: sourceKeyForComic(comic),
          status: 'failed',
          previousChapterCount,
          newChapterCount: previousChapterCount,
          message: safeLibraryUpdateFailureCode('server_unavailable'),
        }
      }
      const client = remoteServerStore.createWebDavClient(record)
      const pathSegments = this.webDavPathSegmentsForComic(client.buildUrl([]), comic.remoteResourceId)
      const resources = await client.propfind(pathSegments, 1)
      const images = resources
        .filter((resource: DavResource): boolean => {
          return !resource.isCollection && resource.candidateKind === DavComicCandidateKind.IMAGE_FILE
        })
        .sort((left: DavResource, right: DavResource): number => compareNaturalPath(this.webDavResourceName(left), this.webDavResourceName(right)))
      if (images.length === 0) {
        return this.skippedResult(comic, previousChapterCount, AppStrings.get('common_no_images_to_add'))
      }
      const existingChapter = comic.chapters.length > 0 ? comic.chapters[0] : undefined
      const directoryUrl = client.buildUrl(pathSegments)
      const chapterId = existingChapter?.id ?? `webdav:${record.server.id}:chapter:${createLibraryUpdateStableHash(directoryUrl)}`
      const pages = images.map((resource: DavResource, index: number): Page => {
        const name = this.webDavResourceName(resource)
        return {
          id: `${chapterId}:page:${index + 1}`,
          comicId: comic.id,
          chapterId,
          index,
          fileName: name,
          uri: client.getResourceUrl(resource),
          sortKey: normalizeSortKey(name),
          byteSize: resource.contentLength,
        }
      })
      const now = Date.now()
      const chapter: Chapter = {
        id: chapterId,
        comicId: comic.id,
        title: comic.title,
        index: 0,
        sourcePath: directoryUrl,
        sortKey: normalizeSortKey(comic.title),
        pages,
        pageCount: pages.length,
        createdAt: existingChapter?.createdAt ?? now,
        updatedAt: now,
      }
      if (existingChapter !== undefined &&
        existingChapter.pageCount === pages.length &&
        existingChapter.pages.every((page: Page, index: number): boolean => page.uri === pages[index]?.uri)) {
        return {
          comicId: comic.id,
          providerKind: providerKindForComic(comic),
          sourceKey: sourceKeyForComic(comic),
          status: 'unchanged',
          previousChapterCount,
          newChapterCount: previousChapterCount,
          message: AppStrings.get('library_update_no_new_chapters'),
        }
      }
      stage(updatedComicWithChapters(comic, [chapter], now), comic)
      return {
        comicId: comic.id,
        providerKind: providerKindForComic(comic),
        sourceKey: sourceKeyForComic(comic),
        status: 'updated',
        previousChapterCount,
        newChapterCount: 1,
        message: AppStrings.get('library_update_found_new_chapters')
          .replace('%s', `${Math.max(1 - previousChapterCount, 0)}`),
      }
    } catch (error) {
      const e = error as Error
      return {
        comicId: comic.id,
        providerKind: providerKindForComic(comic),
        sourceKey: sourceKeyForComic(comic),
        status: 'failed',
        previousChapterCount,
        newChapterCount: previousChapterCount,
        message: safeLibraryUpdateFailureCode(e.message),
      }
    }
  }

  private webDavPathSegmentsForComic(rootUrl: string, resourceUrl: string): string[] {
    const rootPath = readWebDavUrlPath(rootUrl).replace(/\/+$/, '')
    const resourcePath = readWebDavUrlPath(resourceUrl).replace(/\/+$/, '')
    if (resourcePath.length <= rootPath.length || !resourcePath.startsWith(rootPath)) {
      return []
    }
    return resourcePath
      .substring(rootPath.length)
      .split('/')
      .filter((segment: string): boolean => segment.length > 0)
      .map((segment: string): string => decodeURIComponent(segment))
  }

  private webDavResourceName(resource: DavResource): string {
    if (resource.displayname !== undefined && resource.displayname.length > 0) {
      return resource.displayname
    }
    const path = readWebDavUrlPath(resource.href)
    const trimmed = path.endsWith('/') ? path.substring(0, path.length - 1) : path
    const name = trimmed.split('/').pop()
    return name === undefined || name.length === 0 ? resource.href : decodeURIComponent(name)
  }

  private skippedResult(comic: Comic, previousChapterCount: number, message: string): LibraryUpdateComicResult {
    return {
      comicId: comic.id,
      providerKind: providerKindForComic(comic),
      sourceKey: sourceKeyForComic(comic),
      status: 'skipped',
      previousChapterCount,
      newChapterCount: previousChapterCount,
      message,
    }
  }
}
