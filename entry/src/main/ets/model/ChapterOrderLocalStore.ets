import { fileIo as fs } from '@kit.CoreFileKit'
import { writeAppTextFile } from './AppFileTextPersistence'
import {
  ChapterOrderProposal, ConfirmedChapterOrder, ReaderChapterOrderCatalog,
} from './ChapterOrderTidy'
import type { Comic } from './ComicModels'
import type { ReaderChapterDescriptor, ReaderChapterOrder } from './ReaderChapterSequence'
import type { SourceChapterOrder } from '../sourceRuntime/SourceChapterOrder'

interface SavedChapterOrder {
  sourceId: string
  workId: string
  proposal: ChapterOrderProposal
}

interface ChapterOrderDocument {
  version: number
  orders: SavedChapterOrder[]
}

const FILE_VERSION: number = 1
const MAX_DOCUMENT_BYTES: number = 1024 * 1024

/** Separate app-private data. No BackupService or device sync consumer reads
 * this file. Publish changes to the in-memory reader only after atomic write. */
class ChapterOrderLocalStore {
  private path: string = ''
  private loaded: boolean = false
  private loadFailed: boolean = false
  private records: SavedChapterOrder[] = []
  private confirmed: Map<string, ConfirmedChapterOrder> = new Map()

  configure(directory: string): void {
    const path = directory.length === 0 ? '' : directory + '/reader-chapter-orders.v1.json'
    if (path === this.path) return
    this.path = path
    this.loaded = false
    this.loadFailed = false
    this.records = []
    this.confirmed.clear()
  }

  private load(): void {
    if (this.loaded || this.path.length === 0) return
    this.loaded = true
    try {
      if (!fs.accessSync(this.path)) return
      if (fs.statSync(this.path).size > MAX_DOCUMENT_BYTES) throw new Error('chapter_order_storage_limit')
      const value = JSON.parse(fs.readTextSync(this.path, { encoding: 'utf-8' })) as ChapterOrderDocument
      if (value?.version !== FILE_VERSION || !Array.isArray(value.orders)) throw new Error('chapter_order_storage_invalid')
      const identities = new Set<string>()
      for (const entry of value.orders) {
        if (entry === null || typeof entry.sourceId !== 'string' || !entry.sourceId ||
          typeof entry.workId !== 'string' || !entry.workId || !entry.proposal ||
          typeof entry.proposal !== 'object') throw new Error('chapter_order_storage_invalid')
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

  private key(sourceId: string, workId: string): string {
    return JSON.stringify([sourceId, workId])
  }

  private index(sourceId: string, workId: string): number {
    return this.records.findIndex((entry: SavedChapterOrder): boolean =>
      entry.sourceId === sourceId && entry.workId === workId)
  }

  saved(sourceId: string, workId: string): ChapterOrderProposal | undefined {
    this.load()
    return this.records[this.index(sourceId, workId)]?.proposal
  }

  resolve(catalog: ReaderChapterOrderCatalog): ReaderChapterOrder | undefined {
    if (catalog.scope !== 'complete') return undefined
    const saved = this.saved(catalog.sourceId, catalog.workId)
    if (saved === undefined) return undefined
    return this.resolveSaved(catalog, saved)
  }

  private resolveSaved(catalog: ReaderChapterOrderCatalog, saved: ChapterOrderProposal): ReaderChapterOrder | undefined {
    const key = this.key(catalog.sourceId, catalog.workId)
    const current = this.confirmed.get(key)
    if (current !== undefined) return current.resolve(catalog)
    const confirmed = ConfirmedChapterOrder.confirm(catalog, saved)
    if (confirmed === undefined) return undefined
    this.confirmed.set(key, confirmed)
    return confirmed.resolve(catalog)
  }

  resolveComic(comic: Comic, sourceOrder?: SourceChapterOrder): ReaderChapterOrder | undefined {
    const sourceId = comic.sourceRuntimeId
    const ids = comic.sourceMetadata?.sharedChapterIds
    if (!sourceId || ids === undefined || ids.length < 2 || comic.chapterCatalogDeferred === true) return undefined
    const saved = this.saved(sourceId, comic.id)
    if (saved === undefined) return undefined
    const byId = new Map<string, ReaderChapterDescriptor>()
    comic.chapters.forEach((chapter: ReaderChapterDescriptor): void => { byId.set(chapter.id, chapter) })
    const ordered: ReaderChapterDescriptor[] = []
    for (const id of ids) {
      const chapter = byId.get(id)
      if (chapter === undefined) return undefined
      ordered.push(chapter)
    }
    return this.resolveSaved({
      sourceId: sourceId, workId: comic.id, chapters: ordered, sourceOrder: sourceOrder, scope: 'complete',
    }, saved)
  }

  apply(catalog: ReaderChapterOrderCatalog, proposal: ChapterOrderProposal): boolean {
    this.load()
    const verified = ConfirmedChapterOrder.confirm(catalog, proposal)
    if (verified === undefined) return false
    const operation = proposal.operations?.[0]
    if (operation?.ids === undefined || operation.after === undefined) return false
    const record: SavedChapterOrder = {
      sourceId: catalog.sourceId, workId: catalog.workId,
      proposal: {
        protocolVersion: proposal.protocolVersion, snapshotId: proposal.snapshotId, generation: proposal.generation,
        operations: [{ op: 'moveBlock', ids: operation.ids.slice(), after: operation.after }],
      },
    }
    const next = this.records.slice()
    const index = this.index(catalog.sourceId, catalog.workId)
    if (index === -1) next.push(record)
    else next[index] = record
    this.commit(next)
    this.confirmed.set(this.key(catalog.sourceId, catalog.workId), verified)
    return true
  }

  restore(sourceId: string, workId: string): void {
    this.load()
    const index = this.index(sourceId, workId)
    if (index === -1) return
    const next = this.records.slice()
    next.splice(index, 1)
    this.commit(next)
    this.confirmed.delete(this.key(sourceId, workId))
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
