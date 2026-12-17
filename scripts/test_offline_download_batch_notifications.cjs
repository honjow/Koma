const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
function load(name, deps) {
 const source = fs.readFileSync(`entry/src/main/ets/model/${name}.ets`, 'utf8')
 const code = ts.transpileModule(source, { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 } }).outputText
 const exports = {}
 new Function('exports', 'require', code)(exports, key => { assert.ok(key in deps, key); return deps[key] })
 return exports
}
let rows = [], runnable = true, published = [], pauseAfter = false, downloaded = []
let sourceLimit = 1
const listeners = new Set()
const chapterRuns = new Map()
const statuses = { DOWNLOADED: 'downloaded', QUEUED: 'queued', DOWNLOADING: 'downloading', BLOCKED: 'blocked', FAILED: 'failed' }
const pending = e => e.status === 'queued' || e.status === 'downloading'
class Queue {
 loadPreferences() { return { foregroundConcurrencyLimit: sourceLimit } }
 findRunnableEntry(matches) { return this.loadAutomaticPendingEntries().find(matches) }
 loadAutomaticPendingEntries(includePaused = false) {
  return rows.filter(e => e.automatic && !e.canceling && (includePaused || !e.pausedByUser) && pending(e))
    .map(e => ({ ...e }))
 }
 loadTask(task) {
  const row = rows.find(e => e.comicId === task.comicId && e.chapterId === task.chapterId)
  return row === undefined ? undefined : { ...row }
 }
 loadTasks(tasks) { return tasks.map(task => this.loadTask(task)).filter(row => row !== undefined) }
 applyReconciledEntries(_original, changes) {
  for (const change of changes) this.upsert({ ...this.loadTask(change), ...change })
 }
 upsert(entry) { const i = rows.findIndex(e => e.comicId === entry.comicId && e.chapterId === entry.chapterId); rows[i] = { ...entry } }
}
class Service {
 static async ensureQueueInitialized() {
  for (const row of rows) if (row.status === 'downloading') row.status = 'queued'
 }
 async downloadChapter(comic, chapter, _labels, _isPending, _pages, pagesStarted) {
  downloaded.push({ comic, chapter, pages: _pages })
  const row = rows.find(e => e.chapterId === chapter)
  const run = chapterRuns.get(chapter)
  if (run !== undefined) {
   row.status = 'downloading'
   run.pagesStarted = pagesStarted
   await run.finished
  }
  row.status = chapter === 'bad' ? 'failed' : 'downloaded'
  if (pauseAfter) runnable = false
  return { status: row.status }
 }
}
const deps = {
 './DownloadDirectoryIndex': load('DownloadDirectoryIndex', { '@kit.CoreFileKit': {}, './AppFileTextPersistence': {} }),
 './ComicModels': { ComicSourceKind: { PRIVATE_LIBRARY: 'private_library', SUWAYOMI_REMOTE: 'suwayomi_remote' }, sameComicIdentity: () => true },
 './OfflineDownloadQueueStore': { OfflineDownloadQueueStore: Queue, isOfflineDownloadTaskPending: pending,
   offlineDownloadTaskKey: task => JSON.stringify([task.comicId, task.chapterId]),
   hasOfflineDownloadSourceIdentity: entry => Boolean(entry.sourceId && entry.sourceMangaId) },
 './OfflineDownloadService': { OfflineDownloadService: Service, canRunOfflineDownloadQueueNow: () => runnable,
   publicSourceWorkUri: (_source, value) => value },
 './OfflineDownloadStore': { OfflineDownloadStore: class {}, OfflineDownloadStatus: statuses },
 './OfflineDownloadManifestWorker': { openLiveDownloadStore: async (_storage, _runtime, current) => current() ? {} : undefined },
 './BackupRestoreActivity': load('BackupRestoreActivity', {}),
 './BackgroundDownloadOwner': { BackgroundDownloadOwner: { run: async (_c, op) => op() } },
 './OfflineDownloadNotificationStore': { publishOfflineDownloadSummary: async (_c, ok, failed) => { published.push([ok, failed]) } },
 './OfflineDownloadRuntime': { OfflineDownloadRuntime: {
  isRemovingChapter: () => false, isActive: () => false,
  sourceKey: (kind, id) => JSON.stringify([kind, id ?? kind]),
  subscribe: (_key, listener) => { listeners.add(listener); return () => listeners.delete(listener) },
 } },
 '../diagnostics/DiagnosticLogger': { DiagnosticLogger: { exception() {} } },
 './KomaContentStorage': { ensureKomaContentStorageBase: async () => '/tmp', komaRuntimeStorageKey: () => '/tmp' },
 './SourceChapterPageHydrator': { SourceChapterPageHydrator: class {}, resolveSourceChapterPages: async (_registry, request) => {
  assert.equal(request.mangaId, 'remote-book')
  assert.equal(request.chapterId, 'offline-only')
  assert.equal(request.mangaUrl, 'https://test.invalid/works/remote-book')
  return { pages: [{ index: 0 }] }
 } },
 './SourceLibraryComic': { comicFromSourceManga: (manga, chapters, id) => ({
  id, title: manga.title, sourcePath: manga.url, chapters
 }) },
 './SourceMangaDetailRequest': { fetchSourceMangaDetail: async (_source, mangaId) => ({
  detail: { url: 'https://test.invalid/works/' + mangaId },
 }) },
 './SourceMangaDetailSnapshotCache': { sourceMangaDetailSnapshotCache: { read: () => undefined } },
 '../sourceRuntime/SourceSettingsStore': { appSourceSettingsStore: { loadForSource: () => ({}) } },
 '../sourceRuntime/SourceSettingsIdentity': { sourceSettingsFingerprint: () => '' },
}
deps['../remote/PrivateLibraryRequest'] = load('../remote/PrivateLibraryRequest', {})
deps['./PrivateLibraryFeedback'] = load('PrivateLibraryFeedback', {
 '../remote/PrivateLibraryRequest': deps['../remote/PrivateLibraryRequest'], '../i18n/AppStrings': {},
})
deps['./SuwayomiReading'] = load('SuwayomiReading', {
 '../remote/SuwayomiModels': load('../remote/SuwayomiModels', {
  '../model/ComicModels': deps['./ComicModels'],
  './PrivateLibraryRequest': deps['../remote/PrivateLibraryRequest'],
 }),
 './RemoteServerStore': { RemoteServerStore: class {
  async suwayomiClient(server) {
   assert.equal(server, 'nas')
   return { baseUrl: 'https://example.test/reader', pages: async (id, mangaId) => ({
    chapter: { id, mangaId, pageCount: 1 }, pages: ['/api/v1/manga/5/chapter/9/page/0'],
   }) }
  }
 } },
})
deps['./OfflineDownloadQueueExecution'] = load('OfflineDownloadQueueExecution', deps)
const mod = load('OfflineDownloadBatch', deps)
const make = chapterId => ({ comicId: 'book', chapterId, requestId: chapterId, automatic: true, status: 'queued' })
const getComic = () => ({ id: 'book', title: 'Book', chapters: [] })
const request = { context: { filesDir: '/test' }, library: { getComic, getComicSummary: getComic }, registry: {} }
test('completed and failed chapters publish one queue summary', async () => {
 rows = [make('one'), make('two'), make('bad')]; published = []; runnable = true; pauseAfter = false
 await mod.resumeAutomaticDownloads(request)
 assert.deepEqual(published, [[2, 1]])
})
test('pausing a queue with chapters remaining does not announce completion', async () => {
 rows = [make('one'), make('two')]; published = []; runnable = true; pauseAfter = true
 await mod.resumeAutomaticDownloads(request)
 assert.deepEqual(published, [])
 assert.equal(rows[1].status, 'queued')
})

test('failure to create downloads/ fails only runnable requests and preserves their progress', async () => {
 const worker = deps['./OfflineDownloadManifestWorker']
 const open = worker.openLiveDownloadStore
 const keep = [{ ...make('paused'), pausedByUser: true }, { ...make('manual'), automatic: false },
  { ...make('done'), status: 'downloaded' }, { ...make('canceling'), canceling: true }]
 const task = { ...make('retry'), downloadedPageCount: 2, pageCount: 5, updatedAt: 10 }
 rows = [task, ...keep].map(row => ({ ...row }))
 published = []; runnable = true; pauseAfter = false
 try {
  worker.openLiveDownloadStore = async () => { throw Error('download_directory_denied') }
  await mod.resumeAutomaticDownloads(request)
  assert.deepEqual(rows, [{ ...task, status: 'failed', failureReasonCode: 'download_directory_denied' }, ...keep])
  assert.deepEqual(published, [])
 } finally { worker.openLiveDownloadStore = open }
})

test('automatic startup recovers a queue containing only an interrupted download', async () => {
 rows = [{ ...make('interrupted'), status: 'downloading' }]; published = []; runnable = true; pauseAfter = false
 await mod.resumeAutomaticDownloads(request)
 assert.equal(rows[0].status, 'downloaded')
 assert.deepEqual(published, [[1, 0]])
})

test('Suwayomi resolves the current chapter URL for a pending phone download without storing it in the shelf', async () => {
 const comicId = 'suwayomi:nas:manga:5'
 const chapterId = 'suwayomi:nas:chapter:70'
 const comic = { id: comicId, title: 'Book', remoteServerId: 'nas', sourceKind: 'suwayomi_remote',
  chapters: [{ id: chapterId, pages: [], pageCount: 0 }] }
 rows = [{ ...make(chapterId), comicId }]
 published = []; downloaded = []; runnable = true; pauseAfter = false
 await mod.resumeAutomaticDownloads({ ...request, library: { getComic: () => comic, getComicSummary: () => comic } })
 assert.equal(rows[0].status, 'downloaded')
 assert.equal(downloaded[0].pages[0].uri, 'https://example.test/reader/api/v1/manga/5/chapter/9/page/0')
 assert.equal(downloaded[0].pages[0].id, chapterId + ':page:0')
 assert.deepEqual(comic.chapters[0].pages, [])
})

test('a cold download queue resolves the work and chapter without a shelf record', async () => {
 rows = [{ ...make('offline-only'), sourceId: 'test-source', sourceMangaId: 'remote-book' }]
 published = []; downloaded = []; runnable = true; pauseAfter = false
 const requestWithoutShelf = {
  ...request,
  library: { getComic: () => undefined, getComicSummary: () => undefined },
  registry: { lookup: () => ({ entry: { enabled: true } }) },
 }
 await mod.resumeAutomaticDownloads(requestWithoutShelf)
 assert.equal(rows[0].status, 'downloaded')
 assert.equal(downloaded[0].comic.sourcePath, 'https://test.invalid/works/remote-book')
 assert.equal(downloaded[0].comic.chapters[0].pages.length, 1)
 assert.deepEqual(published, [[1, 0]])
})

test('an unused source slot starts new work before existing sources finish', async () => {
 const first = { ...make('a1'), comicId: 'work-a1' }
 const next = { ...make('a2'), comicId: 'work-a2' }
 const second = { ...make('b1'), comicId: 'work-b' }
 const third = { ...make('c1'), comicId: 'work-c' }
 const works = new Map([[first.comicId, 'server-a'], [next.comicId, 'server-a'],
  [second.comicId, 'server-b'], [third.comicId, 'server-c']])
 const getWork = id => ({ id, sourceKind: 'komga_remote', remoteServerId: works.get(id), chapters: [] })
 const waitForDispatch = () => new Promise(resolve => setImmediate(resolve))
 for (const row of [first, next, second, third]) {
  const run = {}
  run.finished = new Promise(resolve => { run.finish = resolve })
  chapterRuns.set(row.chapterId, run)
 }
 rows = [first]; sourceLimit = 2; downloaded = []; published = []; runnable = true; pauseAfter = false
 const batch = mod.resumeAutomaticDownloads({ ...request, library: { getComic: getWork, getComicSummary: getWork } })
 const started = () => downloaded.map(entry => entry.chapter)
 try {
  await waitForDispatch()
  assert.deepEqual(started(), ['a1'])
  rows.push(next, second, third)
  for (const listener of listeners) listener('change')
  await waitForDispatch()
  assert.deepEqual(started(), ['a1', 'b1'])
  chapterRuns.get('a1').pagesStarted()
  await waitForDispatch()
  assert.deepEqual(started(), ['a1', 'b1', 'a2'])
  chapterRuns.get('b1').finish()
  await waitForDispatch()
  assert.deepEqual(started(), ['a1', 'b1', 'a2', 'c1'])
 } finally {
  for (const run of chapterRuns.values()) run.finish()
  await batch
  chapterRuns.clear()
  sourceLimit = 1
 }
 assert.deepEqual(published, [[4, 0]])
})
