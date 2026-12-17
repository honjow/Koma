import type { SourcePresentation } from '../sourceRuntime/SourcePresentation'

export type SourceCatalogRating = 'all' | 'safe' | 'suggestive' | 'adult' | 'unknown'

export interface CatalogLanguageChoice {
  allowAllLanguages?: boolean
  includedLanguages?: string[]
  excludedLanguages?: string[]
}

export interface SourceCatalogFilters extends CatalogLanguageChoice {
  // A saved list is exact, including []. New choices apply only to the
  // language toggled, even when this page knows a subset of the catalog.
  languages?: string[]
  defaultLanguage?: string
  rating: SourceCatalogRating
  showAdult?: boolean
}

export interface SourceLanguageGroup<T> {
  language: string
  items: T[]
}

export function sourceCatalogLanguage(language: string): string {
  const tag = (language ?? '').trim().replace(/_/g, '-').toLowerCase()
  if (tag === 'zh-cn' || tag === 'zh-hans') return 'zh-Hans'
  if (tag === 'zh-tw' || tag === 'zh-hant') return 'zh-Hant'
  return tag
}

// Match whole language subtags so zh-Hans, zh-Hant and zh-HK share the
// initial choice while remaining independently selectable. "all" denotes
// multilingual sources. Suwayomi's local library has no natural language.
export function sourceCatalogLanguageSelected(language: string, filters: SourceCatalogFilters): boolean {
  const code = sourceCatalogLanguage(language)
  if (filters.languages !== undefined) return filters.languages.includes(code)
  if (filters.excludedLanguages?.includes(code)) return false
  if (filters.includedLanguages?.includes(code) || filters.allowAllLanguages || filters.defaultLanguage === undefined) return true
  if (code === 'all' || code === 'multi' || code === 'localsourcelang') return true
  const primary = code.split('-')[0]
  return primary === 'en' || (primary.length > 0 && primary === filters.defaultLanguage)
}

export function sourceCatalogRating(nsfw: boolean, rating: string = ''): SourceCatalogRating {
  const value = rating.trim().toLowerCase()
  if (nsfw || value === 'adult' || value === 'nsfw' || value === '18+') return 'adult'
  if (value === 'safe') return 'safe'
  if (value === 'suggestive') return 'suggestive'
  return 'unknown'
}

export function sourceMatchesCatalogFilters(language: string, nsfw: boolean, rating: string | undefined,
  filters: SourceCatalogFilters): boolean {
  const classification = sourceCatalogRating(nsfw, rating)
  return sourceCatalogLanguageSelected(language, filters) &&
    (classification !== 'adult' || filters.showAdult === true) &&
    (filters.rating === 'all' || filters.rating === classification)
}

/** Search only the source's own names and ID; filtering never changes row identity or order. */
export function sourceMatchesCatalogSearch(query: string, displayName: string, canonicalName: string,
  localizedNames: Record<string, string> | undefined, sourceId: string, presentation?: SourcePresentation): boolean {
  const needle = query.trim().replace(/\s+/g, ' ').toLowerCase()
  if (needle.length === 0) return true
  const matches = (value: string): boolean => value.trim().replace(/\s+/g, ' ').toLowerCase().includes(needle)
  const id = sourceId.trim().toLowerCase()
  // The shared package suffix is not a source keyword. A full package ID still matches exactly.
  return matches(displayName) || matches(canonicalName) || id === needle || matches(id.replace(/\.koma$/, '')) ||
    (localizedNames !== undefined && Object.values(localizedNames).some((value: string): boolean => matches(value))) ||
    Object.values(presentation?.texts['name'] ?? {}).some((value: string): boolean => matches(value))
}

export function groupSourcesByLanguage<T>(items: T[], language: (item: T) => string): SourceLanguageGroup<T>[] {
  const groups = new Map<string, T[]>()
  items.forEach((item: T): void => {
    const code = sourceCatalogLanguage(language(item))
    const group = groups.get(code)
    if (group === undefined) groups.set(code, [item])
    else group.push(item)
  })
  return Array.from(groups.keys()).sort((left: string, right: string): number => {
    if (left.length === 0) return right.length === 0 ? 0 : 1
    if (right.length === 0) return -1
    return left < right ? -1 : left > right ? 1 : 0
  }).map((code: string): SourceLanguageGroup<T> => ({ language: code, items: groups.get(code)! }))
}
