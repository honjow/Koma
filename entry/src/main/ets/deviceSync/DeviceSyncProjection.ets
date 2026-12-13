import { collections } from '@kit.ArkTS'
import { smartCategoryStorageId, syncKey } from './DeviceSyncData'
import type { SyncLocalCategory, SyncProjection, SyncResumeProof } from './DeviceSyncShelfApply'

// Invalid projections must still abort a receipt-only commit, even if no owner changed.
export function readSyncProjection(json: string | null, aliases?: Map<string, string>): SyncProjection {
  if (json === undefined || json === null) {
    return { categories: [], blockedShelf: [], readingProofs: [], acceptedQueries: [],
      receivedQueries: [], subscriptions: [] }
  }
  let projection: SyncProjection
  try {
    projection = JSON.parse(json) as SyncProjection
    if (!Array.isArray(projection.categories)) throw new Error('sync_local_state_invalid')
  } catch (_error) {
    console.error('[Sync] step=projection_parse_failed')
    throw new Error('sync_local_state_invalid')
  }
  return applyProjectionAliases(projection, aliases)
}

export function applyProjectionAliases(projection: SyncProjection, aliases?: Map<string, string>): SyncProjection {
  if (aliases === undefined) return projection
  for (const row of projection.categories) {
    if (row.local.startsWith('smart:')) {
      row.local = smartCategoryStorageId(row.local)
      continue
    }
    if (row.mergedInto !== undefined) row.mergedInto = aliases.get(row.mergedInto) ?? row.mergedInto
    const id = aliases.get(row.local)
    if (id === undefined) continue
    if (row.shared === id || row.localOnly) {
      row.local = id
      row.mergedInto = undefined
    } else {
      row.mergedInto = id
    }
  }
  return projection
}

export interface SyncProjectionLookup {
  categories: SyncLocalCategory[]
  blocked: collections.Set<string>
  kept: collections.Set<string>
  received: collections.Set<string>
}

export interface ReceivedReadingEdit {
  comicId: string
  chapterId?: string
  received: boolean
}

// The caller has already resolved duplicates in wire order. Work receipts
// and chapter receipts have distinct keys, including when either is cleared.
function applyReadingReceipts(projection: SyncProjection, chunks: string[]): void {
  const chapters = new Set<string>()
  const works = new Set<string>()
  const proofs: SyncResumeProof[] = []
  const recent: string[] = []
  for (const chunk of chunks) {
    for (const edit of JSON.parse(chunk) as ReceivedReadingEdit[]) {
      if (edit.chapterId === undefined) {
        works.add(edit.comicId)
        if (edit.received) recent.push(edit.comicId)
      } else {
        chapters.add(syncKey([edit.comicId, edit.chapterId]))
        if (edit.received) proofs.push({ comicId: edit.comicId, chapterId: edit.chapterId, received: true })
      }
    }
  }
  if (chapters.size > 0) {
    projection.readingProofs = projection.readingProofs.filter((row: SyncResumeProof): boolean =>
      !chapters.has(syncKey([row.comicId, row.chapterId]))).concat(proofs)
  }
  if (works.size > 0) {
    projection.receivedRecent = (projection.receivedRecent ?? []).filter((id: string): boolean => !works.has(id)).concat(recent)
  }
}

/** Single-part keys mean recent work, pairs mean an exact received position.
 * @throws 投影或共享集合不可用时禁止发布不完整的索引。 */
export function projectionLookup(projection: SyncProjection): SyncProjectionLookup {
  if (!Array.isArray(projection.categories) || !Array.isArray(projection.readingProofs) ||
    !Array.isArray(projection.blockedShelf)) throw new Error('sync_local_state_invalid')
  const received = new collections.Set<string>()
  for (const row of projection.readingProofs) {
    if (row.received === true) received.add(syncKey([row.comicId, row.chapterId]))
  }
  for (const id of projection.receivedRecent ?? []) received.add(syncKey([id]))
  const kept = new collections.Set<string>()
  for (const entry of projection.keptShelfDetails ?? []) kept.add(entry.id)
  const blocked = new collections.Set<string>()
  for (const id of projection.blockedShelf) blocked.add(id)
  return { categories: projection.categories, blocked, kept, received }
}

export interface ProjectionRequest {
  raw: string | null
  aliases?: Map<string, string>
  checkCategories: boolean
  keepText: boolean
  receipts: string[]
  buildLookup: boolean
}

export interface CommitProjection {
  text: string
  repairCategories: boolean
  changed: boolean
  lookup?: SyncProjectionLookup
}

/** Pure reading sync can validate the file, apply incoming positions and build
 * the next lookup from one parse. A shelf merge needs its intermediate text
 * in group order. Compare only the normalized content.
 * @throws 投影解析、合并和构建索引失败时终止本轮提交。 */
export function prepareProjection(request: ProjectionRequest): CommitProjection {
  const projection = readSyncProjection(request.raw, request.aliases)
  // Older clients can require a category repair even with an empty diff.
  const repair = request.checkCategories && projection.categories.some((row: SyncLocalCategory): boolean =>
    !row.local.startsWith('smart:') && row.mergedInto === undefined && row.originalName !== undefined &&
      row.originalName !== row.displayedName)
  if (request.receipts.length === 0) {
    return { text: request.keepText || repair ? JSON.stringify(projection) : '', repairCategories: repair, changed: false }
  }
  const before = request.keepText ? undefined : JSON.stringify(projection)
  applyReadingReceipts(projection, request.receipts)
  const text = JSON.stringify(projection)
  const changed = before !== undefined && before !== text
  return { text: request.keepText || changed ? text : '', repairCategories: repair, changed,
    lookup: changed && request.buildLookup ? projectionLookup(projection) : undefined }
}
