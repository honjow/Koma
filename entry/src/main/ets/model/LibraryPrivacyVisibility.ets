import { Comic, CustomLibraryCategory } from './ComicModels'
import type { LibraryStore } from './LibraryStore'
import type { LibraryUpdateComicResult } from './LibraryUpdateService'

export function privateLibraryCategoryIds(categories: CustomLibraryCategory[]): Set<string> {
  return new Set<string>(categories.filter((category: CustomLibraryCategory): boolean => category.isPrivate === true)
    .map((category: CustomLibraryCategory): string => category.id))
}

export function isPrivateLibraryComic(comic: Comic | undefined, privateIds: Set<string>): boolean {
  return hasPrivateMembership(comic?.categoryIds, privateIds)
}

export function showLibraryComic(comic: Comic | undefined, privateIds: Set<string>, unlockedCategoryId: string = ''): boolean {
  return visibleLibraryMembership(comic?.categoryIds, privateIds, unlockedCategoryId)
}

function hasPrivateMembership(memberships: string[] | undefined, privateIds: Set<string>): boolean {
  return memberships?.some((id: string): boolean => privateIds.has(id)) === true
}

// Preserve reports for missing works (shown as unavailable). A positive
// membership check excludes private works in both notices and notifications.
export function visibleLibraryUpdateResults(results: LibraryUpdateComicResult[], library: LibraryStore,
  privateIds: Set<string>): LibraryUpdateComicResult[] {
  if (privateIds.size === 0 || results.length === 0) return results
  const hidden = library.matchingMembershipIds(results.map((row: LibraryUpdateComicResult): string => row.comicId),
    (memberships: string[] | undefined): boolean => hasPrivateMembership(memberships, privateIds))
  return results.filter((row: LibraryUpdateComicResult): boolean => !hidden.has(row.comicId))
}

// The candidate query sees category IDs only. The final loaded comic must
// still pass the same privacy check before a card is built.
export function visibleLibraryMembership(memberships: string[] | undefined, privateIds: Set<string>,
  unlockedCategoryId: string, privateShelf: boolean = false): boolean {
  if (privateShelf) return hasPrivateMembership(memberships, privateIds)
  if (memberships === undefined || privateIds.size === 0) return true
  return (unlockedCategoryId.length > 0 && privateIds.has(unlockedCategoryId) && memberships.includes(unlockedCategoryId)) ||
    !hasPrivateMembership(memberships, privateIds)
}
