import { ReaderPreferencesStore } from './ReaderPreferencesStore'
import { common } from '@kit.AbilityKit'
import { Comic, Chapter, sameComicIdentity, copyComicPersonalFields, copyComicUpdateSchedule } from './ComicModels'
import { LibraryStore } from './LibraryStore'
import { LibraryStorePersistenceService, upsertComicAndPersistLibraryStore,
  removeComicRecordAndPersistLibraryStore } from './LibraryPersistence'
import { ReaderSessionStore } from './ReaderSessionStore'
import { TrackerPreferencesStore } from './TrackerModels'
import { BackupRestoreActivity } from './BackupRestoreActivity'
import { MangaDetail, MangaChapterItem } from './MangaDetailModels'
import { SourceManga } from './SourceModels'
import { comicWithCompleteSourceCatalog } from './SourceLibraryComic'
import { resolveSourceChapterList } from './SourceChapterListResolver'
import { fetchSourceMangaDetail } from './SourceMangaDetailRequest'
import { reconcileSourceChapterIdentity } from './SourceChapterIdentity'
import { protectedSourceChapterIds } from './SourceChapterIdentityGuard'
import { ensureKomaContentStorageBase, komaContentStorageBase, komaRuntimeStorageKey } from './KomaContentStorage'
import { mergeSourceChapters } from './LibraryUpdateService'
import { canMigrateLibraryComic, MangaMigrationOptions, migrationCategoryIds,
  inspectMangaMigrationReadPlan, MangaMigrationReadInspection, planMangaMigrationReadState } from './SourceMangaMigration'
import { SourceRuntimeRegistry, SourceRuntimeRegistryEntry, sourceRuntimeEntryEnabled } from '../sourceRuntime/SourceRuntimeRegistry'
import { appSourceSettingsStore, SourceSettingsRecord } from '../sourceRuntime/SourceSettingsStore'
import { sourceSettingsFingerprint } from '../sourceRuntime/SourceSettingsIdentity'
import { SourceMangaDetailSnapshot, sourceMangaDetailSnapshotCache } from './SourceMangaDetailSnapshotCache'

export interface PreparedMangaMigration {
  manga: SourceManga
  detail: MangaDetail
  chapters: MangaChapterItem[]
  comic: Comic
  entry: SourceRuntimeRegistryEntry
  settingsRevision: string
}

export function mangaMigrationComicFromCatalog(sourceId: string, mangaId: string,
  snapshot: SourceMangaDetailSnapshot, settingsFingerprint: string): Comic {
  return comicWithCompleteSourceCatalog(sourceId, mangaId, snapshot.detail, snapshot.chapters,
    snapshot.excludedChapterIds, settingsFingerprint)
}

function preparedMigrationFromSnapshot(
  manga: SourceManga, entry: SourceRuntimeRegistryEntry, settingsRevision: string,
  settings: SourceSettingsRecord, snapshot: SourceMangaDetailSnapshot,
): PreparedMangaMigration {
  const detail = snapshot.detail
  detail.chapterCount = snapshot.chapters.length
  const comic = mangaMigrationComicFromCatalog(manga.sourceId, manga.id, snapshot, sourceSettingsFingerprint(settings))
  return { manga, detail, chapters: snapshot.chapters, comic, entry, settingsRevision }
}

/** @throws 作品详情或章节准备失败时向迁移流程传播。 */
export async function prepareMangaMigration(
  registry: SourceRuntimeRegistry, manga: SourceManga, isCurrent: () => boolean,
): Promise<PreparedMangaMigration> {
  const entry = registry.lookup(manga.sourceId).entry
  if (!sourceRuntimeEntryEnabled(entry) || entry === undefined) throw new Error('migration_source_changed')
  const settingsRevision = appSourceSettingsStore.revisionForSource(manga.sourceId)
  const current = (): boolean => isCurrent() && registry.lookup(manga.sourceId).entry === entry &&
    settingsRevision === appSourceSettingsStore.revisionForSource(manga.sourceId)
  const settings = appSourceSettingsStore.loadForSource(manga.sourceId)
  const settingsFingerprint = sourceSettingsFingerprint(settings)
  if (!current()) throw new Error('migration_source_changed')
  // Detail previews and migration share this process cache. Its reader already
  // enforces entry, settings and route identity; only complete catalogs qualify.
  // The existing commit guard still checks the entry and settings again.
  const cached = sourceMangaDetailSnapshotCache.read(entry, manga.sourceId, manga.id, manga.url, settingsFingerprint)
  if (cached?.chaptersResolved && cached.chapters.length > 0) {
    return preparedMigrationFromSnapshot(manga, entry, settingsRevision, settings, cached)
  }
  const response = await fetchSourceMangaDetail(entry, manga.id, manga.url, settings, 'migration')
  if (!current()) throw new Error('migration_source_changed')
  const detail = response.detail
  detail.id = manga.id
  detail.sourceId = manga.sourceId
  detail.title = detail.title.trim().length > 0 ? detail.title : manga.title
  detail.url = detail.url ?? manga.url
  detail.coverUrl = detail.coverUrl ?? manga.coverUrl
  detail.sourceName = entry.manifestName
  const catalog = await resolveSourceChapterList(entry, manga.id, detail.url, current, response.chapterContext)
  if (!current()) throw new Error('migration_source_changed')
  if (!catalog.resolved || catalog.chapters.length === 0) throw new Error('migration_catalog_unavailable')
  const snapshot: SourceMangaDetailSnapshot = { detail, chapters: catalog.chapters,
    chaptersResolved: true, excludedChapterIds: catalog.excludedChapterIds }
  const prepared = preparedMigrationFromSnapshot(manga, entry, settingsRevision, settings, snapshot)
  sourceMangaDetailSnapshotCache.write(entry, manga.sourceId, manga.id, snapshot, settingsRevision, settingsFingerprint)
  return prepared
}

export interface MangaMigrationCommitResult {
  targetComicId: string
  unmatchedReadCount: number
}

// Reconcile retained chapter IDs identically for preview and commit. Never trust a preview as a write plan.
function migrationTarget(context: common.UIAbilityContext, reader: ReaderSessionStore, source: Comic,
  existing: Comic | undefined, prepared: PreparedMangaMigration, storageBase: string): Comic {
  const target = JSON.parse(JSON.stringify(prepared.comic)) as Comic
  if (existing !== undefined) {
    const policy = prepared.entry.websitePolicy?.chapterIdentity
    const identity = reconcileSourceChapterIdentity(existing, prepared.manga.id, prepared.chapters,
      () => protectedSourceChapterIds(existing, storageBase, reader, policy, komaRuntimeStorageKey(context)), policy)
    const retained = JSON.parse(JSON.stringify(existing)) as Comic
    retained.chapters = identity.storedChapters
    target.id = existing.id
    target.createdAt = existing.createdAt
    target.preferredDirection = existing.preferredDirection
    target.chapters = mergeSourceChapters(retained, identity.chapters, Date.now())
    target.categoryIds = existing.categoryIds
  } else {
    target.createdAt = source.createdAt
    target.preferredDirection = source.preferredDirection
  }
  if (source.id === target.id) throw new Error('migration_same_manga')
  return target
}

export interface PreparedReadInspection {
  target: Comic
  inspection: MangaMigrationReadInspection
}

export function inspectPreparedMigration(context: common.UIAbilityContext, library: LibraryStore,
  reader: ReaderSessionStore, sourceComicId: string, prepared: PreparedMangaMigration): PreparedReadInspection {
  const source = library.getComic(sourceComicId)
  if (!source || !canMigrateLibraryComic(source)) throw new Error('migration_source_changed')
  const existing = library.findBySourceManga(prepared.manga.sourceId, prepared.manga.id)
  const target = migrationTarget(context, reader, source, existing, prepared, komaContentStorageBase(context))
  const inspection = inspectMangaMigrationReadPlan(source, target, reader.listChapterStates(source.id),
    reader.getProgress(source.id), reader.getProgress(target.id))
  return { target: target, inspection: inspection }
}

/** Destination data is persisted before the old shelf record can be removed.
 * Failures leave the original comic/history/downloads intact; a retry merges the destination.
 * This does not rename/copy cached images, transfer source credentials or write remote trackers.
 */
export async function commitMangaMigration(
  context: common.UIAbilityContext, registry: SourceRuntimeRegistry, library: LibraryStore,
  persistence: LibraryStorePersistenceService, reader: ReaderSessionStore, sourceComicId: string,
  prepared: PreparedMangaMigration, options: MangaMigrationOptions, approvedChapterMappings?: Map<string, string>,
): Promise<MangaMigrationCommitResult> {
  const approved = approvedChapterMappings ? new Map<string, string>(approvedChapterMappings) : undefined
  return BackupRestoreActivity.runWrite(async (): Promise<MangaMigrationCommitResult> => {
    const source = library.getComic(sourceComicId)
    if (!canMigrateLibraryComic(source) || source === undefined) throw new Error('migration_source_changed')
    if (registry.lookup(prepared.entry.sourceId).entry !== prepared.entry ||
      !sourceRuntimeEntryEnabled(prepared.entry) ||
      prepared.settingsRevision !== appSourceSettingsStore.revisionForSource(prepared.entry.sourceId)) {
      throw new Error('migration_source_changed')
    }
    const existing = library.findBySourceManga(prepared.manga.sourceId, prepared.manga.id)
    const storageBase = await ensureKomaContentStorageBase(context)
    const target = migrationTarget(context, reader, source, existing, prepared, storageBase)
    target.categoryIds = migrationCategoryIds(source, target, options.categories)
    // Preserve destination user choices; fill only missing personal data from the original.
    const targetSourceCover = target.coverUri
    copyComicPersonalFields(existing ?? source, target)
    // The target's release history belongs to its source; never carry an old source's due date across.
    if (existing !== undefined) copyComicUpdateSchedule(existing, target)
    // The new source owns its base cover, including the undo target of a
    // retained custom cover. Never carry the old source's undo URI across.
    if (target.customCoverUri) target.sourceCoverUri = targetSourceCover
    if (!target.personalNotes) target.personalNotes = source.personalNotes
    if (!target.customCoverUri && source.customCoverUri) {
      target.sourceCoverUri = target.coverUri
      target.customCoverUri = source.customCoverUri
      target.coverUri = source.customCoverUri
      target.enhancedCoverUri = source.enhancedCoverUri
      target.enhancedCoverModel = source.enhancedCoverModel
    }
    target.chapterCount = target.chapters.length
    target.pageCount = target.chapters.reduce((sum: number, chapter: Chapter): number => sum + chapter.pageCount, 0)
    const plan = planMangaMigrationReadState(source, target,
      reader.listChapterStates(source.id).concat(reader.listChapterStates(target.id)),
      reader.getProgress(source.id), reader.getProgress(target.id), approved)
    upsertComicAndPersistLibraryStore(library, persistence, target)
    if (options.readProgress && !reader.commitMigrationReadPlan(plan)) throw new Error('migration_save_failed')
    await new TrackerPreferencesStore(context).copyComicMappings(source.id, target.id)
    // Keep the old book's choice until its shelf record is actually removed;
    // a failed later write must leave the original book readable as before.
    await new ReaderPreferencesStore(context).copyBannerOverride(source.id, target.id, false)
    const current = library.getComic(source.id)
    if (current === undefined || !sameComicIdentity(source, current)) throw new Error('migration_source_changed')
    if (!options.copy) {
      const progress = reader.getProgress(source.id)
      if (progress !== undefined) {
        reader.saveSourceHistory({ comicId: source.id, sourceId: source.sourceRuntimeId as string,
          mangaId: source.remoteResourceId as string, mangaUrl: source.sourcePath, title: source.title,
          coverUri: source.coverUri, chapterId: progress.chapterId,
          chapterTitle: source.chapters.find((chapter: Chapter): boolean => chapter.id === progress.chapterId)?.title })
        if (!reader.flush()) throw new Error('migration_save_failed')
      }
      removeComicRecordAndPersistLibraryStore(library, persistence, source.id, target)
      await new ReaderPreferencesStore(context).copyBannerOverride(source.id, '', true)
    }
    return { targetComicId: target.id, unmatchedReadCount: options.readProgress ? plan.unmatchedReadCount : 0 }
  })
}
