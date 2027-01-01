const fs = require('node:fs')
const path = require('node:path')
const ts = require(process.env.KOMA_TYPESCRIPT_PATH || '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const { createRdbPort } = require('./user_data_rdb_fixture.cjs')
const root = path.join(__dirname, '../entry/src/main/ets/sourceRuntime')
function fixture(ports = {}) {
  const file = '/app/source-runtime/source-settings.json'
  const original = JSON.stringify({ schemaVersion: 1, sources: { A: { tags: ['one'], enabled: false } } })
  const disk = new Map([[file, original]])
  let reads = 0, failWrite = false
  const requests = []
  const run = (_registry, _sourceId, json) => {
    requests.push(JSON.parse(json))
    return { response: { ok: true, data: { settings: [] } } }
  }
  const io = { accessSync: p => !p.endsWith('.json') || disk.has(p), mkdirSync() {},
    readTextSync: p => { reads++; return disk.get(p) }, unlinkSync: p => disk.delete(p) }
  const writeAppTextFile = (p, value) => { if (failWrite) throw Error('write failed'); disk.set(p, value) }
  function load(file, port) {
    const exports = {}
    const js = ts.transpileModule(fs.readFileSync(path.join(root, file + '.ets'), 'utf8'), {
      compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
    }).outputText
    new Function('exports', 'require', js)(exports, port)
    return exports
  }
  const rdb = createRdbPort()
  const database = load('../model/UserDataDatabase', () => rdb)
  const keyed = load('../model/UserKeyedRecords', () => ({}))
  const sourcePersistence = load('SourcePreferencePersistence', name =>
    name === '../model/UserDataDatabase' ? database : keyed)
  const rich = load('SourceSettingsV2', () => ({}))
  function dependencies(name) {
    if (name in ports) return ports[name]
    if (name === './SourceSettingsV2') return rich
    if (name === './SourceHostFeatures') return { sourceHostFeatures: () => [rich.SETTINGS_V2] }
    if (name === './SourcePreferencePersistence') return sourcePersistence
    if (name === '@kit.CoreFileKit') return { fileIo: io }
    if (name === '../model/AppFileTextPersistence') return { writeAppTextFile }
    if (name === './SourceSettingObservationStore') return { appSourceSettingObservationStore: {
      configure() {}, snapshotForSource: () => ({}), loadForSource: async () => ({}),
    } }
    if (name === './SourceRuntimeService') return { runRegisteredSourceRequestById: run,
      runRegisteredSourceRequestByIdAsync: async (...args) => run(...args) }
    if (name === './SourceRuntimeEnvironment') return { sourceRuntimeLocaleRevision: () => 'fixture-locale' }
    return {}
  }
  const exports = load('SourceSettingsStore', dependencies)
  const store = new exports.SourceSettingsStore(); store.configure({ filesDir: '/app' })
  return { rich, load, file, original, disk, io, writeAppTextFile, store, exports, requests, rdb,
    filters: () => load('SourceFilterPreferencesStore', dependencies).appSourceFilterPreferencesStore,
    reads: () => reads, failWrite: value => { failWrite = value } }
}

module.exports = { fixture }
