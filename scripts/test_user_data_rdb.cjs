const assert = require('node:assert/strict')
const fs = require('node:fs')
const os = require('node:os')
const path = require('node:path')
const test = require('node:test')
const { createHash } = require('node:crypto')
const { createRdbPort } = require('./user_data_rdb_fixture.cjs')
const ts = require(process.env.KOMA_TYPESCRIPT_PATH ||
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const readerCancellation = require('./reader_cancellation_fixture.cjs')(ts)

function fixture(preferences = new Map(), runtimeImports = new Map(), rdb = createRdbPort()) {
  const modules = new Map()
  function load(name) {
    if (modules.has(name)) return modules.get(name)
    const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/model', name + '.ets'), 'utf8')
      .replace(/^@ObservedV2\s*$/gm, '').replace(/@Trace /g, '')
    const js = ts.transpileModule(source, { compilerOptions: {
      target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS,
    } }).outputText
    const exports = {}
    new Function('exports', 'require', js)(exports, dependency => {
      if (runtimeImports.has(dependency)) return runtimeImports.get(dependency)
      if (dependency === '@reader-kit/core') return readerCancellation
      if (dependency === '@kit.LocalizationKit') return {
        i18n: { System: { getSystemLocale: () => 'zh-CN' } }, intl: { Collator: Intl.Collator },
      }
      if (dependency === '../i18n/AppStrings') return { AppStrings: { get: key => key } }
      if (dependency === '../diagnostics/DiagnosticLogger') return { DiagnosticLogger: { info() {}, warn() {}, exception() {} } }
      if (dependency === './SourceRequiredImageDecode') return {}
      if (dependency === './SourceTextOverlay' || dependency === '../sourceRuntime/SourceRuntimeRegistry') return {}
      if (dependency === 'libkoma_archive.so') return {}
      if (dependency === '@kit.PerformanceAnalysisKit') return { hiTraceMeter: { startTrace() {}, finishTrace() {} } }
      if (dependency === '@kit.BasicServicesKit') return { systemDateTime: {
        TimeType: { STARTUP: 0 }, getUptime: () => Date.now(),
      } }
      if (dependency === '@kit.ArkData') return {
        relationalStore: rdb.relationalStore,
        preferences: { getPreferences: async (_context, name) => {
          const values = preferences.get(name) ?? {}
          return {
            has: async key => Object.hasOwn(values, key),
            get: async (key, fallback) => values[key] ?? fallback,
            getAll: async () => values,
          }
        } },
      }
      if (dependency === './TrackerModels') return { TRACKER_REMOTE_PROVIDER_IDS: ['anilist'] }
      if (dependency === '@kit.CoreFileKit') return { fileIo: fs }
      if (dependency === '@kit.ArkTS') return { taskpool: { execute: async (worker, ...args) => worker(...args) } }
      if (dependency === '@kit.CryptoArchitectureKit') return {}
      if (dependency === '../sourceRuntime/SourceSubscriptionStorage') return {}
      if (dependency.startsWith('.')) return load(path.posix.normalize(path.posix.join(path.posix.dirname(name), dependency)))
      throw new Error(name + ': unexpected import ' + dependency)
    })
    modules.set(name, exports)
    return exports
  }
  return { load, failNextCommit: rdb.failNextCommit, close: rdb.close }
}

const plain = value => JSON.parse(JSON.stringify(value))

test('legacy library hydration rejects invalid inputs before replacing the current shelf', () => {
  const env = fixture()
  try {
    const { InMemoryLibraryStore } = env.load('LibraryStore')
    const { hydrateLibraryStoreFromJson } = env.load('LibraryPersistence')
    const shelf = new InMemoryLibraryStore()
    const load = values => hydrateLibraryStoreFromJson(shelf, JSON.stringify(values))
    load({ schemaVersion: 1, comics: [],
      customCategories: [{ id: 'custom_keep', name: 'Keep', sortOrder: 0, createdAt: 1, updatedAt: 1 }] })
    assert.throws(() => load({ schemaVersion: 999, comics: [] }), /Unsupported library/)
    assert.throws(() => load({ schemaVersion: 1, comics: [null] }), /Invalid library/)
    assert.deepEqual(shelf.listCustomCategories().map(item => item.name), ['Keep'])
  } finally { env.close() }
})

test('reading backups migrate old positions and respect independent chapter state from v3', () => {
  const env = fixture()
  try {
    const { parseReaderBackupSnapshot } = env.load('ReaderSessionStore')
    const position = { comicId: 'a', chapterId: '1', pageIndex: 9, totalPages: 10,
      progressRatio: 1, completed: true, updatedAt: 123 }
    const read = schemaVersion => parseReaderBackupSnapshot(JSON.stringify({ schemaVersion, progress: [position],
      chapters: [{ comicId: 'a', chapterId: '1', isRead: false, updatedAt: 124 }] }))
    for (const version of [1, 2, 3, 4]) {
      const { progress, chapters } = read(version)
      assert.equal(progress[0].pageIndex, 9)
      assert.equal(chapters[0].isRead, version <= 2)
      assert.equal(progress[0].completed, version <= 2)
    }
    assert.throws(() => read(999), /Unsupported reader progress/)
  } finally { env.close() }
})

test('native recovery image restores business rows without a library JSON snapshot', async () => {
  const env = fixture()
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-native-checkpoint-'))
  try {
    const api = env.load('UserDataDatabase')
    const context = { filesDir: directory }
    const database = await api.openUserDataDatabase(context)
    database.executeSync('CREATE TABLE checkpoint_probe (id TEXT PRIMARY KEY, value TEXT)')
    database.executeSync('INSERT INTO checkpoint_probe VALUES (?, ?)', ['keep', 'before'])
    const image = path.join(directory, 'business.rdb')
    await api.backupUserDataDatabase(context, image)
    database.executeSync('UPDATE checkpoint_probe SET value = ?', ['changed'])
    database.executeSync('INSERT INTO checkpoint_probe VALUES (?, ?)', ['temporary', 'remove'])
    await api.restoreUserDataDatabase(context, image)
    const rows = database.querySqlSync('SELECT id, value FROM checkpoint_probe')
    try {
      assert.equal(rows.goToNextRow(), true)
      assert.equal(rows.getString(0), 'keep')
      assert.equal(rows.getString(1), 'before')
      assert.equal(rows.goToNextRow(), false)
    } finally { rows.close() }
  } finally {
    env.close()
    fs.rmSync(directory, { recursive: true, force: true })
  }
})

test('cold reading reads scoped positions and saves before loading history without dropping old records', async () => {
  const diagnostics = []
  const env = fixture(new Map(), new Map([
    ['../sourceRuntime/SourceRuntimeAppRegistry', {}],
    ['../i18n/AppStrings', { AppStrings: {} }],
    ['./SourceRequiredImageDecode', {}],
    ['./ChapterListPreferencesStore', {}],
    ['../diagnostics/DiagnosticLogger', { DiagnosticLogger: { warn(...args) { diagnostics.push(args) } } }],
  ]))
  try {
    const { openUserDataDatabase } = env.load('UserDataDatabase')
    const { ReaderRdbStorage } = env.load('ReaderRdbStorage')
    const { PersistentReaderSessionStore } = env.load('ReaderSessionStore')
    const store = await openUserDataDatabase({ filesDir: '/cold-reading' })
    let rejectNextQuery = true
    const queries = []
    const reader = new ReaderRdbStorage({
      ...store, querySqlSync: (sql, args) => {
        if (rejectNextQuery) {
          rejectNextQuery = false
          throw Error('private title')
        }
        queries.push(sql)
        return store.querySqlSync(sql, args)
      },
    })
    const position = (comicId, updatedAt) => ({ comicId, chapterId: 'c1',
      pageIndex: 4, totalPages: 10, progressRatio: 0.5, completed: false, updatedAt })
    const savedSession = { comicId: 'keep', chapterId: 'c1', startedAt: 1, endedAt: 2, pagesRead: 1 }
    const remote = { kind: 'webdav', comicId: 'webdav:server:keep', chapterId: 'webdav:server:remote-chapter', serverId: 'server',
      resourceId: 'book', title: 'Remote work', pathSegments: ['book', 'chapter'] }
    const action = { id: 'prior', space: 'space', source: 'source', work: 'keep',
      chapterId: 'c1', edits: [{ key: 'bookmark', kind: 'set', value: 'true', observed: [] }] }
    const initial = { progress: [position('keep', 2), position('tie', 2),
      ...Array.from({ length: 33 }, (_, i) => position('hidden-' + i, 10 + i))],
      chapters: [{ comicId: 'display', chapterId: 'c1', isRead: true, bookmarked: true,
        position: position('display', 4), updatedAt: 4 },
        { comicId: 'display', chapterId: 'first-page', isRead: false, updatedAt: 5,
          position: { ...position('display', 5), chapterId: 'first-page', pageIndex: 0 } },
        { comicId: 'display', chapterId: 'later', isRead: false, updatedAt: 6,
          position: { ...position('display', 6), chapterId: 'later' } }],
      sourceHistory: [], readingSessions: [savedSession], syncActions: [action],
      remoteHistory: [remote, { ...remote, comicId: 'webdav:server:unrelated' }] }
    await reader.migrate(initial)
    const shelves = new (env.load('LibraryRdbStorage').LibraryRdbStorage)(store)
    await shelves.migrate({ schemaVersion: 1, comics: ['keep', 'tie'].map(id => ({
      id, sourceKind: 'local_archive', chapters: [],
    })) })
    const shelf = new (env.load('LibraryStore').InMemoryLibraryStore)()
    shelf.deferWorkSummaries('other', {
      work: id => shelves.readWork(id, false), workIds: ids => shelves.readShelfWorkIds(ids),
    })
    const recent = new PersistentReaderSessionStore({ activityDatabase: () => new ReaderRdbStorage(store) })
    const cards = () => recent.latestMatchingProgress(row => shelf.getComicSummary(row.comicId) !== undefined,
      1, shelf.resumeShelfScope()).map(row => row.comicId).sort()
    assert.deepEqual(cards(), ['keep', 'tie'])
    shelf.upsertComic({ id: 'hidden-32' })
    assert.deepEqual(cards(), ['hidden-32'])
    shelf.removeComic('hidden-32')
    recent.listProgress()
    assert.deepEqual(cards(), ['keep', 'tie'])
    queries.length = 0
    const session = new PersistentReaderSessionStore({
      load: () => { assert.fail('RDB must not fall back to the legacy snapshot') },
      activityDatabase: () => reader,
      supportsPageTurnWrites: () => true,
      saveSnapshot: (snapshot, turns) => reader.save(snapshot, turns),
    })
    assert.deepEqual(queries, [])
    assert.throws(() => session.chapterDisplayFlags('display'), /private title/)
    assert.equal(diagnostics.length, 1)
    assert.doesNotMatch(JSON.stringify(diagnostics), /private title/)
    assert.deepEqual(session.chapterDisplayFlags('display')('c1'), { isRead: true, bookmarked: true })
    const afterFlags = queries.length
    assert.equal(session.chapterDisplayFlags('display')('c1').bookmarked, true)
    assert.equal(queries.length, afterFlags)
    const choose = session.chapterReadLookup('display')
    for (let i = 0; i < 20; i++) assert.equal(choose('missing-' + i), false)
    const shortScan = queries.length
    for (let i = 20; i < 2000; i++) assert.equal(choose('missing-' + i), false)
    assert.equal(choose('c1'), true)
    assert.equal(queries.length, shortScan, 'scanning additional chapters must reuse the work flags')
    const view = id => ({ id: 'display', chapterCount: 1, chapters: [{ id }] })
    assert.equal(session.hasStartedComic(view('first-page')), true)
    assert.equal(session.comicReadingState(view('first-page')), 'unread')
    assert.equal(session.comicReadingState(view('later')), 'reading')
    assert.equal(session.comicReadingState(view('c1')), 'completed')
    assert.deepEqual(plain(session.listChapterStates('display')[0].position), position('display', 4))
    assert.deepEqual([...session.shelfPositions(['keep', 'absent']).values()], [reader.readPositions(['keep'])[0]])
    assert.deepEqual(session.latestMatchingProgress(row => !row.comicId.startsWith('hidden-'))
      .map(row => row.comicId).sort(), ['keep', 'tie'])
    assert.ok(queries.every(sql => !sql.includes('reader_sessions') && !sql.includes('reader_source_history')))
    const beforeRemote = queries.length
    assert.deepEqual(session.getRemoteHistory(remote.comicId).pathSegments, ['book', 'chapter'])
    assert.equal(session.getRemoteHistory('missing'), undefined)
    assert.ok(queries.slice(beforeRemote).every(sql => sql.includes('WHERE comic_id = ?')))
    assert.equal(session.listRemoteHistory().length, 2)
    session.saveProgress({ ...position('keep', 5), pageIndex: 7 })
    const pending = { ...savedSession, startedAt: 3, endedAt: 4 }
    session.addReadingSession(pending)
    assert.deepEqual(session.listReadingSessions(), [savedSession, pending])
    assert.equal(session.flush(), true)
    assert.equal(reader.readPositions(['keep'])[0].pageIndex, 7)
    assert.equal(reader.readPositions().length, 35)
    assert.deepEqual(reader.readReadingSessions(), [savedSession, pending])
    assert.deepEqual(session.pendingDeviceSyncActions(), [action])
    env.failNextCommit()
    assert.throws(() => session.saveRemoteHistory({ ...remote, pathSegments: ['changed'] }), /interrupted write/)
    assert.deepEqual(session.getRemoteHistory(remote.comicId).pathSegments, remote.pathSegments)
    assert.deepEqual(reader.readRemoteHistory(remote.comicId)[0].pathSegments, remote.pathSegments)
  } finally {
    env.close()
  }
})

test('foreground progress keeps the selected chapter occurrence and respects a page turn during the page lookup', async () => {
  const context = { filesDir: '/remote-progress' }
  const updatedAt = '2026-01-01T00:00:00Z'
  let local
  let afterRead
  const saved = []
  const imports = new Map([
    ['./ComicZipPage', {}],
    ['../deviceSync/DeviceSyncShelfApply', {}],
    ['../state/RemoteProgressSyncState', { RemoteProgressSyncBridge: { lastSuccessAt: () => 0, markSuccess() {} } }],
    ['./ReaderSessionStore', { appReaderSessionStore: () => ({
      getProgress: () => local, saveProgress: value => saved.push(value), flushAsync: async () => true,
    }) }],
    ['./RemoteServerStore', { RemoteServerStore: class {
      async loadKomga() { return { server: { id: 'server' } } }
      createKomgaClient() {
        return { getBookReadProgress: async () => ({ page: 2, completed: false, lastModified: updatedAt }) }
      }
    } }],
    ['@kit.ArkTS', { taskpool: { execute: async (worker, ...args) => {
      const result = await worker(...args)
      if (afterRead) afterRead(result)
      return result
    } } }],
  ])
  const env = fixture(new Map(), imports)
  try {
    const db = await env.load('UserDataDatabase').openUserDataDatabase(context)
    const { LibraryRdbStorage } = env.load('LibraryRdbStorage')
    const { InMemoryLibraryStore } = env.load('LibraryStore')
    const { RemoteProgressBootstrapSync, bindRemoteProgressLibrary } = env.load('RemoteProgressBootstrapSync')
    const id = 'komga:server:book:1'
    const chapter = index => ({
      comicId: 'work', id, index, sortKey: 'one', updatedAt: 1, pageCount: 2,
      pages: [1, 0].map(page => ({ id: `${index}-${page}`, comicId: 'work', chapterId: id, index: page })),
    })
    await new LibraryRdbStorage(db).migrate({ schemaVersion: 1, comics: [
      { id: 'work', sourceKind: 'komga_remote', remoteServerId: 'server', chapters: [chapter(3), chapter(1)] },
    ] })
    const shelf = new InMemoryLibraryStore()
    shelf.deferWorkSummaries('other', {})
    bindRemoteProgressLibrary(() => shelf)
    const sync = new RemoteProgressBootstrapSync(context)
    assert.deepEqual(await sync.syncAllPrivateLibraryProgress(), { synced: 1, updated: 1, failed: 0 })
    assert.equal(saved[0].pageId, '1-0')
    afterRead = result => {
      if (result?.id === '1-0') local = { ...saved[0], updatedAt: Date.parse(updatedAt) + 1 }
    }
    assert.deepEqual(await sync.syncAllPrivateLibraryProgress(), { synced: 1, updated: 0, failed: 0 })
    assert.equal(saved.length, 1)
  } finally {
    env.close()
  }
})

test('Suwayomi edits survive offline use and late acknowledgements without re-uploading a pulled page', async () => {
  const env = fixture()
  try {
    const db = await env.load('UserDataDatabase').openUserDataDatabase({ filesDir: '/remote-journal' })
    const { ReaderRdbStorage } = env.load('ReaderRdbStorage')
    const { suwayomiPatch, mergeSuwayomiChapter } = env.load('SuwayomiProgress')
    const storage = new ReaderRdbStorage(db)
    const server = 'suwayomi-test'
    const comicId = 'suwayomi:suwayomi-test:manga:5'
    const chapterId = 'suwayomi:suwayomi-test:chapter:70'
    const incoming = { lastPageRead: 2, pageCount: 10, lastReadAt: '123', isBookmarked: true, isRead: false }
    const row = mergeSuwayomiChapter(comicId, chapterId, incoming)
    const snapshot = state => ({ chapters: [state], sourceHistory: [], progress: [state.position] })
    storage.applySuwayomi(snapshot(row))
    assert.deepEqual(storage.pendingSuwayomi(server), [])
    assert.equal(row.position.pageIndex, 2)
    const moved = { ...row, position: { ...row.position, pageIndex: 3, updatedAt: 124000 }, updatedAt: 124000 }
    storage.saveActivityEdits(snapshot(moved))
    const first = storage.pendingSuwayomi(server, comicId)[0]
    assert.deepEqual(suwayomiPatch(first, incoming), { lastPageRead: 3 })
    // A real server reports page zero both before opening a chapter and
    // after stopping on its first page. Only lastReadAt distinguishes them.
    const opened = { ...first, page: 0 }
    const unseen = { ...incoming, lastPageRead: 0, lastReadAt: '0' }
    assert.deepEqual(suwayomiPatch(opened, unseen), { lastPageRead: 0 })
    assert.deepEqual(suwayomiPatch(opened, { ...unseen, lastReadAt: '124' }), {})
    assert.deepEqual(suwayomiPatch({ bookmarked: false }, unseen), { isBookmarked: false })
    storage.saveActivityEdits(snapshot({ ...moved, bookmarked: false, updatedAt: 125000 }))
    storage.acknowledgeSuwayomi(first)
    const reopened = new ReaderRdbStorage(db)
    assert.deepEqual(reopened.pendingSuwayomi('suwayomi-other'), [])
    const latest = reopened.pendingSuwayomi(server, comicId)[0]
    assert.notEqual(first.revision, latest.revision)
    assert.deepEqual(suwayomiPatch(latest, incoming), { lastPageRead: 3, isBookmarked: false })
    const newer = { ...incoming, lastPageRead: 8, lastReadAt: '126', isRead: true }
    assert.deepEqual(suwayomiPatch(latest, newer), { isBookmarked: false })
    reopened.acknowledgeSuwayomi(latest)
    assert.equal(reopened.pendingSuwayomi(server).length, 0)
    assert.equal(mergeSuwayomiChapter(comicId, chapterId, newer, moved).position.pageIndex, 8)
  } finally {
    env.close()
  }
})

test('server shelf category, display mode and source filters survive a real database round trip in their own scope', async () => {
  class Layout { gridColumnWidth = 130 }
  const env = fixture(new Map(), new Map([
    ['../state/LibraryCoverLayoutState', { LibraryCoverLayoutState: Layout, connectLibraryCoverLayout: () => new Layout() }],
    ['./LibraryFilterStore', { LibraryFilterStore: class {
      loadSync() { return { layoutMode: 'modern', viewMode: 'grid' } }
      async load() { return this.loadSync() }
    } }],
  ]))
  try {
    const { HostedShelfPreferences } = env.load('HostedShelf')
    const context = { filesDir: '/test-shelf-scopes' }
    const settings = id => new HostedShelfPreferences(context, id)
    const shelf = settings('a')
    await shelf.load()
    assert.equal((await shelf.update({ category: 'custom_suwayomi_7' })).category, 'custom_suwayomi_7')
    await shelf.update({ viewMode: 'list' })
    const store = new (env.load('LibraryStore').InMemoryLibraryStore)()
    shelf.saveOrder(store, { categoryId: 'custom_suwayomi_7', sortBy: 'title', sortDirection: 'desc', readState: 'all', updatedAt: 100 })
    const restored = settings('a')
    const prefs = await restored.load()
    assert.equal(prefs.category, 'custom_suwayomi_7')
    assert.equal(prefs.viewMode, 'list')
    store.replaceCategoryDisplayStrategies([])
    restored.restoreOrders(store)
    assert.equal(store.getCategoryDisplayStrategy(prefs.category).sortDirection, 'desc')
    assert.equal((await settings('b').load()).category, 'all')
    const { SourceCatalogFilterState } = env.load('../state/SourceCatalogFilterState')
    const catalog = async id => {
      const state = new SourceCatalogFilterState('catalog:' + id + '.')
      await state.prepare(context)
      return state
    }
    const source = await catalog('a')
    await source.setAllLanguages(false)
    await source.setLanguage('zh', true, ['en', 'zh'])
    await source.setSourcePinned('source1', true)
    await source.toggleLanguageGroup('en', true)
    const next = await catalog('a')
    assert.deepEqual(next.languages, ['zh'])
    assert.equal(next.languageGroupExpanded('en', '', true), false)
    assert.deepEqual(next.pinnedSourceIds, ['source1'])
    assert.equal((await catalog('b')).languages, undefined)
    await next.setAllLanguages(true)
    assert.equal((await catalog('a')).languages, undefined)
  } finally {
    env.close()
  }
})

test('restoring reading data invalidates only superseded Suwayomi sends in the snapshot transaction', async () => {
  const env = fixture()
  try {
    const db = await env.load('UserDataDatabase').openUserDataDatabase({ filesDir: '/suwayomi-restore' })
    const storage = new (env.load('ReaderRdbStorage').ReaderRdbStorage)(db)
    const server = 'suwayomi-test'
    const comicId = 'suwayomi:suwayomi-test:manga:5'
    const chapterId = 'suwayomi:suwayomi-test:chapter:70'
    const blank = { progress: [], sourceHistory: [], chapters: [] }
    const snapshot = { ...blank, chapters: [{ comicId, chapterId, isRead: false, bookmarked: true, updatedAt: 148000 }] }
    const stage = () => {
      storage.pendingSuwayomi(server)
      db.executeSync('INSERT OR REPLACE INTO suwayomi_pending VALUES (?,?,?,hex(randomblob(16)),3,123000,1,0)', [server, comicId, chapterId])
      db.executeSync('INSERT OR REPLACE INTO suwayomi_page_receipts VALUES (?,?,2,121000)', [comicId, chapterId])
    }
    const read = () => storage.pendingSuwayomi(server)[0]
    const restore = keys => storage.save(snapshot, undefined, false, undefined, keys)
    stage()
    storage.save(blank)
    restore(['history'])
    assert.equal(read().page, 3)
    assert.equal(read().bookmarked, false)
    restore(['bookmarks'])
    assert.equal(read().bookmarked, undefined)
    assert.equal(read().read, true)
    assert.equal(read().acknowledgedPage, 2)
    stage()
    restore(['progress'])
    assert.equal(read().bookmarked, false)
    assert.equal(read().page, undefined)
    assert.equal(read().read, undefined)
    assert.equal(read().acknowledgedPage, undefined)
    stage()
    db.executeSync("CREATE TRIGGER reject_restore BEFORE DELETE ON suwayomi_pending BEGIN SELECT RAISE(ABORT, 'reject restore'); END")
    assert.throws(() => restore(['progress', 'bookmarks']))
    assert.equal(read().acknowledgedPage, 2)
    assert.equal(read().bookmarked, false)
    db.executeSync('DROP TRIGGER reject_restore')
    restore(['progress', 'bookmarks'])
    assert.deepEqual(storage.pendingSuwayomi(server), [])
  } finally {
    env.close()
  }
})

test('erasing reading traces keeps an offline Suwayomi bookmark change in either direction', async () => {
  const env = fixture(new Map(), new Map([
    ['../sourceRuntime/SourceRuntimeAppRegistry', {}], ['./ChapterListPreferencesStore', {}],
  ]))
  try {
    const db = await env.load('UserDataDatabase').openUserDataDatabase({ filesDir: '/suwayomi-history' })
    const { ReaderRdbStorage } = env.load('ReaderRdbStorage')
    const { PersistentReaderSessionStore } = env.load('ReaderSessionStore')
    const { suwayomiPatch } = env.load('SuwayomiProgress')
    const reader = new ReaderRdbStorage(db)
    const cold = () => new PersistentReaderSessionStore({
      activityDatabase: () => reader, supportsPageTurnWrites: () => true,
      saveSnapshot: (...args) => reader.save(...args),
    })
    const server = 'suwayomi-test'
    const comicId = 'suwayomi:suwayomi-test:manga:5'
    const chapterId = 'suwayomi:suwayomi-test:chapter:70'
    for (const bookmarked of [true, false]) {
      const updatedAt = bookmarked ? 10100 : 15100
      const position = { comicId, chapterId, pageIndex: 3, totalPages: 4, completed: true, progressRatio: 1, updatedAt }
      reader.saveActivityEdits({ sourceHistory: [], progress: [position],
        chapters: [{ comicId, chapterId, position, isRead: true, bookmarked, updatedAt }] })
      const pending = () => new ReaderRdbStorage(db).pendingSuwayomi(server, comicId)
      const before = pending()
      assert.equal(before[0].bookmarked, bookmarked)
      env.failNextCommit()
      assert.equal(cold().removeHistoryEntries([comicId], false, 'erase'), false)
      assert.deepEqual(pending(), before)
      assert.equal(cold().removeHistoryEntries([comicId], false, 'erase'), true)
      assert.equal(cold().isChapterBookmarked(comicId, chapterId), bookmarked)
      assert.equal(cold().getProgress(comicId), undefined)
      const left = pending()
      assert.equal(left.length, 1, 'removing history does not revoke bookmark edits')
      assert.deepEqual(suwayomiPatch(left[0], { isRead: false, isBookmarked: !bookmarked, lastPageRead: 0 }),
        { isBookmarked: bookmarked })
      reader.acknowledgeSuwayomi(left[0])
      assert.deepEqual(pending(), [])
    }
  } finally {
    env.close()
  }
})

test('a delayed Suwayomi read receipt cannot re-send that flag with a newer bookmark or erase a new read action', async () => {
  const env = fixture()
  try {
    const db = await env.load('UserDataDatabase').openUserDataDatabase({ filesDir: '/suwayomi-flags' })
    const { ReaderRdbStorage } = env.load('ReaderRdbStorage')
    const { suwayomiPatch } = env.load('SuwayomiProgress')
    const storage = new ReaderRdbStorage(db)
    const server = 'suwayomi-test'
    const comicId = 'suwayomi:suwayomi-test:manga:5'
    const chapterId = 'suwayomi:suwayomi-test:chapter:70'
    let time = 125000
    const mark = (isRead, bookmarked) => storage.saveActivityEdits({
      chapters: [{ comicId, chapterId, isRead, bookmarked, updatedAt: ++time }], sourceHistory: [], progress: [],
    })
    const pending = () => new ReaderRdbStorage(db).pendingSuwayomi(server, comicId)[0]
    mark(true, false)
    const readReceipt = pending()
    mark(true, true)
    storage.acknowledgeSuwayomi(readReceipt)
    const otherDevice = { isRead: false, isBookmarked: false }
    assert.deepEqual(suwayomiPatch(pending(), otherDevice), { isBookmarked: true })
    const bookmarkReceipt = pending()
    mark(false, true)
    mark(false, false)
    mark(false, true)
    storage.acknowledgeSuwayomi(bookmarkReceipt)
    assert.deepEqual(suwayomiPatch(pending(), { ...otherDevice, isRead: true }), { isRead: false, isBookmarked: true })
  } finally {
    env.close()
  }
})

test('a shelf read command supersedes an offline unread even if the server already says read', async () => {
  const { globals } = require('./remote_server_fixture.cjs')
  const server = 'suwayomi-test'
  const comicId = globals.suwayomiComicId(server, 5)
  const chapterId = globals.suwayomiChapterId(server, 70)
  const context = { filesDir: '/suwayomi-shelf-sync' }
  const remote = { id: 70, mangaId: 5, isRead: true, isBookmarked: false, pageCount: 10, lastPageRead: 2, lastReadAt: '10' }
  const writes = []
  const client = {
    serverId: server, chapters: async () => [{ ...remote }],
    async updateChapters(ids, manga, patch) {
      writes.push(patch)
      Object.assign(remote, patch)
      return [{ ...remote }]
    },
  }
  const imports = new Map([
    ['../remote/SuwayomiModels', globals],
    ['./RemoteServerStore', { RemoteServerStore: class { async suwayomiClient() { return client } } }],
  ])
  const env = fixture(new Map(), imports)
  try {
    const db = await env.load('UserDataDatabase').openUserDataDatabase(context)
    const storage = new (env.load('ReaderRdbStorage').ReaderRdbStorage)(db)
    const sessions = new (env.load('ReaderSessionStore').PersistentReaderSessionStore)({
      activityDatabase: () => storage, saveSnapshot: (snapshot, turns) => storage.save(snapshot, turns),
    })
    const at = (isRead, bookmarked) => ({ chapters: [{ comicId, chapterId, isRead, bookmarked,
      updatedAt: 10200 }], progress: [], sourceHistory: [] })
    storage.applySuwayomi(at(true, false))
    storage.saveActivityEdits(at(false, true))
    imports.set('./ReaderSessionStore', { ...env.load('ReaderSessionStore'), appReaderSessionStore: () => sessions })
    const sync = new (env.load('SuwayomiSync').SuwayomiSync)(context)
    assert.equal(await sync.markRead(client, 5, true), 1)
    await sync.sync(server, comicId, true)
    assert.deepEqual(writes, [{ isBookmarked: true }])
    assert.deepEqual(storage.pendingSuwayomi(server), [])
    assert.equal(remote.isRead, true)
    assert.equal(sessions.chapterReadingState(comicId, chapterId).isRead, true)
    assert.equal(await sync.markRead(client, 5, false, [70]), 1)
    assert.deepEqual(writes.at(-1), { isRead: false })
    assert.equal(remote.lastPageRead, 2)
    assert.equal(sessions.getRemoteHistory(comicId), undefined)
    // A bookmark edited during the catalogue request must not keep an
    // older offline unread command alive, even if the server says read.
    storage.applySuwayomi(at(true, true))
    storage.saveActivityEdits(at(false, true))
    remote.isRead = true
    client.chapters = async () => {
      storage.saveActivityEdits(at(false, false))
      return [{ ...remote }]
    }
    assert.equal(await sync.markRead(client, 5, true, [70]), 1)
    assert.deepEqual(writes.at(-1), { isBookmarked: false })
    assert.equal(remote.isRead, true)
    assert.deepEqual(storage.pendingSuwayomi(server), [])
    // A phone-only chapter has no server target while absent. Its edit
    // survives, without making a successful change to 70 look unfinished.
    const offline = globals.suwayomiChapterId(server, 71)
    const local = at(true, true)
    local.chapters[0].chapterId = offline
    storage.saveActivityEdits(local)
    storage.saveActivityEdits(at(false, false))
    client.details = async () => ({ chapters: [{...remote}] })
    const sent = []
    client.updateChapters = async (ids, manga, patch) => {
      sent.push(ids)
      return ids.map(id => ({ ...remote, id, ...patch }))
    }
    assert.equal((await sync.details(client, 5, false)).pending, false)
    assert.deepEqual(sent, [[70]])
    assert.deepEqual(storage.pendingSuwayomi(server).map(x => x.chapterId), [offline])
    client.details = async () => ({ chapters: [{...remote, isRead:false}, {...remote,id:71}] })
    assert.equal((await sync.details(client, 5, true)).pending, false)
    assert.deepEqual(sent, [[70], [71]])
    assert.deepEqual(storage.pendingSuwayomi(server), [])
  } finally {
    env.close()
  }
})

test('a slow Suwayomi reply cannot erase a second page turn, while a newer independent page still wins', async t => {
  const context = { filesDir: '/suwayomi-slow-progress' }
  const { globals } = require('./remote_server_fixture.cjs')
  const server = 'suwayomi-test'
  const comicId = globals.suwayomiComicId(server, 5)
  const chapterId = globals.suwayomiChapterId(server, 70)
  let sessions
  let remote = { id: 70, mangaId: 5, lastPageRead: 0, pageCount: 10, lastReadAt: '95', isBookmarked: false, isRead: false }
  const writes = []
  let clock = 100000
  t.mock.method(Date, 'now', () => clock)
  const turn = (pageIndex, updatedAt) => {
    clock = updatedAt
    sessions.saveProgress({ comicId, chapterId, pageIndex, updatedAt, totalPages: 10,
      pageId: chapterId + ':page:' + pageIndex, progressRatio: (pageIndex + 1) / 10, completed: false })
  }
  const client = {
    serverId: server, chapters: async () => [{ ...remote }],
    async updateChapters(ids, manga, patch) {
      assert.deepEqual(ids, [70])
      writes.push(patch)
      if (patch.lastPageRead === 1) turn(2, 101100)
      if (patch.lastPageRead === 3) turn(4, 111100)
      remote = { ...remote, lastPageRead: patch.lastPageRead, lastReadAt: patch.lastPageRead === 3 ? '112' : '102' }
      return [{ ...remote }]
    },
  }
  const imports = new Map([
    ['../remote/SuwayomiModels', globals],
    ['./RemoteServerStore', { RemoteServerStore: class { async suwayomiClient() { return client } } }],
  ])
  const env = fixture(new Map(), imports)
  try {
    const db = await env.load('UserDataDatabase').openUserDataDatabase(context)
    const { ReaderRdbStorage } = env.load('ReaderRdbStorage')
    const { PersistentReaderSessionStore } = env.load('ReaderSessionStore')
    const open = () => {
      const storage = new ReaderRdbStorage(db)
      sessions = new PersistentReaderSessionStore({ activityDatabase: () => storage,
        supportsPageTurnWrites: () => true, saveSnapshot: (snapshot, turns) => storage.save(snapshot, turns) })
    }
    imports.set('./ReaderSessionStore', { ...env.load('ReaderSessionStore'), appReaderSessionStore: () => sessions })
    const { SuwayomiSync } = env.load('SuwayomiSync')
    const flush = () => new SuwayomiSync(context).sync(server, comicId, true)
    open()
    turn(1, 100200)
    assert.equal((await flush()).pending, true)
    open()
    assert.equal((await flush()).pending, false)
    assert.deepEqual(writes, [{ lastPageRead: 1 }, { lastPageRead: 2 }])
    turn(3, 110200)
    assert.equal((await flush()).pending, true)
    remote = { ...remote, lastPageRead: 7, lastReadAt: '112' }
    assert.equal((await flush()).pending, false)
    assert.equal(sessions.getProgress(comicId).pageIndex, 7)
    assert.deepEqual(writes.at(-1), { lastPageRead: 3 })
    assert.equal(sessions.getRemoteHistory(comicId), undefined)
    // A second device turned the page before this phone reopened its
    // unchanged offline page. The later open controls history, not the page.
    remote = { ...remote, lastPageRead: 6, lastReadAt: '115' }
    turn(7, 120200)
    assert.equal(sessions.flush(), true)
    open()
    // Reopening the same page has nothing to upload. Pull the full work
    // as detail does, since the writes-only worker skips an empty outbox.
    assert.equal(sessions.pendingSuwayomi(server, comicId).length, 0)
    assert.equal((await new SuwayomiSync(context).sync(server, comicId)).pending, false)
    open()
    assert.equal(sessions.getProgress(comicId).pageIndex, 6)
    assert.equal(sessions.getProgress(comicId).updatedAt, 120200)
    assert.equal(sessions.getChapterProgress(comicId, chapterId).updatedAt, 115000)
    assert.deepEqual(writes.at(-1), { lastPageRead: 3 })
    // A single offline batch gets a shared server timestamp. A lost reply
    // must not make the first chapter in the response the most recent one.
    const next = globals.suwayomiChapterId(server, 71)
    const other = { ...remote, id: 71, lastPageRead: 0, lastReadAt: '0' }
    client.chapters = async () => [{ ...remote }, { ...other }]
    let uploads = 0
    client.updateChapters = async (ids, manga, patch) => {
      uploads++
      assert.deepEqual([...ids].sort(), [70, 71])
      for (const row of [remote, other]) Object.assign(row, patch, { lastReadAt: '145' })
      throw new Error('reply lost')
    }
    turn(5, 130100)
    clock = 131200
    sessions.saveProgress({ comicId, chapterId: next, pageIndex: 5, updatedAt: clock, totalPages: 10,
      pageId: next + ':page:5', progressRatio: 0.6, completed: false })
    assert.equal((await flush()).pending, true)
    open()
    assert.equal((await flush()).pending, false)
    open()
    assert.equal(uploads, 1)
    assert.equal(sessions.getProgress(comicId).chapterId, next)
    assert.equal(sessions.getProgress(comicId).updatedAt, 131200)
    assert.equal(sessions.getChapterProgress(comicId, chapterId).updatedAt, 145000)
    // A backup round trip must retain the real turn order, even when both
    // server receipts have the same clock and the entry is later dismissed.
    const storage = new ReaderRdbStorage(db)
    const { parseReaderBackupSnapshot } = env.load('ReaderSessionStore')
    const snapshot = parseReaderBackupSnapshot(JSON.stringify({ ...storage.readForBackup(db),
      schemaVersion: env.load('ReaderSessionStore').READER_PROGRESS_PERSISTENCE_SCHEMA_VERSION }))
    storage.save(snapshot, undefined, false, undefined, ['progress'])
    open()
    assert.equal(sessions.removeHistoryEntries([comicId]), true)
    assert.equal(storage.lastPositionChapter(comicId), next)
    assert.deepEqual(storage.pendingSuwayomi(server, comicId), [])
    // A response from before a confirmed erase cannot repopulate chapter
    // positions. A later explicit refresh may pull the server's own data.
    turn(4, 151000)
    const originalRead = client.chapters
    client.chapters = async () => {
      const rows = await originalRead()
      assert.equal(sessions.removeHistoryEntries([comicId], false, 'erase'), true)
      return rows
    }
    await assert.rejects(new SuwayomiSync(context).sync(server, comicId), /sync_local_busy/)
    open()
    assert.equal(storage.lastPositionChapter(comicId), undefined)
    assert.equal(uploads, 1)
    client.chapters = originalRead
    await new SuwayomiSync(context).sync(server, comicId)
    assert.equal(sessions.getProgress(comicId), undefined)
    assert.equal(sessions.getChapterProgress(comicId, chapterId).pageIndex, 5)

    // A temporarily shorter server chapter cannot accept this turn. Its
    // read flag can still be confirmed and subsequently undone on the Web.
    turn(8, 160100)
    sessions.queueSuwayomiRead(server, comicId, [chapterId], true)
    remote.pageCount = 6
    const partial = []
    client.updateChapters = async (ids, manga, patch) => {
      partial.push(patch)
      Object.assign(remote, patch)
      if (patch.lastPageRead !== undefined) remote.lastReadAt = '162'
      return [{ ...remote }]
    }
    assert.equal((await flush()).pending, true)
    open()
    const [waiting] = sessions.pendingSuwayomi(server, comicId)
    assert.equal(waiting.page, 8)
    assert.equal(waiting.read, undefined)
    remote.isRead = false
    for (const pages of [6, -1, 0]) {
      remote.pageCount = pages
      assert.equal((await flush()).pending, true)
    }
    remote.pageCount = 10
    assert.equal((await flush()).pending, false)
    assert.deepEqual(partial, [{ isRead: true }, { lastPageRead: 8 }])
    assert.equal(sessions.chapterReadingState(comicId, chapterId).isRead, false)
  } finally {
    env.close()
  }
})

test('deleting from a prepared resume page cannot skip the first eligible book of the next page', async () => {
  const env = fixture()
  try {
    const db = await env.load('UserDataDatabase').openUserDataDatabase({ filesDir: '/resume-page' })
    const { ReaderRdbStorage, RECENT_SHELF_PAGE_SIZE: size } = env.load('ReaderRdbStorage')
    const storage = new ReaderRdbStorage(db)
    const shelf = new (env.load('LibraryRdbStorage').LibraryRdbStorage)(db)
    const progress = Array.from({ length: size + 1 }, (_, i) => ({
      comicId: 'book-' + i, chapterId: 'chapter', pageIndex: 0, totalPages: 2, progressRatio: 0.5,
      completed: false, updatedAt: size + 1 - i,
    }))
    await storage.migrate({ progress, chapters: [], sourceHistory: [] })
    await shelf.migrate({ schemaVersion: 1, comics: progress.map(row => ({ id: row.comicId, chapters: [] })) })
    const session = new (env.load('ReaderSessionStore').PersistentReaderSessionStore)({ activityDatabase: () => storage })
    session.acceptStartupPositions(storage, [], [], {
      keys: storage.readRecentPositions(size, 0, []), current: () => true,
    })
    session.removeProgress(progress[0].comicId)
    const target = progress[size].comicId
    const found = session.latestMatchingProgress(row => row.comicId === target, 1, {
      additions: [], isLoaded: () => true, filterStored: false,
    })
    assert.deepEqual(found.map(row => row.comicId), [target])
  } finally {
    env.close()
  }
})

test('resume keeps every eligible tie and rechecks live membership after turns and deletions', async () => {
  const env = fixture()
  try {
    const db = await env.load('UserDataDatabase').openUserDataDatabase({ filesDir: '/resume-ties' })
    const storage = new (env.load('ReaderRdbStorage').ReaderRdbStorage)(db)
    const progress = Array.from({ length: 71 }, (_, i) => ({
      comicId: 'r' + i, chapterId: 'ch', pageIndex: 1, totalPages: 5, progressRatio: 0.4,
      completed: false, updatedAt: i % 7 === 0 ? 1 : i % 3 === 0 ? 3 : 2,
    }))
    await storage.migrate({ progress, chapters: [], sourceHistory: [] })
    const session = new (env.load('ReaderSessionStore').PersistentReaderSessionStore)({
      activityDatabase: () => storage, saveSnapshot: (snapshot, turns) => storage.save(snapshot, turns),
      supportsPageTurnWrites: () => true,
    })
    const order = session.listProgress()
    const select = include => session.latestMatchingProgress(include, 3).map(row => row.comicId)
    const eligible = row => row.updatedAt !== 3
    const ties = order.filter(row => row.updatedAt === 2).map(row => row.comicId)
    assert.deepEqual(select(eligible), ties)
    assert.deepEqual(select(row => row.updatedAt === 1), order.filter(row => row.updatedAt === 1).map(row => row.comicId))
    session.saveProgress({ ...progress[0], pageIndex: 2 })
    assert.deepEqual(select(eligible), [progress[0].comicId, ...ties])
    session.removeProgress(progress[0].comicId)
    assert.deepEqual(select(eligible), ties)
    assert.deepEqual(session.listProgress().map(row => row.comicId), order.slice(1).map(row => row.comicId))
  } finally {
    env.close()
  }
})

test('a queued history snapshot keeps positions and deletions made while loading', async () => {
  let releaseSnapshot
  let snapshotRead
  const captured = new Promise(resolve => { snapshotRead = resolve })
  const env = fixture(new Map(), new Map([
    ['../sourceRuntime/SourceRuntimeAppRegistry', {}],
    ['./ChapterListPreferencesStore', {}],
    ['@kit.ArkTS', { taskpool: { execute: async (worker, ...args) => {
      const snapshot = await worker(...args)
      await new Promise(resolve => {
        releaseSnapshot = resolve
        snapshotRead()
      })
      return snapshot
    } } }],
  ]))
  try {
    const { openUserDataDatabase } = env.load('UserDataDatabase')
    const { ReaderRdbStorage } = env.load('ReaderRdbStorage')
    const { PersistentReaderSessionStore } = env.load('ReaderSessionStore')
    const context = { filesDir: '/queued-history' }
    const reader = new ReaderRdbStorage(await openUserDataDatabase(context))
    const comicId = 'book'
    const position = { comicId, chapterId: 'c1', pageIndex: 1, totalPages: 8, progressRatio: 0.25, completed: false, updatedAt: 100 }
    const entry = { comicId, sourceId: 'test.koma', mangaId: '/book', title: 'Book', chapterId: 'c1' }
    const remote = i => ({ kind: 'webdav', serverId: 's', comicId: 'webdav:s:book' + i,
      chapterId: 'webdav:s:chapter' + i, resourceId: 'book' + i, title: 'Old', pathSegments: ['folder', 'book' + i] })
    const updated = { ...remote(2), title: 'New', pathSegments: ['new'] }
    await reader.migrate({ progress: [position], chapters: [], sourceHistory: [entry], remoteHistory: [remote(1), remote(2)] })
    const session = new PersistentReaderSessionStore({
      load: () => { assert.fail('RDB must retain its own history') },
      activityDatabase: () => reader,
      supportsPageTurnWrites: () => true,
      saveSnapshot: (snapshot, turns) => reader.save(snapshot, turns),
    })
    const preparation = session.prepareHistory(context)
    assert.ok(preparation)
    await Promise.race([captured, preparation])
    session.saveProgress({ ...position, pageIndex: 5, updatedAt: 200 })
    session.removeSourceHistory(comicId)
    session.removeRemoteHistory(remote(1).comicId)
    session.saveRemoteHistory(updated)
    releaseSnapshot()
    await preparation
    assert.equal(session.listProgress()[0].pageIndex, 5)
    assert.deepEqual(session.listSourceHistory(), [])
    assert.deepEqual(reader.readRemoteHistory().map(row => row.title), ['New'])
    assert.deepEqual(session.listRemoteHistory(), [updated])
    assert.equal(session.prepareHistory(context), undefined)
    session.flush()
  } finally {
    env.close()
  }
})

test('cloud reading retries a stale snapshot and keeps the local page after the cloud overwrites its row', async () => {
  let resume
  let captured
  const capturedSnapshot = new Promise(resolve => { captured = resolve })
  let hold = true
  const env = fixture(new Map(), new Map([
    ['../sourceRuntime/SourceRuntimeAppRegistry', {}],
    ['./ChapterListPreferencesStore', {}],
    ['@kit.ArkTS', { taskpool: { execute: async (worker, ...args) => {
      const result = await worker(...args)
      if (hold) {
        hold = false
        await new Promise(resolve => {
          resume = resolve
          captured()
        })
      }
      return result
    } } }],
  ]))
  try {
    const { openUserDataDatabase } = env.load('UserDataDatabase')
    const { ReaderRdbStorage } = env.load('ReaderRdbStorage')
    const { PersistentReaderSessionStore } = env.load('ReaderSessionStore')
    const context = { filesDir: '/queued-cloud-reading' }
    const store = await openUserDataDatabase(context)
    const reader = new ReaderRdbStorage(store)
    const comicId = 'com.rumanhua.koma:/book/'
    const chapterId = 'c1'
    const position = { comicId, chapterId, pageId: 'p3', pageIndex: 3, totalPages: 8, progressRatio: 0.5,
      completed: false, updatedAt: 100 }
    await reader.migrate({ progress: [position], sourceHistory: [{
      comicId, chapterId, sourceId: 'com.rumanhua.koma', mangaId: '/book/', title: 'Book',
    }], chapters: [{ comicId, chapterId, position, isRead: false, bookmarked: true, updatedAt: 100 }] })
    const session = new PersistentReaderSessionStore({
      load: () => { assert.fail('RDB must retain its own history') },
      activityDatabase: () => reader,
      supportsPageTurnWrites: () => true,
      saveSnapshot: (snapshot, turns) => reader.save(snapshot, turns),
    })
    const pending = session.prepareCloudChapterStates(context, () => {})
    await Promise.race([capturedSnapshot, pending])
    session.saveProgress({ ...position, pageId: 'p6', pageIndex: 6, updatedAt: 200 })
    resume()
    await assert.rejects(pending, /sync_local_busy/)
    assert.equal(session.flush(), true)
    await session.prepareCloudChapterStates(context, () => {})
    await store.execute('UPDATE reader_current_positions SET page_index = 1, saved_at = 50 WHERE comic_id = ?', [comicId])
    session.applyCloudReading(reader, [{ comicId, chapterIds: [chapterId] }])
    assert.equal(session.getProgress(comicId).pageIndex, 6)
    assert.equal(session.isChapterBookmarked(comicId, chapterId), true)
  } finally {
    env.close()
  }
})

test('the first category migration keeps memberships when reads see only committed aliases', async () => {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-category-upgrade-'))
  const rdb = createRdbPort(path.join(directory, 'Koma.db'))
  const env = fixture(new Map(), new Map([
    ['@kit.ArkTS', { util: { TextEncoder: class { encodeInto(value) { return Buffer.from(value) } } } }],
    ['@kit.CryptoArchitectureKit', { cryptoFramework: { createMd() {
      const hash = createHash('sha256')
      return { updateSync: ({ data }) => hash.update(data), digestSync: () => ({ data: hash.digest() }) }
    } } }],
  ]), rdb)
  try {
    const { openUserDataDatabase } = env.load('UserDataDatabase')
    const { LibraryRdbStorage } = env.load('LibraryRdbStorage')
    const store = await openUserDataDatabase({ filesDir: directory })
    const committed = await rdb.relationalStore.getRdbStore({ filesDir: directory + '/read' }, { name: 'Koma.db' })
    const library = new LibraryRdbStorage({ ...store, querySqlSync: committed.querySqlSync })
    const categoryId = 'custom_1795348835811_1'
    const workId = 'com.rumanhua.koma:/work/'
    await library.migrate({
      schemaVersion: 1,
      customCategories: [{ id: categoryId, name: '国漫', sortOrder: 0, createdAt: 1, updatedAt: 1 }],
      comics: [{ id: workId, title: 'Work', sourceKind: 'private_library', sourceRuntimeId: 'com.rumanhua.koma',
        remoteResourceId: '/work/', categoryIds: [categoryId], chapters: [] }],
    })
    const rootUri = 'file://docs/Comics'
    store.executeSync('INSERT INTO shelf_local_folder_categories (root_uri, category_id) VALUES (?, ?)', [rootUri, categoryId])

    library.migrateCategoryIds()
    const after = library.read()
    assert.equal(after.customCategories.length, 1)
    assert.notEqual(after.customCategories[0].id, categoryId)
    assert.deepEqual(after.comics[0].categoryIds, [after.customCategories[0].id])
    const links = [{ rootUri, categoryId: after.customCategories[0].id }]
    assert.deepEqual(library.localFolderCategoryLinks(), links)
    // A previous release could have updated every membership but left the folder on the old ID.
    store.executeSync('UPDATE shelf_local_folder_categories SET category_id = ?', [categoryId])
    library.migrateCategoryIds()
    assert.deepEqual(library.localFolderCategoryLinks(), links)
    assert.deepEqual(library.read(), after)
  } finally {
    env.close()
    fs.rmSync(directory, { recursive: true, force: true })
  }
})

test('a shelf snapshot keeps the original chapter order across local and shared rows during recovery', async () => {
  const env = fixture()
  try {
    const context = { filesDir: '/recovering-shelf' }
    const store = await env.load('UserDataDatabase').openUserDataDatabase(context)
    const { LibraryRdbStorage, withShelfSnapshot } = env.load('LibraryRdbStorage')
    const ids = Array.from({ length: 66 }, (_, i) => 'chapter-' + i)
    const comics = Array.from({ length: 164 }, (_, i) => ({
      id: 'book-' + i, title: 'Work', sourceKind: 'komga_remote', chapters: [],
      sourceMetadata: { sharedChapterIds: i === 0 ? ids : [] },
    }))
    await new LibraryRdbStorage(store).migrate({ schemaVersion: 1, comics })
    await store.execute("INSERT INTO shelf_works (comic_id) VALUES ('book-0')")
    await store.execute('INSERT INTO shelf_shared_chapters SELECT * FROM shelf_shared_chapters_local ' +
      'WHERE chapter_order IN (1, 62, 64)')
    await store.execute('DELETE FROM shelf_shared_chapters_local WHERE chapter_order IN (1, 62, 64)')
    const rows = await withShelfSnapshot(context, (shelf, reader) => shelf.readWorkSummaries('all', reader))
    assert.deepEqual(rows.find(row => row.id === 'book-0').sourceMetadata.sharedChapterIds, ids)
  } finally {
    env.close()
  }
})

test('a cloud catalog counts before chapter hydration and hydrates an unchanged catalog with its real total', async () => {
  const env = fixture()
  try {
    const { openUserDataDatabase } = env.load('UserDataDatabase')
    const { LibraryRdbStorage } = env.load('LibraryRdbStorage')
    const { ReaderRdbStorage } = env.load('ReaderRdbStorage')
    const { updatedSourceMangaDetail } = env.load('LibraryPersistence')
    const store = await openUserDataDatabase({ filesDir: '/shelf-cloud-count' })
    const library = new LibraryRdbStorage(store)
    const reader = new ReaderRdbStorage(store)
    const id = 'com.komiic.koma:kic:1'
    const ids = ['kic-ch:100', 'kic-ch:101']
    await store.execute('INSERT INTO shelf_works (comic_id, source_runtime_id, remote_resource_id, title, ' +
      'chapter_catalog_updated_at, has_shared_chapters) VALUES (?,?,?,?,?,1)', [id, 'com.komiic.koma', 'kic:1', 'Work', 1])
    for (const [index, chapter] of ids.entries()) {
      await store.execute('INSERT INTO shelf_shared_chapters (comic_id, chapter_order, chapter_id) VALUES (?,?,?)',
        [id, index, chapter])
    }

    const received = library.cloudShelfEdits([id], false, false).after.works[0]
    assert.equal(received.chapters.length, 0)
    assert.equal(reader.readShelfChapterFacts([id])[0].chapterCount, ids.length)

    const catalog = ids.map((chapter, index) => ({ id: chapter, title: String(index + 1) }))
    const refreshed = updatedSourceMangaDetail(received, { title: 'Work' }, catalog, true, [], 'same-catalog')
    library.saveExistingWorks([refreshed])
    const saved = library.readWork(id)
    assert.deepEqual(saved.chapters.map(chapter => chapter.id), ids)
    assert.equal(saved.chapterCount, ids.length)
    assert.equal(saved.sourceMetadata.chapterCatalogUpdatedAt, 1)
  } finally {
    env.close()
  }
})

test('local chapter summaries skip pages and a failed async shelf removal keeps both catalogs', async () => {
  const env = fixture()
  try {
    const { openUserDataDatabase } = env.load('UserDataDatabase')
    const { LibraryRdbStorage } = env.load('LibraryRdbStorage')
    const store = await openUserDataDatabase({ filesDir: '/local-remove-shelf' })
    const temporaryDirectory = 'v1-a1a1a1a1-0000-4000-8000-000000000001'
    const retainedDirectory = 'v1-b2b2b2b2-0000-4000-8000-000000000002'
    const makeWork = id => {
      const sourcePath = `/fixture/${id}.cbz`
      const backing = `/private/import/${id === 'retained' ? retainedDirectory : temporaryDirectory}/archive.zip`
      const chapterId = `${id}:chapter`
      const pages = Array.from({ length: 500 }, (_, index) => ({ id: `${chapterId}:${index}`,
        comicId: id, chapterId, index, uri: `comiczippage://${encodeURIComponent(backing)}/${index}.jpg`,
        fileName: `${index}.jpg`, sortKey: String(index) }))
      return { id, title: id, sourceKind: 'local_archive', sourcePath, sortTitle: id,
        preferredDirection: 'left_to_right', chapterCount: 1, pageCount: pages.length, createdAt: 1, updatedAt: 1,
        chapters: [{ id: chapterId, comicId: id, title: 'Chapter', index: 0, sourcePath, sortKey: 'chapter',
          pages, pageCount: pages.length, createdAt: 1, updatedAt: 1 }] }
    }
    const library = new LibraryRdbStorage(store)
    const temporary = makeWork('temporary')
    temporary.localImportOrigin = { kind: 'archive', sourceUris: ['file://picked/temporary.epub'], epubOrderRevision: 1 }
    const pages = temporary.chapters[0].pages
    pages[87].id = pages[440].id
    await library.saveImportedWorks([temporary, makeWork('retained')], true)
    const summary = library.readChapterSummaries('temporary')[0]
    assert.deepEqual([summary.id, summary.pageCount, summary.pages.length], ['temporary:chapter', 500, 0])
    assert.equal(library.readCatalog('temporary')[0].pages.length, 500)

    const saved = { comicId: 'temporary', chapterId: summary.id, pageIndex: 440, totalPages: 500,
      pageId: pages[440].id, completed: true, updatedAt: 17, progressRatio: 441 / 500 }
    assert.equal(library.readShelfProgress(temporary, saved), saved)
    const moved = library.readShelfProgress(temporary, { ...saved, pageIndex: 90 })
    assert.deepEqual([moved.pageIndex, moved.progressRatio, moved.completed, moved.updatedAt], [87, 88 / 500, true, 17])
    assert.deepEqual(library.presentShelfChapters([saved]), new Set(['temporary']))

    env.failNextCommit('disk full')
    await assert.rejects(library.removeLocalWorks(['temporary']), /disk full/)
    assert.equal(library.readCatalog('temporary')[0].pages.length, 500)
    assert.deepEqual(await library.referencedImportDirectoryNames(), new Set([temporaryDirectory, retainedDirectory]))
    await library.removeLocalWorks(['temporary'])
    assert.equal(library.readWork('temporary', false), undefined)
    assert.deepEqual(library.readCatalog('temporary'), [])
    assert.equal(library.readShelfProgress(temporary, saved), undefined)
    assert.equal(library.presentShelfChapters([saved]).size, 0)
    assert.equal(library.readCatalog('retained')[0].pages.length, 500)
    assert.deepEqual(await library.referencedImportDirectoryNames(), new Set([retainedDirectory]))
  } finally {
    env.close()
  }
})

test('a synced removal refreshes only the affected work when its membership row is already gone', async () => {
  const env = fixture()
  try {
    const { openUserDataDatabase } = env.load('UserDataDatabase')
    const { LibraryRdbStorage } = env.load('LibraryRdbStorage')
    const cloud = env.load('../deviceSync/HuaweiCloudBusinessTables')
    const store = await openUserDataDatabase({ filesDir: '/cloud-membership-delete' })
    const library = new LibraryRdbStorage(store)
    const affected = 'com.rumanhua.koma:/affected/'
    const other = 'com.rumanhua.koma:/other/'
    const sharedWork = id => ({
      id, title: id, sourceKind: 'private_library', sourceRuntimeId: 'com.rumanhua.koma',
      remoteResourceId: id.slice(id.indexOf(':') + 1), categoryIds: ['reading'], chapters: [],
    })
    await library.migrate({
      schemaVersion: 1, comics: [sharedWork(affected), sharedWork(other)],
      customCategories: [{ id: 'reading', name: 'Reading', sortOrder: 0, createdAt: 1, updatedAt: 1 }],
    })
    assert.deepEqual(library.readWork(affected).categoryIds, ['reading'])
    await cloud.prepareCloudWorkDeletions(store)
    const row = store.querySqlSync('SELECT rowid FROM shelf_memberships WHERE comic_id = ?', [affected])
    assert.equal(row.goToNextRow(), true)
    const rowId = row.getLong(0)
    row.close()
    await cloud.startCloudWorkDeletions(store)
    await store.execute('DELETE FROM shelf_memberships WHERE rowid = ?', [rowId])
    await cloud.stopCloudWorkDeletions(store)
    const change = { table: 'shelf_memberships', inserted: [], updated: [], deleted: [rowId] }

    // Exercise publication with and without the delayed ArkData callback.
    for (const changes of [[], [change]]) {
      const effects = await cloud.cloudBusinessChanges(store, changes, ['shelf'])
      assert.deepEqual(Array.from(effects.groups), ['shelf'])
      assert.deepEqual(Array.from(effects.shelfWorks), [affected])
      const edits = library.cloudShelfEdits(Array.from(effects.shelfWorks), effects.categories, effects.smartCategories)
      assert.deepEqual(edits.after.works.map(work => [work.id, work.categoryIds]), [[affected, []]])
    }
    const effects = await cloud.cloudBusinessChanges(store, [change], ['shelf'])
    await cloud.acknowledgeCloudWorkDeletions(store, effects.deletedWorkSerial)
    assert.deepEqual(Array.from((await cloud.cloudBusinessChanges(store, [change], ['shelf'])).groups), [])
    assert.deepEqual(library.readWork(other).categoryIds, ['reading'])
  } finally {
    env.close()
  }
})

test('cloud category changes publish valid rules and clear only memberships in the deleted category', async () => {
  const env = fixture()
  try {
    const { openUserDataDatabase } = env.load('UserDataDatabase')
    const { LibraryRdbStorage } = env.load('LibraryRdbStorage')
    const store = await openUserDataDatabase({ filesDir: '/cloud-category-delete' })
    const library = new LibraryRdbStorage(store)
    const deleted = 'custom_deleted'
    const kept = 'custom_kept'
    const shared = 'com.rumanhua.koma:/category-delete/'
    const category = id => ({ id, name: id, sortOrder: 0, createdAt: 1, updatedAt: 1 })
    await library.migrate({
      schemaVersion: 1,
      comics: [
        { id: shared, title: 'Shared work', sourceRuntimeId: 'com.rumanhua.koma', sourceKind: 'private_library',
          remoteResourceId: '/category-delete/', chapters: [], categoryIds: [deleted, kept] },
        { id: 'device-book', chapters: [], categoryIds: [deleted] },
        { id: 'untouched', chapters: [], categoryIds: [kept] },
      ],
      customCategories: [category(deleted), category(kept)],
    })
    await store.execute('DELETE FROM shelf_categories WHERE category_id = ?', [deleted])
    const edits = library.cloudShelfEdits([], true, false, [deleted])
    assert.deepEqual(edits.comicIds.sort(), [shared, 'device-book'].sort())
    assert.deepEqual(library.readWork(shared).categoryIds, [kept])
    assert.deepEqual(library.readWork('device-book').categoryIds, [])
    assert.deepEqual(library.readWork('untouched').categoryIds, [kept])

    const smart = 'smart:ede5a39b-c6a8-459a-b346-2b87c1405302'
    await store.execute('INSERT INTO shelf_smart_categories (category_id, name, sort_order, created_at, updated_at) ' +
      'VALUES (?, ?, ?, ?, ?)', [smart, 'Smart', 0, 1, 1])
    assert.deepEqual(library.cloudShelfEdits([], false, true).after.smartCategories, [])
    await store.execute('INSERT INTO shelf_smart_category_filters (category_id, filter_order, method, excluded) ' +
      'VALUES (?, ?, ?, ?)', [smart, 0, 'downloaded', 0])
    assert.equal(library.cloudShelfEdits([], false, true).after.smartCategories[0].id, smart)
    await store.execute('DELETE FROM shelf_smart_category_filters WHERE category_id = ?', [smart])
    assert.deepEqual(library.cloudShelfEdits([], false, true).after.smartCategories, [])
    assert.deepEqual(library.read().smartCategories, [])
  } finally {
    env.close()
  }
})

test('one old smart category keeps its rules and view settings when its WebDAV and cloud IDs meet', async () => {
  const env = fixture(new Map(), new Map([
    ['@kit.ArkTS', { util: { TextEncoder: class { encodeInto(value) { return Buffer.from(value) } } } }],
    ['@kit.CryptoArchitectureKit', { cryptoFramework: { createMd() {
      const hash = createHash('sha256')
      return { updateSync: ({ data }) => hash.update(data), digestSync: () => ({ data: hash.digest() }) }
    } } }],
  ]))
  try {
    const { openUserDataDatabase } = env.load('UserDataDatabase')
    const { LibraryRdbStorage } = env.load('LibraryRdbStorage')
    const store = await openUserDataDatabase({ filesDir: '/smart-category-legacy-identity' })
    const library = new LibraryRdbStorage(store)
    const legacy = 'smart:1794493520614'
    const canonical = 'smart:220a2111-e44f-5bc3-6982-42a8d386326a'
    const sourceRule = { method: 'source', value: 'source:net.bilimanga.koma', exclude: false }
    const strategy = { categoryId: legacy, sortBy: 'title', readState: 'all', updatedAt: 2 }
    await library.migrate({ schemaVersion: 1, comics: [],
      smartCategories: [{ id: canonical, name: '哔哩', sortOrder: 0, createdAt: 1, updatedAt: 1, filters: [sourceRule] }],
      categoryDisplayStrategies: [strategy],
    })
    await store.execute('INSERT INTO shelf_smart_categories VALUES (?, ?, ?, ?, ?, ?)', [legacy, 0, '哔哩', 0, 1, 2])
    assert.equal(library.cloudShelfEdits([], false, true).after.smartCategories[0].id, canonical)
    await store.execute('INSERT INTO shelf_smart_category_filters VALUES (?, ?, ?, ?, ?)',
      [legacy, 0, sourceRule.method, sourceRule.value, 0])
    const resultImage = library.cloudShelfEdits([], false, true).after
    const merged = resultImage.smartCategories
    assert.deepEqual(merged.map(category => [category.id, category.name, category.filters]), [[canonical, '哔哩', [sourceRule]]])
    assert.equal(resultImage.displayStrategies[0].categoryId, canonical)
    assert.equal(resultImage.displayStrategies[0].sortBy, 'title')
    const result = await store.querySql('SELECT category_id FROM shelf_smart_categories ORDER BY category_id')
    try {
      assert.equal(result.goToNextRow(), true)
      assert.equal(result.getString(0), canonical)
      assert.equal(result.goToNextRow(), false)
    } finally {
      result.close()
    }
    library.migrateCategoryIds()
    assert.deepEqual(library.read().smartCategories, merged)
  } finally {
    env.close()
  }
})

test('a downloaded work with no shared URL can be loaded again after restarting the shelf', async () => {
  const env = fixture()
  try {
    const { openUserDataDatabase } = env.load('UserDataDatabase')
    const { LibraryRdbStorage } = env.load('LibraryRdbStorage')
    const store = await openUserDataDatabase({ filesDir: '/cloud-shelf-reopen' })
    const library = new LibraryRdbStorage(store)
    await library.migrate({ schemaVersion: 1, comics: [] })
    const source = 'com.rumanhua.koma'
    const work = '/downloaded-work/'
    const comicId = `${source}:${work}`
    await store.execute('INSERT INTO shelf_works (comic_id, source_runtime_id, remote_resource_id, title) VALUES (?, ?, ?, ?)',
      [comicId, source, work, 'Downloaded work'])

    const edits = library.cloudShelfEdits([comicId], false, false)
    assert.equal(edits.after.works[0].sourcePath, work)
    const reopened = new LibraryRdbStorage(store).read()
    assert.equal(reopened.comics[0].sourcePath, work)
    assert.equal(reopened.comics[0].remoteResourceId, work)
  } finally {
    env.close()
  }
})

test('saving reader statistics keeps downloaded positions without recent history in their existing scope', async () => {
  const env = fixture()
  try {
    const { openUserDataDatabase } = env.load('UserDataDatabase')
    const { ReaderRdbStorage } = env.load('ReaderRdbStorage')
    const store = await openUserDataDatabase({ filesDir: '/cloud-reader-history-removed' })
    const reader = new ReaderRdbStorage(store)
    const comicId = 'com.utifa.koma:utifa:1413'
    const chapterId = 'utifa-read:1413:8810'
    await store.execute('INSERT INTO reader_current_positions (comic_id, chapter_id, page_index) VALUES (?, ?, 28)',
      [comicId, chapterId])
    await store.execute('INSERT INTO reader_chapter_states (comic_id, chapter_id, has_position, page_index) VALUES (?, ?, 1, 28)',
      [comicId, chapterId])
    const snapshot = reader.read()
    const local = { ...snapshot.chapters[0], chapterId: 'private-chapter', position: undefined }
    snapshot.chapters.push(local)
    reader.save(snapshot)

    for (const table of ['reader_current_positions', 'reader_chapter_states']) {
      const shared = await store.querySql('SELECT chapter_id, page_index FROM ' + table + ' WHERE comic_id = ?', [comicId])
      assert.equal(shared.goToNextRow(), true)
      assert.equal(shared.getString(0), chapterId)
      assert.equal(shared.getLong(1), 28)
      assert.equal(shared.goToNextRow(), false)
      shared.close()
    }
    const localChapter = await store.querySql('SELECT chapter_id FROM reader_chapter_states_local WHERE comic_id = ?', [comicId])
    assert.equal(localChapter.goToNextRow(), true)
    assert.equal(localChapter.getString(0), local.chapterId)
    localChapter.close()
  } finally {
    env.close()
  }
})

test('retaining a newer page does not restore deleted source history', async () => {
  const env = fixture()
  try {
    const { openUserDataDatabase } = env.load('UserDataDatabase')
    const { ReaderRdbStorage } = env.load('ReaderRdbStorage')
    const store = await openUserDataDatabase({ filesDir: '/cloud-history-delete' })
    const reader = new ReaderRdbStorage(store)
    const comicId = 'com.rumanhua.koma:/history-delete/'
    const chapterId = 'chapter'
    const progress = { comicId, chapterId, pageIndex: 3, totalPages: 8, progressRatio: 0.5, completed: false, updatedAt: 200 }
    const history = { comicId, sourceId: 'com.rumanhua.koma', mangaId: '/history-delete/', title: 'Test', chapterId }
    const before = { progress: [progress], sourceHistory: [history], chapters: [{
      comicId, chapterId, position: progress, sourceIdentity: { source: 'com.rumanhua.koma', work: '/history-delete/' },
      isRead: false, bookmarked: true, updatedAt: 200,
    }] }
    await reader.migrate(before)
    await store.execute('UPDATE reader_current_positions SET page_index = 1, saved_at = 100 WHERE comic_id = ?', [comicId])
    await store.execute('DELETE FROM reader_source_history WHERE comic_id = ?', [comicId])
    const scope = [{ comicId, chapterIds: [chapterId] }]
    const reading = reader.applyCloudReading(scope, before)
    assert.equal(reading.progress[0].pageIndex, 3)
    assert.equal(reading.chapters[0].bookmarked, true)
    assert.deepEqual(reading.sourceHistory, [])
    assert.deepEqual(reader.readSyncEdits(scope).sourceHistory, [])
  } finally {
    env.close()
  }
})

test('v20 footprints keep original artwork locally and recheck private membership before a cloud round', async () => {
  const { randomUUID } = require('node:crypto')
  const rdb = createRdbPort()
  const original = fixture(new Map(), new Map(), rdb)
  const context = { filesDir: '/visits-v20' }
  try {
    const store = await original.load('UserDataDatabase').openUserDataDatabase(context)
    const { LibraryRdbStorage } = original.load('LibraryRdbStorage')
    const library = new LibraryRdbStorage(store)
    const source = 'org.example.test', category = 'custom_hidden', comicId = source + ':series'
    await library.migrate({ schemaVersion: 1, comics: [{ id: comicId, title: 'Series', sourceKind: 'private_library',
      sourceRuntimeId: source, remoteResourceId: 'series', chapters: [], categoryIds: [category] }],
      customCategories: [{ id: category, name: 'Test', sortOrder: 0, createdAt: 1, updatedAt: 1 }] })
    store.executeSync('DROP VIEW work_footprints_all')
    store.executeSync('DROP TABLE work_footprints_local')
    // Recreate the original 13-column v20 table, before the scope split and product names.
    for (const column of ['local_title', 'local_chapter', 'local_source_name', 'local_cover_uri', 'market_name']) {
      store.executeSync('ALTER TABLE work_footprints DROP COLUMN ' + column)
    }
    const event = randomUUID(), local = randomUUID(), origin = randomUUID(), url = 'https://example.test/a?token=secret'
    const add = (id, book, runtime, manga, cover) => store.executeSync(
      'INSERT INTO work_footprints VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)',
      [id, randomUUID(), origin, 'phone', book, runtime, manga, 'Series', 'Source', cover, '', 1710000000000, 1710000000000])
    add(event, comicId, source, 'series', url)
    add(local, 'local', '', '', 'file://sandbox')
    store.version = 20
    const current = fixture(new Map(), new Map(), rdb)
    const db = await current.load('UserDataDatabase').openUserDataDatabase(context)
    const { prepareCloudFootprints, putFootprint } = current.load('FootprintScope')
    const { footprintsById, footprintKeys, footprintModels } = current.load('FootprintRows')
    const posted = () => {
      const rows = db.querySqlSync('SELECT event_id, cover_uri FROM work_footprints')
      const values = []
      try { while (rows.goToNextRow()) values.push([rows.getString(0), rows.getString(1)]) } finally { rows.close() }
      return values
    }
    assert.deepEqual(posted(), [[event, '']])
    assert.equal(footprintsById(db, [event])[0].marketName, undefined)
    assert.equal(footprintsById(db, [event])[0].coverUri, url)
    db.executeSync('UPDATE shelf_categories SET is_private = 1 WHERE category_id = ?', [category])
    await prepareCloudFootprints(db)
    assert.deepEqual(posted(), [])
    assert.deepEqual(footprintKeys(db), [local])
    db.executeSync('UPDATE shelf_categories SET is_private = 0 WHERE category_id = ?', [category])
    await prepareCloudFootprints(db)
    assert.deepEqual(posted(), [[event, '']])
    assert.equal(footprintsById(db, [event])[0].coverUri, url)
    assert.equal(footprintsById(db, [local])[0].coverUri, 'file://sandbox')

    const { exportFootprints, restoreFootprints } = current.load('BusinessBackupExport')
    const backup = JSON.parse(JSON.stringify(exportFootprints(db)))
    assert.equal(backup.find(row => row.id === local).localOnly, true)
    await restoreFootprints(context, backup)
    await prepareCloudFootprints(db)
    assert.deepEqual(posted(), [[event, '']])
    assert.equal(footprintsById(db, [local])[0].sourceId, '')
    const unmarked = backup.map(row => row.id === local ? { ...row, localOnly: false, shareableAfterPrivacy: undefined } : row)
    await assert.rejects(restoreFootprints(context, unmarked), /backup_content_invalid/)
    await assert.rejects(restoreFootprints(context, backup.map(row => row.id === local ?
      { ...row, shareableAfterPrivacy: true } : row)), /backup_content_invalid/)

    // A new named visit can identify old visits, but never copy the name
    // into them or reveal a name obtained only from a now-private work.
    const old = footprintsById(db, [event])[0]
    const here = randomUUID()
    for (const from of [origin, randomUUID(), here]) {
      putFootprint(db, { ...old, id: randomUUID(), visitId: randomUUID(), origin: from, marketName: 'HUAWEI Pura 80' })
    }
    assert.deepEqual(footprintModels(db, here).map(m => [m.marketName, m.number]),
      [['HUAWEI Pura 80', 1], ['HUAWEI Pura 80', 2]])
    assert.equal(footprintsById(db, [event])[0].marketName, undefined)
    db.executeSync('UPDATE shelf_categories SET is_private = 1 WHERE category_id = ?', [category])
    assert.deepEqual(footprintModels(db, here).map(m => [m.origin, m.marketName, m.number]), [[origin, undefined, undefined]])
  } finally { original.close() }
})

test('cloud publication drains late and partially successful changes without another transfer', async t => {
  const env = fixture(new Map(), new Map([
    ['@kit.AbilityKit', {}],
    ['@kit.BasicServicesKit', { deviceInfo: { sdkApiVersion: 26, apiAvailable: version => version === '26.0.0' } }],
    ['./DeviceSyncOwners', {}],
    ['./DeviceSyncStorage', {}],
    ['../model/ReaderSessionStore', {}],
    ['../model/ReaderPreferencesStore', {}],
    ['../model/SearchHistoryStore', { SearchHistoryStore: class { async applyCloudTermRemovals() {} } }],
    ['../model/SourceLibraryComic', {}],
    ['../sourceRuntime/SourceIndexService', {}],
    ['../viewmodel/SourcePackageManagerCache', {}],
    ['../diagnostics/DiagnosticLogger', { DiagnosticLogger: { info() {}, warn() {}, exception() {} } }],
  ]))
  try {
    const { openUserDataDatabase } = env.load('UserDataDatabase')
    const { LibraryRdbStorage } = env.load('LibraryRdbStorage')
    const { prepareCloudWorkDeletions } = env.load('../deviceSync/HuaweiCloudBusinessTables')
    const { appHuaweiCloudSync: sync } = env.load('../deviceSync/HuaweiCloudSync')
    const context = { filesDir: '/cloud-publication' }
    const store = await openUserDataDatabase(context)
    const library = new LibraryRdbStorage(store)
    const id = 'com.rumanhua.koma:/publication/'
    const categoryId = 'custom_publication'
    const work = { id, title: 'Test work', sourceKind: 'private_library', sourceRuntimeId: 'com.rumanhua.koma',
      remoteResourceId: '/publication/', chapters: [] }
    await library.migrate({ schemaVersion: 1, comics: [work],
      customCategories: [{ id: categoryId, name: 'Test', sortOrder: 0, createdAt: 1, updatedAt: 1 }] })
    await prepareCloudWorkDeletions(store)
    let savedSuccess = 0
    let failReceipt = false
    const storage = {
      updateCloud: action => action({}),
      async prepareCloudSuccess(time, guard) {
        return {
          publish() {
            guard()
            if (failReceipt) throw Error('receipt_write_failed')
            savedSuccess = time
          },
          async dispose() {},
        }
      },
    }
    Object.assign(sync, { context, storage, selection: () => ['shelf'],
      distributedStore: async () => store })
    sync.view.enabled = true
    sync.view.available = true
    const nativeConfiguration = []
    sync.configureCloudTables = async (_store, _tables, enabled) => { nativeConfiguration.push(enabled) }

    let visible = library.readWork(id)
    let published
    sync.attachPublisher((_groups, _reading, shelf) => {
      if (!shelf?.comicIds.includes(id)) return
      visible = shelf.after.works.find(comic => comic.id === id)
      published?.()
    })
    sync.transfer = async (_store, tables) => {
      if (tables.includes('shelf_works')) await store.execute('DELETE FROM shelf_works WHERE comic_id = ?', [id])
    }
    await sync.sync()
    assert.equal(library.readWork(id), undefined)
    assert.equal(visible.id, id)
    await new Promise((resolve, reject) => {
      const timer = setTimeout(() => reject(Error('late change was not published')), 1000)
      published = () => { clearTimeout(timer); resolve() }
      sync.receiveChanges([{ table: 'shelf_works', inserted: [], updated: [], deleted: [id] }])
    })
    assert.equal(visible, undefined)

    library.saveExistingWorks([{ ...work, categoryIds: [categoryId] }])
    visible = library.readWork(id)
    assert.deepEqual(visible.categoryIds, [categoryId])
    sync.transfer = async (_store, tables) => {
      if (!tables.includes('shelf_memberships')) return
      await store.execute('DELETE FROM shelf_memberships WHERE comic_id = ?', [id])
      throw Error('partial')
    }
    await sync.sync()
    assert.deepEqual(visible.categoryIds, [])
    assert.equal(sync.view.error, 'partial')

    let stopped = 0
    let finish
    let notifyStarted
    const started = new Promise(resolve => { notifyStarted = resolve })
    sync.transfer = async () => new Promise(resolve => { finish = resolve; notifyStarted() })
    store.stopCloudSync = async () => { stopped++; finish() }
    const active = sync.sync()
    await started
    await sync.setEnabled(false)
    finish()
    await active
    assert.equal(sync.view.enabled, false)
    assert.equal(stopped, 1)
    assert.equal(nativeConfiguration.at(-1), false)

    const { BackupRestoreActivity } = env.load('../model/BackupRestoreActivity')
    delete sync.transfer
    sync.view.enabled = true
    // A page save can run in the same JS turn as cloud footprint preparation.
    // This SQLite fixture rejects overlapping writers instead of waiting for
    // a continuation on the blocked thread, as ArkData did on device 237.
    const { ReaderRdbStorage } = env.load('ReaderRdbStorage')
    const reader = new ReaderRdbStorage(store)
    const position = { comicId: id, chapterId: 'c1', pageId: 'p3', pageIndex: 3, totalPages: 8,
      progressRatio: 0.5, completed: false, updatedAt: 100 }
    const turns = [{ comicId: id, chapterId: 'c1', position, isRead: false, updatedAt: 100 }]
    let transfers = 0
    store.cloudSync = async (_mode, _tables, callback) => { transfers++; callback({ schedule: 2, code: 0 }) }
    const pending = sync.transfer(store, ['work_footprints'])
    try {
      reader.save({ progress: [position], sourceHistory: [], chapters: turns }, turns)
    } finally {
      await pending
    }
    assert.equal(reader.lastPositionChapter(id), 'c1')
    assert.equal(transfers, 1)
    env.failNextCommit('footprint scope failed')
    await assert.rejects(sync.transfer(store, ['work_footprints']), /footprint scope failed/)
    assert.equal(transfers, 1)
    assert.equal(reader.lastPositionChapter(id), 'c1')

    sync.selection = () => ['search-history']
    // A successful platform transfer cannot advance the visible timestamp
    // if publication of its durable success receipt fails.
    const priorSuccess = sync.view.lastSuccess
    failReceipt = true
    await sync.sync()
    assert.equal(sync.view.error, 'receipt_write_failed')
    assert.equal(sync.view.lastSuccess, priorSuccess)
    assert.equal(savedSuccess, priorSuccess)
    failReceipt = false
    t.mock.timers.enable({ apis: ['setTimeout'] })
    try {
      for (const code of [0, 2, 4]) {
        let notifyNative
        const nativeStarted = new Promise(resolve => { notifyNative = resolve })
        store.cloudSync = async (_mode, _tables, callback) => { notifyNative(callback) }
        const receiving = sync.sync()
        const completeNative = await nativeStarted
        const previousSuccess = sync.view.lastSuccess
        try {
          assert.throws(() => BackupRestoreActivity.beginRestore(), /backup_restore_busy/)
          t.mock.timers.tick(240001)
          await new Promise(resolve => setImmediate(resolve))
          assert.equal(sync.view.busy, true)
          assert.equal(sync.view.error, '')
          assert.equal(sync.sync(), receiving)
          assert.throws(() => BackupRestoreActivity.beginRestore(), /backup_restore_busy/)
          await assert.rejects(BackupRestoreActivity.runDeviceSyncCommit(async () => {}), /sync_local_busy/)
          let delayedResolved = false
          const delayedCommit = BackupRestoreActivity.runDeviceSyncCommitWhenIdle(async () => {
            delayedResolved = true
            return 'delayed'
          })
          await new Promise(resolve => setImmediate(resolve))
          assert.equal(delayedResolved, false)
          completeNative({ schedule: 2, code })
          await receiving
          assert.equal(await delayedCommit, 'delayed')
        } finally {
          completeNative({ schedule: 2, code })
          await receiving
        }
        assert.equal(sync.view.busy, false)
        assert.equal(sync.view.error, code === 0 ? '' : String(code))
        assert.equal(await BackupRestoreActivity.runDeviceSyncCommit(async () => 'committed'), 'committed')
        if (code === 0) assert.ok(sync.view.lastSuccess > 0)
        else assert.equal(sync.view.lastSuccess, previousSuccess)
        assert.equal(savedSuccess, sync.view.lastSuccess)
      }
    } finally {
      t.mock.timers.reset()
    }
    BackupRestoreActivity.beginRestore()
    BackupRestoreActivity.finishRestore()
  } finally {
    env.close()
  }
})

test('keyed migration retries atomically and a cleared domain never reloads retained legacy values', async () => {
  const env = fixture()
  try {
    const { openUserDataDatabase } = env.load('UserDataDatabase')
    const { PreferenceColumnRows } = env.load('PreferenceColumnRows')
    const database = await openUserDataDatabase({ filesDir: '/keyed' })
    const domain = new PreferenceColumnRows(database, 'work-settings', '')
    const legacy = new Map([['book-a', '"double_page"'], ['book-b', '"vertical_page"']])
    env.failNextCommit()
    assert.throws(() => domain.migrate(legacy), /interrupted write/)
    assert.equal(domain.isMigrated(), false)
    assert.equal(domain.entries(), undefined)
    domain.migrate(legacy)
    domain.put('book-a', '"single_page"')
    assert.equal(domain.get('book-a'), '"single_page"')
    assert.equal(domain.get('book-b'), '"vertical_page"')
    domain.replace(new Map())
    const reopened = new PreferenceColumnRows(database, 'work-settings', '')
    reopened.migrate(legacy)
    assert.deepEqual(reopened.entries(), new Map())
    reopened.replace(undefined)
    assert.equal(reopened.entries(), undefined)
    assert.equal(reopened.isMigrated(), true)
  } finally {
    env.close()
  }
})

test('v26 reader scopes keep inheritance and explicit false after the image hold migration', async () => {
  const rdb = createRdbPort()
  const context = { filesDir: '/reader-hold-v26' }
  try {
    const before = await fixture(new Map(), new Map(), rdb).load('UserDataDatabase').openUserDataDatabase(context)
    for (const table of ['reader_preferences', 'book_reader_preferences']) {
      before.executeSync(`ALTER TABLE ${table} DROP COLUMN image_long_press_menu_enabled`)
    }
    before.executeSync('INSERT INTO reader_preferences (id, double_tap_zoom_enabled) VALUES (1, 0)')
    before.executeSync("INSERT INTO book_reader_preferences (comic_id, double_tap_zoom_enabled) VALUES ('a', 1)")
    before.version = 26
    const updated = fixture(new Map(), new Map(), rdb)
    const db = await updated.load('UserDataDatabase').openUserDataDatabase(context)
    assert.equal(db.version, 27)
    const { PreferenceColumnRows } = updated.load('PreferenceColumnRows')
    const global = new PreferenceColumnRows(db, 'koma_reader_preferences_v1', '')
    const books = new PreferenceColumnRows(db, 'koma_reader_preferences_v1', 'reader.bookOverrides.v1')
    const key = 'reader.imageLongPressMenuEnabled'
    assert.equal(global.get(key), undefined)
    assert.equal(global.get('reader.doubleTapZoomEnabled'), 'false')
    assert.deepEqual(JSON.parse(books.get('a')), { doubleTapZoomEnabled: true })
    global.put(key, 'false')
    books.put('a', JSON.stringify({ imageLongPressMenuEnabled: false }))
    assert.equal(global.get(key), 'false')
    assert.equal(JSON.parse(books.get('a')).imageLongPressMenuEnabled, false)
  } finally {
    rdb.close()
  }
})

test('v23 reader tables gain nullable local strip spacing without replacing existing page gaps', async () => {
  const rdb = createRdbPort()
  const context = { filesDir: '/strip-spacing-v23' }
  try {
    const before = await fixture(new Map(), new Map(), rdb).load('UserDataDatabase').openUserDataDatabase(context)
    for (const table of ['reader_preferences', 'book_reader_preferences']) {
      before.executeSync(`ALTER TABLE ${table} DROP COLUMN continuous_page_gap_mode`)
    }
    before.executeSync("INSERT INTO reader_preferences (id, page_gap_mode) VALUES (1, 'wide')")
    before.executeSync("INSERT INTO book_reader_preferences (comic_id, page_gap_mode) VALUES ('strip', 'compact')")
    before.version = 23
    const updated = fixture(new Map(), new Map(), rdb)
    const db = await updated.load('UserDataDatabase').openUserDataDatabase(context)
    assert.equal(db.version, 27)
    const { PreferenceColumnRows } = updated.load('PreferenceColumnRows')
    const name = 'koma_reader_preferences_v1'
    const global = new PreferenceColumnRows(db, name, '')
    const books = new PreferenceColumnRows(db, name, 'reader.bookOverrides.v1')
    const key = 'reader.continuousPageGapMode'
    assert.equal(global.get(key), undefined)
    assert.equal(global.get('reader.pageGapMode'), '"wide"')
    assert.deepEqual(JSON.parse(books.get('strip')), { pageGapMode: 'compact' })
    global.put(key, '"normal"')
    books.put('strip', JSON.stringify({ pageGapMode: 'compact', continuousPageGapMode: 'none' }))
    assert.equal(global.get(key), '"normal"')
    assert.equal(JSON.parse(books.get('strip')).continuousPageGapMode, 'none')
  } finally {
    rdb.close()
  }
})

test('a version 15 library upgrades paper and reader indicator settings without losing overrides', async () => {
  const rdb = createRdbPort()
  const context = { filesDir: '/paper-settings-v15' }
  const original = fixture(new Map(), new Map(), rdb)
  try {
    const database = await original.load('UserDataDatabase').openUserDataDatabase(context)
    for (const table of ['reader_preferences', 'book_reader_preferences']) {
      database.executeSync(`ALTER TABLE ${table} DROP COLUMN display_paper_texture`)
      database.executeSync(`ALTER TABLE ${table} DROP COLUMN display_paper_texture_strength`)
      for (const column of ['show_enhancement_indicator', 'show_reader_clock', 'show_reader_battery', 'image_scale_type', 'zoom_start']) {
        database.executeSync(`ALTER TABLE ${table} DROP COLUMN ${column}`)
      }
    }
    database.executeSync('INSERT INTO reader_preferences (id, display_brightness_enabled, display_brightness) VALUES (1, 1, 24)')
    database.executeSync("INSERT INTO book_reader_preferences (comic_id, display_grayscale) VALUES ('book-a', 1)")
    database.version = 15

    const updated = fixture(new Map(), new Map(), rdb)
    const upgraded = await updated.load('UserDataDatabase').openUserDataDatabase(context)
    const { PreferenceColumnRows } = updated.load('PreferenceColumnRows')
    const key = 'reader.displaySettings'
    const name = 'koma_reader_preferences_v1'
    const global = new PreferenceColumnRows(upgraded, name, '')
    const books = new PreferenceColumnRows(upgraded, name, 'reader.bookOverrides.v1')
    const display = JSON.parse(JSON.parse(global.get(key)))
    assert.equal(display.brightness, 24)
    assert.equal(display.paperTexture, 'off')
    const book = JSON.parse(books.get('book-a'))
    assert.deepEqual(book, { grayscale: true })

    global.put(key, JSON.stringify(JSON.stringify({ ...display, paperTexture: 'bamboo' })))
    books.put('book-a', JSON.stringify({ ...book, paperTexture: 'aged', paperTextureStrength: 0 }))
    assert.equal(JSON.parse(JSON.parse(global.get(key))).paperTexture, 'bamboo')
    assert.deepEqual(JSON.parse(books.get('book-a')), { grayscale: true, paperTexture: 'aged', paperTextureStrength: 0 })

    assert.equal(global.get('reader.imageScaleType'), undefined)
    global.put('reader.imageScaleType', '6')
    assert.equal(global.get('reader.imageScaleType'), '6')
    books.put('book-a', JSON.stringify({ ...book, zoomStart: 3 }))
    assert.equal(JSON.parse(books.get('book-a')).zoomStart, 3)
    assert.equal(global.get('reader.showReaderClock'), undefined)
    global.put('reader.showReaderClock', 'true')
    const bookSettings = JSON.parse(books.get('book-a'))
    books.put('book-a', JSON.stringify({ ...bookSettings, showEnhancementIndicator: false, showReaderBattery: true }))
    assert.equal(global.get('reader.showReaderClock'), 'true')
    assert.deepEqual(JSON.parse(books.get('book-a')), { ...bookSettings, showEnhancementIndicator: false, showReaderBattery: true })
    assert.equal(books.get('book-b'), undefined)
  } finally {
    rdb.close()
  }
})

test('tracker work retains retry details across migration and a rejected progress update', async () => {
  const saved = { providerId: 'anilist', comicId: 'a', chapterId: 'c1', chapterIds: ['c1'],
    pageIndex: 3, totalPages: 8, progressRatio: 0.5, completed: false, providerProgress: 1,
    attempts: 2, firstQueuedAt: 100, updatedAt: 120, lastReason: 'provider_failed', trigger: 'manual' }
  const context = { filesDir: '/tracker' }
  const env = fixture(new Map([['koma_tracker_pending_sync_v1', { 'tracker.pendingProgressQueue': JSON.stringify([saved]) }]]))
  try {
    const { TrackerPendingSyncStore } = env.load('TrackerPendingSyncStore')
    const queue = new TrackerPendingSyncStore(context)
    assert.deepEqual(plain(await queue.loadPendingProgress()), [saved])
    const next = { comicId: 'a', chapterId: 'c1', pageIndex: 4, totalPages: 8, progressRatio: 0.625, completed: false }
    const chapters = Array.from({ length: 601 }, (_, i) => 'c' + i).concat(' c1 ')
    const mixed = chapters.concat(['c1', '', ' ', ' c1 '])
    env.failNextCommit()
    await assert.rejects(queue.enqueueFailedProgress('anilist', next, mixed, 1, 'provider_failed', 130), /interrupted write/)
    assert.deepEqual(plain(await queue.loadPendingProgress()), [saved])
    const written = await queue.enqueueFailedProgress('anilist', next, mixed, 1, 'provider_failed', 130)
    assert.deepEqual(plain((await queue.loadPendingProgress())[0].chapterIds), chapters)
    assert.equal(written.attempts, 3)
    assert.equal(written.firstQueuedAt, 100)
    assert.equal(await queue.removeProgress('anilist', 'a', 'c1'), 1)
    assert.deepEqual(await new TrackerPendingSyncStore(context).loadPendingProgress(), [])
  } finally {
    env.close()
  }
})

test('library import rolls back and retries with all chapter and category relationships intact', async () => {
  const env = fixture()
  try {
    const { openUserDataDatabase } = env.load('UserDataDatabase')
    const { LibraryRdbStorage } = env.load('LibraryRdbStorage')
    const library = new LibraryRdbStorage(await openUserDataDatabase({ filesDir: '/library' }))
    const chapter = (comicId, id) => ({ comicId, id, pages: [] })
    const original = { schemaVersion: 1, customCategories: [
      { id: 'hidden', name: 'Private', sortOrder: 0, createdAt: 1, updatedAt: 2, isPrivate: true },
    ], comics: [{ id: 'a', categoryIds: ['hidden'], chapters: [chapter('a', 'a-1'), chapter('a', 'a-2')] },
      { id: 'b', chapters: [chapter('b', 'b-1')] }], smartCategories: [],
    syncShelfMoves: [{ space: 'original', source: 'source', work: 'old-work' }] }
    env.failNextCommit()
    await assert.rejects(library.migrate(original), /interrupted write/)
    assert.equal(await library.migrated(), false)
    assert.equal(library.read(), undefined)
    await library.migrate(original)
    assert.deepEqual(plain(library.read()), original)
    const edited = { id: 'a', categoryIds: [], chapters: [{ ...chapter('a', 'a-1'), title: 'edited' }] }
    library.saveExistingWorks([edited])
    const changed = library.read()
    assert.deepEqual(plain(changed.comics[0]), edited)
    assert.deepEqual(plain(changed.comics[1]), original.comics[1])
    assert.deepEqual(plain(changed.customCategories), original.customCategories)
    const memberships = [{ comicId: 'a', categoryIds: ['hidden'], updatedAt: 5 }, { comicId: 'b', updatedAt: 6 }]
    env.failNextCommit()
    assert.throws(() => library.saveMemberships(memberships), /interrupted write/)
    assert.deepEqual(library.read(), changed)
    library.saveMemberships(memberships)
    const reassigned = plain(library.read())
    assert.deepEqual(reassigned.comics, [
      { ...edited, categoryIds: ['hidden'], updatedAt: 5 }, { ...original.comics[1], updatedAt: 6 },
    ])
    assert.deepEqual(reassigned.customCategories, original.customCategories)
    const inserted = { id: 'c', chapters: [chapter('c', 'c-1')] }
    const edits = { comicIds: ['a', 'b', 'c'], unchangedCatalogs: ['a'],
      before: { present: true, works: [{ ...reassigned.comics[0], chapters: [] }, reassigned.comics[1]], order: ['a', 'b'] },
      after: { present: true, works: [{ ...reassigned.comics[0], coverUri: 'https://example.com/cover.png', chapters: [] }, inserted],
        order: ['c', 'a'], categories: null } }
    edits.before.categories = reassigned.customCategories
    env.failNextCommit()
    assert.throws(() => library.saveSyncEdits(edits, edits.after), /interrupted write/)
    assert.deepEqual(plain(library.read()), reassigned)
    library.saveSyncEdits(edits, edits.after)
    assert.deepEqual(plain(library.read().comics), [inserted, { ...reassigned.comics[0], coverUri: 'https://example.com/cover.png' }])
    assert.equal(library.read().customCategories, undefined)
    library.saveSyncEdits(edits, edits.before)
    library.saveSyncEdits(edits, edits.before)
    assert.deepEqual(plain(library.read()), reassigned)
    library.save(undefined)
    assert.equal(library.read(), undefined)
    assert.equal(await library.migrated(), true)
  } finally {
    env.close()
  }
})

test('reading sync joins saved chapter metadata without loading unrelated shelf works or page contents', async () => {
  const env = fixture()
  try {
    const { openUserDataDatabase } = env.load('UserDataDatabase')
    const { LibraryRdbStorage } = env.load('LibraryRdbStorage')
    const { ReaderRdbStorage } = env.load('ReaderRdbStorage')
    const store = await openUserDataDatabase({ filesDir: '/reading-sync' })
    const library = new LibraryRdbStorage(store)
    const reader = new ReaderRdbStorage(store)
    const chapter = (id, title) => ({ comicId: 'saved', id, title,
      pages: [{ id: 'page-1', comicId: 'saved', chapterId: id }] })
    await library.migrate({ schemaVersion: 1, comics: [
      { id: 'saved', sourceRuntimeId: 'source', remoteResourceId: 'work', title: 'Saved work',
        coverUri: 'https://example.com/custom', customCoverUri: 'file://local-cover',
        chapters: [chapter('ten', '第10章'), chapter('sixty-six', '第66章'), chapter('sixty-six', '重复标题')] },
      { id: 'unread', sourceRuntimeId: 'source', remoteResourceId: 'unread', title: 'Unrelated work', chapters: [] },
    ] })
    const position = { comicId: 'saved', chapterId: 'sixty-six', pageIndex: 4, totalPages: 16,
      progressRatio: 0.25, completed: false, updatedAt: 100 }
    await reader.migrate({ progress: [position], sourceHistory: [],
      chapters: [{ comicId: 'saved', chapterId: 'sixty-six', position, isRead: false, updatedAt: 100 }],
      readingSessions: [{ comicId: 'saved', chapterId: 'sixty-six', startedAt: 1, endedAt: 100, pagesRead: 4 }] })
    assert.deepEqual(plain(library.readReadingMetadata()), [{
      comicId: 'saved', source: 'source', work: 'work', title: 'Saved work',
      chapterId: 'sixty-six', chapterTitle: '第66章',
    }])
    assert.equal(library.readReadingMetadata('saved', 'ten')[0].chapterTitle, '第10章')
    assert.equal(library.readReadingMetadata('unread')[0].work, 'unread')
    assert.deepEqual(plain(reader.readForSync().progress), [position])
    assert.equal(reader.readForSync().readingSessions, undefined)
    assert.equal(reader.read().readingSessions.length, 1)
  } finally {
    env.close()
  }
})

test('a cloud page update discards the receiver’s previous page anchor', async () => {
  const env = fixture()
  try {
    const { openUserDataDatabase } = env.load('UserDataDatabase')
    const { ReaderRdbStorage } = env.load('ReaderRdbStorage')
    const { readingProgressPageIndex } = env.load('ComicModels')
    const store = await openUserDataDatabase({ filesDir: '/cloud-page-anchor' })
    const reader = new ReaderRdbStorage(store)
    const position = { comicId: 'source:work', chapterId: 'chapter', pageId: 'old-image', pageIndex: 1,
      totalPages: 5, progressRatio: 0.4, completed: false, updatedAt: 100 }
    const chapter = { comicId: position.comicId, chapterId: position.chapterId, position,
      sourceIdentity: { source: 'source', work: 'work' }, isRead: false, bookmarked: true, updatedAt: 100 }
    const before = { progress: [position], chapters: [chapter], sourceHistory: [] }
    const scope = [{ comicId: position.comicId, chapterIds: [position.chapterId] }]
    await reader.migrate(before)

    for (const table of ['reader_current_positions', 'reader_chapter_states']) {
      store.executeSync('UPDATE ' + table + ' SET page_index = ?, saved_at = ? WHERE comic_id = ?', [3, 200, position.comicId])
    }
    const received = reader.applyCloudReading(scope, before)
    const pages = ['first', 'old-image', 'middle', 'new-image', 'last']
    assert.equal(readingProgressPageIndex(received.chapters[0].position, pages.length, pages), 3)
    const reopened = new ReaderRdbStorage(store).readSyncEdits(scope)
    assert.equal(reopened.progress[0].pageIndex, 3)
    assert.equal(reopened.progress[0].pageId, undefined)
    assert.equal(reopened.chapters[0].position.pageId, undefined)
    assert.equal(reopened.chapters[0].bookmarked, true)
  } finally {
    env.close()
  }
})

test('a page turn cannot replay committed or rolled-back chapter edits', async () => {
  const env = fixture()
  try {
    const db = await env.load('UserDataDatabase').openUserDataDatabase({ filesDir: '/chapter-edit-replay' })
    const { ReaderRdbStorage } = env.load('ReaderRdbStorage')
    const { PersistentReaderSessionStore } = env.load('ReaderSessionStore')
    const reader = new ReaderRdbStorage(db)
    const chapters = ['one', 'two'].map(chapterId => ({ comicId: 'book', chapterId, isRead: false, updatedAt: 1 }))
    await reader.migrate({ chapters, progress: [], sourceHistory: [] })
    const saved = []
    const session = new PersistentReaderSessionStore({
      activityDatabase: () => reader,
      supportsPageTurnWrites: () => true,
      saveSnapshot(snapshot, turns) {
        saved.push(turns.map(turn => turn.chapterId))
        reader.save(snapshot, turns)
      },
    })
    const write = reader.saveActivityEdits.bind(reader)
    const turn = pageIndex => {
      session.saveProgress({ comicId: 'other', chapterId: 'new', pageIndex, totalPages: 5,
        progressRatio: (pageIndex + 1) / 5, completed: false, updatedAt: 10 + pageIndex })
      assert.equal(session.flush(), true)
    }
    const edits = chapters.map(row => ({ ...row, isRead: true }))
    reader.saveActivityEdits = () => { throw Error('storage failure') }
    assert.deepEqual(session.commitChapterReadStates(edits), { committed: false, changedCount: 0 })
    reader.saveActivityEdits = write
    turn(1)
    assert.deepEqual(reader.readChapters('book').map(row => row.isRead), [false, false])
    assert.deepEqual(session.commitChapterReadStates(edits), { committed: true, changedCount: 2 })
    turn(2)
    assert.deepEqual(reader.readChapters('book').map(row => row.isRead), [true, true])
    assert.deepEqual(saved, [['new'], ['new']])
  } finally {
    env.close()
  }
})

test('a confirmed chapter batch publishes once after commit without replacing a newer page turn', async () => {
  let reportWrite, release
  const writing = new Promise(resolve => { reportWrite = resolve })
  const held = new Promise(resolve => { release = resolve })
  const env = fixture(new Map(), new Map([['@kit.ArkTS', { taskpool: {
    async execute(worker, ...args) {
      const payload = structuredClone(args)
      // Hold the actual transaction after preparation. The cold outbox lookup
      // is a separate read, before the draft has been validated for writing.
      if (worker.name === 'queryReaderOutbox') return worker(...payload)
      reportWrite()
      await held
      return worker(...payload)
    },
  } }]]))
  try {
    const context = { filesDir: '/chapter-batch' }
    const db = await env.load('UserDataDatabase').openUserDataDatabase(context)
    const { ReaderRdbStorage } = env.load('ReaderRdbStorage')
    const { PersistentReaderSessionStore, AppFilesReaderSessionPersistenceAdapter,
      prepareLiveReaderStorage } = env.load('ReaderSessionStore')
    const reader = new ReaderRdbStorage(db)
    const chapters = Array.from({ length: 200 }, (_, i) =>
      ({ comicId: 'book', chapterId: 'c' + i, isRead: false, bookmarked: i === 0, updatedAt: 1 }))
    await reader.migrate({ chapters, progress: [], sourceHistory: [] })
    await prepareLiveReaderStorage(context, false)
    const session = new PersistentReaderSessionStore(new AppFilesReaderSessionPersistenceAdapter(context.filesDir))
    const edits = chapters.map(row => ({ comicId: row.comicId, chapterId: row.chapterId, isRead: true }))
    const commit = session.commitSelectedRead(edits, () => true)
    await Promise.race([writing, commit])
    assert.equal(session.isChapterRead('book', 'c0'), false)
    session.saveProgress({ comicId: 'book', chapterId: 'c0', pageIndex: 2, totalPages: 5,
      progressRatio: 0.6, completed: false, updatedAt: 50 })
    const pending = session.flushAsync()
    release()
    assert.deepEqual(await commit, { committed: true, changedCount: 200 })
    assert.equal(await pending, true)
    session.reload()
    assert.equal(session.isChapterBookmarked('book', 'c0'), true)
    assert.equal(session.getProgress('book').pageIndex, 2)
    assert.equal(session.getProgress('book').completed, true)
    assert.equal(session.listChapterStates('book').filter(row => row.isRead).length, 200)
    env.failNextCommit()
    const rejected = await session.commitSelectedRead(edits.map(row => ({ ...row, comicId: 'second' })), () => true)
    assert.deepEqual(rejected, { committed: false, changedCount: 0 })
    assert.equal(session.isChapterRead('second', 'c0'), false)
    assert.deepEqual(reader.readChapters('second'), [])
  } finally {
    release()
    env.close()
  }
})

test('a large reading draft still detects changes to child rows, queue order and the requested chapter', async () => {
  const env = fixture()
  try {
    const context = { filesDir: '/reading-check' }
    const db = await env.load('UserDataDatabase').openUserDataDatabase(context)
    const { ReaderRdbStorage } = env.load('ReaderRdbStorage')
    const reader = new ReaderRdbStorage(db)
    const sessions = env.load('ReaderSessionStore')
    const observed = [{ replica: 'peer', sequence: 7 }]
    const scope = [{ comicId: 's:book', chapterIds: ['c'] }]
    // Exercise the range scan and an isolated final block at the rowid limit.
    const syncActions = Array.from({ length: 3072 }, (_, i) => ({
      space: i % 2 ? 'a' : 'b', id: 'id' + (i >> 1), source: 's', work: 'book', chapterId: 'c',
      edits: [{ key: 'key', kind: 'set', value: 'val\u0000"' + i, observed }],
    }))
    await reader.migrate({
      progress: [], sourceHistory: [], syncActions,
      chapters: [{ comicId: 's:book', chapterId: 'c', isRead: false, updatedAt: 13 }],
      syncPositions: [{ space: 'a', id: 'p', source: 's', work: 'book', comicId: 's:book', chapterId: 'c',
        page: 1, total: 3, complete: false, date: 5, positionSeen: observed, observedActions: ['id0'] }],
    })
    db.executeSync("UPDATE reader_outbox_action_versions SET rowid = 9223372036854775807 " +
      "WHERE space = 'a' AND capture_id = 'id1535'")
    await sessions.prepareLiveReaderStorage(context, false)
    const draft = await sessions.prepareLiveReadingEdits(context, scope, () => {})
    assert.equal(draft.current(), true)
    for (const change of [
      'UPDATE reader_outbox_positions SET page_index = 2',
      'UPDATE reader_outbox_position_versions SET sequence = 8',
      "DELETE FROM reader_outbox_position_observed_actions WHERE action_id = 'id0'",
      "UPDATE reader_outbox_actions SET list_order = -1 WHERE space = 'a' AND capture_id = 'id79'",
      "UPDATE reader_outbox_action_edits SET edit_value = 'val' || char(0) || 'changed' WHERE space = 'a' AND capture_id = 'id79'",
      "UPDATE reader_outbox_action_versions SET sequence = 8 WHERE space = 'b' AND capture_id = 'id0'",
      "DELETE FROM reader_outbox_action_versions WHERE rowid = 9223372036854775807",
      "UPDATE reader_chapter_states_local SET is_read = 1 WHERE chapter_id = 'c'",
    ]) {
      db.beginTransaction()
      try {
        db.executeSync(change)
        assert.equal(draft.current(), false, change)
      } finally {
        db.rollBack()
      }
    }
    // Moving a row without changing its logical order isn't a reading conflict.
    db.executeSync('UPDATE reader_outbox_positions SET rowid = 100')
    assert.equal(draft.current(), true)
    db.executeSync('UPDATE reader_outbox_action_edits SET edit_value = ? WHERE capture_id = ?', ['x'.repeat(20000), 'id0'])
    const large = await sessions.prepareLiveReadingEdits(context, scope, () => {})
    assert.equal(large.current(), true)
    db.executeSync("UPDATE reader_outbox_action_edits SET edit_value = edit_value || '!' WHERE capture_id = 'id0'")
    assert.equal(large.current(), false)

    const comicId = 's:book'
    const chapters = Array.from({ length: 201 }, (_, i) => ({
      comicId, chapterId: 'p' + i, isRead: false, updatedAt: i + 10,
      sourceIdentity: { source: 's', work: 'book' },
      position: { comicId, chapterId: 'p' + i, pageIndex: 1, totalPages: 2, progressRatio: 0.5,
        completed: false, updatedAt: 7 },
    }))
    reader.saveActivityEdits({ progress: [], sourceHistory: [], chapters })
    const selected = [{ comicId, chapterIds: [...chapters.map(row => row.chapterId), 'absent'] }]
    const pages = await sessions.prepareLiveReadingEdits(context, selected, () => {})
    db.executeSync("UPDATE reader_chapter_states_local SET is_read = 1 WHERE chapter_id = 'c'")
    assert.equal(pages.current(), true, 'unselected chapter')
    // A neighboring double can have the same brief decimal rendering. Check
    // the last batch and both removal and insertion after the draft was read.
    for (const change of [
      "UPDATE reader_chapter_states SET progress_ratio = 0.5000000000000001 WHERE chapter_id = 'p200'",
      "DELETE FROM reader_chapter_states WHERE chapter_id = 'p200'",
      "UPDATE reader_chapter_states_local SET chapter_id = 'absent' WHERE chapter_id = 'c'",
    ]) {
      db.beginTransaction()
      try {
        db.executeSync(change)
        assert.equal(pages.current(), false, change)
      } finally {
        db.rollBack()
      }
    }
    // Restoring an older journal may drop a whole run of new chapters.
    // Keep the local chapter outside that run, including across a retry.
    const localAfterEdit = plain(reader.readSyncEdits(scope).chapters)
    const onlyLocal = { ...pages.before, chapters: [] }
    env.failNextCommit()
    assert.throws(() => reader.writeSyncEdits(selected, onlyLocal), /interrupted write/)
    assert.equal(pages.current(), true)
    reader.writeSyncEdits(selected, onlyLocal)
    assert.deepEqual(plain(reader.readSyncEdits(selected).chapters), [])
    assert.deepEqual(plain(reader.readSyncEdits(scope).chapters), localAfterEdit)
    reader.writeSyncEdits(selected, pages.before)
    assert.equal(pages.current(), true)

    const full = Array.from({ length: 801 }, (_, i) => ({
      comicId: 's:dense', chapterId: 'd' + i, isRead: true, updatedAt: i + 1,
      sourceIdentity: { source: 's', work: 'dense' },
    }))
    reader.saveActivityEdits({ progress: [], sourceHistory: [], chapters: full })
    const all = [{ comicId: 's:dense', chapterIds: full.map(row => row.chapterId) }]
    const entire = await sessions.prepareLiveReadingEdits(context, all, () => {})
    assert.equal(entire.current(), true)
    // A new neighbor is outside this receipt. It must neither block the
    // commit nor hide a changed target behind the full-work query's limit.
    reader.saveActivityEdits({ progress: [], sourceHistory: [], chapters: [{ ...full[0], chapterId: 'a' }] })
    assert.equal(entire.current(), true)
    db.executeSync("UPDATE reader_chapter_states SET is_read = 0 WHERE comic_id = 's:dense' AND chapter_id = 'd99'")
    assert.equal(entire.current(), false)

    // A journal replay across batch boundaries must clear a stale anchor
    // and a local duplicate without deleting the neighboring local chapter.
    db.executeSync("UPDATE reader_chapter_states SET has_position = 1, page_index = 15 WHERE comic_id = 's:dense' AND chapter_id = 'd199'")
    db.executeSync("INSERT INTO reader_chapter_states_local (comic_id, chapter_id, has_position) VALUES ('s:dense', 'd200', 0), ('s:dense', 'keep', 0)")
    const marks = full.map((row, i) => ({ ...row, isRead: i % 3 === 0, bookmarked: i % 7 === 0 }))
    reader.writeSyncEdits(all, { ...entire.before, chapters: marks })
    assert.deepEqual(plain(reader.readSyncEdits(all).chapters), marks)
    const local = db.querySqlSync("SELECT chapter_id FROM reader_chapter_states_local WHERE comic_id = 's:dense'")
    try {
      assert.equal(local.rowCount, 1)
      assert.equal(local.goToNextRow(), true)
      assert.equal(local.getString(0), 'keep')
    } finally {
      local.close()
    }

    // The two spaces reuse IDs. A partial receipt must keep the other
    // space's children and leave a dense queue for the next page turn.
    for (const legacy of [false, true]) {
      if (legacy) db.executeSync('UPDATE reader_outbox_actions SET list_order = list_order + 7')
      const before = reader.readSyncEdits([])
      const kept = before.syncActions.filter((_, i) => i % 4 !== 0)
      const after = { ...before, syncPositions: [], syncActions: kept }
      if (!legacy) {
        env.failNextCommit()
        assert.throws(() => reader.writeSyncEdits([], after, before), /interrupted write/)
        assert.deepEqual(reader.readSyncEdits([]), before)
      }
      reader.writeSyncEdits([], after, before)
      assert.deepEqual(reader.readSyncEdits([]), after)
      assert.equal(reader.planActionEdits(undefined, () => false)?.retained, kept.length)
    }
  } finally {
    env.close()
  }
})

test('mixed history receipts reuse the last deleted slot before inserting two shared works', async () => {
  const env = fixture()
  try {
    const db = await env.load('UserDataDatabase').openUserDataDatabase({ filesDir: '/mixed-history' })
    const reader = new (env.load('ReaderRdbStorage').ReaderRdbStorage)(db)
    const changes = ids => ({
      progress: ids.map(comicId => ({ comicId, chapterId: 'one', pageIndex: 2, totalPages: 5,
        progressRatio: 0.6, completed: false, updatedAt: 17 })),
      sourceHistory: ids.map(comicId => ({ comicId, sourceId: 's', mangaId: comicId.slice(2),
        title: comicId, chapterId: 'one' })),
      chapters: [],
    })
    const scope = ids => ids.map(comicId => ({ comicId, chapterIds: [] }))
    const original = ['s:a', 's:gone', 'x:1', 'x:2']
    reader.writeSyncEdits(scope(original), changes(original))
    const selected = scope(['s:gone', 's:b', 's:empty', 's:c'])
    const next = changes(['s:b', 's:c'])
    reader.writeSyncEdits(selected, next)
    const saved = reader.read()
    // The two x: works stay local. Inserting before deleting s:gone would move s:b behind x:2.
    const expected = ['s:a', 'x:1', 's:b', 'x:2', 's:c']
    assert.deepEqual(saved.progress.map(row => row.comicId), expected)
    assert.deepEqual(saved.sourceHistory.map(row => row.comicId), expected)
  } finally {
    env.close()
  }
})

test('page turns atomically update the current and chapter positions with the corresponding pending operations', async () => {
  const env = fixture()
  try {
    const { openUserDataDatabase } = env.load('UserDataDatabase')
    const { ReaderRdbStorage } = env.load('ReaderRdbStorage')
    const reader = new ReaderRdbStorage(await openUserDataDatabase({ filesDir: '/reader' }))
    const oldPosition = { comicId: 'a', chapterId: 'a-1', pageIndex: 3, totalPages: 10,
      progressRatio: 0.3, completed: false, updatedAt: 100 }
    const oldChapter = { comicId: 'a', chapterId: 'a-1', position: oldPosition, isRead: false, bookmarked: true, updatedAt: 100 }
    const action = { id: 'prior', space: 'space', source: 'source', work: 'a', chapterId: 'a-1',
      edits: [{ key: 'bookmark', kind: 'set', value: 'true', observed: [{ replica: 'other', sequence: 2 }] }] }
    const initial = { progress: [oldPosition],
      sourceHistory: [{ comicId: 'a', sourceId: 'source', mangaId: 'a', title: 'Book', chapterId: 'a-1' }],
      remoteHistory: [],
      chapters: [oldChapter],
      readingSessions: [{ comicId: 'a', chapterId: 'a-1', startedAt: 1, endedAt: 100, pagesRead: 3 }],
      syncActions: [action] }
    await reader.migrate(initial)
    assert.equal(await reader.migrated(), true)
    const position = { ...oldPosition, chapterId: 'a-2', pageIndex: 8, progressRatio: 0.8, updatedAt: 200 }
    const turn = { comicId: 'a', chapterId: 'a-2', position, isRead: false, updatedAt: 200 }
    const pending = [{ id: 'position', space: 'space', source: 'source', work: 'a', comicId: 'a', chapterId: 'a-2',
      page: 8, total: 10, date: 200, complete: false, observedActions: ['prior'],
      positionSeen: [{ replica: 'other', sequence: 2 }], recentSeen: [], recentCleared: [], readSeen: [] }]
    const sourceHistory = [{ ...initial.sourceHistory[0], chapterId: 'a-2', chapterTitle: 'New chapter' }]
    const delta = { progress: [position], sourceHistory, chapters: [turn], syncPositions: pending, syncActions: initial.syncActions }
    env.failNextCommit()
    assert.throws(() => reader.save(delta, [turn]), /interrupted write/)
    assert.deepEqual(plain(reader.read()), initial)
    reader.save(delta, [turn])
    const afterTurn = { ...initial, progress: [position], sourceHistory, chapters: [oldChapter, turn], syncPositions: pending }
    assert.deepEqual(plain(reader.read()), afterTurn)
    // A queued turn in a different chapter persists its own position only.
    const oldChapterTurn = { ...oldChapter, position: { ...oldPosition, pageIndex: 4, updatedAt: 150 }, updatedAt: 150 }
    reader.save({ progress: [], sourceHistory: [], chapters: [oldChapterTurn], syncPositions: pending,
      syncActions: initial.syncActions }, [oldChapterTurn])
    assert.deepEqual(plain(reader.read()).progress, [position])
    assert.deepEqual(plain(reader.read()).chapters, [oldChapterTurn, turn])
    reader.save({ progress: [], sourceHistory: [], chapters: [oldChapter], syncPositions: pending,
      syncActions: initial.syncActions }, [oldChapter])
    // A recovery journal compares in request order, including repeated keys
    // and gaps, even when the database stores the chapters in reverse order.
    const ordered = reader.readSyncEdits([{ comicId: 'a', chapterIds: ['a-2', 'missing', 'a-1', 'a-2'] },
      { comicId: 'absent', chapterIds: ['a-2'] }, { comicId: 'a', chapterIds: [] }])
    assert.deepEqual(plain(ordered.chapters), [turn, oldChapter, turn])
    assert.deepEqual(plain(ordered.progress), [position, position])
    assert.deepEqual(plain(ordered.sourceHistory), sourceHistory.concat(sourceHistory))
    const scope = [{ comicId: 'a', chapterIds: ['a-2'] }]
    const before = reader.readSyncEdits(scope)
    assert.deepEqual(plain(before.chapters), [turn])
    const received = { ...before, chapters: [{ ...turn, bookmarked: true }], syncPositions: [] }
    env.failNextCommit()
    assert.throws(() => reader.writeSyncEdits(scope, received), /interrupted write/)
    assert.deepEqual(plain(reader.read()), afterTurn)
    reader.writeSyncEdits(scope, received)
    assert.deepEqual(plain(reader.read()), plain({
      ...afterTurn, chapters: [oldChapter, { ...turn, bookmarked: true }], syncPositions: undefined,
    }))
    reader.writeSyncEdits(scope, before)
    assert.deepEqual(plain(reader.read()), afterTurn)

    const repeated = { ...initial.readingSessions[0], pagesRead: 1 }
    const sessionOnly = { progress: [], chapters: [], sourceHistory: [], readingSessions: [repeated],
      syncPositions: pending, syncActions: initial.syncActions }
    env.failNextCommit()
    assert.throws(() => reader.save(sessionOnly, []), /interrupted write/)
    assert.deepEqual(plain(reader.read()), afterTurn)
    reader.save(sessionOnly, [])
    assert.deepEqual(plain(reader.read()), { ...afterTurn, readingSessions: [...initial.readingSessions, repeated] })

    // A page turn can stage before sync reads the deferred actions and publish
    // afterwards. It owns only the positions, not the newly loaded action list.
    const { PersistentReaderSessionStore, AppFilesReaderSessionPersistenceAdapter,
      prepareLiveReaderStorage } = env.load('ReaderSessionStore')
    await prepareLiveReaderStorage({ filesDir: '/reader' }, false)
    const adapter = new AppFilesReaderSessionPersistenceAdapter('/reader')
    const session = new PersistentReaderSessionStore(adapter)
    const stage = adapter.saveSnapshotAsync.bind(adapter)
    adapter.saveSnapshotAsync = async (...args) => {
      const token = await stage(...args)
      await session.prepareDeviceSyncOutbox(() => {})
      return token
    }
    session.saveProgress({ ...position, pageIndex: 9, updatedAt: 300 })
    assert.equal(await session.flushAsync(), true)
    assert.deepEqual(session.pendingDeviceSyncActions(), [action])
    assert.deepEqual(reader.readOutbox().syncActions, [action])
    assert.equal(reader.read().progress[0].pageIndex, 9)
  } finally {
    env.close()
  }
})

test('a cold turn keeps unrelated pending positions and their children across rollback and deferred loading', async () => {
  const env = fixture()
  try {
    const context = { filesDir: '/turn-outbox' }
    const db = await env.load('UserDataDatabase').openUserDataDatabase(context)
    const reader = new (env.load('ReaderRdbStorage').ReaderRdbStorage)(db)
    const positions = Array.from({ length: 40 }, (_, i) => ({
      space: i % 2 ? 'b' : 'a', id: 'p' + (i >> 1), source: 's', work: 'w', comicId: 'book', chapterId: 'c' + (i >> 1),
      page: 1, total: 10, date: i + 10, complete: false, observedActions: ['prior', 'prior'],
      positionSeen: [{ replica: 'r', sequence: i + 1 }], recentSeen: [], recentCleared: [], readSeen: [],
    }))
    await reader.migrate({ progress: [], sourceHistory: [], chapters: [], syncPositions: positions })
    const api = env.load('ReaderSessionStore')
    await api.prepareLiveReaderStorage(context, false)
    const adapter = new api.AppFilesReaderSessionPersistenceAdapter(context.filesDir)
    const session = new api.PersistentReaderSessionStore(adapter)
    const next = { ...positions[8], id: 'new', page: 4, date: 200, observedActions: ['prior'] }
    env.load('../deviceSync/DeviceSyncSignals').connectDeviceSyncReadingCapture(() => [next],
      row => row.space === 'b' && row.id === 'p14', () => [], () => false)
    session.saveProgress({ comicId: 'book', chapterId: 'c4', pageIndex: 4, totalPages: 10,
      progressRatio: 0.5, completed: false, updatedAt: 200 })
    env.failNextCommit()
    assert.equal(session.flush(), false)
    assert.deepEqual(plain(reader.readPendingPositions()), positions)
    const stage = adapter.saveSnapshotAsync.bind(adapter)
    adapter.saveSnapshotAsync = async (...args) => {
      const token = await stage(...args)
      await session.prepareDeviceSyncOutbox(() => {})
      return token
    }
    assert.equal(await session.flushAsync(), true)
    const expected = positions.filter((_, i) => i !== 8 && i !== 29).concat(next)
    assert.deepEqual(plain(session.pendingDeviceSyncPositions()), expected)
    assert.deepEqual(plain(reader.readPendingPositions()), expected)
    // A receipt id is only a candidate. Its chapter may have changed, and
    // another space can still own the same id. Never replay unrelated rows.
    const checked = []
    const changes = reader.planPositionEdits([{ ...next, id: 'later' }], row => {
      checked.push(row.id)
      return row.chapterId === 'c6' && row.space === 'a'
    }, [{ space: 'a', id: 'p6' }, { space: 'a', id: 'p7' }])
    assert.deepEqual(checked, ['p6', 'p7', 'new'])
    assert.equal(changes.retained, expected.length - 2)
    assert.deepEqual(changes.removed.map(row => row.order), [11, expected.length - 1])
    assert.equal(reader.planPositionEdits([{ ...next, id: 'p3' }], () => false, []), undefined)
    db.executeSync('UPDATE reader_outbox_positions SET list_order = list_order + 1')
    assert.equal(reader.planPositionEdits([{ ...next, id: 'later' }], () => false, []), undefined)
  } finally {
    env.close()
  }
})

test('chapter actions and one history deletion preserve other works and the sync outbox', async () => {
  const env = fixture()
  try {
    const { openUserDataDatabase } = env.load('UserDataDatabase')
    const { ReaderRdbStorage } = env.load('ReaderRdbStorage')
    const database = await openUserDataDatabase({ filesDir: '/reading-user-actions' })
    const reader = new ReaderRdbStorage(database)
    const target = 'com.rumanhua.koma:/a/'
    const other = 'com.rumanhua.koma:/b/'
    const position = comicId => ({ comicId, chapterId: 'one', pageIndex: 3, totalPages: 10,
      progressRatio: 0.4, completed: false, updatedAt: 100 })
    const source = comicId => ({ comicId, sourceId: 'com.rumanhua.koma', mangaId: comicId.split(':')[1], chapterId: 'one' })
    await reader.migrate({ progress: [position(target), position(other)], sourceHistory: [source(target), source(other)],
      chapters: [{ comicId: other, chapterId: 'one', bookmarked: true, isRead: false, updatedAt: 100 }] })
    const action = { id: 'mark', space: 'space', source: 'com.rumanhua.koma', work: '/a/', chapterId: 'two',
      edits: [{ key: 'bookmark', kind: 'set', value: 'true', observed: [{ replica: 'other', sequence: 2 }] }] }
    const chapter = { comicId: target, chapterId: 'two', bookmarked: true, isRead: true, updatedAt: 200 }
    const edits = { progress: [], sourceHistory: [source(target)], chapters: [chapter], syncActions: [action] }
    const before = plain(reader.read())
    env.failNextCommit()
    assert.throws(() => reader.saveActivityEdits(edits), /interrupted write/)
    assert.deepEqual(plain(reader.read()), before)
    reader.saveActivityEdits(edits)
    const remove = { progress: [], sourceHistory: [], chapters: [], syncActions: [action] }
    const afterChapter = plain(reader.read())
    assert.deepEqual(afterChapter.chapters.find(row => row.comicId === target), chapter)
    env.failNextCommit()
    assert.throws(() => reader.saveActivityEdits(remove, [target]), /interrupted write/)
    assert.deepEqual(plain(reader.read()), afterChapter)
    reader.saveActivityEdits(remove, [target])
    const after = plain(reader.read())
    assert.deepEqual(after.progress, [position(other)])
    assert.deepEqual(after.sourceHistory, [source(other)])
    assert.deepEqual(after.chapters, afterChapter.chapters)
    assert.deepEqual(after.syncActions, [action])
  } finally {
    env.close()
  }
})

test('clearing public history requires complete chapter reads and preserves independent positions', async () => {
  const env = fixture(new Map(), new Map([
    ['../sourceRuntime/SourceRuntimeAppRegistry', {}], ['./ChapterListPreferencesStore', {}],
  ]))
  try {
    const db = await env.load('UserDataDatabase').openUserDataDatabase({ filesDir: '/clear-history' })
    const { ReaderRdbStorage } = env.load('ReaderRdbStorage')
    const { PersistentReaderSessionStore } = env.load('ReaderSessionStore')
    const history = Array.from({ length: 202 }, (_, i) => ({ comicId: 'test.koma:/' + i, sourceId: 'test.koma',
      mangaId: '/' + i, title: 'Book ' + i, chapterId: 'c' }))
    const target = history[200].comicId
    const retained = history[201].comicId
    const position = { comicId: target, chapterId: 'c', pageIndex: 1, totalPages: 3,
      progressRatio: 0.5, completed: false, updatedAt: 12 }
    const duration = { comicId: 'time', chapterId: 'one', startedAt: 1, endedAt: 100, pagesRead: 1 }
    let interrupt = false
    const reader = new ReaderRdbStorage({ ...db, querySqlSync(sql, args) {
      const rows = db.querySqlSync(sql, args)
      if (interrupt && sql.includes('reader_chapter_states_all') && args?.includes(target)) {
        interrupt = false
        return { ...rows, goToNextRow: () => false }
      }
      return rows
    } })
    await reader.migrate({ progress: [], sourceHistory: history, readingSessions: [duration],
      chapters: [{ comicId: target, chapterId: 'c', isRead: false, bookmarked: true, position }] })
    const session = new PersistentReaderSessionStore({ activityDatabase: () => reader })
    const selected = history.slice(0, 201).map(entry => entry.comicId).concat(duration.comicId)
    const before = reader.read()
    interrupt = true
    assert.equal(session.removeHistoryEntries(selected, true), false)
    assert.deepEqual(reader.read(), before)
    assert.equal(session.getSourceHistory(target).mangaId, '/200')
    assert.equal(session.removeHistoryEntries(selected, true), true)
    assert.deepEqual(reader.allHistoryComicIds(), [retained])
    assert.deepEqual(plain(reader.read().readingSessions), [duration], 'time alone is no longer a history entry')
    const saved = reader.read().chapters[0]
    assert.deepEqual(saved.sourceIdentity, { source: 'test.koma', work: '/200' })
    assert.deepEqual(plain(saved.position), position)
    assert.equal(saved.bookmarked, true)
  } finally {
    env.close()
  }
})

test('dismiss, resume and explicitly erase keep independent work, chapter and session state atomic', async () => {
  const env = fixture(new Map(), new Map([
    ['../sourceRuntime/SourceRuntimeAppRegistry', {}], ['./ChapterListPreferencesStore', {}],
  ]))
  try {
    const db = await env.load('UserDataDatabase').openUserDataDatabase({ filesDir: '/history-and-progress' })
    const { ReaderRdbStorage } = env.load('ReaderRdbStorage')
    const { PersistentReaderSessionStore } = env.load('ReaderSessionStore')
    const reader = new ReaderRdbStorage(db)
    const cold = () => new PersistentReaderSessionStore({
      activityDatabase: () => reader, supportsPageTurnWrites: () => true,
      saveSnapshot: (...args) => reader.save(...args),
    })
    const current = { comicId: 'a', chapterId: 'second', pageId: 'id51', pageIndex: 50, totalPages: 103,
      progressRatio: 51 / 103, completed: false, updatedAt: 80 }
    const previous = { ...current, chapterId: 'first', updatedAt: 51 }
    const unrelated = { ...current, comicId: 'b', updatedAt: 200 }
    const time = { comicId: 'a', chapterId: 'second', startedAt: 1, endedAt: 100, pagesRead: 4 }
    const otherTime = { ...time, comicId: 'b' }
    const legacy = { ...current, comicId: 'old' }
    await reader.migrate({ progress: [current, unrelated, legacy], sourceHistory: [], readingSessions: [time, otherTime],
      chapters: [
        { comicId: 'a', chapterId: 'first', isRead: true, updatedAt: 101, position: previous, bookmarked: true },
        { comicId: 'a', chapterId: 'second', isRead: false, updatedAt: 80, position: current },
        { comicId: 'b', chapterId: 'second', isRead: true, updatedAt: 200, position: unrelated },
      ] })
    assert.equal(cold().removeHistoryEntries(['a','old']), true)
    const dismissed = cold()
    assert.deepEqual(dismissed.listProgress().map(p => p.comicId), ['b'])
    assert.deepEqual(plain(dismissed.lastChapterProgress('a')), current, 'bookmark edit must not choose the older chapter')
    assert.deepEqual(plain(dismissed.lastChapterProgress('old')), legacy, 'legacy work-only position survives dismissal')
    assert.equal(dismissed.isChapterRead('a','first'), true)
    assert.equal(dismissed.isChapterBookmarked('a','first'), true)
    assert.equal(dismissed.restorePageIndex({ comicId: 'a', chapterId: 'second', totalPages: 103 }), 50)
    assert.deepEqual(plain(dismissed.listReadingSessions()), [time, otherTime])
    assert.equal(cold().getProgress('a'), undefined, 'reading the button state must not republish a recent entry')
    dismissed.saveProgress({ ...current, pageIndex: 52 })
    assert.equal(dismissed.flush(), true)
    const reopened = cold()
    assert.equal(reopened.getProgress('a').pageIndex, 52)
    const before = reader.read()
    env.failNextCommit()
    assert.equal(reopened.removeHistoryEntries(['a'], false, 'erase'), false)
    assert.deepEqual(reader.read(), before)
    assert.equal(reopened.isChapterRead('a','first'), true)
    assert.equal(reopened.removeHistoryEntries(['a'], false, 'erase'), true)
    for (const state of [reopened, cold()]) {
      assert.equal(state.getProgress('a'), undefined)
      assert.equal(state.lastChapterProgress('a'), undefined)
      assert.equal(state.getChapterProgress('a','first'), undefined)
      assert.equal(state.isChapterBookmarked('a','first'), true)
      assert.equal(state.isChapterRead('a','first'), false)
      assert.deepEqual(plain(state.listReadingSessions()), [otherTime])
      assert.equal(state.isChapterRead('b','second'), true)
      assert.deepEqual(plain(state.getProgress('b')), unrelated)
    }
  } finally {
    env.close()
  }
})

test('a picked archive publishes only after its worker commits, and a stale replacement leaves the newer edit intact', async () => {
  let beforeWrite
  const env = fixture(new Map(), new Map([
    ['@kit.ArkTS', { taskpool: { async execute(worker, ...args) {
      const request = structuredClone(args)
      beforeWrite?.()
      return worker(...request)
    } } }],
    ['./PdfPageService', { parsePdfPageUri: () => undefined }],
    ['@kit.CoreFileKit', { fileIo: fs, hash: { hash: async file => path.basename(file) } }],
  ]))
  try {
    const context = { filesDir: '/local-archive' }
    const { LocalImportCommitService } = env.load('../import/LocalImportCommitService')
    const { ComicSourceKind } = env.load('ComicModels')
    const { LibraryStorePersistenceService } = env.load('LibraryPersistence')
    const library = new (env.load('LibraryStore').InMemoryLibraryStore)()
    const db = await env.load('UserDataDatabase').openUserDataDatabase(context)
    const shelf = new (env.load('LibraryRdbStorage').LibraryRdbStorage)(db)
    await shelf.migrate()
    const service = new LibraryStorePersistenceService(library, { databaseForEdits: () => shelf })
    const imports = new LocalImportCommitService(library, service)
    const book = (id, time) => {
      const sourcePath = 'file://picked.zip'
      const pages = Array.from({ length: 137 }, (_, index) => ({
        id: id + '-' + index, comicId: id, chapterId: id + '-chapter', index, fileName: index + '.png',
        uri: 'file:///' + id + '/' + index + '.png', sortKey: String(index),
      }))
      return { id, title: id, sortTitle: id, sourceKind: ComicSourceKind.LOCAL_ARCHIVE, sourcePath,
        localImportOrigin: { kind: 'archive', sourceUris: [sourcePath] }, preferredDirection: 'rtl',
        chapterCount: 1, pageCount: pages.length, createdAt: time, updatedAt: time,
        chapters: [{ id: id + '-chapter', comicId: id, title: 'chapter', sourcePath, pages, index: 0,
          sortKey: 'chapter', pageCount: pages.length, createdAt: time, updatedAt: time }] }
    }
    const revision = shelf.currentWriteRevision()
    env.failNextCommit()
    await assert.rejects(imports.commit(book('one', 1), context), /interrupted write/)
    assert.equal(shelf.readWork('one'), undefined)
    assert.equal(library.getComic('one'), undefined)
    assert.equal(shelf.currentWriteRevision(), revision)
    let first = true
    beforeWrite = () => {
      assert.equal(library.getComic('one'), undefined)
      first = false
    }
    await imports.commit(book('one', 1), context)
    assert.equal(first, false)
    assert.equal(shelf.currentWriteRevision(), revision + 1)
    assert.equal(shelf.readWork('one').chapters[0].pages.length, 137)
    beforeWrite = () => {
      const edited = { ...library.getComic('one'), title: 'Edited while queued', updatedAt: 3 }
      service.persistExistingWorks([edited], false)
      library.upsertComic(edited)
    }
    await assert.rejects(imports.commit(book('two', 2), context), /local_import_changed/)
    assert.equal(shelf.readWork('one').title, 'Edited while queued')
    assert.equal(library.getComic('one').chapters[0].pages[10].uri, 'file:///one/10.png')
    beforeWrite = undefined
    await imports.commit(book('three', 4), context)
    const saved = shelf.readWork('one')
    assert.equal(saved.title, 'Edited while queued')
    assert.equal(saved.chapters[0].id, 'one-chapter')
    assert.equal(saved.chapters[0].pages[10].id, 'one-10')
    assert.equal(saved.chapters[0].pages[10].uri, 'file:///three/10.png')
    assert.equal(shelf.readWork('three'), undefined)
    // Mixed old catalogs must retain optional columns. A later image-only
    // replacement must explicitly clear them, including the related text rows.
    const mixed = structuredClone(saved)
    const text = { template: 'webtoon-author-notes', heading: 'Afterword', paragraphs: ['One', 'Two'] }
    mixed.chapters[0].pages[10].sourceText = text
    shelf.commitLocalImport(mixed, saved)
    assert.deepEqual(shelf.readWork('one').chapters[0].pages[10].sourceText, text)
    shelf.commitLocalImport(saved, mixed)
    assert.deepEqual(shelf.readWork('one'), saved)
    const rows = db.querySqlSync('SELECT COUNT(*) FROM shelf_page_text_lines WHERE comic_id = ?', ['one'])
    try { assert.ok(rows.goToNextRow()); assert.equal(rows.getLong(0), 0) } finally { rows.close() }
  } finally {
    env.close()
  }
})

test('local shelf edits keep unrelated catalog rows and atomically save the affected memberships', async () => {
  const env = fixture()
  try {
    const { openUserDataDatabase } = env.load('UserDataDatabase')
    const { LibraryRdbStorage } = env.load('LibraryRdbStorage')
    const database = await openUserDataDatabase({ filesDir: '/scoped-local-shelf' })
    const shelf = new LibraryRdbStorage(database)
    const category = { id: 'old', name: 'Old', createdAt: 1, updatedAt: 1, sortOrder: 0 }
    const works = [{ id: 'original', title: 'Original', categoryIds: ['old'], chapters: [{ id: 'kept', pages: [] }] },
      { id: 'other', title: 'Other', chapters: [{ id: 'unrelated', pages: [] }] }]
    await shelf.migrate({ schemaVersion: 1, comics: works, customCategories: [category] })
    const before = plain(shelf.read())
    assert.deepEqual(shelf.categoryMemberIds('old'), ['original'])
    const categoryId = 'test'
    const added = { id: 'test-work', title: 'Test', categoryIds: [categoryId], chapters: [{ id: 'new', pages: [] }] }
    const edits = { present: true, works: [added], categories: [{ ...category, id: categoryId, name: 'Test' }] }
    const memberships = [{ comicId: 'original', categoryIds: [], updatedAt: 2 }]
    env.failNextCommit()
    assert.throws(() => shelf.saveLocalEdits(edits, [], memberships), /interrupted write/)
    assert.deepEqual(plain(shelf.read()), before)
    shelf.saveLocalEdits(edits, [], memberships)
    assert.deepEqual(shelf.categoryMemberIds('test'), ['test-work'])
    assert.deepEqual(shelf.readWork('original').categoryIds, [])
    assert.deepEqual(plain(shelf.readWork('original').chapters), before.comics[0].chapters)
    assert.deepEqual(plain(shelf.readWork('other')), before.comics[1])
    shelf.saveLocalEdits({ present: true, works: [] }, ['test-work'])
    assert.equal(shelf.readWork('test-work'), undefined)
    assert.deepEqual(shelf.categoryMemberIds('test'), [])
  } finally {
    env.close()
  }
})

test('the first shelf only takes a prepared snapshot for the same category before the next committed edit', async () => {
  const env = fixture(new Map(), new Map([['./ComicZipPage', {}], ['../deviceSync/DeviceSyncShelfApply', {}],
    ['../sourceRuntime/SourceRuntimeAppRegistry', {}], ['./ChapterListPreferencesStore', {}]]))
  try {
    const context = { filesDir: '/startup-shelf' }
    const db = await env.load('UserDataDatabase').openUserDataDatabase(context)
    const { LibraryRdbStorage } = env.load('LibraryRdbStorage')
    const { InMemoryLibraryStore } = env.load('LibraryStore')
    const { prepareStartupShelf } = env.load('UserDataSnapshot')
    const { buildComicFromArchive } = env.load('../import/ArchiveImportService')
    const p = env.load('LibraryPersistence')
    const work = id => p.persistComic(buildComicFromArchive({ comicId: id, archivePath: 'file://picked/' + id + '.cbz',
      entries: [{ path: '01.jpg' }] }).comic)
    await new LibraryRdbStorage(db).migrate({ schemaVersion: 1, comics: [work('old')] })
    await p.prepareLiveLibraryStorage(context, true)
    const adapter = new p.AppFilesLibraryStorePersistenceAdapter(context.filesDir)
    const library = new InMemoryLibraryStore()
    const service = new p.LibraryStorePersistenceService(library, adapter)
    const reading = env.load('ReaderSessionStore')
    const reader = new (env.load('ReaderRdbStorage').ReaderRdbStorage)(db)
    const saved = { comicId: 'old', chapterId: 'c1', pageId: 'p5', pageIndex: 4, totalPages: 10, progressRatio: 0.5,
      columnMode: 'odd_left', completed: false, updatedAt: 1 }
    await reader.migrate({ progress: [saved, { ...saved, comicId: 'history' }], chapters: [], sourceHistory: [] })
    await reading.prepareLiveReaderStorage(context, true)
    const receive = reading.startupPositionReceiver(context.filesDir)
    let candidates
    const first = await prepareStartupShelf(context, 'all', (works, positions) => {
      candidates = positions
      receive(works, positions)
    })
    const session = reading.appReaderSessionStore(context.filesDir)
    const snapshot = first.take(context.filesDir, 'all')
    assert.deepEqual(candidates, [saved])
    assert.deepEqual(session.getProgress('old'), saved)
    assert.equal(reading.startupPositionReceiver(context.filesDir), undefined)
    assert.deepEqual(snapshot.saved.comics.map(row => row.id), ['old'])
    service.restoreForLaunch('all', snapshot)
    assert.equal(library.getComic('old').chapters[0].pages[0].fileName, '01.jpg')
    const resume = () => session.latestMatchingProgress(row => !!library.getComicSummary(row.comicId),
      1, library.resumeShelfScope()).map(row => row.comicId)
    assert.deepEqual(resume(), ['old'])
    // The shelf size stays the same, but the new work has a position from before it was shelved.
    const added = { ...library.getComicSummary('old'), id: 'history' }
    library.removeComic('old')
    library.upsertComic(added)
    assert.deepEqual(resume(), ['history'])
    assert.equal(first.take(context.filesDir, 'all'), undefined)
    const other = await prepareStartupShelf(context, 'all')
    assert.equal(other.take(context.filesDir, 'other'), undefined)
    const stale = await prepareStartupShelf(context, 'all', () => assert.fail('stale positions'))
    adapter.databaseForEdits().saveLocalEdits({ present: true, works: [work('new')] })
    const prepared = stale.take(context.filesDir, 'all')
    assert.equal(prepared, undefined)
    service.restoreForLaunch('all', prepared)
    assert.deepEqual(library.listShelfSummaries('all').map(row => row.id), ['old', 'new'])
  } finally {
    env.close()
  }
})

test('partial shelf history merges a worker snapshot with newer edits, removals and unshelved source entries', async () => {
  const env = fixture(new Map(), new Map([['./ComicZipPage', {}], ['../deviceSync/DeviceSyncShelfApply', {}],
    ['../sourceRuntime/SourceRuntimeAppRegistry', {}], ['./ChapterListPreferencesStore', {}]]))
  try {
    const context = { filesDir: '/history-works' }
    const db = await env.load('UserDataDatabase').openUserDataDatabase(context)
    const storage = new (env.load('LibraryRdbStorage').LibraryRdbStorage)(db)
    const { loadHistoryWorks } = env.load('UserDataSnapshot')
    const { summarizeShelfComic } = env.load('LibraryPersistence')
    const shelf = new (env.load('LibraryStore').InMemoryLibraryStore)()
    const work = id => ({ id, title: id, sortTitle: id, sourceKind: 'komga_remote', sourcePath: id,
      preferredDirection: 'left_to_right', lastImportedAt: 1, chapterCount: 0, pageCount: 0,
      createdAt: 1, updatedAt: 1, chapters: [], categoryIds: ['private'] })
    await storage.migrate({ schemaVersion: 1, comics: ['keep', 'gone', 'unread', 'live'].map(work) })
    shelf.deferWorkSummaries('other', { works: ids => storage.readWorkSummariesByIds(ids).map(summarizeShelfComic) })
    const positions = ['keep', 'gone', 'live', 'source'].map((comicId, i) =>
      ({ comicId, chapterId: 'c', pageIndex: 1, totalPages: 20, updatedAt: i + 1 }))
    const missing = new Set()
    await shelf.prepareHistorySummaries({ listProgress: () => positions }, missing, async ids => {
      const rows = await loadHistoryWorks(context, ids)
      shelf.upsertComic({ ...work('live'), title: 'Edited' })
      shelf.removeComic('gone')
      return rows
    }, () => true)
    assert.deepEqual(missing, new Set(['source']))
    positions[0].updatedAt = 12
    const items = shelf.listReadLibraryItems(new Map(positions.map(row => [row.comicId, row])), missing)
    assert.deepEqual(items.map(item => item.title), ['keep', 'Edited'])
    assert.deepEqual(shelf.getComicSummary('keep').categoryIds, ['private'])
    assert.equal(shelf.getComicSummary('source', missing), undefined)
    shelf.upsertComic(work('source'))
    assert.deepEqual(shelf.getComicSummary('source', missing).categoryIds, ['private'])
  } finally {
    env.close()
  }
})

test('local history uses the same page slots as a live catalog and discards stale or partial results', async () => {
  const env = fixture(new Map(), new Map([['./ComicZipPage', {}], ['../deviceSync/DeviceSyncShelfApply', {}],
    ['../sourceRuntime/SourceRuntimeAppRegistry', {}], ['./ChapterListPreferencesStore', {}]]))
  try {
    const context = { filesDir: '/history-slots' }
    const db = await env.load('UserDataDatabase').openUserDataDatabase(context)
    const storage = new (env.load('LibraryRdbStorage').LibraryRdbStorage)(db)
    const { loadHistoryPositions } = env.load('UserDataSnapshot')
    const { HistoryLocalPositions } = env.load('HistoryLocalPositions')
    const shelf = new (env.load('LibraryStore').InMemoryLibraryStore)()
    const books = ['keep', 'moved', 'turn', 'removed'].map(id => ({
      id, title: id, sortTitle: id, sourceKind: 'local_folder', sourcePath: id, preferredDirection: 'left_to_right',
      lastImportedAt: 1, chapterCount: 1, pageCount: 4, createdAt: 1, updatedAt: 1,
      chapters: [{ comicId: id, id: 'c', title: id, sourcePath: id, pageCount: 4, index: 0, createdAt: 1, updatedAt: 1,
        pages: ['a', 'b', 'a', 'd'].map((page, index) => ({ comicId: id, chapterId: 'c', id: page, index, uri: page })) }],
    }))
    await storage.migrate({ schemaVersion: 1, comics: books })
    db.executeSync('UPDATE shelf_pages SET list_order = list_order * 5 + 2')
    for (const book of storage.readWorkSummaries('all')) shelf.addComic(env.load('LibraryPersistence').summarizeShelfComic(book))
    const reads = []
    shelf.deferCatalogs({ progress: (book, row) => { reads.push(book.id); return storage.readShelfProgress(book, row) } })
    const saved = new Map(books.map(({ id }, index) => [id, { comicId: id, chapterId: 'c', pageId: 'a',
      pageIndex: index === 1 ? 3 : 2, totalPages: 5, updatedAt: 8 - index, completed: false }]))
    const prepare = batch => shelf.prepareHistorySummaries({ listProgress: () => [...saved.values()] },
      new Set(), assert.fail, () => true, batch)
    const batch = new HistoryLocalPositions(async requests => {
      const rows = await loadHistoryPositions(context, requests)
      saved.get('keep').completed = true
      saved.get('turn').pageId = 'd'
      shelf.removeComic('removed')
      return rows
    })
    await prepare(batch)
    const items = shelf.listReadLibraryItems(saved, new Set(), batch)
    assert.deepEqual(items.map(({ id, progress: p }) => [id, p.pageIndex, p.totalPages, p.completed]),
      [['keep', 2, 4, true], ['moved', 0, 4, false], ['turn', 3, 4, false]])
    assert.deepEqual(reads, ['turn'])
    const partial = new HistoryLocalPositions(async () => [])
    await assert.rejects(prepare(partial), /incomplete_history_positions/)
    assert.deepEqual(shelf.listReadLibraryItems(saved, new Set(), partial), items)
  } finally {
    env.close()
  }
})

test('private library favorites can be removed together without removing other works, and added again', async () => {
  const env = fixture()
  try {
    const db = await env.load('UserDataDatabase').openUserDataDatabase({ filesDir: '/private-favorites' })
    const { LibraryRdbStorage } = env.load('LibraryRdbStorage')
    const { InMemoryLibraryStore } = env.load('LibraryStore')
    const p = env.load('LibraryPersistence')
    const storage = new LibraryRdbStorage(db)
    await storage.migrate()
    const library = new InMemoryLibraryStore()
    const service = new p.LibraryStorePersistenceService(library, { databaseForEdits: () => storage })
    const books = ['komga', 'kavita', 'opds', 'webdav', 'opds'].map((type, i) => ({
      id: type + ':' + i, sourceKind: type + '_remote', remoteServerId: type, remoteResourceId: String(i),
      sourcePath: type + '://sample/' + i, title: type, sortTitle: type, preferredDirection: 'right_to_left',
      chapterCount: 0, pageCount: 0, chapters: [], createdAt: 1, updatedAt: 1, lastImportedAt: 1,
    }))
    const add = work => p.upsertComicAndPersistLibraryStore(library, service, work)
    books.forEach(add)
    const ids = books.slice(0, 4).map(book => book.id)
    env.failNextCommit()
    await assert.rejects(p.removeComicsAndPersistLibraryStore(library, service, ids), /interrupted write/)
    assert.ok(ids.every(id => library.getComicSummary(id) && storage.readWork(id)))
    assert.deepEqual(Array.from(await p.removeComicsAndPersistLibraryStore(library, service, ids)), ids)
    assert.deepEqual(storage.read().comics.map(work => work.id), [books[4].id])
    assert.equal(library.findByRemote('komga', '0'), undefined)
    add(books[0])
    assert.equal(library.findByRemote('komga', '0').id, books[0].id)
  } finally {
    env.close()
  }
})

test('a first folder import remains visible on reopening, including rows saved without a collection header', async () => {
  const env = fixture(new Map(), new Map([
    ['@kit.ArkTS', { util: { generateRandomUUID: () => 'folder-fixture' } }],
  ]))
  try {
    const db = await env.load('UserDataDatabase').openUserDataDatabase({ filesDir: '/first-folder-import' })
    const { LibraryRdbStorage } = env.load('LibraryRdbStorage')
    const { InMemoryLibraryStore } = env.load('LibraryStore')
    const persistence = env.load('LibraryPersistence')
    const shelf = new LibraryRdbStorage(db)
    await shelf.migrate()
    const original = new InMemoryLibraryStore()
    const adapter = { databaseForEdits: () => shelf }
    const service = new persistence.LibraryStorePersistenceService(original, adapter)
    const scan = env.load('LocalLibraryFolderContract').scanLocalLibraryFolderEntries([
      { relativePath: 'Series/Chapter/01.jpg', kind: 'file' },
    ])
    const add = () => persistence.upsertLocalLibraryFolderScanAndPersistLibraryStore(
      original, service, scan, 'file://picked/Library')

    env.failNextCommit()
    await assert.rejects(add, /interrupted write/)
    assert.equal(original.hasComics(), false)
    assert.equal(shelf.read(), undefined)
    assert.equal(await add(), 1)
    const id = original.listShelfSummaries('all')[0].id
    const reopen = () => {
      const library = new InMemoryLibraryStore()
      new persistence.LibraryStorePersistenceService(library, adapter).restoreForLaunch()
      assert.deepEqual(library.listShelfSummaries('all').map(work => work.id), [id])
      const first = shelf.readChapterIds(id)[0]
      assert.equal(library.trackerChapterNumber(id, first), 1)
      assert.equal(library.getComicSummary(id).chapterCatalogDeferred, true, 'tracking leaves page data deferred')
      assert.equal(library.getComic(id).chapters[0].pages[0].fileName, '01.jpg')
    }
    reopen()
    const header = db.querySqlSync('SELECT id FROM shelf_collections')
    try { assert.equal(header.goToNextRow(), true) } finally { header.close() }
    db.executeSync('DELETE FROM shelf_collections WHERE id = 1')
    reopen()
  } finally {
    env.close()
  }
})

test('folder import reuses an unlinked category once and keeps the directory identity across renames', async () => {
  const env = fixture(new Map(), new Map([
    ['@kit.ArkTS', { util: { generateRandomUUID: require('node:crypto').randomUUID } }],
  ]))
  try {
    const db = await env.load('UserDataDatabase').openUserDataDatabase({ filesDir: '/existing-folder-category' })
    const shelf = new (env.load('LibraryRdbStorage').LibraryRdbStorage)(db)
    await shelf.migrate()
    const p = env.load('LibraryPersistence')
    const folder = env.load('LocalLibraryFolderContract')
    const root = 'file://docs/Download/短篇'
    const encoded = encodeURI(root)
    const scan = folder.scanLocalLibraryFolderEntries([{ relativePath: 'A.cbz', kind: 'file' }], '短篇')
    let library, service
    const reopen = () => {
      library = new (env.load('LibraryStore').InMemoryLibraryStore)()
      service = new p.LibraryStorePersistenceService(library, { databaseForEdits: () => shelf })
      service.restoreForLaunch()
    }
    const target = uri => p.resolveLocalFolderImport(library, service, uri, '短篇')
    reopen()
    const category = p.createCustomCategoryAndPersistLibraryStore(library, service, '短篇')
    assert.equal(target(encoded).existing.id, category.id)
    // Leaving the checkbox empty imports the work without linking the category.
    await p.upsertLocalLibraryFolderScanAndPersistLibraryStore(library, service, scan, encoded, 10, null)
    reopen()
    assert.deepEqual(shelf.localFolderCategoryLinks(), [])
    const before = library.listShelfSummaries('all').map(book => book.id)
    // Without a saved link, the picker may now give the unescaped path. A raw
    // comparison used to classify every stored work as new and duplicate it.
    const pickedAgain = target(root)
    const catalog = p.localLibraryFolderImportCatalog(library, pickedAgain.rootUri, pickedAgain.linked === undefined)
    assert.equal(catalog.rootUri, encoded)
    const previous = folder.buildKnownLocalLibraryFolderSeriesFromComics(catalog.comics, catalog.rootUri)
    assert.equal(previous.length, 1)
    const selected = pickedAgain.existing
    const associate = () => p.upsertLocalLibraryFolderRescanAndPersistLibraryStore(library, service,
      previous, scan, catalog.rootUri, [], 20, selected)
    env.failNextCommit()
    await assert.rejects(associate(), /interrupted write/)
    reopen()
    assert.deepEqual(shelf.localFolderCategoryLinks(), [])
    assert.equal(library.listShelfSummaries(category.id).length, 0)
    await associate()
    reopen()
    assert.deepEqual(library.listCustomCategories(), [category])
    assert.deepEqual(library.listShelfSummaries('all').map(book => book.id), before)
    assert.deepEqual(library.listShelfSummaries(category.id).map(book => book.title), ['A'])
    assert.equal(target('file://docs/Other/短篇').existing, undefined)
    assert.equal(target('file://docs/Other/短篇').categoryName, '短篇 (2)')
    p.renameCustomCategoryAndPersistLibraryStore(library, service, category.id, '选集')
    const other = p.createCustomCategoryAndPersistLibraryStore(library, service, '短篇')
    reopen()
    const picked = target(root + '/')
    assert.equal(picked.linked.id, category.id)
    assert.equal(picked.categoryName, '选集')
    assert.equal(picked.rootUri, encoded)
    assert.equal(target('file://docs/Download%2F短篇').linked, undefined)
    const next = target('file://docs/Other/短篇')
    assert.equal(next.existing.id, other.id)
    p.setCustomCategoryPrivacyAndPersistLibraryStore(library, service, other.id, true)
    assert.equal(target(next.rootUri).existing, undefined)
    await assert.rejects(p.upsertLocalLibraryFolderScanAndPersistLibraryStore(library, service, scan, next.rootUri,
      30, next.existing), /local_folder_category_changed/)
    assert.deepEqual(shelf.localFolderCategoryLinks(), [{ rootUri: encoded, categoryId: category.id }])
  } finally {
    env.close()
  }
})

test('reselecting a linked folder adds back only checked works, even after emptying its category', async () => {
  const env = fixture(new Map(), new Map([
    ['@kit.ArkTS', { util: { generateRandomUUID: require('node:crypto').randomUUID } }],
  ]))
  try {
    const db = await env.load('UserDataDatabase').openUserDataDatabase({ filesDir: '/linked-folder' })
    const shelf = new (env.load('LibraryRdbStorage').LibraryRdbStorage)(db)
    await shelf.migrate()
    const p = env.load('LibraryPersistence')
    const folder = env.load('LocalLibraryFolderContract')
    const root = 'file://docs/Books/'
    const scan = names => folder.scanLocalLibraryFolderEntries(names.map(name => ({ relativePath: name + '.cbz', kind: 'file' })))
    let library, service
    const reopen = () => {
      library = new (env.load('LibraryStore').InMemoryLibraryStore)()
      service = new p.LibraryStorePersistenceService(library, { databaseForEdits: () => shelf })
      service.restoreForLaunch()
    }
    reopen()
    const original = scan(['A 1', 'B', 'C'])
    await p.upsertLocalLibraryFolderScanAndPersistLibraryStore(library, service, original, root, 10, 'Books')
    const categoryId = p.linkedLocalFolderCategory(library, service, root).id
    const books = () => library.listShelfSummaries(categoryId)
    const titles = () => books().map(work => work.title).sort()
    const restore = { categoryId, relativePaths: ['A 1'] }
    const rescan = (fresh, choice) => p.upsertLocalLibraryFolderRescanAndPersistLibraryStore(library, service,
      folder.buildKnownLocalLibraryFolderSeriesFromComics(p.localLibraryFolderComicsForRoot(library, root), root),
      fresh, root, [], 20, undefined, choice)
    const offered = async fresh => (await p.removedLocalFolderWorks(service, fresh, root)).map(work => work.relativePath).sort()
    p.removeComicRecordAndPersistLibraryStore(library, service, books().find(work => work.title === 'A 1').id)
    await p.removeComicsAndPersistLibraryStore(library, service, [books().find(work => work.title === 'B').id])
    reopen()
    assert.equal((await rescan(original)).upsertedCount, 0)
    assert.deepEqual(titles(), ['C'])
    const fresh = scan(['A 1', 'B', 'C', 'D'])
    assert.deepEqual(await offered(scan(['B', 'C'])), ['B'])
    assert.deepEqual(await offered(fresh), ['A 1', 'B'])
    env.failNextCommit()
    await assert.rejects(rescan(fresh, restore), /interrupted write/)
    assert.deepEqual(titles(), ['C'])
    reopen()
    assert.deepEqual(await offered(fresh), ['A 1', 'B'])
    assert.equal((await rescan(fresh, restore)).summary.addedCount, 2)
    reopen()
    assert.deepEqual(titles(), ['A 1', 'C', 'D'])
    assert.deepEqual(await offered(fresh), ['B'])
    assert.equal((await rescan(fresh)).upsertedCount, 0)
    await p.removeComicsAndPersistLibraryStore(library, service, books().map(work => work.id))
    reopen()
    assert.deepEqual(titles(), [])
    assert.equal(await p.upsertLocalLibraryFolderScanAndPersistLibraryStore(library, service, fresh, root, 30, undefined, restore), 1)
    reopen()
    assert.deepEqual(titles(), ['A 1'])
    assert.deepEqual(await offered(fresh), ['B', 'C', 'D'])
    // Prior releases stored a single trimmed URI for both "B.cbz" and "B .cbz".
    db.executeSync('UPDATE shelf_local_folder_exclusions SET source_path = ? WHERE source_path = ?', [root + 'B', 'B'])
    const siblings = scan(['A 1', 'B', 'B ', 'C', 'D'])
    assert.deepEqual(await offered(siblings), ['B', 'B ', 'C', 'D'])
    assert.equal((await rescan(siblings, { categoryId, relativePaths: ['B '] })).summary.addedCount, 1)
    reopen()
    assert.deepEqual(await offered(siblings), ['B', 'C', 'D'])
    assert.equal((await rescan(siblings)).upsertedCount, 0)
    assert.ok(books().some(work => work.remoteResourceId.endsWith(':B ')))
    p.deleteCustomCategoryAndPersistLibraryStore(library, service, categoryId)
    await assert.rejects(rescan(fresh, { categoryId, relativePaths: ['B'] }), /local_folder_category_changed/)
  } finally {
    env.close()
  }
})

test('an archive with a blank filename stem cannot hide the existing shelf after reopening', async () => {
  const env = fixture(new Map(), new Map([
    ['./ComicZipPage', {}],
  ]))
  try {
    const db = await env.load('UserDataDatabase').openUserDataDatabase({ filesDir: '/blank-archive-title' })
    const { LibraryRdbStorage } = env.load('LibraryRdbStorage')
    const { InMemoryLibraryStore } = env.load('LibraryStore')
    const { LibraryStorePersistenceService, persistComic, upsertComicAndPersistLibraryStore } = env.load('LibraryPersistence')
    const { buildComicFromArchive } = env.load('../import/ArchiveImportService')
    const shelf = new LibraryRdbStorage(db)
    const adapter = { databaseForEdits: () => shelf }
    const initial = new InMemoryLibraryStore()
    const service = new LibraryStorePersistenceService(initial, adapter)
    await shelf.migrate()
    const archive = (comicId, file) => buildComicFromArchive({ comicId, archivePath: 'file://picked/' + file,
      entries: [{ path: '01.jpg' }] }).comic
    const existing = archive('existing', 'Existing.cbz')
    const category = { id: 'custom_existing', name: 'Existing category', sortOrder: 0, createdAt: 1, updatedAt: 1 }
    existing.categoryIds = [category.id]
    shelf.saveLocalEdits({ present: true, works: [persistComic(existing)], categories: [category] })
    const fresh = archive('fresh', '%20%20.cbz')
    upsertComicAndPersistLibraryStore(initial, service, fresh)
    assert.equal(shelf.readWork(fresh.id).sortTitle, '.cbz')
    const readMissing = shelf.readLocalFolderMissingWorkIds
    shelf.readLocalFolderMissingWorkIds = () => { throw new Error('folder state unavailable') }
    assert.throws(() => service.restoreForLaunch(category.id), /folder state unavailable/)
    assert.equal(initial.getComic(fresh.id)?.id, fresh.id)
    shelf.readLocalFolderMissingWorkIds = readMissing
    const reopen = () => {
      const library = new InMemoryLibraryStore()
      const reopened = new LibraryStorePersistenceService(library, adapter)
      reopened.restoreForLaunch(category.id)
      assert.deepEqual(library.listShelfSummaries(category.id).map(work => work.id), ['existing'])
      reopened.restoreForLaunch()
      assert.deepEqual(library.listShelfSummaries('all').map(work => work.id), ['existing', 'fresh'])
      assert.equal(library.getComic(existing.id).title, 'Existing')
      assert.equal(library.getComic(fresh.id).title, '.cbz')
      assert.equal(library.getComic(fresh.id).chapters[0].pages[0].id, fresh.chapters[0].pages[0].id)
    }
    reopen()
    db.executeSync("UPDATE shelf_work_details SET title = '  ', sort_title = '' WHERE comic_id = ?", [fresh.id])
    db.executeSync("UPDATE shelf_chapters SET title = '  ', sort_key = '' WHERE comic_id = ?", [fresh.id])
    reopen()
  } finally {
    env.close()
  }
})

test('a repeated chapter discovery keeps its original timestamp and unrelated entries', async () => {
  const env = fixture()
  try {
    const { openUserDataDatabase } = env.load('UserDataDatabase')
    const { PreferenceColumnRows } = env.load('PreferenceColumnRows')
    const database = await openUserDataDatabase({ filesDir: '/scoped-discoveries' })
    const rows = new PreferenceColumnRows(database, 'koma_library_update_results_v1', 'libraryUpdate.chapterUpdatesJson')
    const discovery = (comicId, discoveredAt) => JSON.stringify({ order: 0, value: { comicId, chapterId: 'one', discoveredAt } })
    rows.migrate(new Map([['["a","one"]', discovery('a', 10)]]))
    const inserted = rows.prependChapterDiscoveries([
      { comicId: 'b', chapterId: 'one', discoveredAt: 20 }, { comicId: 'a', chapterId: 'one', discoveredAt: 20 },
    ])
    assert.deepEqual(inserted.map(row => JSON.stringify([row.comicId, row.chapterId])), ['["b","one"]'])
    assert.equal(JSON.parse(rows.get('["a","one"]')).value.discoveredAt, 10)
    assert.ok(JSON.parse(rows.get('["b","one"]')).order < JSON.parse(rows.get('["a","one"]')).order)
  } finally {
    env.close()
  }
})

test('unread updates resume after a failed next page and select all eligible discoveries in order', async () => {
  const env = fixture(new Map(), new Map([
    ['../sourceRuntime/SourceRuntimeAppRegistry', {}], ['./ChapterListPreferencesStore', {}],
    ['./LibraryAutomationPolicy', {}],
  ]))
  try {
    const database = await env.load('UserDataDatabase').openUserDataDatabase({ filesDir: '/unread-updates' })
    let interruptedShelf = false
    const library = new (env.load('LibraryRdbStorage').LibraryRdbStorage)({ ...database, querySqlSync(sql, args) {
      const cursor = database.querySqlSync(sql, args)
      if (interruptedShelf) cursor.goToNextRow = () => false
      return cursor
    } })
    let interrupted = false
    const reading = new (env.load('ReaderRdbStorage').ReaderRdbStorage)({ ...database, querySqlSync(sql, args) {
      const cursor = database.querySqlSync(sql, args)
      if (interrupted) cursor.goToNextRow = () => false
      return cursor
    } })
    const sessions = new (env.load('ReaderSessionStore').PersistentReaderSessionStore)({ activityDatabase: () => reading })
    const chapters = Array.from({ length: 125 }, (_, index) => ({
      id: 'c' + index, title: 'Chapter ' + index, index, comicId: 'book', pages: [],
    }))
    const records = chapters.map(c => ({ comicId: c.comicId, chapterId: c.id, discoveredAt: 1000 - c.index }))
    await library.migrate({ schemaVersion: 1, comics: [
      { id: 'book', chapters: [...chapters, { ...chapters[1], title: 'Updated' }] },
      { id: 'hidden', chapters: [{ ...chapters[0], comicId: 'hidden' }] },
    ] })
    await reading.migrate({ progress: [], sourceHistory: [], chapters: [
      { comicId: 'book', chapterId: 'c0', isRead: true, updatedAt: 1 },
      { comicId: 'book', chapterId: 'c124', isRead: false, bookmarked: true, updatedAt: 2 },
    ] })
    const shelf = new (env.load('LibraryStore').InMemoryLibraryStore)()
    shelf.deferWorkSummaries('other', { works: ids => library.readWorkSummariesByIds(ids)
      .map(row => ({ ...row, chapterCatalogDeferred: true })) })
    let unavailable = false
    shelf.deferCatalogs({ updateTitles(batch, local) {
      if (unavailable) throw Error('temporarily unavailable')
      return library.readUpdateTitles(batch, local)
    } })
    const list = new (env.load('LibraryChapterUpdates').LibraryChapterUpdateList)([
      { ...records[0], comicId: 'hidden' }, { ...records[0], chapterId: 'removed' }, ...records,
    ], shelf, sessions, comic => comic.id !== 'hidden', true)
    // A short read is not evidence that the work was removed. Retrying the
    // same cursor must find its chapters without rebuilding the shelf.
    interruptedShelf = true
    assert.throws(() => list.take(80), /incomplete_local_rows/)
    interruptedShelf = false
    const first = list.take(80)
    assert.equal(first[0].chapterTitle, 'Updated')
    unavailable = true
    const { LibraryChapterSelectionCheck } = env.load('LibraryChapterUpdates')
    const keyOf = row => row.chapterId
    assert.deepEqual(list.nextSelection(new Set(['c1']), keyOf, new LibraryChapterSelectionCheck()),
      { retained: new Set(['c1']), all: false })
    assert.throws(() => list.take(160), /temporarily unavailable/)
    assert.deepEqual(list.take(80), first)
    unavailable = false
    interrupted = true
    assert.throws(() => list.take(160), /incomplete_local_rows/)
    interrupted = false
    assert.deepEqual(list.take().map(row => row.chapterId), chapters.slice(1).map(chapter => chapter.id))
    // A whole page of stale references is neither an empty result nor
    // permission to resolve every subsequent page in the same turn.
    const sparse = new (env.load('LibraryChapterUpdates').LibraryChapterUpdateList)(
      [...Array.from({ length: 100 }, (_, i) => ({ ...records[0], chapterId: 'removed' + i })), records[1]],
      shelf, sessions, () => true, true)
    assert.equal(sparse.preparePage(80), false)
    assert.equal(sparse.preparedSize(80), 0)
    assert.equal(sparse.preparePage(80), true)
    assert.deepEqual(sparse.take(sparse.preparedSize(80)), first.slice(0, 1))
    // A legacy duplicate across the page boundary is still one selectable chapter.
    const repeated = new (env.load('LibraryChapterUpdates').LibraryChapterUpdateList)(
      [...records, records[1]], shelf, sessions, () => true, true)
    // Batch confirmation has always counted both occurrences, even though
    // the selection itself only has one key.
    assert.equal(repeated.preparePage(80), true)
    const selected = repeated.selectedRows(new Set(['c1']), row => row.chapterId)
    assert.deepEqual(selected.map(row => row.chapterId), ['c1', 'c1'])
    const keys = new Set(chapters.slice(1).map(chapter => chapter.id))
    const check = new LibraryChapterSelectionCheck()
    assert.equal(repeated.nextSelection(keys, keyOf, check), undefined)
    assert.deepEqual(repeated.nextSelection(keys, keyOf, check), { retained: keys, all: true })
    // Even when paging has already loaded the rows, never publish a partial
    // set. A manual edit may supersede the request between any two batches.
    assert.equal(repeated.nextSelectionKeys(keyOf), undefined)
    const manual = new Set(['c1', 'c2'])
    assert.deepEqual(repeated.nextSelection(manual, keyOf, new LibraryChapterSelectionCheck()),
      { retained: manual, all: false })
    let complete
    for (let i = 0; i < records.length && !complete; i++) complete = repeated.nextSelectionKeys(keyOf)
    assert.deepEqual(complete, keys)
    assert.deepEqual(repeated.nextSelection(manual, keyOf, new LibraryChapterSelectionCheck()),
      { retained: manual, all: false })
    assert.deepEqual(repeated.selectedRows(manual, keyOf).map(row => row.chapterId), ['c1', 'c2', 'c1'])
  } finally {
    env.close()
  }
})

test('first Mihon catalog commits the shelf link and reading position together', async () => {
  const env = fixture()
  try {
    const { openUserDataDatabase } = env.load('UserDataDatabase')
    const { LibraryRdbStorage } = env.load('LibraryRdbStorage')
    const { ReaderRdbStorage } = env.load('ReaderRdbStorage')
    const store = await openUserDataDatabase({ filesDir: '/mihon-first-catalog' })
    const queries = []
    const library = new LibraryRdbStorage({ ...store, querySqlSync: (sql, args) => {
      queries.push(sql)
      return store.querySqlSync(sql, args)
    } })
    const reader = new ReaderRdbStorage(store)
    const original = 'mihon:old'
    const online = 'com.rumanhua.koma:/new/'
    const record = { id: original, sourceName: 'Original', categoryIds: ['reading'],
      work: { sourceId: '1', url: '/old/', title: 'Original', status: 0, favorite: true, genres: ['Genre'],
        categoryIds: ['old-category'], chapters: [{ url: '/old/chapter/1', title: 'Chapter 1', pageIndex: 7 }],
        history: [{ chapterUrl: '/old/chapter/1', readAt: 100, readDuration: 35 }], tracking: [] },
      linkedWork: { id: '/new/', sourceId: 'com.rumanhua.koma', title: 'Original', tags: ['old-tag'] } }
    const chapter = { id: 'chapter', title: 'Chapter', index: 0, pages: [] }
    const comic = { id: online, title: 'Online', sourceKind: 'private_library', sourceRuntimeId: 'com.rumanhua.koma',
      remoteResourceId: '/new/', categoryIds: ['reading'], chapters: [chapter] }
    const oldPosition = { comicId: original, chapterId: 'old-chapter', pageIndex: 7, totalPages: 20,
      progressRatio: 0.4, updatedAt: 100, completed: false }
    const position = { ...oldPosition, comicId: online, chapterId: chapter.id }
    const state = { comicId: online, chapterId: chapter.id, position, bookmarked: true, updatedAt: 100, isRead: false }
    await library.migrate({ schemaVersion: 1, comics: [
      { id: original, title: 'Original', categoryIds: ['reading'], chapters: [] },
      { id: 'unrelated', title: 'Unrelated', chapters: [] },
    ], mihonImports: [record] })
    await reader.migrate({ progress: [oldPosition], chapters: [], sourceHistory: [] })
    queries.length = 0
    const shelf = library.readForLaunch()
    const imports = library.readMihonImportWorks()
    assert.deepEqual(shelf.comics.map(work => work.id), [original, 'unrelated'])
    assert.equal(imports[0].work.title, record.work.title)
    assert.equal(queries.some(sql => /FROM shelf_mihon_(chapters|history|tracking)\b/i.test(sql)), false)
    assert.deepEqual(plain(library.readMihonImports(original)), plain([record]))
    assert.deepEqual(library.readMihonImports('unrelated'), [])
    const remembered = { ...imports[0], matchedSourceId: 'com.rumanhua.koma' }
    await library.saveMihonSourceMatches([remembered])
    assert.equal(library.readMihonImportWorks()[0].matchedSourceId, remembered.matchedSourceId)
    assert.deepEqual(plain(library.readMihonImports(original)[0].work), plain(record.work))
    const beforeLibrary = plain(library.read())
    const beforeReading = plain(reader.read())
    const linked = { ...record, matchedSourceId: remembered.matchedSourceId, targetComicId: online,
      linkedWork: { ...record.linkedWork, tags: ['new-tag'] } }
    const commit = () => library.commitCatalogLink(linked, comic, transaction => reader.stageCatalogLink(transaction,
      [original, online], { progress: [position], chapters: [state], sourceHistory: [
        { comicId: online, sourceId: comic.sourceRuntimeId, mangaId: comic.remoteResourceId, chapterId: chapter.id },
      ] }))
    env.failNextCommit()
    await assert.rejects(commit(), /interrupted write/)
    assert.deepEqual(plain(library.read()), beforeLibrary)
    assert.deepEqual(plain(reader.read()), beforeReading)
    await commit()
    assert.deepEqual(library.read().comics.map(work => work.id), ['unrelated', online])
    assert.deepEqual(library.readWork(online).categoryIds, ['reading'])
    assert.equal(library.readWork(online).chapters[0].id, chapter.id)
    assert.deepEqual(plain(library.read().mihonImports), plain([linked]))
    assert.deepEqual(plain(reader.read().progress), [position])
    assert.deepEqual(plain(reader.read().chapters), [state])
    assert.equal(store.querySqlSync('SELECT comic_id FROM reader_current_positions WHERE comic_id = ?', [online])
      .goToNextRow(), true)
  } finally {
    env.close()
  }
})

test('a scoped Mihon batch rolls back together and retains unrelated catalogs, imports and reading', async () => {
  const env = fixture()
  try {
    const { openUserDataDatabase } = env.load('UserDataDatabase')
    const { LibraryRdbStorage } = env.load('LibraryRdbStorage')
    const { ReaderRdbStorage } = env.load('ReaderRdbStorage')
    const store = await openUserDataDatabase({ filesDir: '/mihon-batch' })
    const shelf = new LibraryRdbStorage(store), reader = new ReaderRdbStorage(store)
    const book = id => ({ id, title: id, chapters: [{ id: id + '-chapter', title: id, index: 0,
      pages: [{ id: id + '-page', index: 0, sourcePath: '/owned/' + id }] }] })
    const record = id => ({ id, sourceName: 'Original source', categoryIds: [], work: { sourceId: 'source', url: '/' + id,
      title: id, genres: [], categoryIds: [], tracking: [], chapters: [], history: [] } })
    const original = book('changed'), untouched = book('untouched')
    await shelf.migrate({ schemaVersion: 1, comics: [original, untouched], mihonImports: [record('retained')] })
    const position = id => ({ comicId: id, chapterId: id + '-chapter', pageIndex: 3, totalPages: 10,
      progressRatio: 0.4, completed: false, updatedAt: 10 })
    await reader.migrate({ progress: [position('changed'), position('untouched')], chapters: [], sourceHistory: [] })
    const beforeShelf = plain(shelf.read()), beforeReader = plain(reader.read())
    const changed = { ...original, title: 'Imported title' }, added = book('added')
    const nextReading = { progress: [{ ...position('changed'), pageIndex: 7 }], chapters: [], sourceHistory: [] }
    const commit = () => shelf.commitMihonImport([record('new-import')], [changed, added], [], [],
      transaction => reader.stageCatalogLink(transaction, ['changed'], nextReading))
    env.failNextCommit()
    await assert.rejects(commit(), /interrupted write/)
    assert.deepEqual(plain(shelf.read()), beforeShelf)
    assert.deepEqual(plain(reader.read()), beforeReader)
    await commit()
    assert.deepEqual(shelf.read().comics.map(row => row.id), ['changed', 'untouched', 'added'])
    assert.equal(shelf.readWork('changed').title, 'Imported title')
    assert.deepEqual(plain(shelf.readWork('untouched')), beforeShelf.comics.find(row => row.id === 'untouched'))
    assert.deepEqual(shelf.readMihonImportWorks().map(row => row.id), ['retained', 'new-import'])
    assert.equal(reader.readPositions(['changed'])[0].pageIndex, 7)
    assert.equal(reader.readPositions(['untouched'])[0].pageIndex, 3)
  } finally { env.close() }
})

test('reading moves from the previously committed database once, even with stale files still available', async () => {
  const env = fixture()
  try {
    const { openUserDataDatabase } = env.load('UserDataDatabase')
    const { ReaderRdbStorage } = env.load('ReaderRdbStorage')
    const database = await openUserDataDatabase({ filesDir: '/reader-upgrade' })
    database.executeSync('CREATE TABLE reading_works (kind TEXT, comic_id TEXT, payload TEXT)')
    database.executeSync('CREATE TABLE reading_chapter_states (comic_id TEXT, chapter_id TEXT, payload TEXT)')
    database.executeSync('CREATE TABLE reading_local_records (kind TEXT, list_order INTEGER, payload TEXT)')
    database.executeSync('INSERT INTO local_data_migrations (name) VALUES (?)', ['reading-from-json-v1'])
    const progress = { comicId: 'a', chapterId: 'a-5', pageIndex: 7, totalPages: 20,
      progressRatio: 0.35, updatedAt: 10, completed: false }
    database.executeSync('INSERT INTO reading_works (kind, comic_id, payload) VALUES (?, ?, ?)',
      ['progress', 'a', JSON.stringify(progress)])
    const reading = new ReaderRdbStorage(database)
    const stale = { progress: [{ ...progress, pageIndex: 1 }], chapters: [], sourceHistory: [] }
    env.failNextCommit()
    await assert.rejects(reading.migrate(stale), /interrupted write/)
    assert.equal(reading.migrated(), false)
    assert.deepEqual(reading.read().progress, [])
    await reading.migrate(stale)
    assert.deepEqual(plain(reading.read().progress), [progress])
    reading.save({ progress: [], chapters: [], sourceHistory: [] })
    await new ReaderRdbStorage(database).migrate(stale)
    assert.deepEqual(reading.read().progress, [])
  } finally {
    env.close()
  }
})

test('automatic download recovery reads only pending tasks in their saved order', async () => {
  const env = fixture(new Map(), new Map([
    ['@kit.CoreFileKit', { fileIo: { ...fs, accessSync: fs.existsSync } }],
    ['../i18n/AppStrings', { AppStrings: { get: key => key } }],
    ['../diagnostics/DiagnosticLogger', { DiagnosticLogger: { info() {}, warn() {}, exception() {} } }],
  ]))
  try {
    const { OfflineDownloadQueueStore, prepareOfflineQueueDatabase } = env.load('OfflineDownloadQueueStore')
    const context = { filesDir: '/download-queue-startup-test' }
    await prepareOfflineQueueDatabase(context)
    const queue = new OfflineDownloadQueueStore(context.filesDir)
    queue.prepareDatabase()
    const entry = (chapterId, status, change = {}) => ({ comicId: 'sample', chapterId, status,
      automatic: true, requestId: 'request-' + chapterId, pageCount: 1, downloadedPageCount: 0, updatedAt: 2, ...change })
    queue.restoreSnapshotText(JSON.stringify({ schemaVersion: 1, entries: [
      entry('complete', 'downloaded'), entry('paused', 'queued', { pausedByUser: true }),
      entry('offline', 'blocked', { failureReasonCode: 'offline' }), entry('manual', 'queued', { automatic: false }),
      entry('canceling', 'queued', { canceling: true }), entry('next', 'queued'), entry('error', 'failed'),
    ] }))
    assert.deepEqual(queue.loadAutomaticPendingEntries().map(item => item.chapterId), ['offline', 'next'])
    assert.deepEqual(queue.loadAutomaticPendingEntries(true).map(item => item.chapterId), ['paused', 'offline', 'next'])
    assert.deepEqual(queue.loadRunnableEntries().map(item => item.chapterId), ['offline', 'manual', 'next', 'error'])
    const visited = []
    const next = queue.findRunnableEntry(item => {
      visited.push(item.chapterId)
      return item.chapterId === 'manual'
    })
    assert.equal(next.requestId, 'request-manual')
    assert.deepEqual(visited, ['offline', 'manual'])
    const { runOrderedDownloadQueueBatch } = env.load('OfflineDownloadQueueExecution')
    const started = []
    let finishFirst
    const first = new Promise(resolve => { finishFirst = resolve })
    const running = runOrderedDownloadQueueBatch(queue, async item => {
      started.push(item.chapterId)
      if (started.length === 1) await first
    }, { canRun: () => true, canSelect: item => item.chapterId !== 'error', sourceKey: item => item.comicId })
    assert.deepEqual(started, ['offline'])
    queue.move('sample', 'next', true)
    finishFirst()
    await running
    assert.deepEqual(started, ['offline', 'next', 'manual'])
    assert.equal(queue.loadTask({ comicId: 'sample', chapterId: 'complete' }).requestId, 'request-complete')
    assert.equal(queue.load().length, 7)
    queue.setSourceConcurrencyLimit(10)
    assert.equal(new OfflineDownloadQueueStore(context.filesDir).loadPreferences().foregroundConcurrencyLimit, 10)
  } finally {
    env.close()
  }
})

test('only user cancellation of the active transfer may pause future downloads', async () => {
  const context = { filesDir: '/download-cancel-scope' }
  const reason = { USER_CANCEL: 1, SYSTEM_CANCEL: 2 }
  let cancel
  let stops = 0
  const env = fixture(new Map(), new Map([
    ['@kit.CoreFileKit', { fileIo: { ...fs, accessSync: fs.existsSync } }],
    ['@kit.BackgroundTasksKit', { backgroundTaskManager: {
      ContinuousTaskCancelReason: reason,
      startBackgroundRunning: async () => ({ notificationId: 4, continuousTaskId: 7 }),
      stopBackgroundRunning: async () => { stops++ },
      on: (_, listener) => { cancel = listener }, off: () => { cancel = undefined },
    } }],
    ['@kit.NotificationKit', { notificationManager: {
      SlotType: { LIVE_VIEW: 1 }, ContentType: { NOTIFICATION_CONTENT_SYSTEM_LIVE_VIEW: 2 },
      publish: async () => {
        // The last page is finished, but its progress update still owns the notification.
        await new Promise(resolve => setImmediate(resolve))
        cancel({ id: 7, reason: reason.USER_CANCEL })
      },
    } }],
    ['./OfflineDownloadNotificationStore', { createOfflineDownloadWantAgent: async () => ({}) }],
    ['./KomaContentStorage', { komaContentStorageBase: c => c.filesDir, komaRuntimeStorageKey: c => c.filesDir }],
  ]))
  try {
    const { BackgroundDownloadOwner } = env.load('BackgroundDownloadOwner')
    const { OfflineDownloadQueueStore, prepareOfflineQueueDatabase } = env.load('OfflineDownloadQueueStore')
    await prepareOfflineQueueDatabase(context)
    const queue = new OfflineDownloadQueueStore(context.filesDir)
    const work = { id: 'w', title: 'Work', chapters: ['a', 'b'].map(id => ({ id, title: id, pageCount: 3, pages: [] })) }
    assert.equal(queue.requestChapters(work, ['a']), 1)
    const previous = await BackgroundDownloadOwner.run(context, async () => {
      const listener = cancel
      listener({ id: 7, reason: reason.SYSTEM_CANCEL })
      return listener
    })
    const reopened = new OfflineDownloadQueueStore(context.filesDir)
    assert.equal(reopened.requestChapters(work, ['b']), 1)
    assert.equal(reopened.loadPreferences().isPaused, false, 'system cancellation persisted across requests')
    await BackgroundDownloadOwner.run(context, async () => BackgroundDownloadOwner.progress('a', 3, 3))
    assert.equal(reopened.loadPreferences().isPaused, false, 'canceling a completed transfer paused the next batch')
    assert.equal(stops, 0, 'an already canceled background task was stopped twice')
    await BackgroundDownloadOwner.run(context, async () => {
      previous({ id: 7, reason: reason.USER_CANCEL })
      cancel({ id: 8, reason: reason.USER_CANCEL })
      assert.equal(reopened.loadPreferences().isPaused, false, 'an unrelated cancellation paused the current batch')
      cancel({ id: 7, reason: reason.USER_CANCEL })
      assert.equal(reopened.loadPreferences().isPaused, true)
    })
  } finally {
    env.close()
  }
})

test('large download batches keep unrelated ranks and interrupted recovery keeps live edits', async () => {
  const rdb = createRdbPort()
  const runtime = new Map([
    ['@kit.CoreFileKit', { fileIo: { ...fs, accessSync: fs.existsSync } }],
    ['../i18n/AppStrings', { AppStrings: { get: key => key } }],
    ['../diagnostics/DiagnosticLogger', { DiagnosticLogger: { info() {}, warn() {}, exception() {} } }],
  ])
  const env = fixture(new Map(), runtime, rdb)
  try {
    const context = { filesDir: '/download-batch-scope-test' }
    const { OfflineDownloadQueueStore, prepareOfflineQueueDatabase } = env.load('OfflineDownloadQueueStore')
    const database = await env.load('UserDataDatabase').openUserDataDatabase(context)
    await prepareOfflineQueueDatabase(context)
    const queue = new OfflineDownloadQueueStore(context.filesDir)
    const row = (comicId, chapterId, status, extra = {}) => ({ comicId, chapterId, status,
      requestId: chapterId, pageCount: 3, downloadedPageCount: 0, updatedAt: 1, ...extra })
    const historical = Array.from({ length: 500 }, (_, i) => row('history-' + i, 'done', 'downloaded'))
    queue.restoreSnapshotText(JSON.stringify({ schemaVersion: 1, entries: historical.concat([
      row('interrupted', 'pause', 'downloading'), row('interrupted', 'remove', 'downloading'),
      row('interrupted', 'replace', 'downloading'),
    ]) }))

    let decoded = 0
    const query = database.querySqlSync.bind(database)
    database.querySqlSync = (sql, args) => {
      const result = query(sql, args)
      if (sql.includes('FROM offline_download_tasks')) {
        const next = result.goToNextRow.bind(result)
        result.goToNextRow = () => { const hasRow = next(); if (hasRow) decoded++; return hasRow }
      }
      return result
    }
    const chapters = Array.from({ length: 260 }, (_, i) => ({ id: 'page-' + i, title: 'Chapter ' + i, pages: [],
      pageCount: 3, readingGroup: 'source-catalog', readingOrder: i, continuationEligible: true }))
    const work = { id: 'fresh', title: 'Fresh', chapters: chapters.slice().reverse() }
    assert.equal(queue.requestChapters(work, chapters.map(chapter => chapter.id).reverse()), chapters.length)
    assert.equal(decoded, 0, 'batch enqueue must not load the other 500 tasks')
    assert.deepEqual(queue.loadComicSnapshot(work.id).entries.map(entry => entry.chapterId), chapters.map(chapter => chapter.id))
    assert.equal(queue.addNewEntries([historical[0], row('fresh', 'unique', 'queued'), row('fresh', 'unique', 'queued')]), 1)
    queue.move(work.id, 'page-1', true)
    assert.equal(queue.load()[0].chapterId, 'page-1')
    queue.move(work.id, 'page-1', false)
    const order = queue.load()
    assert.equal(order.at(-1).chapterId, 'page-1')
    assert.deepEqual(order.filter(entry => entry.comicId.startsWith('history-')).map(plain), historical)

    const original = queue.entriesNeedingReconcile()
    const [paused, removed, replaced] = original
    assert.equal(queue.setTasksPaused([paused], true), 1)
    queue.remove(removed.comicId, removed.chapterId)
    queue.remove(replaced.comicId, replaced.chapterId)
    assert.equal(queue.addNewEntries([{ ...replaced, status: 'queued' }]), 1)
    assert.equal(queue.applyReconciledEntries(original, original.map(entry => ({ ...entry, status: 'partial',
      downloadedPageCount: 2, failureReasonCode: 'download_interrupted' }))), 1)
    assert.equal(queue.loadTask(paused).pausedByUser, true)
    assert.equal(queue.loadTask(paused).downloadedPageCount, 2)
    assert.equal(queue.loadTask(removed), undefined)
    assert.equal(queue.loadTask(replaced).status, 'queued')
  } finally { env.close() }
})

test('missing bytes update only the affected download and make it eligible for a new request', async () => {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-download-availability-'))
  const fileIo = { ...fs, accessSync: fs.existsSync, access: async file => fs.existsSync(file),
    statSync: file => typeof file === 'number' ? fs.fstatSync(file) : fs.statSync(file),
    readTextSync: file => fs.readFileSync(file, 'utf8'), listFileSync: file => fs.readdirSync(file),
    listFile: (file, options) => fs.promises.readdir(file, { recursive: options?.recursion }),
    mkdirSync: file => fs.mkdirSync(file, { recursive: true }),
    OpenMode: { READ_ONLY: 0, WRITE_ONLY: 1, CREATE: 2, TRUNC: 4 },
    openSync: (file, mode) => ({ fd: fs.openSync(file, mode ? 'w' : 'r') }),
    closeSync: file => fs.closeSync(file.fd),
    writeSync: (fd, value) => fs.writeSync(fd, typeof value === 'string' ? value : Buffer.from(value)),
    readSync: (fd, value) => fs.readSync(fd, Buffer.from(value), 0, value.byteLength, null),
  }
  const env = fixture(new Map(), new Map([
    ['@kit.CoreFileKit', { fileIo }],
    ['../i18n/AppStrings', { AppStrings: { get: key => key } }],
    ['../diagnostics/DiagnosticLogger', { DiagnosticLogger: { info() {}, warn() {}, exception() {} } }],
  ]))
  try {
    const { OfflineDownloadQueueStore, prepareOfflineQueueDatabase } = env.load('OfflineDownloadQueueStore')
    const { OfflineDownloadStore, createOfflineDownloadFileContentHash } = env.load('OfflineDownloadStore')
    await prepareOfflineQueueDatabase({ filesDir: directory })
    const queue = new OfflineDownloadQueueStore(directory)
    const store = new OfflineDownloadStore(directory)
    const make = chapterId => {
      const saved = store.createManifest('work', chapterId, 1, 'queued', { seriesId: 'work' })
      const file = store.pageFilePath('work', chapterId, 'first', 0, 'jpg')
      fs.writeFileSync(file, Buffer.from([1, 2, 3]))
      const withPage = store.recordPage(saved, { pageId: 'first', pageIndex: 0, localPath: file, size: 3,
        updatedAt: 1, contentHash: createOfflineDownloadFileContentHash(file) })
      return store.saveManifest({ ...withPage, status: 'downloaded' })
    }
    const opened = make('opened'), scanned = make('scanned'), intact = make('intact')
    const initial = [opened, scanned, intact].map(manifest => ({ ...queue.fromManifest(manifest),
      requestId: manifest.chapterId, updatedAt: manifest.updatedAt + 1 }))
    queue.restoreSnapshotText(JSON.stringify({ schemaVersion: 1, entries: initial }))
    fs.unlinkSync(opened.pages[0].localPath)
    fs.unlinkSync(scanned.pages[0].localPath)
    const before = queue.loadTask(initial[0])
    const result = store.validateDownloadedChapter('work', 'opened')
    assert.equal(result.reasonCode, 'pages_missing')
    queue.recordChapterAvailability(before, result)
    assert.equal(queue.loadTask(before).status, 'failed')
    const newChapter = { id: 'opened', title: 'Opened', pages: [], pageCount: 1 }
    assert.equal(queue.requestChapters({ id: 'work', title: 'Work', chapters: [newChapter] }, ['opened']), 1)
    queue.recordChapterAvailability(before, result)
    assert.equal(queue.loadTask(before).status, 'queued')
    const intactBefore = queue.loadTask(initial[2])
    const summary = await queue.recoverFromManifests()
    assert.equal(summary.updatedCount, 1)
    assert.equal(queue.loadTask(initial[1]).status, 'failed')
    assert.deepEqual(queue.loadTask(initial[2]), intactBefore)

    const noManifest = { ...initial[2], chapterId: 'metadata-only' }
    const deferred = { ...noManifest, chapterId: 'paused', status: 'partial', pausedByUser: true,
      failureReasonCode: 'paused' }
    const payload = JSON.stringify({ schemaVersion: 1, entries: initial.concat([noManifest, deferred]) })
    const restoredSnapshot = queue.reconcileSnapshotText(payload) ?? payload
    queue.restoreSnapshotText(restoredSnapshot)
    const restored = new Map(queue.loadComicSnapshot('work').entries.map(entry => [entry.chapterId, entry]))
    assert.equal(restored.get('intact').status, 'downloaded')
    assert.equal(restored.get('scanned').status, 'failed', 'a manifest without image bytes cannot restore a download')
    assert.equal(restored.get('metadata-only').status, 'failed', 'backup metadata alone cannot restore a download')
    assert.equal(restored.get('metadata-only').downloadedPageCount, 0)
    assert.equal(restored.get('metadata-only').pageCount, 1)
    assert.equal(restored.get('paused').status, 'queued')
    assert.equal(restored.get('paused').pausedByUser, true)
    assert.equal(restored.get('paused').downloadedPageCount, 0)

    fs.writeFileSync(scanned.pages[0].localPath, Buffer.from([1, 2, 3]))
    const later = make('copied-back')
    const copiedFiles = new Map()
    for (const file of [store.manifestPath(later.comicId, later.chapterId), later.pages[0].localPath]) {
      copiedFiles.set(file, fs.readFileSync(file))
    }
    fs.rmSync(store.chapterDir(later.comicId, later.chapterId), { recursive: true })
    const indexPath = path.join(env.load('OfflineDownloadStore').offlineDownloadIndexDirectory(directory, directory),
      '.koma-download-index.v1.json')
    const index = JSON.parse(fs.readFileSync(indexPath, 'utf8'))
    delete index.comics.work.chapters['copied-back']
    fs.writeFileSync(indexPath, JSON.stringify(index))
    for (const [file, bytes] of copiedFiles) {
      fs.mkdirSync(path.dirname(file), { recursive: true })
      fs.writeFileSync(file, bytes)
    }
    queue.addNewEntries([{ ...noManifest, chapterId: 'old-ghost' }])
    await queue.recoverFromManifests()
    const rescanned = new Map(queue.loadComicSnapshot('work').entries.map(entry => [entry.chapterId, entry.status]))
    assert.equal(rescanned.get('scanned'), 'downloaded', 'copied-back bytes repair a newer failed queue row')
    assert.equal(rescanned.get('copied-back'), 'downloaded', 'an existing work can gain a chapter outside the cached index')
    assert.equal(rescanned.get('old-ghost'), 'failed', 'rescan checks old backed-up rows even if their manifest is absent')
  } finally {
    env.close()
    fs.rmSync(directory, { recursive: true, force: true })
  }
})

test('Suwayomi uses actual server history order and resumes imported chapters before totals are available', () => {
  const env = fixture(new Map(), new Map([
    ['../sourceRuntime/SourceRuntimeAppRegistry', {}], ['./ChapterListPreferencesStore', {}],
    ['./HostedShelf', {}], ['./SuwayomiSync', {}], ['./OfflineDownloadStore', {}],
    ['../i18n/AppStrings', { AppStrings: { get: key => key, format: key => key } }],
    ['./LibraryFilterStore', { libraryServerSourceFilter: id => id }],
  ]))
  try {
    const { ServerShelfSnapshot } = env.load('SuwayomiShelf')
    const { mergeSuwayomiChapter } = env.load('SuwayomiProgress')
    const { InMemoryReaderSessionStore } = env.load('ReaderSessionStore')
    const shelf = new ServerShelfSnapshot([])
    const row = (id, time, pageCount) => ({
      id, title: 'Work ' + id, source: {name: 'Example'}, sourceId: '1', inLibraryAt: '100',
      chapters: {totalCount: 4}, unreadCount: 3, categories: {nodes: []},
      lastReadChapter: {id: id * 2, name: 'Volume ' + id, lastPageRead: 2,
        pageCount, lastReadAt: String(time), isRead: false, isBookmarked: true}
    })
    shelf.include('suwayomi-test', row(1, 900, 4))
    shelf.include('suwayomi-test', row(2, 970, -1))
    shelf.include('suwayomi-test', row(3, 620, 6))
    shelf.include('suwayomi-test', row(4, 710, 9))
    shelf.finish()
    const key = id => 'suwayomi:suwayomi-test:manga:' + id
    assert.deepEqual(shelf.cards.map(item => item.comicId), [key(2), key(1), key(4)])
    assert.equal(shelf.sessions.getProgress(key(2)).updatedAt, 970000)
    // The server can acknowledge an edit then fail the next full snapshot.
    // Cached selectors and counts must already match the accepted operation.
    const extra = { ...row(5, 1200, 5), source: { name: 'Only here' }, sourceId: '2',
      inLibrary: true, categories: {nodes:[{ id: 5 }, { id: 7 }]}}
    assert.ok(shelf.membership('suwayomi-test', extra, extra))
    assert.equal(shelf.categoryCounts.get(5), 1)
    assert.equal(shelf.categoryCounts.get(7), 1)
    assert.deepEqual(shelf.cards.map(item => item.comicId), [key(5), key(2), key(1)])
    const moved = { ...extra, categories: { nodes: [{id: 7}] } }
    assert.ok(shelf.membership('suwayomi-test', moved))
    assert.equal(shelf.categoryCounts.get(5), 0)
    assert.equal(shelf.categoryCounts.get(7), 1)
    assert.equal(shelf.membership('suwayomi-test', moved), false)
    assert.deepEqual(shelf.sourceChoices.map(x => x.title), ['Example','Only here'])
    assert.ok(shelf.membership('suwayomi-test', { ...moved, inLibrary: false }))
    assert.equal(shelf.categoryCounts.get(7), 0)
    assert.equal(shelf.store.getComicSummary(key(5)), undefined)
    assert.deepEqual(shelf.cards.map(item => item.comicId), [key(2), key(1), key(4)])
    assert.deepEqual(shelf.sourceChoices.map(x => x.title), ['Example'])
    const chapterId = 'suwayomi:suwayomi-test:chapter:4'
    const remote = row(2,970,-1).lastReadChapter
    const state = mergeSuwayomiChapter(key(2), chapterId, remote)
    assert.equal(state.position.totalPages, 0)
    assert.equal(state.position.pageIndex, 2)
    const sessions = new InMemoryReaderSessionStore()
    sessions.getChapterProgress = () => state.position
    const config = { comicId: key(2), chapterId, totalPages: 4 }
    assert.equal(sessions.openPageIndex(config, 'resume'), 2)
    assert.equal(sessions.openPageIndex(config, 'start'), 0)
    assert.equal(sessions.openPageIndex(config, 'end'), 3)
    assert.equal(sessions.openPageIndex({ ...config, totalPages: 2 }, 'resume'), 1)
    assert.equal(mergeSuwayomiChapter(key(2), chapterId, { ...remote, lastPageRead: 1, lastReadAt: '960' }, state), undefined)
    assert.equal(mergeSuwayomiChapter(key(2), chapterId, { ...remote, lastPageRead: 1, lastReadAt: '990' }, state,
      { page: 2 }), undefined)
    assert.equal(mergeSuwayomiChapter(key(2), chapterId, { ...remote, pageCount: 4 }, state).position.progressRatio, 0.75)
    const plan = { ...config, pageUris: ['1','2','3','4'], chapterIds:[chapterId],
      suwayomiResume: mergeSuwayomiChapter(key(2), chapterId,
        { ...remote, pageCount: 4, lastPageRead: 1, lastReadAt: '990' }).position }
    const { cloneReaderSessionConfig } = env.load('ReaderSessionStore')
    const prepared = cloneReaderSessionConfig(plan)
    const firstOpen = new InMemoryReaderSessionStore()
    assert.equal(firstOpen.openPageIndex(prepared, 'resume'), 1)
    assert.equal(firstOpen.getProgress(key(2)), undefined)
    assert.equal(firstOpen.getChapterProgress(key(2), chapterId), undefined)
    assert.equal(firstOpen.openPageIndex({ ...prepared, chapterId: chapterId+'0' }, 'resume'), 0)
    assert.equal(firstOpen.openPageIndex({ ...prepared, comicId: key(4) }, 'resume'), 0)
    assert.equal(sessions.openPageIndex(prepared, 'resume'), 1)
    assert.equal(sessions.openPageIndex(prepared, 'start'), 0)
    assert.equal(sessions.openPageIndex(prepared, 'end'), 3)
    sessions.getChapterProgress = () => ({ ...state.position, updatedAt: 992000 })
    assert.equal(sessions.openPageIndex(prepared, 'resume'), 2)
  } finally { env.close() }
})

test('v24 upgrades atomically, page marks survive retry, private restore and failed writes without changing chapter state', async () => {
  const rdb = createRdbPort()
  const context = { filesDir: '/bookmarks-v24' }
  const reopen = () => fixture(new Map(), new Map(), rdb)
  try {
    const old = await reopen().load('UserDataDatabase').openUserDataDatabase(context)
    old.executeSync('DROP TABLE reader_page_bookmarks')
    old.executeSync("INSERT INTO reader_chapter_states(comic_id,chapter_id,is_read,bookmarked) VALUES ('book','ch',1,1)")
    old.version = 24
    rdb.failNextCommit()
    await assert.rejects(reopen().load('UserDataDatabase').openUserDataDatabase(context), /interrupted/)
    assert.equal(old.version, 24)
    assert.throws(() => old.querySqlSync('SELECT * FROM reader_page_bookmarks'), /no such table/)
    const env = reopen()
    const db = await env.load('UserDataDatabase').openUserDataDatabase(context)
    assert.equal(db.version, 27)
    const { pageBookmarksFor, changePageBookmark } = env.load('PageBookmarkRows')
    const mark = { id: 'm1', comicId: 'book', chapterId: 'ch', chapterTitle: 'Chapter 1', chapterIndex: 0,
      pageKey: 'ch:page:4', sourceIndex: 3, pageCount: 6, pageUrlHash: '', entryPath: '04.png',
      createdAt: 100, updatedAt: 100, note: 'keep' }
    const read = () => plain(pageBookmarksFor(db, 'book', true))
    assert.equal(changePageBookmark(db, mark, false, true, true), false)
    assert.equal(changePageBookmark(db, mark, false, false, false), false)
    assert.deepEqual(read(), [])
    assert(changePageBookmark(db, mark, false, true, false))
    assert.throws(() => changePageBookmark(db, {...mark, id:'duplicate'}, false, true, false), /UNIQUE/)
    db.version = 24 // interruption after DDL commit, before version publication
    await reopen().load('UserDataDatabase').openUserDataDatabase(context)
    assert.deepEqual(read(), [mark])
    db.executeSync('DROP TABLE reader_layout_presets')
    db.version = 25
    rdb.failNextCommit()
    await assert.rejects(reopen().load('UserDataDatabase').openUserDataDatabase(context), /interrupted/)
    assert.equal(db.version, 25)
    assert.throws(() => db.querySqlSync('SELECT * FROM reader_layout_presets'), /no such table/)
    await reopen().load('UserDataDatabase').openUserDataDatabase(context)
    assert.equal(db.version, 27)
    assert.equal(db.querySqlSync('SELECT * FROM reader_layout_presets').rowCount, 0)
    assert.deepEqual(read(), [mark])
    assert.equal(changePageBookmark(db, mark, true, true, true), false)
    assert.equal(changePageBookmark(db, mark, true, false, false), false)
    db.executeSync("UPDATE reader_page_bookmarks SET thumb_path='page-bookmarks/m1.jpg'")
    db.executeSync("INSERT INTO shelf_categories (category_id,is_private) VALUES ('hidden',1)")
    db.executeSync("INSERT INTO shelf_works (comic_id) VALUES ('book')")
    db.executeSync("INSERT INTO shelf_memberships VALUES ('book','hidden',0,0)")
    assert.deepEqual(pageBookmarksFor(db, 'book', false), [])
    assert.equal(read()[0].thumbPath, 'page-bookmarks/m1.jpg')
    const { exportPageBookmarks, restorePageBookmarks } = env.load('BusinessBackupExport')
    const backup = plain(exportPageBookmarks(db))
    assert.deepEqual(backup, [{...mark, privateWork:true}])
    rdb.failNextCommit()
    await assert.rejects(restorePageBookmarks(context, []), /interrupted/)
    assert.equal(read()[0].thumbPath, 'page-bookmarks/m1.jpg')
    await assert.rejects(restorePageBookmarks(context, [{...mark, id:'../bad'}]), /backup_content_invalid/)
    assert.deepEqual(await restorePageBookmarks(context, backup), ['m1'])
    assert.deepEqual(read(), [mark])
    db.executeSync('DELETE FROM shelf_memberships')
    await restorePageBookmarks(context, backup)
    assert.deepEqual(read(), [])
    assert.deepEqual(plain(exportPageBookmarks(db)), backup)
    db.executeSync("INSERT INTO shelf_memberships VALUES ('book','hidden',0,0)")
    assert.deepEqual(read(), [mark])
    assert(changePageBookmark(db, mark, true, true, false))
    assert.deepEqual(read(), [])
    assert(changePageBookmark(db, mark, false, true, false))
    const removed = []
    const library = new (env.load('LibraryRdbStorage').LibraryRdbStorage)(db, ids => removed.push(...ids))
    rdb.failNextCommit()
    await assert.rejects(library.removeLocalWorks(['book']), /interrupted/)
    assert.deepEqual(removed, [])
    assert.deepEqual(read(), [mark])
    await library.removeLocalWorks(['book'])
    assert.deepEqual(removed, ['m1'])
    assert.deepEqual(read(), [])
    const rows = db.querySqlSync("SELECT is_read,bookmarked FROM reader_chapter_states WHERE comic_id='book'")
    assert(rows.goToNextRow())
    assert.deepEqual([rows.getLong(0), rows.getLong(1)], [1,1])
    rows.close()
  } finally { rdb.close() }
})

test('same-device page restore keeps the local image only while its page and privacy still match', async () => {
  const filesDir = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-page-restore-'))
  const context = { filesDir }
  const rdb = createRdbPort()
  try {
    const env = fixture(new Map(), new Map(), rdb)
    const db = await env.load('UserDataDatabase').openUserDataDatabase(context)
    const { putPageBookmark, pageBookmarksFor } = env.load('PageBookmarkRows')
    const { exportPageBookmarks, restorePageBookmarks } = env.load('BusinessBackupExport')
    const thumbPath = 'page-bookmarks/local.jpg'
    fs.mkdirSync(path.join(filesDir, 'page-bookmarks'))
    fs.writeFileSync(path.join(filesDir, thumbPath), Buffer.from([0xff, 0xd8, 0xff, 0xd9]))
    putPageBookmark(db, { id: 'local', comicId: 'book', chapterId: 'ch', chapterTitle: 'One', chapterIndex: 0,
      pageKey: 'ch:page:1', sourceIndex: 0, pageCount: 3, pageUrlHash: '', entryPath: '01.png',
      note: '', createdAt: 1, updatedAt: 1 })
    const link = () => db.executeSync('UPDATE reader_page_bookmarks SET thumb_path=?', [thumbPath])
    const read = () => pageBookmarksFor(db, 'book', true)[0]
    link()
    const backup = plain(exportPageBookmarks(db))
    assert.equal(backup[0].thumbPath, undefined)
    assert.deepEqual(await restorePageBookmarks(context, backup), [])
    assert.equal(read().thumbPath, thumbPath)
    const replaced = { ...backup[0], entryPath: 'replacement.png' }
    assert.deepEqual(await restorePageBookmarks(context, [replaced]), ['local'])
    assert.equal(read().thumbPath, undefined)
    link()
    const before = await env.load('BusinessBackupExport').privateBookmarkWorks(context)
    db.executeSync("INSERT INTO shelf_categories (category_id,is_private) VALUES ('hidden',1)")
    db.executeSync("INSERT INTO shelf_works (comic_id) VALUES ('book')")
    db.executeSync("INSERT INTO shelf_memberships VALUES ('book','hidden',0,0)")
    const hidden = [{ ...replaced, privateWork: true }]
    assert.deepEqual(await restorePageBookmarks(context, hidden, before), ['local'])
    assert.equal(read().thumbPath, undefined)
    link()
    assert.deepEqual(await restorePageBookmarks(context, hidden), [])
    assert.equal(read().thumbPath, thumbPath)
  } finally {
    rdb.close()
    fs.rmSync(filesDir, { recursive: true, force: true })
  }
})

test('page anchors follow stable identities and reject ambiguous, contradictory or shifted positions', () => {
  const env = fixture()
  try {
    const { pageAnchors, resolvePageBookmark } = env.load('PageBookmark')
    const url = 'https://example.invalid/image?token=test&page='
    const pages = (pageIds, pageUris) => pageAnchors({chapterId:'u', pageIds, pageUris})
    const resolve = (original, next) => resolvePageBookmark({...original[1], sourceIndex:1, pageCount:original.length}, next)
    const original = pages(['a','b'], [url,url])
    assert.equal(resolve(original, pages(['b','a'], [url,url])), 0)
    assert.equal(resolve(original, pages(['b','a'], [url+'4',url])), 0)
    assert(!JSON.stringify(original).includes('token='))
    for (const id of ['u:page:2','u-page-2','u:1']) {
      const a = pages(['u:0',id], [url+'1',url+'4'])
      assert.equal(resolve(a, pages(['u:0',id,'u:2'], [url+'1',url+'7',url+'4'])), 2)
      assert.equal(resolve(a, pages(['u:0',id], [url+'1',url+'7'])), -1)
      assert.equal(resolve(a, pages(['u:0',id], [url+'4',url+'4'])), -1)
      const fallback = pages(['u:0',id], ['',''])
      assert.equal(resolve(fallback, fallback), 1)
      assert.equal(resolve(fallback, fallback.concat(fallback[0])), -1)
    }
    const local = pages([], ['/private/a.jpg', '/private/b.jpg'])
    assert.equal(resolve(local, local), 1)
    assert.equal(resolve(local, pages([], ['/private/a.jpg', '/other/b.jpg'])), -1)
    assert(!JSON.stringify(local).includes('/private/'))
    const zip = names => pages([], names.map(n => 'koma-zip-page://archive/'+encodeURIComponent('c/'+n+'.jpg')))
    assert.equal(resolve(zip(['a','b']), zip(['a','x','b'])), 2)
    assert.equal(resolve(zip(['a','b']), zip(['a','x'])), -1)
    assert.equal(resolve([original[0],{...original[1],dhash:'aaa'}], [{...original[1],dhash:'bbb'}]), -1)
  } finally { env.close() }
})

test('page bookmark batch deletion respects access, rolls back and removes only committed JPEGs', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-marks-'))
  const env = fixture(new Map(), new Map([['@kit.CoreFileKit', { fileIo: { ...fs, accessSync: fs.existsSync } }]]))
  try {
    const db = await env.load('UserDataDatabase').openUserDataDatabase({ filesDir: dir })
    const { removePageBookmarks, putPageBookmark, pageBookmarksFor } = env.load('PageBookmarkRows')
    fs.mkdirSync(path.join(dir, 'page-bookmarks'))
    const names = ['one.jpg', 'two.v2.jpg', 'keep.v2.jpg']
    for (const [index, name] of names.entries()) {
      putPageBookmark(db, { id:name.split('.')[0], comicId:'book', chapterId:'ch', chapterTitle:'A', chapterIndex:0,
        sourceIndex:index, pageCount:3, pageKey:name, pageUrlHash:'', entryPath:'', note:'', createdAt:1, updatedAt:1 },
        false, 'page-bookmarks/' + name)
      fs.writeFileSync(path.join(dir, 'page-bookmarks', name), name)
    }
    for (const extra of ['one.v2.jpg', 'one.v3.jpg']) {
      fs.writeFileSync(path.join(dir, 'page-bookmarks', extra), extra)
      names.push(extra)
    }
    const read = () => pageBookmarksFor(db, 'book', true)
    const marks = read().filter(row => row.id !== 'keep')
    const remove = (access, incognito) => removePageBookmarks(db, dir, 'book', marks, access, incognito)
    assert.equal(remove(true, true), false)
    assert.equal(remove(false, false), false)
    assert.throws(() => removePageBookmarks(db, dir, 'book', [marks[0], {...marks[1], comicId:'other'}], true, false))
    env.failNextCommit()
    assert.throws(() => remove(true, false), /interrupted/)
    assert.equal(read().length, 3)
    assert.deepEqual(fs.readdirSync(path.join(dir, 'page-bookmarks')).sort(), names.slice().sort())
    assert.equal(remove(true, false), true)
    assert.deepEqual(read().map(row => row.id), ['keep'])
    assert.deepEqual(fs.readdirSync(path.join(dir, 'page-bookmarks')), ['keep.v2.jpg'])
  } finally { env.close(); fs.rmSync(dir, { recursive:true, force:true }) }
})

test('page bookmark thumbnail upgrades legacy JPEGs with bounded crop and high quality filtering', async () => {
  let original = {width:4000,height:6000}, fail = false
  const calls = [], released = [], files = new Set(['/test/page-bookmarks/id.jpg'])
  const resource = (name, methods) => ({...methods, release: async () => released.push(name)})
  const image = {
    AntiAliasingLevel:{ HIGH:3, MEDIUM:2 }, CropAndScaleStrategy:{ CROP_FIRST:1 },
    createImageSource: () => resource('source', {
      getImageInfo: async () => ({size: original}),
      createPixelMap: async ({desiredSize,desiredRegion}) => {
        calls.push([desiredRegion,desiredSize])
        return resource('decoded', {
          getImageInfoSync: () => ({size:desiredSize}),
          createScaledPixelMap: async (x,y,level) => {
            calls.push([x*desiredSize.width,y*desiredSize.height,level])
            return resource('scaled', {})
          },
        })
      },
    }),
    createImagePacker: () => resource('packer', {packToData: async (_, options) => {
      calls.push(options.quality)
      if (fail) throw Error('encode')
      return new ArrayBuffer(50000)
    }}),
  }
  const fileIo = { accessSync: name => files.has(name), statSync: name => ({isFile:()=>files.has(name),size:1}),
    open: async () => ({fd:1}), close: async () => {}, OpenMode:{}, mkdirSync() {},
    write: async (_, data) => data.byteLength, renameSync: (_, name) => files.add(name), unlinkSync: name => files.delete(name) }
  const env = fixture(new Map(), new Map([['@kit.CoreFileKit',{fileIo}], ['@kit.ImageKit',{image}],
    ['@kit.ArkTS',{util:{generateRandomUUID:()=> 'tmp'}}]]))
  try {
    const { fillBookmarkImage } = env.load('../readerLab/PageBookmarkThumbnail')
    const mark = {id:'id',thumbPath:'page-bookmarks/id.jpg'}
    const db = {querySqlSync:()=>({goToNextRow:()=>true,close(){}}),executeSync:(_,args)=> { mark.thumbPath=args[0] }}
    const fill = (allowed=true) => fillBookmarkImage(db,'/test',mark,'/original',()=>allowed)
    // A full-size legacy JPEG may already have lost both edges. Upgrade by URI.
    assert.equal(await fill(false), false)
    assert.deepEqual(calls, [])
    fail = true
    assert.equal(await fill(), false)
    assert.deepEqual(released.slice(-4), ['packer','scaled','decoded','source'])
    assert(files.has('/test/page-bookmarks/id.jpg'))
    fail = false
    calls.length = 0
    assert(await fill())
    assert.deepEqual(calls, [[{x:0,y:333,size:{width:4000,height:5333}},{width:1080,height:1440}],[480,640,3],85])
    assert.equal(files.has('/test/page-bookmarks/id.jpg'), false)
    assert.equal(mark.thumbPath, 'page-bookmarks/id.v3.jpg')
    assert(files.has('/test/' + mark.thumbPath))
    const { matchesBookmarkImage } = env.load('PageBookmarkFiles')
    for (const [width,height,regionHeight,decodedWidth,decodedHeight,outWidth,outHeight] of [
      [2880,1440,1440,1440,720,480,240],
      [960,960,960,960,960,480,480],
      [900,1200,1200,900,1200,480,640],
      [900,2400,1200,900,1200,480,640],
    ]) {
      files.clear()
      calls.length = 0
      original = {width,height}
      mark.thumbPath = 'page-bookmarks/id.v2.jpg'
      assert(matchesBookmarkImage(mark.id, mark.thumbPath))
      files.add('/test/' + mark.thumbPath)
      assert(await fill())
      assert.deepEqual(calls, [[{x:0,y:0,size:{width,height:regionHeight}},
        {width:decodedWidth,height:decodedHeight}], [outWidth,outHeight,3],85])
      assert.equal(mark.thumbPath, 'page-bookmarks/id.v3.jpg')
      assert(matchesBookmarkImage(mark.id, mark.thumbPath))
      assert.deepEqual([...files], ['/test/' + mark.thumbPath])
    }
    files.clear()
    calls.length = 0
    original = {width:240,height:320}
    assert(await fill())
    assert.equal(await fill(), false)
    assert.deepEqual(calls, [[{x:0,y:0,size:original},original],85])
  } finally { env.close() }
})
