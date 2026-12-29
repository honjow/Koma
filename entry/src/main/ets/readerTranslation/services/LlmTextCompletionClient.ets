import { LlmGenerationRoute, LlmModelRoutes, RouteHint } from '../model/LlmModelRoutes'
import { common } from '@kit.AbilityKit'
import { http } from '@kit.NetworkKit'
import { buffer, util } from '@kit.ArkTS'
import type { BusinessError } from '@kit.BasicServicesKit'
import { TranslationHttpIdentity } from '../constants/TranslationHttpIdentity'
import { KomaTranslationSettings } from '../KomaTranslationSettings'
import type { KomaTranslationLlmSource } from '../KomaTranslationLlmSource'
import {
  LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL,
  LLM_SOURCE_TYPE_OPENAI_COMPATIBLE,
  LlmSourceProfile,
  allowsKeylessLlmSource,
  isLlmReasoningEffort,
} from '../model/LlmSourceProfile'
import { AxiosTextResponse } from '../network/AxiosHttpClient'
import { applyOpenAiSessionHeader, resolveOpenAiEndpoint } from '../network/OpenAiEndpoint'
import { ExperimentalCodexOAuthService } from './ExperimentalCodexOAuthService'
import { LlmSourceProfileContract, MAX_LLM_MODEL_ID_CHARS } from './LlmSourceProfileContract'
import { ResponsesTextProtocol } from './ResponsesTextProtocol'
import { LlmTextError } from './LlmTextError'

const CODEX_RESPONSES_BASE_URL: string = 'https://chatgpt.com/backend-api/codex'
const CODEX_RESPONSES_ORIGINATOR: string = 'codex_cli_rs'
const CODEX_RESPONSES_USER_AGENT: string = 'codex_cli_rs/0.0.0 (Koma experimental)'
export const LLM_TEXT_CONNECT_TIMEOUT_MS: number = 20000
export const LLM_TEXT_READ_TIMEOUT_MS: number = 120000
export const LLM_TEXT_MAX_RESPONSE_BYTES: number = 2 * 1024 * 1024

interface ResponsesInputText {
  type: string
  text: string
}

interface ResponsesInputMessage {
  role: string
  content: ResponsesInputText[]
}

interface TextReasoning {
  effort: string
}

class PublicResponsesRequestBody {
  model: string = ''
  instructions: string = ''
  input: ResponsesInputMessage[] = []
  stream: boolean = false
  store: boolean = false
  reasoning?: TextReasoning
}

class CodexResponsesRequestBody {
  model: string = ''
  instructions: string = ''
  input: ResponsesInputMessage[] = []
  tool_choice: string = 'auto'
  parallel_tool_calls: boolean = false
  store: boolean = false
  stream: boolean = true
  include: string[] = []
  reasoning?: TextReasoning
}

class ChatCompletionMessage {
  role: string = ''
  content: string = ''
}

class ChatCompletionsRequestBody {
  model: string = ''
  messages: ChatCompletionMessage[] = []
  reasoning_effort?: string
}

export interface LlmTextHttpTransport {
  requestText(
    url: string,
    method: string,
    headers: Record<string, string>,
    body: string,
    connectTimeoutMs: number,
    readTimeoutMs: number,
  ): Promise<AxiosTextResponse>
}

// The caller supplies a binding guard independent of comic translation preferences.
export class DefaultLlmTextHttpTransport implements LlmTextHttpTransport {
  private active?: http.HttpRequest

  cancel(): void {
    this.active?.destroy()
    this.active = undefined
  }

  async requestText(
    url: string,
    method: string,
    headers: Record<string, string>,
    body: string,
    connectTimeoutMs: number,
    readTimeoutMs: number,
  ): Promise<AxiosTextResponse> {
    const options: http.HttpRequestOptions = {
      method: method === 'GET' ? http.RequestMethod.GET : http.RequestMethod.POST,
      header: headers,
      extraData: body,
      expectDataType: http.HttpDataType.STRING,
      maxLimit: LLM_TEXT_MAX_RESPONSE_BYTES,
      usingCache: false,
      maxRedirects: 0,
      connectTimeout: connectTimeoutMs,
      readTimeout: readTimeoutMs,
    }
    const client = http.createHttp()
    this.active = client
    try {
      const response: http.HttpResponse = await client.request(url, options)
      const out: AxiosTextResponse = new AxiosTextResponse()
      out.statusCode = response.responseCode
      out.body = typeof response.result === 'string' ? response.result : ''
      return out
    } catch (error) {
      const code = (error as BusinessError).code
      if (code === 2300063) throw new LlmTextError('Response exceeded the SDK byte limit', ['responseTooLarge'])
      if (code === 2300028) throw new LlmTextError('Text completion transport timed out', ['timeout'])
      if (code === 2300018) throw new LlmTextError('The SDK received a partial response', ['truncatedResponse'])
      if (code === 2300052 || code === 2300008) {
        throw new LlmTextError('The SDK did not receive a usable response', ['responseUnavailable'])
      }
      throw new LlmTextError('Text completion transport failed', ['transport'])
    } finally {
      this.cancel()
    }
  }
}

/** UI source filter: text-capable sources without requiring image support. */
export function supportsTextModel(profile: LlmSourceProfile): boolean {
  if (profile.sourceType === LLM_SOURCE_TYPE_OPENAI_COMPATIBLE) {
    return LlmModelRoutes.api(profile, '').length > 0
  }
  if (profile.sourceType === LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL) {
    return profile.capabilities.responses
  }
  return false
}

/** A request or an explicitly approved series shares one frozen route and credential identity.
 * Callers own the prompt, input allowlist, cancellation lifetime and response schema. */
export class LlmTextCompletionClient {
  readonly capacity: number | undefined
  private readonly route: LlmGenerationRoute
  private readonly profile: LlmSourceProfile
  private readonly modelId: string
  private readonly hint?: RouteHint
  private readonly effort: string
  private readonly transport: LlmTextHttpTransport
  private initialKey?: string

  constructor(profile: LlmSourceProfile, modelId: string, hint: RouteHint | undefined, reasoningEffort: string,
    transport: LlmTextHttpTransport) {
    LlmSourceProfileContract.validateProfile(profile)
    if (!supportsTextModel(profile)) {
      throw new LlmTextError('Text completion is not supported by this source',
        ['unsupportedSource'])
    }
    const normalizedModel: string = LlmSourceProfileContract.canonicalText(modelId, MAX_LLM_MODEL_ID_CHARS)
    if (normalizedModel.length === 0 || normalizedModel !== modelId) {
      throw new LlmTextError('Text completion model ID is invalid', ['invalidModel'])
    }
    if (!isLlmReasoningEffort(reasoningEffort)) {
      throw new LlmTextError('Text completion thinking depth is invalid', ['invalidReasoningEffort'])
    }
    if (profile.modelDisabled(normalizedModel)) {
      throw new LlmTextError('Model disabled on this connection', ['modelDisabled'])
    }
    this.profile = profile
    this.modelId = normalizedModel
    this.hint = hint
    this.effort = reasoningEffort
    this.transport = transport
    this.capacity = LlmModelRoutes.contextLength(profile, modelId, hint)
    this.route = LlmModelRoutes.generation(profile, modelId, hint)
    if (profile.sourceType !== LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL && !this.route.api) {
      throw new LlmTextError('Unsupported model endpoint', ['invalidModel'])
    }
  }

  routeCurrent(): boolean {
    const active = LlmModelRoutes.generation(this.profile, this.modelId, this.hint)
    return active.api === this.route.api && active.baseUrl === this.route.baseUrl &&
      LlmModelRoutes.contextLength(this.profile, this.modelId, this.hint) === this.capacity
  }

  async complete(context: common.UIAbilityContext, instructions: string, input: string,
    current: () => boolean, recheckOAuth: boolean, onReady?: () => void): Promise<string> {
    const profile = this.profile
    const normalizedModel = this.modelId
    const reasoningEffort = this.effort
    const transport = this.transport
    const route = this.route
    const codex = profile.sourceType === LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL
    const settings = await KomaTranslationSettings.load(context)
    const source = settings.llmSources.find((item): boolean => item.profile.sourceProfileId === profile.sourceProfileId)
    if (!source) throw new LlmTextError('Missing connection', ['missingCredential'])
    verifySourceProfile(source, profile, normalizedModel)
    if (this.initialKey === undefined) this.initialKey = source.apiKey
    else if (this.initialKey !== source.apiKey) throw new LlmTextError('Credential changed', ['sourceChanged'])
    onReady?.()
    if (codex) {
      const tokens = await ExperimentalCodexOAuthService.usableSourceTokens(context, profile.sourceProfileId)
      if (tokens.accessToken.length === 0) {
        throw new LlmTextError('Codex credential is missing', ['missingCredential'])
      }
      if (recheckOAuth) {
        // Token refresh may yield to an explicit sign-out or account switch.
        const latest = await KomaTranslationSettings.load(context)
        const active = latest.llmSources.find(item => item.profile.sourceProfileId === profile.sourceProfileId)
        if (!active) throw new LlmTextError('Connection removed', ['sourceChanged'])
        verifySourceProfile(active, profile, normalizedModel)
      }
      const accountId: string = tokens.accountId.length > 0
        ? tokens.accountId
        : ExperimentalCodexOAuthService.extractAccountId(tokens.accessToken)
      const requestBody: string = JSON.stringify(buildCodexResponsesBody(normalizedModel, input, instructions, reasoningEffort))
      const response: AxiosTextResponse = await sendOnce(
        transport,
        CODEX_RESPONSES_BASE_URL + '/responses',
        codexHeaders(tokens.accessToken, accountId),
        requestBody,
        current,
      )
      return extractResponsesText(response.body, true)
    } else {
      if (source.apiKey.trim().length === 0 && !allowsKeylessLlmSource(source.profile)) {
        throw new LlmTextError('LLM source credential is missing', ['missingCredential'])
      }
      const responses = route.api === 'responses'
      const requestBody = JSON.stringify(responses ?
        buildPublicResponsesBody(normalizedModel, input, instructions, reasoningEffort) :
        buildChatCompletionsBody(normalizedModel, input, instructions, reasoningEffort))
      const endpoint = configuredEndpoint(route.baseUrl, responses ? '/responses' : '/chat/completions')
      const response: AxiosTextResponse = await sendOnce(
        transport,
        endpoint,
        publicHeaders(source.apiKey, endpoint),
        requestBody,
        current,
        profile.providerPresetId,
      )
      return responses ? extractResponsesText(response.body, false) : extractChatCompletionsText(response.body)
    }
  }
}

function verifySourceProfile(source: KomaTranslationLlmSource, profile: LlmSourceProfile, modelId: string): void {
  if (source.profile.modelDisabled(modelId)) {
    throw new LlmTextError('Model disabled on this connection', ['modelDisabled'])
  }
  if (source.profile.sourceRevision !== profile.sourceRevision ||
    source.profile.sourceType !== profile.sourceType ||
    source.profile.providerPresetId !== profile.providerPresetId ||
    source.profile.baseUrl !== profile.baseUrl ||
    source.profile.requestIdentity() !== profile.requestIdentity()) {
    throw new LlmTextError('Text completion source configuration changed',
      ['sourceChanged'])
  }
}

function buildPublicResponsesBody(model: string, input: string, instructions: string,
  reasoningEffort: string): PublicResponsesRequestBody {
  const body: PublicResponsesRequestBody = new PublicResponsesRequestBody()
  body.model = model
  body.instructions = instructions
  body.input = [userMessage(input)]
  if (reasoningEffort) body.reasoning = { effort: reasoningEffort }
  return body
}

function buildCodexResponsesBody(model: string, input: string, instructions: string,
  reasoningEffort: string): CodexResponsesRequestBody {
  const body: CodexResponsesRequestBody = new CodexResponsesRequestBody()
  body.model = model
  body.instructions = instructions
  body.input = [userMessage(input)]
  if (reasoningEffort) body.reasoning = { effort: reasoningEffort }
  return body
}

function buildChatCompletionsBody(model: string, input: string, instructions: string,
  reasoningEffort: string): ChatCompletionsRequestBody {
  const body: ChatCompletionsRequestBody = new ChatCompletionsRequestBody()
  body.model = model
  const systemMessage: ChatCompletionMessage = new ChatCompletionMessage()
  systemMessage.role = 'system'
  systemMessage.content = instructions
  const userContent: ChatCompletionMessage = new ChatCompletionMessage()
  userContent.role = 'user'
  userContent.content = input
  body.messages = [systemMessage, userContent]
  if (reasoningEffort) body.reasoning_effort = reasoningEffort
  return body
}

function userMessage(input: string): ResponsesInputMessage {
  return {
    role: 'user',
    content: [{ type: 'input_text', text: input }],
  }
}

function configuredEndpoint(baseUrl: string, route: '/responses' | '/chat/completions'): string {
  try {
    return resolveOpenAiEndpoint(baseUrl, route)
  } catch (error) {
    throw new LlmTextError((error as Error).message, ['invalidBaseUrl'])
  }
}

function publicHeaders(apiKey: string, endpoint: string): Record<string, string> {
  const headers: Record<string, string> = {
    'User-Agent': TranslationHttpIdentity.USER_AGENT,
    'Accept': 'application/json',
    'Content-Type': 'application/json',
  }
  const token: string = apiKey.trim()
  if (token.length > 0) {
    headers['Authorization'] = 'Bearer ' + token
  }
  applyOpenAiSessionHeader(endpoint, headers, () => util.generateRandomUUID(true))
  return headers
}

function codexHeaders(accessToken: string, accountId: string): Record<string, string> {
  const headers: Record<string, string> = {
    'User-Agent': CODEX_RESPONSES_USER_AGENT,
    'Accept': 'text/event-stream',
    'Content-Type': 'application/json',
    'Authorization': 'Bearer ' + accessToken,
    'originator': CODEX_RESPONSES_ORIGINATOR,
  }
  if (accountId.length > 0) {
    headers['ChatGPT-Account-ID'] = accountId
  }
  return headers
}

interface ProviderErrorBody {
  error?: ProviderErrorDetail
}

interface ProviderErrorDetail {
  code?: number | string
}

// Only exact pairs from https://docs.bigmodel.cn/cn/api/api-code may reach UI/logs.
export function knownGlmError(status: string, code: string): boolean {
  if (status === '400') {
    return ['1210', '1211', '1212', '1213', '1214', '1215', '1221', '1222', '1261', '1301'].includes(code)
  }
  return status === '429' &&
    ['1113', '1302', '1305', '1308', '1309', '1310', '1311', '1313', '1314', '1315', '1316'].includes(code)
}

function textHttpCode(response: AxiosTextResponse, presetId: string): string {
  const status = response.statusCode
  const fallback = 'http_' + String(status)
  // validateProfile checks the preset URL and verifySourceProfile checks the saved binding.
  // A custom URL (even the same one) never opts in.
  if (status !== 400 && status !== 413 && status !== 422 && status !== 429) return fallback
  try {
    if (typeof response.body !== 'string' || buffer.byteLength(response.body, 'utf-8') > LLM_TEXT_MAX_RESPONSE_BYTES) {
      return fallback
    }
    const body = JSON.parse(response.body) as ProviderErrorBody
    const code = body?.error?.code
    if (status !== 429 && code === 'context_length_exceeded') return fallback + '_context'
    if (presetId !== 'glm-cn') return fallback
    if (typeof code !== 'number' && typeof code !== 'string') return fallback
    if (knownGlmError(String(status), String(code))) return fallback + '_glm_' + String(code)
  } catch (_error) {
    // Never forward JSON diagnostics, provider messages or identifiers.
  }
  return fallback
}

async function sendOnce(
  transport: LlmTextHttpTransport,
  url: string,
  headers: Record<string, string>,
  body: string,
  bindingCurrent?: () => boolean,
  presetId: string = '',
): Promise<AxiosTextResponse> {
  // Credential lookup can yield before this point. Check immediately before each send.
  if (bindingCurrent !== undefined && !bindingCurrent()) {
    throw new LlmTextError('Text completion binding was changed', ['sourceChanged'])
  }
  let response: AxiosTextResponse
  try {
    response = await transport.requestText(
      url,
      'POST',
      headers,
      body,
      LLM_TEXT_CONNECT_TIMEOUT_MS,
      LLM_TEXT_READ_TIMEOUT_MS,
    )
  } catch (error) {
    if (error instanceof LlmTextError) throw error
    throw new LlmTextError('Text completion model transport failed', ['transport'])
  }
  if (response.statusCode !== 200) {
    throw new LlmTextError('Text completion model request failed (HTTP ' +
      String(response.statusCode) + ')', [textHttpCode(response, presetId)])
  }
  if (buffer.byteLength(response.body, 'utf-8') > LLM_TEXT_MAX_RESPONSE_BYTES) {
    throw new LlmTextError('Text completion model response is too large', ['responseTooLarge'])
  }
  return response
}

interface TextIncompleteDetails {
  reason?: string
}

interface TextResponsesStatus {
  code?: string
  status?: string
  incomplete_details?: TextIncompleteDetails
  error?: Object
}

interface TextResponsesEvent extends TextResponsesStatus {
  type?: string
  response?: TextResponsesStatus
}

function checkResponsesStatus(status?: TextResponsesStatus, eventType: string = ''): void {
  if ((status?.error as ProviderErrorDetail)?.code === 'context_length_exceeded' ||
    (eventType === 'error' && status?.code === 'context_length_exceeded')) {
    throw new LlmTextError('Model context exceeded', ['contextExceeded'])
  }
  if (eventType === 'response.incomplete' || status?.status === 'incomplete') {
    const reason = status?.incomplete_details?.reason
    if (reason === 'max_output_tokens' || reason === 'max_tokens' || reason === 'length') {
      throw new LlmTextError('Responses output reached its token limit', ['truncatedResponse'])
    }
    throw new LlmTextError('Responses generation was incomplete', ['responseUnfinished'])
  }
  if (eventType === 'error' || eventType === 'response.error' ||
    eventType === 'response.failed' || eventType === 'response.cancelled' ||
    status?.status === 'failed' || status?.status === 'cancelled' || status?.status === 'in_progress' ||
    status?.status === 'queued' || (status?.error !== undefined && status.error !== null)) {
    throw new LlmTextError('Responses generation did not complete', ['responseUnfinished'])
  }
}

/** Reject explicit incomplete or failed generation before the shared text
 * extractor can treat buffered output as a completed chapter proposal. */
function extractResponsesText(body: string, streaming: boolean): string {
  try {
    const text = body.trim()
    const eventStream = !text.startsWith('{') && (streaming || /^(?:data:|event:|:)/.test(text))
    if (!eventStream) {
      checkResponsesStatus(JSON.parse(text) as TextResponsesStatus)
      return ResponsesTextProtocol.extract(text, false)
    }
    let receivedEvent = false
    let ended = false
    let completed: TextResponsesStatus | undefined
    for (const line of text.split(/\r?\n/)) {
      const data = line.trim()
      if (!data.startsWith('data:')) continue
      const payload = data.slice(5).trim()
      if (!payload) continue
      if (payload === '[DONE]') {
        ended = true
        continue
      }
      const event = JSON.parse(payload) as TextResponsesEvent
      receivedEvent = true
      if (event.type === 'response.completed' || event.type === 'response.incomplete' ||
        event.type === 'response.failed' || event.type === 'response.cancelled' ||
        event.type === 'error' || event.type === 'response.error') {
        checkResponsesStatus(event.response ?? event, event.type)
      }
      if (event.type === 'response.completed') {
        ended = true
        completed = event.response
      }
    }
    if (receivedEvent && !ended) {
      throw new LlmTextError('Responses stream ended without a completion event', ['responseUnfinished'])
    }
    try {
      return ResponsesTextProtocol.extract(text, true)
    } catch (_error) {
      if (completed !== undefined) return ResponsesTextProtocol.extract(JSON.stringify(completed), false)
      throw new LlmTextError('Responses stream did not provide usable output', ['responseUnavailable'])
    }
  } catch (error) {
    if (error instanceof LlmTextError) throw error
    throw new LlmTextError('Responses did not provide usable output', ['responseUnavailable'])
  }
}

function extractChatCompletionsText(body: string): string {
  if (body.length === 0 || body.length > LLM_TEXT_MAX_RESPONSE_BYTES) {
    throw new LlmTextError('Chat completions response size is invalid', ['responseUnavailable'])
  }
  let parsed: Object | null = null
  try {
    parsed = JSON.parse(body) as Object | null
  } catch (_error) {
    throw new LlmTextError('Chat completions response is not valid JSON', ['responseUnavailable'])
  }
  if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) {
    throw new LlmTextError('Chat completions response is invalid', ['responseUnavailable'])
  }
  const record: Record<string, Object> = parsed as Record<string, Object>
  if (record['error'] !== undefined && record['error'] !== null) {
    if ((record['error'] as ProviderErrorDetail).code === 'context_length_exceeded') {
      throw new LlmTextError('Model context exceeded', ['contextExceeded'])
    }
    throw new LlmTextError('Chat completions generation did not complete', ['responseUnfinished'])
  }
  const choicesValue: Object = record['choices']
  if (!Array.isArray(choicesValue)) {
    throw new LlmTextError('Chat completions response has no choices', ['responseUnavailable'])
  }
  const choices: Object[] = choicesValue as Object[]
  if (choices.length === 0) {
    throw new LlmTextError('Chat completions response has no choices', ['responseUnavailable'])
  }
  const first: Object = choices[0]
  if (first === null || typeof first !== 'object' || Array.isArray(first)) {
    throw new LlmTextError('Chat completions response choice is invalid', ['responseUnavailable'])
  }
  const choice = first as Record<string, Object>
  if (choice['finish_reason'] === 'length') {
    throw new LlmTextError('Chat completions output reached its token limit', ['truncatedResponse'])
  }
  if (choice['finish_reason'] === 'content_filter') {
    throw new LlmTextError('Chat completions generation did not complete', ['responseUnfinished'])
  }
  const messageValue: Object = choice['message']
  if (messageValue === null || messageValue === undefined || typeof messageValue !== 'object' ||
    Array.isArray(messageValue)) {
    throw new LlmTextError('Chat completions response message is invalid', ['responseUnavailable'])
  }
  const content: Object = (messageValue as Record<string, Object>)['content']
  if (typeof content !== 'string' || content.trim().length === 0) {
    throw new LlmTextError('Chat completions response content is invalid', ['responseUnavailable'])
  }
  return content as string
}
