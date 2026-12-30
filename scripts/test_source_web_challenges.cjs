const assert = require('node:assert/strict')
const test = require('node:test')
const fs = require('node:fs'), path = require('node:path')
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const root = path.resolve(__dirname, '../entry/src/main/ets')
const read = name => fs.readFileSync(path.join(root, name + '.ets'), 'utf8')
const compile = source => ts.transpileModule(source, { compilerOptions: {
  target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS,
} }).outputText
function moduleFrom(name, requireMock = () => ({})) {
  const exports = {}; new Function('exports', 'require', compile(read(name)))(exports, requireMock); return exports
}
const { SourceWebChallengeGate } = moduleFrom('sourceRuntime/SourceWebChallengeGate')
const { SourceAuthenticationRequest } = moduleFrom('sourceRuntime/SourceAuthenticationService')
const { SourceRuntimeError } = moduleFrom('model/SourceRuntimeError', () => ({
  AppStrings: { get: key => key, format: (_key, text, status) => `${text}:${status}` },
}))
const { sourceFiltersForQuery } = moduleFrom('model/SourceModels', () => ({ AppStrings: { get: key => key } }))
const { DEFAULT_SEARCH_MATCH_MODE, searchTitleMatcher } = moduleFrom('model/SearchMatchMode', () => moduleFrom('model/CrossSearchText'))
const ast = ts.createSourceFile('vm.ts', read('viewmodel/BrowseViewModel'), ts.ScriptTarget.Latest, true)
const owner = ast.statements.find(node => ts.isClassDeclaration(node) && node.name?.text === 'BrowseViewModel')
const methods = ['authenticationRequest', 'challengeGate', 'clearWebChallenge', 'claimWebChallenge', 'canRetryWebChallenge', 'cancelWebChallenge',
  'completeWebChallenge', 'challengeFingerprint', 'webChallengeGuard', 'publishWebChallenge',
  'searchResultFingerprint', 'searchPageTitleFilter', 'hasActiveSearch', 'submitSearch', 'runSearch', 'clearSearch', 'loadMoreSearch', 'retrySearchPage', 'retryBrowseFailure', 'beginBrowseLoad',
  'failBrowseLoad', 'loadMoreBrowse', 'selectBrowseListing', 'selectBrowseHome', 'loadBrowseHome', 'setSelectedSource',
  'selectBrowseDestination', 'browseDestinationCacheKey', 'rememberBrowseDestination',
  'sourceSupportsOperation', 'clearBrowseContent', 'clearBrowseListing', 'hasBrowseContent', 'resolveBrowseLoad',
  'currentListing', 'defaultListingForBrowse', 'applyBrowseListing', 'isCurrentBrowseSource',
  'ensureSearchFilters', 'prepareSearchSource', 'publishFilterSchema', 'cancelFilterDataLoad',
  'initialSearchFilterValues', 'restoreSavedSearchFilterValues', 'defaultSourceFilterValues',
  'mergeSavedSourceFilterValues', 'filterRequestKey', 'normalizeFilterRequestValue',
  'normalizeFilterStringRequestValue', 'filterValuesForQuery', 'setSearchFilterValue',
  'updateFilterValue', 'saveSourceFilterValues']
const source = `export class Model { ${methods.map(name => owner.members.find(node => node.name?.text === name).getText(ast)).join('\n')} }`
const intents = { NONE: 'none', INITIAL: 'initial', REFRESH: 'refresh', PAGINATION: 'page', LISTING_REPLACEMENT: 'listing' }
const challenge = () => new SourceRuntimeError({ ok: false, error: { code: 'challenge_required', status: 403 } })
function fixture() {
  let entry = { enabled: true }, revision = 0, sessionRevision = 0
  const preferenceReads = [], preferenceWrites = []
  let savedSearchFilters = {}
  const exports = {}
  new Function('exports', 'SourceRuntimeError', 'SourceAuthenticationRequest', 'appSourceSettingsStore', 'safeSearchDiagnostic',
    'safeSourceBrowseErrorText', 'BrowseLoadIntent', 'BrowseContentState', 'appendUniqueSourceManga',
    'sourceFiltersForQuery', 'appSourceFilterPreferencesStore', 'sourceWebPackageIdentity', 'appSourceWebSessionStore',
    'SourcePrivateSessionHost', 'BROWSE_DESTINATION_CACHE_LIMIT', 'sourceRuntimeLocale', 'sourceRuntimeLocaleRevision',
    'searchTitleMatcher', 'appSourceBrowseDestinationPreferences', compile(source))(
    exports, SourceRuntimeError, SourceAuthenticationRequest, { revisionForSource: () => revision }, error => ({ userText: error.userText }),
    error => error.userText, intents, { CONTENT: 'content', LOADING: 'loading', ERROR: 'error', EMPTY: 'empty', UNRESOLVED: 'unresolved' }, (a,b) => a.concat(b),
    sourceFiltersForQuery, {
      loadForSource: (id, kind) => { preferenceReads.push([id, kind]); return kind === 'search' ? savedSearchFilters : {} },
      saveForSource: (...args) => preferenceWrites.push(args),
    }, () => 'test-package', { status: () => ({ sessionId: '' }) },
    { authenticationRevision: () => String(sessionRevision) }, 12, () => 'fixture-locale', () => 'fixture-locale', searchTitleMatcher,
    moduleFrom('model/SourceBrowseDestinationPreferences', () => ({ MigratedPreferenceRecords: class {} })).appSourceBrowseDestinationPreferences)
  const model = new exports.Model(), calls = [], replies = []
  const sourceSummary = { sourceId: 'test', version: '1', wasmByteCount: 12, webSessionOrigins: ['https://test.invalid'], capabilities: ['home'] }
  Object.assign(model, { selectedSource: sourceSummary, registry: { lookup: () => ({ ok: true, entry }) },
    refreshSourceLanguage: async () => {},
    browseWebChallenge: null, searchWebChallenge: null,
    browseWebChallengeGate: new SourceWebChallengeGate(), searchWebChallengeGate: new SourceWebChallengeGate(),
    browseAuthenticationGate: new SourceWebChallengeGate(), searchAuthenticationGate: new SourceWebChallengeGate(),
    browseAuthentication: null, searchAuthentication: null,
    browseDestinationCache: new Map(), browseCacheContext: '',
    browseRequestId: 1, searchRequestId: 1, selectedListingId: 'popular', searchQuery: '', searchMatchMode: DEFAULT_SEARCH_MATCH_MODE,
    browseFilterValues: {}, searchFilterValues: {}, filters: [], persistSearchFilters: true,
    filterDataRevision: 0, browsePage: 1, searchPage: 1,
    browseNextCursor: '', searchNextCursor: '', searchResults: [], hasMoreSearch: false,
    searchSource: async (_source, query, page, cursor, _current, _guard, resume) => {
      calls.push({ query, page, cursor, ...(resume === undefined ? {} : { resume }) })
      const reply = replies.shift(); if (reply instanceof Error) throw reply; return reply
    },
    homeAvailable: true, homeSections: [], listings: [{ id: 'popular', name: 'Popular', kind: 'popular' }],
    browseSections: [{ listing: { id: 'popular' }, manga: [{ id: 'old' }] }], popularManga: [{ id: 'old' }],
    defaultSourceFilterValues: () => ({}), mergeSavedSourceFilterValues: (_source, _kind, values) => values,
    isCurrentBrowseSource: () => true, isSameBrowseSource: () => true,
    loadSourceListings: async () => [], loadSourceFilters: async () => ({ filters: [], supportsFilterFetching: false }),
    loadSourceHomeSections: async () => { calls.push('home'); throw challenge() },
    loadMangaListing: async (_source, listing, page, cursor) => { calls.push({ listing, page, cursor }); throw challenge() },
  })
  return { model, source: sourceSummary, calls, replies, replaceEntry: () => { entry = { enabled: true } },
    changeSettings: () => revision++, changeSession: () => sessionRevision++,
    preferenceReads, preferenceWrites, saveSearchFilters: values => { savedSearchFilters = values } }
}

function searchInitializationFixture() {
  const f = fixture()
  // Use the production normalization/preference methods for the race. Only
  // external persistence and async source responses remain controlled inputs.
  delete f.model.defaultSourceFilterValues
  delete f.model.mergeSavedSourceFilterValues
  delete f.model.isCurrentBrowseSource
  f.source.capabilities = ['sourceInfo', 'filters', 'mangaList', 'listings']
  f.model.loadSourceFilters = async () => ({ filters: [
    { id: 'sort', type: 'select', scope: 'search', value: 'relevance' },
  ], supportsFilterFetching: false })
  return f
}

test('explicit source login cancels and reopens safely, then retries only its original operation once', async () => {
  for (const scope of ['browse', 'search']) {
    const f = fixture(); f.source.authentication = { kind: 'credentials' }; let retries = 0
    const error = new SourceRuntimeError({ ok: false, error: { code: 'auth_required', status: 401 } })
    f.model.publishWebChallenge(scope, error, false, f.model.webChallengeGuard(scope), async () => { retries++ })
    assert.equal(f.model[scope + 'WebChallenge'], null)
    const first = f.model.authenticationRequest(scope, () => true)
    assert.ok(first); assert.equal(f.model.authenticationRequest(scope, () => true), null)
    first.cancel(); const second = f.model.authenticationRequest(scope, () => true)
    assert.ok(second); await first.complete(); assert.equal(retries, 0)
    await second.complete(); await second.complete(); assert.equal(retries, 1)
    assert.equal(f.model[scope + 'Authentication'], null)
  }
})

test('verification and authentication echo a checkpoint once into the original search', async () => {
  for (const kind of ['verification', 'authentication']) {
    const f = fixture()
    if (kind === 'authentication') f.source.authentication = { kind: 'web' }
    const code = kind === 'authentication' ? 'auth_required' : 'challenge_required'
    f.replies.push(new SourceRuntimeError({ ok: false, error: { code, interactionState: 'search:document' } }))
    await f.model.runSearch(f.source, 'same query')
    assert.deepEqual(f.calls, [{ query: 'same query', page: 1, cursor: '' }])
    f.replies.push({ manga: [{ id: 'result' }], hasNextPage: true, nextCursor: 'next' })
    if (kind === 'authentication') {
      const receipt = f.model.authenticationRequest('search', () => true)
      assert.ok(receipt)
      await receipt.complete()
    } else {
      const { id } = f.model.searchWebChallenge
      assert.equal(f.model.claimWebChallenge('search', id, true), true)
      assert.equal(await f.model.completeWebChallenge('search', id, true), true)
      assert.equal(await f.model.completeWebChallenge('search', id, true), false)
    }
    f.replies.push({ manga: [{ id: 'other' }], hasNextPage: false })
    await f.model.loadMoreSearch()
    assert.deepEqual(f.calls, [
      { query: 'same query', page: 1, cursor: '' },
      { query: 'same query', page: 1, cursor: '', resume: { kind, state: 'search:document' } },
      { query: 'same query', page: 2, cursor: 'next' },
    ])
  }
})

test('login cannot replay an obsolete query, filter, installation or settings; HTTP403 remains a refusal', async () => {
  for (const changed of ['query', 'filter', 'installation', 'settings']) {
    const f = fixture(); f.source.authentication = { kind: 'credentials' }; let retries = 0
    f.model.publishWebChallenge('search', new SourceRuntimeError({ ok: false, error: { code: 'auth_required' } }), false,
      f.model.webChallengeGuard('search'), async () => { retries++ })
    const request = f.model.authenticationRequest('search', () => true)
    if (changed === 'query') f.model.searchQuery = 'different'
    if (changed === 'filter') f.model.searchFilterValues = { sort: 'different' }
    if (changed === 'installation') f.replaceEntry()
    if (changed === 'settings') f.changeSettings()
    assert.equal(request.current(), false); await request.complete(); assert.equal(retries, 0)
  }
  const f = fixture(); f.source.authentication = { kind: 'credentials' }
  f.model.publishWebChallenge('search', new SourceRuntimeError({ ok: false, error: { code: 'auth_required', status: 403 } }), false,
    () => true, async () => assert.fail('403 must not retry'))
  assert.equal(f.model.searchAuthentication, null)
})

test('in-place Browse search restores saved filters before dispatch and late listing cannot retire its guard', async () => {
  const f = searchInitializationFixture()
  f.saveSearchFilters({ sort: 'views:desc' })
  f.model.loadSourceListings = async () => [{ id: 'popular', kind: 'popular' }]
  let finishListing, finishSearch, current
  f.model.loadMangaListing = () => new Promise(resolve => { finishListing = resolve })
  const browsing = f.model.loadBrowseHome(f.source)
  await new Promise(setImmediate)
  assert.equal(typeof finishListing, 'function')
  // Submit through the same entry point as the Browse title field.
  // There is deliberately no ensureSearchFilters call in this user path.
  f.model.searchSource = async (_source, query, _page, _cursor, active) => {
    current = active
    assert.equal(query, 'One Piece')
    assert.deepEqual(f.model.filterValuesForQuery(f.model.searchFilterValues, query), { sort: 'views:desc' })
    return new Promise(resolve => { finishSearch = resolve })
  }
  const searching = f.model.submitSearch(f.source, 'One Piece')
  await new Promise(setImmediate)
  assert.equal(current(), true)
  finishListing({ manga: [{ id: 'old-list' }], hasNextPage: false })
  await browsing
  assert.equal(current(), true)
  assert.deepEqual(f.model.searchFilterValues, { sort: 'views:desc' })
  finishSearch({ manga: [{ id: 'found' }], hasNextPage: false })
  await searching
  assert.deepEqual(f.model.searchResults, [{ id: 'found' }])
})

test('submitting the same live search preserves the in-flight request and its verification receipt', async () => {
  const f = searchInitializationFixture()
  let failSearch, requests = 0
  f.model.searchSource = async () => {
    requests += 1
    return new Promise((_resolve, reject) => { failSearch = reject })
  }
  const live = f.model.runSearch(f.source, 'One Piece')
  await new Promise(setImmediate)
  await f.model.submitSearch(f.source, ' One Piece ')
  assert.equal(requests, 1)
  failSearch(challenge())
  await live
  const receipt = f.model.searchWebChallenge
  assert.ok(f.model.claimWebChallenge('search', receipt.id, true))
  await f.model.submitSearch(f.source, 'One Piece')
  assert.equal(requests, 1)
  assert.ok(f.model.canRetryWebChallenge('search', receipt.id, true))
})

test('nonpersistent search skips saved choices and preserves its temporary filter on runSearch', async () => {
  const f = searchInitializationFixture()
  f.saveSearchFilters({ sort: 'views:desc' })
  await f.model.ensureSearchFilters(f.source, false)
  assert.deepEqual(f.model.searchFilterValues, {})
  assert.equal(f.model.setSearchFilterValue('sort', 'name:asc'), true)
  f.model.searchSource = async () => {
    assert.deepEqual(f.model.searchFilterValues, { sort: 'name:asc' })
    return { manga: [{ id: 'temporary-choice' }], hasNextPage: false }
  }
  await f.model.runSearch(f.source, 'One Piece')
  assert.deepEqual(f.model.searchResults, [{ id: 'temporary-choice' }])
  assert.deepEqual(f.preferenceReads, [])
  assert.deepEqual(f.preferenceWrites, [])
})

test('late search-filter initialization cannot overwrite a newer query or changed source identity/settings', async () => {
  for (const replaced of ['query', 'source', 'entry', 'settings']) {
    const f = searchInitializationFixture()
    let finishOld, schemaCalls = 0
    f.model.loadSourceFilters = async () => {
      if (++schemaCalls === 1) return new Promise(resolve => { finishOld = resolve })
      return { filters: [{ id: 'sort', type: 'select', value: 'name:asc' }], supportsFilterFetching: false }
    }
    const dispatched = []
    f.model.searchSource = async (_source, query) => {
      dispatched.push(query)
      return { manga: [{ id: query }], hasNextPage: false }
    }
    // SourceSearchPage may already be preparing its schema when an in-place
    // search (or a source/settings change) supersedes that initialization.
    const old = f.model.ensureSearchFilters(f.source)
    await new Promise(setImmediate)
    if (replaced === 'query') await f.model.runSearch(f.source, 'new')
    else if (replaced === 'source') f.model.setSelectedSource({ ...f.source, sourceId: 'other' })
    else if (replaced === 'entry') f.replaceEntry()
    else f.changeSettings()
    finishOld({ filters: [{ id: 'sort', type: 'select', value: 'stale' }], supportsFilterFetching: false })
    await old
    assert.deepEqual(dispatched, replaced === 'query' ? ['new'] : [], replaced)
    assert.deepEqual(f.model.searchFilterValues, replaced === 'query' ? { sort: 'name:asc' } : {}, replaced)
    assert.deepEqual(f.model.filters.map(filter => filter.value), replaced === 'query' ? ['name:asc'] : [], replaced)
  }
})

test('a challenge is claimed once, cancelled without retry, and a new user attempt may ask again', async () => {
  const f = fixture(); f.replies.push(challenge(), challenge())
  await f.model.runSearch(f.source, 'one')
  const receipt = f.model.searchWebChallenge
  assert.deepEqual(Object.keys(receipt).sort(), ['allowClearanceRetry', 'id', 'scope', 'sourceId'])
  assert.equal(f.model.claimWebChallenge('search', receipt.id, false), false)
  assert.equal(f.model.claimWebChallenge('search', receipt.id, true), true)
  assert.equal(f.model.claimWebChallenge('search', receipt.id, true), false)
  f.model.cancelWebChallenge('search', receipt.id)
  assert.equal(await f.model.completeWebChallenge('search', receipt.id, true), false)
  assert.equal(f.calls.length, 1)
  await f.model.runSearch(f.source, 'one')
  assert.ok(f.model.searchWebChallenge.id > receipt.id)
})
test('completed verification retries the original first search once; repeated challenge stays manual', async () => {
  const f = fixture(); f.replies.push(challenge(), challenge())
  await f.model.runSearch(f.source, 'one')
  const { id } = f.model.searchWebChallenge
  assert.equal(f.model.claimWebChallenge('search', id, true), true)
  assert.equal(await f.model.completeWebChallenge('search', id, true), true)
  assert.deepEqual(f.calls.map(call => [call.query,call.page]), [['one',1],['one',1]])
  assert.equal(f.model.searchWebChallenge, null)
  assert.equal(f.model.searchNeedsWebSession, true)
  assert.equal(await f.model.completeWebChallenge('search', id, true), false)
})
for (const [name, mutate] of [
  ['query', f => { f.model.searchQuery = 'two' }], ['filters', f => { f.model.searchFilterValues = { genre: 'new' } }],
  ['page', f => { f.model.searchPage++ }], ['cursor', f => { f.model.searchNextCursor = 'other' }],
  ['request', f => { f.model.searchRequestId++ }], ['source', f => { f.model.selectedSource = { ...f.source, sourceId: 'other' } }],
  ['package', f => f.replaceEntry()], ['settings', f => f.changeSettings()],
]) test(`verification cannot retry stale ${name}`, async () => {
  const f = fixture(); f.replies.push(challenge())
  await f.model.runSearch(f.source, 'one'); const { id } = f.model.searchWebChallenge
  assert.equal(f.model.claimWebChallenge('search', id, true), true)
  mutate(f)
  assert.equal(await f.model.completeWebChallenge('search', id, true), false)
  assert.equal(f.calls.length, 1)
})
test('pagination challenge retains rows and retries the exact failed page/cursor without starting first search', async () => {
  const f = fixture(); Object.assign(f.model, { searchQuery: 'one', searchPage: 2,
    searchNextCursor: 'next3', searchResults: [{ id: 'old' }], hasMoreSearch: true })
  f.replies.push(challenge(), { manga: [{ id: 'new' }], hasNextPage: false })
  await f.model.loadMoreSearch(); const { id } = f.model.searchWebChallenge
  f.model.claimWebChallenge('search', id, true)
  assert.equal(await f.model.completeWebChallenge('search', id, true), true)
  assert.deepEqual(f.calls, [{ query: 'one', page: 3, cursor: 'next3' }, { query: 'one', page: 3, cursor: 'next3' }])
  assert.equal(f.model.searchResults.length, 2)
})
test('empty continuation advances to the real end without losing existing results', async () => {
  const f = fixture(); Object.assign(f.model, { searchQuery: 'english', searchPage: 1,
    searchNextCursor: '3', searchResults: [{ id: '421586' }], hasMoreSearch: true })
  f.replies.push({ manga: [], hasNextPage: true, nextCursor: '6' }, { manga: [], hasNextPage: false })
  await f.model.loadMoreSearch()
  assert.deepEqual(f.calls, [{ query: 'english', page: 2, cursor: '3' }, { query: 'english', page: 3, cursor: '6' }])
  assert.deepEqual(f.model.searchResults, [{ id: '421586' }])
  assert.equal(f.model.hasMoreSearch, false)
  assert.equal(f.model.loadingSearch, false)
})
test('an empty first page with a next cursor does not become the empty-result screen', async () => {
  const f = fixture()
  f.replies.push({ manga: [], hasNextPage: true, nextCursor: '4' },
    { manga: [{ id: 'found' }], hasNextPage: true, nextCursor: '5' })
  await f.model.runSearch(f.source, 'one')
  // The real VM passes its empty first-page cursor; the request builder turns
  // it into args.page.cursor=null. Continuation still uses the exact provider cursor.
  assert.deepEqual(f.calls.map(call => [call.page, call.cursor]), [[1, ''], [2, '4']])
  assert.deepEqual(f.model.searchResults, [{ id: 'found' }])
  assert.equal(f.model.searchNextCursor, '5')
  assert.equal(f.model.hasMoreSearch, true)
})
test('verification after empty pages retries the failed cursor even before any visible result', async () => {
  const f = fixture()
  f.replies.push({ manga: [], hasNextPage: true, nextCursor: '3' },
    { manga: [], hasNextPage: true, nextCursor: '6' }, challenge(),
    { manga: [{ id: 'found' }], hasNextPage: false })
  await f.model.runSearch(f.source, 'one')
  const receipt = f.model.searchWebChallenge
  assert.ok(receipt)
  assert.equal(f.model.claimWebChallenge('search', receipt.id, true), true)
  assert.equal(await f.model.completeWebChallenge('search', receipt.id, true), true)
  assert.deepEqual(f.calls.map(call => [call.page, call.cursor]), [[1, ''], [2, '3'], [3, '6'], [3, '6']])
  assert.deepEqual(f.model.searchResults, [{ id: 'found' }])
})
test('settings changing during an empty continuation prevents both publishing and further requests', async () => {
  const f = fixture(); Object.assign(f.model, { searchQuery: 'one', searchPage: 1,
    searchNextCursor: '3', searchResults: [{ id: 'old' }], hasMoreSearch: true })
  f.model.searchSource = async () => {
    f.calls.push('requested'); f.changeSettings()
    return { manga: [], hasNextPage: true, nextCursor: '6' }
  }
  await f.model.loadMoreSearch()
  assert.equal(f.calls.length, 1)
  assert.equal(f.model.searchNextCursor, '3')
  assert.deepEqual(f.model.searchResults, [{ id: 'old' }])
})
for (const intent of [intents.INITIAL, intents.LISTING_REPLACEMENT, intents.PAGINATION]) {
  test(`browse ${intent} retries only its original branch once`, async () => {
    const f = fixture()
    if (intent === intents.INITIAL) await f.model.loadBrowseHome(f.source)
    else if (intent === intents.LISTING_REPLACEMENT) await f.model.selectBrowseListing({ id: 'latest' })
    else { f.model.hasMoreBrowse = true; await f.model.loadMoreBrowse() }
    const receipt = f.model.browseWebChallenge
    assert.ok(receipt); assert.equal(f.model.claimWebChallenge('browse', receipt.id, true), true)
    assert.equal(await f.model.completeWebChallenge('browse', receipt.id, true), true)
    assert.equal(f.calls.length, 2)
    assert.deepEqual(f.calls[0], f.calls[1])
    assert.equal(f.model.browseWebChallenge, null)
    assert.equal(f.model.browseNeedsWebSession, true)
  })
}
test('plain HTTP403 and missing approved origins never issue an automatic challenge', async () => {
  for (const error of [new SourceRuntimeError({ ok:false,error:{code:'permission_denied',status:403} }), challenge()]) {
    const f = fixture(); if (error.diagnostic.kind === 'challenge') f.source.webSessionOrigins = []
    f.replies.push(error); await f.model.runSearch(f.source, 'one')
    assert.equal(f.model.searchWebChallenge, null)
  }
})
test('an old completion cannot consume a newer challenge receipt', async () => {
  const f = fixture(); f.replies.push(challenge(), challenge())
  await f.model.runSearch(f.source,'one'); const old = f.model.searchWebChallenge
  f.model.claimWebChallenge('search',old.id,true)
  await f.model.runSearch(f.source,'two'); const current = f.model.searchWebChallenge
  f.model.cancelWebChallenge('search',old.id)
  assert.equal(await f.model.completeWebChallenge('search',old.id,true),false)
  assert.equal(f.model.searchWebChallenge.id,current.id)
})


test('completion rejected on hidden route consumes the old claim, even after route becomes visible', async () => {
  const f = fixture(); f.replies.push(challenge())
  await f.model.runSearch(f.source, 'one'); const { id } = f.model.searchWebChallenge
  f.model.claimWebChallenge('search', id, true)
  assert.equal(await f.model.completeWebChallenge('search', id, false), false)
  assert.equal(f.model.searchWebChallenge, null)
  assert.equal(f.model.searchWebChallengeGate.claim(id, true), false)
  assert.equal(f.calls.length, 1)
})
test('browse metadata results do not invalidate its later listing challenge', async () => {
  const f = fixture()
  f.model.loadSourceListings = async () => [{ id: 'latest' }]
  f.model.loadSourceFilters = async () => ({ filters: [{ id: 'genre' }], supportsFilterFetching: false })
  f.model.loadSourceHomeSections = async () => []
  f.model.mergeSavedSourceFilterValues = (_source, _kind, values) => values
  f.model.defaultSourceFilterValues = () => ({ genre: 'all' })
  f.source.capabilities = ['sourceInfo', 'mangaList', 'listings', 'filters']
  f.model.defaultListingForBrowse = listings => listings[0]
  await f.model.loadBrowseHome(f.source)
  const receipt = f.model.browseWebChallenge
  assert.ok(receipt)
  assert.equal(f.model.claimWebChallenge('browse', receipt.id, true), true)
  assert.equal(await f.model.completeWebChallenge('browse', receipt.id, true), true)
  assert.deepEqual(f.calls, [{ listing: 'latest', page: 1, cursor: '' }, { listing: 'latest', page: 1, cursor: '' }])
})


// User adoption of SOURCE_BROWSE_HOME_STRUCTURE replaces the old mixed
// Home+default-listing behavior; these execute the production VM methods.
test('Home and listings are exclusive; refreshing a selected listing keeps its rows and destination', async () => {
  const f = fixture(), home = [{ id: 'recommend', manga: [{ id: 'home1' }] }]
  f.source.capabilities = ['sourceInfo', 'home', 'mangaList', 'listings']
  f.model.loadSourceListings = async () => [{ id: 'popular', kind: 'popular' }, { id: 'latest' }]
  f.model.loadSourceHomeSections = async () => { f.calls.push('home'); return home }
  f.model.loadMangaListing = async (_source, id) => { f.calls.push(id); return { manga: [{ id }], hasNextPage: false } }
  await f.model.loadBrowseHome(f.source)
  assert.deepEqual(f.calls, ['home']); assert.equal(f.model.selectedListingId, '')
  assert.deepEqual(f.model.homeSections, home); assert.deepEqual(f.model.browseSections, [])
  assert.equal(f.model.hasMoreBrowse, false)
  assert.equal(f.model.currentListing().id, 'popular') // existing filter destination from Home
  await f.model.selectBrowseListing({ id: 'latest' })
  assert.deepEqual(f.model.homeSections, []); assert.equal(f.model.homeAvailable, true)
  const oldRows = f.model.browseSections
  let reject
  f.model.loadMangaListing = async (_source, id) => { f.calls.push(id); return new Promise((_r, fail) => { reject = fail }) }
  const refreshing = f.model.loadBrowseHome(f.source, intents.REFRESH)
  await new Promise(setImmediate)
  assert.equal(f.model.browseSections, oldRows); assert.equal(f.model.selectedListingId, 'latest')
  reject(Error('offline')); await refreshing
  assert.equal(f.model.browseSections, oldRows); assert.equal(f.model.browseErrorIntent, intents.REFRESH)
  f.model.loadMangaListing = async (_source, id) => { f.calls.push(id); return { manga: [{ id: 'new' }], hasNextPage: false } }
  await f.model.retryBrowseFailure()
  assert.deepEqual(f.calls, ['home', 'latest', 'latest', 'latest'])
  assert.equal(f.model.selectedListingId, 'latest'); assert.deepEqual(f.model.homeSections, [])
})
// The user now requires the target to own loading and failure immediately.
test('a failed switch displays Home and verification retries Home only', async () => {
  const f = fixture()
  f.model.hasMoreBrowse = true
  await f.model.selectBrowseHome()
  assert.deepEqual(f.model.browseSections, []); assert.equal(f.model.selectedListingId, '')
  await f.model.loadMoreBrowse()
  assert.deepEqual(f.calls, ['home'])
  const receipt = f.model.browseWebChallenge
  assert.ok(receipt); f.model.claimWebChallenge('browse', receipt.id, true)
  f.model.loadSourceHomeSections = async () => { f.calls.push('home'); return [{ id: 'home', manga: [{ id: 'ready' }] }] }
  assert.equal(await f.model.completeWebChallenge('browse', receipt.id, true), true)
  assert.deepEqual(f.calls, ['home', 'home']); assert.equal(f.model.selectedListingId, '')
  assert.deepEqual(f.model.browseSections, []); assert.equal(f.model.homeSections[0].manga[0].id, 'ready')
})

test('a cold login-only listing owns the first error and login retries that destination', async () => {
  const f = fixture(), ai = { id: 'ai-recommended', supportsFilters: false }
  f.source.authentication = {}
  let reject
  f.model.loadMangaListing = async (_source, id) => {
    f.calls.push(id)
    return new Promise((_resolve, fail) => { reject = fail })
  }
  const pending = f.model.selectBrowseListing(ai)
  assert.equal(f.model.selectedListingId, ai.id)
  assert.equal(f.model.browseContentState, 'loading')
  assert.deepEqual(f.model.popularManga, [])
  reject(new SourceRuntimeError({ ok: false, error: { code: 'auth_required' } }))
  await pending
  assert.equal(f.model.browseContentState, 'error')
  assert.ok(f.model.browseAuthentication)
  const request = f.model.authenticationRequest('browse', () => true)
  assert.ok(request)
  f.model.loadMangaListing = async (_source, id) => {
    f.calls.push(id); return { manga: [{ id: 'recommendation' }], hasNextPage: false }
  }
  await request.complete()
  assert.deepEqual(f.calls, [ai.id, ai.id])
  assert.deepEqual(f.model.popularManga, [{ id: 'recommendation' }])
})

test('warm switches present the target cache, revalidate, and discard late responses', async () => {
  const f = fixture(), latest = { id: 'latest' }, popular = { id: 'popular' }
  const result = id => ({ manga: [{ id }], hasNextPage: false })
  f.model.loadMangaListing = async () => result('cached-latest')
  await f.model.selectBrowseListing(latest)
  const pending = new Map()
  f.model.loadMangaListing = async (_source, id) => new Promise(resolve => pending.set(id, resolve))
  const cold = f.model.selectBrowseListing(popular)
  assert.equal(f.model.selectedListingId, popular.id)
  assert.deepEqual(f.model.popularManga, [])
  const warm = f.model.selectBrowseListing(latest)
  assert.equal(f.model.selectedListingId, latest.id)
  assert.deepEqual(f.model.popularManga, result('cached-latest').manga)
  pending.get(popular.id)(result('late-popular')); await cold
  assert.equal(f.model.loadingBrowse, true)
  assert.deepEqual(f.model.popularManga, result('cached-latest').manga)
  pending.get(latest.id)(result('fresh-latest')); await warm
  assert.deepEqual(f.model.popularManga, result('fresh-latest').manga)
  f.changeSession()
  const afterSessionChange = f.model.selectBrowseListing(latest)
  assert.equal(f.model.browseContentState, 'loading')
  assert.deepEqual(f.model.popularManga, [])
  pending.get(latest.id)(result('another-session')); await afterSessionChange
})
test('a late Home response cannot overwrite a newly selected source', async () => {
  const f = fixture(); let resolve
  f.model.loadSourceHomeSections = async () => new Promise(done => { resolve = done })
  const switching = f.model.selectBrowseHome()
  f.model.setSelectedSource({ ...f.source, sourceId: 'other' })
  resolve([{ id: 'stale', manga: [{ id: 'wrong' }] }]); await switching
  assert.equal(f.model.selectedSource.sourceId, 'other')
  assert.deepEqual(f.model.homeSections, []); assert.deepEqual(f.model.browseSections, [])
  assert.equal(f.model.homeAvailable, false)
})


const { hasNewSourceClearance, sourceChallengeWebUserAgent, sourceClearanceCookieState } =
  moduleFrom('sourceRuntime/SourceWebChallengeGate')
test('clearance candidate requires a nonempty changed exact cookie; other names and ambiguous duplicates cannot complete', () => {
  for (const [before, after] of [['', 'sid=x'], ['cf_clearance=a', 'cf_clearance=a; sid=new'],
    ['cf_clearance=a', 'cf_clearance='], ['', 'not_cf_clearance=a'], ['', 'cf_clearance=a; cf_clearance=b']]) {
    assert.equal(hasNewSourceClearance(before, after), false)
  }
  assert.equal(hasNewSourceClearance('', 'sid=x; cf_clearance=a=b; theme=y'), true)
  assert.equal(hasNewSourceClearance('cf_clearance=old', 'cf_clearance=new'), true)
})

const sheetText = read('components/SourceWebSessionSheet').replace('export struct SourceWebSessionSheet', 'export class SourceWebSessionSheet')
const sheetAst = ts.createSourceFile('sheet.ts', sheetText, ts.ScriptTarget.Latest, true)
const sheetOwner = sheetAst.statements.find(n => ts.isClassDeclaration(n) && n.name?.text === 'SourceWebSessionSheet')
const sheetMethods = ['isCurrent','updateNavState','loadInitialPage','pageBegan','pageEnded','mainPageFailed',
  'completeSourceSession','close','sessionChanged','aboutToDisappear','consoleMessage','resourceFailed','navigationRequested',
  'pageVisible','renderedDocumentFallbackEnabled','renderedDocumentReady','autoCompleteRenderedDocument','delay']
const sheetSource = `export class Sheet { ${sheetMethods.map(name => sheetOwner.members.find(n => n.name?.text === name).getText(sheetAst).replace(/@Monitor\([^\n]*\)\s*/g, '')).join('\n')} }`
function sheetFixture(loginUserAgent, websitePolicy, nativeUserAgent = 'Web UA') {
  let cookies = 'cf_clearance=old', failRead = false, saveError = false, saveWait = Promise.resolve(), probeResult = Promise.resolve(false)
  let redirectedProbeAllowed = false
  const probes = [], cancelledProbes = [], staged = [], selectors = [], readySelectors = new Set()
  const exports = {}, granted = [], completed = [], events = [], pageLoads = []
  const webview = { WebCookieManager: {
    isCookieAllowed: () => true, isThirdPartyCookieAllowed: () => false,
    fetchCookieSync: () => { if (failRead) throw Error('unavailable'); return cookies },
    saveCookieSync: () => { if (saveError) throw Error('async required') }, saveCookieAsync: () => saveWait,
  } }
  new Function('exports','webview','appSourceWebSessionStore','sourceWebOrigin','hasNewSourceClearance','sourceClearanceCookieState','DiagnosticLogger','AppStrings','mangaHttpUrl','readSourceWebCookies','probeSourceWebSession','cancelSourceWebProbe',
    'appSourceRuntimeRegistry', 'sourceChallengeWebUserAgent', 'renderedDocumentReadySelector', 'cancelSourceWebDocument',
    'sourceRenderedDocumentFallbackEnabled', compile(sheetSource))(
    exports, webview, { pendingLoginUserAgent: () => loginUserAgent,
      canProbeRedirectedDocument: () => redirectedProbeAllowed,
      complete: (...args) => { granted.push(args); return { state:'available' } } },
    u => { try { return new URL(u).origin } catch { return '' } }, hasNewSourceClearance, sourceClearanceCookieState,
    { info: (...args) => events.push(args) }, { get: s => s }, moduleFrom('model/MangaWebLink').mangaHttpUrl,
    fullUrl => webview.WebCookieManager.fetchCookieSync(fullUrl, false),
    (...args) => { probes.push(args); return probeResult }, (...args) => cancelledProbes.push(args),
    { lookup: () => ({ entry: { websitePolicy } }) }, sourceChallengeWebUserAgent,
    policy => typeof policy?.renderedDocumentFallback === 'object' ? policy.renderedDocumentFallback.readySelector ?? '' : '',
    () => {}, policy => policy?.renderedDocumentFallback === true || typeof policy?.renderedDocumentFallback === 'object')
  const sheet = new exports.Sheet(), initialUrl = 'https://test.invalid/catalog'
  Object.assign(sheet, { mode:'challenge', params: {url:initialUrl,sourceSession:{sourceId:'test',sessionId:'attempt1'}},
    autoRetryOnClearance:true,canProbeOriginal:()=>true,active:true,epoch:1,controllerReady:true,loading:false,completing:false,completed:false,
    autoRetryStarted:false,autoDocumentAttempt:0,pageRevision:0,pageUrl:'',pageFailed:false,clearanceBaseline:undefined,webTokenStorageKey:'',
    controller:{loadUrl:()=>pageLoads.push(sheet.customUa),getUrl:()=>sheet.pageUrl,getCustomUserAgent:()=>sheet.customUa??'',
      setCustomUserAgent: ua => { sheet.customUa=ua },getUserAgent:()=>nativeUserAgent,
      accessBackward:()=>false,accessForward:()=>false,
      runJavaScript: async script => JSON.stringify(require('node:vm').runInNewContext(script, {
        location: { href: sheet.pageUrl }, document: { readyState: 'complete', querySelector: selector => {
          selectors.push(selector); return readySelectors.has(selector) ? {} : null
        } },
      })) },
    delay: async () => {}, stageRenderedDocument: async (...args) => { staged.push(args); return true },
    onCompleted: status => completed.push(status),onClose:()=>events.push('closed'),
    getUIContext:()=>({getPromptAction:()=>({showToast:()=>{}})}),
  })
  sheet.loadInitialPage(); sheet.navigationRequested({data:{isMainFrame:()=>true,getRequestUrl:()=>initialUrl}}); sheet.pageBegan({url:initialUrl})
  return { sheet, initialUrl, granted, completed, events, probes, cancelledProbes, pageLoads, staged, selectors,
    readySelector: selector => readySelectors.add(selector),
    allowRedirectProbe: () => { redirectedProbeAllowed = true },
    setProbe:p=>probeResult=p, setCookies:s=>cookies=s, failRead:()=>failRead=true,
    delaySave:()=> { saveError=true; let resolve; saveWait=new Promise(r=>resolve=r); return resolve } }
}
const settled = () => new Promise(resolve=>setImmediate(resolve))
test('authorization-only selector completes an unchanged-clearance POST grant without HTML or GET probe', async () => {
  const f = sheetFixture(undefined, { webSessionReadySelector: '.real-content', renderedDocumentFallback: true })
  f.sheet.canProbeOriginal = () => false // POST has no rejected GET handle
  f.readySelector('.real-content')
  f.sheet.pageEnded({ url: f.initialUrl }); await settled()
  assert.equal(f.granted.length, 1)
  assert.equal(f.completed.length, 1)
  assert.equal(f.granted[0][2], f.initialUrl)
  assert.equal(f.staged.length, 0, 'a session selector never stages HTML, even with boolean fallback declared')
  assert.equal(f.probes.length, 0)
  f.sheet.pageEnded({ url: f.initialUrl }); await settled()
  assert.equal(f.granted.length, 1)
})

test('session readiness keeps fallback priority and excludes login while retaining redirected native probe', async () => {
  const fallback = sheetFixture(undefined, { webSessionReadySelector: '.session',
    renderedDocumentFallback: { readySelector: '.rendered' } })
  fallback.readySelector('.rendered')
  fallback.sheet.pageEnded({ url: fallback.initialUrl }); await settled()
  assert.equal(fallback.granted.length, 1)
  assert.equal(fallback.staged.length, 1)
  assert.ok(fallback.selectors.length > 0 && fallback.selectors.every(selector => selector === '.rendered'))
  const login = sheetFixture(undefined, { webSessionReadySelector: '.session' })
  login.sheet.mode = 'login'; login.sheet.autoRetryOnClearance = false; login.readySelector('.session')
  login.sheet.pageEnded({ url: login.initialUrl }); await settled()
  assert.equal(login.granted.length, 0)
  assert.equal(login.selectors.length, 0)
  const missing = sheetFixture(undefined, { webSessionReadySelector: '.not-present' })
  await missing.sheet.autoCompleteRenderedDocument(1, 'test', 'attempt1', true)
  assert.equal(missing.granted.length, 0)
  const redirected = sheetFixture(undefined, { webSessionReadySelector: '.session' })
  redirected.readySelector('.session'); redirected.allowRedirectProbe(); redirected.setProbe(Promise.resolve(true))
  redirected.sheet.pageUrl = 'https://other.invalid/landing'
  redirected.sheet.pageEnded({ url: redirected.sheet.pageUrl }); await settled()
  assert.equal(redirected.selectors.length, 0, 'the new selector cannot authorize another origin')
  assert.equal(redirected.probes.length, 1, 'the prior explicit redirected GET proof remains available')
  assert.equal(redirected.granted.length, 1)
  assert.equal(redirected.granted[0][2], redirected.initialUrl)
})

test('authorization readiness rejects stale document/session state before and after asynchronous Cookie save', async () => {
  const changes = [
    f => { f.sheet.epoch++ },
    f => { f.sheet.params.sourceSession.sourceId = 'other' },
    f => { f.sheet.params.sourceSession.sessionId = 'replacement' },
    f => { f.sheet.pageRevision++ },
    f => { f.sheet.pageUrl = 'https://test.invalid/another-document' },
    f => { f.sheet.pageUrl = 'https://other.invalid/landing' },
    f => { f.sheet.params.url = 'https://other.invalid/initial' },
    f => { f.sheet.pageFailed = true },
  ]
  for (const phase of ['selector', 'cookie']) for (const change of changes) {
    const f = sheetFixture(undefined, { webSessionReadySelector: '.session' })
    f.sheet.canProbeOriginal = () => false; f.readySelector('.session')
    const release = phase === 'cookie' ? f.delaySave() : undefined
    const pending = f.sheet.autoCompleteRenderedDocument(1, 'test', 'attempt1', true)
    if (phase === 'cookie') { await settled(); assert.equal(f.sheet.completing, true) }
    change(f); release?.(); await pending
    assert.equal(f.granted.length, 0, phase)
    assert.equal(f.completed.length, 0, phase)
    assert.equal(f.staged.length, 0, phase)
  }
})

test('challenge uses the current ArkWeb identity before navigation and on completion', async () => {
  const native = 'Mozilla/5.0 (Phone; OpenHarmony 7.0) AppleWebKit/537.36 ArkWeb/7.0 Mobile'
  const mobile = 'Mozilla/5.0 (Phone; OpenHarmony 7.0; Android 10) AppleWebKit/537.36 ArkWeb/7.0 Mobile'
  const legacy = { webSessionUserAgent: 'Desktop Firefox' }
  const f = sheetFixture(undefined, legacy, native)
  assert.deepEqual(f.pageLoads, [mobile])
  f.sheet.customUa = 'Previously loaded desktop UA'
  f.sheet.params = { url: f.initialUrl, sourceSession: { sourceId: 'test', sessionId: 'attempt2', requestHandle: 'request' } }
  f.sheet.sessionChanged()
  f.sheet.pageBegan({ url: f.initialUrl })
  f.sheet.pageEnded({ url: f.initialUrl })
  await f.sheet.completeSourceSession()
  assert.deepEqual(f.pageLoads, [mobile, mobile])
  assert.equal(f.granted[0][3], mobile)
  const unmodified = sheetFixture(undefined, { systemWebAgentOrigins: ['https://test.invalid'] }, native)
  assert.deepEqual(unmodified.pageLoads, [native])
  assert.deepEqual(sheetFixture(undefined, undefined, mobile).pageLoads, [mobile])
})

test('declared web login uses its source UA for the actual page and completion', async () => {
  const f = sheetFixture('Fixed source desktop UA')
  f.sheet.autoRetryOnClearance = false
  f.sheet.pageEnded({ url: f.initialUrl }); await f.sheet.completeSourceSession()
  assert.equal(f.sheet.customUa, 'Fixed source desktop UA')
  assert.equal(f.granted[0][3], 'Fixed source desktop UA')
})

function authenticationPresenterFixture() {
  const ast = ts.createSourceFile('auth.ts', read('components/SourceAuthenticationSheetHost').replace(/\bstruct /g, 'class '), ts.ScriptTarget.Latest, true)
  const owner = ast.statements.find(n => ts.isClassDeclaration(n) && n.name?.text === 'SourceAuthenticationSheetHost')
  const methods = ['aboutToAppear', 'aboutToDisappear', 'requestChanged', 'current', 'open', 'refreshDisplayLabels', 'openWeb', 'status',
    'authenticate', 'credentialInputId', 'credentialInputRect', 'credentialViewData', 'requestCredentialFill',
    'offerCredentialSave', 'logout', 'finish', 'close', 'finishDismissal']
  const source = `export class Presenter { ${methods.map(name => owner.members.find(n => n.name?.text === name).getText(ast).replace(/@Monitor\([^\n]*\)\s*/g, '')).join('\n')} }`
  const replies = [], operations = [], exports = {}; let canceled = 0, completed = 0, cachedStatus, saveRequest, fillRequest, invalidLogin = false
  let saveCredential = (_context, _request, callback) => callback.onSuccess()
  class Service {
    entry = { sourceId: 'source' }
    descriptor = { kind: 'credentials', loginUrl: 'https://api.invalid/auth', credentialStorage: 'private' }
    title = 'Source'; alive = true
    loginUrl = this.descriptor.loginUrl
    constructor(_id, current) { this.current = current; if (invalidLogin) this.loginUrl = 'invalid login URL' }
    isCurrent() { return this.alive && this.current() }
    cancel() { this.alive = false }
    cachedStatus() { return cachedStatus }
    async run(op) { operations.push(op); const reply = replies.shift(); return await (reply ?? false) }
  }
  new Function('exports', 'SourceAuthenticationService', 'AppStrings', 'sourceAuthenticationOrigin', 'SourceRuntimeError',
    'komaToastOptions', 'DiagnosticLogger', 'autoFillManager', 'deviceInfo', 'KOMA_BUNDLE_NAME', 'sourceDisplayName', 'sourceAuthenticationDisplayLabel', compile(source))(
    exports, Service, { get: key => key }, value => new URL(value).origin, SourceRuntimeError, value => value, { warn() {} },
    { AutoFillType: { USER_NAME: 2, PASSWORD: 1 }, AutoFillTriggerType: { AUTO_REQUEST: 0 },
      requestAutoSave: (...args) => saveCredential(...args),
      requestAutoFill: (_context, request, callback) => { fillRequest = { request, callback } } },
    { apiAvailable: version => version === '26.0.0' }, 'com.honjow.koma', (_id, literal) => literal, (_id, _role, literal) => literal)
  const host = new exports.Presenter()
  const request = () => new SourceAuthenticationRequest('source', () => true, async () => { completed++ }, () => { canceled++ })
  Object.assign(host, { request: request(), active: true, mounted: false, shown: false, closing: false, opening: false, checking: false,
    completed: false, handled: null, presented: null, service: null, epoch: 0, webParams: {},
    onPresentedChanged() {}, onAuthenticationChanged() {},
    getUIContext: () => ({ getPromptAction: () => ({ showToast() {} }),
      getComponentUtils: () => ({ getRectangleById: id => ({
        windowOffset: { x: 10, y: id.endsWith('-username') ? 90 : 150 }, size: { width: 320, height: 48 },
      }) }) }) })
  return { host, replies, operations, request, setCached(value) { cachedStatus = value },
    setInvalidLogin() { invalidLogin = true },
    deferSave() { saveCredential = (_context, request, callback) => { saveRequest = { request, callback } } },
    get saveRequest() { return saveRequest },
    get fillRequest() { return fillRequest },
    get canceled() { return canceled }, get completed() { return completed } }
}
test('failed login setup still cancels when the system cannot show the toast', () => {
  const f = authenticationPresenterFixture()
  f.setInvalidLogin()
  f.host.getUIContext = () => ({ getPromptAction: () => ({ showToast() { throw Error('toast unavailable') } }) })
  assert.doesNotThrow(() => f.host.aboutToAppear())
  assert.equal(f.host.presented, null)
  assert.equal(f.host.shown, false)
  assert.equal(f.canceled, 1)
})

test('failed web login still closes when the system cannot show the toast', async () => {
  const f = authenticationPresenterFixture()
  f.host.aboutToAppear()
  await settled()
  f.host.opening = true
  f.host.getUIContext = () => ({ getPromptAction: () => ({ showToast() { throw Error('toast unavailable') } }) })
  f.replies.push(Promise.reject(Error('authentication unavailable')))
  await assert.doesNotReject(f.host.openWeb(f.host.epoch))
  assert.equal(f.host.opening, false)
  assert.equal(f.host.shown, false)
  assert.equal(f.canceled, 1)
})

test('successful source login keeps its credential fields until the system responds to saving', async () => {
  const f = authenticationPresenterFixture()
  f.deferSave()
  f.host.aboutToAppear()
  await settled()
  f.host.username = 'fixture-user'
  f.host.password = 'fixture-password'
  f.replies.push(true)
  const login = f.host.authenticate()
  await settled()
  assert.ok(f.saveRequest)
  assert.equal(f.host.shown, true)
  assert.equal(f.host.password, 'fixture-password')
  assert.equal(f.saveRequest.request.viewData.pageUrl, 'https://api.invalid')
  assert.deepEqual(f.saveRequest.request.viewData.pageNodeInfos.map(node => [node.autoFillType, node.value]),
    [[2, 'fixture-user'], [1, 'fixture-password']])
  f.saveRequest.callback.onFailure()
  await login
  assert.equal(f.host.shown, false)
  assert.equal(f.host.password, '')
  f.host.finishDismissal()
  assert.equal(f.completed, 1)
})
test('source login ignores a vault result that arrives after the user starts editing', async () => {
  const f = authenticationPresenterFixture()
  f.host.aboutToAppear()
  await settled()
  f.host.requestCredentialFill('username')
  assert.equal(f.fillRequest.request.viewData.pageUrl, 'https://api.invalid')
  f.host.username = 'manual-user'
  f.fillRequest.callback.onSuccess({
    pageNodeInfos: [{ autoFillType: 2, value: 'fixture-user' }, { autoFillType: 1, value: 'fixture-password' }],
  })
  assert.equal(f.host.username, 'manual-user')
  assert.equal(f.host.password, '')
})
test('login presenter retries after dismissal only, and late canceled initialization cannot close its replacement', async () => {
  const f = authenticationPresenterFixture(); f.host.aboutToAppear(); await settled()
  assert.equal(f.host.ready, true); assert.equal(f.host.checking, false)
  f.host.username = 'synthetic-user'; f.host.password = 'synthetic-password'; f.replies.push(true)
  await f.host.authenticate(); assert.equal(f.completed, 0); assert.equal(f.host.password, '')
  f.host.finishDismissal(); await settled(); assert.equal(f.completed, 1)
  f.host.finishDismissal(); assert.equal(f.completed, 1)
  let resolve
  f.host.request = f.request(); f.replies.push(new Promise(r => { resolve = r }))
  f.host.onPresentedChanged = shown => {
    if (shown) { assert.equal(f.host.checking, true); assert.equal(f.host.ready, false) }
  }
  f.host.requestChanged(); assert.equal(f.host.shown, true)
  f.host.close(); f.host.finishDismissal()
  f.host.request = f.request(); f.host.requestChanged(); await settled()
  const presented = f.host.presented
  resolve(false); await settled()
  assert.equal(f.host.presented, presented); assert.equal(f.host.shown, true)
  f.host.aboutToDisappear(); f.host.finishDismissal(); assert.equal(f.completed, 1)
  assert.ok(f.canceled > 0)
})
test('a confirmed account is rendered on first paint; stale checks preserve it unless status changes', async () => {
  const f = authenticationPresenterFixture()
  f.host.inSettings = true
  const snapshot = { authenticated: true, loginUrl: 'https://api.invalid/auth', needsRefresh: false }
  const presented = []
  f.host.onPresentedChanged = shown => {
    if (shown) presented.push([f.host.ready, f.host.authenticated, f.host.checking])
  }
  f.setCached(snapshot); f.host.aboutToAppear()
  assert.deepEqual(presented, [[true, true, false]])
  assert.deepEqual(f.operations, [])
  f.host.close(); f.host.finishDismissal()
  f.host.request = f.request(); f.setCached({ ...snapshot, needsRefresh: true })
  let resolve
  f.replies.push(new Promise(r => { resolve = r }))
  f.host.requestChanged()
  assert.deepEqual(presented.at(-1), [true, true, true])
  resolve(false); await settled()
  assert.equal(f.host.checking, false)
  assert.equal(f.host.ready, true)
  assert.equal(f.host.authenticated, false)
})
test('changed clearance on current successful document retries once without a manual tap', async () => {
  const f=sheetFixture();f.setCookies('cf_clearance=new');f.sheet.pageEnded({url:f.initialUrl});
  f.sheet.pageEnded({url:f.initialUrl});await settled()
  assert.equal(f.granted.length,1);assert.equal(f.completed.length,1)
  assert.equal(f.granted[0][2],f.initialUrl);assert.equal(JSON.stringify(f.events).includes('cf_clearance'),false)
})
test('manual login does not auto-close when clearance changes; its completion control still works', async () => {
  const f=sheetFixture();f.sheet.autoRetryOnClearance=false;f.setCookies('cf_clearance=new');
  f.sheet.pageEnded({url:f.initialUrl});await settled();assert.equal(f.granted.length,0)
  await f.sheet.completeSourceSession();assert.equal(f.completed.length,1)
})
test('main document HTTP/transport error blocks auto candidate, while a subresource error does not', async () => {
  for (const isMain of [true,false]) {
    const f=sheetFixture();f.setCookies('cf_clearance=new');
    f.sheet.mainPageFailed({isMainFrame:()=>isMain,getRequestUrl:()=>f.initialUrl})
    f.sheet.pageEnded({url:f.initialUrl});await settled();assert.equal(f.granted.length,isMain?0:1)
  }
})
test('off-origin and stale navigation completion cannot auto-complete current source', async () => {
  for (const stale of [true,false]) {
    const f=sheetFixture();f.setCookies('cf_clearance=new')
    f.sheet.pageBegan({url:stale?'https://test.invalid/new':'https://other.invalid/'})
    f.sheet.pageEnded({url:stale?f.initialUrl:'https://other.invalid/'})
    await settled();assert.equal(f.granted.length,0)
  }
})
test('unknown cookie baseline never becomes an automatic success signal', async () => {
  const f=sheetFixture();f.sheet.clearanceBaseline=undefined;f.failRead();f.sheet.loadInitialPage();
  f.sheet.pageBegan({url:f.initialUrl});f.sheet.pageEnded({url:f.initialUrl});await settled()
  assert.equal(f.granted.length,0);await f.sheet.completeSourceSession();assert.equal(f.completed.length,1)
})
for (const action of ['close','aboutToDisappear','navigation','replacement']) test(`pending cookie flush cannot complete after ${action}`, async () => {
  const f=sheetFixture(), release=f.delaySave();f.setCookies('cf_clearance=new');f.sheet.pageEnded({url:f.initialUrl})
  if (action==='navigation') f.sheet.pageBegan({url:'https://test.invalid/new'})
  else if (action==='replacement') {
    f.sheet.params={url:f.initialUrl,sourceSession:{sourceId:'test',sessionId:'attempt2'}}
    f.sheet.sessionChanged()
  } else f.sheet[action]()
  release();await settled();assert.equal(f.granted.length,0);assert.equal(f.completed.length,0)
})

test('authentication recovery may open Web but cannot auto-return on a challenge cookie before login', async () => {
  const f = fixture();f.replies.push(new SourceRuntimeError({ok:false,error:{code:'auth_required',status:401}}))
  await f.model.runSearch(f.source,'one');assert.ok(f.model.searchWebChallenge)
  assert.equal(f.model.searchWebChallenge.allowClearanceRetry,false)
  f.replies.push(challenge());await f.model.runSearch(f.source,'one')
  assert.equal(f.model.searchWebChallenge.allowClearanceRetry,true)
})

test('verification console keeps only a standard challenge code and never page text or secrets', () => {
  const f=sheetFixture();f.events.length=0
  const messages=['password=secret 123456', '[Cloudflare Turnstile] Error: 600010. token=secret',
    '[Cloudflare Turnstile] Error: 1234567 token=secret', 'normal page output']
  for (const message of messages) assert.equal(f.sheet.consoleMessage({message:{getMessage:()=>message}}), false)
  assert.deepEqual(f.events,[['source_web_session','challenge_console','code=600010']])
  f.sheet.active=false
  f.sheet.consoleMessage({message:{getMessage:()=> '[Cloudflare Turnstile] Error: 110600.'}})
  assert.equal(f.events.length,1)
})
// #256 removes host-specific classifications (4ca658dcd), including from diagnostics.
test('verification resource diagnostics keep numeric stage and frame scope without identifying a host or URL', () => {
  const f=sheetFixture();f.events.length=0
  const sub={isMainFrame:()=>false,getRequestUrl:()=> 'https://challenges.cloudflare.com/private?token=secret'}
  f.sheet.resourceFailed(sub,'transport',-105)
  assert.equal(f.sheet.pageFailed,false)
  assert.deepEqual(f.events,[['source_web_session','resource_failed','revision=1 kind=transport code=-105 mainFrame=false matchingDocument=false']])
  f.sheet.resourceFailed({ ...sub, getRequestUrl: () => 'https://other.invalid/private?token=secret' },'transport',-105)
  assert.deepEqual(f.events[1],f.events[0])
  assert.equal(JSON.stringify(f.events).includes('secret'),false)
  f.sheet.resourceFailed({isMainFrame:()=>true,getRequestUrl:()=>f.initialUrl},'http',403)
  assert.equal(f.sheet.pageFailed,true)
})

test('clearance diagnostics distinguish missing, empty and duplicate cookies without disclosing values', async () => {
  for (const [cookies, expected] of [['sid=secret', 'missing'], ['cf_clearance=', 'empty'],
    ['cf_clearance=secret', 'present'], ['cf_clearance=secret; cf_clearance=other', 'ambiguous'],
    ['not_cf_clearance=secret', 'missing']]) {
    assert.equal(sourceClearanceCookieState(cookies), expected)
    const f=sheetFixture();f.events.length=0;f.setCookies(cookies);f.sheet.pageEnded({url:f.initialUrl});await settled()
    const context=f.events.find(event=>event[1]==='cookie_context')
    assert.ok(context[2].includes('requestClearance='+expected))
    assert.ok(context[2].includes('currentClearance='+expected))
    assert.equal(JSON.stringify(f.events).includes('secret'),false)
    assert.equal(f.granted.length,expected==='present'?1:0)
  }
})
test('document revisions distinguish a stale main-frame error from the current document without logging paths', () => {
  const f=sheetFixture();f.events.length=0
  f.sheet.pageBegan({url:'https://test.invalid/current?token=secret'})
  f.sheet.resourceFailed({isMainFrame:()=>true,getRequestUrl:()=>f.initialUrl},'http',403)
  assert.equal(f.sheet.pageFailed,false)
  assert.ok(f.events.some(event=>event[1]==='document_begin' && event[2].includes('revision=2')))
  assert.ok(f.events.some(event=>event[1]==='resource_failed' && event[2].includes('matchingDocument=false')))
  f.sheet.resourceFailed({isMainFrame:()=>true,getRequestUrl:()=>f.sheet.pageUrl},'http',403)
  assert.equal(f.sheet.pageFailed,true)
  assert.ok(f.events.at(-1)[2].includes('matchingDocument=true'))
  assert.equal(JSON.stringify(f.events).includes('secret'),false)
})

test('a main HTTP error arriving before pageBegin cannot be cleared into an automatic completion', async () => {
  const f=sheetFixture();f.setCookies('cf_clearance=new')
  f.sheet.mainPageFailed({isMainFrame:()=>true,getRequestUrl:()=>f.initialUrl})
  f.sheet.pageBegan({url:f.initialUrl});f.sheet.pageEnded({url:f.initialUrl});await settled()
  assert.equal(f.sheet.pageFailed,true);assert.equal(f.completed.length,0);assert.equal(f.sheet.autoRetryStarted,false)
  assert.equal(f.sheet.navigationRequested({data:{isMainFrame:()=>false,getRequestUrl:()=> 'https://other.invalid/frame'}}),false)
  assert.equal(f.sheet.pageFailed,true)
  assert.equal(f.sheet.navigationRequested({data:{isMainFrame:()=>true,getRequestUrl:()=>f.initialUrl}}),false)
  f.sheet.pageBegan({url:f.initialUrl});f.sheet.pageEnded({url:f.initialUrl});await settled()
  assert.equal(f.sheet.pageFailed,false);assert.equal(f.completed.length,1)
})
test('an initial main HTTP error before any pageBegin remains failed until a real new main request', async () => {
  const f=sheetFixture();f.sheet.pageUrl='';f.sheet.pageRevision=0;f.sheet.pageFailed=false;f.setCookies('cf_clearance=new')
  f.sheet.navigationRequested({data:{isMainFrame:()=>true,getRequestUrl:()=>f.initialUrl}})
  f.sheet.resourceFailed({isMainFrame:()=>true,getRequestUrl:()=>f.initialUrl},'http',403)
  f.sheet.pageBegan({url:f.initialUrl});f.sheet.pageEnded({url:f.initialUrl});await settled()
  assert.equal(f.sheet.pageFailed,true);assert.equal(f.granted.length,0)
})

function opaqueChallengeRecovered(f) {
  f.sheet.clearanceBaseline='site_token=old';f.setCookies('site_token=new')
  f.sheet.resourceFailed({isMainFrame:()=>true,getRequestUrl:()=>f.initialUrl},'http',403)
  f.sheet.navigationRequested({data:{isMainFrame:()=>true,getRequestUrl:()=>f.initialUrl}})
  f.sheet.pageBegan({url:f.initialUrl});f.sheet.pageEnded({url:f.initialUrl})
}
test('a non-CF challenge keeps Web visible until the original native read actually passes',async()=>{
  const f=sheetFixture();let resolve;f.setProbe(new Promise(r=>resolve=r));opaqueChallengeRecovered(f)
  await settled();assert.equal(f.probes.length,1);assert.equal(f.completed.length,0);assert.equal(f.granted.length,0)
  resolve(true);await settled();assert.equal(f.granted.length,1);assert.equal(f.completed.length,1)
})
test('failed non-CF native verification leaves the manual control usable and never automatically loops',async()=>{
  const f=sheetFixture();opaqueChallengeRecovered(f);await settled()
  assert.equal(f.completed.length,0);assert.equal(f.granted.length,0);assert.equal(f.probes.length,1)
  f.sheet.pageEnded({url:f.initialUrl});await settled();assert.equal(f.probes.length,1)
  await f.sheet.completeSourceSession();assert.equal(f.completed.length,1)
})
test('an arbitrary cookie change without a current original native challenge cannot trigger a probe',async()=>{
  const f=sheetFixture();f.sheet.canProbeOriginal=()=>false;f.sheet.clearanceBaseline='site_token=old';f.setCookies('site_token=new')
  f.sheet.pageEnded({url:f.initialUrl});await settled();assert.equal(f.probes.length,0);assert.equal(f.completed.length,0)
})
for(const action of ['close','aboutToDisappear','navigation'])test('an in-flight non-CF probe cannot finish after '+action,async()=>{
  const f=sheetFixture();let resolve;f.setProbe(new Promise(r=>resolve=r));opaqueChallengeRecovered(f);await settled()
  if(action==='navigation')f.sheet.navigationRequested({data:{isMainFrame:()=>true,getRequestUrl:()=>f.initialUrl}})
  else f.sheet[action]()
  resolve(true);await settled();assert.equal(f.granted.length,0);assert.equal(f.completed.length,0)
})

test('a native probe requires the original claimed receipt and current route/query/settings',async()=>{
  const f=fixture();f.replies.push(challenge());await f.model.runSearch(f.source,'one')
  const {id}=f.model.searchWebChallenge
  assert.equal(f.model.canRetryWebChallenge('search',id,true),false)
  f.model.claimWebChallenge('search',id,true)
  assert.equal(f.model.canRetryWebChallenge('search',id,true),true)
  assert.equal(f.model.canRetryWebChallenge('search',id,false),false)
  f.changeSettings();assert.equal(f.model.canRetryWebChallenge('search',id,true),false)
})
test('a stale original receipt cannot start or complete the pending native verification',async()=>{
  const f=sheetFixture();f.sheet.canProbeOriginal=()=>false;opaqueChallengeRecovered(f);await settled()
  assert.equal(f.probes.length,0);assert.equal(f.granted.length,0)
  const g=sheetFixture();let resolve;g.setProbe(new Promise(r=>resolve=r));opaqueChallengeRecovered(g);await settled()
  g.sheet.canProbeOriginal=()=>false;resolve(true);await settled()
  assert.equal(g.granted.length,0);assert.equal(g.completed.length,0)
})

test('an already-working non-CF Web document validates the claimed native read without a Web403 or cookie change',async()=>{
  const f=sheetFixture();f.sheet.clearanceBaseline='site_token=unchanged';f.setCookies('site_token=unchanged')
  let resolve;f.setProbe(new Promise(r=>resolve=r));f.sheet.pageEnded({url:f.initialUrl});await settled()
  assert.equal(f.probes.length,1);assert.equal(f.granted.length,0);assert.equal(f.completed.length,0)
  resolve(true);await settled();assert.equal(f.granted.length,1);assert.equal(f.completed.length,1)
})
test('a normal non-CF document alone never grants access when its original native read still fails',async()=>{
  const f=sheetFixture();f.sheet.clearanceBaseline='site_token=unchanged';f.setCookies('site_token=unchanged')
  f.sheet.pageEnded({url:f.initialUrl});await settled()
  assert.equal(f.probes.length,1);assert.equal(f.granted.length,0);assert.equal(f.completed.length,0)
  f.sheet.pageEnded({url:f.initialUrl});await settled();assert.equal(f.probes.length,1)
})

// Native197599–605: CF completes, site redirects /searchelxt1e1.aspx to its
// broken /search.aspx, while manual completion recovers the original GET200.
function failedSearchLanding(f, url='https://test.invalid/search', kind='http', code=404) {
  f.sheet.navigationRequested({data:{isMainFrame:()=>true,getRequestUrl:()=>url}})
  f.sheet.resourceFailed({isMainFrame:()=>true,getRequestUrl:()=>url},kind,code)
  f.sheet.pageBegan({url});f.sheet.pageEnded({url})
  return url
}
test('a404 landing with clearance only grants after the exact original native probe passes, once',async()=>{
  const f=sheetFixture();let resolve;f.setProbe(new Promise(r=>resolve=r))
  const landing=failedSearchLanding(f);await settled()
  assert.equal(f.sheet.pageFailed,true);assert.equal(f.probes.length,1)
  assert.equal(f.probes[0][2],landing);assert.equal(f.granted.length,0)
  f.sheet.pageEnded({url:landing});await settled();assert.equal(f.probes.length,1)
  resolve(true);await settled();assert.equal(f.granted.length,1);assert.equal(f.completed.length,1)
})
test('failed landing cannot widen native probe eligibility or automatically loop after refusal',async()=>{
  for(const [url,kind,code,cookies] of [
    ['https://test.invalid/catalog','http',404,'cf_clearance=old'],
    ['https://other.invalid/search','http',404,'cf_clearance=old'],
    ['https://test.invalid/search','http',500,'cf_clearance=old'],
    ['https://test.invalid/search','transport',404,'cf_clearance=old'],
    ['https://test.invalid/search','http',404,'sid=only'],
  ]) {
    const f=sheetFixture();f.setCookies(cookies);failedSearchLanding(f,url,kind,code);await settled()
    assert.equal(f.probes.length,0);assert.equal(f.granted.length,0)
  }
  const f=sheetFixture();const landing=failedSearchLanding(f);await settled()
  assert.equal(f.probes.length,1);assert.equal(f.granted.length,0)
  f.sheet.pageEnded({url:landing});await settled();assert.equal(f.probes.length,1)
  await f.sheet.completeSourceSession();assert.equal(f.completed.length,1)
})


test('same-query refresh failure retains loaded rows and retries page one through the existing footer', async () => {
  const f=fixture();f.replies.push({manga:[{id:'p1'}],hasNextPage:true,nextCursor:'cursor2'},
    {manga:[{id:'p2'}],hasNextPage:true,nextCursor:'cursor3'})
  await f.model.runSearch(f.source,'one');await f.model.loadMoreSearch()
  const rows=f.model.searchResults
  let reject;f.replies.push(new Promise((_resolve,r)=>{reject=r}))
  const refresh=f.model.runSearch(f.source,' one ')
  const pending={rows:f.model.searchResults,page:f.model.searchPage,cursor:f.model.searchNextCursor}
  reject(challenge());await refresh
  assert.equal(f.model.searchResults,rows,'a failed refresh preserves previously loaded rows')
  assert.equal(pending.rows,rows,'retain the exact displayed row array while pending')
  assert.equal(pending.page,2);assert.equal(pending.cursor,'cursor3')
  assert.equal(f.model.searchPage,2)
  assert.equal(f.model.searchNextCursor,'cursor3');assert.equal(f.model.hasMoreSearch,false)
  f.replies.push({manga:[{id:'fresh1'}],hasNextPage:true,nextCursor:'fresh2'})
  await f.model.retrySearchPage()
  assert.deepEqual(f.calls.map(x=>x.page),[1,2,1,1],'footer retries failed refresh, never appends page three')
  assert.deepEqual(f.model.searchResults,[{id:'fresh1'}]);assert.equal(f.model.searchPage,1)
  assert.equal(f.model.searchNextCursor,'fresh2')
})

for(const [name,change] of [
  ['query',f=>{f.query='different'}],['source',f=>{f.source={...f.source,sourceId:'other'}}],
  ['package version',f=>{f.source={...f.source,version:'2'}}],['entry',f=>f.replaceEntry()],
  ['settings',f=>f.changeSettings()],['filters',f=>{f.model.searchFilterValues={region:'new'}}],
])test('first-page failure does not inherit rows from a different '+name,async()=>{
  const f=fixture();f.query='one';f.replies.push({manga:[{id:'old'}],hasNextPage:false})
  await f.model.runSearch(f.source,'one');change(f);f.replies.push(challenge())
  await f.model.runSearch(f.source,f.query);assert.deepEqual(f.model.searchResults,[])
})

test('successful same-query empty refresh replaces old rows and clearSearch invalidates retention',async()=>{
  const f=fixture();f.replies.push({manga:[{id:'old'}],hasNextPage:false},{manga:[],hasNextPage:false})
  await f.model.runSearch(f.source,'one');await f.model.runSearch(f.source,'one')
  assert.deepEqual(f.model.searchResults,[]);assert.equal(f.model.searchErrorMessage,'')
  f.replies.push({manga:[{id:'again'}],hasNextPage:false});await f.model.runSearch(f.source,'one')
  f.model.clearSearch(f.source);f.replies.push(challenge());await f.model.runSearch(f.source,'one')
  assert.deepEqual(f.model.searchResults,[])
})

// Exercise the real global-search service and page owners together; no UI-tree
// or source spelling assertions stand in for receipt/retry ordering.
const crossAst = ts.createSourceFile('cross.ts', read('model/CrossSearchService'), ts.ScriptTarget.Latest, true)
const crossOwner = crossAst.statements.find(n => ts.isClassDeclaration(n) && n.name?.text === 'CrossSearchService')
const crossMethods = ['search','cancelPendingSearch','cancelWebChallenges','claimWebChallenge','canRetryWebChallenge',
  'cancelWebChallenge','releaseAuthentication','completeWebChallenge','sourceWebChallengeGuard','pendingSections','sourceMatchesFilter',
  'searchWasmSource','section','stateSection','errorSection','sourceSupportsSearch','selectedSourceSummaries']
const pageAst = ts.createSourceFile('page.ts', read('pages/SearchPage').replace('struct SearchPage', 'class SearchPage'), ts.ScriptTarget.Latest, true)
const pageOwner = pageAst.statements.find(n => ts.isClassDeclaration(n) && n.name?.text === 'SearchPage')
const pageMethods = ['synchronizeWebChallengeVisibility','authenticateSection','ownsRoute','runSearch','prepareSearchResults','hasMeaningfulSearchQuery','effectiveSourceFilter',
  'loadMatchMode','consumeChromeQuery','handleSearchSubmit','runImmediateQuery',
  'libraryQueryActive','invalidateWebChallenges','cancelCurrentWebSession','cancelPresentedWebChallenge',
  'handleWebChallenges','closeWebChallenge','completeWebChallenge','finishWebChallengeDismiss']
const classText = (owner, ast, names) => `export class Owner { ${names.map(name => owner.members.find(n => n.name?.text === name).getText(ast)).join('\n')} }`
function deferredSearchReply() {
  let resolve, reject
  const promise = new Promise((yes,no) => { resolve=yes; reject=no })
  return {promise,resolve,reject}
}
const untilSearch = async predicate => {
  for (let i=0;i<50&&!predicate();i++) await new Promise(resolve => setImmediate(resolve))
  assert.equal(predicate(),true,'expected production async checkpoint')
}
function crossWebFixture(ids) {
  const entries=new Map(ids.map(id=>[id,{enabled:true}])), revisions=new Map(ids.map(id=>[id,0]))
  const sources=ids.map(sourceId=>({sourceId,displayName:sourceId,enabled:true,version:'1',wasmByteCount:12,
    capabilities:['search'],webSessionOrigins:['https://source.invalid']}))
  const registry={lookup:id=>({entry:entries.get(id)}),listInstalledSearchSources:()=>sources}
  let guardSequence=0
  const exports={}
  new Function('exports','SourceWebChallengeGate','SourceRuntimeError','appSourceRuntimeRegistry','appSourceSettingsStore',
    'DiagnosticLogger','AppStrings','safeSearchDiagnostic','searchStateUserText','SOURCE_PAGE_SIZE','isCrossSearchQueryMeaningful',
    'newSourceRuntimeOperationGuardId','clearSourceRejectedRequest','selectSourceRejectedRequest',
    'parseLibrarySearchQuery','DEFAULT_SEARCH_MATCH_MODE','appSourceCatalogFilters','sourceCatalogRating',
    compile(classText(crossOwner,crossAst,crossMethods)))(exports,SourceWebChallengeGate,SourceRuntimeError,registry,
    {revisionForSource:id=>revisions.get(id)},
    {begin:()=>({finish(){},fail(){}}),info(){},error(){}},{get:key=>key},
    error=>({code:error.diagnostic?.code??'unknown',userText:error.userText??'failed'}),()=>'',20,q=>q.length>0,
    ()=>`search-${++guardSequence}`,()=>{},()=>{},moduleFrom('model/LibrarySearchQuery').parseLibrarySearchQuery, DEFAULT_SEARCH_MATCH_MODE,
    { showAdult: false },moduleFrom('model/SourceCatalogPresentation').sourceCatalogRating)
  const service=new exports.Owner(), replies=new Map(), calls=[]
  Object.assign(service,{pagedSearchRuns:[],webChallengeGates:new Map(),webChallengeHandles:new Map(),sortSearchResultItems:(_q,items)=>items,
    sourceViewModel:{searchSource:async(source,query,page,cursor,active,handle)=>{
      calls.push([source.sourceId,query,page,cursor,handle])
      const queue=replies.get(source.sourceId+'|'+query)
      assert.ok(queue?.length,'unexpected source replay')
      const reply=await queue.shift()
      if(!active()) throw new Error('search_cancelled')
      if(reply instanceof Error) throw reply
      return reply
    }}})
  const pageExports={}; let session=0
  new Function('exports','SourceAuthenticationRequest','isCrossSearchQueryMeaningful','safeSearchDiagnostic','DiagnosticLogger',
    'appSourceWebSessionStore','cancelSourceWebProbe','prepareSourceWebSession',
    'parseLibrarySearchQuery','appDeviceSync','appSourceCatalogFilters',
    compile(classText(pageOwner,pageAst,pageMethods).replace(/@Monitor\([^)]*\)/g, '')))(pageExports,SourceAuthenticationRequest,q=>q.length>0,()=>({userText:'failed',code:'failed'}),
    {error(){}},{cancel(){}},()=>{},(sourceId,title,requestHandle)=>({url:'https://source.invalid/',title,
      sourceSession:{sourceId,sessionId:String(++session),requestHandle}}),moduleFrom('model/LibrarySearchQuery').parseLibrarySearchQuery,
      {view:{connected:false,selected:[]}},{loaded:true,pinnedSourceIds:[],showAdult:false})
  const page=new pageExports.Owner()
  const routes = {}
  new Function('exports','Scroller',compile(read('state/SearchRouteChromeState').replace(/@ObservedV2|@Trace/g,'')))(routes,class {})
  const chrome = new routes.SearchRouteChromeState()
  chrome.setRouteVisibility(true)
  Object.assign(page,{service,routeEpoch:1,routeActive:true,chrome,searchSerial:0,sections:[],
    automaticallyOpenWebChallenge:true,
    sourceFilter:'source',matchMode:DEFAULT_SEARCH_MATCH_MODE,resultsQuery:'',resultsSourceFilter:'source',webChallengeEpoch:0,webChallengeRetrySerial:0,
    webChallengeRetryPending:false,webChallengeClosing:false,webChallengeShown:false,webChallengeParams:{url:'',title:''},
    recordHistory(){}, onMigrationShelfResults(){ return undefined }})
  return {page,service,calls,revisions,entries,sources,
    reply:(id,query,...values)=>replies.set(id+'|'+query,values),
    ready:id=>({manga:[{id,sourceId:id,title:id}],hasNextPage:false}),
    section:id=>page.sections.find(s=>s.id==='wasm:'+id)}
}

test('a prefilled query waits for the saved title mode before making its first provider request', async () => {
  const f = crossWebFixture(['one'])
  const preference = deferredSearchReply()
  Object.assign(f.page, { historyStore: { loadMatchMode: () => preference.promise },
    sourceFilterLoaded: true, matchModeLoaded: false, matchModeMutationEpoch: 0,
    handledQueryChangeSeq: 0, handledQuerySubmitSeq: 0 })
  Object.assign(f.page.chrome, { query: 'One', queryChangeSeq: 0, querySubmitSeq: 1 })
  f.reply('one', 'One', f.ready('one'))
  f.page.loadMatchMode()
  f.page.consumeChromeQuery()
  assert.equal(f.calls.length, 0)
  preference.resolve('exact')
  await untilSearch(() => f.section('one')?.state === 'ready')
  assert.deepEqual(f.calls.map(call => call[1]), ['One'])
  assert.equal(f.page.resultsMatchMode, 'exact')
})

test('global explicit login recovers only its source and canceled forms cannot replay', async () => {
  const f = crossWebFixture(['one', 'two'])
  f.sources[0].authentication = { kind: 'credentials' }
  f.reply('one', 'q', new SourceRuntimeError({ ok: false, error: { code: 'auth_required' } }), f.ready('one'))
  f.reply('two', 'q', f.ready('two'))
  await f.page.runSearch('q')
  assert.equal(f.page.webChallengeShown, false)
  const section = f.section('one'); assert.ok(section.authentication)
  f.page.authenticateSection(section); const old = f.page.authentication
  old.cancel(); f.page.authenticateSection(section)
  await old.complete(); assert.equal(f.calls.length, 2)
  await f.page.authentication.complete()
  assert.equal(f.section('one').state, 'ready'); assert.equal(f.section('two').state, 'ready')
  assert.deepEqual(f.calls.map(c => c[0]), ['one', 'two', 'one'])
})

test('system cover retains the same verification session until real navigation', async () => {
  const f = crossWebFixture(['one'])
  f.reply('one','q',challenge())
  await f.page.runSearch('q')
  const session = f.page.webChallengeParams.sourceSession
  assert.ok(session)
  for (const shown of [false, true, false]) {
    f.page.chrome.setRouteVisibility(shown, !shown)
    f.page.synchronizeWebChallengeVisibility()
    assert.equal(f.page.webChallengeShown, true)
    assert.equal(f.page.webChallengeParams.sourceSession, session)
  }
  f.page.chrome.setRouteVisibility(false)
  f.page.synchronizeWebChallengeVisibility()
  assert.equal(f.page.webChallengeShown, false)
  assert.equal(f.page.webChallengeReceipt, undefined)
})

test('global verification serializes sources, retains independent results and only replays the verified source', async () => {
  const f=crossWebFixture(['one','two','three','four'])
  const recovered=deferredSearchReply(), third=deferredSearchReply(), fourth=deferredSearchReply()
  f.reply('one','q',challenge(),recovered.promise);f.reply('two','q',f.ready('two'))
  f.reply('three','q',third.promise);f.reply('four','q',fourth.promise)
  const search=f.page.runSearch('q')
  await untilSearch(()=>f.page.webChallengeShown&&f.section('two')?.state==='ready')
  assert.equal(f.page.webChallengeParams.sourceSession.sourceId,'one')
  third.reject(challenge())
  await untilSearch(()=>f.section('three')?.webChallenge!==undefined)
  assert.equal(f.page.webChallengeParams.sourceSession.sourceId,'one','only one visible verification')
  const retry=f.page.completeWebChallenge()
  f.page.finishWebChallengeDismiss()
  assert.equal(f.page.webChallengeShown,false,'next source waits for original replay, not only dismissal')
  assert.equal(f.section('one').state,'running');assert.equal(f.section('two').state,'ready')
  recovered.resolve(f.ready('one'));await retry
  assert.equal(f.page.webChallengeParams.sourceSession.sourceId,'three')
  fourth.resolve(f.ready('four'));await search
  assert.equal(f.section('one').state,'ready','late initial aggregate must retain the recovered result')
  assert.equal(f.section('two').state,'ready');assert.equal(f.section('four').state,'ready')
  f.page.closeWebChallenge();f.page.finishWebChallengeDismiss()
  assert.equal(f.page.webChallengeShown,false,'cancelled source does not immediately reopen')
  assert.deepEqual(f.calls.map(c=>c[0]),['one','two','three','four','one'])
  assert.equal(f.calls[0][4],f.calls[4][4],'verification retry retains the original operation identity')
  assert.notEqual(f.calls[0][4],f.calls[2][4],'different sources retain different operation identities')
})

test('a replaced global query retires old claims, and generic403 or changed settings cannot trigger recovery', async () => {
  const f=crossWebFixture(['one','two']), oldSecond=deferredSearchReply()
  f.reply('one','old',challenge());f.reply('two','old',oldSecond.promise)
  const oldSearch=f.page.runSearch('old')
  await untilSearch(()=>f.page.webChallengeShown)
  const oldReceipt=f.section('one').webChallenge
  f.reply('one','new',challenge())
  f.reply('two','new',new SourceRuntimeError({ok:false,error:{code:'http_error',status:403}}))
  const newSearch=f.page.runSearch('new')
  f.page.finishWebChallengeDismiss();await newSearch
  const next=f.section('one').webChallenge
  assert.ok(next.id>oldReceipt.id)
  assert.equal(await f.service.completeWebChallenge(oldReceipt,true),false)
  assert.equal(f.section('two').webChallenge,undefined,'plain403 is not a challenge')
  assert.equal(f.service.canRetryWebChallenge(next,true),true)
  f.revisions.set('one',1)
  assert.equal(f.service.canRetryWebChallenge(next,true),false,'settings revision belongs to the original read')
  f.page.chrome.visible=false;f.page.invalidateWebChallenges()
  oldSecond.reject(challenge());await oldSearch
  assert.equal(f.page.webChallengeShown,false)
  assert.equal(f.section('one').webChallenge.id,next.id,'late old aggregate cannot replace new query')
  assert.equal(await f.service.completeWebChallenge(next,true),false)
  assert.equal(f.calls.length,4)
})

function readerRequestRecoveryFixture() {
  const tree = ts.createSourceFile('Index.ts', read('pages/Index').replace(/\bstruct /g, 'class '), ts.ScriptTarget.Latest, true)
  const owner = tree.statements.find(node => ts.isClassDeclaration(node) && node.name?.text === 'Index')
  const exports = {}, events = []
  class ReaderChallenge {
    constructor(params, current, resolve) {
      Object.assign(this, { params, current })
      this.completed = new Promise(complete => { this.resolve = value => { complete(value); resolve(value) } })
    }
    finish(value) { this.resolve(value) }
  }
  new Function('exports', 'SourceRuntimeError', 'newSourceRuntimeOperationGuardId', 'registerSourceRuntimeOperationGuard',
    'sourceRejectedRequestUrl', 'sourceWebOrigin', 'prepareSourceWebSession', 'ReaderSourceWebChallenge',
    'clearSourceRejectedRequest', compile(classText(owner, tree,
      ['readReaderPagesWithVerification', 'finishReaderWebChallenge'])))(exports, SourceRuntimeError, () => 'reader-guard',
    (guard, current) => { events.push(['registered', guard, current()]); return () => events.push(['released', guard]) },
    () => 'https://source.invalid/chapters', url => new URL(url).origin,
    (_id, _name, guard) => ({ sourceSession: { sourceId: 'source', requestHandle: guard } }), ReaderChallenge,
    (source, guard) => events.push(['cleared', source, guard]))
  const page = new exports.Owner()
  Object.assign(page, { readerWebChallenge: null, sourceRegistry: { lookup: () => ({ entry: {
    manifestName: 'Source', webSessionOrigins: ['https://source.invalid'],
  } }) } })
  return { page, events }
}

test('reader catalog exceptions and page failures share exact-request verification and one replay', async () => {
  for (const throws of [true, false]) {
    const { page, events } = readerRequestRecoveryFixture()
    const error = challenge(), calls = []
    const pending = page.readReaderPagesWithVerification('source', async guard => {
      calls.push(guard)
      if (calls.length === 1) {
        if (throws) throw error
        return { sourceFailure: error.diagnostic, pages: [] }
      }
      return { chapters: ['A', 'B', 'C'] }
    }, () => true)
    await new Promise(setImmediate)
    assert.equal(page.readerWebChallenge.params.sourceSession.requestHandle, 'reader-guard')
    page.finishReaderWebChallenge(page.readerWebChallenge, true)
    assert.deepEqual(await pending, { chapters: ['A', 'B', 'C'] })
    assert.deepEqual(calls, ['reader-guard', 'reader-guard'])
    assert.deepEqual(events.slice(-2), [['released', 'reader-guard'], ['cleared', 'source', 'reader-guard']])
  }
})

test('adjacent chapter warmup keeps an exact challenge silent until a foreground chapter request', async () => {
  const { page, events } = readerRequestRecoveryFixture()
  const failure = { sourceFailure: challenge().diagnostic, pages: [] }
  const notReady = await page.readReaderPagesWithVerification('source', async () => failure, () => true, false)
  assert.equal(notReady, failure)
  assert.equal(page.readerWebChallenge, null)
  assert.deepEqual(events.slice(-2), [['released', 'reader-guard'], ['cleared', 'source', 'reader-guard']])

  let attempts = 0
  const opening = page.readReaderPagesWithVerification('source', async () =>
    ++attempts === 1 ? failure : { pages: ['image'] }, () => true)
  await new Promise(setImmediate)
  assert.equal(page.readerWebChallenge.params.sourceSession.requestHandle, 'reader-guard')
  page.finishReaderWebChallenge(page.readerWebChallenge, true)
  assert.deepEqual(await opening, { pages: ['image'] })
})

test('canceled reader catalog verification keeps the failure and cannot replay after leaving', async () => {
  const { page } = readerRequestRecoveryFixture()
  const error = challenge(); let active = true, calls = 0
  const pending = page.readReaderPagesWithVerification('source', async () => { calls++; throw error }, () => active)
  const rejected = assert.rejects(pending, value => value === error)
  await new Promise(setImmediate)
  active = false
  page.finishReaderWebChallenge(page.readerWebChallenge, true)
  await rejected
  assert.equal(calls, 1)
})

test('concurrent reader catalog and adjacent-page challenges share one verification and replay each request once', async () => {
  const { page } = readerRequestRecoveryFixture()
  const calls = [0, 0]
  const request = index => page.readReaderPagesWithVerification('source', async () => {
    if (++calls[index] === 1) throw challenge()
    return index
  }, () => true)
  const first = request(0)
  await new Promise(setImmediate)
  const sheet = page.readerWebChallenge
  const second = request(1)
  await new Promise(setImmediate)
  assert.equal(page.readerWebChallenge, sheet)
  page.finishReaderWebChallenge(sheet, true)
  assert.deepEqual(await Promise.all([first, second]), [0, 1])
  assert.deepEqual(calls, [2, 2])
})
