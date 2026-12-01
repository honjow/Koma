import { Comic } from './ComicModels'
import { searchWorkKey } from './SearchWorkKey'

export type SourceWorkCandidateKind = 'library' | 'online'

/**
 * Another edition of the same work. `library` rows point at a shelf comic;
 * `online` rows point at a source manga. Both kinds share the row layout, but
 * only online rows can become migration targets, so the identity stays explicit.
 */
export interface SourceWorkCandidate {
  kind: SourceWorkCandidateKind
  comicId: string
  sourceId: string
  sourceMangaId: string
  sourceMangaUrl: string
  coverUri: string
  title: string
  sourceLabel: string
  chapterCount: number
  matchScore: number
}

/** Exact target handed from an online comparison row to the migration route. */
export interface SourceWorkMigrationTarget {
  comicId: string
  sourceId: string
  sourceMangaId: string
  sourceMangaUrl: string
  coverUri: string
  title: string
  sourceLabel: string
}

const MAX_SOURCE_WORK_CANDIDATES: number = 5

/**
 * Same-work detection stays local and offline: it compares the shelf against
 * the title already on screen. Asking every installed source for its catalog
 * would be the only way to learn about works the reader never added, and that
 * cost belongs behind an explicit user action, not a detail-page render.
 */
export function sourceWorkCandidates(currentId: string, currentTitle: string, shelf: Comic[],
  sourceLabelOf: (comic: Comic) => string): SourceWorkCandidate[] {
  const key = searchWorkKey(currentTitle)
  if (key.length === 0) return []
  const out: SourceWorkCandidate[] = []
  shelf.forEach((comic: Comic): void => {
    if (comic.id === currentId || out.length >= MAX_SOURCE_WORK_CANDIDATES) return
    if (searchWorkKey(comic.title) !== key) return
    const chapterCount = Math.max(comic.chapterCount, comic.chapters.length)
    const label = sourceLabelOf(comic)
    out.push({
      kind: 'library',
      comicId: comic.id,
      sourceId: comic.sourceRuntimeId ?? '',
      sourceMangaId: comic.remoteResourceId ?? '',
      sourceMangaUrl: comic.sourcePath,
      coverUri: comic.coverUri ?? '',
      title: comic.title,
      sourceLabel: label.length === 0 ? comic.title : label,
      chapterCount,
      matchScore: 1,
    })
  })
  // Most chapters first: the copy that is furthest ahead is the one worth
  // switching to when the current source lags behind.
  return out.sort((left: SourceWorkCandidate, right: SourceWorkCandidate): number =>
    right.chapterCount - left.chapterCount)
}

/** Chapter difference relative to the work already open, for the row subtitle. */
export function sourceWorkChapterDelta(candidate: SourceWorkCandidate, currentChapterCount: number): number {
  return candidate.chapterCount - currentChapterCount
}

/**
 * A shelf row already has a detail route; only a fresh online row needs the
 * migration route. Refuse incomplete identities instead of guessing a source.
 */
export function sourceWorkMigrationTarget(
  currentComicId: string, candidate: SourceWorkCandidate,
): SourceWorkMigrationTarget | undefined {
  if (candidate.kind !== 'online' || currentComicId.length === 0 ||
    candidate.sourceId.length === 0 || candidate.sourceMangaId.length === 0) return undefined
  return {
    comicId: currentComicId,
    sourceId: candidate.sourceId,
    sourceMangaId: candidate.sourceMangaId,
    sourceMangaUrl: candidate.sourceMangaUrl,
    coverUri: candidate.coverUri,
    title: candidate.title,
    sourceLabel: candidate.sourceLabel,
  }
}
