import { compareNaturalPathTokens, NaturalSortToken, naturalSortTokens } from '../import/ImageSortUtils'
import type { Comic } from './ComicModels'
import { isPrivateLibraryComic, showLibraryComic } from './LibraryPrivacyVisibility'

export interface ReaderNextBook {
  id: string
  title: string
}

class OrderedBook {
  readonly comic: Comic
  readonly tokens: NaturalSortToken[]
  readonly title: string

  constructor(comic: Comic) {
    this.comic = comic
    this.title = comic.sortTitle || comic.title
    this.tokens = naturalSortTokens(this.title)
  }

  compare(other: OrderedBook, collator: Intl.Collator): number {
    const order = compareNaturalPathTokens(this.title, other.title, this.tokens, other.tokens, collator)
    if (order !== 0) return order
    // Equal titles must still have one stable successor after a shelf refresh.
    return this.comic.createdAt - other.comic.createdAt ||
      (this.comic.id === other.comic.id ? 0 : this.comic.id < other.comic.id ? -1 : 1)
  }
}

// The shelf's display sort (especially recent reading) can change while reading.
// Find the next title in one pass over visible shelf summaries, without opening
// other catalogs or granting access to another private category.
export function nextReaderBook(books: Comic[], work: string, privateIds: Set<string>, unlocked: string,
  sourceIncognito: (source?: string) => boolean): ReaderNextBook | undefined {
  const from = books.find((comic: Comic): boolean => comic.id === work)
  if (!from || !showLibraryComic(from, privateIds, unlocked)) return undefined
  const isPrivate = isPrivateLibraryComic(from, privateIds)
  const incognito = sourceIncognito(from.sourceRuntimeId)
  const current = new OrderedBook(from)
  const collator = new Intl.Collator()
  let next: OrderedBook | undefined
  for (const comic of books) {
    // Unlinked Mihon entries open a matching flow, not a reader session.
    if (comic.id === work || comic.id.startsWith('mihon:') ||
      (comic.chapterCount === 0 && comic.chapters.length === 0) ||
      isPrivateLibraryComic(comic, privateIds) !== isPrivate ||
      !showLibraryComic(comic, privateIds, unlocked) || sourceIncognito(comic.sourceRuntimeId) !== incognito) continue
    const candidate = new OrderedBook(comic)
    if (candidate.compare(current, collator) > 0 &&
      (next === undefined || candidate.compare(next, collator) < 0)) next = candidate
  }
  if (next === undefined) return undefined
  return { id: next.comic.id, title: next.comic.title }
}
