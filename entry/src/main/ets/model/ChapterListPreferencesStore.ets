import { common } from '@kit.AbilityKit'
import { ChapterSortBasis, ChapterSortDirection } from './MangaDetailModels'
import { BackupRestoreActivity } from './BackupRestoreActivity'
import { ChapterSortPolicy } from './ChapterSortOrder'
import { AppStrings } from '../i18n/AppStrings'
import { chapterListRecords } from './MigratedPreferenceRecords'
import {
  ChapterMetadataFilter, chapterMetadataPending, filterChapterMetadata, ReaderChapterDescriptor, ReaderChapterPolicy,
} from './ReaderChapterSequence'

export enum ChapterReadFilter {
  ALL = 'all', UNREAD = 'unread', READ = 'read', DOWNLOADED = 'downloaded',
}

export interface ChapterListPreferences extends ChapterMetadataFilter {
  sortBasis: ChapterSortBasis
  sortDirection: ChapterSortDirection
  readFilter: ChapterReadFilter
  languageFilter: string
  groupFilter: string
  bookmarkFilter: 'all' | 'bookmarked' | 'unbookmarked'
}

let chapterPreferenceDirectory: string = ''
const pendingPreferences = new Map<string, ChapterListPreferences>()

export function normalizeChapterListPreferences(value?: ChapterListPreferences): ChapterListPreferences {
  const basis = value?.sortBasis
  return {
    sortBasis: basis === ChapterSortBasis.CHAPTER_NUMBER || basis === ChapterSortBasis.UPLOAD_DATE ||
      basis === ChapterSortBasis.NAME ? basis : ChapterSortBasis.SOURCE_ORDER,
    sortDirection: value?.sortDirection === ChapterSortDirection.REVERSE ? ChapterSortDirection.REVERSE : ChapterSortDirection.FORWARD,
    readFilter: value !== undefined && [ChapterReadFilter.ALL, ChapterReadFilter.UNREAD, ChapterReadFilter.READ,
      ChapterReadFilter.DOWNLOADED].includes(value.readFilter) ? value.readFilter : ChapterReadFilter.ALL,
    languageFilter: typeof value?.languageFilter === 'string' ? value.languageFilter : '',
    groupFilter: typeof value?.groupFilter === 'string' ? value.groupFilter : '',
    bookmarkFilter: value?.bookmarkFilter === 'bookmarked' || value?.bookmarkFilter === 'unbookmarked'
      ? value.bookmarkFilter : 'all',
  }
}

function readingPreferencesFor(comicId: string, directory: string = chapterPreferenceDirectory): ChapterListPreferences | undefined {
  // A pending selection already owns the reading projection. Do not query stale rows until its write settles.
  const pending = pendingPreferences.get(comicId)
  if (pending !== undefined) return pending
  try {
    const saved = chapterListRecords.prepared(directory)?.get(comicId)
    return saved === undefined ? undefined : JSON.parse(saved) as ChapterListPreferences
  } catch (error) {
    // Falling back to an unfiltered catalog here can cross editions.
    console.error('[Reader] step=chapter_preferences_read_failed')
    throw error as Error
  }
}

/** Every reader entry and catalog refresh consumes the same saved edition.
 * Keep the full source catalog in storage; this is only a reading projection. */
export function chapterReadingChaptersFor<T extends ReaderChapterDescriptor>(
  comicId: string, chapters: T[], currentId?: string,
): T[] {
  return filterChapterMetadata(chapters, readingPreferencesFor(comicId), currentId)
}

/** Old saved chapters can have ordinals but predate edition/language metadata.
 * Resolve the catalog in the background instead of treating that absence as a
 * confirmed mismatch. The adapter retires pending after that one resolution. */
export function chapterReadingMetadataPendingFor<T extends ReaderChapterDescriptor>(comicId: string, chapter?: T): boolean {
  return chapter !== undefined && chapterMetadataPending(chapter, readingPreferencesFor(comicId))
}

function readingSort(value?: ChapterListPreferences): ChapterSortPolicy | undefined {
  const basis = value?.sortBasis
  if (basis !== ChapterSortBasis.CHAPTER_NUMBER && basis !== ChapterSortBasis.UPLOAD_DATE &&
    basis !== ChapterSortBasis.NAME) return undefined
  return { basis, locale: basis === ChapterSortBasis.NAME ? AppStrings.effectiveLocale() || undefined : undefined }
}

/** History and the shelf reuse the same per-work sort record as the detail page. */
export function chapterReadingSortFor(comicId: string): ChapterSortPolicy | undefined {
  return readingSort(readingPreferencesFor(comicId))
}

// Keep the edition, metadata check and sort on one pending or saved value.
export function chapterReadingPolicyFor(comicId: string): ReaderChapterPolicy {
  const value = readingPreferencesFor(comicId)
  return {
    languageFilter: value?.languageFilter?.trim() ?? '',
    groupFilter: value?.groupFilter?.trim() ?? '',
    sort: readingSort(value),
  }
}

/** View preferences belong to the stable comic ID, never to chapter order or reading progress. */
export class ChapterListPreferencesStore {
  private context: common.Context
  constructor(context: common.Context) { this.context = context }

  async prepare(): Promise<void> {
    await chapterListRecords.prepare(this.context)
    chapterPreferenceDirectory = this.context.filesDir
  }

  /** @throws 章节列表偏好读取或解析失败时交由列表加载流程处理。 */
  load(comicId: string, defaultDirection: ChapterSortDirection = ChapterSortDirection.FORWARD): ChapterListPreferences {
    const saved = readingPreferencesFor(comicId, this.context.filesDir)
    const normalized = normalizeChapterListPreferences(saved)
    // A new work starts newest-first, even when its provider returns oldest-first.
    // Existing records keep their raw-array direction and the component labels it.
    if (saved === undefined) normalized.sortDirection = defaultDirection
    return normalized
  }

  /** @throws 章节列表偏好保存失败时向调用入口传播。 */
  save(comicId: string, value: ChapterListPreferences): Promise<void> {
    if (comicId.length === 0) return Promise.resolve()
    const captured = normalizeChapterListPreferences(value)
    pendingPreferences.set(comicId, captured)
    const run = BackupRestoreActivity.runWrite(async (): Promise<void> => {
      const records = await chapterListRecords.prepare(this.context)
      records.put(comicId, JSON.stringify(captured))
    })
    return run.finally((): void => {
      if (pendingPreferences.get(comicId) === captured) pendingPreferences.delete(comicId)
    })
  }
}
