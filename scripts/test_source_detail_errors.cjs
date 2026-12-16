// Exercise production detail/chapters error paths without network, device, or private response text.
const assert = require('node:assert/strict')
const test = require('node:test')
const fs = require('node:fs')
const path = require('node:path')
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const root = path.resolve(__dirname, '..')
const read = name => fs.readFileSync(path.join(root, 'entry/src/main/ets', name + '.ets'), 'utf8')
const compile = source => ts.transpileModule(source, {
  compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
}).outputText
const chapterVisibility = {}
new Function('exports', 'require', compile(read('model/SourceChapterVisibility')))(chapterVisibility, () => ({}))
const strings = { get: key => key, format: (_key, text, status) => `${text} HTTP ${status}` }
const chapterText = {}
new Function('exports', compile(read('model/SourceTextNormalizer')))(chapterText)
const chapterRows = {}
new Function('exports', 'require', compile(read('model/SourceChapterRow')))(chapterRows, () => chapterText)
const chapterWorker = {}
new Function('exports', 'require', compile(read('model/SourceChapterResponseWorker')))(chapterWorker, () => chapterRows)
const errors = { exports: {} }
new Function('module', 'exports', 'require', compile(read('model/SourceRuntimeError')))(errors, errors.exports,
  () => ({ AppStrings: strings }))
const { SourceRuntimeError } = errors.exports
const gateModule = { exports: {} }
new Function('exports', compile(read('sourceRuntime/SourceWebChallengeGate')))(gateModule.exports)
const { SourceWebChallengeGate } = gateModule.exports
const operationGuards = {}
new Function('exports', compile(read('sourceRuntime/SourceRuntimeOperationGuard')))(operationGuards)
const authentication = {}
new Function('exports', 'require', compile(read('sourceRuntime/SourceAuthenticationService')))(authentication, () => ({}))
const chapterIdentity = {}
new Function('exports', 'require', compile(read('model/SourceChapterIdentity')))(chapterIdentity, () => ({}))
const chapterChronology = {}
new Function('exports', 'require', compile(read('model/SourceChapterChronology')))(chapterChronology, () => ({}))
// The real route distinguishes a covered form from a departed page. A
// visible-only stub can't exercise the completion and retry rules.
const routes = {}
new Function('exports', 'require', 'ListScroller',
  compile(read('state/MangaDetailRouteChromeState').replace(/@ObservedV2|@Trace|@Computed/g, '')))(
  routes, () => ({ ReaderEntrySurface: class {}, ChapterListPresentation: class {} }), class {})
const pageSource = read('pages/MangaDetailPage').replace(/\bstruct (\w+)/g, 'class $1')
const file = ts.createSourceFile('page.ts', pageSource, ts.ScriptTarget.Latest, true, ts.ScriptKind.TS)
const owner = file.statements.find(node => ts.isClassDeclaration(node) && node.name?.text === 'MangaDetailPage')
const method = name => {
  const member = owner.members.find(node => node.name?.text === name)
  assert.ok(member, name)
  return member.getText(file)
}
const detailModels = {}
new Function('exports', 'require', compile(read('model/MangaDetailModels')))(detailModels, () => ({}))
const applyDetail = globals => {
  const deps = { UIUtils: { getTarget: value => value }, SourceDetailContentState: { READY: 'ready' },
    DetailEntryStage: { READY: 'ready' }, appSourceRuntimeRegistry: { lookup: () => ({}) },
    komaContentStorageBase: context => context.filesDir, komaRuntimeStorageKey: context => context.filesDir,
    sameMangaDetail: detailModels.sameMangaDetail, mangaChapterItemFromComicChapter: value => ({ ...value }),
    sourceChapterDisplayRows: chapterVisibility.sourceChapterDisplayRows, ...globals }
  const exported = {}
  const equality = file.statements.find(node => node.name?.text === 'sameDetailChapterRow')
  new Function('exports', ...Object.keys(deps), compile(`${equality.getText(file)}
    export class Page { ${method('applySourceMangaDetail')} }`))(exported, ...Object.values(deps))
  return exported.Page.prototype.applySourceMangaDetail
}
const getUIContext = () => ({ getHostContext: () => ({ filesDir: '/fixture' }) })
function fixture(runtime = {}) {
  const logs = [], writes = [], applied = [], reads = [], cancelledSessions = [], chapterCalls = [], identities = []
  const rejectedClears = [], rejectedSelections = []
  const entry = { sourceId: 'source.test', enabled: true, manifestName: 'Test', wasmBytes: new Uint8Array(1) }
  const state = { response: { ok: true, data: { manga: { title: 'Real detail' } } },
    chapterError: undefined, library: undefined, cache: undefined, chapters: [], task: undefined }
  const exports = {}
  const code = compile(`export class Page {
    ${method('seedSourceDetailFromInitialRouteManga')}
    ${['authenticateSource', 'runSourceMangaOperation', 'sourceMangaResponseItem', 'sourceOperationFailureText', 'isDetailPending', 'canReloadSourceDetail', 'canPullRefreshDetail', 'refreshMangaDetail', 'performDetailRefresh', 'loadSourceMangaDetail', 'clearDetailWebChallenge', 'closeDetailWebChallenge', 'cancelPresentedDetailWebChallenge', 'completeDetailWebChallenge', 'finishDetailWebChallengeDismiss', 'publishDetailWebChallenge'].map(method).join('\n')}
  }`)
  new Function('exports', 'SourceAuthenticationRequest', 'SourceRuntimeError', 'DiagnosticLogger', 's', 'sourceHttpIdentityJson',
    'diagnoseSourceOperation', 'taskpool', 'executeMangaDetailSourceOperation', 'parseMangaDetailFromSourceItem', 'parseSourceRelatedManga',
    'parseMangaChapterFromSourceItem', 'sourceRuntimeEntryEnabled', 'sourceMangaDetailSnapshotCache',
    'resolveSourceChapterList', 'SourceDetailContentState', 'mangaChapterItemFromComicChapter', 'SourceWebChallengeGate', 'appSourceWebSessionStore', 'appSourceSettingsStore', 'sourceSettingsFingerprint', 'UIUtils',
    'newSourceRuntimeOperationGuardId', 'registerSourceRuntimeOperationGuard', 'clearSourceRejectedRequest', 'selectSourceRejectedRequest', 'beginSourceHealthObservation', 'sourceChapterDisplayRows', code)(
    exports, authentication.SourceAuthenticationRequest, SourceRuntimeError, { warn: (...args) => logs.push(args.join(' ')) }, key => key,
    (...args) => { identities.push(args); return '{}' },
    (_request, execute) => execute(), { execute: async () => state.task ? state.task() : JSON.stringify(state.response) },
    async () => state.task ? state.task() : JSON.stringify(state.response),
    (_source, item) => item, () => undefined, item => item, item => item.enabled,
    { read: () => { reads.push(true); return state.cache }, write: (...args) => writes.push(args) },
    async (...args) => { chapterCalls.push(args); if (runtime.resolveSourceChapterList) return runtime.resolveSourceChapterList(...args); if (state.chapterError) throw state.chapterError; return { resolved: true, chapters: state.chapters, excludedChapterIds: state.excludedChapterIds } },
    { UNRESOLVED: 'unresolved', LOADING: 'loading', READY: 'ready', ERROR: 'error' }, chapter => ({ ...chapter }), SourceWebChallengeGate, { cancel: (...args) => cancelledSessions.push(args) }, { loadForSource: () => ({}) }, () => '', { getTarget: value => value },
    operationGuards.newSourceRuntimeOperationGuardId, operationGuards.registerSourceRuntimeOperationGuard,
    runtime.clearSourceRejectedRequest ?? ((...args) => rejectedClears.push(args)),
    runtime.selectSourceRejectedRequest ?? ((...args) => rejectedSelections.push(args)), () => undefined,
    chapterVisibility.sourceChapterDisplayRows)
  const page = new exports.Page()
  const chrome = new routes.MangaDetailRouteChromeState()
  chrome.setRouteVisibility(true)
  Object.assign(page, {
    chrome, detailWebChallenge: null, detailWebChallengeShown: false, detailWebChallengeId: 0,
    detailWebChallengeClosing: false, detailWebChallengeParams: { url: '', title: '' },
    detailWebChallengeGate: new SourceWebChallengeGate(), detailAuthenticationGate: new SourceWebChallengeGate(), detailAuthentication: null, sourceDetailRegistryEntry: entry,
    handleDetailWebChallenge: () => {},
    getUIContext, sourceRegistry: { lookup: () => ({ ok: true, entry }) },
    buildSourceDetailRequestJson: () => '{}', copyWasmBytes: () => new Uint8Array(1),
    sourceEmbeddedChapterItems: () => [], sourceMangaRouteUrl: () => undefined,
    beginSourceDetailRequest: () => 1, isCurrentSourceDetailRequest: () => true,
    hasPendingMihonEdition: () => false, hasCompleteSavedSourceCatalog: () => false,
    sourceDetailWithRouteIdentity: detail => detail, refreshSourceLibraryDetail: () => {},
    applySourceMangaDetail: (...args) => { applied.push(args); page.manga = args[4]; page.chapters = args[5]; page.feedbackText = args[6]; page.sourceDetailContentState = args[7]; page.sourceDetailDataResolved = true; return true },
    sourceComicId: () => 'saved', findSourceRuntimeComic: () => state.library,
    sourceDetailFromInitialRouteManga: () => ({ title: 'Original preview' }),
    loadLocalOrMissingManga: () => { page.chapters = state.library.chapters; page.manga = state.library },
  })
  return { page, state, entry, logs, applied, writes, reads, cancelledSessions, chapterCalls, identities, rejectedClears, rejectedSelections }
}

test('a synced detail without local chapter rows visibly waits and reports a failed catalogue request', async () => {
  const f = fixture()
  f.page.manga = { title: 'Synced work', chapterCount: 273 }
  f.page.chapters = []
  f.page.sourceDetailDataResolved = true
  f.page.sourceChaptersResolved = false
  f.page.sourceDetailContentState = 'local'
  let release
  f.state.task = () => new Promise(resolve => { release = resolve })
  f.state.chapterError = new SourceRuntimeError({ ok: false, error: { code: 'network_error' } })
  const loading = f.page.loadSourceMangaDetail('source.test', 'saved')
  assert.equal(f.page.sourceDetailContentState, 'loading')
  assert.equal(f.page.feedbackText, 'manga_detail_loading_chapters')
  release(JSON.stringify(f.state.response))
  await loading
  assert.equal(f.page.sourceDetailContentState, 'error')
  assert.notEqual(f.applied.at(-1)[6], '')
})

test('an empty chapter response does not replace the known catalog of a synced work', async () => {
  const f = fixture()
  Object.assign(f.page, { manga: { title: 'Synced work', chapterCount: 273 }, chapters: [],
    sourceDetailDataResolved: true, sourceChaptersResolved: false, sourceDetailContentState: 'local' })
  f.state.response.data.manga.chapterCount = 0
  await f.page.loadSourceMangaDetail('source.test', 'saved')
  assert.equal(f.page.sourceDetailContentState, 'error')
  assert.equal(f.page.feedbackText, 'manga_detail_load_source_chapters_failed')
  assert.equal(f.page.sourceChaptersResolved, false)
  assert.equal(f.writes.length, 0)
})

test('required image descriptors retain source access failures and optional descriptors keep their fallback', async () => {
  const source = read('model/ReaderPageSourceAdapter')
  const tree = ts.createSourceFile('adapter.ts', source, ts.ScriptTarget.Latest, true)
  const owner = tree.statements.find(node => node.name?.text === 'resolveSourceRuntimeImageRequest')
  const deps = { SourceRuntimeError, SourceWorkerPriority: { FOREGROUND: 1 }, DiagnosticLogger: { warn() {} },
    appSourceRuntimeRegistry: { lookup: () => ({ ok: true, entry: {
      sourceId: 'source.test', enabled: true, wasmBytes: new Uint8Array(1), capabilities: [],
    } }) },
    readerImageRequestForPage: () => '{}', sourceExplicitlyLacksImageRequest: async () => false,
    unavailableSourceImageDescriptor: () => undefined,
  }
  let reply
  deps.runReaderSourceImageOperation = async () => reply
  const resolve = new Function('exports', ...Object.keys(deps),
    compile(owner.getText(tree)) + ';return resolveSourceRuntimeImageRequest')({}, ...Object.values(deps))
  for (const error of [{ code: 'auth_required', status: 401 }, { code: 'permission_denied', status: 403 },
    { code: 'paid_chapter' }]) {
    reply = JSON.stringify({ ok: false, error })
    for (const required of [true, false]) {
      deps.appSourceRuntimeRegistry.lookup = () => ({ ok: true, entry: {
        sourceId: 'source.test', enabled: true, wasmBytes: new Uint8Array(1), capabilities: required ? ['imageRequest'] : [],
      } })
      if (required) await assert.rejects(resolve('source.test', 'https://test.invalid/image', 'page'), failure =>
        failure instanceof SourceRuntimeError && failure.diagnostic.code === error.code &&
        failure.diagnostic.status === (error.status ?? 0))
      else assert.equal(await resolve('source.test', 'https://test.invalid/image', 'page'), undefined)
    }
  }
  deps.appSourceRuntimeRegistry.lookup = () => ({ ok: true, entry: {
    sourceId: 'source.test', enabled: true, wasmBytes: new Uint8Array(1), capabilities: ['imageRequest'],
  } })
  reply = '{invalid'
  await assert.rejects(resolve('source.test', 'https://test.invalid/image', 'page'), failure =>
    !(failure instanceof SourceRuntimeError) && failure.message === 'reader_source_image_request_rejected')
})

test('detail login preserves the exact failed stage and canceled login may reopen without an old retry', async () => {
  for (const stage of ['detail', 'chapters']) {
    const f = fixture(), retries = []
    f.entry.authentication = { kind: 'credentials' }
    f.page.loadSourceMangaDetail = async (...args) => { retries.push(args) }
    f.page.publishDetailWebChallenge(new SourceRuntimeError({ ok: false, error: { code: 'auth_required' } }),
      'source.test', 'original-work', 3, stage, false)
    f.page.authenticateSource(); const original = f.page.authentication
    original.cancel(); f.page.authenticateSource(); const reopened = f.page.authentication
    await original.complete(); assert.deepEqual(retries, [])
    await reopened.complete(); await reopened.complete()
    assert.deepEqual(retries, [['source.test', 'original-work', true, true, stage]])
  }
})


test('chapter identity ambiguity retains the readable catalog and skips snapshot writes', async () => {
  for (const forceReload of [false, true]) {
    const f = fixture(), id = 'chapter:fixture:7', title = '第7话'
    const kept = { id, title, pages: [{ id: 'kept-page' }], pageCount: 1, isRead: true }
    const comic = { id: 'saved', sourceRuntimeId: 'online.baozimh.koma', chapters: [kept] }
    const detail = { title: 'Saved detail' }
    f.state.library = comic
    f.state.chapters = [{ id: id + '#different', title: 'different' }]
    f.entry.sourceId = comic.sourceRuntimeId
    Object.assign(f.page, { manga: detail, chapters: [kept], sourceDetailDataResolved: true,
      sourceChaptersResolved: true, sourceDetailContentState: 'ready' })
    let conflictObserved = false
    f.entry.websitePolicy = { chapterIdentity: {
      workPrefix: 'manga:', chapterPrefix: 'chapter:', chapterSeparator: ':', titleSeparator: '#',
    } }
    f.page.applySourceMangaDetail = applyDetail({ appSourceRuntimeRegistry: f.page.sourceRegistry,
      protectedSourceChapterIds: () => undefined, reconcileSourceChapterIdentity: (...args) => {
        try { return chapterIdentity.reconcileSourceChapterIdentity(...args) }
        catch (error) { conflictObserved = error.message === 'source_chapter_identity_ambiguous'; throw error }
      } })
    await f.page.loadSourceMangaDetail(comic.sourceRuntimeId, 'manga:fixture', forceReload)
    assert.equal(conflictObserved, true, JSON.stringify({ logs: f.logs, applied: f.applied,
      chapterCalls: f.chapterCalls, feedback: f.page.feedbackText }))
    assert.equal(f.page.manga, detail)
    assert.deepEqual(f.page.chapters, [kept])
    assert.equal(f.state.library, comic)
    assert.equal(f.state.library.chapters[0], kept)
    assert.equal(f.writes.length, 0)
    assert.equal(f.page.sourceDetailContentState, 'ready')
    assert.equal(f.page.feedbackText.length > 0, forceReload, 'only explicit refresh reports the existing failure')
  }
})

test('a fresh detail passes its source context only to the same chapter load, never to the snapshot', async () => {
  const f=fixture(), context={version:1,work:'work',editions:['one','two']}
  f.state.response={ok:true,data:{manga:{title:'Real detail'},chapterContext:context}}
  f.state.chapters=[{id:'one'}]
  await f.page.loadSourceMangaDetail('source.test','work')
  assert.equal(f.identities[0][2],true)
  assert.deepEqual(f.chapterCalls[0][4],context)
  assert.ok(f.writes.length>0)
  assert.equal(JSON.stringify(f.writes).includes('chapterContext'),false)

  const cached=fixture()
  cached.state.cache={detail:{title:'Cached'},chapters:[],chaptersResolved:false}
  await cached.page.loadSourceMangaDetail('source.test','work')
  assert.equal(cached.chapterCalls[0][4],undefined)
})
for (const [code, kind] of [['not_implemented','unsupported'], ['not_supported','unsupported'], ['rate_limit','rate_limit']]) {
  for (const field of ['reasonCode', 'error']) test(`provider ${code} in ${field} retains its structured cause`, () => {
    const response = field === 'reasonCode' ? {ok:false,reasonCode:code} :
      {ok:false,error:{code,message:'PRIVATE_TOKEN https://private.invalid/work'}}
    const error = new SourceRuntimeError(response)
    assert.equal(error.diagnostic.kind,kind)
    assert.equal(error.diagnostic[field === 'reasonCode' ? 'reason' : 'code'],code)
    assert.equal(error.userText,'source_failure_'+kind)
    assert.ok(!JSON.stringify(error.diagnostic).includes('PRIVATE_TOKEN'))
    assert.ok(!error.userText.includes('private.invalid'))
  })
}
test('a provider-confirmed region restriction retains its cause without exposing its message', () => {
  const error = new SourceRuntimeError({ok:false,error:{code:'region_restricted',message:'HTTP 400: PRIVATE_TOKEN'}})
  assert.equal(error.diagnostic.kind,'region')
  assert.equal(error.diagnostic.status,400)
  assert.equal(error.userText,'source_failure_region HTTP 400')
  assert.ok(!JSON.stringify(error.diagnostic).includes('PRIVATE_TOKEN'))
  assert.ok(!error.userText.includes('PRIVATE_TOKEN'))
  const denied = new SourceRuntimeError({ok:false,error:{code:'region_restricted',status:403}})
  assert.equal(denied.diagnostic.kind,'access')
})
test('explicit HTTP status still takes precedence over a provider alias', () => {
  const error = new SourceRuntimeError({ok:false,error:{code:'not_implemented',status:403}})
  assert.equal(error.diagnostic.kind,'access');assert.equal(error.diagnostic.code,'not_implemented')
  assert.equal(error.diagnostic.status,403)
})
test('unknown provider text is still redacted rather than reclassified by message guesses', () => {
  const error = new SourceRuntimeError({ok:false,error:{code:'PRIVATE_TOKEN',message:'not_supported rate_limit'}})
  assert.equal(error.diagnostic.code,'unknown');assert.equal(error.diagnostic.kind,'runtime')
  assert.equal(error.userText,'source_failure_runtime')
  assert.equal(error.userTextFor('search_state_failed'),'search_state_failed')
})
test('only a structured no-chapters outcome gets the empty-catalogue explanation', () => {
  const empty = new SourceRuntimeError({ok:false,error:{code:'no_chapters',message:'PRIVATE_TOKEN HTTP 200'}})
  assert.equal(empty.diagnostic.kind,'no_chapters')
  assert.equal(empty.userText,'source_failure_no_chapters')
  const refused = new SourceRuntimeError({ok:false,error:{code:'no_chapters',status:403}})
  assert.equal(refused.diagnostic.kind,'access')
  const unknown = new SourceRuntimeError({ok:false,error:{code:'source_error',message:'no_chapters PRIVATE_TOKEN'}})
  assert.equal(unknown.diagnostic.kind,'runtime')
  assert.equal(unknown.userTextFor('manga_detail_load_source_chapters_failed'),'manga_detail_load_source_chapters_failed')
  assert.ok(!empty.userText.includes('PRIVATE_TOKEN'))
})
test('confirmed removal is distinct from a plain 404 and does not override access denial', () => {
  const removed = new SourceRuntimeError({ ok: false, reasonCode: 'not_found', error: { code: 'content_removed' } })
  assert.equal(removed.userText, 'source_failure_content_removed')
  const missing = new SourceRuntimeError({ ok: false, error: { code: 'not_found', message: 'content_removed' } })
  assert.equal(missing.userText, 'source_failure_not_found')
  const denied = new SourceRuntimeError({ ok: false, error: { code: 'content_removed', status: 403 } })
  assert.equal(denied.diagnostic.kind, 'access')
})
test('get_manga keeps structured access status and never exposes the provider message', async () => {
  const f = fixture()
  f.state.response = { ok: false, error: { code: 'permission_denied', status: 403, message: 'PRIVATE_TOKEN' } }
  await assert.rejects(f.page.runSourceMangaOperation(f.entry, 'get_manga', 'work'), error => {
    assert.ok(error instanceof SourceRuntimeError)
    assert.equal(error.diagnostic.status, 403)
    assert.equal(error.diagnostic.kind, 'access')
    assert.ok(!error.userText.includes('PRIVATE_TOKEN'))
    return true
  })
})
test('successful envelope without manga is an invalid response, not an access failure', async () => {
  const f = fixture(); f.state.response = { ok: true, data: {} }
  await assert.rejects(f.page.runSourceMangaOperation(f.entry, 'get_manga', 'work'), error =>
    error instanceof SourceRuntimeError && error.diagnostic.kind === 'parse' && error.diagnostic.status === 0)
})
test('detail failure retains stored chapters while showing the structured cause', async () => {
  const f = fixture(); const chapters = [{ title: 'Saved chapter' }]
  f.state.library = { title: 'Saved detail', chapters }
  f.state.response = { ok: false, error: { code: 'rate_limited', status: 429, message: 'PRIVATE_TOKEN' } }
  await f.page.loadSourceMangaDetail('source.test', 'work')
  assert.equal(f.page.chapters, chapters)
  assert.match(f.page.feedbackText, /manga_detail_load_source_failed.*source_failure_rate_limit.*429/)
  assert.match(f.logs.join('\n'), /operation=get_manga.*error=rate_limited.*http=429/)
  assert.ok(!JSON.stringify(f.logs).includes('PRIVATE_TOKEN'))
  assert.equal(f.writes.length, 0)
})
test('chapter failure keeps real detail and saved rows without caching the fallback as resolved', async () => {
  const f = fixture(); f.state.library = { chapters: [{ title: 'Saved chapter' }] }
  f.state.chapterError = new SourceRuntimeError({ ok: false, error: { code: 'server_error', status: 503 } })
  await f.page.loadSourceMangaDetail('source.test', 'work')
  const final = f.applied.at(-1)
  assert.equal(final[4].title, 'Real detail')
  assert.deepEqual(final[5], [{ title: 'Saved chapter' }])
  assert.match(final[6], /manga_detail_load_source_chapters_failed.*source_failure_server.*503/)
  assert.equal(final[7], 'ready')
  assert.equal(f.writes.length, 1)
  assert.equal(f.writes[0][3].chaptersResolved, false)
})
test('unavailable-content explanations keep stored chapters and do not claim a resolved catalogue', async () => {
  for (const code of ['not_found','content_removed','no_chapters']) {
    const f = fixture()
    const saved = [{title:'Saved chapter'}]
    f.state.library = {chapters:saved}
    f.state.chapterError = new SourceRuntimeError({ok:false,error:{code}})
    await f.page.loadSourceMangaDetail('source.test','work')
    const final = f.applied.at(-1)
    assert.deepEqual(final[5],saved)
    assert.equal(final[6],'source_failure_'+code)
    assert.equal(final[7],'ready')
    assert.equal(f.writes[0][3].chaptersResolved,false)
  }
})
test('directory resolver preserves legacy reason message alongside HTTP diagnostics', async () => {
  const exports = {}
  const response = { ok: false, reasonCode: 'http_error', error: { code: 'permission_denied', status: 403, message: 'PRIVATE_TOKEN' } }
  new Function('exports', 'require', compile(read('model/SourceChapterListResolver')))(exports, name => {
    if (name === './SourceChapterChronology') return chapterChronology
    if (name === './SourceRuntimeError') return { SourceRuntimeError }
    if (name === './SourceChapterVisibility') return chapterVisibility
    if (name === '@kit.ArkTS') return { taskpool: { execute: async (worker, ...args) => worker(...args) } }
    if (name === '../i18n/AppStrings') return { AppStrings: strings }
    if (name === './SourceChapterResponseWorker') return chapterWorker
    if (name === '../sourceRuntime/SourceRequestPolicy') return { configureSourceRequestPolicy() {} }
    if (name === '../sourceRuntime/SourceRuntimeWorkerClient') return { executeSourceRequestInWorker: async () => JSON.stringify(response) }
    if (name === '../sourceRuntime/SourceRuntimeRunner') return { diagnoseSourceOperation: (_request, execute) => execute() }
    if (name === '../sourceRuntime/SourceWebSessionStore') return { sourceHttpIdentityJson: () => '{}' }
    if (name === '../sourceRuntime/SourceSettingObservationStore') return { appSourceSettingObservationStore: { tokenForSource: () => 'same' } }
    if (name === '../sourceRuntime/SourceHostFeatures') return { sourceRequestWithHostFeatures: json => json }
    if (name === '../sourceRuntime/SourceSettingsStore') return { appSourceSettingsStore: {
      revisionForSource: () => 'same', loadForSource: () => ({}) } }
    return {}
  })
  await assert.rejects(exports.resolveSourceChapterList({ sourceId: 'source.test', wasmBytes: new Uint8Array(1) }, 'work'), error => {
    assert.ok(error instanceof SourceRuntimeError)
    assert.equal(error.message, 'http_error')
    assert.equal(error.diagnostic.code, 'permission_denied')
    assert.equal(error.diagnostic.status, 403)
    assert.match(error.userText, /source_failure_access.*403/)
    return true
  })
})

test('force reload bypasses a resolved work snapshot and replaces only after a real response', async () => {
  const f = fixture()
  const saved = { title: 'Previously loaded detail' }, chapters = [{ title: 'Previously loaded chapter' }]
  Object.assign(f.page, { manga: saved, chapters, sourceDetailDataResolved: true, sourceDetailContentState: 'ready' })
  f.state.cache = { detail: { title: 'Stale snapshot' }, chapters: [], chaptersResolved: true }
  let complete
  f.state.task = () => new Promise(resolve => { complete = resolve })
  f.state.chapters = [{ title: 'Fresh chapter' }]
  const pending = f.page.loadSourceMangaDetail('source.test', 'work', true)
  assert.equal(f.reads.length, 0)
  assert.equal(f.page.manga, saved)
  assert.equal(f.page.chapters, chapters)
  assert.equal(f.page.sourceDetailContentState, 'ready')
  complete(JSON.stringify({ ok: true, data: { manga: { title: 'Fresh detail' } } }))
  await pending
  assert.equal(f.applied.at(-1)[4].title, 'Fresh detail')
  assert.deepEqual(f.applied.at(-1)[5], [{ title: 'Fresh chapter' }])
  assert.equal(f.writes.at(-1)[3].chaptersResolved, true)
})
test('retry during a pending detail keeps its successful content and ends pending on failure', async () => {
  const f = fixture()
  const saved = { title: 'Loaded while chapters pending' }, chapters = [{ title: 'Saved chapter' }]
  Object.assign(f.page, { manga: saved, chapters, sourceDetailDataResolved: true, sourceDetailContentState: 'loading' })
  f.state.response = { ok: false, error: { code: 'network_error' } }
  await f.page.loadSourceMangaDetail('source.test', 'work', true)
  assert.equal(f.page.manga, saved)
  assert.deepEqual(f.page.chapters, chapters)
  assert.equal(f.page.sourceDetailContentState, 'ready')
  assert.match(f.page.feedbackText, /source_failure_network/)
})
test('a missing source keeps the chip as the sole hint only when the saved catalog is readable', async () => {
  for (const readable of [true, false]) {
    const { page } = fixture()
    const chapters = readable ? [{ title: 'Saved chapter' }] : []
    Object.assign(page, { manga: { title: 'Saved work' }, chapters, sourceDetailDataResolved: true,
      sourceChaptersResolved: readable, sourceDetailContentState: 'ready',
      sourceRegistry: { lookup: () => ({ ok: false }) }, missingSourceDisplayName: () => 'Test' })
    await page.loadSourceMangaDetail('source.test', 'work', true)
    assert.equal(page.missingSourceName, 'Test')
    assert.equal(page.feedbackText, readable ? '' : 'device_sync_missing_source')
    assert.equal(page.sourceDetailContentState, readable ? 'ready' : 'error')
    assert.deepEqual(page.chapters, chapters)
  }
})
test('force reload honors a successful empty remote directory instead of keeping stale rows', async () => {
  const f = fixture()
  Object.assign(f.page, { manga: { title: 'Old' }, chapters: [{ title: 'Old chapter' }],
    sourceDetailDataResolved: true, sourceDetailContentState: 'ready' })
  await f.page.loadSourceMangaDetail('source.test', 'work', true)
  assert.deepEqual(f.applied.at(-1)[5], [])
})
test('reload command remains callable when no manga has loaded', async () => {
  const exports = {}, calls = []
  const actions = { RELOAD_SOURCE: 'reload_source' }
  new Function('exports', 'MangaDetailTitleAction', compile(`export class Page {
    ${['canReloadSourceDetail', 'refreshMangaDetail', 'performDetailRefresh', 'runTitleAction', 'shouldRenderDetailActions', 'isDetailPending'].map(method).join('\n')}
  }`))(exports, actions)
  const page = new exports.Page()
  page.chrome = new routes.MangaDetailRouteChromeState()
  page.params = { sourceId: ' source.test ', mangaId: ' work ' }
  page.loadSourceMangaDetail = (...args) => { calls.push(args) }
  assert.equal(page.shouldRenderDetailActions(), false)
  page.runTitleAction(actions.RELOAD_SOURCE)
  assert.deepEqual(calls, [['source.test', 'work', true]])
  page.params = { mangaId: 'work' }
  page.runTitleAction(actions.RELOAD_SOURCE)
  assert.equal(calls.length, 1, 'Local detail cannot invoke source reloading')
})
test('root menu exposes only recovery when regular detail actions are unavailable', () => {
  const src = read('pages/Index').replace(/\bstruct (\w+)/g, 'class $1')
  const f = ts.createSourceFile('index.ts', src, ts.ScriptTarget.Latest, true, ts.ScriptKind.TS)
  const owner = f.statements.find(node => ts.isClassDeclaration(node) && node.name?.text === 'Index')
  const members = ['mangaDetailTitleBarOpts', 'mangaDetailOverflow', 'mangaDetailMenuGroups']
    .map(name => owner.members.find(node => node.name?.text === name).getText(f))
  const exports = {}, actions = [], chrome = { chapterPresentation: { selectionMode: false },
    visible: true, filteredChapterIds: [], pageActionsAvailable: false, sourceReloadAvailable: true,
    requestAction: action => actions.push(action) }
  new Function('exports', 'RouterHelper', 'AppStrings', '$r', 'MangaDetailTitleAction', 'komaTitleMoreIcon',
    compile(`export class Root { ${members.join('\n')} }`))(
    exports, { ensureMangaDetailRouteChrome: () => chrome }, strings, value => value, { RELOAD_SOURCE: 'reload_source' },
    () => 'more_icon')
  const page = new exports.Root()
  page.mangaDetailTitle = () => ''
  page.sourceRouteTitleBarOpts = content => content
  page.getUIContext = () => ({})
  let opened = []
  page.detailMenu = { open: (_context, _anchor, groups) => { opened = groups().flatMap(group => group.items) } }
  const menu = page.mangaDetailTitleBarOpts({}).menu
  assert.equal(menu.value.length, 1)
  menu.value[0].content.action()
  assert.deepEqual(opened.map(item => [item.label, item.isEnabled]), [['manga_detail_menu_reload_source', true]])
  opened[0].action()
  assert.deepEqual(actions, ['reload_source'])
  for (const locale of ['base', 'en_US', 'zh_CN']) {
    const values = JSON.parse(fs.readFileSync(path.join(root, `entry/src/main/resources/${locale}/element/string.json`))).string
    assert.equal(values.filter(item => item.name === 'manga_detail_menu_reload_source').length, 1)
  }
})
test('starting another reload invalidates the preceding request epoch', () => {
  const exports = {}, entry = {}
  new Function('exports', 'appSourceSettingsStore', 'sourceSettingsFingerprint', compile(`export class Page {
    ${['beginSourceDetailRequest', 'isCurrentSourceDetailRequest'].map(method).join('\n')}
  }`))(exports, { revisionForSource: () => 'same', loadForSource: () => ({}) }, () => '')
  const page = new exports.Page()
  Object.assign(page, { sourceDetailRequestEpoch: 0, params: { sourceId: 's', mangaId: 'm' },
    sourceRegistry: { lookup: () => ({ entry }) } })
  const first = page.beginSourceDetailRequest('s', 'm'); page.sourceDetailRegistryEntry = entry
  assert.equal(page.isCurrentSourceDetailRequest(first, 's', 'm'), true)
  const second = page.beginSourceDetailRequest('s', 'm'); page.sourceDetailRegistryEntry = entry
  assert.equal(page.isCurrentSourceDetailRequest(first, 's', 'm'), false)
  assert.equal(page.isCurrentSourceDetailRequest(second, 's', 'm'), true)
})

test('completed catalog diagnostic counts duplicate identities without merging titles or changing pagination', async () => {
  const exports = {}, logs = [], requests = [], identities = []
  const first = [{ id: 'private-id-a', title: 'Private title one', chapterNumber: 0 }, { id: 'private-id-b', title: 'Same title', chapterNumber: 99 }]
  const second = [{ id: 'private-id-a', title: 'Different title', chapterNumber: 583 }, { id: 'private-id-c', title: 'Same title' }]
  let responses = [
    { ok: true, data: { items: first, page: { nextCursor: 'page-two', hasMore: true } } },
    { ok: true, data: { items: second, page: { nextCursor: null, hasMore: false } } },
  ]
  new Function('exports', 'require', compile(read('model/SourceChapterListResolver')))(exports, name => {
    if (name === './SourceChapterChronology') return chapterChronology
    if (name === '../diagnostics/DiagnosticLogger') return { DiagnosticLogger: { info: (...args) => logs.push(args.join(' ')) } }
    if (name === './SourceRuntimeError') return { SourceRuntimeError }
    if (name === '@kit.ArkTS') return { taskpool: { execute: async (worker, ...args) => worker(...args) } }
    if (name === '../i18n/AppStrings') return { AppStrings: strings }
    if (name === './SourceChapterResponseWorker') return chapterWorker
    if (name === '../sourceRuntime/SourceRequestPolicy') return { configureSourceRequestPolicy() {} }
    if (name === '../sourceRuntime/SourceRuntimeWorkerClient') return { executeSourceRequestInWorker: async request => {
      requests.push(JSON.parse(request)); return JSON.stringify(responses.shift())
    } }
    if (name === '../sourceRuntime/SourceRuntimeRunner') return { diagnoseSourceOperation: (_request, execute) => execute() }
    if (name === '../sourceRuntime/SourceWebSessionStore') return { sourceHttpIdentityJson: (...args) => { identities.push(args); return '{}' } }
    if (name === './SourceChapterVisibility') return chapterVisibility
    if (name === '../sourceRuntime/SourceSettingObservationStore') return { appSourceSettingObservationStore: { tokenForSource: () => 'same' } }
    if (name === '../sourceRuntime/SourceHostFeatures') return { sourceRequestWithHostFeatures: json => json }
    if (name === '../sourceRuntime/SourceSettingsStore') return { appSourceSettingsStore: {
      revisionForSource: () => 'same', loadForSource: () => ({}) } }
    return {}
  })
  const entry = { sourceId: 'source.test', wasmBytes: new Uint8Array(1) }
  const context = { version: 1, work: 'private-work', editions: ['one'] }
  const result = await exports.resolveSourceChapterList(entry, 'private-work', 'https://private.invalid/work', () => true, context)
  assert.equal(result.resolved, true)
  assert.deepEqual(result.chapters.map(({ id, title, chapterNumber }) => ({ id, title,
    ...(chapterNumber === undefined ? {} : { chapterNumber }) })), [...first, ...second])
  assert.equal(requests.length, 2)
  assert.equal(requests[1].args.page.cursor, 'page-two')
  assert.deepEqual(requests.map(request => request.args.chapterContext), [context, context])
  assert.deepEqual(identities.map(args => args[2]), [true, true])
  assert.deepEqual(logs, [
    'source_chapters catalog_identity total=4 uniqueId=3 duplicateIdGroups=1 duplicateRows=1',
    'source_chapters catalog_order total=4 numbered=3 unknown=1 min=0 max=583 leading=0:0,1:99,2:583,3:?',
  ])
  assert(!logs.join('').includes('private'))
  responses = [{ ok: true, data: { items: first, page: { hasMore: true } } }]
  const incomplete = await exports.resolveSourceChapterList(entry, 'private-work')
  assert.equal(incomplete.resolved, false)
  assert.equal(requests.at(-1).args.chapterContext, undefined)
  assert.equal(identities.at(-1)[2], false)
  assert.equal(logs.length, 2, 'Incomplete catalog must not publish completed catalog diagnostics')
})


test('detail challenge validates once and bypasses snapshot while retaining real content on repeated failure', async () => {
  const f = fixture(); f.entry.webSessionOrigins = ['https://site.invalid']
  f.state.response = { ok: false, error: { code: 'challenge_required', status: 403 } }
  f.page.sourceDetailDataResolved = true
  f.page.manga = { title: 'Retained' }; f.page.chapters = [{ id: 'old' }]
  f.page.sourceDetailContentState = 'ready'
  await f.page.loadSourceMangaDetail('source.test', 'work', true)
  const receipt = f.page.detailWebChallenge
  assert.ok(receipt); assert.equal(receipt.scope, 'detail')
  f.page.detailWebChallengeGate.claim(receipt.id, true)
  f.page.detailWebChallengeId = receipt.id; f.page.detailWebChallengeShown = true
  f.page.completeDetailWebChallenge()
  await new Promise(resolve => setImmediate(resolve))
  assert.equal(f.page.detailWebChallenge, null)
  assert.equal(f.page.manga.title, 'Retained')
  assert.deepEqual(f.page.chapters, [{ id: 'old' }])
  assert.equal(f.reads.length, 0)
  assert.equal(f.page.detailWebChallengeClosing, true)
})
test('chapter challenge retries only chapter resolution and preserves the already resolved detail', async () => {
  const f = fixture(); f.entry.webSessionOrigins = ['https://site.invalid']
  f.state.chapterError = new SourceRuntimeError({ ok:false,error:{code:'challenge_required',status:403} })
  f.state.chapters = [{ id: 'new' }]
  await f.page.loadSourceMangaDetail('source.test','work')
  const receipt = f.page.detailWebChallenge
  assert.ok(receipt)
  f.state.chapterError = undefined
  f.state.task = async () => { throw Error('must not reload successful get_manga') }
  f.page.detailWebChallengeGate.claim(receipt.id,true)
  f.page.detailWebChallengeId = receipt.id; f.page.detailWebChallengeShown = true
  f.page.completeDetailWebChallenge()
  await new Promise(resolve => setImmediate(resolve))
  assert.equal(f.page.manga.title,'Real detail')
  assert.deepEqual(f.page.chapters,[{id:'new'}])
  assert.equal(f.page.feedbackText,'')
  assert.equal(f.page.detailWebChallenge,null)
})
test('closing an old sheet never cancels a later session from its disappearance callback', () => {
  const f = fixture()
  f.page.detailWebChallengeId = 1; f.page.detailWebChallengeShown = true
  f.page.detailWebChallengeParams = { sourceSession: { sourceId: 'source.test', sessionId: 'old' } }
  f.page.closeDetailWebChallenge()
  f.page.detailWebChallengeParams = { sourceSession: { sourceId: 'source.test', sessionId: 'new' } }
  let openings = 0; f.page.handleDetailWebChallenge = () => openings++
  f.page.finishDetailWebChallengeDismiss()
  assert.deepEqual(f.cancelledSessions,[['source.test','old']])
  assert.equal(openings,1)
  assert.equal(f.page.detailWebChallengeClosing,false)
})
test('detail plain access denial has no automatic receipt and stale route challenge cannot retry', async () => {
  const f = fixture(); f.entry.webSessionOrigins=['https://site.invalid']
  f.state.response={ok:false,error:{code:'permission_denied',status:403}}
  await f.page.loadSourceMangaDetail('source.test','work')
  assert.equal(f.page.detailWebChallenge,null)
  f.state.response={ok:false,error:{code:'challenge_required',status:403}}
  await f.page.loadSourceMangaDetail('source.test','work')
  const receipt=f.page.detailWebChallenge
  f.page.detailWebChallengeGate.claim(receipt.id,true)
  f.page.isCurrentSourceDetailRequest=()=>false
  assert.equal(await f.page.detailWebChallengeGate.complete(receipt.id,true),false)
})


test('a fast challenge before onShown keeps its receipt for the visible route', async () => {
  const f = fixture(); f.entry.webSessionOrigins=['https://site.invalid']
  f.page.chrome.setRouteVisibility(false)
  f.state.response={ok:false,error:{code:'challenge_required',status:403}}
  await f.page.loadSourceMangaDetail('source.test','work')
  const receipt=f.page.detailWebChallenge
  assert.ok(receipt)
  assert.equal(f.page.detailWebChallengeGate.claim(receipt.id,f.page.chrome.visible),false)
  f.page.chrome.setRouteVisibility(true)
  assert.equal(f.page.detailWebChallengeGate.claim(receipt.id,f.page.chrome.visible),true)
})
test('a hidden detail completion consumes its claim without retrying', async () => {
  const f = fixture(); f.entry.webSessionOrigins=['https://site.invalid']
  f.state.response={ok:false,error:{code:'challenge_required',status:403}}
  await f.page.loadSourceMangaDetail('source.test','work')
  const receipt=f.page.detailWebChallenge
  f.page.detailWebChallengeGate.claim(receipt.id,true)
  f.page.detailWebChallengeId=receipt.id; f.page.detailWebChallengeShown=true
  let retries=0; f.page.loadSourceMangaDetail=async()=>{ retries++ }
  f.page.chrome.setRouteVisibility(false)
  f.page.completeDetailWebChallenge()
  await new Promise(resolve=>setImmediate(resolve))
  assert.equal(retries,0)
  assert.equal(f.page.detailWebChallenge,null)
  assert.equal(f.page.detailWebChallengeGate.claim(receipt.id,true),false)
})


test('manual detail refresh merges in-flight requests and really bypasses the old snapshot', async () => {
  const f = fixture()
  let finish, calls = 0
  Object.assign(f.page, { params: { sourceId: 'source.test', mangaId: 'work' },
    manga: { title: 'Old readable detail' }, chapters: [{ title: 'Old readable chapter' }],
    sourceDetailDataResolved: true, sourceChaptersResolved: true, sourceDetailContentState: 'ready' })
  f.state.cache = { detail: { title: 'Stale snapshot' }, chapters: [], chaptersResolved: true }
  f.state.task = () => { calls++; return new Promise(resolve => { finish = resolve }) }
  const first = f.page.refreshMangaDetail(), concurrent = f.page.refreshMangaDetail()
  assert.equal(first, concurrent)
  assert.equal(calls, 1)
  assert.equal(f.reads.length, 0)
  assert.equal(f.page.manga.title, 'Old readable detail')
  assert.equal(f.page.chapters[0].title, 'Old readable chapter')
  finish(JSON.stringify({ ok: true, data: { manga: { title: 'Fresh detail' } } }))
  await first
  assert.equal(f.page.manga.title, 'Fresh detail')
  assert.equal(f.page.detailRefreshTask, undefined)
  f.state.task = async () => { calls++; throw new Error('network_error') }
  await f.page.refreshMangaDetail()
  assert.equal(calls, 2)
  assert.equal(f.page.manga.title, 'Fresh detail', 'a later failed refresh retains readable data')
  assert.equal(f.page.detailRefreshTask, undefined, 'a failed request must not leave refresh stuck')
})

test('detail pull refresh uses the existing local check and does not revive unsupported providers', async () => {
  const f = fixture()
  let localChecks = 0
  f.page.params = { mangaId: 'local' }
  f.page.canCheckLocalLibraryRefresh = () => true
  f.page.checkLocalLibraryRefreshNow = async () => { localChecks++ }
  assert.equal(f.page.canPullRefreshDetail(), true)
  await f.page.refreshMangaDetail()
  assert.equal(localChecks, 1)
  f.page.canCheckLocalLibraryRefresh = () => false
  assert.equal(f.page.canPullRefreshDetail(), false)
  await f.page.refreshMangaDetail()
  assert.equal(localChecks, 1)
})


test('only fresh complete chapter results permit chapter metadata persistence during revalidation', async () => {
  const f = fixture()
  f.state.chapters = [{ id: 'chapter', title: 'Resolved', chapterNumber: 1 }]
  // 9009dc86c passes a skip-write flag after the formerly omitted defaults.
  // Check actual publication, so omitted and explicit false are both covered.
  const saved = []
  Object.assign(f.page, { sourceChaptersResolved: true, chapters: [], decorateChapterStates: rows => rows,
    applySourceMangaDetail: applyDetail({}), refreshSourceLibraryDetail: (_source, _work, _detail, rows, complete) => {
      saved.push({ rows, complete })
    } })
  await f.page.loadSourceMangaDetail('source.test', 'work', true)
  assert.deepEqual(saved, [{ rows: f.state.chapters, complete: true }], 'only the resolved rows can write the library')
  const failed = fixture()
  failed.page.sourceChaptersResolved = true
  failed.state.chapterError = new Error('network')
  await failed.page.loadSourceMangaDetail('source.test', 'work', true)
  assert.equal(failed.applied.at(-1)[8], false)
  const cached = fixture()
  cached.state.cache = { detail: { title: 'Cached detail' }, chapters: f.state.chapters, chaptersResolved: true }
  cached.state.chapters = f.state.chapters
  await cached.page.loadSourceMangaDetail('source.test', 'work')
  // Without a seeded view, a cache record alone does not skip revalidation.
  assert.equal(cached.applied.at(-1)[8], true)
  assert.equal(cached.page.manga.title, 'Real detail')
})

test('an explicitly filtered empty catalog replaces retained rows on ordinary entry and stays complete in cache', async () => {
  const f = fixture()
  f.state.library = { chapters: [{ id: 'hidden', title: 'Saved', pages: [{ uri: 'local-original' }] }] }
  const original = JSON.stringify(f.state.library)
  f.page.manga = { title: 'Retained' }; f.page.chapters = f.state.library.chapters
  f.state.excludedChapterIds = ['hidden']
  await f.page.loadSourceMangaDetail('source.test', 'work')
  assert.deepEqual(f.applied.at(-1)[5], [])
  assert.deepEqual(f.applied.at(-1)[9], ['hidden'])
  assert.equal(f.page.sourceChaptersResolved, true)
  assert.equal(f.writes.at(-1)[3].chaptersResolved, true)
  assert.deepEqual(f.writes.at(-1)[3].excludedChapterIds, ['hidden'])
  assert.equal(JSON.stringify(f.state.library), original)
  // #262 and #270 seed a complete directory on the next entry. No second
  // response is needed to apply its exclusions to retained chapters.
  const next = fixture()
  next.state.cache = f.writes.at(-1)[3]
  next.state.library = f.state.library
  Object.assign(next.page, { params: { sourceId: 'source.test', mangaId: 'work' },
    decorateChapterStates: rows => rows, detailChapterItems: comic => comic.chapters })
  next.page.seedSourceDetailFromInitialRouteManga()
  assert.deepEqual(next.page.chapters, [], 'cached exclusions must reach the display merge too')
  await next.page.loadSourceMangaDetail('source.test', 'work')
  assert.equal(next.chapterCalls.length, 0)
  assert.deepEqual(next.page.chapters, [])
  assert.equal(JSON.stringify(next.state.library), original)
})

test('actual detail merge hides only explicit exclusions while preserving stored chapters and the old missing-row protection', () => {
  const retained = [{ id: 'hidden', title: 'Blocked', pages: [{ uri: 'keep-original' }] }, { id: 'missing', title: 'Retained' }]
  const original = JSON.stringify(retained)
  const page = { getUIContext, chapters: [], applySourceMangaDetail: applyDetail({
    protectedSourceChapterIds: () => ['hidden'],
    reconcileSourceChapterIdentity: (_comic, _manga, chapters) => ({ chapters, storedChapters: retained }),
  }) }
  Object.assign(page, { sourceChaptersResolved: true, isCurrentSourceDetailRequest: () => true,
    sourceDetailWithRouteIdentity: value => ({ ...value }), sourceComicId: () => 'comic',
    findSourceRuntimeComic: () => ({ id: 'comic', sourceKind: 'source', chapters: retained }),
    decorateChapterStates: rows => rows, refreshSourceLibraryDetail() {}, refreshDownloadStatus() {} })
  const entry = { manifestName: 'Source' }, current = [{ id: 'new', title: 'Visible' }]
  page.applySourceMangaDetail(1, entry, 'source.test', 'work', {}, current, '', 'ready', true, ['hidden'])
  assert.deepEqual(page.chapters.map(value => value.id), ['new', 'missing'])
  assert.equal(page.manga.chapterCount, 2)
  assert.equal(JSON.stringify(retained), original)
  page.applySourceMangaDetail(1, entry, 'source.test', 'work', {}, current, '', 'ready', true)
  assert.deepEqual(page.chapters.map(value => value.id), ['new', 'hidden', 'missing'])
  assert.throws(() => chapterVisibility.sourceChapterExclusions([123]), /invalid/)
})

// Latest user requirement: a readable shelf/cache snapshot survives automatic
// revalidation and its failures, rather than re-entering the loading lifecycle.
test('automatic detail revalidation leaves cached content usable and failures silent', async () => {
  const f = fixture(), original = { title: 'Persisted detail', artist: 'Artist', tags: ['Tag'] }
  Object.assign(f.page, { manga: original, chapters: [{ id: 'saved' }], sourceDetailDataResolved: true,
    sourceChaptersResolved: true, sourceDetailContentState: 'ready' })
  let finish
  f.state.task = () => new Promise(resolve => { finish = resolve })
  const task = f.page.loadSourceMangaDetail('source.test', 'work')
  assert.equal(f.page.manga, original)
  assert.equal(f.page.sourceDetailContentState, 'ready')
  assert.equal(f.page.feedbackText, '')
  finish(JSON.stringify({ ok: false, error: { code: 'challenge_required', status: 403 } }))
  await task
  assert.equal(f.page.manga, original)
  assert.equal(f.page.detailWebChallenge, null)
  assert.equal(f.page.feedbackText, '')
  assert.equal(f.page.sourceChaptersResolved, true)
  f.state.task = undefined
  f.state.chapterError = new SourceRuntimeError({ ok: false, error: { code: 'challenge_required', status: 403 } })
  await f.page.loadSourceMangaDetail('source.test', 'work')
  assert.equal(f.page.manga, original, 'failed catalog revalidation also keeps the complete saved view')
  assert.equal(f.page.feedbackText, '')
  assert.equal(f.page.detailWebChallenge, null)
})
