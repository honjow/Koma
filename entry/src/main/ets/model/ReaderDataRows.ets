import type { relationalStore } from '@kit.ArkData'
import { syncCoverAddress, syncReadingWorkAddress } from '../deviceSync/DeviceSyncData'
import type { ReaderSeriesFormat, ReadingProgress } from './ComicModels'
import type { ChapterReadingState, ChapterStateLookup } from './ReaderSessionStore'
import type { ReadingSessionRecord } from './ReadingStatistics'
import type { SourceReadHistoryEntry } from './SourceReaderSession'
import type { RemoteHistoryKind, RemoteReadHistoryEntry } from './RemoteReaderSession'
import { booleanColumn, booleanValue, collectLocalRows, integerColumn, LocalColumnValue, LocalDataReader, LocalDataRows, LocalRowBlocks, realColumn,
  textColumn } from './LocalDataRows'

const POSITION_FIELDS: string[] = ['page_id', 'page_index', 'total_pages', 'progress_ratio', 'completed', 'saved_at', 'column_mode']

function positionValues(position: ReadingProgress | undefined): LocalColumnValue[] {
  return [position?.pageId ?? null, position?.pageIndex ?? null, position?.totalPages ?? null,
    position?.progressRatio ?? null, booleanValue(position?.completed), position?.updatedAt ?? null,
    position?.columnMode ?? null]
}

/** @throws 游标读取失败时向查询调用者传播，不以缺省进度替代。 */
function positionFromRow(row: relationalStore.ResultSet, offset: number, comicId: string, chapterId: string): ReadingProgress {
  return {
    comicId,
    chapterId,
    pageId: textColumn(row, offset),
    pageIndex: integerColumn(row, offset + 1) as number,
    totalPages: integerColumn(row, offset + 2) as number,
    progressRatio: realColumn(row, offset + 3) as number,
    completed: booleanColumn(row, offset + 4) as boolean,
    updatedAt: integerColumn(row, offset + 5) as number,
    columnMode: textColumn(row, offset + 6) as 'odd_left' | 'even_left' | undefined,
  }
}

class ScopedReaderRows<T> {
  protected readonly table: string
  protected readonly shared: LocalDataRows<T>
  protected readonly local: LocalDataRows<T>
  private readonly combined: LocalDataRows<T>
  private readonly key: (row: T) => LocalColumnValue[]

  constructor(table: string, rows: (table: string, order: string) => LocalDataRows<T>,
    key: (row: T) => LocalColumnValue[]) {
    this.table = table
    this.shared = rows(table, 'rowid')
    this.local = rows(table + '_local', 'rowid')
    this.combined = rows(table + '_all', 'storage_order, comic_id')
    this.key = key
  }

  /** @throws 查询失败时向调用者传播。 */
  read(store: LocalDataReader, filter?: string, args?: LocalColumnValue[]): T[] {
    return this.combined.read(store, filter, args)
  }

  /** @throws 读取不完整时不允许调用方缓存缺失的章节。 */
  readComplete(store: LocalDataReader, filter?: string, args?: LocalColumnValue[]): T[] {
    return this.combined.readComplete(store, filter, args)
  }

  /** @throws 缓存未命中记录前须完成所有指定作品的读取。 */
  readWorks(reader: LocalDataReader, comicIds: string[]): T[] {
    const rows: T[] = []
    for (let index = 0; index < comicIds.length; index += 200) {
      const ids = comicIds.slice(index, index + 200)
      rows.push(...this.readComplete(reader, 'comic_id IN (' + ids.map((): string => '?').join(', ') + ')', ids))
    }
    return rows
  }

  /** @throws 查询失败时向调用者传播。 */
  readAsync(store: relationalStore.RdbStore, filter: string, args: LocalColumnValue[]): Promise<T[]> {
    return this.combined.readAsync(store, filter, args)
  }

  /** @throws 查询失败时向调用者传播。 */
  readShared(store: relationalStore.RdbStore): T[] {
    return this.shared.read(store)
  }

  /** Scope is already established for this exact work and chapter, even
   * after history is removed and the cloud row has no local source metadata.
   * @throws 查询或游标关闭失败时向调用者传播。 */
  hasSharedChapter(store: relationalStore.RdbStore, comicId: string, chapterId: string): boolean {
    const result = store.querySqlSync('SELECT 1 FROM ' + this.table +
      ' WHERE comic_id = ? AND chapter_id = ? LIMIT 1', [comicId, chapterId])
    try {
      return result.goToNextRow()
    } finally {
      result.close()
    }
  }

  /** @throws 写入或移除旧作用域记录失败时向调用者传播。 */
  put(store: relationalStore.RdbStore, row: T, share: boolean): void {
    const target = share ? this.shared : this.local
    const previous = share ? this.local : this.shared
    target.put(store, row)
    previous.remove(store, this.key(row))
  }

  /** @throws 删除记录失败时向调用者传播。 */
  remove(store: relationalStore.RdbStore, key: LocalColumnValue[]): void {
    this.shared.remove(store, key)
    this.local.remove(store, key)
  }

  /** @throws 导入记录失败时向事务所有者传播。 */
  async importRows(transaction: relationalStore.Transaction, rows: T[], share: (row: T) => boolean): Promise<void> {
    const shared: T[] = []
    const local: T[] = []
    const sharedOrder: number[] = []
    const localOrder: number[] = []
    // The combined read preserves the original order across both partitions.
    rows.forEach((row: T, index: number): void => {
      const portable = share(row)
      if (portable) {
        shared.push(row)
        sharedOrder.push(index + 1)
      } else {
        local.push(row)
        localOrder.push(index + 1)
      }
    })
    await this.shared.importRows(transaction, shared, sharedOrder)
    await this.local.importRows(transaction, local, localOrder)
  }

  /** @throws 替换记录失败时向调用者传播。 */
  replace(store: relationalStore.RdbStore, rows: T[], share: (row: T) => boolean): void {
    const shared: T[] = []
    const local: T[] = []
    for (const row of rows) (share(row) ? shared : local).push(row)
    this.shared.replace(store, shared)
    this.local.replace(store, local)
  }

  /** @throws 替换作品阅读数据失败时向事务所有者传播。 */
  async replaceWork(transaction: relationalStore.Transaction, comicId: string, rows: T[],
    share: (row: T) => boolean): Promise<void> {
    const shared: T[] = []
    const local: T[] = []
    for (const row of rows) (share(row) ? shared : local).push(row)
    await this.shared.replaceWorkRows(transaction, shared, comicId)
    await this.local.replaceWorkRows(transaction, local, comicId)
  }

  /** @throws 查询章节或关闭游标失败时向事务所有者传播。 */
  async sharedChapterIds(transaction: relationalStore.Transaction, comicId: string): Promise<Set<string>> {
    return new Set(collectLocalRows(await transaction.querySql('SELECT chapter_id FROM ' + this.table +
      ' WHERE comic_id = ?', [comicId]), (row: relationalStore.ResultSet): string => row.getString(0)))
  }
}

// Positions and source history have separate one-row-per-work keys. Keep each
// partition in scope order. Removing its last row can change the next rowid.
class ReaderWorkRows<T> extends ScopedReaderRows<T> {
  /** @throws 写入或清理任一侧失败时连同章节和回执一起回滚。 */
  writeWorks(store: relationalStore.RdbStore, ids: string[], values: Map<string, T>,
    share: (row: T) => boolean): void {
    const keys: string[] = []
    const rows: T[] = []
    let target: LocalDataRows<T> | undefined = undefined
    const flush = (): void => {
      if (keys.length === 0) return
      if (keys.length === 1) {
        if (target === undefined) this.remove(store, keys)
        else this.put(store, rows[0], target === this.shared)
      } else {
        if (target !== undefined) target.putMany(store, rows)
        const filter = ' WHERE comic_id IN (' + keys.map((): string => '?').join(', ') + ')'
        if (target !== this.shared) store.executeSync('DELETE FROM ' + this.table + filter, keys)
        if (target !== this.local) store.executeSync('DELETE FROM ' + this.table + '_local' + filter, keys)
      }
      keys.length = 0
      rows.length = 0
    }
    for (let i = 0; i < ids.length; i += 200) {
      const batch = ids.slice(i, i + 200)
      // Missing progress interleaved with writes would otherwise split every run.
      // Only skip deletes proven empty in both partitions inside this transaction.
      const missing = batch.filter((id: string): boolean => !values.has(id))
      let present: Set<string> | undefined = undefined
      if (missing.length > 1 && missing.length < batch.length) {
        const filter = ' WHERE comic_id IN (' + missing.map((): string => '?').join(', ') + ')'
        present = new Set(collectLocalRows(store.querySqlSync(
          'SELECT comic_id FROM ' + this.table + '_all' + filter, missing),
          (row: relationalStore.ResultSet): string => row.getString(0), true))
      }
      for (const id of batch) {
        const row = values.get(id)
        if (row === undefined && present !== undefined && !present.has(id)) continue
        const next = row === undefined ? undefined : (share(row) ? this.shared : this.local)
        if (target !== next) flush()
        target = next
        keys.push(id)
        if (row !== undefined) rows.push(row)
      }
      flush()
    }
  }
}

function positionRows(table: string, order: string): LocalDataRows<ReadingProgress> {
  return new LocalDataRows<ReadingProgress>(table, ['comic_id'], ['chapter_id'].concat(POSITION_FIELDS), order,
  (position: ReadingProgress): LocalColumnValue[] => {
    const keys: LocalColumnValue[] = [position.comicId, position.chapterId]
    return keys.concat(positionValues(position))
  },
    (row: relationalStore.ResultSet): ReadingProgress => positionFromRow(row, 2, row.getString(0), row.getString(1)))
}

export interface RecentPositionKey {
  comicId: string
  updatedAt: number
}

/** Shelf cards cannot resume non-shelved history. Filter those IDs before
 * paging, and let the live owner resolve positions and visibility as before.
 * @throws 读取或关闭游标失败时向调用者传播，不把失败视为空历史。 */
export function readRecentReaderPositions(store: LocalDataReader, limit: number, offset: number,
  shelfAdditions?: string[], verifyCount: boolean = false): RecentPositionKey[] {
  let filter = ''
  if (shelfAdditions !== undefined) {
    // The indexed owner key is a superset of shelf_works_all. A shared row
    // waiting for its peer is still rejected by the live shelf's lookup.
    filter = 'WHERE comic_id IN (SELECT comic_id FROM shelf_work_details) '
    if (shelfAdditions.length > 0) {
      filter += 'OR comic_id IN (' + shelfAdditions.map((): string => '?').join(', ') + ') '
    }
  }
  const args: LocalColumnValue[] = []
  if (shelfAdditions !== undefined) args.push(...shelfAdditions)
  args.push(limit, offset)
  return collectLocalRows(store.querySqlSync(
    'SELECT comic_id, saved_at FROM reader_current_positions_all ' + filter +
    'ORDER BY saved_at DESC, storage_order, comic_id LIMIT ? OFFSET ?', args),
    (row: relationalStore.ResultSet): RecentPositionKey => ({ comicId: row.getString(0), updatedAt: row.getLong(1) }),
    verifyCount)
}

const CHAPTER_KEYS: string[] = ['comic_id', 'chapter_id']
const CHAPTER_FIELDS: string[] = ['is_read', 'bookmarked', 'updated_at', 'source_id', 'source_work_id', 'has_position',
  'position_comic_id_override', 'position_chapter_id_override'].concat(POSITION_FIELDS)

function chapterRows(table: string, order: string): LocalDataRows<ChapterReadingState> {
  return new LocalDataRows<ChapterReadingState>(table, CHAPTER_KEYS, CHAPTER_FIELDS, order,
  (chapter: ChapterReadingState): LocalColumnValue[] => {
    const values: LocalColumnValue[] = [chapter.comicId, chapter.chapterId, booleanValue(chapter.isRead),
      booleanValue(chapter.bookmarked), chapter.updatedAt ?? null, chapter.sourceIdentity?.source ?? null,
      chapter.sourceIdentity?.work ?? null, booleanValue(chapter.position !== undefined),
      chapter.position?.comicId === chapter.comicId ? null : chapter.position?.comicId ?? null,
      chapter.position?.chapterId === chapter.chapterId ? null : chapter.position?.chapterId ?? null]
    return values.concat(positionValues(chapter.position))
  },
  (row: relationalStore.ResultSet): ChapterReadingState => ({
    comicId: row.getString(0),
    chapterId: row.getString(1),
    isRead: booleanColumn(row, 2) as boolean,
    bookmarked: booleanColumn(row, 3),
    updatedAt: integerColumn(row, 4) as number,
    sourceIdentity: row.isColumnNull(5) ? undefined : { source: row.getString(5), work: row.getString(6) },
    position: row.getLong(7) === 0 ? undefined :
      positionFromRow(row, 10, textColumn(row, 8) ?? row.getString(0), textColumn(row, 9) ?? row.getString(1)),
  }))
}

function sourceHistoryRows(table: string, order: string): LocalDataRows<SourceReadHistoryEntry> {
  return new LocalDataRows<SourceReadHistoryEntry>(table, ['comic_id'],
  ['source_id', 'manga_id', 'manga_url', 'title', 'cover_uri', 'source_name', 'reading_format', 'chapter_id', 'chapter_title',
    'shared_manga_url', 'shared_cover_uri'],
  order,
  (entry: SourceReadHistoryEntry): LocalColumnValue[] => {
    const url = syncReadingWorkAddress(entry.mangaUrl)
    const cover = syncCoverAddress(entry.coverUri)
    return [entry.comicId, entry.sourceId ?? null, entry.mangaId ?? null,
      url === undefined ? entry.mangaUrl ?? null : null, entry.title ?? null,
      cover === undefined ? entry.coverUri ?? null : null, entry.sourceName ?? null,
      entry.readingFormat ?? null, entry.chapterId ?? null, entry.chapterTitle ?? null, url ?? null, cover ?? null]
  },
  (row: relationalStore.ResultSet): SourceReadHistoryEntry => ({
    comicId: row.getString(0),
    sourceId: textColumn(row, 1) as string,
    mangaId: textColumn(row, 2) as string,
    mangaUrl: textColumn(row, 3) ?? textColumn(row, 10),
    title: textColumn(row, 4) as string,
    coverUri: textColumn(row, 5) ?? textColumn(row, 11),
    sourceName: textColumn(row, 6),
    readingFormat: textColumn(row, 7) as ReaderSeriesFormat | undefined,
    chapterId: textColumn(row, 8) as string,
    chapterTitle: textColumn(row, 9),
  }))
}

export const readerPositions = new ReaderWorkRows<ReadingProgress>('reader_current_positions', positionRows,
  (row: ReadingProgress): LocalColumnValue[] => [row.comicId])

/** @throws A failed batch cannot establish absence for the rest of the shelf. */
export function readReaderPositions(reader: LocalDataReader, comicIds: string[]): ReadingProgress[] {
  return readerPositions.readWorks(reader, comicIds)
}

/** Keep the comic equality in each branch of the union view. Tuple IN
 * scanned the view on 197. Grouping same-work IDs also keeps SQL bounded. */
class ChapterFilter {
  readonly where: string
  readonly args: string[] = []

  constructor(keys: (ChapterStateLookup | ChapterReadingState)[]) {
    const grouped = new Map<string, string[]>()
    for (const key of keys) {
      const ids = grouped.get(key.comicId)
      if (ids === undefined) grouped.set(key.comicId, [key.chapterId])
      else ids.push(key.chapterId)
    }
    const conditions: string[] = []
    grouped.forEach((ids: string[], comicId: string): void => {
      this.args.push(comicId, ...ids)
      conditions.push(ids.length === 1 ? '(comic_id = ? AND chapter_id = ?)' :
        '(comic_id = ? AND chapter_id IN (' + ids.map((): string => '?').join(', ') + '))')
    })
    this.where = conditions.join(' OR ')
  }
}

class ReaderChapterRows extends ScopedReaderRows<ChapterReadingState> {
  private blocks?: LocalRowBlocks

  private imageBlocks(): LocalRowBlocks {
    if (this.blocks === undefined) {
      this.blocks = new LocalRowBlocks(this.table + '_all', CHAPTER_KEYS.concat(CHAPTER_FIELDS), {
        integers: ['is_read', 'bookmarked', 'updated_at', 'has_position', 'page_index', 'total_pages', 'completed', 'saved_at'],
        nullable: CHAPTER_FIELDS.filter((name: string): boolean => name !== 'has_position'),
        ratio: 'progress_ratio',
        nullTailFrom: 'position_comic_id_override',
      }, 'storage_order')
    }
    return this.blocks
  }

  /** @throws 缺少任何请求批次都不能确认章节未变。 */
  appendImage(store: LocalDataReader, keys: ChapterStateLookup[], blocks: string[]): boolean {
    const filter = new ChapterFilter(keys)
    return this.imageBlocks().append(store, blocks, filter.where, filter.args)
  }

  /** Read one extra row so a truncated prefix can never stand for an entire work.
   * @throws 读取或关闭失败时放弃本次提交。 */
  appendWorkImage(store: LocalDataReader, comicId: string, count: number, blocks: string[]): boolean {
    return this.imageBlocks().append(store, blocks, 'comic_id = ?', [comicId], count + 1)
  }

  /** @throws 未完整读出全部目标时不允许缓存结果。 */
  readSelected(store: LocalDataReader, keys: ChapterStateLookup[]): ChapterReadingState[] {
    const states: ChapterReadingState[] = []
    for (let i = 0; i < keys.length; i += 200) {
      const filter = new ChapterFilter(keys.slice(i, i + 200))
      states.push(...this.readComplete(store, filter.where, filter.args))
    }
    return states
  }

  /** Delete only the consecutive missing IDs for one work, from both partitions.
   * @throws 任一批次失败时由外层阅读事务整体回滚。 */
  removeSelected(store: relationalStore.RdbStore, comicId: string, ids: string[], start: number, end: number): void {
    if (end === start + 1) {
      this.remove(store, [comicId, ids[start]])
      return
    }
    for (let i = start; i < end; i += 200) {
      const batch = ids.slice(i, Math.min(end, i + 200))
      const filter = 'chapter_id IN (' + batch.map((): string => '?').join(', ') + ')'
      this.shared.removeByColumn(store, 'comic_id', comicId, filter, batch)
      this.local.removeByColumn(store, 'comic_id', comicId, filter, batch)
    }
  }

  /** History may have been removed after a chapter reached the shared
   * table. Only an exact pair still in that table inherits its scope.
   * @throws 读取不完整时禁止把共享记录误存到本机表。 */
  private scopes(store: relationalStore.RdbStore, rows: ChapterReadingState[],
    share: (row: ChapterReadingState) => boolean): boolean[] {
    const shared = rows.map(share)
    const unknown = rows.filter((_row: ChapterReadingState, index: number): boolean => !shared[index])
    if (unknown.length === 0) return shared
    const filter = new ChapterFilter(unknown)
    const pairs = collectLocalRows(store.querySqlSync('SELECT comic_id, chapter_id FROM ' + this.table +
      ' WHERE ' + filter.where, filter.args), (row: relationalStore.ResultSet): string[] =>
      [row.getString(0), row.getString(1)], true)
    if (pairs.length === 0) return shared
    const existing = new Map<string, Set<string>>()
    for (const pair of pairs) {
      const ids = existing.get(pair[0])
      if (ids === undefined) existing.set(pair[0], new Set([pair[1]]))
      else ids.add(pair[1])
    }
    for (let i = 0; i < rows.length; i++) {
      if (existing.get(rows[i].comicId)?.has(rows[i].chapterId)) shared[i] = true
    }
    return shared
  }

  /** @throws 查询不完整时不假定本机表为空。 */
  private hasLocalChapters(store: relationalStore.RdbStore, ids: string[]): boolean {
    const condition = ids.length === 1 ? 'comic_id = ?' : 'comic_id IN (' + ids.map((): string => '?').join(', ') + ')'
    return collectLocalRows(store.querySqlSync('SELECT 1 FROM ' + this.table + '_local WHERE ' + condition +
      ' LIMIT 1', ids), (row: relationalStore.ResultSet): number => row.getLong(0), true).length > 0
  }

  /** Only skip cross-partition cleanup after checking every affected work.
   * Any later local insert invalidates this proof for the rest of the call.
   * @throws 任一批次查询失败时回滚。 */
  private noLocalChapters(store: relationalStore.RdbStore, rows: ChapterReadingState[]): boolean {
    if (rows.length < 800) return false
    const works = new Set<string>()
    for (const row of rows) {
      works.add(row.comicId)
      if (works.size < 200) continue
      if (this.hasLocalChapters(store, Array.from(works))) return false
      works.clear()
    }
    return works.size === 0 || !this.hasLocalChapters(store, Array.from(works))
  }

  /** Bind each work identity once for a long run of marks without saved pages.
   * The ordinal preserves insertion order, including repeated chapter keys.
   * @throws 任一记录写入失败时由外层事务回滚。 */
  private putRun(store: relationalStore.RdbStore, target: LocalDataRows<ChapterReadingState>,
    run: ChapterReadingState[]): void {
    const withoutPages = run.length > 1 && run.every((row: ChapterReadingState): boolean =>
      row.position === undefined)
    const nulls = 2 + POSITION_FIELDS.length
    const first = run[0]
    // At 8 values per row, 113 rows no longer fit a single 900-argument insert.
    if (!withoutPages || run.length < 113 || run.some((row: ChapterReadingState): boolean =>
      row.comicId !== first.comicId || row.sourceIdentity?.source !== first.sourceIdentity?.source ||
      row.sourceIdentity?.work !== first.sourceIdentity?.work)) {
      target.putMany(store, run, withoutPages ? nulls : 0)
      return
    }
    const args: LocalColumnValue[] = [first.comicId, first.sourceIdentity?.source ?? null,
      first.sourceIdentity?.work ?? null]
    const slots: string[] = []
    for (let i = 0; i < run.length; i++) {
      const row = run[i]
      slots.push('(' + i + ', ?, ?, ?, ?)')
      args.push(row.chapterId, booleanValue(row.isRead), booleanValue(row.bookmarked), row.updatedAt ?? null)
    }
    // Explicitly clear both overrides and all position columns on conflict.
    target.putFromSelect(store, 'SELECT ?, column2, column3, column4, column5, ?, ?, 0' +
      ', NULL'.repeat(nulls) + ' FROM (VALUES ' + slots.join(', ') + ') ORDER BY column1', args)
  }

  /** Keep consecutive runs in their original order. Removing the last local
   * row can change the rowid of the next insert and thus the merged order.
   * @throws 任一批次失败时由外层阅读事务整体回滚。 */
  putSelected(store: relationalStore.RdbStore, rows: ChapterReadingState[],
    share: (row: ChapterReadingState) => boolean): void {
    let localEmpty = this.noLocalChapters(store, rows)
    for (let i = 0; i < rows.length; i += 200) {
      const batch = rows.slice(i, i + 200)
      const shared = this.scopes(store, batch, share)
      let start = 0
      while (start < batch.length) {
        let end = start + 1
        while (end < batch.length && shared[end] === shared[start]) end++
        const run = batch.slice(start, end)
        if (shared[start]) {
          this.putRun(store, this.shared, run)
          if (!localEmpty) {
            const filter = new ChapterFilter(run)
            store.executeSync('DELETE FROM ' + this.table + '_local WHERE ' + filter.where, filter.args)
          }
        } else {
          // The lookup in this transaction already proved absence in shared.
          localEmpty = false
          this.putRun(store, this.local, run)
        }
        start = end
      }
    }
  }
}

export const readerChapterStates = new ReaderChapterRows('reader_chapter_states', chapterRows,
  (row: ChapterReadingState): LocalColumnValue[] => [row.comicId, row.chapterId])
export const readerSourceHistory = new ReaderWorkRows<SourceReadHistoryEntry>('reader_source_history', sourceHistoryRows,
  (row: SourceReadHistoryEntry): LocalColumnValue[] => [row.comicId])

interface ReaderRemoteRow {
  entry: RemoteReadHistoryEntry
  hasPath: boolean
}

export const readerRemoteHistory = new LocalDataRows<ReaderRemoteRow>('reader_remote_history', ['comic_id'],
  ['remote_kind', 'chapter_id', 'server_id', 'resource_id', 'title', 'chapter_title', 'library_id', 'has_path',
    'is_opds_root_feed', 'opds_feed_path', 'opds_search_query'], 'rowid',
  (record: ReaderRemoteRow): LocalColumnValue[] => {
    const entry = record.entry
    return [entry.comicId, entry.kind, entry.chapterId, entry.serverId, entry.resourceId, entry.title,
      entry.chapterTitle ?? null, entry.libraryId ?? null, booleanValue(record.hasPath),
      booleanValue(entry.opdsRootFeed), entry.opdsFeedPath ?? null, entry.opdsSearchQuery ?? null]
  },
  (row: relationalStore.ResultSet): ReaderRemoteRow => ({
    entry: {
      comicId: row.getString(0),
      kind: row.getString(1) as RemoteHistoryKind,
      chapterId: row.getString(2),
      serverId: row.getString(3),
      resourceId: row.getString(4),
      title: row.getString(5),
      chapterTitle: textColumn(row, 6),
      libraryId: integerColumn(row, 7),
      opdsRootFeed: booleanColumn(row, 9),
      opdsFeedPath: textColumn(row, 10),
      opdsSearchQuery: textColumn(row, 11),
    },
    hasPath: row.getLong(8) !== 0,
  }))

interface ReaderRemotePathPart {
  comicId: string
  order: number
  segment: string
}

export const readerRemotePaths = new LocalDataRows<ReaderRemotePathPart>('reader_remote_history_paths',
  ['comic_id', 'path_order'], ['segment'], 'comic_id, path_order',
  (part: ReaderRemotePathPart): LocalColumnValue[] => [part.comicId, part.order, part.segment],
  (row: relationalStore.ResultSet): ReaderRemotePathPart =>
    ({ comicId: row.getString(0), order: row.getLong(1), segment: row.getString(2) }))

// This ordered path belongs to exactly one protocol. OPDS steps are
// navigation digests or "next", never request URLs or query strings.
function remotePath(entry: RemoteReadHistoryEntry): string[] | undefined {
  return entry.kind === 'opds' ? entry.opdsNavigation : entry.pathSegments
}

export function remoteHistoryRows(entries: RemoteReadHistoryEntry[]): ReaderRemoteRow[] {
  return entries.map((entry: RemoteReadHistoryEntry): ReaderRemoteRow => ({ entry, hasPath: remotePath(entry) !== undefined }))
}

export function remotePathRows(entries: RemoteReadHistoryEntry[]): ReaderRemotePathPart[] {
  const parts: ReaderRemotePathPart[] = []
  for (const entry of entries) {
    remotePath(entry)?.forEach((segment: string, order: number): void => { parts.push({ comicId: entry.comicId, order, segment }) })
  }
  return parts
}

/** @throws 读取远程历史失败时向调用者传播。 */
export function readRemoteHistory(store: LocalDataReader, comicId?: string | string[],
  verifyAll: boolean = false): RemoteReadHistoryEntry[] {
  const args = comicId === undefined ? undefined : (Array.isArray(comicId) ? comicId : [comicId])
  if (args?.length === 0) return []
  const filter = args === undefined ? undefined : (args.length === 1 ? 'comic_id = ?' :
    'comic_id IN (' + args.map((): string => '?').join(', ') + ')')
  const paths = new Map<string, string[]>()
  const parts = args === undefined && !verifyAll ? readerRemotePaths.read(store) :
    readerRemotePaths.readComplete(store, filter, args)
  for (const part of parts) {
    const path = paths.get(part.comicId)
    if (path === undefined) paths.set(part.comicId, [part.segment])
    else path.push(part.segment)
  }
  const rows = args === undefined && !verifyAll ? readerRemoteHistory.read(store) :
    readerRemoteHistory.readComplete(store, filter, args)
  return rows.map((record: ReaderRemoteRow): RemoteReadHistoryEntry => {
    if (record.hasPath) {
      const path = paths.get(record.entry.comicId) ?? []
      if (record.entry.kind === 'opds') record.entry.opdsNavigation = path
      else record.entry.pathSegments = path
    }
    return record.entry
  })
}

interface OrderedReadingSession {
  order: number
  occurrence: number
  session: ReadingSessionRecord
}

export const readerSessions = new LocalDataRows<OrderedReadingSession>('reader_sessions',
  ['comic_id', 'chapter_id', 'started_at', 'ended_at', 'session_occurrence'], ['session_order', 'pages_read'], 'session_order',
  (record: OrderedReadingSession): LocalColumnValue[] => [record.session.comicId, record.session.chapterId,
    record.session.startedAt, record.session.endedAt, record.occurrence, record.order, record.session.pagesRead],
  (row: relationalStore.ResultSet): OrderedReadingSession => ({
    occurrence: row.getLong(4),
    order: row.getLong(5),
    session: {
      comicId: row.getString(0), chapterId: row.getString(1), startedAt: row.getLong(2),
      endedAt: row.getLong(3), pagesRead: row.getLong(6),
    },
  }))

export function orderedReaderSessions(rows: ReadingSessionRecord[]): OrderedReadingSession[] {
  const seen = new Map<string, number>()
  return rows.map((session: ReadingSessionRecord, order: number): OrderedReadingSession => {
    const key = JSON.stringify([session.comicId, session.chapterId, session.startedAt, session.endedAt])
    const occurrence = seen.get(key) ?? 0
    seen.set(key, occurrence + 1)
    return { order, occurrence, session }
  })
}

/** Session statistics append alongside pending page turns. Preserve older
 * duplicate timestamps without rebuilding chapter state or the session list. */
/** @throws 读取或追加阅读会话失败时向调用者传播。 */
export function appendReaderSessions(store: relationalStore.RdbStore, sessions: ReadingSessionRecord[]): void {
  if (sessions.length === 0) return
  const orderRows = store.querySqlSync('SELECT COALESCE(MAX(session_order), -1) + 1 FROM reader_sessions')
  let order = 0
  try {
    if (orderRows.goToNextRow()) order = orderRows.getLong(0)
  } finally {
    orderRows.close()
  }
  for (const session of sessions) {
    const rows = store.querySqlSync('SELECT COALESCE(MAX(session_occurrence), -1) + 1 FROM reader_sessions ' +
      'WHERE comic_id = ? AND chapter_id = ? AND started_at = ? AND ended_at = ?',
      [session.comicId, session.chapterId, session.startedAt, session.endedAt])
    let occurrence = 0
    try {
      if (rows.goToNextRow()) occurrence = rows.getLong(0)
    } finally {
      rows.close()
    }
    readerSessions.put(store, { order, occurrence, session })
    order += 1
  }
}
