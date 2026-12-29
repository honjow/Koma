const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs'), path = require('node:path'), vm = require('node:vm')
const ts = require((process.env.DEVECO_HOME || '/Applications/DevEco-Studio.app/Contents') + '/tools/hvigor/hvigor/node_modules/typescript')
const root = path.resolve(__dirname, '../entry/src/main/ets')
const clone = value => JSON.parse(JSON.stringify(value))
const preferenceData = new Map(), modules = new Map()
const rdb = require('./user_data_rdb_fixture.cjs').createRdbPort()
test.after(() => rdb.close())
let fixtureId = 0
const preferencePort = {
  async has(key) { return preferenceData.has(key) },
  async get(key, fallback) { return preferenceData.has(key) ? preferenceData.get(key) : fallback },
  async getAll() { return Object.fromEntries(preferenceData) },
  async put(key, value) { preferenceData.set(key, value) },
  async delete(key) { preferenceData.delete(key) }, async flush() {},
}
const ports = {
  'libkoma_source_runtime.so': {},
  'libkoma_archive.so': {},
  '@reader-kit/core': require('./reader_cancellation_fixture.cjs')(ts),
  '@kit.ArkData': { relationalStore: rdb.relationalStore, preferences: { getPreferences: async () => preferencePort } },
  '@kit.PerformanceAnalysisKit': { hiTraceMeter: { startTrace() {}, finishTrace() {} } },
  './KomaContentStorage': { komaContentStorageBase: context => context.filesDir, ensureKomaContentStorageBase: async context => context.filesDir,
    komaRuntimeStorageKey: context => context.filesDir },
  '@kit.ArkTS': { buffer: Buffer, taskpool: { execute: async (worker, batch) => worker(structuredClone(batch)) } },
  '@kit.CoreFileKit': { fileIo: { accessSync: () => false } },
  '../i18n/AppStrings': { AppStrings: { get: key => key } },
  '../diagnostics/DiagnosticLogger': { DiagnosticLogger: { warn() {}, debug() {}, error() {}, exception() {} } },
  '../sourceRuntime/SourceRuntimeAppRegistry': { sourceChapterOrderFor: () => undefined },
  '../sourceRuntime/SourceRuntimeRegistry': { sourceRuntimeEntryEnabled: entry => !!entry && entry.enabled !== false },
  '../sourceRuntime/SourceRuntimeWorkerClient': { executeSourceRequestInWorker: () => { throw Error('unexpected network') } },
  '../sourceRuntime/SourceWebSessionStore': { sourceHttpIdentityJson: () => '{}' },
  '../sourceRuntime/SourceRuntimeRunner': { diagnoseSourceOperation: (_request, execute) => execute() },
  '../sourceRuntime/SourceHostFeatures': { sourceRequestWithHostFeatures: request => request },
  '../sourceRuntime/SourceSettingsStore': { appSourceSettingsStore: { revisionForSource: () => '0', loadForSource: () => ({}) } },
  './SourceChapterListResolver': {}, './SourceChapterIdentityGuard': { protectedSourceChapterIds: () => undefined },
}
function load(file) {
  if (modules.has(file)) return modules.get(file)
  const exports = {}; modules.set(file, exports)
  const source = fs.readFileSync(path.join(root, file + '.ets'), 'utf8')
  const js = ts.transpileModule(source, { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 } }).outputText
  vm.runInNewContext(js, { exports, console, Map, Set, Date, Uint8Array, setTimeout, clearTimeout,
    ObservedV2: value => value, Trace: () => {},
    require(name) {
      // Run the real pure catalog merge without starting unrelated update providers.
      if (file === 'model/LibraryUpdateService' && name !== './SourceChapterMetadata') return {}
      if (ports[name]) return ports[name]
      if (name.startsWith('@kit.')) return {}
      if (name.startsWith('.')) return load(path.posix.normalize(path.posix.join(path.posix.dirname(file), name)))
      throw Error('Missing port ' + name)
    } })
  return exports
}
const core = load('model/SourceMangaMigration')
const { InMemoryReaderSessionStore, PersistentReaderSessionStore } = load('model/ReaderSessionStore')
const { InMemoryLibraryStore } = load('model/LibraryStore')
const persistenceModule = load('model/LibraryPersistence')
const { commitMangaMigration, inspectPreparedMigration } = load('model/SourceMangaMigrationService')
const tracking = load('model/TrackerModels')
const kind = load('model/ComicModels').ComicSourceKind.PRIVATE_LIBRARY

test('legacy EPUB page anchoring survives restart and a failed write leaves progress untouched', () => {
  let disk = { progress: [], sourceHistory: [], chapters: [] }, fail = false
  const adapter = { loadSnapshot: () => clone(disk), saveSnapshot(value) { if (fail) throw Error('disk full'); disk = clone(value) } }
  const store = new PersistentReaderSessionStore(adapter)
  store.saveProgress({ comicId:'epub', chapterId:'one', pageIndex:2, totalPages:5,
    progressRatio:0.6, completed:false, updatedAt:1 })
  assert.equal(store.flush(), true)
  const before = clone(store.getProgress('epub'))
  fail = true
  assert.equal(store.reconcileLocalArchivePositions('epub','one',['old-2','old-2'],false), false)
  assert.deepEqual(clone(store.getProgress('epub')), before)
  fail = false
  assert.equal(store.reconcileLocalArchivePositions('epub','one',['old-2','old-2'],false), true)
  let cold = new PersistentReaderSessionStore(adapter)
  assert.equal(cold.getChapterProgress('epub','one').pageId, 'old-2')
  assert.equal(cold.getProgress('epub').updatedAt, before.updatedAt)
  assert.equal(cold.reconcileLocalArchivePositions('epub','one',['old-0','old-2','old-4'],true), true)
  cold = new PersistentReaderSessionStore(adapter)
  assert.equal(cold.getProgress('epub').pageIndex, 1)
  assert.equal(cold.getProgress('epub').totalPages, 3)
  assert.equal(cold.getProgress('epub').updatedAt, before.updatedAt)
})

test('new ZIP imports and old persisted ZIPs both turn from image 9 to images 10 and 11', async () => {
  const { buildComicFromArchive } = load('import/ArchiveImportService')
  const { prepareLocalZipRepairs, isPersistedLocalZip } = load('import/LocalZipPageOrder')
  const correctedLocalZipPages = async chapter => (await prepareLocalZipRepairs([chapter], () => true))[0]?.ordered
  const { createReaderSessionConfigFromComic } = load('model/ReaderSessionStore')
  const names = Array.from({ length: 12 }, (_, index) => `${index + 1}.jpg`)
  const byCharacter = names.slice().sort()
  const pack = '/data/import/book/archive.zip'
  const importBook = (order) => buildComicFromArchive({ comicId: 'zip-work', archivePath: pack, zipPageArchive: pack,
    entries: byCharacter.map(path => ({ path })), orderedImagePaths: order }).comic
  const fresh = importBook(undefined)
  assert.deepEqual(clone(fresh.chapters[0].pages.map(page => page.fileName)), names)
  assert.equal(await correctedLocalZipPages(fresh.chapters[0]), undefined)

  const legacy = importBook(byCharacter)
  const chapter = legacy.chapters[0]
  assert.equal(isPersistedLocalZip(legacy), true)
  assert.deepEqual(clone(chapter.pages.slice(0, 4).map(page => page.fileName)), ['1.jpg', '10.jpg', '11.jpg', '12.jpg'])
  const oldImageTen = chapter.pages[1]
  const ordered = await correctedLocalZipPages(chapter)
  assert.deepEqual(clone(ordered.map(page => page.fileName)), names)
  assert.equal(ordered[9].id, oldImageTen.id)
  assert.equal(ordered[9].uri, oldImageTen.uri)
  assert.equal(oldImageTen.index, 1)

  let disk = { progress: [], sourceHistory: [], chapters: [] }
  const adapter = { loadSnapshot: () => clone(disk), saveSnapshot(value) { disk = clone(value) } }
  const store = new PersistentReaderSessionStore(adapter)
  store.saveProgress({ comicId: legacy.id, chapterId: chapter.id, pageIndex: 1, totalPages: 12,
    progressRatio: 2 / 12, completed: false, updatedAt: 23 })
  assert.equal(store.flush(), true)
  const savedTimestamp = store.getProgress(legacy.id).updatedAt
  assert.equal(store.openPageIndex(createReaderSessionConfigFromComic(legacy, chapter.id, undefined, false), 'resume'), 1)
  assert.equal(store.reconcileLocalArchivePositions(legacy.id, chapter.id, [oldImageTen.id, oldImageTen.id], false), true)
  chapter.pages = ordered
  const cold = new PersistentReaderSessionStore(adapter)
  const config = createReaderSessionConfigFromComic(legacy, chapter.id, undefined, false)
  assert.deepEqual(clone(config.pageUris.slice(8, 11).map(uri => decodeURIComponent(uri.split('/').pop()))),
    ['9.jpg', '10.jpg', '11.jpg'])
  assert.equal(cold.openPageIndex(config, 'resume'), 9)
  assert.equal(cold.reconcileLocalArchivePositions(legacy.id, chapter.id, config.pageIds, true), true)
  assert.equal(cold.getProgress(legacy.id).pageIndex, 9)
  assert.equal(cold.getProgress(legacy.id).updatedAt, savedTimestamp)
})

test('ZIP repair skips ambiguous chapters, drops stale work and never mutates the old catalog', async () => {
  const { prepareLocalZipRepairs, matchesLocalZipRepair } = load('import/LocalZipPageOrder')
  const entry = (name, index) => ({ id: 'p' + index, index, uri: 'file:///root/import/b/extract/' + name + '.jpg' })
  const original = { id: 'c', pageCount: 3, pages: [1, 10, 2].map(entry) }
  const badId = clone(original), badPath = clone(original), missing = clone(original), custom = clone(original)
  badId.pages[1].id = badId.pages[0].id
  badPath.pages[1].uri = badPath.pages[0].uri
  missing.pageCount++
  custom.pages.reverse()
  const chapters = [badId, badPath, missing, custom, original]
  let active = true
  const pending = prepareLocalZipRepairs(chapters, () => active)
  active = false
  assert.equal((await pending).length, 0)
  const repairs = await prepareLocalZipRepairs(chapters, () => true)
  assert.equal(repairs.length, 1)
  assert.equal(repairs[0].index, 4)
  assert.equal(matchesLocalZipRepair(chapters, repairs[0]), true)
  assert.deepEqual(clone(repairs[0].ordered.map(p => p.id)), ['p0', 'p2', 'p1'])
  assert.deepEqual(original.pages.map(p => p.index), [0, 1, 2])
  original.pages[1].uri = 'file:///root/import/b/extract/changed.jpg'
  assert.equal(matchesLocalZipRepair(chapters, repairs[0]), false)
})

test('target preparation reuses a complete preview but rejects a changed source, route or incomplete catalog', async () => {
  const { prepareMangaMigration } = load('model/SourceMangaMigrationService')
  const { sourceMangaDetailSnapshotCache: cache } = load('model/SourceMangaDetailSnapshotCache')
  const entry = { sourceId: 'preview', manifestVersion: '1', wasmByteCount: 1, wasmBytes: new Uint8Array([0]) }
  let currentEntry = entry
  const registry = { lookup: () => ({ entry: currentEntry }) }
  const manga = { id: 'work', sourceId: 'preview', title: 'Series', url: 'https://owned.invalid/work' }
  const snapshot = { detail: { ...manga, chapterCount: 1 }, chaptersResolved: true,
    chapters: [{ id: 'chapter-1', title: 'Chapter 1', chapterNumber: 1 }], excludedChapterIds: ['ad'] }
  cache.write(entry, manga.sourceId, manga.id, snapshot, '0')
  const prepared = await prepareMangaMigration(registry, manga, () => true)
  assert.equal(prepared.comic.chapters.length, 1)
  assert.equal(prepared.comic.sourceRuntimeId, 'preview')
  assert.deepEqual(clone(prepared.comic.sourceMetadata.excludedChapterIds), ['ad'])
  await assert.rejects(prepareMangaMigration(registry, manga, () => false), /migration_source_changed/)
  await assert.rejects(prepareMangaMigration(registry, { ...manga, url: 'https://owned.invalid/other' }, () => true), /unexpected network/)
  // Registry entries are recreated on restart. Stable package identity owns
  // this local snapshot, so an equal source object reuses the same catalog.
  currentEntry = { ...entry }
  assert.equal((await prepareMangaMigration(registry, manga, () => true)).comic.chapters.length, 1)
  currentEntry = { ...entry, manifestVersion: '2' }
  await assert.rejects(prepareMangaMigration(registry, manga, () => true), /unexpected network/)
  cache.write(currentEntry, manga.sourceId, manga.id, { ...snapshot, chaptersResolved: false }, '0')
  await assert.rejects(prepareMangaMigration(registry, manga, () => true), /unexpected network/)
})
function book(id, numbers = [1, 2, 3]) {
  return { id, title: 'Same series', sourceKind: kind, sourceRuntimeId: id + '-source', remoteResourceId: id + '-work',
    sourcePath: 'https://owned.invalid/' + id, sortTitle: 'same series', preferredDirection: 'right_to_left',
    categoryIds: [], chapterCount: numbers.length, pageCount: 0, createdAt: 1, updatedAt: 1, lastImportedAt: 1,
    chapters: numbers.map((number, index) => ({ id: id + '-' + number, comicId: id, title: 'Chapter ' + number,
      index, chapterNumber: number, sortKey: '' + index, sourcePath: '' + number, pages: [], pageCount: 0, createdAt: 1, updatedAt: 1 })) }
}
function read(comic, number) { return { comicId: comic.id, chapterId: comic.id + '-' + number, isRead: true, updatedAt: 10 } }
test('bookmarks persist independently of read state, survive reading changes and transfer without marking unread chapters read', () => {
  let disk = { progress: [], sourceHistory: [], chapters: [] }, fail = false
  const adapter = { loadSnapshot: () => clone(disk), saveSnapshot: value => { if (fail) throw Error('disk failure'); disk = clone(value) } }
  const store = new PersistentReaderSessionStore(adapter)
  assert.equal(store.commitChapterBookmark('old', 'old-1', true), true)
  assert.equal(store.isChapterRead('old', 'old-1'), false)
  assert.equal(store.getProgress('old'), undefined)
  store.commitChapterReadStates([{ comicId: 'old', chapterId: 'old-1', isRead: true }])
  store.commitChapterReadStates([{ comicId: 'old', chapterId: 'old-1', isRead: false }])
  assert.equal(store.isChapterBookmarked('old', 'old-1'), true)
  const reloaded = new PersistentReaderSessionStore(adapter)
  assert.equal(reloaded.isChapterBookmarked('old', 'old-1'), true)
  const plan = core.planMangaMigrationReadState(book('old'), book('new'), reloaded.listChapterStates())
  assert.equal(reloaded.commitMigrationReadPlan(plan), true)
  assert.equal(reloaded.isChapterBookmarked('new', 'new-1'), true)
  assert.equal(reloaded.isChapterRead('new', 'new-1'), false)
  fail = true
  assert.equal(store.commitChapterBookmark('old', 'old-1', false), false)
  assert.equal(store.isChapterBookmarked('old', 'old-1'), true)
})
test('cross-source read transfer ignores display order, keeps unread gaps and never carries source page identity', () => {
  const source = book('old', [3, 2, 1]), target = book('new', [1, 2, 3])
  const plan = core.planMangaMigrationReadState(source, target, [read(source, 1), read(source, 3)], {
    comicId: 'old', chapterId: 'old-2', pageId: 'old-image', pageIndex: 8, totalPages: 10,
    progressRatio: .9, completed: false, updatedAt: 7, columnMode: 'odd_left',
  })
  assert.deepEqual(clone(plan.states).map(row => row.chapterId), ['new-1', 'new-3'])
  assert.equal(plan.progress.chapterId, 'new-2'); assert.equal(plan.progress.pageIndex, 0)
  assert.equal(plan.progress.pageId, undefined); assert.equal(plan.progress.columnMode, undefined)
  assert.equal(plan.progress.updatedAt, 7)
  const owned = { comicId: 'new', chapterId: 'new-3' }
  assert.equal(core.planMangaMigrationReadState(source, target, [], undefined, owned).progress, undefined)
})
test('restarted volume numbers require unique correspondence and ambiguous chapters stay unmatched', () => {
  const source = book('old', [1, 1]), target = book('new', [1, 1])
  source.chapters.forEach((row, index) => { row.id += index; row.volumeNumber = '' + (index + 1) })
  target.chapters.forEach((row, index) => { row.id += index; row.volumeNumber = '' + (index + 1) })
  assert.equal(core.migrationChapterMatch(source.chapters[1], source.chapters, target.chapters).id, target.chapters[1].id)
  target.chapters[0].volumeNumber = '2'
  const state = { comicId: source.id, chapterId: source.chapters[1].id, isRead: true, updatedAt: 1 }
  assert.equal(core.planMangaMigrationReadState(source, target, [state]).unmatchedReadCount, 1)
  const one = book('one', [1]), another = book('another', [1])
  one.chapters[0].volumeNumber = '1'; another.chapters[0].volumeNumber = '2'
  assert.equal(core.migrationChapterMatch(one.chapters[0], one.chapters, another.chapters), undefined)
  assert.deepEqual(clone(core.migrationCategoryIds({ categoryIds: ['favorite'] }, { categoryIds: ['custom:1'] }, true)), ['custom:1', 'favorite'])
})

test('local detail snapshots survive reconstruction but reject package or settings changes', () => {
  const { SourceMangaDetailSnapshotCache } = load('model/SourceMangaDetailSnapshotCache')
  const cache = new SourceMangaDetailSnapshotCache(), persisted = [], cleared = []
  cache.setPersistence({ persist: records => persisted.push(records), clear: () => cleared.push(true) })
  const entry = { sourceId: 'source.test', manifestId: 'pkg', manifestVersion: '1.0.0', wasmByteCount: 42,
    wasmBytes: new Uint8Array([1]) }
  const snapshot = { detail: { id: 'work', title: 'Series', chapterCount: 1, isInLibrary: false },
    chapters: [{ id: 'chapter-1', title: 'Chapter 1', isRead: false, isDownloaded: false }], chaptersResolved: true }
  cache.write(entry, 'source.test', 'work', { ...snapshot, chaptersResolved: false }, '0', 'settings-a')
  assert.equal(persisted.length, 0)
  cache.write(entry, 'source.test', 'work', snapshot, '0', 'settings-a')
  assert.equal(persisted.length, 1)
  assert.equal(cache.read(entry, 'source.test', 'work', undefined, 'settings-a').chapters[0].id, 'chapter-1')
  const restored = new SourceMangaDetailSnapshotCache()
  restored.restore(cache.persistenceRecords())
  assert.equal(restored.read(entry, 'source.test', 'work', undefined, 'settings-a').detail.title, 'Series')
  assert.equal(restored.read(entry, 'source.test', 'work', undefined, 'settings-b'), undefined)
  assert.equal(restored.read({ ...entry, manifestVersion: '1.0.1' },
    'source.test', 'work', undefined, 'settings-a'), undefined)
  cache.clear()
  assert.equal(cleared.length, 1)
  restored.clear()
})

test('reader chronology updates the matching live detail catalog without starting a persistence write', () => {
  const { SourceMangaDetailSnapshotCache } = load('model/SourceMangaDetailSnapshotCache')
  const cache = new SourceMangaDetailSnapshotCache()
  const entry = { sourceId: 'source.test', manifestId: 'pkg', manifestVersion: '1.0.0', wasmByteCount: 42 }
  const mangaUrl = 'https://example.test/work'
  const original = { id: 'current', title: 'Current' }
  const resolved = [{ id: 'previous', title: 'Previous', readingOrder: 10 }, { ...original, readingOrder: 11 },
    { id: 'next', title: 'Next', readingOrder: 12 }]
  let persisted = 0
  cache.setPersistence({ persist: () => { persisted++ }, clear() {} })
  cache.write(entry, entry.sourceId, 'work', { detail: { id: 'work', title: 'Series', url: mangaUrl },
    chapters: [original], chaptersResolved: true }, '0', 'settings-a')
  cache.rememberVerifiedReaderCatalog(entry, 'work', `${mangaUrl}/other`, '0', resolved)
  cache.rememberVerifiedReaderCatalog(entry, 'work', mangaUrl, 'old', resolved)
  assert.equal(cache.read(entry, entry.sourceId, 'work', mangaUrl).chapters.length, 1)
  cache.rememberVerifiedReaderCatalog(entry, 'work', mangaUrl, '0', resolved)
  const reopened = cache.read(entry, entry.sourceId, 'work', mangaUrl)
  assert.deepEqual(clone(reopened.chapters.map(chapter => chapter.readingOrder)), [10, 11, 12])
  assert.equal(reopened.chaptersResolved, true)
  assert.equal(persisted, 1)
})

test('a failed Reader persistence commit restores old memory and disk, and a retry preserves read timestamps', () => {
  let disk = { progress: [], sourceHistory: [], chapters: [] }, fail = true
  const store = new PersistentReaderSessionStore({ load: () => [], loadSnapshot: () => clone(disk),
    saveSnapshot(value) { if (fail) throw Error('disk failure'); disk = clone(value) } })
  const plan = { states: [{ comicId: 'new', chapterId: 'chapter', isRead: true, updatedAt: 4 }],
    progress: { comicId: 'new', chapterId: 'chapter', pageIndex: 0, totalPages: 0, completed: true, progressRatio: 0, updatedAt: 4 } }
  assert.equal(store.commitMigrationReadPlan(plan), false)
  assert.equal(store.isChapterRead('new', 'chapter'), false); assert.equal(store.getProgress('new'), undefined)
  assert.equal(disk.progress.length, 0)
  fail = false; assert.equal(store.commitMigrationReadPlan(plan), true)
  assert.equal(new PersistentReaderSessionStore({ loadSnapshot: () => clone(disk) }).getProgress('new').updatedAt, 4)
})
async function fixture() {
  preferenceData.clear()
  const library = new InMemoryLibraryStore(), source = book('old'), target = book('new')
  source.categoryIds = ['favorite']; library.addComic(source)
  const context = { filesDir: '/owned-test-' + ++fixtureId }
  const db = await load('model/UserDataDatabase').openUserDataDatabase(context)
  const shelf = new (load('model/LibraryRdbStorage').LibraryRdbStorage)(db)
  await shelf.migrate({ schemaVersion: 1, comics: [persistenceModule.persistComic(source)] })
  const persistence = new persistenceModule.LibraryStorePersistenceService(library, { databaseForEdits: () => shelf })
  const reader = new InMemoryReaderSessionStore()
  reader.markChapterReadState('old', 'old-1', true)
  reader.saveProgress({ comicId: 'old', chapterId: 'old-2', pageIndex: 3, totalPages: 5, progressRatio: .8, completed: false, updatedAt: 1 })
  const entry = { sourceId: target.sourceRuntimeId, enabled: true }
  const prepared = { comic: target, entry, settingsRevision: '0', chapters: [],
    manga: { sourceId: target.sourceRuntimeId, id: target.remoteResourceId } }
  const registry = { lookup: () => ({ entry }) }
  return { library, source, target, reader, context, registry, prepared, persistence,
    disk: () => JSON.stringify(shelf.read()), failPersistence: () => rdb.failNextCommit('disk failure'),
    failTracker: () => db.executeSync("CREATE TRIGGER fail_tracker BEFORE INSERT ON tracker_mappings " +
      "WHEN NEW.comic_id = 'new' BEGIN SELECT RAISE(ABORT, 'storage failure'); END") }
}
test('copy and move persist destination state first; moving keeps original history and confirmed tracker bindings', async () => {
  for (const copy of [true, false]) {
    const f = await fixture(), store = new tracking.TrackerPreferencesStore(f.context)
    await store.saveComicMappings([{ comicId: 'old', providerId: 'anilist', providerTitleId: '123',
      mappingState: 'confirmed', userConfirmed: true, createdAt: 1 }])
    await commitMangaMigration(f.context, f.registry, f.library, f.persistence, f.reader, 'old', f.prepared,
      { copy, categories: true, readProgress: true })
    assert.equal(!!f.library.getComic('old'), copy)
    assert.equal(f.reader.isChapterRead('new', 'new-1'), true)
    assert.equal(f.reader.getProgress('new').chapterId, 'new-2')
    assert.equal(f.library.getComic('new').categoryIds[0], 'favorite')
    assert.equal((await store.listComicMappings('new'))[0].providerTitleId, '123')
    assert.equal(f.reader.getProgress('old').chapterId, 'old-2')
    if (!copy) assert.equal(f.reader.getSourceHistory('old').mangaId, 'old-work')
    assert.equal(JSON.parse(f.disk()).comics.some(row => row.id === 'old'), copy)
  }
})
test('failed destination or tracker writes never remove the original shelf entry', async () => {
  for (const stage of ['library', 'tracking']) {
    const f = await fixture()
    if (stage === 'library') f.failPersistence()
    else {
      const store = new tracking.TrackerPreferencesStore(f.context)
      await store.saveComicMappings([{ comicId: 'old', providerId: 'anilist', providerTitleId: '123',
        mappingState: 'confirmed', userConfirmed: true, createdAt: 1 }])
      f.failTracker()
    }
    await assert.rejects(commitMangaMigration(f.context, f.registry, f.library, f.persistence, f.reader, 'old', f.prepared,
      { copy: false, categories: true, readProgress: true }), stage === 'library' ? /disk failure/ : /storage failure/)
    assert.ok(f.library.getComic('old')); assert.ok(JSON.parse(f.disk()).comics.some(row => row.id === 'old'))
  }
})
test('destination tracker choices survive migration and copying does not perform remote requests', async () => {
  const f = await fixture(), store = new tracking.TrackerPreferencesStore(f.context)
  await store.saveComicMappings([
    { comicId: 'old', providerId: 'anilist', providerTitleId: '123', mappingState: 'confirmed', userConfirmed: true, createdAt: 1 },
    { comicId: 'new', providerId: 'anilist', providerTitleId: '456', mappingState: 'confirmed', userConfirmed: true, createdAt: 1 },
  ])
  await store.copyComicMappings('old', 'new')
  assert.equal((await store.listComicMappings('new'))[0].providerTitleId, '456')
  assert.equal((await store.listComicMappings('old'))[0].providerTitleId, '123')
})

test('migration source choice survives a new store, keeps order and explicit empty selection', async () => {
  preferenceData.clear()
  const { MangaMigrationPreferencesStore } = load('model/MangaMigrationPreferencesStore')
  const first = new MangaMigrationPreferencesStore({ filesDir: 'owned' })
  assert.deepEqual(clone(await first.loadOptions()), { deepSearch: false, prioritizeChapters: false })
  await first.save(['source-b', 'source-a', 'source-b'])
  assert.deepEqual(clone(await new MangaMigrationPreferencesStore({ filesDir: 'owned' }).load()), ['source-b', 'source-a'])
  await first.save([])
  assert.deepEqual(clone(await new MangaMigrationPreferencesStore({ filesDir: 'owned' }).load()), [])
  await first.saveOptions({ deepSearch: true, prioritizeChapters: true })
  assert.deepEqual(clone(await new MangaMigrationPreferencesStore({ filesDir: 'owned' }).loadOptions()),
    { deepSearch: true, prioritizeChapters: true })
})

test('migration preferences isolate native and server choices across overlapping saves and failed flush', async () => {
  preferenceData.clear()
  const { MangaMigrationPreferencesStore } = load('model/MangaMigrationPreferencesStore')
  const open = scope => new MangaMigrationPreferencesStore({ filesDir: 'owned' }, scope)
  const a = open('alpha'), b = open('beta')
  const options = { deepSearch: true, prioritizeChapters: false }
  await Promise.all([open().save(['local']), a.save(['901', '902']), b.save(['902']), a.saveOptions(options)])
  const flush = preferencePort.flush
  try {
    preferencePort.flush = async () => { preferencePort.flush = flush; throw new Error('disk full') }
    await assert.rejects(a.save([]), /disk full/)
  } finally { preferencePort.flush = flush }
  await b.save(['903'])
  assert.deepEqual(clone(await open().load()), ['local'])
  assert.deepEqual(clone(await open('alpha').load()), ['901', '902'])
  assert.deepEqual(clone(await open('alpha').loadOptions()), options)
  assert.deepEqual(clone(await open('beta').load()), ['903'])
  assert.equal((await open('beta').loadOptions()).deepSearch, false)
})

test('migration search uses only selected sources in saved order and publishes each result independently', async () => {
  const source = fs.readFileSync(path.join(root, 'model/CrossSearchService.ets'), 'utf8')
  const ast = ts.createSourceFile('cross.ts', source, ts.ScriptTarget.Latest, true)
  const owner = ast.statements.find(n => ts.isClassDeclaration(n) && n.name.text === 'CrossSearchService')
  const names = ['search', 'selectedSourceSummaries', 'sourceMatchesFilter', 'pendingSections']
  const methods = owner.members.filter(n => names.includes(n.name?.getText(ast))).map(n => n.getText(ast)).join('\n')
  const exports = {}, registry = ['a', 'b', 'unselected'].map(sourceId => ({ sourceId, displayName: sourceId }))
  const js = ts.transpileModule('export class Subject { ' + methods + ' }', { compilerOptions: {
    module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 } }).outputText
  vm.runInNewContext(js, { exports, console,
    DEFAULT_SEARCH_MATCH_MODE: load('model/SearchMatchMode').DEFAULT_SEARCH_MATCH_MODE,
    DiagnosticLogger: { begin: () => ({ finish() {}, fail() {} }) },
    AppStrings: { get: k => k }, appSourceRuntimeRegistry: { listInstalledSearchSources: () => registry },
    isCrossSearchQueryMeaningful: q => q.trim().length > 0 })
  const service = new exports.Subject(), started = [], published = [], complete = new Map()
  service.cancelPendingSearch = () => { service.pagedSearchRuns = [] }
  service.sourceSupportsSearch = () => true
  service.stateSection = id => ({ id })
  service.searchWasmSource = source => {
    started.push(source.sourceId)
    return new Promise(resolve => complete.set(source.sourceId, () => resolve({ section: { id: source.sourceId } })))
  }
  assert.deepEqual(clone(service.pendingSections('source', ['b', 'a'])).map(s => s.id), ['wasm:b', 'wasm:a'])
  const running = service.search('query', 'source', section => published.push(section.id), undefined, ['b', 'a'])
  assert.deepEqual(started, ['b', 'a'])
  complete.get('b')(); await Promise.resolve(); await Promise.resolve()
  assert.deepEqual(published, ['b'])
  complete.get('a')(); assert.deepEqual(clone(await running).map(s => s.id), ['b', 'a'])
})

test('read preview is local, reserves later matches and separates bookmarks, resume and missing reads', () => {
  const source = book('old', [1, 2, 3, 4]), target = book('new', [4, 11, 12, 13])
  const states = [1, 2, 4].map(i => ({ comicId: 'old', chapterId: 'old-' + i, isRead: i !== 2,
    bookmarked: i === 2, updatedAt: i }))
  const resume = { comicId: 'old', chapterId: 'old-3', pageIndex: 9, totalPages: 30, progressRatio: .3, updatedAt: 5 }
  const before = clone([source, target, states, resume])
  const preview = core.inspectMangaMigrationReadPlan(source, target, states, resume)
  assert.deepEqual([source, target, states, resume], before)
  assert.deepEqual(Array.from(preview.unmatched, x => x.id), ['old-1', 'old-2', 'old-3'])
  assert.deepEqual([...preview.occupiedTargetIds], ['new-4'])
  assert.equal(preview.plan.unmatchedReadCount, 1)
  assert.equal(preview.plan.progress, undefined)
  const run = (pairs, existing) => core.planMangaMigrationReadState(source, target, states, resume, existing,
    new Map(pairs.map(([x, y]) => ['old-' + x, 'new-' + y])))
  for (const pairs of [[[1, 4], [4, 12]], [[1, 11], [2, 11]], [[2, 11], [1, 11]], [[1, 99]], [[1, 13], [3, 13]]]) {
    assert.deepEqual(run(pairs), preview.plan)
  }
  const valid = [[1, 11], [2, 12], [3, 13], [4, 11], [99, 12]]
  const plan = run(valid)
  assert.equal(plan.unmatchedReadCount, 0)
  assert.equal(plan.states.find(s => s.chapterId === 'new-12').bookmarked, true)
  assert.equal(plan.states.find(s => s.chapterId === 'new-4').isRead, true)
  assert.deepEqual(clone(plan.progress), { comicId: 'new', chapterId: 'new-13', pageIndex: 0,
    totalPages: 0, progressRatio: 0, completed: false, updatedAt: 5 })
  assert.equal(run(valid, { comicId: 'new', chapterId: 'new-4' }).progress, undefined)
  const completed = core.planMangaMigrationReadState(source, target, [], { ...resume, completed: true }, undefined,
    new Map([['old-3', 'new-13']]))
  assert.equal(completed.progress.completed, true)
  assert.equal(completed.states[0].isRead, true)
})

test('prepared local migration previews and revalidates approvals after merging an existing destination', async () => {
  for (const changed of [false, true]) {
    const f = await fixture()
    assert.equal(f.reader.commitChapterBookmark('old', 'old-1', true), true)
    const existing = book('new', [11, 12])
    persistenceModule.upsertComicAndPersistLibraryStore(f.library, f.persistence, existing)
    f.prepared.comic = book('new', [21])
    f.prepared.chapters = clone(f.prepared.comic.chapters)
    const disk = f.disk()
    const { target, inspection } = inspectPreparedMigration(f.context, f.library, f.reader, 'old', f.prepared)
    assert.equal(f.disk(), disk)
    assert.deepEqual(Array.from(target.chapters, c => c.id), ['new-21', 'new-11', 'new-12'])
    assert.equal(inspection.plan.unmatchedReadCount, 1)
    assert.equal(f.reader.getProgress('new'), undefined)
    const approved = new Map([['old-1', 'new-11'], ['old-2', 'new-12']])
    if (changed) f.prepared.chapters[0].chapterNumber = 2
    const result = await commitMangaMigration(f.context, f.registry, f.library, f.persistence, f.reader, 'old', f.prepared,
      { copy: true, categories: false, readProgress: true }, approved)
    assert.equal(result.unmatchedReadCount, 0)
    assert.equal(f.reader.isChapterRead('new', 'new-11'), true)
    assert.equal(f.reader.isChapterBookmarked('new', 'new-11'), true)
    const position = f.reader.getProgress('new')
    assert.equal(position.chapterId, changed ? 'new-21' : 'new-12')
    assert.deepEqual([position.pageIndex, position.totalPages, position.progressRatio], [0, 0, 0])
  }
})
