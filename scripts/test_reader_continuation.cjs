const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')

test('resume shares one deadline across an active transfer and the current work lookup', async t => {
  t.mock.timers.enable({ apis: ['setTimeout', 'Date'], now: 1000 })
  const file = path.join(__dirname, '../entry/src/main/ets/deviceSync/DeviceSyncRuntime.ets')
  const parsed = ts.createSourceFile(file, fs.readFileSync(file, 'utf8'), ts.ScriptTarget.Latest, true)
  const owner = parsed.statements.find(node => node.members?.some(member => member.name?.text === 'waitForReadingSync'))
  const fence = parsed.statements.find(node => node.declarationList?.declarations.some(
    item => item.name.getText(parsed) === 'READING_RESUME_SYNC_BUDGET_MS'))
  const methods = owner.members.filter(member => ['waitForReadingSync', 'syncReadingResumeWork'].includes(member.name?.text))
  const js = ts.transpileModule(`${fence.getText(parsed)}\nclass Resume {${methods.map(method => method.getText(parsed)).join('\n')}}`, {
    compilerOptions: { target: ts.ScriptTarget.ES2020 },
  }).outputText
  const Resume = new Function('DiagnosticLogger', js + '\nreturn Resume')({ exception: assert.fail })
  const resume = new Resume()
  let finishTransfer, finishFocus, captureFocus
  const lookup = []
  const request = { sourceId: 'source', mangaId: 'work' }
  Object.assign(resume, {
    foreground: true, view: { busy: false, selected: ['reading'] }, automaticAllowed: () => true,
    recordPositions: async (_guard, focus) => { captureFocus = focus },
    cancelTimer: () => assert.fail('An expired lookup cannot interrupt background sync'),
    activeSync: new Promise(resolve => { finishTransfer = resolve }),
    needed: () => ({ syncReadingWork(source, work, _position, guard) {
      lookup.push([source, work]); return new Promise(resolve => { finishFocus = () => {
        assert.throws(guard, /sync_reading_focus_expired/)
        resolve({ conflict: { source, work } })
      } })
    } }),
  })
  const pending = resume.waitForReadingSync(request)
  t.mock.timers.tick(1750)
  finishTransfer()
  for (let index = 0; index < 5; index++) await Promise.resolve()
  assert.deepEqual(captureFocus, { source: 'source', work: 'work' })
  assert.deepEqual(lookup, [['source', 'work']])
  t.mock.timers.tick(250)
  assert.equal(await pending, undefined)
  finishFocus()
})

function fixture() {
  const modules = new Map()
  const states = new Map()
  const values = new Map()
  const dataObjects = []
  const deleted = []
  const missionStates = []
  let beforeSave = async () => {}
  let proAccess = true
  let uptime = 0
  let failFlush = false
  const preference = {
    has: async key => values.has(key),
    get: async (key, fallback) => values.has(key) ? values.get(key) : fallback,
    put: async (key, value) => { values.set(key, value) },
    delete: async key => { values.delete(key) },
    flush: async () => {
      if (failFlush) {
        failFlush = false
        throw new Error('disk full')
      }
    },
  }
  function load(file) {
    if (modules.has(file)) return modules.get(file)
    const exports = {}
    modules.set(file, exports)
    const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets', file + '.ets'), 'utf8')
    const js = ts.transpileModule(source, {
      compilerOptions: {
        target: ts.ScriptTarget.ES2020,
        module: ts.ModuleKind.CommonJS,
        experimentalDecorators: true,
      },
    }).outputText
    new Function('require', 'exports', 'ObservedV2', 'Trace', js)(name => {
      if (name === '@kit.ArkUI') {
        return {
          AppStorageV2: {
            connect(_type, key, factory) {
              if (!states.has(key)) states.set(key, factory())
              return states.get(key)
            },
          },
          window: {},
        }
      }
      if (name === '@kit.ArkData') return {
        preferences: { getPreferences: async () => preference },
        distributedDataObject: {
          genSessionId: () => 'generated-session',
          create(context, data) {
            const object = Object.assign(data, {
              on(_event, listener) { this.listener = listener },
              off() { this.listener = undefined },
              async setSessionId(id) { this.sessionId = id },
              async save() { await beforeSave() },
              deliver(payloadJson, sourcePackage) {
                this.payloadJson = payloadJson
                this.sourcePackage = sourcePackage
                this.listener?.(this.sessionId, 'device', 'restored')
              },
            })
            dataObjects.push(object)
            return object
          },
        },
      }
      if (name === '@kit.AbilityKit') return {
        AbilityConstant: {
          ContinueState: { ACTIVE: 1, INACTIVE: 0 },
          OnContinueResult: { AGREE: 0, REJECT: 1, MISMATCH: 2 },
        },
        wantConstant: { Params: { SUPPORT_CONTINUE_PAGE_STACK_KEY: 'stack', SUPPORT_CONTINUE_SOURCE_EXIT_KEY: 'exit' } },
      }
      if (name === '@kit.ArkTS') return {}
      if (name === '@kit.BasicServicesKit') return {
        commonEventManager: {
          Support: {},
          async createSubscriber() { return {} },
          async subscribeToEvent() {},
          unsubscribe() {},
        },
        systemDateTime: { TimeType: {}, getUptime: () => uptime },
      }
      if (name === '@kit.UserAuthenticationKit' || name === '@kit.CryptoArchitectureKit') return {}
      if (name === '@kit.CoreFileKit') return {
        fileIo: { unlinkSync: path => deleted.push(path) },
        fileUri: { getUriFromPath: path => 'file://koma' + path },
      }
      if (name === '../diagnostics/DiagnosticLogger') return { DiagnosticLogger: { info() {}, warn() {}, exception() {} } }
      if (name === '../membership/MembershipService') return { appMembership: { hasProAccess: () => proAccess } }
      if (name === '../theme/KomaPopupOptions') return {}
      if (name === '../sourceRuntime/SourcePackageShare') return { canShareInstalledSourcePackage: () => false }
      if (name === '../sourceRuntime/SourceRuntimeAppRegistry') return { getInstalledSourcePackage: () => undefined }
      if (name === '../i18n/AppStrings') return { AppStrings: { get: key => key } }
      if (name.startsWith('.')) {
        return load(path.posix.normalize(path.posix.join(path.posix.dirname(file), name)))
      }
      throw new Error('Unexpected import ' + name)
    }, exports, () => {}, () => {})
    return exports
  }
  const state = load('state/ContinuationState').connectContinuationState()
  const Store = load('model/ContinuationPreferencesStore').ContinuationPreferencesStore
  const payloadMod = load('continuation/ReaderContinuationPayload')
  return {
    state,
    Store,
    values,
    payloadMod,
    context: {
      filesDir: '/continuation-test',
      distributedFilesDir: '/continuation-test/distributed',
      setMissionContinueState(value, callback) { missionStates.push(value); callback() },
    },
    service: () => load('continuation/ReaderContinuationService').appReaderContinuation,
    privacy: () => new (load('state/LibraryPrivacyState').LibraryPrivacyState)(),
    dataObjects,
    deleted,
    missionStates,
    setProAccess(value) { proAccess = value },
    beforeSave(callback) { beforeSave = callback },
    advanceTime(ms) { uptime += ms },
    failNextFlush() { failFlush = true },
  }
}

test('continuation preferences default to enabled and silent auto-install', async () => {
  const f = fixture()
  const store = new f.Store(f.context)
  assert.equal(f.state.enabled, true)
  assert.equal(f.state.autoInstallMissingSource, true)

  await store.load()
  assert.equal(f.state.enabled, true)
  assert.equal(f.state.autoInstallMissingSource, true)

  await store.saveAutoInstallMissingSource(false)
  assert.equal(f.values.get('continuation.autoInstallMissingSource'), false)
  assert.equal(f.state.autoInstallMissingSource, false)

  await store.saveEnabled(false)
  assert.equal(f.values.get('continuation.enabled'), false)
  assert.equal(f.state.enabled, false)

  f.state.enabled = true
  f.state.autoInstallMissingSource = true
  await new f.Store(f.context).load()
  assert.equal(f.state.enabled, false)
  assert.equal(f.state.autoInstallMissingSource, false)
})

test('failed continuation preference flush rolls back stored and published state', async () => {
  const f = fixture()
  const store = new f.Store(f.context)
  await store.saveEnabled(true)
  f.failNextFlush()
  await assert.rejects(store.saveEnabled(false), /disk full/)
  assert.equal(f.values.get('continuation.enabled'), true)
  assert.equal(f.state.enabled, true)
})

test('source continuation eligibility blocks incognito, locked privacy, non-source works, and continuedAway', () => {
  const { canContinueSourceSession } = fixture().payloadMod
  const base = {
    continuationEnabled: true,
    readerOpen: true,
    readerClosing: false,
    readerRouteVisible: true,
    readerSessionLoading: false,
    continuedAway: false,
    incognitoEnabled: false,
    sourceIncognitoEnabled: false,
    privacyLocked: false,
    sourceKind: 'private_library',
    sourceId: 'zh.dmzj',
    mangaId: '12345',
    chapterId: 'ch-1',
  }
  assert.equal(canContinueSourceSession(base), true)
  assert.equal(canContinueSourceSession({ ...base, continuationEnabled: false }), false)
  assert.equal(canContinueSourceSession({ ...base, readerRouteVisible: false }), false)
  assert.equal(canContinueSourceSession({ ...base, continuedAway: true }), false)
  assert.equal(canContinueSourceSession({ ...base, incognitoEnabled: true }), false)
  assert.equal(canContinueSourceSession({ ...base, sourceIncognitoEnabled: true }), false)
  assert.equal(canContinueSourceSession({ ...base, privacyLocked: true }), false)
  assert.equal(canContinueSourceSession({ ...base, sourceKind: 'local_archive' }), false)
  assert.equal(canContinueSourceSession({ ...base, sourceId: 'mihon:abc' }), false)
  assert.equal(canContinueSourceSession({ ...base, mangaId: '' }), false)
})

test('payload roundtrip, version check, page clamping, and source request builder', () => {
  const {
    CONTINUATION_SCHEMA_VERSION,
    encodeReaderContinuationPayload,
    decodeReaderContinuationPayload,
    isContinuationTargetVersionCompatible,
    resolveContinuationPageIndex,
    buildSourceRequestFromContinuation,
  } = fixture().payloadMod

  const raw = encodeReaderContinuationPayload({
    schemaVersion: CONTINUATION_SCHEMA_VERSION,
    sourceId: 'zh.test',
    sourceName: 'TestSource',
    mangaId: 'm1',
    mangaUrl: 'https://example.com/m/1',
    comicId: 'zh.test:m1',
    title: 'Sample Manga',
    chapterId: 'c5',
    chapterTitle: 'Chapter 5',
    pageIndex: 17,
    totalPages: 24,
    requiresPrivacyAuth: true,
    privateCategoryId: 'priv-1',
    timestamp: 123456,
  })
  const decoded = decodeReaderContinuationPayload(raw)
  assert.ok(decoded)
  assert.equal(decoded.sourceId, 'zh.test')
  assert.equal(decoded.pageIndex, 17)
  assert.equal(decoded.requiresPrivacyAuth, true)
  assert.equal(decoded.privateCategoryId, 'priv-1')

  const req = buildSourceRequestFromContinuation(decoded)
  assert.equal(req.comicId, 'zh.test:m1')
  assert.deepEqual(req.chapterIds, ['c5'])
  assert.equal(req.chaptersResolved, false)

  assert.equal(resolveContinuationPageIndex(17, 24), 17)
  assert.equal(resolveContinuationPageIndex(17, 10), 9)
  assert.equal(resolveContinuationPageIndex(-3, 10), 0)
  assert.equal(resolveContinuationPageIndex(17, 0), 17)

  assert.equal(isContinuationTargetVersionCompatible(27, 28), false)
  assert.equal(isContinuationTargetVersionCompatible(28, 28), true)
  assert.equal(isContinuationTargetVersionCompatible(undefined, 28), true)
  assert.equal(decodeReaderContinuationPayload('{"schemaVersion":99}'), undefined)
  assert.equal(decodeReaderContinuationPayload(raw.replace('zh.test:m1', 'other:m1')), undefined)
})

const outgoing = {
  sourceId: 'zh.test', sourceName: 'Source', comicId: 'zh.test:work', mangaId: 'work', title: 'Work',
  chapterId: 'chapter', pageIndex: 8, totalPages: 20, requiresPrivacyAuth: false,
}

test('continuation stays inactive for a free account and rejects expiry during transfer', async () => {
  const f = fixture()
  const service = f.service()
  const want = { version: 28, targetDevice: 'target' }
  f.setProAccess(false)
  service.attachContext(f.context)
  service.publishActiveReading(outgoing)
  assert.deepEqual(f.missionStates, [0])
  assert.equal(await service.handleOnContinue(f.context, want), 1)
  assert.equal(f.dataObjects.length, 0)

  f.setProAccess(true)
  service.syncMissionContinueState()
  assert.deepEqual(f.missionStates, [0, 1])
  f.beforeSave(async () => f.setProAccess(false))
  assert.equal(await service.handleOnContinue(f.context, want), 1)
  assert.equal(want['koma.continuation.sessionId'], undefined)
  assert.equal(f.dataObjects[0].sessionId, '')
})

test('closing or locking the reader during system save rejects an outdated transfer', async () => {
  const f = fixture()
  const service = f.service()
  service.publishActiveReading(outgoing)
  f.beforeSave(async () => service.publishActiveReading(undefined))
  const want = { version: 28, targetDevice: 'target' }
  assert.equal(await service.handleOnContinue(f.context, want), 1)
  assert.equal(want['koma.continuation.sessionId'], undefined)
  assert.equal(f.dataObjects[0].sessionId, '')

  service.publishActiveReading(outgoing)
  f.beforeSave(async () => {})
  assert.equal(await service.handleOnContinue(f.context, want), 0)
  assert.equal(want['koma.continuation.sessionId'], 'generated-session')
  assert.equal(JSON.parse(f.dataObjects[1].payloadJson).pageIndex, 8)
})

test('the receiver waits for its window, discards superseded tasks and ignores old callbacks', () => {
  const f = fixture()
  const service = f.service()
  const raw = JSON.stringify({ ...outgoing, schemaVersion: 1 })
  const firstFile = '/continuation-test/distributed/koma-continue-1234.koma'
  service.setRestoreGateOpen(false)
  service.beginTargetRestore(f.context, { parameters: { 'koma.continuation.sessionId': 'first' } })
  const oldListener = f.dataObjects[0].listener
  assert.equal(f.dataObjects[0].sourcePackage, undefined)
  f.dataObjects[0].deliver(raw, { uri: 'file://koma' + firstFile, path: firstFile })
  assert.equal(service.consumePendingRestore(), undefined)
  service.beginTargetRestore(f.context, { parameters: { 'koma.continuation.sessionId': 'second' } })
  assert.deepEqual(f.deleted, [firstFile])
  oldListener('first', 'device', 'restored')
  service.setRestoreGateOpen(true)
  assert.equal(service.consumePendingRestore(), undefined)
  f.dataObjects[1].deliver(raw, undefined)
  const transferred = service.consumePendingRestore()
  assert.equal(transferred.payload.pageIndex, 8)
  assert.equal(service.isCurrentRestore(transferred.id), true)
  service.beginTargetRestore(f.context, { parameters: {} })
  assert.equal(service.isCurrentRestore(transferred.id), false)
  service.cleanupDistributedTempFile('/continuation-test/distributed/../private.db')
  assert.deepEqual(f.deleted, [firstFile])
})

test('a transferred private work stays protected after the device locks or its local grant expires', async () => {
  const f = fixture()
  const privacy = f.privacy()
  const protections = []
  await privacy.attach({
    async setWindowPrivacyMode(value) { protections.push(value) },
  }, { on() {}, off() {} })
  privacy.verify = async () => 0

  assert.equal(await privacy.activateContinuationPrivacy(f.context, 'private-a', () => true), 0)
  assert.equal(privacy.privateContinuation('private-a'), true)
  assert.equal(privacy.visibleContinuation('private-a'), true)
  privacy.onBackground()
  f.advanceTime(31_000)
  privacy.onForeground()
  assert.equal(privacy.privateContinuation('private-a'), true)
  assert.equal(privacy.visibleContinuation('private-a'), false)
  assert.equal(protections.at(-1), true)

  assert.equal(await privacy.activateContinuationPrivacy(f.context, 'private-b', () => true), 0)
  assert.equal(privacy.visibleContinuation('private-b'), true)
  assert.equal(privacy.visibleContinuation('private-a'), false)
  privacy.releaseContinuationPrivacy('private-b')
  assert.equal(privacy.privateContinuation('private-b'), false)
  assert.equal(protections.at(-1), true)
  privacy.releaseContinuationPrivacy('private-a')
  await new Promise(resolve => setImmediate(resolve))
  assert.equal(protections.at(-1), false)
})

test('continuation resume avoids rewinding to stale page-1 cloud state and notifies sync on away', async () => {
  const dataSource = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/deviceSync/DeviceSyncData.ets'), 'utf8')
  const factsSource = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/deviceSync/DeviceSyncFacts.ets'), 'utf8')
  const sessionSource = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/model/SourceReaderSession.ets'), 'utf8')
  const compileTs = (code, deps) => {
    const out = ts.transpileModule(code, { compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS } }).outputText
    const mod = { exports: {} }
    new Function('require', 'exports', 'module', out)(name => deps[name] ?? {}, mod.exports, mod)
    return mod.exports
  }
  const data = compileTs(dataSource, {
    './DeviceSyncFacts': compileTs(factsSource, {}),
    './DeviceSyncWire': { isSyncDigest: () => false, syncDigest: s => s },
    './DeviceSyncCaseFold': { syncDefaultCaseFold: s => s.toLowerCase() },
    '../model/LibrarySmartCategory': {},
  })
  const sourceSession = compileTs(sessionSource, { './ReaderChapterSequence': {} })

  const localPage3 = { chapter: 'ch1', page: 2, total: 20, date: 200 }
  const staleRemotePage1 = { chapter: 'ch1', page: 0, total: 20, date: 100 }
  const newerRemotePage6 = { chapter: 'ch1', page: 5, total: 20, date: 350 }
  const newerRemoteRereadPage1 = { chapter: 'ch1', page: 0, total: 20, date: 350 }
  const newerRemoteChapter2 = { chapter: 'ch2', page: 0, total: 18, date: 350 }

  assert.equal(data.continuationResumeResolution(localPage3, staleRemotePage1), 'local')
  assert.equal(data.continuationResumeResolution(localPage3, newerRemotePage6), 'remote')
  assert.equal(data.continuationResumeResolution(localPage3, newerRemoteRereadPage1), 'ask')
  assert.equal(data.continuationResumeResolution(localPage3, newerRemoteChapter2), 'remote')

  const merged = sourceSession.mergeSourceReaderResumeRequest(
    { comicId: 's:w', sourceId: 's', mangaId: 'w', title: 'T', chapterId: 'ch1', chapterIds: ['ch1'], chaptersResolved: false },
    { comicId: 's:w', sourceId: 's', mangaId: 'w', title: 'T', mangaUrl: '/manga/w', sourceName: 'Src',
      chapterId: 'ch1', chapterIds: ['ch1', 'ch2'], chapters: [{ id: 'ch1', title: '1' }, { id: 'ch2', title: '2' }], chaptersResolved: true },
  )
  assert.equal(merged.mangaUrl, '/manga/w')
  assert.deepEqual(merged.chapterIds, ['ch1', 'ch2'])
  assert.equal(merged.chaptersResolved, true)

  const indexSource = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/pages/Index.ets'), 'utf8')
  const syntax = ts.createSourceFile('Index.ts', indexSource.replace(/\bstruct /g, 'class '), ts.ScriptTarget.Latest, true)
  const cls = syntax.statements.find(node => ts.isClassDeclaration(node) &&
    node.members.some(row => row.name?.text === 'handleSourceContinuedAway'))
  const methods = ['handleSourceContinuedAway', 'resumeReaderAfterContinuationAway']
    .map(name => cls.members.find(row => row.name?.text === name).getText(syntax))
    .join('\n')
  const ui = ts.transpileModule('class AwayFlow {' + methods + '}', {
    compilerOptions: { target: ts.ScriptTarget.ES2020 },
  }).outputText

  const calls = []
  const AwayFlow = new Function('appDeviceSync', 'appReaderContinuation', 'continuationResumeResolution',
    'sourceReaderSessionRequestForChapter', ui + '\nreturn AwayFlow')(
    {
      readingContinuedAway: () => calls.push('readingContinuedAway'),
      retainBlockedReading: () => calls.push('retainBlockedReading'),
      waitForReadingSync: async () => ({
        source: 's', work: 'w', facts: [],
        local: localPage3, remote: staleRemotePage1,
      }),
      resolveReadingResumeConflict: async (_c, useRemote) => calls.push(`resolve:${useRemote}`),
      beginReadingChapter: () => calls.push('beginReadingChapter'),
    },
    { setContinuedAway: value => calls.push(`continuedAway:${value}`) },
    data.continuationResumeResolution,
    sourceSession.sourceReaderSessionRequestForChapter,
  )
  const host = new AwayFlow()
  let progress = { comicId: 's:w', chapterId: 'ch1', pageIndex: 2 }
  Object.assign(host, {
    readerOpen: true,
    readerClosing: false,
    readerOpenEpoch: 1,
    readerPageIndex: 2,
    readerSessionPersistenceReady: true,
    continuationRuntime: { continuedAway: true },
    readerSessionConfig: { comicId: 's:w', chapterId: 'ch1', chapterIds: ['ch1'], sourceRuntimeId: 's', title: 'T' },
    activeSourceReaderRequest: { comicId: 's:w', sourceId: 's', mangaId: 'w', title: 'T', chapterId: 'ch1', chapterIds: ['ch1'] },
    incognito: { enabled: false, isSourceEnabled: () => false },
    readingStatisticsRecorder: { setActive: () => {} },
    readerSessionStore: { flush: () => true, getProgress: () => progress },
    isReaderRouteVisible: () => true,
    privateContinuationSession: () => false,
    syncReaderContinuationState: () => {},
    syncReadingSessionActivity: () => {},
    showContinuationAwayDialog: () => {},
    closeContinuationAwayDialog: () => {},
    openSourceReader: async (_req, _i, _o, page) => calls.push(`openSource:${page}`),
    showReadingResumeConflict: () => calls.push('askDialog'),
  })

  host.handleSourceContinuedAway()
  assert.ok(calls.includes('readingContinuedAway'))

  calls.length = 0
  await host.resumeReaderAfterContinuationAway()
  assert.ok(calls.includes('resolve:false'))
  assert.equal(calls.some(c => c.startsWith('openSource:')), false)
  assert.ok(calls.includes('beginReadingChapter'))
})
