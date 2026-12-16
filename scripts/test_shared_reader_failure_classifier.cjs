const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const ts = require(process.env.KOMA_TYPESCRIPT_PATH ||
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')

const root = path.resolve(__dirname, '../entry/src/main/ets')
const failureSource = fs.readFileSync(path.join(root, 'readerLab/KomaReaderFailure.ets'), 'utf8')
const output = ts.transpileModule(failureSource, { compilerOptions: {
  target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS,
} }).outputText
const strings = {
  get: key => key === 'reader_page_load_failed' ? 'Koma page failed' : key,
  format: (_key, text, status) => `${text} HTTP ${status}`,
}
const errorExports = {}
new Function('exports', 'require', ts.transpileModule(
  fs.readFileSync(path.join(root, 'model/SourceRuntimeError.ets'), 'utf8'), { compilerOptions: {
    target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS,
  } }).outputText)(errorExports, () => ({ AppStrings: strings }))
const { globals: remote } = require('./remote_server_fixture.cjs')
const exported = {}
const logEvents = []
const redactorExports = {}
new Function('exports', ts.transpileModule(fs.readFileSync(path.join(root, 'diagnostics/DiagnosticsRedactor.ets'), 'utf8'), {
  compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
}).outputText)(redactorExports)
const redactor = redactorExports.DiagnosticsRedactor
new Function('exports', 'require', output)(exported, function (name) {
  if (name === '../diagnostics/DiagnosticLogger') return { DiagnosticLogger: { warn: (...args) => logEvents.push(args), errorSummary: error => redactor.errorSummary(error) } }
  if (name === '../i18n/AppStrings') return { AppStrings: strings }
  if (name === '../model/SourceRuntimeError') return errorExports
  if (name === '../remote/PrivateLibraryRequest' || name === '../model/PrivateLibraryFeedback') return remote
  if (name === '@reader-kit/core') return { ReaderAssetFailure: class {
    constructor(code, title, hint) { Object.assign(this, { code: code, title: title || '', hint: hint || '' }) }
  } }
  throw new Error('Unexpected import: ' + name)
})
const KomaReaderFailure = exported.KomaReaderFailure
for (const [kind, code, expected] of [
  ['http', 401, 'HTTP 401 · server_hint_credentials'],
  ['network', 2300006, 'server_hint_dns (2300006)'],
  ['response', 0, 'server_hint_response'],
]) {
  assert.equal(KomaReaderFailure.catalogMessage(new remote.PrivateLibraryRequestError(kind, code)), expected)
}
const failure = KomaReaderFailure.from(new Error('missing_chapter_page'))
assert.equal(failure.code, 'pageUnavailable')
assert.equal(failure.title, 'Koma page failed')
assert.deepEqual(logEvents[0].slice(0, 2), ['reader', 'page_unavailable'])
assert.match(logEvents[0][2], /reason=missing_chapter_page/)
KomaReaderFailure.from(new Error('https://private.example/secret-title?token=secret'))
assert.equal(JSON.stringify(logEvents).includes('secret'), false)
const incompatible = new errorExports.SourceRuntimeError({ ok: false, error: { code: 'host_feature_required' } })
assert.equal(KomaReaderFailure.from(incompatible).title, 'source_failure_host_feature_required')
assert.equal(KomaReaderFailure.catalogMessage(KomaReaderFailure.sourceError('unsupported', incompatible.diagnostic)),
  'source_failure_host_feature_required')
const timedOut = new errorExports.SourceRuntimeError({ ok: false, reasonCode: 'timeout', error: { code: 'host_feature_required' } })
assert.equal(KomaReaderFailure.from(timedOut).title, 'source_failure_timeout')
const denied = new errorExports.SourceRuntimeError({ ok: false, error: { code: 'host_feature_required', status: 403 } })
assert.equal(denied.diagnostic.kind, 'access')
const malformed = new errorExports.SourceRuntimeError({ ok: false, reasonCode: 'parse_error', error: { code: 'host_feature_required' } })
assert.equal(malformed.diagnostic.kind, 'parse')
const unsupported = new errorExports.SourceRuntimeError({ ok: false, error: { code: 'unsupported' } })
assert.equal(KomaReaderFailure.from(unsupported).title, 'source_failure_unsupported')

const compile = source => ts.transpileModule(source, { compilerOptions: {
  target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS,
} }).outputText

require('node:test')('declared image HTTP errors reach the reader; raw 402, ticket rejection and throttling stay distinct', async () => {
  const source = fs.readFileSync(path.join(root, 'model/ReaderPageSourceAdapter.ets'), 'utf8')
  const ast = ts.createSourceFile('adapter.ts', source, ts.ScriptTarget.Latest, true)
  const names = new Set(['SourceImageResponseErrors', 'parseSourceImageResponseErrors', 'sourceImageResponseError',
    'SourceImageRequestDescriptor', 'parseSourceImageRequestHeaders', 'parseSourceImageRequestDescriptor',
    'downloadReaderRemoteBytes', 'READER_IMAGE_READ_TIMEOUT_MS', 'LARGE_READER_IMAGE_READ_TIMEOUT_MS',
    'READER_IMAGE_CONNECT_TIMEOUT_MS', 'COVER_IMAGE_CONNECT_TIMEOUT_MS', 'COVER_IMAGE_READ_TIMEOUT_MS',
    'NETWORKKIT_DEFAULT_BUFFER_BYTES', 'READER_PAGE_IMAGE_BUFFER_BYTES', 'readerImageDiagnosticTarget',
    'readerImageHeaderNames', 'readerImageTicketBytes'])
  const selected = ast.statements.filter(node => names.has(node.name?.getText(ast)) ||
    ts.isVariableStatement(node) && node.declarationList.declarations.some(d => names.has(d.name.getText(ast))))
  let status = 402
  let requests = 0
  let packageManifestUnavailable = false
  const http = { RequestMethod: { GET: 'GET' }, HttpDataType: { ARRAY_BUFFER: 1 }, createHttp: () => ({
    on() {}, destroy() {},
    request: async (_url, options) => {
      requests++
      assert.equal(options.usingCache, false)
      return { responseCode: status, result: new ArrayBuffer(0) }
    },
  }) }
  const policy = {}
  new Function('exports', 'require', compile(fs.readFileSync(path.join(root, 'sourceRuntime/SourceWebsitePolicy.ets'), 'utf8')))
    (policy, () => ({ url: { URL } }))
  const { parse, download } = new Function('sourceImageFallbackUrl', 'SourceRuntimeError', 'http', 'waitForSourceRequestSlot',
    'httpHeadersForReaderRequest', 'DiagnosticLogger', 'appSourceRuntimeRegistry', 'url', compile(selected.map(s => s.getText(ast)).join('\n')) +
    '\nreturn { parse: parseSourceImageRequestDescriptor, download: downloadReaderRemoteBytes };')(
    policy.sourceImageFallbackUrl, errorExports.SourceRuntimeError, http, async () => {}, headers => headers,
    { begin: () => ({ info() {}, warn() {}, finish() {} }), warn() {} },
    { lookup: () => ({entry:{packageManifestUnavailable}}) }, {URL})
  const data = { url: 'https://images.example/1.jpg', responseErrors: {
    402: 'image_quota_exhausted', 403: 'unrecognized', 429: 'rate_limited',
  } }
  const descriptor = parse(JSON.stringify({ data }))
  const load = (chapter = true, rules = descriptor.responseErrors) =>
    download(descriptor.url, undefined, 'test.source', undefined, chapter, rules)
  for (let attempt = 0; attempt < 2; attempt++) {
    await assert.rejects(load(), error => {
      assert.equal(error.diagnostic.kind, 'image_quota_exhausted')
      assert.equal(error.diagnostic.status, 402)
      assert.equal(KomaReaderFailure.from(error).title, 'source_failure_image_quota_exhausted')
      assert.equal(KomaReaderFailure.from(error).hint, 'source_failure_image_quota_hint')
      return true
    })
  }
  assert.equal(requests, 2)
  await assert.rejects(load(false), /reader_remote_image_http_402/)
  await assert.rejects(load(true, {}), /reader_remote_image_http_402/)
  status = 403
  await assert.rejects(load(), /reader_remote_image_http_403/)
  status = 429
  await assert.rejects(load(), error => error.diagnostic.kind === 'rate_limit')
  const before = requests
  packageManifestUnavailable = true
  await assert.rejects(load(), error => error.diagnostic.kind === 'manifest_unavailable')
  assert.equal(requests, before)
})

// Execute the actual adapter handoff; source-shape/constructor-arity checks do
// not establish this contract and became stale with the adopted provider chain.
const imageCache = {}
new Function('exports', 'require', compile(fs.readFileSync(path.join(root, 'model/RemoteImageCacheStore.ets'), 'utf8')))
  (imageCache, () => ({}))
const adapterExports = {}
new Function('exports','require',compile(fs.readFileSync(path.join(root,'readerLab/KomaReaderLabAdapter.ets'),'utf8')))
  (adapterExports, name => name === '../model/RemoteImageCacheStore' ? imageCache :
    name === './KomaReaderFailure' ? { KomaReaderFailure } : {})
const routed = adapterExports.KomaReaderLabAdapter.prototype.classify.call({},new Error('missing_chapter_page'))
assert.equal(routed.code,'pageUnavailable')
assert.equal(routed.title,'Koma page failed')
async function sourcePageFailureChain() {
  let response, settings = {}, requestGate = null, requested = 0
  const settingsIdentity = {}
  const crypto = require('node:crypto')
  const sha = {}
  new Function('exports','require',compile(fs.readFileSync(path.join(root,'Sha256.ets'),'utf8')))(sha, () => ({ cryptoFramework: { createMd() { const hash = crypto.createHash('sha256'); return {
        updateSync({data}) { hash.update(data) }, digestSync() { return {data: new Uint8Array(hash.digest())} },
      } } } }))
  new Function('exports', 'require', compile(fs.readFileSync(path.join(root,
    'sourceRuntime/SourceSettingsIdentity.ets'), 'utf8')))(settingsIdentity, name => name === '@kit.ArkTS'
      ? { util: { TextEncoder: class { encodeInto(value) { return new TextEncoder().encode(value) } } } } : sha)
  const models = {}
  new Function('exports','require',compile(fs.readFileSync(path.join(root,'model/ComicModels.ets'),'utf8')))(models,()=>({}))
  const hostFeatures = {}, requestPolicy = {}
  new Function('exports','require',compile(fs.readFileSync(path.join(root,'sourceRuntime/SourceHostFeatures.ets'),'utf8')))
    (hostFeatures, name => name === '@kit.BasicServicesKit' ? { deviceInfo: { sdkApiVersion: 23 } } :
      { COPY_MANGA_API_MIN_SDK: 26, COPY_MANGA_API_FEATURE: 'source_http_copymanga_api_v1' })
  new Function('exports','require',compile(fs.readFileSync(path.join(root,'sourceRuntime/SourceRequestPolicy.ets'),'utf8')))
    (requestPolicy,()=>({url:{URL}}))
  const sourceEntry = { sourceId:'test.source', manifestVersion:'1.0.0', wasmPath:'/packages/test/source.wasm',
    wasmBytes:new Uint8Array(1) }
  const registry = { lookup: () => ({ ok:true, entry:sourceEntry }) }
  const planIdentity = sourceEntry.manifestVersion + '|' + sourceEntry.wasmPath
  const emptyPlan = settingsIdentity.sourcePagePlanFingerprint({},planIdentity)
  const hydratedExports = {}
  new Function('exports', 'require', compile(fs.readFileSync(
    path.join(root, 'model/SourceChapterPageHydrator.ets'), 'utf8')))(hydratedExports, name => {
    if (name === './SourceRuntimeError') return errorExports
    if (name === '../sourceRuntime/SourceRuntimeWorkerClient') return {
      executeSourceRequestInWorker: async () => { requested++; if (requestGate) await requestGate; return JSON.stringify(response) },
    }
    if (name === '../sourceRuntime/SourceRuntimeRunner') return { diagnoseSourceOperation: (_request, execute) => execute() }
    if (name === '../sourceRuntime/SourceWebSessionStore') return { sourceHttpIdentityJson: () => '{}' }
    if (name === '../sourceRuntime/SourceSettingsStore') return { appSourceSettingsStore: { loadForSource: () => JSON.parse(JSON.stringify(settings)) } }
    if (name === '../sourceRuntime/SourceSettingsIdentity') return settingsIdentity
    if (name === '../sourceRuntime/SourceHostFeatures') return hostFeatures
    if (name === '../sourceRuntime/SourceRequestPolicy') return requestPolicy
    if (name === './ComicModels') return models
    if (name === '../sourceRuntime/SourceRuntimeRegistry') return { sourceRuntimeEntryEnabled: () => true }
    if (name === '../sourceRuntime/SourceRuntimeAppRegistry') return { appSourceRuntimeRegistry: registry }
    if (name === '../diagnostics/DiagnosticLogger') return { DiagnosticLogger: { warn: () => {} } }
    if (name === './SourceTextNormalizer') return { normalizeSourceImageUrl: value => value }
    return {}
  })
  const request = { comicId: 'work', sourceId: 'test.source', chapterId: 'chapter' }
  for (const [code, status, expected] of [
    ['network_error', 0, 'source_failure_network'], ['timeout', 0, 'source_failure_timeout'],
    ['permission_denied', 403, 'source_failure_access'], ['challenge_required', 403, 'source_failure_challenge'],
    ['auth_required', 0, 'source_failure_auth'], ['permission_denied', 401, 'source_failure_auth'],
    ['paid_chapter', 0, 'source_failure_paid_chapter'], ['chapter_locked', 0, 'source_failure_chapter_locked'],
    ['chapter_unavailable', 0, 'source_failure_chapter_unavailable'], ['paid_chapter', 403, 'source_failure_access'],
    ['server_error', 503, 'source_failure_server'], ['client_error', 0, 'Koma page failed'],
    ['PRIVATE_TOKEN', 0, 'Koma page failed'],
  ]) {
    response = { ok: false, reasonCode: code, error: { code, status,
      message: 'https://private.example/PRIVATE_TOKEN?cookie=PRIVATE_TOKEN' } }
    const resolution = await hydratedExports.resolveSourceChapterPages(registry, request)
    assert.equal(resolution.reasonCode, 'source_pages_failed') // download/lookup contract stays unchanged
    const error = KomaReaderFailure.sourceError(resolution.sourceFailureReason, resolution.sourceFailure)
    const title = KomaReaderFailure.catalogMessage(error)
    assert.ok(title.startsWith(expected), title)
    assert.equal(title.includes('HTTP'), status > 0)
    assert.equal(JSON.stringify(resolution).includes('PRIVATE_TOKEN'), false)
    assert.equal(KomaReaderFailure.from(error).title, title)
  }
  response = { ok: false, reasonCode: 'unsupported', error: { code: 'unsupported' } }
  const unsupported = await hydratedExports.resolveSourceChapterPages(registry, request)
  assert.equal(KomaReaderFailure.catalogMessage(KomaReaderFailure.sourceError(
    unsupported.sourceFailureReason, unsupported.sourceFailure)), 'reader_source_chapter_unsupported')
  response = { ok: true, data: { pages: [{ id: 'p1', url: 'https://public.example/p1.jpg' }] } }
  const ready = await hydratedExports.resolveSourceChapterPages(registry, request)
  assert.equal(ready.pages.length, 1)
  assert.equal(ready.sourceFailure, undefined)
  assert.equal(JSON.stringify(logEvents).includes('PRIVATE_TOKEN'), false)

  // Exercise the real book hydrator: failure does not write pages or replace the stored book.
  let writes = 0
  response = { ok: false, error: { code: 'network_error' } }
  const comic = { id: 'work', sourceRuntimeId: 'test.source', sourcePath: 'https://public.example/work',
    chapters: [{ id: 'chapter', pages: [] }] }
  const hydrator = new hydratedExports.SourceChapterPageHydrator({
    getComic: () => comic, upsertComic: () => { writes++ },
  }, registry)
  const failed = await hydrator.ensureChapterPages('work', 'test.source', 'chapter')
  assert.equal(failed.hydrated, false)
  assert.equal(failed.sourceFailure.kind, 'network')
  assert.equal(writes, 0)

  // Preserve the settings regression and use the package-bound plan introduced
  // by 30741ae3 after Komiic retained stale CDN URLs on a source update.
  let book = { id: 'work', createdAt: 1, sourceRuntimeId: 'test.source', sourcePath: 'https://public.example/work',
    chapters: [{ id: 'chapter', createdAt: 1, sourcePath: 'chapter', pages: [{id:'p1',uri:'https://public.example/source/1.png'}],
      pageCount:1, sourceSettingsFingerprint:emptyPlan }] }
  const bookHydrator = new hydratedExports.SourceChapterPageHydrator({ getComic: () => book,
    upsertComic: next => { writes++; book=next } }, registry)
  let calls = requested
  assert.equal((await bookHydrator.ensureChapterPages('work','test.source','chapter')).hydrated,true)
  assert.equal(requested,calls,'An unchanged source installation and settings must keep existing pages cache-first')
  settings={'dataSaver_zh-hans':true,thumbnailQuality_zh:'512'}
  response={ok:true,data:{pages:[{id:'p1',url:'https://public.example/low/1.jpg'}]}}
  assert.equal((await bookHydrator.ensureChapterPages('work','test.source','chapter')).hydrated,true)
  assert.equal(requested,++calls);assert.equal(book.chapters[0].pages[0].uri,'https://public.example/low/1.jpg')
  assert.equal(book.chapters[0].sourceSettingsFingerprint,settingsIdentity.sourcePagePlanFingerprint(settings,planIdentity))
  assert.equal(book.chapters[0].id,'chapter');assert.equal(book.chapters[0].createdAt,1)
  settings={thumbnailQuality_zh:'512','dataSaver_zh-hans':true}
  await bookHydrator.ensureChapterPages('work','test.source','chapter')
  assert.equal(requested,calls,'Equivalent key ordering must reuse the same prepared plan')
  settings={'dataSaver_zh-hans':false}
  response={ok:false,error:{code:'network_error'}}
  const kept=JSON.stringify(book),oldWrites=writes
  assert.equal((await bookHydrator.ensureChapterPages('work','test.source','chapter')).hydrated,false)
  assert.equal(JSON.stringify(book),kept);assert.equal(writes,oldWrites)
  settings={}
  response={ok:true,data:{pages:[{id:'p1',url:'https://public.example/source/1.png'}]}}
  await bookHydrator.ensureChapterPages('work','test.source','chapter')
  assert.equal(book.chapters[0].sourceSettingsFingerprint,emptyPlan)
  assert.equal(book.chapters[0].pages[0].uri,'https://public.example/source/1.png')
  let release
  requestGate=new Promise(resolve=>{release=resolve})
  const pending=bookHydrator.ensureChapterPages('work','test.source','chapter',true)
  await Promise.resolve();settings={'dataSaver_zh-hans':true};release()
  assert.equal((await pending).hydrated,false)
  assert.equal(book.chapters[0].sourceSettingsFingerprint,emptyPlan,'A late response cannot claim newly changed settings')
  console.log('PASS Changed source settings renew only their chapter plan; warm plans, failure and old-response retention remain correct')
  console.log('PASS Koma page resolution preserves safe network/HTTP causes, unsupported copy, success, and library retention')
}
sourcePageFailureChain().catch(error => { console.error(error); process.exitCode = 1 })

async function sourceLoginHandoff() {
  const core = require('../third_party/reader-kit/tests/load-core.cjs')('ReaderSession')
  const entry = { sourceId: 'synthetic-source', enabled: true, authentication: { kind: 'credentials' } }
  const exports = {}
  new Function('exports', 'require', compile(fs.readFileSync(path.join(root, 'readerLab/KomaReaderLabAdapter.ets'), 'utf8')))(exports, name => {
    if (name === '@reader-kit/core') return core
    if (name === '../model/RemoteImageCacheStore') return imageCache
    if (name === '../model/SourceRuntimeError') return errorExports
    if (name === '../sourceRuntime/SourceRuntimeAppRegistry') return { appSourceRuntimeRegistry: { lookup: () => ({ entry }) } }
    if (name === '../i18n/AppStrings') return { AppStrings: strings }
    return {}
  })
  const adapter = Object.create(exports.KomaReaderLabAdapter.prototype)
  const key = new core.ReaderUnitKey('host', 'work', 'chapter'), page = new core.ReaderPage(key, 'p', 0)
  const cancellation = new core.ReaderCancellation(); let actions = 0, blocked = true
  Object.assign(adapter, { closed: false, configs: new Map([[adapter.unitId(key), { sourceRuntimeId: entry.sourceId }]]),
    library: { getComic: () => undefined }, catalogHost: null,
    onAuthenticationRequested: async (sourceId, unit, current) => {
      assert.equal(sourceId, entry.sourceId); assert(unit.equals(key)); assert.equal(current(), true)
      actions++; blocked = false; return true
    } })
  const login = new errorExports.SourceRuntimeError({ ok: false, error: { code: 'auth_required', status: 401 } })
  assert.equal(adapter.authenticationNotice(login, page, 'thumbnail', cancellation), null)
  assert.equal(adapter.authenticationNotice(new errorExports.SourceRuntimeError({ ok: false, error: { code: 'auth_required', status: 403 } }), page, 'original', cancellation), null)
  const notice = adapter.authenticationNotice(login, page, 'original', cancellation)
  const session = new core.ReaderSession({ open: async target => new core.ReaderUnit(target, 'Chapter', 1),
    page: async () => page, adjacent: () => null }, { cancellationMode: 'consumer-only',
    load: async () => blocked ? notice : new core.ReaderAsset('file:///canonical') })
  session.setViewportActive(true); await session.open(key)
  const snapshot = session.snapshot(); assert.equal(snapshot.phase, 'suppressed'); assert.equal(actions, 0)
  assert.equal(await session.resolveNotice(snapshot.assetRequestId, 'koma-source-login'), true)
  assert.equal(actions, 1); assert.equal(session.snapshot().phase, 'decoding')
  const canceled = adapter.authenticationNotice(login, page, 'original', cancellation)
  cancellation.cancel(); assert.equal(await canceled.resolveNotice(), false); assert.equal(actions, 1)
  console.log('PASS Koma source auth becomes an explicit suppressed Notice and only its live original action reloads')
}
sourceLoginHandoff().catch(error => { console.error(error); process.exitCode = 1 })
