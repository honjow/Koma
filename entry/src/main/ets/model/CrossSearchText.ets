export function normalizeSearchText(value: string): string {
  const trimmed = value.trim()
  const lower = trimmed.toLowerCase() === trimmed ? trimmed : trimmed.toLocaleLowerCase()
  let normalized = ''
  let previousWasSpace = true
  for (let index = 0; index < lower.length; index += 1) {
    const ch = lower.charAt(index)
    const code = lower.charCodeAt(index)
    const isAsciiLetter = ch >= 'a' && ch <= 'z'
    const isDigit = ch >= '0' && ch <= '9'
    const isNonAsciiText = code > 127
    if (isAsciiLetter || isDigit || isNonAsciiText) {
      normalized += ch
      previousWasSpace = false
    } else if (!previousWasSpace) {
      normalized += ' '
      previousWasSpace = true
    }
  }
  return previousWasSpace && normalized.length > 0 ? normalized.substring(0, normalized.length - 1) : normalized
}


export function searchTextMatchesQuery(value: string | undefined, query: string, compact: string): boolean {
  if (value === undefined) return false
  const text = normalizeSearchText(value)
  return text.includes(query) || text.replace(/ /g, '').includes(compact)
}

export type TitleMatchQuality = 'title_exact' | 'title_prefix' | 'title_contains'

/** Both before and after ranking, the existing loose match ignores spaces. */
export function normalizedTitleMatchQuality(title: string, query: string, compactQuery: string): TitleMatchQuality | undefined {
  const compactTitle = title.replace(/ /g, '')
  if (title === query || compactTitle === compactQuery) return 'title_exact'
  if (title.startsWith(query) || compactTitle.startsWith(compactQuery)) return 'title_prefix'
  if (title.includes(query) || compactTitle.includes(compactQuery)) return 'title_contains'
  return undefined
}
