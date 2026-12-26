import { fileIo as fs } from '@kit.CoreFileKit'
import { writeAppTextFile } from './AppFileTextPersistence'
import {
  ChapterOrderProposal, ChapterOrderSnapshot, ReaderChapterOrderCatalog, createChapterOrderSnapshot,
  isChapterPermutation, previewChapterOrderProposal, rebaseChapterOrder, resolveChapterRanks, sameChapterIds,
} from './ChapterOrderTidy'
import type { Comic } from './ComicModels'
import type { ReaderChapterDescriptor, ReaderChapterOrder } from './ReaderChapterSequence'
import type { SourceChapterOrder } from '../sourceRuntime/SourceChapterOrder'

interface SavedChapterOrder {
  sourceId: string
  workId: string
  proposal?: ChapterOrderProposal
  orderedIds?: string[]
}

interface ChapterOrderDocument {
  version: number
  orders: SavedChapterOrder[]
}

const FILE_VERSION: number = 2
const MAX_DOCUMENT_BYTES: number = 1024 * 1024

/** Separate app-private data. No BackupService or device sync consumer reads
 * this file. Publish changes to the in-memory reader only after atomic write. */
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

  private load(): void {
    if (this.loaded || this.path.length === 0) return
    this.loaded = true
    try {
      if (!fs.accessSync(this.path)) return
      if (fs.statSync(this.path).size > MAX_DOCUMENT_BYTES) throw new Error('chapter_order_storage_limit')
      const value = JSON.parse(fs.readTextSync(this.path, { encoding: 'utf-8' })) as ChapterOrderDocument
      if ((value?.version !== 1 && value?.version !== FILE_VERSION) || !Array.isArray(value.orders)) throw new Error('chapter_order_storage_invalid')
      const identities = new Set<string>()
      for (const entry of value.orders) {
        if (entry === null || typeof entry.sourceId !== 'string' || !entry.sourceId ||
          typeof entry.workId !== 'string' || !entry.workId || !this.validRecord(entry)) throw new Error('chapter_order_storage_invalid')
        const key = this.key(entry.sourceId, entry.workId)
        if (identities.has(key)) throw new Error('chapter_order_storage_invalid')
        identities.add(key)
      }
      this.records = value.orders
    } catch (_error) {
      // Keep damaged or newer data for recovery. Normal reading uses the source.
      this.loadFailed = true
    }
  }

  private validRecord(entry: SavedChapterOrder): boolean {
    if (entry.orderedIds !== undefined) {
      const ids = entry.orderedIds
      return entry.proposal === undefined && Array.isArray(ids) && ids.length > 1 &&
        ids.every((id: string): boolean => typeof id === 'string' && id.length > 0) &&
        new Set<string>(ids).size === ids.length
    }
    return entry.proposal !== undefined && entry.proposal !== null && typeof entry.proposal === 'object'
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
    const record = this.saved(catalog.sourceId, catalog.workId)
    if (!record || !snapshot.complete || snapshot.duplicateIds.length > 0) return snapshot.originalIds.slice()
    if (record.orderedIds !== undefined) return rebaseChapterOrder(snapshot, record.orderedIds)
    // A v1 proposal is meaningful only against its original catalog. When
    // available, migrate the verified ID result so later refreshes can rebase.
    const preview = previewChapterOrderProposal(snapshot, record.proposal ?? null)
    if (!preview.accepted || !preview.changed) return snapshot.originalIds.slice()
    try {
      this.saveOrder(catalog, snapshot.snapshotId, preview.suggestedIds)
    } catch (_error) {
      // Reading with the verified legacy record remains possible if migration fails.
    }
    return preview.suggestedIds
  }

  resolve(catalog: ReaderChapterOrderCatalog): ReaderChapterOrder | undefined {
    if (catalog.scope !== 'complete' || this.saved(catalog.sourceId, catalog.workId) === undefined) return undefined
    const snapshot = createChapterOrderSnapshot(catalog.chapters, catalog)
    return resolveChapterRanks(catalog, snapshot, this.draft(catalog, snapshot))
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
    const preview = previewChapterOrderProposal(snapshot, proposal)
    return preview.accepted && preview.changed && this.saveOrder(catalog, snapshot.snapshotId, preview.suggestedIds)
  }

  saveOrder(catalog: ReaderChapterOrderCatalog, snapshotId: string, ids: string[]): boolean {
    this.load()
    if (!catalog.sourceId || !catalog.workId || catalog.scope !== 'complete') return false
    const snapshot = createChapterOrderSnapshot(catalog.chapters, catalog)
    if (snapshot.snapshotId !== snapshotId || !isChapterPermutation(snapshot, ids)) return false
    if (sameChapterIds(snapshot.originalIds, ids)) {
      this.restore(catalog.sourceId, catalog.workId)
      return true
    }
    const record: SavedChapterOrder = { sourceId: catalog.sourceId, workId: catalog.workId, orderedIds: ids.slice() }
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
    // The document mostly stores stable IDs. Bound UTF-8 conservatively.
    if (json.length * 3 > MAX_DOCUMENT_BYTES) throw new Error('chapter_order_storage_limit')
    writeAppTextFile(this.path, json)
    this.records = orders
  }
}

export const chapterOrderLocalStore = new ChapterOrderLocalStore()
