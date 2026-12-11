import { common } from '@kit.AbilityKit'
import type { relationalStore } from '@kit.ArkData'
import { taskpool } from '@kit.ArkTS'
import { hiTraceMeter } from '@kit.PerformanceAnalysisKit'
import { AppStrings } from '../i18n/AppStrings'
import { signalDeviceSyncChange, signalDeviceSyncRestoreStart, signalDeviceSyncRestoreFinish } from '../deviceSync/DeviceSyncSignals'
import { beginAutomationRestore } from './AutomationStateEpoch'
import { BackupRestoreActivity, BackupRestoreWriteObserver } from './BackupRestoreActivity'
import { BackupRestoreCheckpoint } from './BackupRestoreCheckpoint'
import { commitLiveMihonCatalog, commitLiveMihonImport, saveLiveMihonSourceMatches, usesLibraryDatabase } from './LibraryPersistence'
import { LibraryStore } from './LibraryStore'
import { appReaderSessionStore, ChapterReadingState, readLiveMihonReading, stageLiveMihonReading, usesReaderDatabase } from './ReaderSessionStore'
import { MihonImportRecord, MihonImportWork } from './MihonBackupReader'
import { Comic } from './ComicModels'
import { changedMihonSourceMatch, MihonImportLabels, MihonImportSummary, MihonMatchingSource, MihonSourceMatch,
  matchingMihonShelfWork, mihonDeclaredWork, mihonMatchText, mihonSourceMatcher, pickMihonSourceWork } from './MihonImportPlanning'
import { MihonCatalogLink, MihonDirectMatchInput, MihonImportWorkSnapshot, MihonLinkRequest, MihonPreparedCatalog,
  MihonPreparedTransaction, MihonSingleLink,
  MihonTransactionRequest, finishMihonAutomationRestoreTask, prepareMihonLinkTask, prepareMihonTransactionTask,
  previewMihonBackupTask, readMihonImportWorksTask } from './MihonImportWorker'
import { SourceRuntimeRegistryEntry, SourceRuntimeRegistryInstalledSourceSummary } from '../sourceRuntime/SourceRuntimeRegistry'
import { appSourceRuntimeRegistry } from '../sourceRuntime/SourceRuntimeAppRegistry'
import { MihonSourceIdentity } from '../sourceRuntime/MihonSourceIdentity'
import { normalizeSourceLocalizedNames } from '../sourceRuntime/SourceLocalizedNames'
import { connectSourceRuntimeState } from '../state/SourceRuntimeState'
import { BrowseViewModel } from '../viewmodel/BrowseViewModel'
import { prepareMangaMigration } from './SourceMangaMigrationService'
import { SourceMangaDetailSnapshot } from './SourceMangaDetailSnapshotCache'
import { SourceRuntimeError } from './SourceRuntimeError'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { TrackerPreferencesStore } from './TrackerModels'
import { sourceLibraryComicId } from './SourceLibraryComic'

export interface MihonImportSelection {
  bytes: ArrayBuffer
  summary: MihonImportSummary
}

export interface MihonImportResult {
  unmatchedChapters: number
  targetComicId?: string
  refreshFailed?: boolean
}

interface MihonMatch {
  comic: Comic
  entry: SourceRuntimeRegistryEntry
  identity?: MihonSourceIdentity
}

type MihonSourceSummary = SourceRuntimeRegistryInstalledSourceSummary

export class MihonImportService {
  private readonly context: common.UIAbilityContext
  private readonly library: LibraryStore
  constructor(context: common.UIAbilityContext, library: LibraryStore) {
    this.context = context
    this.library = library
  }

  /** @throws 预览任务或备份解析失败时向备份选择流程报告。 */
  static async preview(bytes: ArrayBuffer): Promise<MihonImportSelection> {
    // TaskPool cannot clone large backups. Keep the selected snapshot for Restore
    // and transfer ownership of a separate buffer to the preview worker.
    const previewBytes = bytes.slice(0)
    const task = new taskpool.Task(previewMihonBackupTask, previewBytes)
    task.setTransferList([previewBytes])
    return { bytes, summary: await taskpool.execute(task) as MihonImportSummary }
  }

  /** @throws 备份准备或导入提交失败时向备份流程传播。 */
  importBackup(bytes: ArrayBuffer, isCurrent?: () => boolean, observe?: BackupRestoreWriteObserver): Promise<MihonImportResult> {
    return this.commit(undefined, bytes, undefined, isCurrent, undefined, observe)
  }

  private sourceIdentities(): Map<string, MihonSourceIdentity> {
    const identities = new Map<string, MihonSourceIdentity>()
    for (const entry of appSourceRuntimeRegistry.list()) {
      if (entry.mihonImport !== undefined) identities.set(entry.sourceId, entry.mihonImport)
    }
    return identities
  }

  /** The source and the verified edition have independent lifetimes. Keep the
   * source choice even when a request for this particular work fails.
   * @throws 源匹配提交失败时向调用方传播。 */
  private async rememberSources(matchSource: (record: MihonImportWork) => MihonMatchingSource | undefined,
    sourceIds?: string[], workId?: string, isCurrent?: () => boolean): Promise<boolean> {
    const matches: MihonSourceMatch[] = []
    for (const record of this.library.listMihonImportWorks()) {
      if (record.targetComicId || (workId !== undefined && record.id !== workId)) continue
      const source = matchSource(record)
      if (source === undefined || (sourceIds !== undefined && !sourceIds.includes(source.sourceId))) continue
      const entry = appSourceRuntimeRegistry.lookup(source.sourceId).entry
      const changed = changedMihonSourceMatch(record, source.sourceId, entry?.mihonImport)
      if (changed !== undefined) matches.push(changed)
    }
    if (matches.length === 0) return false
    await this.commit(undefined, undefined, matches, isCurrent)
    return isCurrent === undefined || isCurrent()
  }

  /** @throws 源匹配写入失败时保留内存状态并向调用方传播。 */
  private async commitSourceMatches(matches: MihonSourceMatch[], current?: () => boolean): Promise<MihonImportResult> {
    if (!await BackupRestoreActivity.beginRestoreWhenIdle(current)) return { unmatchedChapters: 0 }
    try {
      const byId = new Map(matches.map((match: MihonSourceMatch): [string, MihonSourceMatch] => [match.id, match]))
      const records: MihonImportWork[] = []
      for (const record of this.library.listMihonImportWorks()) {
        const match = byId.get(record.id)
        if (match !== undefined && !record.targetComicId) {
          records.push({ id: record.id, sourceName: record.sourceName, categoryIds: record.categoryIds,
            work: record.work, matchedSourceId: match.sourceId, linkedWork: match.work })
        }
      }
      if (records.length > 0) {
        await saveLiveMihonSourceMatches(this.context.filesDir, records)
        this.library.updateMihonSourceMatches(records)
      }
      return { unmatchedChapters: 0 }
    } finally {
      BackupRestoreActivity.finishRestore()
    }
  }

  /** @throws 作品详情或章节准备失败时交由导入匹配流程处理。 */
  private async matchOriginalAddress(record: MihonImportWork, entry: SourceRuntimeRegistryEntry,
    shelf: Comic[], current: () => boolean): Promise<MihonMatch | undefined> {
    const identity = entry.mihonImport
    const work = mihonDeclaredWork(record, entry.sourceId, identity)
    if (work === undefined) return undefined
    const candidate = shelf.find((comic: Comic): boolean => comic.sourceRuntimeId === entry.sourceId &&
      comic.remoteResourceId === work.id && this.library.listComicChapterIds(comic.id).length > 0)
    const cached = candidate === undefined ? undefined : this.library.getComic(candidate.id)
    const comic = cached ?? (await prepareMangaMigration(appSourceRuntimeRegistry, work, current)).comic
    return { comic, entry, identity }
  }

  /** The normal detail request may recover a chapter catalog after the initial
   * source lookup failed. Use those rows to restore progress before showing it.
   * @throws 目录关联提交失败时向详情流程传播。 */
  async linkOpenedCatalog(id: string, snapshot: SourceMangaDetailSnapshot, settingsFingerprint: string,
    isCurrent: () => boolean): Promise<boolean> {
    if (!isCurrent() || !snapshot.chaptersResolved || snapshot.chapters.length === 0) return false
    const record = this.library.getMihonImportWork(id)
    const work = record?.linkedWork
    if (record === undefined || record.targetComicId || work === undefined || work.sourceId !== snapshot.detail.sourceId ||
      work.id !== snapshot.detail.id) return false
    const entry = appSourceRuntimeRegistry.lookup(work.sourceId).entry
    if (entry === undefined || !entry.enabled) return false
    const current = (): boolean => isCurrent() && entry.enabled &&
      appSourceRuntimeRegistry.lookup(work.sourceId).entry === entry
    const catalog: MihonCatalogLink = { id, detail: snapshot.detail, chapters: snapshot.chapters,
      excludedChapterIds: snapshot.excludedChapterIds ?? [], settingsFingerprint, identity: entry.mihonImport,
      chapterPolicy: entry.websitePolicy?.chapterIdentity }
    const result = await this.commit(undefined, undefined, undefined, current, catalog)
    return result.targetComicId !== undefined
  }

  /** @throws 读取、准备或提交关联失败时结束恢复占用并向调用方传播。 */
  private async commitSingleLink(id: string, current: () => boolean, catalog?: MihonCatalogLink,
    request?: MihonLinkRequest): Promise<MihonImportResult> {
    if (!await BackupRestoreActivity.beginRestoreWhenIdle(current)) return { unmatchedChapters: 0 }
    const filesDir = this.context.filesDir
    const reader = appReaderSessionStore(filesDir)
    let committed = false
    try {
      await signalDeviceSyncRestoreStart(true)
      if (!await reader.flushAsync()) throw new Error('reader_progress_save_failed')
      if (!current()) return { unmatchedChapters: 0 }
      const record = this.library.readMihonImport(id)
      if (record === undefined) throw new Error('mihon_import_missing_work')
      if (record.targetComicId && (catalog !== undefined || request?.verifiedEdition === true)) return { unmatchedChapters: 0 }
      const selection = request?.target
      const chosen = typeof selection === 'string' ? this.library.getComic(selection) : selection
      if (catalog === undefined && chosen === undefined) throw new Error('migration_source_changed')
      if (catalog !== undefined && (record.linkedWork?.sourceId !== catalog.detail.sourceId ||
        record.linkedWork?.id !== catalog.detail.id)) return { unmatchedChapters: 0 }
      const sourceId = catalog?.detail.sourceId ?? chosen?.sourceRuntimeId
      const workId = catalog?.detail.id ?? chosen?.remoteResourceId
      const original = this.library.getComic(record.id)
      const target = sourceId === undefined || workId === undefined ? undefined :
        this.library.findBySourceManga(sourceId, workId, false)
      const previous: Comic[] = []
      // The matching rule uses shelf insertion order. The imported placeholder
      // cannot be the same source edition as the online target.
      if (original !== undefined && original !== target) previous.push(original)
      if (target !== undefined) previous.push(target)
      const targetId = target?.id ?? chosen?.id ?? sourceLibraryComicId(sourceId, catalog!.detail.id)
      const comicIds = Array.from(new Set([record.id, targetId]))
      const reading = readLiveMihonReading(filesDir, comicIds)
      const labels: MihonImportLabels = { untitled: AppStrings.get('manga_detail_title_fallback'),
        unnamedSource: AppStrings.get('mihon_import_unnamed_source') }
      const declaredIdentity = sourceId === undefined ? undefined : appSourceRuntimeRegistry.lookup(sourceId).entry?.mihonImport
      const link: MihonSingleLink = { catalog, target: chosen, identity: request?.identity,
        verifiedEdition: request?.verifiedEdition, declaredIdentity }
      const prepared = await taskpool.execute(prepareMihonLinkTask, JSON.stringify(link), record, previous,
        reading, labels) as MihonPreparedCatalog
      if (!current()) return { unmatchedChapters: 0 }
      const tracker = new TrackerPreferencesStore(this.context)
      await commitLiveMihonCatalog(filesDir, prepared.record, prepared.comic,
        async (transaction: relationalStore.Transaction): Promise<void> => {
          await stageLiveMihonReading(filesDir, transaction, comicIds, prepared.reader)
          await tracker.stageMihonCandidates(transaction, prepared.trackerMappings)
        })
      committed = true
      reader.applyCommittedMihonLinks(comicIds, prepared.reader)
      this.library.removeComic(record.id)
      if (prepared.comic !== undefined) this.library.upsertComic(prepared.comic)
      this.library.updateMihonImports([prepared.record])
      if (prepared.trackerMappings.length > 0) tracker.invalidateMappingSnapshot()
      return { unmatchedChapters: prepared.unmatchedChapters, targetComicId: prepared.record.targetComicId }
    } finally {
      try {
        await signalDeviceSyncRestoreFinish(false, true)
      } finally {
        BackupRestoreActivity.finishRestore()
      }
      if (committed) {
        signalDeviceSyncChange('shelf')
        signalDeviceSyncChange('reading')
      }
    }
  }

  /** Retry only this work before the history entry falls back to source selection.
   * @throws 源匹配或关联提交失败时向历史重试流程传播。 */
  async retryFromHistory(id: string, isCurrent: () => boolean): Promise<void> {
    const matchSource = mihonSourceMatcher(appSourceRuntimeRegistry.listInstalledSourceSummaries(), this.sourceIdentities())
    if (!isCurrent()) return
    await this.rememberSources((record: MihonImportWork): MihonSourceSummary | undefined =>
      isCurrent() ? matchSource(record) : undefined, undefined, id, isCurrent)
    const record = this.library.getMihonImportWork(id)
    if (!isCurrent() || record === undefined || record.targetComicId) return
    const source = matchSource(record)
    if (source === undefined) return
    const entry = appSourceRuntimeRegistry.lookup(source.sourceId).entry
    if (entry === undefined) return
    const current = (): boolean => isCurrent() && entry.enabled &&
      appSourceRuntimeRegistry.lookup(source.sourceId).entry === entry
    const shelf = this.library.listComicSummaries(false)
    let target: MihonMatch | undefined
    try {
      target = await this.matchOriginalAddress(record, entry, shelf, current)
    } catch (error) {
      if (error instanceof SourceRuntimeError &&
        (error.diagnostic.kind === 'challenge' || error.diagnostic.code === 'auth_required')) return
    }
    if (!current()) return
    if (target === undefined && record.linkedWork === undefined &&
      source.capabilities.includes('search') && mihonMatchText(record.work.title)) {
      try {
        const candidate = matchingMihonShelfWork(record.work, record.sourceName, shelf.filter((comic: Comic): boolean =>
          comic.sourceRuntimeId === source.sourceId))
        const cached = candidate === undefined ? undefined : this.library.getComic(candidate.id)
        if (cached !== undefined) {
          target = { comic: cached, entry }
        } else {
          const browse = new BrowseViewModel(appSourceRuntimeRegistry)
          const catalog = await browse.searchSource(source, record.work.title, 1, '', current)
          const candidate = pickMihonSourceWork(record.work, catalog.manga)
          if (current() && candidate !== undefined) {
            target = { comic: (await prepareMangaMigration(appSourceRuntimeRegistry, candidate, current)).comic, entry }
          }
        }
      } catch (_) {
        // A failed lookup keeps the remembered source available on the next open.
      }
    }
    if (!current() || target === undefined) {
      if (current()) DiagnosticLogger.info('backup', 'mihon_history_retry', 'result=unresolved source=' + source.sourceId)
      return
    }
    const result = await this.commit([{ id, target: target.comic, verifiedEdition: true, identity: target.identity }],
      undefined, undefined, current)
    if (result.targetComicId !== undefined) {
      DiagnosticLogger.info('backup', 'mihon_history_retry', 'result=linked source=' + source.sourceId)
    }
  }

  /** Discovery continues after the local import has finished and its Dialog has
   * closed. Opening a book never waits behind the search for other books.
   * @throws 源匹配或关联提交失败时向后台匹配流程传播。 */
  async matchUnresolved(sourceIds?: string[], directOnly: boolean = false): Promise<boolean> {
    const sourceState = connectSourceRuntimeState()
    const sourceRevision = sourceState.revision
    const sourceCurrent = (): boolean => sourceState.revision === sourceRevision
    let prepared: MihonImportWorkSnapshot | undefined
    const hasWorks = await this.library.prepareMihonImportWorks(async (): Promise<MihonImportWork[] | undefined> => {
      // The cold direct match uses only the registry fields that affect matches.
      // Prepare its paths with the snapshot, before returning to the UI thread.
      const direct: MihonDirectMatchInput | undefined = directOnly ? {
        sources: this.matchingSources(), identities: this.sourceIdentities(), sourceIds,
      } : undefined
      prepared = await taskpool.execute(readMihonImportWorksTask, this.context, direct) as MihonImportWorkSnapshot
      return prepared.works
    })
    if (!hasWorks) return sourceCurrent() ? false : this.matchUnresolved(sourceIds, directOnly)
    const works = this.library.listMihonImportWorks()
    if (!works.some((record: MihonImportWork): boolean => !record.targetComicId)) return false
    if (directOnly) {
      const snapshot = prepared
      const snapshotWorks = snapshot?.works
      if (sourceCurrent() && snapshot?.matches !== undefined && snapshotWorks !== undefined &&
        snapshotWorks.length === works.length &&
        works.every((record: MihonImportWork, index: number): boolean => record === snapshotWorks[index])) {
        if (snapshot.matches.length === 0) return false
        await this.commit(undefined, undefined, snapshot.matches, sourceCurrent)
        return sourceCurrent()
      }
      return await this.rememberSources(mihonSourceMatcher(this.matchingSources(), this.sourceIdentities()), sourceIds)
    }
    const matchSource = mihonSourceMatcher(appSourceRuntimeRegistry.listInstalledSourceSummaries(), this.sourceIdentities())
    const remembered = await this.rememberSources(matchSource, sourceIds)
    const discovered = await this.discoverWorks(this.library, matchSource, sourceIds)
    if (discovered.size === 0) {
      DiagnosticLogger.info('backup', 'mihon_match_finished', 'linked=0')
      return remembered
    }
    const links: MihonLinkRequest[] = []
    // A manual selection made during discovery takes precedence.
    for (const record of this.library.listMihonImportWorks()) {
      const target = discovered.get(record.id)
      if (!record.targetComicId && target !== undefined &&
        appSourceRuntimeRegistry.lookup(target.entry.sourceId).entry === target.entry && target.entry.enabled) {
        links.push({ id: record.id, target: target.comic, verifiedEdition: true, identity: target.identity })
      }
    }
    if (links.length === 0) return remembered
    await this.commit(links)
    DiagnosticLogger.info('backup', 'mihon_match_finished', 'linked=' + links.length)
    return true
  }

  private matchingSources(): MihonMatchingSource[] {
    return appSourceRuntimeRegistry.list().filter((entry: SourceRuntimeRegistryEntry): boolean => entry.enabled)
      .map((entry: SourceRuntimeRegistryEntry): MihonMatchingSource => ({
        sourceId: entry.sourceId, displayName: entry.manifestName,
        localizedNames: normalizeSourceLocalizedNames(entry.localizedNames), capabilities: entry.capabilities,
      }))
  }

  private async discoverWorks(library: LibraryStore, matchSource: (record: MihonImportWork) => MihonSourceSummary | undefined,
    sourceIds: string[] | undefined): Promise<Map<string, MihonMatch>> {
    const shelf = library.listComicSummaries(false)
    const groups = new Map<SourceRuntimeRegistryInstalledSourceSummary, MihonImportWork[]>()
    for (const record of library.listMihonImportWorks()) {
      if (record.targetComicId || record.linkedWork !== undefined) continue
      const source = matchSource(record)
      if (source === undefined) continue
      if (sourceIds !== undefined && !sourceIds.includes(source.sourceId)) continue
      const items = groups.get(source) ?? []
      items.push(record)
      groups.set(source, items)
    }
    const selected = Array.from(groups.keys())
    const found = new Map<string, MihonMatch>()
    const search = new BrowseViewModel(appSourceRuntimeRegistry)
    let searched = 0
    let searchFailures = 0
    let emptyResults = 0
    let unverified = 0
    let unavailableChapters = 0
    let verificationRequired = 0
    let next = 0
    const worker = async (): Promise<void> => {
      while (next < selected.length) {
        const source = selected[next++]
        const entry = appSourceRuntimeRegistry.lookup(source.sourceId).entry
        if (entry === undefined) continue
        const current = (): boolean => entry.enabled && appSourceRuntimeRegistry.lookup(source.sourceId).entry === entry
        const works = groups.get(source) ?? []
        for (let index = 0; index < works.length; index++) {
          if (!current()) break
          const record = works[index]
          const work = record.work
          if (!source.capabilities.includes('search') || !mihonMatchText(work.title)) continue
          const candidate = matchingMihonShelfWork(work, record.sourceName, shelf.filter((comic: Comic): boolean =>
            comic.sourceRuntimeId === entry.sourceId))
          const saved = candidate === undefined ? undefined : library.getComic(candidate.id)
          if (saved !== undefined) {
            found.set(record.id, { comic: saved, entry })
            continue
          }
          let readingCatalog = false
          try {
            // Use the existing source scheduler. Import matching must never
            // launch verification UI or send the work to unrelated sources.
            searched++
            const catalog = await search.searchSource(source, work.title, 1, '', current)
            if (catalog.manga.length === 0) {
              emptyResults++
              continue
            }
            const candidate = pickMihonSourceWork(work, catalog.manga)
            if (candidate === undefined) {
              unverified++
              continue
            }
            readingCatalog = true
            const prepared = await prepareMangaMigration(appSourceRuntimeRegistry, candidate, current)
            found.set(record.id, { comic: prepared.comic, entry })
          } catch (error) {
            if (error instanceof SourceRuntimeError &&
              (error.diagnostic.kind === 'challenge' || error.diagnostic.code === 'auth_required')) {
              verificationRequired += works.length - index
              break
            }
            if (readingCatalog) unavailableChapters++
            else searchFailures++
          }
        }
      }
    }
    await Promise.all([worker(), worker(), worker(), worker()])
    DiagnosticLogger.info('backup', 'mihon_match_lookup',
      `searched=${searched} searchFailures=${searchFailures} empty=${emptyResults} unverified=${unverified} ` +
      `unavailableChapters=${unavailableChapters} verificationRequired=${verificationRequired}`)
    return found
  }

  /** @throws 作品关联提交失败时向迁移流程传播。 */
  link(id: string, selection: Comic | string): Promise<MihonImportResult> {
    return this.commit([{ id, target: selection }])
  }

  /** @throws 预处理任务失败时由导入流程回滚并保留原备份供重试。 */
  private async prepareTransaction(staged: string, request: MihonTransactionRequest): Promise<MihonPreparedTransaction> {
    // Keep the selected snapshot intact so a failed import can be retried.
    if (request.bytes !== undefined) request.bytes = request.bytes.slice(0)
    const task = new taskpool.Task(prepareMihonTransactionTask, this.context, request)
    if (request.bytes !== undefined) task.setTransferList([request.bytes])
    const comics: Comic[] = []
    const imports: MihonImportRecord[] = []
    const chapters: ChapterReadingState[] = []
    let receivedAll: () => void = () => {}
    const received = new Promise<void>((resolve: () => void): void => { receivedAll = resolve })
    task.onReceiveData((kind: string, rows?: Object[]): void => {
      if (kind === 'complete') receivedAll()
      else if (kind === 'comics') (rows as Comic[]).forEach((row: Comic): void => { comics.push(row) })
      else if (kind === 'imports') (rows as MihonImportRecord[]).forEach((row: MihonImportRecord): void => { imports.push(row) })
      else if (kind === 'chapters') (rows as ChapterReadingState[]).forEach((row: ChapterReadingState): void => { chapters.push(row) })
    })
    hiTraceMeter.startTrace('KomaMihonQueueMerge', 0)
    const execution = taskpool.execute(task)
    hiTraceMeter.finishTrace('KomaMihonQueueMerge', 0)
    const result = await execution as MihonPreparedTransaction
    await received
    result.library.comics = comics
    result.library.mihonImports = imports
    result.reader.chapters = chapters
    return result
  }

  /** @throws 备份导入、源匹配或章节关联提交失败时向对应调用方传播。 */
  private async commit(links?: MihonLinkRequest[], bytes?: ArrayBuffer,
    sourceMatches?: MihonSourceMatch[], isCurrent?: () => boolean, catalogLink?: MihonCatalogLink,
    observe?: BackupRestoreWriteObserver): Promise<MihonImportResult> {
    if (bytes === undefined && usesLibraryDatabase(this.context.filesDir)) {
      if (sourceMatches !== undefined) return this.commitSourceMatches(sourceMatches, isCurrent)
      const link = links?.length === 1 ? links[0] : undefined
      const id = catalogLink?.id ?? link?.id
      if (id !== undefined && usesReaderDatabase(this.context.filesDir)) {
        return this.commitSingleLink(id, isCurrent ?? ((): boolean => true), catalogLink, link)
      }
    }
    if (!await BackupRestoreActivity.beginRestoreWhenIdle(isCurrent, observe)) {
      if (bytes !== undefined) throw new Error('backup_restore_cancelled')
      return { unmatchedChapters: 0 }
    }
    let checkpoint: BackupRestoreCheckpoint | undefined
    let committed = false
    let automationPrepared = false
    const context = this.context
    let tracker: TrackerPreferencesStore | undefined
    let stage = 'mihon_import_prepare_failed'
    const result: MihonImportResult = { unmatchedChapters: 0 }
    try {
      const reader = appReaderSessionStore(context.filesDir)
      const trackerStore = new TrackerPreferencesStore(context)
      tracker = trackerStore
      await signalDeviceSyncRestoreStart(catalogLink !== undefined)
      beginAutomationRestore(context)
      automationPrepared = true
      if (!await reader.flushAsync()) throw new Error('reader_progress_save_failed')
      const beforeMappings = trackerStore.mappingSnapshot()
      // The detail may reference ArkUI-observed tags or chapter rows. Send
      // only one work's plain data across the TaskPool boundary.
      const catalogLinkJson = catalogLink === undefined ? undefined : JSON.stringify(catalogLink)
      const identities = catalogLink === undefined ? this.sourceIdentities() : new Map<string, MihonSourceIdentity>()
      if (catalogLink?.identity !== undefined && catalogLink.detail.sourceId !== undefined) {
        identities.set(catalogLink.detail.sourceId, catalogLink.identity)
      }
      const request: MihonTransactionRequest = { bytes, links, sourceMatches, catalogLinkJson, identities,
        sources: bytes === undefined ? [] : appSourceRuntimeRegistry.listInstalledSourceSummaries(), trackerMappings: beforeMappings,
        labels: { untitled: AppStrings.get('manga_detail_title_fallback'),
          unnamedSource: AppStrings.get('mihon_import_unnamed_source') } }
      checkpoint = await BackupRestoreCheckpoint.prepare(context, true)
      const staged = checkpoint.stagedFilesDirectory()
      const prepared = await this.prepareTransaction(staged, request)
      result.unmatchedChapters = prepared.unmatchedChapters
      result.targetComicId = prepared.targetComicId
      stage = 'mihon_import_write_failed'
      await commitLiveMihonImport(context.filesDir, prepared.library.mihonImports, prepared.library.comics,
        prepared.removedComicIds ?? [], prepared.library.customCategories,
        async (transaction: relationalStore.Transaction): Promise<void> => {
          await stageLiveMihonReading(context.filesDir, transaction, prepared.linkedComicIds ?? [], prepared.reader)
          await trackerStore.stageMihonCandidates(transaction, prepared.trackerMappings)
        })
      await checkpoint.commitAsync()
      committed = true
      stage = 'mihon_import_refresh_failed'
      reader.applyCommittedMihonLinks(prepared.linkedComicIds ?? [], prepared.reader)
      this.library.replaceCustomCategories(prepared.library.customCategories)
      for (const id of prepared.removedComicIds ?? []) this.library.removeComic(id)
      for (const comic of prepared.library.comics) this.library.upsertComic(comic)
      this.library.updateMihonImports(prepared.library.mihonImports)
      if (prepared.trackerMappings.length > beforeMappings.length) trackerStore.invalidateMappingSnapshot()
      return result
    } catch (error) {
      if (bytes !== undefined) DiagnosticLogger.exception('backup', stage, error as Error)
      if (committed && bytes !== undefined) {
        result.refreshFailed = true
        return result
      }
      if (checkpoint !== undefined && !committed) {
        try {
          await checkpoint.rollback()
          tracker?.invalidateMappingSnapshot()
          checkpoint.completeRollback()
        } catch (_rollbackError) {
          BackupRestoreActivity.blockUntilRestart()
          await context.terminateSelf().catch((error: Error): void => {
            DiagnosticLogger.exception('backup', 'mihon_restart_failed', error)
          })
          throw new Error('backup_recovery_pending')
        }
      }
      throw error as Error
    } finally {
      try {
        if (automationPrepared) await taskpool.execute(finishMihonAutomationRestoreTask, context.filesDir)
      } catch (error) {
        if (bytes === undefined) throw error as Error
        if (committed) result.refreshFailed = true
        DiagnosticLogger.exception('backup', 'mihon_import_cleanup_failed', error as Error)
      } finally {
        hiTraceMeter.startTrace('KomaMihonResumeSync', 0)
        try {
          // An additive import preserves the current connection and sync policy.
          await signalDeviceSyncRestoreFinish(false, catalogLink !== undefined)
          if (committed && sourceMatches === undefined) {
            signalDeviceSyncChange('shelf')
            signalDeviceSyncChange('reading')
          }
        } catch (error) {
          if (bytes === undefined) throw error as Error
          if (committed) result.refreshFailed = true
          DiagnosticLogger.exception('backup', 'mihon_import_resume_sync_failed', error as Error)
        } finally {
          BackupRestoreActivity.finishRestore()
          hiTraceMeter.finishTrace('KomaMihonResumeSync', 0)
        }
      }
    }
  }
}
