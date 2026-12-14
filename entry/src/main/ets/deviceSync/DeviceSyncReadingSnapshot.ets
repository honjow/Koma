import { PersistedComic, PersistedChapter, PersistedLibraryStoreDocument, readLibraryStoreDocument } from '../model/LibraryPersistence'
import type { LibraryReadingMetadata } from '../model/LibraryRdbStorage'
import { AppFilesReaderSessionPersistenceAdapter, ChapterReadingState, ReaderSessionDocumentSnapshot } from '../model/ReaderSessionStore'
import { ReadingProgress } from '../model/ComicModels'
import { SourceReadHistoryEntry } from '../model/SourceReaderSession'
import { sourceLibraryComicId } from '../model/SourceLibraryComic'
import { SyncFact } from './DeviceSyncFacts'
import {
  syncCoverAddress, syncGroupVisibleValue, syncKey, syncKeyParts, syncReadingIdentity, syncReadingPosition,
  syncReadingRecent, SyncPositionValue, SyncRecentValue,
} from './DeviceSyncData'
import { emptySyncLibrary, shelfSourceCover, SyncSourceIdentity } from './DeviceSyncShelfApply'
import { deviceSyncActionCaptureKey, deviceSyncCaptureKey, SyncReadingCapture } from './DeviceSyncSignals'
import { DATABASE_READING_REVISION_PREFIX, SyncLocalValue } from './DeviceSyncStorage'
import { syncDigest, syncRowsDigest } from './DeviceSyncWire'

export interface SyncLocalReadingWork extends SyncSourceIdentity {
  comic?: PersistedComic
  shelf?: LibraryReadingMetadata
  history?: SourceReadHistoryEntry
}

export function rememberReadingMetadata(result: Map<string, SyncLocalReadingWork>, shelf: LibraryReadingMetadata): void {
  result.set(shelf.comicId, { source: shelf.source, work: shelf.work, shelf })
}

export function validDate(date: number): number {
  const now = Date.now()
  return Number.isFinite(date) && date >= 0 ? Math.min(Math.round(date), now + 24 * 60 * 60 * 1000) : 0
}

export function rememberLibraryIdentity(result: Map<string, SyncLocalReadingWork>, comic: PersistedComic): void {
  const source = comic.sourceRuntimeId
  const work = comic.remoteResourceId
  if (source !== undefined && work !== undefined) result.set(comic.id, { source, work, comic })
}

export function rememberChapterIdentity(result: Map<string, SyncLocalReadingWork>, chapter: ChapterReadingState): void {
  const identity = chapter.sourceIdentity
  if (identity !== undefined && !result.has(chapter.comicId) &&
    syncReadingIdentity(identity.source, identity.work) && sourceLibraryComicId(identity.source, identity.work) === chapter.comicId) {
    result.set(chapter.comicId, { source: identity.source, work: identity.work })
  }
}

export function rememberHistoryIdentity(result: Map<string, SyncLocalReadingWork>, entry: SourceReadHistoryEntry): void {
  result.set(entry.comicId, { source: entry.sourceId, work: entry.mangaId, history: entry,
    comic: result.get(entry.comicId)?.comic, shelf: result.get(entry.comicId)?.shelf })
}

export function rememberFactIdentity(result: Map<string, SyncLocalReadingWork>, fact: SyncFact): void {
  const parts = syncKeyParts(fact.key)
  const id = sourceLibraryComicId(parts[1], parts[2])
  if (!result.has(id)) result.set(id, { source: parts[1], work: parts[2] })
}

export function recentFromLocal(source: string, chapter: string, date: number, page: number | undefined,
  work?: SyncLocalReadingWork): SyncRecentValue {
  const history = work?.history
  const comic = work?.comic
  const shelf = work?.shelf
  const chapterTitle = history?.chapterId === chapter ? history.chapterTitle : undefined
  return syncReadingRecent(source, chapter, validDate(date), history?.title ?? shelf?.title ?? comic?.title ?? source,
    history?.sourceName ?? shelf?.sourceName ?? comic?.sourceMetadata?.sourceName ?? source,
    chapterTitle ?? (shelf?.chapterId === chapter ? shelf?.chapterTitle : undefined) ??
      comic?.chapters.find((row: PersistedChapter): boolean => row.id === chapter)?.title ?? '',
    page, history?.mangaUrl ?? shelf?.path ?? comic?.sourcePath)
}

function row(values: SyncLocalValue[], key: string[], value: string | boolean | Object): void {
  values.push({ key: syncKey(key), value: JSON.stringify(value) })
}

function knownValue(facts: Map<string, SyncFact>, key: string): string | undefined {
  const fact = facts.get(key)
  return fact === undefined ? undefined : syncGroupVisibleValue('reading', fact)
}

/** The persisted chapter/page is sufficient for export. Source package and
 * account checks belong to opening the chapter on each device. */
export function appendReadingProgress(values: SyncLocalValue[], progress: ReadingProgress,
  identities: Map<string, SyncLocalReadingWork>, facts: Map<string, SyncFact>): number {
  const identity = identities.get(progress.comicId)
  if (identity === undefined || !syncReadingIdentity(identity.source, identity.work, progress.chapterId)) {
    return 1
  }
  const recentKey = syncKey(['recent', identity.source, identity.work])
  const cover = syncCoverAddress(identity.shelf?.cover) ?? shelfSourceCover(identity.comic) ?? syncCoverAddress(identity.history?.coverUri)
  if (cover !== undefined) row(values, ['cover', identity.source, identity.work], cover)
  const known = knownValue(facts, recentKey)
  const saved = known === undefined ? undefined : JSON.parse(known) as SyncRecentValue
  if (known !== undefined && saved?.chapter === progress.chapterId && saved.date === validDate(progress.updatedAt)) {
    values.push({ key: recentKey, value: known })
    return 0
  }
  const position = syncReadingPosition(progress.pageIndex, progress.totalPages)
  row(values, ['recent', identity.source, identity.work],
    recentFromLocal(identity.source, progress.chapterId, progress.updatedAt, position?.page, identity))
  return 0
}

export function appendReadingChapter(values: SyncLocalValue[], chapter: ChapterReadingState,
  identities: Map<string, SyncLocalReadingWork>, facts: Map<string, SyncFact>): void {
  const identity = identities.get(chapter.comicId)
  if (identity === undefined || !syncReadingIdentity(identity.source, identity.work, chapter.chapterId)) return
  const suffix = [identity.source, identity.work, chapter.chapterId]
  const positionKey = syncKey(['position'].concat(suffix))
  const known = chapter.position === undefined ? undefined : knownValue(facts, positionKey)
  const saved = known === undefined ? undefined : JSON.parse(known) as SyncPositionValue
  const position = chapter.position === undefined ? undefined :
    syncReadingPosition(chapter.position.pageIndex, chapter.position.totalPages, chapter.position.updatedAt)
  if (position !== undefined) {
    if (known !== undefined && saved?.page === position.page && saved.total === position.total) {
      values.push({ key: positionKey, value: known })
    } else {
      row(values, ['position'].concat(suffix), position)
    }
  }
  if (chapter.isRead || knownValue(facts, syncKey(['read'].concat(suffix))) === 'false') {
    row(values, ['read'].concat(suffix), chapter.isRead)
  }
  if (chapter.bookmarked === true || knownValue(facts, syncKey(['bookmark'].concat(suffix))) === 'false') {
    row(values, ['bookmark'].concat(suffix), chapter.bookmarked === true)
  }
}

/** Reading sync needs work identity and chapter labels, never the shelf's page tables.
 * @throws 阅读书架摘要计算失败时向同步流程传播。 */
export function readingLibrarySnapshot(library: PersistedLibraryStoreDocument,
  reading: ReaderSessionDocumentSnapshot): string {
  const ids = new Set<string>()
  reading.progress.forEach(row => ids.add(row.comicId))
  reading.chapters.forEach(row => ids.add(row.comicId))
  reading.sourceHistory.forEach(row => ids.add(row.comicId))
  const comics: PersistedComic[] = library.comics.filter(comic => ids.has(comic.id)).map((comic: PersistedComic): PersistedComic => ({
    id: comic.id, title: comic.title, sourceKind: comic.sourceKind, sourcePath: comic.sourcePath,
    sourceRuntimeId: comic.sourceRuntimeId, remoteServerId: comic.remoteServerId,
    remoteResourceId: comic.remoteResourceId, coverUri: comic.coverUri, sourceCoverUri: comic.sourceCoverUri,
    sourceMetadata: comic.sourceMetadata === undefined ? undefined : { sourceName: comic.sourceMetadata.sourceName },
    sortTitle: '', preferredDirection: comic.preferredDirection,
    chapters: comic.chapters.map((chapter: PersistedChapter): PersistedChapter => ({ id: chapter.id, comicId: comic.id, title: chapter.title,
      index: 0, sourcePath: '', sortKey: '', pages: [], pageCount: 0, createdAt: 0, updatedAt: 0 })),
    chapterCount: 0, pageCount: 0, createdAt: 0, updatedAt: 0, lastImportedAt: 0,
  }))
  return syncRowsDigest(comics)
}

export interface SyncProjectedReadingSnapshot {
  valueChunks: string[]
  skipped: number
  revision: string
  historyKeys: string[]
  protectionChunks: string[]
}

// Keep receipt matching on the live owner. Only conditional keys cross the
// worker boundary, never the edit payloads, observations or version arrays.
export interface SyncReadingProtection {
  receipt: string
  key: string
  id?: string
  history?: string
  read?: string
}

export function protectReadingPosition(row: SyncReadingCapture): SyncReadingProtection {
  return {
    receipt: deviceSyncCaptureKey(row), id: row.id,
    key: syncKey(['position', row.source, row.work, row.chapterId]),
    history: syncKey(['recent', row.source, row.work]),
    read: row.complete ? syncKey(['read', row.source, row.work, row.chapterId]) : undefined,
  }
}

function readingProtectionChunks(reading: ReaderSessionDocumentSnapshot, space?: string): string[] {
  const chunks: string[] = []
  const rows: SyncReadingProtection[] = []
  const emit = (item: SyncReadingProtection): void => {
    rows.push(item)
    if (rows.length === 64) {
      chunks.push(JSON.stringify(rows))
      rows.length = 0
    }
  }
  for (const row of reading.syncPositions ?? []) {
    if (row.space === space) emit(protectReadingPosition(row))
  }
  for (const row of reading.syncActions ?? []) {
    if (row.space !== space) continue
    const receipt = deviceSyncActionCaptureKey(row)
    for (const edit of row.edits) emit({ receipt, key: edit.key })
  }
  if (rows.length > 0) chunks.push(JSON.stringify(rows))
  return chunks
}

/** Keep persisted chapter objects and key validation on the same worker.
 * Return the wire rows in bounded text chunks instead of the parsed document.
 * @throws 快照读取或摘要计算失败时向同步流程传播。 */
export function buildSyncReadingSnapshot(directory: string, rawLibrary: string | null, rawReading: string | null,
  side: string, archive: string, factChunks: string[], space?: string): SyncProjectedReadingSnapshot {
  const library = rawLibrary === null ? emptySyncLibrary() : readLibraryStoreDocument(rawLibrary)
  const reading = new AppFilesReaderSessionPersistenceAdapter(directory).loadSnapshot(rawReading)
  const identities = new Map<string, SyncLocalReadingWork>()
  for (const comic of library.comics) rememberLibraryIdentity(identities, comic)
  return projectReadingRows(reading, identities, factChunks,
    syncDigest([readingLibrarySnapshot(library, reading), rawReading ?? '', side, archive].join('')), space)
}

/** @throws 阅读记录摘要计算失败时向同步流程传播。 */
export function readingRowsRevision(reading: ReaderSessionDocumentSnapshot): string {
  return syncDigest([syncRowsDigest(reading.progress), syncRowsDigest(reading.sourceHistory),
    syncRowsDigest(reading.remoteHistory ?? []), syncRowsDigest(reading.chapters),
    syncRowsDigest(reading.readingSessions ?? []), syncRowsDigest(reading.syncPositions ?? []),
    syncRowsDigest(reading.syncActions ?? [])].join(':'))
}

/** @throws 阅读快照摘要计算失败时向同步流程传播。 */
export function databaseReadingRevision(works: LibraryReadingMetadata[], reading: ReaderSessionDocumentSnapshot,
  side: string, archive: string): string {
  return databaseReadingShelfRevision(works) + syncDigest(readingRowsRevision(reading) + side + archive)
}

/** @throws 阅读书架摘要计算失败时向同步流程传播。 */
export function databaseReadingShelfRevision(works: LibraryReadingMetadata[]): string {
  return DATABASE_READING_REVISION_PREFIX + syncRowsDigest(works) + ':'
}

/** @throws 阅读快照投影或摘要计算失败时向同步流程传播。 */
export function projectDatabaseReading(works: LibraryReadingMetadata[], reading: ReaderSessionDocumentSnapshot,
  side: string, archive: string, factChunks: string[], space?: string): SyncProjectedReadingSnapshot {
  const identities = new Map<string, SyncLocalReadingWork>()
  for (const shelf of works) rememberReadingMetadata(identities, shelf)
  return projectReadingRows(reading, identities, factChunks, databaseReadingRevision(works, reading, side, archive), space)
}

function projectReadingRows(reading: ReaderSessionDocumentSnapshot, identities: Map<string, SyncLocalReadingWork>,
  factChunks: string[], revision: string, space?: string): SyncProjectedReadingSnapshot {
  for (const chapter of reading.chapters) rememberChapterIdentity(identities, chapter)
  for (const entry of reading.sourceHistory) rememberHistoryIdentity(identities, entry)
  const facts = new Map<string, SyncFact>()
  for (const chunk of factChunks) {
    for (const fact of JSON.parse(chunk) as SyncFact[]) {
      rememberFactIdentity(identities, fact)
      facts.set(fact.key, fact)
    }
  }
  const values: SyncLocalValue[] = []
  const valueChunks: string[] = []
  const flush = (): void => {
    if (values.length >= 64) valueChunks.push(JSON.stringify(values.splice(0, 64)))
  }
  let skipped = 0
  for (const progress of reading.progress) {
    skipped += appendReadingProgress(values, progress, identities, facts)
    flush()
  }
  for (const chapter of reading.chapters) {
    appendReadingChapter(values, chapter, identities, facts)
    flush()
  }
  if (values.length > 0) valueChunks.push(JSON.stringify(values))
  return { valueChunks, skipped, revision,
    historyKeys: reading.sourceHistory.map((entry: SourceReadHistoryEntry): string =>
      syncKey(['recent', entry.sourceId, entry.mangaId])),
    protectionChunks: readingProtectionChunks(reading, space) }
}
