import { buffer } from '@kit.ArkTS'
import { fileIo as fs } from '@kit.CoreFileKit'
import { writeAppTextFile } from './AppFileTextPersistence'
import {
  ChapterOrderOperation, ChapterOrderProposal, ChapterOrderSnapshot, ReaderChapterOrderCatalog, createChapterOrderSnapshot,
  chapterOrderDraftSnapshot, chapterOrganization, chapterOrganizationMap, chapterOrganizationRecord,
  isChapterPermutation, mergeChapterOrganizationOverride,
  normalizeChapterOrganizationOverrides, previewChapterOrderProposal, rebaseChapterOrder, resolveChapterRanks,
  sameChapterIds, validChapterOrganizationOverride,
} from './ChapterOrderTidy'
import type { Comic } from './ComicModels'
import type { ChapterOrganizationOverride, ReaderChapterDescriptor, ReaderChapterOrder } from './ReaderChapterSequence'
import type { SourceChapterOrder } from '../sourceRuntime/SourceChapterOrder'

export interface SavedChapterOrder {
  sourceId: string
  workId: string
  proposal?: ChapterOrderProposal
  orderedIds?: string[]
  overrides?: Record<string, ChapterOrganizationOverride>
}

export interface ChapterOrganizationDraft {
  orderedIds: string[]
  overrides: Record<string, ChapterOrganizationOverride>
}

export interface ChapterOrderDocument {
  version: number
  orders: SavedChapterOrder[]
}

const FILE_VERSION: number = 3
const MAX_DOCUMENT_BYTES: number = 1024 * 1024

/** Explicit backup only. Device sync never owns this file. */
class ChapterOrderLocalStore {
  private path: string = ''
  private settingsFingerprint?: (sourceId: string) => string
  private loaded: boolean = false
  private loadFailed: boolean = false
  private records: SavedChapterOrder[] = []

  configure(directory: string, settingsFingerprint?: (sourceId: string) => string): void {
    this.settingsFingerprint = settingsFingerprint
    const path = directory.length === 0 ? '' : directory + '/reader-chapter-orders.v1.json'
    if (path === this.path) return
    this.path = path
    this.loaded = false
    this.loadFailed = false
    this.records = []
  }

  // Automatic exports can run before the reader page has configured its
  // fingerprint callback. Do not replace that callback in an active session.
  ensureDirectory(directory: string): void {
    if (this.path !== directory + '/reader-chapter-orders.v1.json') this.configure(directory)
  }

  private load(): void {
    if (this.loaded || this.path.length === 0) return
    this.loaded = true
    try {
      if (!fs.accessSync(this.path)) return
      if (fs.statSync(this.path).size > MAX_DOCUMENT_BYTES) throw new Error('chapter_order_storage_limit')
      const value = JSON.parse(fs.readTextSync(this.path, { encoding: 'utf-8' })) as ChapterOrderDocument
      this.validate(value)
      this.records = value.orders
    } catch (_error) {
      // Keep damaged or newer data for recovery. Normal reading uses the source.
      this.loadFailed = true
    }
  }

  private validate(value: ChapterOrderDocument): void {
    if ((value?.version !== 1 && value?.version !== 2 && value?.version !== FILE_VERSION) ||
      !Array.isArray(value.orders)) throw new Error('chapter_order_storage_invalid')
    const identities = new Set<string>()
    for (const entry of value.orders) {
      if (entry === null || typeof entry.sourceId !== 'string' || !entry.sourceId ||
        typeof entry.workId !== 'string' || !entry.workId || !this.validRecord(entry, value.version)) {
        throw new Error('chapter_order_storage_invalid')
      }
      const key = this.key(entry.sourceId, entry.workId)
      if (identities.has(key)) throw new Error('chapter_order_storage_invalid')
      identities.add(key)
    }
  }

  exportForBackup(): ChapterOrderDocument {
    this.load()
    if (this.loadFailed || !this.path) throw new Error('chapter_order_storage_unavailable')
    return { version: FILE_VERSION, orders: JSON.parse(JSON.stringify(this.records)) as SavedChapterOrder[] }
  }

  restoreFromBackup(document: ChapterOrderDocument): void {
    this.validate(document)
    this.load()
    this.commit(document.orders)
  }

  invalidateAfterRollback(): void {
    this.records = []
    this.loaded = false
    this.loadFailed = false
  }

  private validRecord(entry: SavedChapterOrder, version: number): boolean {
    if (Object.keys(entry).some((key: string): boolean => key !== 'sourceId' && key !== 'workId' &&
      key !== 'proposal' && key !== 'orderedIds' && key !== 'overrides')) return false
    // A v1 proposal without its original catalog can survive a write for a
    // different work. It still needs the original snapshot for migration.
    if (entry.proposal !== undefined) {
      const proposal = entry.proposal
      return entry.orderedIds === undefined && entry.overrides === undefined &&
        proposal !== null && proposal.protocolVersion === 1 &&
        typeof proposal.snapshotId === 'string' && !!proposal.snapshotId && Array.isArray(proposal.operations) &&
        proposal.operations.every((op: ChapterOrderOperation): boolean =>
          !!op && (op.op === 'classify' || op.op === 'moveBlock') && Array.isArray(op.ids) && op.ids.length > 0 &&
          op.ids.every((id: string): boolean => typeof id === 'string' && !!id) &&
          new Set<string>(op.ids).size === op.ids.length &&
          (op.after === undefined || typeof op.after === 'string') &&
          (op.titleRef === undefined || typeof op.titleRef === 'string') &&
          (op.assumesSameContentAs === undefined || typeof op.assumesSameContentAs === 'string') &&
          validChapterOrganizationOverride({ edition: op.edition, category: op.category, skipAutoContinue: op.skipAutoContinue }))
    }
    const ids = entry.orderedIds
    if (ids !== undefined && (!Array.isArray(ids) || ids.length < 2 || new Set<string>(ids).size !== ids.length ||
      ids.some((id: string): boolean => typeof id !== 'string' || !id))) return false
    const overrides = entry.overrides
    if (overrides === undefined) return ids !== undefined
    return version === FILE_VERSION && this.validOverrides(overrides) && Object.keys(overrides).length > 0
  }

  private validOverrides(overrides: Record<string, ChapterOrganizationOverride>): boolean {
    return overrides !== null && typeof overrides === 'object' && !Array.isArray(overrides) &&
      Object.keys(overrides).every((id: string): boolean =>
        id.length > 0 && validChapterOrganizationOverride(overrides[id]))
  }

  private key(sourceId: string, workId: string): string {
    return JSON.stringify([sourceId, workId])
  }

  private index(sourceId: string, workId: string): number {
    return this.records.findIndex((entry: SavedChapterOrder): boolean =>
      entry.sourceId === sourceId && entry.workId === workId)
  }

  saved(sourceId: string, workId: string): SavedChapterOrder | undefined {
    this.load()
    return this.records[this.index(sourceId, workId)]
  }

  draft(catalog: ReaderChapterOrderCatalog, snapshot: ChapterOrderSnapshot): string[] {
    return this.draftOrganization(catalog, snapshot).orderedIds
  }

  draftOrganization(catalog: ReaderChapterOrderCatalog, snapshot: ChapterOrderSnapshot): ChapterOrganizationDraft {
    const draft: ChapterOrganizationDraft = {
      orderedIds: snapshot.originalIds.slice(), overrides: {},
    }
    const record = this.saved(catalog.sourceId, catalog.workId)
    if (!record || catalog.scope !== 'complete' || !snapshot.complete || snapshot.duplicateIds.length > 0) return draft
    if (record.proposal === undefined) {
      if (record.orderedIds !== undefined) draft.orderedIds = rebaseChapterOrder(snapshot, record.orderedIds)
      // Project only live overrides. The next explicit save persists the pruned
      // set without writing while a reader opens or a draft is discarded.
      draft.overrides = normalizeChapterOrganizationOverrides(snapshot, record.overrides)
      return draft
    }
    const preview = previewChapterOrderProposal(snapshot, record.proposal)
    if (!preview.accepted || !preview.changed) return draft
    draft.orderedIds = preview.suggestedIds
    try {
      this.saveOrganization(catalog, snapshot.snapshotId, draft.orderedIds, draft.overrides)
    } catch (_error) {
      // Reading with the verified legacy record remains possible if migration fails.
    }
    return draft
  }

  resolve(catalog: ReaderChapterOrderCatalog): ReaderChapterOrder | undefined {
    if (catalog.scope !== 'complete' || this.saved(catalog.sourceId, catalog.workId) === undefined) return undefined
    const snapshot = createChapterOrderSnapshot(catalog.chapters, catalog)
    const draft = this.draftOrganization(catalog, snapshot)
    return resolveChapterRanks(catalog, snapshot, draft.orderedIds, draft.overrides)
  }

  resolveComic(comic: Comic, sourceOrder?: SourceChapterOrder): ReaderChapterOrder | undefined {
    const sourceId = comic.sourceRuntimeId
    const ids = comic.sourceMetadata?.sharedChapterIds
    if (!sourceId || ids === undefined || ids.length === 0 || comic.chapterCatalogDeferred === true) return undefined
    if (this.saved(sourceId, comic.id) === undefined) return undefined
    const byId = new Map<string, ReaderChapterDescriptor>()
    comic.chapters.forEach((chapter: ReaderChapterDescriptor): void => { byId.set(chapter.id, chapter) })
    if (byId.size !== comic.chapters.length) return undefined
    const ordered: ReaderChapterDescriptor[] = []
    const present = new Set<string>(ids)
    const cachedExclusions = new Set<string>(comic.sourceMetadata?.excludedChapterIds ?? [])
    let currentExclusions = cachedExclusions
    if (cachedExclusions.size > 0 && this.settingsFingerprint !== undefined) {
      try {
        if (this.settingsFingerprint(sourceId) !== comic.sourceMetadata?.settingsFingerprint) {
          currentExclusions = new Set<string>()
        }
      } catch (_error) {
        // Follow saved-detail fallback when current settings cannot be read.
      }
    }
    for (const id of ids) {
      if (currentExclusions.has(id)) continue
      const chapter = byId.get(id)
      if (chapter !== undefined) ordered.push(chapter)
      else if (!cachedExclusions.has(id)) return undefined
    }
    // Match sourceChapterDisplayRows: locally retained chapters remain in the
    // picker unless the current source explicitly excludes them. The reader
    // still derives continuation membership from the actual chapter metadata.
    byId.forEach((chapter: ReaderChapterDescriptor, id: string): void => {
      if (!currentExclusions.has(id) && !present.has(id)) ordered.push(chapter)
    })
    return this.resolve({
      sourceId: sourceId, workId: comic.id, chapters: ordered, sourceOrder: sourceOrder, scope: 'complete',
    })
  }

  apply(catalog: ReaderChapterOrderCatalog, proposal: ChapterOrderProposal): boolean {
    const snapshot = createChapterOrderSnapshot(catalog.chapters, catalog)
    const record = this.saved(catalog.sourceId, catalog.workId)
    const overrides = normalizeChapterOrganizationOverrides(snapshot, record?.overrides)
    const orderedIds = this.savedOrderIds(snapshot, record)
    const organized = chapterOrderDraftSnapshot(snapshot, snapshot.originalIds, overrides)
    const currentDraft = chapterOrderDraftSnapshot(snapshot, orderedIds, overrides)
    const input = proposal.snapshotId === currentDraft.snapshotId ? currentDraft :
      proposal.protocolVersion === 1 ? snapshot : organized
    const preview = previewChapterOrderProposal(input, proposal)
    if (!preview.accepted || !preview.changed) return false
    const combinedOverrides = chapterOrganizationMap(overrides)
    const suggestions = chapterOrganizationMap(preview.suggestedOverrides)
    for (const entry of organized.entries) {
      const suggestion = suggestions.get(entry.id)
      if (suggestion === undefined) continue
      const combined = mergeChapterOrganizationOverride(combinedOverrides.get(entry.id), suggestion)
      if (chapterOrganization(entry).skipAutoContinue && !chapterOrganization(entry, combined).skipAutoContinue) {
        return false
      }
      combinedOverrides.set(entry.id, combined)
    }
    const ids = sameChapterIds(preview.originalIds, preview.suggestedIds) ? orderedIds : preview.suggestedIds
    return this.saveOrganization(catalog, snapshot.snapshotId, ids, chapterOrganizationRecord(combinedOverrides))
  }

  saveOrder(catalog: ReaderChapterOrderCatalog, snapshotId: string, ids: string[]): boolean {
    return this.saveOrganization(catalog, snapshotId, ids, this.saved(catalog.sourceId, catalog.workId)?.overrides)
  }

  private savedOrderIds(snapshot: ChapterOrderSnapshot, record?: SavedChapterOrder): string[] {
    if (record?.orderedIds !== undefined) return rebaseChapterOrder(snapshot, record.orderedIds)
    if (record?.proposal !== undefined) {
      const preview = previewChapterOrderProposal(snapshot, record.proposal)
      if (preview.accepted) return preview.suggestedIds
    }
    return snapshot.originalIds.slice()
  }

  /** Omit a dimension to keep its current value. An explicit original
   * permutation or empty override record clears that dimension. */
  saveOrganization(catalog: ReaderChapterOrderCatalog, snapshotId: string, ids?: string[],
    overrides?: Record<string, ChapterOrganizationOverride>): boolean {
    this.load()
    if (!catalog.sourceId || !catalog.workId || catalog.scope !== 'complete') return false
    const snapshot = createChapterOrderSnapshot(catalog.chapters, catalog)
    if (snapshot.snapshotId !== snapshotId || snapshot.duplicateIds.length > 0 ||
      (ids !== undefined && (!Array.isArray(ids) || !isChapterPermutation(snapshot, ids))) ||
      (overrides !== undefined && !this.validOverrides(overrides))) return false
    const saved = this.saved(catalog.sourceId, catalog.workId)
    const orderedIds = ids ?? this.savedOrderIds(snapshot, saved)
    const normalized = normalizeChapterOrganizationOverrides(snapshot, overrides ?? saved?.overrides)
    const record: SavedChapterOrder = { sourceId: catalog.sourceId, workId: catalog.workId }
    if (!sameChapterIds(snapshot.originalIds, orderedIds)) record.orderedIds = orderedIds.slice()
    if (Object.keys(normalized).length > 0) {
      record.overrides = normalized
    }
    if (this.loadFailed) throw new Error('chapter_order_storage_unavailable')
    if (record.orderedIds === undefined && record.overrides === undefined) {
      this.restore(catalog.sourceId, catalog.workId)
      return true
    }
    const next = this.records.slice()
    const index = this.index(catalog.sourceId, catalog.workId)
    if (index === -1) next.push(record)
    else next[index] = record
    this.commit(next)
    return true
  }

  restore(sourceId: string, workId: string): void {
    this.load()
    const index = this.index(sourceId, workId)
    if (index === -1) return
    const next = this.records.slice()
    next.splice(index, 1)
    this.commit(next)
  }

  private commit(orders: SavedChapterOrder[]): void {
    if (this.path.length === 0 || this.loadFailed) throw new Error('chapter_order_storage_unavailable')
    const document: ChapterOrderDocument = { version: FILE_VERSION, orders: orders }
    const json = JSON.stringify(document)
    // Count actual bytes so thousands of ASCII IDs can round-trip under
    // the same limit that protects reads. Do not widen the storage quota.
    if (buffer.byteLength(json, 'utf-8') > MAX_DOCUMENT_BYTES) throw new Error('chapter_order_storage_limit')
    writeAppTextFile(this.path, json)
    this.records = orders
  }
}

export const chapterOrderLocalStore = new ChapterOrderLocalStore()
