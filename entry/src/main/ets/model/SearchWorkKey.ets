import { normalizeSearchText } from './CrossSearchText'

/**
 * Titles differ between sources by spacing, punctuation, casing and English
 * volume suffixes, so cross-source grouping uses the normalized compact form.
 * A trailing qualifier ("Vol. 2", "(Official)") is deliberately kept: two
 * volumes are different works even when one source titles them almost
 * identically.
 */
export function searchWorkKey(title: string): string {
  const normalized = normalizeSearchText(title)
  return normalized.length === 0 ? '' : normalized.replace(/ /g, '')
}
