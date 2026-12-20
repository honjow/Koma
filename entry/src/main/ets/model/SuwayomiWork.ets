import type { SuwayomiMigrationRequest } from './SuwayomiMigrationService'
import { common } from '@kit.AbilityKit'
import { url } from '@kit.ArkTS'
import { syncReadingWorkAddress } from '../deviceSync/DeviceSyncData'
import type { SuwayomiClient } from '../remote/SuwayomiClient'
import { SUWAYOMI_LOCAL_SOURCE_ID, SuwayomiManga, SuwayomiCategory, SuwayomiSource, SuwayomiChapter, SuwayomiDetails,
  retainSuwayomiChapters, suwayomiChapterId, suwayomiComic,
  suwayomiId, suwayomiSavedCatalogue, suwayomiDownloadedComic } from '../remote/SuwayomiModels'
import { Chapter, Comic, copyComicShell } from './ComicModels'
import { OfflineDownloadQueueEntry } from './OfflineDownloadQueueStore'
import { OfflineDownloadStatus } from './OfflineDownloadStore'
import { RemoteServerStore } from './RemoteServerStore'
import { SuwayomiSync } from './SuwayomiSync'

// An extension's work page is distinct from its relative manga key and the
// authenticated server. Apply the same checks to a WebView's final location.
export function suwayomiPublicPage(value: string | null | undefined, server: string): string | undefined {
  if (typeof value !== 'string' || !syncReadingWorkAddress(value)) return undefined
  try {
    // A public page can redirect to a sign-in flow. Session path parameters
    // and OAuth callbacks must never become an external share or browser URI.
    let decoded = value
    for (let pass = 0; pass < 3 && /%[a-f0-9]{2}/i.test(decoded); pass++) {
      decoded = decodeURIComponent(decoded)
    }
    if (/%[a-f0-9]{2}/i.test(decoded) || /[/?&#;](?:jsessionid|phpsessid|sid|code|oauth_verifier)\s*=/i.test(decoded)) {
      return undefined
    }
    const page = url.URL.parseURL(value)
    const host = page.hostname.toLowerCase().replace(/\.$/, '')
    const owner = url.URL.parseURL(server).hostname.toLowerCase().replace(/\.$/, '')
    if (host === owner || !host.includes('.') || /(?:^|\.)(?:localhost|local|lan|internal|home\.arpa)$/.test(host) ||
      !/^[a-z0-9-]+(?:\.[a-z0-9-]+)*\.[a-z][a-z0-9-]*$/.test(host) ||
      page.username || page.password || page.port === '0') return undefined
    return value
  } catch (_error) {
    return undefined
  }
}

// One native detail destination owns the remote work. Membership and files
// on the server must never stand in for Koma's favorite or phone downloads.
@ObservedV2
export class SuwayomiWork {
  readonly server: string
  readonly id: number
  readonly comicId: string
  @Trace manga?: SuwayomiManga
  @Trace downloaded?: Map<string, boolean>
  // A previous shelf check identifies local copies for display. Only the
  // live session's download map can enable server mutations.
  @Trace savedChapters?: Set<string>
  @Trace busy: boolean = false
  @Trace pending: boolean = false
  sourceFailure?: Error
  readingChanged: boolean = false
  @Trace comic?: Comic
  private readonly store: RemoteServerStore
  private readonly context: common.UIAbilityContext
  private live: boolean = true
  private frame?: SuwayomiDetails
  private frameOwner?: SuwayomiClient

  get canMigrate(): boolean {
    const row = this.manga
    return this.live && !this.busy && !!this.frameOwner && !!this.frame && row?.id === this.id &&
      row.inLibrary && !!row.sourceId && row.sourceId === this.frame.manga.sourceId &&
      RemoteServerStore.currentSuwayomiSession(this.server) === this.frameOwner
  }

  migrationRequest(): SuwayomiMigrationRequest | undefined {
    if (!this.canMigrate || !this.frameOwner || !this.frame || !this.manga?.sourceId) return undefined
    return { client: this.frameOwner, origins: [{ comic: suwayomiComic(this.server, this.frame), sourceId: this.manga.sourceId }] }
  }

  // Category and favourite receipts replace manga, but do not replace the
  // catalogue. Never take a link from an old backup or a different login.
  get webUrl(): string | undefined {
    const row = this.frame?.manga
    if (!row || row.id !== this.id || !row.sourceId || row.sourceId === SUWAYOMI_LOCAL_SOURCE_ID ||
      (row.source && row.source.id !== row.sourceId)) return undefined
    return this.publicPage(row.realUrl)
  }

  publicPage(value: string | null | undefined): string | undefined {
    const client = this.frameOwner
    if (!this.live || !client || RemoteServerStore.currentSuwayomiSession(this.server) !== client) return undefined
    return suwayomiPublicPage(value, client.baseUrl)
  }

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

  // Queued, failed and partial tasks keep their own records but can't
  // replace a missing server chapter in a readable sequence.
  static completedChapters(rows: OfflineDownloadQueueEntry[]): Set<string> {
    return new Set(rows.filter((row: OfflineDownloadQueueEntry): boolean =>
      row.status === OfflineDownloadStatus.DOWNLOADED && row.pageCount > 0)
      .map((row: OfflineDownloadQueueEntry): string => row.chapterId))
  }

  fromShelf(stored: Comic, phoneChapters: () => Set<string> | undefined): Comic {
    const ids = stored.sourceMetadata?.sharedChapterIds
    this.savedChapters = ids === undefined ? undefined : new Set(ids)
    this.comic = suwayomiSavedCatalogue(stored, phoneChapters)
    return this.comic
  }

  // Queue events can retire the final local copy, or supply the first one.
  // Update the detail and its reader snapshot together, even while offline.
  projectDownloads(rows: OfflineDownloadQueueEntry[], saved: () => Comic | undefined): Comic | undefined {
    const before = this.comic
    if (!before) return undefined
    const completed = SuwayomiWork.completedChapters(rows)
    // A shelf check may have finished with this screen still open.
    const latest = RemoteServerStore.currentSuwayomiSession(this.server)?.detailsPreview(this.id)
    if (latest && latest !== this.frame) return this.preview(saved, () => completed)
    if (!this.frame) {
      // A cold open can fail while a shelf check succeeds. Only consult
      // the persisted sequence when no live detail has superseded it.
      const stored = saved()
      const ids = stored?.sourceMetadata?.sharedChapterIds
      const old = before.sourceMetadata?.sharedChapterIds
      if (stored && ids && (!old || ids.length !== old.length || ids.some((id: string, i: number): boolean => id !== old[i]))) {
        return this.fromShelf(stored, () => completed)
      }
    }
    const live = this.downloaded ?? this.savedChapters
    const shown = new Set(before.chapters.map((row: Chapter): string => row.id))
    if (!live && before.sourceMetadata?.sharedChapterIds === undefined && saved()) return undefined
    const removed = before.chapters.some((row: Chapter): boolean => !live?.has(row.id) && !completed.has(row.id))
    const added = Array.from(completed).some((id: string): boolean => !shown.has(id))
    if (!removed && !added) return undefined
    const next = copyComicShell(before, 'shallow')
    // Always rebuild the local tail in saved order, not completion order.
    next.chapters = next.chapters.filter((row: Chapter): boolean => live?.has(row.id) === true)
    next.pageCount = next.chapters.reduce((sum: number, row: Chapter): number => sum + row.pageCount, 0)
    const retained = saved() ?? suwayomiDownloadedComic(this.comicId,
      rows.filter((row: OfflineDownloadQueueEntry): boolean => completed.has(row.chapterId)))
    if (retained) retainSuwayomiChapters(next, retained, () => completed)
    if (!live) next.chapterCount = next.chapters.length
    this.comic = next
    return next
  }

  // Called synchronously by the shared native detail's initial seed, before
  // the navigation transition. Keep the phone's saved catalogue authoritative.
  preview(current?: () => Comic | undefined, phoneChapters?: () => Set<string> | undefined): Comic | undefined {
    const client = RemoteServerStore.currentSuwayomiSession(this.server)
    const initial = client?.detailsPreview(this.id)
    if (!client || !initial) return undefined
    const saved = current?.()
    const merged = suwayomiComic(this.server, initial, saved)
    const retained = saved ?? this.comic
    if (retained) retainSuwayomiChapters(merged, retained, phoneChapters)
    this.frame = initial
    this.frameOwner = client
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

  /** @throws 先读取当前归属，写入回执由同一会话核对，详情只保留未完成的选择。 */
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
      if (!current.inLibrary) {
        this.manga = current
        throw new Error('missing_membership')
      }
      if (!current.categories) throw new Error('missing_membership')
      const selected = new Set(current.categories.nodes.map((row: SuwayomiCategory): number => row.id))
      const insert = added.filter((id: number): boolean => !selected.has(id))
      const drop = removed.filter((id: number): boolean => selected.has(id))
      const manga = insert.length || drop.length ? await client.setCategories(this.id, insert, drop,
        (confirmed: SuwayomiManga): void => {
          if (this.live) this.manga = confirmed
        }) : current
      if (this.live) this.manga = manga
      return manga
    } finally {
      this.busy = false
    }
  }

  dispose(): void {
    this.live = false
    this.frameOwner = undefined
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
      // A shelf check can finish while progress is being reconciled.
      const details = client.detailsPreview(this.id) ?? result.details
      const comic = suwayomiComic(this.server, details, saved)
      if (comic.id !== this.comicId) throw new Error('missing_catalogue')
      this.frame = details
      this.frameOwner = client
      this.manga = details.manga
      // Only a complete catalogue reaches this point. A failed source fetch
      // may still be accompanied by a separately verified server directory.
      const retained = saved ?? this.comic
      if (retained) retainSuwayomiChapters(comic, retained, phoneChapters)
      this.pending = result.pending
      this.sourceFailure = details === result.details && result.sourceFailure ? result.sourceFailure as Error : undefined
      this.readingChanged = result.changed
      this.markDownloads(details.chapters)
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
      const manga = await client.setLibrary(this.id, add, (confirmed: SuwayomiManga): void => {
        if (this.live) this.manga = confirmed
      })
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
      if (ids.length !== 1) return false
      const changed = await client.deleteDownload(this.id, ids[0], () => this.live)
      if (!this.live) return false
      // A Web deletion discovered before the command also clears this
      // badge. Never replace the full catalogue with a one-chapter query.
      const next = new Map<string, boolean>(this.downloaded)
      next.set(suwayomiChapterId(this.server, ids[0]), false)
      this.downloaded = next
      return changed
    } finally {
      this.busy = false
    }
  }
}
