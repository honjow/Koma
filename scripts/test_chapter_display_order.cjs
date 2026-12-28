// Executes the chapter component's logic and event callbacks. Native menu
// rendering and Repeat transition timing are checked on device.
const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const base = path.join(__dirname, '../entry/src/main/ets')
const source = fs.readFileSync(path.join(base, 'components/ChapterListSection.ets'), 'utf8')
  .replace('export struct ChapterListSection', 'export class ChapterListSection')
const tree = ts.createSourceFile('chapter.ts', source, ts.ScriptTarget.Latest, true)
const owner = tree.statements.find(n => ts.isClassDeclaration(n) && n.name?.text === 'ChapterListSection')
const names = ['sortedChapterList', 'filteredChapterList', 'setSortBasis', 'setSortDirection',
  'resetSort', 'isCustomSortSelection', 'resetFilters', 'normalizeMetadataValue', 'selectedIdsInFilter',
  'reportDisplayOrder', 'storageSortDirection', 'sortLabel', 'sortBasisLabel', 'filterButtonLabel', 'needsCompactSort',
  'filterValue', 'filterOptionLabel', 'filterDimension', 'formatLanguage', 'rebuildDataSource',
  'ensureMetadataFiltersAvailable', 'setFilter', 'setCategoryFilter', 'categorySelected', 'removeFilterTag',
  'tagGeneration', 'retireTag', 'tagCurrent', 'filterChoiceSelected',
  'setChapterSelected', 'restorePreferences', 'filterChoiceUsesMenu', 'filterOptionsPreview',
  'runChapterRowAction', 'openChapterMenuFromLongPress', 'isPendingDownload']
const methods = owner.members.filter(n => ts.isMethodDeclaration(n) && names.includes(n.name.getText(tree)))
const batchScope = tree.statements.find(n => ts.isEnumDeclaration(n) && n.name.text === 'ChapterBatchScope')
const menuBuilders = owner.members.filter(n => ts.isMethodDeclaration(n) &&
  ['ReadStateMenu', 'ChapterDownloadMenu'].includes(n.name.getText(tree)))
const menuSource = menuBuilders.map(n => n.getText(tree).replace(/@Builder\s+/, '').replace(/Menu\(\)\s*\{/, '{'))
  .join('\n')
const getterNames = ['sortedChapters', 'sortedChapterIds', 'catalogDirection', 'defaultSortDirection',
  'retainedFilterCatalog', 'availableEditions', 'hasEditionFilter', 'availableCategories', 'hasCategoryFilter', 'chapterVariantOptions',
  'filterDimensions', 'activeFilterTags', 'activeFilterCount', 'showOrganizeAction', 'compactSortLabel', 'sortedChapterIdSet']
const getters = owner.members.filter(n => ts.isGetAccessorDeclaration(n) && getterNames.includes(n.name.getText(tree)))
const chapterConstants = tree.statements.filter(n => ts.isVariableStatement(n) &&
  n.declarationList.declarations.some(d => ['CHAPTER_FILTER_CATEGORIES', 'CHAPTER_FILTER_EDITIONS', 'CHAPTER_FILTER_ICON_SIZE']
    .includes(d.name.getText(tree))))
const presentation = tree.statements.find(n => ts.isClassDeclaration(n) && n.name?.text === 'ChapterListPresentation')
const presentationSource = presentation.getText(tree).replace(/@(?:ObservedV2|Trace)\s+/g,'')
const motionSource = fs.readFileSync(path.join(base, 'state/LibraryMotion.ets'), 'utf8')
  .replace(/^import .*$/gm, '').replace(/@(?:ObservedV2|Trace)\s+/g, '')
const model = fs.readFileSync(path.join(base, 'model/MangaDetailModels.ets'), 'utf8')
const modelTree = ts.createSourceFile('models.ts', model, ts.ScriptTarget.Latest, true)
const enums = modelTree.statements.filter(n => ts.isEnumDeclaration(n) && ['ChapterSortBasis','ChapterSortDirection'].includes(n.name.text))
const js = ts.transpileModule(enums.map(n=>n.getText(modelTree)).join('\n') + '\n' +
  batchScope.getText(tree) + '\n' + chapterConstants.map(n => n.getText(tree)).join('\n') + '\n' + motionSource + '\n' +
  presentationSource + '\nclass Owner {' +
  getters.map(n => n.getText(tree).replace(/@Computed\s+/g,'')).join('\n') +
  methods.map(n => n.getText(tree).replace(/@Monitor\([^)]*\)\s+/g,'')).join('\n') + '\n' + menuSource +
  '} exports.make=()=>{ const o=new Owner();o.presentation=new ChapterListPresentation();return o };',
  {compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020}}).outputText
const exported = {}
const comparison = {}
const comparatorSource = fs.readFileSync(path.join(base, 'model/ChapterSortOrder.ets'), 'utf8')
const comparatorJs = ts.transpileModule(comparatorSource, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
}).outputText
new Function('exports', comparatorJs)(comparison)
const readFilter = {ALL:'all',UNREAD:'unread',READ:'read',DOWNLOADED:'downloaded'}
const chronology = {}
new Function('exports', ts.transpileModule(fs.readFileSync(path.join(base, 'model/SourceChapterChronology.ets'), 'utf8'), {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
}).outputText)(chronology)
const strings = Object.fromEntries(JSON.parse(fs.readFileSync(
  path.join(base, '../resources/en_US/element/string.json'), 'utf8')).string.map(item => [item.name, item.value]))
const fontWeight = { Medium: '500' }
function loadThemeModule(file, dependencies) {
  const moduleExports = {}
  const compiled = ts.transpileModule(fs.readFileSync(path.join(base, 'theme', file), 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
  }).outputText
  new Function('exports', 'require', '$r', 'FontWeight', compiled)(moduleExports, id => {
    if (Object.hasOwn(dependencies, id)) return dependencies[id]
    throw new Error(`Unexpected theme dependency ${id}`)
  }, name => name, fontWeight)
  return moduleExports
}
const { ThemeConstants } = loadThemeModule('ThemeConstants.ets', { '../state/AppearanceState': {} })
const { KomaChipSize, komaTagWidth } = loadThemeModule('KomaChipSize.ets', {
  './ThemeConstants': { ThemeConstants }, '@kit.ArkUI': {},
})
const menuActions = new Map()
let downloadRouteOpens = 0
new Function('exports', 'ChapterReadFilter', 'compareChapterSort', 'sourceCatalogDirection', 'UIUtils',
  'filterChapterMetadata', 'projectReaderChapterOrder', 's', 'chapterCategoryLabel', 'chapterEditionLabel',
  'ThemeConstants', 'FontWeight', 'KomaChipSize', 'komaTagWidth', 'ChapterListPreferencesStore',
  'previousUnreadChapterIds', 'MenuItem', 'RouterHelper', 'playLongPressHaptic', js)(
  exported, readFilter, comparison.compareChapterSort, chronology.sourceCatalogDirection, { getTarget: value => value },
  (...args) => reading.filterChapterMetadata(...args), (...args) => reading.projectReaderChapterOrder(...args),
  key => strings[key], category => strings['chapter_organize_category_' + category],
  edition => strings['chapter_organize_edition_' + edition],
  ThemeConstants, fontWeight, KomaChipSize, komaTagWidth, class {
    constructor(context) {
      this.context = context
    }
    load() {
      return { sortBasis: 'source_order', sortDirection: 'forward', readFilter: 'all', languageFilter: '',
        groupFilter: '', bookmarkFilter: 'all', ...this.context?.chapterListPreferences }
    }
  }, (...args) => reading.previousUnreadChapterIds(...args), ({ content }) => {
    const item = {
      enabled: () => item,
      onClick: action => menuActions.set(content, action),
    }
    return item
  }, { pushDownloads: () => { downloadRouteOpens += 1 } }, () => {})
const SOURCE='source_order', NUMBER='chapter_number', UPLOAD='upload_date', NAME='name', FORWARD='forward', REVERSE='reverse'
const reading = {}
new Function('exports', 'require', ts.transpileModule(
  fs.readFileSync(path.join(base, 'model/ReaderChapterSequence.ets'), 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
  }).outputText)(reading, id => {
    if (id === './ChapterSortOrder') return comparison
    throw new Error(`Unexpected runtime dependency ${id}`)
  })
function make(chapters) {
  const o=exported.make();o.chapters=chapters
  o.tagGenerations = new Map()
  o.languageState={effectiveLocale:'zh-CN'}
  o.presentation.selectedChapterIds = new Set()
  o.onDisplayOrderChange = () => {}
  o.catalogResolved = true
  o.savePreferences=()=>{} // Persistence is exercised by its store contract, not this projection test.
  return o
}
const chapter=(id,chapterNumber,extra={})=>Object.freeze({id,title:id,chapterNumber,isRead:false,isDownloaded:false,...extra})

function rowClicks(ownerInstance, builderName, row) {
  const builder = owner.members.find(n => ts.isMethodDeclaration(n) && n.name.getText(tree) === builderName)
  const callbacks = []
  function visit(node) {
    if (ts.isCallExpression(node) && ts.isPropertyAccessExpression(node.expression) &&
      node.expression.name.text === 'onClick') {
      const callback = node.arguments[0].getText(tree)
      const compiled = ts.transpileModule(`return (${callback});`, {
        compilerOptions: { target: ts.ScriptTarget.ES2020 },
      }).outputText
      callbacks.push(new Function('ri', 'tag', compiled).call(ownerInstance, { item: row }, row))
    }
    ts.forEachChild(node, visit)
  }
  visit(builder)
  return callbacks
}
for(const [label,chapters,numericForward] of [
  ['no numbers',[chapter('third'),chapter('first'),chapter('second')],['third','first','second']],
  ['duplicate numbers',[chapter('a',8),chapter('b',8),chapter('c',2)],['c','a','b']],
  ['mixed numbers',[chapter('noticeA'),chapter('two',2),chapter('noticeB'),chapter('nine',9)],['noticeA','noticeB','two','nine']],
  ['numbered',[chapter('two',2),chapter('zero',0),chapter('ten',10)],['zero','two','ten']],
  ['empty',[],[]],['one',[chapter('only')],['only']],
  ['nonfinite metadata',[chapter('nan',NaN),chapter('inf',Infinity),chapter('one',1)],['nan','inf','one']],
])test(label+': source order is independent of numbers; both modes reverse every entry without mutating the catalog',()=>{
  const input=Object.freeze(chapters.slice()),o=make(input),ids=()=>o.sortedChapters.map(c=>c.id)
  assert.deepEqual(ids(),input.map(c=>c.id))
  o.setSortDirection(REVERSE);assert.deepEqual(ids(),input.map(c=>c.id).reverse())
  o.setSortBasis(NUMBER);assert.equal(o.presentation.sortDirection,REVERSE)
  assert.deepEqual(ids(),numericForward.slice().reverse())
  o.setSortDirection(FORWARD);assert.deepEqual(ids(),numericForward)
  o.setSortDirection(REVERSE);o.setSortDirection(FORWARD);assert.deepEqual(ids(),numericForward)
  assert.deepEqual(o.chapters,input);for(const item of o.sortedChapters)assert.ok(input.includes(item))
})
test('default is source order, forward; reselecting current options does not create reset state',()=>{
  const o=make([chapter('a'),chapter('b')]);assert.equal(o.presentation.sortBasis,SOURCE);assert.equal(o.presentation.sortDirection,FORWARD)
  assert.equal(o.isCustomSortSelection(),false);o.setSortBasis(SOURCE);o.setSortDirection(FORWARD)
  assert.equal(o.isCustomSortSelection(),false)
  o.setSortBasis(NUMBER);o.setSortDirection(REVERSE);assert.equal(o.isCustomSortSelection(),true);o.resetSort()
  assert.equal(o.presentation.sortBasis,SOURCE);assert.equal(o.presentation.sortDirection,FORWARD);assert.equal(o.isCustomSortSelection(),false)
})
test('filters and batch actions use the same reversed chapter identities without modifying reading state',()=>{
  const input=[chapter('a',undefined,{isRead:true,language:'zh'}),chapter('b',undefined,{language:'en'}),
    chapter('c',undefined,{language:'zh'}),chapter('d',undefined,{language:'zh'})]
  const o=make(input);o.presentation.readFilter='unread';o.presentation.languageFilter='zh';o.presentation.selectedChapterIds=new Set(['c','d','a'])
  let displayed
  o.onDisplayOrderChange = chapters => { displayed = chapters.map(chapter => chapter.id) }
  o.setSortDirection(REVERSE);o.reportDisplayOrder();assert.deepEqual(displayed,['d','c']);assert.deepEqual(o.selectedIdsInFilter(),['d','c'])
  o.setSortDirection(FORWARD);o.reportDisplayOrder();assert.deepEqual(displayed,['c','d']);assert.equal(input[0].isRead,true)
})
test('upload date and localized name sort the view without changing the source list',()=>{
  // The user requested the four Mihon sort choices in place of the old two-choice baseline.
  const input=Object.freeze([chapter('b',2,{title:'猫',dateUpload:300}),chapter('a',1,{title:'狗',dateUpload:500}),
    chapter('c',3,{title:'猪'})])
  const o=make(input), ids=()=>o.sortedChapters.map(c=>c.id)
  o.setSortBasis(UPLOAD);assert.deepEqual(ids(),['c','b','a'])
  o.setSortDirection(REVERSE);assert.deepEqual(ids(),['a','b','c'])
  o.setSortBasis(NAME);assert.deepEqual(ids(),['c','b','a'])
  o.setSortDirection(FORWARD);assert.deepEqual(ids(),['a','b','c'])
  o.setSortBasis(SOURCE);assert.deepEqual(ids(),['b','a','c'])
  assert.equal(o.chapters,input)
})
test('new catalogs are projected through the current mode and direction without a separate mutable sorted copy',()=>{
  const o=make([chapter('old')]);o.setSortDirection(REVERSE)
  o.chapters=[chapter('first'),chapter('second'),chapter('third')]
  assert.deepEqual(o.sortedChapters.map(c=>c.id),['third','second','first'])
})

test('newest-first source records retain their view while menu ascending follows source positions, including unnumbered entries',()=>{
  const rows=[chapter('334',334,{readingOrder:2,readingGroup:'catalog'}),
    chapter('profile',undefined,{readingOrder:1,readingGroup:'catalog'}),
    chapter('001',1,{readingOrder:0,readingGroup:'catalog'})]
  const o=make(rows),ids=()=>o.sortedChapters.map(c=>c.id)
  assert.equal(o.storageSortDirection(o.presentation.sortDirection),REVERSE)
  assert.deepEqual(ids(),['334','profile','001'])
  o.setSortDirection(o.storageSortDirection(FORWARD))
  assert.deepEqual(ids(),['001','profile','334'])
  o.setSortBasis(NUMBER)
  assert.equal(o.storageSortDirection(o.presentation.sortDirection),FORWARD)
  o.setSortBasis(SOURCE)
  assert.deepEqual(ids(),['001','profile','334'])
  assert.equal(o.chapters,rows)
})

test('changing sort basis preserves the selected semantic direction; chapter numbers cannot override declared positions',()=>{
  const rows=[chapter('new',1,{readingOrder:1,readingGroup:'catalog'}),
    chapter('old',9,{readingOrder:0,readingGroup:'catalog'})]
  const o=make(rows)
  assert.equal(chronology.sourceCatalogDirection(rows),'newest_first')
  o.setSortBasis(NUMBER)
  assert.equal(o.presentation.sortDirection,REVERSE)
  assert.deepEqual(o.sortedChapters.map(c=>c.id),['old','new'])
  o.setSortBasis(SOURCE)
  assert.equal(o.presentation.sortDirection,FORWARD)
  assert.deepEqual(o.sortedChapters.map(c=>c.id),['new','old'])
  assert.equal(chronology.sourceCatalogDirection([chapter('numbered',10),chapter('lower',1)]),undefined)
})

test('oldest-first catalogs reset to chronological descending while saved raw-array choices remain selectable',()=>{
  const o=make([chapter('profile',undefined,{readingOrder:0,readingGroup:'catalog'}),
    chapter('001',1,{readingOrder:1,readingGroup:'catalog'})])
  o.sourceOrder='oldest_first'
  assert.equal(o.defaultSortDirection,REVERSE)
  assert.equal(o.isCustomSortSelection(),true)
  o.resetSort()
  assert.deepEqual(o.sortedChapters.map(c=>c.id),['001','profile'])
  assert.equal(o.storageSortDirection(o.presentation.sortDirection),REVERSE)
  assert.equal(o.isCustomSortSelection(),false)
  o.setSortDirection(o.storageSortDirection(FORWARD))
  assert.deepEqual(o.sortedChapters.map(c=>c.id),['profile','001'])
})

// User decision: the picker uses the reading basis forward, independently of the detail display.
test('reader picker and neighbors share all four forward bases regardless of detail reversal',()=>{
  const rows=Object.freeze([
    chapter('last',2,{title:'A',dateUpload:200,readingOrder:2,readingGroup:'catalog',continuationEligible:true}),
    chapter('extra',undefined,{title:'C',dateUpload:300,readingOrder:1,readingGroup:'catalog',continuationEligible:true}),
    chapter('first',1,{title:'B',dateUpload:100,readingOrder:0,readingGroup:'catalog',continuationEligible:true}),
  ])
  for(const basis of [SOURCE,NUMBER,UPLOAD,NAME]){
    const sort=basis===SOURCE?undefined:{basis,locale:'en'}
    const expected=reading.continuationChapterIds(rows,'first',true,sort)
    const ids=()=>reading.readerChapterPickerChapters(rows,'newest_first',sort).map(c=>c.id)
    for(const catalog of [rows,rows.slice().reverse()]){
      const navigation=reading.readerChapterNavigation(catalog,'first','newest_first',sort)
      assert.deepEqual(navigation.chapterIds,expected)
      assert.deepEqual(navigation.continuationChapterIds,expected)
      assert.notEqual(navigation.chapterIds,navigation.continuationChapterIds)
    }
    assert.equal(reading.readerChapterNavigation(rows,undefined,'newest_first',sort).continuationChapterIds,undefined)
    const o=make(rows);o.setSortBasis(basis)
    for(const direction of [FORWARD,REVERSE]){
      o.setSortDirection(direction)
      assert.deepEqual(ids(),expected,`${basis}/${direction}`)
    }
  }
  assert.deepEqual(rows.map(c=>c.id),['last','extra','first'])
})

test('reader picker keeps all editions and locked entries while each independent stream runs forward',()=>{
  const rows=Object.freeze([
    chapter('a2',2,{readingOrder:1,readingGroup:'a'}),chapter('locked',undefined,{continuationEligible:false}),
    chapter('a1',1,{readingOrder:0,readingGroup:'a'}),
    chapter('b2',2,{readingOrder:1,readingGroup:'b'}),chapter('b1',1,{readingOrder:0,readingGroup:'b'}),
  ])
  assert.deepEqual(reading.readerChapterPickerChapters(rows).map(c=>c.id),['a1','locked','a2','b1','b2'])
  const navigation=reading.readerChapterNavigation(rows.map(c=>({...c,continuationEligible:c.id!=='locked'})),'a1')
  assert.deepEqual(navigation.chapterIds,['a1','locked','a2','b1','b2'])
  assert.deepEqual(navigation.continuationChapterIds,['a1','a2'])
  const variants=[chapter('v2',2,{readingOrder:1,readingGroup:'g1',readingVariantSequence:'zh'}),
    chapter('v1b',1,{readingOrder:0,readingGroup:'g2',readingVariantSequence:'zh'}),
    chapter('v1a',1,{readingOrder:0,readingGroup:'g1',readingVariantSequence:'zh'})]
  assert.deepEqual(reading.readerChapterPickerChapters(variants).map(c=>c.id),['v1b','v1a','v2'])
  assert.equal(reading.readerChapterPickerChapters(rows).length,rows.length)
})

test('editions compose with the ordinary chapter filters and reset when requested', () => {
  const rows = [chapter('one', 1), chapter('notice', 2), chapter('volume', 3, { isRead: true })]
  const o = make(rows)
  assert.equal(o.hasEditionFilter, false)
  o.confirmedOrder = {
    rank: () => undefined,
    availableEditions: () => ['serial', 'tankobon'],
    edition: id => id === 'volume' ? 'tankobon' : undefined,
  }
  assert.equal(o.hasEditionFilter, true)
  o.setFilter('edition', 'serial')
  assert.deepEqual(o.sortedChapters.map(row => row.id), ['one', 'notice'])
  o.setFilter('edition', 'tankobon')
  assert.deepEqual(o.sortedChapters.map(row => row.id), ['volume'])
  o.presentation.readFilter = readFilter.UNREAD
  assert.deepEqual(o.sortedChapters, [])
  o.resetFilters()
  assert.equal(o.activeFilterCount, 0)
  assert.deepEqual(o.sortedChapters, rows)
})

test('six independent facets keep complete options, update the same selection intersection and clear one condition', () => {
  const rows = [
    chapter('extra', 3, { isBookmarked: true, language: 'zh', scanlator: '連載' }),
    chapter('notice', 2, { isBookmarked: true, language: 'zh', scanlator: '連載' }),
    chapter('volume', 1, { isBookmarked: true, language: 'en', scanlator: '單行本', isRead: true }),
  ]
  const o = make(rows)
  o.chapterOrderAvailable = true
  assert.deepEqual(o.filterDimensions.map(dimension => dimension.kind), ['reading', 'bookmark', 'language', 'group'])
  o.confirmedOrder = {
    hasCustomSequence: () => false,
    availableEditions: () => ['serial', 'tankobon'],
    availableCategories: () => ['main', 'notice', 'extra'],
    category: id => id === 'volume' ? 'main' : id,
    edition: id => id === 'volume' ? 'tankobon' : 'serial',
  }
  const choices = {
    reading: ['', 'unread', 'read', 'downloaded'], bookmark: ['', 'bookmarked', 'unbookmarked'],
    category: ['', 'main', 'extra', 'notice'], edition: ['', 'serial', 'tankobon'],
    language: ['', 'en', 'zh'], group: ['', '單行本', '連載'],
  }
  const options = () => Object.fromEntries(o.filterDimensions.map(dimension =>
    [dimension.kind, dimension.options.map(option => option.value)]))
  const selected = { reading: 'unread', bookmark: 'bookmarked', category: 'extra', edition: 'serial',
    language: 'zh', group: '連載' }
  assert.deepEqual(options(), choices)
  let published
  o.onDisplayOrderChange = chapters => { published = chapters.map(chapter => chapter.id) }
  for (const [kind, value] of Object.entries(selected)) o.setFilter(kind, value)
  assert.deepEqual(published, ['extra'])
  assert.equal(o.activeFilterCount, 6)
  assert.deepEqual(o.activeFilterTags.map(tag => tag.kind), Object.keys(selected))
  o.presentation.selectedChapterIds = new Set(['extra', 'notice'])
  o.setFilter('edition', 'tankobon')
  assert.deepEqual(published, [])
  assert.deepEqual([...o.presentation.selectedChapterIds], [])
  assert.deepEqual(options(), choices)
  assert.equal(o.showOrganizeAction, true)
  o.presentation.selectionMode = true
  assert.equal(o.showOrganizeAction, false)
  o.presentation.selectionMode = false
  o.setFilter('edition', '')
  assert.deepEqual(published, ['extra'])
  assert.equal(o.activeFilterCount, 5)
  for (const [kind, value] of Object.entries(selected)) {
    if (kind === 'category') assert.deepEqual(o.presentation.categoryFilters, [value])
    else assert.equal(o.filterValue(kind), kind === 'edition' ? '' : value)
  }
  o.setSortBasis(NAME)
  o.resetFilters()
  assert.equal(o.activeFilterCount, 0)
  assert.equal(o.presentation.sortBasis, NAME)
  assert.deepEqual(published, rows.map(row => row.id))
  o.setFilter('category', 'notice')
  o.confirmedOrder = undefined
  o.rebuildDataSource()
  assert.deepEqual(o.presentation.categoryFilters, [])
})

test('source remains newest-first for category-only records, compact labels preserve direction and menu basis', () => {
  const rows = [chapter('new', 3), chapter('mid', 2), chapter('old', 1)]
  const o = make(rows)
  o.sourceOrder = 'newest_first'
  o.chapterOrderAvailable = true
  o.confirmedOrder = { hasCustomSequence: () => false, rank: () => undefined }
  assert.equal(o.sortLabel(), 'Source · Descending')
  assert.deepEqual(o.sortedChapters, rows)
  o.confirmedOrder = { hasCustomSequence: () => true, rank: id => ['old', 'new', 'mid'].indexOf(id) }
  assert.equal(o.sortBasisLabel(SOURCE), 'chapter_list_sort_custom')
  assert.equal(o.sortLabel(), 'Custom · Descending')
  assert.equal(o.sortLabel(true), 'Custom ↓')
  assert.deepEqual(o.sortedChapters.map(row => row.id), ['mid', 'new', 'old'])
  o.getUIContext = () => ({
    px2vp: px => px,
    getMeasureUtils: () => ({ measureText: ({ textContent }) => textContent.length * 8 }),
  })
  o.toolbarWidth = 400
  assert.equal(o.compactSortLabel, false)
  o.toolbarWidth = 235
  assert.equal(o.compactSortLabel, true)
  o.chapters = []
  assert.equal(o.showOrganizeAction, false)
})


test('categories unite before intersecting other facets, and each tag only removes its own category', () => {
  const values = { main: 'main', extra: 'extra', notice: 'notice', read: 'extra' }
  const rows = [chapter('main', 1, { readingOrder: 0, readingGroup: 'catalog' }),
    chapter('notice', 2, { readingOrder: 1, readingGroup: 'catalog' }),
    chapter('extra', 3, { readingOrder: 2, readingGroup: 'catalog' }),
    chapter('read', 4, { readingOrder: 3, readingGroup: 'catalog', isRead: true })]
  const o = make(rows)
  o.confirmedOrder = { category: id => values[id], availableCategories: () => ['main', 'extra', 'notice'] }
  let displayed
  o.onDisplayOrderChange = chapters => { displayed = chapters.map(ch => ch.id) }
  o.setFilter('reading', 'unread')
  o.setFilter('category', 'main')
  o.setFilter('category', 'extra')
  assert.deepEqual(displayed, ['main', 'extra'])
  assert.equal(o.activeFilterCount, 3)
  o.presentation.selectionMode = true
  o.setChapterSelected('notice', true)
  o.setChapterSelected('main', true)
  o.setChapterSelected('extra', true)
  assert.deepEqual(o.selectedIdsInFilter(), ['main', 'extra'])
  const tag = o.activeFilterTags.find(tag => tag.kind === 'category' && tag.value === 'main')
  o.removeFilterTag(tag)
  o.removeFilterTag(tag)
  assert.deepEqual(displayed, ['extra'])
  assert.deepEqual(o.selectedIdsInFilter(), ['extra'])
  assert.deepEqual(o.presentation.categoryFilters, ['extra'])
  o.setFilter('category', 'extra')
  assert.equal(o.categorySelected(''), true)
  assert.deepEqual(displayed, ['main', 'notice', 'extra'])
  o.setFilter('category', 'main')
  o.setFilter('category', 'extra')
  o.setFilter('category', '')
  assert.equal(o.filterValue('reading'), 'unread')
  assert.deepEqual(displayed, ['main', 'notice', 'extra'])
})

test('a partial directory keeps confirmed category matches and never sends unknown rows to batch', () => {
  const o = make([chapter('main'), chapter('extra'), chapter('notice')])
  const order = categories => ({ category: id => id, availableCategories: () => categories })
  o.confirmedOrder = order(['main', 'extra', 'notice'])
  o.rebuildDataSource()
  let displayed
  o.onDisplayOrderChange = chapters => { displayed = chapters.map(ch => ch.id) }
  o.setFilter('category', 'extra')
  assert.deepEqual(displayed, ['extra'])
  o.presentation.selectionMode = true
  o.setChapterSelected('extra', true)
  o.catalogResolved = false
  o.confirmedOrder = undefined
  o.chapters = [chapter('main'), chapter('extra'), chapter('notice'), chapter('unknown')]
  o.rebuildDataSource()
  o.reportDisplayOrder()
  assert.deepEqual(displayed, ['extra'])
  assert.deepEqual(o.selectedIdsInFilter(), ['extra'])
  assert.deepEqual(o.activeFilterTags.map(tag => tag.value), ['extra'])
  assert.deepEqual(o.filterDimensions.find(group => group.kind === 'category').options.map(option => option.value),
    ['', 'main', 'extra', 'notice'])
  o.setFilter('category', 'main')
  assert.deepEqual(displayed, ['main', 'extra'])
  o.setFilter('bookmark', 'bookmarked')
  assert.deepEqual(displayed, [])
  o.confirmedOrder = order(['main', 'notice'])
  o.catalogResolved = true
  o.chapters = [chapter('main'), chapter('notice')]
  o.rebuildDataSource()
  assert.deepEqual(o.presentation.categoryFilters, ['main'])
  assert.equal(o.filterValue('bookmark'), 'bookmarked')
  o.setFilter('bookmark', '')
  assert.deepEqual(displayed, ['main'])
})


test('edition filters keep the same batch range during a partial refresh, alone or with categories', () => {
  const rows = [chapter('a'), chapter('b'), chapter('c')]
  const o = make(rows)
  const order = {
    availableEditions: () => ['serial', 'tankobon'],
    edition: id => id === 'b' ? 'tankobon' : undefined,
    availableCategories: () => ['main', 'extra'],
    category: id => id === 'c' ? 'main' : 'extra',
  }
  o.confirmedOrder = order
  o.rebuildDataSource()
  const ids = chapters => chapters.map(row => row.id)
  let displayed
  o.onDisplayOrderChange = chapters => { displayed = ids(chapters) }
  o.setFilter('edition', 'tankobon')
  assert.deepEqual(displayed, ['b'])
  o.setFilter('category', 'extra')
  assert.deepEqual(displayed, ['b'])
  o.catalogResolved = false
  o.confirmedOrder = undefined
  o.chapters = rows.concat(chapter('unknown'))
  o.rebuildDataSource()
  o.reportDisplayOrder()
  assert.deepEqual(displayed, ['b'])
  assert.deepEqual(o.activeFilterTags.map(tag => tag.value), ['extra', 'tankobon'])
  o.setFilter('category', '')
  assert.deepEqual(displayed, ['b'])
  assert.deepEqual(o.activeFilterTags.map(tag => tag.value), ['tankobon'])
  o.setFilter('edition', 'serial')
  assert.deepEqual(displayed, ['a', 'c'])
  o.setFilter('edition', 'tankobon')
  o.catalogResolved = true
  o.confirmedOrder = order
  o.rebuildDataSource()
  o.reportDisplayOrder()
  assert.deepEqual(displayed, ['b'])
  o.resetFilters()
  assert.deepEqual(displayed, ['a', 'b', 'c', 'unknown'])
})


test('a reused route discards old category filters when the work identity changes', () => {
  const o = make([chapter('main'), chapter('extra')])
  o.comicId = 'old'
  o.presentation.comicId = 'old'
  o.confirmedOrder = { availableCategories: () => ['main', 'extra'], category: id => id }
  o.getUIContext = () => ({ getHostContext: () => ({}) })
  o.rebuildDataSource()
  o.setFilter('category', 'extra')
  o.restorePreferences()
  assert.deepEqual(o.presentation.categoryFilters, ['extra'])
  o.comicId = 'new'
  o.restorePreferences()
  assert.deepEqual(o.presentation.categoryFilters, [])
})

test('saved language and group remain separately clearable when the catalog shrinks to one option', () => {
  const zh = chapter('zh', 1, { language: 'zh', scanlator: 'A' })
  const en = chapter('en', 2, { language: 'en', scanlator: 'B' })
  const plain = chapter('plain', 3)
  const o = make([zh, en, plain])
  o.comicId = 'work'
  o.getUIContext = () => ({ getHostContext: () => ({
    chapterListPreferences: { languageFilter: 'zh', groupFilter: 'A', readFilter: 'unread', sortDirection: REVERSE },
  }) })
  o.restorePreferences()
  const options = () => Object.fromEntries(o.filterDimensions
    .filter(dimension => dimension.kind === 'language' || dimension.kind === 'group')
    .map(dimension => [dimension.kind, dimension.options.map(option => option.value)]))
  assert.deepEqual(options(), { language: ['', 'en', 'zh'], group: ['', 'A', 'B'] })

  o.chapters = [zh, plain]
  o.rebuildDataSource()
  assert.deepEqual(options(), { language: ['', 'zh'], group: ['', 'A'] })
  assert.deepEqual(o.sortedChapterIds, ['zh'])

  // A partial directory can show only the clear choice without retiring a persisted value.
  o.catalogResolved = false
  o.chapters = [plain]
  o.rebuildDataSource()
  assert.deepEqual([o.filterValue('language'), o.filterValue('group')], ['zh', 'A'])
  assert.deepEqual(options(), { language: [''], group: [''] })

  o.catalogResolved = true
  o.chapters = [zh, plain]
  o.rebuildDataSource()
  o.setFilter('language', '')
  assert.deepEqual(options(), { group: ['', 'A'] })
  assert.equal(o.filterValue('group'), 'A')
  o.setFilter('group', '')
  assert.deepEqual(options(), {})
  assert.deepEqual(o.sortedChapterIds, ['plain', 'zh'])

  o.setFilter('language', 'zh')
  o.setFilter('group', 'A')
  o.chapters = [en, chapter('no-language', 4, { scanlator: 'A' })]
  o.rebuildDataSource()
  assert.equal(o.filterValue('language'), '')
  assert.equal(o.filterValue('group'), 'A')
  assert.deepEqual(o.sortedChapterIds, ['no-language'])
  assert.equal(o.filterValue('reading'), 'unread')
  assert.equal(o.presentation.sortDirection, REVERSE)
})

test('chapter row buttons reject a filtered-out row still mounted for its departure animation', () => {
  const row = chapter('a', 1, { scanlator: 'A' })
  const o = make([row, chapter('b', 2, { scanlator: 'B' })])
  o.readStateMenuChapterId = ''
  o.downloadMenuChapterId = ''
  o.downloadActionsAvailable = true
  const downloads = []
  o.onDownloadChapter = id => downloads.push(id)
  const [more] = rowClicks(o, 'ChapterRowActions', row)
  const [statusMenu, download] = rowClicks(o, 'ChapterDownloadAction', row)
  more()
  statusMenu()
  download()
  assert.deepEqual([o.readStateMenuChapterId, o.downloadMenuChapterId, downloads], ['a', 'a', ['a']])

  o.readStateMenuChapterId = ''
  o.downloadMenuChapterId = ''
  o.setFilter('group', 'B')
  more()
  statusMenu()
  download()
  o.openChapterMenuFromLongPress('a')
  o.presentation.selectionMode = true
  o.setChapterSelected('a', true)
  assert.deepEqual([o.readStateMenuChapterId, o.downloadMenuChapterId, downloads, o.selectedIdsInFilter()],
    ['', '', ['a'], []])
})

test('open chapter menus recheck the filter and selection mode before sending any action', () => {
  const earlier = chapter('earlier', 1, { scanlator: 'A', localReadingIndex: 0 })
  const row = chapter('target', 2, { scanlator: 'B', localReadingIndex: 1, downloadStatus: 'failed' })
  const o = make([earlier, row])
  o.getUIContext = () => ({})
  o.serverWork = true
  o.serverDownloadable = true
  o.serverDownloads = new Map([['target', true]])
  o.chapterCommentsAvailable = true
  o.downloadActionsAvailable = true
  const events = []
  for (const name of ['onServerDownload', 'onChapterComments', 'onBookmarkChapter', 'onMarkChapterReadState',
    'onMarkFilteredChaptersReadState', 'onExportChapter', 'onRemoveChapterDownload', 'onDownloadChapter']) {
    o[name] = (...args) => events.push([name, ...args])
  }
  o.setFilter('group', 'B')
  menuActions.clear()
  downloadRouteOpens = 0
  o.ReadStateMenu({ item: row })
  o.ChapterDownloadMenu({ item: row })
  const actions = [...menuActions.values()]
  menuActions.get(strings.chapter_list_menu_mark_previous_read)()
  menuActions.get(strings.common_retry)()
  menuActions.clear()
  o.ChapterDownloadMenu({ item: { ...row, downloadStatus: 'queued' } })
  menuActions.get(strings.downloads_cancel_task)()
  actions.push(...menuActions.values())
  assert.deepEqual(events, [
    ['onMarkFilteredChaptersReadState', ['earlier'], true, 'previous'],
    ['onDownloadChapter', 'target'],
    ['onRemoveChapterDownload', 'target', true],
  ])
  events.length = 0

  o.presentation.selectionMode = true
  for (const act of actions) act()
  assert.deepEqual(events, [])
  assert.equal(downloadRouteOpens, 0)

  o.presentation.selectionMode = false
  o.setFilter('group', 'A')
  for (const act of actions) act()
  assert.deepEqual(events, [])
  assert.equal(downloadRouteOpens, 0)
  assert.equal(o.presentation.selectionMode, false)
})

test('dynamic groups wrap short options and keep long or crowded options in the native menu', () => {
  const o = make([chapter('a')])
  o.getUIContext = () => ({ px2vp: width => width, getMeasureUtils: () => ({
    measureText: ({ textContent }) => [...textContent].length * 8,
  }) })
  o.filterSheetWidth = 360
  const short = o.filterDimension('group', 'chapter_list_filter_group', ['連載', '單行本'])
  assert.equal(o.filterChoiceUsesMenu(short), false)
  const long = o.filterDimension('group', 'chapter_list_filter_group', ['連載', '長名稱'.repeat(18), '單行本', '再版'])
  assert.equal(o.filterChoiceUsesMenu(long), true)
  assert.equal(o.filterOptionsPreview(long), '連載 · ' + '長名稱'.repeat(18) + ' · 單行本 …')
  o.filterSheetWidth = 133
  assert.equal(o.filterChoiceUsesMenu(short), false)
  const crowded = o.filterDimension('group', 'chapter_list_filter_group', ['連載', '單行本', '再版', '增刊', '限定'])
  assert.equal(o.filterChoiceUsesMenu(crowded), true)
  const category = o.filterDimension('category', 'chapter_organize_category_heading', ['main', 'extra', 'notice'])
  assert.equal(o.filterChoiceUsesMenu(category), false)
})

test('retired filter callbacks stay retired across reversal while retained and current chips still work', () => {
  const o = make([chapter('a', 1), chapter('b', 2, { isRead: true })])
  o.confirmedOrder = { category: id => id === 'a' ? 'main' : 'extra', availableCategories: () => ['main', 'extra'] }
  const tag = value => o.activeFilterTags.find(item => item.value === value)
  const click = item => rowClicks(o, 'ActiveFilterStrip', item)[0]
  o.setFilter('reading', 'unread')
  const old = tag('unread')
  const remove = click(old)
  o.setFilter('reading', 'read')
  remove()
  assert.equal(o.filterValue('reading'), 'read')
  o.setFilter('reading', 'unread')
  assert.equal(o.tagCurrent(old), false)
  remove()
  assert.equal(o.filterValue('reading'), 'unread')
  const current = click(tag('unread'))
  o.setFilter('category', 'main')
  const firstMain = click(tag('main'))
  o.setFilter('category', 'extra')
  const retained = click(tag('extra'))
  firstMain()
  o.setFilter('category', 'main')
  firstMain()
  assert.deepEqual(o.presentation.categoryFilters, ['extra', 'main'])
  retained()
  assert.deepEqual(o.presentation.categoryFilters, ['main'])
  current()
  assert.equal(o.filterValue('reading'), '')
  assert.deepEqual(o.activeFilterTags.map(item => item.value), ['main'])
})
