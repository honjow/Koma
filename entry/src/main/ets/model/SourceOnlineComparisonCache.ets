import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { SourceWorkCandidate } from './SourceWorkComparison'

const STORE: string = 'koma_source_online_compare_v1'
const KEY: string = 'onlineCompare.cache'
export const ONLINE_COMPARE_CACHE_MAX_ENTRIES: number = 32

export type OnlineCompareOutcome = 'done' | 'empty'

export interface CachedOnlineCompare {
  candidates: SourceWorkCandidate[]
  outcome: OnlineCompareOutcome
  at: number
}

function stringValue(value: Object | undefined): string {
  return typeof value === 'string' ? value : ''
}

function numberValue(value: Object | undefined): number {
  return typeof value === 'number' && Number.isFinite(value) ? value : 0
}

function normalizeCandidate(value: Object): SourceWorkCandidate | undefined {
  const row = value as Record<string, Object>
  const title = stringValue(row['title'])
  const sourceLabel = stringValue(row['sourceLabel'])
  if (title.length === 0 || sourceLabel.length === 0) return undefined
  const chapterCount = numberValue(row['chapterCount'])
  if (chapterCount < 0) return undefined
  return {
    kind: row['kind'] === 'library' ? 'library' : 'online',
    comicId: stringValue(row['comicId']),
    sourceId: stringValue(row['sourceId']),
    sourceMangaId: stringValue(row['sourceMangaId']),
    sourceMangaUrl: stringValue(row['sourceMangaUrl']),
    coverUri: stringValue(row['coverUri']),
    title,
    sourceLabel,
    chapterCount,
    matchScore: Math.max(0, numberValue(row['matchScore'])),
  }
}

function pruneOnlineCompareCache(cache: Map<string, CachedOnlineCompare>,
  maxEntries: number = ONLINE_COMPARE_CACHE_MAX_ENTRIES): Map<string, CachedOnlineCompare> {
  if (cache.size <= maxEntries) return cache
  const oldest = Array.from(cache.entries()).sort((left, right): number => left[1].at - right[1].at)
  for (let i = 0; i < oldest.length - maxEntries; i++) {
    cache.delete(oldest[i][0])
  }
  return cache
}

/**
 * Cache entries only affect presentation. Unknown or stale payloads are
 * dropped instead of being allowed to surface as comparison results.
 */
export function normalizeOnlineCompareDocument(raw: string, now: number, ttlMs: number,
  maxEntries: number = ONLINE_COMPARE_CACHE_MAX_ENTRIES): Map<string, CachedOnlineCompare> {
  const out: Map<string, CachedOnlineCompare> = new Map<string, CachedOnlineCompare>()
  if (raw.length === 0) return out
  try {
    const document = JSON.parse(raw) as Record<string, Object>
    const entries = document['entries']
    if (entries === null || entries === undefined || typeof entries !== 'object' || Array.isArray(entries)) return out
    const source = entries as Record<string, Object>
    Object.keys(source).forEach((key: string): void => {
      if (key.length === 0) return
      const item = source[key] as Record<string, Object>
      const at = numberValue(item['at'])
      if (at <= 0 || at > now + 60 * 1000 || now - at >= ttlMs) return
      const rawCandidates = item['candidates']
      if (!Array.isArray(rawCandidates)) return
      const candidates: SourceWorkCandidate[] = []
      const candidateValues = rawCandidates as Object[]
      candidateValues.forEach((value: Object): void => {
        const candidate = normalizeCandidate(value)
        if (candidate !== undefined) candidates.push(candidate)
      })
      const outcome: OnlineCompareOutcome = item['outcome'] === 'empty' ? 'empty' : 'done'
      if (outcome === 'done' && candidates.length === 0) return
      out.set(key, { candidates, outcome, at })
    })
    return pruneOnlineCompareCache(out, maxEntries)
  } catch (_) {
    return out
  }
}

export function serializeOnlineCompareCache(cache: Map<string, CachedOnlineCompare>): string {
  const entries: Record<string, Object> = {}
  cache.forEach((value: CachedOnlineCompare, key: string): void => {
    if (key.length > 0) entries[key] = value as Object
  })
  return JSON.stringify({ entries })
}

export function rememberedOnlineCompareCache(cache: Map<string, CachedOnlineCompare>, key: string,
  value: CachedOnlineCompare, maxEntries: number = ONLINE_COMPARE_CACHE_MAX_ENTRIES): Map<string, CachedOnlineCompare> {
  const next = new Map<string, CachedOnlineCompare>(cache)
  next.set(key, value)
  return pruneOnlineCompareCache(next, maxEntries)
}

/**
 * Lightweight persisted presentation cache. It never gates correctness: the
 * detail page still re-probes on an explicit refresh and all migration commits
 * re-prepare the target catalog.
 */
export class SourceOnlineComparisonCacheStore {
  private context: common.Context

  constructor(context: common.Context) { this.context = context }

  async load(now: number, ttlMs: number): Promise<Map<string, CachedOnlineCompare>> {
    try {
      const store = await preferences.getPreferences(this.context, STORE)
      const raw = await store.get(KEY, '') as string
      return normalizeOnlineCompareDocument(raw, now, ttlMs)
    } catch (_) {
      return new Map<string, CachedOnlineCompare>()
    }
  }

  async save(cache: Map<string, CachedOnlineCompare>): Promise<void> {
    try {
      const store = await preferences.getPreferences(this.context, STORE)
      await store.put(KEY, serializeOnlineCompareCache(cache))
      await store.flush()
    } catch (_) {
      // A missing or full preference store only costs a future cold comparison.
    }
  }
}

let onlineCompareCacheStore: SourceOnlineComparisonCacheStore | undefined = undefined

export async function restoreOnlineCompareCache(context: common.Context, now: number,
  ttlMs: number): Promise<Map<string, CachedOnlineCompare>> {
  onlineCompareCacheStore = new SourceOnlineComparisonCacheStore(context)
  return onlineCompareCacheStore.load(now, ttlMs)
}

export function persistOnlineCompareCache(cache: Map<string, CachedOnlineCompare>): void {
  if (onlineCompareCacheStore === undefined) return
  void onlineCompareCacheStore.save(cache)
}
