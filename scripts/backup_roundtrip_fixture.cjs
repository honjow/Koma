const fs = require('node:fs')
const path = require('node:path')
const crypto = require('node:crypto')
const ts = require(process.env.KOMA_TYPESCRIPT_PATH ??
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')

function platformError(code) {
  return Object.assign(Error('platform error'), { code })
}

function assetStore(secrets) {
  const tags = new Proxy({}, { get: (_, prop) => prop })
  const alias = attrs => Buffer.from(attrs.get('ALIAS')).toString()
  function checkMutation(query, values = new Map()) {
    if (query.has('GROUP_ID') && [...query.keys(), ...values.keys()].some(k => /^DATA_LABEL_CRITICAL_[1-4]$/.test(k))) {
      throw platformError(401)
    }
  }
  function matching(query) {
    const found = [...secrets].filter(([, row]) => [...query].every(([tag, value]) =>
      tag.startsWith('RETURN_') || String(row.get(tag)) === String(value)))
    if (!found.length) throw platformError(24000002)
    return found
  }
  function write(key, attrs) {
    if (!(attrs.get('SECRET') instanceof Uint8Array) || attrs.get('SECRET').byteLength > 1024) throw platformError(401)
    if (asset.reject?.(key)) { asset.reject = null; throw Error('fixture write failed') }
    secrets.set(key, new Map(attrs))
    if (asset.lostAck === key) { asset.lostAck = null; throw Error('ack failed') }
  }
  const asset = {
    Tag: tags, ReturnType: tags, ConflictResolution: tags, Accessibility: tags,
    async add(attrs) {
      const key = alias(attrs)
      if (secrets.has(key) && attrs.get('CONFLICT_RESOLUTION') === 'THROW_ERROR') throw platformError(24000003)
      write(key, attrs)
    },
    async update(query, values) {
      checkMutation(query, values)
      for (const [key, row] of matching(query)) write(key, new Map([...row, ...values]))
    },
    async query(attrs) { return matching(attrs).map(([, row]) => new Map(row)) },
    async remove(attrs) {
      checkMutation(attrs)
      for (const [key] of matching(attrs)) secrets.delete(key)
    },
  }
  return asset
}

function cookieManager() {
  // Keep inherited slots separate even if name, path and value all match.
  const slots = new Map()
  const cookies = new Map()
  return {
    slots, cookies, saveCookieSync() {},
    fetchCookieSync(url) {
      const { hostname, pathname } = new URL(url)
      const matching = [...slots.values()].filter(({ domain, parent, path }) =>
        (hostname === domain || (parent && hostname.endsWith('.' + domain))) &&
        (pathname === path || pathname.startsWith(path.endsWith('/') ? path : path + '/')))
      matching.sort((a, b) => b.path.length - a.path.length || Number(b.parent) - Number(a.parent))
      return matching.map(c => c.pair).join('; ') + (matching.length > 1 ? '; ' : '')
    },
    configCookieSync(url, line) {
      const { hostname, origin } = new URL(url)
      const [pair, ...parts] = line.split(/;\s*/)
      const attrs = Object.fromEntries(parts.map(v => {
        const [k, value] = v.split('=')
        return [k.toLowerCase(), value ?? true]
      }))
      const name = pair.slice(0, pair.indexOf('='))
      const parent = !!attrs.domain
      const domain = parent ? attrs.domain.replace(/^\./, '').toLowerCase() : hostname
      const path = attrs.path || '/'
      if (/[\r\n\0]/.test(line) || !/^[a-zA-Z0-9!#$%&'*+.^_`|~-]+=[^\x00-\x20\x7f",;\\]*$/.test(pair) || !path.startsWith('/') ||
          (domain !== hostname && !hostname.endsWith('.' + domain)) ||
          (name.startsWith('__Host-') && (parent || path !== '/' || !attrs.secure))) throw platformError(17100005)
      const key = JSON.stringify([domain, parent, path, name])
      if (attrs['max-age'] === '0') slots.delete(key)
      else slots.set(key, { domain, parent, path, name, pair })
      if (!parent) {
        const values = [...slots.values()].filter(c => !c.parent && c.domain === hostname && c.path === path)
        if (values.length) cookies.set(origin + path, values.map(c => c.pair).join('; '))
        else cookies.delete(origin + path)
      }
    },
  }
}

async function mkdir(directory, recursive) {
  try {
    const created = await fs.promises.mkdir(directory, { recursive })
    if (recursive && created === undefined) throw platformError(13900015)
  } catch (error) {
    if (error.code === 'EEXIST') throw platformError(13900015)
    throw error
  }
}

const compiled = new Map()

// Execute the actual ArkTS stores against isolated platform ports. Rebuilding
// the fixture drops every module singleton as well as the secure-store map.
function environment(dir, settings) {
  const root = path.resolve(__dirname, '../entry/src/main/ets')
  const context = { filesDir: dir }
  const secrets = new Map(), preferences = settings?.stores ?? new Map()
  const asset = assetStore(secrets)
  const jar = cookieManager()
  const { cookies } = jar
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
  remote.RemoteServerStore.prototype.preferences = async () => prefs(settings ? remote.REMOTE_SERVER_STORE_NAME : 'remote')
  const origin = 'https://fixture.invalid'
  const entry = { sourceId: 'fixture', importStatus: 'imported', sessionStorageIdentity: 'owner',
    manifestVersion: '1', enabled: true, webSessionOrigins: [origin] }
  const installed = () => !settings || !!entry.wasmBytes
  const registry = { lookup: id => ({ entry: installed() && id === entry.sourceId ? entry : undefined }),
    list: () => installed() ? [entry] : [] }
  const webview = { WebCookieManager: jar }
  const logs = []
  const state = { revision: 0 }
  const ports = {
    '@kit.ArkTS': { util, buffer, url: { URL } }, '@kit.ArkUI': { AppStorageV2: { connect: () => state } },
    '@kit.AssetStoreKit': { asset }, '@kit.CryptoArchitectureKit': { cryptoFramework },
    '@kit.ArkData': { preferences: { getPreferences: async (_, name) => prefs(name) } },
    '@kit.ArkWeb': { webview }, '@kit.BasicServicesKit': { deviceInfo: {sdkApiVersion: 25} },
    '@kit.PerformanceAnalysisKit': { hiTraceMeter: { traceByValue() {} } },
    '@kit.CoreFileKit': { fileIo: { mkdir, accessSync: fs.existsSync, statSync: fs.statSync, readTextSync: f => fs.readFileSync(f,'utf8') } },
    DiagnosticLogger: { DiagnosticLogger: { warn(...args) { logs.push(args) }, info() {}, exception(...args) { logs.push(args) } } },
    AppStrings: { AppStrings: { get: x => x } }, BackupRestoreActivity: { BackupRestoreActivity: activity },
    AppFileTextPersistence: { writeAppTextFile: fs.writeFileSync }, RemoteServerStore: remote,
    SourceRuntimeAppRegistry: { appSourceRuntimeRegistry: registry },
    DeviceSyncWebDav: { canonicalSyncDirectory: v => new URL(v).href },
    DeviceSyncWire: { syncUtf8: s => Buffer.from(s), syncDigest: v => crypto.createHash('sha256').update(v).digest('hex') },
  }
  const names = new Set(('SourceSettingsV2 DiagnosticsRedactor BackupSensitiveData BackupUndo KomaTranslationSettings KomaTranslationLlmSource LlmSourceProfile ' +
    'LlmSourceProfileCodec LlmSourceProfileContract LlmProviderPresets OpenAiEndpoint LlmModelRoutes CodexOAuth ' +
    'CodexOAuthTokenCodec KoharuServerEndpoint SecureRandom Sha256 TextAiSettings ChapterOrderSettings TrackerModels ' +
    'SourceWebToken JwtExpiry SourceWebSessionStore SourcePrivateSessionHost DeviceSyncRuntime DeviceSyncStorage DeviceSyncFacts BackupSelection ' +
    'ChapterOrderLocalStore ChapterOrderTidy ReaderChapterSequence ChapterSortOrder').split(' '))
  if (settings) {
    for (const [key, value] of Object.entries(settings.ports)) {
      if (key.startsWith('.')) ports[path.basename(key)] = value
    }
    ports['@kit.ArkData'] = settings.ports['@kit.ArkData']
    ports.BackupRestoreActivity = { BackupRestoreActivity: activity }
    ports.ApplicationSettingsBackup = { ...settings.backup, reloadApplicationSettingsRuntime: async () => {} }
  }
  function load(name) {
    const base = path.basename(name)
    if (ports[name] || ports[base]) return ports[name] || ports[base]
    if (!names.has(base)) return {}
    if (!compiled.has(name)) {
      const source = fs.readFileSync(path.join(root, name + '.ets'), 'utf8')
      const js = ts.transpileModule(source, { compilerOptions: {
        target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS, experimentalDecorators: true,
      }}).outputText
      compiled.set(name, new Function('require','exports','Trace','ObservedV2','Concurrent',js))
    }
    const exp = ports[base] = {}
    compiled.get(name)(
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
  return { context, ports, load, sensitive, names, logs, jar, sync, asset, secrets, entry, cookies, origin, prefs, preferences,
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

module.exports = { environment, translation, plain, mkdir, cookieManager, assetStore }
