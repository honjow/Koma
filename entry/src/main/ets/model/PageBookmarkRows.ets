import { BackupRestoreActivity } from './BackupRestoreActivity'
import { matchesBookmarkImage, removeBookmarkImages } from './PageBookmarkFiles'
import { PRIVATE_FOOTPRINT_WORK } from './FootprintScope'
import { relationalStore } from '@kit.ArkData'
import { collectLocalRows, LocalDataReader, textColumn } from './LocalDataRows'
import { PageBookmark, canChangePageBookmarks } from './PageBookmark'
import { writeUserRecords } from './UserKeyedRecords'

export const BOOKMARK_FIELDS = 'id, comic_id, chapter_id, chapter_title, chapter_index, page_key, page_url_hash, ' +
  'entry_path, source_index, page_count, dhash, note, created_at, updated_at'

/** @throws 游标读取错误交给调用方处理。 */
export function readPageBookmark(row: relationalStore.ResultSet): PageBookmark {
  return { id: row.getString(0), comicId: row.getString(1), chapterId: row.getString(2), chapterTitle: row.getString(3),
    chapterIndex: row.getLong(4), pageKey: row.getString(5), pageUrlHash: row.getString(6), entryPath: row.getString(7),
    sourceIndex: row.getLong(8), pageCount: row.getLong(9), dhash: textColumn(row, 10), note: row.getString(11),
    createdAt: row.getLong(12), updatedAt: row.getLong(13) }
}

/** @throws 查询失败时不显示失效的记录。 */
export function pageBookmarksFor(store: LocalDataReader, comicId: string, accessible: boolean): PageBookmark[] {
  if (!accessible || !comicId) return []
  return collectLocalRows(store.querySqlSync('SELECT ' + BOOKMARK_FIELDS +
    ', thumb_path FROM reader_page_bookmarks WHERE comic_id = ? AND (private_pending = 0 OR EXISTS (' +
    PRIVATE_FOOTPRINT_WORK + 'reader_page_bookmarks.comic_id)) ORDER BY created_at DESC, id', [comicId]),
    (row: relationalStore.ResultSet): PageBookmark => {
      const mark = readPageBookmark(row)
      if (matchesBookmarkImage(mark.id, textColumn(row, 14))) mark.thumbPath = row.getString(14)
      return mark
    })
}

/** @throws 主键或锚点冲突时回滚整个写入。 */
export function putPageBookmark(store: relationalStore.RdbStore, mark: PageBookmark, pending: boolean = false,
  localThumb?: string): void {
  store.executeSync('INSERT INTO reader_page_bookmarks (' + BOOKMARK_FIELDS + ', private_pending, thumb_path) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
    [mark.id, mark.comicId, mark.chapterId, mark.chapterTitle, mark.chapterIndex, mark.pageKey, mark.pageUrlHash,
      mark.entryPath, mark.sourceIndex, mark.pageCount, mark.dhash ?? null, mark.note, mark.createdAt, mark.updatedAt, pending ? 1 : 0,
      localThumb ?? null])
}

// The menu captures an explicit intent. Replayed deletes never turn into inserts.
/** @throws 提交失败时保留原来的书签与图片。 */
export function changePageBookmark(store: relationalStore.RdbStore, mark: PageBookmark, remove: boolean,
  accessible: boolean, incognito: boolean): boolean {
  if (!canChangePageBookmarks(accessible, incognito)) return false
  writeUserRecords(store, (): void => {
    if (remove) {
      store.executeSync('DELETE FROM reader_page_bookmarks WHERE comic_id = ? AND id = ?', [mark.comicId, mark.id])
    } else {
      putPageBookmark(store, mark)
    }
  })
  return true
}

// The gallery can outlive a refresh. Verify the entire selection against the
// visible work before deleting anything, then retire JPEGs only after commit.
/** @throws 选中项已失效或提交失败时保留全部书签与图片。 */
export function removePageBookmarks(store: relationalStore.RdbStore, filesDir: string, comicId: string,
  marks: PageBookmark[], accessible: boolean, incognito: boolean): boolean {
  if (!comicId || !marks.length || !canChangePageBookmarks(accessible, incognito) ||
    BackupRestoreActivity.isRestoring()) return false
  const ids = new Set<string>()
  writeUserRecords(store, (): void => {
    const visible = new Map<string, PageBookmark>()
    for (const row of pageBookmarksFor(store, comicId, accessible)) visible.set(row.id, row)
    for (const mark of marks) {
      const row = visible.get(mark.id)
      if (mark.comicId !== comicId || !row || row.updatedAt !== mark.updatedAt ||
        row.chapterId !== mark.chapterId || row.sourceIndex !== mark.sourceIndex ||
        row.pageKey !== mark.pageKey || row.pageUrlHash !== mark.pageUrlHash || row.entryPath !== mark.entryPath) {
        throw new Error('page_bookmark_stale')
      }
      ids.add(mark.id)
    }
    for (const id of ids) {
      store.executeSync('DELETE FROM reader_page_bookmarks WHERE comic_id = ? AND id = ?', [comicId, id])
    }
  })
  removeBookmarkImages(filesDir, Array.from(ids))
  return true
}
