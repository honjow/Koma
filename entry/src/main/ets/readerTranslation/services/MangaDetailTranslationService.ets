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

/** @throws A digest failure must never alias a different work. */
function cacheKey(sourceId: string, mangaId: string, data: DetailPayload, request: TextAiRequest): string {
  // A different connection must never be credited with the preceding model's output.
  const binding = request.settings
  const hash = textAiHash([data.description, JSON.stringify(data.tags)])
  return textAiHash([sourceId, mangaId, hash, data.targetLanguage, data.scope,
    binding.sourceProfileId, binding.modelId, String(binding.sourceRevision ?? 0)])
}

// Keep link destinations on the device. Never turn a model-supplied URL into a tappable link.
function maskLinks(text: string, links: string[]): string {
  if (text.includes('KOMALINK_')) throw new Error('text_ai_invalid_input')
  return text.replace(/https?:\/\/[^\s<>\])]+/gi, (url: string): string => {
    links.push(url)
    return 'KOMALINK_' + links.length + '_END'
  })
}

function restoreLinks(text: string, links: string[]): string {
  if (/https?:\/\//i.test(text)) throw new Error('text_ai_invalid_response')
  let restored = text
  for (let i = 0; i < links.length; i++) {
    const marker = 'KOMALINK_' + (i + 1) + '_END'
    if (restored.split(marker).length !== 2) throw new Error('text_ai_invalid_response')
    restored = restored.split(marker).join(links[i])
  }
  return restored
}

export class MangaDetailTranslationService {
  // The page lifecycle has access only to this local path. A miss cannot fall through to complete().
  static async cached(context: common.UIAbilityContext, sourceId: string, mangaId: string,
    input: DetailTranslationInput, options: TextAiRequestOptions = {}): Promise<DetailTranslation | undefined> {
    const request = new TextAiRequest(context, options)
    if (!request.settings.modelId || !request.settings.sourceProfileId) return undefined
    const data = payload(input, request.language, request.settings.detailTranslateScope)
    const raw = await TextAiTranslationCache.read(context, cacheKey(sourceId, mangaId, data, request))
    request.check()
    return raw ? parseDetailTranslation(raw, data) : undefined
  }

  /** @throws Invalid content, unavailable digest, stale binding or provider failure rejects the action. */
  static async translate(context: common.UIAbilityContext, sourceId: string, mangaId: string,
    input: DetailTranslationInput, options: TextAiRequestOptions = {}, force: boolean = false): Promise<DetailTranslation> {
    const request = new TextAiRequest(context, options)
    const data = payload(input, request.language, request.settings.detailTranslateScope)
    const key = cacheKey(sourceId, mangaId, data, request)
    if (!request.settings.modelId || !request.settings.sourceProfileId) throw new Error('llm_binding_not_configured')
    if (!force) {
      let cached: DetailTranslation | undefined = undefined
      try {
        const raw = await TextAiTranslationCache.read(context, key)
        if (raw) cached = parseDetailTranslation(raw, data)
      } catch (_error) {
        // A corrupt entry is a miss only on an explicit tap.
      }
      request.check()
      if (cached) return cached
    }
    const links: string[] = []
    const wire = payload(data, data.targetLanguage, data.scope)
    wire.description = maskLinks(data.description, links)
    const raw = await request.complete('Translate the nonempty description and given tags. Return ' +
      '{"description":"...","tags":{"original tag":"translation"}}. Omit absent fields. ' +
      'Keep Markdown and each KOMALINK_N_END token intact. Use original tag keys exactly. ' +
      'Omit uncertain tags. Never invent tags.', JSON.stringify(wire))
    request.check()
    const result = parseDetailTranslation(raw, data)
    if (result.description) result.description = restoreLinks(result.description, links)
    const normalized = JSON.stringify(result)
    parseDetailTranslation(normalized, data)
    try {
      await TextAiTranslationCache.write(context, key, normalized, request.cacheRevision)
    } catch (_error) {
      // Cache failures must not discard a completed translation.
    }
    request.check()
    return result
  }
}
