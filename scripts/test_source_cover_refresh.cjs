// Executes the production metadata helper and existing persistence transaction; no device or network.
const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const ts = require(process.env.KOMA_TYPESCRIPT || '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const { createRdbModelLoader } = require('./user_data_rdb_fixture.cjs')
const load = createRdbModelLoader(ts, {
  '@kit.ArkData': {}, '@kit.CoreFileKit': { fileIo: fs }, '@kit.ArkTS': {},
  '@kit.CryptoArchitectureKit': {}, '@kit.PerformanceAnalysisKit': {}, '@kit.BasicServicesKit': {},
  '@kit.LocalizationKit': { i18n: { System: { getSystemLocale: () => 'zh-CN' } }, intl: { Collator: Intl.Collator } },
  '../i18n/AppStrings': { AppStrings: { get: key => key } },
  '../diagnostics/DiagnosticLogger': { DiagnosticLogger: { warn() {}, exception() {} } },
  '../sourceRuntime/SourceSubscriptionStorage': {}, '../sourceRuntime/SourceRuntimeRegistry': {},
  '@reader-kit/core': require('./reader_cancellation_fixture.cjs')(ts),
  'libkoma_archive.so': {}, './SourceRequiredImageDecode': {}, './SourceTextOverlay': {},
})
const comics = load('model/ComicModels')
const persistence = load('model/LibraryPersistence')
const { sourceChapterDisplayRows } = load('model/SourceChapterVisibility')
const sequenceExports = load('model/ReaderChapterSequence')
const { InMemoryReaderSessionStore } = load('model/ReaderSessionStore')
const { OfflineDownloadStatus } = load('model/OfflineDownloadStore')
const { isOfflineDownloadTaskPending } = load('model/OfflineDownloadQueueStore')
const { sameMangaDetail } = load('model/MangaDetailModels')
// Compare persisted values without treating an unset optional property as a content change.
const clone = value => JSON.parse(JSON.stringify(value))
const refresh = persistence.refreshSourceComicCoverAndPersistLibraryStore
function fixture() {
  const original = { id: 'owned-work', sourceKind: 'private_library', sourceRuntimeId: 'owned-source', remoteResourceId: 'owned-remote',
    coverUri: 'https://owned.invalid/old', title: 'Owned title', sourcePath: 'https://source.invalid/work', createdAt: 1, updatedAt: 2, lastImportedAt: 3,
    chapters: [{ id: 'owned-chapter', pages: [{ id: 'owned-page', uri: 'file://owned-cache' }], index: 0 }],
    chapterCount: 458, pageCount: 18, categoryIds: ['owned-category'], localMetadata: { titleOverride: 'keep', authors: ['Author'] }, personalNotes: 'note' }
  const store = { values: { [original.id]: clone(original) }, getComic(id) { return this.values[id] }, getComicSummary(id) { return this.getComic(id) },
    addComic(row) { this.values[row.id] = row },
    upsertComic(row) { this.values[row.id] = row }, listComics() { return Object.values(this.values) }, listComicSummaries() { return Object.values(this.values) } }
  let saves = 0
  return { original, store, service: { persist() { saves++ }, persistExistingWorks() { saves++ } }, saves: () => saves }
}
test('fresh cover changes only the cover field and persists once, preserving chapter/cache/category/order data', () => {
  const f = fixture()
  assert.equal(refresh(f.store, f.service, 'owned-work', 'owned-source', 'owned-remote', 'https://owned.invalid/new'), true)
  assert.deepEqual(clone(f.store.getComic('owned-work')), { ...f.original, coverUri: 'https://owned.invalid/new' })
  assert.equal(f.saves(), 1)
  assert.equal(refresh(f.store, f.service, 'owned-work', 'owned-source', 'owned-remote', 'https://owned.invalid/new'), false)
  assert.equal(f.saves(), 1)
})

test('changed source artwork invalidates only its derived cover, while retained custom artwork keeps its enhancement', () => {
  const f = fixture(), row = f.store.getComic('owned-work')
  row.enhancedCoverUri = 'file://enhanced-old'; row.enhancedCoverModel = 'system'
  refresh(f.store, f.service, row.id, row.sourceRuntimeId, row.remoteResourceId, 'https://owned.invalid/new')
  assert.equal(comics.comicDisplayCover(f.store.getComic(row.id)), 'https://owned.invalid/new')
  const target = { coverUri: 'https://other.invalid/target' }
  comics.copyComicPersonalFields(row, target)
  assert.equal(target.enhancedCoverUri, undefined)
  row.customCoverUri = 'file://custom'; row.coverUri = row.customCoverUri
  comics.copyComicPersonalFields(row, target)
  comics.assignComicSourceCover(target, 'https://other.invalid/target')
  assert.equal(target.sourceCoverUri, 'https://other.invalid/target')
  assert.equal(comics.comicDisplayCover(target), 'file://enhanced-old')
  assert.equal(target.enhancedCoverModel, 'system')
})
test('missing/wrong identity, local work, empty/invalid cover never writes or removes the existing cover', () => {
  for (const [id, sourceId, mangaId, cover] of [
    ['missing', 'owned-source', 'owned-remote', 'https://owned.invalid/new'],
    ['owned-work', 'other-source', 'owned-remote', 'https://owned.invalid/new'],
    ['owned-work', 'owned-source', 'other-remote', 'https://owned.invalid/new'],
    ['owned-work', 'owned-source', 'owned-remote', ''],
    ['owned-work', 'owned-source', 'owned-remote', undefined],
    ['owned-work', 'owned-source', 'owned-remote', 'file://wrong'],
  ]) {
    const f = fixture()
    assert.equal(refresh(f.store, f.service, id, sourceId, mangaId, cover), false)
    assert.deepEqual(f.store.getComic('owned-work'), f.original)
    assert.equal(f.saves(), 0)
  }
  const f = fixture(); f.store.values['owned-work'].sourceKind = 'local_folder'
  assert.equal(refresh(f.store, f.service, 'owned-work', 'owned-source', 'owned-remote', 'https://owned.invalid/new'), false)
  assert.equal(f.saves(), 0)
})
test('persistence failure rolls back the live owner and rethrows the original error', () => {
  const f = fixture(), failure = new Error('owned failure')
  assert.throws(() => refresh(f.store, { persist() { throw failure }, persistExistingWorks() { throw failure } }, 'owned-work', 'owned-source', 'owned-remote', 'https://owned.invalid/new'), e => e === failure)
  assert.deepEqual(f.store.getComic('owned-work'), f.original)
})

test('uninstall retains public source identity without touching library content, and failed persistence rolls back', () => {
  const retain = persistence.retainLibrarySourceNameAndPersist, f = fixture()
  assert.equal(retain(f.store, f.service, 'owned-source', 'Original source'), true)
  assert.deepEqual(clone(f.store.getComic('owned-work')), { ...f.original, sourceMetadata: { sourceName: 'Original source' } })
  assert.equal(retain(f.store, f.service, 'owned-source', 'Original source'), false)
  assert.equal(retain(f.store, f.service, 'different-source', 'Other'), false)
  assert.equal(f.saves(), 1)
  const before = structuredClone(f.store.values), failure = new Error('disk unavailable')
  assert.throws(() => retain(f.store, { persist() { throw failure }, persistExistingWorks() { throw failure } }, 'owned-source', 'New name'), e => e === failure)
  assert.deepEqual(f.store.values, before)
})

const refreshChapters = persistence.refreshSourceChapterMetadataAndPersistLibraryStore
function chapterFixture() {
  const f = fixture(), comic = f.store.getComic('owned-work')
  comic.chapters = [
    { id: 'latest', title: 'Preserve original title', index: 0, chapterNumber: 99,
      pages: [{ id: 'cached-page', uri: 'file://owned-cache', width: 100 }] },
    { id: 'first', title: 'First original title', index: 1, dateUpload: 100, pages: [] },
    { id: 'absent', title: 'Missing on remote', index: 2, chapterNumber: 50, pages: [{ uri: 'file://absent-cache' }] },
  ]
  // Progress and read/download flags are owned by the reader and queue, not
  // fields on Comic/Chapter. Resolve them again by the refreshed IDs.
  f.reader = new InMemoryReaderSessionStore()
  f.reader.saveProgress({ comicId: comic.id, chapterId: 'latest', pageIndex: 14, totalPages: 16,
    progressRatio: 0.94, completed: true, updatedAt: 100 })
  f.download = { comicId: comic.id, chapterId: 'latest', status: OfflineDownloadStatus.DOWNLOADED }
  f.before = clone(comic)
  f.remote = [
    { id: 'latest', title: 'New remote title', chapterNumber: 2, language: 'zh', volumeNumber: '1',
      readingGroup: 'main', continuationEligible: true, dateUpload: 200 },
    { id: 'first', title: 'New first title', chapterNumber: 1, language: 'zh', readingGroup: 'main', continuationEligible: true },
    { id: 'new-remote-only', title: 'Not collected', chapterNumber: 3 },
  ]
  return f
}
test('resolved metadata updates matching IDs only and keeps every page/progress/category/title/order value', () => {
  const f = chapterFixture(), heldOwner = f.store.getComic('owned-work')
  assert.equal(refreshChapters(f.store, f.service, 'owned-work', 'owned-source', 'owned-remote', f.remote), true)
  const next = f.store.getComic('owned-work')
  const expected = clone(f.before)
  Object.assign(expected.chapters[0], { chapterNumber: 2, language: 'zh', volumeNumber: '1', readingGroup: 'main',
    continuationEligible: true, dateUpload: 200, sortKey: '2' })
  Object.assign(expected.chapters[1], { chapterNumber: 1, language: 'zh', readingGroup: 'main', continuationEligible: true, sortKey: '1' })
  assert.deepEqual(clone(next), expected)
  const progress = comics.comicToLibraryItem(next, f.reader.getProgress(next.id)).progress
  assert.deepEqual([progress.chapterId, progress.pageIndex, progress.progressRatio], ['latest', 14, 0.94])
  assert.equal(f.reader.isChapterRead(next.id, next.chapters[0].id), true)
  assert.equal(f.reader.isChapterRead(next.id, next.chapters[1].id), false)
  assert.deepEqual(heldOwner, f.before, 'never mutates a detail/reader-held owner reference')
  assert.equal(sequenceExports.firstReaderChapter(next.chapters).id, 'first')
  assert.equal(f.saves(), 1)
  assert.equal(refreshChapters(f.store, f.service, 'owned-work', 'owned-source', 'owned-remote', f.remote), false)
  assert.equal(f.saves(), 1, 'identical resolved snapshots must not cause repeated disk writes')
})
test('unknown sequence metadata clears stale ordinals while an unknown date retains the stored upload date', () => {
  const f = chapterFixture()
  assert.equal(refreshChapters(f.store, f.service, 'owned-work', 'owned-source', 'owned-remote', [{ id: 'first' }, { id: 'latest' }]), true)
  const first = f.store.getComic('owned-work').chapters[1]
  assert.equal(first.dateUpload, 100)
  assert.equal(f.store.getComic('owned-work').chapters[0].chapterNumber, undefined, 'clear the stale stored 99 instead of guessing from its title')
  assert.equal(first.sortKey, '1')
  assert.equal(first.chapterNumber, undefined)
  assert.equal(refreshChapters(f.store, f.service, 'owned-work', 'owned-source', 'owned-remote', [{ id: 'first', dateUpload: 80 }]), true)
  assert.equal(f.store.getComic('owned-work').chapters[1].dateUpload, 80)
})
test('missing, wrong-source, wrong-manga, local and empty/unmatched directories never persist', () => {
  for (const [id, sourceId, mangaId, chapters] of [
    ['missing', 'owned-source', 'owned-remote', [{ id: 'latest', chapterNumber: 1 }]],
    ['owned-work', 'wrong', 'owned-remote', [{ id: 'latest', chapterNumber: 1 }]],
    ['owned-work', 'owned-source', 'wrong', [{ id: 'latest', chapterNumber: 1 }]],
    ['owned-work', 'owned-source', 'owned-remote', []],
    ['owned-work', 'owned-source', 'owned-remote', [{ id: 'remote-only', chapterNumber: 1 }]],
  ]) {
    const f = chapterFixture()
    assert.equal(refreshChapters(f.store, f.service, id, sourceId, mangaId, chapters), false)
    assert.deepEqual(f.store.getComic('owned-work'), f.before)
    assert.equal(f.saves(), 0)
  }
  const f = chapterFixture(); f.store.values['owned-work'].sourceKind = 'local_archive'
  assert.equal(refreshChapters(f.store, f.service, 'owned-work', 'owned-source', 'owned-remote', f.remote), false)
  assert.equal(f.saves(), 0)
})
test('metadata save failure rolls back all stored comics and preserves held owner references', () => {
  const f = chapterFixture(), held = f.store.getComic('owned-work'), failure = new Error('owned failure')
  f.store.values.other = { id: 'other', progress: 'keep' }
  const before = clone(f.store.values)
  assert.throws(() => refreshChapters(f.store, { persist() { throw failure }, persistExistingWorks() { throw failure } }, 'owned-work', 'owned-source', 'owned-remote', f.remote), error => error === failure)
  assert.deepEqual(f.store.values, before)
  assert.deepEqual(held, f.before)
})

const pageSource = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/pages/MangaDetailPage.ets'), 'utf8').replace(/\bstruct (\w+)/g, 'class $1')
const pageTree = ts.createSourceFile('page.ts', pageSource, ts.ScriptTarget.Latest, true)
const pageOwner = pageTree.statements.find(node => ts.isClassDeclaration(node) && node.name?.text === 'MangaDetailPage')
const pageMethods = ['refreshSourceLibraryDetail', 'applySourceMangaDetail', 'shouldRenderChapterList', 'decorateChapterStates']
  .map(name => pageOwner.members.find(node => node.name?.text === name).getText(pageTree)).join('\n')
const sameChapterRow = pageTree.statements.find(node => ts.isFunctionDeclaration(node) && node.name?.text === 'sameDetailChapterRow').getText(pageTree)
const entryStage = pageTree.statements.find(node => ts.isEnumDeclaration(node) && node.name?.text === 'DetailEntryStage').getText(pageTree)
const detailFrame = pageTree.statements.find(node => ts.isClassDeclaration(node) && node.name?.text === 'DetailBodyAfterFrame').getText(pageTree)
const compiled = ts.transpileModule('export ' + entryStage + '\n' + sameChapterRow + '\n' + detailFrame +
  '\nexport class Page { ' + pageMethods + ' }', { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 } }).outputText
function detailFixture() {
  const f = chapterFixture(), out = {}, notifications = [], errors = [], frames = []
  const ports = {
    exports: out, sameMangaDetail, sourceChapterDisplayRows, OfflineDownloadStatus, isOfflineDownloadTaskPending,
    ComicSourceKind: comics.ComicSourceKind,
    refreshSourceMangaDetailAndPersistLibraryStore: persistence.refreshSourceMangaDetailAndPersistLibraryStore,
    refreshSourceComicCoverAndPersistLibraryStore: refresh,
    DiagnosticLogger: { exception: (...args) => errors.push(args) },
    SourceDetailContentState: { READY: 'ready', LOCAL: 'local' },
    reconcileSourceChapterIdentity: (comic, _id, chapters) => ({ chapters, storedChapters: comic.chapters }),
    protectedSourceChapterIds: () => [], mangaChapterItemFromComicChapter: chapter => clone(chapter),
    appSourceRuntimeRegistry: { lookup: () => ({}) }, UIUtils: { getTarget: value => value },
    komaContentStorageBase: context => context.filesDir, komaRuntimeStorageKey: context => context.filesDir,
    FrameCallback: class {}, hiTraceMeter: { startTrace() {}, finishTrace() {} },
    chapterPagesAreLocalOffline: () => false, downloadBlockedReason: () => undefined,
  }
  new Function(...Object.keys(ports), compiled)(...Object.values(ports))
  const page = new out.Page()
  page.chrome = { suwayomi: false }
  Object.assign(page, { detailEntryStage: out.DetailEntryStage.READY, chapters: [], sourceChaptersResolved: true, sourceDetailSettingsFingerprint: '', libraryStore: f.store, libraryPersistenceService: f.service,
    isCurrentSourceDetailRequest: () => true, sourceDetailWithRouteIdentity: detail => ({ ...detail }),
    sourceComicId: () => 'owned-work', findSourceRuntimeComic: () => f.store.getComic('owned-work'),
    onLibraryChanged: () => notifications.push(true), readerSessionStore: f.reader,
    currentComicId: () => 'owned-work',
    downloadQueue: () => ({ runtimeKey: () => 'test', loadComicSnapshot: id => ({ entries: id === f.download.comicId ? [f.download] : [] }) }),
    getUIContext: () => ({ getHostContext: () => ({ filesDir: 'unused' }), postFrameCallback: callback => frames.push(callback) }) })
  return { ...f, page, notifications, errors, frames }
}
test('detail publication persists only the explicitly resolved snapshot, not pending data with an old resolved state', () => {
  const f = detailFixture(), entry = { manifestName: 'Owned' }
  assert.equal(f.page.applySourceMangaDetail(1, entry, 'owned-source', 'owned-remote', { title: 'Owned title' }, f.remote, '', 'loading'), true)
  assert.deepEqual(f.store.getComic('owned-work'), f.before)
  assert.equal(f.saves(), 0)
  assert.equal(f.page.applySourceMangaDetail(1, entry, 'owned-source', 'owned-remote', { title: 'Owned title' }, f.remote, '', 'ready', true), true)
  assert.equal(f.saves(), 1)
  assert.equal(f.notifications.length, 1)
  assert.equal(f.page.chapters.length, 4, 'remote and missing saved chapters remain in the manual catalog')
  // A resolved detail must now persist real new rows, so they remain visible after restart.
  const stored = f.store.getComic('owned-work').chapters
  assert.deepEqual(stored.map(chapter => chapter.id), ['latest', 'first', 'absent', 'new-remote-only'])
  assert.deepEqual(stored[0].pages, f.before.chapters[0].pages)
  assert.deepEqual(stored[3].pages, [])
  const visible = f.page.chapters
  const latest = visible.find(row => row.id === 'latest')
  assert.ok(latest.isRead && latest.isDownloaded)
  assert.ok(visible.filter(row => row !== latest).every(row => !row.isRead && !row.isDownloaded))
  f.page.applySourceMangaDetail(1, entry, 'owned-source', 'owned-remote', { title: 'Owned title' }, f.remote, '', 'ready', true)
  assert.equal(f.page.chapters, visible, 'equal background catalog preserves the visible list')
  assert.equal(f.saves(), 1)
})
test('stale detail epoch and unresolved directories cannot write sequence metadata', () => {
  const f = detailFixture()
  f.page.isCurrentSourceDetailRequest = () => false
  assert.equal(f.page.applySourceMangaDetail(0, {}, 'owned-source', 'owned-remote', { title: 'Owned title' }, f.remote, '', 'ready', true), false)
  f.page.isCurrentSourceDetailRequest = () => true; f.page.sourceChaptersResolved = false
  assert.equal(f.page.applySourceMangaDetail(1, {}, 'owned-source', 'owned-remote', { title: 'Owned title' }, f.remote, '', 'ready', true), true)
  assert.equal(f.saves(), 0); assert.equal(f.notifications.length, 0)
  assert.deepEqual(f.store.getComic('owned-work'), f.before)
})
test('a Mihon catalog already saved with its reading state shows without a second library write', () => {
  const f = detailFixture()
  const detail = { title: 'Linked work', coverUrl: 'https://owned.invalid/new' }
  assert.equal(f.page.applySourceMangaDetail(1, {}, 'owned-source', 'owned-remote', detail, f.remote, '', 'ready', true, [], true), true)
  assert.equal(f.page.manga.title, detail.title)
  assert.ok(f.page.chapters.some(chapter => chapter.id === 'new-remote-only'))
  assert.equal(f.page.detailChaptersReady, false)
  f.frames.shift().onFrame(0)
  assert.equal(f.page.detailChaptersReady, false)
  f.frames.shift().onFrame(1)
  assert.equal(f.page.detailChaptersReady, true)
  assert.equal(f.saves(), 0)
  assert.equal(f.notifications.length, 0)
})
test('detail persistence failure keeps readable detail and catalog without publishing a false library change', () => {
  const f = detailFixture()
  const failure = new Error('owned failure')
  f.page.libraryPersistenceService = { persistExistingWorks() { throw failure } }
  assert.equal(f.page.applySourceMangaDetail(1, {}, 'owned-source', 'owned-remote', { title: 'Real detail' }, f.remote, '', 'ready', true), true)
  assert.equal(f.page.manga.title, 'Real detail')
  assert.equal(f.notifications.length, 0); assert.equal(f.errors.length, 1)
  assert.equal(f.errors[0].at(-1), failure)
  assert.deepEqual(f.store.getComic('owned-work'), f.before)
})

// Rich detail is now part of the existing library document, not an independent
// disk cache. Execute its real serializer/hydrator and the real update transaction.
test('collected details and chapters survive library serialization and equal refreshes do not write again', () => {
  const f = fixture(), previous = f.store.getComic('owned-work')
  f.service.persist = () => assert.fail('refreshing an existing work must not save the whole shelf')
  Object.assign(previous, { sourcePath: 'https://source.invalid/work', sortTitle: 'owned title', preferredDirection: 'right_to_left',
    chapters: [], chapterCount: 0, pageCount: 0 })
  const detail = { title: 'Fresh title', description: 'Full description', author: 'Author', artist: 'Artist', sourceName: 'Original source',
    status: 'ongoing', tags: ['A', 'B'], webUrl: 'https://source.invalid/work', coverUrl: 'https://owned.invalid/new' }
  const refreshDetail = persistence.refreshSourceMangaDetailAndPersistLibraryStore
  previous.sourceMetadata = { sharedChapterIds: ['source-chapter'] }
  const chapters = [{ id: 'source-chapter', title: 'Chapter 1', pageCount: 12, readingOrder: 0 }]
  assert.equal(refreshDetail(f.store, f.service, 'owned-work', 'owned-source', 'owned-remote', detail, chapters, true, ['hidden'], 'digest'), true)
  delete f.store.getComic('owned-work').localMetadata
  const stored = persistence.persistComic(f.store.getComic('owned-work'))
  const restored = persistence.hydrateComic(JSON.parse(JSON.stringify(stored)))
  assert.equal(restored.subtitle, 'Full description')
  assert.equal(restored.sourceMetadata.artist, 'Artist')
  assert.equal(restored.sourceMetadata.sourceName, 'Original source')
  assert.deepEqual(restored.sourceMetadata.tags, ['A', 'B'])
  assert.deepEqual(restored.sourceMetadata.excludedChapterIds, ['hidden'])
  assert.deepEqual(restored.categoryIds, ['owned-category'])
  assert.equal(restored.createdAt, 1)
  assert.deepEqual(restored.chapters.map(row => [row.id, row.title, row.pageCount, row.readingOrder, row.pages]),
    [['source-chapter', 'Chapter 1', 12, 0, []]])
  assert.deepEqual(restored.sourceMetadata.sharedChapterIds, ['source-chapter'])
  assert.equal(refreshDetail(f.store, f.service, 'owned-work', 'owned-source', 'owned-remote', detail, chapters, true, ['hidden'], 'digest'), false)
  assert.equal(f.saves(), 1)
  delete stored.sourceMetadata
  assert.equal(persistence.hydrateComic(stored).sourceMetadata, undefined, 'old library documents remain valid')
})
