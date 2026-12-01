import { normalizeSearchText } from './CrossSearchText'

/**
 * How strictly a query must match a result title.
 *
 * Online sources return their own fuzzy matches, so a shelf-level query such as
 * "海贼王" regularly comes back with unrelated titles whose author or synopsis
 * matched instead. The mode only filters what a source already returned; it
 * never rewrites the query that is sent out, so a source keeps its own paging
 * and hit counts.
 */
export type SearchMatchMode = 'loose' | 'strict' | 'exact'

export const SEARCH_MATCH_MODES: SearchMatchMode[] = ['loose', 'strict', 'exact']
export const DEFAULT_SEARCH_MATCH_MODE: SearchMatchMode = 'loose'

export function normalizeSearchMatchMode(value: string | undefined): SearchMatchMode {
  if (value === 'strict' || value === 'exact' || value === 'loose') return value
  return DEFAULT_SEARCH_MATCH_MODE
}

export function searchMatchModeLabelKey(mode: SearchMatchMode): string {
  if (mode === 'strict') return 'search_match_strict'
  if (mode === 'exact') return 'search_match_exact'
  return 'search_match_loose'
}

function normalizeTitleMatchText(value: string): string {
  return normalizeSearchText(value.replace(/[\p{P}\p{Z}\s]+/gu, ' '))
}

/**
 * Strict: every query token has to appear in the title.
 * Exact: the title, ignoring case/punctuation/spacing, equals the query.
 * Loose: everything a source returned.
 */
export function searchTitleMatcher(mode: SearchMatchMode, query: string): (title: string) => boolean {
  if (mode === 'loose') return (_title: string): boolean => true
  const normalizedQuery = normalizeTitleMatchText(query)
  if (normalizedQuery.length === 0) return (_title: string): boolean => false
  if (mode === 'exact') {
    const compactQuery = normalizedQuery.replace(/ /g, '')
    return (title: string): boolean => normalizeTitleMatchText(title).replace(/ /g, '') === compactQuery
  }
  const tokens = normalizedQuery.split(' ')
  return (title: string): boolean => {
    const compactTitle = normalizeTitleMatchText(title).replace(/ /g, '')
    return tokens.every((token: string): boolean => compactTitle.includes(token))
  }
}
