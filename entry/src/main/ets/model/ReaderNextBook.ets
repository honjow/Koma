import type { Comic } from './ComicModels'
import { isPrivateLibraryComic, showLibraryComic } from './LibraryPrivacyVisibility'
import { LibraryTitleOrder } from './LibraryTitleSort'

export interface ReaderNextBook {
  id: string
  title: string
}

// Unlinked Mihon entries open a matching flow, not a reader session.
export function readableShelfWork(comic: Comic): boolean {
  return !comic.id.startsWith('mihon:') && (comic.chapterCount !== 0 || comic.chapters.length > 0)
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
  const titles = new LibraryTitleOrder()
  let next: Comic | undefined
  for (const comic of books) {
    if (comic.id === work || !readableShelfWork(comic) ||
      isPrivateLibraryComic(comic, privateIds) !== isPrivate ||
      !showLibraryComic(comic, privateIds, unlocked) || sourceIncognito(comic.sourceRuntimeId) !== incognito) continue
    if (titles.compare(comic, from) > 0 && (next === undefined || titles.compare(comic, next) < 0)) next = comic
  }
  if (next === undefined) return undefined
  return { id: next.id, title: next.title }
}
