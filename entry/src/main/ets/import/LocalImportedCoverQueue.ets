import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { BackupRestoreActivity } from '../model/BackupRestoreActivity'
import { Comic, ComicSourceKind, assignComicSourceCover, copyComicShell } from '../model/ComicModels'
import { LibraryStorePersistenceService } from '../model/LibraryPersistence'
import { LibraryStore } from '../model/LibraryStore'
import { repairLocalEpubCover } from './EpubArchiveReader'
import { isEpubArchivePath, isPdfArchivePath } from './ImageSortUtils'
import { localFolderArchiveCoverChapter, repairLocalPdfCover, saveFolderArchiveCover } from './LocalFolderArchiveCover'

/** Indexing owns the shelf record. Cover generation keeps only work IDs and
 * opens one archive at a time, outside the database write and import result. */
export class LocalImportedCoverQueue {
  private readonly pending: Set<string> = new Set()
  private running: boolean = false
  private revision: number = 0

  enqueue(ids: string[], library: LibraryStore, persistence: LibraryStorePersistenceService, filesDir: string,
    cacheDir: string, onChanged: () => void): void {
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
    cacheDir: string, onChanged: () => void): Promise<void> {
    let changed = 0
    let generated = 0
    let failed = 0
    let publishAt = Date.now() + 250
    try {
      while (this.pending.size > 0) {
        await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, 0) })
        const id = this.pending.values().next().value as string | undefined
        if (id === undefined) break
        this.pending.delete(id)
        if (await this.updateOne(id, library, persistence, filesDir, cacheDir).catch((): boolean => {
          failed += 1
          return false
        })) {
          changed += 1
          generated += 1
        }
        if (changed > 0 && (changed >= 16 || Date.now() >= publishAt || this.pending.size === 0)) {
          try {
            onChanged()
          } catch (error) {
            DiagnosticLogger.exception('local_import', 'publish_imported_covers_failed', error as Error)
          }
          changed = 0
          publishAt = Date.now() + 250
        }
      }
    } finally {
      this.running = false
      DiagnosticLogger.info('local_import', 'cover_queue_finished', `generated=${generated} failed=${failed}`)
    }
  }

  private async updateOne(id: string, library: LibraryStore, persistence: LibraryStorePersistenceService,
    filesDir: string, cacheDir: string): Promise<boolean> {
    const comic = library.getComic(id)
    if (comic === undefined) return false
    const folder = comic.sourceKind === ComicSourceKind.LOCAL_FOLDER
    const chapter = folder ? localFolderArchiveCoverChapter(comic) : undefined
    const restoreRevision = BackupRestoreActivity.revision()
    const queueRevision = this.revision
    let cover: string | undefined
    if (chapter !== undefined) {
      cover = await saveFolderArchiveCover(chapter.sourcePath, filesDir, cacheDir)
    } else if (comic.sourceKind === ComicSourceKind.LOCAL_ARCHIVE) {
      if (isPdfArchivePath(comic.sourcePath)) cover = await repairLocalPdfCover(comic)
      else if (isEpubArchivePath(comic.sourcePath)) cover = await repairLocalEpubCover(comic)
    }
    if (cover === undefined) return false
    const resolvedCover = cover
    return BackupRestoreActivity.runWrite(async (): Promise<boolean> => {
      const latest = library.getComic(id)
      if (latest === undefined || this.pending.has(id) || this.revision !== queueRevision ||
        BackupRestoreActivity.revision() !== restoreRevision ||
        latest.sourceKind !== comic.sourceKind || latest.sourcePath !== comic.sourcePath ||
        latest.chapters[0]?.pages[0]?.uri !== comic.chapters[0]?.pages[0]?.uri ||
        latest.localMetadata?.coverOverridePath !== comic.localMetadata?.coverOverridePath ||
        (folder && localFolderArchiveCoverChapter(latest)?.sourcePath !== chapter?.sourcePath)) return false
      const previousCover = comic.customCoverUri ? comic.sourceCoverUri : comic.coverUri
      const latestCover = latest.customCoverUri ? latest.sourceCoverUri : latest.coverUri
      if (latestCover !== previousCover || latestCover === resolvedCover) return false
      const next = copyComicShell(latest)
      assignComicSourceCover(next, resolvedCover)
      const database = persistence.databaseForEdits()
      if (database === undefined || !(await database.saveImportedCover(latest, next))) return false
      const published = library.getComic(id)
      if (published === undefined || published.sourcePath !== latest.sourcePath ||
        published.coverUri !== latest.coverUri || published.customCoverUri !== latest.customCoverUri ||
        published.sourceCoverUri !== latest.sourceCoverUri || published.enhancedCoverUri !== latest.enhancedCoverUri ||
        published.chapters[0]?.pages[0]?.uri !== latest.chapters[0]?.pages[0]?.uri ||
        (folder && localFolderArchiveCoverChapter(published)?.sourcePath !== chapter?.sourcePath)) return false
      const render = copyComicShell(published)
      assignComicSourceCover(render, resolvedCover)
      library.upsertComic(render)
      return true
    })
  }
}
