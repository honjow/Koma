const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const ts = require(process.env.KOMA_TYPESCRIPT_PATH ||
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const root = path.join(__dirname, '../entry/src/main/ets')
function compile(file, dependencies) {
  const { outputText } = ts.transpileModule(fs.readFileSync(path.join(root, file + '.ets'), 'utf8'), {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  })
  const module = { exports: {} }
  new Function('require', 'module', 'exports', outputText)(name => {
    assert.ok(Object.hasOwn(dependencies, name), `Missing test dependency ${name}`)
    return dependencies[name]
  }, module, module.exports)
  return module.exports
}
const strings = { AppStrings: { get: key => ({
  library_progress_continue_page: '第 %s 页 · %s% · %s',
  library_progress_continue_page_only: '第 %s 页 · %s%',
}[key] || key), format: (key, ...values) => `${key}:${values.join('/')}` } }
const models = compile('model/ComicModels', { '../i18n/AppStrings': strings })
const stores = compile('model/ReaderSessionStore', {
  './ChapterOrderLocalStore': { chapterOrderLocalStore: {
    resolveComic: () => assert.fail('Unread counts must not depend on local reading order'),
  } },
  '../deviceSync/DeviceSyncSignals': compile('deviceSync/DeviceSyncSignals', {}),
  '../deviceSync/DeviceSyncMetrics': {},
  './BackupRestoreActivity': compile('model/BackupRestoreActivity', {}),
  '../sourceRuntime/SourceRuntimeRegistry': { sourceChapterOrderFor: () => undefined },
  './SourceTextPageDescriptor': compile('model/SourceTextPageDescriptor', {}),
  './SourceTextOverlay': compile('model/SourceTextOverlay', {}),
  './SourceRequiredImageDecode': {},
  '../diagnostics/DiagnosticLogger': { DiagnosticLogger: {} },
  './AppFileTextPersistence': { writeAppTextFile() {} },
  '@kit.CoreFileKit': { fileIo: {} },
  '@kit.ArkTS': {},
  '@kit.PerformanceAnalysisKit': {},
  './ComicModels': models,
  './ReaderChapterSequence': compile('model/ReaderChapterSequence', {
    './ChapterSortOrder': compile('model/ChapterSortOrder', {}),
  }),
  '../i18n/AppStrings': strings,
  './RemoteReaderSession': { copyRemoteReadHistoryEntry: entry => entry },
  './ChapterReadStateStore': { AppFilesChapterReadStatePersistenceAdapter: class {} },
  './ChapterListPreferencesStore': { chapterReadingSortFor: () => undefined },
  './ReaderRdbStorage': {}, './UserDataDatabase': {},
})
const view = compile('model/MockLibraryData', {
  './ComicModels': models,
  './LibraryStore': { InMemoryLibraryStore: class {} },
  '../i18n/AppStrings': strings,
})
function comic(ids = ['first', 'middle', 'last'], id = 'book') {
  return { id, title: 'Test book', sourceKind: models.ComicSourceKind.LOCAL_ARCHIVE,
    sourcePath: 'test.cbz', sortTitle: 'test', preferredDirection: models.ReadingDirection.LEFT_TO_RIGHT,
    chapters: ids.map((chapterId, index) => ({ id: chapterId, title: `Chapter ${index + 1}`,
      index, pages: [], pageCount: 10 })), chapterCount: ids.length, pageCount: ids.length * 10,
    createdAt: 1, updatedAt: 1 }
}
function progress(book, chapterId, pageIndex = 9) {
  return { comicId: book.id, chapterId, pageIndex, totalPages: 10,
    progressRatio: (pageIndex + 1) / 10, completed: pageIndex === 9, updatedAt: 1 }
}
test('retained shelf rows use edited metadata and reuse unaffected cards after a scoped link', () => {
  const filename = path.join(root, 'pages/LibraryPage.ets')
  const source = fs.readFileSync(filename, 'utf8').replace(/\bstruct LibraryPage\b/, 'class LibraryPage')
  const tree = ts.createSourceFile(filename, source, ts.ScriptTarget.Latest, true)
  const owner = tree.statements.find(node => ts.isClassDeclaration(node) && node.name?.text === 'LibraryPage')
  const methods = ['cardForComic', 'libraryCardCache']
    .map(name => owner.members.find(node => node.name?.text === name).getText(tree))
  const code = ts.transpileModule(`class Shelf { ${methods.join('\n')} };\nreturn Shelf`, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, experimentalDecorators: true },
  }).outputText
  const Shelf = new Function('createLibraryComicCard', 'Computed', code)(view.createLibraryComicCard, () => {})
  const shelf = new Shelf(), original = comic(['only'])
  const saved = { ...original, title: 'Edited title', coverUri: '/edited-cover.jpg' }
  const unaffected = comic(['other-chapter'], 'another-work')
  Object.assign(shelf, {
    // Shelf metadata now has a summary-only port. Keep the original stale-row
    // assertion and reject accidental full-catalog hydration while drawing it.
    libraryStore: {
      getComicSummary: id => id === saved.id ? saved : unaffected,
      getComic() { throw Error('shelf must not hydrate the catalog') },
      listCustomCategories: () => [],
    },
    libraryRevision: 1,
    libraryPageUpdates: { workCoverRevision: () => 0 },
    languageState: { effectiveLocale: 'zh-CN' },
    presentationByComicId: new Map(),
  })
  const fromRetainedRow = shelf.cardForComic(original)
  assert.equal(fromRetainedRow.title, saved.title)
  assert.equal(fromRetainedRow.coverUri, saved.coverUri)
  assert.equal(shelf.cardForComic(saved), fromRetainedRow)
  const otherCard = shelf.cardForComic(unaffected)
  saved.coverUri = '/linked-cover.jpg'
  shelf.libraryPageUpdates.mihonLink = { revision: 2, comicIds: ['imported-work', saved.id] }
  shelf.libraryRevision = 2
  assert.equal(shelf.cardForComic(saved).coverUri, '/linked-cover.jpg')
  assert.equal(shelf.cardForComic(unaffected), otherCard)
})
test('reading the newest chapter to 100% leaves earlier chapters unread', () => {
  const store = new stores.InMemoryReaderSessionStore(), book = comic()
  store.saveProgress(progress(book, 'last'))
  assert.equal(store.unreadChapterCount(book), 2)
  const projected = view.createLibraryViewModelFromComics([book], store)
  assert.equal(projected.comics[0].unreadChapterCount, 2)
  assert.equal(projected.continueReading.progress, 100)
  assert.equal(projected.continueReading.detail, '第 10 页 · 100% · Chapter 3')
})
test('manual read and unread state immediately changes only the canonical count', () => {
  const store = new stores.InMemoryReaderSessionStore(), book = comic()
  store.saveProgress(progress(book, 'last'))
  store.markChapterReadState(book.id, 'first', true)
  store.markChapterReadState(book.id, 'middle', true)
  assert.equal(store.unreadChapterCount(book), 0)
  const saved = structuredClone(store.getComicProgress(book))
  store.markChapterReadState(book.id, 'first', false)
  assert.equal(store.unreadChapterCount(book), 1)
  assert.equal(view.createLibraryViewModelFromComics([book], store).comics[0].unreadChapterCount, 1)
  assert.deepEqual(store.getComicProgress(book), saved)
})
test('only current distinct chapters count; orphan and other-book states do not', () => {
  const store = new stores.InMemoryReaderSessionStore(), book = comic(['first', 'first', 'last'])
  book.chapterCount = 2
  store.markChapterReadState(book.id, 'removed', true)
  store.markChapterReadState('another-book', 'first', true)
  assert.equal(store.unreadChapterCount(book), 2)
  store.markChapterReadState(book.id, 'first', true)
  assert.equal(store.unreadChapterCount(book), 1)
})
test('unknown, empty or incomplete catalogs and absent stores do not invent counts', () => {
  const store = new stores.InMemoryReaderSessionStore(), empty = comic([]), partial = comic(['one'])
  partial.chapterCount = 20
  assert.equal(store.unreadChapterCount(empty), undefined)
  assert.equal(store.unreadChapterCount(partial), undefined)
  assert.equal(view.createLibraryViewModelFromComics([comic()]).comics[0].unreadChapterCount, undefined)
})
test('large unread counts stay exact and newly added chapters become unread', () => {
  const store = new stores.InMemoryReaderSessionStore(), book = comic(Array.from({ length: 696 }, (_, i) => `ch${i}`))
  assert.equal(store.unreadChapterCount(book), 696)
  store.markChapterReadState(book.id, 'ch695', true)
  assert.equal(store.unreadChapterCount(book), 695)
  book.chapters.push({ id: 'new', title: 'New', index: 696, pages: [], pageCount: 10 })
  book.chapterCount++
  assert.equal(store.unreadChapterCount(book), 696)
})
test('projection is read-only and preserves a local single-chapter continue position', () => {
  const store = new stores.InMemoryReaderSessionStore(), book = comic(['one'])
  store.saveProgress(progress(book, 'one', 2))
  const before = structuredClone({ book, progress: store.listProgress(), chapters: store.listChapterStates() })
  const projected = view.createLibraryViewModelFromComics([book], store)
  assert.equal(projected.comics[0].unreadChapterCount, 1)
  assert.equal(projected.continueReading.detail, '第 3 页 · 30% · Chapter 1')
  assert.equal(projected.continueReading.progress, 30)
  assert.deepEqual({ book, progress: store.listProgress(), chapters: store.listChapterStates() }, before)
})

test('a complete source response with duplicate IDs still exposes its exact logical unread count', () => {
  const store = new stores.InMemoryReaderSessionStore()
  const book = comic(Array.from({ length: 600 }, (_, i) => `chapter${i}`))
  book.chapters.push(...book.chapters.slice(0, 24))
  book.chapterCount = 624
  for (let i = 0; i < 4; i++) store.markChapterReadState(book.id, `chapter${i}`, true)
  const before = structuredClone({ book, states: store.listChapterStates() })
  assert.equal(store.unreadChapterCount(book), 596)
  assert.equal(view.createLibraryViewModelFromComics([book], store).comics[0].unreadChapterCount, 596)
  assert.deepEqual({ book, states: store.listChapterStates() }, before)
})
