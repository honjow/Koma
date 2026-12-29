import { common } from '@kit.AbilityKit'
import { TextAiRequest, TextAiRequestOptions, strictRecord, strictResponse, strictText } from './TextAiRequest'
import { TextAiTranslationCache, textAiHash } from './TextAiTranslationCache'

export interface CommentLocation { sourceId: string; mangaId: string; chapterId: string }
export interface CommentText { id: string; content: string }
export interface CommentTranslation { id: string; text: string }
export interface DiscussionPoints {
  sentiment: string
  highlights: string[]
  cautions: string[]
  spoilerMentions: string[]
}

export function parseCommentTranslations(raw: string, requested: CommentText[]): CommentTranslation[] {
  const items = strictResponse(raw, ['items'])['items']
  if (!Array.isArray(items) || items.length !== requested.length) throw new Error('text_ai_invalid_response')
  const pending = new Set<string>(requested.map((row: CommentText): string => row.id))
  const result: CommentTranslation[] = []
  for (const value of items as Object[]) {
    const item = strictRecord(value, ['id', 'text'])
    const id = strictText(item['id'], 512)
    if (!pending.delete(id)) throw new Error('text_ai_invalid_response')
    result.push({ id: id, text: strictText(item['text'], 36000) })
  }
  return result
}

function points(value: Object): string[] {
  if (!Array.isArray(value) || value.length > 8) throw new Error('text_ai_invalid_response')
  return (value as Object[]).map((item: Object): string => strictText(item, 240))
}

export function parseDiscussionPoints(raw: string): DiscussionPoints {
  const record = strictResponse(raw, ['sentiment', 'highlights', 'cautions', 'spoilerMentions'])
  const spoilers = points(record['spoilerMentions'])
  const result: DiscussionPoints = { sentiment: strictText(record['sentiment'], 160),
    highlights: points(record['highlights']), cautions: points(record['cautions']), spoilerMentions: spoilers }
  const visible = [result.sentiment].concat(result.highlights, result.cautions)
  if (spoilers.some((text: string): boolean => visible.some((line: string): boolean => line.includes(text.trim())))) {
    throw new Error('text_ai_invalid_response')
  }
  return result
}

export class SourceCommentsAiService {
  // Single and page actions share the same path. Never forward a source comment object or its replies.
  /** @throws Invalid content, unavailable digest, stale binding or provider failure rejects the action. */
  static async translate(context: common.UIAbilityContext, location: CommentLocation, visible: CommentText[],
    options: TextAiRequestOptions = {}): Promise<CommentTranslation[]> {
    if (!Array.isArray(visible) || !visible.length || visible.length > 20) throw new Error('text_ai_invalid_input')
    const request = new TextAiRequest(context, options)
    const keys = new Map<string, string>()
    const translated = new Map<string, string>()
    const missing: CommentText[] = []
    let total = 0
    for (const row of visible) {
      if (!row || typeof row.id !== 'string' || !row.id.trim() || row.id.length > 512 || keys.has(row.id) ||
        typeof row.content !== 'string' || !row.content.trim()) throw new Error('text_ai_invalid_input')
      total += row.content.length
      if (total > 12000) throw new Error('text_ai_invalid_input')
      const key = textAiHash([location.sourceId, location.mangaId, location.chapterId, row.id,
        textAiHash([row.content]), request.language])
      keys.set(row.id, key)
      const hit = TextAiTranslationCache.comment(key)
      if (hit) translated.set(row.id, hit)
      else missing.push({ id: row.id, content: row.content })
    }
    request.check()
    if (missing.length) {
      const raw = await request.complete('Translate each content. Return {"items":[{"id":"...","text":"..."}]}. ' +
        'Copy each ID exactly once. Include nothing else.', JSON.stringify(missing))
      request.check()
      const items = parseCommentTranslations(raw, missing)
      for (const item of items) {
        translated.set(item.id, item.text)
        TextAiTranslationCache.rememberComment(keys.get(item.id)!, item.text)
      }
    }
    const result: CommentTranslation[] = []
    keys.forEach((_key: string, id: string): void => { result.push({ id: id, text: translated.get(id)! }) })
    return result
  }

  // Only already visible, loaded plain text crosses this boundary. No IDs, pagination or background fetching.
  static async summarize(context: common.UIAbilityContext, visible: string[],
    options: TextAiRequestOptions = {}): Promise<DiscussionPoints> {
    if (!Array.isArray(visible) || visible.length > 50) throw new Error('text_ai_invalid_input')
    const texts: string[] = []
    let total = 0
    for (const line of visible) {
      if (typeof line !== 'string') throw new Error('text_ai_invalid_input')
      total += line.length
      if (total > 24000) throw new Error('text_ai_invalid_input')
      if (line.trim()) texts.push(line)
    }
    if (texts.length < 3) throw new Error('text_ai_too_few')
    const request = new TextAiRequest(context, options)
    const raw = await request.complete('Summarize only these comments. Return {"sentiment":"...",' +
      '"highlights":[],"cautions":[],"spoilerMentions":[]}. Sentiment up to 160 characters. ' +
      'Each array contains 0 to 8 strings up to 240 characters each. Keep all plot details and spoilers exclusively ' +
      'in spoilerMentions. Never repeat or paraphrase them in the other fields.', JSON.stringify(texts))
    request.check()
    return parseDiscussionPoints(raw)
  }
}
