// Execute the production worker matcher and lazy row updates; no source-shape assertions.
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')
const { createHash } = require('node:crypto')
const { createRdbPort } = require('./user_data_rdb_fixture.cjs')
const ts = require(process.env.KOMA_TYPESCRIPT_PATH ||
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const root = path.resolve(__dirname, '../entry/src/main/ets/model')
const modules = new Map()
const historyRdb = createRdbPort()
let appPreferredLanguage = 'zh-CN'
let reusedSearchRevisions = 0
function load(name) {
  if (modules.has(name)) return modules.get(name)
  const exports = {}
  const source = fs.readFileSync(path.join(root, name + '.ets'), 'utf8').replace(/^@Concurrent\s*$/gm, '')
  const code = ts.transpileModule(source, { compilerOptions: {
    module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020,
  } }).outputText
  vm.runInNewContext(code, { exports, ObservedV2: value => value, Trace() {}, require: dependency => {
    if (dependency === '@kit.ArkTS') return {
      taskpool: { execute: async (worker, ...args) => worker(...args) },
      util: { TextEncoder: class { encodeInto(text) { return Buffer.from(text) } } },
    }
    if (dependency === '@kit.PerformanceAnalysisKit') return { hiTraceMeter: {
      HiTraceOutputLevel: { COMMERCIAL: 0 }, startSyncTrace() {}, finishSyncTrace() {},
      traceByValue(name, value) { if (name === 'KomaDeviceSyncSearchRevisionReused') reusedSearchRevisions += value },
    } }
    if (dependency === '@kit.LocalizationKit') return {
      i18n: { System: { getSystemLocaleInstance: () => new Intl.Locale('zh-CN'), getAppPreferredLanguage: () => appPreferredLanguage } },
      intl: { Collator: Intl.Collator },
    }
    if (dependency === '@kit.ArkData') return {
      preferences: { getPreferences: async () => prefs },
      relationalStore: historyRdb.relationalStore,
    }
    if (dependency === '../deviceSync/DeviceSyncSignals') return { signalDeviceSyncChange() {}, signalDeviceSyncSearchRemoved() {} }
    if (dependency === '@kit.CryptoArchitectureKit') return {
      cryptoFramework: { createMd: () => {
        const hash = createHash('sha256')
        return { updateSync: ({ data }) => hash.update(data), digestSync: () => ({ data: hash.digest() }) }
      } },
    }
    return load(path.posix.normalize(path.posix.join(path.posix.dirname(name), dependency)))
  } })
  modules.set(name, exports)
  return exports
}
const plain = value => JSON.parse(JSON.stringify(value))
const { searchLocalLibraryTask } = load('LocalLibrarySearchTask')
const docs = [
  { id: 'new', title: 'Alpha', sortTitle: 'alpha', createdAt: 2, author: 'Alice',
    chapterCount: 1, pageCount: 4, chapterTitles: ['Opening'] },
  { id: 'chapter', title: 'Beta', sortTitle: 'beta', createdAt: 1,
    chapterCount: 1, pageCount: 8, chapterTitles: ['第42话 奇门'] },
  { id: 'old', title: 'Alpha', sortTitle: 'alpha', createdAt: 1,
    chapterCount: 2, pageCount: 6, chapterTitles: ['First', 'Second'] },
]
const find = query => plain(searchLocalLibraryTask(plain(docs), query, '%s chapters / %s pages'))
// Only generated counts may compact or wrap. An author or chapter title
// that happens to contain the same separator must keep its own typography.
assert.deepEqual(find('alpha'), [
  { comicId: 'old', subtitle: '2 chapters / 6 pages', countSubtitle: true },
  { comicId: 'new', subtitle: 'Alice' },
])
const pendingBook = { ...docs[2], chapterCount: 128, pageCount: 0, pagesPending: true }
assert.deepEqual(plain(searchLocalLibraryTask([pendingBook], 'alpha', '%s 章 / %s 页',
  undefined, undefined, '%s 章 · 页数待定')), [
  { comicId: 'old', subtitle: '128 章 · 页数待定', countSubtitle: true },
])
assert.deepEqual(find('奇门'), [{ comicId: 'chapter', subtitle: '第42话 奇门' }])
assert.deepEqual(find('alice'), [{ comicId: 'new', subtitle: 'Alice' }])
assert.deepEqual(find('not present'), [])

const books = [
  { ...docs[0], sourceKey: 'source:a', sourceNames: ['漫画160'], tags: ['热血', '校园'], notes: '补番', unreadCount: 1 },
  { ...docs[1], sourceKey: 'source:b', sourceNames: ['另一源'], tags: ['恐怖'], unreadCount: 0 },
  { ...docs[2], sourceKey: 'source:a', sourceNames: ['漫画160'], tags: ['热血', '恐怖'], unreadCount: 2 },
]
const queryBooks = (query, source, mode) => plain(searchLocalLibraryTask(plain(books), query, '%s / %s', source, mode)).map(x => x.comicId)
assert.deepEqual(queryBooks('', { key: 'source:a', name: '卸载后仍保留的来源名' }), ['old', 'new'])
assert.deepEqual(queryBooks('alpha', { key: 'source:b', name: '另一源' }), [])
assert.deepEqual(queryBooks('source:"漫画160" author:Alice'), ['new'])
assert.deepEqual(queryBooks('src:"漫画160" tag:热血 -genre:恐怖'), ['new'])
assert.deepEqual(queryBooks('notes:补番 unread>0'), ['new'])
assert.deepEqual(queryBooks('(title:Alpha || author:nobody) && -tag:恐怖'), ['new'])
assert.deepEqual(queryBooks('tag:恐怖 || title:Alpha author:Alice'), ['old', 'new', 'chapter'])
assert.deepEqual(queryBooks('unread=0'), ['chapter'])
assert.deepEqual(queryBooks('total>=2 read=0'), ['old'])
assert.deepEqual(queryBooks('title:Alpha || title:Beta', undefined, 'exact'), ['old', 'new', 'chapter'])
assert.deepEqual(queryBooks('author:Alice || -title:Alpha', undefined, 'strict'), ['new', 'chapter'])
const { searchTitleMatcher, DEFAULT_SEARCH_MATCH_MODE } = load('SearchMatchMode')
assert.equal(searchTitleMatcher('exact', '海贼　王')('海贼、王'), true)
const { onlineWorkMatchScore } = load('SourceWorkOnlineComparison')
assert.equal(onlineWorkMatchScore('Example Series (Main Story)', 'Example Series (Side Story)'), 0)
assert.equal(onlineWorkMatchScore('Example Series Vol. 1', 'Example Series Ch. 1'), 0)
assert.equal(onlineWorkMatchScore('Example Series 1', 'Example Series 2'), 0)
assert.equal(onlineWorkMatchScore('Example Series', 'Example-Series'), 1)
const { parseLibrarySearchQuery } = load('LibrarySearchQuery')
assert.equal(parseLibrarySearchQuery('one-piece').libraryOnly, false)
assert.equal(parseLibrarySearchQuery('https://example.test').libraryOnly, false)
assert.equal(parseLibrarySearchQuery('source:漫画160').libraryOnly, true)

const { SearchResultRowSource } = load('SearchResultRowSource')
const source = new SearchResultRowSource(), visible = []
source.registerDataChangeListener({
  onDataAdd: index => visible.splice(index, 0, source.getData(index).key),
  onDataDelete: index => visible.splice(index, 1),
  onDataChange: index => { visible[index] = source.getData(index).key },
})
const section = (id, state, items = [], diagnosticCode = '') => ({ id, state, items, diagnosticCode })
const a = section('a', 'running'), absent = section('private', 'unsupported', [], 'not_configured')
const unknown = section('checking-private', 'running', [], 'configuration_loading')
source.update([a, absent, unknown], false)
assert.deepEqual(visible, ['a:status'])
const ready = section('a', 'ready', [{ id: 'one' }, { id: 'two' }])
const empty = section('b', 'empty')
source.update([ready, empty], false)
assert.deepEqual(visible, ['a:header', 'a:results', 'b:status'])
const statusRow = source.getData(2)
const retained = source.getData(1)
assert.deepEqual(retained.section.items.map(item => item.id), ['one', 'two'])
source.update([ready, section('b', 'failed')], false)
assert.equal(source.getData(1), retained)
assert.equal(source.getData(2), statusRow)
assert.equal(statusRow.section.state, 'failed')
source.update([ready, empty], true)
assert.deepEqual(visible, ['a:header', 'a:results'])
source.update([{ ...empty, hasMore: true }], true)
assert.deepEqual(visible, ['b:header'])
source.update([section('local', 'failed'), section('remote', 'timeout'), empty], true)
assert.deepEqual(visible, ['local:status', 'remote:status'])
source.update([empty, ready], false)
assert.deepEqual(visible, ['b:status', 'a:header', 'a:results'])
source.update([], false)
assert.deepEqual(visible, [])
source.update([section('webdav', 'failed', [{ id: 'matched' }])], true)
assert.deepEqual(visible, ['webdav:header', 'webdav:results', 'webdav:status'])
assert.equal(source.getData(1).section.items[0].id, 'matched')
console.log('PASS: local matching, source identity, field/boolean predicates, stable order and existing result controls')

const persisted = new Map()
const prefs = {
  has: async key => persisted.has(key),
  get: async (key, fallback) => persisted.get(key) ?? fallback,
  put: async (key, value) => { persisted.set(key, value) },
  flush: async () => {},
  delete: async key => persisted.delete(key),
}
async function historyScope() {
  const { SearchHistoryStore, SEARCH_HISTORY_QUERIES_KEY, SEARCH_SOURCE_FILTER_KEY, recentSearchHistoryEntries,
    parseStoredSearchHistory } =
    load('SearchHistoryStore')
  const { prepareDatabaseSearchEdit, projectDatabaseSearchSnapshot, verifyDatabaseSearchRevision } =
    load('../deviceSync/DeviceSyncSearchSnapshot')
  persisted.set(SEARCH_HISTORY_QUERIES_KEY, JSON.stringify([{ query: 'legacy', updatedAt: 1 }]))
  persisted.set(SEARCH_SOURCE_FILTER_KEY, 'private')
  const context = { filesDir: '/fixture/library-search' }
  await load('UserDataDatabase').openUserDataDatabase(context)
  const store = new SearchHistoryStore(context)
  historyRdb.failNextCommit('fixture save failure')
  await assert.rejects(store.load(), /fixture save failure/)
  assert.deepEqual(plain(await store.load()), [{ query: 'legacy', updatedAt: 1 }])
  await store.record('', { sourceFilter: 'local', librarySource: { key: 'source:a', name: '漫画160' } })
  await store.record('', { sourceFilter: 'local', librarySource: { key: 'source:b', name: '另一源' } })
  await store.record('alpha', { sourceFilter: 'local', librarySource: { key: 'source:a', name: '漫画160' } })
  await store.record('alpha', { sourceFilter: 'local', librarySource: { key: 'source:b', name: '另一源' } })
  await store.record('token=local-only')
  const fresh = new SearchHistoryStore({ filesDir: '/fixture/library-search' })
  const entries = plain(await fresh.load())
  assert.equal(entries.length, 6)
  assert.deepEqual(entries.filter(e => e.query === '').map(e => e.librarySource.key).sort(), ['source:a', 'source:b'])
  assert.equal(entries.filter(e => e.query === 'alpha').length, 2)
  const database = await load('UserDataDatabase').openUserDataDatabase(context)
  const shared = database.querySqlSync('SELECT entry_key, query FROM search_history ORDER BY entry_key')
  try {
    const terms = []
    while (shared.goToNextRow()) terms.push([shared.getString(0), shared.getString(1)])
    assert.deepEqual(terms, [['alpha', 'alpha'], ['legacy', 'legacy']])
  } finally { shared.close() }
  assert.equal(await fresh.loadSourceFilter(), 'private')
  await fresh.saveSourceFilter('pinned')
  assert.equal(await new SearchHistoryStore(context).loadSourceFilter(), 'pinned')
  // Named shelf shortcuts stay independent. Keyword chips now share their shelf range.
  const removed = entries.find(e => e.query === '' && e.librarySource?.key === 'source:b')
  await fresh.remove(removed.query, removed)
  assert.deepEqual(plain((await fresh.load()).filter(e => e.query === '').map(e => e.librarySource.key)), ['source:a'])
  const { snapshot: beforeFailure, hint } = plain(await fresh.captureDeviceSyncSnapshot(projectDatabaseSearchSnapshot))
  const originalSnapshot = parseStoredSearchHistory(JSON.stringify(await fresh.load()))
  assert.equal(beforeFailure.revision, createHash('sha256').update(JSON.stringify(originalSnapshot)).digest('hex'))
  assert.deepEqual(beforeFailure.values.map(row => JSON.parse(row.key)[1]).sort(), ['alpha', 'legacy'])
  historyRdb.failNextCommit('fixture save failure')
  await assert.rejects(fresh.record('failed', { sourceFilter: 'local' }))
  assert.deepEqual(plain((await fresh.captureDeviceSyncSnapshot(projectDatabaseSearchSnapshot)).snapshot), beforeFailure)
  assert.equal(await fresh.captureDeviceSyncSnapshot(verifyDatabaseSearchRevision), beforeFailure.revision)
  assert.equal(await fresh.captureDeviceSyncSnapshot(verifyDatabaseSearchRevision, hint), beforeFailure.revision)
  assert.equal(reusedSearchRevisions, 1)
  appPreferredLanguage = 'ja-JP'
  assert.equal(await fresh.captureDeviceSyncSnapshot(verifyDatabaseSearchRevision, hint), beforeFailure.revision)
  assert.equal(reusedSearchRevisions, 1)
  appPreferredLanguage = 'zh-CN'
  await fresh.record('token=another-local-only')
  assert.notEqual(await fresh.captureDeviceSyncSnapshot(verifyDatabaseSearchRevision, hint), beforeFailure.revision)
  assert.equal(reusedSearchRevisions, 1)
  assert.deepEqual(plain((await fresh.captureDeviceSyncSnapshot(projectDatabaseSearchSnapshot)).snapshot.values), beforeFailure.values)
  await fresh.clear()
  assert.deepEqual(plain(await store.load()), [])
  const { snapshot: cleared } = await store.captureDeviceSyncSnapshot(projectDatabaseSearchSnapshot)
  assert.deepEqual(plain(cleared.values), [])
  assert.equal(cleared.revision, createHash('sha256').update('[]').digest('hex'))
  assert.equal(persisted.get(SEARCH_HISTORY_QUERIES_KEY), JSON.stringify([{ query: 'legacy', updatedAt: 1 }]))
  for (let index = 0; index < 22; index += 1) {
    await database.execute('INSERT INTO search_history (entry_key, query, updated_at) VALUES (?, ?, ?)',
      [`term ${index}`, `term ${index}`, index + 1])
  }
  // A search-history page size must never trim the persisted collection.
  await fresh.record('new term')
  assert.equal((await fresh.load()).length, 23)
  assert.equal((await fresh.remove('term 21')).length, 22)
  const afterRemove = database.querySqlSync('SELECT entry_key FROM search_history ORDER BY updated_at')
  try {
    const remaining = []
    while (afterRemove.goToNextRow()) remaining.push(afterRemove.getString(0))
    assert.deepEqual(remaining, Array.from({ length: 21 }, (_, index) => `term ${index}`).concat('new term'))
  } finally { afterRemove.close() }
  await fresh.record('A  Recent Title', { sourceFilter: 'all' })
  await fresh.record('a recent title', { sourceFilter: 'pinned' })
  await fresh.record('a recent title', { sourceFilter: 'local', librarySource: { key: 'source:a', name: '漫画160' } })
  await fresh.record('A Recent Title', { sourceFilter: 'local' })
  await fresh.record('A Recent Title', { sourceFilter: 'private' })
  await fresh.record('Only on the shelf', { sourceFilter: 'local' })
  await fresh.record('Only in private libraries', { sourceFilter: 'private' })
  await fresh.record('title:legacy shelf query')
  const recent = new SearchHistoryStore(context)
  const stored = await recent.load()
  const inRange = (scope, entries = stored) => recentSearchHistoryEntries(entries, scope)
  const isSharedTitle = e => e.query.toLowerCase() === 'a recent title'
  const online = inRange('source')
  assert.equal(online.filter(isSharedTitle).length, 1)
  const keywordEntry = online.find(isSharedTitle)
  assert.equal(keywordEntry.sourceFilter, 'pinned')
  assert.ok(online.every(e => !e.query.startsWith('Only') && e.query !== 'title:legacy shelf query'))
  const shelf = inRange('local')
  assert.equal(shelf.filter(isSharedTitle).length, 1)
  assert.ok(shelf.some(e => e.query === 'Only on the shelf'))
  assert.ok(shelf.some(e => e.query === 'title:legacy shelf query'))
  const privateEntries = inRange('private')
  assert.deepEqual(plain(privateEntries.map(e => e.query)).sort(), ['A Recent Title', 'Only in private libraries'])
  // One extra word is used only to decide whether the next page exists.
  // The chip callback can outlive a worker snapshot with the same rows.
  const panel = await recent.loadRecent()
  const firstPage = panel.recent('source', 21)
  assert.equal(panel.length, stored.length)
  assert.deepEqual(plain(firstPage), plain(online.slice(0, 21)))
  assert.deepEqual(plain(panel.recent('all', 41)), plain(online.slice(0, 41)))
  const previousChip = firstPage.find(isSharedTitle)
  const next = panel.record('newer entry', previousChip.updatedAt + 1, { sourceFilter: 'source' })
  const current = next.recent('pinned', 21)
  const { visibleSearchEntry } = load('RecentSearchHistory')
  assert.equal(visibleSearchEntry(current, 20, previousChip), current.find(isSharedTitle))
  assert.equal(visibleSearchEntry(current, 20, current[20]), undefined)
  assert.equal(visibleSearchEntry(next.recent('local', 21), 20, previousChip), undefined)
  const panelAfterDelete = next.remove(previousChip)
  assert.equal(panelAfterDelete.recent('all', 21).some(isSharedTitle), false)
  assert.deepEqual(plain(panelAfterDelete.recent('local', 21)), plain(shelf))
  assert.deepEqual(plain(panelAfterDelete.recent('private', 21)), plain(privateEntries))
  const afterDelete = await recent.remove(keywordEntry.query, keywordEntry)
  assert.equal(inRange('all', afterDelete).some(isSharedTitle), false)
  assert.equal(inRange('local', afterDelete).filter(isSharedTitle).length, 1)
  assert.equal(inRange('private', afterDelete).filter(isSharedTitle).length, 1)
  // A legacy removal exposes the next scope. A subsequent update to that
  // word preserves the scope, and rollback must restore both originals.
  const prior = [
    { query: 'Été', sourceFilter: 'source', syncSourceSet: 'org.example.a', updatedAt: 6 },
    { query: 'été', sourceFilter: 'local', librarySource: { key: 'source:a', name: '书架' }, updatedAt: 5 },
    { query: 'token=stay-here', updatedAt: 4 },
  ]
  await recent.applyDeviceSyncEntries(prior)
  const edit = await recent.captureDeviceSyncSnapshot(prepareDatabaseSearchEdit, [
    { key: JSON.stringify(['query', 'été', 'org.example.a']), value: '' },
    { key: JSON.stringify(['query', 'été']), value: JSON.stringify({ text: 'ÉTÉ', date: 7 }) },
  ])
  assert.deepEqual(plain(edit.previous), prior)
  historyRdb.failNextCommit('interrupted term merge')
  await assert.rejects(recent.applyDeviceSyncEntries(edit.next), /interrupted term merge/)
  assert.deepEqual(plain(await fresh.load()), prior)
  await recent.applyDeviceSyncEntries(edit.next)
  assert.deepEqual(plain(await fresh.load()), [{ ...prior[1], query: 'ÉTÉ', updatedAt: 7 }, prior[2]])
  await recent.applyDeviceSyncEntries(edit.previous)
  assert.deepEqual(plain(await fresh.load()), prior)
  console.log('PASS: RDB history migration and retry, source scopes, rollback, and clear without legacy replay')

  const { SourceCatalogFilterState } = load('../state/SourceCatalogFilterState')
  const { catalogFilterRecords } = load('MigratedPreferenceRecords')
  await catalogFilterRecords.restoreBackupValue(context, JSON.stringify({
    languages: ['en'], rating: 'safe', pinnedSourceIds: ['first-pin', 'hidden-pin', 'second-pin'],
  }))
  const filters = new SourceCatalogFilterState()
  await filters.prepare(context)
  await filters.reorderPinnedSources(['second-pin', 'first-pin'])
  const persistedOrder = ['second-pin', 'hidden-pin', 'first-pin']
  const reloadedFilters = new SourceCatalogFilterState()
  await reloadedFilters.prepare(context)
  assert.deepEqual(plain(reloadedFilters.pinnedSourceIds), persistedOrder)
  assert.deepEqual(plain(reloadedFilters.languages), ['en'])
  assert.equal(reloadedFilters.rating, 'safe')
  historyRdb.failNextCommit('pin write failed')
  await assert.rejects(reloadedFilters.reorderPinnedSources(['first-pin', 'second-pin']), /pin write failed/)
  assert.deepEqual(plain(reloadedFilters.pinnedSourceIds), persistedOrder)
  await reloadedFilters.setSourcePinned('new-pin', true)
  const reopenedPins = new SourceCatalogFilterState()
  await reopenedPins.prepare(context)
  assert.deepEqual(plain(reopenedPins.pinnedSourceIds), ['new-pin', ...persistedOrder])
  await reopenedPins.setSourcePinned('newer-pin', true)
  reopenedPins.invalidate()
  await reopenedPins.prepare(context)
  assert.deepEqual(plain(reopenedPins.pinnedSourceIds), ['newer-pin', 'new-pin', ...persistedOrder])
  console.log('PASS: pin reordering persists, preserves filtered slots and rolls back a failed save')

  // Execute the production dispatcher. Provider stubs record every call, so a
  // local predicate leaking to the network fails independently of the matcher.
  const serviceSource = fs.readFileSync(path.join(root, 'CrossSearchService.ets'), 'utf8')
  const tree = ts.createSourceFile('CrossSearchService', serviceSource, ts.ScriptTarget.Latest, true)
  const owner = tree.statements.find(n => ts.isClassDeclaration(n) && n.name?.text === 'CrossSearchService')
  const dispatchMethods = new Set(['search', 'searchPrivateSection', 'searchWebDav', 'webDavSearchSection', 'collectWebDavSearchResources',
    'sortSearchResultItems', 'searchResultWithMatchQuality', 'searchResultMatchQuality', 'searchResultScoreForQuality',
    'compactSearchText', 'normalizeSearchText',
    'ensureWebDavSearchActive', 'shortHash', 'section', 'stateSection', 'errorSection',
    'selectedSourceSummaries', 'sourceMatchesFilter', 'pendingSections', 'shelfTitle'])
  const methods = owner.members.filter(n => dispatchMethods.has(n.name?.getText(tree))).map(n => n.getText(tree))
  const subjectExports = {}
  const code = ts.transpileModule('export class Subject {' + methods.join('\n') + '}', { compilerOptions: {
    module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020,
  } }).outputText
  const installedIds = ['ordinary', 'first-pin', 'empty-pin', 'second-pin']
  const adultSource = { sourceId: 'adult-source', displayName: 'adult-source', contentRating: '18+' }
  const catalogFilters = { showAdult: false }
  const { matchWebDavTitles } = load('WebDavSearchTask')
  let executeSearchTask = async (worker, ...args) => worker(...args)
  vm.runInNewContext(code, { exports: subjectExports, parseLibrarySearchQuery, DEFAULT_SEARCH_MATCH_MODE,
    searchTitleMatcher, normalizeCrossSearchText: load('CrossSearchText').normalizeSearchText,
    normalizedTitleMatchQuality: load('CrossSearchText').normalizedTitleMatchQuality,
    matchWebDavTitles, taskpool: { execute: (...args) => executeSearchTask(...args) },
    appSourceCatalogFilters: catalogFilters, sourceCatalogRating: load('SourceCatalogPresentation').sourceCatalogRating,
    appSourceRuntimeRegistry: { listInstalledSearchSources: () => [
      ...installedIds.map(sourceId => ({ sourceId, displayName: sourceId })), adultSource,
    ] },
    isCrossSearchQueryMeaningful: value => load('CrossSearchText').normalizeSearchText(value).length > 0,
    DiagnosticLogger: { info() {}, error() {}, exception() {}, begin: () => ({ finish() {}, fail() {} }) },
    safeSearchDiagnostic: error => ({ code: 'timeout', userText: error.message }),
    searchStateUserText: state => state,
    AppStrings: { get: key => key }, Promise,
  })
  const subject = new subjectExports.Subject(), calls = []
  const volumes = ['Alpha 10', 'A Alpha 1', 'Alpha 2', 'Alpha'].map(title =>
    ({ ...docs[0], id: title, title, sortTitle: title }))
  const local = searchLocalLibraryTask(volumes, 'Alpha', '').map(match =>
    ({ title: match.comicId, subtitle: match.subtitle, sourceKind: 'local' }))
  assert.deepEqual(plain(subject.sortSearchResultItems('Alpha', local).map(item => item.title)),
    ['Alpha', 'Alpha 2', 'Alpha 10', 'A Alpha 1'])
  subject.cancelPendingSearch = () => {}
  subject.searchLocal = async (query, source) => { calls.push(['library', query, source?.key]); return { section: { id: 'local', resultCount: 0 } } }
  subject.sourceMatchesFilter = kind => kind === 'wasm'
  subject.selectedSourceSummaries = ids => ids.map(id => ({ id }))
  subject.searchWasmSource = async (source, query) => { calls.push(['online', query, source.id]); return { section: { id: source.id, resultCount: 0 } } }
  subject.pagedSearchRuns = []
  await subject.search('tag:热血', 'all')
  await subject.search('', 'all', undefined, undefined, undefined, { key: 'source:a', name: '漫画160' })
  assert.deepEqual(calls, [['library', 'tag:热血', undefined], ['library', '', 'source:a']])
  calls.length = 0
  await subject.search('title:ordinary-migration-name', 'source', undefined, undefined, ['a'])
  assert.deepEqual(calls, [['online', 'title:ordinary-migration-name', 'a']])
  subject.sourceMatchesFilter = kind => kind === 'local'
  subject.withTimeout = () => { throw Error('local results must not use the network deadline') }
  let finishLocal
  subject.searchLocal = () => new Promise(resolve => { finishLocal = resolve })
  const received = []
  const pending = subject.search('imported', 'local', section => received.push(section))
  await Promise.resolve()
  assert.equal(received.length, 0)
  finishLocal({ section: { id: 'local', resultCount: 1, items: [{ title: 'imported' }] } })
  const sections = await pending
  assert.equal(received[0].items[0].title, 'imported')
  assert.equal(sections[0].resultCount, 1)
  console.log('PASS: library predicates never reach providers; migration keeps provider-only routing')

  delete subject.sourceMatchesFilter
  delete subject.selectedSourceSummaries
  subject.sourceSupportsSearch = () => true
  const pins = ['empty-pin', 'second-pin', 'removed-pin', 'first-pin']
  const sorted = ['empty-pin', 'second-pin', 'first-pin', 'ordinary']
  const sourceOrder = sections => plain(sections.map(value => value.id.replace('wasm:', '')))
  assert.equal(subject.pendingSections('local')[0].title, 'tab_library')
  subject.shelfReader = {}
  assert.equal(subject.pendingSections('local')[0].title, 'suwayomi_library')
  delete subject.shelfReader
  assert.deepEqual(sourceOrder(subject.pendingSections('source', undefined, pins)), sorted)
  assert.deepEqual(sourceOrder(subject.pendingSections('all', undefined, pins).filter(value => value.sourceKind === 'wasm')), sorted)
  assert.deepEqual(sourceOrder(subject.pendingSections('pinned', undefined, [])), [])
  const replies = new Map()
  subject.searchWasmSource = selected => new Promise(resolve => { replies.set(selected.sourceId, resolve) })
  const parallel = subject.search('alpha', 'source', undefined, undefined, undefined, undefined, undefined,
    DEFAULT_SEARCH_MATCH_MODE, pins)
  assert.deepEqual(Array.from(replies.keys()), sorted)
  for (const id of sorted.slice().reverse()) {
    const items = id === 'empty-pin' ? [] : [{ id }]
    replies.get(id)({ section: { ...section(id, items.length ? 'ready' : 'empty', items), resultCount: items.length } })
  }
  const sortedResults = await parallel
  assert.deepEqual(sourceOrder(sortedResults), sorted)
  source.update(sortedResults, true)
  assert.deepEqual(visible, ['second-pin:header', 'second-pin:results', 'first-pin:header', 'first-pin:results',
    'ordinary:header', 'ordinary:results'])
  subject.searchWasmSource = async selected => {
    calls.push(selected.sourceId)
    return { section: { id: selected.sourceId, resultCount: 1 } }
  }
  calls.length = 0
  await subject.search('alpha', 'pinned', undefined, undefined, undefined, undefined, undefined, DEFAULT_SEARCH_MATCH_MODE, pins)
  assert.deepEqual(calls, sorted.slice(0, 3))
  calls.length = 0
  await subject.search('alpha', 'source', undefined, undefined, ['ordinary', 'first-pin'], undefined, undefined,
    DEFAULT_SEARCH_MATCH_MODE, pins)
  assert.deepEqual(calls, ['ordinary', 'first-pin'])
  assert.deepEqual(sourceOrder(subject.pendingSections('source', ['adult-source'])), ['adult-source'])
  catalogFilters.showAdult = true
  assert.deepEqual(sourceOrder(subject.pendingSections('source', undefined, pins)), [...sorted, 'adult-source'])
  console.log('PASS: prioritized parallel results, results-only display, pinned scope and explicit migration order')

  const folder = name => ({ href: '/' + name, isCollection: true })
  const requests = []
  const remote = {
    buildUrl: segments => '/' + segments.join('/'),
    async propfind(segments) {
      const path = segments.join('/')
      requests.push(path)
      if (path === '') return [folder('owned-broken'), folder('later')]
      if (path === 'owned-broken') throw Error('remote request timed out')
      return path === 'later' ? [folder('later/owned-intact')] : []
    },
  }
  subject.sourceMatchesFilter = kind => kind === 'webdav'
  subject.remoteStore = { loadWebDav: async () => ({ server: { id: 'remote' } }), createWebDavClient: () => remote }
  subject.normalizeUrl = href => href
  subject.webDavRelativeSegments = (_client, href) => href.split('/').filter(Boolean)
  subject.normalizeSearchText = subject.compactSearchText = value => value.toLowerCase()
  subject.davResourceName = resource => resource.href.split('/').at(-1)
  subject.textMatchesQuery = (title, query) => title.includes(query)
  subject.sortSearchResultItems = (_query, items) => items
  const [partial] = await subject.search('owned', 'private')
  assert.equal(partial.state, 'timeout')
  assert.deepEqual(plain(partial.items.map(item => item.title)), ['owned-broken', 'owned-intact'])
  assert.deepEqual(plain(partial.items.map(item => item.matchQuality)), ['title_prefix', 'title_prefix'])
  assert.deepEqual(requests, ['', 'owned-broken', 'later', 'later/owned-intact'])
  console.log('PASS: a timed-out WebDAV directory preserves matches and search continues in other directories')
  const titles = ['My SPACE Book', 'Space Book 2', 'SpaceBook', 'SPACE BOOK', 'unrelated']
  assert.deepEqual(plain(matchWebDavTitles(titles, 'SPACE book', 'loose').map(hit => hit.score)), [0, 0, 1, 2])
  assert.deepEqual(plain(matchWebDavTitles(titles, 'SPACE book', 'exact').map(hit => hit.index)).sort(), [2, 3])
  let startedMatching
  const matching = new Promise(resolve => { startedMatching = resolve })
  executeSearchTask = (worker, ...args) => new Promise(resolve => {
    startedMatching(() => resolve(worker(...args)))
  })
  const canceledSearch = subject.search('owned', 'private')
  const completeWorker = await matching
  subject.webDavSearchRun.cancelled = true
  completeWorker()
  assert.equal((await canceledSearch)[0].resultCount, 0)
}
historyScope().catch(error => { console.error(error); process.exitCode = 1 })
