import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { common } from '@kit.AbilityKit'
import {
  Chapter,
  Comic,
  ComicSourceKind,
  ReadingProgress,
  clampPageIndex,
  calculateProgressRatio,
} from './ComicModels'
import { ReaderSessionConfig } from './ReaderSessionStore'
import { orderedProgressChapters, ProgressChapter } from './RemoteProgressProjection'
import { RemoteServerStore } from './RemoteServerStore'
import {
  KomgaBookId,
  KomgaReadProgressDto,
} from '../remote/KomgaModels'
import {
  KavitaChapterId,
  KavitaChapterInfoDto,
  KavitaProgressDto,
} from '../remote/KavitaModels'

const KOMGA_PROGRESS_PUSH_DEBOUNCE_MS: number = 1000
const KAVITA_PROGRESS_PUSH_DEBOUNCE_MS: number = 1000

interface PendingKomgaProgressPush {
  bookId: KomgaBookId
  progress: ReadingProgress
}

interface PendingKavitaProgressPush {
  chapterId: KavitaChapterId
  progress: ReadingProgress
}

export interface PulledRemoteChapter {
  progress: ReadingProgress
  chapter: ProgressChapter
}

export class RemoteProgressSyncService {
  private context: common.UIAbilityContext
  private pushTimers: Map<string, number> = new Map<string, number>()
  private pendingPushes: Map<string, PendingKomgaProgressPush> = new Map<string, PendingKomgaProgressPush>()
  private kavitaPushTimers: Map<string, number> = new Map<string, number>()
  private pendingKavitaPushes: Map<string, PendingKavitaProgressPush> = new Map<string, PendingKavitaProgressPush>()

  constructor(context: common.UIAbilityContext) {
    this.context = context
  }

  async pull(comic: Comic): Promise<ReadingProgress | undefined> {
    if (comic.sourceKind !== ComicSourceKind.KOMGA_REMOTE && comic.sourceKind !== ComicSourceKind.KAVITA_REMOTE) {
      return undefined
    }
    const rows = comic.chapters.map((chapter: Chapter): ProgressChapter => ({
      id: chapter.id, occurrence: 0, index: chapter.index, sortKey: chapter.sortKey,
      pageCount: chapter.pageCount, updatedAt: chapter.updatedAt, loaded: chapter,
    }))
    const selected = await this.pullCatalog(comic.id, comic.sourceKind, orderedProgressChapters(comic.sourceKind, rows))
    return selected?.progress
  }

  // Selection must preserve the exact chapter occurrence. Two entries with
  // the same remote ID can have different page orders in the local library.
  async pullCatalog(comicId: string, kind: ComicSourceKind,
    chapters: ProgressChapter[]): Promise<PulledRemoteChapter | undefined> {
    let latest: PulledRemoteChapter | undefined = undefined
    for (const chapter of chapters) {
      let progress: ReadingProgress | undefined = undefined
      const pages = chapter.loaded?.pages
      if (kind === ComicSourceKind.KOMGA_REMOTE) {
        const bookId = this.parseKomgaBookId(chapter.id)
        if (bookId === undefined) return undefined
        progress = await this.pullKomgaBook(bookId, comicId, chapter.id, chapter.pageCount, [])
      } else if (kind === ComicSourceKind.KAVITA_REMOTE) {
        const chapterId = this.parseKavitaChapterId(chapter.id)
        if (chapterId === undefined) continue
        progress = await this.pullKavitaChapter(chapterId, comicId, chapter.id, chapter.pageCount, [])
      }
      if (progress !== undefined && (latest === undefined || progress.updatedAt > latest.progress.updatedAt)) {
        if (pages !== undefined) progress.pageId = pages[progress.pageIndex]?.id
        latest = { progress, chapter }
      }
      if (kind === ComicSourceKind.KOMGA_REMOTE) break
    }
    return latest
  }

  async pullSession(config: ReaderSessionConfig): Promise<ReadingProgress | undefined> {
    const bookId = this.parseKomgaBookId(config.chapterId)
    if (this.isKomgaSession(config) && bookId !== undefined) {
      return this.pullKomgaBook(bookId, config.comicId, config.chapterId, config.totalPages, config.pageIds ?? [])
    }
    const kavitaChapterId = this.parseKavitaChapterId(config.chapterId)
    if (this.isKavitaSession(config) && kavitaChapterId !== undefined) {
      return this.pullKavitaChapter(kavitaChapterId, config.comicId, config.chapterId, config.totalPages, config.pageIds ?? [])
    }
    return undefined
  }

  async push(comic: Comic, progress: ReadingProgress): Promise<void> {
    if (comic.sourceKind !== ComicSourceKind.KOMGA_REMOTE) {
      if (comic.sourceKind === ComicSourceKind.KAVITA_REMOTE) {
        const chapterId = this.parseKavitaChapterId(progress.chapterId)
        if (chapterId !== undefined) {
          this.scheduleKavitaPush(chapterId, progress)
        }
      }
      return
    }
    const bookId = this.parseKomgaBookId(progress.chapterId)
    if (bookId === undefined) {
      return
    }
    this.scheduleKomgaPush(bookId, progress)
  }

  async pushSession(config: ReaderSessionConfig, progress: ReadingProgress): Promise<void> {
    const bookId = this.parseKomgaBookId(config.chapterId)
    if (this.isKomgaSession(config) && bookId !== undefined) {
      this.scheduleKomgaPush(bookId, progress)
      return
    }
    const kavitaChapterId = this.parseKavitaChapterId(config.chapterId)
    if (this.isKavitaSession(config) && kavitaChapterId !== undefined) {
      this.scheduleKavitaPush(kavitaChapterId, progress)
    }
  }

  dispose(): void {
    this.flushPendingPushes()
  }

  flushPendingPushes(): void {
    const pendingPushes = Array.from(this.pendingPushes.values())
    this.pushTimers.forEach((timer: number) => {
      clearTimeout(timer)
    })
    this.pushTimers.clear()
    this.pendingPushes.clear()
    pendingPushes.forEach((pending: PendingKomgaProgressPush) => {
      void this.flushKomgaPush(pending)
    })
    const pendingKavitaPushes = Array.from(this.pendingKavitaPushes.values())
    this.kavitaPushTimers.forEach((timer: number) => {
      clearTimeout(timer)
    })
    this.kavitaPushTimers.clear()
    this.pendingKavitaPushes.clear()
    pendingKavitaPushes.forEach((pending: PendingKavitaProgressPush) => {
      void this.flushKavitaPush(pending)
    })
  }

  private async pullKomgaBook(
    bookId: KomgaBookId,
    comicId: string,
    chapterId: string,
    totalPages: number,
    pageIds: string[]
  ): Promise<ReadingProgress | undefined> {
    try {
      const record = await new RemoteServerStore(this.context).loadKomga()
      if (record === undefined || !chapterId.startsWith(`komga:${record.server.id}:book:`)) {
        return undefined
      }
      const remote = await new RemoteServerStore(this.context).createKomgaClient(record).getBookReadProgress(bookId)
      if (remote === undefined) {
        return undefined
      }
      const progress = this.mapKomgaProgress(comicId, chapterId, totalPages, pageIds, remote)
      console.info(`[KomgaSync] step=pull_ok page=${remote.page}`)
      return progress
    } catch (error) {
      void error
      DiagnosticLogger.warn('remote_progress_sync_service', 'pull_fail', '[KomgaSync] step=pull_fail page=0 code=remote_progress_pull_failed')
      return undefined
    }
  }

  private scheduleKomgaPush(bookId: KomgaBookId, progress: ReadingProgress): void {
    const key = progress.chapterId
    const previousTimer = this.pushTimers.get(key)
    if (previousTimer !== undefined && previousTimer > 0) {
      clearTimeout(previousTimer)
    }
    this.pendingPushes.set(key, { bookId, progress })
    const timer = setTimeout(() => {
      this.pushTimers.delete(key)
      const pending = this.pendingPushes.get(key)
      this.pendingPushes.delete(key)
      if (pending === undefined) {
        return
      }
      void this.flushKomgaPush(pending)
    }, KOMGA_PROGRESS_PUSH_DEBOUNCE_MS)
    this.pushTimers.set(key, timer)
  }

  private async flushKomgaPush(pending: PendingKomgaProgressPush): Promise<void> {
    const page = this.toKomgaPage(pending.progress)
    try {
      const store = new RemoteServerStore(this.context)
      const record = await store.loadKomga()
      if (record === undefined || !pending.progress.chapterId.startsWith(`komga:${record.server.id}:book:`)) {
        DiagnosticLogger.warn('remote_progress_sync_service', 'push_fail', `[KomgaSync] step=push_fail page=${page} code=server_unavailable`)
        return
      }
      await store.createKomgaClient(record).patchBookReadProgress(pending.bookId, page, pending.progress.completed)
      console.info(`[KomgaSync] step=push_ok page=${page}`)
    } catch (error) {
      void error
      DiagnosticLogger.warn('remote_progress_sync_service', 'push_fail', `[KomgaSync] step=push_fail page=${page} code=remote_progress_push_failed`)
    }
  }

  private async pullKavitaChapter(
    chapterId: KavitaChapterId,
    comicId: string,
    mappedChapterId: string,
    totalPages: number,
    pageIds: string[]
  ): Promise<ReadingProgress | undefined> {
    try {
      const store = new RemoteServerStore(this.context)
      const record = await store.loadKavita()
      if (record === undefined || !mappedChapterId.startsWith(`kavita:${record.server.id}:chapter:`)) {
        return undefined
      }
      const remote = await store.createKavitaClient(record).getReadProgress(chapterId)
      if (remote.pageNum <= 0) {
        return undefined
      }
      const progress = this.mapKavitaProgress(comicId, mappedChapterId, totalPages, pageIds, remote)
      console.info(`[KavitaSync] step=pull_ok page=${remote.pageNum}`)
      return progress
    } catch (error) {
      void error
      DiagnosticLogger.warn('remote_progress_sync_service', 'pull_fail', '[KavitaSync] step=pull_fail page=0 code=remote_progress_pull_failed')
      return undefined
    }
  }

  private scheduleKavitaPush(chapterId: KavitaChapterId, progress: ReadingProgress): void {
    const key = progress.chapterId
    const previousTimer = this.kavitaPushTimers.get(key)
    if (previousTimer !== undefined && previousTimer > 0) {
      clearTimeout(previousTimer)
    }
    this.pendingKavitaPushes.set(key, { chapterId, progress })
    const timer = setTimeout(() => {
      this.kavitaPushTimers.delete(key)
      const pending = this.pendingKavitaPushes.get(key)
      this.pendingKavitaPushes.delete(key)
      if (pending === undefined) {
        return
      }
      void this.flushKavitaPush(pending)
    }, KAVITA_PROGRESS_PUSH_DEBOUNCE_MS)
    this.kavitaPushTimers.set(key, timer)
  }

  private async flushKavitaPush(pending: PendingKavitaProgressPush): Promise<void> {
    const page = this.toKavitaPageNum(pending.progress)
    try {
      const store = new RemoteServerStore(this.context)
      const record = await store.loadKavita()
      if (record === undefined || !pending.progress.chapterId.startsWith(`kavita:${record.server.id}:chapter:`)) {
        DiagnosticLogger.warn('remote_progress_sync_service', 'push_fail', `[KavitaSync] step=push_fail page=${page} code=server_unavailable`)
        return
      }
      const client = store.createKavitaClient(record)
      const info = await client.getChapterInfo(pending.chapterId)
      await client.saveReadProgress(this.createKavitaProgressPayload(pending.chapterId, page, info))
      console.info(`[KavitaSync] step=push_ok page=${page}`)
    } catch (error) {
      void error
      DiagnosticLogger.warn('remote_progress_sync_service', 'push_fail', `[KavitaSync] step=push_fail page=${page} code=remote_progress_push_failed`)
    }
  }

  private mapKomgaProgress(
    comicId: string,
    chapterId: string,
    totalPages: number,
    pageIds: string[],
    remote: KomgaReadProgressDto
  ): ReadingProgress {
    const pageIndex = clampPageIndex(remote.page - 1, totalPages)
    return {
      comicId,
      chapterId,
      pageId: pageIndex < pageIds.length ? pageIds[pageIndex] : undefined,
      pageIndex,
      totalPages,
      progressRatio: calculateProgressRatio(pageIndex, totalPages),
      completed: remote.completed || totalPages <= 0 || pageIndex >= totalPages - 1,
      updatedAt: this.parseRemoteTimestamp(remote.lastModified, remote.readDate, remote.created),
    }
  }

  private mapKavitaProgress(
    comicId: string,
    chapterId: string,
    totalPages: number,
    pageIds: string[],
    remote: KavitaProgressDto
  ): ReadingProgress {
    const pageIndex = clampPageIndex(remote.pageNum - 1, totalPages)
    return {
      comicId,
      chapterId,
      pageId: pageIndex < pageIds.length ? pageIds[pageIndex] : undefined,
      pageIndex,
      totalPages,
      progressRatio: calculateProgressRatio(pageIndex, totalPages),
      completed: totalPages <= 0 || remote.pageNum >= totalPages,
      updatedAt: this.parseRemoteTimestamp(remote.lastModifiedUtc),
    }
  }

  private toKomgaPage(progress: ReadingProgress): number {
    return progress.pageIndex + 1
  }

  private toKavitaPageNum(progress: ReadingProgress): number {
    if (progress.completed) {
      return progress.totalPages
    }
    return progress.pageIndex + 1
  }

  private createKavitaProgressPayload(chapterId: KavitaChapterId, pageNum: number, info: KavitaChapterInfoDto): KavitaProgressDto {
    if (info.volumeId === undefined || info.seriesId === undefined || info.libraryId === undefined) {
      throw new Error('kavita_progress_context_missing')
    }
    return {
      volumeId: info.volumeId,
      chapterId,
      pageNum,
      seriesId: info.seriesId,
      libraryId: info.libraryId,
    } as KavitaProgressDto
  }

  private parseRemoteTimestamp(primary?: string, secondary?: string, tertiary?: string): number {
    const candidates: string[] = []
    if (primary !== undefined) {
      candidates.push(primary)
    }
    if (secondary !== undefined) {
      candidates.push(secondary)
    }
    if (tertiary !== undefined) {
      candidates.push(tertiary)
    }
    for (let index = 0; index < candidates.length; index += 1) {
      const parsed = Date.parse(candidates[index])
      if (!Number.isNaN(parsed)) {
        return parsed
      }
    }
    return Date.now()
  }

  private isKomgaSession(config: ReaderSessionConfig): boolean {
    return config.comicId.startsWith('komga:') && config.chapterId.includes(':book:')
  }

  private isKavitaSession(config: ReaderSessionConfig): boolean {
    return config.comicId.startsWith('kavita:') && config.chapterId.includes(':chapter:')
  }

  private parseKomgaBookId(chapterId: string): KomgaBookId | undefined {
    const marker = ':book:'
    const index = chapterId.indexOf(marker)
    if (!chapterId.startsWith('komga:') || index < 0) {
      return undefined
    }
    const bookId = chapterId.slice(index + marker.length)
    return bookId.length === 0 ? undefined : bookId
  }

  private parseKavitaChapterId(chapterId: string): KavitaChapterId | undefined {
    const marker = ':chapter:'
    const index = chapterId.indexOf(marker)
    if (!chapterId.startsWith('kavita:') || index < 0) {
      return undefined
    }
    const parsed = Number.parseInt(chapterId.slice(index + marker.length), 10)
    if (!Number.isFinite(parsed) || parsed <= 0) {
      return undefined
    }
    return parsed
  }
}
