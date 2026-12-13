import { webDavNameKeys } from './WebDavNames'
import { normalizedTitleMatchQuality, normalizeSearchText, TitleMatchQuality } from './CrossSearchText'
import { SearchMatchMode, searchTitleMatcher } from './SearchMatchMode'

export interface WebDavTitleMatch {
  readonly index: number
  readonly quality?: TitleMatchQuality
  readonly score?: number
}

/** PROPFIND can return an entire large library. Keep ICU matching and sort
 * work off the UI thread while retaining title match modes and stable ties. */
@Concurrent
export function matchWebDavTitles(titles: string[], query: string, mode: SearchMatchMode): WebDavTitleMatch[] {
  const normalizedQuery = normalizeSearchText(query)
  const compactQuery = normalizedQuery.replace(/ /g, '')
  const matchesTitle = searchTitleMatcher(mode, query)
  const folded = normalizedQuery.length > 0 ? webDavNameKeys(titles) : []
  const matches: WebDavTitleMatch[] = []
  for (let index = 0; index < titles.length; index += 1) {
    if (normalizedQuery.length === 0) {
      matches.push({ index })
      continue
    }
    const title = titles[index]
    const quality = normalizedTitleMatchQuality(normalizeSearchText(folded[index]), normalizedQuery, compactQuery)
    if (quality === undefined || (mode !== 'loose' && !matchesTitle(title))) continue
    const score = quality === 'title_exact' ? 0 : quality === 'title_prefix' ? 1 : 2
    matches.push({ index, quality, score })
  }
  if (normalizedQuery.length === 0) return matches
  // Same default collation as localeCompare. Set up ICU once per result set.
  const collator = new Intl.Collator()
  return matches.sort((left: WebDavTitleMatch, right: WebDavTitleMatch): number => {
    const scoreDiff = (left.score ?? 9) - (right.score ?? 9)
    return scoreDiff !== 0 ? scoreDiff : collator.compare(titles[left.index], titles[right.index])
  })
}
