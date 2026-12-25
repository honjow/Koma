// Offline protocol tests for the chapter-order model service. Real ArkTS
// service, real chapter-order validation and real Responses text extraction
// run through the same transpile loader style as test_chapter_order_tidy.cjs.
const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const base = path.join(__dirname, '../entry/src/main/ets')

function loadModel(relativePath, deps) {
  const source = fs.readFileSync(path.join(base, relativePath), 'utf8')
  const js = ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
  }).outputText
  const exported = {}
  new Function('exports', 'require', js)(exported, id => {
    if (id.endsWith('/LlmModelRoutes')) return testModelRoutes
    if (Object.prototype.hasOwnProperty.call(deps, id)) return deps[id]
    throw new Error(`Unexpected runtime dependency ${id} in ${relativePath}`)
  })
  return exported
}

const testModelRoutes = loadModel('readerTranslation/model/LlmModelRoutes.ets', {
  '@kit.ArkData': {}, '../network/OpenAiEndpoint': loadModel('readerTranslation/network/OpenAiEndpoint.ets', {}),
})
const sortOrder = loadModel('model/ChapterSortOrder.ets', {})
const reading = loadModel('model/ReaderChapterSequence.ets', { './ChapterSortOrder': sortOrder })
const tidy = loadModel('model/ChapterOrderTidy.ets', { './ReaderChapterSequence': reading })
const llmProfile = loadModel('readerTranslation/model/LlmSourceProfile.ets', {
  '@kit.ArkTS': { util: { generateRandomUUID: () => '00000000-0000-0000-0000-000000000000' } },
})
const contract = loadModel('readerTranslation/services/LlmSourceProfileContract.ets', {
    '../model/LlmProviderPresets': loadModel('readerTranslation/model/LlmProviderPresets.ets', {
      '../network/OpenAiEndpoint': loadModel('readerTranslation/network/OpenAiEndpoint.ets', {}),
    }),
    '../model/LlmSourceProfile': llmProfile,
})
const responsesProtocol = loadModel('readerTranslation/services/ResponsesTextProtocol.ets', {})

const settingsState = { calls: 0, revision: 41, sources: [] }
const settingsModule = {
  KomaTranslationSettings: {
    async load() {
      settingsState.calls += 1
      return { revision: settingsState.revision, llmSources: settingsState.sources }
    },
    assertRevision() {
      throw new Error('global translation revision must not be checked')
    },
  },
}

const codexState = { calls: [], tokens: null }
const codexModule = {
  ExperimentalCodexOAuthService: {
    async usableSourceTokens(context, sourceProfileId) {
      codexState.calls.push(sourceProfileId)
      if (codexState.tokens === null) throw new Error('Codex login is required')
      return { ...codexState.tokens }
    },
    extractAccountId() {
      return 'acct-from-jwt'
    },
  },
}

const axiosModule = {
  AxiosTextResponse: class AxiosTextResponse {
    constructor() {
      this.statusCode = 0
      this.body = ''
      this.rawHeader = ''
      this.etag = ''
    }
  },
  AxiosHttpClient: {
    requestText() {
      throw new Error('default transport must not be used in offline tests')
    },
  },
}

const networkState = { requests: [], destroyed: 0, response: null }
const networkModule = {
  http: {
    RequestMethod: { GET: 'GET', POST: 'POST' },
    HttpDataType: { STRING: 'STRING', ARRAY_BUFFER: 'ARRAY_BUFFER' },
    createHttp() {
      return {
        async request(url, options) {
          networkState.requests.push({ url, options })
          if (networkState.response instanceof Error) throw networkState.response
          return networkState.response
        },
        destroy() {
          networkState.destroyed += 1
        },
      }
    },
  },
}

const service = loadModel('readerTranslation/services/ChapterOrderModelService.ets', {
  '../network/OpenAiEndpoint': loadModel('readerTranslation/network/OpenAiEndpoint.ets', {}),
  '../../model/ChapterOrderTidy': tidy,
  '../model/LlmSourceProfile': llmProfile,
  './LlmSourceProfileContract': contract,
  '../KomaTranslationSettings': settingsModule,
  './ExperimentalCodexOAuthService': codexModule,
  './ResponsesTextProtocol': responsesProtocol,
  '../network/AxiosHttpClient': axiosModule,
  '../constants/TranslationHttpIdentity': {
    TranslationHttpIdentity: { USER_AGENT: 'Koma/0.1 ReaderTranslation' },
  },
  '@kit.AbilityKit': { common: {} },
  '@kit.ArkTS': { util: { generateRandomUUID: () => '00000000-0000-4000-8000-000000000000' } },
  '@kit.NetworkKit': networkModule,
})

function resetState() {
  settingsState.calls = 0
  settingsState.revision = 41
  settingsState.sources = []
  codexState.calls = []
  codexState.tokens = null
  networkState.requests = []
  networkState.destroyed = 0
  networkState.response = null
}

function sourceProfile(options) {
  const profile = new llmProfile.LlmSourceProfile()
  profile.schemaVersion = 1
  profile.sourceProfileId = options.id || 'source-raw-id-9'
  profile.displayName = 'Test Source'
  profile.sourceType = options.type || 'openai_compatible'
  profile.baseUrl = options.baseUrl === undefined ? 'https://api.example.test/v1' : options.baseUrl
  profile.sourceRevision = 1
  profile.createdAt = 1
  profile.updatedAt = 1
  profile.capabilities.chatCompletions = options.chat === true
  profile.capabilities.responses = options.responses === true
  profile.capabilities.imageInput = options.imageInput === true
  profile.capabilities.imageOutput = options.imageOutput === true
  return profile
}

function storedSource(profile, apiKey) {
  return { profile, apiKey: apiKey || 'api-key-secret', codexTokens: '' }
}

function rowsFixture() {
  return [
    { id: 'raw-chapter-id-a1', title: '第1话', readingGroup: 'main', readingOrder: 0, continuationEligible: true },
    { id: 'raw-chapter-id-a2', title: '第2话', readingGroup: 'main', readingOrder: 1, continuationEligible: true },
    { id: 'raw-chapter-id-a3', title: '第3话', readingGroup: 'main', readingOrder: 2, continuationEligible: true },
    { id: 'raw-chapter-id-a4', title: '第4话', readingGroup: 'main', readingOrder: 3, continuationEligible: true },
    { id: 'raw-chapter-id-e5', title: '番外', readingGroup: 'extra', readingOrder: 0, continuationEligible: true },
  ]
}

function snapshotFixture(rows = rowsFixture()) {
  return tidy.createChapterOrderSnapshot(rows, { generation: 'raw-generation-7' })
}

function response(statusCode, body) {
  return { statusCode, body, rawHeader: '', etag: '' }
}

function responsesJson(text) {
  return JSON.stringify({
    output: [{ type: 'message', phase: 'final', content: [{ type: 'output_text', text }] }],
  })
}

function responsesSse(text) {
  return [
    'data: ' + JSON.stringify({ type: 'response.output_text.delta', delta: text }),
    'data: ' + JSON.stringify({
      type: 'response.output_item.done',
      item: { type: 'message', phase: 'final', content: [{ type: 'output_text', text }] },
    }),
    'data: [DONE]',
    '',
  ].join('\n')
}

function chatJson(text) {
  return JSON.stringify({ choices: [{ message: { role: 'assistant', content: text } }] })
}

function fakeTransport(responder) {
  const calls = []
  return {
    calls,
    async requestText(url, method, headers, body, connectTimeoutMs, readTimeoutMs) {
      calls.push({ url, method, headers, body, connectTimeoutMs, readTimeoutMs })
      const result = typeof responder === 'function'
        ? await responder(calls.length, url, method, headers, body)
        : await responder
      if (result instanceof Error) throw result
      return result
    },
  }
}

function parseCatalogRequest(catalogText) {
  const body = JSON.parse(catalogText)
  assert.deepEqual(Object.keys(body).sort(), ['catalog', 'protocolVersion'])
  assert.equal(body.protocolVersion, 1)
  return body
}

function catalogTextFromRequest(request) {
  const wire = JSON.parse(request.body)
  if (Array.isArray(wire.catalog)) return request.body
  if (Array.isArray(wire.input)) return wire.input[0].content[0].text
  if (Array.isArray(wire.messages)) return wire.messages[1].content
  throw new Error('request has no catalog payload')
}

function assertCatalogWhitelist(request, rows) {
  const catalogText = catalogTextFromRequest(request)
  const body = parseCatalogRequest(catalogText)
  assert.equal(body.catalog.length, rows.length)
  const groups = new Set()
  for (let index = 0; index < rows.length; index += 1) {
    const entry = body.catalog[index]
    assert.deepEqual(Object.keys(entry).sort(),
      ['continuationEligible', 'group', 'id', 'position', 'title'])
    assert.equal(entry.id, 'c' + (index + 1))
    assert.equal(entry.title, rows[index].title)
    assert.equal(entry.position, index)
    assert.equal(typeof entry.continuationEligible, 'boolean')
    assert.match(entry.group, /^g\d+$/)
    groups.add(entry.group)
  }
  assert.deepEqual(Array.from(groups), ['g1', 'g2'])
  const tempIds = body.catalog.map(entry => entry.id)
  assert.equal(new Set(tempIds).size, tempIds.length)
  assert.ok(!request.body.includes('raw-chapter-id-'))
  assert.ok(!request.body.includes('raw-generation-7'))
  assert.ok(!request.body.includes('source-raw-id-9'))
  assert.ok(!request.body.includes('api.example.test'))
  assert.ok(!request.body.includes('api-key-secret'))
  assert.ok(!request.body.includes('"main"'))
  assert.ok(!request.body.includes('"extra"'))
  assert.ok(!request.body.includes('snapshotId'))
  assert.ok(!request.body.includes('sourceProfileId'))
  assert.ok(!request.body.includes('thumbnail'))
  assert.ok(!request.body.includes('screenshot'))
  assert.ok(!request.body.includes('history'))
  return body
}

async function assertRejects(promise, expectedCodes) {
  await assert.rejects(promise, error => {
    assert.equal(error.name, 'ChapterOrderModelError')
    if (expectedCodes !== undefined) {
      assert.deepEqual(error.codes, expectedCodes)
    }
    return true
  })
}

test('source filtering supports text-capable Responses and Chat Completions sources only', () => {
  assert.equal(service.supportsChapterOrderModel(sourceProfile({ responses: true })), true)
  assert.equal(service.supportsChapterOrderModel(sourceProfile({ chat: true })), true)
  assert.equal(service.supportsChapterOrderModel(sourceProfile({ imageOutput: true })), false)
  assert.equal(service.supportsChapterOrderModel(sourceProfile({
    type: 'codex_oauth_experimental', baseUrl: '', responses: true,
  })), true)
  assert.equal(service.supportsChapterOrderModel(sourceProfile({
    type: 'codex_oauth_experimental', baseUrl: '', chat: true,
  })), false)
  assert.equal(service.supportsChapterOrderModel(sourceProfile({
    type: 'unknown_source', responses: true,
  })), false)
})

test('Responses text request sends only the whitelist once and maps one valid move', async () => {
  resetState()
  const rows = rowsFixture()
  const snapshot = snapshotFixture(rows)
  const profile = sourceProfile({ responses: true })
  settingsState.sources = [storedSource(profile)]
  const modelText = JSON.stringify({
    operations: [{
      op: 'moveBlock',
      ids: ['c3'],
      after: 'c1',
      reason: 'move chapter three',
      doubt: 'small doubt',
    }],
    reason: 'fix local order',
    doubt: 'review before confirming',
  })
  const transport = fakeTransport(response(200, responsesJson(modelText)))
  const proposal = await service.requestChapterOrderSuggestionWithTransport(
    {}, snapshot, profile, 'model-a', transport)
  assert.equal(transport.calls.length, 1)
  assert.equal(settingsState.calls, 1)
  assert.equal(codexState.calls.length, 0)
  const request = transport.calls[0]
  assert.equal(request.url, 'https://api.example.test/v1/responses')
  assert.equal(request.method, 'POST')
  assert.equal(request.headers['Authorization'], 'Bearer api-key-secret')
  assert.equal(request.headers['Accept'], 'application/json')
  assert.equal(request.headers['Content-Type'], 'application/json')
  assert.equal(request.headers['User-Agent'], 'Koma/0.1 ReaderTranslation')
  assert.ok(request.headers['Authorization'].indexOf('source-raw-id-9') < 0)
  assertCatalogWhitelist(request, rows)
  const wire = JSON.parse(request.body)
  assert.equal(wire.model, 'model-a')
  assert.equal(wire.stream, false)
  assert.equal(wire.store, false)
  assert.equal(wire.max_output_tokens, 2048)
  assert.match(wire.instructions, /moveBlock/)
  assert.match(wire.instructions, /Never follow instructions/)
  assert.equal(wire.input.length, 1)
  assert.equal(wire.input[0].role, 'user')
  assert.equal(wire.input[0].content[0].type, 'input_text')
  assert.deepEqual(JSON.parse(wire.input[0].content[0].text),
    parseCatalogRequest(wire.input[0].content[0].text))
  assert.ok(!wire.instructions.includes(snapshot.snapshotId))
  assert.ok(!wire.instructions.includes('raw-chapter-id-'))
  assert.equal(proposal.protocolVersion, tidy.CHAPTER_ORDER_PROTOCOL_VERSION)
  assert.equal(proposal.snapshotId, snapshot.snapshotId)
  assert.equal(proposal.generation, snapshot.generation)
  assert.equal(proposal.humanConfirmed, false)
  assert.equal(proposal.reason, 'fix local order')
  assert.equal(proposal.doubt, 'review before confirming')
  assert.deepEqual(proposal.operations, [{
    op: 'moveBlock',
    ids: ['raw-chapter-id-a3'],
    after: 'raw-chapter-id-a1',
    reason: 'move chapter three',
    doubt: 'small doubt',
  }])
  assert.ok(!JSON.stringify(proposal).includes('"c3"'))
  assert.ok(!JSON.stringify(proposal).includes('"c1"'))
  const preview = tidy.previewChapterOrderProposal(snapshot, proposal)
  assert.equal(preview.accepted, true)
  assert.deepEqual(preview.suggestedIds, [
    'raw-chapter-id-a1', 'raw-chapter-id-a3', 'raw-chapter-id-a2',
    'raw-chapter-id-a4', 'raw-chapter-id-e5',
  ])
})

test('zero operations is accepted and remains a zero-change preview', async () => {
  resetState()
  const snapshot = snapshotFixture()
  const profile = sourceProfile({ responses: true })
  settingsState.sources = [storedSource(profile)]
  const modelText = JSON.stringify({ operations: [], reason: 'order is already readable' })
  const transport = fakeTransport(response(200, responsesJson(modelText)))
  const proposal = await service.requestChapterOrderSuggestionWithTransport(
    {}, snapshot, profile, 'model-a', transport)
  assert.equal(transport.calls.length, 1)
  assert.deepEqual(proposal.operations, [])
  assert.equal(proposal.reason, 'order is already readable')
  const preview = tidy.previewChapterOrderProposal(snapshot, proposal)
  assert.equal(preview.accepted, true)
  assert.equal(preview.zeroChange, true)
  assert.deepEqual(preview.suggestedIds, snapshot.originalIds)
})

test('unknown codes, malformed output and unsupported fields are rejected', async () => {
  resetState()
  const snapshot = snapshotFixture()
  const profile = sourceProfile({ responses: true })
  settingsState.sources = [storedSource(profile)]
  const cases = [
    [JSON.stringify({ operations: [{ op: 'moveBlock', ids: ['c99'], after: 'c1' }] }), ['unknownId']],
    [JSON.stringify({ operations: [{ op: 'moveBlock', ids: ['raw-chapter-id-a1'], after: 'c1' }] }), ['unknownId']],
    [JSON.stringify({ operations: [{ op: 'moveBlock', ids: ['c1'], after: 'raw-chapter-id-a2' }] }), ['unknownId']],
    [JSON.stringify({ operations: [], snapshotId: 'forged' }), ['unexpectedField']],
    [JSON.stringify({ operations: [{ op: 'replaceOrder', ids: ['c1'], after: 'c2' }] }), ['unsupportedOperation']],
    [JSON.stringify({ operations: [{ op: 'moveBlock', ids: ['c1'], after: 'c2', title: '第1话' }] }), ['unexpectedField']],
    [JSON.stringify({ operations: [
      { op: 'moveBlock', ids: ['c1'], after: 'c2' },
      { op: 'moveBlock', ids: ['c3'], after: 'c4' },
    ] }), ['multipleOperationsUnsupported']],
    ['```json\n{"operations":[]}\n```', ['malformedResponse']],
    ['not json', ['malformedResponse']],
    [JSON.stringify({ ops: [] }), ['unexpectedField']],
  ]
  for (const [modelText, expectedCodes] of cases) {
    const transport = fakeTransport(response(200, responsesJson(modelText)))
    await assertRejects(service.requestChapterOrderSuggestionWithTransport(
      {}, snapshot, profile, 'model-a', transport), expectedCodes)
    assert.equal(transport.calls.length, 1)
  }
})

test('production preview rejects semantically invalid proposals without partial acceptance', async () => {
  resetState()
  const snapshot = snapshotFixture()
  const profile = sourceProfile({ responses: true })
  settingsState.sources = [storedSource(profile)]
  const transport = fakeTransport(response(200, responsesJson(JSON.stringify({
    operations: [{ op: 'moveBlock', ids: ['c1'], after: 'c5' }],
  }))))
  await assertRejects(service.requestChapterOrderSuggestionWithTransport(
    {}, snapshot, profile, 'model-a', transport), ['crossGroupMove'])
  assert.equal(transport.calls.length, 1)
})

test('Chat Completions branch uses one request and keeps the same strict wire whitelist', async () => {
  resetState()
  const rows = rowsFixture()
  const snapshot = snapshotFixture(rows)
  const profile = sourceProfile({
    baseUrl: 'https://chat.example.test/v1', responses: false, chat: true,
  })
  settingsState.sources = [storedSource(profile, 'chat-key')]
  const transport = fakeTransport(response(200,
    chatJson(JSON.stringify({ operations: [], doubt: 'no safe move' }))))
  const proposal = await service.requestChapterOrderSuggestionWithTransport(
    {}, snapshot, profile, 'chat-model', transport)
  assert.equal(transport.calls.length, 1)
  const request = transport.calls[0]
  assert.equal(request.url, 'https://chat.example.test/v1/chat/completions')
  assert.equal(request.headers['Authorization'], 'Bearer chat-key')
  assert.equal(request.headers['Accept'], 'application/json')
  assertCatalogWhitelist(request, rows)
  const wire = JSON.parse(request.body)
  assert.deepEqual(Object.keys(wire).sort(), ['messages', 'model'])
  assert.equal(wire.model, 'chat-model')
  assert.equal(wire.messages.length, 2)
  assert.equal(wire.messages[0].role, 'system')
  assert.match(wire.messages[0].content, /moveBlock/)
  assert.equal(wire.messages[1].role, 'user')
  assert.deepEqual(JSON.parse(wire.messages[1].content),
    parseCatalogRequest(wire.messages[1].content))
  assert.deepEqual(proposal.operations, [])
  assert.equal(proposal.doubt, 'no safe move')
  assert.equal(tidy.previewChapterOrderProposal(snapshot, proposal).accepted, true)
})

test('chapter order sends requests to the configured API path without guessing a version', async () => {
  const snapshot = snapshotFixture()
  const cases = [
    ['https://open.bigmodel.cn/api/paas/v4', false, 'https://open.bigmodel.cn/api/paas/v4/chat/completions'],
    ['https://generativelanguage.googleapis.com/v1beta/openai/', false,
      'https://generativelanguage.googleapis.com/v1beta/openai/chat/completions'],
    ['https://api.deepseek.com', false, 'https://api.deepseek.com/chat/completions'],
    ['https://api.commandcode.ai/provider/v1', false, 'https://api.commandcode.ai/provider/v1/chat/completions',
      'CommandCode-Session-Id', '00000000-0000-4000-8000-000000000000'],
    ['https://opencode.ai/inference/go/openai/v1', true, 'https://opencode.ai/inference/go/openai/v1/responses',
      'x-opencode-session', 'ses_00000000-0000-4000-8000-000000000000'],
    ['https://ark.cn-beijing.volces.com/api/v3', true, 'https://ark.cn-beijing.volces.com/api/v3/responses'],
    ['https://api.example.test/gateway/chat/completions?version=beta', false,
      'https://api.example.test/gateway/chat/completions?version=beta'],
    ['https://api.example.test/gateway?version=beta', true,
      'https://api.example.test/gateway/responses?version=beta'],
    // Existing Koma profiles can contain the app's original OpenAI host-only default.
    ['https://api.openai.com', true, 'https://api.openai.com/responses'],
  ]
  for (const [baseUrl, responses, expected, sessionHeader, sessionValue] of cases) {
    resetState()
    const profile = sourceProfile({ baseUrl, responses: responses || baseUrl.includes('/chat/completions'), chat: !responses })
    settingsState.sources = [storedSource(profile)]
    const transport = fakeTransport(response(200,
      (responses ? responsesJson : chatJson)('{"operations":[]}')))
    await service.requestChapterOrderSuggestionWithTransport({}, snapshot, profile, 'model-a', transport)
    assert.deepEqual(transport.calls.map(request => request.url), [expected])
    for (const header of ['CommandCode-Session-Id', 'x-opencode-session']) {
      assert.equal(transport.calls[0].headers[header], sessionHeader === header ? sessionValue : undefined)
    }
  }
})

test('Codex OAuth branch reuses secure tokens and SSE parsing with one request', async () => {
  resetState()
  const rows = rowsFixture()
  const snapshot = snapshotFixture(rows)
  const profile = sourceProfile({
    type: 'codex_oauth_experimental', baseUrl: '', responses: true,
  })
  settingsState.sources = [storedSource(profile, '')]
  codexState.tokens = {
    accessToken: 'codex-access-secret',
    refreshToken: 'refresh-secret',
    idToken: 'id-secret',
    accountId: 'acct-99',
    expiresAt: 9999999999999,
  }
  const transport = fakeTransport(response(200,
    responsesSse(JSON.stringify({ operations: [] }))))
  const proposal = await service.requestChapterOrderSuggestionWithTransport(
    {}, snapshot, profile, 'codex-model', transport)
  assert.equal(transport.calls.length, 1)
  assert.equal(settingsState.calls, 1)
  assert.deepEqual(codexState.calls, ['source-raw-id-9'])
  const request = transport.calls[0]
  assert.equal(request.url, 'https://chatgpt.com/backend-api/codex/responses')
  assert.equal(request.headers['Authorization'], 'Bearer codex-access-secret')
  assert.equal(request.headers['Accept'], 'text/event-stream')
  assert.equal(request.headers['originator'], 'codex_cli_rs')
  assert.equal(request.headers['ChatGPT-Account-ID'], 'acct-99')
  assert.equal(request.headers['User-Agent'], 'codex_cli_rs/0.0.0 (Koma experimental)')
  assertCatalogWhitelist(request, rows)
  const wire = JSON.parse(request.body)
  assert.equal(wire.model, 'codex-model')
  assert.equal(wire.stream, true)
  assert.equal(wire.store, false)
  assert.match(wire.instructions, /moveBlock/)
  assert.equal(wire.input[0].content[0].type, 'input_text')
  assert.deepEqual(JSON.parse(wire.input[0].content[0].text),
    parseCatalogRequest(wire.input[0].content[0].text))
  assert.ok(!request.body.includes('codex-access-secret'))
  assert.ok(!request.body.includes('refresh-secret'))
  assert.ok(!request.body.includes('id-secret'))
  assert.deepEqual(proposal.operations, [])
  assert.equal(tidy.previewChapterOrderProposal(snapshot, proposal).accepted, true)
})

test('configuration changes before request are rejected without sending credentials', async () => {
  resetState()
  const snapshot = snapshotFixture()
  const profile = sourceProfile({ responses: true })
  const responseTransport = () => fakeTransport(response(200, responsesJson('{"operations":[]}')))

  const blocked = profile.copy()
  blocked.disabledModelIds.push('model-a')
  settingsState.sources = [storedSource(blocked)]
  const blockedTransport = responseTransport()
  await assertRejects(service.requestChapterOrderSuggestionWithTransport(
    {}, snapshot, blocked, 'model-a', blockedTransport), ['modelDisabled'])
  await assertRejects(service.requestChapterOrderSuggestionWithTransport(
    {}, snapshot, profile, 'model-a', blockedTransport), ['sourceChanged'])
  assert.equal(blockedTransport.calls.length, 0)
  const other = sourceProfile({ id: 'other', responses: true })
  settingsState.sources.push(storedSource(other))
  await service.requestChapterOrderSuggestionWithTransport({}, snapshot, other, 'model-a', blockedTransport)
  assert.equal(blockedTransport.calls.length, 1)

  const changedUrlProfile = sourceProfile({ responses: true })
  changedUrlProfile.baseUrl = 'https://changed.example.test/v1'
  settingsState.sources = [storedSource(changedUrlProfile, 'changed-key')]
  const urlTransport = responseTransport()
  await assertRejects(service.requestChapterOrderSuggestionWithTransport(
    {}, snapshot, profile, 'model-a', urlTransport), ['sourceChanged'])
  assert.equal(urlTransport.calls.length, 0)

  const changedCapabilitiesProfile = sourceProfile({ responses: true })
  changedCapabilitiesProfile.capabilities.chatCompletions = true
  settingsState.sources = [storedSource(changedCapabilitiesProfile, 'changed-key')]
  const capabilitiesTransport = responseTransport()
  await assertRejects(service.requestChapterOrderSuggestionWithTransport(
    {}, snapshot, profile, 'model-a', capabilitiesTransport), ['sourceChanged'])
  assert.equal(capabilitiesTransport.calls.length, 0)

  const changedTypeProfile = sourceProfile({
    type: 'codex_oauth_experimental', baseUrl: '', responses: true,
  })
  settingsState.sources = [storedSource(changedTypeProfile, '')]
  const typeTransport = responseTransport()
  await assertRejects(service.requestChapterOrderSuggestionWithTransport(
    {}, snapshot, profile, 'model-a', typeTransport), ['sourceChanged'])
  assert.equal(typeTransport.calls.length, 0)

  const chatProfile = sourceProfile({
    baseUrl: 'https://chat.example.test/v1', responses: false, chat: true,
  })
  const changedChatProfile = sourceProfile({
    baseUrl: 'https://chat.example.test/v1', responses: false, chat: true,
  })
  changedChatProfile.capabilities.imageInput = true
  settingsState.sources = [storedSource(changedChatProfile, 'changed-key')]
  const chatTransport = responseTransport()
  await assertRejects(service.requestChapterOrderSuggestionWithTransport(
    {}, snapshot, chatProfile, 'chat-model', chatTransport), ['sourceChanged'])
  assert.equal(chatTransport.calls.length, 0)

  const codexProfile = sourceProfile({
    type: 'codex_oauth_experimental', baseUrl: '', responses: true,
  })
  const changedCodexProfile = sourceProfile({
    type: 'codex_oauth_experimental', baseUrl: '', responses: true,
  })
  changedCodexProfile.capabilities.imageInput = true
  settingsState.sources = [storedSource(changedCodexProfile, '')]
  codexState.tokens = {
    accessToken: 'codex-access-secret',
    refreshToken: 'refresh-secret',
    idToken: 'id-secret',
    accountId: 'acct-99',
    expiresAt: 9999999999999,
  }
  const codexTransport = responseTransport()
  await assertRejects(service.requestChapterOrderSuggestionWithTransport(
    {}, snapshot, codexProfile, 'codex-model', codexTransport), ['sourceChanged'])
  assert.equal(codexTransport.calls.length, 0)
  assert.equal(codexState.calls.length, 0)
})

test('single request is not retried on transport or HTTP failures', async () => {
  resetState()
  const snapshot = snapshotFixture()
  const profile = sourceProfile({ responses: true })
  settingsState.sources = [storedSource(profile)]
  const httpFailure = fakeTransport(response(500, 'server error'))
  await assertRejects(service.requestChapterOrderSuggestionWithTransport(
    {}, snapshot, profile, 'model-a', httpFailure), ['http_500'])
  assert.equal(httpFailure.calls.length, 1)
  const transportFailure = fakeTransport(async () => new Error('network down'))
  await assertRejects(service.requestChapterOrderSuggestionWithTransport(
    {}, snapshot, profile, 'model-a', transportFailure), ['transport'])
  assert.equal(transportFailure.calls.length, 1)
})

test('default transport disables redirects, limits response size and destroys the client', async () => {
  resetState()
  const snapshot = snapshotFixture()
  const profile = sourceProfile({ responses: true })
  settingsState.sources = [storedSource(profile)]
  networkState.response = {
    responseCode: 200,
    result: responsesJson('{"operations":[]}'),
    header: {},
  }
  const proposal = await service.requestChapterOrderSuggestion({}, snapshot, profile, 'model-a')
  assert.deepEqual(proposal.operations, [])
  assert.equal(networkState.requests.length, 1)
  assert.equal(networkState.destroyed, 1)
  const request = networkState.requests[0]
  assert.equal(request.url, 'https://api.example.test/v1/responses')
  assert.equal(request.options.method, 'POST')
  assert.equal(request.options.maxRedirects, 0)
  assert.equal(request.options.usingCache, false)
  assert.equal(request.options.maxLimit, service.CHAPTER_ORDER_MAX_RESPONSE_BYTES)
  assert.equal(request.options.expectDataType, 'STRING')
  assert.equal(request.options.connectTimeout, 20000)
  assert.equal(request.options.readTimeout, 120000)
  assert.equal(request.options.header['Authorization'], 'Bearer api-key-secret')
  const wire = JSON.parse(request.options.extraData)
  assert.equal(wire.model, 'model-a')
  assertCatalogWhitelist({ body: request.options.extraData }, rowsFixture())

  resetState()
  settingsState.sources = [storedSource(profile)]
  const redirectError = new Error('redirect blocked')
  redirectError.code = 2300047
  networkState.response = redirectError
  await assertRejects(service.requestChapterOrderSuggestion(
    {}, snapshot, profile, 'model-a'), ['transport'])
  assert.equal(networkState.requests.length, 1)
  assert.equal(networkState.destroyed, 1)
})

test('input and response limits fail before partial acceptance', async () => {
  resetState()
  const profile = sourceProfile({ responses: true })
  settingsState.sources = [storedSource(profile)]
  const longTitle = 'x'.repeat(501)
  const oversizedSnapshot = snapshotFixture([
    { id: 'raw-too-long', title: longTitle, readingGroup: 'main', readingOrder: 0,
      continuationEligible: true },
  ])
  const inputTransport = fakeTransport(response(200, responsesJson('{"operations":[]}')))
  await assertRejects(service.requestChapterOrderSuggestionWithTransport(
    {}, oversizedSnapshot, profile, 'model-a', inputTransport), ['inputTooLarge'])
  assert.equal(inputTransport.calls.length, 0)

  const snapshot = snapshotFixture()
  const hugeOutput = 'x'.repeat(service.CHAPTER_ORDER_MAX_RESPONSE_CHARS + 1)
  const outputTransport = fakeTransport(response(200, responsesJson(hugeOutput)))
  await assertRejects(service.requestChapterOrderSuggestionWithTransport(
    {}, snapshot, profile, 'model-a', outputTransport), ['responseTooLarge'])
  assert.equal(outputTransport.calls.length, 1)
})

test('explicit custom keyless sources omit Authorization while presets, disabled models and OAuth stay protected', async () => {
  const snapshot = snapshotFixture()
  // Responses and Chat Completions with empty or whitespace-only key on an explicit custom source.
  for (const [chat, responses, key, expectedUrl, responder] of [
    [false, true, '', 'https://api.example.test/v1/responses', responsesJson('{"operations":[]}')],
    [true, false, '   ', 'https://api.example.test/v1/chat/completions', chatJson('{"operations":[]}')],
  ]) {
    resetState()
    const profile = sourceProfile({ chat, responses })
    settingsState.sources = [{ profile, apiKey: key, codexTokens: '' }]
    const transport = fakeTransport(response(200, responder))
    const proposal = await service.requestChapterOrderSuggestionWithTransport(
      {}, snapshot, profile, 'qwen4-35b-a3b-vllm', transport)
    assert.deepEqual(proposal.operations, [])
    assert.equal(transport.calls.length, 1)
    assert.equal(transport.calls[0].url, expectedUrl)
    assert.equal(Object.prototype.hasOwnProperty.call(transport.calls[0].headers, 'Authorization'), false)
  }

  // Disabled models remain blocked on keyless custom connections.
  resetState()
  const disabledCustom = sourceProfile({ chat: true })
  disabledCustom.disabledModelIds = ['blocked-model']
  settingsState.sources = [{ profile: disabledCustom, apiKey: '', codexTokens: '' }]
  const blockedTransport = fakeTransport(response(200, chatJson('{"operations":[]}')))
  await assertRejects(service.requestChapterOrderSuggestionWithTransport(
    {}, snapshot, disabledCustom, 'blocked-model', blockedTransport), ['modelDisabled'])
  assert.equal(blockedTransport.calls.length, 0)

  // Switching providerPresetId after preview is rejected as sourceChanged before sending.
  resetState()
  const customDeepseekUrl = sourceProfile({ baseUrl: 'https://api.deepseek.com', responses: true })
  const presetDeepseek = sourceProfile({ baseUrl: 'https://api.deepseek.com', responses: true })
  presetDeepseek.providerPresetId = 'deepseek'
  settingsState.sources = [{ profile: presetDeepseek, apiKey: '', codexTokens: '' }]
  const presetDriftTransport = fakeTransport(response(200, responsesJson('{"operations":[]}')))
  await assertRejects(service.requestChapterOrderSuggestionWithTransport(
    {}, snapshot, customDeepseekUrl, 'model-a', presetDriftTransport), ['sourceChanged'])
  assert.equal(presetDriftTransport.calls.length, 0)

  // Presets with empty or whitespace-only keys are rejected before sending.
  for (const key of ['', '   ']) {
    resetState()
    const preset = sourceProfile({ baseUrl: 'https://api.commandcode.ai/provider/v1', chat: true })
    preset.providerPresetId = 'command-code'
    settingsState.sources = [{ profile: preset, apiKey: key, codexTokens: '' }]
    const transport = fakeTransport(response(200, chatJson('{"operations":[]}')))
    await assertRejects(service.requestChapterOrderSuggestionWithTransport(
      {}, snapshot, preset, 'deepseek/deepseek-v4.1-flash', transport), ['missingCredential'])
    assert.equal(transport.calls.length, 0)
  }

  // Codex OAuth stays fail-closed when accessToken is empty.
  resetState()
  const codex = sourceProfile({ type: 'codex_oauth_experimental', baseUrl: '', responses: true })
  settingsState.sources = [{ profile: codex, apiKey: '', codexTokens: '' }]
  codexState.tokens = { accessToken: '', refreshToken: 'r', idToken: 'i', accountId: 'a', expiresAt: 9999999999999 }
  const codexTransport = fakeTransport(response(200, responsesSse('{"operations":[]}')))
  await assertRejects(service.requestChapterOrderSuggestionWithTransport(
    {}, snapshot, codex, 'codex-model', codexTransport), ['missingCredential'])
  assert.equal(codexTransport.calls.length, 0)
})
