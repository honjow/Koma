const test=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path'),vm=require('node:vm')
const ts=require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const root=path.resolve(__dirname,'../entry/src/main/ets'),modules=new Map(),values=new Map()
const { createRdbPort } = require('./user_data_rdb_fixture.cjs')
const rdb = createRdbPort()
test.after(() => rdb.close())
const preference={has:async k=>values.has(k),get:async(k,d)=>values.get(k)??d,getSync:(k,d)=>values.get(k)??d,getAll:async()=>Object.fromEntries(values),
  put:async(k,v)=>values.set(k,v),delete:async k=>values.delete(k),flush:async()=>{}}
const ports={
  '@reader-kit/core': require('./reader_cancellation_fixture.cjs')(ts),
  '@kit.ArkTS':{util:{generateRandomUUID:require('node:crypto').randomUUID}},
  '@kit.LocalizationKit': {
    i18n: { System: { getSystemLocale: () => 'zh-CN' } }, intl: { Collator: Intl.Collator },
  },
  '@kit.ArkData':{relationalStore:rdb.relationalStore,preferences:{getPreferences:async()=>preference,getPreferencesSync:()=>preference}},
  'libkoma_source_runtime.so': {},
  '../i18n/AppStrings':{AppStrings:{get:k=>k,format:(k,...v)=>k+v.join(',')}},
  '../sourceRuntime/SourceRuntimeAppRegistry':{sourceChapterOrderFor:()=>undefined},
  '../diagnostics/DiagnosticLogger':{DiagnosticLogger:{debug(){},warn(){},exception(){}}},
}
function load(file){
 if(modules.has(file))return modules.get(file)
 const exports={};modules.set(file,exports)
 const source=fs.readFileSync(path.join(root,file+'.ets'),'utf8').replace(/@Concurrent\s*/g,'')
 const js=ts.transpileModule(source,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020}}).outputText
 vm.runInNewContext(js,{exports,console,Map,Set,Date,setTimeout,clearTimeout,
  ObservedV2: () => {},Trace: () => {},$r: name => name,require(name){
  if(ports[name])return ports[name]
  if(name.startsWith('@kit.'))return {}
  if(name.startsWith('.'))return load(path.posix.normalize(path.posix.join(path.posix.dirname(file),name)))
  throw Error('Missing port '+name)
 }},{filename:file+'.ets'})
 return exports
}
const clone=v=>JSON.parse(JSON.stringify(v)),smart=load('model/LibrarySmartCategory'),models=load('model/ComicModels')
const {InMemoryLibraryStore}=load('model/LibraryStore'),{InMemoryReaderSessionStore}=load('model/ReaderSessionStore')
const backupExport=load('model/BusinessBackupExport'),persistence=load('model/LibraryPersistence'),{TrackerPreferencesStore}=load('model/TrackerModels')
const { privateLibraryCategoryIds, showLibraryComic } = load('model/LibraryPrivacyVisibility')
const { LibraryPageUpdateState } = load('state/LibraryPageUpdateState')
test('privacy authentication completes when removing its result listener fails', async () => {
 const file=path.join(root,'state/LibraryPrivacyState.ets'),source=fs.readFileSync(file,'utf8')
 const tree=ts.createSourceFile(file,source,ts.ScriptTarget.Latest,true)
 const owner=tree.statements.find(node=>ts.isClassDeclaration(node)&&node.name?.text==='LibraryPrivacyState')
 const method=owner.members.find(node=>ts.isMethodDeclaration(node)&&node.name?.getText(tree)==='startAuthentication')
 const js=ts.transpileModule('class Harness { '+method.getText(tree)+' }\nexports.Harness=Harness',
  {compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020}}).outputText
 let callback,offCalls=0
 const instance={on(_event,value){callback=value},start(){},off(){offCalls++;throw Error('off failed')}}
 const exports={}
 new Function('exports','userAuth','secureRandomBytes','AppStrings','DiagnosticLogger',js)(exports,
  {getUserAuthInstance:()=>instance,UserAuthType:{PIN:1}},
  length=>{assert.equal(length,16);return new Uint8Array(length)},
  {get:key=>key},{warn(){}})
 const host=new exports.Harness(),result=host.startAuthentication([1],3,false)
 assert.equal(host.authInstance,instance)
 assert.doesNotThrow(()=>callback.onResult({result:7}))
 assert.equal(await result,7)
 assert.equal(host.authInstance,undefined)
 assert.equal(offCalls,1)
})
test('privacy authentication still rejects canceled or stale results when listener cleanup fails', async () => {
 const file=path.join(root,'state/LibraryPrivacyState.ets'),source=fs.readFileSync(file,'utf8')
 const tree=ts.createSourceFile(file,source,ts.ScriptTarget.Latest,true)
 const owner=tree.statements.find(node=>ts.isClassDeclaration(node)&&node.name?.text==='LibraryPrivacyState')
 const methods=['verify','startAuthentication'].map(name=>owner.members.find(node=>
  ts.isMethodDeclaration(node)&&node.name?.getText(tree)===name).getText(tree))
 const js=ts.transpileModule('class Harness { constructor(){this.generation=0;this.backgroundSince=-1;this.authenticating=false} '+
  methods.join('\n')+' }\nexports.Harness=Harness',
  {compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020}}).outputText
 const results={SUCCESS:0,CANCELED:1,UNAVAILABLE:2,FAILED:3},codes={SUCCESS:10,CANCELED:11,CANCELED_FROM_WIDGET:12}
 for (const scenario of [{code:10,expected:0},{code:11,expected:1},{code:10,expected:1,stale:true}]) {
  let callback
  const instance={on(_event,value){callback=value},start(){},off(){throw Error('off failed')}}
  const exports={}
  new Function('exports','userAuth','secureRandomBytes','AppStrings','DiagnosticLogger','abilityAccessCtrl',
   'authTypeAvailable','LibraryPrivacyAuthResult',js)(exports,
   {getUserAuthInstance:()=>instance,UserAuthType:{PIN:1,FINGERPRINT:2,FACE:3},
    AuthTrustLevel:{ATL3:3,ATL1:1},UserAuthResultCode:codes},
   length=>{assert.equal(length,16);return new Uint8Array(length)},
   {get:key=>key},{warn(){}},{createAtManager:()=>({requestPermissionsFromUser:async()=>({authResults:[0]})})},
   ()=>true,results)
  const host=new exports.Harness(),result=host.verify({})
  await Promise.resolve()
  assert.ok(callback)
  if (scenario.stale) host.generation++
  assert.doesNotThrow(()=>callback.onResult({result:scenario.code}))
  assert.equal(await result,scenario.expected)
  assert.equal(host.authenticating,false)
 }
})
function book(id,source=id){return {id,title:id,sortTitle:id,sourceKind:models.ComicSourceKind.PRIVATE_LIBRARY,sourceRuntimeId:source,
 sourcePath:'https://owned.invalid/'+id,preferredDirection:'right_to_left',chapterCount:2,pageCount:2,createdAt:1,updatedAt:1,lastImportedAt:1,
 chapters:[0,1].map(index=>({id:id+index,comicId:id,title:''+index,index,pageCount:1,pages:[],createdAt:1,updatedAt:1,sortKey:''+index,sourcePath:''+index}))}}
const rule=(method,value,exclude=false)=>({method,value,exclude})
const group=filters=>({id:'smart:1',name:'Smart',sortOrder:0,createdAt:1,updatedAt:1,filters})
const { drawShelfWork } = load('model/LibraryRandomReading')
test('random keeps only ten picks for one hour and leaves at least half of each eligible group', () => {
 const pool = Array.from({length: 20}, (_, i) => book(String(i)))
 const now = Date.now(), hour = 3600000, store = new InMemoryLibraryStore()
 const draw = (rows, at = now, owner = store) => drawShelfWork(owner, rows, new Map(), at, () => 0.99999)
 assert.equal(draw([]), undefined)
 assert.deepEqual(Array.from({length: 12}, () => draw(pool)),
  ['0','1','2','3','4','5','6','7','8','9','10','0'])
 // More recent picks outside this category don't spend either of its two slots.
 assert.equal(draw(pool.slice(6, 10).reverse()), '7')
 assert.equal(draw(pool.slice(6, 9).reverse()), '8')
 assert.equal(draw(pool.slice(7, 9).reverse()), '7')
 assert.equal(draw([pool[7]]), '7')
 assert.equal(draw(pool, now, new InMemoryLibraryStore()), '0')
 assert.equal(draw(pool, now + hour - 1), '1')
 assert.equal(draw(pool, now + hour), '0')
})

test('recent reading lowers relative odds, recovers smoothly and keeps an all-read pool usable', () => {
 const rows = [book('unread'), book('read')], now = Date.now()
 const pick = (days, roll) => drawShelfWork({}, rows,
  new Map([['read', {updatedAt: now - days * 86400000}]]), now, () => roll)
 assert.equal(pick(0, 0.09), 'read')
 assert.equal(pick(1, 0.10), 'unread')
 assert.equal(pick(4, 0.35), 'read')
 assert.equal(pick(4, 0.36), 'unread')
 assert.equal(pick(7, 0.49), 'read')
 assert.equal(pick(7, 0.51), 'unread')
 const both = new Map(rows.map(row => [row.id, {updatedAt: now}]))
 assert.equal(drawShelfWork({}, rows, both, now, () => 0.49), 'read')
 assert.equal(drawShelfWork({}, rows, both, now, () => 0.51), 'unread')
})

test('next title follows the category used to enter a multi-category book', async () => {
 const store = new InMemoryLibraryStore()
 const { readerShelfBooks, nextReaderBook } = load('model/ReaderNextBook')
 for (const [id, categoryIds] of [['1', ['A', 'B']], ['2', ['B']], ['10', ['A']], ['11', ['A']], ['12', []]]) {
  store.addComic({ ...book(id), categoryIds })
 }
 const next = async (scope, id = '1') => nextReaderBook(await readerShelfBooks(store, scope, () => true),
  id, new Set(), '', () => false)?.id
 assert.equal(await next({category:'A'}), '10')
 assert.equal(await next({category:'B'}), '2')
 assert.equal(await next({category:'all'}), '2')
 assert.equal(await next({category:'all',serverShelf:true}), undefined)
 assert.equal(await next({category:'A'}, '10'), '11')
 assert.equal(await next({category:'A'}, '11'), undefined)
 assert.equal(await next({category:'smart', smartMembers:new Set(['1','11'])}), '11')
 assert.equal(await next({category:'deleted'}), undefined)
})

test('title sorting and next book agree on each number in a series title', () => {
 const store = new InMemoryLibraryStore()
 const { nextReaderBook } = load('model/ReaderNextBook')
 const titles = ['1', '2', '9', '10', '11'].map(n => '[同人社(作者)] Series 2 第' + n + '话（修订版）')
 titles.push('[同人社(作者)] Series ２ 第１２话（修订版）', '[同人社(作者)] Series 10 第1话（修订版）')
 const works = [3, 0, 6, 2, 4, 5, 1].map(i => ({ ...book(String(i)), title: titles[i],
  sortTitle: titles[i].toLowerCase(), sourceKind: models.ComicSourceKind.LOCAL_ARCHIVE }))
 for (const work of works) store.addComic(work)
 const ordered = direction => Array.from(store.listOrderedShelfSummaries(new Map(),
  { sortBy: 'title', sortDirection: direction }), item => item.title)
 assert.deepEqual(ordered('asc'), titles)
 assert.deepEqual(ordered('desc'), titles.slice().reverse())
 assert.deepEqual(Array.from(store.listLibraryItems(undefined, { sortBy: 'title' }), item => item.title), titles)
 for (let i = 0; i < titles.length; i++) {
  assert.equal(nextReaderBook(works, String(i), new Set(), '', () => false)?.title, titles[i + 1])
 }
})
test('smart category save failure keeps its draft even if the error toast fails', () => {
 const file=path.join(root,'components/LibrarySmartCategorySection.ets')
 const source=fs.readFileSync(file,'utf8').replace('export struct LibrarySmartCategorySection','export class LibrarySmartCategorySection')
 const tree=ts.createSourceFile(file,source,ts.ScriptTarget.Latest,true)
 const owner=tree.statements.find(node=>ts.isClassDeclaration(node)&&node.name?.text==='LibrarySmartCategorySection')
 const methods=['commit','saveDraft'].map(name=>owner.members.find(node=>node.name?.text===name).getText(tree)).join('\n')
 const code=ts.transpileModule(`export class Subject { ${methods} }`,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020}}).outputText
 const exports={},prompts=[];let changes=0
 new Function('exports','replaceSmartCategoriesAndPersistLibraryStore','DiagnosticLogger','s','AppStrings',
  'LIBRARY_CATEGORY_NAME_MAX_LENGTH','komaToastOptions','util',code)(exports,
  ()=>{throw Error('disk failed')},{exception(){},warn(){}},key=>key,{format:key=>key},80,value=>value,
  {generateRandomUUID:()=> 'new-id'})
 const page=new exports.Subject()
 Object.assign(page,{libraryStore:{listSmartCategories:()=>[]},persistence:{},editorShown:true,editingId:'',draftName:'Draft',draftFilters:[],
  onChanged:()=>{changes++},getUIContext:()=>({getPromptAction:()=>({showToast(value){prompts.push(value.message);throw Error('toast unavailable')}})})})
 assert.doesNotThrow(()=>page.saveDraft())
 assert.equal(page.editorShown,true);assert.equal(page.draftName,'Draft');assert.equal(changes,0)
 assert.deepEqual(prompts,['library_category_save_failed'])
})
function shelfSubject(names, globals = {}, page = 'LibraryPage') {
 const file = path.join(root, 'pages', page + '.ets')
 const source = fs.readFileSync(file, 'utf8').replace('struct ' + page, 'class ' + page)
 const tree = ts.createSourceFile(file, source, ts.ScriptTarget.Latest, true)
 const owner = tree.statements.find(node => ts.isClassDeclaration(node) && node.name?.text === page)
 const members = names.map(name => owner.members.find(node => node.name?.text === name)).filter(Boolean)
  .map(method => method.getText(tree))
 const code = ts.transpileModule(`class Shelf { ${members.join('\n')} }; Shelf`, {
  compilerOptions: { target: ts.ScriptTarget.ES2020, experimentalDecorators: true },
 }).outputText
 return vm.runInNewContext(code, {
  Monitor: () => () => {},
  hiTraceMeter: { startTrace() {}, finishTrace() {} },
  LIBRARY_UNCATEGORIZED_ID: models.LIBRARY_UNCATEGORIZED_ID,
  ...globals,
 })
}
test('the shelf publishes the selected sort and direction in the same refresh', () => {
 const library = new InMemoryLibraryStore()
 const reader = new InMemoryReaderSessionStore()
 const { librarySortDirection } = load('model/LibraryStore')
 const { effectiveLibraryDefaultSort } = load('model/LibraryFilterStore')
 const category = library.createCustomCategory('Manual')
 const books = ['a', 'b', 'c'].map(id => book(id))
 books[0].categoryIds = [category.id]
 books[1].categoryIds = [category.id]
 books.forEach(comic => library.addComic(comic))
 const progress = new Map(books.map((comic, index) => [comic.id, {
  comicId: comic.id, chapterId: comic.chapters[0].id, updatedAt: [10, 30, 20][index],
 }]))
 reader.restoreReadingState({
  progress: Array.from(progress.values()), sourceHistory: [], remoteHistory: [], chapterStates: [], readingSessions: [],
 })
 const updates = new Map([['a', 20], ['b', 10], ['c', 30]])
 let frame = 0
 const Shelf = shelfSubject(['setSortBy', 'refreshShelfChoice', 'showShelfChoice', 'sheetCoversWorks', 'reorderShelf',
  'refreshDisplayedSnapshotFromStore', 'applyCategorySort', 'effectiveSortForCategory',
  'prepareShelfReadingFacts', 'projectShelfWorks', 'canDisplayPrivateCategory', 'visiblePrivacyCategoryId',
  'publishShelfProjection', 'invalidateModernNeighbors',
  'orderedShelfComics', 'shelfComicsForOptions', 'orderedShelfCategories', 'orderedCategoryComics', 'currentListOptions',
  'syncDisplayedSnapshotFromProps', 'syncDisplayedSnapshot', 'applyWorkReadingChange', 'usesLiveShelfFiltersOrSort'], {
  librarySortDirection, effectiveLibraryDefaultSort, normalizeCategoryIds: models.normalizeCategoryIds,
  cachedLibraryChapterUpdateTimes: () => updates,
  // ArkUI recomputes a dirty @Computed getter at the next frame, not during the click.
  Computed(_owner, _name, descriptor) {
   const get = descriptor.get
   let computedAt = -1, value
   descriptor.get = function () {
    if (computedAt !== frame) {
     value = get.call(this)
     computedAt = frame
    }
    return value
   }
  },
 })
 const shelf = new Shelf()
 const pass = comics => comics
 Object.assign(shelf, {
  active: true, rootNavigation: { visible: true },
  coverLayout: { layoutMotion: 'off' }, gridMotion: { cancelReorder() {} },
  libraryStore: library, libraryRevision: 1, readerSessionStore: reader, readerProgressRevision: 1,
  libraryPageUpdates: new LibraryPageUpdateState(),
  privacy: { visibleCategoryId: '' }, privateCategoryIds: new Set(),
  filterCategory: 'all', filterReadState: 'all', filterAvailability: 'all', displayedRevision: 0,
  defaultSort: { sortBy: 'lastRead', sortDirection: 'desc', sortConfigured: true },
  validCategoryFilter() { return this.filterCategory },
  selectedSmartCategory: () => undefined,
  sourceKindsForFilter: () => undefined,
  filterSmartCategoryComics: pass, filterMetadataStatusComics: pass,
  filterAvailabilityComics: pass, filterPreciseSourceComics: pass,
  removeMissingSelectedComics() {}, markFilterPreferencesMutation() {}, saveFilterPreferences() {},
 })
 const ids = () => Array.from(shelf.displayedComics, comic => comic.id)
 shelf.refreshDisplayedSnapshotFromStore()
 assert.deepEqual(ids(), ['b', 'c', 'a'])
 shelf.setSortBy('lastUpdate', 'desc')
 assert.deepEqual(ids(), ['c', 'a', 'b'])
 frame += 1
 void shelf.orderedShelfCategories
 shelf.setSortBy('lastRead', 'desc')
 assert.deepEqual(ids(), ['b', 'c', 'a'])
 shelf.setSortBy('lastRead', 'asc')
 assert.deepEqual(ids(), ['a', 'c', 'b'])
 shelf.filterCategory = models.LIBRARY_UNCATEGORIZED_ID
 shelf.refreshDisplayedSnapshotFromStore()
 assert.deepEqual(ids(), ['c'])
 shelf.filterCategory = category.id
 shelf.refreshDisplayedSnapshotFromStore()
 assert.deepEqual(ids(), ['a', 'b'])
 reader.saveProgress(progress.get('a'))
 shelf.readerProgressRevision += 1
 shelf.syncDisplayedSnapshotFromProps()
 assert.deepEqual(ids(), ['b', 'a'])
})

test('smart counts belong to the published group even when two groups read the same public summaries', () => {
 const Shelf = shelfSubject(['projectShelfWorks', 'publishShelfProjection', 'filterSmartCategoryComics',
  'filterMetadataStatusComics', 'categoryReady', 'readingScope', 'readRandomWork', 'syncModernActions'], {
  drawShelfWork, readableShelfWork: load('model/ReaderNextBook').readableShelfWork, UIUtils: { getTarget: rows => rows },
  comicMatchesSmartCategory: smart.comicMatchesSmartCategory, showLibraryComic, LIBRARY_COUNT_DURATION: 1,
  s: String, libraryViewModeLabelKey: String, librarySortLabel: String, librarySortSummary: String,
 })
 const shelf = new Shelf()
 const books = [book('a', 'first'), book('b', 'first'), book('c', 'other'), book('hidden', 'first')]
 books[0].sourceMetadata = { status: 'completed' }
 books[3].categoryIds = ['private']
 const first = group([rule('source', 'source:first')])
 const empty = { ...group([rule('source', 'source:missing')]), id: 'smart:2' }
 Object.assign(shelf, {
  layoutMode: 'modern', modernHeader: { matchCount: '', categoryCount: '' }, filterCategory: first.id,
  filterMetadataStatus: 'all', filterReadState: 'all', privateCategoryIds: new Set(['private']),
  getUIContext: () => ({ getHostContext() {} }), canDisplayPrivateCategory: () => false,
  sourceKindsForFilter: () => undefined, filterAvailabilityComics: x => x, filterPreciseSourceComics: x => x,
  isProjectionPending: () => false, lockedCategoryWorks: () => false, removeMissingSelectedComics() {},
  activeFilterCount: () => Number(shelf.filterMetadataStatus !== 'all'), filtersButtonLabel: String,
  countMotion: { cancel() {}, update(_ui, _ms, _animate, publish) { publish() } },
 })
 const project = selected => shelf.projectShelfWorks('all', books, new Map(), false, selected)
 const counts = () => {
  shelf.syncModernActions()
  return [shelf.modernHeader.matchCount, shelf.modernHeader.categoryCount]
 }
 shelf.publishShelfProjection(project(first))
 assert.deepEqual(counts(), ['2', ''])
 shelf.filterMetadataStatus = 'completed'
 shelf.publishShelfProjection(project(first))
 assert.deepEqual(counts(), ['1', '2'])
 const opened = []
 Object.assign(shelf, { active: true, libraryStore: new InMemoryLibraryStore(),
  randomReadingMode: 'read', selectedSmartCategory: () => first,
  openComicDetailFromLibrary: id => opened.push('detail:' + id),
  onRandomReading: (id, scope) => {
   assert.equal(scope.category, first.id)
   assert.equal(scope.randomWork, id)
   assert.deepEqual([...scope.smartMembers], ['a', 'b'])
   opened.push(id)
  } })
 shelf.readRandomWork()
 assert.deepEqual(opened, ['a'])
 shelf.randomReadingMode = 'detail'
 shelf.readRandomWork()
 shelf.randomReadingMode = 'off'
 shelf.readRandomWork()
 assert.deepEqual(opened, ['a', 'detail:a'])
 shelf.randomReadingMode = 'read'
 const warmed = project(empty)
 assert.deepEqual(counts(), ['1', '2'])
 shelf.filterCategory = empty.id
 assert.deepEqual(counts(), ['', ''])
 shelf.readRandomWork()
 shelf.publishShelfProjection(warmed)
 assert.deepEqual(counts(), ['0', '0'])
 shelf.readRandomWork()
 assert.deepEqual(opened, ['a', 'detail:a'])
})

test('random uses the readable subset and keeps picks across hosted shelf refreshes and destinations', () => {
 const Shelf = shelfSubject(['readRandomWork', 'readingScope'], {
  drawShelfWork, readableShelfWork: load('model/ReaderNextBook').readableShelfWork, UIUtils: { getTarget: rows => rows },
 })
 const opened = []
 const shelf = Object.assign(new Shelf(), {
  active: true, categoryReady: () => true, displayedCategory: 'all', randomReadingMode: 'read',
  displayedReadingProgress: new Map(), libraryStore: {}, selectedSmartCategory: () => undefined,
  onRandomReading: (id, scope) => opened.push([id, scope.serverShelf]), openComicDetailFromLibrary: id => opened.push([id]),
 })
 // On 197 only one title in a populated category had a linked source.
 shelf.displayedComics = [book('linked'), book('mihon:1'), {...book('empty'), chapters: [], chapterCount: 0}]
 shelf.readRandomWork()
 shelf.readRandomWork()
 assert.deepEqual(opened, [['linked', undefined], ['linked', undefined]])
 shelf.host = {}
 shelf.displayedComics = [book('a'), book('b')]
 shelf.readRandomWork()
 const [first, server] = opened.pop()
 assert.equal(server, true)
 shelf.libraryStore = {}
 shelf.randomReadingMode = 'detail'
 shelf.readRandomWork()
 assert.deepEqual(opened.pop(), [first === 'a' ? 'b' : 'a'])
})

test('a modern shelf return reorders by the saved position and finds the replacement before refreshing chapter statistics', () => {
 const { compareShelfTime } = load('model/LibraryStore')
 const { MangaDetailTransitionState, MangaDetailTransitionPhase, MangaDetailReturnLayout } =
  load('state/MangaDetailTransitionState')
 const Shelf = shelfSubject(['applyWorkReadingChange', 'prepareDetailReturnLayout', 'workGroup'],
  { compareShelfTime, MangaDetailReturnLayout })
 const shelf = new Shelf(), first = book('first'), returning = book('returning')
 const transition = new MangaDetailTransitionState()
 const latest = { comicId: returning.id, updatedAt: 30 }
 const queued = []
 Object.assign(shelf, {
  sortBy: 'lastRead', sortDirection: 'desc', filterReadState: 'all', selectedSmartCategory: () => undefined,
  libraryStore: { getComicSummary: () => returning }, readerSessionStore: { getProgress: () => latest },
  displayedProgressRevision: 1, readerProgressRevision: 2,
  readingPresentationChange: { revision: 2, comicIds: [returning.id] },
  displayedComics: [first, returning], displayedRevision: 4,
  displayedReadingProgress: new Map([[first.id, { updatedAt: 20 }], [returning.id, { updatedAt: 10 }]]),
  shelfFactsDeferred: true, shelfFactsSeen: new Set([returning.id]),
  active: true, viewMode: 'grid', layoutMode: 'modern', detailTransition: transition,
  currentLibraryScroller: () => ({ getItemRectInGroup: () => ({ height: 120 }) }),
  detailCardId: (mode, id) => `${mode}-${id}`,
  syncDisplayedSnapshot(deferReturnFacts) { assert.equal(this.applyWorkReadingChange(deferReturnFacts), true) },
  prepareShelfReadingFacts() { assert.fail('chapter statistics must not block return') },
  queueShelfReadingFacts(works) { queued.push(...works.map(work => work.id)) },
 })
 transition.eligible = true
 transition.phase = MangaDetailTransitionPhase.OPEN
 transition.galleryId = '1'
 transition.sourceComponentId = 'grid-first'
 transition.refreshSourceLayout = replacementId => shelf.prepareDetailReturnLayout(first.id, 'grid', 4, replacementId)
 assert.equal(transition.prepareReplacementReturn(1, '2', returning.id), true)
 assert.equal(transition.refreshSourceLayout(), MangaDetailReturnLayout.CHANGED)
 assert.deepEqual(Array.from(shelf.displayedComics, work => work.id), [returning.id, first.id])
 assert.equal(shelf.displayedReadingProgress.get(returning.id), latest)
 assert.equal(shelf.shelfFactsSeen.has(returning.id), false)
 assert.deepEqual(queued, [returning.id])
 assert.equal(transition.sourceCoverComponentId, 'grid-returning-cover')
 assert.equal(transition.hidesSource('grid-first'), false)
})

test('privacy survives a rename and backup restore without removing any memberships', () => {
 const store = new InMemoryLibraryStore()
 const publicCategory = store.createCustomCategory('Public')
 const firstPrivate = store.createCustomCategory('Private one')
 const secondPrivate = store.createCustomCategory('Private two')
 const comic = book('both')
 comic.categoryIds = [publicCategory.id, firstPrivate.id]
 store.addComic(comic)
 const disk = { databaseForEdits: () => ({ saveLocalEdits() {} }) }
 const setPrivacy = persistence.setCustomCategoryPrivacyAndPersistLibraryStore
 setPrivacy(store, disk, firstPrivate.id, true)
 setPrivacy(store, disk, secondPrivate.id, true)
 store.renameCustomCategory(firstPrivate.id, 'Renamed')
 const restored = new InMemoryLibraryStore()
 persistence.hydrateLibraryStoreFromJson(restored, backupExport.serializeLibraryStoreForBackup(store))
 const restoredComic = restored.getComic(comic.id)
 const ids = privateLibraryCategoryIds(restored.listCustomCategories())
 assert.equal(showLibraryComic(restoredComic, ids), false)
 assert.equal(showLibraryComic(restoredComic, ids, publicCategory.id), false)
 assert.equal(showLibraryComic(restoredComic, ids, secondPrivate.id), false)
 assert.equal(showLibraryComic(restoredComic, ids, firstPrivate.id), true)
 assert.deepEqual(clone(restoredComic.categoryIds), comic.categoryIds)
 assert.throws(() => setPrivacy(restored, { databaseForEdits: () => ({ saveLocalEdits() { throw Error('disk full') } }) }, firstPrivate.id, false), /disk full/)
 assert.equal(restored.listCustomCategories().find(category => category.id === firstPrivate.id).isPrivate, true)
 assert.equal(setPrivacy(restored, disk, firstPrivate.id, false), true)
 assert.equal(showLibraryComic(restoredComic, privateLibraryCategoryIds(restored.listCustomCategories())), true)
})

test('folder import and rescan leave unrelated deferred catalogs and committed rows untouched', async t => {
 const folder = load('model/LocalLibraryFolderContract')
 const { openUserDataDatabase } = load('model/UserDataDatabase')
 const { LibraryRdbStorage } = load('model/LibraryRdbStorage')
 const owner = new InMemoryLibraryStore()
 const category = owner.createCustomCategory('Keep membership')
 const prior = book('prior')
 prior.categoryIds = [category.id]
 owner.addComic(prior)
 const entries = [{ relativePath: 'Series/chapter 1/001.jpg', kind: 'file' },
  { relativePath: 'Second/chapter 1/001.jpg', kind: 'file' }]
 const scan = folder.scanLocalLibraryFolderEntries(entries, 'Picked')
 const otherRoot = 'file://docs/other'
 const otherScan = folder.bindLocalLibraryFolderScanIdentity(scan, otherRoot, [])
 const other = folder.buildComicsFromLocalLibraryFolderScan(otherScan, otherRoot, 10)[0]
 owner.addComic(other)
 const db = await openUserDataDatabase({ filesDir: '/folder-import-scope' })
 const storage = new LibraryRdbStorage(db)
 await storage.migrate(backupExport.createLibraryStoreBackupDocument(owner))
 const before = clone(storage.read())
 const writes = []
 const port = { ...db, async createTransaction(options) {
  const transaction = await db.createTransaction(options)
  return { ...transaction, execute(sql, args) { writes.push({ sql, args }); return transaction.execute(sql, args) } }
 } }
 const liveStorage = new LibraryRdbStorage(port)
 const live = new InMemoryLibraryStore()
 const service = new persistence.LibraryStorePersistenceService(live, {
  databaseForEdits: () => liveStorage,
  loadForRestore: () => liveStorage.read(),
  saveDocument: document => liveStorage.save(document),
  saveMemberships: edits => { liveStorage.saveMemberships(edits); return true },
 })
 service.restoreForLaunch(category.id)
 const originalRead = live.getComic.bind(live)
 const catalogReads = []
 live.getComic = id => {
  if (live.getComicSummary(id)?.chapterCatalogDeferred) catalogReads.push(id)
  return originalRead(id)
 }
 const rootUri = 'file://docs/picked'
 const signals = []
 const sync = load('deviceSync/DeviceSyncSignals')
 sync.connectDeviceSyncSignals(group => signals.push(group))
 t.after(() => sync.connectDeviceSyncSignals(() => {}))
 rdb.failNextCommit('folder import failed')
 await assert.rejects(() => persistence.upsertLocalLibraryFolderScanAndPersistLibraryStore(live, service, scan, rootUri, 20),
  /folder import failed/)
 assert.deepEqual(clone(storage.read()), before)
 assert.deepEqual(signals, [])
 assert.deepEqual(clone(live.listComicSummaries().map(work => work.id)).sort(), [prior.id, other.id].sort())
 writes.length = 0
 assert.equal(await persistence.upsertLocalLibraryFolderScanAndPersistLibraryStore(live, service, scan, rootUri, 20), 2)
 assert.deepEqual(signals, ['shelf'])
 assert.deepEqual(catalogReads, [])
 const imported = folder.buildKnownLocalLibraryFolderSeriesFromComics(live.listComicSummaries(), rootUri)
 assert.equal(imported.length, 2)
 const importedId = imported.find(series => series.relativePath === 'Series').id
 assert.notEqual(importedId, other.id)
 const unrelatedIds = new Set([prior.id, other.id])
 assert.equal(writes.some(({ args = [] }) => args.some(value => unrelatedIds.has(value))), false)
 const afterImport = clone(storage.read())
 assert.deepEqual(afterImport.comics.filter(work => unrelatedIds.has(work.id)), before.comics)
 assert.deepEqual(afterImport.customCategories, before.customCategories)
 persistence.editComicCategoriesAndPersistLibraryStore(live, service, [importedId], [category.id], [])
 const fresh = folder.scanLocalLibraryFolderEntries(entries.concat({ relativePath: 'Series/chapter 1/002.jpg', kind: 'file' }), 'Picked')
 const oldComic = live.getComic(importedId)
 const beforeRescan = clone(storage.read())
 signals.length = 0
 rdb.failNextCommit('folder commit failed')
 await assert.rejects(() => persistence.upsertLocalLibraryFolderRescanAndPersistLibraryStore(
  live, service, imported, fresh, rootUri, [], 30), /folder commit failed/)
 assert.deepEqual(clone(storage.read()), beforeRescan)
 assert.strictEqual(live.getComic(importedId), oldComic)
 assert.deepEqual(signals, [])
 const result = await persistence.upsertLocalLibraryFolderRescanAndPersistLibraryStore(
  live, service, imported, fresh, rootUri, [], 30)
 assert.equal(result.upsertedCount, 1)
 assert.deepEqual(signals, ['shelf'])
 assert.equal(live.getComic(importedId).chapters[0].pages.length, 2)
 assert.equal(live.getComic(importedId).createdAt, 20)
 assert.deepEqual(clone(live.getComic(importedId).categoryIds), [category.id])
 assert.deepEqual(catalogReads, [])
 assert.deepEqual(clone(storage.read()).comics.filter(work => unrelatedIds.has(work.id)), before.comics)

 const beforeMissing = clone(storage.read())
 const known = folder.buildKnownLocalLibraryFolderSeriesFromComics(
  persistence.localLibraryFolderComicsForRoot(live, rootUri), rootUri)
 const withoutSeries = folder.scanLocalLibraryFolderEntries([entries[1]], 'Picked')
 const rescan = (library, owner, next, failures = []) =>
  persistence.upsertLocalLibraryFolderRescanAndPersistLibraryStore(library, owner, known, next, rootUri, failures, 40)
 await rescan(live, service, withoutSeries, [{ reason: 'permission' }])
 assert.equal(live.isLocalFolderWorkMissing(importedId), false)
 rdb.failNextCommit('visibility commit failed')
 await assert.rejects(() => rescan(live, service, withoutSeries), /visibility commit failed/)
 assert.equal(live.isLocalFolderWorkMissing(importedId), false)
 await rescan(live, service, withoutSeries)
 assert.ok(!live.listShelfSummaries('all').some(comic => comic.id === importedId))
 assert.deepEqual(clone(storage.read()), beforeMissing)

 const reopened = new InMemoryLibraryStore()
 const reopen = new persistence.LibraryStorePersistenceService(reopened, { databaseForEdits: () => storage })
 reopen.restoreForLaunch(category.id)
 assert.ok(!reopened.listShelfSummaries(category.id).some(comic => comic.id === importedId))
 assert.deepEqual(clone(reopened.getComic(importedId).categoryIds), [category.id])
 const restored = await rescan(reopened, reopen, fresh)
 assert.equal(restored.summary.changedCount, 1)
 assert.ok(reopened.listShelfSummaries(category.id).some(comic => comic.id === importedId))
 assert.equal(reopened.getComic(importedId).chapters[0].id, oldComic.chapters[0].id)
 assert.deepEqual(clone(storage.read()), beforeMissing)
})

async function privacyFixture(t, now) {
 t.after(() => {
  delete ports['@kit.BasicServicesKit']
  delete ports['@kit.ArkUI']
  modules.delete('state/LibraryPrivacyState')
 })
 let screenLock
 let stageEvent
 const stageEvents = { ACTIVE: 2, PAUSED: 6, HIDDEN: 4, RESUMED: 5 }
 ports['@kit.ArkUI'] = { window: { WindowStageEventType: stageEvents } }
 ports['@kit.BasicServicesKit'] = {
  systemDateTime: { TimeType: { STARTUP: 0 }, getUptime: now },
  commonEventManager: { Support: {}, createSubscriber: async () => ({}),
   async subscribeToEvent(_subscriber, onLock) { screenLock = onLock }, unsubscribe() {} },
 }
 const { LibraryPrivacyState, LibraryPrivacyAuthResult } = load('state/LibraryPrivacyState')
 const privacy = new LibraryPrivacyState()
 const windowProtection = []
 await privacy.attach({ async setWindowPrivacyMode(enabled) { windowProtection.push(enabled) } },
  { on(_event, callback) { stageEvent = callback }, off() {} })
 return { privacy, screenLock, stageEvent, stageEvents, windowProtection, LibraryPrivacyAuthResult }
}
test('only the detail that just made the work private may resume or pick another chapter', async t => {
 let time = 0, verified = 0
 const { privacy, screenLock, windowProtection, LibraryPrivacyAuthResult } = await privacyFixture(t, () => time)
 const { libraryPrivacyAuthMessage } = load('state/LibraryPrivacyState')
 privacy.verify = async () => { verified++; return LibraryPrivacyAuthResult.SUCCESS }
 const Detail = shelfSubject(['confirmFavoriteCategories', 'editingCurrentFavorite', 'handleAddToLibrary',
  'handleStartReading', 'handleOpenChapter', 'openDetailChapter', 'currentComicId', 'sourceComicId'], {
  ...load('model/SourceLibraryComic'), ComicSourceKind: models.ComicSourceKind,
  privateLibraryCategoryIds, showLibraryComic, libraryPrivacyAuthMessage,
  connectLibraryPrivacyState: () => privacy, s: key => key,
 }, 'MangaDetailPage')
 const RouteName = { MANGA_DETAIL: 'detail', READER: 'reader' }
 const Host = shelfSubject(['canOpenLibraryComic', 'detailAt', 'activePrivateDetail', 'showPrivateRouteLock',
  'releaseDetailReading', 'isReaderRouteVisible', 'isReaderDetailRouteVisible', 'privateContinuationSession'],
  { RouteName, ...load('model/LibraryPrivacyVisibility') }, 'Index')
 for (const existing of [false, true]) {
  const priorChecks = verified
  const library = new InMemoryLibraryStore(), reader = new InMemoryReaderSessionStore()
  const category = library.createCustomCategory('Private').id
  library.setCustomCategoryPrivacy(category, true)
  const id = 'source:book', chrome = { visible: true }, paths = ['detail']
  const neighbor = book('neighbor')
  neighbor.categoryIds = [category]
  library.addComic(neighbor)
  if (existing) library.addComic(book(id))
  reader.saveProgress({ comicId: id, chapterId: 'A', pageIndex: 7, pageCount: 20, updatedAt: 100 })
  const host = Object.assign(new Host(), {
   libraryStore: library, libraryPrivacy: privacy, privateCategoryIds: new Set([category]),
   readerSessionConfig: { comicId: id }, appPathStack: {
    size: () => paths.length, getAllPathName: () => paths, getParamByIndex: () => ({ chrome }),
   },
  })
  const opened = []
  const detail = Object.assign(new Detail(), {
   libraryStore: library, readerSessionStore: reader, chrome, activeLibraryComicId: existing ? id : '',
   manga: { sourceId: 'source', id: 'book', title: 'Sample' }, chapters: [{ id: 'A', title: 'One' }, { id: 'B', title: 'Two' }],
   editingFavoriteId: existing ? id : '', favoriteCategoryPickerShown: true, isInLibrary: existing,
   canAddCurrentMangaToLibrary: () => true, bookmarkFeedback: change => change(), onLibraryChanged() {}, showToast() {},
   primaryReadChapterId: () => reader.getProgress(id)?.chapterId, progressChapterId: () => reader.getProgress(id)?.chapterId,
   onEditCategories: (key, add, remove) => persistence.editComicCategoriesAndPersistLibraryStore(library, undefined, [key], add, remove),
   onOpenReader(key, chapter, intent) {
    if (host.canOpenLibraryComic(key, chrome)) opened.push([chapter, intent])
   },
  })
  await detail.confirmFavoriteCategories([category], [])
  assert.equal(host.canOpenLibraryComic(id), false)
  assert.equal(host.canOpenLibraryComic(id, { visible: true }), false)
  assert.equal(host.canOpenLibraryComic(neighbor.id, chrome), false)
  assert.equal(privacy.visibleCategoryId, '')
  assert.equal(privacy.privateContinuation(id), false)
  await detail.handleStartReading()
  await detail.handleOpenChapter('B')
  assert.deepEqual(opened, [['A', 'resume'], ['B', 'resume']])
  assert.equal(reader.getProgress(id).pageIndex, 7)
  chrome.visible = false
  paths.push('reader')
  assert.equal(host.showPrivateRouteLock(), false)
  assert.equal(windowProtection.at(-1), true)
  assert.equal(verified, priorChecks)
  if (existing) screenLock()
  else {
   privacy.onBackground()
   time += 30000
   privacy.onForeground()
  }
  assert.equal(host.showPrivateRouteLock(), true)
  paths.pop()
  chrome.visible = true
  assert.equal(host.showPrivateRouteLock(), true)
  assert.equal(host.canOpenLibraryComic(id, chrome), false)
  assert.equal(await privacy.unlockDetail({}, chrome, () => true), LibraryPrivacyAuthResult.SUCCESS)
  assert.equal(host.canOpenLibraryComic(id, chrome), true)
  assert.equal(host.canOpenLibraryComic(neighbor.id, chrome), false)
  host.releaseDetailReading(chrome)
  await privacy.windowTask
  assert.equal(host.showPrivateRouteLock(), false)
  assert.equal(host.canOpenLibraryComic(id, chrome), false)
  // A fresh page with a stale picker must not unlock a book that was
  // already private by the time the user confirmed.
  detail.chrome = { visible: true }
  detail.favoriteCategoryPickerShown = true
  detail.editingFavoriteId = id
  await detail.confirmFavoriteCategories([category], [])
  assert.equal(privacy.detailWork(detail.chrome), undefined)
 }
 assert.equal(verified, 2)
 assert.equal(windowProtection.at(-1), false)
})
test('a privacy session spends its grace in the background and expires immediately on screen lock', async t => {
 let time = 0
 const { privacy, screenLock, stageEvent, stageEvents, windowProtection, LibraryPrivacyAuthResult } =
  await privacyFixture(t, () => time)
 privacy.verify = async () => LibraryPrivacyAuthResult.SUCCESS
 assert.equal(await privacy.openCategory({}, 'first', () => true), LibraryPrivacyAuthResult.SUCCESS)
 assert.deepEqual(windowProtection, [true])
 time += 90000
 stageEvent(stageEvents.PAUSED)
 assert.equal(privacy.visibleCategoryId, '')
 assert.equal(privacy.unlocked, true)
 privacy.onBackground()
 time += 29999
 stageEvent(stageEvents.ACTIVE)
 assert.equal(privacy.visibleCategoryId, '')
 privacy.onForeground()
 assert.equal(privacy.visibleCategoryId, 'first')
 assert.equal(privacy.foregroundReauthRevision, 0)
 privacy.onBackground()
 stageEvent(stageEvents.HIDDEN)
 time += 30000
 privacy.onForeground()
 stageEvent(stageEvents.RESUMED)
 assert.equal(privacy.categoryId, 'first')
 assert.equal(privacy.visibleCategoryId, '')
 assert.equal(privacy.foregroundReauthRevision, 1)
 assert.equal(await privacy.openCategory({}, 'first', () => true), LibraryPrivacyAuthResult.SUCCESS)
 screenLock()
 assert.equal(privacy.visibleCategoryId, '')
 privacy.onBackground()
 time += 30000
 privacy.onForeground()
 assert.equal(privacy.foregroundReauthRevision, 1)
 let finish
 privacy.verify = () => new Promise(resolve => { finish = resolve })
 const pending = privacy.openCategory({}, 'second', () => true)
 privacy.leaveCategory()
 finish(LibraryPrivacyAuthResult.SUCCESS)
 assert.equal(await pending, LibraryPrivacyAuthResult.CANCELED)
 assert.equal(privacy.visibleCategoryId, '')
 assert.equal(windowProtection.at(-1), false)

 let verifications = 0
 privacy.verify = async () => {
  verifications += 1
  return LibraryPrivacyAuthResult.SUCCESS
 }
 assert.equal(await privacy.openCategory({}, 'first', () => true, true), LibraryPrivacyAuthResult.SUCCESS)
 assert.equal(privacy.independentShelfVisible, true)
 assert.equal(privacy.selectIndependentShelfCategory('second'), true)
 assert.equal(privacy.visibleCategoryId, 'second')
 assert.equal(verifications, 1)
 screenLock()
 assert.equal(privacy.independentShelfVisible, false)
 assert.equal(privacy.selectIndependentShelfCategory('first'), false)
 assert.equal(privacy.categoryId, 'second')
 assert.equal(await privacy.openCategory({}, 'second', () => true, true), LibraryPrivacyAuthResult.SUCCESS)
 assert.equal(verifications, 2)
 privacy.leaveCategory()
 assert.equal(privacy.independentShelfOpen, false)
 assert.equal(privacy.selectIndependentShelfCategory('first'), false)
 assert.equal(await privacy.openCategory({}, 'first', () => true), LibraryPrivacyAuthResult.SUCCESS)
 assert.equal(privacy.selectIndependentShelfCategory('second'), false)
})
test('positive source/category values are OR, methods are AND and exclusions do not rewrite manual membership',()=>{
 const a=book('a'),b=book('b'),c=book('c');a.categoryIds=['favorite'];b.categoryIds=['read_later']
 const context={reader:new InMemoryReaderSessionStore(),downloaded:new Set(),tracked:new Set()}
 const selected=group([rule('source','source:a'),rule('source','source:b'),rule('category','favorite'),rule('category','read_later')])
 assert.equal(smart.comicMatchesSmartCategory(a,selected,context),true)
 assert.equal(smart.comicMatchesSmartCategory(b,selected,context),true)
 assert.equal(smart.comicMatchesSmartCategory(c,selected,context),false)
 const before=clone(a.categoryIds);selected.filters.push(rule('category','favorite',true))
 assert.equal(smart.comicMatchesSmartCategory(a,selected,context),false);assert.deepEqual(clone(a.categoryIds),before)
 assert.equal(smart.comicSmartContentRating(a),'unknown','Source identity never invents work classification')
})
test('reading/download/tracking facts dynamically change membership, publication status is separate from read completion',()=>{
 const a=book('a'),reader=new InMemoryReaderSessionStore(),downloaded=new Set(),tracked=new Set(),context={reader,downloaded,tracked}
 const selected=group([rule('downloaded'),rule('tracking'),rule('hasUnread'),rule('started'),rule('completed')])
 assert.equal(smart.comicMatchesSmartCategory(a,selected,context),false)
 downloaded.add('a');tracked.add('a');reader.commitChapterReadStates([{comicId:'a',chapterId:'a0',isRead:true}]);a.sourceMetadata={status:'completed',contentRating:'safe'}
 assert.equal(smart.comicMatchesSmartCategory(a,selected,context),true)
 reader.commitChapterReadStates([{comicId:'a',chapterId:'a1',isRead:true}])
 assert.equal(smart.comicMatchesSmartCategory(a,selected,context),false)
})
test('returning to the shelf picks up new download facts with unchanged book and progress revisions', () => {
 const Shelf = shelfSubject(['syncDisplayedSnapshotFromProps', 'syncDisplayedSnapshot', 'usesLiveShelfFiltersOrSort',
  'selectedSmartCategory'])
 const shelf = new Shelf(), library = new InMemoryLibraryStore(), reader = new InMemoryReaderSessionStore()
 const comic = book('offline'), downloaded = new Set()
 library.replaceSmartCategories([group([rule('downloaded')])])
 Object.assign(shelf, {
  active: false, rootNavigation: { visible: true }, filterAvailability: 'all', filterCategory: 'smart:1', sortBy: 'title',
  displayedLibraryRevision: 3, libraryRevision: 3, displayedProgressRevision: 5, readerProgressRevision: 5,
  displayedLibraryStore: library, libraryStore: library, displayedSessionStore: reader, readerSessionStore: reader,
  visibleIds: [],
  refreshDisplayedSnapshotFromStore() {
   const matches = smart.comicMatchesSmartCategory(comic, this.selectedSmartCategory(), { reader, downloaded, tracked: new Set() })
   this.visibleIds = matches ? [comic.id] : []
  },
 })
 downloaded.add(comic.id)
 shelf.syncDisplayedSnapshotFromProps()
 assert.deepEqual(shelf.visibleIds, [])
 shelf.active = true
 shelf.syncDisplayedSnapshotFromProps()
 assert.deepEqual(shelf.visibleIds, [comic.id])
 downloaded.delete(comic.id)
 shelf.syncDisplayedSnapshotFromProps()
 assert.deepEqual(shelf.visibleIds, [])
})
test('a visible ordinary shelf updates its download filter on completion and removal', () => {
 const { OfflineDownloadRuntime } = load('model/OfflineDownloadRuntime')
 const filesDir = '/visible-shelf-download-filter'
 const Shelf = shelfSubject(['aboutToAppear', 'filterAvailabilityComics'], {
  OfflineDownloadRuntime, TrackerPreferencesStore, komaRuntimeStorageKey: context => context.filesDir,
  NestedScrollMode: { PARENT_FIRST: 0, SELF_FIRST: 1 },
 })
 const shelf = new Shelf(), comic = book('offline'), availability = new Map()
 Object.assign(shelf, {
  active: true, rootNavigation: { visible: true }, filterAvailability: 'downloaded',
  modernGridModifier: { nestedScroll() {} },
  getUIContext: () => ({ getHostContext: () => ({ filesDir }) }), selectedSmartCategory: () => undefined,
  restoreInitialFilterPreferences() {}, syncDisplayedSnapshotFromProps() {}, updateResumeCards() {}, updateGridRows() {}, publishTitleBar() {},
  downloadedComicAvailability: () => availability,
  refreshDisplayedSnapshotFromStore() { this.visibleIds = Array.from(this.filterAvailabilityComics([comic]), row => row.id) },
 })
 shelf.aboutToAppear()
 try {
  shelf.refreshDisplayedSnapshotFromStore()
  const initialResults = shelf.visibleIds
  OfflineDownloadRuntime.publishProgress(filesDir)
  assert.equal(shelf.visibleIds, initialResults)
  availability.set(comic.id, 'downloaded')
  OfflineDownloadRuntime.publish(filesDir)
  assert.deepEqual(shelf.visibleIds, [comic.id])
  availability.delete(comic.id)
  OfflineDownloadRuntime.publish(filesDir)
  assert.deepEqual(shelf.visibleIds, [])
 } finally {
  shelf.smartSubscriptions.forEach(unsubscribe => unsubscribe())
 }
})
test('rules and work rating survive library/backup serialization; failed persistence retains the original groups',()=>{
 const library=new InMemoryLibraryStore(),a=book('a');a.sourceMetadata={contentRating:'safe'};library.addComic(a)
 const detail=load('model/MangaDetailModels').parseMangaDetailFromSourceItem('rated-source',{id:'rated',title:'Rated work',content_rating:'suggestive'})
 const rated=load('model/SourceLibraryComic').comicFromSourceManga(detail,[],'rated-work')
 assert.equal(rated.sourceMetadata.contentRating,'suggestive');library.addComic(rated)
 const manual=library.createCustomCategory('Manual',1);const selected=group([rule('category',manual.id)])
 let disk;persistence.replaceSmartCategoriesAndPersistLibraryStore(library,{databaseForEdits:()=>({saveLocalEdits(){disk=backupExport.serializeLibraryStoreForBackup(library)}})},[selected])
 assert.equal(library.listCustomCategories().length,1,'Smart categories are absent from assignment/automation choices')
 const restored=new InMemoryLibraryStore();persistence.hydrateLibraryStoreFromJson(restored,disk)
 assert.deepEqual(clone(restored.listSmartCategories()),[selected]);assert.equal(restored.getComic('a').sourceMetadata.contentRating,'safe')
 assert.throws(()=>persistence.replaceSmartCategoriesAndPersistLibraryStore(library,{databaseForEdits:()=>({saveLocalEdits(){throw Error('disk full')}})},[]),/disk full/)
 assert.deepEqual(clone(library.listSmartCategories()),[selected])
 assert.throws(()=>library.renameCustomCategory(manual.id,'Smart'),/duplicate/)
})
test('a used preset becomes an editable category while a fresh shelf stays empty of manual categories', () => {
 const library = new InMemoryLibraryStore()
 const empty = backupExport.serializeLibraryStoreForBackup(library)
 assert.equal(persistence.readLibraryStoreDocument(empty).customCategories, undefined)
 const existing = book('existing')
 existing.categoryIds = ['favorite']
 library.addComic(existing)
 persistence.hydrateLibraryStoreFromJson(library, backupExport.serializeLibraryStoreForBackup(library))
 assert.deepEqual(clone(library.listCustomCategories().map(category => category.id)), ['favorite'])
 library.renameCustomCategory('favorite', 'Keep')
 persistence.hydrateLibraryStoreFromJson(library, backupExport.serializeLibraryStoreForBackup(library))
 assert.equal(library.listCustomCategories()[0].name, 'Keep')
 assert.equal(library.deleteCustomCategory('favorite'), true)
 persistence.hydrateLibraryStoreFromJson(library, backupExport.serializeLibraryStoreForBackup(library))
 assert.equal(library.listCustomCategories().length, 0)
 assert.equal(library.listLibraryItems(undefined, { filterCategoryId: 'all' }).length, 1)
})
test('an incoming same-name category uses one ID without losing books, privacy or smart rules', async () => {
 const { openUserDataDatabase } = load('model/UserDataDatabase')
 const { LibraryRdbStorage } = load('model/LibraryRdbStorage')
 const owner = new InMemoryLibraryStore()
 const first = owner.createCustomCategory('Reading', 100)
 const second = owner.createCustomCategory('Other device', 200)
 const filter = { ...group([rule('category', second.id)]), id: 'smart:1afed9c2-2bd0-422c-856b-4c75f9abf7d6' }
 owner.replaceSmartCategories([filter])
 owner.setCustomCategoryPrivacy(second.id, true)
 const entries = [book('first'), book('second')]
 entries[0].categoryIds = [first.id]
 entries[1].categoryIds = [second.id]
 entries.forEach(comic => owner.addComic(comic))
 const late = book('com.rumanhua.koma:/late/', 'com.rumanhua.koma')
 late.remoteResourceId = '/late/'
 owner.addComic(late)
 const db = await openUserDataDatabase({ filesDir: '/saved-category-names' })
 const storage = new LibraryRdbStorage(db)
 await storage.migrate(backupExport.createLibraryStoreBackupDocument(owner))
 db.executeSync('UPDATE shelf_categories SET name = ? WHERE category_id = ?', [first.name, second.id])
 db.executeSync('UPDATE shelf_smart_categories SET name = ? WHERE category_id = ?', [first.name, filter.id])

 const restored = new InMemoryLibraryStore()
 const service = new persistence.LibraryStorePersistenceService(restored, { loadForRestore: () => storage.read() })
 service.restore()
 assert.deepEqual(clone(restored.listCustomCategories().map(category => [category.id, category.name, category.isPrivate])),
   [[first.id, first.name, null], [second.id, first.name, true]])
 const refreshed = storage.cloudShelfEdits([], true, true)
 persistence.applyLibraryShelfSyncEdits('/saved-category-names', restored, refreshed)
 const backup = persistence.libraryStoreBackupPayload(JSON.stringify(storage.read()))
 persistence.hydrateLibraryStoreFromJson(restored, backup)
 const canonical = [first.id, second.id].sort()[0]
 assert.deepEqual(clone(restored.listCustomCategories().map(category => [category.id, category.isPrivate])), [[canonical, true]])
 for (const comic of entries) assert.deepEqual(clone(restored.getComic(comic.id).categoryIds), [canonical])
 assert.equal(restored.getComic(late.id).categoryIds, undefined)
 assert.deepEqual(clone(restored.listSmartCategories()),
   [{ ...filter, name: first.name, filters: [rule('category', canonical)] }])
 assert.throws(() => restored.createCustomCategory('Reading'), /duplicate/)

 const oldId = [first.id, second.id].find(id => id !== canonical)
 db.executeSync('INSERT INTO shelf_memberships (comic_id, category_id, category_occurrence, list_order) VALUES (?, ?, 0, 0)',
   [late.id, oldId])
 const lateRefresh = storage.cloudShelfEdits([late.id], false, false)
 persistence.applyLibraryShelfSyncEdits('/saved-category-names', restored, lateRefresh)
 assert.deepEqual(clone(restored.getComic(late.id).categoryIds), [canonical])
 assert.equal(storage.read().customCategories.length, 1)
})
test('cold start in Uncategorized reads only books with no membership and retains other classifications', async () => {
 const { openUserDataDatabase } = load('model/UserDataDatabase')
 const { LibraryRdbStorage } = load('model/LibraryRdbStorage')
 const owner = new InMemoryLibraryStore()
 const manual = owner.createCustomCategory('Manual')
 const privateCategory = owner.createCustomCategory('Private')
 owner.setCustomCategoryPrivacy(privateCategory.id, true)
 const unclassified = book('unclassified')
 const categorized = book('categorized')
 const locked = book('locked')
 categorized.categoryIds = [manual.id]
 locked.categoryIds = [privateCategory.id]
 for (const comic of [unclassified, categorized, locked]) owner.addComic(comic)

 const db = await openUserDataDatabase({ filesDir: '/uncategorized-launch' })
 const storage = new LibraryRdbStorage(db)
 await storage.migrate(backupExport.createLibraryStoreBackupDocument(owner))
 const library = new InMemoryLibraryStore()
 const service = new persistence.LibraryStorePersistenceService(library, { databaseForEdits: () => storage })
 service.restoreForLaunch(models.LIBRARY_UNCATEGORIZED_ID)
 const visible = Array.from(library.listShelfSummaries(models.LIBRARY_UNCATEGORIZED_ID), comic => comic.id)
 assert.deepEqual(visible, [unclassified.id])
 assert.deepEqual(Array.from(library.listCustomCategories(), category => category.id), [manual.id, privateCategory.id])
 const launchCategory = storage.launchShelfCategory(models.LIBRARY_UNCATEGORIZED_ID)
 assert.deepEqual(Array.from(storage.readForLaunch(launchCategory).comics, comic => comic.id), visible)
 assert.deepEqual(Array.from(library.listShelfSummaries(manual.id), comic => comic.id), [categorized.id])
 assert.deepEqual(Array.from(library.listShelfSummaries(models.LIBRARY_UNCATEGORIZED_ID), comic => comic.id), visible)
})

test('cold shelf reads the saved category and can edit or open a work without replacing its catalog', async () => {
 const { openUserDataDatabase } = load('model/UserDataDatabase')
 const { LibraryRdbStorage } = load('model/LibraryRdbStorage')
 const { ReaderRdbStorage } = load('model/ReaderRdbStorage')
 const { PersistentReaderSessionStore } = load('model/ReaderSessionStore')
 const owner = new InMemoryLibraryStore()
 const first = owner.createCustomCategory('First')
 const second = owner.createCustomCategory('Second')
 const left = book('left'), right = book('right')
 left.categoryIds = [first.id]
 right.categoryIds = [second.id]
 owner.addComic(left)
 owner.addComic(right)
 const db = await openUserDataDatabase({ filesDir: '/startup-shelf-scope' })
 const queries = []
 const port = { ...db, querySqlSync(sql, args) {
  queries.push({ sql, args })
  return db.querySqlSync(sql, args)
 } }
 const storage = new LibraryRdbStorage(port)
 const reading = new ReaderRdbStorage(port)
 await storage.migrate(backupExport.createLibraryStoreBackupDocument(owner))
 const savedPosition = { comicId: left.id, chapterId: left.chapters[1].id, pageIndex: 0, totalPages: 1,
  progressRatio: 1, completed: true, updatedAt: 12 }
 await reading.migrate({ progress: [savedPosition], sourceHistory: [], chapters: [{
  comicId: left.id, chapterId: left.chapters[0].id, isRead: true, bookmarked: true, updatedAt: 12,
 }] })
 queries.length = 0
 const live = new InMemoryLibraryStore()
 const service = new persistence.LibraryStorePersistenceService(live, {
  databaseForEdits: () => storage,
  saveMemberships(edits) { storage.saveMemberships(edits); return true },
 })
 service.restoreForLaunch(first.id)
 const reader = new PersistentReaderSessionStore({ activityDatabase: () => reading })
 const firstShelf = live.listShelfSummaries(first.id)
 assert.deepEqual(clone(firstShelf.map(work => work.id)), [left.id])
 assert.equal(firstShelf[0].chapterCatalogDeferred, true)
 assert.equal(queries.some(({ sql }) => /FROM (shelf_chapters|reader_chapter_states_all)\b/.test(sql)), false)
 assert.equal(reader.prepareShelfReadingFacts(firstShelf), true)
 assert.equal(reader.shelfChapterCount(firstShelf[0]), 2)
 assert.equal(reader.unreadChapterCount(firstShelf[0]), 1)
 const staleImportedCount = { ...firstShelf[0], chapterCount: 1 }
 assert.equal(reader.shelfChapterCount(staleImportedCount), 2)
 assert.equal(reader.unreadChapterCount(staleImportedCount), 1)
 const projectedQueries = queries.length
 assert.equal(reader.shelfResumeChapterTitle(firstShelf[0], savedPosition), left.chapters[1].title)
 assert.equal(reader.shelfResumeChapterTitle(firstShelf[0], { ...savedPosition, chapterId: 'missing' }), undefined)
 assert.equal(queries.length, projectedQueries, 'drawing shelf titles uses prepared facts without per-row reads')
 assert.equal(reader.isChapterBookmarked(left.id, left.chapters[0].id), true)
 assert.equal(persistence.editComicCategoriesAndPersistLibraryStore(live, service, [left.id], [second.id], []), 1)
 assert.equal(live.getComicSummary(left.id).chapterCatalogDeferred, true)
 assert.deepEqual(clone(live.listShelfSummaries(second.id).map(work => work.id)), [left.id, right.id])
 assert.deepEqual(clone(live.getComic(right.id).chapters), clone(right.chapters))
 assert.deepEqual(clone(storage.readWork(left.id).chapters), clone(persistence.persistComic(left).chapters))
})
test('batch editing preserves untouched mixed memberships, saves once and rolls back on failure', () => {
 const library = new InMemoryLibraryStore()
 const a = library.createCustomCategory('A'), b = library.createCustomCategory('B')
 const first = book('first')
 first.categoryIds = [a.id]
 library.addComic(first)
 library.addComic(book('second'))
 let saves = 0
 const edit = persistence.editComicCategoriesAndPersistLibraryStore
 const selected = ['first', 'second']
 const disk = new persistence.LibraryStorePersistenceService(library, { load() {}, saveMemberships() { saves++; return true } })
 assert.equal(edit(library, disk, selected, [b.id], []), 2)
 assert.deepEqual(clone(library.getComic('first').categoryIds), [a.id, b.id])
 assert.deepEqual(clone(library.getComic('second').categoryIds), [b.id])
 assert.equal(edit(library, disk, selected, [b.id], []), 0)
 assert.equal(saves, 1)
 const fullDisk = new persistence.LibraryStorePersistenceService(library, { load() {}, saveMemberships() { throw Error('disk full') } })
 assert.throws(() => edit(library, fullDisk, selected, [], [a.id, b.id]), /disk full/)
 assert.deepEqual(clone(library.getComic('first').categoryIds), [a.id, b.id])
 assert.equal(edit(library, disk, selected, [], [a.id, b.id]), 2)
 assert.equal(library.listLibraryItems(undefined, { filterCategoryId: 'all' }).length, 2)
 assert.equal(library.listLibraryItems(undefined, { filterCategoryId: b.id }).length, 0)
})
test('a new favorite saves initial memberships and emits them with the shelf addition', () => {
 const library = new InMemoryLibraryStore()
 const category = library.createCustomCategory('Manual')
 const comic = book('favorite')
 comic.remoteResourceId = 'work'
 comic.categoryIds = [category.id]
 const batches = []
 const signals = load('deviceSync/DeviceSyncSignals')
 signals.connectDeviceSyncOwnerEdits(actions => batches.push(clone(actions)), () => {}, () => {}, () => undefined)
 try {
  assert.throws(() => persistence.upsertComicAndPersistLibraryStore(library, { databaseForEdits: () => ({ saveLocalEdits() { throw Error('disk full') } }) }, comic), /disk full/)
  assert.equal(library.getComic(comic.id), undefined)
  assert.equal(batches.length, 0)
  let saves = 0
  persistence.upsertComicAndPersistLibraryStore(library, { databaseForEdits: () => ({ saveLocalEdits(image) {
   saves++
   assert.deepEqual(clone(image.works[0].categoryIds), [category.id])
  } }) }, comic)
  assert.equal(saves, 1)
  assert.deepEqual(batches, [[
   { kind: 'add-book', source: 'favorite', work: 'work' },
   { kind: 'add-member', source: 'favorite', work: 'work', category: category.id },
  ]])
 } finally {
  signals.connectDeviceSyncOwnerEdits(() => {}, () => {}, () => {}, () => undefined)
 }
})
test('tracker mapping projection publishes only committed public mappings and refreshes after backup replacement',async()=>{
 const store=new TrackerPreferencesStore({filesDir:'/smart-test'}),seen=[]
 const stop=store.subscribeMappings(()=>seen.push(clone(store.mappingSnapshot())))
 const mapping={comicId:'a',providerId:'anilist',providerTitleId:'123',mappingState:'confirmed',userConfirmed:true,createdAt:1}
 await store.saveComicMappings([mapping]);assert.equal(seen.length,1);assert.equal(store.mappingSnapshot()[0].comicId,'a')
 rdb.failNextCommit('disk full');await assert.rejects(store.saveComicMappings([]),/disk full/)
 assert.equal(seen.length,1);assert.equal(store.mappingSnapshot().length,1)
 const {BackupRestoreActivity}=load('model/BackupRestoreActivity')
 BackupRestoreActivity.beginRestore();await store.saveComicMappingsForBackupRestore([]);BackupRestoreActivity.finishRestore()
 store.invalidateMappingSnapshot();assert.equal(seen.length,2);assert.equal(store.mappingSnapshot().length,0)
 stop()
})
test('reordering smart categories persists sortOrder cleanly and rolls back on failure', async () => {
 const { openUserDataDatabase } = load('model/UserDataDatabase')
 const { LibraryRdbStorage } = load('model/LibraryRdbStorage')
 const database = await openUserDataDatabase({ filesDir: '/smart-category-reorder' })
 const rdbStorage = new LibraryRdbStorage(database)
 const store = new InMemoryLibraryStore()
 const first = { id: 'smart:11111111-1111-4111-8111-111111111111', name: 'Alpha', sortOrder: 0, createdAt: 10, updatedAt: 10, filters: [rule('downloaded')] }
 const second = { id: 'smart:22222222-2222-4222-8222-222222222222', name: 'Beta', sortOrder: 1, createdAt: 20, updatedAt: 20, filters: [rule('hasUnread')] }
 const third = { id: 'smart:33333333-3333-4333-8333-333333333333', name: 'Gamma', sortOrder: 2, createdAt: 30, updatedAt: 30, filters: [rule('started')] }
 store.replaceSmartCategories([first, second, third])
 rdbStorage.save(persistence.readLibraryStoreDocument(backupExport.serializeLibraryStoreForBackup(store)))
 const service = new persistence.LibraryStorePersistenceService(store, {
  load() {},
  databaseForEdits() { return rdbStorage },
 })
 assert.equal(persistence.moveSmartCategoryAndPersistLibraryStore(store, service, third.id, first.id), true)
 assert.deepEqual(clone(store.listSmartCategories().map(item => [item.id, item.sortOrder])),
  [[third.id, 0], [first.id, 1], [second.id, 2]])
 assert.deepEqual(clone(rdbStorage.readForLaunch('all').smartCategories.map(item => [item.id, item.sortOrder])),
  [[third.id, 0], [first.id, 1], [second.id, 2]])
 const failing = new persistence.LibraryStorePersistenceService(store, {
  load() {},
  databaseForEdits() { return { saveLocalEdits() { throw Error('disk full') } } },
 })
 assert.throws(() => persistence.moveSmartCategoryAndPersistLibraryStore(store, failing, first.id, third.id), /disk full/)
 assert.deepEqual(clone(store.listSmartCategories().map(item => item.id)), [third.id, first.id, second.id])
})
