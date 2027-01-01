const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const root = path.join(__dirname, '../entry/src/main/ets')
function subject(file, owner, methods, globals) {
  if (owner === 'SourcePackageManagerPage') methods = methods.concat('packageInstallAdmissionBlocked', 'refreshCommittedPackage', 'packageInstallFailureReason')
  if (owner === 'SourceIndexService') methods = methods.concat('subscriptionEpoch')
  const source = fs.readFileSync(path.join(root, file), 'utf8').replace(/\bstruct /g, 'class ')
  const tree = ts.createSourceFile(file, source, ts.ScriptTarget.Latest, true)
  const cls = tree.statements.find(n => ts.isClassDeclaration(n) && n.name?.getText(tree) === owner)
  // Include both accessors so installing a replacement list also invalidates
  // the same derived lookups as the real manager.
  const selected = cls.members.filter(n => methods.includes(n.name?.getText(tree)) ||
    ts.isGetAccessorDeclaration(n) || ts.isSetAccessorDeclaration(n))
  const body = selected.map(n => n.getText(tree).replace(/@Computed\b|@Monitor\([^\n]*\)/g, '')).join('\n')
  const exports = {}
  vm.runInNewContext(ts.transpileModule(`export class Subject {${body}}`, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
  }).outputText, { exports, console, sourceSettingsDescriptorsCurrent: () => true, ...globals })
  return Object.assign(new exports.Subject(), {catalogFilters:new SourceCatalogFilterState(),chrome:{search:{query:''}},localImport:{busy:false},batch:{},packages:[],indexEntries:[],managerCache:{retireCheck(){},rememberSavedIndex(){},recordInstalledPackage(){}}})
}
function productionModule(file, bindings = {}, names) {
  let source = fs.readFileSync(path.join(root, file), 'utf8')
  if (names) {
    const tree = ts.createSourceFile(file, source, ts.ScriptTarget.Latest, true)
    source = tree.statements.filter(n => ts.isVariableStatement(n)
      ? n.declarationList.declarations.every(declaration => names.includes(declaration.name.getText(tree)))
      : names.includes(n.name?.getText(tree))).map(n => n.getText(tree)).join('\n')
  }
  source = source.replace(/^import[\s\S]*?from '[^']+'\n/gm, '').replace(/@ObservedV2/g, '').replace(/@Trace /g, '')
  const exports = {}
  vm.runInNewContext(ts.transpileModule(source, {compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020}}).outputText,
    {exports, console, JSON, Map, Set, Promise, ...bindings})
  return exports
}
const presentation = productionModule('model/SourceCatalogPresentation.ets')
const { SourceCatalogFilterState } = productionModule('state/SourceCatalogFilterState.ets',
  { ...presentation, AppStrings: { effectiveLocale: () => 'zh-CN' } })
const { SourceCatalogStyle } = productionModule('state/SourceCatalogMotion.ets',
  productionModule('state/LibraryMotion.ets', {}, ['LibraryContentMotion']), ['SourceCatalogStyle'])
const { ListDisclosureMotion } = productionModule('components/ui/ListDisclosureContent.ets',
  { FrameCallback: class {} },
  ['LIST_DISCLOSURE_MS', 'SOURCE_ROW_HEIGHT', 'DisclosureLayoutFrame', 'ListDisclosureMotion'])
const scrollBindings = { Scroller: class {} }
const { SourceCatalogPageChrome } = productionModule('state/SourceCatalogPageChrome.ets',
  { ...productionModule('state/SearchRouteChromeState.ets', scrollBindings), ...scrollBindings })

test('source notices require confirmation for each first-use action and survive reopen', async () => {
  let confirmed = 0
  let promptCount = 0
  let selection = 0
  const buttons = []
  const store = {
    get: async () => confirmed,
    put: async (_key, value) => { confirmed = value },
    flush: async () => {},
  }
  const bindings = {
    preferences: { getPreferences: async () => store },
    AppStrings: { get: key => key },
    komaPromptDialogOptions: options => options,
    komaToastOptions: options => options,
    $r: key => key,
  }
  const ui = { getPromptAction: () => ({ showDialog: async (options) => {
    promptCount += 1
    buttons.push(options.buttons.length)
    return { index: selection }
  } }) }
  const context = {}
  const { requireSourceUseNotice, showSourceUseNotice } = productionModule('components/ui/SourceUseNotice.ets', bindings)
  await showSourceUseNotice(ui)
  assert.equal(confirmed, 0)
  assert.equal(await requireSourceUseNotice(ui, context, 'import'), false)
  assert.equal(confirmed, 0)
  selection = 1
  assert.equal(await requireSourceUseNotice(ui, context, 'import'), true)
  assert.equal(await requireSourceUseNotice(ui, context, 'import'), true)
  assert.equal(promptCount, 3)
  assert.equal(await requireSourceUseNotice(ui, context, 'subscription'), true)
  assert.deepEqual(buttons, [1, 2, 2, 2])
  const reopened = productionModule('components/ui/SourceUseNotice.ets', bindings).requireSourceUseNotice
  assert.equal(await reopened(ui, context, 'subscription'), true)
  assert.equal(promptCount, 4)
})

test('source health defaults to hourly while preserving a saved opt-out and interval', async () => {
  const values = new Map()
  const store = {
    get: async (key, fallback) => values.get(key) ?? fallback,
    has: async key => values.has(key),
    put: async (key, value) => values.set(key, value),
    flush: async () => {},
  }
  const appStorage = new Map()
  const stateModule = productionModule('state/SourceBrowseState.ets', {
    AppStorageV2: { connect(_type, key, create) {
      if (!appStorage.has(key)) appStorage.set(key, create())
      return appStorage.get(key)
    } },
  })
  const valuesModule = productionModule('model/SourceBrowsePreferenceValues.ets')
  const { SourceBrowsePreferencesStore } = productionModule('model/SourceBrowsePreferencesStore.ets', {
    ...valuesModule,
    require(key) { assert.equal(key, './SourceBrowsePreferenceValues'); return valuesModule },
    ...stateModule,
    ...productionModule('model/BackupRestoreActivity.ets'),
    preferences: { getPreferences: async () => store },
  })
  const preferences = new SourceBrowsePreferencesStore({ filesDir: '/source-health-defaults' })
  await preferences.load()
  assert.equal(stateModule.connectSourceBrowseState().autoHealthEnabled, true)
  assert.equal(stateModule.connectSourceBrowseState().autoHealthIntervalMinutes, 60)

  await preferences.saveAutoHealthEnabled(false)
  await preferences.saveAutoHealthInterval(15)
  appStorage.clear()
  await preferences.load()
  assert.equal(stateModule.connectSourceBrowseState().autoHealthEnabled, false)
  assert.equal(stateModule.connectSourceBrowseState().autoHealthIntervalMinutes, 15)
})

test('source health samples across home sections and skips title-level unavailability only', async () => {
  const select = subject('viewmodel/BrowseViewModel.ets', 'BrowseViewModel', ['collectBrowseSamples'], {})
  const first = { id: 'removed' }
  const second = { id: 'empty' }
  const third = { id: 'removed-again' }
  const fourth = { id: 'readable' }
  const items = select.collectBrowseSamples([[first, second, fourth], [first, third, { id: 'unused' }]], 5)
  assert.equal(Array.from(items, item => item.id).join(','), 'removed,empty,removed-again,readable,unused')
  const AppStrings = { get: key => key, format: key => key }
  const errors = productionModule('model/SourceRuntimeError.ets', { AppStrings })
  const detailCalls = []
  let samples = items
  const source = { sourceId: 'sample-source' }
  const { SourceHealthCheck } = productionModule('model/SourceHealthCheck.ets', {
    ...errors,
    appSourceRuntimeRegistry: { installedSourceSummaryForId: id => id === source.sourceId ? source : undefined },
    BrowseViewModel: class { async sampleSourceBrowse() { return samples } },
    appSourceSettingsStore: { loadForSource: () => ({}) },
    fetchSourceMangaDetail: async (_source, id) => {
      detailCalls.push(id)
      if (id.startsWith('removed')) throw new errors.SourceRuntimeError({ ok: false, reasonCode: 'content_removed' })
      if (id === 'blocked') throw new errors.SourceRuntimeError({ ok: false, reasonCode: 'challenge_required' })
      return { detail: {} }
    },
    sampleSourceChapterList: async (_source, id) => id === 'empty' ? [] : [{ id: 'ch-1' }],
    recordSourceRuntimeChallenge: () => {},
  })
  const probe = new SourceHealthCheck(source.sourceId)
  await probe.checkCatalog(source, 'test', () => true, 'guard')
  assert.deepEqual(detailCalls, ['removed', 'empty', 'removed-again', 'readable'])
  assert.equal(probe.browse.outcome, 'available')
  assert.equal(probe.catalog.outcome, 'available')
  assert.equal(probe.sample.chapterId, 'ch-1')

  samples = [first, second, third, { id: 'removed-fourth' }, { id: 'removed-fifth' }]
  await probe.checkCatalog(source, 'test', () => true, 'guard')
  assert.equal(probe.browse.outcome, 'available')
  assert.equal(probe.catalog.outcome, 'no_sample')
  assert.equal(probe.sample, undefined)

  samples = [{ id: 'blocked' }, fourth]
  detailCalls.length = 0
  await assert.rejects(probe.checkCatalog(source, 'test', () => true, 'guard'),
    failure => failure.diagnostic.kind === 'challenge')
  assert.deepEqual(detailCalls, ['blocked'])
})

test('source health fetches legacy filter metadata only when the sampled listing uses it', async () => {
  const sample = { id: 'sample' }
  let remembered = ''
  const browse = subject('viewmodel/BrowseViewModel.ets', 'BrowseViewModel',
    ['sampleSourceBrowsePage', 'collectBrowseSamples'], {
      appSourceBrowseDestinationPreferences: { load: () => remembered },
    })
  const fixed = { id: 'fixed', supportsFilters: false }
  const filtered = { id: 'filtered', supportsFilters: true }
  browse.loadSourceListings = async () => [fixed, filtered]
  browse.sourceSupportsOperation = () => true
  browse.loadSourceHomeSections = async () => [{ manga: [sample] }]
  let schemaCalls = 0
  const field = { id: 'genre' }
  const preferences = { genre: 'saved' }
  browse.loadSourceFilters = async () => { schemaCalls++; return { filters: [field] } }
  browse.defaultSourceFilterValues = () => ({})
  browse.mergeSavedSourceFilterValues = () => preferences
  const callSamples = capabilities => browse.sampleSourceBrowsePage({ sourceId: 'sample-source', capabilities },
    () => true, 'guard', 5)
  browse.loadMangaListing = async (_source, id, _page, _cursor, values, fields, _current, _guard, useFilters) => {
    assert.equal(id, remembered)
    assert.equal(useFilters, id === filtered.id)
    if (useFilters) {
      assert.equal(values, preferences)
      assert.equal(fields[0], field)
    } else {
      assert.equal(fields.length, 0)
      assert.equal(Object.keys(values).length, 0)
    }
    return { manga: [sample] }
  }
  assert.equal((await callSamples([]))[0], sample)
  remembered = fixed.id
  assert.equal((await callSamples([]))[0], sample)
  assert.equal(schemaCalls, 0)
  remembered = filtered.id
  assert.equal((await callSamples([]))[0], sample)
  assert.equal(schemaCalls, 1)
  remembered = ''
  browse.loadSourceFilters = async () => { throw new Error('declared schema failure') }
  await assert.rejects(callSamples(['filters']), /declared schema failure/)
})

test('source health keeps saved list results in the queue and starts only due automatic probes', async () => {
  const ids = Array.from({ length: 8 }, (_, index) => `source-${index}`)
  const entries = new Map(ids.map(sourceId => [sourceId, { sourceId, enabled: true }]))
  const hour = 60 * 60 * 1000
  let now = Date.now()
  let netId = 7
  const { sourceHealthCheck, SourceHealthBatch, beginSourceHealthObservation } =
    productionModule('model/SourceHealthCheck.ets', {
      Date: { now: () => now },
      AppStrings: { get: key => key },
      connection: { getDefaultNetSync: () => ({ netId }) },
      appSourceRuntimeRegistry: { lookup: id => ({ entry: entries.get(id) }) },
      appSourceSettingsStore: { revisionForSource: () => 0 },
      sourceWebPackageIdentity: entry => entry.sourceId,
      sourceWebTokenRevision: () => 0,
      loadSourceWebTokenRevision: async () => {},
      markAutomaticSourceProbe: () => () => {},
      newSourceRuntimeOperationGuardId: () => 'guard',
      registerSourceRuntimeOperationGuard: () => () => {},
      trackSourceRuntimeChallenge: () => () => {},
      clearSourceRejectedRequest: () => {},
      DiagnosticLogger: { info() {} },
    })
  const checks = ids.map(sourceHealthCheck)
  const [, , , , , cached, unknown, refreshed] = checks
  cached.restore({ browse: { outcome: 'failed', checkedAt: now - 2 * hour, environment: '' } })
  const lastResult = cached.listStatus()
  assert.equal(lastResult.tone, 'failure')

  const probes = []
  let finishProbes
  const batch = new SourceHealthBatch()
  const drain = async () => {
    for (let step = 0; batch.running && step < 20; step++) await new Promise(setImmediate)
    assert.equal(batch.running, false)
  }
  const holdProbes = () => {
    const gate = new Promise(resolve => { finishProbes = resolve })
    for (const [index, check] of checks.entries()) {
      check.checkCatalog = async () => {
        check.stage = 'browse'
        probes.push(ids[index])
        await gate
      }
    }
  }
  holdProbes()
  batch.toggle(ids)
  await new Promise(setImmediate)
  assert.deepEqual(probes, ids.slice(0, 5))
  assert.deepEqual(cached.listStatus(), lastResult)
  assert.equal(unknown.listStatus().text, 'source_health_queued')
  batch.toggle(ids)
  finishProbes()
  await drain()
  assert.deepEqual(cached.listStatus(), lastResult)
  assert.equal(unknown.listStatus(), undefined)

  probes.length = 0
  holdProbes()
  batch.startAutomatic(ids, hour, () => true)
  await new Promise(setImmediate)
  // The due checks still finish in the same order, with at most one
  // automatic probe active to leave the other slots available to readers.
  assert.deepEqual(probes, ids.slice(0, 1))
  assert.equal(checks[0].listStatus().text, 'source_health_row_checking')
  assert.deepEqual(cached.listStatus(), lastResult)
  assert.equal(unknown.listStatus(), undefined)
  beginSourceHealthObservation(ids[7], 'browse')()
  beginSourceHealthObservation(ids[7], 'catalog')()
  netId++
  assert.equal(refreshed.automaticCheckDue(hour), false)
  finishProbes()
  await drain()
  assert.deepEqual(probes, ids.slice(0, 7))
  assert.equal(checks[0].automaticCheckDue(hour), false)

  holdProbes()
  batch.toggle([ids[0]])
  await new Promise(setImmediate)
  assert.equal(probes.at(-1), ids[0])
  assert.equal(probes.length, 8)
  finishProbes()
  await drain()

  now += hour
  assert.equal(checks[0].automaticCheckDue(hour), true)
  assert.equal(refreshed.automaticCheckDue(hour), true)
})

const { createKomaSheetPresentation } = productionModule('components/KomaManagedSheet.ets', {},
  ['SheetPhase', 'KomaSheetPresentation', 'KomaSheetSession', 'createKomaSheetPresentation'])
const localeBindings = productionModule('sourceRuntime/SourceLocale.ets')
const staticPresentationBindings = productionModule('sourceRuntime/SourcePresentation.ets', localeBindings)
const metadataBindings = productionModule('sourceRuntime/SourceLocalizedNames.ets', staticPresentationBindings)
Object.assign(metadataBindings, staticPresentationBindings)
Object.assign(metadataBindings, productionModule('sourceRuntime/SourcePackageMetadata.ets', {}, ['normalizeSourceHomepage','validHostFeatureDeclarations']))
const {entryWithCachedIcon,subscriptionIdentity} = productionModule('sourceRuntime/SourceIndexMetadata.ets', metadataBindings,
  ['entryWithCachedIcon','subscriptionIdentity','resolveIndexDocumentUrl','parseSourceIndexHttpUrl','normalizeSourceIndexPath'])
const {mergeSourceIndexCatalog} = productionModule('sourceRuntime/SourceIndexCatalog.ets', {entryWithCachedIcon})
const entry = id => ({ id, name: id, version: '1', sha256: '', icon: `${id}.png` })
const globals = {
  ...presentation,
  ...productionModule('model/BackupRestoreActivity.ets'),
  resolveIndexDocumentUrl: value => value,
  entryWithCachedIcon: (entry, iconUri) => ({ ...entry, iconUri }),
  SOURCE_INDEX_ICON_FETCH_CONCURRENCY: 4,
  sourceSubscriptionEpochs: new Map(),
  disabledSourceSubscriptions: new Set(),
  taskpool: { execute: async (fn,...args) => fn(...args) },
  parseSourceIndexDocumentTask: body => ({ok:true,entries:JSON.parse(body)}),
  SourceIdentityIconState: class { uri = '' },
  DiagnosticLogger: { info() {}, error() {}, warn() {} },
}

test('update cards use the offered version for the detailed description', () => {
  let rendered
  const page = subject('pages/SourcePackageManagerPage.ets', 'SourcePackageManagerPage',
    ['PackageCard', 'handingOffIcon', 'managerList', 'packagePresentationText', 'packageListDescription'], {
      ...staticPresentationBindings,
      Builder() {},
      SourcePackageListItem: item => { rendered = item },
      sourceLanguageName: () => 'English',
    })
  Object.assign(page, {
    catalogStyle: new SourceCatalogStyle(),
    installedListData: { motion: { transferringCell: () => false } },
    languageState: { effectiveLocale: 'zh-CN' },
    packageInstallTasks: { stateFor: () => ({ downloadProgress: 0 }) },
    packageInstallAdmissionBlocked: () => false,
    packageInstallPending: () => false,
    packageListMetaText: source => source.version,
    indexVersionText: source => source.version,
    updateActionLabel: () => 'Update',
  })
  const localized = text => ({ version: 1, texts: { description: { 'zh-cn': text } } })
  const installed = { id: 'test-source', version: '1', description: 'Installed',
    presentation: localized('已安装版简介') }
  const entry = { id: installed.id, version: '2', lang: 'en', description: 'New version',
    presentation: localized('新版简介') }
  const update = { entry, indexUrl: 'https://example.test/index.json' }
  const card = { id: installed.id, installed, update }
  page.catalogFilters.listStyle = 'detailed'
  page.catalogStyle.reset(page.catalogFilters.listStyle)
  page.PackageCard({ card })
  assert.equal(rendered.description, '新版简介')
  assert.equal(rendered.source, installed)
  assert.equal(rendered.updateAvailable, true)
  page.PackageCard({ card: { ...card, update: { ...update, entry: { ...entry, description: '', presentation: undefined } } } })
  assert.equal(rendered.description, '')
  page.PackageCard({ card: { id: installed.id, installed } })
  assert.equal(rendered.description, '已安装版简介')
  page.catalogFilters.listStyle = 'compact'
  page.catalogStyle.reset(page.catalogFilters.listStyle)
  page.PackageCard({ card })
  assert.equal(rendered.description, '')
})

test('remounted identity images reuse recent local decodes while unseen and replaced URIs stay async', () => {
  const rendered = []
  const newRow = uri => Object.assign(subject('components/ui/ConciseListRow.ets', 'ConciseListRow',
    ['sourceIdentityUri', 'sourceIdentityNeedsPlaceholder', 'sourceIdentityCanSyncLoad', 'sourceIdentityDecoded',
      'sourceIdentityDecodeFailed', 'SourceIdentityImage'], {
      decodedSourceIdentityUris, SOURCE_IDENTITY_DECODE_HISTORY_LIMIT: 2,
      Builder() {}, ImageFit: { Contain: 0 }, ImageInterpolation: { Medium: 0 },
      Image(uri) {
        const image = { uri }; rendered.push(image)
        let chain
        chain = new Proxy({}, { get: (_target, key) => value => {
          if (key === 'syncLoad') image.sync = value
          if (key === 'onComplete') image.complete = value
          if (key === 'onError') image.error = value
          return chain
        } })
        return chain
      },
    }), { sourceIdentityIconUri: uri, decodedSourceIdentityUri: '', allowSynchronousSourceIconReload: true })
  const decodedSourceIdentityUris = new Set()
  const row = newRow('file://A')
  const image = (uri, owner = row) => { owner.SourceIdentityImage(uri); return rendered.at(-1) }
  const a = image('file://A'); assert.equal(a.sync, false)
  a.complete({ loadingStatus: 0 }); assert.equal(image('file://A').sync, false)
  a.complete({ loadingStatus: 1 }); assert.equal(image('file://A').sync, true)
  assert.equal(image('file://A', newRow('file://A')).sync, true)
  const scrollingRow = newRow('file://A')
  scrollingRow.allowSynchronousSourceIconReload = false
  const scrollingImage = image('file://A', scrollingRow)
  scrollingImage.complete({ loadingStatus: 1 })
  assert.equal(scrollingImage.sync, false)
  assert.equal(image('file://A', scrollingRow).sync, false)
  scrollingRow.allowSynchronousSourceIconReload = true
  assert.equal(image('file://A', scrollingRow).sync, true)
  row.sourceIdentityIconUri = 'file://B'
  row.showSourceIdentityPlaceholderWhileLoading = true
  const b = image('file://B'); assert.equal(b.sync, false)
  assert.equal(row.sourceIdentityNeedsPlaceholder('file://B'), true)
  a.complete({ loadingStatus: 1 }); assert.equal(image('file://B').sync, false)
  assert.equal(row.sourceIdentityNeedsPlaceholder('file://B'), true)
  b.error(); assert.equal(row.sourceIdentityNeedsPlaceholder('file://B'), true)
  b.complete({ loadingStatus: 1 }); assert.equal(image('file://B').sync, true)
  assert.equal(row.sourceIdentityNeedsPlaceholder('file://B'), false)
  a.error(); assert.equal(image('file://B').sync, true)
  assert.equal(row.sourceIdentityNeedsPlaceholder('file://B'), false)
  b.error(); assert.equal(image('file://B').sync, false)
  assert.equal(row.sourceIdentityNeedsPlaceholder('file://B'), true)
  assert.equal(image('file://B', newRow('file://B')).sync, false)
  image('file://C', newRow('file://C')).complete({ loadingStatus: 1 })
  image('file://D', newRow('file://D')).complete({ loadingStatus: 1 })
  assert.equal(image('file://A', newRow('file://A')).sync, false)
  row.sourceIdentityIconUri = 'https://remote.test/icon'
  const remote = image(row.sourceIdentityIconUri); remote.complete({ loadingStatus: 1 })
  assert.equal(image(row.sourceIdentityIconUri).sync, false)
})

test('a mounted source row keeps the current decoded icon through a failed or superseded reload', async () => {
  const released = []
  const slow = { getPixelBytesNumber: () => 90 * 45 * 4, release: async () => released.push('slow') }
  const current = { getPixelBytesNumber: () => 90 * 45 * 4, release: async () => released.push('current') }
  let finishSlow
  let failDecode = false
  let recoveryRequests = 0
  const { CoverPixelMapMemoryCache } = productionModule('model/CoverPixelMapMemoryCache.ets')
  // Evict unleased images immediately so the existing assertions exercise
  // when the row relinquishes ownership rather than how long the LRU retains it.
  const sourceIdentityPixelCache = new CoverPixelMapMemoryCache(0)
  const row = subject('components/ui/ConciseListRow.ets', 'ConciseListRow',
    ['refreshSourceIdentityPixels', 'setSourceIdentityPixels', 'aboutToDisappear',
      'sourceIdentityDecodeSize', 'sourceIdentityDecodeKey', 'decodeSourceIdentityPixels'], {
      sourceIdentityPixelCache,
      image: { createImageSource: uri => ({
        getImageInfo: async () => ({ size: { width: 400, height: 200 } }),
        createPixelMap: ({ desiredSize }) => {
          assert.equal(desiredSize.width, 90)
          assert.equal(desiredSize.height, 45)
          if (failDecode) throw new Error('image decode failed')
          return uri === '/slow' ? new Promise(resolve => { finishSlow = resolve }) : Promise.resolve(current)
        },
        release: async () => {},
      }) },
    })
  Object.assign(row, { sourceIdentityMounted: true, sourceIdentityRequest: 0,
    sourceIdentityIconSize: 30, getUIContext: () => ({ vp2px: size => size * 3 }),
    onSourceIdentityIconNeeded: () => recoveryRequests++,
    decodeSourceIdentityLocally: true, sourceIdentityIconUri: '/slow', sourceIdentityIconReloadRevision: 0 })
  const pending = row.refreshSourceIdentityPixels()
  await new Promise(setImmediate)
  row.sourceIdentityIconUri = '/current'
  await row.refreshSourceIdentityPixels()
  finishSlow(slow)
  await pending
  assert.equal(row.sourceIdentityPixels, current)
  assert.deepEqual(released, ['slow'])
  failDecode = true
  row.sourceIdentityIconReloadRevision++
  await row.refreshSourceIdentityPixels()
  assert.equal(row.sourceIdentityPixels, current)
  assert.equal(recoveryRequests, 0)
  row.aboutToDisappear()
  assert.equal(row.sourceIdentityPixels, undefined)
  assert.deepEqual(released, ['slow', 'current'])
  row.sourceIdentityMounted = true
  await row.refreshSourceIdentityPixels()
  assert.equal(recoveryRequests, 1)
})

test('usable index metadata returns without waiting for any icon download', async () => {
  let iconFetches = 0, destroyed = false
  const service = subject('sourceRuntime/SourceIndexService.ets', 'SourceIndexService', ['fetchIndex'], {
    ...globals, isValidHttpUrl: () => true, parseIndexEntriesDocument: value => value,
    hiTraceMeter: { traceByValue() {} },
    parseIndexEntry: value => value, safeResolveIndexAssetUrl: (_url, icon) => icon,
    http: { RequestMethod: { GET: 'GET' }, HttpDataType: { STRING: 'string' }, createHttp: () => ({
      async request() { return { responseCode: 200, result: JSON.stringify([entry('A'), entry('B')]) } },
      destroy() { destroyed = true },
    }) },
  })
  service.beginMetadataRequest = () => 1
  service.metadataRequestKey = url => url
  service.persistIndexMetadata = async () => {}
  service.cachedIconUriFor = () => { iconFetches++; return new Promise(() => {}) }
  const result = await service.fetchIndex('https://index.test/index.json')
  assert.equal(result.ok, true)
  assert.equal(result.entries.map(e => e.id).join(','), 'A,B')
  assert.equal(iconFetches, 0)
  assert.equal(destroyed, true)
})

test('one slow icon does not hold the next batch; every ready icon publishes independently within four workers', async () => {
  const service = subject('sourceRuntime/SourceIndexService.ets', 'SourceIndexService', ['loadIndexIcons'], globals)
  service.metadataRequestKey = url => url
  const pending = new Map(), published = []
  let active = 0, maxActive = 0
  service.cachedIconUriFor = (_url, item) => new Promise(resolve => {
    active++; maxActive = Math.max(maxActive, active)
    pending.set(item.id, () => { active--; resolve(`file://${item.id}.png`) })
  })
  const running = service.loadIndexIcons('https://index.test/index.json',
    ['A','B','C','D','E'].map(entry), item => published.push(item.id), () => true)
  assert.equal(active, 4)
  pending.get('B')()
  await new Promise(setImmediate)
  assert.equal(published.join(','), 'B')
  assert.equal(pending.has('E'), true)
  for (const id of ['A','C','D','E']) pending.get(id)()
  await running
  assert.equal(maxActive, 4)
  assert.equal([...published].sort().join(','), 'A,B,C,D,E')
})

test('changing the index retires old icon callbacks without overwriting the new list', async () => {
  let callback
  const manager = subject('pages/SourcePackageManagerPage.ets', 'SourcePackageManagerPage',
    ['showIndexEntries', 'setSourceIndexUrl'], { ...globals, tf: (_key, count) => String(count) })
  Object.assign(manager, {
    sourceIndexUrl: 'https://old.test/index.json', indexLoadRevision: 1, indexDisplayRevision: 0, savedIndexLoadRevision: 0,
    sortedIndexEntries: entries => entries,
    sourceIndexService: { loadIndexIcons: async (_url, _entries, onReady) => { callback = onReady } },
  })
  manager.showIndexEntries(manager.sourceIndexUrl, [entry('A')], 1)
  manager.setSourceIndexUrl('https://new.test/index.json')
  manager.indexEntries = [entry('B')]
  callback({ ...entry('A'), iconUri: 'file://A.png' })
  assert.equal(manager.indexEntries[0].id, 'B')
  manager.showIndexEntries('https://old.test/index.json', [entry('C')], 1)
  assert.equal(manager.indexEntries[0].id, 'B')
})


test('icon completion retains the displayed source metadata and ignores retired publications', () => {
  let publish
  const manager = subject('pages/SourcePackageManagerPage.ets', 'SourcePackageManagerPage',
    ['showIndexEntries', 'setSourceIndexUrl'], { ...globals, tf: (_key, count) => String(count) })
  Object.assign(manager, {
    sourceIndexUrl: 'https://old.test/index.json', indexLoadRevision: 1, indexDisplayRevision: 0, savedIndexLoadRevision: 0,
    sortedIndexEntries: entries => entries,
    sourceIndexService: { loadIndexIcons: async (_url, _entries, onReady) => { publish = onReady } },
  })
  const metadata = [entry('A'), entry('B')]
  manager.showIndexEntries(manager.sourceIndexUrl, metadata, 1)
  publish({ ...metadata[1], iconUri: 'file://B.png' })
  assert.equal(manager.indexEntries, metadata)
  assert.equal(manager.indexEntries[1], metadata[1])
  assert.equal(manager.indexIconStates.B.uri, 'file://B.png')
  publish({ ...metadata[0], version: 'other', iconUri: 'file://wrong.png' })
  assert.equal(manager.indexIconStates.A.uri, '')
  manager.setSourceIndexUrl('https://new.test/index.json')
  publish({ ...metadata[0], iconUri: 'file://late.png' })
  assert.equal(Object.keys(manager.indexIconStates).length, 0)
  assert.equal(manager.indexEntries.length, 0)
})

test('refresh keeps displayed icons until replacements arrive, including changed package versions', () => {
  let publish
  const manager = subject('pages/SourcePackageManagerPage.ets', 'SourcePackageManagerPage',
    ['showIndexEntries', 'setSourceIndexUrl'], { ...globals, tf: (_key, count) => String(count) })
  Object.assign(manager, {
    sourceIndexUrl: 'https://same.test/index.json', indexLoadRevision: 1, indexDisplayRevision: 0, savedIndexLoadRevision: 0,
    sortedIndexEntries: entries => entries,
    sourceIndexService: { loadIndexIcons: async (_url, _entries, onReady) => { publish = onReady } },
  })
  manager.showIndexEntries(manager.sourceIndexUrl, [entry('A'), entry('B')], 1)
  publish({ ...entry('A'), iconUri: 'file://A-old.png' })
  publish({ ...entry('B'), iconUri: 'file://B.png' })
  const state = manager.indexIconStates, a = state.A, b = state.B
  const late = publish
  manager.indexLoadRevision = 2
  const changed = { ...entry('A'), version: '2', icon: 'A-new.png' }
  manager.showIndexEntries(manager.sourceIndexUrl, [changed, entry('B')], 2)
  assert.equal(manager.indexIconStates, state)
  assert.equal(manager.indexIconStates.A, a)
  assert.equal(a.uri, 'file://A-old.png')
  assert.equal(manager.indexIconStates.B, b)
  late({ ...entry('A'), iconUri: 'file://retired.png' })
  assert.equal(a.uri, 'file://A-old.png')
  publish({ ...changed, iconUri: 'file://A-new.png' })
  assert.equal(a.uri, 'file://A-new.png')
  assert.equal(b.uri, 'file://B.png')
  manager.setSourceIndexUrl('https://other.test/index.json')
  manager.showIndexEntries(manager.sourceIndexUrl, [entry('A')], manager.indexLoadRevision)
  assert.notEqual(manager.indexIconStates.A, a)
  assert.equal(manager.indexIconStates.A.uri, '')
})

test('failed explicit refresh preserves the existing metadata, artwork and installed state', async () => {
  const manager = subject('pages/SourcePackageManagerPage.ets', 'SourcePackageManagerPage', ['fetchIndex', 'setSavedIndexFailure'], {
    ...globals, tf: key => key, t: key => key,
  })
  const metadata = [entry('A')], icons = { A: { uri: 'file://A.png' } }, packages = [installed('A', '1')]
  let finish
  Object.assign(manager, {
    sourceIndexUrl: 'https://same.test/index.json', indexLoadRevision: 1, indexDisplayRevision: 0, savedIndexLoadRevision: 0,
    indexFetchBusy: false, indexEntries: metadata, indexIconStates: icons, packages, sourceIndexFailures: {},
    sourceReasonText: reason => reason,
    sourceIndexService: { saveUrl: async () => {}, loadSavedRepositories: async () => [],
      fetchIndex: () => new Promise(resolve => { finish = resolve }) },
  })
  const running = manager.fetchIndex()
  await new Promise(setImmediate)
  assert.equal(manager.indexFetchBusy, true)
  assert.equal(manager.indexEntries, metadata)
  assert.equal(manager.indexIconStates, icons)
  finish({ ok: false, reasonCode: 'network_error', entries: [] })
  await running
  assert.equal(manager.indexFetchBusy, false)
  assert.equal(manager.indexEntries, metadata)
  assert.equal(manager.indexIconStates, icons)
  assert.equal(manager.packages, packages)
})

const rowLayout = { ThemeConstants: { SPACE_MD: 12, SPACE_XS: 4 }, WIDE_PAIR_SIZE: 2 }
const catalogSections = productionModule('components/SourceManagerList.ets', rowLayout, ['appendCatalogSection'])
function packageManager(packages, indexEntries, packageUpdateStatuses = []) {
  const manager = subject('pages/SourcePackageManagerPage.ets', 'SourcePackageManagerPage', [
    'installedPackage', 'compareVersion', 'entryDeclaresPackageIcon',
    'needsPackageIdentityIconRepair', 'updateAvailableFor', 'hasUpdate', 'missingIndexEntries',
    'updatableIndexEntries', 'availablePackageUpdates', 'packageListGroups', 'indexVersionText', 'appendManagerRows',
    'managerLanguageExpanded',
  ], { ...globals, compareSourceNames: (left, _id, right) => left.localeCompare(right),
    resolveSourceLocalizedName: name => name, t: key => key,
    sourceLanguageName: language => language, ...rowLayout, ...catalogSections,
    tf: (_key, local, remote) => `local ${local} / remote ${remote}` })
  Object.assign(manager, { packages, indexEntries: indexEntries.map(item => ({ lang: 'zh', ...item })), packageUpdateStatuses,
    chrome: new SourceCatalogPageChrome(), managerSafeArea: { windowWidthVp: 400 },
    languageMotion: new ListDisclosureMotion(),
    sourceIndexUrl: 'https://active.test/index.json', indexDisplayName: item => item.name,
    languageState: { effectiveLocale: 'zh' } })
  manager.catalogFilters.languageGroupExpanded = () => true
  return manager
}
const installed = (id, version, enabled = true) => ({ id, name: id, version, enabled, lang: 'zh', icon: 'file://installed.png' })
// The checked-repository path bypasses packageManager's list normalization.
// Give those offers the same language as the installed Chinese fixtures.
const indexed = (id, version) => ({ ...entry(id), version, lang: 'zh' })

test('bulk source disable persists once and failed persistence keeps the old enabled state', () => {
  const sources = new Map(['A', 'B'].map(sourceId => [sourceId, { sourceId, enabled: true }]))
  const revoked = []
  let writes = 0
  let published = 0
  let failWrite = false
  const { setSourcesEnabled } = productionModule('sourceRuntime/SourceRuntimeAppRegistry.ets', {
    ...globals,
    appSourceRuntimeRegistry: { lookup: id => ({ entry: sources.get(id) }) },
    persistInstalledSources: () => {
      writes++
      if (failWrite) throw new Error('failed to write')
    },
    appSourceWebSessionStore: { revoke: id => revoked.push(id) },
    SourceRuntimeStateBridge: { notifyChanged: () => { published++ } },
  }, ['setSourcesEnabled'])
  assert.deepEqual([...setSourcesEnabled({}, ['A', 'B', 'A'], false).changed], ['A', 'B'])
  assert.equal(writes, 1)
  assert.equal(published, 1)
  assert.deepEqual(revoked, ['A', 'B'])
  failWrite = true
  assert.deepEqual([...setSourcesEnabled({}, ['A', 'B'], true).failed], ['A', 'B'])
  assert.deepEqual([...sources.values()].map(source => source.enabled), [false, false])
  assert.equal(writes, 2)
  assert.equal(published, 1)
})

test('selected installs retain individual failures and publish successful rows together', async () => {
  const live = new Map([['C', installed('C', '1')]])
  const writes = []
  const manager = subject('pages/SourcePackageManagerPage.ets', 'SourcePackageManagerPage', [
    'runSourceBatch', 'batchTargetName', 'retrySourceBatch', 'isBatchEligible',
  ], { ...globals, getInstalledSourcePackage: id => live.get(id), isSourcePackageCompatible: () => true })
  const offers = ['A', 'B', 'C'].map(id => indexed(id, '1'))
  Object.assign(manager, {
    chrome: new SourceCatalogPageChrome(),
    context: () => ({}),
    packageInstallPending: () => false,
    indexEntries: offers,
    sourceIndexUrl: 'https://source.test/index.json',
    indexDisplayName: offer => offer.name,
    sourceReasonText: reason => reason,
    managerCache: { recordPackageChanges: (changed, removed) => writes.push([changed, removed]) },
    sourceIndexService: { installPackage: async (_url, offer) => {
      if (offer.id === 'B') return { ok: false, reasonCode: 'network_error' }
      live.set(offer.id, installed(offer.id, offer.version))
      return { ok: true }
    } },
  })
  await manager.runSourceBatch('install', offers.map(offer => ({ id: offer.id, offer })), 3)
  const result = manager.batch.result
  assert.equal(result.succeeded, 1)
  assert.equal(result.skipped, 1)
  assert.deepEqual([...result.failures].map(failure => [failure.id, failure.reason]), [['B', 'network_error']])
  assert.equal(manager.batch.action, undefined)
  assert.deepEqual(writes.map(([changed]) => [...changed].map(source => source.id)), [['A']])
  const retried = []
  manager.requestBatch = (action, targets, selected) => {
    retried.push([action, [...targets].map(card => card.id), selected])
  }
  manager.retrySourceBatch()
  assert.deepEqual(retried, [['install', ['B'], 1]])
})
test('selected updates use each offer repository and skip a source that was already updated', async () => {
  const live = new Map([['A', installed('A', '1.0', false)], ['B', installed('B', '2.0')], ['C', installed('C', '1.0')]])
  const calls = []
  const manager = subject('pages/SourcePackageManagerPage.ets', 'SourcePackageManagerPage', [
    'runSourceBatch', 'batchTargetName', 'updateAvailableFor', 'compareVersion', 'needsPackageIdentityIconRepair',
    'entryDeclaresPackageIcon',
  ], { ...globals, getInstalledSourcePackage: id => live.get(id) })
  Object.assign(manager, {
    chrome: new SourceCatalogPageChrome(),
    packageInstallPending: () => false,
    sourceIndexUrl: 'https://default.test/index.json',
    managerCache: { recordPackageChanges() {} },
    sourceIndexService: { installPackage: async (url, offer, preserveSession) => {
      calls.push([url, offer.id, preserveSession])
      live.set(offer.id, installed(offer.id, offer.version, live.get(offer.id).enabled))
      return { ok: true }
    } },
  })
  const targets = ['A', 'B', 'C'].map(id => ({ id, installed: installed(id, '1.0'),
    update: { entry: indexed(id, '2.0'), indexUrl: `https://${id.toLowerCase()}.test/index.json` } }))
  await manager.runSourceBatch('update', targets, targets.length)
  assert.deepEqual(calls, [['https://a.test/index.json', 'A', true], ['https://c.test/index.json', 'C', true]])
  assert.equal(manager.batch.result.succeeded, 2)
  assert.equal(manager.batch.result.skipped, 1)
  assert.equal(live.get('A').enabled, false)
})
test('source search matches localized and canonical names and source ID', () => {
  const match=presentation.sourceMatchesCatalogSearch
  assert.equal(match('  mixed   CASE  ','Mixed Case','Canonical',{zh:'漫画源'},'com.example'),true)
  assert.equal(match('漫画','Mixed Case','Canonical',{zh:'漫画源'},'com.example'),true)
  assert.equal(match('CANON','Mixed Case','Canonical',undefined,'com.example'),true)
  assert.equal(match('example','Mixed Case','Canonical',undefined,'com.example'),true)
  assert.equal(match('  ','Mixed Case','Canonical',undefined,'com.example'),true)
  assert.equal(match('missing','Mixed Case','Canonical',undefined,'com.example'),false)
})
test('source search ignores the shared Koma package suffix for partial matches', () => {
  const match = presentation.sourceMatchesCatalogSearch
  const sources = [['Komiic', 'com.komiic.koma'], ['MangaDex', 'org.mangadex.koma'], ['包子漫画', 'online.baozimh.koma']]
  const search = query => sources.filter(([name, id]) => match(query, name, name, undefined, id)).map(([name]) => name)
  assert.deepEqual(search(' KoM '), ['Komiic'])
  assert.deepEqual(search('baozimh'), ['包子漫画'])
  assert.deepEqual(search('org.mangadex.koma'), ['MangaDex'])
})
test('catalog search state belongs to each page and cancel restores its query', () => {
  const browse=new SourceCatalogPageChrome(),manager=new SourceCatalogPageChrome()
  browse.openSearch();browse.search.updateQuery('快看')
  assert.equal(manager.searchExpanded,false);assert.equal(manager.search.query,'')
  browse.closeSearch();assert.equal(browse.searchExpanded,false);assert.equal(browse.search.query,'')
  manager.openSearch();manager.search.updateQuery('test');manager.selectSection('plugins')
  assert.equal(manager.searchExpanded,false);assert.equal(manager.search.query,'')
})
test('catalog search animates closed/open state and ignores obsolete completion callbacks', () => {
  const page = subject('pages/Index.ets', 'Index', ['setCatalogSearch'], globals)
  const title = subject('components/SourceCatalogSearchTitleSlot.ets', 'SourceCatalogSearchTitleSlot',
    ['aboutToAppear', 'updateSearchPresentation'], { SEARCH_HANDOFF_DURATION_MS: 200 })
  const animations = []
  let clears = 0
  page.getUIContext = () => ({ getFocusController: () => ({ clearFocus: () => clears++ }) })
  title.getUIContext = () => ({ createAnimator: ({ begin, end }) => {
    const animation = { begin, end, play() {}, cancel() { this.cancelled = true } }
    animations.push(animation)
    return animation
  } })
  const chrome = new SourceCatalogPageChrome()
  title.chrome = chrome
  title.aboutToAppear()

  page.setCatalogSearch(chrome, true)
  title.updateSearchPresentation()
  animations[0].onFrame(0.4)
  assert.equal(title.searchProgress, 0.4)
  assert.ok(title.showSearch && title.showSegments && !title.focusSearch)
  chrome.search.updateQuery('快看')
  page.setCatalogSearch(chrome, false)
  title.updateSearchPresentation()
  assert.equal(animations[1].begin, 0.4)
  assert.equal(animations[1].end, 0)
  assert.ok(animations[0].cancelled)
  animations[1].onFrame(0.2)
  assert.ok(title.showSearch && title.showSegments && !title.focusSearch)
  assert.equal(chrome.search.query, '')
  assert.equal(clears, 1)

  page.setCatalogSearch(chrome, true)
  title.updateSearchPresentation()
  animations[0].onFrame(1)
  animations[0].onFinish()
  animations[1].onFinish()
  assert.equal(title.searchProgress, 0.2)
  assert.ok(title.showSearch && title.showSegments && !title.focusSearch)
  animations[2].onFinish()
  assert.ok(title.showSearch && !title.showSegments && title.focusSearch)
  page.setCatalogSearch(chrome, false)
  title.updateSearchPresentation()
  animations[3].onFinish()
  assert.ok(!title.showSearch && title.showSegments && !title.focusSearch)
})
test('manager toggles search in its fixed slot and clears the query on close', () => {
  const page=subject('pages/Index.ets','Index',['toggleManagerCatalogSearch'],globals)
  let clears=0
  page.getUIContext=()=>({getFocusController:()=>({clearFocus:()=>clears++})})
  const chrome=new SourceCatalogPageChrome()
  page.toggleManagerCatalogSearch(chrome)
  assert.equal(chrome.searchExpanded,true)
  chrome.search.updateQuery('快看');page.toggleManagerCatalogSearch(chrome)
  assert.equal(chrome.searchExpanded,false);assert.equal(chrome.search.query,'');assert.equal(clears,1)
})
test('browse search composes with catalog filters and resolves each source name once', () => {
  let resolved=0
  const page=subject('pages/BrowsePage.ets','BrowsePage',[],{...globals,
    resolveSourceLocalizedName:(name,names)=>{resolved++;return names?.zh ?? name},
    compareSourceNames:(left,_leftId,right)=>left.localeCompare(right)})
  page.languageState={effectiveLocale:'zh'}
  Object.assign(page.catalogFilters, {languages:['zh-Hans'],rating:'safe'})
  page.installedSources=[
    {sourceId:'one',displayName:'Alpha',localizedNames:{zh:'甲漫画'},language:'zh-CN',nsfw:false,contentRating:'safe',enabled:true},
    {sourceId:'two',displayName:'Beta',language:'zh-CN',nsfw:false,contentRating:'safe',enabled:true},
    {sourceId:'three',displayName:'Hidden',language:'en',nsfw:false,contentRating:'safe',enabled:true},
  ]
  page.chrome.search.query='甲'
  assert.equal(page.enabledRuntimeSources.map(s=>s.sourceId).join(','),'one')
  assert.equal(resolved,2)
  page.chrome.search.query='';resolved=0
  assert.equal(page.enabledRuntimeSources.length,2);assert.equal(resolved,2)
})
test('opening the browse catalog publishes ordered rows and resumes after the view is removed', () => {
  const steps = []
  const page = subject('pages/BrowsePage.ets', 'BrowsePage', ['publishLanguageRows', 'scheduleCatalogRow'], {
    BROWSE_ENTRY_ROW_LIMIT: 3, BROWSE_ENTRY_ROW_INTERVAL_MS: 16,
    setTimeout: callback => steps.push(callback),
  })
  const rows = ['recent-heading', 'recent-1', 'pinned-heading', 'pinned-1', 'language-heading']
  let visibleRows = []
  Object.defineProperty(page, 'catalogRows', { get: () => rows })
  Object.assign(page, {
    rootSection: 'sources', catalogPageMounted: false, catalogFirstRows: 0, catalogEntryTimer: -1,
    catalogListData: { replace: next => { visibleRows = Array.from(next) } },
  })
  page.publishLanguageRows()
  assert.equal(steps.length, 0)
  page.catalogPageMounted = true
  page.scheduleCatalogRow()
  steps.shift()()
  assert.deepEqual(visibleRows, rows.slice(0, 1))
  page.catalogPageMounted = false
  steps.shift()()
  assert.deepEqual(visibleRows, rows.slice(0, 1))
  assert.equal(steps.length, 0)
  page.catalogPageMounted = true
  page.scheduleCatalogRow()
  steps.shift()()
  assert.deepEqual(visibleRows, rows.slice(0, 2))
  steps.shift()()
  assert.deepEqual(visibleRows, rows.slice(0, 3))
  steps.shift()()
  assert.deepEqual(visibleRows, rows)
  assert.equal(steps.length, 0)
})
test('source groups contain each installed identity once; updates precede missing and current packages', () => {
  const packages = [installed('A', '1.0'), installed('B', '1.0'), installed('C', '2.0', false),
    { ...installed('E', '1.0'), lang: 'en' }]
  const manager = packageManager(packages, [indexed('A','1.1'), indexed('B','1.0'), indexed('C','1.0'), indexed('D','1.0')])
  const groups = manager.packageListGroups()
  assert.equal(groups.updates.map(c => c.entry.id).join(','), 'A')
  assert.equal(manager.availableManagerRows.flatMap(row => row.cards).map(card => card.id).join(','), 'D')
  assert.equal(manager.availableManagerRows[0].count, 1)
  assert.equal(groups.installed.map(e => e.id).join(','), 'B,C,E')
  assert.equal(groups.installed[1].enabled, false)
  assert.equal(packages.map(e => e.id).join(','), 'A,B,C,E')
  const windows = () => manager.installedManagerRows.filter(row => row.cards.length)
    .map(row => row.cards.map(card => card.id).join(',')).join(';')
  assert.equal(windows(), 'A;E;B,C')
  assert.deepEqual(Array.from(manager.installedManagerRows.filter(row => row.title), row => row.title),
    ['source_pkg_update_available','en','zh'])
  manager.managerSafeArea.windowWidthVp = 700
  assert.equal(windows(), 'A;E;B,C')
  manager.catalogFilters.languageGroupExpanded = (language, query) => query.length > 0 || language !== 'zh'
  assert.equal(windows(), 'A;E')
  assert.equal(manager.installedManagerRows.at(-1).title, 'zh')
  assert.equal(manager.installedManagerRows.at(-1).count, 2)
  assert.equal(manager.availableManagerRows.length, 1)
  assert.equal(manager.availableManagerRows[0].count, 1)
  manager.chrome.search.query = 'C'
  assert.equal(windows(), 'C')
})
test('long language groups reveal only the space below the clicked header', () => {
  const motion = new ListDisclosureMotion()
  const animator = { play() {}, cancel() {} }
  motion.setViewport({ width: 390, height: 720, globalPosition: { y: 40 } })
  motion.rememberHeight('zh', 0, 70)
  motion.run({ createAnimator: () => animator }, 'zh', true, 177, 580, 1)
  assert.equal(motion.rowLimit('zh', false, 177), 3)
  assert.equal(motion.rowLimit('en', true, 177), 177)
  assert.equal(motion.heightBudget, 180)
  assert.equal(motion.progress, 1)
  animator.onFrame(0.5)
  assert.equal(motion.progress, 0.5)
  animator.onFinish()
  assert.equal(motion.rowLimit('zh', false, 177), 0)
  assert.equal(motion.iconHandoffSection, undefined)

  const callbacks = []
  let started = false
  animator.play = () => { started = true }
  motion.run({ createAnimator: () => animator, postFrameCallback: (callback) => callbacks.push(callback) },
    'zh', false, 177, 580, 2)
  assert.equal(motion.rowLimit('zh', true, 177), 2)
  assert.equal(motion.progress, 0)
  callbacks.shift().onFrame()
  assert.equal(started, false)
  callbacks.shift().onFrame()
  assert.equal(started, true)
  animator.onFinish()
  assert.equal(motion.iconHandoffSection, 'zh')
  callbacks.shift().onFrame()
  assert.equal(motion.iconHandoffSection, 'zh')
  callbacks.shift().onFrame()
  assert.equal(motion.iconHandoffSection, undefined)
})
test('source search filters existing groups and restores their original order when cleared', () => {
  const packages=[installed('A','1.0'),installed('B','1.0')]
  const manager=packageManager(packages,[indexed('A','1.1'),indexed('C','1.0'),indexed('D','1.0')])
  manager.chrome.search.query='a'
  let groups=manager.packageListGroups()
  assert.equal(groups.updates.map(c=>c.entry.id).join(','),'A')
  assert.equal(groups.installed.length,0)
  // The accepted three-section manager scopes search to the active tab.
  const offers = () => manager.availableManagerRows.flatMap(row => row.cards).map(card => card.id).join(',')
  assert.equal(offers(),'C,D')
  manager.chrome.selectSection('available')
  manager.chrome.search.query='C'
  assert.equal(offers(),'C')
  assert.equal(manager.packageListGroups().updates.map(c=>c.entry.id).join(','),'A')
  manager.chrome.search.query='';groups=manager.packageListGroups()
  assert.equal(groups.updates.map(c=>c.entry.id).join(','),'A')
  assert.equal(offers(),'C,D')
  assert.equal(groups.installed.map(e=>e.id).join(','),'B')
})
test('checked updates retain their actual repository and ignore a stale update after local installation', () => {
  const manager = packageManager([installed('A','1.0'), installed('B','1.0')], [indexed('A','1.1')], [
    { sourceId:'A', status:'update', remoteEntry:indexed('A','1.2'), remoteIndexUrl:'https://other.test/index.json' },
    { sourceId:'B', status:'update', remoteEntry:indexed('B','1.1'), remoteIndexUrl:'https://other.test/index.json' },
  ])
  let groups = manager.packageListGroups()
  assert.equal(groups.updates.length, 2)
  assert.equal(groups.updates[0].entry.version, '1.2')
  assert.equal(groups.updates[0].indexUrl, 'https://other.test/index.json')
  manager.packages = [installed('A','1.2'), installed('B','1.1')]
  groups = manager.packageListGroups()
  assert.equal(groups.updates.length, 0)
  assert.equal(groups.installed.length, 2)
})
test('equal versions print once while a real version change retains both sides', () => {
  const manager = packageManager([installed('A','1.0')], [])
  assert.equal(manager.indexVersionText(indexed('A','1.0')), 'v1.0')
  assert.equal(manager.indexVersionText(indexed('A','1.1')), 'local 1.0 / remote 1.1')
  assert.equal(manager.indexVersionText(indexed('new','1.1')), 'v1.1')
})
test('group update uses its repository and preserves a disabled source through the existing install transaction', async () => {
  const calls = []
  const manager = subject('pages/SourcePackageManagerPage.ets', 'SourcePackageManagerPage', ['updateInstalledPackage', 'packageInstallPending'], {
    ...globals, tf: key => key, t: key => key, sourceDisplayName: (_id, name) => name,
  })
  Object.assign(manager, { updateInstallSourceId:'', indexInstallBusy:false, busy:false, packageInstallTasks:installLane(),
    context: () => ({}), refreshInstalledPackage: () => installed('A','1.1',false), installedPackage: () => installed('A','1.1',false),
    setUpdateStatus: status => calls.push(['status', status.status]), showToast() {},
    sourceIndexService: { installPackage: async (url, entry) => { calls.push(['install',url,entry.id]); return {ok:true} } },
  })
  await manager.updateInstalledPackage(installed('A','1.0',false), {
    entry:indexed('A','1.1'), indexUrl:'https://other.test/index.json',
  })
  assert.deepEqual(calls, [['install','https://other.test/index.json','A'],['status','latest']])
  assert.equal(manager.updateInstallSourceId, '')
})

function installLane() {
  // Run the real queue and per-source state constructors, including field
  // initialization; strip only platform observation decorators for Node.
  const source = fs.readFileSync(path.join(root,'sourceRuntime/SourceIndexService.ets'),'utf8')
  const tree = ts.createSourceFile('queue.ets',source,ts.ScriptTarget.Latest,true)
  const names = ['SourcePackageInstallState','SourcePackageInstallTasks']
  const code = names.map(name=>{
    const cls = tree.statements.find(n=>ts.isClassDeclaration(n)&&n.name?.text===name)
    assert.ok(cls,name)
    return cls.getText(tree).replace(/@ObservedV2\b/g,'').replace(/@Trace\b/g,'')
  }).join('\n')
  const exports = {}
  vm.runInNewContext(ts.transpileModule(code,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020}}).outputText,{exports})
  return new exports.SourcePackageInstallTasks()
}
test('local archives and index packages share one serial lane, retaining each archive result', async () => {
  const lane = installLane(), starts = []
  let finishFirst
  const firstResult = {ok:true,id:'local.one'}, secondResult = {ok:false,reasonCode:'checksum_mismatch'}
  const service = subject('sourceRuntime/SourceIndexService.ets', 'SourceIndexService', ['installLocalArchive'], {
    appSourcePackageInstallTasks:lane, localArchiveTaskSequence:0,
    installFromArchive:async (_context,uri) => {
      starts.push(uri)
      if (uri === 'archive-one') return new Promise(resolve => { finishFirst = () => resolve(firstResult) })
      return secondResult
    },
  })
  service.context = {}
  const first = service.installLocalArchive('archive-one')
  const indexed = lane.run('indexed',async () => { starts.push('index'); return {ok:true} })
  const second = service.installLocalArchive('archive-two')
  await new Promise(setImmediate)
  assert.deepEqual(starts,['archive-one'])
  finishFirst()
  assert.equal(await first,firstResult)
  assert.equal((await indexed).ok,true)
  assert.equal(await second,secondResult)
  assert.deepEqual(starts,['archive-one','index','archive-two'])
  assert.equal(lane.pendingIds.length,0)
  const manager = subject('pages/SourcePackageManagerPage.ets','SourcePackageManagerPage',[],{})
  manager.busy=true; manager.importingLocalArchive=true
  assert.equal(manager.packageInstallAdmissionBlocked(),false)
  manager.importingLocalArchive=false
  assert.equal(manager.packageInstallAdmissionBlocked(),true)
})
test('two online packages run concurrently, duplicate shares result, third waits', async () => {
  const lane = installLane(), starts = []; let finishA, finishB, finishC
  const stateA = lane.stateFor('A'), stateB = lane.stateFor('B'), idle = lane.stateFor('idle')
  assert.equal(lane.stateFor('idle'), idle); assert.equal(idle.phase, 'idle')
  const a = lane.run('A', () => new Promise(resolve => {starts.push('A'); finishA = resolve}))
  const b = lane.run('B', () => new Promise(resolve => {starts.push('B'); finishB = resolve}))
  const c = lane.run('C', () => new Promise(resolve => {starts.push('C'); finishC = resolve}))
  assert.equal(lane.run('A', () => {throw Error('duplicate install')}), a)
  await new Promise(setImmediate)
  assert.deepEqual(starts, ['A','B']); assert.equal(lane.stateFor('C').phase,'queued')
  finishB({ok:true}); await b; await new Promise(setImmediate)
  assert.deepEqual(starts, ['A','B','C']); assert.equal(lane.stateFor('C').phase,'running')
  finishA({ok:true}); finishC({ok:true}); await Promise.all([a,c])
  assert.equal(lane.pendingIds.length,0); assert.equal(lane.runningId,'')
  assert.equal(lane.stateFor('A'), stateA); assert.equal(lane.stateFor('B'), stateB)
  assert.equal(stateA.phase, 'idle'); assert.equal(stateB.phase, 'idle'); assert.equal(idle.phase, 'idle')
})
test('local exclusive barrier waits for both preceding online installs and blocks following work', async () => {
  const lane=installLane(), starts=[]; let finishA,finishB,finishLocal
  const a=lane.run('A',()=>new Promise(resolve=>{starts.push('A');finishA=resolve}))
  const b=lane.run('B',()=>new Promise(resolve=>{starts.push('B');finishB=resolve}))
  const local=lane.run('local',()=>new Promise(resolve=>{starts.push('local');finishLocal=resolve}),false,true)
  const c=lane.run('C',async()=>{starts.push('C');return {ok:true}})
  await new Promise(setImmediate); assert.deepEqual(starts,['A','B'])
  finishA({ok:true}); await a; await new Promise(setImmediate); assert.deepEqual(starts,['A','B'])
  finishB({ok:true}); await b; await new Promise(setImmediate); assert.deepEqual(starts,['A','B','local'])
  finishLocal({ok:true}); await local; await c; assert.deepEqual(starts,['A','B','local','C'])
})
test('an installation rejection retires that source and does not poison the next queued package', async () => {
  const lane = installLane(); let failA
  const a = lane.run('A', () => new Promise((_resolve,reject) => {failA=reject}))
  const rejected = assert.rejects(a, /network/)
  const b = lane.run('B', async () => ({ok:true}))
  await new Promise(setImmediate); failA(Error('network')); await rejected
  assert.equal((await b).ok, true)
  assert.equal(lane.pendingIds.length,0)
  assert.equal(lane.stateFor('A').phase,'idle');assert.equal(lane.stateFor('B').phase,'idle')
  assert.equal((await lane.run('A', async () => ({ok:true}))).ok,true)
})
test('only queued identities are pending and each action reports its actual running or waiting state', () => {
  const manager = subject('pages/SourcePackageManagerPage.ets', 'SourcePackageManagerPage',
    ['packageInstallPending', 'packageActionLabel'], {t:key=>key})
  const states = {A:{phase:'running'}, B:{phase:'queued'}, C:{phase:'idle'}}
  manager.packageInstallTasks={
    stateFor:id=>states[id],
    get pendingIds(){throw Error('row subscribed to aggregate queue')},
    get runningId(){throw Error('row subscribed to aggregate running identity')},
  }
  assert.equal(manager.packageInstallPending('A'),true)
  assert.equal(manager.packageInstallPending('B'),true)
  assert.equal(manager.packageInstallPending('C'),false)
  assert.equal(manager.packageActionLabel('A',false),'source_pkg_installing')
  assert.equal(manager.packageActionLabel('B',true),'source_pkg_action_queued')
  assert.equal(manager.packageActionLabel('C',true),'source_pkg_action_update')
})

function settingsCapability(response, capabilities = ['settings'], onRequest = () => {}) {
  const source = fs.readFileSync(path.join(root,'sourceRuntime/SourceSettingsStore.ets'),'utf8')
  const tree = ts.createSourceFile('settings.ets',source,ts.ScriptTarget.Latest,true)
  const functions = tree.statements.filter(n=>ts.isFunctionDeclaration(n) &&
    ['loadSourceSettingsDescriptorsAsync','loadSourceSettingsDescriptorsForLocale',
      'isRuntimeRecord','negotiatedSettingsV2','checkedSettingsResponse'].includes(n.name.text))
  // The real registry preserves the admitted object until a package changes.
  const entry = { capabilities }
  const output={}
  vm.runInNewContext(ts.transpileModule(functions.map(fn=>fn.getText(tree)).join('\n'),{compilerOptions:{module:ts.ModuleKind.CommonJS}}).outputText,{
    exports:output, runRegisteredSourceRequestByIdAsync:async()=>{onRequest();return {response}},
    normalizeSourceSettingDescriptors:r=>r.data?.settings ?? r.data?.items ?? [], Date, JSON, Array,
    appSourceSettingObservationStore: { loadForSource: async () => ({}) },
    ...productionModule('sourceRuntime/SourceSettingsV2.ets', {}),
    ...productionModule('sourceRuntime/SourceHostFeatures.ets', { deviceInfo: { sdkApiVersion: 23 } }),
    appSourceSettingsStore: { descriptorValuesForSource: () => ({}), revisionForSource: () => 'same' },
    sourceRuntimeLocaleRevision: () => 'fixture-locale',
  })
  return output.loadSourceSettingsDescriptorsAsync({lookup:()=>({entry})},'source')
}
test('only successful empty settings or explicit unsupported operation establish that no settings exist', async()=>{
  let calls=0
  const unsupported=await settingsCapability(undefined, [],()=>{calls++})
  assert.equal(unsupported.ready,true);assert.equal(unsupported.descriptors.length,0);assert.equal(calls,0)
  const none=await settingsCapability({ok:true,data:{settings:[]}})
  assert.equal(none.ready,true); assert.equal(none.descriptors.length,0)
  const yes=await settingsCapability({ok:true,data:{settings:[{id:'region'}]}})
  assert.equal(yes.ready,true); assert.equal(yes.descriptors.length,1)
  for (const code of ['unsupported_operation','unsupported','not_implemented','not_supported']) {
    assert.equal((await settingsCapability({ok:false,error:{code}})).ready,true)
  }
  for(const response of [undefined,{ok:false,error:{code:'wasm_call_failed'}},{ok:true,data:{}}]) {
    assert.equal((await settingsCapability(response)).ready,false)
  }
})
// The latest user prohibition replaces the old optimistic unknown settings entry.
test('route settings capability hides empty and unavailable sources and ignores a departed route', async()=>{
  let result={ready:true,descriptors:[]},finish
  const changes=[]
  const host=subject('components/SourceSettingsSheetHost.ets','SourceSettingsSheetHost',
    ['loadAvailability'],{appSourceRuntimeRegistry:{},loadSourceSettingsDescriptorsAsync:()=>result})
  Object.assign(host,{mounted:true,sourceId:'A',onAvailabilityChanged:value=>changes.push(value)})
  await host.loadAvailability(); assert.deepEqual(changes,[false])
  result={ready:false,descriptors:[]}; await host.loadAvailability();assert.deepEqual(changes,[false,false])
  result=new Promise(resolve=>{finish=resolve});const loading=host.loadAvailability();host.mounted=false
  finish({ready:true,descriptors:[{id:'region'}]});await loading;assert.deepEqual(changes,[false,false])
})


test('a source download reports bytes on its own task and installs only after the complete stream', async () => {
  const lane = installLane(), events = new Map(), installedBytes = []
  const archive = productionModule('sourceRuntime/SourcePackageHashWorker.ets', {}, ['assembleSourcePackageBytes'])
  const request = {
    on: (name, callback) => events.set(name, callback),
    requestInStream: async () => {
      events.get('dataReceive')(Uint8Array.of(1, 2).buffer)
      events.get('dataReceiveProgress')({receiveSize:2,totalSize:5})
      return 200
    },
    destroy() {},
  }
  const service = subject('sourceRuntime/SourceIndexService.ets', 'SourceIndexService',
    ['downloadAndInstall'], {
      ...globals, ...archive, setTimeout, clearTimeout,
      SOURCE_PACKAGE_DOWNLOAD_MAX_BYTES: 50 * 1024 * 1024,
      SOURCE_PACKAGE_READ_TIMEOUT_MS: 1000,
      appSourcePackageInstallTasks: lane,
      safeResolvePkgUrl: () => 'https://source.test/package.koma',
      isValidHttpUrl: () => true,
      http: {createHttp:()=>request,RequestMethod:{GET:'GET'}},
      computeSourcePackageSha256: () => 'digest',
      installFromBytes: async (_context, bytes) => {
        installedBytes.push(...bytes)
        return {ok:true,id:'A'}
      },
    })
  const result = lane.run('A', () => service.downloadAndInstall('https://source.test/index.json',
    {id:'A',pkg:'package.koma',sha256:'digest'}, () => true, false))
  await new Promise(setImmediate)
  assert.equal(lane.stateFor('A').downloadProgress,40)
  assert.equal(lane.stateFor('B').downloadProgress,0)
  assert.deepEqual(installedBytes,[])
  events.get('dataReceive')(Uint8Array.of(3, 4, 5).buffer)
  events.get('dataEnd')()
  assert.equal((await result).ok,true)
  assert.deepEqual(installedBytes,[1,2,3,4,5])
  assert.equal(lane.stateFor('A').downloadProgress,0)
  assert.equal(lane.stateFor('A').phase,'idle')
})

test('update-all keeps per-source actions and shows one summary after the last update', async () => {
  const lane = installLane(), calls = [], statuses = [], toasts = []
  const packages = [installed('A','1'), installed('B','1',false), installed('C','1')]
  let finishA
  const manager = subject('pages/SourcePackageManagerPage.ets', 'SourcePackageManagerPage',
    ['updateAllAvailablePackages','updateInstalledPackage','packageInstallPending'], {
      ...globals, t:key=>key, tf:(key,...args)=>[key,...args], sourceDisplayName:(_id,name)=>name,
    })
  const candidates = ['A','B','C'].map(id=>({entry:indexed(id,'2'),indexUrl:`https://${id}.test/index.json`}))
  Object.assign(manager, {
    busy:false, packageInstallTasks:lane, indexInstallBusy:true, updateInstallSourceId:'other',
    availablePackageUpdates:()=>candidates,
    installedPackage:id=>packages.find(item=>item.id===id),
    context:()=>({}), refreshInstalledPackage:id=>packages.find(item=>item.id===id), showToast:message=>toasts.push(message),
    setUpdateStatus:status=>statuses.push([status.sourceId,status.status]),
    sourceIndexService:{installPackage:(url,item)=>lane.run(item.id,async()=>{
      calls.push([item.id,url])
      if(item.id==='A') await new Promise(resolve=>{finishA=resolve})
      if(item.id==='C') return {ok:false,reasonCode:'network_error'}
      packages.find(p=>p.id===item.id).version=item.version
      return {ok:true}
    })},
    sourceRedactedReasonText:()=>'',
  })
  const batch = manager.updateAllAvailablePackages()
  const duplicate = manager.updateAllAvailablePackages()
  assert.deepEqual(Array.from(lane.pendingIds),['A','B','C'])
  await new Promise(setImmediate)
  assert.deepEqual(calls,[['A','https://A.test/index.json'],['B','https://B.test/index.json'],['C','https://C.test/index.json']])
  assert.equal(lane.runningId,'A')
  assert.deepEqual(toasts,[])
  finishA()
  await Promise.all([batch, duplicate])
  assert.deepEqual(calls,[['A','https://A.test/index.json'],['B','https://B.test/index.json'],['C','https://C.test/index.json']])
  assert.deepEqual(statuses.slice().sort(),[['A','latest'],['B','latest'],['C','failed']])
  assert.equal(packages.find(p=>p.id==='B').enabled,false)
  assert.equal(lane.pendingIds.length,0)
  assert.deepEqual(toasts,[['source_pkg_batch_update_done',2,1,0]])

  await manager.updateInstalledPackage(packages[1], candidates[1])
  assert.equal(toasts.at(-1),'source_pkg_toast_updated')
  await manager.updateInstalledPackage(packages[2], candidates[2])
  assert.deepEqual(toasts.at(-1),['source_pkg_update_failed',''])
})


test('activity summary names the actual running source rather than the last queued request', () => {
  const manager = subject('pages/SourcePackageManagerPage.ets','SourcePackageManagerPage',
    ['packageActivityText'],{...presentation,t:key=>key,tf:(key,name)=>`${key}:${name}`,sourceDisplayName:(_id,name)=>name})
  manager.managerCache = Object.assign(subject('viewmodel/SourcePackageManagerCache.ets',
    'SourcePackageManagerCache', ['visibleCheckSummary'], {}), { checkSummaryKind: '' })
  Object.assign(manager,{
    packageInstallTasks:{runningId:'A'},
    installedPackage:id=>id==='A'?{id:'A',name:'Active A'}:undefined,
    indexEntries:[{id:'new',name:'New source'}],indexDisplayName:entry=>entry.name,
    statusText:'last completion',
  })
  assert.equal(manager.packageActivityText(),'source_pkg_update_running:Active A')
  manager.packageInstallTasks.runningId='new'
  assert.equal(manager.packageActivityText(),'source_pkg_install_running:New source')
  manager.packageInstallTasks.runningId=''
  assert.equal(manager.packageActivityText(),'last completion')
})

function incrementalManager(oldPackages, getReplacement, load) {
  const manager = subject('pages/SourcePackageManagerPage.ets', 'SourcePackageManagerPage', [
    'refreshInstalledPackage','reloadInstalledPackageSettings','reloadSettingsDescriptors','settingsAvailabilityText','publishSourceSettings','installedPackage',
  ], { ...globals, getInstalledSourcePackage: getReplacement,
    appSourceRuntimeRegistry: {}, appSourceSettingsStore: {loadForSource:()=>({})},
    loadSourceSettingsDescriptorsAsync: load, t:key=>key, tf:key=>key,
    resolveSourceLocalizedName:(name,names,locale)=>names?.[locale]??name,
    compareSourceNames:(left,_id,right)=>left.localeCompare(right),
  })
  Object.assign(manager,{languageState:{effectiveLocale:'zh-Hans'},packages:oldPackages,settingsReloadRevision:1,settingsSourceReloads:{},
    settingsDescriptorSnapshot:{},settingsAvailability:{},savedSettingCounts:{},settingsValidationStatuses:[],sourceSheetSourceId:''})
  return manager
}
test('single package install preserves unrelated row identities and only probes its settings',async()=>{
  const a=installed('A','1'),b=installed('B','1'),replacement=installed('A','2'),probed=[]
  const manager=incrementalManager([a,b],()=>replacement,async(_registry,id)=>{probed.push(id);return {ready:true,descriptors:[{id:'new'}]}})
  const bSchema=[{id:'B-option'}];manager.settingsDescriptorSnapshot={B:bSchema}
  manager.refreshInstalledPackage('A');await new Promise(setImmediate)
  assert.equal(manager.installedPackage('B'),b)
  assert.equal(manager.installedPackage('A'),replacement)
  assert.equal(manager.settingsDescriptorSnapshot.B,bSchema)
  assert.deepEqual(probed,['A'])
  assert.equal(manager.settingsDescriptorSnapshot.A[0].id,'new')
})
test('older initial schema load cannot overwrite a newer installed package schema',async()=>{
  const a=installed('A','1'),b=installed('B','1'),replacement=installed('A','2')
  let finishOld,calls=0
  const manager=incrementalManager([a,b],()=>replacement,async(_registry,id)=>{
    if(id==='A' && calls++===0)return new Promise(resolve=>{finishOld=resolve})
    return {ready:true,descriptors:[{id:id==='A'?'new-A':'current-B'}]}
  })
  const oldLoad=manager.reloadSettingsDescriptors(manager.packages.slice(),1)
  await new Promise(setImmediate)
  manager.refreshInstalledPackage('A');await new Promise(setImmediate)
  finishOld({ready:true,descriptors:[{id:'old-A'}]});await oldLoad
  assert.equal(manager.settingsDescriptorSnapshot.A[0].id,'new-A')
  assert.equal(manager.settingsDescriptorSnapshot.B[0].id,'current-B')
})

// The user rejected replaying cache hydration and automatic checks on every
// destination creation. Exercise the retained production owner before navigation.
function retainedCache(service, packages = [], registry = { revision: 0 }, timing = {}) {
  const source=fs.readFileSync(path.join(root,'viewmodel/SourcePackageManagerCache.ets'),'utf8')
    .replace(/^import[\s\S]*?from '[^']+'\n/gm,'').replace(/@ObservedV2/g,'').replace(/@Trace /g,'')
  const exports={}
  vm.runInNewContext(ts.transpileModule(source,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020}}).outputText,{
    exports,console,JSON,Map,Promise,Date,setTimeout,mergeSourceIndexCatalog,subscriptionIdentity,
    ...presentation,
    isSourcePackageCompatible:()=>true,
    AppStrings:{get:key=>key.startsWith('source_pkg_reason_')?key.slice('source_pkg_reason_'.length):key,format:(key,...values)=>JSON.stringify([key,...values])},
    listInstalled:()=>{registry.reads=(registry.reads??0)+1;return packages},connectSourceRuntimeState:()=>registry,
    resolveSourceLocalizedName:name=>name,compareSourceNames:(a,_id,b)=>a.localeCompare(b),
    SourceIdentityIconState:globals.SourceIdentityIconState,SourceIndexService:class{constructor(){return service}},
    ...timing,
  })
  return new exports.SourcePackageManagerCache()
}
test('source update badges and check summaries exclude hidden languages and adult sources', async () => {
  const url = 'https://sources.example.test/index.json'
  const packages = [
    { ...installed('safe', '1'), lang: 'zh-Hans' },
    { ...installed('adult', '1'), lang: 'zh-Hans', nsfw: true },
    { ...installed('english', '1'), lang: 'en' },
    { ...installed('adult-latest', '1'), lang: 'zh-Hans', nsfw: true },
    { ...installed('safe-latest', '1'), lang: 'zh-Hans' },
    { ...installed('missing', '1'), lang: 'ja' },
  ]
  const offers = packages.slice(0, 5).map((pkg, index) => ({
    ...entry(pkg.id), lang: pkg.lang, nsfw: pkg.nsfw, version: index < 3 ? '2' : '1',
  }))
  const service = {
    loadSavedUrl: async () => url,
    loadSavedRepositories: async () => [],
    loadCachedIndex: async () => offers,
    loadIndexIcons: async () => {},
    saveUrl: async () => {},
    fetchIndex: async () => ({ ok: true, entries: offers }),
  }
  const cache = retainedCache(service, packages)
  const context = { filesDir: 'data' }
  await cache.prepare(context, 'zh')
  await cache.check(context)
  const hidden = { languages: ['zh-Hans'], rating: 'all', showAdult: false }
  const shown = { ...hidden, showAdult: true }
  assert.equal(cache.updateCount, 3)
  assert.equal(cache.visibleUpdateCount(hidden), 1)
  assert.equal(cache.visibleUpdateCount(shown), 2)
  assert.equal(cache.visibleCheckSummary(cache.statusText, hidden), JSON.stringify(['source_pkg_check_complete', 1, 1, 0]))
  assert.equal(cache.visibleCheckSummary(cache.statusText, shown), JSON.stringify(['source_pkg_check_complete', 2, 2, 0]))
})

test('cached repository updates survive failed checks and reconcile installed versions', async () => {
  const packages = [installed('A', '1'), installed('B', '1')]
  const active = 'https://a.test/index.json', other = 'https://b.test/index.json'
  const service = { loadSavedUrl: async () => active, loadSavedRepositories: async () => [{ url: other }],
    loadCachedIndex: async url => url === active ? [{ ...entry('A'), version: '2' }] : [{ ...entry('B'), version: '3' }],
    loadIndexIcons: async () => {}, saveUrl: async () => {}, fetchIndex: async () => ({ ok: false, reasonCode: 'network_error' }) }
  const registry = { revision: 0 }
  const cache = retainedCache(service, packages, registry), context = { filesDir: 'data' }
  await cache.prepare(context, 'zh'); assert.equal(cache.updateCount, 2)
  await cache.check(context); assert.equal(cache.updateCount, 2)
  packages[0] = installed('A', '2'); packages.splice(1, 1)
  registry.revision += 1
  await cache.prepare(context, 'zh'); assert.equal(cache.updateCount, 0)
})
test('update checks find a source in another enabled subscription after its old address disappears', async () => {
  const old='https://old.test/index.json', next='https://new.test/index.json'
  const packages=[{...installed('A','1'),catalogOrigin:old}]
  const update={...entry('A'),version:'2',sha256:'a'.repeat(64)}
  const service={loadSavedUrl:async()=>next,loadSavedRepositories:async()=>[{url:next}],
    loadCachedIndex:async()=>[update],loadIndexIcons:async()=>{},saveUrl:async()=>{},
    fetchIndex:async()=>({ok:true,entries:[update]})}
  const cache=retainedCache(service,packages),context={filesDir:'data'}
  await cache.prepare(context,'zh')
  assert.equal(cache.updateCount,1)
  await cache.check(context)
  assert.equal(cache.updateCount,1)
  assert.equal(cache.packageUpdateStatuses[0].remoteIndexUrl,next)
})
test('same repository update check shares the in-flight request', async () => {
  let finish, calls = 0, saves = 0
  const active = 'https://a.test/index.json'
  const service = { loadSavedUrl: async () => active, loadSavedRepositories: async () => [],
    loadCachedIndex: async () => undefined, loadIndexIcons: async () => {}, saveUrl: async () => { saves++ },
    fetchIndex: async () => { calls++; return new Promise(resolve => { finish = resolve }) } }
  const cache = retainedCache(service, [installed('A', '1')]), context = { filesDir: 'data' }
  await cache.prepare(context, 'zh'); const first = cache.check(context); const second = cache.check(context)
  await new Promise(setImmediate); assert.equal(calls, 1); finish({ ok: true, entries: [{ ...entry('A'), version: '2' }] })
  await Promise.all([first, second]); assert.equal(cache.updateCount, 1)
  assert.equal(saves, 0)
  const explicit = cache.check(context, active)
  await new Promise(setImmediate)
  finish({ ok: true, entries: [{ ...entry('A'), version: '2' }] })
  await explicit
  assert.equal(saves, 1)
})
test('a failed repository retains its known update when another repository succeeds', async () => {
  const active = 'https://a.test/index.json', other = 'https://b.test/index.json'
  const service = { loadSavedUrl: async () => active, loadSavedRepositories: async () => [{ url: other }],
    loadCachedIndex: async url => url === other ? [{ ...entry('B'), version: '3' }] : undefined,
    loadIndexIcons: async () => {}, saveUrl: async () => {},
    fetchIndex: async url => url === other ? { ok: false, reasonCode: 'network_error' } :
      { ok: true, entries: [{ ...entry('A'), version: '2' }] } }
  const cache = retainedCache(service, [installed('A', '1'), installed('B', '1')]), context = { filesDir: 'data' }
  await cache.prepare(context, 'zh'); assert.equal(cache.updateCount, 1)
  await cache.check(context); assert.equal(cache.updateCount, 2)
})
test('removing a saved repository retires its update even if a stale page is captured or checks fail', async () => {
  const active = 'https://a.test/index.json', removed = 'https://b.test/index.json'
  const service = { loadSavedUrl: async () => active, loadSavedRepositories: async () => [{ url: active }, { url: removed }],
    loadCachedIndex: async url => url === removed ? [{ ...entry('B'), version: '3' }] : undefined,
    loadIndexIcons: async () => {}, saveUrl: async () => {}, fetchIndex: async () => ({ ok: false, reasonCode: 'network_error' }) }
  const cache = retainedCache(service, [installed('B', '1')]), context = { filesDir: 'data' }
  await cache.prepare(context, 'zh'); assert.equal(cache.updateCount, 1)
  const stale = cache.packageUpdateStatuses.slice(), before = cache.revision
  cache.rememberSavedIndex(active, [{ url: active }])
  assert.equal(cache.updateCount, 0); assert.ok(cache.revision > before)
  cache.capture(cache.revision, true, cache.packages, active, cache.sourceIndexRepositories,
    cache.indexEntries, cache.indexIconStates, cache.displayedIndexUrl, {}, stale, '', '')
  assert.equal(cache.updateCount, 0)
  service.loadSavedRepositories = async () => [{ url: active }]
  await cache.check(context); assert.equal(cache.updateCount, 0)
})
test('cache is ready before navigation, revisits retain row/icon inputs and do not recheck online',async()=>{
  let reads=0,fetches=0;const metadata=[entry('A')]
  const service={loadSavedUrl:async()=> 'https://saved.test/index.json',loadSavedRepositories:async()=>[],
    loadCachedIndex:async()=>{reads++;return metadata},loadIndexIcons:async()=>{},
    saveUrl:async()=>{},fetchIndex:async()=>{fetches++;return {ok:true,entries:metadata}}}
  const registry={revision:0}
  const cache=retainedCache(service,[installed('B','1')],registry),context={filesDir:'data'}
  await cache.prepare(context,'zh');const rows=cache.indexEntries,icons=cache.indexIconStates,packages=cache.packages
  // Multi-subscription catalogs clone cached DTOs to attach host-owned provenance;
  // the published row and icon identities must still survive all revisits.
  assert.notEqual(rows[0],metadata[0]);assert.equal(metadata[0].repositoryUrl,undefined)
  assert.equal(rows[0].repositoryUrl,'https://saved.test/index.json');assert.equal(fetches,0)
  await cache.prepare(context,'zh');assert.equal(reads,1);assert.equal(fetches,0)
  assert.equal(cache.indexEntries,rows);assert.equal(cache.indexIconStates,icons);assert.equal(cache.packages,packages)
  cache.revalidateInBackground(context);await new Promise(setImmediate);assert.equal(fetches,1)
  const revision=cache.revision;await cache.prepare(context,'zh');cache.revalidateInBackground(context)
  await new Promise(setImmediate);assert.equal(fetches,1);assert.equal(cache.revision,revision)
  assert.equal(registry.reads,1)
  assert.equal(cache.indexEntries,rows);assert.equal(cache.indexIconStates,icons)
})
test('catalog refresh retains an unchanged row while publishing translations and package digest changes', async () => {
  const url = 'https://saved.test/index.json'
  const cached = [entry('A'), { ...entry('B'), sha256: 'old-digest', localizedNames: { en: 'Old name' } }]
  const remote = [
    { ...cached[0] },
    { ...cached[1], localizedNames: { en: 'New name' } },
  ]
  const context = { filesDir: 'data' }
  const cache = retainedCache({
    loadSavedUrl: async () => url, loadSavedRepositories: async () => [{ url }],
    loadCachedIndex: async () => cached, loadIndexIcons: async () => {},
    saveUrl: async () => {}, fetchIndex: async () => ({ ok: true, entries: remote }),
  })
  await cache.prepare(context, 'en')
  const [a, b] = cache.indexEntries
  const icons = cache.indexIconStates
  await cache.check(context)
  assert.equal(cache.indexEntries[0], a)
  assert.notEqual(cache.indexEntries[1], b)
  assert.equal(cache.indexEntries[1].localizedNames.en, 'New name')
  assert.equal(cache.indexIconStates, icons)
  const renamed = cache.indexEntries[1]
  remote[1] = { ...remote[1], sha256: 'new-digest' }
  await cache.check(context)
  assert.equal(cache.indexEntries[0], a)
  assert.notEqual(cache.indexEntries[1], renamed)
  assert.equal(cache.indexEntries[1].sha256, 'new-digest')
  assert.equal(cache.indexEntries[1].repositoryUrl, url)
  assert.equal(cache.indexIconStates, icons)
})
test('retiring a check between comparison slices keeps the last complete catalog', async () => {
  const url = 'https://saved.test/index.json'
  const context = { filesDir: 'data' }
  let now = 0
  const pending = []
  const cache = retainedCache({
    loadSavedUrl: async () => url, loadSavedRepositories: async () => [{ url }],
    loadCachedIndex: async () => [entry('A'), entry('B')], loadIndexIcons: async () => {},
    saveUrl: async () => {}, fetchIndex: async () => ({ ok: true, entries: [entry('C'), entry('D')] }),
  }, [], undefined, { Date: { now: () => { now += 10; return now } }, setTimeout: resume => pending.push(resume) })
  await cache.prepare(context, 'en')
  const catalog = cache.indexEntries
  const check = cache.check(context)
  await new Promise(setImmediate)
  assert.equal(pending.length, 1)
  assert.equal(cache.indexEntries, catalog)
  cache.retireCheck()
  pending.shift()()
  await check
  assert.equal(cache.indexEntries, catalog)
})
test('invalidated hydration cannot publish an old repository over the new cache',async()=>{
  let finish;let url='https://old.test/index.json'
  const cache=retainedCache({loadSavedUrl:async()=>url,loadSavedRepositories:async()=>[],loadIndexIcons:async()=>{},
    loadCachedIndex:async()=>url.includes('old')?new Promise(resolve=>{finish=resolve}):[entry('new')]})
  const old=cache.prepare({filesDir:'data'},'zh');await new Promise(setImmediate)
  cache.invalidate();url='https://new.test/index.json';await cache.prepare({filesDir:'data'},'zh')
  finish([entry('old')]);await old
  assert.equal(cache.sourceIndexUrl,url);assert.equal(cache.indexEntries[0].id,'new')
})

test('fresh install results and settings survive the previous frame package cache', async () => {
  const before = installed('A', '1.0'), after = installed('A', '2.0'), neighbor = installed('B', '1.0')
  const descriptors = [{ key: 'language' }]
  const manager = subject('pages/SourcePackageManagerPage.ets', 'SourcePackageManagerPage', [
    'updateInstalledPackage', 'refreshInstalledPackage', 'reloadInstalledPackageSettings',
    'publishSourceSettings', 'setUpdateStatus', 'installedPackage',
  ], { ...globals, getInstalledSourcePackage: () => after,
    resolveSourceLocalizedName: name => name, compareSourceNames: (left, _id, right) => left.localeCompare(right),
    appSourceSettingsStore: { loadForSource: () => ({}) }, appSourceRuntimeRegistry: {},
    loadSourceSettingsDescriptorsAsync: async () => ({ ready: true, descriptors }),
    sourceDisplayName: (_id, name) => name, t: key => key, tf: key => key,
  })
  Object.assign(manager, { packages: [before, neighbor], busy: false, packageUpdateStatuses: [],
    languageState: { effectiveLocale: 'zh-CN' }, sourceSheetSourceId: '', savedSettingCounts: {},
    settingsValidationStatuses: [], settingsSourceReloads: {}, settingsReloadRevision: 0,
    settingsDescriptorSnapshot: { A: [] }, settingsAvailability: { A: 'old' },
    settingsAvailabilityText: values => `fields:${values.length}`, packageInstallPending: () => false,
    sourceIndexService: { installPackage: async () => ({ ok: true, id: 'A' }) }, showToast() {},
  })
  // Official V2 behavior: a Computed value retains its old result until the
  // next frame, even after this task writes packages or awaits a ready result.
  Object.defineProperty(manager, 'installedPackagesById', { value: new Map([['A', before], ['B', neighbor]]) })
  const reloadSettings = manager.reloadInstalledPackageSettings.bind(manager)
  let settingsCompleted
  manager.reloadInstalledPackageSettings = (...args) => {
    settingsCompleted = reloadSettings(...args)
    return settingsCompleted
  }
  await manager.updateInstalledPackage(before, { entry: indexed('A', '2.0'), indexUrl: 'https://index.test/index.json' })
  await settingsCompleted
  assert.deepEqual({ version: manager.packageUpdateStatuses[0].localVersion,
    fields: manager.settingsDescriptorSnapshot.A, availability: manager.settingsAvailability.A },
  { version: '2.0', fields: descriptors, availability: 'fields:1' })
  assert.equal(manager.packages.find(item => item.id === 'B'), neighbor)
})

test('background update completions publish each actual registry change without reverting other updates', async () => {
  const active = 'https://index.test/index.json'
  const failedIndex = 'https://other.test/index.json'
  const old = ['A', 'B', 'C'].map(id => installed(id, '1'))
  const service = { loadSavedUrl: async () => active, loadSavedRepositories: async () => [{ url: failedIndex }],
    loadCachedIndex: async url => url === active ? old.map(source => indexed(source.id, '2')) : undefined,
    loadIndexIcons: async () => {}, saveUrl: async () => {},
    fetchIndex: async url => url === active ? { ok: true, entries: old.map(source => indexed(source.id, '2')) } :
      { ok: false, reasonCode: 'network_error' } }
  const cache = retainedCache(service, old), context = { filesDir: 'data' }
  await cache.prepare(context, 'zh'); assert.equal(cache.updateCount, 3)
  const current = new Map(old.map(source => [source.id, source]))
  let finishA
  const manager = subject('pages/SourcePackageManagerPage.ets', 'SourcePackageManagerPage', [
    'updateInstalledPackage', 'refreshInstalledPackage', 'reloadInstalledPackageSettings', 'publishSourceSettings', 'setUpdateStatus',
    'checkInstalledUpdates', 'retainDisplayCache', 'restoreDisplayCache', 'aboutToDisappear',
  ], { ...globals, getInstalledSourcePackage: id => current.get(id),
    resolveSourceLocalizedName: name => name, compareSourceNames: (left, _id, right) => left.localeCompare(right),
    appSourceSettingsStore: { loadForSource: () => ({}) }, appSourceRuntimeRegistry: {},
    loadSourceSettingsDescriptorsAsync: async () => ({ ready: true, descriptors: [] }),
    sourceDisplayName: (_id, name) => name, t: key => key, tf: key => key })
  Object.assign(manager, { managerCache: cache, packages: old.slice(), packageUpdateStatuses: cache.packageUpdateStatuses.slice(),
    catalogStyle: new SourceCatalogStyle(), installedListData: { motion: { reset() {} } },
    availableListData: { motion: { reset() {} } },
    settingsRouteActive: true, initialSettingsSourceId: '', busy: false, languageState: { effectiveLocale: 'zh' },
    context: () => context, currentIndexUrlOrPrompt: async () => active,
    sourceIndexUrl: active, sourceIndexUrlEdited: false, sourceIndexRepositories: cache.sourceIndexRepositories,
    indexEntries: cache.indexEntries, indexIconStates: cache.indexIconStates, displayedIndexUrl: cache.displayedIndexUrl,
    sourceIndexFailures: {}, displayCacheRevision: cache.revision, statusText: cache.statusText,
    indexStatusText: cache.indexStatusText, indexLoadRevision: 0, indexDisplayRevision: 0, savedIndexLoadRevision: 0,
    sourceSheetSourceId: '', savedSettingCounts: {}, settingsValidationStatuses: [], settingsSourceReloads: {},
    settingsReloadRevision: 0, settingsDescriptorSnapshot: {}, settingsAvailability: {},
    settingsAvailabilityText: () => '', packageInstallPending: () => false, showToast() {},
    sourceIndexService: { installPackage: async (_url, item) => {
      if (item.id === 'C') return { ok: false, reasonCode: 'network_error' }
      if (item.id === 'A') await new Promise(resolve => { finishA = resolve })
      current.set(item.id, installed(item.id, '2')); return { ok: true, id: item.id }
    } }, sourceRedactedReasonText: reason => reason })
  await manager.checkInstalledUpdates()
  assert.equal(cache.statusText, JSON.stringify(['source_pkg_check_incomplete', 3]))
  manager.aboutToDisappear()
  const before = cache.revision
  const first = manager.updateInstalledPackage(old[0], { entry: indexed('A', '2'), indexUrl: active })
  const second = manager.updateInstalledPackage(old[1], { entry: indexed('B', '2'), indexUrl: active })
  await second
  assert.equal(cache.updateCount, 2); assert.ok(cache.revision > before)
  assert.equal(cache.statusText, JSON.stringify(['source_pkg_check_incomplete', 2]))
  finishA(); await first
  assert.equal(cache.updateCount, 1)
  assert.equal(cache.statusText, JSON.stringify(['source_pkg_check_incomplete', 1]))
  await manager.updateInstalledPackage(old[2], { entry: indexed('C', '2'), indexUrl: active })
  assert.equal(cache.updateCount, 1)
  assert.equal(cache.packages.find(source => source.id === 'A').version, '2')
  assert.equal(cache.packages.find(source => source.id === 'B').version, '2')
  manager.sourceIndexService.installPackage = async (_url, item) => {
    current.set(item.id, installed(item.id, '2')); return { ok: true, id: item.id }
  }
  await manager.updateInstalledPackage(old[2], { entry: indexed('C', '2'), indexUrl: active })
  assert.equal(cache.updateCount, 0)
  assert.equal(cache.statusText, JSON.stringify(['source_pkg_check_incomplete', 0]))
  assert.equal(cache.packages.find(source => source.id === 'C').version, '2')
  cache.capture(cache.revision, true, cache.packages, active, cache.sourceIndexRepositories,
    cache.indexEntries, cache.indexIconStates, cache.displayedIndexUrl, cache.sourceIndexFailures,
    cache.packageUpdateStatuses, 'install-in-progress', '')
  cache.recordInstalledPackage(installed('A', '3'))
  assert.equal(cache.statusText, 'install-in-progress')
})

function updateCheckManager(packages, replies, statuses = []) {
  packages = packages.map(source => ({ ...source, lang: '' }))
  const manager = subject('pages/SourcePackageManagerPage.ets', 'SourcePackageManagerPage', [
    'checkInstalledUpdates', 'retainDisplayCache', 'restoreDisplayCache', 'sourceIndexUrlsForUpdate', 'checkedUpdateStatuses', 'installedPackage',
    'compareVersion', 'entryDeclaresPackageIcon', 'needsPackageIdentityIconRepair', 'updateAvailableFor',
    'updateStatus', 'updateStatusText', 'packageListMetaText', 'savedIndexSubtitle', 'setSavedIndexFailure', 'fetchIndex',
  ], { ...globals, t: key => key, tf: (key, ...values) => JSON.stringify([key, ...values]) })
  Object.assign(manager, { packages, packageUpdateStatuses: statuses, sourceIndexFailures: {},
    sourceIndexUrl: 'https://active.test/index.json', indexEntries: [], indexIconStates: {},
    sourceIndexRepositories: [], indexLoadRevision: 0, indexDisplayRevision:0, savedIndexLoadRevision: 0, displayCacheRevision:0, settingsRouteActive:true,
    indexFetchBusy: false, updateCheckBusy: false,
    currentIndexUrlOrPrompt: async () => manager.sourceIndexUrl,
    sourceReasonText: reason => reason, sourceRedactedReasonText: reason => reason,
    sourceIndexService: { saveUrl: async () => {}, loadIndexIcons:async()=>{}, loadCachedIndex:async()=>undefined,
      loadSavedRepositories: async () => [...replies.keys()].map(url => ({ url })),
      fetchIndex: async url => replies.get(url) },
    showIndexEntries: (_url, entries) => { manager.indexEntries = entries },
  })
  manager.context=()=>({filesDir:'data'})
  manager.managerCache=retainedCache(manager.sourceIndexService,packages)
  manager.managerCache.packages=packages
  return manager
}

test('partial repository check cannot conclude latest/missing and retains fresh and previously confirmed updates', async () => {
  const active = 'https://active.test/index.json', other = 'https://other.test/index.json'
  const known = indexed('C', '2.0')
  const replies = new Map([[active, { ok: true, entries: [indexed('A', '1.0'), indexed('D', '2.0')] }],
    [other, { ok: false, reasonCode: 'network_error', entries: [] }]])
  const manager = updateCheckManager(['A','B','C','D'].map(id => installed(id, '1.0')), replies,
    [{ sourceId: 'C', status: 'update', localVersion: '1.0', remoteEntry: known, remoteIndexUrl: other }])
  await manager.checkInstalledUpdates()
  assert.deepEqual(Array.from(manager.packageUpdateStatuses, value => [value.sourceId, value.status]),
    [['A','incomplete'], ['B','incomplete'], ['C','update'], ['D','update']])
  assert.equal(manager.updateStatus('C').remoteEntry, known)
  assert.equal(manager.updateStatus('D').remoteIndexUrl, active)
  assert.equal(manager.statusText, JSON.stringify(['source_pkg_check_incomplete', 2]))
  // The current user correction removes repeated global uncertainty from rows.
  // Keep incomplete data and confirmed update actions while showing identity only.
  assert.equal(manager.updateStatusText(manager.packages[0]), '')
  assert.equal(manager.packageListMetaText(manager.packages[0]), 'v1.0')
  assert.equal(manager.savedIndexSubtitle({ url: other }), JSON.stringify(['source_pkg_check_failed','network_error']))
  assert.equal(manager.savedIndexSubtitle({ url: active }), 'source_pkg_current_index')
  assert.equal(manager.updateCheckBusy, false)
})

test('successful address retry clears its failure; all-failed checks retain known updates', async () => {
  const active = 'https://active.test/index.json', other = 'https://other.test/index.json'
  const replies = new Map([[active, { ok: true, entries: [indexed('A','1.0')] }],
    [other, { ok: false, reasonCode: 'network_error', entries: [] }]])
  const manager = updateCheckManager(['A','B','C'].map(id => installed(id,'1.0')), replies)
  await manager.checkInstalledUpdates()
  replies.set(other, { ok: true, entries: [indexed('B','2.0')] })
  manager.sourceIndexUrl = other
  await manager.fetchIndex()
  assert.equal(manager.sourceIndexFailures[other], undefined)
  assert.equal(manager.savedIndexSubtitle({ url: other }), 'source_pkg_current_index')
  await manager.checkInstalledUpdates()
  assert.deepEqual(Array.from(manager.packageUpdateStatuses, value => [value.sourceId,value.status]),
    [['A','latest'],['B','update'],['C','missing']])
  assert.equal(manager.statusText, JSON.stringify(['source_pkg_check_complete',1,1,1]))
  assert.equal(manager.packageListMetaText(manager.packages[0]), 'v1.0')
  for (const url of replies.keys()) replies.set(url, { ok: false, entries: [], reasonCode: 'network_error' })
  await manager.checkInstalledUpdates()
  // The adopted persistent badge contract retains B's previously confirmed
  // update when every repository fails; unknown sources still report failure.
  assert.deepEqual(Array.from(manager.packageUpdateStatuses, value => value.status), ['failed','update','failed'])
  assert.equal(manager.statusText, JSON.stringify(['source_pkg_check_failed','network_error']))
  assert.equal(Object.keys(manager.sourceIndexFailures).length, 2)
})

test('invalidating a queued or in-flight cache check stops later repositories and cannot publish old results',async()=>{
  let finish;const calls=[],active='https://active.test/index.json',other='https://other.test/index.json'
  const service={loadSavedUrl:async()=>active,loadSavedRepositories:async()=>[{url:other}],loadCachedIndex:async()=>[entry('A')],loadIndexIcons:async()=>{},saveUrl:async()=>{},
    fetchIndex:async url=>{calls.push(url);return url===active?new Promise(resolve=>{finish=resolve}):{ok:true,entries:[entry('B')]}}}
  const cache=retainedCache(service,[installed('A','1')]);await cache.prepare({filesDir:'data'},'zh')
  const running=cache.check({filesDir:'data'});await new Promise(setImmediate)
  cache.invalidate();finish({ok:true,entries:[entry('A')]});await running
  assert.deepEqual(calls,[active]);assert.equal(cache.packageUpdateStatuses.length,0)
})

// A URL typed in the sheet is a draft, not a saved repository. It must retire
// old background work without becoming the retained URL when the route closes.
test('editing a repository retires background results and cannot retain an unsaved URL',async()=>{
  let finish;const active='https://saved.test/index.json',other='https://other.test/index.json',draft='https://draft.test/index.json',calls=[]
  const service={loadSavedUrl:async()=>active,loadSavedRepositories:async()=>[{url:other}],loadCachedIndex:async()=>[entry('A')],loadIndexIcons:async()=>{},saveUrl:async()=>{},
    fetchIndex:async url=>{calls.push(url);return new Promise(resolve=>{finish=resolve})}}
  const cache=retainedCache(service,[installed('A','1')]);await cache.prepare({filesDir:'data'},'zh')
  const originalRows=cache.indexEntries,originalIcons=cache.indexIconStates
  const manager=subject('pages/SourcePackageManagerPage.ets','SourcePackageManagerPage',
    ['restoreDisplayCache','retainDisplayCache','setSourceIndexUrl'],globals)
  Object.assign(manager,{managerCache:cache,sourceIndexUrl:'',sourceIndexUrlEdited:false,indexLoadRevision:0,indexDisplayRevision:0,savedIndexLoadRevision:0})
  manager.restoreDisplayCache()
  const running=cache.check({filesDir:'data'});await new Promise(setImmediate)
  manager.setSourceIndexUrl(draft);manager.retainDisplayCache()
  assert.equal(cache.sourceIndexUrl,active);assert.equal(cache.indexEntries,originalRows);assert.equal(cache.indexIconStates,originalIcons)
  finish({ok:true,entries:[entry('old-result')]});await running
  assert.deepEqual(calls,[active]);assert.equal(cache.indexEntries,originalRows)
  manager.sourceIndexUrlEdited=false;manager.restoreDisplayCache();assert.equal(manager.sourceIndexUrl,active)
  service.saveUrl=async()=>{throw Error('save failed')};await cache.check({filesDir:'data'},draft)
  assert.equal(cache.sourceIndexUrl,active)
  cache.rememberSavedIndex(draft);cache.rememberSavedIndex(active,[{url:other}]);assert.equal(cache.sourceIndexUrl,draft)
})

test('overlapping sheet dismissals complete once and cannot dismiss a reopened sheet', () => {
  const sheet = createKomaSheetPresentation()
  sheet.open()
  const first = sheet.generation
  const opened = sheet.revision
  assert.equal(sheet.beginClosing(), true)
  sheet.requestClose()
  assert.equal(sheet.revision, opened)
  assert.equal(sheet.beginClosing(), false)
  assert.equal(sheet.complete(first), true)
  assert.equal(sheet.complete(first), false)

  sheet.open()
  assert.equal(sheet.complete(first), false)
  assert.equal(sheet.isOpen, true)
  sheet.requestClose()
  const requested = sheet.revision
  sheet.requestClose()
  assert.equal(sheet.revision, requested)
  assert.equal(sheet.complete(sheet.generation), true)
})

// A single failed source must never claim the shared saved-settings file is bad.
test('opening an unavailable source schema leaves other saved settings healthy', async()=>{
  const sourceSheet = createKomaSheetPresentation()
  sourceSheet.open()
  const manager=subject('pages/SourcePackageManagerPage.ets','SourcePackageManagerPage',
    ['openSourceSettingsFromSheet'],{...globals,appSourceRuntimeRegistry:{},
      loadSourceSettingsDescriptorsAsync:async()=>{throw Error('missing export')},})
  Object.assign(manager,{sourceSheet,sourceSettingsSheet:createKomaSheetPresentation(),
    sourceSheetSourceId:'A',savedSettingsReadFailed:false})
  await manager.openSourceSettingsFromSheet({id:'A'})
  assert.equal(manager.savedSettingsReadFailed,false)
  const toasts=[]
  const readFailure=subject('pages/SourcePackageManagerPage.ets','SourcePackageManagerPage',
    ['openSourceSettingsFromSheet'],{...globals,appSourceRuntimeRegistry:{},t:x=>x,
      loadSourceSettingsDescriptorsAsync:async()=>({ready:true,descriptors:[{id:'region'}]})})
  Object.assign(readFailure,{sourceSheet,sourceSettingsSheet:createKomaSheetPresentation(),
    sourceSheetSourceId:'A',savedSettingsReadFailed:false,
    openSettings(){throw Error('saved file read failed')},showToast:x=>toasts.push(x)})
  await readFailure.openSourceSettingsFromSheet({id:'A'})
  assert.equal(readFailure.savedSettingsReadFailed,true)
  assert.deepEqual(toasts,['source_pkg_reason_settings_read_failed'])
})

test('a real saved-settings read failure retains its known settings action and reports the read stage', async()=>{
  const visible=[],toast=[]
  const registry = { lookup: () => ({ entry: { enabled: true } }) }
  const { sourceHasAuthentication } = productionModule('sourceRuntime/SourceAuthenticationService.ets',
    { appSourceRuntimeRegistry: registry,
      ...productionModule('sourceRuntime/SourceRuntimeRegistry.ets', {}, ['sourceRuntimeEntryEnabled']),
      ...productionModule('sourceRuntime/SourceAuthenticationDescriptor.ets', { url: { URL } }) },
    ['sourceHasAuthentication'])
  const host=subject('components/SourceSettingsSheetHost.ets','SourceSettingsSheetHost',
    ['openSettings'],{appSourceRuntimeRegistry:registry,sourceHasAuthentication,loadSourceSettingsDescriptorsAsync:async()=>({ready:true,descriptors:[{id:'region'}]}),
      sourceSettingsDraft:()=>{},appSourceSettingsStore:{editorValues(){throw Error('read failed')}},AppStrings:{get:x=>x},
      komaToastOptions:options=>options, komaShowToast:(context,options)=>context.getPromptAction().showToast(options)})
  Object.assign(host,{mounted:true,active:true,epoch:0,sourceId:'A',onAvailabilityChanged:x=>visible.push(x),
    getUIContext:()=>({getPromptAction:()=>({showToast:x=>toast.push(x.message)})})})
  await host.openSettings()
  assert.deepEqual(visible,[true]);assert.deepEqual(toast,['source_pkg_reason_settings_read_failed'])
})


test('combined catalogs keep the winning version with its repository and retain cached rows on partial failure', async () => {
  const a='https://a.test/index.json', b='https://b.test/index.json'
  const original={...entry('shared'),version:'1',lang:'en',nsfw:false}
  const updated={...original,version:'2',pkg:'packages/shared.zip'}
  const newer=[updated,{...entry('only-b'),lang:'zh',nsfw:false}]
  const merged=mergeSourceIndexCatalog([{url:a,entries:[original]},{url:b,entries:newer}],(x,y)=>Number(x)-Number(y))
  assert.equal(merged.find(e=>e.id==='shared').repositoryUrl,b)
  assert.equal(original.repositoryUrl,undefined);assert.equal(updated.repositoryUrl,undefined)
  const compare=(x,y)=>Number(x)-Number(y)
  const withIcon=mergeSourceIndexCatalog([{url:a,entries:[{...original,icon:''}]},{url:b,entries:[original]}],compare)
  assert.equal(withIcon[0].repositoryUrl,b)
  const service={loadSavedUrl:async()=>a,loadSavedRepositories:async()=>[{url:a},{url:b}],
    loadCachedIndex:async url=>url===a?[original]:newer,loadIndexIcons:async()=>{},saveUrl:async()=>{},
    fetchIndex:async url=>url===a?{ok:true,entries:[original]}:{ok:false,reasonCode:'network_error'}}
  const cache=retainedCache(service);await cache.prepare({filesDir:'data'},'zh');await cache.check({filesDir:'data'})
  assert.equal(cache.indexEntries.find(e=>e.id==='only-b').repositoryUrl,b)
  service.loadSavedRepositories=async()=>[{url:a}]
  await cache.reloadSavedCatalog({filesDir:'data'})
  assert.deepEqual(Array.from(cache.indexEntries,e=>e.id),['shared'])
})

test('language aliases group together, explicit empty selections show none, and unknown ratings remain unknown', () => {
  const values=[{lang:'zh_CN',id:1},{lang:'en',id:2},{lang:'zh-Hans',id:3},{lang:'zh_TW',id:4}]
  const grouped=presentation.groupSourcesByLanguage(values,e=>e.lang)
  assert.deepEqual(Array.from(grouped,g=>[g.language,Array.from(g.items,e=>e.id)]),[['en',[2]],['zh-Hans',[1,3]],['zh-Hant',[4]]])
  assert.equal(presentation.sourceMatchesCatalogFilters('zh_CN',false,'safe',{languages:['zh-Hans'],rating:'safe'}),true)
  assert.equal(presentation.sourceMatchesCatalogFilters('en',false,'safe',{languages:[],rating:'all'}),false)
  assert.equal(presentation.sourceMatchesCatalogFilters('en',false,undefined,{rating:'safe'}),false)
  assert.equal(presentation.sourceMatchesCatalogFilters('en',true,undefined,{rating:'all'}),false)
  assert.equal(presentation.sourceMatchesCatalogFilters('en',false,'18+',{rating:'all'}),false)
  assert.equal(presentation.sourceMatchesCatalogFilters('en',true,undefined,{rating:'adult',showAdult:true}),true)
})

test('filter selections compose during slow writes, persist across cold reads and roll back failed storage', async () => {
  let saved='{}', finish, fail=false
  const store={get:async()=>saved,put:async(_key,value)=>{saved=value},flush:async()=>{
    if(fail){fail=false;throw Error('disk')}
    if(finish===undefined)await new Promise(resolve=>{finish=resolve})
  }}
  const catalogFilterRecords={
    readBackupValue:async()=>saved,
    restoreBackupValue:async(_ctx,value)=>{const previous=saved;try{await store.put('catalog.filters',value);await store.flush()}catch(error){saved=previous;throw error}},
  }
  const bindings={preferences:{getPreferences:async()=>store},catalogFilterRecords,...presentation,
    ...productionModule('model/BackupRestoreActivity.ets')}
  const {SourceCatalogFilterState}=productionModule('state/SourceCatalogFilterState.ets',bindings)
  const state=new SourceCatalogFilterState();await state.prepare({})
  const first=state.save({languages:['en'],rating:'all'})
  const second=state.save({languages:[...state.languages,'zh-Hant'],rating:'safe'})
  await new Promise(setImmediate);finish();await Promise.all([first,second])
  const cold=new SourceCatalogFilterState();await cold.prepare({})
  assert.deepEqual(Array.from(cold.languages),['en','zh-Hant']);assert.equal(cold.rating,'safe')
  fail=true;await assert.rejects(cold.save({languages:[],rating:'adult'}),/disk/)
  assert.deepEqual(Array.from(cold.languages),['en','zh-Hant']);assert.equal(cold.rating,'safe')
  assert.equal(JSON.parse(saved).rating,'safe')
})

test('language group disclosure persists independently of filters and search temporarily reveals matches', async () => {
  const saved = new Map()
  let fail = false
  const store = {
    get: async (key, fallback) => saved.get(key) ?? fallback,
    put: async (key, value) => { saved.set(key, value) },
    flush: async () => {
      if (fail) {
        fail = false
        throw Error('disk')
      }
    },
  }
  const bindings = {
    preferences: { getPreferences: async () => store },
    catalogFilterRecords: { readBackupValue: async () => '{"rating":"safe","languages":["en","ja"]}' },
    ...presentation, ...productionModule('model/BackupRestoreActivity.ets'),
  }
  const { SourceCatalogFilterState } = productionModule('state/SourceCatalogFilterState.ets', bindings)
  const state = new SourceCatalogFilterState()
  await state.prepare({})
  assert.equal(state.languageGroupExpanded('en', ''), true)
  const first = state.toggleLanguageGroup('en')
  const second = state.toggleLanguageGroup('ja')
  const available = state.toggleLanguageGroup('zh_TW', true)
  assert.equal(state.languageGroupExpanded('en', ''), false)
  assert.equal(state.languageGroupExpanded('en', 'test'), undefined)
  await Promise.all([first, second, available])

  const reopened = new SourceCatalogFilterState()
  await reopened.prepare({})
  assert.equal(reopened.languageGroupExpanded('ja', ''), false)
  assert.equal(reopened.languageGroupExpanded('en', ''), false)
  assert.equal(reopened.languageGroupExpanded('zh-Hant', '', true), false)
  assert.equal(reopened.languageGroupExpanded('zh-Hant', ''), true)
  assert.deepEqual(Array.from(reopened.languages), ['en', 'ja'])
  assert.equal(reopened.rating, 'safe')
  fail = true
  await assert.rejects(reopened.toggleLanguageGroup('en'), /disk/)
  assert.equal(reopened.languageGroupExpanded('en', ''), false)
  await reopened.toggleLanguageGroup('en')
  assert.equal(reopened.languageGroupExpanded('en', ''), true)
  assert.equal(reopened.languageGroupExpanded('ja', ''), false)
})

test('Browse hides the whole recent section without losing visits, filters or the first body row', async () => {
  const saved = new Map([['browse.recentSourceIds', '["a","b"]']])
  let flush = async () => {}
  const store = {
    get: async (key, fallback) => saved.get(key) ?? fallback, has: async key => saved.has(key),
    put: async (key, value) => saved.set(key, value), delete: async key => saved.delete(key),
    flush: () => flush(),
  }
  const { SourceCatalogFilterState } = productionModule('state/SourceCatalogFilterState.ets', {
    ...globals, preferences: { getPreferences: async () => store },
    catalogFilterRecords: { readBackupValue: async () => '{"languages":["en"],"rating":"safe"}' },
  })
  const open = async () => { const state = new SourceCatalogFilterState(); await state.prepare({}); return state }
  const page = subject('pages/BrowsePage.ets', 'BrowsePage',
    ['runtimeSourcesInOrder', 'appendShortcutRows', 'pairRows', 'pairRowKey', 'runtimeSourceSignature'], {
      ...globals, ...rowLayout, ThemeConstants: { SPACE_SM: 8, SPACE_XS: 4 },
      appSourceRuntimeRegistry: {}, sourceDisplayName: id => id,
      resolveSourceLocalizedName: name => name, compareSourceNames: (a, _, b) => a.localeCompare(b),
    })
  const state = await open()
  Object.assign(page, { rootSection: 'sources', catalogFilters: state, languageMotion: new ListDisclosureMotion(),
    languageState: { effectiveLocale: 'en' }, installedSources: ['a', 'b', 'c'].map(sourceId => ({
      sourceId, displayName: sourceId, enabled: true, language: 'en', contentRating: 'safe',
    })) })
  const recent = () => Array.from(page.recentRuntimeSources, source => source.sourceId)
  const body = () => Array.from(page.catalogRows.filter(row => !row.shortcut), row => row.key)
  const original = body()
  assert.deepEqual(recent(), ['a', 'b'])
  const hide = state.setShowRecentSources(false)
  assert.equal(page.catalogRows[0].leadingSpace, 0)
  assert.ok(page.catalogRows.every(row => !row.shortcut))
  assert.deepEqual(body(), original)
  await Promise.all([hide, state.recordSourceUse('c'), state.recordSourceUse('c'), state.toggleLanguageGroup('ja')])
  page.catalogFilters = await open()
  assert.deepEqual(recent(), [])
  assert.equal(page.catalogFilters.languageGroupExpanded('ja', ''), false)
  await page.catalogFilters.setShowRecentSources(true)
  assert.deepEqual(recent(), ['c', 'a'])
  page.chrome.search.query = 'a'
  assert.deepEqual(recent(), ['a'])
  page.chrome.search.query = ''

  // The first flush fails after another two taps. Neither a stale rollback nor
  // another field's write may replace the last tap or commit the failed value.
  let rejectFirst
  flush = () => new Promise((_, reject) => { rejectFirst = reject })
  const first = page.catalogFilters.setShowRecentSources(false)
  const second = page.catalogFilters.setShowRecentSources(true)
  const last = page.catalogFilters.setShowRecentSources(false)
  await new Promise(setImmediate)
  flush = async () => {}
  rejectFirst(Error('disk'))
  await assert.rejects(first, /disk/)
  assert.deepEqual(recent(), [])
  await Promise.all([second, last])
  flush = async () => { flush = async () => {}; throw Error('disk') }
  await assert.rejects(page.catalogFilters.setShowRecentSources(true), /disk/)
  assert.deepEqual(recent(), [])
  page.catalogFilters = await open()
  assert.deepEqual(recent(), [])
  assert.deepEqual(Array.from(page.catalogFilters.recentSourceIds), ['c', 'a'])

  // A restore invalidates the shared state. Reload must wait for a pending
  // Preferences put to settle, even if its cached value is already visible.
  flush = () => new Promise((_, reject) => { rejectFirst = reject })
  const pending = page.catalogFilters.setShowRecentSources(true)
  await new Promise(setImmediate)
  page.catalogFilters.invalidate()
  const reload = page.catalogFilters.prepare({})
  await new Promise(setImmediate)
  flush = async () => {}
  rejectFirst(Error('disk'))
  await assert.rejects(pending, /disk/)
  await reload
  assert.deepEqual(recent(), [])
})

test('shared source list style survives reload and its failed write leaves catalog filters intact', async () => {
  const rows = new Map([['rating', '"all"']])
  let failStyle = false
  const catalogFilterRecords = {
    readBackupValue: async () => JSON.stringify(Object.fromEntries(
      Array.from(rows, ([key, value]) => [key, JSON.parse(value)]))),
    updateEntries: async (_context, updates, deleted) => {
      if (failStyle && updates.has('listStyle')) throw Error('style write failed')
      for (const key of deleted) rows.delete(key)
      for (const [key, value] of updates) rows.set(key, value)
    },
  }
  const store = { get: async (_key, fallback) => fallback }
  const bindings = { preferences: { getPreferences: async () => store }, catalogFilterRecords, ...presentation,
    ...productionModule('model/BackupRestoreActivity.ets') }
  const { SourceCatalogFilterState } = productionModule('state/SourceCatalogFilterState.ets', bindings)
  const state = new SourceCatalogFilterState()
  assert.equal(state.listStyle, 'detailed')
  await state.prepare({})
  assert.equal(state.listStyle, 'detailed')
  await Promise.all([state.setListStyle('compact'), state.save({ languages: ['ja'], rating: 'safe' })])
  const reopened = new SourceCatalogFilterState()
  await reopened.prepare({})
  assert.equal(reopened.listStyle, 'compact')
  assert.equal(reopened.rating, 'safe')
  assert.deepEqual(Array.from(reopened.languages), ['ja'])
  failStyle = true
  await assert.rejects(reopened.setListStyle('detailed'), /style write failed/)
  assert.equal(reopened.listStyle, 'compact')
  assert.equal(rows.get('rating'), '"safe"')
  rows.set('listStyle', '"invalid"')
  reopened.invalidate()
  await reopened.prepare({})
  assert.equal(reopened.listStyle, 'detailed')
  await reopened.setShowAdult(true)
  await reopened.save({ languages: ['ja'], rating: 'adult' })
  assert.equal(reopened.filtersForCatalog(false).rating, 'all')
  assert.equal(reopened.filtersForCatalog(true).rating, 'adult')
  assert.equal(rows.get('rating'), '"adult"')
})

test('language defaults span both catalogues without turning a single switch into All', async () => {
  let locale = 'zh_Hant_HK'
  let saved = '{}'
  const { SourceCatalogFilterState } = productionModule('state/SourceCatalogFilterState.ets', {
    ...presentation, ...productionModule('model/BackupRestoreActivity.ets'), AppStrings: { effectiveLocale: () => locale },
    preferences: { getPreferences: async () => ({ get: async (_key, fallback) => fallback }) },
    catalogFilterRecords: { readBackupValue: async () => saved, restoreBackupValue: async (_ctx, value) => { saved = value } },
  })
  const open = async () => { const state = new SourceCatalogFilterState(); await state.prepare({}); return state }
  const codes = ['all', 'en', 'zh', 'zh_CN', 'zh-Hant', 'zh-HK', 'zh-Hans-SG', 'zhx', 'ja', 'ar', 'pt-BR']
  const visible = state => codes.filter(code => presentation.sourceMatchesCatalogFilters(code, false, 'safe', state.filters))
  const state = await open()
  assert.deepEqual(visible(state), codes.slice(0, 7))
  await state.setRating('safe')
  locale = 'pt-PT'
  assert.deepEqual(visible(await open()), ['all', 'en', 'pt-BR'])
  locale = 'zh_CN'
  // The installed page sees only two groups. A toggle there must not
  // hide unseen English offers or expose every language on the server.
  await state.setLanguage('zh', false)
  assert.deepEqual(visible(await open()), codes.slice(0, 7).filter(code => code !== 'zh'))
  await state.setLanguage('zh', true)
  assert.deepEqual(visible(await open()), codes.slice(0, 7))
  await state.setLanguage('ja', true)
  assert.equal((await open()).languageSelected('localsourcelang'), true)
  assert.deepEqual(visible(await open()), [...codes.slice(0, 7), 'ja'])
  await state.setAllLanguages(true)
  assert.equal((await open()).languageSelected('ko'), true)
  await state.setLanguage('zh-Hant', false)
  assert.deepEqual(visible(await open()), codes.filter(code => code !== 'zh-Hant'))
  saved = JSON.stringify({ languages: ['zh-Hant','en'], rating: 'all' })
  const pending = new SourceCatalogFilterState()
  const preparing = pending.prepare({})
  await pending.setLanguage('en', false)
  await preparing
  assert.deepEqual(visible(await open()), ['zh-Hant'])
})

// Regression from the device: model-driven All=false must not clear the selection.
test('language toggle echoes do not clear unrelated selections', async () => {
 // Exercise the original exact list even though an unconfigured profile now follows the locale.
 const available=['en','zh','zh-Hans','zh-Hant']
 let saved=JSON.stringify({languages:available});const store={get:async()=>saved,put:async(_k,v)=>{saved=v},flush:async()=>{}}
 const catalogFilterRecords={readBackupValue:async()=>saved,restoreBackupValue:async(_ctx,value)=>{saved=value}}
 const bindings={preferences:{getPreferences:async()=>store},catalogFilterRecords,...presentation,...productionModule('model/BackupRestoreActivity.ets')}
 const {SourceCatalogFilterState}=productionModule('state/SourceCatalogFilterState.ets',bindings)
 const state=new SourceCatalogFilterState();await state.prepare({})
 await state.setLanguage('en',false);await state.setAllLanguages(false)
 assert.deepEqual(Array.from(state.languages),available.slice(1))
 await state.setLanguage('zh-Hans',false);await state.setAllLanguages(false)
 assert.deepEqual(Array.from(state.languages),['zh','zh-Hant'])
 await state.setLanguage('en',true);await state.setAllLanguages(false)
 assert.deepEqual(Array.from(state.languages),['zh','zh-Hant','en'])
 await state.setLanguage('zh-Hans',true);await state.setAllLanguages(true)
 assert.equal(state.languages,undefined)
 await state.setAllLanguages(false);for(const code of available)await state.setLanguage(code,false)
 assert.deepEqual(Array.from(state.languages),[])
 const cold=new SourceCatalogFilterState();await cold.prepare({});assert.deepEqual(Array.from(cold.languages),[])
})

test('repository name changes publish through the cache revision without replacing catalog rows', async () => {
 const service={loadSavedUrl:async()=>'',loadSavedRepositories:async()=>[],loadCachedIndex:async()=>undefined}
 const cache=retainedCache(service);cache.sourceIndexUrl='https://repo.test/index.json'
 const rows=cache.indexEntries,revision=cache.revision
 cache.rememberSavedIndex(cache.sourceIndexUrl,[{url:cache.sourceIndexUrl,lastUsedAt:1,name:'Publisher'}])
 assert.ok(cache.revision>revision);assert.equal(cache.indexEntries,rows)
 const next=cache.revision
 cache.rememberSavedIndex(cache.sourceIndexUrl,[{url:cache.sourceIndexUrl,lastUsedAt:1,name:'Publisher',customName:'Mine'}])
 assert.ok(cache.revision>next);assert.equal(cache.indexEntries,rows)
 const unchanged=cache.revision
 cache.rememberSavedIndex(cache.sourceIndexUrl,cache.sourceIndexRepositories.slice())
 assert.equal(cache.revision,unchanged)
})
