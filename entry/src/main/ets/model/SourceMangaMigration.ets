import { Chapter, Comic, ComicSourceKind, ReadingProgress, normalizeCategoryIds } from './ComicModels'

export interface MangaMigrationOptions {
  copy: boolean
  readProgress: boolean
  categories: boolean
}

export interface MangaMigrationReadState {
  comicId: string
  chapterId: string
  isRead: boolean
  bookmarked?: boolean
  updatedAt: number
}

export interface MangaMigrationReadPlan {
  states: MangaMigrationReadState[]
  progress?: ReadingProgress
  unmatchedReadCount: number
}

export function canMigrateLibraryComic(comic: Comic | undefined): boolean {
  return comic !== undefined && comic.sourceKind === ComicSourceKind.PRIVATE_LIBRARY &&
    (comic.sourceRuntimeId?.trim().length ?? 0) > 0 && (comic.remoteResourceId?.trim().length ?? 0) > 0
}

function recognizedNumber(value: number | undefined): boolean {
  return value !== undefined && Number.isFinite(value) && value >= 0
}

function volumeKey(value: string | undefined): string | undefined {
  const text = value?.trim()
  if (text === undefined || text.length === 0) return undefined
  const number = Number(text)
  return Number.isFinite(number) && number >= 0 ? `${number}` : text
}

/** Cross-source correspondence is independent of either catalog's display or reading ordinal.
 * Keep explicitly unread gaps. Unique chapter numbers tolerate missing volume metadata but never
 * conflicting volumes; repeated numbers require an exact volume. Unnumbered extras require a unique
 * full title. An ambiguous chapter remains in the original history instead of guessing an index.
 */
export function migrationChapterMatch(chapter: Chapter, source: Chapter[], target: Chapter[]): Chapter | undefined {
  if (recognizedNumber(chapter.chapterNumber)) {
    const matches = target.filter((row: Chapter): boolean => row.chapterNumber === chapter.chapterNumber)
    const originals = source.filter((row: Chapter): boolean => row.chapterNumber === chapter.chapterNumber)
    if (matches.length === 1 && originals.length === 1) {
      const oldVolume = volumeKey(chapter.volumeNumber), newVolume = volumeKey(matches[0].volumeNumber)
      return oldVolume !== undefined && newVolume !== undefined && oldVolume !== newVolume ? undefined : matches[0]
    }
    if ((chapter.volumeNumber?.trim().length ?? 0) > 0) {
      const sameVolume = matches.filter((row: Chapter): boolean => volumeKey(row.volumeNumber) === volumeKey(chapter.volumeNumber))
      const sourceVolume = originals.filter((row: Chapter): boolean => volumeKey(row.volumeNumber) === volumeKey(chapter.volumeNumber))
      if (sameVolume.length === 1 && sourceVolume.length === 1) return sameVolume[0]
    }
    return undefined
  }
  const title = chapter.title.trim()
  if (title.length === 0) return undefined
  const sameTitle = (row: Chapter): boolean => !recognizedNumber(row.chapterNumber) &&
    row.title.trim() === title && volumeKey(row.volumeNumber) === volumeKey(chapter.volumeNumber)
  const matches = target.filter(sameTitle)
  return matches.length === 1 && source.filter(sameTitle).length === 1 ? matches[0] : undefined
}

export interface MangaMigrationReadInspection {
  plan: MangaMigrationReadPlan
  unmatched: Chapter[]
  occupiedTargetIds: Set<string>
}

// Reserve all local matches before considering approvals. Reject both sides of a collision,
// so reordering the catalog or the user's selection cannot silently decide a winner.
export function supplementMigrationMatches<T>(matches: Map<T, T>, unmatched: Set<T>, targets: T[],
  approved?: Map<T, T>): void {
  if (!approved?.size) return
  const occupied = new Set<T>(Array.from(matches.values()))
  const available = new Set<T>()
  for (const id of targets) {
    if (available.has(id)) occupied.add(id)
    available.add(id)
  }
  const candidates = new Map<T, T>()
  const requested = new Set<T>()
  approved.forEach((target: T, source: T): void => {
    if (!unmatched.has(source) || !available.has(target)) return
    if (requested.has(target)) occupied.add(target)
    requested.add(target)
    candidates.set(source, target)
  })
  candidates.forEach((target: T, source: T): void => {
    if (!occupied.has(target)) matches.set(source, target)
  })
}

function inspectReadState(
  source: Comic, target: Comic, states: MangaMigrationReadState[],
  sourceProgress?: ReadingProgress, targetProgress?: ReadingProgress, approved?: Map<string, string>,
): MangaMigrationReadInspection {
  const plan: MangaMigrationReadPlan = { states: [], unmatchedReadCount: 0 }
  const readStates = states.filter((state: MangaMigrationReadState): boolean =>
    state.comicId === source.id && (state.isRead || state.bookmarked === true))
  if (sourceProgress?.comicId === source.id && sourceProgress.completed &&
    !readStates.some((state: MangaMigrationReadState): boolean => state.chapterId === sourceProgress.chapterId)) {
    readStates.push({ comicId: source.id, chapterId: sourceProgress.chapterId, isRead: true, updatedAt: sourceProgress.updatedAt })
  }
  const resume = targetProgress === undefined && sourceProgress?.comicId === source.id ? sourceProgress : undefined
  const needed = new Set<string>(readStates.map((state: MangaMigrationReadState): string => state.chapterId))
  if (resume) needed.add(resume.chapterId)
  const matches = new Map<string, string>()
  const unmatched: Chapter[] = []
  for (const chapter of source.chapters) {
    if (!needed.has(chapter.id)) continue
    const local = migrationChapterMatch(chapter, source.chapters, target.chapters)
    if (local) matches.set(chapter.id, local.id)
    else unmatched.push(chapter)
  }
  supplementMigrationMatches(matches, new Set<string>(unmatched.map((chapter: Chapter): string => chapter.id)),
    target.chapters.map((chapter: Chapter): string => chapter.id), approved)
  const missing = new Set<string>()
  const assigned = new Set<string>()
  const read = new Set<string>()
  for (const state of readStates) {
    const id = matches.get(state.chapterId)
    if (id === undefined) {
      if (state.isRead) missing.add(state.chapterId)
      continue
    }
    if (assigned.has(id)) continue
    assigned.add(id)
    if (state.isRead) read.add(id)
    plan.states.push({ comicId: target.id, chapterId: id, isRead: state.isRead,
      bookmarked: state.bookmarked, updatedAt: state.updatedAt })
  }
  plan.unmatchedReadCount = missing.size
  if (resume) {
    const id = matches.get(resume.chapterId)
    if (id !== undefined) {
      // Page boundaries are edition-specific, including when the user explicitly approved a chapter.
      plan.progress = { comicId: target.id, chapterId: id, pageIndex: 0, totalPages: 0,
        progressRatio: 0, completed: read.has(id), updatedAt: resume.updatedAt }
    }
  }
  return { plan: plan, unmatched: unmatched, occupiedTargetIds: new Set<string>(Array.from(matches.values())) }
}

export function inspectMangaMigrationReadPlan(
  source: Comic, target: Comic, states: MangaMigrationReadState[],
  sourceProgress?: ReadingProgress, targetProgress?: ReadingProgress,
): MangaMigrationReadInspection {
  return inspectReadState(source, target, states, sourceProgress, targetProgress)
}

export function planMangaMigrationReadState(
  source: Comic, target: Comic, states: MangaMigrationReadState[],
  sourceProgress?: ReadingProgress, targetProgress?: ReadingProgress, approvedChapterMappings?: Map<string, string>,
): MangaMigrationReadPlan {
  return inspectReadState(source, target, states, sourceProgress, targetProgress, approvedChapterMappings).plan
}

export function migrationCategoryIds(source: Comic, target: Comic, include: boolean): string[] {
  return normalizeCategoryIds(include ? (target.categoryIds ?? []).concat(source.categoryIds ?? []) : target.categoryIds)
}
