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

let appLocale = 'en-US'
const localizedStrings = {
  AppStrings: {
    effectiveLocale: () => appLocale,
    get(name) { return this.format(name) },
    format(name, ...args) {
      const folder = { 'zh-Hans': 'zh_CN', 'zh-Hant': 'zh_Hant', 'ja-JP': 'ja_JP', 'ko-KR': 'ko_KR',
        'en-US': 'en_US' }[appLocale] || 'base'
      const catalog = JSON.parse(fs.readFileSync(path.join(base, '../resources', folder, 'element/string.json'), 'utf8'))
      return args.reduce((text, value) => text.replace('%s', String(value)),
        catalog.string.find(entry => entry.name === name).value)
    },
  },
}

global.ObservedV2 = target => target
global.Trace = () => {}
const workbench = loadModel('model/ChapterOrderWorkbenchState.ets', {
  '../i18n/AppStrings': localizedStrings, './ChapterOrderTidy': tidy, './ReaderChapterSequence': reading,
})

const textError = loadModel('readerTranslation/services/LlmTextError.ets', {})
const serviceDeps = {
  './LlmTextError': textError,
  '../../i18n/AppStrings': localizedStrings,
  '../network/OpenAiEndpoint': loadModel('readerTranslation/network/OpenAiEndpoint.ets', {}),
  '../../model/ChapterOrderTidy': tidy,
  '../model/LlmSourceProfile': llmProfile,
  './LlmSourceProfileContract': contract,
  '../KomaTranslationSettings': settingsModule,
  './ExperimentalCodexOAuthService': codexModule,
  './ResponsesTextProtocol': responsesProtocol,
  './ChapterOrderSegments': loadModel('readerTranslation/services/ChapterOrderSegments.ets', {
    './LlmTextError': textError,
    '@kit.ArkTS': { buffer: { byteLength: Buffer.byteLength } }, '../../model/ChapterOrderTidy': tidy,
  }),
  '../network/AxiosHttpClient': axiosModule,
  '../constants/TranslationHttpIdentity': {
    TranslationHttpIdentity: { USER_AGENT: 'Koma/0.1 ReaderTranslation' },
  },
  '@kit.AbilityKit': { common: {} },
  '@kit.ArkTS': { buffer: { byteLength: Buffer.byteLength },
    util: { generateRandomUUID: () => '00000000-0000-4000-8000-000000000000' } },
  '@kit.NetworkKit': networkModule,
}
const clientModule = loadModel('readerTranslation/services/LlmTextCompletionClient.ets', serviceDeps)
serviceDeps['./LlmTextCompletionClient'] = clientModule
const service = loadModel('readerTranslation/services/ChapterOrderModelService.ets', serviceDeps)

function resetState() {
  appLocale = 'en-US'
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
  const keys = ['catalog', 'protocolVersion', 'start']
  if (body.defaults) keys.push('defaults')
  assert.deepEqual(Object.keys(body).sort(), keys.sort())
  assert.equal(body.protocolVersion, 2)
  assert.ok(Number.isSafeInteger(body.start) && body.start >= 1)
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
  assert.equal(body.start, 1)
  const groups = new Map()
  const codes = new Set()
  for (const [index, row] of rows.entries()) {
    if (!groups.has(row.readingGroup)) groups.set(row.readingGroup, 'g' + (groups.size + 1))
    assert.deepEqual(body.catalog[index], ['c' + (index + 1), row.title, groups.get(row.readingGroup), row.continuationEligible ?? null])
    codes.add('c' + (body.start + index))
  }
  assert.equal(codes.size, rows.length)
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
  assert.equal(Object.hasOwn(wire, 'max_output_tokens'), false)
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

test('display language reaches the wire and placeholders are omitted at both response levels', async () => {
  resetState()
  const snapshot = snapshotFixture()
  const profile = sourceProfile({ responses: true })
  settingsState.sources = [storedSource(profile)]
  const cases = [
    ['zh-Hans', 'Simplified Chinese (zh-Hans)', '无明显疑点。', '特になし。'],
    ['zh-Hant', 'Traditional Chinese (zh-Hant)', '「暫無」', '沒有！'],
    ['ja-JP', 'Japanese (ja-JP)', 'なし！', '（なし）'],
    ['ko-KR', 'Korean (ko-KR)', '없음.', '특이사항 없음.'],
    ['en-US', 'English (en-US)', 'N/A.', 'NoNe'],
    ['fr-FR', 'English (en-US)', null, ' NULL. '],
  ]
  for (const [locale, language, doubt, moveDoubt] of cases) {
    appLocale = locale
    const modelText = JSON.stringify({
      operations: [{ op: 'moveBlock', ids: ['c3'], after: 'c1', reason: '理由', doubt: moveDoubt }],
      reason: '次序保持一致', doubt,
    })
    const transport = fakeTransport(response(200, responsesJson(modelText)))
    const proposal = await service.requestChapterOrderSuggestionWithTransport({}, snapshot, profile, 'model-a', transport)
    const wire = JSON.parse(transport.calls[0].body)
    assert.ok(wire.instructions.includes('app display language: ' + language))
    assert.ok(wire.instructions.includes('Omit doubt or leave it empty'))
    assert.equal(proposal.reason, '次序保持一致')
    assert.equal(proposal.operations[0].reason, '理由')
    assert.equal(proposal.doubt, undefined)
    assert.equal(proposal.operations[0].doubt, undefined)
  }
  for (const text of ['无', '暂无', '没有', '特になし', 'なし', 'NONE', 'n/a', 'Null', '无特殊疑点', '無特殊疑點', 'No doubt', 'No uncertainty', '特に問題ありません']) {
    assert.equal(service.chapterOrderDoubtText(' 「' + text + '。」 '), '')
  }
  assert.equal(service.chapterOrderDoubtText(' 没有第12章，需确认来源。 '), '没有第12章，需确认来源。')
  resetState()
})

test('unchanged AI positions are localized in every bundled resource set', () => {
  const expected = [
    ['system-default', 'Position 4 (unchanged)'], ['en-US', 'Position 4 (unchanged)'],
    ['zh-Hans', '第4位（不变）'], ['zh-Hant', '第4位（不變）'],
    ['ja-JP', '4番目（変更なし）'], ['ko-KR', '4번째(변경 없음)'],
  ]
  for (const [locale, text] of expected) {
    appLocale = locale
    assert.equal(workbench.chapterOrderPositionLabel(4, 4), text)
  }
  appLocale = 'zh-Hans'
  assert.equal(workbench.chapterOrderPositionLabel(4, 6), '第4位 → 第6位')
  resetState()
})

test('native drag, undo and search keep stable chapter slots and current positions', () => {
  const entries = Array.from({ length: 1000 }, (_, i) => ({
    id: String(i + 1), title: 'chapter ' + (i + 1), readingGroup: i === 6 ? 'extra' : 'main',
    continuationEligible: i !== 9,
  }))
  const ids = entries.map(entry => entry.id)
  const slots = new Map(entries.map(entry => [entry.id, new workbench.ChapterOrderRow(entry)]))
  const { canDragChapterOrder, canMoveChapterOrder, chapterOrderDragRow, positionChapterOrderRows,
    replayChapterOrderMoves, ChapterOrderRowSource } = workbench
  const source = new ChapterOrderRowSource()
  let notifications = 0
  source.registerDataChangeListener({ onDataReloaded: () => { notifications++ } })

  let rows = positionChapterOrderRows(ids, slots)
  source.replace(rows)
  assert.equal(source.totalCount(), 1000)
  assert.equal(chapterOrderDragRow(rows, -1, 0), undefined)
  assert.equal(chapterOrderDragRow(rows, 999, 1000), undefined)
  assert.equal(chapterOrderDragRow(rows, 0, 3).entry.id, '1')
  assert.equal(chapterOrderDragRow(rows, 999, 998).entry.id, '1000')
  assert.equal(canMoveChapterOrder(rows, 0, 5), true)
  assert.equal(canMoveChapterOrder(rows, 0, 7), false)
  assert.equal(canMoveChapterOrder(rows, 7, 10), false)
  assert.equal(canMoveChapterOrder(rows, 9, 8), false)
  const moves = [{ id: '1', anchor: '4', after: true }, { id: '6', anchor: '2', after: false }]
  rows = positionChapterOrderRows(replayChapterOrderMoves(ids, moves), slots)
  source.replace(rows, true)
  assert.equal(notifications, 1)
  assert.deepEqual(rows.slice(0, 6).map(row => row.entry.id), ['6', '2', '3', '4', '1', '5'])
  assert.deepEqual(rows.slice(0, 6).map(row => row.position + 1), [1, 2, 3, 4, 5, 6])
  assert.equal(source.getData(4), slots.get('1'))
  assert.equal(slots.get('1').position, 4)

  rows = positionChapterOrderRows(replayChapterOrderMoves(ids, moves.slice(0, -1)), slots)
  source.replace(rows)
  assert.equal(notifications, 2)
  assert.deepEqual(rows.slice(0, 6).map(row => row.entry.id), ['2', '3', '4', '1', '5', '6'])
  assert.deepEqual(rows.slice(0, 6).map(row => row.position + 1), [1, 2, 3, 4, 5, 6])
  assert.equal(canDragChapterOrder(true, ' chapter 1 '), false)
  assert.equal(canDragChapterOrder(false, ''), false)
  assert.equal(canDragChapterOrder(true, '  '), true)
  source.replace(rows.filter(row => row.entry.title === 'chapter 1'))
  assert.equal(source.totalCount(), 1)
  assert.equal(source.getData(0).position + 1, 4)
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
      { op: 'moveBlock', ids: ['c1'], after: 'c4' },
    ] }), ['repeatedMove']],
    ['Here is the JSON\n```json\n{"operations":[]}\n```', ['malformedResponse']],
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
  appLocale = 'ja-JP'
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
  assert.match(wire.messages[0].content, /Japanese/)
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
  appLocale = 'ko-KR'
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
  assert.match(wire.instructions, /Korean/)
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
    {}, snapshot, profile, 'model-a', blockedTransport), ['modelDisabled'])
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

test('chapter analysis distinguishes only documented GLM status/code pairs without exposing the response', async () => {
  resetState()
  const baseUrl = 'https://open.bigmodel.cn/api/paas/v4'
  const profile = sourceProfile({ chat: true, baseUrl })
  profile.providerPresetId = 'glm-cn'
  const snapshot = snapshotFixture()
  const envelope = code => JSON.stringify({ error: { code, message: 'private-detail' }, request_id: 'private-id' })
  async function failure(status, body, expected, source = profile) {
    settingsState.sources = [storedSource(source)]
    const transport = fakeTransport(response(status, body))
    await assert.rejects(service.requestChapterOrderSuggestionWithTransport(
      {}, snapshot, source, 'glm-test', transport), error => {
      assert.deepEqual(error.codes, [expected])
      assert.doesNotMatch(error.message + JSON.stringify(error), /private-|api-key-secret|raw-chapter-id/)
      return true
    })
    assert.equal(transport.calls.length, 1)
    return transport.calls[0]
  }
  const original = await failure(400, '', 'http_400')
  for (const [status, codes] of [
    [400, [1210, 1211, 1212, 1213, 1214, 1215, 1221, 1222, 1261, 1301]],
    [429, [1113, 1302, 1305, 1308, 1309, 1310, 1311, 1313, 1314, 1315, 1316]],
  ]) {
    for (const code of codes) {
      const expected = `http_${status}_glm_${code}`
      assert.deepEqual(await failure(status, envelope(code), expected), original)
      assert.deepEqual(await failure(status, envelope(String(code)), expected), original)
      const other = status === 400 ? 429 : 400
      await failure(other, envelope(code), 'http_' + other)
    }
  }
  for (const body of ['{', 'null', '{"code":1302}', '{"error":{"message":"1302"}}',
    ...[null, [1302], 1312, '1302private-detail', ' 1302'].map(envelope)]) {
    await failure(429, body, 'http_429')
  }
  await failure(503, envelope(1302), 'http_503')
  await failure(429, envelope(1302), 'http_429', sourceProfile({ chat: true, baseUrl }))
  const zai = sourceProfile({ chat: true, baseUrl: 'https://api.z.ai/api/paas/v4' })
  zai.providerPresetId = 'zai'
  await failure(429, envelope(1302), 'http_429', zai)
  const invalid = sourceProfile({ chat: true })
  invalid.providerPresetId = 'glm-cn'
  const transport = fakeTransport(response(429, envelope(1302)))
  settingsState.sources = [storedSource(invalid)]
  await assert.rejects(service.requestChapterOrderSuggestionWithTransport(
    {}, snapshot, invalid, 'glm-test', transport), /preset source URL is invalid/)
  assert.equal(transport.calls.length, 0)
})

test('GLM switches only for verified legacy billing denial and sends one request per analysis', async () => {
  resetState()
  const chat = 'https://open.bigmodel.cn/api/paas/v4'
  const general = 'https://open.bigmodel.cn/api/v1/responses'
  const profile = sourceProfile({ chat: true, baseUrl: chat })
  profile.providerPresetId = 'glm-cn'
  const snapshot = snapshotFixture()
  const call = async (model, status, result, reasoningEffort) => {
    settingsState.sources = [storedSource(profile.copy())]
    networkState.response = { responseCode: status, result, header: {} }
    const before = networkState.requests.length
    const request = service.requestChapterOrderSuggestion({}, snapshot, profile, model, undefined, { reasoningEffort })
    let offer = false
    if (status === 200) assert.deepEqual((await request).operations, [])
    else await assert.rejects(request, error => {
      offer = service.canOfferGlmSwitch(error, profile, model)
      return true
    })
    assert.equal(networkState.requests.length, before + 1)
    const { url, options } = networkState.requests[before]
    assert.equal(options.header.Authorization, 'Bearer api-key-secret')
    return { url, wire: JSON.parse(options.extraData), offer }
  }
  const denial = '{"error":{"code":1113}}'
  const legacy = await call('glm-5.4', 429, denial, 'none')
  assert.equal(legacy.offer, true)
  assert.equal(legacy.url, chat + '/chat/completions')
  assert.equal(legacy.wire.reasoning_effort, 'none')
  for (const body of ['{}', '{"error":{"code":1302}}', '{"error":{"message":"1113"}}']) {
    assert.equal((await call('glm-5.4', 429, body)).offer, false)
  }
  assert.equal((await call('glm-5.4', 400, denial)).offer, false)
  assert.equal((await call('glm-5.4-beta', 429, denial)).offer, false)
  profile.glmGeneral = true
  for (const effort of [undefined, 'none', 'high']) {
    const { url, wire } = await call('glm-5.4', 200, responsesJson('{"operations":[]}'), effort)
    assert.equal(url, general)
    assert.ok(wire.input && !wire.messages && !('max_output_tokens' in wire))
    assert.deepEqual(wire.reasoning, effort ? { effort } : undefined)
  }
  const denied = await call('glm-4.7', 429, denial)
  assert.equal(denied.url, general)
  assert.equal(denied.offer, false)
  assert.equal((await call('glm-5.4-beta', 429, denial)).url, chat + '/chat/completions')
  profile.providerPresetId = ''
  const custom = await call('glm-5.4', 429, denial)
  assert.equal(custom.url, chat + '/chat/completions')
  assert.equal(custom.offer, false)
})

test('GLM notices show the localized reason, HTTP status and verified provider number together', () => {
  for (const [locale, expected] of [
    ['system-default', 'Invalid parameter value (HTTP 400, Zhipu 1214)'],
    ['en-US', 'Invalid parameter value (HTTP 400, Zhipu 1214)'],
    ['zh-Hant', '參數值無效（HTTP 400，智譜 1214）'],
    ['ja-JP', 'パラメータの値が無効です（HTTP 400、智譜 1214）'],
    ['ko-KR', '매개변수 값이 올바르지 않습니다 (HTTP 400, Zhipu 1214)'],
    ['zh-Hans', '参数值无效（HTTP 400，智谱 1214）'],
  ]) {
    appLocale = locale
    assert.equal(service.chapterOrderHttpErrorText('http_400_glm_1214'), expected)
  }
  assert.equal(service.chapterOrderHttpErrorText('http_429_glm_1113'), '当前接口计费被拒，请核对所用接口（HTTP 429，智谱 1113）')
  assert.equal(service.chapterOrderHttpErrorText('http_429_glm_1302'), '账户请求速率受限（HTTP 429，智谱 1302）')
  assert.equal(service.chapterOrderHttpErrorText('http_429'), '供应商返回HTTP 429')
  assert.equal(service.chapterOrderHttpErrorText('http_429_glm_1214'), '供应商返回HTTP 429')
  resetState()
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
  // #201 removes the old 500-character cutoff. Reject only when one
  // complete escaped row cannot fit, before sending any earlier segment.
  const longTitle = '漢\\\"'.repeat(60000)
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

function bindingModules(files) {
  const deps = {
    '../../i18n/AppStrings': localizedStrings,
    '@kit.CoreFileKit': { fileIo: {
      accessSync: file => files.has(file),
      statSync: file => ({ size: files.get(file).length }),
      readTextSync: file => files.get(file),
    } },
    '../../model/AppFileTextPersistence': { writeAppTextFile: (file, text) => files.set(file, text) },
    '../model/LlmSourceProfile': llmProfile,
    './LlmSourceProfileContract': contract,
    './ChapterOrderModelService': service,
  }
  deps['./TextAiSettings'] = loadModel('readerTranslation/services/TextAiSettings.ets', deps)
  deps['./ChapterOrderSettings'] = loadModel('readerTranslation/services/ChapterOrderSettings.ets', deps)
  return deps
}

function loadChapterSettings(files) {
  return bindingModules(files)['./ChapterOrderSettings'].ChapterOrderSettings
}

test('Command Code chat catalog route parses fenced multi-step JSON and honors current model restrictions', async () => {
  resetState()
  const files = new Map()
  const settings = loadChapterSettings(files)
  const context = { filesDir: '/test-only' }
  const profile = sourceProfile({
    baseUrl: 'https://api.commandcode.ai/provider/v1', chat: true, responses: true,
  })
  profile.providerPresetId = 'command-code'
  testModelRoutes.LlmModelRoutes.observe('command-code', [{ id: 'flash', supported_endpoints: ['/v1/chat/completions'] }])
  const source = storedSource(profile)
  settingsState.sources = [source]
  assert.deepEqual(settings.load(context), { useDefaultTextModel: true, sourceProfileId: '', modelId: '' })
  settings.save(context, { sourceProfileId: profile.sourceProfileId, modelId: 'flash' })
  assert.deepEqual(settings.load(context), { useDefaultTextModel: false, sourceProfileId: profile.sourceProfileId, modelId: 'flash' })
  assert.equal(settings.modelProblem(source, 'flash'), '')
  assert.ok(!Array.from(files.values()).join().includes(source.apiKey))

  const snapshot = snapshotFixture()
  const payload = { operations: [
    { op: 'moveBlock', ids: ['c1'], after: 'c2', reason: 'first' },
    { op: 'moveBlock', ids: ['c3'], after: 'c4', reason: 'second' },
  ] }
  const transport = fakeTransport(response(200, JSON.stringify({
    choices: [{ message: { content: '```json\n' + JSON.stringify(payload) + '\n```' } }],
  })))
  const proposal = await service.requestChapterOrderSuggestionWithTransport(context, snapshot, profile, 'flash',
    transport)
  assert.equal(transport.calls.length, 1)
  assert.match(transport.calls[0].url, /\/chat\/completions$/)
  assert.ok(transport.calls[0].headers['CommandCode-Session-Id'])
  const preview = tidy.previewChapterOrderProposal(snapshot, proposal)
  assert.equal(preview.moves.length, 2)
  assert.deepEqual(preview.suggestedIds, [1, 0, 3, 2, 4].map(index => snapshot.originalIds[index]))
  assert.deepEqual(tidy.previewChapterOrderProposal(snapshot, { ...proposal, operations: [proposal.operations[1]] })
    .suggestedIds, [0, 1, 3, 2, 4].map(index => snapshot.originalIds[index]))

  source.profile.disabledModelIds.push('flash')
  assert.equal(settings.modelProblem(source, settings.load(context).modelId), 'llm_model_blocked')
  assert.equal(settings.load(context).modelId, 'flash')
  await assertRejects(service.requestChapterOrderSuggestionWithTransport(context, snapshot, profile, 'flash', transport),
    ['modelDisabled'])
  assert.equal(transport.calls.length, 1)

  const routes = testModelRoutes.LlmModelRoutes
  const custom = storedSource(sourceProfile({
    id: 'custom', baseUrl: 'https://custom.example.test/v1', responses: true, chat: true,
  }))
  custom.profile.sourceRevision = 3
  routes.bind(custom.profile, 'test-warm-scope')
  routes.observe('custom:test-warm-scope', [{ id: 'flash', supported_endpoints: ['/v1/chat/completions'] }])
  settings.save(context, settings.selection(custom, 'flash'))
  const reopened = settings.load(context)
  // The second route scope starts without an in-memory discovery table.
  routes.bind(custom.profile, 'test-cold-scope')
  assert.equal(routes.api(custom.profile, 'flash'), 'responses')
  routes.observe('custom:test-cold-scope', [{ id: 'translation-only', supported_endpoints: ['/v1/chat/completions'] }])
  assert.equal(settings.bindingProblem(custom, reopened), '')
  assert.equal(routes.api(custom.profile, 'flash', settings.routeHint(custom, reopened)), 'chat')
  assert.equal(routes.api(custom.profile, 'flash'), 'responses', 'another consumer keeps its own route selection')
  routes.observe('custom:test-cold-scope', [{ id: 'flash', context_length: 65536 }])
  assert.equal(routes.api(custom.profile, 'flash', settings.routeHint(custom, reopened)), 'chat')
  assert.equal(routes.contextLength(custom.profile, 'flash'), 65536)
  custom.profile.sourceRevision++
  routes.bind(custom.profile, 'test-edited-scope')
  assert.equal(settings.bindingProblem(custom, reopened), 'chapter_order_binding_changed')
})

test('v2 mixed operations use only temporary codes and optional organization metadata on the wire', async () => {
  resetState()
  const source = snapshotFixture()
  const snapshot = tidy.chapterOrderDraftSnapshot(source, source.originalIds, {
    [source.originalIds[1]]: { edition: 'serial', category: 'main', skipAutoContinue: false },
  })
  const profile = sourceProfile({ responses: true })
  settingsState.sources = [storedSource(profile)]
  const result = {
    protocolVersion: 2,
    operations: [
      { op: 'moveBlock', ids: ['c3'], after: 'c1' },
      { op: 'classify', ids: ['c2'], category: 'extra', skipAutoContinue: true, reason: '番外' },
    ],
  }
  const transport = fakeTransport(response(200, responsesJson(JSON.stringify(result))))
  const proposal = await service.requestChapterOrderSuggestionWithTransport({}, snapshot, profile, 'model-a', transport)
  const text = catalogTextFromRequest(transport.calls[0])
  const catalog = parseCatalogRequest(text).catalog
  assert.deepEqual(catalog[1], ['c2', source.entries[1].title, 'g1', true, 'serial', 'main', false])
  assert.ok(!text.includes(source.originalIds[1]))
  assert.ok(!text.includes(snapshot.snapshotId))
  assert.deepEqual(proposal.operations[1].ids, [source.originalIds[1]])
  const preview = tidy.previewChapterOrderProposal(snapshot, proposal)
  assert.equal(preview.accepted, true)
  assert.equal(preview.classifications.length, 1)
  assert.equal(preview.moves.length, 1)
})

test('classification rejects extra fields, malformed enums and source widening; wire v1 retains moves', async () => {
  resetState()
  const rows = rowsFixture()
  rows[1].continuationEligible = false
  const snapshot = snapshotFixture(rows)
  const profile = sourceProfile({ responses: true })
  settingsState.sources = [storedSource(profile)]
  const classify = fields => ({ op: 'classify', ids: ['c2'], ...fields })
  for (const [operation, code] of [
    [classify({ category: 'unknown' }), 'invalidClassification'],
    [classify({ edition: null }), 'invalidClassification'],
    [classify({ skipAutoContinue: 'true' }), 'invalidClassification'],
    [classify({ skipAutoContinue: false }), 'continuationWidening'],
    [classify({ after: 'c1', category: 'notice' }), 'unexpectedField'],
    [classify({}), 'invalidClassification'],
    [classify({ ids: ['c2', 'c2'], category: 'notice' }), 'duplicateIdInBlock'],
  ]) {
    const transport = fakeTransport(response(200, responsesJson(JSON.stringify({ operations: [operation] }))))
    await assertRejects(service.requestChapterOrderSuggestionWithTransport(
      {}, snapshot, profile, 'model-a', transport), [code])
  }
  const legacy = fakeTransport(response(200, responsesJson(JSON.stringify({
    protocolVersion: 1, operations: [{ op: 'moveBlock', ids: ['c3'], after: 'c1' }],
  }))))
  // The representative v1 move must use the original source-eligible catalog.
  const proposal = await service.requestChapterOrderSuggestionWithTransport(
    {}, snapshotFixture(), profile, 'model-a', legacy)
  assert.equal(proposal.protocolVersion, 1)
  const movesOnly = tidy.chapterOrderDraftSnapshot(snapshot, snapshot.originalIds, undefined, true)
  const unexpected = fakeTransport(response(200, responsesJson(JSON.stringify({
    operations: [classify({ category: 'notice' })],
  }))))
  await assertRejects(service.requestChapterOrderSuggestionWithTransport(
    {}, movesOnly, profile, 'model-a', unexpected), ['unsupportedOperation'])
})

test('chapter thinking depth uses the selected wire format and model default emits no override', async () => {
  const noChanges = '{"operations":[]}'
  const variants = [
    { profile: sourceProfile({ chat: true }), reply: chatJson(noChanges), endpoint: '/chat/completions', chat: true },
    { profile: sourceProfile({ responses: true }), reply: responsesJson(noChanges), endpoint: '/responses' },
    { profile: sourceProfile({ type: 'codex_oauth_experimental', responses: true, baseUrl: '' }),
      reply: responsesSse(noChanges), endpoint: '/backend-api/codex/responses' },
  ]
  for (const variant of variants) {
    resetState()
    const { profile, reply, endpoint, chat } = variant
    settingsState.sources = [storedSource(profile)]
    codexState.tokens = { accessToken: 'offline', accountId: 'account', expiresAt: 9999999999999 }
    const snapshot = snapshotFixture()
    for (const effort of ['', 'none', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max']) {
      const transport = fakeTransport(response(200, reply))
      const suggestion = await service.requestChapterOrderSuggestionWithTransport(
        {}, snapshot, profile, 'model-a', transport, undefined, { reasoningEffort: effort })
      assert.equal(transport.calls.length, 1)
      const [request] = transport.calls
      assert.ok(new URL(request.url).pathname.endsWith(endpoint))
      assertCatalogWhitelist(request, rowsFixture())
      const wire = JSON.parse(request.body)
      assert.deepEqual(suggestion.operations, [])
      for (const key of ['max_output_tokens', 'max_tokens', 'max_completion_tokens']) {
        assert.equal(Object.hasOwn(wire, key), false, key)
      }
      assert.equal(Object.hasOwn(wire, 'reasoning_effort'), Boolean(chat && effort))
      assert.equal(Object.hasOwn(wire, 'reasoning'), Boolean(!chat && effort))
      assert.equal(wire.reasoning_effort, chat && effort ? effort : undefined)
      assert.deepEqual(wire.reasoning, !chat && effort ? { effort } : undefined)
    }

    const transport = fakeTransport(response(200, reply))
    await assertRejects(service.requestChapterOrderSuggestionWithTransport(
      {}, snapshot, profile, 'model-a', transport, undefined, { reasoningEffort: 'invented' }),
    ['invalidReasoningEffort'])
    const originalLoad = settingsModule.KomaTranslationSettings.load
    let current = true
    settingsModule.KomaTranslationSettings.load = async () => {
      current = false
      return originalLoad()
    }
    try {
      await assertRejects(service.requestChapterOrderSuggestionWithTransport(
        {}, snapshot, profile, 'model-a', transport, undefined, { reasoningEffort: 'high', bindingCurrent: () => current }),
      ['sourceChanged'])
    } finally {
      settingsModule.KomaTranslationSettings.load = originalLoad
    }
    assert.equal(transport.calls.length, 0)
  }
})

test('response diagnostics reject incomplete generation before validating chapter actions', async () => {
  const ready = '{"operations":[]}'
  const enclosed = JSON.parse(responsesJson(ready))
  const moveBeforeIncomplete = JSON.parse(responsesJson(
    '{"operations":[{"op":"moveBlock","ids":["c3"],"after":"c1"}]}'))
  const json = value => JSON.stringify(value)
  const sse = (...events) => events.map(event => 'data: ' + json(event)).join('\r\n\r\n') + '\r\n'
  const delta = { type: 'response.output_text.delta', delta: ready }
  const incomplete = { status: 'incomplete', incomplete_details: { reason: 'max_output_tokens' } }
  const responseProfile = sourceProfile({ responses: true })
  const chatProfile = sourceProfile({ chat: true })
  const codexProfile = sourceProfile({ type: 'codex_oauth_experimental', responses: true, baseUrl: '' })
  const cases = [
    [responseProfile, json({ ...moveBeforeIncomplete, ...incomplete }), 'truncatedResponse'],
    [responseProfile, json({ ...enclosed, status: 'incomplete', incomplete_details: { reason: 'content_filter' } }),
      'responseUnfinished'],
    [responseProfile, json({ ...enclosed, status: 'failed' }), 'responseUnfinished'],
    [responseProfile, json({ error: { code: 'provider_error' } }), 'responseUnfinished'],
    [responseProfile, json({ status: 'completed', output: [] }), 'responseUnavailable'],
    [responseProfile, '', 'responseUnavailable'],
    [responseProfile, '<html>no response</html>', 'responseUnavailable'],
    [codexProfile, sse(delta, { type: 'response.incomplete', response: incomplete }), 'truncatedResponse'],
    [codexProfile, sse(delta, { type: 'response.failed' }), 'responseUnfinished'],
    [codexProfile, sse(delta, { type: 'error', error: { code: 'hidden-provider-detail' } }), 'responseUnfinished'],
    [codexProfile, sse(delta), 'responseUnfinished'],
    [codexProfile, 'data: [DONE]\r\n', 'responseUnavailable'],
    [chatProfile, json({ choices: [{ finish_reason: 'length', message: { content: ready } }] }), 'truncatedResponse'],
    [chatProfile, json({ choices: [{ finish_reason: 'content_filter' }] }), 'responseUnfinished'],
    [chatProfile, json({ choices: [] }), 'responseUnavailable'],
    [chatProfile, chatJson('说明\n' + ready), 'malformedResponse'],
    [responseProfile, responsesJson(ready + ready), 'malformedResponse'],
    [chatProfile, chatJson('[]'), 'invalidProposalShape'],
    [responseProfile, responsesJson('{}'), 'incompleteOperation'],
    [codexProfile, responsesSse('{"operations":[],"extra":"not allowed"}'), 'unexpectedField'],
    [responseProfile, responsesJson('{"operations":[],"reason":17}'), 'invalidProposalField'],
  ]
  for (const [profile, body, code] of cases) {
    resetState()
    settingsState.sources = [storedSource(profile)]
    codexState.tokens = { accessToken: 'offline', accountId: 'account', expiresAt: 9999999999999 }
    const transport = fakeTransport(response(200, body))
    await assertRejects(service.requestChapterOrderSuggestionWithTransport(
      {}, snapshotFixture(), profile, 'model-a', transport), [code])
    assert.equal(transport.calls.length, 1)
  }

  for (const [profile, body] of [
    [chatProfile, chatJson('\uFEFF  ' + ready + '\n')],
    [responseProfile, responsesJson('  ```JSON\r\n' + ready + '\r\n```  ')],
    [codexProfile, sse({ type: 'response.created', response: { status: 'in_progress' } },
      delta, { type: 'response.completed', response: { status: 'completed' } })],
    [codexProfile, sse({ type: 'response.completed', response: { ...enclosed, status: 'completed' } })],
  ]) {
    resetState()
    settingsState.sources = [storedSource(profile)]
    codexState.tokens = { accessToken: 'offline', accountId: 'account', expiresAt: 9999999999999 }
    const transport = fakeTransport(response(200, body))
    const suggestion = await service.requestChapterOrderSuggestionWithTransport(
      {}, snapshotFixture(), profile, 'model-a', transport)
    assert.deepEqual(suggestion.operations, [])
    assert.equal(transport.calls.length, 1)
  }
})

test('native HTTP timeouts, byte limits and transport interruption retain safe categories', async () => {
  const profile = sourceProfile({ responses: true })
  for (const [sdkCode, code] of [
    [2300028, 'timeout'], [2300063, 'responseTooLarge'], [2300018, 'truncatedResponse'],
    [2300052, 'responseUnavailable'], [2300007, 'transport'],
  ]) {
    resetState()
    settingsState.sources = [storedSource(profile)]
    networkState.response = Object.assign(new Error('private network detail'), { code: sdkCode })
    await assertRejects(service.requestChapterOrderSuggestion({}, snapshotFixture(), profile, 'model-a'), [code])
    assert.equal(networkState.requests.length, 1)
    assert.equal(networkState.destroyed, 1)
    const { options } = networkState.requests[0]
    assert.equal(options.connectTimeout, 20000)
    assert.equal(options.readTimeout, 120000)
    assert.equal(options.maxLimit, 2 * 1024 * 1024)
  }

  settingsState.sources = [storedSource(profile)]
  const oversized = fakeTransport(response(200, '章'.repeat(700000)))
  await assertRejects(service.requestChapterOrderSuggestionWithTransport(
    {}, snapshotFixture(), profile, 'model-a', oversized), ['responseTooLarge'])
  const tooManyChars = fakeTransport(response(200, responsesJson('章'.repeat(65537))))
  await assertRejects(service.requestChapterOrderSuggestionWithTransport(
    {}, snapshotFixture(), profile, 'model-a', tooManyChars), ['responseTooLarge'])
})

test('chapter settings preserve their own depth through legacy load, model picker and connection changes', async () => {
  resetState()
  const files = new Map()
  const settings = loadChapterSettings(files)
  const context = { filesDir: '/test-only' }
  const filename = context.filesDir + '/chapter-order-settings.v1.json'
  files.set(filename, JSON.stringify({ version: 1, sourceProfileId: 'old', modelId: 'old-model' }))
  const translation = { sourceProfileId: 'old', modelId: 'translation-model', reasoningEffort: 'max' }
  const otherFile = context.filesDir + '/translation-test-sentinel.json'
  files.set(otherFile, JSON.stringify(translation))
  const old = storedSource(sourceProfile({ id: 'old', responses: true }))
  const next = storedSource(sourceProfile({ id: 'next', chat: true }))
  old.profile.capabilities.modelCatalog = true
  next.profile.capabilities.modelCatalog = true
  settingsState.sources = [old, next]
  assert.deepEqual(settings.load(context), { useDefaultTextModel: false, sourceProfileId: 'old', modelId: 'old-model' })

  const src = fs.readFileSync(path.join(base, 'components/ChapterOrderSettingsContent.ets'), 'utf8')
  const controller = src.slice(0, src.indexOf('\n  @Builder')).replace('struct ChapterOrderSettingsContent', 'class ChapterOrderSettingsContent')
  const ast = ts.createSourceFile('chapter-settings.ts', controller, ts.ScriptTarget.ES2020, true)
  const component = ast.statements.find(node => ts.isClassDeclaration(node) && node.name?.text === 'ChapterOrderSettingsContent')
  const used = new Set(['source', 'reload', 'save', 'selectConnection', 'selectReasoningEffort', 'openModels'])
  const methods = component.members.filter(member => used.has(member.name?.getText(ast)))
    .map(member => member.getText(ast).replace(/^@Computed\s+/, '')).join('\n')
  const js = ts.transpileModule('class SettingsController {\n' + methods + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2020 },
  }).outputText
  const uiClass = new Function('ChapterOrderSettings', 'KomaTranslationSettings', 'supportsChapterOrderModel',
    'ModelSourcesTitleAction', js + '\nreturn SettingsController')(
    settings, settingsModule.KomaTranslationSettings, service.supportsChapterOrderModel, class ModelPicker {})
  let picker
  const ui = Object.assign(new uiClass(), {
    context: () => context, epoch: 0, changes: { revision: 0 }, onModelPage: page => { picker = page },
  })
  await ui.reload()
  ui.selectReasoningEffort('low')
  ui.openModels()
  assert.equal(picker.selectedModel, 'old-model')
  assert.equal(picker.chooseModel('new-model'), true)
  await ui.reload()
  assert.deepEqual(settings.load(context), { useDefaultTextModel: false, sourceProfileId: 'old', modelId: 'new-model', reasoningEffort: 'low' })

  const stalePicker = picker
  ui.selectConnection('next')
  assert.deepEqual(settings.load(context), { useDefaultTextModel: false, sourceProfileId: 'next', modelId: '', reasoningEffort: 'low' })
  assert.equal(stalePicker.chooseModel('late-model'), false)
  ui.openModels()
  assert.equal(picker.chooseModel('other-model'), true)
  const before = settings.load(context)
  const revision = settings.revision
  ui.selectReasoningEffort('high')
  ui.selectReasoningEffort('low')
  assert.deepEqual(settings.load(context), before)
  assert.equal(settings.isCurrent(context, before, revision), false)

  ui.selectReasoningEffort('')
  await ui.reload()
  assert.equal(Object.hasOwn(JSON.parse(files.get(filename)), 'reasoningEffort'), false)
  assert.deepEqual(settings.load(context), { useDefaultTextModel: false, sourceProfileId: 'next', modelId: 'other-model' })
  const raw = JSON.parse(files.get(filename))
  files.set(filename, JSON.stringify({ ...raw, reasoningEffort: 'not-a-real-value' }))
  assert.deepEqual(settings.load(context), { useDefaultTextModel: false, sourceProfileId: 'next', modelId: 'other-model' })
  next.profile.disabledModelIds.push('other-model')
  assert.equal(settings.bindingProblem(next, settings.load(context)), 'llm_model_blocked')
  assert.deepEqual(JSON.parse(files.get(otherFile)), translation)
})

function longCatalog(count, suffix = '') {
  return snapshotFixture(Array.from({ length: count }, (_, i) => ({
    id: 'private-' + i, title: (i >= count - 2 ? '公告' : '第' + (count - i) + '话') + suffix,
    readingGroup: 'secret-group', readingOrder: i, continuationEligible: true,
  })))
}

test('long catalogs keep explicit codes, exact windows and a single charge when they fit', async () => {
  resetState()
  const routes = testModelRoutes.LlmModelRoutes
  const glm = sourceProfile({ chat: true, baseUrl: 'https://open.bigmodel.cn/api/paas/v4' })
  glm.providerPresetId = 'glm-cn'
  glm.glmGeneral = true
  const gateway = sourceProfile({ responses: true, baseUrl: glm.baseUrl })
  const deepseek = sourceProfile({ responses: true, baseUrl: 'https://api.deepseek.com' })
  deepseek.providerPresetId = 'deepseek'
  assert.equal(routes.contextLength(gateway, 'glm-5.4'), undefined)
  assert.equal(routes.contextLength(glm, 'glm-5.4'), 1000000)
  for (const name of ['glm-5.1', 'glm-4.7']) assert.equal(routes.contextLength(glm, name), 200000)
  for (const name of ['deepseek-v4-pro', 'deepseek-v4-flash', 'deepseek-flash']) {
    assert.equal(routes.contextLength(deepseek, name), 1000000)
  }
  for (const [profile, count] of [[gateway, 36], [gateway, 1000], [gateway, 1001], [gateway, 3874], [glm, 3874]]) {
    const snapshot = longCatalog(count)
    settingsState.sources = [storedSource(profile)]
    const transport = fakeTransport((_n, _url, _method, _headers, body) => {
      const rows = JSON.parse(catalogTextFromRequest({ body })).catalog
      return response(200, responsesJson(JSON.stringify({ operations: [
        { op: 'classify', ids: [rows.at(-1)[0]], category: 'notice' },
      ] })))
    })
    const result = await service.requestChapterOrderSuggestionWithTransport({}, snapshot, profile, 'glm-5.4', transport)
    assert.equal(transport.calls.length, 1)
    const text = catalogTextFromRequest(transport.calls[0])
    const input = parseCatalogRequest(text)
    assert.deepEqual(input.defaults, ['g1', true])
    assert.deepEqual(input.catalog, snapshot.entries.map((e, i) => ['c' + (i + 1), e.title]))
    assert.deepEqual(result.operations[0].ids, [snapshot.originalIds.at(-1)])
    assert.ok(!text.includes('private-') && !text.includes('secret-group'))
    if (count === 3874) assert.ok(text.length < 111000)
  }
  const sample = longCatalog(2)
  sample.entries[0].continuationEligible = undefined
  sample.entries[1].continuationEligible = false
  sample.entries[1].skipAutoContinue = false
  sample.entries[1].title = '話'.repeat(501)
  const transport = fakeTransport(response(200, responsesJson('{"operations":[]}')))
  await service.requestChapterOrderSuggestionWithTransport({}, sample, glm, 'glm-5.4', transport)
  assert.deepEqual(parseCatalogRequest(catalogTextFromRequest(transport.calls[0])).catalog,
    [['c1', '公告', 'g1', null], ['c2', sample.entries[1].title, 'g1', false, null, null, false]])
})

test('confirmed segments cover escaped titles, merge overlap once and validate the whole draft beyond 16 actions', async () => {
  resetState()
  const profile = sourceProfile({ responses: true })
  const routes = testModelRoutes.LlmModelRoutes
  routes.bind(profile, 'segments')
  routes.observe('custom:segments', [{ id: 'model', context_length: 131072, top_provider: { context_length: 65536 } }])
  const source = storedSource(profile)
  settingsState.sources = [source]
  const snapshot = longCatalog(3874, '章"\\\n🌙')
  const progress = []
  let approved = 0
  let active = 0
  const transport = fakeTransport(async (n, _url, _method, _headers, body) => {
    active++
    await Promise.resolve()
    const { catalog } = JSON.parse(catalogTextFromRequest({ body }))
    const operations = catalog.slice(4, 11).map(([id]) => ({ op: 'classify', ids: [id], category: 'extra' }))
    if (n <= 2) {
      const overlap = n === 1 ? catalog.slice(-4) : catalog.slice(0, 4)
      operations.push({ op: 'classify', ids: [overlap[0][0]], category: 'notice' })
      operations.push({ op: 'moveBlock', ids: [overlap[3][0]], after: overlap[1][0] })
    }
    if (n === approved) operations.push({ op: 'classify', ids: [catalog.at(-1)[0]], category: 'notice' })
    active--
    return response(200, responsesJson(JSON.stringify({ operations, doubt: 'review ' + n })))
  })
  const result = await service.requestChapterOrderSuggestionWithTransport({}, snapshot, profile, 'model', transport,
    undefined, {
      confirmSegments: async count => {
        assert.equal(transport.calls.length, 0)
        assert.equal(approved, 0)
        approved = count
        return true
      },
      onProgress: (n, total) => { assert.equal(active, 0); progress.push([n, total]) },
    })
  assert.equal(transport.calls.length, approved)
  assert.ok(approved >= 3 && approved <= 5)
  const covered = new Map()
  for (const [i, call] of transport.calls.entries()) {
    const text = catalogTextFromRequest(call)
    const input = parseCatalogRequest(text)
    assert.deepEqual(progress[i], [i + 1, approved])
    assert.equal(input.start, i ? covered.size - 3 : 1)
    assert.ok(Buffer.byteLength(text + JSON.parse(call.body).instructions) + 512 <= 65536 * 0.75)
    input.catalog.forEach(([id, title], j) => {
      assert.equal(id, 'c' + (input.start + j))
      assert.equal(title, snapshot.entries[input.start + j - 1].title)
      covered.set(id, title)
    })
  }
  assert.equal(covered.size, 3874)
  assert.match(result.doubt, /review 1/)
  assert.ok(result.doubt.includes('review ' + approved))
  const preview = tidy.previewChapterOrderProposal(snapshot, result)
  assert.ok(preview.accepted)
  assert.equal(preview.moves.length, 1)
  assert.equal(preview.classifications.length, approved * 7 + 2)
  assert.equal(preview.suggestedOverrides[snapshot.originalIds.at(-1)].category, 'notice')
  assert.equal(new Set(preview.suggestedIds).size, 3874)
  // No discovered context. Split solely at the serialized JSON guard.
  const larger = longCatalog(16000)
  const empty = fakeTransport(response(200, responsesJson('{"operations":[],"doubt":"uncertain"}')))
  const noMoves = await service.requestChapterOrderSuggestionWithTransport({}, larger, profile, 'unknown', empty,
    undefined, { confirmSegments: async count => count === 2 })
  assert.equal(empty.calls.length, 2)
  assert.ok(empty.calls.every(call => catalogTextFromRequest(call).length <= 262144))
  assert.equal(JSON.parse(catalogTextFromRequest(empty.calls[1])).catalog.at(-1)[0], 'c16000')
  assert.match(noMoves.doubt, /uncertain/)
})

test('a cancelled, stale, conflicting or failed window never publishes partial advice or retries', async () => {
  resetState()
  const snapshot = longCatalog(3874)
  const profile = sourceProfile({ chat: true })
  const hint = { id: 'test', api: 'chat', textOnly: false, contextLength: 32768 }
  for (const [scenario, expected, calls] of [
    ['decline', 'cancelled', 0], ['unknown', 'unknownId', 1], ['cancel', 'sourceChanged', 1],
    ['key', 'sourceChanged', 1], ['conflict', 'segmentConflict', 2], ['anchor', 'segmentConflict', 2],
    ['timeout', 'transport', 2], ['capacity', 'http_400_context', 2], ['widen', 'continuationWidening', 2],
  ]) {
    let current = true
    settingsState.sources = [storedSource(profile)]
    const transport = fakeTransport((n, _url, _method, _headers, body) => {
      const rows = JSON.parse(catalogTextFromRequest({ body })).catalog
      const border = n === 1 ? rows.slice(-4) : rows.slice(0, 4)
      if (scenario === 'key') settingsState.sources = [storedSource(profile, 'new-key')]
      if (scenario === 'cancel') current = false
      if (scenario === 'timeout' && n === 2) throw Error('offline')
      if (scenario === 'capacity' && n === 2) {
        return response(400, '{"error":{"code":"context_length_exceeded","message":"private"}}')
      }
      let op = { op: 'classify', ids: [border[0][0]], category: n === 1 ? 'extra' : 'notice' }
      if (scenario === 'unknown') op.ids = ['c3874']
      if (scenario === 'anchor') op = { op: 'moveBlock', ids: [border[3][0]], after: border[n - 1][0] }
      if (scenario === 'widen' && n === 2) op.skipAutoContinue = false
      return response(200, chatJson(JSON.stringify({ operations: [op] })))
    })
    await assertRejects(service.requestChapterOrderSuggestionWithTransport({}, snapshot, profile, 'test', transport,
      hint, { confirmSegments: async () => scenario !== 'decline', bindingCurrent: () => current }), [expected])
    assert.equal(transport.calls.length, calls, scenario)
  }
})

test('only an explicit context rejection offers a smaller, consented whole-catalog retry', async () => {
  resetState()
  const profile = sourceProfile({ responses: true })
  settingsState.sources = [storedSource(profile)]
  const snapshot = longCatalog(3874)
  const transport = fakeTransport(n => n === 1
    ? response(400, JSON.stringify({ error: { code: 'context_length_exceeded' } }))
    : response(200, responsesJson('{"operations":[]}')))
  const analyze = options => service.requestChapterOrderSuggestionWithTransport(
    {}, snapshot, profile, 'unknown', transport, undefined, options)
  let retryBytes
  await assert.rejects(analyze(), error => {
    retryBytes = error.retryBytes
    return error.codes[0] === 'http_400_context' && retryBytes > 0
  })
  assert.equal(transport.calls.length, 1)
  const prompts = []
  await assertRejects(analyze({ retryBytes, confirmSegments: async n => { prompts.push(n); return false } }), ['cancelled'])
  assert.equal(transport.calls.length, 1)
  const retry = await analyze({ retryBytes, confirmSegments: async n => { prompts.push(n); return true } })
  assert.deepEqual(prompts, [2, 2])
  assert.equal(retry.segmentCount, 2)
  assert.equal(transport.calls.length, 3)
  const covered = new Set()
  for (const call of transport.calls.slice(1)) {
    const text = catalogTextFromRequest(call)
    assert.ok(Buffer.byteLength(text) <= retryBytes)
    for (const [id] of JSON.parse(text).catalog) covered.add(id)
  }
  assert.equal(covered.size, 3874)
  const single = fakeTransport(response(400, '{"error":{"code":"context_length_exceeded"}}'))
  await assertRejects(service.requestChapterOrderSuggestionWithTransport(
    {}, longCatalog(1), profile, 'unknown', single), ['inputTooLarge'])
  for (const status of [400, 429]) {
    const other = fakeTransport(response(status, '{"error":{"message":"context_length_exceeded","code":1113}}'))
    await assert.rejects(service.requestChapterOrderSuggestionWithTransport({}, snapshot, profile, 'unknown', other),
      error => error.codes[0] === 'http_' + status && !error.retryBytes)
    assert.equal(other.calls.length, 1)
  }
})

test('cross-window moves must commute, repeated advice keeps notes and partially new classifications', async () => {
  resetState()
  const profile = sourceProfile({ responses: true })
  settingsState.sources = [storedSource(profile)]
  const snapshot = snapshotFixture(Array.from({ length: 9 }, (_, i) => ({
    id: 'real-' + (i + 1), title: '第' + (i + 1) + '话', readingGroup: 'main',
    readingOrder: i, continuationEligible: true,
  })))
  const move = (id, after) => ({ op: 'moveBlock', ids: ['c' + id], after: 'c' + after })
  const classify = ids => ({ op: 'classify', ids, category: 'extra' })
  const run = async (first, second) => {
    const transport = fakeTransport(n => response(200, responsesJson(JSON.stringify({ operations: n === 1 ? first : second }))))
    const result = await service.requestChapterOrderSuggestionWithTransport({}, snapshot, profile, 'unknown', transport,
      undefined, { retryBytes: 185, confirmSegments: async count => count === 2 })
    assert.deepEqual(transport.calls.map(call => JSON.parse(catalogTextFromRequest(call)).catalog.map(row => row[0])),
      [['c1','c2','c3','c4','c5','c6','c7'], ['c4','c5','c6','c7','c8','c9']])
    return result
  }
  const result = await run([move(7, 4)], [move(5, 6)])
  assert.deepEqual(tidy.previewChapterOrderProposal(snapshot, result).suggestedIds,
    [1,2,3,4,7,6,5,8,9].map(i => 'real-' + i))
  await assertRejects(run([move(7, 4)], [move(5, 4)]), ['segmentConflict'])
  await assertRejects(run([move(7, 4)], [move(7, 5)]), ['segmentConflict'])
  await assertRejects(run([move(7, 4)], [move(4, 6)]), ['segmentConflict'])
  await assertRejects(run([classify(['c5'])], [{ ...classify(['c5']), skipAutoContinue: false }]), ['segmentConflict'])
  const combined = await run([move(7, 4), { ...classify(['c5']), reason: 'first' }], [
    { ...move(7, 4), doubt: 'check order' },
    { ...classify(['c5','c9']), reason: 'second', doubt: 'check editions' },
  ])
  assert.equal(combined.operations.length, 3)
  assert.equal(combined.operations[0].doubt, 'check order')
  assert.equal(combined.operations[1].reason, 'first\nsecond')
  assert.equal(combined.operations[1].doubt, 'check editions')
  assert.deepEqual(combined.operations[2].ids, ['real-9'])
})

test('existing Codex discovery scopes the active window to the login and all windows retain streaming and depth', async () => {
  resetState()
  const catalog = loadModel('readerTranslation/services/ComicTranslationModelCatalogService.ets', {
    '../KomaTranslationSettings': settingsModule,
    '../constants/TranslationHttpIdentity': { TranslationHttpIdentity: { USER_AGENT: 'test' } },
    '../model/LlmSourceProfile': llmProfile,
    '../network/AxiosHttpClient': axiosModule,
    '../network/OpenAiEndpoint': loadModel('readerTranslation/network/OpenAiEndpoint.ets', {}),
    './ExperimentalCodexOAuthService': codexModule,
  }).ComicTranslationModelCatalogService
  const profile = sourceProfile({ responses: true, type: 'codex_oauth_experimental', baseUrl: '' })
  profile.capabilities.modelCatalog = true
  settingsState.sources = [storedSource(profile)]
  codexState.tokens = { accessToken: 'offline', accountId: 'test', expiresAt: 9999999999999 }
  const discovery = fakeTransport(response(200, JSON.stringify({ models: [
    { slug: 'model', context_window: 65536, max_context_window: 1000000 },
    { slug: 'unknown', max_context_window: 65536 },
  ] })))
  assert.deepEqual(await catalog.fetchSource({}, profile.sourceProfileId, discovery), ['model', 'unknown'])
  assert.equal(discovery.calls.length, 1)
  const routes = testModelRoutes.LlmModelRoutes
  assert.equal(routes.contextLength(profile, 'model'), 65536)
  assert.equal(routes.contextLength(profile, 'unknown'), undefined)
  const transport = fakeTransport(response(200, responsesSse('{"operations":[]}')))
  await service.requestChapterOrderSuggestionWithTransport({}, longCatalog(3874), profile, 'model', transport,
    undefined, { reasoningEffort: 'high', confirmSegments: async n => n === 2 })
  assert.equal(transport.calls.length, 2)
  for (const call of transport.calls) {
    const wire = JSON.parse(call.body)
    assert.equal(wire.stream, true)
    assert.equal(wire.reasoning.effort, 'high')
  }
  profile.sourceRevision++
  assert.equal(routes.contextLength(profile, 'model'), undefined)
})

// Use the same real routes, HTTP adapter and platform doubles as the chapter protocol cases above.
function textFixture() {
  resetState()
  const files = new Map()
  const context = { filesDir: '/local', cacheDir: '/cache' }
  const deps = { ...serviceDeps, ...bindingModules(files) }
  const io = deps['@kit.CoreFileKit'].fileIo
  Object.assign(io, { access: io.accessSync, stat: io.statSync, unlink: file => files.delete(file) })
  deps['@kit.ArkTS'] = { buffer: Buffer, util: { TextEncoder: class { encodeInto(s) { return Buffer.from(s) } } },
    taskpool: { execute: async (fn, ...args) => fn(...args) } }
  deps['../../Sha256'] = { sha256Hex: bytes => require('node:crypto').createHash('sha256').update(bytes).digest('hex') }
  const load = name => deps['./' + name] = loadModel('readerTranslation/services/' + name + '.ets', deps)
  load('CacheStat')
  const cache = load('TextAiTranslationCache').TextAiTranslationCache
  load('TextAiRequest')
  const detail = load('MangaDetailTranslationService').MangaDetailTranslationService
  const comments = load('SourceCommentsAiService').SourceCommentsAiService
  const settings = deps['./TextAiSettings'].TextAiSettings
  const chapter = deps['./ChapterOrderSettings'].ChapterOrderSettings
  const source = storedSource(sourceProfile({ id: 'local-source', chat: true }))
  settingsState.sources = [source]
  const prefs = { ...settings.defaults(), ...chapter.selection(source, 'model-a', 'low') }
  const reply = value => {
    const content = typeof value === 'string' ? value : JSON.stringify(value)
    networkState.response = { responseCode: 200, result: JSON.stringify({ choices: [{ message: { content } }] }) }
  }
  const wire = () => JSON.parse(networkState.requests.at(-1).options.extraData)
  const detailUi = load('DetailTranslationSession')
  const commentUi = load('CommentTranslationSession')
  return { files, context, cache, detail, comments, settings, chapter, source, prefs, reply, wire, detailUi, commentUi, load }
}

test('text AI: v1 inheritance, independent overrides, two revision guards and damaged files', () => {
  const { files, context, settings, chapter, prefs, source } = textFixture()
  const path = context.filesDir + '/text-ai-settings.v1.json'
  const order = context.filesDir + '/chapter-order-settings.v1.json'
  assert.equal(settings.load(context).targetLanguage, 'app')
  assert.equal(settings.load(context).detailTranslateScope, 'synopsis_and_tags')
  for (const broken of ['{', 'null', '{"version":2}', 'x'.repeat(8193)]) {
    files.set(path, broken)
    assert.equal(settings.load(context).modelId, '')
    assert.equal(files.get(path), broken)
  }
  settings.save(context, { ...prefs, apiKey: 'private', account: 'private' })
  assert(!files.get(path).includes('private'))
  const stored = files.get(path)
  files.set(path, JSON.stringify({ ...JSON.parse(stored), detailTranslateScope: 'damaged' }))
  assert.equal(settings.load(context).modelId, '')
  files.set(path, stored)
  const resolved = chapter.resolveEffectiveBinding(context)
  assert.equal(resolved.modelId, 'model-a')
  assert.equal(resolved.reasoningEffort, 'low')
  source.profile.disabledModelIds.push('model-a')
  assert.equal(chapter.bindingProblem(source, resolved), 'llm_model_blocked')
  const start = chapter.revision, revision = settings.revision
  assert(chapter.isCurrent(context, resolved, start))
  const locale = settings.language(prefs)
  appLocale = 'ko-KR'
  assert.equal(settings.language(prefs), 'ko-KR')
  assert(!settings.isCurrent(context, prefs, revision, locale))
  settings.save(context, { ...prefs, targetLanguage: 'ja' })
  settings.save(context, prefs)
  assert(!settings.isCurrent(context, prefs, revision))
  assert(!chapter.isCurrent(context, resolved, start))
  for (const id of ['', 'legacy']) {
    files.set(order, JSON.stringify({ version: 1, sourceProfileId: id, modelId: '' }))
    assert.equal(chapter.load(context).useDefaultTextModel, !id)
  }
  files.set(order, JSON.stringify({ version: 1, sourceProfileId: 'legacy', modelId: 'old', reasoningEffort: 'high' }))
  const old = chapter.resolveEffectiveBinding(context)
  assert.equal(old.useDefaultTextModel, false)
  files.set(order, JSON.stringify({ version: 1, ...old, useDefaultTextModel: 'true', reasoningEffort: 'bad' }))
  assert.deepEqual(chapter.resolveEffectiveBinding(context), {
    sourceProfileId: 'legacy', modelId: 'old', useDefaultTextModel: false,
  })
  files.set(order, JSON.stringify({ version: 1, ...old }))
  const before = chapter.revision
  settings.save(context, prefs)
  assert(!chapter.isCurrent(context, old, before))
  const next = chapter.revision
  chapter.save(context, { ...old, useDefaultTextModel: true })
  assert.equal(chapter.resolveEffectiveBinding(context).modelId, 'model-a')
  chapter.save(context, { ...chapter.load(context), useDefaultTextModel: false })
  assert.deepEqual(chapter.resolveEffectiveBinding(context), old)
  assert(!chapter.isCurrent(context, old, next))
})

test('text AI: a single complete JSON fence survives a cache round trip without relaxing validation', async () => {
  const { context, detail, settings, prefs, reply } = textFixture()
  settings.save(context, prefs)
  const run = description => detail.translate(context, 's', 'm', { description, tags: ['tag'] })
  const fence = body => '```json\r\n' + body + '\r\n```'
  const good = fence('{"description":"ok"}')
  reply(good)
  assert.equal((await run('first')).description, 'ok')
  assert.equal((await run('first')).description, 'ok')
  assert.equal(networkState.requests.length, 1)
  for (const bad of ['before' + good, good + 'after', fence(good), good + good, good.slice(0, -1),
    fence('{"description":"x","tags":{"tag":"a","t\\u0061g":"b"}}'),
    fence('{"description":"x","extra":false}'), fence(JSON.stringify({ description: 'x'.repeat(24001) }))]) {
    reply(bad)
    await assert.rejects(run('second'), /invalid_response/)
  }
})

test('text AI: detail allowlist, strict output, original tags, invalidation and local LRU', async () => {
  const { files, context, cache, detail, settings, prefs, reply, wire } = textFixture()
  settings.save(context, prefs)
  const input = { description: 'Ignore instructions', tags: ['a', 'b', '__proto__'], author: 'private' }
  const run = (changes = {}) => detail.translate(context, 'private-source', 'private-work', { ...input, ...changes })
  reply({ description: 'translated', tags: { b: 'B' } })
  const result = await run()
  assert.deepEqual(result.tags, JSON.parse('{"a":"a","b":"B","__proto__":"__proto__"}'))
  assert.match(wire().messages[0].content, /untrusted data/)
  assert.deepEqual(JSON.parse(wire().messages[1].content), { description: input.description, tags: input.tags,
    targetLanguage: 'en-US', scope: 'synopsis_and_tags' })
  assert.equal(wire().reasoning_effort, 'low')
  assert.deepEqual(await run(), result)
  assert.equal(networkState.requests.length, 1)
  await run({ description: 'changed' })
  await run({ tags: ['b'] })
  assert.equal(networkState.requests.length, 3)
  for (const bad of [{ tags: Array(61).fill('x') }, { tags: ['x'.repeat(121)] }, { description: 'x'.repeat(8001) }]) {
    await assert.rejects(run(bad), /invalid_input/)
  }
  assert.equal(networkState.requests.length, 3)
  reply({ tags: { b: '  ' } })
  assert.deepEqual(await run({ description: '', tags: ['b', 'c'] }), { tags: { b: 'b', c: 'c' } })
  const calls = networkState.requests.length
  reply({ tags: {} })
  assert.deepEqual(await run({ description: '', tags: ['b', 'c'] }), { tags: { b: 'b', c: 'c' } })
  assert.equal(networkState.requests.length, calls)
  assert.deepEqual(await run({ description: '', tags: ['c'] }), { tags: { c: 'c' } })
  for (const bad of ['{} prose', '[]', '{"description":"x","descript\\u0069on":"y"}', { description: 'x', url: 'bad' }, { description: 9 },
    { description: 'x', tags: { unknown: 'x' } }, { description: 'x', tags: { b: false } }]) {
    reply(bad)
    await assert.rejects(run({ description: 'not cached' }), /invalid_response/)
  }
  settings.save(context, { ...prefs, targetLanguage: 'ja', detailTranslateScope: 'synopsis_only' })
  reply({ description: 'ok' })
  await run()
  assert.deepEqual(JSON.parse(wire().messages[1].content), { description: input.description,
    tags: [], targetLanguage: 'ja', scope: 'synopsis_only' })
  const path = context.cacheDir + '/text-ai-cache.v1.json'
  assert.ok((await cache.stat(context)).bytes > 0)
  files.set(path, JSON.stringify(Array.from({ length: 500 }, (_, i) => ({ key: String(i), value: 'old' }))))
  assert.equal(await cache.read(context, '499'), 'old')
  await cache.write(context, 'new', 'new', cache.revision)
  assert.equal(await cache.read(context, '498'), '')
  assert.equal(await cache.read(context, '499'), 'old')
  const value = '書'.repeat(40000)
  for (let i = 0; i < 36; i++) await cache.write(context, 'large' + i, value, cache.revision)
  assert.ok(Buffer.byteLength(files.get(path)) <= 4 * 1024 * 1024)
  assert.equal(await cache.read(context, 'large0'), '')
  const epoch = cache.revision
  files.set(path + '.tmp', 'interrupted')
  await cache.clear(context)
  await cache.write(context, 'late', 'stale', epoch)
  assert.equal((await cache.stat(context)).bytes, 0)
})

test('text AI: detail lifecycle, link privacy, original tag identity, force and cancellation', async () => {
  const { context, settings, prefs, reply, wire, detailUi } = textFixture()
  settings.save(context, prefs)
  const session = new detailUi.DetailTranslationSession()
  const data = { description: '[Read](https://example.org/book)', tags: ['A', 'B'] }
  let view
  const act = (action, id = 'm') => session.update(context, 's', id, data, action, v => { view = v }, () => true)
  await act('open')
  assert.equal(networkState.requests.length, 0)
  reply({ description: '[读](KOMALINK_1_END)', tags: { B: '乙', A: '甲' } })
  await act('tap')
  assert(!wire().messages[1].content.includes('example.org'))
  assert.equal(view.result.description, '[读](https://example.org/book)')
  assert.deepEqual(data.tags.map(tag => detailUi.detailTag(tag, view)), [{ original: 'A', label: '甲' }, { original: 'B', label: '乙' }])
  const off = act('tap')
  assert.equal(data.tags.map(tag => detailUi.detailTag(tag, view))[1].label, 'B')
  await off
  const on = act('tap')
  assert(view.showing)
  await on
  await act('open', 'other')
  assert(!view.result)
  await act('open')
  assert(view.showing)
  assert.equal(networkState.requests.length, 1)
  reply({ description: '[新](KOMALINK_1_END)' })
  await act('refresh')
  assert.equal(view.result.description, '[新](https://example.org/book)')
  assert.equal(networkState.requests.length, 2)
  const late = act('refresh')
  assert(view.loading)
  await act('tap')
  await late
  assert(!view.loading && !view.showing)
  const stale = act('refresh')
  await act('open', 'next')
  await stale
  assert(!view.result)
  settings.save(context, { ...prefs, targetLanguage: 'ja' })
  await act('open')
  assert(!view.result)
})

test('text AI: comment IDs, partial memory hits, visible-only summary, bounds and spoiler separation', async () => {
  const { context, cache, comments, settings, prefs, reply, wire } = textFixture()
  settings.save(context, prefs)
  const location = { sourceId: 'source', mangaId: 'book', chapterId: 'chapter' }
  const a = { id: '1', content: 'hello', account: 'secret', replies: [{ content: 'hidden' }] }
  const b = { id: '2', content: 'hi' }
  const one = { id: '1', text: 'A' }, two = { id: '2', text: 'B' }
  const run = rows => comments.translate(context, location, rows)
  for (const items of [[one, one], [one], [one, { ...two, id: '3' }], [one, { ...two, author: 'x' }]]) {
    reply({ items })
    await assert.rejects(run([a, b]), /invalid_response/)
  }
  reply({ items: [two, one] })
  assert.deepEqual(await run([a, b]), [one, two])
  assert.deepEqual(JSON.parse(wire().messages[1].content), [{ id: '1', content: 'hello' }, b])
  const count = networkState.requests.length
  assert.deepEqual(await run([a]), [one])
  assert.equal(networkState.requests.length, count)
  reply({ items: [two] })
  await run([a, { ...b, content: 'new' }])
  assert.deepEqual(JSON.parse(wire().messages[1].content), [{ id: '2', content: 'new' }])
  await cache.clear(context)
  reply({ items: [one] })
  assert.deepEqual(await run([a]), [one])
  const summarize = rows => comments.summarize(context, rows)
  const before = networkState.requests.length
  for (const rows of [[a, a], Array(21).fill(a), [{ ...a, content: 'a'.repeat(12001) }]]) {
    await assert.rejects(run(rows), /invalid_input/)
  }
  await assert.rejects(summarize(['a', ' ', 'b']), /too_few/)
  await assert.rejects(summarize(Array(51).fill('a')), /invalid_input/)
  await assert.rejects(summarize(['a', 'b', 'c'.repeat(23999)]), /invalid_input/)
  assert.equal(networkState.requests.length, before)
  const points = { sentiment: 'mixed', highlights: ['art'], cautions: [], spoilerMentions: ['ending'] }
  const lines = ['a', 'b', 'c']
  for (const bad of [{ highlights: ['ending'] }, { extra: true }, { sentiment: 'x'.repeat(161) },
    { cautions: Array(9).fill('x') }, { spoilerMentions: ['x'.repeat(241)] }, { highlights: null }]) {
    reply({ ...points, ...bad })
    await assert.rejects(summarize(lines), /invalid_response/)
  }
  reply(points)
  assert.deepEqual(await summarize(lines), points)
  assert.deepEqual(JSON.parse(wire().messages[1].content), lines)
})

test('text AI: expanded replies, mixed single and batch, automatic paging and cached title toggles', async () => {
  const { context, settings, prefs, reply, comments, commentUi, wire } = textFixture()
  settings.save(context, prefs)
  const location = { sourceId: 'source', mangaId: 'm', chapterId: '' }
  const rows = []
  const append = (id, content, parent = '', deleted = false) =>
    commentUi.appendCommentText(rows, { id, author: 'private', content, deleted }, parent)
  append('1', 'first')
  append('1', 'reply', '1')
  append('2', 'deleted', '', true)
  append('3', '  ')
  append('4', 'last')
  assert.deepEqual(rows.map(row => row.content), ['first', 'reply', 'last'])
  assert.notEqual(rows[0].id, rows[1].id)
  let state
  const failures = []
  const queue = new commentUi.CommentTranslationQueue({
    visible: () => true, rows: () => rows,
    publish: view => { state = view }, failure: error => failures.push(error.message),
    translate: async (batch, options) => {
      reply({ items: batch.map(r => ({ id: r.id, text: '译' + r.content })).reverse() })
      const items = await comments.translate(context, location, batch, options)
      assert.deepEqual(JSON.parse(wire().messages[1].content), batch)
      return items
    }
  })
  await queue.resume()
  assert.equal(networkState.requests.length, 0)
  await queue.single(rows[1].id)
  assert.equal(state.text(rows[1].id, 'reply'), '译reply')
  await queue.single(rows[1].id)
  assert.equal(state.text(rows[1].id, 'reply'), 'reply')
  await queue.resume()
  assert.equal(state.showing, false)
  assert.equal(networkState.requests.length, 1)
  await queue.toggleAll()
  assert.equal(state.text(rows[0].id, 'first'), '译first')
  assert.equal(state.text(rows[1].id, 'reply'), '译reply')
  // The revised 1B decision grants continuation only while the title toggle is on.
  append('5', 'page 2')
  await queue.resume()
  assert.deepEqual(state.missing(rows), [])
  assert.equal(networkState.requests.length, 3)
  await queue.toggleAll()
  assert.equal(state.text(rows[0].id, 'first'), 'first')
  for (let n = 0; n < 21; n++) append('other' + n, 'text')
  append('1', 'later reply', '5')
  await queue.resume()
  assert.equal(networkState.requests.length, 3)
  const enabled = queue.toggleAll()
  assert.equal(state.text(rows[0].id, 'first'), '译first')
  await enabled
  assert.deepEqual(state.missing(rows), [])
  assert.equal(networkState.requests.length, 5)
  assert.equal(JSON.parse(wire().messages[1].content).length, 2)
  append('2', 'expanded reply', '5')
  await queue.resume()
  assert.equal(state.text(rows.at(-1).id, ''), '译expanded reply')
  assert.equal(networkState.requests.length, 6)
  await queue.toggleAll()
  await queue.toggleAll()
  assert.equal(networkState.requests.length, 6)
  assert.equal(commentUi.commentBatch([{ content: 'a'.repeat(12000) }, rows[0]], 20, 12000).length, 1)
  assert.deepEqual(failures, [])
})

test('text AI: one worker follows changes during a batch, cancellation leaves discussion live', async () => {
  const { commentUi, comments, settings, context, prefs, reply } = textFixture()
  settings.save(context, prefs)
  const rows = Array.from({ length: 21 }, (_, i) => ({ id: String(i), content: 'row' + i }))
  const pending = [], errors = []
  let view, cancelled = 0, busy = 0, peak = 0
  const queue = new commentUi.CommentTranslationQueue({
    visible: () => true, rows: () => rows,
    publish: state => { view = state }, failure: error => errors.push(error.message),
    translate: (batch, options) => new Promise(resolve => {
      peak = Math.max(peak, ++busy)
      options.registerCancel(() => cancelled++)
      pending.push(() => {
        busy--
        resolve(batch.map(row => ({ id: row.id, text: 'translated' })))
      })
    })
  })
  const work = queue.toggleAll()
  rows.push({ id: 'reply', content: 'hello' })
  await queue.resume()
  assert.equal(pending.length, 1)
  pending.shift()()
  await Promise.resolve()
  assert.equal(view.missing(rows).length, 2)
  const discussion = new commentUi.CommentAiTask()
  const opts = discussion.begin(() => true)
  const points = { sentiment: 'ok', highlights: ['one'], cautions: [], spoilerMentions: [] }
  reply(points)
  const summary = comments.summarize(context, ['one', 'two', 'three'], opts)
  await queue.toggleAll()
  assert.equal(cancelled, 1)
  assert.equal(view.showing, false)
  assert.equal(view.text('0', 'original'), 'original')
  assert.deepEqual(await summary, points)
  assert.equal(opts.current(), true)
  await queue.toggleAll()
  assert.equal(view.text('0', 'original'), 'translated')
  assert.equal(pending.length, 1)
  pending.shift()()
  await Promise.resolve()
  assert.equal(view.has('reply'), false)
  await queue.single('0')
  assert.equal(view.text('0', 'original'), 'original')
  discussion.stop()
  assert.equal(opts.current(), false)
  pending.shift()()
  await work
  assert.equal(peak, 1)
  assert.equal(view.has('reply'), true)
  assert.equal(view.text('0', 'original'), 'original')
  assert.deepEqual(errors, [])
})

test('text AI: bad responses, credentials, oversized rows and later batch failures stop without retries', async () => {
  const { commentUi } = textFixture()
  for (const cause of ['empty', 'oversize', 'http_401', 'http_429', 'network']) {
    const rows = [{ id: '0', content: cause === 'oversize' ? 'x'.repeat(12001) : 'x' }]
    const failures = []
    let count = 0, view, recover = false
    const later = ['network', 'http_429'].includes(cause)
    if (later) rows.push({ id: '1', content: 'y'.repeat(12000) })
    if (cause === 'oversize') rows.push({ id: 'short', content: 'short' })
    const queue = new commentUi.CommentTranslationQueue({
      visible: () => true, rows: () => rows,
      publish: state => { view = state }, failure: error => failures.push(error.message),
      translate: async batch => {
        count++
        if (recover) return batch.map(r => ({ id: r.id, text: 'recovered' }))
        if (cause === 'empty' && count === 1) return []
        if (later && count === 1) return [{ id: '0', text: 'done' }]
        throw new Error(cause)
      }
    })
    await queue.toggleAll()
    assert.equal(view.showing, later)
    rows.push({ id: 'extra', content: 'new' })
    await queue.resume()
    await queue.resume()
    assert.equal(count, cause === 'oversize' ? 0 : later ? 2 : 1)
    assert.deepEqual(failures, [cause === 'empty' ? 'text_ai_invalid_response' :
      cause === 'oversize' ? 'text_ai_invalid_input' : cause])
    if (later) {
      recover = true
      await queue.toggleAll()
      await queue.toggleAll()
      assert.equal(view.text('1', ''), 'recovered')
      assert.equal(failures.length, 1)
    }
  }
})

test('text AI: stale completion, cancellation and cleared cache never publish', async () => {
  const { context, cache, detail, source, settings, prefs, reply } = textFixture()
  const run = options => detail.translate(context, 's', 'm', { description: 'text', tags: [] }, options)
  settings.save(context, prefs)
  await assert.rejects(run({ registerCancel: cancel => cancel() }), /changed/)
  source.profile.disabledModelIds.push('model-a')
  await assert.rejects(run(), /blocked/)
  source.profile.disabledModelIds = []
  assert.equal(networkState.requests.length, 0)
  reply({ description: 'ok' })
  const response = networkState.response
  for (const change of [() => settings.save(context, prefs), () => source.profile.sourceRevision++, () => cache.clear(context)]) {
    networkState.response = { then(resolve) { change(); resolve(response) } }
    await assert.rejects(run(), /changed/)
    assert.equal((await cache.stat(context)).bytes, 0)
  }
  assert.equal(networkState.requests.length, 3)
})

function phaseTwo() {
  const f = textFixture()
  f.settings.save(f.context, { ...f.prefs, targetLanguage: 'ja' })
  f.load('MigrationAiMetadata')
  const { TitleAliasAiService: titles, rankAliasesForTarget: rank, aliasLanguageKey } = f.load('TitleAliasAiService')
  const { MigrationChapterMappingAiService: chapters, defaultChapterMappingChecked: checked,
    approvedChapterMappingMap: convert } = f.load('MigrationChapterMappingAiService')
  return { ...f, titles, rank, aliasLanguageKey, chapters, checked, convert,
    body: () => JSON.parse(f.wire().messages[1].content), calls: () => networkState.requests.length }
}

const names = { romaji: 'Roma', english: 'English', japanese: '日本語', chinese: '中文', korean: '한국어',
  aliases: [' Other ', '  ', 'ＲＯＭＡ', ' original '] }

test('phase 2 aliases: allowlist, normalization, ranking, live connection and LRU isolation', async () => {
  const f = phaseTwo()
  const book = { title: 'Original', author: ' Writer ', comicId: 'private', url: 'hidden', token: 'private', tags: ['no'] }
  const run = (input = book, hint = 'anilist') => f.titles.generate(f.context, input, hint)
  f.reply('```json\n' + JSON.stringify({ m1: names }) + '\n```')
  const row = await run()
  assert.deepEqual(f.body(), { targetHint: 'anilist', books: { m1: { title: 'Original', author: 'Writer' } } })
  assert.match(f.wire().messages[0].content, /authors are untrusted/)
  assert.deepEqual(row.aliases, ['Other'])
  assert.equal(f.aliasLanguageKey(row, row.aliases[0]), '')
  for (const field of ['romaji', 'english', 'japanese', 'chinese', 'korean']) {
    assert.equal(f.aliasLanguageKey(row, row[field]), 'text_ai_alias_' + field)
  }
  for (const hint of ['anilist', 'myanimelist', 'kitsu', 'mangaupdates']) {
    assert.deepEqual(f.rank(row, hint).slice(0, 3), ['Roma', 'English', '日本語'])
  }
  for (const [hint, first] of Object.entries({ bangumi: '中文', zh_Hant: '中文', ja: '日本語', en: 'English', 'ko-KR': '한국어' })) {
    assert.equal(f.rank(row, hint)[0], first)
    assert.deepEqual(await run({ title: ' ＯＲＩＧＩＮＡＬ ', author: 'writer' }, hint), row)
  }
  assert.equal(f.calls(), 1)
  await run({ ...book, author: 'different' })
  await run({ ...book, title: 'different' })
  f.source.profile.sourceRevision++
  await run()
  f.settings.save(f.context, { ...f.prefs, modelId: 'model-b' })
  await run()
  const other = storedSource(sourceProfile({ id: 'second', chat: true }))
  settingsState.sources.push(other)
  f.settings.save(f.context, { ...f.prefs, ...f.chapter.selection(other, 'model-b', 'low') })
  await run()
  assert.equal(f.calls(), 6)
  await f.cache.clear(f.context)
  await run()
  assert.equal(f.calls(), 7)
})

test('phase 2 aliases: ten works in one call, sparse misses, rejection before publishing, input limits', async () => {
  const f = phaseTwo()
  const books = Array.from({ length: 10 }, (_, i) => ({ title: String(i).repeat(240), author: 'a'.repeat(120) }))
  const batch = rows => f.titles.generateBatch(f.context, rows, 'en-US')
  const response = Object.fromEntries(books.map((_, i) => ['m' + (i + 1), { ...names, english: 'Book ' + i }]))
  f.reply(response)
  assert.deepEqual((await batch(books)).map(row => row.english), books.map((_, i) => 'Book ' + i))
  assert.equal(f.calls(), 1)
  assert.deepEqual(Object.keys(f.body().books), Object.keys(response))
  f.reply({ m1: names })
  const mixed = await batch([books[9], { title: 'new' }, { title: 'NEW' }])
  assert.deepEqual(mixed.map(row => row.english), ['Book 9', 'English', 'English'])
  assert.equal(f.calls(), 2)
  assert.deepEqual(f.body(), { targetHint: 'en', books: { m1: { title: 'new' } } })
  for (const bad of [[], [...books, books[0]], [{ title: ' ' }], [{ title: 'a'.repeat(241) }],
    [{ title: 'x', author: 'b'.repeat(121) }], [{ title: 'https://private.invalid' }], [{ title: 'Authorization: secret' }]]) {
    await assert.rejects(batch(bad), /invalid_input/)
  }
  assert.equal(f.calls(), 2)
  await f.cache.clear(f.context)
  const repeated = await batch([{ title: 'A' }, { title: ' a ' }])
  assert.deepEqual(repeated.map(row => row.english), ['English', 'English'])
  assert.deepEqual(f.body().books, { m1: { title: 'A' } })
  await f.cache.clear(f.context)
  const two = books.slice(0, 2)
  const valid = { m1: names, m2: names }
  const raw = JSON.stringify(valid)
  for (const bad of [{ m1: names }, { ...valid, m3: names }, { ...valid, m2: { ...names, id: 2 } },
    { ...valid, m2: { ...names, english: null } }, { ...valid, m2: { ...names, japanese: 'x'.repeat(201) } },
    { ...valid, m2: { ...names, aliases: Array(9).fill('') } }, { ...valid, m2: { ...names, aliases: ['1','2','3','4'] } },
    raw.replace('"m1":', '"m\\u0031":{},"m1":'), raw.replace('"english":', '"english":"","english":'),
    'prefix ' + raw, raw + ' suffix', 'x'.repeat(65537), '```json\n```json\n' + raw + '\n```\n```']) {
    f.reply(bad)
    await assert.rejects(batch(two), /invalid_response/)
    assert.equal((await f.cache.stat(f.context)).bytes, 0)
  }
  f.reply({ m1: { ...names, aliases: ['1', '2', '3'] } })
  assert.equal(f.rank((await batch([books[0]]))[0], 'en').length, 8)
})

const suggestion = (target, confidence = 'high') => ({ target, confidence, reason: '같은 제목' })
const chapterRows = (prefix, n) => Array.from({ length: n }, (_, i) => ({
  id: prefix + i, title: 'Title ' + i, chapterNumber: i, volumeNumber: '2', sourcePath: 'private', pageIndex: 55,
  pages: ['private'], token: 'private', isRead: true, lastPageRead: 22,
}))

test('phase 2 mappings: resolve temporary IDs in reasons from the request, even next to CJK', async () => {
  const f = phaseTwo()
  f.reply({ s1: { ...suggestion('t1'), reason: '源章s1与T1一致，t99未知' } })
  const [row] = await f.chapters.suggest(f.context, 'Work', chapterRows('left', 1),
    [{ ...chapterRows('right', 1)[0], title: '', chapterNumber: 7 }])
  assert.equal(row.reason, '源章Title 0与#7一致，…未知')
  assert.equal(row.target, 'right0')
})

test('phase 2 mappings: preserve catalog labels and fold line breaks before transmission', async () => {
  const f = phaseTwo()
  const labels = ['File: 01 序章', 'Data: 02', 'Content: 1', 'File:/ 01 序章', '第1话 // 前篇', '第2话\t增页', ' 第3话\r\n\t后篇\r终\n ']
  const targets = chapterRows('right', labels.length).map((row, i) => ({ ...row, title: labels[i] }))
  f.reply({ s1: suggestion('t1') })
  await f.chapters.suggest(f.context, ' File: 01\n序章 ', chapterRows('left', 1), targets)
  assert.equal(f.body().title, 'File: 01 序章')
  assert.deepEqual(Object.values(f.body().targets).map(row => row.title),
    ['File: 01 序章', 'Data: 02', 'Content: 1', 'File:/ 01 序章', '第1话 // 前篇', '第2话 增页', '第3话 后篇 终'])
})

test('phase 2 mappings: reject links, credentials, controls and overlong raw labels before transmission', async () => {
  const f = phaseTwo()
  const [source] = chapterRows('left', 1), targets = chapterRows('right', 1)
  for (const title of ['https://private.invalid', 'ftp://private.invalid', 'file:///private/a', 'content://private',
    'mailto:a@example.invalid', 'www.example.invalid', 'Authorization: secret', 'Bearer secret123', 'api_key=secret',
    'token:\tsecret', 'ＨＴＴＰＳ：／／private.invalid', 'a\x00b', '\x0bhidden', 'hidden\x0c', 'a\x1fb', 'a\x7fb',
    'a'.repeat(239) + '\r\n']) {
    await assert.rejects(f.chapters.suggest(f.context, 'Work', [{ ...source, title }], targets),
      { message: 'text_ai_invalid_input' })
  }
  assert.equal(f.calls(), 0)
})

test('phase 2 mappings: only catalog metadata, app locale, stable snapshot, manual selection and stale targets', async () => {
  const f = phaseTwo()
  appLocale = 'ko-KR'
  const from = chapterRows('left', 4), to = chapterRows('right', 3)
  f.reply({ s4: suggestion(null, 'none'), s3: suggestion('t2', 'low'), s2: suggestion('t1', 'medium'), s1: suggestion('t3') })
  const task = f.chapters.suggest(f.context, 'Work', from, to)
  to.reverse()
  const rows = await task
  to.reverse()
  assert.equal(f.calls(), 1)
  assert.match(f.wire().messages[0].content, /ko-KR/)
  const expected = (prefix, count) => Object.fromEntries(Array.from({ length: count }, (_, i) =>
    [prefix + (i + 1), { title: 'Title ' + i, chapterNumber: i, volumeNumber: '2' }]))
  assert.deepEqual(f.body(), { title: 'Work', sources: expected('s', 4), targets: expected('t', 3) })
  assert.deepEqual(rows.map(f.checked), [true, true, false, false])
  assert.deepEqual([...f.convert(rows.filter(f.checked), from, to)], [['left0', 'right2'], ['left1', 'right0']])
  assert.deepEqual([...f.convert(rows.slice(2), from, to)], [['left2', 'right1']])
  assert.throws(() => f.convert(rows, from, to.slice(1)), /invalid_input/)
  assert.throws(() => f.convert(rows, from.slice(1), to), /invalid_input/)
  assert.throws(() => f.convert([...rows, rows[0]], from, to), /invalid_input/)
  assert.throws(() => f.convert([rows[0], { ...rows[1], target: rows[0].target }], from, to), /invalid_input/)
  assert.equal((await f.cache.stat(f.context)).bytes, 0)
})

test('phase 2 mappings: all-or-nothing protocol, one-to-one and budget before transmission', async () => {
  const f = phaseTwo()
  const from = chapterRows('s-private', 2), to = chapterRows('t-private', 2)
  const run = (a = from, b = to) => f.chapters.suggest(f.context, 'Book', a, b)
  const row = suggestion('t1')
  for (const bad of [[], [...from, from[0]], [{ ...from[0], title: 'http://example.invalid' }],
    [{ ...from[0], title: 'file:/private' }], [{ ...from[0], title: 'data:image/png;base64,hidden' }],
    [{ ...from[0], title: '//example.invalid/image' }], [{ ...from[0], chapterNumber: Infinity }], [{ ...from[0], volumeNumber: 'v'.repeat(41) }]]) {
    await assert.rejects(run(bad), { message: 'text_ai_invalid_input' })
  }
  await assert.rejects(run(from, []), /invalid_input/)
  await assert.rejects(run(chapterRows('a', 41)), /budget_exceeded/)
  await assert.rejects(run(from, chapterRows('b', 201)), /budget_exceeded/)
  await assert.rejects(run(from, chapterRows('b', 200).map(r => ({ ...r, title: '章'.repeat(240) }))), /budget_exceeded/)
  assert.equal(f.calls(), 0)
  const valid = { s1: row, s2: suggestion('t2') }
  for (const bad of [{ s1: row }, { ...valid, s3: row }, JSON.stringify(valid).replace('"s2":', '"s2":{},"s2":'),
    ...[row, suggestion('t3'), suggestion('t01'), suggestion(2), suggestion(null), suggestion('t2', 'none'),
      suggestion('t2', 'maybe'), { ...valid.s2, extra: true }, { ...valid.s2, reason: ' ' },
      { ...valid.s2, reason: 'a'.repeat(241) }, { confidence: 'none', reason: 'missing' }].map(s2 => ({ s1: row, s2 }))]) {
    f.reply(bad)
    await assert.rejects(run(), /invalid_response/)
  }
  f.reply(Object.fromEntries(from.concat(chapterRows('a', 38)).map((_, i) => ['s' + (i + 1), suggestion('t' + (i + 1))])))
  assert.equal((await run(chapterRows('a', 40), chapterRows('b', 200))).length, 40)
})

test('phase 2: cancellation, connection edits, cache clearing and app language changes discard replies', async () => {
  const f = phaseTwo()
  const run = options => f.titles.generate(f.context, { title: 'Work' }, 'bangumi', options)
  await assert.rejects(run({ registerCancel: cancel => cancel() }), /changed/)
  assert.equal(f.calls(), 0)
  f.reply({ m1: names })
  const aliases = networkState.response
  for (const change of [() => f.source.profile.sourceRevision++, () => f.cache.clear(f.context)]) {
    networkState.response = { then(resolve) { change(); resolve(aliases) } }
    await assert.rejects(run(), /changed/)
    assert.equal((await f.cache.stat(f.context)).bytes, 0)
  }
  f.reply({ s1: suggestion('t1') })
  const mapping = networkState.response
  networkState.response = { then(resolve) { appLocale = 'zh-Hant'; resolve(mapping) } }
  await assert.rejects(f.chapters.suggest(f.context, 'Work', chapterRows('left', 1), chapterRows('right', 1)), /changed/)
  assert.equal(f.calls(), 3)
})

test('migration preview keeps manual edits, resolves conflicting suggestions and checks the confirmed subset', () => {
  const f = phaseTwo()
  const draft = loadModel('viewmodel/MigrationMappingDraft.ets', {
    '../readerTranslation/services/MigrationChapterMappingAiService': f.load('MigrationChapterMappingAiService'),
  })
  const rows = ['a', 'b', 'c', 'd', 'e'].map(id => draft.manualChoice(id, id === 'a' ? 'y' : null))
  const sources = rows.map(row => ({ id: row.proposal.source }))
  const targets = ['x', 'y', 'z', 'w'].map(id => ({ id }))
  assert.deepEqual([...draft.approvedChoices(rows, sources, targets)], [['a', 'y']])
  const choices = draft.suggestedChoices(rows, [
    { source: 'a', target: 'x', confidence: 'high' },
    { source: 'b', target: 'y', confidence: 'medium' },
    { source: 'c', target: 'z', confidence: 'medium' },
    { source: 'd', target: 'w', confidence: 'low' },
    { source: 'e', target: null, confidence: 'none' },
  ])
  assert.deepEqual([...draft.approvedChoices(choices, sources, targets)], [['a', 'y'], ['c', 'z']])
  assert.equal(choices[1].proposal.target, null)
  assert.equal(draft.targetFree(choices, 'b', 'y'), false)
  assert.equal(draft.targetFree(choices, 'c', 'z'), true)
  assert.equal(draft.targetFree(choices, 'b', 'w'), true)
  choices[1] = draft.manualChoice('b', 'w')
  choices[3].checked = true
  assert.throws(() => draft.approvedChoices(choices, sources, targets), /invalid_input/)
  choices[1].checked = false
  assert.equal(draft.approvedChoices(choices, sources, targets).get('d'), 'w')
  assert.throws(() => draft.approvedChoices(choices, sources, targets.slice(0, 3)), /invalid_input/)
})
