import { ArchiveEntryCandidate, ArchiveImportRequest, ArchiveImportResult, buildComicFromArchive } from './ArchiveImportService'
import { archiveImageChapters } from './ArchiveImageChapters'
import { nativeComicArchive } from './NativeArchiveExtraction'
import { Chapter, Page, normalizeSortKey } from '../model/ComicModels'
import { compareNaturalPath, isSafeArchiveEntryPath, isSupportedArchivePath, isSupportedImagePath } from './ImageSortUtils'

@Concurrent
export function buildArchiveImportTask(request: ArchiveImportRequest): ArchiveImportResult {
  return buildComicFromArchive(request)
}

export interface IndexedZipRequest {
  source: string | number
  expand: boolean
  book: ArchiveImportRequest
}

export interface IndexedZipResult {
  entries: ArchiveEntryCandidate[]
  nested: string[]
  importResult: ArchiveImportResult
}

/** Keep the native entry list, image classification, and folder matching on
 * the same worker. The caller still owns the original descriptor and writes. */
@Concurrent
export async function buildIndexedZipTask(input: IndexedZipRequest): Promise<IndexedZipResult> {
  const book = input.book
  const entries = book.entries
  const nested: string[] = []
  for (const entry of await nativeComicArchive.listZip(input.source)) {
    if (!isSafeArchiveEntryPath(entry.path)) continue
    if (isSupportedImagePath(entry.path)) entries.push({ path: entry.path, byteSize: entry.size })
    if (input.expand && isSupportedArchivePath(entry.path)) nested.push(entry.path)
  }
  nested.sort(compareNaturalPath)
  if (entries.length === 0 && nested.length === 0) {
    throw new Error(`Archive contains no supported image pages: ${book.archivePath}`)
  }
  const importResult = buildComicFromArchive(book)
  const result: IndexedZipResult = { entries, nested, importResult }
  if (!input.expand || !/\.zip$/i.test(book.archivePath.replace(/%2e/ig, '.'))) return result
  const groups = archiveImageChapters(entries.map((entry: ArchiveEntryCandidate): string => entry.path))
  if (groups.length === 0) return result

  // Preserve input order (including ties) within each group without filtering
  // the whole archive once per chapter. Only a standalone cover may be left.
  const owner = new Map<string, ArchiveEntryCandidate[]>()
  const grouped: ArchiveEntryCandidate[][] = []
  for (const group of groups) {
    const bucket: ArchiveEntryCandidate[] = []
    grouped.push(bucket)
    for (const path of group.paths) owner.set(path, bucket)
  }
  let cover: ArchiveEntryCandidate | undefined = undefined
  for (const entry of entries) {
    const bucket = owner.get(entry.path)
    if (bucket !== undefined) bucket.push(entry)
    else cover = entry
  }
  const comic = importResult.comic
  if (cover !== undefined) {
    const key = normalizeSortKey(cover.path)
    comic.coverUri = comic.chapters[0].pages.find((page: Page): boolean => page.sortKey === key)?.uri
  }
  const chapters: Chapter[] = []
  for (let i = 0; i < groups.length; i++) {
    const chapter = buildComicFromArchive({ archivePath: book.archivePath, extractionDir: book.extractionDir,
      zipPageArchive: book.zipPageArchive, comicId: comic.id, title: groups[i].title,
      importedAt: book.importedAt, readingDirection: book.readingDirection, entries: grouped[i] })
    chapters.push(chapter.comic.chapters[0])
  }
  comic.chapters = chapters
  return result
}

// Do not serialize the images of nested chapters just to order their titles.
@Concurrent
export function archiveNameOrderTask(names: string[]): number[] {
  const indices = names.map((_name: string, i: number): number => i)
  return indices.sort((a: number, b: number): number => compareNaturalPath(names[a], names[b]))
}
