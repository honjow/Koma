const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const policy = require('./backup_settings_policy.json')
const { createRdbPort } = require('./user_data_rdb_fixture.cjs')

const ts = require(process.env.KOMA_TYPESCRIPT_PATH ??
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const root = path.resolve(__dirname, '../entry/src/main/ets')
const read = name => fs.readFileSync(path.join(root, name), 'utf8')
const applicationSettingsModule = 'model/ApplicationSettingsBackup.ets'

// Declare only the platform boundary needed by the checker. Method symbols
// distinguish Preferences from Map and other stores with similarly named APIs.
const preferenceMethods = ['get', 'getSync', 'has', 'hasSync', 'put', 'putSync', 'delete', 'deleteSync']
const shim = path.join(root, '__backup_gate_preferences.d.ts')
const shimText = `
declare module '@kit.ArkData' {
  export namespace preferences {
    type ValueType = string | number | boolean | string[];
    interface Preferences {
      ${preferenceMethods.map(method => `${method}(key: string, value?: ValueType): unknown;`).join('\n')}
      getAll(): Promise<Record<string, ValueType>>;
      flush(): Promise<void>;
      clear(): Promise<void>;
    }
    function getPreferences(context: unknown, name: string | { name: string }): Promise<Preferences>;
    function getPreferencesSync(context: unknown, options: { name: string }): Preferences;
  }
}
declare module '@ohos.data.preferences' {
  import { preferences } from '@kit.ArkData';
  export default preferences;
}
`

const { inventory, checkStorage, runtimeFiles, openInventoryDatabase, checkColumns } = require('./backup_storage_inventory.cjs')

function preferenceInventory() {
  const options = { target: ts.ScriptTarget.ES2022, allowJs: true, allowNonTsExtensions: true, noEmit: true }
  const host = ts.createCompilerHost(options)
  const originalGet = host.getSourceFile.bind(host)
  host.getSourceFile = (name, ...args) => name === shim
    ? ts.createSourceFile(name, shimText, options.target, true) : originalGet(name, ...args)
  host.resolveModuleNames = (names, importer) => names.map(name => {
    if (!name.startsWith('.')) return undefined
    const file = path.resolve(path.dirname(importer), name + '.ets')
    return fs.existsSync(file) ? { resolvedFileName: file, extension: ts.Extension.Ts } : undefined
  })

  const program = ts.createProgram([shim, ...runtimeFiles()], options, host)
  const checker = program.getTypeChecker()
  const calls = []
  const argumentsByDeclaration = new Map()
  for (const source of program.getSourceFiles().filter(file => file.fileName.endsWith('.ets'))) {
    const visit = node => {
      if (ts.isCallExpression(node)) {
        const declaration = checker.getResolvedSignature(node)?.declaration
        if (declaration) {
          const site = { node, declaration, source }
          calls.push(site)
          if (!argumentsByDeclaration.has(declaration)) argumentsByDeclaration.set(declaration, [])
          argumentsByDeclaration.get(declaration).push(site)
        }
      }
      ts.forEachChild(node, visit)
    }
    visit(source)
  }

  function resolveKeys(node, stack = new Set(), bindings = new Map()) {
    if (!node || stack.has(node)) return { keys: [], unknown: true }
    if (ts.isStringLiteralLike(node)) return { keys: [node.text], unknown: false }
    if (ts.isNumericLiteral(node)) return { keys: [node.text], unknown: false }
    const next = new Set(stack).add(node)
    if (ts.isElementAccessExpression(node)) return resolveKeys(node.expression, next, bindings)
    if (ts.isArrayLiteralExpression(node)) {
      const results = node.elements.map(item => resolveKeys(item, next, bindings))
      return { keys: results.flatMap(result => result.keys), unknown: results.some(result => result.unknown) }
    }
    if (ts.isPropertyAccessExpression(node)) {
      const declaration = checker.getSymbolAtLocation(node.name)?.valueDeclaration
      if (declaration && ts.isPropertyDeclaration(declaration) && declaration.modifiers?.some(v => v.kind === ts.SyntaxKind.StaticKeyword) && declaration.initializer) return resolveKeys(declaration.initializer, next, bindings)
      if (declaration && ts.isEnumMember(declaration)) return resolveKeys(declaration.initializer, next, bindings)
    }
    if (ts.isTemplateExpression(node)) {
      let keys = [node.head.text]
      for (const span of node.templateSpans) {
        const value = resolveKeys(span.expression, next, bindings)
        if (value.unknown) return { keys: [], unknown: true }
        keys = keys.flatMap(prefix => value.keys.map(key => prefix + key + span.literal.text))
      }
      return { keys, unknown: false }
    }
    if (ts.isCallExpression(node) && ts.isPropertyAccessExpression(node.expression) && node.expression.name.text === 'map') {
      const [callback] = node.arguments
      if (callback && ts.isArrowFunction(callback) && callback.parameters.length === 1 && !ts.isBlock(callback.body)) {
        const parameter = checker.getSymbolAtLocation(callback.parameters[0].name)
        if (parameter) {
          // Keep finite, computed preference key lists subject to the normal inventory check.
          const input = resolveKeys(node.expression.expression, next, bindings)
          if (!input.unknown) return resolveKeys(callback.body, next, new Map(bindings).set(parameter, input))
        }
      }
    }
    if (!ts.isIdentifier(node)) return { keys: [], unknown: true }
    let symbol = checker.getSymbolAtLocation(node)
    if (symbol?.flags & ts.SymbolFlags.Alias) symbol = checker.getAliasedSymbol(symbol)
    if (bindings.has(symbol)) return bindings.get(symbol)
    const declaration = symbol?.valueDeclaration
    if (declaration && ts.isVariableDeclaration(declaration)) return resolveKeys(declaration.initializer, next, bindings)
    if (declaration && ts.isParameter(declaration)) {
      const owner = declaration.parent
      const index = owner.parameters.indexOf(declaration)
      const argumentsFound = (argumentsByDeclaration.get(owner) ?? [])
        .map(site => resolveKeys(site.node.arguments[index], next, bindings))
      return { keys: argumentsFound.flatMap(result => result.keys),
        unknown: argumentsFound.length === 0 || argumentsFound.some(result => result.unknown) }
    }
    return { keys: [], unknown: true }
  }

  const inventory = new Map()
  const dynamic = new Map()
  const stores = new Set()
  for (const { node, declaration, source } of calls) {
    if (declaration.getSourceFile().fileName !== shim) continue
    const method = declaration.name?.getText()
    const owner = path.relative(root, source.fileName).split(path.sep).join('/')
    if (method === 'getPreferences' || method === 'getPreferencesSync') {
      let name = node.arguments[1]
      if (name && ts.isObjectLiteralExpression(name)) name = name.properties.find(p => p.name?.getText(source) === 'name')?.initializer
      const declared = resolveKeys(name)
      for (const key of declared.keys) stores.add(owner + ':' + key)
      if (declared.unknown) stores.add(owner + ':dynamic:' + name?.getText(source))
      continue
    }
    if (!preferenceMethods.includes(method)) continue
    const result = resolveKeys(node.arguments[0])
    if (!inventory.has(owner)) inventory.set(owner, new Set())
    for (const key of result.keys) inventory.get(owner).add(key)
    if (!result.unknown) continue
    let enclosing = node.parent
    while (enclosing && !ts.isMethodDeclaration(enclosing) && !ts.isFunctionDeclaration(enclosing)) {
      enclosing = enclosing.parent
    }
    const description = `${enclosing?.name?.getText(source) ?? '<file>'}: ${node.arguments[0]?.getText(source)}`
    if (!dynamic.has(owner)) dynamic.set(owner, new Set())
    dynamic.get(owner).add(description)
  }
  assert.deepEqual([...stores].sort(), policy.preferenceStores, 'Register each Preferences owner and store')
  return { inventory, dynamic }
}

const compiled = new Map()
function evaluate(source, ports, resolve = name => ports[name] ?? {}) {
  if (!compiled.has(source)) compiled.set(source, ts.transpileModule(source, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS, experimentalDecorators: true },
  }).outputText)
  const code = compiled.get(source)
  const exports = {}
  new Function('require', 'exports', 'ObservedV2', 'Trace', code)(resolve, exports, () => {}, () => {})
  return exports
}

function checkInventory(portable) {
  const { inventory, dynamic } = preferenceInventory()
  const expected = new Map()
  const classify = (owner, keys, classification) => {
    if (!expected.has(owner)) expected.set(owner, new Map())
    for (const key of keys) {
      assert(!expected.get(owner).has(key), `${owner}: ${key} is classified twice`)
      expected.get(owner).set(key, classification)
    }
  }
  const coveredStores = new Set()
  for (const [owner, stores] of Object.entries(policy.applicationSettings)) {
    for (const store of stores) {
      assert(portable[store] && !coveredStores.has(store), `Invalid portable Preferences store: ${store}`)
      coveredStores.add(store)
      // Retired preferences may still round-trip through backups without an app settings owner.
      const legacy = policy.legacyApplicationSettings[store] ?? []
      for (const key of legacy) {
        assert(portable[store].includes(key), `Unknown legacy backup key: ${store} → ${key}`)
      }
      classify(owner, portable[store].filter(key => !legacy.includes(key) && !policy.rdbApplicationSettings[store]?.includes(key)), 'applicationSettings')
    }
  }
  for (const [store, keys] of Object.entries(policy.rdbApplicationSettings)) {
    assert.deepEqual(keys, coveredStores.has(store) ? portable[store].filter(k => keys.includes(k)) : portable[store])
    coveredStores.add(store)
  }
  assert.deepEqual([...coveredStores].sort(), Object.keys(portable).sort(), 'Classify the owner of every portable store')
  for (const classification of ['separateBackupFields', 'deviceOnly', 'credentials', 'pending', 'legacyMigrationInputs']) {
    for (const [owner, keys] of Object.entries(policy[classification])) classify(owner, keys, classification)
  }
  const problems = []
  for (const [owner, keys] of inventory) {
    for (const key of keys) {
      if (!expected.get(owner)?.has(key)) problems.push(`Unclassified Preferences key: ${owner} → ${key}`)
    }
  }
  for (const [owner, keys] of expected) {
    for (const key of keys.keys()) {
      if (!inventory.get(owner)?.has(key)) problems.push(`Stale classification: ${owner} → ${key}`)
    }
  }
  for (const [owner, sites] of dynamic) {
    for (const site of sites) {
      if (!policy.dynamic[owner]?.includes(site)) problems.push(`Unresolved Preferences key: ${owner} → ${site}`)
    }
  }
  for (const [owner, sites] of Object.entries(policy.dynamic)) {
    for (const site of sites) {
      if (!dynamic.get(owner)?.has(site)) problems.push(`Stale dynamic-key exception: ${owner} → ${site}`)
    }
  }
  assert.equal(problems.length, 0, problems.join('\n'))
  return [...inventory.values()].reduce((total, keys) => total + keys.size, 0)
}

function settingsFixture(stores = new Map()) {
  let download = { foregroundConcurrencyLimit: 10, wifiOnly: false, pause: true }
  let restoring = false
  let mutations = 0
  const rdb = createRdbPort()
  const ports = {
    '@kit.CoreFileKit': { fileIo: fs },
    '@kit.ArkData': { relationalStore: rdb.relationalStore, preferences: { getPreferences: async (_context, name) => {
      if (!stores.has(name)) stores.set(name, {})
      const values = stores.get(name)
      return {
        getAll: async () => values,
        clear: async () => { for (const key of Object.keys(values)) delete values[key] },
        has: async key => Object.hasOwn(values, key),
        hasSync: key => Object.hasOwn(values, key),
        get: async (key, fallback) => values[key] ?? fallback,
        getSync: (key, fallback) => values[key] ?? fallback,
        put: async (key, value) => { mutations += 1; values[key] = value },
        delete: async key => { mutations += 1; delete values[key] },
        flush: async () => {},
      }
    } } },
    './BackupRestoreActivity': { BackupRestoreActivity: { isRestoring: () => restoring } },
    './KomaContentStorage': {
      komaContentStorageUri: () => 'file://docs/storage/Users/currentUser/Download/com.honjow.koma',
      ensureKomaContentStorageBase: async () => '/test-download/com.honjow.koma',
      komaContentStorageBase: () => '/test-download/com.honjow.koma',
      komaRuntimeStorageKey: context => context.filesDir,
    },
    './OfflineDownloadQueueStore': { OfflineDownloadQueueStore: class {
      loadPreferences() { return { ...download } }
      migratePublicQueue() {}
      savePreferencesForBackupRestore(value) { mutations += 1; download = value }
    } },
  }
  const packageMetadata = evaluate(read('sourceRuntime/SourcePackageMetadata.ets'), {
    '@kit.ArkTS': { url: { URL: { parseURL: value => new URL(value) } } },
  })
  ports['../sourceRuntime/SourceIndexMetadata'] = evaluate(read('sourceRuntime/SourceIndexMetadata.ets'), {
    './SourcePackageMetadata': packageMetadata,
    './SourceLocalizedNames': evaluate(read('sourceRuntime/SourceLocalizedNames.ets'), {}),
  })
  ports['./LocalDataRows'] = evaluate(read('model/LocalDataRows.ets'), ports)
  ports['./ReaderDisplaySettings'] = evaluate(read('model/ReaderDisplaySettings.ets'), ports)
  ports['../deviceSync/DeviceSyncFacts'] = evaluate(read('deviceSync/DeviceSyncFacts.ets'), ports)
  ports['../deviceSync/DeviceSyncData'] = evaluate(read('deviceSync/DeviceSyncData.ets'), {
    './DeviceSyncFacts': ports['../deviceSync/DeviceSyncFacts'],
  })
  // Follow the database's model imports. Substituting {} for a table definition
  // lets SQLite create a bogus "undefined" column before its first index fails.
  function loadSchema(name) {
    if (ports[name]) return ports[name]
    if (!name.startsWith('./')) throw new Error('Missing database dependency: ' + name)
    const module = evaluate(read('model/' + name.slice(2) + '.ets'), ports, loadSchema)
    ports[name] = module
    return module
  }
  const database = loadSchema('./UserDataDatabase')
  loadSchema('./PageBookmarkRows')
  const keyed = evaluate(read('model/UserKeyedRecords.ets'), ports)
  ports['../model/UserDataDatabase'] = ports['./UserDataDatabase'] = database
  ports['../model/UserKeyedRecords'] = ports['./UserKeyedRecords'] = keyed
  ports['./LibraryUpdateReportRows'] = evaluate(read('model/LibraryUpdateReportRows.ets'), ports)
  ports['./PreferenceColumnRows'] = evaluate(read('model/PreferenceColumnRows.ets'), ports)
  ports['../sourceRuntime/SourceSubscriptionStorage'] = evaluate(read('sourceRuntime/SourceSubscriptionStorage.ets'), {
    ...ports, './SourceIndexMetadata': ports['../sourceRuntime/SourceIndexMetadata'],
  })
  ports['./MigratedPreferenceRecords'] = evaluate(read('model/MigratedPreferenceRecords.ets'), ports)
  ports['./LibraryGridPreferences'] = evaluate(read('model/LibraryGridPreferences.ets'), ports)
  ports['./DownloadFormatPreferences'] = evaluate(read('model/DownloadFormatPreferences.ets'), ports)
  ports['./WindowChromePolicy'] = evaluate(read('model/WindowChromePolicy.ets'), ports)
  ports['./BottomBarDisplayMode'] = evaluate(read('model/BottomBarDisplayMode.ets'), ports)
  ports['./AppearancePreferenceValues'] = ports['../model/AppearancePreferenceValues'] =
    evaluate(read('model/AppearancePreferenceValues.ets'), ports)
  ports['./MangaDetailReadPosition'] = evaluate(read('model/MangaDetailReadPosition.ets'), ports)
  ports['../state/AppearanceState'] = evaluate(read('state/AppearanceState.ets'), ports)
  ports['./AppearancePreferencesStore'] = evaluate(read('model/AppearancePreferencesStore.ets'), ports)
  ports['./SearchMatchMode'] = evaluate(read('model/SearchMatchMode.ets'), ports)
  ports['./SourceBrowsePreferenceValues'] = evaluate(read('model/SourceBrowsePreferenceValues.ets'), ports)
  ports['./SourceBrowsePreferencesStore'] = evaluate(read('model/SourceBrowsePreferencesStore.ets'), ports)
  const schema = evaluate(read('model/ApplicationSettingsBackupSchema.ets'), ports)
  ports['./ApplicationSettingsBackupSchema'] = schema
  const backup = { ...schema, ...evaluate(read(applicationSettingsModule), ports) }
  return { stores, rdb, ports, backup, get mutations() { return mutations },
    get download() { return download }, set download(value) { download = value },
    set restoring(value) { restoring = value } }
}

function seedSettings({ stores, backup }) {
  const valuesForStore = {}
  const structuredValues = {
    'chapterList.overrides.v1': '{"work":{"sortBasis":"name"}}',
    'reader.seriesModeOverrides.v1': '{"work":{"pageMode":"double_page","readingDirection":"right_to_left"}}',
    'reader.layoutPresets.v1': JSON.stringify({ 'layout-demo': {
      name: '右开', sortOrder: 0, createdAt: 100, updatedAt: 120, pageMode: 'double_page',
      readingDirection: 'right_to_left', spreadLayoutMode: 'split', wideImageMode: 'split_wide_pages',
      imageScaleType: 4, zoomStart: 3, pageGapMode: 'none', continuousPageGapMode: 'wide',
      webtoonWidth: 80, trimPageMarginsEnabled: true, cropStrength: 'strong',
    } }),
    'reader.favoriteSettings.v1': '{"reader_screen_orientation_title":true}',
    'reader.bookOverrides.v1': '{"work":{"imageLongPressMenuEnabled":false,"superResolutionEnabled":false,"red":91}}',
    // Per-work crop settings now outlive the reader session and round-trip with other reader settings.
    'reader.manualCrop.v1': JSON.stringify({ work: JSON.stringify([{ id: 'chapter-a', pages: [{ id: 'page-a',
      rule: { bounds: { left: 0.1, top: 0, right: 0, bottom: 0 }, pageRatio: 0.7 } }] }]) }),
    'backup.content.parts': 'shelf,ai,chapterOrders,footprints,futurePart',
    'browse.showRecentSources': true,
    'catalog.collapsedLanguages': '["ja","ko"]',
    'coverEnhancement.lastModel': 'realesrgan-x4',
    'migration.suwayomi': '{"suwayomi-1":{"sources":["2","3"],"options":{"deepSearch":true}}}',
    'hide_vip_badges': true,
    'catalog.filters': '{"rating":"all","pinnedSourceIds":["source-a","source-b"]}',
    'appearance.autoHideBottomBar': false,
    'appearance.bottomBarDisplayMode': 'adaptive',
    'appearance.detailReadOpacity': 70,
    'appearance.detailReadStyle': 'themed',
    'appearance.detailReadPosition': 'smartGrip',
    'navigation.backGuardEnabled': false,
    'appearance.detailTransitionMode': 'coverExpand',
    'appearance.animationSpeed': 'elegant',
    'appearance.detailEntryMode': 'smooth',
    'download.notifications.enabled': true,
    'download.saveAsCbz': false,
    'download.pageConcurrency': 15,
    'download.notifications.sound': 'vibrate',
    'library.gridColumnWidth': 146,
    'library.gridSpacing': 'comfortable',
    'library.layoutMotion': 'synchronized',
    // This field is a mode, not the numeric fallback from the fixture's
    // alternating primitive values. Exercise the non-default detail route.
    'library.randomReadingMode': 'detail',
    'library.independentPrivateShelf': true,
    'migration.selectedSources': JSON.stringify(['source-b', 'source-a']),
    'migration.matchOptions': JSON.stringify({ deepSearch: true, prioritizeChapters: false }),
    'source_index.repositories.v1': JSON.stringify([
      { url: 'https://disabled.example.test', lastUsedAt: 17, disabled: true, customName: 'Disabled' },
      { url: 'https://sources.example.test/index.json', lastUsedAt: 0 },
    ]),
    'source_index.url': 'https://sources.example.test/index.json',
    'sourceBrowse.hideInLibrary': true,
    'sourceBrowse.autoHealthEnabled': false,
    'sourceBrowse.autoHealthIntervalMinutes': 30,
    'continuation.enabled': false,
    'continuation.autoInstallMissingSource': true,
    'search.source.filter': 'wasm', 'search.results.only': 'true', 'search.match.mode': 'exact',
  }
  for (const [store, keys] of Object.entries(backup.PORTABLE_FIELDS)) {
    const values = Object.fromEntries(keys.map((key, index) => [key, structuredValues[key] ?? [false, 7, 'fixture'][index % 3]]))
    if (keys.includes('')) {
      const flat = store === 'koma_manga_synopsis_v1' ? { work: true } : { source: 'latest', other: '' }
      valuesForStore[store] = { '': JSON.stringify(flat) }
      stores.set(store, flat)
      continue
    }
    valuesForStore[store] = values
    stores.set(store, { ...values, 'test.credential': 'secret', 'test.deviceOnly': 'device' })
  }
  // Real device-scoped keys sharing a portable store must not leak either.
  Object.assign(stores.get('koma_backup_automatic_v1'), {
    'backup.automatic.directoryUri': 'file://test', 'backup.automatic.directoryOwnedModes': 3,
    'backup.automatic.lastRunAt': 123,
  })
  stores.get('koma_source_browse_preferences_v1')['sourceBrowse.rootSection'] = 'sources'
  Object.assign(stores.get('koma_source_catalog_filters_v1'), {
    'browse.showRecentSources': true, 'browse.recentSourceIds': '["source-a"]',
  })
  stores.get('koma_appearance_preferences_v1')['appearance.materialLevel'] = 'off'
  return { valuesForStore, structuredValues }
}

async function verifyRoundTrip() {
  const fixture = settingsFixture()
  const { ports, stores, rdb, backup } = fixture
  const coverage = checkColumns(await openInventoryDatabase(fixture, { filesDir: '/inventory' }), policy)
  console.log('Backup RDB columns passed:', coverage)
  const count = checkInventory(backup.PORTABLE_FIELDS)
  const { valuesForStore, structuredValues } = seedSettings(fixture)
  const exported = JSON.parse(JSON.stringify(await backup.exportApplicationSettings({ filesDir: "/source" })))
  const destination = { filesDir: "/destination" }
  assert.deepEqual(Object.fromEntries(exported.preferences.map(group => [group.name, group.values])), valuesForStore)
  assert.deepEqual(exported.downloadPreferences, { foregroundConcurrencyLimit: 10, wifiOnly: false })
  assert.equal(fixture.mutations, 0, 'Export must not change local settings')
  for (const store of Object.keys(valuesForStore)) stores.set(store, { 'test.deviceOnly': 'destination' })
  stores.get('koma_source_browse_preferences_v1')['sourceBrowse.rootSection'] = 'libraries'
  const localShortcuts = { 'browse.recentSourceIds': '["source-b"]' }
  Object.assign(stores.get('koma_source_catalog_filters_v1'), localShortcuts)
  stores.get('koma_appearance_preferences_v1')['appearance.materialLevel'] = 'light'
  fixture.download = { foregroundConcurrencyLimit: 9, wifiOnly: true, pause: false }
  await assert.rejects(backup.importApplicationSettings(destination, exported), /backup_restore_not_active/)
  assert.equal(fixture.mutations, 0)
  fixture.restoring = true
  for (const invalid of [
    { ...exported, schemaVersion: 999 },
    { ...exported, preferences: [...exported.preferences, exported.preferences[0]] },
    { ...exported, preferences: [{ name: 'koma_backup_automatic_v1', values: { 'backup.automatic.directoryUri': 'file://test' } }] },
    { ...exported, preferences: [{ name: 'koma_appearance_preferences_v1', values: { 'appearance.materialLevel': 'off' } }] },
    { ...exported, preferences: [{ name: 'koma_app_preferences_v1', values: { 'app.language': [] } }] },
    { ...exported, preferences: [{ name: 'koma_source_browse_preferences_v1',
      values: { 'sourceBrowse.autoHealthEnabled': 'false' } }] },
    { ...exported, preferences: [{ name: 'koma_source_browse_preferences_v1',
      values: { 'sourceBrowse.autoHealthIntervalMinutes': 45 } }] },
  ]) {
    await assert.rejects(backup.importApplicationSettings(destination, invalid), /backup_application_settings_invalid/)
    assert.equal(fixture.mutations, 0, 'Invalid documents must fail before the first write')
  }
  await backup.importApplicationSettings(destination, exported)
  const restored = await backup.exportApplicationSettings(destination)
  assert.deepEqual(Object.fromEntries(restored.preferences.map(group => [group.name, group.values])), valuesForStore)
  for (const [store, values] of Object.entries(valuesForStore)) {
    const preferenceFields = Object.fromEntries(Object.entries(values)
      .filter(([key]) => !policy.rdbApplicationSettings[store]?.includes(key)))
    const expected = { ...preferenceFields, 'test.deviceOnly': 'destination' }
    if (store === 'koma_source_browse_preferences_v1') expected['sourceBrowse.rootSection'] = 'libraries'
    if (store === 'koma_source_catalog_filters_v1') Object.assign(expected, localShortcuts)
    if (store === 'koma_appearance_preferences_v1') expected['appearance.materialLevel'] = 'light'
    assert.deepEqual(stores.get(store), expected)
  }
  assert.deepEqual(fixture.download, { foregroundConcurrencyLimit: 10, wifiOnly: false, pause: false })
  const before = fixture.mutations
  await backup.importApplicationSettings(destination, undefined)
  await backup.importApplicationSettings(destination, { schemaVersion: 1, preferences: [] })
  assert.equal(fixture.mutations, before, 'Legacy backups without the settings group preserve destination settings')
  await backup.importApplicationSettings(destination, { schemaVersion: 2, preferences: [
    { name: 'koma_reader_preferences_v1', values: {}, clearedKeys: [] },
  ] })
  const readerGroup = (await backup.exportApplicationSettings(destination)).preferences
    .find(group => group.name === 'koma_reader_preferences_v1')
  assert.deepEqual(JSON.parse(readerGroup.values['reader.layoutPresets.v1']),
    JSON.parse(structuredValues['reader.layoutPresets.v1']), 'Older backups preserve named layouts')
  assert.equal(readerGroup.values['reader.manualCrop.v1'], structuredValues['reader.manualCrop.v1'],
    'Backups made before custom crop preserve the destination work crops')
  await backup.importApplicationSettings(destination, { schemaVersion: 1,
    preferences: [{ name: 'koma_source_browse_preferences_v1', values: { 'sourceBrowse.hideInLibrary': false } }] })
  const sourceBrowseStore = stores.get('koma_source_browse_preferences_v1')
  assert.equal(sourceBrowseStore['sourceBrowse.hideInLibrary'], false)
  assert.equal(sourceBrowseStore['sourceBrowse.autoHealthEnabled'], false)
  assert.equal(sourceBrowseStore['sourceBrowse.autoHealthIntervalMinutes'], 30)
  const languageStore = stores.get('koma_app_preferences_v1')
  const languageBefore = languageStore['app.language']
  await backup.importApplicationSettings(destination, { schemaVersion: 1,
    preferences: [{ name: 'koma_app_preferences_v1', values: {} }] })
  assert.equal(languageStore['app.language'], languageBefore,
    'A legacy group with an omitted field must not delete the destination setting')
  delete languageStore['app.language']
  const unset = await backup.exportApplicationSettings(destination)
  assert.deepEqual(unset.preferences.find(group => group.name === 'koma_app_preferences_v1').clearedKeys, ['app.language'])
  languageStore['app.language'] = 'zh-CN'
  await backup.importApplicationSettings(destination, unset)
  assert.equal(Object.hasOwn(languageStore, 'app.language'), false,
    'An explicit v2 cleared key restores an intentionally unset preference')
  for (const clearedKeys of [['app.language', 'app.language'], ['test.credential']]) {
    const countBefore = fixture.mutations
    await assert.rejects(backup.importApplicationSettings(destination, { schemaVersion: 2,
      preferences: [{ name: 'koma_app_preferences_v1', values: {}, clearedKeys }] }), /backup_application_settings_invalid/)
    assert.equal(fixture.mutations, countBefore, 'Invalid clear lists must fail before writes')
  }
  languageStore['app.language'] = languageBefore
  const sourceStore = stores.get('koma_source_package_manager_v1')
  const legacyOnly = { filesDir: '/legacy-url-only' }
  sourceStore['source_index.url'] = structuredValues['source_index.url']
  const legacyExport = await backup.exportApplicationSettings(legacyOnly)
  const legacySources = legacyExport.preferences.find(group => group.name === 'koma_source_package_manager_v1')
  assert.deepEqual(JSON.parse(legacySources.values['source_index.repositories.v1']),
    [{ url: structuredValues['source_index.url'], lastUsedAt: 0 }])
  assert(!Object.hasOwn(sourceStore, 'source_index.repositories.v1'), 'A legacy-only subscription keeps its old snapshot intact')
  sourceStore['source_index.url'] = 'https://destination-only.example.test/'
  await backup.importApplicationSettings(legacyOnly, exported)
  const effectiveSources = (await backup.exportApplicationSettings(legacyOnly)).preferences.find(group => group.name === 'koma_source_package_manager_v1')
  assert.deepEqual(effectiveSources.values, valuesForStore['koma_source_package_manager_v1'],
    'The destination legacy pointer must not revive an extra subscription')
  const sourceGroup = exported.preferences.find(group => group.name === 'koma_source_package_manager_v1')
  for (const invalid of [
    { name: sourceGroup.name, values: { 'source_index.repositories.v1': '[]' }, clearedKeys: [] },
    { name: sourceGroup.name, values: { 'source_index.repositories.v1': '[]', 'source_index.url': 'https://extra.example.test/' }, clearedKeys: [] },
    { name: 'koma_manga_migration_v1', values: { 'migration.selectedSources': '[1]' }, clearedKeys: [] },
    { name: 'koma_library_filter_preferences', values: { 'library.randomReadingMode': 7 }, clearedKeys: [] },
    { name: 'koma_search_history_v1', values: { 'search.results.only': true }, clearedKeys: [] },
    { name: 'koma_search_history_v1', values: { 'search.match.mode': 'unknown' }, clearedKeys: [] },
    { name: 'koma_download_notifications_v1', values: { 'download.notifications.sound': 'unknown' }, clearedKeys: [] },
    { name: 'koma_download_format_v1', values: { 'download.saveAsCbz': 'false' }, clearedKeys: [] },
    { name: 'koma_download_format_v1', values: { 'download.pageConcurrency': 16 }, clearedKeys: [] },
    { name: 'koma_reader_preferences_v1', values: { 'reader.layoutPresets.v1': '{"layout-bad":{"brightness":1}}' }, clearedKeys: [] },
    { name: 'koma_reader_preferences_v1', values: { 'reader.manualCrop.v1': '{"work":{}}' }, clearedKeys: [] },
    { name: 'koma_appearance_preferences_v1', values: { 'appearance.detailTransitionMode': 'unknown' }, clearedKeys: [] },
    { name: 'koma_appearance_preferences_v1', values: { 'appearance.detailReadOpacity': 75 }, clearedKeys: [] },
    { name: 'koma_appearance_preferences_v1', values: { 'appearance.detailReadStyle': 'unknown' }, clearedKeys: [] },
    { name: 'koma_appearance_preferences_v1', values: { 'appearance.animationSpeed': 'unknown' }, clearedKeys: [] },
    { name: 'koma_appearance_preferences_v1', values: { 'appearance.detailEntryMode': 'unknown' }, clearedKeys: [] },
  ]) {
    const countBefore = fixture.mutations
    await assert.rejects(backup.importApplicationSettings(destination, { schemaVersion: 2, preferences: [invalid] }), /backup_application_settings_invalid/)
    assert.equal(fixture.mutations, countBefore, 'Malformed portable choices fail before the first live write')
  }
  await backup.importApplicationSettings(destination, { schemaVersion: 2, preferences: [{ name: sourceGroup.name,
    values: {}, clearedKeys: ['source_index.repositories.v1', 'source_index.url'] }] })
  assert.deepEqual((await backup.exportApplicationSettings(destination)).preferences.find(group =>
    group.name === sourceGroup.name).values, {})
  assert.equal(sourceStore['source_index.url'], 'https://destination-only.example.test/')
  await verifyFootprints(ports)
  await verifyCheckpoint(ports, backup, stores)
  await verifyBackupDocument(ports, backup, stores, value => { fixture.restoring = value })
  rdb.close()
  console.log(`Backup settings gate passed (${count} Preferences owner/key pairs; application settings export/restore verified).`)
  for (const [owner, keys] of Object.entries(policy.pending)) {
    console.log(`Existing backup gap: ${owner} → ${keys.join(', ')}`)
  }
}

async function verifyFootprints(ports) {
  const context = { filesDir: '/footprints' }
  const store = await ports['./UserDataDatabase'].openUserDataDatabase(context)
  const api = evaluate(read('model/BusinessBackupExport.ets'), ports)
  const event = mangaId => ({ id: require('node:crypto').randomUUID(), visitId: require('node:crypto').randomUUID(),
    origin: require('node:crypto').randomUUID(), form: 'phone', sourceId: 'fixture', mangaId,
    comicId: 'fixture:' + mangaId, title: mangaId, sourceName: 'Fixture', coverUri: '', chapter: '1',
    startedAt: 100, endedAt: 105 })
  const source = [event('visible'), event('hidden')]
  store.executeSync("INSERT INTO shelf_categories (category_id,is_private) VALUES ('private',1)")
  const live = ports['./LocalDataRows'].collectLocalRows(store.querySqlSync(
    "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'"), r=>r.getString(0))
  const registered = new Set([...policy.backedUpTables,...policy.syncRuntimeTables,...policy.cacheTables])
  assert.deepEqual(live.filter(name => !registered.has(name)), [], 'Unclassified migrated SQLite tables')
  store.executeSync("INSERT INTO shelf_works (comic_id) VALUES ('fixture:hidden')")
  store.executeSync("INSERT INTO shelf_memberships VALUES ('fixture:hidden','private',0,0)")
  await api.restoreFootprints(context, source)
  const ids = name => ports['./LocalDataRows'].collectLocalRows(store.querySqlSync('SELECT event_id FROM '+name), r=>r.getString(0))
  assert.deepEqual(ids('work_footprints'),[source[0].id])
  assert.deepEqual(ids('work_footprints_local'),[source[1].id])
  const snapshot = await store.createTransaction()
  const exported = api.exportFootprints(snapshot)
  await snapshot.rollback()
  assert.equal(exported.length,2)
  assert.equal(exported.find(row => row.id === source[1].id).localOnly, true)
  const hiddenFlags = () => ports['./LocalDataRows'].collectLocalRows(
    store.querySqlSync('SELECT shareable FROM work_footprints_local'), r=>r.getLong(0))
  assert.equal(exported.find(row => row.id === source[1].id).shareableAfterPrivacy, true)
  await api.restoreFootprints(context,exported)
  assert.deepEqual(hiddenFlags(), [1])
  store.executeSync('DELETE FROM shelf_memberships')
  await api.restoreFootprints(context, [])
  await api.restoreFootprints(context, exported)
  assert.deepEqual(ids('work_footprints_local'),[source[1].id])
  assert.deepEqual(hiddenFlags(), [0])
  await assert.rejects(api.restoreFootprints(context, [source[0],source[0]]), /backup_content_invalid/)
  assert.deepEqual(ids('work_footprints'),[source[0].id])
}

async function verifyCheckpoint(ports, applicationSettings, stores) {
  const directory = fs.mkdtempSync(path.join(require('node:os').tmpdir(), 'koma-backup-checkpoint-'))
  const checkpointPath = path.join(directory, 'backup-restore-checkpoint.v1.json')
  const context = { filesDir: directory }
  class FilesAdapter {
    constructor(root, relative) { this.path = path.join(root, relative) }
    load() { return fs.existsSync(this.path) ? fs.readFileSync(this.path, 'utf8') : undefined }
    save(value) { fs.mkdirSync(path.dirname(this.path), { recursive: true }); fs.writeFileSync(this.path, value) }
  }
  const activity = evaluate(read('model/BackupRestoreActivity.ets'), {})
  let failMarkerCleanup = false
  const files = { access: async file => fs.existsSync(file), rmdir: file => fs.promises.rm(file, { recursive: true }) }
  const assets = evaluate(read('model/BackupRestoreAttachments.ets'), { '@kit.CoreFileKit': { fileIo: files } })
  const checkpoint = evaluate(read('model/BackupRestoreCheckpoint.ets'), {
    ...ports,
    '@kit.CoreFileKit': { fileIo: {
      accessSync: fs.existsSync, OpenMode: { READ_WRITE: 'r+' },
      openSync: (file, mode) => ({ fd: fs.openSync(file, mode) }), closeSync: file => fs.closeSync(file.fd),
      statSync: value => typeof value === 'number' ? fs.fstatSync(value) : fs.statSync(value),
      copyFile: fs.promises.copyFile, fsync: async fd => fs.fsyncSync(fd), renameSync: fs.renameSync,
      rmdirSync: folder => fs.rmSync(folder, { recursive: true }),
      mkdirSync: folder => fs.mkdirSync(folder, { recursive: true }), unlinkSync: file => {
        if (failMarkerCleanup && file === checkpointPath) throw Error('marker_cleanup_interrupted')
        fs.unlinkSync(file)
      },
    } },
    './BackupRestoreAttachments': assets,
    '../diagnostics/DiagnosticLogger': { DiagnosticLogger: { exception: (_category, _event, error) => { throw error } } },
    './BackupRestoreActivity': activity,
    './ApplicationSettingsBackup': applicationSettings,
    './OfflineDownloadQueueStore': { PUBLIC_CONTENT_QUEUE_PRIVATE_PATH: 'download-queue/queue.v1.json',
      usesOfflineQueueDatabase: () => false },
    '../sourceRuntime/SourcePreferencePersistence': { SOURCE_SETTINGS_PATH: 'source-runtime/source-settings.json',
      SOURCE_FILTERS_PATH: 'source-runtime/source-filter-preferences.json' },
    '../sourceRuntime/SourceRegistryDatabase': { SOURCE_REGISTRY_PATH: 'source-runtime/source-runtime-registry.json' },
    '../sourceRuntime/SourceConfigurationDatabases': { usesSourceConfigurationDatabase: () => false },
    './ImageRuleDatabase': { IMAGE_RULE_LEGACY_PATH: 'image-rules.v1.json', usesImageRuleDatabase: () => false },
    './LibraryPersistence': { AppFilesLibraryStorePersistenceAdapter: FilesAdapter },
  }).BackupRestoreCheckpoint
  // Add the platform clear operation used by the real checkpoint rollback.
  const getPreferences = ports['@kit.ArkData'].preferences.getPreferences
  const original = new Map([...stores].map(([name, values]) => [name, { ...values }]))
  ports['@kit.ArkData'].preferences.getPreferences = async (ctx, name) => {
    const store = await getPreferences(ctx, name)
    if (name === 'koma_search_history_v1') {
      const put = store.put
      store.put = async (key, value) => {
        if (failOnce && key === 'search.source.filter') { failOnce = false; throw new Error('fixture_disk_write_failed') }
        return put(key, value)
      }
    }
    store.clear = async () => { for (const key of Object.keys(stores.get(name))) delete stores.get(name)[key] }
    return store
  }
  let failOnce = false
  try {
    const privateQueue = path.join(directory, 'download-queue/queue.v1.json')
    fs.mkdirSync(path.dirname(privateQueue), { recursive: true })
    fs.writeFileSync(privateQueue, 'original queue')
    activity.BackupRestoreActivity.beginRestore()
    const filesToRecover = ['reader-chapter-orders.v1.json','text-ai-settings.v1.json','chapter-order-settings.v1.json']
    for (const file of filesToRecover) fs.writeFileSync(path.join(directory,file),'before')
    const privateKeys = [['koma_tracker_preferences_v1','tracker.accounts'],['koma_remote_servers_v1','komga.credential']]
    for (const [name,key] of privateKeys) { await getPreferences(context,name); stores.get(name)[key] = 'must-not-be-in-checkpoint' }
    const pending = await checkpoint.prepare(context)
    assert.doesNotMatch(fs.readFileSync(checkpointPath,'utf8'), /must-not-be-in-checkpoint/)
    for (const file of filesToRecover) fs.writeFileSync(path.join(directory,file),'after')
    fs.writeFileSync(privateQueue, 'restored queue')
    const subscriptions = ports['../sourceRuntime/SourceSubscriptionStorage']
    const beforeSubscriptions = await subscriptions.loadSourceSubscriptionPreferences(context)
    await subscriptions.saveSourceSubscriptionPreferences(context, {
      url: 'https://fixture.example/', repositories: [{ url: 'https://fixture.example/', lastUsedAt: 1 }],
    }, true, true)
    failOnce = true
    await assert.rejects(applicationSettings.importApplicationSettings(context, { schemaVersion: 2, preferences: [
      { name: 'koma_manga_migration_v1', values: { 'migration.selectedSources': '["changed"]' }, clearedKeys: ['migration.matchOptions'] },
      { name: 'koma_search_history_v1', values: { 'search.source.filter': 'local' }, clearedKeys: ['search.results.only'] },
    ] }), /fixture_disk_write_failed/)
    // Migration was already changed when the search write failed. Execute the
    // production checkpoint rollback and compare original values and presence.
    await pending.rollback()
    for (const file of filesToRecover) assert.equal(fs.readFileSync(path.join(directory,file),'utf8'),'before')
    for (const [name,key] of privateKeys) {
      assert.equal(stores.get(name)[key], 'must-not-be-in-checkpoint')
      delete stores.get(name)[key]
    }
    pending.completeRollback()
    activity.BackupRestoreActivity.finishRestore()
    assert.equal(fs.readFileSync(privateQueue, 'utf8'), 'original queue')
    assert.deepEqual(await subscriptions.loadSourceSubscriptionPreferences(context), beforeSubscriptions)
    for (const [name, values] of original) assert.deepEqual(stores.get(name), values)
    assert(!fs.existsSync(checkpointPath))

    // Real native image and copied-file layouts from the last two releases.
    for (const version of [7,8]) {
      await checkpoint.prepare(context)
      const legacy = JSON.parse(fs.readFileSync(checkpointPath,'utf8'))
      legacy.schemaVersion = version
      legacy.files = legacy.files.filter(file => !filesToRecover.includes(file.path))
      legacy.preferences = legacy.preferences.filter(row => !['koma_cover_enhancement_preferences_v1',
        'koma_membership_preferences','koma_manga_synopsis_v1','koma_source_browse_destination_v1'].includes(row.name))
      if (version === 7) delete legacy.databaseBytes
      fs.writeFileSync(checkpointPath,JSON.stringify(legacy))
      await checkpoint.recoverBeforeStartup(context)
      assert(!fs.existsSync(checkpointPath))
    }
    const libraryFile = path.join(directory, 'library-store.v1.json')
    const oldLibrary = JSON.stringify({ title: '原书库'.repeat(256 * 1024) })
    fs.writeFileSync(libraryFile, oldLibrary)
    const assetRunId = '6fb4eee7-51f2-45b8-901a-09c9dded1234'
    const otherRunId = '6fb4eee7-51f2-45b8-901a-09c9dded5678'
    const restored = new assets.BackupRestoredAssetDirectories(directory, assetRunId)
    const existing = new assets.BackupRestoredAssetDirectories(directory, otherRunId)
    const prepareAssets = scope => {
      for (const file of [path.join(scope.sources, '0', 'source.wasm'), path.join(scope.covers, 'cover.img')]) {
        fs.mkdirSync(path.dirname(file), { recursive: true })
        fs.writeFileSync(file, 'fixture content')
      }
    }
    prepareAssets(existing)
    await checkpoint.prepare(context, false, assetRunId)
    prepareAssets(restored)
    fs.writeFileSync(libraryFile, '{"title":"new"}')
    await checkpoint.recoverBeforeStartup(context)
    assert.equal(fs.readFileSync(libraryFile, 'utf8'), oldLibrary)
    assert(!fs.existsSync(checkpointPath))
    assert(!fs.existsSync(restored.sources) && !fs.existsSync(restored.covers))
    assert(fs.existsSync(existing.sources) && fs.existsSync(existing.covers))
    const published = await checkpoint.prepare(context, false, assetRunId)
    prepareAssets(restored)
    fs.writeFileSync(libraryFile, '{"title":"new"}')
    failMarkerCleanup = true
    published.commit()
    assert.equal(JSON.parse(fs.readFileSync(checkpointPath, 'utf8')).phase, 'committed')
    failMarkerCleanup = false
    await checkpoint.recoverBeforeStartup(context)
    assert.equal(fs.readFileSync(libraryFile, 'utf8'), '{"title":"new"}')
    assert(fs.existsSync(restored.sources) && fs.existsSync(restored.covers))
    assert(!fs.existsSync(checkpointPath))

    // Exact domains written by released checkpoint versions, independent of
    // today's portable list. Recovery must leave the two new stores untouched.
    const first = ['koma_remote_servers_v1', 'koma_source_package_manager_v1', 'koma_tracker_preferences_v1', 'koma_reader_preferences_v1']
    const base = ['koma_app_preferences_v1', 'koma_appearance_preferences_v1', 'koma_library_filter_preferences',
      'koma_library_update_preferences_v1', 'koma_reader_remote_image_cache_v1', 'koma_backup_automatic_v1', 'koma_backup_content_v1']
    const files = ['library-store.v1.json', 'reader-sessions.v1.json', 'source-runtime/source-settings.json',
      'source-runtime/source-filter-preferences.json', 'downloads/queue.v1.json', 'source-runtime/source-runtime-registry.json']
    const domains = [[], ['koma_library_automation_v1'], ['koma_chapter_list_preferences_v1', 'koma_library_automation_v1'],
      ['koma_source_catalog_filters_v1', 'koma_chapter_list_preferences_v1', 'koma_library_automation_v1']]
    const v4Stores = first.concat(domains[3], base)
    const v5Stores = v4Stores.concat(['koma_source_browse_preferences_v1', 'koma_continuation_preferences_v1',
      'koma_download_format_v1', 'koma_download_notifications_v1', 'koma_manga_migration_v1', 'koma_search_history_v1'])
    const versions = [[1, first], [2, first.concat(base)], ...domains.map(extra => [3, first.concat(extra, base)]),
      [4, v4Stores], [5, v5Stores], [6, v5Stores]]
    for (const [version, names] of versions) {
      const historicalDir = fs.mkdtempSync(path.join(directory, 'historical-'))
      const historicalCheckpoint = path.join(historicalDir, 'backup-restore-checkpoint.v1.json')
      const historicalQueue = path.join(historicalDir, 'download-queue/queue.v1.json')
      fs.mkdirSync(path.dirname(historicalQueue))
      fs.writeFileSync(historicalQueue, 'original queue')
      const recoveryFiles = files.concat(version >= 3 ? ['source-runtime/source-setting-observations.json'] : [],
        version >= 4 ? ['image-rules.v1.json'] : [], version >= 6 ? ['download-queue/queue.v1.json'] : [])
      fs.writeFileSync(historicalCheckpoint, JSON.stringify({ schemaVersion: version, phase: 'prepared',
        files: recoveryFiles.map(relative => ({ path: relative, exists: relative === 'download-queue/queue.v1.json',
          content: relative === 'download-queue/queue.v1.json' ? 'original queue' : '' })),
        preferences: names.map(name => ({ name, values: { 'historical.fixture': version } })),
      }))
      await checkpoint.recoverBeforeStartup({ filesDir: historicalDir })
      assert.equal(fs.readFileSync(historicalQueue, 'utf8'), 'original queue')
      for (const name of names) assert.deepEqual(stores.get(name), { 'historical.fixture': version })
      for (const name of ['koma_manga_migration_v1', 'koma_search_history_v1']) {
        if (!names.includes(name)) assert.deepEqual(stores.get(name), original.get(name))
      }
    }
  } finally {
    ports['@kit.ArkData'].preferences.getPreferences = getPreferences
    stores.clear()
    for (const [name, values] of original) stores.set(name, values)
    fs.rmSync(directory, { recursive: true, force: true })
  }
}

async function verifyBackupDocument(ports, applicationSettings, stores, setRestoring) {
  const readerKeys = policy.rdbSeparateBackupFields['model/ReaderPreferencesStore.ets']
  const readerSettings = Object.fromEntries(readerKeys.filter(key => !key.endsWith('.v1')).map(key =>
    [key.slice('reader.'.length), 'saved:' + key]))
  readerSettings.imageScaleType = 4
  readerSettings.zoomStart = 3
  readerSettings.pageGapMode = 'none'
  readerSettings.continuousPageGapMode = 'wide'
  readerSettings.webtoonWidth = 60
  readerSettings.tapZonePreset = 'menu_only'
  readerSettings.webtoonTurnDistance = 85
  // Exercise saved values that differ from the defaults used for older backups.
  readerSettings.showEnhancementIndicator = false
  readerSettings.showReaderClock = true
  readerSettings.showReaderBattery = true
  readerSettings.imageLongPressMenuEnabled = false
  const legacyReaderDefaults = {
    showEnhancementIndicator: true,
    showReaderClock: false,
    showReaderBattery: false,
    imageLongPressMenuEnabled: true,
  }
  const { DEFAULT_WEBTOON_WIDTH, DEFAULT_WEBTOON_TURN_DISTANCE } =
    evaluate(read('model/ReaderWebtoonSettings.ets'), {})
  let restoredReader
  let restoredLibrarySnapshot
  let destinationShelf, destinationReading
  let restoredReadingSnapshot
  let restoredBanners
  const credentialEvents = []
  let failSecrets = false
  let lateCheckpoint
  let pageAtFailure
  let committed = false
  let sourceConstructionFailure = false
  let restoreActive = false
  const content = { includeSettings: true, includeDownloadQueue: false, includeTrackerMappings: true }
  const tracker = { autoSyncEnabled: false, updateStrategy: 'manual', comicMappings: [{ comicId: 'comic' }],
    accounts: [{ accessToken: 'fixture-token' }] }
  const sourceIndexUrl = 'https://sources.example.test/index.json'
  const serverConfig = {
    endpointIdentities: 'endpoint-ids', komgaServer: 'komga', kavitaServer: 'kavita',
    suwayomiServer: JSON.stringify({ id: 'suwayomi-example', baseUrl: 'https://books.example.test', authKind: 'basic' }),
    suwayomiCredential: 'fixture-suwayomi-password',
    webDavServer: 'webdav', opdsServer: 'opds',
    komgaCredential: 'fixture-token', webDavCredential: 'fixture-password',
  }
  const syncFacts = evaluate(read('deviceSync/DeviceSyncFacts.ets'), {})
  const localFiles = new Map()
  const libraryPersistence = evaluate(read('model/LibraryPersistence.ets'), {
    '@kit.CoreFileKit': { fileIo: { accessSync: filename => localFiles.has(filename), readTextSync: filename => localFiles.get(filename) } },
    './AppFileTextPersistence': { writeAppTextFile: (filename, value) => localFiles.set(filename, value) },
    './ComicModels': evaluate(read('model/ComicModels.ets'), {}),
    '../deviceSync/DeviceSyncFacts': syncFacts,
    '../deviceSync/DeviceSyncData': evaluate(read('deviceSync/DeviceSyncData.ets'), { './DeviceSyncFacts': syncFacts }),
  })
  const backupDocumentJson = evaluate(read('model/BackupDocumentJson.ets'), {})
  const backupPreviewAnalysis = evaluate(read('model/BackupPreviewAnalysis.ets'), {
    './BackupSelection': evaluate(read('model/BackupSelection.ets'), {}),
    ...ports,
    './BackupDocumentJson': backupDocumentJson,
    './ApplicationSettingsBackup': applicationSettings,
    './LibraryPersistence': libraryPersistence,
  })
  // Selective files need a new version so old clients reject the empty library placeholder.
  for (const version of [1, 2, 3, 5]) assert.equal(backupPreviewAnalysis.isAcceptedPlaintextSchemaVersion(version), true)
  for (const version of [0, 4, 6]) assert.equal(backupPreviewAnalysis.isAcceptedPlaintextSchemaVersion(version), false)
  const pageDatabase = await ports['./UserDataDatabase'].openUserDataDatabase({filesDir: '/test'})
  const pageExport = evaluate(read('model/BusinessBackupExport.ets'), ports)
  const pageMark = { id: 'page-fixture', comicId: 'comic', chapterId: 'chapter', chapterTitle: 'One',
    chapterIndex: 0, pageKey: 'a', pageUrlHash: '', entryPath: '01.png', sourceIndex: 2, pageCount: 4,
    note: '', createdAt: 10, updatedAt: 10 }
  ports['./PageBookmarkRows'].putPageBookmark(pageDatabase, pageMark)
  pageDatabase.executeSync("UPDATE reader_page_bookmarks SET thumb_path='page-bookmarks/page-fixture.jpg'")
  const snapshotPorts = {
    './BackupSelection': evaluate(read('model/BackupSelection.ets'), {}),
    '@kit.ArkData': { relationalStore: { TransactionType: { DEFERRED: 0 } } },
    './UserDataDatabase': { openUserDataSnapshotDatabase: async () => ({
      createTransaction: async () => ({ rollback: async () => {} }), close: async () => {},
    }) },
    './BusinessBackupExport': {
      exportFootprints: () => [],
      exportPageBookmarks: () => pageExport.exportPageBookmarks(pageDatabase),
      exportLibraryBackup: directory => JSON.stringify(libraryPersistence.readLibraryBackupDocument(directory)),
      exportReaderBackup: () => undefined,
    },
    './LibraryPersistence': libraryPersistence,
    './LibraryRdbStorage': { LibraryRdbStorage: class { migrated() { return false } } },
    './ReaderRdbStorage': { ReaderRdbStorage: class { migrated() { return false } } },
    './ReaderSessionStore': { normalizeReaderSessionBackupPayload: value => value },
    './ComicCoverBackupExport': { readComicCoversForBackup: () => [] },
    './LocalLibraryMetadataService': { exportLocalLibraryMetadataBackupEntries: () => [] },
    '../sourceRuntime/SourcePackageBackupExport': { exportSourcePackageSnapshot: () => [] },
    '../sourceRuntime/SourceRegistryDatabase': { readSourceRegistrySnapshot: () => undefined },
    '../sourceRuntime/SourceRuntimeRegistry': { SourceRuntimeRegistry: { reloadFromMetadata: () => ({
      ok: false, reasonCode: 'metadata_missing', registry: { list: () => [] },
    }) } },
  }
  const snapshotWorker = evaluate(read('model/BackupExportWorker.ets'), {
    ...snapshotPorts, './BackupBusinessSnapshot': evaluate(read('model/BackupBusinessSnapshot.ets'), snapshotPorts),
  })
  let proActive = true
  const backupCopies = []
  const remotes = evaluate(read('model/RemoteServerStore.ets'), {
    ...ports, './BackupRestoreActivity': evaluate(read('model/BackupRestoreActivity.ets'), {}),
  })
  ports['./CoverEnhancementPreferences'] = evaluate(read('model/CoverEnhancementPreferences.ets'), ports)
  const { BackupService } = evaluate(read('model/BackupService.ets'), {
    './BackupUndo': evaluate(read('model/BackupUndo.ets'), {}),
    './ApplicationSettingsBackupSchema': applicationSettings,
    './BackupSensitiveData': { exportAiConfiguration: async () => undefined,
      restoreBackupSensitiveData: async (_context, data, undo) => {
        credentialEvents.push(data.marker)
        undo.add(async () => { credentialEvents.push('undo') })
        if (lateCheckpoint) pageAtFailure = pageExport.exportPageBookmarks(pageDatabase)[0]
        if (failSecrets) throw Error('backup_credential_write_failed')
      },
    },
    './ChapterOrderLocalStore': { chapterOrderLocalStore: { ensureDirectory() {}, exportForBackup: () => undefined } },
    './BackupSelection': evaluate(read('model/BackupSelection.ets'), {}),
    ...ports,
    '../state/AppForegroundState': { connectAppForegroundState: () => ({ active: true }) },
    './BackupDocumentJson': backupDocumentJson,
    './BackupIndexedFile': evaluate(read('model/BackupIndexedFile.ets'), {}),
    './BackupAutomaticEncryption': { readAutomaticBackupPassphrase: async () => undefined },
    './BackupAutomaticDirectory': { ...evaluate(read('model/BackupAutomaticDirectory.ets'), ports),
      async writeAutomaticBackupToDirectory(uri, bytes) { backupCopies.push([uri, bytes]) } },
    './BackupCloudStorage': {
      LEGACY_BACKUP_CLOUD_DIRECTORY: 'koma:cloud-backups',
      async publishCloudBackup(_context, path, _date, _encrypted, _retention, allowed) {
        if (allowed()) backupCopies.push(['cloud', path])
      },
    },
    '../membership/MembershipService': { appMembership: { hasProAccess: () => proActive } },
    './BackupLocalStorage': { ensureLocalBackupDirectory: async () => {}, checkLocalBackupDirectoryWritable: async () => {},
      automaticLocalBackupFileName: () => 'fixture.komabk' },
    './BackupRestoreAttachments': evaluate(read('model/BackupRestoreAttachments.ets'), {}),
    './BackupExportWorker': snapshotWorker,
    '@kit.ArkTS': { ...ports['@kit.ArkTS'], util: { generateRandomUUID: require('node:crypto').randomUUID }, taskpool: {
      Task: class {
        constructor(worker, ...args) { this.worker = worker; this.args = args }
      }, Priority: { LOW: 0 }, execute: task => task.worker(...task.args),
    } },
    './LibraryPersistence': { ...libraryPersistence, readLibraryBackupDocument: () => destinationShelf, writeLiveLibrarySnapshot: (_directory, value) => { restoredLibrarySnapshot = value } },
    './BackupPreviewAnalysis': backupPreviewAnalysis,
    './ApplicationSettingsBackup': { ...applicationSettings, reloadApplicationSettingsRuntime: async () => {} },
    './BackupRestoreActivity': { BackupRestoreActivity: {
      isRestoring: () => restoreActive,
      runWrite: action => action(), beginRestoreWhenIdle: async current => {
        if (current && !current()) return false
        restoreActive = true; setRestoring(true); return true
      },
      finishRestore: () => { restoreActive = false; setRestoring(false) },
    } },
    '../deviceSync/DeviceSyncSignals': evaluate(read('deviceSync/DeviceSyncSignals.ets'), {}),
    './BackupRestoreCheckpoint': { BackupRestoreCheckpoint: {
      prepare: async ctx => {
        if (lateCheckpoint) await ports['./UserDataDatabase'].backupUserDataDatabase(ctx, lateCheckpoint)
        return { commit: () => { committed = true; credentialEvents.push('commit') },
          rollback: async () => {
            credentialEvents.push('rollback')
            if (lateCheckpoint) await ports['./UserDataDatabase'].restoreUserDataDatabase(ctx, lateCheckpoint)
          }, completeRollback() {} }
      },
    } },
    './AppFileTextPersistence': { writeAppTextFile() {} },
    './AutomationStateEpoch': { beginAutomationRestore() {}, finishAutomationRestore() {}, resetGeneratedAutomationWork() {} },
    '@kit.CoreFileKit': { fileIo: {
      accessSync: file => localFiles.has(file), readTextSync: file => localFiles.get(file),
    } },
    './PageBookmarkFiles': evaluate(read('model/PageBookmarkFiles.ets'), { '@kit.CoreFileKit': { fileIo: {
      accessSync: file => localFiles.has(file), unlinkSync: file => localFiles.delete(file),
    } } }),
    './BusinessBackupExport': { ...pageExport, restoreFootprints: async () => {}, exportLibraryBackup: directory => {
      const document = libraryPersistence.readLibraryBackupDocument(directory)
      return document === undefined ? undefined : JSON.stringify(document)
    }, exportReaderBackup: () => undefined },
    './ReaderSessionStore': {
      READER_PROGRESS_PERSISTENCE_FILE_NAME: 'reader.json', appReaderSessionStore: () => ({ flush: () => true, reload() {} }),
      normalizeReaderSessionBackupPayload: value => value, parseReaderBackupSnapshot: value => JSON.parse(value),
      readReaderBackupDocument: () => destinationReading, readLiveReaderSnapshot: () => undefined, writeLiveReaderSnapshot: (_directory, value) => { restoredReadingSnapshot = value },
    },
    './ComicPersonalization': { prepareRestoredComicCovers: async () => ({ files: [] }), discardPreparedComicCovers: async () => {} },
    './LocalLibraryMetadataService': {
      exportLocalLibraryMetadataBackupEntries: () => [], restoreLocalLibraryMetadataBackupEntries() {},
    },
    './ReaderPreferencesStore': { DEFAULT_READER_PREFERENCES: {
      ...legacyReaderDefaults,
      pageGapMode: 'normal', continuousPageGapMode: 'none', imageScaleType: 1, zoomStart: 1, webtoonWidth: DEFAULT_WEBTOON_WIDTH, webtoonTurnDistance: DEFAULT_WEBTOON_TURN_DISTANCE,
    }, ReaderPreferencesStore: class {
      async load() { return readerSettings }
      async exportBannerOverrides() { return { comic: 'banner-off' } }
      async saveForBackupRestore(value) { restoredReader = value }
      async restoreBannerOverrides(value) { restoredBanners = value }
    } },
    './RemoteServerStore': { ...remotes,
      parseRemoteServerEndpointIdentities: () => [], rememberRemoteServerEndpointIdentity() {},
      RemoteServerStore: class extends remotes.RemoteServerStore {
        async exportConfiguration() { return serverConfig }
        // This settings fixture uses opaque server labels, not the device's identity ledger.
        async exportSuwayomiIdentities() { return [] }
      } },
    './TrackerModels': {
      TRACKER_PREFERENCES_STORE_NAME: 'koma_tracker_preferences_v1',
      TRACKER_AUTO_SYNC_ENABLED_KEY: 'tracker.autoSyncEnabled', TRACKER_UPDATE_STRATEGY_KEY: 'tracker.updateStrategy',
      TRACKER_COMIC_MAPPINGS_KEY: 'tracker.comicMappings',
      TrackerPreferencesStore: class {
        constructor(ctx) { this.context = ctx }
        async load() { return tracker }
        async saveComicMappingsForBackupRestore(values) {
          await ports['./MigratedPreferenceRecords'].trackerMappingRecords.restoreBackupValue(this.context, JSON.stringify(values))
        }
      },
      normalizeTrackerUpdateStrategy: value => value, normalizeComicTrackerMappings: value => value,
    },
    '../sourceRuntime/SourceIndexService': { SourceIndexService: class {
      constructor() { if (sourceConstructionFailure) { sourceConstructionFailure = false; throw new Error('fixture_cache_directory_failed') } }
      async loadSavedUrl() { return sourceIndexUrl }
      invalidateForBackupRestore() {}
      async reloadAfterBackupRestore() { assert(restoreActive, 'Rebuild subscription guards before releasing restore admission') }
    } },
    '../viewmodel/SourcePackageManagerCache': { appSourcePackageManagerCache: { invalidate() {} } },
    '../sourceRuntime/SourceRuntimeAppRegistry': { exportInstalledSourcePackages: () => [],
      restoreInstalledSourcePackagesAfterBackup: () => true,
      prepareSourcePackagesFromBackup: async () => ({ ok: true, plan: { commit: async () => ({ ok: true }), discard() {} } }) },
    '../sourceRuntime/SourceSettingsStore': { configureSourceSettingsStore() {},
      appSourceSettingsStore: { exportAll: () => ({}), importAll() {} } },
    '../sourceRuntime/SourceFilterPreferencesStore': {
      configureSourceFilterPreferencesStore() {}, appSourceFilterPreferencesStore: { exportAll: () => ({}), importAll() {} },
    },
    '../sourceRuntime/SourceSettingObservationStore': { appSourceSettingObservationStore: {
      exportAll: async () => ({}), invalidateCachedDocument() {}, async importDuringRestore() {},
    } },
    '../sourceRuntime/SourceSettingObservations': { checkedSourceSettingObservationSources: value => value },
    './ImageRuleStore': { ImageRuleStore: {
      forContext: () => ({ exportSnapshot: async () => ({ subscriptions: [] }), async restore() {}, async reload() {} }),
    } },
    '../diagnostics/DiagnosticLogger': { DiagnosticLogger: { info() {}, exception() {} } },
  })
  const context = { filesDir: '/test', cacheDir: '/test-cache' }
  const privateFiles = new Map()
  for (const [dir, names] of Object.entries(policy.deviceOnlyFiles)) {
    for (const name of names) {
      const filename = path.join(context[dir], name)
      const value = JSON.stringify({ version: 1, sourceProfileId: 'local-only-ai', modelId: 'local-model' })
      privateFiles.set(filename, value)
      localFiles.set(filename, value)
    }
  }
  await ports['../sourceRuntime/SourceSubscriptionStorage'].saveSourceSubscriptionPreferences(context,
    { url: sourceIndexUrl, repositories: [{ url: sourceIndexUrl, lastUsedAt: 0 }] }, true, true)
  const service = new BackupService(context)
  const notes = JSON.parse(await service.export({ ...content, parts: ['notes'] }))
  assert.equal(notes.schemaVersion, 5)
  assert.deepEqual(notes.parts, ['notes'])
  assert.deepEqual(JSON.parse(notes.libraryStore).comics, [])
  for (const field of ['applicationSettings', 'sourcePackages', 'downloadQueue', 'trackerMappings', 'remoteServers', 'settings']) {
    assert.equal(notes[field], undefined)
  }
  assert.equal(notes.pageBookmarks, undefined)
  const raw = await service.export(content)
  assert.deepEqual(JSON.parse(raw).pageBookmarks, [pageMark])
  assert(!raw.includes('page-fixture.jpg'))
  pageDatabase.executeSync('DELETE FROM reader_page_bookmarks')
  assert(!raw.includes('local-only-ai') && !raw.includes('local-model'))
  const document = JSON.parse(raw)
  assert.equal(document.localChoices, undefined)
  assert.deepEqual(document.applicationSettings, await applicationSettings.exportApplicationSettings(context))
  assert.deepEqual(document.settings, readerSettings)
  assert.equal(document.sourceIndexUrl, sourceIndexUrl)
  assert.deepEqual(document.trackerSyncPreferences, { autoSyncEnabled: false, updateStrategy: 'manual' })
  assert.deepEqual(document.trackerMappings, tracker.comicMappings)
  assert.deepEqual(document.bannerFilters, { comic: 'banner-off' })
  for (const field of ['komgaCredential', 'kavitaCredential', 'webDavCredential', 'opdsCredential']) {
    assert.equal(document.remoteServers[field], '')
  }
  assert(!raw.includes('fixture-token') && !raw.includes('fixture-password'))
  assert.equal(document.remoteServers.suwayomiServer, serverConfig.suwayomiServer)
  assert(!raw.includes(serverConfig.suwayomiCredential))
  // Restore into different local values so a missing import call cannot pass.
  stores.get('koma_app_preferences_v1')['app.language'] = 'destination'
  await service.import(raw)
  assert.deepEqual(JSON.parse(JSON.stringify(pageExport.exportPageBookmarks(pageDatabase))), [pageMark])
  for (const [file, value] of privateFiles) assert.equal(localFiles.get(file), value)
  assert(committed)
  assert.deepEqual(JSON.parse(JSON.stringify(restoredLibrarySnapshot)), JSON.parse(document.libraryStore))
  assert.deepEqual(restoredReadingSnapshot, JSON.parse(document.readingProgress))
  assert.deepEqual(await applicationSettings.exportApplicationSettings(context), document.applicationSettings)
  assert.deepEqual(restoredReader, readerSettings)
  assert.deepEqual(restoredBanners, { comic: 'banner-off' })
  assert.equal((await ports['../sourceRuntime/SourceSubscriptionStorage'].loadSourceSubscriptionPreferences(context)).url, sourceIndexUrl)
  assert.deepEqual(JSON.parse(await ports['./MigratedPreferenceRecords'].trackerMappingRecords.readBackupValue(context)), tracker.comicMappings)
  assert.deepEqual(stores.get('koma_tracker_preferences_v1'), {
    'tracker.autoSyncEnabled': false, 'tracker.updateStrategy': 'manual',
  })
  assert.deepEqual(stores.get('koma_remote_servers_v1'), {
    'server.endpoint-identities': 'endpoint-ids', 'komga.server': 'komga', 'kavita.server': 'kavita',
    'suwayomi.server': serverConfig.suwayomiServer,
    'webdav.server': 'webdav', 'opds.server': 'opds',
  })
  assert.equal((await new remotes.RemoteServerStore(context).exportConfiguration()).suwayomiServer, serverConfig.suwayomiServer)
  const legacySettings = { ...document.settings }
  delete legacySettings.imageScaleType
  delete legacySettings.zoomStart
  delete legacySettings.pageGapMode
  delete legacySettings.continuousPageGapMode
  delete legacySettings.webtoonWidth
  delete legacySettings.webtoonTurnDistance
  for (const key of Object.keys(legacyReaderDefaults)) delete legacySettings[key]
  await service.import(JSON.stringify({ ...document, settings: legacySettings, pageBookmarks: undefined }))
  assert.equal(pageExport.exportPageBookmarks(pageDatabase).length, 1)
  assert.deepEqual(restoredReader, {
    ...legacySettings, ...legacyReaderDefaults,
    pageGapMode: 'normal', continuousPageGapMode: 'none', imageScaleType: 1, zoomStart: 1, webtoonWidth: DEFAULT_WEBTOON_WIDTH, webtoonTurnDistance: DEFAULT_WEBTOON_TURN_DISTANCE,
  })
  // Use the actual selective worker and restore service with distinct source and destination rows.
  const selection = evaluate(read('model/BackupSelection.ets'), {})
  const secrets = JSON.stringify({ ...notes, parts:['credentials','notes'], sensitiveData:{marker:'authenticated'} })
  credentialEvents.length = 0
  await service.import(secrets)
  await service.importDecrypted(secrets, undefined, undefined, ['notes'])
  await service.importDecrypted(secrets, undefined, undefined, ['credentials'])
  assert.deepEqual(credentialEvents,['commit','commit','authenticated','commit'])
  credentialEvents.length = 0
  failSecrets = true
  await assert.rejects(service.importDecrypted(secrets, undefined, undefined, ['credentials']))
  failSecrets = false
  assert.deepEqual(credentialEvents,['authenticated','undo','rollback'])
  // The page transaction commits before credentials. Exercise the real whole-database image across that failure.
  const checkpointDir = fs.mkdtempSync(path.join(require('node:os').tmpdir(), 'koma-page-checkpoint-'))
  try {
    pageDatabase.executeSync("UPDATE reader_page_bookmarks SET thumb_path='page-bookmarks/page-fixture.jpg'")
    const changed = JSON.stringify({ ...JSON.parse(secrets), parts: ['bookmarks', 'credentials'],
      readingProgress: JSON.stringify({progress: [], chapters: []}), pageBookmarks: [{ ...pageMark, entryPath: 'other.png' }] })
    destinationReading = {progress: [], chapters: []}
    lateCheckpoint = path.join(checkpointDir, 'Koma.db')
    const image = path.join(context.filesDir, 'page-bookmarks/page-fixture.jpg')
    localFiles.set(image, 'old image')
    failSecrets = true
    await assert.rejects(service.importDecrypted(changed, undefined, undefined, ['bookmarks', 'credentials']), /backup_credential_write_failed/)
    assert.equal(pageAtFailure?.entryPath, 'other.png')
    const restored = ports['./PageBookmarkRows'].pageBookmarksFor(pageDatabase, 'comic', true)
    assert.deepEqual(JSON.parse(JSON.stringify(restored)), [{ ...pageMark, thumbPath: 'page-bookmarks/page-fixture.jpg' }])
    assert.equal(localFiles.get(image), 'old image')
  } finally {
    failSecrets = false
    lateCheckpoint = undefined
    fs.rmSync(checkpointDir, { recursive: true, force: true })
  }
  const source = { id: 'work', personalNotes: 'new', customCoverUri: 'file://source', enhancedCoverUri: 'file://large' }
  const bookmark = { comicId: 'work', chapterId: 'chapter', isRead: false, bookmarked: true, updatedAt: 3 }
  const projected = { ...notes, parts: ['notes', 'bookmarks'], readingProgress: JSON.stringify({
    progress: [{ comicId: 'work' }], chapters: [{ ...bookmark, position: { page: 20 } }],
    sourceHistory: [{ title: 'private' }], readingSessions: [{ seconds: 120 }]
  }) }
  selection.projectBackup(projected, { schemaVersion: JSON.parse(notes.libraryStore).schemaVersion, comics: [{ ...source }] })
  assert.deepEqual(JSON.parse(JSON.stringify(projected.personalItems)), [{ id: 'work', personalNotes: 'new' }])
  assert.deepEqual(JSON.parse(projected.readingProgress), { progress: [], chapters: [bookmark] })
  destinationShelf = { comics: [{ id: 'work', personalNotes: 'old', categoryIds: ['A'], customCoverUri: 'file://local' }] }
  destinationReading = { progress: [{ page: 7 }], sourceHistory: [{ title: 'here' }],
    chapters: [{ ...bookmark, isRead: true, bookmarked: false, position: { page: 7 } },
      { ...bookmark, chapterId: 'other' }] }
  restoredReadingSnapshot = undefined
  await service.import(JSON.stringify(projected), undefined, undefined, ['notes'])
  assert.equal(restoredReadingSnapshot, undefined)
  assert.deepEqual(restoredLibrarySnapshot.comics, [{ id: 'work', personalNotes: 'new', categoryIds: ['A'], customCoverUri: 'file://local' }])
  restoredLibrarySnapshot = undefined
  await service.import(JSON.stringify(projected), undefined, undefined, ['bookmarks'])
  assert.equal(restoredLibrarySnapshot, undefined)
  assert.deepEqual(restoredReadingSnapshot.chapters[0], { ...bookmark, isRead: true, position: { page: 7 } })
  assert.equal(restoredReadingSnapshot.chapters[1].bookmarked, true)
  assert.deepEqual(restoredReadingSnapshot.progress, [{ page: 7 }])
  assert.deepEqual(restoredReadingSnapshot.sourceHistory, [{ title: 'here' }])
  const covers = { ...notes, parts: ['covers'] }
  selection.projectBackup(covers, { schemaVersion: 1, comics: [{ ...source }] })
  assert.deepEqual(JSON.parse(JSON.stringify(covers.personalItems)), [{ id: 'work', customCoverUri: 'attachment' }])
  selection.mergePersonal(destinationShelf.comics[0], { ...source, customCoverUri: 'file://restored' }, ['covers'])
  assert.deepEqual(destinationShelf.comics[0], { id: 'work', personalNotes: 'new', categoryIds: ['A'], customCoverUri: 'file://restored', coverUri: 'file://restored' })
  await assert.rejects(service.import(JSON.stringify({ ...notes, parts: undefined })), /backup_content_invalid/)
  await assert.rejects(service.import(JSON.stringify({ ...notes, personalItems: [source] })), /backup_content_invalid/)
  const appearance = stores.get('koma_appearance_preferences_v1')
  const mode = 'appearance.resumeMiniBarMode'
  appearance[mode] = 'read'
  const local = JSON.parse(await service.export({ ...content, parts: ['local'] }))
  assert.equal(local.localChoices.miniBar, true)
  assert.equal(local.localChoices.miniBarDirect, true)
  appearance[mode] = 'off'
  await service.import(JSON.stringify(local))
  assert.equal(appearance[mode], 'read')
  for (const miniBar of [true, false]) {
    await service.import(JSON.stringify({ ...local, localChoices: { miniBar, section: 'libraries' } }))
    assert.equal(appearance[mode], miniBar ? 'expand' : 'off')
  }
  sourceConstructionFailure = true
  await assert.rejects(service.import(raw), /fixture_cache_directory_failed/)
  assert.equal(restoreActive, false, 'Owner initialization failures must release the restore gate')
  const withoutSettings = JSON.parse(await service.export({ ...content, includeSettings: false, includeTrackerMappings: false }))
  for (const field of ['settings', 'applicationSettings', 'sourceIndexUrl', 'trackerSyncPreferences', 'trackerMappings']) {
    assert(!Object.hasOwn(withoutSettings, field), `Unexpected backup field when disabled: ${field}`)
  }
  // A one-time export must not change either the next manual selection or the scheduled worker's template.
  const savedContentStore = stores.get('koma_backup_content_v1')
  stores.set('koma_backup_content_v1', {})
  try {
    const persistent = selection.contentForParts(['notes', 'bookmarks'])
    await service.saveContentPreferences(persistent)
    const reloaded = new BackupService(context)
    assert.deepEqual((await reloaded.loadContentPreferences()).parts, persistent.parts)
    stores.get('koma_backup_content_v1')['backup.content.parts'] += ',futureKey'
    assert.deepEqual((await reloaded.loadContentPreferences()).parts, persistent.parts)
    assert.deepEqual(JSON.parse(await reloaded.export(selection.contentForParts(['covers']))).parts, ['covers'])
    assert.deepEqual(JSON.parse(await reloaded.export()).parts, persistent.parts)
    assert.deepEqual(JSON.parse(await reloaded.exportBackgroundTemplate()).parts, persistent.parts)
  } finally {
    stores.set('koma_backup_content_v1', savedContentStore)
  }
  service.loadContentPreferences = async () => ({ ...content, includeSettings: false })
  assert(!Object.hasOwn(JSON.parse(await service.exportBackgroundTemplate()), 'applicationSettings'))
  service.loadContentPreferences = async () => content
  assert.deepEqual(JSON.parse(await service.exportBackgroundTemplate()).applicationSettings, document.applicationSettings)

  const automaticStore = 'koma_backup_automatic_v1'
  // Upgrading the old default must drop its locator and ownership, including
  // from the worker snapshot. Explicitly clearing the directory still wins.
  const defaultUri = ports['./KomaContentStorage'].komaContentStorageUri()
  const oldDefault = { 'backup.automatic.defaultPathApplied': true,
    'backup.automatic.directoryUri': defaultUri + '/', 'backup.automatic.directoryOwnedModes': 3 }
  stores.set(automaticStore, oldDefault)
  await service.ensureDefaultAutomaticBackupDirectory()
  assert.equal(oldDefault['backup.automatic.directoryUri'], 'DOWNLOAD')
  assert.equal(oldDefault['backup.automatic.directoryOwnedModes'], 0)
  assert.equal((await service.loadAutomaticPreferences()).directoryUri, defaultUri)
  assert.equal((await service.loadAutomaticPreferences(true)).directoryUri, 'DOWNLOAD')
  await service.saveAutomaticPreferences({ directoryUri: '' })
  await service.ensureDefaultAutomaticBackupDirectory()
  assert.equal((await service.loadAutomaticPreferences(true)).directoryUri, '')
  stores.set(automaticStore, {})
  const defaults = await service.loadAutomaticPreferences()
  assert.equal(defaults.enabled, true)
  assert.equal(defaults.intervalHours, 24)
  assert.equal(defaults.retentionCount, 5)
  // The user changed the default to enable system-scheduled backups as well.
  assert.equal(defaults.backgroundEnabled, true)
  assert.equal(defaults.cloudEnabled, false)
  const originalAutomaticRun = service.runAutomaticLocalBackupWithPreferences
  let dueRuns = 0
  service.runAutomaticLocalBackupWithPreferences = async () => {
    dueRuns++
    return { ran: true, deletedCount: 0, preferences: defaults }
  }
  assert.equal((await service.runAutomaticLocalBackupIfDue(1)).ran, true)
  stores.set(automaticStore, {
    'backup.automatic.enabled': false, 'backup.automatic.backgroundEnabled': false, 'backup.automatic.intervalHours': 72,
    'backup.automatic.retentionCount': 3,
  })
  const saved = await service.loadAutomaticPreferences()
  assert.equal(saved.enabled, false)
  assert.equal(saved.backgroundEnabled, false)
  assert.equal(saved.intervalHours, 72)
  assert.equal(saved.retentionCount, 3)
  assert.equal((await service.runAutomaticLocalBackupIfDue(1)).skippedReason, 'disabled')
  assert.equal(dueRuns, 1)
  service.runAutomaticLocalBackupWithPreferences = originalAutomaticRun
  stores.set(automaticStore, { 'backup.automatic.directoryUri': 'koma:cloud-backups' })
  const migrated = await service.loadAutomaticPreferences()
  assert.equal(migrated.directoryUri, '')
  assert.equal(migrated.cloudEnabled, true)
  await service.saveAutomaticPreferences({ directoryUri: 'fixture-local-folder' })
  assert.equal((await service.loadAutomaticPreferences()).cloudEnabled, true)
  const backupBytes = new ArrayBuffer(1)
  service.encodePlainBackup = async () => ({ bytes: backupBytes, preview: { encrypted: false } })
  service.writeLocalBackup = async fileName => ({ fileName })
  service.localBackupPath = fileName => fileName
  service.pruneLocalBackups = async () => 0
  assert.equal((await service.runAutomaticLocalBackupWithPreferences(1)).ran, true)
  assert.deepEqual(backupCopies.splice(0), [['fixture-local-folder', backupBytes], ['cloud', 'fixture.komabk']])
  proActive = false
  assert.equal((await service.runAutomaticLocalBackupWithPreferences(2)).ran, true)
  assert.deepEqual(backupCopies, [['fixture-local-folder', backupBytes]])
  assert.equal((await service.loadAutomaticPreferences()).cloudEnabled, true)
  await assert.rejects(service.saveAutomaticPreferences({ cloudEnabled: true }), /membership_pro_required/)
  await service.saveAutomaticPreferences({ cloudEnabled: false })
  const afterOptOut = await service.loadAutomaticPreferences()
  assert.equal(afterOptOut.cloudEnabled, false)
  assert.equal(afterOptOut.directoryUri, 'fixture-local-folder')

  const automaticPreferences = { enabled: true, lastRunAt: 0, intervalHours: 24 }
  let readerOpen = false
  let automaticRuns = 0
  service.loadAutomaticPreferences = async () => {
    readerOpen = true // The reader can open while the due check is loading preferences.
    return automaticPreferences
  }
  service.runAutomaticLocalBackupWithPreferences = async () => {
    automaticRuns++
    return { ran: true, deletedCount: 0, preferences: automaticPreferences }
  }
  const deferred = await service.runAutomaticLocalBackupIfDue(1, false, () => !readerOpen)
  assert.equal(deferred.skippedReason, 'reader_active')
  assert.equal(automaticRuns, 0)
  assert.equal(deferred.preferences.lastRunAt, 0)
  readerOpen = false
  service.loadAutomaticPreferences = async () => automaticPreferences
  assert.equal((await service.runAutomaticLocalBackupIfDue(1, false, () => !readerOpen)).ran, true)
  assert.equal(automaticRuns, 1)

  const attemptKey = 'backup.automatic.foregroundAttemptAt'
  const previousAttempt = Date.UTC(2026, 11, 9, 14, 33)
  const interval = 24 * 60 * 60 * 1000
  const automaticValues = stores.get(automaticStore)
  // This is the on-disk state left when the old process dies before its cleanup runs.
  automaticValues[attemptKey] = previousAttempt
  const reopenedAt = previousAttempt + 5000
  const reopened = await service.runAutomaticLocalBackupIfDue(reopenedAt, true, () => true)
  assert.equal(reopened.skippedReason, 'interrupted_attempt')
  assert.equal(reopened.preferences.lastRunAt, 0)
  assert.equal(automaticRuns, 1)
  assert.equal((await service.runAutomaticLocalBackupNow(reopenedAt)).ran, true)
  assert.equal(automaticRuns, 2)

  const temporaryFailure = new Error('fixture_file_write_failed')
  service.runAutomaticLocalBackupWithPreferences = async now => {
    assert.equal(automaticValues[attemptKey], now)
    throw temporaryFailure
  }
  await assert.rejects(service.runAutomaticLocalBackupIfDue(previousAttempt + interval, true), temporaryFailure)
  assert.equal(automaticValues[attemptKey], 0)
  const retryAt = previousAttempt + interval + 1000
  service.runAutomaticLocalBackupWithPreferences = async now => {
    assert.equal(automaticValues[attemptKey], now)
    return { ran: true, deletedCount: 0, preferences: automaticPreferences }
  }
  assert.equal((await service.runAutomaticLocalBackupIfDue(retryAt, true)).ran, true)
  assert.equal(automaticValues[attemptKey], 0)
}

module.exports = { settingsFixture, seedSettings }
function main() {
  checkStorage(policy)
  const fixtureDir = fs.mkdtempSync(path.join(require('node:os').tmpdir(), 'backup-inventory-'))
  try {
    const source = path.join(fixtureDir, 'unclassified.ts')
    fs.writeFileSync(source, [
      "const key = 'brand.new.alias'; attrs.set(asset.Tag.ALIAS, encode(key))",
      "const file = context.filesDir + '/source-runtime/unregistered.cfg'",
      "const nested = context.filesDir + '/source-runtime/' + name + '.json'",
      "map.set(asset.Tag.ALIAS, 'koma.tracker' + '.' + suffix)",
      "const cache = path.join(context.cacheDir, 'transient')",
      "db.executeSync('CREATE TABLE IF NOT EXISTS unregistered(id INTEGER)')",
    ].join('\n'))
    const extra = inventory([source])
    assert(extra.paths.includes('filesDir/source-runtime/unregistered.cfg'))
    assert(extra.paths.includes('cacheDir/transient'))
    assert(extra.assets.includes('brand.new.alias'))
    assert(extra.assets.some(v => v.includes('suffix')))
    assert(extra.paths.some(v => v.includes('source-runtime/') && v.includes('name')))
    fs.writeFileSync(source,"db.executeSync('CREATE TABLE IF NOT EXISTS ' + prefix + '_secrets (id TEXT)')")
    assert.throws(() => inventory([source]), /Unresolved RDB table/)
    assert(extra.tables.includes('unregistered'))
    assert.throws(() => checkStorage(policy, extra), /Unclassified paths:[\s\S]*Unclassified assets:[\s\S]*Unclassified tables:/)
  } finally { fs.rmSync(fixtureDir, {recursive:true,force:true}) }
  verifyRoundTrip().catch(error => { console.error(error); process.exitCode = 1 })
}
if (require.main === module) main()
