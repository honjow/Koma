import type { ChapterSortBasis } from './MangaDetailModels'

export interface ChapterSortPolicy {
  basis: ChapterSortBasis
  locale?: string
}

export interface SortableChapter {
  title: string
  chapterNumber?: number
  dateUpload?: number
}

function sortValue(value: number | undefined, fallback: number): number {
  return value !== undefined && Number.isFinite(value) && value >= 0 ? value : fallback
}

// Reuse only an explicitly selected locale. When it is absent, let the
// system choose the current locale, including after a language change.
let titleLocale: string | undefined
let titleCollator: Intl.Collator | undefined

function compareTitles(left: string, right: string, locale?: string): number {
  if (locale === undefined) return left.localeCompare(right)
  if (titleCollator === undefined || titleLocale !== locale) {
    titleCollator = new Intl.Collator(locale)
    titleLocale = locale
  }
  return titleCollator.compare(left, right)
}

/** Ascending comparison. Callers provide source order for ties and choose
 * whether to reverse the displayed list. Reading always uses this direction. */
export function compareChapterSort(left: SortableChapter, right: SortableChapter, policy: ChapterSortPolicy): number {
  switch (policy.basis) {
    case 'chapter_number':
      return sortValue(left.chapterNumber, -1) - sortValue(right.chapterNumber, -1)
    case 'upload_date':
      return sortValue(left.dateUpload, 0) - sortValue(right.dateUpload, 0)
    case 'name':
      return compareTitles(left.title, right.title, policy.locale)
    default:
      return 0
  }
}
