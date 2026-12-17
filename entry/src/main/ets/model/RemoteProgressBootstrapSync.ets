import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { BackupRestoreActivity } from './BackupRestoreActivity'
import { common } from '@kit.AbilityKit'
import { RemoteProgressSyncBridge } from '../state/RemoteProgressSyncState'
import { ComicSourceKind, ReadingProgress } from './ComicModels'
import type { LibraryStore, LibraryWorkReference } from './LibraryStore'
import { readRemoteChapters, readRemotePageId, readRemoteWorks } from './UserDataSnapshot'
import {
  appReaderSessionStore,
  PersistentReaderSessionStore,
} from './ReaderSessionStore'
import { SuwayomiSync } from './SuwayomiSync'
import { RemoteProgressSyncService } from './RemoteProgressSyncService'

export interface RemoteProgressBootstrapSyncResult {
  synced: number
  updated: number
  failed: number
}

const BOOTSTRAP_SYNC_COOLDOWN_MS: number = 60 * 1000
const UNKNOWN_SERVER_ID: string = ''

/** Index owns the live shelf. A provider keeps foreground sync from re-reading
 * and hydrating a second full library on the UI thread. */
let privateLibrary: (() => LibraryStore) | null = null
let pendingBootstrapContext: common.UIAbilityContext | null = null

export function bindRemoteProgressLibrary(provider: () => LibraryStore): void {
  privateLibrary = provider
  const context = pendingBootstrapContext
  if (context !== null) {
    pendingBootstrapContext = null
    void new RemoteProgressBootstrapSync(context).syncAllPrivateLibraryProgress()
  }
}

/** Run against the live library after route content has published it. */
export function requestRemoteProgressBootstrapSync(context: common.UIAbilityContext): void {
  if (privateLibrary !== null) void new SuwayomiSync(context).sendPending()
  if (privateLibrary === null) {
    pendingBootstrapContext = context
    return
  }
  void new RemoteProgressBootstrapSync(context).syncAllPrivateLibraryProgress()
}

export class RemoteProgressBootstrapSync {
  private static running: boolean = false
  private context: common.UIAbilityContext

  constructor(context: common.UIAbilityContext) {
    this.context = context
  }

  async syncAllKomgaProgress(): Promise<RemoteProgressBootstrapSyncResult> {
    return this.syncAllPrivateLibraryProgress()
  }

  async syncAllPrivateLibraryProgress(): Promise<RemoteProgressBootstrapSyncResult> {
    const empty: RemoteProgressBootstrapSyncResult = { synced: 0, updated: 0, failed: 0 }
    const provider = privateLibrary
    if (provider === null || RemoteProgressBootstrapSync.running || BackupRestoreActivity.isRestoring() ||
      this.isCoolingDown()) return empty
    // Coalesce concurrent foreground requests even while the read-only shelf
    // lookup is in flight. An empty remote shelf never acquires a writer.
    RemoteProgressBootstrapSync.running = true
    try {
      const remoteComics = await provider().listWorkReferencesByKind(
        [ComicSourceKind.KOMGA_REMOTE, ComicSourceKind.KAVITA_REMOTE, ComicSourceKind.SUWAYOMI_REMOTE], () => readRemoteWorks(this.context))
      if (remoteComics.length === 0 || BackupRestoreActivity.isRestoring()) return empty
      return await BackupRestoreActivity.runWrite(async (): Promise<RemoteProgressBootstrapSyncResult> => {
        if (this.isCoolingDown() || provider !== privateLibrary) return empty
        console.info('[BootstrapSync] step=start')
        const sessionStore = appReaderSessionStore(this.context.filesDir)
        const groups = this.groupByServer(remoteComics)
        const service = new RemoteProgressSyncService(this.context)
        const results = await Promise.all(Array.from(groups.keys()).map((serverId: string) => {
          const comics = groups.get(serverId) ?? []
          return this.syncServer(serverId, comics, service, sessionStore)
        }))
        const total = results.reduce((acc: RemoteProgressBootstrapSyncResult, item: RemoteProgressBootstrapSyncResult) => {
          return {
            synced: acc.synced + item.synced,
            updated: acc.updated + item.updated,
            failed: acc.failed + item.failed,
          }
        }, empty)
        if (!(await sessionStore.flushAsync())) throw new Error('reader_progress_save_failed')
        // A failed pass must not suppress the first foreground retry once
        // the server becomes reachable again. Still publish partial success.
        if (total.synced > 0 || total.failed === 0) RemoteProgressSyncBridge.markSuccess()
        console.info(`[BootstrapSync] step=done updated=${total.updated} synced=${total.synced} failed=${total.failed}`)
        return total
      })
    } catch (error) {
      void error
      DiagnosticLogger.warn('remote_progress_bootstrap_sync', 'done', '[BootstrapSync] step=done updated=0 synced=0 failed=1 code=bootstrap_sync_failed')
      return { synced: 0, updated: 0, failed: 1 }
    } finally {
      RemoteProgressBootstrapSync.running = false
    }
  }

  private isCoolingDown(): boolean {
    const lastSuccessAt = RemoteProgressSyncBridge.lastSuccessAt()
    return lastSuccessAt > 0 && Date.now() - lastSuccessAt < BOOTSTRAP_SYNC_COOLDOWN_MS
  }

  private groupByServer(comics: LibraryWorkReference[]): Map<string, LibraryWorkReference[]> {
    const groups = new Map<string, LibraryWorkReference[]>()
    comics.forEach((comic: LibraryWorkReference) => {
      const serverId = comic.remoteServerId ?? UNKNOWN_SERVER_ID
      const group = groups.get(serverId) ?? []
      group.push(comic)
      groups.set(serverId, group)
    })
    return groups
  }

  private async syncServer(
    serverId: string,
    comics: LibraryWorkReference[],
    service: RemoteProgressSyncService,
    sessionStore: PersistentReaderSessionStore
  ): Promise<RemoteProgressBootstrapSyncResult> {
    let synced = 0
    let updated = 0
    let failed = 0
    try {
      for (let index = 0; index < comics.length; index += 1) {
        const comic = comics[index]
        try {
          if (comic.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE) {
            const result = await new SuwayomiSync(this.context).sync(serverId, comic.id)
            synced += 1
            if (result.changed) updated += 1
            if (result.pending) failed += 1
            continue
          }
          const selected = comic.loaded === undefined ? await service.pullCatalog(comic.id, comic.sourceKind,
            await readRemoteChapters(this.context, comic)) : undefined
          const progress = comic.loaded === undefined ? selected?.progress : await service.pull(comic.loaded)
          if (progress === undefined) continue
          synced += 1
          if (!this.shouldApplyRemoteProgress(sessionStore.getProgress(comic.id), progress)) continue
          if (selected !== undefined) {
            progress.pageId = await readRemotePageId(this.context, comic, selected.chapter, progress.pageIndex)
            // The user may have turned another page while the worker read the ID.
            if (!this.shouldApplyRemoteProgress(sessionStore.getProgress(comic.id), progress)) continue
          }
          sessionStore.saveProgress(progress)
          updated += 1
        } catch (_error) {
          failed += 1
        }
      }
      void serverId
      console.info(`[BootstrapSync] step=server_ok synced=${synced} updated=${updated} failed=${failed}`)
      return { synced, updated, failed }
    } catch (error) {
      void error
      DiagnosticLogger.warn('remote_progress_bootstrap_sync', 'server_fail', '[BootstrapSync] step=server_fail code=remote_progress_server_failed')
      return { synced, updated, failed: failed + comics.length - synced }
    }
  }

  private shouldApplyRemoteProgress(local: ReadingProgress | undefined, remote: ReadingProgress): boolean {
    if (local === undefined) {
      return true
    }
    return remote.updatedAt > local.updatedAt
  }
}
