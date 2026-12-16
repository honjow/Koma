import { common } from '@kit.AbilityKit'
import { SuwayomiManga, SuwayomiChapter, retainSuwayomiChapters, suwayomiChapterId, suwayomiComic,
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

  dispose(): void {
    this.live = false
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
      if (comic.id !== this.comicId || (!comic.chapterCount && (saved?.chapterCount ?? 0) > 0)) {
        throw new Error('missing_catalogue')
      }
      if (saved) retainSuwayomiChapters(comic, saved, phoneChapters)
      this.pending = result.pending
      this.manga = result.details.manga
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

  /** @throws 下载变更未确认时由详情保留原选择并回读。 */
  async download(keys: string[], remove: boolean): Promise<boolean> {
    if (!this.live || this.busy || !keys.length || !this.comic || !this.downloaded) return false
    const valid = new Set<string>(this.comic.chapters.map((chapter): string => chapter.id))
    if (keys.some((key: string): boolean => !valid.has(key))) return false
    const downloads = this.downloaded
    const ids = keys.filter((key: string): boolean => downloads.get(key) === remove)
      .map((key: string): number => suwayomiId(key, this.server, 'chapter'))
    if (!ids.length) return false
    this.busy = true
    try {
      const client = await this.store.suwayomiClient(this.server)
      if (!this.live) return false
      if (remove) {
        if (ids.length !== 1) return false
        await client.deleteDownload(ids[0])
        this.markDownloads(await client.chapters(this.id))
      } else {
        const queue = await client.queue()
        const existing = new Set<number>(queue.queue.map((row): number => row.chapter.id))
        const wanted = ids.filter((id: number): boolean => !existing.has(id))
        if (this.live && wanted.length) await client.enqueue(wanted)
      }
      return this.live
    } finally {
      this.busy = false
    }
  }
}
