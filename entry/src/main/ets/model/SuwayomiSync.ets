import { common } from '@kit.AbilityKit'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { SuwayomiClient } from '../remote/SuwayomiClient'
import type { PrivateLibraryRequestError } from '../remote/PrivateLibraryRequest'
import { SuwayomiChapter, SuwayomiChapterPatch, suwayomiChapterId, suwayomiComicId, SuwayomiDetails, suwayomiId } from '../remote/SuwayomiModels'
import { BackupRestoreActivity } from './BackupRestoreActivity'
import { bindSuwayomiChanges, SuwayomiPending, suwayomiReadRevision } from './ReaderRdbStorage'
import { appReaderSessionStore, ChapterReadingState, copyReadingProgress, PersistentReaderSessionStore, ReaderChapterKey } from './ReaderSessionStore'
import { RemoteServerStore } from './RemoteServerStore'
import { deferSuwayomiPage, mergeSuwayomiChapter, suwayomiPatch } from './SuwayomiProgress'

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

export interface SuwayomiDetailResult extends SuwayomiReconciliation {
  details: SuwayomiDetails
  sourceFailure?: PrivateLibraryRequestError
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
  private onReconciled?: (comicId: string) => void

  constructor(context: common.UIAbilityContext) {
    this.context = context
    this.sessions = appReaderSessionStore(context.filesDir)
  }

  // Keep the same per-work ordering as foreground reconciliation. A migration
  // cannot acknowledge local outbox writes or remove a work they still address.
  async migrate<T>(client: SuwayomiClient, original: string, target: string,
    current: () => boolean, run: (check: () => void) => Promise<T>): Promise<T> {
    if (original === target) throw new Error('migration_same_manga')
    const keys = [original, target].sort()
    const guards = keys.map((key: string): (() => void) => this.guard(key))
    const check = (): void => {
      if (!current() || RemoteServerStore.currentSuwayomiSession(client.serverId) !== client) {
        throw new Error('migration_source_changed')
      }
      for (const guard of guards) guard()
      for (const key of keys) {
        if (this.sessions.pendingSuwayomi(client.serverId, key).length) throw new Error('sync_local_busy')
      }
    }
    return ordered<T>(keys[0], (): Promise<T> => ordered<T>(keys[1], (): Promise<T> => {
      check()
      return run(check)
    }))
  }

  // Isolated verification suppresses unsolicited work on launch. Keep
  // explicit chapter actions and ordinary user launches on the real path.
  bind(sendOnLaunch: boolean, onReconciled?: (comicId: string) => void): void {
    this.onReconciled = onReconciled
    bindSuwayomiChanges((): void => { this.schedule() })
    if (sendOnLaunch) this.schedule()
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
          const result = await this.sync(server, comicId, true)
          // A read receipt can also carry a bookmark from another device.
          // Publish only the reconciled work, after the RDB commit.
          if (result.changed) this.onReconciled?.(comicId)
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

  // Capture at admission, before waiting for a prior request on this work.
  // Erasing one work invalidates its stale responses, not other works.
  private guard(comicId: string): (sent?: SuwayomiPending[]) => void {
    const revision = BackupRestoreActivity.revision()
    const erased = this.sessions.suwayomiEraseRevision(comicId)
    return (sent?: SuwayomiPending[]): void => {
      if (BackupRestoreActivity.isRestoring()) throw new Error('sync_local_busy')
      const restored = BackupRestoreActivity.revision() !== revision
      const cleared = this.sessions.suwayomiEraseRevision(comicId) !== erased
      if (!restored && !cleared) return
      // Never attach an old page receipt to imported state. A retained
      // bookmark is still protected by its exact outbox revision.
      if (sent && cleared) this.sessions.fenceErasedSuwayomiUploads(sent, !restored)
      throw new Error('sync_local_busy')
    }
  }

  /** @throws 同步失败时由后台任务保留本机记录，待下次联网重试。 */
  async sync(server: string, comicId: string, writesOnly: boolean = false): Promise<SuwayomiReconciliation> {
    const id = suwayomiId(comicId, server, 'manga')
    const current = this.guard(comicId)
    return ordered<SuwayomiReconciliation>(comicId, async (): Promise<SuwayomiReconciliation> => {
      current()
      const client = await new RemoteServerStore(this.context).suwayomiClient(server)
      current()
      if (!writesOnly) return this.reconcile(client, id, await client.chapters(id), current)
      // A page turn only needs the touched chapters. Never fetch or hydrate
      // a long series to send a bookmark.
      const changes = this.sessions.pendingSuwayomi(server, comicId)
      if (!changes.length) return { changed: false, pending: false }
      const ids = changes.map((item: SuwayomiPending): number => suwayomiId(item.chapterId, server, 'chapter'))
      const rows: SuwayomiChapter[] = []
      for (let i = 0; i < ids.length; i += CHAPTER_BATCH) {
        rows.push(...await client.chapters(id, ids.slice(i, i + CHAPTER_BATCH), true))
      }
      return this.reconcile(client, id, rows, current, true, true)
    })
  }

  // Share the same per-work ordering and journal as chapter actions in
  // detail. A pending offline flag can contradict a later bulk action even
  // when the server already has exactly the value the user just selected.
  /** @throws 读回失败时保留本机意图，交给下次同步核对。 */
  async markRead(client: SuwayomiClient, manga: number, read: boolean, selected?: number[],
    active: () => boolean = (): boolean => true): Promise<number> {
    const server = client.serverId
    const comicId = suwayomiComicId(server, manga)
    const current = this.guard(comicId)
    return ordered<number>(comicId, async (): Promise<number> => {
      current()
      if (!active() || BackupRestoreActivity.isRestoring()) throw new Error('sync_local_busy')
      const before = this.sessions.pendingSuwayomi(server, comicId)
      const rows: SuwayomiChapter[] = []
      if (!selected) rows.push(...await client.chapters(manga))
      else {
        for (let i = 0; i < selected.length; i += CHAPTER_BATCH) {
          if (!active()) throw new Error('sync_local_busy')
          rows.push(...await client.chapters(manga, selected.slice(i, i + CHAPTER_BATCH)))
        }
      }
      current()
      if (!active()) throw new Error('sync_local_busy')
      const now = this.sessions.pendingSuwayomi(server, comicId)
      const old = new Map<string, SuwayomiPending>()
      for (const item of before) old.set(item.chapterId, item)
      const pending = new Map<string, SuwayomiPending>()
      for (const item of now) pending.set(item.chapterId, item)
      const keys: string[] = []
      for (const row of rows) {
        const key = suwayomiChapterId(server, row.id)
        const entry = pending.get(key)
        // Only a newer read/unread edit supersedes this command. A bookmark
        // can advance the same journal row without changing its read intent.
        if (entry?.read !== undefined && suwayomiReadRevision(entry) !== suwayomiReadRevision(old.get(key))) continue
        if (row.isRead !== read || (entry?.read !== undefined && entry.read !== read)) keys.push(key)
      }
      if (keys.length) this.sessions.queueSuwayomiRead(server, comicId, keys, read)
      if (!rows.length) return 0
      const result = await this.reconcile(client, manga, rows, current, true)
      if (result.pending) {
        const wanted = new Set(keys)
        const unsent = this.sessions.pendingSuwayomi(server, comicId)
        if (unsent.some((item: SuwayomiPending): boolean => wanted.has(item.chapterId) && item.read === read)) {
          throw new Error('suwayomi_sync_pending')
        }
      }
      // Only count chapters this command changed. The catalogue may have
      // advanced between selection and confirmation.
      const confirmed = new Set(keys)
      return rows.filter((row: SuwayomiChapter): boolean => row.isRead === read &&
        confirmed.has(suwayomiChapterId(server, row.id))).length
    })
  }

  async details(client: SuwayomiClient, id: number, refresh: boolean): Promise<SuwayomiDetailResult> {
    const comicId = suwayomiComicId(client.serverId, id)
    const current = this.guard(comicId)
    return ordered<SuwayomiDetailResult>(comicId, async (): Promise<SuwayomiDetailResult> => {
      current()
      let sourceFailure: PrivateLibraryRequestError | undefined
      const details = await client.details(id, refresh, true, (failure: PrivateLibraryRequestError): void => {
        sourceFailure = failure
      })
      const result = await this.reconcile(client, id, details.chapters, current)
      return { details, pending: result.pending, changed: result.changed, sourceFailure }
    })
  }

  /** @throws 本机状态读取失败或恢复中断时由调用方保留待发送记录。 */
  private async reconcile(client: SuwayomiClient, manga: number, rows: SuwayomiChapter[],
    current: (sent?: SuwayomiPending[]) => void, scoped: boolean = false, writesOnly: boolean = false): Promise<SuwayomiReconciliation> {
    const server = client.serverId
    const comicId = suwayomiComicId(server, manga)
    current()
    const pending = this.sessions.pendingSuwayomi(server, comicId)
    const indices = new Map<number, number>()
    rows.forEach((row: SuwayomiChapter, index: number): void => { indices.set(row.id, index) })
    const grouped = new Map<string, ChapterChanges>()
    const pageReplies = new Map<number, number>()
    const confirmed: SuwayomiPending[] = []
    const bookmarkOnly = new Map<string, number>()
    for (const change of pending) {
      const id = suwayomiId(change.chapterId, server, 'chapter')
      const index = indices.get(id)
      if (index === undefined) continue
      if (writesOnly && change.page === undefined && change.read === undefined) {
        bookmarkOnly.set(change.chapterId, change.erasedThrough ?? 0)
      }
      const patch = suwayomiPatch(change, rows[index])
      change.deferPage = deferSuwayomiPage(change, rows[index])
      if (change.deferPage && change.read === undefined && change.bookmarked === undefined) continue
      // A previous upload may have committed without returning its reply.
      // Reconfirming the pending page is not another turn. A different page
      // follows the ordinary timestamp comparison, even in the same batch.
      if (!change.deferPage && change.page !== undefined && change.page === rows[index].lastPageRead &&
        patch.lastPageRead === undefined) {
        pageReplies.set(id, change.page)
        const serverTime = Number(rows[index].lastReadAt) * 1000
        if (Number.isSafeInteger(serverTime) && serverTime > 0) {
          change.acknowledgedPage = change.page
          change.acknowledgedTime = serverTime
        }
      }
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
        const sent = group.writes.slice(i, i + CHAPTER_BATCH)
        try {
          const updated = await client.updateChapters(group.ids.slice(i, i + CHAPTER_BATCH), manga, group.patch)
          for (const row of updated) rows[indices.get(row.id)!] = row
          for (const change of sent) {
            if (group.patch.lastPageRead !== undefined) {
              const id = suwayomiId(change.chapterId, server, 'chapter')
              const reply = rows[indices.get(id)!]
              const time = Number(reply.lastReadAt) * 1000
              if (group.patch.lastPageRead === reply.lastPageRead && Number.isSafeInteger(time) && time > 0) {
                pageReplies.set(id, reply.lastPageRead)
                change.acknowledgedPage = reply.lastPageRead
                change.acknowledgedTime = time
              }
            }
            confirmed.push(change)
          }
        } catch (_error) {
          // Keep unconfirmed edits and still import unrelated server changes.
          continue
        } finally {
          current(sent)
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
      const previous = this.sessions.chapterReadingState(comicId, key)
      // Erase keeps pending bookmarks. Their background acknowledgements
      // must not bring back cleared progress, even after a cold restart.
      const erasedThrough = bookmarkOnly.get(key)
      if (erasedThrough !== undefined && !previous?.position && !previous?.isRead &&
        (previous || erasedThrough > 0) && Number(remote.lastReadAt) * 1000 <=
        Math.max(previous?.updatedAt ?? 0, erasedThrough)) continue
      const state = mergeSuwayomiChapter(comicId, key, remote, previous, remaining.get(key))
      if (!state) continue
      changes.push(state)
      // A removed history stays removed. Chapter resume remains available
      // from detail, and only actually opening the reader creates history.
      // Suwayomi stamps offline uploads with the time of the request.
      // Keep those stamps on each chapter for conflict resolution. Neither
      // an upload receipt nor a flag-only edit is another reading session.
      if (!recent || !state.position) continue
      // A flag response can include a turn made after our earlier page read.
      const moved = pageReplies.get(remote.id) !== remote.lastPageRead &&
        (previous?.position?.pageIndex !== state.position.pageIndex ||
        previous?.position?.updatedAt !== state.position.updatedAt) &&
        (previous?.position?.pageIndex !== state.position.pageIndex ||
          !this.sessions.suwayomiUploadMatches(comicId, key, state.position.pageIndex, state.position.updatedAt))
      if (recent.chapterId === key || (moved && state.position.updatedAt > recent.updatedAt)) {
        if (!moved || recent.updatedAt > state.position.updatedAt) {
          const stamp = recent.updatedAt
          recent = copyReadingProgress(state.position)
          recent.updatedAt = stamp
        } else {
          recent = state.position
        }
      }
    }
    // Only update an existing local history row. An interrupted older
    // commit may need a locator repair even when the chapter is unchanged.
    const history = recent ? this.sessions.getRemoteHistory(comicId) : undefined
    const repair = recent !== undefined && history?.kind === 'suwayomi' && history.chapterId !== recent.chapterId
    if (repair && history && recent) {
      history.chapterId = recent.chapterId
      history.chapterTitle = rows.find((row: SuwayomiChapter): boolean =>
        suwayomiChapterId(server, row.id) === history.chapterId)?.name
    }
    if (changes.length || repair) this.sessions.applySuwayomi(comicId, changes, recent, repair ? history : undefined)
    // A local copy can outlive its chapter in the remote catalogue. Keep
    // its journal in case that exact ID returns, but it cannot block or
    // report a failure for other chapters in this response.
    const waiting = remaining.size > 0 && rows.some((row: SuwayomiChapter): boolean =>
      remaining.has(suwayomiChapterId(server, row.id)))
    return { changed: changes.length > 0 || repair, pending: waiting }
  }
}
