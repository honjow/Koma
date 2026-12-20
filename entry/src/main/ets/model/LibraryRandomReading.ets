import type { Comic, ComicId, ReadingProgress } from './ComicModels'
import type { HostedShelf } from './HostedShelf'
import type { LibraryStore } from './LibraryStore'

const HOUR = 60 * 60 * 1000
const RECENT_LIMIT = 10

interface RandomPick {
  id: ComicId
  at: number
}

// Both destinations share the same short memory. Keep it off disk, including
// private and incognito picks. A server refresh replaces the frame, not its host.
type ShelfOwner = LibraryStore | HostedShelf
const recentPicks = new WeakMap<ShelfOwner, RandomPick[]>()

function readingWeight(position: ReadingProgress | undefined, now: number): number {
  if (!position || !Number.isFinite(position.updatedAt) || position.updatedAt <= 0) return 1
  const days = (now - position.updatedAt) / (24 * HOUR)
  if (days <= 1) return 0.1
  if (days >= 7) return 1
  // Ease from one tenth to full weight without jumps at day boundaries.
  const t = (days - 1) / 6
  return 0.1 + 0.9 * t * t * (3 - 2 * t)
}

export function drawShelfWork(owner: ShelfOwner, works: Comic[], positions: Map<ComicId, ReadingProgress>,
  now: number = Date.now(), random: () => number = Math.random): ComicId | undefined {
  if (!works.length) return undefined
  const recent = (recentPicks.get(owner) ?? []).filter((pick: RandomPick): boolean =>
    pick.at <= now && now - pick.at < HOUR)
  const limit = Math.floor(works.length / 2)
  const excluded = new Set<ComicId>()
  for (const pick of recent) {
    if (excluded.size >= limit) break
    // Only a small pool can hit the cap. Unrelated categories must not use up its slots.
    if (limit >= recent.length || works.some((work: Comic): boolean => work.id === pick.id)) excluded.add(pick.id)
  }

  // Weighted reservoir sampling keeps only the current winner, never a shuffled shelf.
  let winner: ComicId | undefined
  let total = 0
  for (const work of works) {
    if (excluded.has(work.id)) continue
    const weight = readingWeight(positions.get(work.id), now)
    total += weight
    if (winner === undefined || random() * total < weight) winner = work.id
  }
  if (winner !== undefined) {
    const next = recent.filter((pick: RandomPick): boolean => pick.id !== winner)
    next.unshift({ id: winner, at: now })
    recentPicks.set(owner, next.slice(0, RECENT_LIMIT))
  }
  return winner
}
