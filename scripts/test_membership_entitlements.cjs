const assert = require('node:assert/strict')
const { createHash, randomUUID, generateKeyPairSync, sign, verify } = require('node:crypto')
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
  const requireFixture = name => name === '../Sha256' ? load('Sha256', dependencies) : dependencies[name] ?? {}
  new Function('exports', 'require', ...Object.keys(globals), outputText)(exports, requireFixture, ...Object.values(globals))
  return exports
}

function membership(enabled, checkout = {}) {
  let now = 1000
  let expiryCallback
  let profile = { openId: 'fixture-account', name: 'Fixture', avatar: '' }
  let entitlement = { expiresAt: 2000, subscription: false, autoRenews: false }
  let active = true
  let catalogConfigured = true
  let rejectPurchaseQuery = false
  let savedVipBadges
  let currentAccount = 'fixture-account'
  const calls = { assets: 0, purchases: 0, logins: 0 }
  const { appMembership, MembershipService } = load('membership/MembershipService', {
    './MembershipBuild': { MEMBERSHIP_ENABLED: enabled },
    './MembershipAccess': load('membership/MembershipAccess', {}, { Date: { now: () => now } }),
    '@kit.ArkData': { preferences: {
      async getPreferences() {
        return {
          async get(_key, fallback) { return savedVipBadges ?? fallback },
          async put(_key, value) { savedVipBadges = value },
          async flush() {},
        }
      },
    } },
    '@kit.IAPKit': { iap: {
      ProductType: { NONCONSUMABLE: 1, AUTORENEWABLE: 2 },
      IAPErrorCode: { USER_CANCELED: 1, PRODUCT_OWNED: 2 },
      async finishPurchase(_context, order) { await checkout.finish?.(order) },
    } },
    './HuaweiMembershipPurchases': { HuaweiMembershipPurchases: class {
      configured() { return catalogConfigured }
      async beginPurchase() { return checkout.begin?.() }
      async environment() { return 'SANDBOX' }
      async receipt() { return checkout.receipt?.() }
      async refresh() {
        calls.purchases++
        if (rejectPurchaseQuery) throw new Error('IAP unavailable')
        return active ? entitlement : undefined
      }
    } },
    '@kit.ArkTS': { util: {
      TextEncoder: { create: () => ({ encodeInto: text => new TextEncoder().encode(text) }) },
      TextDecoder: { create: () => ({ decodeToString: bytes => new TextDecoder().decode(bytes) }) },
      generateRandomUUID: () => 'request-state',
    } },
    '@kit.AccountKit': { authentication: {
      State: { AUTHORIZED: 1 },
      IdType: { OPEN_ID: 0 },
      HuaweiIDProvider: class {
        createAuthorizationWithHuaweiIDRequest() { return {} }
        async getHuaweiIDState({ idValue }) { return { state: currentAccount === idValue ? 1 : 2 } }
      },
      AuthenticationController: class {
        async executeRequest(request) {
          calls.logins++
          assert.equal(request.forceAuthorization, true)
          return { state: request.state, data: { openID: currentAccount, nickName: 'Fixture' } }
        }
      },
    } },
    '@kit.AssetStoreKit': { asset: {
      Tag: { ALIAS: 'alias', SECRET: 'secret', RETURN_TYPE: 'type', RETURN_LIMIT: 'limit',
        ACCESSIBILITY: 'accessibility', CONFLICT_RESOLUTION: 'conflict' },
      ReturnType: { ALL: 0 }, Accessibility: { DEVICE_FIRST_UNLOCKED: 0 }, ConflictResolution: { OVERWRITE: 0 },
      async query() {
        calls.assets++
        return profile ? [new Map([['secret', new TextEncoder().encode(JSON.stringify(profile))]])] : []
      },
      async add(values) { profile = JSON.parse(new TextDecoder().decode(values.get('secret'))) },
      async remove() { profile = undefined },
    } },
  }, {
    Date: { now: () => now },
    setTimeout: callback => { expiryCallback = callback; return 1 },
    clearTimeout: () => { expiryCallback = undefined },
  })
  return { appMembership, MembershipService, calls,
    advance(time) { now = time; expiryCallback?.() },
    configureCatalog(value) { catalogConfigured = value },
    failPurchaseQuery() { rejectPurchaseQuery = true },
    changeAccount({ active: enabled, ...update }) {
      if (enabled !== undefined) active = enabled
      entitlement = { ...entitlement, ...update }
    },
    switchHuaweiAccount(account) { currentAccount = account },
  }
}

test('public builds grant Pro capabilities without opening a session', async () => {
  const { appMembership, MembershipService, calls } = membership(false)
  await appMembership.onForeground({})
  assert.equal(appMembership.hasProAccess(), true)
  assert.equal(appMembership.shouldShowVipBadges(), false)
  assert.equal(await MembershipService.backgroundProExpiry(), 0)
  assert.deepEqual(calls, { assets: 0, purchases: 0, logins: 0 })
})

test('the VIP badge preference hides feature markers for active members and survives startup', async () => {
  const { appMembership, MembershipService, advance } = membership(true)
  await appMembership.start({})
  assert.equal(appMembership.shouldShowVipBadges(), true)
  assert.equal(appMembership.hideVipBadges, false)

  assert.equal(await appMembership.setVipBadgesHidden({}, true), true)
  assert.equal(appMembership.shouldShowVipBadges(), false)
  assert.equal(appMembership.hasProAccess(), true)

  const reopened = new MembershipService()
  await reopened.start({})
  assert.equal(reopened.hideVipBadges, true)
  assert.equal(reopened.shouldShowVipBadges(), false)
  advance(2001)
  assert.equal(reopened.hasProAccess(), false)
  assert.equal(reopened.shouldShowVipBadges(), true)
  assert.equal(reopened.hideVipBadges, true)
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
  assert.equal(calls.purchases, 1)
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

test('active subscribers can purchase lifetime access without starting another subscription', async () => {
  const { appMembership, changeAccount } = membership(true)
  const lifetime = { id: 'lifetime', type: 1 }
  const yearly = { id: 'yearly', type: 2 }
  changeAccount({ subscription: true, productId: 'monthly' })
  await appMembership.onForeground({})
  assert.equal(appMembership.account.productId, 'monthly')
  assert.equal(appMembership.canPurchaseProduct(lifetime), true)
  assert.equal(appMembership.canPurchaseProduct(yearly), false)

  changeAccount({ expiresAt: 0, subscription: false, productId: 'lifetime' })
  await appMembership.onForeground({})
  assert.equal(appMembership.canPurchaseProduct(lifetime), false)
  assert.equal(appMembership.canPurchaseProduct(yearly), false)

  changeAccount({ active: false })
  await appMembership.onForeground({})
  assert.equal(appMembership.canPurchaseProduct(yearly), true)
})

test('a subscriber upgrading to lifetime reports success only after the new order is delivered', async () => {
  let canceled = true
  let order = {}
  const finish = { purchaseOrderId: 'fixture-order' }
  const finished = []
  const { appMembership, changeAccount } = membership(true, {
    begin() {
      if (canceled) throw Object.assign(new Error('canceled'), { code: 1 })
      return 'fixture-receipt'
    },
    receipt: () => order,
    finish(value) {
      assert.equal(appMembership.hasProAccess(), true)
      assert.equal(appMembership.account.productId, lifetime.id)
      finished.push(value)
    },
  })
  const lifetime = { id: 'lifetime', type: 1 }
  changeAccount({ subscription: true, productId: 'monthly' })
  await appMembership.onForeground({})

  assert.equal(await appMembership.purchase({}, lifetime), false)
  assert.equal(appMembership.purchaseMessage, '')
  canceled = false
  assert.equal(await appMembership.purchase({}, lifetime), false)
  assert.equal(appMembership.account.productId, 'monthly')
  assert.equal(appMembership.purchaseMessage, 'membership_purchase_failed')

  order = { grant: { expiresAt: 0, productId: lifetime.id, subscription: false, autoRenews: false }, finish }
  assert.equal(await appMembership.purchase({}, lifetime), true)
  assert.equal(appMembership.account.productId, lifetime.id)
  assert.equal(appMembership.busy, false)
  assert.deepEqual(finished, [finish])
})

test('Huawei ES256 wire signatures convert to the encoding expected by signature verification', () => {
  const { encodeEs256Signature } = load('membership/HuaweiPurchaseSignature')
  const { publicKey, privateKey } = generateKeyPairSync('ec', { namedCurve: 'prime256v1' })
  const assertion = Buffer.from('fixture.header-payload')
  const raw = sign('sha256', assertion, { key: privateKey, dsaEncoding: 'ieee-p1363' })
  const der = encodeEs256Signature(raw)
  assert.equal(verify('sha256', assertion, publicKey, der), true)
  assert.equal(verify('sha256', Buffer.from('changed'), publicKey, der), false)
  assert.throws(() => encodeEs256Signature(raw.subarray(1)), /invalid_iap_signature/)
})

test('verified Huawei pending orders grant before delivery and refund or empty ownership removes access', async () => {
  const plan = { id: 'fixture-lifetime', type: 1 }
  const context = { resourceManager: {
    getRawFileContentSync: () => new TextEncoder().encode(JSON.stringify({ applicationId: 'fixture-app', products: [plan] })),
  } }
  const order = { environment: 'SANDBOX', applicationId: 'fixture-app', productId: plan.id, productType: '1',
    purchaseOrderId: 'fixture-order', purchaseToken: 'fixture-token', purchaseTime: 1000, finishStatus: '2' }
  const receipt = fields => JSON.stringify({ type: 1, jwsPurchaseOrder: JSON.stringify({ ...order, ...fields }) })
  const calls = []
  let pending = [receipt({})]
  let owned = []
  const { HuaweiMembershipPurchases } = load('membership/HuaweiMembershipPurchases', {
    './MembershipBuild': { MEMBERSHIP_DEBUG_BUILD: true },
    './HuaweiPurchaseSignature': { HuaweiPurchaseSignature: class {
      async verify(_context, fixture) { return JSON.parse(fixture) }
    } },
    '@kit.ArkTS': { util: { TextDecoder: { create: () => ({ decodeToString: bytes => new TextDecoder().decode(bytes) }) } } },
    '@kit.IAPKit': { iap: {
      ProductType: { NONCONSUMABLE: 1, AUTORENEWABLE: 2, NONRENEWABLE: 3 },
      PurchaseQueryType: { UNFINISHED: 1, CURRENT_ENTITLEMENT: 2 },
      async queryEnvironmentStatus() {},
      async isSandboxActivated() { return true },
      async queryPurchases(_context, parameters) { return { purchaseDataList: parameters.queryType === 1 ? pending : owned } },
      async finishPurchase(_context, value) { calls.push(value.purchaseOrderId) },
    } },
  })
  const kit = new HuaweiMembershipPurchases(context)
  const deliver = async value => { calls.push(value.expiresAt) }
  assert.equal((await kit.refresh(context, deliver)).expiresAt, 0)
  assert.deepEqual(calls, [0, 'fixture-order'])
  pending = []
  owned = [receipt({ purchaseOrderRevocationReasonCode: '1', finishStatus: '1' })]
  assert.equal(await kit.refresh(context, deliver), undefined)
  owned = [receipt({ applicationId: 'different-app', finishStatus: '1' })]
  await assert.rejects(kit.refresh(context, deliver), /invalid_iap_order/)
})

test('direct Huawei authorization restores App rights and changing the system account clears access', async () => {
  const { appMembership, MembershipService, calls, switchHuaweiAccount } = membership(true)
  await appMembership.onForeground({})
  assert.equal(appMembership.hasProAccess(), true)
  switchHuaweiAccount('replacement-account')
  assert.equal(await MembershipService.backgroundProExpiry(), -1)
  await appMembership.onForeground({})
  assert.equal(appMembership.account, undefined)
  assert.equal(appMembership.hasProAccess(), false)
  await appMembership.login({})
  assert.equal(calls.logins, 1)
  assert.equal(appMembership.hasProAccess(), true)
  assert.equal(await appMembership.logout(), true)
  assert.equal(await MembershipService.backgroundProExpiry(), -1)
})

test('restoring purchases updates entitlements without replacing the catalogue or its feedback', async () => {
  const { appMembership, changeAccount, configureCatalog, failPurchaseQuery } = membership(true)
  changeAccount({ active: false })
  await appMembership.onForeground({})
  const products = [{ id: 'lifetime' }]
  appMembership.products = products
  appMembership.purchaseMessage = 'membership_catalog_failed'

  configureCatalog(false)
  assert.equal(await appMembership.restore({}), 'membership_no_products')
  assert.equal(appMembership.hasProAccess(), false)
  assert.equal(appMembership.purchaseMessage, 'membership_catalog_failed')

  configureCatalog(true)
  changeAccount({ active: true })
  assert.equal(await appMembership.restore({}), 'membership_restore_done')
  assert.equal(appMembership.hasProAccess(), true)
  assert.equal(appMembership.products, products)
  assert.equal(appMembership.purchaseMessage, 'membership_catalog_failed')

  failPurchaseQuery()
  assert.equal(await appMembership.restore({}), 'membership_restore_partial')
  assert.equal(appMembership.products, products)
  assert.equal(appMembership.purchaseMessage, 'membership_catalog_failed')
  assert.equal(appMembership.busy, false)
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

test('offer presentation only shows verified trial eligibility and a matching active schedule', () => {
  const iap = {
    ProductType: { NONCONSUMABLE: 1, AUTORENEWABLE: 2 },
    ProductStatus: { VALID: 0 },
    PeriodUnit: { DAY: 0, WEEK: 1, MONTH: 2, YEAR: 3 },
    OfferType: { INTRODUCTORY: 0 },
    OfferPaymentMode: { FREE_TRIAL: 1 },
  }
  const { membershipOffer, parseMembershipLaunchOffer } = load('membership/MembershipOffers', {
    '@kit.IAPKit': { iap },
    '../i18n/AppStrings': { AppStrings: { get: key => key, format: (key, value) => key + ':' + value } },
  })
  const trial = { offerType: 0, paymentMode: 1, periodUnit: 1, periodCount: 1, microPrice: 0, localPrice: '¥0' }
  const monthly = { id: 'month', type: 2, localPrice: '¥6', subscriptionInfo: {
    periodUnit: 2, periodCount: 1, hasEligibilityForIntroOffer: false, introductoryOffer: trial,
  } }
  const trialOffer = membershipOffer(monthly, undefined, 0)
  assert.equal(trialOffer.kind, 'monthly')
  assert.equal(trialOffer.trialPrice, '¥0')
  assert.equal(trialOffer.trialPeriod, 'membership_period_day:7')
  monthly.subscriptionInfo.hasEligibilityForIntroOffer = true
  assert.equal(membershipOffer(monthly, undefined, 0).trialPeriod, '')
  delete monthly.subscriptionInfo.hasEligibilityForIntroOffer
  assert.equal(membershipOffer(monthly, undefined, 0).trialPrice, '')
  monthly.subscriptionInfo.periodCount = 12
  assert.equal(membershipOffer(monthly, undefined, 0).kind, 'yearly')

  const lifetime = { id: 'lifetime', type: 1, localPrice: '¥119', microPrice: 119000000,
    originalMicroPrice: 119000000, currency: 'CNY' }
  const startsAt = '2026-12-08T00:00:00+08:00'
  const endsAt = '2027-01-06T23:59:59+08:00'
  const config = { productId: lifetime.id, startsAt, endsAt, currency: 'CNY', priceFen: 7900, referenceMicroPrice: 119000000 }
  const campaign = parseMembershipLaunchOffer(JSON.stringify(config))
  const active = membershipOffer(lifetime, campaign, Date.parse(startsAt))
  assert.equal(active.price, '¥79')
  assert.equal(active.referencePrice, '¥119')
  assert.equal(active.deadline, '2027-01-06')
  const expired = membershipOffer(lifetime, campaign, Date.parse(endsAt))
  assert.equal(expired.price, '¥119')
  assert.equal(expired.referencePrice, '')
  assert.equal(expired.deadline, '')
  const midnightCutoff = '2027-03-01T00:00:00+08:00'
  const overnightCampaign = parseMembershipLaunchOffer(JSON.stringify({ ...config, endsAt: midnightCutoff }))
  const lastSecond = membershipOffer(lifetime, overnightCampaign, Date.parse(midnightCutoff) - 1000)
  assert.equal(lastSecond.deadline, '2027-02-28')
  assert.equal(lastSecond.price, '¥79')
  assert.equal(membershipOffer(lifetime, overnightCampaign, Date.parse(midnightCutoff)).price, '¥119')
  const adjusted = { ...lifetime, microPrice: 79000000, originalMicroPrice: 79000000, localPrice: '¥79.00' }
  const adjustedOffer = membershipOffer(adjusted, overnightCampaign, Date.parse(startsAt))
  assert.equal(adjustedOffer.referencePrice, '¥119')
  assert.equal(adjustedOffer.deadline, '2027-02-28')
  const mismatched = { ...adjusted, microPrice: 89000000, originalMicroPrice: 119000000, localPrice: '¥89.00' }
  assert.equal(membershipOffer(mismatched, overnightCampaign, Date.parse(startsAt)).price, '¥89.00')
  assert.equal(membershipOffer(mismatched, overnightCampaign, Date.parse(startsAt)).deadline, '')
  const start = Date.parse(startsAt)
  assert.equal(membershipOffer(lifetime, campaign, start - 1).price, '¥119')
  assert.equal(membershipOffer({ ...lifetime, currency: 'EUR' }, campaign, start).price, '¥119')
  assert.equal(membershipOffer({ ...lifetime, id: 'different-sku' }, campaign, start).price, '¥119')
  assert.equal(membershipOffer({ ...lifetime, originalMicroPrice: 99000000 }, campaign, start).price, '¥119')
  assert.equal(parseMembershipLaunchOffer(JSON.stringify({ ...config, startsAt: '2026-11-31T00:00:00+08:00' })), undefined)
  assert.equal(parseMembershipLaunchOffer(JSON.stringify({ ...config, priceFen: 11900 })), undefined)
  assert.equal(parseMembershipLaunchOffer('{}'), undefined)
})

test('the Huawei remote config reader clears the launch offer when the parameter is removed or fetch fails', async () => {
  const offers = load('membership/MembershipOffers')
  let current = JSON.stringify({ productId: 'fixture-lifetime', startsAt: '2026-12-08T00:00:00+08:00',
    endsAt: '2026-12-31T23:59:59+08:00', currency: 'CNY', priceFen: 7980, referenceMicroPrice: 119000000 })
  let initializationCount = 0
  let fetches = 0
  const { loadHuaweiMembershipLaunchOffer } = load('membership/HuaweiMembershipLaunchConfig', {
    './MembershipOffers': offers,
    '@kit.ArkTS': { util: { TextDecoder: { create: () => ({ decodeToString: data => data }) } } },
    '@hw-agconnect/remote-config': { default: {
      initialize: () => { initializationCount++ },
      fetch: async () => {
        fetches++
        if (current === null) throw new Error('network unavailable')
        return { getValue: key => key === 'koma_membership_launch_offer' ? current : undefined }
      },
    } },
  })
  const context = { resourceManager: { getRawFileContentSync: () => JSON.stringify({ productId: 'project',
    appId: 'app', clientId: 'client', apiKey: 'placeholder' }) } }
  const [offer, concurrentOffer] = await Promise.all([
    loadHuaweiMembershipLaunchOffer(context), loadHuaweiMembershipLaunchOffer(context),
  ])
  assert.equal(offer.price, '¥79.80')
  assert.equal(concurrentOffer, offer)
  assert.equal(initializationCount, 1)
  assert.equal(fetches, 1)
  current = undefined
  assert.equal(await loadHuaweiMembershipLaunchOffer(context), undefined)
  current = null
  assert.equal(await loadHuaweiMembershipLaunchOffer(context), undefined)
})
