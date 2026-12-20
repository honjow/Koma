const assert = require('node:assert/strict')
const { readFileSync } = require('node:fs')
const { resolve } = require('node:path')
const ts = require(process.env.KOMA_TYPESCRIPT_PATH ||
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const root = resolve(__dirname, '..')

// Execute the production methods, not a duplicate of either route/title algorithm.
function method(page, name, folder = 'pages') {
  const source = readFileSync(resolve(root, `entry/src/main/ets/${folder}/${page}.ets`), 'utf8')
  const file = ts.createSourceFile(`${page}.ts`, source.replace(/\bstruct (\w+)/g, 'class $1'),
    ts.ScriptTarget.Latest, true, ts.ScriptKind.TS)
  const standalone = file.statements.find((node) => ts.isFunctionDeclaration(node) && node.name?.text === name)
  if (standalone) return standalone.getText(file)
  const owner = file.statements.find((node) => ts.isClassDeclaration(node) && node.name?.text === page)
  const member = owner?.members.find((node) => node.name?.text === name)
  assert.ok(member, `Missing production ${page}.${name}`)
  return member.getText(file)
}

const code = ts.transpileModule(`
  ${method('OfflineDownloadQueueStore', 'hasOfflineDownloadSourceIdentity', 'model')}
  ${method('SuwayomiModels', 'suwayomiDownloadIdentity', 'remote')}
  const komaContentStorageBase = () => ''
  const komaRuntimeStorageKey = () => ''
  const OfflineDownloadedChapterStatus = { DOWNLOADED: 'downloaded' }
  const validateStoredDownloadManifestAsync = async () => ({ status: 'downloaded', availablePageCount: 1 })
  export class Downloads {
    libraryStore; toasts = []; opened = [];
    showToast(text) { this.toasts.push(text) }
    onOpenReader(comicId, chapterId) { this.opened.push({ comicId, chapterId }) }
    openDownloadRequest = 0; queueVisible = true
    context() { return {} }
    queueStore() { return this.queue }
    ${method('DownloadsPage', 'canRead')}
    ${method('DownloadsPage', 'openDownloadedChapter')}
    ${method('DownloadsPage', 'openDownloadEntry')}
  }
  export class Index {
    libraryStore;
    getUIContext() { return undefined }
    ${method('Index', 'mangaDetailTitle')}
    ${method('Index', 'mangaDetailTitleBarOpts')}
    sourceRouteTitleBarOpts(content) { return content }
    mangaDetailOverflow() { return { content: { label: 'more' } } }
  }
  export class Selection {
    displayedChapters = [{ id: 'a' }, { id: 'b' }]
    ${method('MangaDetailRouteChromeState', 'hasDisplayedChapters', 'state').replace('@Computed', '')}
    visible = true
    chapterPresentation = {
      selectionMode: true, selectedChapterIds: new Set(),
      setSelectionMode(mode) { this.selectionMode = mode; this.selectedChapterIds = new Set() },
    }
    requestAction() { this.toggleFilteredChapterSelection() }
    ${method('MangaDetailRouteChromeState', 'allFilteredChaptersSelected', 'state')}
    ${method('MangaDetailRouteChromeState', 'toggleFilteredChapterSelection', 'state')}
  }
`, { compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS } }).outputText
const strings = new Map(JSON.parse(readFileSync(resolve(root,
  'entry/src/main/resources/zh_CN/element/string.json'), 'utf8')).string.map((item) => [item.name, item.value]))
const s = (key) => { assert.ok(strings.has(key), `Missing localized key ${key}`); return strings.get(key) }
const routes = []
const compiled = { exports: {} }
new Function('module', 'exports', 'RouterHelper', 'AppStrings', 's', '$r', 'MangaDetailTitleAction', 'OfflineDownloadStatus', code)(
  compiled, compiled.exports, { pushMangaDetail: (param) => routes.push(param),
    ensureMangaDetailRouteChrome: (param) => param.chrome },
  { get: s }, s, (resource) => resource, { SELECT_ALL_CHAPTERS: 'select_all_chapters' }, { DOWNLOADED: 'downloaded' })
const index = new compiled.exports.Index()
const downloads = new compiled.exports.Downloads()
const comics = [
  { id: 'library-a', title: ' Source A title ', sourceRuntimeId: 'source-a', remoteResourceId: 'remote-1' },
  { id: 'library-b', title: 'Source B title', sourceRuntimeId: 'source-b', remoteResourceId: 'remote-1' },
  // A local primary key deliberately collides with both sources' remote ID.
  { id: 'remote-1', title: 'Unrelated local title' },
  { id: 'local-result', title: 'Local result title' },
  { id: 'blank-title', title: '   ' },
]
// Downloads read the work. The title lookup uses only the source or local
// summary, including when a local id collides with another source's id.
const libraryStore = {
  getComic: (id) => comics.find((comic) => comic.id === id),
  getComicSummary: (id) => comics.find((comic) => comic.id === id),
  findSourceMangaSummary: (sourceId, mangaId) => comics.find((comic) =>
    comic.sourceRuntimeId === sourceId && comic.remoteResourceId === mangaId),
}
index.libraryStore = libraryStore
downloads.libraryStore = libraryStore
const serverRoutes = []
downloads.onOpenServerWork = (work, title) => serverRoutes.push({ work, title })
downloads.openDownloadEntry({ comicId: 'suwayomi:suwayomi-test:manga:42',
  chapterId: 'suwayomi:suwayomi-test:chapter:7', comicTitle: 'Server title' })
assert.deepEqual(serverRoutes, [{ work: { serverId: 'suwayomi-test', mangaId: 42 }, title: 'Server title' }])
assert.equal(routes.length, 0, 'A server download must not fall through to the local source route')

for (const [comicId, sourceId, title] of [
  ['library-a', 'source-a', 'Source A title'],
  ['library-b', 'source-b', 'Source B title'],
]) {
  downloads.openDownloadEntry({ comicId })
  const route = routes.at(-1)
  const comic = comics.find((item) => item.id === comicId)
  assert.deepEqual(route, { mangaId: 'remote-1', sourceId, initialManga: {
    id: 'remote-1', sourceId, title: comic.title, coverUrl: comic.coverUri, url: comic.sourcePath,
  } }, 'Download navigation must retain accepted source identity and initial work URL context')
  assert.equal(index.mangaDetailTitle(route), title,
    'Resolve the source identity, not a coincident local primary key or another source')
}
assert.equal(index.mangaDetailTitle({ mangaId: ' remote-1 ', sourceId: ' source-a ' }), 'Source A title')
assert.equal(index.mangaDetailTitle({ mangaId: 'remote-1', sourceId: 'missing-source' }),
  '', 'Missing source must not fall back to a colliding local ID')

downloads.openDownloadEntry({ comicId: 'local-result' })
assert.deepEqual(routes.at(-1), { mangaId: 'local-result' })
assert.equal(index.mangaDetailTitle(routes.at(-1)), 'Local result title')
assert.equal(index.mangaDetailTitle({ mangaId: 'library-a' }), 'Source A title',
  'Update-result/library-ID navigation remains supported')
assert.equal(index.mangaDetailTitle({ mangaId: 'remote-1' }), 'Unrelated local title',
  'Without a source identity the route remains a local primary-key lookup')
assert.equal(index.mangaDetailTitle({ mangaId: 'remote-1', sourceId: 'source-a',
  initialManga: { title: ' Preview title ' } }), 'Preview title')
assert.equal(index.mangaDetailTitle({ mangaId: 'remote-1', sourceId: 'source-a',
  initialManga: { title: '  ' } }), 'Source A title')
for (const route of [{ mangaId: 'missing' }, { mangaId: 'blank-title' },
  { mangaId: 'missing', sourceId: 'source-a' }]) {
  assert.equal(index.mangaDetailTitle(route), '')
}

assert.equal(index.mangaDetailTitle({ mangaId: 'remote-1', sourceId: 'source-a',
  initialManga: { title: 'Search preview' }, chrome: { resolvedTitle: 'Loaded actual title' } }),
  'Loaded actual title', 'A detail response publishes only its route-local loaded title')
assert.equal(index.mangaDetailTitle({ mangaId: 'missing', chrome: { resolvedTitle: '  ' } }), '',
  'Unknown titles keep the bar empty instead of showing an untitled placeholder')

const count = routes.length
downloads.openDownloadEntry({ comicId: 'missing' })
assert.equal(routes.length, count, 'Unavailable downloads must not navigate')
assert.deepEqual(downloads.toasts, [s('downloads_toast_entry_unavailable')])
require('node:test')('download route waits for the manifest and verifies the current queue entry', async () => {
  const entry = { comicId: 'missing', chapterId: 'chapter-a', status: 'downloaded', requestId: 1, updatedAt: 42 }
  downloads.queue = { recordChapterAvailability() {}, loadTask: () => ({ ...entry }) }
  await downloads.openDownloadedChapter(entry)
  await downloads.openDownloadedChapter({ comicId: 'missing', chapterId: 'chapter-b', status: 'partial' })
  assert.deepEqual(downloads.opened, [{ comicId: 'missing', chapterId: 'chapter-a' }],
    'A valid complete download stays readable after removing the work from the shelf')
})
assert.equal(index.mangaDetailTitle({ mangaId: 'remote-1', sourceId: 'source-a' }), 'Source A title',
  'Resolving another route must not retain its title')
const selection = new compiled.exports.Selection()
const selectionRoute = { mangaId: 'library-a', chrome: selection }
let popped = 0
index.appPathStack = { pop: () => { popped++ } }
let title = index.mangaDetailTitleBarOpts(selectionRoute)
assert.equal(title.backIcon.icon, 'sys.symbol.xmark')
title.menu.value[0].content.action()
assert.deepEqual([...selection.chapterPresentation.selectedChapterIds], ['a', 'b'])
title = index.mangaDetailTitleBarOpts(selectionRoute)
assert.equal(title.menu.value[0].content.label, s('chapter_list_menu_deselect_all_filtered'))
title.menu.value[0].content.action()
assert.equal(selection.chapterPresentation.selectedChapterIds.size, 0)
assert.equal(selection.chapterPresentation.selectionMode, true)
title.backIcon.action()
assert.equal(selection.chapterPresentation.selectionMode, false)
assert.equal(popped, 0)
title = index.mangaDetailTitleBarOpts(selectionRoute)
assert.deepEqual(title.backIcon, {}, 'Exit clears the override and leaves the default HDS back behavior')
assert.equal(title.menu.value[0].content.label, 'more')
assert.equal(popped, 0)
console.log('PASS manga detail title: production download routes and title resolution; source/local ID collisions, preview and missing states')
