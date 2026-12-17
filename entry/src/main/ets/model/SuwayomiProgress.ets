import type { ReadingProgress } from './ComicModels'
import type { ChapterReadingState } from './ReaderSessionStore'
import type { SuwayomiPending } from './ReaderRdbStorage'
import type { SuwayomiChapter, SuwayomiChapterPatch } from '../remote/SuwayomiModels'

// A Mihon restore can import the last page and timestamp before Suwayomi
// fetches the total. Use the reader's existing unknown-total convention (0)
// and resolve/clamp the saved index only against this chapter's page list.
export function hasSuwayomiPosition(timestamp: number, index: number, pages: number): boolean {
  return Number.isSafeInteger(timestamp) && timestamp > 0 && Number.isSafeInteger(index) && index >= 0 &&
    Number.isSafeInteger(pages) && (pages <= 0 || index < pages)
}

function ownsTurn(change: SuwayomiPending, remote: SuwayomiChapter): boolean {
  const remoteTime = Number(remote.lastReadAt) * 1000
  const previousTurn = change.acknowledgedPage === remote.lastPageRead && change.acknowledgedTime === remoteTime
  return previousTurn || remoteTime <= (change.pageTime ?? 0)
}

// An omitted page can mean either a newer Web turn or a temporary change
// in the number of pages. Only the former supersedes the local edit.
export function deferSuwayomiPage(change: SuwayomiPending, remote: SuwayomiChapter): boolean {
  if (change.page === undefined || change.page === 0 || change.page < remote.pageCount) return false
  if (remote.pageCount > 0 && remote.lastPageRead >= remote.pageCount) return true
  // A Mihon import can already have a valid saved index before the count
  // is known. Read that position, but don't write a positive index yet.
  // Suwayomi clamps it to zero and timestamps the clamped value as a turn.
  return ownsTurn(change, remote) && (change.page !== remote.lastPageRead || Number(remote.lastReadAt) === 0)
}

// Suwayomi lastReadAt is in whole seconds and tracks page turns only.
// A newer remote page wins a delayed offline write. Explicit read / bookmark
// edits have no such timestamp and are merged independently, including false.
export function suwayomiPatch(change: SuwayomiPending, remote: SuwayomiChapter): SuwayomiChapterPatch {
  const patch: SuwayomiChapterPatch = {}
  const remoteTime = Number(remote.lastReadAt) * 1000
  // An untouched chapter and one opened at page 1 both use index zero.
  // A real page edit must establish lastReadAt once, even on that first
  // page. A later readback, or a flag edit alone, must not stamp it again.
  const firstVisit = change.page === 0 && remoteTime === 0 && (change.pageTime ?? 0) > 0
  if (change.page !== undefined && (change.page !== remote.lastPageRead || firstVisit) &&
    ownsTurn(change, remote) &&
    !deferSuwayomiPage(change, remote)) patch.lastPageRead = change.page
  if (change.read !== undefined && change.read !== remote.isRead) patch.isRead = change.read
  if (change.bookmarked !== undefined && change.bookmarked !== remote.isBookmarked) patch.isBookmarked = change.bookmarked
  return patch
}

export function mergeSuwayomiChapter(comicId: string, chapterId: string, remote: SuwayomiChapter,
  old?: Readonly<ChapterReadingState>, pending?: SuwayomiPending): ChapterReadingState | undefined {
  const isRead = pending?.read ?? remote.isRead
  const bookmarked = pending?.bookmarked ?? remote.isBookmarked
  const saved = old?.position
  let position = saved
  const timestamp = Number(remote.lastReadAt) * 1000
  if (pending?.page === undefined && hasSuwayomiPosition(timestamp, remote.lastPageRead, remote.pageCount) &&
    (!saved || timestamp >= Math.floor(saved.updatedAt / 1000) * 1000)) {
    const index = remote.lastPageRead
    const pages = remote.pageCount > 0 ? remote.pageCount :
      saved && saved.totalPages > index ? saved.totalPages : 0
    if (!saved || saved.pageIndex !== index || saved.totalPages !== pages || timestamp > saved.updatedAt) {
      position = { comicId, chapterId, pageId: chapterId + ':page:' + index, pageIndex: index, totalPages: pages,
        progressRatio: pages > 0 ? (index + 1) / pages : 0, completed: isRead, updatedAt: timestamp, columnMode: saved?.columnMode }
    }
  }
  if (position && position.completed !== isRead) position = withCompletion(position, isRead)
  if (position === saved && (old?.isRead === true) === isRead && (old?.bookmarked === true) === bookmarked) return undefined
  return { comicId, chapterId, isRead, bookmarked, position, updatedAt: position?.updatedAt ?? old?.updatedAt ?? Date.now() }
}

function withCompletion(source: ReadingProgress, completed: boolean): ReadingProgress {
  return { comicId: source.comicId, chapterId: source.chapterId, pageIndex: source.pageIndex, pageId: source.pageId,
    totalPages: source.totalPages, progressRatio: source.progressRatio, columnMode: source.columnMode,
    updatedAt: source.updatedAt, completed }
}
