import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { BackupRestoreActivity } from '../model/BackupRestoreActivity'
import { ComicSourceKind, assignComicSourceCover, comicDisplayCover, copyComicShell, isLinkedArchive } from '../model/ComicModels'
import { repairLinkedCover } from './LocalLinkedArchive'
import { LibraryStorePersistenceService } from '../model/LibraryPersistence'
import { LibraryStore } from '../model/LibraryStore'
import { repairLocalEpubCover } from './EpubArchiveReader'
import { isEpubArchivePath, isPdfArchivePath } from './ImageSortUtils'
import { localFolderArchiveCoverChapter, repairLocalPdfCover, saveFolderArchiveCover } from './LocalFolderArchiveCover'

type ImportedCoverUpdate = 'unchanged' | 'saved' | 'display_changed'

/** Indexing owns the shelf record. Cover generation keeps only work IDs and
 * opens one archive at a time, outside the database write and import result. */
export class LocalImportedCoverQueue {
  private readonly pending: Set<string> = new Set()
  private running: boolean = false
  private revision: number = 0

  enqueue(ids: string[], library: LibraryStore, persistence: LibraryStorePersistenceService, filesDir: string,
    cacheDir: string, onChanged: (ids: string[]) => void): void {
    ids.forEach((id: string): void => { this.pending.add(id) })
    if (this.pending.size === 0 || this.running) return
    this.running = true
    void this.drain(library, persistence, filesDir, cacheDir, onChanged)
  }

  clear(): void {
    this.pending.clear()
    this.revision += 1
  }

  private async drain(library: LibraryStore, persistence: LibraryStorePersistenceService, filesDir: string,
    cacheDir: string, onChanged: (ids: string[]) => void): Promise<void> {
    let changed: string[] = []
    let saved = 0
    let failed = 0
    let publishAt = Date.now() + 250
    try {
      while (this.pending.size > 0) {
        await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, 0) })
        const id = this.pending.values().next().value as string | undefined
        if (id === undefined) break
        this.pending.delete(id)
        const result = await this.updateOne(id, library, persistence, filesDir, cacheDir).catch((): ImportedCoverUpdate => {
          failed += 1
          return 'unchanged'
        })
        if (result !== 'unchanged') saved += 1
        if (result === 'display_changed') changed.push(id)
        if (changed.length > 0 && (changed.length >= 16 || Date.now() >= publishAt || this.pending.size === 0)) {
          try {
            onChanged(changed)
          } catch (error) {
            DiagnosticLogger.exception('local_import', 'publish_imported_covers_failed', error as Error)
          }
          changed = []
          publishAt = Date.now() + 250
        }
      }
    } finally {
      this.running = false
      DiagnosticLogger.info('local_import', 'cover_queue_finished', `generated=${saved} failed=${failed}`)
    }
  }

  /** @throws 封面生成或保存失败时向队列传播，由队列记录失败并继续处理其他作品。 */
  private async updateOne(id: string, library: LibraryStore, persistence: LibraryStorePersistenceService,
    filesDir: string, cacheDir: string): Promise<ImportedCoverUpdate> {
    const comic = library.getComic(id)
    if (comic === undefined) return 'unchanged'
    const folder = comic.sourceKind === ComicSourceKind.LOCAL_FOLDER
    const chapter = folder ? localFolderArchiveCoverChapter(comic) : undefined
    const restoreRevision = BackupRestoreActivity.revision()
    const queueRevision = this.revision
    let cover: string | undefined
    if (isLinkedArchive(comic)) {
      cover = await repairLinkedCover(comic, filesDir, cacheDir)
    } else if (chapter !== undefined) {
      cover = await saveFolderArchiveCover(chapter.sourcePath, filesDir, cacheDir)
    } else if (comic.sourceKind === ComicSourceKind.LOCAL_ARCHIVE) {
      if (isPdfArchivePath(comic.sourcePath)) cover = await repairLocalPdfCover(comic)
      else if (isEpubArchivePath(comic.sourcePath)) cover = await repairLocalEpubCover(comic)
    }
    if (cover === undefined) return 'unchanged'
    const resolvedCover = cover
    return BackupRestoreActivity.runWrite(async (): Promise<ImportedCoverUpdate> => {
      const latest = library.getComic(id)
      if (latest === undefined || this.pending.has(id) || this.revision !== queueRevision ||
        BackupRestoreActivity.revision() !== restoreRevision ||
        latest.sourceKind !== comic.sourceKind || latest.sourcePath !== comic.sourcePath ||
        latest.chapters[0]?.pages[0]?.uri !== comic.chapters[0]?.pages[0]?.uri ||
        latest.localMetadata?.coverOverridePath !== comic.localMetadata?.coverOverridePath ||
        (folder && localFolderArchiveCoverChapter(latest)?.sourcePath !== chapter?.sourcePath)) return 'unchanged'
      const previousCover = comic.customCoverUri ? comic.sourceCoverUri : comic.coverUri
      const latestCover = latest.customCoverUri ? latest.sourceCoverUri : latest.coverUri
      if (latestCover !== previousCover || latestCover === resolvedCover) return 'unchanged'
      const next = copyComicShell(latest)
      assignComicSourceCover(next, resolvedCover)
      const database = persistence.databaseForEdits()
      if (database === undefined || !(await database.saveImportedCover(latest, next))) return 'unchanged'
      const published = library.getComic(id)
      if (published === undefined || published.sourcePath !== latest.sourcePath ||
        published.coverUri !== latest.coverUri || published.customCoverUri !== latest.customCoverUri ||
        published.sourceCoverUri !== latest.sourceCoverUri || published.enhancedCoverUri !== latest.enhancedCoverUri ||
        published.chapters[0]?.pages[0]?.uri !== latest.chapters[0]?.pages[0]?.uri ||
        (folder && localFolderArchiveCoverChapter(published)?.sourcePath !== chapter?.sourcePath)) return 'saved'
      const render = copyComicShell(published)
      assignComicSourceCover(render, resolvedCover)
      library.upsertComic(render)
      return comicDisplayCover(render) === comicDisplayCover(published) ? 'saved' : 'display_changed'
    })
  }
}
