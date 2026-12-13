const assert = require('node:assert/strict')
const { readFileSync } = require('node:fs')
const { resolve } = require('node:path')

// Use the installed compiler; no generated source or dependency installation.
let ts
for (const candidate of [process.env.KOMA_TYPESCRIPT_PATH, 'typescript',
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript']) {
  if (!candidate) continue
  try { ts = require(candidate); break } catch (_) {}
}
assert.ok(ts, 'Provide TypeScript via KOMA_TYPESCRIPT_PATH or the installed DevEco SDK')
const root = resolve(__dirname, '..')
const source = (name) => readFileSync(resolve(root, `entry/src/main/ets/model/${name}.ets`), 'utf8')
const { createRdbPort, createRdbModelLoader } = require('./user_data_rdb_fixture.cjs')
const rdb = createRdbPort()
let historyReadGate
let historyReads = 0
const stores = new Map()
const arkData = { preferences: { getPreferences: async (_context, name) => {
  if (!stores.has(name)) stores.set(name, new Map())
  const data = stores.get(name)
  return {
    has: async (key) => data.has(key),
    delete: async (key) => data.delete(key),
    get: async (key, fallback) => data.has(key) ? data.get(key) : fallback,
    getAll: async () => Object.fromEntries(data),
    put: async (key, value) => { data.set(key, value) },
    flush: async () => {},
  }
} } }

function compile(text, dependencies) {
  const DiagnosticLogger = { debug() {}, info() {}, warn() {}, error() {}, exception() {} }
  dependencies = { DiagnosticLogger, '../diagnostics/DiagnosticLogger': { DiagnosticLogger }, ...dependencies }
  const { outputText } = ts.transpileModule(text, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  })
  const module = { exports: {} }
  const load = (name) => {
    assert.ok(Object.hasOwn(dependencies, name), `Unexpected dependency: ${name}`)
    return dependencies[name]
  }
  new Function('require', 'module', 'exports', outputText)(load, module, module.exports)
  return module.exports
}

// Compile the actual service helpers without loading platform network providers.
const serviceFile = ts.createSourceFile('LibraryUpdateService.ts', source('LibraryUpdateService'),
  ts.ScriptTarget.Latest, true, ts.ScriptKind.TS)
const helperNames = ['countLibraryUpdateNewChapters', 'summarizeLibraryUpdateProviders', 'safeLibraryUpdateFailureCode']
const helperNodes = serviceFile.statements.filter((node) => helperNames.includes(node.name?.text))
assert.equal(helperNodes.length, helperNames.length)
const service = compile(helperNodes.map((node) => node.getText(serviceFile)).join('\n') +
  '\nexport { safeLibraryUpdateFailureCode }', {})
const strings = { AppStrings: { get: (key) => key, format: (key,...args) => key+':'+args.join(',') } }
const prefs = compile(source('LibraryUpdatePreferencesStore'), {
  '@kit.ArkData': arkData, '../i18n/AppStrings': strings,
})
const loadRdb = createRdbModelLoader(ts, {
  '@kit.ArkData': { ...arkData, relationalStore: rdb.relationalStore },
  '@kit.CoreFileKit': { fileIo: { accessSync: () => false } },
  '@kit.ArkTS': {}, '@kit.CryptoArchitectureKit': {},
  '../sourceRuntime/SourceSubscriptionStorage': {},
})
const automationPolicy = compile(source('LibraryAutomationPolicy'), {
  './ReaderChapterSequence': loadRdb('model/ReaderChapterSequence'),
  './ComicReleaseSchedule': compile(source('ComicReleaseSchedule'), {}),
})
const chapterUpdates = compile(source('LibraryChapterUpdates'), { './LibraryAutomationPolicy': automationPolicy })
const publishedNotifications=[]
const constants = compile(readFileSync(resolve(root, 'entry/src/main/ets/common/Constants.ets'), 'utf8'),
  { '../i18n/AppStrings': strings, '../membership/MembershipBuild': { MEMBERSHIP_ENABLED: false } })
const result = compile(source('LibraryUpdateResultStore'), {
  './MigratedPreferenceRecords': loadRdb('model/MigratedPreferenceRecords'),
  './UserDataDatabase': loadRdb('model/UserDataDatabase'),
  './LibraryUpdateReportRows': loadRdb('model/LibraryUpdateReportRows'),
  './UserKeyedRecords': loadRdb('model/UserKeyedRecords'),
  '../diagnostics/DiagnosticLogger': { DiagnosticLogger: { warn() {}, exception() {} } },
  '@kit.PerformanceAnalysisKit': { hiTraceMeter: { startTrace() {}, finishTrace() {} } },
  '@kit.ArkTS': { taskpool: { execute: async (worker, ...args) => {
    historyReads++
    const value = await worker(...args)
    if (historyReadGate) {
      const gate = historyReadGate
      historyReadGate = undefined
      gate.started()
      await gate.promise
    }
    return value
  } } },
  '@kit.AbilityKit': { wantAgent: { getWantAgent:async options=>options,OperationType:{START_ABILITY:0},WantAgentFlags:{UPDATE_PRESENT_FLAG:0} } }, '@kit.ArkData': arkData,
  '@kit.NotificationKit': {notificationManager:{isNotificationEnabled:async()=>true,SlotType:{CONTENT_INFORMATION:0},ContentType:{NOTIFICATION_CONTENT_BASIC_TEXT:0},publish:async request=>{publishedNotifications.push(request)}}},
  './LibraryChapterUpdates': chapterUpdates,
  './LibraryUpdateService': service, './LibraryUpdatePreferencesStore': prefs,
  '../common/Constants': constants, '../i18n/AppStrings': strings,
})

const failureNotice={checkedAt:1,totalCount:4,updatedCount:0,unchangedCount:0,skippedCount:0,failedCount:4,
  results:[{status:'failed',message:'unknown'}]}
assert.equal(result.formatLibraryUpdateNotificationSummary(failureNotice), 'library_update_summary_counts:0,0,4')
assert.deepEqual(result.createLibraryUpdateNotificationSummary(failureNotice).failureCodes,['unknown'])

const checkedAt = 1800000000000
function summary(statuses, time = checkedAt) {
  const results = statuses.map((status, index) => ({
    comicId: `comic-${index}`, providerKind: 'source_runtime', sourceKey: 'source:fixture',
    status, previousChapterCount: 4, newChapterCount: status === 'updated' ? 5 : 4,
    message: status === 'failed' ? 'network_error' : 'checked',
  }))
  return {
    checkedAt: time, totalCount: results.length,
    updatedCount: statuses.filter((s) => s === 'updated').length,
    unchangedCount: statuses.filter((s) => s === 'unchanged').length,
    skippedCount: statuses.filter((s) => s === 'skipped').length,
    failedCount: statuses.filter((s) => s === 'failed').length,
    results, providerSummaries: service.summarizeLibraryUpdateProviders(results),
  }
}

const numericChapterIdentity = { workPrefix: '/comic/', workSuffix: '.html', chapterPrefix: '/comic/',
  chapterSeparator: '/', chapterSuffix: '.html', encodedLegacy: { prefix: '/go/', separator: '-', hexSuffixLength: 10 } }
const titleChapterIdentity = { workPrefix: 'manga:', chapterPrefix: 'chapter:', chapterSeparator: ':', titleSeparator: '#' }

function checkChapterIdentityProtection() {
  const { reconcileSourceChapterIdentity: resolve, sourceChapterForRetainedIdentity: resume } =
    compile(source('SourceChapterIdentity'), {})
  const reconcile = (comic, work, incoming, protectedIds) =>
    resolve(comic, work, incoming, () => protectedIds, numericChapterIdentity)
  const oldId = '/go/' + Buffer.from('9330-123-0123456789').toString('base64url')
  const currentId = '/comic/9330/123.html'
  const old = { id: oldId, pages: [{ id: 'page-1', uri: 'file://kept-page' }], pageCount: 1 }
  const emptyDuplicate = { id: currentId, pages: [], pageCount: 0 }
  const comic = { id: 'identity-fixture', sourceRuntimeId: 'com.mh1234.koma',
    chapters: [old, emptyDuplicate] }
  const incoming = [{ id: currentId, title: 'chapter', sourcePath: 'original-request-path' }]
  const before = JSON.stringify({ comic, incoming })
  const merged = reconcile(comic, '/comic/9330.html', incoming, new Set())
  assert.deepEqual(merged.removedDuplicateIds, [currentId])
  assert.deepEqual(merged.storedChapters, [old])
  assert.equal(merged.storedChapters[0], old, 'preserve the original chapter and cached pages')
  assert.equal(merged.chapters[0].id, oldId)
  assert.equal(merged.chapters[0].sourcePath, incoming[0].sourcePath)
  assert.equal(JSON.stringify({ comic, incoming }), before, 'do not mutate either input')
  for (const references of [undefined, new Set([currentId])]) {
    assert.deepEqual(reconcile(comic, '/comic/9330.html', incoming, references).storedChapters,
      comic.chapters, 'unknown or referenced duplicates must remain')
  }
  const populated = { ...comic, chapters: [old, { ...emptyDuplicate, pageCount: 2 }] }
  assert.equal(resolve(populated, '/comic/9330.html', incoming,
    () => assert.fail('A populated chapter cannot be removed and requires no storage probe'),
    numericChapterIdentity).storedChapters.length, 2)
  const ambiguous = { ...comic, chapters: [...comic.chapters,
    { ...old, id: '/go/' + Buffer.from('9330-123-abcdef0123').toString('base64url') }] }
  assert.deepEqual(reconcile(ambiguous, '/comic/9330.html', incoming, new Set()).removedDuplicateIds, [])
  assert.deepEqual(resolve({ ...comic, sourceRuntimeId: 'other-source' }, '/comic/9330.html',
    incoming, undefined).removedDuplicateIds, [])
  assert.equal(resume(numericChapterIdentity, '/comic/9330.html', oldId, incoming).id, oldId)
  assert.equal(resume(numericChapterIdentity, '/comic/9330.html', oldId,
    [{ ...incoming[0], id: '/comic/9999/123.html' }]), undefined)
}

function checkBaoziChapterIdentityProtection() {
  const { reconcileSourceChapterIdentity: resolve, sourceChapterForRetainedIdentity: resume } =
    compile(source('SourceChapterIdentity'), {})
  const reconcile = (comic, work, incoming) => resolve(comic, work, incoming, undefined, titleChapterIdentity)
  const sourceId = 'online.baozimh.koma'
  const mangaId = 'manga:fixture'
  const id = 'chapter:fixture:7'
  const title = '第７话 "名字\\#"'
  const titled = `${id}#${title}`
  const kept = { id, title, isRead: true, pages: [{ id: 'page-1' }], pageCount: 1 }
  const comic = { sourceRuntimeId: sourceId, chapters: [kept] }
  const remote = [{ id: titled, title }, { id: `${id}#第８话`, title: '第８话' }]
  const before = JSON.stringify({ comic, remote })
  const enabled = reconcile(comic, mangaId, remote)
  assert.deepEqual(enabled.chapters.map((row) => row.id), [id, remote[1].id])
  assert.equal(enabled.storedChapters[0], kept, 'keep read state and downloaded page ownership')
  assert.equal(JSON.stringify({ comic, remote }), before, 'identity preparation never writes a partial result')
  const disabled = reconcile({ ...comic, chapters: [{ ...kept, id: titled }] }, mangaId, [{ id, title }])
  assert.equal(disabled.chapters[0].id, titled, 'switching off retains the persisted title identity')
  for (const rows of [
    [{ id: `${id}#different`, title: 'different' }],
    [{ id: titled, title }, { id: `${id}#other`, title }],
  ]) assert.throws(() => reconcile(comic, mangaId, rows), /source_chapter_identity_ambiguous/)
  const titleComic = { ...comic, chapters: [{ ...kept, id: titled }] }
  assert.throws(() => reconcile(titleComic, mangaId,
    [{ id, title }, { id, title: 'different' }]), /source_chapter_identity_ambiguous/,
  'switching off cannot collapse distinct chapter rows')
  assert.equal(reconcile({ ...comic, chapters: [] }, mangaId, remote).chapters, remote,
    'first load keeps the full source catalog')
  assert.equal(resume(titleChapterIdentity, mangaId, titled, [{ id, title }]).id, titled)
  assert.equal(resume(titleChapterIdentity, mangaId, id, [{ id: titled, title }]), undefined,
    'an orphaned legacy history ID has no title and cannot be guessed')
  assert.equal(resume(titleChapterIdentity, mangaId, titled, [{ id, title }, { id, title: 'different' }]), undefined)
  const opaque = 'chapter:fixture:slot-A'
  assert.equal(reconcile({ ...comic, chapters: [{ ...kept, id: opaque }] }, mangaId,
    [{ id: `${opaque}#${title}`, title }]).chapters[0].id, opaque)
}

async function checkBaoziUpdateFailure() {
  const identity = compile(source('SourceChapterIdentity'), {})
  const models = compile(source('ComicModels'), {})
  const owner = serviceFile.statements.find((node) => ts.isClassDeclaration(node) &&
    node.name?.text === 'LibraryUpdateService')
  const method = owner.members.find((node) => node.name?.text === 'checkSourceRuntimeComic')
  const publication = serviceFile.statements.find((node) => node.name?.text === 'applySourcePublicationMetadata')
  let conflictObserved = false
  const { Update } = compile(`const { sourceMangaIdFromComic, sourceRuntimeEntryEnabled,
    reconcileSourceChapterIdentity, providerKindForComic, sourceKeyForComic,
    safeLibraryUpdateFailureCode, appSourceSettingsStore, sameComicIdentity,
    copyComicShell, setCompleteSourceChapterCatalog, assignComicSourceCover, enrichSourceChapterMetadata,
    MangaStatus, AppStrings } = require('fixture');
    ${publication.getText(serviceFile)}
    export class Update { ${method.getText(serviceFile)} }`, { fixture: {
    ...models, ...strings,
    ...compile(source('SourceChapterMetadata'), {}), MangaStatus: { UNKNOWN: 'unknown' },
    appSourceSettingsStore: { revisionForSource: () => '0', loadForSource: () => ({}) },
    sourceMangaIdFromComic: () => 'manga:fixture', sourceRuntimeEntryEnabled: () => true,
    reconcileSourceChapterIdentity: (...args) => {
      try { return identity.reconcileSourceChapterIdentity(...args) }
      catch (error) { conflictObserved = error.message === 'source_chapter_identity_ambiguous'; throw error }
    },
    providerKindForComic: () => 'source_runtime', sourceKeyForComic: () => 'source:fixture',
    safeLibraryUpdateFailureCode: service.safeLibraryUpdateFailureCode,
  } })
  const kept = { id: 'chapter:fixture:7', title: '第7话', isRead: true, index: 0, sortKey: '0', pages: [{ id: 'page-1' }] }
  const comic = { id: 'saved', sourceRuntimeId: 'online.baozimh.koma', chapters: [kept], chapterCount: 1,
    coverUri: 'file:///selected', customCoverUri: 'file:///selected', sourceCoverUri: 'https://fixture.invalid/old.jpg',
    subtitle: 'Old summary', sourceMetadata: { status: 'ongoing', sharedChapterIds: [kept.id] } }
  const update = new Update()
  const entry = { enabled: true, websitePolicy: { chapterIdentity: titleChapterIdentity } }
  let writes = 0
  let current = comic
  update.sourceRegistry = { lookup: () => ({ ok: true, entry }) }
  update.libraryStore = { getComic: () => current, upsertComic: (next) => { writes++; current = next } }
  const detail = { status: 'completed', description: 'New summary', coverUrl: 'https://fixture.invalid/new.jpg' }
  const check = (work) => update.checkSourceRuntimeComic(work, 1, (next, live) => {
    assert.equal(live, current)
    update.libraryStore.upsertComic(next)
  })
  update.fetchSourceRuntimeDetail = async () => ({ detail })
  update.fetchSourceRuntimeChapters = async () => [{ id: kept.id + '#different', title: 'different' }]
  const before = JSON.stringify(comic)
  const result = await check(comic)
  assert.equal(result.status, 'failed')
  assert.equal(result.newChapterCount, 1)
  assert.equal(conflictObserved, true)
  assert.equal(writes, 0, 'a failed whole-catalog match cannot publish a partial library update')
  assert.equal(JSON.stringify(comic), before)

  update.fetchSourceRuntimeChapters = async () => [{ id: kept.id, title: kept.title }]
  update.refreshWorkInfo = false
  const statusOnly = await check(comic)
  assert.equal(statusOnly.status, 'unchanged')
  assert.equal(statusOnly.metadataChanged, true)
  assert.equal(current.sourceMetadata.status, 'completed')
  assert.equal(current.subtitle, 'Old summary')
  assert.equal(current.sourceCoverUri, 'https://fixture.invalid/old.jpg')

  update.refreshWorkInfo = true
  const full = await check(current)
  assert.equal(full.status, 'unchanged')
  assert.equal(full.metadataChanged, true)
  assert.equal(current.coverUri, 'file:///selected')
  assert.equal(current.sourceCoverUri, detail.coverUrl)
  assert.equal(current.subtitle, detail.description)
  assert.deepEqual(current.chapters[0].pages, kept.pages)

  update.fetchSourceRuntimeDetail = async () => ({ detail: { status: 'unknown', description: '', coverUrl: '' } })
  const incomplete = await check(current)
  assert.equal(incomplete.metadataChanged, false)
  assert.equal(current.sourceMetadata.status, 'completed')

  const removed = current
  update.skippedResult = () => ({ status: 'skipped' })
  update.fetchSourceRuntimeDetail = async () => { current = undefined; return { detail } }
  assert.equal((await check(removed)).status, 'skipped')
  assert.equal(current, undefined, 'an in-flight update must not recreate a removed favorite')
}

async function main() {
  const launchRoute = () => publishedNotifications.at(-1).wantAgent.wants[0].parameters[constants.KOMA_LAUNCH_ROUTE_PARAM]
  assert.equal((await result.publishLibraryUpdateNotification(failureNotice)).delivered,true)
  assert.equal(publishedNotifications.at(-1).content.normal.text,'library_update_summary_counts:0,0,4')
  assert.equal(launchRoute(), constants.KOMA_LAUNCH_ROUTE_LIBRARY_UPDATES)
  await result.publishLibraryUpdateFailureNotification(1,'unknown')
  assert.equal(publishedNotifications.at(-1).content.normal.text,'library_updates_check_failed')
  assert.equal(launchRoute(), constants.KOMA_LAUNCH_ROUTE_LIBRARY_UPDATES)
  const update = summary(['updated', 'failed'])
  assert.equal((await result.publishLibraryUpdateNotification(update)).delivered, true)
  assert.equal(launchRoute(), constants.KOMA_LAUNCH_ROUTE_LIBRARY_UPDATES)
  const mixedCheck = summary(['updated', 'failed', 'unchanged', 'skipped'])
  const mixedJob = result.completedLibraryUpdateJobSnapshot(mixedCheck)
  assert.deepEqual(result.libraryUpdateFailureDetails(mixedCheck, mixedJob).results
    .map(row => [row.comicId, row.message]), [[mixedCheck.results[1].comicId, 'network_error']])
  assert.deepEqual(result.libraryUpdateFailureDetails(mixedCheck, {
    state: 'backed-off', updatedAt: mixedCheck.checkedAt + 1, failureCode: 'network_error',
  }), { results: [], checkFailureCode: 'network_error' })
  assert.deepEqual(result.libraryUpdateFailureDetails(mixedCheck, result.completedLibraryUpdateJobSnapshot(
    summary(['unchanged'], mixedCheck.checkedAt + 1))).results, [])
  checkChapterIdentityProtection()
  checkBaoziChapterIdentityProtection()
  await checkBaoziUpdateFailure()
  const cases = [
    [[], 'no-eligible', 'success'],
    [['skipped'], 'no-eligible', 'success'],
    [['failed'], 'all-failed', 'failed'],
    [['failed', 'skipped'], 'all-failed', 'failed'],
    [['failed', 'unchanged'], 'partial-failure', 'failed'],
    [['failed', 'updated'], 'partial-failure', 'failed'],
    [['updated', 'unchanged'], 'updated', 'success'],
    [['unchanged', 'skipped'], 'unchanged', 'success'],
  ]
  const store = new result.LibraryUpdateResultStore({})
  for (const [statuses, outcome, state] of cases) {
    const current = summary(statuses)
    assert.equal(result.classifyLibraryUpdateSummary(current), outcome)
    const snapshot = result.completedLibraryUpdateJobSnapshot(current, checkedAt - 100)
    assert.equal(snapshot.state, state)
    assert.equal(snapshot.startedAt, checkedAt - 100)
    const restored = result.hydrateLibraryUpdateJobSnapshotFromJson(result.serializeLibraryUpdateJobSnapshot(snapshot))
    assert.equal(restored.state, state)
    assert.equal(result.classifyLibraryUpdateSummary(restored.summary), outcome)
    assert.equal(restored.failureCode, snapshot.failureCode)
    await store.save(current)
    const cold = new result.LibraryUpdateResultStore({})
    assert.equal((await cold.loadJobSnapshot()).state, state)
    assert.equal(result.classifyLibraryUpdateSummary(await cold.load()), outcome)
  }

  const failed = summary(['failed', 'skipped'])
  const delayed = result.completedLibraryUpdateJobSnapshot(failed, checkedAt, checkedAt + 3600000)
  assert.equal(delayed.state, 'backed-off')
  assert.equal(delayed.failureCode, 'all_failed')
  assert.equal(result.completedLibraryUpdateJobSnapshot(failed, checkedAt, checkedAt).state, 'failed')
  await store.save(failed, delayed)
  assert.equal((await store.loadJobSnapshot()).state, 'backed-off')
  await store.saveJobSnapshot(delayed)
  assert.equal((await store.load()).failedCount, 1, 'same-run failure details survive')
  const partial = result.completedLibraryUpdateJobSnapshot(summary(['failed', 'updated']))
  await store.saveJobSnapshot(partial)
  assert.equal((await store.loadJobSnapshot()).failureCode, 'partial_failure')
  assert.equal((await store.load()).updatedCount, 1, 'partial success details survive')
  await store.saveJobSnapshot(result.createLibraryUpdateJobSnapshot('failed', checkedAt + 1))
  assert.equal(await store.load(), undefined, 'a failure without a summary invalidates the old result')

  const preferenceStore = new prefs.LibraryUpdatePreferencesStore({})
  await preferenceStore.saveAutoCheckEnabled(true)
  for (let attempt = 1; attempt <= 2; attempt += 1) {
    await preferenceStore.saveLastSummary(checkedAt, 2, 0, 0, 1, 1)
    const cold = await new prefs.LibraryUpdatePreferencesStore({}).load()
    assert.equal(cold.failureCount, attempt)
    assert.equal(cold.lastFailureCode, 'all_failed')
    assert.equal(cold.lastSummaryFailedCount, 1)
    assert.equal(cold.lastSummarySkippedCount, 1)
    assert.equal(prefs.getLibraryUpdateBackoffHours(cold), attempt)
    assert.ok(prefs.getLibraryUpdateNextDueAt(cold) > checkedAt + 24 * 3600000)
  }
  await preferenceStore.saveLastSummary(checkedAt + 1, 2, 1, 1, 0, 1)
  const recovered = await new prefs.LibraryUpdatePreferencesStore({}).load()
  assert.equal(recovered.failureCount, 0)
  assert.equal(recovered.lastFailureCode, undefined)
  assert.equal(recovered.lastSummaryFailedCount, 1)
  await preferenceStore.saveLastSummary(checkedAt + 2, 1, 0, 0, 0, 0)
  assert.equal((await preferenceStore.load()).failureCount, 0)
  // Updates use exact ID additions, including same-size replacement and
  // reverse display order, rather than the difference between chapter counts.
  const before = new Map([['book',new Set(['old','kept'])]])
  const comics = [{id:'book',chapters:[{id:'new'},{id:'kept'}]}]
  const updateSummary = {...summary(['updated']),results:[{...summary(['updated']).results[0],comicId:'book'}]}
  const received = chapterUpdates.collectLibraryChapterUpdates(comics,updateSummary,before)
  assert.deepEqual(received,[{comicId:'book',chapterId:'new',discoveredAt:checkedAt}])
  assert.deepEqual(chapterUpdates.collectLibraryChapterUpdates(comics,updateSummary,new Map()),[])
  assert.deepEqual(chapterUpdates.collectLibraryChapterUpdates(comics,{...updateSummary,
    results:[{...updateSummary.results[0],status:'unchanged'}]},before),[])
  await store.save(updateSummary,undefined,received)
  await store.save(summary(['unchanged'],checkedAt+1))
  chapterUpdates.setCachedLibraryChapterUpdates(undefined)
  assert.deepEqual(await new result.LibraryUpdateResultStore({}).loadChapterUpdates(),received)
  await store.save(updateSummary,undefined,[{...received[0],discoveredAt:checkedAt+10}])
  assert.deepEqual(await store.loadChapterUpdates(),received,'Repeated updates retain first discovery time')
  rdb.failNextCommit('disk flush failed')
  await assert.rejects(store.save(updateSummary,undefined,[{comicId:'book',chapterId:'later',discoveredAt:checkedAt+20}]),/disk flush/)
  chapterUpdates.setCachedLibraryChapterUpdates(undefined)
  assert.deepEqual(await new result.LibraryUpdateResultStore({}).loadChapterUpdates(),received,'Failed save restores previous history')
  // A pending old read must not repopulate history after backup restore.
  chapterUpdates.setCachedLibraryChapterUpdates(undefined)
  let unblock, started
  const readStarted=new Promise(resolve=>{started=resolve})
  historyReadGate={started,promise:new Promise(resolve=>{unblock=resolve})}
  const beforeRead = historyReads
  const staleRead = store.loadChapterUpdates()
  const sameRead = new result.LibraryUpdateResultStore({}).loadChapterUpdates()
  await readStarted
  assert.equal(historyReads, beforeRead + 1, 'Concurrent cold consumers must share one history read')
  const restored=[{comicId:'restored',chapterId:'restored-chapter',discoveredAt:checkedAt+100}]
  const { MigratedPreferenceRecords, orderedPreferenceRecords } = loadRdb('model/MigratedPreferenceRecords')
  await new MigratedPreferenceRecords(result.LIBRARY_UPDATE_RESULT_STORE_NAME,
    'libraryUpdate.chapterUpdatesJson', [], orderedPreferenceRecords(['comicId', 'chapterId']))
    .restoreBackupValue({}, JSON.stringify(restored))
  chapterUpdates.setCachedLibraryChapterUpdates(undefined);unblock()
  assert.deepEqual(await staleRead,restored)
  assert.deepEqual(await sameRead, restored)
  // A restored history need not be in discovery-time order. The shelf and
  // badge need the maxima, while opening Updates still needs the original list.
  const history = Array.from({ length: 512 }, (_, i) => ({
    comicId: 'book-' + (i % 2), chapterId: String(i), discoveredAt: checkedAt + i,
  }))
  await new MigratedPreferenceRecords(result.LIBRARY_UPDATE_RESULT_STORE_NAME,
    'libraryUpdate.chapterUpdatesJson', [], orderedPreferenceRecords(['comicId', 'chapterId']))
    .restoreBackupValue({}, JSON.stringify(history))
  chapterUpdates.setCachedLibraryChapterUpdates(undefined)
  const [times, unseen] = await Promise.all([store.loadChapterUpdateTimes(), store.hasUnseenChapterUpdates()])
  assert.deepEqual(times, new Map([['book-0', checkedAt + 510], ['book-1', checkedAt + 511]]))
  assert.equal(unseen, true)
  assert.equal(chapterUpdates.cachedLibraryChapterUpdates(), undefined)
  const initial = chapterUpdates.initialLibraryChapterUpdates()
  assert.ok(initial.length >= 80 && initial.length < history.length)
  assert.deepEqual(initial, history.slice(0, initial.length))
  assert.deepEqual(await store.loadChapterUpdates(), history)
  // A large shelf must retain every work and source after the result is reopened.
  const large = summary(Array(250).fill('updated'), checkedAt + 200)
  large.results.forEach((item, index) => { item.sourceKey = `source:${(index % 100).toString(36)}` })
  large.results[249].comicId = `source:long-path-${'x'.repeat(300)}`
  large.providerSummaries = service.summarizeLibraryUpdateProviders(large.results)
  await store.save(large)
  const coldLarge = new result.LibraryUpdateResultStore({})
  const reopened = await coldLarge.load()
  const reopenedJob = await coldLarge.loadJobSnapshot()
  assert.equal(reopened.results.length, 250)
  assert.equal(reopened.results[249].comicId, large.results[249].comicId)
  assert.equal(reopened.providerSummaries.length, 100)
  assert.equal(new Set(reopened.providerSummaries.map(item => item.sourceKey)).size, 100)
  assert.equal(reopenedJob.providerSummaries.length, 100)
  assert.equal(reopenedJob.summary.results.length, 250)
  console.log('PASS library update outcome: chapter identity/reference protection, classification, snapshot roundtrip, result persistence, failure backoff and recovery')
}

main().catch((error) => { console.error(error); process.exitCode = 1 }).finally(() => rdb.close())
