import type { ReadingProgress } from './ComicModels'
import type { ChapterReadingState } from './ReaderSessionStore'
import type { SuwayomiPending } from './ReaderRdbStorage'
import type { SuwayomiChapter, SuwayomiChapterPatch } from '../remote/SuwayomiModels'

// Suwayomi lastReadAt is in whole seconds and tracks page turns only.
// A newer remote page wins a delayed offline write. Explicit read / bookmark
// edits have no such timestamp and are merged independently, including false.
export function suwayomiPatch(change: SuwayomiPending, remote: SuwayomiChapter): SuwayomiChapterPatch {
  const patch: SuwayomiChapterPatch = {}
  if (change.page !== undefined && change.page !== remote.lastPageRead &&
    Number(remote.lastReadAt) * 1000 <= (change.pageTime ?? 0) &&
    (remote.pageCount <= 0 || change.page < remote.pageCount)) patch.lastPageRead = change.page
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
  if (pending?.page === undefined && Number.isSafeInteger(timestamp) && timestamp > 0 &&
    remote.pageCount > 0 && remote.lastPageRead < remote.pageCount &&
    (!saved || timestamp >= Math.floor(saved.updatedAt / 1000) * 1000)) {
    const index = remote.lastPageRead
    if (!saved || saved.pageIndex !== index || saved.totalPages !== remote.pageCount || timestamp > saved.updatedAt) {
      position = { comicId, chapterId, pageId: chapterId + ':page:' + index, pageIndex: index, totalPages: remote.pageCount,
        progressRatio: (index + 1) / remote.pageCount, completed: isRead, updatedAt: timestamp, columnMode: saved?.columnMode }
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
