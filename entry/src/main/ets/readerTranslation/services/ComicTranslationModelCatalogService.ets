import { LlmModelRoutes } from '../model/LlmModelRoutes'
// Ported from NextE; the selected Koma source owns credentials and model discovery.
import { common } from '@kit.AbilityKit'
import { TranslationHttpIdentity } from '../constants/TranslationHttpIdentity'
import { KomaTranslationSettings } from '../KomaTranslationSettings'
import { KomaTranslationLlmSource } from '../KomaTranslationLlmSource'
import { CodexOAuthTokenSet } from '../model/CodexOAuth'
import { LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL } from '../model/LlmSourceProfile'
import { AxiosHttpClient, AxiosTextResponse } from '../network/AxiosHttpClient'
import { resolveOpenAiEndpoint } from '../network/OpenAiEndpoint'
import { ExperimentalCodexOAuthService } from './ExperimentalCodexOAuthService'

const CODEX_MODELS_URL: string =
  'https://chatgpt.com/backend-api/codex/models?client_version=1.0.0'
const MODEL_CATALOG_CONNECT_TIMEOUT_MS: number = 15000
const MODEL_CATALOG_READ_TIMEOUT_MS: number = 20000
const MODEL_CATALOG_MAX_BODY_CHARS: number = 2 * 1024 * 1024
// Some gateways already return nearly 500 entries. Keep the payload cap as well.
const MODEL_CATALOG_MAX_ENTRIES: number = 2048
const MODEL_IDENTIFIER_MAX_CHARS: number = 160

class ApiModelEntry {
  context_length?: number
  id: string = ''
}

class ApiModelsEnvelope {
  data: ApiModelEntry[] = []
}

class CodexModelEntry {
  context_window?: number
  slug: string = ''
  supported_in_api: boolean | null = null
  visibility: string = ''
  priority: number | string | null = null
}

class CodexModelsEnvelope {
  models: CodexModelEntry[] = []
}

class RankedModel {
  id: string = ''
  priority: number = 10000
}

export interface ComicModelCatalogHttpTransport {
  requestText(
    url: string,
    method: string,
    headers: Record<string, string>,
    body: string,
    connectTimeoutMs: number,
    readTimeoutMs: number,
  ): Promise<AxiosTextResponse>
}

export class DefaultComicModelCatalogHttpTransport implements ComicModelCatalogHttpTransport {
  requestText(
    url: string,
    method: string,
    headers: Record<string, string>,
    body: string,
    connectTimeoutMs: number,
    readTimeoutMs: number,
  ): Promise<AxiosTextResponse> {
    return AxiosHttpClient.requestText(
      url,
      method,
      headers,
      body,
      connectTimeoutMs,
      readTimeoutMs,
      MODEL_CATALOG_MAX_BODY_CHARS,
    )
  }
}

/** Queries each provider's account-scoped model catalog without inventing a shared static allowlist. */
export class ComicTranslationModelCatalogService {
  static async fetchSource(context: common.UIAbilityContext, sourceProfileId: string,
    transport: ComicModelCatalogHttpTransport = new DefaultComicModelCatalogHttpTransport()): Promise<string[]> {
    const settings = await KomaTranslationSettings.load(context)
    const source = settings.llmSources.find((item: KomaTranslationLlmSource): boolean =>
      item.profile.sourceProfileId === sourceProfileId)
    if (source === undefined || !source.profile.capabilities.modelCatalog) {
      throw new Error('Selected LLM source does not provide a model catalog')
    }
    return source.profile.sourceType === LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL
      ? ComicTranslationModelCatalogService.fetchCodex(context, sourceProfileId, transport, LlmModelRoutes.scope(source.profile))
      : ComicTranslationModelCatalogService.fetchApi(source, transport, context)
  }

  static parseApiModels(rawText: string, preset: string = '', context?: common.Context): string[] {
    ComicTranslationModelCatalogService.requireBoundedBody(rawText)
    const envelope: ApiModelsEnvelope = JSON.parse(rawText) as ApiModelsEnvelope
    if (!Array.isArray(envelope.data)) {
      throw new Error('Model catalog returned no data array')
    }
    ComicTranslationModelCatalogService.requireBoundedEntries(envelope.data.length)
    const models: string[] = []
    const seen: Set<string> = new Set()
    for (let index: number = 0; index < envelope.data.length; index++) {
      const item: ApiModelEntry | null = envelope.data[index]
      const id: string = item === null
        ? ''
        : ComicTranslationModelCatalogService.normalizeModelId(item.id)
      if (id.length > 0 && !seen.has(id)) {
        seen.add(id)
        models.push(id)
      }
    }
    if (preset) LlmModelRoutes.observe(preset, envelope.data, context)
    models.sort()
    return models
  }

  static parseCodexModels(rawText: string, scope: string = ''): string[] {
    ComicTranslationModelCatalogService.requireBoundedBody(rawText)
    const envelope: CodexModelsEnvelope = JSON.parse(rawText) as CodexModelsEnvelope
    if (!Array.isArray(envelope.models)) {
      throw new Error('Codex model catalog returned no models array')
    }
    ComicTranslationModelCatalogService.requireBoundedEntries(envelope.models.length)
    const ranked: RankedModel[] = []
    const windows = new Map<string, number>()
    for (let index: number = 0; index < envelope.models.length; index++) {
      const item: CodexModelEntry | null = envelope.models[index]
      if (item === null) {
        continue
      }
      const slug: string = ComicTranslationModelCatalogService.normalizeModelId(item.slug)
      const visibility: string = typeof item.visibility === 'string'
        ? item.visibility.trim().toLowerCase()
        : ''
      if (slug.length === 0 || item.supported_in_api === false ||
        visibility === 'hide' || visibility === 'hidden') {
        continue
      }
      const size = item.context_window
      if (size !== undefined && Number.isSafeInteger(size) && size > 0) {
        windows.set(slug, Math.min(windows.get(slug) ?? size, size))
      }
      if (ComicTranslationModelCatalogService.containsRanked(ranked, slug)) {
        continue
      }
      const model: RankedModel = new RankedModel()
      model.id = slug
      model.priority = ComicTranslationModelCatalogService.safePriority(item.priority)
      ranked.push(model)
    }
    ranked.sort((left: RankedModel, right: RankedModel): number => {
      if (left.priority !== right.priority) {
        return left.priority - right.priority
      }
      return left.id.localeCompare(right.id)
    })
    const models: string[] = []
    for (let index: number = 0; index < ranked.length; index++) {
      models.push(ranked[index].id)
    }
    if (scope) {
      const hints: ApiModelEntry[] = []
      windows.forEach((size: number, id: string): void => { hints.push({ id, context_length: size }) })
      LlmModelRoutes.observe(scope, hints)
    }
    return models
  }

  // The connection editor can inspect a draft before saving. Reading its
  // catalog must not change a consumer binding or remove disabled entries.
  static async fetchApi(
    source: KomaTranslationLlmSource,
    transport: ComicModelCatalogHttpTransport,
    context?: common.Context,
  ): Promise<string[]> {
    // Public catalogs can reject an empty Bearer header as invalid credentials.
    const headers: Record<string, string> = {
      'User-Agent': TranslationHttpIdentity.USER_AGENT,
      'Accept': 'application/json',
    }
    const apiKey: string = source.apiKey.trim()
    if (apiKey.length > 0) headers['Authorization'] = 'Bearer ' + apiKey
    const response: AxiosTextResponse = await transport.requestText(
      resolveOpenAiEndpoint(source.profile.baseUrl, '/models'),
      'GET',
      headers,
      '',
      MODEL_CATALOG_CONNECT_TIMEOUT_MS,
      MODEL_CATALOG_READ_TIMEOUT_MS,
    )
    if (response.statusCode !== 200) {
      throw new Error('OpenAI model catalog failed (HTTP ' + response.statusCode + ')')
    }
    return ComicTranslationModelCatalogService.parseApiModels(response.body, LlmModelRoutes.scope(source.profile), context)
  }

  private static async fetchCodex(
    context: common.UIAbilityContext,
    sourceProfileId: string,
    transport: ComicModelCatalogHttpTransport,
    scope: string,
  ): Promise<string[]> {
    let tokens: CodexOAuthTokenSet = await ExperimentalCodexOAuthService.usableSourceTokens(
      context,
      sourceProfileId,
    )
    let response: AxiosTextResponse = await ComicTranslationModelCatalogService.requestCodex(
      tokens,
      transport,
    )
    if (response.statusCode === 401) {
      tokens = await ExperimentalCodexOAuthService.usableSourceTokens(
        context,
        sourceProfileId,
        true,
      )
      response = await ComicTranslationModelCatalogService.requestCodex(tokens, transport)
    }
    if (response.statusCode !== 200) {
      throw new Error('Codex model catalog failed (HTTP ' + response.statusCode + ')')
    }
    return ComicTranslationModelCatalogService.parseCodexModels(response.body, scope)
  }

  private static requestCodex(
    tokens: CodexOAuthTokenSet,
    transport: ComicModelCatalogHttpTransport,
  ): Promise<AxiosTextResponse> {
    const headers: Record<string, string> = {
      'User-Agent': 'codex_cli_rs/0.0.0 (Koma experimental)',
      'Accept': 'application/json',
      'Authorization': 'Bearer ' + tokens.accessToken,
      'originator': 'codex_cli_rs',
    }
    if (tokens.accountId.length > 0) {
      headers['ChatGPT-Account-ID'] = tokens.accountId
    }
    return transport.requestText(
      CODEX_MODELS_URL,
      'GET',
      headers,
      '',
      MODEL_CATALOG_CONNECT_TIMEOUT_MS,
      MODEL_CATALOG_READ_TIMEOUT_MS,
    )
  }

  private static requireBoundedBody(rawText: string): void {
    if (rawText.length === 0 || rawText.length > MODEL_CATALOG_MAX_BODY_CHARS) {
      throw new Error('Model catalog response size is invalid')
    }
  }

  private static requireBoundedEntries(entryCount: number): void {
    if (entryCount > MODEL_CATALOG_MAX_ENTRIES) {
      throw new Error('Model catalog entry count is invalid')
    }
  }

  private static normalizeModelId(value: string | null | undefined): string {
    if (typeof value !== 'string') {
      return ''
    }
    const normalized: string = value.trim()
    if (normalized.length === 0 || normalized.length > MODEL_IDENTIFIER_MAX_CHARS) {
      return ''
    }
    for (let index: number = 0; index < normalized.length; index++) {
      const code: number = normalized.charCodeAt(index)
      if (code <= 31 || code === 127) {
        return ''
      }
    }
    return normalized
  }

  private static containsRanked(models: RankedModel[], id: string): boolean {
    for (let index: number = 0; index < models.length; index++) {
      if (models[index].id === id) {
        return true
      }
    }
    return false
  }

  private static safePriority(value: number | string | null): number {
    const parsed: number = typeof value === 'number' ? value : Number(value)
    return Number.isFinite(parsed) ? Math.floor(parsed) : 10000
  }
}
