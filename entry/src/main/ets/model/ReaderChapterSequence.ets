import { SourceChapterOrder } from '../sourceRuntime/SourceChapterOrder'
import type { Chapter } from './ComicModels'
import { ChapterSortPolicy, compareChapterSort, SortableChapter } from './ChapterSortOrder'

/** Complete manual catalog metadata; never derives edition or order from a title. */
export interface ReaderChapterDescriptor extends SortableChapter {
  id: string
  volumeNumber?: string
  readingOrder?: number
  readingGroup?: string
  readingVariantGroup?: string
  readingVariantSequence?: string
  scanlator?: string
  language?: string
  continuationEligible?: boolean
}

export interface ChapterMetadataFilter {
  languageFilter: string
  groupFilter: string
}

/** Editions/languages define the reading catalog as well as the detail view.
 * Read/download/bookmark flags remain view filters: reading a chapter must not
 * remove it from its own sequence. An explicit old history target outside the
 * selected edition remains readable on its own, never by merging editions. */
export function filterChapterMetadata<T extends ReaderChapterDescriptor>(
  chapters: T[], filter?: ChapterMetadataFilter, currentId?: string,
): T[] {
  const language = filter?.languageFilter?.trim() ?? ''
  const group = filter?.groupFilter?.trim() ?? ''
  if (language.length === 0 && group.length === 0) return chapters
  const filtered = chapters.filter((chapter: T): boolean =>
    (language.length === 0 || chapter.language?.trim() === language) &&
    (group.length === 0 || chapter.scanlator?.trim() === group))
  const current = currentId === undefined ? undefined : chapters.find((chapter: T): boolean => chapter.id === currentId)
  return current !== undefined && !filtered.includes(current) ? [current] : filtered
}

export interface ChapterReadSequenceEntry extends ReaderChapterDescriptor {
  isRead: boolean
  localReadingIndex?: number
}

/** Old snapshots can have a numeric sequence (or just the current chapter).
 * A saved exclusion may also predate the installed source's catalog rules. */
export function needsSourceCatalogChronology(chapter: ReaderChapterDescriptor | Chapter | undefined,
  fromLibrary: boolean = false): boolean {
  return chapter !== undefined && (fromLibrary || chapter.continuationEligible !== false) && chapter.readingOrder === undefined &&
    chapter.readingVariantGroup === undefined && chapter.readingVariantSequence === undefined
}

/** A bulk edit follows the same edition and chronology as reading. Local
 * imports have their own persisted index, independent of displayed numbers. */
export function previousUnreadChapterIds(chapters: ChapterReadSequenceEntry[], currentId: string): string[] {
  const current = chapters.find((chapter: ChapterReadSequenceEntry): boolean => chapter.id === currentId)
  if (current === undefined) return []
  const sequence = current.localReadingIndex === undefined ? chapters :
    chapters.map((chapter: ChapterReadSequenceEntry): ChapterReadSequenceEntry => ({
      id: chapter.id,
      title: chapter.title,
      isRead: chapter.isRead,
      readingOrder: chapter.localReadingIndex,
      readingGroup: 'local-import',
      continuationEligible: chapter.localReadingIndex !== undefined,
    }))
  const ids = continuationChapterIds(sequence, currentId) ?? []
  const end = ids.indexOf(currentId)
  if (end <= 0) return []
  const readIds = new Set<string>()
  chapters.forEach((chapter: ChapterReadSequenceEntry): void => {
    if (chapter.isRead) readIds.add(chapter.id)
  })
  return ids.slice(0, end).filter((id: string): boolean => !readIds.has(id))
}

export function cloneReaderChapterDescriptor(chapter: ReaderChapterDescriptor): ReaderChapterDescriptor {
  return {
    id: chapter.id,
    title: chapter.title,
    chapterNumber: chapter.chapterNumber,
    dateUpload: chapter.dateUpload,
    volumeNumber: chapter.volumeNumber,
    readingOrder: chapter.readingOrder,
    readingGroup: chapter.readingGroup,
    readingVariantGroup: chapter.readingVariantGroup,
    readingVariantSequence: chapter.readingVariantSequence,
    scanlator: chapter.scanlator,
    language: chapter.language,
    continuationEligible: chapter.continuationEligible,
  }
}

/** Manual selection follows the reading basis in its forward direction, while
 * retaining every edition and locked/manual entry. Display reversal belongs to
 * the detail page. Independent source groups have independent ordinals, so sort
 * inside each stream rather than comparing their unrelated positions globally.
 * Source-declared variants share a sequence and may share a position. */
export function readerChapterPickerChapters<T extends ReaderChapterDescriptor>(
  chapters: T[], sourceOrder?: SourceChapterOrder, sort?: ChapterSortPolicy,
): T[] {
  const ordered = chapters.slice()
  if (sourceOrder === 'newest_first') ordered.reverse()
  const streams = new Map<string, number[]>()
  ordered.forEach((chapter: T, index: number): void => {
    if (chapter.readingOrder === undefined || !Number.isFinite(chapter.readingOrder) ||
      chapter.readingOrder < 0 || !chapter.readingGroup) return
    const key = chapter.readingVariantSequence === undefined
      ? `group:${chapter.readingGroup}` : `variants:${chapter.readingVariantSequence}`
    const indexes = streams.get(key) ?? []
    indexes.push(index)
    streams.set(key, indexes)
  })
  streams.forEach((indexes: number[]): void => {
    const stream = indexes.map((index: number): T => ordered[index])
      .sort((left: T, right: T): number => (left.readingOrder as number) - (right.readingOrder as number))
    indexes.forEach((index: number, offset: number): void => { ordered[index] = stream[offset] })
  })
  if (sort !== undefined) ordered.sort((left: T, right: T): number => compareChapterSort(left, right, sort))
  return ordered
}

/** New download selections always follow the source's forward catalog, not
 * the detail page's sort basis or reversal. Keep unnumbered, manual and all
 * independent editions. Persisted metadata supplies order without a Registry/UI
 * lookup; missing order keeps catalog order. Unknown IDs stay in request order
 * for caller validation.
 * This must never be used to reorder an existing user-managed download queue. */
export function selectedChapterIdsInReadingOrder(
  chapters: ReaderChapterDescriptor[], chapterIds: string[],
): string[] {
  const selected = new Set<string>(chapterIds)
  const ordered: string[] = []
  readerChapterPickerChapters(chapters).forEach((chapter: ReaderChapterDescriptor): void => {
    if (selected.delete(chapter.id)) ordered.push(chapter.id)
  })
  selected.forEach((id: string): void => { ordered.push(id) })
  return ordered
}

/** Initial reading follows published chapter metadata, never the display-list direction. */
export function firstReaderChapter(
  chapters: ReaderChapterDescriptor[],
  sourceOrder?: SourceChapterOrder,
  isRead?: (chapterId: string) => boolean,
  sort?: ChapterSortPolicy,
): ReaderChapterDescriptor | undefined {
  if (sort !== undefined) {
    // If the selected metadata is missing or tied, keep the existing start.
    let first = firstReaderChapter(chapters, sourceOrder, isRead)
    if (first?.continuationEligible === false) first = undefined
    for (const chapter of chapters) {
      if (chapter.continuationEligible === false || isRead?.(chapter.id)) continue
      if (first === undefined || compareChapterSort(chapter, first, sort) < 0) first = chapter
    }
    return first
  }
  const eligible = chapters.filter((chapter: ReaderChapterDescriptor): boolean => chapter.continuationEligible === true)
  const generated = eligible.filter((chapter: ReaderChapterDescriptor): boolean =>
    chapter.readingGroup === 'source-catalog' && chapter.readingOrder !== undefined && Number.isFinite(chapter.readingOrder))
  const sequence = generated.length > 0 ? generated : eligible
  const group = sequence[0]?.readingGroup
  const positions = new Set<number>()
  let first: ReaderChapterDescriptor | undefined = undefined
  // A single complete reading group can name its own positions. Several
  // groups or alternative editions have independent positions and no shared start.
  if (group && sequence.every((chapter: ReaderChapterDescriptor): boolean => {
    const position = chapter.readingOrder
    if (position === undefined) return false
    if (generated.length === 0 && (chapter.readingGroup !== group || chapter.readingVariantGroup !== undefined ||
      chapter.readingVariantSequence !== undefined || !Number.isFinite(position) || position < 0 || positions.has(position))) return false
    positions.add(position)
    if ((isRead === undefined || !isRead(chapter.id)) &&
      (first === undefined || position < (first.readingOrder as number))) first = chapter
    return true
  })) {
    return first
  }
  // Adopted Mihon rule: chronology belongs to the source contract, not the
  // user's display direction or inferred numbers. Existing resume/explicit
  // targets remain owned by callers. Undeclared sources keep the legacy
  // fallback until their actual catalog direction has been established.
  if (sourceOrder === 'newest_first' || sourceOrder === 'oldest_first') {
    for (let offset = 0; offset < chapters.length; offset += 1) {
      const index = sourceOrder === 'newest_first' ? chapters.length - 1 - offset : offset
      const chapter = chapters[index]
      if (isRead === undefined || !isRead(chapter.id)) return chapter
    }
    return undefined
  }
  let numbered: ReaderChapterDescriptor | undefined = undefined
  let dated: ReaderChapterDescriptor | undefined = undefined
  chapters.forEach((chapter: ReaderChapterDescriptor): void => {
    if (isRead?.(chapter.id)) return
    const number = chapter.chapterNumber
    if (number !== undefined && Number.isFinite(number) && number >= 0 &&
      (numbered === undefined || number < (numbered.chapterNumber as number))) numbered = chapter
    const date = chapter.dateUpload
    if (date !== undefined && Number.isFinite(date) && date > 0 &&
      (dated === undefined || date < (dated.dateUpload as number))) dated = chapter
  })
  return numbered ?? dated ?? chapters.find((chapter: ReaderChapterDescriptor): boolean => !isRead?.(chapter.id))
}

function readingOrder(chapter: ReaderChapterDescriptor): number | undefined {
  // A source-verified reading sequence can contain duplicate chapter numbers
  // and unnumbered extras. Its ordinal is distinct from displayed chapter/volume.
  if (chapter.readingOrder !== undefined && Number.isFinite(chapter.readingOrder) && chapter.readingOrder >= 0) {
    return chapter.readingOrder
  }
  if (chapter.volumeNumber !== undefined && chapter.volumeNumber.trim().length > 0) {
    const volume = Number(chapter.volumeNumber)
    if (Number.isFinite(volume)) {
      return volume
    }
  }
  return chapter.chapterNumber !== undefined && Number.isFinite(chapter.chapterNumber)
    ? chapter.chapterNumber : undefined
}

/**
 * One-shot chapter open intent. `resume` keeps the saved position, `start`
 * enters a chapter from its first page (including explicit rereads), and
 * `end` lands on the final page when crossing backwards. Never persisted.
 */
export type ReaderChapterOpenIntent = 'resume' | 'start' | 'end'

/**
 * Automatic chapter-edge crossing needs a verified derived sequence: more than
 * one entry and the current chapter inside it. `undefined` (legacy) and
 * `[currentId]` (a contract without an eligible group) are explicit navigation
 * only — `continuationChapterIds`'s `?? chapterIds` fallback must never be used
 * to justify an automatic crossing.
 */
export function automaticContinuationChapterIds(
  ids: string[] | undefined,
  currentId: string,
): string[] | undefined {
  if (ids === undefined || ids.length <= 1) {
    return undefined
  }
  return ids.includes(currentId) ? ids : undefined
}

/** Persistent source ordinals and edition metadata define reading order, never display sort. */
export function continuationChapterIds(
  chapters: ReaderChapterDescriptor[],
  currentId: string,
  preferScanlator: boolean = false,
  sort?: ChapterSortPolicy,
): string[] | undefined {
  const current = chapters.find((chapter: ReaderChapterDescriptor): boolean => chapter.id === currentId)
  if (current === undefined) {
    return undefined
  }
  if (current.readingGroup === undefined && current.continuationEligible === undefined) {
    // Library merges can reorder this array. SourceChapterChronology assigns
    // persistent ordinals only while consuming a complete original catalog.
    return undefined
  }
  const group = current.readingGroup
  if (current.continuationEligible !== true || group === undefined || group.trim().length === 0 ||
    readingOrder(current) === undefined) {
    return [currentId]
  }
  // Filter before numeric comparison: unknown ordinals must not participate in sorting.
  const versionSequence = preferScanlator ? current.readingVariantSequence : undefined
  const eligible = chapters.filter((chapter: ReaderChapterDescriptor): boolean =>
    (versionSequence === undefined ? chapter.readingGroup === group : chapter.readingVariantSequence === versionSequence) &&
    chapter.continuationEligible === true && readingOrder(chapter) !== undefined)
  const explicitOrder = eligible.every((chapter: ReaderChapterDescriptor): boolean =>
    chapter.readingOrder !== undefined && Number.isFinite(chapter.readingOrder) && chapter.readingOrder >= 0)
  // An ordinal is not a volume or chapter number. Do not compare partial
  // explicit ordinals with numbers from a different coordinate system.
  if (!explicitOrder && eligible.some((chapter: ReaderChapterDescriptor): boolean =>
    chapter.readingOrder !== undefined)) return [currentId]
  const volumeOrder = !explicitOrder && eligible.every((chapter: ReaderChapterDescriptor): boolean =>
    chapter.volumeNumber !== undefined && chapter.volumeNumber.trim().length > 0 &&
    Number.isFinite(Number(chapter.volumeNumber)))
  const compare = (left: ReaderChapterDescriptor, right: ReaderChapterDescriptor): number => {
    if (explicitOrder) return (left.readingOrder as number) - (right.readingOrder as number)
    // Legacy grouped metadata uses (volume, chapter), not volume alone. All
    // chapters in volume 1 still need their 1/2/3 order before volume 2 begins.
    const volumeDifference = volumeOrder ? Number(left.volumeNumber) - Number(right.volumeNumber) : 0
    return volumeDifference || (left.chapterNumber ?? 0) - (right.chapterNumber ?? 0)
  }
  eligible.sort((left: ReaderChapterDescriptor, right: ReaderChapterDescriptor): number =>
    compare(left, right) || (left.id < right.id ? -1 : left.id > right.id ? 1 : 0))
  const sequence: string[] = []
  const seenVariantGroups = new Set<string>()
  const scanlator = current.scanlator?.trim()
  for (let start = 0; start < eligible.length;) {
    let end = start + 1
    while (end < eligible.length && compare(eligible[start], eligible[end]) === 0) end += 1
    const first = eligible[start]
    const variant = preferScanlator ? first.readingVariantGroup : undefined
    // Only source-declared alternatives at the same explicit ordinal are
    // interchangeable for next/previous. Keep all IDs in the manual catalog.
    if (variant !== undefined && seenVariantGroups.has(variant)) return [currentId]
    if (variant !== undefined) seenVariantGroups.add(variant)
    if (end === start + 1) {
      sequence.push(first.id)
      start = end
      continue
    }
    const slot = eligible.slice(start, end)
    if (!preferScanlator || !explicitOrder || variant === undefined || variant.length === 0 ||
      !slot.every((chapter: ReaderChapterDescriptor): boolean => chapter.readingVariantGroup === variant)) return [currentId]
    const chosen = slot.find((chapter: ReaderChapterDescriptor): boolean => chapter.id === currentId) ??
      (versionSequence !== undefined ?
        slot.find((chapter: ReaderChapterDescriptor): boolean => chapter.readingGroup === group) :
        scanlator ? slot.find((chapter: ReaderChapterDescriptor): boolean => chapter.scanlator?.trim() === scanlator) : undefined) ?? first
    sequence.push(chosen.id)
    start = end
  }
  if (sort === undefined) return sequence
  // Apply the selected basis inside the already verified group. Preserve
  // source positions for ties and keep the chosen variant at every slot.
  const byId = new Map<string, ReaderChapterDescriptor>()
  eligible.forEach((chapter: ReaderChapterDescriptor): void => { byId.set(chapter.id, chapter) })
  const included = sequence.map((id: string): ReaderChapterDescriptor => byId.get(id)!)
  return included
    .sort((left: ReaderChapterDescriptor, right: ReaderChapterDescriptor): number => compareChapterSort(left, right, sort))
    .map((chapter: ReaderChapterDescriptor): string => chapter.id)
}

export interface ReaderChapterNavigation<T extends ReaderChapterDescriptor> {
  picker: T[]
  chapterIds: string[]
  continuationChapterIds?: string[]
}

// In one complete edition with distinct, monotone source positions, the
// picker and the automatic sequence start from the exact same order. Never
// infer this from a chapter number, a title, or the user's display direction.
function singleChapterStream<T extends ReaderChapterDescriptor>(chapters: T[], sort?: ChapterSortPolicy): T[] | undefined {
  const group = chapters[0]?.readingGroup
  if (!group || group.trim().length === 0 || chapters.length < 2) return undefined
  const seen = new Set<string>()
  let previous: number = -1
  let descending = false
  for (let i = 0; i < chapters.length; i++) {
    const chapter = chapters[i]
    const position = chapter.readingOrder
    if (chapter.continuationEligible !== true || chapter.readingGroup !== group ||
      chapter.readingVariantGroup !== undefined || chapter.readingVariantSequence !== undefined ||
      position === undefined || !Number.isFinite(position) || position < 0 || seen.has(chapter.id)) return undefined
    if (i === 1) descending = position < previous
    if (i > 0 && (descending ? position >= previous : position <= previous)) return undefined
    previous = position
    seen.add(chapter.id)
  }
  const ordered = chapters.slice()
  if (descending) ordered.reverse()
  if (sort !== undefined) ordered.sort((left: T, right: T): number => compareChapterSort(left, right, sort))
  return ordered
}

/** Undefined target means the full catalog has not been verified yet. */
export function readerChapterNavigation<T extends ReaderChapterDescriptor>(chapters: T[],
  currentId: string | undefined, sourceOrder?: SourceChapterOrder, sort?: ChapterSortPolicy): ReaderChapterNavigation<T> {
  const shared = currentId === undefined ? undefined : singleChapterStream(chapters, sort)
  const picker = shared ?? readerChapterPickerChapters(chapters, sourceOrder, sort)
  const chapterIds = picker.map((chapter: T): string => chapter.id)
  let automatic: string[] | undefined
  if (currentId !== undefined) {
    if (shared === undefined) automatic = continuationChapterIds(chapters, currentId, true, sort)
    else if (chapterIds.includes(currentId)) automatic = chapterIds.slice()
  }
  return { picker, chapterIds, continuationChapterIds: automatic }
}
