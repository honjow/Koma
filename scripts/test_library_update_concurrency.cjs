const assert = require('node:assert/strict')
const { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } = require('node:fs')
const { tmpdir } = require('node:os')
const { join, resolve } = require('node:path')
const { setImmediate: tick } = require('node:timers/promises')
const { test } = require('node:test')
const ts = require(process.env.KOMA_TYPESCRIPT_PATH ||
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const source = (name) => readFileSync(resolve(__dirname, '../entry/src/main/ets/model', name + '.ets'), 'utf8')

function compile(text, dependencies) {
  const { outputText } = ts.transpileModule(text, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  })
  const module = { exports: {} }
  new Function('require', 'module', 'exports', outputText)((name) => {
    assert.ok(Object.hasOwn(dependencies, name), 'Unexpected dependency: ' + name)
    return dependencies[name]
  }, module, module.exports)
  return module.exports
}

const serviceFile = ts.createSourceFile('LibraryUpdateService.ts', source('LibraryUpdateService'),
  ts.ScriptTarget.Latest, true, ts.ScriptKind.TS)
const report = compile(source('LibraryUpdateReport'), {})
const strings = { AppStrings: { get: key => key, format: (key, value) => key + value } }
const automationPolicy = compile(source('LibraryAutomationPolicy'), {
  './ReaderChapterSequence': compile(source('ReaderChapterSequence'), {
    './ChapterSortOrder': compile(source('ChapterSortOrder'), {}),
  }),
  './ComicReleaseSchedule': compile(source('ComicReleaseSchedule'), {}),
})

const models = compile(source('ComicModels'), {})
const server = compile(source('../remote/SuwayomiModels'), {
  '../model/ComicModels': models, './PrivateLibraryRequest': compile(source('../remote/PrivateLibraryRequest'), {}),
})
const backup = compile(source('BackupRestoreActivity'), {})
function createPublicationCacheModule(extraFs = {}) {
  return compile(source('LibraryPublicationStatusCache'), {
    '@kit.CoreFileKit': {
      fileIo: {
        accessSync: (p) => existsSync(p),
        readTextSync: (p) => readFileSync(p, 'utf8'),
        mkdirSync: (p) => mkdirSync(p, { recursive: true }),
        ...extraFs,
      },
    },
    '../diagnostics/DiagnosticLogger': { DiagnosticLogger: { warn() {}, debug() {} } },
    '../sourceRuntime/SourceRuntimeRegistry': {},
    './AppFileTextPersistence': { writeAppTextFile: (p, text) => writeFileSync(p, text, 'utf8') },
    './ComicModels': {},
    './MangaDetailModels': { MangaStatus: { UNKNOWN: 'unknown', ONGOING: 'ongoing', COMPLETED: 'completed' } },
    './SourceMangaDetailRequest': {},
  })
}
const publicationCacheModule = createPublicationCacheModule()
function makeCheck(extraMethods = []) {
  const serviceClass = serviceFile.statements.find(node => node.name?.text === 'LibraryUpdateService')
  const methods = serviceClass.members.filter(node => [
    'checkLibraryUpdates', 'checkComic', 'checkComicContent', 'checkSuwayomiComic', 'skippedResult',
    'sourceConcurrencyFor', 'resetBatchRemoteCache', 'suwayomiClientForBatch',
    'loadKomgaForBatch', 'komgaClientForBatch', 'loadKavitaForBatch', 'kavitaClientForBatch',
    'loadWebDavForBatch', 'webDavClientForBatch', 'loadOpdsForBatch', 'opdsClientForBatch', 'opdsCatalogForBatch',
    'flushPublicationStatusCache',
    ...extraMethods,
  ].includes(node.name?.text))
  const helpers = serviceFile.statements.filter(node => [
    'providerKindForComic', 'createLibraryUpdateStableHash', 'previousChapterCountForComic',
    'sourceKeyForComic', 'safeLibraryUpdateSourceKey', 'applyPreparedLibraryUpdate',
  ].includes(node.name?.text))
  const settings = serviceFile.statements.filter(node => ts.isVariableStatement(node))
  const { ParallelCheck } = compile(`
    const { AppStrings, BackupRestoreActivity, ComicSourceKind, sameComicIdentity, copyComicShell, assignComicSourceCover,
      newlyAddedChapterIds, summarizeResults, safeLibraryUpdateFailureCode, estimateComicUpdateSchedule,
      suwayomiComic, suwayomiId, retainSuwayomiChapters, LibraryPublicationStatusCache,
      sharedLibraryPublicationStatusCache, normalizeSortKey, updatedComicWithChapters,
      createKomgaChapterId, mapKomgaBookToChapter, mapKomgaPageToPage, KomgaPageImageKind,
      createKavitaChapterId, mapKavitaChapterToChapter, mapKavitaPageToPage } = require('fixture')
    ${helpers.map(node => node.getText(serviceFile)).join('\n')}
    ${settings.map(node => node.getText(serviceFile)).join('\n')}
    export class ParallelCheck { ${methods.map(node => node.getText(serviceFile)).join('\n')} }
  `, { fixture: { ...strings, ...report, ...models, ...backup, ...automationPolicy, ...server,
    ...publicationCacheModule, ...compile(source('ComicReleaseSchedule'), {}),
    updatedComicWithChapters: (comic, chapters, now) => ({ ...comic, chapters, chapterCount: chapters.length, updatedAt: now }),
    createKomgaChapterId: (s, b) => `${s}:${b}`, mapKomgaBookToChapter: (_s, b) => ({ id: b.id }),
    mapKomgaPageToPage: () => ({}), KomgaPageImageKind: { THUMBNAIL: 't', STREAM: 's' },
    createKavitaChapterId: (s, c) => `${s}:${c}`, mapKavitaChapterToChapter: (_s, c) => ({ id: String(c.id) }),
    mapKavitaPageToPage: () => ({}) } })
  return new ParallelCheck()
}

test('library updates overlap sources, preserve writeback, and drain failures', async () => {
  const comics = ['b1', 'c1', 'd1', 'e1', 'f1', 'a1', 'a2', 'a3', 'b2'].map(id => ({
    id, sourceRuntimeId: id[0], chapterCount: 1, chapters: [{ id: 'existing' }],
  }))
  const live = new Map(comics.map(comic => [comic.id, comic]))
  const pending = new Map()
  const started = []
  const persisted = []
  const update = makeCheck()
  update.libraryStore = { listComicSummaries: () => comics, getComic: id => live.get(id), getComicSummary: id => live.get(id),
    upsertComic: comic => live.set(comic.id, comic) }
  update.persistenceService = {
    persistExistingWorks: (works) => { persisted.push(works) },
  }
  update.checkComic = (comic, stage) => {
    started.push(comic.id)
    return new Promise((resolve, reject) => { pending.set(comic.id, { resolve, reject, stage, comic }) })
  }
  const finish = (id, status = 'unchanged', newChapter = 'new') => {
    const check = pending.get(id)
    const chapters = status === 'updated' ? [...check.comic.chapters, { id: newChapter }] : check.comic.chapters
    if (status === 'updated') check.stage({ ...check.comic, chapters, chapterCount: chapters.length }, check.comic)
    check.resolve({ comicId: id, providerKind: 'source_runtime', sourceKey: id[0],
      status, previousChapterCount: 1, newChapterCount: chapters.length })
    pending.delete(id)
    return tick()
  }

  const batch = update.checkLibraryUpdates()
  assert.deepEqual(started, ['a1', 'b1', 'c1', 'd1', 'e1'])
  live.delete('a3')
  live.set('b2', { ...live.get('b2'), sourceRuntimeId: 'd' })
  await finish('b1', 'failed')
  assert.deepEqual(started, ['a1', 'b1', 'c1', 'd1', 'e1', 'f1'])
  await finish('d1', 'updated')
  live.set('d1', { ...live.get('d1'), title: 'Edited while other sources are running' })
  assert.deepEqual(live.get('d1').chapters.map(chapter => chapter.id), ['existing'])
  assert.equal(persisted.length, 0)
  await finish('e1')
  await finish('f1')
  await finish('c1')
  await finish('a1')
  assert.equal(started.at(-1), 'a2')
  await finish('a2')
  const summary = await batch
  assert.deepEqual(summary.results.map(item => item.comicId), comics.map(comic => comic.id))
  assert.equal(summary.failedCount, 1)
  assert.equal(summary.skippedCount, 2)
  assert.deepEqual(persisted, [[live.get('d1')]])
  assert.equal(live.get('d1').title, 'Edited while other sources are running')
  assert.deepEqual(summary.results.find(item => item.comicId === 'd1').addedChapterIds, ['new'])

  // A failure can drain existing network requests without blocking a restore or publishing their results.
  const failedBatch = update.checkLibraryUpdates()
  const rejection = assert.rejects(failedBatch, /fixture unexpected failure/)
  pending.get('a1').reject(new Error('fixture unexpected failure'))
  await tick()
  backup.BackupRestoreActivity.beginRestore()
  await finish('c1', 'updated', 'interrupted')
  await finish('b1')
  await finish('d1')
  await finish('e1')
  await rejection
  assert.equal(persisted.length, 1)
  assert.deepEqual(live.get('c1').chapters.map(chapter => chapter.id), ['existing'])
  backup.BackupRestoreActivity.finishRestore()

  const stale = update.checkLibraryUpdates(new Set(['c1']))
  const staleResult = assert.rejects(stale, /library_update_restore_interrupted/)
  backup.BackupRestoreActivity.beginRestore()
  backup.BackupRestoreActivity.finishRestore()
  await finish('c1', 'updated', 'pre-restore')
  await staleResult
  assert.deepEqual(live.get('c1').chapters.map(chapter => chapter.id), ['existing'])

  started.length = 0
  const scoped = update.checkLibraryUpdates(new Set(['a2', 'c1', 'removed']))
  assert.deepEqual(started, ['a2', 'c1'])
  await finish('a2')
  await finish('c1')
  assert.deepEqual((await scoped).results.map(result => result.comicId), ['a2', 'c1'])
  assert.equal((await update.checkLibraryUpdates(new Set())).totalCount, 0)
})

test('downloading a new Suwayomi chapter before a shelf check preserves its update and the old phone copy', async () => {
  const update = makeCheck()
  const serverId = 'suwayomi-local'
  const manga = { id: 7, title: 'Book' }
  const chapter = id => ({ id, mangaId: 7, sourceOrder: id, pageCount: 4, name: 'Chapter ' + id })
  const key = id => server.suwayomiChapterId(serverId, id)
  let remote = { manga, chapters: [chapter(11)] }
  let live = server.suwayomiComic(serverId, remote)
  live.personalNotes = 'Keep this'
  update.libraryStore = { listComicSummaries: () => [live], getComic: () => live, getComicSummary: () => live,
    upsertComic: comic => { live = comic } }
  update.remoteServerStore = { suwayomiClient: async () => ({ serverId, details: async () => remote }) }
  remote = { manga, chapters: [chapter(11), chapter(12), chapter(13)] }
  live = server.suwayomiShelfForDownload(live, server.suwayomiComic(serverId, remote, live), [key(12)])
  assert.deepEqual(live.chapters.map(row => row.id), [key(11), key(12)])
  const checked = (await update.checkLibraryUpdates()).results[0]
  assert.deepEqual(checked.addedChapterIds, [key(12), key(13)])
  assert.equal((await update.checkLibraryUpdates()).results[0].status, 'unchanged')
  remote = { manga, chapters: [chapter(13), chapter(11)] }
  assert.equal((await update.checkLibraryUpdates()).results[0].addedChapterIds, undefined)
  const detail = server.suwayomiComic(serverId, remote, live)
  server.retainSuwayomiChapters(detail, live, () => new Set([key(12)]))
  assert.ok(detail.chapters.some(row => row.id === key(12)))
  assert.equal(live.personalNotes, 'Keep this')

  // A successful refresh can remove even the last chapter. The phone still
  // owns the historical identities, but they are no longer server releases.
  const previous = live.chapters.map(row => row.id)
  remote = { manga, chapters: [] }
  const emptied = (await update.checkLibraryUpdates()).results[0]
  assert.equal(emptied.status, 'unchanged')
  assert.equal(emptied.newChapterCount, 0)
  assert.deepEqual(live.sourceMetadata.sharedChapterIds, [])
  assert.deepEqual(live.chapters.map(row => row.id), previous)
  assert.equal(live.personalNotes, 'Keep this')
  assert.deepEqual(server.suwayomiSavedCatalogue(live, () => new Set([key(12)])).chapters.map(row => row.id), [key(12)])
  assert.deepEqual(live.chapters.map(row => row.id), previous)
  remote = { manga, chapters: [chapter(13)] }
  assert.deepEqual((await update.checkLibraryUpdates()).results[0].addedChapterIds, [key(13)])
})

test('library updates honor per-source concurrency, overrides, fairness, and skip pre-filtering', async () => {
  const makeComics = (sourceId, count) => Array.from({ length: count }, (_, i) => ({
    id: `${sourceId}${i + 1}`, sourceRuntimeId: sourceId, chapterCount: 1, chapters: [{ id: 'existing' }],
  }))
  const comics = [...makeComics('a', 6), ...makeComics('b', 4), { id: 'skip1', sourceRuntimeId: 'c', chapterCount: 1, chapters: [] }]
  const live = new Map(comics.map(c => [c.id, c]))
  const pending = new Map()
  const started = []
  const update = makeCheck()
  update.skipComic = comic => comic.id === 'skip1' ? 'manual_only' : undefined
  update.resolveSourceConcurrency = sourceId => sourceId === 'a' ? 3 : 1
  update.libraryStore = {
    listComicSummaries: () => comics, getComic: id => live.get(id), getComicSummary: id => live.get(id),
    upsertComic: comic => live.set(comic.id, comic),
  }
  update.checkComic = (comic) => {
    started.push(comic.id)
    return new Promise(resolve => { pending.set(comic.id, resolve) })
  }
  const finish = async (id) => {
    pending.get(id)({ comicId: id, providerKind: 'source_runtime', sourceKey: id[0], status: 'unchanged',
      previousChapterCount: 1, newChapterCount: 1 })
    pending.delete(id)
    await tick()
  }
  const batch = update.checkLibraryUpdates()
  // Fair scheduler gives each source 1 slot before expanding source 'a' up to its limit of 3.
  assert.deepEqual(started, ['a1', 'b1', 'a2', 'a3'])
  assert.equal(started.includes('skip1'), false)
  await finish('a1')
  assert.equal(started.at(-1), 'a4')
  await finish('b1')
  assert.equal(started.at(-1), 'b2')
  for (const id of [...pending.keys()]) await finish(id)
  while (pending.size > 0) for (const id of [...pending.keys()]) await finish(id)
  const summary = await batch
  assert.equal(summary.skippedCount, 1)
  assert.equal(summary.unchangedCount, 10)

  // Configured total concurrency caps at 10 even when a single source allows 10 and another allows 4.
  const many = [...makeComics('x', 8), ...makeComics('y', 6)]
  const liveMany = new Map(many.map(c => [c.id, c]))
  const startedMany = []
  const pendingMany = new Map()
  const capped = makeCheck()
  capped.resolveSourceConcurrency = sourceId => sourceId === 'x' ? 8 : 4
  capped.libraryStore = { listComicSummaries: () => many, getComic: id => liveMany.get(id), getComicSummary: id => liveMany.get(id),
    upsertComic: comic => liveMany.set(comic.id, comic) }
  capped.checkComic = comic => {
    startedMany.push(comic.id)
    return new Promise(resolve => { pendingMany.set(comic.id, resolve) })
  }
  const manyBatch = capped.checkLibraryUpdates()
  assert.equal(startedMany.length, 10)
  assert.equal(startedMany.filter(id => id.startsWith('x')).length, 6)
  assert.equal(startedMany.filter(id => id.startsWith('y')).length, 4)
  while (pendingMany.size > 0) {
    for (const [id, resolve] of [...pendingMany.entries()]) {
      resolve({ comicId: id, providerKind: 'source_runtime', sourceKey: id[0], status: 'unchanged',
        previousChapterCount: 1, newChapterCount: 1 })
      pendingMany.delete(id)
    }
    await tick()
  }
  assert.equal((await manyBatch).unchangedCount, 14)
})

test('library batch caches private server clients and deduplicates identical OPDS feed fetches', async () => {
  const counts = { komgaLoad: 0, komgaCreate: 0, opdsLoad: 0, opdsCreate: 0, opdsFetch: 0 }
  const komgaBooks = [
    { id: 'k1', sourceKind: models.ComicSourceKind.KOMGA_REMOTE, remoteServerId: 'ks', remoteResourceId: 's1', chapterCount: 1, chapters: [{ id: 'ks:b1' }] },
    { id: 'k2', sourceKind: models.ComicSourceKind.KOMGA_REMOTE, remoteServerId: 'ks', remoteResourceId: 's2', chapterCount: 1, chapters: [{ id: 'ks:b2' }] },
  ]
  const opdsBooks = [
    { id: 'o1', title: 'O1', sourceKind: models.ComicSourceKind.OPDS_REMOTE, remoteServerId: 'os', remoteResourceId: 'p1', sourcePath: 'https://opds.invalid/feed', chapterCount: 1, chapters: [{ id: 'opds:c1', title: 'O1', pageCount: 1, pages: [{ uri: 'https://opds.invalid/1.jpg' }] }] },
    { id: 'o2', title: 'O2', sourceKind: models.ComicSourceKind.OPDS_REMOTE, remoteServerId: 'os', remoteResourceId: 'p2', sourcePath: 'https://opds.invalid/feed', chapterCount: 1, chapters: [{ id: 'opds:c2', title: 'O2', pageCount: 1, pages: [{ uri: 'https://opds.invalid/2.jpg' }] }] },
  ]
  const comics = [...komgaBooks, ...opdsBooks]
  const live = new Map(comics.map(c => [c.id, c]))
  const update = makeCheck(['checkKomgaComic', 'resolveKomgaCoverBackfillUri', 'komgaSeriesIdForComic', 'checkOpdsComic'])
  update.libraryStore = { listComicSummaries: () => comics, getComic: id => live.get(id), getComicSummary: id => live.get(id),
    upsertComic: comic => live.set(comic.id, comic) }
  update.remoteServerStore = {
    loadKomga: async () => { counts.komgaLoad += 1; return { server: { id: 'ks' } } },
    createKomgaClient: () => {
      counts.komgaCreate += 1
      return { listBooksForSeries: async (id) => [{ id: id === 's1' ? 'b1' : 'b2' }] }
    },
    loadOpds: async () => { counts.opdsLoad += 1; return { server: { id: 'os' } } },
    createOpdsClient: () => {
      counts.opdsCreate += 1
      return {
        fetchCatalog: async (url) => {
          counts.opdsFetch += 1
          return {
            feedUrl: url,
            publications: [
              { id: 'p1', title: 'O1' },
              { id: 'p2', title: 'O2' },
            ],
          }
        },
        readingPages: async (pub) => [{ href: `https://opds.invalid/${pub.id === 'p1' ? '1' : '2'}.jpg` }],
      }
    },
  }
  await update.checkLibraryUpdates()
  assert.deepEqual(counts, { komgaLoad: 1, komgaCreate: 1, opdsLoad: 1, opdsCreate: 1, opdsFetch: 1 })
  await update.checkLibraryUpdates()
  assert.deepEqual(counts, { komgaLoad: 2, komgaCreate: 2, opdsLoad: 2, opdsCreate: 2, opdsFetch: 2 },
    'batch cache clears at end of batch')
})

test('combined sources always call get_manga while separate sources reuse confirmed status for 24h and backfill on new chapters', async () => {
  const owner = serviceFile.statements.find(node => node.name?.text === 'LibraryUpdateService')
  const methods = owner.members.filter(node => [
    'checkSourceRuntimeComic', 'fetchSourceRuntimeDetail', 'fetchSourceRuntimeChapters', 'skippedResult',
    'publicationCache', 'sourceConcurrencyFor', 'flushPublicationStatusCache',
  ].includes(node.name?.text))
  const helpers = serviceFile.statements.filter(node => ts.isVariableStatement(node) || [
    'sourceMangaIdFromComic', 'sourceKeyForComic', 'safeLibraryUpdateSourceKey', 'providerKindForComic',
    'applySourcePublicationMetadata', 'updatedComicWithChapters',
  ].includes(node.name?.text))
  const tempDir = mkdtempSync(join(tmpdir(), 'koma-pub-cache-'))
  try {
    const events = []
    let date = 10_000
    let revision = '0'
    let detailFails = false
    let provideContext = true
    let remoteChapters = [{ id: 'ch1', title: 'Ch 1' }]
    let detailStatus = 'ongoing'
    const entry = { sourceId: 'fixture', manifestVersion: '1.0', enabled: true }
    const context = { owner: 'work' }
    const comic = {
      id: 'fixture:work', sourceRuntimeId: 'fixture', sourcePath: 'https://fixture.invalid/work',
      chapters: [{ id: 'ch1', title: 'Ch 1', pages: [] }], chapterCount: 1,
      sourceMetadata: { status: 'ongoing', sharedChapterIds: ['ch1'] },
    }
    const { UpdateCheck } = compile(`
      const { AppStrings, Date, DiagnosticLogger, MangaStatus, appSourceSettingsStore, sourceRuntimeEntryEnabled,
        fetchSourceMangaDetail, resolveSourceChapterList, safeLibraryUpdateFailureCode,
        LibraryPublicationStatusCache, sharedLibraryPublicationStatusCache, sameComicIdentity,
        reconcileSourceChapterIdentity, copyComicShell, mergeSourceChapters, setCompleteSourceChapterCatalog,
        enrichSourceChapterMetadata, assignComicSourceCover } = require('fixture')
      ${helpers.map(node => node.getText(serviceFile)).join('\n')}
      export class UpdateCheck { ${methods.map(node => node.getText(serviceFile)).join('\n')} }
    `, { fixture: {
      ...strings, ...report, ...models, ...publicationCacheModule,
      Date: { now: () => date }, DiagnosticLogger: { debug() {}, warn() {} },
      MangaStatus: { UNKNOWN: 'unknown', ONGOING: 'ongoing', COMPLETED: 'completed' },
      sourceRuntimeEntryEnabled: source => source.enabled,
      appSourceSettingsStore: { revisionForSource: () => revision, loadForSource: () => ({}) },
      reconcileSourceChapterIdentity: (_live, _mid, chapters) => ({ chapters, storedChapters: chapters, removedDuplicateIds: [] }),
      mergeSourceChapters: (_cur, chapters) => chapters,
      enrichSourceChapterMetadata: () => false,
      fetchSourceMangaDetail: async () => {
        events.push('detail')
        if (detailFails) throw Error('network')
        return { detail: { status: detailStatus }, chapterContext: provideContext ? context : undefined }
      },
      resolveSourceChapterList: async (_source, _id, _url, isCurrent, chapterContext) => {
        assert.equal(isCurrent(), true)
        events.push(chapterContext === context ? 'chapters with context' : 'chapters without context')
        return { resolved: true, chapters: remoteChapters }
      },
    } })
    const makeUpdater = () => {
      const update = new UpdateCheck()
      update.sourceRegistry = { lookup: () => ({ ok: true, entry }) }
      update.libraryStore = { getComic: () => comic }
      update.publicationStatusCache = new publicationCacheModule.LibraryPublicationStatusCache(tempDir)
      return update
    }
    const update = makeUpdater()
    const check = async (expected) => {
      await update.checkSourceRuntimeComic(comic, 1, () => {})
      assert.deepEqual(events.splice(0), expected)
    }
    // Combined source (returns chapterContext) always calls get_manga so chapters arrive in 1 hop.
    await check(['detail', 'chapters with context'])
    await check(['detail', 'chapters with context'])

    // Separate source (no chapterContext) records capability and reuses confirmed status for 24h.
    provideContext = false
    entry.manifestVersion = '2.0'
    await check(['detail', 'chapters without context'])
    await check(['chapters without context'])
    update.flushPublicationStatusCache()

    // Reloading from disk keeps the 24h skip decision across process restarts.
    const reloaded = makeUpdater()
    await reloaded.checkSourceRuntimeComic(comic, 1, () => {})
    assert.deepEqual(events.splice(0), ['chapters without context'])

    // Discovering a new chapter on a separate source backfills get_manga once.
    remoteChapters = [{ id: 'ch1', title: 'Ch 1' }, { id: 'ch2', title: 'Ch 2' }]
    await check(['chapters without context', 'detail'])
    remoteChapters = [{ id: 'ch1', title: 'Ch 1' }]

    // refreshWorkInfo, 24h expiry, and settings revision change all re-fetch get_manga.
    update.refreshWorkInfo = true
    await check(['detail', 'chapters without context'])
    update.refreshWorkInfo = false
    date += 24 * 60 * 60 * 1000
    await check(['detail', 'chapters without context'])
    revision = '1'
    detailFails = true
    await check(['detail', 'chapters without context'])
    detailFails = false
    await check(['detail', 'chapters without context'])
  } finally {
    rmSync(tempDir, { recursive: true, force: true })
  }
})
