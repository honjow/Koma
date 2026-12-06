const assert = require('node:assert/strict')
const { createHash, randomUUID } = require('node:crypto')
const test = require('node:test')
const { readFileSync } = require('node:fs')
const { resolve } = require('node:path')
const ts = require(process.env.KOMA_TYPESCRIPT_PATH ||
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')

function load(path, dependencies = {}, globals = {}) {
  const source = readFileSync(resolve(__dirname, '../entry/src/main/ets', path + '.ets'), 'utf8')
    .replace(/^@ObservedV2\n/gm, '').replace(/@Trace /g, '')
  const { outputText } = ts.transpileModule(source, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  })
  const exports = {}
  const requireFixture = name => dependencies[name] ?? {}
  new Function('exports', 'require', ...Object.keys(globals), outputText)(exports, requireFixture, ...Object.values(globals))
  return exports
}

function membership(enabled) {
  let now = 1000
  let expiryCallback
  let signedIn = true
  let account = { name: 'Fixture', avatar: '', active: true, expiresAt: 2000, benefits: [] }
  const calls = { assets: 0, requests: 0 }
  const { appMembership, MembershipService } = load('membership/MembershipService', {
    './MembershipBuild': { MEMBERSHIP_ENABLED: enabled, MEMBERSHIP_API: 'https://fixture.invalid' },
    './MembershipAccess': load('membership/MembershipAccess', {}, { Date: { now: () => now } }),
    '@kit.ArkTS': { util: {
      TextEncoder: { create: () => ({ encodeInto: text => new TextEncoder().encode(text) }) },
      TextDecoder: { create: () => ({ decodeToString: bytes => new TextDecoder().decode(bytes) }) },
    } },
    '@kit.AssetStoreKit': { asset: {
      Tag: { ALIAS: 'alias', SECRET: 'secret', RETURN_TYPE: 'type', RETURN_LIMIT: 'limit' },
      ReturnType: { ALL: 0 },
      async query() {
        calls.assets++
        return signedIn ? [new Map([['secret', new TextEncoder().encode('fixture-token')]])] : []
      },
      async remove() { signedIn = false },
    } },
    '@kit.NetworkKit': { http: {
      RequestMethod: { GET: 'GET', POST: 'POST' }, HttpDataType: { STRING: 0 },
      createHttp: () => ({
        async request(url, options) {
          calls.requests++
          assert.equal(options.header.Authorization, 'Bearer fixture-token')
          return { responseCode: 200, result: JSON.stringify(url.endsWith('/account') ? account : {}) }
        },
        destroy() {},
      }),
    } },
  }, {
    Date: { now: () => now },
    setTimeout: callback => { expiryCallback = callback; return 1 },
    clearTimeout: () => { expiryCallback = undefined },
  })
  return { appMembership, MembershipService, calls,
    advance(time) { now = time; expiryCallback?.() },
    changeAccount(update) { account = { ...account, ...update } },
  }
}

test('public builds grant Pro capabilities without opening a session', async () => {
  const { appMembership, MembershipService, calls } = membership(false)
  await appMembership.onForeground({})
  assert.equal(appMembership.hasProAccess(), true)
  assert.equal(await MembershipService.backgroundProExpiry(), 0)
  assert.deepEqual(calls, { assets: 0, requests: 0 })
})

test('the translation runtime admits public builds and active members before looking at a page', async () => {
  for (const enabled of [false, true]) {
    const { appMembership, advance } = membership(enabled)
    const runtime = load('readerTranslation/services/ComicTranslationRuntimeService', {
      '../../membership/MembershipService': { appMembership },
      '../KomaTranslationSettings': { KomaTranslationSettings: {
        assertRevision() { throw new Error('reached the existing translation pipeline') },
      } },
    }).ComicTranslationRuntimeService
    if (enabled) {
      await assert.rejects(runtime.runReaderPage({}, {}), /membership_pro_required/)
      await appMembership.start({})
    }
    await assert.rejects(runtime.runReaderPage({}, {}), /reached the existing translation pipeline/)
    if (enabled) {
      advance(2001)
      await assert.rejects(runtime.runReaderPage({}, {}), /membership_pro_required/)
    }
  }
})

test('launcher icon choices keep the existing icon and gate only switches to paid styles', async () => {
  for (const enabled of [true, false]) {
    const { appMembership } = membership(enabled)
    let systemName = 'plum', state
    const writes = []
    const { APP_ICON_OPTIONS, AppIconSettings } = load('model/AppIconSettings', {
      '../membership/MembershipBuild': { MEMBERSHIP_ENABLED: enabled },
      '../membership/MembershipService': { appMembership },
      '@kit.BasicServicesKit': { deviceInfo: { apiAvailable: () => true } },
      '@kit.ArkUI': { AppStorageV2: { connect: (_type, _key, factory) => state ??= factory() } },
      '@kit.AbilityKit': { bundleManager: {
        async getAlternateIcons() {
          return ['plum', 'lake', 'night'].map(iconName => ({ iconName, enabled: systemName === iconName }))
        },
        async setAlternateIcon(name) { writes.push(name); systemName = name },
      } },
    }, { $r: name => name })
    assert.deepEqual(APP_ICON_OPTIONS.slice(0, 2).map(option => option.name), ['', 'night'])
    await AppIconSettings.refresh()
    assert.equal(state.activeName, 'plum')
    if (enabled) {
      await assert.rejects(AppIconSettings.select('lake'), /membership_pro_required/)
      assert.deepEqual(writes, [])
      assert.equal(state.activeName, 'plum')
    }
    await AppIconSettings.select('night')
    assert.equal(state.activeName, 'night')
    await AppIconSettings.select('')
    assert.equal(state.activeName, '')
    if (enabled) await appMembership.start({})
    await AppIconSettings.select('lake')
    assert.deepEqual(writes, ['night', '', 'lake'])
  }
})

test('a cold continuation check can await an account restore already in flight', async () => {
  const { appMembership, calls } = membership(true)
  const startup = appMembership.start({})
  await appMembership.onForeground({})
  assert.equal(appMembership.hasProAccess(), true)
  await startup
  assert.equal(calls.assets, 1)
  assert.equal(calls.requests, 1)
})

test('verified expiry, restored rights and logout apply to foreground and background access', async () => {
  const { appMembership, MembershipService, advance, changeAccount } = membership(true)
  assert.equal(appMembership.hasProAccess(), false)
  await appMembership.onForeground({})
  assert.equal(appMembership.hasProAccess(), true)
  assert.equal(await MembershipService.backgroundProExpiry(), 2000)
  advance(2000)
  assert.equal(appMembership.activePro, false)
  assert.equal(appMembership.hasProAccess(), false)
  assert.equal(await MembershipService.backgroundProExpiry(), -1)
  changeAccount({ expiresAt: 0 })
  await appMembership.onForeground({})
  assert.equal(appMembership.hasProAccess(), true)
  changeAccount({ active: false })
  await appMembership.onForeground({})
  assert.equal(appMembership.hasProAccess(), false)
  assert.equal(await MembershipService.backgroundProExpiry(), -1)
  changeAccount({ active: true })
  await appMembership.onForeground({})
  assert.equal(await appMembership.logout(), true)
  assert.equal(appMembership.hasProAccess(), false)
  assert.equal(await MembershipService.backgroundProExpiry(), -1)
})

test('commercial readers fall back to the two basic models and can remove downloaded VIP files', async () => {
  const state = load('state/ReaderModeState')
  const { ReaderSuperResolutionModel: model } = state
  const registry = load('model/ReaderSuperResolutionModelRegistry', {
    '../state/ReaderModeState': state,
    './ReaderNativeSuperResolution': load('model/ReaderNativeSuperResolution'),
  })
  const { ReaderSuperResolutionModelRegistry } = registry
  const commercial = membership(true)
  const files = new Set()
  const context = { filesDir: '/models-fixture' }
  const { ReaderSuperResolutionModelService: service } = load('model/ReaderSuperResolutionModelService', {
    '@kit.BasicServicesKit': { deviceInfo: { apiAvailable: () => true } },
    '@kit.CoreFileKit': { fileIo: { unlinkSync: path => files.delete(path) } },
    '../membership/MembershipService': commercial,
    '../state/ReaderModeState': state,
    './ReaderSuperResolutionModelRegistry': registry,
    './ReaderModelAssetValidation': { validateReaderModelAsset: async path => files.has(path) },
  }, { canIUse: () => true })
  const basic = [model.WAIFU2X_PHOTO_NOISE0_2X, model.QUICKSRNET_MEDIUM_2X]
  const downloadedVip = model.WAIFU2X_ART_NOISE0_2X
  const downloadable = [...basic, downloadedVip]
  for (const id of downloadable) {
    const definition = ReaderSuperResolutionModelRegistry.find(id)
    const dir = context.filesDir + '/reader-super-resolution-models/' + definition.directoryName
    files.add(dir + '/' + definition.paramFileName)
    files.add(dir + '/' + definition.modelFileName)
    files.add(context.filesDir + '/' + definition.acceleratedModelFileName)
  }

  assert.deepEqual(service.definitions().map(definition => definition.id).filter(id => service.canUseInReader(id)), basic)
  assert.equal(await service.isInstalled(context, downloadedVip), true)
  await assert.rejects(service.install(context, model.SYSTEM_CORE_VISION), /membership_pro_required/)
  await assert.rejects(service.install(context, downloadedVip), /membership_pro_required/)
  for (const id of basic) await service.install(context, id)
  assert.equal(service.effectiveReaderModel(model.SYSTEM_CORE_VISION, [model.SYSTEM_CORE_VISION]), model.NONE)
  // Keep the pre-existing catalog priority when both basic models are installed.
  assert.equal(service.effectiveReaderModel(model.SYSTEM_CORE_VISION, await service.installedModels(context)),
    model.WAIFU2X_PHOTO_NOISE0_2X)
  assert.equal(service.effectiveReaderModel(model.SYSTEM_CORE_VISION, [model.QUICKSRNET_MEDIUM_2X]),
    model.QUICKSRNET_MEDIUM_2X)
  service.remove(context, downloadedVip)
  assert.equal(await service.isInstalled(context, downloadedVip), false)
  for (const id of basic) assert.equal(await service.isInstalled(context, id), true)

  await commercial.appMembership.onForeground({})
  assert.equal(service.effectiveReaderModel(model.SYSTEM_CORE_VISION, basic), model.SYSTEM_CORE_VISION)
  commercial.advance(2000)
  assert.equal(service.effectiveReaderModel(model.SYSTEM_CORE_VISION, basic), model.WAIFU2X_PHOTO_NOISE0_2X)
})

test('private library quota serializes protocols, retains saved slots and permits reuse after removal', async () => {
  const { appMembership, changeAccount } = membership(true)
  changeAccount({ active: false })
  const values = new Map()
  const preferences = {
    get: async (key, fallback) => values.get(key) ?? fallback,
    has: async key => values.has(key),
    put: async (key, value) => values.set(key, value),
    delete: async key => values.delete(key),
    flush: async () => {},
  }
  const { KomgaAuthKind } = load('remote/KomgaModels')
  const { OpdsVersion } = load('remote/OpdsModels')
  const { RemoteServerStore } = load('model/RemoteServerStore', {
    '../membership/MembershipService': { appMembership },
    '../i18n/AppStrings': { AppStrings: { get: key => key } },
    './BackupRestoreActivity': load('model/BackupRestoreActivity'),
    '@kit.ArkData': { preferences: { getPreferences: async () => preferences } },
    '@kit.ArkTS': {
      buffer: { from: (value, encoding) => Uint8Array.from(Buffer.from(value, encoding)) },
      util: { generateRandomUUID: randomUUID },
    },
    '@kit.CryptoArchitectureKit': { cryptoFramework: { createMd: algorithm => {
      const hash = createHash(algorithm)
      return { updateSync: input => hash.update(input.data), digestSync: () => ({ data: hash.digest() }) }
    } } },
    '../remote/KomgaModels': { KomgaAuthKind },
    '../remote/KomgaClient': load('remote/KomgaClient'),
    '../remote/KavitaClient': load('remote/KavitaClient'),
    '../remote/WebDavClient': load('remote/WebDavClient'),
    '../remote/WebDavModels': load('remote/WebDavModels'),
    '../remote/OpdsParser': load('remote/OpdsParser'),
    '../remote/OpdsModels': { OpdsVersion },
  })
  const context = { filesDir: '/private-library-fixture' }
  const first = new RemoteServerStore(context)
  const second = new RemoteServerStore(context)
  for (const store of [first, second]) {
    store.readCredentialAssetPayload = async () => undefined
    store.deleteCredentialAsset = async () => {}
  }
  const komga = { baseUrl: 'https://komga.fixture.invalid', authKind: KomgaAuthKind.NONE }
  const opds = { rootUrl: 'https://opds.fixture.invalid', version: OpdsVersion.AUTO }
  const pending = await Promise.allSettled([first.saveKomga(komga), second.saveOpds(opds)])
  assert.equal(pending[0].status, 'fulfilled')
  assert.equal(pending[1].status, 'rejected')
  assert.equal(pending[1].reason.resourceKey, 'membership_private_library_limit')
  assert.equal(await second.loadOpds(), undefined)
  changeAccount({ active: true })
  await appMembership.onForeground({})
  await second.saveOpds(opds)
  changeAccount({ active: false })
  await appMembership.onForeground({})
  assert.equal((await first.loadKomga()).server.baseUrl, komga.baseUrl)
  assert.equal((await second.saveOpds(opds)).server.rootUrl, opds.rootUrl)
  const snapshot = [...values]
  const dav = { baseUrl: 'https://dav.fixture.invalid' }
  await assert.rejects(second.saveWebDav(dav), /membership_private_library_limit/)
  assert.deepEqual([...values], snapshot)
  await first.clearKomga()
  await second.clearOpds()
  assert.equal((await second.saveWebDav(dav)).server.baseUrl, dav.baseUrl)
})

test('the update coordinator admits manual checks for free accounts', async () => {
  let checks = 0
  const summary = { results: [], checkedAt: 1000, totalCount: 0 }
  const noop = () => {}
  const { appMembership } = membership(true)
  const { requestLibraryUpdateCheck } = load('model/LibraryUpdateCoordinator', {
    '../membership/MembershipService': { appMembership },
    '../diagnostics/DiagnosticLogger': { DiagnosticLogger: { info: noop, warn: noop, exception: noop } },
    './BackupRestoreActivity': load('model/BackupRestoreActivity'),
    './LibraryUpdatePreferencesStore': { LibraryUpdatePreferencesStore: class { async load() {} } },
    './LibraryAutomationPreferencesStore': { LibraryAutomationPreferencesStore: class { async load() { return {} } } },
    './KomaContentStorage': { ensureKomaContentStorageBase: async () => '/test', komaRuntimeStorageKey: () => '/test' },
    './ReaderSessionStore': { appReaderSessionStore: () => ({}) },
    './RemoteServerStore': { RemoteServerStore: class {} },
    './LibraryUpdateService': { LibraryUpdateService: class {
      async checkLibraryUpdates() { checks++; return summary }
    } },
    './LibraryUpdateResultStore': {
      LibraryUpdateResultStore: class { async saveJobSnapshot() {} async save() {} },
      createLibraryUpdateJobSnapshot: noop, completedLibraryUpdateJobSnapshot: noop,
      setLatestLibraryUpdateJobSnapshot: noop, setLatestLibraryUpdateSummary: noop,
    },
    './LibraryChapterUpdates': { committedLibraryChapterUpdates: () => [] },
    './LibraryAutomaticDownload': { enqueueAutomaticallyAddedChapters: async () => {} },
    '../state/AppForegroundState': { connectAppForegroundState: () => ({ active: true }) },
    '../state/LibraryUpdateState': { LibraryUpdateStateBridge: { setBusy: noop, notifyCompleted: noop } },
  })
  const request = { context: { filesDir: '/test' }, libraryStore: {}, sourceRegistry: {} }
  assert.equal((await requestLibraryUpdateCheck({ ...request, reason: 'due' })).status, 'not-due')
  assert.equal(checks, 0)
  assert.equal((await requestLibraryUpdateCheck({ ...request, reason: 'manual' })).summary, summary)
  assert.equal(checks, 1)
})

test('loss of Pro pauses pending automatic downloads without deleting the pending chapters', async () => {
  let allowed = true
  const pending = new Map()
  const queued = []
  const membership = { appMembership: { hasProAccess: () => allowed } }
  const activity = load('model/BackupRestoreActivity')
  const downloads = load('model/LibraryAutomaticDownload', {
    '../membership/MembershipService': membership,
    './BackupRestoreActivity': activity,
    './LibraryAutomationPreferencesStore': { LibraryAutomationPreferencesStore: class {
      async load() { return { autoDownloadNewChapters: true } }
    } },
    './LibraryAutomationPolicy': { comicMatchesAutomationCategories: () => true },
    './LibraryBatchDownloadQueue': { LibraryBatchDownloadQueue: class {
      prepare([comicId]) { return { targets: [{ chapterId: 'new', comicId }] } }
      async enqueue(targets, _unreadOnly, automatic) {
        assert.equal(automatic, true)
        queued.push(...targets)
      }
    } },
    './KomaContentStorage': { ensureKomaContentStorageBase: async () => '/test', komaRuntimeStorageKey: () => '/test' },
    './GeneratedDownloadWork': {
      saveGeneratedDownloadWork: async (_context, _queue, items) => {
        for (const item of items) pending.set(item.chapterId, item)
        allowed = false
      },
      readGeneratedDownloadWork: async () => [...pending.values()],
      removeGeneratedDownloadWork: async (_context, _queue, items) => {
        for (const item of items) pending.delete(item.chapterId)
      },
    },
  })
  const chapter = { comicId: 'comic', chapterId: 'new' }
  const library = { getComic: id => ({ id }) }
  await downloads.enqueueAutomaticallyAddedChapters({}, library, {}, [chapter])
  assert.deepEqual(queued, [])
  assert.deepEqual([...pending.values()], [chapter])
  await downloads.enqueueAutomaticallyAddedChapters({}, library, {}, [{ ...chapter, chapterId: 'later' }])
  assert.deepEqual([...pending.values()], [chapter])
  allowed = true
  await downloads.drainPendingAutomaticChapters({}, library, {})
  assert.deepEqual(queued, [chapter])
  assert.equal(pending.size, 0)
})
