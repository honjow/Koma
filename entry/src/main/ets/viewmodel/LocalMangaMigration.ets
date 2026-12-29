import { common } from '@kit.AbilityKit'
import { RouterHelper } from '../common/RouterHelper'
import { Comic } from '../model/ComicModels'
import { LibraryStore } from '../model/LibraryStore'
import { LibraryStorePersistenceService } from '../model/LibraryPersistence'
import { ReaderSessionStore } from '../model/ReaderSessionStore'
import { MangaMigrationPreferencesStore } from '../model/MangaMigrationPreferencesStore'
import { canMigrateLibraryComic, MangaMigrationOptions } from '../model/SourceMangaMigration'
import { prepareMangaMigration, commitMangaMigration, inspectPreparedMigration, PreparedReadInspection } from '../model/SourceMangaMigrationService'
import { MihonImportService } from '../model/MihonImportService'
import { mihonPlaceholder, suggestedMihonShelfWorks } from '../model/MihonImportPlanning'
import { SourceManga, SourceMangaList } from '../model/SourceModels'
import { sourceDisplayName } from '../sourceRuntime/SourceRuntimeAppRegistry'
import { SourceRuntimeRegistry, SourceRuntimeRegistryInstalledSourceSummary, sourceRuntimeEntryEnabled } from '../sourceRuntime/SourceRuntimeRegistry'
import { sourceLanguageName } from '../sourceRuntime/SourceLanguagePresentation'
import { resolveSourceLocalizedName } from '../sourceRuntime/SourceLocalizedNames'
import { openSourceWebSession } from '../sourceRuntime/SourceWebSessionNavigation'
import { BrowseViewModel } from './BrowseViewModel'
import { MangaMigrationProvider, MigrationCandidate, MigrationSource, MigrationResult } from './MangaMigrationProvider'

export class LocalMangaMigration implements MangaMigrationProvider {
  readonly preferences: MangaMigrationPreferencesStore
  readonly originals: Comic[] = []
  readonly sources: MigrationSource[] = []
  private readonly context: common.UIAbilityContext
  private readonly registry: SourceRuntimeRegistry
  private readonly library: LibraryStore
  private readonly reader: ReaderSessionStore
  private readonly persistence?: LibraryStorePersistenceService
  readonly libraryChanged: () => void
  private readonly fromMihon: boolean
  private readonly installed = new Map<string, SourceRuntimeRegistryInstalledSourceSummary>()
  private readonly searcher: BrowseViewModel

  constructor(context: common.UIAbilityContext, ids: string[], fromMihon: boolean, registry: SourceRuntimeRegistry,
    library: LibraryStore, reader: ReaderSessionStore, libraryChanged: () => void,
    persistence?: LibraryStorePersistenceService) {
    this.libraryChanged = libraryChanged
    this.context = context
    this.fromMihon = fromMihon
    this.registry = registry
    this.library = library
    this.reader = reader
    this.persistence = persistence
    this.searcher = new BrowseViewModel(registry)
    this.preferences = new MangaMigrationPreferencesStore(context)
    for (const id of ids) {
      let comic = library.getComic(id)
      if (!comic && fromMihon) {
        const original = library.readMihonImport(id)
        if (original) comic = mihonPlaceholder(original)
      }
      if (comic && canMigrateLibraryComic(comic)) this.originals.push(comic)
    }
    for (const source of registry.listInstalledSourceSummaries()) {
      if (!source.enabled || !source.capabilities.includes('search')) continue
      this.installed.set(source.sourceId, source)
      this.sources.push({ sourceId: source.sourceId, displayName: source.displayName, icon: source.icon,
        language: sourceLanguageName(source.language), languageCode: source.language,
        label: (locale: string): string =>
          resolveSourceLocalizedName(source.displayName, source.localizedNames, locale, source.presentation) })
    }
  }

  sourceId(comic: Comic): string { return comic.sourceRuntimeId ?? '' }

  sourceName(id: string, fallback: string): string {
    const entry = this.registry.lookup(id).entry
    const name = entry?.enabled && entry.sourceId === id ? entry.manifestName : undefined
    return sourceDisplayName(id, name ?? (fallback.trim() || id))
  }

  canVerify(id: string): boolean {
    return (this.registry.lookup(id).entry?.webSessionOrigins?.length ?? 0) > 0
  }

  verify(id: string, done: () => void): void {
    openSourceWebSession(id, this.sourceName(id, ''), done)
  }

  preview(manga: SourceManga): void {
    RouterHelper.pushMangaDetail({ mangaId: manga.id, sourceId: manga.sourceId, initialManga: manga })
  }

  shelfMatches(comic: Comic): Comic[] {
    if (!this.fromMihon) return []
    const record = this.library.getMihonImportWork(comic.id)
    if (!record) return []
    return suggestedMihonShelfWorks(record.work, this.library.listComicSummaries(false)).filter((candidate: Comic): boolean =>
      sourceRuntimeEntryEnabled(this.registry.lookup(candidate.sourceRuntimeId ?? '').entry))
  }

  private cachedMihonTarget(manga: SourceManga): Comic | undefined {
    if (!this.fromMihon || !sourceRuntimeEntryEnabled(this.registry.lookup(manga.sourceId).entry)) return undefined
    const candidate = this.library.listComicSummaries(false).find((comic: Comic): boolean =>
      comic.sourceRuntimeId === manga.sourceId && comic.remoteResourceId === manga.id &&
      this.library.listComicChapterIds(comic.id).length > 0)
    return candidate === undefined ? undefined : this.library.getComic(candidate.id)
  }

  /** @throws 搜索期间被停用的来源交给当前行重试。 */
  async search(id: string, query: string, current: () => boolean): Promise<SourceMangaList> {
    const source = this.installed.get(id)
    if (!source) throw new Error('migration_source_changed')
    return this.searcher.searchSource(source, query, 1, '', current)
  }

  /** @throws 在原有提交入口再次核对已安装书源、阅读与目标书架。 */
  async prepare(comic: Comic, manga: SourceManga, current: () => boolean): Promise<MigrationCandidate> {
    const cached = this.cachedMihonTarget(manga)
    const prepared = cached ? undefined : await prepareMangaMigration(this.registry, manga, current)
    return { comic: cached ?? prepared!.comic,
      inspectReadPlan: !this.fromMihon && prepared ? (): PreparedReadInspection =>
        inspectPreparedMigration(this.context, this.library, this.reader, comic.id, prepared) : undefined,
      commit: async (options: MangaMigrationOptions, active: () => boolean, approvedChapterMappings?: Map<string, string>): Promise<MigrationResult> => {
        if (!active() || !this.persistence) throw new Error('migration_save_failed')
        if (this.fromMihon) {
          const selection = prepared?.comic ?? this.cachedMihonTarget(manga)?.id
          if (selection === undefined || (cached && selection !== cached.id)) throw new Error('migration_source_changed')
          const result = await new MihonImportService(this.context, this.library).link(comic.id, selection)
          return { targetComicId: result.targetComicId, unmatchedReadCount: result.unmatchedChapters }
        }
        if (!prepared) throw new Error('migration_source_changed')
        return commitMangaMigration(this.context, this.registry, this.library, this.persistence, this.reader,
          comic.id, prepared, options, approvedChapterMappings)
      } }
  }
}
