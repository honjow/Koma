import { CrossSearchResultItem, CrossSearchSection } from './CrossSearchService'
import { searchWorkKey } from './SearchWorkKey'
import { SourceWorkCandidate } from './SourceWorkComparison'
import { migrationComparisonTitle, migrationTitleSimilarity } from './MangaMigrationMatching'

const MAX_ONLINE_SOURCE_WORK_CANDIDATES: number = 5
export const ONLINE_COMPARE_HIGH_CONFIDENCE_SCORE: number = 0.8

/**
 * Section/candidate identity for progressive probes. A source can return
 * several editions; sourceId + source manga id keeps those probes distinct.
 */
export function onlineComparisonItemKey(item: CrossSearchResultItem): string {
  const sourceId = item.sourceId ?? ''
  const mangaId = item.sourceMangaId ?? item.id
  return `${sourceId}\u0000${mangaId}`
}

/** Volume/part qualifiers must agree before a fuzzy title can be accepted. */
export function onlineVolumeKey(title: string): string {
  const match = title.toLocaleLowerCase().match(
    /(?:vol(?:ume)?\.?|part|ch(?:apter)?\.?)\s*(\d+)|第\s*(\d+)\s*[卷話话]|卷\s*(\d+)/i)
  if (match === null) return ''
  return match[1] ?? match[2] ?? match[3] ?? ''
}

/**
 * Returns 1 for normalized-equal titles, a migration-grade similarity for
 * close titles, and 0 when the titles are unrelated or volume qualifiers
 * disagree. The caller decides the acceptance floor.
 */
export function onlineWorkMatchScore(title: string, candidateTitle: string): number {
  const key = searchWorkKey(title)
  if (key.length === 0) return 0
  if (searchWorkKey(candidateTitle) === key) return 1
  if (onlineVolumeKey(title) !== onlineVolumeKey(candidateTitle)) return 0
  const left = migrationComparisonTitle(title)
  const right = migrationComparisonTitle(candidateTitle)
  if (left.length === 0 || right.length === 0) return 0
  return migrationTitleSimilarity(left, right)
}

/**
 * Turn source-scoped cross search results into "other sources of this work"
 * rows. Exact normalized titles always win; close titles need a high score and
 * matching volume qualifiers. One row per source keeps the edition with the
 * longest catalog, then the best title score, capped at five rows.
 */
export function onlineWorkCandidates(
  title: string,
  sections: CrossSearchSection[],
  chapterCountOf: (item: CrossSearchResultItem) => number | undefined,
  currentSourceId: string = '',
  minimumScore: number = ONLINE_COMPARE_HIGH_CONFIDENCE_SCORE,
): SourceWorkCandidate[] {
  const key = searchWorkKey(title)
  if (key.length === 0) return []
  const best: Map<string, SourceWorkCandidate> = new Map<string, SourceWorkCandidate>()
  const bestScores: Map<string, number> = new Map<string, number>()
  sections.forEach((section: CrossSearchSection): void => {
    section.items.forEach((item: CrossSearchResultItem): void => {
      const score = onlineWorkMatchScore(title, item.title)
      if (score < minimumScore) return
      if (item.matchQuality === 'weak' && score < 1) return
      const sourceId: string = item.sourceId ?? section.id
      if (sourceId.length === 0) return
      if (currentSourceId.length > 0 && sourceId === currentSourceId) return
      const chapterCount: number = Math.max(0, chapterCountOf(item) ?? 0)
      const previous: SourceWorkCandidate | undefined = best.get(sourceId)
      const previousScore: number = bestScores.get(sourceId) ?? 0
      if (previous !== undefined &&
        (previous.chapterCount > chapterCount ||
          (previous.chapterCount === chapterCount && previousScore >= score))) return
      const sourceLabel: string = item.sourceLabel.length > 0 ? item.sourceLabel : section.title
      best.set(sourceId, {
        kind: 'online',
        comicId: item.sourceMangaId ?? item.id,
        sourceId,
        sourceMangaId: item.sourceMangaId ?? item.id,
        sourceMangaUrl: item.sourceMangaUrl ?? '',
        coverUri: item.coverUri ?? '',
        title: item.title,
        sourceLabel,
        chapterCount,
        matchScore: score,
      })
      bestScores.set(sourceId, score)
    })
  })
  return Array.from(best.values()).sort((left: SourceWorkCandidate, right: SourceWorkCandidate): number =>
    right.chapterCount - left.chapterCount).slice(0, MAX_ONLINE_SOURCE_WORK_CANDIDATES)
}

function mergeKey(candidate: SourceWorkCandidate): string {
  return searchWorkKey(candidate.title) + '\u0000' + candidate.sourceLabel
}

/**
 * Shelf rows plus freshly fetched rows, deduplicated by work + source label.
 * An online value replaces a shelf value for the same source so a stale local
 * snapshot cannot hide an updated catalog. Longest catalog first, capped.
 */
export function mergeSourceWorkCandidates(
  local: SourceWorkCandidate[], online: SourceWorkCandidate[],
): SourceWorkCandidate[] {
  const byKey: Map<string, SourceWorkCandidate> = new Map<string, SourceWorkCandidate>()
  local.forEach((candidate: SourceWorkCandidate): void => { byKey.set(mergeKey(candidate), candidate) })
  online.forEach((candidate: SourceWorkCandidate): void => { byKey.set(mergeKey(candidate), candidate) })
  return Array.from(byKey.values()).sort((left: SourceWorkCandidate, right: SourceWorkCandidate): number =>
    right.chapterCount - left.chapterCount).slice(0, MAX_ONLINE_SOURCE_WORK_CANDIDATES)
}
