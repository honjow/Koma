import { common } from '@kit.AbilityKit'
import { buffer, taskpool, util } from '@kit.ArkTS'
import { fileIo as fs } from '@kit.CoreFileKit'
import { sha256Hex } from '../../Sha256'
import { writeAppTextFile } from '../../model/AppFileTextPersistence'
import { CacheStat } from './CacheStat'

interface CachedTranslation { key: string; value: string }

/** @throws Digest failures stop the request rather than using a shared fallback identity. */
export function textAiHash(parts: string[]): string {
  return sha256Hex(new util.TextEncoder().encodeInto(JSON.stringify(parts)))
}

// One atomic, newest-first file. Parse, trim by actual UTF-8 bytes and publish off the UI thread.
@Concurrent
function accessTranslations(path: string, key: string, value: string): string {
  const maxBytes = 4 * 1024 * 1024
  let entries: CachedTranslation[] = []
  try {
    if (fs.accessSync(path) && fs.statSync(path).size <= maxBytes) {
      const data = JSON.parse(fs.readTextSync(path, { encoding: 'utf-8' })) as CachedTranslation[]
      if (Array.isArray(data)) entries = data.filter((item: CachedTranslation): boolean =>
        !!item && typeof item.key === 'string' && typeof item.value === 'string')
    }
  } catch (_error) {
    // A damaged cache has no authority. A future successful translation can replace it.
  }
  const index = entries.findIndex((item: CachedTranslation): boolean => item.key === key)
  const hit = index < 0 ? '' : entries.splice(index, 1)[0].value
  if (!value && (!hit || index === 0)) return hit
  entries.unshift({ key: key, value: value || hit })
  let bytes = 2
  const rows: string[] = []
  for (const item of entries) {
    const row = JSON.stringify(item)
    bytes += buffer.byteLength(row, 'utf-8') + (rows.length ? 1 : 0)
    if (bytes > maxBytes || rows.length >= 500) break
    rows.push(row)
  }
  try {
    writeAppTextFile(path, '[' + rows.join(',') + ']')
  } catch (_error) {
    // A failed LRU touch must not turn a hit into another paid request.
  }
  return hit
}

export class TextAiTranslationCache {
  private static chain: Promise<void> = Promise.resolve()
  private static generation: number = 0
  private static comments: Map<string, string> = new Map()

  static get revision(): number { return TextAiTranslationCache.generation }
  private static path(context: common.Context): string { return context.cacheDir + '/text-ai-cache.v1.json' }

  private static queue<T>(run: () => Promise<T>): Promise<T> {
    const next = TextAiTranslationCache.chain.then(run)
    TextAiTranslationCache.chain = next.then((): void => {}, (): void => {})
    return next
  }

  static read(context: common.Context, key: string): Promise<string> {
    const path = TextAiTranslationCache.path(context)
    return TextAiTranslationCache.queue(async (): Promise<string> =>
      await taskpool.execute(accessTranslations, path, key, '') as string)
  }

  static write(context: common.Context, key: string, value: string, revision: number): Promise<void> {
    const path = TextAiTranslationCache.path(context)
    return TextAiTranslationCache.queue(async (): Promise<void> => {
      if (revision === TextAiTranslationCache.generation) await taskpool.execute(accessTranslations, path, key, value)
    })
  }

  static comment(key: string): string | undefined {
    const value = TextAiTranslationCache.comments.get(key)
    if (value !== undefined) TextAiTranslationCache.rememberComment(key, value)
    return value
  }

  static rememberComment(key: string, text: string): void {
    const cache = TextAiTranslationCache.comments
    cache.delete(key)
    cache.set(key, text)
    if (cache.size > 200) cache.delete(cache.keys().next().value)
  }

  static stat(context: common.Context): Promise<CacheStat> {
    const path = TextAiTranslationCache.path(context)
    return TextAiTranslationCache.queue(async (): Promise<CacheStat> => {
      const stat = new CacheStat()
      for (const file of [path, path + '.tmp']) {
        if (await fs.access(file)) {
          stat.count++
          stat.bytes += (await fs.stat(file)).size
        }
      }
      return stat
    })
  }

  static clear(context: common.Context): Promise<void> {
    TextAiTranslationCache.generation++
    TextAiTranslationCache.comments.clear()
    const path = TextAiTranslationCache.path(context)
    return TextAiTranslationCache.queue(async (): Promise<void> => {
      for (const file of [path, path + '.tmp']) {
        if (await fs.access(file)) await fs.unlink(file)
      }
    })
  }
}
