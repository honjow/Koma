import type { PreparedReadInspection } from '../model/SourceMangaMigrationService'
import type { MangaGridCoverOptions } from '../components/MangaGridItem'
import type { SourceIdentityIconState } from '../components/ui/ConciseListRow'
import type { Comic } from '../model/ComicModels'
import type { CrossSearchSection } from '../model/CrossSearchService'
import type { MangaMigrationPreferencesStore } from '../model/MangaMigrationPreferencesStore'
import type { MangaMigrationOptions } from '../model/SourceMangaMigration'
import type { SourceManga, SourceMangaList } from '../model/SourceModels'
import type { BrowseViewModel } from './BrowseViewModel'

// A route keeps one provider, including its account and preference scope.
// Pages own matching, choices, retries and navigation timing. Only a prepared
// destination knows how to write to the library that produced it.
export interface MigrationSource {
  sourceId: string
  displayName: string
  label: (locale: string) => string
  language: string
  languageCode?: string
  adult?: boolean
  icon?: string
  artwork?: SourceIdentityIconState
  loadIcon?: () => void
}

export interface MigrationResult {
  targetComicId?: string
  unmatchedReadCount: number
}

export interface MigrationCandidate {
  comic: Comic
  original?: Comic
  inspectReadPlan?: () => PreparedReadInspection
  commit: (options: MangaMigrationOptions, current: () => boolean, approvedChapterMappings?: Map<string, string>) => Promise<MigrationResult>
}

// Optional catalogues supply only the search data. Global search, local
// extension challenges and private-library title matching remain independent.
export interface MigrationCatalog {
  pending: (id: string) => CrossSearchSection
  resolve: (id: string, query: string, current: () => boolean) => Promise<CrossSearchSection>
  continuation: (section: CrossSearchSection) => string | undefined
  openResults: (id: string, query: string, select: (manga: SourceManga) => void) => void
  preview: (manga: SourceManga) => void
}

export interface SourceSelectionFeed {
  shelved: Set<string>
  hasFilters: () => boolean
  resetFilters: (query: string) => void
  presentation: BrowseViewModel
  attachSearch: (query: string) => void
  editing: () => void
  search: (query: string) => void
  retry: () => void
  load: (more: boolean) => Promise<void>
  dispose: () => void
  cover: (manga: SourceManga) => MangaGridCoverOptions
}

export interface SourceSelectionFilterContext {
  feed: SourceSelectionFeed
  query: string
  close: () => void
}

export interface MangaMigrationProvider {
  preferences: MangaMigrationPreferencesStore
  originals: Comic[]
  sources: MigrationSource[]
  loadSources?: () => Promise<MigrationSource[]>
  catalog?: MigrationCatalog
  sourceName: (id: string, fallback: string) => string
  sourceId: (comic: Comic) => string
  search: (sourceId: string, query: string, current: () => boolean) => Promise<SourceMangaList>
  prepare: (comic: Comic, manga: SourceManga, current: () => boolean) => Promise<MigrationCandidate>
  preview: (manga: SourceManga) => void
  cover?: (manga: SourceManga) => MangaGridCoverOptions
  shelfMatches?: (comic: Comic) => Comic[]
  canVerify?: (id: string) => boolean
  verify?: (id: string, done: () => void) => void
  failure?: (error: Error) => string | undefined
  // Only a pre-write progress conflict can be cleared by changing this option.
  canRetryWithoutProgress?: (error: Error) => boolean
  // Each depends on the write contract, never on the search catalogue.
  distinctDestinations?: boolean
  retrySelectedTarget?: boolean
  confirmationScope?: () => string
  unmatchedNotice?: (count: number) => string
  libraryChanged?: () => void
  completed?: (id: string) => void
}
