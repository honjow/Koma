import type { SuwayomiClient } from '../remote/SuwayomiClient'
import { SuwayomiChapter, SuwayomiChapterPatch, SuwayomiDetails, SuwayomiManga,
  suwayomiComic, suwayomiId } from '../remote/SuwayomiModels'
import type { Comic } from './ComicModels'
import type { MangaMigrationOptions } from './SourceMangaMigration'
import { ChapterPlan, hasMigrationPosition, planChapters } from './SuwayomiMigrationChapters'

export interface SuwayomiMigrationOrigin {
  comic: Comic
  sourceId: string
}

export interface SuwayomiMigrationRequest {
  client: SuwayomiClient
  origins: SuwayomiMigrationOrigin[]
}

interface PendingRemoval {
  options: MangaMigrationOptions
  original: SuwayomiDetails
  target: SuwayomiDetails
  added: number[]
  plan: ChapterPlan
}

function categories(manga: SuwayomiManga): number[] {
  if (!Array.isArray(manga.categories?.nodes)) throw new Error('migration_catalog_unavailable')
  const ids = new Set<number>()
  for (const row of manga.categories!.nodes) {
    if (!Number.isInteger(row.id) || row.id < 0 || typeof row.isDefaultCategory !== 'boolean') {
      throw new Error('migration_catalog_unavailable')
    }
    if (row.id !== 0 && !row.isDefaultCategory) ids.add(row.id)
  }
  return Array.from(ids).sort((left: number, right: number): number => left - right)
}

function signature(frame: SuwayomiDetails, state: boolean): string {
  const chapters = frame.chapters.slice().sort((a: SuwayomiChapter, b: SuwayomiChapter): number => a.id - b.id)
  return JSON.stringify([frame.manga.id, frame.manga.sourceId, frame.manga.title,
    state ? categories(frame.manga) : [], chapters.map((row: SuwayomiChapter): string => JSON.stringify([
      row.id, row.name, row.chapterNumber, row.scanlator,
      state ? [row.isRead, row.isBookmarked, row.lastPageRead, row.lastReadAt] : []]))])
}

function matchesPatch(row: SuwayomiChapter, patch: SuwayomiChapterPatch): boolean {
  return (patch.isRead === undefined || patch.isRead === row.isRead) &&
    (patch.isBookmarked === undefined || patch.isBookmarked === row.isBookmarked) &&
    (patch.lastPageRead === undefined || (row.lastPageRead === patch.lastPageRead && Number(row.lastReadAt) > 0))
}

function verifyDestination(initial: SuwayomiDetails, result: SuwayomiDetails, added: number[], plan: ChapterPlan): void {
  const finalCategories = categories(result.manga)
  if (!result.manga.inLibrary || signature(initial, false) !== signature(result, false) ||
    !categories(initial.manga).concat(added).every((id: number): boolean => finalCategories.includes(id))) {
    throw new Error('migration_source_changed')
  }
  const byId = new Map<number, SuwayomiChapter>()
  for (const row of result.chapters) byId.set(row.id, row)
  for (const old of initial.chapters) {
    const row = byId.get(old.id)
    if (!row || ((old.isRead || plan.read.has(old.id)) && !row.isRead) ||
      ((old.isBookmarked || plan.bookmarks.has(old.id)) && !row.isBookmarked) ||
      (hasMigrationPosition(old) && (old.lastPageRead !== row.lastPageRead || old.lastReadAt !== row.lastReadAt)) ||
      (old.id === plan.resume && !matchesPatch(row, { lastPageRead: 0 }))) throw new Error('migration_source_changed')
  }
}

export class SuwayomiMigrationService {
  private readonly client: SuwayomiClient
  // Only an operation that actually reached the final remove request can
  // claim a lost receipt. An arbitrary detached work must never qualify.
  private readonly uncertain = new Map<number, PendingRemoval>()
  private readonly allowed: (source: string, warning: string) => boolean

  constructor(client: SuwayomiClient, allowed: (source: string, warning: string) => boolean) {
    this.client = client
    this.allowed = allowed
  }

  private validate(frame: SuwayomiDetails, id: number, sourceId: string, destination: boolean): void {
    const manga = frame.manga
    if (manga.id !== id || !sourceId || manga.sourceId !== sourceId ||
      (manga.source && manga.source.id !== sourceId)) throw new Error('migration_source_changed')
    // The original extension can be absent. Only the new source has to be
    // installed, enabled and accessible under the current content settings.
    if (destination && (!manga.source || !this.allowed(sourceId, manga.source.contentWarning))) {
      throw new Error('migration_source_changed')
    }
    if (destination && !frame.chapters.length) throw new Error('migration_catalog_unavailable')
    categories(manga)
  }

  async prepare(origin: SuwayomiMigrationOrigin, id: number, sourceId: string,
    check: () => void, keepPreview: boolean = false): Promise<SuwayomiMigrationSelection> {
    const server = this.client.serverId
    const originalId = suwayomiId(origin.comic.id, server, 'manga')
    if (id === originalId) throw new Error('migration_same_manga')
    check()
    const before = await this.client.migrationCatalogue(originalId)
    check()
    this.validate(before, originalId, origin.sourceId, false)
    if (!before.manga.inLibrary) {
      const pending = this.uncertain.get(originalId)
      if (!pending || pending.target.manga.id !== id || pending.target.manga.sourceId !== sourceId) {
        throw new Error('migration_source_changed')
      }
      return { original: suwayomiComic(server, pending.original), comic: suwayomiComic(server, pending.target),
        apply: (options: MangaMigrationOptions, guard: () => void): Promise<number> =>
          this.recover(pending, options, guard) }
    }
    this.uncertain.delete(originalId)
    // The single-work path immediately opens the verified destination.
    // Batch comparisons must not evict the user's recent detail previews.
    const after = await this.client.details(id, false, keepPreview)
    check()
    this.validate(after, id, sourceId, true)
    const original = suwayomiComic(server, before)
    const comic = suwayomiComic(server, after)
    return { original, comic, apply: (options: MangaMigrationOptions, guard: () => void): Promise<number> =>
      this.apply(before, after, options, guard) }
  }

  private async recover(pending: PendingRemoval, options: MangaMigrationOptions, check: () => void): Promise<number> {
    const source = pending.original, target = pending.target
    if (options.copy || options.readProgress !== pending.options.readProgress ||
      options.categories !== pending.options.categories) throw new Error('migration_source_changed')
    await this.client.confirmMigration(source.manga.id, target.manga.id, check,
      (before: SuwayomiDetails, after: SuwayomiDetails): boolean => {
        this.validate(before, source.manga.id, source.manga.sourceId!, false)
        this.validate(after, target.manga.id, target.manga.sourceId!, true)
        if (before.manga.inLibrary || signature(before, false) !== signature(source, false)) {
          throw new Error('migration_source_changed')
        }
        verifyDestination(target, after, pending.added, pending.plan)
        return false
      }, (): void => {})
    this.uncertain.delete(source.manga.id)
    return pending.plan.unmatched
  }

  private async read(expected: SuwayomiDetails, destination: boolean, check: () => void): Promise<SuwayomiDetails> {
    check()
    const frame = await this.client.migrationCatalogue(expected.manga.id)
    check()
    this.validate(frame, expected.manga.id, expected.manga.sourceId!, destination)
    if (signature(expected, !destination) !== signature(frame, !destination)) throw new Error('migration_source_changed')
    return frame
  }

  private async patch(frame: SuwayomiDetails, ids: number[], patch: SuwayomiChapterPatch, check: () => void): Promise<void> {
    for (let start = 0; start < ids.length; start += 100) {
      check()
      const batch = ids.slice(start, start + 100)
      let changed: SuwayomiChapter[]
      try {
        changed = await this.client.updateChapters(batch, frame.manga.id, patch, check)
      } catch (error) {
        // The server may have committed the mutation before a lost response.
        // Read back once, never replay a page update or assume partial success.
        const current = await this.read(frame, true, check)
        const saved = new Set<number>()
        for (const row of current.chapters) if (matchesPatch(row, patch)) saved.add(row.id)
        if (batch.some((id: number): boolean => !saved.has(id))) throw error as Error
        continue
      }
      for (const receipt of changed) {
        const expected = frame.chapters.find((row: SuwayomiChapter): boolean => row.id === receipt.id)
        if (!expected || expected.name !== receipt.name || expected.chapterNumber !== receipt.chapterNumber ||
          expected.scanlator !== receipt.scanlator) throw new Error('migration_source_changed')
      }
    }
  }

  private async apply(original: SuwayomiDetails, selection: SuwayomiDetails,
    options: MangaMigrationOptions, check: () => void): Promise<number> {
    const source = await this.read(original, false, check)
    if (!source.manga.inLibrary) {
      const pending = this.uncertain.get(source.manga.id)
      if (pending && pending.target.manga.id === selection.manga.id) return this.recover(pending, options, check)
      throw new Error('migration_source_changed')
    }
    const target = await this.read(selection, true, check)
    const id = target.manga.id
    const existing = categories(target.manga)
    const added = options.categories ? categories(source.manga).filter((key: number): boolean => !existing.includes(key)) : []
    // Reject an ambiguous mapping before changing either shelf.
    const plan = planChapters(this.client.serverId, source, target, options)
    if (!target.manga.inLibrary) {
      check()
      const saved = await this.client.setLibrary(id, true, (): void => {
        throw new Error('migration_add_failed')
      }, check)
      if (!saved.inLibrary || saved.sourceId !== target.manga.sourceId ||
        saved.chapters?.totalCount !== target.chapters.length) throw new Error('migration_source_changed')
    }
    if (added.length) {
      check()
      const saved = await this.client.setCategories(id, added, [], undefined, check)
      if (!saved.inLibrary || saved.sourceId !== target.manga.sourceId) throw new Error('migration_source_changed')
    }
    // Adding a work can start an automatic catalogue update. Keep the
    // destination read registered through every mark and authorization wait.
    if (plan.read.size || plan.bookmarks.size || plan.resume !== undefined) {
      await this.client.withMigrationCatalogue<void>(id, async (active: SuwayomiDetails, valid: () => void): Promise<void> => {
        const guard = (): void => { check(); valid() }
        guard()
        this.validate(active, id, target.manga.sourceId!, true)
        const groups = categories(active.manga)
        if (!active.manga.inLibrary || signature(active, false) !== signature(target, false) ||
          !existing.concat(added).every((key: number): boolean => groups.includes(key))) {
          throw new Error('migration_source_changed')
        }
        const read: number[] = [], bookmarks: number[] = []
        for (const row of active.chapters) {
          if (!row.isRead && plan.read.has(row.id)) read.push(row.id)
          if (!row.isBookmarked && plan.bookmarks.has(row.id)) bookmarks.push(row.id)
        }
        await this.patch(active, read, { isRead: true }, guard)
        await this.patch(active, bookmarks, { isBookmarked: true }, guard)
        if (plan.resume !== undefined) {
          const latest = await this.read(active, true, guard)
          if (!latest.manga.inLibrary || latest.chapters.some(hasMigrationPosition)) throw new Error('migration_source_changed')
          await this.patch(latest, [plan.resume], { lastPageRead: 0 }, guard)
        }
        guard()
      })
    }
    check()
    await this.client.confirmMigration(source.manga.id, id, check,
      (before: SuwayomiDetails, after: SuwayomiDetails): boolean => {
        this.validate(before, source.manga.id, source.manga.sourceId!, false)
        this.validate(after, id, target.manga.sourceId!, true)
        if (!before.manga.inLibrary || signature(source, true) !== signature(before, true)) {
          throw new Error('migration_source_changed')
        }
        verifyDestination(target, after, added, plan)
        return !options.copy
      }, (): void => {
        this.uncertain.set(source.manga.id, { original: source, target, added, plan,
          options: { copy: options.copy, categories: options.categories, readProgress: options.readProgress } })
      })
    this.uncertain.delete(source.manga.id)
    return plan.unmatched
  }
}

export interface SuwayomiMigrationSelection {
  original: Comic
  comic: Comic
  apply: (options: MangaMigrationOptions, check: () => void) => Promise<number>
}
