import { relationalStore } from '@kit.ArkData'
import { ComicSourceKind } from './ComicModels'
import type { Chapter } from './ComicModels'
import type { LibraryWorkReference } from './LibraryStore'
import { LocalRecord, textColumn } from './LocalDataRows'

export interface ProgressChapter {
  id: string
  occurrence: number
  index: number
  sortKey: string
  pageCount: number
  updatedAt: number
  loaded?: Chapter
}

export interface ProgressPage {
  id?: string
}

function compareChapters(a: ProgressChapter, b: ProgressChapter): number {
  return a.index !== b.index ? a.index - b.index : a.sortKey.localeCompare(b.sortKey)
}

// Komga consults exactly the first readable book, even when its identifier
// cannot be parsed. Kavita consults all readable chapters in the same order.
export function orderedProgressChapters(kind: ComicSourceKind, rows: ProgressChapter[]): ProgressChapter[] {
  if (kind === ComicSourceKind.KOMGA_REMOTE) {
    let first: ProgressChapter | undefined = undefined
    for (const row of rows) {
      if (row.pageCount > 0 && (first === undefined || compareChapters(row, first) < 0)) first = row
    }
    return first === undefined ? [] : [first]
  }
  return rows.filter((row: ProgressChapter): boolean => row.pageCount > 0).sort(compareChapters)
}

/** @throws 游标不完整时取消本次读取，不将残缺目录当作完整目录。 */
function readRows<T>(rows: relationalStore.ResultSet, decode: (record: LocalRecord) => T): T[] {
  const result: T[] = []
  try {
    while (rows.goToNextRow()) result.push(decode(new LocalRecord(rows)))
    if (result.length !== rows.rowCount) throw new Error('remote_progress_short_read')
    return result
  } finally {
    rows.close()
  }
}

/** @throws 查询失败时由前台同步保留当前阅读状态。 */
export function queryRemoteWorks(tx: relationalStore.Transaction): LibraryWorkReference[] {
  return readRows<LibraryWorkReference>(tx.querySqlSync(
      'SELECT comic_id, source_kind, remote_server_id FROM shelf_works_all WHERE source_kind IN (?, ?, ?) ORDER BY list_order',
      [ComicSourceKind.KOMGA_REMOTE, ComicSourceKind.KAVITA_REMOTE, ComicSourceKind.SUWAYOMI_REMOTE]),
    (row: LocalRecord): LibraryWorkReference => ({
      id: row.string(0), sourceKind: row.string(1) as ComicSourceKind, remoteServerId: row.text(2),
    }))
}

/** @throws 读取失败时跳过当前作品，不回到主线程读取全量页面。 */
export function queryRemoteChapters(tx: relationalStore.Transaction, work: LibraryWorkReference): ProgressChapter[] {
  const rows = tx.querySqlSync('SELECT c.chapter_id, c.chapter_occurrence, c.chapter_index, c.sort_key, ' +
    'c.page_count, c.updated_at FROM shelf_chapters c JOIN shelf_works_all w ON c.comic_id = w.comic_id ' +
    'WHERE w.comic_id = ? AND w.source_kind = ? AND w.remote_server_id IS ? ORDER BY c.list_order',
    [work.id, work.sourceKind, work.remoteServerId ?? null])
  const chapters = readRows<ProgressChapter>(rows, (row: LocalRecord): ProgressChapter => ({
    id: row.string(0), occurrence: row.long(1), index: row.long(2),
    sortKey: row.string(3), pageCount: row.long(4), updatedAt: row.long(5),
  }))
  return orderedProgressChapters(work.sourceKind, chapters)
}

// Preserve the exact chapter occurrence and stored page order. A missing page
// ID was legal in a metadata-only chapter. A replaced chapter is not a match.
/** @throws 等待远端期间作品或章节已变更时放弃过期结果。 */
export function queryRemotePage(tx: relationalStore.Transaction, work: LibraryWorkReference, chapter: ProgressChapter,
  pageIndex: number): ProgressPage {
  const rows = tx.querySqlSync('SELECT (SELECT p.page_id FROM shelf_pages p WHERE p.comic_id = c.comic_id ' +
    'AND p.chapter_id = c.chapter_id AND p.chapter_occurrence = c.chapter_occurrence ' +
    'ORDER BY p.list_order LIMIT 1 OFFSET ?) FROM shelf_chapters c JOIN shelf_works_all w ON c.comic_id = w.comic_id ' +
    'WHERE w.comic_id = ? AND w.source_kind = ? AND w.remote_server_id IS ? AND c.chapter_id = ? ' +
    'AND c.chapter_occurrence = ? AND c.page_count = ? AND c.updated_at = ?',
    [pageIndex, work.id, work.sourceKind, work.remoteServerId ?? null, chapter.id, chapter.occurrence,
      chapter.pageCount, chapter.updatedAt])
  try {
    if (!rows.goToNextRow()) throw new Error('remote_progress_chapter_replaced')
    return { id: textColumn(rows, 0) }
  } finally {
    rows.close()
  }
}
