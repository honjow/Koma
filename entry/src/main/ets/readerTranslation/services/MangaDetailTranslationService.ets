import { common } from '@kit.AbilityKit'
import { DetailTranslateScope } from './TextAiSettings'
import { TextAiRequest, TextAiRequestOptions, strictRecord, strictResponse, strictText } from './TextAiRequest'
import { TextAiTranslationCache, textAiHash } from './TextAiTranslationCache'

export interface DetailTranslationInput {
  description: string
  tags: string[]
}
interface DetailPayload extends DetailTranslationInput {
  targetLanguage: string
  scope: DetailTranslateScope
}
export interface DetailTranslation {
  description?: string
  tags?: Record<string, string>
}

function payload(input: DetailTranslationInput, language: string, scope: DetailTranslateScope): DetailPayload {
  const tags = scope === 'synopsis_only' ? [] : input.tags
  if (typeof input.description !== 'string' || input.description.length > 8000 || !Array.isArray(tags) ||
    tags.length > 60 || tags.some((tag: string): boolean => typeof tag !== 'string' || !tag.trim() || tag.length > 120) ||
    (!input.description.trim() && !tags.length)) throw new Error('text_ai_invalid_input')
  return { description: input.description, tags: tags.slice(), targetLanguage: language, scope: scope }
}

export function parseDetailTranslation(raw: string, input: DetailTranslationInput): DetailTranslation {
  const record = strictResponse(raw, ['description', 'tags'])
  const result: DetailTranslation = {}
  if (input.description.trim()) result.description = strictText(record['description'], 24000)
  else if (record['description'] !== undefined) throw new Error('text_ai_invalid_response')
  if (!input.tags.length) {
    if (record['tags'] !== undefined) throw new Error('text_ai_invalid_response')
    return result
  }
  const tags = record['tags'] === undefined ? {} as Record<string, Object> : strictRecord(record['tags'], input.tags)
  const keys = Object.keys(tags)
  if (!result.description && record['tags'] === undefined) throw new Error('text_ai_invalid_response')
  // Arbitrary tag names, including "__proto__", are data. Never assign them to an object's prototype.
  const pairs: string[] = []
  for (const key of new Set<string>(input.tags)) {
    const value = keys.includes(key) ? tags[key] : ''
    if (typeof value !== 'string' || value.length > 360) throw new Error('text_ai_invalid_response')
    const text = value.trim() ? value : key
    pairs.push(JSON.stringify(key) + ':' + JSON.stringify(text))
  }
  result.tags = JSON.parse('{' + pairs.join(',') + '}') as Record<string, string>
  return result
}

export class MangaDetailTranslationService {
  /** @throws Invalid content, unavailable digest, stale binding or provider failure rejects the action. */
  static async translate(context: common.UIAbilityContext, sourceId: string, mangaId: string,
    input: DetailTranslationInput, options: TextAiRequestOptions = {}): Promise<DetailTranslation> {
    const request = new TextAiRequest(context, options)
    const data = payload(input, request.language, request.settings.detailTranslateScope)
    const hash = textAiHash([data.description, JSON.stringify(data.tags)])
    const key = textAiHash([sourceId, mangaId, hash, data.targetLanguage, data.scope])
    let cached: DetailTranslation | undefined = undefined
    try {
      const raw = await TextAiTranslationCache.read(context, key)
      if (raw) cached = parseDetailTranslation(raw, data)
    } catch (_error) {
      // A corrupt or evicted local entry is a miss on this explicit tap.
    }
    request.check()
    if (cached) return cached
    const raw = await request.complete('Translate the nonempty description and given tags. Return ' +
      '{"description":"...","tags":{"original tag":"translation"}}. Omit absent fields. ' +
      'Use original tag keys exactly. Omit uncertain tags. Never invent tags.', JSON.stringify(data))
    request.check()
    const result = parseDetailTranslation(raw, data)
    try {
      await TextAiTranslationCache.write(context, key, raw, request.cacheRevision)
    } catch (_error) {
      // Cache failures must not discard a completed translation.
    }
    request.check()
    return result
  }
}
