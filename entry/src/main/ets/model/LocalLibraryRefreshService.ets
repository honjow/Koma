import { common } from '@kit.AbilityKit'
import { fileIo as fs } from '@kit.CoreFileKit'
import { verifiedLinkedArchive } from '../import/LocalLinkedArchive'
import { managedLocalArchivePath } from '../import/ManagedLocalArchive'
import { parseComicZipPage } from '../import/ComicZipPage'
import { parsePdfPageUri } from '../import/PdfPageService'
import { activateLocalLibraryFolderAccess } from './LocalLibraryFolderAccessService'
import { localLibraryFolderRootUriFromComic } from './LocalLibraryFolderContract'
import {
  Chapter,
  Comic,
  ComicSourceKind,
  isDeferredFolderArchiveChapter,
  isLinkedArchive,
} from './ComicModels'
import { LibraryStore } from './LibraryStore'
import { AppStrings } from '../i18n/AppStrings'

export type LocalLibraryRefreshResultStatus = 'unchanged' | 'reselect_required' | 'skipped'

export interface LocalLibraryRefreshComicResult {
  comicId: string
  sourceKind: ComicSourceKind
  status: LocalLibraryRefreshResultStatus
  previousChapterCount: number
  previousPageCount: number
  missingPageCount: number
  message: string
}

export interface LocalLibraryRefreshSummary {
  checkedAt: number
  totalCount: number
  archiveCount: number
  folderCount: number
  chapterCount: number
  pageCount: number
  missingPageCount: number
  reselectRequiredCount: number
  unchangedCount: number
  skippedCount: number
  results: LocalLibraryRefreshComicResult[]
}

export type LocalLibraryFolderRescanActionStatus =
  'no_local_folders' |
  'updated' |
  'unchanged' |
  'reselect_required' |
  'failed'

export interface LocalLibraryFolderRescanActionResult {
  status: LocalLibraryFolderRescanActionStatus
  rootCount: number
  scannedRootCount: number
  reselectRequiredCount: number
  failedRootCount: number
  addedCount: number
  changedCount: number
  missingCount: number
  metadataChangedCount: number
  rejectedEntryCount: number
  upsertedCount: number
}

function isLocalRefreshCandidate(comic: Comic): boolean {
  return comic.sourceKind === ComicSourceKind.LOCAL_ARCHIVE || comic.sourceKind === ComicSourceKind.LOCAL_FOLDER
}

function pageFile(uri: string): string {
  const archive = parseComicZipPage(uri)?.archive ?? parsePdfPageUri(uri)?.path
  if (archive !== undefined) return archive
  if (!uri.startsWith('file://')) return ''
  if (!uri.startsWith('file:///')) return uri
  try { return decodeURIComponent(uri.substring(7)) }
  catch (_error) { return '' }
}

/** Test the same document grant or managed file used by Reader. A catalog
 * slot alone does not prove readability. Never decompress a folder on scan. */
async function readable(path: string): Promise<boolean> {
  if (!path) return false
  try {
    const file = await fs.open(path, fs.OpenMode.READ_ONLY)
    try {
      const stat = await fs.stat(file.fd)
      return stat.isFile() && stat.size > 0
    } finally { await fs.close(file) }
  } catch (_error) { return false }
}

function summarizeLocalRefreshResults(checkedAt: number, results: LocalLibraryRefreshComicResult[]): LocalLibraryRefreshSummary {
  return {
    checkedAt,
    totalCount: results.length,
    archiveCount: results.filter((result: LocalLibraryRefreshComicResult): boolean => result.sourceKind === ComicSourceKind.LOCAL_ARCHIVE).length,
    folderCount: results.filter((result: LocalLibraryRefreshComicResult): boolean => result.sourceKind === ComicSourceKind.LOCAL_FOLDER).length,
    chapterCount: results.reduce((total: number, result: LocalLibraryRefreshComicResult): number => total + result.previousChapterCount, 0),
    pageCount: results.reduce((total: number, result: LocalLibraryRefreshComicResult): number => total + result.previousPageCount, 0),
    missingPageCount: results.reduce((total: number, result: LocalLibraryRefreshComicResult): number => total + result.missingPageCount, 0),
    reselectRequiredCount: results.filter((result: LocalLibraryRefreshComicResult): boolean => result.status === 'reselect_required').length,
    unchangedCount: results.filter((result: LocalLibraryRefreshComicResult): boolean => result.status === 'unchanged').length,
    skippedCount: results.filter((result: LocalLibraryRefreshComicResult): boolean => result.status === 'skipped').length,
    results,
  }
}

function formatLocalLibraryRefreshText(key: string, values: string[]): string {
  let text = AppStrings.get(key)
  values.forEach((value: string): void => {
    text = text.replace('%s', value)
  })
  return text
}

export function formatLocalLibraryFolderRescanActionResult(
  result: LocalLibraryFolderRescanActionResult,
): string {
  if (result.status === 'no_local_folders') {
    return AppStrings.get('local_library_refresh_none')
  }
  if (result.status === 'reselect_required') {
    return formatLocalLibraryRefreshText('local_library_rescan_reselect_detail', [
      `${result.reselectRequiredCount}`,
    ])
  }
  if (result.status === 'failed') {
    return AppStrings.get('local_library_rescan_failed_detail')
  }
  const key = result.status === 'updated'
    ? 'local_library_rescan_updated_detail'
    : 'local_library_rescan_unchanged_detail'
  return formatLocalLibraryRefreshText(key, [
    `${result.scannedRootCount}`,
    `${result.addedCount}`,
    `${result.changedCount}`,
    `${result.metadataChangedCount}`,
    `${result.missingCount}`,
    `${result.reselectRequiredCount}`,
    `${result.failedRootCount}`,
  ])
}

export function formatLocalLibraryRefreshSummary(summary?: LocalLibraryRefreshSummary): string {
  if (summary === undefined) {
    return AppStrings.get('local_library_refresh_not_checked')
  }
  if (summary.totalCount === 0) {
    return AppStrings.get('local_library_refresh_none')
  }
  if (summary.reselectRequiredCount > 0) {
    return formatLocalLibraryRefreshText('local_library_refresh_reselect_required_detail', [
      `${summary.totalCount}`,
      `${summary.reselectRequiredCount}`,
      `${summary.archiveCount}`,
    ])
  }
  return formatLocalLibraryRefreshText('local_library_refresh_clean_detail', [
    `${summary.totalCount}`,
    `${summary.archiveCount}`,
  ])
}

export function formatLocalLibraryRefreshDetail(summary: LocalLibraryRefreshSummary): string {
  if (summary.totalCount === 0) {
    return AppStrings.get('local_library_refresh_detail_empty')
  }
  const key = summary.reselectRequiredCount > 0
    ? 'local_library_refresh_detail_reselect'
    : 'local_library_refresh_detail_clean'
  return formatLocalLibraryRefreshText(key, [
    `${summary.totalCount}`,
    `${summary.folderCount}`,
    `${summary.archiveCount}`,
    `${summary.chapterCount}`,
    `${summary.pageCount}`,
    `${summary.missingPageCount}`,
    `${summary.reselectRequiredCount}`,
  ])
}

export class LocalLibraryRefreshService {
  private libraryStore: LibraryStore

  private readonly context?: common.Context
  private readonly grants = new Map<string, boolean>()

  constructor(libraryStore: LibraryStore, context?: common.Context) {
    this.libraryStore = libraryStore
    this.context = context
  }

  async checkLocalLibraryRefresh(): Promise<LocalLibraryRefreshSummary> {
    const checkedAt = Date.now()
    this.grants.clear()
    const localComics = this.libraryStore.listComicSummariesByKind([ComicSourceKind.LOCAL_ARCHIVE, ComicSourceKind.LOCAL_FOLDER])
      .filter((comic: Comic): boolean => isLocalRefreshCandidate(comic))
    const results: LocalLibraryRefreshComicResult[] = []
    for (const comic of localComics) {
      results.push(await this.checkLocalComic(comic))
    }
    const summary = summarizeLocalRefreshResults(checkedAt, results)
    console.info(
      `[LocalLibraryRefresh] step=done total=${summary.totalCount} reselectRequired=${summary.reselectRequiredCount} unchanged=${summary.unchangedCount} skipped=${summary.skippedCount}`
    )
    return summary
  }

  async checkLocalComicRefresh(comic: Comic): Promise<LocalLibraryRefreshComicResult> {
    if (!isLocalRefreshCandidate(comic)) {
      return {
        comicId: comic.id,
        sourceKind: comic.sourceKind,
        status: 'skipped',
        previousChapterCount: comic.chapterCount,
        previousPageCount: comic.pageCount,
        missingPageCount: 0,
        message: AppStrings.get('common_unavailable'),
      }
    }
    return this.checkLocalComic(comic)
  }

  private async checkLocalComic(comic: Comic): Promise<LocalLibraryRefreshComicResult> {
    const result = (available: boolean, missing: number, message: string): LocalLibraryRefreshComicResult => ({
      comicId: comic.id, sourceKind: comic.sourceKind,
      status: available ? 'unchanged' : 'reselect_required',
      previousChapterCount: comic.chapterCount, previousPageCount: comic.pageCount,
      missingPageCount: missing, message: AppStrings.get(message),
    })
    if (isLinkedArchive(comic)) {
      try {
        await verifiedLinkedArchive(comic)
        return result(true, 0, 'linked_archive_available')
      } catch (error) {
        return result(false, comic.pageCount, (error as Error).message === 'linked_archive_changed' ?
          'linked_archive_changed' : 'linked_archive_unavailable')
      }
    }
    const root = localLibraryFolderRootUriFromComic(comic)
    if (root !== undefined) {
      if (!this.grants.has(root)) this.grants.set(root, (await activateLocalLibraryFolderAccess(root)).status === 'activated')
      if (!this.grants.get(root)) return result(false, comic.pageCount, 'local_folder_unavailable')
    }
    const catalog = this.libraryStore.listComicChapterSummaries(comic)
    const files = new Map<string, boolean>()
    let missing = 0
    let available = catalog.length > 0
    // Hydrate a chapter at a time. All virtual ZIP/PDF pages sharing a
    // backing file need just one open, even for a thousand-page book.
    for (let index = 0; index < catalog.length; index++) {
      const entry = catalog[index]
      if (root !== undefined && isDeferredFolderArchiveChapter(entry)) {
        if (!await readable(entry.sourcePath)) available = false
        continue
      }
      const chapter: Chapter | undefined = comic.chapterCatalogDeferred ?
        this.libraryStore.readComicChapter(comic.id, entry.id) : entry
      if (chapter === undefined || chapter.pages.length === 0 || chapter.pages.length !== entry.pageCount) {
        available = false
        missing += entry.pageCount
        continue
      }
      if (index === 0 && this.context !== undefined && comic.sourceKind === ComicSourceKind.LOCAL_ARCHIVE) {
        try {
          const original = managedLocalArchivePath(this.context, comic, chapter.pages[0].uri)
          const accessible = await readable(original)
          files.set(original, accessible)
          if (!accessible) available = false
        } catch (_error) { available = false }
      }
      for (const page of chapter.pages) {
        const path = pageFile(page.uri)
        if (!files.has(path)) files.set(path, await readable(path))
        if (!files.get(path)) missing++
      }
    }
    if (missing > 0 || !available) return result(false, missing, root ? 'local_folder_unavailable' : 'local_copy_missing')
    return result(true, 0, root ? 'local_folder_available' : 'local_copy_available')
  }
}
