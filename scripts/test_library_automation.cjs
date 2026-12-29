const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const os = require('node:os')
const { createRdbPort, createRdbModelLoader } = require('./user_data_rdb_fixture.cjs')
const ts = require(process.env.KOMA_TYPESCRIPT_PATH || '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const root = path.resolve(__dirname, '../entry/src/main/ets/model')
function load(name, deps = {}) {
  const text = fs.readFileSync(path.join(root, name + '.ets'), 'utf8')
  const js = ts.transpileModule(text, { compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS } }).outputText
  const module = { exports: {} }
  new Function('require', 'module', 'exports', js)(key => {
    assert.ok(Object.hasOwn(deps, key), 'Unexpected dependency ' + key)
    return deps[key]
  }, module, module.exports)
  return module.exports
}
const sequence = load('ReaderChapterSequence', { './ChapterSortOrder': load('ChapterSortOrder') })
const releaseSchedule = load('ComicReleaseSchedule')
const policy = load('LibraryAutomationPolicy', { './ReaderChapterSequence': sequence, './ComicReleaseSchedule': releaseSchedule })
const activity = load('BackupRestoreActivity')
const rdb = createRdbPort()
const loadRdb = createRdbModelLoader(ts, {
  '@kit.ArkData': { relationalStore: rdb.relationalStore },
  '@kit.ArkTS': {}, '@kit.CryptoArchitectureKit': {},
  '@kit.CoreFileKit': { fileIo: { accessSync: fs.existsSync, readText: p => fs.promises.readFile(p, 'utf8') } },
})
let directory
const read = new Set(['chapter-0', 'chapter-2', 'chapter-3'])
const reader = {
  isChapterRead: (_comic, id) => read.has(id),
  prepareWorkChapterStates: () => {},
  hasStartedComic: (work) => work.chapters.some(chapter => read.has(chapter.id)),
  unreadChapterCount: (work) => work.chapters.filter(chapter => !read.has(chapter.id)).length,
}
const comic = { id: 'book', categoryIds: ['included', 'excluded'], sourceMetadata: { status: 'completed' },
  chapters: [4,3,2,1,0].map(n => ({ id: 'chapter-' + n, readingOrder: n, readingGroup: 'main', continuationEligible: true })) }
const batchChapters = [
  { id: 'other-edition', readingOrder: 0, readingGroup: 'other', continuationEligible: true, isRead: false },
  ...comic.chapters.map(chapter => ({ ...chapter, isRead: read.has(chapter.id) })),
  { id: 'unordered', isRead: false },
]
assert.deepEqual(sequence.previousUnreadChapterIds(batchChapters, 'chapter-3'), ['chapter-1'])
assert.deepEqual(sequence.previousUnreadChapterIds(batchChapters, 'chapter-0'), [])
assert.deepEqual(sequence.previousUnreadChapterIds(batchChapters, 'unordered'), [])
assert.deepEqual(sequence.previousUnreadChapterIds([
  { id: 'local-last', localReadingIndex: 1, chapterNumber: 1, isRead: false },
  { id: 'local-first', localReadingIndex: 0, chapterNumber: 2, isRead: false },
], 'local-last'), ['local-first'])
assert.equal(policy.comicMatchesAutomationCategories(comic, ['included'], ['excluded']), false)
assert.equal(policy.comicMatchesAutomationCategories({ categoryIds: [] }, ['uncategorized'], []), true)
assert.equal(policy.libraryUpdateSkipReason(comic, reader, policy.defaultLibraryAutomationPreferences()), undefined)
// Calendar examples from the reference schedule, independent of catalog display order.
const day = value => new Date(value + 'T12:00:00').getTime()
const dates = values => values.map(value => ({ dateUpload: day(value), createdAt: day('2026-10-30') }))
const weekly = dates(['2026-10-19', '2026-10-05', '2026-10-12'])
const expected = releaseSchedule.estimateComicUpdateSchedule(weekly, day('2026-10-20'))
assert.equal(new Date(expected.nextCheckAt).getDate(), 26)
assert.equal(expected.intervalDays, 7)
assert.equal(releaseSchedule.comicUpdateScheduleDue(expected, day('2026-10-24')), false)
assert.equal(releaseSchedule.comicUpdateScheduleDue(expected, day('2026-10-25')), true)
const awaiting = releaseSchedule.estimateComicUpdateSchedule(weekly, day('2026-10-26'), expected)
assert.equal(awaiting.nextCheckAt, expected.nextCheckAt, 'A missing release stays due, rather than postponing itself')
const monthly = releaseSchedule.estimateComicUpdateSchedule(dates(
  ['02','03','04','05','06','07','08','09','10','11'].map(month => `2026-${month}-01`)), day('2026-11-28'))
assert.equal(new Date(monthly.nextCheckAt).getMonth(), 11)
assert.equal(new Date(monthly.nextCheckAt).getDate(), 1)
const futurePolicy = policy.defaultLibraryAutomationPreferences(); futurePolicy.skipOutsideReleasePeriod = true
assert.equal(policy.libraryUpdateSkipReason({ ...comic,
  updateSchedule: { intervalDays: 7, nextCheckAt: Date.now() + 7 * 86400000 } }, reader, futurePolicy), 'automation_skip_not_due')
assert.equal(policy.libraryUpdateSkipReason(comic, reader, futurePolicy), undefined, 'Unknown schedules must still be checked')
for (const [field, reason] of [['skipCompleted', 'automation_skip_completed'], ['skipHasUnread', 'automation_skip_unread']]) {
  const config = policy.defaultLibraryAutomationPreferences(); config[field] = true
  assert.equal(policy.libraryUpdateSkipReason(comic, reader, config), reason)
}
const notStarted = policy.defaultLibraryAutomationPreferences(); notStarted.skipNotStarted = true
assert.equal(policy.libraryUpdateSkipReason(comic, reader, notStarted), undefined)
const neverRead = { ...reader, hasStartedComic: () => false }
assert.equal(policy.libraryUpdateSkipReason(comic, neverRead, notStarted), 'automation_skip_not_started')
assert.equal(policy.libraryUpdateSkipReason({ ...comic, chapters: [] }, neverRead, notStarted), undefined)
assert.equal(policy.libraryUpdateSkipReason({ ...comic, chapterCatalogDeferred: true, chapters: [] }, neverRead, notStarted), undefined)
const scopedPolicy = { ...notStarted, skipCompleted: true, updateExcludedCategories: ['excluded'] }
assert.equal(policy.libraryUpdateSkipReason(comic, reader, scopedPolicy), 'library_update_skip_category')
assert.equal(policy.libraryUpdateSkipReason(comic, reader, scopedPolicy, 'category'), 'automation_skip_completed')
assert.equal(policy.libraryUpdateSkipReason(comic, reader, scopedPolicy, 'complete'), undefined)
scopedPolicy.manualOnlyComicIds = [comic.id]
assert.equal(policy.libraryUpdateSkipReason(comic, reader, scopedPolicy, 'complete'), 'library_update_skip_manual_only')
assert.deepEqual(policy.newlyAddedChapterIds(new Set(['chapter-4','chapter-3','chapter-1']), comic), ['chapter-2','chapter-0'])
const config = policy.defaultLibraryAutomationPreferences(); config.removeAfterRead = 2
assert.deepEqual(policy.chaptersToRemoveAfterReading(comic, 'chapter-3', reader, config), ['chapter-0'])
config.cleanupExcludedCategories = ['included']
assert.deepEqual(policy.chaptersToRemoveAfterReading(comic, 'chapter-3', reader, config), [])
config.cleanupExcludedCategories = []; config.removeAfterRead = 0
assert.deepEqual(policy.chaptersToRemoveAfterReading(comic, 'chapter-3', reader, config), ['chapter-3'])
assert.deepEqual(policy.chaptersToRemoveAfterReading(comic, 'chapter-1', reader, config), [])

async function main() {
  const data = new Map(); let fail = false
  const platform = { preferences: { getPreferences: async () => ({
    get: async (key, fallback) => data.has(key) ? data.get(key) : fallback,
    put: async (key, value) => { data.set(key, value) },
    flush: async () => { if (fail) { fail = false; throw Error('disk full') } },
  }) } }
  const store = load('LibraryAutomationPreferencesStore', {
    '@kit.ArkData': platform, './BackupRestoreActivity': activity, './LibraryAutomationPolicy': policy,
  })
  const preferences = new store.LibraryAutomationPreferencesStore({})
  assert.equal((await preferences.load()).autoDownloadNewChapters, false)
  assert.equal((await preferences.load()).refreshWorkInfo, false)
  await preferences.update(p => { p.refreshWorkInfo = true })
  assert.equal((await new store.LibraryAutomationPreferencesStore({}).load()).refreshWorkInfo, true)
  await Promise.all([preferences.update(p => { p.autoDownloadNewChapters = true }),
    preferences.update(p => { p.skipCompleted = true })])
  assert.equal((await preferences.load()).autoDownloadNewChapters, true)
  assert.equal((await preferences.load()).skipCompleted, true)
  fail = true
  await assert.rejects(preferences.update(p => { p.removeAfterRead = 0; p.skipCompleted = false }), /disk full/)
  assert.equal((await preferences.load()).removeAfterRead, -1)
  assert.equal((await preferences.load()).skipCompleted, true)
  await preferences.update(p => { p.manualOnlyComicIds = [comic.id] })
  store.invalidateLibraryAutomationPolicyCache()
  assert.deepEqual((await preferences.load()).manualOnlyComicIds, [comic.id])

  // Per-source update concurrency defaults, clamping, overrides and rollback.
  assert.equal((await preferences.load()).updatePerSourceConcurrency, 3)
  assert.deepEqual((await preferences.load()).updateSourceConcurrencyOverrides, {})
  assert.equal(policy.normalizeLibraryUpdateSourceConcurrency(undefined), 3)
  assert.equal(policy.normalizeLibraryUpdateSourceConcurrency(0), 1)
  assert.equal(policy.normalizeLibraryUpdateSourceConcurrency(99), 10)
  assert.equal(policy.normalizeLibraryUpdateSourceConcurrency(4.6), 5)
  assert.equal(policy.normalizeLibraryUpdateSourceConcurrency(Number.NaN), 3)
  await preferences.update(p => {
    p.updatePerSourceConcurrency = 20
    policy.setLibraryUpdateSourceConcurrencyOverride(p, 'source.a', 5)
    policy.setLibraryUpdateSourceConcurrencyOverride(p, 'source.b', 0)
  })
  store.invalidateLibraryAutomationPolicyCache()
  const loadedConcurrency = await preferences.load()
  assert.equal(loadedConcurrency.updatePerSourceConcurrency, 10)
  assert.equal(policy.resolveLibraryUpdateSourceConcurrency(loadedConcurrency, 'source.a'), 5)
  assert.equal(policy.resolveLibraryUpdateSourceConcurrency(loadedConcurrency, 'source.b'), 1)
  assert.equal(policy.resolveLibraryUpdateSourceConcurrency(loadedConcurrency, 'source.c'), 10)
  assert.equal(policy.libraryUpdateSourceConcurrencyOverride(loadedConcurrency, 'source.c'), undefined)
  await preferences.update(p => {
    policy.setLibraryUpdateSourceConcurrencyOverride(p, 'source.a', undefined)
  })
  assert.equal(policy.libraryUpdateSourceConcurrencyOverride(await preferences.load(), 'source.a'), undefined)
  assert.equal(policy.resolveLibraryUpdateSourceConcurrency(await preferences.load(), 'source.a'), 10)
  fail = true
  await assert.rejects(preferences.update(p => {
    p.updatePerSourceConcurrency = 2
    policy.setLibraryUpdateSourceConcurrencyOverride(p, 'source.a', 7)
  }), /disk full/)
  assert.equal((await preferences.load()).updatePerSourceConcurrency, 10)
  assert.equal(policy.libraryUpdateSourceConcurrencyOverride(await preferences.load(), 'source.a'), undefined)
  if (process.argv.includes('--policy-only')) {
    console.log('PASS library update conditions, work exclusion and preference rollback')
    return
  }

  directory = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-auto-cleanup-'))
  const generated = loadRdb('model/GeneratedDownloadWork')
  const contentStorage = { ensureKomaContentStorageBase: async context => context.filesDir,
    komaRuntimeStorageKey: context => context.filesDir }
  const deleted = []
  const cleanup = load('ReadDownloadCleanup', {
    './LibraryAutomationPreferencesStore': store, './LibraryAutomationPolicy': policy,
    './OfflineDownloadQueueStore': { OfflineDownloadQueueStore: class { async deleteChapterDownload(_comic, chapter) { deleted.push(chapter) } } },
    './OfflineDownloadRuntime': { OfflineDownloadRuntime: { isActive: () => false } },
    './BackupRestoreActivity': activity,
    './GeneratedDownloadWork': generated, './KomaContentStorage': contentStorage,
  })
  const context = { filesDir: directory }
  const session = new cleanup.ReadDownloadCleanup()
  const progress = { comicId: comic.id, chapterId: 'chapter-3', completed: true }
  await session.observe(context, progress)
  // The RDB queue replaced the old JSON file. Disabled cleanup still leaves it empty.
  assert.deepEqual(await generated.readGeneratedDownloadWork(context, generated.AFTER_READING_WORK), [])
  await preferences.update(p => { p.removeAfterRead = 2 })
  await session.observe(context, progress)
  assert.deepEqual(deleted, [], 'Observed completion does not delete images during Reader')
  const reopened = new cleanup.ReadDownloadCleanup()
  await reopened.run(context, { getComic: () => comic }, reader)
  assert.deepEqual(deleted, ['chapter-0'], 'Recovered work uses absolute chapter order and preserves unread chapters')
  assert.deepEqual(await generated.readGeneratedDownloadWork(context, generated.AFTER_READING_WORK), [])
  let failQueue = true
  const queued = []
  const automatic = load('LibraryAutomaticDownload', {
    './LibraryAutomationPreferencesStore': store, './LibraryAutomationPolicy': policy,
    './BackupRestoreActivity': activity,
    './GeneratedDownloadWork': generated, './KomaContentStorage': contentStorage,
    '../membership/MembershipService': { appMembership: { hasProAccess: () => true } },
    './LibraryBatchDownloadQueue': { LibraryBatchDownloadQueue: class {
      prepare() { return { targets: comic.chapters.filter(c => !queued.includes(c.id)).map(c => ({ comicId: comic.id, chapterId: c.id })) } }
      async enqueue(targets, unreadOnly, automatic) {
        assert.equal(unreadOnly, true); assert.equal(automatic, true)
        if (failQueue) { failQueue = false; throw Error('queue storage unavailable') }
        queued.push(...targets.map(t => t.chapterId))
      }
    } },
  })
  const library = { getComic: () => comic, listComics: () => [comic] }
  const chapterUpdates = load('LibraryChapterUpdates', { './LibraryAutomationPolicy': policy })
  const updates = chapterUpdates.committedLibraryChapterUpdates({ checkedAt: Date.now(),
    results: [{ comicId: comic.id, addedChapterIds: ['chapter-4'] }] })
  await assert.rejects(automatic.enqueueAutomaticallyAddedChapters(context, library, reader, updates),
    /queue storage unavailable/)
  assert.deepEqual(queued, [])
  await automatic.drainPendingAutomaticChapters(context, library, reader)
  assert.deepEqual(queued, ['chapter-4'], 'A failed queue commit retains the actual new ID for retry after library has already committed')
  await automatic.drainPendingAutomaticChapters(context, library, reader)
  assert.deepEqual(queued, ['chapter-4'])
  const epoch = load('AutomationStateEpoch', {
    '@kit.CoreFileKit': { fileIo: { accessSync: fs.existsSync, readTextSync: p => fs.readFileSync(p, 'utf8'),
      unlinkSync: fs.unlinkSync, listFileSync: fs.readdirSync } },
    './AppFileTextPersistence': { writeAppTextFile: (p, value) => fs.writeFileSync(p, value) },
    './GeneratedDownloadWork': generated,
  })
  await generated.saveGeneratedDownloadWork(context, generated.AFTER_READING_WORK, updates)
  const generation = epoch.automationEpoch(context).generation
  epoch.beginAutomationRestore(context)
  assert.equal(epoch.currentAutomationEpoch(context, generation), false, 'An awaiting pre-restore task must not commit')
  const nextGeneration = epoch.automationEpoch(context).generation
  assert.equal(epoch.currentAutomationEpoch(context, nextGeneration), false, 'No task may commit during restore')
  await epoch.resetGeneratedAutomationWork(context)
  assert.deepEqual(await generated.readGeneratedDownloadWork(context, generated.AFTER_READING_WORK), [])
  epoch.finishAutomationRestore(context)
  assert.equal(epoch.currentAutomationEpoch(context, generation), false, 'The old task remains invalid after restore')
  assert.equal(epoch.currentAutomationEpoch(context, nextGeneration), true)

  const contract = load('BackgroundMaintenanceContract')
  const scheduled = []
  let backupSettings = { enabled: true, backgroundEnabled: true, intervalHours: 24, retentionCount: 5 }
  const maintenance = load('BackgroundMaintenance', {
    '@kit.BackgroundTasksKit': { workScheduler: {
      StorageRequest: { STORAGE_LEVEL_OKAY: 1 },
      obtainAllWorks: async () => [...scheduled],
      startWork: work => scheduled.push(work),
      stopWork: work => scheduled.splice(scheduled.findIndex(item => item.workId === work.workId), 1),
    } },
    '@kit.CoreFileKit': { fileIo: { accessSync: fs.existsSync, readTextSync: p => fs.readFileSync(p, 'utf8') } },
    '../diagnostics/DiagnosticLogger': { DiagnosticLogger: { info() {} } },
    '../common/Constants': { KOMA_BUNDLE_NAME: 'test.bundle' },
    './LibraryUpdatePreferencesStore': { LibraryUpdatePreferencesStore: class { async load() { return { autoCheckEnabled: false } } } },
    './LibraryAutomationPreferencesStore': { LibraryAutomationPreferencesStore: class { async load() { return {} } } },
    './BackupService': { BackupService: class {
      async loadAutomaticPreferences() { return backupSettings }
      async exportBackgroundTemplate() { return 'template' }
    } },
    './ReaderSessionStore': { appReaderSessionStore: () => ({ flush: () => true }) },
    './AppFileTextPersistence': { writeAppTextFile: (p, value) => fs.writeFileSync(p, value) },
    '../membership/MembershipService': { appMembership: { hasProAccess: () => true } },
    './BackgroundMaintenanceContract': contract,
    './RemoteServerStore': {}, './LibraryUpdateResultStore': {}, './LibraryUpdateState': {},
    '../state/LibraryUpdateState': {}, './LibraryAutomaticDownload': {}, './LibraryChapterUpdates': {},
    './LibraryUpdateCoordinator': {}, './LibraryUpdateService': {}, './BackupRestoreActivity': {},
    './AutomationStateEpoch': {}, './ComicModels': {},
  })
  await maintenance.synchronizeBackgroundMaintenance(context, true)
  assert.equal(fs.readFileSync(path.join(directory, contract.BACKUP_SNAPSHOT), 'utf8'), 'template')
  assert.equal(scheduled.length, 1)
  assert.equal(scheduled[0].workId, contract.BACKUP_BACKGROUND_WORK_ID)
  assert.equal(scheduled[0].repeatCycleTime, 24 * 3600000)
  backupSettings = { ...backupSettings, backgroundEnabled: false }
  await maintenance.synchronizeBackgroundMaintenance(context)
  assert.equal(scheduled.length, 0, 'A saved opt-out removes the background job')
  const oldChange = { before: { id: 'book', updatedAt: 1 }, after: { id: 'book', updatedAt: 2 } }
  const newChange = { before: { id: 'book', updatedAt: 1 }, after: { id: 'book', updatedAt: 3 } }
  const older = { generation: 1, summary: { checkedAt: 10, results: [{ comicId: 'book', status: 'updated' }] }, changes: [oldChange] }
  const newer = { generation: 1, summary: { checkedAt: 20, results: [{ comicId: 'book', status: 'updated' }] }, changes: [newChange] }
  for (const journals of [[older, newer], [newer, older]]) {
    const observations = contract.latestBackgroundObservations(journals)
    assert.equal(observations.length, 1)
    assert.equal(observations[0].change.after.updatedAt, 3, 'Multiple background runs merge the newest result once per book')
  }
  const liveLibrary = JSON.stringify({ comics: [comic] })
  const liveProgress = JSON.stringify({ current: 'chapter-3' })
  const liveQueue = JSON.stringify({ schemaVersion: 1, entries: [] })
  const publicRoot = path.join(directory, 'public')
  fs.writeFileSync(path.join(directory, contract.BACKUP_SNAPSHOT), JSON.stringify({
    libraryStore: JSON.stringify({ comics: [] }), readingProgress: 'old', downloadQueue: 'old', settings: { retained: true },
  }))
  fs.writeFileSync(path.join(directory, contract.MAINTENANCE_CONFIG_FILE), JSON.stringify({
    backup: { enabled: true, backgroundEnabled: true, lastRunAt: 0, intervalHours: 24, directoryUri: 'test://backup', retentionCount: 5 },
  }))
  let produced
  const packages = [{ sourceId: 'source', version: '1' }]
  const prepared = new Set()
  const deps = {
    './BackupSelection': load('BackupSelection'),
    './BusinessBackupExport': {
      exportFootprints: () => [],
      exportLibraryBackup: filesDir => { assert.ok(prepared.has('library')); assert.equal(filesDir, directory); return liveLibrary },
      exportReaderBackup: filesDir => { assert.ok(prepared.has('reader')); assert.equal(filesDir, directory); return liveProgress },
    },
    './ComicCoverBackupExport': { exportComicCovers: async () => [] },
    '@kit.AbilityKit': { appManager: { getRunningProcessInformation: async () => [] } },
    '@kit.CoreFileKit': { fileIo: { accessSync: fs.existsSync, readTextSync: p => fs.readFileSync(p, 'utf8'),
      access: async p => fs.existsSync(p), readText: p => fs.promises.readFile(p, 'utf8') } },
    '../diagnostics/DiagnosticLogger': { DiagnosticLogger: { info() {}, warn() {} } },
    './LibraryStore': { InMemoryLibraryStore: class {} },
    './LibraryPersistence': { prepareLiveLibraryStorage: async () => prepared.add('library') },
    './ReaderSessionStore': { prepareLiveReaderStorage: async () => prepared.add('reader') },
    './OfflineDownloadQueueStore': {
      prepareOfflineQueueDatabase: async () => prepared.add('queue'),
      PUBLIC_CONTENT_QUEUE_PRIVATE_PATH: 'download-queue/queue.v1.json',
      usesOfflineQueueDatabase: () => true,
      exportOfflineQueueSnapshot: (_database, transaction, filesDir) => {
        assert.equal(transaction, snapshot)
        assert.ok(prepared.has('queue'))
        assert.equal(filesDir, directory)
        return liveQueue
      },
    },
    './KomaContentStorage': { komaContentStorageBase: () => publicRoot },
    './BackupLocalStorage': { migrateLocalBackups: async (_privateRoot, publicBase) => path.join(publicBase, 'backups') },
    '../common/Constants': { KOMA_BUNDLE_NAME: 'com.honjow.koma' },
    './AutomationStateEpoch': epoch,
    './SourceChapterIdentityGuard': {}, './LibraryAutomationPolicy': policy,
    './AutomaticUpdateConditions': {}, './LibraryUpdateService': {}, './LibraryUpdateResultStore': {},
    './BackupFileFormat': {},
    './BackupCloudStorage': { LEGACY_BACKUP_CLOUD_DIRECTORY: 'koma:cloud-backups' },
    './BackupAutomaticEncryption': { readAutomaticBackupPassphrase: async () => undefined },
    './BackupEncryptionService': {}, './BackupSensitiveData': {},
    './BackupIndexedFile': { writeIndexedBackup: async document => Buffer.from(JSON.stringify(document)) },
    './BackupPreviewAnalysis': { normalizeBackupDownloadQueuePayload: value => value },
    '../membership/MembershipService': {}, '../membership/MembershipAccess': {},
    './BackupAutomaticDirectory': { writeAutomaticBackupToDirectory: async (_uri, value) => { produced = JSON.parse(value.toString()) } },
    './AppFileTextPersistence': { writeAppTextFile: (p, value) => fs.writeFileSync(p, value) },
    './RemoteServerStore': { RemoteServerStore: class {} },
    '../sourceRuntime/SourceRuntimeAppRegistry': { exportInstalledSourcePackages: () => packages },
    './LocalLibraryMetadataService': { exportLocalLibraryMetadataBackupEntries: value => {
      assert.equal(value, liveLibrary); return []
    } },
    './BackgroundMaintenanceContract': contract,
  }
  const snapshot = { rollback: async () => {} }
  deps['./BackupBusinessSnapshot'] = load('BackupBusinessSnapshot', {
    ...deps,
    '@kit.ArkData': { relationalStore: {TransactionType:{DEFERRED:0}} },
    './UserDataDatabase': { openUserDataSnapshotDatabase: async () => ({
      createTransaction: async () => snapshot, close: async () => {},
    }) },
    './LibraryPersistence': { libraryStoreBackupPayload: value => value },
    './ReaderSessionStore': { normalizeReaderSessionBackupPayload: value => value },
    './BackupPreviewAnalysis': { normalizeBackupDownloadQueuePayload: value => value },
    './LibraryRdbStorage': { LibraryRdbStorage: class { migrated() { return false } } },
    './ReaderRdbStorage': { ReaderRdbStorage: class { migrated() { return false } } },
    '../sourceRuntime/SourceRegistryDatabase': { readSourceRegistrySnapshot: () => undefined },
  })
  const worker = load('BackgroundMaintenanceWorker', deps)
  await worker.executeBackgroundMaintenance(context, contract.BACKUP_BACKGROUND_WORK_ID, {}, () => false)
  assert.equal(produced.libraryStore, liveLibrary, 'A UI template is never exported as an empty library')
  assert.equal(produced.readingProgress, liveProgress)
  assert.equal(produced.downloadQueue, liveQueue)
  assert.deepEqual(produced.sourcePackages, packages, 'Package encoding belongs to the background execution owner')
  assert.deepEqual(produced.settings, { retained: true }, 'UI-owned settings survive background assembly')
  console.log('Production automation policy, serialized preferences, save rollback and deferred cleanup passed; device paths remain unverified.')
}
main().catch(error => { console.error(error); process.exitCode = 1 }).finally(() => {
  rdb.close()
  if (directory !== undefined) fs.rmSync(directory, { recursive: true, force: true })
})
