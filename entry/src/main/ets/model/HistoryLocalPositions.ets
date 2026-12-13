import { Comic, ReadingProgress, needsCurrentPageOrder, needsStoredProgressLookup } from './ComicModels'

export interface HistoryPositionRequest {
  comicId: string
  chapterId: string
  pageIndex: number
  pageId?: string
  reconcile: boolean
}

export interface HistoryPositionMatch {
  found: boolean
  total?: number
  index?: number
}

type ReadHistoryPositions = (requests: HistoryPositionRequest[]) => Promise<HistoryPositionMatch[]>

// One history refresh owns this lookup. Never replace the reader's saved
// positions with a display projection or retain it for a different catalog.
export class HistoryLocalPositions {
  private readonly read: ReadHistoryPositions
  private readonly slots = new Map<Comic, number>()
  private readonly requests: HistoryPositionRequest[] = []
  private matches?: HistoryPositionMatch[] = undefined

  constructor(read: ReadHistoryPositions) {
    this.read = read
  }

  /** @throws An incomplete response cannot prove a chapter was removed. */
  prepare(positions: ReadingProgress[], works: Map<string, Comic>): Promise<void> | undefined {
    for (const position of positions) {
      const comic = works.get(position.comicId)
      if (comic === undefined || !needsStoredProgressLookup(comic)) continue
      this.slots.set(comic, this.requests.length)
      this.requests.push({ comicId: comic.id, chapterId: position.chapterId, pageId: position.pageId,
        pageIndex: position.pageIndex, reconcile: needsCurrentPageOrder(comic) })
    }
    if (this.requests.length === 0) return undefined
    return this.read(this.requests).then((matches: HistoryPositionMatch[]): void => {
      if (matches.length !== this.requests.length) throw new Error('incomplete_history_positions')
      this.matches = matches
    })
  }

  match(comic: Comic, saved: ReadingProgress): HistoryPositionMatch | undefined {
    const slot = this.slots.get(comic)
    if (slot === undefined || this.matches === undefined) return undefined
    const request = this.requests[slot]
    // A turn, reimport or catalog replacement can win the race with the
    // worker. Only reuse facts for the same book and exact lookup inputs.
    if (request.comicId !== saved.comicId || request.chapterId !== saved.chapterId ||
      request.pageIndex !== saved.pageIndex || request.pageId !== saved.pageId ||
      request.reconcile !== needsCurrentPageOrder(comic)) return undefined
    return this.matches[slot]
  }
}
