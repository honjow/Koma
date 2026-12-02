import { CrossSearchResultItem, CrossSearchSection } from './CrossSearchService'
import { searchWorkKey } from './SearchWorkKey'
import { SourceWorkCandidate } from './SourceWorkComparison'
import { migrationTitleSimilarity } from './MangaMigrationMatching'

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

/** Preserve qualifiers that distinguish works even when their main titles are close. */
function onlineTitleQualifiers(title: string): string {
  const lower = title.toLocaleLowerCase()
  const groups = lower.match(/[(\[{（【［][^\)\]\}）】］]+[)\]}）】］]/g) ?? []
  const numbered = lower.match(/[0-9０-９]+/g) ?? []
  const kind = lower.match(/\b(vol(?:ume)?|part|ch(?:apter)?)\.?\s*\d|(?:第\s*\d+\s*)?([卷部章話话])/i)
  const marker = kind?.[1] ?? kind?.[2] ?? ''
  const unit = marker === '卷' || marker.startsWith('vol') ? 'volume' :
    marker === '部' || marker === 'part' ? 'part' : marker.length > 0 ? 'chapter' : ''
  return JSON.stringify([groups.map(searchWorkKey), numbered, unit])
}

/**
 * Returns 1 for normalized-equal titles, a migration-grade similarity for
 * close titles, and 0 when the titles are unrelated or volume qualifiers
 * disagree. The caller decides the acceptance floor.
 */
export function onlineWorkMatchScore(title: string, candidateTitle: string): number {
  const key = searchWorkKey(title)
  const candidateKey = searchWorkKey(candidateTitle)
  if (key.length === 0 || candidateKey.length === 0) return 0
  if (candidateKey === key) return 1
  if (onlineTitleQualifiers(title) !== onlineTitleQualifiers(candidateTitle)) return 0
  return migrationTitleSimilarity(key, candidateKey)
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
      if (previous !== undefined) {
        if (previous.matchScore === 1 && score < 1) return
        if ((previous.matchScore === 1) === (score === 1) && (previous.chapterCount > chapterCount ||
          (previous.chapterCount === chapterCount && previous.matchScore >= score))) return
      }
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
