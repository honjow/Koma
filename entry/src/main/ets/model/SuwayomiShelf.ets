import { common } from '@kit.AbilityKit'
import { Comic, ComicSourceKind, CustomLibraryCategory, CUSTOM_LIBRARY_CATEGORY_ID_PREFIX,
  ReadingDirection } from './ComicModels'
import { InMemoryLibraryStore } from './LibraryStore'
import { InMemoryReaderSessionStore } from './ReaderSessionStore'
import type { ShelfChapterFacts } from './ReaderRdbStorage'
import { libraryServerSourceFilter } from './LibraryFilterStore'
import { HostedShelf, HostedShelfPreferences, ShelfCategoryEdits, ShelfSourceChoice } from './HostedShelf'
import { ContinueReadingCardViewModel, createLibraryContinueReadingCard } from './MockLibraryData'
import { OfflineDownloadStatus } from './OfflineDownloadStore'
import { hasSuwayomiPosition } from './SuwayomiProgress'
import { SuwayomiSync } from './SuwayomiSync'
import type { ServerReadBatch } from './PrivateLibraryFeedback'
import { SuwayomiClient } from '../remote/SuwayomiClient'
import { SUWAYOMI_LOCAL_SOURCE_ID, SuwayomiCategory, SuwayomiChapter, SuwayomiManga, SuwayomiNodes, SuwayomiShelfBatch, SuwayomiShelfWork, suwayomiChapterId,
  suwayomiComicId, suwayomiCover, suwayomiId, suwayomiTags } from '../remote/SuwayomiModels'
import { PrivateLibraryRequestError } from '../remote/PrivateLibraryRequest'

export interface ServerShelfStart {
  revision: number
  categories: SuwayomiCategory[]
  batch: SuwayomiShelfBatch
}

const CATEGORY_PREFIX = CUSTOM_LIBRARY_CATEGORY_ID_PREFIX + 'suwayomi_'

export function serverShelfCategory(id: number): string {
  return CATEGORY_PREFIX + id
}

export function serverCategoryNumber(key: string): number {
  const id = Number(key.slice(CATEGORY_PREFIX.length))
  if (!Number.isSafeInteger(id) || id < 1 || serverShelfCategory(id) !== key) {
    throw new PrivateLibraryRequestError('response')
  }
  return id
}

export function serverShelfCategories(rows: SuwayomiCategory[]): CustomLibraryCategory[] {
  // Suwayomi's default is a virtual query. LibraryPage already projects
  // unassigned works into its fixed uncategorized group.
  return rows.filter((row: SuwayomiCategory): boolean => row.id > 0 && !row.isDefaultCategory)
    .map((row: SuwayomiCategory, index: number): CustomLibraryCategory => ({
      id: serverShelfCategory(row.id), name: row.name, sortOrder: index, createdAt: 0, updatedAt: 0,
    }))
}

export class ServerShelfStore extends InMemoryLibraryStore {
  // The server owns names and order, including names longer than the phone's
  // category editor permits. Never rename/truncate an existing server category.
  private readonly categories: CustomLibraryCategory[]

  constructor(rows: SuwayomiCategory[]) {
    super()
    this.categories = serverShelfCategories(rows)
  }

  listCustomCategories(): CustomLibraryCategory[] { return this.categories.slice() }
}

export class ServerShelfSessions extends InMemoryReaderSessionStore {
  readonly facts: Map<string, ShelfChapterFacts> = new Map()

  protected shelfChapterFacts(id: string): ShelfChapterFacts | undefined { return this.facts.get(id) }
  prepareShelfReadingFacts(_comics: Comic[]): boolean { return true }
  async prepareShelfReadingFactsAsync(_comics: Comic[], current: () => boolean,
    beforePublish?: () => Promise<void>): Promise<boolean> {
    if (current() && beforePublish) await beforePublish()
    return current()
  }

  include(work: SuwayomiShelfWork, comic: Comic): void {
    const count = comic.chapterCount
    const read = Math.max(0, count - work.unreadCount)
    const last = work.lastReadChapter
    const time = Number(last?.lastReadAt) * 1000
    const valid = !!last && typeof last.isRead === 'boolean' &&
      hasSuwayomiPosition(time, last.lastPageRead, last.pageCount) &&
      Number.isSafeInteger(last.id) && last.id > 0
    const facts: ShelfChapterFacts = { comicId: comic.id, storedRows: count, chapterCount: count,
      readCount: read, started: read > 0 || time > 0, reading: read < count && (read > 0 || time > 0),
      latestDate: Number(work.latestUploadedChapter?.uploadDate) || undefined }
    if (last && valid) {
      const chapterId = suwayomiChapterId(comic.remoteServerId!, last.id)
      facts.resumeChapterId = chapterId
      facts.resumeChapterTitle = last.name
      // Normal page turns stamp Date.now(). A server snapshot must retain
      // the original reading order even if works arrive in ascending ID order.
      const pages = Math.max(0, last.pageCount)
      this.saveTransferredProgress({ comicId: comic.id, chapterId, pageIndex: last.lastPageRead, totalPages: pages,
        progressRatio: pages ? (last.lastPageRead + 1) / pages : 0, completed: last.isRead, updatedAt: time })
    }
    this.facts.set(comic.id, facts)
  }
}

// One projection per successful snapshot. Publishing the complete
// store together keeps category counts, source filters and global ordering in
// agreement even if a page request fails or a server edit races the last page.
export class ServerShelfSnapshot {
  readonly store: ServerShelfStore
  readonly sessions: ServerShelfSessions = new ServerShelfSessions()
  readonly downloads: Map<string, OfflineDownloadStatus> = new Map()
  readonly updateTimes: Map<string, number> = new Map()
  readonly categoryCounts: Map<number, number> = new Map()
  readonly sourceIds: Map<string, string> = new Map()
  readonly sourceChoices: ShelfSourceChoice[] = []
  readonly cards: ContinueReadingCardViewModel[] = []
  private readonly sourceCount: Map<string, number> = new Map()

  constructor(categories: SuwayomiCategory[]) {
    this.store = new ServerShelfStore(categories)
    for (const row of categories) if (row.id > 0 && !row.isDefaultCategory) this.categoryCounts.set(row.id, 0)
  }

  include(server: string, row: SuwayomiShelfWork): void {
    const id = suwayomiComicId(server, row.id)
    const added = Number(row.inLibraryAt) * 1000 || 0
    const updated = Number(row.latestFetchedChapter?.fetchedAt) * 1000 || 0
    const categories = (row.categories?.nodes ?? []).filter((c): boolean => c.id > 0 && !c.isDefaultCategory)
    for (const category of categories) {
      this.categoryCounts.set(category.id, (this.categoryCounts.get(category.id) ?? 0) + 1)
    }
    const comic: Comic = {
      id, title: row.title, sortTitle: row.title, author: row.author || row.artist || undefined,
      sourceKind: ComicSourceKind.SUWAYOMI_REMOTE, remoteServerId: server, remoteResourceId: String(row.id),
      sourcePath: id, coverUri: suwayomiCover(row.id),
      categoryIds: categories.map((c): string => serverShelfCategory(c.id)),
      sourceMetadata: { sourceName: row.source?.name || 'Suwayomi', artist: row.artist || undefined, tags: suwayomiTags(row.genre),
        status: row.status === 'ON_HIATUS' ? 'hiatus' : row.status?.toLowerCase() },
      preferredDirection: ReadingDirection.RIGHT_TO_LEFT, chapters: [], chapterCatalogDeferred: true,
      chapterCount: row.chapters.totalCount, pageCount: 0, createdAt: added, updatedAt: updated, lastImportedAt: added,
    }
    this.store.upsertComic(comic)
    this.sessions.include(row, comic)
    this.sourceIds.set(id, row.sourceId)
    const count = this.sourceCount.get(row.sourceId) ?? 0
    this.sourceCount.set(row.sourceId, count + 1)
    if (row.source && !count) {
      this.sourceChoices.push({ filter: libraryServerSourceFilter(row.sourceId), title: row.source.name })
    }
    if (row.downloadCount > 0) {
      this.downloads.set(id, row.downloadCount >= comic.chapterCount ?
        OfflineDownloadStatus.DOWNLOADED : OfflineDownloadStatus.PARTIAL)
    }
    if (updated > 0) this.updateTimes.set(id, updated)
  }

  // Apply an acknowledged change without invalidating unrelated positions,
  // search results or the current scroll anchor if the full reload fails.
  membership(server: string, row: SuwayomiManga, added?: SuwayomiShelfWork): boolean {
    const key = suwayomiComicId(server, row.id)
    const comic = this.store.getComicSummary(key)
    if (!comic) {
      if (!row.inLibrary || !added) return false
      this.include(server, added)
      this.finish()
      return true
    }
    if (row.inLibrary && !row.categories) return false
    const previous = new Set(comic.categoryIds ?? [])
    const next = new Set<string>()
    if (row.inLibrary) for (const item of row.categories!.nodes) {
      if (item.id > 0 && !item.isDefaultCategory) next.add(serverShelfCategory(item.id))
    }
    if (row.inLibrary && previous.size === next.size && Array.from(next).every((id: string): boolean => previous.has(id))) {
      return false
    }
    for (const key of Array.from(previous)) {
      if (next.has(key)) continue
      const id = serverCategoryNumber(key)
      this.categoryCounts.set(id, Math.max(0, (this.categoryCounts.get(id) ?? 0) - 1))
    }
    for (const key of Array.from(next)) {
      if (previous.has(key)) continue
      const id = serverCategoryNumber(key)
      this.categoryCounts.set(id, (this.categoryCounts.get(id) ?? 0) + 1)
    }
    if (row.inLibrary) {
      comic.categoryIds = Array.from(next)
      this.store.upsertComic(comic)
    } else {
      this.store.removeComic(key)
      const source = this.sourceIds.get(key)
      this.sourceIds.delete(key)
      if (source !== undefined) {
        const remaining = (this.sourceCount.get(source) ?? 1) - 1
        if (remaining) this.sourceCount.set(source, remaining)
        else {
          this.sourceCount.delete(source)
          const filter = libraryServerSourceFilter(source)
          const index = this.sourceChoices.findIndex((item: ShelfSourceChoice): boolean => item.filter === filter)
          if (index >= 0) this.sourceChoices.splice(index, 1)
        }
      }
      this.downloads.delete(key)
      this.updateTimes.delete(key)
      this.sessions.removeProgress(key)
      this.sessions.facts.delete(key)
      if (this.cards.some((item): boolean => item.comicId === key)) this.finish()
    }
    return true
  }

  finish(): void {
    this.cards.length = 0
    this.sourceChoices.sort((a, b): number => a.title.localeCompare(b.title))
    // An acknowledged removal can expose the fourth book even while
    // the next full shelf request is unavailable.
    const progress = this.sessions.listProgress().sort((a, b): number => b.updatedAt - a.updatedAt)
    for (const item of progress) {
      const comic = this.store.getComicSummary(item.comicId)
      if (!comic) continue
      this.cards.push(createLibraryContinueReadingCard([comic], this.sessions, undefined,
        this.sessions.shelfPositions([comic.id]), (key: string): string | undefined => this.sessions.facts.get(key)?.resumeChapterTitle))
      if (this.cards.length === 3) break
    }
  }
}

@ObservedV2
export class SuwayomiShelf implements HostedShelf {
  private static sessions = new WeakMap<SuwayomiClient, SuwayomiShelf>()
  readonly filters: HostedShelfPreferences
  readonly client: SuwayomiClient
  private readonly sync: SuwayomiSync
  @Trace frame?: ServerShelfSnapshot
  @Trace revision: number = 0
  private request?: Promise<void>
  private duringLoad?: Map<number, SuwayomiManga>
  private generation: number = 0
  private loadedVersion: number = -1
  @Trace progress: string = ''
  private changing: boolean = false
  private cancelled: boolean = false

  cancelBatch(): void {
    if (this.changing) this.cancelled = true
  }

  private checkBatch(): void {
    if (this.cancelled) throw new Error('shelf_batch_cancelled')
  }

  static forSession(client: SuwayomiClient, context: common.UIAbilityContext): SuwayomiShelf {
    let shelf = SuwayomiShelf.sessions.get(client)
    if (!shelf) {
      shelf = new SuwayomiShelf(client, context)
      SuwayomiShelf.sessions.set(client, shelf)
    }
    return shelf
  }

  private constructor(client: SuwayomiClient, context: common.UIAbilityContext) {
    this.client = client
    this.sync = new SuwayomiSync(context)
    this.filters = new HostedShelfPreferences(context, client.serverId)
    client.onMembership = (row: SuwayomiManga, added?: SuwayomiShelfWork): boolean => {
      this.duringLoad?.set(row.id, row)
      return this.acceptMembership(row, added)
    }
  }

  get downloads(): Map<string, OfflineDownloadStatus> { return this.frame!.downloads }
  get updateTimes(): Map<string, number> { return this.frame!.updateTimes }
  get sourceIds(): Map<string, string> { return this.frame!.sourceIds }
  get sourceChoices(): ShelfSourceChoice[] { return this.frame!.sourceChoices }

  private acceptMembership(row: SuwayomiManga, added?: SuwayomiShelfWork): boolean {
    if (!this.frame?.membership(this.client.serverId, row, added)) return false
    this.client.rememberCategoryCounts(this.frame.categoryCounts)
    // Publish the whole batch together to avoid reordering a selection
    // during the loop, including when the final read has to be retried.
    if (!this.changing) this.revision++
    return true
  }

  /** @throws 重新读取失败时保留已经确认的分类和收藏，下一次进入重试。 */
  async acceptDetail(row: SuwayomiManga): Promise<void> {
    if (!this.frame) return
    const changed = this.acceptMembership(row)
    if (!changed && this.loadedVersion === this.client.libraryRevision &&
      row.inLibrary === this.frame.sourceIds.has(suwayomiComicId(this.client.serverId, row.id))) return
    await this.refresh(true)
  }

  /** @throws 让首屏显示重试，已有内容刷新失败仅提示并保留原书架。 */
  refresh(force: boolean = false, start?: ServerShelfStart): Promise<void> {
    if (this.request && !force) return this.request
    const ticket = ++this.generation
    const read = this.load(ticket, start).finally((): void => {
      if (ticket === this.generation) {
        this.request = undefined
        this.duringLoad = undefined
      }
    })
    this.request = read
    return read
  }

  /** @throws Keep the previous complete projection if the response is partial. */
  private async load(ticket: number, start?: ServerShelfStart): Promise<void> {
    await this.filters.load()
    for (let attempt = 0; attempt < 2; attempt++) {
      if (ticket !== this.generation) return
      const version = this.client.libraryRevision
      const order = this.client.membershipReadOrder
      const groups = new Map<number, SuwayomiNodes<SuwayomiCategory>>()
      const observed = new Map<number, SuwayomiManga>()
      this.duringLoad = observed
      const seed = attempt === 0 && start?.revision === version ? start : undefined
      const snapshot = new ServerShelfSnapshot(seed?.categories ?? await this.client.categories())
      let total = -1
      let offset = 0
      let previous = 0
      while (ticket === this.generation && version === this.client.libraryRevision) {
        // The server can lose one book before our cursor and gain one
        // after it without changing totalCount. Recheck the boundary and
        // restart the snapshot on a gap instead of showing a partial shelf.
        const batch = seed && !offset ? seed.batch : await this.client.shelfBatch(Math.max(0, offset - 1))
        if (ticket !== this.generation) return
        if (total < 0) total = batch.totalCount
        if (version !== this.client.libraryRevision || batch.totalCount !== total) break
        if (offset && batch.nodes[0]?.id !== previous) break
        const rows = offset ? batch.nodes.slice(1) : batch.nodes
        for (const row of rows) {
          if (row.id <= previous) break
          previous = row.id
          snapshot.include(this.client.serverId, row)
          groups.set(row.id, row.categories!)
        }
        if (snapshot.sourceIds.size !== offset + rows.length) break
        offset += rows.length
        if (batch.pageInfo?.hasNextPage) {
          if (!rows.length || offset >= total) break
          continue
        }
        if (offset !== total) break
        // A newer single-book read can confirm the visible shelf while
        // contradicting a delayed page (A -> B -> A on the Web). Retry only
        // if the completed snapshot actually conflicts with that read.
        if (Array.from(observed.values()).some((row: SuwayomiManga): boolean => {
          const saved = groups.get(row.id)
          if (!saved || !row.inLibrary) return !!saved !== row.inLibrary
          if (!row.categories) return false
          const ids = new Set(row.categories.nodes.map((item: SuwayomiCategory): number => item.id))
          return ids.size !== saved.nodes.length || saved.nodes.some((item: SuwayomiCategory): boolean => !ids.has(item.id))
        })) break
        snapshot.finish()
        this.client.rememberCategoryCounts(snapshot.categoryCounts)
        this.filters.restoreOrders(snapshot.store)
        this.client.rememberShelfMembership(order, groups)
        this.loadedVersion = version
        this.frame = snapshot
        this.revision++
        return
      }
      if (ticket !== this.generation) return
    }
    throw new PrivateLibraryRequestError('response')
  }

  /** @throws 向当前批量操作传播未完成状态，保留已确认的部分结果。 */
  private async mutate(ids: string[], perform: (id: number) => Promise<number>): Promise<number> {
    if (this.changing || !this.frame) throw new PrivateLibraryRequestError('response')
    const targets = Array.from(new Set(ids)).map((key: string): number => {
      if (!this.frame?.sourceIds.has(key)) throw new PrivateLibraryRequestError('response')
      return suwayomiId(key, this.client.serverId, 'manga')
    })
    this.changing = true
    this.cancelled = false
    let changed = 0
    this.progress = '0 / ' + targets.length
    try {
      // Cancel only the remaining works. A server command already sent
      // still needs its receipt and the resulting shelf must be refreshed.
      for (let i = 0; i < targets.length; i++) {
        this.checkBatch()
        changed += await perform(targets[i])
        this.progress = (i + 1) + ' / ' + targets.length
      }
      this.checkBatch()
      return changed
    } finally {
      const before = this.revision
      try {
        await this.refresh(true)
      } finally {
        if (this.revision === before) this.revision++
        this.changing = false
        this.progress = ''
        this.checkBatch()
      }
    }
  }

  /** @throws 保留未完成的分类选择，由书架刷新已提交的归属。 */
  async editCategories(ids: string[], added: string[], removed: string[], edits?: ShelfCategoryEdits): Promise<void> {
    const add = added.map(serverCategoryNumber)
    const drop = removed.map(serverCategoryNumber)
    if (!add.length && !drop.length && !edits) return
    const before = this.frame
    const apply = async (id: number): Promise<number> => {
      const row = await this.client.manga(id)
      if (!row.inLibrary || !row.categories) throw new PrivateLibraryRequestError('response')
      const current = new Set(row.categories.nodes.map((category): number => category.id))
      const insert = add.filter((key): boolean => !current.has(key))
      const erase = drop.filter((key): boolean => current.has(key))
      const key = suwayomiComicId(this.client.serverId, id)
      edits?.mixedRestorations(key).forEach((wanted: boolean, category: string): void => {
        const numeric = serverCategoryNumber(category)
        if (wanted !== current.has(numeric)) (wanted ? insert : erase).push(numeric)
      })
      this.checkBatch()
      if (insert.length || erase.length) {
        for (const category of insert) edits?.rememberChange(key, serverShelfCategory(category), false)
        for (const category of erase) edits?.rememberChange(key, serverShelfCategory(category), true)
        await this.client.setCategories(id, insert, erase)
      }
      return 1
    }
    try {
      await this.mutate(ids, apply)
    } catch (error) {
      // A full shelf refresh can succeed after both the individual receipt
      // and its lookup failed. Never infer success from a partial projection
      // or a mixed check alone. Verify every original target and its delta.
      const after = this.frame
      if (this.cancelled || !after || after === before) throw error as Error
      for (const key of ids) {
        const comic = after.store.getComicSummary(key)
        if (!comic) throw error as Error
        const current = new Set(comic.categoryIds ?? [])
        if (added.some((id: string): boolean => !current.has(id)) ||
          removed.some((id: string): boolean => current.has(id))) throw error as Error
        edits?.mixedRestorations(key).forEach((wanted: boolean, category: string): void => {
          if (current.has(category) !== wanted) throw error as Error
        })
      }
    }
  }

  /** @throws 移除结果未确认时由书架保留反馈与可重试选择。 */
  remove(ids: string[]): Promise<number> {
    return this.mutate(ids, async (id: number): Promise<number> => {
      await this.client.setLibrary(id, false)
      return 1
    })
  }

  /** @throws 部分章节未确认时保留本地待同步状态，不推断整批成功。 */
  markRead(ids: string[], read: boolean, batch: ServerReadBatch): Promise<number> {
    return this.mutate(ids, (id: number): Promise<number> =>
      batch.track(this.sync.markRead(this.client, id, read, undefined, (): boolean => !this.cancelled)))
  }

  canDownload(id: string): boolean {
    const source = this.frame?.sourceIds.get(id)
    return !!source && source !== SUWAYOMI_LOCAL_SOURCE_ID
  }

  /** @throws 入队中断时重新核对服务端，不重放已入队的任务。 */
  async download(ids: string[], unread: boolean): Promise<number> {
    const eligible = ids.filter((key: string): boolean => this.canDownload(key))
    if (!eligible.length) return 0
    return this.mutate(eligible, async (id: number): Promise<number> => {
      const wanted = (await this.client.chapters(id)).filter((c: SuwayomiChapter): boolean =>
        !c.isDownloaded && (!unread || !c.isRead)).map((c): number => c.id)
      return this.client.enqueueMissing(id, wanted, () => this.changing && !this.cancelled, false, unread)
    })
  }
}
