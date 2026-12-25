// Execute the production recorder, aggregation and reader document owner. Device UI is separate.
const test = require('node:test'), assert = require('node:assert/strict')
const fs = require('node:fs'), path = require('node:path')
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const root = path.resolve(__dirname, '../entry/src/main/ets')
function compile(file, dependencies = {}) {
  const module = { exports: {} }
  const js = ts.transpileModule(fs.readFileSync(path.join(root, file + '.ets'), 'utf8'), {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  }).outputText
  new Function('require', 'module', 'exports', js)(name => {
    assert.ok(Object.hasOwn(dependencies, name), `Missing port ${name}`)
    return dependencies[name]
  }, module, module.exports)
  return module.exports
}
const stats = compile('model/ReadingStatistics')
const models = compile('model/ComicModels', { '../i18n/AppStrings': { AppStrings: {} } })
const owner = compile('model/ReaderSessionStore', {
  './ChapterOrderLocalStore': { chapterOrderLocalStore: {
    resolveComic: () => assert.fail('Reading statistics must not depend on local reading order'),
  } },
  './BackupRestoreActivity': compile('model/BackupRestoreActivity'),
  '../deviceSync/DeviceSyncSignals': compile('deviceSync/DeviceSyncSignals'),
  '../deviceSync/DeviceSyncMetrics': {},
  '../sourceRuntime/SourceRuntimeRegistry': { sourceChapterOrderFor: () => undefined }, './SourceTextPageDescriptor': {},
  './SourceTextOverlay': {}, './SourceRequiredImageDecode': {},
  '../diagnostics/DiagnosticLogger': { DiagnosticLogger: { warn() {} } }, './AppFileTextPersistence': {},
  '@kit.CoreFileKit': { fileIo: {} }, '@kit.ArkTS': {}, './ComicModels': models,
  '@kit.PerformanceAnalysisKit': {},
  './ReaderChapterSequence': compile('model/ReaderChapterSequence', {
    './ChapterSortOrder': compile('model/ChapterSortOrder'),
  }), '../i18n/AppStrings': { AppStrings: {} },
  './RemoteReaderSession': {}, './ChapterReadStateStore': {},
  './ChapterListPreferencesStore': { chapterReadingSortFor: () => undefined },
  './ReaderRdbStorage': {}, './UserDataDatabase': {},
})

test('cloud reading invalidates an older staged page turn but keeps unrelated chapter saves', async () => {
  let staged
  let saved
  let discarded = 0
  let returnStaged
  let notifyStaged
  const waiting = new Promise(resolve => { notifyStaged = resolve })
  const session = new owner.PersistentReaderSessionStore({
    load: () => [],
    supportsPageTurnWrites: () => true,
    saveSnapshot: snapshot => { saved = snapshot },
    saveSnapshotAsync: async (snapshot, token) => {
      staged = snapshot
      if (returnStaged === undefined) await new Promise(resolve => { returnStaged = resolve; notifyStaged() })
      return String(token)
    },
    commitSnapshotAsync: () => { saved = staged },
    discardSnapshotAsync: () => { discarded++; staged = undefined },
  })
  const old = { comicId: 'work', chapterId: 'one', pageIndex: 4, totalPages: 20, progressRatio: 0.2, completed: false, updatedAt: 100 }
  session.saveProgress(old)
  const flushing = session.flushAsync()
  await waiting
  const incoming = { ...old, chapterId: 'two', pageIndex: 12, updatedAt: Date.now() + 1000 }
  session.applyCloudReading({ applyCloudReading: () => ({ progress: [incoming], chapters: [], sourceHistory: [] }) },
    [{ comicId: old.comicId, chapterIds: [] }])
  returnStaged()
  assert.equal(await flushing, true)
  assert.equal(discarded, 1)
  assert.equal(session.getProgress(old.comicId).chapterId, incoming.chapterId)
  assert.equal(saved.chapters[0].chapterId, old.chapterId)
  assert.deepEqual(saved.progress, [])

  session.saveProgress(old)
  session.applyCloudReading({ applyCloudReading: () => ({ progress: [incoming], chapters: [], sourceHistory: [] }) },
    [{ comicId: old.comicId, chapterIds: [old.chapterId] }])
  assert.equal(await session.flushAsync(), true)
  assert.deepEqual(saved.chapters, [])
  assert.deepEqual(saved.progress, [])
})
test('foreground sessions exclude background, deduplicate pages and change chapter without double counting', () => {
  let now = 1000; const records = []
  const recorder = new stats.ReadingSessionRecorder(row => records.push(row), () => now)
  recorder.observe('a', '1', 0); assert.equal(records.length, 0)
  recorder.setActive(true)
  recorder.observe('a', '1', 0)
  now += 5000; recorder.observe('a', '1', 1); recorder.observe('a', '1', 0)
  now += 5000; recorder.observe('a', '2', 0)
  now += 2000; recorder.setActive(false)
  now += 3600000; recorder.setActive(false)
  recorder.setActive(true); now += 3000; recorder.close(); recorder.close()
  assert.deepEqual(records.map(r => [r.chapterId, r.endedAt-r.startedAt, r.pagesRead]), [
    ['1',10000,2],['2',2000,1],['2',3000,1],
  ])
  recorder.setActive(true); recorder.observePages('a','spread',[0,1]); now+=1000
  recorder.observePages('a','spread',[1,2]); now+=1000; recorder.setActive(false)
  recorder.setActive(true); now+=1000; recorder.close()
  assert.deepEqual(records.slice(-2).map(r=>r.pagesRead),[3,2], 'Spreads/continuous count actual unique pages, also after resume')
})
test('Shared Reader reports all visible pages after committing the new chapter, without rewriting fractional progress', () => {
  const source = fs.readFileSync(path.join(root,'readerLab/KomaReaderLabPage.ets'),'utf8')
    .replace('export struct KomaReaderLabPage','export class KomaReaderLabPage')
  const tree = ts.createSourceFile('page.ts',source,ts.ScriptTarget.Latest,true)
  const declaration = tree.statements.find(node=>ts.isClassDeclaration(node)&&node.name?.text==='KomaReaderLabPage')
  const methods = ['onObservedPosition', 'clearBookEnd'].map(name =>
    declaration.members.find(node=>ts.isMethodDeclaration(node)&&node.name?.getText(tree)===name).getText(tree))
  const module = { exports: {} }
  const js = ts.transpileModule('class Reader {'+methods.join('\n')+'} exports.Reader=Reader',{
    compilerOptions:{target:ts.ScriptTarget.ES2020,module:ts.ModuleKind.CommonJS},
  }).outputText
  new Function('exports','komaToastOptions','DiagnosticLogger',js)(module.exports, value => value, { warn() {} })
  const key={scope:'koma-local',work:'a',unit:'new',equals(other){return other?.unit===this.unit},copy(){return this}}
  let committed='old', writes=0, now=0;const records=[]
  const recorder=new stats.ReadingSessionRecorder(record=>records.push(record),()=>now)
  recorder.setActive(true)
  const reader=Object.assign(new module.exports.Reader(),{
    session:{displayPolicyForUnit:unit=>key.equals(unit)?{firstPageAlone:false}:null,setPreloadDepth(){}},
    readerClosed:false,routeActive:true,labVisibility:{foreground:true},hostPreferences:{columnMode:'odd_left'},
    request:{progressReadWrite:true},observedCatalogUnit:{equals:()=>false},readerPreloadDepth:()=>2,
    adapter:{sessionConfig:()=>({chapterId:'new'}),retryChapterCatalog:async()=>{},chapterTitle:()=> 'next chapter',
      confirmDisplayedSourceImages(){}},
    getUIContext:()=>({getPromptAction:()=>({showToast(){throw Error('toast unavailable')}})}),
    catalogHost:{commit(_key,config){committed=config.chapterId}},
    updateStatusBarContrast(){},syncChapterControls(){}, syncChapterChoices(){ assert.fail('The closed picker must not build directory rows') },
    observeTranslationPosition(){},persistObserved(){writes++},
    observeReadingPages(work,chapter,pages){assert.equal(committed,chapter);recorder.observePages(work,chapter,pages)},
  })
  const position={anchor:{unit:key,pageKey:'0',sourceIndexHint:0},displayedSourceIndexes:[0,1],pageCount:4,terminalSourceDisplayed:false}
  reader.endBook = { id: 'old' }
  reader.onObservedPosition(position);now+=1000
  assert.equal(reader.endBook, undefined)
  reader.endBook = { id: 'new' }
  reader.onObservedPosition({...position,displayedSourceIndexes:[0,1,2]});now+=1000;recorder.close()
  assert.equal(reader.endBook.id, 'new')
  assert.equal(writes,1);assert.equal(records[0].pagesRead,3)
})

test('cached chapter crossings batch only touched reading rows and keep the latest source history', () => {
  const saved = []
  const adapter = {
    loadSnapshot: () => ({ progress: [], sourceHistory: [{ comicId: 'untouched', sourceId: 'source',
      mangaId: 'other', title: 'Other', chapterId: 'a' }], chapters: [] }),
    supportsPageTurnWrites: () => true,
    saveSnapshot: (snapshot, pageTurns) => saved.push({ snapshot, pageTurns }),
  }
  const store = new owner.PersistentReaderSessionStore(adapter)
  const history = { comicId: 'work', sourceId: 'source', mangaId: 'manga', title: 'Work' }
  for (const [chapterId, pageIndex] of [['a', 4], ['b', 0], ['a', 3]]) {
    store.saveSourceHistory({ ...history, chapterId })
    store.saveProgress({ comicId: 'work', chapterId, pageIndex, totalPages: 5, progressRatio: (pageIndex + 1) / 5,
      completed: false, updatedAt: Date.now() })
  }
  assert.equal(saved.length, 0)
  assert.equal(store.getSourceHistory('work').chapterId, 'a')
  assert.equal(store.flush(), true)
  assert.equal(saved.length, 1)
  assert.deepEqual(saved[0].snapshot.sourceHistory.map(entry => [entry.comicId, entry.chapterId]), [['work', 'a']])
  assert.deepEqual(saved[0].snapshot.progress.map(entry => [entry.chapterId, entry.pageIndex]), [['a', 3]])
  assert.deepEqual(saved[0].pageTurns.map(entry => [entry.chapterId, entry.position.pageIndex]), [['b', 0], ['a', 3]])

  store.saveSourceHistory({ ...history, chapterId: 'b' })
  assert.equal(store.flush(), true)
  assert.deepEqual(saved[1].pageTurns, [])
  assert.deepEqual(saved[1].snapshot.sourceHistory.map(entry => [entry.comicId, entry.chapterId]), [['work', 'b']])
})
test('calendar/month/year statistics use actual sessions and keep zero-activity days', () => {
  const record = (book, year, month, day, pages = 1) => {
    const start = new Date(year, month-1, day, 12).getTime()
    return { comicId: book, chapterId: '1', startedAt: start, endedAt: start+60000, pagesRead: pages }
  }
  const now = new Date(2026,2,1,16).getTime()
  const rows = [record('a',2026,2,27,3),record('b',2026,2,28,2),record('a',2026,3,1,4),record('c',2025,12,31)]
  const month = stats.summarizeReadingSessions(rows, 'month', now, now)
  assert.deepEqual([month.durationMs,month.pagesRead,month.booksRead,month.currentStreak,month.longestStreak], [60000,4,1,3,3])
  assert.equal(stats.readingCalendarDays(month,'month',now,now).length,31)
  assert.equal(stats.readingCalendarDays(month,'month',now,now)[1].pagesRead,0)
  assert.equal(stats.summarizeReadingSessions(rows,'year',now,now).pagesRead,9)
  assert.equal(stats.summarizeReadingSessions(rows,'all',now,now).booksRead,3)
  assert.equal(stats.summarizeReadingSessions([], 'all', now, now).durationMs,0,'Old timestamps do not invent time')
  assert.equal(stats.summarizeReadingSessions(rows,'all',now,now+3*86400000).currentStreak,0)
})
test('sessions persist with the reader document, survive backup normalization and recover failed history deletion', () => {
  let disk = { progress: [], sourceHistory: [], chapters: [] }, fail = false
  const clone = value => JSON.parse(JSON.stringify(value))
  const adapter = { loadSnapshot: () => clone(disk), saveSnapshot(value) { if(fail) throw Error('disk full'); disk=clone(value) } }
  const store = new owner.PersistentReaderSessionStore(adapter)
  const record = { comicId:'a',chapterId:'1',startedAt:1000,endedAt:11000,pagesRead:2 }
  store.addReadingSession(record); assert.equal(store.flush(),true)
  const fresh = new owner.PersistentReaderSessionStore(adapter)
  assert.deepEqual(fresh.listReadingSessions(),[record])
  const backup = owner.normalizeReaderSessionBackupPayload(JSON.stringify({schemaVersion:4,...disk}))
  assert.deepEqual(JSON.parse(backup).readingSessions,[record])
  assert.deepEqual(JSON.parse(owner.normalizeReaderSessionBackupPayload('{"schemaVersion":1,"progress":[]}')).readingSessions,[])
  fail=true
  store.saveProgress({comicId:'a',chapterId:'1',pageIndex:0,totalPages:2,completed:false,updatedAt:1})
  assert.equal(store.removeHistoryEntries(['a']),false)
  assert.deepEqual(store.listReadingSessions(),[record])
  fail=false; assert.equal(store.removeHistoryEntries(['a']),true)
  // Organizing history now retains time. Only the separately confirmed erase
  // operation can clear both a saved page and a session with no recent entry.
  const dismissed = new owner.PersistentReaderSessionStore(adapter)
  assert.deepEqual(dismissed.listReadingSessions(),[record])
  assert.equal(dismissed.getProgress('a'),undefined)
  assert.equal(dismissed.lastChapterProgress('a').chapterId,'1')
  dismissed.addReadingSession({ ...record, comicId: 'only-session' }); dismissed.flush()
  assert.equal(dismissed.removeHistoryEntries(['only-session']),true)
  assert.equal(dismissed.listReadingSessions().length,2)
  assert.equal(dismissed.removeHistoryEntries(['a','only-session'],true,'erase'),true)
  const erased = new owner.PersistentReaderSessionStore(adapter)
  assert.deepEqual(erased.listReadingSessions(),[])
  assert.equal(erased.lastChapterProgress('a'),undefined)
  const memory = new owner.InMemoryReaderSessionStore()
  memory.addReadingSession(record); memory.removeHistoryEntries(['a'])
  assert.deepEqual(memory.listReadingSessions(),[record])
  memory.removeHistoryEntries(['a'],false,'erase')
  assert.deepEqual(memory.listReadingSessions(),[])
})

function historyPageMethod(name) {
  const source = fs.readFileSync(path.join(root, 'pages/HistoryPage.ets'), 'utf8')
    .replace(/\bstruct\s+(\w+)\s*\{/g, 'class $1 {')
  const tree = ts.createSourceFile('HistoryPage.ets', source, ts.ScriptTarget.Latest, true)
  const component = tree.statements.find(node => ts.isClassDeclaration(node) && node.name?.text === 'HistoryPage')
  assert.ok(component)
  const method = component.members.find(node => ts.isMethodDeclaration(node) && node.name?.getText(tree) === name)
  assert.ok(method)
  const code = ts.transpileModule(`class HistoryPage { ${method.getText(tree)} } exports.HistoryPage = HistoryPage`, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  }).outputText
  const module = { exports: {} }
  new Function('exports', 'console', 'UIUtils', 'HISTORY_FIRST_ROW', 'HISTORY_MAX_SPLICE_ITEMS', code)(
    module.exports, { info() {} }, { getTarget: rows => rows }, 2, 256)
  return new module.exports.HistoryPage()
}

test('history deletion and the reading revision cannot splice the same displayed slot twice', () => {
  const page = historyPageMethod('updateHistoryRows')
  const items = ['01', '02', '03', '04', '05'].map(id => ({ id }))
  const header = { key: 'group:today' }
  const pending = []
  Object.assign(page, {
    historyItems: items, historyReady: true, active: true, rootNavigation: { visible: true },
    displayedPrivacyScope: '', privacy: { visibleCategoryId: '' }, languageState: { effectiveLocale: 'zh' },
    historyRows: [header, ...items.map(item => ({ key: 'item:' + item.id, update() {} }))],
    historySections: rows => [{ key: 'today', items: rows }], historyGroupTitle: () => '今天',
    coverLayout: { layoutMotion: 'staggered' }, firstVisible: 0, getUIContext: () => ({}),
    rowMotion: { reorder(_ui, _view, _first, publish) { pending.push(publish) }, cancelReorder() {} },
  })
  // The first frame has started, but the reading revision arrives before
  // its native layout callback has published the changed slots.
  page.historyItems = items.filter(item => item.id !== '03')
  page.updateHistoryRows(page.historyItems, 1)
  page.updateHistoryRows(page.historyItems, 1)
  for (const publish of pending) publish()
  assert.deepEqual(page.historyRows.map(row => row.key), ['group:today', 'item:01', 'item:02', 'item:04', 'item:05'])
  assert.equal(header.section.count, 4)
})

test('history clear stops before deletion when reading or filtering history fails', () => {
  const page = historyPageMethod('clearHistory')
  let removed = false, failed = false
  page.createReaderSessionStore = () => ({
    listAllHistoryComicIds() { throw new Error('database unavailable') },
    removeHistoryEntries() { removed = true; return true },
  })
  page.showHistorySaveFailed = () => { failed = true }
  const confirmed = new Set(['work'])
  page.clearHistory(confirmed, 'erase')
  assert.equal(failed, true)
  assert.equal(removed, false)
  failed = false
  page.createReaderSessionStore = () => ({
    listAllHistoryComicIds: () => ['work'],
    removeHistoryEntries() { removed = true; return true },
  })
  let checked = false
  page.libraryStore = { loadWorkSummaries() { throw new Error('partial shelf') } }
  page.canShowHistory = () => { checked = true; throw new Error('visibility unavailable') }
  page.clearHistory(confirmed, 'erase')
  assert.equal(failed, true)
  assert.equal(checked, false)
  assert.equal(removed, false)
  failed = false
  page.libraryStore = { loadWorkSummaries() {} }
  page.clearHistory(confirmed, 'erase')
  assert.equal(checked, true)
  assert.equal(failed, true)
  assert.equal(removed, false)
  const calls = []
  page.createReaderSessionStore = () => ({
    listAllHistoryComicIds: () => ['new','hidden','private','work'],
    removeHistoryEntries(...args) { calls.push(args); return true },
  })
  page.canShowHistory = id => id !== 'private'
  page.onReadingStateChanged = () => {}
  page.clearHistory(new Set(['work','private']), 'erase')
  assert.deepEqual(calls, [[['work'], true, 'erase']])
})

test('statistics uses the existing fallback when queue identity cannot be read', async () => {
  const source = fs.readFileSync(path.join(root, 'pages/ReadingStatisticsPage.ets'), 'utf8')
    .replace(/\bstruct\s+(\w+)\s*\{/g, 'class $1 {')
  const tree = ts.createSourceFile('ReadingStatisticsPage.ets', source, ts.ScriptTarget.Latest, true)
  const component = tree.statements.find(node => ts.isClassDeclaration(node) && node.name?.text === 'ReadingStatisticsPage')
  const methods = ['aboutToAppear', 'loadStatistics'].map(name =>
    component.members.find(node => ts.isMethodDeclaration(node) && node.name?.getText(tree) === name).getText(tree))
  const code = ts.transpileModule(`class Page { ${methods.join('\n')} } exports.Page = Page`, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  }).outputText
  let snapshots = 0, logged = false, downloaded
  class Queue {
    rdbQueueId() { throw new Error('unavailable') }
    load() { return [{ status: 'downloaded', comicId: 'work', chapterId: 'chapter' }] }
  }
  const module = { exports: {} }
  new Function('exports', 'OfflineDownloadQueueStore', 'komaContentStorageBase', 'komaRuntimeStorageKey',
    'loadReadingStatisticsFromRdb', 'DiagnosticLogger', 'OfflineDownloadStatus', 'summarizeReadingLibrary', code)(
    module.exports, Queue, () => '', () => '', async () => { snapshots++; return undefined },
    { exception(_scope, event) { logged ||= event === 'queue_identity_failed' }, info() {} },
    { DOWNLOADED: 'downloaded' }, (_books, _sessions, entries) => { downloaded = entries; return {} })
  const page = new module.exports.Page()
  page.getUIContext = () => ({ getHostContext: () => ({}) })
  page.sessionStore = { listReadingSessions: () => [] }
  page.libraryStore = { listComicSummaries: () => [] }
  page.refreshPeriod = () => {}
  page.aboutToAppear()
  await new Promise(resolve => setImmediate(resolve))
  assert.equal(logged, true)
  assert.equal(snapshots, 0)
  assert.equal(downloaded.has(JSON.stringify(['work', 'chapter'])), true)
})
