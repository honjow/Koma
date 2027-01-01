const assert = require('node:assert/strict')
const test = require('node:test')
const fs = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')
const { setImmediate: tick } = require('node:timers/promises')
const ts = require(process.env.KOMA_TYPESCRIPT_PATH ||
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')

const etsRoot = path.resolve(__dirname, '../entry/src/main/ets')
const readEts = relative => fs.readFileSync(path.join(etsRoot, relative), 'utf8')

function transpile(source) {
  return ts.transpileModule(source, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  }).outputText
}

function loadModule(relative, requireMock = () => ({}), globals = {}) {
  const exports = {}
  const js = transpile(readEts(relative))
  vm.runInNewContext(js, { exports, require: requireMock, Date, JSON, Math, Object, Array, Map, Set, Promise, Error, Number, String, Boolean, ...globals })
  return exports
}

function stripArkUiDecorators(text) {
  return text
    .replace(/@(ComponentV2|ObservedV2|Trace|Local|Param|Event|Computed|Builder|BuilderParam)\s+/g, '')
    .replace(/@Monitor\([^)]*\)\s+/g, '')
}

function classMembers(relative, className, memberNames, globals = {}) {
  const raw = readEts(relative).replace(/\bexport\s+struct\s+/g, 'export class ')
  const tree = ts.createSourceFile(relative, raw, ts.ScriptTarget.Latest, true, ts.ScriptKind.TS)
  const owner = tree.statements.find(node => ts.isClassDeclaration(node) && node.name?.text === className)
  assert.ok(owner, `Missing class ${className} in ${relative}`)
  const body = memberNames.map(name => {
    const member = owner.members.find(node => node.name?.getText(tree) === name)
    assert.ok(member, `Missing member ${className}.${name} in ${relative}`)
    return stripArkUiDecorators(member.getText(tree))
  }).join('\n')
  const exports = {}
  vm.runInNewContext(transpile(`export class Subject { ${body} }`), {
    exports, Date, JSON, Math, Object, Array, Map, Set, Promise, Error, Number, String, Boolean, ...globals,
  })
  return new exports.Subject()
}

function workerClientFixture(execute) {
  const identity = loadModule('sourceRuntime/SourceRuntimeExecutionIdentity.ets')
  const locale = loadModule('sourceRuntime/SourceLocale.ets')
  const environment = loadModule('sourceRuntime/SourceRuntimeEnvironment.ets', name =>
    name === './SourceLocale' ? locale : { connectLanguageState: () => ({ effectiveLocale: '' }) })
  return loadModule('sourceRuntime/SourceRuntimeWorkerClient.ets', name => {
    if (name === './SourceRuntimeEnvironment') return environment
    if (name === './SourceBodyHost') return { SourceBodyHost: { available: () => false, handoff: response => response, finishCall: () => {} } }
    if (name === '@kit.ArkTS') return { taskpool: { execute } }
    if (name === './SourceRuntimeExecutionIdentity') return identity
    if (name === './SourcePrivateSessionHost') return { SourcePrivateSessionHost: {
      callAdmission: () => () => true,
      beginCall: context => ({ id: '', httpContextJson: context }),
      finishCall: () => {},
      webTokenResultIsCurrent: () => true,
    } }
    if (name === './SourceRuntimeWorker') return {}
    throw new Error('Unexpected worker dependency: ' + name)
  })
}

test('SourceBrowsePage and SourceSearchPage never defer settings availability', () => {
  for (const page of ['pages/SourceBrowsePage.ets', 'pages/SourceSearchPage.ets']) {
    const text = readEts(page)
    assert.equal(text.includes('deferAvailability'), false, `${page} must not pass deferAvailability`)
  }
  assert.equal(readEts('pages/SourceBrowsePage.ets').includes('sourceRevision: this.sourceRuntimeState.revision'), true)
  assert.equal(readEts('components/SourceSettingsSheetHost.ets').includes('deferAvailability'), false)
})

test('foreground get_settings bypasses hung same-source browse and saturated background slots', async () => {
  const calls = []
  const client = workerClientFixture((_fn, request, _bytes, context, maxSameSource) =>
    new Promise(resolve => { calls.push({ request, context, maxSameSource, resolve }) }))
  const bytes = new Uint8Array([1])
  const ctxA = JSON.stringify({ sourceId: 'a' })

  assert.equal(client.SOURCE_NON_NETWORK_MAX_PER_SOURCE, 12)

  // (a) A hung browse call occupies source 'a' with default maxPerSource = 1.
  const hungBrowse = client.runBrowseSourceRequestInWorker('browse-hung', bytes, ctxA)
  const settingsDuringBrowse = client.executeSourceRequestInWorker('get-settings-1', bytes, ctxA,
    client.SourceWorkerPriority.FOREGROUND, undefined, client.SOURCE_NON_NETWORK_MAX_PER_SOURCE)
  await tick()
  assert.deepEqual(calls.map(c => c.request), ['browse-hung', 'get-settings-1'])
  assert.equal(calls[1].maxSameSource, 12)
  calls[1].resolve('settings-ok')
  assert.equal(await settingsDuringBrowse, 'settings-ok')
  calls[0].resolve('browse-done')
  await hungBrowse

  // (b) 10 background jobs for source 'a' saturate background cap even if caller passes 12.
  calls.length = 0
  const bgJobs = []
  for (let i = 0; i < 11; i += 1) {
    bgJobs.push(client.executeSourceRequestInWorker(`bg-${i}`, bytes, ctxA,
      client.SourceWorkerPriority.BACKGROUND, undefined, client.SOURCE_NON_NETWORK_MAX_PER_SOURCE))
  }
  await tick()
  assert.equal(calls.length, 10)
  assert.ok(calls.every(c => c.maxSameSource === 10))

  // Reserved foreground slot still lets get_settings run immediately for the same source.
  const settingsDuringBg = client.executeSourceRequestInWorker('get-settings-2', bytes, ctxA,
    client.SourceWorkerPriority.FOREGROUND, undefined, client.SOURCE_NON_NETWORK_MAX_PER_SOURCE)
  await tick()
  assert.equal(calls.length, 11)
  assert.equal(calls[10].request, 'get-settings-2')
  assert.equal(calls[10].maxSameSource, 12)
  calls[10].resolve('settings-ok-2')
  assert.equal(await settingsDuringBg, 'settings-ok-2')
  for (let i = 0; i < 10; i += 1) calls[i].resolve(`bg-done-${i}`)
  await tick()
  calls[11].resolve('bg-done-10')
  await Promise.all(bgJobs)
})

test('runRegisteredSourceRequestByIdAsync forwards non-network concurrency only for get_settings', async () => {
  const workerCalls = []
  const raw = readEts('sourceRuntime/SourceRuntimeService.ets')
  const tree = ts.createSourceFile('service.ts', raw, ts.ScriptTarget.Latest, true, ts.ScriptKind.TS)
  const fn = tree.statements.find(node => ts.isFunctionDeclaration(node) && node.name?.text === 'runRegisteredSourceRequestByIdAsync')
  assert.ok(fn)
  const exports = {}
  const entry = { sourceId: 's1', enabled: true, wasmBytes: new Uint8Array([1]) }
  vm.runInNewContext(transpile(`export ${fn.getText(tree)}`), {
    exports,
    Uint8Array,
    JSON,
    DiagnosticLogger: { begin: () => ({ info() {}, finish() {}, fail() {} }), warn() {} },
    admitRegisteredSourceRequest: (_registry, sourceId, json) => ({
      sourceCount: 1, entry, operation: JSON.parse(json).operation,
    }),
    sourceRequestWithHostFeatures: json => json,
    sourceHttpIdentityJson: () => JSON.stringify({ sourceId: 's1' }),
    sourceRuntimeEntryEnabled: () => true,
    registeredSourceResponse: (_adm, sourceId, response) => ({ ok: true, sourceId, response, responseOk: true, attemptedWamrExecution: true }),
    executeRegisteredSourceRequest: async (...args) => {
      workerCalls.push(args)
      return JSON.stringify({ ok: true, data: { settings: [] } })
    },
    SourceWorkerPriority: { FOREGROUND: 'foreground', BACKGROUND: 'background' },
    SOURCE_NON_NETWORK_MAX_PER_SOURCE: 12,
  })
  const registry = { lookup: () => ({ ok: true, entry }) }
  await exports.runRegisteredSourceRequestByIdAsync(registry, 's1', JSON.stringify({ operation: 'get_settings', sourceId: 's1' }))
  await exports.runRegisteredSourceRequestByIdAsync(registry, 's1', JSON.stringify({ operation: 'get_home', sourceId: 's1' }))
  assert.equal(workerCalls.length, 2)
  assert.equal(workerCalls[0].length, 6)
  assert.equal(workerCalls[0][3], 'foreground')
  assert.equal(workerCalls[0][4], undefined)
  assert.equal(workerCalls[0][5], 12)
  assert.equal(workerCalls[1].length, 3)
})

test('SourceSettingsSheetHost probes immediately on appear, retries stale locale, and ignores outdated revisions', async () => {
  const pending = []
  let localeCurrent = true
  let hasAuth = false
  const changes = []
  const sheets = {}
  const presentationCode = readEts('components/KomaManagedSheet.ets').split('@ComponentV2')[0]
  vm.runInNewContext(transpile(stripArkUiDecorators(presentationCode)), { exports: sheets, require: () => ({}) })
  const host = classMembers('components/SourceSettingsSheetHost.ets', 'SourceSettingsSheetHost',
    ['aboutToAppear', 'prepareAvailability', 'loadAvailability', 'aboutToDisappear'], {
      appSourceRuntimeRegistry: {},
      sourceHasAuthentication: () => hasAuth,
      sourceSettingsDescriptorsCurrent: result => result.current,
      loadSourceSettingsDescriptorsAsync: (_registry, sourceId) =>
        new Promise((resolve, reject) => pending.push({ sourceId, resolve, reject })),
    })
  Object.assign(host, {
    sourceId: 'src-a',
    sourceRevision: 1,
    active: false, // Must probe even before navigation transition marks route active.
    mounted: false,
    availabilityEpoch: 0,
    epoch: 0,
    presentation: sheets.createKomaSheetPresentation(),
    onAvailabilityChanged: value => changes.push(value),
  })

  host.aboutToAppear()
  assert.equal(pending.length, 1)
  assert.equal(pending[0].sourceId, 'src-a')

  // Locale change mid-flight triggers a retry instead of leaving menu permanently stuck.
  pending[0].resolve({ ready: true, descriptors: [{ id: 'mirror' }], current: false })
  await tick()
  assert.deepEqual(changes, [])
  assert.equal(pending.length, 2)
  pending[1].resolve({ ready: true, descriptors: [], current: true })
  await tick()
  assert.deepEqual(changes, [false]) // Empty schema stays hidden (456bea685 invariant).

  // Failed schema stays hidden, while declared auth with empty ready schema exposes settings.
  host.sourceRevision = 2
  host.prepareAvailability()
  pending[2].resolve({ ready: false, descriptors: [{ id: 'mirror' }], current: true })
  await tick()
  assert.deepEqual(changes, [false, false])

  hasAuth = true
  host.sourceRevision = 3
  host.prepareAvailability()
  pending[3].resolve({ ready: true, descriptors: [], current: true })
  await tick()
  assert.deepEqual(changes, [false, false, true])

  // Older revision completion must not overwrite newer revision result.
  hasAuth = false
  host.sourceRevision = 4
  host.prepareAvailability()
  host.sourceRevision = 5
  host.prepareAvailability()
  pending[5].resolve({ ready: true, descriptors: [{ id: 'mirror' }], current: true })
  await tick()
  pending[4].resolve({ ready: false, descriptors: [], current: true })
  await tick()
  assert.deepEqual(changes, [false, false, true, true])

  // Departed host ignores late completions.
  host.sourceId = 'src-b'
  host.prepareAvailability()
  host.aboutToDisappear()
  pending[6].resolve({ ready: true, descriptors: [{ id: 'mirror' }], current: true })
  await tick()
  assert.deepEqual(changes, [false, false, true, true])
  void localeCurrent
})

test('saving settings while browse or search is loading supersedes the stale request', async () => {
  // SourceBrowsePage
  const browseCalls = []
  const browse = classMembers('pages/SourceBrowsePage.ets', 'SourceBrowsePage',
    ['handleSourceSessionReturn', 'loadBrowse'], {
      BrowseLoadIntent: { NONE: 'none', INITIAL: 'initial', REFRESH: 'refresh' },
    })
  Object.assign(browse, {
    chrome: { refreshRequestSeq: 1 },
    handledRefreshRequestSeq: 0,
    feed: undefined,
    pendingSourceRuntimeRevision: 0,
    isSearchActive: () => false,
    currentSource: () => ({ sourceId: 's1' }),
    viewModel: {
      loadingBrowse: true,
      browseErrorIntent: 'none',
      loadBrowseHome: async (source, intent) => { browseCalls.push({ source, intent }) },
    },
  })
  browse.handleSourceSessionReturn()
  await tick()
  assert.deepEqual(browseCalls, [{ source: { sourceId: 's1' }, intent: 'refresh' }])

  // SourceSearchPage: force re-init while initial filter fetch is still hanging.
  const initGates = []
  const search = classMembers('pages/SourceSearchPage.ets', 'SourceSearchPage',
    ['handleSourceSessionReturn', 'initializeSearch'], {
      safeSearchDiagnostic: err => ({ userText: err.message }),
    })
  Object.assign(search, {
    chrome: { refreshRequestSeq: 1, initialQuery: '', query: 'hero', queryChangeSeq: 0, querySubmitSeq: 0 },
    handledRefreshRequestSeq: 0,
    feed: undefined,
    routeActive: true,
    searchInitializationStarted: false,
    searchInitEpoch: 0,
    searchFiltersReady: false,
    query: '',
    currentSource: () => ({ sourceId: 's1' }),
    syncTitleActions() {},
    submitSearch() {},
    viewModel: {
      loadingSearch: false,
      searchErrorMessage: '',
      hasActiveSearch: false,
      searchQuery: '',
      ensureSearchFilters: (_source, _persist, current) => new Promise((resolve, reject) => {
        initGates.push({ current, resolve, reject })
      }),
      runSearch: async (...args) => { initGates.push({ runSearchArgs: args }) },
      retrySearchPage: async () => { initGates.push({ retried: true }) },
    },
  })
  const firstInit = search.initializeSearch()
  assert.equal(search.viewModel.loadingSearch, true)
  assert.equal(initGates.length, 1)
  assert.equal(initGates[0].current(), true)

  search.handleSourceSessionReturn()
  await tick()
  assert.equal(initGates.length, 2)
  assert.equal(initGates[0].current(), false)
  assert.equal(initGates[1].current(), true)

  // Stale init failure must not clear loadingSearch or write an error message.
  initGates[0].reject(new Error('old mirror dead'))
  await firstInit
  await tick()
  assert.equal(search.viewModel.loadingSearch, true)
  assert.equal(search.viewModel.searchErrorMessage, '')
  assert.equal(search.searchFiltersReady, false)

  initGates[1].resolve()
  await tick()
  assert.equal(search.viewModel.loadingSearch, false)
  assert.equal(search.searchFiltersReady, true)

  // After filters are ready, saving settings while search is still loading supersedes with runSearch.
  search.chrome.refreshRequestSeq = 2
  search.viewModel.hasActiveSearch = true
  search.viewModel.loadingSearch = true
  search.viewModel.searchQuery = 'hero'
  search.handleSourceSessionReturn()
  await tick()
  assert.deepEqual(initGates[2].runSearchArgs, [{ sourceId: 's1' }, 'hero', false, undefined, false])
})

test('NetworkKit request.request fallback cancels promptly when operation guard turns stale', async () => {
  const guards = loadModule('sourceRuntime/SourceRuntimeOperationGuard.ets')
  const entry = { sourceId: 'source.one', manifestVersion: '0.1.0', wasmPath: '/app/source.wasm', enabled: true, webSessionOrigins: [] }
  const registry = { lookup: id => ({ ok: id === entry.sourceId, entry: id === entry.sourceId ? entry : undefined }) }
  const webStoreModule = loadModule('sourceRuntime/SourceWebSessionStore.ets', name => {
    if (name === './SourceRequiredImageDecodeDeclaration') return loadModule('sourceRuntime/SourceRequiredImageDecodeDeclaration.ets')
    if (name === './SourceAuthenticationDescriptor') return loadModule('sourceRuntime/SourceAuthenticationDescriptor.ets', () => ({ url: { URL } }))
    if (name === '../diagnostics/DiagnosticLogger') return { DiagnosticLogger: { warn() {} } }
    if (name === '@kit.CoreFileKit') return { fileIo: { accessSync: () => false, mkdirSync() {} } }
    if (name === '../model/AppFileTextPersistence') return { writeAppTextFile() {} }
    if (name === '@kit.ArkTS') return { url: { URL }, util: { generateRandomUUID: () => 'uuid' } }
    if (name === '@kit.ArkWeb') return { webview: {} }
    if (name === '@kit.BasicServicesKit') return { deviceInfo: { sdkApiVersion: 20, apiAvailable: () => false } }
    if (name === '@kit.PerformanceAnalysisKit') return { hiTraceMeter: { traceByValue() {} } }
    if (name === './SourcePrivateSessionHost') return { SourcePrivateSessionHost: {} }
    return {}
  })

  let callback
  let destroyCount = 0
  let offCount = 0
  let rejectHung
  const trace = { info() {}, warn() {}, fail() {}, finish() {} }
  const transport = loadModule('sourceRuntime/SourceRuntimeHttpTransport.ets', name => {
    if (name === './SourceBodyHost') return { SourceBodyHost: {} }
    if (name === './SourceHttpBodyStream') return { requestSourceBodyStream: () => { throw new Error('unexpected') } }
    if (name === '@kit.ArkTS') return { url: { URL }, util: { TextEncoder: class {
      encodeInto(value) { return value.length === 0 ? undefined : new TextEncoder().encode(value) }
    }, Base64Helper: class {
      encodeToStringSync(bytes) { return Buffer.from(bytes).toString('base64') }
      decodeSync(value) { return Uint8Array.from(Buffer.from(value, 'base64')) }
    } } }
    if (name === './SourceHttpCookieJar') return loadModule('sourceRuntime/SourceHttpCookieJar.ets', () => ({ url: { URL } }))
    if (name === './SourceRequestPolicy') return loadModule('sourceRuntime/SourceRequestPolicy.ets', () => ({ url: { URL } }))
    if (name === './SourceWebSessionStore') return {
      appSourceWebSessionStore: { status: () => ({ state: 'none' }), requestContext: () => undefined, requestSession: () => undefined },
      sourceWebOrigin: webStoreModule.sourceWebOrigin,
      sourceWebPackageIdentity: webStoreModule.sourceWebPackageIdentity,
    }
    if (name === './SourceWebChallengeGate') return loadModule('sourceRuntime/SourceWebChallengeGate.ets')
    if (name === './SourceWebFetchBridge') return { sourceWebFetchBridge: { availableFor: () => false, holdDocument: () => () => {} } }
    if (name === './SourceRuntimeOperationGuard') return guards
    if (name === './SourceRuntimeAppRegistry') return { appSourceRuntimeRegistry: registry }
    if (name === './SourceRuntimeRegistry') return { sourceRuntimeEntryEnabled: () => true }
    if (name === './SourceSettingsStore') return { appSourceSettingsStore: {} }
    if (name === './SourceWebsitePolicy') return loadModule('sourceRuntime/SourceWebsitePolicy.ets', () => ({ url: { URL } }))
    if (name === './SourceRcpTransport') return loadModule('sourceRuntime/SourceRcpTransport.ets')
    if (name === './SourceDnsBootstrapTransport') return loadModule('sourceRuntime/SourceDnsBootstrapTransport.ets')
    if (name === './SourcePrivateSessionHost') return { SourcePrivateSessionHost: { credentialRequestAllowed: () => true } }
    if (name === './SourceAuthenticationDescriptor') return loadModule('sourceRuntime/SourceAuthenticationDescriptor.ets', () => ({ url: { URL } }))
    if (name === './NativeSourceRuntime') return { NativeSourceRuntime: { configureHttpTransport: fn => { callback = fn; return true } } }
    if (name === '../diagnostics/DiagnosticLogger') return { DiagnosticLogger: { begin: () => trace, info() {}, warn() {} } }
    if (name === '@kit.NetworkKit') return { http: {
      RequestMethod: { GET: 'GET', POST: 'POST', HEAD: 'HEAD' },
      HttpDataType: { STRING: 1 },
      createHttp: () => ({
        on() {},
        off(event) { if (event === 'headersReceive') offCount += 1 },
        request: () => new Promise((_resolve, reject) => { rejectHung = reject }),
        destroy() {
          destroyCount += 1
          // Simulate NetworkKit rejecting pending request after destroy().
          rejectHung?.(new Error('aborted by destroy'))
        },
      }),
    } }
    if (name === '@kit.BasicServicesKit') return {}
    throw new Error('Unexpected transport dependency: ' + name)
  }, { setInterval, clearInterval, setTimeout, clearTimeout, Uint8Array, ArrayBuffer, Buffer })

  transport.configureSourceRuntimeHttpTransport()
  let active = true
  const guardId = guards.newSourceRuntimeOperationGuardId()
  const release = guards.registerSourceRuntimeOperationGuard(guardId, () => active)
  const context = JSON.stringify({
    sourceId: entry.sourceId,
    sourceVersion: entry.manifestVersion,
    packageIdentity: webStoreModule.sourceWebPackageIdentity(entry),
    webSessionOrigins: [],
    operationGuardId: guardId,
  })
  try {
    const reqPromise = callback(JSON.stringify({ url: 'https://dead-mirror.invalid/home', method: 'GET' }), context)
    setTimeout(() => { active = false }, 25)
    const rawResult = await reqPromise
    const result = JSON.parse(rawResult)
    assert.equal(result.ok, false)
    assert.equal(result.error?.code, 'source_request_cancelled')
    assert.equal(destroyCount, 1)
    assert.equal(offCount, 1)
  } finally {
    release()
  }
})
