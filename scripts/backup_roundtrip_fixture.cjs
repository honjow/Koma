const fs = require('node:fs')
const path = require('node:path')
const crypto = require('node:crypto')
const assert = require('node:assert/strict')
const ts = require(process.env.KOMA_TYPESCRIPT_PATH ??
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')

// Execute the actual ArkTS stores against isolated platform ports. Rebuilding
// the fixture drops every module singleton as well as the secure-store map.
function environment(dir) {
  const root = path.resolve(__dirname, '../entry/src/main/ets')
  const context = { filesDir: dir }
  const secrets = new Map(), preferences = new Map(), cookies = new Map()
  const alias = attrs => Buffer.from(attrs.get('ALIAS')).toString()
  const tags = new Proxy({}, { get: (_, prop) => prop })
  const asset = {
    Tag: tags, ReturnType: tags, ConflictResolution: tags, Accessibility: tags,
    async add(attrs) {
      const key = alias(attrs)
      if (asset.reject && asset.reject(key)) { asset.reject = null; throw Error('fixture write failed') }
      assert.ok(attrs.get('SECRET').length <= 1024)
      secrets.set(key, new Map(attrs))
      if (asset.lostAck === key) { asset.lostAck = null; throw Error('ack failed') }
    },
    async update(query, values) {
      const key = alias(query)
      const saved = secrets.get(key)
      assert.ok(saved && query.has('GROUP_ID'))
      assert.deepEqual([...values.keys()], ['SECRET'])
      const next = new Map([...query,...values])
      try { await asset.add(next) } finally {
        if (secrets.get(key) !== saved) secrets.set(key,new Map([...saved,...values]))
      }
    },
    async query(attrs) {
      const row = secrets.get(alias(attrs))
      return row ? [new Map(row)] : []
    },
    async remove(attrs) {
      if (attrs.has('ALIAS')) return secrets.delete(alias(attrs))
      for (const [key, saved] of secrets) {
        if ([...attrs].every(([k,v]) => String(saved.get(k)) === String(v))) secrets.delete(key)
      }
    },
  }
  function prefs(name) {
    if (!preferences.has(name)) preferences.set(name, {})
    const data = preferences.get(name)
    return { getAll: async () => data, get: async (key, fallback) => data[key] ?? fallback,
      has: async key => Object.hasOwn(data, key), put: async (key,value) => { data[key] = value },
      delete: async key => { delete data[key] }, flush: async () => {} }
  }
  const random = n => ({ data: crypto.randomBytes(n) })
  const cryptoFramework = {
    createRandom: () => ({ generateRandom: random, generateRandomSync: random }),
    createMd() {
      const hash = crypto.createHash('sha256')
      const update = ({data}) => { hash.update(data) }, digest = () => ({ data: hash.digest() })
      return { update, digest, updateSync: update, digestSync: digest }
    },
  }
  const util = { generateRandomUUID: crypto.randomUUID,
    TextDecoder: { create: () => ({ decodeToString: b => Buffer.from(b).toString() }) },
    TextEncoder: { create: () => ({ encodeInto: v => Buffer.from(v) }) } }
  const buffer = { from: (v, enc) => Buffer.from(Uint8Array.from(Buffer.from(v,enc)).buffer), byteLength: Buffer.byteLength }
  const activity = { runWrite: fn => fn(), isRestoring: () => true }
  const remote = require('./remote_server_fixture.cjs').serverRuntime({
    asset, BackupRestoreActivity: activity, appMembership: { hasProAccess: () => true },
  })
  remote.RemoteServerStore.prototype.preferences = async () => prefs('remote')
  const origin = 'https://fixture.invalid'
  const entry = { sourceId: 'fixture', importStatus: 'imported', sessionStorageIdentity: 'owner',
    manifestVersion: '1', enabled: true, webSessionOrigins: [origin] }
  const registry = { lookup: id => ({entry: id === entry.sourceId ? entry : undefined}), list: () => [entry] }
  const webview = { WebCookieManager: {
    saveCookieSync() {}, fetchCookieSync: url => cookies.get(url) ?? cookies.get(origin + '/') ?? '',
    configCookieSync(url, line) {
      assert.ok(line.includes('; HttpOnly;'))
      url = origin + line.split('; Path=')[1]
      if (line.includes('Max-Age=0')) cookies.delete(url)
      else cookies.set(url, line.split(';')[0])
    },
  } }
  const state = { revision: 0 }
  const ports = {
    '@kit.ArkTS': { util, buffer, url: { URL } }, '@kit.ArkUI': { AppStorageV2: { connect: () => state } },
    '@kit.AssetStoreKit': { asset }, '@kit.CryptoArchitectureKit': { cryptoFramework },
    '@kit.ArkData': { preferences: { getPreferences: async (_, name) => prefs(name) } },
    '@kit.ArkWeb': { webview }, '@kit.BasicServicesKit': { deviceInfo: {sdkApiVersion: 25} },
    '@kit.PerformanceAnalysisKit': { hiTraceMeter: { traceByValue() {} } },
    '@kit.CoreFileKit': { fileIo: { accessSync: fs.existsSync, statSync: fs.statSync, readTextSync: f => fs.readFileSync(f,'utf8') } },
    DiagnosticLogger: { DiagnosticLogger: { warn() {} } },
    AppStrings: { AppStrings: { get: x => x } }, BackupRestoreActivity: { BackupRestoreActivity: activity },
    AppFileTextPersistence: { writeAppTextFile: fs.writeFileSync }, RemoteServerStore: remote,
    SourceRuntimeAppRegistry: { appSourceRuntimeRegistry: registry },
    DeviceSyncWebDav: { canonicalSyncDirectory: v => new URL(v).href },
    DeviceSyncWire: { syncUtf8: s => Buffer.from(s), syncDigest: v => crypto.createHash('sha256').update(v).digest('hex') },
  }
  const names = new Set(('DiagnosticsRedactor BackupSensitiveData BackupUndo KomaTranslationSettings KomaTranslationLlmSource LlmSourceProfile ' +
    'LlmSourceProfileCodec LlmSourceProfileContract LlmProviderPresets OpenAiEndpoint LlmModelRoutes CodexOAuth ' +
    'CodexOAuthTokenCodec KoharuServerEndpoint SecureRandom Sha256 TextAiSettings ChapterOrderSettings TrackerModels ' +
    'SourceWebSessionStore SourcePrivateSessionHost DeviceSyncRuntime DeviceSyncStorage DeviceSyncFacts BackupSelection ' +
    'ChapterOrderLocalStore ChapterOrderTidy ReaderChapterSequence ChapterSortOrder').split(' '))
  function load(name) {
    const base = path.basename(name)
    if (ports[name] || ports[base]) return ports[name] || ports[base]
    if (!names.has(base)) return {}
    const source = fs.readFileSync(path.join(root, name + '.ets'), 'utf8')
    const js = ts.transpileModule(source, { compilerOptions: {
      target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS, experimentalDecorators: true,
    }}).outputText
    const exp = ports[base] = {}
    new Function('require','exports','Trace','ObservedV2','Concurrent',js)(
      id => load(id.startsWith('.') ? path.join(path.dirname(name),id) : id), exp, () => {}, value => value, value => value)
    return exp
  }
  const sensitive = load('model/BackupSensitiveData')
  const web = ports.SourceWebSessionStore.appSourceWebSessionStore
  web.registry = registry
  const storage = Object.create(ports.DeviceSyncStorage.DeviceSyncStorage.prototype)
  const sync = { replica: 'local-device', syncContents: ['reading'], cursor: 415 }
  Object.assign(storage, { prepare: async () => {}, load: () => sync, updateInBackground: async fn => fn(sync) })
  Object.assign(ports.DeviceSyncRuntime.appDeviceSync, { storage, context })
  return { context, ports, load, sensitive, sync, asset, secrets, entry, cookies, origin, prefs, preferences,
    server: new remote.RemoteServerStore(context), Store: ports.KomaTranslationSettings.KomaTranslationSettings,
    undo: () => new (load('model/BackupUndo').BackupUndo)() }
}

const plain = v => JSON.parse(JSON.stringify(v))
function translation(env) {
  const { ports } = env
  const value = new ports.KomaTranslationSettings.KomaTranslationSettingsSnapshot()
  const source = new ports.KomaTranslationLlmSource.KomaTranslationLlmSource()
  Object.assign(source.profile, { sourceProfileId: 'connection', displayName: 'Test', sourceRevision: 2,
    baseUrl: 'https://model.invalid/v1', disabledModelIds: ['disabled'], glmGeneral: true })
  source.profile.capabilities.chatCompletions = true
  source.apiKey = 'secret-llm'
  source.selectedRoutes = [{ id: 'model', api: 'chat', textOnly: true }]
  const codex = new ports.KomaTranslationLlmSource.KomaTranslationLlmSource()
  Object.assign(codex.profile, { sourceProfileId: 'codex', sourceType: 'codex_oauth_experimental',
    displayName: 'Test OAuth', sourceRevision: 1, accountIdentityHash: 'a'.repeat(64) })
  codex.profile.capabilities.responses = true
  const token = new (env.load('readerTranslation/model/CodexOAuth').CodexOAuthTokenSet)()
  Object.assign(token, { accessToken: 'secret-access', refreshToken: 'secret-refresh', accountId: 'secret-user' })
  codex.codexTokens = ports.CodexOAuthTokenCodec.CodexOAuthTokenCodec.serialize(token)
  Object.assign(value, { sourceProfileId: 'connection', apiModel: 'model', llmSources: [source, codex],
    toriiApiKey: 'secret-torii', apiKey: 'secret-api', sidecarUrl: 'https://sidecar.invalid', sidecarPassword: 'secret-sidecar' })
  const other = new ports.KomaTranslationSettings.KomaTranslationConfiguration()
  Object.assign(other, { configurationId: 'alt', koharuUrl: 'https://koharu.invalid', koharuToken: 'secret-koharu' })
  value.otherConfigurations = [other]
  return value
}

module.exports = { environment, translation, plain }
