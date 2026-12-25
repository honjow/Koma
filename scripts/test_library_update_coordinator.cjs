const assert = require('node:assert/strict')
const { readFileSync } = require('node:fs')
const { resolve } = require('node:path')
const { createRdbPort, createRdbModelLoader } = require('./user_data_rdb_fixture.cjs')
const ts = require(process.env.KOMA_TYPESCRIPT_PATH ||
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const root = resolve(__dirname, '..', 'entry/src/main/ets')
const source = (path) => readFileSync(resolve(root, path + '.ets'), 'utf8')
function compile(text, dependencies) {
  const DiagnosticLogger = { debug() {}, info() {}, warn() {}, error() {}, exception() {} }
  dependencies = { DiagnosticLogger, '../diagnostics/DiagnosticLogger': { DiagnosticLogger }, ...dependencies }
  const { outputText } = ts.transpileModule(text, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  })
  const module = { exports: {} }
  new Function('require', 'module', 'exports', outputText)((name) => {
    assert.ok(Object.hasOwn(dependencies, name), `Unexpected dependency ${name}`)
    return dependencies[name]
  }, module, module.exports)
  return module.exports
}
function deferred() {
  let resolve, reject
  const promise = new Promise((yes, no) => { resolve = yes; reject = no })
  return { promise, resolve, reject }
}
async function until(predicate) {
  for (let i = 0; i < 100; i++) {
    if (predicate()) return
    await new Promise(setImmediate)
  }
  assert.fail('Expected coordinator phase was not reached')
}

// Compile real production summary helpers, persistence models, coordinator and bridge.
// Only network/provider execution and platform IO are mocked.
const helpers = compile(source('model/LibraryUpdateReport'), {})
function summary(statuses) {
  const results = statuses.map((status, index) => ({ comicId: `comic-${index}`, providerKind: 'source_runtime',
    sourceKey: 'source:fixture', status, previousChapterCount: 1, newChapterCount: status === 'updated' ? 2 : 1,
    message: status === 'failed' ? 'network_error' : 'checked' }))
  return { checkedAt: Date.now(), totalCount: results.length,
    updatedCount: statuses.filter((value) => value === 'updated').length,
    unchangedCount: statuses.filter((value) => value === 'unchanged').length,
    skippedCount: statuses.filter((value) => value === 'skipped').length,
    failedCount: statuses.filter((value) => value === 'failed').length,
    results, providerSummaries: helpers.summarizeLibraryUpdateProviders(results) }
}

const rdb = createRdbPort()
let environments = 0

async function environment(autoCheckEnabled = true) {
  const controls = { statuses: ['unchanged'] }
  const calls = { service: 0, resultSave: 0, preferenceSave: 0, notify: 0, failureNotify: 0, running: 0 }
  const events = []
  const maps = new Map()
  const strings = { AppStrings: { get: (key) => key } }
  const arkData = { preferences: { getPreferences: async (_context, name) => {
    if (controls.readError && name.includes('preferences')) throw new Error('preference read failed')
    if (!maps.has(name)) maps.set(name, new Map())
    const data = maps.get(name)
    return {
      has: async (key) => data.has(key),
      delete: async (key) => data.delete(key),
      get: async (key, fallback) => data.has(key) ? data.get(key) : fallback,
      getAll: async () => Object.fromEntries(data),
      put: async (key, value) => { data.set(key, value) }, flush: async () => {},
    }
  } } }
  const preferences = compile(source('model/LibraryUpdatePreferencesStore'), {
    '@kit.ArkData': arkData, '../i18n/AppStrings': strings,
  })
  const loadRdb = createRdbModelLoader(ts, {
    '@kit.ArkData': { ...arkData, relationalStore: rdb.relationalStore },
    '@kit.CoreFileKit': { fileIo: { accessSync: () => false } },
    '@kit.ArkTS': {},
    '@kit.CryptoArchitectureKit': {},
    '../sourceRuntime/SourceSubscriptionStorage': {},
  })
  const automationPolicy = compile(source('model/LibraryAutomationPolicy'), {
    './ReaderChapterSequence': loadRdb('model/ReaderChapterSequence'),
    './ComicReleaseSchedule': compile(source('model/ComicReleaseSchedule'), {}),
  })
  const chapterUpdates = compile(source('model/LibraryChapterUpdates'), { './LibraryAutomationPolicy': automationPolicy })
  const results = compile(source('model/LibraryUpdateResultStore'), {
    '@kit.AbilityKit': {}, '@kit.NotificationKit': {},
    '@kit.ArkTS': { taskpool: { execute: (worker, ...args) => worker(...args) } },
    '@kit.PerformanceAnalysisKit': { hiTraceMeter: { startTrace() {}, finishTrace() {} } },
    './MigratedPreferenceRecords': loadRdb('model/MigratedPreferenceRecords'),
    './UserDataDatabase': loadRdb('model/UserDataDatabase'),
    './LibraryUpdateReportRows': loadRdb('model/LibraryUpdateReportRows'),
    './UserKeyedRecords': loadRdb('model/UserKeyedRecords'),
    './LibraryChapterUpdates': chapterUpdates,
    './LibraryUpdateReport': helpers, './LibraryUpdatePreferencesStore': preferences,
    '../common/Constants': {}, '../i18n/AppStrings': strings,
  })
  const settings = compile(source('model/LibraryUpdateSettingsStatus'), {
    '@kit.ArkTS': { taskpool: { execute: (worker, context) => worker(context) } },
    '@kit.PerformanceAnalysisKit': { hiTraceMeter: { startTrace() {}, finishTrace() {} } },
    './UserDataDatabase': loadRdb('model/UserDataDatabase'),
    './LibraryUpdateReportRows': loadRdb('model/LibraryUpdateReportRows'),
    './LibraryUpdateResultStore': results,
  })
  const storage = new Map()
  const bridge = compile(source('state/LibraryUpdateState').replace(/^@ObservedV2\n/gm, '').replace(/@Trace /g, ''), {
    '@kit.ArkUI': { AppStorageV2: { connect: (_type, key, factory) => {
      if (!storage.has(key)) storage.set(key, factory())
      return storage.get(key)
    } } },
  })
  const foreground = compile(source('state/AppForegroundState').replace(/^@ObservedV2\n/gm, '').replace(/@Trace /g, ''), {
    '@kit.ArkUI': { AppStorageV2: { connect: (_type, key, factory) => {
      if (!storage.has(key)) storage.set(key, factory())
      return storage.get(key)
    } } },
  })
  const request = { context: { filesDir: '/test/koma-files-' + (++environments) }, libraryStore: { listComics: () => [],
    listCustomCategories: () => controls.categories ?? [],
    matchingMembershipIds: (ids, matches) => new Set(ids.filter(id => matches(controls.comics?.get(id)?.categoryIds))) },
    sourceRegistry: { lookup: () => ({ ok: false }) }, libraryPersistenceService: {}, reason: 'manual' }
  class PreferencesStore extends preferences.LibraryUpdatePreferencesStore {
    async load(strict) {
      if (controls.readGate) await controls.readGate.promise
      return super.load(strict)
    }
    async saveLastSummary(...args) {
      calls.preferenceSave++
      if (controls.preferenceSaveError) throw new Error('preference save failed')
      return super.saveLastSummary(...args)
    }
    async saveFailedCheck(...args) {
      calls.preferenceSave++
      if (controls.preferenceSaveError) throw new Error('preference save failed')
      return super.saveFailedCheck(...args)
    }
  }
  class ResultStore extends results.LibraryUpdateResultStore {
    async saveJobSnapshot(snapshot) {
      events.push(snapshot.state)
      if (snapshot.state === 'running') {
        calls.running++
        if (controls.runningGate) await controls.runningGate.promise
        if (controls.runningError) throw new Error('running save failed')
      } else if (controls.failureResultError) {
        throw new Error('failure result save failed')
      }
      return super.saveJobSnapshot(snapshot)
    }
    async save(...args) {
      calls.resultSave++
      if (controls.resultGate) await controls.resultGate.promise
      if (controls.resultSaveError) throw new Error('result save failed')
      events.push('result')
      return super.save(...args)
    }
  }
  const activity = compile(source('model/BackupRestoreActivity'), {}).BackupRestoreActivity
  const readerStore = {}
  const protectedIds = new Set(['protected-chapter'])
  const guardComic = { id: 'guard-comic', sourceRuntimeId: 'com.mh1234.koma' }
  const automationStore = compile(source('model/LibraryAutomationPreferencesStore'), {
    '@kit.ArkData': arkData, './BackupRestoreActivity': { BackupRestoreActivity: activity },
    './LibraryAutomationPolicy': automationPolicy,
  })
  const contentStorage = { ensureKomaContentStorageBase: async (context) => context.filesDir,
    komaRuntimeStorageKey: (context) => context.filesDir }
  const membership = { appMembership: { hasProAccess: () => true } }
  const automaticDownload = compile(source('model/LibraryAutomaticDownload'), {
    './LibraryAutomationPreferencesStore': automationStore, './LibraryAutomationPolicy': automationPolicy,
    './LibraryBatchDownloadQueue': { LibraryBatchDownloadQueue: class {} },
    './BackupRestoreActivity': { BackupRestoreActivity: activity },
    './GeneratedDownloadWork': loadRdb('model/GeneratedDownloadWork'),
    '../membership/MembershipService': membership,
    './KomaContentStorage': contentStorage,
  })
  const coordinator = compile(source('model/LibraryUpdateCoordinator'), {
    './KomaContentStorage': contentStorage,
    '../membership/MembershipService': membership,
    './LibraryPrivacyVisibility': compile(source('model/LibraryPrivacyVisibility'), {}),
    './LibraryChapterUpdates': chapterUpdates,
    './LibraryAutomationPolicy': automationPolicy,
    './LibraryAutomationPreferencesStore': automationStore,
    './LibraryAutomaticDownload': automaticDownload,
    './AutomaticUpdateConditions': { automaticUpdateConditionsSatisfied: () => true },
    './ReaderSessionStore': { appReaderSessionStore: (filesDir) => {
      assert.equal(filesDir, request.context.filesDir)
      return readerStore
    } },
    './SourceChapterIdentityGuard': { protectedSourceChapterIds: (comic, filesDir, reader) => {
      assert.equal(comic, guardComic)
      assert.equal(filesDir, request.context.filesDir)
      assert.equal(reader, readerStore)
      return protectedIds
    } },
    './BackupRestoreActivity': { BackupRestoreActivity: activity },
    './RemoteServerStore': { RemoteServerStore: class {} },
    './LibraryUpdateService': { ...helpers, LibraryUpdateService: class {
      constructor(store, registry, persistence, _remote, protectedChapterIds, includeComic, refreshWorkInfo,
        resolveSourceConcurrency, publicationCacheDir) {
        assert.equal(store, request.libraryStore)
        assert.equal(registry, request.sourceRegistry)
        assert.equal(persistence, request.libraryPersistenceService)
        assert.equal(protectedChapterIds(guardComic), protectedIds)
        if (controls.scopeProbe) (calls.scopeSkips ??= []).push(controls.scopeProbe.map(includeComic))
        ;(calls.workInfo ??= []).push(refreshWorkInfo)
        ;(calls.sourceConcurrency ??= []).push(resolveSourceConcurrency)
        ;(calls.publicationCacheDirs ??= []).push(publicationCacheDir)
      }
      async checkLibraryUpdates() {
        calls.service++
        events.push('service')
        if (controls.serviceGate) await controls.serviceGate.promise
        if (controls.serviceError) throw new Error('service failed')
        return summary(controls.statuses)
      }
    } },
    './LibraryUpdatePreferencesStore': { ...preferences, LibraryUpdatePreferencesStore: PreferencesStore },
    './LibraryUpdateResultStore': { ...results, LibraryUpdateResultStore: ResultStore,
      publishLibraryUpdateNotification: async (visibleSummary) => {
        calls.notify++
        controls.notificationSummary = visibleSummary
        if (controls.notifyGate) await controls.notifyGate.promise
        if (controls.notifyError) throw new Error('notification failed')
        return { delivered: false, code: 'disabled' }
      },
      publishLibraryUpdateFailureNotification: async () => {
        calls.failureNotify++
        if (controls.notifyGate) await controls.notifyGate.promise
        if (controls.notifyError) throw new Error('notification failed')
        return { delivered: false, code: 'disabled' }
      },
    },
    '../state/LibraryUpdateState': bridge,
    '../state/AppForegroundState': foreground,
  })
  const prefsStore = new preferences.LibraryUpdatePreferencesStore(request.context)
  await prefsStore.save({ ...preferences.DEFAULT_LIBRARY_UPDATE_PREFERENCES, autoCheckEnabled })
  return { controls, calls, events, preferences, results, settings, prefsStore, coordinator, activity,
    automation: new automationStore.LibraryAutomationPreferencesStore(request.context),
    state: bridge.connectLibraryUpdateState(), request,
    foreground: foreground.connectAppForegroundState(),
    run: (reason = 'manual', requireForeground = false, complete = false) =>
      coordinator.requestLibraryUpdateCheck({ ...request, reason, requireForeground, complete }) }
}

async function main() {
  {
    const env = await environment()
    env.controls.statuses = ['updated', 'updated']
    env.controls.categories = [{ id: 'private', isPrivate: true }]
    env.controls.comics = new Map([['comic-0', { id: 'comic-0', categoryIds: ['private'] }]])
    const result = await env.run()
    assert.equal(result.summary.updatedCount, 2, 'private books still receive updates')
    assert.equal(env.controls.notificationSummary.updatedCount, 1)
    assert.deepEqual(env.controls.notificationSummary.results.map((item) => item.comicId), ['comic-1'])
  }
  {
    const firstReason = 'manual'
    const env = await environment()
    env.controls.runningGate = deferred()
    env.controls.serviceGate = deferred()
    env.controls.resultGate = deferred()
    env.controls.notifyGate = deferred()
    const first = env.run(firstReason)
    assert.equal(env.state.busy, false, 'Admission alone does not advertise an executing check')
    const second = env.run('manual')
    const third = env.run('due')
    await until(() => env.calls.running === 1)
    assert.equal(env.state.busy, true)
    assert.equal(env.calls.service, 0, 'Running snapshot must settle before service starts')
    env.controls.runningGate.resolve()
    await until(() => env.calls.service === 1)
    env.controls.serviceGate.resolve()
    await until(() => env.calls.resultSave === 1)
    assert.equal(env.state.busy, true)
    assert.equal(env.state.revision, 0)
    env.controls.resultGate.resolve()
    await until(() => env.calls.notify === 1)
    assert.equal(env.state.busy, true, 'The gate includes notification completion')
    env.controls.notifyGate.resolve()
    const values = await Promise.all([first, second, third])
    assert.ok(values.every((value) => value.status === 'completed'))
    assert.equal(env.calls.service, 1)
    assert.equal(env.calls.preferenceSave, 1)
    assert.equal(env.calls.resultSave, 1)
    assert.equal(env.calls.notify, 1)
    assert.equal(env.state.revision, 1)
    assert.equal(env.state.busy, false)
    assert.deepEqual(env.events.slice(0, 3), ['running', 'service', 'result'])
  }

  // #388: the explicit full check bypasses global category filters, while a
  // per-work manual-only choice applies to both checks.
  const filtered = await environment()
  filtered.controls.scopeProbe = [{ id: 'excluded', categoryIds: ['excluded'], chapters: [] },
    { id: 'manual-only', categoryIds: [], chapters: [] }]
  await filtered.automation.update(p => {
    p.updateExcludedCategories = ['excluded']
    p.manualOnlyComicIds = ['manual-only']
  })
  filtered.controls.serviceGate = deferred()
  const automatic = filtered.run('due')
  await until(() => filtered.calls.service === 1)
  const fullLibrary = filtered.run('manual', false, true)
  filtered.controls.serviceGate.resolve()
  await Promise.all([automatic, fullLibrary])
  assert.equal(filtered.calls.service, 2)
  assert.deepEqual(filtered.calls.scopeSkips, [
    ['library_update_skip_category', 'library_update_skip_manual_only'],
    [undefined, 'library_update_skip_manual_only'],
  ])
  await filtered.automation.update(p => {
    p.updatePerSourceConcurrency = 4
    p.updateSourceConcurrencyOverrides = { 'source.override': 7 }
  })
  await filtered.run('manual')
  const latestResolver = filtered.calls.sourceConcurrency.at(-1)
  assert.equal(latestResolver('source.default'), 4)
  assert.equal(latestResolver('source.override'), 7)
  assert.equal(filtered.calls.publicationCacheDirs.at(-1), filtered.request.context.filesDir)

  const notDue = await environment(false)
  notDue.controls.readGate = deferred()
  const auto = notDue.run('due')
  const manual = notDue.run('manual')
  notDue.controls.readGate.resolve()
  assert.equal((await auto).status, 'not-due')
  assert.equal((await manual).status, 'completed', 'Not-due must not swallow manual')
  assert.equal(notDue.calls.service, 1)
  assert.equal(notDue.state.revision, 1)
  const disabled = await environment(false)
  assert.equal((await disabled.run('due')).status, 'not-due')
  assert.equal(disabled.calls.running, 0)
  assert.equal(disabled.state.revision, 0)

  const backgrounded = await environment()
  backgrounded.foreground.active = true
  backgrounded.controls.readGate = deferred()
  const foregroundJob = backgrounded.run('due', true)
  backgrounded.foreground.active = false
  backgrounded.controls.readGate.resolve()
  assert.equal((await foregroundJob).status, 'unavailable')
  assert.equal(backgrounded.calls.running, 0)
  assert.equal(backgrounded.calls.service, 0)
  assert.equal(backgrounded.state.revision, 0)
  assert.equal((await backgrounded.run('due')).status, 'completed',
    'Explicit Settings due is not suppressed by the lifecycle admission gate')
  assert.equal((await backgrounded.run('manual', true)).status, 'completed')

  const active = await environment()
  active.foreground.active = true
  active.controls.statuses = ['updated']
  assert.equal((await active.run()).summary.updatedCount, 1)
  assert.equal(active.calls.notify, 0, 'Foreground presents the saved result in the app')
  const resultStore = new active.results.LibraryUpdateResultStore(active.request.context)
  const chapter = { comicId: 'test-work', chapterId: 'first-new', discoveredAt: 100 }
  const updates = summary(['updated'])
  await resultStore.save(updates, undefined, [chapter])
  assert.equal(await resultStore.hasUnseenChapterUpdates(), true)
  await resultStore.markChapterUpdatesSeen()
  assert.equal(await resultStore.hasUnseenChapterUpdates(), false)
  await resultStore.save(updates, undefined, [{ ...chapter, chapterId: 'second-new', discoveredAt: 200 }])
  assert.equal(await resultStore.hasUnseenChapterUpdates(), true)

  const report = summary(['failed', 'skipped', 'skipped', 'skipped', 'skipped', 'skipped'])
  report.results[1].message = 'library_update_skip_manual_only'
  report.results[2].message = '未到预计更新日期'
  report.results[3].message = 'source_disabled'
  report.results[4].providerKind = 'local'
  report.results[5].message = 'Missing source manga ID'
  await resultStore.save(report)
  const opened = await active.settings.loadLibraryUpdateNotices(resultStore)
  assert.deepEqual(opened.skipped.map(row => row.comicId), ['comic-5'])
  await resultStore.dismissNotice(opened.reportAt, true)
  const cold = await environment()
  const reopened = new cold.results.LibraryUpdateResultStore(active.request.context)
  // A settings read racing with a newer failure must not roll back its time
  // or replace the complete report used by the details page.
  const status = await cold.settings.loadLibraryUpdateSettingsStatus(active.request.context)
  assert.equal(status.summary.checkedAt, report.checkedAt)
  assert.equal(status.summary.failedCount, 1)
  const newerFailure = { state: 'failed', updatedAt: report.checkedAt + 1, providerSummaries: [] }
  cold.results.mergeLibraryUpdateStatus(newerFailure)
  cold.results.mergeLibraryUpdateStatus(status.job, status.summary)
  assert.equal(cold.results.getLibraryUpdateJobStatus().updatedAt, newerFailure.updatedAt)
  const remaining = await cold.settings.loadLibraryUpdateNotices(reopened)
  assert.equal(remaining.skipped, undefined)
  assert.equal(remaining.results.length, 1)
  await reopened.dismissNotice(remaining.reportAt, false)
  assert.equal((await active.settings.loadLibraryUpdateNotices(resultStore)).results.length, 0)
  assert.equal((await reopened.load()).skippedCount, 5)
  assert.equal(await reopened.hasUnseenChapterUpdates(), true)
  await reopened.save({ ...report, checkedAt: report.checkedAt + 1 })
  await resultStore.dismissNotice(opened.reportAt, true)
  const next = await cold.settings.loadLibraryUpdateNotices(reopened)
  assert.equal(next.results.length, 1)
  assert.equal(next.skipped.length, 1)
  await reopened.saveJobSnapshot({ state: 'failed', updatedAt: report.checkedAt + 2,
    failureCode: 'network_error', providerSummaries: [] })
  const failedJob = await cold.settings.loadLibraryUpdateNotices(reopened)
  assert.equal(failedJob.checkFailureCode, 'network_error')
  await reopened.dismissNotice(failedJob.reportAt, false)
  assert.equal((await cold.settings.loadLibraryUpdateNotices(reopened)).checkFailureCode, undefined)

  // A widespread outage can require several deliveries. Preserve report order,
  // optional counts and the full history independently of the notice projection.
  const outage = summary(Array.from({ length: 602 }, (_, i) => i % 5 === 0 ? 'unchanged' : 'failed'))
  outage.checkedAt = report.checkedAt + 3
  outage.results[271].addedChapterCount = 2
  await reopened.save(outage)
  const notices = await cold.settings.loadLibraryUpdateNotices(reopened)
  const full = await reopened.load()
  assert.equal(full.results.length, outage.totalCount)
  assert.deepEqual(notices.results, full.results.filter(row => row.status === 'failed'))

  for (const [statuses, state, count] of [
    [['failed', 'skipped'], 'backed-off', 1], [['updated', 'failed'], 'failed', 0],
  ]) {
    const env = await environment()
    env.controls.statuses = statuses
    const value = await env.run()
    assert.equal(value.status, 'completed')
    assert.equal(value.preferences.failureCount, count)
    assert.equal(env.results.getLatestLibraryUpdateJobSnapshot().state, state)
    assert.equal(env.results.getLatestLibraryUpdateSummary().failedCount, 1)
    assert.equal((await env.run('due')).status, 'not-due')
    assert.equal(env.calls.service, 1)
  }

  const failed = await environment()
  failed.results.setLatestLibraryUpdateSummary(summary(['updated']))
  failed.controls.serviceError = true
  failed.controls.notifyGate = deferred()
  const failing = failed.run()
  await until(() => failed.calls.failureNotify === 1)
  assert.equal(failed.state.busy, true)
  failed.controls.notifyGate.resolve()
  assert.equal((await failing).status, 'failed')
  assert.equal(failed.results.getLatestLibraryUpdateSummary(), undefined)
  assert.equal(failed.results.getLatestLibraryUpdateJobSnapshot().state, 'backed-off')
  assert.equal(failed.state.revision, 1)
  failed.controls.serviceError = false
  assert.equal((await failed.run()).status, 'completed', 'Service failure must release admission')

  for (const failure of ['preferenceSaveError', 'failureResultError', 'notifyError']) {
    const env = await environment()
    env.controls.serviceError = true
    env.controls[failure] = true
    const value = await env.run()
    assert.equal(value.status, 'failed')
    assert.equal(env.calls.service, 1)
    assert.equal(env.calls.failureNotify, 1)
    assert.equal(value.persistenceFailed, failure !== 'notifyError')
    if (failure === 'notifyError') assert.equal(value.notification.code, 'publish_failed')
    assert.equal(env.state.revision, 1)
    assert.equal(env.state.busy, false)
  }

  const loadFailed = await environment()
  loadFailed.controls.readError = true
  loadFailed.controls.readGate = deferred()
  const unreadableDue = loadFailed.run('due')
  const unreadableManual = loadFailed.run()
  loadFailed.controls.readGate.resolve()
  const unavailable = await unreadableDue
  assert.equal(unavailable.status, 'unavailable')
  assert.equal(unavailable.persistenceFailed, true)
  const degraded = await unreadableManual
  assert.equal(degraded.status, 'completed')
  assert.equal(degraded.preferences, undefined)
  assert.equal(degraded.persistenceFailed, true)
  assert.equal(loadFailed.calls.preferenceSave, 0, 'Unknown preferences must not be overwritten')
  assert.equal(loadFailed.calls.service, 1, 'A failed due preflight must not consume manual degradation')
  assert.equal(loadFailed.state.revision, 1)
  loadFailed.controls.readError = false
  assert.equal((await loadFailed.prefsStore.load()).autoCheckEnabled, true)

  const lateReadFailure = await environment()
  lateReadFailure.controls.serviceGate = deferred()
  const lateReadJob = lateReadFailure.run()
  await until(() => lateReadFailure.calls.service === 1)
  lateReadFailure.controls.readError = true
  lateReadFailure.controls.serviceGate.resolve()
  const lateReadResult = await lateReadJob
  assert.equal(lateReadResult.status, 'completed')
  assert.equal(lateReadResult.persistenceFailed, true)
  assert.equal(lateReadResult.preferences, undefined)
  assert.equal(lateReadFailure.calls.failureNotify, 0)
  lateReadFailure.controls.readError = false
  assert.equal((await lateReadFailure.prefsStore.load()).autoCheckEnabled, true,
    'Strict completion load failure must preserve prior settings')

  for (const failure of ['runningError', 'preferenceSaveError', 'resultSaveError', 'notifyError']) {
    const env = await environment()
    env.controls[failure] = true
    const value = await env.run()
    assert.equal(value.status, 'completed', failure)
    assert.ok(value.summary)
    assert.equal(env.calls.failureNotify, 0)
    assert.equal(env.state.revision, 1)
    assert.equal(value.persistenceFailed, failure !== 'notifyError')
    if (failure === 'notifyError') assert.equal(value.notification.code, 'publish_failed')
    env.controls[failure] = false
    assert.equal((await env.run()).status, 'completed', `${failure} must release admission`)
  }
  const restoreAdmission = await environment()
  // The Dec 5 restore contract allows restore during a network check and
  // discards the old result. Actual preference writes still hold admission.
  restoreAdmission.activity.beginRestore()
  assert.equal((await restoreAdmission.run()).status, 'unavailable')
  await assert.rejects(restoreAdmission.coordinator.mutateLibraryUpdatePreferences(() =>
    restoreAdmission.prefsStore.saveAutoCheckEnabled(false)), /backup_restore_busy/)
  assert.equal(restoreAdmission.calls.service, 0)
  assert.equal(restoreAdmission.state.busy, false)
  restoreAdmission.activity.finishRestore()
  restoreAdmission.controls.serviceGate = deferred()
  const activeCheck = restoreAdmission.run()
  await until(() => restoreAdmission.calls.service === 1)
  restoreAdmission.activity.beginRestore()
  restoreAdmission.activity.finishRestore()
  restoreAdmission.controls.serviceGate.resolve()
  assert.equal((await activeCheck).status, 'unavailable')
  assert.equal(restoreAdmission.calls.resultSave, 0)
  assert.equal(restoreAdmission.calls.preferenceSave, 0)
  assert.equal(restoreAdmission.calls.notify, 0)
  assert.equal((await restoreAdmission.run()).status, 'completed')

  const writer = deferred()
  let writing = false
  const activeWriter = restoreAdmission.coordinator.mutateLibraryUpdatePreferences(async () => {
    writing = true
    await writer.promise
    return restoreAdmission.prefsStore.saveAutoCheckEnabled(false)
  })
  await until(() => writing)
  assert.throws(() => restoreAdmission.activity.beginRestore(), /backup_restore_busy/)
  writer.resolve()
  await activeWriter
  restoreAdmission.activity.beginRestore()
  restoreAdmission.activity.finishRestore()

  const edits = await environment()
  edits.controls.serviceGate = deferred()
  const checking = edits.run()
  await until(() => edits.calls.service === 1)
  await Promise.all([
    edits.coordinator.mutateLibraryUpdatePreferences(() => edits.prefsStore.saveAutoCheckEnabled(false)),
    edits.coordinator.mutateLibraryUpdatePreferences(() => edits.prefsStore.saveIntervalHours(48)),
  ])
  edits.controls.serviceGate.resolve()
  await checking
  const persisted = await edits.prefsStore.load()
  assert.equal(persisted.autoCheckEnabled, false)
  assert.equal(persisted.intervalHours, 48)
  assert.ok(persisted.lastCheckedAt)

  const metadata = await environment()
  await metadata.run()
  await metadata.automation.update(p => { p.refreshWorkInfo = true })
  await metadata.run()
  assert.deepEqual(metadata.calls.workInfo, [false, true])
  console.log('PASS library update coordinator: single-flight, manual admission, real summary persistence, failure isolation, shared state and preference edits')
}
main().catch((error) => { console.error(error); process.exitCode = 1 }).finally(() => rdb.close())
