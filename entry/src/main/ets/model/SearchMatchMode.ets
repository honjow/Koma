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

/** Loose keeps today's behaviour so an existing user sees no change on upgrade. */
export function searchMatchModeFilters(mode: SearchMatchMode): boolean {
  return mode !== 'loose'
}

/** Drops spaces so "海贼 王" and "海贼王" compare equal. */
function compactSearchText(value: string): string {
  return normalizeSearchText(value).replace(/ /g, '')
}

function searchQueryTokens(query: string): string[] {
  const normalized = normalizeSearchText(query)
  if (normalized.length === 0) return []
  return normalized.split(' ').filter((token: string): boolean => token.length > 0)
}

/**
 * Strict: every query token has to appear in the title.
 * Exact: the title, ignoring case/punctuation/spacing, equals the query.
 * Loose: everything a source returned.
 */
export function searchTitleMatchesMode(mode: SearchMatchMode, title: string, query: string): boolean {
  if (mode === 'loose') return true
  const normalizedTitle = normalizeSearchText(title)
  if (mode === 'exact') {
    return normalizedTitle.length > 0 && compactSearchText(title) === compactSearchText(query)
  }
  const tokens = searchQueryTokens(query)
  if (tokens.length === 0) return true
  if (normalizedTitle.length === 0) return false
  const titleCompact = compactSearchText(title)
  const titleTokens = normalizedTitle.split(' ')
  return tokens.every((token: string): boolean => {
    // CJK titles are a single token, so substring containment is the useful test.
    if (titleCompact.includes(token)) return true
    return titleTokens.some((candidate: string): boolean => candidate.includes(token))
  })
}

/** True when the mode would drop a title the source returned. */
export function searchModeDropsTitle(mode: SearchMatchMode, title: string, query: string): boolean {
  return searchMatchModeFilters(mode) && !searchTitleMatchesMode(mode, title, query)
}
