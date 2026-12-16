import {
  Chapter,
  ChapterId,
  Comic,
  comicDisplayCover,
  ComicCoverInfo,
  ComicId,
  ComicSourceKind,
  LIBRARY_CATEGORY_FAVORITE_ID,
  LIBRARY_CATEGORY_READ_LATER_ID,
  Page,
  ReadingDirection,
  ReadingProgress,
  normalizeCategoryIds,
  normalizeSortKey,
} from './ComicModels'
import { InMemoryLibraryStore, LibraryStore } from './LibraryStore'
import { ReaderSessionConfig, ReaderSessionStore } from './ReaderSessionStore'
import { AppStrings } from '../i18n/AppStrings'

export interface MockLibraryComic {
  id: ComicId
  title: string
  subtitle: string
  chapterTitle: string
  fallbackProgressText: string
  coverColor: string
  accentColor: string
  chapterCount?: number
  pageCount?: number
  readerSession?: ReaderSessionConfig
}

export interface LibraryComicCardViewModel extends ComicCoverInfo {
  pageCount: number
  categoryLabels: string[]
}

export interface ContinueReadingCardViewModel {
  title: string
  detail: string
  progress: number
  color: string
  comicId: ComicId
  coverUri?: string
  sourceRuntimeId?: string
  sourceImageId?: string
  sourceMangaUrl?: string
  sourceKind?: ComicSourceKind
  remoteServerId?: string
}

// A revision can belong to a different work. Do not restart the visible
// cover, or defer other foreground tasks, when the card has not changed.
export function sameContinueReadingCard(a: ContinueReadingCardViewModel, b: ContinueReadingCardViewModel): boolean {
  return a === b || a.comicId === b.comicId && a.title === b.title && a.detail === b.detail &&
    a.progress === b.progress && a.color === b.color && a.coverUri === b.coverUri &&
    a.sourceRuntimeId === b.sourceRuntimeId && a.sourceImageId === b.sourceImageId &&
    a.sourceMangaUrl === b.sourceMangaUrl && a.sourceKind === b.sourceKind && a.remoteServerId === b.remoteServerId
}

export interface LibraryViewModel {
  comics: LibraryComicCardViewModel[]
  continueReading: ContinueReadingCardViewModel
}

export interface LibraryComicPresentation {
  subtitle?: string
  chapterTitle?: string
  fallbackProgressText: string
  coverColor: string
  accentColor: string
}

export type LibraryPresentationByComicId = Map<ComicId, LibraryComicPresentation>

export const MOCK_LIBRARY_READER_SESSION: ReaderSessionConfig = {
  comicId: 'local-01',
  chapterId: 'chapter-8',
  chapterIds: ['chapter-8'],
  totalPages: 5,
  pageUris: [
    'mock://local-01/001.jpg',
    'mock://local-01/002.jpg',
    'mock://local-01/003.jpg',
    'mock://local-01/004.jpg',
    'mock://local-01/005.jpg',
  ],
  pageIds: [
    'chapter-8-page-1',
    'chapter-8-page-2',
    'chapter-8-page-3',
    'chapter-8-page-4',
    'chapter-8-page-5',
  ],
  pageWidths: [],
  pageHeights: [],
}

export const MOCK_LIBRARY_COMICS: MockLibraryComic[] = [
  {
    id: 'local-01',
    title: 'Rain After Town',
    subtitle: 'Local ZIP - 12 chapters',
    chapterTitle: 'Chapter 8',
    fallbackProgressText: 'Chapter 8',
    coverColor: '#16745F',
    accentColor: '#2FAE84',
    readerSession: MOCK_LIBRARY_READER_SESSION,
  },
  {
    id: 'local-02',
    title: 'North Window Shorts',
    subtitle: 'Image folder - 6 chapters',
    chapterTitle: 'Chapter 1',
    fallbackProgressText: 'Unread',
    coverColor: '#344E7A',
    accentColor: '#6E92CE',
  },
  {
    id: 'local-03',
    title: 'Seaside Slow Train',
    subtitle: 'CBZ - 4 chapters',
    chapterTitle: 'Chapter 2',
    fallbackProgressText: '42%',
    coverColor: '#8A6240',
    accentColor: '#D39A62',
  },
  {
    id: 'local-04',
    title: 'Three PM Notes',
    subtitle: 'Local ZIP - 18 chapters',
    chapterTitle: 'Chapter 3',
    fallbackProgressText: 'Chapter 3',
    coverColor: '#7A405D',
    accentColor: '#C46B92',
  },
  {
    id: 'local-05',
    title: 'Old Bookshop Tour',
    subtitle: 'Image folder - 9 chapters',
    chapterTitle: 'Chapter 1',
    fallbackProgressText: 'Newly added',
    coverColor: '#51624D',
    accentColor: '#89A57D',
  },
  {
    id: 'local-06',
    title: 'Galaxy Notes',
    subtitle: 'CBZ - 21 chapters',
    chapterTitle: 'Chapter 15',
    fallbackProgressText: 'Chapter 15',
    coverColor: '#4C4A70',
    accentColor: '#928FD2',
  },
]

const FALLBACK_COVER_COLORS: string[] = [
  '#16745F',
  '#344E7A',
  '#7A405D',
  '#51624D',
  '#4C4A70',
  '#8A6240',
]

const FALLBACK_ACCENT_COLORS: string[] = [
  '#2FAE84',
  '#6E92CE',
  '#C46B92',
  '#89A57D',
  '#928FD2',
  '#D39A62',
]

function hashComicId(comicId: ComicId): number {
  let hash = 2166136261
  for (let index = 0; index < comicId.length; index += 1) {
    hash = (hash ^ comicId.charCodeAt(index)) >>> 0
    hash = Math.imul(hash, 16777619) >>> 0
  }
  return hash
}

function createMockPages(comic: MockLibraryComic, chapterId: string, pageCount: number): Page[] {
  const pages: Page[] = []
  for (let index = 0; index < pageCount; index += 1) {
    const pageNumber = index + 1
    const fileName = `${pageNumber.toString().padStart(3, '0')}.jpg`
    pages.push({
      id: `${chapterId}-page-${pageNumber}`,
      comicId: comic.id,
      chapterId,
      index,
      fileName,
      uri: `mock://${comic.id}/${fileName}`,
      sortKey: normalizeSortKey(fileName),
    })
  }
  return pages
}

export function createMockComic(comic: MockLibraryComic, now: number = 1): Comic {
  const chapterId = comic.readerSession === undefined ? `${comic.id}-chapter-1` : comic.readerSession.chapterId
  const pageCount = comic.pageCount === undefined ? (comic.readerSession === undefined ? 1 : comic.readerSession.totalPages) : comic.pageCount
  const pages = createMockPages(comic, chapterId, pageCount)
  const chapter: Chapter = {
    id: chapterId,
    comicId: comic.id,
    title: comic.chapterTitle,
    index: 0,
    sourcePath: `mock://${comic.id}`,
    sortKey: normalizeSortKey(comic.chapterTitle),
    pages,
    pageCount,
    createdAt: now,
    updatedAt: now,
  }
  return {
    id: comic.id,
    title: comic.title,
    subtitle: comic.subtitle,
    sourceKind: ComicSourceKind.LOCAL_ARCHIVE,
    sourcePath: `mock://${comic.id}`,
    coverUri: pages.length === 0 ? undefined : pages[0].uri,
    sortTitle: normalizeSortKey(comic.title),
    preferredDirection: ReadingDirection.RIGHT_TO_LEFT,
    chapters: [chapter],
    chapterCount: comic.chapterCount === undefined ? 1 : comic.chapterCount,
    pageCount,
    createdAt: now,
    updatedAt: now,
    lastImportedAt: now,
  }
}

export function createMockLibraryPresentationMap(seed: MockLibraryComic[] = MOCK_LIBRARY_COMICS): LibraryPresentationByComicId {
  const presentationByComicId: LibraryPresentationByComicId = new Map<ComicId, LibraryComicPresentation>()
  seed.forEach((comic: MockLibraryComic) => {
    presentationByComicId.set(comic.id, {
      subtitle: comic.subtitle,
      chapterTitle: comic.chapterTitle,
      fallbackProgressText: comic.fallbackProgressText,
      coverColor: comic.coverColor,
      accentColor: comic.accentColor,
    })
  })
  return presentationByComicId
}

// Empty by default — production ships with no demo rows.
// Pass MOCK_LIBRARY_COMICS explicitly when seeding mock data for tests / dev fixtures.
export function createSeededLibraryStore(seed: MockLibraryComic[] = []): LibraryStore {
  const store = new InMemoryLibraryStore()
  seed.forEach((comic: MockLibraryComic, index: number) => {
    store.upsertComic(createMockComic(comic, index + 1))
  })
  return store
}

export function progressPercent(progress?: ReadingProgress): number {
  if (progress === undefined) {
    return 0
  }
  return Math.round(progress.progressRatio * 100)
}

export function formatLibraryProgressText(comic: MockLibraryComic, progress?: ReadingProgress): string {
  if (progress === undefined) {
    return comic.fallbackProgressText
  }
  if (progress.completed) {
    return AppStrings.get('library_progress_finished')
  }
  return `${progressPercent(progress)}%`
}

export function formatContinueReadingDetail(comic: MockLibraryComic, progress?: ReadingProgress): string {
  if (progress === undefined) {
    return AppStrings.get('library_progress_continue_chapter').replace('%s', comic.chapterTitle)
  }
  return AppStrings.get('library_progress_continue_page')
    .replace('%s', `${progress.pageIndex + 1}`)
    .replace('%s', `${progressPercent(progress)}`)
    .replace('%s', comic.chapterTitle)
}

export function formatLibraryChapterCount(chapterCount: number): string {
  // A synchronized work can arrive before its chapter catalog.
  if (chapterCount <= 0) return ''
  return AppStrings.format(chapterCount === 1 ?
    'library_source_subtitle_chapter' : 'library_source_subtitle_chapters', chapterCount)
}

function createFallbackPresentation(comic: Comic): LibraryComicPresentation {
  const colorIndex = hashComicId(comic.id) % FALLBACK_COVER_COLORS.length
  return {
    subtitle: formatLibraryChapterCount(comic.chapterCount),
    chapterTitle: comic.chapters.length === 0 ? comic.title : comic.chapters[0].title,
    fallbackProgressText: AppStrings.get('library_progress_unread'),
    coverColor: FALLBACK_COVER_COLORS[colorIndex],
    accentColor: FALLBACK_ACCENT_COLORS[colorIndex],
  }
}

function getProgressChapterTitle(comic: Comic, presentation: LibraryComicPresentation, progress?: ReadingProgress): string {
  if (progress !== undefined) {
    const chapter = comic.chapters.find((item: Chapter) => item.id === progress.chapterId)
    if (chapter !== undefined) {
      return chapter.title
    }
  }
  if (presentation.chapterTitle !== undefined) {
    return presentation.chapterTitle
  }
  return comic.chapters.length === 0 ? comic.title : comic.chapters[0].title
}

function isTechnicalChapterTitle(chapterTitle: string): boolean {
  const trimmed = chapterTitle.trim()
  if (trimmed.length === 0) {
    return true
  }
  if (trimmed.startsWith('ch:')) {
    return true
  }
  return trimmed.length >= 32 && trimmed.includes('-')
}

function formatCategoryLabels(categoryIds?: string[]): string[] {
  const labels: string[] = []
  normalizeCategoryIds(categoryIds).forEach((categoryId: string) => {
    if (categoryId === LIBRARY_CATEGORY_FAVORITE_ID) {
      labels.push(AppStrings.get('library_category_favorite'))
    } else if (categoryId === LIBRARY_CATEGORY_READ_LATER_ID) {
      labels.push(AppStrings.get('library_category_read_later'))
    }
  })
  return labels
}

function formatContinueDetail(chapterTitle: string, progress?: ReadingProgress): string {
  if (progress === undefined) {
    return isTechnicalChapterTitle(chapterTitle) ?
      AppStrings.get('library_progress_continue_generic') :
      AppStrings.get('library_progress_continue_chapter').replace('%s', chapterTitle)
  }
  if (isTechnicalChapterTitle(chapterTitle)) {
    return AppStrings.get('library_progress_continue_page_only')
      .replace('%s', `${progress.pageIndex + 1}`)
      .replace('%s', `${progressPercent(progress)}`)
  }
  return AppStrings.get('library_progress_continue_page')
    .replace('%s', `${progress.pageIndex + 1}`)
    .replace('%s', `${progressPercent(progress)}`)
    .replace('%s', chapterTitle)
}

export function createLibraryComicCards(
  comics: Comic[],
  sessionStore?: ReaderSessionStore,
  presentationByComicId: LibraryPresentationByComicId = new Map<ComicId, LibraryComicPresentation>()
): LibraryComicCardViewModel[] {
  return comics.map((comic: Comic): LibraryComicCardViewModel => createLibraryComicCard(comic,
    presentationByComicId.get(comic.id), formatCategoryLabels(comic.categoryIds), sessionStore?.unreadChapterCount(comic)))
}

export function createLibraryComicCard(comic: Comic, customPresentation: LibraryComicPresentation | undefined,
  categoryLabels: string[], unreadChapterCount?: number): LibraryComicCardViewModel {
  const presentation = customPresentation ?? createFallbackPresentation(comic)
  return {
    id: comic.id,
    title: comic.title,
    subtitle: formatLibraryChapterCount(comic.chapterCount),
    unreadChapterCount,
    coverColor: presentation.coverColor,
    accentColor: presentation.accentColor,
    pageCount: comic.pageCount,
    coverUri: comicDisplayCover(comic),
    sourceRuntimeId: comic.sourceRuntimeId,
    sourceMangaUrl: comic.sourcePath,
    sourceImageId: comic.remoteResourceId ?? comic.id,
    sourceKind: comic.sourceKind,
    remoteServerId: comic.remoteServerId,
    categoryLabels,
  }
}

export function createLibraryContinueReadingCard(
  comics: Comic[],
  sessionStore?: ReaderSessionStore,
  presentationByComicId: LibraryPresentationByComicId = new Map<ComicId, LibraryComicPresentation>(),
  progressByComicId?: Map<ComicId, ReadingProgress>,
  chapterTitleFor?: (comicId: ComicId, chapterId?: ChapterId) => string | undefined,
): ContinueReadingCardViewModel {
  let continueComicIndex: number = -1
  let continueProgress: ReadingProgress | undefined = undefined
  for (let index = 0; index < comics.length; index += 1) {
    const comic = comics[index]
    const progress = progressByComicId === undefined ? sessionStore?.getComicProgress(comic) : progressByComicId.get(comic.id)
    if (progress !== undefined && (continueProgress === undefined || progress.updatedAt > continueProgress.updatedAt)) {
      continueComicIndex = index
      continueProgress = progress
    }
  }

  if (continueComicIndex < 0) {
    return {
      comicId: '',
      title: '',
      detail: '',
      progress: 0,
      color: '#16745F',
    }
  }

  const continueComic: Comic = comics[continueComicIndex]
  const continuePresentation = presentationByComicId.get(continueComic.id) ?? createFallbackPresentation(continueComic)
  const chapterTitle = chapterTitleFor === undefined ? getProgressChapterTitle(continueComic, continuePresentation, continueProgress) :
    (continueProgress === undefined ? undefined : chapterTitleFor(continueComic.id, continueProgress.chapterId)) ??
    continuePresentation.chapterTitle ?? chapterTitleFor(continueComic.id) ?? continueComic.title
  return {
    title: continueComic.title,
    detail: formatContinueDetail(chapterTitle, continueComic.sourceKind === ComicSourceKind.SUWAYOMI_REMOTE &&
      continueProgress?.totalPages === 0 ? undefined : continueProgress),
    progress: continueProgress === undefined ? 0 : progressPercent(continueProgress),
    color: continuePresentation.coverColor,
    comicId: continueComic.id,
    coverUri: comicDisplayCover(continueComic),
    sourceRuntimeId: continueComic.sourceRuntimeId,
    sourceMangaUrl: continueComic.sourcePath,
    sourceImageId: continueComic.remoteResourceId ?? continueComic.id,
    sourceKind: continueComic.sourceKind,
    remoteServerId: continueComic.remoteServerId,
  }
}

export function createLibraryViewModelFromComics(
  comics: Comic[],
  sessionStore?: ReaderSessionStore,
  presentationByComicId: LibraryPresentationByComicId = new Map<ComicId, LibraryComicPresentation>()
): LibraryViewModel {
  return {
    comics: createLibraryComicCards(comics, sessionStore, presentationByComicId),
    continueReading: createLibraryContinueReadingCard(comics, sessionStore, presentationByComicId),
  }
}

export function createLibraryViewModelFromStores(
  libraryStore: LibraryStore,
  sessionStore?: ReaderSessionStore,
  presentationByComicId: LibraryPresentationByComicId = new Map<ComicId, LibraryComicPresentation>()
): LibraryViewModel {
  return createLibraryViewModelFromComics(libraryStore.listComicSummaries(), sessionStore, presentationByComicId)
}

export function createLibraryViewModel(sessionStore?: ReaderSessionStore): LibraryViewModel {
  return createLibraryViewModelFromStores(
    createSeededLibraryStore(),
    sessionStore,
    createMockLibraryPresentationMap()
  )
}
