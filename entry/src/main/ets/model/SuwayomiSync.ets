import { common } from '@kit.AbilityKit'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { SuwayomiClient } from '../remote/SuwayomiClient'
import { SuwayomiChapter, SuwayomiChapterPatch, suwayomiChapterId, suwayomiComicId, SuwayomiDetails, suwayomiId } from '../remote/SuwayomiModels'
import { BackupRestoreActivity } from './BackupRestoreActivity'
import { bindSuwayomiChanges, SuwayomiPending } from './ReaderRdbStorage'
import { appReaderSessionStore, ChapterReadingState, PersistentReaderSessionStore, ReaderChapterKey } from './ReaderSessionStore'
import { RemoteServerStore } from './RemoteServerStore'
import { mergeSuwayomiChapter, suwayomiPatch } from './SuwayomiProgress'

// Serialise only this manga. A stale pull must not run after a newer write
// was acknowledged, even if a foreground pass and the detail screen overlap.
const operations = new Map<string, Promise<void>>()

async function ordered<T>(comicId: string, run: () => Promise<T>): Promise<T> {
  const previous = operations.get(comicId) ?? Promise.resolve()
  const request = previous.then(run)
  const end = request.then((): void => {}, (): void => {})
  operations.set(comicId, end)
  try {
    return await request
  } finally {
    if (operations.get(comicId) === end) operations.delete(comicId)
  }
}

export interface SuwayomiReconciliation {
  changed: boolean
  pending: boolean
}

export interface SuwayomiDetailResult {
  details: SuwayomiDetails
  pending: boolean
}

interface ChapterChanges {
  patch: SuwayomiChapterPatch
  ids: number[]
  writes: SuwayomiPending[]
}

const CHAPTER_BATCH: number = 100

export class SuwayomiSync {
  private readonly context: common.UIAbilityContext
  private readonly sessions: PersistentReaderSessionStore
  private timer: number = -1
  private sending: boolean = false
  private again: boolean = false

  constructor(context: common.UIAbilityContext) {
    this.context = context
    this.sessions = appReaderSessionStore(context.filesDir)
  }

  bind(): void {
    bindSuwayomiChanges((): void => { this.schedule() })
    this.schedule()
  }

  schedule(): void {
    if (this.timer >= 0) return
    this.timer = setTimeout((): void => {
      this.timer = -1
      void this.sendPending()
    }, 800)
  }

  async sendPending(): Promise<void> {
    if (this.sending) {
      this.again = true
      return
    }
    this.sending = true
    try {
      if (BackupRestoreActivity.isRestoring()) return
      const store = new RemoteServerStore(this.context)
      const record = await store.loadSuwayomi()
      if (!record) return
      const server = record.server.id
      const changes = this.sessions.pendingSuwayomi(server)
      const works = new Set<string>()
      for (const row of changes) works.add(row.comicId)
      for (const comicId of Array.from(works)) {
        try {
          await this.sync(server, comicId, true)
        } catch (_error) {
          DiagnosticLogger.warn('suwayomi', 'write_pending', '[Suwayomi] retained local edits')
        }
      }
    } catch (_error) {
      DiagnosticLogger.warn('suwayomi', 'sync_pending', '[Suwayomi] sync unavailable')
    } finally {
      this.sending = false
      if (this.again) {
        this.again = false
        this.schedule()
      }
    }
  }

  /** @throws 同步失败时由后台任务保留本机记录，待下次联网重试。 */
  async sync(server: string, comicId: string, writesOnly: boolean = false): Promise<SuwayomiReconciliation> {
    const id = suwayomiId(comicId, server, 'manga')
    return ordered<SuwayomiReconciliation>(comicId, async (): Promise<SuwayomiReconciliation> => {
      const client = await new RemoteServerStore(this.context).suwayomiClient(server)
      const revision = BackupRestoreActivity.revision()
      if (!writesOnly) return this.reconcile(client, id, await client.chapters(id), revision)
      // A page turn only needs the touched chapters. Never fetch or hydrate
      // a long series to send a bookmark.
      const changes = this.sessions.pendingSuwayomi(server, comicId)
      if (!changes.length) return { changed: false, pending: false }
      const ids = changes.map((item: SuwayomiPending): number => suwayomiId(item.chapterId, server, 'chapter'))
      const rows: SuwayomiChapter[] = []
      for (let i = 0; i < ids.length; i += CHAPTER_BATCH) {
        rows.push(...await client.chapters(id, ids.slice(i, i + CHAPTER_BATCH)))
      }
      return this.reconcile(client, id, rows, revision, true)
    })
  }

  async details(client: SuwayomiClient, id: number, refresh: boolean): Promise<SuwayomiDetailResult> {
    return ordered<SuwayomiDetailResult>(suwayomiComicId(client.serverId, id), async (): Promise<SuwayomiDetailResult> => {
      const revision = BackupRestoreActivity.revision()
      const details = await client.details(id, refresh)
      const result = await this.reconcile(client, id, details.chapters, revision)
      return { details, pending: result.pending }
    })
  }

  /** @throws 本机状态读取失败或恢复中断时由调用方保留待发送记录。 */
  private async reconcile(client: SuwayomiClient, manga: number, rows: SuwayomiChapter[],
    revision: number, scoped: boolean = false): Promise<SuwayomiReconciliation> {
    const server = client.serverId
    const comicId = suwayomiComicId(server, manga)
    const current = (): void => {
      if (BackupRestoreActivity.isRestoring() || BackupRestoreActivity.revision() !== revision) {
        throw new Error('sync_local_busy')
      }
    }
    current()
    const pending = this.sessions.pendingSuwayomi(server, comicId)
    const indices = new Map<number, number>()
    rows.forEach((row: SuwayomiChapter, index: number): void => { indices.set(row.id, index) })
    const grouped = new Map<string, ChapterChanges>()
    const confirmed: SuwayomiPending[] = []
    for (const change of pending) {
      const id = suwayomiId(change.chapterId, server, 'chapter')
      const index = indices.get(id)
      if (index === undefined) continue
      const patch = suwayomiPatch(change, rows[index])
      if (patch.lastPageRead === undefined && patch.isRead === undefined && patch.isBookmarked === undefined) {
        confirmed.push(change)
        continue
      }
      const key = JSON.stringify(patch)
      let group = grouped.get(key)
      if (!group) {
        group = { patch, ids: [], writes: [] }
        grouped.set(key, group)
      }
      group.ids.push(id)
      group.writes.push(change)
    }
    for (const group of Array.from(grouped.values())) {
      for (let i = 0; i < group.ids.length; i += CHAPTER_BATCH) {
        current()
        try {
          const updated = await client.updateChapters(group.ids.slice(i, i + CHAPTER_BATCH), manga, group.patch)
          for (const row of updated) rows[indices.get(row.id)!] = row
          confirmed.push(...group.writes.slice(i, i + CHAPTER_BATCH))
        } catch (_error) {
          // Keep unconfirmed edits and still import unrelated server changes.
          continue
        }
      }
    }
    current()
    if (confirmed.length) this.sessions.acknowledgeSuwayomi(confirmed)
    const remaining = new Map<string, SuwayomiPending>()
    for (const item of this.sessions.pendingSuwayomi(server, comicId)) remaining.set(item.chapterId, item)
    if (scoped) {
      this.sessions.prepareUpdateChapterStates(rows.map((row: SuwayomiChapter): ReaderChapterKey => {
        return { comicId, chapterId: suwayomiChapterId(server, row.id) }
      }))
    } else this.sessions.prepareWorkChapterStates(comicId)
    let recent = this.sessions.getProgress(comicId)
    const changes: ChapterReadingState[] = []
    for (const remote of rows) {
      const key = suwayomiChapterId(server, remote.id)
      const state = mergeSuwayomiChapter(comicId, key, remote, this.sessions.chapterReadingState(comicId, key),
        remaining.get(key))
      if (!state) continue
      changes.push(state)
      // A removed history stays removed. Chapter resume remains available
      // from detail, and only actually opening the reader creates history.
      if (recent && state.position && (recent.chapterId === key || state.position.updatedAt > recent.updatedAt)) {
        recent = state.position
      }
    }
    if (changes.length) {
      this.sessions.applySuwayomi(comicId, changes, recent)
      const history = this.sessions.getRemoteHistory(comicId)
      if (recent && history?.kind === 'suwayomi' && history.chapterId !== recent.chapterId) {
        history.chapterId = recent.chapterId
        history.chapterTitle = rows.find((row: SuwayomiChapter): boolean =>
          suwayomiChapterId(server, row.id) === history.chapterId)?.name
        this.sessions.saveRemoteHistory(history)
      }
    }
    return { changed: changes.length > 0, pending: remaining.size > 0 }
  }
}
