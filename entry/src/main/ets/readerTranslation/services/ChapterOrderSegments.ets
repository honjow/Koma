import { buffer } from '@kit.ArkTS'
import {
  CHAPTER_ORDER_PROTOCOL_VERSION, ChapterOrderOperation, ChapterOrderProposal, ChapterOrderSnapshot,
  ChapterOrderSnapshotEntry, isChapterCategory, isChapterEdition, previewChapterOrderProposal, sameChapterIds,
} from '../../model/ChapterOrderTidy'

export const CHAPTER_ORDER_MAX_INPUT_CHARS: number = 256 * 1024

export class ChapterOrderModelError extends Error {
  readonly codes: string[]
  retryBytes?: number

  constructor(message: string, codes: string[] = []) {
    super(message)
    this.name = 'ChapterOrderModelError'
    this.codes = codes
  }
}

export interface ChapterOrderSegment {
  start: number
  end: number
  json: string
}

// Only these columns leave the device. A missing value is null (or an
// omitted trailing column), never false. No title is shortened.
function catalogRow(entry: ChapterOrderSnapshotEntry, code: string, group: string, shared: boolean): string {
  if (typeof entry.title !== 'string' ||
    (entry.continuationEligible !== undefined && typeof entry.continuationEligible !== 'boolean') ||
    (entry.edition !== undefined && !isChapterEdition(entry.edition)) ||
    (entry.category !== undefined && !isChapterCategory(entry.category)) ||
    (entry.skipAutoContinue !== undefined && typeof entry.skipAutoContinue !== 'boolean')) {
    throw new ChapterOrderModelError('Invalid catalog metadata', ['invalidSnapshot'])
  }
  if (entry.title.length > CHAPTER_ORDER_MAX_INPUT_CHARS) {
    throw new ChapterOrderModelError('Chapter exceeds input budget', ['inputTooLarge'])
  }
  const row: (string | boolean | null)[] = [code, entry.title]
  if (!shared) row.push(group, entry.continuationEligible ?? null)
  if (entry.edition !== undefined || entry.category !== undefined || entry.skipAutoContinue !== undefined) {
    row.push(entry.edition ?? null, entry.category ?? null)
    if (entry.skipAutoContinue !== undefined) row.push(entry.skipAutoContinue)
  }
  return JSON.stringify(row)
}

export function planChapterOrderSegments(snapshot: ChapterOrderSnapshot, instructions: string,
  contextLength?: number, retryBytes?: number): ChapterOrderSegment[] {
  if (!snapshot.complete || snapshot.scope !== 'complete') {
    throw new ChapterOrderModelError('Incomplete catalog', ['partialCatalogUnsupported'])
  }
  if (snapshot.duplicateIds.length) throw new ChapterOrderModelError('Duplicate IDs', ['snapshotDuplicateId'])
  const entries = snapshot.entries
  if (!entries.length) throw new ChapterOrderModelError('Empty catalog', ['emptyCatalog'])
  if (entries.length !== snapshot.originalIds.length) {
    throw new ChapterOrderModelError('Inconsistent catalog', ['invalidSnapshot'])
  }

  // Unknown windows keep the existing per-request JSON guard. Never turn
  // a guessed context into a series of paid calls. With a declared window
  // count UTF-8 bytes of the model text (no HTTP escaping) conservatively,
  // reserving 25% for reasoning/output and 512 tokens for message framing.
  const budget = contextLength === undefined ? Number.POSITIVE_INFINITY :
    Math.floor(contextLength * 0.75) - buffer.byteLength(instructions, 'utf-8') - 512
  const first = entries[0]
  const shared = entries.every((entry: ChapterOrderSnapshotEntry): boolean =>
    entry.readingGroup === first.readingGroup && entry.continuationEligible === first.continuationEligible)
  const defaults = shared ? ',"defaults":["g1",' + JSON.stringify(first.continuationEligible ?? null) + ']' : ''
  const groups = new Map<string, string>()
  const rows: string[] = []
  const bytes: number[] = []
  const seen = new Set<string>()
  entries.forEach((entry: ChapterOrderSnapshotEntry, index: number): void => {
    if (typeof entry.id !== 'string' || !entry.id || entry.id !== snapshot.originalIds[index] || seen.has(entry.id)) {
      throw new ChapterOrderModelError('Invalid chapter identity', ['invalidSnapshot'])
    }
    seen.add(entry.id)
    const group = entry.readingGroup ?? ''
    if (!groups.has(group)) groups.set(group, 'g' + String(groups.size + 1))
    const row = catalogRow(entry, 'c' + String(index + 1), groups.get(group)!, shared)
    rows.push(row)
    bytes.push(contextLength === undefined && retryBytes === undefined ? 0 : buffer.byteLength(row, 'utf-8'))
  })

  const segments: ChapterOrderSegment[] = []
  let covered = 0
  while (covered < rows.length) {
    // Include the preceding boundary in the next window. Reduce overlap
    // for large rows, but never issue a request without new coverage.
    let start = Math.max(0, covered - 4)
    let end = start
    while (start <= covered) {
      const head = '{"protocolVersion":' + CHAPTER_ORDER_PROTOCOL_VERSION + ',"start":' + (start + 1) + defaults + ',"catalog":['
      let size = head.length + 2
      let chars = head.length + 2
      end = start
      while (end < rows.length) {
        const comma = end === start ? 0 : 1
        size += bytes[end] + comma
        chars += rows[end].length + comma
        if (size > budget || chars > CHAPTER_ORDER_MAX_INPUT_CHARS) break
        // The adaptive ceiling can isolate a large title, not split it.
        // A rejected single row never offers another identical retry.
        if (retryBytes !== undefined && size > retryBytes && end > start) break
        end++
      }
      if (end > covered) {
        segments.push({ start, end, json: head + rows.slice(start, end).join(',') + ']}' })
        break
      }
      start++
    }
    if (end <= covered) throw new ChapterOrderModelError('Chapter exceeds input budget', ['inputTooLarge'])
    covered = end
  }
  return segments
}

// A boundary can be seen in at most five windows. Preserve distinct
// explanations without unbounded concatenation, including root-level doubts.
function combineNote(previous?: string, next?: string): string | undefined {
  const text = next?.trim()
  if (!text) return previous
  if (!previous) return text
  if (('\n' + previous + '\n').includes('\n' + text + '\n')) return previous
  const combined = previous + '\n' + text
  return combined.length <= 10240 ? combined : previous.endsWith('…') ? previous : previous + '…'
}

function mergeNotes(previous: ChapterOrderOperation, next: ChapterOrderOperation): void {
  if (next.reason) previous.reason = combineNote(previous.reason, next.reason)
  if (next.doubt) previous.doubt = combineNote(previous.doubt, next.doubt)
}

// Each reply refers to the original draft. Only a verified duplicate is
// redundant. Shifted rows may overlap even for independent, compatible moves.
export class ChapterOrderMerge {
  private readonly snapshot: ChapterOrderSnapshot
  private positions: Map<string, number> = new Map()
  private classified: Map<string, ChapterOrderOperation> = new Map()
  private moves: Map<string, ChapterOrderOperation> = new Map()
  private anchors: Set<string> = new Set()
  private moved: Set<string> = new Set()
  private touched: Set<number> = new Set()
  readonly proposal: ChapterOrderProposal

  constructor(snapshot: ChapterOrderSnapshot, count: number) {
    this.snapshot = snapshot
    snapshot.originalIds.forEach((id: string, index: number): void => { this.positions.set(id, index) })
    this.proposal = { protocolVersion: CHAPTER_ORDER_PROTOCOL_VERSION, snapshotId: snapshot.snapshotId,
      generation: snapshot.generation, segmentCount: count, operations: [], humanConfirmed: false }
  }

  // Never reorder steps within a reply. For interacting windows both orders
  // must pass the very same full-catalog safety checks and give the same IDs.
  private verifyOverlap(boundary: number): void {
    const all = this.proposal.operations!
    const reverse: ChapterOrderProposal = {
      protocolVersion: this.proposal.protocolVersion, snapshotId: this.proposal.snapshotId,
      generation: this.proposal.generation, segmentCount: this.proposal.segmentCount,
      operations: all.slice(boundary).concat(all.slice(0, boundary)),
    }
    const forward = previewChapterOrderProposal(this.snapshot, this.proposal)
    const swapped = previewChapterOrderProposal(this.snapshot, reverse)
    if (!forward.accepted || !swapped.accepted || !sameChapterIds(forward.suggestedIds, swapped.suggestedIds)) {
      throw new ChapterOrderModelError('Order-dependent moves', ['segmentConflict'])
    }
  }

  append(part: ChapterOrderProposal, segment: ChapterOrderSegment): void {
    if (part.doubt) {
      this.proposal.doubt = combineNote(this.proposal.doubt,
        String(segment.start + 1) + '–' + String(segment.end) + ' · ' + part.doubt)
    }
    if (!part.operations?.length && part.reason) {
      this.proposal.reason = combineNote(this.proposal.reason, part.reason)
    }
    const boundary = this.proposal.operations!.length
    const touched = new Set<number>()
    let overlap = false
    for (const op of part.operations ?? []) {
      const ids = op.ids!
      if (!op.reason && part.reason) op.reason = part.reason
      if (op.op === 'classify') {
        const fresh: string[] = []
        const duplicates = new Set<ChapterOrderOperation>()
        for (const id of ids) {
          const previous = this.classified.get(id)
          if (!previous) {
            this.classified.set(id, op)
            fresh.push(id)
          } else if (previous.edition !== op.edition || previous.category !== op.category ||
            previous.skipAutoContinue !== op.skipAutoContinue) {
            throw new ChapterOrderModelError('Conflicting classifications', ['segmentConflict'])
          } else duplicates.add(previous)
        }
        duplicates.forEach((previous: ChapterOrderOperation): void => { mergeNotes(previous, op) })
        if (!fresh.length) continue
        op.ids = fresh
      } else {
        const key = JSON.stringify([op.after!].concat(ids))
        const previous = this.moves.get(key)
        if (previous) {
          mergeNotes(previous, op)
          continue
        }
        if (this.anchors.has(op.after!) || ids.some((id: string): boolean => this.moved.has(id))) {
          throw new ChapterOrderModelError('Conflicting move targets', ['segmentConflict'])
        }
        this.moves.set(key, op)
        let first = this.positions.get(op.after!)!
        let last = first
        for (const id of ids) {
          const index = this.positions.get(id)!
          first = Math.min(first, index)
          last = Math.max(last, index)
        }
        for (let index = first; index <= last; index++) {
          if (this.touched.has(index)) overlap = true
          touched.add(index)
        }
      }
      this.proposal.operations!.push(op)
    }
    if (overlap) this.verifyOverlap(boundary)
    touched.forEach((index: number): void => { this.touched.add(index) })
    for (const op of part.operations ?? []) {
      if (op.op !== 'moveBlock') continue
      this.anchors.add(op.after!)
      op.ids!.forEach((id: string): void => { this.moved.add(id) })
    }
  }
}
