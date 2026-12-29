// Executes production ArkTS backend with a controlled Web cookie jar and NetworkKit.
// No device, network, credentials, or artifact hashes.
const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const vm = require('node:vm')
const path = require('node:path')
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const base = path.join(__dirname, '../entry/src/main/ets/sourceRuntime')
function moduleFrom(name, requireMock, globals = {}) {
  const exports = {}
  const javascript = ts.transpileModule(fs.readFileSync(path.join(base, name + '.ets'), 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
  }).outputText
  vm.runInNewContext(javascript, { exports, require: requireMock, Map, Date, JSON, Error, ...globals })
  return exports
}

const hostFeatures = moduleFrom('SourceHostFeatures', name =>
  name.startsWith('./') ? moduleFrom(name, () => ({})) : {})

// The real private owner runs against an in-memory platform Asset backend. No input/state is written to disk.
function credentialFixture(verifyHop) {
  const crypto = require('node:crypto'), assets = new Map()
  const Tag = { ALIAS: 'alias', SECRET: 'secret', RETURN_TYPE: 'returnType', RETURN_LIMIT: 'returnLimit',
    ACCESSIBILITY: 'accessibility', CONFLICT_RESOLUTION: 'conflict' }
  let beforeWrite, beforeRemove, beforeQuery
  const alias = attrs => Buffer.from(attrs.get(Tag.ALIAS)).toString('utf8')
  const asset = { Tag, ReturnType: { ALL: 1 }, Accessibility: { DEVICE_FIRST_UNLOCKED: 1 }, ConflictResolution: { OVERWRITE: 1 },
    query: async attrs => { if (beforeQuery) await beforeQuery(attrs); return assets.has(alias(attrs)) ? [new Map(assets.get(alias(attrs)))] : [] },
    add: async attrs => { if (beforeWrite) await beforeWrite(attrs); assets.set(alias(attrs), new Map(attrs)) },
    remove: async attrs => { if (beforeRemove && await beforeRemove(attrs) === false) return; assets.delete(alias(attrs)) } }
  const from = (input, encoding) => {
    const bytes = Buffer.from(input, encoding)
    return { buffer: bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength),
      toString: kind => bytes.toString(kind) }
  }
  const descriptor = moduleFrom('SourceAuthenticationDescriptor', () => ({ url: { URL } }))
  const mocks = name => {
    if (name === '../Sha256') return moduleFrom('../Sha256', mocks)
    if (name === '../JwtExpiry') return moduleFrom('../JwtExpiry', mocks)
    if (name === '@kit.AssetStoreKit') return { asset }
    if (name === '@kit.ArkTS') return { buffer: { from }, util: { generateRandomUUID: () => crypto.randomUUID(),
      Base64Helper: class { decodeSync(value) { return new Uint8Array(Buffer.from(value, 'base64')) } } } }
    if (name === '@kit.CryptoArchitectureKit') return { cryptoFramework: {
      createRandom: () => ({ generateRandom: async n => ({ data: new Uint8Array(crypto.randomBytes(n)) }) }),
      createMd: algorithm => { const hash = crypto.createHash(algorithm.toLowerCase()); return {
        update: async ({ data }) => { hash.update(data) }, digest: async () => ({ data: new Uint8Array(hash.digest()) }),
      } },
    } }
    if (name === './SourceAuthenticationDescriptor') return descriptor
    if (name === './SourceWebToken') return webToken
    return {}
  }
  const webToken = moduleFrom('SourceWebToken', name => name === './SourceRcpTransport' ?
    { requestSourceRcpHop: verifyHop, sourceRcpResponseText: bytes => Buffer.from(bytes).toString('utf8') } : mocks(name))
  const { SourcePrivateSessionHost: host } = moduleFrom('SourcePrivateSessionHost', mocks, { Uint8Array, ArrayBuffer })
  const identity = { sourceId: 'source.credential', packageIdentity: 'installed-package-one' }
  const begin = extra => {
    const call = host.beginCall(JSON.stringify({ ...identity, ...extra }))
    return { call, scope: { ...identity, ...extra, callId: call.id } }
  }
  const rpc = async (scope, op, fields = {}, current = () => true) => JSON.parse(await host.execute(
    JSON.stringify({ type: 'private_session', version: 1, op, ...fields }), scope, current))
  return { host, identity, begin, rpc, assets, setBeforeWrite: fn => { beforeWrite = fn },
    setBeforeRemove: fn => { beforeRemove = fn }, setBeforeQuery: fn => { beforeQuery = fn }, descriptor, webToken }
}

const testWebToken = { version: 1, storageKey: 'accessToken', apiOrigin: 'https://api.fixture.test',
  verifyPath: '/member', verifyIdentityPath: ['profile', 'accountId'], imageKeyDerivation: 'sha512_cbc' }

function syntheticAccessToken(label, exp = Math.floor(Date.now() / 1000) + 600) {
  return `fixture.${Buffer.from(JSON.stringify({ label, exp })).toString('base64url')}.signature`
}

test('a web token is private, exact-origin, installation and generation scoped', async () => {
  const f = credentialFixture()
  const { sourceId, packageIdentity } = f.identity
  const firstToken = syntheticAccessToken('a')
  assert.equal(await f.host.installWebToken(sourceId, packageIdentity, f.webToken.parseSourceWebAccessToken(firstToken), () => true), true)
  assert.equal(await f.host.readBackupValue(sourceId, packageIdentity, true), firstToken)
  assert.equal(await f.host.readBackupValue(sourceId, packageIdentity, false), undefined)
  assert.equal(await f.host.readBackupValue('another-source', packageIdentity, true), undefined)
  const a = f.begin({ webToken: testWebToken, diagnosticOperation: 'get_image_request' })
  const aIdentity = { ...f.identity, privateCallId: a.call.id }
  const reply = await f.rpc(a.scope, 'web_token', { deriveImageKey: true })
  assert.equal(reply.state, 'ready')
  assert.equal(JSON.stringify(reply).includes(firstToken), false)
  const digest = require('node:crypto').createHash('sha512').update(firstToken).digest()
  assert.equal(reply.imageKeyHex, digest.subarray(0, 32).toString('hex'))
  assert.equal(reply.imageIvHex, digest.subarray(15, 31).toString('hex'))
  assert.deepEqual(await f.rpc(a.scope, 'peek'), { ok: true, state: 'empty' })
  const url = testWebToken.apiOrigin + '/book/chapter/image/1'
  for (const denied of ['http://api.fixture.test/member', 'https://www.fixture.test/member',
    'https://api.fixture.test:8443/member', 'https://api.fixture.test.evil.test/member']) {
    assert.equal(f.host.resolveWebTokenRequest(aIdentity, denied, reply.generation), undefined)
  }
  assert.equal(f.host.resolveWebTokenRequest({ ...aIdentity, sourceId: 'another-source' }, url, reply.generation), undefined)
  assert.equal(f.host.resolveWebTokenRequest({ ...aIdentity, packageIdentity: 'replacement' }, url, reply.generation), undefined)
  const grant = f.host.resolveWebTokenRequest(aIdentity, url, reply.generation)
  assert.equal(grant.authorization, 'Bearer ' + firstToken)
  const secondToken = syntheticAccessToken('b')
  assert.equal(await f.host.installWebToken(sourceId, packageIdentity, f.webToken.parseSourceWebAccessToken(secondToken), () => true), true)
  assert.equal(grant.current(), false)
  assert.equal(f.host.webTokenResultIsCurrent(a.call.id), false)
  await grant.rejectUnauthorized()
  const b = f.begin({ webToken: testWebToken })
  const bReply = await f.rpc(b.scope, 'web_token')
  assert.notEqual(bReply.generation, reply.generation)
  assert.equal((await f.rpc(b.scope, 'web_token', { deriveImageKey: true })).ok, false)
  const bGrant = f.host.resolveWebTokenRequest({ ...f.identity, privateCallId: b.call.id }, url, bReply.generation)
  assert.equal(bGrant.authorization, 'Bearer ' + secondToken)
  await bGrant.rejectUnauthorized()
  assert.equal(bGrant.current(), false)
  const next = f.begin({ webToken: testWebToken })
  assert.deepEqual(await f.rpc(next.scope, 'web_token'), { ok: true, state: 'empty' })
})

test('web token verification accepts only the declared bounded identity and cancellation preserves the prior Asset', async () => {
  let profile = { profile: { accountId: 37 } }, status = 200
  const f = credentialFixture(async (url, method, headers, body) => {
    assert.equal(url, testWebToken.apiOrigin + testWebToken.verifyPath)
    assert.equal(method, 'GET')
    assert.equal(body, '')
    assert.deepEqual(Object.keys(headers).sort(), ['Accept', 'Authorization', 'Cache-Control'])
    return { status, bytes: Buffer.from(JSON.stringify(profile)) }
  })
  const loginUrl = 'https://www.fixture.test/login'
  const makeDescriptor = webToken => f.descriptor.sourceAuthenticationDescriptor({ kind: 'web', loginUrl, webToken })
  assert.ok(makeDescriptor(testWebToken))
  assert.equal(makeDescriptor({ ...testWebToken, apiOrigin: 'https://api.attacker.test' }), undefined)
  assert.equal(makeDescriptor({ ...testWebToken, verifyIdentityPath: ['__proto__', 'id'] }), undefined)
  const token = f.webToken.parseSourceWebAccessToken(syntheticAccessToken('verified'))
  assert.equal(await f.webToken.verifySourceWebAccessToken(testWebToken, token, () => true), true)
  profile = { data: { id: 37 } }
  assert.equal(await f.webToken.verifySourceWebAccessToken(testWebToken, token, () => true), false)
  profile = { profile: { accountId: 'x'.repeat(129) } }
  assert.equal(await f.webToken.verifySourceWebAccessToken(testWebToken, token, () => true), false)
  profile = { profile: { accountId: 37 } }; status = 302
  assert.equal(await f.webToken.verifySourceWebAccessToken(testWebToken, token, () => true), false)
  const { sourceId, packageIdentity } = f.identity
  await f.host.installWebToken(sourceId, packageIdentity, token, () => true)
  const original = f.begin({ webToken: testWebToken })
  const generation = (await f.rpc(original.scope, 'web_token')).generation
  let current = true
  f.setBeforeWrite(async attrs => {
    if (Buffer.from(attrs.get('secret')).toString('utf8').startsWith('{"format":"private-v1"')) {
      current = false
      f.setBeforeWrite(undefined)
    }
  })
  const candidate = f.webToken.parseSourceWebAccessToken(syntheticAccessToken('cancelled'))
  assert.equal(await f.host.installWebToken(sourceId, packageIdentity, candidate, () => current), false)
  assert.equal((await f.rpc(original.scope, 'web_token')).generation, generation)
  await f.host.disconnectWebToken(sourceId, packageIdentity)
  assert.equal(f.host.webTokenResultIsCurrent(original.call.id), false)
  assert.equal(f.assets.size, 0)
})

test('native web-token HTTP attaches Bearer for its pinned API and delivers 401 after rejecting that generation', async () => {
  const backend = fixture()
  const { host, webToken } = credentialFixture()
  backend.changeEntry(entry => ({ ...entry, authentication: { kind: 'web',
    loginUrl: 'https://www.fixture.test/login', webToken: testWebToken }, webSessionOrigins: ['https://www.fixture.test'] }))
  const install = backend.identity()
  const jwt = syntheticAccessToken('transport')
  await host.installWebToken(install.sourceId, install.packageIdentity, webToken.parseSourceWebAccessToken(jwt), () => true)
  const call = host.beginCall(JSON.stringify({ ...install, webToken: testWebToken }))
  const scope = { ...install, callId: call.id }
  const rpc = JSON.parse(await host.execute('{"type":"private_session","version":1,"op":"web_token"}', scope, () => true))
  const url = testWebToken.apiOrigin + '/book'
  const request = { url, webTokenGeneration: rpc.generation, headers: { Accept: 'application/json' } }
  const send = (responses, changes = {}) => backend.http(responses, call.httpContextJson, { ...request, ...changes }, { privateHost: host })
  const success = await send([response(200)])
  assert.equal(success.result.status, 200)
  assert.equal(success.calls[0].options.header.Authorization, 'Bearer ' + jwt)
  assert.equal(success.calls[0].options.header.Cookie, undefined)
  for (const attempt of [
    { url: 'https://www.fixture.test/book' }, { method: 'POST' }, { headers: { Cookie: 'attempt=blocked' } },
  ]) {
    assert.equal((await send([], attempt)).calls.length, 0)
  }
  const redirect = await send([response(302, { Location: 'https://other.test/book' })])
  assert.equal(redirect.calls.length, 1)
  assert.equal(redirect.result.ok, false)
  const unauth = await send([response(401)])
  assert.equal(unauth.result.status, 401)
  assert.equal(host.webTokenResultIsCurrent(call.id), false)
  assert.equal((await send([])).calls.length, 0)
  assert(!backend.diagnostics.join('\n').includes(jwt))
  host.finishCall(call.id)
})

test('worker discards stale web-token success but delivers a real authentication failure', async () => {
  const f = credentialFixture()
  const identity = { ...f.identity, webToken: testWebToken }
  const req = JSON.stringify({ operation: 'get_pages' })
  const authFailure = { ok: false, operation: 'get_pages', error: { code: 'auth_required', status: 401 } }
  let workerResponse = authFailure
  const { client } = sourceWorkerFixture(async (_fn, _request, _bytes, context) => {
    const bound = JSON.parse(context)
    const pin = await f.rpc({ ...identity, callId: bound.privateCallId }, 'web_token')
    assert.equal(pin.state, 'ready')
    const grant = f.host.resolveWebTokenRequest(bound, testWebToken.apiOrigin + '/book', pin.generation)
    await grant.rejectUnauthorized()
    return JSON.stringify(workerResponse)
  }, {}, f.host)
  const token = f.webToken.parseSourceWebAccessToken(syntheticAccessToken('worker'))
  const run = () => client.executeSourceRequestInWorker(req, new Uint8Array(1), JSON.stringify(identity))
  assert.equal(await f.host.installWebToken(identity.sourceId, identity.packageIdentity, token, () => true), true)
  assert.deepEqual(JSON.parse(await run()), authFailure)
  workerResponse = { ok: true, operation: 'get_pages', data: { pages: [] } }
  assert.equal(await f.host.installWebToken(identity.sourceId, identity.packageIdentity, token, () => true), true)
  await assert.rejects(run(), /source_request_cancelled/)
})

test('credential input is explicit, source/install/call scoped, exact-origin and retired on cancellation', async () => {
  const f = credentialFixture(), ordinary = f.begin()
  assert.equal((await f.rpc(ordinary.scope, 'credential_input')).ok, false)
  let current = true
  const grant = f.host.grantCredentials(f.identity.sourceId, f.identity.packageIdentity, 'https://login.invalid',
    'authenticate', 'sample-user', 'unit-test-password', () => current)
  const wrong = f.host.beginCall(JSON.stringify({ ...f.identity, packageIdentity: 'replacement', credentialGrantId: grant }))
  assert.equal(wrong.id, '')
  const bound = f.begin({ credentialGrantId: grant })
  assert.equal((await f.rpc(bound.scope, 'credential_input')).credentials.username, 'sample-user')
  assert.equal(f.host.credentialRequestAllowed(bound.call.id, grant, 'https://login.invalid/auth'), true)
  assert.equal(f.host.credentialRequestAllowed(bound.call.id, grant, 'https://other.invalid/auth'), false)
  assert.equal(f.host.credentialRequestAllowed(ordinary.call.id, grant, 'https://login.invalid/auth'), false)
  current = false
  assert.equal((await f.rpc(bound.scope, 'credential_input')).ok, false)
  assert.equal(f.host.credentialRequestAllowed(bound.call.id, grant, 'https://login.invalid/auth'), false)
  f.host.finishCall(bound.call.id); f.host.finishCall(ordinary.call.id)
  assert.equal(f.assets.size, 0, 'input grant never becomes an Asset value')
})

test('process scope is stable only in this Host process and cannot be obtained without a live call', async () => {
  const f = credentialFixture(), first = f.begin(), second = f.begin()
  const tag = (await f.rpc(first.scope, 'process_scope')).processTag
  assert.equal(typeof tag, 'string'); assert.equal((await f.rpc(second.scope, 'process_scope')).processTag, tag)
  f.host.finishCall(first.call.id)
  assert.equal((await f.rpc(first.scope, 'process_scope')).ok, false)
  const nextProcess = credentialFixture(), next = nextProcess.begin()
  assert.notEqual((await nextProcess.rpc(next.scope, 'process_scope')).processTag, tag)
  assert.equal(f.assets.size, 0)
})

test('session readers neither acquire an empty session nor wait for an uncommitted replacement', { timeout: 1500 }, async () => {
  const f = credentialFixture(), writer = f.begin(), reader = f.begin()
  assert.deepEqual(await f.rpc(reader.scope, 'peek'), { ok: true, state: 'empty' })
  const init = await f.rpc(writer.scope, 'begin')
  assert.equal(init.state, 'owner')
  assert.deepEqual(await f.rpc(reader.scope, 'peek'), { ok: true, state: 'empty' })
  const committed = await f.rpc(writer.scope, 'commit', { lease: init.lease, value: 'old-value' })
  const replacement = await f.rpc(writer.scope, 'begin', { replaceVersionTag: committed.versionTag })
  assert.equal(replacement.state, 'owner')
  const ready = await f.rpc(reader.scope, 'peek')
  assert.equal(ready.value, 'old-value')
  assert.equal(ready.versionTag, committed.versionTag)
  f.host.finishCall(reader.call.id)
  assert.equal((await f.rpc(reader.scope, 'peek')).ok, false)
  f.host.finishCall(writer.call.id)
})

test('web authentication preserves a package-declared UA and exact origin through HTTP reuse', async () => {
  const f = fixture(), ua = 'Source desktop identity'
  f.changeEntry(e => ({ ...e, authentication: { kind: 'web', loginUrl: 'https://site.invalid/login', userAgent: ua } }))
  const descriptor = moduleFrom('SourceAuthenticationDescriptor', () => ({ url: { URL } }))
  for (const bad of ['', 'x\r\nHeader: value', 'x\0', 'x'.repeat(1025)]) {
    assert.equal(descriptor.sourceAuthenticationDescriptor({ kind: 'web', loginUrl: 'https://site.invalid/login', userAgent: bad }), undefined)
  }
  assert.throws(() => f.store.begin(f.registry, 'source.one', 'https://site.invalid/login', 'Other-UA'))
  const pending = f.store.begin(f.registry, 'source.one', 'https://site.invalid/login', ua)
  assert.equal(f.store.pendingLoginUserAgent('source.one', pending.sessionId), ua)
  assert.throws(() => f.store.complete('source.one', pending.sessionId, 'https://site.invalid/login', 'Other-UA'))
  f.store.complete('source.one', pending.sessionId, 'https://site.invalid/login', ua)
  const sent = await f.http([response(200)], JSON.stringify(f.identity()), { headers: { 'User-Agent': 'Source desktop identity' } })
  const headers = sent.calls[0].options.header
  assert.equal(Object.entries(headers).find(([key]) => key.toLowerCase() === 'user-agent')[1], ua)
  assert.equal(f.store.requestSession(f.identity(), 'https://other.invalid/image'), undefined)
})

test('bridge agent comes from the current exact-origin grant without reading cookies', () => {
  const f = fixture(), address = 'https://site.invalid/a'
  assert.equal(f.store.requestContext(f.identity(), address), undefined)
  f.grant()
  const before = f.cookieReads.length
  assert.equal(f.store.requestContext(f.identity(), address).userAgent, 'ActualWebViewUA')
  const original = f.store.requestContext(f.identity(), address)
  f.changeEntry(entry => ({ ...entry }))
  assert.equal(f.store.requestContext(f.identity(), address).authorizationRevision, original.authorizationRevision)
  f.grant()
  assert.equal(f.store.requestContext(f.identity(), address).userAgent, original.userAgent)
  assert.notEqual(f.store.requestContext(f.identity(), address).authorizationRevision, original.authorizationRevision)
  assert.equal(f.store.requestContext(f.identity(), 'https://other.invalid/a'), undefined)
  assert.equal(f.store.requestContext({ ...f.identity(), packageIdentity: 'replaced' }, address), undefined)
  assert.equal(f.cookieReads.length, before)
  f.store.revoke('source.one')
  assert.equal(f.store.requestContext(f.identity(), address), undefined)
})

function fetchBridgeFixture(fetchRequest, runtimeDate = Date, idleTimers = { setTimeout, clearTimeout }) {
  const f = fixture(), window = {}, calls = []
  const context = vm.createContext({ window, URL, location: { origin: 'https://site.invalid' },
    AbortController, TextEncoder, TextDecoder, Blob, atob, btoa, Date: runtimeDate, setTimeout, clearTimeout,
    fetch: fetchRequest ?? (async () => ({ status: 200, text: async () => '<main>public document</main>' })) })
  const controller = { runJavaScript: async script => {
    calls.push(script)
    return JSON.stringify(vm.runInContext(script, context))
  } }
  const { SourceWebFetchBridge } = moduleFrom('SourceWebFetchBridge', name => {
    if (name === './SourceWebSessionStore') return f.api
    if (name === '../diagnostics/DiagnosticLogger') return { DiagnosticLogger: { info() {} } }
    if (name === '../state/RootScrollActivity') return { rootColdWorkRemainingMs: () => 0 }
    if (name === '@kit.PerformanceAnalysisKit') return { hiTraceMeter: { traceByValue() {} } }
    if (name === '@kit.ArkWeb') return {}
    if (name === '@kit.ArkTS') return { util: { Base64Helper: class {
      encodeToStringSync(bytes) { return Buffer.from(bytes).toString('base64') }
      decodeSync(value) { return Uint8Array.from(Buffer.from(value, 'base64')) }
    } } }
    throw Error('unexpected bridge import ' + name)
  }, { ...idleTimers, setInterval, clearInterval, Date: runtimeDate, AppStorage: { setOrCreate() {} } })
  const bridge = new SourceWebFetchBridge()
  // Real ReadableStream delivery may arrive on the next event-loop turn. A
  // microtask-only busy loop starves that delivery, unlike the production timer.
  bridge.delay = async () => { await new Promise(setImmediate) }
  return { bridge, controller, calls, window }
}

test('idle release waits for overlapping document users and ignores an old host', () => {
  const callbacks = new Map()
  let sequence = 0
  const timers = { setTimeout: callback => { callbacks.set(++sequence, callback); return sequence },
    clearTimeout: id => callbacks.delete(id) }
  const { bridge, controller } = fetchBridgeFixture(undefined, Date, timers)
  let released = 0
  bridge.observeHostIdle(controller, () => { released++ })
  const first = bridge.holdDocument(), second = bridge.holdDocument()
  assert.equal(callbacks.size, 0)
  first(); first()
  assert.equal(callbacks.size, 0)
  second()
  assert.equal(callbacks.size, 1)
  const stale = [...callbacks.values()][0]
  const third = bridge.holdDocument()
  third()
  stale()
  assert.equal(released, 0)
  assert.equal(callbacks.size, 1)
  const replacement = {}
  bridge.observeHostIdle(replacement, () => { released += 10 })
  bridge.stopObservingHostIdle(controller)
  stale()
  assert.equal(released, 0)
  assert.equal(callbacks.size, 1)
  const [timer, retire] = [...callbacks.entries()][0]
  callbacks.delete(timer)
  retire()
  assert.equal(released, 10)
})

test('hidden Host coalesces an in-flight exact context and preserves new navigation and retry', () => {
  const input = fs.readFileSync(path.join(base, '../components/SourceWebFetchBridgeHost.ets'), 'utf8')
    .replace('export struct SourceWebFetchBridgeHost', 'export class SourceWebFetchBridgeHost')
  const ast = ts.createSourceFile('host.ts', input, ts.ScriptTarget.Latest, true)
  const owner = ast.statements.find(n => ts.isClassDeclaration(n) && n.name?.text === 'SourceWebFetchBridgeHost')
  const methods = ['requestContext', 'loadRequestedPage', 'finishPreparation', 'documentVisible', 'build']
  const code = ts.transpileModule('export class Host { ' + methods.map(name => owner.members.find(n => n.name?.text === name).getText(ast)).join('\n') + ' }',
    { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 } }).outputText
  const callbacks = {}, chain = new Proxy({}, { get: (_target, name) => value => {
    if (name.startsWith('on')) callbacks[name] = value
    return chain
  } })
  const loaded = [], attached = [], epochs = [], exports = {}
  let entry = { sourceId: 'one', manifestVersion: '1', pkg: 'pkg', websitePolicy: { webFetchBridge: true } }
  let grant = { userAgent: 'UA', authorizationRevision: 1 }, ready = false, broken = false, actualAgent = ''
  const bridge = { availableFor: () => ready, attach: (...args) => { attached.push(args); ready = false },
    markReady: () => { ready = true }, markLoading: () => { epochs.push('navigation'); ready = false } }
  new Function('exports', 'appSourceRuntimeRegistry', 'appSourceWebSessionStore', 'sourceWebFetchBridge',
    'sourceWebPackageIdentity', 'sourceWebOrigin', 'DiagnosticLogger', 'WEB_FETCH_PREPARE_TIMEOUT_MS', 'Web', 'ForEach', code)(exports,
    { lookup: () => ({ entry }) }, { requestContext: () => grant }, bridge, e => e.pkg, value => new URL(value).origin,
    { info() {} }, 20000, () => chain, (pages, render) => pages.forEach(render))
  const h = new exports.Host(), url = 'https://site.invalid/'
  Object.assign(h, { attached: true, pages: [1], request: '', handledRequest: '', loadingSourceId: '', loadedUrl: '',
    loadedPackageIdentity: '', loadedAuthorizationRevision: 0, loadedUserAgent: '', preparationUntil: 0,
    preparationFailed: false, diagnosticNavigation: 0, observeContext: async () => {},
    controller: { getCustomUserAgent: () => actualAgent, setCustomUserAgent: ua => { actualAgent = ua },
      getUrl: () => h.loadedUrl, loadUrl: target => { if (broken) throw Error('load failed'); loaded.push(target) } } })
  let sequence = 0
  const request = (target = url) => {
    h.request = JSON.stringify({ sourceId: entry.sourceId, url: target, revision: ++sequence }); h.loadRequestedPage()
  }
  request(); request()
  assert.equal(loaded.length, 1, 'Browse completion and prepare deliveries share the pending root load')
  assert.equal(attached.length, 1)
  h.documentVisible(url); request()
  assert.equal(loaded.length, 1, 'already-ready exact context remains reusable')
  grant = { ...grant, authorizationRevision: 2 }; request(); assert.equal(loaded.length, 2)
  grant = { ...grant, userAgent: 'new UA' }; request(); assert.equal(loaded.length, 3)
  entry = { ...entry, pkg: 'new package' }; request(); assert.equal(loaded.length, 4)
  entry = { ...entry, sourceId: 'two' }; request(); assert.equal(loaded.length, 5)
  request(url + 'other'); assert.equal(loaded.length, 6)
  h.preparationUntil = Date.now() - 1; request(url + 'other'); assert.equal(loaded.length, 7, 'an expired pending load can retry')
  h.build()
  callbacks.onPageBegin({ url: url + 'other' })
  assert.equal(epochs.length, 1, 'same-URL real navigation still invalidates the original bridge epoch')
  request(url + 'other'); assert.equal(loaded.length, 7)
  callbacks.onErrorReceive({ request: { isMainFrame: () => false, getRequestUrl: () => url + 'other' } })
  request(url + 'other'); assert.equal(loaded.length, 7, 'subresource failure cannot restart the main document')
  callbacks.onHttpErrorReceive({ request: { isMainFrame: () => true, getRequestUrl: () => url + 'other' } })
  request(url + 'other'); assert.equal(loaded.length, 8, 'a real main-frame failure allows a new preparation')
  h.preparationUntil = 0; broken = true; request(url + 'other')
  broken = false; request(url + 'other'); assert.equal(loaded.length, 9, 'synchronous load failure does not poison later attempts')
})

test('bridge readiness and reads share the verified origin and agent', async () => {
  const { bridge, controller, calls, window } = fetchBridgeFixture()
  const address = 'https://site.invalid/a', agent = 'VerifiedArkWebUA'
  bridge.attach(controller, 'source.one', address, agent, 1)
  bridge.markReady('source.one', 'https://other.invalid/a', agent, 1)
  assert.equal(bridge.availableFor('source.one', address, agent, 1), false)
  bridge.markReady('source.one', address, 'AnotherAgent', 1)
  assert.equal(bridge.availableFor('source.one', address, agent, 1), false)
  bridge.markReady('source.one', address, agent, 2)
  assert.equal(bridge.availableFor('source.one', address, agent, 1), false)
  bridge.markReady('source.one', address, agent, 1)
  assert.equal(await bridge.fetch('source.one', 'https://other.invalid/a', agent, 1), undefined)
  assert.equal(calls.length, 0)
  const result = await bridge.fetch('source.one', 'https://site.invalid/chapter', agent, 1)
  assert.deepEqual(JSON.parse(JSON.stringify(result)), { status: 200, body: '<main>public document</main>' })
  assert.deepEqual(Object.keys(window.__komaFetch), [], 'the consumed mailbox does not retain a whole page')
})

test('bridge context replacement retires an in-flight read', async () => {
  const { bridge, controller } = fetchBridgeFixture()
  const address = 'https://site.invalid/a', agent = 'VerifiedArkWebUA'
  bridge.attach(controller, 'source.one', address, agent, 1)
  bridge.markReady('source.one', address, agent, 1)
  const navigating = bridge.fetch('source.one', address, agent, 1)
  bridge.markLoading('source.one')
  bridge.markReady('source.one', address, agent, 1)
  assert.equal(await navigating, undefined)
  const pending = bridge.fetch('source.one', address, agent, 1)
  bridge.attach(controller, 'source.one', address, agent, 2)
  bridge.markReady('source.one', address, agent, 2)
  assert.equal(await pending, undefined)
  assert.equal(bridge.availableFor('source.one', address, agent, 1), false)
  const replaced = bridge.fetch('source.one', address, agent, 2)
  bridge.detach('source.one')
  bridge.attach(controller, 'source.two', 'https://other.invalid/a', agent, 1)
  bridge.markReady('source.two', 'https://other.invalid/a', agent, 1)
  assert.equal(await replaced, undefined)
  assert.equal(bridge.availableFor('source.one', address, agent, 2), false)
})

test('generic Web HTTP executes method, text body and ordinary headers with real empty/error responses', async () => {
  const features = hostFeatures.sourceHostFeatures()
  assert.ok(features.includes('source_web_http_v1') && features.includes('source_web_fetch_bridge_v1'))
  const sent = []
  const f = fetchBridgeFixture(async (url, options) => {
    const nativeRequest = new Request(url, options)
    assert.equal(nativeRequest.referrer, 'https://site.invalid/')
    assert.equal(await nativeRequest.text(), options.body ?? '')
    sent.push({ url, options })
    return new Response(null, { status: options.method === 'HEAD' ? 204 : 403,
      headers: { 'X-Public': 'visible', 'Set-Cookie': 'not-exported' } })
  })
  const address = 'https://site.invalid/form', agent = 'VerifiedUA'
  f.bridge.attach(f.controller, 'source.one', address, agent, 1)
  f.bridge.markReady('source.one', address, agent, 1)
  for (const method of ['GET', 'HEAD', 'POST', 'PUT', 'PATCH', 'DELETE']) {
    const body = ['GET', 'HEAD'].includes(method) ? '' : 'form=中文&literal="</script>'
    const result = await f.bridge.request('source.one', { url: address, method, body,
      headers: { 'Content-Type': 'application/x-www-form-urlencoded', 'X-Requested-With': 'XMLHttpRequest',
        Referer: 'https://site.invalid/',
        Cookie: 'private', 'User-Agent': 'wrong', Origin: 'https://evil.invalid', Host: 'evil.invalid' } }, agent, 1, () => true)
    assert.equal(result.attempted, true)
    assert.equal(result.status, method === 'HEAD' ? 204 : 403)
    assert.equal(result.body, '')
    assert.deepEqual(JSON.parse(JSON.stringify(result.headers)), { 'x-public': ['visible'] })
    const actual = sent.at(-1).options
    assert.equal(actual.method, method)
    assert.equal(actual.body, body || undefined)
    assert.deepEqual(JSON.parse(JSON.stringify(actual.headers)), {
      'Content-Type': 'application/x-www-form-urlencoded', 'X-Requested-With': 'XMLHttpRequest' })
    assert.equal(actual.credentials, 'include')
    assert.equal(actual.mode, 'same-origin')
    assert.equal(actual.redirect, 'error')
    assert.equal(actual.referrer, 'https://site.invalid/')
    assert.equal(actual.referrerPolicy, 'same-origin')
  }
  assert.equal(sent.length, 6)
  const wrongReferrer = await f.bridge.request('source.one', { url: address, method: 'POST', body: 'same=body',
    headers: { Referer: 'https://other.invalid/' } }, agent, 1, () => true)
  assert.equal(wrongReferrer.error, 'invalid_request')
  assert.equal(wrongReferrer.attempted, false)
  assert.equal((await f.bridge.request('source.one', { url: 'https://other.invalid/form', method: 'POST',
    headers: {}, body: 'same=body' }, agent, 1, () => true)).attempted, false)
  assert.equal(sent.length, 6)
  assert.deepEqual(Object.keys(f.window.__komaFetch), [])
  assert.deepEqual(Object.keys(f.window.__komaFetchJobs), [])
})

test('Web abort removes the job before late success; timeout, cancellation and replacement cannot republish', async () => {
  for (const reason of ['cancel', 'replace', 'timeout', 'script-timeout']) {
    let resolve, signal, live = true, sends = 0
    let now = 0
    const clock = class extends Date { static now() { return now } }
    const f = fetchBridgeFixture(async (_url, options) => {
      sends++; signal = options.signal
      // This case asserts abort AFTER send. Advance a controlled clock only
      // after observing fetch; a 1ms wall budget could legitimately expire
      // before JS submission and never produce an AbortSignal to inspect.
      if (reason.endsWith('timeout')) now = 1001
      return new Promise(done => { resolve = done }) // deliberately ignores abort
    }, clock)
    const address = 'https://site.invalid/form', agent = 'VerifiedUA'
    f.bridge.attach(f.controller, 'source.one', address, agent, 1)
    f.bridge.markReady('source.one', address, agent, 1)
    if (reason === 'script-timeout') {
      const execute = f.controller.runJavaScript
      let first = true
      f.controller.runJavaScript = async script => {
        const value = await execute(script)
        if (!first) return value
        first = false
        return new Promise(() => {}) // submitted JS executed; its callback is lost
      }
    }
    f.bridge.delay = async () => {
      if (reason === 'cancel') live = false
      else if (reason === 'replace') f.bridge.attach(f.controller, 'source.one', address, agent, 2)
      else await new Promise(done => setTimeout(done, 3))
    }
    const result = await f.bridge.request('source.one', { url: address, method: 'POST', headers: {}, body: 'one=send',
      timeoutMs: 1000 }, agent, 1, () => live)
    assert.equal(result.attempted, true)
    assert.equal(result.error, reason.endsWith('timeout') ? 'timeout' : 'source_request_cancelled')
    assert.equal(signal.aborted, true)
    resolve(new Response('late-private-response', { status: 200 }))
    await new Promise(done => setImmediate(done))
    assert.equal(sends, 1)
    assert.deepEqual(Object.keys(f.window.__komaFetch), [])
    assert.deepEqual(Object.keys(f.window.__komaFetchJobs), [])
  }
})

test('production HTTP transport never duplicates an attempted Web mutation or falls back on its empty/error result', async () => {
  for (const terminal of ['empty', 'http-error', 'network-error', 'timeout', 'cancelled']) {
    const f = fixture(), sent = []
    f.changeEntry(entry => ({ ...entry, websitePolicy: { webFetchBridge: true } }))
    f.grant()
    const web = fetchBridgeFixture(async (_url, options) => {
      sent.push(options)
      if (terminal === 'network-error') throw Error('actual fetch rejection')
      return new Response(null, { status: terminal === 'empty' ? 204 : 403 })
    })
    web.bridge.attach(web.controller, 'source.one', 'https://site.invalid/', 'ActualWebViewUA',
      f.store.requestContext(f.identity(), 'https://site.invalid/').authorizationRevision)
    web.bridge.markReady('source.one', 'https://site.invalid/', 'ActualWebViewUA',
      f.store.requestContext(f.identity(), 'https://site.invalid/').authorizationRevision)
    if (terminal === 'timeout' || terminal === 'cancelled') {
      web.bridge.request = async () => {
        sent.push({ body: 'form=one' })
        return { attempted: true, error: terminal === 'timeout' ? 'timeout' : 'source_request_cancelled' }
      }
    }
    const result = await f.http([], JSON.stringify(f.identity()), { method: 'POST', body: 'form=one', webFetch: { version: 1 } }, { bridge: web.bridge })
    assert.equal(sent.length, 1)
    assert.equal(sent[0].body, 'form=one')
    assert.equal(result.calls.length, 0, 'no native send after Web fetch has been attempted')
    if (['network-error', 'timeout', 'cancelled'].includes(terminal)) {
      assert.equal(result.result.error.code, terminal === 'cancelled' ? 'source_request_cancelled' : terminal.replace('-', '_'))
      assert.equal(result.result.error.retryable, false)
    } else {
      assert.equal(result.result.status, terminal === 'empty' ? 204 : 403)
      assert.equal(result.result.bodyText, '')
    }
  }
  for (const authorized of [false, true]) {
    const f = fixture(); f.changeEntry(entry => ({ ...entry, websitePolicy: { webFetchBridge: true } }))
    if (authorized) f.grant()
    let prepared = 0
    const bridge = { availableFor: () => false, prepare: async () => { prepared++; return false } }
    const result = await f.http([response(200)], JSON.stringify(f.identity()), { method: 'POST', body: 'native=one', webFetch: { version: 1 } }, { bridge })
    assert.equal(prepared, authorized ? 1 : 0)
    assert.equal(result.calls.length, 1, 'known before-send unavailability preserves ordinary native path')
  }
  const multibyte = '中'.repeat(400000)
  assert.equal(new TextEncoder().encode(multibyte).byteLength, 1200000)
  for (const [explicit, authorized] of [[true, false], [true, true]]) {
    const f = fixture(); f.changeEntry(entry => ({ ...entry, websitePolicy: { webFetchBridge: true } }))
    if (authorized) f.grant()
    let prepared = 0
    const bridge = { availableFor: () => false, prepare: async () => { prepared++; return false } }
    const request = { method: 'POST', body: multibyte, ...(explicit ? { webFetch: { version: 1 } } : {}) }
    const result = await f.http([], JSON.stringify(f.identity()), request, { bridge })
    assert.equal(result.result.error.code, 'request_too_large')
    assert.equal(result.result.networkPerformed, false)
    assert.equal(result.calls.length, 0, 'a selected Web budget cannot be bypassed through native fallback')
    assert.equal(prepared, 0, 'reject before hidden Web preparation or send')
  }
  for (const [selectedWeb, body] of [[false, multibyte], [true, '中'.repeat(349525) + 'x']]) {
    const f = fixture(); f.changeEntry(entry => ({ ...entry, websitePolicy: { webFetchBridge: selectedWeb } }))
    if (selectedWeb) f.grant()
    const result = await f.http([response(200)], JSON.stringify(f.identity()), { method: 'POST', body, ...(selectedWeb ? { webFetch: { version: 1 } } : {}) }, {
      bridge: { availableFor: () => false, prepare: async () => false },
    })
    assert.equal(result.result.status, 200)
    assert.equal(result.calls.length, 1, 'pure native retains its old budget; exactly 1MiB Web can fall back before send')
    assert.equal(result.calls[0].options.extraData, body)
  }
  for (const method of ['GET', 'HEAD']) {
    const f = fixture(); f.changeEntry(entry => ({ ...entry, websitePolicy: { webFetchBridge: true } })); f.grant()
    let sends = 0
    const web = fetchBridgeFixture(async () => { sends++; return new Response(null, { status: 204 }) })
    const origin = 'https://site.invalid/', revision = f.store.requestContext(f.identity(), origin).authorizationRevision
    web.bridge.attach(web.controller, 'source.one', origin, 'ActualWebViewUA', revision)
    web.bridge.markReady('source.one', origin, 'ActualWebViewUA', revision)
    const result = await f.http([], JSON.stringify(f.identity()), { method, body: '', webFetch: { version: 1 } }, { bridge: web.bridge })
    assert.equal(result.result.status, 204)
    assert.equal(sends, 1, 'an empty GET/HEAD must reach Web fetch under actual ArkTS encoder semantics')
    assert.equal(result.calls.length, 0)
  }
  const ordinary = fixture(); ordinary.changeEntry(entry => ({ ...entry, websitePolicy: { webFetchBridge: true } })); ordinary.grant()
  let webCalls = 0
  const nativePost = await ordinary.http([response(200)], JSON.stringify(ordinary.identity()),
    { method: 'POST', body: multibyte }, { bridge: { availableFor: () => true,
      request: async () => { webCalls++; throw Error('ordinary POST must remain native') } } })
  assert.equal(nativePost.result.status, 200)
  assert.equal(nativePost.calls.length, 1)
  assert.equal(nativePost.calls[0].options.extraData, multibyte)
  assert.equal(webCalls, 0, 'a grant and opt-in alone do not select Web HTTP')
  const scoped = fixture(); scoped.changeEntry(entry => ({ ...entry, websitePolicy: { webFetchBridge: true } })); scoped.grant()
  // WebHTTP v1 is still unreleased: its completed data contract now permits
  // byte/ref combinations. Keep rejection coverage for genuinely invalid data.
  for (const invalid of [{ method: 'HEAD', body: 'not-allowed' }, { method: 'POST', requestBytes: 'A===' },
    { method: 'POST', responseKind: 'unknown' }, { method: 'POST', session: 'source' }]) {
    const result = await scoped.http([], JSON.stringify(scoped.identity()), { ...invalid, webFetch: { version: 1 } })
    assert.equal(result.result.error.code, 'invalid_request')
    assert.equal(result.calls.length, 0)
  }
})

test('Web data preserves binary upload/response bytes and bounds the browser mailbox', async () => {
  const address = 'https://site.invalid/image', agent = 'VerifiedUA'
  const upload = Uint8Array.from({ length: 131073 }, (_, i) => i % 256)
  for (const kind of ['bodyBytes', 'bodyRef']) {
    const expected = Buffer.alloc(kind === 'bodyRef' ? 2 * 1048576 + 19 : 131079)
    for (let i = 0; i < expected.length; i++) expected[i] = i % 256
    let sends = 0, peak = 0
    const chunks = []
    const f = fetchBridgeFixture(async (url, options) => {
      sends++
      assert.deepEqual(Buffer.from(await new Request(url, options).arrayBuffer()), Buffer.from(upload))
      assert.equal(options.redirect, 'error')
      return new Response(expected, { status: 404, headers: { 'Content-Type': 'image/png' } })
    })
    const execute = f.controller.runJavaScript
    f.controller.runJavaScript = async script => {
      for (const box of Object.values(f.window.__komaFetch ?? {})) peak = Math.max(peak, box.chunks?.length ?? 0)
      return execute(script)
    }
    f.bridge.attach(f.controller, 'source.one', address, agent, 1)
    f.bridge.markReady('source.one', address, agent, 1)
    const result = await f.bridge.request('source.one', { url: address, method: 'POST', headers: {},
      requestBytes: upload.buffer, responseKind: kind,
      onResponseChunk: bytes => { assert.ok(bytes.byteLength <= 65536); chunks.push(Buffer.from(bytes)) } }, agent, 1, () => true)
    assert.equal(sends, 1)
    assert.equal(result.status, 404)
    assert.equal(result.error, undefined)
    assert.deepEqual(kind === 'bodyRef' ? Buffer.concat(chunks) : Buffer.from(result.bytes), expected)
    assert.ok(peak > 0 && peak <= 4, 'the actual browser producer is backpressured')
    assert.deepEqual(Object.keys(f.window.__komaFetchJobs), [])
    assert.deepEqual(Object.keys(f.window.__komaFetch), [])
  }
  let sends = 0
  const empty = fetchBridgeFixture(async () => { sends++; return new Response(null, { status: 204 }) })
  empty.bridge.attach(empty.controller, 'source.one', address, agent, 1)
  empty.bridge.markReady('source.one', address, agent, 1)
  const head = await empty.bridge.request('source.one', { url: address, method: 'HEAD', headers: {},
    responseKind: 'bodyRef', onResponseChunk: () => assert.fail('empty HEAD has no chunk') }, agent, 1, () => true)
  assert.equal(head.status, 204)
  for (const data of [{ body: '中'.repeat(349526) }, { requestBytes: new ArrayBuffer(1048577) }]) {
    const rejected = await empty.bridge.request('source.one', { url: address, method: 'POST', headers: {}, ...data }, agent, 1, () => true)
    assert.equal(rejected.error, 'request_too_large')
    assert.equal(rejected.attempted, false)
  }
  assert.equal(sends, 1, 'oversized text and bytes never send')
  const oversized = fetchBridgeFixture(async () => new Response(new Uint8Array(1048577)))
  oversized.bridge.attach(oversized.controller, 'source.one', address, agent, 1)
  oversized.bridge.markReady('source.one', address, agent, 1)
  const rejected = await oversized.bridge.request('source.one', { url: address, method: 'GET', headers: {},
    responseKind: 'bodyBytes' }, agent, 1, () => true)
  assert.equal(rejected.error, 'response_too_large')
  assert.equal(rejected.attempted, true)
  let live = true, binarySends = 0, callbacks = 0
  const cancelled = fetchBridgeFixture(async () => { binarySends++; return new Response(null, { status: 204 }) })
  const execute = cancelled.controller.runJavaScript
  cancelled.controller.runJavaScript = async script => {
    const raw = await execute(script)
    if (++callbacks === 2) live = false // the first upload chunk staged; fetch has not started
    return raw
  }
  cancelled.bridge.attach(cancelled.controller, 'source.one', address, agent, 1)
  cancelled.bridge.markReady('source.one', address, agent, 1)
  const cancelledUpload = await cancelled.bridge.request('source.one', { url: address, method: 'POST', headers: {},
    requestBytes: upload.buffer }, agent, 1, () => live)
  assert.equal(cancelledUpload.error, 'source_request_cancelled')
  assert.equal(binarySends, 0)
  assert.deepEqual(Object.keys(cancelled.window.__komaFetchJobs), [])
  let lateScript, lateLive = true, delayedSends = 0
  const delayed = fetchBridgeFixture(async () => { delayedSends++; return new Response('late') })
  const run = delayed.controller.runJavaScript
  delayed.controller.runJavaScript = async script => {
    if (lateScript === undefined) {
      lateScript = script; lateLive = false
      return new Promise(() => {}) // submission accepted; execution/callback arrives after retirement
    }
    return run(script)
  }
  delayed.bridge.attach(delayed.controller, 'source.one', address, agent, 1)
  delayed.bridge.markReady('source.one', address, agent, 1)
  const late = await delayed.bridge.request('source.one', { url: address, method: 'POST', headers: {}, body: 'only=once' },
    agent, 1, () => lateLive)
  assert.equal(late.error, 'source_request_cancelled')
  await run(lateScript)
  assert.equal(delayedSends, 0, 'a retired initial script cannot start a late fetch')
  assert.deepEqual(Object.keys(delayed.window.__komaFetchJobs ?? {}), [])
})

test('Web BodyRef transport returns real errors and closes partial bodies without a native resend', async () => {
  for (const terminal of ['http-error', 'cancel', 'replace', 'timeout', 'sink-error', 'stream-error', 'empty']) {
    const f = fixture(); f.changeEntry(entry => ({ ...entry, websitePolicy: { webFetchBridge: true } })); f.grant()
    const buffers = new Map(), closed = [], expected = Buffer.from([0, 255, 128, 137, 80, 78, 71])
    let live = true, sends = 0, release
    const bodyHost = {
      available: () => true,
      create: () => { buffers.set('body', []); return { id: 'body', length: 0 } },
      append: (_scope, id, data) => {
        buffers.get(id).push(Buffer.from(data)); release?.()
        if (terminal === 'cancel') live = false
        if (terminal === 'replace') f.grant()
        if (terminal === 'sink-error') throw Error('body_limit_exceeded')
      },
      close: (_scope, id) => { closed.push(id); buffers.delete(id) },
    }
    const web = fetchBridgeFixture(async () => {
      sends++
      if (terminal === 'empty') return new Response(null, { status: 204 })
      if (terminal === 'timeout') {
        let first = true
        return { status: 200, headers: new Headers(), body: { getReader: () => ({ read: async () => {
          if (first) { first = false; return { value: expected, done: false } }
          return new Promise(() => {}) // deliberately ignores abort, as a late browser task might
        } }) } }
      }
      if (terminal === 'stream-error') {
        let sent = false
        return new Response(new ReadableStream({ async pull(controller) {
          if (!sent) { sent = true; controller.enqueue(expected); return }
          await new Promise(done => { release = done }); controller.error(Error('actual body read failed'))
        } }))
      }
      return new Response(expected, { status: 403, headers: { 'cf-mitigated': 'challenge' } })
    })
    const origin = 'https://site.invalid/', revision = f.store.requestContext(f.identity(), origin).authorizationRevision
    web.bridge.attach(web.controller, 'source.one', origin, 'ActualWebViewUA', revision)
    web.bridge.markReady('source.one', origin, 'ActualWebViewUA', revision)
    const privateHost = Object.create(f.privateHost)
    privateHost.callIsActive = () => live
    const result = await f.http([], JSON.stringify({ ...f.identity(), privateCallId: 'call' }),
      { method: terminal === 'empty' ? 'HEAD' : 'GET', webFetch: { version: 1 }, responseKind: 'bodyRef', timeoutMs: 1000 }, { bridge: web.bridge, bodyHost, privateHost })
    assert.equal(sends, 1)
    assert.equal(result.calls.length, 0, 'attempted Web image is never fetched again natively')
    if (['http-error', 'empty'].includes(terminal)) {
      assert.equal(result.result.status, terminal === 'empty' ? 204 : 403)
      assert.equal(result.result.bodyRef.length, terminal === 'empty' ? 0 : expected.length)
      if (terminal === 'http-error') {
        assert.equal(result.result.accessSignal, 'challenge_required')
        assert.deepEqual(Buffer.concat(buffers.get('body')), expected)
      }
      assert.deepEqual(closed, [])
    } else {
      assert.equal(result.result.error.code, ['cancel', 'replace'].includes(terminal) ? 'source_request_cancelled' :
        terminal === 'timeout' ? 'timeout' :
        terminal === 'sink-error' ? 'body_limit_exceeded' : 'network_error')
      assert.deepEqual(closed, ['body'])
      assert.equal(buffers.size, 0)
    }
    assert.deepEqual(Object.keys(web.window.__komaFetchJobs), [])
  }
  const native = fixture(); native.changeEntry(entry => ({ ...entry, websitePolicy: { webFetchBridge: true } })); native.grant()
  let streams = 0
  const privateHost = Object.create(native.privateHost); privateHost.callIsActive = () => true
  const result = await native.http([], JSON.stringify({ ...native.identity(), privateCallId: 'native-call' }),
    { method: 'GET', responseKind: 'bodyRef' }, {
      privateHost, bodyHost: { available: () => true },
      bridge: { availableFor: () => true, request: async () => assert.fail('plain Native BodyRef must not select Web'),
        fetch: async () => assert.fail('Native BodyRef must not enter legacy text bridge') },
      bodyStream: async (_request, target, _options, scope, current) => {
        streams++; assert.equal(target, 'https://site.invalid/a'); assert.equal(scope.callId, 'native-call'); assert.equal(current(), true)
        return { status: 206, headers: {}, bodyRef: { id: 'native-body', length: 3 } }
      },
    })
  assert.equal(streams, 1)
  assert.equal(result.result.status, 206)
  assert.equal(result.result.bodyRef.id, 'native-body')
})

test('Web transport composes inline/ref uploads with inline byte responses and rejects oversized refs before send', async () => {
  for (const mode of ['inline', 'ref', 'oversized-ref']) {
    const f = fixture(); f.changeEntry(entry => ({ ...entry, websitePolicy: { webFetchBridge: true } })); f.grant()
    const expected = Buffer.from([0, 255, 128, 0, 137])
    let sends = 0, reads = 0
    const web = fetchBridgeFixture(async (url, options) => {
      sends++
      assert.deepEqual(Buffer.from(await new Request(url, options).arrayBuffer()), expected)
      return new Response(expected, { status: 200 })
    })
    const origin = 'https://site.invalid/', revision = f.store.requestContext(f.identity(), origin).authorizationRevision
    web.bridge.attach(web.controller, 'source.one', origin, 'ActualWebViewUA', revision)
    web.bridge.markReady('source.one', origin, 'ActualWebViewUA', revision)
    const privateHost = Object.create(f.privateHost); privateHost.callIsActive = () => true
    const bodyHost = { bytes: (_scope, id, limit) => {
      reads++; assert.equal(id, 'input'); assert.equal(limit, 1048576)
      if (mode === 'oversized-ref') throw Error('request_too_large')
      return Uint8Array.from(expected).buffer
    } }
    const request = { method: 'POST', responseKind: 'bodyBytes', webFetch: { version: 1 },
      ...(mode === 'inline' ? { requestBytes: expected.toString('base64') } : { requestBodyRef: 'input' }) }
    const result = await f.http([], JSON.stringify({ ...f.identity(), privateCallId: 'call' }), request,
      { bridge: web.bridge, bodyHost, privateHost })
    assert.equal(result.calls.length, 0)
    assert.equal(reads, mode === 'inline' ? 0 : 1)
    assert.equal(sends, mode === 'oversized-ref' ? 0 : 1)
    if (mode === 'oversized-ref') assert.equal(result.result.error.code, 'request_too_large')
    else {
      assert.equal(result.result.status, 200)
      assert.equal(result.result.bodyText, '')
      assert.equal(result.result.bodyBase64, expected.toString('base64'))
    }
  }
})

test('Web GET denial retains its causal URL and consumes only its own verified document once', async () => {
  for (const challenge of [false, true]) {
    const f = fixture(); f.changeEntry(entry => ({ ...entry,
      websitePolicy: { webFetchBridge: true, renderedDocumentFallback: true } })); f.grant()
    const url = 'https://site.invalid/a', source = 'source.one', agent = 'ActualWebViewUA'
    const handle = f.guards.newSourceRuntimeOperationGuardId()
    const release = f.guards.registerSourceRuntimeOperationGuard(handle, () => true)
    let sends = 0
    const web = fetchBridgeFixture(async () => { sends++; return new Response('denied', { status: 403,
      headers: challenge ? { 'cf-mitigated': 'challenge' } : {} }) })
    const ready = () => {
      const revision = f.store.requestContext(f.identity(), url).authorizationRevision
      web.bridge.attach(web.controller, source, url, agent, revision)
      web.bridge.markReady(source, url, agent, revision)
    }
    ready()
    const context = JSON.stringify({ ...f.identity(), operationGuardId: handle })
    const request = { url, method: 'GET', webFetch: { version: 1 }, wantChallengeRequestId: 'document' }
    try {
      const result = await f.http([], context, request, { bridge: web.bridge,
        afterInitial: async ({ transport, execute, initial }) => {
          assert.equal(initial.accessSignal, challenge ? 'challenge_required' : undefined)
          assert.equal(typeof initial.challengeRequestId, 'string')
          transport.selectSourceRejectedRequest(source, handle, initial.challengeRequestId)
          assert.equal(transport.sourceRejectedRequestUrl(source, handle), url)
          const pending = f.store.begin(f.registry, source, url)
          assert.equal(transport.stageSourceWebDocument(source, pending.sessionId, handle,
            'https://site.invalid/wrong', '<main>wrong URL</main>'), false)
          assert.equal(transport.stageSourceWebDocument(source, pending.sessionId, handle,
            url, '<main>actual verified document</main>'), true)
          f.store.complete(source, pending.sessionId, url, agent); ready()
          const once = JSON.parse(await execute(JSON.stringify(request), context))
          const again = JSON.parse(await execute(JSON.stringify(request), context))
          return { once, again }
        } })
      assert.equal(result.result.status, 403)
      assert.equal(result.after.once.bodyText, '<main>actual verified document</main>')
      assert.equal(result.after.once.networkPerformed, false)
      assert.equal(result.after.again.status, 403)
      assert.equal(sends, 2, 'the successful handoff never fetches again; next call does')
      assert.equal(result.calls.length, 0)
    } finally { release() }
  }
})

test('declared document readiness completes before subresources but retires on navigation', async () => {
  const input = fs.readFileSync(path.join(base, '../components/SourceWebSessionSheet.ets'), 'utf8')
    .replace('export struct SourceWebSessionSheet', 'export class SourceWebSessionSheet')
  const ast = ts.createSourceFile('sheet.ts', input, ts.ScriptTarget.Latest, true)
  const owner = ast.statements.find(n => ts.isClassDeclaration(n) && n.name?.text === 'SourceWebSessionSheet')
  const names = ['isCurrent', 'pageVisible', 'renderedDocumentReady', 'autoCompleteRenderedDocument']
  const actual = 'export class Sheet { ' + names.map(name => owner.members.find(n => n.name?.text === name).getText(ast)).join('\n') + ' }'
  const exports = {}
  new Function('exports', 'appSourceRuntimeRegistry', 'renderedDocumentReadySelector', 'sourceWebOrigin',
    ts.transpileModule(actual, { compilerOptions: { module: ts.ModuleKind.CommonJS } }).outputText)(exports,
    { lookup: () => ({ entry: { websitePolicy: { selector: '.ready' } } }) }, policy => policy.selector, value => new URL(value).origin)
  const setup = (readyState, marker) => {
    const sheet = new exports.Sheet(), completed = [], address = 'https://site.invalid/catalog'
    const document = { readyState, querySelector: () => marker ? {} : null }
    Object.assign(sheet, { mode: 'challenge', params: { url: address, sourceSession: { sourceId: 'one', sessionId: 'verified' } },
      active: true, epoch: 1, pageRevision: 1, pageUrl: address, loading: true, pageFailed: false,
      completing: false, completed: false, autoRetryStarted: false, autoDocumentAttempt: 0, webTokenStorageKey: '',
      updateNavState() {}, delay: async () => {}, completeSourceSession: async (...args) => completed.push(args),
      controller: { runJavaScript: async script => JSON.stringify(vm.runInNewContext(script, { document })) } })
    return { sheet, completed, address, document }
  }
  for (const [state, marker] of [['loading', true], ['interactive', false]]) {
    const f = setup(state, marker)
    await f.sheet.autoCompleteRenderedDocument(1, 'one', 'verified', true)
    assert.equal(f.completed.length, 0)
    assert.equal(f.sheet.loading, true)
  }
  const early = setup('interactive', true)
  early.sheet.pageVisible({ url: early.address })
  await new Promise(resolve => setImmediate(resolve))
  assert.deepEqual(early.completed, [[true, false, false, true]])
  assert.equal(early.sheet.loading, false)
  const delayed = setup('loading', true)
  let elapsed = 0
  delayed.sheet.delay = async milliseconds => {
    elapsed += milliseconds
    if (elapsed >= 3000) delayed.document.readyState = 'interactive'
  }
  await delayed.sheet.autoCompleteRenderedDocument(1, 'one', 'verified', true)
  assert.deepEqual(delayed.completed, [[true, false, false, true]])
  const stale = setup('interactive', true)
  const pending = stale.sheet.autoCompleteRenderedDocument(1, 'one', 'verified', true)
  stale.sheet.pageRevision += 1
  await pending
  assert.equal(stale.completed.length, 0)
  const login = setup('interactive', true)
  login.sheet.mode = 'login'
  await login.sheet.autoCompleteRenderedDocument(1, 'one', 'verified', true)
  assert.equal(login.completed.length, 0)
})

test('automatic health traffic waits before a cold Web request and leaves direct requests immediate', async () => {
  const f = fixture()
  f.changeEntry(entry => ({ ...entry, websitePolicy: { webFetchBridge: true } }))
  f.grant()
  let now = 100
  const clock = { now: () => now }
  const scroll = moduleFrom('../state/RootScrollActivity', () => ({ systemDateTime: {
    TimeType: { STARTUP: 0 }, getUptime: clock.now,
  } }))
  const timers = []
  const trace = []
  const { SourceWebFetchBridge } = moduleFrom('SourceWebFetchBridge', name => {
    if (name === '../state/RootScrollActivity') return scroll
    if (name === '@kit.PerformanceAnalysisKit') return { hiTraceMeter: {
      traceByValue: (_name, value) => trace.push(value),
    } }
    if (name === './SourceWebSessionStore') return f.api
    return {}
  }, { Date: clock, setTimeout: (callback, delay) => { timers.push({ callback, delay }) } })
  const bridge = new SourceWebFetchBridge()
  const prepares = []
  bridge.prepare = async (_id, _url, _agent, _revision, current) => {
    if (current()) prepares.push(now)
    return false
  }
  const send = context => f.http([response(200)], JSON.stringify(context), {
    method: 'POST', body: 'test=one', webFetch: { version: 1 },
  }, { bridge, clock })
  scroll.noteRootScroll()
  await send(f.identity())
  assert.deepEqual(prepares, [100])
  const guardId = f.guards.newSourceRuntimeOperationGuardId()
  let current = true
  const release = f.guards.registerSourceRuntimeOperationGuard(guardId, () => current)
  const unmark = f.guards.markAutomaticSourceProbe(guardId, true)
  const automatic = send({ ...f.identity(), operationGuardId: guardId })
  await new Promise(setImmediate)
  assert.deepEqual(prepares, [100])
  now += 60
  scroll.noteRootTouch()
  const first = timers.shift()
  now = 100 + first.delay
  first.callback()
  await new Promise(setImmediate)
  assert.deepEqual(prepares, [100])
  const next = timers.shift()
  now += next.delay
  next.callback()
  await automatic
  assert.deepEqual(prepares, [100, now])
  assert.deepEqual(trace, [now - 100])
  scroll.noteRootScroll()
  const cancelled = send({ ...f.identity(), operationGuardId: guardId })
  await new Promise(setImmediate)
  current = false
  const pending = timers.shift()
  now += pending.delay
  pending.callback()
  const stopped = await cancelled
  assert.equal(stopped.result.error.code, 'source_request_cancelled')
  assert.equal(stopped.calls.length, 0)
  assert.equal(prepares.length, 2)
  unmark()
  release()
})

test('bridge preparation rechecks authorization before issuing a page fetch', async () => {
  for (const action of ['revoke', 'replace']) {
    const f = fixture()
    f.changeEntry(entry => ({ ...entry, websitePolicy: { webFetchBridge: true } }))
    f.grant()
    let ready = false, fetches = 0, preparations = 0
    const bridge = { availableFor: () => ready, detach: () => { ready = false },
      prepare: async () => {
        preparations++
        if (action === 'revoke') f.store.revoke('source.one')
        else f.grant()
        ready = true
        return true
      }, fetch: async () => { fetches++; return { status: 200, body: 'stale authorization body' } } }
    const result = await f.http([response(200)], JSON.stringify(f.identity()), {}, { bridge })
    assert.equal(preparations, 1)
    assert.equal(fetches, 0)
    assert.equal(result.result.bodyText, 'public-body')
  }
})

test('legacy GET and Web POST share the declared rate window and unused reservations transfer without a second debit', async () => {
  const setup = () => {
    const f = fixture(), sends = [], waits = []
    let now = 0, admissions = 0, afterAdmission = () => {}
    const clock = { now: () => now }
    const timer = (callback, ms) => { now += ms; waits.push(ms); callback(); return 0 }
    const actual = moduleFrom('SourceRequestPolicy', () => ({ url: { URL } }), { Date: clock, setTimeout: timer })
    const policy = { waitForSourceRequestSlot: async (...args) => {
      await actual.waitForSourceRequestSlot(...args); admissions++; afterAdmission()
    } }
    f.changeEntry(entry => ({ ...entry, websitePolicy: { webFetchBridge: true },
      requestLimits: [{ group: 'shared', hosts: ['site.invalid'], permits: 2, periodMs: 1000 }] }))
    f.grant()
    return { f, sends, waits, clock, timer, policy, now: () => now, admissions: () => admissions,
      afterAdmission: callback => { afterAdmission = callback } }
  }
  const shared = setup()
  const ready = { availableFor: () => true,
    fetch: async () => { shared.sends.push(['GET', shared.now()]); return { status: 200, body: 'legacy' } },
    request: async (_source, request) => { shared.sends.push([request.method, shared.now()]); return { attempted: true, status: 200, body: 'modern' } } }
  for (const method of ['GET', 'POST', 'GET']) {
    const result = await shared.f.http([], JSON.stringify(shared.f.identity()),
      { method, ...(method === 'POST' ? { body: 'form=one', webFetch: { version: 1 } } : {}) },
      { bridge: ready, policy: shared.policy, clock: shared.clock, setTimeout: shared.timer })
    assert.equal(result.calls.length, 0)
    assert.equal(result.result.bodyText, method === 'GET' ? 'legacy' : 'modern')
  }
  assert.deepEqual(shared.sends, [['GET', 0], ['POST', 0], ['GET', 1000]])
  assert.deepEqual(shared.waits, [1000])
  assert.equal(shared.admissions(), 3)

  for (const [method, initiallyReady] of [['GET', true], ['POST', true], ['GET', false], ['POST', false]]) {
    const s = setup(); let available = initiallyReady, fetches = 0
    s.afterAdmission(() => { available = false })
    const bridge = { availableFor: () => available, prepare: async () => false, detach: () => { available = false },
      fetch: async () => { fetches++; throw Error('must not fetch after readiness changes') },
      request: async () => { fetches++; throw Error('must not POST after readiness changes') } }
    const result = await s.f.http([response(200)], JSON.stringify(s.f.identity()),
      { method, ...(method === 'POST' ? { body: 'form=one', webFetch: { version: 1 } } : {}) },
      { bridge, policy: s.policy, clock: s.clock, setTimeout: s.timer })
    assert.equal(fetches, 0)
    assert.equal(result.calls.length, 1)
    assert.equal(s.admissions(), 1, 'a reserved but unused Web slot belongs to the native send')
  }

  const retried = setup(); let readyAgain = true
  const retryBridge = { availableFor: () => readyAgain, detach: () => { readyAgain = false },
    prepare: async () => { readyAgain = true; return true },
    fetch: async () => { retried.sends.push(retried.now()); return retried.sends.length === 1 ? undefined : { status: 200, body: 'retry' } } }
  const result = await retried.f.http([], JSON.stringify(retried.f.identity()), {},
    { bridge: retryBridge, policy: retried.policy, clock: retried.clock, setTimeout: retried.timer })
  assert.equal(result.result.bodyText, 'retry')
  assert.equal(result.calls.length, 0)
  assert.equal(retried.sends.length, 2)
  assert.equal(retried.admissions(), 2, 'each actually attempted legacy GET retains the normal per-send rule')
})

test('package identity keeps legacy bytes and only new declarations extend their own installed identity', () => {
  const f = fixture(), old = f.registry.lookup('source.one').entry
  const expected = JSON.stringify([old.sourceId, old.manifestVersion, old.wasmPath, JSON.stringify(old.webSessionOrigins.slice().sort())])
  assert.equal(f.api.sourceWebPackageIdentity(old), expected)
  assert.equal(f.api.sourceWebPackageIdentity({ ...old, requiredImageDecodes: [] }), expected)
  const required = f.api.sourceWebPackageIdentity({ ...old, requiredImageDecodes: ['jm_stripes_v1'] })
  assert.notEqual(required, expected)
  const auth = { kind: 'web', loginUrl: 'https://site.invalid/login', userAgent: 'Fixed-UA' }
  assert.notEqual(f.api.sourceWebPackageIdentity({ ...old, authentication: auth }), expected)
  assert.notEqual(f.api.sourceWebPackageIdentity({ ...old, authentication: auth }),
    f.api.sourceWebPackageIdentity({ ...old, authentication: { ...auth, userAgent: 'Different-UA' } }))
  assert.equal(f.api.sourceWebPackageIdentity(old), expected)
})

test('cancelled credential transaction cannot publish a late Asset index or replace the prior private session', async () => {
  const f = credentialFixture(), initial = f.begin()
  const owned = await f.rpc(initial.scope, 'begin')
  const saved = await f.rpc(initial.scope, 'commit', { lease: owned.lease, value: 'prior-private-state' })
  assert.equal(saved.ok, true); f.host.finishCall(initial.call.id)
  let current = true
  const grant = f.host.grantCredentials(f.identity.sourceId, f.identity.packageIdentity, 'https://login.invalid',
    'authenticate', 'sample-user', 'unit-test-password', () => current)
  const login = f.begin({ credentialGrantId: grant })
  assert.equal((await f.rpc(login.scope, 'invalidate', { versionTag: saved.versionTag })).ok, false)
  const owner = await f.rpc(login.scope, 'begin', { replaceVersionTag: saved.versionTag })
  assert.equal(owner.state, 'owner')
  let release, staged
  const waiting = new Promise(resolve => { staged = resolve })
  f.setBeforeWrite(async attrs => {
    const value = Buffer.from(attrs.get('secret')).toString('utf8')
    if (value.startsWith('{"format":"private-v1"')) {
      f.setBeforeWrite(undefined)
      staged(); await new Promise(resolve => { release = resolve })
    }
  })
  const commit = f.rpc(login.scope, 'commit', { lease: owner.lease, value: 'candidate-private-state' })
  await waiting; current = false; release()
  assert.equal((await commit).ok, false); f.host.finishCall(login.call.id)
  f.setBeforeWrite(undefined)
  const readback = f.begin(), result = await f.rpc(readback.scope, 'begin')
  assert.equal(result.state, 'ready', 'canceled login must retain its previously usable session')
  assert.equal(result.value, 'prior-private-state')
  f.host.finishCall(readback.call.id)
})

test('ordinary private replacement preserves the prior generation on cancel, abort and storage failure', async () => {
  for (const failure of ['before', 'chunk', 'storage', 'abort']) {
    const f = credentialFixture(), seed = f.begin(), lease = await f.rpc(seed.scope, 'begin')
    const prior = await f.rpc(seed.scope, 'commit', { lease: lease.lease, value: 'prior-cache' })
    f.host.finishCall(seed.call.id)
    const update = f.begin(); let active = true
    const replacement = await f.rpc(update.scope, 'begin', { replaceVersionTag: prior.versionTag })
    assert.equal(replacement.state, 'owner', 'ordinary live calls may replace only their current version')
    if (failure === 'abort') assert.equal((await f.rpc(update.scope, 'abort', { lease: replacement.lease })).ok, true)
    else {
      if (failure === 'before') active = false
      if (failure === 'chunk') f.setBeforeWrite(async () => { active = false })
      if (failure === 'storage') f.setBeforeWrite(async () => { throw Error('unavailable') })
      assert.equal((await f.rpc(update.scope, 'commit', { lease: replacement.lease, value: 'new-cache' }, () => active)).ok, false)
    }
    f.setBeforeWrite(undefined); f.host.finishCall(update.call.id)
    const reader = f.begin(), retained = await f.rpc(reader.scope, 'begin')
    assert.equal(retained.state, 'ready'); assert.equal(retained.value, 'prior-cache')
    assert.equal(retained.versionTag, prior.versionTag); f.host.finishCall(reader.call.id)
  }
})

test('private replacement uses a compare-and-swap generation and cannot borrow another installation', async () => {
  const f = credentialFixture(), seed = f.begin(), lease = await f.rpc(seed.scope, 'begin')
  const old = await f.rpc(seed.scope, 'commit', { lease: lease.lease, value: 'old' }); f.host.finishCall(seed.call.id)
  const wrong = f.begin({ packageIdentity: 'other-installation' })
  assert.equal((await f.rpc(wrong.scope, 'begin', { replaceVersionTag: old.versionTag })).error.code, 'stale_version')
  f.host.finishCall(wrong.call.id)
  const update = f.begin(), owned = await f.rpc(update.scope, 'begin', { replaceVersionTag: old.versionTag })
  const invalidator = f.begin()
  assert.equal((await f.rpc(invalidator.scope, 'invalidate', { versionTag: old.versionTag })).ok, true)
  assert.equal((await f.rpc(update.scope, 'commit', { lease: owned.lease, value: 'obsolete' })).error.code, 'stale_version')
  await f.rpc(update.scope, 'abort', { lease: owned.lease }); f.host.finishCall(update.call.id)
  const fresh = await f.rpc(invalidator.scope, 'begin')
  const next = await f.rpc(invalidator.scope, 'commit', { lease: fresh.lease, value: 'current' })
  const replacement = await f.rpc(invalidator.scope, 'begin', { replaceVersionTag: next.versionTag })
  assert.equal((await f.rpc(invalidator.scope, 'commit', { lease: replacement.lease, value: 'replaced' })).ok, true)
  assert.equal((await f.rpc(invalidator.scope, 'begin', { replaceVersionTag: next.versionTag })).error.code, 'stale_version')
  assert.equal((await f.rpc(invalidator.scope, 'begin')).value, 'replaced')
  f.host.finishCall(invalidator.call.id)
})

function privateUninstallFixture(f, failure, migrated = false) {
  const { SOURCE_SETTINGS_PATH, SOURCE_FILTERS_PATH } = moduleFrom('SourcePreferencePersistence', () => ({}))
  const filesDir = '/scope'
  const settingsPath = path.join(filesDir, SOURCE_SETTINGS_PATH)
  const filtersPath = path.join(filesDir, SOURCE_FILTERS_PATH)
  const files = new Map([[settingsPath, 'settings-original'], [filtersPath, 'filters-original'],
    ['/scope/registry.json', 'registry-original']])
  const persistence = {
    database: () => migrated ? files : undefined,
    readSnapshot: key => files.get(key),
    restoreSnapshot: (key, content) => content === undefined ? files.delete(key) : files.set(key, content),
  }
  const config = moduleFrom('SourceConfigurationDatabases', () => ({
    SOURCE_SETTINGS_PATH, SOURCE_FILTERS_PATH, sourceSettingsPersistence: persistence,
    sourceFilterPersistence: persistence, appSourceSettingsStore: { invalidateCachedDocument() {} },
  }))
  let entry = { sourceId: f.identity.sourceId, archivePath: '/scope/exact-package/source.koma' }, packagePresent = true
  const globals = { SourcePrivateSessionHost: f.host, sourceWebPackageIdentity: () => f.identity.packageIdentity,
    BackupRestoreActivity: { runWrite: fn => fn() }, appSourceSettingObservationStore: { withSourceRemoved: (_id, fn) => fn() },
    appSourceRuntimeRegistry: { lookup: () => ({ entry }), remove: () => { entry = undefined } },
    appSourceSettingsStore: { exportAll() {}, invalidateCachedDocument() {}, removeSource() {
      files.set(settingsPath, 'changed-settings'); if (failure === 'settings') throw Error('disk failed') } },
    appSourceFilterPreferencesStore: { exportAll() {}, removeSource() {
      files.set(filtersPath, 'changed-filters'); if (failure === 'filters') throw Error('disk failed') } },
    persistInstalledSources: () => { if (failure === 'registry') throw Error('atomic registry write failed'); files.set('/scope/registry.json', 'registry-removed') },
    ...config, SOURCE_SETTINGS_PATH, SOURCE_FILTERS_PATH, joinSourceRuntimePath: path.join,
    fs: { accessSync: key => { assert.equal(migrated, false); return files.has(key) },
      readTextSync: key => files.get(key), unlinkSync: key => files.delete(key) },
    writeAppTextFile: (path, value) => files.set(path, value), appSourceWebSessionStore: { revoke() {} },
    clearSourceRuntimeDiagnostic() {}, SourceRuntimeStateBridge: { notifyChanged() {} }, DiagnosticLogger: { info() {} },
    removeAppSourcePackageDir: async () => { packagePresent = false } }
  const source = declarations('sourceRuntime/SourceRuntimeAppRegistry', ['sourceRemovePreferenceImages', 'restoreSourceRemovePreferences', 'remove'])
  const out = {}; new Function('exports', ...Object.keys(globals), ts.transpileModule(source,
    { compilerOptions: { module: ts.ModuleKind.CommonJS } }).outputText)(out, ...Object.values(globals))
  return { files, settingsPath, remove: () => out.remove({ filesDir }, f.identity.sourceId), hasEntry: () => entry !== undefined,
    replaceEntry: () => { entry = { ...entry, archivePath: '/scope/new-install/source.koma' } },
    packagePresent: () => packagePresent }
}

test('ordinary uninstall deletes only its exact current private scope and rolls back Asset/public failures', async () => {
  for (const failure of ['none', 'root', 'chunk', 'ignored-delete', 'settings', 'filters', 'registry']) {
    const f = credentialFixture()
    const save = async extra => { const call = f.begin(extra), owner = await f.rpc(call.scope, 'begin')
      const saved = await f.rpc(call.scope, 'commit', { lease: owner.lease, value: 'synthetic-cache'.repeat(150) })
      f.host.finishCall(call.call.id); return saved }
    const prior = await save(); await save({ sourceId: 'other-source' }); await save({ packageIdentity: 'other-install' })
    const snapshot = new Map([...f.assets].map(([key, attrs]) => [key, Buffer.from(attrs.get('secret')).toString('hex')]))
    const publicFiles = privateUninstallFixture(f, failure)
    const initialFiles = [...publicFiles.files]
    let removed = 0
    f.setBeforeRemove(async () => {
      removed++
      if (failure === 'ignored-delete') return false
      if ((failure === 'root' && removed === 1) || (failure === 'chunk' && removed === 2)) throw Error('Asset failed')
    })
    if (failure === 'none') {
      assert.equal(await publicFiles.remove(), true); assert.equal(publicFiles.hasEntry(), false)
      assert.equal(publicFiles.packagePresent(), false); assert(f.assets.size < snapshot.size)
      const fresh = f.begin(); assert.equal((await f.rpc(fresh.scope, 'begin')).state, 'owner'); f.host.finishCall(fresh.call.id)
    } else {
      await assert.rejects(publicFiles.remove(), /source_remove_(?:private_delete_failed|commit_failed)/)
      assert.equal(publicFiles.hasEntry(), true); assert.equal(publicFiles.packagePresent(), true)
      assert.deepEqual([...publicFiles.files], initialFiles)
      assert.deepEqual(new Map([...f.assets].map(([key, attrs]) => [key, Buffer.from(attrs.get('secret')).toString('hex')])), snapshot)
      const read = f.begin(); assert.equal((await f.rpc(read.scope, 'begin')).versionTag, prior.versionTag); f.host.finishCall(read.call.id)
    }
    for (const extra of [{ sourceId: 'other-source' }, { packageIdentity: 'other-install' }]) {
      const other = f.begin(extra); assert.equal((await f.rpc(other.scope, 'begin')).state, 'ready'); f.host.finishCall(other.call.id)
    }
  }
})

test('uninstall retires an in-flight private commit before deleting its last published generation', async () => {
  for (const phase of ['chunk', 'manifest']) {
    const f = credentialFixture(), seed = f.begin(), first = await f.rpc(seed.scope, 'begin')
    const prior = await f.rpc(seed.scope, 'commit', { lease: first.lease, value: 'prior' }); f.host.finishCall(seed.call.id)
    const pending = f.begin(), owned = await f.rpc(pending.scope, 'begin', { replaceVersionTag: prior.versionTag })
    let entered, release; const staged = new Promise(resolve => { entered = resolve })
    f.setBeforeWrite(async attrs => {
      const root = Buffer.from(attrs.get('secret')).toString().startsWith('{"format":"private-v1"')
      if ((phase === 'manifest') !== root) return
      f.setBeforeWrite(undefined); entered(); await new Promise(resolve => { release = resolve })
    })
    const committing = f.rpc(pending.scope, 'commit', { lease: owned.lease, value: 'late-value' })
    await staged; let publicCommitted = false
    const removing = f.host.withScopeRemoved(f.identity.sourceId, f.identity.packageIdentity, async () => { publicCommitted = true })
    assert.equal(f.host.callIsActive(pending.scope), false); assert.equal(publicCommitted, false)
    release(); assert.equal((await committing).ok, false); await removing
    assert.equal(publicCommitted, true); assert.equal(f.assets.size, 0)
  }
})

test('uninstall keeps public files on private read failure and reports a failed rollback without broad cleanup', async () => {
  const f = credentialFixture(), seed = f.begin(), owner = await f.rpc(seed.scope, 'begin')
  const saved = await f.rpc(seed.scope, 'commit', { lease: owner.lease, value: 'prior-private-value' }); f.host.finishCall(seed.call.id)
  const original = [...f.assets.keys()], publicFiles = privateUninstallFixture(f)
  f.setBeforeQuery(async () => { throw { code: 201 } })
  await assert.rejects(publicFiles.remove(), /source_remove_private_read_failed/)
  assert.equal(publicFiles.hasEntry(), true); assert.equal(publicFiles.packagePresent(), true)
  assert.deepEqual([...f.assets.keys()], original)
  f.setBeforeQuery(undefined)
  const read = f.begin(); assert.equal((await f.rpc(read.scope, 'begin')).versionTag, saved.versionTag); f.host.finishCall(read.call.id)
  f.setBeforeWrite(async () => { throw Error('restore unavailable') })
  await assert.rejects(f.host.withScopeRemoved(f.identity.sourceId, f.identity.packageIdentity, async () => {
    throw Error('public file commit failed')
  }), /source_remove_private_rollback_failed/)
  assert.equal(publicFiles.hasEntry(), true)
})

test('uninstall snapshots migrated preferences after its Asset wait and cannot remove a replaced entry', async () => {
  for (const replaced of [false, true]) {
    const f = credentialFixture(), seed = f.begin(), owned = await f.rpc(seed.scope, 'begin')
    const prior = await f.rpc(seed.scope, 'commit', { lease: owned.lease, value: 'prior' }); f.host.finishCall(seed.call.id)
    const publicFiles = privateUninstallFixture(f, 'registry', true)
    f.setBeforeRemove(async () => {
      f.setBeforeRemove(undefined)
      if (replaced) publicFiles.replaceEntry()
      else publicFiles.files.set(publicFiles.settingsPath, 'newer-other-source-setting')
    })
    await assert.rejects(publicFiles.remove(), replaced ? /source_remove_source_changed/ : /source_remove_commit_failed/)
    assert.equal(publicFiles.hasEntry(), true); assert.equal(publicFiles.packagePresent(), true)
    if (!replaced) assert.equal(publicFiles.files.get(publicFiles.settingsPath), 'newer-other-source-setting')
    const read = f.begin(); assert.equal((await f.rpc(read.scope, 'begin')).versionTag, prior.versionTag); f.host.finishCall(read.call.id)
  }
})

test('uninstall queue fence rejects old waiting calls after same-identity reinstall and admits a new operation', async () => {
  const f = credentialFixture(), calls = []; let release
  const waiting = new Promise(resolve => { release = resolve })
  const worker = sourceWorkerFixture(async (_fn, request, _bytes, context) => {
    const parsed = JSON.parse(context), scope = { sourceId: parsed.sourceId, packageIdentity: parsed.packageIdentity, callId: parsed.privateCallId }
    calls.push(request)
    if (request === 'first') { await waiting; assert.equal((await f.rpc(scope, 'begin')).ok, false) }
    return request
  }, {}, f.host)
  const context = JSON.stringify(f.identity), bytes = new Uint8Array(1)
  const first = worker.client.executeSourceRequestInWorker('first', bytes, context)
  const queued = worker.client.executeSourceRequestInWorker('old-waiting', bytes, context)
  const rejected = assert.rejects(queued, /search_cancelled/)
  await new Promise(setImmediate)
  await f.host.withScopeRemoved(f.identity.sourceId, f.identity.packageIdentity, async () => {})
  release(); await first; await rejected
  assert.equal(await worker.client.executeSourceRequestInWorker('new-user-operation', bytes, context), 'new-user-operation')
  assert.deepEqual(calls, ['first', 'new-user-operation'])
})

test('authentication service keeps input outside source requests and retires queued or replaced work', async () => {
  const f = credentialFixture(), web = fixture(), calls = []
  const auth = { kind: 'credentials', loginUrl: 'https://login.invalid/auth', credentialStorage: 'private' }
  let entry = { ...f.identity, enabled: true, manifestVersion: '1', authentication: auth, wasmBytes: new Uint8Array([1]) }
  let revision = 'original', alive = true, pause, reply
  const { SourceAuthenticationService } = moduleFrom('SourceAuthenticationService', name => {
    if (name === './SourceAuthenticationDescriptor') return f.descriptor
    if (name === './SourceRuntimeAppRegistry') return { appSourceRuntimeRegistry: { lookup: () => ({ entry }) }, sourceDisplayName: id => id }
    if (name === './SourceRuntimeRegistry') return { sourceRuntimeEntryEnabled: e => e?.enabled === true }
    if (name === './SourceSettingsStore') return { appSourceSettingsStore: { revisionForSource: () => revision, loadForSource: () => ({ public: true }) } }
    if (name === './SourceSettingObservationStore') return { appSourceSettingObservationStore: { snapshotForSource: () => ({}) } }
    if (name === './SourcePrivateSessionHost') return { SourcePrivateSessionHost: f.host }
    if (name === './SourceWebSessionStore') return web.api
    if (name === './SourceHostFeatures') return hostFeatures
    if (name === './SourceRuntimeWorkerClient') return { SourceWorkerPriority: { FOREGROUND: 1 }, executeSourceRequestInWorker: async (raw, wasm, context, _priority, current) => {
      calls.push(raw); if (pause) await pause
      if (!current()) throw Error('cancelled before worker')
      // TaskPool transfers the argument's buffer and invalidates it on the caller thread.
      const workerWasm = structuredClone(wasm, { transfer: [wasm.buffer] })
      assert.deepEqual(Array.from(workerWasm), [1])
      const req = JSON.parse(raw), call = f.host.beginCall(context), scope = { ...JSON.parse(context), callId: call.id }
      try {
        assert.ok(call.id)
        assert.equal(f.host.credentialRequestAllowed(call.id, scope.credentialGrantId, 'https://other.invalid/'), false)
        const expectedUrl = entry.authentication.loginUrls ? reply.authentication.loginUrl : auth.loginUrl
        if (req.operation === 'refresh_authentication') {
          assert.equal((await f.rpc(scope, 'credential_input')).ok, false)
          assert.equal(f.host.credentialRequestAllowed(call.id, scope.credentialGrantId, expectedUrl), true)
          assert.equal(f.host.credentialRequestAllowed(call.id, scope.credentialGrantId, auth.loginUrl), false)
          assert.ok(req.hostFeatures.includes('source_authentication_refresh_v1'))
          return JSON.stringify({ ok: true, operation: req.operation, data: { authenticated: true } })
        }
        if (req.operation === 'authenticate') {
          assert.equal((await f.rpc(scope, 'credential_input')).credentials.password, 'synthetic-password')
          assert.equal(f.host.credentialRequestAllowed(call.id, scope.credentialGrantId, expectedUrl), true)
          if (entry.authentication.loginUrls) assert.equal(f.host.credentialRequestAllowed(call.id, scope.credentialGrantId, auth.loginUrl), false)
        } else {
          assert.equal((await f.rpc(scope, 'credential_input')).ok, false)
          assert.equal(f.host.credentialRequestAllowed(call.id, scope.credentialGrantId, expectedUrl), req.operation === 'logout')
        }
        return JSON.stringify({ ok: true, operation: req.operation, data: req.operation === 'get_authentication' && reply ? reply :
          { authenticated: req.operation === 'authenticate', authentication: auth } })
      } finally { f.host.finishCall(call.id) }
    } }
    if (name === './SourceRequestPolicy') return { configureSourceRequestPolicy() {} }
    if (name === '../model/SourceRuntimeError') return { SourceRuntimeError: class extends Error {} }
    return {}
  })
  const service = new SourceAuthenticationService(entry.sourceId, () => alive)
  assert.equal(await service.run('get_authentication'), false)
  assert.equal(entry.wasmBytes.byteLength, 1, 'opening account settings must preserve the source bytes for the next settings call')
  assert.equal(await service.run('authenticate', 'synthetic-user', 'synthetic-password'), true)
  const reopened = new SourceAuthenticationService(entry.sourceId, () => true)
  assert.deepEqual({ ...reopened.cachedStatus() }, { authenticated: true, loginUrl: auth.loginUrl, needsRefresh: false })
  assert.equal(await service.run('logout'), false)
  assert.equal(new SourceAuthenticationService(entry.sourceId, () => true).cachedStatus()?.authenticated, false)
  const snapshotRevision = revision
  revision = 'different-mirror'
  assert.equal(new SourceAuthenticationService(entry.sourceId, () => true).cachedStatus(), undefined)
  revision = snapshotRevision
  assert(calls.every(raw => !raw.includes('synthetic-user') && !raw.includes('synthetic-password')))
  assert.equal(f.assets.size, 0)
  for (const changed of ['settings', 'installation', 'cancel']) {
    const pending = new SourceAuthenticationService(entry.sourceId, () => alive)
    let release; pause = new Promise(resolve => { release = resolve })
    const run = pending.run('authenticate', 'synthetic-user', 'synthetic-password')
    if (changed === 'settings') revision += 'changed'
    if (changed === 'installation') entry = { ...entry, wasmPath: '/new/source.wasm' }
    if (changed === 'cancel') pending.cancel()
    release(); await assert.rejects(run); pause = undefined
  }
  entry = { ...entry, webSessionOrigins: ['https://site.invalid', 'https://mirror.invalid'],
    authentication: { kind: 'web', loginUrl: 'https://site.invalid/users-login.html', userAgent: 'Declared-UA' } }
  const dynamic = new SourceAuthenticationService(entry.sourceId, () => true)
  reply = { authenticated: false, authentication: { ...entry.authentication, loginUrl: 'https://mirror.invalid/users-login.html' } }
  await dynamic.run('get_authentication'); assert.equal(dynamic.loginUrl, reply.authentication.loginUrl)
  reply.authentication.userAgent = 'Other-UA'; await assert.rejects(dynamic.run('get_authentication'), /invalid_response/)
  reply.authentication = { ...entry.authentication, loginUrl: 'https://undeclared.invalid/users-login.html' }
  await assert.rejects(dynamic.run('get_authentication'), /origin_not_allowed/)

  entry = { ...entry, authentication: { ...auth, credentialStorage: 'memory',
    loginUrls: [auth.loginUrl, 'https://mirror.invalid/auth'], sessionCookieNames: ['session'] } }
  const native = new SourceAuthenticationService(entry.sourceId, () => true)
  await assert.rejects(native.run('authenticate', 'synthetic-user', 'synthetic-password'), /not_allowed/)
  reply.authentication = { ...entry.authentication, loginUrl: 'https://mirror.invalid/auth' }
  await native.run('get_authentication')
  assert.equal(native.loginUrl, reply.authentication.loginUrl)
  reply.refreshNeeded = true
  assert.equal(await native.run('get_authentication'), true)
  assert.deepEqual(calls.slice(-2).map(raw => JSON.parse(raw).operation), ['get_authentication', 'refresh_authentication'])
  assert.equal(native.cachedStatus().authenticated, true)
  assert.equal(await native.run('authenticate', 'synthetic-user', 'synthetic-password'), true)
  reply.authentication = { ...reply.authentication, sessionCookieNames: ['extra'] }
  await assert.rejects(native.run('get_authentication'), /invalid_response/)
  await assert.rejects(native.run('authenticate', 'synthetic-user', 'synthetic-password'), /not_allowed/)
})
function fixture(sdkApiVersion = 23, available = sdkApiVersion >= 26) {
  const disk = new Map(), writes = [], fetched = [], diagnostics = [], configured = []
  const extraEntries = new Map(), cookieReads = [], cookieActions = []
  const guards = moduleFrom('SourceRuntimeOperationGuard', () => ({}))
  let uuid = 0, cookie = 'private-cookie-value', failWrite = false
  let entry = { sourceId: 'source.one', manifestVersion: '1', enabled: true,
    wasmPath: '/app/packages/one/source.wasm', webSessionOrigins: ['https://site.invalid'] }
  const registry = { lookup: id => ({ entry: id === entry.sourceId ? entry : extraEntries.get(id) }) }
  let privateHost
  const mocks = name => {
    if (name === '@kit.ArkTS') return { buffer: { from: (...args) => Buffer.from(...args) }, url: { URL }, util: { generateRandomUUID: () => String(++uuid) } }
    if (name === '@kit.BasicServicesKit') return { deviceInfo: { sdkApiVersion,
      apiAvailable: version => { assert.equal(version, '26.0.0'); return available } } }
    if (name === '@kit.PerformanceAnalysisKit') return { hiTraceMeter: { traceByValue() {} } }
    if (name === '@kit.ArkWeb') return { webview: { WebCookieManager: {
      setLazyInitializeWebEngine: lazy => cookieActions.push(lazy ? 'enable-lazy' : 'disable-lazy'), fetchCookieSync: (...args) => {
      cookieActions.push('read')
      cookieReads.push(args);fetched.push(args[0]); return cookie
    }, configCookieSync: (fullUrl, value, incognito, includeHttpOnly) => {
      configured.push({ fullUrl, value, incognito, includeHttpOnly }); cookie = value.split(';')[0]
    }, saveCookieSync: () => {} } } }
    if (name === '../diagnostics/DiagnosticLogger') return { DiagnosticLogger: { warn: (_category, _event, detail) => diagnostics.push(detail) } }
    if (name === '@kit.CoreFileKit') return { fileIo: { accessSync: p => disk.has(p),
      mkdirSync: p => disk.set(p, ''), readTextSync: p => disk.get(p) } }
    if (name === '../model/AppFileTextPersistence') return { writeAppTextFile: (p, content) => {
      if (failWrite) throw Error('storage unavailable')
      disk.set(p, content); writes.push(content)
    } }
    if (name === './SourceAuthenticationDescriptor') return moduleFrom('SourceAuthenticationDescriptor', mocks)
    if (name === './SourceRequiredImageDecodeDeclaration') return moduleFrom('SourceRequiredImageDecodeDeclaration', () => ({}))
    if (name === './SourcePrivateSessionHost') return { SourcePrivateSessionHost: privateHost }
    if (name === './SourceWebToken') return {}
    if (name === '@kit.AssetStoreKit') return { asset: {} }
    if (name === '../Sha256') return moduleFrom('../Sha256', mocks)
    if (name === '@kit.CryptoArchitectureKit') return { cryptoFramework: {} }
    if (name === './SourceRuntimeRegistry' || name === '@kit.AbilityKit') return {}
    throw Error('unexpected import: ' + name)
  }
  privateHost = moduleFrom('SourcePrivateSessionHost', mocks).SourcePrivateSessionHost
  const api = moduleFrom('SourceWebSessionStore', mocks)
  const store = new api.SourceWebSessionStore()
  store.configure({ filesDir: '/files' }, registry)
  const identity = () => ({ sourceId: entry.sourceId, sourceVersion: entry.manifestVersion,
    packageIdentity: api.sourceWebPackageIdentity(entry), webSessionOrigins: entry.webSessionOrigins })
  const grant = () => {
    const pending = store.begin(registry, entry.sourceId, 'https://site.invalid/verify?not-persisted')
    store.complete(entry.sourceId, pending.sessionId, 'https://site.invalid/done', 'ActualWebViewUA')
  }
  async function http(responses, context, sourceRequest = {}, network = {}) {
    let callback
    const calls = [], instances = [], intercepts = []
    const trace = { info: (_event, detail) => diagnostics.push(detail), warn: (_event, detail) => diagnostics.push(detail), fail: () => {}, finish: (_state, detail) => diagnostics.push(detail) }
    const transport = moduleFrom('SourceRuntimeHttpTransport', name => {
      if (name === './SourceBodyHost') return { SourceBodyHost: network.bodyHost ?? {} }
      if (name === './SourceHttpBodyStream') return { requestSourceBodyStream: network.bodyStream ?? (() => { throw Error('unexpected body stream in legacy fixture') }) }
      if (name === '@kit.ArkTS') return { url: { URL }, util: { TextEncoder: class {
        // Match @ohos.util.d.ts: empty input returns undefined on ArkTS.
        encodeInto(value) { return value.length === 0 ? undefined : new TextEncoder().encode(value) }
      }, Base64Helper: class {
        encodeToStringSync(bytes) { return Buffer.from(bytes).toString('base64') }
        decodeSync(value) { return Uint8Array.from(Buffer.from(value, 'base64')) }
      } } }
      if (name === './SourceHttpCookieJar') return moduleFrom('SourceHttpCookieJar', () => ({ url: { URL } }))
      if (name === './SourceRequestPolicy') return network.policy ?? moduleFrom('SourceRequestPolicy', () => ({ url: { URL } }))
      if (name === './SourceWebSessionStore') return { appSourceWebSessionStore: store, sourceWebOrigin: api.sourceWebOrigin, sourceWebPackageIdentity: api.sourceWebPackageIdentity }
      if (name === './SourceWebChallengeGate') return moduleFrom('SourceWebChallengeGate', () => ({}))
      if (name === './SourceWebFetchBridge') {
        const bridge = network.bridge
        return { sourceWebFetchBridge: typeof bridge?.holdDocument === 'function' ? bridge : {
          availableFor: () => false, holdDocument: () => () => {}, ...bridge,
        } }
      }
      if (name === './SourceRuntimeOperationGuard') return guards
      if (name === './SourceRuntimeAppRegistry') return { appSourceRuntimeRegistry: registry }
      if (name === './SourceRuntimeRegistry') return { sourceRuntimeEntryEnabled: () => true }
      if (name === './SourceSettingsStore') return { appSourceSettingsStore: {} }
      if (name === './SourceWebsitePolicy') return moduleFrom('SourceWebsitePolicy', () => ({ url: { URL } }))
      if (name === './SourceRcpTransport') return moduleFrom('SourceRcpTransport', () => ({}))
      if (name === './SourceDnsBootstrapTransport') return moduleFrom('SourceDnsBootstrapTransport', () => ({}))
      if (name === './SourcePrivateSessionHost') return { SourcePrivateSessionHost: network.privateHost ?? privateHost }
      if (name === './SourceAuthenticationDescriptor') return mocks(name)
      if (name === './NativeSourceRuntime') return { NativeSourceRuntime: {
        configureHttpTransport: fn => { callback = fn; return true },
        sourceBrowserHttp: network.sourceBrowserHttp,
        cancelSourceBrowserHttp: network.cancelSourceBrowserHttp,
      } }
      if (name === '../diagnostics/DiagnosticLogger') return { DiagnosticLogger: { begin: () => trace, info: (_category, _event, detail) => diagnostics.push(detail), warn: (_category, _event, detail) => diagnostics.push(detail) } }
      if (name === '@kit.NetworkKit') return { http: {
        RequestMethod: { GET: 'GET', POST: 'POST', HEAD: 'HEAD' }, HttpDataType: { STRING: 1 },
        InterceptorType: { REDIRECTION: 'REDIRECTION' },
        HttpInterceptorChain: class {
          addChain(chain) {
            if (network.addThrows) throw Error('interceptor setup failed')
            this.chain = chain
            return network.addResult !== false
          }
          apply(request) {
            if (network.applyThrows) throw Error('interceptor setup failed')
            if (network.applyResult === false) return false
            request.chain = this.chain
            return true
          }
        },
        createHttp: () => {
          const listeners = new Map()
          const request = { chain: [], destroyed: false, requestCount: 0, listeners,
            on: (event, callback) => listeners.set(event, callback),
            off: event => { listeners.delete(event); if (network.offFailure) throw Error('listener detach failed') },
            request: async (initialUrl, options) => {
              assert.equal(request.destroyed, false)
              assert.equal(++request.requestCount, 1, 'A HttpRequest must not be reused for another hop')
              let fullUrl = initialUrl
              while (true) {
                calls.push({ fullUrl, options, instance: instances.indexOf(request) })
                if (network.headersBeforeError) listeners.get('headersReceive')?.({ 'Set-Cookie': 'PRIVATE_HEADER' })
                if (network.requestError) throw network.requestError
                const response = await responses.shift()
                if (!response) throw Error('unexpected additional request')
                listeners.get('headersReceive')?.(response.header)
                if ([301, 302, 303, 307, 308].includes(response.responseCode)) {
                  // NetworkKit rejects even the first redirect when the configured maximum is zero.
                  if (options.maxRedirects === 0) throw Object.assign(Error('redirect limit'), { code: 2300047 })
                  let stopped = false
                  for (const interceptor of request.chain) {
                    assert.equal(interceptor.interceptorType, 'REDIRECTION')
                    const continued = await interceptor.interceptorHandle({ url: fullUrl, header: options.header }, response)
                    intercepts.push({ status: response.responseCode, continued })
                    if (!continued) { stopped = true; break }
                  }
                  if (stopped) return response
                  // A missing stop interceptor would send the next request automatically.
                  const key = Object.keys(response.header).find(key => key.toLowerCase() === 'location')
                  fullUrl = new URL(response.header[key], fullUrl).toString()
                  continue
                }
                return response
              }
            }, destroy: () => { request.destroyed = true; if (network.destroyFailure) throw Error('destroy failed') },
          }
          instances.push(request)
          return request
        },
      } }
      if (name === '@kit.BasicServicesKit') return {}
      throw Error('unexpected import: ' + name)
    }, { setInterval, clearInterval, setTimeout: network.setTimeout ?? setTimeout, Uint8Array, ArrayBuffer, ...(network.clock ? { Date: network.clock } : {}) })
    transport.configureSourceRuntimeHttpTransport()
    const result = await callback(JSON.stringify({ url: 'https://site.invalid/a', method: 'GET', ...sourceRequest }), context)
    const after = network.afterInitial === undefined ? undefined :
      await network.afterInitial({ transport, execute: callback, initial: JSON.parse(result) })
    return { calls, instances, intercepts, result: JSON.parse(result), after }
  }
  return { privateHost, api, store, registry, writes, fetched, cookieReads, cookieActions, diagnostics, configured, identity, grant, http, guards,
    addSource: e => extraEntries.set(e.sourceId, e), setWriteFailure: value => { failWrite = value },
    changeEntry: fn => { entry = fn(entry) }, setCookie: value => { cookie = value },
    reload: () => { const next = new api.SourceWebSessionStore(); next.configure({ filesDir: '/files' }, registry); return next } }
}

test('a verified source update keeps Web grants across restart but fences the old package', () => {
  const f = fixture()
  f.grant()
  const before = f.identity()
  const address = 'https://site.invalid/account'
  f.changeEntry(entry => ({ ...entry, manifestVersion: '0.2.0', wasmPath: '/app/new/source.wasm',
    sessionStorageIdentity: before.packageIdentity }))
  const after = f.identity()
  assert.notEqual(after.packageIdentity, before.packageIdentity)
  for (const store of [f.store, f.reload()]) {
    assert.equal(store.requestSession(after, address).userAgent, 'ActualWebViewUA')
    assert.equal(store.requestSession(before, address), undefined)
  }
  f.changeEntry(entry => ({ ...entry, wasmPath: '/app/local/source.wasm', sessionStorageIdentity: undefined }))
  assert.equal(f.store.requestSession(f.identity(), address), undefined)
})

test('the next verified package reads the prior private generation and uninstall retires the shared store', async () => {
  const f = credentialFixture()
  const old = f.begin()
  const init = await f.rpc(old.scope, 'begin')
  assert.equal((await f.rpc(old.scope, 'commit', { lease: init.lease, value: 'synthetic-session' })).ok, true)
  f.host.retirePackageCalls(f.identity.sourceId, f.identity.packageIdentity)
  const replacement = f.begin({ packageIdentity: 'replacement', privateSessionIdentity: f.identity.packageIdentity })
  assert.equal((await f.rpc(replacement.scope, 'peek')).value, 'synthetic-session')
  assert.equal((await f.rpc(old.scope, 'peek')).ok, false)
  const unrelated = f.begin({ packageIdentity: 'same-name-local-import' })
  assert.equal((await f.rpc(unrelated.scope, 'peek')).state, 'empty')
  await f.host.withScopeRemoved(f.identity.sourceId, 'replacement', async () => {}, f.identity.packageIdentity)
  assert.equal(f.assets.size, 0)
  assert.equal((await f.rpc(replacement.scope, 'peek')).ok, false)
})

test('BiliManga guest search receives only its own guest cookies and follows only same-site results', async () => {
  const f = fixture()
  const sourceId = 'net.bilimanga.koma'
  const origin = 'https://www.bilimanga.net'
  f.changeEntry(e => ({ ...e, sourceId, webSessionOrigins: [origin], websitePolicy: {
    guestHttp: { origin, exactPaths: ['/search.html?search_guard=css', '/search.html?search_guard=js', '/search.html?search_guard=redeem'],
      numberedPaths: [{ prefix: '/search/', suffix: '.html', numberSeparator: '_' }],
      redirectNumberedPaths: [{ prefix: '/detail/', suffix: '.html' }], cookieDomain: 'bilimanga.net',
      cookies: [{ name: 'night', value: '1' }, { name: 'jieqiSearchCss' }, { name: 'jieqiSearchJs' }, { name: 'jieqiSearchTicket' }],
      captures: [{ path: '/search.html?search_guard=css', name: 'jieqiSearchCss' },
        { path: '/search.html?search_guard=redeem', name: 'jieqiSearchTicket' }] },
  } }))
  const pending = f.store.begin(f.registry, sourceId, origin + '/')
  f.store.complete(sourceId, pending.sessionId, origin + '/', 'private-browser-ua')
  const context = JSON.stringify(f.identity())
  const request = { guestSearch: true, headers: { Cookie: 'night=1', 'User-Agent': 'source-ua' } }
  const css = await f.http([{ responseCode: 200, result: '/* CSS */',
    header: { 'Set-Cookie': ['jieqiSearchCss=css-guest; Path=/; Secure; HttpOnly', 'account=private; Path=/'] } }],
  context, { ...request, url: origin + '/search.html?search_guard=css' })
  assert.equal(css.result.guestSearchCookie, 'jieqiSearchCss=css-guest')
  assert.equal(css.calls[0].options.header.Cookie, 'night=1')
  assert.equal(css.calls[0].options.header['User-Agent'], 'source-ua')
  assert(!JSON.stringify(css.result).includes('account='))

  const detail = origin + '/detail/917.html'
  const url = origin + '/search/test_1.html'
  const success = await f.http([
    { responseCode: 302, result: '', header: { Location: '/detail/917.html' } },
    { responseCode: 200, result: 'detail', header: { 'Set-Cookie': 'account=ignored' } },
  ], context, { ...request, url, headers: { Cookie: 'night=1; jieqiSearchTicket=guest-ticket' } })
  assert.deepEqual(success.calls.map(call => call.fullUrl), [url, detail])
  assert.equal(success.calls[1].options.header.Cookie, 'night=1; jieqiSearchTicket=guest-ticket')
  assert.equal(success.result.guestSearchUrl, detail)
  assert.equal(success.result.guestSearchCookie, undefined)
  assert.equal(success.result.bodyText, 'detail')

  const redirect = await f.http([{ responseCode: 302, result: '', header: { Location: 'https://other.invalid/detail/917.html' } }],
    context, { ...request, url })
  assert.equal(redirect.result.error.code, 'invalid_request')
  assert.equal(redirect.calls.length, 1)
  for (const [ctx, options] of [
    [JSON.stringify({ ...f.identity(), sourceId: 'another.source' }), { ...request, url }],
    [context, { ...request, url, headers: { Cookie: 'account=private' } }],
    [context, { ...request, url: 'https://www.bilimanga.net.attacker.invalid/search/test_1.html' }],
  ]) {
    const rejected = await f.http([], ctx, options)
    assert.equal(rejected.result.error.code, 'invalid_request')
    assert.equal(rejected.calls.length, 0)
  }
  assert(!f.diagnostics.some(line => line.includes('guest-ticket') || line.includes('css-guest')))
})

test('browser-compatible source HTTP preserves the original request and stays within its source and origin', async () => {
  const f = fixture()
  f.changeEntry(e => ({ ...e, sourceId: 'com.simplyhentai.zh.koma', webSessionOrigins: ['https://api.simply-hentai.com'],
    websitePolicy: { httpProfiles: [{ origin: 'https://api.simply-hentai.com', profile: 'firefox133' }] } }))
  const nativeCalls = []
  const network = { sourceBrowserHttp: async (...args) => {
    nativeCalls.push(args)
    return { eligible: true, cancelled: false, code: 0, status: 200, body: '{"albums":[]}', headers: ['content-type: application/json'],
      performanceTiming: { dnsTiming: 2, tcpTiming: 4, tlsTiming: 7, firstReceiveTiming: 8, totalFinishTiming: 11 }, createdConnections: 1 }
  } }
  const result = await f.http([], JSON.stringify(f.identity()), {
    url: 'https://api.simply-hentai.com/v3/search/complex?query=dragon',
    headers: { 'User-Agent': 'OriginalSourceUA', Referer: 'https://simply-hentai.com/' },
  }, network)
  assert.equal(result.result.ok, true)
  assert.equal(result.calls.length, 0)
  assert.equal(nativeCalls.length, 1)
  assert.equal(nativeCalls[0][1], 'https://api.simply-hentai.com/v3/search/complex?query=dragon')
  assert.ok(nativeCalls[0][2].includes('User-Agent: OriginalSourceUA'))
  assert.ok(nativeCalls[0][2].includes('Referer: https://simply-hentai.com/'))
  assert.equal(nativeCalls[0][4], 'firefox133')
  assert.ok(f.diagnostics.some(line => line.includes('tlsDoneMs=7') && line.includes('finishMs=11')))
  for (const request of [
    { url: 'https://api.simply-hentai.com/v3/search/complex', body: 'keep-this-body' },
    { url: 'https://other.invalid/catalog' },
  ]) {
    const old = await f.http([response(200)], JSON.stringify(f.identity()), request, network)
    assert.equal(old.calls.length, 1)
  }
  f.changeEntry(e => ({ ...e, sourceId: 'another.source', websitePolicy: undefined }))
  await f.http([response(200)], JSON.stringify(f.identity()), { url: 'https://api.simply-hentai.com/v3/search/complex' }, network)
  assert.equal(nativeCalls.length, 1)
  f.changeEntry(e => ({ ...e, sourceId: 'com.manhuawu.koma', webSessionOrigins: ['https://www.mhua5.com'],
    websitePolicy: { httpProfiles: [{ origin: 'https://www.mhua5.com', profile: 'chrome145' }] } }))
  const mhw = await f.http([], JSON.stringify(f.identity()), { url: 'https://www.mhua5.com/category/order/hits' }, network)
  assert.equal(mhw.result.ok, true)
  assert.equal(mhw.calls.length, 0)
  assert.equal(nativeCalls[1][4], 'chrome145')
})

test('proxy fallback and ordinary redirects retain only the remaining source HTTP budget', async () => {
  for (const nativeResult of [
    { eligible: false, cancelled: false, code: 0, status: 0, body: '', headers: [] },
    { eligible: true, cancelled: false, code: 0, status: 302, body: '', headers: ['location: /next'] },
  ]) {
    const f = fixture()
    f.changeEntry(e => ({ ...e, sourceId: 'com.simplyhentai.zh.koma', webSessionOrigins: ['https://api.simply-hentai.com'],
    websitePolicy: { httpProfiles: [{ origin: 'https://api.simply-hentai.com', profile: 'firefox133' }] } }))
    let now = 1000
    const result = await f.http([response(200)], JSON.stringify(f.identity()), {
      url: 'https://api.simply-hentai.com/list', timeoutMs: 5000,
    }, { clock: { now: () => now }, sourceBrowserHttp: async () => { now += 750; return nativeResult } })
    assert.equal(result.result.ok, true)
    assert.equal(result.calls.length, 1)
    assert.equal(result.calls[0].options.readTimeout, 4250)
    assert.equal(result.calls[0].options.connectTimeout, 4250)
  }
})

test('a cancelled source request stops the native transfer and cannot publish its response', async () => {
  const f = fixture()
  f.changeEntry(e => ({ ...e, sourceId: 'com.simplyhentai.zh.koma', webSessionOrigins: ['https://api.simply-hentai.com'],
    websitePolicy: { httpProfiles: [{ origin: 'https://api.simply-hentai.com', profile: 'firefox133' }] } }))
  const guardId = f.guards.newSourceRuntimeOperationGuardId()
  let current = true, started, finish, callId
  const entered = new Promise(resolve => { started = resolve })
  const native = new Promise(resolve => { finish = resolve })
  const release = f.guards.registerSourceRuntimeOperationGuard(guardId, () => current)
  const pending = f.http([], JSON.stringify({ ...f.identity(), operationGuardId: guardId }), {
    url: 'https://api.simply-hentai.com/list',
  }, { sourceBrowserHttp: async id => { callId = id; started(); return native }, cancelSourceBrowserHttp: id => {
    assert.equal(id, callId)
    finish({ eligible: true, cancelled: true, code: 42, status: 200, body: 'late response', headers: [] })
  } })
  await entered
  current = false
  const result = await pending
  release()
  assert.equal(result.calls.length, 0)
  assert.equal(result.result.ok, false)
  assert.equal(result.result.error.code, 'source_request_cancelled')
})

test('a cancelled search cannot start an HTTP request after waiting for a policy slot', async () => {
  const f = fixture()
  const id = f.guards.newSourceRuntimeOperationGuardId()
  let current = true, waiting, resume
  const entered = new Promise(resolve => { waiting = resolve })
  const gate = new Promise(resolve => { resume = resolve })
  const release = f.guards.registerSourceRuntimeOperationGuard(id, () => current)
  const context = JSON.stringify({ ...f.identity(), operationGuardId: id })
  const request = f.http([response(200)], context, {}, { policy: { waitForSourceRequestSlot: async () => {
    waiting(); await gate
  } } })
  await entered
  current = false
  resume()
  const result = await request
  assert.equal(result.calls.length, 0)
  assert.equal(result.result.error.code, 'source_request_cancelled')
  release()
  assert.equal(f.guards.sourceRuntimeOperationIsCurrent(id), false)
})

test('verification navigation uses the installed source name for the current language', () => {
  const f = fixture()
  const names = moduleFrom('SourceLocalizedNames', () => ({}))
  f.changeEntry(entry => ({ ...entry, manifestName: 'DM5', localizedNames: { 'zh-Hans': '动漫屋', 'zh-Hant': '動漫屋' } }))
  let locale = 'zh-CN', selectedHomepage, causalUrl = ''
  const routes = []
  const stack = { getAllPathName: () => routes.map(route => route.name), pushPath: route => routes.push(route) }
  const navigation = moduleFrom('SourceWebSessionNavigation', name => {
    if (name === '../common/RouterHelper') return { RouterHelper: { getAppPathStack: () => stack } }
    if (name === '../common/Constants') return { RouteName: { SOURCE_WEB_VERIFICATION: 'SourceWebVerification' } }
    if (name === './SourceHomepageSelection') return { selectedSourceHomepage: () => selectedHomepage }
    if (name === './SourceWebSessionStore') return { appSourceWebSessionStore: f.store }
    if (name === './SourceRuntimeHttpTransport') return { sourceRejectedRequestUrl: () => causalUrl, sourceRejectedRequestRequiresDocumentReadiness: () => false }
    if (name === './SourceRuntimeAppRegistry') return {
      appSourceRuntimeRegistry: f.registry,
      sourceDisplayName: (id, fallback) => {
        const entry = f.registry.lookup(id).entry
        return entry ? names.resolveSourceLocalizedName(entry.manifestName, entry.localizedNames, locale) : fallback
      },
    }
    throw Error('unexpected import: ' + name)
  })
  for (const [language, expected] of [['zh-CN', '动漫屋'], ['zh-TW', '動漫屋'], ['en-US', 'DM5']]) {
    locale = language
    const route = navigation.prepareSourceWebSession('source.one', 'DM5')
    assert.equal(route.title, expected)
    assert.equal(route.url, 'https://site.invalid/')
    assert.equal(route.sourceSession.sourceId, 'source.one')
    f.store.cancel('source.one', route.sourceSession.sessionId)
  }
  const cn = 'https://cn.mirror.invalid', tw = 'https://tw.mirror.invalid', www = 'https://www.mirror.invalid'
  f.changeEntry(entry => ({ ...entry, packageHomepage: tw + '/',
    webSessionOrigins: [cn, tw, www], websitePolicy: { homepageChoices: {
      setting: 'preferred_mirror', options: [{ value: '0', url: cn + '/' }, { value: '2', url: www + '/' }],
    } } }))
  f.store.observeRejectedRequest({ ...f.identity(), webSessionOrigins: [cn, tw, www] }, cn + '/old-rejection')
  const check = (handle, expected) => {
    const route = navigation.prepareSourceWebSession('source.one', 'DM5', handle)
    assert.equal(route.url, expected)
    f.store.cancel('source.one', route.sourceSession.sessionId)
  }
  check(undefined, tw + '/') // No saved/valid mirror: use package default, not first/old origin.
  selectedHomepage = www + '/'
  check(undefined, www + '/') // A valid saved choice remains authoritative for manual connections.
  causalUrl = cn + '/chapter/original'
  check('original-operation', causalUrl) // Automatic validation follows its original GET, not the preference.
  const resume = () => {}
  assert(navigation.openSourceWebSession('source.one', 'DM5', resume))
  assert(navigation.openSourceWebSession('source.one', 'DM5', resume))
  assert.equal(routes.length, 1)
  assert.equal(routes[0].name, 'SourceWebVerification')
  assert.equal(routes[0].param.url, www + '/')
  assert.equal(routes[0].param.onSessionCompleted, resume)
  causalUrl = ''
  check('ambiguous-operation', cn + '/') // Keep the existing no-unique-GET policy; never borrow old rejection.
  f.changeEntry(entry => ({ ...entry, enabled: false }))
  assert.equal(navigation.prepareSourceWebSession('source.one', 'DM5'), undefined)
})
const response = (status = 200, header = {}, body = 'public-body') => ({ responseCode: status, result: body, header })
test('one bounded HTTP group starts all original requests and keeps response order, session and failures', async () => {
  const f = fixture(); f.grant()
  const deferred = Array.from({ length: 5 }, () => {
    let resolve, reject
    const promise = new Promise((yes, no) => { resolve = yes; reject = no })
    return { promise, resolve, reject }
  })
  const pending = deferred.map(item => item.promise)
  const requests = pending.map((_, index) => ({ url: `https://site.invalid/probe/${index}`, method: 'POST',
    bodyBase64: `request-${index}`, timeoutMs: 15000 }))
  // Control the clock when checking the original timeout budget; fixture CPU
  // time must not make the expected remaining budget nondeterministic.
  const running = f.http(pending, JSON.stringify(f.identity()), { url: undefined, method: undefined, requests },
    { clock: { now: () => 1000 } })
  // None of the responses can complete yet. All five must already be in
  // NetworkKit; a serial implementation leaves four promises unconsumed.
  for (let i = 0; i < 30; i++) await Promise.resolve()
  assert.equal(pending.length, 0)
  deferred[4].resolve(response(200, {}, 'probe-4'))
  deferred[2].resolve(response(503, {}, 'probe-2'))
  deferred[3].reject(Object.assign(Error('timeout'), { code: 2300028 }))
  deferred[1].resolve(response(200, {}, 'probe-1'))
  deferred[0].resolve(response(200, {}, 'probe-0'))
  const actual = await running
  assert.equal(actual.result.ok, true)
  assert.deepEqual(actual.result.responses.map(item => item.bodyText ?? item.error.code),
    ['probe-0', 'probe-1', 'probe-2', 'timeout', 'probe-4'])
  assert.equal(actual.result.responses[2].status, 503)
  assert.equal(actual.result.responses[3].ok, false)
  assert.equal(actual.calls.length, 5)
  assert(actual.instances.every(item => item.destroyed))
  actual.calls.forEach((call, index) => {
    assert.equal(call.options.extraData, `request-${index}`)
    assert.equal(call.options.header.Cookie, 'private-cookie-value')
    assert.equal(call.options.header['User-Agent'], 'ActualWebViewUA')
    assert.equal(call.options.readTimeout, 15000)
  })
})

test('invalid, oversized or nested HTTP groups make no partial network request', async () => {
  const request = { url: 'https://site.invalid/probe', method: 'POST' }
  for (const requests of [[], Array(6).fill(request), [request, { requests: [request] }],
    [request, { ...request, url: 'file:///private' }], [request, { ...request, bodyBase64: 'x'.repeat(1024 * 1024 + 1) }]]) {
    const actual = await fixture().http([], '', { url: undefined, method: undefined, requests })
    assert.equal(actual.result.ok, false)
    assert.equal(actual.calls.length, 0)
  }
})

test('rate queue waiting preserves the existing network timeout budget and rechecks session cookies', async () => {
  const f = fixture(); f.grant()
  let now = 1000
  const result = await f.http([response()], JSON.stringify(f.identity()), { timeoutMs: 15000 }, {
    clock: { now: () => now },
    policy: { waitForSourceRequestSlot: async () => { now += 20000; f.setCookie('cookie-after-wait') } },
  })
  assert.equal(result.result.status, 200)
  assert.equal(result.calls[0].options.readTimeout, 15000)
  assert.equal(result.calls[0].options.connectTimeout, 15000)
  assert.equal(result.calls[0].options.header.Cookie, 'cookie-after-wait')
})
test('source, origin, package identity and pending boundary isolate cookie access', () => {
  const f = fixture()
  assert.throws(() => f.store.begin(f.registry, 'missing', 'https://site.invalid/'))
  assert.throws(() => f.store.begin(f.registry, 'source.one', 'https://user:secret@site.invalid/'))
  assert.throws(() => f.store.begin(f.registry, 'source.one', 'https://site.invalid.evil/'))
  const pending = f.store.begin(f.registry, 'source.one', 'https://site.invalid/verify')
  assert.equal(f.store.requestSession(f.identity(), 'https://site.invalid/a'), undefined)
  assert.throws(() => f.store.complete('source.one', pending.sessionId, 'https://other.invalid/', 'UA'))
  f.grant()
  for (const identity of [{ ...f.identity(), sourceId: 'other' }, { ...f.identity(), sourceVersion: 'old' },
    { ...f.identity(), packageIdentity: 'other-package' }, { ...f.identity(), webSessionOrigins: [] }]) {
    assert.equal(f.store.requestSession(identity, 'https://site.invalid/a'), undefined)
  }
  assert.equal(f.store.requestSession(f.identity(), 'https://site.invalid.evil/a'), undefined)
  assert.equal(f.fetched.length, 0)
})
test('opening and cancelling verification preserves an existing ready grant', () => {
  const f = fixture(); f.grant()
  const pending = f.store.begin(f.registry, 'source.one', 'https://site.invalid/verify')
  f.store.cancel('source.one', 'another-pending')
  assert.equal(f.store.requestSession(f.identity(), 'https://site.invalid/a').userAgent, 'ActualWebViewUA')
  f.store.cancel('source.one', pending.sessionId)
  assert.equal(f.store.status('source.one').state, 'available')
  assert.throws(() => f.store.complete('source.one', pending.sessionId, 'https://site.invalid/', 'UA'))
})
test('equivalent registry reload preserves login; actual replacement or permission changes revoke it', () => {
  const f = fixture(); f.grant()
  f.changeEntry(entry => ({ ...entry, webSessionOrigins: [...entry.webSessionOrigins] }))
  assert.equal(f.store.requestSession(f.identity(), 'https://site.invalid/a').userAgent, 'ActualWebViewUA')
  f.changeEntry(entry => ({ ...entry, wasmPath: '/app/packages/replaced/source.wasm' }))
  assert.equal(f.store.requestSession(f.identity(), 'https://site.invalid/a'), undefined)
})
test('nonsecret authorization survives restart; cookies are read per full URL and never persisted', () => {
  const f = fixture(); f.grant(); const restarted = f.reload()
  assert.equal(restarted.requestSession(f.identity(), 'https://site.invalid/private/path').cookie, 'private-cookie-value')
  assert.equal(f.fetched.at(-1), 'https://site.invalid/private/path')
  f.setCookie('rotated-cookie-value')
  assert.equal(restarted.requestSession(f.identity(), 'https://site.invalid/b').cookie, 'rotated-cookie-value')
  assert(f.writes.every(content => !content.includes('cookie-value') && !content.includes('not-persisted')))
  restarted.revoke('source.one')
  assert.equal(restarted.requestSession(f.identity(), 'https://site.invalid/a'), undefined)
})
test('WASM-supplied identity cannot acquire a session; separate native identity supplies actual UA and cookie', async () => {
  const f = fixture(); f.grant()
  const plain = await f.http([response()], '', { sourceId: 'source.one' })
  assert.equal(plain.calls[0].options.header.Cookie, undefined)
  const actual = await f.http([response(200, { 'set-cookie': 'not-returned' })], JSON.stringify(f.identity()), {
    headers: { 'User-Agent': 'wasm-agent', Cookie: 'wasm-value' } })
  assert(f.diagnostics.includes('identity=native session=attached cookieState=present uaSource=webview'))
  assert(f.diagnostics.includes('identity=none session=none cookieState=empty uaSource=source'))
  assert.equal(actual.calls[0].options.header['User-Agent'], 'ActualWebViewUA')
  assert.equal(actual.calls[0].options.header.Cookie, 'private-cookie-value')
  assert.equal(actual.result.bodyText, 'public-body')
  assert.equal(actual.result.header, undefined)
  assert(!JSON.stringify(actual.result).includes('cookie'))
  assert(f.diagnostics.every(item => !item.includes('cookie-value')))
})
test('MangaBz language overrides only its own cookie while verification survives every redirect', async () => {
  function granted(sourceId = 'com.mangabz.koma', origin = 'https://www.mangabz.com') {
    const f = fixture()
    f.changeEntry(entry => ({ ...entry, sourceId, webSessionOrigins: [origin],
      websitePolicy: sourceId === 'com.mangabz.koma' ? { publicCookieOverrides:
        [{ origin: 'https://www.mangabz.com', name: 'mangabz_lang', values: ['1', '2'] }] } : undefined }))
    const pending = f.store.begin(f.registry, sourceId, origin + '/verify')
    f.store.complete(sourceId, pending.sessionId, origin + '/done', 'ActualWebViewUA')
    f.setCookie('cf_clearance=jar-clearance; session=jar-login; mangabz_lang=1; mangabz_lang=2; other=kept')
    return f
  }
  for (const language of ['1', '2']) {
    const f = granted()
    const result = await f.http([response(302, { location: '/after' }), response()], JSON.stringify(f.identity()), {
      url: 'https://www.mangabz.com/browse',
      headers: { cookie: 'mangabz_lang=' + language + '; cf_clearance=source-attempt', 'User-Agent': 'source-agent' },
    })
    assert.equal(result.calls.length, 2)
    for (const call of result.calls) {
      assert.equal(call.options.header.Cookie,
        'cf_clearance=jar-clearance; session=jar-login; other=kept; mangabz_lang=' + language)
      assert.equal(call.options.header['User-Agent'], 'ActualWebViewUA')
    }
    assert.equal(f.configured.length, 0, 'Language selection does not write the Web cookie jar')
    assert(f.writes.every(value => !value.includes('jar-login') && !value.includes('mangabz_lang')))
    assert(f.diagnostics.every(value => !value.includes('jar-login') && !value.includes('jar-clearance')))
  }
  for (const [sourceId, origin, cookie] of [
    ['source.other', 'https://www.mangabz.com', 'mangabz_lang=1'],
    ['com.mangabz.koma', 'https://mangabz.com.evil.invalid', 'mangabz_lang=1'],
    ['com.mangabz.koma', 'https://www.mangabz.com', 'mangabz_lang=9'],
  ]) {
    const f = granted(sourceId, origin)
    const result = await f.http([response()], JSON.stringify(f.identity()), { url: origin + '/browse', headers: { Cookie: cookie } })
    assert.equal(result.calls[0].options.header.Cookie,
      'cf_clearance=jar-clearance; session=jar-login; mangabz_lang=1; mangabz_lang=2; other=kept')
  }
})
test('same-origin redirects re-read cookies for the exact path; cross-origin redirects never issue the next request', async () => {
  const f = fixture(); f.grant()
  const allowed = await f.http([response(302, { location: '/next' }), response()], JSON.stringify(f.identity()))
  assert.equal(allowed.calls.length, 2)
  assert.equal(allowed.calls[0].options.maxRedirects, undefined)
  assert.deepEqual(allowed.intercepts, [{ status: 302, continued: false }])
  assert.equal(allowed.instances.length, 2)
  assert(allowed.instances.every(request => request.destroyed))
  assert.equal(allowed.calls[1].fullUrl, 'https://site.invalid/next')
  assert(f.fetched.includes('https://site.invalid/next'))
  const denied = await f.http([response(302, { Location: 'https://evil.invalid/steal' })], JSON.stringify(f.identity()))
  assert.equal(denied.calls.length, 1)
  assert.equal(denied.instances.length, 1)
  assert(denied.instances.every(request => request.destroyed))
  assert.equal(denied.result.ok, false)
  assert.equal(denied.result.error.code, 'web_session_redirect_rejected')
})

test('version, permission, disable and explicit revoke invalidate authorization without retaining secrets', () => {
  for (const change of [e => ({ ...e, manifestVersion: '2' }), e => ({ ...e, enabled: false }),
    e => ({ ...e, webSessionOrigins: [] })]) {
    const f = fixture(); f.grant(); f.changeEntry(change)
    assert.equal(f.store.requestSession(f.identity(), 'https://site.invalid/a'), undefined)
    assert.equal(f.reload().status('source.one').state, 'none')
  }
  const f = fixture(); f.grant(); f.store.revoke('source.one')
  assert.equal(f.reload().status('source.one').state, 'none')
})
test('response cookies renew only the exact granted source/origin and preserve Expires comma', async () => {
  const f = fixture(); f.grant()
  const values = ['session=new; Expires=Wed, 21 Oct 2037 07:28:00 GMT; Path=/; Secure; HttpOnly', 'other=x; Path=/b']
  const result = await f.http([response(302, { 'set-cookie': values, location: '/next' }), response()], JSON.stringify(f.identity()))
  assert.deepEqual(f.configured.map(c => c.value), values)
  assert(f.configured.every(c => c.fullUrl === 'https://site.invalid/a' && c.includeHttpOnly === true))
  assert.equal(result.calls[1].options.header.Cookie, 'other=x')
  assert(!JSON.stringify(result.result).includes('session=new'))
  const count = f.configured.length
  f.store.acceptResponseCookies(f.identity(), 'https://evil.invalid/a', ['bad=secret'])
  f.store.acceptResponseCookies({ ...f.identity(), sourceId: 'other' }, 'https://site.invalid/a', ['bad=secret'])
  assert.equal(f.configured.length, count)
  assert(f.writes.every(v => !v.includes('session=new') && !v.includes('other=x')))
})
test('native account requests isolate declared cookies and stop redirects before another host can receive them', async () => {
  const f = fixture()
  f.changeEntry(entry => ({ ...entry, authentication: { kind: 'credentials', loginUrl: 'https://site.invalid/api/login',
    credentialStorage: 'memory', loginUrls: ['https://site.invalid/api/login', 'https://mirror.invalid/api/login'],
    sessionCookieNames: ['session'] } }))
  f.grant()
  const call = f.privateHost.beginCall(JSON.stringify(f.identity()))
  const context = call.httpContextJson
  const request = { url: 'https://site.invalid/api/query', method: 'POST', nativeSession: true,
    headers: { Cookie: 'session=only-native' } }
  const cookie = 'session=private-new; Expires=Wed, 21 Oct 2037 07:28:00 GMT; Path=/; Secure; HttpOnly'
  const renewed = await f.http([response(200, { 'Set-Cookie': [cookie,
    'session=foreign; Domain=mirror.invalid', 'session=parent; Domain=invalid', 'not-declared=web; Path=/'] })], context, request)
  assert.deepEqual(renewed.result.sessionSetCookies, [cookie])
  assert.equal(renewed.calls[0].options.header.Cookie, 'session=only-native')
  assert.equal(f.configured.length, 0, 'native cookies never enter the WebView jar')
  assert(f.diagnostics.every(line => !line.includes('only-native') && !line.includes('private-new')))
  const ordinary = await f.http([response(200, { 'Set-Cookie': [cookie] })], context, { ...request, nativeSession: false })
  assert.equal(ordinary.result.sessionSetCookies, undefined)

  for (const bad of [{ ...request, url: 'https://img.site.invalid/api/query' },
    { ...request, headers: { Cookie: 'not-declared=foreign' } }]) {
    const rejected = await f.http([], context, bad)
    assert.equal(rejected.result.error.code, 'invalid_request')
    assert.equal(rejected.calls.length, 0)
  }
  const redirect = await f.http([response(307, { Location: 'https://mirror.invalid/api/query', 'Set-Cookie': [cookie] })], context, request)
  assert.equal(redirect.result.error.code, 'source_login_redirect_rejected')
  assert.deepEqual(redirect.intercepts, [{ status: 307, continued: false }])
  assert.equal(redirect.calls.length, 1)
  const unavailable = await f.http([], context, request, { applyResult: false })
  assert.equal(unavailable.calls.length, 0)

  let send
  const delayed = new Promise(resolve => { send = resolve })
  const pending = f.http([delayed], context, request)
  await new Promise(setImmediate)
  f.privateHost.finishCall(call.id)
  send(response(200, { 'Set-Cookie': [cookie] }))
  const cancelled = await pending
  assert.equal(cancelled.calls.length, 1)
  assert.equal(cancelled.result.error.code, 'source_request_cancelled')
  assert.equal(cancelled.result.sessionSetCookies, undefined)
})
test('parallel native identities do not share a last-source session context', async () => {
  const f = fixture(); f.grant()
  const second = { sourceId: 'source.two', manifestVersion: '2', enabled: true, wasmPath: '/two', webSessionOrigins: ['https://two.invalid'] }
  f.addSource(second)
  const pending = f.store.begin(f.registry, second.sourceId, 'https://two.invalid/')
  f.store.complete(second.sourceId, pending.sessionId, 'https://two.invalid/', 'SecondWebViewUA')
  const identity = { sourceId: second.sourceId, sourceVersion: second.manifestVersion,
    packageIdentity: f.api.sourceWebPackageIdentity(second), webSessionOrigins: second.webSessionOrigins }
  const [one, two] = await Promise.all([f.http([response()], JSON.stringify(f.identity())),
    f.http([response()], JSON.stringify(identity), { url: 'https://two.invalid/a' })])
  assert.equal(one.calls[0].options.header['User-Agent'], 'ActualWebViewUA')
  assert.equal(two.calls[0].options.header['User-Agent'], 'SecondWebViewUA')
  assert.equal(f.store.requestSession(identity, 'https://site.invalid/a'), undefined)
})

test('automatic invalidation keeps memory revoked on storage failure while explicit disconnect reports failure', () => {
  const f = fixture(); f.grant(); f.setWriteFailure(true)
  f.changeEntry(e => ({ ...e, enabled: false }))
  assert.equal(f.store.requestSession(f.identity(), 'https://site.invalid/a'), undefined)
  assert(f.diagnostics.includes('reason=storage_write_failed'))
  assert.throws(() => f.store.revoke('source.one'), /storage unavailable/)
  assert.equal(f.store.status('source.one').state, 'none')
})

function declarations(relative, names, owner) {
  const file = path.join(base, '..', relative + '.ets')
  const source = fs.readFileSync(file, 'utf8').replace(/\bstruct /g, 'class ')
  const tree = ts.createSourceFile(file, source, ts.ScriptTarget.Latest, true)
  const values = owner ? tree.statements.find(s => ts.isClassDeclaration(s) && s.name?.text === owner).members : tree.statements
  return names.map(name => {
    const node = values.find(s => s.name?.getText(tree) === name ||
      (ts.isVariableStatement(s) && s.declarationList.declarations.some(v => v.name.getText(tree) === name)))
    assert.ok(node, `${relative}:${name}`)
    return node.getText(tree)
  }).join('\n')
}

function sourceWorkerFixture(execute, workers = {}, privateHost) {
  const identity = moduleFrom('SourceRuntimeExecutionIdentity', () => ({}))
  const locale = moduleFrom('SourceLocale', () => ({}))
  const environment = moduleFrom('SourceRuntimeEnvironment', name => name === './SourceLocale' ? locale :
    { connectLanguageState: () => ({ effectiveLocale: '' }) })
  const client = moduleFrom('SourceRuntimeWorkerClient', name => {
    if (name === './SourceRuntimeEnvironment') return environment
    if (name === './SourceBodyHost') return { SourceBodyHost: { available: () => false, handoff: response => response, finishCall: () => {} } }
    if (name === '@kit.ArkTS') return { taskpool: { execute } }
    if (name === './SourceRuntimeExecutionIdentity') return identity
    if (name === './SourcePrivateSessionHost') return { SourcePrivateSessionHost: privateHost ?? {
      callAdmission: () => () => true,
      beginCall: context => ({ id: '', httpContextJson: context }), finishCall: () => {},
      webTokenResultIsCurrent: () => true,
    } }
    if (name === './SourceRuntimeWorker') return workers
    throw Error('unexpected worker dependency: ' + name)
  })
  const enqueueSourceOperation = (request, bytes, _legacyContext, sourceId, active) =>
    client.runBrowseSourceRequestInWorker(request, bytes, JSON.stringify({ sourceId }), active)
  return { client, enqueueSourceOperation }
}

test('public initialization permission follows the actual admitted network operation and retires with its private call', async () => {
  const f = credentialFixture(), seen = []
  const worker = sourceWorkerFixture(async (_fn, request, _bytes, context) => {
    const identity = JSON.parse(context)
    const scope = { ...identity, callId: identity.privateCallId }
    seen.push({ operation: JSON.parse(request).operation,
      allowed: f.host.publicInitializationIsAllowed(scope), scope })
    return '{}'
  }, {}, f.host)
  for (const [operation, network, expected] of [['get_settings', true, false], ['get_authentication', true, false],
    ['search', false, false], ['search', true, true], ['authenticate', true, true]]) {
    await worker.client.executeSourceRequestInWorker(JSON.stringify({ operation, hostHints: { network } }),
      new Uint8Array([0]), JSON.stringify({ ...f.identity, dnsBootstrapDeclared: true }))
    assert.equal(seen.at(-1).allowed, expected, operation)
    assert.equal(f.host.publicInitializationIsAllowed(seen.at(-1).scope), false)
  }
})

test('ordinary Browse queue derives native identity from the admitted registry entry, not source JSON', async () => {
  const f = fixture(), nativeCalls = [], exports = {}
  const registeredBytes = new Uint8Array([0])
  f.changeEntry(entry => ({ ...entry, wasmBytes: registeredBytes }))
  const features = hostFeatures
  const executionIdentity = moduleFrom('SourceRuntimeExecutionIdentity', () => ({}))
  const bridge = moduleFrom('NativeSourceRuntime', name => {
    if (name === './SourceRuntimeExecutionIdentity') return executionIdentity
    assert.equal(name, 'libkoma_source_runtime.so')
    return { default: { runJsonCallFromBytes: (request, bytes, context, sourceId) => {
      nativeCalls.push({ request, bytes, context, sourceId }); return JSON.stringify({ ok: true })
    } } }
  })
  const worker = moduleFrom('SourceRuntimeWorker', name => {
    if (name === './SourceHostFeatures') return features
    if (name === './SourceRuntimeExecutionIdentity') return executionIdentity
    assert.equal(name, './NativeSourceRuntime')
    return bridge
  })
  const shared = sourceWorkerFixture((fn, ...args) => fn(...args), worker)
  const queue = declarations('viewmodel/BrowseViewModel', ['enqueueSourceOperation'])
  const method = declarations('viewmodel/BrowseViewModel', ['runSourceOperationResponse'], 'BrowseViewModel')
  const source = `${queue}\nexport class Host { ${method} }`
  const js = ts.transpileModule(source, { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 } }).outputText
  vm.runInNewContext(js, { exports, ...features, ...executionIdentity, ...f.guards,
    runBrowseSourceOperationTask: shared.client.runBrowseSourceRequestInWorker,
    AppStrings: { get: key => key }, sourceHttpIdentityJson: f.api.sourceHttpIdentityJson,
    diagnoseSourceOperation: (_request, run) => run() })
  const host = new exports.Host()
  host.registry = { lookup: id => ({ ...f.registry.lookup(id), ok: id === 'source.one' }) }
  host.buildRequestJson = () => JSON.stringify({ operation: 'get_home', settings: { traditional: false }, sourceId: 'wasm-forged', packageIdentity: 'forged' })
  await assert.rejects(host.runSourceOperationResponse('missing', 'get_home', {}, 1), /browse_error_source_unavailable/)
  assert.equal(nativeCalls.length, 0)
  await host.runSourceOperationResponse('source.one', 'get_home', {}, 1)
  assert.equal(nativeCalls.length, 1)
  assert.equal(nativeCalls[0].sourceId, 'source.one')
  assert.notStrictEqual(nativeCalls[0].bytes, registeredBytes)
  assert.deepEqual(Array.from(nativeCalls[0].bytes), Array.from(registeredBytes))
  assert.deepEqual(JSON.parse(nativeCalls[0].context), { ...f.identity(), diagnosticOperation: 'get_home' })
  assert.equal(JSON.parse(nativeCalls[0].request).sourceId, 'wasm-forged')
  assert.deepEqual(JSON.parse(nativeCalls[0].request).settings, { traditional: false })
  assert(JSON.parse(nativeCalls[0].request).hostFeatures.includes('source_public_cookie_override_v1'))
  assert(!nativeCalls[0].context.includes('cookie-value'))
})

test('Browse queue lets another source proceed while discarding stale waiting searches', async () => {
  const calls = []
  const shared = sourceWorkerFixture((_fn, request, _bytes, identity) => new Promise((resolve, reject) => {
    calls.push({ request, identity: JSON.parse(identity).sourceId, resolve, reject })
  }))
  const exports = shared
  let current = true
  const bytes = new Uint8Array([1])
  const jobs = []
  for (let i = 1; i <= 12; i += 1) {
    const req = i === 3 ? 'failed' : `source-${i}`
    jobs.push(exports.enqueueSourceOperation(req, bytes, `s-${i}`, `s-${i}`, () => true)
      .catch(error => error.message))
  }
  const obsolete = exports.enqueueSourceOperation('obsolete', bytes, 's-13', 's-13', () => current).catch(error => error.message)
  const next = exports.enqueueSourceOperation('next', bytes, 's-14', 's-14', () => true)
  await new Promise(setImmediate)
  assert.equal(calls.length, 12)
  assert.deepEqual(calls.map(call => call.request), [
    'source-1', 'source-2', 'failed', 'source-4', 'source-5', 'source-6',
    'source-7', 'source-8', 'source-9', 'source-10', 'source-11', 'source-12',
  ])
  current = false
  calls[2].reject(new Error('network'))
  assert.equal(await jobs[2], 'network')
  await new Promise(setImmediate)
  assert.equal(await obsolete, 'search_cancelled')
  assert.equal(calls.length, 13)
  assert.equal(calls[12].request, 'next')
  assert.equal(calls[12].identity, 's-14')
  calls[12].resolve('next result')
  for (let i = 0; i < 12; i += 1) {
    if (i !== 2) calls[i].resolve(`result-${i + 1}`)
  }
  assert.equal(await next, 'next result')
  for (let i = 0; i < 12; i += 1) {
    if (i !== 2) assert.equal(await jobs[i], `result-${i + 1}`)
  }
})

test('same-source background workers honor maxPerSource, reserve foreground slots, and yield to foreground', async () => {
  const calls = []
  const { client } = sourceWorkerFixture((_fn, request, _bytes, context, maxSameSource) =>
    new Promise(resolve => { calls.push({ request, context, maxSameSource, resolve }) }))
  const bytes = new Uint8Array([1])
  const ctxA = JSON.stringify({ sourceId: 'a' })
  // Allow 3 concurrent background calls for source 'a', queueing the 4th.
  const a1 = client.executeSourceRequestInWorker('a1', bytes, ctxA, 'background', undefined, 3)
  const a2 = client.executeSourceRequestInWorker('a2', bytes, ctxA, 'background', undefined, 3)
  const a3 = client.executeSourceRequestInWorker('a3', bytes, ctxA, 'background', undefined, 3)
  const a4 = client.executeSourceRequestInWorker('a4', bytes, ctxA, 'background', undefined, 3)
  await new Promise(setImmediate)
  assert.deepEqual(calls.map(c => c.request), ['a1', 'a2', 'a3'])
  assert.deepEqual(calls.map(c => c.maxSameSource), [3, 3, 3])
  // A waiting foreground request for source 'a' pauses new same-source background admissions.
  const fgA = client.executeSourceRequestInWorker('fg-a', bytes, ctxA, 'foreground')
  calls[0].resolve('done-a1'); await a1; await new Promise(setImmediate)
  assert.equal(calls.map(c => c.request).includes('a4'), false)
  calls[1].resolve('done-a2'); calls[2].resolve('done-a3'); await Promise.all([a2, a3]); await new Promise(setImmediate)
  assert.equal(calls[3].request, 'fg-a')
  assert.equal(calls[3].maxSameSource, undefined)
  calls[3].resolve('done-fg'); await fgA; await new Promise(setImmediate)
  assert.equal(calls[4].request, 'a4')
  calls[4].resolve('done-a4'); await a4

  // Ten background jobs saturate the background cap while two foreground slots remain immediately usable.
  calls.length = 0
  const bgJobs = []
  for (let i = 0; i < 11; i += 1) {
    bgJobs.push(client.executeSourceRequestInWorker(`bg-${i}`, bytes, JSON.stringify({ sourceId: `bg-${i}` }), 'background'))
  }
  const fgReserve1 = client.executeSourceRequestInWorker('fg-r1', bytes, JSON.stringify({ sourceId: 'fg-1' }), 'foreground')
  const fgReserve2 = client.executeSourceRequestInWorker('fg-r2', bytes, JSON.stringify({ sourceId: 'fg-2' }), 'foreground')
  await new Promise(setImmediate)
  assert.equal(calls.filter(c => c.request.startsWith('bg-')).length, 10)
  assert.equal(calls.filter(c => c.request.startsWith('fg-r')).length, 2)
  for (const call of calls) call.resolve(call.request)
  await Promise.all([fgReserve1, fgReserve2])
  await new Promise(setImmediate)
  calls.find(c => c.request === 'bg-10').resolve('bg-10')
  await Promise.all(bgJobs)
})

test('repeated operations for one source cannot occupy all workers and block another source', async () => {
  const calls = []
  const exports = sourceWorkerFixture((_fn, request) => new Promise(resolve => { calls.push({ request, resolve }) }))
  const bytes = new Uint8Array([1])
  const first = exports.enqueueSourceOperation('a1', bytes, '{}', 'a')
  const second = exports.enqueueSourceOperation('a2', bytes, '{}', 'a')
  const third = exports.enqueueSourceOperation('a3', bytes, '{}', 'a')
  const fourth = exports.enqueueSourceOperation('a4', bytes, '{}', 'a')
  const other = exports.enqueueSourceOperation('b1', bytes, '{}', 'b')
  await new Promise(setImmediate)
  assert.deepEqual(calls.map(call => call.request), ['a1', 'b1'])
  calls[1].resolve('b'); assert.equal(await other, 'b')
  const serial = [first, second, third, fourth]
  for (let index = 0; index < serial.length; index++) {
    calls.find(call => call.request === `a${index + 1}`).resolve('done')
    assert.equal(await serial[index], 'done')
    await new Promise(setImmediate)
  }
  assert.deepEqual(calls.map(call => call.request), ['a1', 'b1', 'a2', 'a3', 'a4'])
})

test('pending cover tasks yield to same-source interaction while other sources keep their FIFO slot', async () => {
  const calls = []
  const { client } = sourceWorkerFixture((_fn, request) => new Promise(resolve => { calls.push({ request, resolve }) }))
  const bytes = new Uint8Array([1]), context = JSON.stringify({ sourceId: 'a' })
  const active = client.executeSourceRequestInWorker('cover-active', bytes, context, 'background')
  const cover = client.executeSourceRequestInWorker('cover-waiting', bytes, context, 'background')
  const reader = client.executeSourceRequestInWorker('reader-current', bytes, context)
  const page = client.runBrowseSourceRequestInWorker('page-2', bytes, context)
  const other = client.runBrowseSourceRequestInWorker('other-source', bytes, JSON.stringify({ sourceId: 'b' }))
  await new Promise(setImmediate)
  assert.deepEqual(calls.map(c => c.request), ['cover-active', 'other-source'])
  calls[0].resolve('cover'); await active; await new Promise(setImmediate)
  assert.deepEqual(calls.map(c => c.request), ['cover-active', 'other-source', 'reader-current'])
  calls[2].resolve('reader'); await reader; await new Promise(setImmediate)
  assert.equal(calls[3].request, 'page-2')
  calls[3].resolve('page'); await page; await new Promise(setImmediate)
  assert.equal(calls[4].request, 'cover-waiting')
  calls[4].resolve('cover'); calls[1].resolve('other'); await Promise.all([cover, other])
})

test('legacy cover probes overlap, and only dependent covers enter the ordinary queue in order', async () => {
  const calls = []
  const local = () => {}
  const ordinary = () => {}
  const { client } = sourceWorkerFixture((fn, request) => new Promise(resolve => {
    calls.push({ fn, request, resolve })
  }), { runLocalCoverOperationTask: local, executeSourceRuntimeRequest: ordinary })
  const bytes = new Uint8Array([1]), context = JSON.stringify({ sourceId: 'a' })
  const first = client.executeSourceCoverRequestInWorker('first', bytes, context)
  const second = client.executeSourceCoverRequestInWorker('second', bytes, context)
  const pure = client.executeSourceCoverRequestInWorker('pure', bytes, context)
  assert.deepEqual(calls.map(c => [c.fn, c.request]), [[local, 'first'], [local, 'second']])
  calls[1].resolve('')
  await new Promise(setImmediate)
  assert.deepEqual(calls.map(c => [c.fn, c.request]), [[local, 'first'], [local, 'second'], [local, 'pure']])
  calls[2].resolve('local result')
  assert.equal(await pure, 'local result')
  calls[0].resolve('')
  await new Promise(setImmediate)
  assert.deepEqual(calls.slice(3).map(c => [c.fn, c.request]), [[ordinary, 'first']])
  calls[3].resolve('first ordinary result')
  assert.equal(await first, 'first ordinary result')
  await new Promise(setImmediate)
  assert.deepEqual(calls.slice(4).map(c => [c.fn, c.request]), [[ordinary, 'second']])
  calls[4].resolve('second ordinary result')
  assert.equal(await second, 'second ordinary result')
})

test('shared Native worker retains each invocation request, bytes, HTTP context, reply and thrown error', () => {
  const calls = [], bytes = new Uint8Array([1]); let failure
  const features = hostFeatures
  const executionIdentity = moduleFrom('SourceRuntimeExecutionIdentity', () => ({}))
  const native = moduleFrom('NativeSourceRuntime', name => {
    if (name === './SourceRuntimeExecutionIdentity') return executionIdentity
    if (name === 'libkoma_source_runtime.so') return { default: { runJsonCallFromBytes: (...args) => {
      if (failure) throw failure
      calls.push(args); return JSON.stringify({ ok: false, reasonCode: 'not_implemented' })
    } } }
    throw Error('unexpected native dependency: ' + name)
  })
  const worker = moduleFrom('SourceRuntimeWorker', name => {
    if (name === './SourceHostFeatures') return features
    if (name === './SourceRuntimeExecutionIdentity') return executionIdentity
    if (name !== './NativeSourceRuntime') throw Error('unexpected worker dependency: ' + name)
    return native
  })
  for (const operation of ['get_manga', 'get_chapters', 'get_pages', 'get_image_request', 'source_info', 'get_settings']) {
    const request = JSON.stringify({ operation, settings: { traditional: true } }), context = JSON.stringify({ sourceId: operation })
    assert.deepEqual(JSON.parse(worker.executeSourceRuntimeRequest(request, bytes, context)), { ok: false, reasonCode: 'not_implemented' })
    const received = JSON.parse(calls.at(-1)[0])
    assert.equal(received.operation, operation)
    assert.deepEqual(received.settings, { traditional: true })
    if (operation === 'source_info') assert.equal(calls.at(-1)[0], request)
    else assert(received.hostFeatures.includes('source_public_cookie_override_v1'))
    assert.equal(calls.at(-1)[1], bytes); assert.equal(calls.at(-1)[2], context)
    assert.equal(calls.at(-1)[3], operation)
  }
  worker.executeSourceRuntimeRequest(JSON.stringify({operation:'get_manga'}), bytes,
    JSON.stringify({sourceId:'one',detailChapterContext:true}))
  assert(JSON.parse(calls.at(-1)[0]).hostFeatures.includes('source_detail_chapter_context_v1'))
  worker.executeSourceRuntimeRequest(JSON.stringify({operation:'search'}), bytes,
    JSON.stringify({sourceId:'one',operationGuardId:'search-1'}))
  assert(JSON.parse(calls.at(-1)[0]).hostFeatures.includes('source_http_challenge_cause_v1'))
  worker.executeSourceRuntimeRequest(JSON.stringify({operation:'get_manga'}), bytes, JSON.stringify({sourceId:'one'}))
  const normalFeatures=JSON.parse(calls.at(-1)[0]).hostFeatures
  assert(!normalFeatures.includes('source_detail_chapter_context_v1'))
  assert(!normalFeatures.includes('source_http_challenge_cause_v1'))
  assert.equal(calls.at(-1).length, 5)
  worker.executeSourceRuntimeRequest(JSON.stringify({operation:'get_manga'}), bytes, JSON.stringify({sourceId:'one'}), 4)
  assert.equal(calls.at(-1).length, 6)
  assert.equal(calls.at(-1)[5], 4)
  failure = Error('Native failure')
  assert.throws(() => worker.executeSourceRuntimeRequest('{}', bytes, ''), error => error === failure)
})

test('redirect interceptor setup failure never sends a credentialed request or falls back to automatic following', async () => {
  for (const network of [{ addResult: false }, { applyResult: false }, { addThrows: true }, { applyThrows: true }]) {
    const f = fixture(); f.grant()
    const failed = await f.http([response(302, { Location: 'https://other.invalid/' })], JSON.stringify(f.identity()), {}, network)
    assert.equal(failed.calls.length, 0)
    assert.equal(failed.result.error.code, 'web_session_redirect_unavailable')
    assert.equal(failed.result.error.retryable, false)
    assert.equal(failed.instances.length, 1)
    assert.equal(failed.instances[0].destroyed, true)
  }
})
test('manual redirect budget rejects the next hop and destroys every single-use request', async () => {
  const f = fixture(); f.grant()
  const result = await f.http(Array.from({ length: 31 }, (_, i) => response(302, { Location: '/hop-' + i })), JSON.stringify(f.identity()))
  assert.equal(result.result.error.code, 'web_session_redirect_rejected')
  assert.equal(result.calls.length, 31)
  assert.equal(result.intercepts.length, 31)
  assert(result.instances.every(request => request.requestCount === 1 && request.destroyed))
})
test('303 changes POST to GET while 307 retains the request body', async () => {
  const f = fixture(); f.grant()
  for (const [status, method, body] of [[303, 'GET', undefined], [307, 'POST', 'payload']]) {
    const result = await f.http([response(status, { Location: '/next' }), response()], JSON.stringify(f.identity()), { method: 'POST', body: 'payload' })
    assert.equal(result.calls[1].options.method, method)
    assert.equal(result.calls[1].options.extraData, body)
    assert(result.instances.every(request => request.destroyed))
  }
})

test('platform operation timeout survives the HTTP envelope while unknown transport failures remain network errors', async () => {
  for (const attached of [false, true]) {
    for (const code of [2300028, 2300006, undefined, '2300028', NaN]) {
      const f = fixture()
      if (attached) f.grant()
      const failed = await f.http([], attached ? JSON.stringify(f.identity()) : undefined, {}, {
        requestError: Object.assign(Error('private-platform-error-detail'), { code }),
      })
      assert.equal(failed.result.ok, false)
      assert.equal(failed.result.error.code, code === 2300028 ? 'timeout' : 'network_error')
      assert.equal(failed.result.error.retryable, true)
      assert.equal(failed.calls.length, 1)
      assert(failed.instances.every(request => request.requestCount === 1 && request.destroyed))
      assert(!JSON.stringify(failed.result).includes('private-platform-error-detail'))
      assert(!f.diagnostics.join(' ').includes('private-platform-error-detail'))
      assert(f.diagnostics.includes('platformCode=' + (typeof code === 'number' && Number.isFinite(code) ? code : 0)))
    }
  }
})

// A HEAD probe must use NetworkKit's body-free verb and retain the source timeout.
test('anonymous source HEAD uses the native verb without a custom GET override', async () => {
  const f = fixture()
  const out = await f.http([{responseCode:200,result:'',header:{'content-length':'2299450'}}], '',
    {method:'HEAD',timeoutMs:1500})
  assert.equal(out.calls.length,1)
  assert.equal(out.calls[0].options.method,'HEAD')
  assert.equal(out.calls[0].options.customMethod,undefined)
  assert.equal(out.calls[0].options.extraData,undefined)
  assert.equal(out.calls[0].options.readTimeout,1500)
  assert.equal(out.result.status,200)
  assert.equal(out.result.bodyText,'')
  assert.equal(f.fetched.length,0)
})
test('GET POST and extension verbs retain their request-method behavior', async () => {
  for(const method of ['GET','POST','PROPFIND']) {
    const f = fixture(), out = await f.http([response()], '', {method})
    assert.equal(out.calls[0].options.method,method==='POST'?'POST':'GET')
    assert.equal(out.calls[0].options.customMethod,method==='PROPFIND'?'PROPFIND':undefined)
  }
})


function homepageFixture({entry={sourceId:'one'},cached=[],fresh={ok:true,entries:[]},cacheFails=false,indexFails=false}={}){
 const source=fs.readFileSync(path.join(base,'SourcePackageMetadata.ets'),'utf8')
 const tree=ts.createSourceFile('importer',source,ts.ScriptTarget.Latest,true)
 const guard=tree.statements.find(n=>ts.isFunctionDeclaration(n)&&n.name?.text==='normalizeSourceHomepage')
 const exports={};vm.runInNewContext(ts.transpileModule(guard.getText(tree),{compilerOptions:{module:ts.ModuleKind.CommonJS}}).outputText,
  {exports,url:{URL:{parseURL:value=>new URL(value)}}})
 let cacheReads=0,fetches=0,savedReads=0;const pushed=[]
 const api=moduleFrom('SourceHomepageNavigation',name=>{
  if(name==='./SourcePackageImporter')return exports
  if(name==='./SourceHomepageSelection')return {selectedSourceHomepage:()=>undefined}
  if(name==='./SourceRuntimeAppRegistry')return {appSourceRuntimeRegistry:{lookup:id=>({entry:id==='one'?entry:undefined})}}
  if(name==='../common/RouterHelper')return {RouterHelper:{pushMangaWeb:params=>pushed.push(params)}}
  if(name==='./SourceIndexService')return {SourceIndexService:class{
   async loadSavedUrl(){savedReads++;return 'https://index.test/index.json'}
   async loadCachedIndex(){cacheReads++;if(cacheFails)throw Error('cache');return cached}
   async fetchIndex(){fetches++;if(indexFails)throw Error('network');return fresh}
  }}
  throw Error('unexpected navigation dependency '+name)
 })
 return {api,guard:exports.normalizeSourceHomepage,pushed,get reads(){return {cacheReads,fetches,savedReads}}}
}
test('homepage URL parsing preserves full HTTP(S) page paths and rejects non-navigation addresses',()=>{
 const {guard}=homepageFixture()
 for(const good of ['https://example.org/comics/?type=all#list','http://127.0.0.1:8080/comics/','https://例子.cn/漫画'])assert.equal(guard(good),good)
 for(const bad of [undefined,1,{},'', '/relative','//example.org','https:example.org','file:///local','data:text/html,hello','javascript:alert(1)',
  'https://user:secret@example.org/','https://example.org/ x',' https://example.org/','https://example.org/\\evil','https://example.org:99999/'])assert.equal(guard(bad),undefined)
})
test('installed homepage opens immediately even when browse failed, with no index IO or session grant',async()=>{
 const f=homepageFixture({entry:{sourceId:'one',packageHomepage:'https://website.example/comics/',webSessionOrigins:['https://session.example']}})
 assert.equal(await f.api.openSourceHomepage({},'one','Site',()=>true),true)
 assert.deepEqual({...f.pushed[0]},{url:'https://website.example/comics/',title:'Site',sourceId:'one'})
 assert.deepEqual(f.reads,{cacheReads:0,fetches:0,savedReads:0})
})
test('legacy packages use declared same-source cached homepage before fallback origins; unrelated/API fields are ignored',async()=>{
 const f=homepageFixture({entry:{sourceId:'one',webSessionOrigins:['https://session.example']},cached:[
  {id:'other',homepage:'https://wrong.example'},{id:'one',homepage:'https://website.example'}]})
 assert.equal(await f.api.resolveSourceHomepage({},'one'),'https://website.example');assert.equal(f.reads.fetches,0)
 const missing=homepageFixture({cached:[{id:'other',homepage:'https://wrong.example'},{id:'one',apiUrl:'https://api.example',icon:'https://cdn.example/icon.png'}]})
 assert.equal(await missing.api.resolveSourceHomepage({},'one'),undefined)
 assert.equal(await missing.api.resolveSourceHomepage({},'not-installed'),undefined)
})
test('existing explicit origin remains usable after an index cache failure without new fetches',async()=>{
 const f=homepageFixture({entry:{sourceId:'one',webSessionOrigins:['https://session.example']},cacheFails:true})
 assert.equal(await f.api.resolveSourceHomepage({},'one'),'https://session.example');assert.equal(f.reads.fetches,0)
})
test('old cached shape can adopt explicit homepage from fresh index metadata without installing a package',async()=>{
 const f=homepageFixture({cached:[{id:'one'}],fresh:{ok:true,entries:[{id:'one',homepage:'https://website.example'}]}})
 assert.equal(await f.api.resolveSourceHomepage({},'one'),'https://website.example');assert.equal(f.reads.fetches,1)
})
test('missing or failed optional metadata does not push an invalid page; retired route cannot open later',async()=>{
 for(const props of [{fresh:{ok:false,entries:[{id:'one',homepage:'https://website.example'}]}},{indexFails:true}]){
  const f=homepageFixture(props);assert.equal(await f.api.openSourceHomepage({},'one','Site',()=>true),false);assert.equal(f.pushed.length,0)
 }
 const f=homepageFixture({entry:{sourceId:'one',packageHomepage:'https://website.example'}})
 assert.equal(await f.api.openSourceHomepage({},'one','Site',()=>false),true);assert.equal(f.pushed.length,0)
})


// 2026-10-27 user decision: no address means no advertised action;
// retain independently known addresses even when browse/search contents fail.
test('ordinary source menus advertise only already-known website addresses',()=>{
 const file=path.join(base,'../pages/Index.ets'),sourceText=fs.readFileSync(file,'utf8').replace(/\bstruct /g,'class ')
 const tree=ts.createSourceFile('Index',sourceText,ts.ScriptTarget.Latest,true)
 const owner=tree.statements.find(n=>ts.isClassDeclaration(n)&&n.name?.text==='Index')
 const methods=['sourceHomepageMenuItem','sourceBrowseTitleBarOpts','sourceSearchTitleBarOpts']
 const body=methods.map(name=>owner.members.find(n=>n.name?.getText(tree)===name).getText(tree)).join('\n')
 const menuLimit = tree.statements.find(node => ts.isVariableStatement(node) &&
  node.declarationList.declarations.some(declaration => declaration.name.getText(tree) === 'SOURCE_ROUTE_TITLE_MENU_MAX_COUNT'))
 const subjectSource = menuLimit.getText(tree) + '\nexport class Subject {' + body + '}'
 const pushed=[];let savedDomain,settingsReads=0
 const exports={};vm.runInNewContext(ts.transpileModule(subjectSource,{compilerOptions:{module:ts.ModuleKind.CommonJS}}).outputText,{
  exports,AppStrings:{get:key=>key},$r:key=>key,sourceDisplayName:(_id,name)=>name,
  normalizeSourceHomepage:homepageFixture().guard,appSourcePackageManagerCache:{indexEntries:[]},
  selectedSourceHomepage(id){if(id==='com.copymanga.koma'){settingsReads++;return savedDomain?.replace('api.','www.')}return undefined},
  RouterHelper:{pushMangaWeb:params=>pushed.push({...params})},
  BottomBuilderShowType:{DIRECTLY_SHOW:1},SOURCE_BROWSE_TITLE_BOTTOM_HEIGHT:1,SOURCE_SEARCH_TITLE_BOTTOM_HEIGHT:1})
 const subject=new exports.Subject();subject.browseFieldContent=()=>({});subject.sourceSearchFieldContent=()=>({});subject.sourceRouteTitleBarOpts=opts=>opts
 subject.sourceBrowseOverflow=()=>({content:{label:'common_more_actions'}})
 const source={sourceId:'one',displayName:'Site',enabled:true,homepage:'https://site.example/'},chrome={visible:true,filtersAvailable:false,settingsAvailable:false,webSessionAvailable:false}
 for(const method of ['sourceBrowseTitleBarOpts','sourceSearchTitleBarOpts']){
  const opts=subject[method]({source,chrome})
  assert.deepEqual(Array.from(opts.menu.value,item=>item.content.label).filter(label=>label!=='common_more_actions'),['manga_detail_menu_open_webview'])
  assert.equal(opts.menu.value[0].content.isEnabled,true)
  const readsBefore=settingsReads
  opts.menu.value[0].content.action()
  assert.deepEqual(pushed.pop(),{url:source.homepage,sourceId:source.sourceId,title:source.displayName})
  assert.equal(settingsReads,readsBefore)
  chrome.webSessionAvailable=true
  const withSession=subject[method]({source,chrome})
  assert.deepEqual(Array.from(withSession.menu.value,item=>item.content.label).filter(label=>label!=='common_more_actions'),['manga_detail_menu_open_webview','source_web_open'])
  chrome.authenticationAvailable=true
  chrome.webLoginAvailable=true
  const withWebLogin=subject[method]({source,chrome})
  assert.deepEqual(Array.from(withWebLogin.menu.value,item=>item.content.label).filter(label=>label!=='common_more_actions'),['source_account_settings','manga_detail_menu_open_webview'])
  chrome.authenticationAvailable=false
  chrome.webLoginAvailable=false
  chrome.webSessionAvailable=false
  const absent=subject[method]({source:{...source,homepage:undefined},chrome})
  assert(!absent.menu?.value?.some(item=>item.content.label==='manga_detail_menu_open_webview'))
  const copy={sourceId:'com.copymanga.koma',displayName:'拷贝漫画',enabled:true,homepage:'https://www.mangacopy.com'}
  const openCopy=subject[method]({source:copy,chrome}).menu.value[0].content.action
  savedDomain='https://api.copy3000.com'
  openCopy()
  assert.deepEqual(pushed.pop(),{url:'https://www.copy3000.com',sourceId:copy.sourceId,title:copy.displayName})
  assert.equal(settingsReads,readsBefore+1)
  chrome.visible=false
  openCopy()
  assert.equal(pushed.length,0)
  assert.equal(settingsReads,readsBefore+1)
  chrome.visible=true
 }
})


test('documented Cloudflare mitigation marker crosses the host without exposing headers or granting a session', async () => {
  for (const status of [401, 403, 503]) {
    // The HTTP adapters can represent one header as text or a one-element list (052129346).
    for (const [name, value] of [['cf-mitigated', 'challenge'], ['CF-Mitigated', 'challenge'],
      ['Cf-Mitigated', 'challenge'], ['cf-mitigated', ['challenge']]]) {
      const f = fixture()
      const result = await f.http([{ responseCode: status, result: 'challenge-page-body', header: {
        [name]: value, 'set-cookie': 'private-response-cookie', 'cf-ray': 'private-ray-id',
      } }], JSON.stringify(f.identity()))
      assert.equal(result.result.ok, true)
      assert.equal(result.result.status, status)
      assert.equal(result.result.bodyText, 'challenge-page-body')
      assert.equal(result.result.accessSignal, 'challenge_required')
      assert.equal(result.result.networkPerformed, true)
      assert.equal(f.store.status('source.one').state, 'none')
      assert.equal(f.fetched.length, 0)
      assert.equal(f.configured.length, 0)
      assert.equal(result.calls.length, 1)
      for (const secret of ['private-response-cookie', 'private-ray-id']) {
        assert(!JSON.stringify(result.result).includes(secret))
        assert(!f.diagnostics.join(' ').includes(secret))
      }
      assert(!f.diagnostics.join(' ').includes('challenge-page-body'))
    }
  }
})

test('ordinary HTTP failures and body keywords do not become Cloudflare challenges', async () => {
  for (const header of [{}, {server:'cloudflare'}, {'cf-mitigated':'guardrails'},
    {'cf-mitigated':'Challenge'}, {'cf-mitigated':['challenge','guardrails']}, {'x-cf-mitigated':'challenge'}]) {
    const f = fixture()
    const body = '<html>challenge_required cf-chl /cdn-cgi/challenge-platform</html>'
    const result = await f.http([{responseCode:403,result:body,header}], '',
      {headers:{'cf-mitigated':'challenge'}})
    assert.deepEqual(result.result, {ok:true,status:403,bodyText:body,networkPerformed:true})
    assert.equal(result.calls.length,1)
    assert.equal(f.store.status('source.one').state,'none')
    assert(!f.diagnostics.some(line=>line.includes('signal=challenge_required')))
  }
})

test('missing or malformed response headers retain the existing HTTP result', async () => {
  for (const header of [undefined, null, '', [], 42]) {
    const f = fixture()
    const result = await f.http([{responseCode:200,result:'retained-body',header}], '')
    assert.deepEqual(result.result,{ok:true,status:200,bodyText:'retained-body',networkPerformed:true})
  }
})

test('challenge signal follows each response and retains only the allowed rejected URL', async () => {
  const f = fixture()
  const challenged = await f.http([response(403, {'cf-mitigated':'challenge'})], JSON.stringify(f.identity()),
    {url:'https://site.invalid/category/order/hits/page/1'})
  assert.equal(challenged.result.accessSignal,'challenge_required')
  assert.equal(f.store.launchUrl(f.registry,'source.one'),'https://site.invalid/category/order/hits/page/1')
  const ordinary = await f.http([response()], JSON.stringify(f.identity()))
  assert.equal(ordinary.result.accessSignal,undefined)
  const rejected = await f.http([response(403, {'cf-mitigated':'challenge'})], JSON.stringify(f.identity()),
    {url:'https://other.invalid/not-allowed'})
  assert.equal(rejected.result.accessSignal,'challenge_required')
  assert.equal(f.store.launchUrl(f.registry,'source.one'),'https://site.invalid/category/order/hits/page/1')
  assert.equal(f.store.status('source.one').state,'none')
  assert.equal(f.fetched.length,0)
})

test('API26 includes only the requested first-party partition while API23-25 keep the old overload', () => {
  for (const version of [23,24,25,26,27]) {
    const f=fixture(version);f.grant()
    const session=f.store.requestSession(f.identity(),'https://site.invalid/a?original=query')
    assert.equal(session.cookie,'private-cookie-value')
    assert.deepEqual(f.cookieReads,[version>=26?['https://site.invalid/a?original=query',false,true]:['https://site.invalid/a?original=query',false]])
    assert.equal(f.store.requestSession(f.identity(),'https://other.invalid/'),undefined)
    assert.equal(f.cookieReads.length,1,'an ungranted origin cannot read any cookie partition')
    f.reload()
    assert.deepEqual(f.cookieActions, ['enable-lazy', 'read'], 'only configure ArkWeb once, before the first cookie read')
    assert.equal(JSON.stringify(f.diagnostics).includes('private-cookie-value'),false)
  }
  const unavailable = fixture(26, false); unavailable.grant()
  unavailable.store.requestSession(unavailable.identity(), 'https://site.invalid/a')
  assert.deepEqual(unavailable.cookieReads, [['https://site.invalid/a', false]])
})

test('native session records only the clearance category, never a cookie value', async () => {
  const f=fixture();f.grant()
  for (const [cookie, state] of [['sid=secret', 'missing'], ['cf_clearance=', 'empty'],
    ['cf_clearance=secret', 'present'], ['cf_clearance=secret; cf_clearance=other', 'ambiguous']]) {
    f.setCookie(cookie);f.diagnostics.length=0
    await f.http([response()],JSON.stringify(f.identity()))
    assert.ok(f.diagnostics.includes('state='+state))
    assert.equal(JSON.stringify(f.diagnostics).includes('secret'),false)
  }
})


test('pending probe session is scoped and never publishes an ordinary request grant', () => {
  const f=fixture(26), id=f.identity(), pending=f.store.begin(f.registry,id.sourceId,'https://site.invalid/a')
  const proof={sessionId:pending.sessionId,initialUrl:'https://site.invalid/a',documentUrl:'https://site.invalid/a',userAgent:'ActualUA'}
  assert.equal(f.store.pendingRequestSession(id,'https://site.invalid/a',proof).cookie,'private-cookie-value')
  assert.equal(f.store.requestSession(id,'https://site.invalid/a'),undefined)
  assert.equal(f.store.status(id.sourceId).state,'none');assert.equal(f.writes.length,0)
  for (const bad of [{...proof,sessionId:'stale'},{...proof,initialUrl:'https://site.invalid/other'},
    {...proof,documentUrl:'https://other.invalid/'},{...proof,userAgent:'bad\r\nUA'}]) {
    assert.equal(f.store.pendingRequestSession(id,'https://site.invalid/a',bad),undefined)
  }
  assert.equal(f.store.pendingRequestSession(id,'https://other.invalid/a',proof),undefined)
  f.store.cancel(id.sourceId,pending.sessionId)
  assert.equal(f.store.pendingRequestSession(id,'https://site.invalid/a',proof),undefined)
})

test('successful native verification hands the exact original GET response over once without a duplicate network read', async () => {
  const f=fixture(26), context=JSON.stringify(f.identity()), pending=f.store.begin(f.registry,'source.one','https://site.invalid/a')
  const original=JSON.stringify({url:'https://site.invalid/a',method:'GET'})
  const result=await f.http([response(403),response(200),response(200)],context,{}, {afterInitial:async ({transport,execute})=>{
    assert.equal(await transport.probeSourceWebSession('source.one',pending.sessionId,'https://site.invalid/a','ActualUA',()=>true),true)
    assert.equal(f.store.status('source.one').state,'none');assert.equal(f.writes.length,0)
    f.store.complete('source.one',pending.sessionId,'https://site.invalid/a','ActualUA')
    const handed=JSON.parse(await execute(original,context))
    const repeated=JSON.parse(await execute(original,context))
    return {handed,repeated}
  }})
  assert.equal(result.calls.length,3,'initial refusal + probe + one later independent request')
  assert.equal(result.after.handed.status,200);assert.equal(result.after.repeated.status,200)
  assert.equal(f.diagnostics.filter(x=>x==='state=used_once').length,1)
  assert.equal(JSON.stringify(f.diagnostics).includes('cookie-value'),false)
})

test('a verified search response is reserved for its original search even when another sends the same GET', async () => {
  const f=fixture(26), first=f.guards.newSourceRuntimeOperationGuardId(), other=f.guards.newSourceRuntimeOperationGuardId()
  let releaseFirst=f.guards.registerSourceRuntimeOperationGuard(first,()=>true)
  const context=JSON.stringify({...f.identity(),operationGuardId:first})
  const otherContext=JSON.stringify({...f.identity(),operationGuardId:other})
  const pending=f.store.begin(f.registry,'source.one','https://site.invalid/a')
  const original=JSON.stringify({url:'https://site.invalid/a',method:'GET'})
  const r=await f.http([response(403),response(200,{},'verified'),response(200,{},'other')],context,{}, {
    afterInitial:async({transport,execute})=>{
      releaseFirst()
      assert.equal(await transport.probeSourceWebSession('source.one',pending.sessionId,'https://site.invalid/a','ActualUA',()=>true,first),true)
      f.store.complete('source.one',pending.sessionId,'https://site.invalid/a','ActualUA')
      const releaseOther=f.guards.registerSourceRuntimeOperationGuard(other,()=>true)
      const unrelated=JSON.parse(await execute(original,otherContext));releaseOther()
      releaseFirst=f.guards.registerSourceRuntimeOperationGuard(first,()=>true)
      const handed=JSON.parse(await execute(original,context));releaseFirst()
      return {unrelated,handed}
    },
  })
  assert.equal(r.calls.length,3)
  assert.equal(r.after.unrelated.bodyText,'other')
  assert.equal(r.after.handed.bodyText,'verified')
  assert.equal(f.diagnostics.filter(x=>x==='state=used_once').length,1)
})

test('a declared WebView landing can prove the original GET with only its original-origin session', async () => {
  const f = fixture(), original = 'https://site.invalid/a', landing = 'https://mobile.invalid/search'
  f.changeEntry(entry => ({ ...entry, webSessionOrigins: ['https://site.invalid', 'https://mobile.invalid'] }))
  const context = JSON.stringify(f.identity())
  const r = await f.http([response(403), response(200)], context, {}, {
    afterInitial: async ({ transport, execute }) => {
      const pending = f.store.begin(f.registry, 'source.one', original)
      assert.equal(await transport.probeSourceWebSession('source.one', pending.sessionId,
        'https://other.invalid/search', 'ActualUA', () => true), false)
      assert.throws(() => f.store.complete('source.one', pending.sessionId, landing, 'ActualUA'))
      assert.equal(await transport.probeSourceWebSession('source.one', pending.sessionId,
        landing, 'ActualUA', () => true), true)
      assert.equal(f.store.status('source.one').state, 'none')
      f.store.complete('source.one', pending.sessionId, original, 'ActualUA')
      return JSON.parse(await execute(JSON.stringify({ url: original, method: 'GET' }), context))
    },
  })
  assert.equal(r.after.status, 200)
  assert.deepEqual(r.calls.map(call => call.fullUrl), [original, original])
  assert.equal(f.fetched.includes(landing), false)
  assert.equal(f.store.status('source.one', 'https://mobile.invalid').state, 'none')
})

test('same-source searches retain their own rejected GET for verification', async () => {
  const f=fixture(26), first=f.guards.newSourceRuntimeOperationGuardId(), other=f.guards.newSourceRuntimeOperationGuardId()
  const releaseFirst=f.guards.registerSourceRuntimeOperationGuard(first,()=>true)
  const releaseOther=f.guards.registerSourceRuntimeOperationGuard(other,()=>true)
  const firstContext=JSON.stringify({...f.identity(),operationGuardId:first})
  const otherContext=JSON.stringify({...f.identity(),operationGuardId:other})
  const original=JSON.stringify({url:'https://site.invalid/a',method:'GET'})
  const r=await f.http([response(403),response(403),response(200,{},'first verified')],firstContext,{}, {
    afterInitial:async({transport,execute})=>{
      await execute(JSON.stringify({url:'https://site.invalid/b',method:'GET'}),otherContext)
      assert.equal(transport.sourceRejectedRequestUrl('source.one',first),'https://site.invalid/a')
      assert.equal(transport.sourceRejectedRequestUrl('source.one',other),'https://site.invalid/b')
      const pending=f.store.begin(f.registry,'source.one','https://site.invalid/a')
      assert.equal(await transport.probeSourceWebSession('source.one',pending.sessionId,'https://site.invalid/a','ActualUA',()=>true,first),true)
      f.store.complete('source.one',pending.sessionId,'https://site.invalid/a','ActualUA')
      const handed=JSON.parse(await execute(original,firstContext))
      transport.clearSourceRejectedRequest('source.one',first)
      assert.equal(transport.sourceRejectedRequestUrl('source.one',first),'')
      return handed
    },
  })
  releaseFirst();releaseOther()
  assert.equal(r.calls.length,3)
  assert.equal(r.calls[2].fullUrl,'https://site.invalid/a')
  assert.equal(r.after.bodyText,'first verified')
})

test('multiple different rejected GETs in one search cannot be mistaken for the challenged request', async () => {
  const f=fixture(), id=f.guards.newSourceRuntimeOperationGuardId()
  const release=f.guards.registerSourceRuntimeOperationGuard(id,()=>true)
  const context=JSON.stringify({...f.identity(),operationGuardId:id})
  const r=await f.http([response(403),response(403)],context,{}, {afterInitial:async({transport,execute})=>{
    await execute(JSON.stringify({url:'https://site.invalid/b',method:'GET'}),context)
    const pending=f.store.begin(f.registry,'source.one','https://site.invalid/a')
    return {url:transport.sourceRejectedRequestUrl('source.one',id),
      probed:await transport.probeSourceWebSession('source.one',pending.sessionId,'https://site.invalid/a','ActualUA',()=>true,id)}
  }})
  release()
  assert.equal(r.calls.length,2)
  assert.equal(r.after.url,'')
  assert.equal(r.after.probed,false)
})

test('source-provided challenge ID selects only its own actual rejected GET', async () => {
  const f=fixture(), id=f.guards.newSourceRuntimeOperationGuardId()
  const release=f.guards.registerSourceRuntimeOperationGuard(id,()=>true)
  const context=JSON.stringify({...f.identity(),operationGuardId:id})
  const r=await f.http([response(403),response(403)],context,{wantChallengeRequestId:true,headers:{'User-Agent':'Source UA'}}, {
    afterInitial:async({transport,execute})=>{
      const later=JSON.parse(await execute(JSON.stringify({url:'https://site.invalid/b',method:'GET',wantChallengeRequestId:true}),context))
      return { transport,later }
    },
  })
  assert.equal(typeof r.result.challengeRequestId,'string')
  assert.notEqual(r.result.challengeRequestId,r.after.later.challengeRequestId)
  const transport=r.after.transport
  assert.equal(transport.sourceRejectedRequestUrl('source.one',id),'')
  transport.selectSourceRejectedRequest('source.one',id,r.result.challengeRequestId)
  assert.equal(transport.sourceRejectedRequestUrl('source.one',id),'https://site.invalid/a')
  transport.selectSourceRejectedRequest('source.one',id,'forged')
  assert.equal(transport.sourceRejectedRequestUrl('source.one',id),'')
  transport.selectSourceRejectedRequest('another.source',id,r.after.later.challengeRequestId)
  assert.equal(transport.sourceRejectedRequestUrl('another.source',id),'')
  transport.clearSourceRejectedRequest('source.one',id)
  assert.equal(transport.sourceRejectedRequestUrl('source.one',id),'')
  transport.selectSourceRejectedRequest('source.one',id,r.result.challengeRequestId)
  assert.equal(transport.sourceRejectedRequestUrl('source.one',id),'')
  release()
})

test('opted-in verification documents use their own URL regardless of status and cannot complete on HTTP success alone', async () => {
  const f = fixture()
  const id = f.guards.newSourceRuntimeOperationGuardId()
  const release = f.guards.registerSourceRuntimeOperationGuard(id, () => true)
  const context = JSON.stringify({ ...f.identity(), operationGuardId: id })
  try {
    const result = await f.http([response(200), response(200), response(202), response(200)], context, {
      wantChallengeRequestId: 'document',
    }, {
      afterInitial: async ({ transport, execute }) => {
        const normal = JSON.parse(await execute(JSON.stringify({
          url: 'https://site.invalid/b', method: 'GET', wantChallengeRequestId: true,
        }), context))
        assert.equal(normal.challengeRequestId, undefined)
        const accepted = JSON.parse(await execute(JSON.stringify({
          url: 'https://site.invalid/form', method: 'GET', wantChallengeRequestId: 'document',
        }), context))
        const unrelated = JSON.parse(await execute(JSON.stringify({
          url: 'https://other.invalid/form', method: 'GET', wantChallengeRequestId: 'document',
        }), context))
        assert.equal(unrelated.challengeRequestId, undefined)
        return { transport, accepted }
      },
    })
    const { transport, accepted } = result.after
    assert.equal(transport.sourceRejectedRequestUrl('source.one', id), '')
    for (const [requestId, url] of [[result.result.challengeRequestId, 'https://site.invalid/a'],
      [accepted.challengeRequestId, 'https://site.invalid/form']]) {
      assert.equal(typeof requestId, 'string')
      transport.selectSourceRejectedRequest('source.one', id, requestId)
      assert.equal(transport.sourceRejectedRequestUrl('source.one', id), url)
      assert.equal(transport.sourceRejectedRequestRequiresDocumentReadiness('source.one', id), true)
      const pending = f.store.begin(f.registry, 'source.one', url)
      assert.equal(await transport.probeSourceWebSession('source.one', pending.sessionId, url, 'ActualUA', () => true, id), false)
      f.store.cancel('source.one', pending.sessionId)
    }
    assert.equal(result.calls.length, 4)
    transport.clearSourceRejectedRequest('source.one', id)
    assert.equal(transport.sourceRejectedRequestUrl('source.one', id), '')
  } finally {
    release()
  }
})

test('an unrelated concurrent search request cannot consume the verified original response', async () => {
  const f=fixture(26), context=JSON.stringify(f.identity())
  const pending=f.store.begin(f.registry,'source.one','https://site.invalid/a')
  const original=JSON.stringify({url:'https://site.invalid/a',method:'GET'})
  const result=await f.http([response(403),response(200),response(200),response(200)],context,{}, {
    afterInitial:async ({transport,execute})=>{
      assert.equal(await transport.probeSourceWebSession('source.one',pending.sessionId,'https://site.invalid/a','ActualUA',()=>true),true)
      f.store.complete('source.one',pending.sessionId,'https://site.invalid/a','ActualUA')
      await execute(JSON.stringify({url:'https://site.invalid/other',method:'GET'}),context)
      const handed=JSON.parse(await execute(original,context))
      const repeated=JSON.parse(await execute(original,context))
      return {handed,repeated}
    },
  })
  assert.equal(result.calls.length,4,'refusal + verification + unrelated request + later independent original')
  assert.equal(result.after.handed.status,200)
  assert.equal(result.after.repeated.status,200)
  assert.equal(f.diagnostics.filter(x=>x==='state=used_once').length,1)
})

test('failed native probe keeps the pending manual completion usable and does not cache a refused response', async () => {
  const f=fixture(), context=JSON.stringify(f.identity()), pending=f.store.begin(f.registry,'source.one','https://site.invalid/a')
  const r=await f.http([response(403),response(403),response(200)],context,{}, {afterInitial:async ({transport,execute})=>{
    const ready=await transport.probeSourceWebSession('source.one',pending.sessionId,'https://site.invalid/a','ActualUA',()=>true)
    assert.equal(ready,false);assert.equal(f.store.status('source.one').state,'none')
    f.store.complete('source.one',pending.sessionId,'https://site.invalid/a','ActualUA')
    return JSON.parse(await execute(JSON.stringify({url:'https://site.invalid/a',method:'GET'}),context))
  }})
  assert.equal(r.calls.length,3);assert.equal(r.after.status,200)
  assert.equal(f.diagnostics.includes('state=used_once'),false)
})

for (const request of [{method:'POST'},{method:'HEAD'},{method:'GET',body:'payload'}]) {
  test('verification never probes a rejected '+JSON.stringify(request),async ()=>{
    const f=fixture(), pending=f.store.begin(f.registry,'source.one','https://site.invalid/a')
    const r=await f.http([response(403)],JSON.stringify(f.identity()),request,{afterInitial:async({transport})=>
      transport.probeSourceWebSession('source.one',pending.sessionId,'https://site.invalid/a','ActualUA',()=>true)})
    assert.equal(r.after,false);assert.equal(r.calls.length,1)
  })
}

for (const changed of ['document','session','package','route']) test('pending probe cannot leave its '+changed+' boundary', async()=>{
  const f=fixture(), context=JSON.stringify(f.identity()),pending=f.store.begin(f.registry,'source.one','https://site.invalid/a')
  const r=await f.http([response(403)],context,{}, {afterInitial:async({transport})=>{
    if(changed==='package')f.changeEntry(e=>({...e,wasmPath:'/app/replaced.wasm'}))
    return transport.probeSourceWebSession('source.one',changed==='session'?'wrong':pending.sessionId,
      changed==='document'?'https://other.invalid/a':'https://site.invalid/a','ActualUA',()=>changed!=='route')
  }})
  assert.equal(r.after,false);assert.equal(r.calls.length,1)
})

test('a cancelled in-flight verification cannot publish a response or grant after navigation',async()=>{
  const f=fixture(), context=JSON.stringify(f.identity()),pending=f.store.begin(f.registry,'source.one','https://site.invalid/a')
  let resolve, current=true;const deferred=new Promise(r=>resolve=r)
  const r=await f.http([response(403),deferred],context,{}, {afterInitial:async({transport})=>{
    const probe=transport.probeSourceWebSession('source.one',pending.sessionId,'https://site.invalid/a','ActualUA',()=>current)
    await new Promise(r=>setImmediate(r));current=false
    transport.cancelSourceWebProbe('source.one',pending.sessionId);f.store.cancel('source.one',pending.sessionId)
    resolve(response(200));return probe
  }})
  assert.equal(r.after,false);assert.equal(f.writes.length,0);assert.equal(f.store.status('source.one').state,'none')
  assert.equal(f.diagnostics.includes('state=ready_for_original_request'),false)
})

test('native verification refuses an off-origin redirect before issuing its next request',async()=>{
  const f=fixture(), pending=f.store.begin(f.registry,'source.one','https://site.invalid/a')
  const r=await f.http([response(403),response(302,{location:'https://other.invalid/'})],JSON.stringify(f.identity()),{},
    {afterInitial:async({transport})=>transport.probeSourceWebSession('source.one',pending.sessionId,'https://site.invalid/a','ActualUA',()=>true)})
  assert.equal(r.after,false);assert.equal(r.calls.length,2);assert.ok(r.calls.every(c=>c.fullUrl==='https://site.invalid/a'))
})

test('HTTP200 still marked as a challenge is not a successful verification',async()=>{
  const f=fixture(), pending=f.store.begin(f.registry,'source.one','https://site.invalid/a')
  const r=await f.http([response(403),response(200,{'cf-mitigated':'challenge'})],JSON.stringify(f.identity()),{},
    {afterInitial:async({transport})=>transport.probeSourceWebSession('source.one',pending.sessionId,'https://site.invalid/a','ActualUA',()=>true)})
  assert.equal(r.after,false);assert.equal(f.writes.length,0)
})

for(const change of ['request','session','package','cancel'])test('verified response is not reused after '+change,async()=>{
  const f=fixture(),context=JSON.stringify(f.identity()),pending=f.store.begin(f.registry,'source.one','https://site.invalid/a')
  const r=await f.http([response(403),response(200),response(200)],context,{}, {afterInitial:async({transport,execute})=>{
    assert.equal(await transport.probeSourceWebSession('source.one',pending.sessionId,'https://site.invalid/a','ActualUA',()=>true),true)
    if(change==='cancel')transport.cancelSourceWebProbe('source.one',pending.sessionId)
    f.store.complete('source.one',pending.sessionId,'https://site.invalid/a','ActualUA')
    if(change==='session')f.grant()
    if(change==='package')f.changeEntry(e=>({...e,wasmPath:'/app/replaced.wasm'}))
    return JSON.parse(await execute(JSON.stringify({url:change==='request'?'https://site.invalid/b':'https://site.invalid/a',method:'GET'}),context))
  }})
  assert.equal(r.calls.length,3);assert.equal(r.after.status,200)
  assert.equal(f.diagnostics.includes('state=used_once'),false)
  if(change==='package')assert.equal(r.calls[2].options.header.Cookie,undefined)
})


test('HTTP hop diagnostics distinguish a timeout before headers from one after headers, without retaining header content', async () => {
  for (const headersBeforeError of [false, true]) {
    const f = fixture()
    const failed = await f.http([], '{}', { url: 'https://site.invalid/a?ticket=PRIVATE_TICKET' }, { headersBeforeError,
      requestError: Object.assign(Error('PRIVATE_ERROR'), { code: 2300028 }) })
    assert.equal(failed.result.error.code, 'timeout')
    assert.equal(failed.instances[0].destroyed, true)
    assert.equal(failed.instances[0].listeners.size, 0)
    assert.ok(f.diagnostics.some(line => line.includes('headersReceived=' + headersBeforeError)))
    assert.ok(!f.diagnostics.join(' ').includes('PRIVATE_'))
    // d3017ad1d records the host for timing comparisons, never the URL or its query.
    assert.ok(f.diagnostics.some(line => line.includes('host=site.invalid')))
    assert.ok(!f.diagnostics.join(' ').includes('https://site.invalid'))
  }
})

test('HTTP request is destroyed if detaching its headers listener fails', async () => {
  const f = fixture()
  const result = await f.http([response(200)], '{}', {}, { offFailure: true })
  assert.equal(result.instances.length, 1)
  assert.equal(result.instances[0].destroyed, true)
  const failed = await f.http([], '{}', {}, { offFailure: true, destroyFailure: true,
    requestError: Object.assign(Error('network timeout'), { code: 2300028 }) })
  assert.equal(failed.result.error.code, 'timeout')
  assert.equal(failed.instances[0].destroyed, true)
})

test('HTTP response diagnostics expose only finite cumulative timing checkpoints and leave the response unchanged', async () => {
  const f = fixture()
  const reply = { ...response(), performanceTiming: { dnsTiming: 2.5, tcpTiming: 4, tlsTiming: 8,
    firstReceiveTiming: 12, totalFinishTiming: 14, responseBodyTiming: NaN, totalTiming: Infinity } }
  const result = await f.http([reply], '{}', { url: 'https://site.invalid/a?ticket=private' })
  assert.equal(result.result.status, 200)
  assert.equal(result.result.bodyText, 'public-body')
  assert.equal(result.instances[0].listeners.size, 0)
  const timing = f.diagnostics.find(line => line.includes('dnsDoneMs='))
  assert.ok(timing, 'completed responses provide the platform timing checkpoints')
  assert.ok(timing.includes('dnsDoneMs=2.5 tcpDoneMs=4 tlsDoneMs=8 firstByteMs=12 finishMs=14'))
  assert.ok(!/NaN|Infinity|private|https:\/\/site\.invalid/.test(timing))
})

test('mirror grants retain independent origin identities across restart and revoke on replacement', () => {
  const f = fixture()
  f.changeEntry(entry => ({ ...entry, webSessionOrigins: ['https://site.invalid', 'https://mirror.invalid'] }))
  for (const [origin, ua] of [['https://site.invalid', 'SiteUA'], ['https://mirror.invalid', 'MirrorUA']]) {
    const pending = f.store.begin(f.registry, 'source.one', origin + '/verify')
    f.store.complete('source.one', pending.sessionId, origin + '/done', ua)
  }
  assert.equal(f.store.requestSession(f.identity(), 'https://site.invalid/page').userAgent, 'SiteUA')
  assert.equal(f.store.requestSession(f.identity(), 'https://mirror.invalid/page').userAgent, 'MirrorUA')
  const restarted = f.reload()
  assert.equal(restarted.requestSession(f.identity(), 'https://site.invalid/page').userAgent, 'SiteUA')
  assert.equal(restarted.requestSession(f.identity(), 'https://mirror.invalid/page').userAgent, 'MirrorUA')
  // A mirror URL and source ID alone cannot distinguish a replaced package.
  // This legacy install uses its original package identity as its storage key.
  const storageIdentity = f.identity().packageIdentity
  assert.deepEqual(JSON.parse(JSON.stringify(restarted.exportBackupSessions())), [
    { sourceId: 'source.one', storageIdentity, origin: 'https://site.invalid', url: 'https://site.invalid/',
      userAgent: 'SiteUA', cookie: 'private-cookie-value' },
    { sourceId: 'source.one', storageIdentity, origin: 'https://mirror.invalid', url: 'https://mirror.invalid/',
      userAgent: 'MirrorUA', cookie: 'private-cookie-value' },
  ])
  f.changeEntry(entry => ({ ...entry, manifestVersion: '2' }))
  assert.equal(restarted.exportBackupSessions().length, 0)
  assert.equal(restarted.requestSession(f.identity(), 'https://site.invalid/page'), undefined)
  assert.equal(restarted.requestSession(f.identity(), 'https://mirror.invalid/page'), undefined)
})

test('declared public GET redirect drops prior-origin credentials without creating a grant', async () => {
  const f = fixture()
  f.changeEntry(e => ({ ...e, webSessionOrigins: ['https://site.invalid', 'https://mobile.invalid'] }))
  f.grant()
  const headers = { Cookie: 'source-private', Authorization: 'Bearer private', 'X-Api-Key': 'private',
    Referer: 'https://site.invalid/private', 'User-Agent': 'SourceUA', Accept: 'text/html',
    'Cache-Control': 'no-cache', 'Sec-Fetch-Dest': 'image', 'Sec-CH-UA-Mobile': '?1' }
  const r = await f.http([response(301, { Location: 'https://mobile.invalid/chapter' }), response()],
    JSON.stringify(f.identity()), { headers })
  assert.equal(r.result.status, 200)
  assert.equal(r.calls.length, 2)
  assert.equal(r.calls[0].options.header.Cookie, 'private-cookie-value')
  assert.deepEqual(JSON.parse(JSON.stringify(r.calls[1].options.header)), { 'User-Agent': 'SourceUA', Accept: 'text/html' })
  assert.equal(f.fetched.includes('https://mobile.invalid/chapter'), false)
  assert.equal(f.store.status('source.one', 'https://mobile.invalid').state, 'none')
  assert.equal(f.configured.length, 0)
  assert(r.instances.every(request => request.destroyed))
})

test('redirected target challenge is probed at that origin and handed back only to the original GET', async () => {
  const f = fixture(), initial = 'https://site.invalid/a', target = 'https://mobile.invalid/a'
  f.changeEntry(e => ({ ...e, webSessionOrigins: ['https://site.invalid', 'https://mobile.invalid'] }))
  f.grant()
  const headers = { Cookie: 'source-private', Authorization: 'Bearer private', Accept: 'text/html',
    Referer: 'https://site.invalid/private', 'Cache-Control': 'no-cache', 'Sec-Fetch-Dest': 'image' }
  const context = JSON.stringify(f.identity())
  const r = await f.http([response(301, { location: target }), response(403), response()], context, { headers }, {
    afterInitial: async ({ transport, execute }) => {
      const pending = f.store.begin(f.registry, 'source.one', target)
      f.setCookie('mobile-session')
      assert.equal(await transport.probeSourceWebSession('source.one', pending.sessionId, target, 'MobileUA', () => true), true)
      f.store.complete('source.one', pending.sessionId, target, 'MobileUA')
      return JSON.parse(await execute(JSON.stringify({ url: initial, method: 'GET', headers }), context))
    },
  })
  assert.equal(r.result.status, 403)
  assert.equal(r.after.status, 200)
  assert.deepEqual(r.calls.map(call => call.fullUrl), [initial, target, target])
  assert.equal(r.calls[1].options.header.Cookie, undefined)
  assert.equal(r.calls[2].options.header.Cookie, 'mobile-session')
  assert.equal(r.calls[2].options.header.Authorization, undefined)
  assert.equal(r.calls[2].options.header['User-Agent'], 'MobileUA')
  for (const call of r.calls.slice(1)) {
    assert.equal(call.options.header.Referer, undefined)
    assert.equal(call.options.header['Cache-Control'], undefined)
    assert.equal(call.options.header['Sec-Fetch-Dest'], undefined)
  }
  assert.equal(f.diagnostics.includes('state=used_once'), true)
})

test('effective response URL requires an installed HTTPS scope and keeps credentials on the starting origin', async () => {
  const f = fixture()
  const final = 'https://viewer.invalid/read?cid=demo%2Ftoken'
  const redirect = () => ({ responseCode: 302, result: '', header: { location: [final] } })
  const read = { includeResponseUrl: true, headers: { Accept: 'text/html', Referer: 'https://site.invalid/reader',
    'Cache-Control': 'no-cache', 'Sec-Fetch-Dest': 'document' } }
  const noGrant = await f.http([redirect()], JSON.stringify(f.identity()), read)
  assert.equal(noGrant.result.error.code, 'invalid_request')
  assert.equal(noGrant.calls.length, 0)

  f.changeEntry(entry => ({ ...entry, websitePolicy: { responseUrlOrigins: ['https://site.invalid', 'https://viewer.invalid'] } }))
  f.grant()
  const context = JSON.stringify(f.identity())
  const success = await f.http([redirect(), { responseCode: 200, result: 'reader', header: {} }], context, read)
  assert.equal(success.result.responseUrl, final)
  assert.equal(success.result.bodyText, 'reader')
  assert.ok(success.calls[0].options.header.Cookie)
  assert.deepEqual(Object.keys(success.calls[1].options.header), ['Accept'])

  const sourceSession = await f.http([redirect(), response()], context, { ...read, session: 'source' })
  assert.equal(sourceSession.result.responseUrl, final)
  assert.deepEqual(Object.keys(sourceSession.calls[1].options.header), ['Accept'])

  const rejected = await f.http([{ ...redirect(), header: { Location: 'https://other.invalid/read' } }], context, read)
  assert.equal(rejected.result.error.code, 'invalid_request')
  assert.equal(rejected.calls.length, 1)
})

test('verified document and final URL compose for one admitted request', async () => {
  const f = fixture()
  const url = 'https://site.invalid/a'
  f.changeEntry(entry => ({ ...entry,
    websitePolicy: { responseUrlOrigins: ['https://site.invalid'], renderedDocumentFallback: true },
  }))
  const handle = f.guards.newSourceRuntimeOperationGuardId()
  const release = f.guards.registerSourceRuntimeOperationGuard(handle, () => true)
  const { sourceId } = f.identity()
  const context = JSON.stringify({ ...f.identity(), operationGuardId: handle })
  const request = { url, method: 'GET', responseMetadata: { finalUrl: true }, wantChallengeRequestId: 'document' }
  try {
    const result = await f.http([response(403), response(404)], context, request, {
      afterInitial: async ({ transport, execute, initial }) => {
        // The successful result is the visible document at the same URL.
        assert.ok(initial.challengeRequestId)
        transport.selectSourceRejectedRequest(sourceId, handle, initial.challengeRequestId)
        const pending = f.store.begin(f.registry, sourceId, url)
        assert.equal(transport.stageSourceWebDocument(sourceId, pending.sessionId, handle,
          'https://site.invalid/wrong', '<main>wrong request</main>'), false)
        assert.equal(transport.stageSourceWebDocument(sourceId, pending.sessionId, handle,
          url, '<main>authorized document</main>'), true)
        f.store.complete(sourceId, pending.sessionId, url, 'ActualWebViewUA')
        const once = JSON.parse(await execute(JSON.stringify(request), context))
        const again = JSON.parse(await execute(JSON.stringify(request), context))
        return { once, again }
      },
    })
    assert.equal(result.result.status, 403)
    assert.equal(result.result.responseUrl, url)
    assert.equal(result.after.once.responseUrl, url)
    assert.equal(result.after.once.bodyText, '<main>authorized document</main>')
    assert.equal(result.after.once.networkPerformed, false)
    assert.equal(result.after.again.status, 404)
    assert.equal(result.calls.length, 2)
  } finally {
    release()
  }
})

test('declared target does not authorize anonymous cross-origin POST redirect', async () => {
  const f = fixture()
  f.changeEntry(e => ({ ...e, webSessionOrigins: ['https://site.invalid', 'https://mobile.invalid'] }))
  f.grant()
  const r = await f.http([response(302, { location: 'https://mobile.invalid/login' })], JSON.stringify(f.identity()),
    { method: 'POST', body: 'private-content' })
  assert.equal(r.calls.length, 1)
  assert.equal(r.result.error.code, 'web_session_redirect_rejected')
})

test('binary source HTTP preserves public IMAGE headers across redirects and isolates each origin cookie session', async () => {
  const f = fixture()
  const bytes = Uint8Array.from([0, 255, 137, 80, 78, 71, 0, 128])
  const context = JSON.stringify(f.identity())
  // Pinned Madara.getImageRequest sets the full page.url, while bare Fetch.IMAGE
  // has no FromPage tag. Keep that explicit public Referer rather than apply
  // Web-grant credential filtering to the source's separate HTTP Cookie jar.
  const publicHeaders = { Referer: 'https://site.invalid/manga/work/c-104/?style=list',
    Accept: 'image/avif,image/webp,image/*,*/*;q=0.8', 'Accept-Language': 'zh-CN,zh;q=0.9',
    'Accept-Encoding': 'gzip, deflate, br', 'User-Agent': 'SourceUA',
    'Cache-Control': 'no-cache', Pragma: 'no-cache', Priority: 'u=5, i',
    'Sec-Fetch-Mode': 'no-cors', 'Sec-Fetch-Dest': 'image', 'Sec-Fetch-Site': 'cross-site',
    'Sec-Fetch-Storage-Access': 'none', 'Sec-CH-UA': '"Chromium";v="131"', 'Sec-CH-UA-Mobile': '?1',
    'Sec-CH-UA-Platform': '"Android"', 'Sec-CH-UA-Full-Version-List': '"Chromium";v="131.0.0.0"' }
  const request = { session: 'source', responseKind: 'bodyBytes', headers: { ...publicHeaders,
    Cookie: 'explicit=origin-only', Authorization: 'Bearer origin-only',
    'Proxy-Authorization': 'Basic origin-only', 'X-Api-Key': 'origin-only' } }
  const initial = { responseCode: 302, result: new ArrayBuffer(0), header: {
    Location: 'https://cdn.invalid/image', 'Set-Cookie': ['own-session=one; Secure; HttpOnly; Path=/'] } }
  const target = { responseCode: 200, result: bytes.buffer, header: {
    'Set-Cookie': ['cdn-session=two; Secure; HttpOnly; Path=/'] } }
  const result = await f.http([initial, target, response(), response()], context, request, {
    afterInitial: async ({ execute }) => {
      const cdn = JSON.parse(await execute(JSON.stringify({
        url: 'https://cdn.invalid/next', method: 'GET', session: 'source',
      }), context))
      const site = JSON.parse(await execute(JSON.stringify({
        url: 'https://site.invalid/next', method: 'GET', session: 'source',
      }), context))
      return { cdn, site }
    },
  })
  assert.deepEqual([...Buffer.from(result.result.bodyBase64, 'base64')], [...bytes])
  assert.equal(result.result.bodyText, '')
  assert.deepEqual(JSON.parse(JSON.stringify(result.calls[1].options.header)), publicHeaders)
  assert.equal(result.after.cdn.status, 200)
  assert.equal(result.after.site.status, 200)
  assert.equal(result.calls[2].options.header.Cookie, 'cdn-session=two')
  assert.equal(result.calls[3].options.header.Cookie, 'own-session=one')
  assert.equal(result.calls[3].options.header['User-Agent'], undefined)
  assert.equal(result.calls[0].options.maxLimit, 1024 * 1024)
  assert.equal(result.calls[1].options.maxLimit, 1024 * 1024)
  assert.equal(Object.hasOwn(result.calls[3].options, 'maxLimit'), false)
  assert.equal(f.cookieReads.length, 0)
  assert(result.instances.every(request => request.destroyed))
})

test('binary upload reaches NetworkKit as bytes and public response headers retain error data without cookies', async () => {
  const f = fixture(), context = JSON.stringify(f.identity())
  const request = { method: 'POST', requestBytes: 'AP+A', responseMetadata: { headers: true } }
  const result = await f.http([{ responseCode: 404, result: 'not found', header: {
    'Content-Type': ['application/octet-stream', 'image/png'], 'Set-Cookie': ['private=secret; Secure'],
  } }], context, request)
  assert.deepEqual([...new Uint8Array(result.calls[0].options.extraData)], [0, 255, 128])
  assert.equal(result.result.status, 404)
  assert.equal(result.result.bodyText, 'not found')
  assert.deepEqual([...result.result.headers['content-type']], ['application/octet-stream', 'image/png'])
  assert.equal(Object.hasOwn(result.result.headers, 'set-cookie'), false)
  for (const invalid of [{ ...request, requestBytes: 'A===' }, { ...request, method: 'GET' }]) {
    const rejected = await f.http([], context, invalid)
    assert.equal(rejected.calls.length, 0)
    assert.equal(rejected.result.ok, false)
  }
})

test('native source cookies isolate origin, installation and path, and honour deletion', () => {
  const { SourceHttpCookieJar } = moduleFrom('SourceHttpCookieJar', () => ({ url: { URL } }))
  const jar = new SourceHttpCookieJar()
  const url = 'https://site.invalid/search/form'
  jar.accept('source', 'package', url, { 'set-cookie': [
    'token=one; Secure; HttpOnly; Path=/search; Max-Age=600',
    'escape=secret; Domain=other.invalid; Path=/',
  ] })
  assert.equal(jar.headers('source', 'package', url, {}).Cookie, 'token=one')
  for (const [source, pkg, target] of [
    ['other', 'package', url], ['source', 'replacement', url],
    ['source', 'package', 'https://site.invalid/searching'],
    ['source', 'package', 'https://other.invalid/search/form'],
  ]) assert.equal(jar.headers(source, pkg, target, {}).Cookie, undefined)
  assert.equal(jar.headers('source', 'package', url, { Cookie: 'night=1' }).Cookie, 'token=one; night=1')
  jar.accept('source', 'package', url, { 'Set-Cookie': ['token=gone; Path=/search; Max-Age=0'] })
  assert.equal(jar.headers('source', 'package', url, {}).Cookie, undefined)
  jar.accept('source', 'package', url, { 'Set-Cookie': ['default-path=one; Secure'] })
  assert.equal(jar.headers('source', 'package', 'https://site.invalid/search', {}).Cookie, 'default-path=one')
  assert.equal(jar.headers('source', 'package', 'https://site.invalid/searching', {}).Cookie, undefined)
})

test('a source HTTP cookie session rejects redirects to plain HTTP', async () => {
  const f = fixture()
  const result = await f.http([response(302, { Location: 'http://site.invalid/next' })],
    JSON.stringify(f.identity()), { session: 'source' })
  assert.equal(result.calls.length, 1)
  assert.equal(result.result.error.code, 'invalid_response')
})
