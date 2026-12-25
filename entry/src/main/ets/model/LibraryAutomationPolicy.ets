import { Chapter, Comic } from './ComicModels'
import { ReaderSessionStore } from './ReaderSessionStore'
import { continuationChapterIds } from './ReaderChapterSequence'
import { comicUpdateScheduleDue } from './ComicReleaseSchedule'

export const LIBRARY_UPDATE_SOURCE_CONCURRENCY_MIN: number = 1
export const LIBRARY_UPDATE_SOURCE_CONCURRENCY_MAX: number = 10
export const LIBRARY_UPDATE_SOURCE_CONCURRENCY_DEFAULT: number = 3

export interface LibraryAutomationPreferences {
  updateWifiOnly: boolean
  updateChargingOnly: boolean
  refreshWorkInfo: boolean
  updatePerSourceConcurrency?: number
  updateSourceConcurrencyOverrides?: Record<string, number>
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
    updatePerSourceConcurrency: LIBRARY_UPDATE_SOURCE_CONCURRENCY_DEFAULT,
    updateSourceConcurrencyOverrides: {},
    updateIncludedCategories: [], updateExcludedCategories: [],
    skipCompleted: false, skipNotStarted: false, skipHasUnread: false, skipOutsideReleasePeriod: false,
    manualOnlyComicIds: [],
    autoDownloadNewChapters: false, downloadUnreadOnly: true,
    downloadIncludedCategories: [], downloadExcludedCategories: [],
    removeAfterRead: -1, cleanupExcludedCategories: [],
  }
}

export function normalizeLibraryUpdateSourceConcurrency(
  value: number | undefined,
  fallback: number = LIBRARY_UPDATE_SOURCE_CONCURRENCY_DEFAULT,
): number {
  if (typeof value === 'number' && Number.isFinite(value)) {
    return Math.min(LIBRARY_UPDATE_SOURCE_CONCURRENCY_MAX, Math.max(LIBRARY_UPDATE_SOURCE_CONCURRENCY_MIN, Math.round(value)))
  }
  return fallback
}

export function normalizeLibraryUpdateSourceConcurrencyOverrides(
  value: Record<string, number> | undefined,
): Record<string, number> {
  const result: Record<string, number> = {}
  if (value === undefined || value === null || typeof value !== 'object' || Array.isArray(value)) return result
  const keys = Object.keys(value)
  for (let index = 0; index < keys.length; index += 1) {
    const key = keys[index]
    const raw = value[key]
    if (key.length > 0 && typeof raw === 'number' && Number.isFinite(raw)) {
      result[key] = normalizeLibraryUpdateSourceConcurrency(raw)
    }
  }
  return result
}

export function libraryUpdateSourceConcurrencyOverride(
  policy: LibraryAutomationPreferences | undefined,
  sourceId: string,
): number | undefined {
  if (sourceId.length === 0) return undefined
  const overrides = policy?.updateSourceConcurrencyOverrides
  if (overrides === undefined || overrides === null || typeof overrides !== 'object' || Array.isArray(overrides)) {
    return undefined
  }
  const raw = overrides[sourceId]
  return typeof raw === 'number' && Number.isFinite(raw) ? normalizeLibraryUpdateSourceConcurrency(raw) : undefined
}

export function resolveLibraryUpdateSourceConcurrency(
  policy: LibraryAutomationPreferences | undefined,
  sourceId: string,
): number {
  const override = libraryUpdateSourceConcurrencyOverride(policy, sourceId)
  if (override !== undefined) return override
  return normalizeLibraryUpdateSourceConcurrency(policy?.updatePerSourceConcurrency)
}

export function setLibraryUpdateSourceConcurrencyOverride(
  policy: LibraryAutomationPreferences,
  sourceId: string,
  concurrency: number | undefined,
): void {
  if (sourceId.length === 0) return
  const next: Record<string, number> = {}
  const existing = policy.updateSourceConcurrencyOverrides
  if (existing !== undefined && existing !== null && typeof existing === 'object' && !Array.isArray(existing)) {
    const keys = Object.keys(existing)
    for (let index = 0; index < keys.length; index += 1) {
      const key = keys[index]
      if (key === sourceId || key.length === 0) continue
      const raw = existing[key]
      if (typeof raw === 'number' && Number.isFinite(raw)) {
        next[key] = normalizeLibraryUpdateSourceConcurrency(raw)
      }
    }
  }
  if (concurrency !== undefined && Number.isFinite(concurrency)) {
    next[sourceId] = normalizeLibraryUpdateSourceConcurrency(concurrency)
  }
  policy.updateSourceConcurrencyOverrides = next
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
