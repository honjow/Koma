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
import { retainSuwayomiChapters, suwayomiComic, suwayomiId } from '../remote/SuwayomiModels'
import { PrivateLibraryRequestError } from '../remote/PrivateLibraryRequest'
import { privateLibraryReasonKey } from './PrivateLibraryFeedback'
import { KomgaClient } from '../remote/KomgaClient'
import {
  KavitaChapterDto,
  KavitaVolumeDto,
  createKavitaChapterId,
  mapKavitaChapterToChapter,
  mapKavitaPageToPage,
} from '../remote/KavitaModels'
import {
  LibraryPublicationStatusCache,
  sharedLibraryPublicationStatusCache,
} from './LibraryPublicationStatusCache'
import { KavitaClient } from '../remote/KavitaClient'
import { OpdsClient } from '../remote/OpdsParser'
import { SuwayomiClient } from '../remote/SuwayomiClient'
import { WebDavLibraryClient } from './WebDavLibraryClient'
import {
  RemoteServerStore,
  KomgaServerRecord,
  KavitaServerRecord,
  WebDavServerRecord,
  OpdsServerRecord,
} from './RemoteServerStore'
import { OpdsBookDto, OpdsImageDto, OpdsParseResult } from '../remote/OpdsModels'
import { DavResource } from '../remote/WebDavModels'
import {
  LocalLibraryRefreshComicResult,
  LocalLibraryRefreshService,
} from './LocalLibraryRefreshService'

import { countLibraryUpdateNewChapters, LibraryUpdateComicResult, LibraryUpdateProviderKind,
  isSuwayomiUpdateFailure, LibraryUpdateSummary, safeLibraryUpdateFailureCode, summarizeResults } from './LibraryUpdateReport'

export { enrichSourceChapterMetadata } from './SourceChapterMetadata'
export { countLibraryUpdateNewChapters, LibraryUpdateComicResult, LibraryUpdateProviderKind, LibraryUpdateProviderSummary,
  LibraryUpdateResultStatus, LibraryUpdateSummary, LibraryUpdateTotals, summarizeLibraryUpdateProviders, summarizeResults } from './LibraryUpdateReport'

// Leave capacity in the shared source worker pool for interactive requests.
const LIBRARY_UPDATE_PROVIDER_CONCURRENCY: number = 5
const LIBRARY_UPDATE_TOTAL_CONCURRENCY: number = 10
const LIBRARY_UPDATE_SOURCE_CONCURRENCY_MAX: number = 10

interface LibraryUpdateGroup {
  key: string
  indices: number[]
  cursor: number
  active: number
  limit: number
}

function previousChapterCountForComic(comic: Comic): number {
  return comic.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE
    ? comic.sourceMetadata?.sharedChapterIds?.length ?? comic.chapterCount
    : (comic.chapters.length > 0 ? comic.chapters.length : comic.chapterCount)
}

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
  if (comic.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE) return 'suwayomi'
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
  private resolveSourceConcurrency?: (sourceRuntimeId: string) => number
  private publicationStatusCache?: LibraryPublicationStatusCache
  private batchRemoteCacheActive: boolean = false
  private batchKomgaRecord?: Promise<KomgaServerRecord | undefined>
  private batchKomgaClient?: KomgaClient
  private batchKomgaClientRecord?: KomgaServerRecord
  private batchKavitaRecord?: Promise<KavitaServerRecord | undefined>
  private batchKavitaClient?: KavitaClient
  private batchKavitaClientRecord?: KavitaServerRecord
  private batchSuwayomiClients?: Map<string, Promise<SuwayomiClient>>
  private batchWebDavRecord?: Promise<WebDavServerRecord | undefined>
  private batchWebDavClient?: WebDavLibraryClient
  private batchWebDavClientRecord?: WebDavServerRecord
  private batchOpdsRecord?: Promise<OpdsServerRecord | undefined>
  private batchOpdsClient?: OpdsClient
  private batchOpdsClientRecord?: OpdsServerRecord
  private batchOpdsCatalogs?: Map<string, Promise<OpdsParseResult>>

  constructor(
    libraryStore: LibraryStore,
    sourceRegistry: SourceRuntimeRegistry,
    persistenceService?: LibraryStorePersistenceService,
    remoteServerStore?: RemoteServerStore,
    protectedChapterIds?: (comic: Comic) => Set<string> | undefined,
    skipComic?: (comic: Comic) => string | undefined,
    refreshWorkInfo: boolean = false,
    resolveSourceConcurrency?: (sourceRuntimeId: string) => number,
    publicationCacheDir?: string,
  ) {
    this.libraryStore = libraryStore
    this.sourceRegistry = sourceRegistry
    this.persistenceService = persistenceService
    this.remoteServerStore = remoteServerStore
    this.protectedChapterIds = protectedChapterIds
    this.skipComic = skipComic
    this.refreshWorkInfo = refreshWorkInfo
    this.resolveSourceConcurrency = resolveSourceConcurrency
    if (publicationCacheDir !== undefined && publicationCacheDir.length > 0) {
      this.publicationStatusCache = sharedLibraryPublicationStatusCache(publicationCacheDir)
    }
  }

  flushPublicationStatusCache(): void {
    this.publicationStatusCache?.flush()
  }

  private publicationCache(): LibraryPublicationStatusCache {
    if (this.publicationStatusCache === undefined) {
      this.publicationStatusCache = new LibraryPublicationStatusCache()
    }
    return this.publicationStatusCache
  }

  private sourceConcurrencyFor(sourceRuntimeId: string): number {
    if (this.resolveSourceConcurrency === undefined) return 1
    const raw = this.resolveSourceConcurrency(sourceRuntimeId)
    if (typeof raw !== 'number' || !Number.isFinite(raw)) return 1
    return Math.min(LIBRARY_UPDATE_SOURCE_CONCURRENCY_MAX, Math.max(1, Math.round(raw)))
  }

  private resetBatchRemoteCache(active: boolean): void {
    this.batchRemoteCacheActive = active
    this.batchKomgaRecord = undefined
    this.batchKomgaClient = undefined
    this.batchKomgaClientRecord = undefined
    this.batchKavitaRecord = undefined
    this.batchKavitaClient = undefined
    this.batchKavitaClientRecord = undefined
    this.batchSuwayomiClients = undefined
    this.batchWebDavRecord = undefined
    this.batchWebDavClient = undefined
    this.batchWebDavClientRecord = undefined
    this.batchOpdsRecord = undefined
    this.batchOpdsClient = undefined
    this.batchOpdsClientRecord = undefined
    this.batchOpdsCatalogs = undefined
  }

  private loadKomgaForBatch(store: RemoteServerStore): Promise<KomgaServerRecord | undefined> {
    if (!this.batchRemoteCacheActive) return store.loadKomga()
    if (this.batchKomgaRecord === undefined) {
      const pending = store.loadKomga()
      this.batchKomgaRecord = pending
      pending.catch((): void => {
        if (this.batchKomgaRecord === pending) this.batchKomgaRecord = undefined
      })
    }
    return this.batchKomgaRecord
  }

  private komgaClientForBatch(store: RemoteServerStore, record: KomgaServerRecord): KomgaClient {
    if (!this.batchRemoteCacheActive) return store.createKomgaClient(record)
    if (this.batchKomgaClient === undefined || this.batchKomgaClientRecord !== record) {
      this.batchKomgaClient = store.createKomgaClient(record)
      this.batchKomgaClientRecord = record
    }
    return this.batchKomgaClient
  }

  private loadKavitaForBatch(store: RemoteServerStore): Promise<KavitaServerRecord | undefined> {
    if (!this.batchRemoteCacheActive) return store.loadKavita()
    if (this.batchKavitaRecord === undefined) {
      const pending = store.loadKavita()
      this.batchKavitaRecord = pending
      pending.catch((): void => {
        if (this.batchKavitaRecord === pending) this.batchKavitaRecord = undefined
      })
    }
    return this.batchKavitaRecord
  }

  private kavitaClientForBatch(store: RemoteServerStore, record: KavitaServerRecord): KavitaClient {
    if (!this.batchRemoteCacheActive) return store.createKavitaClient(record)
    if (this.batchKavitaClient === undefined || this.batchKavitaClientRecord !== record) {
      this.batchKavitaClient = store.createKavitaClient(record)
      this.batchKavitaClientRecord = record
    }
    return this.batchKavitaClient
  }

  private suwayomiClientForBatch(store: RemoteServerStore, serverId: string): Promise<SuwayomiClient> {
    if (!this.batchRemoteCacheActive) return store.suwayomiClient(serverId)
    if (this.batchSuwayomiClients === undefined) {
      this.batchSuwayomiClients = new Map<string, Promise<SuwayomiClient>>()
    }
    const existing = this.batchSuwayomiClients.get(serverId)
    if (existing !== undefined) return existing
    const clients = this.batchSuwayomiClients
    const pending = store.suwayomiClient(serverId)
    clients.set(serverId, pending)
    pending.catch((): void => {
      if (clients.get(serverId) === pending) clients.delete(serverId)
    })
    return pending
  }

  private loadWebDavForBatch(store: RemoteServerStore): Promise<WebDavServerRecord | undefined> {
    if (!this.batchRemoteCacheActive) return store.loadWebDav()
    if (this.batchWebDavRecord === undefined) {
      const pending = store.loadWebDav()
      this.batchWebDavRecord = pending
      pending.catch((): void => {
        if (this.batchWebDavRecord === pending) this.batchWebDavRecord = undefined
      })
    }
    return this.batchWebDavRecord
  }

  private webDavClientForBatch(store: RemoteServerStore, record: WebDavServerRecord): WebDavLibraryClient {
    if (!this.batchRemoteCacheActive) return store.createWebDavClient(record)
    if (this.batchWebDavClient === undefined || this.batchWebDavClientRecord !== record) {
      this.batchWebDavClient = store.createWebDavClient(record)
      this.batchWebDavClientRecord = record
    }
    return this.batchWebDavClient
  }

  private loadOpdsForBatch(store: RemoteServerStore): Promise<OpdsServerRecord | undefined> {
    if (!this.batchRemoteCacheActive) return store.loadOpds()
    if (this.batchOpdsRecord === undefined) {
      const pending = store.loadOpds()
      this.batchOpdsRecord = pending
      pending.catch((): void => {
        if (this.batchOpdsRecord === pending) this.batchOpdsRecord = undefined
      })
    }
    return this.batchOpdsRecord
  }

  private opdsClientForBatch(store: RemoteServerStore, record: OpdsServerRecord): OpdsClient {
    if (!this.batchRemoteCacheActive) return store.createOpdsClient(record)
    if (this.batchOpdsClient === undefined || this.batchOpdsClientRecord !== record) {
      this.batchOpdsClient = store.createOpdsClient(record)
      this.batchOpdsClientRecord = record
    }
    return this.batchOpdsClient
  }

  private opdsCatalogForBatch(serverId: string, client: OpdsClient, feedUrl: string): Promise<OpdsParseResult> {
    if (!this.batchRemoteCacheActive) return client.fetchCatalog(feedUrl)
    if (this.batchOpdsCatalogs === undefined) {
      this.batchOpdsCatalogs = new Map<string, Promise<OpdsParseResult>>()
    }
    const key = `${serverId}|${feedUrl}`
    const existing = this.batchOpdsCatalogs.get(key)
    if (existing !== undefined) return existing
    const catalogs = this.batchOpdsCatalogs
    const pending = client.fetchCatalog(feedUrl)
    catalogs.set(key, pending)
    pending.catch((): void => {
      if (catalogs.get(key) === pending) catalogs.delete(key)
    })
    return pending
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

    this.resetBatchRemoteCache(true)
    try {
      // Group works by provider so busy sources do not crowd out other providers,
      // while allowing source-runtime groups to run up to their configured limit.
      const byProvider = new Map<string, LibraryUpdateGroup>()
      const useConfiguredConcurrency = this.resolveSourceConcurrency !== undefined
      const maxTotal = useConfiguredConcurrency ? LIBRARY_UPDATE_TOTAL_CONCURRENCY : LIBRARY_UPDATE_PROVIDER_CONCURRENCY
      comics.forEach((comic: Comic, index: number): void => {
        const skipReason = this.skipComic?.(comic)
        if (skipReason !== undefined) {
          results[index] = this.skippedResult(comic, previousChapterCountForComic(comic), skipReason)
          return
        }
        const provider = providerKindForComic(comic)
        const key = provider === 'source_runtime' ? `source:${comic.sourceRuntimeId}` : provider
        let group = byProvider.get(key)
        if (group === undefined) {
          const limit = useConfiguredConcurrency && provider === 'source_runtime'
            ? this.sourceConcurrencyFor(comic.sourceRuntimeId ?? '')
            : 1
          group = { key, indices: [index], cursor: 0, active: 0, limit }
          byProvider.set(key, group)
        } else {
          group.indices.push(index)
        }
      })
      const groups = Array.from(byProvider.values()).sort((left: LibraryUpdateGroup, right: LibraryUpdateGroup): number =>
        right.indices.length - left.indices.length)

      let interrupted = false
      let activeTotal = 0
      const errors: Error[] = []
      const inFlight = new Set<Promise<void>>()

      const pickNextGroup = (): LibraryUpdateGroup | undefined => {
        let best: LibraryUpdateGroup | undefined = undefined
        for (let i = 0; i < groups.length; i += 1) {
          const group = groups[i]
          if (group.cursor >= group.indices.length || group.active >= group.limit) continue
          if (best === undefined ||
            group.active < best.active ||
            (group.active === best.active &&
              (group.indices.length - group.cursor) > (best.indices.length - best.cursor))) {
            best = group
          }
        }
        return best
      }

      const launchAvailable = (): void => {
        while (!interrupted && activeTotal < maxTotal) {
          if (restoreRevision !== BackupRestoreActivity.revision() || BackupRestoreActivity.isRestoring()) return
          const group = pickNextGroup()
          if (group === undefined) return
          const index = group.indices[group.cursor++]
          const comic = comics[index]
          const before = this.libraryStore.getComic(comic.id)
          if (before === undefined || !sameComicIdentity(comic, before)) {
            // A queued book may have left the shelf or moved to another source.
            results[index] = this.skippedResult(comic, comic.chapterCount, 'library_update_no_new_chapters')
            continue
          }
          group.active += 1
          activeTotal += 1
          let checkPromise: Promise<LibraryUpdateComicResult>
          try {
            checkPromise = this.checkComic(before, (after: Comic, base: Comic): void => {
              modified.set(index, { before: base, after })
            })
          } catch (error) {
            checkPromise = Promise.reject(error as Object)
          }
          const task = checkPromise.then((result: LibraryUpdateComicResult): void => {
            results[index] = result
          }, (error: Object): void => {
            interrupted = true
            if (errors.length === 0) {
              errors.push(error instanceof Error ? error : new Error(String(error)))
            }
          }).finally((): void => {
            group.active -= 1
            activeTotal -= 1
            inFlight.delete(task)
          })
          inFlight.add(task)
        }
      }

      // Network workers only prepare proposals. An unexpected failure drains
      // running requests and leaves the live shelf intact.
      launchAvailable()
      while (inFlight.size > 0) {
        await Promise.race(Array.from(inFlight))
        if (!interrupted) launchAvailable()
      }
      if (errors.length > 0) throw errors[0]
    } finally {
      this.resetBatchRemoteCache(false)
      this.publicationStatusCache?.flush()
    }
    await BackupRestoreActivity.runWrite(async (): Promise<void> => {
      if (restoreRevision !== BackupRestoreActivity.revision()) throw new Error('library_update_restore_interrupted')
      const applied: Comic[] = []
      modified.forEach((change: PreparedLibraryUpdate, index: number): void => {
        const current = this.libraryStore.getComic(change.before.id)
        const next = applyPreparedLibraryUpdate(change, current)
        if (next === undefined) {
          results[index] = this.skippedResult(change.before, change.before.chapterCount,
            'library_update_no_new_chapters')
          return
        }
        const result = results[index]
        if (result.status === 'updated' && result.addedChapterIds === undefined && change.before.chapters !== change.after.chapters) {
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
    const previousChapterCount = comic.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE
      ? comic.sourceMetadata?.sharedChapterIds?.length ?? comic.chapterCount
      : (comic.chapters.length > 0 ? comic.chapters.length : comic.chapterCount)
    const skipReason = this.skipComic?.(comic)
    if (skipReason !== undefined) {
      return this.skippedResult(comic, previousChapterCount, skipReason)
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
    if (comic.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE) {
      return this.checkSuwayomiComic(comic, previousChapterCount, stage)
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

  private async checkLocalLibraryComic(comic: Comic, previousChapterCount: number): Promise<LibraryUpdateComicResult> {
    const result: LocalLibraryRefreshComicResult =
      await new LocalLibraryRefreshService(this.libraryStore).checkLocalComicRefresh(comic)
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
        message: 'source_disabled',
      }
    }
    try {
      const entry = lookup.entry
      const settingsRevision = appSourceSettingsStore.revisionForSource(entry.sourceId)
      const isCurrent = (): boolean => this.sourceRegistry.lookup(sourceRuntimeId).entry === entry &&
        sourceRuntimeEntryEnabled(entry) && appSourceSettingsStore.revisionForSource(entry.sourceId) === settingsRevision
      // A source may already have the chapter catalog in its detail response.
      let work = await this.fetchSourceRuntimeDetail(entry, mangaId, comic, settingsRevision)
      if (!isCurrent()) throw new Error('source_chapters_cancelled')
      const fetchedChapters = await this.fetchSourceRuntimeChapters(entry, mangaId, comic.sourcePath, isCurrent, work?.chapterContext)
      if (!isCurrent()) throw new Error('source_chapters_cancelled')
      // A network check can overlap a removal or a user edit. Merge into the
      // live shelf entry and never recreate a removed or migrated favorite.
      const liveComic = this.libraryStore.getComic(comic.id)
      if (liveComic === undefined || !sameComicIdentity(comic, liveComic)) {
        return this.skippedResult(comic, previousChapterCount, 'library_update_no_new_chapters')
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
      if (work === undefined && addedChapterCount > 0 && !firstCatalog && isCurrent()) {
        work = await this.fetchSourceRuntimeDetail(entry, mangaId, comic, settingsRevision, true)
        if (!isCurrent()) throw new Error('source_chapters_cancelled')
      }
      const detail = work?.detail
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
    comic: Comic, settingsRevision: string, forceFetch: boolean = false): Promise<SourceMangaDetailResponse | undefined> {
    const cache = this.publicationCache()
    if (!forceFetch && cache.canSkipDetail(entry, comic, mangaId, settingsRevision, this.refreshWorkInfo, Date.now())) {
      return undefined
    }
    try {
      const settings = appSourceSettingsStore.loadForSource(entry.sourceId)
      const work = this.resolveSourceConcurrency !== undefined
        ? await fetchSourceMangaDetail(entry, mangaId, comic.sourcePath, settings, 'library-update', undefined, true,
          this.sourceConcurrencyFor(entry.sourceId))
        : await fetchSourceMangaDetail(entry, mangaId, comic.sourcePath, settings, 'library-update', undefined, true)
      if (appSourceSettingsStore.revisionForSource(entry.sourceId) === settingsRevision) {
        cache.recordDetailResult(entry, comic, mangaId, settingsRevision, work, Date.now())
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
    const catalog = this.resolveSourceConcurrency !== undefined
      ? await resolveSourceChapterList(entry, mangaId, mangaUrl, isCurrent, chapterContext, undefined, true,
        this.sourceConcurrencyFor(entry.sourceId))
      : await resolveSourceChapterList(entry, mangaId, mangaUrl, isCurrent, chapterContext, undefined, true)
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
      const record = await this.loadKomgaForBatch(remoteServerStore)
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
      const client = this.komgaClientForBatch(remoteServerStore, record)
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

  private async checkSuwayomiComic(comic: Comic, previousChapterCount: number,
    stage: StageLibraryUpdate): Promise<LibraryUpdateComicResult> {
    const result: LibraryUpdateComicResult = { comicId: comic.id, providerKind: 'suwayomi',
      sourceKey: sourceKeyForComic(comic), previousChapterCount, newChapterCount: previousChapterCount,
      status: 'failed', message: safeLibraryUpdateFailureCode('server_unavailable') }
    if (!this.remoteServerStore || !comic.remoteServerId) return result
    try {
      const client = await this.suwayomiClientForBatch(this.remoteServerStore, comic.remoteServerId)
      const id = suwayomiId(comic.id, client.serverId, 'manga')
      if (String(id) !== comic.remoteResourceId) return result
      const details = await client.details(id, true, false)
      const live = this.libraryStore.getComic(comic.id)
      if (!live || !sameComicIdentity(comic, live)) {
        return this.skippedResult(comic, previousChapterCount, 'library_update_no_new_chapters')
      }
      const next = suwayomiComic(client.serverId, details, live)
      const previous = live.sourceMetadata?.sharedChapterIds ?? live.chapters.map((chapter: Chapter): string => chapter.id)
      const known = new Set<string>(previous)
      const added = next.chapters.filter((chapter: Chapter): boolean => !known.has(chapter.id))
      const changed = previous.length !== next.chapters.length ||
        next.chapters.some((chapter: Chapter, index: number): boolean => chapter.id !== previous[index])
      if (changed) {
        // As with ordinary source refreshes, retained local rows are separate
        // from the current server snapshot used for the next update count.
        retainSuwayomiChapters(next, live)
        stage(next, live)
      }
      if (added.length === 0) {
        result.status = 'unchanged'
        result.newChapterCount = next.chapterCount
        result.metadataChanged = changed
        result.message = AppStrings.get('library_update_no_new_chapters')
        return result
      }
      result.status = 'updated'
      result.newChapterCount = next.chapterCount
      // A chapter already downloaded from detail may be in the local rows
      // even though this is its first appearance in a complete shelf update.
      result.addedChapterIds = added.map((chapter: Chapter): string => chapter.id)
      result.addedChapterCount = added.length
      result.message = AppStrings.format('library_update_found_new_chapters', added.length)
    } catch (error) {
      const reason = error instanceof PrivateLibraryRequestError ? privateLibraryReasonKey(error) : ''
      result.message = isSuwayomiUpdateFailure(reason) ? reason : safeLibraryUpdateFailureCode((error as Error).message)
    }
    return result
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
      const record = await this.loadKavitaForBatch(remoteServerStore)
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
      const client = this.kavitaClientForBatch(remoteServerStore, record)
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
      const record = await this.loadOpdsForBatch(remoteServerStore)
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
      const client = this.opdsClientForBatch(remoteServerStore, record)
      const catalog = await this.opdsCatalogForBatch(record.server.id, client, comic.sourcePath)
      const publication = catalog.publications.find((item: OpdsBookDto): boolean => item.id === comic.remoteResourceId)
      if (publication === undefined) {
        return this.skippedResult(comic, previousChapterCount, AppStrings.get('library_update_skip_missing_remote_resource_id'))
      }
      const images = await client.readingPages(publication)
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
      const record = await this.loadWebDavForBatch(remoteServerStore)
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
      const client = this.webDavClientForBatch(remoteServerStore, record)
      // Refresh the very same directory and page order used in the reader.
      // An unrelated base URL must not silently replace a book with the server root.
      const pathSegments = client.relativeSegments(comic.remoteResourceId)
      if (pathSegments === undefined) throw new Error('remote_history_server_mismatch')
      const images = (await client.readDirectory(pathSegments)).images
      if (images.length === 0) {
        return this.skippedResult(comic, previousChapterCount, AppStrings.get('common_no_images_to_add'))
      }
      const existingChapter = comic.chapters.length > 0 ? comic.chapters[0] : undefined
      const directoryUrl = client.buildUrl(pathSegments)
      const chapterId = existingChapter?.id ?? `webdav:${record.server.id}:chapter:${createLibraryUpdateStableHash(directoryUrl)}`
      const pages = images.map((resource: DavResource, index: number): Page => {
        const name = resource.displayname ?? resource.href
        return {
          id: `${chapterId}:page:${index + 1}`,
          comicId: comic.id,
          chapterId,
          index,
          fileName: name,
          uri: client.getResourceUrl(resource),
          sortKey: resource.pageSortKey ?? normalizeSortKey(name),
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
