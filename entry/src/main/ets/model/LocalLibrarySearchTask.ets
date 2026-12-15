import { normalizeSearchText, searchTextMatchesQuery } from './CrossSearchText'
import { LibrarySearchFields, LibrarySearchSource, librarySearchMatcher, parseLibrarySearchQuery } from './LibrarySearchQuery'
import { DEFAULT_SEARCH_MATCH_MODE, SearchMatchMode } from './SearchMatchMode'
import { LibraryTitleOrder } from './LibraryTitleSort'
import type { LibraryTitle } from './ComicModels'

/** Only searchable public text crosses the worker boundary, not Comic/page trees. */
export interface LocalLibrarySearchDocument extends LibrarySearchFields, LibraryTitle {
  subtitle?: string
  author?: string
  chapterCount: number
  pageCount: number
  pagesPending?: boolean
  chapterTitles: string[]
}

export interface LocalLibrarySearchMatch {
  comicId: string
  subtitle: string
  countSubtitle?: boolean
}

// Keep chapter-title matching and title ordering in the worker.
@Concurrent
export function searchLocalLibraryTask(documents: LocalLibrarySearchDocument[], value: string,
  fallbackSubtitle: string, source: LibrarySearchSource | undefined = undefined,
  mode: SearchMatchMode = DEFAULT_SEARCH_MATCH_MODE, pendingSubtitle?: string): LocalLibrarySearchMatch[] {
  const plan = parseLibrarySearchQuery(value)
  const matches = librarySearchMatcher(plan.root, mode)
  const query = normalizeSearchText(plan.rankingText)
  const compact = query.replace(/ /g, '')
  const result: LocalLibrarySearchMatch[] = []
  const titles = new LibraryTitleOrder()
  documents.sort((a: LocalLibrarySearchDocument, b: LocalLibrarySearchDocument): number => titles.compare(a, b))
  for (const document of documents) {
    if (source !== undefined && document.sourceKey !== source.key) continue
    if (!matches(document)) continue
    const title = searchTextMatchesQuery(document.title, query, compact)
    const subtitle = searchTextMatchesQuery(document.subtitle, query, compact)
    const author = searchTextMatchesQuery(document.author, query, compact)
    const chapter = !title && !subtitle && !author
      ? document.chapterTitles.find((name: string): boolean => searchTextMatchesQuery(name, query, compact)) : undefined
    const matchedText = !title && subtitle ? document.subtitle :
      !title && author ? document.author : chapter ?? document.author
    if (matchedText !== undefined) {
      result.push({ comicId: document.id, subtitle: matchedText })
    } else {
      const counts = document.pagesPending && pendingSubtitle !== undefined ? pendingSubtitle : fallbackSubtitle
      result.push({ comicId: document.id, countSubtitle: true,
        subtitle: counts.replace('%s', `${document.chapterCount}`).replace('%s', `${document.pageCount}`) })
    }
  }
  return result
}
