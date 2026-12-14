import { Chapter, Comic } from './ComicModels'
import { ReaderSessionStore } from './ReaderSessionStore'
import { continuationChapterIds } from './ReaderChapterSequence'
import { comicUpdateScheduleDue } from './ComicReleaseSchedule'

export interface LibraryAutomationPreferences {
  updateWifiOnly: boolean
  updateChargingOnly: boolean
  refreshWorkInfo: boolean
  updateIncludedCategories: string[]
  updateExcludedCategories: string[]
  skipCompleted: boolean
  skipNotStarted: boolean
  skipHasUnread: boolean
  skipOutsideReleasePeriod: boolean
  manualOnlyComicIds?: string[]
  autoDownloadNewChapters: boolean
  downloadUnreadOnly: boolean
  downloadIncludedCategories: string[]
  downloadExcludedCategories: string[]
  removeAfterRead: number
  cleanupExcludedCategories: string[]
}

export function defaultLibraryAutomationPreferences(): LibraryAutomationPreferences {
  // New automatic actions are opt-in. Existing manual updates and downloads keep their scope.
  return {
    updateWifiOnly: false, updateChargingOnly: false, refreshWorkInfo: false,
    updateIncludedCategories: [], updateExcludedCategories: [],
    skipCompleted: false, skipNotStarted: false, skipHasUnread: false, skipOutsideReleasePeriod: false,
    manualOnlyComicIds: [],
    autoDownloadNewChapters: false, downloadUnreadOnly: true,
    downloadIncludedCategories: [], downloadExcludedCategories: [],
    removeAfterRead: -1, cleanupExcludedCategories: [],
  }
}

export function comicMatchesAutomationCategories(comic: Comic, included: string[], excluded: string[]): boolean {
  const categories = comic.categoryIds?.length ? comic.categoryIds : ['uncategorized']
  // A comic in both an included and excluded category is excluded, as in Mihon.
  return !categories.some((id: string): boolean => excluded.includes(id)) &&
    (included.length === 0 || categories.some((id: string): boolean => included.includes(id)))
}

export type LibraryUpdateScope = 'library' | 'category' | 'complete'

export function libraryUpdateSkipReason(
  comic: Comic, reader: ReaderSessionStore, policy: LibraryAutomationPreferences, scope: LibraryUpdateScope = 'library',
): string | undefined {
  // Only a direct work refresh bypasses an explicit per-work opt-out.
  if (policy.manualOnlyComicIds?.includes(comic.id)) return 'library_update_skip_manual_only'
  if (scope === 'complete') return undefined
  if (scope === 'library' &&
    !comicMatchesAutomationCategories(comic, policy.updateIncludedCategories, policy.updateExcludedCategories)) {
    return 'library_update_skip_category'
  }
  if (policy.skipCompleted && (comic.sourceMetadata?.status ?? comic.localMetadata?.status) === 'completed') {
    return 'automation_skip_completed'
  }
  if (policy.skipOutsideReleasePeriod && !comicUpdateScheduleDue(comic.updateSchedule, Date.now())) {
    return 'automation_skip_not_due'
  }
  // An empty catalog needs a first fetch. A deferred catalog must be loaded
  // before deciding whether this work has been started or has unread chapters.
  if ((!policy.skipNotStarted && !policy.skipHasUnread) || comic.chapterCatalogDeferred || comic.chapters.length === 0) {
    return undefined
  }
  // The same short-lived flags used by the shelf answer both predicates.
  // A policy check must not restore all chapter positions into the reader.
  if (policy.skipNotStarted && !reader.hasStartedComic(comic)) {
    return 'automation_skip_not_started'
  }
  return policy.skipHasUnread && (reader.unreadChapterCount(comic) ?? 0) > 0 ? 'automation_skip_unread' : undefined
}

export function newlyAddedChapterIds(previousIds: Set<string>, comic: Comic): string[] {
  return Array.from(new Set<string>(comic.chapters.filter((chapter: Chapter): boolean =>
    !previousIds.has(chapter.id)).map((chapter: Chapter): string => chapter.id)))
}

export function chaptersToRemoveAfterReading(
  comic: Comic, currentId: string, reader: ReaderSessionStore, policy: LibraryAutomationPreferences,
): string[] {
  if (policy.removeAfterRead < 0 || !reader.isChapterRead(comic.id, currentId) ||
    !comicMatchesAutomationCategories(comic, [], policy.cleanupExcludedCategories)) return []
  if (policy.removeAfterRead === 0) return [currentId]
  // Keep counts use the same absolute edition/chronology as Reader; never the displayed list order.
  const sequence = continuationChapterIds(comic.chapters, currentId)
  if (sequence === undefined) return []
  const position = sequence.indexOf(currentId)
  if (position < 0) return []
  return sequence.slice(0, Math.max(0, position + 1 - policy.removeAfterRead))
    .filter((id: string): boolean => reader.isChapterRead(comic.id, id))
}
