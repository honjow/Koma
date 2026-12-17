import { common } from '@kit.AbilityKit'
import { SUWAYOMI_LOCAL_SOURCE_ID, SuwayomiManga, SuwayomiCategory, SuwayomiSource, SuwayomiChapter, retainSuwayomiChapters, suwayomiChapterId, suwayomiComic,
  suwayomiId } from '../remote/SuwayomiModels'
import { Comic } from './ComicModels'
import { RemoteServerStore } from './RemoteServerStore'
import { SuwayomiSync } from './SuwayomiSync'

// One native detail destination owns the remote work. Membership and files
// on the server must never stand in for Koma's favorite or phone downloads.
@ObservedV2
export class SuwayomiWork {
  readonly server: string
  readonly id: number
  readonly comicId: string
  @Trace manga?: SuwayomiManga
  @Trace downloaded?: Map<string, boolean>
  @Trace busy: boolean = false
  @Trace pending: boolean = false
  @Trace comic?: Comic
  private readonly store: RemoteServerStore
  private readonly context: common.UIAbilityContext
  private live: boolean = true

  constructor(context: common.UIAbilityContext, server: string, comicId: string) {
    this.context = context
    this.store = new RemoteServerStore(context)
    this.server = server
    this.comicId = comicId
    this.id = suwayomiId(comicId, server, 'manga')
  }

  // Capture only the tapped card. It can paint the native pending header
  // but cannot supply membership, chapters, sync, or offline actions.
  static initialCard(server: string, id: number, title?: string, author?: string,
    source?: SuwayomiSource): (() => Comic | undefined) | undefined {
    const client = RemoteServerStore.currentSuwayomiSession(server)
    if (!client || !title?.trim()) return undefined
    const card: SuwayomiManga = { id, title, author, source, inLibrary: false }
    return (): Comic | undefined => RemoteServerStore.currentSuwayomiSession(server) === client
      ? suwayomiComic(server, { manga: card, chapters: [] }) : undefined
  }

  // Called synchronously by the shared native detail's initial seed, before
  // the navigation transition. Keep the phone's saved catalogue authoritative.
  preview(current?: () => Comic | undefined, phoneChapters?: () => Set<string> | undefined): Comic | undefined {
    const initial = RemoteServerStore.currentSuwayomiSession(this.server)?.detailsPreview(this.id)
    if (!initial) return undefined
    const saved = current?.()
    if (!initial.chapters.length && (saved?.chapterCount ?? 0) > 0) return undefined
    const merged = suwayomiComic(this.server, initial, saved)
    const retained = saved ?? this.comic
    if (retained) retainSuwayomiChapters(merged, retained, phoneChapters)
    this.manga = initial.manga
    this.markDownloads(initial.chapters)
    this.comic = merged
    return this.comic
  }

  /** @throws 分类读取失败由详情保留上一次选择并提示。 */
  async categories(): Promise<SuwayomiCategory[]> {
    if (!this.live || this.busy) return []
    this.busy = true
    try {
      const client = await this.store.suwayomiClient(this.server)
      const rows = await client.categories()
      if (!this.live) return []
      const manga = await client.manga(this.id)
      if (this.live) this.manga = manga
      return rows.filter((row: SuwayomiCategory): boolean => row.id > 0 && !row.isDefaultCategory)
    } finally {
      this.busy = false
    }
  }

  /** @throws 提交失败由详情重新读取归属并保留未完成的选择。 */
  async chooseCategories(added: number[], removed: number[]): Promise<SuwayomiManga | undefined> {
    if (!this.live || this.busy || !this.manga?.inLibrary) return undefined
    this.busy = true
    try {
      const client = await this.store.suwayomiClient(this.server)
      if (!this.live) return undefined
      // The sheet owns only an explicit delta. Reconcile a lost reply or
      // changes by another client without undoing their other memberships.
      const current = await client.manga(this.id)
      if (!this.live) return undefined
      if (!current.inLibrary || !current.categories) throw new Error('missing_membership')
      const selected = new Set(current.categories.nodes.map((row: SuwayomiCategory): number => row.id))
      const insert = added.filter((id: number): boolean => !selected.has(id))
      const drop = removed.filter((id: number): boolean => selected.has(id))
      const manga = insert.length || drop.length ? await client.setCategories(this.id, insert, drop) : current
      if (this.live) this.manga = manga
      return manga
    } finally {
      this.busy = false
    }
  }

  dispose(): void {
    this.live = false
  }

  // The local source already lives on the server. Keep its confirmed
  // chapter identities for phone-only subtitles, but never enqueue or delete.
  get acceptsServerDownloads(): boolean {
    return this.downloaded !== undefined && (this.manga?.sourceId ?? this.manga?.source?.id) !== SUWAYOMI_LOCAL_SOURCE_ID
  }

  private markDownloads(chapters: SuwayomiChapter[]): void {
    const flags = new Map<string, boolean>()
    for (const chapter of chapters) flags.set(suwayomiChapterId(this.server, chapter.id), chapter.isDownloaded)
    this.downloaded = flags
  }

  /** @throws 登录失效或目录请求失败时让详情保留可阅读的本机目录。 */
  async load(refresh: boolean, current: () => Comic | undefined,
    phoneChapters: () => Set<string> | undefined): Promise<Comic | undefined> {
    if (!this.live || this.busy) return undefined
    this.busy = true
    try {
      const client = await this.store.suwayomiClient(this.server)
      if (!this.live) return undefined
      const result = await new SuwayomiSync(this.context).details(client, this.id, refresh)
      if (!this.live) return undefined
      const saved = current()
      const comic = suwayomiComic(this.server, result.details, saved)
      if (comic.id !== this.comicId) throw new Error('missing_catalogue')
      this.manga = result.details.manga
      if (!comic.chapterCount && (saved?.chapterCount ?? 0) > 0) {
        // A validated empty catalogue cannot authorize any per-chapter
        // server action. Keep the phone catalogue and files on screen.
        this.markDownloads(result.details.chapters)
        client.rememberDetails(result.details)
        throw new Error('missing_catalogue')
      }
      const retained = saved ?? this.comic
      if (retained) retainSuwayomiChapters(comic, retained, phoneChapters)
      client.rememberDetails(result.details)
      this.pending = result.pending
      this.markDownloads(result.details.chapters)
      this.comic = comic
      return comic
    } finally {
      this.busy = false
    }
  }

  /** @throws 收藏变更未确认时由详情提示并回读。 */
  async setLibrary(add: boolean): Promise<SuwayomiManga | undefined> {
    if (!this.live || this.busy || !this.manga || this.manga.inLibrary === add) return undefined
    this.busy = true
    try {
      const client = await this.store.suwayomiClient(this.server)
      if (!this.live) return undefined
      const manga = await client.setLibrary(this.id, add)
      if (this.live) this.manga = manga
      return manga
    } finally {
      this.busy = false
    }
  }

  // Keep the toolbar and title menu on the same per-destination eligibility.
  // A locally retained chapter missing from the server map is never a target.
  canDownload(keys: Set<string>): boolean {
    return !this.busy && this.acceptsServerDownloads &&
      Array.from(keys).some((key: string): boolean => this.downloaded?.get(key) === false)
  }

  hasQueued(keys: string[]): boolean {
    const queue = RemoteServerStore.currentSuwayomiSession(this.server)?.knownQueue
    if (!queue) return false
    const selected = new Set(keys)
    return queue.queue.some((row): boolean =>
      row.manga.id === this.id && selected.has(suwayomiChapterId(this.server, row.chapter.id)))
  }

  /** @throws 目录或队列无法核实时保留选择，不发出下载请求。 */
  async previewDownloads(keys: string[], unreadOnly: boolean = false): Promise<string[]> {
    if (!this.live || this.busy || !this.acceptsServerDownloads) return []
    this.busy = true
    try {
      const client = await this.store.suwayomiClient(this.server)
      if (!this.live) return []
      const ids = keys.filter((key: string): boolean => this.downloaded?.has(key) === true)
        .map((key: string): number => suwayomiId(key, this.server, 'chapter'))
      const wanted = await client.missingDownloads(this.id, ids, () => this.live, true, unreadOnly)
      return wanted.map((id: number): string => suwayomiChapterId(this.server, id))
    } finally {
      this.busy = false
    }
  }

  /** @throws 下载变更未确认时由详情保留原选择并回读。 */
  async download(keys: string[], remove: boolean, unreadOnly: boolean = false): Promise<boolean> {
    if (!this.live || this.busy || !keys.length || !this.comic || !this.downloaded || !this.acceptsServerDownloads) return false
    const valid = new Set<string>(this.comic.chapters.map((chapter): string => chapter.id))
    if (keys.some((key: string): boolean => !valid.has(key))) return false
    const downloads = this.downloaded
    const ids = keys.filter((key: string): boolean => remove ? downloads.get(key) === true : downloads.has(key))
      .map((key: string): number => suwayomiId(key, this.server, 'chapter'))
    if (!ids.length) return false
    this.busy = true
    try {
      const client = await this.store.suwayomiClient(this.server)
      if (!this.live) return false
      if (!remove) {
        // The validated mutation receipt is authoritative. Refreshing a
        // whole catalogue cannot revoke a confirmed enqueue on a slow link.
        return await client.enqueueMissing(this.id, ids, () => this.live, keys.length > 1, unreadOnly) > 0
      }
      let changed = false
      if (ids.length !== 1) return false
      const current = await client.chapters(this.id, ids)
      if (!this.live) return false
      if (current.length === 1 && current[0].isDownloaded) {
        try {
          await client.deleteDownload(ids[0])
        } catch (error) {
          // A vanished reply does not justify a second delete.
          const checked = await client.chapters(this.id, ids)
          if (checked.length !== 1 || checked[0].isDownloaded) throw error as Error
        }
        changed = true
      }
      const rows = await client.chapters(this.id)
      if (!this.live) return false
      client.replaceChapterFrame(this.id, rows)
      this.markDownloads(rows)
      if (changed && !rows.some((row): boolean => row.id === ids[0] && !row.isDownloaded)) {
        throw new Error('download_not_confirmed')
      }
      return changed
    } finally {
      this.busy = false
    }
  }
}
