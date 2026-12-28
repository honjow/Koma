import { LlmModelRoutes } from '../model/LlmModelRoutes'
import { NetworkProbe, ProbeResponse, ProbeTransport, probeHttpError } from './LlmProbeTransport'
import { AccountStatus, accountError, credentialPath, parseQuota } from './LlmQuota'
import { util } from '@kit.ArkTS'
import { KomaTranslationLlmSource } from '../KomaTranslationLlmSource'
import { LLM_SOURCE_TYPE_OPENAI_COMPATIBLE } from '../model/LlmSourceProfile'
import { findLlmProviderPreset } from '../model/LlmProviderPresets'
import { resolveOpenAiEndpoint, applyOpenAiSessionHeader } from '../network/OpenAiEndpoint'
import { TranslationHttpIdentity } from '../constants/TranslationHttpIdentity'
import { ResponsesTextProtocol } from './ResponsesTextProtocol'
import { LlmSourceProfileContract, MAX_LLM_MODEL_ID_CHARS } from './LlmSourceProfileContract'

interface Message { role: string; content: string }
interface Choice { message?: Message }
interface Envelope extends AccountStatus {
  is_available?: boolean
  data?: Object
  models?: GeminiModel[]
  choices?: Choice[]
  status?: string
}
interface KeyInfo {
  label?: string
  usage?: number
  disabled?: boolean
  limit_remaining?: number | null
}
interface Model { id?: string }
interface GeminiModel { name?: string }
interface GoogleErrorDetail { reason?: string }
interface GoogleError { details?: GoogleErrorDetail[] }
interface ChatProbe { model: string; messages: Message[]; max_tokens: number }
interface ResponsesProbe { model: string; input: string; store: boolean; max_output_tokens: number }

// Only explicit, one-shot model tests send a POST. A public catalog proves
// reachability, never key validity. No provider response or credential is logged.
export class LlmConnectionCheck {
  private network: NetworkProbe = new NetworkProbe()

  private cancelled: boolean = false

  cancel(): void {
    this.cancelled = true
    this.network.cancel()
  }

  async run(source: KomaTranslationLlmSource, model: string = '',
    transport: ProbeTransport = this.network): Promise<string> {
    const p = source.profile
    const preset = findLlmProviderPreset(p.providerPresetId)
    if (p.sourceType !== LLM_SOURCE_TYPE_OPENAI_COMPATIBLE ||
      (p.providerPresetId && preset?.baseUrl !== p.baseUrl) ||
      /[\r\n\u0000]/.test(source.apiKey)) return 'invalid'
    try { resolveOpenAiEndpoint(p.baseUrl, '/models') } catch (_) { return 'invalid' }
    if (preset && !source.apiKey.trim()) return 'missing'
    const headers: Record<string, string> = { 'Accept': 'application/json', 'User-Agent': TranslationHttpIdentity.USER_AGENT }
    if (source.apiKey.trim()) headers['Authorization'] = 'Bearer ' + source.apiKey.trim()
    if (!model) return this.checkKey(source, headers, transport)
    let url = ''
    let body = ''
    const route = LlmModelRoutes.generation(p, model)
    const responses = route.api === 'responses'
    try {
      if (LlmSourceProfileContract.canonicalText(model, MAX_LLM_MODEL_ID_CHARS) !== model ||
        p.modelDisabled(model) || !route.api) return 'invalid'
      url = resolveOpenAiEndpoint(route.baseUrl, responses ? '/responses' : '/chat/completions')
      const prompt = 'Reply only with OK.'
      const chat: ChatProbe = { model: model, messages: [{ role: 'user', content: prompt }], max_tokens: 32 }
      const input: ResponsesProbe = { model: model, input: prompt, store: false, max_output_tokens: 32 }
      body = JSON.stringify(responses ? input : chat)
      headers['Content-Type'] = 'application/json'
      applyOpenAiSessionHeader(url, headers, (): string => util.generateRandomUUID())
    } catch (_) { return 'invalid' }
    let reply: ProbeResponse
    try {
      reply = await transport.send({ url: url, headers: headers, body: body })
    } catch (_) { return 'network' }
    const failure = probeHttpError(reply.statusCode)
    if (failure) return failure
    try {
      const result = JSON.parse(reply.body) as Envelope
      if (result.error || result.success === false) return 'rejected'
      if (result.status && result.status !== 'completed') return 'empty'
      const text = responses ? ResponsesTextProtocol.extract(reply.body, false) : result.choices?.[0]?.message?.content
      return typeof text === 'string' && text.trim().length > 0 ? 'model' : 'empty'
    } catch (_) { return 'empty' }
  }

  private async checkKey(source: KomaTranslationLlmSource, headers: Record<string, string>,
    transport: ProbeTransport): Promise<string> {
    const p = source.profile
    const id = p.providerPresetId
    const path = credentialPath(id)
    if (!path && id !== 'gemini') return this.checkCatalog(source, headers, transport)
    // run() checked the preset and its exact base URL. Never infer an account
    // endpoint from a custom hostname or place a key in the URL.
    const origin = p.baseUrl.split('/').slice(0, 3).join('/')
    let url = origin + path
    let requestHeaders = headers
    if (id === 'gemini') {
      url = origin + '/v1beta/models'
      requestHeaders = { 'Accept': 'application/json', 'User-Agent': TranslationHttpIdentity.USER_AGENT,
        'x-goog-api-key': source.apiKey.trim() }
    }
    let reply: ProbeResponse
    try {
      reply = await transport.send({ url: url, headers: requestHeaders, body: '', accountId: p.sourceProfileId })
    } catch (_) { return 'network' }
    const failure = probeHttpError(reply.statusCode)
    if (id === 'gemini' && (reply.statusCode === 400 || reply.statusCode === 403)) {
      try {
        const error = (JSON.parse(reply.body) as Envelope).error as GoogleError
        if (error?.details?.some((d: GoogleErrorDetail) => d?.reason === 'API_KEY_INVALID')) return 'auth'
      } catch (_) { return failure }
    }
    // A wallet or coding plan can be unavailable to an otherwise valid GLM
    // account. Never turn a rejected credential into a pass via another URL.
    if (failure) {
      if ((id === 'zai' || id === 'glm-cn') && (failure === 'route' || failure === 'denied')) {
        try {
          const category = accountError(id, JSON.parse(reply.body) as AccountStatus)
          if (category === 'auth' || category === 'rate') return category
        } catch (_) { /* An unavailable account endpoint may return no JSON. */ }
        return this.checkCatalog(source, headers, transport)
      }
      return failure
    }
    try {
      const result = JSON.parse(reply.body) as Envelope
      const error = accountError(id, result)
      if (error) return error
      if (id === 'gemini') {
        if (!Array.isArray(result.models)) return 'unexpected'
        if (!result.models.length) return 'emptylist'
        return result.models.every((m: GeminiModel): boolean => typeof m?.name === 'string' &&
          m.name.startsWith('models/') && m.name.length > 7) ? 'verified' : 'unexpected'
      }
      if (id === 'deepseek') {
        if (typeof result.is_available !== 'boolean') return 'unexpected'
        return result.is_available ? 'verified' : 'low'
      }
      if (id === 'openrouter') {
        const info = result.data as KeyInfo
        if (info?.disabled === true) return 'denied'
        if (typeof info?.label !== 'string' || !info.label.trim() || !Number.isFinite(info.usage)) return 'unexpected'
        if (typeof info.limit_remaining === 'number' && info.limit_remaining <= 0) return 'balance'
        return 'verified'
      }
      return parseQuota(id, reply.body).length ? 'verified' : 'unexpected'
    } catch (_) { return 'unexpected' }
  }

  private async checkCatalog(source: KomaTranslationLlmSource, headers: Record<string, string>,
    transport: ProbeTransport): Promise<string> {
    if (this.cancelled) return 'network'
    if (!source.profile.capabilities.modelCatalog) return 'manual'
    const url = resolveOpenAiEndpoint(source.profile.baseUrl, '/models')
    let reply: ProbeResponse
    try {
      reply = await transport.send({ url: url, headers: headers, body: '' })
    } catch (_) { return 'network' }
    const failure = probeHttpError(reply.statusCode)
    if (failure) return failure
    try {
      const result = JSON.parse(reply.body) as Envelope
      if (result.error || result.success === false) return 'rejected'
      if (!Array.isArray(result.data) || !(result.data as Model[]).every((item: Model): boolean =>
        typeof item?.id === 'string' && item.id.trim().length > 0)) return 'unexpected'
      if (result.data.length === 0) return 'emptylist'
    } catch (_) { return 'unexpected' }

    // A successful list alone proves nothing about the supplied key. Require
    // an explicit auth challenge for the same URL without its bearer token.
    if (!source.apiKey.trim() || this.cancelled) return 'public'
    const control: Record<string, string> = { 'Accept': 'application/json', 'User-Agent': TranslationHttpIdentity.USER_AGENT }
    try {
      const anonymous = await transport.send({ url: url, headers: control, body: '' })
      return anonymous.statusCode === 401 ? 'verified' : 'public'
    } catch (_) { return 'public' }
  }
}
